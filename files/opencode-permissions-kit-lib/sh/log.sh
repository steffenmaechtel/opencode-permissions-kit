#!/bin/sh
# opencode permissions kit -- log.sh
# Shared audit log for every kit script that changes the system. Sourced
# (not executed) by install.sh / update.sh / config.sh / uninstall.sh.
# Without it the kit still works — logging is best-effort and never
# breaks the calling script.
#
# Location:  /var/log/opencode-permissions-kit/opencode-permissions-kit.log
#   - dir root:<default-user-group> mode 750, file root:<default-user-group>
#     mode 640 (the 'opencode' user must NOT be able to read it — it documents
#     the very restrictions that are applied against that user; the default
#     user / kit admin may read it via their primary group)
#   - size-based self-rotation: 1 MB -> .1 .. .5, no external logrotate
#   - one line per event:  <ISO-timestamp> [<script-name>] <message>
#     (a dry-run record — the caller's DRY_RUN=true — carries a "[DRY] "
#     prefix before the message)
#
# Usage (from a kit script):
#   . /usr/local/lib/opencode-permissions-kit/sh/log.sh
#   log "created user opencode"
#   log "setfacl deny on 42 files under /var/www/vhosts/foo"

LOG_DIR="/var/log/opencode-permissions-kit"
LOG_FILE="$LOG_DIR/opencode-permissions-kit.log"
LOG_MAX_BYTES=1048576
LOG_KEEP=5

log_init() {
    mkdir -p "$LOG_DIR" 2>/dev/null || return 1
    # Only attempt the file setup when we can actually write the directory.
    # Guards against the shell's own "Permission denied" noise on failed
    # redirects (e.g. uninstall running as the default user).
    [ -w "$LOG_DIR" ] || return 1
    # Grant read access to the default user (the kit admin) via its primary
    # group. The 'opencode' user is never a member of that group, so it stays
    # locked out while the admin can read the log without sudo. Falls back to
    # root-only when no config/user is resolvable.
    LOG_GROUP="root"
    # OPK_INSTALL_CONF overrides the conf path for tests (same
    # convention as bin/opk). The read quote-strips like the
    # DOCTOR_USER idiom (#786): a hand-quoted DEFAULT_USER must still
    # resolve the admin group — unstripped the id lookup failed and
    # the log dir degraded to root:root 750 (admin write access lost,
    # swallowed by || true).
    conf="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    if [ -f "$conf" ]; then
        default_user=$(sed -n 's/^DEFAULT_USER=//p' "$conf" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
    fi
    # Shape-gate the conf value (#860 F19, the ddev-as-opencode
    # sibling idiom): an option-shaped value (`-n`) makes the
    # `id -u` probe below parse the value as a FLAG and pass with
    # the CALLER's identity — LOG_GROUP then becomes the caller's
    # group instead of the admin's. A shape-invalid value takes the
    # same root fallback as an unresolvable one; silent, like every
    # arm of this best-effort helper (log_init runs per log() call).
    case "${default_user:-}" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.]) default_user="" ;;
    esac
    if [ -n "${default_user:-}" ] && id -u "$default_user" >/dev/null 2>&1; then
        LOG_GROUP=$(id -gn "$default_user")
    fi
    chown "root:$LOG_GROUP" "$LOG_DIR" 2>/dev/null || true
    chmod 750 "$LOG_DIR" 2>/dev/null || true
    if [ ! -f "$LOG_FILE" ]; then
        # Create with the final mode right away — `: >` would create the
        # file with the process umask first (world-readable for a beat).
        install -m 640 /dev/null "$LOG_FILE" 2>/dev/null || return 1
    fi
    chown "root:$LOG_GROUP" "$LOG_FILE" 2>/dev/null || true
    chmod 640 "$LOG_FILE" 2>/dev/null || true
}

log_rotate() {
    # Generated-name disposition (issue #1038, deliberately not done):
    # the rotation mv's below are best-effort by design — a directory
    # planted at a LOG_FILE.N rotation name absorbs the mv (rc 0, that
    # generation nested inside it, one generation of log lost). The
    # chained .N legs carry 2>/dev/null, the final leg || true; a
    # genuine chained-mv failure would propagate to a set -e caller
    # (near-unreachable: same-dir root rename after a passed [ -f ]).
    # Planting requires root (LOG_DIR is root-owned 750; the same uid
    # runs the rotation), the loss self-heals — the >> append below
    # recreates the file within the same log() call (umask mode until
    # the next call's chown/chmod 640) — and a [ -d ] pre-gate per
    # generation name would put root-privilege probes on the log() hot
    # path for a root-only, no-exec-vector, log-loss-only hazard —
    # accepted residual.
    [ -f "$LOG_FILE" ] || return 0
    # stderr-first redirect order (#1009): the size probe's fallback arm
    # is an unreadable/missing LOG_FILE — redirections apply
    # left-to-right, a trailing 2>/dev/null would leak the open error.
    size=$(wc -c 2>/dev/null <"$LOG_FILE" || echo "0")
    [ "${size:-0}" -lt "$LOG_MAX_BYTES" ] && return 0
    i=$LOG_KEEP
    while [ "$i" -gt 1 ]; do
        j=$((i - 1))
        [ -f "$LOG_FILE.$j" ] && mv -f "$LOG_FILE.$j" "$LOG_FILE.$i" 2>/dev/null
        i=$j
    done
    mv -f "$LOG_FILE" "$LOG_FILE.1" 2>/dev/null || true
}

log() {
    log_init || return 0
    log_rotate
    ts=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date +%Y-%m-%dT%H:%M:%S)
    tag=${0##*/}
    # Dry-run records carry a [DRY] mark (#961 U3): a --dry-run run
    # changes nothing, so an unqualified entry would sit in the
    # persistent trail as an outcome record ("removed") for an op that
    # never ran — the file's own rule is the outcome, not the intent
    # (#211 c W1). Marked instead of suppressed: the dry run stays
    # auditable and the auditor can filter [DRY]. Plain shell variable
    # set by the sourcing shell's arg loop (management/uninstall.sh);
    # unset or false in every other caller, plain format.
    dry_prefix=""
    case "${DRY_RUN:-}" in true) dry_prefix="[DRY] " ;; esac
    # Channel scrub (issue #1076 pr 1, maintainer-approved 2026-12-16):
    # the MESSAGE and the TAG are scrubbed HERE with the C0+DEL value
    # idiom (agent/conventions.md "Render-strip range") instead of
    # twin-per-row at the call sites — no kit file writes $LOG_FILE
    # directly, so one scrub arms every current log row and every future
    # one; an LF in a value must not split the one-line-per-event
    # contract (this file's own format rule, the header above). C1
    # (0x80-0x9F) stays the accepted byte-strip residual of the same
    # decision. Degradation (degrade-to-raw): when tr is unavailable the
    # RAW line lands — record preservation beats byte hygiene (the #995
    # W6 precedent; printf stays the renderer either way, values as
    # arguments, never the format). Hot path: log() already forks for
    # its externals on every call (date, wc, the log_init chown/chmod
    # pair — plus the conf reads when a conf exists) — the two tr forks
    # are marginal next to that.
    _log_msg="$(printf '%s' "$*" | tr -d '\000-\037\177' 2>/dev/null)" || _log_msg="$*"
    _log_tag="$(printf '%s' "$tag" | tr -d '\000-\037\177' 2>/dev/null)" || _log_tag="$tag"
    printf '%s [%s] %s%s\n' "$ts" "$_log_tag" "$dry_prefix" "$_log_msg" >>"$LOG_FILE" 2>/dev/null || true
}
