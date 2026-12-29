# shellcheck shell=sh
# opencode permissions kit -- secure-binary.sh
#
# Shared binary hardening + atomic deploys — ONE implementation for
# install.sh and update.sh (both carried their own copy of the
# chown/chmod pair, in three divergent flavors: fail-loud in
# install.sh (0.0.39e C4), a silent re-assert and a fail-loud path
# inside update.sh; issue #163 then moved the atomic binary
# replacement here for the same one-implementation reason).
#
# root:<sharing-group> mode 750 lets the opencode user (a group member)
# run the binary and keeps unrelated users out. It is NOT a
# developer-side bypass guard: the developer is in the sharing group
# too and CAN exec this path directly — the soft layer (deny-all
# config + red theme + warnings) is what deters that, per the kit's
# declared model.
#
# POSIX sh, SOURCED by install.sh and update.sh (checkout copy first,
# deployed LIBDIR fallback — same rules as staged-write.sh). Never
# executed directly. SB_SUDO overrides the sudo prefix ("" in tests).
# Note the plain "-": SB_SUDO="" must stay empty, a ":-" would
# re-substitute sudo. Deployed to
# /usr/local/lib/opencode-permissions-kit/sh/secure-binary.sh.

_sb_sudo() { ${SB_SUDO-sudo} "$@"; }

# secure_binary <bin-path> <group>
# chown root:<group> is best-effort (2>/dev/null || true — a missing
# group must not block the load-bearing step), the chmod 750 FAILS
# LOUD: the mode scopes execution to root + the sharing group, and a
# silent best-effort chmod once reported the binary as secured while
# it was not (0.0.39e C4). Returns 1 (stderr message + audit-log line
# when the caller has a log()) when the chmod fails; callers abort on
# that under set -e or their own die/exit.
secure_binary() {
    _sb_bin="$1"
    _sb_group="$2"
    # Display twin (#1076 pr 3, the ledger's destination-constant rows —
    # this file's class comment): the refusal rows render the A4
    # charset strip of the path-shaped kit constants (callers pass
    # $SYSTEM_BIN and the fixed profile.d paths — vacuous-today; the
    # strip masks backslash, so the echo rows stay byte-safe). Raw
    # operands stay every executor's currency.
    _sb_bin_show="$(printf '%s' "$_sb_bin" | tr -c 'A-Za-z0-9_./-' '?')"
    # pr-00263 a F25: chmod before chown — no cp-natural-755 window on
    # the live name between the two (the atomic helpers' order).
    if ! _sb_sudo chmod 750 "$_sb_bin" 2>/dev/null; then
        echo "error: cannot chmod 750 $_sb_bin_show — aborting." >&2
        if command -v log >/dev/null 2>&1; then
            log "secure_binary FAILED: chmod 750 on $_sb_bin"
        fi
        return 1
    fi
    _sb_sudo chown "root:$_sb_group" "$_sb_bin" 2>/dev/null || true
    return 0
}

# copy_binary_atomic <src> <dst>
# Atomic binary replacement (issue #163): copy to a sibling temp file
# next to the target, then mv into place. A plain in-place cp that
# dies mid-write (Ctrl-C, OOM, power loss) leaves a truncated binary
# with intact mode bits — present and executable, dead at the first
# agent session, and before issue #163 exactly the shape opk status
# papered over with an uncounted "unknown" row and an "All green"
# verdict. The mv renames within the same directory (same filesystem),
# so the target is always the complete old or the complete new file,
# never half of either. Riding benefit: the rename swaps the inode, so
# a running 2.x service keeps its old mapping instead of watching cp
# truncate the file under it (issue #80 context). Sweeps every
# binary-writing site: update.sh's deploy, its pre-upgrade backup (a
# half-written backup is a poisoned restore source) and its fallback
# restore, plus install.sh's four first-install copies.
# A run killed between the two legs leaves one root-owned temp behind
# ($$-suffixed, inert to status/wrapper, never colliding with a later
# run); sweeping stale temps with a root glob rm would be the bigger
# footgun — the rare litter is the accepted trade-off. L5 note: every
# operand lives on root-owned trees (kit bin dir, root mktemp backup
# dir), never on agent-writable paths.
# Every staging-window failure arm names its cause on stderr (the
# staged_write row family, the bare-arm census fix): the cp/mv arms
# refused bare before — rc 1, nothing written, no row (fail-safe, but
# the audit-trail gap).
copy_binary_atomic() {
    _cba_src="$1"
    _cba_dst="$2"
    _cba_tmp="${_cba_dst}.tmp.$$"
    # Display twin (the destination-constant rows, #1076 pr 3 — pointer
    # to secure_binary's class comment).
    _cba_dst_show="$(printf '%s' "$_cba_dst" | tr -c 'A-Za-z0-9_./-' '?')"
    if ! _sb_sudo cp "$_cba_src" "$_cba_tmp"; then
        echo "error: copy_binary_atomic: staging failed (cp) — deploy of $_cba_dst_show NOT applied" >&2
        # The failure arms' cleanup rms carry || true (#1234, the #1232 d
        # D2 form): the arm's named error row carries the failure; a
        # sudo-level failure of the cleanup itself degrades to the
        # skipped rm, never an unnamed abort under the callers' set -eu.
        _sb_sudo rm -f "$_cba_tmp" || true
        return 1
    fi
    # [ -d ] refuse (the staged_write gate shape, issue #1038): `mv -f`
    # onto a DIRECTORY at the destination moves the staged file INSIDE
    # it and returns 0 — the deploy would report success with nothing at
    # the path, and this destination carries the kit's managed binary
    # (SYSTEM_BIN, the kit bin dir) or its pre-upgrade backup copy.
    # [ -d ] follows a link-to-directory, so that variant is refused
    # too; a link to a FILE is still replaced (the staged_write S1
    # contract).
    if _sb_sudo [ -d "$_cba_dst" ]; then
        echo "error: copy_binary_atomic: destination '$_cba_dst_show' is a directory""\
 — refusing (mv would move the staged binary inside it)" >&2
        _sb_sudo rm -f "$_cba_tmp" || true
        return 1
    fi
    if ! _sb_sudo mv -f "$_cba_tmp" "$_cba_dst"; then
        echo "error: copy_binary_atomic: flip failed (mv) — deploy of $_cba_dst_show NOT applied" >&2
        _sb_sudo rm -f "$_cba_tmp" || true
        return 1
    fi
}

# copy_file_atomic <src> <dst> <mode>
# Atomic file replacement with an explicit mode (0.0.49b C1): the umask
# profile's deploy shape, same construction as copy_binary_atomic above
# and lib_deploy's per-entry loop (0.0.49a W2) — sibling temp next to
# the target (same directory = same filesystem, so the mv renames; the
# cross-device unlink+copy fallback cannot reopen the truncate window),
# mode applied BEFORE the rename so content and mode appear together.
# Needed because /etc/profile.d/ is sourced by every user's login
# shell: a cp killed mid-write over the profile leaves a truncated
# script with intact mode bits (the #163 class on a protection layer),
# and a cp-natural mode under a stricter root umask (077) would deploy
# an unreadable profile that non-root shells silently skip. rm -f
# cleanup on every failure leg keeps the old entry byte-identical.
# L5 note: targets sit on root-owned trees (/etc/profile.d), never on
# agent-writable paths — the pid-suffixed temp cannot be pre-created.
# Same named-cause rows as the binary twin above: the cp/chmod/mv arms
# refused bare before (rc 1, nothing written, no row).
copy_file_atomic() {
    _cfa_src="$1"
    _cfa_dst="$2"
    _cfa_mode="$3"
    _cfa_tmp="${_cfa_dst}.tmp.$$"
    # Display twin (the destination-constant rows, #1076 pr 3 — pointer
    # to secure_binary's class comment).
    _cfa_dst_show="$(printf '%s' "$_cfa_dst" | tr -c 'A-Za-z0-9_./-' '?')"
    if ! _sb_sudo cp "$_cfa_src" "$_cfa_tmp"; then
        echo "error: copy_file_atomic: staging failed (cp) — deploy of $_cfa_dst_show NOT applied" >&2
        # The failure arms' cleanup rms carry || true (#1234, the #1232 d
        # D2 form): the arm's named error row carries the failure; a
        # sudo-level failure of the cleanup itself degrades to the
        # skipped rm, never an unnamed abort under the callers' set -eu.
        _sb_sudo rm -f "$_cfa_tmp" || true
        return 1
    fi
    if ! _sb_sudo chmod "$_cfa_mode" "$_cfa_tmp"; then
        echo "error: copy_file_atomic: mode apply failed (chmod) — deploy of $_cfa_dst_show NOT applied" >&2
        _sb_sudo rm -f "$_cfa_tmp" || true
        return 1
    fi
    # [ -d ] refuse (the staged_write gate shape, issue #1038): `mv -f`
    # onto a DIRECTORY at the destination moves the staged file INSIDE
    # it and returns 0 — the deploy would report success with nothing at
    # the path (e.g. /etc/profile.d, sourced by every login shell). Same
    # link semantics as the binary twin above.
    if _sb_sudo [ -d "$_cfa_dst" ]; then
        echo "error: copy_file_atomic: destination '$_cfa_dst_show' is a directory""\
 — refusing (mv would move the staged file inside it)" >&2
        _sb_sudo rm -f "$_cfa_tmp" || true
        return 1
    fi
    if ! _sb_sudo mv -f "$_cfa_tmp" "$_cfa_dst"; then
        echo "error: copy_file_atomic: flip failed (mv) — deploy of $_cfa_dst_show NOT applied" >&2
        _sb_sudo rm -f "$_cfa_tmp" || true
        return 1
    fi
}

# kit_link_owned <path>
# Ownership probe for the fixed /usr/local/bin claim names (issue #933
# S1): true when <path> is ABSENT or a symlink whose readlink target
# lies inside the kit library tree. One-level bytewise DELIBERATELY
# (#933 S1 names the foreign-symlink refusal as the contract): since
# #974, un_link_owned (uninstall's gate) also owns chain-endpoint links
# — this probe does not, so a chained kit link at a claim name is
# REMOVED by uninstall while install/update REFUSE to re-claim it
# (fail-safe: the kit never clobbers a name it cannot classify; the
# asymmetry is recorded in the #974 round-a dispositions, pr-01117).
# A foreign REGULAR file or a foreign symlink at the
# name is not kit content: install/update must not silently unlink it
# (ln -sf) or delete it (rm -f). The probe rides the write's authority
# (_sb_sudo — install/update claim the names under sudo, the #164
# rule). KIT_LINK_OWN_BASE overrides the owned prefix for tests (the
# SW_STAGE_DIR seam shape); an EMPTY override fails closed (not owned —
# the empty-prefix degeneration: an empty base would make the pattern
# `/*` and answer "owned" for every absolute target).
kit_link_owned() {
    _klo_path="$1"
    _klo_base="${KIT_LINK_OWN_BASE:-/usr/local/lib/opencode-permissions-kit}"
    [ -n "$_klo_base" ] || return 1
    if _sb_sudo [ -L "$_klo_path" ]; then
        case "$(_sb_sudo readlink "$_klo_path" 2>/dev/null || true)" in
            "$_klo_base"/*) return 0 ;;
        esac
        return 1
    fi
    if _sb_sudo [ -e "$_klo_path" ]; then
        return 1
    fi
    return 0
}
