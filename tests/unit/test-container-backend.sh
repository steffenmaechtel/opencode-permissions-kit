#!/bin/sh
# Unit tests for the container-backend wiring (DDEV-WORKING soft-only model).
#
# The kit records CONTAINER_BACKEND in install.conf (docker-rootless |
# podman-rootless — rootless only). Checks:
#   (1) sudoers.template — base (opencode) RunAs + socket-check rule +
#       DOCKER_HOST/XDG_RUNTIME_DIR env_keep; NO docker-group block, NO ddev
#       delegation, NO root-side helpers.
#   (2) render logic (mirrors install.sh/update.sh) — DEFAULT_USER
#       substitution only, visudo-clean shape.
#   (3) wrapper resolution mirror — rootless backends only, no fallback.
#   (4) static wiring — install.sh, update.sh, config.sh, status.sh,
#       setup-container-backend, and the git exec bit.
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$SCRIPT_DIR/../.."
WRAPPER="$REPO/files/opencode-permissions-kit-lib/bin/opencode-as-opencode"
# The wrapper's executable sections live in sh/as-opencode-core.sh
# since #449 (the #346 wave shape): pins on moved code target the lib.
WRAPPER_CORE="$REPO/files/opencode-permissions-kit-lib/sh/as-opencode-core.sh"
INSTALL="$REPO/files/install.sh"
INSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$REPO/files/opencode-permissions-kit-lib/management/update.sh"
DEPLOYLIB="$REPO/files/opencode-permissions-kit-lib/sh/deploy-lib.sh"
STATUS="$REPO/files/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$REPO/files/opencode-permissions-kit-lib/sh/status-core.sh"
UPDATE_CORE="$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh"
CONFIG="$REPO/files/opencode-permissions-kit-lib/management/config.sh"
UNINSTALL="$REPO/files/opencode-permissions-kit-lib/management/uninstall.sh"
UNINSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/uninstall-core.sh"
SUDOERS="$REPO/files/opencode-permissions-kit-lib/templates/sudoers.template"
TEST_YML="$REPO/.github/workflows/test-unit.yml"

# Shared harness (issue #417 adoption, the #394 pattern): pass/fail,
# assert_eq, extract_func + the counters live in lib/harness.sh now;
# the work registry (issue #395) owns cleanup -- this suite carries no
# trap of its own (a local trap would disarm the harness registry).
. "$SCRIPT_DIR/lib/harness.sh"

# Mirror of the install.sh/update.sh sudoers render: substitute DEFAULT_USER.
render_sudoers() {
    local template="$1" default_user="$2" out="$3"
    sed -e "s/DEFAULT_USER/$default_user/g" "$template" >"$out"
}

# Mirror of the wrapper's container resolution. Given the backend, whether
# container tools were requested, the recorded socket (+ socket existence), and
# (for podman) whether the podman CLI is installed, echoes one of:
#   host   -> sudo -u opencode with DOCKER_HOST exported (a reachable socket)
#   podman -> sudo -u opencode, no DOCKER_HOST (podman-CLI path, daemonless)
#   none   -> no container tools this session
resolve_backend() {
    local backend="$1" requested="$2" sock_host="$3" sock_exists="$4" podman_installed="$5"
    [ "$requested" = true ] || {
        echo none
        return
    }
    case "$backend" in
        docker-rootless)
            if [ "$sock_exists" = yes ] && [ -n "$sock_host" ]; then echo host; else echo none; fi
            ;;
        podman-rootless)
            if [ -n "$sock_host" ]; then
                if [ "$sock_exists" = yes ]; then echo host; else echo none; fi
            elif [ "$podman_installed" = yes ]; then
                echo podman
            else
                echo none
            fi
            ;;
        *) echo none ;;
    esac
}

# Scratch receiver via the work registry (issue #395). The TMPDIR
# reassignment shape (harness round A A6): the registry path froze at
# harness SOURCE time, so the reassigned TMPDIR's scratch must itself
# be a work_* receiver -- work_new registers it, the central EXIT INT
# TERM trap collects it. The F10/F13/F16 receivers below register the
# same way (they land inside this scratch; their mid-suite rm lines
# leave stale registry paths, which the cleanup rm treats as no-ops).
TMPDIR="$(work_new)"

echo ""
echo "Container Backend Tests (DDEV-WORKING)"
echo "======================================"
echo ""

echo "-- sudoers.template structure --"
check_live "template keeps DOCKER_HOST + XDG_RUNTIME_DIR + OPENCODE_SERVER_PASSWORD + USERNAME env_keep" "$SUDOERS" \
    -Fq 'Defaults!OPK_ENV_CMNDS env_keep += "DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME"'
check_live "template scopes that env_keep to the wrapper exec target (#679)" "$SUDOERS" \
    -Fq 'Cmnd_Alias OPK_ENV_CMNDS = /usr/local/lib/opencode-permissions-kit/bin/opencode *'
check_absent "template has NO DDEV_DEBUG env_keep (describe URL transport needs none)" \
    "$SUDOERS" -Fq 'DDEV_DEBUG'
check_absent "template has NO OPENCODE_LAUNCH_CWD env_keep" \
    "$SUDOERS" -Fq 'OPENCODE_LAUNCH_CWD'
check_absent "template has NO docker-group block sentinels" \
    "$SUDOERS" -Fq '#@docker-group'
check_absent "template has NO ddev delegation rule" \
    "$SUDOERS" -Fq 'DDEV_BIN'
check_absent "template has NO root-side helper grants (protect-projects/ddev-transaction)" \
    "$SUDOERS" -Fq 'protect-projects'
check_absent "template has NO ddev-transaction grant" \
    "$SUDOERS" -Fq 'ddev-transaction'
check_live "base (opencode) RunAs for the binary is present" "$SUDOERS" \
    -Eq 'ALL=\(opencode\) NOPASSWD: /usr/local/lib/opencode-permissions-kit/bin/opencode \*'
check_live "template has the rootless socket-check NOPASSWD rule" "$SUDOERS" \
    -Fq 'ALL=(opencode)  NOPASSWD: /usr/local/lib/opencode-permissions-kit/bin/socket-check *'

echo ""
echo "-- sudoers render --"
OUT="$TMPDIR/sudoers"
render_sudoers "$SUDOERS" dev "$OUT"
check "render: substitutes DEFAULT_USER" grep -Fq 'dev ALL=(opencode) NOPASSWD' "$OUT"
check_absent "render: no placeholder remains" "$OUT" -Fq 'DEFAULT_USER'
check "render: keeps socket-check rule" grep -Fq "socket-check *" "$OUT"

echo ""
echo "-- wrapper dispatch (mirrored logic) --"
assert_eq "docker-rootless + requested + socket  -> host" "host" "$(resolve_backend docker-rootless true unix:///x yes yes)"
assert_eq "docker-rootless + requested + no socket -> none" "none" "$(resolve_backend docker-rootless true unix:///x no yes)"
assert_eq "docker-rootless + not requested -> none" "none" "$(resolve_backend docker-rootless false unix:///x yes yes)"
assert_eq "docker-rootless + requested + empty socket -> none" "none" "$(resolve_backend docker-rootless true '' yes yes)"
assert_eq "podman-rootless + requested + no socket + podman installed -> podman" "podman" "$(resolve_backend podman-rootless true '' no yes)"
assert_eq "podman-rootless + requested + no socket + podman absent -> none" "none" "$(resolve_backend podman-rootless true '' no no)"
assert_eq "podman-rootless + requested + socket reachable -> host (docker-CLI compat)" "host" "$(resolve_backend podman-rootless true unix:///x yes no)"
assert_eq "podman-rootless + requested + socket unreachable -> none" "none" "$(resolve_backend podman-rootless true unix:///x no yes)"
assert_eq "podman-rootless + not requested -> none" "none" "$(resolve_backend podman-rootless false unix:///x yes yes)"
assert_eq "docker-group (legacy) + requested -> none (no fallback)" "none" "$(resolve_backend docker-group true '' yes yes)"
assert_eq "empty backend + requested -> none" "none" "$(resolve_backend '' true '' yes yes)"

echo ""
echo "-- wrapper static wiring --"
check_live "wrapper normalizes backends to rootless-or-empty (no docker-group default)" "$WRAPPER" \
    -Fq 'CONTAINER_BACKEND="${CONTAINER_BACKEND:-}"'
check_live "wrapper accepts docker-rootless/podman-rootless backends" "$WRAPPER" -Fq 'docker-rootless | podman-rootless'
check_live "wrapper exports DOCKER_HOST for rootless" "$WRAPPER" -Fq 'export DOCKER_HOST="$CONTAINER_DOCKER_HOST"'
check_live "wrapper warns about unknown/missing backend instead of downgrading" "$WRAPPER_CORE" \
    -Fq 'no rootless container backend configured'
check_live "wrapper has podman-CLI path (daemonless, no DOCKER_HOST)" "$WRAPPER_CORE" -Fq 'CONTAINER_PODMAN=true'
check_live "wrapper verifies 'command -v podman' for the podman-CLI path" "$WRAPPER_CORE" -Fq 'command -v podman'
check_live "wrapper warns when podman-rootless but podman not installed" "$WRAPPER_CORE" -Fq "'podman' is not installed"

echo ""
echo "-- wrapper rootless socket probe (socket-check.sh) --"
SOCKCHECK="$REPO/files/opencode-permissions-kit-lib/bin/socket-check"
check "socket-check exists" [ -f "$SOCKCHECK" ]
if test "$(head -1 "$SOCKCHECK")" = "#!/bin/sh"; then
    pass "socket-check has shebang"
else
    fail "socket-check has shebang"
fi
check_live "socket-check only does test -S (no command execution)" "$SOCKCHECK" -Fq '[ -n "$sock" ] && [ -S "$sock" ]'
check_live "socket-check strips a unix:// prefix" "$SOCKCHECK" -Fq 'sock="${sock#unix://}"'
check_live "wrapper has a sock_reachable probe function" "$WRAPPER_CORE" -Fq 'sock_reachable()'
check_live "wrapper probes the socket directly (root/opencode contexts; re-probe is a fallback, #1195 row 27)" \
    "$WRAPPER_CORE" \
    -Fq '[ -S "$sock" ] 2>/dev/null && return 0'
check_live "wrapper re-probes as the opencode user via socket-check.sh" "$WRAPPER_CORE" \
    -Fq 'sudo -n -u opencode /usr/local/lib/opencode-permissions-kit/bin/socket-check "$sock"'
check_live "docker-rootless branch uses sock_reachable" "$WRAPPER_CORE" -Fq 'if sock_reachable "$sock_host"; then'
check_live "podman-rootless socket branch uses sock_reachable" "$WRAPPER_CORE" \
    -Fq 'if sock_reachable "$sock_host"; then'

echo ""
echo "-- install.sh wiring --"
# The install.conf stamp heredoc, the backend validation/arm texts and
# the provisioning call sites live in the phase lib — install-core.sh
# since #346 wave 3 (fetch-list pins stay on the entry).
check_live "install.sh records CONTAINER_BACKEND in install.conf" "$INSTALL_CORE" \
    -Fq 'CONTAINER_BACKEND=$CONTAINER_BACKEND'
check_live "install.sh records OPENCODE_DOCKER_HOST in install.conf" "$INSTALL_CORE" \
    -Fq 'OPENCODE_DOCKER_HOST=$OPENCODE_DOCKER_HOST'
check_live "install.sh records OPENCODE_PODMAN_SOCKET in install.conf" "$INSTALL_CORE" \
    -Fq 'OPENCODE_PODMAN_SOCKET=$OPENCODE_PODMAN_SOCKET'
check_live "install.sh records DDEV_VERSION in install.conf" "$INSTALL_CORE" -Fq 'DDEV_VERSION=$DDEV_VERSION'
check_live "install.sh preserves an existing backend on re-install" "$INSTALL_CORE" \
    -Eq 'sed -n '"'"'s/\^CONTAINER_BACKEND=//p'"'"' /etc/opencode-permissions-kit/install.conf'
check_live "install.sh validates --container-backend (rootless only)" "$INSTALL_CORE" \
    -Fq 'docker-rootless | podman-rootless'
check_live "install.sh aborts on provisioning failure (no docker-group fallback)" "$INSTALL_CORE" \
    -Fq 'Container backend provisioning failed'
check_live "install.sh fetches socket-check.sh" "$INSTALL" -Fq 'opencode-permissions-kit-lib/bin/socket-check'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/bin/socket-check 755' &&
    live_src "$INSTALL_CORE" | grep -qF 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys socket-check.sh to LIBDIR/bin (lib_deploy manifest)"
else
    fail "install.sh deploys socket-check.sh to LIBDIR/bin (lib_deploy manifest)"
fi
check_live "install.sh fetches setup-container-backend" "$INSTALL" \
    -Fq 'opencode-permissions-kit-lib/bin/setup-container-backend'
check_live "install.sh deploys setup-container-backend to LIBDIR" "$INSTALL_CORE" \
    -Fq '"$LIBDIR/bin/setup-container-backend"'
check_live "install.sh records OPENCODE_GROUP=opencode usergroup" "$INSTALL_CORE" \
    -Fq 'OPENCODE_GROUP=$(id -gn "$OPENCODE_USER"'
check_live "install.sh adds the developer to the opencode usergroup" "$INSTALL_CORE" \
    -Fq 'usermod -aG "$OPENCODE_GROUP" "$DEFAULT_USER"'

echo ""
echo "-- update.sh wiring --"
check_live "update.sh KIT_FILES includes socket-check.sh" "$UPDATE" -Fq 'opencode-permissions-kit-lib/bin/socket-check'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/bin/socket-check 755' &&
    live_src "$UPDATE_CORE" | grep -qF 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys socket-check.sh to LIBDIR/bin (lib_deploy manifest)"
else
    fail "update.sh deploys socket-check.sh to LIBDIR/bin (lib_deploy manifest)"
fi
check_live "update.sh KIT_FILES includes setup-container-backend" "$UPDATE" \
    -Fq 'opencode-permissions-kit-lib/bin/setup-container-backend'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/bin/setup-container-backend 755' &&
    live_src "$UPDATE_CORE" | grep -qF 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys setup-container-backend to LIBDIR (lib_deploy manifest)"
else
    fail "update.sh deploys setup-container-backend to LIBDIR (lib_deploy manifest)"
fi
# Span extraction (test-kit-files.sh shape) — the old single-line sed
# substitution `s/^KIT_FILES="\(.*\)"$/\1/p` never matched the multi-line
# backslash-continued assignment, extracted zero bytes and the pin passed
# unconditionally (#989).
if ! sed -n '/^KIT_FILES="/,/"$/p' "$UPDATE" | grep -q migrate-denies; then
    pass "update.sh KIT_FILES has NO migrate-denies.sh (legacy cleanup)"
else
    fail "update.sh KIT_FILES has NO migrate-denies.sh (legacy cleanup)"
fi
check "update.sh stamps no HARD_DENY_REMOVED key anymore" \
    sh -c '! grep -Fq "HARD_DENY_REMOVED=1" "$1" && ! grep -Fq "HARD_DENY_REMOVED=1" "$2"' _ "$UPDATE" "$UPDATE_CORE"
check "update.sh KIT_FILES has NO protect-projects.sh" \
    sh -c '! grep -Fq "protect-projects.sh" "$1" && ! grep -Fq "protect-projects.sh" "$2"' _ "$UPDATE" "$UPDATE_CORE"
check "update.sh KIT_FILES has NO ddev-transaction.sh" \
    sh -c '! grep -Fq "ddev-transaction.sh" "$1" && ! grep -Fq "ddev-transaction.sh" "$2"' _ "$UPDATE" "$UPDATE_CORE"
check "update.sh KIT_FILES has NO ddev shim" \
    sh -c '! grep -Eq "opencode-permissions-kit-lib/bin/ddev([[:space:]]|$)" "$1" && ! grep -Eq "opencode-permissions-kit-lib/bin/ddev([[:space:]]|$)" "$2"' _ "$UPDATE" "$UPDATE_CORE"
# The pre-0.0.29 hook machinery (top-level hooks/ dir + global
# core.hooksPath re-assert) is gone; #671 re-introduces hooks
# DELIBERATELY as the git heal subsystem under git-heal/hooks/. The
# pin discriminates on the path: the legacy location must stay absent
# while the heal hooks ride KIT_FILES (presence pinned too).
check "update.sh KIT_FILES has NO legacy top-level hooks/ (pre-0.0.29)" \
    sh -c '! grep -Eq "opencode-permissions-kit-lib/hooks/" "$1" && ! grep -Eq "opencode-permissions-kit-lib/hooks/" "$2"' _ "$UPDATE" "$UPDATE_CORE"
check_live "update.sh KIT_FILES ships the git heal hooks (#671)" "$UPDATE" \
    -Fq 'opencode-permissions-kit-lib/git-heal/hooks/post-index-change'
check_live "update.sh KIT_FILES ships the heal script (#671)" "$UPDATE" \
    -Fq 'opencode-permissions-kit-lib/git-heal/heal-index-head'
check_live "update.sh re-stamps OPENCODE_GROUP to the opencode usergroup" "$UPDATE_CORE" \
    -Fq 'echo "OPENCODE_GROUP=$NEW_OPENCODE_GROUP"'
check "update.sh strips no legacy keys on re-stamp (cleanup done)" \
    sh -c '! grep -Fq "e '"'"'^WWW_GROUP='"'"'" "$1" && ! grep -Fq "e '"'"'^WWW_GROUP='"'"'" "$2"' _ "$UPDATE" "$UPDATE_CORE"
# Inversion (conventions.md "Source-counting pins", the #459 a B3
# class): the pinned literal IS a full-line comment (update.sh's
# OPENCODE_GROUP re-base note at its head) -- a comment-strip rider
# would delete the pinned bytes. Bare grep is the sanctioned shape.
check "update.sh comment documents the re-base" grep -Fq 'OPENCODE_GROUP re-base' "$UPDATE" # rider-inversion (comment-literal pin)

echo ""
echo "-- OPENCODE_GROUP (legacy WWW_GROUP removed) --"
check_absent "config.sh has no WWW_GROUP fallback" \
    "$CONFIG" -Fq 'OPENCODE_GROUP:-${WWW_GROUP:-opencode}'
check_live "config.sh guards ddev_rootless_bindmounts by availability (pr-01110 c C7)" \
    "$CONFIG" -Fq 'command -v ddev_rootless_bindmounts'
check_absent "status.sh has no WWW_GROUP fallback" \
    "$STATUS" -Fq 'OPENCODE_GROUP:-${WWW_GROUP:-opencode}'
check "uninstall.sh has no WWW_GROUP fallback" \
    sh -c '! grep -Fq "\$WWW_GROUP" "$1" && ! grep -Fq "\$WWW_GROUP" "$2"' _ \
    "$UNINSTALL" "$UNINSTALL_CORE"
check "no remaining WWW_GROUP variable use in install.sh" \
    sh -c '! grep -Fq "\$WWW_GROUP" "$1" && ! grep -Fq "\$WWW_GROUP" "$2"' _ "$INSTALL" "$INSTALL_CORE"

echo ""
echo "-- config.sh wiring --"
check_live "config.sh recognizes container-backend action" "$CONFIG" -Fq 'container-backend)'
check_live "config.sh has container_backend_status" "$CONFIG" -Fq 'container_backend_status()'
check_live "config.sh has container_backend_apply" "$CONFIG" -Fq 'container_backend_apply()'
check_live "config.sh accepts only rootless backends" "$CONFIG" -Fq 'docker-rootless | podman-rootless'
check_absent "config.sh has NO ddev-mode action" \
    "$CONFIG" -Fq 'ddev-mode)'
check_absent "config.sh has NO ddev_mode_apply" \
    "$CONFIG" -Fq 'ddev_mode_apply'
check_live "config.sh menu has a container backend entry" "$CONFIG" -Fq 'Switch container backend'

# --- #975: the backend-switch manual hint routes through the kit's helper -------
# The old env-form spelling rode the stock %sudo path (password); the
# helper route is the kit's documented developer shape (passwordless,
# live-probed 2026-12-24). The row is splice-wrapped: pinned as both
# fragments (agent/conventions.md "Formatting").
check_live "backend-switch hint routes through the ddev helper (#975)" \
    "$CONFIG" -Fq 'sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode ""'
check_live "backend-switch hint wrap fragment 2 (#975)" \
    "$CONFIG" -Fq 'config global --no-bind-mounts"'
check_absent "backend-switch env-form ddev hint is gone (#975)" \
    "$CONFIG" -Fq 'sudo -u $OPENCODE_USER env HOME=/home/$OPENCODE_USER'

echo ""
echo "-- status.sh wiring (section rows live in sh/status-core.sh, #346 wave 1) --"
# #403: 'backend:' matched exactly one line — the re-run HINT (ui_detail
# "...rootless backend:") — and 'docker-rootless|podman-rootless' only the
# hint's install command, so deleting every real backend row kept both
# pins green. The pins bind the ui_kv rows and the case arms; the
# per-backend BEHAVIOR is driven by test-status.sh's run_case sourcing
# pins — kubernetes/empty/docker-rootless since #346, podman-rootless
# (socket probe + both podman-CLI legs) since #440 — so this file keeps
# the structural layer only (rows + dispatch). Strip riders
# on the presence legs (#439 a C3): a row commented out during
# debugging and committed must not keep a pin green — the #261/#244 g
# W1 survivor trap, presence form.
check_live "status.sh backend row: docker-rootless" "$STATUS_CORE" \
    -Fq -- 'ui_kv_ok "backend" "docker-rootless"'
check_live "status.sh backend row: podman-rootless" "$STATUS_CORE" \
    -Fq -- 'ui_kv_ok "backend" "podman-rootless"'
check_live "status.sh backend row: unknown backend flagged bad" "$STATUS_CORE" \
    -Fq -- 'ui_kv_bad "backend" "unknown'
if live_src "$STATUS_CORE" | grep -Fq -- 'docker-rootless)' &&
    live_src "$STATUS_CORE" | grep -Fq -- 'podman-rootless)'; then
    pass "status.sh backend dispatch: rootless case arms"
else
    fail "status.sh backend dispatch: rootless case arms"
fi
check_live "status.sh reports socket reachability" "$STATUS_CORE" -Fq 'NOT reachable'
check "status.sh has no migration-stamp section (legacy cleanup)" \
    sh -c '! grep -Fq "HARD_DENY_REMOVED" "$1" && ! grep -Fq "HARD_DENY_REMOVED" "$2"' _ "$STATUS" "$STATUS_CORE"

echo ""
echo "-- CI wiring (issue #123: exec bits live in the git index) --"
git_mode() { git -C "$REPO" ls-files -s -- "$1" | cut -d' ' -f1; }
check_live "test-unit.yml runs this test (matrix group arm, #1269)" "$TEST_YML" -Fq './tests/unit/test-container-backend.sh'
check "setup-container-backend is executed by path (git 100755)" \
    [ "$(git_mode files/opencode-permissions-kit-lib/bin/setup-container-backend)" = "100755" ]
check "socket-check is executed by path (git 100755)" \
    [ "$(git_mode files/opencode-permissions-kit-lib/bin/socket-check)" = "100755" ]
check_absent "test-unit.yml has no test-migration.sh (removed)" \
    "$TEST_YML" -Fq './tests/unit/test-migration.sh'

echo ""
echo "-- setup-container-backend structure --"
SETUP="$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend"
check "setup-container-backend exists" [ -f "$SETUP" ]
if test "$(head -1 "$SETUP")" = "#!/bin/sh"; then
    pass "setup has shebang"
else
    fail "setup has shebang"
fi
check_live "setup accepts rootless backends" "$SETUP" -Fq 'docker-rootless | podman-rootless'
check_live "setup installs uidmap + dbus" "$SETUP" -Fq 'apt_install uidmap'
check_live "setup auto-allocates subuid/subgid" "$SETUP" -Fq 'allocate_subuid_subgid'
check_live "setup allocates non-overlapping range" "$SETUP" -Fq 'allocate_range'
check_live "setup enables linger for docker-rootless" "$SETUP" -Fq 'enable_linger'
check_live "setup runs dockerd-rootless-setuptool.sh as opencode" "$SETUP" -Fq 'dockerd-rootless-setuptool.sh'
check_live "setup installs podman for podman-rootless" "$SETUP" -Fq 'apt_install uidmap dbus-user-session podman'
check_live "setup adds Docker apt repo when docker-ce-rootless-extras missing" "$SETUP" -Fq 'get.docker.com'
check_live "setup prints OPENCODE_DOCKER_HOST on stdout" "$SETUP" -Fq 'echo "OPENCODE_DOCKER_HOST=$_sock_show"'
check_live "setup reads opencode user from install.conf" "$SETUP" -Fq 'OPENCODE_USER="opencode"'
check_live "setup checks systemd for docker-rootless" "$SETUP" -Fq 'systemctl --user is-active dbus'
# #660 (pr-00657 a S1): the /run/user/<uid> diagnostic dump is a NAME
# LISTING of an agent-owned 0700 dir (entry names agent-chosen) — the
# display scrub of the #646 list-arm idiom must sit on the ls line. The
# block itself needs root + a broken systemd user session (not
# unit-drivable); the wiring pin guards the scrub's presence.
check_live "setup scrubs the /run/user listing for display" "$SETUP" \
    -Fq 'ls -la "/run/user/$OC_UID" 2>&1 | LC_ALL=C sed -e '"'"'s/[^ -~][^ -~]*/?/g'"'"' -e '"'"'s/^/  /'"'"' >&2'
# the status dump rides the same scrub (its output embeds unit
# Descriptions from the agent-writable ~/.config/systemd/user) — the
# quote-free prefix identifies the line
check_live "setup scrubs the systemctl --user status dump for display" "$SETUP" \
    -Fq 'systemctl --user status 2>&1 | head -10 | LC_ALL=C sed -e'

# --- the OPENCODE_USER shape gate (#860 F18) ---------------------------------------
# The gate is top-level script code between the conf read and the id
# probes; the whole script needs root + apt, so the pin extracts the
# case block (its unique opener span) and drives it under a
# controlled PATH: a flag-shaped value falls back to the canonical
# literal with a WARN on stderr (sanitized form), clean values pass
# through untouched. Order (#1195 row 25, closing the #890 a C11
# position residual): conf read < gate < id probes is now pinned
# below; the drive keeps the semantics — deletion, weakening and
# re-nesting stay caught.
_cbu_lines="$(live_src "$SETUP" | grep -nF \
    -e 's/^OPENCODE_USER=//p' \
    -e 'WARN: invalid OPENCODE_USER value in install.conf' \
    -e 'OC_UID=$(id -u "$OPENCODE_USER"' || true)"
_cbu_read="$(printf '%s\n' "${_cbu_lines:-}" | grep -F 'OPENCODE_USER=//p' | cut -d: -f1)"
_cbu_gate="$(printf '%s\n' "${_cbu_lines:-}" | grep -F 'WARN: invalid' | cut -d: -f1)"
_cbu_probe="$(printf '%s\n' "${_cbu_lines:-}" | grep -F 'OC_UID=$(id -u' | cut -d: -f1)"
if [ -n "${_cbu_read:-}" ] && [ -n "${_cbu_gate:-}" ] && [ -n "${_cbu_probe:-}" ] &&
    [ "${_cbu_read:-0}" -lt "${_cbu_gate:-0}" ] && [ "${_cbu_gate:-0}" -lt "${_cbu_probe:-0}" ]; then
    pass "setup shape-gates OPENCODE_USER after the conf read and before the id probes (order pin, #860 F18)"
else
    fail "setup OPENCODE_USER gate order (read=${_cbu_read:-} gate=${_cbu_gate:-} probe=${_cbu_probe:-}) (#860 F18)"
fi
G18="$(work_new)"
mkdir -p "$G18/bin"
ln -s "$(command -v tr)" "$G18/bin/tr"
ln -s "$(command -v cat)" "$G18/bin/cat"
sed -n '/^case "\$OPENCODE_USER" in$/,/^esac$/p' "$SETUP" >"$G18/block.sh"
_g18_sh="$(command -v sh)"
_g18_run() {
    PATH="$G18/bin" "$_g18_sh" -c '
        OPENCODE_USER="$1"
        block=$(cat "$2")
        eval "$block"
        printf "%s" "$OPENCODE_USER"
    ' sh "$1" "$G18/block.sh" 2>"$G18/err.txt"
}
if [ -s "$G18/block.sh" ] &&
    [ "$(_g18_run '-n')" = "opencode" ] &&
    grep -qF "falling back to 'opencode'" "$G18/err.txt"; then
    check "F18 gate: a flag-shaped OPENCODE_USER falls back to the canonical literal, loudly (#860 F18)" true
else
    check "F18 gate: flag-shaped value survived (got '$(_g18_run '-n')') (#860 F18)" false
fi
# Leg 2 alone passes vacuously against gate deletion (clean value,
# empty block) — leg 1's `[ -s block.sh ]` conjunct is the deletion
# discriminator; the pair is sound (#818 b T1 standard, #890 a C15).
if [ "$(_g18_run 'opencode')" = "opencode" ] && [ ! -s "$G18/err.txt" ]; then
    check "F18 gate: a clean value passes through silently (#860 F18)" true
else
    check "F18 gate: clean value altered or warned (#860 F18)" false
fi
rm -rf "$G18"

echo ""
echo "-- late pins (arg no-op, daemon-start rc) --"
# --yes is an accepted no-op (0.0.44b W16/V28)
_v28_out=$(sh "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/setup-container-backend" --yes 2>&1 || true)
case "$_v28_out" in
    *"unknown arg"*) check "--yes accepted as no-op, usage error only for the missing backend (V28)" false ;;
    *Usage*) check "--yes accepted as no-op, usage error only for the missing backend (V28)" true ;;
    *) check "--yes accepted as no-op (V28, got: $_v28_out)" false ;;
esac

# --- backend switch preserves a hand-set OPENCODE_PODMAN_SOCKET (#211 a F10) ---
# update_install_conf_backend grep-removes all three backend keys and
# re-adds only what the caller hands it; container_backend_apply used
# to hand an always-empty podman_socket, silently deleting a key the
# user added by hand (install.sh preserves it across re-installs).
# Pin: the REAL function against a scratch conf — the key survives a
# switch TO podman-rootless and clears when switching away — plus the
# caller-side carry-over wiring.
_f10_fn="$(extract_func "$CONFIG" update_install_conf_backend)"
if [ -n "$_f10_fn" ]; then
    check "update_install_conf_backend extractable (#211 a F10)" true
    F10="$(work_new)"
    printf 'DEFAULT_USER=dev\nOPENCODE_PODMAN_SOCKET=unix:///run/user/1000/podman/podman.sock\nCONTAINER_BACKEND=docker-rootless\n' \
        >"$F10/install.conf"
    _f10_run() {
        # $1..$3 = backend, docker_host, podman_socket — runs the REAL
        # function against $F10/install.conf with stubbed sudo/_tmp_track.
        (
            INSTALL_CONF="$F10/install.conf"
            _tmp_track() { :; }
            die() {
                echo "die: $*"
                exit 1
            }
            sudo() {
                case "$1" in
                    tee)
                        shift
                        tee "$@"
                        ;;
                    *) "$@" ;;
                esac
            }
            eval "$_f10_fn"
            update_install_conf_backend "$1" "$2" "$3"
        )
    }
    _f10_run podman-rootless "" "unix:///run/user/1000/podman/podman.sock" >/dev/null 2>&1 || true
    if grep -q '^OPENCODE_PODMAN_SOCKET=unix:///run/user/1000/podman/podman.sock$' "$F10/install.conf" &&
        grep -q '^CONTAINER_BACKEND=podman-rootless$' "$F10/install.conf"; then
        check "hand-set podman socket survives the switch TO podman (#211 a F10)" true
    else
        check "hand-set podman socket survives the switch TO podman (#211 a F10)" false
    fi
    _f10_run docker-rootless "unix:///run/user/1000/docker.sock" "" >/dev/null 2>&1 || true
    if grep -q '^OPENCODE_PODMAN_SOCKET=' "$F10/install.conf"; then
        check "socket key clears when switching away (documented direction)" false
    else
        check "socket key clears when switching away (documented direction)" true
    fi
    # Stable merge (#965 S7 — the update-core twin): the old `| sort -u`
    # reordered the whole hand-editable conf; keep-lines (comments and
    # duplicates included) must keep the operator's order, the owned keys
    # append once each.
    cat >"$F10/install.conf" <<'CONF'
# my hand comment
DEFAULT_USER=dev
DEFAULT_USER=dev
OPENCODE_PODMAN_SOCKET=unix:///run/user/1000/podman/podman.sock
CONTAINER_BACKEND=docker-rootless
CONF
    _f10_run docker-rootless "unix:///run/user/1000/docker.sock" "" >/dev/null 2>&1 || true
    if [ "$(cat "$F10/install.conf")" = "$(printf '%s\n' \
        '# my hand comment' \
        'DEFAULT_USER=dev' \
        'DEFAULT_USER=dev' \
        'CONTAINER_BACKEND=docker-rootless' \
        'OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock')" ]; then
        check "backend switch stable-merges: order, comments, duplicates kept (#965 S7)" true
    else
        check "backend switch must stable-merge, got: $(cat "$F10/install.conf") (#965 S7)" false
    fi
    rm -rf "$F10"
    if grep -q 'podman_socket=\$(sed -n .s/\^OPENCODE_PODMAN_SOCKET=//p' "$CONFIG"; then
        check "caller carries the pre-existing key over (#211 a F10 wiring)" true
    else
        check "caller carries the pre-existing key over (#211 a F10 wiring)" false
    fi
else
    check "update_install_conf_backend extractable (#211 a F10)" false
fi

# --- linger message conditioned on its rc (#211 a F13) ----------------------------
# `loginctl enable-linger ... || true` + an unconditional "Linger
# enabled" line claimed session-survival even when enabling failed —
# the rootless daemon died at logout and ddev "randomly" lost its
# backend. Extract the REAL enable_linger and drive it with stubbed
# loginctl: ok -> success, fail -> warn + retry hint, absent -> silent.
_f13_fn="$(extract_func "$SETUP" enable_linger)"
if [ -n "$_f13_fn" ]; then
    check "enable_linger extractable (#211 a F13)" true
    F13="$(work_new)"
    mkdir -p "$F13/bin"
    printf '#!/bin/sh\nexit 0\n' >"$F13/bin/loginctl"
    chmod +x "$F13/bin/loginctl"
    _out=$(OPENCODE_USER=oc F13LOG="$F13/log" PATH="$F13/bin:$PATH" \
        sh -c 'log() { echo "$*" >> "$F13LOG"; }; eval "$1"; enable_linger' sh "$_f13_fn" 2>&1) || true
    case "$_out" in
        *"Linger enabled for oc"*) check "ok rc: success line (#211 a F13)" true ;;
        *) check "ok rc: success line (#211 a F13, got: $_out)" false ;;
    esac
    printf '#!/bin/sh\nexit 1\n' >"$F13/bin/loginctl"
    _out=$(OPENCODE_USER=oc F13LOG="$F13/log" PATH="$F13/bin:$PATH" \
        sh -c 'log() { echo "$*" >> "$F13LOG"; }; eval "$1"; enable_linger' sh "$_f13_fn" 2>&1) || true
    case "$_out" in
        *"WARN: could not enable linger"*"retry: loginctl enable-linger oc"*)
            check "failed rc: warn + retry hint, no success line (#211 a F13)" true
            ;;
        *) check "failed rc: warn + retry hint (got: $_out)" false ;;
    esac
    mkdir -p "$F13/emptybin"
    _f13_sh="$(command -v sh)"
    _out=$(OPENCODE_USER=oc F13LOG="$F13/log" PATH="$F13/emptybin" \
        "$_f13_sh" -c 'log() { echo "$*" >> "$F13LOG"; }; eval "$1"; enable_linger' sh "$_f13_fn" 2>&1) || true
    case "$_out" in
        "") check "no loginctl: block silent (#211 a F13)" true ;;
        *) check "no loginctl: block silent (got: $_out)" false ;;
    esac
    grep -q 'linger enable FAILED for oc' "$F13/log" &&
        check "failed rc logged (#211 a F13)" true ||
        check "failed rc logged (#211 a F13)" false
    rm -rf "$F13"
else
    check "enable_linger extractable (#211 a F13)" false
fi

# --- sysctl message conditioned on its rc (#479 a F7) -----------------------------
# The former inline block wrote the sysctl conf + runtime value behind
# a double `|| true` and then LOGGED "applied before daemon start"
# unconditionally — a failed write (read-only /etc) claimed the daemon
# can bind 80/443 and ddev-router deferred-failed with nothing pointing
# back at provisioning. Extract the REAL apply_unprivileged_port_start
# (the enable_linger extraction twin) and drive it with function stubs:
# ok -> "applied" log only, fail -> WARN + retry hint + FAILED log,
# already-<=80 -> silent, no sudo call at all.
_f7_fn="$(extract_func "$SETUP" apply_unprivileged_port_start)"
if [ -n "$_f7_fn" ]; then
    check "apply_unprivileged_port_start extractable (#479 a F7)" true
    F7="$(work_new)"
    _out=$(F7LOG="$F7/log" sh -c '
        log() { echo "$*" >> "$F7LOG"; }
        cat() { echo 1024; }
        sudo() { return 0; }
        eval "$1"; apply_unprivileged_port_start
    ' sh "$_f7_fn" 2>&1) || true
    if grep -q 'applied before daemon start' "$F7/log" &&
        ! printf '%s' "$_out" | grep -q 'WARN'; then
        check "ok rc: applied log only (#479 a F7)" true
    else
        check "ok rc: applied log only (got: $_out log: $(cat "$F7/log" 2>/dev/null))" false
    fi
    F7B="$(work_new)"
    _out=$(F7LOG="$F7B/log" sh -c '
        log() { echo "$*" >> "$F7LOG"; }
        cat() { echo 1024; }
        sudo() { return 1; }
        eval "$1"; apply_unprivileged_port_start
    ' sh "$_f7_fn" 2>&1) || true
    if printf '%s' "$_out" | grep -q 'WARN: could not set net.ipv4.ip_unprivileged_port_start=80' &&
        printf '%s' "$_out" | grep -q 'retry: sudo sysctl -w' &&
        grep -q 'setting ip_unprivileged_port_start=80 FAILED' "$F7B/log" &&
        ! grep -q 'applied before daemon start' "$F7B/log"; then
        check "failed rc: WARN + retry hint + FAILED log, no applied claim (#479 a F7)" true
    else
        check "failed rc: WARN + retry hint + FAILED log (got: $_out log: $(cat "$F7B/log" 2>/dev/null))" false
    fi
    F7C="$(work_new)"
    _out=$(F7LOG="$F7C/log" sh -c '
        log() { echo "$*" >> "$F7LOG"; }
        cat() { echo 80; }
        sudo() { echo "SUDO-CALLED" >> "$F7LOG"; return 0; }
        eval "$1"; apply_unprivileged_port_start
    ' sh "$_f7_fn" 2>&1) || true
    if [ -z "$_out" ] && [ ! -s "$F7C/log" ]; then
        check "already <=80: silent, no sudo call (#479 a F7)" true
    else
        check "already <=80: silent (got: $_out log: $(cat "$F7C/log" 2>/dev/null))" false
    fi
    rm -rf "$F7" "$F7B" "$F7C"
else
    check "apply_unprivileged_port_start extractable (#479 a F7)" false
fi

# pr-00507 a M1: the get.docker.com staging mktemp is named-cause now
# (the #479 a F18 class, swept by review round a): a raw `|| exit 1`
# aborted provisioning with only mktemp's own diagnostic, the
# interrupted step unnamed. Presence pin — the site is inline in the
# provisioning function (no extraction arm like the F7 block above).
check_live "get.docker.com mktemp failure names the interrupted install (pr-00507 a M1)" "$SETUP" \
    -qF 'mktemp failed (is \$TMPDIR writable?) — get.docker.com install NOT run'

# #826 B7: the get.docker.com step discloses its trust model in-code (the
# #662 S2 class, same disposition as install-core's opencode.ai
# installer): rolling script, digest-free, root-exec, gated by the
# flow-level container-backend opt-in. The pinned literal is itself a
# full-line comment — the canonical comment-strip rider would delete the
# pinned bytes and make the pin unmatchable, so this site rides the raw
# file as a REGISTERED INVERSION (conventions.md "Source-counting pins";
# tripwire count in test-rider-lint.sh bumped 2 -> 3 in the same diff).
check "get.docker.com step carries the trust-model disclosure (#826 B7)" \
    grep -qF '#826 B7, same disposition as install-core' "$SETUP" # rider-inversion (comment-literal pin)

# --- subuid/subgid fields validated before arithmetic (#211 a F16) ----------------
# allocate_range fed raw /etc/subuid fields into $(( )) — digit-leading
# junk aborted provisioning under set -e with a cryptic foreign error,
# leading zeros misparsed as octal. Malformed lines now warn and skip.
# Pin: the REAL function against a scratch file carrying one good and
# three malformed lines — warns for the bad ones, correct allocation
# past the good range, rc 0.
_f16_fn="$(extract_func "$SETUP" allocate_range)"
if [ -n "$_f16_fn" ]; then
    check "allocate_range extractable (#211 a F16)" true
    F16="$(work_new)"
    printf 'gooduser:100000:65536\njunk:12abc:100\nzeros:010:100\nalpha:abc:100\nzerocount:1000:09\noverflow:99999999999999999999:1\nu32max:9999999999:100\nzerostart:0:1000\n' >"$F16/subuid"
    _out=$(F16FILE="$F16/subuid" sh -c '
        log() { :; }
        eval "$1"
        allocate_range "$F16FILE" f16user
    ' sh "$_f16_fn" 2>&1) || _f16_rc=$?
    # Guarded counts (#260, the #244 f W1 class): grep -c exits 1 on zero
    # matches — under set -e the bare assignment aborted before the
    # malformed-lines FAIL could record.
    _f16_warn=$(printf '%s\n' "$_out" | grep -c 'malformed line(s) skipped' || true)
    _f16_cnt=$(printf '%s\n' "$_out" | sed -n 's/.*warn: \([0-9]*\) malformed.*/\1/p')
    _f16_alloc=$(grep -c '^f16user:165536:65536$' "$F16/subuid" 2>/dev/null || true)
    # u32max (10 digits > 4294967295) is malformed on VALUE (#211 c W9)
    # — the length gate alone passed it. zerostart "0" is a GOOD line
    # (#211 c W10): accepted as an occupied empty range, so it must NOT
    # bump the malformed count — both sit in the fixture above.
    if [ "${_f16_rc:-0}" -eq 0 ] && [ "$_f16_warn" = "1" ] && [ "$_f16_cnt" = "6" ] &&
        [ "$_f16_alloc" = "1" ]; then
        check "malformed lines warn+skip, allocation correct (#211 a F16; b W10: zero-count + overflow; c W9: u32 value cap; c W10: zero-start accepted)" true
    else
        check "malformed lines warn+skip, allocation correct (rc=${_f16_rc:-0} warns=$_f16_cnt alloc=$_f16_alloc out=$_out)" false
    fi
    # The warn's enumeration must name EVERY skip cause (#211 e W2):
    # the value cap (#211 c W9) added a third — an above-u32-max line is
    # neither non-numeric nor leading-zero, and the fixture drives it.
    case "$_out" in
        *"above-u32-max"*) check "malformed warn names all skip causes incl. value cap (#211 e W2)" true ;;
        *) check "malformed warn names the value-cap cause (out=$_out) (#211 e W2)" false ;;
    esac
    rm -rf "$F16"
else
    check "allocate_range extractable (#211 a F16)" false
fi

# --- dot-bearing user must not false-match a near-name entry (#1175 W6) ------
# allocate_range grepped `^${user}:` with the conf value as the REGEX: the
# shape gate admits interior dots (A-Za-z0-9_.-), so user `opencode.test`
# compiled a wildcard and matched a foreign `opencode-test:` line — the
# false "already has an entry" skipped the allocation and the rootless
# daemon failed far from the cause. Pin: the REAL function (the F16
# extract model above) against a scratch file holding the foreign
# near-name entry — the dot user must get its own range appended. The
# exact-entry control must keep its line WITHOUT a duplicate (an
# over-escape regression would allocate a second range).
# Budget note: LOW severity, the two-arm fixture exceeds the ~30-line LOW
# pin cap — the issue's triage prescribes the fixture class (the #211 a
# F16 extract harness, "the model for a new dot-user pin"), the override
# arm applies (conventions.md, "Pin-cost budget"), disclosed here per
# rule (#1251 a C2).
_w6_fn="$(extract_func "$SETUP" allocate_range)"
if [ -n "$_w6_fn" ]; then
    check "allocate_range extractable (#1175 W6)" true
    W6="$(work_new)"
    printf 'opencode-test:100000:65536\n' >"$W6/subuid"
    _w6_rc=0
    W6FILE="$W6/subuid" sh -c '
        log() { :; }
        eval "$1"
        allocate_range "$W6FILE" opencode.test
    ' sh "$_w6_fn" >/dev/null 2>&1 || _w6_rc=$?
    _w6_alloc=$(grep -c '^opencode\.test:165536:65536$' "$W6/subuid" 2>/dev/null || true)
    if [ "$_w6_rc" -eq 0 ] && [ "$_w6_alloc" = "1" ]; then
        check "dot user allocates past a near-name entry (#1175 W6)" true
    else
        check "dot user allocates past a near-name entry (rc=$_w6_rc alloc=$_w6_alloc) (#1175 W6)" false
    fi
    printf 'opencode.test:100000:65536\n' >"$W6/subuid"
    _w6_rc=0
    W6FILE="$W6/subuid" sh -c '
        log() { :; }
        eval "$1"
        allocate_range "$W6FILE" opencode.test
    ' sh "$_w6_fn" >/dev/null 2>&1 || _w6_rc=$?
    _w6_keep=$(grep -c 'opencode\.test' "$W6/subuid" 2>/dev/null || true)
    if [ "$_w6_rc" -eq 0 ] && [ "$_w6_keep" = "1" ]; then
        check "dot user's exact entry is kept without a duplicate (#1175 W6 control)" true
    else
        check "dot user's exact entry is kept without a duplicate (rc=$_w6_rc lines=$_w6_keep) (#1175 W6 control)" false
    fi
    rm -rf "$W6"
else
    check "allocate_range extractable (#1175 W6)" false
fi

# pr-00263 a F13 + d W4: the daemon-start rc decides the ready message
# — a failed start must WARN, not read as ready; the socket var still
# prints for the caller (the wrapper re-probes every session start).
# Exact count (d W4): capture + default + three gate/print sites = 5 —
# a floor pin would survive deletion of the capture mechanism itself.
check_live "failed daemon start warns instead of ready (pr-00263 a F13)" "$SETUP" \
    -Fq 'daemon start FAILED (rc=$_dc_start_rc)'
# Comment-strip rider (#261, the #244 g W1 class — sweep find beyond the
# issue list): a commented-out observation site stops counting.
_dcsrc_n="$(live_src "$SETUP" | grep -c "_dc_start_rc" || true)"
check "daemon start rc observed at every site, exactly 5 (pr-00263 a F13 + d W4; observed: $_dcsrc_n)" \
    [ "$_dcsrc_n" = 5 ]

# --- config.sh socket rows: the unknown arm (#860 F24) -----------------------------
# container_backend_status runs inside config.sh (sourced ui.sh, root
# caller); the pin extracts the REAL function and drives it with a
# recording ui_kv family under a controlled PATH. A configured docker
# socket whose parent dir is non-traversable reports UNKNOWN, never a
# red "NOT reachable" (the status-core twin arm, #841). Root-hermetic
# (#859 shape): root traverses 000 dirs, so the legs are skipped with
# a disclosed row under a root runner.
check_live "config.sh socket rows carry the unknown arm (#860 F24)" "$CONFIG" \
    -Fq 'unknown — parent dir not traversable'
_cbs_fn="$(extract_func "$CONFIG" container_backend_status)"
if [ -n "$_cbs_fn" ] && [ "$(id -u)" != 0 ]; then
    F24="$(work_new)"
    mkdir -p "$F24/bin" "$F24/locked"
    ln -s "$(command -v dirname)" "$F24/bin/dirname"
    ln -s "$(command -v cat)" "$F24/bin/cat"
    chmod 000 "$F24/locked"
    printf '%s\n' "$_cbs_fn" >"$F24/fn.sh"
    _cbs_sh="$(command -v sh)"
    _cbs_run() {
        ROWS="$1" BACKEND="$2" DOCK="$3" PMSOCK="$4" FN="$F24/fn.sh" PATH="$F24/bin" "$_cbs_sh" -c '
            ui_kv() { printf "%s|%s\n" "$1" "$2" >>"$ROWS"; }
            ui_kv_ok() { ui_kv "$1" "$2"; }
            ui_kv_bad() { ui_kv "$1" "$2"; }
            ui_kv_warn() { ui_kv "$1" "$2"; }
            ui_detail() { :; }
            UI_GREEN=""; UI_RED=""; UI_YELLOW=""
            CONTAINER_BACKEND="$BACKEND"
            OPENCODE_DOCKER_HOST="$DOCK"
            OPENCODE_PODMAN_SOCKET="$PMSOCK"
            eval "$(cat "$FN")"
            container_backend_status
        ' sh
    }
    # unknown leg: parent exists, opaque for a non-root caller
    : >"$F24/rows"
    _cbs_run "$F24/rows" docker-rootless "unix://$F24/locked/docker.sock" "" >/dev/null 2>&1 || true
    if grep -qF 'socket|unknown — parent dir not traversable' "$F24/rows" &&
        ! grep -qF 'NOT reachable' "$F24/rows"; then
        check "config.sh socket: non-traversable parent reports unknown, never red (#860 F24)" true
    else
        check "config.sh socket: non-traversable parent reports unknown, never red (#860 F24)" false
    fi
    # NOT-reachable leg: parent traversable, no socket inside
    mkdir -p "$F24/open"
    : >"$F24/rows2"
    _cbs_run "$F24/rows2" docker-rootless "unix://$F24/open/docker.sock" "" >/dev/null 2>&1 || true
    if grep -qF 'NOT reachable' "$F24/rows2" &&
        ! grep -qF 'unknown' "$F24/rows2"; then
        check "config.sh socket: traversable parent without socket stays red (#860 F24)" true
    else
        check "config.sh socket: traversable parent without a socket must stay red (#860 F24)" false
    fi
    # podman twin leg (#890 a C12): the identical unknown row must
    # hold in the podman arm too — the presence pin cannot attribute
    # its match to an arm
    : >"$F24/rows3"
    _cbs_run "$F24/rows3" podman-rootless "" "unix://$F24/locked/podman.sock" >/dev/null 2>&1 || true
    if grep -qF 'socket|unknown — parent dir not traversable' "$F24/rows3" &&
        ! grep -qF 'NOT reachable' "$F24/rows3"; then
        check "config.sh socket: podman twin arm reports unknown, never red (#860 F24)" true
    else
        check "config.sh socket: podman twin arm reports unknown, never red (#860 F24)" false
    fi
    chmod 755 "$F24/locked" 2>/dev/null || true
    rm -rf "$F24"
elif [ -z "$_cbs_fn" ]; then
    check "container_backend_status extractable (#860 F24)" false
else
    echo "  pin skipped: the F24 unknown-arm legs need a non-root uid (root reads through 000) (#860 F24)"
fi

# --- config.sh socket/backend rows: the render strip (#992 U5) ---------------------
# The conf-derived backend/socket values print STRIPPED (#846 idiom) —
# ESC/CSI bytes in a hand-edited install.conf must not reach the
# operator's terminal raw. Same drive shape as the F24 block above
# (extracted REAL function, recording ui_kv family), but root-safe: the
# legs only use sockets that do not exist, so the NOT-reachable/unknown
# arms render without any 000-dir traversal. The recording rows capture
# the values verbatim — a raw ESC byte would land in the rows file and
# the no-ESC assertion reds; the stripped residue ([31m…) proves the
# row still names its value.
_cbs_fn="$(extract_func "$CONFIG" container_backend_status)"
if [ -n "$_cbs_fn" ]; then
    N992="$(work_new)"
    mkdir -p "$N992/bin"
    for _t in dirname cat tr; do
        if _tp="$(command -v "$_t" 2>/dev/null)"; then
            ln -s "$_tp" "$N992/bin/$_t"
        fi
    done
    printf '%s\n' "$_cbs_fn" >"$N992/fn.sh"
    _cbs992_sh="$(command -v sh)"
    _cbs992_run() { # $1 rows $2 backend $3 dock $4 pmsock
        ROWS="$1" BACKEND="$2" DOCK="$3" PMSOCK="$4" FN="$N992/fn.sh" PATH="$N992/bin" \
            "$_cbs992_sh" -c '
            ui_kv() { printf "%s|%s\n" "$1" "$2" >>"$ROWS"; }
            ui_kv_ok() { ui_kv "$1" "$2"; }
            ui_kv_bad() { ui_kv "$1" "$2"; }
            ui_kv_warn() { ui_kv "$1" "$2"; }
            ui_detail() { :; }
            UI_GREEN=""; UI_RED=""; UI_YELLOW=""
            CONTAINER_BACKEND="$BACKEND"
            OPENCODE_DOCKER_HOST="$DOCK"
            OPENCODE_PODMAN_SOCKET="$PMSOCK"
            eval "$(cat "$FN")"
            container_backend_status
        ' sh
    }
    # docker socket with an ESC-renamed path: the row carries the
    # stripped bytes, never the raw ESC.
    : >"$N992/rows-d"
    _cbs992_run "$N992/rows-d" docker-rootless "unix:///tmp/$(printf '\033[31m')sock" "" >/dev/null 2>&1 || true
    if grep -qF 'socket|NOT reachable — unix:///tmp/[31msock' "$N992/rows-d" &&
        ! grep -q "$(printf '\033')" "$N992/rows-d"; then
        check "config.sh docker socket row renders the ESC-bearing value stripped (#992 U5)" true
    else
        check "config.sh docker socket row renders the ESC-bearing value stripped (#992 U5)" false
    fi
    # podman twin.
    : >"$N992/rows-p"
    _cbs992_run "$N992/rows-p" podman-rootless "" "unix:///tmp/$(printf '\033[31m')podman.sock" >/dev/null 2>&1 || true
    if grep -qF 'socket|NOT reachable — unix:///tmp/[31mpodman.sock' "$N992/rows-p" &&
        ! grep -q "$(printf '\033')" "$N992/rows-p"; then
        check "config.sh podman socket row renders the ESC-bearing value stripped (#992 U5)" true
    else
        check "config.sh podman socket row renders the ESC-bearing value stripped (#992 U5)" false
    fi
    # unknown backend value with an ESC byte: backend + unknown rows
    # both stripped.
    : >"$N992/rows-u"
    _cbs992_run "$N992/rows-u" "$(printf 'kube\033[31mnetes')" "" "" >/dev/null 2>&1 || true
    if grep -qF 'backend|kube[31mnetes' "$N992/rows-u" &&
        grep -qF "backend|unknown 'kube[31mnetes'" "$N992/rows-u" &&
        ! grep -q "$(printf '\033')" "$N992/rows-u"; then
        check "config.sh unknown-backend rows render the ESC-bearing value stripped (#992 U5)" true
    else
        check "config.sh unknown-backend rows render the ESC-bearing value stripped (#992 U5)" false
    fi
    rm -rf "$N992"
else
    echo "  pin skipped: container_backend_status not extractable (#992 U5)"
fi

# --- #902 sweep: the subuid append aborts NAMED ---------------------------------
# The allocate_range tail appended the recorded range unobserved under the
# script's set -e — a failing write died un-named before the "Allocated" row.
# Content-anchored extract, $file pointed at scratch.
_cb902="$(work_new)"
mkdir -p "$_cb902"
_cb902_conf="$_cb902/subuid"
_cb902_frag="$(awk -v s='Observed append (#902 sweep): a failing write' -v t='log "allocated subuid/subgid for ${user}' 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$SETUP")"
_cb902_run() { # sets _cb902_out / _cb902_rc
    _cb902_rc=0
    _cb902_out=$(sh -c '
        user=demouser start=100000 count=65534
        file="$1"
        eval "$2"
    ' sh "$_cb902_conf" "$_cb902_frag" 2>&1) || _cb902_rc=$?
}
_cb902_run
if [ "$_cb902_rc" -eq 0 ] &&
    grep -qx 'demouser:100000:65534' "$_cb902_conf" &&
    printf '%s\n' "$_cb902_out" | grep -qF 'Allocated demouser subuid/subgid range'; then
    pass "subuid append: the green arm records the range and reports it (#902 sweep)"
else
    fail "subuid append green leg broken (rc=$_cb902_rc out=$_cb902_out) (#902 sweep)"
fi
# A failing append injects via a DIRECTORY operand (>> on a dir fails
# EISDIR for every uid — root-safe injection, #902 a A7).
rm -rf "${_cb902_conf:?}"
mkdir "$_cb902_conf"
_cb902_run
rmdir "$_cb902_conf" 2>/dev/null || true
if [ "$_cb902_rc" -ne 0 ] &&
    printf '%s\n' "$_cb902_out" | grep -qF 'WARN: could not record the subuid/subgid range for demouser' &&
    ! printf '%s\n' "$_cb902_out" | grep -qF 'Allocated'; then
    pass "subuid append: a failing write aborts named before the Allocated row (#902 sweep)"
else
    fail "subuid append failure must abort named (rc=$_cb902_rc out=$_cb902_out) (#902 sweep)"
fi
# A4: the present-gate three-way — an unreadable subuid file (grep rc 2,
# injected as a DIRECTORY: grep on a dir dies rc 2 for every uid, #902 a A7)
# must skip NAMED, never allocate a duplicate; a present entry returns 0
# silent.
_cb902_gate="$(awk -v s='If the user already has an entry' -v t='while true; do' 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$SETUP")"
_cb902_gate_run() { # sets _cb902_out / _cb902_rc; evals INSIDE a function —
    # the fragment carries the shipped `return 0`, and a top-level return
    # exits rc 0 under dash but errors rc 2 under bash-as-sh (round b B3)
    _cb902_rc=0
    _cb902_out=$(sh -c '
        user=demouser
        file="$1"
        GATE_FRAG="$2"
        gate_under_test() { eval "$GATE_FRAG"; }
        gate_under_test
    ' sh "$_cb902_conf" "$_cb902_gate" 2>&1) || _cb902_rc=$?
}
printf 'demouser:100000:65534\n' >"$_cb902_conf"
_cb902_gate_run
# B6 companion: the extract must CARRY the return-0 arm — the behavioral
# silent-keep observable alone cannot distinguish the arm from its deletion
# (both yield rc 0, empty out).
_cb902_has_ret="$(printf '%s' "$_cb902_gate" | grep -cF 'return 0' || true)"
if [ "$_cb902_rc" -eq 0 ] && [ -z "$_cb902_out" ] && [ "$_cb902_has_ret" = 1 ]; then
    pass "subuid gate: a present entry returns silent-keep (return-0 arm present) (#902 a A4, b B6)"
else
    fail "subuid gate present leg broken (rc=$_cb902_rc out=$_cb902_out ret=$_cb902_has_ret) (#902 a A4, b B6)"
fi
rm -rf "${_cb902_conf:?}"
mkdir "$_cb902_conf"
_cb902_gate_run
rmdir "$_cb902_conf" 2>/dev/null || true
if [ "$_cb902_rc" -ne 0 ] &&
    printf '%s\n' "$_cb902_out" | grep -qF 'WARN: could not read' &&
    printf '%s\n' "$_cb902_out" | grep -qF 'provisioning aborted'; then
    pass "subuid gate: an unreadable file aborts NAMED, no allocation fires (#902 a A4, b B7)"
else
    fail "subuid gate dead probe must abort named (rc=$_cb902_rc out=$_cb902_out) (#902 a A4, b B7)"
fi

# --- #1075 pr 2: the unknown-arg refusal renders the argv twin ----------------
# the unknown-arg refusal renders operator argv raw — a foreign value the operator must read
# back, so the C0+DEL value idiom (faithful printable bytes) with the
# printf-side renderer (#1083 a A1: the strip keeps backslash; dash echo
# would re-materialize text-spelled escapes). Two legs: a RAW ESC byte in
# argv must not re-materialize, and a TEXT-spelled '\033' must render
# verbatim without becoming a real ESC byte (the A1 renderer hole). The
# capture is the refusal only (the script exits at the gate) — the absence
# leg is sound unscoped.
_cb_esc_run() { # $1 = the arg to plant — captures rc + output
    _cbesc_rc=0
    _cbesc_out="$(sh "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/setup-container-backend" "$1" 2>&1)" || _cbesc_rc=$?
}
_cb_esc_run "bad$(printf '\033')arg"
if [ "$_cbesc_rc" -eq 1 ] &&
    printf '%s' "$_cbesc_out" | grep -qF "unknown arg 'badarg'" &&
    ! printf '%s' "$_cbesc_out" | grep -q "$(printf '\033')"; then
    pass "unknown-arg refusal: ESC argv renders the scrubbed twin (#1075 pr 2)"
else
    fail "unknown-arg ESC scrub broken (rc=$_cbesc_rc out=$(printf '%s' "$_cbesc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
_cb_esc_run 'bad\033arg'
if [ "$_cbesc_rc" -eq 1 ] &&
    printf '%s' "$_cbesc_out" | grep -qF "unknown arg 'bad\\033arg'" &&
    ! printf '%s' "$_cbesc_out" | grep -q "$(printf '\033')"; then
    pass "unknown-arg refusal: text-spelled escape renders verbatim, never a real ESC (#1075 pr 2, #1083 a A1 renderer)"
else
    fail "unknown-arg text-spelled leg broken (rc=$_cbesc_rc out=$(printf '%s' "$_cbesc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "unknown-arg refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend" -Fq '_scb_arg_show="$(printf'
check_live "unknown-arg refusal renders the twin (row pin, #1075 pr 2)" \
    "$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend" -Fq "unknown arg '\$_scb_arg_show'"
# The unknown-backend twin: BACKEND is assigned only inside the
# vocabulary case today, so a hostile render is not argv-reachable — the
# twin is the defensive display scrub for assignment drift; the construct
# pin holds it, the ESC drive rides the unknown-arg arm (the file's real
# operator-argv seam).
check_live "unknown-backend refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend" -Fq '_scb_backend_show="$(printf'
check_live "unknown-backend refusal renders the twin (row pin, #1075 pr 2)" \
    "$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend" -Fq "Unknown backend: \$_scb_backend_show"

# --- #1076 pr 3: the pkgs/SOCK echo rows + the linger log spot ---------------
# Construct pins for the vacuous-today twins, row pins per converted row.
SETUP="$REPO/files/opencode-permissions-kit-lib/bin/setup-container-backend"
check_live "package-list twin assigned (construct pin, #1076 pr 3)" \
    "$SETUP" -Fq '_pkgs_show="$(printf'
check_live "socket twin assigned (construct pin, #1076 pr 3)" \
    "$SETUP" -Fq '_sock_show="$(printf'
check_live "pkgs twin raw-degrade fallback armed (#1097 a S2)" \
    "$SETUP" -Fq '|| _pkgs_show="$pkgs"'
check_live "sock twin raw-degrade fallback armed (#1097 a S2)" \
    "$SETUP" -Fq '|| _sock_show="$SOCK"'
check_live "installing row renders the twin (row pin, #1076 pr 3)" \
    "$SETUP" -Fq 'Installing:$_pkgs_show'
check_live "socket-ready row renders the twin (row pin, #1076 pr 3)" \
    "$SETUP" -Fq 'Socket: $_sock_show'
check_live "socket-recorded row renders the twin (row pin, #1076 pr 3)" \
    "$SETUP" -Fq "Socket (recorded for the wrapper's re-probe): \$_sock_show"

# --- #1226 a S2: the setup-container-backend lib loops join -r ----------------
# Counted (a 2-site class: the ui.sh and log.sh candidate loops) over
# live_src — a commented-out join must not count (conventions
# "Source-counting pins"). LINE counting, same disclosed caveat as the
# sibling count pins: the pattern enumerates the KNOWN variable spelling
# ($cand) — a future loop under a third name keeps this count green; any
# deleted or reverted join reds (count drops).
_scb_joins="$(live_src "$SETUP" | grep -c 'if \[ -f "\$cand" \] && \[ -r "\$cand" \]' || true)"
if [ "${_scb_joins:-0}" -eq 2 ]; then
    pass "lib resolver loops join -r (both candidate loops; #1226 a S2)"
else
    fail "setup-container-backend resolver joins drifted (got=${_scb_joins:-0} want=2) (#1226 a S2)"
fi

# Log spot pin: the linger-failed row through the REAL log() (no stub —
# stubs bypass the channel scrub and prove nothing, the _1076_log_out
# shape). Hostile bytes ride the OPENCODE_USER seam; the double
# LOG_DIR/LOG_FILE set is load-bearing (log.sh resets both at source
# time to /var/log — without the re-set the pin writes the host's real
# log).
_lg6_fn="$(extract_func "$SETUP" enable_linger)"
if [ -n "$_lg6_fn" ]; then
    _lg6_w="$(work_new)"
    mkdir -p "$_lg6_w/log"
    _lg6_out=$(
        sh -c '
            loginctl() { return 1; }
            LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
            . "'"$REPO"'/files/opencode-permissions-kit-lib/sh/log.sh"
            LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
            eval "$2"
            OPENCODE_USER="op$(printf '\''\033'\'')code" enable_linger
        ' sh "$_lg6_w" "$_lg6_fn" 2>&1
    ) || true
    if grep -qF 'linger enable FAILED for opcode' "$_lg6_w/log/kit.log" 2>/dev/null &&
        ! grep -q "$(printf '\033')" "$_lg6_w/log/kit.log" 2>/dev/null; then
        pass "log spot pin: the linger FAILED row lands scrubbed in LOG_FILE through the real loop (#1076 pr 3)"
    else
        fail "log spot pin scrub leg failed (linger row, out=$(printf '%s' "$_lg6_out" | tr -d '\000-\037\177' | head -2)) (#1076 pr 3)"
    fi
else
    fail "log spot pin: enable_linger not extractable (#1076 pr 3)"
fi

suite_done "container backend tests"
