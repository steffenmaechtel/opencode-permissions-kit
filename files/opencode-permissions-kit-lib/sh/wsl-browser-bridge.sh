# shellcheck shell=sh
# opencode permissions kit -- wsl-browser-bridge.sh
#
# Deploys the WSL browser bridge (issue #91): opencode's device logins
# (`console login` on 1.x, `auth login` on 2.x) open the verification URL
# through the `open` npm package, which spawns
# <first `root =` in /etc/wsl.conf>c/Windows/System32/WindowsPowerShell/
# v1.0/powershell.exe. On a hardened /mnt/c the opencode user may not
# execute the real powershell.exe, and opencode dies on the synchronous
# spawn error (Bun throws EACCES before opencode's own catch runs) — the
# login flow aborts after printing URL and code.
#
# The bridge keeps a kit-managed COMMENT block at the top of /etc/wsl.conf
# whose carrier line (last line of the block) is the first `root =` match
# of open's scan and points at the kit library; bin/browser-bridge is
# installed at the powershell.exe path open() then computes. The stand-in
# forwards to the real powershell.exe whenever the calling user may
# execute it and exits 0 otherwise — see bin/browser-bridge.
#
# Consent policy (internal/records/wsl-conf-consent.md): the kit NEVER writes
# /etc/wsl.conf implicitly. install.sh/update.sh deploy only the stand-in
# tree and strip kit-owned legacy content (the broken 0.0.36 section);
# writing the carrier block is reserved for the explicit user command
# `sudo opk wsl-add-opencode-1-fix` (bin/opk), which calls
# browser_bridge_write_conf. Existing carriers are never touched by
# updates — removal happens only through `opk uninstall`.
#
# Why a comment block and not an INI section (issue #100): WSL's wsl.conf
# parser (src/shared/configfile/configfile.cpp) only accepts section names
# matching [A-Za-z][A-Za-z0-9]* and keys matching the same charset — the
# hyphenated [opencode-permissions-kit] section shipped in kit 0.0.36 made
# WSL print `wsl: Expected ']' in /etc/wsl.conf:1` and (WSL <= 2.9.12,
# before #41606 started skipping invalid lines) abort parsing, so every
# other setting in the file (automount restriction, [boot] systemd, ...)
# silently stopped applying. A parser-valid section name does not help
# either: every unknown key draws `wsl: Unknown key '<section>.<key>'` on
# each WSL start. Comments are the only WSL-silent carrier — and open's
# scan still finds `root =` inside them thanks to a raw CR (\r) mid-line:
# open@<=10 matches /(?<!#.*)root\s*=\s*(.*)/, and JS regex `.` cannot
# cross a carriage return, so the leading `#` never reaches the match,
# while WSL's comment skip reads to the next \n (a lone \r is consumed
# with the following character). Newer `open` (wsl-utils based) parses
# line-based, skips `^\s*#` lines, and checks powershell access before
# spawning — it ignores the carrier and falls back to xdg-open, so no
# bridge is needed there. opencode >= 1.18.33 bundles it (open 11.0.4,
# upstream PR #51414): the wrapper and `opk status` skip their bridge
# warnings from that version on — this bridge (and the carrier) only
# serve older opencode pins (opk upgrade-opencode --version).
#
# POSIX sh, SOURCED (never executed) by install.sh and update.sh.
# Callers run as root (or via sudo) — plain file writes are fine. All
# operations are idempotent. No-ops on non-WSL hosts.
#
# Test overrides (same convention as DDEV_WIN_HOSTS / FS_SUDO):
#   OPK_WSL_CONF   the wsl.conf path (default /etc/wsl.conf)
#   OPK_WSL_SUDO   the sudo prefix ("" runs everything unprivileged;
#                  `${OPK_WSL_SUDO-sudo}` — a ":-" would re-substitute sudo)
#   OPK_WSL_FORCE  "1" claims WSL on any host (browser_bridge_is_wsl)
#
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/wsl-browser-bridge.sh.

# Whether this host is WSL (the bridge is inert anywhere else).
# OPK_WSL_FORCE=1 claims WSL for tests on any host.

# Scratch-file registration (review 0.0.39e C3): the rewriting functions
# mktemp their staging files; when sourced by install.sh/update.sh/
# config.sh they register with the host's EXIT/INT/TERM cleanup via
# _tmp_track. The no-op fallback covers standalone/test sourcing (no
# trap there — the normal code paths still remove their own temps).
command -v _tmp_track >/dev/null 2>&1 || _tmp_track() { :; }

# Every staging mktemp below is guarded (#364, PR #363 a A2): set -e
# never reaches them at their real callers — bin/opk is set -u ONLY,
# install.sh/update.sh call browser_bridge_install inside an if-arm
# (set -e is suppressed in the callee), uninstall.sh sets no flags at
# all. A dead TMPDIR must fail loud by itself: a stderr WARNING naming
# mktemp/TMPDIR plus rc 1 through the caller's rc contract, instead of
# an empty-path redirect/cp cascade blaming the wrong step (stderr is
# inherited at every caller — none of them redirects it away).

# _bb_install_conf <src>: atomically replace the wsl.conf carrier
# (0.0.44a V10). Plain `cp` onto /etc/wsl.conf is O_TRUNC+write — a kill
# mid-window truncates the carrier AND the user's foreign settings the
# awk rewrites go to lengths to preserve. Stage BESIDE the target (same
# filesystem) and mv -f (rename(2) is atomic); mode 644 is the canonical
# wsl.conf mode (cp-onto-existing used to preserve the old inode's mode
# implicitly — the rename replaces the inode, so it is set explicitly).
_bb_install_conf() {
    # A user-managed /etc/wsl.conf SYMLINK is never replaced (#965 S3, the
    # tui.json policy): dotfile managers carry the file as a link, and the
    # rename below replaces the link's inode — the kit's only site that
    # silently destroyed such structure (its own policy edits THROUGH a
    # user link: the rc hooks; or skips it: tui.json). Skip loud, rc 1 =
    # the conf was NOT written (the 0.0.45c C4 caller contract), so every
    # route that reaches here — the explicit `opk wsl-add-opencode-1-fix`,
    # the legacy strip on install/update, the uninstall removal — reports
    # the skip through its own failure arm.
    if [ -L "$_bb_conf" ]; then
        printf '%s\n' "  WARNING: $_bb_conf is a symlink — the kit never replaces a user-managed wsl.conf link""\
 (no change written; manage the link target yourself)" >&2
        return 1
    fi
    # Planted-directory gate (#1037, the #1035 W2 class): GNU mv with an
    # existing DIRECTORY at the destination relocates the twin INSIDE it,
    # rc 0 — the flip "succeeds" with no wsl.conf at the name, the
    # failure arm never fires, the staged twin strands inside the
    # planted dir. A directory is not a symlink, so the [ -L ] gate
    # above does not see it. Refuse loud before staging (the gate->op
    # window is the accepted house shape); the probe rides the write's
    # authority (OPK_WSL_SUDO — the #164 rule). No symlink reaches this
    # probe: the [ -L ] gate above refuses every link at the name (the
    # #965 S3 contract), so the [ -d ] link-following semantics — a
    # link-to-directory refuses, a link-to-FILE is replaced (the
    # staged_write S1 contract) — are unreachable here.
    if ${OPK_WSL_SUDO-sudo} test -d "$_bb_conf"; then
        printf '%s\n' "  WARNING: $_bb_conf is a directory — cannot write the wsl.conf carrier into it""\
 (no change written)" >&2
        return 1
    fi
    _bb_stage="$(dirname "$_bb_conf")/.wsl.conf.opk.$$"
    _tmp_track "$_bb_stage"
    # Documented residual (#1232 a S1): an INT/TERM between the cp/
    # chmod/mv span below strands this root-owned fixed-name stage in
    # /etc — the registration above is the no-op fallback (:70) when the
    # lib runs under the trap-less bin/opk dispatcher (the
    # `opk wsl-add-opencode-1-fix` path), and the pid suffix means no
    # later run reuses the name. Mitigation: the window is the
    # seconds-long span of a one-shot opt-in command, the residue is an
    # inert 644 copy of wsl.conf in the root-owned /etc (world-listable;
    # removable by hand as root) — the same disposition family as the
    # openchamber pid-suffix /etc residual (#211 b W8).
    if ${OPK_WSL_SUDO-sudo} cp "$1" "$_bb_stage" &&
        ${OPK_WSL_SUDO-sudo} chmod 644 "$_bb_stage" &&
        ${OPK_WSL_SUDO-sudo} mv -f "$_bb_stage" "$_bb_conf"; then
        return 0
    fi
    ${OPK_WSL_SUDO-sudo} rm -f "$_bb_stage" 2>/dev/null || true
    return 1
}

browser_bridge_is_wsl() {
    [ "${OPK_WSL_FORCE:-0}" = "1" ] && return 0
    grep -qi microsoft /proc/version 2>/dev/null
}

# CRLF-tolerant kit-content probes (issue #968 W12): a Windows-editor
# re-save of /etc/wsl.conf gives every line a trailing CR, which defeats a
# plain `$`-anchored grep — the old gates silently missed the kit block,
# fix re-runs stacked duplicate carriers, and uninstall skipped the conf
# rewrite while the stand-in tree was still dropped (a dangling carrier).
# The probes normalize CR bytes on the READ side only — nothing is
# rewritten. They count with `grep -c` (not -q) and read to EOF: under
# the bash+pipefail callers (install.sh, update.sh) a -q early-exit could
# SIGPIPE the tr member and flip the verdict; -c keeps the same rc
# contract (0 = content found, 1 = absent or no conf).
browser_bridge_carrier_present() {
    _bb_probe_conf="${OPK_WSL_CONF-/etc/wsl.conf}"
    [ -f "$_bb_probe_conf" ] || return 1
    tr -d '\r' 2>/dev/null <"$_bb_probe_conf" |
        grep -c '^# opencode permissions kit browser bridge -- begin$' >/dev/null
}

# Same CRLF pass for the legacy 0.0.36 [opencode-permissions-kit] section.
browser_bridge_legacy_present() {
    _bb_probe_conf="${OPK_WSL_CONF-/etc/wsl.conf}"
    [ -f "$_bb_probe_conf" ] || return 1
    tr -d '\r' 2>/dev/null <"$_bb_probe_conf" |
        grep -c '^\[opencode-permissions-kit\]$' >/dev/null
}

# (Re)insert the kit comment block at the top of /etc/wsl.conf, preserving
# every other line. An existing kit block (any root = value) and the
# legacy 0.0.36 [opencode-permissions-kit] section are removed first —
# the rewrite is idempotent and heals stale root = values and the
# issue-#100 breakage alike.
browser_bridge_write_conf() {
    _bb_libdir="$1"
    _bb_conf="${OPK_WSL_CONF-/etc/wsl.conf}"
    # Guarded (#364): the opk caller is set -u ONLY — nothing aborts
    # here on its own, an empty _bb_tmp would cascade below.
    _bb_tmp="$(mktemp)" || {
        printf '%s\n' "  WARNING: wsl browser bridge: mktemp failed (is \$TMPDIR writable?) —""\
 carrier NOT written, wsl.conf untouched" >&2
        return 1
    }
    _tmp_track "$_bb_tmp"
    # The block below is byte-frozen: the unit tests assert the carrier
    # line's position (line 9 of the file), the block length, and
    # idempotency by byte compare. The carrier line's raw \r (CR before
    # `root =`) is the deliberate hotfix from issue #100 -- do NOT "fix"
    # it away: open@<=10's JS regex cannot cross a CR, so the leading
    # `#` never voids the `root =` match, while WSL skips the whole line
    # as a comment (full story in the header above and
    # docs/reference/files.md).
    {
        printf '%s\n' \
            '# opencode permissions kit browser bridge -- begin' \
            '# Managed by the opencode permissions kit (issues #91, #100). Every line' \
            '# in this block is a comment for WSL -- no section, no key, no effect on' \
            '# WSL itself. The `open` npm package bundled in opencode scans' \
            '# /etc/wsl.conf for the first `root =` line to locate powershell.exe; the' \
            '# carrier line at the end of this block wins that scan and redirects it' \
            '# to the kit stand-in, keeping opencode device logins alive on a' \
            '# hardened /mnt/c. Do not edit -- `opk uninstall` removes this block.'
        printf '# ----------------------------------------------------------------------\rroot = %s/wsl\n' "$_bb_libdir"
        printf '# opencode permissions kit browser bridge -- end\n\n'
    } >"$_bb_tmp" || {
        # Guarded like the mktemp/awk arms (#972 a D3): a failed staging
        # write (ENOSPC class) must not install a partial or carrier-less
        # file. Abort loud, conf untouched.
        printf '%s\n' "  WARNING: wsl browser bridge: carrier block write failed —""\
 carrier NOT written, wsl.conf untouched" >&2
        rm -f "$_bb_tmp" 2>/dev/null || true
        return 1
    }
    if [ -f "$_bb_conf" ]; then
        # Strip a previous kit block (including its trailing blank line)
        # and the legacy 0.0.36 section (header through next header,
        # exclusive), then append the remainder below the fresh block.
        # A block without its end marker stops stripping at the first
        # non-comment line (hand-edited file — never eat foreign content).
        # Guarded like the mktemp above (#935 W2): the awk rc is
        # load-bearing — a dead awk (rc 2 unreadable conf, rc 127 missing
        # awk, a kill mid-append) leaves the staging file carrier-ONLY or
        # partial, and the install below used to run anyway, silently
        # dropping every foreign setting. Abort loud, conf untouched.
        if ! awk '
            in_block {
                if ($0 ~ /^# opencode permissions kit browser bridge -- end\r?$/) { in_block = 0; next }
                # Consumption bound (#211 a F18): the kit block is begin
                # + 7 comments + carrier + end — at most 8 consumed lines
                # before the end marker. A 9th means the marker was
                # hand-destroyed: stop consuming there (foreign comments
                # below a begin marker survive), never eat unbounded.
                blk_n++
                if (blk_n > 8) { in_block = 0; pend_blank = 0; print; next }
                # Hand-edited file, end marker destroyed: exit at the first
                # non-comment line WITHOUT the blank-eater staying armed
                # (0.0.43a F11) — the next blank, if any, belongs to foreign
                # content and must survive ("never eat foreign content").
                if ($0 !~ /^#/) { in_block = 0; pend_blank = 0; print; next }
                next
            }
            /^# opencode permissions kit browser bridge -- begin\r?$/ { in_block = 1; pend_blank = 1; blk_n = 0; next }
            pend_blank == 1 {
                pend_blank = 0
                if ($0 ~ /^\r?$/) next # blank line may carry a CR after a CRLF re-save (#968 W12)
            }
            in_legacy {
                if ($0 ~ /^\[/) { in_legacy = 0; print; next }
                next
            }
            /^\[opencode-permissions-kit\]\r?$/ { in_legacy = 1; next }
            { print }
        ' "$_bb_conf" >>"$_bb_tmp"; then
            printf '%s\n' "  WARNING: wsl browser bridge: awk rewrite failed —""\
 carrier NOT written, wsl.conf untouched" >&2
            rm -f "$_bb_tmp" 2>/dev/null || true
            return 1
        fi
    fi
    _bb_install_conf "$_bb_tmp"
    _bb_rc=$?
    rm -f "$_bb_tmp" 2>/dev/null || true
    # The tmp cleanup must not swallow the install result (0.0.45c C4):
    # rc 1 = the carrier was NOT written — the caller reports failure
    # instead of the old unconditional success.
    return "$_bb_rc"
}

# Deploy the stand-in tree at the path open() computes. <src> is the
# browser-bridge script (files/ tree or deployed library); <libdir> is the
# deployed library root (/usr/local/lib/opencode-permissions-kit).
# Conf-free by design — this touches only kit-owned paths.
browser_bridge_deploy_tree() {
    _bb_src="$1"
    _bb_libdir="$2"
    browser_bridge_is_wsl || return 0
    [ -f "$_bb_src" ] || return 0
    ${OPK_WSL_SUDO-sudo} mkdir -p "$_bb_libdir/wsl/c/Windows/System32/WindowsPowerShell/v1.0"
    # shellcheck disable=SC2174
    ${OPK_WSL_SUDO-sudo} chmod 755 "$_bb_libdir/wsl" "$_bb_libdir/wsl/c" "$_bb_libdir/wsl/c/Windows" \
        "$_bb_libdir/wsl/c/Windows/System32" "$_bb_libdir/wsl/c/Windows/System32/WindowsPowerShell" \
        "$_bb_libdir/wsl/c/Windows/System32/WindowsPowerShell/v1.0"
    ${OPK_WSL_SUDO-sudo} install -m 755 "$_bb_src" \
        "$_bb_libdir/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
}

# xdg_open_real_exists: any real xdg-open on the caller's PATH, ignoring
# /usr/local/bin where the kit's shim symlink lives (0.0.42d S1/C1).
# install, update and status must share ONE never-shadow probe: install
# refuses to deploy while `command -v xdg-open` hits anything, and the
# fixed-path `/usr/bin` checks in update/status let update deploy a shim
# install would have refused (shadowing a real xdg-open in /usr/sbin,
# /snap/bin, ...) and kept a stale green verdict. Deliberately narrower
# than `command -v` (0.0.42f Q1): non-absolute PATH elements are skipped
# (empty entries, "." and relative names — issue #968 W6) — the probe
# must never consider a cwd-installed binary "real", which
# would silently drop a needed shim. Only an absolute directory counts.
xdg_open_real_exists() {
    _xre_dir=""
    _xre_oldifs="$IFS"
    IFS=:
    for _xre_dir in $PATH; do
        case "$_xre_dir" in
            /*) ;;
            *) continue ;;
        esac
        [ "$_xre_dir" = "/usr/local/bin" ] && continue
        if [ -x "$_xre_dir/xdg-open" ]; then
            IFS="$_xre_oldifs"
            return 0
        fi
    done
    IFS="$_xre_oldifs"
    return 1
}

# Strip ONLY the legacy 0.0.36 hyphen section (kit-owned regression
# cleanup, issue #100 — restores WSL's ability to parse the file). Never
# writes anything new; a valid carrier block is left untouched.
browser_bridge_strip_legacy() {
    _bb_conf="${OPK_WSL_CONF-/etc/wsl.conf}"
    [ -f "$_bb_conf" ] || return 0
    # CRLF-tolerant via the shared probe (#968 W12) — a Windows-editor
    # re-save must not hide a legacy section from this strip.
    browser_bridge_legacy_present || return 0
    # Guarded (#364): install.sh/update.sh call this inside an if-arm —
    # set -e is suppressed in this callee, an empty _bb_tmp would
    # cascade into the awk redirect and the cp below.
    _bb_tmp="$(mktemp)" || {
        printf '%s\n' "  WARNING: wsl browser bridge: mktemp failed (is \$TMPDIR writable?) —""\
 legacy section NOT stripped, wsl.conf untouched" >&2
        return 1
    }
    _tmp_track "$_bb_tmp"
    # Guarded (#935 W2): an awk death must not install the staging file —
    # the filter output IS the whole new file here, so a dead awk would
    # replace the conf with empty/partial bytes. Abort loud, conf untouched.
    if ! awk '
        in_legacy {
            if ($0 ~ /^\[/) { in_legacy = 0; print; next }
            next
        }
        /^\[opencode-permissions-kit\]\r?$/ { in_legacy = 1; next }
        { print }
    ' "$_bb_conf" >"$_bb_tmp"; then
        printf '%s\n' "  WARNING: wsl browser bridge: awk strip failed —""\
 legacy section NOT stripped, wsl.conf untouched" >&2
        rm -f "$_bb_tmp" 2>/dev/null || true
        return 1
    fi
    _bb_install_conf "$_bb_tmp"
    _bb_rc=$?
    rm -f "$_bb_tmp" 2>/dev/null || true
    return "$_bb_rc" # rc 1 = strip failed, not stripped (0.0.45c C4)
}

# Deploy the stand-in tree and clean up kit-owned legacy wsl.conf content
# (install.sh/update.sh entry point). Deliberately does NOT write the
# carrier block — that is the user's explicit call (`sudo opk
# wsl-add-opencode-1-fix`, see the consent policy above).
# <files_root> is the kit files/ tree holding
# opencode-permissions-kit-lib/bin/browser-bridge; <libdir> is the deployed
# library root.
browser_bridge_install() {
    _bb_files_root="$1"
    _bb_libdir="$2"
    browser_bridge_is_wsl || return 0
    browser_bridge_deploy_tree "$_bb_files_root/opencode-permissions-kit-lib/bin/browser-bridge" "$_bb_libdir" ||
        return 1
    browser_bridge_strip_legacy
}

# Remove the kit block (and any legacy 0.0.36 section) from /etc/wsl.conf
# and drop the stand-in tree (uninstall). Safe when neither exists.
browser_bridge_remove() {
    _bb_libdir="$1"
    _bb_conf="${OPK_WSL_CONF-/etc/wsl.conf}"
    # CRLF-tolerant via the shared probes (#968 W12): the old `$`-anchored
    # greps went FALSE on a Windows-editor re-save — the rewrite arm was
    # skipped entirely while the tree drop below still ran, leaving a
    # dangling `root = <libdir>/wsl` carrier pointing at deleted files.
    if browser_bridge_carrier_present || browser_bridge_legacy_present; then
        # Guarded (#364): the uninstall caller sets no flags at all —
        # nothing aborts here on its own. The tree drop stays
        # best-effort on this failure too (same shape as the
        # _bb_install_conf arm below): the wsl.conf rewrite is the part
        # that failed; uninstall continues and reports it.
        _bb_tmp="$(mktemp)" || {
            printf '%s\n' "  WARNING: wsl browser bridge: mktemp failed (is \$TMPDIR writable?) —""\
 kit block NOT removed, wsl.conf untouched" >&2
            ${OPK_WSL_SUDO-sudo} rm -rf "${_bb_libdir:?}/wsl" 2>/dev/null || true
            return 1
        }
        _tmp_track "$_bb_tmp"
        # Guarded like the mktemp arm (#935 W2): a dead awk must not run
        # the install — the filter output IS the whole new file here.
        # Abort loud, conf untouched, tree drop stays best-effort.
        if ! awk '
            in_block {
                if ($0 ~ /^# opencode permissions kit browser bridge -- end\r?$/) { in_block = 0; next }
                # Consumption bound (#211 a F18): the kit block is begin
                # + 7 comments + carrier + end — at most 8 consumed lines
                # before the end marker. A 9th means the marker was
                # hand-destroyed: stop consuming there (foreign comments
                # below a begin marker survive), never eat unbounded.
                blk_n++
                if (blk_n > 8) { in_block = 0; pend_blank = 0; print; next }
                # Hand-edited file, end marker destroyed: exit at the first
                # non-comment line WITHOUT the blank-eater staying armed
                # (0.0.43a F11) — the next blank, if any, belongs to foreign
                # content and must survive ("never eat foreign content").
                if ($0 !~ /^#/) { in_block = 0; pend_blank = 0; print; next }
                next
            }
            /^# opencode permissions kit browser bridge -- begin\r?$/ { in_block = 1; pend_blank = 1; blk_n = 0; next }
            pend_blank == 1 {
                pend_blank = 0
                if ($0 ~ /^\r?$/) next # blank line may carry a CR after a CRLF re-save (#968 W12)
            }
            in_legacy {
                if ($0 ~ /^\[/) { in_legacy = 0; print; next }
                next
            }
            /^\[opencode-permissions-kit\]\r?$/ { in_legacy = 1; next }
            { print }
        ' "$_bb_conf" >"$_bb_tmp"; then
            printf '%s\n' "  WARNING: wsl browser bridge: awk rewrite failed —""\
 kit block NOT removed, wsl.conf untouched" >&2
            rm -f "$_bb_tmp" 2>/dev/null || true
            ${OPK_WSL_SUDO-sudo} rm -rf "${_bb_libdir:?}/wsl" 2>/dev/null || true
            return 1
        fi
        _bb_install_conf "$_bb_tmp"
        _bb_rc=$?
        rm -f "$_bb_tmp" 2>/dev/null || true
        # rc 1 = the kit block was NOT removed (0.0.45c C4) — propagate
        # after the tmp cleanup; the tree removal below is best-effort
        # either way (uninstall continues, the failure is reported).
        if [ "$_bb_rc" -ne 0 ]; then
            ${OPK_WSL_SUDO-sudo} rm -rf "${_bb_libdir:?}/wsl" 2>/dev/null || true
            return "$_bb_rc"
        fi
    fi
    ${OPK_WSL_SUDO-sudo} rm -rf "${_bb_libdir:?}/wsl"
}
