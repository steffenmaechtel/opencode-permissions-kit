#!/bin/sh
# opencode permissions kit -- config.sh
# Change settings AFTER install.sh has been run. Re-runs without re-asking
# the install-time questions. Reads /etc/opencode-permissions-kit/install.conf for context.
#
# What it can do:
#   - List / add / remove project roots in /etc/opencode-permissions-kit/projects.conf
#   - Toggle .git/config hardening for the opencode user (SOFT-only)
#   - Refresh the group baseline (re-apply chgrp/setgid/default ACLs)
#   - Re-run the ddev handover for one project (fresh-clone EPERM repair)
#   - Switch the container backend (docker-rootless / podman-rootless)
#
# Run as your default (non-root) user with sudo privileges:
#   ./config.sh                       # interactive menu
#   ./config.sh projects list
#   ./config.sh projects add /var/www/vhosts/foo
#   ./config.sh projects remove /var/www/vhosts/foo
#   ./config.sh git-config on|off|status
#   ./config.sh container-backend docker-rootless|podman-rootless|status
#   ./config.sh refresh
#   ./config.sh handover /var/www/vhosts/foo
#   ./config.sh ddev-settings on|off|status
#
# Options:
#   --yes   Skip confirmations, assume Yes
# -u/pipefail rationale: see install.sh (review 0.0.39a C2).
set -eu
(set -o pipefail) 2>/dev/null && set -o pipefail || true

# Scratch cleanup (review 0.0.39e C3): same contract as install.sh /
# update.sh — temp artifacts die on any exit path. The mktemps here live
# in function locals (sudoers render, conf rewrites), so they register
# in a registry the trap empties; a Ctrl-C must never leak the rendered
# sudoers tempfile.
_TMP_REGISTRY=""
# Newline-separated registry (#479 a F8, the install.sh twin): a TMPDIR
# containing whitespace must not word-split an entry at cleanup — each
# entry leaves as ONE quoted operand. A newline inside a path stays an
# accepted residual, like install.sh: no mktemp template produces one.
_tmp_track() {
    _TMP_REGISTRY="${_TMP_REGISTRY}${1}
"
}
cleanup() {
    if [ -n "${_TMP_REGISTRY:-}" ]; then
        printf '%s' "$_TMP_REGISTRY" | while IFS= read -r _cl_e; do
            if [ -n "$_cl_e" ]; then rm -f "$_cl_e" || true; fi
        done
    fi
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

# The readlink fallback (#437 a B1) keeps a degraded readlink from
# resolving the dir to the invoking cwd. Two degraded shapes (#437 c
# E1, measured): a $0 through a broken INTERMEDIATE component fails
# LOUD via the cd under set -e (deliberate, #437 b D2); a dangling
# FINAL symlink -- readlink -f refuses to resolve it -- degrades
# silently to the LINK'S OWN dir, still not the cwd. Both are
# strictly narrower than the old spelling's silent cwd trust.
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")")" && pwd)"
# Stdin-run anchor (#405; #433 hardening): a streamed config.sh
# (curl ... | sudo sh) has no real $0 — the derivation above resolves
# against the invoking cwd and the checkout-first lookups below would
# source cwd-sibling files as root, unpinned. Pin stdin runs to the
# deployed library; checkout and installed runs keep their own
# derivation. The stdin discriminator compares $0 against the
# interpreter's own argv[0] (#433: a planted cwd FILE named like the
# interpreter must not re-open the cwd trust; same discriminator at
# all six #405 anchors).
_opk_stdin=false
# The || fallback keeps the no-/proc arm of the discriminator reachable:
# under bash+pipefail an unreadable /proc/$$/cmdline fails the tr member
# and errexit would kill the entry before the elif below (#479 a F1).
_opk_argv0="$(tr '\0' '\n' 2>/dev/null </proc/$$/cmdline | head -n 1)" || _opk_argv0=""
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
    SCRIPT_DIR="/usr/local/lib/opencode-permissions-kit/management"
fi
LIBDIR="/usr/local/lib/opencode-permissions-kit"
# Display twin (#1076 pr 3, the ledger's $LIBDIR rows — M3): the die
# rows below render the A4 charset strip of the path-shaped kit constant
# (vacuous-today — hardcoded two lines up; family uniformity, "vacuous
# even" per the update-core :1316 commissioned form). ui_error/die
# render printf-family. The raw-degrade fallback keeps a tr-missing host
# from aborting config.sh un-named AT SOURCE under set -eu (the S2
# class — this file's twin runs top-level; #1097 b B2). Raw $LIBDIR
# stays every resolver operand.
_libdir_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')" || _libdir_disp="$LIBDIR"

# === Shared UI helpers ===
# Checkout copy first, then the deployed library; a plain fallback keeps
# config.sh working on an install whose library predates ui.sh.
UI_LIB=""
for _cand in "$SCRIPT_DIR/../sh/ui.sh" "$LIBDIR/sh/ui.sh"; do
    # -r joins -f (#946 round a C1): this entry's own header sanctions the
    # non-root direct call, so the executor is the developer -- a mode-000
    # candidate passed existence and dash died raw at the source; the join
    # walks to the next candidate / the designed inline stubs.
    if [ -f "$_cand" ] && [ -r "$_cand" ]; then
        UI_LIB="$_cand"
        break
    fi
done
if [ -n "$UI_LIB" ]; then
    . "$UI_LIB"
else
    # Every row with an interpolated operand renders through printf '%s\n'
    # with the whole line as ONE argument (#953, the bin/opk fallback
    # twin): dash echo re-materializes backslash sequences in the
    # operand — the #925 D7 class — printf never interprets it. The
    # constant prefixes stay verbatim (no label normalization here); the
    # bare echo spacers are constant text; ui_kv keeps its two-argument
    # %-14s format (already printf — equally safe, differently shaped).
    # Channels mirror sh/ui.sh (#978): every severity renders on stdout
    # like the renderer it stands in for. The old ui_error >&2 was a
    # fossil of the pre-restyle `die() { echo … >&2; exit 1; }` it
    # replaced (5912827f) — the channel was copied from the replaced
    # code, never checked against the renderer (config.sh/update.sh/
    # bin/opk aligned in one sweep).
    ui_info() { printf '%s\n' "  info     $1"; }
    ui_success() { printf '%s\n' "  success  $1"; }
    ui_warn() { printf '%s\n' "  warn     $1"; }
    ui_error() { printf '%s\n' "  error     $1"; }
    ui_detail() { printf '%s\n' "     $1"; }
    ui_section() {
        echo ""
        printf '%s\n' "  --- $1 ---"
        echo ""
    }
    ui_banner() {
        echo ""
        printf '%s\n' "  opencode permissions kit  v${1:-}"
        echo ""
    }
    ui_kv() { printf '  %-14s %s\n' "$1" "$2"; }
    # 0.0.45c C9: the body also calls ui_have/ui_atten (projects list)
    # and ui_confirm/ui_menu/ui_ask (interactive flows) — without these
    # stubs a ui.sh-less config.sh died rc 127 ("ui_have: not found")
    # at the first list. Output stubs print plain; the prompt stubs
    # fail loudly with a hint instead (a library this old cannot read
    # a tty) — non-interactive paths keep working.
    ui_have() { printf '%s\n' "  ok       $1  $2"; }
    ui_atten() { printf '%s\n' "  warn     $1  $2"; }
    _ui_no_prompt() {
        echo "error: this prompt needs sh/ui.sh — library too old, re-deploy with 'sudo opk update'" >&2
        return 1
    }
    ui_confirm() { _ui_no_prompt; }
    ui_menu() { _ui_no_prompt; }
    ui_ask() { _ui_no_prompt; }
    UI_GREEN=''
    UI_RED=''
    UI_YELLOW=''
    UI_CYAN=''
    UI_BLUE=''
    UI_NC=''
fi

# UI used-set guard (#456): the fallback above covers a ui.sh that is
# missing ENTIRELY (a library predating ui.sh — old installs stay
# configurable); a PRESENT-but-older ui.sh is the residual gap: the
# fallback never fires, and a bare ui_kv/ui_menu call rc-127s mid-run.
# That is a wiring error, not an old install: refuse loud, before the
# first prompt or row (exit 1). The list is every ui function config.sh
# calls (the test-suite riders enforce both directions); the fallback
# stub block above must stay complete for it (its own rider).
config_ui_pairing_guard() {
    for _cup in ui_info ui_success ui_warn ui_error ui_detail \
        ui_section ui_banner ui_have ui_atten ui_kv \
        ui_ask ui_confirm ui_menu; do
        command -v "$_cup" >/dev/null 2>&1 || {
            # Display twin (#1076 pr 3, the pairing-guard literal rows —
            # the status.sh guard block's class): C0+DEL, echo byte-safe
            # (function names are kit literals, vacuous-today).
            _cup_disp="$(printf '%s' "$_cup" | tr -d '\000-\037\177')"
            echo "error: function '$_cup_disp' missing from ui.sh — version-skewed (older or truncated), refusing to run" >&2
            return 1
        }
    done
}
config_ui_pairing_guard || exit 1

PROJECTS_CONF="/etc/opencode-permissions-kit/projects.conf"

# === Audit log ===
# Best-effort shared logger (/var/log/opencode-permissions-kit/). Works from
# both a repo checkout and the installed library.
log() { :; }
for cand in "$SCRIPT_DIR/../sh/log.sh" "$LIBDIR/sh/log.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done

# install.conf (canonical path since 0.0.10). OPK_INSTALL_CONF overrides
# the path for tests (the bin/opk / doctor.sh seam convention; #1172 U3,
# the pr-01165 round-1 seam gap).
INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"

# Conf keys by single-key extraction, never a whole-file source (#967
# U7 + #973 A2, the seam close): the conf is root-written but
# hand-editable, and sourced bytes are SHELL — a $-expansion line
# aborted this set -eu command whole (rc 2, the U7 shape), a metachar
# line executed as the invoking user, and a caller-exported key
# survived a conf that lacks it. The pre-inits below are the
# not-stamped shape; the extraction assigns each key what the conf
# stamps — an absent or empty line leaves the pre-init standing.
# Idiom mirror: sh/handover-core.sh _ho_getconf (last stamp wins,
# quotes stripped — the #786 class gate).
DEFAULT_USER=""
OPENCODE_USER="opencode"
OPENCODE_GROUP="opencode"
VERSION=""
CONTAINER_BACKEND=""
OPENCODE_DOCKER_HOST=""
OPENCODE_PODMAN_SOCKET=""
_cfg_get() { sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"; }
# -r joins -f (#946 round a C1, the sibling-loop shape): a mode-000 conf
# takes the unreadable WARN arm and the defaults below apply; the
# helper's 2>/dev/null serves the check→read race (a permission flip
# between the -r probe and the sed), not the mode-000 case.
if [ -f "$INSTALL_CONF" ] && [ -r "$INSTALL_CONF" ]; then
    _cfg_v="$(_cfg_get VERSION)"
    [ -n "$_cfg_v" ] && VERSION="$_cfg_v"
    _cfg_v="$(_cfg_get DEFAULT_USER)"
    [ -n "$_cfg_v" ] && DEFAULT_USER="$_cfg_v"
    _cfg_v="$(_cfg_get OPENCODE_USER)"
    [ -n "$_cfg_v" ] && OPENCODE_USER="$_cfg_v"
    _cfg_v="$(_cfg_get OPENCODE_GROUP)"
    [ -n "$_cfg_v" ] && OPENCODE_GROUP="$_cfg_v"
    _cfg_v="$(_cfg_get CONTAINER_BACKEND)"
    [ -n "$_cfg_v" ] && CONTAINER_BACKEND="$_cfg_v"
    _cfg_v="$(_cfg_get OPENCODE_DOCKER_HOST)"
    [ -n "$_cfg_v" ] && OPENCODE_DOCKER_HOST="$_cfg_v"
    _cfg_v="$(_cfg_get OPENCODE_PODMAN_SOCKET)"
    [ -n "$_cfg_v" ] && OPENCODE_PODMAN_SOCKET="$_cfg_v"
    unset _cfg_v
elif [ -f "$INSTALL_CONF" ]; then
    ui_warn "install.conf exists but is not readable for this user — falling back to defaults"
fi
# The stamp prints SANITIZED (hand-edited conf bytes — the #842 class;
# the bin/opk banner sibling, #846 sweep / F23): every byte outside
# A-Za-z0-9_.- becomes '?' before ui_banner and the report rows render
# the stamp — a clean stamp shows as written.
VERSION="$(printf '%s' "${VERSION:-}" | tr -c 'A-Za-z0-9_.-' '?')"
DEFAULT_USER="${DEFAULT_USER:-${SUDO_USER:-$(whoami)}}"
# Shape-gate the conf value (#243 e X1 mirror, pr-00263 a F2b): the
# conf is root-owned but hand-editable; a shape-invalid value silently
# defangs the agent-home refusal in project_path_sane and feeds the
# fs-baseline/ddev-handover argv below — fall back to the canonical
# literal, loudly. The WARN echoes a sanitized form (pr-00263 a F9
# class: a raw corrupted value can forge transcript lines).
case "$OPENCODE_USER" in
    '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _ou_bad="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ou_bad') — falling back to 'opencode'" >&2
        OPENCODE_USER=opencode
        ;;
esac
# The DEFAULT_USER twin (#896 S3 sibling, the sourced-pipeline site —
# the un_developer_user_gate contract): a shape-invalid developer name
# has no canonical literal — it EMPTIES with a sanitized WARN. The
# downstream consumers then take their designed empty arms: the sudoers
# re-deploy refuses the empty value loud; the ddev handover arms skip
# WITHOUT their own row (ddev_handover_project_back's empty-dev arm is
# a quiet rc 0 by design — the WARN here is the announcement,
# pr-00900 a Q4).
case "$DEFAULT_USER" in
    *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _du_bad="$(printf '%s' "$DEFAULT_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid DEFAULT_USER value in install.conf ('$_du_bad') — developer-addressed steps will skip" >&2
        DEFAULT_USER=""
        ;;
esac
# Sharing group: the opencode user's own usergroup; prefer the live value
# over any stale conf entry. Shape gate first (#932 sweep, the
# OPENCODE_USER gate's twin above): a garbage-shaped conf group feeds
# the fs-baseline/ddev-handover argv below when the live probe cannot
# override — fall back to the canonical literal, sanitized WARN. An
# EMPTY value keeps its silent fallback arm (the absent-key shape, no
# WARN — only corruption warns).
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

YES=false
ACTION=""
SUB=""
TARGETS=""
# (#370 a D5): set by the arg loop when ONE argument destined for
# TARGETS carries whitespace -- consumed by the usage gate below.
_TGT_SPACED=0

# die() is defined BEFORE the parse-time usage gates below: the gates
# call it at parse time, and bin/opk execs this entry as a fresh sh
# process -- with the definition after the gates, every refusal exited
# rc 127 with the shell's bare "die: not found" instead of the designed
# refusal row + exit 1 (#1170). ui_error is guaranteed here: the ui.sh
# source or its fallback stubs loaded above, and config_ui_pairing_guard
# ran before this point.
die() {
    ui_error "$*"
    exit 1
}

for arg; do
    case "$arg" in
        --yes | -y) YES=true ;;
        projects | git-config | refresh | status | container-backend | handover | ddev-settings)
            [ -z "$ACTION" ] && ACTION="$arg" && continue
            [ "$ACTION" = "projects" ] && SUB="$arg" && continue
            # `status` doubles as a read-only SUB once an action is set
            # (the dispatch's usage strings name it; e2e pins
            # `config git-config status`): consume it, not TARGETS
            # (#211 a F11). Only when SUB is still empty (#211 b W20):
            # consuming it over an already-set SUB silently swapped the
            # action — `git-config off status` rendered the status view
            # with the toggle not applied; the token now dies at the
            # usage gate below instead.
            [ "$arg" = "status" ] && [ -z "$SUB" ] && SUB="status" && continue
            TARGETS="$TARGETS $arg"
            case "$arg" in
                *[[:space:]]*) _TGT_SPACED=1 ;;
            esac
            ;;
        on | off)
            [ "$ACTION" = "git-config" ] && SUB="$arg"
            [ "$ACTION" = "ddev-settings" ] && SUB="$arg"
            ;;
        docker-rootless | podman-rootless)
            [ "$ACTION" = "container-backend" ] && SUB="$arg"
            ;;
        list | add | remove)
            [ "$ACTION" = "projects" ] && SUB="$arg" && continue
            ;;
        *)
            TARGETS="$TARGETS $arg"
            case "$arg" in
                *[[:space:]]*) _TGT_SPACED=1 ;;
            esac
            ;;
    esac
done
TARGETS="${TARGETS# }"

# Unknown or misplaced tokens are a usage error, not silence (#211 a
# F11): junk fell into TARGETS and was ignored with rc 0 for every
# action that takes no positionals — `config git-config ON` rendered
# the status view as if nothing was wrong, a third usage contract next
# to uninstall.sh's and status.sh's loud rejections. projects add/remove
# legitimately carries path TARGETS.
case "$ACTION" in
    # projects add/remove and handover carry path targets (the header
    # documents `config.sh handover <path>`).
    handover)
        # (#370 a D5): TARGETS is space-joined and every consumer
        # word-splits it -- a single argument carrying whitespace
        # fragmented into phantom paths (unreachable add/handover
        # operands, a confusing double "not found" on remove). The
        # flag comes from the arg loop above; refuse loudly here.
        # (round a A3): the refusal names the real limitation -- no
        # argument spelling can express a spaced path through config.sh,
        # but opk handover carries paths as single arguments and can.
        # (round a A4): the gate covers the CLI parse only -- the
        # interactive menu (cases 1/2 below) still feeds ui_ask's
        # space-separated answer into TARGETS and word-splits it, by
        # design: the menu's question text says "space-separated", the
        # user is present to see the fragment skips, and no project
        # root may carry whitespace anyway (the registry writer's
        # path-sane gate refuses it at write).
        if [ "${_TGT_SPACED:-0}" = 1 ]; then
            die "path arguments must not contain whitespace — a spaced path is not ""\
expressible through config.sh; use: opk handover <me|opencode> \"<path>\""
        fi
        ;;
    projects)
        case "$SUB" in
            add | remove)
                if [ "${_TGT_SPACED:-0}" = 1 ]; then
                    die "path arguments must not contain whitespace — spaced paths ""\
are not supported as project roots (the registry refuses them too)"
                fi
                ;;
            *)
                # (#370 a D4): `projects list` takes no path targets --
                # junk after it was silently ignored with rc 0 (the
                # #211 a F11 gate exempted the whole projects action).
                if [ -n "$TARGETS" ]; then
                    die "unknown or misplaced argument(s):$TARGETS — run 'opk config' for the menu"
                fi
                ;;
        esac
        ;;
    *) # if/fi, not a bare `&& die` tail (0.0.41f C1): the empty-TARGETS
        # case would exit 1 under set -e and abort config for every
        # legitimate no-argument invocation.
        if [ -n "$TARGETS" ]; then
            die "unknown or misplaced argument(s):$TARGETS — run 'opk config' for the menu"
        fi
        ;;
esac
# --- #211 a F11 gate end ---

banner() {
    ui_banner "${VERSION:-}" "config — change settings"
}

confirm() {
    # Convention: agent/conventions.md — default capital in the hint,
    # Enter accepts it, y/yes/n/no case-insensitive. ui_confirm handles all
    # of that; this wrapper only adds the --yes shortcut.
    [ "$YES" = true ] && return 0
    ui_confirm "$1" "n"
}

need_install() {
    if [ ! -f "$INSTALL_CONF" ]; then
        die "Not installed yet. Run install.sh first."
    fi
    [ -d "$LIBDIR" ] || die "Library missing at $_libdir_disp. Run install.sh first."
}

# --- projects ----------------------------------------------------------------

# Shared ddev handover helpers (.ddev + settings dirs -> opencode user).
# Prefer the copy alongside this config.sh (repo checkout), then the
# installed library — same lookup order as everywhere else.
_handover=""
for cand in "$SCRIPT_DIR/../sh/ddev-handover.sh" "$LIBDIR/sh/ddev-handover.sh"; do
    # -r joins -f (#946 round a C1, the sibling-loop shape).
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        _handover="$cand"
        # Worker lib path (#479 a F12, the install.sh twin): the scan
        # worker re-sources the copy THIS run sourced.
        OPK_DDEV_HANDOVER_LIB="$cand"
        export OPK_DDEV_HANDOVER_LIB
        break
    fi
done
# Fallback stubs for a damaged/partially deployed library (missing
# ddev-handover.sh): the MUTATING helper fails loud like the write
# helpers below (#211 a F2) — a silent no-op let projects add / refresh
# / handover print success ("setgid, default-acl", "baseline refreshed")
# over a baseline that never ran. (a D2: the stamp stubs are gone with
# their callers — config.sh no longer stamps, ddev_handover_root owns
# the completed-pass stamp itself.)
[ -n "$_handover" ] || ddev_handover_root() {
    echo "error: ddev_handover_root unavailable (ddev-handover.sh missing or unreadable)" >&2
    return 1
}
# Deliberate mix note (pr-01110 d D5, evidence corrected pr-01110 e Q1):
# the two load-flag guards nearby (ddev_handover_root,
# ddev_devowned_enabled) are correct as-is — both functions are as old
# as the shipped lib itself (defined since the file entered its current
# path, 72d474af), so a present-but-old deployed lib still defines
# them; only late-added functions need the availability spelling (the
# C7 class below).
# Availability-guarded (pr-01110 c C7, the B9 class): the function
# postdates its lib file — a load-flag guard lets a present-but-old
# deployed ddev-handover.sh rc-127 the call site.
command -v ddev_rootless_bindmounts >/dev/null 2>&1 || ddev_rootless_bindmounts() {
    echo "error: ddev_rootless_bindmounts unavailable (ddev-handover.sh missing or unreadable)" >&2
    # rc 2 = the caller's "could not set" arm: the backend switch warns
    # with the manual fix instead of reporting an unevaluated gate as
    # success.
    return 2
}
# (#370 a D3R): the mode probe needs its stub too -- its only call
# site sits in an if-condition (ddev_settings_status), where a MISSING
# function reads as false: stderr carried "ddev_devowned_enabled: not
# found" and `ddev-settings status` FALSE-reported "off" with rc 0.
# die, not return 1: the condition context swallows the rc and would
# print the wrong verdict row again.
[ -n "$_handover" ] || ddev_devowned_enabled() {
    echo "error: ddev_devowned_enabled unavailable (ddev-handover.sh missing or \
unreadable) -- cannot report ddev-settings" >&2
    exit 1
}

# Shared group-baseline helper with live progress (issue #14). Same
# lookup order as ddev-handover.sh above.
for cand in "$SCRIPT_DIR/../sh/fs-baseline.sh" "$LIBDIR/sh/fs-baseline.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done
command -v fs_baseline_root >/dev/null 2>&1 || fs_baseline_root() {
    echo "error: fs_baseline_root unavailable (fs-baseline.sh missing or unreadable)" >&2
    return 1
}

# Shared symlink-safe privileged write helper (review 0.0.39g S1):
# git_config_apply writes into the AGENT-owned ~/.config/opencode — root
# cp/chown must never follow a planted symlink there. Same lookup order
# as ddev-handover.sh above.
for cand in "$SCRIPT_DIR/../sh/staged-write.sh" "$LIBDIR/sh/staged-write.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done
command -v staged_write >/dev/null 2>&1 ||
    staged_write() {
        echo "error: staged_write unavailable (staged-write.sh missing or unreadable)" >&2
        return 1
    }

# Shared sudoers pipeline (render + visudo validation + install): one
# implementation for install.sh, config.sh and update.sh. Same lookup
# order as staged-write.sh above.
for cand in "$SCRIPT_DIR/../sh/sudoers-deploy.sh" "$LIBDIR/sh/sudoers-deploy.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done
command -v sudoers_deploy >/dev/null 2>&1 ||
    sudoers_deploy() {
        echo "error: sudoers_deploy unavailable (sudoers-deploy.sh missing or unreadable)" >&2
        return 1
    }

# Shared agent-config template render (the SECURE_GIT sed pair): one
# implementation for config.sh's git-config toggle and install.sh's
# _oc_install_agent_config. Same lookup order as staged-write.sh.
for cand in "$SCRIPT_DIR/../sh/render-agent-config.sh" "$LIBDIR/sh/render-agent-config.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done
command -v agent_config_render >/dev/null 2>&1 ||
    agent_config_render() {
        echo "error: agent_config_render unavailable (render-agent-config.sh missing or unreadable)" >&2
        return 1
    }

# Shared project-root policy gate (issue #216): bounds the group
# baseline that projects add/remove and handover run below — one
# implementation with install.sh (the old verbatim duplicate; see
# sh/path-sane.sh for the deploy-order evaluation). Same lookup order
# as staged-write.sh above; the fallback stub is the same stderr+rc-1
# shape, but for THIS gate rc 1 is the safe direction — callers read
# it as "refuse", so a damaged library can never widen into allow
# (#338 a Q2).
for cand in "$SCRIPT_DIR/../sh/path-sane.sh" "$LIBDIR/sh/path-sane.sh"; do
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done
command -v project_path_sane >/dev/null 2>&1 ||
    project_path_sane() {
        echo "error: project_path_sane unavailable (path-sane.sh missing or unreadable) — refusing every project path" >&2
        return 1
    }
# PROJECT_TILDE_HOME setup, ONE implementation with install.sh (issue
# #340, the #216 sibling — this block used to exist near-identically in
# both entry scripts). Fail-safe stub for a damaged library: the
# variable is not a gate, and the project_path_sane stub above keeps
# the gate fail-closed on its own.
command -v path_sane_tilde_home >/dev/null 2>&1 ||
    path_sane_tilde_home() { PROJECT_TILDE_HOME="$HOME"; }
path_sane_tilde_home

projects_list() {
    ui_info "Project roots ($PROJECTS_CONF):"
    if [ ! -f "$PROJECTS_CONF" ] || [ ! -s "$PROJECTS_CONF" ]; then
        ui_detail "(none configured)"
        return
    fi
    num=0
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        # Comment line (#660 M6, the status reader's idiom): an annotated
        # conf is not an error — the old reader counted a false "missing"
        # atten row per comment.
        case "$line" in '#'*) continue ;; esac
        num=$((num + 1))
        # Render strip (issue #1012 a A8, the #846 idiom): the list row
        # prints the conf line stripped; the raw line stays the [ -d ]
        # operand.
        _pl_show="$(printf '%s' "$line" | tr -d '\000-\037\177')"
        if [ -d "$line" ]; then
            ui_have "[$num] $_pl_show" ""
        else
            ui_atten "[$num] $_pl_show" "missing"
        fi
    done <"$PROJECTS_CONF"
    # if (not [ ] &&): a false short-circuit as the function's LAST
    # statement would make projects_list return 1 and kill the script
    # under set -e whenever roots ARE configured (fix-wave review).
    if [ "$num" -eq 0 ]; then ui_detail "(none configured)"; fi
    return 0
}

# Glob-character gate over TARGETS (#1051): every path consumer below
# word-splits TARGETS in an unquoted for loop — the split runs BEFORE
# project_path_sane can refuse a value, so a token carrying glob
# characters (* ? [) is PATHNAME-EXPANDED against the current directory
# first: `projects add 'x/proj?'` with a sibling x/projA present would
# register x/projA (and remove/handover would act on the match, the
# handover consumer writing to the matched tree). Refuse the whole list
# BEFORE the split — a metacharacter path cannot be expressed through
# the word-split TARGETS plumbing, the same limit the parse-time
# whitespace gate enforces (#370 a D5). The die also fires for menu
# input (cases 1/2 feed ui_ask answers into the same functions) and
# closes the config UI with the refusal row — accepted: the input is
# unusable as typed and the message says why. The row renders the
# sanitized copy (the complement form, the pr-01066 a A4 idiom); raw
# TARGETS stays the gate's operand.
_targets_glob_gate() {
    case "$TARGETS" in
        *[\*\?\[]*)
            _tgg_show="$(printf '%s' "$TARGETS" | tr -c 'A-Za-z0-9_./-' '?')"
            die "path arguments must not contain glob characters (* ? [): $_tgg_show" \
                "— such a path expands against the current directory before the validity gate can refuse it"
            ;;
    esac
}

projects_add() {
    [ -z "$TARGETS" ] && die "Usage: config.sh projects add <path...>"
    _targets_glob_gate
    sudo mkdir -p "$(dirname "$PROJECTS_CONF")"
    for p in $TARGETS; do
        if ! project_path_sane "$p"; then
            # Render strip (pr-01066 a A4, issue #1067, the pr-00263 a F9
            # complement form): the refusal row shows the same sanitized
            # copy path-sane's own line printed — the raw refused argv
            # never reaches the terminal from this row. Raw $p stays the
            # gate's operand.
            _pa_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_error "'$_pa_show' is not a valid project root (system path, symlink, whole home,\
 or malformed form) — refusing to add it."
            continue
        fi
        p="${_PP_NORM:-$p}"
        if _p_abs=$(cd "$p" 2>/dev/null && pwd); then p="$_p_abs"; fi
        if ! [ -d "$p" ]; then
            ui_warn "skip $p (not a directory)"
            continue
        fi
        # Symlinked root gate (issue #245): the writer check above
        # refuses links; this is the immediately-before-acting recheck
        # (L5 — the cd+pwd normalization keeps the logical spelling, it
        # does not resolve the link). A link root would get a silent
        # no-op baseline/handover under the success lines below.
        if [ -L "$p" ]; then
            ui_warn "skip $p (symlink — register the target directory instead)"
            continue
        fi
        # Below the gates the root travels as its PHYSICAL resolution
        # (issue #1168): cd + pwd -P — the canonicalization the git heal
        # hook applies to a relative gitdir result (the how-to Limits
        # residual names the absolute-gitdir worktree arm) — so a root
        # registered through a symlinked parent (/vol/www/x with /vol/www
        # a link to /var/www) is stored as /var/www/x and matches the
        # hook fast path and the heal's realpath re-check; the handover
        # stamp (the root rides the compared record in ddev-handover.sh)
        # agrees with the conf spelling the update/refresh passes use.
        # $p above stayed the typed spelling the gates judged — the
        # symlinked-ROOT refusal above is untouched. Degrade on a failed
        # resolution keeps the typed spelling: the pre-#1168 shape (a
        # conf line that can miss the hooks) beats a dead registration.
        _p_typed="$p"
        if _p_phys=$(cd "$p" 2>/dev/null && pwd -P); then p="$_p_phys"; fi
        # Form gate on the RESOLVED spelling (issue #1168 round a S1):
        # the typed gates judged the typed path only — a symlinked
        # parent can resolve into whitespace, glob, control or backslash
        # bytes the typed path never carried. Refuse named BEFORE the
        # append: a spaced conf line aborts the baseline belt under set
        # -e after the registration, then skips forever at the dup
        # probe; a backslash would be escape-interpreted by dash's echo
        # at the append itself (round b b-M1). The row renders the
        # sanitized copy (the A4 complement idiom); the raw resolved
        # string stays the gate's operand.
        case "$p" in
            *[[:space:]]* | *[\*\?\[]*)
                _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_warn "skip $_pf_show (its resolved path carries whitespace or glob""\
 characters — register a spelling whose target path is clean)"
                continue
                ;;
        esac
        if printf '%s' "$p" | LC_ALL=C grep -q "$(printf '[[:cntrl:]]')" ||
            printf '%s' "$p" | LC_ALL=C grep -qF '\'; then
            _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "skip $_pf_show (its resolved path carries control characters""\
 or a backslash — register a spelling whose target path is clean)"
            continue
        fi
        # Resolved-spelling re-judge (issue #1214, the pr-01219 fold —
        # the writer side of the resolved-spelling screening family):
        # the typed gates judged the typed path, but the physical
        # resolution above follows symlinked PARENTS — an aliased
        # parent can resolve into a system-path blocklist, agent-home,
        # kit-surface or whole-home spelling the typed arms never saw
        # (/vol/www/proj with /vol/www -> /etc passes every typed gate,
        # records /etc/proj, and fs_baseline_root runs chgrp -R +
        # setfacl -R as root over the blocklisted subtree — the kit's
        # maximum-blast-radius act). project_path_sane carries all four
        # arms (incl. the whole-home resolved legs) — judge the
        # RESOLVED spelling through the same gate, named, BEFORE the
        # append. The row stays SELF-CONTAINED: at this call site the
        # arms that can still fire are the blocklist and agent-home
        # arms (both refuse silently — #1290 a M3) and the echoing
        # kit-surface/whole-home arms; path-sane's other arms are
        # unreachable behind the typed gates and the resolved-form
        # gates above. A "see the refusal above" pointer would name a
        # row that never printed for exactly this wave's lead example.
        if ! project_path_sane "$p"; then
            _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "skip $_pf_show (its resolved path fails the registration gates""\
 — system path, agent home, kit surface, or whole home)"
            continue
        fi
        # Three-way gate + observed append (#902 sweep, the D5/D4 shapes):
        # grep rc >= 2 must not route like a clean no-match into the append
        # (a duplicate registration), and a failing tee is named instead of
        # dying un-named under set -eu — the root is NOT registered then,
        # so baseline/handover/success are skipped for it.
        _pa_probe_rc=0
        grep -qxF -e "$p" -e "$_p_typed" "$PROJECTS_CONF" 2>/dev/null || _pa_probe_rc=$?
        if [ -f "$PROJECTS_CONF" ] && [ "$_pa_probe_rc" -eq 0 ]; then
            ui_detail "exists: $p"
            continue
        elif [ "$_pa_probe_rc" -eq 1 ] ||
            { [ "$_pa_probe_rc" -eq 2 ] && [ ! -f "$PROJECTS_CONF" ]; }; then
            # Mode contract (#501, #508 a A3): same umask-dependent shape
            # as the other projects.conf writes — a MISSING file is
            # CREATED here by tee -a at 0666&~umask (0644 under root's
            # usual 022), fail-closed; no explicit chmod by design.
            # (#902 a A1 restored the bootstrap: rc 2 with no file is the
            # first-registration path, not a dead probe.)
            if echo "$p" | sudo tee -a "$PROJECTS_CONF" >/dev/null; then
                log "project registered in projects.conf: $p"
            else
                ui_warn "could not register $p in projects.conf (write failed) — baseline and handover skipped"
                log "rc projects.conf append FAILED for $p"
                continue
            fi
        else
            # rc 2 on an EXISTING conf = unreadable (ownership-skewed) —
            # appending blind could duplicate an entry beside an unread
            # one; skip named (#902 a A1 split the two rc-2 shapes).
            ui_warn "could not probe projects.conf for $p (grep rc=$_pa_probe_rc) — root NOT registered"
            log "rc projects.conf probe FAILED (grep rc=$_pa_probe_rc)"
            continue
        fi
        # Apply the group baseline so the developer/agent share files
        # immediately — shared helper with live per-pass progress
        # (issue #14), .git included (issue #17). The agent user enables
        # the exact per-ancestor traversal probe (0750 developer homes).
        fs_baseline_root "$p" "$OPENCODE_GROUP" "$OPENCODE_USER"
        # ddev handover (.ddev + the app-type's settings dirs at any depth):
        # ddev always runs as $OPENCODE_USER and chmods these paths
        # unconditionally — they must belong to it or `ddev start` fails
        # with "operation not permitted". The registered path may be a
        # parent of several projects.
        ddev_handover_root "$p" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"
        ui_success "added $p (group=$OPENCODE_GROUP, setgid, default-acl)"
        log "project added: $p"
    done
}

projects_remove() {
    [ -z "$TARGETS" ] && die "Usage: config.sh projects remove <path...>"
    _targets_glob_gate
    # Planted-directory gate (#1043, the #1035 W2 twin's shape): mv with
    # a DIRECTORY at the conf name relocates the staged file INSIDE it,
    # rc 0 — the flip "succeeds" with no conf at the name, the failure
    # arm never fires (and the -f probe below would claim "nothing to
    # remove" on the same plant). Refuse loud before any read or staging
    # (the gate->op window is the accepted house shape); the probe rides
    # the write's authority (sudo — the #164 rule).
    if sudo test -d "$PROJECTS_CONF"; then
        die "cannot rewrite $PROJECTS_CONF (it is a directory) — projects.conf left unchanged"
    fi
    [ -f "$PROJECTS_CONF" ] || {
        echo "No projects.conf — nothing to remove."
        return
    }
    # The keep-read's stderr side file (issue #1048, one per run — the
    # read redirect truncates it per iteration): a mktemp failure
    # refuses the whole run — without the side file the rc-1
    # classification below cannot tell the designed empty-match arm
    # from a sudo failure, and proceeding would reopen the masquerade
    # window.
    _pr_err=$(mktemp) || die "mktemp failed (is \$TMPDIR writable?) — projects.conf entries NOT removed"
    _tmp_track "$_pr_err"
    # The sentinel proves the read's redirect-open: the open truncates
    # the seeded file iff it succeeds, so at rc 1 an INTACT sentinel is
    # an unopened read — a denied redirect-open (the seeded file left
    # in place, bash-as-sh rc 1 — #1148 b D1) cannot masquerade as the
    # designed empty match. The seed rides EVERY read — it is re-seeded
    # inside the loop immediately before each read it vouches for
    # (#1148 c H1/F1: a per-run seed is consumed by the first successful
    # open, reopening the masquerade from iteration 2 on).
    _pr_sentinel='opk-projects-err-sentinel'
    for p in $TARGETS; do
        if _p_abs=$(cd "$p" 2>/dev/null && pwd); then p="$_p_abs"; fi
        # Match spelling (issue #1168): conf lines carry the physical
        # resolution since the writer fix — probe and rewrite BOTH
        # spellings, so a post-fix line matches through any alias of a
        # symlinked parent and a pre-fix (or hand-edited) logical line
        # stays removable through the spelling it was registered with.
        # $p stays the typed spelling for the display rows.
        _p_rec="$p"
        if _p_rec_phys=$(cd "$p" 2>/dev/null && pwd -P); then _p_rec="$_p_rec_phys"; fi
        # Render strip (issue #1071 M1, the pr-01066 a A4 twin idiom): the
        # remove path never runs project_path_sane — TARGETS is raw argv,
        # so every display row below renders the complement-form sanitized
        # copy (byte-identical with path-sane.sh's _pp_san). Raw $p and
        # _p_rec stay the match/rewrite operands: the cd probes, the
        # dual-spelling conf match, the -v rewrite. The log arm is the
        # log() channel scrub's (#1076 pr 1). The complement form also
        # '?'-masks benign bytes in
        # ACCEPTED values (non-ASCII, mid-path ~) — deliberate: the idiom's
        # uniform shape; the raw operand keeps every removal exact.
        _pr_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
        if ! grep -qxF -e "$_p_rec" -e "$p" "$PROJECTS_CONF"; then
            ui_warn "not found: $_pr_show"
            continue
        fi
        if ! confirm "Remove '$_pr_show' from projects.conf?"; then
            ui_detail "skip $_pr_show"
            continue
        fi
        # Per-flip re-probe (#1045 a S1): the entry gate is stale by the
        # time an interactive confirm returns — this loop's gate->flip
        # window is human-scale, unlike the twins' microsecond one (each
        # twin flips once per run). Re-check the operand immediately
        # before acting: a directory planted inside the window would
        # absorb the staged file at the flip, rc 0, success row.
        if sudo test -d "$PROJECTS_CONF"; then
            die "cannot rewrite $PROJECTS_CONF (it is a directory) — '$_pr_show' NOT removed"
        fi
        # grep -v rc 1 here is TWO-VALUED (issue #1048): the designed
        # empty-match arm (removing the LAST registered project,
        # 0.0.39g C3) vs a sudo FAILURE rc 1 (auth expiry, or an
        # asymmetric sudoers fragment refusing grep for the caller) —
        # indistinguishable by rc alone, and the benign-empty staging
        # branch below would flip an EMPTY file over projects.conf —
        # every registration wiped, rc 0, a success row naming the
        # target. The split rides the stderr side-file idiom
        # (fs-baseline.sh's scan shape): grep writes NO stderr at rc 1
        # and sudo writes a diagnostic on every failure, so rc 1 with
        # an EMPTY side file is the designed arm while rc 1 with output
        # dies BEFORE the staging temp is mv'd over projects.conf.
        # A FAILED redirect-open lands rc 1 under bash-as-sh (dash lands
        # rc 2, caught by the arm above) — the sentinel seeded above
        # discriminates the open's outcome: an INTACT sentinel at rc 1
        # is an unopened read (#1148 b D1), a MISSING file is a
        # post-open deletion (#1148 a S3); only an EXISTING,
        # sentinel-free EMPTY side file is the designed arm. Class
        # sweep (#1148 b B1/D3 correction — verified per site): the
        # find-scan consumers treat ANY nonzero rc as failure
        # (fs-baseline.sh, status-core's hooks scan, doctor-core's
        # hooks scan); status-core's git-protection enumeration and
        # doctor-core's check-ignore classify rc 1 as designed
        # (pre-existing same-shape, deferred work order); the
        # install.conf twins discard stderr with 2>/dev/null
        # (unwrapped) and the projects.conf twin is a tee-writer
        # without a grep. Accepted residual: a host whose
        # sudo emits a benign warning
        # ("unable to resolve host") gets a named refusal on the
        # designed arm, the chatter visible in the row — recoverable;
        # the opposite error class is the silent empty flip. rc 2 stays
        # the REAL read error arm (review 0.0.39h F4): the old
        # `{ grep -v || true; } | tee` guard masked it into an empty
        # rewrite that clobbered the file. The rc is captured OUTSIDE
        # the write pipeline — dash has no pipefail, an `|| rc=$?` on
        # the pipeline would only ever see tee's 0. The staging temp is
        # registered in the scratch registry.
        # Per-process suffix (0.0.42e C5 / 0.0.44a V11 / #502): the
        # fixed name let two concurrent `opk config projects remove`
        # runs clobber each other's staging file — the two sibling
        # rewrites in this file got `.opk-new.$$` in 0.0.42e C5, the
        # install/update-side twins in 0.0.42f C1 (the "three siblings
        # in 0.0.42e" figure this block long carried was wrong —
        # #508 a A2). V11 gave this site its `.$$` but kept a `.tmp`
        # stem while its comment claimed the sibling match — #502
        # aligned the stem for real.
        # Mode contract (#501): no explicit chmod — projects.conf's
        # final mode is umask-dependent (0644 root:root under root's
        # usual 022) and deliberately fail-closed: a stricter root
        # umask only tightens the file, never loosens it — an explicit
        # chmod 0644 would re-loosen a 0600 written under umask 077.
        # The install-side twin (install-core.sh) writes the same way.
        # Per-iteration sentinel seed (#1148 c H1/F1): the seed precedes
        # the open it vouches for — a denied open at ANY iteration
        # refuses here, named, before the classification can see an
        # ambiguous side-file state.
        printf '%s' "$_pr_sentinel" >"$_pr_err" ||
            die "cannot seed the stderr side file — the read cannot be classified safely, '$_pr_show' NOT removed"
        _pr_rc=0
        _pr_out=$(sudo grep -vxF -e "$_p_rec" -e "$p" "$PROJECTS_CONF" 2>"$_pr_err") || _pr_rc=$?
        [ "$_pr_rc" -le 1 ] || die "cannot rewrite $PROJECTS_CONF (grep rc $_pr_rc) — '$_pr_show' NOT removed"
        if [ "$_pr_rc" -eq 1 ]; then
            if [ -s "$_pr_err" ]; then
                if [ "$(cat "$_pr_err" 2>/dev/null)" = "$_pr_sentinel" ]; then
                    die "cannot rewrite $PROJECTS_CONF (rc 1 with the side file unopened —" \
                        "refusing the ambiguous empty match) — '$_pr_show' NOT removed"
                fi
                _pr_err_show="$(tail -1 "$_pr_err" | tr -d '\000-\037\177')" || _pr_err_show=""
                die "cannot rewrite $PROJECTS_CONF (rc 1 with error output: $_pr_err_show) — '$_pr_show' NOT removed"
            fi
            [ -f "$_pr_err" ] ||
                die "cannot rewrite $PROJECTS_CONF (rc 1 with the side file missing —" \
                    "refusing the ambiguous empty match) — '$_pr_show' NOT removed"
        fi
        _pr_tmp="$PROJECTS_CONF.opk-new.$$"
        _tmp_track "$_pr_tmp"
        # Observed staging (#902 sweep): a failing tee/mv died un-named
        # under set -eu — abort named, the live file left untouched.
        if [ -n "$_pr_out" ]; then
            printf '%s\n' "$_pr_out" | sudo tee "$_pr_tmp" >/dev/null ||
                die "projects.conf staging failed — file left unchanged"
        else
            sudo tee "$_pr_tmp" >/dev/null </dev/null ||
                die "projects.conf staging failed — file left unchanged"
        fi
        sudo mv "$_pr_tmp" "$PROJECTS_CONF" ||
            die "projects.conf flip failed — file left unchanged"
        ui_success "removed $_pr_show"
        log "project removed: $p"
    done
}

# --- git-config toggle (SOFT-only) ---------------------------------------------

git_config_file() {
    # /home/$OPENCODE_USER, never the literal agent name (0.0.44a V16):
    # a hand-edited conf with a custom agent user must find the real
    # config — same class the sibling sites fixed (F15/W2).
    for f in "/home/${OPENCODE_USER:-opencode}/.config/opencode/opencode.jsonc" \
        "/home/${OPENCODE_USER:-opencode}/.config/opencode/opencode.json"; do
        [ -f "$f" ] && {
            echo "$f"
            return
        }
    done
    echo ""
}

git_config_status() {
    f="$(git_config_file)"
    [ -z "$f" ] && {
        echo "No opencode config installed for $OPENCODE_USER."
        return
    }
    # ON  = .git/config deny rule is active (uncommented) in the config
    # OFF = rule absent or still a //SECURE_GIT comment
    # Wording (issue #205): the ON/OFF prefix stays — it mirrors the
    # on|off subcommands — but the effect is spelled out with the same
    # phrases `opk status` uses (issue #158), so both outputs agree.
    if grep -qE '^[[:space:]]*"\.git/config"' "$f" 2>/dev/null; then
        ui_kv "git-config" "ON — protected (soft-only — agent tools blocked)" "$UI_GREEN"
        ui_detail "$f"
    elif grep -q '//SECURE_GIT' "$f" 2>/dev/null; then
        ui_kv "git-config" "OFF — access allowed (agent tools may edit git config)"
        ui_detail "$f (markers present, rules inactive)"
    else
        ui_kv "git-config" "OFF — access allowed (agent tools may edit git config)"
        ui_detail "$f"
    fi
    ui_detail "plain commits/pushes only read .git/config — the exceptions (push -u tracking write,"
    ui_detail "repo-scope git config, submodule add) are the .git heal's documented costs"
}

git_config_apply() {
    # Re-renders the bundled opencode.jsonc template with or without SECURE_GIT
    enable="$1"
    target="/home/${OPENCODE_USER:-opencode}/.config/opencode/opencode.jsonc"

    # Find the template: bundled alongside this script, or in the repo, or in the lib dir
    template=""
    for cand in "$SCRIPT_DIR/../templates/opencode.jsonc" "$LIBDIR/templates/opencode.jsonc"; do
        if [ -f "$cand" ]; then
            template="$cand"
            break
        fi
    done
    [ -n "$template" ] || die "Template missing: tried $SCRIPT_DIR/../templates/opencode.jsonc""\
, $_libdir_disp/templates/opencode.jsonc"

    # Chain gate (review 0.0.39h F2): staged_write secures the destination
    # NAME only — a replaced PARENT (~/.config or ~/.config/opencode,
    # agent-replaceable after any completed install) passes `sudo mkdir -p`
    # silently and would redirect the writes below into the link target.
    # The requested toggle was NOT applied — die loudly (user-managed link;
    # the kit never follows links in the agent home). Missing lib gets its
    # own diagnosis (#211 a F24): a 127 from an absent staged-write.sh
    # used to misattribute a broken kit to "a parent is a symlink".
    if ! command -v agent_home_sane >/dev/null 2>&1; then
        die "kit file sh/staged-write.sh missing — cannot check $target (run: sudo opk update)"
    fi
    if ! agent_home_sane "$OPENCODE_USER" "$(dirname "$target")"; then
        die "a parent of $target is a symlink — git-config $enable NOT applied (user-managed link)"
    fi

    # Back up an existing agent config before the template overwrite — same
    # data-safety as the install path. Without this, a customized
    # opencode.jsonc would be destroyed by a plain on/off toggle.
    # Both writes go through staged_write (review 0.0.39g S1): the target
    # dir is agent-owned, a pre-planted symlink at the config or backup
    # name is never followed by root cp/chown — mv replaces the link
    # itself. The READ side is gated too (issue #1167, the mkcert
    # source-gate's backup twin): the chain gate above walks the PARENTS
    # only, while the leaf sits in the agent's own home
    # (agent-replaceable after any completed install — no whole-home
    # opt-in needed), and `sudo test -f` follows a standing leaf link:
    # staged_write's staging cp would read through it as root and land
    # the link target's bytes in a 664 agent-readable backup — cross-UID
    # disclosure, no race needed. Refuse the read, keep the write: skip
    # the backup loudly and let the toggle proceed — a link to a FILE is
    # replaced by the deploy (mv, the link target's content survives it —
    # only the link is lost, so no recovery copy is needed); a link to a
    # DIRECTORY refuses the deploy too (staged_write's [ -d ] destination
    # guard follows it), so the toggle is not applied — loud, fail-closed,
    # the link stays as it was.
    backup=""
    if sudo test -L "$target"; then
        ui_warn "existing agent config $target is a symlink — backup skipped (user-managed link;""\
 the kit never reads through it)."
        log "git-config backup skipped: $target is a symlink (user-managed)"
    elif sudo test -f "$target"; then
        backup="${target}.bak-$(date +%Y%m%d-%H%M%S)"
        staged_write 664 "$OPENCODE_USER:$OPENCODE_GROUP" "$target" "$backup"
    fi

    # 0.0.39h F8: render the FINAL content (template + the SECURE_GIT
    # edit) on a scratch copy and deploy with ONE staged_write — the old
    # sudo sed -i follow-up was a SECOND privileged write on the
    # agent-owned destination; a link swapped between the two would
    # disclose a root-readable file into the agent config. The render
    # itself is the shared agent_config_render helper.
    # Named-cause mktemp guard (#431, the #429 B4 class beyond the
    # update scope): config.sh runs set -eu — a raw mktemp failure
    # (dead TMPDIR, full /tmp) used to abort the whole `opk config`
    # run with only mktemp's own diagnostic, after the backup above
    # was already written. Die names the interrupted toggle in the
    # family wording.
    _gca_tmp=$(mktemp) || die "mktemp failed (is \$TMPDIR writable?) — git-config $enable NOT applied"
    _tmp_track "$_gca_tmp"
    if ! agent_config_render "$template" "$_gca_tmp" "$enable"; then
        rm -f "$_gca_tmp" || true
        die "cannot render the agent config template (git-config $enable)"
    fi
    # Explicit rc propagation (#371 A4R, the install-core
    # _oc_install_agent_config twin — maintainer-commissioned sweep
    # adoption): the trailing rm must not mask staged_write's exit
    # status for a future tested-context caller; today's bare calls
    # abort under set -e either way, but the temp is cleaned on the
    # failure leg now too. Success falls through to the toggle's rows.
    if staged_write 664 "$OPENCODE_USER:$OPENCODE_GROUP" "$_gca_tmp" "$target"; then
        rm -f "$_gca_tmp" || true
    else
        _gca_rc=$?
        rm -f "$_gca_tmp" || true
        return "$_gca_rc"
    fi

    if [ "$enable" = "on" ]; then
        ui_kv "git-config" "ON — protected (soft-only — agent tools blocked)" "$UI_GREEN"
    else
        ui_kv "git-config" "OFF — access allowed (agent tools may edit git config)"
    fi
    ui_detail "$target"
    log "git-config hardening set to $enable ($target)"
    if [ -n "$backup" ]; then
        ui_detail "previous config backed up: $backup"
        ui_warn "existing config was overwritten from template. Restart opencode to pick up changes."
    else
        ui_warn "config was rendered from template. Restart opencode to pick up changes."
    fi
}

# --- container backend ----------------------------------------------------------

container_backend_status() {
    local backend="${CONTAINER_BACKEND:-}"
    if [ -z "$backend" ]; then
        ui_kv "backend" "none configured" "$UI_RED"
        ui_detail "re-run install.sh to configure a rootless backend:"
        ui_detail "sudo bash files/install.sh --container-backend docker-rootless"
        return
    fi
    # Render strip (issue #992 U5, the #846 idiom): the conf-derived
    # backend value prints stripped in every row; the case below keeps
    # the raw value as its compare operand.
    local backend_show
    backend_show="$(printf '%s' "$backend" | tr -d '\000-\037\177')"
    ui_kv "backend" "$backend_show"
    case "$backend" in
        docker-rootless)
            if [ -n "${OPENCODE_DOCKER_HOST:-}" ]; then
                local sock="$OPENCODE_DOCKER_HOST" sp="${OPENCODE_DOCKER_HOST#unix://}"
                # Render strip (issue #992 U5, the #846 idiom): the conf-derived
                # socket value prints stripped in every verdict row; the raw
                # value stays the [ -S ] probe operand below.
                local sock_show
                sock_show="$(printf '%s' "$sock" | tr -d '\000-\037\177')"
                # The unknown arm (the status-core twin, #841): the
                # socket's parent exists but is not traversable by the
                # caller — the state is UNKNOWN, not broken (a red
                # "NOT reachable" would claim a downed daemon the probe
                # never observed). Via `opk config` the entry auto-sudos
                # to root and traverses restricted parents (narrow
                # residual); the header's documented direct non-root
                # mode makes the arm load-bearing there (the 700
                # runtime-parent case).
                if [ -S "$sp" ]; then
                    ui_kv "socket" "reachable — $sock_show" "$UI_GREEN"
                elif [ -d "$(dirname "$sp")" ] && [ ! -x "$(dirname "$sp")" ]; then
                    ui_kv "socket" "unknown — parent dir not traversable"
                else
                    ui_kv "socket" "NOT reachable — $sock_show" "$UI_RED"
                fi
            else
                ui_kv "socket" "not configured" "$UI_YELLOW"
            fi
            ;;
        podman-rootless)
            if [ -n "${OPENCODE_PODMAN_SOCKET:-}" ]; then
                local sp="${OPENCODE_PODMAN_SOCKET#unix://}"
                # Render strip (issue #992 U5, the #846 idiom): the conf-derived
                # socket value prints stripped in every verdict row; the raw
                # value stays the [ -S ] probe operand below.
                local sock_show
                sock_show="$(printf '%s' "${OPENCODE_PODMAN_SOCKET:-}" | tr -d '\000-\037\177')"
                if [ -S "$sp" ]; then
                    ui_kv "socket" "reachable — $sock_show" "$UI_GREEN"
                elif [ -d "$(dirname "$sp")" ] && [ ! -x "$(dirname "$sp")" ]; then
                    ui_kv "socket" "unknown — parent dir not traversable"
                else
                    ui_kv "socket" "NOT reachable — $sock_show" "$UI_RED"
                fi
            elif command -v podman >/dev/null 2>&1; then
                ui_kv "podman CLI" "installed" "$UI_GREEN"
            else
                ui_kv "podman CLI" "NOT installed" "$UI_RED"
            fi
            ;;
        *)
            ui_kv "backend" "unknown '$backend_show' — re-run install.sh with a rootless backend" "$UI_YELLOW"
            ;;
    esac
}

# Re-render the sudoers. The soft-only template needs only the DEFAULT_USER
# substitution (no backend/ddev-mode conditionals anymore); the pipeline
# (charset gate, visudo validation before anything is deployed, install
# mode 440, sudoers.d link, legacy-name cleanup) is the shared
# sudoers_deploy helper.
render_sudoers() {
    local template=""
    for cand in "$LIBDIR/templates/sudoers.template" "$SCRIPT_DIR/../templates/sudoers.template"; do
        if [ -f "$cand" ]; then
            template="$cand"
            break
        fi
    done
    [ -n "$template" ] || die "sudoers.template not found."
    sudoers_deploy "$template" "$DEFAULT_USER" ||
        die "sudoers re-deploy failed — nothing was re-deployed (user '$DEFAULT_USER')."
    ui_success "sudoers re-rendered + validated"
    log "sudoers re-rendered"
}

# Update install.conf: rewrite the backend keys while preserving everything else.
update_install_conf_backend() {
    local backend="$1" docker_host="$2" podman_socket="$3"
    # Planted-directory gate (#1043, the update-core twin's shape): mv -f
    # with a DIRECTORY at the conf name relocates the staged file INSIDE
    # it, rc 0 — the flip "succeeds" with no conf at the name, the
    # failure arm never fires. Refuse loud before the keep-read and any
    # staging (the gate->op window is the accepted house shape); the
    # probe rides the write's authority (sudo — the #164 rule).
    if sudo test -d "$INSTALL_CONF"; then
        die "cannot rewrite $INSTALL_CONF (it is a directory) — install.conf left unchanged"
    fi
    # rc-narrowed guard (review 0.0.39h F4 — the old `|| true` masked a
    # real read error into a conf keeping only the re-stamped keys) +
    # atomic deploy (0.0.39h F6): render the sibling temp BESIDE the
    # target and mv it in — a truncate-in-place `sudo cp` leaves a
    # partial install.conf on a mid-write crash. rc captured outside the
    # pipeline (dash has no pipefail). rc 1 here is the unambiguous
    # designed no-match arm (issue #1048 family note): this grep is
    # unprivileged and unwrapped — a sudo-wrapped consumer of this
    # contract must split rc 1 by a stderr side file (grep writes none
    # at rc 1, a sudo failure always does; projects_remove does).
    _ucb_rc=0
    _ucb_keep=$(grep -v -e '^CONTAINER_BACKEND=' -e '^OPENCODE_DOCKER_HOST=' -e '^OPENCODE_PODMAN_SOCKET=' \
        "$INSTALL_CONF" 2>/dev/null) || _ucb_rc=$?
    [ "$_ucb_rc" -le 1 ] || die "cannot read $INSTALL_CONF (grep rc $_ucb_rc) — backend not switched"
    # The backend-key write arms are charset-gated like the install twin's
    # stamp arms (#932 round a S1+W2): docker_host comes from provisioner
    # output, podman_socket round-trips quote-strip-only from the existing
    # conf — consumers source this file as root, and an odd byte on a write
    # arm lands in every later sourcing. EMPTY stays the designed no-key
    # arm (a backend flip legitimately clears a key); a shape-invalid value
    # refuses the switch loud — install.conf is left unchanged (the die).
    case "$docker_host" in
        *[!A-Za-z0-9._:/-]*)
            die "refusing to write install.conf — OPENCODE_DOCKER_HOST has an invalid value"
            ;;
    esac
    case "$podman_socket" in
        *[!A-Za-z0-9._:/-]*)
            die "refusing to write install.conf — OPENCODE_PODMAN_SOCKET has an invalid value"
            ;;
    esac
    # Unique per-process temp (0.0.42e C5): the fixed `.opk-new` sibling
    # let two concurrent `opk config` runs clobber each other's staging
    # file mid-write. Root-created by the sudo tee below — mktemp would
    # fail here (the conf dir is root-only-writable). $$ separates
    # processes; within one process the temps are consumed sequentially.
    _ucb_tmp="$INSTALL_CONF.opk-new.$$"
    _tmp_track "$_ucb_tmp"
    {
        if [ -n "$_ucb_keep" ]; then printf '%s\n' "$_ucb_keep"; fi
        echo "CONTAINER_BACKEND=$backend"
        # if (not [ ] &&): a false short-circuit inside the braced group
        # would fail the group's pipeline under set -e/pipefail and kill
        # the script mid-rewrite (docker_host is empty on podman backends)
        if [ -n "$docker_host" ]; then echo "OPENCODE_DOCKER_HOST=$docker_host"; fi
        if [ -n "$podman_socket" ]; then echo "OPENCODE_PODMAN_SOCKET=$podman_socket"; fi
        # Stable merge, no sort -u (#965 S7 — the update-core twin): the
        # old sort reordered the whole hand-editable conf, destroying the
        # comment structure among the keys; readers take the LAST
        # occurrence of a key (tail -1 at the sed readers, last assignment
        # wins in the sourcing readers), so the keep-order never carried
        # semantics. Keep-lines stay in the operator's order, the owned
        # keys append once each.
    } | sudo tee "$_ucb_tmp" >/dev/null ||
        die "cannot stage the install.conf rewrite — $INSTALL_CONF left unchanged"
    sudo chmod 644 "$_ucb_tmp" ||
        die "cannot harden the staged install.conf — $INSTALL_CONF left unchanged"
    sudo mv -f "$_ucb_tmp" "$INSTALL_CONF" ||
        die "cannot flip the staged install.conf into place — $INSTALL_CONF left unchanged"
}

container_backend_apply() {
    local new_backend="$1"
    # Prefer the setup script alongside this config.sh (repo checkout), then
    # fall back to the installed library. This ensures the repo version is used
    # when running from a checkout — important during development / testing.
    local setup_script=""
    for cand in "$SCRIPT_DIR/../bin/setup-container-backend" "$LIBDIR/bin/setup-container-backend"; do
        if [ -f "$cand" ]; then
            setup_script="$cand"
            break
        fi
    done
    [ -n "$setup_script" ] || die "setup-container-backend not found."

    local prev="${CONTAINER_BACKEND:-none}"
    ui_info "switching container backend: $prev -> $new_backend"

    if ! confirm "Provision '$new_backend' for $OPENCODE_USER?"; then
        ui_detail "aborted."
        return 1
    fi

    # Provision the new backend.
    local docker_host="" podman_socket=""
    # Preserve a hand-configured podman docker-CLI socket (#211 a F10):
    # install.sh keeps this key across re-installs (it never writes it
    # itself — setup-container-backend:313), but the switch used to
    # grep-drop it silently: update_install_conf_backend below removes
    # all three backend keys and re-adds only what it is handed. Carry
    # the pre-existing value over when switching TO podman-rootless.
    if [ "$new_backend" = "podman-rootless" ] && [ -f "$INSTALL_CONF" ]; then
        podman_socket=$(sed -n 's/^OPENCODE_PODMAN_SOCKET=//p' "$INSTALL_CONF" \
            2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
    fi
    local setup_out
    setup_out=$(sudo sh "$setup_script" "$new_backend" --yes 2>&1) || {
        ui_error "provisioning failed:"
        echo "$setup_out" | { grep -v '^OPENCODE_' || true; } | sed 's/^/     /'
        ui_warn "backend not changed."
        return 1
    }
    echo "$setup_out" | { grep -v '^OPENCODE_' || true; } | sed 's/^/     /'
    # Capture socket key from the helper output.
    docker_host=$(echo "$setup_out" | sed -n 's/^OPENCODE_DOCKER_HOST=//p' | tail -1)

    # Update install.conf.
    update_install_conf_backend "$new_backend" "$docker_host" "$podman_socket"

    # Re-render the sudoers.
    render_sudoers

    # docker-rootless + ddev 1.25.0-1.25.2 needs the global
    # no-bind-mounts switch (first `ddev start` would hard-error; fixed
    # upstream in v1.25.3 — see ddev_rootless_bindmounts).
    if [ "$new_backend" = "docker-rootless" ]; then
        _cand_bin=""
        for _cand in "$(command -v ddev 2>/dev/null || true)" /usr/local/bin/ddev /usr/bin/ddev; do
            # Absolute-value gate (issue #1205, the #1120 family
            # shape): only an absolute candidate feeds the probes — a
            # relative command -v hit would classify against this
            # process's CWD.
            case "$_cand" in
                /*) [ -x "$_cand" ] && {
                    _cand_bin="$_cand"
                    break
                } ;;
            esac
        done
        if [ -n "$_cand_bin" ]; then
            # issue #279 (pr-309 a M3): neutral cwd — same walk, same
            # re-cap as the status/install probes (through ddev 1.25.5;
            # ddev 1.25.6 keeps group-write — the neutral cwd stays cheap
            # defense); config.sh's direct (non-root) mode runs from
            # wherever the user stands.
            _cand_ver=$( (cd / && "$_cand_bin" version) 2>/dev/null |
                grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//' || true)
            # if/else, not `case $?` after a bare call — config.sh runs
            # under set -e and "not needed" is rc=1.
            if ddev_rootless_bindmounts "$OPENCODE_USER" "$new_backend" "$_cand_ver" "$_cand_bin"; then
                ui_success "ddev no-bind-mounts global set (required for ddev $_cand_ver on docker-rootless)"
                log "ddev no-bind-mounts set (backend switch, ddev=$_cand_ver)"
            else
                case $? in
                    2)
                        ui_warn "could not set ddev's no-bind-mounts global — an old ddev (1.25.0-1.25.2) on"
                        ui_warn "docker-rootless fails with 'bind mounts can't be used with Docker Rootless'. Fix:"
                        ui_detail "sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode ""\
config global --no-bind-mounts"
                        log "ddev no-bind-mounts setup failed (backend switch)"
                        ;;
                esac
            fi
        fi
    fi

    echo ""
    ui_success "container backend switched to '$new_backend'."
    ui_detail "restart any running opencode sessions to pick up the new backend"
    log "container backend switched: $prev -> $new_backend"
}

# --- refresh (group baseline) ---------------------------------------------------

refresh() {
    ui_info "re-applying the group baseline (chgrp $OPENCODE_GROUP + setgid + g+rw + default ACLs) ..."
    if [ -f "$PROJECTS_CONF" ]; then
        while IFS= read -r p; do
            [ -z "$p" ] && continue
            # Comment line (#660 M6, the status reader's idiom): a comment
            # is not a path attempt — skip it before the form gates instead
            # of warning "not an absolute project path" over an annotation.
            case "$p" in '#'*) continue ;; esac
            # Render strip (#1075 Tier A, the pr-01080 C6 ledger line; the
            # projects_add _pa_show idiom): $p is conf-derived (projects.conf
            # is root-owned, hand-editable) and the form gates below refuse
            # only dot/segment/whitespace/glob shapes — quotes, backticks,
            # $ and control bytes pass them, so a hand-edited raw-ESC conf
            # line must not reach the skip rows raw. ONE twin at the loop
            # head arms all seven rows; the raw $p stays every gate and
            # acting operand below. The twin renders the ORIGINAL conf
            # spelling (before the trailing-slash strip further down).
            _rf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            # Form gate, writer parity (review a S1/S2, completed b X1,
            # issue #245): raw-conf entries no writer gate ever saw —
            # dot/empty-segment spellings (`link/.`) dodge the [ -L ]
            # gate below ([ -L "path/." ] is false, measured) AND would
            # put the recursive baseline on the link's target: the belt
            # (fs_baseline_root) refuses these spellings outright rc-1
            # at its own form arms (sh/fs-baseline.sh — the #1100 b S1
            # correction of this paragraph), which under the shipped
            # set -e callers aborts the whole run — this reader form
            # gate is what converts those aborts into loud skips; a
            # bare `.` or relative spelling would hand fs_baseline_root
            # the invoking CWD (measured, b X1). Absolute first, then
            # dots/empty segments, then whitespace — the writer's arm
            # order
            # (path-sane.sh); the system-path blocklist and the
            # agent-home refusal ride below (#247).
            case "$p" in
                /*) ;;
                *)
                    ui_warn "skip $_rf_show (not an absolute project path)"
                    continue
                    ;;
            esac
            case "$p" in
                *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
                    ui_warn "skip $_rf_show (malformed project path — dot, empty segment, whitespace, or glob)"
                    continue
                    ;;
            esac
            p="${p%/}"
            [ -n "$p" ] || continue
            # Agent-home refusal (never a project root; #247, the
            # uninstall-core reader's arm — review 0.0.39a S4): this
            # loop re-runs the recursive group baseline AND the
            # handover (chgrp -R, setfacl -R, chown) over every root —
            # never over the directory that carries the agent's own
            # config and state. Lexical on purpose, before the
            # existence gates: the refusal holds even on a host where
            # the user or its home does not exist. The compare takes
            # the once-stripped form only (the `//` spellings are the
            # dot gate's catch above, so at most one trailing slash
            # was left to strip). getent alongside the literal
            # spelling (pr-00263 a F10, the project_path_sane twin):
            # a relocated agent home refuses too. Health gate BEFORE
            # both by-name execs of this loop (issue #1205, the #1120
            # family shape): only an absolute executable getent
            # first-hit resolves the homes — a planted or broken getent
            # never executes and both compare legs stay inert on the
            # empty values (the literal legs keep covering).
            _rf_ge_bin="$(command -v getent 2>/dev/null || true)"
            _rf_ge_ok=0
            case "$_rf_ge_bin" in
                /*) [ -x "$_rf_ge_bin" ] && _rf_ge_ok=1 ;;
            esac
            _rf_agent_home=""
            if [ "$_rf_ge_ok" -eq 1 ]; then
                _rf_agent_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
            fi
            if [ "$p" = "/home/$OPENCODE_USER" ] ||
                { [ -n "$_rf_agent_home" ] && [ "$p" = "$_rf_agent_home" ]; }; then
                ui_warn "skip $_rf_show (agent home — never a project root)"
                continue
            fi
            # Whole-home refusal (#1210, the writer's refusal in
            # sh/path-sane.sh, mirrored for the hand-edited-conf class —
            # the update-core/uninstall-core reader twins): a conf row
            # on the DEVELOPER's whole home is never re-baselined or
            # handed over — the baseline would keep the agent's
            # group-write over every file in it, the rc files included
            # (a planted .bashrc line executes as the developer on the
            # next login shell). Exact match only, lexical, before the
            # existence gates. BOTH writer legs (round a A2, run model
            # corrected round b B2: the tilde base alone keys the
            # INVOKER — dev origin keeps $HOME, `sudo opk config
            # refresh` stamps SUDO_USER and resolves the invoker's home
            # — so a row on the getent-resolved DEFAULT_USER home slips
            # it whenever the invoker is not the developer (the
            # multi-admin case); only su-/cron-style direct-root runs
            # collapse the base to /root. The getent leg is the
            # identity-independent spelling the twin readers key):
            # emptiness-gated first. The realpath leg mirrors the
            # writer's resolved-path arm (round a A1, semantics
            # corrected round b B3): an alias spelling of the whole home
            # — the target of a symlinked home entry — is a real
            # directory no lexical compare sees; a missing row whose
            # parent exists still resolves (inert by non-match), a
            # realpath failure empties the leg via the || true degrade.
            _rf_th="${PROJECT_TILDE_HOME:-$HOME}"
            _rf_dev_getent=""
            if [ -n "${DEFAULT_USER:-}" ] && [ "$_rf_ge_ok" -eq 1 ]; then
                _rf_dev_getent="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
            fi
            _rf_res="$(realpath "$p" 2>/dev/null || true)"
            _rf_th_res=""
            _rf_dev_res=""
            [ -n "$_rf_th" ] &&
                _rf_th_res="$(realpath "$_rf_th" 2>/dev/null || true)"
            [ -n "$_rf_dev_getent" ] &&
                _rf_dev_res="$(realpath "$_rf_dev_getent" 2>/dev/null || true)"
            if { [ -n "$_rf_th" ] && [ "$p" = "$_rf_th" ]; } ||
                { [ -n "$_rf_dev_getent" ] && [ "$p" = "$_rf_dev_getent" ]; } ||
                { [ -n "$_rf_res" ] && [ -n "$_rf_th_res" ] && [ "$_rf_res" = "$_rf_th_res" ]; } ||
                { [ -n "$_rf_res" ] && [ -n "$_rf_dev_res" ] && [ "$_rf_res" = "$_rf_dev_res" ]; }; then
                ui_warn "skip $_rf_show (your whole home — never a project root; register project subdirectories)"
                continue
            fi
            # Kit-surface refusal (#965, the writer's blacklist in
            # sh/path-sane.sh, mirrored for the hand-edited-conf class —
            # the update-core/uninstall-core reader twins): the kit's own
            # read/write surfaces under the developer home are never
            # project roots — this loop re-runs the recursive group
            # baseline over every root. Exact match plus prefix; lexical
            # on purpose, before the existence gates. Same base as the
            # whole-home arm above ($_rf_th, assigned there — round a
            # A11: one derivation serves both arms); emptiness-gated
            # first — a prefix compare over an empty base accepts
            # everything.
            _rf_kit_surface=""
            if [ -n "$_rf_th" ]; then
                for _rf_ks in .opencode .config/opencode .config/openchamber .ddev; do
                    case "$p" in
                        "$_rf_th/$_rf_ks" | "$_rf_th/$_rf_ks"/*)
                            _rf_kit_surface="$_rf_ks"
                            break
                            ;;
                    esac
                done
            fi
            if [ -n "$_rf_kit_surface" ]; then
                ui_warn "skip $_rf_show (the kit's own $_rf_kit_surface in the developer home — never a project root)"
                continue
            fi
            # Symlinked root gate (issue #245), before [ -d ] (review
            # a S3): a dangling link is a symlink first — [ -d ] would
            # swallow it silently under the green summary below.
            if [ -L "$p" ]; then
                ui_warn "skip $_rf_show (symlink — register the target directory instead)"
                continue
            fi
            [ -d "$p" ] || continue
            # System-path blocklist — writer parity (#247, completing
            # the #245 wave's reader gate): every system path
            # project_path_sane refuses (sh/path-sane.sh), applied to
            # the once-stripped form above exactly like the
            # uninstaller's reader (uninstall-core.sh, #243 b X1), so a
            # hand-edited conf cannot drive the root-run baseline +
            # handover over system trees the sanctioned writer would
            # never store. The writer's whitespace refusal is mirrored
            # in the form gate above, as in every conf reader now — the
            # uninstaller's #243 a X2 scope-out was resolved to MIRROR
            # by #418 a A2 (every reader's form gate refuses the same
            # spellings; a nonexistent line may still be eaten silently
            # by an existence gate — docs/reference/files.md names the
            # nuance). Deliberate residual, pinned in the unit suite
            # (formerly the documented /tmp + /var/tmp divergence,
            # closed by #479 a F10): the scratch arms below screen the
            # prefixes like the writer does — the unit-suite seam
            # OPK_READER_TMP_ROOTS=1 re-opens them for the sandboxed
            # fixtures (see the arms for the full rationale).
            case "$p" in
                # #377 (review #370 a O1) + pr-00429 a A1: FHS-complete
                # /var families — path-sane.sh parity.
                / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
                    /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
                    /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /usr | /usr/* | \
                    /var | /var/account | /var/account/* | /var/backups | /var/backups/* | /var/cache | \
                    /var/cache/* | /var/crash | /var/crash/* | /var/games | /var/games/* | /var/lib | \
                    /var/lib/* | /var/local | /var/local/* | /var/lock | /var/lock/* | /var/log | \
                    /var/log/* | /var/mail | /var/mail/* | /var/opt | /var/opt/* | /var/run | \
                    /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
                    ui_warn "skip $_rf_show (system path — never a project root)"
                    continue
                    ;;
            esac
            # Scratch-prefix arms (#479 a F10, the update-core reader
            # twin): a hand-edited or stale conf line pointing into
            # /tmp or /var/tmp must not reach the root-run recursive
            # group baseline — screened like the writer (path-sane.sh)
            # now. The unit-suite seam OPK_READER_TMP_ROOTS=1 (the
            # OPK_INSTALL_CONF test-seam pattern) re-opens them: the
            # sandbox policy pins unit-fixture roots under /tmp and
            # /var/tmp; nothing the kit ships ever sets the seam.
            if [ "${OPK_READER_TMP_ROOTS:-}" != "1" ]; then
                case "$p" in
                    /tmp | /tmp/* | /var/tmp | /var/tmp/*)
                        ui_warn "skip $_rf_show (scratch prefix — never a project root)"
                        continue
                        ;;
                esac
            fi
            # Shared helper with live per-pass progress (issue #14).
            fs_baseline_root "$p" "$OPENCODE_GROUP" "$OPENCODE_USER"
            ddev_handover_root "$p" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"
        done <"$PROJECTS_CONF"
    fi
    ui_success "group baseline refreshed."
    log "group baseline refresh requested"
}

# --- handover (ddev ownership, one project) --------------------------------------

# Paired variant of `refresh` (#710 a C3): re-runs the group baseline
# AND the ddev handover (.ddev dirs at any depth, settings dirs, typo3
# bootstrap root) on the given paths — the handover's completed pass
# stamps FS_BASELINE_STAMP_REV, and that rev must never be recorded
# over an unhealed tree (every stamping caller pairs the two). The
# ready-made fix for `ddev start` failing with
# "operation not permitted" on a freshly cloned project; the ddev()
# shell hook (ddev-terminal.sh) prints this exact command when it
# detects the bootstrap case.
#
# Tail note for the repair itself (issue #312): both supported backends
# are rootless — container root maps to the opencode user, and the
# developer's uid is NOT mapped into the container's user namespace. The
# sharing group covers data writes; explicit metadata operations (futime/
# utimensat, chmod, chown) additionally need the file OWNER. Container
# tooling that restores metadata (gulp/vinyl-fs dest, rsync -t, cp -p,
# tar -xpf) aborts with EPERM on developer-owned outputs after the data
# write already succeeded — the next thing `opk config handover` users hit
# (the #312 sequence: handover me + config handover, then the frontend
# build failed). One pointer after the repair; the full entry and the
# direction rule live in docs/troubleshooting.md and the handover section
# of docs/reference/cli.md. Silent for unknown/empty/legacy backend values
# — a non-rootless daemon has no unmapped-uid class and the note would be
# wrong there.
_handover_rootless_hint() {
    case "${CONTAINER_BACKEND:-}" in
        docker-rootless | podman-rootless)
            ui_detail "rootless backend ($CONTAINER_BACKEND): container tooling that restores file"
            ui_detail "metadata (gulp dest, rsync -t, cp -p, tar -xpf) needs the file owner to be"
            ui_detail "$OPENCODE_USER — on developer-owned outputs it fails with 'EPERM ... futime'"
            ui_detail "or EPERM on chmod/chown AFTER the data write already went through."
            ui_detail "affected tree? sudo opk handover opencode <container-written tree>"
            ui_detail "guided, for trees declared in the project's opk.json: opk doctor fix"
            ui_detail "details: docs/troubleshooting.md ('EPERM ... futime' entry)"
            ;;
    esac
}
handover() {
    [ -z "$TARGETS" ] && die "Usage: config.sh handover <path...>"
    _targets_glob_gate
    for p in $TARGETS; do
        if ! project_path_sane "$p"; then
            # Render strip (pr-01066 a A4, issue #1067, the projects_add
            # twin): the refusal row shows the sanitized copy, the raw
            # refused argv stays the gate's operand.
            _ho_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_error "'$_ho_show' is not a valid project root (system path, symlink, whole home,\
 or malformed form) — refusing to touch it."
            continue
        fi
        p="${_PP_NORM:-$p}"
        if _p_abs=$(cd "$p" 2>/dev/null && pwd); then p="$_p_abs"; fi
        if ! [ -d "$p" ]; then
            ui_warn "skip $p (not a directory)"
            continue
        fi
        # Symlinked root gate (issue #245): the writer check above
        # refuses links; this is the immediately-before-acting recheck
        # (L5 — the cd+pwd normalization keeps the logical spelling, it
        # does not resolve the link). A link root would get a silent
        # no-op baseline/handover under the success lines below.
        if [ -L "$p" ]; then
            ui_warn "skip $p (symlink — register the target directory instead)"
            continue
        fi
        # Below the gates the root travels as its PHYSICAL resolution
        # (issue #1168 — see projects_add): the handover stamp records
        # the root in its compared record, and a typed-logical stamp
        # would flap against the physical conf spelling the update and
        # refresh passes stamp with. $p above stayed the typed spelling
        # the gates judged — the symlinked-ROOT refusal above is
        # untouched.
        if _p_phys=$(cd "$p" 2>/dev/null && pwd -P); then p="$_p_phys"; fi
        # Form gate on the RESOLVED spelling (issue #1168 round a S1 —
        # see projects_add): a symlinked parent can resolve into
        # whitespace, glob or control bytes the typed gates never saw.
        case "$p" in
            *[[:space:]]* | *[\*\?\[]*)
                _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_warn "skip $_pf_show (its resolved path carries whitespace or glob""\
 characters — register a spelling whose target path is clean)"
                continue
                ;;
        esac
        if printf '%s' "$p" | LC_ALL=C grep -q "$(printf '[[:cntrl:]]')" ||
            printf '%s' "$p" | LC_ALL=C grep -qF '\'; then
            _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "skip $_pf_show (its resolved path carries control characters""\
 or a backslash — register a spelling whose target path is clean)"
            continue
        fi
        # Resolved-spelling re-judge (issue #1214, the pr-01219 fold —
        # see projects_add): the physical resolution follows symlinked
        # PARENTS, so an aliased parent can resolve into a blocklisted,
        # agent-home, kit-surface or whole-home spelling the typed gates
        # never saw. project_path_sane carries all four arms — judge the
        # RESOLVED spelling through the same gate, named, BEFORE the
        # root baseline. The row stays SELF-CONTAINED (#1290 a M3 — the
        # blocklist/agent-home arms refuse silently; the projects_add
        # comment names the split).
        if ! project_path_sane "$p"; then
            _pf_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "skip $_pf_show (its resolved path fails the registration gates""\
 — system path, agent home, kit surface, or whole home)"
            continue
        fi
        ui_info "config handover on $p (group baseline + .ddev + settings dirs + typo3 bootstrap root) ..."
        # Baseline first (#710 a C3): the handover's completed pass
        # re-stamps the record INCLUDING FS_BASELINE_STAMP_REV —
        # without the baseline run the new rev would be recorded over
        # an unhealed tree and consume the re-apply trigger the rev
        # exists for. Every other stamping caller pairs baseline +
        # handover (install, projects add/refresh, update) — mirror
        # the pair here.
        fs_baseline_root "$p" "$OPENCODE_GROUP" "$OPENCODE_USER"
        ddev_handover_root "$p" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"
        ui_success "handover applied to $p (group baseline + ddev ownership)"
        log "ddev handover: $p"
    done
    _handover_rootless_hint
}

# --- ddev-settings (dev-owned mode) ----------------------------------------------

# Dev-owned mode (internal/records/ddev-dev-owned-projects.md): while ON, the
# handover scans write disable_settings_management: true into each
# project's committed .ddev/config.yaml; flagged projects keep their
# settings dirs + project root (ddev never chmods outside .ddev/ then).
ddev_settings_status() {
    if ddev_devowned_enabled; then
        ui_kv "ddev-settings" "on — dev-owned projects (kit writes disable_settings_management)" "$UI_GREEN"
        ui_detail "handover scans flag every project and keep settings dirs +"
        ui_detail "project root yours (2775). See docs/how-to/dev-owned-projects.md"
    else
        ui_kv "ddev-settings" "off — ddev manages settings (handover model)"
        ui_detail "settings dirs + typo3 bootstrap root are handed to $OPENCODE_USER"
        ui_detail "while ddev needs them. Enable with: config.sh ddev-settings on"
    fi
}

update_install_conf_ddev_owned() {
    local value="$1"
    # Planted-directory gate (#1043 — see update_install_conf_backend,
    # the same twin shape). Refuse loud before the keep-read and staging.
    if sudo test -d "$INSTALL_CONF"; then
        die "cannot rewrite $INSTALL_CONF (it is a directory) — install.conf left unchanged"
    fi
    # Same rc-narrowed + atomic shape as update_install_conf_backend
    # (review 0.0.39h F4/F6); its #1048 rc-1 note applies verbatim —
    # this grep is unprivileged and unwrapped, rc 1 is unambiguous.
    _udd_rc=0
    _udd_keep=$(grep -v '^DDEV_DEV_OWNED=' "$INSTALL_CONF" 2>/dev/null) || _udd_rc=$?
    [ "$_udd_rc" -le 1 ] || die "cannot read $INSTALL_CONF (grep rc $_udd_rc) — ddev-settings not changed"
    # Unique per-process temp (0.0.42e C5) — see update_install_conf_backend.
    _udd_tmp="$INSTALL_CONF.opk-new.$$"
    _tmp_track "$_udd_tmp"
    {
        if [ -n "$_udd_keep" ]; then printf '%s\n' "$_udd_keep"; fi
        echo "DDEV_DEV_OWNED=$value"
        # Stable merge, no sort -u (#965 S7 — the update-core twin):
        # keep-lines stay in the operator's order, the owned key appends.
    } | sudo tee "$_udd_tmp" >/dev/null ||
        die "cannot stage the install.conf rewrite — $INSTALL_CONF left unchanged"
    sudo chmod 644 "$_udd_tmp" ||
        die "cannot harden the staged install.conf — $INSTALL_CONF left unchanged"
    sudo mv -f "$_udd_tmp" "$INSTALL_CONF" ||
        die "cannot flip the staged install.conf into place — $INSTALL_CONF left unchanged"
}

ddev_settings_apply() {
    local new="$1"
    if [ "$new" = "on" ]; then
        update_install_conf_ddev_owned true
        DDEV_DEV_OWNED=true
        ui_success "ddev-settings on — dev-owned projects (recommended)"
        ui_info "existing projects get the flag + handback on the next scan. Run:"
        ui_detail "sudo opk config refresh"
        ui_detail "(or per project: sudo opk config handover <path>)"
        ui_detail "commit the added disable_settings_management line in each repo."
    else
        update_install_conf_ddev_owned false
        DDEV_DEV_OWNED=false
        ui_success "ddev-settings off — ddev manages settings (handover model)"
        ui_info "already-committed flags stay (repo content) — those projects remain"
        ui_info "dev-owned. Remove the disable_settings_management key from a repo's"
        ui_info ".ddev/config.yaml to give settings back to ddev, then run refresh."
    fi
    log "ddev-settings set to $new"
}

# --- interactive menu --------------------------------------------------------

menu() {
    banner
    # EOF/no-tty guard (#568 a M1): without a stdin tty AND without an
    # openable /dev/tty (cron, CI, ssh -T) every ui_menu returns its
    # default ("1") and every ui_ask EOF returns empty — the
    # select->ask->continue cycle re-rendered this loop forever. The
    # install-side twin of this class was fixed the same way (0.0.44a
    # V6, install-core.sh project selection). The /dev/tty open probe
    # consumes nothing: a failed open is the no-controlling-tty
    # signature; a tty caller (or one piping stdin from a real
    # terminal) keeps reading /dev/tty as before. The probe opens in a
    # SUBSHELL: `:` is a special builtin, and dash treats a failed
    # redirection on it as fatal for the whole script — isolated, the
    # failure is just a non-zero rc the condition inverts.
    if [ ! -t 0 ] && ! (: </dev/tty) 2>/dev/null; then
        ui_error "config menu needs a terminal — run from an interactive shell ""\
or use a subcommand (projects|git-config|refresh|handover|container-backend|ddev-settings)"
        exit 1
    fi
    while true; do
        ui_section "Current settings"
        git_config_status 2>/dev/null || true
        container_backend_status 2>/dev/null || true
        projects_list
        echo ""
        sel=$(ui_menu "What do you want to do?" "1" \
            "1|Add project root" \
            "2|Remove project root" \
            "3|Toggle .git/config hardening (on/off, soft-only)" \
            "4|Refresh group baseline now" \
            "5|Switch container backend (docker-rootless / podman-rootless)" \
            "6|ddev-settings: dev-owned projects on/off" \
            "q|Quit")
        case "$sel" in
            1)
                paths=$(ui_ask "Paths to add (space-separated)" "")
                [ -z "$paths" ] && continue
                ACTION=projects
                SUB=add
                TARGETS="$paths"
                projects_add
                ;;
            2)
                paths=$(ui_ask "Path to remove" "")
                [ -z "$paths" ] && continue
                ACTION=projects
                SUB=remove
                TARGETS="$paths"
                projects_remove
                ;;
            3)
                f="$(git_config_file)"
                if grep -qE '^[[:space:]]*"\.git/config"' "$f" 2>/dev/null; then
                    if confirm "Disable .git/config hardening? opencode will be able to run git again."; then
                        git_config_apply off
                    fi
                else
                    if confirm "Enable .git/config hardening (soft-only)? ""\
opencode tools will not touch .git/config."; then
                        git_config_apply on
                    fi
                fi
                ;;
            4) refresh ;;
            6)
                banner
                ddev_settings_status
                echo ""
                _ds_sel=$(ui_menu "ddev-settings: dev-owned projects?" "1" \
                    "1|on — kit writes disable_settings_management: true (recommended)" \
                    "2|off — ddev manages settings (handover model)" \
                    "q|Cancel")
                case "$_ds_sel" in
                    1) ddev_settings_apply on || true ;;
                    2) ddev_settings_apply off || true ;;
                    *) ui_detail "cancelled." ;;
                esac
                ;;
            5)
                banner
                container_backend_status
                echo ""
                _be_sel=$(ui_menu "Switch to which backend?" "1" \
                    "1|docker-rootless (needs systemd --user)" \
                    "2|podman-rootless (daemonless)" \
                    "q|Cancel")
                case "$_be_sel" in
                    1) container_backend_apply docker-rootless || true ;;
                    2) container_backend_apply podman-rootless || true ;;
                    *) ui_detail "cancelled." ;;
                esac
                ;;
            q)
                ui_info "Bye."
                exit 0
                ;;
            *) ui_warn "Unknown selection." ;;
        esac
        echo ""
    done
}

# --- dispatch ----------------------------------------------------------------

need_install

if [ -z "$ACTION" ]; then
    menu
    exit 0
fi

case "$ACTION" in
    status)
        banner
        git_config_status
        container_backend_status 2>/dev/null || true
        echo ""
        projects_list
        ;;
    projects)
        case "$SUB" in
            list)
                banner
                projects_list
                ;;
            add)
                banner
                projects_add
                ;;
            remove)
                banner
                projects_remove
                ;;
            *) die "Usage: config.sh projects list|add|remove <path...>" ;;
        esac
        ;;
    git-config)
        case "$SUB" in
            on | off)
                banner
                git_config_apply "$SUB"
                ;;
            status | "")
                banner
                git_config_status
                ;;
            *) die "Usage: config.sh git-config on|off|status" ;;
        esac
        ;;
    container-backend)
        case "$SUB" in
            docker-rootless | podman-rootless)
                banner
                container_backend_apply "$SUB"
                ;;
            status | "")
                banner
                container_backend_status
                ;;
            *) die "Usage: config.sh container-backend docker-rootless|podman-rootless|status" ;;
        esac
        ;;
    refresh)
        banner
        refresh
        ;;
    handover)
        banner
        handover
        ;;
    ddev-settings)
        case "$SUB" in
            on | off)
                banner
                ddev_settings_apply "$SUB"
                ;;
            status | "")
                banner
                ddev_settings_status
                ;;
            *) die "Usage: config.sh ddev-settings on|off|status" ;;
        esac
        ;;
    *) die "Unknown action: $ACTION" ;;
esac

ui_success "Done."
