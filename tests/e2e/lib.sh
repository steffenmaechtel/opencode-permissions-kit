#!/bin/sh
# tests/e2e/lib.sh — shared scaffolding for the e2e suites.
# Sourced (not executed) by run.sh, run-docker-rootless.sh and run-ddev.sh.
# The runners set the E2E_* knobs, then call the helpers below. Kept in one
# file so the three suites cannot drift apart in their build/cache/check
# plumbing.
#
# Knobs (set BEFORE sourcing):
#   E2E_IMAGE        docker image tag           (default: opencode-e2e)
#   E2E_CONTAINER    container name base        (default: opencode-e2e-test).
#                    The effective name gets the checkout's path appended
#                    (issue #366: two worktrees on one docker daemon must
#                    not share a container name); an exported value wins
#                    and composes with that suffix.
#   E2E_DOCKERFILE   Dockerfile name            (default: Dockerfile)
#   E2E_RUN_ARGS     extra `docker run` args    (default: none)
#   E2E_CMD          command for `docker run`   (default: sleep infinity)
#   E2E_SYSTEMD      1 = systemd-as-PID1 container (rootless suite). e2e_start_container
#                    then auto-detects the OUTER docker layout (rootful vs
#                    rootless) and builds the cgroup args accordingly.
#   E2E_SKIP_BUILD   1 = e2e_start_container runs the EXISTING E2E_IMAGE
#                    without building (golden-image cache path of the
#                    run-ddev.sh suite; the image was setuid-guarded at
#                    build time — DD0 re-asserts it on every boot).
#   E2E_DEBUG        1 = keep the container on failure for inspection
#   E2E_KEEP         1 = keep the container after ANY run (fast iteration:
#                    exec manual retries inside it; the next run removes the
#                    leftover itself, see e2e_start_container)
#   E2E_OLD_VERSION  pinned old opencode for the upgrade test
#                    (default: 1.18.15; only fetched if e2e_fetch_old is called).
#                    With the 2.x default under test this makes the upgrade
#                    check cover the 1.x -> 2.x path (issue #197) — exactly
#                    what the production machines went through.
#   E2E_GIT_CHANNEL  git source of the e2e image: 'distro' (default — the
#                    base image's apt git, 2.43 on noble) or 'latest' (the
#                    current git-core PPA release, resolved at BUILD time,
#                    issue #118). Forwarded as --build-arg GIT_CHANNEL to
#                    both Dockerfiles; non-distro channels get an image-tag
#                    suffix so local channel switches keep both images
#                    cached. CI matrices the plain e2e suite over both
#                    channels (the #116 unreadable-CWD fatal only existed
#                    on git >= 2.55 — invisible at the distro floor).
#   E2E_BASE_IMAGE  base image reference of the e2e image
#                    (default: ubuntu:24.04). Forwarded as a build arg
#                    (BASE_IMAGE, ARG before FROM) to both Dockerfiles.
#                    CI sets it to the Google Docker Hub mirror
#                    (mirror.gcr.io/library/ubuntu:24.04): an
#                    auth.docker.io outage (504 on the anonymous token
#                    endpoint, 2026-10) kills every suite at metadata
#                    resolution, before a single check runs. Local runs
#                    stay on docker.io.
#   E2E_BUILD_NETWORK  docker build --network mode for the image build
#                    (default: EMPTY = docker's default bridge, unchanged
#                    local behavior). CI sets 'host': RUN steps inside the
#                    build bridge intermittently lost DNS (apt hosts
#                    unresolvable, 2026-11) while the runner's OWN resolver
#                    worked in the same run — host networking shares it.
#   E2E_APT_ARCHIVE_MIRROR  apt archive host for the e2e image (default:
#                    EMPTY = the base image's own archive.ubuntu.com
#                    sources). Deliberate hotfix escape kept for mirror
#                    outages (#467): CI does not set it — the build DNS
#                    resolver battery superseded the Azure-mirror route
#                    (the runners' DNS path failed for the ubuntu archive
#                    hosts in 2026-11, resolver-side — bridge AND host
#                    networking, while Azure-owned names resolved fine);
#                    it stays a working local operator escape for
#                    Azure-adjacent runners.
#   E2E_BUILD_RETRIES  retry count for the e2e image build after the
#                    first failed attempt (default: 3, 0 disables). Both
#                    builder paths retry through e2e_docker_build with a
#                    growing delay (15 s, 30 s, 45 s). The base image's
#                    metadata HEAD is the suites' registry flake point:
#                    mirror.gcr.io 429 rate-limit flakes (2026-12,
#                    shared CI egress) killed whole suites at "load
#                    metadata" before a single check ran, and the manual
#                    restart this loop automates fixed them every time.
#                    CI needs no setting — the default covers it.
#
# Daemon quirk (setuid): a docker daemon unpacking images through the
# containerd snapshotter — the kit's own rootless docker does this — can strip
# setuid bits from image layers, breaking sudo inside the e2e container.
# e2e_start_container detects this after the build and transparently rebuilds
# with the classic builder (DOCKER_BUILDKIT=0), so the suites run unchanged on
# the rootless daemon of an agent session AND on a rootful CI daemon.
#
# Exports used by the runner after the helpers run:
#   OC_VERSION, OC_BIN, OC_CACHE_DIR, OC_INSTALLER, OLD_VERSION, OLD_BIN,
#   TMP_PROJECT, E (docker exec helper), E2E_HOST_LAYOUT (rootful|rootless)

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

E2E_IMAGE="${E2E_IMAGE:-opencode-e2e}"
E2E_CONTAINER="${E2E_CONTAINER:-opencode-e2e-test}"
E2E_DOCKERFILE="${E2E_DOCKERFILE:-Dockerfile}"
E2E_RUN_ARGS="${E2E_RUN_ARGS:-}"
E2E_CMD="${E2E_CMD:-sleep infinity}"
E2E_SYSTEMD="${E2E_SYSTEMD:-0}"
E2E_SKIP_BUILD="${E2E_SKIP_BUILD:-0}"
E2E_DEBUG="${E2E_DEBUG:-0}"
E2E_KEEP="${E2E_KEEP:-0}"
E2E_OLD_VERSION="${E2E_OLD_VERSION:-1.18.15}"
# git channel knob (issue #118) — see the header block. Read before the
# image-tag suffix below is derived.
E2E_GIT_CHANNEL="${E2E_GIT_CHANNEL:-distro}"
# Base image knob — see the header block.
E2E_BASE_IMAGE="${E2E_BASE_IMAGE:-ubuntu:24.04}"
# Build network knob — see the header block. Forwarded verbatim as
# --network on both builder paths (e2e_start_container); empty = docker's
# default bridge.
E2E_BUILD_NETWORK="${E2E_BUILD_NETWORK:-}"
# Apt archive knob — see the header block. Forwarded as a build arg on both
# builder paths; empty = the base image's own apt sources.
E2E_APT_ARCHIVE_MIRROR="${E2E_APT_ARCHIVE_MIRROR:-}"
# Build retry knob — see the header block. Count of RETRIES after the
# first attempt (0 = one attempt, no retry). A non-integer is a config
# error and refuses loud at source: the runners source this lib, so the
# refusal lands before any suite starts on a broken setting.
E2E_BUILD_RETRIES="${E2E_BUILD_RETRIES:-3}"
case "$E2E_BUILD_RETRIES" in
    *[!0-9]* | "")
        echo "  ${RED}FAIL${NC} E2E_BUILD_RETRIES must be a non-negative integer (got: '$E2E_BUILD_RETRIES')"
        exit 1
        ;;
esac
# Pin the opencode version under test (e.g. E2E_OC_VERSION=1.18.15 for an
# explicit 1.x lane run, issue #197). Pinned versions are fetched on demand:
# 1.x from GitHub release assets, 2.x from the npm registry (2.x ships no
# GitHub assets — the channel the official v2 installer,
# https://opencode.ai/v2/install, resolves through). A pin is explicit
# intent and is never major-gated. Default (empty): resolve the current
# 2.x from the npm dist-tag 'latest' (the flip of issue #197 — 2.x is
# what the installations run; the -1x CI lanes pin 1.x explicitly,
# statically 1.19.6 since the 2026-12-03 releases/latest flip).
E2E_OC_VERSION="${E2E_OC_VERSION:-}"
E2E_HOST_LAYOUT="unknown"

# Non-distro git channels get an image-tag suffix (issue #118): the runners
# pin E2E_IMAGE before sourcing, so derive it here — a local distro run and
# an E2E_GIT_CHANNEL=latest run then keep both images cached instead of
# evicting each other on every switch. Distro stays on the unsuffixed tag
# (CI cache/golden-image references keep their meaning).
case "$E2E_GIT_CHANNEL" in
    distro | "") : ;;
    *) E2E_IMAGE="$E2E_IMAGE-git-$E2E_GIT_CHANNEL" ;;
esac

# Per-worktree container names (issue #366): the fixed per-suite default is
# shared by EVERY checkout on the same docker daemon, and
# e2e_start_container rm -f's it before each run — a second worktree
# starting the same suite tears the first run's container down mid-suite
# (live incident 2026-11-03: rc 137 plus cross-run red checks that looked
# like product bugs). The checkout's absolute path slugged onto the name
# gives every worktree its own container — and its own leftover for the
# next run to clean. E2E_IMAGE deliberately stays shared: a concurrent
# rebuild's retag never affects a running container, so the layer cache
# and the ddev golden image keep their cross-worktree value.
e2e_worktree_suffix() {
    printf '%s' "$REPO_DIR" | tr -c 'a-zA-Z0-9' '-' | sed 's/^-*//'
}
E2E_CONTAINER="$E2E_CONTAINER-$(e2e_worktree_suffix)"

failures=0
passed=0
skipped=0

check() {
    local desc="$1"
    shift
    # F6 parity with the harness form (PR #468 meta-recheck M1): an
    # empty command fails loud instead of vacuously passing through
    # the null command (rc 0). Same shape as lib/harness.sh and the
    # tui-mode/secure-binary/sudoers-deploy shadows (review a S2).
    if [ "$#" -eq 0 ]; then
        echo "  ${RED}FAIL${NC}  $desc (check: no command given)"
        failures=$((failures + 1))
        return
    fi
    if "$@"; then
        echo "  ${GREEN}PASS${NC}  $desc"
        passed=$((passed + 1))
    else
        echo "  ${RED}FAIL${NC}  $desc"
        failures=$((failures + 1))
    fi
}

check_fail() {
    local desc="$1"
    shift
    if "$@"; then
        echo "  ${RED}FAIL${NC}  $desc (expected failure, got success)"
        failures=$((failures + 1))
    else
        echo "  ${GREEN}PASS${NC}  $desc"
        passed=$((passed + 1))
    fi
}

# Counted-skip: mark a check as skipped (not failed) when its premise cannot be
# established in this environment (e.g. no nested user namespaces / no systemd).
# Keeps CI green on hosts that lack the capability, while still surfacing that
# the check did not run.
skip() {
    echo "  ${YELLOW}SKIP${NC}  $1"
    skipped=$((skipped + 1))
    # E2E_STRICT=1 turns skips into failures: a wholesale-skip run is
    # green otherwise, and nobody notices the core sections never ran.
    # Wired from every e2e lane's strict dispatch input (issue #480 F3):
    # test-e2e.yml (all 5 jobs) and test-e2e-ddev.yml (both jobs) export
    # E2E_STRICT from the input; ALL skip sites must route through this
    # helper — a hand-incremented skipped=$((skipped + 1)) is invisible
    # to the lever (pinned by tests/unit/test-e2e-sources.sh).
    if [ "${E2E_STRICT:-0}" = "1" ]; then
        echo "  ${RED}FAIL${NC}  (strict mode) $1"
        failures=$((failures + 1))
    fi
}

# --- opencode binary cache (version-keyed) -----------------------------------
# The official installer fetches the opencode binary from the internet on every
# run. To avoid re-downloading the (large) binary each time, we download it once
# per opencode version on the HOST and mount it into the container read-only
# (the installer supports --binary <path>, which skips the download but keeps
# the PATH-modification behavior the kit's install.sh depends on).

# Download one opencode binary into the cache; the source is picked by major:
#   1.x — GitHub release asset (tarball root holds `opencode`), the same URL
#         the official v1 installer uses;
#   2.x — the npm registry (`@opencode/cli-<target>`, tarball layout
#         `package/bin/opencode`) — 2.x ships no GitHub release assets; this
#         is the channel the official v2 installer resolves through. The
#         legacy `@opencode-ai` scope is the fallback for versions published
#         before the scope migration.
# $1 = version, $2 = destination binary path, $3 = temp tarball name BASE —
#   the temp itself is mktemp-random off that base (issue #511, the #509 a S2
#   class: curl -o writes through a symlink planted at a predictable name),
#   and every failure edge removes it, so dead downloads leave no debris.
e2e_fetch_opencode() {
    local ver="$1" dest="$2" xdir tmp
    mkdir -p "$(dirname "$dest")"
    tmp="$(mktemp "$3.tmp.XXXXXX")"
    case "$ver" in
        2.*)
            echo "  Downloading opencode $ver (npm @opencode/cli-$target) into cache..."
            if ! curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors --max-time 240 \
                "https://registry.npmjs.org/@opencode/cli-$target/-/cli-$target-$ver.tgz" \
                -o "$tmp" 2>/dev/null; then
                curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors --max-time 240 \
                    "https://registry.npmjs.org/@opencode-ai/cli-$target/-/cli-$target-$ver.tgz" \
                    -o "$tmp" ||
                    {
                        rm -f "$tmp"
                        echo "  ${RED}FAIL${NC}  opencode $ver download failed (npm: @opencode/cli-$target, @opencode-ai/cli-$target)"
                        exit 1
                    }
            fi
            xdir="$tmp.x"
            rm -rf "$xdir"
            mkdir -p "$xdir"
            tar -xzf "$tmp" -C "$xdir" ||
                {
                    rm -rf "$xdir" "$tmp"
                    echo "  ${RED}FAIL${NC}  cannot extract opencode $ver npm tarball"
                    exit 1
                }
            mv "$xdir/package/bin/opencode" "$dest" ||
                {
                    rm -rf "$xdir" "$tmp"
                    echo "  ${RED}FAIL${NC}  opencode $ver npm tarball has no package/bin/opencode"
                    exit 1
                }
            rm -rf "$xdir" "$tmp"
            ;;
        *)
            echo "  Downloading opencode $ver (GitHub opencode-$target.tar.gz) into cache..."
            # Retry: GitHub's release-asset CDN occasionally returns transient 503/502
            # (outage or rate-limit), which must not fail the whole e2e suite.
            curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors --max-time 240 \
                "https://github.com/anomalyco/opencode/releases/download/v$ver/opencode-$target.tar.gz" \
                -o "$tmp" ||
                {
                    rm -f "$tmp"
                    echo "  ${RED}FAIL${NC}  opencode $ver download failed (GitHub)"
                    exit 1
                }
            # Temp+mv (#826 B2, mirrors the 2.x arm above): this arm used to
            # extract IN PLACE into the shared cache — concurrent
            # `make -j e2e-all` fetches of the same version raced on the
            # same $dest path, and an interrupted writer left a torn binary
            # riding the -x-only cache probe. The tarball root holds
            # `opencode` (see the channel comment above).
            xdir="$tmp.x"
            rm -rf "$xdir"
            mkdir -p "$xdir"
            tar -xzf "$tmp" -C "$xdir" ||
                {
                    rm -rf "$xdir" "$tmp"
                    echo "  ${RED}FAIL${NC}  cannot extract opencode $ver tarball"
                    exit 1
                }
            mv "$xdir/opencode" "$dest" ||
                {
                    rm -rf "$xdir" "$tmp"
                    echo "  ${RED}FAIL${NC}  opencode $ver tarball has no opencode binary"
                    exit 1
                }
            rm -rf "$xdir" "$tmp"
            ;;
    esac
    # Mode heal (#628 a M3, the #601 rootless read class): tar preserves
    # the archive's own modes; npm/GitHub ship 755 today, but a future
    # owner-executable-but-unreadable archive mode would ride the cache
    # forever (the probe checks -x only). 755 makes readability explicit.
    chmod 755 "$dest"
}

# Resolve the latest release tag of a GitHub repo, rate-limit resilient
# (CI crash 2026-09-25: unauthenticated api.github.com is 60 req/h per IP
# and shared GitHub-runner IPs routinely exhaust it — the ddev-2x job died
# in "cannot resolve a ddev version" while every npm-based job stayed
# green). Chain: REST API (authorized when OPK_GH_TOKEN/GITHUB_TOKEN is
# exported by the workflows — 1000+ req/h), then the releases/latest HTML
# redirect (no API, no rate limit). Prints the bare tag (no leading v),
# or nothing when both endpoints refuse.
# $1 = owner/repo.
gh_latest_tag() {
    local repo="$1" tag _auth
    repo="${repo#https://github.com/}"
    _auth=""
    if [ -n "${OPK_GH_TOKEN:-}" ]; then
        _auth="Authorization: Bearer $OPK_GH_TOKEN"
    elif [ -n "${GITHUB_TOKEN:-}" ]; then
        _auth="Authorization: Bearer $GITHUB_TOKEN"
    fi
    if [ -n "$_auth" ]; then
        tag=$(curl -fsSL --retry 3 --retry-delay 5 --retry-all-errors --max-time 30 \
            -H "$_auth" "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null |
            sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' || true)
    else
        tag=$(curl -fsSL --retry 3 --retry-delay 5 --retry-all-errors --max-time 30 \
            "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null |
            sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' || true)
    fi
    if [ -z "$tag" ]; then
        # No API fallback: releases/latest 302s to releases/tag/v<ver> —
        # plain HTML endpoints carry no per-IP API rate limit.
        tag=$(curl -fsSL --retry 3 --retry-delay 5 --retry-all-errors --max-time 30 \
            -o /dev/null -w '%{url_effective}' "https://github.com/$repo/releases/latest" 2>/dev/null |
            sed -n 's|.*/tag/v\([^/?#]*\).*|\1|p' || true)
    fi
    printf '%s\n' "$tag"
}

# Resolve the current 2.x release from the npm dist-tag 'latest' of the
# per-target CLI package — the channel the official v2 installer and
# update.sh's resolve_latest_opencode_version use (2.x ships no GitHub
# release assets — the default-lane source since the issue #197 flip).
# python3 is the kit's canonical JSON parser
# (grep/sed on a packument can match a stray 'latest': occurrence
# elsewhere). Prints the bare version, or nothing when the registry
# refuses (the caller falls back to the binary cache).
# $1 = platform target (e.g. linux-x64, darwin-arm64).
npm_dist_latest() {
    local tgt="$1" ver
    ver=$(curl -fsSL --retry 3 --retry-delay 5 --retry-all-errors --max-time 30 \
        "https://registry.npmjs.org/@opencode/cli-$tgt" 2>/dev/null |
        python3 -c 'import json,sys
try:
    dist = json.load(sys.stdin)["dist-tags"]
    print(dist["latest"])
except Exception:
    sys.exit(1)
' 2>/dev/null || true)
    printf '%s\n' "$ver"
}

e2e_resolve_cache() {
    OC_CACHE_DIR="$SCRIPT_DIR/cache"
    mkdir -p "$OC_CACHE_DIR"

    # Detect the platform target for this host FIRST (mirrors the official
    # installers — both the v1 GitHub assets and the v2 npm packages key
    # on it, including the -baseline and -musl suffixes): the default
    # version resolution below queries the npm registry per target.
    os=$(uname -s | tr '[:upper:]' '[:lower:]')
    case "$os" in
        darwin*) os="darwin" ;;
        linux*) os="linux" ;;
        *)
            echo "  ${RED}FAIL${NC}  unsupported OS: $os"
            exit 1
            ;;
    esac
    arch=$(uname -m)
    if [ "$arch" = "aarch64" ]; then arch="arm64"; fi
    if [ "$arch" = "x86_64" ]; then arch="x64"; fi
    target="$os-$arch"
    if [ "$arch" = "x64" ] && [ "$os" = "linux" ] && ! grep -qwi avx2 /proc/cpuinfo 2>/dev/null; then
        target="$target-baseline"
    fi
    if [ "$os" = "linux" ] && { [ -f /etc/alpine-release ] || { command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl; }; }; then
        target="$target-musl"
    fi

    # Resolve the opencode version under test. E2E_OC_VERSION pins it (any
    # major — a pin is explicit intent and never gated). The default
    # (empty) resolves the current 2.x from the npm dist-tag 'latest'
    # (issue #197 flip: 2.x is what the installations run; the -1x CI
    # lanes carry an explicit E2E_OC_VERSION pin — statically 1.19.6
    # since the 2026-12-03 releases/latest flip). A resolved value
    # outside 2.x aborts loudly — that is
    # the upstream flip signal, mirrored from the CI default jobs (the
    # packument is registry-derived, i.e. untrusted, so the value is
    # anchored-validated before use; same shape as update.sh's
    # resolve_latest_opencode_version). If the registry is unreachable,
    # fall back to the newest cached 2.x so repeat runs work offline and
    # stay on-lane; a cache without any 2.x degrades to the newest cached
    # version with a NAMED off-major warning (#224 a W1 — the resolve gate
    # above cannot run offline, so the warning is the lane's only voice).
    # A pinned version that is not cached yet is downloaded on demand (see
    # e2e_fetch_opencode).
    OC_VERSION="$E2E_OC_VERSION"
    if [ -z "$OC_VERSION" ]; then
        OC_VERSION=$(npm_dist_latest "$target")
        if [ -n "$OC_VERSION" ] &&
            ! printf '%s' "$OC_VERSION" | grep -qE '^2\.[0-9]+(\.[0-9]+)*$'; then
            echo "  ${RED}FAIL${NC}  npm dist-tag latest is '$OC_VERSION', expected a 2.x semver"
            echo "         (upstream flip? internal/records/opencode-2x.md; pin E2E_OC_VERSION=<ver> to test another major)"
            exit 1
        fi
    fi
    if [ -z "$OC_VERSION" ]; then
        # Offline fallback, prefer the lane's major (#224 a W1): newest
        # cached 2.x first; only a cache without any 2.x degrades to the
        # newest cached version at all — and that degradation is named,
        # never silent.
        OC_VERSION=$(ls -1d "$OC_CACHE_DIR"/opencode-2.* 2>/dev/null | sed 's|.*/opencode-||' | sort -V | tail -1)
        if [ -n "$OC_VERSION" ]; then
            echo "  ${YELLOW}WARNING: version endpoint unreachable - using cached opencode $OC_VERSION${NC}"
        else
            OC_VERSION=$(ls -1d "$OC_CACHE_DIR"/opencode-* 2>/dev/null | sed 's|.*/opencode-||' | sort -V | tail -1)
            if [ -n "$OC_VERSION" ]; then
                echo "  ${YELLOW}WARNING: version endpoint unreachable - no cached 2x, using cached opencode $OC_VERSION${NC}"
                echo "         (off the default lane's 2.x major; pin E2E_OC_VERSION=<ver> to test another major on purpose)"
            else
                echo "  ${RED}FAIL${NC}  cannot resolve opencode version and no cached version available."
                exit 1
            fi
        fi
    fi

    OC_BIN="$OC_CACHE_DIR/opencode-$OC_VERSION/opencode"
    _OC_FRESH=false
    if [ ! -x "$OC_BIN" ]; then
        e2e_fetch_opencode "$OC_VERSION" "$OC_BIN" "$OC_CACHE_DIR/opencode.tar.gz"
        _OC_FRESH=true
    fi
    if [ ! -s "$OC_BIN" ]; then
        echo "  ${RED}FAIL${NC}  cached opencode binary is empty"
        exit 1
    fi

    # Cache the installer script too, so the container needs no network for it.
    # Deliberately still the v1 installer URL although the default lane runs
    # 2.x (issue #197): the suites run it with `--binary <cached path>`, and
    # BOTH installers then only place that binary and patch PATH — same
    # ~/.opencode/bin layout, proven green with both majors. The v2 URL is
    # reserved for install.sh's real bootstrap (fresh machines, no binary
    # yet); flip this only if the v1 URL ever dies upstream.
    OC_INSTALLER="$OC_CACHE_DIR/install.sh"
    # #485 F30: the probe checks -s (a zero-byte leftover from an
    # interrupted older run refetches instead of passing) and the fetch
    # is ATOMIC (temp + mv, the binary path's shape): curl writing the
    # destination directly used to leave a PARTIAL install.sh behind on
    # a mid-transfer death — persisted via actions/cache and propagated
    # across version bumps by restore-key prefixes, recurring false
    # reds with no self-heal. A partial temp never becomes install.sh.
    # The temp name is mktemp-random, not PID-predictable (#509 a S2:
    # curl -o writes through a symlink planted at a predictable name —
    # the tui-register mkstemp standard), and every failure edge,
    # mv included (#509 a S3), cleans its temp and exits loud.
    local _oc_ins_tmp
    if [ ! -s "$OC_INSTALLER" ]; then
        _oc_ins_tmp="$(mktemp "$OC_INSTALLER.tmp.XXXXXX")"
        curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors --max-time 60 \
            https://opencode.ai/install -o "$_oc_ins_tmp" ||
            {
                rm -f "$_oc_ins_tmp"
                echo "  ${RED}FAIL${NC}  cannot fetch opencode installer"
                exit 1
            }
        # #601: mktemp hands the temp 0600 and mv preserves the mode —
        # on a rootless docker backend the container's dev user maps to
        # a subuid != the file owner, so bash on a 0600 install.sh dies
        # "Permission denied" (run.sh section 1, surfaced behind a
        # misleading "network issue?" fallback). The chmod lands on the
        # TEMP before the mv (#628 a M1): a kill between the two then
        # leaves temp debris only (never install.sh — the #485 F30
        # doctrine), not a persisted 0600 file that [ ! -s ] would keep
        # honoring. World-readable like the rest of the cache (the
        # binary path rides upstream archive modes instead — the
        # asymmetry is recorded as #628 a M3); a failed chmod removes
        # the temp so the next run refetches.
        chmod 644 "$_oc_ins_tmp" ||
            {
                rm -f "$_oc_ins_tmp"
                echo "  ${RED}FAIL${NC}  cannot make the fetched installer readable"
                exit 1
            }
        mv -f "$_oc_ins_tmp" "$OC_INSTALLER" ||
            {
                rm -f "$_oc_ins_tmp"
                echo "  ${RED}FAIL${NC}  cannot move fetched installer into place"
                exit 1
            }
    else
        # #969 B7: the cache pins the installer bytes until eviction —
        # CI keys are opencode-version-only and restore-key prefixes
        # re-serve a stale copy, so the daily drift cron re-tested stale
        # https://opencode.ai/install bytes. A content hash cannot key
        # the cache (circular — knowable only after fetching), so the
        # refresh runs runner-side: fetch a fresh copy to a mktemp temp
        # and swap it in only when the bytes changed (cmp — the swap
        # decision needs equality, not the digest). The cache's stated
        # purpose is only that the container needs no network, which
        # the swap preserves. A failed fetch keeps the cached copy
        # under a named warning — repeat runs must keep working offline
        # (the #224 a W1 contract's shape: named degradation, rc stays
        # 0 — that provenance binds the version-resolve path above, not
        # this installer cache), so the refresh retries less
        # aggressively than the cold fetch above.
        _oc_ins_tmp="$(mktemp "$OC_INSTALLER.refresh.XXXXXX")"
        if ! curl -fsSL --retry 2 --retry-delay 2 --retry-all-errors --max-time 60 \
            https://opencode.ai/install -o "$_oc_ins_tmp"; then
            rm -f "$_oc_ins_tmp"
            echo "  ${YELLOW}WARNING: cannot fetch a fresh installer (offline?) - using the cached copy${NC}"
        elif ! chmod 644 "$_oc_ins_tmp"; then
            rm -f "$_oc_ins_tmp"
            echo "  ${RED}FAIL${NC}  cannot make the refreshed installer readable"
            exit 1
        elif cmp -s "$_oc_ins_tmp" "$OC_INSTALLER"; then
            rm -f "$_oc_ins_tmp" # upstream unchanged: cached copy stays
        elif mv -f "$_oc_ins_tmp" "$OC_INSTALLER"; then
            echo "  Refreshed the cached installer (upstream bytes changed)"
        else
            rm -f "$_oc_ins_tmp"
            echo "  ${RED}FAIL${NC}  cannot move the refreshed installer into place"
            exit 1
        fi
    fi

    echo "  Using opencode $OC_VERSION (cache: $OC_BIN)"
}

# Pin an OLD opencode version to test the binary upgrade path (old -> latest).
# Fetched on demand exactly like the primary binary (GitHub for 1.x, npm for
# 2.x) and cached the same way. Only the run.sh suite needs this (its update/
# binary-upgrade sections); the rootless runner skips it.
e2e_fetch_old() {
    OLD_VERSION="$E2E_OLD_VERSION"
    OLD_BIN="$OC_CACHE_DIR/opencode-$OLD_VERSION/opencode"
    if [ ! -x "$OLD_BIN" ]; then
        # If the primary binary was just fetched, pause briefly before the second
        # consecutive release-asset request. GitHub's CDN sometimes rate-limits
        # or returns a transient 503 when two downloads hit it back-to-back.
        if [ "$_OC_FRESH" = true ]; then
            echo "  Pausing 10s before the OLD-version download (back-to-back CDN courtesy)..."
            sleep 10
        fi
        e2e_fetch_opencode "$OLD_VERSION" "$OLD_BIN" "$OC_CACHE_DIR/opencode-old.tar.gz"
    fi
    if [ ! -s "$OLD_BIN" ]; then
        echo "  ${RED}FAIL${NC}  cached opencode $OLD_VERSION binary is empty"
        exit 1
    fi
    echo "  Using opencode $OLD_VERSION for the upgrade test (cache: $OLD_BIN)"
}

# --- test project (host side, bind-mounted into the container) ---------------
e2e_prepare_project() {
    TMP_PROJECT=$(mktemp -d)
    mkdir -p "$TMP_PROJECT/test-project/subdir"
    echo "DB_PASS=secret123" >"$TMP_PROJECT/test-project/.env"
    echo "API_KEY=hunter2" >"$TMP_PROJECT/test-project/settings.php"
    echo '{"token":"abc"}' >"$TMP_PROJECT/test-project/auth.json"
    echo "# README" >"$TMP_PROJECT/test-project/README.md"
    echo "# command docs" >"$TMP_PROJECT/test-project/README.txt"
    echo "normal source code" >"$TMP_PROJECT/test-project/index.php"
}

# --- container lifecycle -----------------------------------------------------
# Detect whether the OUTER docker daemon is rootless. A rootless daemon runs
# every container in a user namespace, so a container's /proc/self/uid_map
# maps uid 0 to a NON-zero host uid (`0 <uid> 1 ...`); a rootful daemon maps it
# to host root (`0 0 4294967295`). Note the map is right-aligned in columns
# (leading whitespace), so never anchor a pattern at the start of the line.
# The ONLY behaviour this flags in the suites is whether the e2e container runs
# in a nested user namespace — if it does, the kit's default subuid range
# (231072+) is outside the container's uid map, so the suites seed an in-range
# subuid/subgid before provisioning. The systemd container's cgroup args do NOT
# depend on the layout: both layouts run --cgroupns=private (see
# e2e_start_container) so the nested ROOTLESS inner daemon's /proc/self/cgroup
# paths match its /sys/fs/cgroup view.
e2e_detect_host_layout() {
    local umap
    umap=$(docker run --rm "$E2E_IMAGE" sh -c 'awk "{print \$1, \$2; exit}" /proc/self/uid_map' 2>/dev/null || true)
    if [ "$umap" = "0 0" ]; then
        E2E_HOST_LAYOUT="rootful"
    else
        E2E_HOST_LAYOUT="rootless"
    fi
    echo "  Host docker layout: ${E2E_HOST_LAYOUT} (container uid_map: ${umap:-unreadable})"
}

# e2e_docker_build: `docker build` with retry/backoff (see the
# E2E_BUILD_RETRIES header block). $1 is the DOCKER_BUILDKIT value
# ("0" = classic builder, empty = daemon default); the remaining args
# are forwarded to `docker build` verbatim on EVERY attempt, so both
# builder paths in e2e_start_container route through this wrapper. The
# retry target is the base image's metadata resolution — the one
# registry flake point a manual restart always fixed. Externals: docker
# and sleep (both stubbed on a controlled PATH by the unit probes).
e2e_docker_build() {
    local buildkit="$1" attempt=1 max_attempts delay
    shift
    max_attempts=$((E2E_BUILD_RETRIES + 1))
    while :; do
        if [ -n "$buildkit" ]; then
            if DOCKER_BUILDKIT="$buildkit" docker build "$@"; then
                return 0
            fi
        else
            if docker build "$@"; then
                return 0
            fi
        fi
        if [ "$attempt" -ge "$max_attempts" ]; then
            return 1
        fi
        delay=$((attempt * 15))
        echo "  ${YELLOW}NOTE${NC} docker build failed (attempt $attempt/$max_attempts) — retrying in ${delay}s"
        sleep "$delay"
        attempt=$((attempt + 1))
    done
}

e2e_start_container() {
    if [ "$E2E_SKIP_BUILD" != "1" ]; then
        echo ""
        echo "--- Building Docker image ($E2E_DOCKERFILE, git channel: $E2E_GIT_CHANNEL, base: $E2E_BASE_IMAGE) ---"
        echo "    build network: ${E2E_BUILD_NETWORK:-docker default bridge}"
        echo "    apt archive: ${E2E_APT_ARCHIVE_MIRROR:-ubuntu defaults}"
        if ! e2e_docker_build "" \
            ${E2E_BUILD_NETWORK:+--network "$E2E_BUILD_NETWORK"} \
            --build-arg GIT_CHANNEL="$E2E_GIT_CHANNEL" \
            --build-arg BASE_IMAGE="$E2E_BASE_IMAGE" \
            --build-arg APT_ARCHIVE_MIRROR="$E2E_APT_ARCHIVE_MIRROR" \
            -t "$E2E_IMAGE" -f "$SCRIPT_DIR/$E2E_DOCKERFILE" "$SCRIPT_DIR"; then
            echo "  ${RED}FAIL${NC} docker build failed after $E2E_BUILD_RETRIES retries — see the docker output above."
            exit 1
        fi

        # Setuid guard: daemons that unpack images through the containerd
        # snapshotter (the rootless docker the kit provisions does this by
        # default) can strip setuid bits from image layers. sudo inside
        # the e2e container then dies with "must be owned by uid 0 and have
        # the setuid bit set" and EVERY sudo-based check fails with a
        # misleading error. Detect it (sudo must keep its setuid bit) and
        # rebuild with the classic builder, which preserves file modes —
        # that is also why an agent session on the kit's own rootless
        # daemon CAN run these suites: `DOCKER_BUILDKIT=0 make e2e` works,
        # and this guard makes even a plain `make e2e` self-heal.
        if ! docker run --rm --entrypoint sh "$E2E_IMAGE" -c 'test -u /usr/bin/sudo' >/dev/null 2>&1; then
            echo "  ${YELLOW}NOTE${NC} this daemon's BuildKit unpack strips setuid bits (containerd snapshotter) —"
            echo "  rebuilding with the classic builder (DOCKER_BUILDKIT=0) so sudo works in the container..."
            if ! e2e_docker_build "0" \
                ${E2E_BUILD_NETWORK:+--network "$E2E_BUILD_NETWORK"} \
                --build-arg GIT_CHANNEL="$E2E_GIT_CHANNEL" \
                --build-arg BASE_IMAGE="$E2E_BASE_IMAGE" \
                --build-arg APT_ARCHIVE_MIRROR="$E2E_APT_ARCHIVE_MIRROR" \
                -t "$E2E_IMAGE" -f "$SCRIPT_DIR/$E2E_DOCKERFILE" "$SCRIPT_DIR"; then
                echo "  ${RED}FAIL${NC} classic-builder rebuild failed (removed in this Docker version?)."
                echo "  Run the suite on a daemon whose images keep setuid bits (e.g. the rootful system docker)."
                exit 1
            fi
        fi
    fi

    if [ "$E2E_SYSTEMD" = "1" ]; then
        e2e_detect_host_layout
        # systemd-as-PID1 needs fresh runtime dirs on tmpfs.
        E2E_RUN_ARGS="$E2E_RUN_ARGS --tmpfs /run:rw,mode=755 --tmpfs /run/lock --tmpfs /tmp:rw"
        # Private cgroup namespace on BOTH host layouts. This is Docker's own
        # default for containers and the only mode where the nested ROOTLESS
        # inner daemon's /proc/self/cgroup paths match its /sys/fs/cgroup view
        # (its user session resolves inside its own delegated subtree). The
        # classic cgroupns=host + host /sys/fs/cgroup bind makes systemd boot,
        # but the inner dockerd then looks for user.slice/user-<uid>.slice at
        # the visible (host-root) tree, where it does not exist, so every inner
        # `docker run` fails with "no such file or directory". The layout
        # difference that matters is therefore ONLY the nested userns (subuid
        # seed), gated on E2E_HOST_LAYOUT in the suites; the cgroup args are
        # identical everywhere.
        E2E_RUN_ARGS="$E2E_RUN_ARGS --cgroupns=private"
    fi

    echo ""
    echo "--- Running E2E container ---"
    # Name + image up front (issue #366): the name is per-worktree — with
    # two same-suite runs on one daemon the logs must show which run
    # owns which container.
    echo "  container: $E2E_CONTAINER (image: $E2E_IMAGE)"
    # A leftover container from an aborted/debug run must not block the name.
    docker rm -f "$E2E_CONTAINER" >/dev/null 2>&1 || true
    # shellcheck disable=SC2086  # E2E_RUN_ARGS / E2E_CMD are intentional word splits
    docker run -d --name "$E2E_CONTAINER" \
        -v "$REPO_DIR:/home/dev/repo" \
        -v "$TMP_PROJECT/test-project:/var/www/vhosts/test-project" \
        -v "$OC_CACHE_DIR:/opencode-cache:ro" \
        --privileged $E2E_RUN_ARGS \
        "$E2E_IMAGE" $E2E_CMD
}

E() { docker exec -u dev -e OPK_UPDATE_CHECK=0 "$E2E_CONTAINER" sh -c "$@"; }

e2e_cleanup() {
    # Capture the exit status FIRST — every command below overwrites $?
    # (pr-309 b S3: a set -e death before the first counted check exits
    # red with failures=0; the dump gate below must see that red).
    _ecc_rc=$?
    # pr-309 a M2 + b M4/S3: dump failure evidence on EVERY red exit —
    # counted failures OR nonzero exit status — BEFORE any keep branch or
    # rm; set -e deaths, explicit abort arms and --debug red runs all
    # leave host-side evidence now. E2E_KEEP stays dump-free by design:
    # the operator asked to keep the whole container, the live tree beats
    # a copy.
    if [ "${E2E_KEEP:-0}" != "1" ] && { [ "${failures:-0}" -gt 0 ] || [ "$_ecc_rc" -ne 0 ]; }; then
        e2e_dump_container "$(basename "$0" .sh)"
    fi
    if [ "${E2E_KEEP:-0}" = "1" ]; then
        echo ""
        echo "  ${YELLOW}E2E_KEEP=1: keeping container '$E2E_CONTAINER' (fast iteration)${NC}"
        echo "    docker exec -it $E2E_CONTAINER bash   (removed automatically by the next run)"
        return
    fi
    if [ "$E2E_DEBUG" = "1" ] && [ "${failures:-0}" -gt 0 ]; then
        echo ""
        echo "  ${YELLOW}--debug: keeping container '$E2E_CONTAINER' for inspection${NC}"
        echo "    docker exec -it $E2E_CONTAINER bash"
        echo "    (remove it afterwards with: docker rm -f $E2E_CONTAINER)"
        return
    fi
    docker rm -f "$E2E_CONTAINER" 2>/dev/null || true
    # The e2e container runs as root, so the bind mount can hold root-owned
    # files (e.g. `sudo tee opencode.jsonc`, the chgrp/chmod group baseline).
    # Try the plain rm first — it normally succeeds — and only fall back to
    # sudo when it really cannot delete those files, so the sudo password
    # prompt is not shown on every run. Best-effort, never mask a test failure.
    if ! rm -rf "${TMP_PROJECT:-/nonexistent-e2e-project}" 2>/dev/null; then
        sudo rm -rf "${TMP_PROJECT:-/nonexistent-e2e-project}" 2>/dev/null || true
    fi
}
trap e2e_cleanup EXIT
# (#287 a S2, reapplied per #289) signal arms, install.sh's idiom: an
# untrapped fatal signal killed the runner WITHOUT running the EXIT trap
# (dash), so a Ctrl-C mid-run leaked the HOST-side TMP_PROJECT. exit on
# the signal arms — without it the runner would clean up and CONTINUE
# the suite. The arms clear EXIT INT TERM before cleanup, so on the
# SIGNAL path a further Ctrl-C/TERM mid-cleanup takes the default kill
# instead of re-running e2e_cleanup (pr-316 a F2: the re-run repeated
# the timestamped dump and could re-prompt; #287 b C4: the EXIT re-fire
# path stays closed — a declined sudo prompt in a double cleanup
# re-prompted). Residual, named (pr-316 b B1): the EXIT trap runs
# e2e_cleanup with INT/TERM still armed, so a signal in that normally
# sub-second suite-end window (indefinite while the sudo fallback
# prompts) fires the arms and runs a second cleanup. The once-only
# shape is load-bearing: docker rm -f and the rm -rf fallbacks are
# idempotent, but e2e_dump_container mkdir -p's a fresh
# dumps/<label>-<timestamp> dir per call (pr-316 a F3).
trap 'trap - EXIT INT TERM; e2e_cleanup; exit 1' INT TERM

# e2e_dump_container <label>: copy the suite container's /tmp out as
# failure evidence (issue #279 wave). The container's internal logs —
# /tmp/dd*.log outputs, the deployed kit's state — are otherwise lost to
# the EXIT trap's `docker rm`; E2E_KEEP=1 preserves the whole container
# but leaves it RUNNING too (resources, name collisions on the re-run).
# The dump is the middle ground: automatic, failure-only, host-side.
# Best-effort by design — a missing container or failed docker cp stays
# silent (the failure count is the verdict, the dump is a bonus), so no
# pin rides on it (L1 pin-cost budget, INFO-severity diagnostic).
e2e_dump_container() {
    # pr-309 c L1: the container guard comes FIRST — pre-container aborts
    # (E2E_CONTAINER unset, e.g. the version-resolve deaths in the runners)
    # must not leave an empty dumps/<suite>-<ts>/ dir behind. The
    # stale-container facet (a kept run's container still holding the name)
    # is dispositioned: post-hoc, the cleanup cannot distinguish its own
    # container from a leftover — per-suite names bound the confusion to
    # sequential same-suite runs.
    [ -n "${E2E_CONTAINER:-}" ] || return 0
    _edc_dest="$(dirname "$0")/dumps/${1:-evidence}-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$_edc_dest" 2>/dev/null || return 0
    if docker cp "$E2E_CONTAINER:/tmp" "$_edc_dest/tmp" >/dev/null 2>&1; then
        _e2e_dump_strip "$_edc_dest/tmp"
    fi
    return 0
}

# _e2e_dump_strip <dir>: strip symlinks from a dumped tree and report the
# outcome honestly (pr-309 b S1): docker cp preserves symlinks AS symlinks
# (a poisoned image could plant host-pointing links into the dump), and a
# partial strip — find failing on an untraversable subdir — must not print
# an unconditional "stripped" claim over surviving links.
_e2e_dump_strip() {
    if find "$1" -type l -delete 2>/dev/null; then
        echo "  ${YELLOW}failure evidence: container /tmp dumped to $1 (symlinks stripped)${NC}"
    else
        echo "  ${YELLOW}failure evidence: container /tmp dumped to $1 — WARNING: symlink strip failed, treat contents with care${NC}"
    fi
    return 0
}

e2e_finish() {
    echo ""
    echo "=============================================="
    echo "  ${GREEN}Passed: $passed${NC}"
    if [ "$skipped" -gt 0 ]; then
        echo "  ${YELLOW}Skipped: $skipped${NC}"
    fi
    if [ "$failures" -gt 0 ]; then
        echo "  ${RED}Failed: $failures${NC}"
    fi
    echo ""
    # CI visibility: a green run with many skips is a hollow verdict —
    # surface the skip count on the GitHub summary page too.
    if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
        {
            echo "### e2e: $(basename "$0")"
            echo "- Passed: $passed"
            [ "$skipped" -gt 0 ] && echo "- **Skipped: $skipped**"
            [ "$skipped" -eq 0 ] && echo "- Skipped: 0"
            [ "$failures" -gt 0 ] && echo "- **Failed: $failures**"
        } >>"$GITHUB_STEP_SUMMARY" 2>/dev/null || true
    fi
    [ "$failures" -eq 0 ]
}
