#!/bin/sh
# Unit tests for sh/update-core.sh (issue #346, wave 2): the update
# run's phase functions, sourced from the lib the way update.sh sources
# them — the log.sh pin pattern (source the lib, call the function,
# stub the environment). The fragment harnesses over the lib's blocks
# stay in test-update-flags.sh; the root-run flows stay with e2e. This
# suite pins what only the DECOMPOSED shape can pin:
#   - sourcing purity: definitions only, zero top-level side effects
#   - every phase function + moved helper is defined by sourcing
#   - the pairing guard (#413, #452): real lib passes, truncated lib dies
#     loud, and both completeness riders (every phase the entry calls
#     AND every function the lib defines — comment-stripped,
#     boundary-anchored)
#   - update.sh resolves the lib checkout-first and errors loud when
#     it is missing (presence-level; driving the error needs the whole
#     fetch flow — deliberately not pinned, pin-cost budget)
#   - the library re-deploy section executes from the lib (lib_deploy
#     argv + success line)
#   - the sudoers section: conservative-skip arm and deploy arm
#   - the umask section: terminal-loud skip arm and atomic deploy arm
#   - the cli-links section: the three sudo argv sites
#   - the install.conf re-stamp renders BYTE-EXACTLY (the dq-splice
#     success line — #346 wave 2 moved it, only execution proves the
#     seam) and writes keep+4-keys sorted to a trap-registered temp
#   - the ddev stamp probe keeps the old stamp when nothing answers
#     (environment-marked: skipped on hosts with a real ddev binary —
#     the /usr/local/bin fallback probes literal paths, the 0.0.46a F2
#     class; the update_binary_resecure die-arm is NOT pinned here for
#     the same reason — SYSTEM_BIN is the literal deployed path)
# Run: sh tests/unit/test-update-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh"
UPDATE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/update.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
UNINSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/uninstall-core.sh"

# Shared harness (issue #394): pass/fail, counters + the work registry
# (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"
# AB6 (issue #1012 b AB6, the #846 idiom): the handover loop's conf
# reader arms a stripped display copy for its seven warn rows — the raw
# value stays the form-gate/blocklist/fs_baseline_root operand.
check_live "update arms the handover-loop conf rows with a display copy (#1012 b AB6)" \
    "$LIB" -Fq '_ucr_show="$(printf'
# pr-01110 b B11/B9: the loud stub bodies and the availability guards are
# the F4/F9 fix constructs — their bytes must stay pinned (a revert to
# the silent stub or the $_sbl load flag was unpinned in round a).
check_live "update.sh kit_link_owned stub answers loud (pr-01110 b B11)" \
    "$UPDATE" -Fq 'kit_link_owned unavailable (secure-binary.sh incomplete)'
check_live "update.sh guards kit_link_owned by availability (pr-01110 b B11)" \
    "$UPDATE" -Fq 'command -v kit_link_owned'
check_live "update.sh guards copy_binary_atomic by availability (pr-01110 b B9)" \
    "$UPDATE" -Fq 'command -v copy_binary_atomic'
check_live "update.sh guards copy_file_atomic by availability (pr-01110 b B9)" \
    "$UPDATE" -Fq 'command -v copy_file_atomic'

WORK="$(work_new)"

# --- 1. sourcing purity: definitions only, zero side effects ----------------------
_purity_out=$(sh -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing update-core.sh runs nothing, prints nothing"
else
    fail "sourcing update-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi

# --- 2. every phase function + moved helper is defined by sourcing ----------------
_defs="update_redeploy_library update_redeploy_wsl_bridge
update_redeploy_cli_links update_redeploy_xdg_shim update_redeploy_sudoers
update_redeploy_umask update_redeploy_openchamber update_redeploy_shell_hooks
update_redeploy_project_roots update_redeploy_git_safe update_redeploy_wsl_mntc
update_git_protection_consent
update_binary_resecure update_binary_upgrade update_binary_source_sane
update_ensure_backup_dir
detect_target opencode_version_line install_binary version_major
current_opencode_major resolve_latest_opencode_version fetch_opencode_version
sync_tui_registration
update_finalize_opencode_home update_finalize_default_config
update_finalize_ddev_stamp update_finalize_install_conf
update_finalize_tui_files"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
# Count derived from the list, never hardcoded (#595): the next list
# edit cannot desync the message.
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
if [ -z "$_missing" ]; then
    pass "all $_ndefs phase/helper functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 3. update.sh resolves the lib checkout-first, loud when missing --------------
# Presence-level pin (the resolver mirrors status.sh's status-core
# resolution, wave 1): the sequencer must not run when the lib is gone.
# Comment-strip on every positive conjunct (conventions.md
# "Source-counting pins", the #451 a Q3 shape): a commented-out
# resolver block must not satisfy the pin.
if live_src "$UPDATE" | grep -qF 'UPDATE_CORE="$SCRIPT_DIR/../sh/update-core.sh"' &&
    live_src "$UPDATE" |
    grep -qF '[ -f "$UPDATE_CORE" ] && [ -r "$UPDATE_CORE" ] || UPDATE_CORE="$LIBDIR/sh/update-core.sh"' &&
    live_src "$UPDATE" | grep -qF '. "$UPDATE_CORE"'; then
    pass "update.sh sources update-core.sh checkout-first"
else
    fail "update.sh must resolve update-core.sh checkout-first (entry + \$LIBDIR fallback + sourcing)"
fi
if live_src "$UPDATE" | grep -qF 'error: update-core.sh not found'; then
    pass "update.sh errors loud on a missing lib (no silent phase drops)"
else
    fail "update.sh must error loud on a missing lib"
fi

# --- #1226 a S3/W1: update-core's internal loops + the finalize baseline ------
# S3: the three internal candidate loops (wsl-browser-bridge, ddev-handover,
# fs-baseline) join -r — counted over live_src (comment-strip; the loop
# variables differ, the ERE anchors both spellings: $cand and $_fsbl_cand).
# LINE counting, same disclosed caveat as the sibling count pins: a future
# loop under a THIRD variable name keeps this count green; any deleted or
# reverted join reds (count drops).
_uc3_loop_joins="$(live_src "$LIB" | grep -cE 'if \[ -f "\$(_fsbl_)?cand" \] && \[ -r "\$(_fsbl_)?cand" \]' || true)"
if [ "${_uc3_loop_joins:-0}" -eq 3 ]; then
    pass "internal candidate loops join -r (all three; #1226 a S3)"
else
    fail "update-core internal loop joins drifted (got=${_uc3_loop_joins:-0} want=3) (#1226 a S3)"
fi
# W1: the finalize rewrite baselines the file it REPLACES — the extracted
# function body carries ZERO $INSTALL_CONF references (the keep-read, the
# die display twin and every other line of the block ride $CONFDIR). The
# remaining seamed riders in OTHER functions after #1226 b R1b (which
# flipped the DDEV fallback): GITDIR_STORAGE (update_git_protection_consent)
# and the two OPENCODE_MAJOR readers (current_opencode_major /
# update_finalize_tui_files) — comparison reads, deliberately on the seam.
_fin_fn="$(sed -n '/^update_finalize_install_conf() {/,/^}/p' "$LIB")"
_fin_refs=0
[ -n "$_fin_fn" ] && _fin_refs="$(printf '%s\n' "$_fin_fn" |
    sed 's/^[[:space:]]*#.*$//' | grep -cF '"$INSTALL_CONF"' || true)"
if [ -n "$_fin_fn" ] && [ "$_fin_refs" -eq 0 ]; then
    pass "finalize rewrite baselines the canonical conf (no seam reads inside; #1226 a W1)"
else
    fail "finalize rewrite must not read the seamed INSTALL_CONF (refs=$_fin_refs, extractable=$([ -n "$_fin_fn" ] && echo yes || echo no)) (#1226 a W1)"
fi
# R8 (#1226 c R8): the DDEV fallback's preservation read got the same flip
# (#1226 b R1b) — the twin extraction pin covers it, or a silent operand
# revert re-opens the W1 leak class (a seamed conf's DDEV_VERSION landing
# in the production conf; the behavioral drive cannot discriminate — it
# sets CONFDIR and INSTALL_CONF to the same scratch file).
_dvs_fn="$(sed -n '/^update_finalize_ddev_stamp() {/,/^}/p' "$LIB")"
_dvs_refs=0
[ -n "$_dvs_fn" ] && _dvs_refs="$(printf '%s\n' "$_dvs_fn" |
    sed 's/^[[:space:]]*#.*$//' | grep -cF '"$INSTALL_CONF"' || true)"
if [ -n "$_dvs_fn" ] && [ "$_dvs_refs" -eq 0 ]; then
    pass "ddev stamp fallback baselines the canonical conf (no seam reads inside; #1226 c R8)"
else
    fail "ddev stamp fallback must not read the seamed INSTALL_CONF (refs=$_dvs_refs, extractable=$([ -n "$_dvs_fn" ] && echo yes || echo no)) (#1226 c R8)"
fi
check "update.sh sequences the phases in run order" \
    sh -c '_tail=$(sed -n "/# --- phases, in run order/,\$p" "$1")
        _l1=$(printf "%s\n" "$_tail" | grep -nF "    update_redeploy_library" | head -1 | cut -d: -f1)
        _l2=$(printf "%s\n" "$_tail" | grep -nF "update_binary_resecure" | head -1 | cut -d: -f1)
        _l3=$(printf "%s\n" "$_tail" | grep -nF "    update_finalize_tui_files" | head -1 | cut -d: -f1)
        [ -n "$_l1" ] && [ -n "$_l2" ] && [ -n "$_l3" ] && [ "$_l1" -lt "$_l2" ] && [ "$_l2" -lt "$_l3" ]' _ "$UPDATE"

# pr-01110 b B4: the F6 handoff depends on the ORDER inside the sequence —
# update_redeploy_cli_links (sets _oc_wrapper_claimed) must run BEFORE
# update_redeploy_openchamber (reads it); an order swap would silently
# degrade the coherence gate to the unset default. Same tail view as the
# pin above.
check "update.sh sequences cli_links before openchamber (pr-01110 b B4)" \
    sh -c '_tail=$(sed -n "/# --- phases, in run order/,\$p" "$1")
        _c=$(printf "%s\n" "$_tail" | grep -nF "    update_redeploy_cli_links" | head -1 | cut -d: -f1)
        _o=$(printf "%s\n" "$_tail" | grep -nF "    update_redeploy_openchamber" | head -1 | cut -d: -f1)
        [ -n "$_c" ] && [ -n "$_o" ] && [ "$_c" -lt "$_o" ]' _ "$UPDATE"

# --- 4. library re-deploy section: executes from the lib -------------------------
_lib_run() {
    (
        FILES_ROOT="$WORK/froot"
        LIBDIR="$WORK/ldir"
        UPD_BACKUP_ROOT="$WORK/updbackups"
        log() { echo "log: $*"; }
        ui_section() { echo "section: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        lib_deploy() { echo "LIB_DEPLOY: $*"; }
        sudo() { echo "SUDO: $*"; }
        . "$LIB"
        update_redeploy_library
    ) 2>&1
}
mkdir -p "$WORK/ldir" # the pre-update tree the B5 backup copies
printf 'old-lib-marker\n' >"$WORK/ldir/marker.txt"
_out=$(_lib_run || true)
if printf '%s\n' "$_out" | grep -qF "LIB_DEPLOY: $WORK/froot $WORK/ldir" &&
    printf '%s\n' "$_out" | grep -qF 'section: Re-deploying library files' &&
    printf '%s\n' "$_out" | grep -qF "success: library re-deployed: $WORK/ldir" &&
    printf '%s\n' "$_out" | grep -qF 'log: library re-deployed: '; then
    pass "library section: deploys via the manifest from FILES_ROOT"
else
    fail "library section broken (out=$_out)"
fi
# #376 B5: the deploy is preceded by a tree-level backup into the
# durable update backup dir (sandbox: UPD_BACKUP_ROOT points the root
# into scratch) — the marker file proves the copy is of the PRE-update
# tree.
_ulb_dir=$(find "$WORK/updbackups" -maxdepth 1 -name 'update-*' -type d 2>/dev/null | head -1)
if [ -n "$_ulb_dir" ] && [ -f "$_ulb_dir/lib/marker.txt" ]; then
    pass "library section: pre-update tree backed up before lib_deploy (#376 B5)"
else
    fail "library section: no pre-update lib backup under the update backup dir (#376 B5)"
fi

# --- 5. sudoers section: conservative skip + deploy arms --------------------------
_sk_run() {
    # $1 = FILES_ROOT (with or without the template)
    (
        FILES_ROOT="$1"
        DEFAULT_USER=skdev
        die() {
            echo "die: $*"
            exit 1
        }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        log() { echo "log: $*"; }
        sudoers_deploy() { echo "SUDOERS_DEPLOY: $*"; }
        . "$LIB"
        update_redeploy_sudoers
    ) 2>&1
}
_out=$(_sk_run "$WORK/froot-missing" || true)
if printf '%s\n' "$_out" | grep -qF 'detail: sudoers re-deploy skipped: template missing (existing sudoers kept)' &&
    printf '%s\n' "$_out" | grep -qF 'log: sudoers re-deploy skipped: ' &&
    ! printf '%s\n' "$_out" | grep -q 'SUDOERS_DEPLOY'; then
    pass "sudoers section: missing template skips terminal-loud, keeps sudoers"
else
    fail "sudoers section skip arm broken (out=$_out)"
fi
mkdir -p "$WORK/froot-tpl/opencode-permissions-kit-lib/templates"
: >"$WORK/froot-tpl/opencode-permissions-kit-lib/templates/sudoers.template"
_out=$(_sk_run "$WORK/froot-tpl" || true)
if printf '%s\n' "$_out" | grep -qF "SUDOERS_DEPLOY: $WORK/froot-tpl/opencode-permissions-kit-lib/templates/sudoers.template skdev" &&
    printf '%s\n' "$_out" | grep -qF 'success: sudoers re-deployed + validated (DEFAULT_USER=skdev)'; then
    pass "sudoers section: present template deploys with DEFAULT_USER"
else
    fail "sudoers section deploy arm broken (out=$_out)"
fi

# --- 6. umask section: terminal-loud skip + atomic deploy arms (#211 a F6) --------
_um_run() {
    # $1 = FILES_ROOT; $2 = copy_file_atomic rc
    (
        FILES_ROOT="$1"
        CFA_RC="$2"
        die() {
            echo "die: $*"
            exit 1
        }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        log() { echo "log: $*"; }
        copy_file_atomic() {
            echo "COPY_FILE_ATOMIC: $*"
            return "$CFA_RC"
        }
        sudo() { echo "SUDO: $*"; }
        . "$LIB"
        update_redeploy_umask
    ) 2>&1
}
_out=$(_um_run "$WORK/froot-missing" 0 || true)
if printf '%s\n' "$_out" | grep -qF 'detail: umask profile re-deploy skipped: source file missing (existing profile kept)' &&
    ! printf '%s\n' "$_out" | grep -q 'COPY_FILE_ATOMIC'; then
    pass "umask section: missing source skips terminal-loud"
else
    fail "umask section skip arm broken (out=$_out)"
fi
mkdir -p "$WORK/froot-um/etc"
printf 'umask 027\n' >"$WORK/froot-um/etc/umask.sh"
_out=$(_um_run "$WORK/froot-um" 0 || true)
if printf '%s\n' "$_out" | grep -qF "COPY_FILE_ATOMIC: $WORK/froot-um/etc/umask.sh /etc/profile.d/opencode-permissions-kit-umask.sh 644" &&
    printf '%s\n' "$_out" | grep -qF 'success: umask profile re-deployed'; then
    pass "umask section: deploys atomically at mode 644"
else
    fail "umask section deploy arm broken (out=$_out)"
fi
_out=$(_um_run "$WORK/froot-um" 1 || true)
if printf '%s\n' "$_out" | grep -qF 'die: umask profile re-deploy failed (atomic deploy)'; then
    pass "umask section: failed atomic deploy dies loud"
else
    fail "umask section failure arm broken (out=$_out)"
fi

# --- 7. cli-links section: the three sudo argv sites ------------------------------
# The foreign-name gates (issue #933 S1) probe kit_link_owned before each
# claim; the drive stubs it BOTH ways (the real probe's behavioral pins
# live in test-secure-binary.sh — scratch operands, SB_SUDO=""). The
# claim arm asserts the wiring (three sudo sites), the skip arm asserts
# the loud foreign-name rows with NO sudo call.
_cl_run() {
    (
        LIBDIR="$WORK/ldir"
        KIT_LINK_FAKE="${1:-0}"
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        sudo() { echo "SUDO: $*"; }
        kit_link_owned() { return "$KIT_LINK_FAKE"; }
        . "$LIB"
        update_redeploy_cli_links
    ) 2>&1
}
_cl_out=$(_cl_run 0 || true)
if printf '%s\n' "$_cl_out" | grep -qF "SUDO: ln -sf $WORK/ldir/bin/opencode-as-opencode /usr/local/bin/opencode" &&
    printf '%s\n' "$_cl_out" | grep -qF 'SUDO: rm -f /usr/local/bin/opencode-permissions-kit' &&
    printf '%s\n' "$_cl_out" | grep -qF "SUDO: ln -sf $WORK/ldir/bin/opk /usr/local/bin/opk" &&
    printf '%s\n' "$_cl_out" | grep -qF 'success: cli symlink refreshed' &&
    printf '%s\n' "$_cl_out" | grep -qF 'log: legacy cli name gone (absent or removed)' &&
    [ "$(printf '%s\n' "$_cl_out" | grep -c '^SUDO: ')" = 3 ]; then
    pass "cli-links section: wrapper + legacy rm + cli symlink, exactly three sudo sites (pr-01307 c1: the legacy row pinned positively)"
else
    fail "cli-links section broken (out=$_cl_out)"
fi
_cl_skip=$(_cl_run 1 || true)
if ! printf '%s\n' "$_cl_skip" | grep -q '^SUDO: ' &&
    printf '%s\n' "$_cl_skip" | grep -qF 'warn: wrapper symlink NOT refreshed: /usr/local/bin/opencode is not kit-owned (or the ownership gate was unavailable) — left untouched' &&
    printf '%s\n' "$_cl_skip" | grep -qF 'warn: cli symlink NOT refreshed: /usr/local/bin/opk is not kit-owned (or the ownership gate was unavailable) — left untouched' &&
    printf '%s\n' "$_cl_skip" | grep -qF 'warn: legacy cli name /usr/local/bin/opencode-permissions-kit is not kit-owned (or the ownership gate was unavailable) — left untouched' &&
    printf '%s\n' "$_cl_skip" | grep -qF 'log: wrapper symlink SKIPPED: /usr/local/bin/opencode not kit-owned (or the ownership gate was unavailable)' &&
    printf '%s\n' "$_cl_skip" | grep -qF 'log: legacy cli removal SKIPPED: not kit-owned (or the ownership gate was unavailable)'; then
    pass "cli-links section: foreign names skip loud with no sudo call (#933 S1)"
else
    fail "cli-links skip arm broken (out=$_cl_skip)"
fi

# --- 7b. the sudo rm legs ride their rc (#1254) -----------------------------------
# cli-links arm: the drives above pass sudo through; the failing arm stubs
# sudo to REFUSE and asserts the warn + FAILED rows with no removal claim.
_x1254_run() {
    (
        LIBDIR="$WORK/ldir"
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { :; }
        log() { echo "log: $*"; }
        sudo() { return 1; }
        kit_link_owned() { return 0; }
        . "$LIB"
        update_redeploy_cli_links
    ) 2>&1
}
_x1254_out=$(_x1254_run || true)
if printf '%s\n' "$_x1254_out" | grep -qF 'warn: legacy cli name /usr/local/bin/opencode-permissions-kit could not be removed — left in place (non-fatal cleanup)' &&
    printf '%s\n' "$_x1254_out" | grep -qF 'log: legacy cli removal FAILED: left in place' &&
    ! printf '%s\n' "$_x1254_out" | grep -qF 'log: legacy cli name gone (absent or removed)'; then
    pass "cli-links: a failed legacy-name removal warns and never claims it (#1254)"
else
    fail "cli-links failing arm broken (out=$_x1254_out) (#1254)"
fi

# The two xdg-open shim legs sit behind hardcoded /usr/local/bin gates a
# stubbed function drive cannot reach hermetically — extract each fixed arm
# by span (occurrence-indexed start, the arm's own indent-matched fi) and
# drive it standalone with stubs. rc-guarded at every leg (the #1073 shape).
_x1254_xds_span() { # <occurrence 1|2> <out-var>
    _xx_s="$(grep -nF 'if sudo rm -f /usr/local/bin/xdg-open; then' "$LIB" |
        sed -n "${1}p" | cut -d: -f1)" || return 1
    [ -n "$_xx_s" ] || return 1
    _xx_ind="$(sed -n "${_xx_s}p" "$LIB" | sed 's/[^[:space:]].*//')"
    _xx_rel="$(sed -n "${_xx_s},\$p" "$LIB" | grep -nm1 "^${_xx_ind}fi$" | cut -d: -f1)" || return 1
    [ -n "$_xx_rel" ] || return 1
    eval "$2=\$(sed -n \"\${_xx_s},\$((_xx_s + _xx_rel - 1))p\" \"\$LIB\")"
}
_x1254_frag5=""
_x1254_frag6=""
_x1254_xds_span 1 _x1254_frag5 || true
_x1254_xds_span 2 _x1254_frag6 || true
_x1254_xds_drive() { # <frag> <sudo-rc>
    sh -c '
        _xds_trip="1.2.3"
        XDG_SHIM_FIX_VERSION="2.0.32"
        _x1254_rc="$1"
        ui_detail() { printf "detail: %s\n" "$*"; }
        ui_warn() { printf "warn: %s\n" "$*"; }
        log() { printf "log: %s\n" "$*"; }
        sudo() { return "$_x1254_rc"; }
        eval "$2"
    ' run-xds "$2" "$1" 2>&1
}
if [ -n "$_x1254_frag5" ] && printf '%s' "$_x1254_frag5" | grep -qF 'ui_warn'; then
    pass "xdg stand-back leg extractable with the guard rows (#1254)"
    _x1254_f5f="$(_x1254_xds_drive "$_x1254_frag5" 1 || true)"
    _x1254_f5o="$(_x1254_xds_drive "$_x1254_frag5" 0 || true)"
    if printf '%s\n' "$_x1254_f5f" | grep -qF 'warn: xdg-open fallback could not be removed — left in place (stale; opencode opens without it) — remove by hand if unwanted' &&
        printf '%s\n' "$_x1254_f5f" | grep -qF 'log: xdg-open shim removal FAILED: /usr/local/bin/xdg-open left in place' &&
        ! printf '%s\n' "$_x1254_f5f" | grep -qF 'log: xdg-open shim removed: opencode'; then
        pass "xdg stand-back leg: a failed removal warns and never claims it (#1254)"
    else
        fail "xdg stand-back failing arm broken (out=$(printf '%s' "$_x1254_f5f" | tr -d '\000-\037\177')) (#1254)"
    fi
    if printf '%s\n' "$_x1254_f5o" | grep -qF 'detail: xdg-open fallback removed: opencode 1.2.3 opens without one' &&
        ! printf '%s\n' "$_x1254_f5o" | grep -qF 'warn: xdg-open fallback could not be removed'; then
        pass "xdg stand-back leg: the success arm keeps its rows, no false warn (#1254)"
    else
        fail "xdg stand-back success arm broken (out=$(printf '%s' "$_x1254_f5o" | tr -d '\000-\037\177')) (#1254)"
    fi
else
    fail "xdg stand-back leg extractable (#1254 drive skipped)"
fi
if [ -n "$_x1254_frag6" ] && printf '%s' "$_x1254_frag6" | grep -qF 'ui_warn'; then
    pass "xdg heal leg extractable with the guard rows (#1254)"
    _x1254_f6f="$(_x1254_xds_drive "$_x1254_frag6" 1 || true)"
    _x1254_f6o="$(_x1254_xds_drive "$_x1254_frag6" 0 || true)"
    if printf '%s\n' "$_x1254_f6f" | grep -qF 'warn: xdg-open fallback could not be removed — left in place (it wins PATH over the real xdg-open unless that sits in an earlier entry); remove by hand' &&
        printf '%s\n' "$_x1254_f6f" | grep -qF 'log: xdg-open shim removal FAILED: /usr/local/bin/xdg-open left in place' &&
        ! printf '%s\n' "$_x1254_f6f" | grep -qF 'log: xdg-open shim removed: real xdg-open present'; then
        pass "xdg heal leg: a failed removal warns, the warn names the leftover with the PATH-order condition (#1254)"
    else
        fail "xdg heal failing arm broken (out=$(printf '%s' "$_x1254_f6f" | tr -d '\000-\037\177')) (#1254)"
    fi
    if printf '%s\n' "$_x1254_f6o" | grep -qF 'detail: xdg-open fallback removed: a real xdg-open on PATH took over' &&
        ! printf '%s\n' "$_x1254_f6o" | grep -qF 'warn: xdg-open fallback could not be removed'; then
        pass "xdg heal leg: the success arm keeps its rows, no false warn (#1254)"
    else
        fail "xdg heal success arm broken (out=$(printf '%s' "$_x1254_f6o" | tr -d '\000-\037\177')) (#1254)"
    fi
else
    fail "xdg heal leg extractable (#1254 drive skipped)"
fi
check_live "xdg shim guard construct present — presence-only; single-site deletion rides the occurrence-indexed span drives (#1254)" \
    "$LIB" -Fq 'if sudo rm -f /usr/local/bin/xdg-open; then'
check_live "legacy cli update rm rides its rc (#1254)" \
    "$LIB" -Fq 'if sudo rm -f /usr/local/bin/opencode-permissions-kit; then'

# --- 8. install.conf re-stamp: byte-exact splice lines + stable merge -----------
# The success/log lines carry the file's one remaining dq-splice pair —
# #346 wave 2 moved them, and a seam mutation passes every substring
# pin (the #331 a a-1 class): the rendered line must match FULL-LINE.
mkdir -p "$WORK/conf"
_ic_run() {
    # $1 = initial install.conf content
    printf '%s\n' "$1" >"$WORK/conf/install.conf"
    (
        CONFDIR="$WORK/conf"
        INSTALL_CONF="$WORK/conf/install.conf"
        NEW_OPENCODE_GROUP=ocgrp
        KIT_BRANCH=stable
        VERSION=9.9.9
        NEW_DDEV_VERSION=1.2.3
        _tmp_track() { echo "TRACK: $*"; }
        die() {
            echo "die: $*"
            exit 1
        }
        ui_success() { printf 'success: %s\n' "$*"; }
        log() { printf 'log: %s\n' "$*"; }
        sudo() { "$@"; } # scratch operands only: tee/chmod/mv pass through
        . "$LIB"
        update_finalize_install_conf
    ) 2>&1
}
_out=$(_ic_run 'DEFAULT_USER=dev
# my hand-written comment
OPENCODE_MAJOR=2
VERSION=0.0.1
KIT_CHANNEL=old
OPENCODE_GROUP=oldgrp
DDEV_VERSION=0.1.0
DEFAULT_USER=dev' || true)
if printf '%s\n' "$_out" | grep -qxF 'success: install.conf updated: VERSION=9.9.9 CHANNEL=stable OPENCODE_GROUP=ocgrp DDEV_VERSION=1.2.3' &&
    printf '%s\n' "$_out" | grep -qxF 'log: install.conf updated: VERSION=9.9.9 CHANNEL=stable OPENCODE_GROUP=ocgrp DDEV_VERSION=1.2.3' &&
    printf '%s\n' "$_out" | grep -qF 'TRACK: '"$WORK"'/conf/install.conf.opk-new.'; then
    pass "install.conf re-stamp: splice lines render byte-exactly, temp trap-registered"
else
    fail "install.conf re-stamp output broken (out=$_out)"
fi
# File content: STABLE MERGE (#965 S7). The old `| sort -u` reordered and
# deduped the whole hand-editable conf — comment structure destroyed among
# the keys, duplicate keep-lines collapsed. Readers take the LAST
# occurrence of a key (`tail -1` at the sed readers, last assignment wins
# in the sourcing readers), so order and duplicates never carried
# semantics: the keep-lines now stay in
# the operator's order (comments and duplicates intact), and the four
# owned keys append exactly once each, in the fixed write order. The
# rewrite stays idempotent. Exact byte-order pin (the set-equal form could
# not see a sort regression).
_ic_file="$WORK/conf/install.conf"
if [ "$(cat "$_ic_file")" = "$(printf '%s\n' \
    'DEFAULT_USER=dev' \
    '# my hand-written comment' \
    'OPENCODE_MAJOR=2' \
    'DEFAULT_USER=dev' \
    'OPENCODE_GROUP=ocgrp' \
    'KIT_CHANNEL=stable' \
    'VERSION=9.9.9' \
    'DDEV_VERSION=1.2.3')" ]; then
    pass "install.conf re-stamp: stable merge keeps operator order, comments and duplicates (#965 S7)"
else
    fail "install.conf re-stamp must stable-merge (got: $(cat "$_ic_file")) (#965 S7)"
fi

# --- 8b. #842: the major stamp is sanitized at the extraction point -------------
# install.conf is hand-editable root-owned bytes; when the binary probe is
# unparseable exactly then, the stamp feeds the transcript rows (the
# resolve-detail / warn / log arms) — and interior tabs, CR and ESC bytes
# used to ride in raw (transcript forging). The extraction runs through
# the house tr idiom at all THREE sites. Behaviorally pinned here: the
# REAL current_opencode_major (post-source opencode_version_line stub
# answering unparseable junk, the #439 b B2 rule — sourcing re-defines
# pre-source stubs; CONFDIR/INSTALL_CONF point at the scratch conf, the
# entry owns the real one — the major reader rides the seamed
# INSTALL_CONF resolver since #1172 U3). The sync_tui_registration twin
# (its behavioral drive needs the tui file staging) and the install-core
# site (the install flow) carry live-source presence pins instead —
# test-update-core.sh and test-install-core.sh pin the exact sanitize
# lines, comment-strip ridden (#857 a F5: the first cut claimed twin
# coverage the fixtures did not deliver).
_major_conf="$WORK/major-conf"
mkdir -p "$_major_conf"
_major_run() { # <conf-line> -> the helper's echoed major
    printf '%s\n' "$1" >"$_major_conf/install.conf"
    sh -c '
        CONFDIR="$1"
        INSTALL_CONF="$1/install.conf"
        . "$2"
        opencode_version_line() { echo "WARNING: unparseable junk"; }
        current_opencode_major
    ' _ "$_major_conf" "$LIB" 2>&1 || true
}
_maj_legit=$(_major_run 'OPENCODE_MAJOR="2"')
_maj_tab=$(_major_run "$(printf 'OPENCODE_MAJOR="a\tb"')")
_maj_esc=$(_major_run "$(printf 'OPENCODE_MAJOR="\033[31m2"')")
_maj_absent=$(_major_run 'VERSION=0.0.1')
if [ "$_maj_legit" = "2" ]; then
    pass "major stamp: a charset-clean stamp passes through unchanged (#842)"
else
    fail "major stamp: legit stamp corrupted (got=[$_maj_legit]) (#842)"
fi
if [ "$_maj_tab" = "a?b" ]; then
    pass "major stamp: interior control byte renders as '?' (#842)"
else
    fail "major stamp: tab rode raw into the value (got=[$_maj_tab]) (#842)"
fi
if [ "$_maj_esc" = "??31m2" ]; then
    pass "major stamp: ESC-sequence bytes render as '?', charset bytes survive (#842)"
else
    fail "major stamp: ESC bytes rode raw (got=[$_maj_esc]) (#842)"
fi
if [ "$_maj_absent" = "1" ]; then
    pass "major stamp: no key keeps the major-1 last resort (#842)"
else
    fail "major stamp: absent-key default drifted (got=[$_maj_absent]) (#842)"
fi
# The twin + install-core + uninstall-core sanitize lines: live-source
# COUNT pins (the #857 a F5 completion — the behavioral drive for these
# sites needs the tui staging / the install / uninstall flows; the
# construct line is the pinned surface, comment-strip ridden).
# update-core carries exactly FOUR tr idiom sites (current_opencode_major
# + the sync_tui_registration twin + the #932 W1+S2 group re-stamp gate's
# sanitize + the #992 U5 DDEV_VERSION re-stamp gate's sanitize),
# install-core exactly FOUR (the OPENCODE_MAJOR stamp + the #872
# DEFAULT_USER extraction sanitize + the #872 _oc_grp_disp display copy +
# the #921 _oc_pgrp_disp reuse-guard display copy), uninstall-core
# exactly NINE (the three gate WARN sanitizes _ou_bad/_ud_bad/_un_og_bad
# — the pr-00263 a F9 sanitized-echo shape — + the #931 trace trio
# _un_ocu_disp/_un_og_disp/_un_dg_disp + the git-heal developer-name
# copy _un_gh_dev_disp + the #872 group-removal copy _un_grp_disp + the
# #872 chown-hint copy _un_devgrp_disp) — a deleted or commented-out
# sanitize line drops its count and reds. The #921 home/file display
# copies (_oc_home_disp, _un_gh_home_disp, _un_gh_f_disp) ride the PATH
# allowlist (A-Za-z0-9_./-) and never match this name-shape needle; the
# git-protection _un_gpr_disp path copy is the same class.
_tr_uc=$(live_src "$LIB" | grep -cF "tr -c 'A-Za-z0-9_.-'" || true)
_tr_ic=$(live_src "$INSTALL_CORE" | grep -cF "tr -c 'A-Za-z0-9_.-'" || true)
_tr_unc=$(live_src "$UNINSTALL_CORE" | grep -cF "tr -c 'A-Za-z0-9_.-'" || true)
if [ "$_tr_uc" = "4" ] && [ "$_tr_ic" = "4" ] && [ "$_tr_unc" = "9" ]; then
    pass "major stamp: all 17 name-shape sanitize sites live (update-core x4, install-core x4, uninstall-core x9) (#842, #857 a F5, #872, #921, #932 W1+S2, #992 U5)"
else
    fail "major stamp: sanitize site drift (update-core=$_tr_uc/4 install-core=$_tr_ic/4 uninstall-core=$_tr_unc/9) (#842, #857 a F5, #872, #921, #932 W1+S2, #992 U5)"
fi

# --- 9. ddev stamp probe: the old stamp survives when nothing answers --------------
# Environment-marked (the 0.0.46a F2 class): the fallback probes the
# literal /usr/local/bin/ddev and /usr/bin/ddev paths — a ddev on the
# contributor host answers and the leg would test that host's version.
if [ -x /usr/local/bin/ddev ] || [ -x /usr/bin/ddev ] || command -v ddev >/dev/null 2>&1; then
    echo "  SKIP  ddev stamp probe keeps the old stamp (host has ddev on PATH or the probe paths)"
else
    mkdir -p "$WORK/ddev-conf"
    printf 'DDEV_VERSION=1.2.3\n' >"$WORK/ddev-conf/install.conf"
    _dv_out=$(
        (
            CONFDIR="$WORK/ddev-conf"
            INSTALL_CONF="$WORK/ddev-conf/install.conf"
            LIBDIR="$WORK/ldir-noprobe"
            OPENCODE_USER=opencode-no-such-user-424242
            . "$LIB"
            update_finalize_ddev_stamp
            printf 'STAMP=%s\n' "$NEW_DDEV_VERSION"
        ) 2>&1
    ) || true
    if printf '%s\n' "$_dv_out" | grep -qxF 'STAMP=1.2.3'; then
        pass "ddev stamp probe: old stamp survives when no binary answers"
    else
        fail "ddev stamp probe broken (out=$_dv_out)"
    fi
fi

# the candidate-loop absolute-value gate (issue #1205, the #1120 family
# shape): only an absolute candidate feeds the loop's [ -x ] probe — a
# relative command -v hit would classify against this process's CWD.
check_live "ddev stamp probe loop: only an absolute candidate feeds the probe (#1205)" \
    "$LIB" -qF '/*) [ -x "$_ddev_cand" ] && {'

# --- 16. pairing guard (#413): a version-skewed entry/lib pairing dies loud ----------
# The resolver (section 3) dies loud on a missing FILE; the guard closes
# the missing-FUNCTION twin — a core missing one renamed/newly-added
# function would abort the bare calls (cryptic rc 127 at best, set -e
# mid-update AFTER earlier phases ran; fail-soft silent skips are the
# uninstall shape). extract_func pulls the guard from the ENTRY; both
# directions run in fresh children: the real lib defines every function
# (rc 0), a truncated lib defining NOTHING fails on the FIRST name with
# the diagnosis line. The guard pins EVERY function the run needs,
# phases AND helpers (#452 — a helper-level skew aborts mid-update
# after partial work). The completeness riders derive the entry's own
# call list and the lib's own definitions and require every name inside
# the guard body — a function added to either side without the guard
# list cannot pass silently. Both riders grep a comment-stripped copy
# of the guard source (#452, conventions.md "Source-counting pins" over
# extracted blocks) and match with BOUNDARY-ANCHORED EREs (plain -qF
# would find section names as substrings of helper names in the list
# and a dropped name would false-pass).
_pg_src="$(extract_func "$UPDATE" update_pairing_guard)"
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
# rc-capture on the assignment (#499): a broken-non-empty extraction
# makes eval itself fatal in the child, and the bare assignment aborted
# the whole suite mid-run under set -e -- no tally, downstream pins
# unseen. The capture routes the child death into the assert's own row
# (the _pg_tr_rc idiom below).
_pg_full_rc=0
_pg_full=$(sh -c 'eval "$1"; . "$2"; update_pairing_guard; echo "rc=$?"' _ "$_pg_src" "$LIB" 2>&1) || _pg_full_rc=$?
_pg_tr_rc=0
_pg_tr_out="$(sh -c 'eval "$1"; update_pairing_guard' _ "$_pg_src" 2>&1)" || _pg_tr_rc=$?
if [ "$_pg_full_rc" -eq 0 ] && printf '%s' "$_pg_full" | grep -q 'rc=0'; then
    pass "pairing guard: real lib passes (every function defined) (#413)"
else
    fail "pairing guard must pass against the real lib (rc=$_pg_full_rc out=$_pg_full) (#413)"
fi
if [ "$_pg_tr_rc" -eq 1 ] &&
    printf '%s' "$_pg_tr_out" | grep -qF "function 'update_redeploy_library' missing from update-core.sh" &&
    printf '%s' "$_pg_tr_out" | grep -qF "version-skewed entry/lib pairing"; then
    pass "pairing guard: truncated lib dies loud naming the first missing function (#413)"
else
    fail "pairing guard must refuse a skewed pairing (rc=$_pg_tr_rc out=$_pg_tr_out) (#413)"
fi
# Comment-strip rider (conventions.md "Source-counting pins", the #451
# a Q3 shape): a commented-out guard wiring line must not satisfy the
# pin.
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the guard call must sit AFTER the update-core
# sourcing — moved above it, the guard would check an unloaded lib and
# refuse every healthy pairing. Missing anchor fails loud.
_pg_src_ln=$(live_src "$UPDATE" | grep -n '[.] "\$UPDATE_CORE"' | head -1 | cut -d: -f1) || true
_pg_call_ln=$(live_src "$UPDATE" | grep -nF 'update_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_pg_src_ln" ] && [ -n "$_pg_call_ln" ] && [ "$_pg_call_ln" -gt "$_pg_src_ln" ]; then
    pass "update.sh wires the guard right after the resolver (#413, order: source $_pg_src_ln < guard $_pg_call_ln)"
else
    fail "update.sh guard-after-resolver order violated""\
 (source: ${_pg_src_ln:-missing}, guard: ${_pg_call_ln:-missing})"
fi
_pg_missing=""
# A2 (#460): the digit class the #457 standard names -- no digit-bearing
# entry call exists today (latent), but a future update_2x_sync call
# would silently escape the extraction without it.
_pg_entfns="$(grep -oE '^[[:space:]]*update_[a-z0-9_]+[[:space:]]*$' "$UPDATE" |
    awk '{gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print}' | sort -u)"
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
    fail "phases called by update.sh but absent from the guard:$_pg_missing (#413)"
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
    fail "functions defined by update-core.sh but absent from the guard:$_pg_hmissing (#452, #455 a C2)"
fi

# Cross-lib stub rider (#456), strongest form like test-install-core's:
# every function defined by ANY sh/ lib (ui.sh exempt — its surface is
# update_ui_pairing_guard's, own rider in test-ui.sh) and CALLED by the
# entry or the core must be DEFINED in update.sh OR update-core.sh.
# update-core self-sources three libs (wsl-browser-bridge,
# ddev-handover, fs-baseline) with its own || stub arms — those count;
# xdg_shim_needed_for was the unswept example fixed with this wave
# (update-core asks deploy-lib, only lib_deploy was stubbed, and only
# for the missing-FILE case). Comment-stripped both sides. The lib
# list is what THIS RUN sources: the entry's resolver loops plus the
# three libs update-core self-sources with its own stub arms
# (wsl-browser-bridge, ddev-handover, fs-baseline) — not the whole
# sh/ glob, whose wrapper-side scripts define shell hooks (ddev(),
# note()) that are not update's callable surface. Token extraction
# stays line-separated: tr -d '[:space:]()' concatenates every
# definition into one token and the loop goes vacuous (the #456
# sabotage cycle found exactly that on the install twin, L4).
_xl_missing=""
UPDATE_ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/update.sh"
_xl_combined="$(
    live_src "$UPDATE_ENTRY"
    live_src "$LIB"
)"
[ -n "$_xl_combined" ] || _xl_missing="(stripped entry+core extraction empty)"
for _xl_rel in opencode-permissions-kit-lib/sh/staged-write.sh \
    opencode-permissions-kit-lib/sh/sudoers-deploy.sh \
    opencode-permissions-kit-lib/sh/secure-binary.sh \
    opencode-permissions-kit-lib/sh/deploy-lib.sh \
    opencode-permissions-kit-lib/sh/tui-plugin.sh \
    opencode-permissions-kit-lib/sh/git-check.sh \
    opencode-permissions-kit-lib/sh/log.sh \
    opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh \
    opencode-permissions-kit-lib/sh/ddev-handover.sh \
    opencode-permissions-kit-lib/sh/fs-baseline.sh; do
    _xl_lib="$SCRIPT_DIR/../../files/$_xl_rel"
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
    pass "every lib function entry-or-core calls is stubbed in update.sh/update-core.sh (#456)"
else
    fail "lib functions called but stubbed nowhere in update.sh/update-core.sh:$_xl_missing (#456)"
fi

# LOWS-1 (#371 A5, class sweep from install.sh): the pre-upgrade binary
# backup copy names its cause on failure — the bare call aborted the
# whole update cause-less under set -e (the helper prints nothing), and
# a swallowed failure would let the rc-2 restore path promise a restore
# point that does not exist.
if live_src "$LIB" |
    grep -qF 'error: pre-upgrade backup of $_sb_disp failed' &&
    live_src "$LIB" |
    grep -A2 -F 'error: pre-upgrade backup of $_sb_disp failed' |
        grep -qF 'return 1'; then
    pass "pre-upgrade binary backup failure aborts cause-loud (#371 A5 sweep; twin spelling #1076 pr 2)"
else
    fail "pre-upgrade binary backup still bare or cause-less (#371 A5 sweep; twin spelling #1076 pr 2)"
fi

# --- 16b. mode-true abort tail (#1040 R-d1) -----------------------------------
# The pre-upgrade backup failure's tail is mode-conditioned: a full update
# has re-deployed the kit phases by the time the binary upgrade runs (its
# tail names them); --only-binary skips every kit step by contract ("kit
# files untouched") and `opk upgrade-opencode` runs that mode (its tail is
# "nothing changed"). Both modes driven through the REAL update_binary_
# upgrade abort arm: SRC resolves through stubs, the durable backup dir
# comes from a scratch UPD_BACKUP_ROOT, SYSTEM_BIN is an executable scratch
# file (the :1117 assignment lives in update_binary_resecure, never called
# here), copy_binary_atomic stubbed to fail post-source (stubs sit AFTER
# sourcing — the 0.0.46a F2 class note above).
_ubm_bin="$WORK/ubm-bin-opencode"
printf '#!/bin/sh\n' >"$_ubm_bin"
chmod 755 "$_ubm_bin"
_ubm_out=$(
    sh -c '
        ONLY_BINARY=true
        SYSTEM_BIN="$1/ubm-bin-opencode"
        UPD_BACKUP_ROOT="$1/updbackups-m"
        ui_section() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$2"
        copy_binary_atomic() { return 1; }
        current_opencode_major() { echo 1; }
        resolve_latest_opencode_version() { echo "1.9.9"; }
        fetch_opencode_version() { echo /dev/null; }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        update_binary_upgrade
    ' _ "$WORK" "$LIB" 2>&1
) || true
_ubm_full_out=$(
    sh -c '
        ONLY_BINARY=false
        SYSTEM_BIN="$1/ubm-bin-opencode"
        UPD_BACKUP_ROOT="$1/updbackups-f"
        ui_section() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$2"
        copy_binary_atomic() { return 1; }
        current_opencode_major() { echo 1; }
        resolve_latest_opencode_version() { echo "1.9.9"; }
        fetch_opencode_version() { echo /dev/null; }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        update_binary_upgrade
    ' _ "$WORK" "$LIB" 2>&1
) || true
if printf '%s\n' "$_ubm_out" | grep -qF 'binary upgrade aborted, nothing changed' &&
    ! printf '%s\n' "$_ubm_out" | grep -qF 'earlier update steps' &&
    printf '%s\n' "$_ubm_full_out" | grep -qF 'earlier update steps have already applied changes' &&
    ! printf '%s\n' "$_ubm_full_out" | grep -qF 'aborted, nothing changed' &&
    ! printf '%s\n' "$_ubm_out" | grep -qF 'INSTALL_BIN'; then
    pass "binary abort tail is mode-true: --only-binary says nothing changed, full update names the applied steps (#1040 R-d1)"
else
    fail "binary abort tail must be mode-true (only-binary out=$_ubm_out full out=$_ubm_full_out) (#1040 R-d1)"
fi

# --- 16b-pin. the abort arm cleans the candidate staging dir (#1152) ------------
# The pre-upgrade backup-copy abort used to `return 1` straight past the
# function's tail cleanup, stranding the candidate staging dir -- the
# downloaded binary included -- in the host $TMPDIR. The two 16b drives
# above stub the fetch (nothing lands under $TMP), so their pins could not
# see the leak; this arm drives the same abort with a download shape that
# WRITES into $TMP (TMPDIR inside the registered $WORK) and asserts the
# scratch TMPDIR is empty afterwards.
_ubm_lk_td="$WORK/ubm-lk-tmpdir"
mkdir -p "$_ubm_lk_td"
_ubm_lk_out=$(
    TMPDIR="$_ubm_lk_td" sh -c '
        set -eu
        ONLY_BINARY=true
        BINARY_PATH=""
        UPGRADE_VERSION=""
        SYSTEM_BIN="$1/ubm-bin-opencode"
        UPD_BACKUP_ROOT="$1/updbackups-lk"
        ui_section() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$2"
        copy_binary_atomic() { return 1; }
        current_opencode_major() { echo 1; }
        resolve_latest_opencode_version() { echo "1.9.9"; }
        fetch_opencode_version() { mkdir -p "$1/dl" && printf "c\n" >"$1/dl/candidate" && echo "$1/dl/candidate"; }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        update_binary_upgrade
    ' _ "$WORK" "$LIB" 2>&1
) || true
if printf '%s\n' "$_ubm_lk_out" | grep -qF 'binary upgrade aborted, nothing changed' &&
    [ -z "$(find "$_ubm_lk_td" -mindepth 1 -print -quit 2>/dev/null)" ]; then
    pass "binary abort arm cleans the candidate staging dir (#1152)"
else
    fail "binary abort arm leaked the candidate staging dir (leftover=$(find "$_ubm_lk_td" -mindepth 1 2>/dev/null | head -3) out=$_ubm_lk_out) (#1152)"
fi

# --- 16b-pin b. the abort arm survives a failing cleanup rm (#1209 a B1) --------
# update.sh calls the function bare under set -eu, and inside the final
# compound of an AND-OR list a failing simple command kills the whole run
# (probed dash + bash, pr-1209 round a): an unguarded rm would collapse the
# abort's rc-1 contract into rm's rc and swallow the diagnostic. This drive
# FORCES the rm to fail (the fetch stub chmod 000s the candidate dir) under
# set -eu and asserts the abort render still happens -- without the guard
# the sh -c dies at the rm and the needle never prints.
_ubm_b1_td="$WORK/ubm-b1-tmpdir"
mkdir -p "$_ubm_b1_td"
_ubm_b1_out=$(
    TMPDIR="$_ubm_b1_td" sh -c '
        set -eu
        ONLY_BINARY=true
        BINARY_PATH=""
        UPGRADE_VERSION=""
        SYSTEM_BIN="$1/ubm-bin-opencode"
        UPD_BACKUP_ROOT="$1/updbackups-b1"
        ui_section() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$2"
        copy_binary_atomic() { return 1; }
        current_opencode_major() { echo 1; }
        resolve_latest_opencode_version() { echo "1.9.9"; }
        fetch_opencode_version() {
            mkdir -p "$1/dl" && printf "c\n" >"$1/dl/candidate" &&
                chmod 000 "$1" && echo "$1/dl/candidate"
        }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        update_binary_upgrade
    ' _ "$WORK" "$LIB" 2>&1
) || true
if printf '%s\n' "$_ubm_b1_out" | grep -qF 'binary upgrade aborted, nothing changed'; then
    pass "binary abort arm renders its diagnostic through a failing cleanup rm (#1209 a B1)"
else
    fail "binary abort arm died on a failing cleanup rm -- set -e guard missing (out=$_ubm_b1_out) (#1209 a B1)"
fi

# --- 17. update_ensure_backup_dir (#376 B5/B3'): durable root, lazy, fail-loud ----
# Behavioral: the helper creates the run's backup dir under
# UPD_BACKUP_ROOT (sandbox override of /var/backups — the DDEV_MIG_
# BACKUP_ROOT pattern), is idempotent within a run, and fails loud
# (rc 1, no dir) when the root cannot be created.
_UBW="$(work_new)"
_ubd_out=$(
    UPD_BACKUP_ROOT="$_UBW/root" sh -c '
        log() { echo "log: $*"; }
        . "$1"
        update_ensure_backup_dir && echo "rc1=0 dir=$UPD_BACKUP_DIR"
        update_ensure_backup_dir && echo "rc2=0 dir=$UPD_BACKUP_DIR"
    ' _ "$LIB" 2>&1
)
_ubd_dir=$(printf '%s\n' "$_ubd_out" | sed -n 's/^rc1=0 dir=//p' | head -1)
if [ -n "$_ubd_dir" ] && [ -d "$_ubd_dir" ] &&
    [ "$(printf '%s\n' "$_ubd_out" | grep -c 'log: update backup dir created')" -eq 1 ] &&
    printf '%s\n' "$_ubd_out" | grep -qF "rc2=0 dir=$_ubd_dir" &&
    [ "$(stat -c '%a' "$_ubd_dir")" = 700 ]; then
    pass "backup dir: created once per run, mode 700, path echoed (#376 B5)"
else
    fail "backup dir helper broken (out=$_ubd_out) (#376 B5)"
fi
mkdir -p "$_UBW/leafroot"  # EXISTS (mkdir -p passes) but unwritable: the
chmod 500 "$_UBW/leafroot" # failure lands on the LEAF mkdir — the
# pr-00429 a B3 arm (a pre-root failure never reaches the flag and
# cannot discriminate; verified both ways during sabotage)
_ubd_fail=$(UPD_BACKUP_ROOT="$_UBW/leafroot" sh -c '
        . "$1"
        if update_ensure_backup_dir; then echo "BAD: rc 0"; else echo "rc1=$?"; fi
        if update_ensure_backup_dir; then echo "BAD: second rc 0"; else echo "rc2=$?"; fi
    ' _ "$LIB" 2>&1)
chmod 700 "$_UBW/leafroot"
case "$_ubd_fail" in
    # Leading star (#1141): the arms now render their named-cause row
    # before the rc echoes — the rcs may sit anywhere in the capture,
    # both must still be rc 1.
    *rc1=1*rc2=1*)
        pass "backup dir: leaf failure fails loud rc 1, BOTH calls — the idempotence flag is not set on failure (pr-00429 a B3)"
        ;;
    *)
        fail "backup dir must refuse rc 1 on leaf failure, first AND second call (got $_ubd_fail) (pr-00429 a B3)"
        ;;
esac

# --- 17b. named-cause rows on the backup-dir mkdir arms (#1141) -------------------
# Both arms refused rc 1 with no row before (the callers rendered their own
# consequence rows, but the cause — which mkdir, which path — was invisible).
# Each drive forces ONE arm: the root arm via a FILE planted inside the root
# path (mkdir -p hits ENOTDIR), the leaf arm via an unwritable root
# (mkdir -m 700 in it fails); the assert demands the arm's named row and the
# OTHER arm's absence.
# Root arm: "$_UBW/blocker" is a FILE, UPD_BACKUP_ROOT points beneath it.
mkdir -p "$_UBW" 2>/dev/null
printf 'x' >"$_UBW/blocker"
_ubr_out=$(UPD_BACKUP_ROOT="$_UBW/blocker/root" sh -c '
        . "$1"
        if update_ensure_backup_dir; then echo "BAD: rc 0"; else echo "rc=$?"; fi
    ' _ "$LIB" 2>&1)
if printf '%s\n' "$_ubr_out" | grep -qF "rc=1" &&
    printf '%s\n' "$_ubr_out" | grep -qF "cannot create the update backup root $_UBW/blocker/root" &&
    printf '%s\n' "$_ubr_out" | grep -qF "update backup unavailable" &&
    ! printf '%s\n' "$_ubr_out" | grep -qF "cannot create the update backup dir "; then
    pass "backup dir: ROOT failure names its cause — path + hints, rc 1, no leaf row (#1141)"
else
    fail "backup dir root-failure row missing or wrong (out=$_ubr_out) (#1141)"
fi
# Leaf arm: the root exists but is unwritable (the section-17 shape, fresh
# fixture — the pinned row is this pin's own subject).
mkdir -p "$_UBW/leaf2root"
chmod 500 "$_UBW/leaf2root"
_ubl_out=$(UPD_BACKUP_ROOT="$_UBW/leaf2root" sh -c '
        . "$1"
        if update_ensure_backup_dir; then echo "BAD: rc 0"; else echo "rc=$?"; fi
    ' _ "$LIB" 2>&1)
chmod 700 "$_UBW/leaf2root"
if printf '%s\n' "$_ubl_out" | grep -qF "rc=1" &&
    printf '%s\n' "$_ubl_out" | grep -qF "cannot create the update backup dir $_UBW/leaf2root/update-" &&
    ! printf '%s\n' "$_ubl_out" | grep -qF "cannot create the update backup root "; then
    pass "backup dir: LEAF failure names its cause — path + hints, rc 1, no root row (#1141)"
else
    fail "backup dir leaf-failure row missing or wrong (out=$_ubl_out) (#1141)"
fi

# --- 17c. named-cause rows on install_binary's rc-1 arms (#1141) ------------------
# The probe (both spellings) and the copy_binary_atomic deploy refused bare
# before; the caller's generic "verification/install" row cannot tell the
# legs apart. Each drive runs the REAL install_binary with the seam stubs
# minimal: the candidate fixture decides the probe outcome, _opk_timeout_ok
# selects the probe spelling, the copy stub forces the deploy failure.
_IBW="$WORK/ibm"
mkdir -p "$_IBW"
# Probe failure, timeout spelling: _opk_timeout_ok answers 0 -> `timeout 30`
# runs the candidate. The candidate is a non-executable file (probe rc != 0).
printf 'not a binary' >"$_IBW/cand"
chmod 644 "$_IBW/cand"
_ibp_out=$(
    SYSTEM_BIN="$_IBW/system" OPENCODE_USER="$(id -un)" BINARY_GROUP="$(id -gn)" sh -c '
        . "$1"
        # Stubs AFTER the sourcing (#1141 sabotage cycle M6 finding): the
        # lib defines _opk_timeout_ok itself, so a pre-source stub is
        # silently overwritten — the drive then runs the REAL probe and
        # the spelling selection is host luck, not the fixture.
        _opk_timeout_ok() { return 0; }
        if install_binary "$2/cand"; then echo "BAD: rc 0"; else echo "rc=$?"; fi
    ' _ "$LIB" "$_IBW" 2>&1
)
if printf '%s\n' "$_ibp_out" | grep -qF "rc=1" &&
    printf '%s\n' "$_ibp_out" | grep -qF "failed the --version probe" &&
    printf '%s\n' "$_ibp_out" | grep -qF "binary left untouched" &&
    ! printf '%s\n' "$_ibp_out" | grep -qF "deploying the candidate binary failed"; then
    pass "install_binary: probe failure (timeout spelling) names the probe leg, rc 1 (#1141)"
else
    fail "install_binary probe-failure row missing or wrong (out=$_ibp_out) (#1141)"
fi
# Probe failure, unbounded spelling: _opk_timeout_ok answers 1 -> the bare
# candidate run. Same candidate fixture.
_ibu_out=$(
    SYSTEM_BIN="$_IBW/system" OPENCODE_USER="$(id -un)" BINARY_GROUP="$(id -gn)" sh -c '
        . "$1"
        _opk_timeout_ok() { return 1; }
        if install_binary "$2/cand"; then echo "BAD: rc 0"; else echo "rc=$?"; fi
    ' _ "$LIB" "$_IBW" 2>&1
)
if printf '%s\n' "$_ibu_out" | grep -qF "rc=1" &&
    printf '%s\n' "$_ibu_out" | grep -qF "failed the --version probe"; then
    pass "install_binary: probe failure (unbounded spelling) names the probe leg (#1141)"
else
    fail "install_binary unbounded-probe row missing or wrong (out=$_ibu_out) (#1141)"
fi
# Deploy failure: the candidate RUNS (executable --version responder, real
# probe passes both spellings — the unbounded one is deterministic), then the
# copy stub refuses: the row must name the deploy leg, not the probe leg.
printf '#!/bin/sh\necho "opencode v9.9.9"\n' >"$_IBW/cand"
chmod 755 "$_IBW/cand"
_ibd_out=$(
    SYSTEM_BIN="$_IBW/system" OPENCODE_USER="$(id -un)" BINARY_GROUP="$(id -gn)" sh -c '
        . "$1"
        sudo() { :; }
        _opk_timeout_ok() { return 1; }
        opencode_version_line() { echo "opencode v9.9.8"; }
        copy_binary_atomic() { return 1; }
        if install_binary "$2/cand"; then echo "BAD: rc 0"; else echo "rc=$?"; fi
    ' _ "$LIB" "$_IBW" 2>&1
)
if printf '%s\n' "$_ibd_out" | grep -qF "rc=1" &&
    printf '%s\n' "$_ibd_out" | grep -qF "deploying the candidate binary failed" &&
    ! printf '%s\n' "$_ibd_out" | grep -qF "failed the --version probe"; then
    pass "install_binary: deploy failure names the copy leg (#1141)"
else
    fail "install_binary deploy-failure row missing or wrong (out=$_ibd_out) (#1141)"
fi

# --- 18. library rollback (#376 B5): failed lib_deploy restores the tree -----------
# lib_deploy stubbed to rc 1 after half-planting a new file (the mixed
# old/new state of the finding): the section must move the mixed tree
# aside, restore the pre-update backup, and die — with real cp/mv (no
# sudo in the rollback legs; scratch paths only).
mkdir -p "$WORK/ldir2" # the pre-update tree the rollback restores
printf 'old-lib-2\n' >"$WORK/ldir2/marker-old.txt"
_lrb_out=$(
    UPD_BACKUP_ROOT="$WORK/updbackups2" sh -c '
        FILES_ROOT="$1/froot"
        LIBDIR="$1/ldir2"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        die() { echo "die: $*"; exit 1; }
        lib_deploy() { echo "new-lib" >"$LIBDIR/planted-new.txt"; return 1; }
        sudo() { echo "SUDO: $*"; }
        . "$2"
        update_redeploy_library
    ' _ "$WORK" "$LIB" 2>&1
) || true
if printf '%s\n' "$_lrb_out" | grep -qF 'warn: library re-deploy FAILED — previous library tree restored' &&
    printf '%s\n' "$_lrb_out" | grep -qF 'die: library re-deploy failed — update aborted' &&
    [ -f "$WORK/ldir2/marker-old.txt" ] &&
    [ ! -f "$WORK/ldir2/planted-new.txt" ] &&
    [ -n "$(find "$WORK/updbackups2" -maxdepth 2 -name 'lib-failed.*' -type d 2>/dev/null)" ] &&
    [ -f "$(find "$WORK/updbackups2" -maxdepth 2 -name 'lib-failed.*' -type d 2>/dev/null | head -1)/planted-new.txt" ]; then
    pass "failed lib_deploy: mixed tree moved aside, pre-update tree restored (#376 B5)"
else
    fail "failed lib_deploy must restore the pre-update tree (out=$_lrb_out) (#376 B5)"
fi
# The aborted run leaves the fresh backup dir with BOTH trees for
# inspection — the recovery material survives the abort (the old
# volatile-mktemp loss class is what #376 B3' closes).
_lrb_bdir=$(find "$WORK/updbackups2" -maxdepth 1 -name 'update-*' -type d 2>/dev/null | head -1)
if [ -f "$_lrb_bdir/lib/marker-old.txt" ]; then
    pass "failed deploy keeps the pre-update copy as recovery material (#376 B5)"
else
    fail "recovery copy missing after failed deploy (#376 B5)"
fi

# --- 18c. planted directory at the generated lib-failed.$$ name (issue #1038) ------
# The §18 drive's shape with a directory planted at the generated name
# (the driver's OWN $$ — the pid the name will use; the lib_deploy stub
# plants it on failure, the gate->mv window shape): rename(2) onto an
# existing DIRECTORY nests the tree INSIDE it and returns 0 — the run
# would claim the mixed state was moved aside. The [ -d ] pre-gate must
# refuse: the tree stays at $LIBDIR, the plant stays EMPTY, the
# manual-restore arm names the recovery material.
mkdir -p "$WORK/ldir5"
printf 'old-lib-5\n' >"$WORK/ldir5/marker-old.txt"
_lrp_out=$(
    UPD_BACKUP_ROOT="$WORK/updbackups5" sh -c '
        FILES_ROOT="$1/froot"
        LIBDIR="$1/ldir5"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        die() { echo "die: $*"; exit 1; }
        lib_deploy() {
            # the window plant: a directory at the generated name,
            # created between the backup leg and the failed deploy
            mkdir "$UPD_BACKUP_DIR/lib-failed.$$"
            return 1
        }
        sudo() { echo "SUDO: $*"; }
        . "$2"
        update_redeploy_library
    ' _ "$WORK" "$LIB" 2>&1
) || true
_lrp_plant="$(find "$WORK/updbackups5" -maxdepth 3 -name 'lib-failed.*' -type d 2>/dev/null | head -1)"
if printf '%s\n' "$_lrp_out" | grep -qF 'library re-deploy FAILED and the automatic restore did not complete' &&
    printf '%s\n' "$_lrp_out" | grep -qF 'recoverable at' &&
    printf '%s\n' "$_lrp_out" | grep -qF 'die: library re-deploy failed — update aborted' &&
    [ -n "$_lrp_plant" ] &&
    [ -z "$(ls -A "$_lrp_plant")" ] &&
    [ -f "$WORK/ldir5/marker-old.txt" ]; then
    pass "planted lib-failed dir: move-aside refused, nothing nested, manual arm names the material (issue #1038)"
else
    fail "planted lib-failed dir must refuse the move-aside (out=$_lrp_out) (issue #1038)"
fi

# Docs twin of 18c (issue #1179 T1, LOW): update.md names the generated
# rollback-refusal name with its pid suffix — the pre-gate above refuses
# a directory at lib-failed.$$ (update-core.sh), never the bare literal
# the old doc spelled, which a reader would plant without hitting the
# gate. check_live, not the raw docs-pin shape: the var name's prefix
# walk (UPDATE_MD -> UPDATE, the registered update.sh source) trips
# rule 2's fail-loud direction, so the site converts on sight (lint
# suggestion, maintainer steering 2026-12-28). The needle sits on a
# prose line, never a heading, so the strip cannot mask it; count 1.
UPDATE_MD="$SCRIPT_DIR/../../docs/how-to/update.md"
check_live "update.md: the rollback-refusal name carries the pid suffix (#1179 T1)" \
    "$UPDATE_MD" -Fq 'lib-failed.<pid>'

# --- 18b. old-layout prune failure + dangling-symlink arms (pr-891 a F1) ---------
# The install twin's executed drive (test-install-core.sh) covers the same
# fix there; this drive covers the update side: an rm that FAILS must warn
# and leave the path, a DANGLING symlink ([ -e ] is false — it follows
# links) must still be removed and announced. The sudo stub fails exactly
# one rm (the ddev-as-opencode operand); every other rm runs real.
mkdir -p "$WORK/ldir3" "$WORK/updbackups3"
printf 'stub\n' >"$WORK/ldir3/ddev-as-opencode.sh"
ln -s "$WORK/ldir3/nonexistent-target" "$WORK/ldir3/ddev-handover.sh"
_upf_out=$(
    UPD_BACKUP_ROOT="$WORK/updbackups3" sh -c '
        FILES_ROOT="$1/froot"
        LIBDIR="$1/ldir3"
        log() { echo "log: $*"; }
        ui_section() { :; }
        ui_success() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        die() { echo "die: $*"; exit 1; }
        lib_deploy() { return 0; }
        sudo() {
            if [ "$1" = rm ] && printf "%s" "$*" | grep -q ddev-as-opencode; then
                return 1
            fi
            "$@"
        }
        . "$2"
        update_redeploy_library
    ' _ "$WORK" "$LIB" 2>&1
) || true
if printf '%s\n' "$_upf_out" | grep -qF "warn: could not remove old file: $WORK/ldir3/ddev-as-opencode.sh" &&
    printf '%s\n' "$_upf_out" | grep -qF "log: old-layout cleanup FAILED for $WORK/ldir3/ddev-as-opencode.sh" &&
    [ -f "$WORK/ldir3/ddev-as-opencode.sh" ] &&
    [ ! -L "$WORK/ldir3/ddev-handover.sh" ] &&
    printf '%s\n' "$_upf_out" | grep -qF "detail: removed old file: $WORK/ldir3/ddev-handover.sh" &&
    printf '%s\n' "$_upf_out" | grep -qF 'log: library re-deployed'; then
    pass "old-layout cleanup failure arms: rm failure warns + path survives, dangling symlink removed, re-deploy succeeds (pr-891 a F1)"
else
    fail "old-layout cleanup failure arms drive (out=$_upf_out) (pr-891 a F1)"
fi

# --- 19. binary backup base is durable (#376 B3') ---------------------------------
# Static + executed hybrid: no volatile mktemp may remain in the
# upgrade path, the backup lands in $UPD_BACKUP_DIR/bin, and the
# no-backup-dir arm skips the upgrade loudly instead of proceeding
# unprotected (driven through update_binary_upgrade with the fetch
# already resolved: SRC set, TMP/_BIN_TMP empty, install_binary
# stubbed — the helper under test is the backup-base selection).
_b3p_out=$(UPD_BACKUP_ROOT="/nonexistent-root-$$" sh -c '
        SRC="/dev/null"
        TMP=""
        _BIN_TMP=""
        UPD_BACKUP_ROOT="$UPD_BACKUP_ROOT"
        export UPD_BACKUP_ROOT
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { :; }
        ui_success() { :; }
        die() { echo "die: $*"; exit 1; }
        copy_binary_atomic() { echo "CBA: $*"; return 0; }
        secure_binary() { return 0; }
        current_opencode_major() { echo 1; }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        rm() { echo "RM: $*"; command rm "$@"; }
        . "$1"
        # Post-source stubs (maintainer steering 2026-11-09, the 0.0.46a
        # F2 class): update-core.sh DEFINES its own resolver, fetch,
        # major probe, installer and TUI registration — pre-source stubs
        # for those five are dead (sourcing re-defines them; the former
        # pre-source sync_tui_registration stub was removed for exactly
        # that reason, #439 b B2), so this pin ran the REAL network path
        # on every green run (api.github.com resolve + release-asset
        # download), reddening whenever the shared host-IP budget was
        # exhausted. The helper under test is the backup-base selection;
        # resolution/fetch behavior is pinned hermetically in
        # test-update-flags.sh (curl stub). Stubs must sit AFTER sourcing.
        ui_section() { :; }
        current_opencode_major() { echo 1; }
        resolve_latest_opencode_version() { echo "1.9.9"; }
        fetch_opencode_version() { echo /dev/null; }
        install_binary() { echo "INSTALL_BIN"; return 0; }
        update_binary_upgrade
    ' _ "$LIB" 2>&1)
if printf '%s\n' "$_b3p_out" | grep -qF 'warn: no durable backup dir available — opencode binary upgrade skipped (nothing changed)' &&
    ! printf '%s\n' "$_b3p_out" | grep -qF 'INSTALL_BIN' &&
    ! grep -q 'opencode-upgrade-backup' "$LIB"; then
    pass "binary upgrade: no backup dir means no upgrade, volatile mktemp gone (#376 B3')"
else
    fail "binary upgrade backup base regression (out=$_b3p_out) (#376 B3)"
fi
# Comment-strip rider (conventions.md "Source-counting pins",
# #458): the literal must count only in live lines -- a commented-out
# backup line must not satisfy the pin. check_live carries the rider
# (#460): the plain check helper takes argv, not a pipe, but check_live
# is the single-file pipe shape.
check_live "binary upgrade backs up into the durable update dir (#377-less, #376 B3')" \
    "$LIB" -qF 'BACKUP_DIR="$UPD_BACKUP_DIR/bin"'
# B4 class sweep: the upgrade flow's OWN mktemp (the candidate download
# staging dir) gets the named-cause guard — set -e would abort the whole
# update on the raw error; the guard degrades to the best-effort skip
# (binary untouched, warn + log). Driven with a pinned --version and an
# uncreatable TMPDIR (uid-independent failure injection).
_b4g_out=$(UPGRADE_VERSION=9.9.9 TMPDIR="/nonexistent-b4g-$$" sh -c '
        ui_section() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { :; }
        ui_success() { :; }
        log() { echo "log: $*"; }
        install_binary() { echo "BAD: install_binary ran"; return 0; }
        . "$1"
        update_binary_upgrade
    ' _ "$LIB" 2>&1)
if printf '%s\n' "$_b4g_out" | grep -qF 'warn: mktemp failed (is $TMPDIR writable?) — opencode binary upgrade skipped, binary left untouched' &&
    printf '%s\n' "$_b4g_out" | grep -qF 'log: opencode binary upgrade skipped: mktemp failed' &&
    ! printf '%s\n' "$_b4g_out" | grep -qF 'BAD: install_binary ran'; then
    pass "upgrade-flow mktemp failure degrades to the loud skip (#376 B4 sweep)"
else
    fail "upgrade-flow mktemp guard broken (out=$_b4g_out) (#376 B4 sweep)"
fi

# --- 19b. the --binary-path tail returns 0 on every arm (#479 a F2) -----------------
# update_binary_upgrade ends with the candidate-dir cleanup; as a
# boolean `[ -n "$TMP" ] && rm` tail it returned 1 whenever TMP was
# unset — always in --binary-path mode — and the bare set -e caller in
# update.sh died silently after the binary phase (finalize phases and
# the summary skipped), SUCCESS runs included. The if-form keeps the
# tail rc 0. Driven with a real executable candidate and an available
# backup base, both install outcomes must return 0.
_f2cand="$WORK/f2-candidate"
printf '#!/bin/sh\nexit 0\n' >"$_f2cand"
chmod +x "$_f2cand"
_f2_run() { # <install-rc> — run the REAL update_binary_upgrade in
    # --binary-path mode; the subshell rc IS the function rc
    _ibrc="$1"
    BINARY_PATH="$_f2cand" SYSTEM_BIN="" BINARY_GROUP="$(id -gn)" \
    UPD_BACKUP_ROOT="$WORK/f2-backup" sh -c '
        ui_section() { :; }
        ui_detail() { :; }
        ui_success() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$1"
        # The pre-source ui_*/log stubs above are LIVE (update-core
        # expects the entry helper set and defines none of them); the
        # three below override functions update-core DOES define —
        # post-source placement per the #439 b B2 lesson (pre-source
        # stubs would be re-defined away).
        update_ensure_backup_dir() {
            UPD_BACKUP_DIR="$UPD_BACKUP_ROOT"
        }
        current_opencode_major() { echo 1; }
        _ibrc="$2"
        install_binary() { return "$_ibrc"; }
        update_binary_upgrade
    ' _ "$LIB" "$_ibrc" 2>/dev/null
}
_f2_bad=""
for _f2arm in 0 1; do
    _f2rc=0
    _f2_run "$_f2arm" || _f2rc=$?
    [ "$_f2rc" -eq 0 ] || _f2_bad="$_f2_bad install-rc=$_f2arm fn-rc=$_f2rc"
done
if [ -z "$_f2_bad" ]; then
    pass "binary upgrade returns 0 in --binary-path mode, install success and failure both (#479 a F2)"
else
    fail "binary upgrade --binary-path tail kills the update ($_f2_bad) (#479 a F2)"
fi

# --- 20. shell-hook rc backups (#425): copy before edit, degrade loud --------------
# The install-side rc invariant (PR #424) holds update-side: every rc
# file touched by the hook loop gets a recovery copy in the update
# backup dir FIRST; a failed copy degrades loudly and the edit still
# runs (the #424 a S2 doctrine — the hooks are load-bearing heals).
_RCB="$(work_new)"
mkdir -p "$_RCB/home"
printf 'export PATH="/usr/local/bin:$PATH"\n' >"$_RCB/home/.bashrc"
# NOTE: the env assignments ride the sh -c PREFIX line — split lines
# would leave them unexported in this shell and the child would see
# only UPD_BACKUP_ROOT (the silent no-op arm of the function).
_rcb_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCB/home" OPENCODE_USER=oc \
        UPD_BACKUP_ROOT="$_RCB/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
_rcb_bdir=$(find "$_RCB/backups" -maxdepth 1 -name 'update-*' -type d 2>/dev/null | head -1)
if [ -f "$_rcb_bdir/rc-.bashrc" ] &&
    [ "$(cat "$_rcb_bdir/rc-.bashrc")" = 'export PATH="/usr/local/bin:$PATH"' ] &&
    grep -qF 'opencode-permissions-kit/sh/shell-warn.sh' "$_RCB/home/.bashrc"; then
    pass "shell hooks: rc file backed up before the edit (#425)"
else
    fail "shell hooks must back up the rc file before editing it (out=$_rcb_out) (#425)"
fi
# Degradation arm: the backup root cannot be created — the warn fires
# and the hook is STILL appended (no recovery copy, never a silent or
# missing hook).
_RCB2="$(work_new)"
mkdir -p "$_RCB2/home" "$_RCB2/full"
chmod 500 "$_RCB2/full"
printf 'x\n' >"$_RCB2/home/.profile"
_rcb2_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCB2/home" OPENCODE_USER=oc \
        UPD_BACKUP_ROOT="$_RCB2/full/nodir" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
chmod 700 "$_RCB2/full"
if printf '%s\n' "$_rcb2_out" | grep -qF 'warn: could not back up' &&
    printf '%s\n' "$_rcb2_out" | grep -qF 'log: rc backup FAILED' &&
    grep -qF 'opencode-permissions-kit/sh/shell-warn.sh' "$_RCB2/home/.profile"; then
    pass "shell hooks: failed backup degrades loud, hook still applied (#425)"
else
    fail "failed rc backup must degrade loudly without skipping the hook (out=$_rcb2_out) (#425)"
fi

# --- #893 WO-A: a comment mentioning the hook path must not suppress the
# append. The old substring probes matched prose; the anchored probes match
# the hook line only. Canonical user so the ddev hook arm runs too.
_RCA="$(work_new)"
mkdir -p "$_RCA/home"
printf '# see docs for opencode-permissions-kit/sh/shell-warn.sh\n' >"$_RCA/home/.bashrc"
_rca_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCA/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCA/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
_rca_sw="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ]' "$_RCA/home/.bashrc" || true)"
if [ "$_rca_sw" = 1 ] &&
    grep -qF '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ]' "$_RCA/home/.bashrc"; then
    pass "shell hooks: path-mentioning comment does not suppress either append (#893 WO-A)"
else
    fail "anchored probes must append despite a path-mentioning comment (sw=$_rca_sw out=$_rca_out) (#893 WO-A)"
fi

# --- #893 WO-B → #986: a symlinked rc is skipped, never written through -------
# The #960 policy (a link is user structure, never written through) covers
# the rc loops themselves since #986: a link at the rc path — dotfile-manager
# or planted — takes the loud skip BEFORE the backup read and every write.
# The link survives, the target keeps its bytes, no backup tree, no hook
# line anywhere. (The pre-#986 behavior this fixture asserted — the rewrite
# sed editing the dotfile-manager target in place through --follow-symlinks
# — is retired with the gate; the #895 a A9 temp-placement fixture below
# shared that route and is retired with it.)
_RCS="$(work_new)"
mkdir -p "$_RCS/home" "$_RCS/dotfiles"
printf 'original target bytes\n' >"$_RCS/dotfiles/bashrc"
ln -s ../dotfiles/bashrc "$_RCS/home/.bashrc"
_rcs_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCS/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCS/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
if [ -L "$_RCS/home/.bashrc" ] &&
    [ "$(cat "$_RCS/dotfiles/bashrc")" = "original target bytes" ] &&
    ! grep -qF 'opencode-permissions-kit' "$_RCS/dotfiles/bashrc" &&
    [ ! -d "$_RCS/backups" ] &&
    printf '%s' "$_rcs_out" | grep -qF '.bashrc is a symlink (user-managed)' &&
    ! printf '%s' "$_rcs_out" | grep -qF 'symlink in the chain'; then
    pass "shell hooks: symlinked rc skipped loud — link survives, target untouched (#986)"
else
    fail "symlinked rc must skip, never write through (link=$([ -L "$_RCS/home/.bashrc" ] && echo yes || echo no) out=$_rcs_out) (#986)"
fi

# --- #986: the walker leg — a refused chain skips the rc loud ------------------
# The leaf arm above fires before the walker; this arm drives the walker
# refusal itself (the walker's own verdicts are pinned in
# test-staged-write.sh): the skip names the chain and the fix hint, no
# backup tree, no write — and the leaf row must stay out (the skip routes
# through THIS leg, not the leaf arm).
_RCQ="$(work_new)"
mkdir -p "$_RCQ/home"
printf 'regular rc\n' >"$_RCQ/home/.bashrc"
_rcq_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCQ/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCQ/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 1; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
if [ "$(cat "$_RCQ/home/.bashrc")" = "regular rc" ] &&
    [ ! -d "$_RCQ/backups" ] &&
    printf '%s' "$_rcq_out" | grep -qF 'log: rc hook writes skipped: symlink in the chain to' &&
    printf '%s' "$_rcq_out" | grep -qF 'fix: sudo opk update' &&
    ! printf '%s' "$_rcq_out" | grep -qF 'is a symlink (user-managed)'; then
    pass "shell hooks: a refused chain skips the rc loud — no write, no backup (#986)"
else
    fail "chain-gate refusal must skip the rc write loud (out=$_rcq_out) (#986)"
fi

# --- #1180 disposition: the update rc loop's accepted FIFO-swap hang is documented
# The rationale rides the loop at the site (the #428 disposition
# idiom): window shape, reachability (the whole-home refusal names
# exactly these startup files), impact. Deliberately UN-RIDDEN
# (conventions.md "Source-counting pins"): the pinned bytes are a
# COMMENT — the strip rider would delete exactly them; the comment IS
# the pinned construct, inverted by design.
if grep -qF '#1180 disposition: rc-hook loop (update side)' "$LIB"; then
    pass "update rc-loop disposition documented at the site (#1180)"
else
    fail "update rc-loop disposition comment missing or reworded (#1180)"
fi

# --- #895 a A2: the coexisting-spellings dedupe converges to ONE line ---------
# The #881 WO-1 claim on the reflowed arms: a rc carrying BOTH spellings
# (reachable via the pre-0.0.29 re-install shape) rewrites into two identical
# current lines, and the GNU 0,/re/ first-match range keeps the first and
# drops the later duplicate. No pin drove that input; this fixture does.
_RCD="$(work_new)"
mkdir -p "$_RCD/home"
printf '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # legacy\n' >"$_RCD/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # current\n' >>"$_RCD/home/.bashrc"
_rcd_rc=0
_rcd_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCD/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCD/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
) || _rcd_rc=$?
_rcd_cur="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ]' "$_RCD/home/.bashrc" || true)"
_rcd_leg="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ]' "$_RCD/home/.bashrc" || true)"
if [ "$_rcd_rc" -eq 0 ] && [ "$_rcd_cur" = 1 ] && [ "$_rcd_leg" = 0 ]; then
    pass "shell hooks: both-spellings rc converges to exactly one current line (#895 a A2)"
else
    fail "coexisting-spellings dedupe must keep the first current line only (rc=$_rcd_rc cur=$_rcd_cur leg=$_rcd_leg out=$_rcd_out) (#895 a A2)"
fi

# --- #895 a A9: RETIRED with the #986 rc-loop link gate ------------------------
# The fixture proved the momentary sed temp lands next to a LINKED rc's
# target (the edit succeeds through a symlink from an unwritable home —
# temp and rename live in the target's directory). #986 refuses linked rc
# files before any write, so the loop no longer reaches sed through a link
# and the route this fixture drove is unreachable. The flag itself stays on
# every sed arm (the WO-B count pin below — race-window belt for a link
# swapped in after the gate, #986).

# --- #895 b B3: the update-side narrowing-cost claim is pinned ----------------
# update-core's A4 comment says a hand-written UNguarded hook line misses the
# anchored probe and gets the guarded line appended BESIDE it — this fixture
# drives exactly that input (the install-side twin is pinned by _wa_n2).
_RCU="$(work_new)"
mkdir -p "$_RCU/home"
printf '. /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh\n' >"$_RCU/home/.bashrc"
_rcu_rc=0
_rcu_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCU/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCU/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
) || _rcu_rc=$?
_rcu_n="$(grep -cF '. /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh' "$_RCU/home/.bashrc" || true)"
if [ "$_rcu_rc" -eq 0 ] && [ "$_rcu_n" = 2 ]; then
    pass "shell hooks: unguarded functional line gets the guarded line appended beside it (#895 b B3)"
else
    fail "unguarded hook line must document the duplicate append (rc=$_rcu_rc n=$_rcu_n out=$_rcu_out) (#895 b B3)"
fi

# --- #897: the rewrite arms are address-restricted to the kit hook line ------
# A rc whose LEGACY hook lines AND unrelated mentions of the retired paths
# coexist: the hook lines rewrite (both path occurrences on the line), the
# mentions survive. The pre-#897 arms (unrestricted s|…|…|g) rewrote every
# occurrence in the file — the comment and the variable below both carried a
# retired path and were silently mutated by an update. The #899 a C2 legs
# close the line-count blind spot: a hook line must NEVER carry the retired
# path beside its current head (the combined address+g regression shape the
# bare grep -c legs could not see), and the mention lines must survive
# verbatim — under the combined regression shape it is the mixed hook LINE
# that satisfies the bare counts while the rewritten comment carries no
# retired path at all; the curleg and comment legs are what close it.
_RCM="$(work_new)"
mkdir -p "$_RCM/home"
printf '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # legacy\n' >"$_RCM/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # legacy ddev\n' >>"$_RCM/home/.bashrc"
printf '# /usr/local/lib/opencode-permissions-kit/shell-warn.sh was retired\n' >>"$_RCM/home/.bashrc"
printf 'OLD_DDEV_HOOK=/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh\n' >>"$_RCM/home/.bashrc"
_rcm_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCM/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCM/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
_rcm_swcur="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ]' "$_RCM/home/.bashrc" || true)"
_rcm_dvcur="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ]' "$_RCM/home/.bashrc" || true)"
_rcm_swleg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/shell-warn.sh' "$_RCM/home/.bashrc" || true)"
_rcm_dvleg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' "$_RCM/home/.bashrc" || true)"
_rcm_swcurleg="$(grep -F 'sh/shell-warn.sh ]' "$_RCM/home/.bashrc" | grep -cF '/usr/local/lib/opencode-permissions-kit/shell-warn.sh' || true)"
_rcm_dvcurleg="$(grep -F 'sh/ddev-terminal.sh ]' "$_RCM/home/.bashrc" | grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' || true)"
_rcm_comment="$(grep -cF '# /usr/local/lib/opencode-permissions-kit/shell-warn.sh was retired' "$_RCM/home/.bashrc" || true)"
if [ "$_rcm_swcur" = 1 ] && [ "$_rcm_dvcur" = 1 ] &&
    [ "$_rcm_swleg" = 1 ] && [ "$_rcm_dvleg" = 1 ] &&
    [ "$_rcm_swcurleg" = 0 ] && [ "$_rcm_dvcurleg" = 0 ] &&
    [ "$_rcm_comment" = 1 ]; then
    pass "shell hooks: legacy hook lines rewrite, unrelated retired-path mentions survive (#897, #899 a C2)"
else
    fail "rewrite arms must mutate only the kit hook line, never user mentions (sw=$_rcm_swcur/$_rcm_swleg ddev=$_rcm_dvcur/$_rcm_dvleg curleg=$_rcm_swcurleg/$_rcm_dvcurleg comment=$_rcm_comment out=$_rcm_out) (#897, #899 a C2)"
fi

# --- #899 a C3: a MIXED hook line heals fully, and the dedupe keeps it --------
# Current head + legacy source tail: the pre-#897 unrestricted arm healed the
# tail, the #897 legacy-head-only address stopped doing that (and in
# mixed-first ordering the dedupe then kept the broken line and deleted the
# genuine current one). The widened address matches BOTH kit heads, so the
# mixed line rewrites to fully current BEFORE the dedupe — the surviving
# first line carries no retired path.
_RCX="$(work_new)"
mkdir -p "$_RCX/home"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # mixed\n' >"$_RCX/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # genuine\n' >>"$_RCX/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # mixed ddev\n' >>"$_RCX/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # legacy ddev\n' >>"$_RCX/home/.bashrc"
_rcx_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCX/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCX/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
)
_rcx_swfull="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh' "$_RCX/home/.bashrc" || true)"
_rcx_swleg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/shell-warn.sh' "$_RCX/home/.bashrc" || true)"
_rcx_dvfull="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh' "$_RCX/home/.bashrc" || true)"
_rcx_dvleg="$(grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' "$_RCX/home/.bashrc" || true)"
if [ "$_rcx_swfull" = 1 ] && [ "$_rcx_swleg" = 0 ] &&
    [ "$_rcx_dvfull" = 1 ] && [ "$_rcx_dvleg" = 0 ]; then
    pass "shell hooks: mixed hook lines heal fully, dedupe keeps the healed first line (#899 a C3)"
else
    fail "mixed hook lines must rewrite to fully current before the dedupe (sw=$_rcx_swfull/$_rcx_swleg ddev=$_rcx_dvfull/$_rcx_dvleg out=$_rcx_out) (#899 a C3)"
fi

# --- #899 a C4: a failed rewrite/dedupe sed is observed, not fatal ------------
# All four sed arms in the loop (rewrite + dedupe, both hooks) answer a
# failing edit with the house warn+log pair and the run CONTINUES — the
# pre-#899 bare statements died un-named under the caller's set -eu. The
# fixture forces the sed -i temp creation to fail (unwritable rc directory)
# and observes all four warn texts; both legacy lines survive untouched.
_RCF="$(work_new)"
mkdir -p "$_RCF/home"
printf '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # legacy\n' >"$_RCF/home/.bashrc"
printf '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # legacy ddev\n' >>"$_RCF/home/.bashrc"
chmod u-w "$_RCF/home"
_rcf_rc=0
_rcf_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCF/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCF/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
) || _rcf_rc=$?
chmod u+w "$_RCF/home"
_rcf_fails="$(printf '%s\n' "$_rcf_out" | grep -o 'could not \(rewrite\|dedupe\) the \(shell-warn\|ddev\)' | wc -l)"
_rcf_legacy="$(grep -cF '/usr/local/lib/opencode-permissions-kit/shell-warn.sh' "$_RCF/home/.bashrc" || true)"
_rcf_dvlegacy="$(grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' "$_RCF/home/.bashrc" || true)"
if [ "$_rcf_rc" -eq 0 ] && [ "$_rcf_fails" -ge 4 ] && [ "$_rcf_legacy" = 1 ] && [ "$_rcf_dvlegacy" = 1 ]; then
    pass "shell hooks: failed rewrite/dedupe edits warn and continue, file untouched (#899 a C4)"
else
    fail "failed sed arms must warn+continue, never die silent (rc=$_rcf_rc warns=$_rcf_fails legacy=$_rcf_legacy/$_rcf_dvlegacy out=$_rcf_out) (#899 a C4)"
fi

# --- #899 a C5: a dead gate probe routes to a named skip, not the append ------
# grep rc >= 2 (unreadable rc here) is distinct from rc 1 (no match): both
# hook probes answer the dead-probe shape with the warn+log pair and leave
# the hook untouched — the pre-#899 shape routed rc >= 2 into the append arm
# like a clean no-match.
_RCG="$(work_new)"
mkdir -p "$_RCG/home"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # current\n' >"$_RCG/home/.bashrc"
chmod 000 "$_RCG/home/.bashrc"
_rcg_rc=0
_rcg_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_RCG/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_RCG/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
) || _rcg_rc=$?
chmod 644 "$_RCG/home/.bashrc"
_rcg_skips="$(printf '%s\n' "$_rcg_out" | grep -o 'could not probe .* for the \(shell-warn\|ddev\) hook' | wc -l)"
_rcg_appends="$(printf '%s\n' "$_rcg_out" | grep -o 'hooked into\|installed into' | wc -l)"
_rcg_lines="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/' "$_RCG/home/.bashrc" || true)"
if [ "$_rcg_rc" -eq 0 ] && [ "$_rcg_skips" -ge 2 ] && [ "$_rcg_appends" = 0 ] && [ "$_rcg_lines" = 1 ]; then
    pass "shell hooks: dead probes skip named, no append fires on grep death (#899 a C5)"
else
    fail "dead probe must skip named, never append (rc=$_rcg_rc skips=$_rcg_skips appends=$_rcg_appends lines=$_rcg_lines out=$_rcg_out) (#899 a C5)"
fi

# --- #902 D4: a failing append tee is observed, no false success ---------------
# The append arms (both hooks) used to fire ui_success unconditionally — a
# failed tee printed "hooked into"/"installed into" over a hook that never
# landed (demonstrated live in the round-a C5 sabotage: "tee: Permission
# denied" followed by "success: wrapper-bypass warning hooked into"). The
# fixture: a readable rc file with NO kit hook and a sudo stub that fails
# ONLY the tee — both probes answer rc 1 (a genuine no-match), both append
# arms fire, both tees fail in the stub; the run warns and continues, the
# file stays hook-free. Stub injection (not file modes) keeps the leg
# root-safe (#902 a A7: root reads/writes through modes).
_D4="$(work_new)"
mkdir -p "$_D4/home"
printf '# developer rc\n' >"$_D4/home/.bashrc"
_d4_rc=0
_d4_out=$(
    DEFAULT_USER=rcdev DEFAULT_HOME="$_D4/home" OPENCODE_USER=opencode \
        UPD_BACKUP_ROOT="$_D4/backups" sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { [ "${1:-}" = tee ] && return 1; "$@"; }
        dev_home_sane() { return 0; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1
) || _d4_rc=$?
_d4_warns="$(printf '%s\n' "$_d4_out" | grep -o 'could not append the \(shell-warn\|ddev\) hook' | wc -l)"
_d4_success="$(printf '%s\n' "$_d4_out" | grep -o 'hooked into\|installed into' | wc -l)"
_d4_lines="$(grep -cF '[ -f /usr/local/lib/opencode-permissions-kit/' "$_D4/home/.bashrc" || true)"
if [ "$_d4_rc" -eq 0 ] && [ "$_d4_warns" -ge 2 ] && [ "$_d4_success" = 0 ] && [ "$_d4_lines" = 0 ]; then
    pass "shell hooks: a failed append tee warns and continues, no false success (#902 D4)"
else
    fail "failed append must warn, never claim success (rc=$_d4_rc warns=$_d4_warns success=$_d4_success lines=$_d4_lines out=$_d4_out) (#902 D4)"
fi

# --- #902 D5: the stamp gate answers a dead probe with a named skip ------------
# The gate grepped the conf UNSUDOED: a root-owned/mode-600 install.conf made
# it die rc 2, routed like a clean no-match, and the sudo'd tee -a appended a
# DUPLICATE OPENCODE_MAJOR line beside the existing stamp (sourcing readers
# take the last, grep readers see two). The rc is captured now: rc >= 2 skips
# named (stamp left unchanged), rc 1 appends, rc 0 rewrites. Driven through
# the real install_binary with copy/hardening/probe stubbed post-source (the
# lib defines its own) and sudo passed through.
_d5conf="$(work_new)"
_d5src="$_d5conf/candidate"
printf '#!/bin/sh\nexit 0\n' >"$_d5src"
chmod +x "$_d5src"
_d5_run() { # $1 = extra driver prelude (optional); sets _d5_out / _d5_rc
    _d5_rc=0
    _d5_script='
        CONFDIR="$2"
        SYSTEM_BIN="$2/candidate"
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        # channel open (#1178 T4): a silenced channel would hide a false stamp claim
        ui_success() { echo "success: $*"; }
        ui_detail() { :; }
        sudo() { [ "${1:-}" = pkill ] && return 0; "$@"; }
        '"$1"'
        . "$1"
        copy_binary_atomic() { return 0; }
        secure_binary() { return 0; }
        opencode_version_line() { echo "opencode v2.9.9"; }
        install_binary "$2/candidate"
    '
    _d5_out=$(OPENCODE_USER="$(id -un)" sh -c "$_d5_script" _ "$LIB" "$_d5conf" 2>&1) || _d5_rc=$?
}
# Leg 1 — dead probe: an EXISTING but unreadable conf (grep rc 2, `-f`
# still true — all three gate arms carry the -f guard, so a missing conf
# would skip SILENTLY, the preserved pre-wave semantics). Mode-based
# injection: root reads through modes, so the leg needs a non-root uid
# (the #860 F24 guard shape; #902 a A7).
rm -f "${_d5conf:?}/install.conf"
printf 'OPENCODE_MAJOR=1\nVERSION=9.9.9\n' >"$_d5conf/install.conf"
if [ "$(id -u)" = 0 ]; then
    echo "  pin skipped: the stamp dead-probe leg needs a non-root uid (root reads through 000) (#902 a A7)"
else
    chmod 000 "$_d5conf/install.conf"
    _d5_run ""
    chmod 644 "$_d5conf/install.conf"
    _d5_stamp="$(grep -cF 'OPENCODE_MAJOR=' "$_d5conf/install.conf" || true)"
    if [ "$_d5_rc" -eq 0 ] &&
        printf '%s\n' "$_d5_out" | grep -qF 'warn: OPENCODE_MAJOR stamp probe failed (grep rc=2)' &&
        [ "$_d5_stamp" = 1 ] &&
        ! printf '%s\n' "$_d5_out" | grep -qF 'stamp write failed'; then
        pass "binary stamp: a dead gate probe skips named, no duplicate stamp appended (#902 D5)"
    else
        fail "dead stamp probe must skip named (rc=$_d5_rc stamp=$_d5_stamp out=$_d5_out) (#902 D5)"
    fi
fi
# Leg 2 — append-fail: a readable conf without the stamp, sudo stub failing
# ONLY the tee (root-safe injection, #902 a A7). The append arm's contract
# is the pre-existing `|| { error; return 2 }` — the pin proves the guard
# still observes the failure (rc 2, named error, no stamp claim).
printf 'VERSION=9.9.9\n' >"$_d5conf/install.conf"
_d5_run 'sudo() { [ "${1:-}" = tee ] && return 1; [ "${1:-}" = pkill ] && return 0; "$@"; }'
_d5_stamp="$(grep -cF 'OPENCODE_MAJOR=' "$_d5conf/install.conf" || true)"
if [ "$_d5_rc" -eq 2 ] &&
    printf '%s\n' "$_d5_out" | grep -qF 'error: OPENCODE_MAJOR stamp write failed' &&
    [ "$_d5_stamp" = 0 ] &&
    ! printf '%s\n' "$_d5_out" | grep -qF 'install.conf stamped' &&
    ! printf '%s\n' "$_d5_out" | grep -qF 'success:'; then
    pass "binary stamp: a failing append returns 2 named, no false stamp claim (#902 D5, #1178 T4)"
else
    fail "stamp append failure must return 2 named (rc=$_d5_rc stamp=$_d5_stamp out=$_d5_out) (#902 D5)"
fi
# Leg 3 — the readable conf still re-stamps through the captured-rc gate
# (rc 0 arm).
printf 'OPENCODE_MAJOR=1\nVERSION=9.9.9\n' >"$_d5conf/install.conf"
_d5_run ""
_d5_major="$(grep -F 'OPENCODE_MAJOR=' "$_d5conf/install.conf")"
if [ "$_d5_rc" -eq 0 ] && [ "$_d5_major" = "OPENCODE_MAJOR=2" ]; then
    pass "binary stamp: the rc 0 arm still rewrites the major (#902 D5)"
else
    fail "stamp rewrite leg broken (rc=$_d5_rc got=[$_d5_major] out=$_d5_out) (#902 D5)"
fi

# The finalize stage chain (tee/chmod/mv, the C-group shape in update-core)
# aborts NAMED: a failing tee hits the die with the consequence named and the
# live conf untouched. Driven through the real update_finalize_install_conf
# with a sudo stub failing ONLY the tee (root-safe injection, #902 a A7).
# die() is entry-owned (update.sh), so the pre-source stub survives sourcing.
printf 'DEFAULT_USER=dev\nOPENCODE_MAJOR=2\nVERSION=0.0.1\nKIT_CHANNEL=stable\nOPENCODE_GROUP=oldgrp\nDDEV_VERSION=0.1.0\n' >"$WORK/conf/install.conf"
_d5f_rc=0
_d5f_out=$(CONFDIR="$WORK/conf" INSTALL_CONF="$WORK/conf/install.conf" sh -c '
    NEW_OPENCODE_GROUP=ocgrp KIT_BRANCH=stable VERSION=9.9.9 NEW_DDEV_VERSION=1.2.3
    export NEW_OPENCODE_GROUP KIT_BRANCH VERSION NEW_DDEV_VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() { [ "${1:-}" = tee ] && return 1; "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _d5f_rc=$?
if [ "$_d5f_rc" -ne 0 ] &&
    printf '%s\n' "$_d5f_out" | grep -qF 'die: cannot stage the install.conf rewrite' &&
    [ "$(grep -cx 'OPENCODE_MAJOR=2' "$WORK/conf/install.conf" || true)" = 1 ]; then
    pass "finalize stage chain: a failing tee dies named, the live conf untouched (#902 sweep)"
else
    fail "finalize stage chain failure must die named (rc=$_d5f_rc out=$_d5f_out) (#902 sweep)"
fi

# --- #932 round a W1+S2: the OPENCODE_GROUP re-stamp write arm is gated ---------
# update_finalize_install_conf interpolates NEW_OPENCODE_GROUP (the live
# id -gn probe result over a root-owned group database) into the
# root-sourced conf — a value with a newline injects conf lines the
# sourcing adopts. The gate refuses loud before any staging: garbage dies
# named with the sanitized form, the injected line never lands, the live
# conf keeps its bytes. The GREEN path through the gate is exercised by
# every existing drive above (the tee-fail drive reaches its die only
# after the gate passed). Driven through the real function, the #902 a A7
# injection shape.
cp "$WORK/conf/install.conf" "$WORK/conf/install.conf.w1-before"
_w1_rc=0
_w1_out=$(CONFDIR="$WORK/conf" INSTALL_CONF="$WORK/conf/install.conf" sh -c '
    NEW_OPENCODE_GROUP="devs shared" KIT_BRANCH=stable VERSION=9.9.9 NEW_DDEV_VERSION=1.2.3
    export NEW_OPENCODE_GROUP KIT_BRANCH VERSION NEW_DDEV_VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    ui_success() { :; }
    sudo() { "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _w1_rc=$?
if [ "$_w1_rc" -ne 0 ] &&
    printf '%s\n' "$_w1_out" | grep -qF "refusing to write install.conf — OPENCODE_GROUP has an invalid value ('devs?shared')" &&
    cmp -s "$WORK/conf/install.conf" "$WORK/conf/install.conf.w1-before"; then
    pass "group re-stamp: a garbage NEW_OPENCODE_GROUP dies named, the conf untouched (#932 W1+S2)"
else
    fail "group re-stamp garbage arm broken (rc=$_w1_rc out=$_w1_out) (#932 W1+S2)"
fi
_w1n_rc=0
_w1n_out=$(CONFDIR="$WORK/conf" INSTALL_CONF="$WORK/conf/install.conf" sh -c '
    NEW_OPENCODE_GROUP=$(printf "devs\nOPENCHAMBER_POLICY=no") KIT_BRANCH=stable VERSION=9.9.9 NEW_DDEV_VERSION=1.2.3
    export NEW_OPENCODE_GROUP KIT_BRANCH VERSION NEW_DDEV_VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    ui_success() { :; }
    sudo() { "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _w1n_rc=$?
if [ "$_w1n_rc" -ne 0 ] &&
    printf '%s\n' "$_w1n_out" | grep -qF 'refusing to write install.conf — OPENCODE_GROUP' &&
    cmp -s "$WORK/conf/install.conf" "$WORK/conf/install.conf.w1-before" &&
    ! grep -qF 'OPENCHAMBER_POLICY=no' "$WORK/conf/install.conf"; then
    pass "group re-stamp: a newline-bearing group value cannot inject conf lines (#932 W1+S2)"
else
    fail "group re-stamp newline arm broken (rc=$_w1n_rc out=$_w1n_out) (#932 W1+S2)"
fi
# --- #992 U5: the DDEV_VERSION re-stamp write arm is charset-gated too ------------
# update_finalize_install_conf interpolates NEW_DDEV_VERSION (the conf
# fallback that survives both probes is read quote-strip-only from the
# hand-editable conf, update_finalize_ddev_stamp) into the root-sourced
# conf — the #932 W1+S2 shape at the sibling key above. The gate refuses
# loud before any staging: garbage dies named with the sanitized form,
# the injected line never lands, the live conf keeps its bytes. The
# GREEN path through the gate is exercised by every existing drive
# above (NEW_DDEV_VERSION=1.2.3 — the write only happens after both
# gates passed). Driven through the real function, the #902 a A7
# injection shape.
cp "$WORK/conf/install.conf" "$WORK/conf/install.conf.ndv-before"
_ndv_rc=0
_ndv_out=$(CONFDIR="$WORK/conf" INSTALL_CONF="$WORK/conf/install.conf" sh -c '
    NEW_OPENCODE_GROUP=ocgrp NEW_DDEV_VERSION="1.2.3 beta" KIT_BRANCH=stable VERSION=9.9.9
    export NEW_OPENCODE_GROUP NEW_DDEV_VERSION KIT_BRANCH VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    ui_success() { :; }
    sudo() { "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _ndv_rc=$?
if [ "$_ndv_rc" -ne 0 ] &&
    printf '%s\n' "$_ndv_out" | grep -qF "refusing to write install.conf — DDEV_VERSION has an invalid value ('1.2.3?beta')" &&
    cmp -s "$WORK/conf/install.conf" "$WORK/conf/install.conf.ndv-before"; then
    pass "ddev re-stamp: a garbage NEW_DDEV_VERSION dies named, the conf untouched (#992 U5)"
else
    fail "ddev re-stamp garbage arm broken (rc=$_ndv_rc out=$_ndv_out) (#992 U5)"
fi
_ndvn_rc=0
_ndvn_out=$(CONFDIR="$WORK/conf" INSTALL_CONF="$WORK/conf/install.conf" sh -c '
    NEW_OPENCODE_GROUP=ocgrp NEW_DDEV_VERSION=$(printf "1.2.3\nOPENCHAMBER_POLICY=no") KIT_BRANCH=stable VERSION=9.9.9
    export NEW_OPENCODE_GROUP NEW_DDEV_VERSION KIT_BRANCH VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    ui_success() { :; }
    sudo() { "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _ndvn_rc=$?
if [ "$_ndvn_rc" -ne 0 ] &&
    printf '%s\n' "$_ndvn_out" | grep -qF 'refusing to write install.conf — DDEV_VERSION' &&
    cmp -s "$WORK/conf/install.conf" "$WORK/conf/install.conf.ndv-before" &&
    ! grep -qF 'OPENCHAMBER_POLICY=no' "$WORK/conf/install.conf"; then
    pass "ddev re-stamp: a newline-bearing version value cannot inject conf lines (#992 U5)"
else
    fail "ddev re-stamp newline arm broken (rc=$_ndvn_rc out=$_ndvn_out) (#992 U5)"
fi
# V3 (#1036 a V3): the finalize gate probes at the write's authority —
# see the test-install-core authority note (cross-authority property,
# source-form pin).
check_live "install.conf rewrite gate probes at the write's authority (#1036 a V3)" \
    "$LIB" -qF 'if sudo test -d "$CONFDIR/install.conf"; then'
check_live "deny-all heal backup gate probes at the write's authority (#1036 a V3, #1040 a R-a7)" \
    "$LIB" -qF 'if ! sudo test -d "${DEFAULT_OC_CONF}_BAK_$_da_stamp" &&'
check_live "deny-all heal restore gate probes at the write's authority (#1036 a V3, #1040 a R-a7)" \
    "$LIB" -qF 'elif ! sudo test -d "$DEFAULT_OC_CONF" &&'

# --- W2 (#1035): planted-directory gates on the root-owned conf flips -------
# A DIRECTORY swapped onto a flip destination makes GNU mv relocate the
# twin INSIDE it, rc 0 — the flip "succeeds" with no conf at the name
# and the failure arm never fires. Both gates refuse loud BEFORE
# staging (the gate->op window is the accepted house shape).
# Leg 1 — update_finalize_install_conf: the die fires on a planted dir
# at $CONFDIR/install.conf, the live dir stays, nothing staged. Own
# scratch conf (the later drives reuse $WORK/conf with a FILE there).
_w2dir="$WORK/conf-w2-dir"
mkdir -p "$_w2dir/install.conf"
_w2d_rc=0
_w2d_out=$(CONFDIR="$_w2dir" INSTALL_CONF="$_w2dir/install.conf" sh -c '
    NEW_OPENCODE_GROUP=ocgrp KIT_BRANCH=stable VERSION=9.9.9 NEW_DDEV_VERSION=1.2.3
    export NEW_OPENCODE_GROUP KIT_BRANCH VERSION NEW_DDEV_VERSION
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { echo "TRACK $1" >&2; }
    ui_success() { :; }
    sudo() { "$@"; }
    . "$1"
    update_finalize_install_conf
' _ "$LIB" 2>&1) || _w2d_rc=$?
if [ "$_w2d_rc" -ne 0 ] &&
    printf '%s\n' "$_w2d_out" | grep -qF "cannot rewrite $_w2dir/install.conf (it is a directory)" &&
    [ -d "$_w2dir/install.conf" ] &&
    [ -z "$(find "$_w2dir/install.conf" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    ! printf '%s' "$_w2d_out" | grep -qF 'TRACK'; then
    pass "install.conf rewrite: a directory at the conf name dies named before staging (#1035 W2)"
else
    fail "install.conf rewrite planted-directory arm (rc=$_w2d_rc out=$_w2d_out) (#1035 W2)"
fi
# Leg 2 — the openchamber re-apply twin, both directions through the
# real function (extract_func; sudo stubbed — the fixed /etc path is
# never touched, the stub's test IS the simulated filesystem).
_w2oc_fn="$(extract_func "$LIB" update_redeploy_openchamber)"
# Green leg: no directory planted (test answers 1) — the gate must NOT
# fire; the flow reaches the staging tee and the flip.
_w2ocg_out=$(OPENCHAMBER_POLICY=yes sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_info() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() {
        case "$1" in
            test) return 1 ;;
            stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                return 1 ;;
            mkdir | chown | chmod) return 0 ;;
            tee) shift; printf "TEE %s\n" "$1" >&2 ;;
            mv) shift; case "$1" in -*) shift ;; esac
                printf "MV %s -> %s\n" "$1" "$2" >&2 ;;
            *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
        esac
    }
    eval "$1"
    update_redeploy_openchamber
' sh "$_w2oc_fn" 2>&1) || true
if printf '%s' "$_w2ocg_out" | grep -q 'TEE /etc/openchamber/policy.json.opk-new\.' &&
    printf '%s' "$_w2ocg_out" | grep -q 'MV /etc/openchamber/policy.json.opk-new\.[0-9]* -> /etc/openchamber/policy.json' &&
    ! printf '%s' "$_w2ocg_out" | grep -qF 'is a directory'; then
    pass "openchamber re-apply: the planted-directory gate passes a clean destination (green flow)"
else
    fail "openchamber re-apply green leg broken (out=$_w2ocg_out) (#1035 W2)"
fi
# Planted leg: the stub's test answers 0 — the simulated directory at
# the policy.json name — and the gate refuses before any staging op
# (no TEE/MV row), loud, as a NOT re-applied pair.
_w2ocp_out=$(OPENCHAMBER_POLICY=yes sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_info() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() {
        case "$1" in
            test) return 0 ;;
            stat) shift; [ "$1" = -c ] && [ "$2" = '%u' ] && echo 0 && return 0
                [ "$1" = -c ] && [ "$2" = '%a' ] && echo 755 && return 0
                return 1 ;;
            cat) shift; [ "$1" = /etc/openchamber/policy.json ] &&
                printf "%s" "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }" ;;
            mkdir | chown | chmod) return 0 ;;
            tee) shift; printf "TEE %s\n" "$1" >&2 ;;
            mv) shift; case "$1" in -*) shift ;; esac
                printf "MV %s -> %s\n" "$1" "$2" >&2 ;;
            *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
        esac
    }
    eval "$1"
    update_redeploy_openchamber
' sh "$_w2oc_fn" 2>&1) || true
if printf '%s' "$_w2ocp_out" | grep -qF '/etc/openchamber/policy.json is a directory — left untouched' &&
    printf '%s' "$_w2ocp_out" | grep -qF 'log: openchamber policy pin NOT re-applied: policy.json is a directory' &&
    ! printf '%s' "$_w2ocp_out" | grep -qF 'TEE' &&
    ! printf '%s' "$_w2ocp_out" | grep -qF 'MV'; then
    pass "openchamber re-apply: a directory at the pin name skips loud before staging (#1035 W2)"
else
    fail "openchamber re-apply planted-directory arm (out=$_w2ocp_out) (#1035 W2)"
fi
# Foreign-owned staging dir (issue #933 S4): stat answers a non-root uid —
# the ownership gate refuses BEFORE any temp is opened (no TEE/MV), loud
# as a NOT re-applied pair.
_w2oco_out=$(OPENCHAMBER_POLICY=yes sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_info() { :; }
    ui_detail() { echo "detail: $*"; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() {
        case "$1" in
            test) return 1 ;;
            stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 33 && return 0
                [ "$1" = -c ] && [ "$2" = "%a" ] && echo 755 && return 0
                return 1 ;;
            mkdir | chown | chmod) return 0 ;;
            tee) shift; printf "TEE %s\n" "$1" >&2 ;;
            mv) shift; case "$1" in -*) shift ;; esac
                printf "MV %s -> %s\n" "$1" "$2" >&2 ;;
            *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
        esac
    }
    eval "$1"
    update_redeploy_openchamber
' sh "$_w2oc_fn" 2>&1) || true
if printf '%s' "$_w2oco_out" | grep -qF 'openchamber policy pin NOT re-applied: /etc/openchamber is not root-owned or allows non-root writes, or could not be probed — the kit does not stage there' &&
    printf '%s' "$_w2oco_out" | grep -qF 'detail: adopt it: sudo chown root:root /etc/openchamber && sudo chmod go-w /etc/openchamber, then re-run update' &&
    printf '%s' "$_w2oco_out" | grep -qF 'log: openchamber policy pin NOT re-applied: staging dir not root-secure or not assessable' &&
    ! printf '%s' "$_w2oco_out" | grep -qF 'TEE' &&
    ! printf '%s' "$_w2oco_out" | grep -qF 'MV'; then
    pass "openchamber re-apply: a non-root-owned staging dir refuses before staging (#933 S4)"
else
    fail "openchamber re-apply ownership arm (out=$_w2oco_out) (#933 S4)"
fi

# Mode-gap leg (pr-01110 a F1): a ROOT-owned but group/world-writable
# staging dir (mode 1777) refuses like the owner gap — the stub answers
# %u=0 / %a=1777, the ownership arm fires on the mode bits, no TEE/MV.
_w2ocm_out=$(OPENCHAMBER_POLICY=yes sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_info() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() {
        case "$1" in
            test) return 1 ;;
            stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 0 && return 0
                [ "$1" = -c ] && [ "$2" = "%a" ] && echo 1777 && return 0
                return 1 ;;
            mkdir | chown | chmod) return 0 ;;
            tee) shift; printf "TEE %s\n" "$1" >&2 ;;
            mv) shift; case "$1" in -*) shift ;; esac
                printf "MV %s -> %s\n" "$1" "$2" >&2 ;;
            *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
        esac
    }
    eval "$1"
    update_redeploy_openchamber
' sh "$_w2oc_fn" 2>&1) || true
if printf '%s' "$_w2ocm_out" | grep -qF 'openchamber policy pin NOT re-applied: /etc/openchamber is not root-owned or allows non-root writes, or could not be probed — the kit does not stage there' &&
    ! printf '%s' "$_w2ocm_out" | grep -qF 'TEE' &&
    ! printf '%s' "$_w2ocm_out" | grep -qF 'MV'; then
    pass "openchamber re-apply: a root-owned group/world-writable staging dir refuses too (pr-01110 a F1)"
else
    fail "openchamber re-apply mode-gap arm (out=$_w2ocm_out) (pr-01110 a F1)"
fi

# Pin-coherence leg (pr-01110 a F6): the wrapper claim was skipped —
# the pin arm skips loud instead of writing a pin that names the kit
# wrapper while pointing at the foreign binary (the function defaults
# _oc_wrapper_claimed to 1, so standalone drives stay on the write path).
_w2ocw_out=$(OPENCHAMBER_POLICY=yes _oc_wrapper_claimed=0 sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_info() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    log() { echo "log: $*"; }
    sudo() {
        case "$1" in
            test) return 1 ;;
            stat) shift; [ "$1" = -c ] && [ "$2" = "%u" ] && echo 0 && return 0
                [ "$1" = -c ] && [ "$2" = "%a" ] && echo 755 && return 0
                return 1 ;;
            mkdir | chown | chmod) return 0 ;;
            tee) shift; printf "TEE %s\n" "$1" >&2 ;;
            mv) shift; case "$1" in -*) shift ;; esac
                printf "MV %s -> %s\n" "$1" "$2" >&2 ;;
            *) echo "UNLISTED SUDO CALL: $1" >&2; return 99 ;;
        esac
    }
    eval "$1"
    update_redeploy_openchamber
' sh "$_w2oc_fn" 2>&1) || true
if printf '%s' "$_w2ocw_out" | grep -qF 'openchamber policy pin NOT re-applied: the wrapper claim above was skipped (foreign file at the name, or the ownership gate was unavailable)' &&
    ! printf '%s' "$_w2ocw_out" | grep -qF 'TEE' &&
    ! printf '%s' "$_w2ocw_out" | grep -qF 'MV'; then
    pass "openchamber re-apply: a skipped wrapper claim skips the pin loud (pr-01110 a F6)"
else
    fail "openchamber re-apply pin-coherence arm (out=$_w2ocw_out) (pr-01110 a F6)"
fi

# --- timeout two-class probe (#248) ----------------------------------------------
# `command -v timeout` proves findability, not function: a broken-but-
# findable timeout must degrade to the unguarded arm, not fail the
# probe. Controlled PATH: scratch bin with a broken timeout shadows the
# real one; the probe caches its verdict per process (fresh sh each).
_TO="$(work_new)"
mkdir -p "$_TO/bin"
printf '#!/bin/sh\nexit 1\n' >"$_TO/bin/timeout"
chmod +x "$_TO/bin/timeout"
printf '#!/bin/sh\necho "opencode v2.2.6"\n' >"$_TO/bin/fake-oc"
chmod +x "$_TO/bin/fake-oc"
if PATH="$_TO/bin:/usr/bin:/bin" sh -c '. "$1"
    if _opk_timeout_ok; then echo gate-ok; else echo gate-fallback; fi
    SYSTEM_BIN="$2"
    printf "version=%s\n" "$(opencode_version_line)"
' _ "$LIB" "$_TO/bin/fake-oc" >"$_TO/out" 2>&1; then
    :
fi
if grep -q '^gate-fallback$' "$_TO/out" && grep -q '^version=opencode v2.2.6$' "$_TO/out"; then
    pass "timeout probe: broken timeout degrades to fallback arm, probe still answers (#248)"
else
    fail "broken timeout must not fail the bounded probe (got: $(cat "$_TO/out")) (#248)"
fi
# Healthy timeout present: the gate takes the bounded arm (the probe
# runs in the suite's own PATH, which check-host verified).
if sh -c '. "$1" && _opk_timeout_ok' _ "$LIB"; then
    pass "timeout probe: healthy timeout passes the gate (#248)"
else
    fail "healthy timeout must pass the gate (#248)"
fi

# --- resolve_latest_opencode_version under hostile PYTHONHOME (#249) --------------
# The 2.x arm pipes the packument through `python3 -I`: a poisoned
# PYTHONHOME must not break the resolution. curl is faked on PATH
# (hermetic — no network); detect_target runs for real.
_RES="$(work_new)"
mkdir -p "$_RES/bin"
cat >"$_RES/bin/curl" <<'EOF'
#!/bin/sh
# fake registry packument for @opencode/cli-<any-target>
printf '{"dist-tags":{"latest":"2.9.9"}}\n'
EOF
chmod +x "$_RES/bin/curl"
_res_rc=0
_res_out=$(PATH="$_RES/bin:/usr/bin:/bin" PYTHONHOME="$_RES/nonexistent-py-home" \
    sh -c '. "$1"; resolve_latest_opencode_version 2' _ "$LIB" 2>"$_RES/err") || _res_rc=$?
if [ "$_res_out" = "2.9.9" ]; then
    pass "resolve: hostile PYTHONHOME cannot break the 2.x resolution (-I, #249)"
else
    fail "resolve must ignore PYTHONHOME under -I (rc=$_res_rc got [$_res_out] err $(head -2 "$_RES/err" 2>/dev/null)) (#249)"
fi
# Discriminator: the same hostile env DOES break a bare python3 -c (the
# control arm proves the env is genuinely hostile — without it the pin
# above would pass vacuously on a PYTHONHOME-ignoring build).
if PYTHONHOME="$_RES/nonexistent-py-home" python3 -c 'import json' 2>/dev/null; then
    fail "control arm: PYTHONHOME hostility is not effective on this python (vacuous #249 pin)"
else
    pass "control arm: bare python3 breaks under the hostile PYTHONHOME (#249)"
fi

# --- resolve under the hostile locale (#510 M4) ------------------------------------
# The packument decode pins to utf-8 buffer reads (#485 F22 shape): on
# strict-stdin 7-bit hosts an unread non-ASCII description anywhere in
# the document used to kill the whole-document decode (warn "cannot
# determine"). The printed dist-tag is a version string (ASCII by
# format). CANARY note (honesty): the resolver runs python3 -I (#249),
# whose -E strips PYTHONIOENCODING — under LC_ALL=C the stdin decode is
# surrogateescape, so the unpinned shape survives on C-locale hosts and
# the pin discriminates only where stdin is strict (exotic locales);
# the control arm proves the env's strict stdout. Control arm first
# (harness #510).
P510="$(hostile_stdio_python)"
if hostile_stdio_control "$P510"; then
    pass "control arm: strict 7-bit stdout kills the -I non-ASCII write (#510)"
else
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
fi
# wrapper python3 into the stub bin dir: the resolver's PATH finds it
# before the ambient interpreter (-X utf8=0, see harness #510)
cp "$P510/python3" "$_RES/bin/python3"
chmod 755 "$_RES/bin/python3"
cat >"$_RES/bin/curl" <<'EOF'
#!/bin/sh
# non-ASCII field NEXT to dist-tags: the whole-document decode class
printf '{"dist-tags":{"latest":"2.9.9"},"description":"Pr\303\274fung"}\n'
EOF
_res_lc_rc=0
_res_lc_out=$(PATH="$_RES/bin:/usr/bin:/bin" LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 \
    sh -c '. "$1"; resolve_latest_opencode_version 2' _ "$LIB" 2>/dev/null) || _res_lc_rc=$?
if [ "$_res_lc_out" = "2.9.9" ]; then
    pass "resolve: non-ASCII packument decodes under the 7-bit locale (#510 M4)"
else
    fail "resolve must survive a non-ASCII packument under LC_ALL=C (rc=$_res_lc_rc got [$_res_lc_out]) (#510 M4)"
fi
# Sweep floor: update-core's own site runs isolated (floor — the
# tree-wide absence pin below is the ceiling).
_pc=$(live_src "$LIB" | grep -c 'python3 -I' || true)
if [ "${_pc:-0}" -ge 1 ]; then
    pass "sweep floor: update-core.sh python3 call runs -I ($_pc site(s), #249)"
else
    fail "update-core.sh must invoke python3 -I at the resolve site (#249)"
fi

# --- #249 absence sweep (review a C5): NO bare python3 execution anywhere ----------
# The per-file count pins are floors — a NEW bare site would stay green.
# This is the ceiling: every python3 INVOCATION shape (a flag, "-",
# quoted variable, path) in every shipped file that mentions python3
# must carry -I. Message strings name python3 in prose (a word follows,
# not a flag/quote/dollar/slash) and match no arm of the regex.
# Dual mentions on one line occur only as guard+exec pairs or prose
# (the tui-plugin.sh:82 shape): the -I exclusion drops those lines when
# the exec is isolated — a BARE exec behind a guard keeps the line
# (no -I anywhere) and stays caught. Two known blind spots (review b
# D4, latent — zero hits today): a single line carrying BOTH a bare
# and an -I invocation vanishes under the line-level exclusion, and a
# backslash-continued `python3 \` opener matches no arm; the per-file
# floor pins bound the residual.
_bare_py=""
# (pr-0811 a A1) the old feed ran the lister as a pipeline tail (rc =
# sort's, always 0): a vanished/unreadable files/ tree yielded an empty
# list and the sweep-ceiling row greened over zero inspected bytes —
# the #805 class on a directory operand. The lister is rc-mapped first
# (rc 1 = no file mentions python3 at all — a legitimately clean tree
# the presence pins cover); the exclusion filter then runs on the
# captured bytes (stdin operands, no operand-error channel).
_py_list_rc=0
_py_raw="$(grep -rl 'python3' "$SCRIPT_DIR/../../files")" || _py_list_rc=$?
case "$_py_list_rc" in
    0 | 1) ;;
    *) fail "sweep ceiling lister: grep rc $_py_list_rc — files/ tree scan error, fails loud (pr-0811 a A1)" ;;
esac
_py_list="$(printf '%s' "$_py_raw" | grep -v '\.py$' | sort)"
while IFS= read -r _pyf; do
    _hits=$(live_src "$_pyf" |
        grep -nE 'python3 (-[A-Za-z]|-$|"|/|\$)' | grep -v 'python3 -I' || true)
    [ -z "$_hits" ] || _bare_py="$_bare_py
$_pyf: $_hits"
done <<EOF
$_py_list
EOF
if [ -z "$_bare_py" ]; then
    pass "sweep ceiling: no bare python3 execution site in files/ (#249, review a C5)"
else
    fail "bare python3 execution sites remain (review a C5):$_bare_py"
fi

# --- #257: the xdg shim section gates on the deployed version ---------------------
# Execution against the raw /usr/local/bin literals is not hermetic
# (sandbox policy) — the gate LOGIC is execution-pinned in
# test-deploy-lib.sh, the run ORDER in test-update-flags.sh, the deploy
# behavior in e2e. Here: the section consults the gate on BOTH sides
# (withhold/remove) and names the cause in each arm — and the #974
# chain legs below execute hermetically via the literal-rewrite drive
# (the OC_BLOCK technique).
if live_src "$LIB" | grep -qF 'if ! xdg_shim_needed_for "${_xds_maj:-}" "$_xds_trip"; then' &&
    live_src "$LIB" | grep -qF 'needs no fallback' &&
    live_src "$LIB" | grep -qF 'withheld: opencode ${_xds_trip:-<unparsed>} opens without one (>= $XDG_SHIM_FIX_VERSION)'; then
    pass "xdg shim section: version gate + named causes wired (#257)"
else
    fail "the shim section must gate on xdg_shim_needed_for and name its causes (#257)"
fi
# The probe basis is the post-swap binary: the section reads
# opencode_version_line (SYSTEM_BIN), never a stale install.conf stamp.
if live_src "$LIB" | grep -qF '_xds_ver=$(opencode_version_line)'; then
    pass "xdg shim section probes the deployed binary for its version basis (#257)"
else
    fail "the shim gate must probe the deployed binary, not a stamp (#257)"
fi

# --- #974 sibling: the xdg legs recognize a chained kit shim ----------------------
# Both removal legs compare the EXACT shim target on the RESOLVED chain
# (readlink -f, the un_link_owned idiom): a chained kit shim is removed
# on either leg (the pre-#974 code never saw it — re-linking could not
# fix it and the heal legs never matched: the maintenance dead-end), a
# foreign chain never is, and the one-level deployed shape keeps both
# verdicts. The whole function runs under the literal-rewrite drive
# (OC_BLOCK technique): extract_func, the /usr/local/bin/xdg-open
# literal rewritten to a scratch link, LIBDIR pointed at a scratch kit
# tree, hermetic PATH for the block's externals, stubs for the probes
# and the privileged verbs.
_xsc_w="$WORK/xsc"
_xsc_link="$_xsc_w/xdg-open"
_xsc_tgt="$_xsc_w/kit/bin/xdg-open"
_xsc_src="$(extract_func "$LIB" update_redeploy_xdg_shim)"
[ -n "$_xsc_src" ] || fail "update_redeploy_xdg_shim extractable (#974 sibling span)"
_xsc_rw="$(printf '%s\n' "$_xsc_src" | sed "s|/usr/local/bin/xdg-open|$_xsc_link|g")"
_xsc_lit="$(printf '%s\n' "$_xsc_rw" | grep -F '/usr/local/bin/xdg-open' | head -n 1)"
if [ -n "$_xsc_rw" ] && [ -z "$_xsc_lit" ]; then
    : # rewrite hermetic
else
    fail "xdg shim rewrite sandbox (surviving literal:$_xsc_lit)"
fi
mkdir -p "$_xsc_w/kit/bin" "$_xsc_w/mid" "$_xsc_w/foreign" "$_xsc_w/bin"
_xsc_missing=""
for _xsc_t in tr sed grep head readlink; do
    if _xsc_tp="$(command -v "$_xsc_t" 2>/dev/null)" && [ -n "$_xsc_tp" ]; then
        ln -s "$_xsc_tp" "$_xsc_w/bin/$_xsc_t"
    else
        _xsc_missing="$_xsc_missing $_xsc_t"
    fi
done
[ -z "$_xsc_missing" ] || fail "xdg shim drive hermetic bin incomplete:$_xsc_missing"
: >"$_xsc_tgt"
chmod 755 "$_xsc_tgt"
: >"$_xsc_w/foreign/xdg-open"
chmod 755 "$_xsc_w/foreign/xdg-open"
_xsc_log="$_xsc_w/log"
_xsc_run() { # $1 = shim needed (1|0), $2 = xdg_open_real_exists rc
    (
        PATH="$_xsc_w/bin"
        export PATH
        LIBDIR="$_xsc_w/kit"
        XDG_SHIM_FIX_VERSION="2.0.32"
        _upd_bb_sourced=1
        _xsc_real="$2"
        sudo() { printf 'sudo %s\n' "$*" >>"$_xsc_log"; }
        ui_detail() { printf 'detail %s\n' "$*"; }
        ui_success() { printf 'success %s\n' "$*"; }
        log() { printf 'log %s\n' "$*" >>"$_xsc_log"; }
        opencode_version_line() { printf 'opencode v1.19.6\n'; }
        if [ "$1" = 1 ]; then
            xdg_shim_needed_for() { return 0; }
        else
            xdg_shim_needed_for() { return 1; }
        fi
        xdg_open_real_exists() { return "$_xsc_real"; }
        eval "$_xsc_rw"
        update_redeploy_xdg_shim
    ) 2>&1
}
_xsc_chain() { # <target> — plant link -> mid/shim -> <target>
    rm -f "${_xsc_link:?}"
    ln -sf "$1" "$_xsc_w/mid/shim"
    ln -sf "$_xsc_w/mid/shim" "$_xsc_link"
}
# leg 2 (shim still needed, confirmed real xdg-open): chained kit shim removed
_xsc_chain "$_xsc_tgt"
: >"$_xsc_log"
_xsc_out="$(_xsc_run 1 0)" || true
if printf '%s' "$_xsc_out" | grep -q 'a real xdg-open on PATH took over' &&
    grep -qF "rm -f $_xsc_link" "$_xsc_log"; then
    pass "xdg shim: leg 2 removes a chained kit shim when a real xdg-open took over (#974)"
else
    fail "xdg shim leg 2 must remove the chained kit shim (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
# leg 1 (binary opens without one): chained kit shim removed
: >"$_xsc_log"
_xsc_out="$(_xsc_run 0 0)" || true
if printf '%s' "$_xsc_out" | grep -q 'opens without one' &&
    grep -qF "rm -f $_xsc_link" "$_xsc_log"; then
    pass "xdg shim: leg 1 removes a chained kit shim when the binary opens without one (#974)"
else
    fail "xdg shim leg 1 must remove the chained kit shim (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
# the shim-stays arm: needed + no confirmed real -> active row, no rm
: >"$_xsc_log"
_xsc_out="$(_xsc_run 1 1)" || true
if printf '%s' "$_xsc_out" | grep -q 'fallback active' &&
    ! grep -qF 'rm -f' "$_xsc_log"; then
    pass "xdg shim: the shim-stays arm is untouched by the chain resolution (#974)"
else
    fail "xdg shim shim-stays arm regressed (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
# a foreign chain is never removed (not over-recognized); the positive
# withheld row keeps this arm non-vacuous on drive drift (#1117 a B2)
_xsc_chain "$_xsc_w/foreign/xdg-open"
: >"$_xsc_log"
_xsc_out="$(_xsc_run 0 0)" || true
if ! grep -qF 'rm -f' "$_xsc_log" && ! printf '%s' "$_xsc_out" | grep -q '^success ' &&
    grep -q 'withheld' "$_xsc_log"; then
    pass "xdg shim: a foreign chain is never removed or re-linked (#974)"
else
    fail "xdg shim must not touch a foreign chain (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
# the one-level deployed shape keeps its verdict (pre-#974 arm)
rm -f "${_xsc_link:?}"
ln -s "$_xsc_tgt" "$_xsc_link"
: >"$_xsc_log"
_xsc_out="$(_xsc_run 0 0)" || true
if grep -qF "rm -f $_xsc_link" "$_xsc_log" &&
    printf '%s' "$_xsc_out" | grep -q 'opens without one'; then
    pass "xdg shim: the one-level deployed shape still removes (pre-#974 arm)"
else
    fail "xdg shim one-level arm regressed (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
# wiped library (readlink -f FAILURE leg, #1117 a B1): the link is the
# deployed ONE-LEVEL shape surviving the wipe — the bytes arm fires on
# BOTH legs. Destroys the kit fixture: LAST arms of this drive.
rm -f "${_xsc_link:?}"
ln -s "$_xsc_tgt" "$_xsc_link"
rm -rf "${_xsc_w:?}/kit"
: >"$_xsc_log"
_xsc_out="$(_xsc_run 0 0)" || true
if grep -qF "rm -f $_xsc_link" "$_xsc_log" &&
    printf '%s' "$_xsc_out" | grep -q 'opens without one'; then
    pass "xdg shim: leg 1 wiped-base still removes via the bytes arm (#1117 a B1)"
else
    fail "xdg shim leg 1 wiped-base arm broken (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi
: >"$_xsc_log"
_xsc_out="$(_xsc_run 1 0)" || true
if grep -qF "rm -f $_xsc_link" "$_xsc_log" &&
    printf '%s' "$_xsc_out" | grep -q 'took over'; then
    pass "xdg shim: leg 2 wiped-base still removes via the bytes arm (#1117 a B1)"
else
    fail "xdg shim leg 2 wiped-base arm broken (out=$_xsc_out log=$(cat "$_xsc_log"))"
fi

# --- update_git_protection_consent (#704): the one-time question + the pass --------
# Behavioral arms over the phase's documented states, with the REAL
# git-protection-core (GIT_PROTECTION_CORE) driven on a scratch
# projects.conf/install.conf and stubbed chattr/lsattr (the
# test-git-protection-core idiom). The two INTERACTIVE legs run under
# a pty (script -qec) with ui_confirm stubbed in the driver — the
# phase's own /dev/tty probe decides interactivity, so a plain
# non-tty run would take the hint leg instead.
GPCORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-protection-core.sh"
mkdir -p "$WORK/ucbin" "$WORK/ucroots/r1" "$WORK/ucstorage"
cat >"$WORK/ucbin/chattr" <<'EOF'
#!/bin/sh
case "$1" in
    +i) touch "$2.nailed" ;;
    -i) rm -f "$2.nailed" ;;
esac
exit 0
EOF
cat >"$WORK/ucbin/lsattr" <<'EOF'
#!/bin/sh
if [ -e "$1.nailed" ]; then
    printf '%s\n' "-----i---------e------- $1"
else
    printf '%s\n' "--------------e------- $1"
fi
EOF
chmod 755 "$WORK/ucbin/chattr" "$WORK/ucbin/lsattr"
UC_CONF="$WORK/ucprojects.conf"
UC_IC="$WORK/ucinstall.conf"
printf '%s\n' "$WORK/ucroots/r1" >"$UC_CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"

_uc_driver() { # <answer:y|n> — writes the pty driver script
    cat >"$WORK/ucdriver.sh" <<EOF
PATH="$WORK/ucbin:/usr/bin:/bin"
export PATH
ui_info() { echo "info: \$*"; }
ui_success() { echo "success: \$*"; }
ui_detail() { echo "detail: \$*"; }
ui_warn() { echo "warn: \$*"; }
ui_error() { echo "error: \$*" >&2; }
ui_section() { echo "section: \$*"; }
ui_kv() { echo "kv: \$1 \$2"; }
EOF
    case $1 in
        y) printf 'ui_confirm() { echo "confirm: $*"; return 0; }\n' >>"$WORK/ucdriver.sh" ;;
        n) printf 'ui_confirm() { echo "confirm: $*"; return 1; }\n' >>"$WORK/ucdriver.sh" ;;
    esac
    cat >>"$WORK/ucdriver.sh" <<EOF
. "$LIB"
. "$GPCORE"
GIT_PROTECTION_CORE="$GPCORE"
INSTALL_CONF="$UC_IC"
GP_CONF="$UC_CONF"
GP_INSTALL_CONF="$UC_IC"
GP_STORAGE="$WORK/ucstorage"
GP_ALLOW_NONROOT=1
GP_CONF_RELAX=1
export GP_CONF GP_INSTALL_CONF GP_STORAGE GP_ALLOW_NONROOT GP_CONF_RELAX
YES=false
update_git_protection_consent
EOF
}

_uc_mkrepo() {
    mkdir -p "$1"
    git -C "$1" init -q
    printf 'x\n' >"$1/f.txt"
    git -C "$1" add f.txt
    git -C "$1" -c user.email=t@e.st -c user.name=t commit -qm c1
}

# state 1: KIT_GITDIR_STORAGE=none skips silently — no marker, no pass.
_uc_mkrepo "$WORK/ucroots/r1/proj"
_uc_out=$(
    KIT_GITDIR_STORAGE=none GIT_PROTECTION_CORE="$GPCORE" INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_STORAGE="$WORK/ucstorage" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if ! grep -q '^GITDIR_STORAGE=' "$UC_IC" && [ ! -e "$WORK/ucroots/r1/proj/.git.nailed" ]; then
    pass "consent: KIT_GITDIR_STORAGE=none skips without marker or pass (#704)"
else
    fail "consent: env-none arm (out=$_uc_out ic=$(grep GITDIR "$UC_IC" || true))"
fi

# state 2: the conf's declined marker skips silently — same proof.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
_uc_out=$(
    GIT_PROTECTION_CORE="$GPCORE" INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_STORAGE="$WORK/ucstorage" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$UC_IC")" = none ] &&
    [ ! -e "$WORK/ucroots/r1/proj/.git.nailed" ]; then
    pass "consent: GITDIR_STORAGE=none (conf) skips silently (#704)"
else
    fail "consent: conf-none arm (out=$_uc_out)"
fi

# state 2b (#786 c A1): a HAND-QUOTED decline marker honors the decline
# the same way — unstripped, the quoted "none" read as a configured
# storage and every update re-ran the enable pass (recorded consent
# silently flipped to enabled; the inner _gp_storage read has been
# stripped since #785 wave b, so the two readers disagreed about the
# same conf line). The decline arm prints nothing, so the
# discriminating observable is the missing "enabled" line plus the
# untouched marker.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE="none"\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
_uc_out=$(
    GIT_PROTECTION_CORE="$GPCORE" INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_STORAGE="$WORK/ucstorage" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if ! printf '%s' "$_uc_out" | grep -q 'git-protection: enabled' &&
    [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$UC_IC")" = '"none"' ] &&
    [ ! -e "$WORK/ucroots/r1/proj/.git.nailed" ]; then
    pass "consent: a quoted decline marker is honored (#786 c A1)"
else
    fail "consent: quoted-none arm ran the enable pass (out=$_uc_out)"
fi

# state 3: --yes (non-interactive) leaves a hint, never a marker.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
_uc_out=$(
    GIT_PROTECTION_CORE="$GPCORE" INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_STORAGE="$WORK/ucstorage" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        YES=true
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if printf '%s' "$_uc_out" | grep -qF 'enable with: sudo opk git-protection on' &&
    ! grep -q '^GITDIR_STORAGE=' "$UC_IC" &&
    [ ! -e "$WORK/ucroots/r1/proj/.git.nailed" ]; then
    pass "consent: non-interactive (--yes) hints, persists nothing (#704)"
else
    fail "consent: --yes arm (out=$_uc_out)"
fi

# state 4: interactive decline persists the marker (pty + stubbed no).
_uc_driver n
_uc_out=$(script -qec "sh '$WORK/ucdriver.sh'" /dev/null 2>/dev/null || true)
if [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$UC_IC")" = none ] &&
    printf '%s' "$_uc_out" | grep -qF 'declined — enable later with: sudo opk git-protection on'; then
    pass "consent: interactive decline persists the none marker + the one-command enable hint (#704, #764)"
else
    fail "consent: decline arm (out=$_uc_out ic=$(cat "$UC_IC"))"
fi

# state 5: interactive accept configures + migrates (pty + stubbed yes).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
_uc_driver y
_uc_out=$(script -qec "sh '$WORK/ucdriver.sh'" /dev/null 2>/dev/null || true)
if [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$UC_IC")" = "$WORK/ucstorage" ] &&
    [ -f "$WORK/ucroots/r1/proj/.git" ] &&
    [ -d "$WORK/ucstorage/proj.git" ] &&
    [ -e "$WORK/ucroots/r1/proj/.git.nailed" ]; then
    pass "consent: interactive accept persists storage + migrates + nails (#704)"
else
    fail "consent: accept arm (out=$_uc_out ic=$(cat "$UC_IC"))"
fi

# state 6: already enabled (conf path) — the recurring pass, no
# question. The pre-existing storage entry arrives DRIFTED (#779:
# adoption-era bits — group-writable config, sticky bit gone): the
# pass must walk it back through the current heal contract while it
# adopts the new classic project.
_uc_mkrepo "$WORK/ucroots/r1/proj2"
chmod 666 "$WORK/ucstorage/proj.git/config"
chmod -t "$WORK/ucstorage/proj.git"
_uc_out=$(
    GIT_PROTECTION_CORE="$GPCORE" INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_STORAGE="$WORK/ucstorage" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*" >&2; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if [ -f "$WORK/ucroots/r1/proj2/.git" ] &&
    [ -d "$WORK/ucstorage/proj2.git" ] &&
    [ "$(stat -c %a "$WORK/ucstorage/proj.git/config")" = 644 ] &&
    [ -k "$WORK/ucstorage/proj.git" ] &&
    printf '%s' "$_uc_out" | grep -qF 'storage reheal' &&
    printf '%s' "$_uc_out" | grep -qF 'running the reheal + adopt + nail pass' &&
    ! printf '%s' "$_uc_out" | grep -qF 'confirm:'; then
    pass "consent: enabled conf runs the reheal + adopt pass without asking (#704, #779)"
else
    fail "consent: enabled arm (out=$_uc_out)"
fi

# state 7: KIT_GITDIR_STORAGE=<path> configures non-interactively.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
_uc_mkrepo "$WORK/ucroots/r1/proj3"
_uc_out=$(
    KIT_GITDIR_STORAGE="$WORK/ucstorage" GIT_PROTECTION_CORE="$GPCORE" \
        INSTALL_CONF="$UC_IC" \
        GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" GP_ALLOW_NONROOT=1 \
        GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*" >&2; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$UC_IC")" = "$WORK/ucstorage" ] &&
    [ -d "$WORK/ucstorage/proj3.git" ]; then
    pass "consent: KIT_GITDIR_STORAGE=<path> configures without asking (#704)"
else
    fail "consent: env-path arm (out=$_uc_out ic=$(cat "$UC_IC"))"
fi

# state 8 (pr-01066 a A5, issue #1067): an ESC-bearing absolute
# KIT_GITDIR_STORAGE renders the info row STRIPPED — the env value
# passed only the absolute-form gate, and the old row printed the raw
# argv bytes the downstream _gpon_stor_show pass strips. The fixture
# core stubs the pass's three functions (the used-set guard needs them
# defined); _git_protection_on's stub records GP_STORAGE verbatim so
# the arm proves BOTH sides: the row sanitized AND the raw value still
# reaching the pass operand.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$UC_IC"
cat >"$WORK/uc1067core" <<EOF
_git_protection_on() { printf '%s' "\${GP_STORAGE:-}" >"$WORK/uc1067operand"; }
_gp_storage() { return 2; }
_gp_persist_storage() { :; }
EOF
_uc1067_env="$WORK/ucstorage/x$(printf '\033')y"
_uc1067_show="$(printf '%s' "$_uc1067_env" | tr -d '\000-\037\177')"
_uc1067_out=$(
    KIT_GITDIR_STORAGE="$_uc1067_env" GIT_PROTECTION_CORE="$WORK/uc1067core" \
        INSTALL_CONF="$UC_IC" GP_CONF="$UC_CONF" GP_INSTALL_CONF="$UC_IC" \
        GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_info() { echo "info: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*" >&2; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1 || true
)
if [ -f "$WORK/uc1067operand" ] &&
    [ "$(cat "$WORK/uc1067operand")" = "$_uc1067_env" ] &&
    printf '%s' "$_uc1067_out" | grep -qF "configuring storage at $_uc1067_show (KIT_GITDIR_STORAGE)" &&
    ! printf '%s' "$_uc1067_out" | grep -qF "$(printf '\033')"; then
    pass "consent: ESC env renders the stripped copy, the raw value stays the operand (pr-01066 a A5)"
else
    # Diagnostic embeds a STRIPPED copy (#1069 a T1) — the family strip
    # on BOTH embeddings (the operand leg's tr -d '\033' normalized).
    fail "consent: ESC env arm broken (out=$(printf '%s' "$_uc1067_out" | tr -d '\000-\037\177') operand=$(cat "$WORK/uc1067operand" 2>/dev/null | tr -d '\000-\037\177'))"
fi

# wiring: the phase is sequenced AFTER the library redeploy (the core
# it sources is deployed by update_redeploy_library) and named in the
# entry's pairing guard.
if live_src "$UPDATE" |
    grep -qF 'update_redeploy_wsl_mntc
    update_git_protection_consent'; then
    pass "consent: sequenced after the redeploy phases in the entry (#704)"
else
    fail "consent: the entry must run the phase after the library redeploy"
fi
if live_src "$UPDATE" | grep -qF 'update_redeploy_wsl_mntc update_git_protection_consent'; then
    pass "consent: named in update_pairing_guard (#704)"
else
    fail "consent: the pairing guard must name update_git_protection_consent"
fi

# present-but-skewed core: the phase's used-set guard refuses loud
# (rc 1) BEFORE anything runs — a mid-update rc-127 abort is the
# alternative (the cross-lib pairing rule).
printf '#!/bin/sh\n# skewed: defines nothing\n' >"$WORK/skewed-core.sh"
_rc=0
_out=$(
    GIT_PROTECTION_CORE="$WORK/skewed-core.sh" INSTALL_CONF="$UC_IC" sh -c '
        . "$1"
        ui_error() { echo "error: $*" >&2; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1
) || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'missing from the core lib'; then
    pass "consent: a present-but-skewed core aborts loud (#704)"
else
    fail "consent: skewed-core arm (rc=$_rc out=$_out)"
fi

# absent core: a visible skip row, never a silent phase drop.
_rc=0
_out=$(
    INSTALL_CONF="$UC_IC" sh -c '
        . "$1"
        ui_detail() { echo "detail: $*"; }
        update_git_protection_consent
    ' _ "$LIB" 2>&1
) || _rc=$?
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'core lib absent'; then
    pass "consent: an absent core skips with a visible row (#704)"
else
    fail "consent: absent-core arm (rc=$_rc out=$_out)"
fi

# --- #822 U10: deny-all heal — backup and staged_write are a pair ------------------
# After a successful backup mv the user's config exists only as
# _BAK_<stamp>: the old BARE staged_write aborted the update under
# set -e with the config ABSENT and unnamed (the missing-config arm
# re-deploys on the NEXT update — one update of unprotected window).
# The fix mirrors the backup-failure arm's own contract: a failed
# staged_write restores the original; a failed RESTORE names the
# recovery material (the lib_deploy failed-restore shape). Driven
# through the REAL function: extraction + the stale-hash list
# substituted with the scratch file's digest, real staged_write
# (SW_SUDO="", SW_STAGE_DIR points the staging root into scratch),
# chown PATH-stubbed (non-root cannot chown). Fixture exceeds the
# LOW-severity pin-cost budget on purpose — the issue prescribes the
# restore arm and every arm of the pair is executed here; the breach
# is disclosed in the wave's records (#822).
_da_fn="$(extract_func "$LIB" update_finalize_default_config)"
if [ -n "$_da_fn" ] && printf '%s\n' "$_da_fn" | sh -n; then
    pass "deny-all heal function extractable (sh -n clean)"
else
    fail "deny-all heal function extractable (sh -n clean)"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
mkdir -p "$WORK/da/froot/opencode-permissions-kit-lib/templates" \
    "$WORK/da/swstage" "$WORK/da/bin"
printf 'template deny-all current shape\n' \
    >"$WORK/da/froot/opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc"
printf '#!/bin/sh\nexit 0\n' >"$WORK/da/bin/chown"
chmod +x "$WORK/da/bin/chown"
printf '%s\n' "$_da_fn" >"$WORK/da/da-fn.sh"
_da_reset() { # fresh home with the stale-shaped config
    rm -rf "${WORK:?}/da/home"
    mkdir -p "$WORK/da/home/.config/opencode"
    printf 'stale deny-all template shape\n' \
        >"$WORK/da/home/.config/opencode/opencode.jsonc"
}
_da_reset
_da_hash="$(sha256sum "$WORK/da/home/.config/opencode/opencode.jsonc" | cut -d" " -f1)"
# the list lines sit INDENTED inside the function — keep the prefix
sed -i "s/^\([[:space:]]*\)_da_stale=.*$/\1_da_stale=\"$_da_hash\"/" "$WORK/da/da-fn.sh"
_da_run() { # <stage-dir> <sudo-mode: ok|failbackup|plantbackup|plantrestore|failrestore> -> output
    (
        PATH="$WORK/da/bin:$PATH"
        export PATH
        DEFAULT_USER="dev"
        DEFAULT_HOME="$WORK/da/home"
        NEW_OPENCODE_GROUP="devgrp"
        FILES_ROOT="$WORK/da/froot"
        SW_SUDO=""
        SW_STAGE_DIR="$1"
        export SW_SUDO SW_STAGE_DIR
        _tmp_track() { :; }
        log() { echo "log: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        case "$2" in
            ok) sudo() { "$@"; } ;;
            failbackup) sudo() { return 1; } ;;
            plantbackup)
                # issue #1038 A5: a date stub pins the stamp, the plant
                # pre-creates a DIRECTORY at the exact generated name
                date() { echo "20260101000000"; }
                sudo() { "$@"; }
                mkdir "$DEFAULT_HOME/.config/opencode/opencode.jsonc_BAK_20260101000000"
                ;;
            plantrestore)
                # issue #1038 A6: the backup leg's real mv is followed by
                # a plant at the now-absent live name (the gate->mv
                # window shape); the restore leg runs the real mv
                sudo() {
                    case "$1:$2" in
                        mv:*_BAK_*) "$@" ;;
                        mv:*) "$@" && mkdir "$2" ;;
                        *) "$@" ;;
                    esac
                }
                ;;
            failrestore)
                sudo() {
                    case "$2" in
                        *_BAK_*)
                            # record the ATTEMPT (#838 a B1): a deleted
                            # elif arm never logs, so the pin below can
                            # tell "attempted and failed" from "never
                            # attempted"
                            printf 'restore-attempted\n' >>"${WORK:?}/da/restore-attempts.log"
                            return 1
                            ;;
                        *) "$@" ;;
                    esac
                }
                ;;
        esac
        . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh"
        . "$WORK/da/da-fn.sh"
        update_finalize_default_config
    ) 2>&1
}
# A1 restore arm: staged_write fails after the backup — the original is
# back at the config path, no _BAK_ left, and the warn names the cause.
_da_reset
_da_out=$(_da_run "$WORK/da/nostage" ok) || true
if printf '%s' "$_da_out" | grep -qF 'staged_write) — the original' &&
    printf '%s' "$_da_out" | grep -qF 'config is restored, left untouched' &&
    printf '%s' "$_da_out" | grep -qF 'log: deny-all heal aborted: staged_write failed' &&
    [ "$(cat "$WORK/da/home/.config/opencode/opencode.jsonc")" = 'stale deny-all template shape' ] &&
    [ -z "$(find "$WORK/da/home/.config/opencode" -name '*_BAK_*' 2>/dev/null)" ]; then
    pass "deny-all heal: failed staged_write restores the original (#822 U10)"
else
    fail "deny-all heal: failed staged_write must restore the original (out=$_da_out)"
fi
# A2 happy arm: unchanged contract — heal lands, backup kept.
_da_reset
_da_out=$(_da_run "$WORK/da/swstage" ok) || true
if printf '%s' "$_da_out" | grep -qF 'stale kit deny-all healed for default user' &&
    [ "$(cat "$WORK/da/home/.config/opencode/opencode.jsonc")" = 'template deny-all current shape' ] &&
    [ -n "$(find "$WORK/da/home/.config/opencode" -name '*_BAK_*' 2>/dev/null)" ]; then
    pass "deny-all heal: the success arm still heals and keeps the backup (#822 U10)"
else
    fail "deny-all heal: success arm broken (out=$_da_out)"
fi
# A3 backup-failure arm: the pre-existing contract stays — warn, untouched.
_da_reset
_da_out=$(_da_run "$WORK/da/swstage" failbackup) || true
if printf '%s' "$_da_out" | grep -qF 'cannot back up the stale deny-all config — left untouched' &&
    [ "$(cat "$WORK/da/home/.config/opencode/opencode.jsonc")" = 'stale deny-all template shape' ] &&
    [ -z "$(find "$WORK/da/home/.config/opencode" -name '*_BAK_*' 2>/dev/null)" ]; then
    pass "deny-all heal: backup failure still refuses without losing the file (#822 U10)"
else
    fail "deny-all heal: backup-failure arm broken (out=$_da_out)"
fi
# A4 restore-failure arm: the manual-material disclosure names the backup,
# and the ATTEMPT is pinned (#838 a B1) — a deleted elif arm never logs a
# restore attempt, so this leg tells "attempted and failed" from "never
# attempted" instead of matching both.
_da_reset
_da_out=$(_da_run "$WORK/da/nostage" failrestore) || true
if printf '%s' "$_da_out" | grep -qF 'AUTOMATIC RESTORE INCOMPLETE' &&
    printf '%s' "$_da_out" | grep -qF 'restore manually' &&
    grep -qF 'restore-attempted' "${WORK:?}/da/restore-attempts.log" &&
    [ ! -f "$WORK/da/home/.config/opencode/opencode.jsonc" ] &&
    [ -n "$(find "$WORK/da/home/.config/opencode" -name '*_BAK_*' 2>/dev/null)" ]; then
    pass "deny-all heal: failed restore attempted + names the recovery material (#822 U10, #838 a B1)"
else
    fail "deny-all heal: restore-failure arm must attempt the restore and name the backup (out=$_da_out)"
fi

# A5 backup-name plant (issue #1038): a directory planted at the
# generated _BAK_ name absorbs the backup mv — the live config nests
# INSIDE it, rc 0, "backed up" claimed while the file is gone from its
# name. The [ -d ] pre-gate must refuse; a date stub pins the stamp so
# the fixture can plant at the exact generated name.
_da_reset
_da_out=$(_da_run "$WORK/da/swstage" plantbackup) || true
if printf '%s' "$_da_out" | grep -qF 'cannot back up the stale deny-all config — left untouched' &&
    [ "$(cat "$WORK/da/home/.config/opencode/opencode.jsonc")" = 'stale deny-all template shape' ] &&
    [ -d "$WORK/da/home/.config/opencode/opencode.jsonc_BAK_20260101000000" ] &&
    [ -z "$(ls -A "$WORK/da/home/.config/opencode/opencode.jsonc_BAK_20260101000000")" ]; then
    pass "deny-all heal: planted _BAK_ directory refuses the backup mv, config stays at its path (issue #1038)"
else
    fail "deny-all heal: planted _BAK_ dir must refuse the backup (out=$_da_out) (issue #1038)"
fi
# A6 restore-name plant (issue #1038): a directory planted at the LIVE
# conf name between the backup mv and the restore absorbs the restore
# mv — the _BAK_ file nests INSIDE it, rc 0, "restored" claimed with the
# config absent from its path. The backup leg's sudo stub plants the
# dir at the now-absent live name after the real mv (the gate->mv
# window shape); the [ -d ] pre-gate on the restore leg must refuse and
# land in the manual-material arm with the _BAK_ file still intact.
_da_reset
_da_out=$(_da_run "$WORK/da/nostage" plantrestore) || true
if printf '%s' "$_da_out" | grep -qF 'AUTOMATIC RESTORE INCOMPLETE' &&
    printf '%s' "$_da_out" | grep -qF 'restore manually' &&
    [ -d "$WORK/da/home/.config/opencode/opencode.jsonc" ] &&
    [ -z "$(ls -A "$WORK/da/home/.config/opencode/opencode.jsonc")" ] &&
    [ -n "$(find "$WORK/da/home/.config/opencode" -name '*_BAK_*' -type f 2>/dev/null)" ]; then
    pass "deny-all heal: planted live-name directory refuses the restore mv, backup intact (issue #1038)"
else
    fail "deny-all heal: planted live-name dir must refuse the restore (out=$_da_out) (issue #1038)"
fi

# --- #893 WO-B: every sed -i edit arm carries --follow-symlinks --------------
# Class pin over update-core (rc heal arms + conf stamp); continuation join
# first (house dq-splice), occurrence counting (L4) — same shape as the
# install-core twin pin.
_wob_join() { sed -e ':j' -e '/\\$/N' -e 's/\\\n//' -e 'tj'; }
_wob_all="$(live_src "$LIB" | _wob_join | grep -o 'sed -i' | wc -l)"
_wob_fl="$(live_src "$LIB" | _wob_join | grep -o 'sed -i --follow-symlinks' | wc -l)"
if [ "${_wob_all:-0}" -gt 0 ] && [ "${_wob_all:-0}" = "${_wob_fl:-0}" ]; then
    pass "update: every sed -i arm carries --follow-symlinks ($_wob_fl/$_wob_all) (#893 WO-B)"
else
    fail "update has sed -i arms without --follow-symlinks ($_wob_fl of $_wob_all flagged) (#893 WO-B)"
fi
# --- #986: the rc-loop link gate is wired --------------------------------------
# Presence pins hold the wiring itself (each literal unique in the lib);
# the leaf/chain ORDER and the loud rows' behavior are proven by the
# behavioral fixtures above (_RCS leaf leg, _RCQ chain leg) — a presence
# pin cannot see position (the label says "wired", not "precedes").
check_live "#986: rc loop leaf gate row wired (update)" "$LIB" \
    -qF 'rc hook writes skipped: $cf is a symlink (user-managed)'
check_live "#986: rc loop chain gate through the dev-home walker (update)" "$LIB" \
    -qF 'dev_home_sane "$DEFAULT_HOME" "$cf"'

# --- #1264: the safe.directory ensure refuses a standing non-regular
# carrier before the get/add legs (the install twin's gate; an ungated
# global-scope read hung the root run over a planted FIFO in the agent
# home). Presence pins hold the wiring (each literal unique in the lib);
# the install twin's behavioral posture is the shared shape.
check_live "#1264: safe.directory ensure carries the both-regular refusal gate (update)" "$LIB" \
    -qF '{ [ -e "$_oc_sd_home/.gitconfig" ] && [ ! -f "$_oc_sd_home/.gitconfig" ]; } ||'
check_live "#1264: the non-regular warn names the home (update)" "$LIB" \
    -qF 'an agent gitconfig location is not a regular file ($_oc_sd_home_disp)'
check_live "#1264: the skip log names the cause (update)" "$LIB" \
    -qF 'git safe.directory NOT ensured for $OPENCODE_USER (non-regular global-scope file)'

# --- pr-00900 a X1/X2: the designed empty arms for the conf-emptied
# DEFAULT_USER. The sourced-pipeline gate in update.sh empties a
# shape-invalid name; the downstream consumers must skip WITH a row
# (the announced-never-silent doctrine). Pre-fix the theme/tui blocks
# created root-owned kit files under /home/.config and the
# shell-startup section skipped without a word.

# a) update_finalize_tui_files: an emptied DEFAULT_USER skips loud and
# creates nothing (pre-fix it sudo-created /home/.config/opencode/{themes,...}
# with a group-only chown leaving the owner root). The stubs keep the
# drive hermetic (the narrowed guard runs the AGENT block regardless —
# b B1 — so nothing real may execute).
_tui966_rc=0
_tui966_out="$(DEFAULT_USER="" DEFAULT_HOME="$WORK/nohome966" OPENCODE_USER="agentfix966" \
    NEW_OPENCODE_GROUP="agentfix966" LIBDIR="$WORK/lib966" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { :; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 1; }
        dev_home_sane() { return 1; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui966_rc=$?
if [ "$_tui966_rc" -eq 0 ] &&
    printf '%s' "$_tui966_out" | grep -qF 'tui theme files skipped' &&
    [ ! -e "$WORK/nohome966/.config" ]; then
    pass "tui theme block: an emptied DEFAULT_USER skips loud, creates nothing (pr-00900 a X1)"
else
    fail "tui theme block empty arm (rc=$_tui966_rc out=$_tui966_out) (pr-00900 a X1)"
fi

# a2) pr-00900 b B4 positive control: a VALID developer with an existing
# home passes the narrowed guard — no skip row, the danger theme block
# RUNS (its row fires; sudo/staged_write stubbed, nothing real written).
# Without this drive an inverted or over-broad guard ships green (the
# faithful invalid-state fixture cannot see it — the round-b probe).
mkdir -p "$WORK/realhome966"
_a2966_rc=0
_a2966_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/realhome966" \
OPENCODE_USER="agentfix966" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib966" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { :; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 0; }
        dev_home_sane() { return 0; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _a2966_rc=$?
if [ "$_a2966_rc" -eq 0 ] &&
    printf '%s' "$_a2966_out" | grep -qF 'tui danger theme refreshed' &&
    ! printf '%s' "$_a2966_out" | grep -qF 'tui theme files skipped'; then
    pass "tui theme block: a valid developer passes the guard, the theme block runs (pr-00900 b B4)"
else
    fail "tui theme block valid-state control (rc=$_a2966_rc out=$_a2966_out) (pr-00900 b B4)"
fi

# a3) pr-00900 b B1 regression: a valid developer whose HOME is missing
# skips the DEV theme work (the missing-home row) while the AGENT
# work still runs (the helper stub fires for the agent entry; the dev
# registration entry skips via its home leg). The function-top guard
# this wave narrowed would skip BOTH — this pin reds on that shape.
_a3966_rc=0
_a3966_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/missinghome966" \
OPENCODE_USER="agentfix966" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib966" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { :; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 0; }
        dev_home_sane() { return 0; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { printf "HELPER:%s\n" "$2"; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _a3966_rc=$?
if [ "$_a3966_rc" -eq 0 ] &&
    printf '%s' "$_a3966_out" | grep -qF "home '$WORK/missinghome966' of '$(id -un)' does not exist" &&
    printf '%s' "$_a3966_out" | grep -qF 'HELPER:/home/agentfix966/.config/opencode' &&
    ! printf '%s' "$_a3966_out" | grep -qF 'tui danger theme refreshed'; then
    pass "tui theme block: missing dev home skips the dev work, the agent work still runs (pr-00900 b B1)"
else
    fail "tui theme block missing-home split (rc=$_a3966_rc out=$_a3966_out) (pr-00900 b B1)"
fi

# --- issue #960: the dev-side belt on the theme block -----------------------------
# Source pins for the wiring, then three drives: the chain-gate trip
# (stubbed walker — the walker's own behavior is pinned in
# test-staged-write.sh 6b), and the two destination-leaf trips through
# REAL [ -L ] fixtures. The a2 valid-state drive above doubles as the
# belt's pass-through control (its dev_home_sane stub passes).
check_live "#960: update dev TUI block carries the dev-side chain gate" "$LIB" \
    -qF 'dev_home_sane "$DEFAULT_HOME" "$DEFAULT_THEME_DIR"'
check_live "#960: leaf skip — symlinked dev tui.json (update)" "$LIB" \
    -qF 'elif [ -L "$DEFAULT_TUI_CONF" ]; then'
check_live "#960: leaf skip — symlinked danger theme file (update)" "$LIB" \
    -qF 'elif [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then'
check_live "#960: sync_tui_registration passes the dev home to the plugin sync" "$LIB" \
    -qF '"$NEW_OPENCODE_GROUP" "$LIBDIR" "$OPENCODE_USER" "$DEFAULT_HOME"; then'

# a4) the chain gate trips: the whole dev theme work skips loud (the
# agent block above precedes the dev arms unconditionally and stays
# unaffected).
mkdir -p "$WORK/dev960"
_tui960a_rc=0
_tui960a_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/dev960" \
OPENCODE_USER="agentfix960" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib960" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 0; }
        dev_home_sane() { return 1; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui960a_rc=$?
if [ "$_tui960a_rc" -eq 0 ] &&
    printf '%s' "$_tui960a_out" | grep -qF 'DETAIL: the chain to' &&
    printf '%s' "$_tui960a_out" | grep -qF 'LOG: tui danger theme skipped: symlink in the chain' &&
    ! printf '%s' "$_tui960a_out" | grep -qF 'tui danger theme refreshed'; then
    pass "tui theme block: a planted dev-home chain skips the refresh loud (#960)"
else
    fail "tui theme block chain-gate arm (rc=$_tui960a_rc out=$_tui960a_out) (#960)"
fi

# a5) leaf trip through a REAL fixture: tui.json planted as a symlink —
# the marker grep would follow the link, the [ -L ] leg must fire first.
mkdir -p "$WORK/dev960b/.config/opencode"
printf 'target\n' >"$WORK/target960b"
ln -s "$WORK/target960b" "$WORK/dev960b/.config/opencode/tui.json"
_tui960b_rc=0
_tui960b_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/dev960b" \
OPENCODE_USER="agentfix960" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib960" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 0; }
        dev_home_sane() { return 0; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui960b_rc=$?
if [ "$_tui960b_rc" -eq 0 ] &&
    printf '%s' "$_tui960b_out" | grep -qF '.config/opencode/tui.json is a symlink (user-managed)' &&
    ! printf '%s' "$_tui960b_out" | grep -qF 'tui danger theme refreshed' &&
    ! printf '%s' "$_tui960b_out" | grep -qF 'symlink in the chain'; then
    pass "tui theme block: a symlinked dev tui.json skips the refresh loud (#960)"
else
    fail "tui theme block tui.json leaf arm (rc=$_tui960b_rc out=$_tui960b_out) (#960)"
fi

# a6) leaf trip through a REAL fixture: the danger theme FILE planted as
# a symlink inside a real themes dir (the root-cp clobber leg of #960).
mkdir -p "$WORK/dev960c/.config/opencode/themes"
printf 'target\n' >"$WORK/target960c"
ln -s "$WORK/target960c" "$WORK/dev960c/.config/opencode/themes/opencode-danger.json"
_tui960c_rc=0
_tui960c_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/dev960c" \
OPENCODE_USER="agentfix960" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib960" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        agent_home_sane() { return 0; }
        dev_home_sane() { return 0; }
        sudo() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui960c_rc=$?
if [ "$_tui960c_rc" -eq 0 ] &&
    printf '%s' "$_tui960c_out" | grep -qF 'themes/opencode-danger.json is a symlink (user-managed)' &&
    ! printf '%s' "$_tui960c_out" | grep -qF 'tui danger theme refreshed' &&
    ! printf '%s' "$_tui960c_out" | grep -qF 'opencode/tui.json is a symlink'; then
    pass "tui theme block: a symlinked danger theme file skips the refresh loud (#960)"
else
    fail "tui theme block theme-file leaf arm (rc=$_tui960c_rc out=$_tui960c_out) (#960)"
fi

# --- issue #1018: exec-time re-walk between the copies and the
# ownership acts (the update twin of the install theme block, the L5
# pairing). The walker passes the ENTRY gate (call 1) and trips the
# re-walk (call 2): the staged writes ran, the chowns/chmod did not, the
# trip rows fired. Issue #1026 S1: the destination writes route through
# staged_write — the stub is a LOGGING no-op, so the arm asserts the two
# staged_write calls carried 664 + the owner + both destinations, and
# that NO raw sudo cp remains (a re-added cp leg would dereference its
# destination operand — the exact gap this closes). The control drive
# below captures the sudo argv — both chowns must carry -h AND -- (the
# A6 class: a swapped link is relabeled ITSELF, never the dereferenced
# target).
_tui1018a_rc=0
_tui1018a_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/dev960" \
OPENCODE_USER="agentfix1018" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib1018" \
    sh -c '
        _dhs_calls=0
        dev_home_sane() {
            _dhs_calls=$((_dhs_calls + 1))
            [ "$_dhs_calls" -ge 2 ] && return 1
            return 0
        }
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        staged_write() { echo "STAGED: $*"; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui1018a_rc=$?
if [ "$_tui1018a_rc" -eq 0 ] &&
    printf '%s' "$_tui1018a_out" | grep -qF 'SUDO: mkdir -p' &&
    printf '%s' "$_tui1018a_out" | grep -qF 'STAGED: 664 '"$(id -un):$(id -gn) $WORK/lib1018/tui/opencode-danger.theme.json $WORK/dev960/.config/opencode/themes/opencode-danger.json" &&
    printf '%s' "$_tui1018a_out" | grep -qF 'STAGED: 664 '"$(id -un):$(id -gn) $WORK/lib1018/tui/tui-danger.json $WORK/dev960/.config/opencode/tui.json" &&
    ! printf '%s' "$_tui1018a_out" | grep -q 'SUDO: cp' &&
    ! printf '%s' "$_tui1018a_out" | grep -q 'SUDO: chown' &&
    ! printf '%s' "$_tui1018a_out" | grep -q 'SUDO: chmod' &&
    printf '%s' "$_tui1018a_out" | grep -qF 'DETAIL: a chain component or destination leaf turned into a symlink mid-step' &&
    printf '%s' "$_tui1018a_out" | grep -qF 'themes dir ownership was NOT applied' &&
    printf '%s' "$_tui1018a_out" | grep -qF 'LOG: tui danger theme: exec-time re-walk tripped after the staged writes' &&
    ! printf '%s' "$_tui1018a_out" | grep -qF 'tui danger theme refreshed'; then
    pass "tui theme block: the re-walk trips after the staged writes — no chown/chmod, no raw cp, loud skip (#1018, #1026 S1)"
else
    fail "tui theme block re-walk trip arm (rc=$_tui1018a_rc out=$_tui1018a_out) (#1018, #1026 S1)"
fi

_tui1018b_rc=0
_tui1018b_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$WORK/dev960" \
OPENCODE_USER="agentfix1018" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib1018" \
    sh -c '
        dev_home_sane() { return 0; }
        agent_home_sane() { return 0; }
        sudo() { echo "SUDO: $*"; }
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui1018b_rc=$?
if [ "$_tui1018b_rc" -eq 0 ] &&
    ! printf '%s' "$_tui1018b_out" | grep -qF 'chown -h -R' &&
    printf '%s' "$_tui1018b_out" | grep -qF "SUDO: chown -h $(id -un):$(id -gn) -- $WORK/dev960/.config/opencode/themes" &&
    printf '%s' "$_tui1018b_out" | grep -qF "SUDO: chown -h $(id -un):$(id -gn) -- $WORK/dev960/.config/opencode/tui.json" &&
    printf '%s' "$_tui1018b_out" | grep -qF 'SUDO: chmod 664' &&
    printf '%s' "$_tui1018b_out" | grep -qF 'LOG: tui danger theme refreshed' &&
    ! printf '%s' "$_tui1018b_out" | grep -qF 'exec-time re-walk tripped'; then
    pass "tui theme block control: targeted chown -h -- legs (no -R recursion, #995 W9) + chmod fire, refreshed row (control, #1018)"
else
    fail "tui theme block control arm (rc=$_tui1018b_rc out=$_tui1018b_out) (#1018)"
fi
_t1018_chown_n=$(printf '%s\n' "$_tui1018b_out" | grep -c '^SUDO: chown ' || true)
_t1018_chown_hn=$(printf '%s\n' "$_tui1018b_out" | grep -cE '^SUDO: chown -h .+ -- ' || true)
if [ "${_t1018_chown_n:-0}" -ge 2 ] && [ "${_t1018_chown_n:-0}" = "${_t1018_chown_hn:-0}" ]; then
    pass "tui theme block: every chown the block issues carries -h and -- (A6 class, #1018)"
else
    fail "tui theme chowns must all carry -h -- (${_t1018_chown_hn:-0} guarded of ${_t1018_chown_n:-0}) (#1018)"
fi

# The trip row's display twin (issue #1295, the #1165 S4 rider): the row
# renders the sanitized DEFAULT_THEME_DIR over a control-byte developer
# home. The ESC byte sits in a REAL scratch home (the #1068 a A1
# doctrine — the row exercises real path handling; the home must exist
# for the [ -d ] gate), the trip arm fires via the two-call walker stub,
# and the assert demands the '?'-mapped fragment + the raw byte's
# absence from the ui capture. log() and staged_write() stay silent:
# the log row renders the raw path by design (the log() channel scrub
# guards it, #1076 pr 1), and a sibling-shape STAGED stub echo (echo
# "STAGED: $*", the #1018a drive's shape) would carry the raw
# destination in its args — the helper's own rows render only the
# _sw_*_show twins (staged-write.sh:95/109/125/139), so an echoing stub
# is the poisoning channel the silencing closes (#1298 a R2). Arm +
# row pins follow the drive (a whole-hunk revert reds them; the #1066
# a A11 shape).
_t1295_home="$WORK/devhome1295$(printf '\033')x"
mkdir -p "$_t1295_home"
_t1295_scrub="$WORK/devhome1295?x/.config/opencode/themes"
_tui1295_rc=0
_tui1295_out="$(DEFAULT_USER="$(id -un)" DEFAULT_HOME="$_t1295_home" \
OPENCODE_USER="agentfix1295" NEW_OPENCODE_GROUP="$(id -gn)" LIBDIR="$WORK/lib1018" \
    sh -c '
        _dhs_calls=0
        dev_home_sane() {
            _dhs_calls=$((_dhs_calls + 1))
            [ "$_dhs_calls" -ge 2 ] && return 1
            return 0
        }
        agent_home_sane() { return 0; }
        sudo() { :; }
        ui_warn() { echo "WARN: $*" >&2; }
        ui_detail() { echo "DETAIL: $*" >&2; }
        log() { :; }
        staged_write() { :; }
        tui_plugin_sync_user() { :; }
        . "$1"
        update_finalize_tui_files
    ' _ "$LIB" 2>&1)" || _tui1295_rc=$?
if [ "$_tui1295_rc" -eq 0 ] &&
    printf '%s' "$_tui1295_out" | grep -qF 'DETAIL: a chain component' &&
    printf '%s' "$_tui1295_out" | grep -qF "normalize $_t1295_scrub" &&
    ! printf '%s' "$_tui1295_out" | grep -q "$(printf '\033')"; then
    pass "tui theme block: control-byte developer home renders the trip row's display copy (issue #1295)"
else
    fail "tui theme block re-walk trip scrub arm (rc=$_tui1295_rc out=$_tui1295_out) (issue #1295)"
fi
check_live "update arms the theme re-walk trip row with a display twin (issue #1295)" \
    "$LIB" -qF '_theme_dir_disp="$(printf'
check_live "update theme re-walk trip row renders the theme-dir twin (issue #1295)" \
    "$LIB" -qF 're-run the update to normalize $_theme_dir_disp (the symlink must go first)'

# b) sync_tui_registration: the empty-owner developer entry skips with
# a row; the agent entry still drives the helper (stubbed — exactly one
# call, the agent dir). Pre-fix entry two created a root-owned plugins
# tree under /home/.config on the 2.x arm.
_sync966_rc=0
_sync966_out="$(OPENCODE_USER="agentfix966" DEFAULT_USER="" \
    DEFAULT_HOME="$WORK/devhome966" NEW_OPENCODE_GROUP="agentfix966" \
    LIBDIR="$WORK/lib966" \
    sh -c '
        log() { echo "LOG: $*" >&2; }
        die() { echo "DIE: $*" >&2; exit 1; }
        tui_plugin_sync_user() { printf "HELPER:%s\n" "$2"; }
        . "$1"
        sync_tui_registration 2
    ' _ "$LIB" 2>&1)" || _sync966_rc=$?
if [ "$_sync966_rc" -eq 0 ] &&
    [ "$(printf '%s' "$_sync966_out" | grep -c '^HELPER:')" = 1 ] &&
    printf '%s' "$_sync966_out" | grep -qF 'HELPER:/home/agentfix966/.config/opencode' &&
    printf '%s' "$_sync966_out" | grep -qF 'tui mode registration skipped for' &&
    printf '%s' "$_sync966_out" | grep -qF 'no valid DEFAULT_USER'; then
    pass "tui registration: the empty-owner entry skips loud, the agent entry still runs (pr-00900 a X1)"
else
    fail "tui registration empty arm (rc=$_sync966_rc out=$_sync966_out) (pr-00900 a X1)"
fi

# b2) pr-00900 b B1: the loop's home leg — a VALID developer whose home
# is missing skips the developer entry too (the helper fires for the
# agent entry only); pre-leg it would have created the plugins tree
# under the nonexistent home chain.
_syncb966_rc=0
_syncb966_out="$(OPENCODE_USER="agentfix966" DEFAULT_USER="$(id -un)" \
DEFAULT_HOME="$WORK/missinghome966b" NEW_OPENCODE_GROUP="$(id -gn)" \
LIBDIR="$WORK/lib966" \
    sh -c '
        log() { echo "LOG: $*" >&2; }
        die() { echo "DIE: $*" >&2; exit 1; }
        tui_plugin_sync_user() { printf "HELPER:%s\n" "$2"; }
        . "$1"
        sync_tui_registration 2
    ' _ "$LIB" 2>&1)" || _syncb966_rc=$?
if [ "$_syncb966_rc" -eq 0 ] &&
    [ "$(printf '%s' "$_syncb966_out" | grep -c '^HELPER:')" = 1 ] &&
    printf '%s' "$_syncb966_out" | grep -qF 'tui mode registration skipped for' &&
    printf '%s' "$_syncb966_out" | grep -qF 'no valid DEFAULT_USER/DEFAULT_HOME'; then
    pass "tui registration: the missing-home developer entry skips, the agent entry still runs (pr-00900 b B1)"
else
    fail "tui registration home leg (rc=$_syncb966_rc out=$_syncb966_out) (pr-00900 b B1)"
fi

# c) update_redeploy_shell_hooks: the emptied DEFAULT_USER takes the
# new else row (pre-fix the whole section skipped silently; the
# update.sh gate comment claimed a loud missing-home arm that cannot
# fire for the empty value).
_sh966_rc=0
_sh966_out="$(DEFAULT_USER="" DEFAULT_HOME="$WORK/nohome966" \
    sh -c '
        ui_warn() { echo "WARN: $*" >&2; }
        log() { echo "LOG: $*" >&2; }
        . "$1"
        update_redeploy_shell_hooks
    ' _ "$LIB" 2>&1)" || _sh966_rc=$?
if [ "$_sh966_rc" -eq 0 ] &&
    printf '%s' "$_sh966_out" | grep -qF 'shell-startup hooks skipped: install.conf has no valid DEFAULT_USER'; then
    pass "shell-startup: an emptied DEFAULT_USER skips with a loud row (pr-00900 a X2)"
else
    fail "shell-startup empty arm (rc=$_sh966_rc out=$_sh966_out) (pr-00900 a X2)"
fi

# pr-00900 a Q4, rebuilt per pr-00900 b B3: the original fixture's
# downstream arms no-op'd silently, so the pin stayed green under
# DELETION of the very arm it pins (the round-b mutation probe). The
# rebuilt fixture reaches the handback WORK: config.yaml names a type
# whose settings dir exists and is NOT group-writable (non-conforming →
# the recursive pair runs), so
#   - drive 1 (dev="") exercises the empty-dev arm: QUIET rc 0, empty
#     output — the pinned contract; and
#   - drive 2 (dev = the real user) proves the fixture is LIVE: the
#     handback row appears (a no-op fixture would make drive 1 vacuous).
# Sabotage (arm deleted): drive 1's loop now runs with the empty dev —
# the handback row appears — and the pin reds.
mkdir -p "$WORK/proj966/.ddev" "$WORK/proj966/config/system"
printf 'type: typo3\n' >"$WORK/proj966/.ddev/config.yaml"
chmod g-w "$WORK/proj966/config/system"
_DHB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ddev-handover.sh"
_dhb966_out="$(sh -c '
    . "$1"
    ddev_handover_project_back "$2" "$(id -un)" "$(id -gn)" "" scan
' _ "$_DHB" "$WORK/proj966" 2>&1)"
_dhb966_rc=$?
_dhb966_live="$(sh -c '
    . "$1"
    ddev_handover_project_back "$2" "$(id -un)" "$(id -gn)" "$(id -un)" scan
' _ "$_DHB" "$WORK/proj966" 2>&1)"
if [ "$_dhb966_rc" -eq 0 ] && [ -z "$_dhb966_out" ] &&
    printf '%s' "$_dhb966_live" | grep -qF 'dev-owned handback'; then
    pass "ddev-handover: the empty-dev arm is a quiet rc 0 on a LIVE fixture (pr-00900 a Q4, b B3)"
else
    fail "ddev-handover empty-dev arm (rc=$_dhb966_rc out=[$_dhb966_out] live=[$_dhb966_live]) (pr-00900 a Q4, b B3)"
fi

# --- update_binary_source_sane (#1007 a A1) ---------------------------------------
# The --binary-path source gate, driven REAL (the file-level function is
# defined by sourcing update-core.sh; the driver sources staged-write.sh
# for dev_home_sane the way update.sh does, sets DEFAULT_HOME/DEFAULT_USER
# and stubs the report rows). Same arms as the install twin's drive: clean
# dev-owned source passes, leaf/parent links refuse loud, unresolvable/
# foreign ownership refuses, out-of-base passes unwalked, missing gate
# refuses fail-closed.
_ubs_lib="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh"
_ubs_sw="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/staged-write.sh"
_ubs_w="$WORK/ubs1007"
mkdir -p "$_ubs_w/home/.opencode/bin" "$_ubs_w/home/real" "$_ubs_w/outside"
# #1166: the content arm reads MODE BITS, so the fixtures pin them
# explicitly — a umask-002 runner would create 775 files and g+w dirs
# and flip every clean-pass pin below into a content-arm refusal (cp
# applies the umask to new-file destinations and can only REMOVE
# bits — a cp'd 755 source never GAINS group write, but a 775 source
# LOSES it under umask 022, round a D1; the redirect
# creation below and every mkdir do not).
chmod 755 "$_ubs_w" "$_ubs_w/home" "$_ubs_w/home/.opencode" "$_ubs_w/home/.opencode/bin" \
    "$_ubs_w/home/real" "$_ubs_w/outside"
: >"$_ubs_w/home/real/opencode"
chmod 755 "$_ubs_w/home/real/opencode"
_ubs_run() { # <default-home> <default-user> <loc> [staged-write-lib]
    timeout 10 sh -c '
        [ -z "$4" ] || . "$4"
        . "$5"
        ui_warn() { printf "ui_warn: %s\n" "$*" >&2; }
        log() { printf "log: %s\n" "$*" >&2; }
        DEFAULT_HOME="$1"
        DEFAULT_USER="$2"
        if update_binary_source_sane "$3"; then echo GATE-ALLOW; else echo "GATE-REFUSE rc=$?"; fi
    ' _ "$1" "$2" "$3" "${4:-}" "$_ubs_lib" 2>&1
}
cp "$_ubs_w/home/real/opencode" "$_ubs_w/home/.opencode/bin/opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-ALLOW$'; then
    pass "update binary gate: clean dev-owned source passes (#1007 a A1)"
else
    fail "update binary gate must allow the clean dev-owned source (out=$_ubs_out) (#1007 a A1)"
fi
# #1180: a standing mode-700 FIFO at the candidate path passes [ -x ]
# (the caller's gate) and every stat arm below — the regularity leg
# refuses it in the same breath as the walk's verdict. The fixture's
# FIFO is runner-owned and this gate's ownership arm accepts dev OR
# root, so ownership would pass under any leg placement: the pin
# discriminates leg DELETION, not leg order (the honest attribution,
# #1259 a F6's install twin corrected here from the start). The gate
# drive never opens the path (stat family and [ ! -f ] only — nothing
# here can block); the hang point is the downstream privileged cp
# (secure-binary.sh) — the copy path is e2e-covered, the FIFO hang
# itself has no e2e arm.
rm -f "${_ubs_w:?}/home/.opencode/bin/opencode"
mkfifo "${_ubs_w:?}/home/.opencode/bin/opencode"
chmod 700 "${_ubs_w:?}/home/.opencode/bin/opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF 'not a regular file'; then
    pass "update binary gate: a standing mode-700 FIFO refuses loud (#1180, #1259 a F2)"
else
    fail "update binary gate must refuse a non-regular (FIFO) leaf (out=$_ubs_out) (#1180, #1259 a F2)"
fi
# suid/sgid refusal (the probe-principal claim enforced, #1184 aA3):
# a 4755 own-file source passes the ownership arm (dev allowed) and
# the write-bits walk (no g/w bits) — the bits arm refuses it before
# the probe exists to run (sudo -u execve survives the bits; the
# probe would execute euid 0). The ln -sf leg below replaces this
# fixture, so the later legs start from their known state.
rm -f "${_ubs_w:?}/home/.opencode/bin/opencode"
cp "$_ubs_w/home/real/opencode" "$_ubs_w/home/.opencode/bin/opencode"
chmod 4755 "$_ubs_w/home/.opencode/bin/opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF 'setuid or setgid bit'; then
    pass "update binary gate: a suid/sgid source refuses before the probe (#1184 aA3)"
else
    fail "update binary gate must refuse suid/sgid sources (out=$_ubs_out) (#1184 aA3)"
fi
ln -sf "$_ubs_w/home/real/opencode" "$_ubs_w/home/.opencode/bin/opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF "a symlink in the chain to it"; then
    pass "update binary gate: planted leaf link refuses loud (#1007 a A1)"
else
    fail "update binary gate must refuse the planted leaf link (out=$_ubs_out) (#1007 a A1)"
fi
rm -rf "${_ubs_w:?}/home/.opencode"
mkdir -p "$_ubs_w/home/.opencode.real/bin"
cp "$_ubs_w/home/real/opencode" "$_ubs_w/home/.opencode.real/bin/opencode"
ln -s "$_ubs_w/home/.opencode.real" "$_ubs_w/home/.opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF "a symlink in the chain to it"; then
    pass "update binary gate: planted parent link refuses loud (#1007 a A1)"
else
    fail "update binary gate must refuse the planted parent link (out=$_ubs_out) (#1007 a A1)"
fi
rm -rf "${_ubs_w:?}/home/.opencode"
mkdir -p "$_ubs_w/home/.opencode/bin"
cp "$_ubs_w/home/real/opencode" "$_ubs_w/home/.opencode/bin/opencode"
# unresolvable identity (SET but nonexistent DEFAULT_USER): the
# identity edge fires BEFORE the comparison arm — the precise row
# names the unresolvable developer user, never the not-owned claim
# over a comparison that did not run (#1184 cI6; the #1007 b B2
# precise-row idiom one edge later).
_ubs_out="$(_ubs_run "$_ubs_w/home" "untest-dev1007" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF "could not be resolved"; then
    pass "update binary gate: unresolvable identity refuses with the precise row (#1007 a A1, #1184 cI6)"
else
    fail "update binary gate must refuse the unresolvable identity (out=$_ubs_out) (#1007 a A1, #1184 cI6)"
fi
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/home/.opencode/bin/opencode")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF "home-sane gate was unavailable"; then
    pass "update binary gate: missing home-sane gate refuses fail-closed (#1007 a A1)"
else
    fail "update binary gate must refuse when the gate is unavailable (out=$_ubs_out) (#1007 a A1)"
fi
cp "$_ubs_w/home/real/opencode" "$_ubs_w/outside/opencode"
_ubs_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs_w/outside/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-ALLOW$'; then
    pass "update binary gate: dev-owned source outside the dev home passes the ownership arm (#1007 a A1)"
else
    fail "update binary gate must pass dev-owned out-of-base sources (out=$_ubs_out) (#1007 a A1)"
fi
# degenerate-base arm (#1007 b B2): an emptied DEFAULT_USER (the shape
# gate's designed empty arm) must REFUSE — the probed glob makes the WALK
# classify everything outside-base, and the arm gives the precise
# fail-closed row before the walk fires (the leaf identity arm would
# refuse too, with an imprecise message — an empty user name; #1007 c A1
# wording).
check_live "update binary gate arms the skip rows with a display twin (#1075 Tier A, the pr-01079 ledger line)" "$LIB" \
    -Fq '_ubs_show="$(printf'
check_live "update binary gate skip row (degenerate base) renders the display twin (#1075 Tier A)" "$LIB" \
    -Fq 'skip $_ubs_show — install.conf records no valid developer user'
check_live "update binary gate skip row (link in chain) renders the display twin (#1075 Tier A)" "$LIB" \
    -Fq 'skip $_ubs_show — a symlink in the chain to it'
check_live "update binary gate skip row (foreign owner) renders the display twin (#1075 Tier A)" "$LIB" \
    -Fq 'skip $_ubs_show — not owned by the developer user'
_ubs_out="$(_ubs_run "$_ubs_w/home" "" "$_ubs_w/home/.opencode/bin/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs_out" | grep -qF "no valid developer user"; then
    pass "update binary gate: emptied DEFAULT_USER refuses fail-closed (#1007 b B2)"
else
    fail "update binary gate must refuse the degenerate-base state (out=$_ubs_out) (#1007 b B2)"
fi
check_live "the ownership arm runs on EVERY source (#1007 b A2 — the scoping case arm is gone)" "$LIB" \
    -qF 'not owned by the developer user ($DEFAULT_USER) or root'
check_live "the degenerate-base arm names the unscoped state (#1007 b B2)" "$LIB" \
    -qF 'source gate cannot scope its checks'
check_live "--binary-path arm wires the source gate (#1007 a A1)" "$LIB" \
    -qF 'if update_binary_source_sane "$BINARY_PATH"; then'
check_live "update binary gate arms the unresolvable-identity row, fragment 1 (#1184 cI6)" "$LIB" \
    -qF 'could not be resolved,"'
check_live "update binary gate arms the unresolvable-identity row, fragment 2 (#1184 cI6)" "$LIB" \
    -qF 'so the ownership checks cannot run'
check_live "update binary gate arms the suid/sgid refusal row (#1184 aA3)" "$LIB" \
    -qF 'carries a setuid or setgid bit'
# The skip row's two source fragments (the house dq-splice wraps the
# message source; the rendered output is one line — grep the WRAP).
check_live "gate refusal skip row fragment 1 (#1007 a A1)" "$LIB" \
    -qF 'refused by the source gate'
check_live "gate refusal skip row fragment 2 (#1007 a A1)" "$LIB" \
    -qF 'the current binary stays in place'
check_live "update binary gate named in the pairing guard (#1007 a A1)" "$UPDATE_ENTRY" \
    -qF 'update_binary_source_sane'
# The canonical-identity notice's live-group row re-resolves id -gn
# (#1100 a Q5): NEW_OPENCODE_GROUP's fallback echoes the user NAME and
# must not render labeled as a group — the guard line is the pin.
check_live "update live-group warn re-resolves id -gn (#1100 a Q5)" "$UPDATE_ENTRY" \
    -qF '_ai_g_live="$(id -gn "$OPENCODE_USER" 2>/dev/null || true)"'

# ESC drive (#1075 Tier A, the pr-01079 ledger line): --binary-path is
# operator argv — an ESC-named source must render the skip row from the
# display twin, never raw. The identity-arm fixture (unresolvable
# DEFAULT_USER, ESC-named out-of-base source): dev_home_sane passes an
# out-of-base path unwalked (no raw-row noise before the skip row), and
# the ESC-absence leg scopes to the TERMINAL rows (ui_warn) — the log
# row renders the raw path by commissioned boundary (Tier B, #1076's
# batch), so a whole-capture absence leg would red on the log channel
# the stub mirrors (the conventions channel discipline: a byte-cleanliness
# leg observes the channel the producer renders on).
_ubs_esc="$_ubs_w/ho$(printf '\033')me2/opencode"
mkdir -p "$_ubs_w/ho$(printf '\033')me2"
: >"$_ubs_esc"
_ubs_skiprow="$(_ubs_run "$_ubs_w/home" "untest-dev1075" "$_ubs_esc" "$_ubs_sw" | grep 'ui_warn: skip')"
_ubs_esc_row="skip $_ubs_w/ho?me2/opencode — the developer user (untest-dev1075) could not be resolved"
if printf '%s' "$_ubs_skiprow" | grep -qF "$_ubs_esc_row" &&
    ! printf '%s' "$_ubs_skiprow" | grep -q "$(printf '\033')"; then
    pass "update binary gate: ESC argv renders the scrubbed skip row (#1075 Tier A)"
else
    fail "update binary gate ESC argv scrub leg failed (out=$(printf '%s' "$_ubs_skiprow" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi
rm -rf "${_ubs_w:?}/ho$(printf '\033')me2"

# --- #1053 b M2: the re-source warn row renders through printf ----------------
# Construct leg (a revert of the row reds it): the printf call and the
# message fragment share the physical line. The operand is
# script/checkout-derived with no deployed-path reroute — the oao-S1
# shape (#1053 b M2); the row's dq-splice continuation survives inside
# the printf argument.
live_src "$_DHB" | grep -F "printf" | grep -qF 'cannot re-source' &&
    pass "re-source warn row renders through printf (#1053 b M2)" ||
    fail "re-source warn row must render through printf (#1053 b M2)"

# --- #1075 pr 2: the upgrade row renders tool stdout through C0+DEL -----------
# The upgrade row renders `current`/`new` — opencode_version_line output
# captured with no scrub between capture and render (byte-hostile by
# nature). The twin is C0+DEL (the operator reads the versions back to
# verify the upgrade) with the printf-side renderer (#1083 a A1: the strip
# keeps backslash; dash echo would re-materialize text-spelled escapes).
# The log row renders through the drive's log() STUB, which captures raw
# and bypasses the log() channel scrub (#1076 pr 1) — the absence leg
# scopes to the terminal row. Drive: install_binary runs REAL
# — the pre-probe candidate is a real executable, opencode_version_line
# answers the ESC-bearing stdout (the byte-hostile producer the row
# renders), copy_binary_atomic/secure_binary stubbed post-source (#439 b
# B2), the daemon-stop sudo legs carry || true. sudo is stubbed to
# REFUSE: those || true legs then take their denial path
# deterministically — a real sudo on a TTY host got a live password
# prompt here while no-TTY hosts (CI) silently denied (#1123, L4: the
# denial must be deterministic, not environment luck).
_ubp1327_rc=0
_ubp1327_cand="$WORK/f2-candidate"
_ubp1327_out="$(SYSTEM_BIN="$WORK/f2-candidate" BINARY_GROUP="$(id -gn)" \
OPENCODE_USER="$(id -un)" sh -c '
    ui_section() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    ui_warn() { printf "warn: %s\n" "$*"; }
    log() { printf "log: %s\n" "$*"; }
    sudo() { return 1; }
    . "$1"
    _opk_timeout_ok() { return 1; }
    opencode_version_line() { printf "1.0.0%sv\n" "$(printf "\033")"; }
    copy_binary_atomic() { return 0; }
    secure_binary() { return 0; }
    install_binary "$2"
' _ "$LIB" "$_ubp1327_cand" 2>&1)" || _ubp1327_rc=$?
_ubp1327_row="$(printf '%s\n' "$_ubp1327_out" | grep '^  opencode binary upgraded:')"
if printf '%s' "$_ubp1327_row" | grep -qF 'opencode binary upgraded: 1.0.0v -> 1.0.0v' &&
    ! printf '%s' "$_ubp1327_row" | grep -q "$(printf '\033')"; then
    pass "upgrade row: tool stdout with ESC renders the scrubbed twin, terminal-only (#1075 pr 2)"
else
    fail "upgrade row ESC scrub broken (row=$(printf '%s' "$_ubp1327_row" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi

# Construct pin (L6): deleting the driver's sudo stub re-opens the TTY
# password prompt silently — CI stays green (no TTY there), only
# interactive hosts pay. LINE-ANCHORED regex on purpose: a grep -F of
# the bare stub text matched the pin's OWN argument line (and the
# unrelated failbackup arm) and stayed green over the deleted stub —
# the sabotage cycle caught that self-match vacuity (#1123, L4).
check "binary upgrade real-install driver stubs sudo to refuse (TTY hosts must not be prompted) (#1123)" \
    grep -qE '^    sudo\(\) \{ return 1; \}$' "$SCRIPT_DIR/test-update-core.sh"

# --- #1075 pr 2, the #1083 round-a A2 find: the ungated --binary-path row -----
# The refusal fires exactly when the source gate has NOT run ($BINARY_PATH
# not executable) — fully unvalidated operator argv on the render path.
# Same A4 idiom as the _ubs_show trio; the absence leg scopes to the warn
# row (the drive's log() STUB captures raw, bypassing the #1076 pr 1
# channel scrub — this branch's real log row is static text, scrub-passed).
_ubp1641_esc="$WORK/no$(printf '\033')exe-opencode"
_ubp1641_rc=0
_ubp1641_out="$(BINARY_PATH="$_ubp1641_esc" SYSTEM_BIN="" BINARY_GROUP="$(id -gn)" \
UPD_BACKUP_ROOT="$WORK/f2-backup" sh -c '
    ui_section() { :; }
    ui_detail() { :; }
    ui_success() { :; }
    ui_warn() { printf "warn: %s\n" "$*"; }
    log() { printf "log: %s\n" "$*"; }
    . "$1"
    update_ensure_backup_dir() { UPD_BACKUP_DIR="$UPD_BACKUP_ROOT"; }
    install_binary() { return 0; }
    update_binary_upgrade
' _ "$LIB" 2>&1)" || _ubp1641_rc=$?
_ubp1641_row="$(printf '%s\n' "$_ubp1641_out" | grep -F 'binary path not found or not executable:')"
if printf '%s' "$_ubp1641_row" | grep -qF "binary path not found or not executable: $WORK/no?exe-opencode — left untouched" &&
    ! printf '%s' "$_ubp1641_row" | grep -q "$(printf '\033')"; then
    pass "A2 row: ungated --binary-path argv renders the scrubbed twin (#1075 pr 2, #1083 a A2)"
else
    fail "A2 row ESC scrub broken (row=$(printf '%s' "$_ubp1641_row" | tr -d '\000-\037\177')) (#1075 pr 2, #1083 a A2)"
fi
check_live "A2 row arms the display twin (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_ubp_show="$(printf'
check_live "A2 row renders the twin, not raw argv (row pin, #1075 pr 2)" \
    "$LIB" -Fq "binary path not found or not executable: \$_ubp_show"
check_live "upgrade row arms the C0+DEL twin on both versions (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_ub_cur_show="$(printf'
check_live "upgrade row renders the twin interpolation (row pin, #1075 pr 2)" \
    "$LIB" -Fq 'opencode binary upgraded: ${_ub_cur_show} -> ${_ub_new_show}'

# --- #1166: the content arm + the de-escalated candidate probe -------------------
# The #1007 arms pass a dev-owned executable whose CONTENT the agent can
# rewrite (the fs baseline: g+rw files, g+rwxs dirs, ownership unchanged)
# — the content arm refuses the writable shapes, the sticky exception
# keeps the /tmp and mktemp classes passable, the chain-dir ownership
# rule refuses agent- or third-party-owned dirs at any mode, a relative
# operand anchors at the invoking cwd, and install_binary probes a
# --binary-path candidate as the opencode user (argv content, not a
# root probe — the source gate refuses suid/sgid sources, so the probe
# principal is enforced).
_ubs11_w="$WORK/ubs1166"
mkdir -p "$_ubs11_w/gw" "$_ubs11_w/base" "$_ubs11_w/sticky" "$_ubs11_w/rel" "$_ubs11_w/clean"
chmod 755 "$_ubs11_w" "$_ubs11_w/gw" "$_ubs11_w/base" "$_ubs11_w/sticky" "$_ubs11_w/rel" "$_ubs11_w/clean"
: >"$_ubs11_w/gw/opencode"
chmod 775 "$_ubs11_w/gw/opencode"
: >"$_ubs11_w/base/opencode"
chmod 755 "$_ubs11_w/base/opencode"
chmod 2775 "$_ubs11_w/base"
: >"$_ubs11_w/sticky/opencode"
chmod 755 "$_ubs11_w/sticky/opencode"
chmod 1777 "$_ubs11_w/sticky"
: >"$_ubs11_w/clean/opencode"
chmod 755 "$_ubs11_w/clean/opencode"
_ubs11_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs11_w/gw/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs11_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs11_out" | grep -qF 'group- or world-writable'; then
    pass "update binary gate: the group-writable dev-owned file refuses loud (#1166)"
else
    fail "update binary gate must refuse the group-writable file (out=$_ubs11_out) (#1166)"
fi
_ubs11_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs11_w/base/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs11_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs11_out" | grep -qF 'group- or world-writable'; then
    pass "update binary gate: the baseline shape (g+rwxs dir, clean file) refuses (#1166)"
else
    fail "update binary gate must refuse the g+rwxs chain dir (out=$_ubs11_out) (#1166)"
fi
_ubs11_out="$(_ubs_run "$_ubs_w/home" "$(id -un)" "$_ubs11_w/sticky/opencode" "$_ubs_sw")"
if printf '%s' "$_ubs11_out" | grep -q '^GATE-ALLOW$'; then
    pass "update binary gate: a sticky dir chain passes (the /tmp class) (#1166)"
else
    fail "update binary gate must pass the sticky-dir source (out=$_ubs11_out) (#1166)"
fi
# --- round b E1/E2: the chain-dir ownership rule -----------------------------------
# A directory's owner controls entry replacement in it WHATEVER the
# mode bits (the kernel's rename/unlink rule grants the file owner,
# the DIRECTORY owner, and root) — the round-a sticky-scoped rule
# missed owner-w-only shapes (1700/0700: probed in round b, both
# passed with no owner check at all). The generalized rule: every
# chain dir root- or dev-owned. The REFUSE arm needs a dir owned by a
# uid that is neither root nor the dev — a non-root suite cannot
# create foreign-owned fixtures, so the drive rewrites the merged
# mode+uid stat for the relay dir through a hermetic-bin wrapper (the
# test-status.sh stat-stub idiom: real binary baked in at write time,
# everything else passed through). DEFAULT_USER stays the runner so
# the ownership arm passes; the wrapper reports the relay dir as
# uid 1 (a resolvable third party). Three shapes through the same
# wrapper: g+w (the round-a shape), 1700 and 0700 (the round-b
# owner-w-only shapes) — all must refuse with the owner row.
_a2_bin="$_ubs11_w/bin"
mkdir -p "$_a2_bin"
for _a2_t in tr id; do
    _a2_tp="$(command -v "$_a2_t" 2>/dev/null)" &&
        ln -sf "$_a2_tp" "$_a2_bin/$_a2_t"
done
printf '#!/bin/sh\nRS=%s\n[ "$1" = "-c" ] && [ "$2" = "%%a %%u" ] && [ "$3" = "%s" ] && { m="$($RS -c %%a "$3")"; echo "$m 1"; exit 0; }\nexec "$RS" "$@"\n' \
    "$(command -v stat)" "$_ubs11_w/relay" >"$_a2_bin/stat"
chmod 755 "$_a2_bin/stat"
[ -x "$_a2_bin/stat" ] && [ -x "$_a2_bin/id" ] && [ -x "$_a2_bin/tr" ] ||
    fail "aA2 drive hermetic bin incomplete (stat/id/tr)"
_a2_run() { # <mode> — relay dir fixed at that mode, wrapper reports uid 1
    chmod "$1" "$_ubs11_w/relay"
    PATH="$_a2_bin:$PATH" sh -c '
        . "$2"; . "$3"
        ui_warn() { printf "ui_warn: %s\n" "$*" >&2; }
        log() { printf "log: %s\n" "$*" >&2; }
        DEFAULT_HOME="$4"; DEFAULT_USER="$5"
        if update_binary_source_sane "$1"; then echo GATE-ALLOW; else echo "GATE-REFUSE rc=$?"; fi
    ' _ "$_ubs11_w/relay/opencode" "$_ubs_sw" "$LIB" "$_ubs_w/home" "$(id -un)" 2>&1
}
mkdir -p "$_ubs11_w/relay"
cp "$_ubs_w/home/real/opencode" "$_ubs11_w/relay/opencode"
_a2_bad=""
for _a2_mode in 1777 1700 0700; do
    _a2_out="$(_a2_run "$_a2_mode")"
    if printf '%s' "$_a2_out" | grep -q '^GATE-REFUSE' &&
        printf '%s' "$_a2_out" | grep -qF 'a directory in its chain is not'; then
        :
    else
        _a2_bad="$_a2_bad mode=$_a2_mode out=$_a2_out"
    fi
done
if [ -z "$_a2_bad" ]; then
    pass "update binary gate: an agent-owned chain dir refuses at every mode shape (round b E1/E2)"
else
    fail "update binary gate must refuse the agent-owned chain dir ($_a2_bad) (round b E1/E2)"
fi
# --- round a A1: the pre-copy re-check ---------------------------------------------
# Driven REAL: install_binary with a local candidate whose bits the
# re-gate must refuse — a g+w executable (the assignment-shape gate
# would have refused it too; the drive pins the re-check INSIDE
# install_binary, after the passing probe, before the copy). The probe
# passes (exit-0 stub), the re-check fires before copy_binary_atomic,
# the target file must stay UNTOUCHED (deleting the re-check lets the
# copy land — the discrimination arm).
_a1_w="$_ubs11_w/a1"
mkdir -p "$_a1_w"
printf 'original-target\n' >"$_a1_w/target"
printf '#!/bin/sh\nexit 0\n' >"$_a1_w/cand"
chmod 775 "$_a1_w/cand"
_a1_rc=0
_a1_out="$(BINARY_PATH="$_a1_w/cand" SYSTEM_BIN="$_a1_w/target" BINARY_GROUP="$(id -gn)" \
OPENCODE_USER="opencode" DEFAULT_USER="$(id -un)" DEFAULT_HOME="$_ubs_w/home" \
    sh -c '
        ui_section() { :; }
        ui_detail() { :; }
        ui_success() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        # -u-stripping pass-through: the probe command `sudo -u <user> cmd`
        # runs the cmd directly (the suite host cannot elevate), while
        # copy_binary_atomic _sb_sudo cp/mv/[ -d ] legs keep their
        # REAL semantics — a blanket return-0 stub would make the
        # [ -d ] probe lie and the copy never land (the round-F cycle
        # caught exactly that).
        sudo() {
            case "$1" in
                -u) shift 2 ;;
            esac
            "$@"
        }
        . "$2"
        . "$3"
        . "$1"
        install_binary "$BINARY_PATH"
    ' _ "$LIB" "$_ubs_sw" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/secure-binary.sh" 2>&1)" || _a1_rc=$?
if printf '%s' "$_a1_out" | grep -qF 'the file or a chain directory is group- or world-writable' &&
    [ "$(cat "$_a1_w/target")" = "original-target" ] &&
    [ "$_a1_rc" -eq 1 ]; then
    pass "install_binary: the pre-copy re-check refuses an in-window-writable source, target untouched (round a A1)"
else
    fail "install_binary pre-copy re-check broken (rc=$_a1_rc target=[$(cat "$_a1_w/target")] out=$_a1_out) (round a A1)"
fi
# relative operand: the walk anchors at the invoking cwd — the
# group-writable refusal (not the chain-stat row) discriminates a
# working anchor from a broken one. The mode is pinned AFTER the cp
# (round a D1): cp applies the umask to the destination, and a 775
# source lands 755 under a 022 runner — the pin would flip green-side
# exactly where it must discriminate.
_ubs11_out="$(cd "$_ubs11_w/rel" && cp "$_ubs11_w/gw/opencode" ./opencode && chmod 775 ./opencode &&
    sh -c '
        . "$1"; . "$2"
        ui_warn() { printf "ui_warn: %s\n" "$*" >&2; }
        log() { printf "log: %s\n" "$*" >&2; }
        DEFAULT_HOME="$3"; DEFAULT_USER="$4"
        if update_binary_source_sane ./opencode; then echo GATE-ALLOW; else echo "GATE-REFUSE rc=$?"; fi
    ' _ "$_ubs_sw" "$LIB" "$_ubs_w/home" "$(id -un)" 2>&1)"
if printf '%s' "$_ubs11_out" | grep -q '^GATE-REFUSE' &&
    printf '%s' "$_ubs11_out" | grep -qF 'group- or world-writable' &&
    ! printf '%s' "$_ubs11_out" | grep -qF 'could not be inspected'; then
    pass "update binary gate: a relative operand anchors at the cwd (#1166)"
else
    fail "update binary gate relative anchoring broken (out=$_ubs11_out) (#1166)"
fi
rm -f "${_ubs11_w:?}/rel/opencode"
# structural pins: the probe legs and their named-cause rows.
check_live "local candidate probes as the opencode user, bounded arm (#1166)" "$LIB" \
    -qF 'sudo -u "$OPENCODE_USER" timeout 30 "$src" --version'
check_live "local candidate probes as the opencode user, unbounded arm (#1166)" "$LIB" \
    -qF 'sudo -u "$OPENCODE_USER" "$src" --version'
check_live "fetched candidate keeps the root probe — its refusal row carries no principal suffix (#1166, #662 S2; round a B1/D2 needle)" "$LIB" \
    -qF 'failed the --version probe — binary left untouched'
check_live "fetched unbounded arm keeps the bare-name command (round a B1/D2)" "$LIB" \
    -qF '            "$src" --version >/dev/null 2>&1'
check_live "the empty-user guard names its cause (#1166)" "$LIB" \
    -qF 'no opencode user resolved for the unprivileged candidate probe'
check_live "the local probe refusal names its principal (#1166)" "$LIB" \
    -qF '(run as $OPENCODE_USER) — binary left untouched'
check_live "the disclosure row states the probe semantics (#1166)" "$LIB" \
    -qF 'it runs as $OPENCODE_USER for the --version probe'
check_live "content-arm log row names mode and chain site (#1166)" "$LIB" \
    -qF 'agent-writable source, mode $_ubs_mode at $_ubs_cur'
check_live "chain-stat fail-closed arm present (#1166)" "$LIB" \
    -qF 'chain stat failed at $_ubs_cur'
check_live "the pre-copy re-check guards the privileged copy (round a A1)" "$LIB" \
    -qF 'if [ "$_ib_local" -eq 1 ] && ! update_binary_source_sane "$src"; then'
check_live "chain-dir owner refusal row present (round b E1/E2)" "$LIB" \
    -qF 'a directory in its chain is not'
check_live "chain-dir owner log row names the dir uid (round b E1/E2)" "$LIB" \
    -qF 'chain dir owner uid'
check_live "fetched bounded arm keeps the root-probe command (round b F2/G1)" "$LIB" \
    -qF '            timeout 30 "$src" --version'
# The chain-stat behavioral arm is a RACE GUARD (a component losing
# stat-ability between the ownership stat and the walk) — statically
# unreachable: any missing/unsearchable component fails the ownership
# arm's own stat first, so the fixture cannot produce the row without
# the earlier refusal firing (pinned structurally above instead; the
# fail-closed direction is the point — an empty mode must never allow).
# The empty-OPENCODE_USER guard, driven REAL through
# update_binary_upgrade: the gate passes (dev-owned, clean chain), the
# un-stubbed install_binary must refuse at the identity guard BEFORE
# any probe — the named cause, never a bare sudo failure.
_eu_rc=0
_eu_out="$(BINARY_PATH="$_ubs11_w/clean/opencode" SYSTEM_BIN="" BINARY_GROUP="$(id -gn)" \
UPD_BACKUP_ROOT="$WORK/ubs1166-backup" OPENCODE_USER="" \
DEFAULT_USER="$(id -un)" DEFAULT_HOME="$_ubs_w/home" \
    sh -c '
        ui_section() { :; }
        ui_detail() { :; }
        ui_success() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        . "$2"
        . "$1"
        update_ensure_backup_dir() { UPD_BACKUP_DIR="$UPD_BACKUP_ROOT"; }
        current_opencode_major() { echo 1; }
        update_binary_upgrade
    ' _ "$LIB" "$_ubs_sw" 2>&1)" || _eu_rc=$?
if printf '%s' "$_eu_out" | grep -qF 'no opencode user resolved for the unprivileged candidate probe' &&
    [ "$_eu_rc" -eq 0 ] &&
    ! printf '%s' "$_eu_out" | grep -qF '(run as'; then
    pass "install_binary: empty OPENCODE_USER refuses the local probe with the named cause (#1166, round a D3: best-effort rc 0, guard fired before any probe)"
else
    fail "install_binary empty-user guard missing (rc=$_eu_rc out=$_eu_out) (#1166)"
fi
# The de-escalated probe, driven REAL and hermetic: sudo is stubbed to
# FAIL (a non-root suite host cannot elevate; the stub makes the forced
# failure deterministic on every host). The candidate is a clean
# dev-owned stub the gate passes; the probe must take the sudo -u leg —
# its failure produces the named-cause row with the principal. The
# un-stubbed root leg would run the exit-0 stub successfully and
# install instead, so the row discriminates the leg.
_1166_cand="$_ubs11_w/clean/opencode"
printf '#!/bin/sh\nexit 0\n' >"$_1166_cand"
chmod 755 "$_1166_cand"
_pr_rc=0
_pr_out="$(BINARY_PATH="$_1166_cand" SYSTEM_BIN="" BINARY_GROUP="$(id -gn)" \
UPD_BACKUP_ROOT="$WORK/ubs1166-backup" OPENCODE_USER="opencode" \
DEFAULT_USER="$(id -un)" DEFAULT_HOME="$_ubs_w/home" \
    sh -c '
        ui_section() { :; }
        ui_detail() { :; }
        ui_success() { :; }
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        sudo() { echo "sudo-called: $*" >&2; return 1; }
        . "$2"
        . "$1"
        update_ensure_backup_dir() { UPD_BACKUP_DIR="$UPD_BACKUP_ROOT"; }
        current_opencode_major() { echo 1; }
        update_binary_upgrade
    ' _ "$LIB" "$_ubs_sw" 2>&1)" || _pr_rc=$?
if printf '%s' "$_pr_out" | grep -qF 'the candidate binary failed the --version probe (run as opencode)' &&
    [ "$_pr_rc" -eq 0 ] &&
    ! printf '%s' "$_pr_out" | grep -qF 'deploying the candidate binary failed'; then
    pass "install_binary: the local candidate probes through sudo -u, never bare root (#1166, round a D3: rc 0, flow stopped at the probe)"
else
    fail "install_binary local probe did not take the sudo -u leg (rc=$_pr_rc out=$_pr_out) (#1166)"
fi

# --- #1076 pr 2: the echo-row family drive (shared construct) ---------------------
# The pr-2 ledger rows + the same-value sweep finds in update-core. The
# drive plants hostile bytes at the VALUE SEAM (LIBDIR / UPD_BACKUP_DIR)
# and runs the REAL update_redeploy_library (the suite's sh -c sourcing
# shape — stubs sit BEFORE the source, the 0.0.46a F2 class note): the
# success arm renders the A4 twins ('?'-masked: the success row, the
# old-layout cleanup row) and the restore-failure arm renders the
# paste-duty twins (the recoverable + cp rows; no fallback — a tr
# failure dies loud under set -e, the b-S1 accepted shape). The raw
# values stay every operand; the log arm is the log() channel scrub's
# (#1076 pr 1, spot pin below).
_1076uc_w="$WORK/r1076uc"
mkdir -p "$_1076uc_w/lib$(printf '\033')x/wrapper" "$_1076uc_w/ubd"
_1076uc_ok_out=$(
    sh -c '
        ui_section() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_error() { echo "error: $*"; }
        die() { echo "die: $*"; exit 1; }
        log() { :; }
        trace() { :; }
        sudo() { return 0; }
        . "$2"
        LIBDIR="$1/lib$(printf "\033")x"
        UPD_BACKUP_DIR="$1/ubd"
        update_ensure_backup_dir() { return 0; }
        lib_deploy() { return 0; }
        update_redeploy_library
    ' _ "$_1076uc_w" "$LIB" 2>&1
) || true
if printf '%s' "$_1076uc_ok_out" | grep -qF "success: library re-deployed: $_1076uc_w/lib?x" &&
    printf '%s' "$_1076uc_ok_out" | grep -qF 'removed old file: ' &&
    printf '%s' "$_1076uc_ok_out" | grep -qF "$_1076uc_w/lib?x/wrapper" &&
    ! printf '%s' "$_1076uc_ok_out" | grep -q "$(printf '\033')"; then
    pass "echo-row family: the success-arm A4 twins '?'-mask the hostile LIBDIR through the real function (#1076 pr 2)"
else
    fail "echo-row family success leg failed (out=$(printf '%s' "$_1076uc_ok_out" | tr -d '\000-\037\177')) (#1076 pr 2)"
fi

mkdir -p "$_1076uc_w/ubd$(printf '\033')2/lib"
_1076uc_rs_out=$(
    sh -c '
        ui_section() { :; }
        ui_detail() { echo "detail: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_error() { echo "error: $*"; }
        die() { echo "die: $*"; exit 1; }
        log() { :; }
        trace() { :; }
        sudo() { return 0; }
        . "$2"
        LIBDIR="$1/lib2$(printf "\033")x"
        UPD_BACKUP_DIR="$1/ubd$(printf "\033")2"
        update_ensure_backup_dir() { return 0; }
        lib_deploy() { return 1; }
        update_redeploy_library
    ' _ "$_1076uc_w" "$LIB" 2>&1
) || true
if printf '%s' "$_1076uc_rs_out" | grep -qF 'ubd?2/lib — restore manually:' &&
    printf '%s' "$_1076uc_rs_out" | grep -qF 'ubd?2/lib/.' &&
    printf '%s' "$_1076uc_rs_out" | grep -qF 'lib2?x/' &&
    ! printf '%s' "$_1076uc_rs_out" | grep -q "$(printf '\033')"; then
    pass "echo-row family: the paste-duty restore twins '?'-mask both hostile values through the real failure arm (#1076 pr 2)"
else
    fail "echo-row family restore leg failed (out=$(printf '%s' "$_1076uc_rs_out" | tr -d '\000-\037\177')) (#1076 pr 2)"
fi

# Log spot pin: the same hostile-LIBDIR construct through the REAL log()
# (the g1070 infra shape — no log stub, LOG_FILE pointed at scratch): the
# re-deployed log row lands scrubbed in the file, the raw ESC never
# reaches it (the channel scrub's update-core-side proof).
_1076uc_log_out=$(
    sh -c '
        ui_section() { :; }
        ui_detail() { :; }
        ui_warn() { echo "warn: $*"; }
        ui_success() { echo "success: $*"; }
        ui_error() { echo "error: $*"; }
        die() { echo "die: $*"; exit 1; }
        trace() { :; }
        sudo() { return 0; }
        . "$2"
        LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
        . "$3"
        LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
        LIBDIR="$1/lib$(printf "\033")x"
        UPD_BACKUP_DIR="$1/ubd"
        update_ensure_backup_dir() { return 0; }
        lib_deploy() { return 0; }
        update_redeploy_library
    ' _ "$_1076uc_w" "$LIB" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/log.sh" 2>&1
) || true
if grep -qF 'libx (old-layout cleanup applied)' "$_1076uc_w/log/kit.log" &&
    ! grep -q "$(printf '\033')" "$_1076uc_w/log/kit.log"; then
    pass "log spot pin: the re-deployed row lands scrubbed (C0+DEL) in LOG_FILE through the real log() (#1076 pr 2)"
else
    fail "log spot pin scrub leg failed (out=$(printf '%s' "$_1076uc_log_out" | tr -d '\000-\037\177'), file: $(cat "$_1076uc_w/log/kit.log" 2>/dev/null | tr -d '\000-\037\177' | head -3))"
fi
rm -rf "${WORK:?}/r1076uc"

# --- #1076 pr 2: row + construct pins ---------------------------------------------
# ONE row pin per converted row no other test covers (rows already
# pinned by the updated #371/#163 pins are skipped and named in the PR
# body); fragment uniqueness checked with grep -cF at pin-writing time.
check_live "lib-backup die renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'cannot back up the current library tree ($_lib_disp)'
check_live "recoverable paste-me row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'recoverable at $_ubd_disp/lib'
check_live "restore paste-me row renders both twins (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'sudo cp -a $_ubd_disp/lib/. $_lib_disp/'
check_live "re-deploy success row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'library re-deployed: $_lib_disp'
check_live "old-layout removal row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'removed old file: $_opk_old_disp'
check_live "old-layout failure row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'could not remove old file: $_opk_old_disp'
check_live "wrapper-symlink row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'wrapper symlink refreshed: /usr/local/bin/opencode -> $_lib_disp/'
check_live "cli-symlink row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'cli symlink refreshed: /usr/local/bin/opk -> $_lib_disp/'
check_live "xdg-active row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'xdg-open fallback active: /usr/local/bin/xdg-open -> $_lib_disp/'
check_live "xdg-installed row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'xdg-open fallback installed: /usr/local/bin/xdg-open -> $_lib_disp/'
check_live "re-secure die renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'cannot re-secure $_sb_disp'
check_live "numeric probe row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'grep rc=$_mpr_disp) — stamp left unchanged'
check_live "backup-kept row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'backup kept in $_ubk_disp'
check_live "previous-binary paste-me row renders the twin (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'previous binary kept at $_ubk_disp/opencode.current'
check_live "restore cp paste-me row renders both twins (row pin, #1076 pr 2)" \
    "$LIB" -Fq 'sudo cp $_ubk_disp/opencode.current ${_sb_disp}.tmp'
_1076uc_lib_n="$(live_src "$LIB" | grep -cF '_lib_disp="$(printf' || true)"
if [ "$_1076uc_lib_n" = 3 ]; then
    pass "LIBDIR construct armed at 3 hoists (count pin, #1076 pr 2)"
else
    fail "LIBDIR construct: $_1076uc_lib_n of 3 hoists (#1076 pr 2)"
fi
check_live "UPD_BACKUP_DIR construct at the restore arm (construct pin, #1076 pr 2)" \
    "$LIB" -Fq '_ubd_disp="$(printf'
check_live "old-layout construct per-iteration (construct pin, #1076 pr 2)" \
    "$LIB" -Fq '_opk_old_disp="$(printf'
_1076uc_sb_n="$(live_src "$LIB" | grep -cF '_sb_disp="$(printf' || true)"
if [ "$_1076uc_sb_n" = 3 ]; then
    pass "SYSTEM_BIN construct armed at 3 sites (count pin, #1076 pr 2)"
else
    fail "SYSTEM_BIN construct: $_1076uc_sb_n of 3 assignment sites (#1076 pr 2)"
fi
_1076uc_ubk_n="$(live_src "$LIB" | grep -cF '_ubk_disp="$(printf' || true)"
if [ "$_1076uc_ubk_n" = 2 ]; then
    pass "bin-backup construct armed at 2 sites (count pin, #1076 pr 2)"
else
    fail "bin-backup construct: $_1076uc_ubk_n of 2 assignment sites (#1076 pr 2)"
fi
check_live "mode-tail label construct (construct pin, #1076 pr 2)" \
    "$LIB" -Fq '_ubt_disp="$(printf'
check_live "numeric rc construct (construct pin, #1076 pr 2)" \
    "$LIB" -Fq '_mpr_disp="$(printf'
check_live "conf-read die row renders the twin (row pin, #1076 pr 2 round a M2)" \
    "$LIB" -Fq 'cannot read $_install_conf_disp (grep rc $_ic_rc)'
check_live "conf-read construct (construct pin, #1076 pr 2 round a M2)" \
    "$LIB" -Fq '_install_conf_disp="$(printf'
check_live "mixed-tree inspection row renders the twin (row pin, #1076 pr 2 round a Q1)" \
    "$LIB" -Fq 'the mixed tree is kept for inspection: $_ulb_disp'
check_live "mixed-tree construct (construct pin, #1076 pr 2 round a Q1)" \
    "$LIB" -Fq '_ulb_disp="$(printf'

suite_done "update core tests"
