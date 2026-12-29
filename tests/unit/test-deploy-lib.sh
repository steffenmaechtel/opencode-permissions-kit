#!/bin/sh
# Unit tests for sh/deploy-lib.sh (0.0.41d wave): the shared library
# deployment manifest that replaced install.sh's and update.sh's
# twin cp/chmod listings.
#   - happy path: every manifest entry lands in <libdir> with its mode
#     (440 sudoers.template, 755 commands, 644 sourced libs/tui)
#   - a bad tree-root is rejected before anything is written
#   - a partial tree fails LOUD on the first missing source (a broken
#     fetch cannot half-deploy silently)
#   - "-" entries (jsonc templates) deploy without an explicit chmod
# Runs as the CURRENT user (DL_SUDO="") against the real checkout —
# no root.
# Run: sh tests/unit/test-deploy-lib.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$REPO/files/opencode-permissions-kit-lib/sh/deploy-lib.sh"
# Shared harness (issue #394): pass/fail, colors, counters live in
# lib/harness.sh now. The local check() below deliberately SHADOWS the
# harness form -- it suppresses the checked command's output; keep it
# (review #398 a F2: the shadow is intentional, the generic wording was
# false here).
. "$SCRIPT_DIR/lib/harness.sh"

check() {
    _d="$1"
    shift
    # F6 parity with the harness form (round A B6): an empty command
    # fails loud instead of vacuously passing through the redirection-
    # only null command.
    if [ "$#" -eq 0 ]; then
        fail "$_d (check: no command given)"
        return
    fi
    if "$@" >/dev/null 2>&1; then pass "$_d"; else fail "$_d"; fi
}

mode_is() {
    [ "$(stat -c %a "$1")" = "$2" ]
}

# Loud scratch guard (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new must abort instead of degenerating fixture writes.
WORK="$(work_new)" || {
    echo "deploy-lib tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
LIBD="$WORK/libdir"

# --- 1. happy path ----------------------------------------------------------

_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    lib_deploy "$REPO/files" "$LIBD" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=0*) pass "happy: rc=0" ;; *) fail "happy: rc (got [$_dl_out])" ;; esac

_manifest_n=$(sed -n "/<<'DL_MANIFEST'/,/^DL_MANIFEST\$/p" "$LIB" |
    sed -e '1d' -e '$d' | grep -v '^#' | awk 'NF' | wc -l)
_deployed_n=$(find "$LIBD" -type f | wc -l)
if [ "$_deployed_n" = "$_manifest_n" ]; then
    pass "happy: all $_manifest_n manifest entries deployed"
else
    fail "happy: entry count (manifest $_manifest_n vs deployed $_deployed_n)"
fi

check "mode: sudoers.template 440" mode_is "$LIBD/templates/sudoers.template" 440
check "mode: bin/opk 755" mode_is "$LIBD/bin/opk" 755
check "mode: bin/opencode-as-opencode 755" mode_is "$LIBD/bin/opencode-as-opencode" 755
check "mode: sh/staged-write.sh 644" mode_is "$LIBD/sh/staged-write.sh" 644
check "mode: sh/sudoers-deploy.sh 644" mode_is "$LIBD/sh/sudoers-deploy.sh" 644
check "mode: sh/deploy-lib.sh 644 (self-deploy)" mode_is "$LIBD/sh/deploy-lib.sh" 644
check "mode: sh/log.sh 644 (sourced lib, #377 F2)" mode_is "$LIBD/sh/log.sh" 644
check "mode: sh/ui.sh 644 (sourced lib, #377 F2)" mode_is "$LIBD/sh/ui.sh" 644
check "mode: sh/advisories.sh 644 (sourced lib, #377 F2)" mode_is "$LIBD/sh/advisories.sh" 644
check "mode: sh/shell-warn.sh 644 (sourced lib, #377 F2)" mode_is "$LIBD/sh/shell-warn.sh" 644
check "mode: management/config.sh 755" mode_is "$LIBD/management/config.sh" 755
check "mode: tui/tui.json 644" mode_is "$LIBD/tui/tui.json" 644
check "mode: py/tui-register.py 755" mode_is "$LIBD/py/tui-register.py" 755
check '"-" entry: templates/opencode.jsonc deployed (mode follows source)' \
    test -f "$LIBD/templates/opencode.jsonc"
# The host notes are read by the AGENT user (#721): the world-read
# bit is the contract, so the mode is explicit 644, not the "-" the
# data templates carry. Discrimination boundary: a fresh checkout is
# 644 already, so this row tells wrong EXPLICIT modes apart but not a
# regression to "-" there (kit-managed checkouts carry 664) -- the
# manifest text is pinned in tests/unit/test-agents-host-notes.sh.
check "mode: templates/AGENTS-HOST.md 644 (agent-readable host notes)" \
    mode_is "$LIBD/templates/AGENTS-HOST.md" 644

# --- 2. bad tree-root -------------------------------------------------------

_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    lib_deploy "$WORK" "$WORK/lib2" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=1*) pass "bad root: rc=1" ;; *) fail "bad root: rc (got [$_dl_out])" ;; esac
case "$_dl_out" in *"does not contain opencode-permissions-kit-lib"*) pass "bad root: loud message" ;; *) fail "bad root: message" ;; esac
check "bad root: nothing written" test ! -e "$WORK/lib2"

# --- #1075 pr 2: the lib_deploy refusal rows render the invocation-path twin --
# $_dl_root/$_dl_src are SCRIPT_DIR/FILES_ROOT-class invocation paths — the
# operator chooses the invocation location. A4 charset strip (path-shaped,
# pr-01066 a A4). Both refusal rows driven REAL over an ESC-named root:
# the bad-root row fires with the lib dir absent, the missing-source row
# with the dir present but the first manifest entry missing. The captures are the refusal rows only — the
# absence legs are sound unscoped.
_dl2_esc="$WORK/esc$(printf '\033')root"
_dl2_rc=0
_dl2_out="$(DL_SUDO="" sh -c '
    DL_SUDO=""
    export DL_SUDO
    . "$1"
    lib_deploy "$2" "$3" 2>&1
' _ "$LIB" "$_dl2_esc/a" "$WORK/lib-p2")" || _dl2_rc=$?
if [ "$_dl2_rc" -eq 1 ] &&
    printf '%s' "$_dl2_out" | grep -qF "error: lib_deploy: '$WORK/esc?root/a' does not contain opencode-permissions-kit-lib/" &&
    ! printf '%s' "$_dl2_out" | grep -q "$(printf '\033')"; then
    pass "lib_deploy bad-root row: ESC invocation path renders the scrubbed twin (#1075 pr 2)"
else
    fail "lib_deploy bad-root ESC scrub broken (rc=$_dl2_rc out=$(printf '%s' "$_dl2_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
mkdir -p "${_dl2_esc:?}/a/opencode-permissions-kit-lib"
_dl3_rc=0
_dl3_out="$(DL_SUDO="" sh -c '
    DL_SUDO=""
    export DL_SUDO
    . "$1"
    lib_deploy "$2" "$3" 2>&1
' _ "$LIB" "$_dl2_esc/a" "$WORK/lib-p2b")" || _dl3_rc=$?
if [ "$_dl3_rc" -eq 1 ] &&
    printf '%s' "$_dl3_out" | grep -qF "error: lib_deploy: missing source: $WORK/esc?root/a/" &&
    ! printf '%s' "$_dl3_out" | grep -q "$(printf '\033')"; then
    pass "lib_deploy missing-source row: ESC invocation path renders the scrubbed twin (#1075 pr 2)"
else
    fail "lib_deploy missing-source ESC scrub broken (rc=$_dl3_rc out=$(printf '%s' "$_dl3_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "lib_deploy arms the root display twin (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_dl_root_show="$(printf'
check_live "lib_deploy arms the source display twin per entry (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_dl_src_show="$(printf'
check_live "lib_deploy bad-root row renders the twin (row pin, #1075 pr 2)" \
    "$LIB" -Fq "error: lib_deploy: '\$_dl_root_show' does not contain"
check_live "lib_deploy missing-source row renders the twin (row pin, #1075 pr 2)" \
    "$LIB" -Fq 'error: lib_deploy: missing source: $_dl_src_show'
# Drive (the pr-01085 round-a A3/D9 row): the destination refusal — the
# invocation-chosen deploy target ($_dl_lib) carries the ESC (its prefix
# rides into every $_dl_dst), the source is present, and a DIRECTORY is
# planted at the first manifest entry's destination. The capture is the
# refusal row only — the absence leg is sound unscoped.
_dl4_root="$WORK/dl4-root"
mkdir -p "$_dl4_root/opencode-permissions-kit-lib/management"
printf 'fixture-body\n' >"$_dl4_root/opencode-permissions-kit-lib/management/config.sh"
_dl4_lib="$WORK/lib-p2d/esc$(printf '\033')lib"
mkdir -p "${_dl4_lib:?}/management/config.sh"
_dl4_rc=0
_dl4_out="$(DL_SUDO="" sh -c '
    DL_SUDO=""
    export DL_SUDO
    . "$1"
    lib_deploy "$2" "$3" 2>&1
' _ "$LIB" "$_dl4_root" "$_dl4_lib")" || _dl4_rc=$?
if [ "$_dl4_rc" -eq 1 ] &&
    printf '%s' "$_dl4_out" | grep -qF "error: lib_deploy: destination '$WORK/lib-p2d/esc?lib/management/config.sh' is a directory" &&
    ! printf '%s' "$_dl4_out" | grep -q "$(printf '\033')"; then
    pass "lib_deploy destination row: ESC invocation path renders the scrubbed twin (#1085 a A3)"
else
    fail "lib_deploy destination ESC scrub broken (rc=$_dl4_rc out=$(printf '%s' "$_dl4_out" | tr -d '\000-\037\177')) (#1085 a A3)"
fi
check_live "lib_deploy destination row renders the twin (row pin, #1085 a A3)" \
    "$LIB" -Fq "error: lib_deploy: destination '\$_dl_dst_show' is a directory"
check_live "lib_deploy arms the destination display twin (construct pin, #1085 a A3)" \
    "$LIB" -Fq '_dl_dst_show="$(printf'

# --- 3. partial tree fails on the first missing source ----------------------

PART="$WORK/partial"
mkdir -p "$PART/opencode-permissions-kit-lib/management"
cp "$REPO/files/opencode-permissions-kit-lib/management/config.sh" "$PART/opencode-permissions-kit-lib/management/"
_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    lib_deploy "$PART" "$WORK/lib3" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=1*) pass "partial tree: rc=1" ;; *) fail "partial tree: rc (got [$_dl_out])" ;; esac
case "$_dl_out" in *"missing source"*) pass "partial tree: names the missing source" ;; *) fail "partial tree: message" ;; esac

# --- 4. atomic per-entry deploy (0.0.49a W2) ---------------------------------
# The #163 class on the kit's own scripts: a cp killed mid-write over
# bin/opk or management/update.sh used to leave a truncated script with
# intact mode bits. Pins mirror test-secure-binary 5b/5c: the OLD entry
# must survive a killed cp and a failing mv byte-identical, no temp
# left behind — plus the mode-before-mv ordering (sudoers.template is
# 440 at the moment its name appears, never a cp-natural 644).

ATD="$WORK/atomic"
mkdir -p "$ATD/lib/management"
printf 'OLD-ENTRY-BYTES\n' >"$ATD/lib/management/config.sh"

# 4a. killed cp: partial bytes into the temp, then die — old entry
# survives, temp cleaned.
mkdir -p "$WORK/killing-cp-bin"
cat >"$WORK/killing-cp-bin/cp" <<'KILLCP'
#!/bin/sh
[ "$#" -ge 2 ] || exit 1
head -c 4 "$1" > "$2" || exit 1
exit 1
KILLCP
chmod +x "$WORK/killing-cp-bin/cp"
_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    PATH="$WORK/killing-cp-bin:$PATH"
    export DL_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    lib_deploy "$REPO/files" "$ATD/lib" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=1*) pass "atomic: killed cp fails the deploy rc=1" ;; *) fail "atomic: killed cp rc (got [$_dl_out])" ;; esac
case "$_dl_out" in *"lib_deploy: staging failed (cp)"*) pass "atomic: killed cp names its cause" ;; *) fail "atomic: killed cp message" ;; esac
check "atomic: killed cp leaves the OLD entry byte-identical (W2)" \
    sh -c '[ "$(cat "$1")" = "OLD-ENTRY-BYTES" ]' _ "$ATD/lib/management/config.sh"
check "atomic: killed cp leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -name "*.tmp.*" -print)" ]' _ "$ATD/lib"

# 4b. failing mv: the copy+chmod landed in the temp, the rename dies —
# old entry survives, temp cleaned.
mkdir -p "$WORK/failing-mv-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/failing-mv-bin/mv"
chmod +x "$WORK/failing-mv-bin/mv"
_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    PATH="$WORK/failing-mv-bin:$PATH"
    export DL_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    lib_deploy "$REPO/files" "$ATD/lib" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=1*) pass "atomic: failing mv fails the deploy rc=1" ;; *) fail "atomic: failing mv rc (got [$_dl_out])" ;; esac
case "$_dl_out" in *"lib_deploy: flip failed (mv)"*) pass "atomic: failing mv names its cause" ;; *) fail "atomic: failing mv message" ;; esac
check "atomic: failing mv leaves the OLD entry byte-identical" \
    sh -c '[ "$(cat "$1")" = "OLD-ENTRY-BYTES" ]' _ "$ATD/lib/management/config.sh"
check "atomic: failing mv cleans its temp up" \
    sh -c '[ -z "$(find "$1" -name "*.tmp.*" -print)" ]' _ "$ATD/lib"

# 4b2. failing chmod (the bare-arm census fix): the copy landed in the
# temp, the mode leg dies on the FIRST mode-carrying entry — the old
# entry survives byte-identical, the temp is cleaned, and the arm names
# its cause (it refused bare — rm + return 1, rc-only loudness — before
# the row). The stub bin carries chmod ONLY: the loop's cp and the
# arm's cleanup rm stay real (the mkdir before the loop is unaffected).
mkdir -p "$WORK/failing-chmod-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/failing-chmod-bin/chmod"
chmod +x "$WORK/failing-chmod-bin/chmod"
_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    PATH="$WORK/failing-chmod-bin:$PATH"
    export DL_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    lib_deploy "$REPO/files" "$ATD/lib" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=1*) pass "atomic: failing chmod fails the deploy rc=1" ;; *) fail "atomic: failing chmod rc (got [$_dl_out])" ;; esac
case "$_dl_out" in *"lib_deploy: mode apply failed (chmod)"*) pass "atomic: failing chmod names its cause" ;; *) fail "atomic: failing chmod message" ;; esac
check "atomic: failing chmod leaves the OLD entry byte-identical" \
    sh -c '[ "$(cat "$1")" = "OLD-ENTRY-BYTES" ]' _ "$ATD/lib/management/config.sh"
check "atomic: failing chmod cleans its temp up" \
    sh -c '[ -z "$(find "$1" -name "*.tmp.*" -print)" ]' _ "$ATD/lib"

# 4c. mode-before-mv ordering: a capturing mv stub records the staged
# temp's mode at rename time. sudoers.template (checkout mode 664,
# deployed 440) must be 440 AT the mv — under a reverted cp-then-chmod
# the temp would still carry the cp-natural 644.
mkdir -p "$WORK/capture-mv-bin"
MV_REAL="$(command -v mv)"
MODE_CAPT="$WORK/mv-modes.txt"
export MV_REAL MODE_CAPT
cat >"$WORK/capture-mv-bin/mv" <<'CAPMV'
#!/bin/sh
# capture the staged temp's mode at rename time — the SOURCE is the
# last-but-one argument (`mv -f src dst` puts -f first)
_cap_src=
_cap_prev=
for _cap_a in "$@"; do
    _cap_prev=$_cap_src
    _cap_src=$_cap_a
done
printf '%s %s\n' "$(stat -c %a "$_cap_prev" 2>/dev/null || echo none)" "$_cap_prev" >> "$MODE_CAPT"
exec "$MV_REAL" "$@"
CAPMV
chmod +x "$WORK/capture-mv-bin/mv"
ATD2="$WORK/atomic2"
_dl_out=$(
    DL_SUDO=""
    export DL_SUDO
    PATH="$WORK/capture-mv-bin:$PATH"
    export DL_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    lib_deploy "$REPO/files" "$ATD2" 2>&1
    echo "rc=$?"
)
case "$_dl_out" in *rc=0*) pass "atomic: capturing-mv deploy rc=0" ;; *) fail "atomic: capturing-mv rc (got [$_dl_out])" ;; esac
check "atomic: sudoers.template is 440 at mv time (mode rides before the rename)" \
    sh -c 'grep -q "^440 .*sudoers\.template\.tmp\." "$1"' _ "$MODE_CAPT"
check "atomic: capturing-mv run leaves the deployed mode correct" \
    mode_is "$ATD2/templates/sudoers.template" 440
check "atomic: capturing-mv run leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -name "*.tmp.*" -print)" ]' _ "$ATD2"

# 4d. planted directory at an entry destination (issue #1038 sweep
# find): `mv -f` onto a DIRECTORY at an entry name moves the staged
# file INSIDE it and returns 0 — the deploy would report success with
# nothing at the path the kit executes. The [ -d ] pre-gate must refuse
# on the FIRST such entry: rc=1, the refusal names the destination, the
# planted dir stays EMPTY (nothing nested into it), no temp left. The
# plant sits at the FIRST manifest entry's destination name.
mkdir -p "$WORK/pdlib/management/config.sh"
_pd_out=$(
    DL_SUDO=""
    export DL_SUDO
    # shellcheck disable=SC2031
    . "$LIB"
    lib_deploy "$REPO/files" "$WORK/pdlib" 2>&1
    echo "rc=$?"
)
case "$_pd_out" in *rc=1*) pass "planted dir: fails the deploy rc=1" ;; *) fail "planted dir: rc (got [$_pd_out])" ;; esac
case "$_pd_out" in *"management/config.sh' is a directory"*) pass "planted dir: names the entry destination" ;; *) fail "planted dir: message" ;; esac
check "planted dir: absorbed nothing" \
    sh -c '[ -d "$1" ] && [ -z "$(ls -A "$1")" ]' _ "$WORK/pdlib/management/config.sh"
check "planted dir: leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -name "*.tmp.*" -print)" ]' _ "$WORK/pdlib"

# --- xdg_shim_needed_for (issue #257) --------------------------------------------
# The version gate behind the shim deploy/withhold decisions in
# install-core.sh and update-core.sh: 2.x at or above the upstream fix
# (first release v2.0.32, anomalyco/opencode#52548 / PR #56082) opens
# without an xdg-open; 1.x (never fixed upstream) and everything the
# probe cannot parse keep the shim (fail-safe direction).
_xsg="$(extract_func "$LIB" xdg_shim_needed_for)" || _xsg=""
if [ -n "$_xsg" ]; then
    eval "$_xsg"
    # Source the constant the way the lib defines it (top-level var).
    XDG_SHIM_FIX_VERSION="$(sed -n 's/^XDG_SHIM_FIX_VERSION="\(.*\)"$/\1/p' "$LIB")"
    if xdg_shim_needed_for 1 1.19.5; then
        pass "xdg gate: 1.x needs the shim (1.19.5)"
    else
        fail "xdg gate: 1.x needs the shim (1.19.5)"
    fi
    if xdg_shim_needed_for 2 2.0.31; then
        pass "xdg gate: 2.0.31 (pre-fix) needs the shim"
    else
        fail "xdg gate: 2.0.31 (pre-fix) needs the shim"
    fi
    if xdg_shim_needed_for 2 2.0.32; then
        fail "xdg gate: 2.0.32 (fix release) withholds the shim"
    else
        pass "xdg gate: 2.0.32 (fix release) withholds the shim"
    fi
    if xdg_shim_needed_for 2 2.1.0 && xdg_shim_needed_for 2 2.2.6; then
        fail "xdg gate: 2.1.0/2.2.6 withhold the shim"
    else
        pass "xdg gate: 2.1.0/2.2.6 withhold the shim"
    fi
    if xdg_shim_needed_for 2 "" && xdg_shim_needed_for "" "9.9.9"; then
        pass "xdg gate: empty version/major keep the shim (fail-safe)"
    else
        fail "xdg gate: empty version/major keep the shim (fail-safe)"
    fi
    # Non-empty garbage must ALSO keep the shim (review a A3): sort -V
    # places non-numeric strings after the triple — without the shape
    # gate a garbage version would compare as "newer" and fail OPEN.
    if xdg_shim_needed_for 2 "unknown" && xdg_shim_needed_for 2 "2.0.x"; then
        pass "xdg gate: non-version-shaped values keep the shim (review a A3)"
    else
        fail "xdg gate: garbage versions must fail CLOSED (review a A3)"
    fi
    assert_eq "xdg gate: fix version pin is 2.0.32" "2.0.32" "$XDG_SHIM_FIX_VERSION"
else
    fail "xdg gate: xdg_shim_needed_for extractable from deploy-lib.sh"
fi

# --- #1211/#1234: the failure-arm cleanup rms carry || true ------------------------
# The #1234 fold (the #1211 PR3 wave): lib_deploy's four per-entry
# failure arms complete their privileged cleanup rms with || true — the
# #1232 d D2 form (the arm's named error row carries the failure; a
# sudo-level failure of the cleanup itself degrades to the skipped rm,
# never an unnamed abort under the callers' set -eu). Count pin:
# exactly 4 completed shapes; absence pin: zero bare _dl_sudo rm-led
# cleanup lines remain.
_dl_c4="$(live_src "$LIB" | grep -cE '_dl_sudo rm -f "\$_dl_tmp" \|\| true$' || true)"
if [ "${_dl_c4:-0}" -eq 4 ]; then
    pass "lib_deploy: 4 completed cleanup arms (count pin, #1234)"
else
    fail "lib_deploy: cleanup-arm count drifted: ${_dl_c4:-0} of 4 (#1234)"
fi
_dl_c4b="$(live_src "$LIB" | grep -E '_dl_sudo rm -f "\$_dl_tmp"' | grep -cvE '\|\| true$' || true)"
if [ "${_dl_c4b:-0}" -eq 0 ]; then
    pass "lib_deploy: no bare cleanup arm remains (absence pin, #1234)"
else
    fail "lib_deploy: bare cleanup arms remain: ${_dl_c4b:-0} (#1234)"
fi

# --- summary ----------------------------------------------------------------

echo ""
echo "===================================="
echo "  Passed: $passed  Failed: $failures"
[ "$failures" -eq 0 ] && echo "  All deploy-lib tests passed." || exit 1
exit 0
