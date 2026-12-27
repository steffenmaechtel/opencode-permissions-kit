#!/bin/sh
# opencode permissions kit -- status.sh
# Prints the current protection status. Works whether or not the kit is
# installed, and does not require root. Run directly:
#   /usr/local/lib/opencode-permissions-kit/management/status.sh
# or from a checkout:
#   files/opencode-permissions-kit-lib/management/status.sh
# Deliberately set -u ONLY (no -e/pipefail): status is a read-only report —
# one failing probe must not kill the remaining sections; failures render
# as "unknown" rows instead (same fail-soft class as uninstall.sh).
#
# CLI (issue #158): --short/-s prints only the final verdict line and
# carries it in the exit code (0 all green, 1 alert(s), 2 warning(s)
# only, 64 usage error) — cron/timer friendly.
set -u

# --- CLI (issue #158) ------------------------------------------------------------
# --short/-s: one verdict line. UI_SILENT mutes the ui.sh printers while
# the severity counters keep counting; the verdict line prints at the
# very end (UI_SILENT off again). Usage errors exit 64 (EX_USAGE) so
# they never collide with the verdict codes 1/2.
STATUS_SHORT=false
for _st_arg in "$@"; do
    case "$_st_arg" in
        --short | -s) STATUS_SHORT=true ;;
        *)
            echo "usage: sh $(basename "$0") [--short]" >&2
            exit 64
            ;;
    esac
done
if [ "$STATUS_SHORT" = true ]; then
    UI_SILENT=1
fi

LIBDIR="/usr/local/lib/opencode-permissions-kit"
# Display twin (#1076 pr 3, the ledger's $LIBDIR rows): the resolver
# refusal rows render the A4 charset strip of the path-shaped kit
# constant. Vacuous-today (the constant is hardcoded two lines up —
# the strip is family uniformity, "vacuous even" per the update-core
# :1316 commissioned form). The raw-degrade fallback keeps the refusal's
# expected-path text faithful when tr is unavailable (the doctor guard
# twins' pattern — a truncated name would be the worse row). Raw $LIBDIR
# stays every resolver operand.
_libdir_show="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')" || _libdir_show="$LIBDIR"
# OPK_INSTALL_CONF overrides the path for tests (the bin/opk / doctor.sh
# seam convention; #1172 U3, the pr-01165 round-1 seam gap).
INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
PROJECTS_CONF="/etc/opencode-permissions-kit/projects.conf"

# Shared UI helpers (checkout-first, 0.0.46a F4 pattern like ddev-handover
# below): the checkout's status.sh needs its OWN ui.sh — the deployed one
# can predate ui_kv_ok/ui_kv_bad (issue #158) and would drop those rows
# (a skew the used-set guard right after the resolver now refuses loud,
# #456). A deployed run resolves to the identical file anyway.
# Caller-dir anchor (#405; #434 readlink alignment, #433 hardening): the
# lib resolvers below are checkout-first (a checkout status.sh renders
# its own libs). The dir resolves through readlink -f like uninstall.sh's
# UN_CALL_DIR — a user SYMLINK to this entry (kstatus -> the checkout's
# status.sh) keeps the checkout-first sibling lookup instead of silently
# serving the deployed vintage from the link's dir. A streamed stdin run
# (curl ... | sh) has no real $0 and is pinned to the deployed library
# (#433: the discriminator compares $0 against the interpreter's own
# argv[0] — a planted cwd FILE named like the interpreter must not
# re-open the cwd trust; same discriminator at all six #405 anchors).
ST_CALL_DIR="$(dirname "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")")"
_opk_stdin=false
_opk_argv0="$(tr '\0' '\n' 2>/dev/null </proc/$$/cmdline | head -n 1)"
if [ -n "$_opk_argv0" ]; then
    if [ "$0" = "$_opk_argv0" ]; then
        _opk_stdin=true
    fi
elif ! [ -f "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")" ]; then
    _opk_stdin=true
fi
if [ "$_opk_stdin" = true ]; then
    # The DEPLOYED management dir on the flat library layout (review a
    # B1: the repo-layout path does not exist deployed) — a stdin run
    # then resolves exactly like a deployed run.
    ST_CALL_DIR="/usr/local/lib/opencode-permissions-kit/management"
fi
UI_LIB="$ST_CALL_DIR/../sh/ui.sh"
[ -f "$UI_LIB" ] && [ -r "$UI_LIB" ] || UI_LIB="/usr/local/lib/opencode-permissions-kit/sh/ui.sh"
# Two-message precision (#946, the source-arm class): a mode-000 ui.sh
# passed -f and dash died raw at the source (rc 2, the special-builtin
# fatality) -- the elif names the found-but-unreadable cause.
if [ -f "$UI_LIB" ] && [ -r "$UI_LIB" ]; then
    # shellcheck disable=SC1090
    . "$UI_LIB"
elif [ -f "$UI_LIB" ]; then
    # printf '%s\n' with the whole line as one argument (#953): the raw
    # echo would have re-materialized backslash sequences in the operand;
    # the reassignment above narrows $UI_LIB to the deployed constant, so
    # the row is byte-identical defense in depth.
    printf '%s\n' "error: ui.sh exists but is not readable for this user (expected $UI_LIB) — \
a damaged or half-deployed kit (fix: sudo opk update)" >&2
    exit 1
else
    echo "error: ui.sh not found (expected $_libdir_show/sh/ui.sh or next to status.sh in a checkout)" >&2
    exit 1
fi

# UI used-set guard (#456, the #455 a Q1 mechanism): the resolver above
# dies loud on a MISSING ui.sh, but a PRESENT-but-older one (the issue
# #158 shape — a deployed ui.sh predating ui_kv_ok/ui_kv_bad, e.g. after
# a partial update) used to pass silently: status is fail-soft, so every
# missing ui_* call just rc-127s, the verdict rows vanish AND the
# UI_ROWS_* counters they bump vanish with them — the summary tallies a
# broken report green. That is a wiring error, not a probe failure, and
# gets the same answer as status_pairing_guard below: refuse loud,
# whole report, before any section renders. The exit is 1 like the
# core guard's — a code rc-only consumers cannot tell from "alert(s)"
# (#461 a X2): the discriminator is stdout (a wiring abort prints no
# verdict line; the message and fix hint land on stderr), documented
# in docs/reference/cli.md's exit-code table. The
# list is every ui function the entry AND status-core call (the
# test-suite riders enforce both directions).
status_ui_pairing_guard() {
    for _sup in ui_info ui_warn ui_detail ui_section ui_banner \
        ui_have ui_atten ui_miss ui_kv ui_kv_warn ui_kv_ok ui_kv_bad; do
        command -v "$_sup" >/dev/null 2>&1 || {
            # Display twin (#1076 pr 3, the pairing-guard literal rows —
            # same class as status.sh's other literal lists): C0+DEL,
            # echo byte-safe (function names are kit literals,
            # vacuous-today).
            _sup_disp="$(printf '%s' "$_sup" | tr -d '\000-\037\177')"
            echo "error: function '$_sup_disp' missing from ui.sh — version-skewed (older or truncated),""\
 refusing to run (fix: sudo opk update)" >&2
            return 1
        }
    done
}
status_ui_pairing_guard || exit 1

# Shared git check (issue #118): the soft tested floor for the Core row.
# Checkout-first for the same reason as ui.sh above: an older deployed
# git-check.sh would render its row via plain ui_kv and the summary
# (issue #158) would not count it.
# Missing-lib behavior (issue #165, #199 a W3): the old fail-soft
# contract ("a missing helper just drops the row") is retired — on a
# deployed run both resolution candidates are the same path, so a
# missing file is a broken kit; the call site below renders a counted
# warn row instead of silently dropping the Core git row.
GIT_CHECK_LIB="$ST_CALL_DIR/../sh/git-check.sh"
[ -f "$GIT_CHECK_LIB" ] && [ -r "$GIT_CHECK_LIB" ] || GIT_CHECK_LIB="$LIBDIR/sh/git-check.sh"
if [ -f "$GIT_CHECK_LIB" ] && [ -r "$GIT_CHECK_LIB" ]; then
    # shellcheck disable=SC1090
    . "$GIT_CHECK_LIB"
fi

# git-protection core (issue #764 topic 2): the Git protection section
# (status-core.sh, status_section_git_protection) classifies the .git
# entries through the `opk git-protection` core's OWN functions — one
# classification for both report surfaces; a re-implemented copy in
# status-core would drift from the command's rows. Checkout-first like
# ui.sh above (a checkout status.sh renders its own sections). The
# core is cross-lib here, NOT part of the status_pairing_guard below
# (that pins the status-core pairing): a missing, outdated or unreadable copy
# keeps the report fail-soft — the section's call site renders a
# COUNTED warn row (conventions.md "Lib pairing and cross-lib guards"),
# never a silently dropped section.
GIT_PROTECTION_CORE="$ST_CALL_DIR/../sh/git-protection-core.sh"
[ -f "$GIT_PROTECTION_CORE" ] && [ -r "$GIT_PROTECTION_CORE" ] ||
    GIT_PROTECTION_CORE="$LIBDIR/sh/git-protection-core.sh"
if [ -f "$GIT_PROTECTION_CORE" ] && [ -r "$GIT_PROTECTION_CORE" ]; then
    # shellcheck disable=SC1090
    . "$GIT_PROTECTION_CORE"
fi
# git-heal-core.sh, the same cross-lib shape (#777): the git-heal
# section's lockout scan must resolve POINTER-FILE checkouts exactly
# like the `opk git-heal` sweeps do — a re-implemented resolver in
# status-core would drift from the command's enumeration. Sourced for
# _ghc_pt_target only (a definitions-only lib, no top-level side
# effects); fail-soft on a missing, outdated or unreadable copy — the call site
# degrades to the classic-dir scan with a COUNTED warn row.
GIT_HEAL_CORE="$ST_CALL_DIR/../sh/git-heal-core.sh"
[ -f "$GIT_HEAL_CORE" ] && [ -r "$GIT_HEAL_CORE" ] || GIT_HEAL_CORE="$LIBDIR/sh/git-heal-core.sh"
if [ -f "$GIT_HEAL_CORE" ] && [ -r "$GIT_HEAL_CORE" ]; then
    # shellcheck disable=SC1090
    . "$GIT_HEAL_CORE"
fi
# deploy-lib.sh, the same cross-lib shape (the xdg-open shim's version
# gate, issue #257): the WSL section's xdg-open verdict must answer
# exactly like install/update's deploy gate — xdg_shim_needed_for and
# XDG_SHIM_FIX_VERSION are THE one definition (a re-implemented copy in
# status-core would drift from the gate). Definitions-only lib (no
# top-level side effects); fail-soft on a missing, outdated or unreadable copy —
# the call site degrades to the red "missing" verdict, never to a
# false green (the xdg_open_real_exists probe's documented direction).
DEPLOY_LIB="$ST_CALL_DIR/../sh/deploy-lib.sh"
[ -f "$DEPLOY_LIB" ] && [ -r "$DEPLOY_LIB" ] || DEPLOY_LIB="$LIBDIR/sh/deploy-lib.sh"
if [ -f "$DEPLOY_LIB" ] && [ -r "$DEPLOY_LIB" ]; then
    # shellcheck disable=SC1090
    . "$DEPLOY_LIB"
fi

# Conf keys by single-key extraction, never a whole-file source (#967
# U7 + #973 A1, the seam close): the conf is root-written but
# hand-editable, and sourced bytes are SHELL — a $-expansion line
# aborted this set -u report whole (rc 2, the U7 shape), a metachar
# line executed as the invoking user, and a caller-exported key
# survived a conf that lacks it (opk status runs without sudo — the
# developer's exported env is present at every read). The pre-inits
# below are the not-stamped shape; the extraction overwrites each key
# with exactly what the conf stamps — a present-but-empty line
# collapses to not-stamped (empty extraction). DDEV_VERSION rides the
# same extraction: the ddev row's stamp fallback (status-core) reads
# it as a variable — the status-core header lists it among the
# globals this entry provides. Idiom mirror:
# sh/handover-core.sh _ho_getconf (last stamp wins, quotes stripped —
# the #786 class gate).
VERSION="0.0.0"
DEFAULT_USER=""
OPENCODE_USER="opencode"
OPENCODE_GROUP=""
CONTAINER_BACKEND=""
OPENCODE_DOCKER_HOST=""
OPENCODE_PODMAN_SOCKET=""
KIT_CHANNEL=""
DDEV_VERSION=""
_stc_get() { sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"; }
# -r joins -f (#946, the resolver class): a mode-000 conf takes the
# unreadable WARN arm and degrades to the defaults; the helper's
# 2>/dev/null serves the check→read race (a permission flip between
# the -r probe and the sed), not the mode-000 case.
if [ -f "$INSTALL_CONF" ] && [ -r "$INSTALL_CONF" ]; then
    _stc_v="$(_stc_get VERSION)"
    [ -n "$_stc_v" ] && VERSION="$_stc_v"
    _stc_v="$(_stc_get DEFAULT_USER)"
    [ -n "$_stc_v" ] && DEFAULT_USER="$_stc_v"
    _stc_v="$(_stc_get OPENCODE_USER)"
    [ -n "$_stc_v" ] && OPENCODE_USER="$_stc_v"
    _stc_v="$(_stc_get OPENCODE_GROUP)"
    [ -n "$_stc_v" ] && OPENCODE_GROUP="$_stc_v"
    _stc_v="$(_stc_get CONTAINER_BACKEND)"
    [ -n "$_stc_v" ] && CONTAINER_BACKEND="$_stc_v"
    _stc_v="$(_stc_get OPENCODE_DOCKER_HOST)"
    [ -n "$_stc_v" ] && OPENCODE_DOCKER_HOST="$_stc_v"
    _stc_v="$(_stc_get OPENCODE_PODMAN_SOCKET)"
    [ -n "$_stc_v" ] && OPENCODE_PODMAN_SOCKET="$_stc_v"
    _stc_v="$(_stc_get KIT_CHANNEL)"
    [ -n "$_stc_v" ] && KIT_CHANNEL="$_stc_v"
    _stc_v="$(_stc_get DDEV_VERSION)"
    [ -n "$_stc_v" ] && DDEV_VERSION="$_stc_v"
    unset _stc_v
elif [ -f "$INSTALL_CONF" ]; then
    ui_kv_warn "install.conf" "exists but is not readable for this user — rows \
degrade to defaults (fix: sudo opk update)"
fi
# Shape-gate the conf value (#243 e X1 mirror, pr-00263 a F2b): a
# shape-invalid value feeds id -gn and the report rows below — fall
# back to the canonical literal, loudly; sanitized WARN (a F9 class).
case "$OPENCODE_USER" in
    '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _ou_bad="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ou_bad') — falling back to 'opencode'" >&2
        OPENCODE_USER=opencode
        ;;
esac
# The DEFAULT_USER twin (#896 S3, the sourced-pipeline site — the
# un_developer_user_gate contract): a shape-invalid developer name has
# no canonical literal — it EMPTIES with a sanitized WARN and the
# report rows below degrade on their existing empty arms (the getent
# lookups render unknown, the owner compares skip on the empty name).
# An empty value (no conf line) matches none of the arms and falls
# through untouched — the normal shape.
case "$DEFAULT_USER" in
    *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _du_bad="$(printf '%s' "$DEFAULT_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid DEFAULT_USER value in install.conf ('$_du_bad') — developer rows degrade to unknown" >&2
        DEFAULT_USER=""
        ;;
esac
# The stamp prints SANITIZED (hand-edited conf bytes — the #842 class;
# the bin/opk banner sibling, #846 sweep / F23): every byte outside
# A-Za-z0-9_.- becomes '?' before ui_banner and the report rows render
# the stamp — a clean stamp shows as written.
VERSION="$(printf '%s' "$VERSION" | tr -c 'A-Za-z0-9_.-' '?')"
# The sharing group: the opencode user's own usergroup; prefer the live
# value. Shape gate first (#932 sweep, the OPENCODE_USER gate's twin
# above): a garbage-shaped conf group feeds the report rows below (the
# id -gn probe is fed by the gated user) — fall back to the canonical
# literal, sanitized WARN. An EMPTY
# value keeps its silent fallback arm (the absent-key shape, no WARN —
# only corruption warns).
case "$OPENCODE_GROUP" in
    *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _og_bad="$(printf '%s' "$OPENCODE_GROUP" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid OPENCODE_GROUP value in install.conf ('$_og_bad') — falling back to 'opencode'" >&2
        OPENCODE_GROUP=opencode
        ;;
esac
OPENCODE_GROUP="${OPENCODE_GROUP:-opencode}"
LIVE_GROUP="$(id -gn "$OPENCODE_USER" 2>/dev/null || true)"
[ -n "$LIVE_GROUP" ] && OPENCODE_GROUP="$LIVE_GROUP"

# installed = the wrapper is active (user + wrapper + library present)
installed=false
if id "$OPENCODE_USER" >/dev/null 2>&1 && [ -x "$LIBDIR/bin/opencode-as-opencode" ] &&
    [ -L /usr/local/bin/opencode ]; then
    installed=true
fi

ui_banner "$VERSION" "protection status"

if [ "$installed" = false ]; then
    if [ "$STATUS_SHORT" = true ]; then
        # Machine mode: one line, verdict in the exit code — "not
        # installed" is the loudest not-green state there is.
        echo "not installed — hardening NOT active (run 'opk status' for the full report)"
        exit 1
    fi
    ui_warn "Hardening NOT active."
    echo ""
    ui_info "Install it with:"
    ui_detail "curl -fsSL https://raw.githubusercontent.com/steffenmaechtel""\
/opencode-permissions-kit/stable/files/install.sh | sudo env KIT_BRANCH=stable bash"
    echo ""
    # Full mode keeps exit 0 here on purpose: status.sh is a diagnostic
    # that must not "fail" for reporting absence (the summary's exit
    # codes apply to installed reports; --short reports this state as 1).
    exit 0
fi

# --- section logic: sh/status-core.sh (issue #346, wave 1) ---------------------
# Every report section below lives in the sourced lib — checkout-first
# like ui.sh above (a checkout status.sh must render its own sections; an
# older deployed lib could predate a row). A deployed run resolves both
# candidates to the same path, so a missing lib is a broken kit (issue
# #165 class): loud error, no silent section drops.
STATUS_CORE="$ST_CALL_DIR/../sh/status-core.sh"
[ -f "$STATUS_CORE" ] && [ -r "$STATUS_CORE" ] || STATUS_CORE="$LIBDIR/sh/status-core.sh"
# Two-message precision (#946, the ui.sh block's shape): the elif names
# found-but-unreadable, the raw dash death would otherwise leak rc 2
# into the verdict contract.
if [ -f "$STATUS_CORE" ] && [ -r "$STATUS_CORE" ]; then
    # shellcheck disable=SC1090
    . "$STATUS_CORE"
elif [ -f "$STATUS_CORE" ]; then
    # printf '%s\n' with the whole line as one argument (#953): the raw
    # echo would have re-materialized backslash sequences in the operand;
    # the reassignment above narrows $STATUS_CORE to the deployed
    # constant, so the row is byte-identical defense in depth.
    printf '%s\n' "error: status-core.sh exists but is not readable for this user (expected \
$STATUS_CORE) — a damaged or half-deployed kit (fix: sudo opk update)" >&2
    exit 1
else
    echo "error: status-core.sh not found (expected $_libdir_show/sh/status-core.sh or next to status.sh in a checkout)" >&2
    exit 1
fi

# Pairing guard (#413, PR #412 round a S2) — LOAD-BEARING here: status
# is deliberately fail-soft (set -u only, no set -e; one failing probe
# must not kill the report), so an undefined call does NOT abort — it
# prints "not found", returns rc 127 and the report simply loses that
# section silently while the summary still prints. A version-skewed
# entry/lib pairing is a wiring error, not a probe failure: refuse
# loud, whole report, before any section renders (exit 1, the
# ui.sh-missing precedent above — a wiring abort is not a verdict and
# must not collide with the --short contract's probe codes). The guard
# therefore pins every function the paired core defines, sections AND
# the helpers the sections call internally (#452, the doctor precedent:
# a missing helper degraded rows silently behind a green summary, e.g.
# a missing _st_ddev_scan skipped whole scan verdicts). Functions from
# other sourced libs sit outside this guard by design — the core
# pairing is what is pinned here; the ui.sh surface is pinned by the
# used-set guard after the resolver above, the git-check row by its
# command -v call site (#456, closing the #455 a Q1 boundary). The
# list is kept equal to
# status-core.sh's function definitions (the test-suite completeness
# riders enforce both directions).
status_pairing_guard() {
    for _spg in status_section_core status_section_git_heal status_section_git_protection \
        status_section_advisories status_section_projects status_section_backend status_section_ddev \
        status_section_wsl2 status_section_root_equiv \
        status_section_leak_scan status_section_management \
        _opk_timeout_ok _st_ancestor_grants_x _st_dbdump_gap \
        _st_ddev_basic _st_ddev_db_dumps _st_ddev_mkcert_ca \
        _st_ddev_router_ports _st_ddev_scan _st_ddev_share_scan \
        _st_ddev_version _st_ddev_win_hosts _st_gh_free _st_progress_tee \
        _st_root_blocker status_groups_hits status_sock_agent_reachable \
        status_sudo_verdict status_win_interop_verdict _st_hookspath_read; do
        command -v "$_spg" >/dev/null 2>&1 || {
            # Display twin (the pairing-guard literal rows, #1076 pr 3 —
            # pointer to the ui.sh guard block's class comment).
            _spg_disp="$(printf '%s' "$_spg" | tr -d '\000-\037\177')"
            echo "error: function '$_spg_disp' missing from status-core.sh — version-skewed entry/lib""\
 pairing, refusing to run (fix: sudo opk update)" >&2
            return 1
        }
    done
}
status_pairing_guard || exit 1

# --- sections, in report order (output order is user-visible) -----------------
status_section_core
status_section_git_heal
status_section_git_protection
status_section_advisories
status_section_projects
status_section_backend
status_section_ddev
status_section_wsl2
status_section_root_equiv
status_section_leak_scan
status_section_management

# === Summary (issue #158) ========================================================
# One verdict line at the end: instead of scrolling the whole report, the
# eye (and cron) gets "All green" or the alert/warning tally. Severities
# are counted BY CALL in the semantic ui helpers (ui_kv_ok/ui_kv_warn/
# ui_kv_bad, ui_have/ui_atten/ui_miss, ui_warn/ui_error) — color bytes
# are empty under NO_COLOR/piping and could not be counted. The tally
# only sees MAIN-shell rows: the scans above feed their reporting loops
# from temp files for exactly that reason (a `cmd | while` pipeline
# bumps counters in a subshell, where they die). The counts snapshot
# BEFORE the verdict row prints, so the row itself never counts.
# NOT counted by design (0.0.48b W3): rows the caller cannot judge at
# their own privilege ("unknown — needs root") and optional-feature rows
# ("missing (optional …") — unknown ≠ finding, and a permanent warn for
# every unprivileged or HTTPS-less host would make green unattainable
# and the cron alert worthless. They stay visible as plain ui_kv rows.
# Exit code carries the verdict for callers and cron:
#   0 all green · 1 alert(s) · 2 warning(s) only · 64 usage error.
_st_alerts=$UI_ROWS_BAD
_st_warns=$UI_ROWS_WARN
_st_passes=$UI_ROWS_OK
if [ "$STATUS_SHORT" = true ]; then
    UI_SILENT=0
    _st_tail="— run 'opk status' for the full report"
else
    ui_section "Summary"
    _st_tail="— see the sections above"
fi
if [ "$_st_alerts" -gt 0 ]; then
    ui_kv_bad "result" "$_st_alerts alert(s), $_st_warns warning(s) $_st_tail"
    _st_rc=1
elif [ "$_st_warns" -gt 0 ]; then
    ui_kv_warn "result" "$_st_warns warning(s) $_st_tail"
    _st_rc=2
else
    ui_kv_ok "result" "All green — $_st_passes checks passed, no alerts, no warnings"
    _st_rc=0
fi
exit "$_st_rc"
