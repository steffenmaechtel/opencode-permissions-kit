# shellcheck shell=sh
# opencode permissions kit -- tui-plugin.sh
#
# Shared TUI 2.x plugin registration — ONE implementation for
# install.sh (Step 8c) and update.sh (sync_tui_registration): the
# per-user plugin-dir body (chain gate, plugins-symlink gate,
# mkdir + symlink + chowns, inert-entry unregister) existed in both.
#
# opencode 2.x (issue #80) discovers local CLI plugins as DIRECTORIES
# under ~/.config/opencode/plugins/<name>/; the kit-mode-2x.tsx port is
# registered as a symlinked plugin dir so LIBDIR stays the single
# source of truth. On 1.x the plugin dir is removed (2.x-only artifact);
# the tui.json/danger-theme artifacts are major-agnostic and stay.
#
# POSIX sh, SOURCED by install.sh and update.sh (checkout copy first,
# deployed LIBDIR fallback — same rules as staged-write.sh). Never
# executed directly. TR_SUDO overrides the sudo prefix (tests may
# wrap it to neutralize chown). Note the plain "-": TR_SUDO="" must
# stay empty, a ":-" would re-substitute sudo. Deployed to
# /usr/local/lib/opencode-permissions-kit/sh/tui-plugin.sh.

_tp_sudo() { ${TR_SUDO-sudo} "$@"; }

# tui_plugin_sync_user <major> <user_dir> <owner> <group> <libdir> <opencode_user>
# Registers (major 2) or removes (major 1) the plugin dir for ONE user.
# Return codes:
#   0 = applied (registered or removed)
#   2 = skipped: a symlink in the parent chain of <user_dir> (user-managed)
#   3 = skipped: <user_dir>/plugins (or the plugin dir) is a symlink, or a
#       directory is planted at the plugin entrypoint name
# Skip reasons are LOGGED here (audit trail); the caller decides whether
# to surface them in the UI as well. The write-failure arms log their
# named causes into the kit log too (#1141 W3, the bare-failure-arm
# class) — the callers' die/exit arms keep naming the event and the
# user dir at the terminal; what the rows add is the CAUSE (which
# privileged op failed), audit-side (#1145 b S1).
# Security gates (reviews 0.0.39h F2 + 0.0.39g S1): mkdir -p passes
# through a linked parent silently, chown dereferences a symlink
# OPERAND, rm -rf would delete through it — planted links in the agent
# home are skipped loudly BEFORE the root-side acts below. The gates
# cannot cover the millisecond window between a gate check and the
# sudo act it precedes (issue #968 W9): the directory chown therefore
# carries -h — a link swapped inside that window is relabeled itself
# (the git-heal/heal-index-head idiom), so the ownership flip reaches
# at most a link inode, never the swapped target. The mkdir -p and
# rm -rf legs stay race-bound in that window — POSIX sh has no atomic
# check-and-act on a path component, the deterministic twin (#959 a S6,
# fixed as that review's work order WO-1) runs behind the same gates
# since, and the accepted residual's disposition is recorded on issue
# #968's wave disposition comment (2026-12-09). The agent_home_sane walker
# no-ops outside the agent home; the developer entry carries its own
# dev_home_sane chain gate instead (issue #960 — the blanket
# "developer side is trusted" narrowed by a whole-home row's persisted
# baseline (pre-#1210 registrations; refused/skipped since #1210),
# which keeps the agent group-write over the developer home).
tui_plugin_sync_user() {
    _tp_major="$1"
    _tp_user_dir="$2"
    _tp_owner="$3"
    _tp_group="$4"
    _tp_libdir="$5"
    _tp_oc_user="$6"
    _tp_dev_home="${7:-}"
    if ! agent_home_sane "$_tp_oc_user" "$_tp_user_dir"; then
        log "tui plugin registration skipped: symlink in the chain to $_tp_user_dir""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        return 2
    fi
    # Dev-entry chain gate (issue #960): the walker above no-ops for the
    # developer entry (its dir lies outside the agent home), so a link
    # planted below the DEV home used to pass this helper silently and
    # redirect the root mkdir/ln/chown below it. Empty base (legacy
    # callers' stubs) no-ops inside the walker.
    if ! dev_home_sane "$_tp_dev_home" "$_tp_user_dir"; then
        log "tui plugin registration skipped: symlink in the developer-home chain to $_tp_user_dir""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        return 2
    fi
    if [ -L "$_tp_user_dir/plugins" ] || [ -L "$_tp_user_dir/plugins/opencode-permissions-kit" ]; then
        log "tui plugin registration skipped: $_tp_user_dir/plugins is a symlink (user-managed)"
        return 3
    fi
    if [ "$_tp_major" = 2 ]; then
        # Planted-directory gate (#1039 a M1, the staged_write [ -d ]
        # shape): ln -sfn with a real DIRECTORY at the entrypoint name
        # creates the link INSIDE it and returns 0 — the flip
        # "succeeds" with no entrypoint at the name and the failure arm
        # never fires. The gates above see only symlinks ([ -L ]); a
        # real directory passes them. Refuse loud before any root-side
        # act; the probe rides the write's authority (_tp_sudo). [ -d ]
        # follows a link-to-directory (that variant refuses too); a
        # link to a FILE is replaced by ln -sfn (the staged_write S1
        # contract — the leaf name is link-replaceable by design).
        if _tp_sudo test -d "$_tp_user_dir/plugins/opencode-permissions-kit/tui.tsx"; then
            log "tui plugin registration skipped: $_tp_user_dir/plugins/opencode-permissions-kit/tui.tsx""\
 is a directory (planted) — left untouched"
            return 3
        fi
        _tp_sudo mkdir -p "$_tp_user_dir/plugins/opencode-permissions-kit" || {
            log "tui plugin registration failed: cannot create the plugin dir""\
 $_tp_user_dir/plugins/opencode-permissions-kit (parent unwritable?) — registration aborted"
            return 1
        }
        _tp_sudo ln -sfn "$_tp_libdir/tui/kit-mode-2x.tsx" \
            "$_tp_user_dir/plugins/opencode-permissions-kit/tui.tsx" || {
            log "tui plugin registration failed: cannot link the entrypoint tui.tsx (ln failed)""\
 — registration aborted"
            return 1
        }
        # Ownership of the freshly created dirs is load-bearing (the
        # user must reach the plugin): fail loud, do not best-effort it.
        # -h (issue #968 W9): an operand swapped to a symlink between
        # the leaf gates above and this act is relabeled ITSELF —
        # never the target it points at.
        _tp_sudo chown -h "$_tp_owner:$_tp_group" -- "$_tp_user_dir/plugins" \
            "$_tp_user_dir/plugins/opencode-permissions-kit" || {
            log "tui plugin registration failed: ownership flip failed (chown)""\
 — the user cannot reach the plugin; registration aborted"
            return 1
        }
        _tp_sudo chown -h "$_tp_owner:$_tp_group" -- \
            "$_tp_user_dir/plugins/opencode-permissions-kit/tui.tsx" 2>/dev/null || true
        log "tui mode registered for 2.x: $_tp_user_dir/plugins/opencode-permissions-kit/tui.tsx"
    else
        _tp_sudo rm -rf "${_tp_user_dir:?}/plugins/opencode-permissions-kit" || {
            log "tui plugin registration failed: cannot remove the plugin dir""\
 ${_tp_user_dir:?}/plugins/opencode-permissions-kit (rm failed) — removal aborted"
            return 1
        }
        log "tui mode 2.x registration removed: $_tp_user_dir/plugins/opencode-permissions-kit"
    fi
    # best-effort cleanup of inert file-path entries (pre-0.0.35 kits).
    # Interpreter stderr passes on the failure path (#244 c S3 class,
    # #244 d W1): tui-register.py is silent on the expected no-op and
    # prints clean error lines of its own, so a present-but-broken
    # python3 names itself instead of degrading attributelessly (stdout
    # still discarded). An absent one is guarded off (#244 d Q1):
    # absence is legitimate mid-lifecycle, not a diagnostic event.
    # Guard and execution share ONE resolution context (#244 e S1):
    # the guard runs inside the sudo environment, so a sudo
    # secure_path that differs from the caller's PATH cannot make the
    # two disagree (silent skip in one arm, not-found noise in the
    # other). Operands pass as argv to the inner sh — nothing is
    # expanded inside the quoted script. -I (#249): a poisoned
    # PYTHONHOME/PYTHONPATH must not break the cleanup — stdlib-only
    # import.
    _tp_sudo sh -c 'command -v python3 >/dev/null 2>&1 && exec python3 -I "$@"' tui-unregister \
        "$_tp_libdir/py/tui-register.py" "$_tp_user_dir/cli.json" unregister \
        "$_tp_libdir/tui/kit-mode-2x.tsx" --drop "$_tp_libdir/tui/kit-mode.tsx" >/dev/null || true
    return 0
}
