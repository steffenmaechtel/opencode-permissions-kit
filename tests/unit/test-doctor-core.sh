#!/bin/sh
# Unit tests for sh/doctor-core.sh (issue #346 wave shape, #448): the
# doctor run's section functions, sourced from the lib the way
# doctor.sh sources them -- the status-core pin pattern. The
# full-script behavioral matrix stays in test-doctor.sh (it runs
# doctor.sh end to end); this suite pins what only the DECOMPOSED shape
# can pin:
#   - sourcing purity: definitions only, zero top-level side effects
#   - every section entry point + helper is defined by sourcing
#   - the pairing guard (#413): real lib passes, truncated lib dies
#     loud, the entry wires the guard after the resolver, and the
#     guard list covers every section the entry calls AND every
#     function the lib defines (both riders comment-stripped and
#     boundary-anchored)
#   - the control-character gates at function level (doctor_cntrl_bad /
#     doctor_show_sanitize): C0/DEL/C1 detect, UTF-8 passes clean
#   - the report header at function level (doctor_header): verified and
#     unverified range arms, fix/detect mode rows
#   - python3 -I sweep floor over the lib's decoder sites (#249)
# Run: sh tests/unit/test-doctor-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/doctor-core.sh"
UI_LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
DOCTOR_ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/doctor.sh"

# Shared harness (issue #394): pass/fail, colors, counters + the work
# registry (issue #395) -- no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)"

# Controlled PATH (tests/AGENTS.md, "Test sandbox (unit suites)"):
# a scratch bin with the called functions' externals only. Sourcing the
# lib needs none (definitions only), python3/awk serve the called legs.
# sh itself is resolved ONCE from the host PATH before the prefix --
# dash resolves the command word after the assignment prefix, so a bare
# `PATH=$STUB sh -c` is rc-127 vacuous (the L4 wrong-mechanism class).
STUB="$WORK/bin"
mkdir -p "$STUB"
# python3 is not POSIX-baseline (minimal hosts ship without it): a
# missing interpreter shrinks the stub (#955) — the called legs hit
# their rc-captured fail rows instead of a set -e setup abort.
if command -v python3 >/dev/null 2>&1; then
    ln -s "$(command -v python3)" "$STUB/python3"
fi
ln -s "$(command -v awk)" "$STUB/awk"
ln -s "$(command -v grep)" "$STUB/grep"
SH_BIN="$(command -v sh)"

# --- 1. sourcing purity: definitions only, zero side effects ----------------------
# The lib's core contract (#346): sourcing defines functions and nothing
# else -- no ui.sh needed, no probes, no output, no file writes. A
# top-level probe, print or mktemp sneaking in shows up here.
_purity_out=$(PATH="$STUB" "$SH_BIN" -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing doctor-core.sh runs nothing, prints nothing"
else
    fail "sourcing doctor-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi
# structural twin: after sourcing, $WORK-adjacent scratch must not exist
# (the ranges section's mktemp would have created one) -- a second eye
# on the same contract through the filesystem.
_noside="$(find "$WORK" -maxdepth 1 -type d | wc -l)"
if [ "$_noside" = 2 ]; then # $WORK itself + $STUB -- nothing else appeared
    pass "sourcing created no scratch receivers"
else
    fail "sourcing must not create scratch (dirs found: $_noside)"
fi

# --- 2. every section entry point + helper is defined by sourcing -----------------
_defs="doctor_cli doctor_all doctor_walkup doctor_opk_dispatcher
doctor_daemon_user doctor_git_heal doctor_ranges doctor_header doctor_policy
doctor_detect doctor_scan_trees doctor_fix doctor_summary
_doctor_usage _doctor_all_cleanup _doctor_cleanup doctor_cntrl_bad
doctor_show_sanitize doctor_userns_ranges doctor_load_policy
doctor_classify doctor_examples _doctor_detect_path_ok doctor_roots_append
_dgh_hookspath_read"
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
if [ -z "$_missing" ]; then
    pass "all $_ndefs section/helper functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 3. pairing guard (#413): a version-skewed entry/lib pairing dies loud ---------
# doctor is deliberately fail-soft (set -u only) -- an undefined call
# does NOT abort, the report silently loses the section while the
# summary still prints (over a possibly unscanned tree). The guard
# refuses the skewed pairing before any section runs; it pins EVERY
# function the run needs, sections AND helpers (#451 a M1 -- a
# helper-level skew would render "empty (nothing classified)" and
# exit 0). Both directions in fresh children + completeness riders
# over the entry's own calls and the lib's own definitions.
_pg_src="$(extract_func "$DOCTOR_ENTRY" doctor_pairing_guard)"
if [ -n "$_pg_src" ]; then
    pass "doctor_pairing_guard extractable from the entry"
else
    fail "doctor_pairing_guard extractable from the entry"
fi
# comment-stripped copy of the guard source for the riders below
# (#451 b B3, conventions.md "Source-counting pins" over extracted
# blocks): a FULL-LINE comment inside the guard naming a function must
# not count (the strip is full-line only -- trailing comments after
# live lines still count, the #244 h W6 residual).
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
# rc-capture on the assignment (#499): a broken-non-empty extraction
# (truncation drift, the #396 class) makes eval itself fatal in the
# child, and the bare assignment aborted the whole suite mid-run under
# set -e -- no tally, downstream pins unseen. The capture routes the
# child death into the assert's own row (the _pg_tr_rc idiom below).
_pg_full_rc=0
_pg_full=$(sh -c 'eval "$1"; . "$2"; doctor_pairing_guard; echo "rc=$?"' _ "$_pg_src" "$LIB" 2>&1) || _pg_full_rc=$?
_pg_tr_rc=0
_pg_tr_out="$(PATH="$STUB" "$SH_BIN" -c 'eval "$1"; ui_error() { echo "error: $*" >&2; }; doctor_pairing_guard' _ "$_pg_src" 2>&1)" || _pg_tr_rc=$?
if [ "$_pg_full_rc" -eq 0 ] && printf '%s' "$_pg_full" | grep -q 'rc=0'; then
    pass "pairing guard: real lib passes (every function defined) (#413)"
else
    fail "pairing guard must pass against the real lib (rc=$_pg_full_rc out=$_pg_full) (#413)"
fi
if [ "$_pg_tr_rc" -eq 1 ] &&
    printf '%s' "$_pg_tr_out" | grep -qF "function 'doctor_cli' missing from doctor-core.sh" &&
    printf '%s' "$_pg_tr_out" | grep -qF "version-skewed entry/lib pairing"; then
    pass "pairing guard: truncated lib dies loud before any section runs (#413)"
else
    fail "pairing guard must refuse a skewed pairing (rc=$_pg_tr_rc out=$_pg_tr_out) (#413)"
fi
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the guard call must sit AFTER the doctor-core
# sourcing — moved above it, the guard would check an unloaded lib and
# refuse every healthy pairing. Missing anchor fails loud.
_dpg_src_ln=$(live_src "$DOCTOR_ENTRY" | grep -n '[.] "\$DOCTOR_CORE"' | head -1 | cut -d: -f1) || true
_dpg_call_ln=$(live_src "$DOCTOR_ENTRY" | grep -nF 'doctor_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_dpg_src_ln" ] && [ -n "$_dpg_call_ln" ] && [ "$_dpg_call_ln" -gt "$_dpg_src_ln" ]; then
    pass "doctor.sh wires the guard right after the resolver (#413, order: source $_dpg_src_ln < guard $_dpg_call_ln)"
else
    fail "doctor.sh guard-after-resolver order violated""\
 (source: ${_dpg_src_ln:-missing}, guard: ${_dpg_call_ln:-missing})"
fi
# completeness rider (entry direction): every section the entry CALLS
# at col 0 (the run sequence) must sit in the guard's list -- a
# section added to the run order without the guard is exactly the
# wiring bug #413 describes. The grep is BOUNDARY-ANCHORED (#451 b B2):
# plain -qF would find section names as substrings of the helper names
# in the list (_doctor_all_cleanup contains doctor_all) and a dropped
# name would false-pass.
_pg_missing=""
_pg_entfns="$(live_src "$DOCTOR_ENTRY" |
    grep -oE '^doctor_[a-z_0-9]+' | grep -v '^doctor_pairing_guard$' |
    grep -v '^doctor_ui_pairing_guard$' | sort -u)"
# emptiness probe (#457, the #455 a C2 contract): an empty extraction
# would run the loop zero times and the rider would pass vacuously --
# the harness contract puts that probe on the caller. The second
# exclusion drops the entry's OWN ui used-set guard (#456) — its def
# and call are doctor_* tokens but belong to the ui-lib surface, not
# the doctor-core guard list.
[ -n "$_pg_entfns" ] || _pg_missing="(entry call extraction empty)"
for _fn in $_pg_entfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_missing="$_pg_missing $_fn"
done
if [ -z "$_pg_missing" ]; then
    pass "pairing guard list covers every section the entry calls (#413)"
else
    fail "sections called by doctor.sh but absent from the guard:$_pg_missing (#413)"
fi
# completeness rider (helper direction, #451 a M1): every function the
# LIB defines must sit in the guard's list too -- a helper missing
# from the list is the helper-skew hole the round-a fix closes. Same
# boundary anchor (#451 b B2), same stripped source (B3).
_pg_hmissing=""
_pg_libfns="$(grep -oE '^[A-Za-z_][A-Za-z_0-9]*\(\) \{' "$LIB" | sed 's/() {//' | sort -u)"
# emptiness probe (#457, the #455 a C2 contract -- same shape the four
# core suites' helper-direction riders already carry): an empty
# extraction would run the loop zero times and pass vacuously.
[ -n "$_pg_libfns" ] || _pg_hmissing="(lib function extraction empty)"
for _fn in $_pg_libfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_hmissing="$_pg_hmissing $_fn"
done
if [ -z "$_pg_hmissing" ]; then
    pass "pairing guard list covers every function the lib defines (#451 a M1)"
else
    fail "functions defined by doctor-core.sh but absent from the guard:$_pg_hmissing (#451 a M1)"
fi

# --- 4. control-character gates at function level ----------------------------------
# doctor_cntrl_bad: the C0/DEL/C1 gate (#370 a C1). The prefilter plus
# python decoder must detect every control class and PASS clean UTF-8
# (the plain byte-bracket pattern false-positives on trail bytes --
# U+00DC = 0xC3 0x9C -- measured in round a A1).
_cb_run() { # <string> -> rc of doctor_cntrl_bad
    PATH="$STUB" "$SH_BIN" -c '. "$1" && doctor_cntrl_bad "$2"' _ "$LIB" "$1" 2>/dev/null
}
if _cb_run "$(printf 'a\tb')"; then
    pass "cntrl gate: TAB (C0) detected"
else
    fail "cntrl gate: TAB (C0) detected"
fi
if _cb_run "$(printf 'a\177b')"; then
    pass "cntrl gate: DEL detected"
else
    fail "cntrl gate: DEL detected"
fi
if _cb_run "$(printf 'a\203b')"; then
    pass "cntrl gate: raw C1 byte (0x83) detected"
else
    fail "cntrl gate: raw C1 byte (0x83) detected"
fi
if _cb_run "plain-ascii/path"; then
    fail "cntrl gate: clean ASCII must pass"
else
    pass "cntrl gate: clean ASCII must pass"
fi
if _cb_run "$(printf '\303\234mlaut')"; then
    fail "cntrl gate: UTF-8 umlaut must pass (trail bytes are not C1)"
else
    pass "cntrl gate: UTF-8 umlaut must pass (trail bytes are not C1)"
fi
# doctor_show_sanitize: display copy strips control CHARACTERS, valid
# UTF-8 round-trips byte-identical (round b B1).
_ss_out=$(PATH="$STUB" "$SH_BIN" -c '. "$1" && doctor_show_sanitize "$2"' _ "$LIB" "$(printf 'a\tb\233c')" 2>/dev/null |
    od -An -tx1 | tr -s ' ')
if [ "$_ss_out" = " 61 62 63" ]; then
    pass "sanitize: TAB and CSI bytes stripped, letters kept"
else
    fail "sanitize must strip control characters (got [$_ss_out])"
fi
_ss_out=$(PATH="$STUB" "$SH_BIN" -c '. "$1" && doctor_show_sanitize "$2"' _ "$LIB" "$(printf '\303\234mlaut')" 2>/dev/null |
    od -An -tx1 | tr -s ' ')
if [ "$_ss_out" = " c3 9c 6d 6c 61 75 74" ]; then
    pass "sanitize: UTF-8 round-trips byte-identical"
else
    fail "sanitize must keep UTF-8 intact (got [$_ss_out])"
fi

# --- 5. report header at function level --------------------------------------------
# doctor_header renders the section banner, root/mode/daemon rows and
# the mapped-range row (verified: formatted from $WORK/ranges; else the
# unverified warn). Runs with ui.sh loaded and the section's globals
# set the way doctor.sh sets them before the call.
_hdr_run() { # <range-file-content|none> <mode> <extra-env...>
    _hr_ranges="$1"
    _hr_mode="$2"
    shift 2
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        DOCTOR_ROOT="$WORK/hdr-proj"
        DOCTOR_DISCOVERED=0
        DOCTOR_START_DIR=""
        DOCTOR_MODE="$_hr_mode"
        DOCTOR_FIX_DRY=0
        DOCTOR_USER=opencode
        DOCTOR_DAEMON_UID=1000
        DOCTOR_RANGE_VERIFIED=0
        if [ "$_hr_ranges" != none ]; then
            printf '%s\n' "$_hr_ranges" >"$WORK/ranges"
            DOCTOR_RANGE_VERIFIED=1
        else
            : >"$WORK/ranges"
        fi
        eval "$@"
        doctor_header
    ) 2>&1
}
_out=$(_hdr_run "0:1
1000:56" scan "" || true)
if printf '%s' "$_out" | grep -qF 'project root' &&
    printf '%s' "$_out" | grep -qF 'mapped range' &&
    printf '%s' "$_out" | grep -qF '0, 1000-1055 — live uid_map' &&
    ! printf '%s' "$_out" | grep -qF 'mode'; then
    pass "header: verified ranges formatted, no mode row in scan"
else
    fail "header: verified-range row broken (out=$_out)"
fi
_out=$(_hdr_run none scan "" || true)
if printf '%s' "$_out" | grep -qF 'unverified — no user namespace' &&
    printf '%s' "$_out" | grep -qF 'until the backend runs'; then
    pass "header: unverified arm renders the backend-down warn"
else
    fail "header: unverified arm broken (out=$_out)"
fi
_out=$(_hdr_run "0:1" fix "DOCTOR_FIX_DRY=1" || true)
if printf '%s' "$_out" | grep -qF 'fix --dry-run (show the handover plan, change nothing)'; then
    pass "header: fix --dry-run mode row"
else
    fail "header: fix --dry-run mode row broken (out=$_out)"
fi
_out=$(_hdr_run "0:1" detect "" || true)
if printf '%s' "$_out" | grep -qF 'detect (propose opk.json entries from ownership evidence)'; then
    pass "header: detect mode row"
else
    fail "header: detect mode row broken (out=$_out)"
fi

# --- 5b. git heal hooks row at function level (#671) -------------------------------
# doctor_git_heal renders the heal state (from the developer's global
# gitconfig via the documented GH_GITCONFIG override, kit pieces via
# GH_LIBDIR) and classifies THIS project's main-checkout lockout:
# dev-owned index under heal-off is a counted warn with the fix hint,
# under heal-on a transient row, agent-owned renders nothing.
# #1086: the kit-pieces loop names the post-commit carrier too — an
# entry silently dropped from the loop passes the gate on a half kit.
check_live "doctor-core: the kit-pieces loop names post-commit (#1086)" \
    "$LIB" -qF 'for _dgh_h in post-merge post-checkout post-rewrite post-index-change post-commit; do'
_dgh_stage() {
    _dgh_repo_lib="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib"
    mkdir -p "$WORK/dgh/lib/git-heal/hooks" "$WORK/dgh/devhome" "$WORK/dgh/proj"
    cp "$_dgh_repo_lib/git-heal/heal-index-head" "$WORK/dgh/lib/git-heal/"
    for _dgh_h in post-merge post-checkout post-rewrite post-index-change post-commit; do
        cp "$_dgh_repo_lib/git-heal/hooks/$_dgh_h" "$WORK/dgh/lib/git-heal/hooks/"
    done
    git -C "$WORK/dgh/proj" init -q
    : >"$WORK/dgh/proj/.git/index"
    : >"$WORK/dgh/proj/.git/HEAD"
    # Widened-operand fixture pins doctor's mirror row set (#684 a a10)
    : >"$WORK/dgh/proj/.git/ORIG_HEAD"
    : >"$WORK/dgh/devhome/.gitconfig"
    # GITDIR_STORAGE (#787 a B2): the worktree arm's layout
    # discriminator reads the storage root from install.conf ONLY --
    # the harness conf names the scratch storage; GH_STORAGE stays the
    # resolver's seam.
    printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
        "$(id -un)" "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
}
_dgh_run() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        # The entry's cross-lib sourcing (#777), mirrored: the pointer
        # classification arm needs the resolver (DGH_NO_GHC=1 drives
        # the degrade arm).
        if [ "${DGH_NO_GHC:-}" != 1 ]; then
            # shellcheck disable=SC1090
            . "$_dgh_repo_lib/sh/git-heal-core.sh"
            # The resolver's nomination gate (#777 review a C1) reads
            # the storage root through the documented seam; the value
            # runs through _ghc_root_ok's reader mirror (review b
            # B1/B2) -- GH_CONF_RELAX is the documented unit override
            # for /tmp scratch zones.
            export GH_STORAGE="$WORK/dgh/ptstor" GH_CONF_RELAX=1
        fi
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="${1:-$WORK/dgh/proj}"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
        # #851 a C3: the warn-tally pin reads the section's counter —
        # the doctor verdict (rc 2 = warnings only) tallies THIS
        # counter, so a row that counts here is a warn the verdict
        # sees. Off by default: the flag is opt-in.
        [ "${DGH_EMIT_TALLY:-0}" = 1 ] &&
            printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1
}
_dgh_stage
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -q "git-heal.*OFF — 'sudo opk git-heal on'" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/dgh/proj/.git/index is $(id -un)-owned — agent git" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/dgh/proj/.git/ORIG_HEAD is $(id -un)-owned"; then
    pass "doctor git-heal: OFF state + lockout rows incl. a widened operand"
else
    fail "doctor git-heal: OFF/lockout rows broken (out=$(printf '%s' "$_out" | head -4))"
fi
git config -f "$WORK/dgh/devhome/.gitconfig" core.hooksPath "$WORK/dgh/lib/git-heal/hooks"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -q 'git-heal.*ON — developer git ops re-pin' &&
    printf '%s' "$_out" | grep -q 'transient'; then
    pass "doctor git-heal: ON state classifies dev-owned index as transient"
else
    fail "doctor git-heal: ON rows broken (out=$(printf '%s' "$_out" | head -4))"
fi

# #892 (site 4): a flag-shaped DEFAULT_USER degrades like an empty one —
# the state row renders unknown and the owner-leg drift rows (pre-fix:
# "not -n" for every staged entry, the owner compare never matches a
# flag) never fire. The harness conf is rewritten for this arm and
# restored right after (the conf must not leak into the later pins).
printf 'DEFAULT_USER=-n\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
    "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF 'not -n'; then
    fail "doctor git-heal: a flag-shaped DEFAULT_USER fired drift rows (#892)"
elif printf '%s' "$_out" | grep -q 'git-heal.*unknown'; then
    pass "doctor git-heal: a flag-shaped DEFAULT_USER degrades to unknown, no drift rows (#892)"
else
    fail "doctor git-heal: flag-shaped DEFAULT_USER degraded silently (no unknown row) (out=$(printf '%s' "$_out" | head -3)) (#892, #894 a Q3)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"

# (#894 a Q4): the gate's trailing-dot leg, behaviorally — a `dev.`
# value degrades like an empty one (state unknown, no drift rows), the
# same observable as the flag arm above. Conf rewritten and restored
# like the flag arm; the source pin below covers the pattern line.
printf 'DEFAULT_USER=dev.\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
    "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF 'not dev.'; then
    fail "doctor git-heal: a trailing-dot DEFAULT_USER fired drift rows (#894 a Q4)"
elif printf '%s' "$_out" | grep -q 'git-heal.*unknown'; then
    pass "doctor git-heal: a trailing-dot DEFAULT_USER degrades to unknown, no drift rows (#894 a Q4)"
else
    fail "doctor git-heal: trailing-dot DEFAULT_USER degraded silently (no unknown row) (out=$(printf '%s' "$_out" | head -3)) (#894 a Q4)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
# (#894 b B1): the needle is the FULL :678 shipped line (incl. the
# `_dgh_dev=""` arm) — presence-anywhere over this file would survive a
# leg-only deletion here, because the pre-existing DOCTOR_USER gate at
# :1289 carries the bare pattern too. Site-tied: only the #892 site's
# line satisfies it. The :1289 surface is outside this case's
# inventory (deferred work order, round b's loop status).
check_live "doctor gate carries the full three-leg charset pattern (#894 a Q4)" \
    "$LIB" -qF '*[!A-Za-z0-9_.-]* | [.-]* | *[.]) _dgh_dev="" ;;'

# #896 (B1 residual), behavioral: the DOCTOR_USER gate itself — the
# pr-00894 pins exercised the :678 site only (the leg-coverage gap).
# A flag-shaped OPENCODE_USER conf falls back to the canonical literal,
# loudly (the WARN), and the id probe below never sees the flag (GNU
# `id -u -n` answers with the caller's NAME — the self-pass shape).
# Env-robust asserts only: whether the run then resolves (opencode
# user exists — kit dev hosts) or refuses ("does not exist" — bare
# runners) depends on the host; the WARN row and the never-steered
# resolution hold in BOTH environments.
_dau966_conf="$WORK/dau-flag966.conf"
printf 'OPENCODE_USER=-n\n' >"$_dau966_conf"
_dau966_rc=0
_dau966_out="$(PATH="$STUB:$PATH" "$SH_BIN" -c '
    . "$1"
    . "$2"
    INSTALL_CONF="$3"
    doctor_daemon_user
    printf "\nresolved=%s" "$DOCTOR_USER"
' _ "$UI_LIB" "$LIB" "$_dau966_conf" 2>&1)" || _dau966_rc=$?
if printf '%s' "$_dau966_out" | grep -qF "invalid OPENCODE_USER value in install.conf ('-n') — falling back to 'opencode'" &&
    ! printf '%s' "$_dau966_out" | grep -qF 'resolved=-n' &&
    ! printf '%s' "$_dau966_out" | grep -qF "user '-n'"; then
    pass "doctor DOCTOR_USER gate: a flag-shaped conf value falls back loudly, the id probe never sees the flag (#896 B1)"
else
    fail "doctor DOCTOR_USER gate flag arm (rc=$_dau966_rc out=$_dau966_out) (#896 B1)"
fi
# #896 (B1 residual), source pin: site-tied via the arm's SECOND line —
# the bare pattern line is ambiguous with the :678 gate (whose #894 b
# B1 needle carries that site's arm body); the `_du_bad=` continuation
# is what only the DOCTOR_USER arm carries. A leg-only deletion at
# :1289 drops both lines and reds the needle.
if live_src "$LIB" | grep -A1 -F '*[!A-Za-z0-9_.-]* | [.-]* | *[.])' | grep -qF '_du_bad='; then
    pass "doctor DOCTOR_USER gate carries the full idiom (site-tied needle, #896 B1)"
else
    fail "doctor DOCTOR_USER gate needle (the gate arm lost or drifted, #896 B1)"
fi

# #1115 floor: the DOCTOR_USER extraction carries the family stderr
# guard — an unreadable conf (mode 000, a flip between the -f probe
# and the read) reads empty into the refusal below instead of leaking
# sed's stderr. Site-tied needle (key + operand + guard).
check_live "the DOCTOR_USER extraction carries the family stderr guard (#1115)" \
    "$LIB" -qF "sed -n 's/^OPENCODE_USER=//p' \"\$INSTALL_CONF\" 2>/dev/null"

# #818 a G2, the doctor twin: the XDG-only home renders ON through the
# XDG seam (a ~/.gitconfig-only reader said "unknown" while the hooks
# were active). Inline subshell mirroring _dgh_run with the two
# gitconfig seams swapped.
mkdir -p "$WORK/dgh-xdg/.config/git" "$WORK/dgh-xdg/devhome"
git config --file "$WORK/dgh-xdg/.config/git/config" \
    core.hooksPath "$WORK/dgh/lib/git-heal/hooks"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh-xdg/devhome/.gitconfig" \
            GH_GITCONFIG_XDG="$WORK/dgh-xdg/.config/git/config" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'git-heal.*ON — developer git ops re-pin'; then
    pass "doctor git-heal: XDG-only home renders ON (hooksPath in ~/.config/git/config, #818 a G2)"
else
    fail "doctor git-heal: XDG-only ON row missing (out=$(printf '%s' "$_out" | head -3)) (#818 a G2)"
fi
# #818 b G2, the twin's share (the status twin's comment carries the
# mechanism): source pins for the rc-aware primary read and the
# rc-gated XDG fallback.
check_live "doctor git-heal: the twin reads the primary rc-aware, empty masks (#818 b G2)" \
    "$LIB" -qF '_dgh_cur=$(_dgh_hookspath_read "$_dgh_gc") ||'
check_live "doctor git-heal row: dual-cause unknown render (#857 a F2, #857 a F7)" \
    "$LIB" -qF 'or core.hooksPath is defined more than once'
check_live "doctor git-heal: the twin's XDG fallback is rc-gated (#818 b G2, #857 a F2, #1264)" \
    "$LIB" -qF '[ "$_dgh_cur_rc" -ne 3 ] && [ -f "$_dgh_xgc" ]'
# #857 b B6: the rc-2 → unknown MAPPING arm, driven behaviorally — a
# multi-valued carrier renders the dual-cause unknown row, never the OFF
# row (the first cut's mapping line deleted, an rc-2 carrier fell into
# the empty-value OFF arm and re-opened the false-ranking shape while
# every source pin stayed green). Also the B3 behavioral drive for the
# doctor twin itself.
mkdir -p "$WORK/dgh-multi/devhome"
printf '[core]\n\thooksPath = /kit/hooks\n\thooksPath = /other\n' \
    >"$WORK/dgh-multi/devhome/.gitconfig"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh-multi/devhome/.gitconfig" \
            GH_GITCONFIG_XDG="$WORK/dgh-multi/.config/git/config" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'git-heal.*unknown — cannot read the developer' &&
    printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin'; then
    pass "doctor git-heal: a multi-valued carrier renders the dual-cause unknown, never OFF (#857 b B6)"
else
    fail "doctor git-heal: multi-carrier mapping leg (out=$(printf '%s' "$_out" | head -3)) (#857 b B6)"
fi
rm -rf "${WORK:?}/dgh-multi"

# --- the unresolvable-home unknown arm (#1157 A12 twin) ----------------------------
# A DEFAULT_USER with no passwd entry empties the getent capture — the
# doctor twin must name THAT cause in a counted warn row, never the
# dual-cause gitconfig row. Everything stages in a DEDICATED fixture dir
# (the shared dgh/install.conf stays the later blocks' property), the
# pieces ride complete and DOCTOR_ROOT has no .git (lockout rows stay
# silent), so the tally line is exactly 1: the row is ui_kv_warn and the
# doctor verdict reads this counter.
mkdir -p "${WORK:?}/dgh-unres/lib/git-heal/hooks" "${WORK:?}/dgh-unres/empty"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/heal-index-head" \
    "${WORK:?}/dgh-unres/lib/git-heal/"
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/dgh-unres/lib/git-heal/hooks/"
done
printf 'DEFAULT_USER=no-such-user-1157\nOPENCODE_USER=opencode-dgh-agent\n' \
    >"${WORK:?}/dgh-unres/install.conf"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_LIBDIR="$WORK/dgh-unres/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        export GH_STORAGE="$WORK/dgh-unres/ptstor" GH_CONF_RELAX=1
        INSTALL_CONF="$WORK/dgh-unres/install.conf"
        DOCTOR_ROOT="$WORK/dgh-unres/empty"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q "home of 'no-such-user-1157' unresolvable" &&
    printf '%s' "$_out" | grep -q 'fix: install the getent provider' &&
    ! printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin' &&
    printf '%s' "$_out" | grep -q '^tally=1$'; then
    pass "doctor git-heal: an unresolvable home names getent in ONE counted warn row (#1157 A12)"
else
    fail "doctor git-heal: unresolvable-home leg (out=$(printf '%s' "$_out" | head -4)) (#1157 A12)"
fi
# (#1208 a B2) the parity twin: an empty developer name is "nothing
# configured" — the doctor's non-empty gate already keeps this class on
# the dual-cause row, UNCOUNTED, and this pin locks that shape so the
# two twins keep agreeing with the status side's B1 fix.
printf 'DEFAULT_USER=\nOPENCODE_USER=opencode-dgh-agent\n' \
    >"${WORK:?}/dgh-unres/install.conf"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_LIBDIR="$WORK/dgh-unres/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        export GH_STORAGE="$WORK/dgh-unres/ptstor" GH_CONF_RELAX=1
        INSTALL_CONF="$WORK/dgh-unres/install.conf"
        DOCTOR_ROOT="$WORK/dgh-unres/empty"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'unresolvable' &&
    printf '%s' "$_out" | grep -q '^tally=0$'; then
    pass "doctor git-heal: an empty developer name keeps the dual-cause row, uncounted — twin parity (#1208 a B2)"
else
    fail "doctor git-heal: empty-name parity leg (out=$(printf '%s' "$_out" | head -4)) (#1208 a B2)"
fi
check_live "doctor git-heal: the unres row literal rides the source, fragment 1 (#1157 A12)" \
    "$LIB" -qF "unknown — home of '\$_dgh_devshow' unresolvable"
check_live "doctor git-heal: the unres row literal rides the source, fragment 2 (#1157 A12)" \
    "$LIB" -qF 'fix: install the getent provider'
check_live "doctor git-heal: the unres flag keys off the empty capture (#1157 A12)" \
    "$LIB" -qF '_dgh_unres=1'
# Hostile-cwd planted getent (issue #1278, the #1205 arm shape): the
# section's home lookup must never execute a cwd-planted getent. The
# drive reuses the dgh-unres fixture (pieces present so the tally is
# exactly 1), runs FROM a scratch cwd whose bin/ carries a plain 755
# getent with PATH="bin:$PATH" (a RELATIVE first element — the hostile
# shape; the section's remaining tools still resolve through the
# inherited tail). The gate refuses the non-verdict: the marker the
# plant would write stays absent, the counted unres row renders.
printf 'DEFAULT_USER=no-such-user-1157\nOPENCODE_USER=opencode-dgh-agent\n' \
    >"${WORK:?}/dgh-unres/install.conf"
mkdir -p "${WORK:?}/dgh-unres/hostile/bin"
printf '#!/bin/sh\n: >"%s/dgh1278-marker"\n' "$WORK" >"${WORK:?}/dgh-unres/hostile/bin/getent"
chmod 755 "${WORK:?}/dgh-unres/hostile/bin/getent"
_out=$(
    (
        cd "${WORK:?}/dgh-unres/hostile" || exit 1
        # PATH replaces INSIDE the body (the controlled-PATH rule): the
        # relative "bin" element sits FIRST, the inherited tail keeps
        # the section tools resolvable.
        PATH="bin:$PATH"
        export PATH NO_COLOR=1 GH_LIBDIR="$WORK/dgh-unres/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        export GH_STORAGE="$WORK/dgh-unres/ptstor" GH_CONF_RELAX=1
        INSTALL_CONF="$WORK/dgh-unres/install.conf"
        DOCTOR_ROOT="$WORK/dgh-unres/empty"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q "home of 'no-such-user-1157' unresolvable" &&
    printf '%s' "$_out" | grep -q '^tally=1$' &&
    [ ! -e "${WORK:?}/dgh1278-marker" ]; then
    pass "doctor git-heal: hostile-cwd planted getent — gate refuses the non-verdict, marker never written (#1278)"
else
    fail "doctor git-heal: hostile-cwd arm drifted (marker=$([ -e "${WORK:?}/dgh1278-marker" ] && echo present || echo absent) out=$(printf '%s' "$_out" | head -4)) (#1278)"
fi
rm -f "${WORK:?}/dgh1278-marker"
check_live "doctor git-heal gates getent health before the by-name exec (#1278)" \
    "$LIB" -qF '/*) [ -x "$_dgh_ge_bin" ] && _dgh_ge_ok=1 ;;'
rm -rf "${WORK:?}/dgh-unres"
# B3: the doctor twin's behavioral rc table (the status twin has the
# 4/4 drive; the doctor twin shipped source-pinned only, so a future
# semantic drift reds nothing — #857 b B3). set -e suite: the house
# `|| _v=$?` captures.
(
    . "$LIB"
    _dghf="$WORK/dgh-rt"
    mkdir -p "$_dghf"
    printf '[core]\n\thooksPath = /kit/hooks\n\thooksPath = /other\n' >"$_dghf/gc"
    _v=0
    _dgh_hookspath_read "$_dghf/gc" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "2" ] && echo B3-MULTI-RC2-OK
    printf '[core]\n\thooksPath = /only\n' >"$_dghf/gc"
    [ "$(_dgh_hookspath_read "$_dghf/gc")" = "/only" ] && echo B3-SINGLE-OK
    printf '[core]\n\thooksPath =\n' >"$_dghf/gc"
    [ -z "$(_dgh_hookspath_read "$_dghf/gc")" ] && echo B3-EMPTY-OK
    _v=0
    _dgh_hookspath_read "$_dghf/absent" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "1" ] && echo B3-ABSENT-RC1-OK
    mkfifo "$_dghf/fifo"
    _v=0
    _dgh_hookspath_read "$_dghf/fifo" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "3" ] && echo B3-FIFO-RC3-OK
    exit 0
) >"$WORK/b3.out" 2>&1 || true
_b3_ok=0
for _want in B3-MULTI-RC2-OK B3-SINGLE-OK B3-EMPTY-OK B3-ABSENT-RC1-OK B3-FIFO-RC3-OK; do
    grep -q "$_want" "$WORK/b3.out" && _b3_ok=$((_b3_ok + 1))
done
[ "$_b3_ok" -eq 5 ] && pass "doctor twin read helper: 5/5 rc table (#857 b B3, #1264)"
[ "$_b3_ok" -eq 5 ] ||
    fail "doctor twin read helper rc table (ok=$_b3_ok/5, $(cat "$WORK/b3.out")) (#857 b B3, #1264)"
# #1264: the standing-FIFO refusal, behavioral — a mode-700 FIFO at the
# ONLY global-scope location passes the old readability gate and hung
# the root run on the git open. The reshaped gate refuses BEFORE the
# read: the unknown arm names the non-regular cause in a counted warn
# row (the unres row's posture), never ON/OFF, nothing opens the FIFO
# (the drive returns. #1313 a B3: no in-suite timeout — a hang blocks a
# LOCAL run until killed; CI's timeout-minutes is the only red backstop).
mkdir -p "${WORK:?}/dgh-fifo1/lib/git-heal/hooks" "${WORK:?}/dgh-fifo1/devhome" \
    "${WORK:?}/dgh-fifo1/empty"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/heal-index-head" \
    "${WORK:?}/dgh-fifo1/lib/git-heal/"
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/dgh-fifo1/lib/git-heal/hooks/"
done
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\n' "$(id -un)" \
    >"${WORK:?}/dgh-fifo1/install.conf"
mkfifo "${WORK:?}/dgh-fifo1/devhome/.gitconfig"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_LIBDIR="$WORK/dgh-fifo1/lib" \
            GH_GITCONFIG="$WORK/dgh-fifo1/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        INSTALL_CONF="$WORK/dgh-fifo1/install.conf"
        DOCTOR_ROOT="$WORK/dgh-fifo1/empty"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'unknown — a developer global gitconfig location is not a regular' &&
    printf '%s' "$_out" | grep -q 'read skipped' &&
    printf '%s' "$_out" | grep -q '^tally=1$' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin' &&
    ! printf '%s' "$_out" | grep -q "OFF — 'sudo opk git-heal on'"; then
    pass "doctor git-heal: a standing FIFO carrier refuses loud — counted unknown, never ON/OFF (#1264)"
else
    fail "doctor git-heal: standing-FIFO refusal leg (out=$(printf '%s' "$_out" | head -4)) (#1264)"
fi
rm -rf "${WORK:?}/dgh-fifo1"
# #1264: the mixed combo, behavioral — FIFO at the primary + REGULAR XDG
# carrier passes the old OR-shaped gate and git opened the FIFO (rc 124,
# pr-01259 round c). The refusal arm must fire BEFORE any read: unknown
# + the refusal row, never the XDG value reported as the merged state.
mkdir -p "${WORK:?}/dgh-fifo2/lib/git-heal/hooks" \
    "${WORK:?}/dgh-fifo2/devhome/.config/git" "${WORK:?}/dgh-fifo2/empty"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/heal-index-head" \
    "${WORK:?}/dgh-fifo2/lib/git-heal/"
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/dgh-fifo2/lib/git-heal/hooks/"
done
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\n' "$(id -un)" \
    >"${WORK:?}/dgh-fifo2/install.conf"
mkfifo "${WORK:?}/dgh-fifo2/devhome/.gitconfig"
git config --file "${WORK:?}/dgh-fifo2/devhome/.config/git/config" \
    core.hooksPath "${WORK:?}/dgh-fifo2/lib/git-heal/hooks"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_LIBDIR="$WORK/dgh-fifo2/lib" \
            GH_GITCONFIG="$WORK/dgh-fifo2/devhome/.gitconfig" \
            GH_GITCONFIG_XDG="$WORK/dgh-fifo2/devhome/.config/git/config"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        INSTALL_CONF="$WORK/dgh-fifo2/install.conf"
        DOCTOR_ROOT="$WORK/dgh-fifo2/empty"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'unknown — a developer global gitconfig location is not a regular' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin'; then
    pass "doctor git-heal: the mixed combo (FIFO primary + regular XDG) refuses — no XDG value reported (#1264)"
else
    fail "doctor git-heal: mixed-combo refusal leg (out=$(printf '%s' "$_out" | head -4)) (#1264)"
fi
rm -rf "${WORK:?}/dgh-fifo2"
# #1264 source pins: the refusal arm's bytes anchor the row the drives
# above observe, the flag keys the cause, the gate literal ties the
# both-regular form (the arm the mixed combo used to pass).
check_live "doctor git-heal: the non-regular refusal row rides the source (#1264)" \
    "$LIB" -qF 'unknown — a developer global gitconfig location is not a regular'
check_live "doctor git-heal: the refusal flag drives the cause row (#1264)" \
    "$LIB" -qF '_dgh_nonreg=1'
check_live "doctor git-heal: the both-regular gate refuses the standing FIFO (#1264)" \
    "$LIB" -qF '{ [ -e "$_dgh_gc" ] && [ ! -f "$_dgh_gc" ]; } ||'
rm -rf "${WORK:?}/dgh-xdg"

# --- #777: a POINTER-FILE checkout classifies through the resolved
# gitdir — before, doctor's per-project row rendered nothing at all
# for an adopted project (the [ -d .git ] gate never fired). Fixture:
# adopted-shape project, storage gitdir aside; hooksPath is ON (set
# above), so dev-owned operands render the transient form.
mkdir -p "$WORK/dgh/ptstor"
git -C "$WORK/dgh" init -q -b main ptproj
git -C "$WORK/dgh/ptproj" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
mv "$WORK/dgh/ptproj/.git" "$WORK/dgh/ptstor/ptproj.git"
printf 'gitdir: %s\n' "$WORK/dgh/ptstor/ptproj.git" >"$WORK/dgh/ptproj/.git"
_out=$(_dgh_run "$WORK/dgh/ptproj" || true)
if printf '%s' "$_out" | grep -q "lockout.*$WORK/dgh/ptstor/ptproj.git/index is $(id -un)-owned (transient —" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/dgh/ptstor/ptproj.git/HEAD is $(id -un)-owned (transient —"; then
    pass "doctor git-heal: a pointer-file project classifies through the resolved gitdir (#777)"
else
    fail "doctor git-heal: pointer classification (out=$(printf '%s' "$_out" | grep -E 'git-heal' | head -3)) (#777)"
fi
# The degrade arm: resolver unavailable -> ONE counted warn row with
# the fix hint, the state row still renders.
_out=$(DGH_NO_GHC=1 _dgh_run "$WORK/dgh/ptproj" 2>&1 || true)
if printf '%s' "$_out" | grep -qF "pointer-file checkout not classified — kit file" &&
    printf '%s' "$_out" | grep -qF "sh/git-heal-core.sh missing, outdated or unreadable (fix: sudo opk update)" &&
    printf '%s' "$_out" | grep -q "git-heal.*ON — developer git ops re-pin"; then
    pass "doctor git-heal: resolver unavailable degrades to a counted warn row (#777)"
else
    fail "doctor git-heal: resolver-degrade arm (out=$(printf '%s' "$_out" | grep -E 'git-heal' | head -3)) (#777)"
fi
# Review-a S4: a REFUSED pointer (garbage content) through doctor —
# the resolver's own skip note renders through doctor's ui set, no
# classification rows fire, and the degrade warn does NOT (the kit is
# not outdated; the pointer is unclassifiable by design).
mkdir -p "$WORK/dgh/ptgarbage"
printf 'not a pointer\n' >"$WORK/dgh/ptgarbage/.git"
_out=$(_dgh_run "$WORK/dgh/ptgarbage" || true)
if printf '%s' "$_out" | grep -qF "skip (pointer): no gitdir: line: $WORK/dgh/ptgarbage/.git" &&
    ! printf '%s' "$_out" | grep -qF 'lockout' &&
    ! printf '%s' "$_out" | grep -qF 'not classified'; then
    pass "doctor git-heal: a refused pointer renders the resolver note, classifies nothing (S4, review a)"
else
    fail "doctor git-heal: refusal arm (out=$(printf '%s' "$_out" | grep -E 'git-heal|skip' | head -2)) (review a S4)"
fi
# Twin alignment (#847): the lockout rows render under the "lockout"
# label on BOTH surfaces — the old doctor-only "git-heal-file" coinage
# is gone from the shipped source entirely (an absence pin counts
# commented lines by design, so a commented-out label cannot sneak
# back).
check_absent "doctor git-heal: no 'git-heal-file' label remains (#847)" \
    "$LIB" -qF 'git-heal-file'

# Wholesale-swap detection row (#653 family, #703): the doctor twin
# flags owner($DOCTOR_ROOT/.git) != owner($DOCTOR_ROOT). Same stat-stub
# discrimination as the status-core pin: gitdir "rogue"-owned, project
# dir "devuser"-owned renders the row; the control (real stat, equal
# owners) renders nothing.
mkdir -p "$WORK/dgh/detstub"
cat >"$WORK/dgh/detstub/stat" <<'EOF'
#!/bin/sh
_p=$(eval "echo \${$#}")
case "$_p" in
*/.git) printf 'rogue\n' ;;
*) printf 'devuser\n' ;;
esac
EOF
chmod +x "$WORK/dgh/detstub/stat"
_out=$(
    (
        PATH="$WORK/dgh/detstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q "\.git owner.*$WORK/dgh/proj/\.git is rogue-owned while the project dir" &&
    printf '%s' "$_out" | grep -q "is devuser-owned — wholesale .git swap suspected"; then
    pass "doctor git-heal: owner-mismatch detection row renders (#703)"
else
    fail "doctor git-heal: detection row missing (#703; out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2))"
fi
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF '.git owner'; then
    fail "doctor git-heal: equal owners render no detection row (#703 control)"
else
    pass "doctor git-heal: equal owners render no detection row (#703 control)"
fi

# --- #653 wave 1: heal-drift and planted-content rows (the status-core twin) -------
# Same contract, doctor's per-project shape and ASCII dash vocabulary.
# Explicit modes per arm — the ambient umask decides git's defaults.
# _dgh_run defaults DOCTOR_ROOT to dgh/proj (unhealed classic repo).
_ddr_reset() {
    chmod +t "$WORK/dgh/proj/.git"
    chmod 644 "$WORK/dgh/proj/.git/config"
    chmod 755 "$WORK/dgh/proj/.git/hooks"
    rm -f "${WORK:?}/dgh/proj/.git/hooks/pre-commit"
}
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git — sticky bit missing on the gitdir" &&
    printf '%s' "$_out" | grep -qF "sudo opk update --refresh' / 'opk config refresh"; then
    pass "doctor git-heal: fresh clone renders the sticky-drift row (#653 W1)"
else
    fail "doctor git-heal: sticky-drift row missing (#653 W1; out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2))"
fi
_ddr_reset
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "sticky bit missing"; then
    fail "doctor git-heal: healed gitdir renders no sticky row (#653 W1 control)"
else
    pass "doctor git-heal: healed gitdir renders no sticky row (#653 W1 control)"
fi
chmod 664 "$WORK/dgh/proj/.git/config"
chmod 775 "$WORK/dgh/proj/.git/hooks"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git/config — group-writable" &&
    printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git/hooks — group-writable"; then
    pass "doctor git-heal: group-writable config/hooks render drift rows (#653 W1)"
else
    fail "doctor git-heal: group-write rows missing (#653 W1; out=$(printf '%s' "$_out" | grep -E 'config —|hooks —' | head -2))"
fi
_ddr_reset
: >"$WORK/dgh/proj/.git/hooks/pre-commit"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "1 non-sample entries in $WORK/dgh/proj/.git/hooks" &&
    printf '%s' "$_out" | grep -qF 'that git call uses .git/hooks;' &&
    printf '%s' "$_out" | grep -qF 'survives the heal'; then
    pass "doctor git-heal: planted non-sample hook renders its row (#653 W1)"
else
    fail "doctor git-heal: planted row missing (#653 W1; out=$(printf '%s' "$_out" | grep -F 'non-sample' | head -2))"
fi
# Healed control: absence greps the row texts, not the key — the
# getfacl DEGRADE row shares the key and would false-red the control
# on hosts without the acl tools.
_ddr_reset
_out=$(_dgh_run || true)
if ! printf '%s' "$_out" | grep -qF 'sticky bit missing' &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries' &&
    ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
    pass "doctor git-heal: the fully-healed fixture renders no drift/planted rows (#653 W1 control)"
else
    fail "doctor git-heal: healed control fired (#653 W1; out=$(printf '%s' "$_out" | grep -E 'heal drift|planted' | head -3))"
fi
# #912 (the detector-probe false-clean class): the planted probe kept
# find's stderr suppressed and piped the count through wc, so a find
# that could not run (unreadable or vanished hooks dir) yielded 0 and
# the row silently skipped. A PATH stub failing ONLY on the fixture
# hooks operand forces that death through the intended arm; the run
# must render the skip row with find's own cause, never a planted row.
_912_find="$(command -v find)"
mkdir -p "$WORK/dgh/findfail912"
cat >"$WORK/dgh/findfail912/find" <<EOF
#!/bin/sh
[ "\$1" = "$WORK/dgh/proj/.git/hooks" ] && { echo "find: '\$1': Permission denied" >&2; exit 1; }
exec "$_912_find" "\$@"
EOF
chmod +x "$WORK/dgh/findfail912/find"
# Deliberately a DEGRADED resolver configuration (differs from _dgh_run):
# git-heal-core is not sourced here, so the pointer-classification arm is
# off — the same shape the DGH_NO_GHC=1 degrade arm pins elsewhere. The
# planted probe is pin-independent of that arm and the configuration is
# deterministic on every host; recorded so a reader does not mis-assume
# the driver's seams.
_ddr_reset
_out=$(
    (
        PATH="$WORK/dgh/findfail912:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "hooks not scanned in $WORK/dgh/proj/.git/hooks — scan failed" &&
    printf '%s' "$_out" | grep -qF 'Permission denied' &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries'; then
    pass "doctor git-heal: a dead hooks find renders the skip row, not a clean zero (#912)"
else
    fail "doctor git-heal: planted skip row missing (#912; out=$(printf '%s' "$_out" | grep -F 'planted' | head -2))"
fi
# #912 mktemp-degradation arm: doctor_git_heal mktemps nothing before
# the probe, so a TMPDIR pointing at a nonexistent dir reaches the
# probe's own mktemp — its own skip row must render, the planted row
# stays silent.
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 TMPDIR="$WORK/dgh/no-tmpdir-912" \
            GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "hooks not scanned in $WORK/dgh/proj/.git/hooks — mktemp failed" &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries'; then
    pass "doctor git-heal: a failing mktemp renders its own skip row (#912)"
else
    fail "doctor git-heal: mktemp skip row missing (#912; out=$(printf '%s' "$_out" | grep -F 'planted' | head -2))"
fi
# (#1099 b D2) the rc is the second discriminator: a signal-killed find
# dies nonzero WITHOUT writing any stderr — the side file stays empty
# and the skip row must render anyway (the pre-#1099-b shape read the
# empty side file as a clean zero).
mkdir -p "$WORK/dgh/silent912"
cat >"$WORK/dgh/silent912/find" <<EOF
#!/bin/sh
[ "\$1" = "$WORK/dgh/proj/.git/hooks" ] && exit 1
exec "$_912_find" "\$@"
EOF
chmod +x "$WORK/dgh/silent912/find"
_ddr_reset
_out=$(
    (
        PATH="$WORK/dgh/silent912:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "hooks not scanned in $WORK/dgh/proj/.git/hooks — scan failed" &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries'; then
    pass "doctor git-heal: a silent (no-stderr) find death renders the skip row (#1099 b D2)"
else
    fail "doctor git-heal: silent-death skip row missing (#1099 b D2; out=$(printf '%s' "$_out" | grep -F 'planted' | head -2))"
fi
# Owner-mismatch arm: FORMAT-AWARE stat stub (a last-arg-keyed stub
# would corrupt the %A legs). %A on the gitdir reports the healed
# sticky shape, %U on config a foreign owner, everything else the real
# user — the lockout rows keep rendering.
mkdir -p "$WORK/dgh/driftstub"
cat >"$WORK/dgh/driftstub/stat" <<'EOF'
#!/bin/sh
case "$2" in
%A)
    case "$3" in
    */.git) printf 'drwxrws--T\n' ;;
    *) printf -- '---\n' ;;
    esac
    ;;
%U)
    case "$3" in
    */.git/config) printf 'rogue\n' ;;
    *) printf '%s\n' "$(id -un)" ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/dgh/driftstub/stat"
_out=$(
    (
        PATH="$WORK/dgh/driftstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git/config — rogue-owned (not $(id -un))" &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "doctor git-heal: foreign config owner renders the drift row, sticky stays quiet (#653 W1)"
else
    fail "doctor git-heal: owner arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W1)"
fi
# ACL arm (tool-gated): a named entry re-grants what the heal strips;
# setfacl's mask fires the group-write leg too (the honest combined
# row).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ddr_reset
    setfacl -m "u:$(id -un):rw" "$WORK/dgh/proj/.git/config"
    _out=$(_dgh_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git/config — group-writable, extended ACLs present"; then
        pass "doctor git-heal: an extended ACL on config renders its drift fragment (#653 W1)"
    else
        fail "doctor git-heal: ACL arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#653 W1)"
    fi
    setfacl -b "$WORK/dgh/proj/.git/config"
else
    echo "skip: acl tools unavailable -- the #653 W1 ACL arm did not run"
fi
# #836 masked-ACL arm (tool-gated; the status-core twin's comment in
# full): entries WITHOUT effective write (mask r--) are the state the
# default-ACL birth net re-adds on every config rewrite — NOT drift,
# the row stays quiet. The setfacl birth then chmod 644 mirrors git's
# mode-preserving rewrite; the fixture self-check guards the
# embedding so the arm cannot pass vacuously on a stripped file.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ddr_reset
    setfacl -m "u:$(id -un):rw" "$WORK/dgh/proj/.git/config"
    chmod 644 "$WORK/dgh/proj/.git/config"
    if getfacl --omit-header -p "$WORK/dgh/proj/.git/config" 2>/dev/null |
        grep -qF "user:$(id -un):"; then
        _out=$(_dgh_run || true)
        if ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
            pass "doctor git-heal: masked ACL entries alone render no drift row (#836)"
        else
            fail "doctor git-heal: masked-ACL arm fired (out=$(printf '%s' "$_out" | grep -E 'config —|hooks —' | head -1)) (#836)"
        fi
    else
        fail "doctor git-heal: masked-ACL fixture did not embed entries (#836)"
    fi
    setfacl -b "$WORK/dgh/proj/.git/config"
else
    echo "skip: acl tools unavailable -- the #836 masked-ACL arm did not run"
fi
# #836 birth-net arm (tool-gated; flipped by #840): default ACLs on
# the gitdir root render the PRESENCE row — the designed norm since
# the heal arms them — while the warn band stays quiet for the same
# fixture (the healed control's absence grep rebased: the info row's
# key is not 'heal drift').
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ddr_reset
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/dgh/proj/.git"
    _out=$(_dgh_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git — default ACLs present (the birth net is active, the designed norm)" &&
        ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
        pass "doctor git-heal: gitdir default ACLs render the birth-net norm row, not drift (#836/#840)"
    else
        fail "doctor git-heal: birth-net arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -1)) (#836/#840)"
    fi
    setfacl -b "$WORK/dgh/proj/.git"
else
    echo "skip: acl tools unavailable -- the #836 birth-net arm did not run"
fi
# #840 absence arm (tool-gated; the status twin pins the idiom's
# origin): a gitdir without defaults renders the MISSING row — the
# anomaly signal now that the heal contract arms the net (warn class,
# names the re-arm path).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ddr_reset
    setfacl -b "$WORK/dgh/proj/.git"
    _out=$(_dgh_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git — default ACLs MISSING (the birth net is off)" &&
        printf '%s' "$_out" | grep -qF 'raw terminal umask' &&
        printf '%s' "$_out" | grep -qF 'a bare update re-heals' &&
        ! printf '%s' "$_out" | grep -qF 'default ACLs present'; then
        pass "doctor git-heal: a stripped net renders the MISSING row, the anomaly signal (#840)"
    else
        fail "doctor git-heal: birth-net absence arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -2)) (#840)"
    fi
    # the absence row is a COUNTED warn (#851 a C3): the differential —
    # the same fixture with the net armed vs stripped — the stripped
    # run's tally must exceed the armed run's by the MISSING row; a
    # flip to ui_kv leaves both tallies equal (delta 0 = red).
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/dgh/proj/.git"
    _dgh_t_armed=$(DGH_EMIT_TALLY=1 _dgh_run | grep -oE '^tally=[0-9]+$' | grep -oE '[0-9]+$') || _dgh_t_armed=""
    setfacl -b "$WORK/dgh/proj/.git"
    _dgh_t_stripped=$(DGH_EMIT_TALLY=1 _dgh_run | grep -oE '^tally=[0-9]+$' | grep -oE '[0-9]+$') || _dgh_t_stripped=""
    # both captures must exist (#851 b F2): empty on a total emit
    # failure would make the bare defaults green the pass vacuously
    if [ -n "${_dgh_t_armed:-}" ] && [ -n "${_dgh_t_stripped:-}" ] &&
        [ "${_dgh_t_stripped}" -gt "${_dgh_t_armed}" ]; then
        pass "doctor git-heal: the MISSING row counts as a warn in the tally (#840)"
    else
        fail "doctor git-heal: absence warn tally (armed=${_dgh_t_armed:-unset} stripped=${_dgh_t_stripped:-unset}) (#840)"
    fi
else
    echo "skip: acl tools unavailable -- the #840 birth-net absence arm did not run"
fi
# #839 a F5 strip arm (tool-gated; the status twin pins the idiom's
# origin): the birth-net row renders the tr-stripped gitdir path.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ddr_reset
    _dtab="$WORK/dgh/cl$(printf '\t')one2"
    cp -a "$WORK/dgh/proj" "$_dtab"
    setfacl -d -m "g:$(id -gn):rwx" "$_dtab/.git"
    _out=$(_dgh_run "$_dtab" || true)
    if printf '%s' "$_out" | grep -qF "$WORK/dgh/clone2/.git — default ACLs present" &&
        ! printf '%s' "$_out" | grep -qF "$_dtab/.git — default ACLs"; then
        pass "doctor git-heal: the birth-net row renders the control-byte-stripped path (#839 a F5)"
    else
        fail "doctor git-heal: birth-net strip arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -2)) (#839 a F5)"
    fi
    rm -rf "${_dtab:?}"
else
    echo "skip: acl tools unavailable -- the #839 a F5 birth-net strip arm did not run"
fi
# #846 + #847 arm: the drift rows and the lockout rows render the
# tr-stripped gitdir path, and the lockout rows carry the status
# twin's "lockout" label (#847 — the form depends on the ambient heal
# state, the label + path do not). A TAB is legal in a filename; the
# fixture twins the project under a tab-named copy — the strip renders
# it as its tab-less sibling name, the raw path must not reach the rows.
_dgtab="$WORK/dgh/proj-with$(printf '\t')tab"
cp -a "$WORK/dgh/proj" "$_dgtab"
# The ambient fixture is healed (sticky .git, _ddr_reset) — unheal the
# twin so the drift row fires for it.
chmod -t "$_dgtab/.git"
_out=$(_dgh_run "$_dgtab" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj-withtab/.git — sticky bit missing on the gitdir" &&
    printf '%s' "$_out" | grep -q "lockout.*proj-withtab/.git/index is $(id -un)-owned" &&
    ! printf '%s' "$_out" | grep -qF "$_dgtab/.git — sticky" &&
    ! printf '%s' "$_out" | grep -qF "$_dgtab/.git/index is"; then
    pass "doctor git-heal: drift + lockout rows render the stripped path under the lockout label (#846, #847)"
else
    fail "doctor git-heal: #846/#847 strip arm (out=$(printf '%s' "$_out" | grep -E 'sticky|lockout' | head -3)) (#846)"
fi
rm -rf "${_dgtab:?}"
# A4 (#870 a): the foreign hooksPath value prints STRIPPED — the
# status twin pins the behavior; git round-trips control bytes
# verbatim (probed, review a). The ON restore sits after the
# intervening A1 arm below (#870 c R2), so this arm's own end leaves
# the foreign ambient; the #836/#840 arms further down assert drift
# rows and are state-independent.
git config -f "$WORK/dgh/devhome/.gitconfig" core.hooksPath \
    "$(printf '/tmp/d\ty/hooks')"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -q 'foreign value (/tmp/dy/hooks)' &&
    ! printf '%s' "$_out" | grep -qF "$(printf '/tmp/d\ty/hooks')"; then
    pass "doctor git-heal: the foreign value renders the control-byte-stripped form (#870 a A4)"
else
    fail "doctor git-heal: A4 foreign strip arm (out=$(printf '%s' "$_out" | grep -F 'foreign' | head -2)) (#870 a A4)"
fi
# A1 (#870 a), reshaped by #892: the drift why-texts used to render
# the control-byte-stripped sibling of the RAW conf value — the #892
# shape gate now empties every value outside A-Za-z0-9_.- BEFORE the
# compares (devshow's strip stays as defense in depth for a charset
# that can no longer carry control bytes), so a junk conf degrades
# like an empty one: no drift rows, state unknown. The fixture keeps
# the control-byte junk the A1 arm planted (a non-flag junk shape
# beside the #892 flag arm above); the mirror harness runs it.
_dgh_run_dujunk() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        export GH_STORAGE="$WORK/dgh/ptstor" GH_CONF_RELAX=1
        INSTALL_CONF="$WORK/dgh/install-junk.conf"
        DOCTOR_ROOT="${1:-$WORK/dgh/proj}"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1
}
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' \
    "$(printf 'dev\tjunk')" "$WORK/dgh/ptstor" >"$WORK/dgh/install-junk.conf"
_out=$(_dgh_run_dujunk || true)
if printf '%s' "$_out" | grep -qF "(not devjunk)"; then
    fail "doctor git-heal: junk DEFAULT_USER still fired drift rows — #892 gate regressed (out=$(printf '%s' "$_out" | grep -F 'not dev' | head -2)) (#870 a A1 reshaped)"
elif printf '%s' "$_out" | grep -q 'git-heal.*unknown'; then
    pass "doctor git-heal: a junk DEFAULT_USER degrades to unknown through the #892 gate (#870 a A1 reshaped)"
else
    fail "doctor git-heal: junk DEFAULT_USER degraded silently (no unknown row) (out=$(printf '%s' "$_out" | head -3)) (#870 a A1 reshaped)"
fi
# Restore the ambient ON state the earlier arms trained (the #836/#840
# arms below assert drift rows, state-independent, but the pointer
# arms further down rely on the fixture gitconfig's recorded value).
git config -f "$WORK/dgh/devhome/.gitconfig" core.hooksPath \
    "$WORK/dgh/lib/git-heal/hooks"
# #836 other-write leg: the effectively-writable key covers
# other-write too (position 9 of stat %A) — a 646 config is drift
# even with the group leg quiet.
_ddr_reset
chmod 646 "$WORK/dgh/proj/.git/config"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git/config — other-writable" &&
    ! printf '%s' "$_out" | grep -qF 'group-writable'; then
    pass "doctor git-heal: other-writable config renders its drift row, group leg quiet (#836)"
else
    fail "doctor git-heal: other-write arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#836)"
fi
# #839 a F2: a combined group+other write names BOTH grants — two
# case blocks (POSIX case runs the first match only; one block would
# swallow the other-write leg on 666-class modes).
_ddr_reset
chmod 666 "$WORK/dgh/proj/.git/config"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF 'config — group-writable, other-writable'; then
    pass "doctor git-heal: a 666 config names group and other write (combined shape) (#839 a F2)"
else
    fail "doctor git-heal: combined-write arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#839 a F2)"
fi
# #839 a F1: the drift hint names the remedy that actually repairs —
# '--refresh' (bare update is stamp-gated; storage re-heals on every
# bare update, the classic re-pin does not).
_ddr_reset
chmod 664 "$WORK/dgh/proj/.git/config"
_out=$(_dgh_run || true)
if printf '%s' "$_out" | grep -qF "'sudo opk update --refresh'; bare 'sudo opk update' re-heals"; then
    pass "doctor git-heal: the drift hint names --refresh, bare update as storage-only (#839 a F1)"
else
    fail "doctor git-heal: drift-hint arm (out=$(printf '%s' "$_out" | grep -F 're-apply' | head -2)) (#839 a F1)"
fi
# getfacl-missing degrade arm (restricted PATH): the ACL leg degrades
# to ONE counted warn row while the other checks keep rendering.
mkdir -p "$WORK/dgh/nogfacl"
# Same #955 pre-check as the status-core nogfacl twin: a listed tool
# missing from the host shrinks the stub instead of aborting the
# suite — the ACL leg keeps its counted-warn degrade row.
for _ddr_b in stat find git getent cut grep wc sed; do
    command -v "$_ddr_b" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_ddr_b")" "$WORK/dgh/nogfacl/$_ddr_b"
done
chmod -t "$WORK/dgh/proj/.git"
_out=$(
    (
        PATH="$WORK/dgh/nogfacl:$STUB"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/proj"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF 'heal drift ACLs not checked — getfacl unavailable' &&
    printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "doctor git-heal: missing getfacl degrades the ACL leg loudly, checks survive (#653 W1)"
else
    fail "doctor git-heal: getfacl-degrade arm (out=$(printf '%s' "$_out" | head -3)) (#653 W1)"
fi
# Pointer-target arm: drift rows name the RESOLVED storage gitdir (the
# #777 twin — the ptproj fixture from the pointer classification arm).
_out=$(_dgh_run "$WORK/dgh/ptproj" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/ptstor/ptproj.git — sticky bit missing on the gitdir"; then
    pass "doctor git-heal: a pointer project's drift rows name the resolved gitdir (#653 W1)"
else
    fail "doctor git-heal: pointer drift rows (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W1)"
fi
# a B5: a hand-QUOTED DEFAULT_USER must not fire the owner drift row —
# the extraction strips quotes like the DOCTOR_USER sibling idiom, and
# the state leg heals with it (getent sees the stripped name, so the
# state row is not "unknown"). The fixture is otherwise healed
# (_ddr_reset: the getfacl arm above left the sticky stripped).
printf 'DEFAULT_USER="%s"\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' "$(id -un)" \
    "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
_ddr_reset
_out=$(_dgh_run || true)
printf 'DEFAULT_USER=%s\nOPENCODE_USER=opencode-dgh-agent\nGITDIR_STORAGE=%s\n' "$(id -un)" \
    "$WORK/dgh/ptstor" >"$WORK/dgh/install.conf"
if ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — ' &&
    ! printf '%s' "$_out" | grep -q "git-heal.*unknown"; then
    pass "doctor git-heal: a quoted DEFAULT_USER compares stripped, state resolves (#785 a B5)"
else
    fail "doctor git-heal: quoted-conf arm (out=$(printf '%s' "$_out" | grep -E 'heal drift|git-heal' | head -3)) (#785 a B5)"
fi

# --- #653 wave 2: group/setgid leg, repo-config keys, worktree arms ---------------
# The status-core twin's arms over doctor's per-project shape (ASCII
# dash vocabulary). Dedicated fixture: a classic repo with ONE real
# worktree (dgh/proj is init-only, no commit — no worktree possible
# there), explicit modes everywhere; the reset heals the full W2
# contract and restores the reg files' content from pristine copies.
mkdir -p "$WORK/dgh/wt2"
git -C "$WORK/dgh/wt2" init -q -b main repo
git -C "$WORK/dgh/wt2/repo" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$WORK/dgh/wt2/repo" worktree add -q "$WORK/dgh/wt2/awt" -b awtb 2>/dev/null
mkdir -p "$WORK/dgh/wt2/regkeep"
cp "$WORK/dgh/wt2/repo/.git/worktrees/awt/commondir" "$WORK/dgh/wt2/regkeep/"
cp "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir" "$WORK/dgh/wt2/regkeep/"
_dwt_reset() {
    chmod 3770 "$WORK/dgh/wt2/repo/.git"
    chmod 644 "$WORK/dgh/wt2/repo/.git/config"
    chmod 755 "$WORK/dgh/wt2/repo/.git/hooks"
    chmod 3770 "$WORK/dgh/wt2/repo/.git/worktrees"
    cp "$WORK/dgh/wt2/regkeep/commondir" "$WORK/dgh/wt2/repo/.git/worktrees/awt/commondir"
    cp "$WORK/dgh/wt2/regkeep/gitdir" "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
    chmod 644 "$WORK/dgh/wt2/repo/.git/worktrees/awt/commondir" \
        "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
    rm -f "${WORK:?}/dgh/wt2/repo/.git/hooks/pre-commit"
    git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" \
        --unset-all core.fsmonitor 2>/dev/null || true
    git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" \
        --unset-all core.editor 2>/dev/null || true
    git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" \
        --unset-all core.pager 2>/dev/null || true
}
# Group-access/setgid leg (the #785 fold): 1700 keeps sticky, kills
# the group leg — the shape that stayed quiet on every surface (the
# status twin's comment carries the measured shapes; this arm adds
# the true '---' form via symbolic g-s).
_dwt_reset
chmod 1700 "$WORK/dgh/wt2/repo/.git"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git — group access/setgid missing on the gitdir" &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir'; then
    pass "doctor git-heal: a 1700 gitdir renders the group-access row, sticky stays quiet (#653 W2)"
else
    fail "doctor git-heal: group leg 1700 arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
_dwt_reset
chmod g-rwx,g-s "$WORK/dgh/wt2/repo/.git"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git — group access/setgid missing on the gitdir" &&
    [ "$(stat -c %A "$WORK/dgh/wt2/repo/.git")" = 'drwx-----T' ]; then
    pass "doctor git-heal: the fully-stripped group leg renders the row too (--- arm) (#653 W2)"
else
    fail "doctor git-heal: group leg --- shape (mode=$(stat -c %A "$WORK/dgh/wt2/repo/.git"); out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
# Plain-x discrimination: a 755 clone fires the sticky row only.
_dwt_reset
chmod 755 "$WORK/dgh/wt2/repo/.git"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir' &&
    ! printf '%s' "$_out" | grep -qF 'group access/setgid'; then
    pass "doctor git-heal: a 755 clone fires the sticky row only, never the group row (#653 W2)"
else
    fail "doctor git-heal: group leg 755 arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
# Suspicious repo-config keys: one row per gitdir, key names only
# (the injection twin: crafted values never reach the row).
_dwt_reset
git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" core.fsmonitor /usr/bin/false
git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" \
    core.editor "$(printf 'ev\033[31mil')"
printf '[core]\n\tpager = line1\\\n\tline2\n' >>"$WORK/dgh/wt2/repo/.git/config"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "suspicious repo-config keys in $WORK/dgh/wt2/repo/.git/config:" &&
    printf '%s' "$_out" | grep -qF 'core.fsmonitor,core.editor,core.pager' &&
    ! printf '%s' "$_out" | grep -qF 'line2' &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033[31m')"; then
    pass "doctor git-heal: planted repo-config keys render key names only, never values (#653 W2)"
else
    fail "doctor git-heal: repo-keys arm (out=$(printf '%s' "$_out" | grep -F 'repo keys' | head -2)) (#653 W2)"
fi
# Symlinked-config skip arm: the wave-1 symlink row fires, the key
# probe never reads through the link.
_dwt_reset
mv "$WORK/dgh/wt2/repo/.git/config" "$WORK/dgh/wt2/cfg-real"
printf '[core]\n\tfsmonitor = planted\n' >"$WORK/dgh/wt2/cfg-decoy"
ln -s "$WORK/dgh/wt2/cfg-decoy" "$WORK/dgh/wt2/repo/.git/config"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/config is a symlink" &&
    ! printf '%s' "$_out" | grep -qF 'suspicious repo-config keys'; then
    pass "doctor git-heal: a symlinked config renders the symlink row, no key read-through (#653 W2)"
else
    fail "doctor git-heal: symlinked-config arm (out=$(printf '%s' "$_out" | grep -E 'heal drift|repo keys' | head -2)) (#653 W2)"
fi
rm -f "${WORK:?}/dgh/wt2/repo/.git/config"
mv "$WORK/dgh/wt2/cfg-real" "$WORK/dgh/wt2/repo/.git/config"
rm -f "${WORK:?}/dgh/wt2/cfg-decoy"
# Worktree arms: group-write on a registration pointer file.
_dwt_reset
chmod 664 "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir — group-writable" &&
    printf '%s' "$_out" | grep -qF 'the heal pins them developer-owned 644 under a sticky'; then
    pass "doctor git-heal: a group-writable registration pointer renders its row (#653 W2)"
else
    fail "doctor git-heal: worktree group-write arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Other-write on a registration pointer: the strict legs mirror the
# entries loop's effective-write legs (#839 a F3).
_dwt_reset
chmod 646 "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir — other-writable"; then
    pass "doctor git-heal: an other-writable registration pointer renders its row (#839 a F3)"
else
    fail "doctor git-heal: worktree other-write arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#839 a F3)"
fi
# Collection sticky arm.
_dwt_reset
chmod -t "$WORK/dgh/wt2/repo/.git/worktrees"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees — sticky bit missing on the collection"; then
    pass "doctor git-heal: a non-sticky worktrees collection renders its row (#653 W2)"
else
    fail "doctor git-heal: collection sticky arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# --- #1202: the dead-stat arms render counted unknown rows --------------------
# The doctor twins of the status conversions (gitdir verdict legs, the
# worktrees collection, both .git owner legs) each render their own
# unknown row when the probe cannot run — the pre-fix "" arms folded
# the death into a silent clean. Arms drive the OPERAND-KEYED PATH
# STUB (the pr-01099 drive class: real binary baked absolute, unquoted
# delimiter, every runtime $ escaped): only the marked operand dies,
# every other stat call delegates — deterministic and root-hermetic.
# The cause line carries the (stub) marker so the pin discriminates
# the intended arm.
_dgh_stat_real="$(command -v stat)"
mkdir -p "$WORK/dgh/dstbin"
cat >"$WORK/dgh/dstbin/stat" <<EOF
#!/bin/sh
if [ "\${DGH_STAT_DEAD:-}" = "1" ] &&
    [ "\$2" = "\${DGH_STAT_DEAD_FMT:-}" ] &&
    [ "\$3" = "\${DGH_STAT_DEAD_PATH:-}" ]; then
    echo "stat: cannot statx '\$3': Permission denied (stub)" >&2
    exit 1
fi
exec "$_dgh_stat_real" "\$@"
EOF
chmod 755 "$WORK/dgh/dstbin/stat"
# The dead-stat drive: the stub in front, the section run in the same
# subshell shape _dgh_run uses (the wtstub drive's bespoke pattern —
# _dgh_run hardcodes PATH and cannot take a prefix).
_dgh_dst_run() {
    (
        PATH="$WORK/dgh/dstbin:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        export GH_STORAGE="$WORK/dgh/ptstor" GH_CONF_RELAX=1
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="${1:-$WORK/dgh/proj}"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1
}
# Gitdir verdict legs: %A dies on the drifted gitdir — the unknown row
# names the death and BOTH verdicts stay silent (a live probe would
# render the sticky row, so the absence leg proves the death was
# observed).
_ddr_reset
chmod -t "$WORK/dgh/proj/.git"
_dgh_rc=0
_out="$(DGH_STAT_DEAD=1 DGH_STAT_DEAD_FMT=%A \
    DGH_STAT_DEAD_PATH="$WORK/dgh/proj/.git" _dgh_dst_run)" || _dgh_rc=$?
if [ "$_dgh_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "gitdir mode unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "doctor git-heal: a dead gitdir stat renders the unknown row, verdicts stay silent (#1202)"
else
    fail "doctor git-heal: gitdir dead-stat arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#1202)"
fi
# .git owner gitdir leg: %U dies on the gitdir — the unknown row
# fires, the wholesale-swap row never reads a compared owner pair.
_ddr_reset
_dgh_rc=0
_out="$(DGH_STAT_DEAD=1 DGH_STAT_DEAD_FMT=%U \
    DGH_STAT_DEAD_PATH="$WORK/dgh/proj/.git" _dgh_dst_run)" || _dgh_rc=$?
if [ "$_dgh_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git — owner unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'wholesale .git swap suspected'; then
    pass "doctor git-heal: a dead gitdir owner stat renders the unknown row (#1202)"
else
    fail "doctor git-heal: owner gitdir dead-stat arm (out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2)) (#1202)"
fi
# .git owner project-dir leg: %U dies on the project dir (the gitdir
# probe stays alive) — the project-leg wording fires.
_ddr_reset
_dgh_rc=0
_out="$(DGH_STAT_DEAD=1 DGH_STAT_DEAD_FMT=%U \
    DGH_STAT_DEAD_PATH="$WORK/dgh/proj" _dgh_dst_run)" || _dgh_rc=$?
if [ "$_dgh_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "$WORK/dgh/proj/.git — project-dir owner unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)'; then
    pass "doctor git-heal: a dead project-dir owner stat renders its unknown row (#1202)"
else
    fail "doctor git-heal: owner project dead-stat arm (out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2)) (#1202)"
fi
# Worktrees collection: %A dies on the non-sticky collection — the
# unknown row fires and the collection verdict stays silent.
_dwt_reset
chmod -t "$WORK/dgh/wt2/repo/.git/worktrees"
_dgh_rc=0
_out="$(DGH_STAT_DEAD=1 DGH_STAT_DEAD_FMT=%A \
    DGH_STAT_DEAD_PATH="$WORK/dgh/wt2/repo/.git/worktrees" _dgh_dst_run "$WORK/dgh/wt2/repo")" || _dgh_rc=$?
if [ "$_dgh_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "worktrees — sticky state unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing on the collection'; then
    pass "doctor git-heal: a dead collection stat renders the unknown row, verdict stays silent (#1202)"
else
    fail "doctor git-heal: collection dead-stat arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#1202)"
fi
# Disarmed control: the stub sits in PATH with no arm env — every
# probe delegates, and the drifted collection renders its verdict as
# before (the stub is neutral; the verdict path survives it).
_dwt_reset
chmod -t "$WORK/dgh/wt2/repo/.git/worktrees"
_dgh_rc=0
_out="$(_dgh_dst_run "$WORK/dgh/wt2/repo")" || _dgh_rc=$?
if [ "$_dgh_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "sticky bit missing on the collection" &&
    ! printf '%s' "$_out" | grep -qE 'state unknown|mode unknown|owner unknown'; then
    pass "doctor git-heal: the disarmed stub delegates; verdicts as before (#1202 control)"
else
    fail "doctor git-heal: dead-stub control (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#1202 control)"
fi
# Owner arm (FORMAT-AWARE stat stub): %U rogue on a registration
# gitdir file, %A healed everywhere.
mkdir -p "$WORK/dgh/wtstub"
cat >"$WORK/dgh/wtstub/stat" <<'EOF'
#!/bin/sh
case "$2" in
%A)
    case "$3" in
    */.git | */.git/worktrees) printf 'drwxrws--T\n' ;;
    *) printf -- '-rw-r--r--\n' ;;
    esac
    ;;
%U)
    case "$3" in
    */worktrees/*/gitdir) printf 'rogue\n' ;;
    *) printf '%s\n' "$(id -un)" ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/dgh/wtstub/stat"
_dwt_reset
_out=$(
    (
        PATH="$WORK/dgh/wtstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        . "$UI_LIB"
        . "$LIB"
        INSTALL_CONF="$WORK/dgh/install.conf"
        DOCTOR_ROOT="$WORK/dgh/wt2/repo"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir — rogue-owned (not $(id -un))"; then
    pass "doctor git-heal: a foreign-owned registration pointer renders its row (#653 W2)"
else
    fail "doctor git-heal: worktree owner arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Back-reference swap arm (the fs-baseline .git-pointer residual).
_dwt_reset
printf 'gitdir: %s\n' "$WORK/dgh/wt2/repo/.git" >"$WORK/dgh/wt2/awt/.git"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt — its worktree's .git does not" &&
    printf '%s' "$_out" | grep -qF 'swapped pointer'; then
    pass "doctor git-heal: a swapped worktree .git pointer renders the back-reference row (#653 W2)"
else
    fail "doctor git-heal: swap arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
printf 'gitdir: %s\n' "$WORK/dgh/wt2/repo/.git/worktrees/awt" >"$WORK/dgh/wt2/awt/.git"
# Prunable arm: detail line, never a counted warn.
_dwt_reset
mv "$WORK/dgh/wt2/awt/.git" "$WORK/dgh/wt2/awt/.git.orig"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt names a gone worktree (prunable" &&
    printf '%s' "$_out" | grep -qE '^  worktree .*gone worktree' &&
    ! printf '%s' "$_out" | grep -qF "does not"; then
    pass "doctor git-heal: a prunable registration renders an owning plain row, no warn (#653 W2, #787 a A2)"
else
    fail "doctor git-heal: prunable arm (out=$(printf '%s' "$_out" | grep 'worktree' | head -2)) (#653 W2, #787 a A2)"
fi
mv "$WORK/dgh/wt2/awt/.git.orig" "$WORK/dgh/wt2/awt/.git"
# Malformed back-reference arm.
_dwt_reset
printf 'ev\033[31mil\n' >"$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir — malformed back-reference" &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033[31m')"; then
    pass "doctor git-heal: a malformed back-reference renders its row without the payload (#653 W2)"
else
    fail "doctor git-heal: malformed-ref arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Healed control: none of the new rows render.
_dwt_reset
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if ! printf '%s' "$_out" | grep -qE 'worktree|repo keys|group access/setgid'; then
    pass "doctor git-heal: the fully-healed W2 fixture renders no new rows (#653 W2 control)"
else
    fail "doctor git-heal: healed W2 control fired (out=$(printf '%s' "$_out" | grep -E 'worktree|repo keys|group access' | head -3)) (#653 W2)"
fi
# Layout-split arm (the storage contract): the §777 ptproj fixture
# gains a real worktree; group-writable reg pointer files under the
# storage root stay quiet (#779 leaves the subtree g+rw by design).
git --git-dir="$WORK/dgh/ptstor/ptproj.git" worktree add -q "$WORK/dgh/ptwt" -b ptwb 2>/dev/null
chmod 664 "$WORK/dgh/ptstor/ptproj.git/worktrees/ptwt/commondir" \
    "$WORK/dgh/ptstor/ptproj.git/worktrees/ptwt/gitdir"
_out=$(_dgh_run "$WORK/dgh/ptproj" || true)
if ! printf '%s' "$_out" | grep -qF "$WORK/dgh/ptstor/ptproj.git/worktrees/ptwt"; then
    pass "doctor git-heal: storage-layout registration pointer files stay quiet at g+rw (#653 W2)"
else
    fail "doctor git-heal: storage relaxed arm fired (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi

# --- #787 review a: fix-wave pins (the status-core twin's arms) ---------------------
# a A1/a B2: no storage key in install.conf + an env GH_STORAGE
# pointing at the classic tree -- the strict contract must hold (the
# pre-fix empty-prefix degeneration to /*).
_dwt_reset
chmod 664 "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir"
printf '# no storage key here\n' >"$WORK/dgh/install-nostor.conf"
_out=$(
    (
        GH_STORAGE="$WORK/dgh/wt2"
        # GH_CONF_RELAX: the simulated attack value must PASS the
        # reader-side validation (wrong-mechanism trap, the status
        # twin's comment).
        export GH_STORAGE GH_CONF_RELAX=1 NO_COLOR=1 GH_GITCONFIG="$WORK/dgh/devhome/.gitconfig" \
            GH_LIBDIR="$WORK/dgh/lib"
        PATH="$STUB:$PATH"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$_dgh_repo_lib/sh/git-heal-core.sh"
        INSTALL_CONF="$WORK/dgh/install-nostor.conf"
        DOCTOR_ROOT="$WORK/dgh/wt2/repo"
        DOCTOR_USER=opencode-dgh-agent
        doctor_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/dgh/wt2/repo/.git/worktrees/awt/gitdir — group-writable"; then
    pass "doctor git-heal: no storage key keeps the strict contract; env GH_STORAGE cannot relax it (#787 a A1/a B2)"
else
    fail "doctor git-heal: empty-stor strict arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#787 a A1/a B2)"
fi
# a C5: camelCase hooksPath renders its lowercased row.
_dwt_reset
git -C "$WORK/dgh/wt2/repo" config -f "$WORK/dgh/wt2/repo/.git/config" core.hooksPath /tmp/e2e-evil
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF 'suspicious repo-config keys in' &&
    printf '%s' "$_out" | grep -qF 'core.hookspath'; then
    pass "doctor git-heal: a camelCase hooksPath plant renders its lowercased row (#787 a C5)"
else
    fail "doctor git-heal: hooksPath tolower arm (out=$(printf '%s' "$_out" | grep -F 'repo keys' | head -1)) (#787 a C5)"
fi
# b A1 (the round-a B3 arm reworked): UTF-8 pointer content must
# SURVIVE into the row text (the status twin's comment carries the
# trade).
_dwt_reset
_en=$(printf '\342\200\223')
printf 'gitdir: %s%s\n' "$WORK/dgh/wt2/repo/.git" "$_en" >"$WORK/dgh/wt2/awt/.git"
_out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
if printf '%s' "$_out" | grep -qF "its worktree's .git does not" &&
    printf '%s' "$_out" | grep -qF "$_en"; then
    pass "doctor git-heal: the swap row preserves UTF-8 pointer content (#787 b A1)"
else
    fail "doctor git-heal: UTF-8 preservation arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#787 b A1)"
fi
printf 'gitdir: %s\n' "$WORK/dgh/wt2/repo/.git/worktrees/awt" >"$WORK/dgh/wt2/awt/.git"
# a B4: the traversability notice. Root-hermetic (#818 a T4): root
# reads through 000, the notice never renders there — gate + disclose,
# like the peers (this suite's first non-root disclosure).
if [ "$(id -u)" != 0 ]; then
    _dwt_reset
    chmod 000 "$WORK/dgh/wt2/repo/.git"
    _out=$(_dgh_run "$WORK/dgh/wt2/repo" || true)
    if printf '%s' "$_out" | grep -qF "entry rows under $WORK/dgh/wt2/repo/.git may be incomplete (not traversable)" &&
        printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir'; then
        pass "doctor git-heal: a non-traversable gitdir renders the incompleteness notice (#787 a B4)"
    else
        _tcap=$(printf '%s' "$_out" | grep -F 'traversable' | head -1)
        fail "doctor git-heal: traversability notice arm (out=$_tcap) (#787 a B4)"
    fi
else
    echo "  pin skipped: traversability notice needs a non-root uid (root reads through 000) (#818 a T4)"
fi

# --- sweep floor: doctor-core's python3 sites run -I (#249) ------------------------
# Comment-strip rider per conventions.md ("Source-counting pins") -- a
# commented-out site must not count. Four sites: cntrl_bad,
# show_sanitize, load_policy, the detect write block.
_pc=$(live_src "$LIB" | grep -c 'python3 -I' || true)
if [ "${_pc:-0}" = 4 ]; then
    pass "sweep floor: doctor-core.sh python3 calls run -I (all $_pc sites, #249)"
else
    fail "doctor-core.sh must run exactly 4 python3 sites with -I (found ${_pc:-0}) (#249)"
fi

# Review a A2 (#875): the doctor's two blocking pointer reads (the
# registration gitdir head, the worktree pointer sed) carry regular-
# file re-checks — race-window gates are unreachable behaviorally
# without racing the pass, so the pins are NR-compare order pins over
# live source (the #1023 shape, issue #1195): each re-check line must
# sit ahead of its blocking read and a missing anchor reds loud; the
# count leg keeps the old dimension (the bref needle matches the elif
# + the re-check = 2).
_obg_lines="$(live_src "$LIB" | grep -nF -e 'if [ ! -f "$_dgh_bg" ]; then' -e '_dgh_bref=$(head' || true)"
_obg_n="$(printf '%s\n' "${_obg_lines:-}" | grep -cF 'if [ ! -f "$_dgh_bg" ]' || true)"
_obg_re="$(printf '%s\n' "${_obg_lines:-}" | grep -F 'if [ ! -f "$_dgh_bg" ]' | head -1 | cut -d: -f1)"
_obg_hd="$(printf '%s\n' "${_obg_lines:-}" | grep -F '_dgh_bref=$(head' | cut -d: -f1)"
if [ "${_obg_n:-0}" -eq 1 ] && [ "${_obg_re:-0}" -lt "${_obg_hd:-0}" ]; then
    pass "#875 a A2: the doctor re-checks the registration gitdir before the blocking head (order pin)"
else
    fail "#875 a A2: gitdir re-check order/count (n=${_obg_n:-0} re=${_obg_re:-} head=${_obg_hd:-})"
fi
_obr_lines="$(live_src "$LIB" | grep -nF -e 'if [ ! -f "$_dgh_bref" ]; then' -e '_dgh_btgt=$(sed -n' || true)"
_obr_n="$(printf '%s\n' "${_obr_lines:-}" | grep -cF 'if [ ! -f "$_dgh_bref" ]' || true)"
_obr_first="$(printf '%s\n' "${_obr_lines:-}" | grep -F 'if [ ! -f "$_dgh_bref" ]' | head -1 | cut -d: -f1)"
_obr_last="$(printf '%s\n' "${_obr_lines:-}" | grep -F 'if [ ! -f "$_dgh_bref" ]' | tail -1 | cut -d: -f1)"
_obr_sd="$(printf '%s\n' "${_obr_lines:-}" | grep -F '_dgh_btgt=$(sed' | cut -d: -f1)"
if [ "${_obr_n:-0}" -eq 2 ] && [ "${_obr_first:-0}" -lt "${_obr_sd:-0}" ] &&
    [ "${_obr_last:-0}" -lt "${_obr_sd:-0}" ]; then
    pass "#875 a A2: the doctor re-checks the worktree pointer before the blocking sed (order pin, elif + re-check)"
else
    fail "#875 a A2: bref order (n=${_obr_n:-0} first=${_obr_first:-} last=${_obr_last:-} sed=${_obr_sd:-})"
fi

# --- #1075 pr 2: the unknown-flag refusal renders the argv twin --------------
# doctor_cli's `-*` arm renders refused operator argv through the C0+DEL
# twin (faithful display), printf-side renderer (#1083 a A1). Driven REAL:
# the subshell sources the lib and calls doctor_cli — the exit-64 rc IS the
# subshell rc. The absence leg scopes to the error row (the usage rows
# share the capture and are kit-constant text).
_doa_esc="--ba$(printf '\033')d"
_doa_rc=0
_doa_out="$(sh -c '. "$1"; doctor_cli "$2"' _ "$LIB" "$_doa_esc" 2>&1)" || _doa_rc=$?
_doa_row="$(printf '%s\n' "$_doa_out" | grep -F 'unknown flag')"
if [ "$_doa_rc" -eq 64 ] &&
    printf '%s' "$_doa_row" | grep -qF "unknown flag '--bad'" &&
    ! printf '%s' "$_doa_row" | grep -q "$(printf '\033')"; then
    pass "doctor unknown-flag refusal: ESC argv renders the scrubbed twin, rc 64 (#1075 pr 2)"
else
    fail "doctor unknown-flag ESC scrub broken (rc=$_doa_rc row=$(printf '%s' "$_doa_row" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "doctor unknown-flag refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_do_arg_show="$(printf'
check_live "doctor unknown-flag refusal renders the twin (row pin, #1075 pr 2)" \
    "$LIB" -Fq "unknown flag '\$_do_arg_show'"

suite_done "doctor core tests"
