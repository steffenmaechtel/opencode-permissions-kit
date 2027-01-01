# shellcheck shell=sh
# opencode permissions kit -- install-core.sh
#
# The install run's phase logic (issue #346, wave 3): the three phases
# of install.sh as functions — pure code movement, output byte-identical
# except the helpers extracted for unit pinning (see below).
# Sourced (never executed) by install.sh via kit_source from $SCRIPT_DIR
# — the checkout, or the streamed fetch tree (install.sh re-points
# SCRIPT_DIR at $_FK_DIR before the first kit_source; deliberately NO
# deployed-$LIBDIR fallback, install.sh never runs from the installed
# tree — updates go through update.sh). POSIX sh, no top-level side
# effects (definitions and comments only). The functions run in the
# CALLER's shell under its `set -eu`: they read the globals install.sh
# sets before the phase calls (KIT_BRANCH, VERSION, LIBDIR, SCRIPT_DIR,
# OPENCODE_USER, OPENCODE_GROUP, SKIP_PROMPTS, PREDEFINED_PROJECTS,
# PROJECTS_ARG_SPACED, SECURE_GIT_CONFIG, CONTAINER_BACKEND_OPT,
# SKIP_DDEV_MIGRATION, MIGRATE_AGENTS_OPT, DDEV_DEV_OWNED,
# DDEV_SETTINGS_GIVEN,
# GIT_FLAG_GIVEN, OPENCHAMBER_POLICY_OPT/GIVEN, FORCE_UNSUPPORTED_DISTRO
# via _distro_gate) and call the entry's
# helpers (banner, confirm, _yes_no_backup_menu, _distro_gate,
# _py3_health_probe, _root_user_gate, _tmp_track) plus the shared libs
# install.sh sources first (ui_*, log, kit_source'd sh/ helpers:
# ddev_handover_*, ddev_migrate_*, fs_baseline_root, project_path_sane,
# git_check_report, staged_write, sudoers_deploy, secure_binary,
# copy_*_atomic, kit_link_owned, lib_deploy, agent_config_render,
# tui_plugin_sync_user,
# browser_bridge_*, agent_home_sane). Cross-phase state stays global by
# design: do_plan_phase resolves the run (DEFAULT_USER, DEV_HOME,
# PROJECT_TILDE_HOME, MODE, BACKUP_DIR/_BK_FAIL, PROJECTS_ROOTS,
# OPENCODE_GROUP, CONTAINER_BACKEND, SECURE_GIT_CONFIG,
# OPENCHAMBER_POLICY, DDEV_BIN_DEV); do_ddev_phase reads those and sets
# DD_MIG_DUMP_DIR; do_deploy_phase consumes all of them — install.sh's
# closing summary reads VERSION/KIT_BRANCH/CONTAINER_BACKEND/
# PROJECTS_ROOTS/DD_MIG_DUMP_DIR/SECURE_GIT_CONFIG/OPENCHAMBER_POLICY/
# BACKUP_DIR/_BK_FAIL/DEV_HOME after the last phase.
#
# The four small helpers above their phases (install_reuse_home_guard,
# install_reuse_group_guard, install_project_roots_select,
# install_agents_form_normalize) are NOT new logic: they are the exact
# blocks tests/unit/test-install-args.sh used to extract by indentation
# anchors (#346 wave 3 closes the #396 payoff — the pins source this lib
# and call them, test-install-core.sh); their bodies keep the block
# content with 4 spaces less indent, nothing else moved.
# install_dev_home_resolve (issue #1047, the getent-required posture,
# born from #958's warn row) is the one helper born here — new logic,
# not an extraction; its rationale sits on its definition.

# --- plan-phase helpers (extracted for unit pinning, #346 wave 3) ---------------

# reuse-guard-home (0.0.44a V15, maintainer decision: fail-loud):
# every agent-side provision writes /home/<agent>, and the runtime
# (sudo env_reset, the wrapper) reads the user's REAL passwd home —
# a deviating home would park config, TUI registration and CA in a
# shadow home nobody reads: protections silently absent under a
# success banner. Rejected with remediation instead.
install_reuse_home_guard() {
    _oc_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
    if [ "$_oc_home" != "/home/$OPENCODE_USER" ]; then
        # The refusal rows render the SANITIZED display copy (#921, the
        # #872 _oc_grp_disp idiom): _oc_home is getent probe output over a
        # hand-editable root-owned passwd db, no shape gate covers it, and
        # a control-byte home must not forge transcript rows. Every byte
        # outside the path allowlist (A-Za-z0-9_./-) becomes '?'; the raw
        # value stays the gate operand above, so the display copies
        # instead of sanitizing in place.
        _oc_home_disp="$(printf '%s' "$_oc_home" | tr -c 'A-Za-z0-9_./-' '?')"
        ui_error "user '$OPENCODE_USER' exists with home '$_oc_home_disp',""\
 but the kit provisions /home/$OPENCODE_USER — the runtime reads the passwd home,"
        ui_error "so config, TUI registration and the mkcert CA would land in a shadow home."
        ui_error "Move the user's home or remove the user, then re-run."
        log "reuse refused: home deviation ($OPENCODE_USER -> $_oc_home_disp)"
        exit 1
    fi
}

# reuse-guard-group (0.0.44a V15): the primary group becomes the
# sharing group — the group baseline widens onto it. A foreign
# primary group widens the kit onto users it was never meant for.
install_reuse_group_guard() {
    _oc_pgrp="$(id -gn "$OPENCODE_USER" 2>/dev/null || true)"
    if [ "$_oc_pgrp" != "$OPENCODE_USER" ]; then
        # The refusal rows render the SANITIZED display copy (#921, the
        # #872 _oc_grp_disp idiom): _oc_pgrp is `id -gn` probe output over
        # a hand-editable root-owned group db, no shape gate covers it,
        # and a control-byte group must not forge transcript rows. Every
        # byte outside A-Za-z0-9_.- becomes '?'; the raw value stays the
        # gate operand above, so the display copies instead of sanitizing
        # in place.
        _oc_pgrp_disp="$(printf '%s' "$_oc_pgrp" | tr -c 'A-Za-z0-9_.-' '?')"
        ui_error "user '$OPENCODE_USER' exists with primary group '$_oc_pgrp_disp', but the kit's""\
 sharing group IS the user's own primary usergroup (useradd -m default)"
        ui_error "— a foreign primary group would widen the group baseline onto it."
        ui_error "Point the user's primary group at a group of its own name, or remove the user, then re-run."
        log "reuse refused: primary group deviation ($OPENCODE_USER -> $_oc_pgrp_disp)"
        exit 1
    fi
}

# Developer-home resolver (issue #1047, the getent-required posture):
# DEV_HOME's resolution (do_plan_phase) is getent with NO fallback —
# the old /home/<name> guess provisioned a RELOCATED developer home's
# ddev discovery, rc hooks, the deny-all config and the TUI theme into
# a shadow directory under a success banner (#958 class). getent is a
# REQUIRED kit dependency: supported distros carry it always (glibc's
# libc-bin; Alpine ships one too but sits outside the support matrix),
# so the refusal costs supported
# hosts nothing — only an unusable getent or an unresolvable user
# refuse. Two named causes, both loud: getent unusable means presence
# AND executability failed (the shells disagree on a broken getent —
# bash's command -v reports a non-executable PATH file, dash's returns
# nothing; either way the resolution stays dead, rc 126/127 swallowed
# by || true at the capture — a broken getent refuses exactly like an
# absent one, the #1046 a S1 probe), a healthy getent with an empty
# answer means no passwd entry or an empty home field (the residual
# the health probe cannot see). Direct call at the resolution site —
# never captured: the ui_error rows render on stdout, a capture would
# swallow them under set -e. Assigns DEV_HOME on success, exits 1 on
# every refusal. The user name renders raw in the rows: the charset
# gate in do_plan_phase refused anything outside A-Za-z0-9_.- before
# this runs. The agent-user twin stays its own guard
# (install_reuse_home_guard).
install_dev_home_resolve() {
    _idhr_bin="$(command -v getent 2>/dev/null || true)"
    _idhr_ok=0
    # Absolute-value gate (issue #1205, the #1120 family shape):
    # command -v output is operator-influenced via PATH — only an
    # ABSOLUTE path ever feeds the [ -x ] probe. The old */* arm let a
    # relative slash-form (a cwd-PATH hit) classify against THIS
    # process's CWD: a planted executable passed the probe, the refusal
    # was skipped, and the downstream `getent passwd` executed it by
    # name. A bare name (builtin/function — getent never is one) and a
    # relative hit are both non-verdicts and refuse fail-closed.
    case "$_idhr_bin" in
        /*) [ -x "$_idhr_bin" ] && _idhr_ok=1 ;;
    esac
    if [ "$_idhr_ok" -eq 0 ]; then
        ui_error "getent is required but not installed or not executable."
        ui_error "the kit resolves every user home through it — install the getent""\
 provider (Debian/Ubuntu: the libc-bin package) and re-run"
        log "install refused: getent missing or broken"
        exit 1
    fi
    _idhr_home="$(getent passwd "$1" 2>/dev/null | cut -d: -f6 || true)"
    [ -n "$_idhr_home" ] || {
        ui_error "cannot resolve the home of '$1' — no passwd entry or an empty home field."
        ui_error "the developer-side provisions (ddev discovery, rc hooks, the deny-all""\
 config, the TUI theme) would have no target directory — fix the passwd entry (usermod -d) and re-run"
        log "install refused: no resolvable home for $1"
        exit 1
    }
    DEV_HOME="$_idhr_home"
}

# Step-2 interactive selection (ui_section .. done), extracted whole:
# reads PREDEFINED_PROJECTS-armed globals (options is built inside), sets
# PROJECTS_ROOTS; the two EOF-bail guards (0.0.44a V6 / 0.0.44b W6) live
# in its loops.
install_project_roots_select() {
    ui_section "Project roots"
    echo "Select project directories (space-separated numbers), or 'c' for custom, 's' to skip."

    num=1
    options=""
    for dir in /var/www/vhosts /var/www/html /var/www; do
        if [ -d "$dir" ]; then
            # Display twin (#1076 pr 2, the Tier-B echo family — this file's
            # class comment): every twin below strips a kit-internal value
            # for a terminal row. Path-shaped kit values take the A4 charset
            # strip (tr -c to '?'), echo-side is byte-safe there (A4 masks
            # backslash, the #1083 a A1 dash-echo hazard); labels and
            # tool-stdout read-backs take C0+DEL (A4 would mask spaces) with
            # the printf-side renderer. A live hostile value enters only via
            # assignment drift; no twin carries a fallback — the rows are
            # informational/paste-duty WITHOUT record duty, and a tr failure
            # dies loud under set -e (the b-S1 accepted shape, #1088).
            # $dir: this hardcoded roots list — vacuous-today. The raw value
            # stays every operand.
            _dir_disp="$(printf '%s' "$dir" | tr -c 'A-Za-z0-9_./-' '?')"
            echo "  [$num] $_dir_disp"
            options="$options $dir"
            num=$((num + 1))
        fi
    done
    if [ -z "$options" ]; then
        ui_warn "no standard directories found."
    fi
    echo "  [c] Custom path(s)"
    echo "  [s] Skip (no project baseline, only user + wrapper)"
    # Re-ask until the selection resolves: an out-of-range number or stray
    # input used to yield an empty root list and silently continue (0.0.38 C11).
    # Empty reads count toward a bail-out (0.0.44a V6): EOF without a
    # terminal (checkout runs without --yes from cron/CI/ssh -T) used to
    # spin this loop forever — five consecutive empties abort loudly.
    _sel_done=""
    _sel_empty=0
    selection=""
    while [ -z "$_sel_done" ]; do
        printf "  > "
        _ui_read selection
        if [ -z "$selection" ]; then
            _sel_empty=$((_sel_empty + 1))
            if [ "$_sel_empty" -ge 5 ]; then
                ui_error "no usable input after 5 empty reads (EOF without a terminal?) — aborting."
                exit 1
            fi
            continue
        fi
        _sel_empty=0

        case "$selection" in
            [Cc]*)
                echo "Enter paths (space-separated):"
                _custom=""
                custom=""
                _custom_empty=0
                while [ -z "$_custom" ]; do
                    printf "  > "
                    _ui_read custom
                    # custom-path-bail (0.0.44b W6): the same EOF
                    # guard as the outer loop — without it a dead
                    # stdin spun this sub-loop forever.
                    if [ -z "$custom" ]; then
                        _custom_empty=$((_custom_empty + 1))
                        if [ "$_custom_empty" -ge 5 ]; then
                            ui_error "no usable input after 5 empty reads (EOF without a terminal?) — aborting."
                            exit 1
                        fi
                        continue
                    fi
                    _custom_empty=0
                    # Glob gate (issue #372 A2, the --projects sibling's
                    # 0.0.42f S2 rule): the for-loop below expands $custom
                    # UNQUOTED — a word with glob characters that matches
                    # files silently substitutes them for what was typed.
                    # Reject the raw input before that loop runs.
                    case "$custom" in
                        *[\*\?\[]*)
                            # Render strip (#1075 Tier A, the pr-01080 a A1
                            # ledger line; the _iprs_show idiom below): the
                            # refusal row shows the sanitized copy of the
                            # dialog self-input — ESC bytes ride in with the
                            # glob characters and must not forge the
                            # transcript row. Raw $custom stays the gate
                            # operand above.
                            _iprs_custom_show="$(printf '%s' "$custom" | tr -c 'A-Za-z0-9_./-' '?')"
                            ui_error "paths must not contain glob characters (* ? [): $_iprs_custom_show"
                            continue
                            ;;
                    esac
                    _custom=""
                    _bad=""
                    for p in $custom; do
                        if project_path_sane "$p"; then
                            _custom="$_custom $_PP_NORM"
                        else
                            # Render strip (issue #1071 M2, the pr-01066 a A4
                            # twin): the refusal row shows the sanitized copy
                            # path-sane's own line printed — raw dialog input
                            # never reaches the terminal from this row.
                            _iprs_show="$(printf '%s' "$p" | tr -c 'A-Za-z0-9_./-' '?')"
                            ui_error "'$_iprs_show' is not a valid project root (system path, symlink, whole home,\
 or malformed form) — rejected."
                            _bad=1
                        fi
                    done
                    [ -n "$_bad" ] && _custom=""
                done
                PROJECTS_ROOTS="$_custom"
                _sel_done=1
                ;;
            [Ss]*)
                PROJECTS_ROOTS=""
                echo "Skipping project baseline."
                _sel_done=1
                ;;
            *)
                PROJECTS_ROOTS=""
                idx=1
                for dir in $options; do
                    for s in $selection; do
                        [ "$s" = "$idx" ] && PROJECTS_ROOTS="$PROJECTS_ROOTS $dir"
                    done
                    idx=$((idx + 1))
                done
                if [ -n "$PROJECTS_ROOTS" ]; then
                    _sel_done=1
                else
                    # Render strip (#1075 Tier A, the pr-01080 a A2 ledger
                    # line; the _iprs_show idiom): the refusal row shows the
                    # sanitized copy of the dialog self-input, the raw
                    # $selection stays the loop's data operand.
                    _iprs_sel_show="$(printf '%s' "$selection" | tr -c 'A-Za-z0-9_./-' '?')"
                    ui_error "invalid selection '$_iprs_sel_show' — pick numbers from the list, ""\
'c' for custom, or 's' to skip."
                fi
                ;;
        esac
    done
}

# === Phase 1: plan + provision (Start .. Step 3) ================================
# Everything from the first question to the provisioned backend: mode,
# backup, pre-flight, backend choice, inventory, standard questions,
# plan + confirm, Steps 1-3 (user + group, project roots, container
# backend). Moved verbatim from install.sh (#346 wave 3; the body was a
# verbatim wrap since issue #113): statement lines keep their exact
# indentation and bytes — the two reuse guards and the Step-2 selection
# block are the wrapped helpers above, called at their original sites.

do_plan_phase() {
    # === Start ===

    banner

    DEFAULT_USER="${SUDO_USER:-$(whoami)}"
    # The name renders SANITIZED (#872, the bin/opk F23 idiom): every byte
    # outside A-Za-z0-9_.- becomes '?' — spaces and UTF-8 bytes included —
    # so a charset-clean value shows as written and a corrupted one (ESC/
    # CR/newline from a hand-set SUDO_USER) shows the '?' in its place
    # before the refusal row below or any later transcript row renders it.
    # Provenance: this is the INSTALLER's own input (${SUDO_USER:-whoami}),
    # never install.conf — install.sh does not source the conf. The shape
    # gate below is the load-bearing defense; this line arms the one
    # render that sees the value before the gate refuses it (the gate's
    # verdict is unchanged: the '?' byte is as foreign to the charset as
    # the bytes it replaces, so a corrupted name still refuses loud).
    DEFAULT_USER="$(printf '%s' "$DEFAULT_USER" | tr -c 'A-Za-z0-9_.-' '?')"

    # The username is interpolated into the sudoers render (sed) and
    # stamped into install.conf (which the management surfaces source) —
    # reject anything outside the conservative Unix name
    # charset (letters, digits, _, ., -) before it can corrupt either.
    # The full house idiom (#896 S4): the writer's charset admits
    # leading '-', leading/trailing '.' — the edge shapes that turn a
    # later argv into a flag (`id -u -n` answers with the caller's
    # identity); the two edge arms refuse them like the sibling gates.
    case "$DEFAULT_USER" in
        '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            echo "error: Invalid user name '$DEFAULT_USER' (allowed: letters, digits, '_', '.', '-';""\
 no leading '-' or '.', no trailing '.')" >&2
            exit 1
            ;;
    esac

    # Root-shell installs register root as the developer (issue #192) —
    # refuse them before the first prompt. Runs before the distro gate:
    # a root shell is a broken install no later choice can repair.
    _root_user_gate "$DEFAULT_USER"

    # ~ in project paths must expand to the DEFAULT user's home, not $HOME
    # (under sudo, $HOME is /root and "~/dev" would be rejected as a
    # "/root system path" with a confusing error). One implementation in
    # sh/path-sane.sh (issue #340): install.sh and config.sh shared this
    # block near-identically before.
    path_sane_tilde_home
    # Developer home for every developer-side provisioning path (0.0.44a
    # V14): ddev discovery, the .ddev registry check, binary candidates,
    # rc-file hooks, agents-migration sources, the deny-all config and the
    # TUI theme. getent is REQUIRED (issue #1047): the resolver refuses
    # loud on an unusable getent or an unresolvable home — the old
    # /home/<name> fallback was the #958 shadow-home class (provisions
    # into a guessed directory under a success banner).
    install_dev_home_resolve "$DEFAULT_USER"
    log "install started (version $VERSION, default user=$DEFAULT_USER)"

    # === Distro gate (fail fast, before any prompt) ============================
    # sed, not sourcing: os-release must not clobber the installer's
    # variables; tr strips both quote styles (both are spec-legal) and a
    # trailing CR (CRLF-edited file). || true on the reads: a missing
    # os-release is an exotic system that passes the gate as "unknown" —
    # under set -eu + pipefail sed's rc 2 would otherwise abort the
    # install silently with zero output (0.0.45a S1).
    _dg_id=$(sed -n 's/^ID=//p' /etc/os-release 2>/dev/null | head -1 | tr -d "\"'\r") || true
    _dg_ver=$(sed -n 's/^VERSION_ID=//p' /etc/os-release 2>/dev/null | head -1 | tr -d "\"'\r") || true
    _distro_gate "${_dg_id:-unknown}" "$_dg_ver"

    # === Install mode ===
    # Standard asks only the essential questions and takes recommended defaults
    # for everything else (same answers as --yes); Advanced keeps every granular
    # prompt of the install steps below.
    INTERACTIVE=true
    [ "$SKIP_PROMPTS" = true ] && INTERACTIVE=false
    MODE="standard"
    if [ "$INTERACTIVE" = true ]; then
        _mode=$(ui_menu "How do you want to install?" "1" \
            "1|Standard (recommended — few questions, safe defaults)" \
            "2|Advanced (control every step)" \
            "x|Abort")
        case "$_mode" in
            x)
                ui_info "Aborted."
                exit 0
                ;;
            2) MODE="advanced" ;;
        esac
    fi
    log "install mode: $MODE (interactive=$INTERACTIVE)"

    IS_WSL2=false
    grep -qi microsoft /proc/version 2>/dev/null && IS_WSL2=true
    if [ "$IS_WSL2" != true ]; then
        confirm "This does not appear to be WSL2. Continue anyway?" || exit 0
    fi

    # Backup. Durable location (#370 a I1): these are the ONLY copies of the
    # recovery material (sudoers, gitconfigs, prior binary/config) and must
    # survive a reboot — the old mktemp dir under /tmp died with it (tmpfs
    # wipe at boot, systemd-tmpfiles age-out). Root-owned /var/backups needs
    # no unpredictable name (no other user can pre-create paths there), so a
    # readable timestamp is safe and findable after a failed run; the base is
    # shared with the ddev dumps and the uninstall agents-backup.
    _bk_root=/var/backups/opencode-permissions-kit
    # Named-cause mkdir guards (#364 class, the #1141 backup-dir family):
    # a bare `|| exit 1` here aborted the install with rc 1 and no row —
    # every arm now names its cause before the abort.
    mkdir -p "$_bk_root" || {
        ui_error "cannot create the backup root (disk full? not writable?) — install aborted"
        exit 1
    }
    BACKUP_DIR="$_bk_root/install-$(date +%Y%m%d-%H%M%S)"
    # same-second rerun: PID suffix instead of clobbering existing material
    [ -e "$BACKUP_DIR" ] && BACKUP_DIR="$BACKUP_DIR.$$"
    mkdir -m 700 "$BACKUP_DIR" || {
        # Display twin, re-derived in the arm (#1076 pr 2 discipline):
        # BACKUP_DIR is kit-computed ($_bk_root + date digits + PID), no
        # external input — the twin is consistency, not sanitation.
        _bkd_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
        ui_error "cannot create the backup directory $_bkd_disp (disk full? not writable?) — install aborted"
        exit 1
    }
    # Display twin (#1076 pr 2 — the menu-row class comment; A4, echo-side):
    # BACKUP_DIR is kit-computed ($_bk_root + date digits), no external input.
    _backup_dir_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
    echo "Backup directory: $_backup_dir_disp"
    log "backup dir created: $BACKUP_DIR"
    # pr-00263 a F6: the backup dir is announced as recovery material —
    # a copy that failed must not be silent. Every failed copy records
    # itself loudly and degrades the closing Backup summary row.
    _BK_FAIL=""
    _bk_fail() {
        _BK_FAIL="${_BK_FAIL:+$_BK_FAIL, }$1"
        # Display twin (#1076 pr 2): $1 is a kit-defined backup-step label
        # — six call sites pass quoted literals, three pass composed
        # kit-derived values (gitconfig-$DEFAULT_USER / gitconfig-$OPENCODE_USER:
        # DEFAULT_USER is charset-stripped at the do_plan_phase gate before
        # those sites, OPENCODE_USER is canonical; and rc-$(basename "$cf")
        # over the fixed three-file rc list) — so the C0+DEL value idiom,
        # NOT A4 (labels carry spaces; A4 would mask them, the #1085
        # roots-list lesson). Echo-side is safe for kit-derived labels;
        # assignment drift is the only live-hostile route. The raw label
        # stays the log row's currency (the log() channel scrub covers
        # that arm). Named _bkf_disp — a _bk_fail substring would join the
        # recorder's call-count pin below (pr-00263 a F6 wiring count).
        _bkf_disp="$(printf '%s' "$1" | tr -d '\000-\037\177')"
        echo "  warn     backup copy failed: $_bkf_disp — the recovery material is incomplete" >&2
        log "backup copy FAILED: $1"
    }
    # #1180 disposition: default-user gitconfig backup read — the arms
    # refuse a standing FIFO at EITHER global-scope location (every
    # existing path must resolve to a regular file — a symlink to a
    # regular file passes and is read through, the accepted pre-existing
    # shape; a symlink to a FIFO refuses). The OR-shaped alternative
    # leaks the mixed combo — fifo .gitconfig + regular XDG config
    # passes the OR and git opens the fifo (probed rc 124, #1259 c Q1);
    # the agent-user twin carried that leak pre-existing and now mirrors
    # this 4-arm structure (#1264). The swap race hangs
    # the root run through an agent-principal read (hang-only, the
    # developer's own home, one spawn window). Accepted residual, the rc
    # loops' rationale. The agent-user twin's marker rode wave a
    # (#1259 b M2: this DEFAULT_USER twin had neither gate nor marker).
    _du_gcfg_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
    _du_gcfg_home_disp="$(printf '%s' "$_du_gcfg_home" | tr -c 'A-Za-z0-9_./-' '?')"
    if [ -z "$_du_gcfg_home" ]; then
        ui_detail "developer user unresolved — developer gitconfig backup skipped"
        log "developer gitconfig backup skipped: DEFAULT_USER unresolvable"
    elif { [ -e "$_du_gcfg_home/.gitconfig" ] && [ ! -f "$_du_gcfg_home/.gitconfig" ]; } ||
        { [ -e "$_du_gcfg_home/.config/git/config" ] &&
            [ ! -f "$_du_gcfg_home/.config/git/config" ]; }; then
        ui_detail "a developer gitconfig location is not a regular file ($_du_gcfg_home_disp)""\
 — skipped"
        log "developer gitconfig backup skipped: non-regular global-scope file"
    elif [ -f "$_du_gcfg_home/.gitconfig" ] || [ -f "$_du_gcfg_home/.config/git/config" ]; then
        # shellcheck disable=SC2024  # install.sh runs as root; the redirect is root's job
        # -C /: same unreadable-CWD class as issue #116 (git >= 2.55).
        # -H (#1259 c G6): the read must resolve global scope through
        # the SAME home the gates above classified — the getent field-6
        # paths — not the sudo target's own HOME resolution (under
        # non-default sudoers HOME handling the two classify different
        # files); the safe.directory reads' spelling.
        sudo -u "$DEFAULT_USER" -H git -C / config --global --list \
            >"$BACKUP_DIR/gitconfig-$DEFAULT_USER.txt" 2>/dev/null || _bk_fail "gitconfig-$DEFAULT_USER"
    else
        # Per-scenario wording (the agent-user twin's #424 shape): the
        # row names what was checked. The replaced unconditional read did
        # not merely write an empty file — git exits rc 128 on a missing
        # global config, so it fired a spurious _bk_fail + an INCOMPLETE
        # Backup summary on every configless fresh install (the twin's
        # #371 A1/#424 class, #1259 c Q3).
        ui_detail "no developer gitconfig yet ($_du_gcfg_home_disp/.gitconfig or .config/git/config) — nothing to back up"
        log "developer gitconfig backup skipped: no global-scope config file"
    fi
    # The agent user's gitconfig only exists on a RE-install: this phase
    # runs before Step 1 creates the user, and `sudo -u` on a missing
    # user fails unconditionally — the a-F6 recorder fired on every
    # fresh install and the closing Backup row read INCOMPLETE over
    # material that never existed (issue #371 A1). Review a S1+P4
    # (#424): gate on the gitconfig FILES, not the user alone —
    # `git config --global --list` also fails rc 128 when the user
    # exists but has no global config (re-install after an aborted
    # install), and a userdel-without-`-r` leaves the home behind.
    # Both of git's global-scope locations count; the skip log names
    # what was actually checked.
    # #1180 disposition: gitconfig backup read — the entry [ -f ]
    # refuses a standing FIFO; the swap race hangs the root run through
    # an agent-principal read (hang-only, the agent's own home, one
    # spawn window). Accepted residual, the rc loops' rationale.
    # #1264: the agent twin now mirrors the default-user 4-arm
    # structure above — the OR-shaped `[ -f ]||[ -f ]` gate leaked the
    # mixed combo (FIFO at one carrier + regular at the other passes
    # the OR and git opens the FIFO, probed rc 124 in pr-01259 round
    # c); the non-regular refusal arm skips loud, the read arm still
    # requires at least one regular carrier, and the not-yet arm keeps
    # its checked-both spelling.
    _oc_gcfg_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
    _oc_gcfg_home_disp="$(printf '%s' "$_oc_gcfg_home" | tr -c 'A-Za-z0-9_./-' '?')"
    if [ -z "$_oc_gcfg_home" ]; then
        log "backup skipped: user '$OPENCODE_USER' absent — no home to check for a global gitconfig"
    elif { [ -e "$_oc_gcfg_home/.gitconfig" ] && [ ! -f "$_oc_gcfg_home/.gitconfig" ]; } ||
        { [ -e "$_oc_gcfg_home/.config/git/config" ] &&
            [ ! -f "$_oc_gcfg_home/.config/git/config" ]; }; then
        ui_detail "an agent gitconfig location is not a regular file ($_oc_gcfg_home_disp)""\
 — skipped"
        log "agent gitconfig backup skipped: non-regular global-scope file"
    elif [ -f "$_oc_gcfg_home/.gitconfig" ] || [ -f "$_oc_gcfg_home/.config/git/config" ]; then
        # shellcheck disable=SC2024  # install.sh runs as root; the redirect is root's job
        # -C /: same unreadable-CWD class as issue #116 (git >= 2.55).
        # -H (#1259 c G6): the read must resolve global scope through
        # the SAME home the gates above classified — the getent field-6
        # paths — not the sudo target's own HOME resolution (under
        # non-default sudoers HOME handling the two classify different
        # files); the safe.directory reads' spelling.
        sudo -u "$OPENCODE_USER" -H git -C / config --global --list \
            >"$BACKUP_DIR/gitconfig-$OPENCODE_USER.txt" 2>/dev/null || _bk_fail "gitconfig-$OPENCODE_USER"
    else
        # Per-scenario wording (review b B1, #424): "user absent" is
        # false on the most common re-install shape (user exists, the
        # kit never creates a gitconfig for the agent) — name what was
        # actually checked instead.
        log "backup skipped: no global gitconfig for '$OPENCODE_USER' (checked""\
 ${_oc_gcfg_home_disp}/.gitconfig and ${_oc_gcfg_home_disp}/.config/git/config — neither exists) — nothing to copy"
    fi
    if [ -f /etc/opencode-permissions-kit/sudoers ]; then
        cp /etc/opencode-permissions-kit/sudoers "$BACKUP_DIR/sudoers" 2>/dev/null || _bk_fail "sudoers"
    fi
    if [ -f /usr/local/bin/opencode ]; then
        cp /usr/local/bin/opencode "$BACKUP_DIR/usr-local-bin-opencode" 2>/dev/null ||
            _bk_fail "usr-local-bin-opencode"
    fi
    if [ -d /usr/local/lib/opencode-permissions-kit ]; then
        cp -r /usr/local/lib/opencode-permissions-kit "$BACKUP_DIR/opencode-permissions-kit-lib" 2>/dev/null ||
            _bk_fail "opencode-permissions-kit-lib"
    fi

    ui_section "Pre-flight"

    if ! command -v curl >/dev/null 2>&1; then
        ui_error "curl is required but not installed."
        exit 1
    fi

    # python3 is a hard runtime dependency (ddev describe JSON parsing,
    # 2.x version resolution, status checks, the jsonc parser — the
    # group baseline itself degrades without it, #223) — probe presence
    # AND health up front instead of failing mid-install (0.0.39a D8;
    # the old presence-only gate was the findable-but-broken hole,
    # #244 a W1/W2).
    _py3_health_probe

    if ! command -v setfacl >/dev/null 2>&1; then
        if confirm "'acl' package not installed (setfacl/getfacl missing). Install it now?"; then
            sudo apt-get update -qq 2>/dev/null || true
            sudo apt-get install -y acl
        fi
        if ! command -v setfacl >/dev/null 2>&1; then
            ui_error "setfacl required for the group-collaboration ACLs. Install the 'acl' package and re-run."
            exit 1
        fi
    fi

    # git (soft floor, issue #118): shared helper sh/git-check.sh —
    # warn-only (never aborts) with the git-core PPA upgrade hint;
    # the rationale lives in the helper's header.
    git_check_report

    # ddev version (hard gate): rootless ddev needs ddev >= 1.25.
    # Probed twice: as root first, then as the DEFAULT user — `ddev version`
    # can come up empty under root (HOME=/root, no docker context) while the
    # very same binary answers fine as the user who actually uses ddev. The
    # second probe only runs when the first could not parse a version.
    DDEV_BIN="$(command -v ddev 2>/dev/null || true)"
    # Absolute-value gate (issue #1205, the #1120 family shape): a
    # relative command -v hit is never adopted — the [ -x ] consult
    # would classify against this process's CWD, so a planted cwd
    # executable could win the version probe. Non-absolute falls
    # through to the DEV twin and the found/missing messaging below.
    case "$DDEV_BIN" in
        /*) [ -x "$DDEV_BIN" ] || DDEV_BIN="" ;;
        *) DDEV_BIN="" ;;
    esac
    DDEV_VERSION=""
    if [ -n "$DDEV_BIN" ]; then
        # pr-309 b M1 (consistency): root-run probe — root never performs
        # ddev's commands walk on any 1.25.x (verified round b), but the
        # neutral cwd keeps every ddev invocation in the kit uniform and
        # future-proof against a root-permissive ddev.
        DDEV_VERSION="$( (cd / && "$DDEV_BIN" version) 2>/dev/null |
            grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//' || true)"
    fi
    DDEV_BIN_DEV=""
    if [ -z "$DDEV_VERSION" ] && id "$DEFAULT_USER" >/dev/null 2>&1; then
        DDEV_BIN_DEV="$(sudo -u "$DEFAULT_USER" env HOME="$DEV_HOME" sh -c 'command -v ddev 2>/dev/null || true')"
        # Absolute-value gate (issue #1205, the #1120 family shape):
        # the DEV twin's PATH is the DEFAULT user's (sudo env_reset) —
        # a relative hit would classify against the caller's CWD via
        # [ -x ] and be adopted into DDEV_BIN below; only an absolute
        # path is a verdict, anything else is discarded.
        case "$DDEV_BIN_DEV" in
            /*) [ -x "$DDEV_BIN_DEV" ] || DDEV_BIN_DEV="" ;;
            *) DDEV_BIN_DEV="" ;;
        esac
        if [ -n "$DDEV_BIN_DEV" ]; then
            # issue #279 (pr-309 a Q3): probed from / via sh -c — sudo
            # preserves the caller's cwd, and the installer runs wherever
            # the user invoked it (project directories included); through
            # ddev 1.25.5 ddev's command walk would chmod the cwd
            # project's .ddev/commands (ddev 1.25.6 keeps group-write —
            # the neutral cwd stays cheap defense).
            DDEV_VERSION="$(sudo -u "$DEFAULT_USER" \
                env HOME="$DEV_HOME" sh -c 'cd / && exec "$0" version' "$DDEV_BIN_DEV" 2>/dev/null |
                grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//' || true)"
            [ -z "$DDEV_BIN" ] && DDEV_BIN="$DDEV_BIN_DEV"
        fi
    fi
    log "detected ddev: bin=${DDEV_BIN:-none} version=${DDEV_VERSION:-unknown}"
    # The found/missing verdict keys on the GATED state alone (issue
    # #1279, the messaging twin of the absolute-value gates above): a
    # raw `command -v ddev` leg here would re-admit a gate-rejected
    # relative hit and render the found-but-unreadable warn for a ddev
    # that exists nowhere absolute. DDEV_VERSION set always implies
    # DDEV_BIN set (both version probes run under a non-empty binary),
    # so the gated state alone covers every accepted found state — the
    # inventory rows below already key the same shape.
    if [ -n "$DDEV_BIN" ]; then
        if [ -n "$DDEV_VERSION" ]; then
            ddev_ok=$(awk -v v="$DDEV_VERSION" 'BEGIN{split(v,a,"."); \
                if(a[1]+0>1 || (a[1]+0==1 && a[2]+0>=25)) print "yes"; else print "no"}')
            if [ "$ddev_ok" != "yes" ]; then
                ui_error "ddev $DDEV_VERSION found — the kit requires ddev >= 1.25 (rootless container support)."
                ui_warn "upgrade ddev (curl -fsSL https://ddev.com/install.sh | bash) and re-run."
                exit 1
            fi
        else
            ui_warn "ddev found but the version could not be read (as root nor as '$DEFAULT_USER')""\
 — continuing anyway (ddev >= 1.25 required)."
        fi
    else
        ui_warn "ddev not found — continuing anyway (install it later with ddev >= 1.25)."
    fi

    # Existing secured opencode binary (0.0.44f F1): re-installs REUSE it
    # (Step 6, "binary reused on re-install"), so a wedged binary — a 2.x
    # that cannot bind its port hangs even --version (issue #80) — would
    # survive the install. Warn EARLY, before the Step 5 handover; never
    # abort: the wrapper fail-opens per start (0.0.44b W10) and 'opk
    # update' replaces the binary. The major stamp itself is anchored in
    # Step 8 (F1): an unparseable probe leaves it untouched.
    # || true inside the substitution (0.0.45c C1): under bash +
    # set -eu + pipefail a timeout KILL (rc 124) took the pipeline's
    # status and errexit aborted the WHOLE install with zero output —
    # the exact hang case this block exists to warn about; the same
    # idiom as the os-release reads above.
    _pf_oc_bin=/usr/local/lib/opencode-permissions-kit/bin/opencode
    if [ -x "$_pf_oc_bin" ]; then
        _pf_oc_ver=$(timeout 10 "$_pf_oc_bin" --version 2>/dev/null | head -1 || true)
        _pf_oc_maj=$(printf '%s' "$_pf_oc_ver" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p')
        if [ -n "$_pf_oc_maj" ]; then
            log "preflight: existing opencode binary answers --version (major $_pf_oc_maj)"
        elif printf '%s' "$_pf_oc_ver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
            log "preflight: existing opencode binary answers --version (major 1)"
        else
            ui_warn "the existing opencode binary does not answer --version (hang or noise) — continuing"
            ui_detail "the install reuses this binary; fix it afterwards (e.g. 'sudo opk update' replaces it)"
            log "preflight: existing opencode binary unresponsive (probe line: '${_pf_oc_ver:-empty}')"
        fi
    fi

    # The container backend is rootless-only: docker-rootless (default) or
    # podman-rootless. On a re-install over an existing kit, preserve a
    # previously configured rootless backend unless --container-backend overrides.
    CONTAINER_BACKEND="docker-rootless"
    OPENCODE_DOCKER_HOST=""
    OPENCODE_PODMAN_SOCKET=""
    # Pre-set migration stamp: install.conf is REWRITTEN in Step 2, so the
    # "already exported" state must be captured here (Step 4b checks it).
    # || true: the file is optional (fresh install) — with pipefail the sed
    # failure must not abort (the old tail-masking hid it).
    DDEV_EXPORTED_PRE=$(sed -n 's/^DDEV_EXPORTED=//p' /etc/opencode-permissions-kit/install.conf \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
    if [ -f /etc/opencode-permissions-kit/install.conf ]; then
        # tail -1 (#1007 a B3): every reader takes the LAST occurrence of a
        # key — the stable merge (no sort -u) preserves duplicate lines a
        # hand-edit can leave behind, and without the tail a duplicated key
        # yields a two-line value the case below cannot match (the backend
        # detection silently fell to its default arm).
        _be=$(sed -n 's/^CONTAINER_BACKEND=//p' /etc/opencode-permissions-kit/install.conf \
            2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
        _dh=$(sed -n 's/^OPENCODE_DOCKER_HOST=//p' /etc/opencode-permissions-kit/install.conf \
            2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
        _ps=$(sed -n 's/^OPENCODE_PODMAN_SOCKET=//p' /etc/opencode-permissions-kit/install.conf \
            2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
        case "$_be" in
            docker-rootless | podman-rootless)
                CONTAINER_BACKEND="$_be"
                [ -n "$_dh" ] && OPENCODE_DOCKER_HOST="$_dh"
                [ -n "$_ps" ] && OPENCODE_PODMAN_SOCKET="$_ps"
                ;;
        esac
    fi

    # --container-backend flag overrides (for non-interactive scripting).
    if [ -n "$CONTAINER_BACKEND_OPT" ]; then
        case "$CONTAINER_BACKEND_OPT" in
            docker-rootless | podman-rootless)
                CONTAINER_BACKEND="$CONTAINER_BACKEND_OPT"
                ;;
            *)
                # Render strip (#1075 Tier A, the pr-01080 a C4 ledger
                # line; the _iprs_show idiom): the refusal row shows the
                # sanitized copy of the operator argv, the raw flag value
                # stays the case operand above.
                _cb_opt_show="$(printf '%s' "$CONTAINER_BACKEND_OPT" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_error "Invalid --container-backend: '$_cb_opt_show'"
                ui_info "Supported: docker-rootless | podman-rootless (rootless only)"
                exit 1
                ;;
        esac
    fi

    # Interactive backend choice (only when not --yes and no flag override).
    # Both backends confine containers to the opencode UID — no root-equivalent
    # docker socket is ever granted. Standard asks ONLY when podman is present
    # ("stay with podman?"); docker-rootless is the silent default otherwise.
    if [ "$INTERACTIVE" = true ] && [ -z "$CONTAINER_BACKEND_OPT" ]; then
        if [ "$MODE" = "advanced" ]; then
            _be_sel=$(ui_menu "Container backend for the agent user? (rootless, required)" \
                "$([ "$CONTAINER_BACKEND" = "podman-rootless" ] && echo 2 || echo 1)" \
                "1|docker-rootless (default — needs systemd --user + docker-ce-rootless-extras)" \
                "2|podman-rootless (daemonless, no systemd required)")
            case "$_be_sel" in
                2) CONTAINER_BACKEND="podman-rootless" ;;
                *) CONTAINER_BACKEND="docker-rootless" ;;
            esac
        elif command -v podman >/dev/null 2>&1; then
            _be_def="podman"
            [ "$CONTAINER_BACKEND" = "docker-rootless" ] && _be_def="docker"
            _be_sel=$(ui_menu "Podman is installed. Which rootless backend should the agent use?" \
                "$_be_def" \
                "podman|podman-rootless (daemonless — no systemd needed)" \
                "docker|docker-rootless (provisioned for the opencode user)")
            case "$_be_sel" in
                podman) CONTAINER_BACKEND="podman-rootless" ;;
                *) CONTAINER_BACKEND="docker-rootless" ;;
            esac
        fi
    fi

    # === Pre-flight inventory =====================================================
    # Read-only summary of what the checks found and what the installer will do
    # about it — the user confirms the plan before anything is modified.
    ui_section "Inventory"

    [ "$IS_WSL2" = true ] && ui_have "WSL2" "detected" || ui_atten "WSL2" "not detected — continuing anyway"
    ui_have "curl" "present"
    command -v setfacl >/dev/null 2>&1 && ui_have "acl tools" "present" || ui_add "acl tools" "installing now"
    if [ -n "$DDEV_VERSION" ]; then
        ui_have "ddev" "v$DDEV_VERSION (>= 1.25)"
    elif [ -n "$DDEV_BIN" ]; then
        ui_atten "ddev" "found (${DDEV_BIN}) but the version could not be read — treated as >= 1.25"
    else
        ui_atten "ddev" "not installed (optional — needs >= 1.25)"
    fi
    # ddev migration detection (issue #15): projects in the DEFAULT user's
    # registry lose their daemon after the switch — the export is offered.
    # Gated on the registry file alone: ddev may live off root's PATH (the
    # binary is resolved again at export time with per-user fallbacks).
    DD_MIG_ALL=""
    if [ -d "$DEV_HOME/.ddev" ]; then
        DD_MIG_ALL=$(ddev_migrate_registry "$DEV_HOME/.ddev")
    fi
    DD_MIG_COUNT=$(printf '%s\n' "$DD_MIG_ALL" | grep -c . || true)
    if [ "$DD_MIG_COUNT" -gt 0 ]; then
        ui_atten "ddev projects" "$DD_MIG_COUNT registered for '$DEFAULT_USER' — database export offered"
    else
        ui_have "ddev projects" "none registered (nothing to migrate)"
    fi
    HAVE_DOCKER=false
    HAVE_PODMAN=false
    command -v docker >/dev/null 2>&1 && HAVE_DOCKER=true
    command -v podman >/dev/null 2>&1 && HAVE_PODMAN=true
    if [ "$HAVE_DOCKER" = true ]; then
        ui_have "docker CLI" "present — rootless backend will be provisioned for 'opencode'"
    elif [ "$HAVE_PODMAN" = true ]; then
        ui_have "podman" "present — used rootless for 'opencode'"
    else
        ui_add "$CONTAINER_BACKEND" "will be installed + provisioned for 'opencode'"
    fi

    # Existing kit detection: user 'opencode', install.conf, or a wrapper symlink.
    if id "$OPENCODE_USER" >/dev/null 2>&1 || [ -f /etc/opencode-permissions-kit/install.conf ] ||
        [ -L /usr/local/bin/opencode ]; then
        _ekv="unknown"
        [ -f /etc/opencode-permissions-kit/install.conf ] &&
            _ekv=$(sed -n 's/^VERSION=//p' /etc/opencode-permissions-kit/install.conf 2>/dev/null |
                tail -1 | sed "s/^['\"]//;s/['\"]\$//")
        ui_atten "existing kit" "detected (v${_ekv:-?}) — update.sh is the usual upgrade path"
        if [ "$INTERACTIVE" = true ]; then
            # Convention: agent/conventions.md — [Y/n] via ui_confirm.
            # The y default is deliberate (#428 disposition, uniform
            # with update.sh's confirm()): install.sh reaching this
            # gate is an explicit invocation whose yes is the purpose
            # — the re-configure touches kit config only (user config
            # is detected and kept downstream), the prompt is
            # INTERACTIVE-gated (the curl|bash path never sees it),
            # and "no" just points at sudo opk update and exits 0. The
            # conventions' carve-out (agent/conventions.md,
            # "Interactive prompts"): y where "no" is the surprising
            # answer for the command's declared intent.
            if ! ui_confirm "Re-configure the existing installation with install.sh?" "y"; then
                ui_info "Aborted — run: sudo opk update"
                exit 0
            fi
        fi
    fi

    # opencode binary candidates (the copy+secure step runs later).
    OC_BINARY_FOUND=""
    for loc in "$DEV_HOME/.opencode/bin/opencode" "/root/.opencode/bin/opencode" \
        "/usr/local/bin/opencode" "/usr/bin/opencode"; do
        # Candidate display twin, per iteration (the _un_sd_f_disp shape):
        # the announced row below names the candidate through the
        # SANITIZED copy (#1073, the #921 path-allowlist idiom) — $loc
        # derives from $DEV_HOME, the un-gated getent home, and the
        # pickup gate checks containment/symlinks, never charset, so a
        # control-byte home passes the gate and must not ride the
        # preview row raw. The raw path stays every operand (the -x
        # probe, the wrapper-symlink exclusion, the gate, the found
        # stamp).
        _oc_loc_disp="$(printf '%s' "$loc" | tr -c 'A-Za-z0-9_./-' '?')"
        # Chain resolution (issue #974 A5, the psw/oc_bypass_bin idiom):
        # a candidate OUTSIDE the dev home whose chain ends at the kit
        # wrapper script (e.g. /usr/bin/opencode ->
        # /usr/local/bin/opencode -> $LIBDIR/bin/opencode-as-opencode)
        # IS the wrapper — copying it would deploy wrapper-script bytes
        # as the managed binary. Dev-home candidates are already closed
        # (#965: the pickup gate refuses every dev-home final-component
        # symlink, loud), so the resolution scopes to the other names;
        # DEV_HOME is constructed non-empty (install_dev_home_resolve
        # refuses every unresolvable-home case), so the containment
        # case cannot degenerate to `/*`.
        # The suffix pattern is name-only (#968 W10, #1012 a A2) — a
        # checkout-tree wrapper classifies kit like the deployed one.
        _oc_loc_wrapper=0
        case "$loc" in
            "$DEV_HOME"/*) ;;
            *)
                case "$(readlink -f "$loc" 2>/dev/null || printf '%s' "$loc")" in
                    */opencode-permissions-kit/bin/opencode-as-opencode) _oc_loc_wrapper=1 ;;
                esac
                ;;
        esac
        # /usr/local/bin/opencode is skipped only as the kit WRAPPER
        # SYMLINK (present after any completed install — copying it over
        # the secured binary would deploy the wrapper script as the
        # binary). A REAL file there (a manual official-installer
        # install) is a valid pickup source (issue #372 I4). The literal
        # exclusion stays as the pass arm for the readlink-failure leg
        # (chain resolution above, issue #974 A5) — decisive when the
        # readlink command itself fails while -x passes (a dangling
        # wrapper name is absorbed by -x first) AND for a foreign
        # symlink at this name (healthy readlink, non-kit endpoint):
        # there the clause is the only skip condition, since
        # pickup_source_sane passes out-of-base paths unwalked.
        if [ -x "$loc" ] && [ "$_oc_loc_wrapper" = 0 ] &&
            { [ "$loc" != "/usr/local/bin/opencode" ] || [ ! -L "$loc" ]; }; then
            # Same gate the deploy phase runs (#1007 a C1): a source the
            # deploy will refuse must never be announced here — the
            # gate's loud skip rows print and the preview moves to the
            # next candidate, so the announced row matches what the
            # deploy will actually offer.
            if ! pickup_source_sane "$loc"; then
                continue
            fi
            OC_BINARY_FOUND="$loc"
            ui_have "opencode binary" "$_oc_loc_disp — will be secured under the kit"
            break
        fi
    done
    [ -n "$OC_BINARY_FOUND" ] || ui_add "opencode binary" "official installer will fetch it"

    # WSL2 /mnt/c exposure preview (hardening snippet comes later in step 4).
    if [ -d /mnt/c ]; then
        _pm=$(stat -c %a /mnt/c 2>/dev/null || echo "")
        if [ -z "$_pm" ]; then
            # (#590 a Q1, the 0.0.48b W3 class): a failed stat used to fall
            # into the counted ui_have "restricted (mode ?)" — a false green
            # in the install preview; uncounted unknown now.
            ui_kv "/mnt/c" "unknown — cannot stat the mount"
        elif [ $((0$_pm & 0004)) -ne 0 ]; then
            ui_atten "/mnt/c" "world-readable (mode $_pm) — hardening snippet shown in step 4"
        else
            ui_have "/mnt/c" "restricted (mode $_pm)"
        fi
    fi

    # Router-port readiness preview.
    _pps=$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || echo "?")
    if [ "${_pps:-1024}" -le 80 ] 2>/dev/null; then
        ui_have "router ports" "ready (ip_unprivileged_port_start=$_pps)"
    else
        ui_add "router ports" "sysctl to 80 offered (ddev-router 80/443)"
    fi

    # Validate --projects values against the same policy (fail fast, before
    # anything is touched). The list is rebuilt from _PP_NORM so a tilde path
    # like ~/dev is stored expanded — the raw value would never match a real
    # directory in any consumer (review 0.0.39b C1).
    if [ -n "$PREDEFINED_PROJECTS" ]; then
        _fp_norm=""
        for _fp in $PREDEFINED_PROJECTS; do
            # Glob characters were already rejected on the raw argument
            # in parse_args (0.0.42f S2) — pathname expansion can never
            # widen this loop's word list.
            if ! project_path_sane "$_fp"; then
                # Render strip (issue #1071 M2, the pr-01066 a A4 twin):
                # BOTH refusal rows here — the diagnosis and the #372 A3
                # whitespace hint — render the sanitized copy; the raw
                # refused argv stays path-sane's gate operand.
                _dpp_show="$(printf '%s' "$_fp" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_error "'$_dpp_show' is not a valid project root (system path, symlink, whole home,\
 or malformed form) — refusing to use it."
                ui_info "Use a dedicated folder like /var/www/vhosts or /home/<you>/projects."
                # Issue #372 A3: a --projects value with internal
                # whitespace word-splits here — the fragment above may
                # be HALF a path the user typed. Name the cause instead
                # of leaving a misleading "system path" diagnosis.
                if [ "${PROJECTS_ARG_SPACED:-false}" = true ]; then
                    ui_info "a --projects value contained whitespace: if '$_dpp_show' is part of one path,""\
 that path cannot be a project root (roots are stored space-separated) — pass each root as its own argument."
                fi
                exit 1
            fi
            _fp_norm="$_fp_norm $_PP_NORM"
        done
        PREDEFINED_PROJECTS="${_fp_norm# }"
    fi

    # === Standard questions ========================================================
    # Standard asks exactly: project directory + git access. The podman exception
    # was already asked during backend selection. --yes takes the defaults.
    if [ "$MODE" = "standard" ] && [ "$INTERACTIVE" = true ]; then
        ui_section "Standard setup"

        if [ -z "$PREDEFINED_PROJECTS" ]; then
            _pdef="/var/www/vhosts"
            [ -d "$_pdef" ] || _pdef=""
            ui_detail "a parent folder holding your projects — the agent may only"
            ui_detail "start inside it. Example paths:"
            ui_detail "  /var/www/vhosts"
            ui_detail "  ~/dev"
            ui_detail "  ~/projects"
            while true; do
                _p=$(ui_ask "Project directory (agent workspaces)" "$_pdef")
                # Empty (no default existed) falls through to the project
                # selection later — which, since 0.0.44a V6, means the
                # numbered prompt interactively and the documented skip
                # under --yes. Only validate what was actually entered.
                if [ -n "$_p" ]; then
                    if ! project_path_sane "$_p"; then
                        # Render strip (issue #1071 M2, the pr-01066 a A4
                        # twin): the refusal row shows the sanitized copy,
                        # the raw self-input stays path-sane's operand.
                        _dpp_show="$(printf '%s' "$_p" | tr -c 'A-Za-z0-9_./-' '?')"
                        ui_error "'$_dpp_show' is not a valid project root (system path, symlink, whole home,\
 or malformed form)."
                        ui_info "Use a dedicated folder like /var/www/vhosts, ~/dev or ~/projects."
                        continue
                    fi
                    _p="$_PP_NORM" # ~ expanded to $HOME
                fi
                break
            done
            [ -n "$_p" ] && PREDEFINED_PROJECTS="$_p"
        fi
        if [ "$GIT_FLAG_GIVEN" != true ]; then
            _g=$(ui_menu "Allow opencode access to git commands?" "no" \
                "no|block .git/config for the agent (recommended)" \
                "yes|allow git commands")
            if [ "$_g" = "yes" ]; then SECURE_GIT_CONFIG=false; else SECURE_GIT_CONFIG=true; fi
        fi
        if [ "$DDEV_SETTINGS_GIVEN" != true ]; then
            _ds=$(ui_menu "ddev settings management? (dev-owned projects)" "dev-owned" \
                "dev-owned|kit disables it — settings files stay yours, permanent 2775 (recommended)" \
                "ddev|ddev keeps writing CMS settings (handover model)")
            [ "$_ds" = "ddev" ] && DDEV_DEV_OWNED=false
        fi
    fi

    # === OpenChamber policy pin (issue #154) =======================================
    # OpenChamber's one-click "Update to OpenCode 2" pins its own opencode
    # binary (~/.opencode/bin/...) in settings.json — every OpenChamber
    # session then runs OUTSIDE the kit. An admin-owned policy file
    # (/etc/openchamber/policy.json) pins it back to the kit wrapper,
    # retroactively. Opt-in: it disables OpenChamber's self-update buttons
    # (updates go through `opk upgrade-opencode`). Asked only when
    # OpenChamber is present; --yes without the flag keeps it off; an
    # earlier opt-in survives re-installs; later: sudo opk openchamber-secure.
    if [ "$OPENCHAMBER_POLICY_GIVEN" != true ]; then
        _oc_seen=false
        [ -d "$DEV_HOME/.config/openchamber" ] && _oc_seen=true
        [ -e "$DEV_HOME/.opencode/bin/opencode" ] && _oc_seen=true
        [ -e "$DEV_HOME/.opencode/bin/opencode2" ] && _oc_seen=true
        [ -f /etc/openchamber/policy.json ] && _oc_seen=true
        command -v openchamber >/dev/null 2>&1 && _oc_seen=true
        _oc_prev=""
        if [ -f /etc/opencode-permissions-kit/install.conf ]; then
            _oc_prev=$(sed -n 's/^OPENCHAMBER_POLICY=//p' /etc/opencode-permissions-kit/install.conf \
                2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
        fi
        if [ "$INTERACTIVE" = true ] && [ "$_oc_seen" = true ]; then
            if ui_confirm "Protect OpenChamber sessions too? (policy pin — its self-update buttons go dark)" "y"; then
                OPENCHAMBER_POLICY=yes
            else
                OPENCHAMBER_POLICY=no
            fi
        elif [ "$_oc_prev" = "yes" ]; then
            OPENCHAMBER_POLICY=yes # keep an earlier opt-in (non-interactive)
        fi
    else
        OPENCHAMBER_POLICY="$OPENCHAMBER_POLICY_OPT"
    fi
    [ -n "$OPENCHAMBER_POLICY" ] || OPENCHAMBER_POLICY=no

    # === Plan + confirmation ========================================================
    # The full plan with the effective values; C proceeds, A switches to the
    # granular prompts (Advanced), X aborts. Non-interactive runs print the plan
    # without asking.
    ui_section "Plan"

    # Numbered dynamically: optional steps (mnt/c, port sysctl) are omitted
    # when not applicable — no gaps in the list the user confirms.
    _plan_n=0
    _plan() {
        _plan_n=$((_plan_n + 1))
        ui_plan "$_plan_n" "$1" "$2"
    }

    _plan "create user 'opencode' + sharing group" "(developer '$DEFAULT_USER' added)"
    _plan "provision $CONTAINER_BACKEND for 'opencode'" "(mandatory — aborts on failure)"
    if [ "${DD_MIG_COUNT:-0}" -gt 0 ]; then
        _plan "export ddev databases to SQL dumps" "($DD_MIG_COUNT project(s), before the .ddev handover)"
    fi
    if [ -n "$PREDEFINED_PROJECTS" ]; then
        _plan "group + setgid + default ACLs" "on $PREDEFINED_PROJECTS"
    else
        _plan "group + setgid + default ACLs" "(project roots selected next)"
    fi
    if [ "$DDEV_DEV_OWNED" = true ]; then
        _plan "ddev dev-owned mode" "(writes disable_settings_management: true into .ddev/config.yaml)"
    fi
    _plan "secure the opencode binary + wrapper" "root:opencode 750"
    if [ "$OPENCHAMBER_POLICY" = yes ]; then
        _plan "pin OpenChamber to the kit wrapper" "(/etc/openchamber/policy.json — self-update off)"
    fi
    if [ -d /mnt/c ]; then
        _pm=$(stat -c %a /mnt/c 2>/dev/null || echo "")
        if [ -n "$_pm" ] && [ $((0$_pm & 0004)) -ne 0 ]; then
            _plan "print /mnt/c hardening snippet" "(manual — the kit never writes /etc/wsl.conf)"
        fi
    fi
    _pps=$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || echo "?")
    [ "${_pps:-1024}" -gt 80 ] 2>/dev/null && _plan "lower ip_unprivileged_port_start to 80" "(ddev-router 80/443)"
    _plan "deny-all config for your user" "(self-update bypass guard)"
    _plan "deploy library, sudoers, audit log" "/usr/local/lib/opencode-permissions-kit"
    if browser_bridge_is_wsl; then
        _plan "deploy WSL browser bridge stand-in" "(login fix; wsl.conf carrier via 'opk wsl-add-opencode-1-fix')"
    fi

    if [ "$INTERACTIVE" = true ]; then
        echo ""
        _go=$(ui_menu "Proceed?" "C" "C|Confirm" "A|Switch to Advanced" "X|Abort")
        case "$_go" in
            X)
                ui_info "Aborted — nothing was changed."
                exit 0
                ;;
            A)
                MODE="advanced"
                ui_info "Advanced mode — the remaining steps ask for your decisions."
                ;;
        esac
    fi

    # Standard answers every remaining decision with the recommended value
    # (identical to --yes); Advanced keeps the granular prompts below.
    [ "$MODE" = "standard" ] && SKIP_PROMPTS=true
    log "plan confirmed (mode=$MODE)"

    # === Step 1: User + group ===

    ui_info "Creating user + sharing group ..."
    if id "$OPENCODE_USER" >/dev/null 2>&1; then
        confirm "User '$OPENCODE_USER' already exists. Reuse it?" || {
            ui_info "Aborted."
            exit 1
        }
        install_reuse_home_guard
        install_reuse_group_guard
    else
        sudo useradd -m -s /bin/bash "$OPENCODE_USER"
        ui_success "user '$OPENCODE_USER' created"
        log "user created: $OPENCODE_USER"
    fi

    # The sharing group is the opencode user's PRIMARY usergroup (auto-created by
    # useradd -m). No www-data, no extra group to create or remove.
    OPENCODE_GROUP=$(id -gn "$OPENCODE_USER" 2>/dev/null || echo "$OPENCODE_USER")
    # The group renders SANITIZED (#872, the update.sh audit-row idiom):
    # _oc_grp_disp is the display copy every transcript row uses that
    # names the sharing group (the step-1 error/success/log rows, the
    # project-roots menu prompt, the agents-migration success rows and
    # the move/copy menu label). Provenance: this is the LIVE `id -gn`
    # result over the just-created user, or the canonical OPENCODE_USER
    # literal when that probe fails (never install.conf — the
    # installer does not source it); the group database is root-owned and
    # hand-editable, and no shape gate covers this probe. Every byte
    # outside A-Za-z0-9_.- becomes '?' — spaces and UTF-8 bytes included
    # — so a charset-clean value shows as written. The raw value stays in
    # OPENCODE_GROUP for the argv operands below (usermod/id/chown — the
    # argv-gate class routes to #886, not this render arm), so the
    # display copies instead of sanitizing in place.
    _oc_grp_disp="$(printf '%s' "$OPENCODE_GROUP" | tr -c 'A-Za-z0-9_.-' '?')"
    # The developer's membership is the kit's core sharing mechanism — a silent
    # failure here would leave the whole model without its foundation, so this
    # fails loud (and verifies membership instead of trusting the exit code).
    if ! sudo usermod -aG "$OPENCODE_GROUP" "$DEFAULT_USER"; then
        ui_error "failed to add '$DEFAULT_USER' to the sharing group '$_oc_grp_disp'."
        log "sharing group: usermod FAILED for $DEFAULT_USER — install aborted"
        exit 1
    fi
    if ! id -nG "$DEFAULT_USER" | tr ' ' '\n' | grep -qx "$OPENCODE_GROUP"; then
        # usermod returned success but the group database disagrees — surface it
        # instead of reporting unqualified success.
        ui_warn "membership not yet visible via id(1) — verify with 'id -nG $DEFAULT_USER' after the install"
    fi
    ui_success "sharing group '$_oc_grp_disp' (developer '$DEFAULT_USER' added)"
    log "sharing group: $_oc_grp_disp (developer $DEFAULT_USER added)"

    # === Step 2: Project roots ===

    if [ -n "$PREDEFINED_PROJECTS" ]; then
        PROJECTS_ROOTS="$PREDEFINED_PROJECTS"
    elif [ "$SKIP_PROMPTS" = true ]; then
        # --yes without --projects (0.0.44a V6): every sibling prompt
        # honors SKIP_PROMPTS — this selection loop was the one hold-out,
        # and on EOF without a controlling tty (checkout-mode runs from
        # cron/CI/ssh -T: the guard is unconditional since #818 b U2,
        # a headless run hard-exits at the first prompt long before
        # here) it spun forever
        # on `invalid selection ''`. The --yes default is the skip: user
        # + wrapper, no project baseline.
        PROJECTS_ROOTS=""
        ui_info "--yes without --projects: no project baseline configured (skip)"
        log "project roots: skipped (--yes, no --projects given)"
    else
        install_project_roots_select
    fi

    # Recorded spelling (issue #1168): every route above assembles the
    # roots from typed spellings (path-sane keeps the typed path in
    # _PP_NORM — a symlinked PARENT passes the gates). PROJECTS_ROOTS is
    # final here in all of them, so from this point the roots travel as
    # their PHYSICAL resolution (cd + pwd -P — the canonicalization the
    # git heal hook applies to a relative gitdir result; the how-to
    # Limits residual names the absolute-gitdir worktree arm): conf
    # lines, the getfacl snapshot, the migrate exports and the
    # baseline/handover stamps all carry one spelling — the one every
    # projects.conf reader matches for relative-gitdir checkouts. A root
    # that does not resolve yet (a plan-time future directory) keeps its
    # typed spelling on the failed resolution — the degrade direction
    # the config.sh writer shares.
    _prj_norm=""
    for _prj_root in $PROJECTS_ROOTS; do
        _prj_norm_root="$_prj_root"
        if _prj_phys=$(cd "$_prj_root" 2>/dev/null && pwd -P); then _prj_norm_root="$_prj_phys"; fi
        # Form gate on the RESOLVED spelling (issue #1168 round a S1):
        # the typed gates judged the typed path — a symlinked parent can
        # resolve into whitespace, glob, control or backslash bytes the
        # typed path never carried. Refuse loud before any of the roots'
        # downstream footprint lands (conf lines, baseline, deploy
        # targets — earlier plan-phase steps have already run): the
        # space-joined PROJECTS_ROOTS format would split a spaced member
        # into junk conf lines and unintended deploy-phase targets.
        case "$_prj_norm_root" in
            *[[:space:]]* | *[\*\?\[]*)
                _prj_bad_show="$(printf '%s' "$_prj_norm_root" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_error "the resolved path of a project root carries whitespace or glob""\
 characters: $_prj_bad_show"
                ui_info "register a spelling whose target path is clean — spaces and glob""\
 characters cannot be project roots"
                exit 1
                ;;
        esac
        if printf '%s' "$_prj_norm_root" | LC_ALL=C grep -q "$(printf '[[:cntrl:]]')" ||
            printf '%s' "$_prj_norm_root" | LC_ALL=C grep -qF '\'; then
            _prj_bad_show="$(printf '%s' "$_prj_norm_root" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_error "the resolved path of a project root carries control characters""\
 or a backslash: $_prj_bad_show"
            ui_info "register a spelling whose target path is clean"
            exit 1
        fi
        # Resolved-spelling re-judge (issue #1214, the pr-01219 fold —
        # see config.sh projects_add): the physical resolution follows
        # symlinked PARENTS, so an aliased parent can resolve into a
        # blocklisted, agent-home, kit-surface or whole-home spelling
        # the typed gates never saw. project_path_sane carries all four
        # arms — judge the RESOLVED spelling through the same gate
        # (project_path_sane is in scope here: install.sh sources
        # path-sane.sh before the plan runs), named, BEFORE any of the
        # roots' downstream footprint lands. Fatal like the resolved
        # form gates above: the space-joined PROJECTS_ROOTS format
        # makes a refused member unusable for the whole run. On the
        # degrade path (a root that did not resolve) the gate judges
        # the typed spelling — the same path the selection routes'
        # typed gates judged.
        if ! project_path_sane "$_prj_norm_root"; then
            _prj_bad_show="$(printf '%s' "$_prj_norm_root" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_error "the resolved path of a project root fails the registration gates: $_prj_bad_show"
            exit 1
        fi
        _prj_norm="${_prj_norm:+$_prj_norm }$_prj_norm_root"
    done
    PROJECTS_ROOTS="$_prj_norm"

    sudo mkdir -p /etc/opencode-permissions-kit
    # Recorded residual (issue #933 S4 class sweep, accepted; enumeration
    # completed per pr-01110 a F3): every CONFDIR staging open (the
    # .opk-new.$$ conf temps here, update-core's install.conf twin,
    # config.sh's rewrites, sudoers-deploy's .sudoers.XXXXXXXX stage,
    # staged_write's default stage, git-protection-core's two
    # install.conf staging twins) assumes this dir is root-owned.
    # mkdir -p leaves a PRE-EXISTING dir's owner untouched — but the name
    # is kit-namespaced with no third-party ecosystem that would chown it
    # (unlike /etc/openchamber, whose deployments legitimately hand the
    # dir to a service account and get the S4 ownership gate at every
    # arm): creating it foreign-owned requires root in the first place,
    # so the residual sits behind a root-only precondition and is
    # documented here instead of gated at each of the staging sites.
    if [ -n "$PROJECTS_ROOTS" ]; then
        # Atomic write (#482 F19 sweep, config.sh's projects_remove
        # shape): a kill mid-tee left a truncated projects.conf whose
        # partial root list silently narrows every later read (status,
        # the config.sh rewrites) — stage beside it, then rename in.
        # Mode contract (#501): no explicit chmod — the final mode is
        # umask-dependent (0644 under root's usual 022) and fail-closed
        # by construction (a stricter umask tightens, never loosens).
        # The empty-file touch branch below creates 0666&~umask when
        # the file is absent and leaves a pre-existing mode as-is on
        # re-install — neither branch ever loosens; config.sh's
        # projects_remove twin shares the contract (#508 a A6).
        # Planted-directory gate (#1035 W2, the ensure_local_file
        # gate's shape): mv with a DIRECTORY at the destination
        # relocates the twin INSIDE it, rc 0 — the flip "succeeds"
        # with no conf at the name, the failure arm never fires.
        # Refuse loud before staging (the gate->op window is the
        # accepted house shape); the probe rides the write's
        # authority (sudo — the #164 rule, #1036 a V3).
        if sudo test -d /etc/opencode-permissions-kit/projects.conf; then
            echo "  error: /etc/opencode-permissions-kit/projects.conf is a directory — cannot write it" >&2
            exit 1
        fi
        _PRJ_CONF_TMP="/etc/opencode-permissions-kit/projects.conf.opk-new.$$"
        _tmp_track "$_PRJ_CONF_TMP"
        # Observed staging chain (#902 sweep): a failing tee/mv died un-named
        # under set -eu — abort named, the live file left untouched.
        echo "$PROJECTS_ROOTS" | tr ' ' '\n' | sudo tee "$_PRJ_CONF_TMP" >/dev/null ||
            {
                echo "  error: projects.conf staging failed — file left unchanged" >&2
                exit 1
            }
        sudo mv -f "$_PRJ_CONF_TMP" /etc/opencode-permissions-kit/projects.conf ||
            {
                echo "  error: projects.conf flip failed — file left unchanged" >&2
                exit 1
            }
        # Display twin (#1075 Tier A pr 2): the roots list is SPACE-joined
        # developer-typed input — the A4 charset strip would '?'-mask every
        # inter-root space (the ddev-migrate rationale, #1075 pr 1), so the
        # C0+DEL value idiom renders the list faithfully. Backslash survives
        # the strip (0x5C outside C0+DEL), so the row renders printf-side
        # (#1083 a A1). Raw $PROJECTS_ROOTS stays the write/log currency.
        _PRJ_ROOTS_SHOW="$(printf '%s' "$PROJECTS_ROOTS" | tr -d '\000-\037\177')"
        printf '%s\n' "Project roots: $_PRJ_ROOTS_SHOW"
        log "projects.conf written: $PROJECTS_ROOTS"
    else
        # Planted-directory gate (#1037, the touch twin of the write
        # arm's gate above): touch on a DIRECTORY succeeds rc 0 (mtime
        # bump) — an empty-write success row would be claimed with no
        # conf at the name. Refuse loud; the probe rides the write's
        # authority (sudo — the #164 rule).
        if sudo test -d /etc/opencode-permissions-kit/projects.conf; then
            echo "  error: /etc/opencode-permissions-kit/projects.conf is a directory — cannot write it" >&2
            exit 1
        fi
        sudo touch /etc/opencode-permissions-kit/projects.conf
        echo "No project roots configured."
        log "projects.conf written: (empty)"
    fi

    # Backup project ACLs now that roots are known
    if [ -n "$PROJECTS_ROOTS" ]; then
        # shellcheck disable=SC2086,SC2024  # word splitting intended (root list); root redirects
        # pr-00263 a F8: the success line must observe the copy (getfacl
        # absent or errored used to pass silently into recovery material).
        if sudo getfacl -R $PROJECTS_ROOTS 2>/dev/null >"$BACKUP_DIR/getfacl-R-projects.txt"; then
            # Display twin (#1076 pr 2 — the menu-row class comment; A4,
            # echo-side): same kit-computed BACKUP_DIR value.
            _backup_dir_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
            echo "Project ACLs backed up to $_backup_dir_disp/getfacl-R-projects.txt"
        else
            echo "  warn     project ACL backup FAILED (getfacl absent or errored) — no ACL recovery material" >&2
            log "getfacl project backup FAILED"
        fi
    fi

    ui_info "Writing /etc/opencode-permissions-kit/install.conf ..."
    # Atomic stamp rewrite (0.0.39g C5): tee in place truncated the stamp on a
    # mid-write crash; write the full stamp beside it, then rename it in.
    # Per-process suffix (0.0.42f C1): a fixed name let concurrent runs
    # clobber each other's staging file (root-created by the tee below —
    # mktemp cannot create in the root-only conf dir).
    _INSTALL_CONF_TMP="/etc/opencode-permissions-kit/install.conf.opk-new.$$"
    _tmp_track "$_INSTALL_CONF_TMP"
    # The conf-stamp write arms are charset-gated like their sibling
    # keys (#932 S3): every consumer SOURCES this file as root
    # (uninstall-core, config.sh, update.sh, status.sh) — a value
    # carrying a newline injects conf lines the sourcing adopts (the
    # probe: OPENCODE_GROUP=<newline>OPENCHAMBER_POLICY=no). The three
    # ungated inputs: OPENCODE_GROUP is the live `id -gn` probe result
    # (or its OPENCODE_USER fallback echo, step 1) over a root-owned
    # group database, the two backend values round-trip raw from a
    # previous conf (step 0's quote-strip-only sed reads). The stamp is
    # load-bearing, so a shape-invalid value aborts the install loud —
    # the sanitized group form in the message (the DEFAULT_USER gate's
    # sibling contract). The raw-value argv gates at the step-1 operands
    # keep routing to #886 — this gate covers only the WRITE arms.
    case "$OPENCODE_GROUP" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            echo "  error: refusing to write install.conf — OPENCODE_GROUP has an invalid value ('$_oc_grp_disp')" >&2
            exit 1
            ;;
    esac
    case "$OPENCODE_DOCKER_HOST" in
        *[!A-Za-z0-9._:/-]*)
            echo "  error: refusing to write install.conf — OPENCODE_DOCKER_HOST has an invalid value" >&2
            exit 1
            ;;
    esac
    case "$OPENCODE_PODMAN_SOCKET" in
        *[!A-Za-z0-9._:/-]*)
            echo "  error: refusing to write install.conf — OPENCODE_PODMAN_SOCKET has an invalid value" >&2
            exit 1
            ;;
    esac
    # Planted-directory gate (#1035 W2, the ensure_local_file gate's
    # shape): mv with a DIRECTORY at the destination relocates the
    # twin INSIDE it, rc 0 — the flip "succeeds" with no conf at the
    # name, the failure arm never fires. Refuse loud before staging
    # (the gate->op window is the accepted house shape); the probe
    # rides the write's authority (sudo — the #164 rule, #1036 a V3).
    if sudo test -d /etc/opencode-permissions-kit/install.conf; then
        echo "  error: /etc/opencode-permissions-kit/install.conf is a directory — cannot write it" >&2
        exit 1
    fi
    sudo tee "$_INSTALL_CONF_TMP" >/dev/null <<EOF || {
DEFAULT_USER=$DEFAULT_USER
OPENCODE_USER=$OPENCODE_USER
OPENCODE_GROUP=$OPENCODE_GROUP
DDEV_VERSION=$DDEV_VERSION
CONTAINER_BACKEND=$CONTAINER_BACKEND
OPENCODE_DOCKER_HOST=$OPENCODE_DOCKER_HOST
OPENCODE_PODMAN_SOCKET=$OPENCODE_PODMAN_SOCKET
DDEV_DEV_OWNED=$DDEV_DEV_OWNED
OPENCHAMBER_POLICY=$OPENCHAMBER_POLICY
KIT_CHANNEL=$KIT_BRANCH
VERSION=$VERSION
EOF
        # Observed staging (#902 sweep): a failing tee died un-named under
        # set -eu — abort named, the live conf left untouched.
        echo "  error: install.conf staging failed — file left unchanged" >&2
        exit 1
    }
    sudo mv -f "$_INSTALL_CONF_TMP" /etc/opencode-permissions-kit/install.conf ||
        {
            echo "  error: install.conf flip failed — file left unchanged" >&2
            exit 1
        }
    log "install.conf written (version $VERSION, channel $KIT_BRANCH)"

    # === Step 3: Provision the rootless container backend (mandatory) ===
    # A failed provisioning ABORTS the install — the kit never falls back to a
    # root-equivalent path. The helper installs packages, allocates
    # subuid/subgid, and sets up the daemon; it prints OPENCODE_DOCKER_HOST=... on
    # stdout for the caller to record.
    ui_section "Provisioning container backend: $CONTAINER_BACKEND"
    SETUP_SCRIPT="$SCRIPT_DIR/opencode-permissions-kit-lib/bin/setup-container-backend"
    [ -f "$SETUP_SCRIPT" ] || SETUP_SCRIPT="$LIBDIR/bin/setup-container-backend"
    _setup_out=$(sh "$SETUP_SCRIPT" "$CONTAINER_BACKEND" --yes 2>&1) || {
        ui_error "Container backend provisioning failed."
        echo "$_setup_out"
        ui_warn "fix the issue above and re-run. podman-rootless needs no systemd — try it when docker-rootless cannot run."
        log "container backend provisioning FAILED ($CONTAINER_BACKEND) — install aborted"
        exit 1
    }
    _sock=$(echo "$_setup_out" | sed -n 's/^\(OPENCODE_DOCKER_HOST=.*\)/\1/p' | tail -1)
    if [ -n "$_sock" ]; then
        _sock_val="${_sock#OPENCODE_DOCKER_HOST=}"
        # Same write-arm gate as the stamp heredoc above (#932 S3
        # sweep): the re-stamp interpolates the provisioner-reported
        # value into the root-sourced conf through sed — a newline or
        # shell byte in it would inject conf lines just the same. On a
        # violation install.conf keeps its stamped value and the skip
        # is announced (the failed-sed arm's soft shape — provisioning
        # itself already succeeded, an abort here would waste it).
        case "$_sock_val" in
            *[!A-Za-z0-9._:/-]*)
                ui_warn "provisioner reported an invalid OPENCODE_DOCKER_HOST value — install.conf keeps its stamped value"
                log "OPENCODE_DOCKER_HOST re-stamp SKIPPED (invalid provisioner output)"
                ;;
            *)
                OPENCODE_DOCKER_HOST="$_sock_val"
                ;;
        esac
    fi
    # { grep -v || true }: display-only filter — grep -v exits 1 when the
    # setup output consists solely of OPENCODE_ key lines, which pipefail
    # would turn into an abort right after successful provisioning
    # (fix-wave review).
    echo "$_setup_out" | { grep -v '^OPENCODE_' || true; } | sed 's/^/     /'
    ui_success "container backend provisioned: $CONTAINER_BACKEND"
    # Re-stamp the socket into install.conf. The value is kit-controlled
    # (setup-container-backend output) but is still escaped for the sed
    # replacement — '#', '&' or '\' in a socket path must not corrupt the
    # rewrite (review 0.0.39b C4).
    _odh_esc=$(printf '%s' "$OPENCODE_DOCKER_HOST" | sed 's/[&\\#]/\\&/g')
    # --follow-symlinks is a no-op on the regular conf file (#893 WO-B conf
    # sweep); the rc-edit arms carry it for the symlinked-rc case.
    # Observed re-stamp (#902 D6): a failing edit died un-named under the
    # caller's set -eu mid-install — branch and name instead. The
    # in-process host value is already set; a later update re-stamps it.
    if sudo sed -i --follow-symlinks \
        "s#^OPENCODE_DOCKER_HOST=.*#OPENCODE_DOCKER_HOST=$_odh_esc#" \
        /etc/opencode-permissions-kit/install.conf; then
        log "OPENCODE_DOCKER_HOST re-stamped in install.conf: $OPENCODE_DOCKER_HOST"
    else
        ui_warn "could not re-stamp OPENCODE_DOCKER_HOST in install.conf — edit the file yourself"
        log "rc OPENCODE_DOCKER_HOST re-stamp FAILED"
    fi
    log "container backend provisioned: $CONTAINER_BACKEND"
}

# === Phase 2: ddev (Step 4 .. Step 4b) ==========================================
# ddev runtime for the agent user (home, mkcert CA reuse, router ports,
# bind-mounts switch) and the dev-user database export wave, incl. the
# DDEV_EXPORTED stamp carry-over. Moved verbatim — see phase 1.

do_ddev_phase() {
    # === Step 4: ddev as the opencode user ===
    # /home/<oc>/.ddev is the opencode user's global ddev home (project registry,
    # mutagen state, `ddev auth ssh` key cache). mkcert CA reuse keeps Windows
    # browsers trusting ddev's HTTPS certs. Router ports: rootless ddev-router
    # cannot bind 80/443 unless ip_unprivileged_port_start <= 80.
    ui_section "ddev runtime for user $OPENCODE_USER"
    # Operand gate (review 0.0.39h F1) BEFORE any chown/chmod: chmod
    # dereferences a symlink OPERAND (no no-dereference flag), and
    # ~/.ddev is agent-replaceable after any completed install — a
    # planted link there must never hand the pointed tree to the agent
    # or chmod it. Skip loudly (user-managed).
    if agent_home_sane "$OPENCODE_USER" "/home/$OPENCODE_USER/.ddev"; then
        sudo mkdir -p "/home/$OPENCODE_USER/.ddev"
        # Exec-time recheck (the .config/.agents sibling idiom, pr-00429
        # a C3 — the #267 L5 shape): the gate above spans the mkdir
        # spawn, and ~/.ddev is agent-replaceable after any completed
        # install — a leaf swapped into that window dereferences under
        # the acts below. Re-walk immediately before the acts; skip
        # loudly on a trip (the mkdir leg keeps its accepted residual:
        # one empty root-owned dir in a swapped parent's target,
        # pr-00429 a A5). The chown carries -h besides (the tui-plugin
        # idiom, issue #968 W9): a link swapped inside the residual
        # recheck→act instant is relabeled ITSELF (lchown), never the
        # dereferenced target — a plain chown dereferences its operand
        # (measured 2026-12-09). chmod has no no-dereference flag
        # (measured, pr-00429 a C2) — its only pairing is the recheck.
        if agent_home_sane "$OPENCODE_USER" "/home/$OPENCODE_USER/.ddev"; then
            sudo chown -h "$OPENCODE_USER:$OPENCODE_GROUP" -- "/home/$OPENCODE_USER/.ddev"
            sudo chmod 755 "/home/$OPENCODE_USER/.ddev"
            log "ddev home provisioned: /home/$OPENCODE_USER/.ddev"
        else
            log "ddev home baseline skipped: /home/$OPENCODE_USER/.ddev turned into a symlink""\
 mid-step (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        fi
    else
        log "ddev home provisioning skipped: /home/$OPENCODE_USER/.ddev is a symlink (user-managed)""\
 or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    fi

    # docker-rootless + ddev 1.25.0-1.25.2: the global no-bind-mounts switch
    # is required or the first `ddev start` hard-errors (upstream fixed
    # rootless bind mounts in v1.25.3 — newer ddevs keep bind mounts). The
    # if/else keeps set -e out of the picture: "not needed" is rc=1.
    if [ "$CONTAINER_BACKEND" = "docker-rootless" ] && [ -n "$DDEV_BIN" ] && [ -n "$DDEV_VERSION" ]; then
        if ddev_rootless_bindmounts "$OPENCODE_USER" "$CONTAINER_BACKEND" "$DDEV_VERSION" "$DDEV_BIN"; then
            ui_success "ddev no-bind-mounts global set (required for ddev $DDEV_VERSION on docker-rootless)"
            log "ddev no-bind-mounts set (backend=docker-rootless, ddev=$DDEV_VERSION)"
        else
            case $? in
                2)
                    ui_warn "could not set ddev's no-bind-mounts global — ddev $DDEV_VERSION on docker-rootless"
                    ui_warn "may fail with 'bind mounts can't be used with Docker Rootless'. Fix manually:"
                    ui_detail "sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode config global --no-bind-mounts"
                    log "ddev no-bind-mounts setup failed (backend=docker-rootless, ddev=$DDEV_VERSION)"
                    ;;
            esac
        fi
    fi

    port_start=$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || echo 1024)
    if [ "${port_start:-1024}" -gt 80 ] 2>/dev/null; then
        if confirm "Lower net.ipv4.ip_unprivileged_port_start to 80 so ddev-router can bind 80/443?""\
 (host-wide sysctl)"; then
            if echo 'net.ipv4.ip_unprivileged_port_start=80' |
                sudo tee /etc/sysctl.d/99-ddev-rootless.conf >/dev/null 2>&1; then
                if sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80 >/dev/null 2>&1; then
                    ui_success "unprivileged port start lowered to 80 (persisted: /etc/sysctl.d/99-ddev-rootless.conf)"
                    log "net.ipv4.ip_unprivileged_port_start=80 applied"
                    # docker-rootless: the daemon's network namespace inherited the
                    # OLD value at start; restart it so it re-inherits 80.
                    # podman-rootless is daemonless (fresh netns per run) — no restart.
                    oc_uid=$(id -u "$OPENCODE_USER" 2>/dev/null)
                    if [ "$CONTAINER_BACKEND" = "docker-rootless" ] && [ -n "$oc_uid" ]; then
                        # The runtime-dir assignment follows the migrate
                        # runner's gate (_ddev_migrate_run_as, #881 WO-3):
                        # set XDG_RUNTIME_DIR only when /run/user/<uid>
                        # exists — on a host without a lingering session the
                        # unconditional assignment pointed systemctl at a
                        # nonexistent directory. One probe decides BOTH the
                        # attempt and the manual hint: re-probing after the
                        # sudo+systemctl round-trip could disagree in a
                        # logind race (session end / linger) and the hint
                        # would then mirror the current dir state instead
                        # of the attempted shape (pr-891 a F8).
                        if [ -d "/run/user/$oc_uid" ]; then
                            _ocd_gate=yes
                        else
                            _ocd_gate=no
                        fi
                        _ocd_rc=0
                        if [ "$_ocd_gate" = yes ]; then
                            sudo -u "$OPENCODE_USER" XDG_RUNTIME_DIR="/run/user/$oc_uid" \
                                systemctl --user restart docker.service 2>/dev/null || _ocd_rc=$?
                        else
                            sudo -u "$OPENCODE_USER" \
                                systemctl --user restart docker.service 2>/dev/null || _ocd_rc=$?
                        fi
                        if [ "$_ocd_rc" -eq 0 ]; then
                            ui_success "restarted the opencode rootless docker daemon (its netns re-inherits port-start 80)"
                            log "rootless docker daemon restarted for port-start 80"
                        else
                            ui_warn "could not restart the rootless daemon — run it manually:"
                            if [ "$_ocd_gate" = yes ]; then
                                echo "  sudo -u $OPENCODE_USER XDG_RUNTIME_DIR=/run/user/$oc_uid""\
 systemctl --user restart docker.service"
                            else
                                echo "  sudo -u $OPENCODE_USER systemctl --user restart docker.service"
                            fi
                            log "rootless daemon restart failed (admin must restart manually)"
                        fi
                    fi
                else
                    ui_warn "sysctl persisted but not activated live (read-only /proc/sys?) — reboot or run:"
                    echo "  sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80"
                    log "sysctl persisted but not activated live"
                fi
            else
                ui_warn "could not write /etc/sysctl.d/99-ddev-rootless.conf""\
 — apply the sysctl manually or use higher router ports."
            fi
        else
            ui_detail "skipped — either set the sysctl manually or use higher router ports:"
            echo "  sudo -u $OPENCODE_USER $LIBDIR/bin/ddev-as-opencode ""\
config global --router-http-port 8080 --router-https-port 8443"
        fi
    fi

    # WSL2 /mnt/c restriction (report-only — the kit NEVER writes /etc/wsl.conf,
    # internal/records/wsl-conf-consent.md): the drvfs mount runs with the Windows
    # session token, so NTFS ACLs do NOT distinguish WSL users — the
    # world-readable default (mode 777) exposes the whole Windows profile
    # (.ssh, NTUSER.DAT, browser data) to every WSL user, including the
    # agent's. Print the ready-to-run snippet; applying it is the user's
    # explicit call and takes effect only after 'wsl --shutdown' from Windows.
    if [ -d /mnt/c ]; then
        mnt_mode=$(stat -c %a /mnt/c 2>/dev/null || echo "")
        if [ -z "$mnt_mode" ]; then
            # (#590 a Q1): a failed stat used to print "already restricted
            # (mode ?)" — a false security statement in the hardening step.
            echo "  /mnt/c mode unknown (stat failed) — cannot verify the restriction."
        elif [ $((0$mnt_mode & 0004)) -eq 0 ]; then
            echo "  /mnt/c already restricted (mode $mnt_mode) — Windows profile not exposed."
        elif grep -q '^\[automount\]' /etc/wsl.conf 2>/dev/null; then
            ui_warn "NOTE: /etc/wsl.conf already has an [automount] section — left untouched."
            echo "  /mnt/c is world-readable (mode $mnt_mode); every WSL user incl. the agent"
            echo "  can read the Windows profile. Restrict it manually if unintended."
            log "wsl.conf has a pre-existing [automount] section — no hardening snippet printed"
        else
            d_uid=$(id -u "$DEFAULT_USER" 2>/dev/null || echo "")
            d_gid=$(id -g "$DEFAULT_USER" 2>/dev/null || echo "")
            ui_warn "/mnt/c is world-readable (mode $mnt_mode) — every WSL user incl. the agent"
            ui_warn "can read the Windows profile (.ssh, NTUSER.DAT, browser data)."
            ui_warn "The kit does not edit /etc/wsl.conf — apply the restriction yourself:"
            ui_detail "[automount]"
            ui_detail "enabled = true"
            if [ -n "$d_uid" ] && [ -n "$d_gid" ]; then
                ui_detail "options = \"uid=$d_uid,gid=$d_gid,dmask=027,fmask=037\""
            else
                ui_detail 'options = "uid=<your-uid>,gid=<your-gid>,dmask=027,fmask=037"'
            fi
            ui_warn "(append to /etc/wsl.conf, then 'wsl --shutdown' from Windows + reopen the distro)."
            log "/mnt/c hardening snippet printed (kit never writes wsl.conf)"
        fi
    fi

    # mkcert CA reuse: search order 1. Windows CA (WSL2 /mnt/c), 2. developer's
    # Linux CAROOT, 3. 'mkcert -install' (new, untrusted CA). $caroot lives in
    # the AGENT-owned home: every root write below goes through staged_write
    # (mv replaces a planted link, never follows it) and every chown/chmod on
    # the directory itself is [ -L ]-gated — chown/chmod dereference a symlink
    # operand (review 0.0.39g S1).
    caroot="/home/$OPENCODE_USER/.local/share/mkcert"
    # Display twin (#1076 pr 2 — the menu-row class comment; A4, echo-side):
    # caroot is kit-computed (the agent-home layout over $OPENCODE_USER,
    # whose rows are canonical-fallback gated upstream). Assigned once, so
    # the twin is hoisted here (the PR 1 _un_gh_dir_disp precedent) and
    # rendered by every mkcert row below; the raw path stays every operand
    # (the gates, the staged writes, the log rows).
    _caroot_disp="$(printf '%s' "$caroot" | tr -c 'A-Za-z0-9_./-' '?')"
    # CA-leaf gate (issue #1217, the #1167 read-gate family): the
    # classification read below ([ ! -f ]) follows a standing link — a
    # planted leaf link (or a link anywhere in the chain) whose target
    # carries a rootCA.pem silently skipped the WHOLE block (no else
    # arm). Walk the chain INCLUDING the leaf before the read; a trip
    # skips loud (user-managed), and the chain gate inside the elif
    # stays as the exec-time recheck for the provisioning acts.
    if ! agent_home_sane "$OPENCODE_USER" "$caroot/rootCA.pem"; then
        ui_warn "mkcert: the chain to the CA at $_caroot_disp/rootCA.pem contains a symlink — CA provisioning""\
 skipped (user-managed link; the kit never follows links in the agent home) — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)."
        ui_warn "mkcert CA provisioning skipped at $_caroot_disp — ddev HTTPS will use an untrusted or no certificate. ""\
 Remove the link (or place your CA at $_caroot_disp) and re-run."
        log "mkcert CA provisioning skipped: symlink in the chain to $caroot/rootCA.pem (no CA provisioned)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    elif [ ! -f "$caroot/rootCA.pem" ]; then
        # Chain gate (review 0.0.39h F2) BEFORE mkdir -p: every component of
        # the chain to $caroot (~/.local, ~/.local/share) is
        # agent-replaceable — a planted link passes `sudo mkdir -p` silently
        # and would redirect the staged_write mvs + the caroot chown/chmod
        # below into the link target. Skip loudly (user-managed); no CA will
        # exist, so warn like the other no-CA ends (0.0.39h F5).
        if ! agent_home_sane "$OPENCODE_USER" "$caroot"; then
            ui_warn "mkcert: the chain to $_caroot_disp contains a symlink — CA provisioning skipped""\
 (the kit never follows links in the agent home) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)."
            ui_warn "no mkcert CA exists at $_caroot_disp — ddev HTTPS will use an untrusted or no certificate. ""\
Remove a link in the chain or place your CA at $_caroot_disp and re-run — if the home-sane""\
 gate was unavailable instead: sudo opk update."
            log "mkcert CA provisioning skipped: symlink in the chain to $caroot (no CA""\
 provisioned) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        else
            sudo mkdir -p "$caroot"
            src=""
            src_label=""
            # 1. Windows CA: scan the user profiles DIRECTLY. powershell.exe /
            #    cmd.exe are frequently not on a WSL PATH, so %USERNAME% probing is
            #    unreliable — a failed probe silently skipped the Windows CA and
            #    fell through to an untrusted one (browsers showed "not secure").
            # Windows CA scan (#662 S4, deliberate first-pick): the FIRST
            # profile dir in glob order carrying a CA+key pair wins —
            # nothing ties it to the CURRENT Windows user (username
            # probing from WSL is unreliable, the exact reason this
            # direct scan exists). A leftover profile of a FORMER Windows
            # user can therefore win without malice; the failure mode is
            # benign — ddev HTTPS certs get issued under a CA the current
            # browsers do not trust ("not secure" warnings, still TLS).
            # Residual: the winning CA's private key sits in another
            # user's profile dir, readable per Windows ACLs on shared
            # boxes — accepted for the kit's single-dev-box target.
            if [ -d /mnt/c/Users ]; then
                for wca in /mnt/c/Users/*/AppData/Local/mkcert; do
                    if [ -f "$wca/rootCA.pem" ] && [ -f "$wca/rootCA-key.pem" ]; then
                        src="$wca"
                        wuser=${wca#/mnt/c/Users/}
                        src_label="Windows user '${wuser%%/*}'"
                        break
                    fi
                done
            fi
            if [ -z "$src" ] && [ -n "$DEFAULT_USER" ]; then
                # Dev-side SOURCE gate (issue #1167, the #1026 S2 gate's
                # mkcert twin): `[ -f ]` below follows a standing link, and
                # the staged_write pair further down READS through both
                # source operands as root ($src/rootCA.pem and the key).
                # While a whole-home row's persisted baseline stands
                # (issue #960; refused for new rows since #1210) the agent
                # can plant that link, and the copy would land agent-owned
                # at the caroot: cross-UID disclosure, no race needed.
                # Same never-follows-a-link policy as every other
                # privileged operand: walk the whole chain to BOTH CA
                # files (the final component included) BEFORE any check
                # dereferences the path. A trip skips the developer arm
                # loudly; the fallback arms below apply unchanged (the
                # Windows arm above is out of the developer home and
                # never reaches this gate).
                if dev_home_sane "$DEV_HOME" "$DEV_HOME/.local/share/mkcert/rootCA.pem" &&
                    dev_home_sane "$DEV_HOME" "$DEV_HOME/.local/share/mkcert/rootCA-key.pem"; then
                    if [ -f "$DEV_HOME/.local/share/mkcert/rootCA.pem" ]; then
                        src="$DEV_HOME/.local/share/mkcert"
                        src_label="developer '$DEFAULT_USER'"
                    fi
                else
                    ui_warn "mkcert: the chain to the developer CA contains a symlink — the developer CA""\
 is not reused (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)."
                    log "mkcert CA reuse skipped: symlink in the chain to $DEV_HOME/.local/share/mkcert — or""\
 the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                fi
            fi
            # Display twin (#1076 pr 2): src_label names the CA source for
            # the reuse rows — the Windows arm builds it from the profile
            # scan output (tool stdout), the developer arm from
            # $DEFAULT_USER. C0+DEL (the label carries spaces/quotes; A4
            # would mask them) and the printf-side renderer (the strip keeps
            # backslash, dash echo would re-materialize text-spelled
            # escapes — #1083 a A1). Both assignments sit above; the twin
            # re-derives here before the only render cluster.
            _src_label_disp="$(printf '%s' "$src_label" | tr -d '\000-\037\177')"
            # Exec-time SOURCE recheck (issue #1167, the #1026 S2
            # exec-time twin, symmetric with the destination-side
            # [ ! -L "$caroot" ] recheck in the copy arm below): the
            # entry gate above classified the dev-side chain once — a
            # link swapped into the source chain between that walk and
            # staged_write's reads redirects the root cp at an
            # agent-chosen file. Re-walk both source paths immediately
            # before the copy; a trip prints its own skip rows and clears
            # the source (the copy below then skips through its own
            # [ -n "$src" ] gate and the fallback arms apply). Out-of-home
            # sources pass the walker unwalked by contract (staged-write.sh);
            # a developer home itself under /mnt/c makes the Windows profile
            # source in-base and walked too — a link in that chain then
            # skips the Windows reuse fail-closed, same loud way as the
            # dev arm (documented-layout rarity, never a disclosure).
            if [ -n "$src" ]; then
                if ! dev_home_sane "$DEV_HOME" "$src/rootCA.pem" ||
                    ! dev_home_sane "$DEV_HOME" "$src/rootCA-key.pem"; then
                    ui_warn "mkcert: the chain to the developer CA turned into a symlink before the copy""\
 — the developer CA is not reused (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)."
                    log "mkcert CA reuse skipped: exec-time source recheck tripped for $src — or the""\
 home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                    src=""
                fi
                # Issue #1180 regularity arm (the link arm's twin): the
                # chain walk is file-type-blind — a regular→FIFO swap
                # landing in the selection→copy window passes it and the
                # staged_write cp blocks on the pipe forever (root read,
                # no writer; the .local registration class makes the CA
                # path agent-reachable under current discipline). The
                # leaf type is re-read in the same moment as the link
                # leg, immediately before the copy arm: both CA files
                # must be regular files NOW. The own [ -n "$src" ] guard
                # keeps the arm silent after a link-arm trip (#1259 a F1):
                # a cleared source must never re-classify — the arm would
                # otherwise stat /rootCA.pem and render a false FIFO claim
                # beside the link row.
                if [ -n "$src" ] &&
                    { [ ! -f "$src/rootCA.pem" ] || [ ! -f "$src/rootCA-key.pem" ]; }; then
                    ui_warn "mkcert: a developer CA file is not a regular file before the copy""\
 (a planted FIFO passes the chain walk and the copy would block on it)""\
 — the developer CA is not reused"
                    log "mkcert CA reuse skipped: exec-time regularity recheck tripped for $src"
                    src=""
                fi
            fi
            if [ -n "$src" ]; then
                # No && chain: a mid-chain failure silently skipped the chmod 600
                # on the copied CA PRIVATE KEY (0.0.39e C2). Each step is explicit;
                # a failure aborts the reuse loudly and falls through to the
                # mkcert -install fallback below. The CA files go through
                # staged_write (mode + owner applied on the staged file); the
                # directory inode handover rechecks [ -L ] immediately before
                # chown/chmod touch it (0.0.39g S1).
                if staged_write 644 "$OPENCODE_USER:$OPENCODE_GROUP" "$src/rootCA.pem" "$caroot/rootCA.pem" &&
                    staged_write 600 "$OPENCODE_USER:$OPENCODE_GROUP" "$src/rootCA-key.pem" "$caroot/rootCA-key.pem" &&
                    [ ! -L "$caroot" ] &&
                    sudo chown "$OPENCODE_USER:$OPENCODE_GROUP" "$caroot" &&
                    sudo chmod 700 "$caroot"; then
                    # Display twin (#1076 pr 2 — the menu-row class comment):
                    # the ledger row. $_src_label_disp renders printf-side
                    # (tool-stdout class, see its assignment above);
                    # $_caroot_disp is the A4 hoisted twin — both byte-safe
                    # in one printf row.
                    printf '%s\n' "  mkcert CA reused from $_src_label_disp -> $_caroot_disp (Windows browsers already trust it)"
                    log "mkcert CA reused from $src_label for $OPENCODE_USER"
                else
                    ui_warn "mkcert CA reuse from $_src_label_disp FAILED — removing the partial copy, falling back to a new CA."
                    sudo rm -f "${caroot:?}/rootCA.pem" "${caroot:?}/rootCA-key.pem" || true
                    log "mkcert CA reuse FAILED (source: $src_label) — partial copy cleanup attempted"
                    # The elif below no longer applies once this branch ran — do
                    # the new-CA fallback here, and VERIFY it: a failed step above
                    # may have left $caroot root-owned (mkcert -install as the
                    # agent would then fail), and "falling back" must not
                    # silently end without any CA (wave-f review).
                    if [ ! -L "$caroot" ]; then
                        sudo chown "$OPENCODE_USER:$OPENCODE_GROUP" "$caroot" 2>/dev/null || true
                    fi
                    if command -v mkcert >/dev/null 2>&1; then
                        sudo -u "$OPENCODE_USER" env CAROOT="$caroot" mkcert -install >/dev/null 2>&1 || true
                    fi
                    if [ ! -f "$caroot/rootCA.pem" ]; then
                        # Display twin (#1076 pr 2 — the hoisted _caroot_disp).
                        ui_warn "no mkcert CA exists at $_caroot_disp after the fallback""\
 — ddev HTTPS will use an untrusted or no certificate. Install mkcert or copy your CA to $_caroot_disp and re-run."
                        log "mkcert CA fallback produced no CA at $caroot"
                    elif [ ! -f "$caroot/rootCA-key.pem" ]; then
                        ui_warn "the mkcert CA at $_caroot_disp is missing its key (rootCA-key.pem)""\
 — a partial pair survived the cleanup; ddev HTTPS may fail — remove the pair or copy a complete CA and re-run."
                        log "mkcert CA fallback left a keyless cert at $caroot"
                    fi
                fi
            elif command -v mkcert >/dev/null 2>&1; then
                # Fresh CA. mkcert runs as the agent and can only write $caroot
                # once the kit user owns it — hand the ([ -L ]-gated, root-created)
                # directory over FIRST; the old silent-no-CA path ran mkcert
                # against a root-owned dir (0.0.39g C1). The system/Windows trust
                # stores are NOT touched: mkcert as the agent cannot reach them
                # (0.0.39g Q7), and installing an agent-writable CA system-wide
                # is the developer's call — see the hint below.
                if [ ! -L "$caroot" ]; then
                    sudo chown "$OPENCODE_USER:$OPENCODE_GROUP" "$caroot" 2>/dev/null || true
                    sudo chmod 700 "$caroot" 2>/dev/null || true
                fi
                sudo -u "$OPENCODE_USER" env CAROOT="$caroot" mkcert -install >/dev/null 2>&1 || true
                if [ -f "$caroot/rootCA.pem" ]; then
                    # Display twin (#1076 pr 2 — the hoisted _caroot_disp):
                    # the Import row is paste-duty (the CAROOT= command line);
                    # no fallback — a tr failure dies loud under set -e, the
                    # b-S1 accepted shape for record-free rows.
                    ui_warn "mkcert: no existing CA found — a new one was created at $_caroot_disp."
                    ui_warn "It is NOT trusted by the system or Windows stores (mkcert ran as '$OPENCODE_USER')""\
: browsers will warn."
                    ui_detail "Import $_caroot_disp/rootCA.pem into your browser, ""\
or run 'sudo env CAROOT=$_caroot_disp mkcert -install' yourself."
                    log "mkcert: no existing CA — new one created for $OPENCODE_USER (system trust store not updated)"
                else
                    ui_warn "no mkcert CA exists at $_caroot_disp after the install attempt""\
 — ddev HTTPS will use an untrusted or no certificate. Install mkcert or copy your CA to $_caroot_disp and re-run."
                    log "mkcert: fresh-install attempt produced no CA at $caroot"
                fi
            else
                ui_warn "NOTE: mkcert not installed and no CA to reuse — install mkcert or copy your CA to $_caroot_disp."
            fi
        fi
    fi

    # === Step 4b: ddev database export (dev user -> SQL dumps) ===================
    # Issue #15: pre-kit ddev projects live in the DEFAULT user's registry and
    # daemon. After the kit takes over, ddev runs as $OPENCODE_USER against the
    # new rootless daemon — the dev-side containers/volumes become unreachable
    # and containers cannot move between daemons. SQL dumps are the only
    # portable copy, so they are exported NOW, while dev-side ddev still works:
    # the .ddev handover at the end of Step 5 chowns .ddev to $OPENCODE_USER
    # and would break dev-side `ddev start` (the chmod-is-owner-only rule).
    # The IMPORT is deliberately NOT part of the install: it is a separate,
    # user-driven step (first opencode-side start pulls images) — see the
    # summary below and docs/concepts/ddev-integration.md.
    DD_MIG_DUMP_DIR=""
    # Partial-export detector (production finding: a pre-registry-fix run
    # exported 1 of 12 databases, stamped DDEV_EXPORTED=1, and every later
    # install silently skipped the export while eleven databases stayed in
    # the old daemon). Loud warning whenever the CURRENT dev registry lists
    # more projects than the newest manifest recorded — no-op without a
    # manifest or without growth.
    _ddev_mig_gap_warn() {
        # shellcheck disable=SC2086  # word splitting intended (root list)
        _g=$(ddev_migrate_gap "$DEFAULT_USER" $PROJECTS_ROOTS) || return 0
        _g_have=${_g%% *}
        _g_rest=${_g#* }
        _g_now=${_g_rest%% *}
        ui_warn "partial ddev export detected: the registry lists $_g_now project(s)""\
 under the roots, only $_g_have dump(s) recorded"
        ui_warn "the missing databases stay in the old daemon — bridge them ""\
(docs/troubleshooting.md, 'My databases are gone after the install')"
        # Paste-me placeholderization (#952 S2): the <roots> FALLBACK —
        # the empty case used to render a broken bare command; now it
        # shows the template (the export twin below already spelled it).
        # A configured value still renders: it is the developer's own
        # typed input echoed to their own operator (control bytes cannot
        # ride the sanctioned writer — project_path_sane refuses them;
        # quotes/backticks/$ in a typed root stay a LOW residual graded
        # by #952's own dampener — developer-typed, not agent-planted).
        # $DEFAULT_USER stays: charset-stripped + shape-gated in
        # do_plan_phase, and named in the section header above for copying.
        ui_detail "see what is missing: /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate""\
 registry $DEFAULT_USER ${PROJECTS_ROOTS:-<roots>}"
        log "ddev migration gap detected: registry=$_g_now dumps=$_g_have"
    }
    if [ "${DD_MIG_COUNT:-0}" -gt 0 ]; then
        ui_section "ddev databases (user $DEFAULT_USER)"
        if [ "$SKIP_DDEV_MIGRATION" = true ]; then
            ui_detail "skipped (--skip-ddev-migration) — the databases become unreachable"
            ui_detail "with the old daemon; export manually BEFORE using ddev again:"
            ui_detail "  sudo /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate""\
 export $DEFAULT_USER ${PROJECTS_ROOTS:-<roots>}"
            log "ddev database export skipped (--skip-ddev-migration)"
        elif [ "$DDEV_EXPORTED_PRE" = "1" ]; then
            _ddev_mig_gap_warn
            ui_detail "already exported on a previous run (DDEV_EXPORTED=1) — skipping"
            log "ddev database export skipped (DDEV_EXPORTED stamp present)"
        elif ddev_migrate_done "$OPENCODE_USER"; then
            _ddev_mig_gap_warn
            ui_detail "$OPENCODE_USER already has ddev projects registered — skipping the export"
            log "ddev database export skipped (opencode registry already populated)"
        elif [ -z "$PROJECTS_ROOTS" ]; then
            ui_detail "no project roots configured — export skipped (only projects under"
            ui_detail "the registered roots are migrated; see docs/troubleshooting.md)"
            log "ddev database export skipped (no project roots)"
        else
            if [ "$MODE" = "advanced" ] && [ "$INTERACTIVE" = true ]; then
                confirm "Export the dev user's ddev databases before the handover?""\
 (recommended — dumps under /var/backups/opencode-permissions-kit)" || SKIP_DDEV_MIGRATION=true
            fi
            if [ "$SKIP_DDEV_MIGRATION" != true ]; then
                # shellcheck disable=SC2086  # word splitting intended (root list)
                ddev_migrate_export "$DEFAULT_USER" "$OPENCODE_USER" "$OPENCODE_GROUP" $PROJECTS_ROOTS || true
                # Counts and the FAIL list come from the FUNCTION's return
                # state (0.0.44d F1): the export sets them from the
                # authoritative stage copy BEFORE finalize hands the tree
                # to the agent — re-greping the dump-dir manifest here
                # would read an agent-owned file as root (forged content
                # could hide real FAILs past the abort question, or fake
                # OKs; a replaced FIFO would hang). Only the inner project
                # loop runs in a subshell; the function-level DD_MIG_*
                # globals propagate (this block always relied on
                # DD_MIG_DUMP_DIR doing exactly that).
                if [ -n "${DD_MIG_DUMP_DIR:-}" ] && [ -n "${DD_MIG_OK:-}${DD_MIG_FAIL:-}" ]; then
                    if [ "$DD_MIG_OK" -gt 0 ]; then
                        ui_success "ddev databases exported: $DD_MIG_OK ok, $DD_MIG_FAIL failed — $DD_MIG_DUMP_DIR"
                    else
                        ui_warn "ddev database export produced NO dumps ($DD_MIG_FAIL failed)"
                    fi
                    if [ "$DD_MIG_FAIL" -eq 0 ]; then
                        # Three-way stamp gate (#902 sweep, the D5 twin): the
                        # probe's rc is captured — grep rc >= 2 (unreadable
                        # conf) must not route like a clean no-match into the
                        # append (a DUPLICATE stamp line); rc 1 appends,
                        # observed.
                        _ddev_stamp_rc=0
                        grep -q '^DDEV_EXPORTED=' /etc/opencode-permissions-kit/install.conf 2>/dev/null || _ddev_stamp_rc=$?
                        if [ "$_ddev_stamp_rc" -eq 0 ]; then
                            : # stamp present
                        elif [ "$_ddev_stamp_rc" -eq 1 ]; then
                            if echo "DDEV_EXPORTED=1" | sudo tee -a /etc/opencode-permissions-kit/install.conf >/dev/null; then
                                log "DDEV_EXPORTED=1 stamped into install.conf"
                            else
                                ui_warn "could not stamp DDEV_EXPORTED=1 into install.conf — a re-install re-attempts the export"
                                log "rc DDEV_EXPORTED stamp append FAILED"
                            fi
                        else
                            # Missing OR unreadable — both must not append
                            # blind (#902 a A9 unified the shape with the
                            # OPENCODE_MAJOR gate: the degradation is named).
                            ui_warn "could not probe install.conf for the DDEV_EXPORTED stamp (grep rc=$_ddev_stamp_rc) — stamp left unchanged"
                            log "rc DDEV_EXPORTED stamp probe FAILED (grep rc=$_ddev_stamp_rc)"
                        fi
                        log "ddev databases exported: ok=$DD_MIG_OK fail=0 dir=$DD_MIG_DUMP_DIR"
                    else
                        # Old production projects sometimes no longer start — their
                        # DBs would be unreachable after the handover. All OTHER
                        # projects were still exported (the loop continues on
                        # failure); now the user decides: fix first (abort — the
                        # handover has not run, the dev side still works) or accept.
                        ui_warn "these projects could NOT be exported (no database dump):"
                        # Registry-derived names at a root-terminal display
                        # (#824 D5, the #642 a S1 class): the export name gate
                        # refuses only slash/dash shapes, escape bytes pass —
                        # scrub like the export summary's outside-warning list
                        # (ddev-migrate.sh, the #642 b S2 run-collapsing
                        # idiom). This is the FIRST expression of
                        # _ddev_migrate_show only (R-a8): the helper's
                        # backslash-collapse leg exists for echo-rendered rows
                        # re-interpreting `\033` sequences — this pipeline
                        # renders through sed, which emits the bytes verbatim,
                        # so there is nothing for an echo variant to
                        # re-materialize. The multi-line list form of the
                        # helper's idiom. NO tr LF leg here (the #943 model
                        # leg, corrected mechanism per the #1075 pr-1 wave):
                        # the pr-01078 ledger line named an "LF leg" gap, but
                        # an LF cannot ride INSIDE an entry — the registry
                        # awk, the manifest writer (`printf '%s\n'` splits an
                        # LF-bearing field into two manifest lines at write
                        # time) and the re-seed (grep|cut, line-based) all
                        # treat 0x0A as the record separator; a stream-wide
                        # tr would merge the whole list into one row. The
                        # model discipline this pipeline WAS missing is
                        # collapse-not-delete: `DD_MIG_FAIL` counts every
                        # `^FAIL|` line (ddev-migrate.sh, grep -c) — the old
                        # `/^$/d` arm silently dropped an empty-f2 entry
                        # (hostile `FAIL||x|` or writer regression), hiding a
                        # row the announced count promised. The empty entry
                        # now renders as the collapsed `?` row; the guard
                        # keeps the empty-LIST case silent — its realistic
                        # route is a hostile all-empty manifest (a legit
                        # FAIL>0 always leaves at least a counted line);
                        # a writer regression emitting ONLY empty-f2 lines
                        # would silence the render too — recorded
                        # residual. Residual
                        # (render-side unfixable): a trailing empty entry is
                        # eaten by the command substitution's trailing-LF
                        # strip — the row count can still exceed the list by
                        # one.
                        if [ -n "${DD_MIG_FAILLIST:-}" ]; then
                            printf '%s\n' "$DD_MIG_FAILLIST" |
                                LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/^$/?/' -e 's/^/     /'
                        fi
                        ui_detail "once the install continues, their databases are only reachable via"
                        ui_detail "the old daemon — a later dev-side export is impossible (handover)."
                        if [ "$INTERACTIVE" = true ]; then
                            # Convention: agent/conventions.md — default "n":
                            # continuing is the destructive choice here.
                            if ! ui_confirm "Continue the install anyway?""\
 (the listed databases become unreachable)" "n"; then
                                ui_info "Aborted — the .ddev handover did NOT run, your dev-side ddev still works."
                                ui_detail "fix the failed projects (ddev start <name> as $DEFAULT_USER),""\
 then re-run install.sh"
                                ui_detail "dumps already written stay in $DD_MIG_DUMP_DIR"
                                log "install aborted: $DD_MIG_FAIL ddev export(s) failed (user decision) — no handover ran"
                                exit 1
                            fi
                        else
                            ui_warn "continuing (--yes): the listed databases become unreachable"
                        fi
                        log "ddev databases exported: ok=$DD_MIG_OK fail=$DD_MIG_FAIL""\
 dir=$DD_MIG_DUMP_DIR (failures accepted)"
                    fi
                elif [ -n "${DD_MIG_DUMP_DIR:-}" ]; then
                    # dump dir exists but no counts: the export refused
                    # (tamper guard) or died before accounting — the old
                    # code fell back to stale manifest numbers here.
                    ui_warn "ddev database export did not complete — see the REFUSED/failed messages above"
                    ui_detail "fix the cause and re-run install.sh: the export resumes the dump directory"
                    log "ddev export incomplete: no counts returned for $DD_MIG_DUMP_DIR"
                else
                    ui_warn "ddev database export produced no dumps — import manually later if needed"
                    ui_detail "retry after install: sudo /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate""\
 export $DEFAULT_USER $PROJECTS_ROOTS"
                    log "ddev database export produced no dumps"
                fi
            else
                ui_detail "declined — the dev databases become unreachable with the old daemon"
                ui_detail "export manually BEFORE using ddev again:"
                ui_detail "  sudo /usr/local/lib/opencode-permissions-kit/bin/ddev-migrate""\
 export $DEFAULT_USER $PROJECTS_ROOTS"
                log "ddev database export declined (advanced prompt)"
            fi
        fi
    fi
    # Carry a pre-existing stamp over the install.conf rewrite in Step 2 —
    # without this, every second re-install would re-attempt (and fail) the
    # dev-side export. Three-way stamp gate (#902 sweep, the D5 twin): the
    # probe's rc is captured, the append is observed.
    _ddev_carry_rc=0
    grep -q '^DDEV_EXPORTED=' /etc/opencode-permissions-kit/install.conf 2>/dev/null || _ddev_carry_rc=$?
    if [ "$DDEV_EXPORTED_PRE" = "1" ] &&
        [ -f /etc/opencode-permissions-kit/install.conf ] &&
        [ "$_ddev_carry_rc" -eq 1 ]; then
        if echo "DDEV_EXPORTED=1" | sudo tee -a /etc/opencode-permissions-kit/install.conf >/dev/null; then
            log "DDEV_EXPORTED=1 carried into install.conf"
        else
            ui_warn "could not carry DDEV_EXPORTED=1 into install.conf — a re-install re-attempts the export"
            log "rc DDEV_EXPORTED stamp append FAILED"
        fi
    elif [ "$DDEV_EXPORTED_PRE" = "1" ] && [ "$_ddev_carry_rc" -ge 2 ]; then
        # Missing OR unreadable — named either way (#902 a A9 unified the
        # shape; PRE=1 stays the arm's precondition, #902 a A3).
        ui_warn "could not probe install.conf for the DDEV_EXPORTED stamp (grep rc=$_ddev_carry_rc) — stamp left unchanged"
        log "rc DDEV_EXPORTED stamp probe FAILED (grep rc=$_ddev_carry_rc)"
    fi
}

# --- deploy-phase helper (extracted for unit pinning, #346 wave 3) -------------

# normalize-agents-forms (0.0.44a V1): the semantics inside
# _opk_migrate_one compare the LETTER (`[ "$_opk_ag" = m ]`), the
# flag takes WORDS — the 0.0.43a dispatch fix accepted the words
# but never translated them back, so `--migrate-agents move`
# silently degraded to a copy. Normalize once, before any
# consumer; the dispatch in do_deploy_phase keeps both forms as belt.
install_agents_form_normalize() {
    case "$_opk_ag" in
        m | move) _opk_ag=m ;;
        c | copy) _opk_ag=c ;;
        s | skip) _opk_ag=s ;;
    esac
}

# install_deploy_library (#482 F44, the #376 B5 update twin
# update_redeploy_library): lib_deploy is atomic PER ENTRY only — a
# failed or interrupted deploy over an EXISTING install (re-install)
# leaves a mixed old/new library set behind, previously healed solely
# by re-running (the exact gap #376 closed on the update side). Back
# the deployed tree up into the run's durable BACKUP_DIR (created in
# do_plan_phase) first; a backup that cannot be produced aborts BEFORE
# anything is touched (fail-closed, the update twin's pre-deploy
# doctrine). On a FAILED deploy the mixed tree is moved aside (kept
# for inspection, no rm -rf of a live path) and the pre-install tree
# restored. A fresh install has no previous tree — that arm aborts
# loud too; the partial new tree stays but is inert (the wrapper/cli
# symlinks are only created after this call).
install_deploy_library() {
    # Display twin (#1076 pr 2 — the menu-row class comment; A4, echo-side):
    # $LIBDIR is kit-computed (the deployed library root). Hoisted: both
    # render arms below (the backup refusal and the paste-duty restore row)
    # are exclusive, the first arm exits.
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
    if [ -d "$LIBDIR" ] && ! cp -a "$LIBDIR" "$BACKUP_DIR/lib"; then
        ui_error "cannot back up the existing library tree ($_lib_disp) — install aborted,""\
 the library was left unchanged; earlier install steps have already applied changes"
        exit 1
    fi
    if ! lib_deploy "$SCRIPT_DIR" "$LIBDIR"; then
        if [ -d "$BACKUP_DIR/lib" ]; then
            _ilb_failed="$BACKUP_DIR/lib-failed.$$"
            # Generated-name pre-gate (issue #1038): a directory planted
            # at the predictable lib-failed.$$ name absorbs the mv —
            # rename(2) nests the tree INSIDE it and returns 0, the run
            # would claim the mixed state was moved aside. [ -d ] refuses
            # exactly that case (a file at the name already fails the mv
            # rc 1, the else arm below); the trip lands in the manual-
            # restore arm with the pre-install backup named.
            if [ ! -d "$_ilb_failed" ] &&
                mv "$LIBDIR" "$_ilb_failed" 2>/dev/null &&
                cp -a "$BACKUP_DIR/lib" "$LIBDIR"; then
                ui_warn "library deploy FAILED — previous library tree restored"
                # Display twin (#1076 pr 2 — the _lib_disp class comment;
                # A4): the generated name is kit-computed ($_ilb_failed =
                # $BACKUP_DIR + /lib-failed.$$); per-site twin.
                _ilb_disp="$(printf '%s' "$_ilb_failed" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_detail "the mixed tree is kept for inspection: $_ilb_disp"
                log "lib_deploy failed; library tree restored from $BACKUP_DIR/lib (mixed state: $_ilb_failed)"
            else
                ui_warn "library deploy FAILED and the automatic restore did not complete"
                # Display twin (#1076 pr 2 — the menu-row class comment; A4):
                # paste-duty restore rows (the cp line) — no fallback, a tr
                # failure dies loud under set -e (b-S1 accepted). $_lib_disp
                # is the function-top hoist.
                _backup_dir_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_warn "the pre-install tree is recoverable at $_backup_dir_disp/lib — restore manually:"
                ui_warn "  sudo cp -a $_backup_dir_disp/lib/. $_lib_disp/"
                log "lib_deploy failed; AUTOMATIC RESTORE INCOMPLETE, manual material: $BACKUP_DIR/lib"
            fi
        else
            ui_warn "library deploy FAILED — no previous install existed (partial new tree left; re-run install.sh)"
            log "lib_deploy failed; no rollback material existed (fresh deploy)"
        fi
        ui_error "library deploy failed — install aborted"
        exit 1
    fi

    # --- old-layout cleanup (the update twin's post-deploy prune, #881 WO-1) ---
    # Remove the union of pre-0.0.29 deployed paths after the new layout is
    # in place — the install side previously never pruned, so a re-install
    # over an old lineage kept the retired top-level ddev-as-opencode.sh
    # and the legacy rc line's [ -f ] guard stayed TRUE. Idempotent rm -f,
    # the same list update_redeploy_library removes after its deploy.
    for _opk_old in \
        "$LIBDIR/wrapper" "$LIBDIR/kit" "$LIBDIR/jsonc-parser.py" \
        "$LIBDIR/bin/socket-check.sh" "$LIBDIR/bin/cwd-check.sh" \
        "$LIBDIR/log.sh" "$LIBDIR/ui.sh" "$LIBDIR/shell-warn.sh" \
        "$LIBDIR/setup-container-backend.sh" "$LIBDIR/ddev-as-opencode.sh" \
        "$LIBDIR/ddev-handover.sh" "$LIBDIR/ddev-migrate.sh" \
        "$LIBDIR/ddev-hosts.sh" "$LIBDIR/fs-baseline.sh" \
        "$LIBDIR/config.sh" "$LIBDIR/update.sh" "$LIBDIR/status.sh" "$LIBDIR/uninstall.sh" \
        "$LIBDIR/sudoers.template" "$LIBDIR/opencode.jsonc" "$LIBDIR/opencode-deny-all.jsonc" \
        "$LIBDIR/migrate-denies.sh"; do
        # A dangling symlink fails [ -e ] (follows links) and a failed rm
        # must not pass silently — a retired path that survives is exactly
        # the state this prune exists to eliminate (pr-891 a F1).
        # Same failure discipline as the update twin's prune (0.0.29
        # streamline): a dangling symlink fails [ -e ], a failed rm must
        # warn. Display twin (#1076 pr 2 — the update-core twin's comment
        # applies verbatim: the retired-path literals derive from $LIBDIR;
        # per-iteration twin, A4).
        _opk_old_disp="$(printf '%s' "$_opk_old" | tr -c 'A-Za-z0-9_./-' '?')"
        if [ -e "$_opk_old" ] || [ -L "$_opk_old" ]; then
            if sudo rm -f "$_opk_old" 2>/dev/null; then
                ui_detail "removed old file: $_opk_old_disp"
            else
                ui_warn "could not remove old file: $_opk_old_disp — remove it yourself"
                log "old-layout prune FAILED for $_opk_old"
            fi
        fi
    done
    # Every loop-body path ends rc 0 now (probe-false skip, rm-failure
    # warn arm, success row) — the trailing return 0 stays as cheap
    # defense tying the function to rc 0 on a successful deploy
    # regardless (pr-891 b G1).
    return 0
}

# === Phase 3: deploy (Step 5 .. Step 9) =========================================
# Group baseline + ddev handover + git safe.directory, opencode binary +
# wrapper + shell hooks, library/sudoers/browser-bridge deploy, agent
# home + resource migrations + configs (default-user deny-all, TUI),
# stale-runtime cleanup. Moved verbatim except the agents-form normalize
# helper above — see phase 1.

# Pickup-source gate (issue #965 S2, the maintainer decision's primary
# leg): BEFORE copy_binary_atomic, every dev-home pickup candidate is
# classification- and ownership-checked. A whole-home row's persisted
# baseline keeps the developer home agent-writable (pre-#1210
# registrations; refused/skipped since #1210) — and the fs-baseline
# g+rw sweep runs in Step 5, BEFORE this Step-6 pickup, so the plant
# window extends into the install run itself. A planted source would
# land in SYSTEM_BIN, where every root-run --version probe
# (install-core here, update-core on every later update) executes it.
# TWO refusals plus the content arm, all loud, all SKIP the candidate
# (the #960 theme-arm policy — a planted link is user structure, never
# copied through):
#   - a symlink anywhere in the chain below the developer home
#     (dev_home_sane walk, final component included; the gate being
#     unavailable refuses too — fail-closed, the theme-arm shape),
#   - a dev-home source whose owner is not the developer user (a NEW
#     agent-planted file is foreign-owned; the official installer
#     leaves the binary owned by the developer),
#   - an agent-writable or agent-owned source (#1166, the update twin's content arm):
#     write bits on the file, or on a chain directory without the
#     sticky bit — and every chain DIRECTORY must be root- or
#     dev-owned (round b E1/E2: its owner controls entry replacement
#     in it whatever the mode bits; owner-w-only shapes refuse).
#     A content swap of the developer's OWN binary under
#     the whole-home g+rw baseline keeps the owner while the agent
#     chooses the bytes — and the copied bytes are what the post-deploy
#     root-run probes of $SYSTEM_BIN then execute. Sticky chain dirs
#     pass only when ROOT- or DEV-owned (round a A2: the kernel lets
#     the DIRECTORY owner replace entries in its sticky dir, man 2
#     rename — an agent-owned sticky relay dir refuses).
# COVERAGE BOUNDARY (#1166 rewrite of the #1007 a/b B1 statement): the
# old boundary accepted the whole-home content swap as the residual
# the path-sane warning discloses — that shape is a gate case now, in
# home and out: the content arm refuses exactly it (the sticky
# carve-out above excepted, and only for root/dev-owned sticky dirs).
# The scan-then-act window between gate and the privileged copy is
# closed by the loop's immediate re-checks (#1007 a B2, all three
# copy sites) — this side never had the probe leg the update twin
# carries; the re-checks run the same function. No digest check
# exists — 2.x
# resolves latest at runtime, a pinned digest would pin the version
# (the update-core trust-model note). The pickup loop RE-CHECKS the source
# immediately before each privileged copy (#1007 a B2 — the menu latency
# re-opens the whole-home window; the re-check narrows it to the copy
# itself; the comment block's coverage statement covers those re-checks
# verbatim: they run the same function).
# Candidates OUTSIDE the developer home: /root/.opencode and the system
# paths (/usr/local/bin, /usr/bin) are root-owned territory the agent
# cannot write — the walk passes them through and the ownership check is
# dev-home-scoped. (#1007 a A2's argv concern is the UPDATE twin's;
# update_binary_source_sane scopes EVERY source below.)
# The gate runs BEFORE the prompt, so a planted source is never even
# offered; on a re-install it keeps a re-planted dev-home binary from
# overwriting the already-secured SYSTEM_BIN (the loop runs
# unconditionally after the reuse arm). File-level (was nested in
# do_deploy_phase): the plan-phase inventory preview calls the SAME
# gate, so the preview can never announce a source the deploy refuses
# (#1007 a C1).
pickup_source_sane() {
    _pss_loc="$1"
    # The refusal rows below name the candidate through the SANITIZED
    # display copy (#1073, the #921 path-allowlist twin idiom):
    # _pss_loc derives from $DEV_HOME, the un-gated getent home, and
    # dev_home_sane is a containment/symlink walk with no charset gate
    # — a hand-edited passwd home with control bytes must not ride the
    # gate-refusal rows raw (transcript-forgery class). Every byte
    # outside the path allowlist becomes '?'; the raw candidate stays
    # every operand (the walk, the case gate, the stat probe).
    _pss_loc_disp="$(printf '%s' "$_pss_loc" | tr -c 'A-Za-z0-9_./-' '?')"
    if ! command -v dev_home_sane >/dev/null 2>&1 ||
        ! dev_home_sane "$DEV_HOME" "$_pss_loc"; then
        ui_warn "skip $_pss_loc_disp — a symlink in the chain to it (user-managed), or the""\
 home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update);""\
 not picking up an agent-replaceable binary source"
        log "binary pickup skipped (link in the chain or gate unavailable): $_pss_loc_disp"
        return 1
    fi
    # Issue #1180: a non-regular leaf is not a binary. A planted FIFO
    # passes the [ -x ] candidate gate and every stat arm below (mode
    # and uid are file-type-blind) and the privileged copy then blocks
    # on the pipe forever — a standing plant needs no race timing at
    # all. Classify the leaf type in the same breath as the walk's
    # verdict, before any later arm dereferences the path: a FIFO is
    # refused whatever owns it. Leaf LINKS need no leg here — the walk
    # above refuses every in-home link, and an out-of-home leaf link
    # (distro/alternatives spellings of the system candidates) is
    # root-managed: the walker passes it unwalked by contract and its
    # target is not agent-replaceable either way.
    if ! [ -f "$_pss_loc" ]; then
        ui_warn "skip $_pss_loc_disp — the source is not a regular file (a planted FIFO or""\
 other special file passes [ -x ] and the stat arms, and the copy would block on it)""\
 — the official installer fetch is the trusted source"
        log "binary pickup skipped (non-regular leaf): $_pss_loc_disp"
        return 1
    fi
    case "$_pss_loc" in
        "$DEV_HOME"/*)
            _pss_dev_uid="$(id -u "$DEFAULT_USER" 2>/dev/null || true)"
            if [ -z "$_pss_dev_uid" ]; then
                # The unresolvable-identity edge fires BEFORE the
                # comparison arm (the update twin's split): the
                # not-owned row must not assert a comparison that did
                # not run.
                ui_warn "skip $_pss_loc_disp — the developer user ($DEFAULT_USER) could not""\
 be resolved, so the ownership checks cannot run — the official installer""\
 fetch is the trusted source"
                log "binary pickup skipped (developer identity unresolvable: $DEFAULT_USER): $_pss_loc_disp"
                return 1
            fi
            _pss_src_uid="$(stat -c %u "$_pss_loc" 2>/dev/null || true)"
            if [ -z "$_pss_src_uid" ] || [ "$_pss_src_uid" != "$_pss_dev_uid" ]; then
                ui_warn "skip $_pss_loc_disp — not owned by the developer user ($DEFAULT_USER):""\
 a foreign-owned binary in the developer home is a plant; install opencode manually""\
 as $DEFAULT_USER and re-run"
                log "binary pickup skipped (foreign owner $_pss_src_uid, expected $_pss_dev_uid): $_pss_loc_disp"
                return 1
            fi
            ;;
    esac
    # Content arm (#1166; round b E1/E2, the update twin's content
    # arm — the twin's comment in update-core.sh carries the full walk
    # semantics): a chain DIRECTORY not owned by root or the developer
    # user (its owner controls entry replacement in it whatever the
    # mode bits), and write bits on the file or on a chain dir without
    # sticky (sticky root/dev-owned dirs — /tmp — stay passable),
    # mean the agent chooses the bytes whatever the file's owner — the
    # whole-home g+rw baseline produces exactly that shape for the
    # developer's own binary. The walk stats every chain component
    # from / (a relative operand anchored at $PWD first), one merged
    # mode+uid stat per component, an unstatable component
    # refuses fail-closed, and with an access ACL present the
    # group-class mode bits ARE the ACL mask (the bit check sees
    # ACL-granted group write too).
    _pss_path="$_pss_loc"
    case "$_pss_path" in
        /*) ;;
        *) _pss_path="$PWD/$_pss_path" ;;
    esac
    _pss_cur=""
    _pss_rest="${_pss_path#/}"
    while [ -n "$_pss_rest" ]; do
        _pss_leaf=0
        case "$_pss_rest" in
            */*)
                _pss_seg="${_pss_rest%%/*}"
                _pss_rest="${_pss_rest#*/}"
                ;;
            *)
                _pss_seg="$_pss_rest"
                _pss_rest=""
                _pss_leaf=1
                ;;
        esac
        # a doubled slash's empty segment: the prefix stat below
        # already inspected the same inode — skip it, never refuse on it.
        [ -n "$_pss_seg" ] || continue
        _pss_cur="$_pss_cur/$_pss_seg"
        _pss_mu="$(stat -c '%a %u' "$_pss_cur" 2>/dev/null || true)"
        if [ -z "$_pss_mu" ]; then
            ui_warn "skip $_pss_loc_disp — a component in its chain could not be inspected""\
 — not picking up an uninspectable binary source"
            log "binary pickup skipped (chain stat failed at $_pss_cur): $_pss_loc_disp"
            return 1
        fi
        _pss_mode="${_pss_mu%% *}"
        if [ "$_pss_leaf" -eq 0 ]; then
            # Chain-dir ownership rule (round b E1/E2, the update
            # twin's wording): every chain dir must be root- or
            # dev-owned — its owner controls entry replacement in it
            # WHATEVER the mode bits (the kernel's rename/unlink rule
            # grants the file owner, the DIRECTORY owner, and root).
            # The round-a sticky-scoped rule missed owner-w-only
            # shapes (1700/0700) — probed in round b. _pss_dev_uid is
            # set only for in-home candidates — resolve lazily for the
            # out-of-home shape, refuse fail-closed when neither uid
            # resolves.
            _pss_cuid="${_pss_mu##* }"
            _pss_devuid2="${_pss_dev_uid:-$(id -u "$DEFAULT_USER" 2>/dev/null || true)}"
            if [ -z "$_pss_devuid2" ]; then
                # Out-of-home candidates skip the in-home ownership arm,
                # so the lazy resolution above is the FIRST identity
                # read here (the update twin refuses at its leaf arm
                # before the walk): the identity edge fires before the
                # comparison so the not-owned row never asserts a
                # comparison that did not run (fail-closed unchanged).
                ui_warn "skip $_pss_loc_disp — the developer user ($DEFAULT_USER) could not""\
 be resolved, so the ownership checks cannot run — the official installer""\
 fetch is the trusted source"
                log "binary pickup skipped (developer identity unresolvable: $DEFAULT_USER): $_pss_loc_disp"
                return 1
            fi
            if [ "$_pss_cuid" != "0" ] && [ "$_pss_cuid" != "$_pss_devuid2" ]; then
                ui_warn "skip $_pss_loc_disp — a directory in its chain is not""\
 owned by you or root: its owner can replace entries in it, whatever the mode bits""\
 — the official installer fetch is the trusted source"
                log "binary pickup skipped (chain dir owner uid ${_pss_cuid:-unresolved},""\
 expected ${_pss_devuid2:-unresolved} or 0): $_pss_loc_disp"
                return 1
            fi
        fi
        if [ $((0$_pss_mode & 0022)) -ne 0 ] &&
            { [ "$_pss_leaf" -eq 1 ] || [ $((0$_pss_mode & 01000)) -eq 0 ]; }; then
            ui_warn "skip $_pss_loc_disp — the file or a chain directory is group- or""\
 world-writable: content the agent can rewrite is agent-chosen, whatever the owner""\
 — the official installer fetch is the trusted source"
            log "binary pickup skipped (agent-writable source, mode $_pss_mode at $_pss_cur): $_pss_loc_disp"
            return 1
        fi
    done
    return 0
}

do_deploy_phase() {
    # === Step 5: Filesystem (group baseline) ===

    if [ -n "$PROJECTS_ROOTS" ]; then
        ui_section "Filesystem (group baseline)"
        ans=$(_yes_no_backup_menu "Apply group-$_oc_grp_disp, setgid, and default ACLs to project roots?""\
 (changes metadata on ALL files)")
        case "$ans" in
            n) ui_detail "skipping filesystem setup." ;;
            b)
                # shellcheck disable=SC2086  # word splitting intended (root list)
                ui_detail "reading current ACLs with getfacl -R (large trees: this can take minutes) ..."
                # pr-00263 a F8: success line observes the copy (sweep twin
                # of the project-roots site above).
                if getfacl -R $PROJECTS_ROOTS 2>/dev/null >"$BACKUP_DIR/getfacl-R-projects.txt"; then
                    echo "Backup saved."
                else
                    echo "  warn     ACL backup FAILED (getfacl absent or errored) — no ACL recovery material" >&2
                    log "getfacl interactive backup FAILED"
                fi
                ;;
            y) ;;
        esac
        if [ "$ans" != "n" ]; then
            for root in $PROJECTS_ROOTS; do
                # Symlinked root gate (issue #245): the writer refuses
                # links, this is the scan->act recheck (L5) — the
                # baseline passes would silently no-op on a link
                # (measured, issue #245) while this loop prints its
                # success line right below. Before [ -d ] on purpose
                # (review a S3): a dangling link is a symlink first,
                # [ -d ] would swallow it silently.
                if [ -L "$root" ]; then
                    ui_warn "skip $root (symlink — register the target directory instead)"
                    continue
                fi
                [ -d "$root" ] || continue
                # Group baseline via the shared helper: chgrp + setgid +
                # group rw + default ACLs, .git included (issue #17), with a
                # live per-pass progress counter (issue #14 — large trees
                # used to run minutes in silence). The agent user enables
                # the exact per-ancestor traversal probe (roots under a
                # 0750 developer home — see fs_ensure_traversable).
                fs_baseline_root "$root" "$OPENCODE_GROUP" "$OPENCODE_USER"
                ui_success "$root — group + setgid + default ACLs applied"
            done
        fi
        # .ddev + settings-dir handover (ddev always runs as $OPENCODE_USER):
        # ddev chmods .ddev and the app-type's settings directories
        # unconditionally, and chmod is owner-only — they must belong to the
        # opencode user or `ddev start` fails with "operation not permitted"
        # (e.g. "chmod .../config/system"). Searched at ANY depth under each
        # root (a root is often a parent of several projects). Idempotent;
        # .git dirs are never chowned — they stay developer-owned (the group
        # baseline above makes them group-accessible). With the dev-owned
        # mode on (DDEV_DEV_OWNED, see internal/records/ddev-dev-owned-projects.md)
        # the scan instead flags the project and keeps settings dirs + root
        # developer-owned. Advanced mode decides here (Standard/--yes already
        # did, --ddev-settings forces).
        if [ "$DDEV_SETTINGS_GIVEN" != true ] && [ "$INTERACTIVE" = true ] && [ "$MODE" = "advanced" ]; then
            _ds=$(ui_menu "ddev settings management? (dev-owned projects)" "dev-owned" \
                "dev-owned|kit disables it — settings files stay yours, permanent 2775 (recommended)" \
                "ddev|ddev keeps writing CMS settings (handover model)")
            [ "$_ds" = "ddev" ] && DDEV_DEV_OWNED=false
        fi
        for root in $PROJECTS_ROOTS; do
            # Symlinked root gate (review a X1, issue #245): the sibling
            # baseline loop above got its gate first — this loop writes
            # the handover stamp and the "applied" audit line for the
            # SAME root and must refuse it identically. Reachable with
            # no writer check at all: preset-menu selections enter
            # PROJECTS_ROOTS by [ -d ] only, project_path_sane never
            # runs for them. Before [ -d ] for the same S3 reason as
            # the baseline loop (dangling link = symlink first).
            if [ -L "$root" ]; then
                ui_warn "skip $root (symlink — register the target directory instead)"
                continue
            fi
            [ -d "$root" ] || continue
            ddev_handover_root "$root" "$OPENCODE_USER" "$OPENCODE_GROUP" "$DEFAULT_USER"
            log "ddev handover ran under $root (stamp only on a completed pass)"
        done
    fi

    # git refuses to work in repositories owned by someone else ("detected
    # dubious ownership") — every project root here IS developer-owned, so the
    # agent's git needs the global exception (issue #17). Idempotent: the get
    # guard prevents duplicate entries on re-install.
    # -C / (issue #116): sudo keeps the invoking user's CWD — run from an
    # unreadable home (the developer's, mode 750), git >= 2.55 dies with
    # "fatal: error reading '<cwd>/.git'" before touching the global config.
    # chdir to / first; --global ignores the worktree anyway.
    # The audit line must match reality (#211 a F4, update.sh twin): a
    # failed --add used to print nothing while the log claimed "ensured".
    if command -v git >/dev/null 2>&1; then
        # #1264: the get/add legs read and write the AGENT's global
        # config — a standing non-regular carrier at either global-scope
        # location (a FIFO planted in the agent home) hung the root run
        # on the git open. The both-regular gate refuses loud before
        # anything runs; a symlink to a regular file passes and is read
        # through (the accepted pre-existing shape). No agent home (a
        # user the getent cannot resolve) keeps the existing flow: the
        # sudo legs below fail loud on their own (the could-not-set
        # warn arm names it).
        # #1264 disposition: the gate is a standing-non-regular
        # refusal, not an atomicity claim — the regular→FIFO swap in
        # the gate→open window stays accepted (hang-only, no steering,
        # no escalation; the agent's own home), the swap-race class the
        # #1180 markers name.
        _oc_sd_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
        if [ -n "$_oc_sd_home" ] &&
            { { [ -e "$_oc_sd_home/.gitconfig" ] && [ ! -f "$_oc_sd_home/.gitconfig" ]; } ||
                { [ -e "$_oc_sd_home/.config/git/config" ] &&
                    [ ! -f "$_oc_sd_home/.config/git/config" ]; }; }; then
            _oc_sd_home_disp="$(printf '%s' "$_oc_sd_home" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "an agent gitconfig location is not a regular file ($_oc_sd_home_disp)""\
 — safe.directory not ensured (agent git may fail with 'dubious ownership')"
            log "git safe.directory NOT ensured for $OPENCODE_USER (non-regular global-scope file)"
        elif sudo -u "$OPENCODE_USER" -H git -C / config --global --get-all safe.directory \
            2>/dev/null | grep -qFx '*'; then
            log "git safe.directory ensured for $OPENCODE_USER (already set)"
        elif sudo -u "$OPENCODE_USER" -H git -C / config --global --add safe.directory '*'; then
            ui_success "git safe.directory '*' set for $OPENCODE_USER (agent git access)"
            log "git safe.directory ensured for $OPENCODE_USER"
        else
            ui_warn "could not set git safe.directory '*' for $OPENCODE_USER — agent git may fail""\
 with 'dubious ownership' (git config --global --add failed)"
            log "git safe.directory NOT ensured for $OPENCODE_USER (git config --add failed)"
        fi
    fi

    # 0.0.49b C1: atomic umask deploy — a plain in-place cp killed
    # mid-write leaves a truncated profile with intact mode bits,
    # sourced at every login (the #163 class on a protection layer).
    # Same shape as the lib deploys (0.0.49a W2): sibling temp in the
    # target dir, mode 644 before the mv (every user's shell must be
    # able to read the profile).
    copy_file_atomic "$SCRIPT_DIR/etc/umask.sh" \
        /etc/profile.d/opencode-permissions-kit-umask.sh 644 ||
        {
            echo "error: umask profile deploy failed" >&2
            exit 1
        }
    log "umask profile installed: /etc/profile.d/opencode-permissions-kit-umask.sh"

    # === Step 6: opencode binary ===

    ui_section "opencode binary + wrapper"

    SYSTEM_BIN="/usr/local/lib/opencode-permissions-kit/bin/opencode"
    # root:$BINARY_GROUP mode 750 (applied by the shared secure_binary
    # helper, sh/secure-binary.sh): lets the opencode user (a group member)
    # run the binary and keeps unrelated users out. It is NOT a
    # developer-side bypass guard: the developer is in the sharing group
    # too and CAN exec this path directly — the soft layer (deny-all
    # config + red theme + warnings) is what deters that, per the kit's
    # declared model.
    BINARY_GROUP="$(id -gn "$OPENCODE_USER" 2>/dev/null || echo "$OPENCODE_USER")"
    # The wrapper warns about a self-installed binary shadowing it from
    # ~/.opencode/bin. Once our secured copy exists, remove the user-local
    # original (backed up first) so the first wrapper run is warning-free.
    remove_shadow_binary() {
        case "$1" in
            */.opencode/bin/opencode) ;;
            *) return 0 ;; # never touch /usr/bin, /usr/local/bin, ...
        esac
        [ -e "$1" ] || return 0
        # pr-00263 a F6 (class sweep): the removal claim names the backup —
        # a failed copy must not be announced as one.
        # Render strip (#1075 Tier A, the pr-01079 ledger line): the
        # pickup candidate $1 — the dev-home routes are agent-renameable
        # path derivations (the /root-constant route passes the strip
        # byte-identical) — the transcript row shows the sanitized
        # copy; the raw path stays every operand (cp, rm, log).
        _rsb_disp="$(printf '%s' "$1" | tr -c 'A-Za-z0-9_./-' '?')"
        # Display twin (#1076 pr 2 — the menu-row class comment; A4,
        # echo-side): the backup operand is the same kit-computed
        # BACKUP_DIR value the announcement rows carry; per-site twin
        # (assignment drift).
        _backup_dir_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
        if cp "$1" "$BACKUP_DIR/opencode-binary" 2>/dev/null; then
            # The rm's rc rides the rows (#1254): a failed removal
            # (immutable bit, read-only mount) used to abort the install
            # silently mid-flight (set -eu) — after the backup. The backup
            # stands, the shadow stays and the wrapper keeps naming it:
            # warn and continue, never the removal claim.
            if sudo rm -f "$1"; then
                echo "Removed user-local copy: $_rsb_disp (backup: $_backup_dir_disp/opencode-binary)"
                log "user-local opencode binary removed: $1 (backed up to $BACKUP_DIR/opencode-binary)"
            else
                printf '%s\n' "  warn     could not remove the user-local copy: $_rsb_disp — kept in place""\
 (backup: $_backup_dir_disp/opencode-binary)" >&2
                log "user-local opencode binary removal FAILED: $1 kept in place (backup: $BACKUP_DIR/opencode-binary)"
            fi
        else
            _bk_fail "opencode-binary (kept in place)"
        fi
    }
    opencode_found=false
    # #1007 a C1: set when the gate refused at least one existing candidate —
    # the "not found" prompt below must not claim a source was never there.
    _oc_pickup_refused=false

    # Re-install over an existing kit: the secured binary is already in place.
    # Reuse it — do NOT re-run the official installer (its `opencode --version`
    # probe reaches the real binary through the wrapper now and reports
    # "already installed", skipping the download, which would abort here).
    if [ -x "$SYSTEM_BIN" ]; then
        secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"
        opencode_found=true
        # Display twin (#1076 pr 2 — the menu-row class comment; A4,
        # echo-side): SYSTEM_BIN is the kit constant (default or conf
        # BINARY_PATH). Per-site twin — the value is re-derived here, the
        # binary-arms below each carry their own.
        _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
        ui_detail "binary already secured under the kit — reusing $_sb_disp"
        log "binary reused on re-install: $SYSTEM_BIN"
    fi

    for loc in "$DEV_HOME/.opencode/bin/opencode" "/root/.opencode/bin/opencode" \
        "/usr/local/bin/opencode" "/usr/bin/opencode"; do
        # Candidate display twin, per iteration (the _un_sd_f_disp
        # shape): the prompt and copy rows below name the candidate
        # through the SANITIZED copy (#1073, the #921 path-allowlist
        # idiom) — $loc derives from $DEV_HOME, the un-gated getent
        # home, and the pickup gate checks containment/symlinks, never
        # charset, so a control-byte home that passes the gate must not
        # ride these rows raw. The raw path stays every operand (the -x
        # probe, the wrapper-symlink exclusion, the gate and its
        # re-checks, the backup cp, the copy, shadow removal).
        _oc_loc_disp="$(printf '%s' "$loc" | tr -c 'A-Za-z0-9_./-' '?')"
        # Same symlink-aware /usr/local/bin/opencode exclusion as the
        # inventory loop in do_plan_phase (issue #372 I4): the wrapper
        # symlink is never a pickup source; a real file is.
        # Chain resolution (issue #974 A5, the preview-loop twin): a
        # non-dev-home candidate whose chain ends at the kit wrapper
        # script is excluded the same way — the copy would deploy
        # wrapper-script bytes as the managed binary. Dev-home
        # candidates are closed by the pickup gate below (#965); the
        # literal exclusion stays as the pass arm for the
        # readlink-failure leg — decisive when the readlink command
        # itself fails while -x passes (a dangling wrapper name is
        # absorbed by -x first) AND for a foreign symlink at this name
        # (healthy readlink, non-kit endpoint): there the clause is the
        # only skip condition.
        _oc_loc_wrapper=0
        case "$loc" in
            "$DEV_HOME"/*) ;;
            *)
                case "$(readlink -f "$loc" 2>/dev/null || printf '%s' "$loc")" in
                    */opencode-permissions-kit/bin/opencode-as-opencode) _oc_loc_wrapper=1 ;;
                esac
                ;;
        esac
        # #965: the pickup-source gate runs BEFORE the prompt — a planted
        # (linked or foreign-owned) source is skipped loudly and never
        # offered for copy.
        if [ -x "$loc" ] && [ "$_oc_loc_wrapper" = 0 ] &&
            { [ "$loc" != "/usr/local/bin/opencode" ] || [ ! -L "$loc" ]; }; then
            if ! pickup_source_sane "$loc"; then
                _oc_pickup_refused=true
                continue
            fi
            ans=$(_yes_no_backup_menu "opencode binary found at $_oc_loc_disp. Copy to system path""\
 and secure with wrapper?")
            case "$ans" in
                y)
                    # L5 scan-then-act re-check (#1007 a B2): the gate ran
                    # BEFORE the prompt — the menu's latency re-opens the
                    # whole-home window, so the operand is re-checked
                    # IMMEDIATELY before the privileged copy. Refusal here
                    # skips to the next candidate (the gate's rows are the
                    # explanation).
                    if ! pickup_source_sane "$loc"; then
                        # The flag rides the re-check refusal too (#1007
                        # b A1): a mid-menu swap-and-refuse leaves
                        # found=false — the not-found prompt must not
                        # claim a source was never there.
                        _oc_pickup_refused=true
                        continue
                    fi
                    sudo mkdir -p "$(dirname "$SYSTEM_BIN")"
                    # Display twin (#1076 pr 2 — the menu-row class comment;
                    # A4): the copying-error row is a mixed census row
                    # (sweep find, the ledger's boundary decision 2 — the
                    # constant operand joins the already-twin'd source).
                    _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                    copy_binary_atomic "$loc" "$SYSTEM_BIN" ||
                        {
                            echo "error: copying the opencode binary $_oc_loc_disp""\
 -> $_sb_disp failed — aborting" >&2
                            log "binary copy FAILED: $_oc_loc_disp -> $SYSTEM_BIN"
                            exit 1
                        }
                    secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"
                    remove_shadow_binary "$loc"
                    opencode_found=true
                    # Display twin (#1076 pr 2 — the y-arm _sb_disp above).
                    _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                    echo "Copied to $_sb_disp."
                    log "binary copied: $_oc_loc_disp -> $SYSTEM_BIN"
                    break
                    ;;
                b)
                    # pr-00263 d W1 (the a F6 class sweep): the branch-b
                    # backup observes the copy — a failed cp degrades the
                    # announce and feeds the summary row, no false claim.
                    # #1180 disposition: b-arm binary backup — standing
                    # FIFOs never reach this arm (the pre-prompt gate
                    # refuses the candidate); the residual menu-latency
                    # swap hang is accepted (a root cp blocks on the
                    # pipe — hang-only, chain dirs content-gated).
                    if cp "$loc" "$BACKUP_DIR/opencode-binary" 2>/dev/null; then
                        _ocb_bk="Backup saved."
                    else
                        _bk_fail "opencode-binary"
                        _ocb_bk="binary backup FAILED — see Backup summary"
                    fi
                    # L5 scan-then-act re-check (#1007 a B2, the y-arm
                    # twin): immediately before the privileged copy — the
                    # backup step (a plain cp into the kit's backup dir)
                    # is no gate; the re-check is. The flag rides the
                    # refusal (#1007 b A1, the y-arm twin).
                    if ! pickup_source_sane "$loc"; then
                        _oc_pickup_refused=true
                        continue
                    fi
                    sudo mkdir -p "$(dirname "$SYSTEM_BIN")"
                    # Display twin (#1076 pr 2 — the y-arm block; A4, the
                    # mixed-row sweep find).
                    _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                    copy_binary_atomic "$loc" "$SYSTEM_BIN" ||
                        {
                            echo "error: copying the opencode binary $_oc_loc_disp""\
 -> $_sb_disp failed — aborting" >&2
                            log "binary copy FAILED: $_oc_loc_disp -> $SYSTEM_BIN"
                            exit 1
                        }
                    secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"
                    remove_shadow_binary "$loc"
                    opencode_found=true
                    _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                    echo "Copied to $_sb_disp. $_ocb_bk"
                    log "binary copied: $_oc_loc_disp -> $SYSTEM_BIN ($_ocb_bk)"
                    break
                    ;;
                n)
                    echo "Aborted."
                    exit 1
                    ;;
            esac
        fi
    done

    if [ "$opencode_found" = false ]; then
        # #1007 a C1: a refusal is not a not-found — the prompt must not
        # claim a source was never there when the gate skipped one loud.
        if [ "$_oc_pickup_refused" = true ]; then
            _oc_nf="opencode binary found but refused (see the skip rows above —""\
 link in the chain, a non-regular source, foreign owner, an unresolvable""\
 developer identity, an agent-writable source, a chain directory not owned""\
 by you or root, or the gate unavailable). Run official installer"
        else
            _oc_nf="opencode not found. Run official installer"
        fi
        if confirm "$_oc_nf (curl -fsSL https://opencode.ai/v2/install | bash)?"; then
            # Trust model (#662 S2, same disposition as update-core's
            # install_binary): this operator-consented pipe executes the
            # official upstream installer as root, digest-free — TLS +
            # the opencode.ai origin are the trust anchors, identical to
            # the model of every manual run of the same one-liner.
            # pr-00263 a F19: pipefail (set at the top) carries a curl
            # failure through the pipe — the wrapper fires on either a
            # failed fetch or a failed installer run.
            curl -fsSL https://opencode.ai/v2/install | bash ||
                {
                    echo "error: the official opencode installer failed — run it manually:" >&2
                    echo "  curl -fsSL https://opencode.ai/v2/install | bash" >&2
                    exit 1
                }
            # The v2 installer (issue #197): resolves the current 2.x
            # through the npm registry and installs into ~/.opencode/bin —
            # the same layout the v1 installer used, so the pickup paths
            # below are unchanged. When run via the one-liner (sudo bash),
            # it installs into /root/.opencode/bin. Locally it lands in
            # the user's home.
            if [ -x "/root/.opencode/bin/opencode" ]; then
                sudo mkdir -p "$(dirname "$SYSTEM_BIN")"
                # Display twin (#1076 pr 2 — the menu-row class comment; A4,
                # echo-side): SYSTEM_BIN is the kit constant; per-site twin,
                # the ledger row + its mixed siblings below.
                _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                copy_binary_atomic "/root/.opencode/bin/opencode" "$SYSTEM_BIN" ||
                    {
                        echo "error: copying the opencode binary /root/.opencode/bin/opencode -> $_sb_disp failed — aborting" >&2
                        log "binary copy FAILED: /root/.opencode/bin/opencode -> $SYSTEM_BIN"
                        exit 1
                    }
                secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"
                remove_shadow_binary "/root/.opencode/bin/opencode"
                echo "Installed to $_sb_disp."
                log "binary installed (official installer): /root/.opencode/bin/opencode -> $SYSTEM_BIN"
            elif [ -x "$DEV_HOME/.opencode/bin/opencode" ]; then
                # The transcript rows below render the SANITIZED home
                # (#1070, the #921 idiom): DEV_HOME is the raw getent
                # home, no charset gate covers it, and the probe is LIVE
                # on this arm (the [ -x ] gate above — a control-byte
                # home must literally exist and hold a working binary).
                # Every byte outside the path allowlist becomes '?'; the
                # raw home stays every operand (gates, copy, shadow
                # removal).
                _oc_dev_home_disp="$(printf '%s' "$DEV_HOME" | tr -c 'A-Za-z0-9_./-' '?')"
                # Same gate as the pickup loop above (#965): a planted
                # dev-home source is refused loud — the install cannot
                # secure what it refuses to pick up.
                if ! pickup_source_sane "$DEV_HOME/.opencode/bin/opencode"; then
                    ui_error "Installation failed. Install opencode manually and re-run."
                    exit 1
                fi
                sudo mkdir -p "$(dirname "$SYSTEM_BIN")"
                _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                copy_binary_atomic "$DEV_HOME/.opencode/bin/opencode" "$SYSTEM_BIN" ||
                    {
                        echo "error: copying the opencode binary $_oc_dev_home_disp/.opencode/bin/opencode""\
 -> $_sb_disp failed — aborting" >&2
                        log "binary copy FAILED: $_oc_dev_home_disp/.opencode/bin/opencode -> $SYSTEM_BIN"
                        exit 1
                    }
                secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"
                remove_shadow_binary "$DEV_HOME/.opencode/bin/opencode"
                echo "Installed to $_sb_disp."
                log "binary installed (official installer): $_oc_dev_home_disp/.opencode/bin/opencode -> $SYSTEM_BIN"
            else
                ui_error "Installation failed. Install opencode manually and re-run."
                exit 1
            fi
        else
            echo "Aborted. Install opencode manually and re-run install.sh."
            exit 1
        fi
    fi

    # Stamp the installed binary's major into install.conf (issue #80): the
    # wrapper gates opencode 2.x-only flags (session `--standalone`) on it.
    # Anchored like the update.sh twins (install_binary's re-stamp and
    # current_opencode_major — 0.0.44f F1): "opencode v<digits>" -> N, a
    # full-line bare digit version -> 1, anything else — an EMPTY probe
    # (wedged binary, issue #80) or noise — leaves the previous stamp
    # untouched instead of overwriting a good 2 with 1; on a fresh install
    # the key stays UNSET and the wrapper detects at runtime. NOTE: sed
    # exits 0 even without a match, so the append must be grep-gated.
    # Bounded probe: every other probe of this binary carries a timeout
    # (wrapper issue #80) — a wedged binary must not hang the installer at
    # the very last step (review 0.0.39b C5). || true inside the
    # substitution (0.0.45c C2): under bash + set -eu + pipefail the
    # timeout kill (rc 124) used to abort the installer rc 124 with ZERO
    # output — post-provisioning, a half install — instead of reaching
    # the keep-the-previous-stamp arm below (which now also covers the
    # hang case, not just an answer-with-noise probe).
    _stamp_ver=$(timeout 10 "$SYSTEM_BIN" --version 2>/dev/null | head -1 || true)
    _stamp_maj=$(printf '%s' "$_stamp_ver" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p')
    if [ -n "$_stamp_maj" ]; then
        : # "opencode v2..." — the 2.x shape
    elif printf '%s' "$_stamp_ver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
        _stamp_maj=1 # bare version line = 1.x, full-line anchored
    else
        _stamp_maj="" # unparseable/empty — keep the previous stamp
    fi
    if [ -n "$_stamp_maj" ]; then
        OPENCODE_MAJOR="$_stamp_maj"
        # Three-way stamp gate (#902 D6, the update-side D5 twin): the
        # probe's rc is captured — grep rc >= 2 must not route like a clean
        # no-match into the append arm (a DUPLICATE OPENCODE_MAJOR line),
        # and both write arms are observed (a bare failure died un-named
        # under the caller's set -eu). On any failure the key keeps its
        # previous value (stays unset on a fresh conf) and the wrapper
        # detects the major at runtime (see above).
        _stamp_probe_rc=0
        grep -q '^OPENCODE_MAJOR=' /etc/opencode-permissions-kit/install.conf 2>/dev/null || _stamp_probe_rc=$?
        if [ "$_stamp_probe_rc" -eq 0 ]; then
            if sudo sed -i --follow-symlinks \
                "s/^OPENCODE_MAJOR=.*/OPENCODE_MAJOR=$OPENCODE_MAJOR/" \
                /etc/opencode-permissions-kit/install.conf; then
                log "install.conf stamped: OPENCODE_MAJOR=$OPENCODE_MAJOR"
            else
                ui_warn "could not rewrite the OPENCODE_MAJOR stamp — the wrapper detects the major at runtime"
                log "rc OPENCODE_MAJOR stamp rewrite FAILED"
            fi
        elif [ "$_stamp_probe_rc" -eq 1 ]; then
            if echo "OPENCODE_MAJOR=$OPENCODE_MAJOR" |
                sudo tee -a /etc/opencode-permissions-kit/install.conf >/dev/null; then
                log "install.conf stamped: OPENCODE_MAJOR=$OPENCODE_MAJOR"
            else
                ui_warn "could not append the OPENCODE_MAJOR stamp — the wrapper detects the major at runtime"
                log "rc OPENCODE_MAJOR stamp append FAILED"
            fi
        else
            ui_warn "could not probe install.conf for the OPENCODE_MAJOR stamp (grep rc=$_stamp_probe_rc) — stamp left unchanged"
            log "rc OPENCODE_MAJOR stamp probe FAILED (grep rc=$_stamp_probe_rc)"
        fi
    else
        # The FILE keeps its previous value (or stays unset — the wrapper
        # detects at runtime); the in-process gate below follows the same
        # value so the 2.x TUI branch matches what the wrapper resolves.
        # Sanitized at the extraction point (the #842 class sweep's third
        # site): the stamp reaches the log line below — hand-edited
        # control bytes must not forge it.
        OPENCODE_MAJOR=$(sed -n 's/^OPENCODE_MAJOR=//p' /etc/opencode-permissions-kit/install.conf \
            2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
        OPENCODE_MAJOR="$(printf '%s' "$OPENCODE_MAJOR" | tr -c 'A-Za-z0-9_.-' '?' 2>/dev/null || true)"
        OPENCODE_MAJOR="${OPENCODE_MAJOR:-1}"
        ui_warn "opencode version probe unparseable — OPENCODE_MAJOR stamp left unchanged"
        ui_detail "if the binary hangs, fix it and re-run install.sh — an unset stamp is detected at runtime"
        log "major stamp skipped: version probe unparseable (resolved OPENCODE_MAJOR=$OPENCODE_MAJOR)"
    fi

    # Stale PATH cleanup (issue #371 A7): the opencode installer appends
    # `export PATH=".../.opencode/bin:$PATH"` lines that keep the
    # user-local binary first in every NEW shell. Only those PATH EXPORT
    # lines are removed — the old sed deleted ANY line mentioning
    # .opencode/bin (aliases, comments included). The rc files are backed
    # up before any edit WHEN THE COPY SUCCEEDS (review a S2, #424): a
    # failed backup records itself and the edit proceeds anyway — the
    # appends below are load-bearing protections (bypass warning, ddev
    # hook) and must not be skipped over a missing recovery copy; the
    # degradation is observed (warn + summary row), never silent. A
    # failed cleanup warns too (issue #371 I3).
    _rc_cleaned=0
    _rc_files=0
    _rc_skipped=0
    # #1180 disposition: rc-hook loop (install side) — the gate→read
    # windows below (each spans one sudo spawn) accept a regular→FIFO
    # swap hang: a root grep, sed, cp or tee -a on the pipe blocks, the run
    # hangs visibly, Ctrl-C recovers — no steering, no escalation, no
    # code exec. Accepted residual because the operands are home
    # children: only a whole-home row covers them, and that is refused
    # for new registrations since #1210 (path-sane.sh refuses the whole
    # home; its refusal row names .bashrc as the example and covers
    # every home child), so a current-registration agent cannot reach
    # them; the exposure left is pre-#1210 persisted whole-home
    # baselines. The #986 gates below stay the answer to the steering
    # class; the hang class is accepted here, not fixed.
    for cf in "$DEV_HOME/.bashrc" "$DEV_HOME/.zshrc" "$DEV_HOME/.profile"; do
        if [ -f "$cf" ]; then
            # Dev-side link gate (issue #986 — the #960 wave's policy
            # extended to the rc hooks' own loop): every write below is a
            # root write at a developer-home path, and a whole-home row's
            # persisted baseline keeps that home agent-shared (pre-#1210
            # registrations; later rows are refused or skipped since
            # #1210) — a planted
            # .bashrc symlink passes [ -f ] and would steer the tee -a
            # appends and the sed -i edits into an agent-chosen root-owned
            # target. A link is user structure, never written through: the
            # leaf takes the precise user-managed-link row, the chain the
            # staged-write.sh walker (fail-closed on an unavailable gate),
            # both skipping loud BEFORE the backup read and every write.
            if [ -L "$cf" ]; then
                ui_detail "existing $cf is a symlink — rc hooks NOT written (user-managed link)"
                log "rc hook writes skipped: $cf is a symlink (user-managed)"
                _rc_skipped=$((_rc_skipped + 1))
                continue
            fi
            if ! dev_home_sane "$DEV_HOME" "$cf"; then
                ui_detail "the chain to $cf contains a symlink — rc hooks NOT written (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                log "rc hook writes skipped: symlink in the chain to $cf — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                _rc_skipped=$((_rc_skipped + 1))
                continue
            fi
            _rc_files=$((_rc_files + 1))
            if sudo cp "$cf" "$BACKUP_DIR/rc-$(basename "$cf")" 2>/dev/null; then
                :
            else
                _bk_fail "rc-$(basename "$cf")"
            fi
            if sudo grep -q '^[[:space:]]*export PATH=.*[.]opencode/bin' "$cf" 2>/dev/null; then
                # --follow-symlinks keeps a link swapped in AFTER the gate
                # above edit-safe (the target is edited in place, the link
                # structure survives — no longer a documented dotfile-manager
                # follow-through: since #986 the loop refuses linked rc files
                # before any write, the flag is race-window belt) and is a
                # no-op on regular rc files (#893 WO-B; every rc-edit arm in
                # this loop carries it, conf-stamp arms swept for class
                # closure). GNU sed is required for the flag:
                # busybox/BSD seds error on it and the warn arms fail loud
                # (the update-side twins were already GNU-dependent via their
                # 0,/re/ dedupe ranges — #895 a A7).
                if sudo sed -i --follow-symlinks '\|^[[:space:]]*export PATH=.*[.]opencode/bin|d' "$cf" 2>/dev/null; then
                    _rc_cleaned=$((_rc_cleaned + 1))
                    log "stale .opencode/bin PATH export removed from $cf"
                else
                    ui_warn "could not remove a stale .opencode/bin PATH export from $cf — edit the file yourself"
                    log "rc PATH cleanup FAILED for $cf"
                fi
            fi
            # Line-anchored dedupe probe (#893 WO-A): matches the kit's bare
            # legacy export line and the guarded append spelling, never a
            # comment mentioning the PATH string.
            # Three-way probe + observed appends (#902 sweep, the update-side
            # C4/C5 twin): the probe's rc is captured — rc 1 appends (each
            # tee observed, success silent as before), rc >= 2 skips named,
            # rc 0 (an export is already present) skips silent.
            _path_probe_rc=0
            sudo grep -q \
                -e '^[[:space:]]*export PATH="/usr/local/bin:\$PATH"' \
                -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/bin/opk \] && export PATH="/usr/local/bin:\$PATH"' \
                "$cf" 2>/dev/null || _path_probe_rc=$?
            if [ "$_path_probe_rc" -eq 1 ]; then
                if echo "" | sudo tee -a "$cf" >/dev/null; then
                    log "separator line appended to $cf"
                else
                    ui_warn "could not append a separator line to $cf — edit the file yourself"
                    log "rc PATH separator append FAILED for $cf"
                fi
                # The [ -f ... ] guard keeps the line harmless after uninstall
                # (#821 U4 — the issue fold of PR #818 round a's finding; IDs
                # cited as #821 <ID> are that issue's own, unique within it),
                # the documented neighbor pattern above: once the kit library
                # is gone, a third-party /usr/local/bin/opencode must not keep
                # shadowing the developer's own binary. The dedupe probe above
                # matches BOTH spellings line-anchored (#893 WO-A), so a
                # re-install never appends a second line; installs made before
                # the guard keep their legacy unguarded line (docs-only — the
                # uninstall summary names it).
                if echo "[ -f /usr/local/lib/opencode-permissions-kit/bin/opk ] && export PATH=\"""\
/usr/local/bin:\$PATH\"  # opencode permissions kit (PATH export)" | sudo tee -a "$cf" >/dev/null; then
                    log "opk PATH export appended to $cf"
                else
                    ui_warn "could not append the opk PATH export to $cf — edit the file yourself"
                    log "rc PATH export append FAILED for $cf"
                fi
            elif [ "$_path_probe_rc" -ne 0 ]; then
                ui_warn "could not probe $cf for the opk PATH export (grep rc=$_path_probe_rc) — rc file left unchanged"
                log "rc PATH probe FAILED for $cf (grep rc=$_path_probe_rc)"
            fi
            # Legacy-spelling hygiene (#881 WO-1, the ddev-hook twin): the
            # append probe below matches only the current /sh/ spelling, so
            # a re-install over a pre-0.0.29 lineage kept the legacy
            # shell-warn line beside the fresh one (the retired top-level
            # file it points at is pruned by install_deploy_library now, so
            # the stale line is inert — removing it is text hygiene).
            if sudo grep -q \
                '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh \]' \
                "$cf" 2>/dev/null; then
                if sudo sed -i --follow-symlinks \
                    '\|^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh \]|d' \
                    "$cf" 2>/dev/null; then
                    log "legacy shell-warn hook line removed from $cf"
                else
                    ui_warn "could not remove the legacy shell-warn hook line from $cf — edit the file yourself"
                    log "rc legacy shell-warn cleanup FAILED for $cf"
                fi
            fi
            # Interactive-shell bypass warning: sources shell-warn.sh so a
            # self-installed opencode binary is reported in non-login shells
            # too. The [ -f ... ] guard keeps the line harmless after
            # uninstall. Line-anchored append probe (#893 WO-A): a comment
            # mentioning the hook path must not suppress the append — the
            # ddev probe below carries the same anchor, as do the update-side
            # twins. Narrowing cost (#895 a A4): a hand-written UNguarded
            # hook line suppresses nothing either — the kit appends its
            # guarded line beside it (duplicate sourcing; kit-written lines
            # are always guarded). Three-way probe + observed append (#902
            # sweep, the C4/C5 twin): rc 1 appends observed, rc >= 2 skips
            # named.
            _sw_probe_rc=0
            sudo grep -q \
                '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh \]' \
                "$cf" 2>/dev/null || _sw_probe_rc=$?
            if [ "$_sw_probe_rc" -eq 1 ]; then
                if echo "[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . ""\
/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit""\
 (wrapper bypass warning)" | sudo tee -a "$cf" >/dev/null; then
                    log "shell-warn hook appended: $cf"
                else
                    ui_warn "could not append the shell-warn hook line to $cf — edit the file yourself"
                    log "rc shell-warn append FAILED for $cf"
                fi
            elif [ "$_sw_probe_rc" -ne 0 ]; then
                ui_warn "could not probe $cf for the shell-warn hook (grep rc=$_sw_probe_rc) — rc file left unchanged"
                log "rc shell-warn probe FAILED for $cf (grep rc=$_sw_probe_rc)"
            fi
            # Interactive-shell ddev function: `ddev` always runs as the opencode
            # user (sudoers helper), so the developer terminal and the agent share
            # one ddev home. The [ -f ... ] guard keeps the line harmless after
            # uninstall. Only the DEFAULT user gets it — the opencode session must
            # never be wrapped (the function's id check would be recursive).
            # Canonical-user gate (#824 D7): the hook's sudo/id probes (and the
            # sudoers RunAs target the template pins) hardcode 'opencode', so on
            # a hand-edited OPENCODE_USER install every interactive ddev failed
            # "sudo: unknown user: opencode". Install only when the user
            # matches; a stale line from an earlier canonical install is
            # removed (the stale-PATH-export cleanup pattern above) — leaving
            # it would keep the broken wrapper alive past the gate.
            # Reachability (R-a9): install.sh pins the canonical default at
            # :710 and never reads install.conf, so the refusal arm below
            # is DEFENSE-IN-DEPTH here — the live path for hand-edited confs
            # is the update heal (update.sh reads install.conf), which
            # carries the identical gate.
            if [ "$OPENCODE_USER" = "opencode" ]; then
                # Legacy-spelling hygiene (#881 WO-1): the append probe
                # below matches only the current spelling, so on a
                # re-install over a pre-0.0.29 lineage the legacy
                # ddev-as-opencode.sh line survived beside the freshly
                # appended one (and the retired top-level file it points
                # at persisted — install_deploy_library never pruned).
                # Same line-text deletion the custom-user arm below runs,
                # executed for the canonical user too.
                if sudo grep -q \
                    '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]' \
                    "$cf" 2>/dev/null; then
                    if sudo sed -i --follow-symlinks \
                        '\|^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]|d' \
                        "$cf" 2>/dev/null; then
                        log "legacy ddev-as-opencode hook line removed from $cf"
                    else
                        ui_warn "could not remove the legacy ddev-as-opencode hook line from $cf — edit the file yourself"
                        log "rc legacy ddev-hook cleanup FAILED for $cf"
                    fi
                fi
                # Line-anchored append probe (#893 WO-A, the shell-warn twin).
                # Three-way probe + observed append (#902 sweep, the C4/C5
                # twin): rc 1 appends observed, rc >= 2 skips named.
                _dv_probe_rc=0
                sudo grep -q \
                    '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]' \
                    "$cf" 2>/dev/null || _dv_probe_rc=$?
                if [ "$_dv_probe_rc" -eq 1 ]; then
                    if echo "[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . ""\
/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit""\
 (ddev always runs as opencode)" | sudo tee -a "$cf" >/dev/null; then
                        log "ddev-terminal hook appended: $cf"
                    else
                        ui_warn "could not append the ddev hook line to $cf — edit the file yourself"
                        log "rc ddev append FAILED for $cf"
                    fi
                elif [ "$_dv_probe_rc" -ne 0 ]; then
                    ui_warn "could not probe $cf for the ddev hook (grep rc=$_dv_probe_rc) — rc file left unchanged"
                    log "rc ddev probe FAILED for $cf (grep rc=$_dv_probe_rc)"
                fi
            elif sudo grep -q \
                -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]' \
                -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]' \
                "$cf" 2>/dev/null; then
                # The alternation covers the pre-0.0.29 legacy spelling
                # (R-a4): old deploys placed the top-level
                # ddev-as-opencode.sh. install_deploy_library prunes the
                # retired file later in the same deploy phase, so past a
                # completed install the legacy [ -f ] guard is FALSE and
                # the line is inert — the removal below is text hygiene
                # plus belt for the mid-run window (the file still exists
                # until the prune runs).
                if sudo sed -i --follow-symlinks \
                    -e '\|^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]|d' \
                    -e '\|^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]|d' \
                    "$cf" 2>/dev/null; then
                    log "stale ddev-terminal hook removed from $cf (OPENCODE_USER is not opencode)"
                else
                    ui_warn "could not remove the stale ddev-terminal hook from $cf — edit the file yourself"
                    log "rc ddev-hook cleanup FAILED for $cf"
                fi
            fi
        fi
    done
    # Honest no-op claim (review a S4, #424): with no rc file at all the
    # loop never ran — the log must not claim updates or installed hooks.
    # Gate-refused rc files (#1016 a S1) are neither: they were found and
    # skipped loud (per-file rows); when NOTHING was written the summary
    # counts the skips instead of asserting the files were absent (in the
    # mixed shape the first arm fires and the skip disclosure rests on the
    # per-file rows). The row stays cause-neutral (#1016 b R1): the chain
    # arm skips on a symlink OR an unavailable gate, so the summary must
    # not attribute a cause the per-file rows own.
    if [ "$_rc_files" -gt 0 ]; then
        log "shell PATH config updated for $DEFAULT_USER""\
 (stale PATH exports cleaned in $_rc_cleaned rc file(s); wrapper bypass warning + ddev terminal hook installed)"
    elif [ "$_rc_skipped" -gt 0 ]; then
        log "rc hook writes skipped for $_rc_skipped rc file(s)""\
 — no PATH config written (symlink or gate-refused — see the skip rows above)"
    else
        log "no rc files found for $DEFAULT_USER (.bashrc/.zshrc/.profile) — no PATH config written"
    fi

    # === Step 7: opencode library (consolidated deployment in /usr/local/lib/opencode-permissions-kit/) ===

    ui_section "Deploying the kit library"

    # Deploy the library via the shared manifest (sh/deploy-lib.sh): the
    # single source of truth for what ships into $LIBDIR — layout, file
    # set and modes live there, enforced against the fetch lists by
    # test-kit-files. The browser-bridge stand-in tree + wsl.conf carrier
    # are applied by browser_bridge_install below, after the library is
    # in place. Tree-level rollback around the deploy (#482 F44):
    # install_deploy_library backs an existing tree up and restores it
    # when lib_deploy fails mid-deploy.
    install_deploy_library
    log "library deployed to $LIBDIR"
    # Display twin (#1076 pr 2 — the menu-row class comment; A4, echo-side):
    # the deploy-success announcements; same kit-computed LIBDIR value as
    # the install_deploy_library hoist (separate function, per-site twin).
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
    ui_success "kit library deployed: $_lib_disp"

    # Symlink: /usr/local/bin/opencode -> the wrapper (bin/opencode-as-opencode)
    # Foreign-name gate (issue #933 S1 — install/update half of the
    # uninstall twin's un_link_owned rule, #662 S3): the bare ln -sf
    # silently replaced a foreign REGULAR file at the name (an admin's own
    # wrapper or a foreign opencode binary). Claim only an absent or
    # kit-owned name; anything foreign survives with a loud skip row (the
    # openchamber divergence-gate direction, 0.0.47a F1) — the admin's
    # content is never clobbered silently, the rows name the adoption path.
    if kit_link_owned /usr/local/bin/opencode; then
        _oc_wrapper_claimed=1
        sudo ln -sf "$LIBDIR/bin/opencode-as-opencode" /usr/local/bin/opencode
        ui_success "wrapper installed: /usr/local/bin/opencode -> $_lib_disp/bin/opencode-as-opencode"
        log "wrapper symlink: /usr/local/bin/opencode -> $LIBDIR/bin/opencode-as-opencode"
    else
        _oc_wrapper_claimed=0
        ui_warn "wrapper NOT installed: /usr/local/bin/opencode is not kit-owned""\
 (or the ownership gate was unavailable) — left untouched"
        ui_detail "adopt the kit wrapper: move that file aside and re-run install"
        log "wrapper symlink SKIPPED: /usr/local/bin/opencode not kit-owned (or the ownership gate was unavailable)"
    fi

    # CLI dispatcher: /usr/local/bin/opk -> bin/opk, legacy alias removed.
    # Both names gated like the wrapper above (issue #933 S1): the legacy
    # kit-namespaced name is rm -f'd only when absent or kit-owned — a
    # foreign file there survives with a row (the uninstall twin's
    # contract, #662 S3).
    if kit_link_owned /usr/local/bin/opk; then
        sudo ln -sf "$LIBDIR/bin/opk" /usr/local/bin/opk
        ui_success "cli installed: opk -> $_lib_disp/bin/opk"
        log "cli symlink: /usr/local/bin/opk -> $LIBDIR/bin/opk"
    else
        ui_warn "cli NOT installed: /usr/local/bin/opk is not kit-owned""\
 (or the ownership gate was unavailable) — left untouched"
        ui_detail "adopt the kit cli: move that file aside and re-run install"
        log "cli symlink SKIPPED: /usr/local/bin/opk not kit-owned (or the ownership gate was unavailable)"
    fi
    if kit_link_owned /usr/local/bin/opencode-permissions-kit; then
        # The rm's rc rides the rows (#1254): a failed removal aborted the
        # install silently under set -eu. The stale alias is non-fatal
        # cleanup — warn and continue, never a silent abort.
        if sudo rm -f /usr/local/bin/opencode-permissions-kit; then
            # "gone" not "removed" (pr-01307 a A1): the gate passes for an
            # ABSENT name too (kit_link_owned, secure-binary.sh) — rm -f is
            # then a no-op and the fresh-install majority never removed
            # anything.
            log "legacy cli name gone (absent or removed)"
        else
            ui_warn "legacy cli name /usr/local/bin/opencode-permissions-kit could not be removed""\
 — left in place (non-fatal cleanup)"
            log "legacy cli removal FAILED: left in place"
        fi
    else
        ui_warn "legacy cli name /usr/local/bin/opencode-permissions-kit is not kit-owned""\
 (or the ownership gate was unavailable) — left untouched"
        log "legacy cli removal SKIPPED: not kit-owned (or the ownership gate was unavailable)"
    fi

    # OpenChamber policy pin (issue #154): admin-owned file, read by
    # OpenChamber's web server, desktop app, and VS Code extension. Pins
    # their opencode spawn to the kit wrapper — beats the settings pin,
    # env, and PATH, retroactively. root:root 0644 is sufficient
    # (OpenChamber only reads it as the user; live-verified, see the
    # design record).
    # 0.0.47a F1: never overwrite a divergent existing file — admin-owned
    # content is skipped loudly (same rule as update.sh's re-apply).
    # Issue #164: the presence probe runs at the write's authority (sudo),
    # keeping the gate honest if install.sh is ever run outside root.
    if [ "$OPENCHAMBER_POLICY" = yes ]; then
        _oc_expected='{ "opencodeBinary": "/usr/local/bin/opencode" }'
        if sudo test -f /etc/openchamber/policy.json &&
            [ "$(sudo cat /etc/openchamber/policy.json 2>/dev/null)" != "$_oc_expected" ]; then
            ui_warn "existing /etc/openchamber/policy.json diverges from the kit pin"
            ui_warn "(admin-owned content) — left untouched"
            ui_detail "force it with: sudo opk openchamber-secure (replaces the file)"
            log "openchamber policy pin skipped at install: existing file diverges (admin-owned)"
        else
            ui_info "Pinning OpenChamber to the kit wrapper ..."
            sudo mkdir -p /etc/openchamber
            # Staging-dir gate (issue #933 S4, the staged-write link
            # discipline's dir half; pr-01110 a F1 widens it to the mode):
            # mkdir -p on a PRE-EXISTING dir leaves owner and mode
            # untouched — a third-party OpenChamber deployment's
            # service-account /etc/openchamber (or a root-owned dir with
            # group/other write bits) lets a non-root writer pre-plant a
            # symlink at the pid-predictable temp name below and turn the
            # root tee into a write-through-link. Refuse the stage on a
            # non-root-owned or writable dir — the admin-owned situation
            # is skipped loud like the divergence gate above (fail-closed:
            # no temp is opened); the final mv arm is safe but never
            # reached from here. The mode compare zero-pads BEFORE the
            # bitwise and (probed in dash and bash: stat prints bare
            # digits with no leading zero, read as decimal — 777 & 18
            # = 0 masks the 0777-family write bits, 755 & 18 = 18
            # false-refuses a healthy dir; the zero-pad restores the
            # octal base and makes both correct).
            _oc_dir_owner="$(sudo stat -c %u /etc/openchamber 2>/dev/null)" || _oc_dir_owner=""
            _oc_dir_mode="$(sudo stat -c %a /etc/openchamber 2>/dev/null)" || _oc_dir_mode=""
            if [ "$_oc_dir_owner" != "0" ] || [ -z "$_oc_dir_mode" ] ||
                [ "$((0$_oc_dir_mode & 0022))" -ne 0 ]; then
                ui_warn "openchamber policy pin NOT applied: /etc/openchamber is not root-owned""\
 or allows non-root writes, or could not be probed — the kit does not stage there"
                ui_detail "adopt it: sudo chown root:root /etc/openchamber""\
 && sudo chmod go-w /etc/openchamber, then re-run install"
                log "openchamber policy pin SKIPPED: staging dir not root-secure or not assessable"
            elif [ "${_oc_wrapper_claimed:-1}" != 1 ]; then
                # Pin coherence (pr-01110 a F6): the wrapper claim above
                # was skipped (foreign file at /usr/local/bin/opencode) —
                # the pin would name the kit wrapper while actually
                # directing OpenChamber at the foreign binary. Skip loud;
                # openchamber-secure stays the explicit force tool. The :-1 default
                # (an unset read proceeds) is safe only while the claim block
                # runs first in the same shell — install keeps both blocks in
                # one phase body, update sequences cli_links before
                # openchamber; the source-order pins hold both orders.
                ui_warn "openchamber policy pin NOT applied: the wrapper claim above was skipped""\
 (foreign file at the name, or the ownership gate was unavailable)"
                ui_detail "adopt the kit wrapper first, then re-run install to write the pin"
                log "openchamber policy pin SKIPPED: the wrapper claim above was skipped"
            elif sudo test -d /etc/openchamber/policy.json; then
                echo "  error: /etc/openchamber/policy.json is a directory — cannot write the pin" >&2
                exit 1
            else
                # Atomic stage+mv (#482 F17, install twin of #211 a F17): the
                # live policy.json flips via rename only — a kill mid-tee used
                # to leave a truncated file and a silently inactive pin.
                # (The elif above is the planted-directory gate, #1035 W2 /
                # the ensure_local_file gate's shape: mv with a DIRECTORY at
                # the destination relocates the twin INSIDE it, rc 0.)
                _ocp_tmp="/etc/openchamber/policy.json.opk-new.$$"
                # Registered BEFORE staging (#211 b W8, order per #211 c W3):
                # the trap's rm -f tolerates an absent path, so an abort DURING
                # the tee (temp created, write fails — ENOSPC under set -e) is
                # covered too, not just aborts between staging and the flip.
                _tmp_track "$_ocp_tmp"
                # Observed staging chain (#902 a A2, the update-side twin): a
                # failing tee/chmod/mv died un-named under set -eu — abort
                # named instead; the success rows only fire on rc 0.
                if printf '{ "opencodeBinary": "/usr/local/bin/opencode" }\n' |
                    sudo tee "$_ocp_tmp" >/dev/null; then
                    sudo chown root:root "$_ocp_tmp" 2>/dev/null || true
                    if sudo chmod 644 "$_ocp_tmp" &&
                        sudo mv -f "$_ocp_tmp" /etc/openchamber/policy.json; then
                        # mv replaces a symlink at policy.json rather than writing
                        # through it (#211 b W19) — replaces are this arm's job, the
                        # divergent-content case never reaches here.
                        ui_success "openchamber policy pin: /etc/openchamber/policy.json"
                        log "openchamber policy pin written: /etc/openchamber/policy.json"
                    else
                        echo "  error: openchamber policy pin flip failed — live pin left unchanged" >&2
                        exit 1
                    fi
                else
                    echo "  error: openchamber policy pin staging failed — live pin left unchanged" >&2
                    exit 1
                fi
            fi
        fi
    fi

    # xdg-open fallback (device-login fix, opencode 1.18.33/2.0.18): their
    # bundled opener (open@11) falls back to xdg-open when powershell.exe
    # is not executable for the caller — without any xdg-open the device
    # login dies (2.x: uncaught crash). Deploy the kit shim ONLY while
    # no real xdg-open exists (never shadow one) AND the deployed
    # binary still needs it: opencode >= 2.0.32 handles a missing
    # xdg-open itself (upstream #52548, PR #56082; the 1.x line never
    # got the fix — xdg_shim_needed_for in sh/deploy-lib.sh, issue
    # #257). Bounded probe like every sibling (issue #80); an
    # unparseable probe keeps the shim (fail-safe direction). The
    # probe is RAW timeout here, deliberately unlike update-core's
    # two-class gate (review a B6): a broken-but-findable timeout
    # yields an empty probe → keep shim — the conservative direction —
    # while update's gate degrades to the unbounded probe and gets a
    # real verdict; both directions fail safe and mirror each file's
    # neighboring probe idioms. The never-shadow classification rides
    # the SHARED walker xdg_open_real_exists (issue #995 W2): a raw
    # `command -v xdg-open` resolved a cwd-installed binary as "real"
    # and skipped a shim a restricted-/mnt/c binary still needs — the
    # walker skips non-absolute PATH elements, so install, update and
    # status answer with one probe (its doctrine: sh/wsl-browser-bridge.sh).
    _xdi_ver=$(timeout 10 "$SYSTEM_BIN" --version 2>/dev/null | head -1 || true)
    _xdi_maj=$(printf '%s' "$_xdi_ver" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p')
    if [ -z "$_xdi_maj" ] && printf '%s' "$_xdi_ver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
        _xdi_maj=1 # bare version line = 1.x, full-line anchored
    fi
    _xdi_trip=$(printf '%s' "$_xdi_ver" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    if ! xdg_shim_needed_for "${_xdi_maj:-}" "$_xdi_trip"; then
        log "xdg-open shim skipped: opencode ${_xdi_trip:-<unparsed>} >= $XDG_SHIM_FIX_VERSION opens without one"
    elif ! [ -e /usr/local/bin/xdg-open ] && ! [ -L /usr/local/bin/xdg-open ] &&
        ! xdg_open_real_exists; then
        sudo ln -s "$LIBDIR/bin/xdg-open" /usr/local/bin/xdg-open
        # Display twin (#1076 pr 2 — the menu-row class comment; A4): the
        # shim arm sits in its own function, per-site twin.
        _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
        ui_success "xdg-open fallback installed: /usr/local/bin/xdg-open -> $_lib_disp/bin/xdg-open"
        log "xdg-open shim symlink: /usr/local/bin/xdg-open -> $LIBDIR/bin/xdg-open"
    else
        log "xdg-open shim skipped: an xdg-open already exists ($(command -v xdg-open || echo /usr/local/bin/xdg-open))"
    fi

    # sudoers -> /etc/opencode-permissions-kit/sudoers, symlinked as
    # /etc/sudoers.d/opencode-permissions-kit. Shared pipeline
    # (sh/sudoers-deploy.sh): charset gate, render, visudo validation
    # BEFORE anything is deployed, install mode 440, sudoers.d link,
    # legacy-name cleanup. Nothing is deployed unless visudo approves.
    if ! sudoers_deploy "$SCRIPT_DIR/opencode-permissions-kit-lib/templates/sudoers.template" "$DEFAULT_USER"; then
        ui_error "sudoers deployment failed — nothing was deployed (user '$DEFAULT_USER')."
        log "sudoers deployment FAILED (charset gate, render or visudo, user $DEFAULT_USER) — install aborted"
        exit 1
    fi
    ui_success "sudoers installed + validated (/etc/sudoers.d/opencode-permissions-kit)"
    log "sudoers installed: /etc/opencode-permissions-kit/sudoers -> /etc/sudoers.d/opencode-permissions-kit"

    # WSL browser bridge (issues #91, #100): the helper library is always
    # deployed; the stand-in tree only materializes on WSL (the helper no-ops
    # elsewhere). The /etc/wsl.conf carrier is NOT written here — the kit
    # never edits wsl.conf implicitly (internal/records/wsl-conf-consent.md); the
    # user opts in explicitly via 'sudo opk wsl-add-opencode-1-fix'. A legacy
    # 0.0.36 section is stripped (kit-owned regression cleanup).
    # (The helper library itself ships via the lib_deploy manifest above.)
    if browser_bridge_is_wsl; then
        # Failure-honest since 0.0.45c C4: browser_bridge_install propagates
        # a failed stand-in deploy or legacy strip — the old unconditional
        # success line reported "deployed" even when nothing was written.
        if browser_bridge_install "$SCRIPT_DIR" "$LIBDIR"; then
            ui_success "WSL browser bridge stand-in deployed"
        else
            ui_warn "WSL browser bridge: stand-in deploy or legacy wsl.conf strip FAILED"
            ui_detail "see the errors above; re-run the install or fix /etc/wsl.conf manually"
        fi
        if browser_bridge_carrier_present; then
            ui_detail "wsl.conf carrier already present — bridge fully active"
            log "wsl browser bridge stand-in deployed: $LIBDIR/wsl (carrier present)"
        else
            ui_detail "enable the login fix yourself (the kit does not edit /etc/wsl.conf):"
            ui_detail "  sudo opk wsl-add-opencode-1-fix"
            log "wsl browser bridge stand-in deployed: $LIBDIR/wsl (carrier left to 'opk wsl-add-opencode-1-fix')"
        fi
        ui_detail "on a hardened /mnt/c the browser cannot auto-open for the agent;"
        ui_detail "opencode prints URL + code — open them from your own browser"
    else
        log "wsl browser bridge skipped (not WSL)"
    fi

    # === Step 7b: .git/config hardening (optional, SOFT-only) ===

    # Advanced mode asks here (Standard already asked in its question section;
    # --yes runs skip everything).
    if [ "$GIT_FLAG_GIVEN" != true ] && [ "$INTERACTIVE" = true ] && [ "$MODE" = "advanced" ]; then
        if confirm "Block .git/config for opencode? (SOFT-only: opencode tools respect it,""\
 bash-spawned reads are not OS-blocked)"; then
            SECURE_GIT_CONFIG=true
        else
            SECURE_GIT_CONFIG=false
        fi
    fi
    if [ "$SECURE_GIT_CONFIG" = true ]; then
        ui_info "git for the agent: BLOCKED (.git/config deny active, soft-only""\
 — enforced by opencode's permission layer, not the OS)"
    fi

    # === Step 8: opencode Home ===

    # The opencode home belongs to the user's own usergroup; the developer (member
    # of $OPENCODE_GROUP) can enter and edit opencode.jsonc etc. The home inode
    # itself is NOT agent-replaceable (no write on /home) — it stays ungated.
    sudo chown "$OPENCODE_USER:$OPENCODE_GROUP" /home/opencode
    sudo chmod 2750 /home/opencode
    # Operand gates (review 0.0.39h F1): chmod dereferences a symlink
    # OPERAND (no no-dereference flag), and after any completed install
    # every operand below is agent-replaceable — a planted
    # ~/.config -> /etc would redirect the privileged writes below it,
    # and chmod 2775 on a linked .config/opencode would re-mode an
    # arbitrary dir group-writable+setgid (chown -R does NOT
    # dereference its operand: GNU -P under its default lchowns a
    # linked operand itself and never descends one — measured
    # 2026-12-12; its recursion still re-owns every file inside a real
    # operand dir, issue #995 W9). Skip each linked operand
    # loudly (user-managed). The walker also covers the PARENT chain of
    # .config/opencode (0.0.39h F2). Each mkdir sits INSIDE its gate too
    # (0.0.39i F1): mkdir -p passes through a linked parent silently — ungated
    # it would plant a root-owned dir in the link target.
    if agent_home_sane "$OPENCODE_USER" /home/opencode/.config; then
        sudo mkdir -p /home/opencode/.config
        # Exec-time recheck (pr-00429 a C3, the _opk_migrate_one twin —
        # the #267 L5 shape): chmod dereferences the OPERAND (no
        # no-dereference flag; measured), chown -R's recursion re-owns
        # every file inside a real operand dir (it does not dereference
        # a linked operand — GNU -P, measured 2026-12-12), and the
        # operand is agent-replaceable — re-walk before acting. Same
        # for the two blocks below (.config/opencode, .agents).
        if agent_home_sane "$OPENCODE_USER" /home/opencode/.config; then
            sudo chown -R "$OPENCODE_USER:$OPENCODE_GROUP" /home/opencode/.config
            sudo chmod 2775 /home/opencode/.config
        else
            log "agent config dir baseline skipped: /home/opencode/.config turned into a symlink""\
 mid-step (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        fi
    else
        log "agent config dir skipped: /home/opencode/.config is (below) a symlink (user-managed)""\
 — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
    fi
    if agent_home_sane "$OPENCODE_USER" /home/opencode/.config/opencode; then
        sudo mkdir -p /home/opencode/.config/opencode
        if agent_home_sane "$OPENCODE_USER" /home/opencode/.config/opencode; then
            # Own chown -R (0.0.39j F1): gate 1's `chown -R .config` runs BEFORE
            # this leaf exists on a fresh install — without this chown the dir
            # ends root-owned (live-verified). Write access would survive via the
            # setgid-inherited sharing group (the agent's own primary group,
            # 0.0.39k wording fix), but the agent's config dir must be OWNED by
            # the agent user — like .config and .agents.
            sudo chown -R "$OPENCODE_USER:$OPENCODE_GROUP" /home/opencode/.config/opencode
            sudo chmod 2775 /home/opencode/.config/opencode
        else
            log "agent config dir baseline skipped: /home/opencode/.config/opencode turned into a""\
 symlink mid-step (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        fi
    else
        log "agent config dir skipped: /home/opencode/.config/opencode is (below) a symlink""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
    fi
    if agent_home_sane "$OPENCODE_USER" /home/opencode/.agents; then
        sudo mkdir -p /home/opencode/.agents
        if agent_home_sane "$OPENCODE_USER" /home/opencode/.agents; then
            sudo chown -R "$OPENCODE_USER:$OPENCODE_GROUP" /home/opencode/.agents
            sudo chmod 2775 /home/opencode/.agents
        else
            log "agent skills dir baseline skipped: /home/opencode/.agents turned into a symlink""\
 mid-step (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        fi
    else
        log "agent skills dir skipped: /home/opencode/.agents is (below) a symlink (user-managed)""\
 — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
    fi

    # === Step 8a: migrate the developer's agent resources (issue #19) ==============
    # opencode auto-loads skills from ~/.agents/skills/ and ~/.claude/skills/
    # (plus the same-named dirs up the project tree) — collected in the
    # DEVELOPER's home they are invisible to the agent, which reads
    # /home/opencode. Offer move (recommended — one canonical copy, the
    # developer keeps rw via the sharing group), copy (both sides keep their
    # own, may drift) or skip. The choice is made once and applies to
    # whichever exist.
    #
    # Scope (review 0.0.22): ~/.agents is opencode's OWN directory and
    # migrates WHOLE — everything in it belongs to the agent namespace
    # anyway. ~/.claude is Claude Code's home and carries OAuth tokens
    # (.credentials.json) and account state at its top level — only
    # skills/ crosses (the only part opencode loads), so credentials
    # never reach the agent's group-readable home.
    MIGRATE_AGENT_DIRS=".agents .claude/skills"
    _opk_migrate_one() {
        _opk_src="$DEV_HOME/$1"
        _opk_dst="/home/$OPENCODE_USER/$1"
        # Dev-side SOURCE gate (issue #1026 S2 — the destination gate's
        # twin on the other operand): [ -d ] follows a link and the
        # cp -a "$_opk_src/." below dereferences a linked source dir
        # (probed: the trailing /. copies the pointed tree's contents),
        # so a STANDING link at the dev-side path — the agent has
        # group-write over the dev home while a whole-home row's
        # persisted baseline stands (issue #960; refused/skipped since
        # #1210) — would have root copy the pointed tree
        # into the agent home and hand it over with the chown -R:
        # cross-UID disclosure, no race needed. Same never-follows-a-link
        # policy as every other privileged operand: skip loud BEFORE any
        # check dereferences the path.
        if ! dev_home_sane "$DEV_HOME" "$_opk_src"; then
            ui_warn "agent resources not migrated: the chain to $_opk_src contains a symlink""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update) — $_opk_dst left untouched"
            log "agents migration skipped: symlink in the chain to $_opk_src — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
            return 0
        fi
        [ -d "$_opk_src" ] || return 0
        # The swallowed stderr on this source-presence probe is a RECORDED
        # accepted residual (the gate-probe sibling of the false-clean
        # class, twin of the menu-offer probe at the have-agent-dirs loop
        # below): a dead ls (an unreadable source, a -d→ls vanish race)
        # reads as "nothing to migrate" and the migration silently skips.
        # Cosmetic consumer — the offer is the only surface; a readable
        # source that stops being readable later reaches the sane-gates,
        # which warn their own (symlink-class) causes.
        [ -n "$(ls -A "$_opk_src" 2>/dev/null)" ] || return 0
        # Operand gate (review 0.0.39h F1), covering the whole chain incl. the
        # destination leaf and its parent (~/.claude for .claude/skills):
        # mkdir -p passes through a linked parent silently, cp -a would write
        # developer content THROUGH a linked destination, chown -R would hand
        # the pointed tree to the agent. Skip loudly (user-managed).
        if ! agent_home_sane "$OPENCODE_USER" "$_opk_dst"; then
            ui_warn "agent resources not migrated: the chain to $_opk_dst contains a symlink""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update) — $_opk_src left untouched"
            log "agents migration skipped: symlink in the chain to $_opk_dst — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
            return 0
        fi
        sudo mkdir -p "$_opk_dst"
        # Exec-time recheck (#377, review #370 a O2 — the L5 rule, #267
        # shape): the entry gate above classified the chain ONCE, and
        # every operand below is agent-replaceable (/home/opencode
        # belongs to the agent) — a leaf swapped for a dir-symlink in
        # the gate->op window makes the copy write developer content
        # THROUGH the link (live-verified in review #370). Which legs
        # dereference: cp -a AND the chmod OPERANDS (chmod follows a
        # symlink command-line operand — no -P exists; measured,
        # (pr-00429 a C2); the find ENUMERATION stays inside (find never
        # descends a symlinked intermediate — the batched acts are
        # contained at act time by the workers below, #885 a A2),
        # chown -R stays bounded on
        # current coreutils (-P default). Re-run the gate immediately
        # before the copy (it walks the chain again, covering a swapped
        # parent too) and skip loudly on a trip. Accepted residual
        # (pr-00429 a A5, the #267-accepted window class): the mkdir
        # above runs un-rechecked — a parent swapped between the entry
        # gate and it plants one EMPTY root-owned dir in the link
        # target (no content, agent-removable, no escalation).
        if ! agent_home_sane "$OPENCODE_USER" "$_opk_dst"; then
            ui_warn "agent resources not migrated: the chain to $_opk_dst turned into a symlink""\
 before the copy (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update) — $_opk_src left untouched"
            log "agents migration skipped: exec-time recheck tripped for $_opk_dst"
            return 0
        fi
        # Exec-time SOURCE recheck (issue #1026 S2 — the destination
        # recheck's twin mirrored onto the source operand, the same L5
        # rule): the entry gate classified the dev-side chain ONCE, and
        # the gate→cp window spans sudo spawns — while a whole-home
        # row's persisted baseline stands (#960; refused/skipped since
        # #1210) a link swapped into it dereferences under cp -a src/.
        # (the pointed tree copied into the agent home). Re-walk immediately
        # before the copy and skip loud on a trip; the dev-side original
        # stays the recovery (the pr-00429 b D1 shape).
        if ! dev_home_sane "$DEV_HOME" "$_opk_src"; then
            ui_warn "agent resources not migrated: the chain to $_opk_src turned into a symlink""\
 before the copy (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update) — the copy skipped,""\
 $_opk_dst is as mkdir -p left it"
            log "agents migration skipped: exec-time source recheck tripped for $_opk_src"
            return 0
        fi
        # cp -a (not mv): merges into the existing target and works when src
        # and dst would collide on a re-install.
        if sudo cp -a "$_opk_src/." "$_opk_dst/" 2>/dev/null; then
            # SECOND exec-time recheck (pr-00429 a C2): the baseline legs
            # below end in chmod OPERANDS that dereference a swapped leaf
            # (the find ENUMERATION stays inside — find never descends a
            # symlinked intermediate — but the batched acts are contained
            # at act time by the workers below, #885 a A2). A trip skips
            # the baseline loudly — and move mode's source removal waits
            # for the pass arm (pr-00429 b D1): the dev's original
            # survives as recovery, so the re-run remedy below holds for
            # BOTH modes (the entry gate skips a vanished source, and no
            # other code path baselines .claude/skills).
            if ! agent_home_sane "$OPENCODE_USER" "$_opk_dst"; then
                ui_warn "agent resources copied but the sharing baseline was NOT applied:""\
 the chain to $_opk_dst turned into a symlink mid-step (user-managed)""\
 — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
                ui_warn "the original at $_opk_src is untouched — re-run the install to normalize""\
 $_opk_dst"
                log "agents migration: exec-time recheck tripped before the baseline legs for $_opk_dst (source kept)"
            else
                # Sharing baseline: opencode owns, the developer keeps rw
                # through the group (dirs setgid so new files inherit it). The
                # top dir gets the explicit 2775 — mkdir's mode depends on the
                # process umask. Sub-path migrations (.claude/skills) also
                # normalize the parent the kit just created (mkdir -p leaves it
                # root-owned otherwise) — never /home/opencode itself, whose
                # mode 2750 (no world bit) is by design. The parent legs are
                # covered by the THIRD recheck below (the L5 pairing for the
                # operand acts): the walk includes every component of
                # $_opk_dst's chain, $_opk_parent included.
                # ORDER (0.0.45e W1, the 0.0.45c S4 class): the chmod walks
                # run FIRST, while the copied-in entries are still
                # dev-owned — chown-first would walk a just-re-owned, fully
                # agent-writable tree (re-install over a live agent:
                # scan-then-act for a racing agent); chown -R hands over
                # LAST. On a re-install the walks also see agent-owned
                # subtrees the merge never re-attributes (cp -a re-creates
                # only the copied-in entries and the top dir — probed,
                # #885 a A1) — which is exactly why the walks below carry
                # act-time containment instead of relying on ownership.
                # The workers re-resolve every operand at act time
                # (readlink -f against the realpathed root, the #852
                # walk-window class closure's shape): an intermediate
                # component swapped between enumeration and the batched
                # exec cannot redirect root's chmod outside the tree —
                # the operand skips, the walk stays best-effort (`|| true`
                # kept from the raw-find shape; a batch act failure rides
                # the same swallow). The resolve runs in the ACTS'
                # privilege context (sudo) — deliberately, because the
                # caller's identity is NOT fixed: the canonical install
                # runs as root (curl | sudo env ... bash; the root-user
                # gate refuses a root DEFAULT_USER, never the caller) and
                # dev-uid invocations are a supported variant. An
                # unprivileged resolve would false-trip EACCES on the
                # agent home chain (/home/$OPENCODE_USER/... — mode 2750,
                # no world bit, by design) for a dev-uid caller on every
                # run while the sudo legs succeed (#885 b R1, corrected
                # #885 c D1/D2). Root resolves wherever root can
                # traverse; the fail-safe skip means the tree is
                # unresolvable even for root (vanished mid-run). A
                # resolve failure skips the walks fail-safe and warns its
                # own cause — the baseline stays partial, the remedy is
                # the same re-run the sibling warns name (update never
                # re-runs the migration, #885 b R1). The documented
                # residual is the instant between the containment check
                # and the act (the #420 a A4 shape, the _gp_perm_walk
                # twin's contract).
                _opk_mg_base=$(sudo sh -c 'CDPATH= cd -- "$1" && pwd -P' sh "$_opk_dst" 2>/dev/null) || _opk_mg_base=""
                if [ -n "$_opk_mg_base" ]; then
                    sudo find "$_opk_dst" -type d -exec sh -c '
                        b=$1
                        m=$2
                        shift 2
                        _rc=0
                        for d do
                            case $(readlink -f -- "$d") in
                                "$b" | "$b"/*) ;;
                                *) continue ;;
                            esac
                            chmod "$m" -- "$d" 2>/dev/null || _rc=1
                        done
                        exit $_rc
                    ' _opk_mgc "$_opk_mg_base" g+rwxs {} + 2>/dev/null || true
                    sudo find "$_opk_dst" -type f -exec sh -c '
                        b=$1
                        m=$2
                        shift 2
                        _rc=0
                        for d do
                            case $(readlink -f -- "$d") in
                                "$b" | "$b"/*) ;;
                                *) continue ;;
                            esac
                            chmod "$m" -- "$d" 2>/dev/null || _rc=1
                        done
                        exit $_rc
                    ' _opk_mgc "$_opk_mg_base" g+rw {} + 2>/dev/null || true
                else
                    ui_warn "perm walk skipped on $_opk_dst (resolve) — the sharing baseline is partial; re-run the install to normalize it"
                fi
                sudo chown -h -R "$OPENCODE_USER:$OPENCODE_GROUP" -- "$_opk_dst"
                # Third exec-time recheck (the pr-00429 a C2/C3 idiom,
                # the L5 pairing rule this kit closes elsewhere): the
                # dir walk above lands g+rwxs on $_opk_dst itself, and
                # from then the agent — owner of /home/opencode — can
                # swap the top dir (or the parent) for a symlink; the
                # operand acts below dereference onto an attacker-chosen
                # dir (chmod 2775 = group-writable + setgid on the
                # target; a plain chown dereferences its operand,
                # measured 2026-12-09). Re-walk immediately before the
                # top/parent acts; on a trip skip them AND the move-mode
                # source removal loud — the dev's original stays the
                # recovery (the pr-00429 b D1 shape). The chowns carry
                # -h besides (the tui-plugin idiom, issue #968 W9): a
                # link swapped inside the residual recheck→act instant
                # is relabeled ITSELF (lchown), never the target (-R
                # alone lchowns even a swapped top operand and never
                # descends one, measured the same day; -h pins the
                # lchown explicitly). chmod has no no-dereference flag
                # (measured, pr-00429 a C2) — its only pairing is the
                # recheck. The walk covers every component of the
                # chain, $_opk_parent included.
                if ! agent_home_sane "$OPENCODE_USER" "$_opk_dst"; then
                    ui_warn "agent resources copied but the top-dir/parent baseline was NOT applied:""\
 the chain to $_opk_dst turned into a symlink mid-step (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                    ui_warn "the original at $_opk_src is untouched — re-run the install to normalize""\
 $_opk_dst"
                    log "agents migration: exec-time recheck tripped before the top/parent legs""\
 for $_opk_dst (source kept)"
                    return 0
                fi
                sudo chmod 2775 "$_opk_dst"
                case "$1" in
                    */*)
                        _opk_parent="$(dirname "$_opk_dst")"
                        sudo chown -h "$OPENCODE_USER:$OPENCODE_GROUP" -- "$_opk_parent" 2>/dev/null || true
                        sudo chmod 2775 "$_opk_parent" 2>/dev/null || true
                        ;;
                esac
                # Move-mode source removal runs LAST, after copy AND
                # baseline both succeeded (pr-00429 b D1) — a trip above
                # keeps the dev's original as recovery material. The
                # `:?` guard (rm -rf census, #571): an empty _opk_src
                # must abort loud, never degenerate the rm -rf operand.
                # Deliberate strengthening beyond tests/AGENTS.md
                # "Test sandbox" (the rm suffix guard, bullet 5):
                # that rule mandates :? for literal-suffix operands and
                # exempts pure variables — the old bare "$_opk_src" was
                # compliant; the census tightens it anyway (#606 a Q5).
                # The source removal's rc rides the rows (#1254): a failed
                # rm -rf aborted the install silently under set -eu, before
                # the success rows. The copy at the destination stands, so
                # the run continues with the copied verdict and names the
                # leftover original.
                _opk_rm_rc=0
                if [ "$_opk_ag" = m ]; then
                    sudo rm -rf "${_opk_src:?}" || _opk_rm_rc=$?
                fi
                if [ "$_opk_ag" = m ] && [ "$_opk_rm_rc" -eq 0 ]; then
                    ui_success "agent resources MOVED: $_opk_src -> $_opk_dst (group $_oc_grp_disp: both sides read/write)"
                    log "agents migration: moved $_opk_src -> $_opk_dst"
                elif [ "$_opk_ag" = m ]; then
                    # Display twin (pr-01307 a A4, the #1075 Tier A
                    # discipline): $_opk_src is a dev-home derivation —
                    # agent-renameable, so the transcript row shows the
                    # sanitized copy; the raw path stays the log row's
                    # currency (the log() channel scrub).
                    _opk_src_disp="$(printf '%s' "$_opk_src" | tr -c 'A-Za-z0-9_./-' '?')"
                    ui_warn "agent resources copied, but the original at $_opk_src_disp could not be removed""\
 — both copies exist now; remove the original by hand"
                    log "agents migration: copied $_opk_src -> $_opk_dst (source removal FAILED rc=$_opk_rm_rc — original kept)"
                else
                    ui_success "agent resources COPIED: $_opk_src -> $_opk_dst (group $_oc_grp_disp: both sides read/write)"
                    log "agents migration: copied $_opk_src -> $_opk_dst"
                fi
            fi
        else
            # _opk_ag may be a flag-given word (move|copy) or the interactive
            # letter (m|c) — the message must name the action, not the letter
            # (0.0.39e C7).
            _opk_word=$(printf '%s' "$_opk_ag" | sed 's/^m$/move/; s/^c$/copy/')
            ui_warn "could not ${_opk_word} $_opk_src — left untouched"
            log "agents migration failed: $_opk_src"
        fi
    }
    _opk_have_agent_dirs=false
    # The ls probe's swallowed stderr is a RECORDED accepted residual
    # (the gate-probe sibling of the repair/detector false-clean class):
    # a dead ls (an unreadable dev-home dir, a -d→ls vanish race) reads
    # as "empty dir" and the migration menu offer silently skips. The
    # consumer is cosmetic — an OFFER that is not made; the migration is
    # optional and re-offered on the next install. Nothing louder
    # happens for this case downstream: the sane-gates below warn
    # SYMLINK causes, and on local filesystems the root-side copy reads
    # through an unreadable source rather than failing (a squash-NFS
    # home is the accepted edge where root CAN be denied — the same
    # cause class the storage-parent probe names).
    for _opk_d in $MIGRATE_AGENT_DIRS; do
        [ -d "$DEV_HOME/$_opk_d" ] && [ -n "$(ls -A "$DEV_HOME/$_opk_d" 2>/dev/null)" ] &&
            _opk_have_agent_dirs=true
    done
    if [ "$DEFAULT_USER" != "$OPENCODE_USER" ] && [ "$_opk_have_agent_dirs" = true ]; then
        _opk_ag="${MIGRATE_AGENTS_OPT:-}"
        if [ -z "$_opk_ag" ]; then
            if [ "$INTERACTIVE" = true ]; then
                # ui_menu with a NON-destructive default (0.0.43a F18,
                # conventions.md "install.sh menus"): Enter = Skip. Move —
                # the recommended action — rm -rf's the developer-side
                # sources after the copy; it must never ride on an empty
                # Enter. The explanatory lines stay plain echo >&2 (they
                # are context, not options).
                echo "" >&2
                echo "    Existing agent resources (~/.agents, ~/.claude/skills)" >&2
                printf "    — bring them into /home/%s?\n" "$OPENCODE_USER" >&2
                echo "    (~/.agents moves whole; from ~/.claude only skills/" >&2
                echo "     — credentials like .credentials.json stay in your home)" >&2
                _opk_ag=$(ui_menu "Bring the developer's agent resources over?" "s" \
                    "m|Move — recommended: one canonical copy; you keep read/write via the $_oc_grp_disp group" \
                    "c|Copy — duplicate; both sides keep their own copy (may drift)" \
                    "s|Skip — leave them in your home (the agent cannot use them)")
            else
                _opk_ag=m
            fi
        fi
        install_agents_form_normalize
        case "$_opk_ag" in
            m | move | c | copy) for _opk_d in $MIGRATE_AGENT_DIRS; do _opk_migrate_one "$_opk_d"; done ;;
            s | skip)
                ui_detail "skipped: ~/.agents and ~/.claude/skills stay in your home — the agent cannot use them"
                log "agents migration: skipped by choice"
                ;;
        esac
    fi

    # The config writes below target the AGENT-owned ~/.config/opencode: a
    # pre-planted symlink at the destination (dangling or not) would be
    # followed by root cp/chown/chmod. staged_write replaces the link itself
    # with the kit's regular file (review 0.0.39g S1); the backup cp only
    # READS through an existing config and writes into the root-owned
    # backup dir.
    # Parent-chain gate (review 0.0.39h F2): staged_write secures the
    # destination NAME only — a replaced PARENT (~/.config or
    # ~/.config/opencode, agent-replaceable after any completed install)
    # passes `sudo mkdir -p` silently and would redirect the mv below into
    # the link target. Skip loudly (user-managed).
    #
    # 0.0.39h F8: the FINAL content is rendered OFFLINE (template + the
    # SECURE_GIT edit on a scratch copy) and deployed with ONE staged_write —
    # the old sudo sed -i follow-up was a SECOND privileged write on the
    # agent-owned destination; a link swapped in the window between the two
    # would disclose a root-readable file into the agent config.
    _oc_install_agent_config() {
        # Named-cause mktemp guard (#479 a F18, the config.sh git-config
        # #431 twin): install-core runs set -eu — a raw failure (dead
        # TMPDIR, full /tmp) aborted the install with only mktemp's own
        # diagnostic, the interrupted action unnamed. ui_error does not
        # exit; return 1 keeps the rc contract of the propagation block
        # below (#371 A4R).
        _oic_tmp=$(mktemp) || {
            ui_error "mktemp failed (is \$TMPDIR writable?) — agent config NOT deployed"
            return 1
        }
        _tmp_track "$_oic_tmp"
        _oic_mode=off
        [ "$SECURE_GIT_CONFIG" = true ] && _oic_mode=on
        if ! agent_config_render \
            "$SCRIPT_DIR/opencode-permissions-kit-lib/templates/opencode.jsonc" \
            "$_oic_tmp" "$_oic_mode"; then
            rm -f "$_oic_tmp" || true
            return 1
        fi
        # Explicit rc propagation (issue #371 A4R): the trailing rm must
        # not mask staged_write's exit status for a future tested-context
        # caller — the calls are #1211-guarded cleanups (a failing rm
        # never ends the phase with rm's rc); the returns below carry
        # staged_write's rc alone.
        if staged_write 664 "$OPENCODE_USER:$OPENCODE_GROUP" "$_oic_tmp" \
            /home/opencode/.config/opencode/opencode.jsonc; then
            rm -f "$_oic_tmp" || true
            return 0
        else
            _oic_rc=$?
            rm -f "$_oic_tmp" || true
            return "$_oic_rc"
        fi
    }
    if ! agent_home_sane "$OPENCODE_USER" /home/opencode/.config/opencode; then
        ui_warn "the chain to /home/opencode/.config/opencode contains a symlink — agent config NOT (re)installed""\
 (user-managed; the kit never follows links in the agent home) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)."
        log "agent config skipped: symlink in the parent chain of /home/opencode/.config/opencode""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    elif [ -L /home/opencode/.config/opencode/opencode.jsonc ] &&
        [ -e /home/opencode/.config/opencode/opencode.jsonc ]; then
        # Leaf gates (issue #1217, the #1167 read-gate family; shaped by
        # pr-01301 a V1/V2 and pr-01301 b V1/V2): the classification legs
        # below, the kit-marker grep and the re-render backup all READ the
        # config leaf — a planted link whose TARGET EXISTS (any type:
        # [ -e ] follows the link) would classify or copy the target's
        # content, and a DIRECTORY target must never reach the fresh arm
        # (staged_write's [ -d ] refusal would abort the deploy phase
        # under set -e) nor the quiet custom-json keep below. Refuse the
        # read, skip loud, name the leaf and the recovery. A DANGLING
        # link falls through to the fresh arm (when no regular
        # opencode.json sits beside it — with one, the quiet custom-json
        # keep below applies, the link buying nothing over a plain json
        # file): there is nothing to read, and staged_write's mv replaces the
        # jsonc link (the pre-#1217 self-heal keeps working — the
        # adversarial principal cannot suppress the config permanently
        # with a dangling plant). The write side never needed a gate
        # (staged_write's mv replaces a link, never follows).
        ui_warn "the agent config leaf /home/opencode/.config/opencode/opencode.jsonc is a symlink whose target exists""\
 — agent config NOT (re)installed (the kit never reads through it).""\
 Remove the link (or replace it with your config) and re-run the install."
        log "agent config skipped: opencode.jsonc is a symlink whose target exists""\
 (user-managed; the kit never reads through it)"
    elif [ -L /home/opencode/.config/opencode/opencode.json ] &&
        [ -e /home/opencode/.config/opencode/opencode.json ]; then
        ui_warn "the agent config leaf /home/opencode/.config/opencode/opencode.json is a symlink whose target exists""\
 — agent config NOT (re)installed (the kit never reads through it).""\
 Remove the link (or replace it with your config) and re-run the install."
        log "agent config skipped: opencode.json is a symlink whose target exists""\
 (user-managed; the kit never reads through it)"
    elif [ ! -f /home/opencode/.config/opencode/opencode.jsonc ] &&
        [ ! -f /home/opencode/.config/opencode/opencode.json ]; then
        _oc_install_agent_config
        if [ "$SECURE_GIT_CONFIG" = true ]; then
            echo "Default config installed (opencode.jsonc) — .git/config blocked (soft)."
        else
            echo "Default config installed (opencode.jsonc)."
        fi
        log "opencode config installed: /home/opencode/.config/opencode/opencode.jsonc (secure_git=$SECURE_GIT_CONFIG)"
    elif [ -f /home/opencode/.config/opencode/opencode.jsonc ] &&
        ! grep -qE '^[[:space:]]*//[[:space:]]*_opencode_permissions_kit|"permission"' \
            /home/opencode/.config/opencode/opencode.jsonc; then
        # User-authored config (issue #372 I6): no kit marker (the
        # template carries one since this change; the grep is anchored
        # to its comment-line form — review a S6, #424: a config merely
        # MENTIONING the kit stays user-authored) and no permission
        # block (the legacy kit-config heuristic — configs written by
        # earlier kit versions). Neither present means the file is not
        # kit-managed — a hand-written config (kept untouched like a
        # custom opencode.json) or broken/unreadable content (kept too;
        # the copy replaces nothing either way — review a G2, #424).
        ui_detail "existing opencode.jsonc has no kit marker and no permission block""\
 — left untouched (user-authored or broken/unreadable content)"
        log "agent config kept: opencode.jsonc without kit marker or permission block (not overwritten)"
    elif [ -f /home/opencode/.config/opencode/opencode.json ] &&
        [ ! -f /home/opencode/.config/opencode/opencode.jsonc ]; then
        ui_detail "opencode.json exists — left untouched (custom user config)"
        log "opencode config kept: custom opencode.json (not overwritten)"
    else
        # Kit-managed opencode.jsonc already exists (re-install): the
        # file carries the kit marker or (legacy configs from earlier
        # kit versions) a permission block — the elif above keeps
        # everything else user-authored. The git choice above must not
        # be silently ignored: re-render from the template with the
        # chosen SECURE_GIT state — same semantics as `config.sh
        # git-config on|off` — with a backup of the previous file.
        # #1180 disposition: jsonc re-install backup — the elif chain's
        # grep above opens the classification window: a regular→FIFO
        # swap landing before the backup cp makes the root cp block on
        # the pipe (visible hang, Ctrl-C recovers). Accepted residual:
        # a standing FIFO never reaches this arm (the fresh-install arm
        # above matches first and its staged write replaces the pipe),
        # the operand is the agent's own home, and the window is one
        # spawn wide.
        if sudo cp /home/opencode/.config/opencode/opencode.jsonc "$BACKUP_DIR/opencode.jsonc-existing" 2>/dev/null; then
            _occ_bk="backup saved"
        else
            _bk_fail "opencode.jsonc-existing"
            _occ_bk="config backup FAILED — see Backup summary"
        fi
        _oc_install_agent_config
        if [ "$SECURE_GIT_CONFIG" = true ]; then
            ui_success "agent config re-applied — .git/config blocked (soft, $_occ_bk)"
        else
            ui_success "agent config re-applied — git allowed ($_occ_bk)"
        fi
        log "opencode config re-rendered with the chosen git setting""\
 (secure_git=$SECURE_GIT_CONFIG, backup attempt: $BACKUP_DIR/opencode.jsonc-existing — $_occ_bk)"
    fi

    # === Step 8b: Default-user config (self-update bypass protection) ===

    # opencode's self-updater / installer can re-add ~/.opencode/bin to PATH, so
    # 'opencode' would run the real binary as $DEFAULT_USER — bypassing the
    # wrapper and the 'opencode' user. Deploy a deny-* config for the default
    # user so that mode is completely locked down.
    DEFAULT_OC_DIR="$DEV_HOME/.config/opencode"
    DEFAULT_OC_CONF="$DEFAULT_OC_DIR/opencode.jsonc"
    sudo mkdir -p "$DEFAULT_OC_DIR"
    if [ -f "$DEFAULT_OC_CONF" ]; then
        # Default y with backup (0.0.43a F19, maintainer re-decision):
        # the deny-all config IS the self-update bypass protection —
        # Standard mode (SKIP_PROMPTS) installs it unconditionally, and
        # the interactive default must not silently skip it either. "yes"
        # is reversible (the previous config is kept as
        # opencode.jsonc_BAK_<timestamp>); declining stays the explicit
        # opt-out it always was.
        if [ "$SKIP_PROMPTS" = true ] ||
            ui_confirm "Default-user config $DEFAULT_OC_CONF already exists.""\
 Back it up as opencode.jsonc_BAK_<timestamp> and install the deny-all config?" "y"; then
            BAK_STAMP=$(date +%Y%m%d-%H%M%S)
            # Backup-name pre-gate (issue #1038): a directory planted at
            # the generated _BAK_ name absorbs the mv — the live config
            # nests INSIDE it, rc 0, "backed up" claimed while the file
            # is gone from its name. Fail-closed BEFORE the flip (the
            # install_deploy_library backup doctrine): the config stays
            # at its path, nothing is lost, the install aborts named.
            # The probe rides the write's authority (sudo test — the
            # #164 rule, #1036 a V3).
            if sudo test -d "$DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"; then
                # Display twin (#1165 S4 rider, issue #1295): DEFAULT_OC_DIR
                # rides the un-gated getent home (install_dev_home_resolve),
                # so a control byte in the root-owned passwd db reaches this
                # row's interpolation. The refusal row shows the sanitized
                # copy; the raw path stays every operand (the sudo test
                # probe, the backup mv, the log row — the log arm is the
                # log() channel scrub's, #1076 pr 1).
                _oc_dir_disp="$(printf '%s' "$DEFAULT_OC_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_error "cannot back up the default-user config — a directory sits at""\
 $_oc_dir_disp/opencode.jsonc_BAK_$BAK_STAMP: install aborted — the existing""\
 config is left untouched (deny-all update not applied); earlier install steps""\
 have already applied changes"
                log "default-user config backup aborted: a directory sits at $DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"
                exit 1
            fi
            sudo mv "$DEFAULT_OC_CONF" "$DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"
            ui_success "default-user config backed up: $DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"
            log "default-user config backed up: $DEFAULT_OC_DIR/opencode.jsonc_BAK_$BAK_STAMP"
        else
            ui_warn "existing default-user config kept — deny-all protection NOT installed"
        fi
    fi
    if [ ! -f "$DEFAULT_OC_CONF" ]; then
        # Atomic deploy (#482 F19, staged_write — the WRITE shape of the
        # agent config in Step 8a; its agent_home_sane chain gate does
        # NOT apply here — the deny-all arms keep the documented dev-home
        # trust (#497 a S1), a deliberate carve-out decided in
        # staged-write.sh's dev_home_sane docstring, not a blanket
        # dev-home trust): a plain cp killed
        # mid-write leaves a TRUNCATED deny-all config that this
        # only-if-absent gate then reads as existing — the protection
        # silently inactive until the next INSTALL heals it (the backup
        # arm above, default y; the update twin leaves existing files
        # untouched, so update never heals, #497 a Q1). staged_write
        # flips content, owner and mode in via one mv, closing the
        # truncation window itself; a bare call aborts under set -e
        # (#371 A4R contract).
        staged_write 664 "$DEFAULT_USER:$OPENCODE_GROUP" \
            "$SCRIPT_DIR/opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc" \
            "$DEFAULT_OC_CONF"
        ui_success "deny-all config installed for default user: $DEFAULT_OC_CONF"
        log "deny-all config installed for default user: $DEFAULT_OC_CONF"
    fi

    # === Step 8c: TUI mode display (internal/records/_archive/design/plan-ui-tui-opencode.md) ============
    # Two HOME-keyed effects, no env transport (sudo's env_reset rewrites
    # HOME, the TUI loads its global config from $HOME):
    #   opencode user  -> kit tui.json registers the mode plugin (text row
    #                     in app_bottom: "opencode-permissions-kit Mode:
    #                     with ddev/docker" / "no ddev/docker", live from
    #                     install.conf). The user's own theme choice is
    #                     NEVER touched (no theme key anywhere).
    #   default user   -> red opencode-danger theme (the bypass warning:
    #                     running the ORIGINAL opencode binary as yourself
    #                     defeats the kit's UID separation; deny-all still
    #                     guards, the red is the visible amplifier).
    # The tui.json files deployed here carry the _opencode_permissions_kit
    # marker and are marker-gated: the kit writes a tui.json only when it
    # is absent or still carries the marker — a user-authored file
    # WITHOUT the marker is kept untouched. Note the flip side: edits to
    # the deployed kit-written file keep the marker and are REFRESHED by
    # the next install/update (take ownership by removing the marker —
    # same semantics as the agent config's marker gate above; the
    # default-user deny-all below is backup-and-replace by design). The
    # danger THEME file carries NO marker (#661 P6, comment truth): the
    # gate below checks the sibling tui.json's marker and then copies the
    # theme UNCONDITIONALLY — a hand-customized deployed danger theme is
    # overwritten on the next install/update. Deliberate: the bypass
    # warning look stays current, and the design record accepted user
    # theme changes losing the warning styling (deny-all still guards).
    OC_TUI_DIR="/home/$OPENCODE_USER/.config/opencode"
    OC_TUI_CONF="$OC_TUI_DIR/tui.json"
    # Chain gate BEFORE mkdir -p (review 0.0.39h F2): the [ -L ] gate below
    # checks the destination NAME only — a linked PARENT (~/.config or
    # ~/.config/opencode, agent-replaceable) passes `sudo mkdir -p` silently
    # and would redirect the staged_write mv into the link target. Skip
    # loudly (user-managed). The gate includes the .config/opencode leaf:
    # mkdir -p through a linked leaf redirects the write the same way.
    if ! agent_home_sane "$OPENCODE_USER" "$OC_TUI_DIR"; then
        ui_detail "the chain to $OC_TUI_CONF contains a symlink — TUI mode display NOT installed""\
 (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
        log "tui mode display skipped: symlink in the chain to $OC_TUI_CONF — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    else
        sudo mkdir -p "$OC_TUI_DIR"
        # A symlink at the destination is user structure (dotfile setups): never
        # written through (root cp/chown would follow it — 0.0.39g S1), never
        # silently destroyed — same user-managed policy as an unmarked tui.json.
        if [ -L "$OC_TUI_CONF" ]; then
            ui_detail "existing $OC_TUI_CONF is a symlink — TUI mode display NOT installed (user-managed link)"
            log "tui mode display skipped: $OC_TUI_CONF is a symlink (user-managed)"
        elif [ ! -f "$OC_TUI_CONF" ] || grep -q '"_opencode_permissions_kit"' "$OC_TUI_CONF" 2>/dev/null; then
            staged_write 664 "$OPENCODE_USER:$OPENCODE_GROUP" "$LIBDIR/tui/tui.json" "$OC_TUI_CONF"
            ui_success "TUI mode display installed for $OPENCODE_USER: $OC_TUI_CONF (plugin row in the TUI footer)"
            log "tui mode display installed: $OC_TUI_CONF"
        else
            ui_detail "existing $OC_TUI_CONF kept — TUI mode display NOT installed (user-managed file)"
        fi
    fi

    DEFAULT_TUI_CONF="$DEFAULT_OC_DIR/tui.json"
    DEFAULT_THEME_DIR="$DEFAULT_OC_DIR/themes"
    if ! dev_home_sane "$DEV_HOME" "$DEFAULT_THEME_DIR"; then
        # Dev-side belt (issue #960 — the twin of the agent arm above):
        # a whole-home row's persisted baseline keeps the agent
        # group-write over the developer home (pre-#1210 registrations;
        # later rows are refused or skipped since #1210), so the dev
        # side carries the same planted-link risk as the agent side. Why the walker exists and
        # where the trust boundary stays: staged-write.sh's
        # dev_home_sane docstring. Chain gate BEFORE mkdir -p (the
        # 0.0.39h F2 shape — a linked parent passes `sudo mkdir -p`
        # silently and redirects every write below it), leaf skips for
        # the two destination names (the marker grep on a symlinked
        # tui.json follows the link and would pass the gate).
        ui_detail "the chain to $DEFAULT_THEME_DIR contains a symlink — danger theme NOT installed (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
        log "tui danger theme skipped: symlink in the chain to $DEFAULT_THEME_DIR — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    elif [ -L "$DEFAULT_TUI_CONF" ]; then
        ui_detail "existing $DEFAULT_TUI_CONF is a symlink — danger theme NOT installed (user-managed link)"
        log "tui danger theme skipped: $DEFAULT_TUI_CONF is a symlink (user-managed)"
    elif [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then
        ui_detail "existing $DEFAULT_THEME_DIR/opencode-danger.json is a symlink — danger theme NOT installed""\
 (user-managed link)"
        log "tui danger theme skipped: $DEFAULT_THEME_DIR/opencode-danger.json is a symlink (user-managed)"
    elif [ ! -f "$DEFAULT_TUI_CONF" ] || grep -q '"_opencode_permissions_kit"' "$DEFAULT_TUI_CONF" 2>/dev/null; then
        sudo mkdir -p "$DEFAULT_THEME_DIR"
        # The destination writes route through staged_write (issue #1026
        # S1 — the mkcert CA legs' shape): GNU cp writes THROUGH a
        # destination symlink (leaves the link a link, overwrites the
        # pointed file's content — probed 2026-12-09), so a link swapped
        # into the gate→cp window would take the kit-constant theme
        # content at an attacker-chosen path. staged_write's mv REPLACES
        # a planted link instead of following it (the 0.0.39g S1
        # contract); the leaf POLICY (a user-managed link is skipped,
        # never destroyed) is decided by the [ -L ] checks above — the
        # agent-side twin's exact shape (the OC_TUI_CONF arm above).
        staged_write 664 "$DEFAULT_USER:$OPENCODE_GROUP" \
            "$LIBDIR/tui/opencode-danger.theme.json" "$DEFAULT_THEME_DIR/opencode-danger.json"
        staged_write 664 "$DEFAULT_USER:$OPENCODE_GROUP" \
            "$LIBDIR/tui/tui-danger.json" "$DEFAULT_TUI_CONF"
        # Exec-time re-walk (the .config/.agents sibling idiom, pr-00429
        # a C3 — the #267 L5 shape): the chain + leaf gates above precede
        # sixteen sudo spawns (mkdir, two staged_write calls at six each,
        # then the ownership acts), and while a whole-home row's
        # persisted baseline stands (issue #960; refused/skipped since
        # #1210) the dev home is agent-writable — a link
        # swapped into that window dereferences under the ownership acts
        # below, and a swap on a chain COMPONENT redirects the staged
        # writes themselves into the planted target (rename follows
        # linked components — probed 2026-12-10), landing kit-constant,
        # owner-correct files there — a residual the re-walk cannot
        # undo. Re-walk chain + both leaves immediately before the acts;
        # on a trip skip loudly — the staged files arrive owner-correct
        # (mode and owner applied on the staged file), what stays
        # un-owned is the mkdir-created themes dir, and the re-run — the
        # migration baseline's trip shape (pr-00429 b D1) — is the
        # remedy once the plant is gone.
        # The chowns carry -h besides (the tui-plugin idiom, issue #968
        # W9): a link swapped inside the residual recheck→act instant is
        # relabeled ITSELF (lchown), never the dereferenced target — a
        # plain chown dereferences its operand (measured 2026-12-09);
        # -h pins the lchown explicitly. chmod has no no-dereference
        # flag (measured, pr-00429 a C2) — its only pairing is the
        # re-walk. The acts stay TARGETED (issue #995 W9): the
        # recursion of a `chown -h -R` over the themes dir re-owned
        # every pre-existing custom theme in it — the agent group
        # gains whatever those file modes grant (a group-writable
        # theme hands over write access; ownership mutates either
        # way) against the user-managed policy. Measured (GNU
        # chown, default -P): a linked operand is lchowned ITSELF and
        # never descended, but the recursion over a real operand dir
        # re-owns every file inside — re-owned now are the themes dir
        # inode (by kit design, so the developer manages their own
        # themes) and the two kit-written files (staged_write plus the
        # belt legs below); pre-existing custom themes keep their
        # owners. A run from an older kit vintage may already have
        # re-owned custom themes; the original owners are unknowable,
        # that damage cannot be undone here — this run stops applying it.
        if ! dev_home_sane "$DEV_HOME" "$DEFAULT_THEME_DIR" ||
            [ -L "$DEFAULT_TUI_CONF" ] ||
            [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then
            # Display twin (issue #1295, the S4 rider): DEFAULT_THEME_DIR
            # composes over the un-gated getent home, so a control byte in
            # the root-owned passwd db reaches this row's interpolation. The
            # trip row shows the sanitized copy; the raw path stays every
            # operand (the re-walk probes, the chown/chmod acts, the log
            # row — the log arm is the log() channel scrub's, #1076 pr 1).
            _theme_dir_disp="$(printf '%s' "$DEFAULT_THEME_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_detail "a chain component or destination leaf turned into a symlink mid-step""\
 — danger theme staged but the themes dir ownership was NOT applied (user-managed);""\
 re-run the install to normalize $_theme_dir_disp (the symlink must go first)"
            log "tui danger theme: exec-time re-walk tripped after the staged writes""\
 — dir ownership skipped for $DEFAULT_THEME_DIR"
        else
            sudo chown -h "$DEFAULT_USER:$OPENCODE_GROUP" -- "$DEFAULT_THEME_DIR"
            sudo chown -h "$DEFAULT_USER:$OPENCODE_GROUP" -- "$DEFAULT_TUI_CONF"
            sudo chmod 664 "$DEFAULT_TUI_CONF" "$DEFAULT_THEME_DIR/opencode-danger.json"
            ui_success "danger theme installed for $DEFAULT_USER: red warning look when the original binary runs as you"
            log "tui danger theme installed: $DEFAULT_TUI_CONF"
        fi
    else
        ui_detail "existing $DEFAULT_TUI_CONF kept — TUI mode display NOT installed (user-managed file)"
    fi

    # opencode 2.x (issue #80): the TUI discovers local CLI plugins as
    # DIRECTORIES under ~/.config/opencode/plugins/<name>/ whose tui entrypoint
    # (tui.tsx) is resolved by the host — file paths in cli.json `plugins` are
    # deliberately skipped by the reconciliation, so registering there does
    # nothing. Register the kit-mode-2x.tsx port as a symlinked plugin dir for
    # both users: LIBDIR stays the single source of truth (opk update swaps
    # the file, the TUI's file watcher reloads it). Any file-path kit entries
    # an earlier kit version may have written into cli.json are inert and get
    # unregistered. The tui.json deployment above stays: it is inert under
    # 2.x and makes a later 1.x binary swap work instantly.
    if [ "$OPENCODE_MAJOR" = 2 ]; then
        # Honest closing row (issue #371 A6 + I2/H2): the per-user skip
        # arms (rc 2/3) print their own notes — the old unconditional
        # "registered (both users)" success line claimed registration
        # even when every user was skipped.
        _oc_tps_ok=0
        for _oc_dir_user in "/home/$OPENCODE_USER/.config/opencode:$OPENCODE_USER" "$DEFAULT_OC_DIR:$DEFAULT_USER"; do
            _oc_user_dir="${_oc_dir_user%%:*}"
            _oc_dir_owner="${_oc_dir_user#*:}"
            # Shared per-user sync (sh/tui-plugin.sh): gates + plugin dir +
            # symlink + chowns + inert-entry unregister. Skip reasons are
            # logged by the helper; rc 2/3 surface as user-managed notes,
            # rc 1 aborts like the former inline body did under set -e.
            # Explicit if/elif (0.0.41f C2): a bare `[ … ] && ui_detail`
            # tail would leak status 1 into the loop and make a future
            # reorder silently abort the install.
            if tui_plugin_sync_user "$OPENCODE_MAJOR" "$_oc_user_dir" "$_oc_dir_owner" \
                "$OPENCODE_GROUP" "$LIBDIR" "$OPENCODE_USER" "$DEV_HOME"; then
                _oc_tps_ok=$((_oc_tps_ok + 1))
            else
                _oc_tps_rc=$?
                if [ "$_oc_tps_rc" -eq 1 ]; then
                    ui_error "TUI plugin registration failed for $_oc_user_dir — aborting."
                    exit 1
                elif [ "$_oc_tps_rc" -eq 2 ]; then
                    ui_detail "the chain to $_oc_user_dir contains a symlink""\
 — TUI plugin registration skipped (user-managed) — or the home-sane gate was unavailable""\
 (staged-write.sh incomplete — fix: sudo opk update)"
                elif [ "$_oc_tps_rc" -eq 3 ]; then
                    ui_detail "a user-managed shape at $_oc_user_dir/plugins""\
 (a symlink, or a planted directory at the entrypoint name — see the log)""\
 — TUI plugin registration skipped"
                fi
            fi
        done
        if [ "$_oc_tps_ok" -eq 2 ]; then
            ui_success "TUI mode display registered for opencode 2.x: plugins/opencode-permissions-kit/tui.tsx (both users)"
            log "tui mode registered for 2.x: plugin dir + symlink (kit-mode-2x.tsx)"
        elif [ "$_oc_tps_ok" -eq 1 ]; then
            ui_detail "TUI mode display registered for one user only — the other was skipped (see the note above)"
            log "tui mode registered for 2.x: one user, the other skipped (user-managed)"
        fi
    fi

    # === Step 9: Clean stale runtime state ===
    sudo rm -rf /run/opencode-permissions-kit 2>/dev/null || true
}
