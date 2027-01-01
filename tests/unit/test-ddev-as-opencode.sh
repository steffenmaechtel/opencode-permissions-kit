#!/bin/sh
# Unit tests for the "ddev always runs as the opencode user" feature
# (DDEV-WORKING §7): bin/ddev-as-opencode (sudoers helper) +
# ddev-terminal.sh (sourced `ddev()` shell function) + bin/ddev-as-opencode.
# Runs against the repo files as the CURRENT user — no root, no real
# opencode user required. Verifies:
#   - the helper refuses any non-opencode caller (exit 1)
#   - the helper's ddev resolution / env / exec logic (static)
#   - the function file sources cleanly, defines `ddev()`, and the
#     already-opencode branch execs the REAL ddev (no recursion)
#   - no reference to the removed legacy bin/ddev shim anywhere
#   - wiring: sudoers rule, install.sh/update.sh fetch+deploy+hook,
#     config.sh .ddev handover, status.sh reporting,
#     Makefile target, CI run step + git exec bit
# Run: sh tests/unit/test-ddev-as-opencode.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="$SCRIPT_DIR/../../files"
HELPER="$FILES/opencode-permissions-kit-lib/bin/ddev-as-opencode"
FUNC="$FILES/opencode-permissions-kit-lib/sh/ddev-terminal.sh"
TEMPLATE="$FILES/opencode-permissions-kit-lib/templates/opencode.jsonc"
SUDOERS="$FILES/opencode-permissions-kit-lib/templates/sudoers.template"
INSTALL="$FILES/install.sh"
INSTALL_CORE="$FILES/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$FILES/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$FILES/opencode-permissions-kit-lib/sh/update-core.sh"
CONFIG="$FILES/opencode-permissions-kit-lib/management/config.sh"
DEPLOYLIB="$FILES/opencode-permissions-kit-lib/sh/deploy-lib.sh"
KIT="$FILES/opencode-permissions-kit-lib/bin/opk"
HANDOVER="$FILES/opencode-permissions-kit-lib/sh/ddev-handover.sh"

# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"
# AE1 (issue #1012 e) + AF1 (issue #1012 f): ddev_handover_root arms
# the display twin (the #925 D7 sibling idiom) and ALL SEVEN
# refusal/degradation rows render it — COUNT-based over the function's
# own range (the AC4 lesson). The round-e pin codified an incomplete
# scrub (5 = arming + 4 of 7 rows) and its comment claimed the rows
# were "the file's raw-render holdout" — false at function level
# (three sibling rows rendered raw beside the scrubbed four); both
# corrected here (#1012 f AF1).
_ae1_n="$(sed -n '/^ddev_handover_root() {/,/^}$/p' "$HANDOVER" | grep -cF 'dhr_show' || true)"
if [ "${_ae1_n:-0}" -eq 8 ]; then
    pass "ddev-handover root rows render the display twin (arming + 7 rows) (#1012 e AE1, f AF1)"
else
    fail "ddev-handover: the ddev_handover_root display family found ${_ae1_n:-0} of 8 (#1012 e AE1, f AF1)"
fi

# AB8 (issue #1012 b AB8, the W9/heal-index-head idiom): the post-mv
# owner restore carries -h -- — a link swapped into the Recheck-C window
# is relabeled itself, never the dereferenced target.
check_live "handover post-mv restore chown carries -h and -- (#1012 b AB8)" \
    "$HANDOVER" -qF 'chown -h "$ddf_u:$ddf_g" -- "$ddf_cfg"'
# Hermetic dev-owned checks: never read this machine's real install.conf
# (ddev_devowned_enabled falls back to the stamp) — point it at nothing.
OPK_INSTALL_CONF="/nonexistent-opk-test-install.conf"
export OPK_INSTALL_CONF
STATUS="$FILES/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$FILES/opencode-permissions-kit-lib/sh/status-core.sh"
MAKEFILE="$SCRIPT_DIR/../../Makefile"
TEST_CI="$SCRIPT_DIR/../../.github/workflows/test-unit.yml"

# Deterministic fixture modes (issue #112): the handover's top-inode fast
# path skips chown -R/chmod -R (and its echo) on already-conforming
# trees — under a developer's umask 002 freshly mkdir'ed dirs would
# conform immediately and flip the first-run assertions below.
umask 022

check_fail() {
    local desc="$1"
    shift
    if "$@"; then
        fail "$desc (expected absence, got a match)"
    else
        pass "$desc"
    fi
}

TMPDIR=$(mktemp -d)
# widen to every bare receiver of the suite + signal arms (#283): the
# WF/SH/DF/CONF/VCHAIN/HWORK/BH/DFH/RN/DWORK/RACE/_112_dir families
# lived outside $TMPDIR with only inline rm on their normal paths — a
# set -e abort inside the window leaked them. Function form: the
# receiver list is far too long for one line; unset-safe operands skip
# cleanly (several receivers are created inside conditionals).
# HRH joined with the sweep finds VN + BS1 (same shape, pre-existing —
# #314 a F4's class sweep); the receiver-completeness probe below keeps
# the list honest from here on.
_trap_cleanup() {
    # Chain the harness work registry cleanup (#1152): the suite keeps
    # its own trap (unconverted, the raw-mktemp receiver idiom), which
    # replaced the harness's central trap -- but hostile_stdio_python
    # (the #510 wrapper bin below) still registers its dir into the
    # registry FILE, whose collector was disarmed. Without this chain
    # every run leaked the registry file plus the python3 stub dir.
    _work_cleanup
    rm -rf "${TMPDIR:-}" "${WF:-}" "${SH_STUB:-}" "${SH:-}" \
        "${DF_STUB:-}" "${DF:-}" "${DFW:-}" "${CONF:-}" "${VCHAIN:-}" \
        "${HWORK:-}" "${HRH:-}" "${BH:-}" "${DFH:-}" "${DFH2:-}" \
        "${RN:-}" "${VN:-}" "${BS1:-}" "${DWORK:-}" "${RACE:-}" \
        "${RACESTUB:-}" "${RACESP:-}" "${RACESPS:-}" "${RACEC:-}" \
        "${RACECT:-}" "${RACEF:-}" "${RACEFT:-}" "${_112_dir:-}" \
        "${CB285:-}" "${SWAPF:-}" "${SWAPB:-}" "${SWAPR:-}" \
        "${SWAPRB:-}" "${D2_dir:-}" "${D7STUB:-}" "${_696_dir:-}" \
        "${RN912BIN:-}"
}
trap _trap_cleanup EXIT INT TERM

# --- receiver completeness (#314 a F4): every mktemp receiver of this
# suite file must appear in _trap_cleanup's rm -rf list in the unset-safe
# "${VAR:-}" form — an unlisted receiver leaks its scratch dir on every
# abort (the #283 leak class). Self-referential: the probe greps THIS
# file, so a future mktemp whose receiver never reaches the list goes red
# right here, before any test section runs. Indented receivers (BS1's
# conditional-creation shape) are covered by the leading-space-tolerant
# pattern — that shape is exactly the sibling the manual sweeps missed.
# (#328 a A1): quoted receivers (VAR="$(mktemp …)") are matched too —
# the original ERE required =( adjacent and a quoted receiver slipped
# past; quoting style must not blind the guard (pinned below by the
# planted-receiver probe pin).
_opk_recv_check() {
    _orc_list=$(extract_func "$1" _trap_cleanup)
    _orc_rc=0
    for _orc_v in $(grep -oE '^[[:space:]]*[A-Za-z_0-9]+="?[[:space:]]*\$\(mktemp' "$1" | cut -d= -f1 | sort -u); do
        _orc_pat=$(printf '"${%s:-}"' "$_orc_v")
        printf '%s' "$_orc_list" | grep -qF "$_orc_pat" || {
            echo "  receiver completeness: $_orc_v is a mktemp receiver but missing from _trap_cleanup (add it to the rm -rf list)" >&2
            _orc_rc=1
        }
    done
    return "$_orc_rc"
}
check "trap cleanup lists every mktemp receiver (receiver completeness)" \
    _opk_recv_check "$(readlink -f "$0")"

# The registry chain pin (#1152): hostile_stdio_python registers its
# wrapper dir into the harness registry FILE, whose central trap this
# suite's own trap replaced -- the _work_cleanup chain line is what
# collects it. Extraction leg rides live_src in the parent (conventions.md
# "Source-counting pins": no live_src inside sh -c).
if live_src "$(readlink -f "$0")" | awk '/^_trap_cleanup\(\)/,/^}/' | grep -qF '_work_cleanup'; then
    pass "trap cleanup chains the harness work registry (#1152)"
else
    fail "trap cleanup must chain the harness work registry (_work_cleanup) -- the #510 stub dir registers there (#1152)"
fi

echo ""
echo "ddev-as-opencode Tests (DDEV-WORKING §7)"
echo "========================================"
echo ""

# --- 1. helper refuses a non-opencode caller ----------------------------------
# Runs as the current user. Skipped when the current user IS the opencode
# user (then the guard must NOT fire) or when root + no opencode user (the
# guard cannot distinguish that case either).
if [ "$(id -u)" != "$(id -u opencode 2>/dev/null || echo 0)" ]; then
    set +e
    OUT=$(sh "$HELPER" --version 2>&1)
    RC=$?
    set -e
    assert_eq "helper refuses a non-opencode caller (exit 1)" "1" "$RC"
    check "helper prints 'must run as' hint" \
        sh -c "printf '%s' \"\$1\" | grep -q 'must run as'" _ "$OUT"
else
    # Skip disclosed, not absorbed (#481 F32): the old arm printed a
    # PASS row and bumped the pass tally for a test that never ran --
    # on kit dev hosts (current user IS opencode) the guard never
    # executes but counted as passed. Sibling suites disclose skips
    # without absorbing them: SKIP rows (test-update-core.sh,
    # test-update-flags.sh), an info row (test-status.sh) -- no
    # counter either way (#495 a A1).
    echo "  SKIP  helper refuses a non-opencode caller (current user IS opencode/undeterminable)"
fi

# --- 1b. #660 (#568 a D7 class): no numeric fallback on the uid probe ------------
# With the opencode user missing (half-uninstalled kit) the old probe's
# `|| echo 0` manufactured uid 0, and a ROOT caller passed the guard (the
# helper then ran ddev as root, which ddev itself refuses with a confusing
# error). The stubbed id makes every NAMED-user probe fail while the bare
# `id -u` reports 0 — a simulated root caller: the guard must still
# refuse. The ddev stub keeps a sabotaged (guard-passing) run from ever
# reaching a host ddev binary.
D7STUB=$(mktemp -d)
mkdir -p "$D7STUB/bin"
# id stub: the BARE caller probe (`id -u`, one flag operand) reports 0 —
# a simulated root caller; any NAMED-user probe (`id -u <name>`, two
# operands) fails — the user is "missing".
printf '#!/bin/sh\n[ "$1" = -u ] && [ "$#" -eq 1 ] && echo 0 && exit 0\nexit 1\n' >"$D7STUB/bin/id"
chmod +x "$D7STUB/bin/id"
printf '#!/bin/sh\necho "ddev stub reached" >&2\nexit 42\n' >"$D7STUB/bin/ddev"
chmod +x "$D7STUB/bin/ddev"
printf 'OPENCODE_USER=whatever\n' >"$D7STUB/conf"
set +e
OUT=$(OPK_INSTALL_CONF="$D7STUB/conf" PATH="$D7STUB/bin:$PATH" sh "$HELPER" --version 2>&1)
RC=$?
set -e
assert_eq "helper refuses a simulated root caller when the user probe fails (#660)" "1" "$RC"
check "guard hint names the user on the probe-failure refusal (#660)" \
    sh -c "printf '%s' \"\$1\" | grep -qF \"must run as user 'whatever'\"" _ "$OUT"
check_fail "helper has no numeric uid fallback left (#660)" \
    grep -qF 'id -u "$OPENCODE_USER" 2>/dev/null || echo 0' "$HELPER"

# (#670 a M2) option-shaped conf user: GNU `id -u "-u"` parses the value
# as a flag and prints the CALLER's uid — the guard self-passed for every
# caller (host-verified in round a). The shape gate falls back to
# 'opencode'; the stubbed id (named probes fail) then refuses. Pre-fix
# the guard passed and the ddev stub was reached (rc 42).
printf 'OPENCODE_USER=-u\n' >"$D7STUB/conf-opt"
set +e
OUT=$(OPK_INSTALL_CONF="$D7STUB/conf-opt" PATH="$D7STUB/bin:$PATH" sh "$HELPER" --version 2>&1)
RC=$?
set -e
assert_eq "helper refuses an option-shaped conf user (#670 a M2)" "1" "$RC"
check "option-shaped user: WARN names the charset-clean value (#670 a M2)" \
    sh -c "printf '%s' \"\$1\" | grep -qF \"WARN: invalid OPENCODE_USER value in install.conf ('-u')\"" _ "$OUT"
check "option-shaped user: guard hint names the fallback user (#670 a M2)" \
    sh -c "printf '%s' \"\$1\" | grep -qF \"must run as user 'opencode'\"" _ "$OUT"
if printf '%s' "$OUT" | grep -qF 'ddev stub reached'; then
    fail "an option-shaped user must not reach the guard-passed path (#670 a M2)"
else
    pass "option-shaped user never reaches the guard-passed path (#670 a M2)"
fi

# --- 2. helper ddev-resolution / env / exec logic (static) ---------------------
check_live "helper resolves the real ddev via PATH" "$HELPER" -q 'command -v ddev'
check_live "helper falls back to /usr/local/bin/ddev" "$HELPER" -qF '/usr/local/bin/ddev'
check_live "helper falls back to /usr/bin/ddev" "$HELPER" -qF '/usr/bin/ddev'
# absolute-value gate (issue #1205, the #1120 family shape): a relative
# PATH hit is never adopted — the loop classifies via [ -x ] and the
# helper EXECUTES the resolved binary directly (exec "$DDEV"), so a
# cwd-planted executable must fall to the standard locations.
check_live "helper resolution loop: only an absolute candidate feeds the probe (#1205)" \
    "$HELPER" -qF '/*) [ -x "$cand" ] && {'
check_live "helper exits 127 with a hint when ddev is missing" "$HELPER" -q 'exit 127'
if live_src "$HELPER" | grep -qF 'export HOME="$OC_HOME"' &&
    live_src "$HELPER" | grep -qF 'OC_HOME="$(getent passwd "$OPENCODE_USER"' &&
    live_src "$HELPER" | grep -qF 'cannot resolve the home of'; then
    pass "helper re-sets HOME for the opencode user, REQUIRED with refusal (#1047)"
else
    fail "helper re-sets HOME for the opencode user (#1047)"
fi
check_live "helper re-sets XDG_RUNTIME_DIR" "$HELPER" -q 'XDG_RUNTIME_DIR'
check_live "helper exports DOCKER_HOST for docker-rootless" "$HELPER" -q 'OPENCODE_DOCKER_HOST'
check_live "helper exports DOCKER_HOST for podman-rootless" "$HELPER" -q 'OPENCODE_PODMAN_SOCKET'
check_live "helper applies umask 002" "$HELPER" -q 'umask 002'
check_live "helper execs the resolved ddev binary" "$HELPER" -q 'exec "$DDEV" "$@"'
check_fail "helper never references the removed legacy bin/ddev shim" \
    sh -c "grep -qE 'opencode-permissions-kit/bin/ddev(\$|[^-])' \"\$1\"" _ "$HELPER"

# --- 2b. working-directory fallback (issue #51) ---------------------------------
# sudo keeps the caller's cwd, so the opencode process can inherit a
# directory it cannot search (the developer's $HOME is 0750 on Ubuntu
# 24.04). ddev's compose loader resolves its embedded schema against the
# process cwd (os.Getwd -> stat "."), which dies with 'error in parsing
# "compose-spec.json": stat .: permission denied' there — the issue #51
# warning on cwd-independent runs like `ddev poweroff`. The helper must
# probe the inherited cwd and fall back to the opencode home, noting it
# on stderr and never aborting the run. Functional with stubs: a fake id
# (constant uid — the guard passes for any user) and a fake ddev (args +
# cwd marker). The unreadable cwd is built with the owner-bit trick: a
# process can SIT in a directory it cannot search (exactly what sudo's
# cwd inheritance produces) but [ -x . ] is false there — the condition
# behind Go's stat(".") EACCES.
check_live "helper probes the inherited cwd for search permission (issue #51)" "$HELPER" -qF 'if ! [ -x . ]; then'
check_live "helper falls back to the opencode home on an unreadable cwd" \
    "$HELPER" \
    -qF 'cd "$HOME" 2>/dev/null || true'
if live_src "$HELPER" | grep -q 'not accessible to the opencode' &&
    live_src "$HELPER" | grep -qF ' user - continuing in ' &&
    live_src "$HELPER" | grep -qF '>&2'; then
    # (#1075 pr 2 consumer update: the row is dq-splice wrapped now — the
    # pin greps the WRAP, two fragments, per the shfmt continuation rule.)
    pass "helper notes the fallback on stderr and never aborts the run"
else
    fail "helper notes the fallback on stderr and never aborts the run"
fi

WF=$(mktemp -d)
mkdir -p "$WF/stub"
printf '#!/bin/sh\necho 4242\n' >"$WF/stub/id"
printf '#!/bin/sh\necho "FAKE_DDEV_ARGS:$*"\necho "FAKE_DDEV_CWD:$(pwd)"\n' >"$WF/stub/ddev"
# The stub bin carries a getent answering the agent user (round a A1):
# the REQUIRED home refusal sits before the cwd-fallback flow — a bare
# host (no opencode user, CI runner) made the helper exit 1 there and
# red the four fallback pins. Hermetic: never consults the host db.
printf '#!/bin/sh\n[ "$1" = passwd ] && [ "$2" = opencode ] && printf "opencode:x:4242:4242::/home/opencode:/bin/sh\\n"\n' >"$WF/stub/getent"
chmod +x "$WF/stub/id" "$WF/stub/ddev" "$WF/stub/getent"
mkdir "$WF/locked"

# hostile-cwd arm (issue #1278, the #1205 posture / #1120 shape; the
# test-install-core.sh idiom): the run happens FROM a hostile scratch
# cwd whose bin/ carries a plain 755 getent writing a marker, PATH
# "bin:$WF/stub:$PATH" — bin FIRST, so command -v answers the RELATIVE
# bin/getent and the pre-fix helper would have executed it by name; the
# stub dir second keeps the ddev resolution absolute (its own #1205
# gate), the real PATH tail keeps every other tool reachable. The gate
# must refuse fail-closed AND the planted binary must never EXECUTE
# (marker-file proof).
mkdir -p "$WF/hostile-cwd/bin"
printf '#!/bin/sh\n: >"%s"\n' "$WF/dao-planted-marker" >"$WF/hostile-cwd/bin/getent"
chmod 755 "$WF/hostile-cwd/bin/getent"
_dao_hcw_rc=0
_dao_hcw_out="$(cd "$WF/hostile-cwd" && sh -c '
    PATH="bin:$1:$PATH"
    export PATH
    OPENCODE_USER=opencode
    export OPENCODE_USER
    sh "$2" poweroff
' _ "$WF/stub" "$HELPER" 2>&1)" || _dao_hcw_rc=$?
if [ "$_dao_hcw_rc" -eq 1 ] &&
    printf '%s' "$_dao_hcw_out" | grep -qF 'getent is required but not installed' &&
    [ ! -e "$WF/dao-planted-marker" ]; then
    pass "hostile-cwd planted getent: fail-closed refusal, planted binary never executed (#1278)"
else
    fail "hostile-cwd planted getent arm drifted (rc=$_dao_hcw_rc marker=$([ -e "$WF/dao-planted-marker" ] && echo present || echo absent)) (#1278)"
fi
check_live "helper getent health gate: only an absolute hit feeds the probe (#1278)" \
    "$HELPER" -Fq '/*) [ -x "$_dao_gbin" ] && _dao_gok=1 ;;'

WF_OUT=$(cd "$WF" && PATH="$WF/stub:$PATH" sh "$HELPER" poweroff 2>&1) || true
check "fallback: readable cwd keeps the directory (ddev runs right there)" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'FAKE_DDEV_CWD:$WF'" _ "$WF_OUT"
check "fallback: readable cwd stays silent (no note)" \
    sh -c "if printf '%s\n' \"\$1\" | grep -q 'not accessible'; then exit 1; fi" _ "$WF_OUT"
check "fallback: arguments pass through to ddev untouched" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'FAKE_DDEV_ARGS:poweroff'" _ "$WF_OUT"

set +e
WF_OUT2=$(cd "$WF/locked" && chmod 007 "$WF/locked" && PATH="$WF/stub:$PATH" sh "$HELPER" stop myproject 2>&1)
WF_RC=$?
set -e
chmod 700 "$WF/locked"
check "fallback: unreadable cwd prints the explanatory note (issue #51)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'not accessible to the opencode user'" _ "$WF_OUT2"
# The rc assertion rides INSIDE the check command (issue #480 F48): a
# trailing `check ... && [ "$WF_RC" = 0 ]` aborts the whole suite via
# set -e when the helper regresses — loud, but every later pin is lost
# from that run's tally. Inside, a regression is one counted FAIL.
check "fallback: unreadable cwd still execs ddev (exit code passes through)" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'FAKE_DDEV_ARGS:stop myproject' && [ \"\$2\" = 0 ]" _ "$WF_OUT2" "$WF_RC"
# --- #1075 pr 2: the fallback note renders the getent home twin ----------------
# $HOME is the getent-derived OC_HOME. A4 charset strip (path-shaped,
# pr-01066 a A4): a planted C1 byte in the resolved home must not
# re-materialize in the note. Drive: the locked cwd (the real #51 route) +
# a getent stub answering an ESC-bearing home. The capture carries the note
# row and the ddev stub's output only — the absence leg is sound unscoped.
mkdir -p "$WF/locked2"
cat >"$WF/stub/getent" <<'EOF'
#!/bin/sh
[ "$1" = passwd ] || exit 2
printf 'opencode:x:4242:4242::%s:/bin/sh\n' "/tmp/nonexistent-daohome/ho$(printf '\033')me"
EOF
chmod +x "$WF/stub/getent"
set +e
WF_OUT3=$(cd "$WF/locked2" && chmod 007 "$WF/locked2" && PATH="$WF/stub:$PATH" sh "$HELPER" stop myproject 2>&1)
set -e
chmod 700 "$WF/locked2"
if printf '%s\n' "$WF_OUT3" | grep -qF 'not accessible to the opencode' &&
    printf '%s\n' "$WF_OUT3" | grep -qF 'continuing in /tmp/nonexistent-daohome/ho?me' &&
    ! printf '%s' "$WF_OUT3" | grep -q "$(printf '\033')"; then
    pass "fallback note: ESC-bearing getent home renders the scrubbed twin (#1075 pr 2)"
else
    fail "fallback note ESC scrub broken (out=$(printf '%s' "$WF_OUT3" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "ddev-as-opencode arms the home display twin (construct pin, #1075 pr 2)" \
    "$HELPER" -Fq '_dao_home_show="$(printf'
rm -rf "$WF"

# --- 2b. --opk-ensure-shared heal (issue #94) -----------------------------------
# ddev hardcodes explicit 0755/0644 modes which neither the umask nor the
# inherited default ACL can widen — the developer (sharing group) cannot
# write into ddev-created .ddev trees and `git pull` fails. The heal
# re-asserts g+w (owner-only chmod, runs as opencode via the sudoers gate)
# with the heavy generated subtrees pruned. The uid guard is satisfied the
# same way as above: a stubbed id(1) on PATH.
SH_STUB=$(mktemp -d)
printf '#!/bin/sh\necho 4242\n' >"$SH_STUB/id"
chmod 755 "$SH_STUB/id"

SH=$(mktemp -d)
mkdir -p "$SH/.ddev/commands/web" "$SH/.ddev/db_snapshots" "$SH/.ddev/import-db"
printf '#!/bin/sh\n' >"$SH/.ddev/config.yaml"
printf '#!/bin/sh\n' >"$SH/.ddev/commands/web/hostcmd"
printf 'SNAP\n' >"$SH/.ddev/db_snapshots/db.sql.gz"
printf 'DUMP\n' >"$SH/.ddev/import-db/dump.sql.gz"
chmod 755 "$SH/.ddev" "$SH/.ddev/commands" "$SH/.ddev/commands/web" "$SH/.ddev/db_snapshots" "$SH/.ddev/import-db"
chmod 644 "$SH/.ddev/config.yaml" "$SH/.ddev/commands/web/hostcmd" "$SH/.ddev/db_snapshots/db.sql.gz" "$SH/.ddev/import-db/dump.sql.gz"

HEAL_RC=0
HEAL_OUT=$(PATH="$SH_STUB:$PATH" sh "$HELPER" --opk-ensure-shared "$SH/.ddev" 2>&1) || HEAL_RC=$?

# (#1129) the silence conjunct rode as a bare top-level && leg after
# check() — counted nowhere (check ends rc 0 on both verdict paths);
# under this suite's set -e its failure aborted the whole suite instead
# of landing as one counted FAIL row. One counted row per leg since.
check "heal: exits 0" [ "$HEAL_RC" = 0 ]
check "heal: stays silent" [ -z "$HEAL_OUT" ]
check "heal: directories get group-write (git can deliver files there)" \
    [ "$(stat -c %a "$SH/.ddev/commands/web")" = "775" ]
check "heal: files get group-write (git can rewrite them)" \
    [ "$(stat -c %a "$SH/.ddev/config.yaml")" = "664" ]
check "heal: db_snapshots stays pruned (ddev chmods it 0777 itself)" \
    [ "$(stat -c %a "$SH/.ddev/db_snapshots")" = "755" ]
check "heal: import-db stays pruned (transient, gitignored)" \
    [ "$(stat -c %a "$SH/.ddev/import-db")" = "755" ]

_hmt_rc=0
PATH="$SH_STUB:$PATH" sh "$HELPER" --opk-ensure-shared "$SH/does-not-exist" >/dev/null 2>&1 ||
    _hmt_rc=$?
check "heal: missing target is a clean no-op (exit 0)" [ "$_hmt_rc" = 0 ]

# --- 2b'. the dead-walk note (best-effort is not silent) -------------------------
# A walk that dies (an unreadable subtree, an operand vanished after the
# -d gate) used to exit 0 having repaired NOTHING: find's stderr died in
# the 2>/dev/null and the pipeline rc in the || true — the repair-arm
# false-clean shape. The helper now captures the walk's stderr in a side
# file and prints a named warn before the clean exit. The drive is an
# ENV-KEYED find stub (the conventions.md stub idiom: the real binary's
# absolute path baked at write time, unquoted delimiter, every $ escaped)
# — the helper invokes find exactly once per run, so the operand key the
# git-protection twin needs is unnecessary here; deterministic and
# root-hermetic either way (a chmod 000 fixture would skip silently for
# a root suite user). Fixture cost (~45 lines) deliberately exceeds the
# LOW-severity pin budget: the #1102 triage record names the drive class
# for this exact fix shape ("dead-walk drive with healthy control";
# conventions.md "Pin-cost budget", the explicit-prescription arm).
_find_real="$(command -v find)"
cat >"$SH_STUB/find" <<EOF
#!/bin/sh
if [ "\${ES_FIND_DEAD:-}" = "walk" ] || [ "\${ES_FIND_DEAD:-}" = "gone" ]; then
    if [ "\${ES_FIND_DEAD:-}" = "walk" ]; then
        echo "find: '\$1': Permission denied (stub)" >&2
    else
        echo "find: '\$1': No such file or directory (stub)" >&2
    fi
    exit 1
fi
exec $_find_real "\$@"
EOF
chmod 755 "$SH_STUB/find"

_es_reset_fixture() {
    chmod -R 755 "$SH/.ddev" 2>/dev/null || :
    chmod 644 "$SH/.ddev/config.yaml" "$SH/.ddev/commands/web/hostcmd"
    chmod 755 "$SH/.ddev" "$SH/.ddev/commands" "$SH/.ddev/commands/web"
}

# Stub-neutral control: the delegating stub on PATH must not perturb the
# healthy arm — clean exit, still silent, tree healed.
_es_reset_fixture
_es_rc=0
_es_out="$(PATH="$SH_STUB:$PATH" sh "$HELPER" --opk-ensure-shared "$SH/.ddev" 2>&1)" ||
    _es_rc=$?
check "heal: healthy arm with the delegating stub: exit 0" [ "$_es_rc" = 0 ]
check "heal: healthy arm with the delegating stub: silent" [ -z "$_es_out" ]
check "heal: healthy arm with the delegating stub: tree healed" \
    [ "$(stat -c %a "$SH/.ddev/config.yaml")" = "664" ]

# Dead-walk arm (the stub models the unreadable-subtree death): the note
# fires with the operand rendered, the heal STILL exits 0 (the
# never-fails contract), and nothing was repaired (the stub short-circuits
# before any chmod — the fixture stays unhealed).
_es_reset_fixture
_es_rc=0
_es_out="$(PATH="$SH_STUB:$PATH" ES_FIND_DEAD=walk sh "$HELPER" \
    --opk-ensure-shared "$SH/.ddev" 2>&1)" || _es_rc=$?
_es_note=0
_es_unrep=0
_es_operand=0
printf '%s' "$_es_out" | grep -qF 'ensure-shared: walk over' && _es_note=1
printf '%s' "$_es_out" | grep -qF 'may be unrepaired' && _es_unrep=1
printf '%s' "$_es_out" | grep -qF "$SH/.ddev" && _es_operand=1
check "heal: dead walk still exits 0 (never-fails contract)" [ "$_es_rc" = 0 ]
check "heal: dead walk notes the walk death" [ "$_es_note" = 1 ]
check "heal: dead-walk note carries the unrepaired consequence" [ "$_es_unrep" = 1 ]
check "heal: dead-walk note renders the operand" [ "$_es_operand" = 1 ]
check "heal: dead walk repaired nothing (stub short-circuits before chmod)" \
    [ "$(stat -c %a "$SH/.ddev/config.yaml")" = "644" ]

# Vanished-operand arm (the post-[ -d ] window): find reports ENOENT —
# the same note leg fires, exit stays 0.
_es_reset_fixture
_es_rc=0
_es_out="$(PATH="$SH_STUB:$PATH" ES_FIND_DEAD=gone sh "$HELPER" \
    --opk-ensure-shared "$SH/.ddev" 2>&1)" || _es_rc=$?
_es_gone=0
printf '%s' "$_es_out" | grep -qF 'No such file or directory' && _es_gone=1
check "heal: vanished operand still exits 0" [ "$_es_rc" = 0 ]
check "heal: vanished operand notes the walk death" [ "$_es_gone" = 1 ]

# mktemp-failure arm: the named-cause note fires and the heal still runs
# bare (stderr to /dev/null, the pre-note behavior — repair strength is
# never traded for observability). The TMPDIR target must NOT exist —
# an existing writable dir would let mktemp succeed and the arm would
# silently become the healthy walk.
_es_reset_fixture
_es_rc=0
_es_out="$(PATH="$SH_STUB:$PATH" TMPDIR="$SH/no-such-tmp-dir" sh "$HELPER" \
    --opk-ensure-shared "$SH/.ddev" 2>&1)" || _es_rc=$?
_es_named=0
printf '%s' "$_es_out" | grep -qF 'healed without walk check' && _es_named=1
check "heal: mktemp failure names the cause (note)" [ "$_es_named" = 1 ]
check "heal: mktemp failure exits 0" [ "$_es_rc" = 0 ]
check "heal: mktemp failure still heals (bare walk)" \
    [ "$(stat -c %a "$SH/.ddev/config.yaml")" = "664" ]

# Construct pins: the side-file capture and the note rows must exist in
# the shipped handler (rider-lint canonical shape).
check_live "heal: walk stderr lands in the side file" \
    "$HELPER" -qF '2>"$_opk_es_err" |'
check_live "heal: dead-walk note renders the scrubbed operand twin" \
    "$HELPER" -qF '"$_opk_dir_show" '
check_live "heal: mktemp arm names its cause" \
    "$HELPER" -qF 'healed without walk check'
check_live "heal: the side file carries the INT/TERM trap pair" \
    "$HELPER" -qF "trap '_opk_es_cleanup; exit 1' INT TERM"

# Docs pin: the integration concept page discloses the heal's walk-death
# note (raw docs-pin shape, fragment verified single-line before the gate).
DOCS_DDEV_INT="$SCRIPT_DIR/../../docs/concepts/ddev-integration.md"
check "docs: ddev-integration.md discloses the heal's walk-death note" \
    grep -qF -- 'a warn naming the path instead of exiting silently' "$DOCS_DDEV_INT"

rm -rf "$SH" "$SH_STUB"

# The heal must sit BEFORE the ddev resolution/exec: it never needs ddev,
# and the resolve block must not run for it. (#285: the walk runs over a
# comment-stripped copy -- substitute, not delete, so the NR bookkeeping
# stays true; a commented-out handler can no longer satisfy the anchor.)
if live_src "$HELPER" | awk '/--opk-ensure-shared/{h=NR} /DDEV=""/{d=NR} END{exit !(h>0 && d>0 && h<d)}'; then
    pass "heal: handled before the ddev binary resolution"
else
    fail "heal: handled before the ddev binary resolution"
fi

rm -rf "$SH" "$SH_STUB"

# --- 2c. --opk-devowned-flag (issue #149, finding 1) ---------------------------
# Dev-owned mode must flag a project the moment `ddev config` creates it
# (the dev's ddev() hook routes through this helper mode). The uid guard
# is satisfied with the same stubbed id(1) as the heal tests; the mode is
# hermetic via DDEV_DEV_OWNED / the exported OPK_INSTALL_CONF override
# (the helper must respect it — checked below).
DF_STUB=$(mktemp -d)
printf '#!/bin/sh\necho 4242\n' >"$DF_STUB/id"
chmod 755 "$DF_STUB/id"

DF=$(mktemp -d)
mkdir -p "$DF/on/.ddev" "$DF/off/.ddev" "$DF/none"
printf 'name: flagon\ntype: typo3\ndocroot: public\n' >"$DF/on/.ddev/config.yaml"
printf 'name: flagoff\ntype: typo3\ndocroot: public\n' >"$DF/off/.ddev/config.yaml"

DF_ON_RC=0
DF_ON_OUT=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DF/on" 2>&1) ||
    DF_ON_RC=$?
check "devowned-flag: exits 0 (mode on)" [ "$DF_ON_RC" = 0 ]
check "devowned-flag: writes disable_settings_management: true" \
    sh -c "grep -qx 'disable_settings_management: true' \"\$1/.ddev/config.yaml\"" _ "$DF/on"
check "devowned-flag: flag sits below the head (issue #28 shape, after type:)" \
    [ "$(grep -n '^disable_settings_management: true' "$DF/on/.ddev/config.yaml" | cut -d: -f1)" = 6 ]
check "devowned-flag: prints the commit-it note (dev-visible hint)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'commit it'" _ "$DF_ON_OUT"
DF_ON2_OUT=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DF/on" 2>&1) || true
# (#1129) the silence conjunct rode as a bare top-level && leg after
# check() — one counted row per leg since.
check "devowned-flag: idempotent — one flag" \
    [ "$(grep -c '^disable_settings_management:' "$DF/on/.ddev/config.yaml")" = 1 ]
check "devowned-flag: idempotent — second run silent" [ -z "$DF_ON2_OUT" ]

DF_OFF_RC=0
DF_OFF_OUT=$(env -u DDEV_DEV_OWNED PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DF/off" 2>&1) ||
    DF_OFF_RC=$?
# (#1129) the silence and absence conjuncts rode as bare top-level &&
# legs after check() — the absence leg as check_absent (grep rc >= 2
# fails loud). One counted row per leg since.
check "devowned-flag: mode off exits 0" [ "$DF_OFF_RC" = 0 ]
check "devowned-flag: mode off stays silent" [ -z "$DF_OFF_OUT" ]
check_absent "devowned-flag: mode off writes no flag" \
    "$DF/off/.ddev/config.yaml" -q '^disable_settings_management:'

DF_NONE_RC=0
DF_NONE_OUT=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DF/none" 2>&1) ||
    DF_NONE_RC=$?
# (#1129) the silence conjunct rode as a bare top-level && leg after
# check() — one counted row per leg since.
check "devowned-flag: project without .ddev/config.yaml exits 0" \
    [ "$DF_NONE_RC" = 0 ]
check "devowned-flag: project without .ddev/config.yaml stays silent" \
    [ -z "$DF_NONE_OUT" ]

DF_EMPTY_RC=0
mkdir -p "$DF/empty/.ddev"
: >"$DF/empty/.ddev/config.yaml"
DF_EMPTY_OUT=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DF/empty" 2>&1) ||
    DF_EMPTY_RC=$?
# D8 (#994): a zero-byte config.yaml has no records — the old awk
# emitted zero output, moved it over the config and still printed the
# success row (false success + a repeat no-op write per scan). The
# zero-record arm now opens the file with the block.
check "devowned-flag: a zero-byte config.yaml still gets the flag (#994 D8)" \
    [ "$(grep -c '^disable_settings_management: true' "$DF/empty/.ddev/config.yaml")" = 1 ]
check "devowned-flag: the empty-config block opens the file (flag at line 3, #994 D8)" \
    [ "$(sed -n '3p' "$DF/empty/.ddev/config.yaml")" = "disable_settings_management: true" ]
check "devowned-flag: the empty-config write exits 0 (#994 D8)" \
    [ "$DF_EMPTY_RC" = 0 ]
check "devowned-flag: the empty-config success row prints — earned, the reader confirms (#994 D8)" \
    sh -c "printf '%s' \"\$1\" | grep -qF 'commit it'" _ "$DF_EMPTY_OUT"

# D8 wiring (#994): the success row rides the post-write presence
# assertion — the reader guard must precede the row inside the writer.
# The behavioral pins above stay green once the zero-record arm exists,
# so deleting the guard (back to the unconditional row) reds only this
# wiring pin.
_df_row_n="$(sed -n '/^ddev_devowned_flag() {/,/^}$/p' "$HANDOVER" | grep -n 'dev-owned flag written' | cut -d: -f1)"
_df_grd_n="$(sed -n '/^ddev_devowned_flag() {/,/^}$/p' "$HANDOVER" | grep -n 'if ddev_devowned_flagged' | cut -d: -f1)"
if [ -n "$_df_row_n" ] && [ -n "$_df_grd_n" ] && [ "$_df_grd_n" -lt "$_df_row_n" ]; then
    pass "devowned-flag: the success row rides the ddev_devowned_flagged presence guard (#994 D8)"
else
    fail "devowned-flag: success row not guarded by the reader re-read (row=$_df_row_n guard=$_df_grd_n) (#994 D8)"
fi

check_live "devowned-flag: helper sources the sibling ddev-handover.sh lib" "$HELPER" -q 'sh/ddev-handover.sh'
if live_src "$HELPER" | awk '/--opk-devowned-flag/{h=NR} /DDEV=""/{d=NR} END{exit !(h>0 && d>0 && h<d)}'; then
    pass "devowned-flag: handled before the ddev binary resolution"
else
    fail "devowned-flag: handled before the ddev binary resolution"
fi
check_live "devowned-flag: helper respects the OPK_INSTALL_CONF override" \
    "$HELPER" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'

# --- 2c-b. the conf stamp arm strips quotes (#790 a A1) ------------------------
# ddev_devowned_enabled's install.conf arm used to read the stamp by
# anchored grep — a hand-quoted DDEV_DEV_OWNED="true" failed the $
# anchor and the mode read OFF while the status reader (sed, stripped
# since #786) displayed ON: two readers of one conf line disagreeing.
# The arm now extracts through the DOCTOR_USER strip; this pin drives
# the lib function over a quoted stamp (the lib is sourced in a
# subshell — any top-level effect stays contained).
printf 'DDEV_DEV_OWNED="true"\n' >"$DF/devowned-quoted.conf"
_QD_RC=0
DDEV_DEV_OWNED="" OPK_INSTALL_CONF="$DF/devowned-quoted.conf" \
    sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 ||
    _QD_RC=$?
check "devowned stamp: a quoted DDEV_DEV_OWNED reads back ON (#790 a A1)" \
    [ "$_QD_RC" = 0 ]
printf 'DDEV_DEV_OWNED=false\n' >"$DF/devowned-off.conf"
_QF_RC=0
DDEV_DEV_OWNED="" OPK_INSTALL_CONF="$DF/devowned-off.conf" \
    sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 ||
    _QF_RC=$?
check "devowned stamp: an unquoted false stamp still reads OFF" [ "$_QF_RC" = 1 ]

# --- 2c-c. stamp/env casing normalization (#823 D2) -----------------------------
# The enabled reader's literal set accepted true/TRUE but read a
# hand-edited True/YES/On OFF silently, while the sibling flag parser
# (ddev_devowned_flagged) accepts mixed case — two readers of one
# boolean disagreeing. Both arms normalize with tr now and admit on;
# unrecognized spellings stay OFF silently (the hook and scan callers
# invoke the reader per ddev config and per start/restart hint probe —
# a per-call warn would spam). The status row over the same stamp key
# sits behind a hardcoded /etc path, so its agreement is source-pinned
# in test-status.sh.
_TRC=0
DDEV_DEV_OWNED=True sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned env: True casing reads ON (#823 D2)" [ "$_TRC" = 0 ]
_TRC=0
DDEV_DEV_OWNED=On sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned env: On spelling reads ON (#823 D2)" [ "$_TRC" = 0 ]
_TRC=0
DDEV_DEV_OWNED=YES sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned env: YES casing reads ON (#823 D2)" [ "$_TRC" = 0 ]
_TRC=0
DDEV_DEV_OWNED=false sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned env: false stays OFF (control)" [ "$_TRC" = 1 ]
printf 'DDEV_DEV_OWNED=True\n' >"$DF/devowned-True.conf"
_TRC=0
DDEV_DEV_OWNED="" OPK_INSTALL_CONF="$DF/devowned-True.conf" \
    sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned stamp: True casing reads ON (#823 D2)" [ "$_TRC" = 0 ]
printf 'DDEV_DEV_OWNED=On\n' >"$DF/devowned-On.conf"
_TRC=0
DDEV_DEV_OWNED="" OPK_INSTALL_CONF="$DF/devowned-On.conf" \
    sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned stamp: On spelling reads ON (#823 D2)" [ "$_TRC" = 0 ]
printf 'DDEV_DEV_OWNED=off\n' >"$DF/devowned-off.conf"
_TRC=0
DDEV_DEV_OWNED="" OPK_INSTALL_CONF="$DF/devowned-off.conf" \
    sh -c '. "$1"; ddev_devowned_enabled' _ "$HANDOVER" >/dev/null 2>&1 || _TRC=$?
check "devowned stamp: off stays OFF (#823 D2)" [ "$_TRC" = 1 ]

# 0.0.46b W1: the delivery pins. The hook's sudo call runs this mode as
# `... 2>/dev/null || true`, so everything on stderr is discarded on
# exactly the path this mode exists for — which swallowed all four
# ddev_devowned_flag warnings (the two 0.0.46a F1 write failures and
# the two pre-existing symlink gates). The mode therefore routes its
# diagnostics to STDOUT (exec 2>&1 in the helper branch). These pins
# run the REAL helper with stderr suppressed — the hook's exact
# redirect shape — and assert each reachable warning still arrives; the
# mid-write symlink race (0.0.39h F13) shares the same stream merge and
# is not hermetically constructible (the static exec pin plus these
# cover the class).
DFW=$(mktemp -d)
mkdir -p "$DFW/cat/.ddev" "$DFW/tmp/.ddev" "$DFW/lnk/.ddev" "$DFW/bin"
printf 'name: fwc\ntype: typo3\n' >"$DFW/cat/.ddev/config.yaml"
printf 'name: fwt\ntype: typo3\n' >"$DFW/tmp/.ddev/config.yaml"
printf 'target\n' >"$DFW/lnk/real-config.yaml"
ln -s "$DFW/lnk/real-config.yaml" "$DFW/lnk/.ddev/config.yaml"
chmod 555 "$DFW/tmp/.ddev"
# The third arm was the cat-truncate failure (a chmod 444 config.yaml);
# #568 a D6's atomic swap retired that cause — a read-only file in a
# writable .ddev is replaced now. The write failure the hook can still
# hit is the swap itself; a failing mv stub drives it. What this pin
# measures is unchanged: the warning's STDOUT delivery.
printf '#!/bin/sh\nexit 1\n' >"$DFW/bin/mv"
chmod 755 "$DFW/bin/mv"
DFW_CAT=$(DDEV_DEV_OWNED=true PATH="$DFW/bin:$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DFW/cat" 2>/dev/null)
check "W1 delivery: write-failure warning arrives on stdout despite the hook's stderr suppression (0.0.46b W1, #568 a D6)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'dev-owned flag write to .* failed'" _ "$DFW_CAT"
DFW_TMP=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DFW/tmp" 2>/dev/null)
check "W1 delivery: mktemp warning arrives on stdout (class sweep, 0.0.46b W1)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'not writable (mktemp failed)'" _ "$DFW_TMP"
DFW_LNK=$(DDEV_DEV_OWNED=true PATH="$DF_STUB:$PATH" sh "$HELPER" --opk-devowned-flag "$DFW/lnk" 2>/dev/null)
check "W1 delivery: symlink-gate warning arrives on stdout (pre-existing 0.0.39g S2 class, 0.0.46b W1)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'config.yaml is a symlink'" _ "$DFW_LNK"
if live_src "$HELPER" |
    awk 'b&&/^[[:space:]]*exec 2>&1$/{e=NR} /--opk-devowned-flag/{if(!b)b=NR} b&&/^fi$/{f=NR} END{exit !(e>0 && e>b && e<f)}'; then
    pass "W1 delivery: the flag mode carries the stdout merge (exec 2>&1 inside the branch, 0.0.46b W1)"
else
    fail "W1 delivery: the flag mode carries the stdout merge (exec 2>&1 inside the branch, 0.0.46b W1)"
fi
chmod 755 "$DFW/tmp/.ddev"
rm -rf "$DFW"

rm -rf "$DF" "$DF_STUB"

# --- 3. function file: sourcing + both branches -------------------------------
# Fixture: a fake ddev on PATH so the already-opencode branch runs something
# observable instead of the (absent) real ddev.
mkdir -p "$TMPDIR/bin"
cat >"$TMPDIR/bin/ddev" <<'FAKE'
#!/bin/sh
echo "REAL_DDEV_RAN:$*"
FAKE
chmod +x "$TMPDIR/bin/ddev"

if (. "$FUNC" && type ddev 2>&1 | grep -q function); then
    pass "function file sources cleanly (defines a ddev shell function)"
else
    fail "function file sources cleanly (defines a ddev shell function)"
fi
# Already the opencode user? The function must exec the REAL ddev (fake id +
# a fake ddev on PATH proves no recursion and no sudo).
RESULT=$(
    PATH="$TMPDIR/bin:$PATH"
    id() { echo 4242; }
    . "$FUNC"
    ddev start web
) || true
assert_eq "already-opencode branch runs the real ddev (no sudo, no recursion)" \
    "REAL_DDEV_RAN:start web" "$RESULT"

# --- 2b. _opk_json_get stderr contract (#244 c S3) -----------------------------
# Expected misses are silent and empty (except: pass — the empty-on-miss
# stdout contract is untouched); a broken interpreter's own diagnostic
# passes through instead of being discarded. The three empty-expectation
# pins below source $FUNC without the BU/JG gate — classified
# deliberately (#1132 c G2): this block's first capture dots the file
# directly, so a harness death aborts the set -e suite before the later
# pins run at all, and the sh -c pins' companion stderr checks red on
# the same death — no suite-green-on-death path; a gate here would
# guard only a mid-run file vanishing, not a realistic harness shape.
GJ_OUT=$(. "$FUNC" && _opk_json_get '{"raw":{"primary_url":"https://x.y"}}' primary_url 2>"$TMPDIR/gj.err")
assert_eq "_opk_json_get returns the string at .raw.<key>" "https://x.y" "$GJ_OUT"
if [ ! -s "$TMPDIR/gj.err" ]; then
    pass "_opk_json_get is silent on the happy path"
else
    fail "_opk_json_get must be silent on the happy path (err=$(cat "$TMPDIR/gj.err"))"
fi
GJ_OUT=$(. "$FUNC" && _opk_json_get '{"broken' primary_url 2>>"$TMPDIR/gj.err")
assert_eq "_opk_json_get: unparseable input yields empty (miss contract)" "" "$GJ_OUT"
if [ ! -s "$TMPDIR/gj.err" ]; then
    pass "_opk_json_get: expected miss stays silent (#244 c S3)"
else
    fail "_opk_json_get: expected miss must stay silent (err=$(cat "$TMPDIR/gj.err"))"
fi
# passes through instead of being discarded. Diagnostic literal in a
# variable: consuming grep lines quoting it inline used to chain into
# the sandbox scanner's raw-line rm-suffix pattern (the word-final rm
# in 'platform', #244 c S1); clean since the #913 left word boundary,
# the variable form stays.
GJDIAG='platform independent libraries'
mkdir -p "$TMPDIR/noisypy"
printf '#!/bin/sh\necho "%s" >&2\nexit 9\n' "$GJDIAG" >"$TMPDIR/noisypy/python3"
chmod +x "$TMPDIR/noisypy/python3"
GJ_OUT=$(PATH="$TMPDIR/noisypy:$PATH" sh -c ". '$FUNC' && _opk_json_get '{}' primary_url" 2>"$TMPDIR/gj-noisy.err") || true
assert_eq "_opk_json_get: broken interpreter still yields empty (contract holds)" "" "$GJ_OUT"
if grep -qF "$GJDIAG" "$TMPDIR/gj-noisy.err"; then
    pass "_opk_json_get surfaces a broken interpreter's diagnostic (#244 c S3)"
else
    fail "_opk_json_get must pass interpreter stderr through (#244 c S3)"
fi
# (#244 d Q1) absent python3: guarded to the miss contract — empty
# output, no shell not-found noise (absence is legitimate mid-lifecycle,
# not a diagnostic event). Source first, then restrict PATH.
GJABS="$TMPDIR/gj-abs"
mkdir -p "$GJABS"
GJ_OUT=$(sh -c ". '$FUNC'; PATH='$GJABS'; _opk_json_get '{\"raw\":{\"primary_url\":\"https://x.y\"}}' primary_url" 2>"$TMPDIR/gj-abs.err") || true
assert_eq "_opk_json_get: absent python3 yields empty (miss contract)" "" "$GJ_OUT"
if [ ! -s "$TMPDIR/gj-abs.err" ]; then
    pass "_opk_json_get: absent python3 stays silent (#244 d Q1)"
else
    fail "_opk_json_get: absent python3 must stay silent (err=$(cat "$TMPDIR/gj-abs.err"))"
fi

# --- 2c. hostile-locale IO pins (#510 M4) --------------------------------------
# A 7-bit locale makes the unpinned embedded python die into the silent
# except arm: the whole-document json.load decode on strict-stdin hosts
# (exotic locales), or the print of a selected non-ASCII value where
# stdout is strict. Both degraded to empty output and the callers
# silently fell back. Buffer read + guarded stdout reconfigure (#485
# F22/F23 shapes); the silent-empty MISS contract is untouched.
# CANARY note (honesty): _opk_json_get runs python3 -I (#249), whose -E
# strips PYTHONIOENCODING, and under LC_ALL=C BOTH stdio streams use
# surrogateescape — the unpinned shape byte-round-trips non-ASCII
# values losslessly there, so these pins discriminate only on
# strict-stdio hosts; the control arm proves the env's stdout
# strictness. The unread-field and silence pins assert the fixed code's
# contract under the hostile env.
P510="$(hostile_stdio_python)"
if hostile_stdio_control "$P510"; then
    pass "control arm: strict 7-bit stdout kills the -I non-ASCII write (#510)"
else
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
fi
GJ_OUT=$(LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
    PATH="$P510:$PATH" sh -c ". '$FUNC' && _opk_json_get '{\"raw\":{\"primary_url\":\"https://x.y\",\"notes\":\"Prüfung\"}}' primary_url" 2>"$TMPDIR/gj-lc.err") || true
assert_eq "_opk_json_get: unread non-ASCII field does not kill the decode (#510 M4)" \
    "https://x.y" "$GJ_OUT"
GJ_OUT=$(LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
    PATH="$P510:$PATH" sh -c ". '$FUNC' && _opk_json_get '{\"raw\":{\"approot\":\"/var/Prüfung/web\"}}' approot" 2>>"$TMPDIR/gj-lc.err") || true
assert_eq "_opk_json_get: non-ASCII value round-trips under the 7-bit locale (#510 M4)" \
    "/var/Prüfung/web" "$GJ_OUT"
if [ ! -s "$TMPDIR/gj-lc.err" ]; then
    pass "_opk_json_get stays silent under the hostile locale (#510 M4)"
else
    fail "_opk_json_get must stay silent under LC_ALL=C (err=$(cat "$TMPDIR/gj-lc.err")) (#510 M4)"
fi

check_live "function execs the kit's sudoers helper for the developer" \
    "$FUNC" \
    -q 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode'
check_live "function uses 'command ddev' in the opencode branch" "$FUNC" -q 'command ddev'

# --- 3a. browser commands (issue #20) ------------------------------------------
# `ddev launch` & co read their URL from `ddev describe -j` AS OPENCODE
# via the sudoers helper (upstream guidance, ddev/ddev#8771 — describe
# carries the URLs even for a stopped project) and only the browser open
# runs as the developer — as the developer ddev cannot see the rootless
# daemon and would run its internal `ddev start` on every launch. The
# describe→URL mapping is pure shell (tested functionally below); the
# sudo arms are static checks (the arm calls the absolute /usr/bin/sudo
# — not interceptable in unit tests; the e2e suite covers the full
# chain).
check_live "browser arm describes the project as opencode via the helper (issue #20)" \
    "$FUNC" \
    -qF 'ddev-as-opencode describe -j'
# #1195 rows 10-12: the browser arm's three sequence claims as one
# NR-compare order pin (the #1023 shape, launch-script parity): the
# bootstrap hint < the internal start < the hosts-file hint, and the
# internal start before the browser open. The hint needles are the
# indent-included call sites — the bare names match 5 lib lines each
# (defs/comments/export rows). Missing anchor reds loud.
_ba_lines="$(live_src "$FUNC" | grep -nF \
    -e '        _opk_bootstrap_hint 2>/dev/null || true' \
    -e 'ddev-as-opencode start' \
    -e '        _opk_hosts_hint 2>/dev/null || true' \
    -e '_opk_browser_open "$_opk_url"' || true)"
_ba_bsh="$(printf '%s\n' "${_ba_lines:-}" | grep -F '_opk_bootstrap_hint' | cut -d: -f1)"
_ba_start="$(printf '%s\n' "${_ba_lines:-}" | grep -F 'ddev-as-opencode start' | cut -d: -f1)"
_ba_hnt="$(printf '%s\n' "${_ba_lines:-}" | grep -F '_opk_hosts_hint' | cut -d: -f1)"
_ba_open="$(printf '%s\n' "${_ba_lines:-}" | grep -F '_opk_browser_open' | cut -d: -f1)"
if [ -n "${_ba_bsh:-}" ] && [ -n "${_ba_start:-}" ] && [ -n "${_ba_hnt:-}" ] && [ -n "${_ba_open:-}" ] &&
    [ "${_ba_bsh:-0}" -lt "${_ba_start:-0}" ] &&
    [ "${_ba_start:-0}" -lt "${_ba_hnt:-0}" ] && [ "${_ba_start:-0}" -lt "${_ba_open:-0}" ]; then
    pass "browser arm start sequence: bootstrap hint < start < hosts hint; start < browser open (order pin, #1195)"
else
    fail "browser arm start order (bsh=${_ba_bsh:-} start=${_ba_start:-} hint=${_ba_hnt:-} open=${_ba_open:-}) (#1195)"
fi
if live_src "$FUNC" | grep -q 'explorer.exe' &&
    live_src "$FUNC" | grep -q 'xdg-open'; then
    pass "browser arm opens the URL with the developer's interop (explorer.exe/xdg-open)"
else
    fail "browser arm opens the URL with the developer's interop (explorer.exe/xdg-open)"
fi
# rider-inversion: the pinned literal ("browser open is skipped") is itself
# a full-line comment in ddev-terminal.sh (the strip would delete the
# pinned bytes) -- this pin stays RAW (conventions.md, recorded inversion).
check "browser arm plain-runs commands without a describe URL (prompts stay interactive)" \
    grep -qF 'browser open is skipped' "$FUNC" # rider-inversion
check_live "browser arm parses the describe JSON with python3 (kit prerequisite)" "$FUNC" -q 'python3'
check_live "sudoers env_keep keeps the transport vars (command-scoped, #679)" \
    "$SUDOERS" \
    -q 'Defaults!OPK_ENV_CMNDS env_keep += "DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME"'
check_fail "sudoers no longer keep DDEV_DEBUG (describe transport needs none)" \
    sh -c "grep -q 'DDEV_DEBUG' \"\$1\"" _ "$SUDOERS"
check_fail "function file no longer uses the FULLURL debug contract" \
    sh -c "grep -q 'FULLURL' \"\$1\"" _ "$FUNC"

# describe→URL mapping, functional: the fixture mirrors the fields ddev
# emits for a running project (config-derived fields exist even when
# stopped). BU <json> <cmd> [args...] runs _opk_browser_url on the
# fixture — args pass through, so multi-word launch operand shapes
# (`launch -m :8025`) reach the function untruncated. A missing function
# file prints a marker instead of an empty output, so BU's
# empty-expectation pins red on harness death rather than passing
# vacuously (#1132 a M2) — the gate runs in the suite shell, before the
# child: dash's dot aborts the child on a missing file, so an in-child
# `||` marker would never fire. JG carries the same gate for the
# empty-expectation json_get routing pin (#1132 b F1).
DJ='{"raw":{"status":"running","primary_url":"https://fake-project.ddev.site","mailpit_https_url":"https://fake-project.ddev.site:8026","mailpit_url":"http://fake-project.ddev.site:8025","xhgui_status":"enabled","xhgui_https_url":"https://fake-project.ddev.site:8443","xhgui_url":"http://fake-project.ddev.site:8442","services":{"phpmyadmin":{"https_url":"https://fake-project.ddev.site:8036"}}},"level":"info","msg":"fake"}'
DJ_HTTP='{"raw":{"status":"running","primary_url":"http://fake-project.ddev.site:8080","mailpit_https_url":"https://fake-project.ddev.site:8026","mailpit_url":"http://fake-project.ddev.site:8025"},"level":"info","msg":"fake"}'
DJ_NOX='{"raw":{"status":"running","primary_url":"https://fake-project.ddev.site","xhgui_status":"disabled"},"level":"info","msg":"fake"}'
# #934 D8: describes WITHOUT the composed fields — the launch arms must
# degrade to empty output (the plain-run fallback), never print bare
# fragments. DJ_NOBASE lacks every URL field, DJ_NOMAIL keeps the primary
# URL but lacks the mailpit pair (the -m override empties the base).
DJ_NOBASE='{"raw":{"status":"running"},"level":"info","msg":"fake"}'
DJ_NOMAIL='{"raw":{"status":"running","primary_url":"https://fake-project.ddev.site"},"level":"info","msg":"fake"}'
BU() {
    [ -f "$FUNC" ] || {
        echo "bu: sourcing failed"
        exit 90
    }
    sh -c '. "$1" && shift && _opk_browser_url "$@"' _ "$FUNC" "$@"
}
assert_eq "url: bare launch is the primary URL" \
    "https://fake-project.ddev.site" "$(BU "$DJ" launch)"
assert_eq "url: launch <path> appends the path" \
    "https://fake-project.ddev.site/typo3" "$(BU "$DJ" launch /typo3)"
assert_eq "url: launch <rel-path> inserts the slash" \
    "https://fake-project.ddev.site/phpinfo.php" "$(BU "$DJ" launch phpinfo.php)"
assert_eq "url: launch <full-url> passes it through" \
    "https://elsewhere.example/sub" "$(BU "$DJ" launch https://elsewhere.example/sub)"
assert_eq "url: launch :<port> replaces the primary port" \
    "https://fake-project.ddev.site:8031" "$(BU "$DJ" launch :8031)"
assert_eq "url: launch :<port> on a ported primary strips the old port" \
    "http://fake-project.ddev.site:3000" "$(BU "$DJ_HTTP" launch :3000)"
assert_eq "url: launch -m is the Mailpit URL" \
    "https://fake-project.ddev.site:8026" "$(BU "$DJ" launch -m)"
assert_eq "url: launch --mailpit works too" \
    "https://fake-project.ddev.site:8026" "$(BU "$DJ" launch --mailpit)"
assert_eq "url: launch -m falls back to plain run for -p (ddev prints its hint)" \
    "" "$(BU "$DJ" launch -p)"
assert_eq "url: mailpit is the https variant (https primary)" \
    "https://fake-project.ddev.site:8026" "$(BU "$DJ" mailpit)"
assert_eq "url: mailpit is the http variant (http primary)" \
    "http://fake-project.ddev.site:8025" "$(BU "$DJ_HTTP" mailpit)"
assert_eq "url: xhgui is the xhgui URL when enabled" \
    "https://fake-project.ddev.site:8443" "$(BU "$DJ" xhgui)"
assert_eq "url: xhgui disabled falls back to plain run" \
    "" "$(BU "$DJ_NOX" xhgui)"
assert_eq "url: phpmyadmin comes from the describe service" \
    "https://fake-project.ddev.site:8036" "$(BU "$DJ" phpmyadmin)"
assert_eq "url: adminer without a describe service falls back to plain run" \
    "" "$(BU "$DJ" adminer)"
# #934 D8: an empty base must degrade to the plain-run fallback (empty
# output), never compose a bare fragment for the browser opener. The
# guard sits after the flag loop, so every operand spelling degrades.
assert_eq "url: launch :<port> without a primary_url falls back to plain run (#934 D8)" \
    "" "$(BU "$DJ_NOBASE" launch :8080)"
assert_eq "url: launch <path> without a primary_url falls back to plain run (#934 D8)" \
    "" "$(BU "$DJ_NOBASE" launch /typo3)"
assert_eq "url: launch -m without mailpit fields falls back to plain run (#934 D8)" \
    "" "$(BU "$DJ_NOMAIL" launch -m :8025)"
assert_eq "url: launch <full-url> without a primary_url falls back to plain run (#934 D8)" \
    "" "$(BU "$DJ_NOBASE" launch https://elsewhere.example/sub)"
assert_eq "url: json field extraction of a nested path" \
    "https://fake-project.ddev.site:8036" \
    "$(sh -c '. "$1" && _opk_json_get "$2" services phpmyadmin https_url' _ "$FUNC" "$DJ")"
# The empty-expectation json_get pin carries BU's dash-proof gate: an
# ungated sourcing death yields empty output and this pin would pass
# vacuously (#1132 b F1). Its non-empty sibling above needs no gate — a
# dead harness reds it by expectation.
JG() {
    [ -f "$FUNC" ] || {
        echo "jg: sourcing failed"
        exit 90
    }
    sh -c '. "$1" && _opk_json_get "$2" services adminer https_url' _ "$FUNC" "$1"
}
assert_eq "url: json field extraction of a missing path is empty" \
    "" "$(JG "$DJ")"

# --- 3a-2. browser-command routing (issue #20 follow-up: mailpit/phpmyadmin) ---
# Functional against _opk_is_browser_cmd: the default list, the xhgui
# arg-awareness, and the extensible conf file (OPK_BROWSER_CMDS_CONF).
BC() { env OPK_BROWSER_CMDS_CONF="${3:-/nonexistent}" sh -c '. "$1" && if _opk_is_browser_cmd "$2" "${4:-}"; then echo yes; else echo no; fi' _ "$FUNC" "$1" "" "$2"; }
assert_eq "routing: launch is a browser command" "yes" "$(BC launch)"
assert_eq "routing: mailpit is a browser command" "yes" "$(BC mailpit)"
assert_eq "routing: phpmyadmin is a browser command" "yes" "$(BC phpmyadmin)"
assert_eq "routing: adminer is a browser command" "yes" "$(BC adminer)"
assert_eq "routing: bare xhgui is a browser command" "yes" "$(BC xhgui)"
assert_eq "routing: xhgui launch is a browser command" "yes" "$(BC xhgui launch)"
assert_eq "routing: xhgui status is NOT" "no" "$(BC xhgui status)"
assert_eq "routing: start is NOT" "no" "$(BC start)"
assert_eq "routing: exec is NOT" "no" "$(BC exec)"
CONF=$(mktemp)
printf '# custom browser commands\nmy-custom-tool\n\n# another\n  spaced-tool  \n' >"$CONF"
assert_eq "routing: conf file adds custom browser commands (issue #20 follow-up)" "yes" \
    "$(env OPK_BROWSER_CMDS_CONF="$CONF" sh -c '. "$1" && if _opk_is_browser_cmd my-custom-tool; then echo yes; else echo no; fi' _ "$FUNC")"
assert_eq "routing: conf entries are whitespace/comment tolerant" "yes" \
    "$(env OPK_BROWSER_CMDS_CONF="$CONF" sh -c '. "$1" && if _opk_is_browser_cmd spaced-tool; then echo yes; else echo no; fi' _ "$FUNC")"
rm -f "$CONF"
check_live "non-launch commands still route through the sudoers helper (case arm)" \
    "$FUNC" \
    -qF 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode "$@"'
check_fail "function never references the removed legacy bin/ddev shim" \
    sh -c "grep -qE 'opencode-permissions-kit/bin/ddev(\$|[^-])' \"\$1\"" _ "$FUNC"

# --- 3b. exported function reaches child bash scripts (issue #18) -----------
# Vendor scripts (TYPO3 vendor/bin/runTests.sh) run ddev in a CHILD bash
# shell. The hook must export the function there (bash-only, guarded on
# BASH_VERSION), so `type -t ddev` in the child reports "function" and
# `command -v ddev` resolves to it. Nested bash chain:
# sh -> bash (source + export -f) -> bash (import via environment).
check_live "function file exports ddev for bash children" "$FUNC" -qF 'export -f ddev'
check_live "export block is guarded (never runs in dash/zsh)" "$FUNC" -qF '[ -n "${BASH_VERSION:-}" ]'
check_live "function body is set -u safe (\${1:-} in the hosts-hint case)" "$FUNC" -qF 'case "${1:-}" in'
check "exported ddev() reaches a child bash script (type -t)" \
    env OPK_FUNC="$FUNC" sh -c 'bash -c ". \"\$OPK_FUNC\" 2>/dev/null; bash -c \"type -t ddev\"" | grep -q function'
check "exported ddev() is what command -v resolves to in a child bash script" \
    env OPK_FUNC="$FUNC" sh -c 'bash -c ". \"\$OPK_FUNC\" 2>/dev/null; bash -c \"command -v ddev\"" | grep -qx ddev'

# --- 3c. BASH_ENV second transport: survives #!/bin/sh wrappers (issue #18) --
# The real vendor/bin/runTests.sh is a dash wrapper that execs a bash
# target; dash strips BASH_FUNC_* env entries, so only the BASH_ENV
# transport (plain variable, self-referential via BASH_SOURCE, never
# clobbering a user-set value) gets the function through the chain:
# sh -> bash (source hook) -> sh wrapper (exec) -> bash target.
VCHAIN=$(mktemp -d)
printf '#!/usr/bin/env sh\nexec "%s/target.sh" "$@"\n' "$VCHAIN" >"$VCHAIN/wrapper.sh"
printf '#!/usr/bin/env bash\ntype -t ddev\n' >"$VCHAIN/target.sh"
chmod +x "$VCHAIN/wrapper.sh" "$VCHAIN/target.sh"
if live_src "$FUNC" | grep -qF '[ -z "${BASH_ENV:-}" ]' &&
    live_src "$FUNC" | grep -q 'export BASH_ENV='; then
    pass "hook sets BASH_ENV (self-referential, empty-guarded)"
else
    fail "hook sets BASH_ENV (self-referential, empty-guarded)"
fi
check "ddev() survives a #!/bin/sh wrapper into the bash target (issue #18)" \
    env OPK_FUNC="$FUNC" OPK_CHAIN="$VCHAIN" sh -c 'bash -c ". \"\$OPK_FUNC\" 2>/dev/null; \"\$OPK_CHAIN/wrapper.sh\" -s phpstan" | grep -q function'
check "hook does not clobber a user-set BASH_ENV" \
    env OPK_FUNC="$FUNC" sh -c 'bash -c "export BASH_ENV=/nonexistent-user-file; . \"\$OPK_FUNC\" 2>/dev/null; test \"\$BASH_ENV\" = /nonexistent-user-file"'
rm -rf "$VCHAIN"

# --- 4. sudoers rule -----------------------------------------------------------
check_live "sudoers.template grants the ddev-as-opencode helper" \
    "$SUDOERS" \
    -q 'NOPASSWD: /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode'

# --- 4b. credential-import gate (ddev auth ssh) ---------------------------------
check "template denies 'ddev auth ssh*' (incl. sudo)" \
    sh -c "grep -q '\"ddev auth ssh\\*\": \"deny\"' \"\$1\" && grep -q '\"sudo ddev auth ssh\\*\": \"deny\"' \"\$1\"" _ "$TEMPLATE"
check "template explains the /home/opencode/.ddev key trade-off" \
    sh -c "grep -q 'home/opencode/.ddev' \"\$1\" && grep -q 'EVERY opencode session' \"\$1\"" _ "$TEMPLATE"
check "template states the import destination is user-independent" \
    sh -c "grep -q 'SAME no matter who runs' \"\$1\"" _ "$TEMPLATE"
check "template warns that project 'ddev *' allows override the gate" \
    sh -c "grep -q 'merge LAST and override' \"\$1\"" _ "$TEMPLATE"
check "template still parses cleanly with the new rules" \
    python3 "$FILES/opencode-permissions-kit-lib/py/jsonc-parser.py" "$TEMPLATE"

# --- 5. install.sh wiring ------------------------------------------------------
# Phase-internal literals (lib_deploy call, rc hooks, probes, stamps,
# handover calls) live in install-core.sh since #346 wave 3; fetch-list
# and parse_args pins stay on the entry.
if live_src "$INSTALL" | grep -q 'opencode-permissions-kit-lib/sh/ddev-terminal.sh' &&
    live_src "$INSTALL" | grep -q 'opencode-permissions-kit-lib/bin/ddev-as-opencode'; then
    pass "install.sh fetches both new files (fetch_kit list)"
else
    fail "install.sh fetches both new files (fetch_kit list)"
fi
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-terminal.sh 644' &&
    live_src "$INSTALL_CORE" | grep -q 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys the function file (lib_deploy manifest)"
else
    fail "install.sh deploys the function file (lib_deploy manifest)"
fi
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/bin/ddev-as-opencode 755' &&
    live_src "$INSTALL_CORE" | grep -q 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys the helper (mode 755, lib_deploy manifest)"
else
    fail "install.sh deploys the helper (mode 755, lib_deploy manifest)"
fi
check_live "install.sh hooks the function into the developer rc files" \
    "$INSTALL_CORE" \
    -q 'opencode-permissions-kit/sh/ddev-terminal.sh'
# The hook line is splice-wrapped in the canonical dq form (#300 tier 1,
# #255 stage 0a idiom): frag2's opening quote sits at EOL, so both pinned
# literals are raw-matched per line -- the guard prefix with its quote
# boundary on the head line, the sourced path + kit marker on the
# continuation line.
if live_src "$INSTALL_CORE" | grep -qF '"[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . "' &&
    live_src "$INSTALL_CORE" |
    grep -qF '/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit'; then
    pass "install.sh hooks use the [ -f ] uninstall-safe guard"
else
    fail "install.sh hooks use the [ -f ] uninstall-safe guard"
fi
# (#824 D7) canonical-user gate: the hook's sudo/id probes hardcode
# 'opencode' (as does the sudoers RunAs target), so a hand-edited
# OPENCODE_USER install must not get — or keep — the line; BOTH
# installers gate, and the stale-line removal arms keep a previously
# installed hook from surviving the refusal (the update heal would
# otherwise reinstall it every run).
check_live "hook install gated on OPENCODE_USER=opencode (install, #824 D7)" \
    "$INSTALL_CORE" -qF '[ "$OPENCODE_USER" = "opencode" ]'
check_live "stale hook line removed when the gate refuses (install, #824 D7)" \
    "$INSTALL_CORE" -qF 'stale ddev-terminal hook removed from'
check_live "hook cleanup failure warns loudly (install, #824 D7)" \
    "$INSTALL_CORE" -qF 'could not remove the stale ddev-terminal hook'
check_live "hook install gated on OPENCODE_USER=opencode (update heal, #824 D7)" \
    "$UPDATE_CORE" -qF '[ "$OPENCODE_USER" = "opencode" ]'
check_live "stale hook line removed when the gate refuses (update heal, #824 D7)" \
    "$UPDATE_CORE" -qF 'stale ddev-terminal hook removed from'
check_live "hook cleanup failure warns loudly (update heal, #824 D7)" \
    "$UPDATE_CORE" -qF 'could not remove the stale ddev-terminal hook'
# (PR #876 round b R-b3) the LEGACY legs of the install-side alternation,
# statically pinned: the executed proof lives on the update side
# (test-update-flags.sh custom arm, sabotage-proven in review cycle b-S5 —
# it asserts BOTH spellings removed, so the current-spelling legs ride the
# same executed twin), the install arm is byte-identical (diff-verified)
# and defense-in-depth (install.sh pins OPENCODE_USER, never sources
# install.conf). These pins carry only the legacy legs; the current-
# spelling legs have no install-side static pin — a full install-side
# execution harness stays deferred (pin-cost budget, no shipped flow
# reaches the arm).
check_live "legacy spelling in the stale-hook grep alternation (install, #876 b R-b3)" \
    "$INSTALL_CORE" -qF "-e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]'"
check_live "legacy spelling in the stale-hook sed deletion (install, #876 b R-b3)" \
    "$INSTALL_CORE" -qF "-e '\|^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]|d'"
# #407 a P1: bare-name pin retargeted to the lib — install.sh's only
# remaining match was the bootstrap stub definer (vacuous pass, its
# label lied); the real handover call lives in do_deploy_phase.
# Call-form pattern since #407 d D1 (same sweep as C1/C2): the opening
# quote matches CALL SITES only — stub definers, echo error arms and
# comments cannot keep a leg green after the real call is deleted.
check_live "install.sh hands over ddev paths in the filesystem step" "$INSTALL_CORE" -q 'ddev_handover_root "'

# --- 6. update.sh wiring -------------------------------------------------------
if live_src "$UPDATE" | grep -q 'opencode-permissions-kit-lib/sh/ddev-terminal.sh' &&
    live_src "$UPDATE" | grep -q 'opencode-permissions-kit-lib/bin/ddev-as-opencode'; then
    pass "update.sh KIT_FILES includes both new files"
else
    fail "update.sh KIT_FILES includes both new files"
fi
check_live "update.sh KIT_FILES includes the handover helper" \
    "$UPDATE" \
    -q 'opencode-permissions-kit-lib/sh/ddev-handover.sh'
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-terminal.sh 644' &&
    live_src "$UPDATE_CORE" | grep -q 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys the function file (lib_deploy manifest)"
else
    fail "update.sh deploys the function file (lib_deploy manifest)"
fi
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/bin/ddev-as-opencode 755' &&
    live_src "$UPDATE_CORE" | grep -q 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys the helper (mode 755, lib_deploy manifest)"
else
    fail "update.sh deploys the helper (mode 755, lib_deploy manifest)"
fi
check_live "update.sh heals the rc-file hook idempotently" \
    "$UPDATE_CORE" \
    -q 'opencode-permissions-kit/sh/ddev-terminal.sh'
check_live "update.sh runs the ddev handover unconditionally" "$UPDATE_CORE" -q 'ddev_handover_root "'

# --- 7. handover helper + call sites ---------------------------------------------
if live_src "$HANDOVER" | grep -qF 'find "$dhr_root"' &&
    live_src "$HANDOVER" | grep -qF -- '-type d -name .ddev -prune -print0'; then
    pass "handover helper searches .ddev at any depth (NUL stream, #479 a F12)"
else
    fail "handover helper searches .ddev at any depth (NUL stream, #479 a F12)"
fi
check_live "handover scan prunes vendor/node_modules (issue #21 pattern)" \
    "$HANDOVER" \
    -qF -- '-name vendor -o -name node_modules'
check_live "handover helper chowns recursively with g+w" "$HANDOVER" -q 'chmod -R g+w'
check_live "handover helper maps typo3 settings dirs (config/system, typo3conf)" \
    "$HANDOVER" \
    -qF 'echo "config/system $dts_docroot/typo3conf typo3conf"'
check_live "handover helper maps drupal settings dirs (sites/default)" "$HANDOVER" -qF '$dts_docroot/sites/default'
check_live "handover helper skips unknown app types" "$HANDOVER" -qF 'return 0'
check_live "config.sh projects add uses the handover helper" "$CONFIG" -q 'ddev_handover_root "'

# --- 7b. project-root handover (TYPO3 bootstrap, EPERM on fresh clones) ---------
# ddev's settings-path fallback targets the APP ROOT while TYPO3 is not
# yet installed and chmods it to 0755 — owner-only, so the root must
# belong to the ddev user during bootstrap and go back to the developer
# once detection kicks in. Functional test as the CURRENT user (chown to
# self is permitted, so the ownership branches are exercised as no-ops;
# the MODE changes are real).
HWORK=$(mktemp -d)
mkdir -p "$HWORK/proj/.ddev"
printf 'type: typo3\n' >"$HWORK/proj/.ddev/config.yaml"
chmod 2775 "$HWORK/proj"

check "typo3 detection: no vendor, no typo3 dir => undetected" \
    sh -c ". \"\$1\" && if ddev_typo3_detected \"\$2\" .; then exit 1; fi" _ "$HANDOVER" "$HWORK/proj"

mkdir -p "$HWORK/proj/vendor/typo3/cms-core/Classes/Information"
touch "$HWORK/proj/vendor/typo3/cms-core/Classes/Information/Typo3Version.php"
check "typo3 detection: vendor Typo3Version.php => detected (composer mode)" \
    sh -c ". \"\$1\" && ddev_typo3_detected \"\$2\" ." _ "$HANDOVER" "$HWORK/proj"
rm -rf "${HWORK:?}/proj/vendor"
check "typo3 detection: docroot typo3 dir => detected (legacy)" \
    sh -c "mkdir -p \"\$2/public/typo3\" && . \"\$1\" && ddev_typo3_detected \"\$2\" public" _ "$HANDOVER" "$HWORK/proj"
rm -rf "${HWORK:?}/proj/public"

check "undetected typo3: root becomes 2755 (Perm==0755, ddev chmod is a no-op)" \
    sh -c ". \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2755" _ "$HANDOVER" "$HWORK/proj"

mkdir -p "$HWORK/proj/vendor/typo3/cms-core/Classes/Information"
touch "$HWORK/proj/vendor/typo3/cms-core/Classes/Information/Typo3Version.php"
check "detected typo3: root handed back with 2775 (g+w restored)" \
    sh -c ". \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2775" _ "$HANDOVER" "$HWORK/proj"

# --- 7c. docroot containment (0.0.39e S2) -----------------------------------------
# docroot comes from the group-writable .ddev/config.yaml and feeds
# root-run chown -R paths — traversal or absolute values must fall back
# to "." (with a warning), never escape the project root.
printf 'name: d1\ntype: typo3\ndocroot: public\n' >"$HWORK/proj/.ddev/config.yaml"
check "docroot containment: sane docroot passes through" \
    sh -c ". \"\$1\" 2>/dev/null && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = 'config/system public/typo3conf typo3conf' ]" _ "$HANDOVER" "$HWORK/proj"
printf 'name: d2\ntype: typo3\ndocroot: ../../..\n' >"$HWORK/proj/.ddev/config.yaml"
check "docroot containment: traversal falls back to '.' and warns" \
    sh -c ". \"\$1\" && out=\$(ddev_type_settings_dirs \"\$2\" 2>&1); case \"\$out\" in *WARNING*) ;; *) exit 1 ;; esac; [ \"\$(printf '%s\n' \"\$out\" | grep -v WARNING)\" = 'config/system ./typo3conf typo3conf' ]" _ "$HANDOVER" "$HWORK/proj"
printf 'name: d3\ntype: drupal\ndocroot: /etc\n' >"$HWORK/proj/.ddev/config.yaml"
check "docroot containment: absolute docroot falls back to '.'" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = './sites/default' ]" _ "$HANDOVER" "$HWORK/proj"
printf 'type: typo3\n' >"$HWORK/proj/.ddev/config.yaml"

check "non-typo3 type: root untouched by the project-root handover" \
    sh -c "printf 'type: php\n' > \"\$2/.ddev/config.yaml\" && chmod 2770 \"\$2\" && . \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2770" _ "$HANDOVER" "$HWORK/proj"

# --- 7c-2. unmapped types join the map (issue #149, finding 5) --------------------
# ddev's generic CreateSettingsFile chmods Dir(SiteSettingsPath) for every
# type with settings paths — maho (app/etc) and modx (<docroot>/core/config)
# are dir types like magento/drupal; codeigniter/shopware6/symfony are
# root-file types (.env/.env.local at the root) handled via the project-root
# inode (permanent while unflagged, handed back once flagged).
printf 'type: maho\n' >"$HWORK/proj/.ddev/config.yaml"
check "type map: maho -> app/etc (magento fork)" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = 'app/etc' ]" _ "$HANDOVER" "$HWORK/proj"
printf 'type: modx\ndocroot: html\n' >"$HWORK/proj/.ddev/config.yaml"
check "type map: modx -> <docroot>/core/config" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = 'html/core/config' ]" _ "$HANDOVER" "$HWORK/proj"
printf 'type: codeigniter\n' >"$HWORK/proj/.ddev/config.yaml"
check "type map: root-file types have no settings dirs (root inode instead)" \
    sh -c ". \"\$1\" && [ -z \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" ]" _ "$HANDOVER" "$HWORK/proj"

chmod 2770 "$HWORK/proj"
check "root-file type (symfony): unflagged root handed to the kit user 2755" \
    sh -c "printf 'type: symfony\n' > \"\$2/.ddev/config.yaml\" && chmod 2770 \"\$2\" && . \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2755" _ "$HANDOVER" "$HWORK/proj"
check "root-file type (shopware6): same permanent root handover" \
    sh -c "printf 'type: shopware6\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2755" _ "$HANDOVER" "$HWORK/proj"
check "root-file type (codeigniter): same permanent root handover" \
    sh -c "printf 'type: codeigniter\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2755" _ "$HANDOVER" "$HWORK/proj"
check "root-file types: flagged project gets the root back (handback)" \
    sh -c "printf 'type: symfony\ndisable_settings_management: true\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ddev_handover_project_back \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2775" _ "$HANDOVER" "$HWORK/proj"

# --- 7c-3. dev-owned boolean casing (#568 a D1) ----------------------------------
# ddev parses config.yaml with gopkg.in/yaml.v3, which resolves
# true/True/TRUE as booleans — the flagged check must recognize those
# spellings or a hand-edited `True` project silently flips into
# permanent forward handover. yes/no/on/off are PLAIN STRINGS under
# YAML 1.2 (ddev does not resolve them either) — they must stay
# unflagged. (Quoted VALUES are unflagged too since (#844 a S1)
# reversed the #568 b Z2 tolerance — see the 7c-4 block below; the
# superset note that used to live here described the tolerance this
# wave removed.)
check "flagged: True casing recognized (yaml.v3 boolean)" \
    sh -c "printf 'type: typo3\ndisable_settings_management: True\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ddev_devowned_flagged \"\$2\"" _ "$HANDOVER" "$HWORK/proj"
check "flagged: TRUE casing recognized (yaml.v3 boolean)" \
    sh -c "printf 'type: typo3\ndisable_settings_management: TRUE\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ddev_devowned_flagged \"\$2\"" _ "$HANDOVER" "$HWORK/proj"
check "flagged: yes is a string under YAML 1.2 — stays unflagged" \
    sh -c "printf 'type: typo3\ndisable_settings_management: yes\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ! ddev_devowned_flagged \"\$2\"" _ "$HANDOVER" "$HWORK/proj"
check "flagged: False variant stays unflagged" \
    sh -c "printf 'type: typo3\ndisable_settings_management: False\n' > \"\$2/.ddev/config.yaml\" && . \"\$1\" && ! ddev_devowned_flagged \"\$2\"" _ "$HANDOVER" "$HWORK/proj"

# --- 7c-4. flag reader/writer key spellings (#823 D1; #844 a S1) ------------------
# D1 closed the two spellings the reader read WRONG in the unflagged
# direction (kit=unflagged while ddev resolves true): a trailing comment
# after the value, and a quoted key — the latter also defeated the
# writer's presence gate, whose awk insert then created a DUPLICATE key
# that yaml.v3 (uniqueKeys default true) rejects outright, leaving ddev
# unable to read that project's config at all. Round a of pr-00844 (S1)
# then refuted the D11 tolerance's premise in the OPPOSITE direction:
# quoted VALUES read kit=flagged while yaml.v3 resolves plain strings,
# and on root-targeting project shapes that drives the handback arms
# whose 2775 dev-owned root EPERMs ddev's owner-only chmod — `ddev
# start` aborts. The reader now resolves values exactly like yaml.v3
# (true/True/TRUE unquoted, quoted values unflagged), so the positive
# set is the ddev-boolean set and the negative set is everything else.
# Fixtures are written parent-side: the quoted-key spellings carry
# double quotes that would need escaping inside the sh -c payload.
# The space-before-colon rows are issue #843 F3 (a valid YAML 1.2
# mapping separator the pre-#843 pattern read unflagged).
FL_SPELL="$HWORK/spellings"
mkdir -p "$FL_SPELL/.ddev"
while IFS= read -r _spl; do
    [ -n "$_spl" ] || continue
    printf 'type: typo3\n%s\n' "$_spl" >"$FL_SPELL/.ddev/config.yaml"
    if sh -c '. "$1" && ddev_devowned_flagged "$2"' _ "$HANDOVER" "$FL_SPELL" 2>/dev/null; then
        pass "flagged reader: ddev-true spelling recognized ($_spl)"
    else
        fail "flagged reader: ddev-true spelling recognized ($_spl)"
    fi
done <<'EOF'
disable_settings_management: true # kit note
"disable_settings_management": true
'disable_settings_management': True
disable_settings_management : true
'disable_settings_management' : True
EOF
while IFS= read -r _spl; do
    [ -n "$_spl" ] || continue
    printf 'type: typo3\n%s\n' "$_spl" >"$FL_SPELL/.ddev/config.yaml"
    if sh -c '. "$1" && ! ddev_devowned_flagged "$2"' _ "$HANDOVER" "$FL_SPELL" 2>/dev/null; then
        pass "flagged reader: ddev-string spelling stays unflagged ($_spl)"
    else
        fail "flagged reader: ddev-string spelling stays unflagged ($_spl)"
    fi
done <<'EOF'
disable_settings_management: false # was true
disable_settings_management: true#notacomment
disable_settings_management: yes
disable_settings_management : yes
# disable_settings_management: true
disable_settings_management: "true"
disable_settings_management: "true # note"
disable_settings_management: "true" # note
EOF
# The D11 reversal's own discriminator (#844 a S1): the exact spelling
# the old tolerance read flagged, now unflagged — named apart from the
# loop so the reversal's red path is attributable to this claim alone.
printf 'type: typo3\ndisable_settings_management: "true"\n' >"$FL_SPELL/.ddev/config.yaml"
if sh -c '. "$1" && ! ddev_devowned_flagged "$2"' _ "$HANDOVER" "$FL_SPELL" 2>/dev/null; then
    pass "flagged reader: quoted value reads unflagged — yaml.v3-consistent (#844 a S1 reverses D11)"
else
    fail "flagged reader: quoted value reads unflagged — yaml.v3-consistent (#844 a S1 reverses D11)"
fi
# #1161 behavioral: an unreadable config.yaml (mode 000 — a permission
# flip between the -f probe and the read, or a root-owned config in a
# mixed-ownership tree) must not leak sed's stderr onto the caller's
# channel: the guarded read comes back empty and the reader stays
# fail-soft UNFLAGGED (rc 1). The fixture carries flagged CONTENT, so a
# readable fixture would answer rc 0 — the rc leg doubles as the
# unreadability precondition. Channel-split: the sibling spelling
# drives capture 2>/dev/null — this arm owns both channels. Non-root
# model: a root runner reads mode 000 silently (no denial to observe)
# — disclosed skip there, same discipline as the #1115 drives.
if [ "$(id -u)" != 0 ]; then
    FL_NOPERM="$HWORK/flag-noperm"
    mkdir -p "$FL_NOPERM/.ddev"
    printf 'type: typo3\ndisable_settings_management: true\n' >"$FL_NOPERM/.ddev/config.yaml"
    chmod 000 "$FL_NOPERM/.ddev/config.yaml"
    _flnp_rc=0
    sh -c '. "$1" && ddev_devowned_flagged "$2"' _ "$HANDOVER" "$FL_NOPERM" \
        2>"$HWORK/flag-noperm.err" || _flnp_rc=$?
    assert_eq "flagged reader: an unreadable conf stays fail-soft unflagged (#1161)" \
        "1" "$_flnp_rc"
    assert_eq "flagged reader: an unreadable conf leaks no sed stderr (#1161)" \
        "" "$(cat "$HWORK/flag-noperm.err")"
else
    echo "  pin skipped: the #1161 mode-000 leg needs an unprivileged reader (root reads mode 000)"
fi
# #1161 floor: the flag reader's conf read carries the family stderr
# guard — site-tied needle (the "$1" operand is the flag reader's own,
# no other reader reads through it), strip-riding through check_live:
# a reverted OR full-line-commented-out guard reds its floor (a
# trailing in-place comment stays live — the #244 h W6
# full-line-strip-only residual).
check_live "the dev-owned flag reader's conf read carries the family stderr guard (#1161)" \
    "$HANDOVER" -qF "\"\$1/.ddev/config.yaml\" 2>/dev/null | head -1"
# Writer presence gate (issue #823 D1): a config already carrying the
# key in a quoted-key or comment-suffixed spelling must be treated as
# present — no duplicate insert (yaml.v3 uniqueKeys rejects it) and no
# commit-it note (the gate took the present-branch, silent early return).
FL_WQ="$HWORK/flag-quoted"
mkdir -p "$FL_WQ/.ddev"
printf 'name: wq\ntype: typo3\n"disable_settings_management": false\n' >"$FL_WQ/.ddev/config.yaml"
FL_WQ_OUT=$(DDEV_DEV_OWNED=true sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$FL_WQ" 2>&1)
# (#1129) the three flag-write silence conjuncts below rode as bare
# top-level && legs after check() — one counted row per leg since.
check "flag write: quoted key counts as present — no duplicate (#823 D1)" \
    [ "$(grep -c 'disable_settings_management' "$FL_WQ/.ddev/config.yaml")" = 1 ]
check "flag write: quoted key present — silent run (#823 D1)" [ -z "$FL_WQ_OUT" ]
FL_WC="$HWORK/flag-comment"
mkdir -p "$FL_WC/.ddev"
printf 'name: wc\ntype: typo3\ndisable_settings_management: false # hand note\n' >"$FL_WC/.ddev/config.yaml"
FL_WC_OUT=$(DDEV_DEV_OWNED=true sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$FL_WC" 2>&1)
check "flag write: commented value counts as present — no second key (#823 D1)" \
    [ "$(grep -c 'disable_settings_management' "$FL_WC/.ddev/config.yaml")" = 1 ]
check "flag write: commented value present — silent run (#823 D1)" [ -z "$FL_WC_OUT" ]
# Space-before-colon (issue #843 F3): the gate must count the spelling
# ddev resolves as present or the insert duplicates a key yaml.v3
# (uniqueKeys default true) rejects outright.
FL_WS="$HWORK/flag-space-colon"
mkdir -p "$FL_WS/.ddev"
printf 'name: ws\ntype: typo3\ndisable_settings_management : false\n' >"$FL_WS/.ddev/config.yaml"
FL_WS_OUT=$(DDEV_DEV_OWNED=true sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$FL_WS" 2>&1)
check "flag write: space-before-colon key counts as present — no duplicate (#843 F3)" \
    [ "$(grep -c 'disable_settings_management' "$FL_WS/.ddev/config.yaml")" = 1 ]
check "flag write: space-before-colon present — silent run (#843 F3)" [ -z "$FL_WS_OUT" ]
rm -rf "${FL_SPELL:?}" "${FL_WQ:?}" "${FL_WC:?}" "${FL_WS:?}"
# pr-01163 b C1: the WRITER's conf reads (presence grep, anchor greps,
# insert awk) carry the family stderr guard too — the writer runs as
# the opencode uid (bin/ddev-as-opencode --opk-devowned-flag) on the
# same mixed-ownership trigger, and that mode execs 2>&1, so open noise
# would pollute the stdout channel that carries the commit-it note.
# Behavioral drive: a mode-000 config takes the awk refusal arm — rc 0,
# the DESIGNED "could not stage" WARNING on stderr, no open noise,
# stdout empty. Channel-split: the sibling writer drives capture 2>&1 —
# this arm owns the split. Non-root model: root reads mode 000
# silently — disclosed skip, same discipline as the #1115 drives.
if [ "$(id -u)" != 0 ]; then
    FL_NP="$HWORK/flag-write-noperm"
    mkdir -p "$FL_NP/.ddev"
    printf 'name: np\ntype: typo3\n' >"$FL_NP/.ddev/config.yaml"
    chmod 000 "$FL_NP/.ddev/config.yaml"
    _fwnp_rc=0
    _fwnp_out="$(DDEV_DEV_OWNED=true sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" \
        "$FL_NP" 2>"$HWORK/flag-write-noperm.err")" || _fwnp_rc=$?
    assert_eq "flag write: an unreadable conf refuses the write, fail-soft rc 0 (pr-01163 b C1)" \
        "0" "$_fwnp_rc"
    assert_eq "flag write: an unreadable conf takes the designed refusal WARNING (pr-01163 b C1)" \
        "1" "$(grep -c 'could not stage the new content' "$HWORK/flag-write-noperm.err" || true)"
    assert_eq "flag write: an unreadable conf leaks no grep/awk open noise (pr-01163 b C1)" \
        "0" "$(grep -c 'Permission denied' "$HWORK/flag-write-noperm.err" || true)"
    assert_eq "flag write: an unreadable conf prints nothing on stdout (pr-01163 b C1)" \
        "" "$_fwnp_out"
    rm -rf "${FL_NP:?}"
else
    echo "  pin skipped: the pr-01163 b C1 mode-000 leg needs an unprivileged reader (root reads mode 000)"
fi
# pr-01163 b C1 floors: each writer conf read carries the family stderr
# guard — site-tied needles (key/operand + guard), strip-riding through
# check_live: a reverted OR full-line-commented-out guard reds its
# floor (a trailing in-place comment stays live — the #244 h W6
# full-line-strip-only residual).
check_live "flag write: the presence-gate grep carries the family stderr guard (pr-01163 b C1)" \
    "$HANDOVER" -qF "disable_settings_management[\"'\\'']\\{0,1\\}[[:space:]]*:' \"\$ddf_cfg\" 2>/dev/null"
check_live "flag write: the corepack anchor grep carries the family stderr guard (pr-01163 b C1)" \
    "$HANDOVER" -qF "corepack_enable[\"'\\'']\\{0,1\\}[[:space:]]*:' \"\$ddf_cfg\" 2>/dev/null"
check_live "flag write: the type anchor grep carries the family stderr guard (pr-01163 b C1)" \
    "$HANDOVER" -qF "type[\"'\\'']\\{0,1\\}[[:space:]]*:' \"\$ddf_cfg\" 2>/dev/null"
check_live "flag write: the insert awk read carries the family stderr guard (pr-01163 b C1)" \
    "$HANDOVER" -qF "' \"\$ddf_cfg\" 2>/dev/null >\"\$ddf_tmp\"; then"
# M3 (#844 b): the tolerance claim this wave reversed must not creep
# back as stale prose — the 7c-3 superset note was removed with the
# behavior change; the phrase stays absent from the suite. The needle
# is assembled from two pieces so this pin line does not carry the
# contiguous bytes it searches for (self-match trap).
_m3_needle='deliberate hand-edit tolerance, not part'
check_absent "no stale D11 tolerance claim survives in the suite (#844 b M3)" \
    "$SCRIPT_DIR/test-ddev-as-opencode.sh" -qF "${_m3_needle} of the boolean set"

# --- 7c-5. type/docroot reader shapes (issue #843 F1/F2) --------------------------
# Quoted keys ("type": typo3 — valid YAML, ddev resolves them) read EMPTY
# before: unflagged projects missed the settings-dir handover (the
# EPERM-on-`ddev start` class), and a quoted "type" missed the
# project-root typo3 branch — no case arm matched at all there (the old
# case had no fallback), so the root was LEFT UNTOUCHED instead of
# taking the handback (pr-00868 a Q1). A whitespace-preceded trailing
# comment corrupted docroot (`public # web root` -> `public#webroot`,
# refused with a misleading warn, wrong "." fallback) while a glued
# `pub#lic` is a plain string to yaml.v3 and must keep falling back via
# the sane check.
TD843="$HWORK/yaml-shapes"
mkdir -p "$TD843/.ddev"
printf 'name: t843\n"type": typo3\ndocroot: public\n' >"$TD843/.ddev/config.yaml"
check "type/docroot reader: quoted keys resolve the settings dirs (#843 F1)" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = 'config/system public/typo3conf typo3conf' ]" _ "$HANDOVER" "$TD843"
printf 'name: t843b\ntype: typo3\ndocroot: public # web root\n' >"$TD843/.ddev/config.yaml"
check "type/docroot reader: whitespace-preceded comment stripped — no warn (#843 F2)" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>&1)\" = 'config/system public/typo3conf typo3conf' ]" _ "$HANDOVER" "$TD843"
printf 'name: t843c\ntype: typo3\ndocroot: pub#lic\n' >"$TD843/.ddev/config.yaml"
check "type/docroot reader: glued # stays a plain string — refused, '.' fallback" \
    sh -c ". \"\$1\" && out=\$(ddev_type_settings_dirs \"\$2\" 2>&1); case \"\$out\" in *WARNING*) ;; *) exit 1 ;; esac; [ \"\$(printf '%s\n' \"\$out\" | grep -v WARNING)\" = 'config/system ./typo3conf typo3conf' ]" _ "$HANDOVER" "$TD843"
printf 'name: t843d\n"type": typo3\n"docroot": web\n' >"$TD843/.ddev/config.yaml"
mkdir -p "$TD843/web/typo3"
chmod 2770 "$TD843"
check "project-root reader: quoted type/docroot take the typo3 handback arm (#843 F1)" \
    sh -c ". \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2775" _ "$HANDOVER" "$TD843"
printf 'name: t843e\ntype : typo3\ndocroot : public\n' >"$TD843/.ddev/config.yaml"
check "type/docroot reader: space-before-colon keys resolve the settings dirs (#868 a W3)" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>/dev/null)\" = 'config/system public/typo3conf typo3conf' ]" _ "$HANDOVER" "$TD843"
printf 'name: t843f\ntype: typo3\ndocroot: # public\n' >"$TD843/.ddev/config.yaml"
check "type/docroot reader: comment-as-value reads empty — '.' fallback, no warn (#868 a W4)" \
    sh -c ". \"\$1\" && [ \"\$(ddev_type_settings_dirs \"\$2\" 2>&1)\" = 'config/system ./typo3conf typo3conf' ]" _ "$HANDOVER" "$TD843"
printf 'name: t843g\ntype : typo3\ndocroot : web\n' >"$TD843/.ddev/config.yaml"
mkdir -p "$TD843/web/typo3"
chmod 2770 "$TD843"
check "project-root reader: space-before-colon keys take the typo3 handback arm (#868 b Q4)" \
    sh -c ". \"\$1\" && ddev_handover_project_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\" >/dev/null && test \"\$(stat -c %a \"\$2\")\" = 2775" _ "$HANDOVER" "$TD843"
rm -rf "${TD843:?}"

# hint coverage (static): the bootstrap hint names the new type classes.
# Boundary note (#416 a R6): the child-shell function-range awk legs
# below (this hint-check block and its siblings) run inside sh -c
# children, where the harness's extract_func is not defined — conversion
# would need a parent-shell extraction passing bytes down; kept as the
# documented child-shell residual class (same boundary as fs-baseline's
# _s245_dhr), not an oversight of the extract_func wave. (Parent-shell
# loop-RANGE awk elsewhere in this file, e.g. the projects.conf reader,
# is a different shape extract_func cannot express at any shell level.)
if live_src "$FUNC" | awk '/^_opk_bootstrap_hint\(\)/,/^}/' | grep -q 'maho | modx'; then
    pass "hint: covers maho/modx settings dirs (issue #149 finding 5)"
else
    fail "hint: covers maho/modx settings dirs (issue #149 finding 5)"
fi
if live_src "$FUNC" | awk '/^_opk_bootstrap_hint\(\)/,/^}/' | grep -q 'codeigniter | shopware6 | symfony'; then
    pass "hint: covers the root-file types (codeigniter/shopware6/symfony)"
else
    fail "hint: covers the root-file types (codeigniter/shopware6/symfony)"
fi
if live_src "$FUNC" | awk '/^_opk_bootstrap_hint\(\)/,/^}/' | grep -q 'hint: fresh typo3 clone'; then
    pass "hint: typo3 wording unchanged (e2e greps it)"
else
    fail "hint: typo3 wording unchanged (e2e greps it)"
fi
printf 'type: typo3\n' >"$HWORK/proj/.ddev/config.yaml"

check_live "handover_root signature carries the dev user (handback target)" "$HANDOVER" -qF 'dhr_dev="${4:-}"'

# Functional prune check: a .ddev inside vendor/ is NOT handed over (a
# shipped test fixture, not a project — issue #21 pattern), the real
# project .ddev still is.
rm -rf "${HWORK:?}/scan"
mkdir -p "$HWORK/scan/proj/.ddev" "$HWORK/scan/proj/vendor/some/pkg/.ddev"
SCAN_OUT=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" _ "$HANDOVER" "$HWORK/scan" 2>/dev/null || true)
if ! printf '%s\n' "$SCAN_OUT" | grep -q 'vendor/some/pkg/.ddev'; then
    pass "handover scan skips .ddev inside vendor/"
else
    fail "handover scan skips .ddev inside vendor/"
fi
if printf '%s\n' "$SCAN_OUT" | grep -q 'proj/.ddev'; then
    pass "handover scan still hands over the project .ddev"
else
    fail "handover scan still hands over the project .ddev"
fi
rm -rf "${HWORK:?}/scan"

# --- 7c. config.sh handover subcommand (fresh-clone EPERM repair) -----------------
check_live "config.sh dispatches the handover action" "$CONFIG" -q 'handover)'
if live_src "$CONFIG" | awk '/^handover\(\)/,/^}/' | grep -q 'ddev_handover_root'; then
    pass "config.sh handover uses the handover helper (no baseline)"
else
    fail "config.sh handover uses the handover helper (no baseline)"
fi
if live_src "$CONFIG" | awk '/^handover\(\)/,/^}/' | grep -q 'project_path_sane'; then
    pass "config.sh handover screens system paths"
else
    fail "config.sh handover screens system paths"
fi
check_live "config.sh header documents the handover usage" "$CONFIG" -q 'config.sh handover'
check_live "kit CLI usage documents the handover command" "$KIT" -q 'handover <path...>'

# --- 7c-2. config.sh handover tail note: rootless metadata ownership (#312) -------
# Functional (7b extraction pattern): the note must fire for BOTH rootless
# backends and stay silent for unknown/empty/legacy values — a non-rootless
# daemon has no unmapped-uid class, and the note would be wrong there.
# ui_detail is stubbed to pass text through; OPENCODE_USER is pinned to
# config.sh's install.conf default. CONTAINER_BACKEND feeds the case arm
# via the environment, so no INSTALL_CONF fixture is needed.
HRH=$(mktemp -d)
extract_func "$CONFIG" _handover_rootless_hint >"$HRH/fn.sh"
_hrh() {
    CONTAINER_BACKEND="$1" OPENCODE_USER=opencode sh -c '
        ui_detail() { printf "%s\n" "$1"; }
        . "$1/fn.sh" && _handover_rootless_hint
    ' _ "$HRH"
}
HRH_DR=$(_hrh docker-rootless)
HRH_PR=$(_hrh podman-rootless)
HRH_DOCKER=$(_hrh docker)
HRH_EMPTY=$(_hrh "")
check "tail note fires on docker-rootless and names the EPERM symptom" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF \"EPERM ... futime\"" _ "$HRH_DR"
check "tail note fires on podman-rootless too (both rootless backends)" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF \"EPERM ... futime\"" _ "$HRH_PR"
check "tail note names the ready-made fix command" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'sudo opk handover opencode'" _ "$HRH_DR"
check "tail note points at the troubleshooting entry" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'docs/troubleshooting.md'" _ "$HRH_DR"
check "tail note stays silent for a non-rootless backend value" \
    sh -c "! printf '%s\n' \"\$1\" | grep -qF 'EPERM ... futime'" _ "$HRH_DOCKER"
check "tail note stays silent for an empty backend value" \
    sh -c "! printf '%s\n' \"\$1\" | grep -qF 'EPERM ... futime'" _ "$HRH_EMPTY"
# Order pinned (#998): the tail note must be wired AFTER the repair
# loop — inside handover() the loop's `done` has to precede the
# _handover_rootless_hint call (function-scoped via the awk range, NR
# compare pins the order; a missing anchor fails the END gate loud).
# The `done` anchor binds the function's first loop terminator — today
# handover() carries exactly one loop (verified at review a), so that
# is the repair loop; a second, earlier loop would rebind the anchor
# (#1192 a R5) and the pin would need a loop-identifying anchor then.
if live_src "$CONFIG" | awk '/^handover\(\)/,/^}/' |
    awk '/^[[:space:]]*done[[:space:]]*$/{if (l == 0) l = NR}
        /_handover_rootless_hint/{if (h == 0) h = NR}
        END{exit !(l > 0 && h > 0 && l < h)}'; then
    pass "config.sh handover wires the tail note after the repair loop"
else
    fail "config.sh handover wires the tail note after the repair loop (loop-done/hint anchor missing or misordered)"
fi
rm -rf "${HRH:?}"

# --- 7d. ddev() hook: typo3 bootstrap hint ----------------------------------------
# Fresh clone + type typo3 + undetected + root not opencode-owned => ddev
# start fails with EPERM. The hook must name the one-command fix BEFORE
# the run; silent in every other case (grep-based, mirrors the hosts-hint
# tests — the fixed /usr/local lib path prevents a functional test).
# The shared case label pinned as its literal bytes (#473): the old ERE
# alternation carried a dead start arm (start\\ matched nothing -- the
# delivered pattern parsed as literal-backslash alternation) and passed
# via the restart arm alone, leaving the start path unasserted.
check_live "hook prints the typo3-bootstrap hint before start/restart" \
    "$FUNC" \
    -qF 'start | restart) _opk_bootstrap_hint'
check_live "hook bootstrap hint shows the ready-made handover command" "$FUNC" -q 'config handover'
# (#824 D4, the Y3 class's last unfixed site): the hint's path slot is a
# PLACEHOLDER — the cwd's name is agent-plantable in shared trees and a
# quote/escape byte in it broke the printed quotes (the pasted line
# executed the planted fragment as the dev user). The three hint arms
# share the placeholder; no interpolated $PWD paste-me line may return.
check_live "hook bootstrap hint is placeholder-shaped (#824 D4)" \
    "$FUNC" -qF 'sudo opk config handover \"<project-path>\"'
check_absent "no interpolated \$PWD paste-me hint left (#824 D4)" \
    "$FUNC" -qF 'config handover \"$PWD\"'
check_live "hook bootstrap hint is gated on a project in the cwd" "$FUNC" -qF '[ -f "$PWD/.ddev/config.yaml" ]'
check_live "hook bootstrap hint reuses the kit typo3 detection" "$FUNC" -q 'ddev_typo3_detected'
if live_src "$FUNC" | awk '/^_opk_bootstrap_hint\(\)/,/^}/' |
    grep -q 'ddev_devowned_flagged "$PWD" && return 0'; then
    pass "hook bootstrap hint stays silent for dev-owned flagged projects"
else
    fail "hook bootstrap hint stays silent for dev-owned flagged projects"
fi
check_live "hook bootstrap hint stays silent when the root is already handed over" \
    "$FUNC" \
    -qF '[ "$(stat -c %U "$PWD" 2>/dev/null)" = "opencode" ]'
check_live "hook exports the bootstrap hint for bash children" \
    "$FUNC" \
    -q 'export -f ddev _opk_hosts_hint _opk_bootstrap_hint'

# --- 7d-1b. maho/modx hint arms, functional (0.0.46a F6) ------------------------
# Static greps cannot catch a typo'd target path, and e2e DD16 covers
# maho + symfony only — a broken modx arm would ship green. Functional
# via the OPK_DDEV_HANDOVER_LIB stub (unflagged, mode off so the
# dev-owned tail note stays out) and a PATH stub for stat(1) answering
# as the developer (the owner gate compares against "opencode"). The
# arm only prints when its target DIR exists — exactly the path fact
# these pins verify.
BH=$(mktemp -d)
mkdir -p "$BH/bin" "$BH/m/.ddev" "$BH/m/app/etc" "$BH/x/.ddev" "$BH/x/html/core/config"
printf 'name: bm\ntype: maho\n' >"$BH/m/.ddev/config.yaml"
printf 'name: bx\ntype: modx\ndocroot: html\n' >"$BH/x/.ddev/config.yaml"
printf '#!/bin/sh\necho some-developer\n' >"$BH/bin/stat"
chmod 755 "$BH/bin/stat"
printf 'ddev_devowned_flagged() { return 1; }\nddev_devowned_enabled() { return 1; }\n' >"$BH/lib.sh"
BH_M=$(cd "$BH/m" && PATH="$BH/bin:$PATH" OPK_DDEV_HANDOVER_LIB="$BH/lib.sh" sh -c '. "$1" && _opk_bootstrap_hint' _ "$FUNC")
check "hint arm: maho prints the app/etc settings-dir hint (functional, 0.0.46a F6)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q \"hint: this maho project's settings dir\"" _ "$BH_M"
BH_X=$(cd "$BH/x" && PATH="$BH/bin:$PATH" OPK_DDEV_HANDOVER_LIB="$BH/lib.sh" sh -c '. "$1" && _opk_bootstrap_hint' _ "$FUNC")
check "hint arm: modx builds <docroot>/core/config (functional, 0.0.46a F6)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q \"hint: this modx project's settings dir\"" _ "$BH_X"
# Quoted type key + commented docroot (issue #843, sibling sweep): the
# hint readers share the handover yaml-subset shapes — a quoted key
# suppressed the hint entirely, a commented docroot corrupted the
# target-dir build past the containment fallback.
mkdir -p "$BH/q/.ddev" "$BH/q/html/core/config"
printf 'name: bq\n"type": modx\ndocroot: html # note\n' >"$BH/q/.ddev/config.yaml"
BH_Q=$(cd "$BH/q" && PATH="$BH/bin:$PATH" OPK_DDEV_HANDOVER_LIB="$BH/lib.sh" sh -c '. "$1" && _opk_bootstrap_hint' _ "$FUNC")
check "hint arm: quoted type key + commented docroot still print the hint (#843)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q \"hint: this modx project's settings dir\"" _ "$BH_Q"
# Space-before-colon at the hint readers (pr-00868 b Q4): the fix wave
# adopted the admission here too — the hint must fire on `type : modx`.
mkdir -p "$BH/q2/.ddev" "$BH/q2/html/core/config"
printf 'name: bq2\ntype : modx\ndocroot : html\n' >"$BH/q2/.ddev/config.yaml"
BH_Q2=$(cd "$BH/q2" && PATH="$BH/bin:$PATH" OPK_DDEV_HANDOVER_LIB="$BH/lib.sh" sh -c '. "$1" && _opk_bootstrap_hint' _ "$FUNC")
check "hint arm: space-before-colon keys still print the hint (#868 b Q4)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q \"hint: this modx project's settings dir\"" _ "$BH_Q2"
# owner gate: an opencode-owned target must stay silent
printf '#!/bin/sh\necho opencode\n' >"$BH/bin/stat"
BH_S=$(cd "$BH/x" && PATH="$BH/bin:$PATH" OPK_DDEV_HANDOVER_LIB="$BH/lib.sh" sh -c '. "$1" && _opk_bootstrap_hint' _ "$FUNC")
check "hint arm: opencode-owned target stays silent (functional)" \
    sh -c "[ -z \"\$1\" ]" _ "$BH_S"
rm -rf "$BH"

# --- 7d. reshare wiring (issue #94, widened to every command in #279) --------------
# The ddev() function must re-assert group-write after EVERY ddev command
# (ddev's explicit 0755/0644 modes cap the inherited ACL mask, AND its
# command-list walk re-chmodded .ddev/commands/** on every invocation
# through ddev 1.25.5 — describe/--version included; 1.25.6 keeps
# group-write, the heal stays as cheap defense), through the sudoers
# helper's heal mode.
if live_src "$FUNC" | awk '/^_opk_ddev_reshare\(\)/,/^}/' | grep -q -- '--opk-ensure-shared'; then
    pass "reshare: _opk_ddev_reshare calls the helper's heal mode"
else
    fail "reshare: _opk_ddev_reshare calls the helper's heal mode"
fi
if live_src "$FUNC" | awk '/^ddev\(\)/,/^}/' | grep -qE '^[[:space:]]*_opk_ddev_reshare[[:space:]]*$' &&
    ! awk '/^ddev\(\)/,/^}/' "$FUNC" | grep -q 'config | get | start | restart'; then
    pass "reshare: heal follows EVERY ddev command — no command gate (issue #279)"
else
    fail "reshare: heal follows EVERY ddev command — no command gate (issue #279)"
fi
if live_src "$FUNC" | awk '/^_opk_ddev_reshare\(\)/,/^}/' | grep -qF '|| true' &&
    live_src "$FUNC" | awk '/^_opk_ddev_reshare\(\)/,/^}/' | grep -qF 'return 0'; then
    pass "reshare: heal is silent and never changes the ddev exit code"
else
    fail "reshare: heal is silent and never changes the ddev exit code"
fi
if live_src "$FUNC" | awk '/^_opk_ddev_reshare\(\)/,/^}/' | grep -qF '[ -d "$PWD/.ddev" ]'; then
    pass "reshare: no heal without a project in the cwd"
else
    fail "reshare: no heal without a project in the cwd"
fi
check_live "reshare: exported for bash children (issue #18)" \
    "$FUNC" \
    -q 'export -f ddev _opk_hosts_hint _opk_bootstrap_hint _opk_ddev_reshare'
if ! awk '/_opk_ddev_browser\(\)/,/^}/' "$FUNC" | grep -q _opk_ddev_reshare; then
    pass "reshare: browser arm has no separate heal — the ddev() tail covers it (issue #279)"
else
    fail "reshare: browser arm has no separate heal — the ddev() tail covers it (issue #279)"
fi

# --- 7d-2. dev-owned flag wiring (issue #149, finding 1) --------------------------
# The ddev() function must flag a fresh project right after `ddev config`
# (dev-owned mode on): mode-gated, flagged-gated, never prompting for a
# sudo password (-n), never failing the ddev command.
DFH=$(mktemp -d)
mkdir -p "$DFH/proj/.ddev"
printf 'name: dfh\ntype: typo3\ndocroot: public\n' >"$DFH/proj/.ddev/config.yaml"
if live_src "$FUNC" | awk '/^_opk_devowned_flag\(\)/,/^}/' | grep -q -- '--opk-devowned-flag'; then
    pass "devowned hook: _opk_devowned_flag calls the helper's flag mode"
else
    fail "devowned hook: _opk_devowned_flag calls the helper's flag mode"
fi
check_live "devowned hook: flag write runs after ddev config" "$FUNC" -q 'config) _opk_devowned_flag'
if live_src "$FUNC" | awk '/^_opk_devowned_flag\(\)/,/^}/' | grep -q 'ddev_devowned_enabled || return 0'; then
    pass "devowned hook: gated on the dev-owned mode (ddev_devowned_enabled)"
else
    fail "devowned hook: gated on the dev-owned mode (ddev_devowned_enabled)"
fi
if live_src "$FUNC" | awk '/^_opk_devowned_flag\(\)/,/^}/' | grep -q 'ddev_devowned_flagged "$PWD" && return 0'; then
    pass "devowned hook: already-flagged projects skip the sudo call"
else
    fail "devowned hook: already-flagged projects skip the sudo call"
fi
if live_src "$FUNC" | awk '/^_opk_devowned_flag\(\)/,/^}/' | grep -qF 'sudo -n -u opencode'; then
    pass "devowned hook: sudo never prompts (-n, V22 pattern)"
else
    fail "devowned hook: sudo never prompts (-n, V22 pattern)"
fi
if live_src "$FUNC" | awk '/^_opk_devowned_flag\(\)/,/^}/' | grep -qF '|| true'; then
    pass "devowned hook: best-effort — never fails the ddev command"
else
    fail "devowned hook: best-effort — never fails the ddev command"
fi
check_live "devowned hook: exported for bash children (issue #18)" "$FUNC" -q '_opk_ddev_reshare _opk_devowned_flag'
# Functional mode pins, hermetic via OPK_DDEV_HANDOVER_LIB (0.0.46a F2):
# the old check sourced the FIXED deployed lib path — on CI (no deployed
# kit) the lib gate returned before the mode gate ever ran, so "mode off
# is a no-op" passed vacuously (the review's F2). The stub libs record
# gate reach inside the project dir: mode ON must reach the flagged gate
# (the step right before the sudo call), mode OFF must stop BEFORE it.
# The sudo exec itself uses the absolute /usr/bin/sudo — not
# PATH-interceptable (see section 3a) — and stays static-pinned above.
DFH2=$(mktemp -d)
mkdir -p "$DFH2/on/.ddev" "$DFH2/off/.ddev"
printf 'name: fh1\ntype: typo3\n' >"$DFH2/on/.ddev/config.yaml"
printf 'name: fh2\ntype: typo3\n' >"$DFH2/off/.ddev/config.yaml"
cat >"$DFH2/on-lib.sh" <<'STUB'
# 0.0.46a F2 stub: mode ON, unflagged — the flagged probe records that
# execution passed the mode gate (reached the pre-sudo gating).
ddev_devowned_enabled() { return 0; }
ddev_devowned_flagged() { : >> "$1/.opk-f2-flaggate"; return 1; }
STUB
cat >"$DFH2/off-lib.sh" <<'STUB'
# 0.0.46a F2 stub: mode OFF — the flagged probe must NEVER run (its
# marker file appearing means the mode gate was skipped or reordered).
ddev_devowned_enabled() { return 1; }
ddev_devowned_flagged() { : >> "$1/.opk-f2-flaggate"; return 1; }
STUB
check "devowned hook: mode on reaches the flag write gating (hermetic, 0.0.46a F2)" \
    env OPK_DDEV_HANDOVER_LIB="$DFH2/on-lib.sh" sh -c "cd \"\$2/on\" && . \"\$1\" && _opk_devowned_flag && test -f .opk-f2-flaggate" _ "$FUNC" "$DFH2"
check "devowned hook: mode off stops before the flag gate (hermetic, 0.0.46a F2)" \
    env OPK_DDEV_HANDOVER_LIB="$DFH2/off-lib.sh" sh -c "cd \"\$2/off\" && . \"\$1\" && _opk_devowned_flag && ! test -e .opk-f2-flaggate && ! grep -q '^disable_settings_management:' .ddev/config.yaml" _ "$FUNC" "$DFH2"
check_live "devowned hook: the lib path is stubbable via OPK_DDEV_HANDOVER_LIB (0.0.46a F2)" \
    "$FUNC" \
    -qF '_opk_dhl="${OPK_DDEV_HANDOVER_LIB:-/usr/local/lib/opencode-permissions-kit/sh/ddev-handover.sh}"'
rm -rf "$DFH" "$DFH2"

# --- 7d-3. reshare detection (issue #149, finding 2) ------------------------------
# Agent-side ddev runs (real binary, no hook) leave .ddev entries with the
# ACL mask capped below g+w — the dev's git pull then fails. Detection:
# ddev_reshare_needed <dir> <user> finds user-owned entries without
# group-write (pruned like the heal itself); status.sh surfaces it.
RN=$(mktemp -d)
mkdir -p "$RN/proj/.ddev/commands" "$RN/proj/.ddev/db_snapshots"
printf 'cfg\n' >"$RN/proj/.ddev/config.yaml"
printf 'cmd\n' >"$RN/proj/.ddev/commands/hostcmd"
printf 'snap\n' >"$RN/proj/.ddev/db_snapshots/db.sql.gz"
chmod 2775 "$RN/proj/.ddev" "$RN/proj/.ddev/commands"
chmod 664 "$RN/proj/.ddev/config.yaml" "$RN/proj/.ddev/commands/hostcmd"
chmod 755 "$RN/proj/.ddev/db_snapshots"
chmod 644 "$RN/proj/.ddev/db_snapshots/db.sql.gz"
RN_U=$(id -un)
check "reshare detect: conforming tree needs no heal" \
    sh -c ". \"\$1\" && ! ddev_reshare_needed \"\$2/proj/.ddev\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
chmod 644 "$RN/proj/.ddev/config.yaml"
check "reshare detect: capped opencode-owned file is detected" \
    sh -c ". \"\$1\" && ddev_reshare_needed \"\$2/proj/.ddev\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
chmod 664 "$RN/proj/.ddev/config.yaml"
chmod 755 "$RN/proj/.ddev/commands"
check "reshare detect: capped directory is detected" \
    sh -c ". \"\$1\" && ddev_reshare_needed \"\$2/proj/.ddev\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
chmod 2775 "$RN/proj/.ddev/commands"
check "reshare detect: pruned db_snapshots does not count (heal parity)" \
    sh -c ". \"\$1\" && ! ddev_reshare_needed \"\$2/proj/.ddev\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
# 0.0.46a F6: description corrected — this pins find's UNKNOWN-user
# error path. Since #912 the error lands in the predicate's side file;
# since the tri-state contract (#1099 b D1) that answers the SKIP
# verdict (rc 2 — the caller renders it as a counted row), not the
# clean verdict (rc 1) the pin title's "no findings" wording once
# meant. `!` accepts both, so the assertion holds either way; the
# live second-user exclusivity is real but would need root to
# construct and stays unpinned.
if (. "$HANDOVER" && ! ddev_reshare_needed "$RN/proj/.ddev" "opencode-no-such-user-424242" 2>/dev/null); then
    pass "reshare detect: unknown user answers the skip verdict (find -user error path; live second-user exclusivity needs root)"
else
    fail "reshare detect: unknown user unexpectedly answered drift (find -user error path; live second-user exclusivity needs root)"
fi
check "reshare detect: missing dir is a clean no-need" \
    sh -c ". \"\$1\" && ! ddev_reshare_needed \"\$2/does-not-exist\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
# --- #912 (the detector-probe false-clean class) -----------------------
# The probe suppressed find's stderr and read empty output as "no
# reshare needed", silently skipping the report for a tree the walk
# could not see (unreadable subtree, vanished mid-scan). A PATH stub
# failing ONLY on the fixture .ddev operand forces that death; the
# predicate's tri-state contract answers 2 = skipped with the cause in
# $_drn_note (the caller renders it as a counted row). The drift is
# planted first, so the control proves the same fixture still
# DETECTS with a healthy find (rc 0) — the stub arm's rc 2 is the
# skipped arm, not the healthy-no-drift arm (rc 1). mktemp-degradation
# twin: TMPDIR at a nonexistent dir — mktemp is the predicate's first
# temp, so the arm is reachable here.
chmod 644 "$RN/proj/.ddev/config.yaml"
_912_find="$(command -v find)"
RN912BIN=$(mktemp -d)
cat >"$RN912BIN/find" <<EOF
#!/bin/sh
[ "\$1" = "$RN/proj/.ddev" ] && { echo "find: '\$1': Permission denied" >&2; exit 1; }
exec "$_912_find" "\$@"
EOF
chmod +x "$RN912BIN/find"
_912_out="$(PATH="$RN912BIN:$PATH" sh -c '. "$1"
    _rc=0
    ddev_reshare_needed "$2/proj/.ddev" "$3" || _rc=$?
    printf "RC=%s NOTE=%s\n" "$_rc" "${_drn_note:-}"' \
    _ "$HANDOVER" "$RN" "$RN_U" 2>&1)" || true
if [ "$_912_out" = "RC=2 NOTE=group-write check skipped (find: '$RN/proj/.ddev': Permission denied)" ]; then
    pass "reshare detect: a dead find renders the skip verdict with its cause (#912)"
else
    fail "reshare detect: #912 skip verdict wrong (out=$_912_out)"
fi
check "reshare detect: the drifted fixture still detects with a healthy find (#912 control)" \
    sh -c ". \"\$1\" && ddev_reshare_needed \"\$2/proj/.ddev\" \"\$3\"" _ "$HANDOVER" "$RN" "$RN_U"
# (#1099 a A1) find accumulates errors across -quit: an unreadable entry
# walked BEFORE the match exits non-zero WITH the drift path on stdout.
# The capture guard must keep the printed hit (rc masked, capture
# untouched) — the drift row fires and the note stays silent, because
# the note is for the EMPTY (no-verdict) result only.
cat >"$RN912BIN/find" <<EOF
#!/bin/sh
if [ "\$1" = "$RN/proj/.ddev" ]; then
    printf '%s/proj/.ddev/config.yaml\n' "$RN"
    echo "find: '\$1/locked': Permission denied" >&2
    exit 1
fi
exec "$_912_find" "\$@"
EOF
chmod +x "$RN912BIN/find"
_912_out="$(PATH="$RN912BIN:$PATH" sh -c '. "$1"
    _rc=0
    ddev_reshare_needed "$2/proj/.ddev" "$3" || _rc=$?
    printf "RC=%s NOTE=%s\n" "$_rc" "${_drn_note:-}"' \
    _ "$HANDOVER" "$RN" "$RN_U" 2>&1)" || true
if [ "$_912_out" = "RC=0 NOTE=" ]; then
    pass "reshare detect: a printed hit survives a nonzero find rc (#1099 a A1)"
else
    fail "reshare detect: #1099 a A1 hit wiped (out=$_912_out)"
fi
# (#1099 b D2) the rc is the second discriminator in the handover too:
# a signal-killed find dies nonzero WITHOUT writing any stderr — the
# side file stays empty, no hit was printed, and the skip verdict (rc 2)
# must fire anyway (the pre-#1099-b shape read the empty side file as a
# clean no-verdict). The cause quotes the empty file (cosmetic empty
# parens, the fs-baseline residual's shape) — the verdict is the pin.
cat >"$RN912BIN/find" <<EOF
#!/bin/sh
[ "\$1" = "$RN/proj/.ddev" ] && exit 1
exec "$_912_find" "\$@"
EOF
chmod +x "$RN912BIN/find"
_912_out="$(PATH="$RN912BIN:$PATH" sh -c '. "$1"
    _rc=0
    ddev_reshare_needed "$2/proj/.ddev" "$3" || _rc=$?
    printf "RC=%s NOTE=%s\n" "$_rc" "${_drn_note:-}"' \
    _ "$HANDOVER" "$RN" "$RN_U" 2>&1)" || true
_912_line="$(printf '%s\n' "$_912_out" | grep -F 'RC=' | head -1)"
case "$_912_line" in
    "RC=2 NOTE=group-write check skipped ()")
        pass "reshare detect: a silent (no-stderr) find death renders the skip verdict (#1099 b D2)"
        ;;
    "")
        fail "reshare detect: #1099 b D2 silent-death marker missing (out=$_912_out)"
        ;;
    *)
        fail "reshare detect: #1099 b D2 silent-death verdict wrong (out=$_912_line)"
        ;;
esac
_912_out="$(TMPDIR="$RN912BIN/no-tmpdir" sh -c '. "$1"
    _rc=0
    ddev_reshare_needed "$2/proj/.ddev" "$3" || _rc=$?
    printf "RC=%s NOTE=%s\n" "$_rc" "${_drn_note:-}"' \
    _ "$HANDOVER" "$RN" "$RN_U" 2>&1)" || true
# mktemp's own diagnostic precedes the marker line in the merged
# capture — assert on the marker line, not the whole capture.
_912_line="$(printf '%s\n' "$_912_out" | grep -F 'RC=' | head -1)"
if [ "$_912_line" = "RC=2 NOTE=group-write check skipped (mktemp failed — is \$TMPDIR writable?)" ]; then
    pass "reshare detect: a failing mktemp renders its own skip verdict (#912)"
else
    fail "reshare detect: #912 mktemp verdict missing (out=$_912_out)"
fi
chmod 664 "$RN/proj/.ddev/config.yaml"
if live_src "$STATUS_CORE" | grep -q 'ddev_reshare_needed' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv_warn "ddev share"'; then
    pass "reshare detect: status.sh wires ddev_reshare_needed per project root"
else
    fail "reshare detect: status.sh wires ddev_reshare_needed per project root"
fi
check_live "reshare detect: status.sh prints the opk ensure-shared one-command fix (issue #159)" \
    "$STATUS_CORE" \
    -qF 'opk ensure-shared \"<project>/.ddev\"'
# (#942) the share fix hint is a paste-me command: the path part is the
# "<project>/.ddev" placeholder — the scan-derived name is only
# control-byte-stripped, so a planted quote/backtick/$ byte breaks the
# printed quotes, and the pasted ensure-shared command does the sudo
# hop itself. Count + absence mirror the #925 D4 source discipline.
_n_942="$(live_src "$STATUS_CORE" | grep -cF 'opk ensure-shared \"<project>/.ddev\"' || true)"
[ "$_n_942" -eq 1 ] &&
    pass "share fix hint placeholder count is 1 (#942)" ||
    fail "share fix hint placeholder drifted (got $_n_942 of 1) (#942)"
check_absent "no share fix hint interpolates the scan-derived path anymore (#942)" \
    "$STATUS_CORE" -qF 'opk ensure-shared \"$_st_dkey\"'
check "reshare detect: status.sh fix line is the short form only (no raw helper call)" \
    sh -c "! grep -q -- '--opk-ensure-shared' \"\$1\" && ! grep -q -- '--opk-ensure-shared' \"\$2\"" _ "$STATUS" "$STATUS_CORE"
if live_src "$STATUS_CORE" |
    grep -qF '_st_dhl="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/ddev-handover.sh"' &&
    live_src "$STATUS_CORE" | grep -qF '[ -f "$_st_dhl" ] && [ -r "$_st_dhl" ] || _st_dhl="$LIBDIR/sh/ddev-handover.sh"'; then
    pass "reshare detect: status.sh resolves the lib checkout-first (0.0.46a F4; rides the entry's ST_CALL_DIR anchor #405)"
else
    fail "reshare detect: status.sh resolves the lib checkout-first (0.0.46a F4; rides the entry's ST_CALL_DIR anchor #405)"
fi
check "reshare detect: status fix names 'any ddev command' — every invocation heals (0.0.46a F7 wording inverted by issue #279)" \
    sh -c "grep -q 'any ddev command in this project' \"\$1\" && ! grep -q 'tree-creating ddev command (config/get/start/restart' \"\$1\" && ! grep -q 'tree-creating ddev command (config/get/start/restart' \"\$2\"" _ "$STATUS_CORE" "$STATUS"
check "reshare detect: warn line names the general cause, not only agent runs (issue #279)" \
    sh -c "grep -q 'group-write missing (a ddev run without the following heal)' \"\$1\" && ! grep -q 'agent-side ddev run' \"\$1\" && ! grep -q 'agent-side ddev run' \"\$2\"" _ "$STATUS_CORE" "$STATUS"
rm -rf "$RN"

# --- 7d-4. version-probe neutrality (issue #279) ----------------------------------
# through ddev 1.25.5, ddev chmodded .ddev/commands/** to 0755 on every
# IN-PROJECT invocation (--version included — the command-list walk runs
# in init(); ddev 1.25.6 keeps group-write). The kit's
# version probes (status.sh, update.sh) call bin/ddev-as-opencode
# --version with the CALLER's cwd; from a project directory that re-broke
# the tree a heal had just fixed. The helper therefore execs --version
# from the agent home — pinned functionally: a PATH-stub ddev records
# the cwd it was exec'd with, the pin asserts it is the agent home
# (getent-derived, exactly how the helper computes it), not the project
# dir. The cd is best-effort by design (a failed cd keeps the inherited
# cwd so the probe still runs); that arm stays comment-level — forcing
# it would need a home-less passwd entry, outside the unit sandbox
# (pin-cost budget).
VN=$(mktemp -d)
mkdir -p "$VN/proj/.ddev/commands/host" "$VN/bin"
printf 'cmd\n' >"$VN/proj/.ddev/commands/host/hostcmd"
printf 'OPENCODE_USER=%s\n' "$(id -un)" >"$VN/install.conf"
cat >"$VN/bin/ddev" <<'STUB'
#!/bin/sh
# 279 stub: record the process cwd the real ddev would run with — that
# cwd decides whether ddev's command walk chmods the project's files
# (through ddev 1.25.5; 1.25.6 keeps group-write on command files).
printf 'cwd=%s args=%s\n' "$PWD" "$*" >>"$VN_MARKER"
echo "ddev version v9.9.9"
STUB
chmod 755 "$VN/bin/ddev"
VN_MARKER="$VN/marker" OPK_INSTALL_CONF="$VN/install.conf" PATH="$VN/bin:$PATH" \
    sh -c 'cd "$1/proj" && "$2" --version >/dev/null 2>&1' _ "$VN" "$HELPER"
VN_CWD=$(sed -n 's/^cwd=\(.*\) args=--version$/\1/p' "$VN/marker" 2>/dev/null)
check "version probe: --version execs ddev from the agent home, not the project (issue #279)" \
    sh -c "[ -n \"\$1\" ] && [ \"\$1\" = \"\$2\" ]" _ "$VN_CWD" "$(getent passwd "$(id -un)" | cut -d: -f6)"
check_live "version probe: the neutral cd is gated on --version alone (other args keep the cwd)" \
    "$HELPER" \
    -qF '[ "$#" -eq 1 ] && [ "$1" = "--version" ]'
rm -rf "$VN"

# --- 7d-5. round-a fix-wave pins (pr-309 a: M1+S1+Q1, M2, Q3, M3, M4, S3) ---------
# The a(review) findings, fixed in the a(fix) wave — each fix carries its
# pin; the deliberate not-dones (M3 suggestion texts, S2, Q2) carry their
# dispositions in round b's comment instead.
E2ELIB="$SCRIPT_DIR/../e2e/lib.sh"
check "fix a M1: status tier-1 probe runs ddev from / — no caller cwd" \
    sh -c 'grep -qF "(cd / && \"\$_st_bin\" --version)" "$1" && ! grep -qF "[ -n \"\$_st_bin\" ] && _st_ver=" "$2" && ! grep -qF "[ -n \"\$_st_bin\" ] && _st_ver=" "$3"' _ "$STATUS_CORE" "$STATUS" "$STATUS_CORE"
# e2e_cleanup body, comment-stripped once (#387 a a1): the presence arm
# and the NR anchors below must not ride comment lines — the body
# carries a ~10-line comment block around the dump gate, one comment
# naming e2e_dump_container would anchor the pin and hide motion of
# the live call. e2e_finish likewise (#387 b b1): the negative arm
# must not false-FAIL on a prose mention of the dump in its comments.
_ecl_str="$(extract_func "$E2ELIB" e2e_cleanup | sed 's/^[[:space:]]*#.*$//')"
_efn_str="$(extract_func "$E2ELIB" e2e_finish | sed 's/^[[:space:]]*#.*$//')"
check "fix a M2: e2e dump hooked in e2e_cleanup (every exit path), not e2e_finish" \
    sh -c "test -n \"\$1\" && test -n \"\$2\" && printf '%s\n' \"\$1\" | grep -q e2e_dump_container && ! printf '%s\n' \"\$2\" | grep -q e2e_dump_container" _ "$_ecl_str" "$_efn_str"
if printf '%s\n' "$_ecl_str" |
    awk '/e2e_dump_container/{if (d == 0) d = NR} /^[[:space:]]*docker rm -f/{if (r == 0) r = NR} END{exit !(d > 0 && r > 0 && d < r)}'; then
    pass "fix a M2: the dump precedes the cleanup rm (evidence before destruction)"
else
    fail "fix a M2: the dump precedes the cleanup rm (evidence before destruction)"
fi
# _e2e_dump_strip body, comment-stripped (#387 c c1 / d d1 — the whole
# block greps stripped streams; the raw shape stays in the deferred family)
_eds_str="$(extract_func "$E2ELIB" _e2e_dump_strip | sed 's/^[[:space:]]*#.*$//')"
if printf '%s\n' "$_eds_str" | grep -q -- '-type l -delete'; then
    pass "fix a S3: symlinks stripped from the dump (docker cp preserves them)"
else
    fail "fix a S3: symlinks stripped from the dump (docker cp preserves them)"
fi
check "fix a Q3: install.sh probes the ddev version subcommand from /" \
    sh -c 'grep -q "env HOME=\"\$DEV_HOME\" sh -c .cd / && exec" "$1" && ! grep -q "\"\$DDEV_BIN_DEV\" version" "$1"' _ "$INSTALL_CORE"
check "fix a M3: config.sh probes the ddev version from /" \
    sh -c 'grep -qF "(cd / && \"\$_cand_bin\" version)" "$1" && ! grep -qF "\"\$_cand_bin\" version 2>/dev/null" "$1"' _ "$CONFIG"
check "fix a M4: opk usage tells the generalized story, not 'agent-side'" \
    sh -c "grep -q 'a .ddev tree a' \"\$1\" && ! grep -q 'agent-side ddev run' \"\$1\"" _ "$KIT"

# --- 7d-6. round-b fix-wave pins (pr-309 b: M2, M3, M4, S3, S1, M1-rider) ---------
# The b(review) findings, fixed in the b(fix) wave. Class sweep evidence
# lives in the b(fix) commit message: every non-root `sudo -u ... ddev`
# shape in files/ now runs through a neutral-cwd choke point (helper,
# handover runner, migrate runner/imports) or is root-only and inert
# (verified round b: root never walks on any 1.25.x).
HANDOVERSH="$FILES/opencode-permissions-kit-lib/sh/ddev-handover.sh"
MIGRATESH="$FILES/opencode-permissions-kit-lib/sh/ddev-migrate.sh"
if live_src "$HANDOVERSH" | awk '/^_ddev_handover_run_as\(\)/,/^}/' | grep -qF "sh -c 'cd / && exec"; then
    pass "fix b M2: handover runner hops through a neutral cwd"
else
    fail "fix b M2: handover runner hops through a neutral cwd"
fi
if live_src "$MIGRATESH" | awk '/^_ddev_migrate_run_as\(\)/,/^}/' | grep -qF "sh -c 'cd / && exec"; then
    pass "fix b M3: migrate runner hops through a neutral cwd"
else
    fail "fix b M3: migrate runner hops through a neutral cwd"
fi
# handover gate arm (issue #1278): a getent SHELL FUNCTION is a
# bare-name non-verdict the health gate refuses — the hop is denied
# before the by-name exec and the row names the cause (the test
# override path never sees it: tests replace the runner wholesale).
_dhr_gate_rc=0
_dhr_gate_out="$(sh -c '
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    . "$1"
    _ddev_handover_run_as someuser ddev --version
' _ "$HANDOVERSH" 2>&1)" || _dhr_gate_rc=$?
if [ "$_dhr_gate_rc" -eq 1 ] &&
    printf '%s' "$_dhr_gate_out" | grep -qF "getent is required but not installed" &&
    ! printf '%s' "$_dhr_gate_out" | grep -qF "planted-answer"; then
    pass "handover runner: bare-name getent refuses the hop, the function never answers (#1278)"
else
    fail "handover runner gate arm drifted (rc=$_dhr_gate_rc out=$_dhr_gate_out) (#1278)"
fi
check_live "handover runner getent health gate: only an absolute hit feeds the probe (#1278)" \
    "$HANDOVERSH" -Fq '/*) [ -x "$_dhr_gbin" ] && _dhr_gok=1 ;;'
# Comment-strip rider (#261, the #244 g W1 class — pr-00320 b F1):
# commented-out invocations stop counting; full-line comments only
# (#244 h W6 residual). The combined pattern is the old pipeline's
# accept set (both terms on one line): the two live imports.
_m3i_n="$(live_src "$MIGRATESH" | grep -c 'cd / && exec.*migrate-import' || true)"
check "fix b M3: both inline import invocations hop through a neutral cwd (import sites: $_m3i_n of 2)" \
    [ "$_m3i_n" = 2 ]
check "fix b M1: install.sh root probe from / (consistency)" \
    sh -c 'grep -qF "(cd / && \"\$DDEV_BIN\" version)" "$1" && ! grep -qF "\"\$DDEV_BIN\" version 2>/dev/null" "$1"' _ "$INSTALL_CORE"
check "fix b M1: update.sh root fallback probe from / (consistency)" \
    sh -c 'grep -qF "(cd / && \"\$_ddev_bin\" --version)" "$1" && ! grep -qF "\"\$_ddev_bin\" --version 2>/dev/null" "$1" && ! grep -qF "\"\$_ddev_bin\" --version 2>/dev/null" "$2"' _ "$UPDATE_CORE" "$UPDATE"
if printf '%s\n' "$_ecl_str" | grep -qF '_ecc_rc=$?' &&
    printf '%s\n' "$_ecl_str" | grep -qF '"$_ecc_rc" -ne 0'; then
    pass "fix b M4/S3: dump gate sees the exit status, not only counted failures"
else
    fail "fix b M4/S3: dump gate sees the exit status, not only counted failures"
fi
if printf '%s\n' "$_ecl_str" |
    awk '/e2e_dump_container/{if (d == 0) d = NR} /E2E_KEEP.*keeping container/{if (k == 0) k = NR} END{exit !(d > 0 && k > 0 && d < k)}'; then
    pass "fix b M4: dump fires before the keep branches (red --debug runs get evidence)"
else
    fail "fix b M4: dump fires before the keep branches (red --debug runs get evidence)"
fi
if printf '%s\n' "$_ecl_str" | grep -qF '[ "${E2E_KEEP:-0}" != "1" ]'; then
    pass "fix b M4: E2E_KEEP stays dump-free by design"
else
    fail "fix b M4: E2E_KEEP stays dump-free by design"
fi
if printf '%s\n' "$_eds_str" | grep -q 'symlinks stripped' &&
    printf '%s\n' "$_eds_str" | grep -q 'strip failed'; then
    pass "fix b S1: strip notice is conditional — success and failure arms both named"
else
    fail "fix b S1: strip notice is conditional — success and failure arms both named"
fi
# Functional L1 pin for the strip failure path (find untraversable subdir):
# extract _e2e_dump_strip, run it against a scratch dump with a 000-dir and
# a surviving symlink — the WARNING arm must fire and the link must survive.
# c-L3 (pr-309 c): root-guarded fixture — root traverses chmod-000 via
# CAP_DAC_OVERRIDE, the strip would succeed and the pin red spuriously.
# Unit suites are user-run by policy; the skip is disclosed, never hidden.
if [ "$(id -u)" = "0" ]; then
    echo "  note: fix-b-S1 functional pin skipped under root (find traverses chmod-000)"
else
    BS1=$(mktemp -d)
    mkdir -p "$BS1/tmp/locked" "$BS1/bin"
    # Link targets are suite scratch (#1252, was /etc/passwd): the strip
    # deletes links by type (find -type l -delete), never by target — a
    # foreign target was fixture noise, a real-tree reference for free.
    printf 'x\n' >"$BS1/tmp/link-target"
    ln -s "$BS1/tmp/link-target" "$BS1/tmp/locked/planted-link"
    ln -s "$BS1/tmp/link-target" "$BS1/tmp/top-link"
    printf 'x\n' >"$BS1/tmp/file.txt"
    chmod 000 "$BS1/tmp/locked"
    # The find/echo stub-bin links are the controlled-PATH sanctioned
    # idiom (tests/AGENTS.md: a scratch bin with symlinks to the block's
    # few externals — the real probe keeps executing; #1252 disposition:
    # spelling kept, the drive executes through the links and never
    # asserts through them).
    ln -s /usr/bin/find "$BS1/bin/find"
    ln -s /usr/bin/echo "$BS1/bin/echo"
    BS1_OUT=$(extract_func "$E2ELIB" _e2e_dump_strip >"$BS1/fn.sh" && cd "$BS1" && PATH="$BS1/bin:$PATH" sh -c '. ./fn.sh 2>/dev/null; _e2e_dump_strip "$1"' sh "$BS1/tmp" 2>/dev/null)
    # find -delete still removes the top-level links it can reach (order is
    # directory-dependent) — the honest survival assertion is the link INSIDE
    # the untraversable dir; re-chmod first so test -L can see it again.
    chmod 755 "$BS1/tmp/locked"
    check "fix b S1: partial strip warns and never claims clean (functional, L1)" \
        sh -c "printf '%s\n' \"\$1\" | grep -q 'strip failed' && ! printf '%s\n' \"\$1\" | grep -q 'symlinks stripped)' && test -L \"\$2/tmp/locked/planted-link\"" _ "$BS1_OUT" "$BS1"
    rm -rf "$BS1"
fi

# --- 7d-7. round-c fix-wave pins (pr-309 c: M1, S1, L1, L2) ------------------------
# The c(review) findings, fixed in the c(fix) wave; the class sweep with
# variable-indirection resolution is recorded in the c(fix) commit message.
HOSTSSH="$FILES/opencode-permissions-kit-lib/sh/ddev-hosts.sh"
if live_src "$HOSTSSH" | awk '/^_dha_hostname\(\)/,/^}/' | grep -qF "sh -c 'cd / && exec" &&
    live_src "$HOSTSSH" | awk '/^_dha_hostname\(\)/,/^}/' | grep -qF '(cd / && "$dha_bin" hostname'; then
    pass "fix c M1: ddev-hosts helper hops through a neutral cwd (sudo + direct arms)"
else
    fail "fix c M1: ddev-hosts helper hops through a neutral cwd (sudo + direct arms)"
fi
# Comment-strip rider (#261, the #244 g W1 class — pr-00320 c F1):
# a commented-out twin invocation stops counting; full-line comments
# only (#244 h W6 residual).
_dha_n="$(live_src "$HOSTSSH" | grep -cF '"$dha_bin" hostname' || true)"
check "fix c M1: no bare ddev-hosts invocation remains outside the helper (invocation sites: $_dha_n of 2)" \
    [ "$_dha_n" = 2 ]
if live_src "$MIGRATESH" | grep -qF 'dm_dir="$PWD/$dm_dir"' &&
    live_src "$MIGRATESH" | grep -qF 'case "$dm_dir" in'; then
    pass "fix c S1: ddev-migrate absolutizes a relative dump-dir"
else
    fail "fix c S1: ddev-migrate absolutizes a relative dump-dir"
fi
# round a B1: || true keeps the one-red-row failure path under set -e
# (a failed strip streams empty content; the child's -n probes red the
# check) instead of aborting the whole suite at the assignment.
_dv_m1_src=$(live_src "$MIGRATESH") || true
check "fix d M1: empty-dir refusal precedes the absolutization (guard hoisted)" \
    sh -c 'g=$(printf "%s\n" "$1" | grep -nF "[ -n \"\$dm_dir\" ] ||" | head -1 | cut -d: -f1);
        c=$(printf "%s\n" "$1" | grep -nF "case \"\$dm_dir\" in" | head -1 | cut -d: -f1);
        test -n "$g" && test -n "$c" && test "$g" -lt "$c"' _ "$_dv_m1_src"
if live_src "$E2ELIB" | awk '/^e2e_dump_container\(\)/,/^}/' | grep -vE '^[[:space:]]*#' |
    awk '/E2E_CONTAINER/{if (g == 0) g = NR} /mkdir -p/{if (m == 0) m = NR} END{exit !(g > 0 && m > 0 && g < m)}'; then
    pass "fix c L1: container guard precedes the dumps mkdir"
else
    fail "fix c L1: container guard precedes the dumps mkdir"
fi
if live_src "$E2ELIB" | awk '/^e2e_cleanup\(\)/,/^}/' | grep -vE '^[[:space:]]*#' | grep -n . | sed -n '2p' |
    grep -qF '_ecc_rc=$?'; then
    pass "fix c L2: the rc capture is the FIRST statement of the trap handler"
else
    fail "fix c L2: the rc capture is the FIRST statement of the trap handler"
fi

# --- 7e. dev-owned mode (internal/records/ddev-dev-owned-projects.md) ------------------
# Mode on: the scan writes disable_settings_management: true; a FLAGGED
# project (mode-written or repo-committed) keeps settings dirs + root as
# the developer's (handback), unflagged projects keep the handover.
# Functional as the CURRENT user (oc-user == dev-user == tester), so the
# observable differences are the MODE (2755 handover vs 2775 handback),
# the flag line in .ddev/config.yaml, and the echo output.
DWORK=$(mktemp -d)

# flag writer: inserts iff absent, idempotent, comment on its own lines
mkdir -p "$DWORK/fw/.ddev"
printf 'name: fw\ntype: typo3\n' >"$DWORK/fw/.ddev/config.yaml"
check "flag writer: writes the key when absent" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null && grep -qx 'disable_settings_management: true' \"\$2/.ddev/config.yaml\"" _ "$HANDOVER" "$DWORK/fw"
check "flag writer: idempotent (no duplicate key)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; [ \"\$(grep -c '^disable_settings_management:' \"\$2/.ddev/config.yaml\")\" = 1 ]" _ "$HANDOVER" "$DWORK/fw"
# pre-existing explicit false stays untouched (repo decided otherwise)
mkdir -p "$DWORK/fw2/.ddev"
printf 'name: fw2\ndisable_settings_management: false\n' >"$DWORK/fw2/.ddev/config.yaml"
check "flag writer: pre-existing key (false) left untouched" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; grep -qx 'disable_settings_management: false' \"\$2/.ddev/config.yaml\" && [ \"\$(grep -c '^disable_settings_management:' \"\$2/.ddev/config.yaml\")\" = 1 ]" _ "$HANDOVER" "$DWORK/fw2"
# missing config.yaml: silent no-op
mkdir -p "$DWORK/fw3/.ddev"
check "flag writer: missing config.yaml is a no-op" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" && test ! -f \"\$2/.ddev/config.yaml\"" _ "$HANDOVER" "$DWORK/fw3"
# no trailing newline: the inserted key must still land on its own line
mkdir -p "$DWORK/fw4/.ddev"
printf 'name: fw4' >"$DWORK/fw4/.ddev/config.yaml"
check "flag writer: survives a file without trailing newline" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null && grep -qx 'disable_settings_management: true' \"\$2/.ddev/config.yaml\"" _ "$HANDOVER" "$DWORK/fw4"

# insertion point (issue #28): below corepack_enable, below type: as
# fallback, at the top as last resort — never appended after ddev's
# trailing comment block. Blank line before and after, never doubled.
mkdir -p "$DWORK/fw5/.ddev"
printf 'name: fw5\ntype: typo3\ncorepack_enable: false\n\n# Key features of DDEV config.yaml:\n# name: <projectname>\n' >"$DWORK/fw5/.ddev/config.yaml"
check "flag writer: inserts after corepack_enable (issue #28)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; _a=\$(grep -n '^corepack_enable:' \"\$2/.ddev/config.yaml\" | cut -d: -f1); _b=\$(grep -n '^disable_settings_management: true' \"\$2/.ddev/config.yaml\" | cut -d: -f1); [ \"\$((_b - _a))\" = 4 ]" _ "$HANDOVER" "$DWORK/fw5"
check "flag writer: blank line after the inserted block (no doubling)" \
    sh -c "[ \"\$(grep -c '^\$' \"\$1/.ddev/config.yaml\")\" = 2 ]" _ "$DWORK/fw5"
mkdir -p "$DWORK/fw6/.ddev"
printf 'name: fw6\ntype: typo3\ndocroot: public\n' >"$DWORK/fw6/.ddev/config.yaml"
check "flag writer: type fallback when corepack_enable is absent (issue #28)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; _a=\$(grep -n '^type:' \"\$2/.ddev/config.yaml\" | cut -d: -f1); _b=\$(grep -n '^disable_settings_management: true' \"\$2/.ddev/config.yaml\" | cut -d: -f1); [ \"\$((_b - _a))\" = 4 ]" _ "$HANDOVER" "$DWORK/fw6"
mkdir -p "$DWORK/fw7/.ddev"
printf 'webimage: config.yaml\nhooks:\n  post-start:\n    - exec: \"ls\"\n' >"$DWORK/fw7/.ddev/config.yaml"
check "flag writer: no anchor key at all -> top of the file (issue #28)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; [ \"\$(grep -n '^disable_settings_management: true' \"\$2/.ddev/config.yaml\" | cut -d: -f1)\" = 3 ] && [ \"\$(grep -c '^\$' \"\$2/.ddev/config.yaml\")\" = 1 ]" _ "$HANDOVER" "$DWORK/fw7"

# Quoted type key (issue #843, sibling sweep): the anchor greps admit
# the quoted-key shapes, and the awk anchor must recognize the line its
# grep selected — a grep-only admission would leave the block silently
# UNWRITTEN (the awk `$0 ~` never matching means no insert at all).
# Fixture named fwq (pr-00868 a Q4): the pre-existing D6 pin below owns
# fw8 — one fixture per scenario keeps the family unambiguous.
mkdir -p "$DWORK/fwq/.ddev"
printf 'name: fwq\n"type": typo3\ndocroot: public\n' >"$DWORK/fwq/.ddev/config.yaml"
check "flag writer: quoted type key takes the type fallback anchor (#843)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; _a=\$(grep -n '^\"type\":' \"\$2/.ddev/config.yaml\" | cut -d: -f1); _b=\$(grep -n '^disable_settings_management: true' \"\$2/.ddev/config.yaml\" | cut -d: -f1); [ \"\$((_b - _a))\" = 4 ]" _ "$HANDOVER" "$DWORK/fwq"
# Space-before-colon anchor (pr-00868 a W3): the anchors admit the
# `key :` spelling the readers resolve — the insert lands below the
# anchor line, not at the top of the file.
mkdir -p "$DWORK/fws/.ddev"
printf 'name: fws\ntype : typo3\ndocroot: public\n' >"$DWORK/fws/.ddev/config.yaml"
check "flag writer: space-before-colon type key takes the type fallback anchor (#868 a W3)" \
    sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\" >/dev/null; _a=\$(grep -n '^type :' \"\$2/.ddev/config.yaml\" | cut -d: -f1); _b=\$(grep -n '^disable_settings_management: true' \"\$2/.ddev/config.yaml\" | cut -d: -f1); [ \"\$((_b - _a))\" = 4 ]" _ "$HANDOVER" "$DWORK/fws"

# 0.0.46a F1 reworked by #568 a D6: with the atomic temp+mv swap a
# read-only config.yaml no longer blocks the write — the file mode
# never protected against replacement (the writable .ddev dir governs
# the directory entry), and the old failure here was an artifact of
# the truncate-write mechanics. The write succeeds now, restoring
# owner and mode (plus group-write). The loud-failure contract lives
# on in the mktemp arm below (F1B) and the stubbed-tool legs (F6): a
# write that cannot swap must still announce itself, never lie, never
# stay silent.
mkdir -p "$DWORK/f1a/.ddev"
printf 'name: f1a\ntype: typo3\n' >"$DWORK/f1a/.ddev/config.yaml"
chmod 444 "$DWORK/f1a/.ddev/config.yaml"
F1A_RC=0
F1A_OUT=$(sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/f1a" 2>&1) || F1A_RC=$?
check "flag writer: read-only config.yaml is replaced atomically, owner+mode restored (#568 a D6)" \
    sh -c "[ \"\$2\" = 0 ] && printf '%s\n' \"\$1\" | grep -q 'flag written' && grep -qx 'disable_settings_management: true' \"\$3/.ddev/config.yaml\" && [ \"\$(stat -c %a \"\$3/.ddev/config.yaml\")\" = 464 ]" _ "$F1A_OUT" "$F1A_RC" "$DWORK/f1a"
if printf '%s\n' "$F1A_OUT" | grep -q 'ownership changed to the running user'; then
    fail "flag writer: runner-owned original must not carry the flip note (#568 a D6)"
else
    pass "flag writer: runner-owned original carries no flip note (#568 a D6)"
fi
chmod 644 "$DWORK/f1a/.ddev/config.yaml"
mkdir -p "$DWORK/f1b/.ddev"
printf 'name: f1b\ntype: typo3\n' >"$DWORK/f1b/.ddev/config.yaml"
chmod 555 "$DWORK/f1b/.ddev"
F1B_RC=0
F1B_OUT=$(sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/f1b" 2>&1) || F1B_RC=$?
check "flag writer: unwritable .ddev dir warns (mktemp branch, 0.0.46a F1)" \
    sh -c "[ \"\$2\" = 0 ] && printf '%s\n' \"\$1\" | grep -q 'not writable (mktemp failed)' && ! printf '%s\n' \"\$1\" | grep -q 'flag written'" _ "$F1B_OUT" "$F1B_RC"
chmod 755 "$DWORK/f1b/.ddev"

# --- 5f. atomic flag write (#568 a D6): sibling temp + mv ------------------
# The old temp + `cat >` truncate-write could lose the tail of the
# committed config.yaml on a mid-write failure, and the retry's grep
# gate then baked the truncation in; an interrupt between mktemp and
# cleanup stranded a root-owned config.yaml.opk.* temp in the
# agent-writable .ddev. The swap is atomic now, owner/mode ride on
# the temp explicitly, the temp registers for interrupt cleanup.
check_absent "atomic flag write: no truncate-write left (#568 a D6)" \
    "$HANDOVER" -qF 'cat "$ddf_tmp" >"$ddf_cfg"'
check_live "atomic flag write: the swap is a sibling mv (#568 a D6)" \
    "$HANDOVER" -qF 'mv -f "$ddf_tmp" "$ddf_cfg"'
check_live "atomic flag write: the ownership flip is disclosed (#568 a D6)" \
    "$HANDOVER" -qF 'ownership changed to the running user'
check_live "atomic flag write: the temp registers for interrupt cleanup (#568 a D6)" \
    "$HANDOVER" -qF '_tmp_track "$ddf_tmp"'
check_live "atomic flag write: owner:group:mode captured from the original (#568 a D6)" \
    "$HANDOVER" -qF 'stat -c '"'"'%u:%g:%a'"'"' "$ddf_cfg"'
mkdir -p "$DWORK/fw8/.ddev"
printf 'name: fw8\ntype: typo3\n' >"$DWORK/fw8/.ddev/config.yaml"
D6OUT=$(sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/fw8" 2>&1)
check "atomic flag write: flag written through the swap" \
    sh -c "grep -qx 'disable_settings_management: true' \"\$1/.ddev/config.yaml\"" _ "$DWORK/fw8"
check "atomic flag write: no stranded config.yaml.opk.* temp" \
    sh -c "[ -z \"\$(find \"\$1/.ddev\" -name 'config.yaml.opk.*' -print -quit)\" ]" _ "$DWORK/fw8"
if printf '%s\n' "$D6OUT" | grep -q 'ownership changed to the running user'; then
    fail "atomic flag write: runner-owned original must not carry the flip note (#568 a D6)"
else
    pass "atomic flag write: runner-owned original carries no flip note (#568 a D6)"
fi
# mode rides on the temp: a 0600 original comes back as 0620 (captured
# mode plus group-write — the group had no read bit, exactly the old
# cat + chmod g+w outcome), owner unchanged — the old cat kept the
# inode for free; the swap must not lose the bits on the way.
mkdir -p "$DWORK/fw9/.ddev"
printf 'name: fw9\ntype: typo3\n' >"$DWORK/fw9/.ddev/config.yaml"
chmod 600 "$DWORK/fw9/.ddev/config.yaml"
sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/fw9" >/dev/null 2>&1
check "atomic flag write: mode restored + group-write via the temp (0600 -> 0620)" \
    sh -c "[ \"\$(stat -c %a \"\$1/.ddev/config.yaml\")\" = 620 ] && [ \"\$(stat -c %U \"\$1/.ddev/config.yaml\")\" = \"\$(id -un)\" ]" _ "$DWORK/fw9"
# The refusal arms execute against stubbed tools (a scratch bin first
# in PATH): each arm announces itself with its OWN cause, leaves the
# original untouched and takes the temp with it — the old cat-failure
# mode (possible truncation, baked in by the retry's grep gate) is
# structurally gone.
for _d6_t in mv chmod stat awk; do
    mkdir -p "$DWORK/f6-$_d6_t/.ddev" "$DWORK/f6stub-$_d6_t"
    printf '#!/bin/sh\nexit 1\n' >"$DWORK/f6stub-$_d6_t/$_d6_t"
    chmod +x "$DWORK/f6stub-$_d6_t/$_d6_t"
    printf 'name: f6\ntype: typo3\n' >"$DWORK/f6-$_d6_t/.ddev/config.yaml"
    _d6_out=$(PATH="$DWORK/f6stub-$_d6_t:$PATH" sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/f6-$_d6_t" 2>&1) || true
    printf '%s\n' "$_d6_out" >"$DWORK/f6-$_d6_t.out"
    case "$_d6_t" in
        mv) _d6_cause='original untouched' ;;
        chmod) _d6_cause='cannot stage the mode' ;;
        stat) _d6_cause='cannot stat the committed config' ;;
        awk) _d6_cause='could not stage the new content' ;;
    esac
    check "atomic flag write: stub $_d6_t — announces its own cause" \
        sh -c "printf '%s\n' \"\$1\" | grep -q 'dev-owned flag write to .* failed' && printf '%s\n' \"\$1\" | grep -qF \"\$2\" && ! printf '%s\n' \"\$1\" | grep -q 'flag written'" _ "$_d6_out" "$_d6_cause"
    check "atomic flag write: stub $_d6_t — the original is untouched, no flag" \
        sh -c "! grep -q disable_settings_management \"\$1/.ddev/config.yaml\"" _ "$DWORK/f6-$_d6_t"
    check "atomic flag write: stub $_d6_t — no stranded temp" \
        sh -c "[ -z \"\$(find \"\$1/.ddev\" -name 'config.yaml.opk.*' -print -quit)\" ]" _ "$DWORK/f6-$_d6_t"
    check "atomic flag write: stub $_d6_t — retry hint names the explicit paths (0.0.46b W2)" \
        sh -c "printf '%s\n' \"\$1\" | grep -q 'sudo opk config handover' && printf '%s\n' \"\$1\" | grep -q 'opk update --refresh' && ! printf '%s\n' \"\$1\" | grep -q 'flag NOT'" _ "$_d6_out"
done
# The retry hints carry the <project-path> PLACEHOLDER, never the
# interpolated project path (#925 D4, the #824 D4 placeholder rule; the
# ddev-migrate.sh manifest-field rule is the same discipline): the path
# is agent-plantable and a quote byte in it breaks the printed quotes —
# the pasted line then executes the planted fragment in the root shell.
# The 0.0.46c C1 path-ful shape survives as the quoted placeholder (a
# verbatim paste still fails loud, never usage-dead); the operator
# copies the path from the same row's scrubbed display.
check "atomic flag write: mv-failure retry hint carries the placeholder (#925 D4)" \
    sh -c "grep -qF 'sudo opk config handover \"<project-path>\"' \"\$1\"" _ "$DWORK/f6-mv.out"
check "atomic flag write: mv-failure retry hint interpolates no path (#925 D4)" \
    sh -c '! grep -qF "handover \"$2" "$1"' _ "$DWORK/f6-mv.out" "$DWORK/f6-mv"

# #925 D4+D7 executed drive: a hostile project-dir name (planted ESC
# bytes + a planted quote/`touch` fragment) through the mv-failure arm.
# The hint renders the placeholder with none of the hostile bytes in the
# pasted command, the display row renders the path SCRUBBED (the ESC run
# collapses to '?', no raw ESC byte anywhere — legible enough to copy),
# and the planted fragment never executes (marker-file proof — the
# conventions' payload-attempt discipline). The drive runs with the cwd
# INSIDE the hostile project so a paste-execution would create its
# marker there deterministically. The name also carries an embedded LF
# MID-name (round a A1: the scrub's sed legs can never match the record
# separator — the tr leg must collapse it like every control byte; a
# TRAILING LF would be capture-stripped and the leg could never red).
_d925_esc=$(printf '\033')
_d925_lf=$(printf '\nx')
_d925_lf=${_d925_lf%x}
_d925_name="p${_d925_esc}[31m\"; touch${_d925_lf} PWNED925; #"
mkdir -p "$DWORK/f925stub" "$DWORK/f925/$_d925_name/.ddev"
printf '#!/bin/sh\nexit 1\n' >"$DWORK/f925stub/mv"
chmod +x "$DWORK/f925stub/mv"
printf 'name: d925\ntype: typo3\n' >"$DWORK/f925/$_d925_name/.ddev/config.yaml"
_d925_out=$(cd "$DWORK/f925/$_d925_name" && PATH="$DWORK/f925stub:$PATH" \
    sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$DWORK/f925/$_d925_name" 2>&1) || true
if printf '%s\n' "$_d925_out" | grep -qF 'sudo opk config handover "<project-path>"' &&
    ! printf '%s\n' "$_d925_out" | grep -qF "handover \"$DWORK" &&
    ! printf '%s\n' "$_d925_out" | LC_ALL=C grep -q "$_d925_esc" &&
    # no-LF leg via parameter expansion, not grep: a bare-LF grep PATTERN
    # is alternation-split by GNU grep into empty alternants that match
    # anything — and the -F spelling is equally broken (measured rc 0 on
    # LF-free input, round b B1). The expansion reds only on a REAL
    # embedded LF.
    [ "${_d925_out#*$_d925_lf}" = "$_d925_out" ] &&
    printf '%s\n' "$_d925_out" | grep -qF "$DWORK/f925/p?" &&
    [ ! -e "$DWORK/f925/$_d925_name/PWNED925" ]; then
    pass "hostile project name: placeholder hint, scrubbed display, nothing executed (#925 D4+D7)"
else
    fail "hostile project name: placeholder hint, scrubbed display, nothing executed (#925 D4+D7)"
fi

# #925 D7 executed drive: the same hostile shape through the handback
# family's echo-rendered rows (the issue's render family) — the
# root-inode handback row must carry the scrubbed path, never the raw
# ESC byte. symfony is a root-file type: the root-inode arm fires on the
# runner-owned fixture (the :932-style argument shape above).
_d925b_name="q${_d925_esc}[31m back"
mkdir -p "$DWORK/d925b/$_d925b_name/.ddev"
printf 'type: symfony\ndisable_settings_management: true\n' >"$DWORK/d925b/$_d925b_name/.ddev/config.yaml"
_d925b_out=$(sh -c '. "$1" && ddev_handover_project_back "$2" "$(id -un)" "$(id -gn)" "$(id -un)"' \
    _ "$HANDOVER" "$DWORK/d925b/$_d925b_name" 2>&1) || true
if printf '%s\n' "$_d925b_out" | grep -q 'dev-owned handback:' &&
    printf '%s\n' "$_d925b_out" | grep -qF "handback: $DWORK/d925b/q?" &&
    ! printf '%s\n' "$_d925b_out" | LC_ALL=C grep -q "$_d925_esc"; then
    pass "hostile project name through the handback rows: scrubbed, no raw bytes (#925 D7)"
else
    fail "hostile project name through the handback rows: scrubbed, no raw bytes (#925 D7)"
fi
# Class pins over the source: all five retry-hint arms spell the
# placeholder (count 5 mirrors the #810 sweep below; the fifth arm is
# the #994 D8 post-write assertion's unflagged warn) and none still
# interpolates the project path into the pasted command.
_n_925=$(live_src "$HANDOVER" | grep -cF 'config handover \"<project-path>\"' || true)
[ "$_n_925" -eq 5 ] &&
    pass "all five dev-owned-flag retry hints carry the placeholder (#925 D4)" ||
    fail "dev-owned-flag retry hint placeholder drifted (got $_n_925 of 5) (#925 D4)"
check_absent "no retry hint interpolates the project path anymore (#925 D4)" \
    "$HANDOVER" -qF 'config handover \"${1:-}\"'
# #925 round a A2 executed drive: the docroot REFUSAL row renders the
# REJECTED value — by construction the ungated, agent-plantable bytes
# (the row fires exactly when the charset gate refuses). A planted
# control-byte docroot must reach the operator scrubbed ('?'), never
# raw; the gate falls back to "." so the settings-dir list stays safe.
_d925c_proj="$DWORK/d925c"
mkdir -p "$_d925c_proj/.ddev"
printf 'type: typo3\ndocroot: pub\033[31mx\n' >"$_d925c_proj/.ddev/config.yaml"
_d925c_out=$(sh -c '. "$1" && ddev_type_settings_dirs "$2"' \
    _ "$HANDOVER" "$_d925c_proj" 2>&1) || true
if printf '%s' "$_d925c_out" | grep -qF "ignoring docroot 'pub?" &&
    ! printf '%s' "$_d925c_out" | LC_ALL=C grep -q "$_d925_esc"; then
    pass "hostile docroot: refusal row renders the rejected value scrubbed (#925 r1 A2)"
else
    fail "hostile docroot: refusal row renders the rejected value scrubbed (#925 r1 A2)"
fi

# --- 5f2. the two exec-time rechecks and the group restore (#606 a
# S1/S2/M3) -------------------------------------------------------
check_live "atomic flag write: recheck A guards the dress (#606 a S1)" \
    "$HANDOVER" -qF 'if [ ! -L "$ddf_tmp" ] && [ ! -L "$ddf_cfg" ]; then'
check_live "atomic flag write: recheck B refuses a directory cfg (#606 a S2)" \
    "$HANDOVER" -qF 'changed to a directory mid-write'
_ddv_lines="$(live_src "$HANDOVER" | grep -nF \
    -e 'mv -f "$ddf_tmp"' \
    -e 'chgrp -h "$ddf_g" -- "$ddf_cfg"' || true)"
_ddv_mv="$(printf '%s\n' "${_ddv_lines:-}" | grep -F 'mv -f "$ddf_tmp"' | cut -d: -f1)"
_ddv_grp="$(printf '%s\n' "${_ddv_lines:-}" | grep -F 'chgrp -h "$ddf_g"' | cut -d: -f1)"
if [ -n "${_ddv_mv:-}" ] && [ -n "${_ddv_grp:-}" ] && [ "${_ddv_mv:-0}" -lt "${_ddv_grp:-0}" ]; then
    pass "atomic flag write: the group restore runs after the mv (order pin, #606 a M3; -- and -h since #1012 b AB8)"
else
    fail "atomic flag write: group restore order (mv=${_ddv_mv:-} chgrp=${_ddv_grp:-}) (#606 a M3)"
fi
# Executed drives: an awk stub swaps the staged operand mid-flight —
# the temp for a symlink to a 0400 victim (S1: without recheck A the
# dress chmod dereferences the link; the victim's mode is the marker,
# the #564 b D1 reachable-marker shape), the cfg for a directory (S2:
# mv -f would swallow the temp with rc 0 and the success note lies).
mkdir -p "$DWORK/s1/.ddev" "$DWORK/s1stub"
printf 'name: s1\ntype: typo3\n' >"$DWORK/s1/.ddev/config.yaml"
printf 'VICTIM\n' >"$DWORK/s1/victim.conf"
chmod 400 "$DWORK/s1/victim.conf"
OPK_S1_VICTIM="$DWORK/s1/victim.conf"
export OPK_S1_VICTIM
printf '#!/bin/sh\n_last=""\nfor _a in "$@"; do _last=$_a; done\n_dir=$(dirname "$_last")\nfor _t in "$_dir"/config.yaml.opk.*; do\n[ -f "$_t" ] || continue\nrm -f "$_t"\nln -s "$OPK_S1_VICTIM" "$_t"\ndone\nexit 0\n' \
    >"$DWORK/s1stub/awk"
chmod 755 "$DWORK/s1stub/awk"
S1OUT=$(PATH="$DWORK/s1stub:$PATH" sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/s1" 2>&1) || true
check "recheck A: a temp->symlink swap is refused before any act (#606 a S1)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'changed to a symlink mid-write' && ! printf '%s\n' \"\$1\" | grep -q 'flag written'" _ "$S1OUT"
check "recheck A: the dress never chmods through the swapped link (#606 a S1)" \
    sh -c "[ \"\$(stat -c %a \"\$1\")\" = 400 ]" _ "$DWORK/s1/victim.conf"
unset OPK_S1_VICTIM
mkdir -p "$DWORK/s2/.ddev" "$DWORK/s2stub"
printf 'name: s2\ntype: typo3\n' >"$DWORK/s2/.ddev/config.yaml"
printf '#!/bin/sh\n_last=""\nfor _a in "$@"; do _last=$_a; done\nrm -f "$_last"\nmkdir "$_last"\nexit 0\n' >"$DWORK/s2stub/awk"
chmod 755 "$DWORK/s2stub/awk"
S2OUT=$(PATH="$DWORK/s2stub:$PATH" sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/s2" 2>&1) || true
check "recheck B: a dir-swapped cfg is refused, no false success (#606 a S2)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'changed to a directory mid-write' && ! printf '%s\n' \"\$1\" | grep -q 'flag written'" _ "$S2OUT"
check "recheck B: the temp never lands inside the planted dir (#606 a S2)" \
    sh -c "[ -z \"\$(find \"\$1/.ddev\" -name 'config.yaml.opk.*' -print -quit)\" ]" _ "$DWORK/s2"

# --- 5f3. the hook context registers its temps (#606 a S3/M2):
# bin/ddev-as-opencode defines the tracker itself — the root-run
# callers ship theirs (config.sh/update.sh/install.sh); without it the
# lib's guarded call silently no-oped here. The interrupt MECHANICS
# (trap fires on SIGINT mid-write) stay unpinned by budget: the §11e
# FIFO+setsid choreography, LOW finding (conventions.md "Pin-cost
# budget") — the registration's presence is the pinned floor.
check_live "hook context: ddev-as-opencode defines the temp tracker (#606 a S3/M2)" \
    "$HELPER" -qF '_tmp_track() {'
check_live "hook context: the registry cleans on EXIT/INT/TERM (#606 a S3/M2)" \
    "$HELPER" -qF "trap '_opk_tmp_cleanup; exit 1' INT TERM"

# --- 5f4. recheck C before the restore acts (#606 b B1) ----------------
# Hermetic post-mv swap: the mv stub performs the real move, then
# replaces the cfg name with a symlink to a victim; chown/chgrp are
# recorder stubs — their log proves whether the restore acts ran at
# all (the dress chown logs the temp operand, a restore act would log
# the cfg operand). Without recheck C the acts dereference the swapped
# name (probe: chgrp through a link follows); with it the swap warns,
# nothing restores, no success note.
mkdir -p "$DWORK/b1/.ddev" "$DWORK/b1stub"
printf 'name: b1\ntype: typo3\n' >"$DWORK/b1/.ddev/config.yaml"
printf 'B1VICTIM\n' >"$DWORK/b1/victim.conf"
OPK_B1_VICTIM="$DWORK/b1/victim.conf"
OPK_B1_LOG="$DWORK/b1/ops.log"
export OPK_B1_VICTIM OPK_B1_LOG
: >"$OPK_B1_LOG"
printf '#!/bin/sh\n/bin/mv "$@"\n_rc=$?\n_last=""\nfor _a in "$@"; do _last=$_a; done\nrm -f "$_last"\nln -s "$OPK_B1_VICTIM" "$_last"\nexit $_rc\n' \
    >"$DWORK/b1stub/mv"
printf '#!/bin/sh\necho "chown $*" >>"$OPK_B1_LOG"\nexit 0\n' >"$DWORK/b1stub/chown"
printf '#!/bin/sh\necho "chgrp $*" >>"$OPK_B1_LOG"\nexit 0\n' >"$DWORK/b1stub/chgrp"
chmod 755 "$DWORK/b1stub/mv" "$DWORK/b1stub/chown" "$DWORK/b1stub/chgrp"
B1OUT=$(PATH="$DWORK/b1stub:$PATH" sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/b1" 2>&1) || true
check "recheck C: a post-mv symlink swap warns, no false success (#606 b B1)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'changed to a symlink after the write' && ! printf '%s\n' \"\$1\" | grep -q 'flag written'" _ "$B1OUT"
check "recheck C: the restore acts never touch the swapped name (#606 b B1)" \
    sh -c "! grep -q 'config.yaml\$' \"\$1\"" _ "$OPK_B1_LOG"
unset OPK_B1_VICTIM OPK_B1_LOG

# --- 5f5. the note names what actually changed (#606 b B2) --------------
# The compare's stat is stubbed shape-selectively: the 3-field capture
# stays real (runner:primary-group), the 2-field compare reports uid 0
# with the runner's group — the chown-failed/chgrp-succeeded state
# (owner changed, group kept) the static parenthetical used to misname.
mkdir -p "$DWORK/b2/.ddev" "$DWORK/b2stub"
printf 'name: b2\ntype: typo3\n' >"$DWORK/b2/.ddev/config.yaml"
printf '#!/bin/sh\nif [ "$1" = "-c" ] && [ "$2" = "%%u:%%g" ]; then echo "0:$(id -g)"; exit 0; fi\nexec /usr/bin/stat "$@"\n' \
    >"$DWORK/b2stub/stat"
chmod 755 "$DWORK/b2stub/stat"
B2OUT=$(PATH="$DWORK/b2stub:$PATH" sh -c ". \"\$1\" && ddev_devowned_flag \"\$2\"" _ "$HANDOVER" "$DWORK/b2" 2>&1) || true
check "note: owner-changed-with-group-kept is named precisely (#606 b B2)" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'original owner unrestorable as this user — group kept'" _ "$B2OUT"

# --- 5g. the ddev() direct arm never matches a MISSING opencode user -------
# (#568 a D7): the old `id -u opencode || echo 0` fallback made the
# probe yield 0 when the user does not exist — a root shell (id -u = 0)
# matched and ran ddev as root directly (ddev refuses root itself;
# half-uninstalled-kit cosmetic). Hermetic: the id stub answers ONLY
# the bare `-u` probe (the root caller) and FAILS the user lookup; a
# ddev stub records the direct arm. With the fix the else arm runs —
# the marker stays empty whatever that arm does in this environment.
mkdir -p "$DWORK/d7/bin"
printf '#!/bin/sh\nif [ "$#" -eq 1 ] && [ "$1" = "-u" ]; then echo 0; exit 0; fi\nexit 1\n' \
    >"$DWORK/d7/bin/id"
printf '#!/bin/sh\necho ran-direct >>"$OPK_D7_MARK"\n' >"$DWORK/d7/bin/ddev"
chmod +x "$DWORK/d7/bin/id" "$DWORK/d7/bin/ddev"
OPK_D7_MARK="$DWORK/d7/mark"
export OPK_D7_MARK
: >"$OPK_D7_MARK"
D7OUT=$(PATH="$DWORK/d7/bin:$PATH" sh -c '. "$1" && ddev true' _ "$FUNC" 2>&1) || true
if [ -s "$OPK_D7_MARK" ]; then
    fail "ddev(): a missing opencode user must not take the direct arm (#568 a D7)"
else
    pass "ddev(): a missing opencode user must not take the direct arm (#568 a D7)"
fi
# control: user PRESENT with a matching uid — the direct arm still
# runs (the fix must not break the normal already-opencode path).
printf '#!/bin/sh\necho 7\n' >"$DWORK/d7/bin/id"
: >"$OPK_D7_MARK"
PATH="$DWORK/d7/bin:$PATH" sh -c '. "$1" && ddev true' _ "$FUNC" >/dev/null 2>&1 || true
check "ddev(): the matching-uid direct arm still runs (control, #568 a D7)" \
    sh -c "test -s \"\$1\"" _ "$OPK_D7_MARK"
unset OPK_D7_MARK

# flagged detection
check "flagged detection: true" \
    sh -c ". \"\$1\" && ddev_devowned_flagged \"\$2\"" _ "$HANDOVER" "$DWORK/fw"
check "flagged detection: false" \
    sh -c ". \"\$1\" && if ddev_devowned_flagged \"\$2\"; then exit 1; fi" _ "$HANDOVER" "$DWORK/fw2"

# scan: mode ON + unflagged typo3 -> flag written + handback (2775)
mkdir -p "$DWORK/on/proj/.ddev" "$DWORK/on/proj/config/system"
printf 'type: typo3\n' >"$DWORK/on/proj/.ddev/config.yaml"
echo "db" >"$DWORK/on/proj/config/system/settings.php"
chmod 2770 "$DWORK/on/proj"
# testdata pruning (issue #29): a checkout of ddev's own repository ships
# .ddev dirs under cmd/pkg testdata — fixtures, not projects. The scan
# must neither chown them nor write dev-owned flags into their configs.
mkdir -p "$DWORK/on/ddev-checkout/pkg/ddevapp/testdata/TestHooksMerge/proj/.ddev"
printf 'name: p\ntype: php\n' >"$DWORK/on/ddev-checkout/pkg/ddevapp/testdata/TestHooksMerge/proj/.ddev/config.yaml"
DON_OUT=$(DDEV_DEV_OWNED=true OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" _ "$HANDOVER" "$DWORK/on" 2>/dev/null || true)
check "scan mode on: writes the dev-owned flag" \
    sh -c "grep -qx 'disable_settings_management: true' \"\$1/.ddev/config.yaml\"" _ "$DWORK/on/proj"
check "scan mode on: .ddev inside testdata/ is skipped entirely (issue #29)" \
    sh -c "! grep -q 'disable_settings_management:' \"\$1/ddev-checkout/pkg/ddevapp/testdata/TestHooksMerge/proj/.ddev/config.yaml\" && ! printf '%s\n' \"\$2\" | grep -q 'testdata'" _ "$DWORK/on" "$DON_OUT"
check "scan mode on: undetected typo3 root stays dev-owned 2775 (no bootstrap handover)" \
    sh -c "test \"\$(stat -c %a \"\$1\")\" = 2775" _ "$DWORK/on/proj"
if printf '%s\n' "$DON_OUT" | grep -q 'dev-owned handback: .*config/system'; then
    pass "scan mode on: settings dir stays with the developer"
else
    fail "scan mode on: settings dir stays with the developer"
fi
if printf '%s\n' "$DON_OUT" | grep -q '.ddev handover:'; then
    pass "scan mode on: .ddev still handed over"
else
    fail "scan mode on: .ddev still handed over"
fi

# scan: mode OFF + repo-committed flag -> handback anyway, no flag write
mkdir -p "$DWORK/off/proj/.ddev" "$DWORK/off/proj/config/system"
printf 'type: typo3\ndisable_settings_management: true\n' >"$DWORK/off/proj/.ddev/config.yaml"
chmod 2755 "$DWORK/off/proj"
DOFF_OUT=$(DDEV_DEV_OWNED=false OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" _ "$HANDOVER" "$DWORK/off" 2>/dev/null || true)
if printf '%s\n' "$DOFF_OUT" | grep -q 'dev-owned handback:' &&
    ! printf '%s\n' "$DOFF_OUT" | grep -q 'dev-owned flag written'; then
    pass "scan mode off: committed flag honored (handback, not handover)"
else
    fail "scan mode off: committed flag honored (handback, not handover)"
fi
check "scan mode off: flagged root handed back to 2775" \
    sh -c "test \"\$(stat -c %a \"\$1\")\" = 2775" _ "$DWORK/off/proj"

# scan: mode OFF + unflagged -> today's handover (root 2755)
mkdir -p "$DWORK/old/proj/.ddev"
printf 'type: typo3\n' >"$DWORK/old/proj/.ddev/config.yaml"
chmod 2775 "$DWORK/old/proj"
DDEV_DEV_OWNED=false OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" _ "$HANDOVER" "$DWORK/old" >/dev/null 2>&1 || true
check "scan mode off + unflagged: bootstrap root still handed over (2755)" \
    sh -c "test \"\$(stat -c %a \"\$1\")\" = 2755" _ "$DWORK/old/proj"
rm -rf "$DWORK"
unset DDEV_DEV_OWNED

# --- 7f. scan performance (issue #112) ---------------------------------------------
# Three optimizations for large project trees: .git pruned from the scan,
# a top-inode fast path that skips the recursive chown/chmod pair on
# already-conforming trees, and scan-skip stamps that let a plain
# `opk update` skip roots whose last full pass still matches.

# .git prune: a .ddev inside .git/ is never a project (ddev finds .ddev
# by walking UP from the cwd — no ddev command runs inside .git/).
rm -rf "${HWORK:?}/gitprune"
mkdir -p "$HWORK/gitprune/proj/.ddev" "$HWORK/gitprune/proj/.git/modules/sub/.ddev"
GITPRUNE_OUT=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\"" _ "$HANDOVER" "$HWORK/gitprune" 2>/dev/null || true)
if ! printf '%s\n' "$GITPRUNE_OUT" | grep -q '.git/modules'; then
    pass "handover scan skips .ddev inside .git/ (issue #112)"
else
    fail "handover scan skips .ddev inside .git/ (issue #112)"
fi
if printf '%s\n' "$GITPRUNE_OUT" | grep -q 'proj/.ddev'; then
    pass "handover scan still hands over the project .ddev next to .git/"
else
    fail "handover scan still hands over the project .ddev next to .git/"
fi
rm -rf "${HWORK:?}/gitprune"

# Top-inode fast path: the FIRST pass chowns/chmods and echoes; the
# second (everything conforms: user:group + group-write on the top
# inode) stays silent for the recursive pairs. Detected typo3 (vendor
# marker) so the project-root logic stays silent too (no dev user).
rm -rf "${HWORK:?}/fastpath"
mkdir -p "$HWORK/fastpath/proj/.ddev" "$HWORK/fastpath/proj/config/system" \
    "$HWORK/fastpath/proj/vendor/typo3/cms-core/Classes/Information"
printf 'type: typo3\n' >"$HWORK/fastpath/proj/.ddev/config.yaml"
touch "$HWORK/fastpath/proj/vendor/typo3/cms-core/Classes/Information/Typo3Version.php"
FP1=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\"" _ "$HANDOVER" "$HWORK/fastpath" 2>/dev/null || true)
if printf '%s\n' "$FP1" | grep -q '.ddev handover:'; then
    pass "fast path: first pass hands .ddev over"
else
    fail "fast path: first pass hands .ddev over"
fi
if printf '%s\n' "$FP1" | grep -q 'ddev settings handover: .*config/system'; then
    pass "fast path: first pass hands the settings dir over"
else
    fail "fast path: first pass hands the settings dir over"
fi
# 0.0.40a F2: rc must be captured, not swallowed — "no handover echoes"
# would also hold for a run that died before printing (|| true alone
# made the silence assertion pass vacuously).
FP2_RC=0
FP2=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\"" _ "$HANDOVER" "$HWORK/fastpath" 2>/dev/null) || FP2_RC=$?
check "fast path: second pass completes (rc 0)" \
    sh -c '[ "$1" -eq 0 ]' _ "$FP2_RC"
if ! printf '%s\n' "$FP2" | grep -qe '.ddev handover:' -e 'ddev settings handover:'; then
    pass "fast path: second pass is silent for .ddev + settings dirs"
else
    fail "fast path: second pass is silent for .ddev + settings dirs"
fi
# ...and the skip is a MODE fact, not luck: the top inode carries g+w now.
check "fast path: .ddev top inode is group-writable after the pass" \
    sh -c "case \"\$(stat -c %A \"\$1\")\" in ?????w*) exit 0 ;; *) exit 1 ;; esac" _ "$HWORK/fastpath/proj/.ddev"
# Mid-tree drift (a developer-owned file inside the conformed tree) is
# invisible to the probe by design — explicit repair paths cover it.
rm -rf "${HWORK:?}/fastpath"

# --- 7f-2. exec-time parent-swap race on the .ddev pair (#215, #211 a F1 class) --
# The chmod half of the .ddev pair dereferences its operand: a PARENT
# directory swapped for a symlink between find's scan and the pair
# redirects root chmod -R g+w outside the scan root while every leaf
# gate passes (the leaf is a real dir). Deterministic seam — the a F1
# pin pattern from tests/unit/test-fs-baseline.sh: a PATH-stubbed find
# runs the REAL find into a buffer, swaps the project dir for a symlink
# to a victim tree OUTSIDE the scan root, and only then releases the
# scan stream (the buffer is the barrier — a stream-through stub races
# the consumer loop). The component walk must skip the WHOLE
# iteration; a deleted or voided walk chmods through the link (victim
# 620) and the pins go red. The slashed scan root (#211 b W7 shape) rides in
# the same drive: an unnormalized root voids the walk's prefix match
# the same way. The victim carries config.yaml + a settings dir so the
# drive also pins the iteration TAIL (ddev_handover_project) never
# acting through the swapped parent.
RACE=$(mktemp -d)
RACESTUB=$(mktemp -d)
mkdir -p "$RACE/scan/proj/.ddev" "$RACE/scan/proj/config/system" \
    "$RACE/victim/.ddev" "$RACE/victim/config/system"
printf 'type: typo3\n' >"$RACE/scan/proj/.ddev/config.yaml"
printf 'type: typo3\n' >"$RACE/victim/.ddev/config.yaml"
printf 'victim-secret\n' >"$RACE/victim/.ddev/secret"
printf 'victim-settings\n' >"$RACE/victim/config/system/settings.php"
chmod 600 "$RACE/victim/.ddev/secret" "$RACE/victim/config/system/settings.php"
# No g+w on the victim .ddev top inode: this drive pins the PAIR half —
# a conforming top inode would take the fast path and skip the pair
# even with no gate at all (the pin would go green for the wrong
# reason, the b W6 class). The conforming-victim drives below cover the
# fast-path branch (pr-00234 a W1).
chmod 755 "$RACE/victim/.ddev"
cat >"$RACESTUB/find" <<EOF
#!/bin/sh
# Buffer the real find's output, perform the swap, THEN release the
# scan stream — a stream-through stub races the consumer (#479 a F12
# stages find into a NUL temp file first, but the stub's own write
# window still overlaps find's exit; the buffer keeps the swap
# deterministically INSIDE the stub before anything downstream can
# observe). The temp file is the a F1 barrier, moved into the stub
# because the scan consumes find's output through a staged file.
_out=\$(mktemp)
"$(command -v find)" "\$@" > "\$_out"
_rc=\$?
if [ -d "$RACE/scan/proj" ] && [ ! -L "$RACE/scan/proj" ]; then
    mv "$RACE/scan/proj" "$RACE/scan/moved-away"
    ln -s "$RACE/victim" "$RACE/scan/proj"
fi
cat "\$_out"
rm -f "\$_out"
exit \$_rc
EOF
chmod +x "$RACESTUB/find"
RACE_RC=0
RACE_OUT=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$RACESTUB:$PATH" sh -c \
    '. "$1" && ddev_handover_root "$2" "$(id -un)" "$(id -gn)"' \
    _ "$HANDOVER" "$RACE/scan/" 2>&1) || RACE_RC=$?
if [ -d "$RACE/scan/moved-away/.ddev" ] && [ -L "$RACE/scan/proj" ]; then
    pass "race fixture: parent swapped between scan and the pair (seam fired)"
else
    fail "race fixture: parent swapped between scan and the pair (seam fired)"
fi
assert_eq "parent-swap: victim .ddev keeps its mode (component walk skips, #215)" "600" \
    "$(stat -c %a "$RACE/victim/.ddev/secret")"
assert_eq "parent-swap: victim settings dir untouched — iteration tail skipped too (#215)" "600" \
    "$(stat -c %a "$RACE/victim/config/system/settings.php")"
assert_eq "parent-swap: skip is not a failure (rc 0, #215)" "0" "$RACE_RC"
case "$RACE_OUT" in
    *"warn: skipping .ddev handover"*)
        pass "parent-swap: the skip announces itself with the reason (#215)"
        ;;
    *) fail "parent-swap: the skip must announce itself (got: $RACE_OUT) (#215)" ;;
esac
case "$RACE_OUT" in
    *".ddev handover:"* | *"ddev settings handover:"*)
        fail "parent-swap: no success echo over a skipped operand (#215)"
        ;;
    *) pass "parent-swap: no success echo over a skipped operand (#215)" ;;
esac
rm -rf "${RACE:?}" "${RACESTUB:?}"

# Spaced-component variant (the 82cdd4a lesson from fs-baseline): the
# happy-path drives cannot catch a walk regression that stops SKIPPING,
# and a word-splitting rewrite of the prefix-peeling would chmod through
# the link on spaced names while unspaced paths stay green. Spaces in
# every swapped component; same deterministic seam.
RACESP=$(mktemp -d)
RACESPS=$(mktemp -d)
mkdir -p "$RACESP/scan/pro j/.ddev" "$RACESP/vic tim/.ddev"
printf 'type: typo3\n' >"$RACESP/scan/pro j/.ddev/config.yaml"
printf 'spaced-victim\n' >"$RACESP/vic tim/.ddev/has space.txt"
chmod 600 "$RACESP/vic tim/.ddev/has space.txt"
chmod 755 "$RACESP/vic tim/.ddev"
cat >"$RACESPS/find" <<EOF
#!/bin/sh
# Same buffered seam as the plain drive: swap first, then release the
# scan stream — never let the consumer loop lap the swap.
_out=\$(mktemp)
"$(command -v find)" "\$@" > "\$_out"
_rc=\$?
if [ -d "$RACESP/scan/pro j" ] && [ ! -L "$RACESP/scan/pro j" ]; then
    mv "$RACESP/scan/pro j" "$RACESP/scan/moved away"
    ln -s "$RACESP/vic tim" "$RACESP/scan/pro j"
fi
cat "\$_out"
rm -f "\$_out"
exit \$_rc
EOF
chmod +x "$RACESPS/find"
RACESP_RC=0
OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$RACESPS:$PATH" sh -c \
    '. "$1" && ddev_handover_root "$2" "$(id -un)" "$(id -gn)"' \
    _ "$HANDOVER" "$RACESP/scan" >/dev/null 2>&1 || RACESP_RC=$?
if [ -d "$RACESP/scan/moved away/.ddev" ] && [ -L "$RACESP/scan/pro j" ]; then
    pass "spaces race: seam fired (parent swapped between scan and the pair)"
else
    fail "spaces race: seam fired (parent swapped between scan and the pair)"
fi
assert_eq "spaces race: victim outside the tree keeps its mode (walk skips on spaced components)" "600" \
    "$(stat -c %a "$RACESP/vic tim/.ddev/has space.txt")"
assert_eq "spaces race: skip is not a failure (rc 0)" "0" "$RACESP_RC"
rm -rf "${RACESP:?}" "${RACESPS:?}"

# Conforming-victim drive (pr-00234 a W1 / a W2): the victim's .ddev
# top inode ALREADY conforms (current user:group + g+w — mkdir/chmod
# as the running user; the steady state of every handed-over project),
# so the pre-fix gate inside the else branch never fired: the fast
# path took the PAIR out, but the iteration TAIL still acted through
# the swapped parent — the settings pairs' resolved containment
# canonicalizes both sides through the swap and cannot catch a
# relocated project root. The hoisted walk must skip the WHOLE
# iteration. The victim's settings dir is non-conforming (755 top
# inode, 600 files): without the hoist, the forward settings pair
# chmod -R g+w's it through the link (620) — the pin discriminates
# through exactly the W1 mechanism.
RACEC=$(mktemp -d)
RACECT=$(mktemp -d)
mkdir -p "$RACEC/scan/proj/.ddev" "$RACEC/victim/.ddev" \
    "$RACEC/victim/config/system"
printf 'type: typo3\n' >"$RACEC/scan/proj/.ddev/config.yaml"
printf 'type: typo3\n' >"$RACEC/victim/.ddev/config.yaml"
printf 'victim-secret\n' >"$RACEC/victim/.ddev/secret"
printf 'victim-settings\n' >"$RACEC/victim/config/system/settings.php"
chmod 600 "$RACEC/victim/.ddev/secret" "$RACEC/victim/config/system/settings.php"
chmod 775 "$RACEC/victim/.ddev"
chmod 755 "$RACEC/victim/config/system"
cat >"$RACECT/find" <<EOF
#!/bin/sh
# Same buffered seam as the plain drive: swap the parent AFTER the
# real find classified it, BEFORE the stream reaches the consumer.
_out=\$(mktemp)
"$(command -v find)" "\$@" > "\$_out"
_rc=\$?
if [ -d "$RACEC/scan/proj" ] && [ ! -L "$RACEC/scan/proj" ]; then
    mv "$RACEC/scan/proj" "$RACEC/scan/moved-away"
    ln -s "$RACEC/victim" "$RACEC/scan/proj"
fi
cat "\$_out"
rm -f "\$_out"
exit \$_rc
EOF
chmod +x "$RACECT/find"
RACEC_RC=0
RACEC_OUT=$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$RACECT:$PATH" sh -c \
    '. "$1" && ddev_handover_root "$2" "$(id -un)" "$(id -gn)"' \
    _ "$HANDOVER" "$RACEC/scan" 2>&1) || RACEC_RC=$?
if [ -d "$RACEC/scan/moved-away/.ddev" ] && [ -L "$RACEC/scan/proj" ]; then
    pass "conforming race: seam fired (parent swapped before the fast-path branch)"
else
    fail "conforming race: seam fired (parent swapped before the fast-path branch)"
fi
assert_eq "conforming race: victim settings untouched — tail skipped on the fast-path branch (#234 a W1)" "600" \
    "$(stat -c %a "$RACEC/victim/config/system/settings.php")"
assert_eq "conforming race: skip is not a failure (rc 0)" "0" "$RACEC_RC"
case "$RACEC_OUT" in
    *"warn: skipping .ddev handover"*)
        pass "conforming race: the skip announces itself (#234 a W1)"
        ;;
    *) fail "conforming race: the skip must announce itself (got: $RACEC_OUT) (#234 a W1)" ;;
esac
case "$RACEC_OUT" in
    *"ddev settings handover:"*)
        fail "conforming race: no settings echo over a skipped operand (#234 a W1)"
        ;;
    *) pass "conforming race: no settings echo over a skipped operand (#234 a W1)" ;;
esac
rm -rf "${RACEC:?}" "${RACECT:?}"

# Flag-write half (pr-00234 a W2): the raced drives so far run dev-owned
# mode OFF — the "flag write included" claim of the whole-iteration
# skip was unexercisable. With DDEV_DEV_OWNED=true the flag write must
# not reach the victim's committed config.yaml through the swapped
# parent (project unflagged: without the walk, ddev_devowned_flag
# writes the key through the link and echoes success).
RACEF=$(mktemp -d)
RACEFT=$(mktemp -d)
mkdir -p "$RACEF/scan/proj/.ddev" "$RACEF/victim/.ddev" \
    "$RACEF/victim/config/system"
printf 'type: typo3\n' >"$RACEF/scan/proj/.ddev/config.yaml"
printf 'type: typo3\n' >"$RACEF/victim/.ddev/config.yaml"
printf 'victim-settings\n' >"$RACEF/victim/config/system/settings.php"
chmod 600 "$RACEF/victim/config/system/settings.php"
chmod 775 "$RACEF/victim/.ddev"
chmod 755 "$RACEF/victim/config/system"
cat >"$RACEFT/find" <<EOF
#!/bin/sh
_out=\$(mktemp)
"$(command -v find)" "\$@" > "\$_out"
_rc=\$?
if [ -d "$RACEF/scan/proj" ] && [ ! -L "$RACEF/scan/proj" ]; then
    mv "$RACEF/scan/proj" "$RACEF/scan/moved-away"
    ln -s "$RACEF/victim" "$RACEF/scan/proj"
fi
cat "\$_out"
rm -f "\$_out"
exit \$_rc
EOF
chmod +x "$RACEFT/find"
RACEF_RC=0
RACEF_OUT=$(DDEV_DEV_OWNED=true OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$RACEFT:$PATH" sh -c \
    '. "$1" && ddev_handover_root "$2" "$(id -un)" "$(id -gn)"' \
    _ "$HANDOVER" "$RACEF/scan" 2>&1) || RACEF_RC=$?
if [ -d "$RACEF/scan/moved-away/.ddev" ] && [ -L "$RACEF/scan/proj" ]; then
    pass "flag race: seam fired (parent swapped before the flag write)"
else
    fail "flag race: seam fired (parent swapped before the flag write)"
fi
if grep -q '^disable_settings_management:' "$RACEF/victim/.ddev/config.yaml"; then
    fail "flag race: the dev-owned flag must not be written through a swapped parent (#234 a W1)"
else
    pass "flag race: the dev-owned flag must not be written through a swapped parent (#234 a W1)"
fi
case "$RACEF_OUT" in
    *"dev-owned flag written:"*)
        fail "flag race: no flag-written echo over a skipped operand (#234 a W1)"
        ;;
    *) pass "flag race: no flag-written echo over a skipped operand (#234 a W1)" ;;
esac
assert_eq "flag race: victim settings untouched too (whole iteration skipped)" "600" \
    "$(stat -c %a "$RACEF/victim/config/system/settings.php")"
assert_eq "flag race: skip is not a failure (rc 0)" "0" "$RACEF_RC"
rm -rf "${RACEF:?}" "${RACEFT:?}"

# --- settings-pair parent-swap races (#266): the #215 walk's unswept sibling ----------
# The per-.ddev component walk fires ONCE per iteration, BEFORE the
# .ddev pair; the settings pairs run at the iteration TAIL and their
# operands (proj/config/system, ...) carry components no find ever
# classified. A parent swapped AFTER the walk resolves through every
# downstream gate: the leaf [ -L ] sees a real dir inside the target,
# and the resolved containment canonicalizes BOTH sides through the
# swapped parent (the victim stays "contained"). Deterministic seam —
# no find stub needed: ddev_devowned_flagged() runs after the .ddev
# pair and right before the tail, so overriding it after sourcing
# performs the swap at exactly the #266 window, then returns the real
# flag state so the chosen branch runs into its gate.
# Since #479 a F12 the scan loop's per-entry work lives in
# _dhr_entry_one and the loop itself spawns xargs workers — a function
# override in THIS shell cannot cross the process boundary, so the
# drives below call _dhr_entry_one DIRECTLY with the fixture's entry
# (same gates, same tail; the scan itself is covered by the prune and
# fast-path drives above).
# Forward (unflagged -> ddev_handover_project): the override returns 1.
SWAPF=$(mktemp -d)
mkdir -p "$SWAPF/scan/proj/.ddev" "$SWAPF/victim/.ddev" "$SWAPF/victim/config/system"
printf 'type: typo3\n' >"$SWAPF/scan/proj/.ddev/config.yaml"
# The victim needs its own .ddev/config.yaml: ddev_type_settings_dirs
# resolves it THROUGH the swapped parent — without it the settings list
# is empty and every pin below would pass vacuously (the b W6 class).
printf 'type: typo3\n' >"$SWAPF/victim/.ddev/config.yaml"
printf 'victim-settings\n' >"$SWAPF/victim/config/system/settings.php"
chmod 600 "$SWAPF/victim/config/system/settings.php"
chmod 755 "$SWAPF/victim/config/system"
SWAPF_RC=0
SWAPF_OUT=$(OPK_INSTALL_CONF=/nonexistent sh -c '
    . "$1"
    _seam_scan="$2"
    _seam_victim="$3"
    ddev_devowned_flagged() {
        # the swap lands after the .ddev walk + pair, before the tail
        mv "$_seam_scan/proj" "$_seam_scan/moved-away"
        ln -s "$_seam_victim" "$_seam_scan/proj"
        return 1
    }
    _dhr_entry_one "$2" "$(id -un)" "$(id -gn)" "" "$_seam_scan/proj/.ddev"
' _ "$HANDOVER" "$SWAPF/scan" "$SWAPF/victim" 2>&1) || SWAPF_RC=$?
if [ -d "$SWAPF/scan/moved-away/.ddev" ] && [ -L "$SWAPF/scan/proj" ]; then
    pass "settings race (fwd): seam fired — parent swapped between the walk and the tail (#266)"
else
    fail "settings race (fwd): seam fired — parent swapped between the walk and the tail (#266)"
fi
assert_eq "settings race (fwd): victim settings keep their mode — the pair's re-walk skips (#266)" "600" \
    "$(stat -c %a "$SWAPF/victim/config/system/settings.php")"
case "$SWAPF_OUT" in
    *"warn: skipping settings dir"*)
        pass "settings race (fwd): the skip announces itself (#266)"
        ;;
    *) fail "settings race (fwd): the skip must announce itself (got: $SWAPF_OUT) (#266)" ;;
esac
case "$SWAPF_OUT" in
    *"ddev settings handover:"*)
        fail "settings race (fwd): no success echo over a swapped parent (#266)"
        ;;
    *) pass "settings race (fwd): no success echo over a swapped parent (#266)" ;;
esac
assert_eq "settings race (fwd): skip is not a failure (rc 0)" "0" "$SWAPF_RC"

# Back (flagged -> ddev_handover_project_back): the override returns 0;
# the 4th ddev_handover_root argument (the dev user) arms the back
# branch — its chown-FIRST pair is the mirrored swap exposure.
SWAPB=$(mktemp -d)
mkdir -p "$SWAPB/scan/proj/.ddev" "$SWAPB/victim/.ddev" "$SWAPB/victim/config/system"
printf 'type: typo3\n' >"$SWAPB/scan/proj/.ddev/config.yaml"
printf 'type: typo3\n' >"$SWAPB/victim/.ddev/config.yaml"
printf 'victim-settings\n' >"$SWAPB/victim/config/system/settings.php"
chmod 600 "$SWAPB/victim/config/system/settings.php"
chmod 755 "$SWAPB/victim/config/system"
SWAPB_RC=0
SWAPB_OUT=$(OPK_INSTALL_CONF=/nonexistent sh -c '
    . "$1"
    _seam_scan="$2"
    _seam_victim="$3"
    ddev_devowned_flagged() {
        mv "$_seam_scan/proj" "$_seam_scan/moved-away"
        ln -s "$_seam_victim" "$_seam_scan/proj"
        return 0
    }
    _dhr_entry_one "$2" "$(id -un)" "$(id -gn)" "$(id -un)" "$_seam_scan/proj/.ddev"
' _ "$HANDOVER" "$SWAPB/scan" "$SWAPB/victim" 2>&1) || SWAPB_RC=$?
if [ -d "$SWAPB/scan/moved-away/.ddev" ] && [ -L "$SWAPB/scan/proj" ]; then
    pass "settings race (back): seam fired — parent swapped between the walk and the tail (#266)"
else
    fail "settings race (back): seam fired — parent swapped between the walk and the tail (#266)"
fi
assert_eq "settings race (back): victim settings keep their mode — the back pair's re-walk skips (#266)" "600" \
    "$(stat -c %a "$SWAPB/victim/config/system/settings.php")"
case "$SWAPB_OUT" in
    *"warn: skipping settings dir"*)
        pass "settings race (back): the skip announces itself (#266)"
        ;;
    *) fail "settings race (back): the skip must announce itself (got: $SWAPB_OUT) (#266)" ;;
esac
case "$SWAPB_OUT" in
    *"dev-owned handback:"*)
        fail "settings race (back): no success echo over a swapped parent (#266)"
        ;;
    *) pass "settings race (back): no success echo over a swapped parent (#266)" ;;
esac
assert_eq "settings race (back): skip is not a failure (rc 0)" "0" "$SWAPB_RC"
rm -rf "${SWAPF:?}" "${SWAPB:?}"

# --- root-inode ops: the same window, closed for them too (#420 a A2) ---------------
# The root-inode handovers (ddev_handover_project_root forward,
# _project_back's root handback) carry leaf [ -L ] gates only — a parent
# swapped at depth >= 2 resolves them into an out-of-tree inode (the A2
# finding: the #215 boundary record covered static plants, not the swap
# class this wave closes). Same seam as the settings drives; the
# component swapped here is the project's PARENT (nest), and the type is
# codeigniter — no settings dirs, so the ONLY op reachable through the
# swapped chain is the root handover itself (isolates the new gates).
SWAPR=$(mktemp -d)
mkdir -p "$SWAPR/scan/nest/proj/.ddev" "$SWAPR/victim/proj/.ddev"
printf 'type: codeigniter\n' >"$SWAPR/scan/nest/proj/.ddev/config.yaml"
printf 'type: codeigniter\n' >"$SWAPR/victim/proj/.ddev/config.yaml"
chmod 755 "$SWAPR/victim/proj"
SWAPR_RC=0
SWAPR_OUT=$(OPK_INSTALL_CONF=/nonexistent sh -c '
    . "$1"
    _seam_nest="$2/nest"
    _seam_victim="$3"
    ddev_devowned_flagged() {
        mv "$_seam_nest" "${_seam_nest%/*}/moved-away"
        ln -s "$_seam_victim" "$_seam_nest"
        return 1
    }
    _dhr_entry_one "$2" "$(id -un)" "$(id -gn)" "" "$_seam_nest/proj/.ddev"
' _ "$HANDOVER" "$SWAPR/scan" "$SWAPR/victim" 2>&1) || SWAPR_RC=$?
if [ -d "$SWAPR/scan/moved-away/proj/.ddev" ] && [ -L "$SWAPR/scan/nest" ]; then
    pass "root-op race (fwd): seam fired — the project's PARENT swapped before the tail (#266, #420 a A2)"
else
    fail "root-op race (fwd): seam fired — the project's PARENT swapped before the tail (#266, #420 a A2)"
fi
assert_eq "root-op race (fwd): victim project root keeps its mode — project_root's re-walk skips (#266, #420 a A2)" "755" \
    "$(stat -c %a "$SWAPR/victim/proj")"
case "$SWAPR_OUT" in
    *"warn: skipping project-root handover"*)
        pass "root-op race (fwd): the skip announces itself (#266, #420 a A2)"
        ;;
    *) fail "root-op race (fwd): the skip must announce itself (got: $SWAPR_OUT) (#266, #420 a A2)" ;;
esac
case "$SWAPR_OUT" in
    *"project-root handover:"*)
        fail "root-op race (fwd): no success echo over a swapped parent (#266, #420 a A2)"
        ;;
    *) pass "root-op race (fwd): no success echo over a swapped parent (#266, #420 a A2)" ;;
esac
assert_eq "root-op race (fwd): skip is not a failure (rc 0)" "0" "$SWAPR_RC"

# Back twin: _project_back's root-inode handback — same seam, flagged
# branch (override returns 0), dev user rides as the 4th argument.
SWAPRB=$(mktemp -d)
mkdir -p "$SWAPRB/scan/nest/proj/.ddev" "$SWAPRB/victim/proj/.ddev"
printf 'type: codeigniter\n' >"$SWAPRB/scan/nest/proj/.ddev/config.yaml"
printf 'type: codeigniter\n' >"$SWAPRB/victim/proj/.ddev/config.yaml"
chmod 755 "$SWAPRB/victim/proj"
SWAPRB_RC=0
SWAPRB_OUT=$(OPK_INSTALL_CONF=/nonexistent sh -c '
    . "$1"
    _seam_nest="$2/nest"
    _seam_victim="$3"
    ddev_devowned_flagged() {
        mv "$_seam_nest" "${_seam_nest%/*}/moved-away"
        ln -s "$_seam_victim" "$_seam_nest"
        return 0
    }
    _dhr_entry_one "$2" "$(id -un)" "$(id -gn)" "$(id -un)" "$_seam_nest/proj/.ddev"
' _ "$HANDOVER" "$SWAPRB/scan" "$SWAPRB/victim" 2>&1) || SWAPRB_RC=$?
assert_eq "root-op race (back): victim project root keeps its mode — the handback's re-walk skips (#266, #420 a A2)" "755" \
    "$(stat -c %a "$SWAPRB/victim/proj")"
case "$SWAPRB_OUT" in
    *"warn: skipping root-inode handback"*)
        pass "root-op race (back): the skip announces itself (#266, #420 a A2)"
        ;;
    *) fail "root-op race (back): the skip must announce itself (got: $SWAPRB_OUT) (#266, #420 a A2)" ;;
esac
case "$SWAPRB_OUT" in
    *"dev-owned handback: $SWAPRB/scan/nest/proj (root)"*)
        fail "root-op race (back): no success echo over a swapped parent (#266, #420 a A2)"
        ;;
    *) pass "root-op race (back): no success echo over a swapped parent (#266, #420 a A2)" ;;
esac
assert_eq "root-op race (back): skip is not a failure (rc 0)" "0" "$SWAPRB_RC"
rm -rf "${SWAPR:?}" "${SWAPRB:?}"

# Walk contract edges (pr-00234 a W4): a scan root of '/' refuses LOUD
# like _fsb_pass — rc 1 plus a warn on stderr (the failure path
# executes, observed the way a caller would). An operand equal to the
# scan root returns 0 silently — nothing below the root to walk, the
# documented contract edge (the caller's leaf gate covers the operand).
DCS_RC=0
DCS_OUT=$(sh -c '. "$1" && _ddev_components_sane "/" "/tmp"' _ "$HANDOVER" 2>&1) || DCS_RC=$?
assert_eq "walk: root '/' refuses loud — rc 1 (#234 a W4)" "1" "$DCS_RC"
case "$DCS_OUT" in
    *"refusing scan root '/'"*)
        pass "walk: the '/' refusal announces itself (#234 a W4)"
        ;;
    *) fail "walk: the '/' refusal must announce itself (got: $DCS_OUT) (#234 a W4)" ;;
esac
DCS2_RC=0
DCS2_OUT=$(sh -c '. "$1" && _ddev_components_sane "/tmp" "/tmp"' _ "$HANDOVER" 2>&1) || DCS2_RC=$?
assert_eq "walk: operand == scan root returns 0 (contract edge, #234 a W4)" "0" "$DCS2_RC"
assert_eq "walk: operand == scan root stays silent (contract edge, #234 a W4)" "" "$DCS2_OUT"

# Scan-skip stamps: write -> valid; any field mismatch -> invalid; a
# cksum filename collision must not validate a different root. The
# stamp roots travel as string KEYS into the cksum-named record
# (ddev-handover.sh stamp_write/valid) — policy-INPUT, never executed
# as paths — so the fixtures carry the fictional project-area prefix
# /srv/some-project-area-max-mustermann/... (#807 w2; valid/invalid
# compare the same or different key strings, no literal dependency).
_112_dir=$(mktemp -d)
OPK_HANDOVER_STAMP_DIR="$_112_dir/stamps"
export OPK_HANDOVER_STAMP_DIR
mkdir -p "$_112_dir/stamps"
# 0.0.40b: guarded like the tamper below (set -e) — a failed stamp write
# must not abort the suite before the rm -rf/unset cleanup.
sh -c ". \"\$1\" && ddev_handover_stamp_write \"\$2\" \"\$3\" \"\$4\"" _ "$HANDOVER" "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup || true
check "stamp: written into the override dir" \
    sh -c "ls \"\$1\"/*.stamp >/dev/null 2>&1" _ "$_112_dir/stamps"
if (. "$HANDOVER" && ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup); then
    pass "stamp: valid for the same root/user/group"
else
    fail "stamp: valid for the same root/user/group"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" otheruser ocgroup; then exit 1; fi); then
    pass "stamp: invalid for a different user"
else
    fail "stamp: invalid for a different user"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser othergroup; then exit 1; fi); then
    pass "stamp: invalid for a different group"
else
    fail "stamp: invalid for a different group"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/other" ocuser ocgroup; then exit 1; fi); then
    pass "stamp: invalid for a different root"
else
    fail "stamp: invalid for a different root"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/never-scanned" ocuser ocgroup; then exit 1; fi); then
    pass "stamp: invalid when missing entirely"
else
    fail "stamp: invalid when missing entirely"
fi
# The toggle is a STANDALONE assignment, never a prefix before the dot
# (issue #342): bash's default mode DROPS a prefix assignment once the
# `.` special builtin completes (dash keeps it, POSIX), and the
# stamp_valid call runs AFTER the dot — under bash the mode silently
# stayed "off" and the stamp kept validating. Standalone assignments
# persist in both shells.
if (
    DDEV_DEV_OWNED=true
    . "$HANDOVER" &&
        if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup; then
            exit 1
        fi
); then
    pass "stamp: dev-owned toggle invalidates (mode is part of the shape)"
else
    fail "stamp: dev-owned toggle invalidates (mode is part of the shape)"
fi
# 0.0.40a F1: the dev user (handback target) is part of the shape — a
# DEFAULT_USER re-base must invalidate, not wait for --refresh.
# (0.0.40b: guarded — same set -e cleanup rationale as above.)
sh -c ". \"\$1\" && ddev_handover_stamp_write \"\$2\" \"\$3\" \"\$4\" \"\$5\"" _ "$HANDOVER" "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser || true
if (. "$HANDOVER" && ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser); then
    pass "stamp: valid for the same dev user (4-arg shape, 0.0.40a F1)"
else
    fail "stamp: valid for the same dev user (4-arg shape, 0.0.40a F1)"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup otherdev; then exit 1; fi); then
    pass "stamp: invalid for a different dev user (0.0.40a F1)"
else
    fail "stamp: invalid for a different dev user (0.0.40a F1)"
fi
_112_stampfile=$(ls "$_112_dir/stamps"/*.stamp 2>/dev/null || true)
if [ -n "$_112_stampfile" ]; then
    # 0.0.40a F3: guarded — under the suite's set -e an unguarded sed/mv
    # failure would abort BEFORE the rm -rf/unset below, leaking the
    # exported OPK_HANDOVER_STAMP_DIR and the temp dir into later
    # sections. A failed tamper just weakens the rev check below (the
    # written-stamp checks above still gate the feature).
    sed 's/|1|/|99|/' "$_112_stampfile" >"$_112_stampfile.new" &&
        mv "$_112_stampfile.new" "$_112_stampfile" || true
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser; then exit 1; fi); then
    pass "stamp: a scan-rev mismatch invalidates"
else
    fail "stamp: a scan-rev mismatch invalidates"
fi
# #696: FS_BASELINE_STAMP_REV rides the same record — a baseline-semantics
# bump must invalidate exactly like an ownership change, or a plain
# `opk update` would skip the re-apply the bump exists for. Assignment
# AFTER the dot (inverse of the #342 DDEV_DEV_OWNED shape): the lib
# DEFINES this rev, so a pre-dot override is simply overwritten by the
# sourcing itself.
sh -c ". \"\$1\" && ddev_handover_stamp_write \"\$2\" \"\$3\" \"\$4\" \"\$5\"" _ "$HANDOVER" "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser || true
if (
    . "$HANDOVER" &&
        FS_BASELINE_STAMP_REV=99 &&
        if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser; then
            exit 1
        fi
); then
    pass "stamp: an FS_BASELINE_STAMP_REV mismatch invalidates (#696)"
else
    fail "stamp: an FS_BASELINE_STAMP_REV mismatch invalidates (#696)"
fi
# #696 rollout leg: a stamp in the PRE-#696 6-field format (no baseline
# rev) must read invalid — the format change itself is what re-heals
# every existing install on its first plain update after the release.
# Loud setup (#710 a A4): a silently-failed write above (the || true
# guards) would otherwise validate a MISSING stamp — rc 1 reads
# "invalid" and the leg passes without ever exercising the 6-field
# shape (the vacuous-pass class the wave's own #211 b W12 comment
# warns about).
_112_stampfile=$(ls "$_112_dir/stamps"/*.stamp 2>/dev/null || true)
if [ -n "$_112_stampfile" ]; then
    printf '%s\n' '/srv/some-project-area-max-mustermann/projects|ocuser|ocgroup|1|off|devuser' >"$_112_stampfile"
else
    fail "stamp: rollout leg setup lost the stamp file (write above failed)"
fi
if (. "$HANDOVER" && if ddev_handover_stamp_valid "/srv/some-project-area-max-mustermann/projects" ocuser ocgroup devuser; then exit 1; fi); then
    pass "stamp: a legacy 6-field stamp reads invalid (#696 rollout)"
else
    fail "stamp: a legacy 6-field stamp reads invalid (#696 rollout)"
fi
check_live "ddev-handover: the stamp record carries FS_BASELINE_STAMP_REV (#696)" "$HANDOVER" \
    -qF '|$FS_BASELINE_STAMP_REV'
rm -rf "$_112_dir"
unset OPK_HANDOVER_STAMP_DIR

# --- stamp completeness gate (#568 a D2) -------------------------------------
# ddev_handover_root owns the stamp: a COMPLETED pass writes it, a
# partial pass must NOT (per-entry chmod/chown failures surface as the
# worker's exit code, xargs aggregates rc, the stamp gate refuses) —
# the "the next update rescans and heals" warn lines are only true
# without a stamp over a partial pass. Both legs functional, sandboxed
# stamp dir, stderr captured the way an operator sees it.
D2_dir=$(mktemp -d)
mkdir -p "$D2_dir/stamps" "$D2_dir/ok/proj/.ddev" "$D2_dir/ok/proj/config/system" \
    "$D2_dir/part/proj/.ddev" "$D2_dir/part/proj/config/system"
printf 'type: typo3\n' >"$D2_dir/ok/proj/.ddev/config.yaml"
printf 'type: typo3\n' >"$D2_dir/part/proj/.ddev/config.yaml"
# Complete leg: same-owner chown is a permitted no-op even
# unprivileged, so every arm succeeds and the pass is complete.
D2_OK_RC=0
OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" OPK_DDEV_HANDOVER_LIB="$HANDOVER" \
    sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" \
    _ "$HANDOVER" "$D2_dir/ok" >/dev/null 2>&1 || D2_OK_RC=$?
if [ "$D2_OK_RC" -eq 0 ] &&
    (. "$HANDOVER" && OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" &&
        ddev_handover_stamp_valid "$D2_dir/ok" "$(id -un)" "$(id -gn)" "$(id -un)"); then
    pass "D2: completed pass writes the stamp (best-effort rc kept 0)"
else
    fail "D2: completed pass must write the stamp (rc=$D2_OK_RC)"
fi
# Partial leg: a group the test user cannot chown to makes the pair
# arm fail (the warn arm), the worker exits 1, xargs aggregates —
# rc stays 0 (best-effort continues) but NO stamp may exist.
D2_PART_RC=0
OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" OPK_DDEV_HANDOVER_LIB="$HANDOVER" \
    sh -c ". \"\$1\" && ddev_handover_root \"\$2\" ocuser ocgroup devuser" \
    _ "$HANDOVER" "$D2_dir/part" >"$D2_dir/part.out" 2>&1 || D2_PART_RC=$?
if [ "$D2_PART_RC" -eq 0 ] &&
    grep -q 'stamp NOT written' "$D2_dir/part.out" &&
    ! (. "$HANDOVER" && OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" &&
        ddev_handover_stamp_valid "$D2_dir/part" ocuser ocgroup devuser); then
    pass "D2: partial pass warns and stays unstamped (next update rescans)"
else
    fail "D2: partial pass must not carry a completed stamp (rc=$D2_PART_RC out=$(cat "$D2_dir/part.out" 2>/dev/null | head -3))"
fi
# b Y2 leg: a worker re-source failure must cost the STAMP too (the
# completed-pass contract): drive ddev_handover_root with a lib that
# passes the -f guard but cannot be sourced (a chmod-000 scratch copy)
# — the worker exits non-zero, xargs folds 123, the gate withholds the
# stamp and the warns name the rescan. Root-hermetic (#859): root
# sources through the 000 lib (CAP_DAC_OVERRIDE) and the re-source
# failure never arises there — the family is uid-gated with disclosed
# skip rows (the partial leg's class).
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$D2_dir/y2/proj/.ddev" "$D2_dir/y2/proj/config/system" "$D2_dir/y2lib"
    printf 'type: typo3\n' >"$D2_dir/y2/proj/.ddev/config.yaml"
    cp "$HANDOVER" "$D2_dir/y2lib/lib.sh"
    chmod 000 "$D2_dir/y2lib/lib.sh"
    D2_Y2_RC=0
    OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" OPK_DDEV_HANDOVER_LIB="$D2_dir/y2lib/lib.sh" \
        sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" \
        _ "$HANDOVER" "$D2_dir/y2" >"$D2_dir/y2.out" 2>&1 || D2_Y2_RC=$?
    if [ "$D2_Y2_RC" -eq 0 ] &&
        grep -q 'stamp NOT written' "$D2_dir/y2.out" &&
        ! (. "$HANDOVER" && OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" &&
            ddev_handover_stamp_valid "$D2_dir/y2" "$(id -un)" "$(id -gn)" "$(id -un)"); then
        pass "Y2: a skipped entry (re-source failure) withholds the stamp (next update rescans)"
    else
        _y2cap="$(head -3 "$D2_dir/y2.out" 2>/dev/null)"
        fail "Y2: re-source failure must not stamp a completed pass (rc=$D2_Y2_RC out=$_y2cap)"
    fi
    # Y2 bash leg: under dash the failed special builtin aborts the worker
    # BEFORE the || arm (no-stamp by accident); bash-as-sh aborts the same
    # way (verified empirically, ENOENT and EACCES both — the arm is dead
    # code in every kit shape, kept honest + defensive). This leg pins the
    # CONTRACT under the second shell family: whatever the failure mode, a
    # re-source failure must never end in a completed-pass stamp.
    # bash is not POSIX-baseline: a host without it cannot run the
    # bash-as-sh arm at all, and shrinking the stub would silently fall
    # through to the host sh — the WRONG family, a vacuous pin. The leg
    # discloses a skip row like the root gate below instead (#955).
    if command -v bash >/dev/null 2>&1; then
        mkdir -p "$D2_dir/shbash"
        ln -s "$(command -v bash)" "$D2_dir/shbash/sh"
        D2_Y2B_RC=0
        OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" OPK_DDEV_HANDOVER_LIB="$D2_dir/y2lib/lib.sh" \
            PATH="$D2_dir/shbash:$PATH" \
            sh -c ". \"\$1\" && ddev_handover_root \"\$2\" \"\$(id -un)\" \"\$(id -gn)\" \"\$(id -un)\"" \
            _ "$HANDOVER" "$D2_dir/y2" >"$D2_dir/y2b.out" 2>&1 || D2_Y2B_RC=$?
        if [ "$D2_Y2B_RC" -eq 0 ] &&
            grep -q 'stamp NOT written' "$D2_dir/y2b.out" &&
            ! (. "$HANDOVER" && OPK_HANDOVER_STAMP_DIR="$D2_dir/stamps" &&
                ddev_handover_stamp_valid "$D2_dir/y2" "$(id -un)" "$(id -gn)" "$(id -un)"); then
            pass "Y2/bash: re-source failure withholds the stamp under sh=bash too (abort rc path)"
        else
            _y2bcap="$(head -4 "$D2_dir/y2b.out" 2>/dev/null)"
            fail "Y2/bash: re-source failure must not stamp under sh=bash (rc=$D2_Y2B_RC out=$_y2bcap)"
        fi
    else
        echo "  SKIP  Y2/bash re-source pin needs bash on PATH (bash-as-sh runner) (#955)"
    fi
else
    echo "  SKIP  Y2 re-source pins need a non-root suite user (root sources through the 000 lib) (#859)"
    echo "  SKIP  Y2/bash re-source pin needs a non-root suite user (same 000-lib fixture) (#859)"
fi
# c V1: static presence for the re-source arm — the arm is dead code
# in every kit shell shape (the abort dominates), so no functional pin
# can discriminate an exit-0 revert; presence pins at least keep the
# warn text and the arm from silently disappearing.
check_live "Y2: re-source arm warn text present (static; dead-code defense)" \
    "$HANDOVERSH" -qF 'skipped (no stamp'
check_absent "Y2: wave-a one-line arm text gone (static)" \
    "$HANDOVERSH" -qF '.ddev entry skipped" >&2'
rm -rf "$D2_dir"

# Wiring: update.sh skips via the stamps (plain update only — --refresh
# forces) and says how to force; the STAMP ITSELF is written inside
# ddev_handover_root at the end of a completed pass (#568 a D2) — no
# caller stamps on its own anymore (install.sh, config.sh and the
# update loop all carried unconditional stamp writes, the lie D2
# removed). issue #219: --refresh rides the SAME loop (baseline arm
# loop-local) — update.sh keeps exactly one project-root loop and one
# handover call per root; comment-strip riders (#261) guard the counts.
if live_src "$UPDATE_CORE" | grep -qF '[ "$REFRESH" != true ]' &&
    live_src "$UPDATE_CORE" |
    grep -qF 'ddev_handover_stamp_valid "$root" "$OPENCODE_USER" "$NEW_OPENCODE_GROUP" "$DEFAULT_USER"; then'; then
    pass "update.sh: plain-update loop gates the skip on REFRESH + stamp_valid"
else
    fail "update.sh: plain-update loop gates the skip on REFRESH + stamp_valid"
fi
if live_src "$UPDATE_CORE" | grep -qF '_ho_announced=false' &&
    live_src "$UPDATE_CORE" | grep -qF 'if [ "$_ho_announced" = false ]'; then
    pass "update.sh: the scanning detail is printed only for roots actually scanned"
else
    fail "update.sh: the scanning detail is printed only for roots actually scanned"
fi
if live_src "$UPDATE_CORE" | grep -q 'opk update --refresh' &&
    live_src "$UPDATE_CORE" | grep -q 'config handover'; then
    pass "update.sh: skip message names both force paths"
else
    fail "update.sh: skip message names both force paths"
fi
# pr-00381 a1/a2/a7 + b1/b2 (reworked for #568 a D2, re-contracted for
# #696): the file-global presence/order pins were comment-blind and
# position-free — hoisting the arm out of the loop or commenting it out
# all stayed green. The loop-body range pin below is comment-stripped
# (#261) and asserts ZERO REFRESH gates (the #696 contract: the arm
# rides EVERY executed pass — a REFRESH wrapper around it is exactly
# the bug that left plain-update hosts unhealed), the arm itself and
# the handover call INSIDE the single loop, each EXACTLY ONCE, in
# order arm < handover, plus ZERO stamp writes (the stamp moved inside
# ddev_handover_root; a caller-side stamp write is exactly the
# regression this pin exists for). The awk end pattern is deliberately
# UNANCHORED (b1: an indent-anchored one silently captured the file
# tail after a re-nest, all pins green). A stray done-text occurrence
# is loud in EVERY placement (c1): anywhere it reds the loops==1 pin,
# and inside the range it additionally shortens this capture, which
# reds the in-body counts.
_upd_loop="$(live_src "$UPDATE_CORE" | awk '/while IFS= read -r root; do/,/done <"\$PROJECTS_CONF"/')"
_upd_gate_n="$(printf '%s\n' "$_upd_loop" | grep -c 'if \[ "\$REFRESH" = true \]; then' || true)"
_upd_arm_n="$(printf '%s\n' "$_upd_loop" | grep -c 'fs_baseline_root "\$root"' || true)"
_upd_stmp_n="$(printf '%s\n' "$_upd_loop" | grep -c 'ddev_handover_stamp_write' || true)"
check "update.sh: loop body = 0× REFRESH gate (#696) + 1× arm + handover, 0 stamp writes (${_upd_gate_n}/${_upd_arm_n}/${_upd_stmp_n} — pr-00381, a D2)" \
    sh -c '[ "$1" -eq 0 ] && [ "$2" -eq 1 ] && [ "$3" -eq 0 ]' _ "$_upd_gate_n" "$_upd_arm_n" "$_upd_stmp_n"
_upd_arm_ln="$(printf '%s\n' "$_upd_loop" | grep -n 'fs_baseline_root "\$root"' | head -1 | cut -d: -f1)"
_upd_ho_ln="$(printf '%s\n' "$_upd_loop" | grep -n 'ddev_handover_root "\$root"' | head -1 | cut -d: -f1)"
check "update.sh: in-loop order arm < handover (${_upd_arm_ln}<${_upd_ho_ln} — pr-00381 a7)" \
    sh -c '[ -n "$1" ] && [ -n "$2" ] && [ "$1" -lt "$2" ]' _ "$_upd_arm_ln" "$_upd_ho_ln"
_upd_loops_n="$(live_src "$UPDATE_CORE" | grep -c 'done <"$PROJECTS_CONF"' || true)"
check "update.sh: exactly one project-root loop (loops: $_upd_loops_n, need 1 — issue #219)" \
    [ "$_upd_loops_n" -eq 1 ]
_upd_ho_n="$(live_src "$UPDATE_CORE" | grep -c 'ddev_handover_root "$root"' || true)"
check "update.sh: handover call per root exactly once (sites: $_upd_ho_n, need 1 — issue #219)" \
    [ "$_upd_ho_n" -eq 1 ]
check_live "update.sh: refresh success line kept verbatim (issue #219 move)" "$UPDATE_CORE" \
    -qF 'ui_success "group baseline refreshed (chgrp + setgid + g+rw + default ACLs)"'
check_live "update.sh: refresh section header kept (issue #219 move)" "$UPDATE_CORE" \
    -qF 'ui_section "Refreshing group baseline"'
check_live "update.sh: routine skip hint names the valid-stamp case (#696)" "$UPDATE_CORE" \
    -qF 'skipped group-baseline re-apply (stamps valid — --refresh forces it)'
check_live "update.sh: stamp-triggered re-apply arm present (#696)" "$UPDATE_CORE" \
    -qF 'group baseline re-applied for $_ho_ran root(s)'
check_live "update.sh: stamp-triggered arm explains its trigger (#696)" "$UPDATE_CORE" \
    -qF 'invalid (no stamp yet, or ownership/mode or baseline semantics changed)'
# #710 a C8: FUNCTIONAL pin of the summary arms — drive the REAL
# update_redeploy_project_roots over a scratch conf with the stamp gate
# stubbed both ways: a stale stamp runs baseline + handover and prints
# the re-apply arm; a valid stamp skips the whole pass (the #112 cost
# win holds at runtime, not only in source greps). FILES_ROOT/LIBDIR
# point nowhere, so the sourcing loops keep the stubs defined here.
_696_dir=$(mktemp -d)
mkdir -p "$_696_dir/rootA"
# #665: a glob-bearing EXISTING root (without the update loop's glob
# arm it would ride the stale-stamp stub into the baseline — the
# count leg below reddens on exactly that).
mkdir -p "$_696_dir/opk665-gl*b"
printf '%s\n' "$_696_dir/rootA" "$_696_dir/opk665-gl*b" >"$_696_dir/conf"
_696_drive() { # $1 = the stubbed stamp_valid rc
    (
        OPK_READER_TMP_ROOTS=1
        PROJECTS_CONF="$_696_dir/conf"
        FILES_ROOT="$_696_dir/none"
        LIBDIR="$_696_dir/none"
        OPENCODE_USER=opencode
        DEFAULT_USER=devuser
        NEW_OPENCODE_GROUP=tgrp
        REFRESH=""
        export OPK_READER_TMP_ROOTS PROJECTS_CONF FILES_ROOT LIBDIR \
            OPENCODE_USER DEFAULT_USER NEW_OPENCODE_GROUP REFRESH
        ui_section() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_info() { echo "info: $*"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        log() { echo "log: $*"; }
        _696_stamp_rc="$1"
        export _696_stamp_rc
        ddev_handover_stamp_valid() { return "${_696_stamp_rc:-1}"; }
        fs_baseline_root() { echo "BASELINE-RAN: $1"; }
        ddev_handover_root() { echo "HANDOVER-RAN: $1"; }
        . "$UPDATE_CORE"
        update_redeploy_project_roots
    )
}
_696_stale=$(_696_drive 1)
_696_valid=$(_696_drive 0)
if printf '%s\n' "$_696_stale" | grep -qF "BASELINE-RAN: $_696_dir/rootA" &&
    printf '%s\n' "$_696_stale" | grep -qF "HANDOVER-RAN: $_696_dir/rootA" &&
    printf '%s\n' "$_696_stale" | grep -qF "warn: skip $_696_dir/opk665-gl*b (malformed" &&
    ! printf '%s\n' "$_696_stale" | grep -qF "BASELINE-RAN: $_696_dir/opk665-gl*b" &&
    printf '%s\n' "$_696_stale" | grep -qF 'detail: group baseline re-applied for 1 root(s)'; then
    pass "update.sh: stale stamp drives baseline+handover and the re-apply arm; glob root skipped (#710 a C8; #665)"
else
    fail "update.sh: stale-stamp functional leg (out=$_696_stale) (#710 a C8/#665)"
fi
if ! printf '%s\n' "$_696_valid" | grep -qF 'BASELINE-RAN' &&
    printf '%s\n' "$_696_valid" | grep -qF 'detail: skipped the ddev handover rescan for 1 root(s)' &&
    printf '%s\n' "$_696_valid" | grep -qF 'detail: skipped group-baseline re-apply'; then
    pass "update.sh: valid stamp skips the whole pass (functional, #112 at runtime)"
else
    fail "update.sh: valid-stamp skip leg (out=$_696_valid) (#112 at runtime)"
fi
rm -rf "$_696_dir"
# a D2 wiring: the stamp call lives ONLY inside ddev_handover_root's
# completed-pass gate — no shipped caller stamps on its own anymore
# (if-found-then-fail absence shapes, comment-stripped).
if live_src "$INSTALL_CORE" | grep -q 'ddev_handover_stamp_write'; then
    fail "install-core: no caller-side stamp write (a D2)"
else
    pass "install-core: no caller-side stamp write (a D2)"
fi
if live_src "$UPDATE_CORE" | grep -q 'ddev_handover_stamp_write'; then
    fail "update-core: no caller-side stamp write (a D2)"
else
    pass "update-core: no caller-side stamp write (a D2)"
fi
# Comment-strip riders (#261, the #244 g W1 class): commented-out lines
# stop counting; full-line comments only (#244 h W6 residual). The count
# binds the CALL FORM — the fs_baseline_root/ddev_handover_root
# discipline from PR #407 (#408): the bare name also matched the
# fail-open stub definer, so deleting one of the three real sites left
# count 3 >= 3 green while the wiring was broken; the call form matches
# only real invocations (definers, error echoes and comments cannot
# match). Since a D2 config.sh has no stamp sites at all — the exact
# count 0 replaces the old exactly-3.
_stampw_n="$(live_src "$CONFIG" | grep -c 'ddev_handover_stamp_write "' || true)"
check "config.sh: zero stamp call sites (a D2; was exactly 3 pre-D2 — #408)" \
    [ "$_stampw_n" -eq 0 ]
check_live "handover.sh: stamp dir defaults to /etc/opencode-permissions-kit/handover" \
    "$HANDOVER" \
    -qF 'OPK_HANDOVER_STAMP_DIR:-/etc/opencode-permissions-kit/handover'
if live_src "$UPDATE_CORE" | grep -qF 'ddev_handover_stamp_valid() { return 1; }' &&
    ! live_src "$UPDATE_CORE" | grep -q 'ddev_handover_stamp_write'; then
    pass "handover.sh: stamp_valid stub fails open when the lib is missing; write stub gone with its caller (a D2)"
else
    fail "handover.sh: stamp_valid stub fail-open; no write stub/call left in update-core (a D2)"
fi

# wiring: config.sh / install.sh / status.sh / hook / kit CLI
check_live "config.sh dispatches ddev-settings" "$CONFIG" -q 'ddev-settings)'
if live_src "$CONFIG" | grep -q 'ddev_settings_status' &&
    live_src "$CONFIG" | grep -q 'ddev_settings_apply'; then
    pass "config.sh ddev-settings has status + apply"
else
    fail "config.sh ddev-settings has status + apply"
fi
check_live "config.sh ddev-settings re-stamps install.conf" "$CONFIG" -q 'update_install_conf_ddev_owned'
check_live "config.sh menu offers ddev-settings" "$CONFIG" -q 'ddev-settings: dev-owned projects on/off'
check_live "install.sh parses --ddev-settings" "$INSTALL" -q -- '--ddev-settings'
check_live "install.sh defaults to dev-owned (DDEV_DEV_OWNED=true)" "$INSTALL" -qF 'DDEV_DEV_OWNED=true'
check_live "install.sh stamps DDEV_DEV_OWNED into install.conf" "$INSTALL_CORE" -qF 'DDEV_DEV_OWNED=$DDEV_DEV_OWNED'
_dsetq_n="$(live_src "$INSTALL_CORE" | grep -c 'ddev settings management? (dev-owned projects)' || true)"
check "install.sh asks the ddev-settings question (standard + advanced; question sites: $_dsetq_n, need >=2)" \
    [ "$_dsetq_n" -ge 2 ]
check_live "status.sh reports the ddev settings mode" "$STATUS_CORE" -q 'ddev settings'
check_live "hook hint mentions the dev-owned effect" "$FUNC" -q 'disable_settings_management:'
check_live "kit CLI usage documents ddev-settings" "$KIT" -q 'ddev-settings on|off|status'
check_live "install.sh passes DEFAULT_USER to the handover" \
    "$INSTALL_CORE" \
    -qF 'ddev_handover_root "$root" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"'
check_live "update.sh passes DEFAULT_USER to the handover" \
    "$UPDATE_CORE" \
    -qF 'ddev_handover_root "$root" "$OPENCODE_USER" "$NEW_OPENCODE_GROUP" "$DEFAULT_USER"'
check_live "config.sh passes DEFAULT_USER to the handover" \
    "$CONFIG" \
    -qF 'ddev_handover_root "$p" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"'
rm -rf "$HWORK"

# --- 8. status.sh reporting ----------------------------------------------------
check_live "status.sh reports ddev-as-opencode state" "$STATUS_CORE" -q 'ddev-as-opencode'

# --- 8b. config.sh ui.sh fallback (0.0.45c C9) ----------------------------------
# The body calls ui_have/ui_atten (projects list) and ui_confirm/ui_menu/
# ui_ask (interactive flows); the fallback block must define them all —
# the old block died rc 127 ("ui_have: not found") at the first list on
# an install whose library predates ui.sh, contradicting its own
# "keeps config.sh working" comment.
_cfgfb=$(sed -n '/^    ui_info() {/,/^    UI_GREEN=/p' "$CONFIG")
if [ -n "$_cfgfb" ]; then
    if printf '%s\n' "$_cfgfb" | grep -q 'ui_have()' &&
        printf '%s\n' "$_cfgfb" | grep -q 'ui_atten()' &&
        printf '%s\n' "$_cfgfb" | grep -q 'ui_confirm()' &&
        printf '%s\n' "$_cfgfb" | grep -q 'ui_menu()' &&
        printf '%s\n' "$_cfgfb" | grep -q 'ui_ask()'; then
        pass "config.sh ui.sh fallback defines every helper the body calls (C9)"
    else
        fail "config.sh ui.sh fallback defines every helper the body calls (C9)"
    fi
else
    fail "config.sh ui.sh fallback block extractable (C9)"
fi

# --- 9. Makefile + CI wiring ---------------------------------------------------
# Chain membership via the wrapped test: span (issue #464): a bare grep
# would also match the suite's .PHONY continuation line and pass without
# chain membership -- the awk span reads the test: block only.
_test_chain="$(test_chain "$MAKEFILE")"
echo "$_test_chain" | grep -qxF 'test-ddev-as-opencode' &&
    pass "Makefile has a test-ddev-as-opencode target in the test: list" ||
    fail "Makefile has a test-ddev-as-opencode target in the test: list"
check_live "test-unit.yml run step mentions the new test" "$TEST_CI" -q 'test-ddev-as-opencode.sh'
check "bin/ddev-as-opencode is executed by path (git 100755)" \
    sh -c '[ "$(git -C "$2" ls-files -s -- files/opencode-permissions-kit-lib/bin/ddev-as-opencode | cut -d" " -f1)" = "100755" ]' _ x "$SCRIPT_DIR/../.."

# --- Summary -------------------------------------------------------------------
echo ""
echo "========================================"
echo "  ${GREEN}Passed: $passed${NC}"
# describe probe rides sudo -n like every probe (0.0.44b W16/V22)
grep -q -- 'sudo -n -u opencode' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ddev-terminal.sh" &&
    pass "describe probe uses sudo -n (V22)" ||
    fail "describe probe uses sudo -n (V22)"
# --- #211 a F14: handover lines honest about pair failures -----------------------
# The root-run handover pairs were `|| true`-silent with unconditional
# success echoes — a partial handover (EPERM, immutable flag) reported
# as done. The pairs stay best-effort (self-heal on the next rescan)
# but the line now tells the truth. Extract the REAL site-1 block (in
# _dhr_entry_one since #479 a F12 — 8-space level) and drive it with
# stubbed chmod/chown; sites 2/3 are wiring-grepped.
_f14_block="$(sed -n '/^        _dhr_ok=true$/,/^        fi$/p' "$HANDOVER")"
if [ -n "$_f14_block" ]; then
    pass "dhr handover pair block extractable (#211 a F14)"
    _f14_run() {
        # The sandbox sources the real lib (definitions-only) so the
        # block's scrub helper is the REAL one (#925 D7); the stubs are
        # defined AFTER the source so they keep overriding.
        F14MODE="$1" HANDOVER="$HANDOVER" sh -c '
            . "$HANDOVER"
            dhr_d="/x/dir"; dhr_user=oc; dhr_group=g
            dhr_show=$(_ddev_handover_show "$dhr_d")
            chmod() { [ "$F14MODE" = chmodfail ] && return 1; return 0; }
            chown() { [ "$F14MODE" = chownfail ] && return 1; return 0; }
            eval "$1"
        ' sh "$_f14_block" 2>&1
    }
    _out=$(_f14_run ok) || true
    case "$_out" in
        *".ddev handover: /x/dir -> oc"*) pass "healthy pair: success line (#211 a F14)" ;;
        *) fail "healthy pair: success line (got: $_out)" ;;
    esac
    _out=$(_f14_run chmodfail) || true
    case "$_out" in
        *"warn: .ddev handover incomplete"*) pass "chmod failure: warn, no success line (#211 a F14)" ;;
        *) fail "chmod failure: warn (got: $_out)" ;;
    esac
    _out=$(_f14_run chownfail) || true
    case "$_out" in
        *"warn: .ddev handover incomplete"*) pass "chown failure: warn, no success line (#211 a F14)" ;;
        *) fail "chown failure: warn (got: $_out)" ;;
    esac
else
    fail "dhr handover pair block extractable (#211 a F14)"
fi
grep -q 'warn: dev-owned handback incomplete' "$HANDOVER" &&
    pass "dhb site honest too (#211 a F14 sweep)" ||
    fail "dhb site honest too (#211 a F14 sweep)"
grep -q 'warn: ddev settings handover incomplete' "$HANDOVER" &&
    pass "dhp site honest too (#211 a F14 sweep)" ||
    fail "dhp site honest too (#211 a F14 sweep)"

# --- #211 b W9: the four single-inode pairs the a F14 sweep missed ----------------
# Same shape, one inode: chown+chmod || true with an unconditional
# success echo (project-root handback/handover x3, dev-owned root-inode
# handback). Extract the typo3-bootstrap site and drive it; the other
# three are wiring-grepped by their warn lines. The 1,12p bound tracks
# the block's physical lines (the #925 row wrap grew it by one;
# re-count on any re-nest).
_w9_block="$(sed -n '/^                _dhq_ok=true$/,/^                fi$/p' "$HANDOVER" | sed -n '1,12p')"
if [ -n "$_w9_block" ] && printf '%s' "$_w9_block" | grep -q 'project-root handover:'; then
    pass "typo3-bootstrap pair block extractable (#211 b W9)"
    _w9_run() {
        # Sandbox sources the real lib + sets the display twin like the
        # function top does (#925 D7); stubs AFTER the source so they
        # keep overriding.
        W9MODE="$1" HANDOVER="$HANDOVER" sh -c '
            . "$HANDOVER"
            dhq_proj=/x/p; dhq_user=oc; dhq_group=g
            dhq_show=$(_ddev_handover_show "$dhq_proj")
            chmod() { [ "$W9MODE" = chmodfail ] && return 1; return 0; }
            chown() { [ "$W9MODE" = chownfail ] && return 1; return 0; }
            # #703 sandbox twin of the sticky strip: the extracted
            # block calls it after the numeric chmod; a failed strip
            # must fold into the warn arm like the chown/chmod pair.
            _ddev_heal_unsticky() { [ "$W9MODE" = stickyfail ] && return 1; return 0; }
            eval "$1"
        ' sh "$_w9_block" 2>&1
    }
    _out=$(_w9_run ok) || true
    case "$_out" in
        *"project-root handover: /x/p -> oc"*) pass "healthy pair: success line (#211 b W9)" ;;
        *) fail "healthy pair: success line (got: $_out)" ;;
    esac
    _out=$(_w9_run chmodfail) || true
    case "$_out" in
        *"warn: project-root handover incomplete"*) pass "chmod failure: warn, no success line (#211 b W9)" ;;
        *) fail "chmod failure: warn (got: $_out)" ;;
    esac
    _out=$(_w9_run chownfail) || true
    case "$_out" in
        *"warn: project-root handover incomplete"*) pass "chown failure: warn, no success line (#211 b W9)" ;;
        *) fail "chown failure: warn (got: $_out)" ;;
    esac
    _out=$(_w9_run stickyfail) || true
    case "$_out" in
        *"warn: project-root handover incomplete"*) pass "sticky strip failure: warn, no success line (#703)" ;;
        *) fail "sticky strip failure: warn (got: $_out)" ;;
    esac
else
    fail "typo3-bootstrap pair block extractable (#211 b W9)"
fi
# Guarded count (#260, the #244 f W1 class; #244 h W4): zero matches
# (a warn-wording change in the shipped script) aborted the suite under
# set -e before the -ge 3 FAIL could record.
# Comment-strip rider (#261, the #244 g W1 class): commented-out warn
# lines must not count; full-line comments only (#244 h W6 residual).
_n_w9=$(live_src "$HANDOVER" | grep -c 'warn: project-root hand\(back\|over\) incomplete' || true)
[ "$_n_w9" -ge 3 ] &&
    pass "all three project-root warn lines present (#211 b W9)" ||
    fail "all three project-root warn lines present (got $_n_w9) (#211 b W9)"

# issue #810: all five dev-owned-flag retry hints carry the sudo spelling
# of the update remediation (count 5 = the three single-line hints, the
# continuation line of the wrapped one, and the #994 D8 post-write
# assertion's unflagged warn — the class sweep found the wrapped fourth
# site the issue table missed). A re-wrap that splits a fragment shifts
# the count and names itself here.
_n_810=$(live_src "$HANDOVER" | grep -c 'sudo opk update --refresh' || true)
[ "$_n_810" -eq 5 ] &&
    pass "all five dev-owned-flag retry hints carry 'sudo opk update --refresh' (issue #810)" ||
    fail "dev-owned-flag retry hint sudo spelling drifted (got $_n_810 of 5) (issue #810)"
grep -q 'warn: dev-owned handback incomplete for $dhb_show (root inode' "$HANDOVER" &&
    pass "root-inode handback warn line present (#211 b W9)" ||
    fail "root-inode handback warn line present (#211 b W9)"

# #285 pin-of-the-pin: the handler-before-resolution order pins walk
# comment-stripped copies -- commenting out a whole handler block
# (disable-by-edit: doc comment through its fi) must flip the pin RED.
# Executed on scratch copies; the unsabotaged controls are the order
# pins above (green every suite run).
CB285=$(mktemp -d)
for _h in --opk-ensure-shared --opk-devowned-flag; do
    sed "/${_h}/,/^fi\$/ s/^/#/" "$HELPER" >"$CB285/helper-$_h"
    if live_src "$CB285/helper-$_h" |
        awk -v pat="$_h" '$0 ~ pat {h=NR} /DDEV=""/{d=NR} END{exit !(h>0 && d>0 && h<d)}'; then
        fail "#285: order pin green with the $_h handler commented out (comment-blind)"
    else
        pass "#285: order pin reds with the $_h handler commented out"
    fi
done
rm -rf "${CB285:?}"

# (#328 a A1) probe-hardening pin: a QUOTED mktemp receiver must not
# dodge the completeness probe -- the original ERE required =( adjacent
# and CB285="$(mktemp -d)" slipped past it (executed failure path: a
# planted quoted receiver in a scratch copy of this file must redden
# the probe, with the message naming the plant).
_orc_plant="$TMPDIR/recv-probe-copy.$$.sh"
cp -- "$(readlink -f "$0")" "$_orc_plant"
printf '%s\n' 'QUOTEDPLANT="$(mktemp -d)"' >>"$_orc_plant"
if _opk_recv_check "$_orc_plant" 2>"$TMPDIR/recv-probe-err.$$"; then
    fail "receiver completeness: quoted mktemp receiver invisible to the probe (#328 a A1)"
else
    if grep -qF 'QUOTEDPLANT' "$TMPDIR/recv-probe-err.$$"; then
        pass "receiver completeness: quoted mktemp receiver caught and named (#328 a A1)"
    else
        fail "receiver completeness reds but does not name the quoted plant (#328 a A1)"
    fi
fi
rm -f -- "$_orc_plant" "${TMPDIR:?}/recv-probe-err.$$"

# --- #946: readability joins (helper conf/lib, terminal resolvers) ----------
# Construct pins over the shipped files (root-independent): the helper
# runs as the agent user (its own uid gate), so the caller-side joins
# are exact -- install.conf + the ddev-handover lib = 2; the
# ddev-terminal resolvers (developer's interactive shell) = 2. A
# deletion of any single join drops its count and reds.
_dao946_pos="$(live_src "$HELPER" | grep -c '\[ -r "' || true)"
_dt946_pos="$(live_src "$FUNC" | grep -c '\[ -r "' || true)"
if [ "$_dao946_pos" -eq 2 ] && [ "$_dt946_pos" -eq 2 ]; then
    pass "readability joins: ddev-as-opencode (2) + ddev-terminal (2) present (#946)"
else
    fail "readability joins: site count drifted (helper=$_dao946_pos want=2, terminal=$_dt946_pos want=2) (#946)"
fi

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}Failed: $failures${NC}"
    exit 1
fi
echo "  All ddev-as-opencode tests passed."
echo ""
