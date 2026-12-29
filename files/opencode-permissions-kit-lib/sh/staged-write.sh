# shellcheck shell=sh
# opencode permissions kit -- staged-write.sh
#
# Symlink-safe privileged file install (review 0.0.39g S1): a direct
# `cp` + `chown`/`chmod` onto a destination inside the AGENT-owned home
# follows a pre-planted symlink as root — a dangling link passes the
# usual `[ ! -f ]` gates, and cp/chown/chmod dereference the operand
# (verified live on coreutils 9.4), so the write lands on the
# attacker-chosen path and the following chown hands the agent the
# file. Instead:
#
#   1. stage the content in a ROOT-OWNED staging dir (CONFDIR — the
#      agent can neither write the directory nor unlink the staged
#      file inside it),
#   2. apply owner and mode THERE (nothing path-based ever touches a
#      name the agent controls while it matters),
#   3. mv onto the destination — rename(2) REPLACES a planted link
#      instead of following it, same-device and cross-device alike
#      (mv's EXDEV fallback unlinks a non-directory destination first;
#      verified live).
#
# POSIX sh, SOURCED by install.sh, config.sh and update.sh (checkout
# copy first, deployed LIBDIR fallback — same rules as fs-baseline.sh).
# Never executed directly. SW_SUDO overrides the sudo prefix ("" in
# tests), SW_STAGE_DIR the staging directory. Note the plain "-":
# SW_SUDO="" must stay empty, a ":-" would re-substitute sudo.
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/staged-write.sh.

_sw_sudo() { ${SW_SUDO-sudo} "$@"; }

# staged_write <mode> <owner> <src> <dst>
# Installs <src> as <dst> with <mode> and <owner> ("user:group" — the
# exact chown operand). Fails (non-zero, every failure arm names its
# cause on stderr — the #479 a F18 family; before the rows the staging
# and flip arms refused bare, rc-only loudness through the caller's
# set -e, #1041 — the mktemp guard and the [ -d ] gate already carried
# their rows) when any step fails; the destination is only
# ever touched by the
# final mv, so a half-written destination cannot exist. Callers decide
# the POLICY for a symlinked destination (skip as user-managed vs.
# replace the link) BEFORE calling — this function always replaces.
staged_write() {
    _sw_mode="$1"
    _sw_owner="$2"
    _sw_src="$3"
    _sw_dst="$4"
    _sw_stage="${SW_STAGE_DIR:-/etc/opencode-permissions-kit}"
    # Display twin (#1076 pr 3, the ledger's env-seam class — boundary
    # decision 3; this is the operand the #1085-era note routed to
    # #1076's cluster batches): the mktemp-failure row renders the A4
    # charset strip of the path-shaped seam value. Vacuous-today: the
    # seam ships its kit default and only tests set it (operator-only
    # reachable). Raw $_sw_stage stays the mktemp operand.
    _sw_stage_show="$(printf '%s' "$_sw_stage" | tr -c 'A-Za-z0-9_./-' '?')"
    # Display twin (#1075 Tier A pr 2): the refusal rows below render
    # $_sw_dst — callers pass getent-derived homes (DEFAULT_HOME joins), a
    # getent-class value on the render path. This is staged_write's OWN
    # refusal pair, distinct from the already-converted dev_home_sane walk
    # rows. Path-shaped: the A4 charset strip (pr-01066 a A4); it masks
    # backslash, so the echo rows stay byte-safe. Raw $_sw_dst stays every
    # operand (mv, rm, gates). The mktemp row's $_sw_stage seam operand is
    # Tier B by the census's env-seam rule (boundary decision 3 names it
    # B-able) — converted by #1076 pr 3 with the same wave's sweep (the
    # seam twin above; the row below renders the strip).
    _sw_dst_show="$(printf '%s' "$_sw_dst" | tr -c 'A-Za-z0-9_./-' '?')"
    # Stale-stage sweep (#1232 b S1): a signal-stranded root-owned
    # .opk-stage.* stage in the root-owned conf dir is never cleaned by
    # a later run whose own cleanup runs unprivileged — the direct
    # `./config.sh` invocation runs this script as the invoking user
    # (per-call sudo), and its trap's plain rm cannot unlink inside the
    # root-owned dir. Every staged write sweeps the stage dir's stale
    # entries first, at the write's root authority: UNLINK inside the
    # root-owned dir needs that authority (listing the 0755-typical dir
    # alone would not do, #1232 b S2), and the glob must expand where
    # the unlink can act — the rm runs inside a root shell with the
    # stage dir as ONE quoted positional. rm -rf, not rm -f: a planted
    # .opk-stage.* DIRECTORY would otherwise defeat the sweep silently
    # (rm -f on a dir operand fails and the swallow hides it, the
    # sudoers twin's #1232 b R2 rationale); symlink operands still
    # unlink as links. Concurrency (#1232 b C2): the sweep can delete a
    # concurrent staged_write's in-flight stage (the mktemp→mv window
    # below) — the victim's cp fails into its loud named arm; writes to
    # the shared stage dir are operator-serialized in practice. The
    # statement carries || true (#1232 b C4): a sudo-level failure
    # degrades to the skipped sweep — hygiene by design, never an
    # unnamed abort under the callers' set -eu (sudo's own diagnostic
    # still prints on that path; the sweep itself stays silent, #1232
    # d D3). No match leaves rm the literal pattern, the designed
    # silent no-op.
    _sw_sudo sh -c 'rm -rf "$1"/.opk-stage.* 2>/dev/null || true' sh "${_sw_stage:?}" || true
    _sw_tmp=$(_sw_sudo mktemp "$_sw_stage/.opk-stage.XXXXXX") || {
        # Named-cause mktemp guard (#479 a F18 sweep, the config.sh
        # #431 family): callers run set -eu — a raw rc 1 aborted with
        # only mktemp's own diagnostic, the interrupted write unnamed.
        echo "error: staged_write mktemp failed (is $_sw_stage_show writable?) — deploy of $_sw_dst_show NOT applied" >&2
        return 1
    }
    # Register for the caller's scratch-cleanup trap (0.0.39e C3): the
    # entry is gone after a successful mv, so the trap's rm is a no-op.
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_sw_tmp"
    fi
    # cp (not a redirect): the staged file is root-owned inside a
    # root-owned dir — no unprivileged shell ever opens it, and no
    # planted name can appear between mktemp and now.
    if ! _sw_sudo cp "$_sw_src" "$_sw_tmp" ||
        ! _sw_sudo chown "$_sw_owner" "$_sw_tmp" ||
        ! _sw_sudo chmod "$_sw_mode" "$_sw_tmp"; then
        echo "error: staged_write staging failed (cp/chown/chmod) — deploy of $_sw_dst_show NOT applied" >&2
        # The failure arms' cleanup rms carry || true (#1234, the #1232 d
        # D2 form): the arm's named error row carries the failure; a
        # sudo-level failure of the cleanup itself degrades to the
        # skipped rm, never an unnamed abort under the callers' set -eu.
        _sw_sudo rm -f "$_sw_tmp" || true
        return 1
    fi
    # [ -d ] refuse (review 0.0.39h F3), immediately before the mv: `mv
    # -f` onto a DIRECTORY at the destination moves the staged file
    # INSIDE it and returns 0 — success would be a lie (the destination
    # path itself is never written, the staged file lands in the
    # agent-controlled tree). [ -d ] follows a link-to-directory, so
    # that variant is refused too; a link to a FILE is still replaced
    # (the S1 contract).
    if _sw_sudo [ -d "$_sw_dst" ]; then
        echo "error: staged_write: destination '$_sw_dst_show' is a directory""\
 — refusing (mv would move the staged file inside it)" >&2
        _sw_sudo rm -f "$_sw_tmp" || true
        return 1
    fi
    # Residual window (#662 S7; the #420-accepted class, sibling comments
    # in _un_revert_chown, _fsb_pass and install-core's copy handover):
    # the recheck→mv gap (the [ -d ] test runs, then the mv) — a
    # destination swapped for a dir-symlink in the gap moves the staged
    # file INSIDE the swapped target. Microsecond-scale and undetectable
    # ahead of time; the accepted gate->op shape of every such pair in
    # the kit. A link-to-FILE has no window: mv -f replaces it (the S1
    # contract above) instead of descending into it.
    _sw_sudo mv -f "$_sw_tmp" "$_sw_dst" || {
        echo "error: staged_write flip failed (mv) — deploy of $_sw_dst_show NOT applied" >&2
        _sw_sudo rm -f "$_sw_tmp" || true
        return 1
    }
    return 0
}

# agent_home_sane <oc-user> <path>
# [ -L ] assertion for every component of <path> BELOW the agent home
# (reviews 0.0.39h F1/F2 — the 0.0.39g symlink safety secured only the
# FINAL path component):
#   - a replaced PARENT (~/.config, ~/.config/opencode, ~/.local/share,
#     ~/.agents, ...) passes `sudo mkdir -p` SILENTLY and redirects every
#     privileged write below it into the link target,
#   - chmod on an agent-home OPERAND dereferences a planted link (no
#     no-dereference flag — a linked ~/.config/opencode re-modes an
#     arbitrary dir), and staged_write's mv lands inside a linked
#     parent directory. chown -R and cp -a do NOT dereference a linked
#     operand (GNU -P / -a's --no-dereference: the link itself is
#     acted on, never descended — measured 2026-12-12, issue #995
#     rider); chown -R's recursion still re-owns every file inside a
#     real operand dir, and the parent redirect above reaches every
#     act behind the gate — which is why the chown sites walk too.
# Walks every component of <path> below /home/<oc-user>, [ -L ] on each,
# the FINAL component included — pass the OPERAND itself for
# chown/chmod/cp gates, or the PARENT of a staged_write destination
# (whose leaf policy — skip as user-managed vs. replace by mv — belongs
# to the caller). Returns 0 silently when the chain is clean or <path>
# lies outside the agent home (nothing agent-replaceable there; the
# developer's home is trusted); on the FIRST link — or a '..' segment,
# refused outright since #965 S5 (the walk tests literal components, so
# a '..' would walk outside the base silently) — prints one loud
# user-managed-skip line to stderr and returns 1 — callers skip the
# privileged write (the g-wave's policy: a link is user structure, never
# written through). OPK_AGENT_HOME overrides the home base for tests.
# The developer-side twin is dev_home_sane below (issue #960): the
# "developer's home is trusted" shortcut above holds for THIS walker's
# out-of-base return only, not as a kit-wide claim — a legacy or
# hand-edited whole-home row narrows it on the dev side (registration
# refuses the whole home since #1210; the conf readers skip such a row
# loud — pre-#1210 baselines persist on disk).
agent_home_sane() {
    _ahs_user="$1"
    _ahs_path="$2"
    _ahs_base="${OPK_AGENT_HOME:-/home/$_ahs_user}"
    case "$_ahs_path" in
        "$_ahs_base" | "$_ahs_base"/*) ;;
        *) return 0 ;;
    esac
    [ "$_ahs_path" = "$_ahs_base" ] && return 0
    _ahs_rest="${_ahs_path#"$_ahs_base"/}"
    while :; do
        case "$_ahs_rest" in
            */*)
                _ahs_seg="${_ahs_rest%%/*}"
                _ahs_rest="${_ahs_rest#*/}"
                # A '..' segment is refused outright (#965 S5): the walk
                # tests literal components, so `/home/<oc>/../<victim>`
                # classified as agent-home-sane — a future conf-derived
                # caller would bypass the gate silently. No current caller
                # passes one (fixed literals or the vetted conf set); the
                # refusal keeps the gate honest for the next caller.
                if [ "$_ahs_seg" = ".." ]; then
                    printf '%s\n' "  WARNING: $_ahs_base/../ is a '..' segment inside the agent home""\
 — the kit never walks through it; the affected write is skipped." >&2
                    return 1
                fi
                _ahs_base="$_ahs_base/$_ahs_seg"
                if [ -L "$_ahs_base" ]; then
                    printf '%s\n' "  WARNING: $_ahs_base is a symlink inside the agent home — the kit never follows it""\
 (user-managed); the affected write is skipped." >&2
                    return 1
                fi
                ;;
            *)
                if [ "$_ahs_rest" = ".." ]; then
                    printf '%s\n' "  WARNING: $_ahs_base/.. is a '..' segment inside the agent home""\
 — the kit never walks through it; the affected write is skipped." >&2
                    return 1
                fi
                if [ -L "$_ahs_path" ]; then
                    printf '%s\n' "  WARNING: $_ahs_path is a symlink inside the agent home — the kit never follows it""\
 (user-managed); the affected write is skipped." >&2
                    return 1
                fi
                return 0
                ;;
        esac
    done
}

# dev_home_sane <dev-home> <path>
# The developer-side twin of agent_home_sane (issue #960): the same
# [ -L ] walk, but the base is passed EXPLICITLY — the developer home
# comes from getent (DEV_HOME/DEFAULT_HOME) and need not live under
# /home, so the agent variant's username-derived base cannot serve
# here. Why the trusted developer home still gets the belt: the trust
# contract covers the default mode, where only the developer writes it
# — while a hand-edited or legacy whole-home project-root row stands
# (refused for new registrations, skipped loud by the conf readers —
# #1210, but a pre-#1210 baseline persists on disk), the fs-baseline's
# g+rwxs/default-ACL sweep covers EVERY directory in it, so the agent —
# the kit's adversarial principal — can plant links there the same way
# it can in its own home, and the dev-addressed TUI writes run root
# cp/chown over them. Same belt, same policy as the agent side: a link
# is user structure, never written through. The boundary that stays
# trust-based: the deny-all config arms (install-core step 8b /
# update_finalize_default_config, #497 a S1) keep the documented-trust
# shape — skipping the lockout install on a planted chain would let
# the plant defeat the protection itself.
# Walks every component of <path> below <dev-home>, [ -L ] on each, the
# FINAL component included; returns 0 silently when the chain is clean,
# when <path> lies outside <dev-home> (nothing home-scoped to gate) or
# when <dev-home> is empty (no base to walk — callers gate home
# existence separately); on the FIRST link — or a '..' segment, refused
# outright since #965 S5 (the agent twin's rationale applies verbatim:
# the walk tests literal components) — prints one loud
# user-managed-skip line to stderr and returns 1 — callers skip the
# privileged write.
dev_home_sane() {
    _dhs_base="$1"
    _dhs_path="$2"
    [ -n "$_dhs_base" ] || return 0
    # Display twin (#1076 pr 3, the walk WARNING rows — printf rows
    # outside the echo census): the walk base and operand are
    # kit-computed (B) — C0+DEL on the printf rows (renderer-safe
    # regardless of backslash content). Vacuous-today: callers pass
    # getent/conf-derived kit paths, never operator text. Raw
    # $_dhs_base/$_dhs_path stay every case gate's and walk's currency.
    _dhs_base_show="$(printf '%s' "$_dhs_base" | tr -d '\000-\037\177')"
    _dhs_path_show="$(printf '%s' "$_dhs_path" | tr -d '\000-\037\177')"
    case "$_dhs_path" in
        "$_dhs_base" | "$_dhs_base"/*) ;;
        *) return 0 ;;
    esac
    [ "$_dhs_path" = "$_dhs_base" ] && return 0
    _dhs_rest="${_dhs_path#"$_dhs_base"/}"
    while :; do
        case "$_dhs_rest" in
            */*)
                _dhs_seg="${_dhs_rest%%/*}"
                _dhs_rest="${_dhs_rest#*/}"
                # Same '..' refusal as the agent twin (#965 S5): literal
                # components only — a '..' segment walks OUTSIDE the base
                # silently.
                if [ "$_dhs_seg" = ".." ]; then
                    printf '%s\n' "  WARNING: $_dhs_base_show/../ is a '..' segment inside the developer home""\
 — the kit never walks through it; the affected write is skipped." >&2
                    return 1
                fi
                _dhs_base="$_dhs_base/$_dhs_seg"
                _dhs_base_show="$(printf '%s' "$_dhs_base" | tr -d '\000-\037\177')"
                if [ -L "$_dhs_base" ]; then
                    printf '%s\n' "  WARNING: $_dhs_base_show is a symlink inside the developer home — the kit never follows it""\
 (user-managed); the affected write is skipped." >&2
                    return 1
                fi
                ;;
            *)
                if [ "$_dhs_rest" = ".." ]; then
                    printf '%s\n' "  WARNING: $_dhs_base_show/.. is a '..' segment inside the developer home""\
 — the kit never walks through it; the affected write is skipped." >&2
                    return 1
                fi
                if [ -L "$_dhs_path" ]; then
                    printf '%s\n' "  WARNING: $_dhs_path_show is a symlink inside the developer home — the kit never follows it""\
 (user-managed); the affected write is skipped." >&2
                    return 1
                fi
                return 0
                ;;
        esac
    done
}
