#!/bin/sh
# Unit tests for config.sh git-config on/off/status toggle.
# Verifies the //SECURE_GIT: sed manipulation in the bundled opencode.jsonc
# template produces a valid, parseable JSONC with .git/config denies
# present (on) or absent (off), and that status detection works.
# Run: ./tests/unit/test-git-config.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc"
RENDER="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/render-agent-config.sh"
PARSER="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/py/jsonc-parser.py"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

TMPDIR=$(work_new)

echo ""
echo "Git-Config Toggle (SECURE_GIT) Tests"
echo "====================================="
echo ""

# --- 1. Template has commented-out SECURE_GIT lines ---
if grep -q '//SECURE_GIT:' "$TEMPLATE"; then
    pass "template has //SECURE_GIT: comment markers"
else
    fail "template has //SECURE_GIT: comment markers"
fi

# --- 2. git-config ON: sed 's|//SECURE_GIT: ||' ---
ON_FILE="$TMPDIR/on.jsonc"
sed 's|//SECURE_GIT: ||' "$TEMPLATE" >"$ON_FILE"

if grep -q '"\.git/config"' "$ON_FILE" && ! grep -q '//SECURE_GIT' "$ON_FILE"; then
    pass "git-config ON: .git/config deny rules uncommented"
else
    fail "git-config ON: .git/config deny rules uncommented"
fi

# ON file must parse cleanly and emit .git/config as deny pattern
ON_DENY=$(python3 "$PARSER" "$ON_FILE" 2>/dev/null || true)
if echo "$ON_DENY" | grep -qF '.git/config'; then
    pass "git-config ON: parser emits .git/config in deny patterns"
else
    fail "git-config ON: parser emits .git/config in deny patterns"
fi

# ON file must parse cleanly (parser exits 0)
if python3 "$PARSER" "$ON_FILE" >/dev/null 2>&1; then
    pass "git-config ON: resulting JSONC is valid JSON"
else
    fail "git-config ON: resulting JSONC is valid JSON"
fi

# --- 3. git-config OFF: sed '/\/\/SECURE_GIT:/d' ---
OFF_FILE="$TMPDIR/off.jsonc"
sed '/\/\/SECURE_GIT:/d' "$TEMPLATE" >"$OFF_FILE"

if ! grep -q 'SECURE_GIT' "$OFF_FILE"; then
    pass "git-config OFF: all SECURE_GIT lines removed"
else
    fail "git-config OFF: all SECURE_GIT lines removed"
fi

OFF_DENY=$(python3 "$PARSER" "$OFF_FILE" 2>/dev/null || true)
if ! echo "$OFF_DENY" | grep -qF '.git/config'; then
    pass "git-config OFF: parser does NOT emit .git/config"
else
    fail "git-config OFF: parser does NOT emit .git/config"
fi

if python3 "$PARSER" "$OFF_FILE" >/dev/null 2>&1; then
    pass "git-config OFF: resulting JSONC is valid JSON"
else
    fail "git-config OFF: resulting JSONC is valid JSON"
fi

# --- 4. Status detection logic (matches config.sh git_config_status) ---
# ON  = active .git/config deny rule present (line starts with whitespace + ".git/config")
# OFF = no active .git/config rule (either absent or still a //SECURE_GIT comment)
if grep -qE '^[[:space:]]*"\.git/config"' "$ON_FILE"; then
    pass "status detection: ON file has active .git/config rule"
else
    fail "status detection: ON file has active .git/config rule"
fi

if ! grep -qE '^[[:space:]]*"\.git/config"' "$OFF_FILE"; then
    pass "status detection: OFF file has NO active .git/config rule"
else
    fail "status detection: OFF file has NO active .git/config rule"
fi

# --- 5. Round-trip: ON -> OFF removes the now-active rules ---
# Apply OFF sed to the ON file
ROUNDTRIP="$TMPDIR/roundtrip.jsonc"
sed '/\/\/SECURE_GIT:/d' "$ON_FILE" >"$ROUNDTRIP"
# ON file has no //SECURE_GIT comments (they were uncommented), so OFF sed
# should be a no-op — .git/config rules should survive
if grep -q '"\.git/config"' "$ROUNDTRIP"; then
    pass "round-trip: ON->OFF sed is no-op (rules already active)"
else
    fail "round-trip: ON->OFF sed is no-op (rules already active)"
fi

# --- 6. install.sh git semantics (regression: 2026-08-16 live-test bugs) ---
# SECURE_GIT_CONFIG=true means the deny rules are ACTIVE = git BLOCKED.
# A live install run revealed three inversions/gaps that must never return:
#   a) the Standard question mapped "allow" to true (= block),
#   b) the completion panel showed the mapping backwards,
#   c) a re-install silently ignored the choice (config never re-rendered).
INSTALL="$SCRIPT_DIR/../../files/install.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh"

# issue #116: sudo keeps the invoking user's CWD — a `git config --global`
# as the opencode user from an unreadable developer home (mode 750) dies
# on git >= 2.55 with "fatal: error reading '<cwd>/.git'" and
# safe.directory is never ensured. Every such call must chdir first
# (`git -C /`). Verified live: -C / returns rc 0 where the bare call
# fatals (alpine/git 2.55, unreadable CWD).
# 0.0.39n review hardening: the extraction joins backslash continuations
# (a wrapped call must not escape either check) and drops comment lines
# (a commented example must not trip the negative check); the counts are
# scoped to the safe.directory calls (the --list backups must not
# satisfy the threshold); `|| true` keeps set -e from aborting the suite
# on a zero count instead of failing the check.
# #346 wave 2: update.sh's safe.directory block lives in
# sh/update-core.sh — the counts read the lib. Wave 3: install.sh's
# block moved the same way — the counts read install-core.sh.
_opk_install_j=$(sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' "$INSTALL_CORE" | grep -v '^[[:space:]]*#' || true)
_opk_update_j=$(sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' "$UPDATE_CORE" | grep -v '^[[:space:]]*#' || true)
_git_sd_install=$(printf '%s\n' "$_opk_install_j" | grep -c 'git -C / config --global --get-all safe.directory\|git -C / config --global --add safe.directory' || true)
_git_sd_update=$(printf '%s\n' "$_opk_update_j" | grep -c 'git -C / config --global --get-all safe.directory\|git -C / config --global --add safe.directory' || true)
if [ "$_git_sd_install" -ge 2 ] && [ "$_git_sd_update" -ge 2 ]; then
    pass "issue #116: safe.directory git calls are CWD-safe (git -C /)"
else
    fail "issue #116: safe.directory git calls are CWD-safe (git -C /): install=$_git_sd_install update=$_git_sd_update"
fi
# The entry file gets the same rider treatment as its sibling legs
# (comment-strip + continuation join): a commented example must not
# false-red the pin and a wrapped call must not escape it.
_opk_update_e_j=$(sed -e ':a' -e '/\\$/N; s/\\\n/ /; ta' "$UPDATE" | grep -v '^[[:space:]]*#' || true)
if ! printf '%s\n' "$_opk_install_j" | grep -qE '(sudo -u "[^"]+"|sudo -u [A-Za-z_$]+) (-H )?git config --global' &&
    ! printf '%s\n' "$_opk_update_j" | grep -qE '(sudo -u "[^"]+"|sudo -u [A-Za-z_$]+) (-H )?git config --global' &&
    ! printf '%s\n' "$_opk_update_e_j" | grep -qE '(sudo -u "[^"]+"|sudo -u [A-Za-z_$]+) (-H )?git config --global'; then
    pass "issue #116: no bare (CWD-inheriting) git config --global calls remain"
else
    fail "issue #116: bare git config --global call remains (CWD-inheriting)"
fi

# issue #118: the git floor check lives in the shared helper
# sh/git-check.sh (soft floor 2.30 — Debian 12 / Ubuntu 22.04, the
# documented oldest baseline distros; warn-only + git-core PPA hint) and
# is called from install.sh's pre-flight, update.sh's banner phase and
# status.sh's Core row. Deliberately warn-only: the kit itself runs
# ancient plumbing (`git -C <dir> config --global`), and the #116
# breakage class lived at the NEW end of the range (covered by CI's git
# matrix), so a hard abort would exclude working setups without
# preventing anything.
GITCHECK="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-check.sh"
STATUS="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/status-core.sh"
DEPLOYLIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/deploy-lib.sh"

# Behavioral: source the helper with stubbed ui/log helpers and drive
# the pure floor compare at (and around) the boundary.
if (
    ui_warn() { :; }
    ui_detail() { :; }
    ui_kv() { :; }
    log() { :; }
    UI_GREEN=""
    UI_YELLOW=""
    # shellcheck disable=SC1090
    . "$GITCHECK"
    [ "$GIT_TESTED_FLOOR" = "2.30" ] &&
        git_floor_ok "2.30" && git_floor_ok "2.30.0" && git_floor_ok "2.43.0" &&
        git_floor_ok "2.55.0" && git_floor_ok "3.0.0" &&
        ! git_floor_ok "2.29.9" && ! git_floor_ok "2.25.1" &&
        ! git_floor_ok "garbage" && ! git_floor_ok ""
); then
    pass "issue #118: git_floor_ok boundary behavior (floor 2.30, major bump, garbage)"
else
    fail "issue #118: git_floor_ok boundary behavior is off"
fi

# Warn-only contract (behavioral, subshell-scoped): drive the helper
# with a fake OLD git (2.25.1) and with NO git at all — both must rc 0,
# warn exactly once, print the PPA hint and the floor row, never abort.
# (A structural "no exit" grep cannot work here: the awk floor compare
# legitimately contains awk-internal exit statements.)
mkdir -p "$TMPDIR/fakebin"
printf '%s\n' '#!/bin/sh' 'echo "git version 2.25.1"' >"$TMPDIR/fakebin/git"
chmod +x "$TMPDIR/fakebin/git"
if (
    _warns=0
    _details=""
    _kv=""
    _kvc=""
    ui_warn() { _warns=$((_warns + 1)); }
    ui_detail() { _details="$_details|$1"; }
    # Row observation via the semantic helpers (issue #158 sweep):
    # git_status_row renders ui_kv_warn/ui_kv_ok — the stubs record the
    # severity by NAME, the way the summary counts it in production.
    ui_kv() {
        _kv="$_kv|$2"
        _kvc="$_kvc|$3"
    }
    ui_kv_warn() {
        _kv="$_kv|$2"
        _kvc="$_kvc|warn"
    }
    ui_kv_ok() {
        _kv="$_kv|$2"
        _kvc="$_kvc|ok"
    }
    log() { :; }
    UI_GREEN=""
    UI_YELLOW="yellow"
    # shellcheck disable=SC1090
    . "$GITCHECK"
    _oldpath="$PATH"
    PATH="$TMPDIR/fakebin:$PATH"
    git_check_report && git_status_row
    _rc1=$?
    PATH="/nonexistent"
    # The empty-PATH leg's probe failure IS the tested degradation: with
    # nothing resolvable, git_probe_version's grep/head print "not found"
    # on stderr — expected noise, muted here (the arm owns the muting);
    # rc + warn counts stay the asserted channel (#1123).
    git_check_report 2>/dev/null
    _rc2=$?
    # restore BEFORE the assertions below — they need grep back
    PATH="$_oldpath"
    [ "$_rc1" = "0" ] && [ "$_rc2" = "0" ] && [ "$_warns" = "2" ] &&
        printf '%s' "$_details" | grep -q 'ppa:git-core/ppa' &&
        printf '%s' "$_kv" | grep -q '2.25.1 — below the 2.30 tested floor' &&
        printf '%s' "$_kvc" | grep -q 'warn'
); then
    pass "issue #118: git-check is warn-only — old git (2.25.1) + missing git both rc 0 and warn once"
else
    fail "issue #118: git-check warn-only/row contract broken"
fi

# Wiring: all three call sites must use the shared helper.
# #346 wave 3: the kit_source stays in the entry's bootstrap; the call
# moved into do_plan_phase (install-core.sh).

# --- #1076 pr 3: the git-check log spot pin ----------------------------------
# The version row logs through the REAL log() (no stub — stubs bypass the
# channel scrub; the _1076_log_out shape). The fake git stub shadows PATH;
# the version itself is grep-gated at the probe (digits + dots only — no
# hostile route exists for THIS row's variable part), so the pin proves
# the real-loop route: the row lands in the scratch LOG_FILE. The double
# LOG_DIR/LOG_FILE set is load-bearing (log.sh resets both at source time).
GIT6LOG="$(work_new)"
mkdir -p "$GIT6LOG/log" "$GIT6LOG/fakebin"
printf '#!/bin/sh\ncase "$1" in --version) echo "git version 2.25.1" ;; esac\n' >"$GIT6LOG/fakebin/git"
chmod +x "$GIT6LOG/fakebin/git"
_git6_out=$(
    PATH="$GIT6LOG/fakebin:$PATH"
    LOG_DIR="$GIT6LOG/log" LOG_FILE="$GIT6LOG/log/kit.log"
    # shellcheck disable=SC1090
    . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/log.sh"
    LOG_DIR="$GIT6LOG/log" LOG_FILE="$GIT6LOG/log/kit.log"
    # shellcheck disable=SC1090
    . "$GITCHECK"
    ui_warn() { :; }
    ui_detail() { :; }
    git_check_report
) || true
if grep -qF 'git check: version=2.25.1 floor=' "$GIT6LOG/log/kit.log" 2>/dev/null; then
    pass "log spot pin: the git-check version row lands in LOG_FILE through the real loop (#1076 pr 3)"
else
    fail "log spot pin failed (git-check row, out=$(printf '%s' "$_git6_out" | tr -d '\000-\037\177' | head -2)) (#1076 pr 3)"
fi
if live_src "$INSTALL" | grep -q 'kit_source.*sh/git-check.sh' &&
    live_src "$INSTALL_CORE" | grep -q '^[[:space:]]*git_check_report$'; then
    pass "issue #118: install.sh sources + calls git_check_report (pre-flight)"
else
    fail "issue #118: install.sh git-check wiring missing"
fi
if live_src "$UPDATE" | grep -q 'sh/git-check.sh' &&
    live_src "$UPDATE" | grep -q '^[[:space:]]*git_check_report$'; then
    pass "issue #118: update.sh sources + calls git_check_report (banner phase)"
else
    fail "issue #118: update.sh git-check wiring missing"
fi
if live_src "$STATUS" | grep -q 'sh/git-check.sh' &&
    live_src "$STATUS_CORE" | grep -q '^[[:space:]]*git_status_row$'; then
    pass "issue #118: status.sh sources + calls git_status_row (Core row)"
else
    fail "issue #118: status.sh git-check wiring missing"
fi
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/git-check.sh 644'; then
    pass "issue #118: git-check.sh is in the lib_deploy manifest"
else
    fail "issue #118: git-check.sh missing from the lib_deploy manifest"
fi

if live_src "$INSTALL" | grep -q '^SECURE_GIT_CONFIG=true'; then
    pass "install.sh: default is git BLOCKED (SECURE_GIT_CONFIG=true)"
else
    fail "install.sh: default is git BLOCKED (SECURE_GIT_CONFIG=true)"
fi

if grep -q 'yes" \]; then SECURE_GIT_CONFIG=false' "$INSTALL_CORE" ||
    grep -Eq '=\s*"yes"\s*\]\s*&&\s*SECURE_GIT_CONFIG=false' "$INSTALL_CORE"; then
    pass "install.sh: Standard 'allow git' maps to SECURE_GIT_CONFIG=false"
else
    fail "install.sh: Standard 'allow git' maps to SECURE_GIT_CONFIG=false"
fi

if live_src "$INSTALL" | grep -q 'ui_kv "Git".*blocked for the agent' &&
    ! grep -q 'ui_kv "Git".*allowed (soft-only' "$INSTALL"; then
    pass "install.sh: completion panel maps true=blocked / false=allowed"
else
    fail "install.sh: completion panel maps true=blocked / false=allowed"
fi

# The re-install path must back up + re-render the agent config with the
# chosen git setting (never silently keep a stale one).
if live_src "$INSTALL_CORE" | grep -q 'opencode.jsonc-existing' &&
    live_src "$INSTALL_CORE" | grep -q 'config re-applied'; then
    pass "install.sh: re-install re-renders the agent config (backup kept)"
else
    fail "install.sh: re-install re-renders the agent config (backup kept)"
fi

# The config.sh toggle must have the same data-safety: back up an existing
# agent config before the template overwrite (review 0.0.39a D1 / 0.0.39b D3).
CONFIG="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh"
if live_src "$CONFIG" | grep -q '\.bak-' &&
    live_src "$CONFIG" | grep -q 'previous config backed up'; then
    pass "config.sh: git-config toggle backs up the existing agent config"
else
    fail "config.sh: git-config toggle backs up the existing agent config"
fi

# LOWS-1 (#371 A4R sweep twin, maintainer-commissioned): git_config_apply
# propagates staged_write's rc past the trailing rm (the install-core
# _oc_install_agent_config fix's same-shape sibling — the L2 sweep found
# it); the success leg falls through to the toggle rows below.
if live_src "$CONFIG" | grep -qF '_gca_rc=$?' &&
    live_src "$CONFIG" | grep -A2 -F '_gca_rc=$?' | grep -qF 'return "$_gca_rc"'; then
    pass "config.sh: git-config apply propagates staged_write rc (#371 A4R twin)"
else
    fail "config.sh: git-config apply still masks staged_write rc (#371 A4R twin)"
fi

# Issue #205: the git-config rows keep the ON/OFF prefix (it mirrors the
# on|off subcommands) but spell out the effect with the same phrases
# `opk status` uses (issue #158 wording) — no bare "ON  (...)"/"OFF  (...)"
# rows may survive anywhere in config.sh (status AND apply sites), and the
# phrases must match status.sh VERBATIM (#208 a W1: the wave claimed equality
# while config.sh and status.sh disagreed on the ON punctuation — the
# agreement itself is pinned here, not just config.sh's internal
# shape). The markers hint is pinned on BOTH sides too (#208 b W3: after
# the alignment, opk status shows it like git-config status does).
_gc_on='ui_kv "git-config" "ON — protected (soft-only — agent tools blocked)"'
_gc_off='ui_kv "git-config" "OFF — access allowed (agent tools may edit git config)"'
STATUS="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
_gc_prot='protected (soft-only — agent tools blocked)'
_gc_allow='access allowed (agent tools may edit git config)'
_gc_mark='(markers present, rules inactive)'
# Comment-strip riders (#261, the #244 g W1 class — sweep finds beyond
# the issue list): commented-out ui_kv rows stop counting; full-line
# comments only (#244 h W6 residual).
_gc_on_n=$(live_src "$CONFIG" | grep -cF "$_gc_on" || true)
_gc_off_n=$(live_src "$CONFIG" | grep -cF "$_gc_off" || true)
if grep -qF "$_gc_on" "$CONFIG" &&
    grep -qF "$_gc_off" "$CONFIG" &&
    [ "$_gc_on_n" -ge 2 ] &&
    [ "$_gc_off_n" -ge 3 ] &&
    grep -qF "$_gc_prot" "$STATUS_CORE" &&
    grep -qF "$_gc_allow" "$STATUS_CORE" &&
    grep -qF "$_gc_mark" "$CONFIG" &&
    grep -qF "$_gc_mark" "$STATUS_CORE" &&
    ! grep -qF '"ON  (' "$CONFIG" &&
    ! grep -qF '"OFF  (' "$CONFIG"; then
    pass "issue #205: git-config rows read ON/OFF + protected/access allowed"
else
    fail "issue #205: git-config rows drifted (on=$_gc_on_n off=$_gc_off_n \
— 0/0 or on<2/off<3 = row drift or wording wipeout; else wording/markers/bare-row legs)"
fi

# Plan numbering must be dynamic (_plan helper) — a skipped optional step
# must not leave a gap in the numbered plan the user confirms. The helper
# lives in install-core.sh's do_plan_phase (the entry's old ui_plan()
# fallback stub used to satisfy this greps's first leg by substring —
# #456 replaced the fallback with the ui used-set guard, so the leg now
# names the file that actually defines the helper).
if grep -q '^[[:space:]]*_plan() {' "$INSTALL_CORE" &&
    ! grep -Eq 'ui_plan [0-9]' "$INSTALL" &&
    ! grep -Eq 'ui_plan [0-9]' "$INSTALL_CORE"; then
    pass "install.sh: plan numbering is dynamic (no gaps when steps are skipped)"
else
    fail "install.sh: plan numbering is dynamic (no gaps when steps are skipped)"
fi

# --- shared render helper (sh/render-agent-config.sh, 0.0.41e wave) -------------
# agent_config_render replaces the SECURE_GIT sed pair that lived in
# install.sh's _oc_install_agent_config and config.sh's git_config_apply.
# Lives under $TMPDIR so the suite's EXIT trap covers the cleanup (a
# second trap would REPLACE it); the expected-failure cases wrap the
# call in if/else — under set -e a bare failing call would abort the
# command substitution before "rc=" is echoed.
ACRWORK="$TMPDIR/acr"
mkdir -p "$ACRWORK"

acr_out=$(
    . "$RENDER"
    if agent_config_render "$TEMPLATE" "$ACRWORK/on.jsonc" on 2>&1; then _acr_rc=0; else _acr_rc=$?; fi
    echo "rc=$_acr_rc"
)
case "$acr_out" in *rc=0*) pass "render on: rc=0" ;; *) fail "render on: rc (got [$acr_out])" ;; esac
grep -qE '^[[:space:]]*"\.git/config"' "$ACRWORK/on.jsonc" &&
    pass "render on: .git/config deny rule active (uncommented)" ||
    fail "render on: deny rule not active"
grep -q '//SECURE_GIT' "$ACRWORK/on.jsonc" &&
    fail "render on: leftover SECURE_GIT markers" ||
    pass "render on: no leftover markers"

acr_out=$(
    . "$RENDER"
    if agent_config_render "$TEMPLATE" "$ACRWORK/off.jsonc" off 2>&1; then _acr_rc=0; else _acr_rc=$?; fi
    echo "rc=$_acr_rc"
)
case "$acr_out" in *rc=0*) pass "render off: rc=0" ;; *) fail "render off: rc (got [$acr_out])" ;; esac
grep -qE '^[[:space:]]*"\.git/config"' "$ACRWORK/off.jsonc" &&
    fail "render off: deny rule must be gone" ||
    pass "render off: deny rule gone"

acr_out=$(
    . "$RENDER"
    if agent_config_render "$TEMPLATE" "$ACRWORK/bad.jsonc" maybe 2>&1; then _acr_rc=0; else _acr_rc=$?; fi
    echo "rc=$_acr_rc"
)
case "$acr_out" in *rc=1*) pass "render: unknown mode rejected (rc=1)" ;; *) fail "render: unknown mode (got [$acr_out])" ;; esac
[ ! -e "$ACRWORK/bad.jsonc" ] && pass "render: nothing written on rejection" || fail "render: file written on rejection"

# --- LOWS-6 (#431): dead TMPDIR dies with the named cause, nothing written -----
# The #429 B4 class beyond the update scope: config.sh runs set -eu —
# a raw mktemp failure aborted the whole `opk config git-config` run
# with only mktemp's own diagnostic (after the backup leg). Extract
# the real git_config_apply, inject an uncreatable TMPDIR
# (uid-independent failure injection), stub the collaborators: die
# fires in the family wording BEFORE any render/write/track runs.
_gcag_block="$(extract_func "$CONFIG" git_config_apply)"
if [ -n "$_gcag_block" ]; then
    pass "git_config_apply extractable (#431)"
    _gcag_rc=0
    _gcag_out=$(TMPDIR="/nonexistent-431-gca-$$" sh -c '
        die() { echo "die: $*"; exit 1; }
        ui_kv() { echo "BAD-KV: $*"; }
        ui_detail() { :; }
        ui_warn() { :; }
        log() { :; }
        sudo() { return 1; }
        _tmp_track() { echo "BAD-TRACK: $*"; }
        agent_home_sane() { return 0; }
        staged_write() { echo "BAD-WRITE: $*"; return 0; }
        agent_config_render() { echo "BAD-RENDER: $*"; return 0; }
        SCRIPT_DIR="$1"
        LIBDIR="$2"
        OPENCODE_USER=oc
        OPENCODE_GROUP=ocg
        eval "$3"
        git_config_apply on
        echo "BAD-RETURNED"
    ' _ "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib" "$_gcag_block" 2>&1) || _gcag_rc=$?
    if [ "$_gcag_rc" -ne 0 ] &&
        printf '%s\n' "$_gcag_out" | grep -qF 'die: mktemp failed (is $TMPDIR writable?) — git-config on NOT applied' &&
        ! printf '%s\n' "$_gcag_out" | grep -q 'BAD-'; then
        pass "dead TMPDIR: toggle dies named, no render/write/track ran (#431)"
    else
        fail "dead TMPDIR guard broken (rc=$_gcag_rc out=$_gcag_out) (#431)"
    fi
else
    fail "git_config_apply extractable (#431)"
fi

# --- Menu EOF/no-tty guard (#568 a M1) --------------------------------------
# config.sh menu() spun forever when stdin was not a tty AND /dev/tty was
# unopenable (cron/CI/ssh -T): ui_menu defaulted to "1", ui_ask EOF'd to
# empty, the re-render loop never terminated. The guard aborts loud. Three
# arms: the guard is wired into menu() BEFORE the loop, the probe arms on
# the no-controlling-tty signature, and a pty caller stays un-armed.

# 8a. Wiring + placement: the guard sits in menu() before `while true`.
_menu_body="$(live_src "$CONFIG" | sed -n '/^menu()/,/^}/p')"
if printf '%s' "$_menu_body" | grep -qF '[ ! -t 0 ] && ! (: </dev/tty)' &&
    printf '%s' "$_menu_body" | grep -q 'config menu needs a terminal'; then
    _guard_line="$(printf '%s' "$_menu_body" | grep -nF '[ ! -t 0 ]' | head -1 | cut -d: -f1)"
    _loop_line="$(printf '%s' "$_menu_body" | grep -n 'while true' | head -1 | cut -d: -f1)"
    if [ "${_guard_line:-0}" -lt "${_loop_line:-9999}" ]; then
        pass "menu(): EOF/no-tty guard present, before the loop (a M1)"
    else
        fail "menu(): guard present but after the loop (a M1)"
    fi
else
    fail "menu(): EOF/no-tty guard missing (a M1)"
fi

# 8b. Behavioral, the failure path as production observes it (L1): under
# setsid (no controlling terminal) with stdin </dev/null the probe must
# ARM (rc 7); under a pty (script -qec, the check-host-prompt idiom) a
# tty stdin must NOT arm it (rc 0). rc discriminates the arm itself.
if setsid sh -c 'if [ ! -t 0 ] && ! ( : </dev/tty ) 2>/dev/null; then exit 7; fi; exit 0' </dev/null >/dev/null 2>&1; then
    fail "guard probe: no-tty/EOF stdin must arm (a M1)"
else
    _probe_rc=$?
    [ "$_probe_rc" -eq 7 ] &&
        pass "guard probe arms on no-tty/EOF stdin (rc 7, a M1)" ||
        fail "guard probe: wrong rc on no-tty stdin: $_probe_rc (a M1)"
fi
if script -qec 'sh -c "[ ! -t 0 ] && exit 7; exit 0"' /dev/null >/dev/null 2>&1; then
    pass "guard probe stays un-armed on a tty stdin (a M1)"
else
    fail "guard probe armed on tty stdin — interactive menus would abort (a M1)"
fi

# 8c. Hint truth (#568 b X1): the abort hint must name REAL subcommands
# only — `backend` was not one (the action is container-backend) and an
# operator following the hint verbatim hit "Unknown action".
if printf '%s' "$_menu_body" | grep -q 'handover|container-backend|ddev-settings' &&
    ! printf '%s' "$_menu_body" | grep -q 'handover|backend|ddev-settings'; then
    pass "menu(): abort hint names real subcommands (b X1)"
else
    fail "menu(): abort hint names a subcommand that does not exist (b X1)"
fi

# --- #1076 pr 3: the mode-gate row (construct + row pins + ESC drive) --------
# The `*)` refusal renders the argv mode that FAILED the case whitelist —
# argv-class, C0+DEL printf-side. Vacuous-today (shipped callers pass
# on/off only), but the arm is drivable: a hostile mode renders the
# scrubbed copy, raw ESC never reaches the terminal.
check_live "mode twin assigned (construct pin, #1076 pr 3)" \
    "$RENDER" -Fq '_acr_mode_show="$(printf'
check_live "mode-gate row renders the twin (row pin, #1076 pr 3)" \
    "$RENDER" -Fq "got: '\$_acr_mode_show'"
_rac6_out=$(
    # shellcheck disable=SC1090
    . "$RENDER"
    agent_config_render /nonexistent "$TMPDIR/rac6-out" "of$(printf '\033')f" 2>&1
) || true
if printf '%s' "$_rac6_out" | grep -qF "agent_config_render: mode must be on|off (got: 'off')" &&
    ! printf '%s' "$_rac6_out" | grep -q "$(printf '\033')"; then
    pass "pr3 ESC drive: the mode-gate refusal renders the scrubbed argv mode (#1076 pr 3)"
else
    fail "pr3 ESC drive: mode-gate arm broken (got: $(printf '%s' "$_rac6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# --- Summary ---
echo ""
echo "===================================="
# conf-user homes (0.0.44b W16): the git-config paths ride the conf user
live_src "$CONFIG" | grep -q '"/home/${OPENCODE_USER:-opencode}/.config/opencode/opencode.jsonc"' &&
    pass "git-config paths ride the conf user (V16)" ||
    fail "git-config paths ride the conf user (V16)"
# Absence pin in if-found-then-fail shape: config.sh must carry NO
# literal /home/opencode path -- a commented-out forbidden line SHOULD
# keep counting (conventions.md "Source-counting pins"), bare by design.
if grep -q '/home/opencode/' "$CONFIG"; then
    fail "config.sh carries no literal /home/opencode path (V16)"
else
    pass "config.sh carries no literal /home/opencode path (V16)"
fi

echo "  ${GREEN}Passed: $passed${NC}"

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}Failed: $failures${NC}"
    exit 1
else
    echo "  All git-config tests passed."
fi
echo ""
