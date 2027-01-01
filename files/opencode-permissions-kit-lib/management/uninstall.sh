#!/bin/sh
# opencode permissions kit -- uninstall.sh
# Removes what install.sh deployed (a few documented leftovers stay
# behind — see docs/how-to/uninstall.md). Must be run as your default user with sudo.
#
# Options:
#   --yes        Skip all prompts, assume Yes
#   --dry-run    Show what would be removed without changing anything
#   --debug      Trace execution (set -x)
#
# Thin entry since issue #346 wave 4: arg parsing, helper-lib sourcing,
# guards and the closing summary stay here; the removal sections live in
# sh/uninstall-core.sh (sourced below, checkout-first with the deployed
# $LIBDIR fallback -- the update.sh resolver shape; see the lib header).

# Colors resolved to REAL bytes once at load (printf interprets \033 in
# the format string; a bare echo does not portably — dash yes, bash
# prints the literal). Off for NO_COLOR / non-tty, same rule as sh/ui.sh
# (0.0.39e C10/C12).
if [ -n "${NO_COLOR:-}" ] || [ ! -t 1 ]; then
    RED=''
    GREEN=''
    YELLOW=''
    NC=''
else
    RED=$(printf '\033[0;31m')
    GREEN=$(printf '\033[0;32m')
    YELLOW=$(printf '\033[0;33m')
    NC=$(printf '\033[0m')
fi

YES=false
DRY_RUN=false
DEBUG=false
for arg; do
    case "$arg" in
        --yes | -y) YES=true ;;
        --dry-run) DRY_RUN=true ;;
        --debug) DEBUG=true ;;
        # Unknown options die loudly (0.0.44a V7): a silent drop turned
        # `opk uninstall --dryrun --yes` (one missing hyphen) into a real
        # unprompted uninstall — the highest-blast-radius script in the
        # kit. Every sibling command already rejected unknowns.
        *)
            # Display twin (#1075 Tier A pr 2): refused operator argv — the
            # C0+DEL value idiom (faithful display), printf-side renderer
            # (#1083 a A1 backslash rationale).
            _uni_opt_show="$(printf '%s' "$arg" | tr -d '\000-\037\177')"
            printf '%s\n' "error: unknown option: $_uni_opt_show" >&2
            echo "usage: opk uninstall [--yes|-y] [--dry-run] [--debug]" >&2
            exit 1
            ;;
    esac
done

# === Audit log ===
# Best-effort shared logger (/var/log/opencode-permissions-kit/). Sourced
# before any removal so the final lines are written before the library and
# the log directory itself are deleted.
#
# Caller-dir anchor (#405; #433 hardening), placed before the first
# dirname-$0 lookup: a streamed stdin run (curl ... | sudo sh) has no
# real $0 — the lookups below would resolve a cwd-sibling lib and source
# it as root, unpinned. Pin stdin runs to the deployed library's
# management dir on the FLAT layout (review a B1: the repo-layout path
# does not exist deployed); checkout and installed runs keep their own
# dir — resolved through readlink like the pre-#405 UNINSTALL_CORE line
# (review a B1: the bare dirname lost symlink resolution). The stdin
# discriminator compares $0 against the interpreter's own argv[0]
# (#433: a planted cwd FILE named like the interpreter must not
# re-open the cwd trust; same discriminator at all six #405 anchors).
UN_CALL_DIR="$(dirname "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")")"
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
    UN_CALL_DIR="/usr/local/lib/opencode-permissions-kit/management"
fi
log() { :; }
for cand in "$UN_CALL_DIR/../sh/log.sh" \
    "/usr/local/lib/opencode-permissions-kit/sh/log.sh" "/usr/local/lib/opencode/log.sh"; do
    # -r joins -f (#946, the resolver class): a mode-000 candidate passed
    # existence and dash died raw at the source -- extending the
    # condition walks to the next candidate / the designed stub.
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done

# WSL browser bridge helper (issue #91): needed below to strip the kit
# section from /etc/wsl.conf before the library goes. Stub keeps older
# installs (no deployed helper yet) uninstallable — it FAILS (#211 a
# F27): the old silent no-op let the caller below claim "removed" over
# a removal that never ran.
browser_bridge_remove() { return 1; }
# CRLF-tolerant kit-content probes (#968 W12): the stubs stand only when
# no deployed library defines them (later sourced definition wins) — a
# stubbed probe reads as "no kit content", so the consent gate is skipped
# and the remove stub above fails loud instead of claiming a removal.
browser_bridge_carrier_present() { return 1; }
browser_bridge_legacy_present() { return 1; }
for cand in "$UN_CALL_DIR/../sh/wsl-browser-bridge.sh" \
    "/usr/local/lib/opencode-permissions-kit/sh/wsl-browser-bridge.sh"; do
    # -r joins -f (#946, the resolver class): a mode-000 candidate passed
    # existence and dash died raw at the source -- extending the
    # condition walks to the next candidate / the designed stub.
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done

# Agent-home link gates (review 0.0.39h F2, same class as the install/update
# gates): the plugin removal below acts THROUGH a linked parent (~/.config,
# ~/.config/opencode — agent-replaceable). The stub stands before the
# candidate loop, so a current staged-write.sh REDEFINES it (the later
# definition wins) — it stays standing only on a pre-0.0.39h or truncated
# deployed library — plus (round a D4) a present-but-unreadable one, the
# #946 resolver join's third standing case, same disclosed fail-open
# direction (uninstall stays maximally robust). That fail-open is
# deliberate and disclosed (#662 S1):
# it needs that legacy lib (the weeks-old alpha cohort, shrinking with
# every update) AND an agent-planted parent link to matter, and the ops
# behind the uninstall-side gate are a fixed-suffix rm -rf plus the
# KIT-OWNED tui-register.py run via python3 -I — cli.json is an
# agent-replaceable DATA operand, never executed (#249 guards the
# interpreter env) — no root exec of agent content. Fail-closed was
# considered and declined: it would hold REMOVAL hostage to a gate on
# exactly the installs most likely to need a clean way out (uninstall
# must stay maximally robust), unlike the install twin, which fails
# CLOSED because install.sh always runs fresh code.
# Cross-pointer (issue #1011, the 2026-12-20 adjudication): the update
# entry switched its twin stubs to the fail-closed idiom (install.sh's),
# while THIS entry's fail-open contract was examined and REAFFIRMED, not
# reversed — the deliberate split: no re-run loop exists on the removal
# path (the walker cannot come back while the kit is being torn down),
# and removal must not be held hostage on exactly the broken/old
# installs that most need a clean way out.
agent_home_sane() { return 0; }
# dev_home_sane (pr-00977 a Q2): the developer-side twin walker, the
# uninstall-side gate for the dev plugin-removal entry. Same pre-source
# stub shape and the same disclosed fail-open legacy contract as the
# agent stub above (missing-file direction = the pre-gate behavior;
# uninstall must stay maximally robust) — a current staged-write.sh
# REDEFINES it via the candidate loop below.
dev_home_sane() { return 0; }
for cand in "$UN_CALL_DIR/../sh/staged-write.sh" "/usr/local/lib/opencode-permissions-kit/sh/staged-write.sh"; do
    # -r joins -f (#946, the resolver class): a mode-000 candidate passed
    # existence and dash died raw at the source -- extending the
    # condition walks to the next candidate / the designed stub.
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done

trace() {
    [ "$DEBUG" = true ] && echo "[debug] $*" >&2
}

if [ "$DEBUG" = true ]; then
    set -x
fi

DEFAULT_USER=$(whoami)
OPENCODE_USER="opencode"
# Sharing group: filled from install.conf / the live value below.
OPENCODE_GROUP=""

echo ""
echo "  ${RED}opencode permissions kit -- UNINSTALL${NC}"
echo "  This removes what install.sh deployed; some documented leftovers"
echo "  stay behind ('What stays behind' in docs/how-to/uninstall.md)."
echo ""

trace "DEFAULT_USER=$DEFAULT_USER"
trace "stdin is tty: $([ -t 0 ] && echo yes || echo no)"
if (exec </dev/tty) 2>/dev/null; then
    trace "/dev/tty: readable"
else
    trace "/dev/tty: NOT readable"
fi

if [ "$DEFAULT_USER" = "root" ] || [ "$DEFAULT_USER" = "opencode" ]; then
    echo "${RED}Do not run as root or opencode. ""\
Run as your normal user WITHOUT the 'sudo' prefix (./uninstall.sh).${NC}"
    exit 1
fi

trace "checking sudo (-n true) ..."
if ! sudo -n true 2>/dev/null; then
    trace "no cached/passwordless sudo -> sudo -v"
    if ! sudo -v 2>&1; then
        echo "This script requires sudo. Run it as your normal user (no 'sudo' prefix);""\
 you will be asked for your password."
        exit 1
    fi
fi
trace "sudo OK"
if [ "$DRY_RUN" = true ]; then
    echo "${YELLOW}DRY RUN -- no changes will be made.${NC}"
    echo ""
fi

# --- phase logic: sh/uninstall-core.sh (issue #346, wave 4) -----------------------
# Every removal section below lives in the sourced lib -- checkout-first
# like update.sh's update-core.sh (a checkout uninstall.sh runs its own
# sections; an older deployed lib could predate one). A deployed run via
# `opk uninstall` resolves both candidates to the same path, so a missing
# lib is a broken kit (the #165 class): loud error, no silent section
# drops. Unlike install.sh's kit_source there IS a $LIBDIR fallback here
# -- uninstall.sh runs from the deployed tree, install.sh never does.
UNINSTALL_CORE="$UN_CALL_DIR/../sh/uninstall-core.sh"
[ -f "$UNINSTALL_CORE" ] && [ -r "$UNINSTALL_CORE" ] ||
    UNINSTALL_CORE="/usr/local/lib/opencode-permissions-kit/sh/uninstall-core.sh"
# Two-message precision (#946 round a C2, reachability narrowed by the
# round b J1 switch join): the elif fires when the RESOLVED core --
# after the walk-to-deployed above -- is found-but-unreadable; a
# mode-000 sibling with a readable deployed copy walks and proceeds
# (the pairing guard below refuses a missing-pinned-function skew). Pre-#946
# the same input died raw at the source (dash rc 2) mid-uninstall.
if [ -f "$UNINSTALL_CORE" ] && [ -r "$UNINSTALL_CORE" ]; then
    # shellcheck disable=SC1090
    . "$UNINSTALL_CORE"
elif [ -f "$UNINSTALL_CORE" ]; then
    # printf '%s\n' with the whole line as one argument (#953): the raw
    # echo would have re-materialized backslash sequences in the operand;
    # the reassignment above narrows $UNINSTALL_CORE to the deployed
    # constant, so the row is byte-identical defense in depth.
    printf '%s\n' "error: uninstall-core.sh exists but is not readable for this user \
(expected $UNINSTALL_CORE) — a damaged or half-deployed kit (fix: sudo opk update)" >&2
    exit 1
else
    echo "error: uninstall-core.sh not found (expected ../sh/uninstall-core.sh next to uninstall.sh or deployed)" >&2
    exit 1
fi

# Pairing guard (#413, PR #412 round a S2 — this entry is the finding's
# own example) — LOAD-BEARING here: uninstall is deliberately fail-soft
# (no set -e; a failing op must not kill the remaining removals), so an
# undefined call does NOT abort — it prints "not found", returns rc 127
# and the run CONTINUES, skipping that removal silently and still
# printing "Uninstall complete." at the end. A version-skewed entry/lib
# pairing is a wiring error, not an op failure: refuse loud, before the
# first prompt, exit 1. The guard pins every function the paired core
# defines — the sections the entry calls AND the helpers they call
# internally (#452, the doctor precedent: a helper-level skew skips
# removals silently behind a green "Uninstall complete.", e.g. a
# missing un_rc_q strands every op in the sections that drive it).
# Functions from other sourced libs sit outside this guard by design —
# the core pairing is what is pinned here; the cross-lib surface rides
# the entry's pre-source stub arms (log, browser_bridge_remove,
# agent_home_sane and dev_home_sane — the #455 a Q1 "already mitigated"
# surface, kept clean by its own rider, #456). prompt_yn
# rides the
# list for the same reason (it lives in the core and gates the consent
# the whole run hangs on). The list is kept equal to uninstall-core.sh's
# function definitions (the test-suite completeness riders enforce both
# directions).
un_pairing_guard() {
    for _npg in un_context_load prompt_yn un_sudoers_remove \
        un_wrapper_remove un_cli_remove un_xdg_open_remove \
        un_tui_plugins_remove un_wsl_bridge_remove un_git_heal_remove \
        un_git_protection_remove un_safe_directory_remove \
        un_library_remove \
        un_umask_remove un_user_remove un_projects_revert \
        un_config_dirs_remove un_audit_log_remove \
        _un_revert_chown _un_show run_q un_group_membership_remove \
        un_opencode_user_gate un_developer_user_gate un_rc_q un_link_owned \
        _un_gh_cfgread _un_gh_cfgunset _un_sd_as _un_getent_ok; do
        command -v "$_npg" >/dev/null 2>&1 || {
            # Display twin (#1076 pr 1 — the sudoers WARN comment in
            # sh/uninstall-core.sh): the refusal renders the pairing
            # list literal ($_npg) — vacuous-today, the defensive
            # C0+DEL scrub (assignment drift is the only hostile route).
            _npg_disp="$(printf '%s' "$_npg" | tr -d '\000-\037\177')"
            echo "error: function '$_npg_disp' missing from uninstall-core.sh — ""\
version-skewed entry/lib pairing, refusing to run" >&2
            return 1
        }
    done
}
un_pairing_guard || exit 1

# === Main ===
# The uninstall as a linear section list; everything above is bootstrap,
# helpers and the section-lib resolver (the definitions live in
# sh/uninstall-core.sh). Plain statements in the former top-level order
# -- user-visible output byte-identical (proven by dry-run execution;
# --debug xtrace legitimately adds the sourcing event and the section
# call lines — diagnostics, not output).
un_context_load

trace "first prompt ..."
ans=$(prompt_yn "Proceed with uninstall?" "n")
[ "$ans" != "y" ] && {
    echo "Aborted."
    exit 0
}
log "uninstall started (dry_run=$DRY_RUN)"
un_sudoers_remove
un_wrapper_remove
un_cli_remove
un_xdg_open_remove
un_tui_plugins_remove
un_wsl_bridge_remove
un_git_heal_remove
un_git_protection_remove
un_library_remove
un_umask_remove
# #924 U1: the agent's `safe.directory '*'` grant goes BEFORE the user
# section — while the account still exists, so the kept-user arms (the
# removal prompt declined, userdel failed) lose the kit-installed
# trust-every-repo setting with the rest of the kit; when userdel -r
# then deletes the home, the removal is simply moot.
un_safe_directory_remove
un_user_remove

echo ""
echo "--- Reverting project ownership + ACLs ---"
UNINSTALL_PROJECTS_CONF="/etc/opencode-permissions-kit/projects.conf"
if [ -f "$UNINSTALL_PROJECTS_CONF" ]; then
    un_projects_revert
fi

un_config_dirs_remove
un_audit_log_remove

echo ""
echo "  ${GREEN}Uninstall complete.${NC}"
echo ""
echo "  ${YELLOW}Manual cleanup remaining:${NC}"
echo "    - Backups in /var/backups/opencode-permissions-kit:"
echo "      install-* snapshots and update-* update backups are kit"
echo "      artifacts — safe to delete. The .agents-backup-* / .claude-backup-*"
echo "      copies this uninstall may have made hold your agent home's"
echo "      skills and resources (the only surviving copy after userdel)"
echo "      — check them before deleting. The ddev-migration-* directories"
echo "      hold your exported project databases (after the user/podman"
echo "      cleanup above they may be the only surviving copy) — import"
echo "      them before deleting."
echo "    - Shell RC files (~/.bashrc, ~/.zshrc, ~/.profile) still contain"
echo "      lines tagged '# opencode permissions kit' (PATH export,"
echo "      shell-warn.sh hook, ddev terminal hook). The two hooks carry"
echo "      a [ -f ... ] guard and silently skip when the library is gone."
echo "      The PATH export is guarded only where the kit itself wrote the"
echo "      line; a PATH line present before that install (older kit or"
echo "      your own) is unguarded — while it stands, a third-party"
echo "      /usr/local/bin/opencode keeps shadowing your own binary."
echo "      Find every candidate line with BOTH patterns:"
echo "        grep -n 'opencode permissions kit' ~/.bashrc ~/.zshrc ~/.profile"
echo "        grep -n 'export PATH=\"/usr/local/bin:\$PATH\"' ~/.bashrc ~/.zshrc ~/.profile"
echo "      then delete the kit's tagged lines and any unguarded kit-era"
echo "      PATH export (keep PATH lines you added yourself on purpose)."
echo "    - Default-user opencode config at"
echo "      ~/.config/opencode/opencode.jsonc (and any opencode.jsonc_BAK_*)"
echo "      is left untouched — delete it manually if you no longer use opencode."
echo "    - TUI mode display leftovers (all harmless without the kit):"
echo "      /home/$OPENCODE_USER/.config/opencode/tui.json (registers the kit"
echo "      plugin; opencode skips it when the plugin file is gone),"
echo "      ~/.config/opencode/tui.json + ~/.config/opencode/themes/"
echo "      opencode-danger.json (red bypass theme for your user)."
echo "    - Windows hosts file: entries added by 'opk ddev-hosts-add'"
echo "      (C:\\Windows\\System32\\drivers\\etc\\hosts) keep resolving"
echo "      project domains to 127.0.0.1 — remove them manually if you"
echo "      no longer need them (project domains under *.ddev.site were"
echo "      never added)."
echo "    - The git-protection storage directory (the GITDIR_STORAGE"
echo "      path, e.g. /var/www/gitdirs) is left in place even after a"
echo "      successful revert — delete it manually if you no longer"
echo "      want it (empty once every project was reverted)."
echo ""
# Session hint (issue #73): the running shell still carries kit leftovers
# a fresh session drops by itself — the ddev() function from the rc hook
# (its sudoers helper is gone now, every call would error), the PATH/umask
# additions from the removed profile script, and the sharing-group
# membership (gpasswd -d above only takes effect on the next login).
echo "  ${YELLOW}Restart your terminal (or log in again) — the current session${NC}"
echo "  ${YELLOW}still carries the kit's ddev shell function (now pointing at a${NC}"
echo "  ${YELLOW}deleted helper), its PATH/umask additions and the old group${NC}"
echo "  ${YELLOW}membership; a fresh session starts clean.${NC}"
echo ""
