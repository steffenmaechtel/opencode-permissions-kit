#!/bin/sh
# e2e/run-ddev.sh — real-ddev e2e suite with a cached golden container
# Run from repo root: ./tests/e2e/run-ddev.sh   (or: make e2e-ddev)
#
# Implements internal/records/ddev-e2e-test.md. Unlike the other two suites this
# one runs the REAL ddev against the REAL inner docker-rootless daemon
# inside the systemd test container (Dockerfile.rootless, like
# run-docker-rootless.sh) — the burn-in class (issues #18 #20 #21 #25, the
# 2026-08-22 findings §7.3) that fake-ddev cannot catch.
#
# The expensive environment (rootless daemon + ddev + pulled images + the
# camino fixture master) is baked ONCE into a golden image via `docker
# commit` (§4) and reused: cached runs skip the multi-minute download and
# install phase. The kit itself is NEVER cached — every run installs it
# fresh from the repo bind mount (§4.1).
#
# Cache key = image labels: kit.e2e.ddev.version (pinned via $DDEV_VERSION,
# else latest release), kit.e2e.format (warm-up recipe revision), kit.e2e.site
# (fixture tier), kit.e2e.built (TTL, $E2E_DDEV_TTL days, 0 = off).
# `make e2e-ddev-fresh` (or --fresh) forces a rebuild.
#
# Tiers: default = skeleton checks (DD0-DD9, DD13/DD14 on generated
# projects). E2E_DDEV_SITE=camino adds the real-site tier (DD10/DD11) and
# the git-flow tier (DD12) against tests/e2e/fixtures/camino.
#
# Usage: run-ddev.sh [--debug] [--fresh]
#   --debug   on failure: keep the container alive for inspection
#   --fresh   rebuild the golden image (new ddev version, recipe bump, TTL)
#
# Environment knobs (operator-set only — nothing in the repo or CI sets
# these; issue #533):
#   E2E_DDEV_SKIP_CREATE=1  skip the DD14 create-project arm (slow network
#                           composer run — manual operator convenience)
#   E2E_DDEV_IMAGE=<name>   golden-image cache tag (default:
#                           opencode-e2e-ddev:cached)
set -e

E2E_DEBUG="${E2E_DEBUG:-0}"
FRESH=0
for _arg in "$@"; do
    case "$_arg" in
        --debug) E2E_DEBUG=1 ;;
        --fresh) FRESH=1 ;;
        --help | -h)
            sed -n 's/^# \{0,1\}//p' "$0" | sed -n '/^Usage:/,$p'
            exit 0
            ;;
        *)
            echo "unknown argument: $_arg (see --help)" >&2
            exit 1
            ;;
    esac
done

GOLDEN_IMAGE="${E2E_DDEV_IMAGE:-opencode-e2e-ddev:cached}"
BASE_IMAGE="opencode-e2e-ddev-base"
E2E_IMAGE="$BASE_IMAGE" # the build path starts from the base image
# Env-overridable; lib.sh appends the checkout-path suffix (issue #366) so
# parallel same-suite runs from another worktree cannot collide on the name.
E2E_CONTAINER="${E2E_CONTAINER:-opencode-e2e-ddev-test}"
E2E_DOCKERFILE="Dockerfile.rootless"
E2E_SYSTEMD=1
E2E_CMD="/sbin/init"
# The ddev suite deliberately carries NO git-channel dimension (review
# 0.0.42a C2): the golden-image cache key is (ddev version, format, site
# tier) — a git dimension would double the cache for near-zero signal,
# and the warm start boots the golden image regardless of any channel.
# Drop an exported E2E_GIT_CHANNEL (issue #118) BEFORE sourcing lib.sh,
# so its tag-suffix case cannot rename the base image out from under a
# cached golden run that would silently ignore the channel anyway.
unset E2E_GIT_CHANNEL
. "$(dirname "$(readlink -f "$0")")/lib.sh"

# Golden-image cache key (§5). Bump GOLDEN_FORMAT when the warm-up recipe
# changes so cached images rebuild. 2: the #910 camino composer.lock
# refresh (6179a281) — the warm-up installs the fixture's locked
# dependencies, so golden images warm from before that commit kept the
# pre-refresh dependency set (the cache labels cannot see lock content).
GOLDEN_FORMAT=2
GOLDEN_TTL_DAYS="${E2E_DDEV_TTL:-14}"
SITE_TIER="${E2E_DDEV_SITE:-}" # camino | (empty)

echo ""
echo "${CYAN}========================================================${NC}"
echo "${CYAN}   opencode permissions kit — real-ddev E2E (golden)${NC}"
echo "${CYAN}========================================================${NC}"
echo ""

# --- resolve the ddev version + fetch the binary (host-side cache) -----------
# Mirrors e2e_resolve_cache: pin via DDEV_VERSION, else latest release
# (rate-limit resilient, see lib.sh gh_latest_tag — the CI crash of
# 2026-09-25 died here on api.github.com rate limits), else the golden
# image's label (offline fallback). The tarball lands in
# tests/e2e/cache/ddev-<v>/ (gitignored, mounted read-only into the
# container).
DD_WANT="${DDEV_VERSION:-}"
if [ -z "$DD_WANT" ]; then
    _dd_tag=$(gh_latest_tag ddev/ddev)
    [ -n "$_dd_tag" ] && DD_WANT="v$_dd_tag"
fi
if [ -z "$DD_WANT" ]; then
    DD_WANT=$(docker image inspect -f '{{ index .Config.Labels "kit.e2e.ddev.version" }}' "$GOLDEN_IMAGE" 2>/dev/null || true)
    [ -n "$DD_WANT" ] && echo "  ${YELLOW}WARNING: ddev version endpoint unreachable - using cached ddev $DD_WANT${NC}"
fi
[ -n "$DD_WANT" ] || {
    echo "  ${RED}FAIL${NC}  cannot resolve a ddev version"
    exit 1
}
case "$DD_WANT" in v*) DD_VER="${DD_WANT#v}" ;; *)
    DD_VER="$DD_WANT"
    DD_WANT="v$DD_WANT"
    ;;
esac

DD_ARCH=$(uname -m)
case "$DD_ARCH" in
    x86_64) DD_ARCH="amd64" ;;
    aarch64 | arm64) DD_ARCH="arm64" ;;
    *)
        echo "  ${RED}FAIL${NC} unsupported arch: $DD_ARCH"
        exit 1
        ;;
esac
DD_CACHE="$SCRIPT_DIR/cache/ddev-$DD_VER"
DD_BIN="$DD_CACHE/ddev"
if [ ! -x "$DD_BIN" ]; then
    echo "  Downloading ddev $DD_WANT (linux-$DD_ARCH) into cache..."
    mkdir -p "$DD_CACHE"
    # #511 sweep (the #509 a S2 class, same exposure as the opencode
    # tarball in lib.sh): the temp is mktemp-random, never a fixed name a
    # planted symlink could capture, and every failure edge removes it.
    DD_TMP="$(mktemp "$DD_CACHE/ddev.tar.gz.tmp.XXXXXX")"
    curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors --max-time 300 \
        "https://github.com/ddev/ddev/releases/download/$DD_WANT/ddev_linux-$DD_ARCH.$DD_WANT.tar.gz" \
        -o "$DD_TMP" ||
        {
            rm -f "$DD_TMP"
            echo "  ${RED}FAIL${NC}  ddev $DD_WANT download failed"
            exit 1
        }
    # Temp+mv (#826 B2 sibling sweep, mirrors lib.sh's fetch arms): this
    # arm used to extract IN PLACE into the shared cache — the same torn-
    # binary race on the same $DD_BIN path as the opencode 1.x arm. The
    # ddev tarball root holds `ddev`.
    DD_XDIR="$DD_TMP.x"
    rm -rf "$DD_XDIR"
    mkdir -p "$DD_XDIR"
    tar -xzf "$DD_TMP" -C "$DD_XDIR" ||
        {
            rm -rf "$DD_XDIR" "$DD_TMP"
            echo "  ${RED}FAIL${NC}  cannot extract ddev tarball"
            exit 1
        }
    mv "$DD_XDIR/ddev" "$DD_BIN" ||
        {
            rm -rf "$DD_XDIR" "$DD_TMP"
            echo "  ${RED}FAIL${NC}  ddev tarball has no ddev binary"
            exit 1
        }
    rm -rf "$DD_XDIR" "$DD_TMP"
    # Mode heal, same shape as e2e_fetch_opencode (#628 a M3, #601 class).
    chmod 755 "$DD_BIN" 2>/dev/null || true
fi
[ -s "$DD_BIN" ] || {
    echo "  ${RED}FAIL${NC}  cached ddev binary is empty"
    exit 1
}
echo "  Using ddev $DD_WANT (cache: $DD_BIN)"

# Golden-image v2 (2026-08-22 pivot): the golden image contains NO inner
# docker store. Baking the store into a `docker commit` corrupted every
# cached image — commit is not a faithful copy for overlay whiteouts
# ("deleted" files like /etc/mysql/mariadb.cnf reappeared; every project db
# died on an inaccessible unix socket), and a named-volume store corrupted
# the same way through the nested storage stack. Instead the IMAGES are
# cached host-side as a docker-save tarball (ext4, gitignored, next to the
# opencode binaries) and `docker load`-ed into a FRESH inner store on every
# warm start — the exact write path that produced working images in the
# cold build. System state (packages, ddev, composer/fixture data,
# /home/opencode/.ddev) stays in the golden commit (regular files only).
DD_IMG_TAR="$SCRIPT_DIR/cache/ddev-images-$DD_VER-f$GOLDEN_FORMAT.tar"

# Fixtures at a neutral mount: opencode-side ddev commands (import-db) must
# read db.sql.gz, but the repo bind mount sits under /home/dev (750,
# dev-owned — opencode cannot traverse it). /e2e-fixtures is world-readable.
E2E_RUN_ARGS="-v $SCRIPT_DIR/fixtures:/e2e-fixtures:ro"

dd_label() {
    docker image inspect -f "{{ index .Config.Labels \"$1\" }}" "$GOLDEN_IMAGE" 2>/dev/null || true
}

dd_golden_current() {
    [ "$FRESH" = "0" ] || return 1
    docker image inspect "$GOLDEN_IMAGE" >/dev/null 2>&1 || return 1
    [ -f "$DD_IMG_TAR" ] || return 1
    [ "$(dd_label kit.e2e.ddev.version)" = "$DD_VER" ] || return 1
    [ "$(dd_label kit.e2e.format)" = "$GOLDEN_FORMAT" ] || return 1
    [ "$(dd_label kit.e2e.site)" = "${SITE_TIER:-none}" ] || return 1
    if [ "$GOLDEN_TTL_DAYS" != "0" ]; then
        _built=$(dd_label kit.e2e.built)
        _now=$(date +%s)
        [ -n "$_built" ] && [ "$((_now - _built))" -le "$((GOLDEN_TTL_DAYS * 86400))" ] || return 1
    fi
    return 0
}

echo "--- opencode binary cache (version-keyed) ---"
e2e_resolve_cache
e2e_prepare_project

# Helpers used by the cold-build path below (the kit is not installed yet,
# so there is no ddev() hook — env is set explicitly, like the wrapper does).
# Note: $1/$2 are expanded at construction time on purpose — the dev shell
# must receive the FULL inner command (a literal $2 would expand empty there
# and break the inner sh -c).
dd_oc_uid() { E 'id -u opencode'; }
dd_build_oc() {
    _ocu=$(dd_oc_uid)
    E 'sudo -u opencode env HOME=/home/opencode XDG_RUNTIME_DIR=/run/user/'"$_ocu"' DOCKER_HOST=unix:///run/user/'"$_ocu"'/docker.sock DDEV_NO_INSTRUMENTATION=true sh -c "cd '"$1"' && '"$2"'"'
}

# Plain-Linux runners (GitHub CI): ddev adds unresolvable project hostnames
# (.local TLDs) to /etc/hosts via ddev-hostname — a binary the suite never
# installs (only the ddev binary goes to /usr/local/bin), so `ddev start`
# dies with "Binary not found: ddev-hostname is not installed" (first
# GitHub e2e-ddev run). On WSL2 hosts the suite passed by accident: ddev
# reads the WINDOWS hosts file there, which does not exist inside the
# container ("Unable to open hosts file" is only a warning + skip,
# pkg/ddevapp/hostname_mgt.go). Pre-seeding the suite's fixed .local
# hostnames makes ddev find them already managed (Has() -> continue) on
# every platform. The skeleton warm-up needs nothing: its default
# *.ddev.site TLD resolves via public wildcard DNS. Run once per container
# boot (both the cold-build and the warm-start container; /etc/hosts is a
# docker bind-mount and does not survive the golden-image commit).
dd_seed_hosts() {
    E 'sudo sh -c "printf \"127.0.0.1 dd-warmup.local dd2.local camino-e2e.local dd12-proj.local dd13-proj.local\\n\" >> /etc/hosts"'
}

if dd_golden_current; then
    echo ""
    echo "  ${GREEN}golden image current${NC} (ddev $DD_VER, format $GOLDEN_FORMAT, site: ${SITE_TIER:-none}) — warm start"
else
    _why="label mismatch"
    [ "$FRESH" = "1" ] && _why="--fresh"
    echo ""
    echo "  ${YELLOW}golden image rebuild${NC} ($_why): provisioning daemon + ddev + images once (§4.2)..."
    E2E_IMAGE="$BASE_IMAGE"
    E2E_SKIP_BUILD=0
    e2e_start_container

    # RL0: systemd must be up (same gate as run-docker-rootless.sh).
    _boot_ok=false
    for _i in $(seq 1 15); do
        E 'test -e /run/systemd/private' 2>/dev/null && {
            _boot_ok=true
            break
        }
        sleep 1
    done
    if [ "$_boot_ok" != true ]; then
        echo "  ${YELLOW}SKIP${NC}  systemd did not boot in the container (runner limitation)"
        skip "systemd not available"
        e2e_finish
        exit $?
    fi
    # .local hostnames for the warm-up starts (see dd_seed_hosts).
    dd_seed_hosts

    # Provision the inner environment (kit code path, §4.2). The kit itself
    # is NOT installed into the golden image (§4.1) — only its provisioning
    # helper runs, so every cached run installs the kit fresh (DD1).
    E 'id opencode >/dev/null 2>&1 || sudo useradd -m -s /bin/bash opencode'
    # Deterministic subuid seed (nested-userns constraint): the e2e
    # container's own uid_map covers only uids 1..65536, so the kit default
    # (100000+) would be unmappable when the OUTER daemon is rootless; the
    # seeded window fits. It cannot be enlarged to cover uid 65534 (nobody):
    # 65535 consecutive slots under 65536 inevitably collide with the daemon
    # user's own uid in the map. nginx-fpm chowns to exactly that uid, so
    # EVERY project in this suite must use apache-fpm (www-data = 33, well
    # inside the window) — like the camino fixture. The provisioning helper
    # KEEPS an existing entry, so this pins the range on every layout.
    E 'sudo sh -c "printf \"opencode:4096:60000\n\" > /etc/subuid; printf \"opencode:4096:60000\n\" > /etc/subgid"'
    # fuse-overlayfs pin — kernel overlay2 cannot stack on the container's
    # own overlay rootfs (nested docker-in-docker; as in run-docker-rootless.sh).
    E 'sudo -u opencode sh -c "mkdir -p /home/opencode/.config/docker"'
    E 'printf "{\"storage-driver\":\"fuse-overlayfs\"}\n" | sudo -u opencode tee /home/opencode/.config/docker/daemon.json >/dev/null'

    if ! E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/bin/setup-container-backend docker-rootless --yes >/tmp/dd-setup.log 2>&1'; then
        echo "  ${RED}FAIL${NC}  backend provisioning failed — /tmp/dd-setup.log:"
        failures=$((failures + 1))
        E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd-setup.log | tail -30' || true
        exit 1
    fi
    _sock_ok=false
    for _i in $(seq 1 30); do
        E "sudo test -S /run/user/$(dd_oc_uid)/docker.sock" 2>/dev/null && {
            _sock_ok=true
            break
        }
        sleep 1
    done
    [ "$_sock_ok" = true ] || {
        echo "  ${RED}FAIL${NC}  inner rootless daemon socket never appeared"
        failures=$((failures + 1))
        exit 1
    }

    # Real ddev from the host-side cache (bind-mounted read-only), then the
    # rootless router ports (§6 R7 — the documented rootless answer instead
    # of the host-wide sysctl). ddev instrumentation is opt-in: stays off.
    E 'sudo install -m 755 /opencode-cache/ddev-'"$DD_VER"'/ddev /usr/local/bin/ddev'
    dd_build_oc /tmp 'ddev config global --router-http-port 8080 --router-https-port 8443' ||
        {
            echo "  ${RED}FAIL${NC}  ddev global config failed"
            failures=$((failures + 1))
            exit 1
        }

    # Warm-up (§4.2.6): pull images + mutagen (+ camino master, §7.1).
    if [ "$SITE_TIER" = "camino" ] && [ -f "$SCRIPT_DIR/fixtures/camino/site/composer.json" ]; then
        echo ""
        echo "  warm-up: camino site (start + composer install + db import + verify) ..."
        E 'sudo cp -a /home/dev/repo/tests/e2e/fixtures/camino/site /var/www/vhosts/dd-warmup'
        # Fully opencode-owned (what the kit handover arranges): ddev's
        # bootstrap-phase root chmod AND the post-install settings writes
        # both run unimpeded.
        E 'sudo chown -R opencode:opencode /var/www/vhosts/dd-warmup'
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev start >/tmp/dd-warm.log 2>&1' ||
            {
                E 'tail -20 /tmp/dd-warm.log' || true
                echo "  ${RED}FAIL${NC}  warm-up ddev start failed"
                failures=$((failures + 1))
                exit 1
            }
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev composer install >/tmp/dd-warm.log 2>&1' ||
            {
                E 'tail -20 /tmp/dd-warm.log' || true
                echo "  ${RED}FAIL${NC}  warm-up composer install failed"
                failures=$((failures + 1))
                exit 1
            }
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev import-db --file=/e2e-fixtures/camino/db.sql.gz >/tmp/dd-warm.log 2>&1' ||
            {
                E 'tail -20 /tmp/dd-warm.log' || true
                echo "  ${RED}FAIL${NC}  warm-up db import failed"
                failures=$((failures + 1))
                exit 1
            }
        E 'curl --resolve dd-warmup.local:8080:127.0.0.1 -fsS http://dd-warmup.local:8080/camino/ -o /tmp/dd-warm-front.html' ||
            {
                echo "  ${RED}FAIL${NC}  warm-up frontend not reachable"
                failures=$((failures + 1))
                E 'head -5 /tmp/dd-warm-front.html 2>/dev/null' || true
                exit 1
            }
        E 'grep -qiE "camino|typo3|permission kit" /tmp/dd-warm-front.html' ||
            {
                echo "  ${RED}FAIL${NC}  warm-up frontend has no marker content"
                failures=$((failures + 1))
                exit 1
            }
        # Pristine master WITH vendor/ (§7.1): per-run copies are page-cached
        # cp -a, no per-run composer install needed.
        E 'sudo mkdir -p /opt/e2e/fixtures && sudo cp -a /var/www/vhosts/dd-warmup /opt/e2e/fixtures/camino'
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev delete -Oy >/dev/null 2>&1 || true'
    else
        echo ""
        echo "  warm-up: skeleton php project (image pulls + mutagen) ..."
        E 'sudo mkdir -p /var/www/vhosts/dd-warmup && sudo chown opencode:opencode /var/www/vhosts/dd-warmup'
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev config --project-type=php --webserver-type=apache-fpm --docroot=public --auto >/dev/null 2>&1 && ddev start >/tmp/dd-warm.log 2>&1' ||
            {
                E 'tail -20 /tmp/dd-warm.log' || true
                echo "  ${RED}FAIL${NC}  warm-up ddev start failed"
                failures=$((failures + 1))
                exit 1
            }
        dd_build_oc /var/www/vhosts/dd-warmup 'ddev delete -Oy >/dev/null 2>&1 || true'
    fi

    # Quiesce + export + commit (§4.2.8-9): prune leftover containers
    # (images stay), export the images to the host-side tarball cache WHILE
    # THE DAEMON STILL RUNS, stop the daemon, DELETE the store from the
    # container filesystem (golden-image v2: committing the store corrupts
    # it — see DD_IMG_TAR rationale), then snapshot the stopped container.
    dd_build_oc /tmp 'docker system prune -f >/dev/null 2>&1 || true'
    echo ""
    echo "  exporting inner images to $DD_IMG_TAR ..."
    _ocu=$(dd_oc_uid)
    _imgs=$(E 'sudo -u opencode env HOME=/home/opencode XDG_RUNTIME_DIR=/run/user/'"$_ocu"' DOCKER_HOST=unix:///run/user/'"$_ocu"'/docker.sock docker images --format "{{.Repository}}:{{.Tag}}" | grep -v "<none>"')
    [ -n "$_imgs" ] || {
        echo "  ${RED}FAIL${NC}  no inner images to export"
        failures=$((failures + 1))
        exit 1
    }
    # shellcheck disable=SC2086  # word splitting is the image list
    docker exec -u dev "$E2E_CONTAINER" \
        sudo -u opencode env HOME=/home/opencode XDG_RUNTIME_DIR="/run/user/$_ocu" \
        DOCKER_HOST="unix:///run/user/$_ocu/docker.sock" \
        docker save $_imgs >"$DD_IMG_TAR" ||
        {
            echo "  ${RED}FAIL${NC}  docker save failed"
            failures=$((failures + 1))
            exit 1
        }
    dd_build_oc /tmp 'systemctl --user stop docker.service' || true
    E 'sudo rm -rf /home/opencode/.local/share/docker'
    echo "  committing golden image $GOLDEN_IMAGE (ddev $DD_VER, format $GOLDEN_FORMAT, site: ${SITE_TIER:-none}) ..."
    docker stop -t 30 "$E2E_CONTAINER" >/dev/null
    docker commit \
        --change 'LABEL kit.e2e.ddev.version='"$DD_VER" \
        --change 'LABEL kit.e2e.format='"$GOLDEN_FORMAT" \
        --change 'LABEL kit.e2e.built='"$(date +%s)" \
        --change 'LABEL kit.e2e.site='"${SITE_TIER:-none}" \
        "$E2E_CONTAINER" "$GOLDEN_IMAGE" >/dev/null
    docker rm "$E2E_CONTAINER" >/dev/null
    echo "  golden size: $(docker image inspect -f '{{ .Size }}' "$GOLDEN_IMAGE" | awk '{printf "%.1f GB", $1/1024/1024/1024}')"
fi

# --- warm start (§4.3): boot the golden image fresh ---------------------------
E2E_IMAGE="$GOLDEN_IMAGE"
E2E_SKIP_BUILD=1
e2e_start_container

echo ""
echo "--- DD0. cache-integrity gates ---"
_boot_ok=false
for _i in $(seq 1 20); do
    E 'test -e /run/systemd/private' 2>/dev/null && {
        _boot_ok=true
        break
    }
    sleep 1
done
if [ "$_boot_ok" != true ]; then
    echo "  ${YELLOW}SKIP${NC}  systemd did not boot (golden image damaged? try --fresh)"
    skip "systemd not available"
    e2e_finish
    exit $?
fi
check "DD0: systemd is PID 1" \
    E 'test "$(cat /proc/1/comm)" = "systemd"'

OC_UID=$(E 'id -u opencode')
SOCK="unix:///run/user/$OC_UID/docker.sock"
SOCKPATH="/run/user/$OC_UID/docker.sock"
echo "  opencode uid: $OC_UID (socket: $SOCK)"

_sock_ok=false
for _i in $(seq 1 30); do
    E "sudo test -S $SOCKPATH" 2>/dev/null && {
        _sock_ok=true
        break
    }
    sleep 1
done
if [ "$_sock_ok" != true ]; then
    echo "  ${YELLOW}SKIP${NC}  DD0: inner daemon socket never appeared (image damaged? try --fresh)"
    skip "inner daemon not available"
    e2e_finish
    exit $?
fi
# .local hostnames for the DD2/DD10-DD13 starts (see dd_seed_hosts).
dd_seed_hosts

# Agent-context runner: ddev as the opencode user with the session env the
# wrapper exports. Dev-context runs go through DEVSH (interactive bash
# sources the kit's ddev() hook from ~/.bashrc).
OC() {
    docker exec -u dev "$E2E_CONTAINER" sudo -u opencode \
        env HOME=/home/opencode XDG_RUNTIME_DIR="/run/user/$OC_UID" \
        DOCKER_HOST="$SOCK" DDEV_NO_INSTRUMENTATION=true sh -c "cd ${OC_CWD:-/tmp} && $1"
}
# Project-scoped wrappers: `OC_CWD=x OC ...` is only parsed as an env
# assignment when written LITERALLY — passed through check()'s "$@" the
# word becomes a command ("OC_CWD=...: not found" in dash). The wrappers
# put the assignment in their own body, safe everywhere.
OC_DD2() { OC_CWD=/var/www/vhosts/dd2 OC "$1"; }
OC_DD13() { OC_CWD=/var/www/vhosts/dd13-proj OC "$1"; }
OC_CAM() { OC_CWD=/var/www/vhosts/camino-e2e OC "$1"; }
OC_DD12() { OC_CWD=/var/www/vhosts/dd12-proj OC "$1"; }
OC_DD16M() { OC_CWD=/var/www/vhosts/dd16-maho OC "$1"; }
OC_DD16S() { OC_CWD=/var/www/vhosts/dd16-symfony OC "$1"; }
DEVSH() { docker exec -u dev "$E2E_CONTAINER" bash -ic "$1" 2>&1; }

_act_ok=false
for _i in $(seq 1 30); do
    E 'sudo -u opencode sh -c "XDG_RUNTIME_DIR=/run/user/'"$OC_UID"' systemctl --user is-active docker" 2>/dev/null | grep -qx active' &&
        {
            _act_ok=true
            break
        }
    sleep 1
done
check "DD0: inner rootless daemon is active (linger auto-start)" \
    test "$_act_ok" = true

# Warm start (§4.3): the golden image ships NO image store — restore the
# cached images from the host-side docker-save tarball into the fresh inner
# store (same unpack path the cold build used; ~1-3 min from local disk).
if [ ! -f "$DD_IMG_TAR" ]; then
    echo "  ${RED}FAIL${NC}  image tarball missing: $DD_IMG_TAR (rebuild with --fresh)"
    failures=$((failures + 1))
    e2e_finish
    exit $?
fi
echo "  loading cached ddev images ($(du -h "$DD_IMG_TAR" | cut -f1)) ..."
if ! docker exec -i -u dev "$E2E_CONTAINER" \
    sudo -u opencode env HOME=/home/opencode \
    XDG_RUNTIME_DIR="/run/user/$OC_UID" DOCKER_HOST="$SOCK" \
    docker load <"$DD_IMG_TAR" >/tmp/dd-load.log 2>&1; then
    echo "  ${RED}FAIL${NC}  docker load failed:"
    failures=$((failures + 1))
    docker exec -u dev "$E2E_CONTAINER" sh -c 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd-load.log | tail -10' || true
    exit 1
fi
check "DD0: cached images restored (R3 canary)" \
    OC 'test -n "$(docker images -q)"'
# Image-integrity canary (2026-08-22 corruption class): the ddev db image
# DELETES /etc/mysql/mariadb.cnf in an upper layer; if that deletion is
# void, mariadbd reads the Debian socket config (/run/mysqld, mysql:999)
# and every project db dies with "Bind on unix socket: Permission denied".
check "DD0: db base image intact (mariadb.cnf ghost absent)" \
    OC 'docker run --rm --entrypoint sh ddev/ddev-dbserver-mariadb-11.8:v'"$DD_VER"' -c "test ! -e /etc/mysql/mariadb.cnf"'
check "DD0: ddev $DD_WANT present and working" \
    OC "ddev version 2>/dev/null | grep -q '$DD_WANT'"
if ! E 'test -u /usr/bin/sudo' >/dev/null 2>&1; then
    echo "  ${YELLOW}NOTE${NC} sudo lost its setuid bit (R2) — self-healing with chmod u+s"
    E 'sudo chmod u+s /usr/bin/sudo'
fi
check "DD0: sudo setuid bit intact" \
    E 'test -u /usr/bin/sudo'

echo ""
echo "--- DD1. kit install on the warm image (upgrade-style) ---"
E 'bash /opencode-cache/install.sh --binary /opencode-cache/opencode-'"$OC_VERSION"'/opencode' || {
    E 'test -x /home/dev/.opencode/bin/opencode' || {
        echo "  ${RED}E2E aborted — cannot install opencode.${NC}"
        failures=$((failures + 1))
        exit 1
    }
}
# Ancestor-traversal fixture: second root UNDER the 0750 dev home.
E 'mkdir -p /home/dev/vhosts/hometest && chmod 750 /home/dev'
if ! E 'sudo bash /home/dev/repo/files/install.sh --yes --container-backend docker-rootless --projects "/var/www/vhosts /home/dev/vhosts" --skip-ddev-migration >/tmp/dd-install.log 2>&1'; then
    echo "  ${RED}FAIL${NC}  kit install failed:"
    failures=$((failures + 1))
    E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd-install.log | tail -30' || true
    exit 1
fi
echo "  ${GREEN}OK${NC}  kit install completed"
check "DD1: install.conf records docker-rootless" \
    E 'grep -q "^CONTAINER_BACKEND=docker-rootless" /etc/opencode-permissions-kit/install.conf'
check "DD1: traverse-only ACL granted on the 0750 dev home" \
    E 'getfacl -p /home/dev 2>/dev/null | grep -q "^group:opencode:--x"'
check "DD1: opencode can stat the root under the dev home" \
    E 'sudo -u opencode stat /home/dev/vhosts/hometest >/dev/null'
check "DD1: modern ddev keeps bind mounts (switch not forced)" \
    E '! grep -q "^no_bind_mounts: true" /home/opencode/.ddev/global_config.yaml 2>/dev/null'
check "DD1: dev-owned mode is the installer default" \
    E 'grep -q "^DDEV_DEV_OWNED=true" /etc/opencode-permissions-kit/install.conf'
check "DD1: wrapper at /usr/local/bin/opencode" \
    E 'test -x /usr/local/bin/opencode'
check "DD1: sudoers carries the ddev-as-opencode helper rule" \
    E 'sudo grep -q "bin/ddev-as-opencode" /etc/sudoers.d/opencode-permissions-kit'
check "DD1: ddev() hook wired into dev's bashrc" \
    E 'grep -q "sh/ddev-terminal.sh" /home/dev/.bashrc'
check "DD1: global ddev home provisioned for opencode" \
    E 'sudo test -d /home/opencode/.ddev'

_daemon_ok=true

echo ""
echo "--- DD2/DD3/DD4. bootstrap, chmod modes, dev-owned (project dd2) ---"
# Handover-mode section first (ddev-settings off = the old model), then the
# dev-owned default — both against one fresh typo3 bootstrap project.
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings off >/dev/null 2>&1'
E 'sudo -u dev mkdir -p /var/www/vhosts/dd2'
DEVSH 'cd /var/www/vhosts/dd2 && ddev config --project-type=typo3 --webserver-type=apache-fpm --docroot=public --project-tld local >/tmp/dd2-config.log 2>&1'
# Deterministic handover-mode state: strip the dev-owned flag ddev's own
# config template may carry over (its commented default is part of the
# generated yaml) so the bootstrap-path checks below are not mode-dependent.
E 'sudo sed -i "/^disable_settings_management:/d" /var/www/vhosts/dd2/.ddev/config.yaml'
check "DD2: ddev config on empty dir completes (burn-in flags)" \
    E 'grep -q "Configuration complete" /tmp/dd2-config.log'
check "DD2: .ddev is opencode-owned after config" \
    E 'test "$(stat -c %U /var/www/vhosts/dd2/.ddev)" = opencode'
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd2 >/tmp/dd2-handover.log 2>&1'
check "DD2: handover mode: bootstrap root inode handed to opencode 2755" \
    E 'test "$(stat -c %U:%a /var/www/vhosts/dd2)" = "opencode:2755"'
if OC_DD2 'ddev start >/tmp/dd2-start.log 2>&1'; then
    check "DD2: agent-side start completes (real ddev, no EPERM)" \
        E 'grep -q "Successfully started" /tmp/dd2-start.log'
    # ddev v1.25.3 pinned behavior (typo3.go:24-27): with undetected TYPO3
    # the settings writer EARLY-RETURNS (paths "skipable") — the start
    # neither chmods the bootstrap root to 0755 nor writes a root
    # AdditionalConfiguration.php. Tripwire: if ddev changes this bootstrap
    # behavior again, these checks flip and tell us (issue #25 mechanics
    # are still covered by DD13 + the camino tier).
    check "DD3: v1.25.3: start leaves undetected bootstrap root at 2755 (typo3.go early-return)" \
        E 'test "$(stat -c %a /var/www/vhosts/dd2)" = "2755"'
    check "DD3: v1.25.3: no root AdditionalConfiguration.php while TYPO3 undetected" \
        E 'test ! -e /var/www/vhosts/dd2/AdditionalConfiguration.php'
    E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes refresh >/dev/null 2>&1'
    check "DD3: config.sh refresh restores g+w on the root (2755)" \
        E 'test "$(stat -c %a /var/www/vhosts/dd2)" = "2755"'
else
    echo "  ${YELLOW}SKIP${NC}  DD2: ddev start failed — output:"
    E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd2-start.log 2>/dev/null | tail -15' || true
    skip "dd2 start failed"
    _daemon_ok=false
fi

if [ "$_daemon_ok" = true ]; then
    # Dev-owned mode: the committed-flag model (ddev-dev-owned-projects.md).
    E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings on >/dev/null 2>&1'
    E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd2 >/tmp/dd2-handback.log 2>&1'
    check "DD4: dev-owned handover: flag written into .ddev/config.yaml" \
        E 'grep -q "^disable_settings_management: true" /var/www/vhosts/dd2/.ddev/config.yaml'
    check "DD4: dev-owned handover: bootstrap root handed back to dev (2775)" \
        E 'test "$(stat -c %U:%a /var/www/vhosts/dd2)" = "dev:2775"'
    check "DD4: .ddev stays opencode-owned" \
        E 'test "$(stat -c %U /var/www/vhosts/dd2/.ddev)" = opencode'
    if OC_DD2 'ddev restart >/tmp/dd2-restart.log 2>&1'; then
        check "DD4: dev-owned restart succeeds" \
            E 'grep -qE "Successfully started|Restarted" /tmp/dd2-restart.log'
    else
        # One failed restart = one failure (issue #480 F33): the log dump
        # between the two increments counted the same event twice.
        echo "  ${RED}FAIL${NC}  DD4: dev-owned restart failed:"
        failures=$((failures + 1))
        E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd2-restart.log 2>/dev/null | tail -10' || true
    fi
    check "DD4: root still dev-owned after dev-owned restart" \
        E 'test "$(stat -c %U /var/www/vhosts/dd2)" = dev'

    echo ""
    echo "--- DD5. developer-side transports (ddev() function + BASH_ENV) ---"
    check "DD5: ddev() function active in dev's interactive shell" \
        DEVSH 'type ddev | grep -q "function"'
    check "DD5: export -f lands the function in nested bash -c (issue #18)" \
        DEVSH 'bash -c "type ddev | grep -q function"'
    check "DD5: ddev via dev function runs the REAL ddev (version)" \
        DEVSH 'cd /var/www/vhosts/dd2 && ddev version 2>/dev/null | grep -q ddev'
    check "DD5: ddev processes run as opencode (pgrep uid — issue #18 root cause)" \
        DEVSH 'cd /var/www/vhosts/dd2 && (ddev exec sleep 6 >/dev/null 2>&1 &) && sleep 2 && pgrep -x ddev -u opencode >/dev/null'

    echo ""
    echo "--- DD6. container identity with real ddev containers ---"
    check "DD6: ddev exec works (agent side)" \
        OC_DD2 'ddev exec true'
    _dd6_uidmap() {
        OC_DD2 'ddev exec cat /proc/self/uid_map' 2>/dev/null |
            grep -qE "0[[:space:]]+${OC_UID}[[:space:]]"
    }
    check "DD6: web container userns maps root to the opencode host UID (§9.1)" \
        _dd6_uidmap
    check "DD6: container reads project files via bind mount (soft-only goal)" \
        OC_DD2 'ddev exec cat /mnt/ddev_config/config.yaml | grep -q ddev'

    echo ""
    echo "--- DD8. describe parity: agent vs developer context (§10a) ---"
    OC_DD2 'ddev describe --json-output >/tmp/dd8-oc.json 2>/dev/null' || true
    DEVSH 'cd /var/www/vhosts/dd2 && ddev describe --json-output >/tmp/dd8-dev.json 2>/dev/null' || true
    check "DD8: agent-side describe reports the project running" \
        E 'grep -Eq "\"status\": ?\"running\"" /tmp/dd8-oc.json'
    check "DD8: dev-side describe reports the SAME state (one driver, one daemon)" \
        E 'grep -Eq "\"status\": ?\"running\"" /tmp/dd8-dev.json'

    echo ""
    echo "--- DD9. db round-trip (import/export) ---"
    E 'printf "CREATE TABLE dd9_mark (id INT);\n" | gzip > /tmp/dd9.sql.gz'
    if OC_DD2 'ddev import-db --file=/tmp/dd9.sql.gz >/tmp/dd9.log 2>&1'; then
        check "DD9: export-db returns the imported mark" \
            OC_DD2 'ddev export-db -f=/tmp/dd9-out.sql.gz >/dev/null 2>&1 && zcat /tmp/dd9-out.sql.gz | grep -q dd9_mark'
    else
        # Single row per event (#494 b B2 — the F2 class sweep's missed
        # sibling: the echo duplicated the skip label, no dump between).
        skip "dd9 import failed"
    fi

    echo ""
    echo "--- DD7. lifecycle + suite-wide EPERM sweep ---"
    check "DD7: ddev restart" \
        OC_DD2 'ddev restart >/tmp/dd7.log 2>&1'
    # Issue #51: registry-driven ddev runs from a directory the opencode
    # user cannot search — the developer's $HOME (0750 dev-owned) being the
    # natural one for `ddev poweroff` — made ddev's compose loader die on
    # os.Getwd() -> stat(".") with 'error in parsing "compose-spec.json":
    # stat .: permission denied' (warning per project, stop still worked).
    # The ddev() function inherits that cwd via sudo; bin/ddev-as-opencode
    # now probes it and falls back to the opencode home with a stderr
    # note. This is the real transport: dev shell -> ddev() -> sudoers
    # helper -> real ddev, against the live dd2 project.
    # NB: since the ancestor-traversal fix the kit grants g:opencode:--x
    # on /home/dev whenever a registered root lives under it (DD1 does
    # exactly that), so $HOME itself is now SEARCHABLE for the agent:
    # stopping from there runs clean WITHOUT the fallback note (strictly
    # better — that is the fix working). The note itself is
    # regression-tested from ~/locked: a 700 dir the kit never grants on
    # (sibling branch, not an ancestor of any root).
    E 'mkdir -p /home/dev/locked && chmod 700 /home/dev/locked'
    check "DD7: ddev stop by name from the dev's home (#51 + traversal fix)" \
        DEVSH 'cd ~ && ddev stop dd2 >/tmp/dd7-stop.log 2>&1'
    check "DD7: no compose-spec warning from the x-only home cwd (#51)" \
        E 'test -z "$(grep -s "compose-spec.json" /tmp/dd7-stop.log)"'
    check "DD7: no fallback note from the now-traversable home (traversal fix)" \
        E 'test -z "$(grep -s "not accessible to the opencode user" /tmp/dd7-stop.log)"'
    check "DD7: ddev stop works from an ungranted dir too (#51)" \
        DEVSH 'cd ~/locked && ddev stop dd2 >/tmp/dd7-locked.log 2>&1'
    check "DD7: the fallback note names the run directory (#51)" \
        E 'grep -q "not accessible to the opencode user" /tmp/dd7-locked.log'
    check "DD7: ddev delete -Oy" \
        OC_DD2 'ddev delete -Oy >/tmp/dd7.log 2>&1'
    # EXCLUDED logs hold EXPECTED EPERM text: dd13-start1 (the DD13
    # tripwire asserts that exact bootstrap EPERM), dd2-config (the burn-in
    # Finding-1 chmod warning from `ddev config`).
    check "DD7: zero 'operation not permitted' across the suite log" \
        E '_s=$(grep -il "operation not permitted" /tmp/dd2-start.log /tmp/dd2-restart.log /tmp/dd2-handover.log /tmp/dd7.log /tmp/dd7-stop.log /tmp/dd9.log /tmp/dd10-*.log /tmp/dd11-*.log /tmp/dd12-*.log 2>/dev/null); test -z "$_s"'
fi

if [ "$_daemon_ok" = true ]; then
    echo ""
    echo "--- DD15. ddev-migrate loops with REAL ddev (b14a198 regression) ---"
    # test-environment-fidelity.md §4.2: the stdin-drain production bug lived
    # in the ddev-migrate loops — loops the real-binary suite never drove
    # (the fake-ddev tier covers them via run.sh §2c). Both loops run here
    # against the REAL ddev. Two projects per loop: with the bug only the
    # FIRST project was processed per run — one project cannot distinguish.

    # (a) export loop, dev side: two projects with DEV-owned .ddev, created
    #     by real `ddev config` AS the dev user (registers into the dev
    #     registry; config needs no daemon). The container's dev user has
    #     NO docker daemon, so every `ddev start` inside the loop fails —
    #     expected: the assertion is that the loop REACHES both projects
    #     (announcement + FAIL manifest entry each) instead of breaking on
    #     the first failing child. MUST run before (b): the export picks
    #     up the NEWEST dump directory on resume. NB: this scenario cannot
    #     catch the stdin-drain itself — real ddev only probes stdin once
    #     a command PROGRESSES (prompt/TUI machinery), and start dies on
    #     the missing daemon long before that. The drain regression is
    #     proven by (b) with real successful starts (mutation-verified:
    #     stripping the </dev/null makes only project 1 import) plus the
    #     unit fake's DDEV_EAT_STDIN contract (test-ddev-migrate.sh).
    E 'sudo -u dev mkdir -p /var/www/vhosts/dd-mig-1 /var/www/vhosts/dd-mig-2'
    E 'sudo -u dev env HOME=/home/dev DDEV_NO_INSTRUMENTATION=true sh -c "cd /var/www/vhosts/dd-mig-1 && ddev config --project-type=php --webserver-type=apache-fpm --docroot=public --auto >/tmp/ddm-devcfg1.log 2>&1"'
    E 'sudo -u dev env HOME=/home/dev DDEV_NO_INSTRUMENTATION=true sh -c "cd /var/www/vhosts/dd-mig-2 && ddev config --project-type=php --webserver-type=apache-fpm --docroot=public --auto >/tmp/ddm-devcfg2.log 2>&1"'
    check "DD15: dev-side ddev config completes for both projects (no daemon needed)" \
        E 'grep -q "Configuration complete" /tmp/ddm-devcfg1.log && grep -q "Configuration complete" /tmp/ddm-devcfg2.log'
    check "DD15: both projects registered in the DEV registry" \
        E 'grep -q "approot: /var/www/vhosts/dd-mig-1" /home/dev/.ddev/project_list.yaml && grep -q "approot: /var/www/vhosts/dd-mig-2" /home/dev/.ddev/project_list.yaml'
    check "DD15: .ddev dev-owned (export reaches real ddev, not the handover SKIP)" \
        E 'test "$(stat -c %U /var/www/vhosts/dd-mig-1/.ddev)" = dev && test "$(stat -c %U /var/www/vhosts/dd-mig-2/.ddev)" = dev'
    # Exit code 1 is EXPECTED here (nothing exports: every start fails).
    E 'sudo sh /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate export dev /var/www/vhosts >/tmp/ddm-exp.log 2>&1 || true'
    check "DD15: export loop announces BOTH projects (loop survival)" \
        E 'grep -q "exporting dd-mig-1" /tmp/ddm-exp.log && grep -q "exporting dd-mig-2" /tmp/ddm-exp.log'
    check "DD15: real ddev start invoked per project (fails: dev owns no daemon here)" \
        E 'test "$(grep -c "FAILED: ddev start" /tmp/ddm-exp.log)" = 2'
    check "DD15: manifest records FAIL for BOTH projects (loop survived)" \
        E 'd=$(ls -1d /var/backups/opencode-permissions-kit/ddev-migration-2*/manifest.conf | sort | tail -1) && grep -q "^FAIL|dd-mig-1|" "$d" && grep -q "^FAIL|dd-mig-2|" "$d"'

    # (b) import loop, opencode side (green path): two projects registered
    #     for opencode via the ddev() transport, plus a fabricated dump
    #     directory in the exact layout a real export finalizes (OK entries
    #     + dumps, opencode-owned 750/640) — then the REAL ddev-migrate
    #     import, whose loop stdin IS manifest.conf (the b14a198 twin).
    #     The starts SUCCEED here, so real ddev reaches its stdin probing:
    #     mutation-verified that stripping </dev/null from the loop's
    #     ddev start flips 'reached project 2' to FAIL (first-only import).
    OC_DDI1() { OC_CWD=/var/www/vhosts/dd-imp-1 OC "$1"; }
    OC_DDI2() { OC_CWD=/var/www/vhosts/dd-imp-2 OC "$1"; }
    E 'sudo -u dev mkdir -p /var/www/vhosts/dd-imp-1 /var/www/vhosts/dd-imp-2'
    DEVSH 'cd /var/www/vhosts/dd-imp-1 && ddev config --project-type=php --webserver-type=apache-fpm --docroot=public --auto >/tmp/ddm-occfg1.log 2>&1'
    DEVSH 'cd /var/www/vhosts/dd-imp-2 && ddev config --project-type=php --webserver-type=apache-fpm --docroot=public --auto >/tmp/ddm-occfg2.log 2>&1'
    check "DD15: import-loop projects configured via the ddev() transport (opencode-owned .ddev)" \
        E 'test "$(stat -c %U /var/www/vhosts/dd-imp-1/.ddev)" = opencode && test "$(stat -c %U /var/www/vhosts/dd-imp-2/.ddev)" = opencode'
    E 'sudo mkdir -p /var/backups/opencode-permissions-kit/ddev-migration-ddimp'
    E 'sudo sh -c "printf \"CREATE TABLE ddimp_mark_1 (id INT);\n\" | gzip > /var/backups/opencode-permissions-kit/ddev-migration-ddimp/dd-imp-1.sql.gz"'
    E 'sudo sh -c "printf \"CREATE TABLE ddimp_mark_2 (id INT);\n\" | gzip > /var/backups/opencode-permissions-kit/ddev-migration-ddimp/dd-imp-2.sql.gz"'
    E 'sudo sh -c "printf \"OK|dd-imp-1|/var/www/vhosts/dd-imp-1|dd-imp-1.sql.gz\nOK|dd-imp-2|/var/www/vhosts/dd-imp-2|dd-imp-2.sql.gz\n\" > /var/backups/opencode-permissions-kit/ddev-migration-ddimp/manifest.conf"'
    E 'sudo chown -R opencode:opencode /var/backups/opencode-permissions-kit/ddev-migration-ddimp && sudo chmod 750 /var/backups/opencode-permissions-kit/ddev-migration-ddimp && sudo chmod 640 /var/backups/opencode-permissions-kit/ddev-migration-ddimp/*'
    check "DD15: ddev-migrate import exits 0 (real ddev start + import-db per project)" \
        E 'sudo sh /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate import /var/backups/opencode-permissions-kit/ddev-migration-ddimp >/tmp/ddm-imp.log 2>&1'
    check "DD15: import reports both databases" \
        E 'grep -q "imported 2 database(s)" /tmp/ddm-imp.log'
    check "DD15: import loop reached project 1 (mark table present)" \
        OC_DDI1 'ddev export-db -f=/tmp/ddm-out1.sql.gz >/dev/null 2>&1 && zcat /tmp/ddm-out1.sql.gz | grep -q ddimp_mark_1'
    check "DD15: import loop reached project 2 (b14a198 regression)" \
        OC_DDI2 'ddev export-db -f=/tmp/ddm-out2.sql.gz >/dev/null 2>&1 && zcat /tmp/ddm-out2.sql.gz | grep -q ddimp_mark_2'

    # Cleanup: dd-imp projects (containers + volumes), fixture dirs, dump
    # dirs. The dev-side registry entries stay — ddev delete would need a
    # daemon the dev user does not have; the container is per-run anyway.
    OC 'ddev delete -Oy dd-imp-1 >/dev/null 2>&1 || true'
    OC 'ddev delete -Oy dd-imp-2 >/dev/null 2>&1 || true'
    E 'sudo rm -rf /var/www/vhosts/dd-mig-1 /var/www/vhosts/dd-mig-2 /var/www/vhosts/dd-imp-1 /var/www/vhosts/dd-imp-2 /var/backups/opencode-permissions-kit/ddev-migration-ddimp /var/backups/opencode-permissions-kit/ddev-migration-2* || true'
fi

if [ "$SITE_TIER" = "camino" ] && E 'test -d /opt/e2e/fixtures/camino' 2>/dev/null; then
    echo ""
    echo "--- DD10/DD11. real-site tier (camino) ---"
    if E 'test -f /opt/e2e/fixtures/camino/vendor/bin/typo3'; then
        E 'sudo cp -a /opt/e2e/fixtures/camino /var/www/vhosts/camino-e2e'
        E 'sudo chown -R dev:dev /var/www/vhosts/camino-e2e'
        # Model the kit's group baseline (fs-baseline.sh: g+w everywhere +
        # setgid on dirs): a fresh git checkout — what actions/checkout AND
        # any fresh clone produce — carries neither (git cannot store
        # them), so `cp -a` from the golden fixture reproduces the bare
        # checkout modes. The handover's dev-owned handback only re-asserts
        # g+w on the settings dirs, never setgid — but on a real machine
        # every registered project root HAS the baseline (dirs 2775), which
        # is what the DD10 mode check asserts. First GitHub run failed
        # exactly here (config/system came out 0775/0755, not 2775).
        E 'sudo chmod -R g+w /var/www/vhosts/camino-e2e && sudo find /var/www/vhosts/camino-e2e -type d -exec chmod g+s {} +'
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/camino-e2e >/tmp/dd10-handover.log 2>&1'
        check "DD10: handover leaves settings dev-owned (flag committed)" \
            E 'test "$(stat -c %U /var/www/vhosts/camino-e2e/config/system)" = dev'
        check "DD10: .ddev opencode-owned after handover" \
            E 'test "$(stat -c %U /var/www/vhosts/camino-e2e/.ddev)" = opencode'
        if OC_CAM 'ddev start >/tmp/dd10-start.log 2>&1'; then
            check "DD10: real site starts" \
                E 'grep -q "Successfully started" /tmp/dd10-start.log'
            check "DD10: settings dir keeps g+w through start (dev-owned mode, #25)" \
                E 'test "$(stat -c %a /var/www/vhosts/camino-e2e/config/system)" = "2775"'
            OC_CAM 'ddev import-db --file=/e2e-fixtures/camino/db.sql.gz >/tmp/dd10-imp.log 2>&1' ||
                echo "  ${YELLOW}NOTE${NC}  DD10: db import failed — site may show the install tool"
            E 'curl --resolve camino-e2e.local:8080:127.0.0.1 -fsS http://camino-e2e.local:8080/camino/ -o /tmp/dd10-front.html'
            check "DD10: frontend answers 200 (first real 'site works' assert)" \
                E 'test -s /tmp/dd10-front.html'
            check "DD10: frontend renders CMS content" \
                E 'grep -qiE "camino|typo3|permission kit" /tmp/dd10-front.html'
            check "DD10: settings.php exists and stays user-managed" \
                E 'test -f /var/www/vhosts/camino-e2e/config/system/settings.php && ! grep -q "ddev-generated" /var/www/vhosts/camino-e2e/config/system/settings.php'

            echo ""
            echo "--- DD11. two-owner reality on the live site ---"
            if DEVSH 'cd /var/www/vhosts/camino-e2e && ddev restart >/tmp/dd11-restart.log 2>&1'; then
                check "DD11: developer-side restart through ddev() works while running" \
                    E 'grep -qE "Successfully started|Restarted" /tmp/dd11-restart.log'
            else
                # One failure per event (issue #480 F33 — see DD4).
                echo "  ${RED}FAIL${NC}  DD11: developer-side restart failed:"
                failures=$((failures + 1))
                E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd11-restart.log 2>/dev/null | tail -10' || true
            fi
            E 'curl --resolve camino-e2e.local:8080:127.0.0.1 -fsS http://camino-e2e.local:8080/camino/ -o /tmp/dd11-front.html'
            check "DD11: site still answers 200 after the dev restart" \
                E 'test -s /tmp/dd11-front.html'
            check "DD11: dev can edit the settings file (#25 regression)" \
                DEVSH 'cd /var/www/vhosts/camino-e2e && printf "\n// dd11 edit\n" >> config/system/settings.php'
            OC_CAM 'ddev delete -Oy >/dev/null 2>&1' || true
        else
            echo "  ${YELLOW}SKIP${NC}  DD10: site start failed — output:"
            E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd10-start.log 2>/dev/null | tail -15' || true
            skip "camino start failed"
        fi
    else
        echo "  ${YELLOW}SKIP${NC}  DD10/DD11: golden image lacks the camino master (built without site tier?)"
        skip "camino master missing"
    fi
elif [ "$SITE_TIER" = "camino" ]; then
    echo ""
    echo "  ${YELLOW}SKIP${NC}  site tier requested but master absent — rebuild with --fresh"
    skip "camino master missing"
fi

if [ "$SITE_TIER" = "camino" ]; then
    echo ""
    echo "--- DD12. git flow against the bare origin ---"
    E 'sh /home/dev/repo/tests/e2e/fixtures/make-bare-origin.sh /tmp/dd12-origin /home/dev/repo/tests/e2e/fixtures/camino/site >/tmp/dd12-gen.log 2>&1'
    if E 'test -f /tmp/dd12-origin/HEAD'; then
        # (a) dev-owned default: clone as dev, handover, all branch switches free.
        E 'git clone -q /tmp/dd12-origin /var/www/vhosts/dd12-proj'
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd12-proj >/dev/null 2>&1'
        check "DD12: dev-owned: top-level branch switch is free (the promise)" \
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q feature/top-level && test ! -f LICENSE && grep -q feature/top-level README.md'
        check "DD12: dev-owned: settings-tree switch is free" \
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q feature/settings && grep -q marker config/system/settings.php'
        check "DD12: dev-owned: .ddev-tree switch is free (group-writable .ddev)" \
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q feature/ddev-tree && test ! -f .ddev/commands/host/hello && git checkout -q main && test -z "$(git status --porcelain)"'

        # (b) handover-mode tripwire (§7.2 12.2): bootstrap root opencode-owned
        #     -> a top-level switch must hit the documented unlink EPERM.
        #     sed runs as root for determinism (the issue #94 heal makes
        #     .ddev/config.yaml dev-editable too).
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings off >/dev/null 2>&1'
        E 'sudo sed -i "/^disable_settings_management:/d" /var/www/vhosts/dd12-proj/.ddev/config.yaml'
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd12-proj >/dev/null 2>&1'
        check "DD12: handover mode: bootstrap root is opencode-owned (tripwire setup)" \
            E 'test "$(stat -c %U /var/www/vhosts/dd12-proj)" = opencode'
        check_fail "DD12: handover mode: top-level switch hits unlink EPERM (documented pain)" \
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q main 2>/dev/null; git checkout -q feature/top-level'
        # Recover the possibly half-switched tree before the next section.
        DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q -f main && git clean -qfd' || true

        # (c) back to dev-owned: the same switch now succeeds. The tripwire's
        # sed-delete + the handover's re-append leave the TRACKED
        # .ddev/config.yaml dirty (position differs from the committed flag
        # line) — restore the committed state (the fixture commits the flag,
        # i.e. exactly what dev-owned mode wants) so switch assertions and
        # config.yaml-touching branches stay clean.
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings on >/dev/null 2>&1'
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd12-proj >/dev/null 2>&1'
        E 'git -C /var/www/vhosts/dd12-proj checkout -q -- .'
        check "DD12: after dev-owned handover the same switch succeeds" \
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q feature/top-level && test ! -f LICENSE && git checkout -q main && test -z "$(git status --porcelain)"'

        # (d) agent-side git on a dev-owned clone (#17: safe.directory).
        check "DD12: agent git log works on the dev-owned tree (#17)" \
            OC 'git -C /var/www/vhosts/dd12-proj log --oneline -1'

        # (e) pull-while-running: git replaces tracked .ddev content, ddev
        #     must survive it (restart, not a broken tree).
        if OC_DD12 'ddev start >/tmp/dd12-start.log 2>&1'; then
            DEVSH 'cd /var/www/vhosts/dd12-proj && git checkout -q feature/ddev-tree && git checkout -q main' &&
                _dd12_sw=0 || _dd12_sw=1
            check "DD12: checkout inside the running project's .ddev works" \
                test "$_dd12_sw" = 0
            if DEVSH 'cd /var/www/vhosts/dd12-proj && ddev restart >/tmp/dd12-restart.log 2>&1'; then
                check "DD12: ddev survives git's .ddev file replacement (restart)" \
                    E 'grep -qE "Successfully started|Restarted" /tmp/dd12-restart.log'
            else
                # One failure per event (issue #480 F33 — see DD4).
                echo "  ${RED}FAIL${NC}  DD12: restart after .ddev checkout failed:"
                failures=$((failures + 1))
                E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd12-restart.log 2>/dev/null | tail -10' || true
            fi
            OC_DD12 'ddev delete -Oy >/dev/null 2>&1' || true
        else
            echo "  ${YELLOW}SKIP${NC}  DD12: project start failed"
            E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd12-start.log 2>/dev/null | tail -10' || true
            skip "dd12 start failed"
        fi
    else
        echo "  ${YELLOW}SKIP${NC}  DD12: bare-origin generator failed"
        E 'cat /tmp/dd12-gen.log 2>/dev/null' || true
        skip "bare origin missing"
    fi
fi

echo ""
echo "--- DD13. ddev config on a fresh empty dir (2026-08-22 burn-in) ---"
E 'sudo -u dev mkdir -p /var/www/vhosts/dd13-proj'
DEVSH 'cd /var/www/vhosts/dd13-proj && ddev config --php-version 8.3 --project-type=typo3 --docroot=public --webserver-type=apache-fpm --project-tld local >/tmp/dd13-config.log 2>&1'
check "DD13: config completes despite the settings chmod warning" \
    E 'grep -q "Configuration complete" /tmp/dd13-config.log'
check "DD13: .ddev opencode-owned (ddev-created)" \
    E 'test "$(stat -c %U /var/www/vhosts/dd13-proj/.ddev)" = opencode'
check "DD13: .ddev/config.yaml group-writable right after config (Finding 1 fixed — issue #94 heal)" \
    E 'test -n "$(find /var/www/vhosts/dd13-proj/.ddev/config.yaml -maxdepth 0 -perm -g+w)"'
check "DD13: dev can edit .ddev/config.yaml right after config (Finding 1 fixed — issue #94 heal)" \
    DEVSH 'cd /var/www/vhosts/dd13-proj && printf "\n" >> .ddev/config.yaml'
# issue #149 finding 1: dev-owned mode (on since DD12) flags the project
# the moment `ddev config` creates it — no silent handover-model state
# until the next root-run scan (the stamp-skipped update never got there).
check "DD13: dev-owned flag written right after config (issue #149 finding 1)" \
    E 'grep -q "^disable_settings_management: true" /var/www/vhosts/dd13-proj/.ddev/config.yaml'
check "DD13: hook prints the commit-it note with the flag" \
    E 'grep -q "commit it" /tmp/dd13-config.log'
# Burn-in tripwire (the pre-#149 state, now explicitly constructed): strip
# the hook-written flag as root — an unflagged dev-owned bootstrap root
# must still fail EPERM on start and print the hook hint.
E 'sudo sed -i "/^disable_settings_management:/d" /var/www/vhosts/dd13-proj/.ddev/config.yaml'
DEVSH 'cd /var/www/vhosts/dd13-proj && ddev start >/tmp/dd13-start1.log 2>&1' && _dd13_first=0 || _dd13_first=1
check "DD13: first start prints the bootstrap hint (hook promise)" \
    E 'grep -q "hint: fresh typo3 clone" /tmp/dd13-start1.log'
check "DD13: TRIPWIRE first start fails EPERM without the flag (burn-in flow)" \
    test "$_dd13_first" = 1
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd13-proj >/tmp/dd13-handover.log 2>&1'
check "DD13: handover re-writes the dev-owned flag (durable fix)" \
    E 'grep -q "^disable_settings_management: true" /var/www/vhosts/dd13-proj/.ddev/config.yaml'
check "DD13: dev can edit .ddev/config.yaml after handover" \
    DEVSH 'cd /var/www/vhosts/dd13-proj && printf "# dd13 edit\n" >> .ddev/config.yaml'
check "DD13: root stays dev-owned (dev-owned mode)" \
    E 'test "$(stat -c %U /var/www/vhosts/dd13-proj)" = dev'
if OC_DD13 'ddev start >/tmp/dd13-start2.log 2>&1'; then
    check "DD13: start succeeds after handover (burn-in end state)" \
        E 'grep -q "Successfully started" /tmp/dd13-start2.log'
    # issue #149 finding 2: the AGENT-side start above left ddev-written
    # .ddev content with the ACL mask capped (no dev hook on this side —
    # the #94 edge case). opk status must surface the gap per project,
    # and the dev's own ddev() hook must heal it on the next run.
    # 0.0.48b W1: status.sh carries its verdict in the exit code (1/2 on
    # findings, issue #158) — chaining the grep on `&&` made this check
    # fail whenever detection WORKED (the asserted warn row itself forces
    # exit 2). Semicolon: the report's rc is not under test here, its
    # content is (same shape as run.sh's leak-scan audit-log check).
    check "DD13: opk status detects the agent-side group-write gap (issue #149 finding 2)" \
        E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/status.sh >/tmp/dd13-status1.log 2>&1; grep -q "dd13-proj/.ddev: group-write missing" /tmp/dd13-status1.log'
    DEVSH 'cd /var/www/vhosts/dd13-proj && ddev restart >/tmp/dd13-restart.log 2>&1'
    check "DD13: dev-side ddev command heals the gap (hook reshare)" \
        E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/status.sh >/tmp/dd13-status2.log 2>&1; test -s /tmp/dd13-status2.log && ! grep -q "dd13-proj/.ddev: group-write missing" /tmp/dd13-status2.log'
    # issue #279: the re-cap is not limited to tree-creating commands —
    # through ddev 1.25.5, real ddev chmodded .ddev/commands/** during
    # EVERY in-project invocation (describe included). The #279 circle
    # with real ddev: an agent-side describe re-capped a freshly healed
    # command file, status flagged it again, and a dev-side describe
    # (NON-tree command, pre-#279 hooks did not heal those) must heal it
    # via the per-command tail heal. On ddev >= 1.25.6 the gap is
    # planted by the suite instead (probe below). The planted DIR gets
    # g+w too, so a status flag can only come from the FILE (the first
    # run had the dir 0755 — a false flag source). Fixture-landed check
    # + mode probes diagnose a plant or invocation failure loudly;
    # E2E_KEEP=1 keeps the container.
    E 'sudo mkdir -p /var/www/vhosts/dd13-proj/.ddev/commands/web && sudo chown opencode:opencode /var/www/vhosts/dd13-proj/.ddev/commands/web && sudo chmod 775 /var/www/vhosts/dd13-proj/.ddev/commands/web && printf "#!/bin/sh\necho dd13cmd\n" | sudo tee /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd >/dev/null && sudo chown opencode:opencode /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd && sudo chmod 775 /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd'
    check "DD13: fixture landed — command file is opencode-owned 775 (issue #279)" \
        E 'test "$(stat -c %U /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd)" = opencode && test "$(stat -c %a /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd)" = 775'
    OC_DD13 'ddev describe >/tmp/dd13-describe1.log 2>&1; echo "describe-rc=$?" >>/tmp/dd13-describe1.log'
    E 'stat -c "diag after agent describe: %a %U %n" /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd 2>&1; tail -2 /tmp/dd13-describe1.log 2>&1'
    # ddev 1.25.6 (released 2026-11-20, ddev issue #9031 / PR #9032) fixed
    # the #279 re-cap upstream: custom command files KEEP their group-write
    # bit and ACLs across every invocation. Probe the OBSERVED mode rather
    # than parsing versions — CI can pin DDEV_VERSION below 1.25.6, where
    # real ddev still re-caps:
    #   g+w intact (>= 1.25.6): pin the fixed upstream behavior, then plant
    #   the pre-1.25.6 gap ourselves (owner chmod g-w — the exact operation
    #   ddev's command walk used to perform as the file owner), so the
    #   kit's own machinery (status detection + hook heal) stays under
    #   test on every ddev version.
    #   g+w gone (< 1.25.6): the original #279 circle — real ddev planted
    #   the gap, nothing to simulate.
    if E 'test -n "$(find /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd -maxdepth 0 -perm -g+w)"'; then
        check "DD13: agent-side describe keeps g+w (ddev >= 1.25.6 fixed the re-cap upstream, issue #279)" \
            E 'test -n "$(find /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd -maxdepth 0 -perm -g+w)" && grep -q "describe-rc=0" /tmp/dd13-describe1.log'
        OC_DD13 'chmod g-w /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd'
        E 'stat -c "diag planted gap: %a %U %n" /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd'
    else
        check "DD13: agent-side describe re-caps the command file (real ddev < 1.25.6, issue #279)" \
            E 'test -z "$(find /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd -maxdepth 0 -perm -g+w)"'
    fi
    check "DD13: opk status flags the re-capped tree again (issue #279)" \
        E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/status.sh >/tmp/dd13-status3.log 2>&1; grep -q "dd13-proj/.ddev: group-write missing" /tmp/dd13-status3.log'
    DEVSH 'cd /var/www/vhosts/dd13-proj && type ddev >/tmp/dd13-type.log 2>&1; ddev describe >/tmp/dd13-describe2.log 2>&1; echo "describe-rc=$?" >>/tmp/dd13-describe2.log; stat -c "diag after dev describe: %a %U %n" .ddev/commands/web/dd13cmd >>/tmp/dd13-describe2.log 2>&1'
    E 'cat /tmp/dd13-type.log /tmp/dd13-describe2.log 2>/dev/null | tail -6'
    check "DD13: dev-side describe (non-tree command) heals — the hook follows every command (issue #279)" \
        E 'test -n "$(find /var/www/vhosts/dd13-proj/.ddev/commands/web/dd13cmd -maxdepth 0 -perm -g+w)"'

    echo ""
    echo "--- DD14. ddev composer create-project (exit-23 burn-in finding) ---"
    if [ "${E2E_DDEV_SKIP_CREATE:-0}" != "1" ]; then
        # Root cause (diagnosed 2026-08-22): create-project moves the created
        # project with `rsync -rltgopD` — `-o/-g` chowns the composer root,
        # which only works when the ddev user OWNS it. In dev-owned mode the
        # root belongs to dev, so as opencode rsync dies with
        # "chown \"/var/www/html/.\" failed: Operation not permitted" (23).
        # Handover mode (root opencode-owned) works. Both sides asserted.
        check_fail "DD14: TRIPWIRE create-project fails in dev-owned mode (rsync chown EPERM — Finding 2)" \
            OC_DD13 'ddev composer create-project "typo3/cms-base-distribution:^14" >/tmp/dd14-devowned.log 2>&1'
        OC_DD13 'ddev exec rm -rf /tmp/cp-* >/dev/null 2>&1' || true
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings off >/dev/null 2>&1'
        E 'sudo sed -i "/^disable_settings_management:/d" /var/www/vhosts/dd13-proj/.ddev/config.yaml'
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd13-proj >/dev/null 2>&1'
        check "DD14: handover mode: root handed to opencode (create-project precondition)" \
            E 'test "$(stat -c %U /var/www/vhosts/dd13-proj)" = opencode'
        # The failed dev-owned attempt left partial files behind; ddev only
        # allows [AdditionalConfiguration.php LocalConfiguration.php public]
        # beside .ddev for create-project (checkForComposerCreateAllowedPaths)
        # — the exact recovery situation from the burn-in. Clean up.
        E 'sudo sh -c "cd /var/www/vhosts/dd13-proj && find . -mindepth 1 -maxdepth 1 ! -name .ddev -exec rm -rf {} +"'
        if OC_DD13 'ddev composer create-project "typo3/cms-base-distribution:^14" >/tmp/dd14.log 2>&1'; then
            check "DD14: handover mode: create-project exits 0" true
            check "DD14: composer.lock + vendor + public/index.php landed completely" \
                E 'test -f /var/www/vhosts/dd13-proj/composer.lock && test -f /var/www/vhosts/dd13-proj/public/index.php'
        else
            echo "  ${RED}FAIL${NC}  DD14: create-project failed even with opencode-owned root — full tail:"
            E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd14.log | tail -25' || true
            failures=$((failures + 1))
        fi
    else
        skip "DD14 skipped (E2E_DDEV_SKIP_CREATE=1)"
    fi
    OC_DD13 'ddev delete -Oy >/dev/null 2>&1' || true
else
    echo "  ${YELLOW}SKIP${NC}  DD13: second start failed — output:"
    E 'sed "s/\x1b\[[0-9;]*m//g" /tmp/dd13-start2.log 2>/dev/null | tail -15' || true
    skip "dd13 second start failed"
fi

# Leave the kit in its default state for subsequent runs.
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings on >/dev/null 2>&1' || true

echo ""
echo "--- DD16. unmapped-type clones (issue #149 finding 5) ---"
# maho (dir type, app/etc) and symfony (root-file type, .env.local at the
# root): cloned dev-owned + unflagged, both used to fail `ddev start` with
# a cryptic EPERM — no kit handover, no hint (the map knew typo3/drupal/
# backdrop/magento only). Now: the hook hint names the one-command fix
# BEFORE the failure, handover (mode on) flags the project and keeps
# everything dev-owned, and the real start succeeds.
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes ddev-settings on >/dev/null 2>&1'
E 'sudo mkdir -p /var/www/vhosts/dd16-maho/app/etc /var/www/vhosts/dd16-maho/.ddev && sudo chown -R dev:dev /var/www/vhosts/dd16-maho && printf "type: maho\n" > /var/www/vhosts/dd16-maho/.ddev/config.yaml && printf "<localxml/>\n" > /var/www/vhosts/dd16-maho/app/etc/local.xml && chmod 2775 /var/www/vhosts/dd16-maho'
DEVSH 'cd /var/www/vhosts/dd16-maho && ddev start >/tmp/dd16-maho1.log 2>&1' && _dd16_maho=0 || _dd16_maho=1
check "DD16: TRIPWIRE unflagged maho clone start fails EPERM (app/etc chmod)" \
    test "$_dd16_maho" = 1
check "DD16: maho clone prints the settings-dir hint (hook promise)" \
    E 'grep -q "hint: this maho project" /tmp/dd16-maho1.log'
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd16-maho >/dev/null 2>&1'
check "DD16: handover flags the maho project (durable fix)" \
    E 'grep -q "^disable_settings_management: true" /var/www/vhosts/dd16-maho/.ddev/config.yaml'
check "DD16: maho settings dir + root stay dev-owned (flagged)" \
    E 'test "$(stat -c %U /var/www/vhosts/dd16-maho/app/etc)" = dev && test "$(stat -c %U /var/www/vhosts/dd16-maho)" = dev'
# The web container itself dies on the empty exotic-type fixture (type
# nginx template, no app files) — a ddev quirk OUTSIDE the kit's scope.
# The DD16 promise is the PERMISSION stage: start must get past the
# settings chmod (no EPERM) and reach the container stage.
OC_DD16M 'ddev start >/tmp/dd16-maho2.log 2>&1' || true
check "DD16: maho start passes the settings stage (no chmod EPERM after handover)" \
    E '! grep -qiE "could not change permissions|operation not permitted" /tmp/dd16-maho2.log'
check "DD16: maho start reaches the container stage (settings chmod behind us)" \
    E 'grep -qE "Waiting for containers to become ready|Successfully started" /tmp/dd16-maho2.log'
OC_DD16M 'ddev delete -Oy >/dev/null 2>&1' || true

# ddev v1.25.5 (upstream PR #8828) injects a type-specific Symfony CLI
# install into the web image build; its apt-get update dies inside the
# suite's nested-userns inner daemon (apt's sandbox setgroups(65534)
# hits an unmapped gid — EINVAL; log signature: "E: setgroups 65534
# failed - setgroups (22: Invalid argument)") before the container
# stage this leg greps for. The fixture disables apt's build-time sandbox via a user
# pre.Dockerfile: user pre.* content is emitted BEFORE ddev's injected
# extra content (WriteBuildDockerfile ordering), while a plain web-build
# Dockerfile would land AFTER it — too late. Not a kit regression;
# single-layer rootless hosts build the same project fine (#288).
E 'sudo mkdir -p /var/www/vhosts/dd16-symfony/.ddev/web-build && sudo chown -R dev:dev /var/www/vhosts/dd16-symfony && printf "type: symfony\n" > /var/www/vhosts/dd16-symfony/.ddev/config.yaml && printf "RUN echo \047APT::Sandbox::User \042root\042;\047 > /etc/apt/apt.conf.d/99-no-sandbox\n" > /var/www/vhosts/dd16-symfony/.ddev/web-build/pre.Dockerfile && chmod 2775 /var/www/vhosts/dd16-symfony'
DEVSH 'cd /var/www/vhosts/dd16-symfony && ddev start >/tmp/dd16-symfony1.log 2>&1' && _dd16_sym=0 || _dd16_sym=1
check "DD16: TRIPWIRE unflagged symfony clone start fails EPERM (root chmod)" \
    test "$_dd16_sym" = 1
check "DD16: symfony clone prints the root-file hint (hook promise)" \
    E 'grep -q "hint: this symfony project" /tmp/dd16-symfony1.log'
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes handover /var/www/vhosts/dd16-symfony >/dev/null 2>&1'
check "DD16: handover flags the symfony project (durable fix)" \
    E 'grep -q "^disable_settings_management: true" /var/www/vhosts/dd16-symfony/.ddev/config.yaml'
check "DD16: symfony root stays dev-owned after the flagged handover" \
    E 'test "$(stat -c %U /var/www/vhosts/dd16-symfony)" = dev'
# Same as maho above: the permission stage is the DD16 promise (the empty
# fixture's web container dies on ddev's type template, outside kit scope).
OC_DD16S 'ddev start >/tmp/dd16-symfony2.log 2>&1' || true
check "DD16: symfony start passes the settings stage (no root chmod EPERM)" \
    E '! grep -qiE "could not change permissions|operation not permitted" /tmp/dd16-symfony2.log'
check "DD16: symfony start reaches the container stage (root chmod behind us)" \
    E 'grep -qE "Waiting for containers to become ready|Successfully started" /tmp/dd16-symfony2.log'
OC_DD16S 'ddev delete -Oy >/dev/null 2>&1' || true

e2e_finish
