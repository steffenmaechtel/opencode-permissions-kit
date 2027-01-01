# shellcheck shell=sh
# opencode permissions kit -- uninstall-core.sh
#
# The uninstall run's section logic (issue #346, wave 4): every removal
# section of management/uninstall.sh as functions -- pure code movement,
# user-visible output byte-identical (the entry calls them in the former
# statement order; --debug xtrace adds the sourcing/call lines --
# diagnostics, not output). Sourced (never executed) by uninstall.sh via
# a candidate list
# like update.sh's UPDATE_CORE -- checkout-first (readlink -f-resolved
# $0 → ../sh, the checkout or the DEPLOYED tree `opk uninstall` execs), then the
# deployed $LIBDIR fallback, loud abort when both miss (the #165 class:
# no silent section drops). This differs DELIBERATELY from install.sh's
# kit_source-without-fallback: install.sh never runs from the installed
# tree (re-deploys go through update.sh), while uninstall.sh regularly
# runs from the deployed library -- update.sh's resolver shape is the
# honest model here.
#
# POSIX sh, no top-level side effects (definitions and comments only).
# The functions run in the CALLER's shell (uninstall.sh sets no set -e)
# and read the globals the entry sets before the section calls: YES,
# DRY_RUN (arg loop), DEFAULT_USER, OPENCODE_USER (initialized
# "opencode"), OPENCODE_GROUP, RED/GREEN/YELLOW/NC, DEBUG (trace).
# un_context_load re-stamps OPENCODE_USER/OPENCODE_GROUP (install.conf
# + the shape gate) and resolves UN_OC_UID/UN_OC_GID/UN_DEV_GROUP/
# UN_DEV_GID -- the later sections read those (the id capture precedes
# userdel on purpose, issue #74). un_projects_revert additionally reads
# UNINSTALL_PROJECTS_CONF (the entry sets it and guards the call with
# the conf's existence check). un_rc_q maintains the shared
# _un_partial/_un_revert_failed state every section resets and closes
# over. Functions here call the entry's helpers (trace; log -- the
# entry's stub or its sourced sh/log.sh) and the entry-sourced sh/ libs
# (browser_bridge_remove from sh/wsl-browser-bridge.sh, agent_home_sane
# and dev_home_sane from sh/staged-write.sh -- stub-or-real per the
# entry's candidate loops), plus externals (sudo, id, getent, find, setfacl, chmod ...).
#
# The wrapped sections are NOT new logic: their bodies are the exact
# blocks tests/unit/test-uninstall.sh used to extract by anchors (#346
# wave 4 pays #396 back -- the pins source this lib and call the
# functions); bodies keep the block content with 4 spaces more indent,
# nothing else moved. un_projects_revert keeps its loop verbatim at the
# former nesting (the entry's `if [ -f ... ]` guard equals the
# function's base indent).

prompt_yn() {
    # prompt_yn "message" default
    # Returns "y" or "n"
    # Prompt convention: agent/conventions.md — [Y/n] / [y/N],
    # default as capital letter, Enter accepts it; unknown input
    # falls back to the default (issue #187 A — same semantics as
    # ui.sh's ui_confirm since the 0.0.44a V17 fix; this standalone
    # sibling was missed by that sweep). EOF is the exception since
    # #822 U8: a read that FAILS (Ctrl-D, exhausted stdin) resolves
    # to "n" — never to a y default; at the y-default destructive
    # sites the old default-resolution consented a storage-wide
    # revert from a key that was never pressed. The un-prefixed
    # reads trim edge whitespace — the shared answer pipeline since
    # #189 a W2 (a padded " y" is an explicit y in every
    # implementation).
    local msg="$1" default="$2"
    local hint="[y/N]"
    [ "$default" = "y" ] && hint="[Y/n]"
    if [ "$YES" = true ]; then
        trace "prompt '$msg' -> yes (--yes)"
        echo "y"
        return
    fi
    if ! [ -t 0 ] && ! (exec </dev/tty) 2>/dev/null; then
        echo "${RED}No terminal available. Run interactively or use --yes to skip prompts.${NC}" >&2
        exit 1
    fi
    printf '  %s %s ' "$msg" "$hint" >&2
    trace "prompt '$msg': waiting for input"
    answer=""
    # stderr-first redirect order (#1009): redirections apply left-to-right —
    # a trailing 2>/dev/null cannot silence the shell's own /dev/tty open
    # error on the no-terminal arm this read falls back from.
    if ! read -r answer 2>/dev/null </dev/tty; then
        if ! read -r answer; then
            # EOF (Ctrl-D, exhausted stdin) is never a consent (#822 U8):
            # the old empty-answer resolution took the DEFAULT — at the
            # y-default destructive sites (the pointer revert, the
            # audit-log deletion) a key that was never pressed answered
            # yes (V1 probed: one ^D at the revert prompt answered y).
            # Enter (an empty line that read SUCCEEDS on) still takes
            # the default (agent/conventions.md); only the read FAILURE
            # resolves to n — the update deploy gate's #818 a U2 shape
            # ("an answer that never arrived is not consent").
            echo "" >&2
            trace "prompt '$msg': EOF — declined"
            echo "n"
            return
        fi
    fi
    trace "prompt '$msg': got '$answer'"
    # \r stripped since #818 e U1: read's IFS trim misses carriage
    # returns — a CRLF decline `n\r` was unknown input and resolved to
    # the default (consent at the y-default sites: the pointer revert
    # and the audit-log deletion; conventions' trimming promise). The
    # ui_confirm twin carries the same strip.
    answer=$(echo "$answer" | tr '[:upper:]' '[:lower:]' | tr -d '\r')
    [ -z "$answer" ] && answer="$default"
    case "$answer" in
        y | yes) echo "y" ;;
        n | no) echo "n" ;;
        *) [ "$default" = "y" ] && echo "y" || echo "n" ;;
    esac
}

# Direct invocation only — no eval, no `sh -c` (agent/conventions.md).
# Output and failures are silenced (the former "cmd 2>/dev/null || true"
# call sites — best-effort cleanup). pr-00263 e W3: the unsilenced run()
# helper was removed here — its last two callers went to un_rc_q (#246
# site 7); run_q keeps its callers.
run_q() {
    if [ "$DRY_RUN" = true ]; then
        echo "  [DRY] $*"
    else
        "$@" >/dev/null 2>&1 || true
    fi
}

# rc-observing runner for the per-root revert loop (#218) and the
# config-dirs removal (#243 a S1/S2): run_q ends in `|| true` by
# design, so a closing log could claim "reverted + removed" over ops
# that failed (revert loop: find-chown, setfacl x2, chmod g-s — four
# call sites, six invocations when both gids are known). Same [DRY]
# echo and same silence as run_q, but a failure records the op label
# in the caller's partial list — the closing log then degrades to
# PARTIALLY with the failed ops named, plus a stderr WARN and a
# FAILED log line where the caller arms them (gpasswd/userdel arm
# pattern, #211 b W1/c W1; f W2 naming form). Label first, command
# after. Renamed from un_revert_q (#243 b Q4): it observes rc for the
# revert loop AND the config-dirs removal — the name must not claim
# "revert" only.
un_rc_q() { # <op label> <command...>
    _un_rc_label="$1"
    shift
    if [ "$DRY_RUN" = true ]; then
        echo "  [DRY] $*"
    elif ! "$@" >/dev/null 2>&1; then
        _un_revert_failed=1
        _un_partial="${_un_partial:+$_un_partial, }$_un_rc_label failed"
    fi
}

# Shape-gate the conf value (#243 e X1, tightened #243 f X1):
# install.conf is root-owned but hand-editable, and the writer stamps
# a literal here (install.sh sets OPENCODE_USER="opencode" and its
# conf heredoc carries that literal — the writer's charset gate
# covers DEFAULT_USER, not this name). A shape-invalid value (e.g. a
# trailing slash) would silently defang the agent-home refusal in the
# project loop and the agents-backup walk below — fall back to the
# canonical literal, loudly. Charset: the writer's conservative set
# MINUS leading dot/hyphen and trailing dot (deliberate divergence
# from writer parity, #243 f X1): `.`, `..`, `opencode.`, `-x`, `--`
# are not agent names, and a leading `-` is also an option-injection
# shape into the id/userdel argv below; the writer never produces
# any of them, so no legit value is refused. A merely DIFFERENT
# valid name still passes by design (the conf is the source of truth
# for a customized agent; the mismatch residual is recorded in the
# review chain, snapshot f).
# (Wrapped as a function for unit pinning, #346 wave 4; called by
# un_context_load right after install.conf is read.)
un_opencode_user_gate() {
    case "$OPENCODE_USER" in
        '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            # pr-00263 a F9: sanitized echo — a corrupted value (newline/
            # escape bytes) must not forge transcript lines.
            _ou_bad="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
            echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ou_bad') — falling back to 'opencode'" >&2
            OPENCODE_USER=opencode
            ;;
    esac
}

# un_developer_user_gate: shape-gate DEFAULT_USER (the #835 W2 sibling
# of un_opencode_user_gate, one gate at load covering EVERY downstream
# consumer: the id -gn/-g probes in un_context_load, the getent home
# lookup, the sudo -u gitconfig arms, the gpasswd/chown reverts).
# Threat model: install.conf is root-owned but hand-editable; the
# writer's charset gate allows a leading '-', which is the
# option-argv shape (`id -gn --help` answers with usage, a dash-leading
# value can steer flags). Charset: the gate's conservative set,
# leading/trailing dot and leading hyphen refused. Invalid (non-empty)
# → the loud non-fatal degrade: the value EMPTIES (there is no
# canonical developer literal to fall back to), the diagnostic prints
# the SANITIZED value (the pr-00263 a F9 shape), and the downstream
# missing-name arms skip loudly (recorded skips, no silent
# wrong-operand). An empty value stays untouched: no conf line and the
# entry's whoami default are the normal shapes.
un_developer_user_gate() {
    [ -n "${DEFAULT_USER:-}" ] || return 0
    case "$DEFAULT_USER" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _ud_bad="$(printf '%s' "$DEFAULT_USER" | tr -c 'A-Za-z0-9_.-' '?')"
            echo "WARN: invalid DEFAULT_USER value in install.conf ('$_ud_bad') — developer-addressed steps will skip" >&2
            DEFAULT_USER=""
            ;;
    esac
}

# install.conf sourcing + sharing-group/kit-id context: the entry
# calls this before the first prompt (see the body comments).
un_context_load() {
    # install.conf (canonical path since 0.0.10) — read by single-key
    # extraction, never a whole-file source (#973 A3 + #967 D9, the
    # class close): sourced bytes are SHELL (a metachar line executed
    # in this uninstall run), and with no pre-set of the consumed keys
    # a CALLER-EXPORTED name survived a conf lacking the key — the
    # user-addressed arms below (id -gn, getent, gpasswd/chown reverts)
    # then addressed the exported name (the A3 seam; the normal
    # `sudo opk uninstall` path strips the env via env_reset, the
    # direct root-side call does not). The pre-inits are the
    # not-stamped shape; the extraction assigns each key what the conf
    # stamps — the gates below still shape-check the values. Idiom
    # mirror: sh/handover-core.sh _ho_getconf (last stamp wins, quotes
    # stripped — the #786 class gate).
    # OPK_INSTALL_CONF overrides the path for tests (the bin/opk /
    # doctor.sh seam convention; #1172 U3, the pr-01165 round-1 seam gap).
    INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    OPENCODE_USER="opencode"
    DEFAULT_USER=""
    OPENCODE_GROUP=""
    _unc_get() { sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"; }
    # -r joins -f (#946, the resolver class): a mode-000 conf takes
    # the unreadable WARN arm and the defaults apply (the
    # maximally-robust uninstall doctrine); the helper's 2>/dev/null
    # serves the check→read race (a permission flip between the -r
    # probe and the sed), not the mode-000 case.
    if [ -f "$INSTALL_CONF" ] && [ -r "$INSTALL_CONF" ]; then
        trace "reading $INSTALL_CONF"
        _unc_v="$(_unc_get OPENCODE_USER)"
        [ -n "$_unc_v" ] && OPENCODE_USER="$_unc_v"
        _unc_v="$(_unc_get DEFAULT_USER)"
        [ -n "$_unc_v" ] && DEFAULT_USER="$_unc_v"
        _unc_v="$(_unc_get OPENCODE_GROUP)"
        [ -n "$_unc_v" ] && OPENCODE_GROUP="$_unc_v"
        unset _unc_v
    elif [ -f "$INSTALL_CONF" ]; then
        echo "WARN: install.conf exists but is not readable for this user — proceeding with defaults" >&2
    fi
    un_opencode_user_gate
    un_developer_user_gate
    # Sharing group: the opencode user's own usergroup; prefer the live
    # value. Shape gate first (#932 sweep, the sourced-fallback sibling
    # contract): a garbage-shaped conf group feeds the gpasswd -d and
    # chown revert operands below when the live probe cannot override —
    # fall back to the canonical literal, sanitized WARN. An EMPTY value
    # keeps its silent fallback arm (the absent-key shape, no WARN —
    # only corruption warns).
    case "${OPENCODE_GROUP:-}" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _un_og_bad="$(printf '%s' "${OPENCODE_GROUP:-}" | tr -c 'A-Za-z0-9_.-' '?')"
            echo "WARN: invalid OPENCODE_GROUP value in install.conf ('$_un_og_bad') — falling back to 'opencode'" >&2
            OPENCODE_GROUP=opencode
            ;;
    esac
    OPENCODE_GROUP="${OPENCODE_GROUP:-opencode}"
    LIVE_GROUP="$(id -gn "$OPENCODE_USER" 2>/dev/null || true)"
    if [ -n "$LIVE_GROUP" ]; then
        OPENCODE_GROUP="$LIVE_GROUP"
    fi
    # Kit-user ids, captured BEFORE the user removal below: once userdel ran,
    # project files still owned by opencode carry an ORPHANED uid — the
    # ownership revert in the project section below can only match those
    # numerically (issue #74). UN_DEV_GROUP feeds the chown revert (the
    # developer's own login group — the kit's sharing group dies with the
    # opencode user); the ACL revert uses the NUMERIC gids below (0.0.42g
    # D3: names can stop resolving mid-run, gids never do).
    UN_OC_UID=$(id -u "$OPENCODE_USER" 2>/dev/null || true)
    UN_OC_GID=$(id -g "$OPENCODE_USER" 2>/dev/null || true)
    UN_DEV_GROUP=$(id -gn "$DEFAULT_USER" 2>/dev/null || true)
    # Numeric fallback for the ACL qualifiers (0.0.42f C2): setfacl -x parses
    # `g:<name>` at parse time and dies wholesale (rc 2) on an empty or
    # unresolvable name — a numeric gid never needs resolution.
    UN_DEV_GID=$(id -g "$DEFAULT_USER" 2>/dev/null || true)
    # Display copies for the trace row below (#931, the #872 user-facing
    # twin): the rendered names are charset-scrubbed — uniform with the
    # converted user-facing rows. Only the conf-arm spellings pass the
    # negated-class user gates above; the LIVE values that normally
    # render (OPENCODE_GROUP's id -gn override, UN_DEV_GROUP) never pass
    # any gate, so the scrub is their primary defense on this
    # DEBUG-gated row. The raw values stay the id/chown operands.
    _un_ocu_disp="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
    _un_og_disp="$(printf '%s' "$OPENCODE_GROUP" | tr -c 'A-Za-z0-9_.-' '?')"
    _un_dg_disp="$(printf '%s' "$UN_DEV_GROUP" | tr -c 'A-Za-z0-9_.-' '?')"
    trace "OPENCODE_USER=$_un_ocu_disp OPENCODE_GROUP=$_un_og_disp uid=$UN_OC_UID gid=$UN_OC_GID""\
 devgroup=$_un_dg_disp devgid=$UN_DEV_GID"
}

# Sudoers + legacy sudoers/conf removal section.
un_sudoers_remove() {
    echo ""
    echo "--- Removing sudoers ---"
    _un_partial=""
    _un_revert_failed=0
    # Kit-ownership gate (pr-01110 a F2, the install/update foreign-name
    # gate's uninstall twin; pr-01110 b B6 adds the sudo-health probe and
    # b B2 widens the kit-shaped target).
    # B6 first — the probes below cannot distinguish "absent" from "sudo
    # itself failed"; a broken sudo would leave an ACTIVE kit grant
    # behind silently (the class the legacy gate's comment names). A
    # failing probe here means sudo is unusable OR the drop-in dir is
    # absent (exotic sudo builds): either way the names cannot be
    # assessed — route to the loud WARN instead of the quiet absent path
    # (pr-01110 c C11 widens the wording to both causes). Recorded
    # residual (pr-01110 d D1, both outcomes named pr-01110 e Q2): the
    # verdict covers only THIS probe — a sudo flaking mid-section either
    # answers the later probes false (quiet absent) or, flaking between
    # the -L probe and readlink, yields an empty target that lands in
    # the foreign-symlink arm (a misleading verdict on the kit's own
    # grant — nothing is removed, but assess manually rather than
    # trusting the row); the window is one section of one command, and
    # the structural fix (one shared verdict for the whole section)
    # would re-open the round-b gate shape.
    if ! sudo test -d /etc/sudoers.d 2>/dev/null; then
        echo "WARN: /etc/sudoers.d is missing or sudo is unusable — the kit sudoers.d""\
 names could not be assessed; assess them manually" >&2
        log "sudoers.d names NOT assessed: probe failed (sudo or missing dir)"
    # Kit-shaped = a symlink whose target is a sudoers file inside some
    # conf dir (anchored */sudoers): the default deploy writes
    # CONFDIR/sudoers, an SD_CONF_DIR-override deploy writes
    # <override>/sudoers — both are this kit's links, and an override
    # cohort's ACTIVE grant must not survive uninstall mislabeled as
    # foreign (b B2). Removing such a link never removes its target
    # file, so the foreign-content harm class the gate guards (an
    # admin's narrowed standalone COPY — a regular file) stays closed by
    # the -L arm. Accepted trade (pr-01110 c C9): an admin's RE-POINTED
    # narrowed grant via symlink (target <dir>/sudoers) is removed with
    # the same arm — removing a link never removes its target file, and
    # the override cohort's live grant must not survive uninstall. The
    # probes ride the rm's authority (sudo — the #198 a W1 rule:
    # /etc/sudoers.d is 0750 on hardened hosts).
    elif sudo test -L /etc/sudoers.d/opencode-permissions-kit; then
        _un_sd_target="$(sudo readlink /etc/sudoers.d/opencode-permissions-kit 2>/dev/null || true)"
        case "$_un_sd_target" in
            */sudoers)
                un_rc_q "rm sudoers" sudo rm -f /etc/sudoers.d/opencode-permissions-kit
                if [ -z "$_un_partial" ]; then
                    echo "sudoers removed."
                    log "sudoers removed: /etc/sudoers.d/opencode-permissions-kit"
                else
                    # Display twin (#1076 pr 1, the Tier-B echo family): the WARN
                    # renders $_un_partial — a comma+space joined list of kit-defined
                    # step labels (the un_rc_q accumulation; a live hostile value
                    # enters only via assignment drift), so the C0+DEL value idiom,
                    # NOT the A4 path strip (A4 masks every inter-label space — the
                    # #1085 roots-list lesson). Clean kit labels pass unchanged. The
                    # raw value stays the log row's currency: the log() channel
                    # scrub (this wave) covers the log arm.
                    _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                    echo "WARN: sudoers removal failed ($_un_partial_disp) — remove manually: /etc/sudoers.d/opencode-permissions-kit" >&2
                    log "sudoers removal FAILED ($_un_partial)"
                fi
                ;;
            *)
                echo "WARN: /etc/sudoers.d/opencode-permissions-kit is a foreign symlink — left untouched" >&2
                log "sudoers.d name NOT removed: /etc/sudoers.d/opencode-permissions-kit not kit-owned"
                ;;
        esac
    elif sudo test -e /etc/sudoers.d/opencode-permissions-kit; then
        echo "WARN: /etc/sudoers.d/opencode-permissions-kit is not kit-owned — left untouched" >&2
        log "sudoers.d name NOT removed: /etc/sudoers.d/opencode-permissions-kit not kit-owned"
    fi

    # Legacy pre-0.0.10 kit names (0.0.43a F5): kits before v0.0.10 wrote
    # /etc/sudoers.d/opencode -> /etc/opencode/sudoers and kept their conf
    # under /etc/opencode/. `opk update` refuses pre-0.0.29, so that cohort
    # can never have migrated names — leaving the legacy symlink behind
    # keeps an ACTIVE kit sudoers grant alive after "Uninstall complete."
    # Marker-gated (the name /etc/sudoers.d/opencode is generic): only a
    # symlink pointing into the legacy conf dir is kit-owned.
    # #198 a W1: the symlink probe + readlink run at the rm's authority
    # (sudo) — /etc/sudoers.d is 0750 on hardened hosts, and a developer-
    # blind dir must not hide an ACTIVE kit grant from removal (same class
    # as the issue #164 openchamber gates).
    if sudo test -L /etc/sudoers.d/opencode; then
        _un_leg_link="$(sudo readlink /etc/sudoers.d/opencode 2>/dev/null || true)"
        case "$_un_leg_link" in
            /etc/opencode/*)
                _un_partial=""
                _un_revert_failed=0
                un_rc_q "rm legacy sudoers symlink" sudo rm -f /etc/sudoers.d/opencode
                if [ -z "$_un_partial" ]; then
                    echo "Legacy sudoers symlink removed (/etc/sudoers.d/opencode)."
                    log "legacy sudoers symlink removed: /etc/sudoers.d/opencode"
                else
                    # Display twin (#1076 pr 1 — the sudoers WARN comment).
                    _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                    echo "WARN: legacy sudoers symlink removal failed ($_un_partial_disp)" >&2
                    log "legacy sudoers symlink removal FAILED ($_un_partial)"
                fi
                ;;
            *)
                # Display twin (#1076 pr 1): the link target is readlink
                # read-back of a root-owned name — the operator must see
                # what is really there, so C0+DEL (A4 would '?'-mask
                # foreign path bytes). printf-side renderer: the strip
                # keeps backslash and dash echo would re-materialize
                # text-spelled escapes (#1083 a A1; #1088 a A1).
                _un_leg_link_disp="$(printf '%s' "$_un_leg_link" | tr -d '\000-\037\177')"
                printf '%s\n' "/etc/sudoers.d/opencode -> $_un_leg_link_disp is not kit-owned — left untouched."
                ;;
        esac
    elif sudo test -e /etc/sudoers.d/opencode; then
        # sudo-probed like every other probe in this gate (the #198 a W1
        # rule; pr-01110 c C3): a developer-authority [ -e ] on a 0750
        # dir answers false and, with broken sudo, printed the false
        # "not a kit symlink" verdict below — with sudo broken the
        # section-level health WARN above has already named the state.
        echo "/etc/sudoers.d/opencode exists but is not a kit symlink — left untouched."
    fi
    # Legacy conf dir: remove only the files pre-0.0.10 kits created there,
    # then the dir itself only if that emptied it — foreign content under
    # /etc/opencode survives.
    if [ -d /etc/opencode ]; then
        _un_partial=""
        _un_revert_failed=0
        for _un_leg in sudoers install.conf projects.conf setup.conf; do
            un_rc_q "rm legacy conf: /etc/opencode/$_un_leg" sudo rm -f "/etc/opencode/$_un_leg"
        done
        if [ "$DRY_RUN" = true ]; then
            echo "  [DRY] sudo rmdir /etc/opencode (only if empty)"
        elif [ -n "$_un_partial" ]; then
            # Display twin (#1076 pr 1 — the sudoers WARN comment).
            _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
            echo "WARN: legacy conf removal failed ($_un_partial_disp) — /etc/opencode kept, remove manually" >&2
            log "legacy conf removal FAILED ($_un_partial): /etc/opencode"
        elif sudo rmdir /etc/opencode 2>/dev/null; then
            echo "Legacy conf dir removed (/etc/opencode)."
            log "legacy conf dir removed: /etc/opencode (kit files)"
        else
            echo "/etc/opencode still holds foreign content — kit files removed, dir kept."
            log "legacy conf dir partially handled: /etc/opencode (foreign content kept)"
        fi
    fi
}

# Kit-ownership gate for the fixed /usr/local/bin link names (#662 S3):
# install/update claim the names unconditionally (ln -sf), but a file
# that REPLACED the link is not ours — the un_xdg_open_remove ownership
# check, generalized. The match is a PREFIX, not one exact target: the
# names pointed at DIFFERENT kit-internal targets across eras (the
# wrapper: $LIBDIR/wrapper, then $LIBDIR/bin/opencode-as-opencode since
# 72d474af (#54); opk + its legacy alias: $LIBDIR/kit, then $LIBDIR/
# bin/opk), and everything inside the kit library tree is kit-owned; a
# foreign file, or a link whose one-level target AND resolved chain both
# miss the tree, is left untouched (the path is named in the output when
# present).
un_link_owned() {
    # un_link_owned <path>: true iff <path> is a symlink that is
    # kit-owned — OWNED when the resolved chain endpoint lies inside
    # /usr/local/lib/opencode-permissions-kit/ (issue #974 A6, the
    # psw/oc_bypass_bin idiom: readlink -f walks the FULL chain, so a
    # link routed through a foreign convenience name — the deployed
    # name -> ~/bin/kit-oc -> the kit wrapper — is ours) OR when the
    # ONE-LEVEL target names the tree (the pre-#974 bytes rule, kept
    # verbatim: rm removes the link NAME and never follows the target,
    # so the byte shape decides removal — the wiped-library leftover
    # (dangling, one-level bytes still name the tree) and the
    # `..`-routed bytes (pinned deliberate, review a A3) stay owned).
    # A chain that neither names the tree in its one-level target nor
    # resolves into it is not ours — the bytes arm alone removes the
    # pass-through and `..` shapes whose endpoint lands outside.
    # Pre-0.0.10 links ($LIBDIR was /usr/local/lib/opencode before
    # c1b5c919) miss the prefix and land in the not-owned arm — the
    # path is named in the output; every update since 0.0.10 re-links
    # to current targets.
    [ -L "$1" ] || return 1
    case "$(readlink -f "$1" 2>/dev/null || true)" in
        /usr/local/lib/opencode-permissions-kit/*) return 0 ;;
    esac
    case "$(readlink "$1" 2>/dev/null || true)" in
        /usr/local/lib/opencode-permissions-kit/*) return 0 ;;
    esac
    return 1
}

# Wrapper removal section (#662 S3: kit-owned link only — a foreign
# file at the name is warned about and left untouched; an absent path
# is quiet, deliberately quieter than the xdg sibling's line).
un_wrapper_remove() {
    echo ""
    echo "--- Removing wrapper ---"
    if [ -L /usr/local/bin/opencode ] || [ -e /usr/local/bin/opencode ]; then
        if un_link_owned /usr/local/bin/opencode; then
            _un_partial=""
            _un_revert_failed=0
            un_rc_q "rm wrapper" sudo rm -f /usr/local/bin/opencode
            if [ -z "$_un_partial" ]; then
                echo "Wrapper removed."
                log "wrapper removed: /usr/local/bin/opencode"
            else
                # Display twin (#1076 pr 1 — the sudoers WARN comment).
                _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                echo "WARN: wrapper removal failed ($_un_partial_disp) — remove manually: /usr/local/bin/opencode" >&2
                log "wrapper removal FAILED ($_un_partial)"
            fi
        else
            echo "/usr/local/bin/opencode is not kit-owned — left untouched."
            log "wrapper not kit-owned, left untouched: /usr/local/bin/opencode"
        fi
    fi
}

# CLI dispatcher removal section (#662 S3: kit-owned links only; the
# legacy opencode-permissions-kit alias is normally absent on current
# installs — absent paths are quiet, present foreign files are warned).
un_cli_remove() {
    echo ""
    echo "--- Removing cli dispatcher ---"
    _un_cli_path=""
    for _un_cli_path in /usr/local/bin/opk /usr/local/bin/opencode-permissions-kit; do
        if [ -L "$_un_cli_path" ] || [ -e "$_un_cli_path" ]; then
            if un_link_owned "$_un_cli_path"; then
                _un_partial=""
                _un_revert_failed=0
                un_rc_q "rm cli dispatcher" sudo rm -f "$_un_cli_path"
                if [ -z "$_un_partial" ]; then
                    echo "CLI dispatcher removed."
                    log "cli removed: $_un_cli_path"
                else
                    # Display twins (#1076 pr 1): the WARN renders the
                    # _un_partial label list (C0+DEL — the sudoers WARN
                    # comment) AND the cli path (a kit loop literal —
                    # same idiom; assignment drift is the only hostile
                    # route, the twin is the defensive scrub).
                    _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                    _un_cli_path_disp="$(printf '%s' "$_un_cli_path" | tr -d '\000-\037\177')"
                    echo "WARN: cli dispatcher removal failed ($_un_partial_disp) — remove manually: $_un_cli_path_disp" >&2
                    log "cli dispatcher removal FAILED ($_un_partial): $_un_cli_path"
                fi
            else
                # Display twin (#1076 pr 1 — the cli WARN comment above).
                _un_cli_path_disp="$(printf '%s' "$_un_cli_path" | tr -d '\000-\037\177')"
                echo "$_un_cli_path_disp is not kit-owned — left untouched."
                log "cli not kit-owned, left untouched: $_un_cli_path"
            fi
        fi
    done
}

# xdg-open fallback shim removal section (kit-owned symlink only).
un_xdg_open_remove() {
    # xdg-open fallback shim: remove ONLY the kit-owned symlink — a real
    # xdg-open (xdg-utils) or anything else at that path is not ours.
    # Chain resolution (issue #974 A6, the un_link_owned OR-rule): OWNED
    # when the canonical endpoint names the shim (a chained kit shim —
    # the deployed name -> a foreign convenience name -> the kit shim) OR
    # the ONE-LEVEL target text does (the pre-#974 bytes rule, kept
    # verbatim — it also covers symlinked LIBDIR parents, where -f's
    # canonicalization would leave the tree, and the readlink-failure
    # leg when the library is wiped). The compare stays the EXACT shim
    # target on both arms — a chain ending at any other kit file (the
    # wrapper included) is not the shim and survives.
    echo ""
    echo "--- Removing xdg-open fallback ---"
    _un_xdg_link="$(readlink -f /usr/local/bin/xdg-open 2>/dev/null || true)"
    _un_xdg_bytes="$(readlink /usr/local/bin/xdg-open 2>/dev/null || true)"
    if [ -L /usr/local/bin/xdg-open ] &&
        { [ "$_un_xdg_link" = "/usr/local/lib/opencode-permissions-kit/bin/xdg-open" ] ||
            [ "$_un_xdg_bytes" = "/usr/local/lib/opencode-permissions-kit/bin/xdg-open" ]; }; then
        _un_partial=""
        _un_revert_failed=0
        un_rc_q "rm xdg-open shim" sudo rm -f /usr/local/bin/xdg-open
        if [ -z "$_un_partial" ]; then
            echo "xdg-open fallback removed."
            log "xdg-open shim removed: /usr/local/bin/xdg-open"
        else
            # Display twin (#1076 pr 1 — the sudoers WARN comment).
            _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
            echo "WARN: xdg-open shim removal failed ($_un_partial_disp) — remove manually: /usr/local/bin/xdg-open" >&2
            log "xdg-open shim removal FAILED ($_un_partial)"
        fi
    else
        echo "xdg-open at /usr/local/bin/xdg-open is not kit-owned — left untouched."
    fi
}

# _un_getent_ok: absolute-value health gate over getent (issue #1278,
# the #1205 family posture / #1120 shape): command -v output is
# operator-influenced via PATH — only an ABSOLUTE hit feeds the
# [ -x ] probe. A bare name (a shell function — the unit drives' stub
# spelling) and a relative hit (a cwd-PATH element classifying against
# THIS process's CWD) are both non-verdicts and rc 1. Every uninstall
# getent consumer probes before its by-name exec and joins its own
# section's designed skip family with the named cause — the cleanup
# stays reachable on a broken host, and nothing acts on a planted
# answer.
_un_getent_ok() {
    _ungo_bin="$(command -v getent 2>/dev/null || true)"
    _ungo_ok=0
    case "$_ungo_bin" in
        /*) [ -x "$_ungo_bin" ] && _ungo_ok=1 ;;
    esac
    [ "$_ungo_ok" -eq 1 ]
}

# opencode 2.x plugin registration removal section.
un_tui_plugins_remove() {
    # opencode 2.x (issue #80): drop the kit's plugin registration before the
    # library goes — the discovered plugin dir (symlinked into LIBDIR) and any
    # inert file-path entries older kits may have written into cli.json. The
    # additive manager leaves unmanaged/broken files untouched.
    if [ -x /usr/local/lib/opencode-permissions-kit/py/tui-register.py ]; then
        # Developer home via getent, REQUIRED (issue #1047): no
        # /home/<name> guess — the cleanup would sweep a guessed
        # directory. Three loud recorded skips (the
        # un_developer_user_gate contract; the unresolvable-home arm
        # below): a gate-emptied DEFAULT_USER (#857 a F17), an
        # unresolvable home, and — issue #1278 — an unprovable getent
        # (the health gate): the resolution never executes behind an
        # unusable or planted binary, and the agent's own entry still
        # runs.
        _un_dev_home=""
        _un_dev_skip=0
        if ! _un_getent_ok; then
            echo "WARN: developer config cleanup skipped — getent is missing or not executable""\
 (the home cannot be resolved safely)" >&2
            echo "      install the getent provider (Debian/Ubuntu: the libc-bin package)""\
 and re-run the uninstall to remove their config" >&2
            log "dev config cleanup skipped: getent missing or broken"
            _un_dev_skip=1
        else
            _un_dev_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
            if [ -z "${DEFAULT_USER:-}" ]; then
                _un_dev_skip=1
                echo "WARN: developer config cleanup skipped — developer name unresolvable ('')" >&2
                log "dev config cleanup skipped: DEFAULT_USER unresolvable"
            elif [ -z "$_un_dev_home" ]; then
                # "missing" dropped from the cause list (#1317 a S2):
                # the gate arm above refuses an unusable getent, so
                # this arm only fires on a broken/raced getent or a
                # missing passwd entry.
                echo "WARN: developer config cleanup skipped — home of '$DEFAULT_USER' unresolvable""\
 (getent broken or no passwd entry)" >&2
                echo "      install the getent provider (Debian/Ubuntu: the libc-bin package)""\
 and re-run the uninstall to remove their config" >&2
                log "dev config cleanup skipped: no resolvable home for $DEFAULT_USER"
            fi
        fi
        for _un_dir in "/home/$OPENCODE_USER/.config/opencode" "$_un_dev_home/.config/opencode"; do
            # Display twin (#1075 Tier A pr 2): the WARNING rows below render
            # the loop dir — the second arm carries the getent dev home
            # ($_un_dev_home) — and a planted control byte must not
            # re-materialize at the terminal. Path-shaped value: the A4
            # charset strip (pr-01066 a A4); it masks backslash too, so the
            # echo rows stay byte-safe. The loop's terminal stderr rows ALL
            # render the twin — the three WARNING rows and the removal-
            # failed WARN (the census listed that row by its $_un_partial
            # label only; the $_un_dir render is covered here since the
            # pr-01085 round-a A1/B1/D4 finding). Raw $_un_dir stays the
            # gates'/rm's currency; the log arm is the log() channel
            # scrub's (the #1076 pr 1 decision — no per-row log twin).
            _un_dir_disp="$(printf '%s' "$_un_dir" | tr -c 'A-Za-z0-9_./-' '?')"
            if [ "$_un_dev_skip" = 1 ] && [ "$_un_dir" = "$_un_dev_home/.config/opencode" ]; then
                continue
            fi
            # Chain gate (review 0.0.39h F2): rm -rf and the tui-register rewrite
            # below act THROUGH a linked parent (~/.config, ~/.config/opencode —
            # agent-replaceable): a planted link redirects the removal/rewrite
            # into the link target. The agent entry gates through
            # agent_home_sane; the developer entry gates through dev_home_sane
            # (pr-00977 a Q2: a whole-home row's persisted baseline keeps
            # the agent group-write over the developer home — pre-#1210
            # registrations; later rows are refused or skipped since
            # #1210 — the same planted-link risk as the install-side
            # arms, here destruction). The
            # plugins leaves carry their own [ -L ] skips: a linked plugins/
            # dir would send the rm INTO its target, on both entries.
            if ! agent_home_sane "$OPENCODE_USER" "$_un_dir"; then
                echo "  ${YELLOW}WARNING: the chain to $_un_dir_disp contains a symlink""\
 — plugin registration left in place (user-managed).${NC}" >&2
                log "tui plugin removal skipped: symlink in the chain to $_un_dir"
                continue
            fi
            if ! dev_home_sane "$_un_dev_home" "$_un_dir"; then
                echo "  ${YELLOW}WARNING: the chain to $_un_dir_disp contains a symlink""\
 — plugin registration left in place (user-managed).${NC}" >&2
                log "tui plugin removal skipped: symlink in the developer-home chain to $_un_dir"
                continue
            fi
            if [ -L "$_un_dir/plugins" ] || [ -L "$_un_dir/plugins/opencode-permissions-kit" ]; then
                echo "  ${YELLOW}WARNING: $_un_dir_disp/plugins is a symlink""\
 — plugin registration left in place (user-managed).${NC}" >&2
                log "tui plugin removal skipped: $_un_dir/plugins is a symlink (user-managed)"
                continue
            fi
            # pr-00263 d (issue #246 site 7, the a F3 class): both ops were
            # claim-less `run` — silent on failure. Through un_rc_q now:
            # failure WARNs and feeds the partial list; success stays quiet
            # (no success claim existed before — none is invented here).
            _un_partial=""
            _un_revert_failed=0
            un_rc_q "plugins rm" sudo rm -rf "${_un_dir:?}/plugins/opencode-permissions-kit"
            # -I (#249): the unregister must survive a poisoned
            # PYTHONHOME/PYTHONPATH — tui-register.py imports stdlib only.
            un_rc_q "tui unregister" sudo python3 -I \
                /usr/local/lib/opencode-permissions-kit/py/tui-register.py "$_un_dir/cli.json" \
                unregister /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx \
                --drop /usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx
            if [ -n "$_un_partial" ]; then
                # Display twin (#1076 pr 1 — the sudoers WARN comment);
                # the $_un_dir render is the A4 loop twin armed above.
                _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                echo "WARN: plugin removal failed ($_un_partial_disp) — remove manually:""\
 ${_un_dir_disp:?}/plugins/opencode-permissions-kit (tui-register.py unregister)" >&2
                log "plugin removal FAILED ($_un_partial): $_un_dir"
            fi
        done
    fi
}

# WSL browser bridge removal section (consent-gated wsl.conf block).
un_wsl_bridge_remove() {
    echo ""
    echo "--- Removing WSL browser bridge ---"
    # (issues #91, #100) Consent policy (internal/records/wsl-conf-consent.md): the
    # kit never edits /etc/wsl.conf on its own — not even here. When kit-owned
    # content is present (the bridge comment block, or the legacy 0.0.36
    # section), ASK before removing it; --yes assumes yes, declining leaves
    # the file untouched and prints exactly what to delete by hand (after this
    # uninstall 'opk' is gone — there is no cleanup command anymore). The
    # stand-in tree under the library always goes (it dies with the library).
    if [ "$DRY_RUN" = true ]; then
        echo "  [DRY] ask: remove the kit-owned wsl.conf bridge block? (default: no)"
        echo "  [DRY] sudo rm -rf /usr/local/lib/opencode-permissions-kit/wsl"
    else
        # CRLF-tolerant via the shared probes (#968 W12) — a Windows-editor
        # re-save must not hide kit-owned content from this consent gate.
        if browser_bridge_carrier_present || browser_bridge_legacy_present; then
            # (#370 a D1): default n — the conventions' direction for
            # changes to system files (agent/conventions.md,
            # "Interactive prompts"), and wsl.conf is THE user-owned
            # system config the kit guards (AGENTS.md Rules). Consent
            # stays explicit; --yes still assumes yes.
            if [ "$(prompt_yn "Remove the kit's wsl.conf bridge block? (""\
kit-owned lines only; your own entries stay)" "n")" = "y" ]; then
                if browser_bridge_remove "/usr/local/lib/opencode-permissions-kit"; then
                    echo "WSL browser bridge removed (wsl.conf block + stand-in tree)."
                    log "wsl browser bridge removed (/etc/wsl.conf bridge block + library wsl/ tree, consented)"
                else
                    # #211 a F27: a missing helper must not read as a
                    # completed removal. Since #364 the arm is also reachable
                    # with the helper present — its staging mktemp fails on a
                    # dead TMPDIR, the lib's WARNING above stderr-inherits
                    # through here and names the real cause. A silent
                    # _bb_install_conf failure (no WARNING of its own) also
                    # lands here — the WARN below is then the only diagnostic.
                    # (#370 a D2): the stderr reason and the log line name
                    # the same arm; the by-hand hint names BOTH shapes the
                    # gate serves — the comment block AND the legacy
                    # [opencode-permissions-kit] section (not comment-only).
                    echo "WARN: could not remove the wsl.conf bridge block (helper or staging mktemp failed)" >&2
                    echo "      remove the marked lines yourself — the comment block, plus the legacy" >&2
                    echo "      [opencode-permissions-kit] section through its root = line if present" >&2
                    log "wsl browser bridge removal FAILED (helper or staging mktemp failed)"
                fi
            else
                # The rm's rc rides a WARN row (#1254): the stand-in tree
                # removal is best-effort cleanup, and uninstall runs without
                # set -e — a failed rm used to vanish silently behind the
                # wsl.conf hint rows. The library removal below still
                # retires the tree.
                if ! sudo rm -rf /usr/local/lib/opencode-permissions-kit/wsl; then
                    echo "WARN: could not remove /usr/local/lib/opencode-permissions-kit/wsl (left in place;""\
 the library removal below retires it)" >&2
                    log "wsl stand-in tree removal FAILED (left in place)"
                fi
                echo "wsl.conf left untouched — remove the kit block yourself (WSL never"
                echo "warns about it; no 'wsl --shutdown' needed). It spans these lines:"
                # CRLF pass (#968 W12) + ERE alternation: the old BRE
                # spelling (two sq-concatenated patterns joined by a plain
                # `|` — LITERAL in BRE) never matched anything, so this
                # hint listed no line numbers at all.
                tr -d '\r' 2>/dev/null <"${OPK_WSL_CONF-/etc/wsl.conf}" |
                    grep -En '^# opencode permissions kit browser bridge -- (begin|end)$' | sed 's/^/    /'
                browser_bridge_legacy_present &&
                    echo "    plus the legacy [opencode-permissions-kit] section (through its root = line)"
                log "wsl browser bridge: wsl.conf block left in place (user declined)"
            fi
        else
            # Same honesty as the consent arm above (#211 b W11): with the
            # helper missing (F27's failing stub) OR a failed tree drop
            # (#367 b B2 — the bare rm -rf at the helper's tail is this
            # arm's rc), the log must not claim a removal that never ran.
            if browser_bridge_remove "/usr/local/lib/opencode-permissions-kit"; then
                log "wsl browser bridge removed (no wsl.conf content found; library wsl/ tree dropped)"
            else
                echo "WARN: could not remove the wsl browser bridge (helper or tree drop failed)" >&2
                log "wsl browser bridge removal FAILED (no wsl.conf content found; helper or tree drop)"
            fi
        fi
    fi
}

# _un_gh_cfgread <carrier>: ONE carrier file's own core.hooksPath value
# (rc non-zero when the file is missing/malformed or the key is absent —
# the caller distinguishes rc 0 + empty output, the explicitly-empty
# hooks-disable value, from not-defined). Reads run at sudo authority:
# the invoking user may run the uninstall for ANOTHER developer on a
# developer-blind home (0700), and a blinded read must not turn an
# active hooksPath into a false "not active" (#198 a W1 class — probes
# run at the op's authority). UN_GH_SUDO set-and-empty (unit seam, the
# GH_SUDO shape, never set in production) runs git in place for the
# sandbox. The read goes through --get-all with line-count attribution
# (the git-heal-core _ghc_hookspath_read mirror, #835 W1): rc 2 = the
# key is defined MORE THAN ONCE — no single value exists (the plain get
# answers with only the LAST line, probed git 2.56.1), and the callers
# refuse loud instead of ranking the carrier on an ambiguous read.
# rc 3 = the carrier is NOT a regular file (a standing FIFO et al) —
# refused, never opened (a standing FIFO blocked the root run before
# the gate, #1264). #1264 disposition: the [ -f ] gate is a
# standing-non-regular refusal, not an atomicity claim — a regular
# carrier swapped to a FIFO in the one-spawn window between the gate
# and the sudo git open still reaches the open (hang-only, no
# steering, no escalation; the developer's own home). Accepted
# residual, the swap-race class the #1180 markers name.
_un_gh_cfgread() {
    # absent stays the read's rc 1 (missing) — only an EXISTING
    # non-regular carrier refuses rc 3.
    if [ -e "$1" ] && [ ! -f "$1" ]; then
        return 3
    fi
    if [ -n "${UN_GH_SUDO+x}" ] && [ -z "${UN_GH_SUDO:-}" ]; then
        _un_gh_rv=$(git config -f "$1" --get-all core.hooksPath 2>/dev/null) || return 1
    else
        _un_gh_rv=$(sudo git config -f "$1" --get-all core.hooksPath 2>/dev/null) || return 1
    fi
    if [ "$(printf '%s\n' "$_un_gh_rv" | wc -l)" -gt 1 ]; then
        return 2
    fi
    printf '%s' "$_un_gh_rv"
    return 0
}

# _un_gh_cfgunset <carrier>: unset the carrier's core.hooksPath AS THE
# DEVELOPER (sudo -u with the resolved HOME — git config -f rewrites the
# file via lock+rename, so root authority would leave the carrier
# root-owned; the git-heal-core _ghc_devgit shape, #821 U3). The
# UN_GH_SUDO seam runs git in place with the dev HOME (unit sandbox).
_un_gh_cfgunset() {
    if [ -n "${UN_GH_SUDO+x}" ] && [ -z "${UN_GH_SUDO:-}" ]; then
        HOME="$_un_gh_home" git config -f "$1" --unset core.hooksPath
    else
        sudo -u "$DEFAULT_USER" env HOME="$_un_gh_home" git config -f "$1" --unset core.hooksPath
    fi
}

# Git heal hooks removal (#671, dev targeting reworked #821 U3+G3):
# unset the DEVELOPER's global core.hooksPath BEFORE un_library_remove
# deletes the hook dir it points at. The developer is install.conf
# DEFAULT_USER (un_context_load re-stamps it from the sourced conf),
# NOT the invoking user: a second admin account may run the uninstall
# (bob for alice), and the on-setter wrote ALICE's gitconfig via
# sudo -u (git-heal-core _ghc_devgit). The former invoker-read produced
# the green "not active" arm on bob's own gitconfig while alice's
# hooksPath dangled — and a dangling core.hooksPath does NOT fail git
# operations (probed git 2.56.1, #821 V1): git uses it INSTEAD of each
# repo's .git/hooks, silently bypassing the developer's own hooks
# everywhere. Kit-owned value only: a foreign core.hooksPath is
# reported and left untouched (the consent discipline of issue #100 —
# never modify bytes the kit did not write).
# Carrier sweep (git-heal-core _ghc_off_unset_kit parity, #818 a G2
# followup 45f1fa07 + c G1): unset via explicit -f per carrier
# (~/.gitconfig AND ~/.config/git/config) — native --global is
# version-dependent (older gits operate on ~/.gitconfig only, so an
# XDG-carried kit value survives the unset), and the merged read can
# mask a kit copy in the other carrier (#818 c G1: it would resurface
# as the next read's value), so every arm sweeps both carriers for
# kit-owned values. The failed-unset hint names the same -f form — the
# former --global hint repeated the version-dependent command (G3).
# Degrade arms are loud but non-fatal (uninstall stays fail-soft): a
# missing DEFAULT_USER or home cannot be probed, the hint says what to
# check as the developer. Citations here use the issue-#821 fold's own
# IDs (U3/U4/U9/G3 — unique within the issue); their canonical birth
# citations are the PR #818 round IDs, e.g. (#818 a U3) / (#818 b G3).
un_git_heal_remove() {
    echo ""
    echo "--- Removing git heal hooks ---"
    _un_gh_dir="/usr/local/lib/opencode-permissions-kit/git-heal/hooks"
    # Display twin (#1076 pr 1): the two degrade hints render this kit
    # constant — vacuous-today (a literal has no hostile route), the
    # defensive twin arms the rows if the constant ever derives. C0+DEL
    # value idiom, NOT A4: the hint block names ~/.gitconfig carriers,
    # and a tilde-bearing derivation would be '?'-masked by A4 (the F5
    # rationale).
    _un_gh_dir_disp="$(printf '%s' "$_un_gh_dir" | tr -d '\000-\037\177')"
    _un_partial=""
    _un_revert_failed=0
    # Shape-gate DEFAULT_USER before it reaches sudo/getent argv
    # (#834 a S1) — the sibling un_opencode_user_gate's discipline for
    # the same threat model (hand-edited root-owned install.conf; the
    # writer's charset gate allows a leading '-', which is the
    # option-argv shape the gate exists for). Charset: the gate's
    # conservative set, leading/trailing dot and leading hyphen refused.
    # Since #835 W2 the SAME shape is gated once at load
    # (un_developer_user_gate in un_context_load — every downstream
    # consumer covered); this local gate stays as the second line of
    # defense for direct callers of this section.
    # Invalid or empty → the loud non-fatal degrade arm; the diagnostic
    # prints the SANITIZED value (the pr-00263 a F9 shape, #834 a S2 —
    # a newline-bearing value must not forge transcript lines), so
    # every echo below sees a charset-valid name.
    _un_gh_dev_disp="$(printf '%s' "${DEFAULT_USER:-}" | tr -c 'A-Za-z0-9_.-' '?')"
    case "${DEFAULT_USER:-}" in
        '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            echo "WARN: invalid developer name in install.conf ('$_un_gh_dev_disp') — cannot address a gitconfig." >&2
            echo "      as the developer, if 'git config --global core.hooksPath' still" >&2
            echo "      prints $_un_gh_dir_disp, unset it (--unset, or -f per file," >&2
            echo "      ~/.gitconfig and ~/.config/git/config)" >&2
            log "git heal hooks: invalid DEFAULT_USER ($_un_gh_dev_disp) — gitconfig untouched"
            return 0
            ;;
    esac
    if [ -n "${UN_GH_DEV_HOME:-}" ]; then
        # UN_GH_DEV_HOME: the unit-suite home override (sandbox: never
        # touch /home) — never set in production, the GH_DEV_HOME shape
        # (#834 a S3: the shipped-side disclosure its siblings carry).
        _un_gh_home="$UN_GH_DEV_HOME"
    elif ! _un_getent_ok; then
        # Issue #1278: the health gate refuses before the by-name exec
        # — a cwd-planted bin/getent on a hostile PATH never answers,
        # the gitconfig stays untouched, the cause is named. The
        # skip-with-hints arm keeps the section's designed shape (the
        # empty-capture arm below).
        echo "WARN: getent is missing or not executable — cannot address their gitconfig safely." >&2
        echo "      as the developer, if 'git config --global core.hooksPath' still" >&2
        printf '%s\n' "      prints $_un_gh_dir_disp, unset it (--unset, or -f per file," >&2
        echo "      ~/.gitconfig and ~/.config/git/config)" >&2
        log "git heal hooks: getent missing or broken — gitconfig untouched"
        return 0
    else
        _un_gh_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
    fi
    if [ -z "$_un_gh_home" ]; then
        echo "WARN: no home for $DEFAULT_USER — cannot address their gitconfig." >&2
        echo "      as $DEFAULT_USER, if 'git config --global core.hooksPath' still" >&2
        echo "      prints $_un_gh_dir_disp, unset it (--unset, or -f per file," >&2
        echo "      ~/.gitconfig and ~/.config/git/config)" >&2
        log "git heal hooks: no home for $DEFAULT_USER — gitconfig untouched"
        return 0
    fi
    # The [DRY] row and the failed-unset hints below render the SANITIZED
    # display copy (#921, the #872 trace-twin idiom): _un_gh_home is
    # getent probe output over a hand-editable root-owned passwd db (the
    # UN_GH_DEV_HOME override is the unit seam, never set in production),
    # no shape gate covers it, and a control-byte home must not forge
    # transcript rows. Every byte outside the path allowlist
    # (A-Za-z0-9_./-) becomes '?'; the raw value stays the operand of the
    # reads/unsets below, so the display copies instead of sanitizing in
    # place.
    _un_gh_home_disp="$(printf '%s' "$_un_gh_home" | tr -c 'A-Za-z0-9_./-' '?')"
    # #1313 a A1: the ambient-lookup refusal is collected UPFRONT, before
    # ANY git runs under this home — the sweep iterates the primary
    # carrier first, and a kit value there takes no XDG fall-through in
    # the merged read, so an in-loop guard cannot see a standing FIFO at
    # the XDG position until after the first unset has already opened it
    # (git's startup reads every global-scope carrier of the home — the
    # wave's ambient-lookup premise, probed rc 124). The
    # un_safe_directory_remove shape: collect BOTH carriers, refuse with
    # nothing run when either is non-regular; the sweep's in-loop arms
    # stay as the between-reads defense. Fail-soft: return 0.
    # #1264 disposition: the gate is a standing-non-regular refusal,
    # not an atomicity claim — the regular→FIFO swap in the gate→open
    # window stays accepted (hang-only, no steering, no escalation; the
    # developer's own home), the swap-race class the #1180 markers name.
    _un_gh_nonreg=""
    _un_gh_nonreg_disp=""
    for _un_gh_c in "$_un_gh_home/.gitconfig" "$_un_gh_home/.config/git/config"; do
        if [ -e "$_un_gh_c" ] && [ ! -f "$_un_gh_c" ]; then
            # Named per-iteration twin + SPACE separator (#1313 b D1: the
            # no-separator dq-splice accumulator rendered two collected
            # carriers as one mashed path); the consumers strip the
            # leading space, the git-heal multi lists set the idiom.
            _un_gh_c_disp="$(printf '%s' "$_un_gh_c" | tr -c 'A-Za-z0-9_./-' '?')"
            _un_gh_nonreg="$_un_gh_nonreg $_un_gh_c"
            _un_gh_nonreg_disp="$_un_gh_nonreg_disp $_un_gh_c_disp"
        fi
    done
    if [ -n "$_un_gh_nonreg" ]; then
        echo "WARN: a gitconfig location is not a regular file in:${_un_gh_nonreg_disp# } —" >&2
        echo "      the kit refuses to run git under this home (its startup opens every global" >&2
        echo "      carrier; a standing FIFO et al would hang the run) — the hooksPath state" >&2
        echo "      there is unproven, nothing read or unset. Inspect with 'ls -l <file>' and" >&2
        echo "      replace it with a regular file, then re-run the uninstall." >&2
        log "git heal hooks: non-regular gitconfig carrier ($_un_gh_nonreg_disp) — nothing probed"
        return 0
    fi
    # Merged read (~/.gitconfig wins per key; XDG fallback only when the
    # primary does not define the key — rc 0 + empty is the explicit
    # hooks-disable value that MASKS the XDG carrier, the
    # _ghc_dev_hooks_path probe table: #818 b G2 masking row,
    # #818 c G3 rc attribution). rc 2 = the defining carrier is
    # MULTI-VALUED (#835 W1): the merged read cannot rank it — the
    # value is discarded and the carrier itself is collected by the
    # SWEEP below (the one collector: collecting here too listed the
    # same file twice, #857 a F6). rc 3 = a carrier is NOT a regular
    # file (#1264): the read refused it without opening — the value is
    # discarded, NO XDG fall-through over an unrankable primary (the
    # mixed combo, FIFO primary + regular XDG, would report the XDG
    # value as the merged state); the sweep's refusal arm is the one
    # collector here too.
    _un_gh_cur=""
    _un_gh_cur_rc=0
    _un_gh_multi=""
    _un_gh_multi_disp=""
    _un_gh_nonreg=""
    _un_gh_nonreg_disp=""
    _un_gh_cur=$(_un_gh_cfgread "$_un_gh_home/.gitconfig") || _un_gh_cur_rc=$?
    if [ "$_un_gh_cur_rc" -eq 3 ]; then
        _un_gh_cur=""
    elif [ "$_un_gh_cur_rc" -eq 2 ]; then
        _un_gh_cur=""
    elif [ "$_un_gh_cur_rc" -ne 0 ]; then
        _un_gh_cur=$(_un_gh_cfgread "$_un_gh_home/.config/git/config") || _un_gh_cur_rc=$?
        if [ "$_un_gh_cur_rc" -eq 2 ] || [ "$_un_gh_cur_rc" -eq 3 ]; then
            _un_gh_cur=""
        fi
    fi
    # The foreign-value row renders the read's VALUE (#1070): the value
    # comes from the developer's hand-editable gitconfig over the un-gated
    # getent home, no gate covers it, and a control-byte value must not
    # forge the transcript row. The scrubbed copy rides the row; the raw
    # value stays the comparison operand above. The strip is the VALUE
    # idiom (C0+DEL, the family display-strip range — conventions.md
    # "Render-strip range") — aligned with the
    # status-core/doctor-core foreign-value twins (F5, pr-01072's
    # work-order proposal): the path allowlist this row carried before
    # mangled the most common foreign spellings (`~/hooks` rendered
    # `?/hooks`), while a value display must show the value.
    _un_gh_cur_disp="$(printf '%s' "$_un_gh_cur" | tr -d '\000-\037\177')"
    # Sweep BOTH carriers for kit-owned values (every arm — the merged
    # read can mask a copy, #818 c G1); each unset is rc-observed. A
    # multi-valued carrier (#835 W1) is skipped loud: collected in
    # $_un_gh_multi, nothing unset there (git's --unset would refuse it
    # with rc 5 anyway).
    _un_gh_masked=""
    _un_gh_masked_disp=""
    for _un_gh_f in "$_un_gh_home/.gitconfig" "$_un_gh_home/.config/git/config"; do
        # The carrier display twin derives per iteration (#1070, the
        # #921 path-allowlist idiom): the carrier derives from the
        # un-gated getent home, so every surface that names it — the
        # multi/masked lists, the [DRY] row and the un_rc_q failure
        # label (the _un_partial WARN/log rows render the label) — rides
        # the scrubbed copy. The raw path stays every operand below
        # (reads, unset).
        _un_gh_f_disp="$(printf '%s' "$_un_gh_f" | tr -c 'A-Za-z0-9_./-' '?')"
        _un_gh_v=""
        _un_gh_v_rc=0
        _un_gh_v=$(_un_gh_cfgread "$_un_gh_f") || _un_gh_v_rc=$?
        if [ "$_un_gh_v_rc" -eq 2 ]; then
            _un_gh_multi="$_un_gh_multi $_un_gh_f"
            _un_gh_multi_disp="$_un_gh_multi_disp $_un_gh_f_disp"
            continue
        fi
        if [ "$_un_gh_v_rc" -eq 3 ]; then
            # #1264: non-regular carrier — refused by the reader without
            # opening it; collected loud like the multi list, nothing
            # unset there (a standing FIFO et al cannot be ranked, and
            # the unset would open it).
            _un_gh_nonreg="$_un_gh_nonreg $_un_gh_f"
            _un_gh_nonreg_disp="$_un_gh_nonreg_disp $_un_gh_f_disp"
            continue
        fi
        [ "$_un_gh_v_rc" -eq 0 ] || continue
        [ "$_un_gh_v" = "$_un_gh_dir" ] || continue
        if [ -n "$_un_gh_nonreg" ]; then
            # #1264: another carrier of this home is non-regular — the
            # unset below runs git with HOME resolved to THIS home, and
            # git's own startup opens every global-scope carrier of
            # that home (the ambient lookup, probed rc 124 over a
            # standing FIFO): the refused carrier would hang the run
            # even though the -f operand is this regular file. No unset
            # over an unrankable home; the WARN block names the refused
            # carrier and the re-run after its replacement completes
            # the sweep.
            continue
        fi
        if [ "$DRY_RUN" = true ]; then
            # DRY names the real command shape, not the helper (the
            # un_rc_q [DRY] echo would print "_un_gh_cfgunset <file>",
            # the un_projects_revert house rule). The run_q convention:
            # DRY reports the intended outcome, so the carrier counts as
            # done. The row renders the display copies (#921) — the home
            # and carrier twins are armed above.
            echo "  [DRY] sudo -u $DEFAULT_USER env HOME=$_un_gh_home_disp git config -f $_un_gh_f_disp --unset core.hooksPath"
            _un_gh_done=1
        else
            _un_gh_pre=$_un_partial
            _un_gh_done=1
            # The label is display-only (un_rc_q records it verbatim in
            # $_un_partial, the WARN/log rows render it): the scrubbed
            # carrier rides the label, the raw path stays the operand.
            un_rc_q "unset $_un_gh_f_disp" _un_gh_cfgunset "$_un_gh_f"
            [ "$_un_partial" = "$_un_gh_pre" ] || _un_gh_done=0
        fi
        if [ "$_un_gh_done" = 1 ]; then
            _un_gh_masked="$_un_gh_masked $_un_gh_f"
            _un_gh_masked_disp="$_un_gh_masked_disp $_un_gh_f_disp"
        fi
    done
    if [ "$_un_gh_cur" = "$_un_gh_dir" ]; then
        if [ -z "$_un_partial" ]; then
            echo "core.hooksPath unset (git heal hooks off) for $DEFAULT_USER."
            log "git heal hooks: core.hooksPath unset for $DEFAULT_USER"
        fi
    elif [ -n "$_un_gh_cur" ]; then
        # printf, not echo: the C0+DEL strip keeps backslash (0x5C), so a
        # TEXT-spelled `\033`/`\n` in the foreign value must not meet a
        # renderer that re-interprets it — dash echo would re-materialize
        # the escape the strip exists to kill (the alignment twins render
        # printf-side: status-core/doctor-core). (#1083 a A1)
        printf '%s\n' "core.hooksPath holds a foreign value ($_un_gh_cur_disp) — left untouched."
        log "git heal hooks: foreign core.hooksPath left in place"
    elif [ -z "$_un_gh_multi" ] && [ -z "$_un_gh_nonreg" ]; then
        # #835 W1: no green "not active" over a carrier the reads could
        # not rank — the multi WARN below carries the state instead.
        # #1264: the same suppression over the non-regular refusal list.
        echo "git heal hooks not active (no core.hooksPath set)."
        log "git heal hooks: none active"
    fi
    # A masked copy exists only when the merged read did not show the kit
    # value itself (#818 d G1: no carrier list over the plain success).
    if [ "$_un_gh_cur" != "$_un_gh_dir" ] && [ -n "$_un_gh_masked" ]; then
        echo "masked kit-owned copy unset from:${_un_gh_masked_disp# }"
        log "git heal hooks: masked kit-owned copies unset:${_un_gh_masked_disp# }"
    fi
    if [ -n "$_un_gh_multi" ]; then
        echo "WARN: core.hooksPath defined more than once in:${_un_gh_multi_disp# } —" >&2
        echo "      a single-value read is ambiguous, nothing unset there; inspect" >&2
        echo "      each file with 'git config -f <file> --get-all core.hooksPath' and" >&2
        echo "      clear the duplicate lines as $DEFAULT_USER." >&2
        log "git heal hooks: multi-valued core.hooksPath left in place ($_un_gh_multi_disp)"
    fi
    if [ -n "$_un_gh_nonreg" ]; then
        # #1264: the non-regular refusal list, the multi WARN's shape —
        # the display copies ride the row, the raw paths stay the log's
        # operand data (log() scrubs the channel). "Nothing unset"
        # covers the whole section: with any carrier unrankable, the
        # sweep skips the unsets too (the unset's git startup opens
        # every global-scope carrier of the home — the ambient lookup,
        # probed rc 124 over a standing FIFO).
        echo "WARN: a gitconfig location is not a regular file in:${_un_gh_nonreg_disp# } —" >&2
        echo "      the read refused it (a standing FIFO et al would hang the run)," >&2
        echo "      nothing unset in this section; inspect with 'ls -l <file>' and" >&2
        echo "      replace it with a regular file, then re-run the uninstall." >&2
        log "git heal hooks: non-regular gitconfig carrier left in place ($_un_gh_nonreg_disp)"
    fi
    if [ -n "$_un_partial" ]; then
        # The hint is the SAME version-independent -f form the sweep used
        # (G3: the former --global hint failed identically on old gits).
        # Display twin (#1076 pr 1 — the sudoers WARN comment; the labels
        # here carry the scrubbed carrier copies already).
        _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
        echo "WARN: could not unset core.hooksPath ($_un_partial_disp) — as $DEFAULT_USER, remove manually:" >&2
        echo "       git config -f $_un_gh_home_disp/.gitconfig --unset core.hooksPath" >&2
        echo "       git config -f $_un_gh_home_disp/.config/git/config --unset core.hooksPath" >&2
        log "git heal hooks: core.hooksPath unset FAILED ($_un_partial)"
    fi
}

# _un_sd_as <cmd...>: run one command AS THE AGENT (sudo -u -H). Probe
# and unset share it — both must run at the op's authority: the invoking
# developer may be blind to the agent home (0700), and a blinded read
# must not turn an active grant into a false "not set" (#198 a W1 class,
# _un_gh_cfgread's rule). The write runs as the agent too: git config
# rewrites the file via lock+rename, so root authority would leave the
# carrier root-owned (_un_gh_cfgunset's rule, #821 U3). UN_SD_SUDO
# set-and-empty (unit seam, the UN_GH_SUDO shape, never set in
# production) runs the command in place.
_un_sd_as() {
    if [ -n "${UN_SD_SUDO+x}" ] && [ -z "${UN_SD_SUDO:-}" ]; then
        "$@"
    else
        sudo -u "$OPENCODE_USER" -H "$@"
    fi
}

# Agent git safe.directory removal (#924 U1): install.sh and update-core
# ensure `safe.directory '*'` in the AGENT's global gitconfig
# (sh/install-core.sh and sh/update-core.sh — the dubious-ownership
# exception the agent's git needs on developer-owned project trees,
# issue #17). Uninstall never removed it: on the kept-user arms (the
# user-removal prompt declined, or userdel failed with a WARN) the
# account and its home survive, and with them a trust-every-repo grant
# the kit installed — git in that account treats any foreign-owned repo
# as safe. The ENTRY calls this section right BEFORE un_user_remove, on
# every arm: while the account still exists, so the kept arms are
# covered; when userdel -r then deletes the home, the removal is simply
# moot.
# Carrier sweep (the un_git_heal_remove discipline, #818 a G2): the kit
# wrote via `git config --global`, which is version-dependent about the
# carrier (~/.gitconfig vs ~/.config/git/config) — both are swept with
# explicit -f, and a copy in the other carrier cannot resurface.
# Kit-owned values only: the write side's idempotence guard probes
# `--get-all safe.directory | grep -qFx '*'`, so the kit's own entry is
# exactly the `*` value. The unset is `--unset-all safe.directory '^\*$'`
# — an EXACT-value anchored regex (probed git 2.56.1): a bare '*' is
# rejected as an invalid pattern (rc 6), and an unanchored '[*]' would
# also take foreign values that merely CONTAIN an asterisk (`a*b`).
# Foreign safe.directory entries (paths an admin gave the agent)
# survive; rc 5 (nothing matches) cannot fire behind the probe-first
# guard. Agent-home resolution is getent-only: an unresolvable home is
# a loud recorded skip — deliberately DIVERGED from un_tui_plugins_remove,
# whose /home fallback would sweep a possibly-wrong tree to a clean
# claim (the #941 a A3 fix; see the skip arm below). Test override
# (unit suite only, never set in production): UN_SD_AGENT_HOME — the
# agent home to sweep (default getent passwd $OPENCODE_USER; no
# fallback).
un_safe_directory_remove() {
    echo ""
    echo "--- Removing agent git safe.directory ---"
    if ! id "$OPENCODE_USER" >/dev/null 2>&1; then
        echo "User '$OPENCODE_USER' does not exist — no agent gitconfig to clean."
        log "git safe.directory: agent user missing, nothing to clean"
        return 0
    fi
    if [ -n "${UN_SD_AGENT_HOME:-}" ]; then
        # UN_SD_AGENT_HOME: the unit-suite home override (sandbox: never
        # touch /home) — the UN_GH_DEV_HOME shape (#834 a S3).
        _un_sd_home="$UN_SD_AGENT_HOME"
    elif ! _un_getent_ok; then
        # Issue #1278: the health gate refuses before the by-name exec
        # — a cwd-planted bin/getent on a hostile PATH never answers,
        # the safe.directory unsets stay untouched, the cause is named.
        printf '%s\n' "WARN: getent is missing or not executable — no safe home for $OPENCODE_USER,""\
 cannot address their gitconfig." >&2
        printf "      as %s, if 'git config --global --get-all safe.directory' still\n" "$OPENCODE_USER" >&2
        printf "      prints '*', remove it: git config --global --unset-all safe.directory '%s'\n" '^\*$' >&2
        log "git safe.directory: getent missing or broken — gitconfig untouched"
        return 0
    else
        _un_sd_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
    fi
    if [ -z "$_un_sd_home" ]; then
        # No resolvable home: nothing is addressable — loud recorded
        # skip (the un_git_heal_remove shape; #941 a A3 — the former
        # /home fallback swept a possibly-wrong tree to a clean claim).
        echo "WARN: no home for $OPENCODE_USER — cannot address their gitconfig." >&2
        printf "      as %s, if 'git config --global --get-all safe.directory' still\n" "$OPENCODE_USER" >&2
        printf "      prints '*', remove it: git config --global --unset-all safe.directory '%s'\n" '^\*$' >&2
        log "git safe.directory: no home for $OPENCODE_USER — gitconfig untouched"
        return 0
    fi
    _un_partial=""
    _un_revert_failed=0
    _un_sd_done=0
    _un_sd_hit=0
    _un_sd_dead=""
    _un_sd_dead_disp=""
    _un_sd_files=""
    _un_sd_files_disp=""
    # The paste-me hints and the carrier renders below name the home
    # through the SANITIZED display copy (#1070, the #921
    # _un_gh_home_disp idiom): _un_sd_home is getent probe output over a
    # hand-editable root-owned passwd db, no shape gate covers it, and a
    # control-byte home must not ride stderr hint rows the operator is
    # told to paste. Every byte outside the path allowlist
    # (A-Za-z0-9_./-) becomes '?'; the raw home stays the operand of the
    # carrier derivation and the git reads/unsets below.
    _un_sd_home_disp="$(printf '%s' "$_un_sd_home" | tr -c 'A-Za-z0-9_./-' '?')"
    # #1264: the home-class gate BEFORE any git runs here — every git
    # this section executes (the -f reads and unsets) resolves global
    # scope through the AGENT's home at startup (-H), so a standing
    # non-regular carrier hangs the root run even where the -f operand
    # is the other, regular carrier (probed rc 124). Nothing runs over
    # an unrankable home: the walk, the reads and the unsets all skip,
    # the grant state stays unproven (the dead class's no-clean-claim
    # discipline), and the WARN names the refused carrier. The section
    # stays fail-soft (return 0, the sibling gates' posture).
    # #1264 disposition: the gate is a standing-non-regular refusal,
    # not an atomicity claim — a regular carrier swapped to a FIFO in
    # the gate→open window stays accepted (hang-only, no steering, no
    # escalation; the agent's own home), the swap-race class the #1180
    # markers name.
    _un_sd_nonreg=""
    _un_sd_nonreg_disp=""
    for _un_sd_c in "$_un_sd_home/.gitconfig" "$_un_sd_home/.config/git/config"; do
        if [ -e "$_un_sd_c" ] && [ ! -f "$_un_sd_c" ]; then
            # Named per-iteration twin + SPACE separator (#1313 b D1 —
            # the class sweep twin of the upfront gate's accumulator).
            _un_sd_c_disp="$(printf '%s' "$_un_sd_c" | tr -c 'A-Za-z0-9_./-' '?')"
            _un_sd_nonreg="$_un_sd_nonreg $_un_sd_c"
            _un_sd_nonreg_disp="$_un_sd_nonreg_disp $_un_sd_c_disp"
        fi
    done
    if [ -n "$_un_sd_nonreg" ]; then
        echo "WARN: an agent gitconfig location is not a regular file in:${_un_sd_nonreg_disp# } —" >&2
        echo "      the kit refuses to run git under this home (its startup opens every global" >&2
        echo "      carrier; a standing FIFO et al would hang the run) — the safe.directory" >&2
        echo "      state there is unproven, nothing removed. As $OPENCODE_USER, check with" >&2
        echo "      'ls -l <file>' and replace it with a regular file, then re-run." >&2
        log "git safe.directory: non-regular gitconfig carrier ($_un_sd_nonreg_disp) — nothing probed"
        return 0
    fi
    for _un_sd_f in "$_un_sd_home/.gitconfig" "$_un_sd_home/.config/git/config"; do
        # Carrier display twin, per iteration (the un_git_heal_remove
        # shape): feeds the [DRY] row, the dead/done lists' display
        # copies and the un_rc_q failure label. The raw carrier stays
        # every operand (walk, read, unset).
        _un_sd_f_disp="$(printf '%s' "$_un_sd_f" | tr -c 'A-Za-z0-9_./-' '?')"
        # Carrier classification at the agent's authority (#941 a A1):
        # a FAILED test -f is "proven not here" ONLY when every
        # component on the path is missing-or-searchable. An existing
        # but unsearchable component (home mode/owner churn — the
        # #821/#438 broken-state classes) means the probe could not
        # LOOK: the grant state there is UNPROVEN — dead-list, never a
        # clean claim (#198 a W1). Walk: a missing component proves
        # everything below absent; an existing unsearchable one is
        # dead; a searchable one descends; the leaf classifies by
        # test -f itself.
        # Probe rc discipline (#941 b D3, corrected #941 c F1): rc 0 =
        # true, rc 1 = the test's FALSE — absent / unsearchable, but
        # ALSO the whole stat-error class (EACCES/EIO/ESTALE: probed
        # dash builtin, bash builtin and GNU coreutils test — all
        # answer rc 1) — those fold into the per-arm classification
        # below, so a dying mount can read a carrier as "missing":
        # accepted residual, indistinguishable from the false without
        # exit-code plumbing through sudo (a wholesale `sudo -u`
        # failure answers rc 1 too). rc >= 2 is engine-specific error
        # semantics — belt only, the fixed-arity probes cannot trigger
        # the misuse that yields it — dead-listed as UNPROVEN.
        _un_sd_st=ok
        _un_sd_c=""
        _un_sd_rest="${_un_sd_f#/}"
        while [ -n "$_un_sd_rest" ]; do
            case "$_un_sd_rest" in
                */*)
                    _un_sd_c="$_un_sd_c/${_un_sd_rest%%/*}"
                    _un_sd_rest="${_un_sd_rest#*/}"
                    _un_sd_rc=0
                    _un_sd_as test -e "$_un_sd_c" 2>/dev/null || _un_sd_rc=$?
                    if [ "$_un_sd_rc" -ge 2 ]; then
                        _un_sd_st=dead
                    elif [ "$_un_sd_rc" -eq 1 ]; then
                        _un_sd_st=missing
                    else
                        _un_sd_rc=0
                        _un_sd_as test -x "$_un_sd_c" 2>/dev/null || _un_sd_rc=$?
                        [ "$_un_sd_rc" -eq 0 ] || _un_sd_st=dead
                    fi
                    ;;
                *)
                    _un_sd_c="$_un_sd_f"
                    _un_sd_rest=""
                    _un_sd_rc=0
                    _un_sd_as test -f "$_un_sd_f" 2>/dev/null || _un_sd_rc=$?
                    if [ "$_un_sd_rc" -ge 2 ]; then
                        _un_sd_st=dead
                    elif [ "$_un_sd_rc" -eq 1 ]; then
                        _un_sd_st=missing
                    fi
                    ;;
            esac
            [ "$_un_sd_st" = ok ] || break
        done
        case "$_un_sd_st" in
            missing) continue ;;
            dead)
                _un_sd_dead="$_un_sd_dead $_un_sd_f"
                _un_sd_dead_disp="$_un_sd_dead_disp $_un_sd_f_disp"
                continue
                ;;
        esac
        _un_sd_v="$(_un_sd_as git -C / config -f "$_un_sd_f" --get-all safe.directory 2>/dev/null)" || {
            _un_sd_dead="$_un_sd_dead $_un_sd_f"
            _un_sd_dead_disp="$_un_sd_dead_disp $_un_sd_f_disp"
            continue
        }
        printf '%s\n' "$_un_sd_v" | grep -qFx '*' || continue
        _un_sd_hit=1
        if [ "$DRY_RUN" = true ]; then
            # DRY names the real command shape, not the helper (the
            # un_rc_q [DRY] echo would print "_un_sd_as git …", the
            # un_projects_revert house rule). The carrier renders the
            # scrubbed copy (#1070) — the raw path stays the operand of
            # the real unset below.
            printf "  [DRY] sudo -u %s -H git -C / config -f %s --unset-all safe.directory '%s'\n" \
                "$OPENCODE_USER" "$_un_sd_f_disp" '^\*$'
            _un_sd_done=1
            _un_sd_files="$_un_sd_files $_un_sd_f"
            _un_sd_files_disp="$_un_sd_files_disp $_un_sd_f_disp"
        else
            _un_sd_pre=$_un_partial
            # rc-observed like the un_git_heal_remove sweep (#211 c W1
            # class): a failed unset lands in the partial list with its
            # carrier named — the scrubbed copy rides the display-only
            # label (the WARN/log rows render it), the raw carrier stays
            # the operand.
            un_rc_q "unset $_un_sd_f_disp" _un_sd_as git -C / config -f "$_un_sd_f" \
                --unset-all safe.directory '^\*$'
            if [ "$_un_partial" = "$_un_sd_pre" ]; then
                _un_sd_done=1
                _un_sd_files="$_un_sd_files $_un_sd_f"
                _un_sd_files_disp="$_un_sd_files_disp $_un_sd_f_disp"
            fi
        fi
    done
    if [ "$_un_sd_done" = 1 ]; then
        echo "git safe.directory '*' removed from:${_un_sd_files_disp# }"
        log "git safe.directory '*' removed for $OPENCODE_USER:${_un_sd_files_disp# }"
    elif [ "$_un_sd_hit" = 0 ] && [ -z "$_un_sd_dead" ]; then
        # Proven not-set: no carrier held the grant AND no carrier is
        # unproven — every carrier was either readable without a '*'
        # value or proven absent by the classification walk. A dead
        # carrier suppresses this claim entirely (the #941 a A2 fix —
        # the clean line must not ride alongside the unproven WARN; a
        # carrier that HELD the grant but whose unset failed takes the
        # WARN arm below, never this claim).
        echo "git safe.directory not set for $OPENCODE_USER (nothing to remove)."
        log "git safe.directory: not set for $OPENCODE_USER"
    fi
    if [ -n "$_un_sd_dead" ]; then
        # An existing carrier whose read failed: the grant state there is
        # UNPROVEN — the section never claims "not set" over a read that
        # never succeeded (#198 a W1). Non-fatal (uninstall stays
        # fail-soft); the WARN rides alongside a done or not-set closing.
        echo "WARN: could not read the agent gitconfig:${_un_sd_dead_disp# } —" >&2
        echo "      the safe.directory state there is unproven. As $OPENCODE_USER, check:" >&2
        echo "      git config -f <carrier> --get-all safe.directory" >&2
        log "git safe.directory: carrier reads FAILED:${_un_sd_dead_disp# } — state unproven"
    fi
    if [ -n "$_un_partial" ]; then
        # The hint is the SAME exact-value form the sweep used.
        # Display twin (#1076 pr 1 — the sudoers WARN comment).
        _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
        echo "WARN: could not remove git safe.directory '*' ($_un_partial_disp) —" >&2
        echo "      as $OPENCODE_USER, remove manually:" >&2
        printf "       git config -f %s/.gitconfig --unset-all safe.directory '%s'\n" \
            "$_un_sd_home_disp" '^\*$' >&2
        printf "       git config -f %s/.config/git/config --unset-all safe.directory '%s'\n" \
            "$_un_sd_home_disp" '^\*$' >&2
        log "git safe.directory removal FAILED ($_un_partial)"
    fi
}

# Git-protection pointer layout removal (#704): BEFORE un_library_remove
# deletes the core lib, offer the walk-back — `sudo opk git-protection
# off` reverts every kit-managed project to the classic .git layout
# (chattr -i, pointer out, gitdir back) and drops the storage config.
# The pointer layout itself keeps working without the kit ("gitdir:"
# pointer files are git-native), but the REVERT needs the kit's core:
# after the library is gone it is a manual per-project dance (chattr -i
# + mv). Default NO since #924 U8 (agent/conventions.md "Interactive
# prompts": n for anything that changes the system): answering yes runs
# chattr -i + a pointer swap over EVERY registered project tree — a
# mass mutation is not entered by an unkeyed Enter. Declining is a
# supported arm, not a dead end: the layout keeps working, the decline
# arm prints the per-project manual dance, and `--yes` still consents
# for scripted full removals.
# Test override (unit suite only, never set in production):
#   UN_GP_INSTALL_CONF  install.conf to read GITDIR_STORAGE from
#                      (default /etc/opencode-permissions-kit/
#                      install.conf)
#   UN_GP_OPK           the kit CLI `off` is delegated to (default
#                      /usr/local/lib/opencode-permissions-kit/
#                      bin/opk — the seam keeps the arms drivable on
#                      hosts that carry a real install)
un_git_protection_remove() {
    echo ""
    echo "--- Removing git-protection pointer layout ---"
    _un_gpr_ic="${UN_GP_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    _un_gpr_val=$(sed -n 's/^GITDIR_STORAGE=//p' "$_un_gpr_ic" 2>/dev/null | tail -n 1 | sed "s/^['\"]//;s/['\"]\$//")
    # Display twin (#931): the WARN and recovery rows below render the
    # scrubbed storage — the sed read quote-strips only, and two rows
    # embed the value in copy-pasteable sudo mv commands. The raw value
    # stays every operand.
    _un_gpr_disp="$(printf '%s' "$_un_gpr_val" | tr -c 'A-Za-z0-9_./-' '?')"
    if [ -z "$_un_gpr_val" ] || [ "$_un_gpr_val" = "none" ]; then
        echo "git-protection not configured (no storage)."
        # #754 a B7: pointers can outlive their config (a broken `off`,
        # a hand-removed key) — while the CLI exists this is the last
        # chance to SEE them; report-only, the revert itself needs the
        # storage locator and stays a manual dance here.
        _un_gpr_opk0="${UN_GP_OPK:-/usr/local/lib/opencode-permissions-kit/bin/opk}"
        if [ -f "$_un_gpr_opk0" ] &&
            sudo sh "$_un_gpr_opk0" git-protection status 2>/dev/null |
            grep -qE 'pointer, NOT nailed|pointer \+ nailed|pointer outside storage'; then
            echo "WARN: kit-shaped pointer projects exist without a storage config —" >&2
            echo "      they cannot be reverted without the locator; recover per project:" >&2
            echo "      sudo chattr -i <project>/.git && sudo rm <project>/.git &&" >&2
            echo "      sudo mv <storage>/<name>.git <project>/.git" >&2
            log "git-protection: orphaned pointers detected (no storage config)"
        else
            log "git-protection: not configured"
        fi
        return 0
    fi
    _un_gpr_opk="${UN_GP_OPK:-/usr/local/lib/opencode-permissions-kit/bin/opk}"
    if [ ! -f "$_un_gpr_opk" ]; then
        echo "WARN: git-protection is configured ($_un_gpr_disp) but the kit CLI is" >&2
        echo "      gone — per project: sudo chattr -i <project>/.git && sudo rm" >&2
        echo "      <project>/.git && sudo mv $_un_gpr_disp/<name>.git <project>/.git" >&2
        log "git-protection: configured but CLI missing"
        return 0
    fi
    if [ "$(prompt_yn "Revert the git-protection pointer layout (gitdirs move back)?" "n")" = "y" ]; then
        _un_partial=""
        _un_revert_failed=0
        un_rc_q "git-protection off" sudo sh "$_un_gpr_opk" git-protection off
        if [ -z "$_un_partial" ]; then
            echo "git-protection reverted (storage config dropped)."
            log "git-protection: reverted (off)"
        else
            # Display twin (#1076 pr 1 — the sudoers WARN comment).
            _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
            echo "WARN: git-protection revert failed ($_un_partial_disp) — storage config" >&2
            echo "      stays; re-run 'sudo opk git-protection off', or revert manually" >&2
            log "git-protection: revert FAILED ($_un_partial)"
        fi
    else
        echo "git-protection layout left in place (pointers keep working without the kit)."
        echo "To remove later: sudo chattr -i <project>/.git && sudo rm <project>/.git &&"
        echo "sudo mv $_un_gpr_disp/<name>.git <project>/.git (per project)"
        log "git-protection: revert declined"
    fi
}

# Library + legacy library/symlink removal section.
un_library_remove() {
    echo ""
    echo "--- Removing opencode library ---"
    _un_partial=""
    _un_revert_failed=0
    un_rc_q "rm library" sudo rm -rf /usr/local/lib/opencode-permissions-kit
    if [ -z "$_un_partial" ]; then
        echo "opencode library removed."
        log "library removed: /usr/local/lib/opencode-permissions-kit"
    else
        # Display twin (#1076 pr 1 — the sudoers WARN comment).
        _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
        echo "WARN: library removal failed ($_un_partial_disp) — remove manually: /usr/local/lib/opencode-permissions-kit" >&2
        log "library removal FAILED ($_un_partial)"
    fi

    # Legacy pre-0.0.10 library (0.0.43a F5): /usr/local/lib/opencode — home
    # of the root-runnable protect-projects.sh the legacy sudoers rules
    # reference — plus its /usr/local/sbin convenience symlink (0.0.9
    # install.sh:438). Marker-gated on the kit files (wrapper /
    # protect-projects.sh): a foreign directory of that name stays.
    if [ -d /usr/local/lib/opencode ] &&
        { [ -e /usr/local/lib/opencode/wrapper ] ||
            [ -e /usr/local/lib/opencode/protect-projects.sh ]; }; then
        _un_partial=""
        _un_revert_failed=0
        un_rc_q "rm legacy library" sudo rm -rf /usr/local/lib/opencode
        if [ -z "$_un_partial" ]; then
            echo "Legacy library removed (/usr/local/lib/opencode)."
            log "legacy library removed: /usr/local/lib/opencode"
        else
            # Display twin (#1076 pr 1 — the sudoers WARN comment).
            _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
            echo "WARN: legacy library removal failed ($_un_partial_disp) — remove manually: /usr/local/lib/opencode" >&2
            log "legacy library removal FAILED ($_un_partial)"
        fi
    elif [ -d /usr/local/lib/opencode ]; then
        echo "/usr/local/lib/opencode holds no kit markers — left untouched."
    fi
    if [ -L /usr/local/sbin/protect-projects.sh ]; then
        _un_pp_link="$(readlink /usr/local/sbin/protect-projects.sh 2>/dev/null || true)"
        # Chain resolution (issue #974 A6, the un_link_owned OR-rule):
        # owned when the resolved chain endpoint lies in the legacy
        # library (a chained legacy link) OR the one-level target names
        # it (the pre-#974 bytes rule, kept verbatim — rm removes the
        # link NAME, never the target). A chain that neither names the
        # legacy library in its one-level target nor resolves into it
        # is left untouched.
        _un_pp_owned=0
        case "$(readlink -f /usr/local/sbin/protect-projects.sh 2>/dev/null || true)" in
            /usr/local/lib/opencode/*) _un_pp_owned=1 ;;
        esac
        case "$_un_pp_link" in
            /usr/local/lib/opencode/*) _un_pp_owned=1 ;;
        esac
        if [ "$_un_pp_owned" = 1 ]; then
            _un_partial=""
            _un_revert_failed=0
            un_rc_q "rm legacy helper symlink" sudo rm -f /usr/local/sbin/protect-projects.sh
            if [ -z "$_un_partial" ]; then
                echo "Legacy helper symlink removed (/usr/local/sbin/protect-projects.sh)."
                log "legacy helper symlink removed: /usr/local/sbin/protect-projects.sh"
            else
                # Display twin (#1076 pr 1 — the sudoers WARN comment).
                _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                echo "WARN: legacy helper symlink removal failed ($_un_partial_disp)" >&2
                log "legacy helper symlink removal FAILED ($_un_partial)"
            fi
        else
            # Display twin (#1076 pr 1 — the legacy sudoers link
            # comment): readlink read-back of a root-owned name;
            # printf-side renderer (#1083 a A1, #1088 a A1).
            _un_pp_link_disp="$(printf '%s' "$_un_pp_link" | tr -d '\000-\037\177')"
            printf '%s\n' "/usr/local/sbin/protect-projects.sh -> $_un_pp_link_disp is not kit-owned — left untouched."
        fi
    fi
}

# Umask profile removal section.
un_umask_remove() {
    echo ""
    echo "--- Removing umask profile ---"
    # No legacy-name cleanup anymore (#681 site 1): the pre-0.0.10 umask
    # profile name in /etc/profile.d/ (bare "opencode-", no kit prefix)
    # is NOT kit-namespaced, so its unconditional rm was the last
    # ungated deletion of a path a foreign file can hold — and the
    # cohort that ever wrote it can never reach a modern kit (`opk
    # update` refuses pre-0.0.29; the install base holds no pre-0.0.10
    # kits). A file at the old name is foreign by default now: left
    # untouched, its owner removes it manually.
    _un_partial=""
    _un_revert_failed=0
    un_rc_q "rm umask profile" sudo rm -f /etc/profile.d/opencode-permissions-kit-umask.sh
    if [ -z "$_un_partial" ]; then
        echo "Umask profile removed."
        log "umask profile removed: /etc/profile.d/opencode-permissions-kit-umask.sh"
    else
        # Display twin (#1076 pr 1 — the sudoers WARN comment).
        _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
        echo "WARN: umask profile removal failed ($_un_partial_disp) — remove manually:""\
 /etc/profile.d/opencode-permissions-kit-umask.sh" >&2
        log "umask profile removal FAILED ($_un_partial)"
    fi
}

# Remove the developer from the sharing group FIRST so userdel can clean up
# the opencode usergroup (its primary group) automatically. Exact-name
# match (#211 a F28): a bare substring grep matched opencode2 too, and the
# success echo printed over a silenced gpasswd failure.
un_group_membership_remove() {
    # The group renders SANITIZED (#872, the update.sh audit-row idiom):
    # the display copy feeds exactly four rows below — the [DRY] echo,
    # the success echo, the success log twin and the WARN echo (the WARN
    # row's own log twin names no group). Provenance: OPENCODE_GROUP is
    # the install.conf value (no shape gate covers this key), overridden
    # by the live `id -gn` probe in un_context_load whenever that probe
    # succeeds — the raw conf value reaches this function when it does
    # not (already removed, foreign host) or when the probe errors while
    # the name still resolves (mid-run resolution loss). Every byte
    # outside A-Za-z0-9_.- becomes '?'
    # — spaces and UTF-8 bytes included — so a charset-clean value shows
    # as written. The raw value stays in OPENCODE_GROUP for the
    # membership grep and the gpasswd argv below (the argv-gate class
    # routes to #886, not this render arm), so the display copies instead
    # of sanitizing in place.
    _un_grp_disp="$(printf '%s' "${OPENCODE_GROUP:-}" | tr -c 'A-Za-z0-9_.-' '?')"
    if id "$DEFAULT_USER" >/dev/null 2>&1 &&
        id "$DEFAULT_USER" | grep -qF "($OPENCODE_GROUP)"; then
        # The rc must reach the arms (#211 b W1): run_q ends in `|| true`
        # by design, so wiring a F28's honesty arms through it left the
        # else arm dead code — a failed gpasswd still printed "Removed".
        # DRY_RUN keeps the [DRY] echo and the success lines (the file's
        # run_q convention: dry-run reports the intended outcome).
        _grp_rc=0
        if [ "$DRY_RUN" = true ]; then
            echo "  [DRY] sudo gpasswd -d $DEFAULT_USER $_un_grp_disp"
        else
            sudo gpasswd -d "$DEFAULT_USER" "$OPENCODE_GROUP" >/dev/null 2>&1 || _grp_rc=$?
        fi
        if [ "$_grp_rc" -eq 0 ]; then
            echo "Removed $DEFAULT_USER from group $_un_grp_disp."
            log "removed $DEFAULT_USER from group $_un_grp_disp"
        else
            echo "WARN: could not remove $DEFAULT_USER from group $_un_grp_disp (gpasswd failed)" >&2
            log "group removal FAILED for $DEFAULT_USER (gpasswd)"
        fi
    else
        # #857 b B2: the compound guard fails THREE ways, and only the
        # UNRESOLVABLE-name shapes are recorded skips (the
        # un_developer_user_gate contract promises loud skips). A
        # resolvable developer who is simply not a group member is a
        # normal no-op (re-run after a first pass, manual gpasswd) and
        # stays silent — the first cut warned "unresolvable" there, a
        # false cause on a common path.
        if [ -z "${DEFAULT_USER:-}" ] || ! id "$DEFAULT_USER" >/dev/null 2>&1; then
            echo "WARN: group removal skipped — developer name unresolvable ('${DEFAULT_USER:-}')" >&2
            log "group removal skipped: DEFAULT_USER unresolvable"
        fi
    fi
}

# opencode user removal section: consent prompt, agent-resources
# backup, rootless-backend teardown, userdel -r (rc observed).
# The sharing-group removal runs first (own function above).
un_user_remove() {
    echo ""
    echo "--- Removing opencode user ---"
    un_group_membership_remove
    if id "$OPENCODE_USER" >/dev/null 2>&1; then
        ans=$(prompt_yn "Remove user '$OPENCODE_USER' and their home directory?" "n")
        if [ "$ans" = "y" ]; then
            # userdel -r deletes /home/<opencode> INCLUDING migrated agent
            # resources (issue #19 move mode: ~/.agents and ~/.claude with
            # the developer's skills). Back them up to the developer's
            # ownership before the home goes away. BOTH probes run with
            # sudo and the listing fails SAFE (0.0.45c C6 + 0.0.45d W2):
            # the old unprivileged `ls -A` assumed the developer can read
            # the agent home — when they cannot (group membership dropped,
            # different DEFAULT_USER), the probe failed silently, the
            # backup block was skipped and userdel -r deleted the
            # resources without the warning. The 0.0.45c fix kept an
            # unprivileged `[ -d ]` in front of the sudo probe — but that
            # stat needs search on /home/<opencode> (2750
            # opencode:<sharing-group>) and fails exactly for those same
            # invokers, skipping the block silently again (W2). The
            # existence check rides sudo too now; an unreadable dir still
            # counts as NON-EMPTY (probe-failed sentinel), so the backup —
            # or its failure warning — always happens before userdel -r.
            for _un_ag_dirname in .agents .claude; do
                _un_ag_src="/home/$OPENCODE_USER/$_un_ag_dirname"
                _un_ag_ls=""
                # Display twin (#1076 pr 1) hoisted above the leaf gate: the
                # gate's skip row renders it too.
                _un_ag_src_disp="$(printf '%s' "$_un_ag_src" | tr -d '\000-\037\177')" ||
                    _un_ag_src_disp="$_un_ag_src"
                # Leaf gate (issue #1217, the #1167 read-gate family): every
                # probe below AND the copy dereference a planted leaf link —
                # `cp -a <link>/.` lands the link TARGET's tree in the backup
                # while the success row promises the agent resources. Refuse
                # the read, skip loud: the link is user structure, its target
                # is not backed up (the link is deleted with the home; the
                # probe stays privileged like its -d sibling, W2).
                if sudo test -L "$_un_ag_src"; then
                    printf '%s\n' "WARNING: $_un_ag_src_disp is a symlink — backup skipped (user-managed link; the kit never""\
 reads through it). The link is deleted with the home; whether its target survives depends on where it points." >&2
                    log "agents backup skipped: $_un_ag_src is a symlink (user-managed)"
                    continue
                fi
                if sudo test -d "$_un_ag_src"; then
                    _un_ag_ls=$(sudo ls -A "$_un_ag_src" 2>/dev/null) || _un_ag_ls="probe-failed"
                fi
                if [ -n "$_un_ag_ls" ]; then
                    _un_ag_stamp="$(date +%Y%m%d-%H%M%S)"
                    _un_ag_dir="/var/backups/opencode-permissions-kit/$_un_ag_dirname-backup-$_un_ag_stamp"
                    # Display twins (#1076 pr 1 — the sudoers WARN
                    # comment): the [DRY] paste-me row and the backup
                    # WARNING/success rows render the kit-computed backup
                    # paths (loop literal + gated OPENCODE_USER) — the
                    # defensive C0+DEL scrubs; clean values pass
                    # unchanged and the [DRY] row stays paste-able.
                    # THESE twins degrade-to-raw (the log() precedent):
                    # a tr-less host must not paste an empty-quoted
                    # `cp -a '/.' '/'` shape (#1088 a A2) — the raw
                    # values render instead. The other fallback-less
                    # twins degrade to EMPTY: on the WARN rows that is
                    # cosmetic information loss (the paired log row
                    # keeps the label in the record); on the fallback-
                    # less paste-duty rows (the git-heal [DRY] unset
                    # row, the git-protection mv hints) an empty
                    # operand FAILS LOUD instead of running a wrong
                    # command — accepted (#1088 b S1).
                    _un_ag_dir_disp="$(printf '%s' "$_un_ag_dir" | tr -d '\000-\037\177')" ||
                        _un_ag_dir_disp="$_un_ag_dir"
                    _un_ag_dirname_disp="$(printf '%s' "$_un_ag_dirname" | tr -d '\000-\037\177')" ||
                        _un_ag_dirname_disp="$_un_ag_dirname"
                    # The leaf follows the -m 700 doctrine of the shared
                    # backup root (#430): install-core.sh and update-core.sh
                    # create their leaves 700 — a plain `mkdir -p` leaf
                    # (755 under root umask) was the one world-traversable
                    # copy of the agent home on this root. The root itself
                    # stays at umask on purpose: world-traversable is what
                    # lets the DEFAULT_USER reach their own chowned 700
                    # leaf. The chmod re-assert comes AFTER the copy AND
                    # the ownership handover, both measured as root in a
                    # container: `cp -a src/. dst/` propagates the SOURCE
                    # dir's own mode AND owner onto the leaf (a 777
                    # agent-owned .agents produced a 777 agent-owned leaf
                    # past the mkdir -m 700) — an earlier chmod leaves an
                    # agent-owned window the mode must outlive, and
                    # chown -R never resets modes. After the handover the
                    # agent owns nothing on the path and 700 sticks.
                    # Loud-degrade, not arm-failing: the backup already
                    # exists here, "could not back up" would be the false
                    # claim.
                    if [ "$DRY_RUN" = true ]; then
                        echo "  [DRY] sudo mkdir -p '/var/backups/opencode-permissions-kit' &&""\
 sudo mkdir -m 700 '$_un_ag_dir_disp' && ! sudo test -L '$_un_ag_src_disp' &&""\
 sudo cp -a '$_un_ag_src_disp/.' '$_un_ag_dir_disp/' && sudo chmod 700 '$_un_ag_dir_disp'"
                    elif sudo mkdir -p "/var/backups/opencode-permissions-kit" 2>/dev/null &&
                        sudo mkdir -m 700 "$_un_ag_dir" &&
                        ! sudo test -L "$_un_ag_src" &&
                        sudo cp -a "$_un_ag_src/." "$_un_ag_dir/" 2>/dev/null; then
                        # (#438 a A2): the handover skip used to be silent —
                        # the success echo below promised a restore the
                        # stated audience could not read once the leaf is
                        # 700 and not their uid. Loud if/else now.
                        if id "$DEFAULT_USER" >/dev/null 2>&1; then
                            # (#438 b B1): the FAILURE corner of the handover
                            # was silent too — NFS root_squash on /var/backups,
                            # quota, an immutable leaf leave the backup
                            # undeliverable while the success echo below
                            # promised a restore. Loud like the chmod arm.
                            if ! sudo chown -R "$DEFAULT_USER" "$_un_ag_dir"; then
                                # stderr like every WARN/WARNING sibling in
                                # this file (#978): a diagnostic row, never
                                # data — an `out=$(opk uninstall --yes)`
                                # capture must not interleave it with the
                                # success rows.
                                echo "WARNING: could not hand the backup to '$DEFAULT_USER' — restoring needs sudo." >&2
                                log "agents backup owner handover failed: $_un_ag_dir"
                            fi
                        else
                            echo "WARNING: developer '$DEFAULT_USER' not found — backup stays agent/root-owned, restoring needs sudo." >&2
                            log "agents backup owner handover skipped: DEFAULT_USER '$DEFAULT_USER' missing"
                        fi
                        if ! sudo chmod 700 "$_un_ag_dir"; then
                            echo "WARNING: could not enforce mode 700 on $_un_ag_dir_disp — check it before restoring from there." >&2
                            log "agents backup mode assert failed: $_un_ag_dir"
                        fi
                        echo "Agent resources backed up: $_un_ag_dir_disp (restore with: cp -a $_un_ag_dir_disp/. ~/$_un_ag_dirname_disp/)"
                        log "agents backup before userdel: $_un_ag_dir"
                    else
                        # Names the failing commands like the WARN siblings
                        # (#211 f W2 — review-f class sweep); the act-time
                        # leaf recheck (#1301 a V3 — the sibling gates'
                        # exec-time-belt consistency) trips into this arm
                        # too, so the cause list names it.
                        echo "WARNING: could not back up $_un_ag_src_disp — its content will be deleted with the user""\
 (mkdir/cp/leaf-check failed)." >&2
                        log "agents backup FAILED before userdel: $_un_ag_dirname (mkdir/cp/leaf-check)"
                    fi
                fi
            done
            # A rootless container backend (docker-rootless/podman-rootless) enabled
            # linger and starts the user's systemd manager; userdel refuses while
            # that manager is running. Tear it down first (best-effort), then remove
            # the user.
            OC_UID=$(id -u "$OPENCODE_USER")
            run_q sudo loginctl disable-linger "$OPENCODE_USER"
            run_q sudo systemctl stop "user@$OC_UID.service"
            # Rootless podman storage keeps the home busy — reset it (best-effort).
            # XDG_RUNTIME_DIR follows the migrate runner's gate
            # (_ddev_migrate_run_as, #881 WO-3): set it only when
            # /run/user/<uid> exists — without a lingering session the
            # unconditional assignment pointed podman at a nonexistent
            # directory (this arm runs AFTER disable-linger/stop, so the
            # dir may already be gone here).
            if [ -d "/run/user/$OC_UID" ]; then
                run_q sudo -u "$OPENCODE_USER" XDG_RUNTIME_DIR=/run/user/"$OC_UID" podman system reset --force
            else
                run_q sudo -u "$OPENCODE_USER" podman system reset --force
            fi
            # Stopping the user manager can leave a rootless container's init
            # (e.g. docker-rootless `catatonit`) orphaned and re-parented to
            # init.scope; userdel refuses while ANY process of the user runs.
            # Kill stragglers (best-effort), then remove the user.
            run_q sudo pkill -9 -u "$OPENCODE_USER"
            sleep 1
            # The rc must reach the arms (#211 c W1): run_q ends in `|| true`
            # by design, so a failed userdel still printed "User … removed" —
            # userdel refuses while ANY process of the user runs (a straggler
            # the pkill above can miss). DRY_RUN keeps the [DRY] echo and the
            # success lines (the file's run_q convention).
            _udel_rc=0
            if [ "$DRY_RUN" = true ]; then
                echo "  [DRY] sudo userdel -r $OPENCODE_USER"
            else
                sudo userdel -r "$OPENCODE_USER" >/dev/null 2>&1 || _udel_rc=$?
            fi
            if [ "$_udel_rc" -eq 0 ]; then
                echo "User '$OPENCODE_USER' removed."
                log "user removed: $OPENCODE_USER"
            else
                echo "WARN: could not remove user '$OPENCODE_USER' (userdel failed)" >&2
                log "user removal FAILED for $OPENCODE_USER (userdel)"
            fi
        else
            echo "User '$OPENCODE_USER' kept."
        fi
    else
        echo "User '$OPENCODE_USER' does not exist."
    fi
}

# _un_revert_chown <root>: the revert loop's chown pass with the
# exec-time operand recheck (#267 — the _fsb_pass per-entry shape,
# fs-baseline.sh #211 a F1). The old one-shot
#   find <root> ! -type l ( -uid .. -o -gid .. ) -exec chown .. {} +
# classified every operand at SCAN time and never re-verified it at exec
# time — and the reverted trees are agent-group-writable (the baseline
# pattern), so a scanned regular file swapped for a symlink mid-walk
# made the root-run chown follow it and retarget an arbitrary
# out-of-tree path (ownership corruption). The userdel-before-loop
# mitigation fails exactly when userdel refuses on a live straggler
# process — WARN-and-continue — so the adversary can be live in the
# window. Shape: find streams NUL-separated operands into a temp file;
# an xargs worker then re-tests each LEAF with [ -L ] and re-walks every
# component between <root> and the operand immediately before the chown
# (chain-walker, #211 a F1). Anything that is a symlink NOW is a
# mid-walk swap (find ! -type l never emitted links) — skipped AND
# failed: entries left behind must degrade the closing log (the #211
# a F14 honesty class; un_rc_q turns rc nonzero into PARTIALLY + WARN).
# Swap-skips and genuine chown errors share the "find-chown failed"
# label deliberately: both mean "entries stayed behind — inspect the
# tree", and a per-cause channel through xargs is not worth the
# machinery (the fs-baseline twin logs the same way). Residual window
# (#420 a A4, recorded here): the per-operand recheck->chown gap is
# microsecond-scale and undetectable (same accepted shape as the
# handover pair's gate->op residual and _fsb_pass's) — since #1021 the
# chown carries -h, so a swap landing inside that window re-owns the
# LINK itself, never the dereferenced target: the ownership arm of the
# window is closed the way the kit's other link-exposed chowns close it
# (the heal-index-head, fs-baseline heal pin, tui-plugin and handover
# pairs all carry -h). The ROOT-swap
# window #420 a A5 named (the walk starting below the scan root) is
# CLOSED (#421): the worker head rechecks [ -L "$_root" ] per batch
# and refuses loud — the two-worker class sweep _fsb_pass rides.
# (#994 D7-sibling): the PRE-find starvation window is closed too —
# xargs runs the worker even on an EMPTY operand stream (no -r): a
# root swapped to a symlink before find starts streams nothing (the
# find's own ! -type l excludes the link root), and the old -r shape
# never invoked the worker — rc 0, a green revert over an unwalked
# tree. The recheck above now fires unconditionally; a legitimately
# empty tree (zero opencode-owned entries, real root) runs the worker
# once with zero operands and stays green — the observable outcome
# is unchanged. Remaining residual: the RUNNING batch mid-batch root
# swap — a swap after a batch head redirects that batch's remaining
# operands through the link (the batch window of the microsecond
# gap; the handover twin's executor comment records the same shape,
# #980 a A1).
# _un_show <value>: the display twin for the conf-root and worker
# render copies — the _ddev_migrate_show program (LC_ALL=C sed:
# non-printable AND backslash runs collapse run-wise to one '?' each)
# with the LF leg FIRST (tr converts the interior row-forgery byte to a
# C0 byte the sed run-collapse covers — sed is line-oriented and would
# pass the LF through every s/// leg; this restores the old tr -d
# form's no-raw-LF property, where the LF now degrades to one '?' per
# run instead of being deleted outright, review #1064 a A1 + b B3; the
# model's own LF residual is issue #943's).
_un_show() {
    printf '%s' "$1" | tr '\012' '\001' | LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/[\\][\\]*/?/g'
}

_un_revert_chown() { # <root>; UN_OC_UID/UN_OC_GID select, DEFAULT_USER/
    #                  UN_DEV_GROUP are the chown target
    _unr_root="$1"
    # Fail LOUD with a distinct message (#420 a A3): a silent || return 1
    # here is indistinguishable from the later find failure — the message
    # is what the pin discriminates on. Both guards below carry their own
    # distinct row (the find arm's joined in the bare-arm census fix):
    # the rows are observable on direct/diagnostic invocation paths (the
    # pins drive them that way) — the live loop call goes through
    # un_rc_q, which silences the helper's channels and folds every
    # cause into its "find-chown failed" STEP label by design (the
    # label-sharing decision in the header above). The rows name the
    # cause for any caller that renders them, never for the silenced
    # loop path.
    _unr_nul="$(mktemp "${TMPDIR:-/tmp}/opk-un-revert.XXXXXXXX")" || {
        echo "  WARN: cannot stage the revert operand stream (mktemp failed) — chown pass refused" >&2
        return 1
    }
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_unr_nul"
    fi
    # find's rc must survive (0.0.43b W4 shape): a wholesale find death
    # never counts as a green revert over a half-walked tree.
    # shellcheck disable=SC2024  # deliberate: the redirect is the
    # CALLER's (the dev-owned mktemp temp — dev can write it); sudo only
    # elevates find, whose stdout flows through the inherited fd — the
    # same capture _fsb_pass does via its _fsb_sudo variable.
    if ! sudo find "$_unr_root" ! -type l \( -uid "$UN_OC_UID" -o -gid "$UN_OC_GID" \) \
        -print0 >"$_unr_nul"; then
        echo "  WARN: cannot scan the revert operands (find failed) — chown pass refused" >&2
        rm -f "$_unr_nul" || true
        return 1
    fi
    _unr_rc=0
    # Render strip (issue #1012 b AB10, the #846 idiom): the display copy
    # travels into the worker as an ARGUMENT — the worker string stays
    # apostrophe-free (the conventions sh -c rule). The strip is the
    # _ddev_migrate_show twin (issue #1055): control bytes AND backslash
    # runs collapse run-wise, so the worker's dash echo cannot
    # re-materialize \n-style sequences into forged rows.
    _unr_show="$(_un_show "$_unr_root")"
    sudo xargs -0 sh -c '
        # $1 = scan root (the component walk bound), $2 = the chown
        # target, $3 = the stripped display copy of the scan root
        # (render-only), then the batch of NUL-separated operands xargs
        # appended. _fail accumulates across the WHOLE batch (0.0.44a
        # V9 shape): a for-loop status alone is the LAST command.
        _root=$1; shift
        _own=$1; shift
        _root_show=$1; shift
        # Scan-root recheck (#421): the component walk below starts
        # BELOW the root — a root swapped for a symlink between find
        # and this batch redirects every walk test (and the chown)
        # through it, where components are real directories and no
        # gate fires. Fail the batch loud; the degraded closing counts
        # the root as left behind (un_rc_q). This head runs even on an
        # EMPTY operand stream (xargs carries no -r, #994): a root
        # swapped to a symlink BEFORE find starts starved the old -r
        # shape — xargs skipped the worker, rc 0, a green revert over
        # an unwalked tree. The recheck now fires unconditionally.
        if [ -L "$_root" ]; then
            # Render strip (issue #1012 b AB10, the #846 idiom): the
            # display copy arrives as an ARGUMENT — the worker string
            # stays apostrophe-free (the conventions sh -c rule); the
            # [ -L ] gate keeps the raw operand.
            echo "  warn: scan root $_root_show was replaced by a symlink — revert chown batch refused" >&2
            exit 1
        fi
        _fail=0
        for _p in "$@"; do
            if [ -L "$_p" ]; then
                _fail=1
                continue
            fi
            # Parent-component recheck (#211 a F1): skip operands whose
            # path crosses a symlinked DIRECTORY below the scan root —
            # the leaf gate alone misses a parent swapped in the
            # scan->act window. String ops only: spaced paths survive.
            case "$_p" in
            "$_root"/*)
                _pre="$_root"
                _rest="${_p#"$_root"/}"
                while [ -n "$_rest" ]; do
                    case "$_rest" in
                        */*) _pre="$_pre/${_rest%%/*}"
                             _rest="${_rest#*/}" ;;
                        *)   _pre="$_p"; _rest="" ;;
                    esac
                    if [ -L "$_pre" ]; then
                        _fail=1
                        continue 2
                    fi
                done
                ;;
            esac
            # -h (issue #1021): plain chown dereferences — a swap in
            # the accepted recheck->chown gap above would re-own the
            # dereferenced target; -h acts on the operand itself and is
            # semantics-neutral here (find ! -type l plus the rechecks
            # never route a legitimate link to this line).
            chown -h -- "$_own" "$_p" || _fail=1
        done
        [ "$_fail" -eq 0 ]
      ' un-revert-chown "$_unr_root" "$DEFAULT_USER:$UN_DEV_GROUP" "$_unr_show" <"$_unr_nul" ||
        _unr_rc=$?
    rm -f "$_unr_nul" || true
    [ "$_unr_rc" -eq 0 ]
}

# Issue #74: the kit hands .ddev/ trees, app-type settings dirs and (typo3
# bootstrap) project roots over to the opencode user, and everything the
# agent/ddev created while running as opencode is opencode-owned too. Left
# as-is after an uninstall, those files belong to a user (or an orphaned
# uid, after userdel) the developer cannot follow — the project becomes
# inaccessible without sudo. Revert EVERYTHING the kit user owns back to
# the developer: matched by uid/gid so it also catches orphaned ids after
# the user removal above, and restricted to the registered project roots
# (same source of truth as the ACL cleanup). File CONTENTS are never
# touched — only owner and group.
un_projects_revert() {
    # UN_DEV_GROUP renders SANITIZED (#872, the update.sh audit-row idiom)
    # in the [DRY] chown hint below. Provenance: it is the live `id -gn`
    # result over DEFAULT_USER (un_context_load) — probe output, and no
    # shape gate covers it. Every byte outside A-Za-z0-9_.- becomes '?'
    # — spaces and UTF-8 bytes included — so a charset-clean value shows
    # as written. The raw value stays in UN_DEV_GROUP for the chown
    # revert argv (the argv-gate class routes to #886, not this render
    # arm), so the display copies instead of sanitizing in place.
    _un_devgrp_disp="$(printf '%s' "${UN_DEV_GROUP:-}" | tr -c 'A-Za-z0-9_.-' '?')"
    # Issue #1278: the loop's agent-home and whole-home refusal legs
    # resolve homes through getent — the health gate refuses the WHOLE
    # section when the binary is unusable or plantable, because a
    # planted answer would defeat the very refusals that keep the
    # root-run revert ops off the agent and developer homes (the
    # literal /home/$OPENCODE_USER spelling alone cannot cover a
    # relocated home, and the running dev's $HOME fallback cannot
    # either). Fail-closed: nothing reverts, the cause is named.
    if ! _un_getent_ok; then
        echo "WARN: project revert skipped — getent is missing or not executable; the root list""\
 cannot be checked against the agent and developer homes" >&2
        echo "      install the getent provider (Debian/Ubuntu: the libc-bin package)""\
 and re-run the uninstall" >&2
        log "project revert skipped: getent missing or broken"
        return 0
    fi
    while IFS= read -r root; do
        [ -z "$root" ] && continue
        # Render strip (issue #1012 a A8, the #846 idiom): every echo row
        # below prints the conf-derived root STRIPPED; every gate, case
        # and op operand keeps the raw value. The strip is the
        # _ddev_migrate_show twin (issue #1055): control bytes AND
        # backslash runs collapse run-wise — the tr control-only form
        # kept `\`, and dash echo re-materialized a surviving `\n`-style
        # sequence into a forged transcript row.
        _un_rootshow="$(_un_show "$root")"
        # The agent user's own home is never a project root — the
        # writer's dedicated refusal OUTSIDE its case blocklist
        # (sh/path-sane.sh project_path_sane, config.sh's and
        # install.sh's shared gate since issue #216 — two verbatim
        # copies at the time of review 0.0.39a S4), mirrored here
        # (#243 c Q1): the
        # root-run revert ops must never run over the directory that
        # carries the agent's own config and state. Lexical on purpose
        # and before the [ -d ] gate — the refusal holds even on a
        # host where the user or its home does not exist. The compare
        # takes the once-stripped form ONLY (#243 d Q1): it covers the
        # raw spelling as its no-trailing-slash case, so a trailing
        # slash cannot dodge it (#243 c Q1) while the predicate stays
        # exactly the writer's strip-then-compare shape; `//` forms
        # are the dot gate's job below. The compared value itself is
        # shape-gated right after install.conf is read (#243 e X1):
        # a corrupted conf value cannot defang this refusal.
        # pr-00263 a F10: getent alongside the literal spelling — a
        # relocated agent home refuses too (the config.sh twin).
        _un_agent_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
        if [ "${root%/}" = "/home/$OPENCODE_USER" ] ||
            { [ -n "$_un_agent_home" ] && [ "${root%/}" = "$_un_agent_home" ]; }; then
            echo "  Skipping agent home (never a project root): $_un_rootshow"
            continue
        fi
        # Whole-home refusal (#1210, the writer's refusal in
        # sh/path-sane.sh, mirrored for the hand-edited-conf class — the
        # update-core/config.sh reader twins): a conf row on the
        # DEVELOPER's whole home is never processed by the revert ops —
        # the baseline had given the agent group-write over every file
        # in it, the rc files included (a planted .bashrc line executes
        # as the developer on the next login shell). Exact match only,
        # lexical, before the existence gates, on the once-stripped form
        # (the agent-home arm's compare shape); base: getent on
        # DEFAULT_USER, the running dev's $HOME as the fallback (the
        # kit-surface arm below reuses the same derivation — round a
        # A11: one derivation serves both arms) — emptiness-gated first.
        # Round a A1: the realpath leg mirrors the writer's resolved-path
        # arm — an alias spelling of the whole home (the target of a
        # symlinked home entry) is a real directory no lexical compare
        # sees; a missing row whose parent exists still resolves (inert
        # by non-match), a realpath failure empties the leg via the
        # || true degrade.
        _un_dev_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
        [ -n "$_un_dev_home" ] || _un_dev_home="$HOME"
        _un_res="$(realpath "${root%/}" 2>/dev/null || true)"
        _un_dev_res=""
        [ -n "$_un_dev_home" ] &&
            _un_dev_res="$(realpath "$_un_dev_home" 2>/dev/null || true)"
        if { [ -n "$_un_dev_home" ] && [ "${root%/}" = "$_un_dev_home" ]; } ||
            { [ -n "$_un_res" ] && [ -n "$_un_dev_res" ] && [ "$_un_res" = "$_un_dev_res" ]; }; then
            echo "  Skipping your whole home (never a project root): $_un_rootshow"
            continue
        fi
        # Kit-surface refusal (#965, the writer's blacklist in
        # sh/path-sane.sh, mirrored for the hand-edited-conf class): the
        # kit's own read/write surfaces under the developer home are never
        # project roots — the revert ops below are root-run too, and a conf
        # line pointing at ~/.opencode (the binary pickup source),
        # ~/.config/opencode, ~/.config/openchamber or ~/.ddev must not be
        # processed. Exact match plus prefix; lexical on purpose, before
        # the existence gates (the agent-home arm's rationale). The
        # developer-home base: _un_dev_home, derived once for the
        # whole-home arm above (round a A11) — emptiness-gated first, a
        # prefix compare over an empty base accepts everything.
        _un_kit_surface=""
        if [ -n "$_un_dev_home" ]; then
            for _un_ks in .opencode .config/opencode .config/openchamber .ddev; do
                case "${root%/}" in
                    "$_un_dev_home/$_un_ks" | "$_un_dev_home/$_un_ks"/*)
                        _un_kit_surface="$_un_ks"
                        break
                        ;;
                esac
            done
        fi
        if [ -n "$_un_kit_surface" ]; then
            echo "  Skipping the kit's own surface (never a project root): $_un_rootshow"
            continue
        fi
        [ ! -d "$root" ] && continue

        # Form gate (#243 a X2): the sanctioned writer validates these
        # forms (sh/path-sane.sh project_path_sane — absolute, no
        # dot/empty segments); a hand-edited conf must not slip a `//etc` or
        # `/var/.`-style entry past the system-path blocklist below.
        # Same arm order as the writer: absolute first, then dots.
        case "$root" in
            /*) ;;
            *)
                echo "  Skipping non-absolute project path: $_un_rootshow"
                continue
                ;;
        esac
        case "$root" in
            *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
                echo "  Skipping malformed project path (dot, empty segment, whitespace, or glob): $_un_rootshow"
                continue
                ;;
        esac
        # Writer-parity normalization (#243 c X1), after the dot gate:
        # project_path_sane strips EVERY trailing slash before its
        # blocklist (sh/path-sane.sh — the #377 F1 loop; the reader
        # mirrors the normalized compare, its single strip stays exact
        # because the dot gate above already refused every `//` form).
        # The reader mirrors that so the bare arms without /* siblings
        # (/home, /var) are not open to their trailing-slash spellings:
        # /home/ and /var/ passed gate + blocklist lexically while the
        # writer refuses the stripped form. Placed here, not earlier:
        # every `//` form is already the dot gate's catch above, so at
        # most ONE trailing slash can remain and one strip is exact.
        # `/` strips to the empty string — keep it as `/` (the
        # blocklist's `/` arm refuses it). The skip echo below prints
        # the normalized path, still naming the conf entry.
        #
        # Deliberate divergence from the heal family (#1100 a Q3): the
        # reader gates in sh/git-protection-core.sh (_gp_root_ok),
        # heal-index-head (_gh_root_ok) and sh/git-heal-core.sh
        # (_ghc_root_ok) normalize `x//` and `x/.` spellings BEFORE
        # their form gate — a hand-edited line in those spellings ACTS
        # under the heal/protection family while this mirror refuses it
        # loud ("Skipping malformed project path") and its revert ops
        # never visit the root. That direction is under-clean and safe;
        # this mirror keeps the writer-parity order on purpose (the
        # path-sane gate twin), and the family gates' own comments name
        # the same split from their side.
        _un_root="${root%/}"
        [ -n "$_un_root" ] || _un_root="/"
        root="$_un_root"
        _un_rootshow="${_un_rootshow%/}"
        [ -n "$_un_rootshow" ] || _un_rootshow="/"
        # System-path blocklist — writer parity (#243 b X1, completed
        # by the normalization and agent-home refusal above, #243 c
        # X1/Q1): every system path project_path_sane refuses
        # (sh/path-sane.sh — its trailing-slash strip, its case
        # blocklist here in the writer's arm order, and its agent-home
        # refusal), so a hand-edited conf cannot drive the root-run
        # revert ops over system trees the sanctioned writer would
        # never store.
        # Scope of "parity" (#243 d X1, resolved by #418 a A2): the
        # writer's whitespace refusal (sh/path-sane.sh
        # `*[[:space:]]*` — a storage-format refusal, 0.0.39b C3) was
        # scoped OUT here (#243 a X2 disposition: "a spaced path never
        # lexically equals a system path, and [ ! -d ] plus full
        # quoting defang it"). #247's reader-parity wave closed the
        # pending mirror-or-scope decision the OTHER way: the arm is
        # mirrored now (this case arm above), matching the update-core
        # and config.sh refresh readers — every reader's FORM gate
        # refuses the same spellings (an existence gate may still eat a
        # NONEXISTENT line silently first; docs/reference/files.md
        # names the nuance), and no consumer of a hand-edited conf
        # processes an entry the writer would never store.
        # Deliberate residual, pinned in the unit suite (formerly the
        # documented /tmp + /var/tmp divergence, closed by #479 a F10):
        # the scratch arms below screen the prefixes like the writer
        # does — the unit-suite seam OPK_READER_TMP_ROOTS=1 re-opens
        # them for the sandboxed fixtures (see the arms for the full
        # rationale, including the former bounded-ops argument).
        # #377 (review #370 a O1) + pr-00429 a A1: the /var families are
        # FHS-complete — /var/account, /var/backups, /var/crash, /var/games,
        # /var/local, /var/lock, /var/opt, /var/run (verbatim parity with
        # path-sane.sh).
        case "$root" in
            / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
                /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
                /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /usr | /usr/* | \
                /var | /var/account | /var/account/* | /var/backups | /var/backups/* | /var/cache | \
                /var/cache/* | /var/crash | /var/crash/* | /var/games | /var/games/* | /var/lib | \
                /var/lib/* | /var/local | /var/local/* | /var/lock | /var/lock/* | /var/log | \
                /var/log/* | /var/mail | /var/mail/* | /var/opt | /var/opt/* | /var/run | \
                /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
                echo "  Skipping system path: $_un_rootshow"
                continue
                ;;
        esac

        # Scratch-prefix arms (#479 a F10, the update-core/config.sh
        # reader twins): the writer (path-sane.sh) refuses /tmp and
        # /var/tmp; the uninstaller's documented divergence kept them
        # processable (unit fixtures live there, and a temp-prefix
        # entry is bounded — uid/gid-matched chown, kit-gid ACL strip
        # and one setgid-bit clear). A hand-edited or stale conf line
        # pointing into the world-writable scratch prefixes is exactly
        # the hand-edited-conf shape fs-baseline anticipates: screened
        # like the writer now. The unit-suite seam
        # OPK_READER_TMP_ROOTS=1 (the OPK_INSTALL_CONF test-seam
        # pattern) re-opens them: the sandbox policy pins unit-fixture
        # roots under /tmp and /var/tmp; nothing the kit ships ever
        # sets the seam. Own echo text, so the blocklist extractor's
        # block-identity key ("Skipping system path") keeps excluding
        # this block — the scratch set is tripwired separately.
        if [ "${OPK_READER_TMP_ROOTS:-}" != "1" ]; then
            case "$root" in
                /tmp | /tmp/* | /var/tmp | /var/tmp/*)
                    echo "  Skipping scratch prefix: $_un_rootshow"
                    continue
                    ;;
            esac
        fi

        # Symlinked root gate (issue #245): [ ! -d ] above follows a
        # link, so a conf entry that IS a symlink reaches the ops —
        # which then dereference the operand: chmod g-s and setfacl
        # -R -x land on the TARGET directory (one mode bit, one ACL
        # entry per table, non-recursive — measured, issue #245) while
        # the find-chown walk visits nothing. Skip loudly instead: no
        # revert ops on an object that is not the configured root.
        # Checked on the NORMALIZED root (the #243 c-wave strip above):
        # a `link/` spelling would dodge a lexical [ -L ] — [ -L
        # "path/" ] is false because the kernel resolves through the
        # slash (measured, issue #245).
        if [ -L "$root" ]; then
            echo "  Skipping symlinked project path (register the target directory instead): $_un_rootshow"
            continue
        fi

        # Per-root partial causes (#218): failed ops (recorded by
        # un_rc_q) and unknown-id skips both land in this ONE
        # list — the closing log below reports them instead of
        # claiming completion. The former second mechanism
        # (_un_acl_skipped, 0.0.42h S1) is folded in here.
        _un_partial=""
        _un_revert_failed=0
        echo "  Reverting kit ownership in: $_un_rootshow"
        if [ -n "$UN_OC_UID" ] && [ -n "$UN_OC_GID" ]; then
            # No -xdev on purpose: project roots are often separate mounts
            # (the e2e bind-mounts them; NFS/overlay in the wild) — the
            # revert must follow, exactly like the setfacl -R below.
            # ! -type l (0.0.42e S1) is the SCAN-time half: it keeps
            # statically planted links out of the operand stream; the
            # exec-time half — per-operand leaf recheck + component walk
            # immediately before each chown — lives in _un_revert_chown
            # (#267, the _fsb_pass shape; leaf and mid-walk parent swaps
            # never retarget the chown — a swap of the ROOT itself
            # surfaces at the worker batch-head recheck, #421, and the
            # pre-find starvation window is closed too, #994: the worker
            # runs even on an empty stream; the RUNNING batch mid-batch
            # root swap remains, the recorded _fsb_pass residual, see
            # the helper's header). The ACL/mode acts below pair their
            # own immediate root recheck (#1021): the static-link gate
            # above disposed only loop-ENTRY links, and the gate->act
            # window spans this whole pass.
            # DRY names the real command shape, not the helper (the
            # un_rc_q [DRY] echo would print "_un_revert_chown <root>").
            if [ "$DRY_RUN" = true ]; then
                echo "  [DRY] sudo find $_un_rootshow ! -type l \( -uid $UN_OC_UID -o -gid $UN_OC_GID \)""\
 -print0 | exec-time recheck + chown $DEFAULT_USER:$_un_devgrp_disp"
            else
                un_rc_q "find-chown" _un_revert_chown "$root"
            fi
        else
            _un_partial="${_un_partial:+$_un_partial, }opencode user unknown (chown skipped)"
            echo "    opencode user unknown — skipped (chown manually if files are locked)"
        fi
        # Mid-revert root-swap recheck (issue #1021, the #421 batch-head
        # shape applied block-wise, the #1019 per-act template): the
        # static-link gate above disposed only a conf entry that IS a
        # symlink at loop ENTRY — the window from that gate to the acts
        # below spans the entire find-chown pass (minutes on large
        # trees), and every act here dereferences its operand: setfacl
        # -R -x and both chmod strips land on the TARGET of a root
        # swapped in the window. The act block pairs with an immediate
        # [ -L ] recheck; a link skips loud — warn + the partial list
        # (the un_rc_q honesty contract: never a green close over
        # skipped acts, the closing log degrades to PARTIALLY). A swap
        # landing between the acts below stays the spawn-length
        # accepted residual (no atomic check-and-act in POSIX sh) —
        # and a swap landing DURING one act stays its running-act twin
        # (the helper header's recorded running-batch shape): setfacl
        # -R re-resolves its walk per step, so a mid-walk swap
        # redirects the walk REMAINDER onto the swap target's tree —
        # kit-principal removals there, never a grant escalation
        # (these acts only remove the kit's own entries and bits),
        # but not the single-entry weight a between-acts swap carries.
        if [ -L "$root" ]; then
            echo "  WARN: project path became a symlink mid-revert — ACL and mode acts skipped: $_un_rootshow" >&2
            _un_partial="${_un_partial:+$_un_partial, }root swapped to a symlink mid-revert (ACL/mode acts skipped)"
        else
            echo "  Cleaning kit ACLs from: $_un_rootshow"
            # Dual-principal targeted removal (0.0.42e C4, corrected
            # 0.0.42g S1): the baseline writes g:<OPENCODE_GROUP> entries
            # (fs_baseline_root hands the opencode group — access traversal
            # plus defaults); dev-group qualifiers cover traversal grants
            # and older kit shapes. The former `setfacl -R -b`/`-k` wiped
            # ALL extended ACLs — including pre-existing user entries
            # install never owned. -x is a no-op (rc 0) on absent entries,
            # live-verified for both the access and the default table.
            # Qualifiers are NUMERIC (0.0.42f C2): a name qualifier dies at
            # parse time when the name does not resolve; the gids survive
            # the userdel above (captured before, orphan-proof). A principal
            # whose gid is UNKNOWN is skipped loudly with its manual hint —
            # never silently (0.0.42h S1) — and lands in the partial list
            # so the closing log says "partial" when one was skipped.
            for _un_acl_pair in "opencode group:$UN_OC_GID" "dev group:$UN_DEV_GID"; do
                _un_acl_label="${_un_acl_pair%%:*}"
                _un_acl_gid="${_un_acl_pair#*:}"
                if [ -z "$_un_acl_gid" ]; then
                    _un_partial="${_un_partial:+$_un_partial, }${_un_acl_label} id unknown"
                    # Display twin (#1076 pr 1 — the sudoers WARN comment):
                    # the label is a kit literal (the pair split) —
                    # vacuous-today, the defensive scrub.
                    _un_acl_label_disp="$(printf '%s' "$_un_acl_label" | tr -d '\000-\037\177')"
                    echo "    ${_un_acl_label_disp} id unknown — its ACL entries left in place""\
 (remove manually: setfacl -R -x g:<gid> -d -x g:<gid>)"
                    continue
                fi
                un_rc_q "setfacl -x g:$_un_acl_gid" sudo setfacl -R -x "g:$_un_acl_gid" "$root"
                un_rc_q "setfacl -d -x g:$_un_acl_gid" sudo setfacl -R -d -x "g:$_un_acl_gid" "$root"
            done
            un_rc_q "chmod g-s" sudo chmod g-s "$root"
            # #821 U9: the #655-era baseline healed the project ROOT sticky +t
            # (introduced 09eec1d5, #655 a); the strip runs on the UPDATE/heal
            # side only (_fsb_heal_git's chmod -t root strip, #702/#703), so a
            # #655-era-healed root without an intervening strip pass kept the
            # kit-set bit through "Uninstall complete.". Belt-only: post-revert
            # every entry is developer-owned and the sticky is inert — the
            # honesty-of-contract fix. The current baseline's .git and
            # .git/worktrees stickies stay (they are the model's own sharing
            # mode, inert after the userdel above — not a #655 residual).
            un_rc_q "chmod -t" sudo chmod -t "$root"
        fi
        # Closing log conditioned on what actually happened (#218, the
        # deferred #211 c W1 class sweep; degraded wording #243 a X1):
        # every op site above reports its rc, and every skip cause is
        # in the same list — full success keeps the old line, anything
        # else degrades to PARTIALLY completed naming the causes and
        # never asserts the clause that failed (a failed find-chown
        # must not read as "ownership reverted"). A FAILED op
        # additionally WARNs on stderr and leaves a FAILED log line; a
        # pure skip (unknown id) keeps its own echo only — not
        # attempted is not failed.
        if [ -z "$_un_partial" ]; then
            log "project ownership reverted + kit ACL entries removed: $root"
        else
            log "project revert PARTIALLY completed ($_un_partial): $root"
            if [ "$_un_revert_failed" -eq 1 ]; then
                # Display twin (#1076 pr 1 — the sudoers WARN comment);
                # the root render is the _un_rootshow twin already.
                _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
                echo "WARN: could not fully revert $_un_rootshow ($_un_partial_disp)" >&2
                log "project revert FAILED for: $root ($_un_partial)"
            fi
        fi
    done <"$UNINSTALL_PROJECTS_CONF"
}

# Kit config directories + runtime artifacts removal section (rc observed).
un_config_dirs_remove() {
    echo ""
    echo "--- Removing kit config directories + runtime artifacts ---"
    # rc-observing removal (#243 a S1/S2 — the #211 c W1 class sweep this
    # wave owes; the early removal sections above route through un_rc_q
    # since pr-00263 a F3 — the six `run` sites the #243 wave missed, plus
    # the legacy-shape siblings): the former `run` ops fed an
    # unconditional "Removed." + success log even when an rm failed. Same
    # ops through un_rc_q now; a failure lands in the partial list and
    # degrades the closing claim. DRY_RUN keeps the [DRY] echoes and the
    # success lines (the run_q convention, #211 b W1).
    _un_partial=""
    _un_revert_failed=0
    # #746 a A2: set by the sysctl rm arm below; the closing enumeration
    # names the file only when that arm ran (under DRY_RUN the flag
    # still sets — the audit record then carries the [DRY] mark,
    # #961 U3).
    _un_sysctl_gone=0
    un_rc_q "rm /run/opencode-permissions-kit" sudo rm -rf /run/opencode-permissions-kit
    # Router-port sysctl drop-in (#681 site 3): the name is ddev-flavored,
    # not kit-namespaced, so a foreign file at it (an admin's own
    # ddev-rootless tuning) must survive. Byte-equality with the kit's
    # exact one-line write is the ownership proof; probes run at the
    # rm's authority (sudo) like the openchamber twin below — a hardened
    # /etc/sysctl.d must not hide a kit file from removal.
    if sudo test -f /etc/sysctl.d/99-ddev-rootless.conf &&
        [ "$(sudo cat /etc/sysctl.d/99-ddev-rootless.conf 2>/dev/null)" = 'net.ipv4.ip_unprivileged_port_start=80' ]; then
        un_rc_q "rm 99-ddev-rootless.conf" sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf
        # Feeds the closing enumeration (#746 a A2): the success log
        # names this file only when the rm arm ran — a foreign file at
        # the name takes the skip arm below and the log must not claim
        # a removal that did not happen (audit-log honesty; under
        # DRY_RUN the flag still sets — the [DRY] echo + success lines
        # keep the stdout convention #211 b W1, and the audit entries
        # carry the [DRY] mark, #961 U3).
        _un_sysctl_gone=1
    elif sudo test -e /etc/sysctl.d/99-ddev-rootless.conf; then
        # #746 a A4: no parenthetical reason — this arm also fires for
        # content the probe could not read (hardened perms) and for
        # non-regular entries (test -f fails, test -e passes), where
        # "content differs" would assert a comparison that never ran;
        # the bare not-kit-owned wording matches the wrapper/cli
        # sections and is truthful in every case.
        echo "/etc/sysctl.d/99-ddev-rootless.conf is not kit-owned — left untouched."
        log "sysctl drop-in kept: not kit-owned at /etc/sysctl.d/99-ddev-rootless.conf"
    fi
    # OpenChamber policy pin (issue #154): remove only what the kit wrote —
    # a policy.json byte-identical to the kit's one-liner. Any other content
    # is admin-owned and stays; /etc/openchamber itself only goes when empty
    # (OpenChamber may own more files in it). The non-namespaced path is
    # deliberate (#681 site 3): /etc/openchamber/policy.json is OpenChamber's
    # canonical config path — the kit cannot rename it, so content (not name)
    # is the ownership proof. Byte-equality since #924 U5, the update twin's
    # gate (update_redeploy_openchamber): the former substring grep also
    # matched an admin-EXTENDED policy (kit substring + admin keys) and
    # deleted the admin's additions whole — the section's own "any other
    # content is admin-owned and stays" comment notwithstanding. The exact
    # bytes are the write shape (install's opt-in / openchamber-secure /
    # update re-apply all write the same one-liner; $(cat) folds the
    # trailing newline away on both sides of the compare).
    # Issue #164: uninstall.sh runs as the developer (root is refused), so the
    # presence probe and the content read run at the write's authority (sudo) —
    # an admin 0700 /etc/openchamber must not hide a kit pin from removal.
    # Pin removal observes its rc too (#243 a S2): the success log fires only
    # when the rm actually succeeded — audit-log arm pattern (#211 c W1).
    _un_oc_expected='{ "opencodeBinary": "/usr/local/bin/opencode" }'
    if sudo test -f /etc/openchamber/policy.json &&
        [ "$(sudo cat /etc/openchamber/policy.json 2>/dev/null)" = "$_un_oc_expected" ]; then
        if [ "$DRY_RUN" = true ]; then
            echo "  [DRY] sudo rm -f /etc/openchamber/policy.json"
            echo "  [DRY] sudo rmdir /etc/openchamber"
            log "openchamber policy pin removed (kit-owned content only)"
        elif sudo rm -f /etc/openchamber/policy.json >/dev/null 2>&1; then
            sudo rmdir /etc/openchamber 2>/dev/null || true
            log "openchamber policy pin removed (kit-owned content only)"
        else
            _un_partial="${_un_partial:+$_un_partial, }openchamber policy pin rm failed"
            _un_revert_failed=1
            echo "WARN: could not remove the openchamber policy pin (rm failed)" >&2
            log "openchamber policy pin removal FAILED (rm)"
        fi
    elif sudo test -e /etc/openchamber/policy.json; then
        # The #746 a A4 wording: no parenthetical reason — this arm also
        # fires for content the probe could not read (hardened perms) and
        # for non-regular entries, where "content differs" would assert a
        # comparison that never ran.
        echo "/etc/openchamber/policy.json is not kit-owned — left untouched."
        log "openchamber policy pin kept: not kit-owned at /etc/openchamber/policy.json"
    fi
    un_rc_q "rm /etc/opencode-permissions-kit" sudo rm -rf /etc/opencode-permissions-kit
    if [ -z "$_un_partial" ]; then
        echo "Removed."
        # The sysctl name rides the enumeration only when the rm arm
        # ran (#746 a A2) — a foreign file at the name survives and the
        # log must not claim it among the removed artifacts (a dry
        # run's audit entries are [DRY]-marked records, #961 U3 — was
        # the intended-outcome convention, D2-qualified #746 b).
        _un_artifacts="/etc/opencode-permissions-kit, /run/opencode-permissions-kit"
        if [ "${_un_sysctl_gone:-0}" = 1 ]; then
            _un_artifacts="$_un_artifacts, 99-ddev-rootless.conf"
        fi
        log "config dirs + runtime artifacts removed ($_un_artifacts)"
    else
        log "config dirs + runtime artifacts PARTIALLY removed ($_un_partial)"
        # Every partial cause in this section is a FAILED op — the skip
        # arms (openchamber foreign content, the #681 sysctl content
        # gate) add no partial — so flag and list coincide; the gate
        # mirrors the project loop's closing and keeps a future skip
        # cause from false-WARNing; the openchamber arm sets the flag so
        # the state is never write-only here (#243 b Q2).
        if [ "$_un_revert_failed" -eq 1 ]; then
            # Display twin (#1076 pr 1 — the sudoers WARN comment).
            _un_partial_disp="$(printf '%s' "$_un_partial" | tr -d '\000-\037\177')"
            echo "WARN: could not fully remove config dirs + runtime artifacts ($_un_partial_disp)" >&2
        fi
    fi
}

# Audit log removal section (consent prompt, rc observed).
un_audit_log_remove() {
    echo ""
    echo "--- Removing audit log ---"
    if [ "$(prompt_yn "Delete audit log too? (recommended)" "y")" = "y" ]; then
        # Log the outcome, not the intent (#211 c W1): the log line used to
        # fire BEFORE the rm — a removal run_q silenced could fail with the
        # audit trail already claiming success. DRY_RUN keeps the [DRY] echo
        # and the success lines (the run_q convention).
        _al_rc=0
        if [ "$DRY_RUN" = true ]; then
            echo "  [DRY] sudo rm -rf /var/log/opencode-permissions-kit"
        else
            sudo rm -rf /var/log/opencode-permissions-kit >/dev/null 2>&1 || _al_rc=$?
        fi
        if [ "$_al_rc" -eq 0 ]; then
            echo "Audit log removed."
            log "audit log removed: /var/log/opencode-permissions-kit"
        else
            # Names the failing command like the userdel/gpasswd arms
            # (#211 e W3 — review-e wording finding).
            echo "WARN: could not remove the audit log at /var/log/opencode-permissions-kit (rm failed)" >&2
            log "audit log removal FAILED for /var/log/opencode-permissions-kit (rm)"
        fi
    else
        log "audit log kept (requested by user)"
        echo "Audit log kept at /var/log/opencode-permissions-kit"
    fi
}
