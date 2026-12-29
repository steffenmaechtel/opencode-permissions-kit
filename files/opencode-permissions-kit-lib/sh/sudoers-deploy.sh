# shellcheck shell=sh
# opencode permissions kit -- sudoers-deploy.sh
#
# Shared sudoers pipeline — ONE implementation for install.sh, config.sh
# and update.sh (the former triple duplication was a sync hazard on a
# security-critical path: three copies of render + validate + install
# that had to move together). Pipeline:
#
#   1. validate the DEFAULT_USER charset — the username is
#      sed-interpolated into sudoers, an exotic name (e.g. from a
#      hand-edited install.conf) must be rejected before it can
#      corrupt the syntax,
#   2. render the template (s/DEFAULT_USER/<user>/g) into a mktemp
#      scratch file,
#   3. validate the RENDERED file with visudo BEFORE anything is
#      deployed — a broken file in /etc/sudoers.d makes sudo itself
#      refuse to run, and recovering would require non-sudo access
#      (0.0.38 S1),
#   4. install it mode 440 into the kit's CONFDIR, symlink it into
#      /etc/sudoers.d, and remove the pre-0.0.10 legacy SYMLINK
#      (link-target-gated, #748) so only the new name is active.
#
# POSIX sh, SOURCED by install.sh, config.sh, update.sh (checkout copy
# first, deployed LIBDIR fallback — same rules as staged-write.sh) and
# by git-heal-core.sh (deployed LIBDIR copy ONLY — no checkout exists
# at heal time). Never executed directly. SD_SUDO overrides the
# sudo prefix ("" in tests), SD_VISUDO the visudo binary, SD_CONF_DIR
# the kit config dir, SD_SUDOERS_D the sudoers.d directory. Note the
# plain "-": SD_SUDO="" must stay empty, a ":-" would re-substitute
# sudo. visudo itself runs WITHOUT the sudo prefix (0.0.41f Q1): every
# caller runs as root (install/config/update), so the direct call is
# equivalent — tests and non-root harnesses must stub SD_VISUDO.
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/sudoers-deploy.sh.

_sd_sudo() { ${SD_SUDO-sudo} "$@"; }

# sudoers_deploy <template> <default_user>
# Returns 0 on success. Returns 1 with a message on stderr — nothing
# is deployed then — when the user charset is invalid, the template is
# missing, visudo rejects the rendered file, or an install step fails.
# Success messages/logging stay with the CALLER (install / re-render /
# re-deploy wording differs on purpose).
sudoers_deploy() {
    _sd_template="$1"
    _sd_user="$2"
    # Display twin (#1076 pr 3, the ledger's env-seam class — the triage
    # ledger's boundary decision 3): the refusal rows below render the
    # A4 charset strip of the path-shaped seam operands (template path,
    # SD_CONF_DIR/SD_SUDOERS_D dirs). The strip masks backslash, so the
    # echo rows stay byte-safe. Vacuous-today: every shipped caller
    # passes kit-owned paths and the seams ship their kit defaults — the
    # operator-only route (env overrides, a future caller) is why the
    # rows are B, not C. Raw $_sd_template/$_sd_conf/$_sd_d stay the
    # render/check operands; $_sd_user stays raw on the post-gate rows
    # (charset-clean by the gate above, the :97 disposition).
    _sd_template_show="$(printf '%s' "$_sd_template" | tr -c 'A-Za-z0-9_./-' '?')"
    # Display twin (issue #1012 e AE6, the #846 idiom): the REFUSAL row
    # renders the REJECTED value — the one render whose input is
    # unvalidated by definition. The post-gate rows below render the
    # charset-clean value raw by design.
    _sd_user_show="$(printf '%s' "$_sd_user" | tr -d '\000-\037\177')"
    case "$_sd_user" in
        '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.] | ALL)
            # ALL (0.0.41f S3): renders VALID sudoers ("ALL ALL=(opencode)
            # NOPASSWD: …") that widens the grant to every local user —
            # no Unix account can carry that name, so reject it outright.
            # The [.-]*/[.] edge arms (#896 S5, the house idiom every
            # sibling gate carries) are defense in depth at the render:
            # the conf sources gate or empty these shapes upstream
            # (install-core's plan gate, the management trio's sourced
            # gates), and this gate keeps the render honest against any
            # future caller that bypasses them — a shape that reached
            # the sed below would render a dash-leading owner token into
            # /etc/sudoers.d (visudo accepts those tokens; the deployed
            # grant would silently match no account, pr-00900 a X5).
            printf '%s\n' "error: invalid DEFAULT_USER '$_sd_user_show' (allowed: letters, digits, '_', '.', '-';""\
 no leading '-' or '.', no trailing '.'; not 'ALL')" >&2
            return 1
            ;;
    esac
    if [ ! -f "$_sd_template" ]; then
        echo "error: sudoers template not found: $_sd_template_show" >&2
        return 1
    fi
    _sd_conf="${SD_CONF_DIR:-/etc/opencode-permissions-kit}"
    _sd_d="${SD_SUDOERS_D:-/etc/sudoers.d}"
    _sd_conf_show="$(printf '%s' "$_sd_conf" | tr -c 'A-Za-z0-9_./-' '?')"
    _sd_d_show="$(printf '%s' "$_sd_d" | tr -c 'A-Za-z0-9_./-' '?')"
    _sd_tmp=$(mktemp) || {
        # Named-cause mktemp guard (#479 a F18 sweep, the config.sh
        # #431 family): the file-missing arm above is loud — a dead
        # TMPDIR must name the interrupted sudoers render too, not
        # abort with only mktemp's own diagnostic.
        echo "error: mktemp failed (is \$TMPDIR writable?) — sudoers render NOT applied" >&2
        return 1
    }
    # Register for the caller's scratch-cleanup trap (0.0.39e C3) when
    # the caller has one — the explicit rm paths below make the trap a
    # no-op, a missing trap never leaks the temp on the handled paths.
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_sd_tmp"
    fi
    if ! sed -e "s/DEFAULT_USER/$_sd_user/g" "$_sd_template" >"$_sd_tmp"; then
        rm -f "$_sd_tmp" || true
        echo "error: cannot render sudoers template: $_sd_template_show" >&2
        return 1
    fi
    if ! ${SD_VISUDO-/usr/sbin/visudo} -c -f "$_sd_tmp" >/dev/null 2>&1; then
        rm -f "$_sd_tmp" || true
        echo "error: sudoers template failed validation — nothing was deployed (user '$_sd_user')." >&2
        return 1
    fi
    if ! _sd_sudo mkdir -p "$_sd_conf"; then
        rm -f "$_sd_tmp" || true
        echo "error: cannot create $_sd_conf_show (user '$_sd_user')." >&2
        return 1
    fi
    # Planted-directory gate (#1037, the #1035 W2 class): GNU mv with an
    # existing DIRECTORY at the destination relocates the twin INSIDE it,
    # rc 0 — the flip "succeeds" with no sudoers at the name, the failure
    # arm never fires, the staged twin strands inside the planted dir.
    # Refuse loud before staging (the gate->op window is the accepted
    # house shape); the probe rides the write's authority (_sd_sudo —
    # the #164 rule). [ -d ] follows a link-to-directory (that variant
    # refuses too); a link to a FILE is replaced by the flip's mv -f
    # (the staged_write S1 contract).
    if _sd_sudo test -d "$_sd_conf/sudoers"; then
        rm -f "$_sd_tmp" || true
        echo "error: $_sd_conf_show/sudoers is a directory — cannot install sudoers there (user '$_sd_user')." >&2
        return 1
    fi
    # Foreign-name gate (issue #933 S1, the legacy-name target-gate below
    # is the sibling pattern; runs BEFORE the conf-side deploy so a
    # refusal deploys nothing): the bare ln -sf at the end would silently
    # unlink a foreign REGULAR file at the kit's sudoers.d name —
    # realistically an admin's narrowed standalone copy — and re-activate
    # the full grant with no row. Classify at the write's authority
    # (_sd_sudo, the #164 rule): kit-owned = absent, a symlink whose
    # target is exactly this $_sd_conf/sudoers, or a regular file
    # byte-identical to the rendered grant (the openchamber
    # content-divergence shape — an identical copy IS the kit grant, and
    # the flip makes it the kit link again). A directory at the name
    # refuses too (ln -sf would create the link INSIDE it, rc 0 — the
    # #1037 class). Anything foreign survives with a loud refusal and
    # rc 1 — the grant is not active at the kit name and every caller
    # aborts on the rc; the classify->ln gap is the accepted gate->op
    # window.
    _sd_link="$_sd_d/opencode-permissions-kit"
    _sd_link_owned=0
    if _sd_sudo test -L "$_sd_link" 2>/dev/null; then
        if [ "$(_sd_sudo readlink "$_sd_link" 2>/dev/null || true)" = "$_sd_conf/sudoers" ]; then
            _sd_link_owned=1
        fi
    elif ! _sd_sudo test -e "$_sd_link" 2>/dev/null; then
        _sd_link_owned=1
    elif _sd_sudo test -f "$_sd_link" 2>/dev/null &&
        [ "$(_sd_sudo cat "$_sd_link" 2>/dev/null || true)" = "$(cat "$_sd_tmp" 2>/dev/null || true)" ]; then
        _sd_link_owned=1
    fi
    if [ "$_sd_link_owned" -ne 1 ]; then
        rm -f "$_sd_tmp" || true
        echo "error: $_sd_d_show/opencode-permissions-kit is not kit-owned — left untouched;""\
 the kit grant is NOT active at this name (user '$_sd_user')." >&2
        return 1
    fi
    # Stale-stage sweep (#1232 a R1): a signal-stranded root-owned
    # .sudoers.* stage in the conf dir is never cleaned by a later run
    # whose own cleanup runs unprivileged — the direct `./config.sh`
    # invocation runs this script as the invoking user (per-call sudo),
    # so its trap's plain rm cannot reach the entry. Every deploy run
    # therefore sweeps its conf dir's stale stages first, at the write's
    # root authority: UNLINK inside the root-owned dir needs that
    # authority (listing the 0755-typical dir alone would not do,
    # #1232 b S2), and the glob must expand where the unlink can act —
    # the rm runs inside a root shell with the conf dir as ONE quoted
    # positional. rm -rf, not rm -f: a planted .sudoers.* DIRECTORY
    # would otherwise defeat the sweep silently (rm -f on a dir operand
    # fails and the swallow hides it, #1232 b R2); symlink operands
    # still unlink as links. No-match leaves rm the literal pattern,
    # the designed silent no-op. Concurrency (#1232 b R1): the sweep
    # can delete a concurrent deploy's in-flight stage (the mktemp→mv
    # window below) — the victim's cp fails into its loud rc-1 arm and
    # the live sudoers name never matches the glob; deploys are
    # operator-serialized in practice. The statement carries || true
    # (#1232 b C4): a sudo-level failure degrades to the skipped sweep
    # — hygiene by design, never an unnamed abort under the callers'
    # set -eu (sudo's own diagnostic still prints on that path; the
    # sweep itself stays silent, #1232 d D3).
    _sd_sudo sh -c 'rm -rf "$1"/.sudoers.* 2>/dev/null || true' sh "${_sd_conf:?}" || true
    # Atomic replace (0.0.44a V10): `cp` onto the live-referenced sudoers
    # content is O_TRUNC+write — a kill mid-window leaves a truncated
    # sudoers live (the file's own 0.0.38 S1 rationale: broken sudoers.d
    # makes sudo refuse for everyone). Stage INSIDE $_sd_conf (same
    # filesystem, rename(2) is atomic), then mv -f.
    if ! _sd_stage=$(_sd_sudo mktemp "$_sd_conf/.sudoers.XXXXXXXX"); then
        rm -f "$_sd_tmp" || true
        echo "error: cannot stage sudoers in $_sd_conf_show (user '$_sd_user')." >&2
        return 1
    fi
    # Twin of the render-temp registration above (#1013 a A1 shape,
    # issue #1174): the stage is root-owned (mktemp ran through
    # _sd_sudo) inside the root-owned conf dir. The registration covers
    # the ROOT-run contexts (install.sh/update.sh, and `opk config`
    # which re-execs as root) — their trap's rm reaches the entry. The
    # direct `./config.sh` invocation runs this script as the invoking
    # user, whose trap's plain rm cannot reach a root-owned entry —
    # that flow, and every other context, is covered by the stale-stage
    # sweep at deploy start above (#1232 a R1), not by this registry;
    # a trap-less sourcing context keeps both a no-op.
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_sd_stage"
    fi
    if ! _sd_sudo cp "$_sd_tmp" "$_sd_stage" ||
        ! _sd_sudo chmod 440 "$_sd_stage" ||
        ! _sd_sudo mv -f "$_sd_stage" "$_sd_conf/sudoers"; then
        rm -f "$_sd_tmp" || true
        # Best-effort cleanup, completed with || true (#1232 d D2): the
        # named refusal row below carries the failure; a sudo-level
        # failure of the cleanup itself degrades to the skipped rm
        # (the strand is the #1232 a R1 class the deploy-start sweep
        # heals on the next run), never an unnamed abort.
        _sd_sudo rm -f "$_sd_stage" 2>/dev/null || true
        echo "error: cannot install sudoers to $_sd_conf_show (user '$_sd_user')." >&2
        return 1
    fi
    rm -f "$_sd_tmp" || true
    if ! _sd_sudo ln -sf "$_sd_conf/sudoers" "$_sd_d/opencode-permissions-kit"; then
        echo "error: cannot link sudoers into $_sd_d_show (user '$_sd_user')." >&2
        return 1
    fi
    # Remove the pre-0.0.10 sudoers SYMLINK so only the new name is
    # active — link-target-gated like the uninstall twin (uninstall-core's
    # un_sudoers_remove; #746 round a A1 / #748): the bare name is
    # generic, so only a symlink pointing into the legacy conf dir is
    # kit-owned; a foreign file at the name survives every
    # install/update. The probe runs at the rm's authority (#198 a W1:
    # /etc/sudoers.d can be 0750 on hardened hosts); a failed legacy rm
    # notes loudly but never aborts the (already completed) deploy.
    if _sd_sudo test -L "${_sd_d:?}/opencode" 2>/dev/null; then
        case "$(_sd_sudo readlink "${_sd_d:?}/opencode" 2>/dev/null || true)" in
            /etc/opencode/*)
                if ! _sd_sudo rm -f "${_sd_d:?}/opencode"; then
                    echo "note: could not remove the legacy sudoers symlink ${_sd_d_show}/opencode — remove it manually." >&2
                fi
                ;;
            *)
                echo "note: ${_sd_d_show}/opencode is not kit-owned — left untouched." >&2
                ;;
        esac
    elif _sd_sudo test -e "${_sd_d:?}/opencode" 2>/dev/null; then
        echo "note: ${_sd_d_show}/opencode is not kit-owned — left untouched." >&2
    fi
    return 0
}
