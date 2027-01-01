#!/bin/sh
# Unit tests for sh/install-core.sh (issue #346, wave 3): the install
# run's phase functions, sourced from the lib the way install.sh sources
# them (kit_source) — the log.sh pin pattern (source the lib, call the
# function, stub the environment). This suite is the #396 payoff: the
# wrapped helpers below used to be indentation-anchored block extractions
# in test-install-args.sh (0.0.44a V15, 0.0.44b W6/W14, 0.0.44a V1) —
# the wave-3 wrap makes them real function pins (issue #958 later adds
# install_dev_home_resolve, born as a function, not an extraction). The
# root-run phase
# flows (user creation, provisioning, deploys) stay with e2e (category
# 3, no coverage promise). This suite pins what only the DECOMPOSED
# shape can pin:
#   - sourcing purity: definitions only, zero top-level side effects
#   - the three phases + the wrapped helpers are defined by sourcing
#   - the pairing guard (#413, #452): real lib passes, truncated lib dies
#     loud, and both completeness riders (every phase the entry calls
#     AND every function the lib defines — comment-stripped,
#     boundary-anchored)
#   - install.sh resolves the lib via kit_source from $SCRIPT_DIR (the
#     checkout/fetched tree) and has NO $LIBDIR fallback — install.sh
#     never runs from the installed tree (presence-level; driving the
#     loud-die arm needs a broken fetch tree — deliberately not pinned,
#     pin-cost budget)
#   - the entry sequences the three phases in run order
#   - install_agents_form_normalize: every accepted form -> its letter
#   - the reuse guards: deviating home/group abort loud with the
#     remediation, matching values pass silently (getent/id stubs keep
#     every arm deterministic — the 0.0.46a F2 class)
#   - install_project_roots_select: both EOF bails (outer V6, inner W6)
#     abort after 5 empty reads instead of spinning, skip resolves,
#     custom paths ride project_path_sane/_PP_NORM
# Run: sh tests/unit/test-install-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
INSTALL="$SCRIPT_DIR/../../files/install.sh"

# Shared harness (issue #394): pass/fail, counters + the work registry
# (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)"

# --- 1. sourcing purity: definitions only, zero side effects ----------------------
_purity_out=$(sh -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing install-core.sh runs nothing, prints nothing"
else
    fail "sourcing install-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi

# --- 2. every phase function + wrapped helper is defined by sourcing -------------
_defs="do_plan_phase do_ddev_phase do_deploy_phase
install_reuse_home_guard install_reuse_group_guard
install_dev_home_resolve
install_project_roots_select install_agents_form_normalize
install_deploy_library pickup_source_sane"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
if [ -z "$_missing" ]; then
    # the count derives from the list (the section-lib registration rule,
    # agent/gates.md) — a new helper updates the row by construction
    pass "all $(printf '%s' "$_defs" | wc -w) phase/helper functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 2b. named-cause mktemp in the agent-config deploy (#479 a F18) ---------------
# install-core runs set -eu: the raw `mktemp || return 1` aborted the
# whole install with only mktemp's own diagnostic, the interrupted
# action unnamed (the config.sh git-config #431 twin's guard names
# exactly this site). The helper is nested inside do_deploy_phase, so
# the pin extracts its definition by indent span and drives the REAL
# body: a dead TMPDIR must die with the family wording, rc 1 — the
# behavioral-probe exemption (an eval'd extraction, not a count).
_f18_src="$(sed -n '/^    _oc_install_agent_config() {/,/^    }$/p' "$LIB")"
if [ -n "$_f18_src" ]; then
    _rc=0
    _out=$(TMPDIR="$WORK/no-such-tmpdir-f18" sh -c '
        eval "$1"
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        _oc_install_agent_config
    ' _ "$_f18_src" 2>&1) || _rc=$?
    if [ "$_rc" -eq 1 ] &&
        printf '%s' "$_out" | grep -qF 'mktemp failed (is $TMPDIR writable?) — agent config NOT deployed'; then
        pass "agent-config mktemp failure names the interrupted action (#479 a F18)"
    else
        fail "agent-config mktemp failure must name the action (rc=$_rc out=$_out) (#479 a F18)"
    fi
else
    fail "_oc_install_agent_config extractable (#479 a F18)"
fi

# --- 3. the entry resolves the lib from its own tree, no LIBDIR fallback ----------
# install.sh never runs from the installed tree (re-deploys go through
# update.sh), so a deployed-lib fallback could feed stale phases to a
# newer streamed script — the resolver must stay kit_source/$SCRIPT_DIR.
# Comment-strip on the positive conjunct (conventions.md
# "Source-counting pins", the #451 a Q3 shape): a commented-out
# kit_source line must not satisfy the pin. The no-fallback ABSENCE leg
# stays un-ridden (absence pins are out of scope — a commented-out
# forbidden line SHOULD keep counting there).
if live_src "$INSTALL" |
    grep -qF 'kit_source "$SCRIPT_DIR/opencode-permissions-kit-lib/sh/install-core.sh"' &&
    ! grep -q 'LIBDIR/sh/install-core' "$INSTALL"; then
    pass "install.sh kit_sources install-core.sh from \$SCRIPT_DIR, no \$LIBDIR fallback"
else
    fail "install.sh resolver shape (kit_source from \$SCRIPT_DIR, no LIBDIR fallback)"
fi
# resolver sits before the phase calls (a later kit_source would still
# define the functions in time, but the block ordering is the documented
# shape — checkout cluster first, phases called from Main)
_kit_ln=$(grep -n 'kit_source "$SCRIPT_DIR/opencode-permissions-kit-lib/sh/install-core.sh"' "$INSTALL" | cut -d: -f1)
_plan_ln=$(grep -n '^do_plan_phase$' "$INSTALL" | cut -d: -f1)
if [ -n "$_kit_ln" ] && [ -n "$_plan_ln" ] && [ "$_kit_ln" -lt "$_plan_ln" ]; then
    pass "kit_source line precedes the phase calls (order pin)"
else
    fail "kit_source line precedes the phase calls (kit=$_kit_ln plan=$_plan_ln)"
fi
# the entry sequences all three phases in run order (plan -> ddev -> deploy)
_p1=$(grep -n '^do_plan_phase$' "$INSTALL" | cut -d: -f1)
_p2=$(grep -n '^do_ddev_phase$' "$INSTALL" | cut -d: -f1)
_p3=$(grep -n '^do_deploy_phase$' "$INSTALL" | cut -d: -f1)
if [ -n "$_p1" ] && [ -n "$_p2" ] && [ -n "$_p3" ] &&
    [ "$_p1" -lt "$_p2" ] && [ "$_p2" -lt "$_p3" ]; then
    pass "entry calls plan -> ddev -> deploy in run order"
else
    fail "entry phase order (plan=$_p1 ddev=$_p2 deploy=$_p3)"
fi

# --- 4. install_agents_form_normalize: every accepted form -> its letter ----------
# 0.0.44a V1: `--migrate-agents move` must not silently degrade to a
# copy — the words normalize to the letters the dispatch compares.
for _pair in "m:m" "move:m" "c:c" "copy:c" "s:s" "skip:s"; do
    _in=${_pair%%:*}
    _want=${_pair##*:}
    _got=$(sh -c '. "$1" && _opk_ag="$2" && install_agents_form_normalize && printf "%s" "$_opk_ag"' _ "$LIB" "$_in")
    [ "$_got" = "$_want" ] &&
        pass "agents form '$_in' normalizes to '$_want'" ||
        fail "agents form '$_in' normalizes to '$_want' (got '$_got')"
done

# --- 5. the reuse guards (0.0.44a V15) ---------------------------------------------
# Stubbed getent/id keep every arm deterministic on every host (which
# users exist locally must not decide the pin — 0.0.46a F2). Output is
# observed the way a terminal sees it (ui_error -> stderr, merged).
# deviating home -> rc 1, names the shadow-home risk + remediation
# (#407 a P3: no env prefix — the stubs hardcode their answers)
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { :; }
    # deviating-home stub on a fictional non-/home prefix (#807 w2): the
    # shadow-home arm only needs a home that MISSES the shipped
    # /home/$OPENCODE_USER template — the prefix shape (non-/home) is
    # what the deviation class means.
    getent() { [ "$2" = "octest" ] && printf "x:x:1000:1000::/srv/some-user-max-mustermann:/bin/sh\n"; }
    id() { [ "$1" = "-gn" ] && printf "octest\n"; }
    install_reuse_home_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'shadow home' &&
    printf '%s' "$_out" | grep -q 'Move the user' &&
    ! printf '%s' "$_out" | grep -q 'primary group'; then
    pass "reuse guard: deviating home aborts with remediation (V15)"
else
    fail "reuse guard: deviating home aborts (rc=$_rc out=$_out)"
fi
# matching home -> the HOME guard passes silently (group guard not reached
# in this leg's shell — separate leg below drives it). BOUND (#807 w2): the
# stub home MUST spell the shipped /home/$OPENCODE_USER template with
# OPENCODE_USER=octest — the literal is the arm's subject (the silent-pass
# pin keys on the match); a fictional prefix would test a deviation, not
# the match.
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { :; }
    getent() { [ "$2" = "octest" ] && printf "x:x:1000:1000::/home/octest:/bin/sh\n"; }
    install_reuse_home_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 0 ] && [ -z "$_out" ]; then
    pass "reuse guard: matching home passes silently (V15)"
else
    fail "reuse guard: matching home passes silently (rc=$_rc out=$_out)"
fi
# foreign primary group -> rc 1, names the widened-baseline risk
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { :; }
    id() { [ "$1" = "-gn" ] && printf "users\n"; }
    install_reuse_group_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'foreign primary group' &&
    printf '%s' "$_out" | grep -q 'group of its own name'; then
    pass "reuse guard: foreign primary group aborts with remediation (V15)"
else
    fail "reuse guard: foreign primary group aborts (rc=$_rc out=$_out)"
fi
# own primary group -> rc 0 silent
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { :; }
    id() { [ "$1" = "-gn" ] && printf "octest\n"; }
    install_reuse_group_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 0 ] && [ -z "$_out" ]; then
    pass "reuse guard: own primary group passes silently (V15)"
else
    fail "reuse guard: own primary group passes silently (rc=$_rc out=$_out)"
fi
# #921: a control byte in the PROBE VALUE (the un-gated getent / id -gn
# outputs over hand-editable root-owned dbs) renders as the '?' mapping —
# the refusal rows ride the display copies, the raw bytes never reach the
# transcript. Stubs keep the arms deterministic on every host (0.0.46a F2).
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { printf "log: %s\n" "$*" >&2; }
    getent() { [ "$2" = "octest" ] && printf "x:x:1000:1000::/srv/x\033[31mhome:/bin/sh\n"; }
    install_reuse_home_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -qF "exists with home '/srv/x??31mhome'" &&
    printf '%s' "$_out" | grep -qF 'home deviation (octest -> /srv/x??31mhome)' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "reuse guard: control-byte home renders the display copy (#921)"
else
    fail "reuse guard: home sanitize leg failed (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(sh -c '
    . "$1"
    OPENCODE_USER="octest"
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    log() { printf "log: %s\n" "$*" >&2; }
    id() { [ "$1" = "-gn" ] && printf "grp\033p\n"; }
    install_reuse_group_guard
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -qF "exists with primary group 'grp?p'" &&
    printf '%s' "$_out" | grep -qF 'primary group deviation (octest -> grp?p)' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "reuse guard: control-byte group renders the display copy (#921)"
else
    fail "reuse guard: group sanitize leg failed (rc=$_rc out=$_out)"
fi
# #921 arm pins: the display copies are site-unique assignments. A
# WHOLE-HUNK revert (arm assignment + rows together) drops the literal
# and reds here; a ROW-ONLY revert keeps the arm literal — the
# behavioral ESC drives above (:227–:263) are the catchers there (the
# #1066 a A11 shape: arm pins for every new twin).
check_live "install arms the reuse-home refusal rows with a display copy (#921)" \
    "$LIB" -qF '_oc_home_disp="$(printf'
check_live "install arms the reuse-group refusal rows with a display copy (#921)" \
    "$LIB" -qF '_oc_pgrp_disp="$(printf'

# --- issue #1070: findings #1068 a A1 + #1068 b B4 (probe-value renders) ---------------
# The backup-skip log row and the binary-copy rows render the SANITIZED
# probe homes (_oc_gcfg_home / DEV_HOME are raw getent outputs over
# hand-editable root-owned passwd dbs; the #921 complement-form idiom).
# The A1 drive runs the REAL plan phase: the phase's system-path steps are
# neutralized for the sandbox (sudo/mkdir no-op stubs — the /var/backups
# BACKUP_DIR root never exists, so every root-side write attempt fails
# harmlessly and writes nothing; BACKUP_DIR never receives fixture data),
# and the ESC-named home is a real scratch path so the row exercises real
# path handling. The B4 behavioral drive is declined (the note at the
# block's end names the reachability reason); its twins ride the arm +
# row pins above.
check_live "install arms the backup-skip log row with a home display twin (#1068 a A1)" \
    "$LIB" -qF '_oc_gcfg_home_disp="$(printf'
check_live "install arms the binary-copy rows with a home display twin (#1068 b B4)" \
    "$LIB" -qF '_oc_dev_home_disp="$(printf'
# The wrapped rows: grep BOTH fragments of the house dq-splice wrap
# (agent/conventions.md "Formatting") — a contiguous-phrase needle would
# red on the wrap itself.
check_live "install backup-skip log row renders the home twin — wrap fragment 1 (#1068 a A1)" \
    "$LIB" -qF '(checked""\'
check_live "install backup-skip log row renders the home twin — wrap fragment 2 (#1068 a A1)" \
    "$LIB" -qF '${_oc_gcfg_home_disp}/.gitconfig and ${_oc_gcfg_home_disp}/.config/git/config'
check_live "install binary-copy error row renders the home twin — wrap fragment (#1068 b B4)" \
    "$LIB" -qF 'binary $_oc_dev_home_disp/.opencode/bin/opencode""\'
check_live "install binary-copy FAILED log renders the home twin (#1068 b B4)" \
    "$LIB" -qF 'binary copy FAILED: $_oc_dev_home_disp/.opencode/bin/opencode'
check_live "install binary-installed log renders the home twin (#1068 b B4)" \
    "$LIB" -qF 'official installer): $_oc_dev_home_disp/.opencode/bin/opencode'

# Drive (A1): the backup-skip log row over a control-byte probe home —
# getent stubbed to resolve the agent to a real ESC-named scratch home
# with neither gitconfig present; the phase runs past the root and distro
# gates (stubbed) to the backup block, and the assert demands the scrubbed
# row + the raw byte's absence.
_A1_HOME="$WORK/a1home/agentx$(printf '\033')y"
mkdir -p "$_A1_HOME"
# getent rides a PATH FILE (baked with the ESC home verbatim — printf
# substitution carries the byte into the stub body): the resolver's
# health gate (#1205) refuses a bare-name command -v result, so the
# drive's old getent() function stub stopped passing it.
mkdir -p "$WORK/a1bin"
printf '#!/bin/sh\nprintf "%%s" "%s"\n' "$_A1_HOME" >"$WORK/a1bin/getent"
chmod 755 "$WORK/a1bin/getent"
_a1_rc=0
_a1_out="$(SKIP_PROMPTS=true DEFAULT_USER=a1-dev OPENCODE_USER=a1-agent \
    sh -c '
        PATH="$3:$PATH"
        banner() { :; }
        confirm() { return 0; }
        sudo() { :; }
        mkdir() { :; }
        log() { printf "log: %s\n" "$*"; }
        ui_detail() { printf "detail: %s\n" "$*"; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        . "$1"
        do_plan_phase
    ' _ "$LIB" "$_A1_HOME" "$WORK/a1bin" </dev/null 2>&1)" || _a1_rc=$?
_A1_SCRUB="$WORK/a1home/agentx?y"
if printf '%s' "$_a1_out" | grep -qF "backup skipped: no global gitconfig for 'a1-agent' (checked" &&
    printf '%s' "$_a1_out" | grep -qF "$_A1_SCRUB/.gitconfig and $_A1_SCRUB/.config/git/config — neither exists" &&
    printf '%s' "$_a1_out" | grep -qF "no developer gitconfig yet ($_A1_SCRUB/.gitconfig or .config/git/config)" &&
    ! printf '%s' "$_a1_out" | grep -q "$(printf '\033')"; then
    pass "backup: control-byte probe home renders the scrubbed twin in both skip rows (#1068 a A1, #1259 c M2)"
else
    fail "backup: skip-row scrub leg failed (rc=$_a1_rc out=$_a1_out)"
fi

# Drive (B4): DECLINED — the enclosing phase is not sandbox-drivable to
# the three rows: do_deploy_phase hardcodes SYSTEM_BIN and short-circuits
# on an existing system binary ("binary reused on re-install"), so on any
# kit-installed host the official-installer arm is unreachable and a
# drive cannot reach the rows deterministically. The arm + row pins above
# carry the twins (a whole-hunk revert reds them; the class's behavioral
# proof lives on the drivable uninstall and reuse-guard sites). The
# same-class beyond-bundle gap recorded here at filing time — the
# pickup-loop copy rows rendering the raw `$loc` candidate ("binary copy
# FAILED: $loc -> $SYSTEM_BIN", the matching error echo and the "binary
# copied" log row) — became issue #1073 and is fixed with its own twin
# block (arm + row pins + ESC drives) in this suite; the pr-01072 B4
# reachability constraint does not apply to those rows (the SYSTEM_BIN
# reuse arm pre-sets opencode_found but does not exit — the loop runs
# unconditionally after it) (pr-01079 a C1).

# --- 5b. install_dev_home_resolve (issue #1047): the getent-required resolver ------
# The resolver REPLACED the #958/#1046 warn row (the maintainer R
# posture on #1047): getent is a required dependency — the resolver
# assigns DEV_HOME from the getent lookup and REFUSES loud (exit 1) on
# an unusable getent or an unresolvable user; the old /home/<name>
# fallback is gone. Arms run under a CONTROLLED PATH (tests/AGENTS.md
# "Test sandbox"): the real `command -v getent` probe keeps executing —
# the absent arm's bin dir is empty (the leg runs on builtins alone),
# the fake arm's bin carries a hermetic FAKE getent, the broken arm's
# bin carries a 644 getent shim (BASH-explicit — only bash's command -v
# reports a non-executable PATH file, and the install runs under bash).
# log() is stubbed: the drive sources install-core.sh alone (log lives
# in sh/log.sh, sourced by install.sh). ui_error stubs print plain rows
# (echo — builtin in dash and bash alike, so the absent arm runs on
# builtins alone over its empty PATH).
_gw_w="$(work_new)"
mkdir -p "$_gw_w/no-getent" "$_gw_w/fake-getent" "$_gw_w/broken-getent" "$_gw_w/host-getent"
# absent -> rc 1 (refuse) + the named cause + the remediation + the record
_rc=0
_out=$(sh -c '
    . "$1"
    PATH="$2"
    ui_error() { echo "ui_error: $*"; }
    log() { echo "log: $*"; }
    install_dev_home_resolve "octest"
    exit 0
' _ "$LIB" "$_gw_w/no-getent" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'getent is required' &&
    printf '%s' "$_out" | grep -q 'libc-bin' &&
    printf '%s' "$_out" | grep -q 'refused'; then
    pass "getent absent: the resolver refuses rc 1 with cause, remediation, record (#1047)"
else
    fail "getent absent refuse drifted (rc=$_rc out=$_out) (#1047)"
fi
# healthy getent + resolvable user -> DEV_HOME assigned from the lookup,
# no rows, rc 0. Hermetic FAKE getent (quoted heredoc: the stub body
# stays literal; the stub execs nothing, so the absolute-path-baking
# stub rule does not apply).
cat >"$_gw_w/fake-getent/getent" <<'EOF'
#!/bin/sh
case "$1" in
    passwd) printf 'octest:x:1000:1000::/home/fake-octest-1047:/bin/sh\n' ;;
esac
EOF
chmod 755 "$_gw_w/fake-getent/getent"
# The controlled PATH enumerates EVERYTHING the resolver reaches
# (tests/AGENTS.md sandbox): the fake getent AND the real cut (the pipe).
# Host-cut guard: the SKIP row on a cut-less host, never a vacuous pass.
_gw_cut="$(command -v cut 2>/dev/null || true)"
if [ -n "$_gw_cut" ]; then
    ln -s "$_gw_cut" "$_gw_w/fake-getent/cut"
    _rc=0
    _out=$(sh -c '
        . "$1"
        PATH="$2"
        ui_error() { echo "ui_error: $*"; }
        log() { echo "log: $*"; }
        install_dev_home_resolve "octest"
        printf "DEV_HOME=%s\n" "$DEV_HOME"
        exit 0
    ' _ "$LIB" "$_gw_w/fake-getent" 2>&1) || _rc=$?
    if [ "$_rc" -eq 0 ] &&
        printf '%s' "$_out" | grep -q 'DEV_HOME=/home/fake-octest-1047' &&
        ! printf '%s' "$_out" | grep -q 'ui_error'; then
        pass "getent healthy + resolvable user: DEV_HOME assigned from the lookup, silent (#1047)"
    else
        fail "resolver success arm drifted (rc=$_rc out=$_out) (#1047)"
    fi
else
    echo "  SKIP  resolver success arm: no host cut (POSIX coreutils)"
fi
# healthy getent + NO passwd entry — the S4 twin (#1047): the empty
# capture with a WORKING getent refuses with its own named cause (the
# health probe alone cannot see this arm). Host-getent guard (#1046 a
# S2+Q1 heritage): the suite lands a counted SKIP row on a getent-less
# host instead of an uncounted vacuous pass; the real getent is
# symlinked into the arm's scratch bin so the run stays PATH-controlled
# (tests/AGENTS.md sandbox) and never reads the host passwd db ambiently.
_gw_getent="$(command -v getent 2>/dev/null || true)"
if [ -n "$_gw_getent" ]; then
    ln -s "$_gw_getent" "$_gw_w/host-getent/getent"
    _gw_cut="$(command -v cut 2>/dev/null || true)"
    { [ -n "$_gw_cut" ] && ln -s "$_gw_cut" "$_gw_w/host-getent/cut"; } || true
    _rc=0
    _out=$(sh -c '
        . "$1"
        PATH="$2"
        ui_error() { echo "ui_error: $*"; }
        log() { echo "log: $*"; }
        install_dev_home_resolve "octest-no-such-user-1047"
        exit 0
    ' _ "$LIB" "$_gw_w/host-getent" 2>&1) || _rc=$?
    if [ "$_rc" -eq 1 ] &&
        printf '%s' "$_out" | grep -q "cannot resolve the home of 'octest-no-such-user-1047'" &&
        printf '%s' "$_out" | grep -q 'empty home field'; then
        pass "healthy getent + no passwd entry: the S4-twin refusal fires with the named cause (#1047)"
    else
        fail "unresolvable-user arm drifted (rc=$_rc out=$_out) (#1047)"
    fi
else
    echo "  SKIP  unresolvable-user arm: no host getent (tolerated by check-host.sh, #955)"
fi
# broken getent — present but non-executable — refuses like the absent
# case (#1046 a S1 probe). BASH-explicit: bash's command -v reports a
# non-executable PATH file where dash's returns nothing, so only the
# bash leg can reach the executability check (the install runs under
# bash — the documented curl|bash invocation). The 644 shim lives in
# the arm's scratch bin; the host getent stays untouched.
if command -v bash >/dev/null 2>&1; then
    printf '#!/bin/sh\n' >"$_gw_w/broken-getent/getent"
    chmod 644 "$_gw_w/broken-getent/getent"
    _rc=0
    _out=$(bash -c '
        . "$1"
        PATH="$2"
        ui_error() { echo "ui_error: $*"; }
        log() { echo "log: $*"; }
        install_dev_home_resolve "octest"
        exit 0
    ' _ "$LIB" "$_gw_w/broken-getent" 2>&1) || _rc=$?
    if [ "$_rc" -eq 1 ] && printf '%s' "$_out" | grep -q 'getent is required'; then
        pass "getent broken (non-executable, bash probe): refuses like the absent case (#1047)"
    else
        fail "getent broken arm drifted (rc=$_rc out=$_out) (#1047)"
    fi
else
    echo "  SKIP  broken-getent arm needs bash (shell-family pin) (#1047)"
fi
# hostile-cwd arm (issue #1205, the #1117 b-M1 idiom): the run happens
# FROM a hostile scratch cwd whose bin/ carries a plain 755 getent with
# PATH="bin" (a RELATIVE component) — command -v answers bin/getent and
# the pre-fix */* arm classified the [ -x ] hit against this cwd, so
# the refusal was skipped and the planted binary answered the pipeline.
# The gate must refuse fail-closed AND the planted binary must never
# EXECUTE (marker-file proof): pre-fix both legs read wrong (the
# "cannot resolve" row rendered and the marker existed).
mkdir -p "$_gw_w/hostile-cwd/bin"
printf '#!/bin/sh\n: >"%s"\n' "$_gw_w/idhr-planted-marker" >"$_gw_w/hostile-cwd/bin/getent"
chmod 755 "$_gw_w/hostile-cwd/bin/getent"
_idhr_rc=0
_idhr_out=$(cd "$_gw_w/hostile-cwd" && sh -c '
    # PATH replaces INSIDE the body, never as the driver prefix: a
    # PATH="bin" assignment prefix would steer the lookup of sh itself
    # (the tests/AGENTS.md controlled-PATH rule, rc 127 at the driver
    # line).
    PATH="bin"
    . "$1"
    ui_error() { echo "ui_error: $*"; }
    log() { echo "log: $*"; }
    install_dev_home_resolve "octest"
    exit 0
' _ "$LIB" 2>&1) || _idhr_rc=$?
if [ "$_idhr_rc" -eq 1 ] &&
    printf '%s' "$_idhr_out" | grep -q 'getent is required' &&
    [ ! -e "$_gw_w/idhr-planted-marker" ]; then
    pass "hostile-cwd planted getent: fail-closed refusal, planted binary never executed (#1205)"
else
    fail "hostile-cwd planted getent arm drifted (rc=$_idhr_rc out=$_idhr_out marker=$([ -e "$_gw_w/idhr-planted-marker" ] && echo present || echo absent)) (#1205)"
fi
# bare-name arm (issue #1205, the triage's held decision): a getent
# SHELL FUNCTION makes command -v answer the bare name — a non-verdict
# under the gate (builtins/functions are never the required binary),
# so the resolver refuses before the function could answer. Pre-fix the
# *) leg passed the function through and DEV_HOME got its answer.
_idhr_rc=0
_idhr_out=$(sh -c '
    . "$1"
    ui_error() { echo "ui_error: $*"; }
    log() { echo "log: $*"; }
    getent() { printf "octest:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    install_dev_home_resolve "octest"
    exit 0
' _ "$LIB" 2>&1) || _idhr_rc=$?
if [ "$_idhr_rc" -eq 1 ] &&
    printf '%s' "$_idhr_out" | grep -q 'getent is required' &&
    ! printf '%s' "$_idhr_out" | grep -q 'planted-answer'; then
    pass "bare-name getent (shell function): the non-verdict refuses, the function never answers (#1205)"
else
    fail "bare-name getent arm drifted (rc=$_idhr_rc out=$_idhr_out) (#1205)"
fi
# the #1205 family gates, static tripwires (construct presence): the
# behavioral arms above pin the resolver's verdict; these pin the two
# DDEV gate shapes so a reverted gate reds here too.
check_live "ddev root-probe gate: only an absolute DDEV_BIN feeds the probe (#1205)" \
    "$LIB" -qF '/*) [ -x "$DDEV_BIN" ] || DDEV_BIN="" ;;'
check_live "ddev DEV-twin gate: only an absolute DDEV_BIN_DEV feeds the probe (#1205)" \
    "$LIB" -qF '/*) [ -x "$DDEV_BIN_DEV" ] || DDEV_BIN_DEV="" ;;'
# the plan phase wires the resolver (presence-of-CALL, anchored — the
# bare name would also match the definition; the description claims
# presence of the call, #493 a C4)
check_live "plan phase wires the dev-home resolver (call site anchored, #1047)" \
    "$LIB" -Eq '^[[:space:]]+install_dev_home_resolve "\$DEFAULT_USER"$'
# the resolution fires BEFORE the distro gate — fail fast before the
# first prompt (the root-gate doctrine, the R-posture design claim)
_idhr_ln=$(live_src "$LIB" | grep -Fn 'install_dev_home_resolve "$DEFAULT_USER"' | head -1 | cut -d: -f1)
_dg_ln=$(live_src "$LIB" | grep -Fn '_distro_gate "${_dg_id:-unknown}"' | head -1 | cut -d: -f1)
if [ -n "$_idhr_ln" ] && [ -n "$_dg_ln" ] && [ "$_idhr_ln" -lt "$_dg_ln" ]; then
    pass "dev-home resolution precedes the distro gate (fail-fast order pin, #1047)"
else
    fail "dev-home resolution order (resolve=$_idhr_ln gate=$_dg_ln) (#1047)"
fi

# --- 5c. do_plan_phase refusal rows render the sanitized copy (#1071 M2) ------
# The --projects validation loop and the standard-question ask both refuse
# through the real project_path_sane; their ui_error rows — and the #372 A3
# whitespace hint, which re-renders the SAME refused argv — used to carry
# the raw value one line after path-sane's own sanitized refusal copy (the
# exact pr-01066 a A4 shape). Drives mirror the A1 shape: the stub set
# carries the phase past the root/distro gates, while project_path_sane
# stays REAL (sourced — hermetic, pure definitions — so the refusal is the
# production contract); the ESC-bearing value rides the env / ui_ask seam.
# Outcome-bearing PATH probes are controlled (pr-01080 a B1; the
# controlled-PATH floor, tests/AGENTS.md "Test sandbox"): the
# phase's curl/setfacl presence gates and the ddev <1.25 hard gate would
# exit 1 before the pinned rows on sanctioned host shapes (curl-less suite
# hosts, old ddev) — the scratch bin below sits FIRST on the drive PATH and
# carries a ddev version shim (a host-symlinked ddev would re-import the
# very version variance the gate acts on) plus curl/setfacl (host symlink
# when present, exit-0 stub otherwise — the gates probe presence only).
# The block's other externals stay host-inherited: they reach noise rows
# only (B4-marked host-state reads, no rc effect).
_k1071_esc="$WORK/nosuch-root/x$(printf '\033')y"
_k1071_show="$(printf '%s' "$_k1071_esc" | tr -c 'A-Za-z0-9_./-' '?')"
_k1071_psane="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh"
mkdir -p "$WORK/a2home" "$WORK/a3home" "$WORK/k1071bin"
for _kt in curl setfacl; do
    if command -v "$_kt" >/dev/null 2>&1; then
        ln -s "$(command -v "$_kt")" "$WORK/k1071bin/$_kt"
    else
        printf '#!/bin/sh\nexit 0\n' >"$WORK/k1071bin/$_kt"
        chmod 755 "$WORK/k1071bin/$_kt"
    fi
done
printf '#!/bin/sh\ncase "$1" in version) echo "ddev version v1.25.9" ;; esac\n' >"$WORK/k1071bin/ddev"
chmod 755 "$WORK/k1071bin/ddev"
# The getent stub is a PATH FILE, not a shell function: the resolver's
# health gate (#1205) refuses a bare-name command -v result (never a
# verdict), so the drives' old getent() function stubs stopped passing
# it — a PATH file resolves ABSOLUTE and the gate keeps executing for
# real. Per-user answers mirror the passwd-db shape the phase queries.
printf '#!/bin/sh\ncase "$2" in\n    a2-dev|a2-agent) printf "%%s" "%s" ;;\n    a3-dev|a3-agent) printf "%%s" "%s" ;;\nesac\n' \
    "$WORK/a2home" "$WORK/a3home" >"$WORK/k1071bin/getent"
chmod 755 "$WORK/k1071bin/getent"
# Drive M2-a: --projects operator argv. PROJECTS_ARG_SPACED=true also
# fires the whitespace hint — BOTH rows must render the twin (the exit 1
# arm makes rc 1 part of the contract).
_a2_rc=0
_a2_out="$(SKIP_PROMPTS=true DEFAULT_USER=a2-dev OPENCODE_USER=a2-agent SUDO_USER=a2-dev \
    CONTAINER_BACKEND_OPT=docker-rootless PROJECTS_ARG_SPACED=true \
    PREDEFINED_PROJECTS="$_k1071_esc" \
    sh -c '
        PATH="$4:$PATH"
        banner() { :; }
        confirm() { return 0; }
        sudo() { :; }
        mkdir() { :; }
        _tmp_track() { :; }
        log() { printf "log: %s\n" "$*"; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        ui_info() { printf "ui_info: %s\n" "$*"; }
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        ui_kv() { :; }
        ui_have() { :; }
        ui_add() { :; }
        ui_atten() { :; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        . "$1"
        . "$3"
        do_plan_phase
    ' _ "$LIB" "$WORK/a2home" "$_k1071_psane" "$WORK/k1071bin" </dev/null 2>&1)" || _a2_rc=$?
if [ "$_a2_rc" -eq 1 ] &&
    printf '%s' "$_a2_out" | grep -qF "ui_error: '$_k1071_show' is not a valid project root" &&
    printf '%s' "$_a2_out" | grep -qF "ui_info: a --projects value contained whitespace: if '$_k1071_show' is part of one path," &&
    ! printf '%s' "$_a2_out" | grep -q "$(printf '\033')"; then
    pass "do_plan_phase: --projects refusal + whitespace hint render the sanitized copy (issue #1071 M2)"
else
    fail "do_plan_phase --projects refusal arm broken (rc=$_a2_rc out=$(printf '%s' "$_a2_out" | tr -d '\000-\037\177')) (issue #1071 M2)"
fi
# Drive M2-b: the standard-question ask (dialog self-input leg). SKIP_PROMPTS
# unset -> INTERACTIVE=true, MODE standard; ui_ask hands the ESC answer once,
# then empty (the ask loop breaks); the downstream selection reads 's'
# (skip) and the menus take their first options — the phase runs to
# completion (from SKIP_PROMPTS=true at the plan confirm on, the flow is
# the reviewed A1 shape) with the refusal rows captured.
_a3_rc=0
_a3_out="$(DEFAULT_USER=a3-dev OPENCODE_USER=a3-agent SUDO_USER=a3-dev \
    CONTAINER_BACKEND_OPT=docker-rootless \
    sh -c '
        PATH="$6:$PATH"
        banner() { :; }
        confirm() { return 0; }
        ui_confirm() { return 0; }
        ui_menu() { echo "1"; }
        sudo() { :; }
        mkdir() { :; }
        _tmp_track() { :; }
        log() { printf "log: %s\n" "$*"; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        ui_info() { printf "ui_info: %s\n" "$*"; }
        ui_detail() { :; }
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        ui_kv() { :; }
        ui_have() { :; }
        ui_add() { :; }
        ui_atten() { :; }
        ui_plan() { :; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        # The ask is consumed through command substitution ($(ui_ask ...)),
        # so this stub runs in a SUBSHELL — stub state cannot live in a
        # variable: a counter never reaches the parent and the same first
        # answer spins the ask loop forever (probed 2026-12-14). The
        # first/empty answer split rides a sentinel FILE instead.
        ui_ask() {
            if [ -f "$_ua_flip" ]; then printf ""; return; fi
            : >"$_ua_flip"
            printf "%s" "$_k_ans"
        }
        _ui_read() { eval "$1=s"; }
        _k_ans="$(printf "%s" "$4")"
        _ua_flip="$5"
        . "$1"
        . "$3"
        do_plan_phase
    ' _ "$LIB" "$WORK/a3home" "$_k1071_psane" "$_k1071_esc" "$WORK/a3ua.asked" "$WORK/k1071bin" </dev/null 2>&1)" || _a3_rc=$?
# rc 1 is the deterministic stub artifact, not the pin's subject: with
# sudo stubbed always-0, the phase reaches Step 2 with empty PROJECTS_ROOTS
# (skip-arm selection) and the planted-directory probe at the projects.conf
# TOUCH arm ("sudo test -d" — #1037, the touch twin of the #1035 W2 write
# arm, install-core.sh:1028) reads as "true" and exits AFTER the captured
# refusal rows, on any host where the PATH-controlled tool gates (the
# scratch bin above) pass, writing nothing. The pin is the refusal row +
# the raw byte's absence; the sentinel-file ui_ask flip guarantees the
# drive cannot hang.
if [ "$_a3_rc" -eq 1 ] &&
    printf '%s' "$_a3_out" | grep -qF "ui_error: '$_k1071_show' is not a valid project root" &&
    ! printf '%s' "$_a3_out" | grep -q "$(printf '\033')"; then
    pass "do_plan_phase: standard-question refusal renders the sanitized copy (issue #1071 M2)"
else
    fail "do_plan_phase standard-question refusal arm broken (rc=$_a3_rc out=$(printf '%s' "$_a3_out" | tr -d '\000-\037\177')) (issue #1071 M2)"
fi

# --- #1075 Tier A: the --container-backend refusal renders the twin ----------------
# pr-01080 a C4: the operator-argv refusal row interpolated the raw flag
# value. M2-a's harness (the stub set carries the phase past the root/
# distro gates; the controlled-PATH floor covers curl/setfacl/ddev), bad
# value with an ESC byte: the phase exits 1 AT the refusal row (nothing
# after it runs), rc 1 is part of the contract.
_cb_rc=0
_cb_out="$(SKIP_PROMPTS=true DEFAULT_USER=a2-dev OPENCODE_USER=a2-agent SUDO_USER=a2-dev \
    CONTAINER_BACKEND_OPT="doc$(printf '\033')ker" \
    sh -c '
        PATH="$4:$PATH"
        banner() { :; }
        confirm() { return 0; }
        sudo() { :; }
        mkdir() { :; }
        _tmp_track() { :; }
        log() { :; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        ui_info() { printf "ui_info: %s\n" "$*"; }
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        ui_kv() { :; }
        ui_have() { :; }
        ui_add() { :; }
        ui_atten() { :; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        . "$1"
        . "$3"
        do_plan_phase
    ' _ "$LIB" "$WORK/a2home" "$_k1071_psane" "$WORK/k1071bin" </dev/null 2>&1)" || _cb_rc=$?
if [ "$_cb_rc" -eq 1 ] &&
    printf '%s' "$_cb_out" | grep -qF "ui_error: Invalid --container-backend: 'doc?ker'" &&
    ! printf '%s' "$_cb_out" | grep -q "$(printf '\033')"; then
    pass "do_plan_phase: --container-backend refusal renders the scrubbed argv (#1075 Tier A, pr-01080 a C4)"
else
    fail "do_plan_phase --container-backend scrub leg broken (rc=$_cb_rc out=$(printf '%s' "$_cb_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi

# --- 5d. named-cause rows on the backup-dir mkdir arms (#1141) ----------------
# The backup block's two `|| exit 1` arms refused with rc 1 and no row
# before (the #1141 backup-dir family, install-side twins). Each drive
# kills exactly ONE mkdir via a selective stub: the root arm on the kit
# backup-root word, the leaf arm on the install- leaf (bare-word matchers —
# no path literals; the leaf check sits FIRST because the leaf path also
# carries the root word). Assert per drive: rc 1, the arm's named
# ui_error row, the OTHER arm's row absent, and no success row (the phase
# aborts before the "Backup directory:" echo).
# getent rides a PATH FILE (quoted-heredoc literal body — the passwd
# line stays verbatim): the resolver's health gate (#1205) refuses a
# bare-name command -v result, so the drives' old getent() function
# stubs stopped passing it.
mkdir -p "$WORK/pbin"
cat >"$WORK/pbin/getent" <<'EOF'
#!/bin/sh
printf 'a2-dev:x:1000:1000::/home/a2-dev:/bin/sh\n'
EOF
chmod 755 "$WORK/pbin/getent"
_p1_rc=0
_p1_out="$(SKIP_PROMPTS=true DEFAULT_USER=a2-dev OPENCODE_USER=a2-agent \
    sh -c '
        PATH="$2:$PATH"
        banner() { :; }
        confirm() { return 0; }
        sudo() { :; }
        mkdir() { case "$*" in *opencode-permissions-kit*) return 1 ;; *) return 0 ;; esac; }
        log() { :; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        . "$1"
        do_plan_phase
    ' _ "$LIB" "$WORK/pbin" </dev/null 2>&1)" || _p1_rc=$?
if [ "$_p1_rc" -eq 1 ] &&
    printf '%s' "$_p1_out" | grep -qF "ui_error: cannot create the backup root" &&
    ! printf '%s' "$_p1_out" | grep -qF "cannot create the backup directory" &&
    ! printf '%s' "$_p1_out" | grep -qF "Backup directory:"; then
    pass "backup block: ROOT mkdir failure names its cause, rc 1, no leaf/success rows (#1141)"
else
    fail "backup block root arm broken (rc=$_p1_rc out=$(printf '%s' "$_p1_out" | tr -d '\000-\037\177')) (#1141)"
fi
_p2_rc=0
_p2_out="$(SKIP_PROMPTS=true DEFAULT_USER=a2-dev OPENCODE_USER=a2-agent \
    sh -c '
        PATH="$2:$PATH"
        banner() { :; }
        confirm() { return 0; }
        sudo() { :; }
        mkdir() { case "$*" in *install-*) return 1 ;; *opencode-permissions-kit*) return 0 ;; *) return 0 ;; esac; }
        log() { :; }
        path_sane_tilde_home() { :; }
        ui_section() { :; }
        ui_error() { printf "ui_error: %s\n" "$*" >&2; }
        _py3_health_probe() { :; }
        _distro_gate() { :; }
        _root_user_gate() { :; }
        . "$1"
        do_plan_phase
    ' _ "$LIB" "$WORK/pbin" </dev/null 2>&1)" || _p2_rc=$?
if [ "$_p2_rc" -eq 1 ] &&
    printf '%s' "$_p2_out" |
    grep -qF "ui_error: cannot create the backup directory /var/backups/opencode-permissions-kit/install-" &&
    ! printf '%s' "$_p2_out" | grep -qF "cannot create the backup root" &&
    ! printf '%s' "$_p2_out" | grep -qF "Backup directory:"; then
    pass "backup block: LEAF mkdir failure names its cause with the display twin, rc 1 (#1141)"
else
    fail "backup block leaf arm broken (rc=$_p2_rc out=$(printf '%s' "$_p2_out" | tr -d '\000-\037\177')) (#1141)"
fi

# --- 6. install_project_roots_select: EOF bails + resolution ----------------------
# ui_* stubs (the lib never runs without install.sh's ui.sh in
# production; the stubs observe the bail the way a terminal does).
# W14 (outer, 0.0.44a V6): EOF without a terminal — five consecutive
# empty reads abort loudly instead of spinning forever. The hang breaker
# (exit 124 after 9 reads) keeps a reverted guard FAILING with a name
# instead of hanging the suite (0.0.44c C5).
_rc=0
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() { _n=$((_n + 1)); [ "$_n" -gt 9 ] && exit 124; eval "$1="; }
    _n=0
    install_project_roots_select
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'no usable input after 5 empty reads'; then
    pass "outer selection aborts on 5 empty reads instead of spinning (V6)"
else
    fail "outer selection EOF bail (rc=$_rc out=$_out)"
fi
# W6 (inner, 0.0.44b W6): the custom sub-loop bails the same way — the
# first read picks [c]ustom, every following read is empty; the custom
# prompt must have appeared (the discriminator: the OUTER loop got its
# non-empty answer, so the bail is the inner one's).
_rc=0
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() {
        _n=$((_n + 1))
        [ "$_n" -gt 19 ] && exit 124
        if [ "$_n" -eq 1 ]; then eval "$1=c"; else eval "$1="; fi
    }
    _n=0
    install_project_roots_select
' _ "$LIB" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'Enter paths (space-separated):' &&
    printf '%s' "$_out" | grep -q 'no usable input after 5 empty reads'; then
    pass "custom-path loop aborts on 5 empty reads instead of spinning (W6)"
else
    fail "custom-path EOF bail (rc=$_rc out=$_out)"
fi
# skip resolves: PROJECTS_ROOTS empty-but-set, rc 0. The menu echos ride
# stdout — the ROOTS marker is the LAST line (a bare pipe in an
# assertion, not a gate chain; suites use this shape throughout).
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() { eval "$1=s"; }
    install_project_roots_select && printf "ROOTS=[%s]" "${PROJECTS_ROOTS-UNSET}"
' _ "$LIB" 2>&1 | tail -n 1)
if [ "$_out" = "ROOTS=[]" ]; then
    pass "selection 's' skips: empty PROJECTS_ROOTS, rc 0"
else
    fail "selection 's' skips (out=$_out)"
fi
# custom paths ride project_path_sane/_PP_NORM: valid input joins the
# root list via the normalized value (stub = the real contract; the
# first read picks [c]ustom, the second answers the path list). The
# final `  > ` prompt prints no newline — the marker rides its line.
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() {
        _n=$((_n + 1))
        # parse-only fixture input on the fictional project-area prefix
        # (#807 w2): project_path_sane is stubbed here, the words ride
        # the selection flow lexically.
        if [ "$_n" -eq 1 ]; then eval "$1=c"; else eval "$1=\"/srv/some-project-area-max-mustermann/a /srv/some-project-area-max-mustermann/b\""; fi
    }
    _n=0
    project_path_sane() { _PP_NORM="$1"; return 0; }
    install_project_roots_select && printf "ROOTS=[%s]" "${PROJECTS_ROOTS-UNSET}"
' _ "$LIB" 2>&1 | tail -n 1) || _rc=$?
case "$_out" in
    *"ROOTS=[ /srv/some-project-area-max-mustermann/a /srv/some-project-area-max-mustermann/b]")
        pass "custom paths join PROJECTS_ROOTS via _PP_NORM (invalid-free path)"
        ;;
    *)
        fail "custom paths resolution (out=$_out)"
        ;;
esac

# --- 6b. ESC dialog input renders the sanitized refusal (issue #1071 M2) ------
# install_project_roots_select's custom branch refuses the raw dialog input
# through the real project_path_sane and its ui_error row used to re-render
# the RAW refused fragment one line later. The drive feeds the ESC-bearing
# answer through the _ui_read seam (eval-indirection form — the raw byte is
# never re-parsed by the stub) and asserts the real path-sane refusal line
# AND the caller row both carry the sanitized copy, with the raw byte
# absent from the whole transcript (the #1067 kit-cli drive discipline,
# moved to the function's own suite).
_k1071b_esc="$WORK/nosuch-root/x$(printf '\033')y"
_k1071b_show="$(printf '%s' "$_k1071b_esc" | tr -c 'A-Za-z0-9_./-' '?')"
_rc=0
_out=$(sh -c '
    . "$1"
    . "$2"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    # Read plan (the custom sub-loop re-asks on a refusal — while
    # [ -z "$_custom" ]): 1st read picks [c]ustom, 2nd hands the ESC path
    # (the refusal row renders, the sub-loop re-asks), 3rd answers a
    # form-valid fictional root so the loop resolves rc 0. _ui_read is
    # called DIRECTLY (no command substitution), so the counter variable
    # reaches the parent — unlike a $(ui_ask ...) stub, whose state dies
    # in the subshell (probed 2026-12-14, the M2-b sentinel-file form).
    _ui_read() {
        _n=$((_n + 1))
        [ "$_n" -gt 19 ] && exit 124
        if [ "$_n" -eq 1 ]; then eval "$1=c"
        elif [ "$_n" -eq 2 ]; then eval "$1=\$_k_ans"
        else eval "$1=/home/some-user-max-mustermann/proj-a"
        fi
    }
    _n=0
    _k_ans="$(printf "%s" "$3")"
    install_project_roots_select
' _ "$LIB" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" "$_k1071b_esc" 2>&1) || _rc=$?
if [ "$_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "refused: '$_k1071b_show' carries control characters" &&
    printf '%s' "$_out" | grep -qF "ui_error: '$_k1071b_show' is not a valid project root" &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033')"; then
    pass "selection dialog: ESC input refusal renders the sanitized copy at both lines (issue #1071 M2)"
else
    fail "selection dialog ESC refusal arm broken (rc=$_rc out=$(printf '%s' "$_out" | tr -d '\000-\037\177')) (issue #1071 M2)"
fi

# --- #1075 Tier A: the selection dialog's remaining raw rows ----------------------
# The #1071 M2 wave twin-rendered the path-sane refusal row (_iprs_show);
# the glob-gate row and the invalid-selection row still interpolated their
# raw dialog input (pr-01080 a A1/A2). Same 6b drive shape: the ESC-bearing
# answer rides the _ui_read seam (eval-indirection), the row must render
# the scrubbed copy and the transcript must carry no raw ESC.
# Arm + row pins first (construct-level red on revert), then the drives.
check_live "install arms the glob-gate row with a display twin (#1075 Tier A, pr-01080 a A1)" \
    "$LIB" -Fq '_iprs_custom_show="$(printf'
check_live "glob-gate row renders the display twin (#1075 Tier A)" \
    "$LIB" -Fq 'glob characters (* ? [): $_iprs_custom_show'
check_live "install arms the invalid-selection row with a display twin (#1075 Tier A, pr-01080 a A2)" \
    "$LIB" -Fq '_iprs_sel_show="$(printf'
check_live "invalid-selection row renders the display twin (#1075 Tier A)" \
    "$LIB" -Fq "invalid selection '\$_iprs_sel_show' — pick numbers"
check_live "install arms the --container-backend refusal with a display twin (#1075 Tier A, pr-01080 a C4)" \
    "$LIB" -Fq '_cb_opt_show="$(printf'
check_live "--container-backend refusal renders the display twin (#1075 Tier A)" \
    "$LIB" -Fq "Invalid --container-backend: '\$_cb_opt_show'"
# Glob-gate row: the payload pairs the ESC byte with the glob characters
# the gate refuses — the twin '?'s both classes.
_k1075g_esc="/srv/some-project-area-max-mustermann/x$(printf '\033')y[ab]"
_k1075g_show="$(printf '%s' "$_k1075g_esc" | tr -c 'A-Za-z0-9_./-' '?')"
_rc=0
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() {
        _n=$((_n + 1))
        [ "$_n" -gt 19 ] && exit 124
        if [ "$_n" -eq 1 ]; then eval "$1=c"
        elif [ "$_n" -eq 2 ]; then eval "$1=\$_k_ans"
        else eval "$1=/home/some-user-max-mustermann/proj-a"
        fi
    }
    _n=0
    _k_ans="$(printf "%s" "$2")"
    project_path_sane() { _PP_NORM="$1"; return 0; }
    install_project_roots_select
' _ "$LIB" "$_k1075g_esc" 2>&1) || _rc=$?
if [ "$_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "ui_error: paths must not contain glob characters (* ? [): $_k1075g_show" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "selection dialog: glob-gate row renders the scrubbed copy (#1075 Tier A, pr-01080 a A1)"
else
    fail "selection dialog glob-gate scrub leg failed (rc=$_rc out=$(printf '%s' "$_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi
# Invalid-selection row: the junk answer (ESC byte, no number/c/s) hits
# the catch-all arm; read 2 answers 's' so the loop resolves rc 0.
_k1075s_ans="zz$(printf '\033')zz"
_k1075s_show="$(printf '%s' "$_k1075s_ans" | tr -c 'A-Za-z0-9_./-' '?')"
_rc=0
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() {
        _n=$((_n + 1))
        [ "$_n" -gt 19 ] && exit 124
        if [ "$_n" -eq 1 ]; then eval "$1=\$_k_ans"
        else eval "$1=s"
        fi
    }
    _n=0
    _k_ans="$(printf "%s" "$2")"
    install_project_roots_select
' _ "$LIB" "$_k1075s_ans" 2>&1) || _rc=$?
if [ "$_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "ui_error: invalid selection '$_k1075s_show' — pick numbers from the list," &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "selection dialog: invalid-selection row renders the scrubbed copy (#1075 Tier A, pr-01080 a A2)"
else
    fail "selection dialog invalid-selection scrub leg failed (rc=$_rc out=$(printf '%s' "$_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi

# --- 7. order pins that moved with the phases (retargeted from --------------------
#        test-install-args.sh, #346 wave 3)
# --yes takes the documented skip (0.0.44b W14): the SKIP_PROMPTS elif
# sits before the interactive selection call (comment-stripped
# operands, #385 — the pin predates the move and keeps its semantics).
_skip_ln=$(live_src "$LIB" | grep -n 'elif \[ "\$SKIP_PROMPTS" = true \]; then' | head -1 | cut -d: -f1)
_sel_ln=$(live_src "$LIB" | grep -n 'install_project_roots_select$' | tail -1 | cut -d: -f1)
if [ -n "$_skip_ln" ] && [ -n "$_sel_ln" ] && [ "$_skip_ln" -lt "$_sel_ln" ]; then
    pass "--yes skip branch precedes the interactive selection (W14)"
else
    fail "--yes skip branch precedes the interactive selection (skip=$_skip_ln select=$_sel_ln)"
fi
# normalize-agents-forms (0.0.44a V1) runs before the dispatch that
# fires the migration loop — live anchors, not the naming comment (#385
# b b1): the CALL arm vs the dispatch arm.
_norm_ln=$(live_src "$LIB" | grep -n 'install_agents_form_normalize$' | tail -1 | cut -d: -f1)
_disp_ln=$(live_src "$LIB" | grep -n 'm | move | c | copy)' | head -1 | cut -d: -f1)
if [ -n "$_norm_ln" ] && [ -n "$_disp_ln" ] && [ "$_norm_ln" -lt "$_disp_ln" ]; then
    pass "normalization precedes the migration dispatch (V1)"
else
    fail "normalization precedes the migration dispatch (V1) (norm=$_norm_ln disp=$_disp_ln)"
fi
# the distro gate runs before the first interactive menu (0.0.45a order
# pin; comment-stripped operands)
_dg_call_ln=$(live_src "$LIB" | grep -n '^    _distro_gate ' | head -1 | cut -d: -f1)
_dg_menu_ln=$(live_src "$LIB" | grep -n 'ui_menu "How do you want to install?"' | head -1 | cut -d: -f1)
if [ -n "$_dg_call_ln" ] && [ -n "$_dg_menu_ln" ] && [ "$_dg_call_ln" -lt "$_dg_menu_ln" ]; then
    pass "distro gate runs before the first interactive menu (order pin)"
else
    fail "distro gate runs before the first interactive menu (gate=$_dg_call_ln menu=$_dg_menu_ln)"
fi
# Wiring pins (0.0.45a C1 discipline): the verbatim call lines prove the
# phase wires the parsed values/globals into the entry's gate helpers —
# a rewired call neuters the gate while every matrix pin stays green.
# Comment-stripped streams (#407 a P4, the #385 discipline): a
# commented-out call line must not satisfy a presence pin.
if live_src "$LIB" | grep -qF '_distro_gate "${_dg_id:-unknown}" "$_dg_ver"'; then
    pass "do_plan_phase wires the parsed os-release values into the gate (verbatim call pin)"
else
    fail "do_plan_phase wires the parsed os-release values into the gate (verbatim call pin)"
fi
if live_src "$LIB" | grep -qF '_root_user_gate "$DEFAULT_USER"'; then
    pass "do_plan_phase wires DEFAULT_USER into _root_user_gate (verbatim call pin)"
else
    fail "do_plan_phase wires DEFAULT_USER into _root_user_gate (verbatim call pin)"
fi
# root gate after the charset gate, before the distro gate (issue #192:
# a root shell is unrepairable, so it refuses first)
_rug_call_ln=$(live_src "$LIB" | grep -n '^    _root_user_gate ' | head -1 | cut -d: -f1)
_rug_charset_ln=$(live_src "$LIB" | grep -n "Invalid user name" | head -1 | cut -d: -f1)
if [ -n "$_rug_call_ln" ] && [ -n "$_rug_charset_ln" ] && [ -n "$_dg_call_ln" ] &&
    [ "$_rug_charset_ln" -lt "$_rug_call_ln" ] && [ "$_rug_call_ln" -lt "$_dg_call_ln" ]; then
    pass "root gate runs after the charset gate, before the distro gate (order pin)"
else
    fail "root gate order (charset=$_rug_charset_ln gate=$_rug_call_ln distro=$_dg_call_ln)"
fi
# #896 (S4), behavioral: the completed idiom refuses the writer-charset
# edge shapes the bare pattern admitted — a leading-dash name (`-n`)
# passes `*[!A-Za-z0-9_.-]*` (dash IS in the charset) and only the
# `[.-]*` arm catches it; pre-fix it steered the root gate's id probe
# (GNU `id -u -n` answers with the caller's identity). The refusal is
# the site's own loud exit before the root gate; the root gate is
# stubbed to bound the post-gate flow (its order is the pin above).
_s4966_rc=0
_s4966_out="$(SUDO_USER="-n" sh -c '
    banner() { :; }
    _root_user_gate() { exit 42; }
    . "$1"
    do_plan_phase
' _ "$LIB" </dev/null 2>&1)" || _s4966_rc=$?
if [ "$_s4966_rc" -eq 1 ] &&
    printf '%s' "$_s4966_out" | grep -qF "Invalid user name '-n'"; then
    pass "install charset gate refuses a leading-dash name before the root gate (#896 S4)"
else
    fail "install charset gate dash arm (rc=$_s4966_rc out=$_s4966_out) (#896 S4)"
fi
# #896 (S4), source pin: the full pattern line is site-unique in this
# file (count 1) — the needle ties the behavioral arm to the shipped
# bytes and reds on a leg-only deletion (the Q4 lesson: a bare-pattern
# needle cannot discriminate in a multi-gate file).
check_live "install charset gate carries the full three-leg pattern (#896 S4)" \
    "$LIB" -qF "'' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])"
# #872, behavioral: the extraction sanitize arms the gate's own refusal
# row — the one render that sees the value BEFORE the gate refuses it.
# A control-byte SUDO_USER (ESC) must reach the refusal as the '?'
# mapping, never as raw bytes (the transcript-forgery class: raw ESC
# could forge rows after it); a newline-bearing SUDO_USER must keep the
# refusal's first line contiguous (a raw newline would split the counted
# error row). Charset-clean-but-edge names still show as written (the
# '-n' arm above stays byte-identical) and the verdict is unchanged:
# refuse loud, rc 1 — the '?' byte is as foreign to the charset as the
# bytes it replaces.
_ig872_rc=0
_ig872_out="$(SUDO_USER="$(printf 'dev\033[31mX')" sh -c '
    banner() { :; }
    _root_user_gate() { exit 42; }
    . "$1"
    do_plan_phase
' _ "$LIB" </dev/null 2>&1)" || _ig872_rc=$?
if [ "$_ig872_rc" -eq 1 ] &&
    printf '%s' "$_ig872_out" | grep -qF "Invalid user name 'dev??31mX'" &&
    ! printf '%s' "$_ig872_out" | grep -q "$(printf '\033')"; then
    pass "install charset gate renders a control-byte name sanitized (#872)"
else
    fail "install charset gate sanitize arm (rc=$_ig872_rc out=$_ig872_out) (#872)"
fi
_ig872nl_rc=0
_ig872nl_out="$(SUDO_USER="$(printf 'dev\nX')" sh -c '
    banner() { :; }
    _root_user_gate() { exit 42; }
    . "$1"
    do_plan_phase
' _ "$LIB" </dev/null 2>&1)" || _ig872nl_rc=$?
if [ "$_ig872nl_rc" -eq 1 ] &&
    printf '%s' "$_ig872nl_out" | grep -qF "Invalid user name 'dev?X' (allowed:"; then
    pass "install charset gate: a newline-bearing name keeps the refusal row contiguous (#872)"
else
    fail "install charset gate newline arm (rc=$_ig872nl_rc out=$_ig872nl_out) (#872)"
fi
# #872, source pins: the sanitize line is the file's only
# `"$DEFAULT_USER" | tr -c` site (the OPENCODE_MAJOR twin pipes a
# different variable), and the display-copy wiring is exact-counted —
# one assignment line targets `_oc_grp_disp` without a `$`, so the
# count is the render uses alone; a reverted render drops the count
# and reds. #932 S3 added the eighth use: the conf-stamp write gate's
# refusal message renders the sanitized group form.
check_live "install arms DEFAULT_USER with the extraction sanitize (#872)" \
    "$LIB" -Fq '"$DEFAULT_USER" | tr -c'
check_live "install arms the sharing group with a display copy (#872)" \
    "$LIB" -Fq '_oc_grp_disp="$(printf'
# The || true sits INSIDE the substitution (#1081): a zero-match drift
# must reach the -eq comparison and render the FAIL row above, never
# abort the suite under set -e before its own diagnosis (the #260 class;
# the behavioral probe below executes both legs).
_og872_n="$(live_src "$LIB" | grep -cF '$_oc_grp_disp' || true)"
if [ "$_og872_n" -eq 8 ]; then
    pass "all 8 sharing-group render sites use the display copy (#872, #932 S3)"
else
    fail "sharing-group display-copy wiring drifted: $_og872_n of 8 sites (#872, #932 S3)"
fi
# #1081 guard probe (the #260 class shape, test-project-paths.sh): the
# drifted-lib leg — every _oc_grp_disp line deleted from a scratch copy
# of the lib — must reach the comparison with count=0 (the FAIL row's
# input), never abort the assignment under set -e. The bare leg proves
# the abort shape the guard removes. Both legs run as sh -c children
# carrying their own set -e (a child honors errexit regardless of the
# caller's || context, #280 a Q1); needle and file reach the child as
# arguments, never interpolated.
_i1081w="$(work_new)"
sed '/_oc_grp_disp/d' "$LIB" >"$_i1081w/lib-no-grpdisp"
_i1081_bare=$(sh -c 'set -e; _n=$(grep -cF "$1" "$2"); echo "reached n=$_n"' \
    _ '$_oc_grp_disp' "$_i1081w/lib-no-grpdisp") || true
_i1081_guarded=$(sh -c 'set -e; _n=$(grep -cF "$1" "$2" || true); echo "reached n=$_n"' \
    _ '$_oc_grp_disp' "$_i1081w/lib-no-grpdisp") || true
if [ -z "$_i1081_bare" ] && [ "$_i1081_guarded" = "reached n=0" ]; then
    pass "zero-match drift leg: guarded count reaches the FAIL row, bare aborts (#1081)"
else
    fail "zero-match drift leg: bare='$_i1081_bare' guarded='$_i1081_guarded' (#1081)"
fi
# the pre-flight wires the python3 health gate (verbatim call pin,
# #244; the gate function itself stays in install.sh and is matrix-
# pinned in test-install-args.sh). Comment-stripped (#407 a P4).
if live_src "$LIB" | grep -qF '    _py3_health_probe'; then
    pass "pre-flight wires the health gate (verbatim call pin)"
else
    fail "pre-flight wires the health gate (verbatim call pin)"
fi

# --- 8. loud stubs (#250): a truncated lib must abort, never complete green ----------
# install.sh's kit_source dies loud on a missing FILE; the stubs cover a
# present-but-INCOMPLETE copy (partial fetch, mid-deploy). The old
# silent `{ :; }` no-ops let the install complete green with the
# baseline/handover/migration never applied (#250, the update-core #211
# a F2 twins). Executed pins: the exact stub blocks are sed-extracted
# from install.sh and driven in a child — rc 1 + the error line each.
_stb_rc=0
_stb_out="$(
    sed -n '/^command -v fs_baseline_root/,/^}/p' "$INSTALL" >"$WORK/stub-fsb.sh"
    sh -c '. "$1"; fs_baseline_root /nonexistent g u' _ "$WORK/stub-fsb.sh" 2>&1
)" || _stb_rc=$?
if [ "$_stb_rc" -eq 1 ] && printf '%s' "$_stb_out" | grep -qF 'error: fs_baseline_root unavailable'; then
    pass "fs_baseline_root stub: loud, rc 1 — no silent no-op baseline (#250)"
else
    fail "fs_baseline_root stub must abort loud (rc=$_stb_rc out=$_stb_out) (#250)"
fi
_stb_rc=0
_stb_out="$(
    sed -n '/^command -v ddev_handover_root/,/^}/p' "$INSTALL" >"$WORK/stub-ho.sh"
    sh -c '. "$1"; ddev_handover_root /nonexistent o g d' _ "$WORK/stub-ho.sh" 2>&1
)" || _stb_rc=$?
if [ "$_stb_rc" -eq 1 ] && printf '%s' "$_stb_out" | grep -qF 'error: ddev_handover_root unavailable'; then
    pass "ddev_handover_root stub: loud, rc 1 — no silent no-op handover (#250 sweep)"
else
    fail "ddev_handover_root stub must abort loud (rc=$_stb_rc out=$_stb_out) (#250 sweep)"
fi
sed -n '/^command -v ddev_migrate_registry/,/^}/p' "$INSTALL" >"$WORK/stub-mig.sh"
_stb_rc=0
_stb_out="$(sh -c '. "$1"; ddev_migrate_registry /x; ddev_migrate_projects /x /y; ddev_migrate_done u' _ "$WORK/stub-mig.sh" 2>&1)" || _stb_rc=$?
if [ "$_stb_rc" -eq 1 ] &&
    printf '%s' "$_stb_out" | grep -qF 'error: ddev_migrate_registry unavailable' &&
    printf '%s' "$_stb_out" | grep -qF 'error: ddev_migrate_projects unavailable'; then
    pass "ddev_migrate stubs: the actions abort loud; the done probe fails safe rc 1 (#250 sweep)"
else
    fail "ddev_migrate stub contract broken (rc=$_stb_rc out=$_stb_out) (#250 sweep)"
fi
# The DELIBERATE silent done-probe stub, pinned as such
# (comment-stripped presence, #407 a P4): its rc 1 = "not migrated"
# keeps the flow on the migration path where the loud action stubs
# catch a truncated lib anyway. (a D2: the stamp-write stub is gone
# with its caller — the stamp lives inside ddev_handover_root now.)
if live_src "$INSTALL" | grep -q 'ddev_handover_stamp_write'; then
    fail "install.sh: stamp-write stub gone with its caller (a D2)"
else
    pass "install.sh: no stamp-write stub or call left (a D2)"
fi
if live_src "$INSTALL" | grep -qF 'ddev_migrate_done() { return 1; }'; then
    pass "done-probe stub stays deliberately fail-safe (documented exception)"
else
    fail "done-probe stub must stay the documented fail-safe exception"
fi

# --- 9. pairing guard (#413): a version-skewed entry/lib pairing dies loud -----------
# kit_source dies loud on a missing FILE; the guard closes the
# missing-FUNCTION twin (a truncated/incompletely-deployed core would
# rc-127 the bare phase calls — a cryptic not-found abort, set -e
# mid-install AFTER earlier phases ran). extract_func pulls the guard
# from the entry; both directions in fresh children. The guard pins
# EVERY function the run needs, phases AND helpers (#452 — a
# helper-level skew aborts mid-install after partial work), plus two
# completeness riders: every phase the entry calls AND every function
# the lib defines. Both riders grep a comment-stripped copy of the
# guard source (#452, conventions.md "Source-counting pins" over
# extracted blocks) and match with BOUNDARY-ANCHORED EREs (plain -qF
# would find phase names as substrings of helper names in the list and
# a dropped name would false-pass).
_pg_src="$(extract_func "$INSTALL" install_pairing_guard)"
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
# rc-capture on the assignment (#499): a broken-non-empty extraction
# makes eval itself fatal in the child, and the bare assignment aborted
# the whole suite mid-run under set -e -- no tally, downstream pins
# unseen. The capture routes the child death into the assert's own row
# (the _pg_tr_rc idiom below).
_pg_full_rc=0
_pg_full=$(sh -c 'eval "$1"; . "$2"; install_pairing_guard; echo "rc=$?"' _ "$_pg_src" "$LIB" 2>&1) || _pg_full_rc=$?
_pg_tr_rc=0
_pg_tr_out="$(sh -c 'eval "$1"; install_pairing_guard' _ "$_pg_src" 2>&1)" || _pg_tr_rc=$?
if [ "$_pg_full_rc" -eq 0 ] && printf '%s' "$_pg_full" | grep -q 'rc=0'; then
    pass "pairing guard: real lib passes (every function defined) (#413)"
else
    fail "pairing guard must pass against the real lib (rc=$_pg_full_rc out=$_pg_full) (#413)"
fi
if [ "$_pg_tr_rc" -eq 1 ] &&
    printf '%s' "$_pg_tr_out" | grep -qF "function 'do_plan_phase' missing from install-core.sh" &&
    printf '%s' "$_pg_tr_out" | grep -qF "version-skewed entry/lib pairing"; then
    pass "pairing guard: truncated lib dies loud naming the first missing function (#413)"
else
    fail "pairing guard must refuse a skewed pairing (rc=$_pg_tr_rc out=$_pg_tr_out) (#413)"
fi
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the guard call must sit AFTER the install-core
# kit_source — moved above it, the guard would check an unloaded lib
# and refuse every healthy pairing. Missing anchor fails loud.
_pg_src_ln=$(live_src "$INSTALL" |
    grep -n 'kit_source "\$SCRIPT_DIR/opencode-permissions-kit-lib/sh/install-core.sh"' |
    head -1 | cut -d: -f1) || true
_pg_call_ln=$(live_src "$INSTALL" |
    grep -nF 'install_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_pg_src_ln" ] && [ -n "$_pg_call_ln" ] && [ "$_pg_call_ln" -gt "$_pg_src_ln" ]; then
    pass "install.sh wires the guard right after kit_source (#413, order: source $_pg_src_ln < guard $_pg_call_ln)"
else
    fail "install.sh guard-after-kit_source order violated""\
 (source: ${_pg_src_ln:-missing}, guard: ${_pg_call_ln:-missing})"
fi
_pg_missing=""
# A2 (#460): the digit class the #457 standard names -- latent today
# (no digit-bearing do_ entry call exists), a future do_2x_sync would
# silently escape the extraction without it.
_pg_entfns="$(grep -oE '^do_[a-z0-9_]+$' "$INSTALL" | sort -u)"
# emptiness probe (#457, the #455 a C2 contract -- the sibling-note
# sweep): an empty extraction would run the loop zero times and the
# rider would pass vacuously.
[ -n "$_pg_entfns" ] || _pg_missing="(entry call extraction empty)"
for _fn in $_pg_entfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_missing="$_pg_missing $_fn"
done
if [ -z "$_pg_missing" ]; then
    pass "pairing guard list covers every phase the entry calls (#413)"
else
    fail "phases called by install.sh but absent from the guard:$_pg_missing (#413)"
fi
# completeness rider (helper direction, #452): every function the LIB
# defines must sit in the guard's list too — a helper missing from the
# list is the helper-skew hole the guard-list fix closes. Same boundary
# anchor, same stripped source. The extraction carries an emptiness
# probe (#455 a C2): an empty list would run the loop zero times and
# pass vacuously, and the harness contract puts that probe on the
# caller.
_pg_hmissing=""
_pg_libfns="$(grep -oE '^[A-Za-z_][A-Za-z_0-9]*\(\) \{' "$LIB" | sed 's/() {//' | sort -u)"
[ -n "$_pg_libfns" ] || _pg_hmissing="(lib function extraction empty)"
for _fn in $_pg_libfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_hmissing="$_pg_hmissing $_fn"
done
if [ -z "$_pg_hmissing" ]; then
    pass "pairing guard list covers every function the lib defines (#452)"
else
    fail "functions defined by install-core.sh but absent from the guard:$_pg_hmissing (#452, #455 a C2)"
fi

# --- 9b. cross-lib stub rider (#456): core-called lib functions stay stubbed ------
# The #250 stub sweep covered the functions the ENTRY calls from the
# kit_source'd libs; #456 closes the twin it missed: functions the CORE
# calls from those same libs (agent_home_sane was the live example — 13
# gated call sites, no stub: a truncated staged-write.sh would have
# rc-127'd the ddev phase under set -e). STRONGEST form — every
# function defined by ANY sh/ file (the glob carries the phase cores
# too; ui.sh exempt: its surface is the used-set guard's, own rider in
# test-ui.sh) and CALLED by entry or core (word-boundary, not the
# definition paren) must be DEFINED somewhere in the sourced run —
# entry stub arm, fallback, or install-core's own definitions (it is
# kit_source'd before main, so a definition there covers at runtime) —
# so a present-but-truncated lib can never rc-127 a bare call, and a
# call into a lib nothing sources fails the same way. Comment-stripped
# both sides (conventions.md "Source-counting pins"); stub-only names
# (defined, never called) are out of scope — staleness, not a gap.
# The extraction keeps tokens line-separated: a tr -d '[:space:]()'
# here concatenates every definition into one token and the loop goes
# vacuous (found by the #456 sabotage cycle, L4). The lib list is what
# THIS RUN sources — live from the kit_source lines plus log.sh's
# direct sourcing — not the whole sh/ glob: sh/ also carries
# wrapper-side scripts (ddev-terminal.sh, as-opencode-core.sh) whose
# shell-hook definitions (ddev(), note()) are not install's callable
# surface, and globbing them false-reds on binary-name prose.
_xl_missing=""
_xl_combined="$(
    live_src "$INSTALL"
    live_src "$LIB"
)"
[ -n "$_xl_combined" ] || _xl_missing="(stripped entry+core extraction empty)"
_xl_libs="$(
    grep -oE 'kit_source "\$SCRIPT_DIR/opencode-permissions-kit-lib/sh/[a-z0-9-]+\.sh"' "$INSTALL" |
        sed -e 's/^kit_source "\$SCRIPT_DIR\///' -e 's/"$//'
    echo opencode-permissions-kit-lib/sh/log.sh
)"
for _xl_rel in $_xl_libs; do
    _xl_lib="$SCRIPT_DIR/../../files/$_xl_rel"
    case $_xl_lib in */ui.sh) continue ;; esac
    [ -f "$_xl_lib" ] || {
        _xl_missing="$_xl_missing (missing lib $_xl_rel)"
        continue
    }
    for _xl_fn in $(grep -oE '^[[:space:]]*[a-zA-Z_][a-zA-Z0-9_]*\(\)' "$_xl_lib" | tr -d '()'); do
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[^a-zA-Z0-9_])${_xl_fn}([^a-zA-Z0-9_(]|$)" ||
            continue
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[|;[:space:]])${_xl_fn}\(\)" ||
            _xl_missing="$_xl_missing $_xl_fn"
    done
done
if [ -z "$_xl_missing" ]; then
    pass "every lib function entry-or-core calls is defined in install.sh/install-core.sh (#456)"
else
    fail "lib functions called but defined nowhere in install.sh/install-core.sh:$_xl_missing (#456)"
fi
# Nesting-shape pin (#461 a Q4): the ddev_migrate_gap/_export stubs
# must be TOP-LEVEL arms — anchored at column 0. The wave's first cut
# nested them inside the registry arm, where they armed only when the
# registry was undefined (ddev-migrate.sh defines registry at :82, gap
# at :154, export at :351 — every truncation after :82 left them
# unarmed and the tolerant call arms turned the miss into a silent
# green skip). An indented, nested copy fails this anchor.
if live_src "$INSTALL" | grep -qE '^command -v ddev_migrate_gap >/dev/null 2>&1 \|\| ddev_migrate_gap\(\) \{' &&
    live_src "$INSTALL" | grep -qE '^command -v ddev_migrate_export >/dev/null 2>&1 \|\| ddev_migrate_export\(\) \{'; then
    pass "ddev_migrate gap/export stubs are top-level arms (arm independently of the registry) (#461 a Q4)"
else
    fail "ddev_migrate gap/export stubs must be top-level command -v arms (#461 a Q4)"
fi
# B1 pin (#461 b): the INTRA-LIB CALLEE rides its own top-level arm.
# gap (:157) and export (:389) call ddev_migrate_latest_dir (def :651)
# inside $(…); a tail cut in the :158–:650 window keeps both callers
# (the stub arms above only fire on entirely-missing functions) and
# kills the callee — the tolerant call arms swallowed the rc behind
# the shell's bare "not found" with no counted row. The callee stub
# makes that window name itself; anchored at column 0 like Q4's.
if live_src "$INSTALL" |
    grep -qE '^command -v ddev_migrate_latest_dir >/dev/null 2>&1 \|\| ddev_migrate_latest_dir\(\) \{' &&
    live_src "$INSTALL" | grep -A2 -F 'ddev_migrate_latest_dir() {' |
    grep -qF 'skipping the ddev migration check'; then
    pass "ddev_migrate_latest_dir stub is a top-level arm naming the skip (B1: the intra-lib callee window) (#461 b B1)"
else
    fail "ddev_migrate_latest_dir must be a top-level command -v arm with the named skip (#461 b B1)"
fi
# X1 pin: the link-gate stub fails CLOSED and loud — the rc-0 draft left
# the direct-sudo gated writes (~/.ddev, ~/.config, ~/.agents) running
# with the gate silently off on truncation. Shape pin (inline arm, not
# extractable): fail-closed rc + named message.
if live_src "$INSTALL" | grep -A2 -F 'agent_home_sane() {' |
    grep -qF 'link gate closed, gated writes skip loudly' &&
    live_src "$INSTALL" | grep -A2 -F 'agent_home_sane() {' |
    grep -qF 'return 1'; then
    pass "agent_home_sane stub fails closed and loud (X1: direct-sudo gates never run ungated) (#461 a X1)"
else
    fail "agent_home_sane stub must fail closed (rc 1 + named message) (#461 a X1)"
fi
# #960 twin pin: the dev-side walker's stub fails CLOSED the same way —
# the developer-addressed TUI theme arms and the tui-plugin dev entry
# gate through it, and an unavailable gate must skip, never run ungated.
if live_src "$INSTALL" | grep -A2 -F 'dev_home_sane() {' |
    grep -qF 'link gate closed, gated writes skip loudly' &&
    live_src "$INSTALL" | grep -A2 -F 'dev_home_sane() {' |
    grep -qF 'return 1'; then
    pass "dev_home_sane stub fails closed and loud (#960: dev-side gates never run ungated)"
else
    fail "dev_home_sane stub must fail closed (rc 1 + named message) (#960)"
fi
# #960 belt wiring: the install-side dev TUI block gates the chain and
# both destination leaves before its root writes, and the plugin sync
# receives the dev home for its own dev-entry gate.
if live_src "$LIB" | grep -qF 'dev_home_sane "$DEV_HOME" "$DEFAULT_THEME_DIR"' &&
    live_src "$LIB" | grep -qF 'elif [ -L "$DEFAULT_TUI_CONF" ]; then' &&
    live_src "$LIB" | grep -qF 'elif [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then' &&
    live_src "$LIB" | grep -qF '"$OPENCODE_GROUP" "$LIBDIR" "$OPENCODE_USER" "$DEV_HOME"; then'; then
    pass "install dev TUI block: chain gate + leaf skips + plugin-sync dev home (#960)"
else
    fail "install dev TUI block belt wiring incomplete (#960)"
fi
# #986 belt wiring: the rc-hook loop gates each rc path before its root
# writes — the leaf [ -L ] row and the dev-home walker (install.sh's stub
# fails closed; update keeps its documented fail-open legacy parity). The
# behavioral twin legs are pinned update-side (update_redeploy_shell_hooks
# is drivable; do_deploy_phase is not) — these pins hold the wiring, and
# the ORDER pin below holds the gate-before-backup position (the #1016 a
# T1/T2 findings: presence pins cannot see position or prove loudness).
if live_src "$LIB" | grep -qF '[ -L "$cf" ]; then' &&
    live_src "$LIB" | grep -qF 'dev_home_sane "$DEV_HOME" "$cf"' &&
    live_src "$LIB" | grep -qF 'rc hook writes skipped: $cf is a symlink (user-managed)' &&
    live_src "$LIB" | grep -qF 'rc hook writes skipped: symlink in the chain to $cf'; then
    pass "install rc-hook loop: leaf + chain gates wired, both loud rows present (#986, #1016 a T2)"
else
    fail "install rc-hook loop belt wiring incomplete (#986, #1016 a T2)"
fi
# --- #1180 disposition markers: the accepted FIFO-swap hangs are documented -------
# Five accepted residuals in install-core.sh carry their rationale at
# the site (the #428 disposition idiom): the rc-hook loop (install
# side), the jsonc re-install backup, the gitconfig backup reads
# (agent-user twin and default-user twin) and the b-arm binary backup —
# each names the window shape and the no-steering/no-escalation impact;
# the rc-loop disposition cites the path-sane whole-home refusal, the
# jsonc and gitconfig dispositions cite the agent's/developer's own
# home. The class extends BEYOND this file — the gitconfig-carrier
# reads in uninstall-core/doctor-core/git-heal-core carry no
# non-regular-refusal gate nor marker (doctor-core and git-heal-core
# gate on [ -r ], which passes a standing FIFO — the same mixed-combo
# leak; only uninstall-core is fully ungated) and are collected in the
# round c ledger (#1259 c M3, refined #1259 d G3), not counted here.
# The greps below are deliberately UN-RIDDEN
# (conventions.md "Source-counting pins"): they pin COMMENT literals —
# the full-line strip rider would delete the very bytes the pin
# requires and make it unmatchable. Here the comment IS the pinned
# construct, so the discrimination is inverted by design: deleting a
# disposition comment reddens.
if grep -qF '#1180 disposition: rc-hook loop (install side)' "$LIB" &&
    grep -qF '#1180 disposition: jsonc re-install backup' "$LIB" &&
    grep -qF '#1180 disposition: gitconfig backup read' "$LIB" &&
    grep -qF '#1180 disposition: default-user gitconfig backup read' "$LIB" &&
    grep -qF '#1180 disposition: b-arm binary backup' "$LIB"; then
    pass "install dispositions documented at all five sites (#1180, #1259 a F7 F8, #1259 b M2)"
else
    fail "install disposition comments missing or reworded (five sites) (#1180, #1259 a F7 F8, #1259 b M2)"
fi
# The default-user refusal arm's anchor: a presence pin (the marker's
# refusal claim is delivered by THESE bytes for the .gitconfig
# location — arm 2's first group refuses a standing FIFO there,
# including the mixed combo the OR shape leaked; deleting arm 2 must
# red. The XDG-location half rides the continuation lines below —
# unpinned, single-line granularity per the round b/c pins;
# #1259 b M2, reshaped #1259 c Q1, re-anchored #1259 d G1, scoped
# #1259 e Q1).
check_live "default-user gitconfig refusal arm present (#1259 b M2, re-anchored #1259 d G1)" "$LIB" \
    -qF '{ [ -e "$_du_gcfg_home/.gitconfig" ] && [ ! -f "$_du_gcfg_home/.gitconfig" ]; } ||'
check_live "default-user gitconfig non-regular skip row renders the home twin (#1259 c Q2)" "$LIB" \
    -qF 'a developer gitconfig location is not a regular file ($_du_gcfg_home_disp)'
check_live "default-user gitconfig not-yet row renders the home twin (#1259 c Q4)" "$LIB" \
    -qF 'no developer gitconfig yet ($_du_gcfg_home_disp/.gitconfig or .config/git/config)'
check_live "default-user gitconfig unresolved row (#1259 c Q4)" "$LIB" \
    -qF 'developer user unresolved — developer gitconfig backup skipped'
# #1016 a T1: the gate's ORDER is load-bearing (a gate below the backup cp
# reads through a planted link) and invisible to presence greps — pinned by
# line position in the comment-stripped stream (stripping preserves relative
# order). The pairing assumes BOTH literals unique in the lib (#1016 b W1:
# the assumption is enforced here, not just stated — a second gated loop
# would let head -1 cross-pair mismatched sites); the backup cp is the first
# side-effecting op after the gates, so gate<backup transitively keeps every
# write arm behind the gate (#1016 b W2 — a write hoisted above the gate
# with the backup left below it would need this pin widened).
_i986_gate_ln="$(live_src "$LIB" | grep -nF 'if [ -L "$cf" ]; then' | head -1 | cut -d: -f1)"
_i986_backup_ln="$(live_src "$LIB" | grep -nF 'sudo cp "$cf" "$BACKUP_DIR/rc-' | head -1 | cut -d: -f1)"
_i986_gate_n="$(live_src "$LIB" | grep -cF 'if [ -L "$cf" ]; then' || true)"
_i986_backup_n="$(live_src "$LIB" | grep -cF 'sudo cp "$cf" "$BACKUP_DIR/rc-' || true)"
if [ "${_i986_gate_n:-0}" = 1 ] && [ "${_i986_backup_n:-0}" = 1 ] &&
    [ -n "$_i986_gate_ln" ] && [ -n "$_i986_backup_ln" ] && [ "$_i986_gate_ln" -lt "$_i986_backup_ln" ]; then
    pass "install rc-loop gate precedes the backup cp (gate line $_i986_gate_ln < backup line $_i986_backup_ln; literals unique) (#1016 a T1)"
else
    fail "install rc-loop gate must sit before the backup cp, literals unique (gate=${_i986_gate_ln:-?} backup=${_i986_backup_ln:-?} counts=${_i986_gate_n:-?}/${_i986_backup_n:-?}) (#1016 a T1, #1016 b W1)"
fi
# #1016 a S1: gate-refused rc files get their own honest summary row — the
# loop is not drivable install-side (do_deploy_phase), so presence holds
# the row; the update twin carries no counters (verified clean, round a).
# The row is cause-neutral (#1016 b R1): the chain arm's skips have two
# causes, the summary must not name one.
check_live "#1016 a S1: the skipped-links summary row is wired (install)" "$LIB" \
    -qF 'rc hook writes skipped for $_rc_skipped rc file(s)'
# pr-00977 a M1: every gated log row carries the remediation hint the
# agent rows always had — the class count (PR #733 occurrence shape):
# a FLOOR, not an exact count — it tolerates dropped hint rows while the
# total stays >= 20 (23 rows since #986's gated rc rows: a refactor
# dropping one hint narrows the margin, it does not red until the floor
# is crossed); new gated rows raise it.
_m1_n="$(live_src "$LIB" | grep -oF 'staged-write.sh incomplete — fix: sudo opk update' | wc -l | tr -d ' ')"
if [ "${_m1_n:-0}" -ge 20 ]; then
    pass "install-core: gated log rows carry the fix hint (hint rows: $_m1_n, need >= 20 — the #960 dev row included) (#977 a M1)"
else
    fail "install-core: a gated log row dropped the fix hint (hint rows: ${_m1_n:-0}, need >= 20) (#977 a M1)"
fi

# --- 8. LOWS-1 (#371/#372/#340): install.sh residual hygiene ----------------------

# A1 + review a S1/P4 (#424 a): the agent-user gitconfig backup is
# gated on the gitconfig FILES (both of git's global-scope locations),
# not the user alone — `sudo -u` on a missing user fails unconditionally
# (fresh install), and `git config --global --list` fails rc 128 when
# the user exists without a global config (re-install residue). The
# skip arm's log names what was checked.
_ocbk_ln=$(live_src "$LIB" |
    grep -nF 'BACKUP_DIR/gitconfig-$OPENCODE_USER.txt' | head -1 | cut -d: -f1)
if [ -n "$_ocbk_ln" ] &&
    live_src "$LIB" | grep -qF 'backup skipped: no global gitconfig' &&
    live_src "$LIB" |
    grep -qF '[ -f "$_oc_gcfg_home/.gitconfig" ] || [ -f "$_oc_gcfg_home/.config/git/config" ]' &&
    sed -n "$((_ocbk_ln - 26)),$((_ocbk_ln - 1))p" "$LIB" |
    grep -qF '_oc_gcfg_home="$(getent passwd "$OPENCODE_USER"'; then
    pass "gitconfig backup gated on the global gitconfig files + skip arm (#371 A1 + #424 a S1/P4)"
else
    fail "gitconfig backup gate missing or user-only (#371 A1 + #424 a S1/P4)"
fi
# #1264: the agent twin's non-regular refusal arm — the OR-shaped gate
# leaked the mixed combo (FIFO primary + regular XDG passes the OR and
# git opens the FIFO, probed rc 124 in pr-01259 round c); the 4-arm
# reshape mirrors the default-user twin above. The refusal row and the
# both-regular gate literal anchor the arm; the -H spelling ties the
# read's global-scope HOME to the gate's getent classification (#1259
# c G6, both twins).
check_live "agent gitconfig refusal arm: the non-regular skip row rides the source (#1264)" \
    "$LIB" -qF 'an agent gitconfig location is not a regular file ($_oc_gcfg_home_disp)'
check_live "agent gitconfig refusal arm: the skip log names the cause (#1264)" \
    "$LIB" -qF 'agent gitconfig backup skipped: non-regular global-scope file'
check_live "agent gitconfig refusal arm: the both-regular gate (#1264)" \
    "$LIB" -qF '{ [ -e "$_oc_gcfg_home/.gitconfig" ] && [ ! -f "$_oc_gcfg_home/.gitconfig" ]; } ||'
check_live "default-user gitconfig read resolves HOME explicitly, -H (#1259 c G6)" \
    "$LIB" -qF 'sudo -u "$DEFAULT_USER" -H git -C / config --global --list'
check_live "agent gitconfig read resolves HOME explicitly, -H (#1259 c G6, #1264)" \
    "$LIB" -qF 'sudo -u "$OPENCODE_USER" -H git -C / config --global --list'
# #1264: the safe.directory ensure refuses a standing non-regular
# carrier before the get/add legs (an ungated global-scope read hung
# the root run over a planted FIFO). The gate literal + the skip rows
# anchor the refusal arm.
check_live "safe.directory ensure: the both-regular refusal gate (#1264)" \
    "$LIB" -qF '{ [ -e "$_oc_sd_home/.gitconfig" ] && [ ! -f "$_oc_sd_home/.gitconfig" ]; } ||'
check_live "safe.directory ensure: the non-regular warn names the home (#1264)" \
    "$LIB" -qF 'an agent gitconfig location is not a regular file ($_oc_sd_home_disp)'
check_live "safe.directory ensure: the skip log names the cause (#1264)" \
    "$LIB" -qF 'git safe.directory NOT ensured for $OPENCODE_USER (non-regular global-scope file)'

# A2: custom-path input rejects glob characters on the RAW input before
# the unquoted for-loop can pathname-expand them (the --projects
# sibling's 0.0.42f S2 rule). Behavioral: read 1 picks [c]ustom, read 2
# carries a glob word, read 3 answers clean — the glob word must be
# refused AND must not leak into PROJECTS_ROOTS (without the gate the
# literal word rides the stub gate straight into the list).
_out=$(sh -c '
    . "$1"
    ui_section() { :; }
    ui_warn() { :; }
    ui_error() { printf "ui_error: %s\n" "$*" >&2; }
    _ui_read() {
        _n=$((_n + 1))
        if [ "$_n" -eq 1 ]; then eval "$1=c"
        elif [ "$_n" -eq 2 ]; then eval "$1=\"/srv/some-project-area-max-mustermann/x[ab] /srv/some-project-area-max-mustermann/ok\""
        else eval "$1=/srv/some-project-area-max-mustermann/ok"; fi
    }
    _n=0
    project_path_sane() { _PP_NORM="$1"; return 0; }
    install_project_roots_select && printf "ROOTS=[%s]" "${PROJECTS_ROOTS-UNSET}"
' _ "$LIB" 2>&1)
case "$_out" in
    *"glob characters"*)
        case "$_out" in
            *"ROOTS=[ /srv/some-project-area-max-mustermann/ok]"*) pass "custom-path glob input rejected, never joins roots (#372 A2)" ;;
            *) fail "glob gate ran but the word leaked into roots (#372 A2 out=$_out)" ;;
        esac
        ;;
    *)
        fail "custom-path glob input not rejected (#372 A2 out=$_out)"
        ;;
esac

# A5: every copy_binary_atomic call site names its cause on failure
# (four sites — the count is pinned at four in test-bypass-guard.sh).
_cba_err_n="$(live_src "$LIB" | grep -cF 'error: copying the opencode binary' || true)"
[ "$_cba_err_n" = 4 ] &&
    pass "all four binary-copy failures abort cause-loud (#371 A5)" ||
    fail "binary-copy failure arms incomplete (#371 A5; sites: $_cba_err_n of 4)"

# A6+I2+H2: the "registered (both users)" success line is conditional
# on both per-user syncs having succeeded — rc 2/3 skips print their
# own notes and no longer ride a success row. #424 a P3: the counter
# INCREMENT is pinned too — losing it (back to the old `:` no-op)
# would silence the closing row on the both-succeeded path while every
# conditional literal survives.
if live_src "$LIB" | grep -qF 'if [ "$_oc_tps_ok" -eq 2 ]; then' &&
    live_src "$LIB" | grep -qF 'elif [ "$_oc_tps_ok" -eq 1 ]; then' &&
    live_src "$LIB" |
    grep -qF '_oc_tps_ok=$((_oc_tps_ok + 1))'; then
    pass "TUI 2.x closing row conditional + counter increment (#371 A6 + #424 a P3)"
else
    fail "TUI 2.x closing row incomplete (#371 A6 + #424 a P3)"
fi

# A7+I3: the rc cleanup deletes only PATH EXPORT lines naming
# .opencode/bin (the old sed matched ANY line containing it — aliases,
# comments), backs the rc file up first, observes a failed cleanup, and
# the audit log names the cleaned count instead of claiming blindly.
if live_src "$LIB" |
    grep -qF '\|^[[:space:]]*export PATH=.*[.]opencode/bin|d' &&
    ! grep -qF 'sed -i '\''\|\.opencode/bin|d'\''' "$LIB" &&
    live_src "$LIB" |
    grep -qF '_bk_fail "rc-$(basename "$cf")"' &&
    live_src "$LIB" |
    grep -qF 'could not remove a stale .opencode/bin PATH export from $cf' &&
    live_src "$LIB" |
    grep -qF 'stale PATH exports cleaned in $_rc_cleaned rc file(s)'; then
    pass "rc cleanup anchored + backed up + observed + honest claim (#371 A7/I3)"
else
    fail "rc cleanup hygiene incomplete (#371 A7/I3)"
fi

# #821 U4: the rc PATH export line ships INERT — guarded by the kit CLI
# file, the documented neighbor pattern (the shell-warn.sh /
# ddev-terminal.sh hook lines), so a third-party /usr/local/bin/opencode
# stops shadowing the developer's own binary once the library is gone.
# The line is written via the house dq-splice wrap: the pin greps the
# two FRAGMENTS separately (a contiguous-phrase grep would red on the
# wrap, conventions "Formatting (shfmt)"). The dedupe probe (matching
# BOTH the guarded and the legacy unguarded spelling) stays pinned — a
# re-install must never append a second line — and the old unguarded
# writer literal is gone (absence pin, un-ridden by design).
# The dedupe probe legs are the line-anchored spellings (#893 WO-A): the
# bare legacy export leg and the opk-guarded append leg — a comment
# mentioning the PATH must not match.
if live_src "$LIB" |
    grep -qF '[ -f /usr/local/lib/opencode-permissions-kit/bin/opk ] && export PATH=\"' &&
    live_src "$LIB" |
    grep -qF '/usr/local/bin:\$PATH\"  # opencode permissions kit (PATH export)' &&
    live_src "$LIB" |
    grep -qF 'space:]]*export PATH="/usr/local/bin:\$PATH"' &&
    live_src "$LIB" |
    grep -qF 'opk \] && export PATH="/usr/local/bin:\$PATH"'; then
    pass "rc PATH export line ships guarded (inert after uninstall), dedupe probe kept line-anchored (#821 U4, #893 WO-A)"
else
    fail "rc PATH export guard line missing or malformed (#821 U4, #893 WO-A)"
fi
check_absent "rc PATH export: the legacy unguarded writer literal is gone (#821 U4)" \
    "$LIB" -qF "echo 'export PATH="

# A4R: _oc_install_agent_config propagates staged_write's rc past the
# trailing rm (the latent trap for a future tested-context caller).
if live_src "$LIB" | grep -qF '_oic_rc=$?' &&
    live_src "$LIB" | grep -qF 'return "$_oic_rc"'; then
    pass "agent-config install propagates staged_write rc (#371 A4R)"
else
    fail "agent-config rc still masked by trailing rm (#371 A4R)"
fi

# A8: the truncated backend-selection comment line is gone.
if ! grep -qF 'Rootless is MANDATORY: docker-rootless' "$LIB"; then
    pass "backend-selection comment residue removed (#371 A8)"
else
    fail "backend-selection comment residue still present (#371 A8)"
fi

# I4: /usr/local/bin/opencode is excluded as a pickup source only in
# its wrapper-SYMLINK form — both loops (inventory + deploy pickup).
_i4_n="$(live_src "$LIB" |
    grep -cF '[ "$loc" != "/usr/local/bin/opencode" ] || [ ! -L "$loc" ]' || true)"
[ "$_i4_n" = 2 ] &&
    pass "binary pickup excludes /usr/local/bin/opencode only as a symlink (#372 I4)" ||
    fail "binary pickup name-exclusion not symlink-aware at both sites (#372 I4; sites: $_i4_n of 2)"

# I6 (#372 + #424 a P2): the template carries the ANCHORED kit marker;
# the replace heuristic requires marker OR permission block with the
# negation in front of the grep (a polarity flip `! grep` -> `grep`
# inverts the arm — the pin pins the negated SHAPE), and the keep arm
# sits BEFORE the re-render else (an elif reorder would bury it).
TEMPLATE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc"
RENDER_LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/render-agent-config.sh"
_i6_keep_ln=$(live_src "$LIB" | grep -nF 'existing opencode.jsonc has no kit marker' |
    head -1 | cut -d: -f1)
_i6_reap_ln=$(live_src "$LIB" | grep -nF 'agent config re-applied' |
    head -1 | cut -d: -f1)
# Leg 1 pins the NEGATED shape (a polarity flip drops the `! `); leg 2
# pins the ANCHORED marker form (the unanchored substring regression of
# review a S6 loses the `//` comment-form prefix). The two $LIB legs
# carry comment-strip riders (#458, conventions.md "Source-counting
# pins"): a commented-out heuristic line must not count.
if grep -qF '// _opencode_permissions_kit — kit-managed config' "$TEMPLATE" &&
    live_src "$LIB" | grep -qF '! grep -qE ' &&
    live_src "$LIB" |
    grep -qF '//[[:space:]]*_opencode_permissions_kit|"permission' &&
    live_src "$LIB" |
    grep -qF 'user-authored or broken/unreadable content' &&
    [ -n "$_i6_keep_ln" ] && [ -n "$_i6_reap_ln" ] &&
    [ "$_i6_keep_ln" -lt "$_i6_reap_ln" ]; then
    pass "agent config: anchored marker + negated keep heuristic + arm order (#372 I6 + #424 a P2)"
else
    fail "agent config marker/heuristic pin incomplete (#372 I6 + #424 a P2)"
fi
# the marker survives both render modes (the real render lib, driven)
if . "$RENDER_LIB" &&
    agent_config_render "$TEMPLATE" "$WORK/render-on.jsonc" on 2>/dev/null &&
    agent_config_render "$TEMPLATE" "$WORK/render-off.jsonc" off 2>/dev/null &&
    grep -qF '_opencode_permissions_kit' "$WORK/render-on.jsonc" &&
    grep -qF '_opencode_permissions_kit' "$WORK/render-off.jsonc"; then
    pass "kit marker survives both render modes (#372 I6)"
else
    fail "kit marker lost in a render mode (#372 I6)"
fi

# --- #1217: the step-8a leaf gate — a planted config leaf link skips the chain ---
# The classification legs, the kit-marker grep and the re-render backup all
# READ opencode.jsonc/opencode.json; a planted leaf link classified and
# copied the link TARGET's content. Extraction drive: the chain head (the
# parent arm, the leaf arm WITH its body, the fresh-arm header), the
# hardcoded /home/opencode literals path-swapped onto scratch, the REAL
# walker over OPK_AGENT_HOME, print markers standing in for the downstream
# arm bodies. Link arm: the LEAF arm's own rows render (not the parent
# arm's — the arm identity is the assertion), neither the fresh nor the
# re-render side is reached, link and target stay untouched. Control: with
# the link removed the same home still reaches the fresh-install arm (a
# false trip would end config installs entirely).
_i8w="$(work_new)"
mkdir -p "$_i8w/home/opencode/.config/opencode"
printf 'victim\n' >"$_i8w/victim.jsonc"
ln -s "$_i8w/victim.jsonc" "$_i8w/home/opencode/.config/opencode/opencode.jsonc"
sed -n '/^    if ! agent_home_sane "\$OPENCODE_USER" \/home\/opencode\/.config\/opencode; then$/,/^        \[ ! -f \/home\/opencode\/.config\/opencode\/opencode.json \]; then$/p' "$LIB" |
    sed -e 's/^    //' -e "s#/home/#$_i8w/home/#g" >"$_i8w/head.sh"
{
    printf 'log() { echo "log: $*"; }\nui_warn() { echo "warn: $*"; }\nui_detail() { :; }\n'
    printf '. "%s"\n' "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh"
    cat "$_i8w/head.sh"
    printf 'printf "ELIF-FRESH\\n"\nelse\nprintf "ELSE-REACHED\\n"\nfi\n'
} >"$_i8w/drive.sh"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" |
    grep -qF 'is a symlink whose target exists — agent config NOT (re)installed' &&
    printf '%s\n' "$_i8w_out" |
    grep -qF 'log: agent config skipped: opencode.jsonc is a symlink whose target exists' &&
    printf '%s\n' "$_i8w_out" |
    grep -qF 'Remove the link (or replace it with your config) and re-run the install.' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED' &&
    ! printf '%s\n' "$_i8w_out" | grep -qF 'the chain to' &&
    test -L "$_i8w/home/opencode/.config/opencode/opencode.jsonc" &&
    [ "$(cat "$_i8w/victim.jsonc" 2>/dev/null)" = "victim" ]; then
    pass "step-8a leaf gate: a config-leaf link whose target exists skips loud, names leaf and recovery (#1217, #1301 a V2)"
else
    fail "step-8a leaf gate link arm (out=$_i8w_out) (#1217, #1301 a V2)"
fi
# V1 self-heal arm: a DANGLING config-leaf link must NOT skip — it falls
# through to the fresh arm (nothing to read; production's staged_write
# mv replaces the link, probe-verified in the round-a verification), so
# the pre-#1217 config self-heal keeps working and an agent-planted
# dangling link cannot suppress the permission config permanently.
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.jsonc"
ln -s /nonexistent/victim-target.jsonc "$_i8w/home/opencode/.config/opencode/opencode.jsonc"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'is a symlink' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED' &&
    test -L "$_i8w/home/opencode/.config/opencode/opencode.jsonc"; then
    pass "step-8a dangling-link self-heal: a dangling leaf link falls through to the fresh arm (#1301 a V1)"
else
    fail "step-8a dangling-link arm (out=$_i8w_out) (#1301 a V1)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.jsonc"
# V1-b/V2 arms (#1301 b): a link whose target is a DIRECTORY skips loud —
# it must never reach the quiet custom-json keep (json regular present,
# the pre-fix shape classified the round-a gate away) nor the fresh arm's
# staged_write [ -d ] refusal that aborts the deploy phase under set -e
# (json absent).
mkdir -p "$_i8w/dirtarget"
ln -s "$_i8w/dirtarget" "$_i8w/home/opencode/.config/opencode/opencode.jsonc"
printf '{}' >"$_i8w/home/opencode/.config/opencode/opencode.json"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" | grep -qF 'is a symlink whose target exists' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED'; then
    pass "step-8a dir-target link + json present: skips loud, never the quiet keep (#1301 b V1)"
else
    fail "step-8a dir-target + json arm (out=$_i8w_out) (#1301 b V1)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.json"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" | grep -qF 'is a symlink whose target exists' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED'; then
    pass "step-8a dir-target link without json: skips loud, never the fresh arm's abort route (#1301 b V2)"
else
    fail "step-8a dir-target arm (out=$_i8w_out) (#1301 b V2)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.jsonc"
# Q1 (#1301 c): the json leaf arm gets its own pin arms — the [ -e ]
# wave changed both gates but only the jsonc leaf had fixtures. Arm 1:
# a link whose target exists at opencode.json fires arm 3 loud. Arm 2:
# a FIFO target exists in any form ([ -e ] follows) — the docs' "any
# type" claim pinned beyond the regular and directory shapes.
printf 'victim-json\n' >"$_i8w/victim.json"
ln -s "$_i8w/victim.json" "$_i8w/home/opencode/.config/opencode/opencode.json"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" |
    grep -qF 'log: agent config skipped: opencode.json is a symlink whose target exists' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED'; then
    pass "step-8a json leaf gate: a link whose target exists at opencode.json skips loud (#1301 c)"
else
    fail "step-8a json leaf arm (out=$_i8w_out) (#1301 c)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.json"
# The [ -e ] half needs a NON-regular target at the json leaf too: a
# regular victim passes [ -f ] and would not discriminate the gate's
# second leg (the sabotage cycle proved exactly that). The dir-target
# fixture at opencode.json fires only under [ -e ]; under [ -f ] the
# chain falls to the fresh arm and ELIF-FRESH appears.
ln -s "$_i8w/dirtarget" "$_i8w/home/opencode/.config/opencode/opencode.json"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" |
    grep -qF 'log: agent config skipped: opencode.json is a symlink whose target exists' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED'; then
    pass "step-8a json leaf dir-target: arm 3 gates on target existence, not regularity (#1301 c)"
else
    fail "step-8a json leaf dir-target arm (out=$_i8w_out) (#1301 c)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.json"
mkfifo "${_i8w:?}/fifotarget"
ln -s "$_i8w/fifotarget" "$_i8w/home/opencode/.config/opencode/opencode.jsonc"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" | grep -qF 'is a symlink whose target exists' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'ELSE-REACHED' &&
    test -p "$_i8w/fifotarget"; then
    pass "step-8a fifo-target link: an existing non-regular target skips loud (any-type claim pinned) (#1301 c)"
else
    fail "step-8a fifo-target arm (out=$_i8w_out) (#1301 c)"
fi
rm -f "${_i8w:?}/home/opencode/.config/opencode/opencode.jsonc"
_i8w_out="$(OPK_AGENT_HOME="$_i8w/home" OPENCODE_USER=opencode sh "$_i8w/drive.sh" 2>&1 || true)"
if printf '%s\n' "$_i8w_out" | grep -q 'ELIF-FRESH' &&
    ! printf '%s\n' "$_i8w_out" | grep -q 'is a symlink'; then
    pass "step-8a leaf gate control: without any leaf the fresh-install arm is reached (#1217)"
else
    fail "step-8a leaf gate control arm (out=$_i8w_out) (#1217)"
fi

# #340: the tilde-home setup is ONE call into sh/path-sane.sh, no
# inline copy left in the phase lib.
if live_src "$LIB" | grep -qxE '^[[:space:]]*path_sane_tilde_home$' &&
    ! grep -qE '^[[:space:]]*PROJECT_TILDE_HOME="\$HOME"$' "$LIB"; then
    pass "tilde-home setup delegated to path-sane.sh, no inline copy (#340)"
else
    fail "tilde-home setup not consolidated (#340)"
fi

# --- #377 O2: agent-resources migration re-checks the operand at exec time
# The entry gate classifies the destination chain ONCE; every operand is
# agent-replaceable (/home/opencode belongs to the agent), so a leaf
# swapped for a dir-symlink in the gate→op window would make the cp -a
# write developer content THROUGH the link (live-verified, review #370
# a O2). The exec-time recheck (the L5 rule, #267 shape) must trip
# between mkdir and cp. Executed: the function is sed-extracted from
# install-core.sh and run with stubbed sudo (no real /home writes —
# sandbox policy) and a pass-once agent_home_sane that flips to refusal
# on its second walk. BOUND (#807 w2): the /home/oc/.agents spellings in
# the pins below are the shipped /home/$OPENCODE_USER template with
# OPENCODE_USER=oc — the literal is the asserted output (the operand the
# exec-time recheck names), never a fixture path; a fictional prefix
# would unpin the shipped message bytes.
_MIG_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
_O372W="$(work_new)"
mkdir -p "$_O372W/dev/.agents/skill-a"
printf 'skill body\n' >"$_O372W/dev/.agents/skill-a/SKILL.md"
sed -n '/^[[:space:]]*_opk_migrate_one() {/,/^[[:space:]]*}$/p' "$_MIG_CORE" |
    sed 's/^[[:space:]]*//' >"$_O372W/migrate-one.sh"
if [ -s "$_O372W/migrate-one.sh" ]; then
    pass "migration helper extracted (#377 O2)"
else
    fail "migration helper extraction failed (#377 O2)"
fi
_O372_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        _ahs_calls=0
        agent_home_sane() {
            _ahs_calls=$((_ahs_calls + 1))
            # first walk = entry gate (pass), second = exec-time recheck
            [ "$_ahs_calls" -ge 2 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372_OUT" | grep -qF 'SUDO: mkdir -p /home/oc/.agents' &&
    ! printf '%s\n' "$_O372_OUT" | grep -q 'SUDO: cp -a' &&
    printf '%s\n' "$_O372_OUT" | grep -qF 'warn: agent resources not migrated: the chain to /home/oc/.agents turned into a symlink' &&
    printf '%s\n' "$_O372_OUT" | grep -qF 'or the home-sane gate was unavailable' &&
    printf '%s\n' "$_O372_OUT" | grep -qF 'log: agents migration skipped: exec-time recheck tripped for /home/oc/.agents' &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "exec-time recheck trips between mkdir and cp: no copy, loud skip, source untouched (#377 O2, #461 b B3)"
else
    fail "exec-time recheck must skip the copy loudly (out=$_O372_OUT) (#377 O2, #461 b B3)"
fi
# Control arm: a gate that never trips runs the copy (the recheck must
# not break the happy path) — agent_home_sane passes every walk.
_O372C_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372C_OUT" | grep -qF 'SUDO: cp -a' &&
    printf '%s\n' "$_O372C_OUT" | grep -qF 'success: agent resources COPIED: '; then
    pass "control arm: recheck silent on the happy path, copy runs (#377 O2)"
else
    fail "happy path broken by the recheck (out=$_O372C_OUT) (#377 O2)"
fi
# pr-00429 a C2: the SECOND exec-time recheck (after the copy, before
# the baseline legs) must trip on a swapped leaf — the chmod/chown legs
# dereference their operands (chmod has no -P, measured), so a trip
# must skip them loudly. Three walks: entry gate passes, pre-copy
# recheck passes, post-copy recheck trips.
_O372C2_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        _ahs_calls=0
        agent_home_sane() {
            _ahs_calls=$((_ahs_calls + 1))
            [ "$_ahs_calls" -ge 3 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372C2_OUT" | grep -qF 'SUDO: cp -a' &&
    ! printf '%s\n' "$_O372C2_OUT" | grep -qE 'SUDO: (find|chown -R|chmod)' &&
    printf '%s\n' "$_O372C2_OUT" | grep -qF 'warn: agent resources copied but the sharing baseline was NOT applied:' &&
    ! printf '%s\n' "$_O372C2_OUT" | grep -qF 'success: agent resources COPIED'; then
    pass "second recheck trips before the baseline legs: no chmod/chown operand touched (pr-00429 a C2)"
else
    fail "post-copy recheck must skip the baseline legs loudly (out=$_O372C2_OUT) (pr-00429 a C2)"
fi
# pr-00429 b D1: move mode — the source removal waits for the pass arm.
# A tripped post-copy recheck keeps the dev's original (the recovery the
# remedy names); a clean run removes it only after copy AND baseline.
_O372D1_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=m sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        _ahs_calls=0
        agent_home_sane() {
            _ahs_calls=$((_ahs_calls + 1))
            [ "$_ahs_calls" -ge 3 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if ! printf '%s\n' "$_O372D1_OUT" | grep -q 'SUDO: rm -rf' &&
    printf '%s\n' "$_O372D1_OUT" | grep -qF 'SUDO: cp -a' &&
    printf '%s\n' "$_O372D1_OUT" | grep -qF 'warn: the original at' &&
    printf '%s\n' "$_O372D1_OUT" | grep -qF 'is untouched — re-run the install to normalize' &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "move mode + tripped recheck: source kept as recovery, remedy names it (pr-00429 b D1)"
else
    fail "move mode must keep the source when the post-copy recheck trips (out=$_O372D1_OUT) (pr-00429 b D1)"
fi
_O372D1C_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=m sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372D1C_OUT" | grep -qF 'SUDO: rm -rf' &&
    printf '%s\n' "$_O372D1C_OUT" | grep -qF 'SUDO: find' &&
    printf '%s\n' "$_O372D1C_OUT" | grep -qF 'success: agent resources MOVED:'; then
    pass "move-mode control: source removed after copy AND baseline phase (pr-00429 b D1)"
else
    fail "move-mode happy path must still remove the source (out=$_O372D1C_OUT) (pr-00429 b D1)"
fi
# #1254: the source leg observes its rc — a failing sudo rm (stub refuses
# exactly the rm call, the other legs echo through) must warn naming the
# leftover original, must NOT print the MOVED claim, and must leave the
# dev-side source in place as recovery material. The capture is
# rc-normalized (the #676 blind-abort class): under the suite's set -e a
# failing drive body must red THIS pin, never abort the suite blind.
_O372M4_RC=0
_O372M4_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=m sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() {
            [ "$1" = rm ] && return 1
            echo "SUDO: $*"
        }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
) || _O372M4_RC=$?
if [ "$_O372M4_RC" -eq 0 ] &&
    printf '%s\n' "$_O372M4_OUT" | grep -qF 'warn: agent resources copied, but the original at' &&
    ! printf '%s\n' "$_O372M4_OUT" | grep -qF 'success: agent resources MOVED' &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "move mode + failing source leg: warn names the leftover original, no MOVED claim (#1254)"
else
    fail "failing source-leg arm broken (rc=$_O372M4_RC out=$_O372M4_OUT) (#1254)"
fi
# The baseline phase's marker is the `SUDO: find` echo again (#885 b R1):
# the walks' resolve runs through sudo (the acts' privilege context), so
# the echo-sudo stub captures a non-empty base and the walk statements
# emit — the stub world observes the baseline legs directly again. The
# pin asserts the source removal still waits for that phase.
# The resolve-skip arm itself (#885 c C1): a sudo that refuses the
# resolve (`sh` fails) while echoing every other call — the base comes
# back empty, the walks skip fail-safe, the warn names the re-run
# remedy, and the baseline phase continues (the chown leg still emits).
_O372RS_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() {
            [ "$1" = sh ] && return 1
            echo "SUDO: $*"
        }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372RS_OUT" | grep -qF 'perm walk skipped on /home/oc/.agents (resolve)' &&
    printf '%s\n' "$_O372RS_OUT" | grep -qF 're-run the install to normalize it' &&
    printf '%s\n' "$_O372RS_OUT" | grep -qF 'SUDO: chown -h -R' &&
    printf '%s\n' "$_O372RS_OUT" | grep -qF 'success: agent resources COPIED: '; then
    pass "resolve-skip: an unresolvable root skips the walks fail-safe, the warn names the re-run remedy, the phase continues (#885 c C1)"
else
    fail "resolve-skip arm (out=$_O372RS_OUT) (#885 c C1)"
fi
# rm -rf census (#571): the move-mode source removal carries the `:?`
# empty-variable guard — a deliberate strengthening of the shipped-code
# standard in tests/AGENTS.md "Test sandbox" (the rm suffix guard,
# bullet 5: :? for literal-suffix operands, pure variables exempt).
# Unreachable through the helper's own contract (the [ -d ] gate
# returns first on an empty path), pure defense against future
# refactors; the structural pin holds the line.
check_live "move-mode rm -rf carries the :? empty-variable guard (rm -rf census, #571)" \
    "$_MIG_CORE" -qF 'sudo rm -rf "${_opk_src:?}"'

# --- #885 a A1: the migration baseline walks carry act-time containment --------
# The two baseline find legs batch stale strings at readdir; on a
# re-install dst holds agent-owned subtrees the merge never
# re-attributes — the worker must re-resolve every operand before its
# chmod (the #852 walk-window class). The worker body is extracted from
# the shipped function by LINE ANCHORS (grep -nF on the d-leg's find
# statement and its g+rwxs closing line) cut out by a numeric sed
# range: the two-address regex-range form was observed inconsistent
# across equivalent start spellings during round b's verification (28
# vs 390-line captures of the same file — sed re-arms the range at the
# f-leg's opening statement, #885 b B2), so the anchors are resolved to
# line numbers first. The extraction must yield a non-empty body
# carrying the case-guard, else this reds loud before any behavior arm
# runs; behavioral — a deleted case-guard reds the leaf assert below
# (the stale operand is a leaf UNDER the swap point, resolving to
# exactly the asserted node), and the git-protection twin's containment
# is behavior-pinned in test-git-protection-core.sh (#852).
_MGC_W="$(work_new)"
mkdir -p "$_MGC_W/tree/sub" "$_MGC_W/out/leaf"
chmod 750 "$_MGC_W/out/leaf"
_mgc_a=$(grep -nF -- '-type d -exec sh -c' "$_MIG_CORE" | head -1 | cut -d: -f1)
_mgc_b=$(grep -nF -- "' _opk_mgc \"\$_opk_mg_base\" g+rwxs" "$_MIG_CORE" | head -1 | cut -d: -f1)
# explicit missing-anchor fail BEFORE the sed, with the extraction
# SKIPPED on that path (#885 d E1): both pre-guard shapes aborted the
# suite raw under set -e — the wave-b `${:-0}` fallback fed GNU sed
# address 0, the wave-c bare empty anchor fed an unmatched-comma
# address — so the named failure plus the skip is the only loud,
# non-aborting path. head -1 pins a deterministic FIRST match against
# a multi-match drift (#885 d E2: select-first, not select-right — the
# guard greps and the behavioral arm catch wrong-region captures loud).
if [ -z "$_mgc_a" ] || [ -z "$_mgc_b" ]; then
    fail "worker extraction anchors missing (a=$_mgc_a b=$_mgc_b) (#885 a A1)"
else
    sed -n "${_mgc_a},${_mgc_b}p" "$_MIG_CORE" >"$_MGC_W/invocation.txt"
    sed '1d;$d' "$_MGC_W/invocation.txt" >"$_MGC_W/worker.sh"
fi
if [ -s "$_MGC_W/worker.sh" ] &&
    grep -q 'readlink -f' "$_MGC_W/worker.sh" &&
    grep -qF '"$b" | "$b"/*' "$_MGC_W/worker.sh"; then
    pass "contained-walk worker extracted from _opk_migrate_one, case-guard present (#885 a A1)"
else
    fail "worker extraction failed or the containment guard is gone (a=$_mgc_a b=$_mgc_b body=$(wc -l <"$_MGC_W/worker.sh" 2>/dev/null) lines) (#885 a A1)"
fi
# behavioral: the stale string for an outside-redirected operand skips,
# the inside operand is chmod'd — the batched-exec instant, simulated
# by delivering the stale strings directly to the worker. The stale
# operand is a leaf UNDER the swap point (tree/deep -> out): its
# resolution IS the asserted node, so a deleted guard lands the chmod
# exactly where the assert looks (#885 b B1 — the swap point itself is
# not discriminative; chmod does not recurse).
chmod 755 "$_MGC_W/tree/sub"
ln -s "$_MGC_W/out" "$_MGC_W/tree/deep"
_rc=0
sh "$_MGC_W/worker.sh" "$_MGC_W/tree" g+rwxs \
    "$_MGC_W/tree/sub" "$_MGC_W/tree/deep/leaf" 2>/dev/null || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(stat -c %A "$_MGC_W/tree/sub")" = "drwxrwsr-x" ] &&
    [ "$(stat -c %A "$_MGC_W/out/leaf")" = "drwxr-x---" ]; then
    pass "install-core worker: a stale string skips, the chmod stays inside the tree (#885 a A1)"
else
    fail "install-core worker containment (rc=$_rc sub=$(stat -c %A "$_MGC_W/tree/sub" 2>/dev/null) leaf=$(stat -c %A "$_MGC_W/out/leaf" 2>/dev/null)) (#885 a A1)"
fi
# pr-00429 a C3: the Step 8 blocks (.config, .config/opencode, .agents)
# carry the same exec-time recheck — one entry gate + one re-walk per
# block before the chown -R/chmod legs. Count on comment-stripped
# source between the Step 8 and Step 8a markers: 3 entry gates + 3
# rechecks = 6 agent_home_sane calls (the migration helper has its own
# four, outside this range: the entry gate + three exec-time rechecks —
# the pre-copy, post-copy, and top/parent-leg rechecks, #1018).
_O372C3_N=$(sed -n '/=== Step 8: opencode Home ===/,/=== Step 8a:/p' "$_MIG_CORE" |
    sed 's/^[[:space:]]*#.*$//' | grep -c 'agent_home_sane' || true)
if [ "$_O372C3_N" -eq 6 ]; then
    pass "Step 8 blocks: 3 entry gates + 3 exec-time rechecks (pr-00429 a C3)"
else
    fail "Step 8 blocks must carry 6 agent_home_sane calls, got $_O372C3_N (pr-00429 a C3)"
fi

# --- issue #1018: L5 act-time pairing — .ddev handover, install danger
# theme, migration top/parent legs. Three same-class sites whose
# dereferencing root acts had only an in-process gate run EARLIER than
# the act (the check-to-act window spanned sudo spawns — a swapped
# operand dereferences). Fix shape: an exec-time re-walk immediately
# before the acts (the pr-00429 a C3 sibling idiom) and -h on every
# chown (the tui-plugin idiom, issue #968 W9 — a link swapped inside
# the residual recheck→act instant is relabeled ITSELF, never the
# dereferenced target; a plain chown dereferences its operand, -R
# lchowns a linked operand and never descends one while its recursion
# re-owns every file inside a real operand dir, measured
# 2026-12-09/12-12; chmod has no no-dereference flag) — wording per
# the source's corrected doctrine, #1049 a A2.
# BOUND (#807 w2): the /home/oc spellings in the pins below are the
# shipped /home/$OPENCODE_USER template with OPENCODE_USER=oc — the
# literal is the asserted output (the operand the recheck names), never
# a fixture path.

# W1 (.ddev handover): the block is extracted by line anchors (the
# section comment that follows it closes the range) and driven with
# stubbed sudo — walk 1 (entry gate) passes, walk 2 (the exec-time
# recheck) trips.
_DDV_W="$(work_new)"
_ddv_a=$(grep -nF 'if agent_home_sane "$OPENCODE_USER" "/home/$OPENCODE_USER/.ddev"; then' "$_MIG_CORE" | head -1 | cut -d: -f1)
_ddv_b=$(grep -nF '# docker-rootless + ddev 1.25.0-1.25.2' "$_MIG_CORE" | head -1 | cut -d: -f1)
if [ -z "$_ddv_a" ] || [ -z "$_ddv_b" ] || [ "$_ddv_a" -ge "$_ddv_b" ]; then
    fail "ddev handover extraction anchors missing or unordered (a=$_ddv_a b=$_ddv_b) (#1018 W1)"
else
    sed -n "${_ddv_a},$((_ddv_b - 1))p" "$_MIG_CORE" >"$_DDV_W/ddev-block.sh"
    if grep -qF 'ddev home baseline skipped' "$_DDV_W/ddev-block.sh" &&
        grep -qF 'chown -h' "$_DDV_W/ddev-block.sh" &&
        grep -qF 'chmod 755' "$_DDV_W/ddev-block.sh"; then
        pass "ddev handover block extracted, re-walk + -h marks present (#1018 W1)"
    else
        fail "ddev handover extraction captured the wrong region (no re-walk/-h marks) (#1018 W1)"
    fi
fi
_DDV_TRIP_OUT=$(
    OPENCODE_USER=oc OPENCODE_GROUP=ocgrp sh -c '
        _ahs_calls=0
        agent_home_sane() {
            _ahs_calls=$((_ahs_calls + 1))
            [ "$_ahs_calls" -ge 2 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_DDV_W/ddev-block.sh" 2>&1
)
if printf '%s\n' "$_DDV_TRIP_OUT" | grep -qF 'SUDO: mkdir -p /home/oc/.ddev' &&
    ! printf '%s\n' "$_DDV_TRIP_OUT" | grep -q 'SUDO: chown' &&
    ! printf '%s\n' "$_DDV_TRIP_OUT" | grep -q 'SUDO: chmod' &&
    printf '%s\n' "$_DDV_TRIP_OUT" | grep -qF 'log: ddev home baseline skipped: /home/oc/.ddev turned into a symlink' &&
    printf '%s\n' "$_DDV_TRIP_OUT" | grep -qF 'or the home-sane gate was unavailable'; then
    pass "ddev handover: the exec-time recheck trips before chown/chmod, loud skip (#1018 W1)"
else
    fail "ddev re-walk trip arm (out=$_DDV_TRIP_OUT) (#1018 W1)"
fi
_DDV_OK_OUT=$(
    OPENCODE_USER=oc OPENCODE_GROUP=ocgrp sh -c '
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_DDV_W/ddev-block.sh" 2>&1
)
if printf '%s\n' "$_DDV_OK_OUT" | grep -qF 'SUDO: chown -h oc:ocgrp -- /home/oc/.ddev' &&
    printf '%s\n' "$_DDV_OK_OUT" | grep -qF 'SUDO: chmod 755 /home/oc/.ddev' &&
    printf '%s\n' "$_DDV_OK_OUT" | grep -qF 'log: ddev home provisioned'; then
    pass "ddev handover control: chown -h -- + chmod fire, provisioned row (#1018 W1)"
else
    fail "ddev happy path broken by the re-walk (out=$_DDV_OK_OUT) (#1018 W1)"
fi
_ddv_chown_n=$(printf '%s\n' "$_DDV_OK_OUT" | grep -c '^SUDO: chown ' || true)
_ddv_chown_hn=$(printf '%s\n' "$_DDV_OK_OUT" | grep -cE '^SUDO: chown -h .+ -- ' || true)
if [ "${_ddv_chown_n:-0}" -ge 1 ] && [ "${_ddv_chown_n:-0}" = "${_ddv_chown_hn:-0}" ]; then
    pass "ddev handover: every chown the block issues carries -h and -- (A6 class, #1018 W1)"
else
    fail "ddev chowns must all carry -h -- (${_ddv_chown_hn:-0} guarded of ${_ddv_chown_n:-0}) (#1018 W1)"
fi

# W2 (install danger theme twin): the arm BODY is extracted — from the
# elif condition's line (+1) to the chain's kept-row anchor (-2 = the
# re-walk if/else's closing fi) — and driven directly. Issue #1026 S1:
# the destination writes route through staged_write, so the drive runs
# the REAL helper under a sudo stub that executes everything except
# chown (unownable as non-root) and logs every call's argv —
# SW_STAGE_DIR points into the scratch (the default stage is the
# deployed CONFDIR, sandbox policy). The pins assert real file outcomes
# plus the argv split: the destination paths are only ever touched by
# mv (rename replaces a planted link, never follows it), never by a cp.
_THA_W="$(work_new)"
_tha_a=$(grep -nF 'elif [ ! -f "$DEFAULT_TUI_CONF" ]' "$_MIG_CORE" | head -1 | cut -d: -f1)
_tha_b=$(grep -nF 'existing $DEFAULT_TUI_CONF kept — TUI mode display NOT installed' "$_MIG_CORE" | head -1 | cut -d: -f1)
if [ -z "$_tha_a" ] || [ -z "$_tha_b" ] || [ "$_tha_b" -le "$_tha_a" ]; then
    fail "theme arm extraction anchors missing or unordered (a=$_tha_a b=$_tha_b) (#1018 W2)"
else
    sed -n "$((_tha_a + 1)),$((_tha_b - 2))p" "$_MIG_CORE" >"$_THA_W/theme-arm.sh"
    if grep -qF 'sudo chown -h "$DEFAULT_USER:$OPENCODE_GROUP" -- "$DEFAULT_THEME_DIR"' "$_THA_W/theme-arm.sh" &&
        ! grep -qF 'sudo chown -h -R' "$_THA_W/theme-arm.sh" &&
        grep -qF 'exec-time re-walk tripped' "$_THA_W/theme-arm.sh" &&
        grep -qF 'chmod 664' "$_THA_W/theme-arm.sh" &&
        grep -qF 'staged_write 664' "$_THA_W/theme-arm.sh"; then
        pass "theme arm body extracted incl. closing fi, targeted chowns (no -R, #995 W9) + re-walk marks present (#1018 W2, #1026 S1)"
    else
        fail "theme arm extraction captured the wrong region (no staged_write/targeted chowns/re-walk marks) (#1018 W2, #1026 S1)"
    fi
fi
mkdir -p "$_THA_W/lib/tui" "$_THA_W/stage" "$_THA_W/bin"
printf 'theme payload\n' >"$_THA_W/lib/tui/opencode-danger.theme.json"
printf '{"_opencode_permissions_kit": true}\n' >"$_THA_W/lib/tui/tui-danger.json"
cat >"$_THA_W/bin/sudo" <<'EOF'
#!/bin/sh
# test sudo stub: log the argv, execute everything except chown
printf '%s\n' "SUDO: $*" >>"$_THA_LOG"
case "$1" in chown) exit 0 ;; esac
exec "$@"
EOF
chmod +x "$_THA_W/bin/sudo"
_THA_TRIP_OUT=$(
    DEV_HOME="$_THA_W/dev" DEFAULT_USER=devuser OPENCODE_GROUP=ocgrp \
        DEFAULT_TUI_CONF="$_THA_W/home/.config/opencode/tui.json" \
        DEFAULT_THEME_DIR="$_THA_W/home/.config/opencode/themes" \
        LIBDIR="$_THA_W/lib" SW_STAGE_DIR="$_THA_W/stage" \
        _THA_LOG="$_THA_W/trip.log" PATH="$_THA_W/bin:/usr/bin:/bin" \
        sh -c '
        . "$2"
        dev_home_sane() { return 1; }
        ui_detail() { echo "detail: $*"; }
        ui_success() { echo "success: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_THA_W/theme-arm.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if grep -qF 'SUDO: mv -f ' "$_THA_W/trip.log" &&
    ! grep -q 'SUDO: chown -h' "$_THA_W/trip.log" &&
    [ -z "$(grep '^SUDO: chmod ' "$_THA_W/trip.log" | grep -v '\.opk-stage\.')" ] &&
    printf '%s\n' "$_THA_TRIP_OUT" | grep -qF 'detail: a chain component or destination leaf turned into a symlink mid-step' &&
    printf '%s\n' "$_THA_TRIP_OUT" | grep -qF 'themes dir ownership was NOT applied' &&
    printf '%s\n' "$_THA_TRIP_OUT" | grep -qF 'log: tui danger theme: exec-time re-walk tripped after the staged writes' &&
    ! printf '%s\n' "$_THA_TRIP_OUT" | grep -qF 'danger theme installed for' &&
    grep -q '_opencode_permissions_kit' "$_THA_W/home/.config/opencode/tui.json" &&
    test -f "$_THA_W/home/.config/opencode/themes/opencode-danger.json"; then
    pass "install danger theme: the re-walk trips after the staged writes — no chown/chmod, staged files land owner-correct (#1018 W2, #1026 S1)"
else
    fail "install theme re-walk trip arm (out=$_THA_TRIP_OUT log=$(cat "$_THA_W/trip.log" 2>/dev/null)) (#1018 W2, #1026 S1)"
fi
# S1 mechanism, REAL link planted at a destination leaf: staged_write's
# mv REPLACES the link (never follows it) — the pointed victim keeps its
# bytes, the destination becomes a regular kit file, and the install
# completes (the re-walk's [ -L ] legs see the replaced regular file).
mkdir -p "$_THA_W/leaf/home/.config/opencode"
printf 'victim bytes\n' >"$_THA_W/leaf-victim"
ln -s "$_THA_W/leaf-victim" "$_THA_W/leaf/home/.config/opencode/tui.json"
_THA_LEAF_OUT=$(
    DEV_HOME="$_THA_W/dev" DEFAULT_USER=devuser OPENCODE_GROUP=ocgrp \
        DEFAULT_TUI_CONF="$_THA_W/leaf/home/.config/opencode/tui.json" \
        DEFAULT_THEME_DIR="$_THA_W/leaf/home/.config/opencode/themes" \
        LIBDIR="$_THA_W/lib" SW_STAGE_DIR="$_THA_W/stage" \
        _THA_LOG="$_THA_W/leaf.log" PATH="$_THA_W/bin:/usr/bin:/bin" \
        sh -c '
        . "$2"
        dev_home_sane() { return 0; }
        ui_detail() { echo "detail: $*"; }
        ui_success() { echo "success: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_THA_W/theme-arm.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if grep -qF 'victim bytes' "$_THA_W/leaf-victim" &&
    [ ! -L "$_THA_W/leaf/home/.config/opencode/tui.json" ] &&
    grep -q '_opencode_permissions_kit' "$_THA_W/leaf/home/.config/opencode/tui.json" &&
    test -f "$_THA_W/leaf/home/.config/opencode/themes/opencode-danger.json" &&
    printf '%s\n' "$_THA_LEAF_OUT" | grep -qF 'success: danger theme installed for devuser' &&
    [ -n "$(grep '^SUDO: mv ' "$_THA_W/leaf.log" | grep -F "$_THA_W/leaf/home/.config/opencode/tui.json")" ] &&
    [ -z "$(grep 'SUDO: cp ' "$_THA_W/leaf.log" | grep -F "$_THA_W/leaf/home")" ]; then
    pass "install danger theme: a destination leaf link is REPLACED by mv, the victim is never written through (#1026 S1)"
else
    fail "install theme leaf-replace arm (out=$_THA_LEAF_OUT log=$(cat "$_THA_W/leaf.log" 2>/dev/null)) (#1026 S1)"
fi
# The [ -d ] refuse + the re-walk's leaf legs: a REAL planted tui.json
# LINK-TO-DIR passes the marker grep as a directory would — staged_write
# refuses loud (mv would move the staged file INSIDE it), and the
# re-walk's [ -L ] leg trips the ownership baseline.
mkdir -p "$_THA_W/leafd/home/.config/opencode" "$_THA_W/leafd-victim"
printf 'dir marker\n' >"$_THA_W/leafd-victim/inside.md"
ln -s "$_THA_W/leafd-victim" "$_THA_W/leafd/home/.config/opencode/tui.json"
_THA_LEAFD_OUT=$(
    DEV_HOME="$_THA_W/dev" DEFAULT_USER=devuser OPENCODE_GROUP=ocgrp \
        DEFAULT_TUI_CONF="$_THA_W/leafd/home/.config/opencode/tui.json" \
        DEFAULT_THEME_DIR="$_THA_W/leafd/home/.config/opencode/themes" \
        LIBDIR="$_THA_W/lib" SW_STAGE_DIR="$_THA_W/stage" \
        _THA_LOG="$_THA_W/leafd.log" PATH="$_THA_W/bin:/usr/bin:/bin" \
        sh -c '
        . "$2"
        dev_home_sane() { return 0; }
        ui_detail() { echo "detail: $*"; }
        ui_success() { echo "success: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_THA_W/theme-arm.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if printf '%s\n' "$_THA_LEAFD_OUT" | grep -qF "error: staged_write: destination '$_THA_W/leafd/home/.config/opencode/tui.json' is a directory" &&
    test -L "$_THA_W/leafd/home/.config/opencode/tui.json" &&
    test -f "$_THA_W/leafd-victim/inside.md" &&
    printf '%s\n' "$_THA_LEAFD_OUT" | grep -qF 'themes dir ownership was NOT applied' &&
    ! grep -q 'SUDO: chown -h' "$_THA_W/leafd.log" &&
    [ -z "$(grep '^SUDO: chmod ' "$_THA_W/leafd.log" | grep -v '\.opk-stage\.')" ] &&
    test -f "$_THA_W/leafd/home/.config/opencode/themes/opencode-danger.json"; then
    pass "install danger theme: a leaf swapped for a link-to-dir is refused by staged_write and trips the re-walk (#1018 W2, #1026 S1)"
else
    fail "install theme leaf-dir arm (out=$_THA_LEAFD_OUT log=$(cat "$_THA_W/leafd.log" 2>/dev/null)) (#1018 W2, #1026 S1)"
fi
_THA_OK_OUT=$(
    DEV_HOME="$_THA_W/dev" DEFAULT_USER=devuser OPENCODE_GROUP=ocgrp \
        DEFAULT_TUI_CONF="$_THA_W/home/.config/opencode/tui.json" \
        DEFAULT_THEME_DIR="$_THA_W/home/.config/opencode/themes" \
        LIBDIR="$_THA_W/lib" SW_STAGE_DIR="$_THA_W/stage" \
        _THA_LOG="$_THA_W/ok.log" PATH="$_THA_W/bin:/usr/bin:/bin" \
        sh -c '
        . "$2"
        dev_home_sane() { return 0; }
        ui_detail() { echo "detail: $*"; }
        ui_success() { echo "success: $*"; }
        log() { echo "log: $*"; }
        . "$1"
    ' _ "$_THA_W/theme-arm.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if ! grep -qF 'chown -h -R' "$_THA_W/ok.log" &&
    grep -qF "SUDO: chown -h devuser:ocgrp -- $_THA_W/home/.config/opencode/themes" "$_THA_W/ok.log" &&
    grep -qF "SUDO: chown -h devuser:ocgrp -- $_THA_W/home/.config/opencode/tui.json" "$_THA_W/ok.log" &&
    [ -n "$(grep '^SUDO: chmod 664 ' "$_THA_W/ok.log" | grep -v '\.opk-stage\.')" ] &&
    printf '%s\n' "$_THA_OK_OUT" | grep -qF 'success: danger theme installed for devuser' &&
    ! printf '%s\n' "$_THA_OK_OUT" | grep -qF 'exec-time re-walk tripped' &&
    [ -n "$(grep '^SUDO: mv ' "$_THA_W/ok.log")" ] &&
    [ -z "$(grep 'SUDO: cp ' "$_THA_W/ok.log" | grep -F "$_THA_W/home")" ]; then
    pass "install danger theme control: targeted chown -h -- legs (no -R recursion, #995 W9) + chmod fire, installed row; destinations only ever touched by mv (#1018 W2, #1026 S1)"
else
    fail "install theme happy path broken by the re-walk (out=$_THA_OK_OUT log=$(cat "$_THA_W/ok.log" 2>/dev/null)) (#1018 W2, #1026 S1)"
fi
_tha_chown_n=$(grep '^SUDO: chown ' "$_THA_W/ok.log" | grep -vc '\.opk-stage\.' || true)
_tha_chown_hn=$(grep -cE '^SUDO: chown -h .+ -- ' "$_THA_W/ok.log" || true)
if [ "${_tha_chown_n:-0}" -ge 2 ] && [ "${_tha_chown_n:-0}" = "${_tha_chown_hn:-0}" ]; then
    pass "install danger theme: every non-stage chown the block issues carries -h and -- (A6 class, #1018 W2)"
else
    fail "install theme chowns must all carry -h -- (${_tha_chown_hn:-0} guarded of ${_tha_chown_n:-0}) (#1018 W2)"
fi

# The trip row's display twin (issue #1295, the #1165 S4 rider): the row
# renders the sanitized DEFAULT_THEME_DIR over a control-byte path. The
# ESC byte sits in a REAL scratch themes path (the #1068 a A1 doctrine —
# the row exercises real path handling), the trip arm fires via the
# always-trip walker stub, and the assert demands the '?'-mapped
# fragment + the raw byte's absence from the ui capture. log() stays
# silent: the log row renders the raw path by design (the log() channel
# scrub guards it, #1076 pr 1), so a raw-echo log stub would poison the
# absence leg. Arm + row pins follow the drive (a whole-hunk revert reds
# them; the #1066 a A11 shape).
_THA_ESC_SCRUB="$_THA_W/ho?esc/.config/opencode/themes"
_THA_TRIP_ESC_OUT=$(
    DEV_HOME="$_THA_W/dev" DEFAULT_USER=devuser OPENCODE_GROUP=ocgrp \
        DEFAULT_TUI_CONF="$_THA_W/ho$(printf '\033')esc/.config/opencode/tui.json" \
        DEFAULT_THEME_DIR="$_THA_W/ho$(printf '\033')esc/.config/opencode/themes" \
        LIBDIR="$_THA_W/lib" SW_STAGE_DIR="$_THA_W/stage" \
        _THA_LOG="$_THA_W/esc-trip.log" PATH="$_THA_W/bin:/usr/bin:/bin" \
        sh -c '
        . "$2"
        dev_home_sane() { return 1; }
        ui_detail() { echo "detail: $*"; }
        ui_success() { echo "success: $*"; }
        log() { :; }
        . "$1"
    ' _ "$_THA_W/theme-arm.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if grep -qF 'SUDO: mv ' "$_THA_W/esc-trip.log" &&
    printf '%s\n' "$_THA_TRIP_ESC_OUT" | grep -qF 'detail: a chain component' &&
    printf '%s\n' "$_THA_TRIP_ESC_OUT" | grep -qF "normalize $_THA_ESC_SCRUB" &&
    ! printf '%s\n' "$_THA_TRIP_ESC_OUT" | grep -q "$(printf '\033')"; then
    pass "install theme re-walk trip row: control-byte themes dir renders the display copy (issue #1295)"
else
    fail "install theme re-walk trip row scrub leg failed (out=$_THA_TRIP_ESC_OUT) (issue #1295)"
fi
check_live "install arms the theme re-walk trip row with a display twin (issue #1295)" \
    "$LIB" -qF '_theme_dir_disp="$(printf'
check_live "install theme re-walk trip row renders the theme-dir twin (issue #1295)" \
    "$LIB" -qF 're-run the install to normalize $_theme_dir_disp (the symlink must go first)'

# W3 (migration top/parent legs): the acts sit behind a THIRD exec-time
# recheck — the dir walk lands g+rwxs on the top dir itself, from then
# the agent can swap it. Trip on walk 4 (entry, pre-copy and post-copy
# rechecks pass): the walks + chown -R ran, the chmod/parent acts and
# the move-mode source removal did not; the source stays the recovery.
_O372W3_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=m sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        _ahs_calls=0
        agent_home_sane() {
            _ahs_calls=$((_ahs_calls + 1))
            [ "$_ahs_calls" -ge 4 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372W3_OUT" | grep -qF 'SUDO: cp -a' &&
    printf '%s\n' "$_O372W3_OUT" | grep -qF 'SUDO: chown -h -R' &&
    printf '%s\n' "$_O372W3_OUT" | grep -qF 'SUDO: find' &&
    ! printf '%s\n' "$_O372W3_OUT" | grep -q 'SUDO: chmod' &&
    ! printf '%s\n' "$_O372W3_OUT" | grep -q 'SUDO: rm -rf' &&
    printf '%s\n' "$_O372W3_OUT" | grep -qF 'warn: agent resources copied but the top-dir/parent baseline was NOT applied:' &&
    printf '%s\n' "$_O372W3_OUT" | grep -qF 'the original at' &&
    ! printf '%s\n' "$_O372W3_OUT" | grep -qF 'success: agent resources' &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "third recheck trips before the top/parent acts: no chmod/parent act, rm skipped, source kept (#1018 W3)"
else
    fail "migration top/parent recheck trip arm (out=$_O372W3_OUT) (#1018 W3)"
fi
# W3 control over the PARENT-bearing entry (.claude/skills): the
# top-dir and parent acts fire, and the A6 class holds across both
# chowns (the -R leg and the parent leg).
mkdir -p "$_O372W/dev/.claude/skills/skill-b"
printf 'skill body\n' >"$_O372W/dev/.claude/skills/skill-b/SKILL.md"
_O372W3C_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc OPENCODE_GROUP=ocgrp PATH="/usr/bin:/bin" _opk_ag=c sh -c '
        . "$1"
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .claude/skills
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O372W3C_OUT" | grep -qF 'SUDO: chown -h -R oc:ocgrp -- /home/oc/.claude/skills' &&
    printf '%s\n' "$_O372W3C_OUT" | grep -qF 'SUDO: chown -h oc:ocgrp -- /home/oc/.claude' &&
    printf '%s\n' "$_O372W3C_OUT" | grep -qF 'SUDO: chmod 2775 /home/oc/.claude/skills' &&
    printf '%s\n' "$_O372W3C_OUT" | grep -qF 'SUDO: chmod 2775 /home/oc/.claude' &&
    printf '%s\n' "$_O372W3C_OUT" | grep -qF 'success: agent resources COPIED: '; then
    pass "migration control: top-dir + parent acts fire with -h -- (control, #1018 W3)"
else
    fail "migration parent-bearing happy path broken (out=$_O372W3C_OUT) (#1018 W3)"
fi
_w3_chown_n=$(printf '%s\n' "$_O372W3C_OUT" | grep -c '^SUDO: chown ' || true)
_w3_chown_hn=$(printf '%s\n' "$_O372W3C_OUT" | grep -cE '^SUDO: chown -h .+ -- ' || true)
if [ "${_w3_chown_n:-0}" -ge 2 ] && [ "${_w3_chown_n:-0}" = "${_w3_chown_hn:-0}" ]; then
    pass "migration: every chown the helper issues carries -h and -- (A6 class, #1018 W3)"
else
    fail "migration chowns must all carry -h -- (${_w3_chown_hn:-0} guarded of ${_w3_chown_n:-0}) (#1018 W3)"
fi

# --- issue #1026 S2: the migration's dev-side SOURCE operand -------------
# cp -a "$_opk_src/." dereferences a linked source dir ([ -d ] and
# ls -A follow links too), and every pre-existing recheck walked only
# $_opk_dst's chain. Two gates close it, both driven here: the entry
# gate (before any check dereferences the path) and the exec-time
# source recheck immediately before the copy — the destination side's
# own idiom, mirrored onto the source operand. The real-link arm runs
# the REAL walker (staged-write.sh sourced) against a planted standing
# link; the control proves the real walker passes a clean chain.
_O1026E_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        agent_home_sane() { return 0; }
        dev_home_sane() { return 1; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O1026E_OUT" | grep -qF "warn: agent resources not migrated: the chain to $_O372W/dev/.agents contains a symlink" &&
    printf '%s\n' "$_O1026E_OUT" | grep -qF 'log: agents migration skipped: symlink in the chain to' &&
    ! printf '%s\n' "$_O1026E_OUT" | grep -q 'SUDO: mkdir' &&
    ! printf '%s\n' "$_O1026E_OUT" | grep -q 'SUDO: cp -a' &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "S2 entry gate trips before any dereference: no mkdir, no copy, loud skip, source untouched (#1026 S2)"
else
    fail "S2 source entry gate arm (out=$_O1026E_OUT) (#1026 S2)"
fi
_O1026R_OUT=$(
    DEV_HOME="$_O372W/dev" OPENCODE_USER=oc _opk_ag=c sh -c '
        . "$1"
        agent_home_sane() { return 0; }
        _dhs_calls=0
        dev_home_sane() {
            _dhs_calls=$((_dhs_calls + 1))
            [ "$_dhs_calls" -ge 2 ] && return 1
            return 0
        }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" 2>&1
)
if printf '%s\n' "$_O1026R_OUT" | grep -qF 'SUDO: mkdir -p /home/oc/.agents' &&
    ! printf '%s\n' "$_O1026R_OUT" | grep -q 'SUDO: cp -a' &&
    printf '%s\n' "$_O1026R_OUT" | grep -qF "warn: agent resources not migrated: the chain to $_O372W/dev/.agents turned into a symlink" &&
    printf '%s\n' "$_O1026R_OUT" | grep -qF 'before the copy' &&
    printf '%s\n' "$_O1026R_OUT" | grep -qF "log: agents migration skipped: exec-time source recheck tripped for $_O372W/dev/.agents" &&
    [ -f "$_O372W/dev/.agents/skill-a/SKILL.md" ]; then
    pass "S2 exec-time source recheck trips between mkdir and cp: no copy, loud skip (#1026 S2)"
else
    fail "S2 source recheck arm (out=$_O1026R_OUT) (#1026 S2)"
fi
mkdir -p "$_O372W/dev3/private/sub"
printf 'secret\n' >"$_O372W/dev3/private/sub/data.txt"
ln -s "$_O372W/dev3/private" "$_O372W/dev3/.agents"
_O1026L_OUT=$(
    DEV_HOME="$_O372W/dev3" OPENCODE_USER=oc _opk_ag=c OPK_AGENT_HOME="$_O372W/agent-home" \
        sh -c '
                . "$2"
. "$1"
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if printf '%s\n' "$_O1026L_OUT" | grep -qF 'is a symlink inside the developer home' &&
    printf '%s\n' "$_O1026L_OUT" | grep -qF "warn: agent resources not migrated: the chain to $_O372W/dev3/.agents contains a symlink" &&
    ! printf '%s\n' "$_O1026L_OUT" | grep -q 'SUDO: mkdir' &&
    ! printf '%s\n' "$_O1026L_OUT" | grep -q 'SUDO: cp -a' &&
    test -L "$_O372W/dev3/.agents" &&
    test -f "$_O372W/dev3/private/sub/data.txt"; then
    pass "S2 real walker: a standing link at the dev-side source skips the migration loud, the link and its target stay untouched (#1026 S2)"
else
    fail "S2 real-link arm (out=$_O1026L_OUT) (#1026 S2)"
fi
mkdir -p "$_O372W/dev4/.agents/skill-c"
printf 'body\n' >"$_O372W/dev4/.agents/skill-c/SKILL.md"
_O1026LC_OUT=$(
    DEV_HOME="$_O372W/dev4" OPENCODE_USER=oc _opk_ag=c OPK_AGENT_HOME="$_O372W/agent-home" \
        sh -c '
                . "$2"
. "$1"
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_info() { :; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        _opk_migrate_one .agents
    ' _ "$_O372W/migrate-one.sh" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh" 2>&1
)
if printf '%s\n' "$_O1026LC_OUT" | grep -qF 'SUDO: cp -a' &&
    printf '%s\n' "$_O1026LC_OUT" | grep -qF 'success: agent resources COPIED: ' &&
    ! printf '%s\n' "$_O1026LC_OUT" | grep -qF 'contains a symlink'; then
    pass "S2 real-walker control: a clean dev-side chain copies as before (#1026 S2)"
else
    fail "S2 real-walker control arm (out=$_O1026LC_OUT) (#1026 S2)"
fi

# --- issue #1167: the mkcert CA reuse's dev-side SOURCE operand ------------------
# The reuse arm selected the developer CAROOT with a bare `[ -f ]`
# (follows a standing link) and copied both CA files through
# staged_write — whose staging cp READS the source as root — then
# handed them to the agent: while a whole-home row's baseline stands
# (#960; refused since #1210) a planted leaf link disclosed any
# dev-side file cross-UID, no race needed. The fix is the #1026 S2
# family twin in two legs, both driven here against the REAL walker:
# the entry gate BEFORE the dereferencing `[ -f ]` (the extracted
# selection block) and the exec-time recheck immediately before the
# copy (extracted the same way) — plus the fail-closed stub arm and
# clean-chain controls (a false trip would silently end all CA reuse).
_MKC_W="$(work_new)"
mkdir -p "$_MKC_W/dev/.local/share/mkcert" "$_MKC_W/victim"
printf 'victim-ca\n' >"$_MKC_W/victim/rootCA.pem"
ln -s "$_MKC_W/victim/rootCA.pem" "$_MKC_W/dev/.local/share/mkcert/rootCA.pem"
sed -n '/if \[ -z "\$src" \] && \[ -n "\$DEFAULT_USER" \]; then/,/^            fi$/p' "$LIB" |
    sed 's/^            //' >"$_MKC_W/select.sh"
sed -n '/^            # Exec-time SOURCE recheck (issue #1167/,/^            fi$/p' "$LIB" |
    sed 's/^            //' >"$_MKC_W/recheck.sh"
_MKC_SW="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh"
# Planted leaf link (the round-1 probe shape): the real walker trips,
# the skip rows print, the source stays unset — and the link plus its
# target are untouched (nothing was read or replaced).
_MKC_E_OUT=$(
    DEV_HOME="$_MKC_W/dev" DEFAULT_USER=dev sh -c '
        . "$2"
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        src=""
        src_label=""
        . "$1"
        printf "SRC=[%s]\n" "$src"
    ' _ "$_MKC_W/select.sh" "$_MKC_SW" 2>&1
)
if printf '%s\n' "$_MKC_E_OUT" | grep -qF 'warn: mkcert: the chain to the developer CA contains a symlink' &&
    printf '%s\n' "$_MKC_E_OUT" | grep -qF 'log: mkcert CA reuse skipped: symlink in the chain to' &&
    printf '%s\n' "$_MKC_E_OUT" | grep -qF 'is a symlink inside the developer home' &&
    printf '%s\n' "$_MKC_E_OUT" | grep -qF 'SRC=[]' &&
    test -L "$_MKC_W/dev/.local/share/mkcert/rootCA.pem" &&
    test -f "$_MKC_W/victim/rootCA.pem"; then
    pass "entry gate trips over a planted leaf link: no reuse, loud skip, link and target untouched (#1167)"
else
    fail "planted-link selection arm (out=$_MKC_E_OUT) (#1167)"
fi
# Clean chain control: the gate must not false-trip — the developer CA
# is still selected for reuse.
mkdir -p "$_MKC_W/dev2/.local/share/mkcert"
printf 'ca\n' >"$_MKC_W/dev2/.local/share/mkcert/rootCA.pem"
printf 'key\n' >"$_MKC_W/dev2/.local/share/mkcert/rootCA-key.pem"
_MKC_C_OUT=$(
    DEV_HOME="$_MKC_W/dev2" DEFAULT_USER=dev sh -c '
        . "$2"
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        src=""
        src_label=""
        . "$1"
        printf "SRC=[%s]\n" "$src"
    ' _ "$_MKC_W/select.sh" "$_MKC_SW" 2>&1
)
_mkc_sel="$(printf '%s\n' "$_MKC_C_OUT" | sed -n 's/^SRC=\[\(.*\)\]$/\1/p')"
if [ "$_mkc_sel" = "$_MKC_W/dev2/.local/share/mkcert" ] &&
    ! printf '%s\n' "$_MKC_C_OUT" | grep -qF 'contains a symlink'; then
    pass "control: a clean developer CA chain is still selected for reuse (#1167)"
else
    fail "clean-chain selection control (out=$_MKC_C_OUT) (#1167)"
fi
# Fail-closed arm: an unavailable gate (the install.sh stub shape)
# skips the reuse too — never falls through to the bare [ -f ].
_MKC_F_OUT=$(
    DEV_HOME="$_MKC_W/dev2" DEFAULT_USER=dev sh -c '
        . "$2"
        dev_home_sane() { return 1; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        src=""
        src_label=""
        . "$1"
        printf "SRC=[%s]\n" "$src"
    ' _ "$_MKC_W/select.sh" "$_MKC_SW" 2>&1
)
if printf '%s\n' "$_MKC_F_OUT" | grep -qF 'warn: mkcert: the chain to the developer CA contains a symlink' &&
    printf '%s\n' "$_MKC_F_OUT" | grep -qF 'gate was unavailable' &&
    printf '%s\n' "$_MKC_F_OUT" | grep -qF 'SRC=[]'; then
    pass "fail-closed: an unavailable home-sane gate skips the developer CA reuse (#1167)"
else
    fail "fail-closed selection arm (out=$_MKC_F_OUT) (#1167)"
fi
# Exec-time recheck: a link swapped in AFTER the selection (the
# gate-to-copy window) must clear the source before the copy arm runs.
ln -sf "$_MKC_W/victim/rootCA.pem" "$_MKC_W/dev2/.local/share/mkcert/rootCA-key.pem"
_MKC_R_OUT=$(
    DEV_HOME="$_MKC_W/dev2" MKC_CA="$_MKC_W/dev2/.local/share/mkcert" sh -c '
        . "$2"
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        src="$MKC_CA"
        . "$1"
        printf "SRC=[%s]\n" "$src"
    ' _ "$_MKC_W/recheck.sh" "$_MKC_SW" 2>&1
)
if printf '%s\n' "$_MKC_R_OUT" | grep -qF 'warn: mkcert: the chain to the developer CA turned into a symlink before the copy' &&
    printf '%s\n' "$_MKC_R_OUT" | grep -qF 'log: mkcert CA reuse skipped: exec-time source recheck tripped' &&
    printf '%s\n' "$_MKC_R_OUT" | grep -qF 'is a symlink inside the developer home' &&
    printf '%s\n' "$_MKC_R_OUT" | grep -qF 'SRC=[]' &&
    ! printf '%s\n' "$_MKC_R_OUT" | grep -qF 'not a regular file'; then
    pass "exec-time source recheck trips after a post-selection link swap: source cleared, loud skip, no second (regularity) row pair — single-ness rides the single-pass drive (#1167; #1259 a F1, #1259 b Q1)"
else
    fail "exec-time recheck arm (out=$_MKC_R_OUT) (#1167)"
fi
# Recheck control: over a clean chain the source survives the recheck
# (the copy arm below keys on [ -n "$src" ]).
mkdir -p "$_MKC_W/dev3/.local/share/mkcert"
printf 'ca\n' >"$_MKC_W/dev3/.local/share/mkcert/rootCA.pem"
printf 'key\n' >"$_MKC_W/dev3/.local/share/mkcert/rootCA-key.pem"
_MKC_RC_OUT=$(
    DEV_HOME="$_MKC_W/dev3" MKC_CA="$_MKC_W/dev3/.local/share/mkcert" sh -c '
        . "$2"
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        src="$MKC_CA"
        . "$1"
        printf "SRC=[%s]\n" "$src"
    ' _ "$_MKC_W/recheck.sh" "$_MKC_SW" 2>&1
)
_mkc_rc="$(printf '%s\n' "$_MKC_RC_OUT" | sed -n 's/^SRC=\[\(.*\)\]$/\1/p')"
if [ "$_mkc_rc" = "$_MKC_W/dev3/.local/share/mkcert" ] &&
    ! printf '%s\n' "$_MKC_RC_OUT" | grep -qF 'turned into a symlink'; then
    pass "recheck control: a clean chain survives the exec-time recheck (#1167)"
else
    fail "exec-time recheck control (out=$_MKC_RC_OUT) (#1167)"
fi
# #1180 regularity arm: a regular→FIFO swap on a CA file between the
# selection and the copy — the chain walk passes it (file-type-blind),
# the regularity leg clears the source loud. The drive stats only (the
# walk and the [ ! -f ] legs never open the path — nothing here can
# block); the hang point is the staged_write cp — the copy path is
# e2e-covered, the FIFO hang itself has no e2e arm (#1259 a F9). The
# rc capture rides the capture-before-branch idiom (rc into a variable
# before the if — never $? inside an if, the fail-loud sweeps' rule).
rm -f "${_MKC_W:?}/dev3/.local/share/mkcert/rootCA-key.pem"
mkfifo "${_MKC_W:?}/dev3/.local/share/mkcert/rootCA-key.pem"
_mkc_fifo_rc=0
_MKC_FIFO_OUT="$(DEV_HOME="$_MKC_W/dev3" MKC_CA="$_MKC_W/dev3/.local/share/mkcert" timeout 10 sh -c '
    . "$2"
    ui_warn() { echo "warn: $*"; }
    log() { echo "log: $*"; }
    src="$MKC_CA"
    . "$1"
    printf "SRC=[%s]\n" "$src"
' _ "$_MKC_W/recheck.sh" "$_MKC_SW" 2>&1)" || _mkc_fifo_rc=$?
if [ "$_mkc_fifo_rc" -eq 0 ] &&
    printf '%s\n' "$_MKC_FIFO_OUT" | grep -qF 'warn: mkcert: a developer CA file is not a regular file before the copy' &&
    printf '%s\n' "$_MKC_FIFO_OUT" | grep -qF 'log: mkcert CA reuse skipped: exec-time regularity recheck tripped' &&
    printf '%s\n' "$_MKC_FIFO_OUT" | grep -qF 'SRC=[]'; then
    pass "exec-time regularity recheck trips after a FIFO swap: source cleared, loud skip (#1180)"
else
    fail "exec-time regularity recheck arm (rc=$_mkc_fifo_rc out=$_MKC_FIFO_OUT) (#1180)"
fi

# --- #1217: the CA-leaf gate — a standing link in the chain to the CA leaf ---
# The classification read ([ ! -f ] on $caroot/rootCA.pem) follows links: a
# planted leaf link (or a linked parent) whose target carries a rootCA.pem
# silently skipped the WHOLE provisioning block (no else arm). Extraction
# drive: the classification head (the leaf-walk arm WITH its rows, the
# provisioning elif header), the REAL walker over an agent-home scratch,
# print markers standing in for the provisioning body and the implicit
# else. Trip arm: the gate's own rows render, neither marker prints, link
# and target stay untouched. Controls: a clean home still reaches the
# provisioning arm and a regular CA still falls to the implicit else (a
# false trip would end CA provisioning entirely).
_mkc_lf="$(work_new)"
mkdir -p "$_mkc_lf/home/oc/.local/share/mkcert" "$_mkc_lf/victim"
printf 'victim-ca\n' >"$_mkc_lf/victim/rootCA.pem"
ln -s "$_mkc_lf/victim/rootCA.pem" "$_mkc_lf/home/oc/.local/share/mkcert/rootCA.pem"
sed -n '/^    if ! agent_home_sane "\$OPENCODE_USER" "\$caroot\/rootCA.pem"; then$/,/^    elif \[ ! -f "\$caroot\/rootCA.pem" \]; then$/p' "$LIB" |
    sed 's/^    //' >"$_mkc_lf/leaf.sh"
_mkc_lf_run() {
    {
        printf 'ui_warn() { echo "warn: $*"; }\nlog() { echo "log: $*"; }\n'
        printf '. "%s"\n' "$_MKC_SW"
        printf 'caroot="%s/oc/.local/share/mkcert"\n_caroot_disp="$caroot"\n' "$1"
        cat "$_mkc_lf/leaf.sh"
        printf 'printf "ELIF-PROVISION\\n"\nelse\nprintf "ELSE-CA-EXISTS\\n"\nfi\n'
    } >"$_mkc_lf/drive.sh"
    OPK_AGENT_HOME="$1" OPENCODE_USER=oc sh "$_mkc_lf/drive.sh" 2>&1 || true
}
_mkc_lf_out="$(_mkc_lf_run "$_mkc_lf/home")"
if printf '%s\n' "$_mkc_lf_out" |
    grep -qF 'warn: mkcert: the chain to the CA at ' &&
    printf '%s\n' "$_mkc_lf_out" | grep -qF 'contains a symlink — CA provisioning' &&
    printf '%s\n' "$_mkc_lf_out" | grep -qF 'log: mkcert CA provisioning skipped: symlink in the chain to' &&
    ! printf '%s\n' "$_mkc_lf_out" | grep -q 'ELIF-PROVISION' &&
    ! printf '%s\n' "$_mkc_lf_out" | grep -q 'ELSE-CA-EXISTS' &&
    test -L "$_mkc_lf/home/oc/.local/share/mkcert/rootCA.pem" &&
    [ "$(cat "$_mkc_lf/victim/rootCA.pem" 2>/dev/null)" = "victim-ca" ]; then
    pass "CA-leaf gate: planted rootCA.pem leaf link skips provisioning loud, target untouched (#1217)"
else
    fail "CA-leaf gate link arm (out=$_mkc_lf_out) (#1217)"
fi
mkdir -p "$_mkc_lf/home2/oc/.local/share/mkcert"
_mkc_lf_out="$(_mkc_lf_run "$_mkc_lf/home2")"
if printf '%s\n' "$_mkc_lf_out" | grep -q 'ELIF-PROVISION' &&
    ! printf '%s\n' "$_mkc_lf_out" | grep -q 'contains a symlink'; then
    pass "CA-leaf gate control: a clean home without a CA still reaches provisioning (#1217)"
else
    fail "CA-leaf gate clean control (out=$_mkc_lf_out) (#1217)"
fi
mkdir -p "$_mkc_lf/home3/oc/.local/share/mkcert"
printf 'ca\n' >"$_mkc_lf/home3/oc/.local/share/mkcert/rootCA.pem"
_mkc_lf_out="$(_mkc_lf_run "$_mkc_lf/home3")"
if printf '%s\n' "$_mkc_lf_out" | grep -q 'ELSE-CA-EXISTS' &&
    ! printf '%s\n' "$_mkc_lf_out" | grep -q 'contains a symlink'; then
    pass "CA-leaf gate control: a regular CA file still falls to the implicit else (#1217)"
else
    fail "CA-leaf gate regular-CA control (out=$_mkc_lf_out) (#1217)"
fi

# --- #257: install gates the xdg shim on the deployed binary's version ------------
# Execution against /usr/local/bin literals is not hermetic (sandbox
# policy) — the gate LOGIC is execution-pinned in test-deploy-lib.sh,
# the deployed behavior in e2e (2b). Here: the block consults the gate
# BEFORE the never-shadow deploy arm and logs the withhold cause.
if live_src "$LIB" | grep -qF 'if ! xdg_shim_needed_for "${_xdi_maj:-}" "$_xdi_trip"; then' &&
    live_src "$LIB" | grep -qF 'xdg-open shim skipped: opencode' &&
    live_src "$LIB" | grep -qF 'elif ! [ -e /usr/local/bin/xdg-open ] && ! [ -L /usr/local/bin/xdg-open ] &&' &&
    live_src "$LIB" | grep -qF '! xdg_open_real_exists; then'; then
    pass "install xdg block: version gate before the never-shadow arm, classification through the shared walker (#257, #995 W2)"
else
    fail "install must gate the shim deploy on xdg_shim_needed_for and classify through the shared walker (#257, #995 W2)"
fi
# Order pinned (#998): the version gate must precede the never-shadow
# elif — within one if/elif block the text order is syntax-forced, so
# the pin's teeth are the CROSS-block arms: the gate or the never-shadow
# arm re-homed into a different chain flips the -lt or drops an anchor.
# Missing anchor fails loud (#1192 a Q3).
_xdg_gate_ln=$(live_src "$LIB" |
    grep -nF 'if ! xdg_shim_needed_for "${_xdi_maj:-}" "$_xdi_trip"; then' |
    head -1 | cut -d: -f1) || true
_xdg_elif_ln=$(live_src "$LIB" |
    grep -nF 'elif ! [ -e /usr/local/bin/xdg-open ] && ! [ -L /usr/local/bin/xdg-open ] &&' |
    head -1 | cut -d: -f1) || true
if [ -n "$_xdg_gate_ln" ] && [ -n "$_xdg_elif_ln" ] && [ "$_xdg_gate_ln" -lt "$_xdg_elif_ln" ]; then
    pass "install xdg block: gate precedes the never-shadow arm (order: gate $_xdg_gate_ln < elif $_xdg_elif_ln)"
else
    fail "install xdg gate order violated (gate line: ${_xdg_gate_ln:-missing}, elif line: ${_xdg_elif_ln:-missing})"
fi

# --- LOWS-6 (#428 disposition): the re-configure ask stays default-y -------------
# The PR-#426 decline rationale, pinned so an accidental flip to n
# reddens: install.sh reaching this gate is an explicit invocation
# whose yes is the purpose; the prompt is INTERACTIVE-gated (the
# curl|bash path never sees it), the re-configure keeps user config,
# and "no" just points at sudo opk update and exits 0 — the conventions'
# carve-out (agent/conventions.md "Interactive prompts"). Comment-
# stripped grep for the default itself; the rationale comment must
# exist at the site too. The abort hint's sudo spelling is pinned
# alongside (#802 W2): the bare 'run: opk update' form was the last
# survivor of the pr-0800 hint-consistency class IN THIS FILE — not
# a tree-wide clean: bare spellings of root-requiring commands
# survive on other surfaces (status-core, git-heal-core,
# ddev-handover; deferred work order, pr-0809 round a). Update is
# root-requiring: a non-root follower of a bare hint cannot write
# the root-owned library.
# The '#428 disposition' grep below is deliberately UN-RIDDEN (#458,
# conventions.md "Source-counting pins"): it pins a COMMENT literal --
# the full-line strip rider would delete the very bytes the pin
# requires and make it unmatchable. The strip rider class protects
# against commented-out code still counting; here the comment IS the
# pinned construct, so the discrimination is inverted by design.
if live_src "$LIB" |
    grep -qF '"Re-configure the existing installation with install.sh?" "y"' &&
    live_src "$LIB" | grep -qF 'ui_info "Aborted — run: sudo opk update"' &&
    grep -qF '#428 disposition' "$LIB"; then
    pass "re-configure ask stays default-y, abort hint sudo form, disposition documented (#428, #802)"
else
    fail "re-configure ask default flipped, abort hint spelling drifted, or undocumented (#428, #802)"
fi

# --- #482 F17: install-side openchamber pin is atomic stage+mv ---------------------
# Mechanism pin (the #211 a F17 update-twin pin's shape, issue #482):
# recording stubs prove the content lands on a pid-suffixed temp, the
# temp is registered with the cleanup trap BEFORE staging (an abort
# during the tee strands nothing), and the live file flips via mv only
# — no write may target the final path directly.
_f17i_block="$(sed -n '/_oc_expected=/,/^        fi$/p' "$LIB")"
# (#902 a A2 re-anchor: the staging chain grew observed tee/chmod/mv arms —
# the old /sudo mv -f/ cut both stranded the trailing `||`/`then` and
# EXCLUDED the new else arms, so the failure path was unreachable in the
# extract. The cut now spans the whole divergent gate + chain (the #164
# OC164 extract shape over install-core): balanced, both arms included.)
if [ -n "$_f17i_block" ]; then
    pass "openchamber install block extractable (#482 F17)"
    _f17i_out=$(
        sh -c '
            _tmp_track() { echo "TRACK $1" >&2; }
            ui_success() { :; }
            ui_info() { :; }
            ui_warn() { :; }
            ui_detail() { :; }
            log() { :; }
            sudo() {
                case "$1" in
                    mkdir | chown | chmod) return 0 ;;
                    test) return 1 ;;
                    stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                        [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                        return 1 ;;
                    cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                        printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                    tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                    mv) shift; case "$1" in -*) shift ;; esac
                        printf "MV %s -> %s\n" "$1" "$2" ;;
                    *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
                esac
            }
            eval "$1"
        ' sh "$_f17i_block" 2>&1
    ) || true
    if printf '%s' "$_f17i_out" | grep -q 'TEE /etc/openchamber/policy.json.opk-new\.' &&
        printf '%s' "$_f17i_out" | grep -q 'MV /etc/openchamber/policy.json.opk-new\.[0-9]* -> /etc/openchamber/policy.json' &&
        ! printf '%s' "$_f17i_out" | grep -q 'TEE /etc/openchamber/policy.json$'; then
        pass "install.sh: content staged on temp, live file flips via mv (#482 F17)"
    else
        fail "install.sh: staged write + mv (out=$_f17i_out) (#482 F17)"
    fi
    # Failure path (#902 a A2): a failing stage aborts NAMED — the error
    # row fires, the run exits non-zero, no success row.
    _f17i_fail_rc=0
    _f17i_fail_out=$(
        sh -c '
            _tmp_track() { :; }
            ui_success() { :; }
            ui_info() { :; }
            ui_warn() { :; }
            ui_detail() { :; }
            sudo() {
                case "$1" in
                    mkdir | chown | chmod | mv | cat) return 0 ;;
                    test) return 1 ;;
                    stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                        [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                        return 1 ;;
                    tee) return 1 ;;
                    *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
                esac
            }
            eval "$1"
        ' sh "$_f17i_block" 2>&1
    ) || _f17i_fail_rc=$?
    if [ "$_f17i_fail_rc" -ne 0 ] &&
        printf '%s' "$_f17i_fail_out" | grep -qF 'openchamber policy pin staging failed' &&
        ! printf '%s' "$_f17i_fail_out" | grep -qF 'openchamber policy pin:'; then
        pass "install.sh: a failing stage aborts named, no success row (#902 a A2)"
    else
        fail "install.sh: staging failure must abort named (rc=$_f17i_fail_rc out=$_f17i_fail_out) (#902 a A2)"
    fi
    _f17i_trk=$(printf '%s\n' "$_f17i_out" | grep -n 'TRACK /etc/openchamber/policy.json.opk-new\.' | cut -d: -f1)
    _f17i_tee=$(printf '%s\n' "$_f17i_out" | grep -n 'TEE /etc/openchamber/policy.json.opk-new\.' | cut -d: -f1)
    if [ -n "$_f17i_trk" ] && [ -n "$_f17i_tee" ] && [ "$_f17i_trk" -lt "$_f17i_tee" ]; then
        pass "install.sh: temp registered with the trap BEFORE staging (#482 F17, #211 c W3 order)"
    else
        fail "install.sh: temp registration before staging (trk=${_f17i_trk:-none} tee=${_f17i_tee:-none}) (#482 F17)"
    fi
    # The chown || true is the block's one fail-soft leg (the update
    # twin's shape — the tee already created the file root-owned, the
    # chown is belt): L1 — the failure path EXECUTED, the flip must
    # still happen.
    _f17i_out2=$(
        sh -c '
            _tmp_track() { echo "TRACK $1" >&2; }
            ui_success() { :; }
            ui_info() { :; }
            ui_warn() { :; }
            ui_detail() { :; }
            log() { :; }
            sudo() {
                case "$1" in
                    mkdir | chmod) return 0 ;;
                    chown) return 1 ;;
                    test) return 1 ;;
                    stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                        [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                        return 1 ;;
                    cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                        printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                    tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                    mv) shift; case "$1" in -*) shift ;; esac
                        printf "MV %s -> %s\n" "$1" "$2" ;;
                    *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
                esac
            }
            eval "$1"
        ' sh "$_f17i_block" 2>&1
    ) || true
    if printf '%s' "$_f17i_out2" | grep -q 'MV /etc/openchamber/policy.json.opk-new\.[0-9]* -> /etc/openchamber/policy.json'; then
        pass "install.sh: chown failure does not block the flip (#482 F17 fail-soft arm)"
    else
        fail "install.sh: chown fail-soft arm must still flip (out=$_f17i_out2) (#482 F17)"
    fi
    # W2 (#1035): a DIRECTORY swapped onto the policy.json name refuses
    # loud BEFORE staging — GNU mv relocates the twin INSIDE the dir,
    # rc 0, the flip "succeeds" with no pin at the name and the failure
    # arm never fires. The stub's test answers rc 0 (the planted-dir
    # shape); the extract flows through the divergent gate (the cat
    # stub returns the kit-shaped bytes, so the != fails into the else
    # arm) and trips the new -d gate before the staging tee. No TEE/MV
    # row proves the ordering: the gate sits before every staging op.
    _f17i_dir_rc=0
    _f17i_dir_out=$(
        sh -c '
            _tmp_track() { echo "TRACK $1" >&2; }
            ui_success() { :; }
            ui_info() { :; }
            ui_warn() { :; }
            ui_detail() { :; }
            sudo() {
                case "$1" in
                    mkdir | chown | chmod) return 0 ;;
                    test) return 0 ;;
                    stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                        [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                        return 1 ;;
                    cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                        printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                    tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                    mv) shift; case "$1" in -*) shift ;; esac
                        printf "MV %s -> %s\n" "$1" "$2" ;;
                    *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
                esac
            }
            eval "$1"
        ' sh "$_f17i_block" 2>&1
    ) || _f17i_dir_rc=$?
    if [ "$_f17i_dir_rc" -ne 0 ] &&
        printf '%s' "$_f17i_dir_out" | grep -qF '/etc/openchamber/policy.json is a directory — cannot write the pin' &&
        ! printf '%s' "$_f17i_dir_out" | grep -q 'TEE /etc/openchamber/policy.json' &&
        ! printf '%s' "$_f17i_dir_out" | grep -q 'TRACK /etc/openchamber/policy.json'; then
        pass "install.sh: a directory at the policy.json name refuses loud before staging (#1035 W2)"
    else
        fail "install.sh: planted-directory gate (rc=$_f17i_dir_rc out=$_f17i_dir_out) (#1035 W2)"
    fi
else
    fail "openchamber install block extractable (#482 F17)"
fi

# --- issue #933 S4: the staging-dir ownership gate at the install arm ----
# Foreign-owned /etc/openchamber (a third-party deployment's service
# account dir): stat answers a non-root uid — the pin is SKIPPED loud
# before staging (no TEE/TRACK rows), the extract returns rc 0 (the
# install continues past the skip, the divergence-gate direction).
_f17i_own_rc=0
_f17i_own_out=$(
    sh -c '
        _tmp_track() { echo "TRACK $1" >&2; }
        ui_success() { :; }
        ui_info() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { echo "detail: $*"; }
        log() { echo "log: $*"; }
        sudo() {
            case "$1" in
                mkdir | chown | chmod) return 0 ;;
                test) return 1 ;;
                stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 33 && return 0
                    [ "$1" = -c ] && [ "$2" = "%a" ] && echo 755 && return 0
                    return 1 ;;
                cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                    printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                mv) shift; case "$1" in -*) shift ;; esac
                    printf "MV %s -> %s\n" "$1" "$2" ;;
                *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
            esac
        }
        eval "$1"
    ' sh "$_f17i_block" 2>&1
) || _f17i_own_rc=$?
if [ "$_f17i_own_rc" -eq 0 ] &&
    printf '%s' "$_f17i_own_out" | grep -qF 'openchamber policy pin NOT applied: /etc/openchamber is not root-owned or allows non-root writes, or could not be probed — the kit does not stage there' &&
    printf '%s' "$_f17i_own_out" | grep -qF 'detail: adopt it: sudo chown root:root /etc/openchamber && sudo chmod go-w /etc/openchamber, then re-run install' &&
    printf '%s' "$_f17i_own_out" | grep -qF 'log: openchamber policy pin SKIPPED: staging dir not root-secure or not assessable' &&
    ! printf '%s' "$_f17i_own_out" | grep -q 'TEE' &&
    ! printf '%s' "$_f17i_own_out" | grep -q 'TRACK'; then
    pass "install.sh: a non-root-owned staging dir skips the pin loud before staging (#933 S4)"
else
    fail "install.sh: ownership gate arm (rc=$_f17i_own_rc out=$_f17i_own_out) (#933 S4)"
fi

# Mode-gap leg (pr-01110 a F1): a ROOT-owned but group/world-writable
# staging dir (mode 1777) must refuse like the owner gap — the stat stub
# answers %u=0 / %a=1777, the ownership arm fires on the mode bits, no
# TEE/TRACK row.
_f17i_mode_rc=0
_f17i_mode_out=$(
    sh -c '
        _tmp_track() { echo "TRACK $1" >&2; }
        ui_success() { :; }
        ui_info() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        sudo() {
            case "$1" in
                mkdir | chown | chmod) return 0 ;;
                test) return 1 ;;
                stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 0 && return 0
                    [ "$1" = -c ] && [ "$2" = "%a" ] && echo 1777 && return 0
                    return 1 ;;
                cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                    printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                mv) shift; case "$1" in -*) shift ;; esac
                    printf "MV %s -> %s\n" "$1" "$2" ;;
                *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
            esac
        }
        eval "$1"
    ' sh "$_f17i_block" 2>&1
) || _f17i_mode_rc=$?
if [ "$_f17i_mode_rc" -eq 0 ] &&
    printf '%s' "$_f17i_mode_out" | grep -qF 'openchamber policy pin NOT applied: /etc/openchamber is not root-owned or allows non-root writes, or could not be probed — the kit does not stage there' &&
    ! printf '%s' "$_f17i_mode_out" | grep -q 'TEE' &&
    ! printf '%s' "$_f17i_mode_out" | grep -q 'TRACK'; then
    pass "install.sh: a root-owned group/world-writable staging dir skips the pin too (pr-01110 a F1)"
else
    fail "install.sh: mode-gap arm (rc=$_f17i_mode_rc out=$_f17i_mode_out) (pr-01110 a F1)"
fi

# Pin-coherence leg (pr-01110 a F6): the wrapper claim was skipped
# (kit_link_owned stubbed to rc 1) — the pin arm skips loud instead of
# writing a pin that names the kit wrapper while pointing at the foreign
# binary. The extract defaults _oc_wrapper_claimed to 1 (unclaimed
# drives stay on the write path), so the leg exports the skip explicitly.
_f17i_wrc_rc=0
_f17i_wrc_out=$(
    sh -c '
        _tmp_track() { echo "TRACK $1" >&2; }
        ui_success() { :; }
        ui_info() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { echo "detail: $*"; }
        log() { echo "log: $*"; }
        _oc_wrapper_claimed=0
        export _oc_wrapper_claimed
        sudo() {
            case "$1" in
                mkdir | chown | chmod) return 0 ;;
                test) return 1 ;;
                stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 0 && return 0
                    [ "$1" = -c ] && [ "$2" = "%a" ] && echo 755 && return 0
                    return 1 ;;
                cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                    printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
                tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                mv) shift; case "$1" in -*) shift ;; esac
                    printf "MV %s -> %s\n" "$1" "$2" ;;
                *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
            esac
        }
        eval "$1"
    ' sh "$_f17i_block" 2>&1
) || _f17i_wrc_rc=$?
if [ "$_f17i_wrc_rc" -eq 0 ] &&
    printf '%s' "$_f17i_wrc_out" | grep -qF 'openchamber policy pin NOT applied: the wrapper claim above was skipped (foreign file at the name, or the ownership gate was unavailable)' &&
    ! printf '%s' "$_f17i_wrc_out" | grep -q 'TEE' &&
    ! printf '%s' "$_f17i_wrc_out" | grep -q 'TRACK'; then
    pass "install.sh: a skipped wrapper claim skips the pin loud (pr-01110 a F6)"
else
    fail "install.sh: pin-coherence arm (rc=$_f17i_wrc_rc out=$_f17i_wrc_out) (pr-01110 a F6)"
fi

# --- issue #933 S1: install claims the /usr/local/bin names only when owned --
# The three claim sites driven through the extracted block, with
# kit_link_owned stubbed both ways (its behavioral pins live in
# test-secure-binary.sh): owned -> the ln/rm fires; foreign -> the loud
# skip rows and NO sudo call.
_cli_block="$(sed -n '/^    # Symlink: \/usr\/local\/bin\/opencode -> the wrapper/,/^    # OpenChamber policy pin/p' "$LIB")"
if [ -n "$_cli_block" ]; then
    pass "install cli-claims block extractable (#933 S1)"
    _cli_owned=$(
        sh -c '
            LIBDIR="/klo-ldir"
            _lib_disp="/klo-ldir"
            ui_success() { echo "success: $*"; }
            ui_warn() { echo "warn: $*"; }
            ui_detail() { :; }
            log() { echo "log: $*"; }
            sudo() { echo "SUDO: $*"; }
            kit_link_owned() { return 0; }
            eval "$1"
        ' sh "$_cli_block" 2>&1
    ) || true
    if printf '%s' "$_cli_owned" | grep -qF 'SUDO: ln -sf /klo-ldir/bin/opencode-as-opencode /usr/local/bin/opencode' &&
        printf '%s' "$_cli_owned" | grep -qF 'SUDO: rm -f /usr/local/bin/opencode-permissions-kit' &&
        printf '%s' "$_cli_owned" | grep -qF 'SUDO: ln -sf /klo-ldir/bin/opk /usr/local/bin/opk' &&
        [ "$(printf '%s' "$_cli_owned" | grep -c '^SUDO: ')" = 3 ]; then
        pass "install cli-claims: all three names claimed when owned (#933 S1)"
    else
        fail "install cli-claims claim arm (out=$_cli_owned) (#933 S1)"
    fi
    _cli_skip=$(
        sh -c '
            LIBDIR="/klo-ldir"
            _lib_disp="/klo-ldir"
            ui_success() { :; }
            ui_warn() { echo "warn: $*"; }
            ui_detail() { :; }
            log() { echo "log: $*"; }
            sudo() { echo "SUDO: $*"; }
            kit_link_owned() { return 1; }
            eval "$1"
        ' sh "$_cli_block" 2>&1
    ) || true
    if ! printf '%s' "$_cli_skip" | grep -q '^SUDO: ' &&
        printf '%s' "$_cli_skip" | grep -qF 'warn: wrapper NOT installed: /usr/local/bin/opencode is not kit-owned (or the ownership gate was unavailable) — left untouched' &&
        printf '%s' "$_cli_skip" | grep -qF 'warn: cli NOT installed: /usr/local/bin/opk is not kit-owned (or the ownership gate was unavailable) — left untouched' &&
        printf '%s' "$_cli_skip" | grep -qF 'warn: legacy cli name /usr/local/bin/opencode-permissions-kit is not kit-owned (or the ownership gate was unavailable) — left untouched'; then
        pass "install cli-claims: foreign names skip loud, no sudo call (#933 S1)"
    else
        fail "install cli-claims skip arm (out=$_cli_skip) (#933 S1)"
    fi
else
    fail "install cli-claims block extractable (#933 S1)"
fi
# Source pins: the claims route through the probe and the openchamber
# probe rides the write's authority (sudo, the #164 rule).
check_live "install claims bin names through kit_link_owned (#933 S1)" \
    "$LIB" -qF 'if kit_link_owned /usr/local/bin/opencode; then'
check_live "install probes the openchamber staging dir at the write's authority (#933 S4)" \
    "$LIB" -qF '_oc_dir_owner="$(sudo stat -c %u /etc/openchamber 2>/dev/null)" || _oc_dir_owner=""'
check_live "install mode compare zero-pads before the bitwise and (pr-01110 a F1)" \
    "$LIB" -qF '[ "$((0$_oc_dir_mode & 0022))" -ne 0 ]; then'
# The pinned literal lives inside a comment (the F3 enumeration amendment)
# — a comment-strip rider deletes the pinned bytes. Bare grep is the
# sanctioned shape (conventions.md "Source-counting pins").
check "install CONFDIR residual names the git-protection staging twins (pr-01110 a F3)" \
    grep -Fq 'install.conf staging twins' "$LIB" # rider-inversion (comment-literal pin)

# pr-01110 b B4: the F6 handoff depends on the ORDER inside
# do_deploy_phase — the wrapper claim (sets _oc_wrapper_claimed) must sit
# before the openchamber pin block (reads it). Line-number order over the
# live source via live_src (the strip keeps line count, NR stays true).
_kl_b4_claim="$(live_src "$LIB" | grep -n 'if kit_link_owned /usr/local/bin/opencode; then' | head -1 | cut -d: -f1)"
_kl_b4_pin="$(live_src "$LIB" | grep -n '_oc_expected=' | head -1 | cut -d: -f1)"
if [ -n "$_kl_b4_claim" ] && [ -n "$_kl_b4_pin" ] && [ "$_kl_b4_claim" -lt "$_kl_b4_pin" ]; then
    pass "install claims the wrapper before the openchamber pin block (pr-01110 b B4)"
else
    fail "install F6 order (claim=${_kl_b4_claim:-none} pin=${_kl_b4_pin:-none}) (pr-01110 b B4)"
fi
# pr-01110 b B11: the loud stub body and the availability guard in
# install.sh are the F4 fix constructs — pinned bytes (a revert to the
# silent stub reddens).
check_live "install.sh kit_link_owned stub answers loud (pr-01110 b B11)" \
    "$SCRIPT_DIR/../../files/install.sh" -Fq 'kit_link_owned unavailable (secure-binary.sh incomplete)'
check_live "install.sh guards kit_link_owned by availability (pr-01110 b B11)" \
    "$SCRIPT_DIR/../../files/install.sh" -Fq 'command -v kit_link_owned'
check_live "install.sh guards copy_binary_atomic by availability (pr-01110 c C8)" \
    "$SCRIPT_DIR/../../files/install.sh" -Fq 'command -v copy_binary_atomic'
check_live "install.sh guards copy_file_atomic by availability (pr-01110 c C8)" \
    "$SCRIPT_DIR/../../files/install.sh" -Fq 'command -v copy_file_atomic'

# --- #482 F44: install_deploy_library restores the pre-install tree ----------------
# The #376 B5 update-twin pin's shape (test-update-core.sh §18):
# lib_deploy stubbed to rc 1 after half-planting a new file (the mixed
# old/new state of the finding); real cp/mv on scratch. The helper must
# back the existing tree up, move the mixed tree aside, restore the
# pre-install copy and abort loud.
_F44W="$(work_new)"
mkdir -p "$_F44W/ldir" "$_F44W/backups/install-test"
printf 'old-lib\n' >"$_F44W/ldir/marker-old.txt"
_f44_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldir"
        BACKUP_DIR="$1/backups/install-test"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        lib_deploy() { echo "new-lib" >"$LIBDIR/planted-new.txt"; return 1; }
        . "$2"
        install_deploy_library
        echo "BAD: rc 0"
    ' _ "$_F44W" "$LIB" 2>&1
) || true
if printf '%s\n' "$_f44_out" | grep -qF 'warn: library deploy FAILED — previous library tree restored' &&
    printf '%s\n' "$_f44_out" | grep -qF 'error: library deploy failed — install aborted' &&
    ! printf '%s\n' "$_f44_out" | grep -q 'BAD: rc 0' &&
    [ -f "$_F44W/ldir/marker-old.txt" ] &&
    [ ! -f "$_F44W/ldir/planted-new.txt" ] &&
    [ -f "$_F44W/backups/install-test/lib/marker-old.txt" ] &&
    [ -f "$(find "$_F44W/backups/install-test" -maxdepth 1 -name 'lib-failed.*' -type d 2>/dev/null | head -1)/planted-new.txt" ]; then
    pass "failed lib_deploy: mixed tree moved aside, pre-install tree restored (#482 F44)"
else
    fail "failed lib_deploy must restore the pre-install tree (out=$_f44_out) (#482 F44)"
fi
# Fail-closed backup gate (the update twin's pre-deploy doctrine): a
# backup that cannot be produced aborts BEFORE anything is touched —
# cp fails on an unwritable backup dir, lib_deploy must never run (the
# marker stub proves the ordering), the live tree stays as-is.
mkdir -p "$_F44W/ldir2" "$_F44W/nobackup/install"
printf 'old-lib-2\n' >"$_F44W/ldir2/marker-old.txt"
chmod 500 "$_F44W/nobackup/install"
_f44g_rc=0
_f44g_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldir2"
        BACKUP_DIR="$1/nobackup/install"
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        lib_deploy() { echo "DEPLOY-RAN"; return 0; }
        . "$2"
        install_deploy_library
    ' _ "$_F44W" "$LIB" 2>&1
) || _f44g_rc=$?
chmod 700 "$_F44W/nobackup/install"
if [ "$_f44g_rc" -ne 0 ] &&
    printf '%s\n' "$_f44g_out" | grep -qF 'error: cannot back up the existing library tree' &&
    ! printf '%s\n' "$_f44g_out" | grep -q 'DEPLOY-RAN' &&
    [ -f "$_F44W/ldir2/marker-old.txt" ]; then
    pass "unbackable tree: aborts before the deploy, live tree untouched (#482 F44)"
else
    fail "backup gate must abort before deploying (rc=$_f44g_rc out=$_f44g_out) (#482 F44)"
fi
# Incomplete-restore arm (L1 — the new `mv … 2>/dev/null` failure path
# EXECUTED): the backup cp succeeds, the restore cp fails — the run must
# abort loud with the manual-recovery hint, not paper over a half
# restore with success rows. Counting cp stub: call 1 (backup) real,
# call 2 (restore) fails.
mkdir -p "$_F44W/ldir3" "$_F44W/backups3"
printf 'old-lib-3\n' >"$_F44W/ldir3/marker-old.txt"
_f44r_rc=0
_f44r_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldir3"
        BACKUP_DIR="$1/backups3"
        _cpn=0
        cp() {
            _cpn=$((_cpn + 1))
            [ "$_cpn" -ge 2 ] && return 1
            command cp "$@"
        }
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        lib_deploy() { echo "new-lib" >"$LIBDIR/planted-new.txt"; return 1; }
        . "$2"
        install_deploy_library
    ' _ "$_F44W" "$LIB" 2>&1
) || _f44r_rc=$?
if [ "$_f44r_rc" -ne 0 ] &&
    printf '%s\n' "$_f44r_out" | grep -qF 'warn: library deploy FAILED and the automatic restore did not complete' &&
    printf '%s\n' "$_f44r_out" | grep -qF 'recoverable at' &&
    printf '%s\n' "$_f44r_out" | grep -qF 'error: library deploy failed — install aborted' &&
    [ -f "$_F44W/backups3/lib/marker-old.txt" ]; then
    pass "restore failure: aborts loud, keeps the recovery material + manual hint (#482 F44)"
else
    fail "restore failure must abort loud with the manual hint (rc=$_f44r_rc out=$_f44r_out) (#482 F44)"
fi
# Fresh-install arm (#482 F44; real drive per #497 a Q5 — the other
# three arms got drives, this one was presence-only): NO previous tree
# — lib_deploy failure aborts loud with the re-run hint, the partial
# new tree KEEPS its planted entry (inert; the symlink phase never
# ran), and no backup material is created (the gate short-circuits).
mkdir -p "$_F44W/freshroot"
_f44f_rc=0
_f44f_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/freshroot/lib"
        BACKUP_DIR="$1/backups-fresh"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        lib_deploy() {
            mkdir -p "$LIBDIR"
            echo "new-lib" >"$LIBDIR/planted-new.txt"
            return 1
        }
        . "$2"
        install_deploy_library
    ' _ "$_F44W" "$LIB" 2>&1
) || _f44f_rc=$?
if [ "$_f44f_rc" -ne 0 ] &&
    printf '%s\n' "$_f44f_out" | grep -qF 'warn: library deploy FAILED — no previous install existed' &&
    printf '%s\n' "$_f44f_out" | grep -qF 'error: library deploy failed — install aborted' &&
    [ -f "$_F44W/freshroot/lib/planted-new.txt" ] &&
    [ ! -e "$_F44W/backups-fresh" ]; then
    pass "fresh-install deploy failure: loud abort + re-run hint, partial tree kept, no backup material (#482 F44, #497 a Q5)"
else
    fail "fresh-install arm drive (rc=$_f44f_rc out=$_f44f_out) (#482 F44, #497 a Q5)"
fi

# Planted directory at the generated lib-failed.$$ name (issue #1038):
# rename(2) onto an existing DIRECTORY nests the tree INSIDE it and
# returns 0 — the restore arm would claim the mixed state was moved
# aside while it sat inside the plant. The [ -d ] pre-gate must refuse:
# the tree stays at $LIBDIR (the mv never ran), the plant stays EMPTY,
# the manual-restore arm names the recovery material. The plant rides
# the driver's OWN $$ — the same pid the generated name will use (the
# lib_deploy stub plants it on failure, the gate->mv window shape).
_F44P_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldirP"
        BACKUP_DIR="$1/backups-p"
        mkdir -p "$LIBDIR" "$BACKUP_DIR"
        printf "old-lib\n" >"$LIBDIR/marker-old.txt"
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        log() { echo "log: $*"; }
        lib_deploy() {
            # the window plant: a directory at the generated name,
            # created between the backup leg and the failed deploy
            mkdir "$BACKUP_DIR/lib-failed.$$"
            return 1
        }
        . "$2"
        install_deploy_library
    ' _ "$_F44W" "$LIB" 2>&1
) || true
_F44P_plant="$(find "$_F44W/backups-p" -maxdepth 1 -name 'lib-failed.*' -type d 2>/dev/null | head -1)"
if printf '%s\n' "$_F44P_out" | grep -qF 'library deploy FAILED and the automatic restore did not complete' &&
    printf '%s\n' "$_F44P_out" | grep -qF 'recoverable at' &&
    printf '%s\n' "$_F44P_out" | grep -qF 'error: library deploy failed — install aborted' &&
    [ -n "$_F44P_plant" ] &&
    [ -z "$(ls -A "$_F44P_plant")" ] &&
    [ -f "$_F44W/ldirP/marker-old.txt" ]; then
    pass "planted lib-failed dir: move-aside refused, nothing nested, manual arm names the material (issue #1038)"
else
    fail "planted lib-failed dir must refuse the move-aside (out=$_F44P_out) (issue #1038)"
fi
# Step-8b backup-name gate (issue #1038): presence pin — the arm sits
# inside do_deploy_phase (a full-phase drive exceeds the LOW-severity
# pin-cost budget); the identical update-twin shape is behaviorally
# driven in test-update-core.sh (A5/A6), the secure-binary pair in
# test-secure-binary.sh (5d/6e).
check_live "step-8b backup gate: planted-dir refusal wired (issue #1038)" "$LIB" \
    -qF 'cannot back up the default-user config — a directory sits at'

# The refusal row's interpolation rides a display twin (issue #1295, the
# #1165 S4 rider): the arm + row pins carry the conversion — the
# behavioral drive stays declined with the block above (the arm sits
# inside do_deploy_phase), the #1068 b B4 shape.
check_live "install arms the backup-name pre-gate refusal with a display twin (issue #1295)" \
    "$LIB" -qF '_oc_dir_disp="$(printf'
check_live "install pre-gate refusal row renders the oc-dir twin — wrap fragment 1 (issue #1295)" \
    "$LIB" -qF 'a directory sits at""\'
check_live "install pre-gate refusal row renders the oc-dir twin — wrap fragment 2 (issue #1295)" \
    "$LIB" -qF '$_oc_dir_disp/opencode.jsonc_BAK_$BAK_STAMP: install aborted'

# --- #881 WO-1: install_deploy_library prunes the old layout (update twin) ------
# The install side previously never removed retired entries, so a re-install
# over a pre-0.0.29 lineage kept the top-level ddev-as-opencode.sh (and the
# legacy rc line's [ -f ] guard stayed TRUE). Success-path drive: lib_deploy
# rc 0, two retired entries pre-planted, real rm through an inlined sudo —
# the retired entries are gone (each removal announced), the fresh deploy
# entry and other pre-existing tree content stay.
mkdir -p "$_F44W/ldir4" "$_F44W/backups4/install"
printf 'old-lib-4\n' >"$_F44W/ldir4/marker-old.txt"
printf 'retired\n' >"$_F44W/ldir4/ddev-as-opencode.sh"
printf 'retired\n' >"$_F44W/ldir4/shell-warn.sh"
_w1p_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldir4"
        BACKUP_DIR="$1/backups4/install"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { :; }
        ui_error() { :; }
        lib_deploy() { echo "new-lib" >"$LIBDIR/planted-new.txt"; return 0; }
        sudo() { "$@"; }
        . "$2"
        install_deploy_library
        echo "PRUNE-RC=$?"
    ' _ "$_F44W" "$LIB" 2>&1
) || true
if printf '%s\n' "$_w1p_out" | grep -qF "detail: removed old file: $_F44W/ldir4/ddev-as-opencode.sh" &&
    printf '%s\n' "$_w1p_out" | grep -qF "detail: removed old file: $_F44W/ldir4/shell-warn.sh" &&
    printf '%s\n' "$_w1p_out" | grep -qF 'PRUNE-RC=0' &&
    [ ! -e "$_F44W/ldir4/ddev-as-opencode.sh" ] &&
    [ ! -e "$_F44W/ldir4/shell-warn.sh" ] &&
    [ -f "$_F44W/ldir4/planted-new.txt" ] &&
    [ -f "$_F44W/ldir4/marker-old.txt" ]; then
    pass "old-layout prune: retired entries removed (announced), deploy + other content stay, rc 0 (#881 WO-1)"
else
    fail "old-layout prune drive (out=$_w1p_out) (#881 WO-1)"
fi

# Prune failure + dangling-symlink arms (pr-891 a F1, executed): an rm that
# FAILS must warn and leave the path (no silent survival), and a DANGLING
# symlink at a retired path ([ -e ] is false — it follows links) must still
# be removed and announced. The sudo stub fails exactly one rm (the
# ddev-as-opencode operand); every other rm runs real.
mkdir -p "$_F44W/ldir5" "$_F44W/backups5/install"
printf 'stub\n' >"$_F44W/ldir5/ddev-as-opencode.sh"
ln -s "$_F44W/ldir5/nonexistent-target" "$_F44W/ldir5/ddev-handover.sh"
_w1f_out=$(
    sh -c '
        SCRIPT_DIR="$1/froot"
        LIBDIR="$1/ldir5"
        BACKUP_DIR="$1/backups5/install"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { :; }
        lib_deploy() { return 0; }
        sudo() {
            if [ "$1" = rm ] && printf "%s" "$*" | grep -q ddev-as-opencode; then
                return 1
            fi
            "$@"
        }
        . "$2"
        install_deploy_library
    ' _ "$_F44W" "$LIB" 2>&1
) || true
if printf '%s\n' "$_w1f_out" | grep -qF "warn: could not remove old file: $_F44W/ldir5/ddev-as-opencode.sh" &&
    printf '%s\n' "$_w1f_out" | grep -qF "log: old-layout prune FAILED for $_F44W/ldir5/ddev-as-opencode.sh" &&
    [ -f "$_F44W/ldir5/ddev-as-opencode.sh" ] &&
    [ ! -L "$_F44W/ldir5/ddev-handover.sh" ] &&
    printf '%s\n' "$_w1f_out" | grep -qF "detail: removed old file: $_F44W/ldir5/ddev-handover.sh"; then
    pass "prune failure arms: rm failure warns + path survives, dangling symlink removed (pr-891 a F1)"
else
    fail "prune failure arms drive (out=$_w1f_out) (pr-891 a F1)"
fi

# --- #881 WO-1: the canonical-user arm removes a legacy hook line ----------------
# The append probe matches only the current spelling, so a re-install over a
# pre-0.0.29 lineage appended the fresh line while the legacy
# ddev-as-opencode.sh line survived beside it. Extract the whole
# canonical/custom-user arm (comment anchor -> the chain's 12-space fi) and
# drive it hermetically (sudo inlined like the update suite's _hk_run).
_w1h_block="$(sed -n '/^            # Canonical-user gate/,/^            fi$/p' "$LIB")"
if [ -n "$_w1h_block" ]; then
    pass "canonical-user hook arm extractable (#881 WO-1)"
    _w1h_run() {
        (
            cf="$1"
            export cf
            OPENCODE_USER="${2:-opencode}"
            export OPENCODE_USER
            sudo() { "$@"; }
            log() { echo "log: $*"; }
            ui_warn() { echo "warn: $*"; }
            eval "$_w1h_block"
        ) 2>&1
    }
    mkdir -p "$_F44W/w1home"
    _w1h_rcf="$_F44W/w1home/.bashrc"
    printf '# plain rc\n' >"$_w1h_rcf"
    printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # opencode permissions kit (ddev always runs as opencode)' >>"$_w1h_rcf"
    _w1h_out=$(_w1h_run "$_w1h_rcf" opencode) || true
    _w1h_cur="$(grep -cF '/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh' "$_w1h_rcf" || true)"
    _w1h_leg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' "$_w1h_rcf" || true)"
    if [ "$_w1h_cur" = 1 ] && [ "$_w1h_leg" = 0 ] &&
        printf '%s\n' "$_w1h_out" | grep -qF 'legacy ddev-as-opencode hook line removed from'; then
        pass "canonical user, legacy line: line removed, exactly one current hook appended (#881 WO-1)"
    else
        fail "canonical arm must remove the legacy line and append once (cur=$_w1h_cur leg=$_w1h_leg out=$_w1h_out) (#881 WO-1)"
    fi
    # Re-run over the healed rc: the append probe must not add a second
    # current line (install-side idempotence through the same arm).
    _w1h_out2=$(_w1h_run "$_w1h_rcf" opencode) || true
    _w1h_cur2="$(grep -cF '/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh' "$_w1h_rcf" || true)"
    if [ "$_w1h_cur2" = 1 ]; then
        pass "canonical user, re-run: no duplicate hook line (#881 WO-1)"
    else
        fail "re-run over healed rc duplicated the hook line (cur=$_w1h_cur2) (#881 WO-1)"
    fi
else
    fail "canonical-user hook arm extractable (#881 WO-1: empty extraction)"
fi

# The shell-warn twin (#881 WO-1, L2 sibling sweep): the same append-probe
# shape for the bypass-warning hook — the legacy pre-/sh/ line survived a
# re-install beside the fresh one. Same extraction drive over the twin arm
# (comment anchor -> the deletion if's 12-space fi).
_w1s_block="$(sed -n '/^            # Legacy-spelling hygiene (#881 WO-1, the ddev-hook twin)/,/^            fi$/p' "$LIB")"
if [ -n "$_w1s_block" ]; then
    _w1s_run() {
        (
            cf="$1"
            export cf
            OPENCODE_USER="${2:-opencode}"
            export OPENCODE_USER
            sudo() { "$@"; }
            log() { echo "log: $*"; }
            ui_warn() { echo "warn: $*"; }
            eval "$_w1s_block"
        ) 2>&1
    }
    mkdir -p "$_F44W/w1home2"
    _w1s_rcf="$_F44W/w1home2/.bashrc"
    printf '# plain rc\n' >"$_w1s_rcf"
    printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)' >>"$_w1s_rcf"
    _w1s_out=$(_w1s_run "$_w1s_rcf" opencode) || true
    _w1s_leg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/shell-warn.sh' "$_w1s_rcf" || true)"
    if [ "$_w1s_leg" = 0 ] &&
        printf '%s\n' "$_w1s_out" | grep -qF 'legacy shell-warn hook line removed from'; then
        pass "shell-warn twin: legacy line removed by the install arm (#881 WO-1 sibling)"
    else
        fail "shell-warn twin must remove the legacy line (leg=$_w1s_leg out=$_w1s_out) (#881 WO-1 sibling)"
    fi
else
    fail "shell-warn legacy-deletion arm extractable (#881 WO-1 sibling: empty extraction)"
fi

# --- #881 WO-3: the daemon restart gates XDG_RUNTIME_DIR on the runtime dir ------
# The migrate runner (_ddev_migrate_run_as) sets XDG_RUNTIME_DIR only when
# /run/user/<uid> exists; this non-migrate restart block used to set it
# unconditionally (pointing at a nonexistent dir on hosts without a
# lingering session). Extract the port-start block (test-status.sh's anchor
# shape for the status twin) and pin the order wiring, the single-capture
# property (ONE probe decides attempt AND hint — the re-probe race,
# pr-891 a F8) and all four command/hint spellings.
_w3_block="$(sed -n '/^    port_start=\$(cat \/proc\/sys\/net\/ipv4\/ip_unprivileged_port_start/,/^    fi$/p' "$LIB")"
if [ -n "$_w3_block" ]; then
    _w3_gate_ln="$(printf '%s\n' "$_w3_block" | grep -nF '[ -d "/run/user/$oc_uid" ]' | head -1 | cut -d: -f1)"
    _w3_cap_ln="$(printf '%s\n' "$_w3_block" | grep -nF '_ocd_gate=yes' | head -1 | cut -d: -f1)"
    _w3_gate_n="$(printf '%s\n' "$_w3_block" | grep -cF '[ -d "/run/user/$oc_uid" ]' || true)"
    if [ -n "$_w3_gate_ln" ] && [ -n "$_w3_cap_ln" ] && [ "$_w3_gate_ln" -lt "$_w3_cap_ln" ] &&
        [ "$_w3_gate_n" = 1 ] &&
        printf '%s\n' "$_w3_block" | grep -qF '_ocd_gate=no'; then
        pass "daemon restart: one runtime-dir probe captures the gate verdict, before its use (pr-891 a F8)"
    else
        fail "daemon restart gate wiring: single capture must follow the probe (gate=$_w3_gate_ln cap=$_w3_cap_ln count=$_w3_gate_n) (#881 WO-3, pr-891 a F8)"
    fi
    if printf '%s\n' "$_w3_block" | grep -qF 'sudo -u "$OPENCODE_USER" XDG_RUNTIME_DIR="/run/user/$oc_uid" \' &&
        printf '%s\n' "$_w3_block" | grep -qF 'sudo -u "$OPENCODE_USER" \' &&
        printf '%s\n' "$_w3_block" | grep -qF 'systemctl --user restart docker.service 2>/dev/null || _ocd_rc=$?'; then
        pass "daemon restart: both attempt arms pinned (XDG + bare) (#881 WO-3)"
    else
        fail "daemon restart: attempt arm spellings incomplete (#881 WO-3)"
    fi
    if printf '%s\n' "$_w3_block" | grep -qF 'echo "  sudo -u $OPENCODE_USER XDG_RUNTIME_DIR=/run/user/$oc_uid""' &&
        printf '%s\n' "$_w3_block" | grep -qF 'echo "  sudo -u $OPENCODE_USER systemctl --user restart docker.service"'; then
        pass "daemon restart: both hint spellings pinned (XDG + bare) (#881 WO-3)"
    else
        fail "daemon restart: hint spellings incomplete (#881 WO-3)"
    fi
else
    fail "port-start block extractable (WO-3 restart pins; empty extraction)"
fi

# --- #975: the ddev manual hints route through the kit's sudoers helper ---------
# The old spellings (env-form no-bind-mounts, raw-ddev router ports) rode
# the stock %sudo path (password); the helper route is the kit's documented
# developer shape (passwordless — live-probed 2026-12-24, issue #975). The
# router-ports hint is splice-wrapped inside the WO-3 block above: pinned
# as both fragments, comment-stripped at grep (the inline block-strip
# sanction — the WO-3 pins above predate it); the no-bind-mounts hint
# sits in the ddev phase above it (check_live strips comments itself).
if printf '%s\n' "$_w3_block" | sed 's/^[[:space:]]*#.*$//' |
    grep -qF 'sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode ""' &&
    printf '%s\n' "$_w3_block" | sed 's/^[[:space:]]*#.*$//' |
    grep -qF 'config global --router-http-port 8080 --router-https-port 8443"'; then
    pass "router-ports hint routes through the ddev helper (#975)"
else
    fail "router-ports hint: helper-route fragments missing (#975)"
fi
check_live "no-bind-mounts hint routes through the ddev helper (#975)" "$LIB" \
    -qF 'sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode config global --no-bind-mounts'
check_absent "install-core env-form ddev hint is gone (#975)" "$LIB" \
    -qF 'sudo -u $OPENCODE_USER env HOME=/home/$OPENCODE_USER'
check_absent "install-core raw-ddev router-ports hint is gone (#975)" "$LIB" \
    -qF 'sudo -u $OPENCODE_USER ddev config global --router-http'

# --- #893 WO-A: the bypass-warning append probe is line-anchored -------------
# A comment mentioning the hook path must not suppress the append (the old
# substring probe matched prose and silently skipped the hook on every
# re-install). Extract the probe+append block (comment anchor -> 12-space fi)
# and drive it hermetically, like the WO-1 arm extraction above.
_wa_block="$(sed -n '/^            # Interactive-shell bypass warning/,/^            fi$/p' "$LIB")"
if [ -n "$_wa_block" ]; then
    pass "bypass-warning append block extractable (#893 WO-A)"
    mkdir -p "$_F44W/w1home"
    _wa_rcf="$_F44W/w1home/.zshrc"
    printf '# hooks live in opencode-permissions-kit/sh/shell-warn.sh docs\n' >"$_wa_rcf"
    (
        cf="$_wa_rcf"
        export cf
        sudo() { "$@"; }
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        eval "$_wa_block"
    ) >/dev/null 2>&1 || true
    _wa_n="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ]' "$_wa_rcf" || true)"
    if [ "$_wa_n" = 1 ]; then
        pass "append probe: comment mentioning the hook path does not suppress the append (#893 WO-A)"
    else
        fail "comment must not suppress the bypass-warning append (n=$_wa_n) (#893 WO-A)"
    fi
    # The narrowing's own cost, pinned (#895 a A4): a hand-written UNguarded
    # hook line misses the anchored probe, and the kit appends its guarded
    # line BESIDE it — two sourcing lines in one rc. The comment in
    # install-core names this; the pin keeps the claim from drifting.
    printf '. /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh\n' >"$_wa_rcf"
    (
        cf="$_wa_rcf"
        export cf
        sudo() { "$@"; }
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        eval "$_wa_block"
    ) >/dev/null 2>&1 || true
    _wa_n2="$(grep -cF '. /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh' "$_wa_rcf" || true)"
    if [ "$_wa_n2" = 2 ]; then
        pass "append probe: unguarded functional line gets the guarded line appended beside it (#895 a A4)"
    else
        fail "unguarded hook line must document the duplicate append (n=$_wa_n2) (#895 a A4)"
    fi
else
    fail "bypass-warning append block extractable (#893 WO-A: empty extraction)"
fi

# --- #893 WO-B: every sed -i edit arm carries --follow-symlinks --------------
# The flag keeps a link swapped in AFTER the rc-loop gate (#986) edit-safe —
# the target is edited in place; a link AT the rc path is refused before any
# write since #986, so the dotfile-manager follow-through this rationale once
# described is retired. Continuations are joined before
# grepping — the house dq-splice puts payload on the next physical line, so
# a raw line grep would miss a wrapped flag spelling. Occurrence counting
# (grep -o | wc -l), not line counting: a second sed glued onto one line
# must not hide behind a flagged sibling.
_wob_join() { sed -e ':j' -e '/\\$/N' -e 's/\\\n//' -e 'tj'; }
_wob_all="$(live_src "$LIB" | _wob_join | grep -o 'sed -i' | wc -l)"
_wob_fl="$(live_src "$LIB" | _wob_join | grep -o 'sed -i --follow-symlinks' | wc -l)"
if [ "${_wob_all:-0}" -gt 0 ] && [ "${_wob_all:-0}" = "${_wob_fl:-0}" ]; then
    pass "install: every sed -i arm carries --follow-symlinks ($_wob_fl/$_wob_all) (#893 WO-B)"
else
    fail "install has sed -i arms without --follow-symlinks ($_wob_fl of $_wob_all flagged) (#893 WO-B)"
fi

# --- #902: install.conf / rc write arms answer failure observed ----------------
# The #899 round-b class sweep beyond the hook loop: a dead conf probe
# (grep rc >= 2) used to route like a clean no-match into an append arm
# (duplicate stamps), and bare write arms died un-named or lied with a
# success row. The extracts are content-anchored (awk substring needles —
# robust to re-nesting), path-rewritten to scratch where they hardcode
# /etc (the #164 OC164_FIXED precedent) and driven with sudo passed
# through. Content cuts that land inside an if owe their closing fi —
# appended explicitly; a future reshaping that changes the open-if count
# at the cut fails the eval loud, not silent.
_s902="$(work_new)"
mkdir -p "$_s902"
_s902_conf="$_s902/install.conf"
_s902_cut() { # $1 = start needle, $2 = stop needle (exclusive) over $LIB
    awk -v s="$1" -v t="$2" 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$LIB"
}
_s902_eval() { # $1 = fragment; sets _s902_out / _s902_rc
    _s902_rc=0
    _s902_out=$(sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { :; }
        ui_detail() { :; }
        sudo() { "$@"; }
        eval "$1"
    ' sh "$1" 2>&1) || _s902_rc=$?
}

# V3 (#1036 a V3): the probe must ride the write's authority (sudo) —
# the wave's plain [ -d ] forms stat below their own sudo writes and
# read false under the #164 scenario (non-root caller + non-searchable
# parent), passing the gate into the silent rc 0 absorption. Source
# form pins: the property is cross-authority, a same-user sandbox
# drive cannot discriminate it.
check_live "projects.conf gate probes at the write's authority (#1036 a V3)" \
    "$LIB" -qF 'if sudo test -d /etc/opencode-permissions-kit/projects.conf; then'

# --- #1075 pr 2: the projects.conf row renders the roots list twin ------------
# The row renders the SPACE-joined developer-typed roots list — the A4
# charset strip would '?'-mask every inter-root space, so the twin is C0+DEL
# printf-side (#1083 a A1). Drive through the REAL write block: the #902
# extraction (staging chain → the row, stop needle on the log line so the
# twin assignment AND the row ride the window), eval'd with an ESC-bearing
# PROJECTS_ROOTS — the eval stubs control every byte, so the ESC-absence leg
# is sound unscoped. (The twin assignment sits INSIDE the window by design —
# the #902 and F19P consumer extractions capture it.)
_s902r_frag="$(_s902_cut 'Observed staging chain (#902 sweep)' 'log "projects.conf written:')"
_s902r_frag="$(printf '%s' "$_s902r_frag" | sed "s|/etc/opencode-permissions-kit/projects.conf|$_s902/live-p2.conf|g")"
_s902_eval "PROJECTS_ROOTS='rootA$(printf '\033')rootB'
_PRJ_CONF_TMP=\"$_s902/tmp-p2.$$\"  # tmp-tracking stub: the extracted chain skips the assignment
$_s902r_frag"
if printf '%s' "$_s902_out" | grep -qF 'Project roots: rootArootB' &&
    ! printf '%s' "$_s902_out" | grep -q "$(printf '\033')"; then
    pass "projects.conf row: ESC-bearing roots render the scrubbed twin (#1075 pr 2)"
else
    fail "projects.conf row ESC scrub broken (out=$(printf '%s' "$_s902_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "projects.conf row arms the C0+DEL twin (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_PRJ_ROOTS_SHOW="$(printf'
check_live "projects.conf row renders the twin (row pin, #1075 pr 2)" \
    "$LIB" -Fq 'Project roots: $_PRJ_ROOTS_SHOW'

check_live "install.conf stamp gate probes at the write's authority (#1036 a V3)" \
    "$LIB" -qF 'if sudo test -d /etc/opencode-permissions-kit/install.conf; then'
check_live "step-8b backup gate probes at the write's authority (#1036 a V3, #1040 a R-a7)" \
    "$LIB" -qF 'if sudo test -d "$DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"; then'

# The touch twin (#1037, the #1035 W2 class): the empty-selection arm
# writes the same name via a different syscall — touch on a DIRECTORY
# succeeds rc 0 (mtime bump), so a planted dir yields an empty-write
# success row with no conf at the name. The arm body is extracted
# (content-anchored: the gate comment's own text through the log row) and
# driven hermetically — no real /etc touch ever runs: the sudo stub's test
# answers the planted-dir claim (rc 0) and the refusal must fire before
# any touch/log row; the green arm (test answers rc 1) proves the gate
# passes the empty write through.
_touch_block="$(sed -n '/the touch twin of/,/log "projects.conf written: (empty)"/p' "$LIB")"
if [ -n "$_touch_block" ]; then
    pass "projects.conf empty arm extractable (gate comment anchor, #1037)"
else
    fail "projects.conf empty arm extraction failed (empty capture) (#1037)"
fi
_touch_drive() { # <test-answer: 0 = planted-dir claim, 1 = no dir>
    sh -c '
        _answer="$2"
        log() { echo "LOG $*" >&2; }
        sudo() {
            case "$1" in
                test)
                    shift
                    if [ "${1:-}" = "-d" ]; then return "$_answer"; fi
                    return 1
                    ;;
                touch) shift; echo "TOUCH $*" >&2 ;;
                *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
            esac
        }
        eval "$1"
    ' sh "$_touch_block" "$1"
}
_touch_rc=0
_touch_out=$(_touch_drive 0 2>&1) || _touch_rc=$?
if [ "$_touch_rc" -ne 0 ] &&
    printf '%s' "$_touch_out" | grep -qF '/etc/opencode-permissions-kit/projects.conf is a directory — cannot write it' &&
    ! printf '%s' "$_touch_out" | grep -q '^TOUCH ' &&
    ! printf '%s' "$_touch_out" | grep -q '^LOG '; then
    pass "projects.conf empty arm: a directory at the name refuses before the touch (#1037)"
else
    fail "projects.conf empty arm planted-directory gate (rc=$_touch_rc out=$_touch_out) (#1037)"
fi
_touch_ok_rc=0
_touch_ok_out=$(_touch_drive 1 2>&1) || _touch_ok_rc=$?
if [ "$_touch_ok_rc" -eq 0 ] &&
    printf '%s' "$_touch_ok_out" | grep -q '^TOUCH ' &&
    printf '%s' "$_touch_ok_out" | grep -q '^LOG '; then
    pass "projects.conf empty arm: the gate passes the empty write through (#1037)"
else
    fail "projects.conf empty arm green path (rc=$_touch_ok_rc out=$_touch_ok_out) (#1037)"
fi

# Root-safe failure injection (#902 a A7): the legs fail a write by stubbing
# the sudo'd tool (tee/sed) instead of file modes — root reads/writes through
# modes, so mode-based legs would red spuriously on a root runner. Absent
# paths inject grep rc 2 root-safely the same way.
_s902_teefail='sudo() { [ "${1:-}" = tee ] && return 1; "$@"; }'
_s902_sedfail='sudo() { [ "${1:-}" = sed ] && return 1; "$@"; }'

# D6 twin: the OPENCODE_MAJOR stamp gate (update-side D5 twin). Legs: a
# mode-000 conf (grep rc 2) skips named with NO duplicate stamp, a failing
# append warns without the stamp log, and the readable conf still rewrites.
_s902_frag="$(_s902_cut 'Three-way stamp gate (#902 D6' 'rc OPENCODE_MAJOR stamp probe FAILED (grep rc=$_stamp_probe_rc)')
fi"
rm -f "${_s902_conf:?}"
_s902_eval "OPENCODE_MAJOR=2
$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
_s902_cnt="$(grep -cF 'OPENCODE_MAJOR=' "$_s902_conf" 2>/dev/null || true)"
_s902_cnt="${_s902_cnt:-0}"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not probe install.conf for the OPENCODE_MAJOR stamp (grep rc=2)' &&
    [ "$_s902_cnt" = 0 ] &&
    ! printf '%s\n' "$_s902_out" | grep -qF 'install.conf stamped'; then
    pass "major stamp (install): a dead gate probe skips named, nothing appended (#902 D6)"
else
    fail "install stamp dead probe must skip named (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 D6)"
fi
printf 'VERSION=9.9.9\n' >"$_s902_conf"
_s902_eval "$_s902_teefail
OPENCODE_MAJOR=2
$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
_s902_cnt="$(grep -cF 'OPENCODE_MAJOR=' "$_s902_conf" || true)"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not append the OPENCODE_MAJOR stamp' &&
    [ "$_s902_cnt" = 0 ] &&
    ! printf '%s\n' "$_s902_out" | grep -qF 'install.conf stamped'; then
    pass "major stamp (install): a failing append warns, no false stamp claim (#902 D6)"
else
    fail "install stamp append failure must warn (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 D6)"
fi
printf 'OPENCODE_MAJOR=1\nVERSION=9.9.9\n' >"$_s902_conf"
_s902_eval "OPENCODE_MAJOR=2
$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
if [ "$_s902_rc" -eq 0 ] &&
    [ "$(grep -F 'OPENCODE_MAJOR=' "$_s902_conf")" = "OPENCODE_MAJOR=2" ]; then
    pass "major stamp (install): the readable conf still rewrites through the captured-rc gate (#902 D6)"
else
    fail "install stamp rewrite leg broken (rc=$_s902_rc out=$_s902_out) (#902 D6)"
fi

# DDEV_EXPORTED stamps (export-decision gate + re-install carry): both
# three-way gates skip a dead probe named and append observed.
_s902_frag="$(_s902_cut 'Three-way stamp gate (#902 sweep, the D5 twin)' 'rc DDEV_EXPORTED stamp probe FAILED (grep rc=$_ddev_stamp_rc)')
fi"
_s902_frag="$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
rm -f "${_s902_conf:?}"
_s902_eval "$_s902_frag"
_s902_cnt="$(grep -cF 'DDEV_EXPORTED=' "$_s902_conf" 2>/dev/null || true)"
_s902_cnt="${_s902_cnt:-0}"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not probe install.conf for the DDEV_EXPORTED stamp (grep rc=2)' &&
    [ "$_s902_cnt" = 0 ]; then
    pass "DDEV_EXPORTED stamp: a dead gate probe skips named, no append fires (#902 sweep)"
else
    fail "DDEV stamp dead probe must skip named (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 sweep)"
fi
printf 'VERSION=9.9.9\n' >"$_s902_conf"
_s902_eval "$_s902_frag"
_s902_cnt="$(grep -cx 'DDEV_EXPORTED=1' "$_s902_conf" || true)"
if [ "$_s902_rc" -eq 0 ] && [ "$_s902_cnt" = 1 ]; then
    pass "DDEV_EXPORTED stamp: the rc 1 arm appends the stamp (#902 sweep)"
else
    fail "DDEV stamp append leg broken (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 sweep)"
fi
_s902_frag="$(_s902_cut 'Carry a pre-existing stamp over the install.conf rewrite' 'rc DDEV_EXPORTED stamp probe FAILED (grep rc=$_ddev_carry_rc)')
fi"
_s902_frag="$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
rm -f "${_s902_conf:?}"
_s902_eval "DDEV_EXPORTED_PRE=1
$_s902_frag"
_s902_cnt="$(grep -cF 'DDEV_EXPORTED=' "$_s902_conf" 2>/dev/null || true)"
_s902_cnt="${_s902_cnt:-0}"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not probe install.conf for the DDEV_EXPORTED stamp (grep rc=2)' &&
    [ "$_s902_cnt" = 0 ]; then
    pass "DDEV_EXPORTED carry: a dead gate probe skips named, no append fires (#902 sweep)"
else
    fail "DDEV carry dead probe must skip named (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 sweep)"
fi
printf 'VERSION=9.9.9\n' >"$_s902_conf"
_s902_eval "DDEV_EXPORTED_PRE=1
$_s902_frag"
_s902_cnt="$(grep -cx 'DDEV_EXPORTED=1' "$_s902_conf" || true)"
if [ "$_s902_rc" -eq 0 ] && [ "$_s902_cnt" = 1 ]; then
    pass "DDEV_EXPORTED carry: the rc 1 arm appends the stamp (#902 sweep)"
else
    fail "DDEV carry append leg broken (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 sweep)"
fi
# B10: A3's negative leg — rc >= 2 WITHOUT DDEV_EXPORTED_PRE=1 stays SILENT
# (the warn arm is PRE-gated; deleting the shipped condition reds this leg).
rm -f "${_s902_conf:?}"
_s902_eval "$_s902_frag"
_s902_cnt="$(grep -cF 'DDEV_EXPORTED=' "$_s902_conf" 2>/dev/null || true)"
_s902_cnt="${_s902_cnt:-0}"
if [ "$_s902_rc" -eq 0 ] &&
    [ "$_s902_cnt" = 0 ] &&
    ! printf '%s\n' "$_s902_out" | grep -qF 'DDEV_EXPORTED'; then
    pass "DDEV_EXPORTED carry: without the opt-in a dead probe stays silent (#902 a A3, b B10)"
else
    fail "carry without PRE must stay silent (rc=$_s902_rc cnt=$_s902_cnt out=$_s902_out) (#902 a A3, b B10)"
fi

# D6: the OPENCODE_DOCKER_HOST re-stamp answers a failing sed observed.
_s902_frag="$(_s902_cut 'Observed re-stamp (#902 D6)' 'rc OPENCODE_DOCKER_HOST re-stamp FAILED')
fi"
_s902_frag="$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
_s902_drv() { # $1 = extra driver prelude; drives the re-stamp fragment
    _s902_eval "$1
_odh_esc=scratch-host
$_s902_frag"
}
printf 'OPENCODE_DOCKER_HOST=oldhost\nVERSION=9.9.9\n' >"$_s902_conf"
_s902_drv ""
if [ "$_s902_rc" -eq 0 ] &&
    [ "$(grep -F 'OPENCODE_DOCKER_HOST=' "$_s902_conf")" = "OPENCODE_DOCKER_HOST=scratch-host" ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'log: OPENCODE_DOCKER_HOST re-stamped in install.conf'; then
    pass "docker host re-stamp: the green arm rewrites and logs the state (#902 D6)"
else
    fail "docker host re-stamp green leg broken (rc=$_s902_rc out=$_s902_out) (#902 D6)"
fi
printf 'OPENCODE_DOCKER_HOST=oldhost\n' >"$_s902_conf"
_s902_drv "$_s902_sedfail"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not re-stamp OPENCODE_DOCKER_HOST in install.conf' &&
    [ "$(grep -F 'OPENCODE_DOCKER_HOST=' "$_s902_conf")" = "OPENCODE_DOCKER_HOST=oldhost" ]; then
    pass "docker host re-stamp: a failing sed warns and continues, host unchanged (#902 D6)"
else
    fail "docker host re-stamp failure must warn (rc=$_s902_rc out=$_s902_out) (#902 D6)"
fi

# --- #932 S3: the conf-stamp write arms are charset-gated ------------------------
# Every reader extracts single keys from install.conf — the seven
# conversion sites (status, config, update, uninstall-core, the
# wrapper, ddev-as-opencode, setup-container-backend — the #967/#973
# conf-idiom conversion) plus the four pre-existing extraction
# origins (handover, git-heal, ddev-migrate, git-protection), all
# held by the seam suite's floors arm; setup-container-backend rides
# its own guard row there (inline extraction) — so conf bytes are
# DATA at every read. But the charset
# gates stay load-bearing: extracted values still feed shape gates,
# report rows and probe operands downstream, and a value carrying a
# newline would still inject conf LINES (the split key's readers see
# a truncated value, and the injected line becomes a forged stamp
# under last-stamp-wins). The gate
# block + heredoc + flip are cut and driven against the scratch conf (the
# #902 fragment idiom): a green stamp, one loud refusal per ungated key,
# and the newline probe — the injected line never lands, the live conf
# file keeps its sentinel.
_s932_frag="$(_s902_cut 'The conf-stamp write arms are charset-gated' 'log "install.conf written')"
_s932_frag="$(printf '%s' "$_s932_frag" | sed "s|/etc/opencode-permissions-kit/install.conf|$_s902_conf|g")"
_s932_drv() { # $1 = variable prelude; drives the write-gate fragment
    _s902_eval "$1
_tmp_track() { :; }
# The cut starts at the gate comment — the staging-file assignment sits
# above it in the shipped flow and is supplied here (the sed path
# rewrite already pointed both the tmp and the flip at the scratch conf).
_INSTALL_CONF_TMP=\"$_s902_conf.opk-new.$$\"
_oc_grp_disp=clean-grp
DEFAULT_USER=dev932
OPENCODE_USER=oc932
DDEV_VERSION=9.9.9
CONTAINER_BACKEND=docker-rootless
DDEV_DEV_OWNED=false
OPENCHAMBER_POLICY=yes
KIT_BRANCH=master
VERSION=9.9.9
$_s932_frag"
}
printf 'SENTINEL=keep\n' >"$_s902_conf"
_s932_drv 'OPENCODE_GROUP=grp932
OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock
OPENCODE_PODMAN_SOCKET='
if [ "$_s902_rc" -eq 0 ] &&
    grep -qF 'OPENCODE_GROUP=grp932' "$_s902_conf" &&
    grep -qF 'OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock' "$_s902_conf"; then
    pass "install.conf stamp: charset-clean values write through (#932 S3 green leg)"
else
    fail "install.conf stamp green leg broken (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
printf 'SENTINEL=keep\n' >"$_s902_conf"
_s932_drv "OPENCODE_GROUP='devs shared'
OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock"
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s' "$_s902_out" | grep -qF 'refusing to write install.conf — OPENCODE_GROUP has an invalid value' &&
    ! grep -qF 'OPENCODE_GROUP=' "$_s902_conf" &&
    grep -qF 'SENTINEL=keep' "$_s902_conf"; then
    pass "install.conf stamp: a garbage OPENCODE_GROUP aborts before the write (#932 S3)"
else
    fail "install.conf stamp garbage-group arm (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
printf 'SENTINEL=keep\n' >"$_s902_conf"
_s932_drv "OPENCODE_GROUP=\$(printf 'devs\nOPENCHAMBER_POLICY=no')
OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock"
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s' "$_s902_out" | grep -qF 'refusing to write install.conf — OPENCODE_GROUP' &&
    ! grep -qF 'OPENCHAMBER_POLICY=no' "$_s902_conf" &&
    grep -qF 'SENTINEL=keep' "$_s902_conf"; then
    pass "install.conf stamp: a newline-bearing group value cannot inject conf lines (#932 S3)"
else
    fail "install.conf stamp newline-injection arm (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
printf 'SENTINEL=keep\n' >"$_s902_conf"
_s932_drv "OPENCODE_GROUP=grp932
OPENCODE_DOCKER_HOST='unix:///run/x y'"
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s' "$_s902_out" | grep -qF 'refusing to write install.conf — OPENCODE_DOCKER_HOST has an invalid value' &&
    grep -qF 'SENTINEL=keep' "$_s902_conf"; then
    pass "install.conf stamp: a garbage OPENCODE_DOCKER_HOST aborts before the write (#932 S3)"
else
    fail "install.conf stamp garbage-docker-host arm (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
printf 'SENTINEL=keep\n' >"$_s902_conf"
_s932_drv "OPENCODE_GROUP=grp932
OPENCODE_PODMAN_SOCKET=\$(printf 'unix:///run/p\nEVIL=no')"
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s' "$_s902_out" | grep -qF 'refusing to write install.conf — OPENCODE_PODMAN_SOCKET has an invalid value' &&
    ! grep -qF 'EVIL=no' "$_s902_conf" &&
    grep -qF 'SENTINEL=keep' "$_s902_conf"; then
    pass "install.conf stamp: a newline-bearing socket value cannot inject conf lines (#932 S3)"
else
    fail "install.conf stamp newline-socket arm (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
# W2 (#1035): a DIRECTORY at the install.conf name refuses loud BEFORE
# the staging tee — GNU mv relocates the twin INSIDE the dir, rc 0, the
# flip arm never fires, the staged tee lands inside the plant. The gate
# rides inside the S3 cut, so every drive above exercised its green
# path (dir absent, the stamp flows through).
rm -f "${_s902_conf:?}"
mkdir -p "$_s902_conf"
_s932_drv "OPENCODE_GROUP=grp932
OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock
OPENCODE_PODMAN_SOCKET="
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s' "$_s902_out" | grep -qF "$_s902_conf is a directory — cannot write it" &&
    [ -d "$_s902_conf" ] &&
    [ -z "$(find "$_s902_conf" -mindepth 1 -print -quit 2>/dev/null)" ]; then
    pass "install.conf stamp: a directory at the conf name refuses loud before staging (#1035 W2)"
else
    fail "install.conf stamp planted-directory arm (rc=$_s902_rc out=$_s902_out) (#1035 W2)"
fi
rm -rf "${_s902_conf:?}"
# The re-stamp acceptance is the same write surface (the provisioner
# output interpolates through sed into the root-sourced conf): a valid
# value adopts, a garbage value keeps the variable at its stamped form
# and announces the skip (the soft failed-sed shape — provisioning
# already succeeded). The cut skips the if-header line (the awk
# start-needle is consumed), so the driver opens it explicitly.
_s932_rsfrag="$(_s902_cut 'if [ -n "$_sock" ]; then' '# { grep -v || true }')"
_s902_eval "_sock='OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock'
OPENCODE_DOCKER_HOST=oldhost
if [ -n \"\$_sock\" ]; then
$_s932_rsfrag
echo \"res=\$OPENCODE_DOCKER_HOST\""
if [ "$_s902_rc" -eq 0 ] && printf '%s\n' "$_s902_out" | grep -qF 'res=unix:///run/user/1000/docker.sock'; then
    pass "docker host re-stamp: a charset-clean provisioner value adopts (#932 S3)"
else
    fail "re-stamp green leg broken (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi
_s902_eval "_sock='OPENCODE_DOCKER_HOST=x
EVIL=no'
OPENCODE_DOCKER_HOST=oldhost
if [ -n \"\$_sock\" ]; then
$_s932_rsfrag
echo \"res=\$OPENCODE_DOCKER_HOST\""
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'res=oldhost' &&
    printf '%s\n' "$_s902_out" | grep -qF 'invalid OPENCODE_DOCKER_HOST value — install.conf keeps its stamped value'; then
    pass "docker host re-stamp: a newline-bearing provisioner value is refused, the variable stays stamped (#932 S3)"
else
    fail "re-stamp skip arm broken (rc=$_s902_rc out=$_s902_out) (#932 S3)"
fi

# Install-side hook loop (the update-side C4/C5 twins): three-way probes
# plus observed appends over the developer rc file.
_s902_rcf="$_s902/.bashrc"
_s902_frag="$(_s902_cut 'Three-way probe + observed appends (#902 sweep, the update-side' 'rc PATH probe FAILED for $cf (grep rc=$_path_probe_rc)')
fi"
printf '# developer rc\n' >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_teefail
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    [ "$(printf '%s\n' "$_s902_out" | grep -c 'could not append')" -ge 2 ] &&
    [ "$(wc -c <"$_s902_rcf")" -lt 20 ]; then
    pass "PATH hook (install): failing appends warn, the rc file stays untouched (#902 sweep)"
else
    fail "PATH hook append failure must warn (rc=$_s902_rc bytes=$(wc -c <"$_s902_rcf") out=$_s902_out) (#902 sweep)"
fi
rm -f "${_s902_rcf:?}"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not probe ' &&
    printf '%s\n' "$_s902_out" | grep -qF 'for the opk PATH export (grep rc=2)' &&
    [ ! -e "$_s902_rcf" ]; then
    pass "PATH hook (install): a dead probe skips named, nothing appended (#902 sweep)"
else
    fail "PATH hook dead probe must skip named (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi
: >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    grep -qF 'export PATH="/usr/local/bin:$PATH"' "$_s902_rcf" &&
    [ "$(grep -cF 'export PATH=' "$_s902_rcf")" = 1 ]; then
    pass "PATH hook (install): the green arm appends exactly one guarded export (#902 sweep)"
else
    fail "PATH hook green leg broken (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi
_s902_frag="$(_s902_cut 'Three-way probe + observed append (#902' 'rc shell-warn probe FAILED for $cf (grep rc=$_sw_probe_rc)')
fi"
printf '# developer rc\n' >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_teefail
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not append the shell-warn hook line' &&
    ! grep -qF 'shell-warn.sh' "$_s902_rcf"; then
    pass "shell-warn hook (install): a failing append warns, no hook line lands (#902 sweep)"
else
    fail "shell-warn hook append failure must warn (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi
: >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] && grep -qF '. /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh' "$_s902_rcf"; then
    pass "shell-warn hook (install): the green arm appends the guarded hook (#902 sweep)"
else
    fail "shell-warn hook green leg broken (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi
_s902_frag="$(_s902_cut '_dv_probe_rc=0' 'rc ddev probe FAILED for $cf (grep rc=$_dv_probe_rc)')
fi"
printf '# developer rc\n' >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_teefail
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'warn: could not append the ddev hook line' &&
    ! grep -qF 'ddev-terminal.sh' "$_s902_rcf"; then
    pass "ddev hook (install): a failing append warns, no hook line lands (#902 sweep)"
else
    fail "ddev hook append failure must warn (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi
: >"$_s902_rcf"
_s902_eval "cf=\"$_s902_rcf\"
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] && grep -qF '. /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh' "$_s902_rcf"; then
    pass "ddev hook (install): the green arm appends the guarded hook (#902 sweep)"
else
    fail "ddev hook green leg broken (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi

# Projects.conf staging chain (the C-group behavioral exemplar for
# install-core): a failing tee/mv aborts NAMED, the live file untouched;
# the green chain stages exactly the root lines.
_s902_frag="$(_s902_cut 'Observed staging chain (#902 sweep)' 'Project roots: ')"
_s902_frag="$(printf '%s' "$_s902_frag" | sed "s|/etc/opencode-permissions-kit/projects.conf|$_s902/live.conf|g")"
printf 'prior-content\n' >"$_s902/live.conf"
_s902_eval "PROJECTS_ROOTS='rootA rootB'
_PRJ_CONF_TMP=\"$_s902/tmp.$$\"  # tmp-tracking stub: the extracted chain skips the assignment
$_s902_frag"
if [ "$_s902_rc" -eq 0 ] &&
    [ "$(cat "$_s902/live.conf")" = "$(printf 'rootA\nrootB')" ]; then
    pass "projects.conf staging (install): the green chain stages the roots, live file flips (#902 sweep)"
else
    fail "projects.conf staging green leg broken (rc=$_s902_rc got=$(cat "$_s902/live.conf" | tr '\n' '/')) (#902 sweep)"
fi
printf 'prior-content\n' >"$_s902/live.conf"
_s902_eval "PROJECTS_ROOTS='rootA rootB'
$_s902_teefail
$_s902_frag"
if [ "$_s902_rc" -ne 0 ] &&
    printf '%s\n' "$_s902_out" | grep -qF 'error: projects.conf staging failed' &&
    [ "$(cat "$_s902/live.conf")" = "prior-content" ]; then
    pass "projects.conf staging (install): a failing tee aborts named, live file untouched (#902 sweep)"
else
    fail "projects.conf staging failure must abort named (rc=$_s902_rc out=$_s902_out) (#902 sweep)"
fi

# --- pickup-source gate (#965 S2) -----------------------------------------------
# The gate is nested inside do_deploy_phase, so the pin extracts its
# definition by indent span and drives the REAL body (the #479 a F18
# idiom). A whole-home row's persisted baseline keeps the developer
# home agent-writable (the pre-#1210 shape; later rows are refused or
# skipped since #1210; the fs-baseline sweep runs in Step 5, the pickup in
# Step 6), so a planted source must refuse loud BEFORE copy_binary_atomic:
# a leaf or parent link (dev_home_sane walk), a foreign-owned file, a
# missing gate (fail closed) — and a clean dev-owned source passes.
# Ownership both ways is exercised with the RUNNER's uid (no second
# account needed): a real-user mismatch arm would need root (pin-cost
# budget) — the unresolvable-expected-uid arm pins the same comparison
# refusing.
_pss_src="$(sed -n '/^# Pickup-source gate/,/^}$/p' "$LIB")"
[ -n "$_pss_src" ] || fail "pickup_source_sane extractable by span (#965 S2; the span opens at the gate's comment block so the coverage-boundary comment rides the capture)"
_pss_run() { # <dev-home> <default-user> <loc> [staged-write-lib]
    timeout 10 sh -c '
        [ -z "$5" ] || . "$5"
        eval "$1"
        DEV_HOME="$2"
        DEFAULT_USER="$3"
        ui_warn() { printf "ui_warn: %s\n" "$*" >&2; }
        log() { printf "log: %s\n" "$*" >&2; }
        if pickup_source_sane "$4"; then echo GATE-ALLOW; else echo "GATE-REFUSE rc=$?"; fi
    ' _ "$_pss_src" "$1" "$2" "$3" "${4:-}" 2>&1
}
_pss_w="$WORK/pss965"
STAGEDWRITE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh"
mkdir -p "$_pss_w/home/.opencode/bin" "$_pss_w/home/real"
# #1166: the content arm reads MODE BITS — the fixtures pin them
# explicitly: a umask-002 runner would create 775 files and g+w dirs and
# flip the clean-pass pins below into content-arm refusals (cp applies
# the umask to new-file destinations and can only REMOVE bits — a cp'd
# 755 source never GAINS group write, but a 775 source LOSES it under
# umask 022, round a D1; the redirect creation and
# every mkdir do not).
chmod 755 "$_pss_w" "$_pss_w/home" "$_pss_w/home/.opencode" "$_pss_w/home/.opencode/bin" "$_pss_w/home/real"
: >"$_pss_w/home/real/opencode"
chmod 755 "$_pss_w/home/real/opencode"
# clean dev-owned source (owner = the runner, DEFAULT_USER = the runner)
cp "$_pss_w/home/real/opencode" "$_pss_w/home/.opencode/bin/opencode"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-ALLOW$'; then
    pass "pickup gate: clean dev-owned source passes (#965 S2)"
else
    fail "pickup gate must allow the clean dev-owned source (out=$_pss_out) (#965 S2)"
fi
# planted leaf link
rm -f "${_pss_w:?}/home/.opencode/bin/opencode"
ln -s "$_pss_w/home/real/opencode" "$_pss_w/home/.opencode/bin/opencode"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF "a symlink in the chain to it"; then
    pass "pickup gate: planted leaf link refuses loud (#965 S2)"
else
    fail "pickup gate must refuse the planted leaf link (out=$_pss_out) (#965 S2)"
fi
# planted parent link (.opencode itself redirected)
rm -rf "${_pss_w:?}/home/.opencode"
mkdir -p "$_pss_w/home/.opencode.real/bin"
cp "$_pss_w/home/real/opencode" "$_pss_w/home/.opencode.real/bin/opencode"
ln -s "$_pss_w/home/.opencode.real" "$_pss_w/home/.opencode"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF "a symlink in the chain to it"; then
    pass "pickup gate: planted parent link refuses loud (#965 S2)"
else
    fail "pickup gate must refuse the planted parent link (out=$_pss_out) (#965 S2)"
fi
rm -rf "${_pss_w:?}/home/.opencode"
# unresolvable identity, in-home candidate (SET but nonexistent
# DEFAULT_USER): the identity edge fires BEFORE the comparison arm —
# the precise row names the unresolvable developer user, never the
# not-owned claim over a comparison that did not run (#1184 cI6).
mkdir -p "$_pss_w/home/.opencode/bin"
cp "$_pss_w/home/real/opencode" "$_pss_w/home/.opencode/bin/opencode"
_pss_out="$(_pss_run "$_pss_w/home" "untest-dev965" "$_pss_w/home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF "could not be resolved"; then
    pass "pickup gate: unresolvable identity refuses with the precise row (#965 S2, #1184 cI6)"
else
    fail "pickup gate must refuse the unresolvable identity (out=$_pss_out) (#965 S2, #1184 cI6)"
fi
# gate unavailable: without staged-write.sh the dev_home_sane walk is
# absent — fail CLOSED (the theme-arm shape), never allow.
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/home/.opencode/bin/opencode")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF "home-sane gate was unavailable"; then
    pass "pickup gate: missing home-sane gate refuses fail-closed (#965 S2)"
else
    fail "pickup gate must refuse when the gate is unavailable (out=$_pss_out) (#965 S2)"
fi
# outside the developer home: root-owned territory walks through (no
# ownership check outside the base).
mkdir -p "$_pss_w/outside"
chmod 755 "$_pss_w/outside"
cp "$_pss_w/home/real/opencode" "$_pss_w/outside/opencode"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/outside/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-ALLOW$'; then
    pass "pickup gate: source outside the dev home passes unwalked (#965 S2)"
else
    fail "pickup gate must pass out-of-base sources (out=$_pss_out) (#965 S2)"
fi
# #1180: a standing mode-700 FIFO at the candidate path passes the
# [ -x ] gate and every stat arm below (mode and uid are file-type-
# blind) — the regularity leg refuses it in the same breath as the
# walk's verdict, before the ownership arm. The fixture's FIFO is
# runner-owned and the ownership arm would pass it under any leg
# placement — the pin discriminates leg DELETION, not leg order; the
# fixture's ownership is what isolates the regularity row from the
# ownership row (#1259 a F6). The gate drive never opens the path —
# the stat family and the [ ! -f ] leg cannot block — the hang point
# is the downstream privileged cp (secure-binary.sh): the copy path
# is e2e-covered, the FIFO hang itself has no e2e arm (#1259 a F9).
rm -f "${_pss_w:?}/home/.opencode/bin/opencode"
mkfifo "${_pss_w:?}/home/.opencode/bin/opencode"
chmod 700 "${_pss_w:?}/home/.opencode/bin/opencode"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF 'not a regular file'; then
    pass "pickup gate: a standing mode-700 FIFO refuses loud (#1180)"
else
    fail "pickup gate must refuse a non-regular (FIFO) leaf (out=$_pss_out) (#1180)"
fi
# unresolvable identity at the CHAIN arm (#1184 cI6): an out-of-home
# candidate skips the in-home ownership arm entirely, so the lazy
# id -u in the chain arm is the FIRST identity read — the identity
# row fires, never the not-owned row asserting a comparison that did
# not run. The chain dirs here are runner-owned (dev), so with the
# identity resolved this same fixture PASSES the ownership arm (the
# out-of-base ALLOW leg above) — the pin discriminates the identity
# split, not the owner rule.
_pss_out="$(_pss_run "$_pss_w/home" "untest-dev965" "$_pss_w/outside/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF "could not be resolved"; then
    pass "pickup gate: unresolvable identity at the chain arm refuses with the precise row (#1184 cI6)"
else
    fail "pickup gate must refuse the unresolvable identity at the chain arm (out=$_pss_out) (#1184 cI6)"
fi
# --- #1166: the pickup content arm (the update twin's sweep) ---------------------
# A whole-home row's persisted baseline keeps the developer home itself
# agent-writable (g+rwxs dirs, g+rw files; pre-#1210 registrations —
# later rows are refused or skipped since #1210): the #965/#1007 arms
# pass the developer's
# OWN binary after an in-place content swap — the content arm refuses
# exactly that shape (the update twin's walk, same semantics: write
# bits on the file or a non-sticky chain dir, and every chain dir
# root- or dev-owned).
mkdir -p "$_pss_w/1166gw" "$_pss_w/1166sticky" "$_pss_w/1166home/.opencode/bin"
chmod 755 "$_pss_w/1166gw" "$_pss_w/1166sticky" "$_pss_w/1166home/.opencode" \
    "$_pss_w/1166home/.opencode/bin"
: >"$_pss_w/1166gw/opencode"
chmod 775 "$_pss_w/1166gw/opencode"
: >"$_pss_w/1166sticky/opencode"
chmod 755 "$_pss_w/1166sticky/opencode"
: >"$_pss_w/1166home/.opencode/bin/opencode"
chmod 755 "$_pss_w/1166home/.opencode/bin/opencode"
chmod 2775 "$_pss_w/1166home"
chmod 1777 "$_pss_w/1166sticky"
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/1166gw/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF 'group- or world-writable'; then
    pass "pickup gate: the group-writable dev-owned file refuses loud (#1166)"
else
    fail "pickup gate must refuse the group-writable file (out=$_pss_out) (#1166)"
fi
# the whole-home content-swap shape itself: a g+rwxs developer home
# (the baseline's own mode), the developer's clean 755 binary inside —
# link walk and ownership arm both pass, the content arm refuses.
_pss_out="$(_pss_run "$_pss_w/1166home" "$(id -un)" "$_pss_w/1166home/.opencode/bin/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_pss_out" | grep -qF 'group- or world-writable'; then
    pass "pickup gate: the whole-home content-swap shape refuses (#1166)"
else
    fail "pickup gate must refuse the whole-home content-swap shape (out=$_pss_out) (#1166)"
fi
_pss_out="$(_pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/1166sticky/opencode" "$STAGEDWRITE")"
if printf '%s' "$_pss_out" | grep -q '^GATE-ALLOW$'; then
    pass "pickup gate: a sticky dir chain passes (the /tmp class) (#1166)"
else
    fail "pickup gate must pass the sticky-dir source (out=$_pss_out) (#1166)"
fi
# --- round b F6: the twin's behavioral owner-rule drive -----------------------------
# The update twin got the stat-wrapper drive in round a; the install
# twin's owner arm was static-only (round b F6). Same idiom through the
# pss_run harness: the wrapper rewrites the merged mode+uid stat for
# the relay dir to a third-party uid (1), the real mode passes
# through — the gate must refuse at every mode shape.
mkdir -p "$_pss_w/1166relay"
chmod 755 "$_pss_w/1166relay"
cp "$_pss_w/home/real/opencode" "$_pss_w/1166relay/opencode"
_b6_bin="$_pss_w/bin1166"
mkdir -p "$_b6_bin"
printf '#!/bin/sh\nRS=%s\n[ "$1" = "-c" ] && [ "$2" = "%%a %%u" ] && [ "$3" = "%s" ] && { m="$($RS -c %%a "$3")"; echo "$m 1"; exit 0; }\nexec "$RS" "$@"\n' \
    "$(command -v stat)" "$_pss_w/1166relay" >"$_b6_bin/stat"
chmod 755 "$_b6_bin/stat"
# round c J1: the twin's completeness row — a silently unwritten wrapper
# would surface as an opaque loop dump instead of this named cause.
[ -x "$_b6_bin/stat" ] ||
    fail "bF6 drive hermetic bin incomplete (stat)"
_b6_bad=""
for _b6_mode in 1777 1700 0700; do
    chmod "$_b6_mode" "$_pss_w/1166relay"
    _b6_out="$( (
        PATH="$_b6_bin:$PATH"
        _pss_run "$_pss_w/home" "$(id -un)" "$_pss_w/1166relay/opencode" "$STAGEDWRITE"
    ))"
    if printf '%s' "$_b6_out" | grep -q '^GATE-REFUSE' &&
        printf '%s' "$_b6_out" | grep -qF 'a directory in its chain is not'; then
        :
    else
        _b6_bad="$_b6_bad mode=$_b6_mode out=$_b6_out"
    fi
done
if [ -z "$_b6_bad" ]; then
    pass "pickup gate: an agent-owned chain dir refuses at every mode shape (round b F6, E1/E2)"
else
    fail "pickup gate must refuse the agent-owned chain dir ($_b6_bad) (round b F6, E1/E2)"
fi
check_live "pickup content-arm log row names mode and chain site (#1166)" "$LIB" \
    -qF 'agent-writable source, mode $_pss_mode at $_pss_cur'
check_live "pickup chain-dir owner refusal row present (round b E1/E2, the update twin)" "$LIB" \
    -qF 'a directory in its chain is not'
check_live "pickup chain-dir owner log row names the dir uid (round b E1/E2)" "$LIB" \
    -qF 'chain dir owner uid'
check_live "pickup gate arms the unresolvable-identity row, fragment 1 (#1184 cI6)" "$LIB" \
    -qF 'developer user ($DEFAULT_USER) could not'
check_live "pickup gate arms the unresolvable-identity row, fragment 2 (#1184 cI6)" "$LIB" \
    -qF 'be resolved, so the ownership checks cannot run'
# call sites: the gate runs BEFORE the menu in the pickup loop and before
# the copy in the official-installer dev-home arm. The loop re-checks
# (#1007 a B2) share the $loc fragment with the pre-prompt gate — count
# them: 3 loop sites (preview #1007 a C1 + pre-prompt + the two y/b-arm
# re-checks make 4) plus the official-installer arm.
_pss_sites=$(live_src "$LIB" | grep -cF 'if ! pickup_source_sane "$loc"; then' || true)
if [ "$_pss_sites" -eq 4 ]; then
    pass "pickup gate call sites: preview + pre-prompt + 2 re-checks ($_pss_sites/4) (#1007 a B2, C1)"
else
    fail "pickup gate call-site count drifted ($_pss_sites/4: preview, pre-prompt,""\
 y re-check, b re-check) (#1007 a B2, C1)"
fi
check_live "pickup gate called in the official-installer dev-home arm (#965 S2)" "$LIB" \
    -qF 'if ! pickup_source_sane "$DEV_HOME/.opencode/bin/opencode"; then'
# B1 coverage-boundary claim (#1166 rewrite): the gate's comment now
# states that the whole-home content-swap shape — accepted as a
# residual by #1007 a/b B1 — is a gate case the content arm refuses.
# The pin greps the EXTRACTED function source (captured-output shape):
# the subject IS a comment line, so the comment-strip riders cannot
# carry it and the sed span keeps comments.
if printf '%s' "$_pss_src" | grep -qF "that shape is a gate case now" &&
    printf '%s' "$_pss_src" | grep -qF "the content arm refuses exactly it"; then
    pass "pickup gate names the #1166 content-arm coverage boundary (#1007 a B1, #1166)"
else
    fail "pickup gate coverage-boundary comment missing the content-arm case (#1007 a B1, #1166)"
fi
# C1: the preview loop runs the same gate and the not-found prompt stops
# claiming a source was never there. The preview block is captured by a
# span anchored on its comment (empty span = the comment is gone = red),
# the gate call inside it is the second leg.
_c1_prev="$(sed -n '/Same gate the deploy phase runs (#1007 a C1)/,/OC_BINARY_FOUND="\$loc"/p' "$LIB")"
if [ -n "$_c1_prev" ] && printf '%s' "$_c1_prev" | grep -qF 'if ! pickup_source_sane "$loc"; then'; then
    pass "preview loop runs the same gate as the deploy (#1007 a C1)"
else
    fail "preview gate call or its anchor comment missing (#1007 a C1)"
fi
check_live "refused prompt wording present (#1007 a C1)" "$LIB" \
    -qF 'opencode binary found but refused (see the skip rows above'
check_live "refusal flag set in the loop arm (#1007 a C1)" "$LIB" \
    -qF '_oc_pickup_refused=true'

# --- A5 chain resolution (#974): the pickup loops never take a wrapper
# chain ---------------------------------------------------------------
# A candidate OUTSIDE the dev home whose symlink chain ends at the kit
# wrapper script is the wrapper too — copying it would deploy
# wrapper-script bytes as the managed binary. The preview loop is driven
# behaviorally (span capture, host literals rewritten to scratch
# fixtures, the OC_BLOCK technique): a two-link chain lands on the
# kit-tree suffix pattern and must be excluded, a chain to a foreign
# binary must still be announced (not over-excluded), and the rewritten
# /usr/local/bin/opencode name keeps both of its #372 I4 forms. The
# deploy pickup loop shares the identical construct — the count pins
# below bind it (the loop's own flow is pinned by the #965/#1007 arms).
_a5_w="$WORK/a5chain"
mkdir -p "$_a5_w/home" "$_a5_w/rootbin" "$_a5_w/syslocal" "$_a5_w/usrbin" \
    "$_a5_w/mid" "$_a5_w/foreign" "$_a5_w/wr/opencode-permissions-kit/bin"
: >"$_a5_w/wr/opencode-permissions-kit/bin/opencode-as-opencode"
chmod 755 "$_a5_w/wr/opencode-permissions-kit/bin/opencode-as-opencode"
: >"$_a5_w/foreign/opencode"
chmod 755 "$_a5_w/foreign/opencode"
# Hermetic bin (tests/AGENTS.md, controlled PATH): the extracted block's
# externals — the display twin's tr and the chain walk's readlink —
# never reach the host PATH.
_a5_bin="$_a5_w/bin"
mkdir -p "$_a5_bin"
_a5_missing=""
for _a5_t in tr readlink; do
    if _a5_tp="$(command -v "$_a5_t" 2>/dev/null)" && [ -n "$_a5_tp" ]; then
        ln -s "$_a5_tp" "$_a5_bin/$_a5_t"
    else
        _a5_missing="$_a5_missing $_a5_t"
    fi
done
[ -z "$_a5_missing" ] ||
    fail "A5 drive hermetic bin incomplete:$_a5_missing"
_a5_prev="$(awk '/^    OC_BINARY_FOUND=""$/{f=1} f{print} f&&/^    done$/{exit}' "$LIB")"
[ -n "$_a5_prev" ] ||
    fail "preview pickup loop extractable by span (A5; the span opens at OC_BINARY_FOUND)"
_a5_prev_rw="$(printf '%s\n' "$_a5_prev" |
    sed -e "s|/root/.opencode/bin/opencode|$_a5_w/rootbin/opencode|g" \
        -e "s|/usr/local/bin/opencode|$_a5_w/syslocal/opencode|g" \
        -e "s|/usr/bin/opencode|$_a5_w/usrbin/opencode|g")"
# The rewrite is verified, not trusted (#497 d N2): no host literal
# survives — a missed literal leaves the eval on host operands.
_a5_lit="$(printf '%s\n' "$_a5_prev_rw" |
    grep -F -e '/root/.opencode' -e '/usr/local/bin/opencode' \
        -e '/usr/bin/opencode' | head -n 1)"
if [ -n "$_a5_prev_rw" ] && [ -z "$_a5_lit" ]; then
    : # rewrite hermetic — a FOREIGN new literal added to the block is
    # neither rewritten nor asserted here (the #497 c M4 residual,
    # recorded at the OCV harness)
else
    fail "A5 preview rewrite sandbox (surviving literal:$_a5_lit)"
fi
_a5_run() {
    sh -c '
        PATH="$1"; export PATH
        DEV_HOME="$3"
        ui_have() { :; }
        ui_add() { :; }
        pickup_source_sane() { return 0; }
        eval "$2"
        printf "FOUND=[%s]\n" "${OC_BINARY_FOUND:-}"
    ' _ "$_a5_bin" "$_a5_prev_rw" "$_a5_w/home"
}
# chain to the kit wrapper (two links, the candidate itself a symlink):
# excluded, nothing announced
ln -s "$_a5_w/wr/opencode-permissions-kit/bin/opencode-as-opencode" "$_a5_w/mid/opencode"
ln -s "$_a5_w/mid/opencode" "$_a5_w/usrbin/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[]" ]; then
    pass "A5: a candidate chained onto the kit wrapper is never announced (#974 A5)"
else
    fail "A5 wrapper-chain candidate must not be announced (out=$_a5_out)"
fi
# chain to a FOREIGN binary: still announced — the exclusion must not
# widen past the kit wrapper
ln -sf "$_a5_w/foreign/opencode" "$_a5_w/mid/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[$_a5_w/usrbin/opencode]" ]; then
    pass "A5: a chain to a foreign binary is still announced (not over-excluded)"
else
    fail "A5 foreign-chain candidate must stay a pickup source (out=$_a5_out)"
fi
# the rewritten /usr/local/bin/opencode name keeps its #372 I4 forms:
# wrapper SYMLINK excluded — the loop falls through to the still-planted
# foreign chain (arm 2), which is announced
ln -sf "$_a5_w/wr/opencode-permissions-kit/bin/opencode-as-opencode" "$_a5_w/syslocal/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[$_a5_w/usrbin/opencode]" ]; then
    pass "A5: the /usr/local/bin/opencode wrapper symlink stays excluded (#372 I4, chain-resolved)"
else
    fail "A5 wrapper-symlink exclusion regressed (out=$_a5_out)"
fi
# ...a REAL file there is a valid pickup source (issue #372 I4)
rm -f "${_a5_w:?}/syslocal/opencode"
: >"$_a5_w/syslocal/opencode"
chmod 755 "$_a5_w/syslocal/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[$_a5_w/syslocal/opencode]" ]; then
    pass "A5: a real file at /usr/local/bin/opencode stays a pickup source (#372 I4)"
else
    fail "A5 real-file pickup at the system name regressed (out=$_a5_out)"
fi
# plain non-dev-home candidate (no chain): announced — the resolution
# must not swallow plain files
: >"$_a5_w/rootbin/opencode"
chmod 755 "$_a5_w/rootbin/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[$_a5_w/rootbin/opencode]" ]; then
    pass "A5: a plain non-dev-home candidate is still announced"
else
    fail "A5 plain candidate must stay a pickup source (out=$_a5_out)"
fi
# readlink-failure leg (#1117 a B1, a-C7's live shape): the readlink
# COMMAND itself fails while -x passes — the printf fallback keeps the
# raw candidate name and the literal exclusion decides both ways. The
# rootbin fixture from the plain arm is removed first (it precedes
# syslocal in the candidate order and would win the break), and the
# usrbin foreign chain from the chain arms with it.
rm -f "${_a5_w:?}/rootbin/opencode" "${_a5_w:?}/usrbin/opencode"
rm -f "${_a5_bin:?}/readlink"
printf '#!/bin/sh\nexit 1\n' >"$_a5_bin/readlink"
ln -sf "$_a5_w/wr/opencode-permissions-kit/bin/opencode-as-opencode" "$_a5_w/syslocal/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[]" ]; then
    pass "A5: readlink failure, wrapper symlink still excluded via the literal arm (#1117 a B1)"
else
    fail "A5 readlink-failure exclusion arm broken (out=$_a5_out)"
fi
rm -f "${_a5_w:?}/syslocal/opencode"
: >"$_a5_w/syslocal/opencode"
chmod 755 "$_a5_w/syslocal/opencode"
_a5_out="$(_a5_run)" || true
if [ "$_a5_out" = "FOUND=[$_a5_w/syslocal/opencode]" ]; then
    pass "A5: readlink failure, real file still announced via the literal arm (#1117 a B1)"
else
    fail "A5 readlink-failure pickup arm broken (out=$_a5_out)"
fi
_a5_rl="$(command -v readlink 2>/dev/null)" && ln -sf "$_a5_rl" "$_a5_bin/readlink"
[ -n "$_a5_rl" ] || fail "A5 drive readlink restore failed"
# the deploy pickup loop carries the IDENTICAL construct — count pins
# (a deletion or a scope weakening reds; the shared literal exclusion
# keeps its own #372 I4 count pin above).
_a5_loops="$(live_src "$LIB" |
    grep -cF '*/opencode-permissions-kit/bin/opencode-as-opencode) _oc_loc_wrapper=1 ;;' || true)"
_a5_conds="$(live_src "$LIB" | grep -cF '[ -x "$loc" ] && [ "$_oc_loc_wrapper" = 0 ] &&' || true)"
if [ "$_a5_loops" = 2 ] && [ "$_a5_conds" = 2 ]; then
    pass "A5 chain resolution wired in both pickup loops (preview + deploy) (#974 A5)"
else
    fail "A5 construct count drifted (loops=$_a5_loops/2 conds=$_a5_conds/2) (#974 A5)"
fi

# B3: the plan-phase backend readers take the LAST occurrence (the stable
# merge preserves duplicate lines a hand-edit leaves behind — without the
# tail a duplicated key yields a two-line value the case cannot match).
# The reader is a backslash continuation (key line, then the guarded
# pipe), so the sweep joins continuations BEFORE grepping (the house
# continuation-join idiom) and binds each key to its tail -1 pipe — a
# bare tail count cannot discriminate (other pre-existing readers share
# the shape).
_b3_j="$(live_src "$LIB" | sed 's/\\$//' | tr '\n' ' ')"
_b3_n=0
for _b3_key in CONTAINER_BACKEND OPENCODE_DOCKER_HOST OPENCODE_PODMAN_SOCKET; do
    if printf '%s' "$_b3_j" |
        grep -qE "${_b3_key}=//p' /etc/opencode-permissions-kit/install\.conf[[:space:]]+2>/dev/null \| tail -1"; then
        _b3_n=$((_b3_n + 1))
    else
        fail "backend reader for $_b3_key lost its tail -1 (#1007 a B3)"
    fi
done
if [ "$_b3_n" -eq 3 ]; then
    pass "backend readers take the last occurrence (3/3: _be, _dh, _ps, continuation-joined) (#1007 a B3)"
else
    fail "backend reader tail -1 count drifted ($_b3_n/3) (#1007 a B3)"
fi
# VERSION row reader: site-scoped span pin (the _ekv line + its pipe
# continuation, joined) — since #1160 a S1 the reader carries the
# family stderr guard between operand and pipe (the sixth family site,
# the round-a census correction). The span pins guard → tail -1 in
# sequence, site-tied by the _ekv extraction anchor: a guard loss or a
# tail loss reds HERE, not vacuously at some other guarded site (the
# first draft grepped the whole-file join, where every sibling's
# 2>/dev/null | tail -1 satisfied the shape — cycle-v1 finding).
_b3v_span="$(live_src "$LIB" | grep -A1 -F "_ekv=\$(sed -n 's/^VERSION=//p'" | tr '\n' ' ')"
_b3v_n=0
if printf '%s' "$_b3v_span" |
    grep -qE '2>/dev/null[[:space:]]*\|[[:space:]]+tail -1'; then
    _b3v_n=1
fi
if [ "$_b3v_n" -eq 1 ]; then
    pass "VERSION row reader takes the last occurrence, guarded (#1160 a S1)"
else
    fail "VERSION row reader lost its tail -1 or its stderr guard (#1160 a S1)"
fi
# #1115 floor (round a S1): the VERSION row reader carries the family
# stderr guard — an unreadable conf reads empty into the ui_atten row
# below instead of leaking sed's stderr. Site-tied needle over the
# shipped bytes; the /etc literal is the assertion's subject (bound:
# shipped-bytes pin, the shipped line carries the literal operand).
check_live "the VERSION row reader carries the family stderr guard (#1160 a S1)" \
    "$LIB" -qF "sed -n 's/^VERSION=//p' /etc/opencode-permissions-kit/install.conf 2>/dev/null"

# --- B2 adjacency pins (#1007 b C1): the re-checks bind to their copies ---
# The round-a count pin sees deletions, not reorders: a re-check hoisted
# above the menu re-opens the scan-then-act window with the count at 4/4.
# Per-arm spans bind the order instead — within each arm the re-check
# must precede the privileged copy, and its refusal must carry the
# `continue` that skips the copy (and the #1007 b A1 flag).
_pss_order_ok=1
for _pss_arm in y b; do
    _pss_arm_src="$(sed -n "/^                ${_pss_arm})\$/,/;;\$/p" "$LIB")"
    _pss_rc_line="$(printf '%s\n' "$_pss_arm_src" | grep -n 'pickup_source_sane "\$loc"' | head -1 | cut -d: -f1)"
    _pss_cp_line="$(printf '%s\n' "$_pss_arm_src" | grep -n 'copy_binary_atomic "\$loc"' | head -1 | cut -d: -f1)"
    if [ -z "$_pss_rc_line" ] || [ -z "$_pss_cp_line" ] || [ "$_pss_rc_line" -ge "$_pss_cp_line" ]; then
        _pss_order_ok=0
        fail "the ${_pss_arm}-arm re-check must precede its privileged copy (#1007 b C1)"
    fi
    if ! printf '%s\n' "$_pss_arm_src" | sed -n "1,${_pss_cp_line:-1}p" | grep -qE '^[[:space:]]*continue[[:space:]]*$'; then
        _pss_order_ok=0
        fail "the ${_pss_arm}-arm re-check refusal must skip the copy (continue before the copy) (#1007 b C1)"
    fi
done
if [ "$_pss_order_ok" -eq 1 ]; then
    pass "re-check adjacency in both arms: re-check → continue-guard → copy, in order (#1007 b C1)"
fi
# C3: the preview's refusal must SKIP the candidate (the continue inside
# the captured span) — deleting just that line re-opens round-a C1.
# Line-anchored (#1007 c A5/B2): the bare-word form would pass vacuously
# once a comment inside the span mentions the word.
if printf '%s' "$_c1_prev" | grep -qE '^[[:space:]]*continue[[:space:]]*$'; then
    pass "preview skip-on-refusal carries the continue (#1007 b C3)"
else
    fail "the preview gate refusal must skip the candidate (continue) (#1007 b C3)"
fi
# A1: the refusal flag rides ALL THREE refusal arms (pre-prompt + the two
# re-checks) — the count discriminates the arms a presence pin cannot.
_oc_flag_n=$(live_src "$LIB" | grep -cF '_oc_pickup_refused=true' || true)
if [ "$_oc_flag_n" -eq 3 ]; then
    pass "refusal flag set in all 3 refusal arms ($_oc_flag_n/3) (#1007 b A1)"
else
    fail "refusal flag arm count drifted ($_oc_flag_n/3: pre-prompt, y re-check, b re-check) (#1007 b A1)"
fi
check_live "refused prompt names the refusal causes (#1007 b A3, #1166, round c I5/d K1, #1184 cI6, 1265 a B3)" "$LIB" \
    -qF 'a non-regular source, foreign owner, an unresolvable'
check_live "refused prompt names the refusal causes, wrap fragment 2" "$LIB" \
    -qF 'agent-writable source, a chain directory'

# --- issue #1073: the pickup render family — candidate display twins ----------
# Every transcript render of the binary-pickup candidate ($loc /
# $_pss_loc) names it through the #921 path-allowlist display twin: the
# candidate derives from $DEV_HOME, the un-gated getent home, and the
# pickup gates (pickup_source_sane / dev_home_sane) are
# containment/symlink walks with no charset gate, so a hand-edited
# root-owned passwd home with control bytes passed the gate and rode the
# preview/prompt/copy/refusal rows raw. Arm pins for the twins
# (site-unique), row pins per render fragment (wrapped rows per wrap
# fragment), behavioral ESC drives per surface: the refusal rows via the
# #965 _pss_run harness (planted candidates), the prompt row via the
# _yes_no_backup_menu seam, the copy rows via a copy_binary_atomic stub
# on the extracted deploy loop — the pr-01072 B4 reachability constraint
# does NOT apply (the SYSTEM_BIN reuse arm pre-sets opencode_found but
# does not exit — the loop runs unconditionally after it) (pr-01079 a C1).
# The plan-preview row's drive is DECLINED per the pin-cost budget (LOW
# row; the issue names no seam for it; a do_plan_phase drive would be a
# ~45-line fixture — the arm + row pins carry it, accepted residual).
check_live "install arms the pickup gate refusal rows with a candidate display twin (#1073)" \
    "$LIB" -qF '_pss_loc_disp="$(printf'
# the two loops share one twin spelling — the loop arms pin by count
_oc1073_twins=$(live_src "$LIB" | grep -cF '_oc_loc_disp="$(printf' || true)
if [ "$_oc1073_twins" -eq 2 ]; then
    pass "install arms both pickup loops with the candidate display twin ($_oc1073_twins/2) (#1073)"
else
    fail "install loop twin arm count drifted ($_oc1073_twins/2: plan preview, deploy pickup) (#1073)"
fi
# Row pins per render fragment (the wrapped rows pinned per wrap fragment
# — a contiguity needle would red on the dq-splice wrap itself).
check_live "preview row renders the candidate twin (#1073)" "$LIB" \
    -qF 'opencode binary" "$_oc_loc_disp — will be secured under the kit"'
check_live "pickup prompt row renders the candidate twin — wrap fragment 1 (#1073)" "$LIB" \
    -qF 'opencode binary found at $_oc_loc_disp. Copy to system path""\'
check_live "pickup prompt row renders the candidate twin — wrap fragment 2 (#1073)" "$LIB" \
    -qF ' and secure with wrapper?")'
check_live "gate link-refusal warn renders the candidate twin — wrap fragment (#1073)" "$LIB" \
    -qF 'skip $_pss_loc_disp — a symlink in the chain to it (user-managed), or the""\'
check_live "gate link-refusal log renders the candidate twin (#1073)" "$LIB" \
    -qF 'binary pickup skipped (link in the chain or gate unavailable): $_pss_loc_disp'
check_live "gate foreign-owner warn renders the candidate twin — wrap fragment (#1073)" "$LIB" \
    -qF 'skip $_pss_loc_disp — not owned by the developer user ($DEFAULT_USER):""\'
check_live "gate foreign-owner log renders the candidate twin (#1073)" "$LIB" \
    -qF 'expected $_pss_dev_uid): $_pss_loc_disp'
# the y and b arms carry byte-identical error/log twins — the pairs pin
# by count (2), the b-arm's backup-note suffix pins singly.
_oc1073_failed=$(live_src "$LIB" | grep -cF 'binary copy FAILED: $_oc_loc_disp -> $SYSTEM_BIN' || true)
if [ "$_oc1073_failed" -eq 2 ]; then
    pass "copy FAILED rows render the candidate twin in both arms ($_oc1073_failed/2) (#1073)"
else
    fail "copy FAILED twin count drifted ($_oc1073_failed/2: y arm, b arm) (#1073)"
fi
_oc1073_copied=$(live_src "$LIB" | grep -cF 'log "binary copied: $_oc_loc_disp -> $SYSTEM_BIN' || true)
if [ "$_oc1073_copied" -eq 2 ]; then
    pass "binary copied rows render the candidate twin in both arms ($_oc1073_copied/2) (#1073)"
else
    fail "binary copied twin count drifted ($_oc1073_copied/2: y arm, b arm) (#1073)"
fi
_oc1073_errwrap=$(live_src "$LIB" | grep -cF 'binary $_oc_loc_disp""\' || true)
if [ "$_oc1073_errwrap" -eq 2 ]; then
    pass "copy error rows render the candidate twin — wrap fragment in both arms ($_oc1073_errwrap/2) (#1073)"
else
    fail "copy error wrap-fragment count drifted ($_oc1073_errwrap/2: y arm, b arm) (#1073)"
fi
check_live "b-arm copied row carries the backup note (#1073)" "$LIB" \
    -qF 'binary copied: $_oc_loc_disp -> $SYSTEM_BIN ($_ocb_bk)'

# ESC drive 1 — the gate refusal rows over a hostile candidate (the
# #1007 refusal-arm fixtures are the in-file model). The identity
# arm's capture holds ONLY the gate's refusal rows (the walk passed
# silently before the identity refusal), so the no-raw-byte assert runs
# over the whole capture; the unresolvable DEFAULT_USER drives the
# #1184 cI6 identity row (the precise edge split — the not-owned
# comparison never asserts on this shape; no second account needed).
# The planted-symlink arm asserts the scrubbed rows positively;
# dev_home_sane's own walk WARNING rows render through display twins
# since #1076 pr 3 (staged-write.sh — scrubbed _dhs_base_show/
# _dhs_path_show, C0+DEL; formerly a raw #1056 population row), so a
# whole-capture no-ESC assert would hold by construction and none runs.
_1073_home="$WORK/pss1073/ho$(printf '\033')me"
mkdir -p "${_1073_home:?}/.opencode/bin"
cp "$_pss_w/home/real/opencode" "${_1073_home:?}/.opencode/bin/opencode"
_1073_loc="${_1073_home}/.opencode/bin/opencode"
_1073_disp="$(printf '%s' "$_1073_loc" | tr -c 'A-Za-z0-9_./-' '?')"
_1073_idrow="skip $_1073_disp — the developer user (untest-dev1073) could not be resolved"
_1073_out="$(_pss_run "$_1073_home" "untest-dev1073" "$_1073_loc" "$STAGEDWRITE")"
if printf '%s' "$_1073_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_1073_out" | grep -qF "$_1073_idrow" &&
    printf '%s' "$_1073_out" | grep -qF "developer identity unresolvable: untest-dev1073): $_1073_disp" &&
    ! printf '%s' "$_1073_out" | grep -q "$(printf '\033')"; then
    pass "pickup gate: ESC-byte candidate renders the scrubbed twin on the identity refusal (#1073, #1184 cI6)"
else
    fail "pickup gate identity-refusal ESC drive broken (out=$(printf '%s' "$_1073_out" | tr -d '\000-\037\177')) (#1073, #1184 cI6)"
fi
rm -f "${_1073_home:?}/.opencode/bin/opencode"
cp "$_pss_w/home/real/opencode" "${_1073_home:?}/.opencode/real-opencode"
ln -s "${_1073_home}/.opencode/real-opencode" "${_1073_home:?}/.opencode/bin/opencode"
_1073_out="$(_pss_run "$_1073_home" "$(id -un)" "$_1073_loc" "$STAGEDWRITE")"
if printf '%s' "$_1073_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_1073_out" | grep -qF "skip $_1073_disp — a symlink in the chain to it" &&
    printf '%s' "$_1073_out" | grep -qF "gate unavailable): $_1073_disp"; then
    pass "pickup gate: ESC-byte candidate renders the scrubbed twin on the link refusal (#1073)"
else
    fail "pickup gate link-refusal ESC drive broken (out=$(printf '%s' "$_1073_out" | tr -d '\000-\037\177')) (#1073)"
fi
rm -f "${_1073_home:?}/.opencode/bin/opencode" "${_1073_home:?}/.opencode/real-opencode"

# ESC drives 2–5 — the deploy pickup loop (prompt row + copy rows). The
# loop is extracted by span (the LAST `for loc in` — the preview loop
# carries the identical header, so tail -1; the end anchor is the loop's
# own 4-space done) and driven with the REAL gate (the _pss_src capture
# plus staged-write.sh) and seam stubs. The menu stub prints its prompt
# row to stderr and answers via stdout (the $() seam); the copy/shadow
# stubs log their RAW argv to a separate operand fd — splitting the
# channels keeps the raw operand bytes OUT of the transcript capture
# (the no-raw-byte assert stays whole-capture) while the operand log
# proves the twin never became an operand (raw stays every operand).
# Extraction is rc-guarded at every leg (pr-01079 a B1): a drifted lib
# must come back EMPTY with a nonzero rc — the caller fails loud as a
# counted row — never abort the suite mid-run under set -e (the
# unguarded shape died in a raw sed error before this block's own fail
# row). The span returns through the eval-indirection out-var so the
# B1 drift drive can exercise the guard without clobbering the real
# span the drives consume.
_p1073_extract() { # <lib-source> <out-var> — rc nonzero when not extractable
    _p1073_start="$(grep -n '^    for loc in "\$DEV_HOME' "$1" | tail -1 | cut -d: -f1)" || true
    [ -n "$_p1073_start" ] || return 1
    _p1073_rel="$(sed -n "${_p1073_start},\$p" "$1" | grep -nm1 '^    done$' | cut -d: -f1)" || true
    [ -n "$_p1073_rel" ] || return 1
    _p1073_span="$(sed -n "${_p1073_start},$((_p1073_start + _p1073_rel - 1))p" "$1")" || true
    [ -n "$_p1073_span" ] || return 1
    eval "$2=\$_p1073_span"
    return 0
}
_p1073_loop=""
_p1073_extract "$LIB" _p1073_loop || true
if [ -n "$_p1073_loop" ] &&
    printf '%s' "$_p1073_loop" | grep -qF '_yes_no_backup_menu' &&
    printf '%s' "$_p1073_loop" | grep -qF 'copy_binary_atomic "$loc"'; then
    pass "deploy pickup loop extractable by span (header + arms ride the capture) (pr-01079 a B1)"
else
    fail "deploy pickup loop not extractable by span — drives run empty and red below (pr-01079 a B1)"
fi
# B1's own discrimination drive: a drifted lib (the loop header gone)
# must come back EMPTY with a nonzero rc — the abort shape this guard
# closes would die before this line under set -e.
_p1073_drift="$WORK/p1073-drifted-lib.sh"
grep -v '^    for loc in "\$DEV_HOME' "$LIB" >"${_p1073_drift:?}"
_p1073_b1_rc=0
_p1073_b1_span=""
_p1073_extract "$_p1073_drift" _p1073_b1_span || _p1073_b1_rc=$?
if [ "$_p1073_b1_rc" -ne 0 ] && [ -z "$_p1073_b1_span" ]; then
    pass "loop extraction fails loud (nonzero rc + empty span) on a drifted lib (pr-01079 a B1)"
else
    fail "loop extraction drift arm broken (rc=$_p1073_b1_rc, span=${#_p1073_b1_span}) (pr-01079 a B1)"
fi
_p1073_w="$WORK/p1073"
_p1073_home="${_p1073_w:?}/ho$(printf '\033')me"
mkdir -p "${_p1073_home:?}/.opencode/bin" "${_p1073_w:?}/sysbin" "${_p1073_w:?}/backup"
# #1166: the pickup content arm reads MODE BITS along the whole chain —
# pin them explicitly (a umask-002 agent shell creates 775 dirs and the
# gate would refuse the fixture's clean candidates; cp preserves 755).
chmod 755 "${_p1073_w:?}" "${_p1073_w:?}/sysbin" "${_p1073_w:?}/backup" \
    "${_p1073_home:?}" "${_p1073_home:?}/.opencode" "${_p1073_home:?}/.opencode/bin"
cp "$_pss_w/home/real/opencode" "${_p1073_home:?}/.opencode/bin/opencode"
_p1073_loc="${_p1073_home}/.opencode/bin/opencode"
_p1073_disp="$(printf '%s' "$_p1073_loc" | tr -c 'A-Za-z0-9_./-' '?')"
_p1073_sys="${_p1073_w}/sysbin/opencode"
: >"${_p1073_w:?}/operands.log"
_p1073_run() { # <answer> <copy-mode: fail|ok> — drives the extracted loop
    sh -c '
        _ans="$2"
        _copymode="$3"
        DEV_HOME="$6"
        DEFAULT_USER="$7"
        SYSTEM_BIN="$8"
        BACKUP_DIR="$9"
        opencode_found=false
        _oc_pickup_refused=false
        [ -z "$5" ] || . "$5"
        eval "$4"
        ui_warn() { printf "ui_warn: %s\n" "$*" >&2; }
        log() { printf "log: %s\n" "$*" >&2; }
        echo() { printf "echo: %s\n" "$*" >&2; }
        _yes_no_backup_menu() { printf "menu: %s\n" "$1" >&2; printf "%s\n" "$_ans"; }
        copy_binary_atomic() { printf "copy: %s -> %s\n" "$1" "$2" >&3; [ "$_copymode" = ok ]; }
        secure_binary() { printf "secure: %s\n" "$1" >&3; }
        remove_shadow_binary() { printf "shadow: %s\n" "$1" >&3; }
        sudo() { :; }
        eval "$1"
    ' _ "$_p1073_loop" "$1" "$2" "$_pss_src" "$STAGEDWRITE" \
        "$_p1073_home" "$(id -un)" "$_p1073_sys" "${_p1073_w:?}/backup" \
        2>&1 3>>"${_p1073_w:?}/operands.log"
}
# arm 2 — the prompt row over the menu seam; the n-arm's exit 1 is the
# arm-completion marker and no copy arm may fire.
_p1073_rc=0
_p1073_out="$(_p1073_run n fail)" || _p1073_rc=$?
if [ "$_p1073_rc" -eq 1 ] &&
    printf '%s' "$_p1073_out" | grep -qF "menu: opencode binary found at $_p1073_disp. Copy to system path" &&
    printf '%s' "$_p1073_out" | grep -qF 'echo: Aborted.' &&
    ! printf '%s' "$_p1073_out" | grep -q "$(printf '\033')"; then
    pass "pickup prompt row renders the scrubbed twin over the menu seam (#1073)"
else
    fail "pickup prompt ESC drive broken (rc=$_p1073_rc out=$(printf '%s' "$_p1073_out" | tr -d '\000-\037\177')) (#1073)"
fi
# arm 3 — the y-arm copy-failure rows: the scrubbed error echo + FAILED
# log, the raw candidate as the copy OPERAND (never the twin).
_p1073_rc=0
_p1073_out="$(_p1073_run y fail)" || _p1073_rc=$?
_p1073_ops="$(cat "${_p1073_w:?}/operands.log")"
if [ "$_p1073_rc" -eq 1 ] &&
    printf '%s' "$_p1073_out" | grep -qF "echo: error: copying the opencode binary $_p1073_disp ->" &&
    printf '%s' "$_p1073_out" | grep -qF "log: binary copy FAILED: $_p1073_disp ->" &&
    ! printf '%s' "$_p1073_out" | grep -q "$(printf '\033')" &&
    printf '%s' "$_p1073_ops" | grep -qF "copy: $_p1073_loc ->" &&
    ! printf '%s' "$_p1073_ops" | grep -qF "copy: $_p1073_disp"; then
    pass "y-arm copy-failure rows render the scrubbed twin; the raw candidate stays the operand (#1073)"
else
    fail "pickup y-arm copy-failure ESC drive broken (rc=$_p1073_rc out=$(printf '%s' "$_p1073_out" | tr -d '\000-\037\177')) (#1073)"
fi
# arm 4 — the y-arm success row, operand integrity on copy + shadow.
_p1073_rc=0
_p1073_out="$(_p1073_run y ok)" || _p1073_rc=$?
_p1073_ops="$(cat "${_p1073_w:?}/operands.log")"
if [ "$_p1073_rc" -eq 0 ] &&
    printf '%s' "$_p1073_out" | grep -qF "log: binary copied: $_p1073_disp -> $_p1073_sys" &&
    ! printf '%s' "$_p1073_out" | grep -q "$(printf '\033')" &&
    printf '%s' "$_p1073_ops" | grep -qF "shadow: $_p1073_loc" &&
    ! printf '%s' "$_p1073_ops" | grep -qF "shadow: $_p1073_disp"; then
    pass "y-arm copied row renders the scrubbed twin; copy + shadow keep the raw operand (#1073)"
else
    fail "pickup y-arm copy-success ESC drive broken (rc=$_p1073_rc out=$(printf '%s' "$_p1073_out" | tr -d '\000-\037\177')) (#1073)"
fi
# arm 5 — the b-arm success row with the backup note; the backup cp is
# the REAL cp (raw operand) — its output file is the evidence.
_p1073_rc=0
_p1073_out="$(_p1073_run b ok)" || _p1073_rc=$?
if [ "$_p1073_rc" -eq 0 ] &&
    printf '%s' "$_p1073_out" | grep -qF "log: binary copied: $_p1073_disp -> $_p1073_sys (Backup saved.)" &&
    ! printf '%s' "$_p1073_out" | grep -q "$(printf '\033')" &&
    [ -f "${_p1073_w:?}/backup/opencode-binary" ]; then
    pass "b-arm copied row renders the scrubbed twin + backup note; the backup cp ran on the raw operand (#1073)"
else
    fail "pickup b-arm ESC drive broken (rc=$_p1073_rc out=$(printf '%s' "$_p1073_out" | tr -d '\000-\037\177')) (#1073)"
fi

# Structural riders for the arms whose behavioral legs live on sibling
# shapes: the heredoc staging guard, the DDEV warn arms and the install-side
# probe-skip arms each redden on deletion (L6: every construct owes a pin
# that reddens when exactly it is removed).
check_live "install.conf heredoc staging guard present (#902 sweep)" "$LIB" -qF '<<EOF || {'
check_live "install.conf heredoc flip guard present (#902 sweep)" "$LIB" -qF 'install.conf flip failed'
check_live "DDEV_EXPORTED stamp warn arm present (#902 sweep)" "$LIB" \
    -qF 'could not stamp DDEV_EXPORTED=1 into install.conf'
check_live "DDEV_EXPORTED carry warn arm present (#902 sweep)" "$LIB" \
    -qF 'could not carry DDEV_EXPORTED=1 into install.conf'
check_live "shell-warn hook probe-skip arm present (#902 sweep)" "$LIB" \
    -qF 'could not probe $cf for the shell-warn hook (grep rc=$_sw_probe_rc)'
check_live "ddev hook probe-skip arm present (#902 sweep)" "$LIB" \
    -qF 'could not probe $cf for the ddev hook (grep rc=$_dv_probe_rc)'
check_live "PATH probe-skip arm present (#902 sweep)" "$LIB" \
    -qF 'could not probe $cf for the opk PATH export (grep rc=$_path_probe_rc)'

# --- #1075 Tier A: the paste-me placeholderization + the shadow-binary row --------
# The #952 S2 paste-me rows and the pr-01079 shadow-binary transcript row:
# pins + drives. The commissioned #952 shape is the <roots> FALLBACK
# spelling: the EMPTY case used to render a broken bare command and now
# shows the template; a CONFIGURED value still renders — it is the
# developer's own typed input echoed to their own operator (control bytes
# cannot ride the sanctioned writer: project_path_sane refuses them,
# #670 a L2; quotes/backticks/$ in a typed root stay a LOW residual graded
# by #952's own dampener — developer-typed, not agent-planted).
check_live "gap-warn paste-me row carries the <roots> template (#952 S2)" "$LIB" \
    -qF 'registry $DEFAULT_USER ${PROJECTS_ROOTS:-<roots>}'
check_live "export paste-me row carries the <roots> template (#952 S2)" "$LIB" \
    -qF 'export $DEFAULT_USER ${PROJECTS_ROOTS:-<roots>}'
check_absent "no bare \$PROJECTS_ROOTS spelling remains in the gap-warn paste-me row (#952 S2)" \
    "$LIB" -qF 'registry $DEFAULT_USER $PROJECTS_ROOTS"'
# Drive: the gap-warn function extracted by span (the _f18 nested-function
# shape). Leg 1 — empty roots: the row renders the <roots> template. Leg
# 2 — configured roots: the row renders the developer's own paste-me
# command (the row's purpose; the both-ways contract of the fallback
# spelling).
_gap_src="$(sed -n '/^    _ddev_mig_gap_warn() {/,/^    }$/p' "$LIB")"
if [ -n "$_gap_src" ]; then
    _gap_rc=0
    _gap_out=$(sh -c '
        eval "$1"
        DEFAULT_USER=gap-dev
        PROJECTS_ROOTS=""
        ddev_migrate_gap() { printf "3 5 2"; }
        ui_warn() { printf "ui_warn: %s\n" "$*"; }
        ui_detail() { printf "ui_detail: %s\n" "$*"; }
        log() { :; }
        _ddev_mig_gap_warn
    ' _ "$_gap_src" 2>&1) || _gap_rc=$?
    if [ "$_gap_rc" -eq 0 ] &&
        printf '%s' "$_gap_out" | grep -qF "ddev-migrate registry gap-dev <roots>"; then
        pass "gap-warn: empty roots render the <roots> template in the paste-me row (#952 S2)"
    else
        fail "gap-warn <roots> template leg failed (rc=$_gap_rc out=$(printf '%s' "$_gap_out" | tr -d '\000-\037\177')) (#952 S2)"
    fi
    _gap_out=$(sh -c '
        eval "$1"
        DEFAULT_USER=gap-dev
        PROJECTS_ROOTS="/srv/some-project-area-max-mustermann/a"
        ddev_migrate_gap() { printf "3 5 2"; }
        ui_warn() { printf "ui_warn: %s\n" "$*"; }
        ui_detail() { printf "ui_detail: %s\n" "$*"; }
        log() { :; }
        _ddev_mig_gap_warn
    ' _ "$_gap_src" 2>&1) || _gap_rc=$?
    if [ "$_gap_rc" -eq 0 ] &&
        printf '%s' "$_gap_out" | grep -qF "ddev-migrate registry gap-dev /srv/some-project-area-max-mustermann/a"; then
        pass "gap-warn: configured roots render the developer's own paste-me command (#952 S2 both-ways contract)"
    else
        fail "gap-warn set-value leg failed (rc=$_gap_rc out=$(printf '%s' "$_gap_out" | tr -d '\000-\037\177')) (#952 S2)"
    fi
else
    fail "_ddev_mig_gap_warn extractable (#952 S2 drive skipped)"
fi
# The shadow-binary row: the pickup candidate $1 rides the success echo
# through the display twin (pr-01079 ledger line); the log arm is
# handled by the log() channel scrub (the #1076 pr 1 decision — no
# raw-log boundary). Extraction drive (the
# _f18 shape), REAL cp into the scratch BACKUP_DIR — the backup claim is
# outcome-bearing — sudo stubbed (the rm is not the drive's subject).
_rsb_src="$(sed -n '/^    remove_shadow_binary() {/,/^    }$/p' "$LIB")"
check_live "shadow-binary row arms the candidate display twin (#1075 Tier A, pr-01079 ledger line)" \
    "$LIB" -Fq '_rsb_disp="$(printf'
check_live "shadow-binary success row renders the display twin (#1075 Tier A; backup operand twin #1076 pr 2)" \
    "$LIB" -Fq 'Removed user-local copy: $_rsb_disp (backup: $_backup_dir_disp/opencode-binary)'
if [ -n "$_rsb_src" ]; then
    _rsb_w="$WORK/rsb1075"
    mkdir -p "$_rsb_w/bk" "$_rsb_w/ho$(printf '\033')st/.opencode/bin"
    : >"$_rsb_w/ho$(printf '\033')st/.opencode/bin/opencode"
    _rsb_rc=0
    _rsb_out=$(sh -c '
        eval "$1"
        BACKUP_DIR="$2"
        log() { :; }
        _bk_fail() { printf "bk_fail: %s\n" "$*"; }
        sudo() { :; }
        remove_shadow_binary "$3"
    ' _ "$_rsb_src" "$_rsb_w/bk" "$_rsb_w/ho$(printf '\033')st/.opencode/bin/opencode" 2>&1) || _rsb_rc=$?
    if [ "$_rsb_rc" -eq 0 ] &&
        printf '%s' "$_rsb_out" | grep -qF "Removed user-local copy: $_rsb_w/ho?st/.opencode/bin/opencode" &&
        ! printf '%s' "$_rsb_out" | grep -q "$(printf '\033')" &&
        [ -f "${_rsb_w:?}/bk/opencode-binary" ]; then
        pass "shadow-binary: ESC-named candidate renders the scrubbed twin, the backup cp ran on the raw operand (#1075 Tier A)"
    else
        fail "shadow-binary ESC drive broken (rc=$_rsb_rc out=$(printf '%s' "$_rsb_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
    fi
    # #1254: the rm's rc rides the rows — a failed removal (sudo stub
    # refusing) must not print the removal claim, must warn with the
    # backup named, and must return 0 (the install continues; the backup
    # stands). Same extraction drive as the success arm above; the scrub
    # needle re-derives from the same ESC-bearing candidate.
    _rsb_rc=0
    _rsb_out=$(sh -c '
        eval "$1"
        BACKUP_DIR="$2"
        log() { :; }
        _bk_fail() { printf "bk_fail: %s\n" "$*"; }
        sudo() { return 1; }
        remove_shadow_binary "$3"
    ' _ "$_rsb_src" "$_rsb_w/bk" "$_rsb_w/ho$(printf '\033')st/.opencode/bin/opencode" 2>&1) || _rsb_rc=$?
    if [ "$_rsb_rc" -eq 0 ] &&
        printf '%s' "$_rsb_out" | grep -qF "could not remove the user-local copy: $_rsb_w/ho?st/.opencode/bin/opencode" &&
        ! printf '%s' "$_rsb_out" | grep -qF "Removed user-local copy" &&
        [ -f "${_rsb_w:?}/bk/opencode-binary" ]; then
        pass "shadow-binary: a failed removal warns with the backup named, never claims it, install continues (#1254)"
    else
        fail "shadow-binary failing arm broken (rc=$_rsb_rc out=$(printf '%s' "$_rsb_out" | tr -d '\000-\037\177')) (#1254)"
    fi
    rm -rf "${_rsb_w:?}"
else
    fail "remove_shadow_binary extractable (#1075 Tier A drive skipped)"
fi

# --- #1254: the legacy cli name removal rides its rc (install arm) ---------------
# The kit_link_owned then-arm used to run a bare sudo rm: a failure aborted
# the install silently under set -eu. Span-extract the block (the #1073
# shape, rc-guarded at every leg) and drive both arms — the source bytes
# flow through argv (eval "$2"), never through the quoted body — comment
# text inside a single-quoted shell string carries no apostrophe there.
_ilc_start="$(grep -nF 'if kit_link_owned /usr/local/bin/opencode-permissions-kit; then' "$LIB" | head -1 | cut -d: -f1)" || true
_ilc_rel=""
_ilc_src=""
if [ -n "$_ilc_start" ]; then
    _ilc_rel="$(sed -n "${_ilc_start},\$p" "$LIB" | grep -nm1 '^    fi$' | cut -d: -f1)" || true
fi
if [ -n "$_ilc_start" ] && [ -n "$_ilc_rel" ]; then
    _ilc_src="$(sed -n "${_ilc_start},$((_ilc_start + _ilc_rel - 1))p" "$LIB")"
fi
if [ -n "$_ilc_src" ] && printf '%s' "$_ilc_src" | grep -qF 'legacy cli removal FAILED'; then
    pass "legacy cli block extractable with the guard rows (#1254)"
    _ilc_run() {
        sh -c '
            _ilc_sudo_rc="$1"
            kit_link_owned() { return 0; }
            sudo() { return "$_ilc_sudo_rc"; }
            ui_warn() { printf "warn: %s\n" "$*"; }
            ui_detail() { :; }
            log() { printf "log: %s\n" "$*"; }
            eval "$2"
        ' run-ilc "$1" "$_ilc_src" 2>&1
    }
    _ilc_fail="$(_ilc_run 1 || true)"
    _ilc_ok="$(_ilc_run 0 || true)"
    if printf '%s\n' "$_ilc_fail" | grep -qF 'warn: legacy cli name /usr/local/bin/opencode-permissions-kit could not be removed — left in place (non-fatal cleanup)' &&
        printf '%s\n' "$_ilc_fail" | grep -qF 'log: legacy cli removal FAILED: left in place' &&
        ! printf '%s\n' "$_ilc_fail" | grep -qF 'log: legacy cli name gone (absent or removed)'; then
        pass "legacy cli: a failed removal warns and never claims it, the install continues (#1254)"
    else
        fail "legacy cli failing arm broken (out=$(printf '%s' "$_ilc_fail" | tr -d '\000-\037\177')) (#1254)"
    fi
    if printf '%s\n' "$_ilc_ok" | grep -qF 'log: legacy cli name gone (absent or removed)' &&
        ! printf '%s\n' "$_ilc_ok" | grep -qF 'legacy cli removal FAILED'; then
        pass "legacy cli: the success arm keeps its outcome row, no false warn (#1254)"
    else
        fail "legacy cli success arm broken (out=$(printf '%s' "$_ilc_ok" | tr -d '\000-\037\177')) (#1254)"
    fi
else
    fail "legacy cli block extractable (#1254 drive skipped)"
fi
check_live "legacy cli install rm rides its rc (#1254)" \
    "$LIB" -Fq 'if sudo rm -f /usr/local/bin/opencode-permissions-kit; then'
check_live "shadow-binary install rm rides its rc (#1254)" \
    "$LIB" -Fq 'if sudo rm -f "$1"; then'
check_live "shadow-binary failing arm warns with the backup named (#1254)" \
    "$LIB" -Fq 'could not remove the user-local copy: $_rsb_disp'
check_live "migration source leg observes its rc (#1254)" \
    "$LIB" -Fq 'sudo rm -rf "${_opk_src:?}" || _opk_rm_rc=$?'
check_live "migration MOVED row gated on the observed rc (#1254)" \
    "$LIB" -Fq 'if [ "$_opk_ag" = m ] && [ "$_opk_rm_rc" -eq 0 ]; then'
check_live "migration failing arm names the leftover original (#1254)" \
    "$LIB" -Fq 'the original at $_opk_src_disp could not be removed'
check_live "shadow-binary FAILED log row pinned (pr-01307 a A3)" \
    "$LIB" -Fq 'user-local opencode binary removal FAILED'
check_live "migration FAILED log row pinned (pr-01307 a A3)" \
    "$LIB" -Fq 'source removal FAILED rc=$_opk_rm_rc'

# --- #1075 Tier A: the DD_MIG_FAILLIST render (collapse-not-delete) ---------------
# The pr-01078 ledger line's "LF leg" naming was corrected by the wave's
# mechanism audit: an LF cannot ride INSIDE a FAILLIST entry (registry awk,
# the `printf '%s\n'` manifest writer and the line-based grep|cut re-seed
# all treat 0x0A as the record separator), and a stream-wide tr would
# merge the list into one row. The model discipline the pipeline WAS
# missing is collapse-not-delete: DD_MIG_FAIL counts every `^FAIL|` line
# while the old `/^$/d` arm silently dropped an empty-f2 entry — hiding a
# row the announced count promised. Pin on the construct, then the drive:
# the pipeline block extracted live by span (the #1073 loop-extraction
# shape — the render is inline main-flow code, not a function), driven
# with a hostile manifest-shaped FAILLIST (clean entry, empty entry, ESC
# entry): three rows, the empty one as `     ?`, ESC collapsed.
check_live "FAILLIST render arms the collapse-not-delete row (#1075 Tier A, pr-01078 line corrected)" \
    "$LIB" -Fq "sed -e 's/[^ -~][^ -~]*/?/g' -e 's/^\$/?/' -e 's/^/     /'"
check_live "FAILLIST render guards the empty-list case (#1075 Tier A)" \
    "$LIB" -Fq 'if [ -n "${DD_MIG_FAILLIST:-}" ]; then'
_ddmf_start=$(live_src "$LIB" | grep -n 'if \[ -n "${DD_MIG_FAILLIST:-}" \]; then' | head -1 | cut -d: -f1)
_ddmf_src=""
if [ -n "$_ddmf_start" ]; then
    _ddmf_src="$(sed -n "${_ddmf_start},$((_ddmf_start + 3))p" "$LIB")"
fi
if [ -n "$_ddmf_src" ] && printf '%s' "$_ddmf_src" | grep -qF 'sed -e'; then
    _ddmf_rc=0
    _ddmf_out=$(sh -c '
        DD_MIG_FAILLIST="$(printf "%s" "$1")"
        eval "$2"
    ' _ "$(printf 'client-a\n\nho\033st')" "$_ddmf_src" 2>&1) || _ddmf_rc=$?
    if [ "$_ddmf_rc" -eq 0 ] &&
        [ "$(printf '%s\n' "$_ddmf_out" | grep -c .)" = "3" ] &&
        printf '%s\n' "$_ddmf_out" | grep -qF '     client-a' &&
        printf '%s\n' "$_ddmf_out" | grep -qF '     ?' &&
        printf '%s\n' "$_ddmf_out" | grep -qF '     ho?st' &&
        ! printf '%s' "$_ddmf_out" | grep -q "$(printf '\033')"; then
        pass "FAILLIST render: empty entry renders the collapsed row, ESC entries scrub, list form kept (#1075 Tier A)"
    else
        fail "FAILLIST render drive broken (rc=$_ddmf_rc out=$(printf '%s' "$_ddmf_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
    fi
else
    fail "FAILLIST pipeline block extractable (#1075 Tier A drive skipped)"
fi

# --- #1076 pr 2: the echo-row family drive (shared construct) ---------------------
# The pr-2 ledger rows + the same-value sweep finds in install-core. The
# drive plants hostile bytes at the VALUE SEAM and runs the REAL function
# bodies (sed-extracted at their shipped indent — both targets are nested
# definitions; the test-install-args recorder drive is the extraction
# precedent). Classes proven in one plant: the A4 path twins render '?'
# (the strip REPLACES, echo-side byte-safe — A4 masks backslash, the
# #1083 a A1 hazard) and the C0+DEL label twin renders the ESC DELETED
# (A4 would mask the label's spaces, the #1085 roots-list lesson). The
# twin assignments carry no fallback (paste-duty rows without record
# duty — a tr failure dies loud under set -e, the b-S1 accepted shape);
# the raw values stay every operand (cp, rm; the log arm is the log()
# channel scrub's, #1076 pr 1).
_1076ic_w="$WORK/r1076ic"
mkdir -p "$_1076ic_w"
_1076ic_rsb="$(sed -n '/^    remove_shadow_binary() {/,/^    }$/p' "$LIB")"
_1076ic_bkf="$(sed -n '/^    _bk_fail() {/,/^    }$/p' "$LIB")"
if [ -n "$_1076ic_rsb" ] && [ -n "$_1076ic_bkf" ]; then
    mkdir -p "$_1076ic_w/bk$(printf '\033')dir" "$_1076ic_w/sh$(printf '\033')adow/.opencode/bin"
    : >"$_1076ic_w/sh$(printf '\033')adow/.opencode/bin/opencode"
    _1076ic_out=$(
        (
            sudo() { return 0; }
            log() { :; }
            trace() { :; }
            BACKUP_DIR="$_1076ic_w/bk$(printf '\033')dir"
            eval "$_1076ic_rsb"
            eval "$_1076ic_bkf"
            remove_shadow_binary "$_1076ic_w/sh$(printf '\033')adow/.opencode/bin/opencode"
            _bk_fail "gitconf$(printf '\033')ig-root"
        ) 2>&1
    ) || true
    if printf '%s' "$_1076ic_out" | grep -qF 'bk?dir/opencode-binary' &&
        printf '%s' "$_1076ic_out" | grep -qF 'sh?adow/.opencode/bin/opencode' &&
        printf '%s' "$_1076ic_out" | grep -qF 'backup copy failed: gitconfig-root' &&
        ! printf '%s' "$_1076ic_out" | grep -q "$(printf '\033')"; then
        pass "echo-row family: A4 path twins '?'-mask, the C0+DEL label twin deletes the ESC — real bodies, one construct (#1076 pr 2)"
    else
        fail "echo-row family scrub leg failed (out=$(printf '%s' "$_1076ic_out" | tr -d '\000-\037\177')) (#1076 pr 2)"
    fi
else
    fail "echo-row family blocks extractable (#1076 pr 2 drive skipped)"
fi

# Log spot pin: the same hostile-label construct through the REAL log()
# (the g1070 infra shape — no log stub, LOG_FILE pointed at scratch): the
# backup-copy FAILED row lands scrubbed in the file, the raw ESC never
# reaches it (the channel scrub's install-core-side proof; the echo legs
# above stay the terminal-row proof).
_1076ic_log_out=$(
    (
        eval "$_1076ic_bkf"
        LOG_DIR="$_1076ic_w/log" LOG_FILE="$_1076ic_w/log/kit.log"
        . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/log.sh"
        LOG_DIR="$_1076ic_w/log" LOG_FILE="$_1076ic_w/log/kit.log"
        _bk_fail "gitconf$(printf '\033')ig-root"
    ) 2>&1
) || true
if grep -qF 'backup copy FAILED: gitconfig-root' "$_1076ic_w/log/kit.log" &&
    ! grep -q "$(printf '\033')" "$_1076ic_w/log/kit.log"; then
    pass "log spot pin: the backup-copy FAILED row lands scrubbed in LOG_FILE through the real log() (#1076 pr 2)"
else
    fail "log spot pin scrub leg failed (out=$(printf '%s' "$_1076ic_log_out" | tr -d '\000-\037\177'), file: $(cat "$_1076ic_w/log/kit.log" 2>/dev/null | tr -d '\000-\037\177' | head -3))"
fi
rm -rf "${WORK:?}/r1076ic"

# --- #1076 pr 2: row + construct pins ---------------------------------------------
# ONE row pin per converted row no other test covers (the bound
# calibration; rows already pinned by updated #1075/#371/#163/#478 pins
# are skipped and named in the PR body). Fragment uniqueness was checked
# with grep -cF against the shipped file at pin-writing time: 1 → row
# pin, 2+ → count pin (the two-Installed-rows lesson).
check_live "menu row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'echo "  [$num] $_dir_disp"'
check_live "menu row arms the twin (construct pin, indent-anchored against the _backup_dir_disp substring; #1076 pr 2)" \
    "$LIB" -Fq '            _dir_disp="$(printf'
check_live "backup-dir announce renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'Backup directory: $_backup_dir_disp'
check_live "project-ACL announce renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'Project ACLs backed up to $_backup_dir_disp/'
check_live "mkcert reuse row renders both twins printf-side (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'mkcert CA reused from $_src_label_disp -> $_caroot_disp'
check_live "mkcert chain-symlink warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'the chain to $_caroot_disp contains a symlink'
check_live "mkcert no-CA warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'no mkcert CA exists at $_caroot_disp — ddev'
check_live "mkcert reuse-FAILED warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'mkcert CA reuse from $_src_label_disp FAILED'
check_live "mkcert fallback no-CA warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'no mkcert CA exists at $_caroot_disp after the fallback'
check_live "mkcert fresh-CA warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'a new one was created at $_caroot_disp'
check_live "mkcert Import paste-me row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'Import $_caroot_disp/rootCA.pem'
check_live "mkcert CAROOT paste-me row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'CAROOT=$_caroot_disp mkcert -install'
check_live "mkcert install-attempt no-CA warn renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'no mkcert CA exists at $_caroot_disp after the install attempt'
check_live "mkcert NOTE row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'copy your CA to $_caroot_disp.'
check_live "lib-backup refusal renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'cannot back up the existing library tree ($_lib_disp)'
check_live "pre-install recoverable paste-me row renders the twins (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'recoverable at $_backup_dir_disp/lib'
check_live "pre-install restore paste-me row renders both twins (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'sudo cp -a $_backup_dir_disp/lib/. $_lib_disp/'
check_live "deploy-success row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'kit library deployed: $_lib_disp'
check_live "wrapper-success row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'wrapper installed: /usr/local/bin/opencode -> $_lib_disp/'
check_live "cli-success row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'cli installed: opk -> $_lib_disp/'
check_live "xdg-success row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'xdg-open fallback installed: /usr/local/bin/xdg-open -> $_lib_disp/'
check_live "binary-reuse row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'reusing $_sb_disp'
check_live "y-arm Copied row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'echo "Copied to $_sb_disp."'
check_live "b-arm Copied row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'Copied to $_sb_disp. $_ocb_bk'
_1076ic_inst_n="$(live_src "$LIB" | grep -cF 'echo "Installed to $_sb_disp."' || true)"
if [ "$_1076ic_inst_n" = 2 ]; then
    pass "both Installed rows render the twin (count pin 2, #1076 pr 2)"
else
    fail "Installed rows: $_1076ic_inst_n of 2 carry the twin spelling (#1076 pr 2)"
fi
_1076ic_cp_n="$(live_src "$LIB" | grep -cF 'binary $_oc_loc_disp""' || true)"
if [ "$_1076ic_cp_n" = 2 ]; then
    pass "y/b-arm copying-error rows render the source+target twins (count pin 2, #1076 pr 2)"
else
    fail "y/b copying-error rows: $_1076ic_cp_n of 2 carry the twin spelling (#1076 pr 2)"
fi
check_live "root-arm copying-error row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'binary /root/.opencode/bin/opencode -> $_sb_disp failed'
check_live "dev-home copying-error row renders both twins (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'binary $_oc_dev_home_disp/.opencode/bin/opencode'
_1076ic_sb_n="$(live_src "$LIB" | grep -cF '_sb_disp="$(printf' || true)"
if [ "$_1076ic_sb_n" = 7 ]; then
    pass "SYSTEM_BIN construct armed at 7 sites (count pin, #1076 pr 2)"
else
    fail "SYSTEM_BIN construct: $_1076ic_sb_n of 7 assignment sites (#1076 pr 2)"
fi
_1076ic_bkd_n="$(live_src "$LIB" | grep -cF '_backup_dir_disp="$(printf' || true)"
if [ "$_1076ic_bkd_n" = 4 ]; then
    pass "BACKUP_DIR construct armed at 4 sites (count pin, #1076 pr 2)"
else
    fail "BACKUP_DIR construct: $_1076ic_bkd_n of 4 assignment sites (#1076 pr 2)"
fi
_1076ic_lib_n="$(live_src "$LIB" | grep -cF '_lib_disp="$(printf' || true)"
if [ "$_1076ic_lib_n" = 3 ]; then
    pass "LIBDIR construct armed at 3 sites (count pin, #1076 pr 2)"
else
    fail "LIBDIR construct: $_1076ic_lib_n of 3 assignment sites (#1076 pr 2)"
fi
# #1195 rows 28-29: the hoisted/armed claims as one NR-compare order
# pin (the #1023 shape) — both display twins must be armed before the
# mkcert render cluster that prints them (source order = execution
# order in this flow; a twin moved below the renders prints empty).
# Missing anchor reds loud.
_icr_lines="$(live_src "$LIB" | grep -nF \
    -e '_caroot_disp="$(printf' \
    -e '_src_label_disp="$(printf' \
    -e 'mkcert CA reused from $_src_label_disp -> $_caroot_disp' || true)"
_icr_caroot="$(printf '%s\n' "${_icr_lines:-}" | grep -F '_caroot_disp="$(printf' | cut -d: -f1)"
_icr_label="$(printf '%s\n' "${_icr_lines:-}" | grep -F '_src_label_disp="$(printf' | cut -d: -f1)"
_icr_render="$(printf '%s\n' "${_icr_lines:-}" | grep -F 'mkcert CA reused from' | cut -d: -f1)"
if [ -n "${_icr_caroot:-}" ] && [ -n "${_icr_label:-}" ] && [ -n "${_icr_render:-}" ] &&
    [ "${_icr_caroot:-0}" -lt "${_icr_render:-0}" ] && [ "${_icr_label:-0}" -lt "${_icr_render:-0}" ]; then
    pass "caroot + src_label constructs armed before the mkcert render cluster (order pin, #1076 pr 2)"
else
    fail "mkcert twin arm order (caroot=${_icr_caroot:-} label=${_icr_label:-} render=${_icr_render:-}) (#1076 pr 2)"
fi
check_live "backup-step label construct (construct pin, #1076 pr 2)" \
    "$LIB" -Fq '_bkf_disp="$(printf'
check_live "old-layout removal row renders the twin (row pin, #1076 pr 2 round a M3)" \
    "$LIB" -Fq 'removed old file: $_opk_old_disp'
check_live "old-layout failure row renders the twin (row pin, #1076 pr 2 round a M3)" \
    "$LIB" -Fq 'could not remove old file: $_opk_old_disp'
check_live "old-layout construct per-iteration (construct pin, #1076 pr 2 round a M3)" \
    "$LIB" -Fq '_opk_old_disp="$(printf'
check_live "mixed-tree inspection row renders the twin (row pin, #1076 pr 2 round a Q1)" \
    "$LIB" -Fq 'the mixed tree is kept for inspection: $_ilb_disp'
check_live "mixed-tree construct (construct pin, #1076 pr 2 round a Q1)" \
    "$LIB" -Fq '_ilb_disp="$(printf'

# --- issue #1168: PROJECTS_ROOTS travels as the physical resolution -----------
# Every selection route (--projects, custom dialog, standard prompt,
# numbered options) assembles the roots from typed spellings; the
# normalization block right after Step 2 resolves them PHYSICAL (cd +
# pwd -P) so conf lines, getfacl snapshot, migrate exports and the
# baseline/handover stamps all carry the one spelling the conf readers
# match. The block is cut by its own comment needle (unique) and driven
# with a symlinked-parent fixture; the future-directory leg pins the
# typed-spelling degrade (the config.sh writer shares the direction).
_k1168="$(work_new)"
_k1168_frag="$(_s902_cut 'Recorded spelling (issue #1168)' 'sudo mkdir -p /etc/opencode-permissions-kit')"
if [ -n "$_k1168_frag" ]; then
    pass "install roots: the recorded-spelling block extractable (#1168)"
else
    fail "install roots: the recorded-spelling block extraction failed (empty capture) (#1168)"
fi
mkdir -p "$_k1168/real/proj" "$_k1168/plain"
ln -s "$_k1168/real" "$_k1168/link"
_k1168_phys="$(cd "$_k1168/link/proj" 2>/dev/null && pwd -P)"
_k1168_run() { # $1 = roots list; sets _k1168_out / _k1168_rc
    _k1168_rc=0
    _k1168_out=$(sh -c '
        ui_error() { echo "error: $*"; }
        ui_info() { echo "info: $*"; }
        # The resolved-spelling re-judge rides the block since #1214
        # (project_path_sane is sourced in the real plan phase): the
        # eval env models the typed gate as passed; the refuse leg
        # stubs it refusing.
        project_path_sane() { return 0; }
        PROJECTS_ROOTS="$1"
        eval "$2"
        printf "%s\n" "$PROJECTS_ROOTS"
    ' sh "$1" "$_k1168_frag" 2>&1) || _k1168_rc=$?
}
_k1168_run_refuse() { # $1 = roots list; sane stub REFUSES — #1214 wiring leg
    _k1168_rc=0
    _k1168_out=$(sh -c '
        ui_error() { echo "error: $*"; }
        ui_info() { echo "info: $*"; }
        project_path_sane() { echo "  refused: [$1] is your whole home (stub)"; return 1; }
        PROJECTS_ROOTS="$1"
        eval "$2"
        printf "%s\n" "$PROJECTS_ROOTS"
    ' sh "$1" "$_k1168_frag" 2>&1) || _k1168_rc=$?
}
# Linked-parent root resolves physical, the plain sibling keeps its
# spelling, order and the space join are preserved.
_k1168_run "$_k1168/link/proj $_k1168/plain"
if [ "$_k1168_rc" -eq 0 ] && [ "$_k1168_out" = "$_k1168_phys $_k1168/plain" ]; then
    pass "install roots: a linked-parent root lands PHYSICAL, plain siblings unchanged (#1168)"
else
    fail "install roots physical resolution broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi
# A root that does not resolve yet (plan-time future directory through a
# linked parent) degrades to its typed spelling — the shared direction.
_k1168_run "$_k1168/link/future"
if [ "$_k1168_rc" -eq 0 ] && [ "$_k1168_out" = "$_k1168/link/future" ]; then
    pass "install roots: an unresolvable future directory keeps its typed spelling (#1168 degrade)"
else
    fail "install roots future-dir degrade broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi
# The resolved form gate (S1): a spaced physical resolution dies named
# in the plan phase, before anything is touched — the space-joined root
# list would otherwise split it into junk conf lines and unintended
# deploy-phase targets.
_k1168_spaced="$_k1168/sp ace"
mkdir -p "${_k1168_spaced:?}/proj"
ln -s "$_k1168_spaced" "$_k1168/slink"
_k1168_run "$_k1168/slink/proj"
if [ "$_k1168_rc" -ne 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'resolved path of a project root carries whitespace or glob'; then
    pass "install roots: a spaced physical resolution dies named in the plan phase (#1168 a S1)"
else
    fail "install roots resolved-form gate broken (rc=$_k1168_rc out=$_k1168_out) (#1168 a S1)"
fi
# The backslash twin (round c c-M1): the identical clause needs its own
# witness — the byte-twin arms drift independently.
_k1168_bsdir="$_k1168/bs\\ash"
mkdir -p "${_k1168_bsdir:?}/proj"
ln -s "$_k1168_bsdir" "$_k1168/bslink"
_k1168_run "$_k1168/bslink/proj"
if [ "$_k1168_rc" -ne 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'resolved path of a project root carries control characters or a backslash'; then
    pass "install roots: a backslash-carrying physical resolution dies named (#1168 c M1)"
else
    fail "install roots backslash arm broken (rc=$_k1168_rc out=$_k1168_out) (#1168 c M1)"
fi
# The resolved-spelling re-judge dies named after path-sane's own
# refusal (#1214, the pr-01219 fold — the wiring twin of the config.sh
# writer legs): the refusing stub models the aliased-parent bypass;
# path-sane's own arm coverage is its suites' subject (#1067/#247).
_k1168_run_refuse "$_k1168/link/proj $_k1168/plain"
if [ "$_k1168_rc" -ne 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "refused: [$_k1168/real/proj] is your whole home (stub)" &&
    printf '%s\n' "$_k1168_out" | grep -qF 'the resolved path of a project root fails the registration gates'; then
    pass "install roots: the re-judge dies named after path-sane's refusal (#1214)"
else
    fail "install roots re-judge broken (rc=$_k1168_rc out=$_k1168_out) (#1214)"
fi

echo ""
suite_done "install core tests"
