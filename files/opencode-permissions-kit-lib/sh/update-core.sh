# shellcheck shell=sh
# opencode permissions kit -- update-core.sh
#
# The update run's phase logic (issue #346, wave 2): every phase section
# of management/update.sh as a function — pure code movement, output
# byte-identical. Sourced (never executed) by update.sh, checkout-first;
# POSIX sh, no top-level side effects beyond definitions, comments and
# two variable defaults (UPD_BACKUP_ROOT/UPD_BACKUP_DIR — pr-00429 a
# C6: assignments into the caller's namespace, no output, no
# filesystem ops; the "definitions only" wording of the sourcing
# purity pin covers output/rc and these defaults are its documented
# exception).
# The functions run in the CALLER's shell under its `set -eu`: they read
# the globals update.sh's main flow sets (YES, REFRESH, BINARY_UPDATE,
# ONLY_BINARY, BINARY_PATH, UPGRADE_MAJOR, UPGRADE_VERSION, VERSION,
# KIT_BRANCH, LIBDIR, CONFDIR, PROJECTS_CONF, FILES_ROOT, INSTALL_CONF,
# DEFAULT_USER, DEFAULT_HOME, OPENCODE_USER, NEW_OPENCODE_GROUP) and call
# the entry's helpers (ui_* from sh/ui.sh, log from sh/log.sh, die,
# _tmp_track) plus the shared libs update.sh sources before the phases
# (lib_deploy, sudoers_deploy, copy_file_atomic, copy_binary_atomic,
# kit_link_owned, secure_binary, staged_write, agent_home_sane,
# tui_plugin_sync_user).
# update.sh sequences the sections in run order; cross-phase state stays
# global by design: update_binary_resecure sets SYSTEM_BIN/BINARY_GROUP
# (read by the helpers below it and update_binary_upgrade), and
# update_finalize_ddev_stamp sets NEW_DDEV_VERSION (read by
# update_finalize_install_conf's re-stamp).

# --- kit re-deploy sections (update.sh skips this whole area under --only-binary)

# update_backup_dir: durable recovery-material root for THIS update run
# (#376 B5 + the round-b B3 rider; the #370 a I1 loss class): everything
# the update may need to undo itself lives under
# /var/backups/opencode-permissions-kit/update-<ts> — the old binary
# backup was a volatile mktemp under /tmp (reboot/tmpfs wipe destroyed
# the only restore material of a FAILED upgrade), and the library
# re-deploy had no tree-level rollback at all. The shared base root
# follows install-core's #370 a I1 doctrine (readable timestamp, umask
# mode); the update-<ts> LEAF is created mode 700 — it gates the
# recovery material. UPD_BACKUP_ROOT is an env override for the unit
# sandbox (the DDEV_MIG_BACKUP_ROOT pattern — suites cannot create
# under /var/backups); created lazily on first use; a same-second
# rerun gets a PID suffix instead of clobbering.
UPD_BACKUP_ROOT="${UPD_BACKUP_ROOT:-/var/backups/opencode-permissions-kit}"
UPD_BACKUP_DIR=""
update_ensure_backup_dir() {
    [ -n "$UPD_BACKUP_DIR" ] && return 0
    # Named-cause mkdir guards (#364 class, the #1141 backup-dir family):
    # both arms used to return rc 1 with no row — the callers rendered
    # their own consequence rows, but the cause (which mkdir, which path)
    # was invisible. Every arm now names its cause before the return.
    mkdir -p "$UPD_BACKUP_ROOT" 2>/dev/null || {
        _ubdr_disp="$(printf '%s' "$UPD_BACKUP_ROOT" | tr -c 'A-Za-z0-9_./-' '?')"
        echo "  error: cannot create the update backup root $_ubdr_disp""\
 (disk full? not writable?) — update backup unavailable" >&2
        return 1
    }
    _ubd_dir="$UPD_BACKUP_ROOT/update-$(date +%Y%m%d-%H%M%S)"
    [ -e "$_ubd_dir" ] && _ubd_dir="$_ubd_dir.$$"
    # The idempotence flag is assigned only once the dir exists
    # (pr-00429 a B3): a transient mkdir failure must not poison later
    # same-run calls into rc 0 over a nonexistent dir (the binary arm's
    # mkdir -p would then resurrect intermediates at umask mode).
    mkdir -m 700 "$_ubd_dir" 2>/dev/null || {
        # Display twin, re-derived in the arm (#1076 pr 2 discipline);
        # the name matches the other UPD_BACKUP_DIR render sites.
        _ubd_disp="$(printf '%s' "$_ubd_dir" | tr -c 'A-Za-z0-9_./-' '?')"
        echo "  error: cannot create the update backup dir $_ubd_disp""\
 (disk full? not writable?) — update backup unavailable" >&2
        return 1
    }
    UPD_BACKUP_DIR="$_ubd_dir"
    log "update backup dir created: $UPD_BACKUP_DIR"
    return 0
}

update_redeploy_library() {
    # --- re-deploy library files (skipped by --only-binary) ------------------------

    ui_section "Re-deploying library files"

    # Display twin (#1076 pr 2, the Tier-B echo family — this file's class
    # comment): $LIBDIR is kit-computed (the deployed library root). A4
    # (the path charset strip), echo-side byte-safe (A4 masks backslash,
    # the #1083 a A1 dash-echo hazard); a live hostile value enters only
    # via assignment drift; no fallback — a tr failure dies loud under
    # set -e (the b-S1 accepted shape, #1088). Hoisted: every library row
    # below renders it. The raw value stays every operand.
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"

    # Tree-level rollback (#376 B5, review #370 a B5): lib_deploy is
    # atomic PER ENTRY only — a failed or interrupted deploy leaves a
    # mixed old/new library set behind, previously healed solely by
    # re-running update (the binary path has had backup+restore since
    # #370). Back the whole deployed tree up first (durable — see
    # update_ensure_backup_dir); a backup that cannot be produced
    # aborts BEFORE anything is touched (fail-closed, the binary
    # path's pre-upgrade-backup doctrine at work below). On a FAILED
    # deploy the mixed tree is moved aside (kept for inspection, no
    # rm -rf of a live path) and the pre-update tree is restored.
    if ! update_ensure_backup_dir ||
        { [ -d "$LIBDIR" ] && ! cp -a "$LIBDIR" "$UPD_BACKUP_DIR/lib"; }; then
        die "cannot back up the current library tree ($_lib_disp) before re-deploying — update aborted, nothing changed"
    fi
    # Deploy via the shared manifest (sh/deploy-lib.sh): the single source
    # of truth for what ships into $LIBDIR — layout, file set and modes
    # live there, enforced against the fetch lists by test-kit-files. The
    # browser-bridge stand-in tree + wsl.conf carrier are re-applied below,
    # after the library is in place.
    if ! lib_deploy "$FILES_ROOT" "$LIBDIR"; then
        if [ -d "$UPD_BACKUP_DIR/lib" ]; then
            _ulb_failed="$UPD_BACKUP_DIR/lib-failed.$$"
            # Generated-name pre-gate (issue #1038, the install twin's
            # shape): a directory planted at the predictable
            # lib-failed.$$ name absorbs the mv — rename(2) nests the
            # tree INSIDE it and returns 0, the run would claim the
            # mixed state was moved aside. [ -d ] refuses exactly that
            # case (a file at the name already fails the mv rc 1, the
            # else arm below); the trip lands in the manual-restore arm.
            if [ ! -d "$_ulb_failed" ] &&
                mv "$LIBDIR" "$_ulb_failed" 2>/dev/null &&
                cp -a "$UPD_BACKUP_DIR/lib" "$LIBDIR"; then
                ui_warn "library re-deploy FAILED — previous library tree restored"
                # Display twin (#1076 pr 2 — the _lib_disp class comment;
                # A4): the generated name is kit-computed ($_ulb_failed =
                # $UPD_BACKUP_DIR + /lib-failed.$$); per-site twin.
                _ulb_disp="$(printf '%s' "$_ulb_failed" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_detail "the mixed tree is kept for inspection: $_ulb_disp"
                log "lib_deploy failed; library tree restored from $UPD_BACKUP_DIR/lib (mixed state: $_ulb_failed)"
            else
                ui_warn "library re-deploy FAILED and the automatic restore did not complete"
                # Display twin (#1076 pr 2 — the _lib_disp class comment;
                # A4): paste-duty restore rows — $UPD_BACKUP_DIR resolves
                # through update_ensure_backup_dir (the /var/backups
                # default root — UPD_BACKUP_ROOT env-overridable for the
                # unit suites — + a date stamp), so its twin re-derives
                # here (after the gate, before the render). No fallback:
                # a tr failure dies loud under set -e (b-S1).
                _ubd_disp="$(printf '%s' "$UPD_BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
                ui_warn "the pre-update tree is recoverable at $_ubd_disp/lib — restore manually:"
                ui_warn "  sudo cp -a $_ubd_disp/lib/. $_lib_disp/"
                log "lib_deploy failed; AUTOMATIC RESTORE INCOMPLETE, manual material: $UPD_BACKUP_DIR/lib"
            fi
        else
            ui_warn "library re-deploy FAILED — no pre-update backup existed (fresh deploy)"
            log "lib_deploy failed; no rollback material existed"
        fi
        die "library re-deploy failed — update aborted"
    fi

    # --- old-layout cleanup (0.0.29 streamline, internal/records/streamline.md §5) --------
    # Remove the union of pre-0.0.29 deployed paths after the new layout is in
    # place. Idempotent rm -f — covers every historical location since 0.0.14.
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
        # Same failure discipline as the install twin's prune (pr-891 a
        # F1): a dangling symlink fails [ -e ], a failed rm must warn.
        if [ -e "$_opk_old" ] || [ -L "$_opk_old" ]; then
            # Display twin (#1076 pr 2 — the _lib_disp class comment; A4):
            # the retired-path literals derive from $LIBDIR; per-iteration
            # twin (assignment drift).
            _opk_old_disp="$(printf '%s' "$_opk_old" | tr -c 'A-Za-z0-9_./-' '?')"
            if sudo rm -f "$_opk_old" 2>/dev/null; then
                ui_detail "removed old file: $_opk_old_disp"
            else
                ui_warn "could not remove old file: $_opk_old_disp — remove it yourself"
                log "old-layout cleanup FAILED for $_opk_old"
            fi
        fi
    done
    ui_success "library re-deployed: $_lib_disp"
    log "library re-deployed: $LIBDIR (old-layout cleanup applied)"
}

update_redeploy_wsl_bridge() {
    # --- WSL browser bridge (issues #91, #100) -------------------------------------
    # (Re)apply the stand-in tree and strip the legacy 0.0.36 section (kit-owned
    # regression cleanup). The /etc/wsl.conf carrier is NEVER written here —
    # the kit does not edit wsl.conf implicitly (internal/records/wsl-conf-consent.md);
    # the user opts in via 'sudo opk wsl-add-opencode-1-fix'. An existing
    # carrier stays untouched and keeps working.
    # First-wins lookup (#211 a F5, wsl-browser-bridge site): the old
    # back-to-back sourcing let the deployed LIBDIR copy override the
    # checkout copy — the documented "prefer the checkout vintage" was
    # inverted in code. Sibling shape: config.sh's helper lookups.
    # Inherited-state wipe (#746 a B2): the marker below must reflect
    # THIS run's sourcing only — an exported _upd_bb_sourced from the
    # invoking environment must never open the xdg removal arm
    # (update_redeploy_xdg_shim reads it later in the same run).
    _upd_bb_sourced=0
    # Invocation isolation (#746 b D1): shell functions persist — a
    # fail-safe stub armed by an earlier call of this function would
    # survive into this one and satisfy the probe check below with the
    # stub itself. Unset it so every invocation re-derives the probe
    # from THIS run's sourcing (probed: second call with no candidates
    # left the stub standing and flipped the marker to 1 pre-fix).
    unset -f xdg_open_real_exists 2>/dev/null || true
    for cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh" "$LIBDIR/sh/wsl-browser-bridge.sh"; do
        # -r joins -f (#946, the sibling-loop shape; #1226 a S3).
        if [ -f "$cand" ] && [ -r "$cand" ]; then
            . "$cand"
            break
        fi
    done
    command -v browser_bridge_is_wsl >/dev/null 2>&1 || browser_bridge_is_wsl() { return 1; }
    # Guard, not a mutator path (#211 b W22): unreachable in silence — the
    # is_wsl stub above keeps the re-apply block below closed when the lib
    # is missing from both lookup sites.
    command -v browser_bridge_install >/dev/null 2>&1 || browser_bridge_install() { :; }
    # Same fail-safe direction for the CRLF-tolerant carrier probe (#968
    # W12): a pre-probe vintage lib without the helper reads as "no
    # carrier" — the wording arms suggest the fix, never claim "fully
    # active" over an unprobed conf.
    command -v browser_bridge_carrier_present >/dev/null 2>&1 || browser_bridge_carrier_present() { return 1; }
    # Real-lib marker (#681 site 2, hardened #746 a B1): set ONLY when
    # the sourced lib actually DEFINED the never-shadow probe. The
    # command -v here runs BEFORE the fail-safe stub below arms, so it
    # can only see a definition the sourcing loop brought in — a
    # pre-probe-vintage bridge file leaves the marker at 0 and the xdg
    # removal arm closed (the stub's rc 0 must never pair with marker=1).
    if command -v xdg_open_real_exists >/dev/null 2>&1; then
        _upd_bb_sourced=1
    fi
    # Fail-safe stub (#211 a F7): if the never-shadow probe itself is
    # unavailable (wsl-browser-bridge.sh missing from both lookup
    # sites, or a sourced vintage predating the probe), the call sites
    # below must err on the never-shadow side — rc 0 ("a real one might
    # exist") withholds a new shim instead of shadowing one. Since
    # #681 site 2 the stub governs ONLY that withhold arm: the removal
    # arm in update_redeploy_xdg_shim additionally requires the
    # _upd_bb_sourced marker (set above only for a real definition), so
    # a missing probe keeps a deployed shim instead of churning it (the
    # status.sh command -v wrap is the report-side sibling, 0.0.46a F4).
    command -v xdg_open_real_exists >/dev/null 2>&1 || xdg_open_real_exists() { return 0; }
    if browser_bridge_is_wsl; then
        # Failure-honest since 0.0.45c C4: browser_bridge_install propagates a
        # failed stand-in deploy or legacy strip — the old unconditional
        # success line reported "re-applied" even when nothing was written.
        if browser_bridge_install "$FILES_ROOT" "$LIBDIR"; then
            if browser_bridge_carrier_present; then
                ui_success "WSL browser bridge re-applied (carrier present — fully active)"
                log "wsl browser bridge re-applied: $LIBDIR/wsl (carrier present)"
            else
                ui_success "WSL browser bridge stand-in re-applied (no wsl.conf carrier)"
                ui_detail "enable the opencode 1.x login fix yourself (the kit does not edit /etc/wsl.conf):"
                ui_detail "  sudo opk wsl-add-opencode-1-fix"
                log "wsl browser bridge stand-in re-applied: $LIBDIR/wsl (carrier left to 'opk wsl-add-opencode-1-fix')"
            fi
        else
            ui_warn "WSL browser bridge: stand-in deploy or legacy wsl.conf strip FAILED"
            ui_detail "see the errors above; re-run the update or fix /etc/wsl.conf manually"
            log "wsl browser bridge re-apply FAILED (deploy/strip)"
        fi
    fi
}

update_redeploy_cli_links() {
    # --- re-link wrapper + cli dispatcher ------------------------------------------

    # Display twin (#1076 pr 2 — the _lib_disp class comment; A4,
    # echo-side): separate function, per-site twin of the same
    # kit-computed LIBDIR value.
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
    # Foreign-name gates (issue #933 S1 — install/update half of the
    # uninstall twin's un_link_owned rule, #662 S3): the bare ln -sf/rm
    # -f silently replaced a foreign REGULAR file at the name. Claim only
    # an absent or kit-owned name; anything foreign survives with a loud
    # skip row (the openchamber divergence-gate direction, 0.0.47a F1).
    if kit_link_owned /usr/local/bin/opencode; then
        _oc_wrapper_claimed=1
        sudo ln -sf "$LIBDIR/bin/opencode-as-opencode" /usr/local/bin/opencode
        ui_success "wrapper symlink refreshed: /usr/local/bin/opencode -> $_lib_disp/bin/opencode-as-opencode"
    else
        _oc_wrapper_claimed=0
        ui_warn "wrapper symlink NOT refreshed: /usr/local/bin/opencode is not kit-owned""\
 (or the ownership gate was unavailable) — left untouched"
        ui_detail "adopt the kit wrapper: move that file aside and re-run update"
        log "wrapper symlink SKIPPED: /usr/local/bin/opencode not kit-owned (or the ownership gate was unavailable)"
    fi
    if kit_link_owned /usr/local/bin/opk; then
        sudo ln -sf "$LIBDIR/bin/opk" /usr/local/bin/opk
        ui_success "cli symlink refreshed: /usr/local/bin/opk -> $_lib_disp/bin/opk"
    else
        ui_warn "cli symlink NOT refreshed: /usr/local/bin/opk is not kit-owned""\
 (or the ownership gate was unavailable) — left untouched"
        ui_detail "adopt the kit cli: move that file aside and re-run update"
        log "cli symlink SKIPPED: /usr/local/bin/opk not kit-owned (or the ownership gate was unavailable)"
    fi
    if kit_link_owned /usr/local/bin/opencode-permissions-kit; then
        # The rm's rc rides the row (#1254): a failed removal aborted the
        # update silently under set -eu, before any row printed —
        # non-fatal cleanup, warn and continue instead.
        if sudo rm -f /usr/local/bin/opencode-permissions-kit; then
            # "gone" not "removed" (pr-01307 a A1): the gate passes for an
            # ABSENT name too — rm -f is then a no-op; the wording rides
            # both arms honestly.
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
}

update_redeploy_xdg_shim() {
    # --- xdg-open fallback shim (open@11 login fix for opencode 1.18.33+/2.0.18+, #257) ---
    # gate serves the full 1.x line and 2.x < 2.0.32

    # Display twin (#1076 pr 2 — the _lib_disp class comment; A4,
    # echo-side): same kit-computed LIBDIR value, own function hoist.
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"

    # Position (#257): runs AFTER update_binary_upgrade in update.sh's
    # section order — the gate below reads the DEPLOYED binary's
    # version, so a downgrade + update re-deploys the shim in the same
    # run and an upgrade past the fix removes it.
    # Deploy only while no real xdg-open exists AND the binary still
    # needs the shim: opencode >= 2.0.32 handles a missing xdg-open
    # itself (upstream #52548, PR #56082; the 1.x line never got the
    # fix — xdg_shim_needed_for in sh/deploy-lib.sh, issue #257). Heal
    # the shadow case (a real one appeared since install -> the kit
    # stands back). Guards share the never-shadow probe with install.sh
    # (0.0.42d S1/C1): xdg_open_real_exists scans the whole PATH except
    # /usr/local/bin (our shim's slot) — a real xdg-open under
    # /usr/sbin or /snap/bin no longer gets shadowed.
    _xds_ver=$(opencode_version_line)
    _xds_maj=$(printf '%s' "$_xds_ver" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p')
    if [ -z "$_xds_maj" ] && printf '%s' "$_xds_ver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
        _xds_maj=1 # bare version line = 1.x, full-line anchored
    fi
    _xds_trip=$(printf '%s' "$_xds_ver" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    # Chain resolution (issue #974 sibling, the un_link_owned OR-rule):
    # the shim link is kit-owned when the canonical endpoint OR the
    # one-level target text names the shim — the bytes arm covers
    # symlinked LIBDIR parents (where -f canonicalizes away from the
    # literal) and the readlink-failure leg (library wipe). Both legs
    # re-derive at each arm: the stand-back leg may remove the link the
    # second leg would otherwise see.
    _xds_link="$(readlink -f /usr/local/bin/xdg-open 2>/dev/null || true)"
    _xds_bytes="$(readlink /usr/local/bin/xdg-open 2>/dev/null || true)"
    _xds_kit=0
    case "$_xds_link" in "$LIBDIR/bin/xdg-open") _xds_kit=1 ;; esac
    case "$_xds_bytes" in "$LIBDIR/bin/xdg-open") _xds_kit=1 ;; esac
    if ! xdg_shim_needed_for "${_xds_maj:-}" "$_xds_trip"; then
        # The binary opens without one — same stand-back as the
        # real-xdg heal below; only a kit-owned link is ever removed.
        if [ -L /usr/local/bin/xdg-open ] && [ "$_xds_kit" = 1 ]; then
            # The rm's rc rides the rows (#1254): a failed removal aborted
            # the update silently (set -eu), before the rows — the leftover
            # shim is stale but functional, warn and continue.
            if sudo rm -f /usr/local/bin/xdg-open; then
                ui_detail "xdg-open fallback removed: opencode ${_xds_trip} opens without one (>= $XDG_SHIM_FIX_VERSION)"
                log "xdg-open shim removed: opencode $_xds_trip >= $XDG_SHIM_FIX_VERSION needs no fallback"
            else
                ui_warn "xdg-open fallback could not be removed — left in place (stale; opencode opens without it)""\
 — remove by hand if unwanted"
                log "xdg-open shim removal FAILED: /usr/local/bin/xdg-open left in place"
            fi
        else
            log "xdg-open shim withheld: opencode ${_xds_trip:-<unparsed>} opens without one (>= $XDG_SHIM_FIX_VERSION)"
        fi
        return 0
    fi
    # Chain resolution (issue #974 sibling, the stand-back leg twin
    # above): a chained kit shim link is recognized as kit — re-linked
    # by the arms below would never fix it, and the heal/removal legs
    # never saw it (the maintenance dead-end). Same OR-rule legs, re-
    # derived at this arm (the stand-back leg may have removed the link).
    _xds_link="$(readlink -f /usr/local/bin/xdg-open 2>/dev/null || true)"
    _xds_bytes="$(readlink /usr/local/bin/xdg-open 2>/dev/null || true)"
    _xds_kit=0
    case "$_xds_link" in "$LIBDIR/bin/xdg-open") _xds_kit=1 ;; esac
    case "$_xds_bytes" in "$LIBDIR/bin/xdg-open") _xds_kit=1 ;; esac
    if [ -L /usr/local/bin/xdg-open ] && [ "$_xds_kit" = 1 ]; then
        # Removal needs the CONFIRMED probe (#681 site 2, hardened
        # #746 a B1): rc 0 alone is not proof — the never-shadow stub
        # answers rc 0 whenever the real probe is unavailable, and
        # removing a kit shim the deployed binary still needs (the 1.x
        # line) on a maybe is churn. The _upd_bb_sourced marker is set
        # in update_redeploy_wsl_bridge (which runs before this phase)
        # ONLY when the sourced lib defined the probe — checked before
        # the stub arms, so marker=1 means the real walker can answer;
        # without it the shim stays.
        if [ "${_upd_bb_sourced:-0}" = 1 ] && xdg_open_real_exists; then
            # The rm's rc rides the rows (#1254): a failed removal aborted
            # the update silently (set -eu), before the rows. A leftover
            # shim keeps /usr/local/bin's precedence over the real
            # xdg-open's PATH entry — the warn names the leftover without
            # an unconditional shadow claim (the never-shadow probe reads
            # existence, not order, so PATH order decides).
            if sudo rm -f /usr/local/bin/xdg-open; then
                ui_detail "xdg-open fallback removed: a real xdg-open on PATH took over"
                log "xdg-open shim removed: real xdg-open present on PATH"
            else
                ui_warn "xdg-open fallback could not be removed — left in place (it wins PATH""\
 over the real xdg-open unless that sits in an earlier entry); remove by hand"
                log "xdg-open shim removal FAILED: /usr/local/bin/xdg-open left in place"
            fi
        else
            ui_detail "xdg-open fallback active: /usr/local/bin/xdg-open -> $_lib_disp/bin/xdg-open"
            log "xdg-open shim active: /usr/local/bin/xdg-open"
        fi
    elif ! [ -e /usr/local/bin/xdg-open ] && ! [ -L /usr/local/bin/xdg-open ] &&
        ! xdg_open_real_exists; then
        sudo ln -s "$LIBDIR/bin/xdg-open" /usr/local/bin/xdg-open
        ui_success "xdg-open fallback installed: /usr/local/bin/xdg-open -> $_lib_disp/bin/xdg-open"
        log "xdg-open shim symlink: /usr/local/bin/xdg-open -> $LIBDIR/bin/xdg-open"
    fi
}

update_redeploy_sudoers() {
    # --- re-deploy sudoers -------------------------------------------------------

    # Shared pipeline (sh/sudoers-deploy.sh): charset gate, render, visudo
    # validation BEFORE anything is deployed, install mode 440, sudoers.d
    # link, legacy-name cleanup.
    if [ -f "$FILES_ROOT/opencode-permissions-kit-lib/templates/sudoers.template" ]; then
        sudoers_deploy "$FILES_ROOT/opencode-permissions-kit-lib/templates/sudoers.template" "$DEFAULT_USER" ||
            die "sudoers re-deploy failed — nothing was re-deployed (user '$DEFAULT_USER')."
        ui_success "sudoers re-deployed + validated (DEFAULT_USER=$DEFAULT_USER)"
        log "sudoers re-deployed (DEFAULT_USER=$DEFAULT_USER)"
    else
        # Conservative skip (0.0.41f S2): the existing validated sudoers stays
        # active — near-unreachable (fetch list + heal guarantee the file),
        # but the skip must not be silent. pr-00263 a F7: log() alone is the
        # no-op stub when log.sh is missing from both roots — the skip also
        # needs a terminal line.
        ui_detail "sudoers re-deploy skipped: template missing (existing sudoers kept)"
        log "sudoers re-deploy skipped: template missing from $FILES_ROOT (existing sudoers kept)"
    fi
}

update_redeploy_umask() {
    # --- re-deploy umask profile -------------------------------------------------

    if [ -f "$FILES_ROOT/etc/umask.sh" ]; then
        # 0.0.49b C1: atomic re-deploy — a plain in-place cp killed
        # mid-write leaves a truncated profile with intact mode bits,
        # sourced at every login (the #163 class on a protection layer).
        # Same shape as the lib deploys (0.0.49a W2): sibling temp in the
        # target dir, mode 644 before the mv.
        copy_file_atomic "$FILES_ROOT/etc/umask.sh" \
            /etc/profile.d/opencode-permissions-kit-umask.sh 644 ||
            die "umask profile re-deploy failed (atomic deploy)"
        # No legacy pre-0.0.10 name cleanup anymore (#681 site 1): the old
        # name is not kit-namespaced and its cohort can never reach a
        # modern update (refuses pre-0.0.29) — see un_umask_remove.
        ui_success "umask profile re-deployed"
        log "umask profile re-deployed: /etc/profile.d/opencode-permissions-kit-umask.sh"
    else
        # Conservative skip, loud like the sudoers twin above (0.0.41f S2
        # shape, #211 a F6): near-unreachable (fetch list + heal guarantee
        # the file), but the skip must not be silent — an update that
        # quietly dropped a protection-layer deploy is undebuggable.
        # pr-00263 a F7: terminal line too (log() alone degrades to the
        # no-op stub when log.sh is missing from both roots).
        ui_detail "umask profile re-deploy skipped: source file missing (existing profile kept)"
        log "umask profile re-deploy skipped: $FILES_ROOT/etc/umask.sh missing (existing profile kept)"
    fi
}

update_redeploy_openchamber() {
    # --- OpenChamber policy pin (issue #154) ---------------------------------------
    # Re-apply only when the install opted in (install.conf
    # OPENCHAMBER_POLICY=yes — read above). A policy.json without the opt-in
    # is admin-owned and never touched here; without the opt-in the file is
    # also never created (opt-in only, see the design record).
    # 0.0.47a F1: the re-apply is additionally gated on the file still being
    # kit-shaped (byte-identical to the one-liner the kit writes) — a file the
    # admin extended or replaced is NEVER overwritten; the skip is loud.
    # Issue #164: the presence probe runs at the write's authority (sudo) —
    # an admin 0700 /etc/openchamber must not read as "absent" to a direct
    # non-root run and slip the branch into the sudo write.
    if [ "${OPENCHAMBER_POLICY:-}" = "yes" ]; then
        _oc_expected='{ "opencodeBinary": "/usr/local/bin/opencode" }'
        if sudo test -f /etc/openchamber/policy.json &&
            [ "$(sudo cat /etc/openchamber/policy.json 2>/dev/null)" != "$_oc_expected" ]; then
            ui_warn "openchamber policy pin NOT re-applied: /etc/openchamber/policy.json"
            ui_warn "diverges from the kit pin (admin-owned content) — left untouched"
            ui_detail "force it with: sudo opk openchamber-secure (replaces the file)"
            log "openchamber policy pin NOT re-applied: existing file diverges (admin-owned)"
        else
            # Planted-directory gate (#1035 W2, the ensure_local_file
            # gate's shape): mv with a DIRECTORY at the destination
            # relocates the twin INSIDE it, rc 0 — the flip "succeeds"
            # with no pin at the name, the failure arm never fires.
            # Refuse loud before staging; the probe rides the write's
            # authority (sudo, the #164 rule).
            if sudo test -d /etc/openchamber/policy.json; then
                ui_warn "openchamber policy pin NOT re-applied: /etc/openchamber/policy.json is a directory — left untouched"
                log "openchamber policy pin NOT re-applied: policy.json is a directory"
                return 0
            fi
            sudo mkdir -p /etc/openchamber
            # Staging-dir gate (issue #933 S4, the staged-write link
            # discipline's dir half; pr-01110 a F1 widens it to the mode):
            # mkdir -p on a PRE-EXISTING dir leaves owner and mode
            # untouched — a third-party OpenChamber deployment's
            # service-account /etc/openchamber (or a root-owned dir with
            # group/other write bits) lets a non-root writer pre-plant a
            # symlink at the pid-predictable temp name below and turn the
            # root tee into a write-through-link. Refuse the stage on a
            # non-root-owned or writable dir, loud like the divergence
            # gate above (fail-closed: no temp is opened); the final mv
            # arm is safe but never reached from here. The mode compare
            # zero-pads BEFORE the bitwise and (probed in dash and bash:
            # stat prints bare digits with no leading zero, read as
            # decimal — 777 & 18 = 0 masks the 0777-family write bits,
            # 755 & 18 = 18 false-refuses a healthy dir; the zero-pad
            # restores the octal base and makes both correct).
            _oc_dir_owner="$(sudo stat -c %u /etc/openchamber 2>/dev/null)" || _oc_dir_owner=""
            _oc_dir_mode="$(sudo stat -c %a /etc/openchamber 2>/dev/null)" || _oc_dir_mode=""
            if [ "$_oc_dir_owner" != "0" ] || [ -z "$_oc_dir_mode" ] ||
                [ "$((0$_oc_dir_mode & 0022))" -ne 0 ]; then
                ui_warn "openchamber policy pin NOT re-applied: /etc/openchamber is not root-owned""\
 or allows non-root writes, or could not be probed — the kit does not stage there"
                ui_detail "adopt it: sudo chown root:root /etc/openchamber""\
 && sudo chmod go-w /etc/openchamber, then re-run update"
                log "openchamber policy pin NOT re-applied: staging dir not root-secure or not assessable"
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
                ui_warn "openchamber policy pin NOT re-applied: the wrapper claim above was skipped""\
 (foreign file at the name, or the ownership gate was unavailable)"
                ui_detail "adopt the kit wrapper first, then re-run update to write the pin"
                log "openchamber policy pin NOT re-applied: the wrapper claim above was skipped"
            else
                # Atomic stage+mv (#211 a F17, opk twin): the live policy.json
                # flips via rename only — a kill mid-tee used to leave a
                # truncated file and a silently inactive pin.
                _ocp_tmp="/etc/openchamber/policy.json.opk-new.$$"
                # Registered BEFORE staging (#211 b W8, order per #211 c W3):
                # the trap's rm -f tolerates an absent path, so an abort DURING
                # the tee (temp created, write fails — ENOSPC under set -e) is
                # covered too, not just aborts between staging and the flip.
                _tmp_track "$_ocp_tmp"
                # Observed staging chain (#902 sweep): a failing tee/chmod/mv
                # (ENOSPC/EIO) used to die un-named under set -eu — the run now
                # answers with the #164 "NOT re-applied" row family and leaves
                # the live pin untouched; the success row only fires on rc 0.
                if printf '{ "opencodeBinary": "/usr/local/bin/opencode" }\n' |
                    sudo tee "$_ocp_tmp" >/dev/null; then
                    sudo chown root:root "$_ocp_tmp" 2>/dev/null || true
                    if sudo chmod 644 "$_ocp_tmp" &&
                        sudo mv -f "$_ocp_tmp" /etc/openchamber/policy.json; then
                        # mv replaces a symlink at policy.json rather than writing
                        # through it (#211 b W19) — the announced replace is this
                        # block's documented job.
                        ui_success "openchamber policy pin re-applied: /etc/openchamber/policy.json"
                        log "openchamber policy pin re-applied: /etc/openchamber/policy.json"
                    else
                        ui_warn "openchamber policy pin NOT re-applied: flipping the staged pin failed — live pin left unchanged"
                        log "rc openchamber policy flip FAILED — live pin untouched"
                    fi
                else
                    ui_warn "openchamber policy pin NOT re-applied: staging failed — live pin left unchanged"
                    log "rc openchamber policy staging FAILED — live pin untouched"
                fi
            fi
        fi
    fi
}

update_redeploy_shell_hooks() {
    # --- shell-startup hooks (rewrite old paths, append when missing) ---------------
    # Older installs lack the interactive-shell hooks — append them idempotently
    # so a self-installed opencode binary is reported and `ddev()` stays wrapped.
    # 0.0.29 moved the hooked files (shell-warn.sh, ddev-as-opencode.sh ->
    # sh/ddev-terminal.sh): the rc lines reference them by absolute path, and
    # their [ -f ... ] guard would silently disable the hook after the move.
    # The kit-owned line is therefore REWRITTEN in place (exact path match —
    # user lines are never touched, the guard keeps the line harmless after
    # uninstall); the hook is only appended when no kit hook line exists at all.
    # Root-shell installs (issue #192) registered root as the developer:
    # update must not paper over that by provisioning root's rc files — the
    # real developer still gets nothing. Warn loudly and skip; a missing
    # home gets the same loud skip instead of the old silent one (the row in
    # status.sh told users "run opk update", which this very section then
    # skipped without a word).
    if [ -n "$DEFAULT_USER" ]; then
        _du_uid="$(id -u "$DEFAULT_USER" 2>/dev/null || echo 1)"
        if [ "$_du_uid" = "0" ]; then
            ui_warn "shell-startup hooks skipped: the install recorded '$DEFAULT_USER' (uid 0)"
            ui_warn "as the developer — a root-shell install cannot be updated into shape"
            ui_detail "reinstall from your normal user: opk update cannot fix this"
            log "shell-startup hooks skipped: DEFAULT_USER=$DEFAULT_USER is uid 0"
        elif [ -d "$DEFAULT_HOME" ]; then
            # #1180 disposition: rc-hook loop (update side) — the gate→read
            # windows below (each spans one sudo spawn) accept a regular→FIFO
            # swap hang: a root grep, sed, cp or tee -a on the pipe blocks, the
            # run hangs visibly, Ctrl-C recovers — no steering, no
            # escalation, no code exec. Accepted residual because the
            # operands are home children: only a whole-home row covers
            # them, and that is refused for new registrations since #1210
            # (path-sane.sh refuses the whole home; its refusal row names
            # .bashrc as the example and covers every home child), so a
            # current-registration agent cannot reach them; the exposure
            # left is pre-#1210 persisted whole-home baselines. The #986
            # gates below stay the answer to the steering class; the hang
            # class is accepted here, not fixed.
            for cf in "$DEFAULT_HOME/.bashrc" "$DEFAULT_HOME/.zshrc" "$DEFAULT_HOME/.profile"; do
                [ -f "$cf" ] || continue
                # Dev-side link gate (issue #986 — the install-loop twin,
                # the #960 policy extended to the rc hooks' own loop): every
                # write below is a root write at a developer-home path, and
                # a whole-home row's persisted baseline keeps that home
                # agent-shared (pre-#1210 registrations; later rows are
                # refused or skipped since #1210) — a planted .bashrc symlink passes [ -f ] and
                # would steer the tee -a appends and the sed -i edits into an
                # agent-chosen root-owned target. A link is user structure,
                # never written through: the leaf takes the precise
                # user-managed-link row, the chain the staged-write.sh walker
                # (the update entry's stub fails CLOSED since #1011 — an old
                # deployed library without the walker arms the fallback stub,
                # which refuses rc 1 loud; update.sh's disclosure block names
                # the two-run convergence; the leaf row above still holds
                # there), both skipping loud
                # BEFORE the backup read and every write. The sed arms'
                # --follow-symlinks stays race-window belt for a link swapped
                # in after the gate (target edited in place, the link
                # survives) — no longer a documented dotfile-manager
                # follow-through.
                if [ -L "$cf" ]; then
                    ui_detail "existing $cf is a symlink — rc hooks NOT written (user-managed link)"
                    log "rc hook writes skipped: $cf is a symlink (user-managed)"
                    continue
                fi
                if ! dev_home_sane "$DEFAULT_HOME" "$cf"; then
                    ui_detail "the chain to $cf contains a symlink — rc hooks NOT written (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                    log "rc hook writes skipped: symlink in the chain to $cf — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
                    continue
                fi
                # Backup before any edit (#425, review #424 a S3): the
                # install flow's rc invariant — recovery material for
                # every pre-change copy — now holds update-side too.
                # This loop rewrites kit lines (sed -i) and appends
                # grep-guarded hooks (tee -a) to the same user-owned rc
                # files the install edits, and previously did so with
                # zero recovery material. When the copy fails the edit
                # proceeds anyway (the install-side doctrine, #424 a S2:
                # the rewrites heal load-bearing hooks and must not be
                # skipped over a missing recovery copy) — the
                # degradation is announced, never silent.
                if ! update_ensure_backup_dir ||
                    ! sudo cp "$cf" "$UPD_BACKUP_DIR/rc-$(basename "$cf")" 2>/dev/null; then
                    ui_warn "could not back up $cf before editing it — the rc edits below have no recovery copy"
                    log "rc backup FAILED for $cf (edited without recovery copy)"
                fi
                # Line-anchored probe (#893 WO-A, the install-loop twin): a
                # comment mentioning the hook path must not route into the
                # rewrite arm and suppress the append below. Narrowing cost
                # (#895 a A4): a hand-written UNguarded hook line misses both
                # legs and gets the guarded line appended beside it.
                _sw_probe_rc=0
                sudo grep -q \
                    -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh \]' \
                    -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh \]' \
                    "$cf" 2>/dev/null || _sw_probe_rc=$?
                if [ "$_sw_probe_rc" -eq 0 ]; then
                    # Address-restricted rewrite (#897; #899 a C3 widened the
                    # address to BOTH kit hook-line heads, so a MIXED line —
                    # current head, legacy source tail — heals fully again).
                    # Only hook-line-SHAPED lines mutate: the head is the kit
                    # `[ -f ]` guard spelling, kit-authored or hand-copied; a
                    # user comment, alias or variable mentioning the retired
                    # path survives the update (the pre-#897 unrestricted
                    # global substitution rewrote every occurrence in the
                    # file). `g` rewrites EVERY retired-path occurrence on a
                    # matched line: the [ -f ] head, the sourcing path, and
                    # any further mention that line carries.
                    if sudo sed -i --follow-symlinks \
                        "/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/""\
\(sh\/\)\{0,1\}shell-warn\.sh \]/""\
s|/usr/local/lib/opencode-permissions-kit/shell-warn\.sh""\
|/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh|g" "$cf"; then
                        log "shell-warn hook line current in $cf"
                    else
                        ui_warn "could not rewrite the shell-warn hook line in $cf — edit the file yourself"
                        log "rc shell-warn rewrite FAILED for $cf"
                    fi
                    # Coexisting-spellings dedupe (#881 WO-1, the ddev-hook
                    # twin): BOTH spellings present rewrote into TWO
                    # identical current lines. Keep the first kit hook line
                    # and drop later duplicates (GNU 0,/re/ first-match
                    # range; the line-text anchor never touches user lines).
                    if sudo sed -i --follow-symlinks \
                        "0,/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/sh\/shell-warn.sh \]/!{""\
/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/sh\/shell-warn.sh \]/d;}" "$cf"; then
                        log "shell-warn hook line deduplicated in $cf"
                    else
                        ui_warn "could not dedupe the shell-warn hook lines in $cf — edit the file yourself"
                        log "rc shell-warn dedupe FAILED for $cf"
                    fi
                elif [ "$_sw_probe_rc" -eq 1 ]; then
                    # Observed append (#902 D4, the C4 sibling shape): a
                    # failing tee (ENOSPC/EIO, or the sudo-denied chain —
                    # the #899 b D1 residual) warns and continues; the
                    # success row only fires on rc 0.
                    if echo "[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . ""\
/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit""\
 (wrapper bypass warning)" | sudo tee -a "$cf" >/dev/null; then
                        ui_success "wrapper-bypass warning hooked into $cf"
                        log "shell-startup warning hook appended: $cf"
                    else
                        ui_warn "could not append the shell-warn hook line to $cf — edit the file yourself"
                        log "rc shell-warn append FAILED for $cf"
                    fi
                else
                    # Dead probe (#899 a C5): grep rc >= 2 (an unreadable rc,
                    # a vanished file after the -f check) must not route into
                    # the append arm — the hook is left untouched and named.
                    # Residual (#899 b D1, closed by #902): sudo exits 1 on
                    # auth or config failure and still reads as a clean
                    # no-match here — the append arm then fires, but its tee
                    # fails observed since #902, so a sudo-denied chain ends
                    # in a named warn, never a false success.
                    ui_warn "could not probe $cf for the shell-warn hook (grep rc=$_sw_probe_rc) — hook left unchanged"
                    log "rc shell-warn probe FAILED for $cf (grep rc=$_sw_probe_rc)"
                fi
                # ddev always runs as the opencode user: hook the `ddev()` shell
                # function (sudoers helper). Only the DEFAULT user — the opencode
                # session must never be wrapped (the function's id check is the guard).
                # Canonical-user gate (#824 D7, the install-core twin): the
                # hook's sudo/id probes hardcode 'opencode' (as does the
                # sudoers RunAs target), so a hand-edited OPENCODE_USER install
                # gets no hook — and a stale line is removed here too, or
                # every update would reinstall the broken wrapper this gate
                # refuses.
                if [ "$OPENCODE_USER" = "opencode" ]; then
                    # Line-anchored probe (#893 WO-A, the shell-warn twin).
                    _ddev_probe_rc=0
                    sudo grep -q \
                        -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]' \
                        -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]' \
                        "$cf" 2>/dev/null || _ddev_probe_rc=$?
                    if [ "$_ddev_probe_rc" -eq 0 ]; then
                        # Address-restricted rewrite (#897, the shell-warn
                        # twin; #899 a C3 widened the address to BOTH kit
                        # hook-line heads — legacy + current — so a MIXED line
                        # heals fully again). Only hook-line-SHAPED lines
                        # mutate; user lines that merely mention the retired
                        # path survive untouched.
                        if sudo sed -i --follow-symlinks \
                            "/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/""\
\(sh\/ddev-terminal\.sh\|ddev-as-opencode\.sh\) \]/""\
s|/usr/local/lib/opencode-permissions-kit/ddev-as-opencode\.sh""\
|/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh|g" "$cf"; then
                            log "ddev-terminal hook line current in $cf"
                        else
                            ui_warn "could not rewrite the ddev hook line in $cf — edit the file yourself"
                            log "rc ddev rewrite FAILED for $cf"
                        fi
                        # When BOTH spellings coexisted (reachable via the
                        # install side's pre-#881-WO-1 re-install shape) the
                        # rewrite yielded TWO identical current lines and
                        # nothing deduped. Keep the first kit hook line and
                        # drop later duplicates (GNU 0,/re/ first-match
                        # range; the line-text anchor never touches user
                        # lines).
                        if sudo sed -i --follow-symlinks \
                            "0,/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/sh\/ddev-terminal.sh \]/!{""\
/^[[:space:]]*\[ -f \/usr\/local\/lib\/opencode-permissions-kit\/sh\/ddev-terminal.sh \]/d;}" "$cf"; then
                            log "ddev-terminal hook line deduplicated in $cf"
                        else
                            ui_warn "could not dedupe the ddev hook lines in $cf — edit the file yourself"
                            log "rc ddev dedupe FAILED for $cf"
                        fi
                    elif [ "$_ddev_probe_rc" -eq 1 ]; then
                        # Observed append (#902 D4, the C4 sibling shape): a
                        # failing tee (ENOSPC/EIO, or the sudo-denied chain —
                        # the #899 b D1 residual) warns and continues; the
                        # success row only fires on rc 0.
                        if echo "[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . ""\
/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit""\
 (ddev always runs as opencode)" | sudo tee -a "$cf" >/dev/null; then
                            ui_success "ddev terminal hook installed into $cf"
                            log "ddev-terminal hook appended: $cf"
                        else
                            ui_warn "could not append the ddev hook line to $cf — edit the file yourself"
                            log "rc ddev append FAILED for $cf"
                        fi
                    else
                        # Dead probe (#899 a C5, the shell-warn twin): grep
                        # rc >= 2 must not route into the append arm — the
                        # hook is left untouched and named. Residual
                        # (#899 b D1, closed by #902): sudo exits 1 on
                        # auth/config failure and reads as a clean no-match
                        # here — the append arm then fires, but its tee fails
                        # observed since #902, so the chain ends named.
                        ui_warn "could not probe $cf for the ddev hook (grep rc=$_ddev_probe_rc) — hook left unchanged"
                        log "rc ddev probe FAILED for $cf (grep rc=$_ddev_probe_rc)"
                    fi
                elif sudo grep -q \
                    -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]' \
                    -e '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh \]' \
                    "$cf" 2>/dev/null; then
                    # The alternation covers the pre-0.0.29 legacy spelling
                    # (R-a4): the removal arm matches LINE TEXT, not file
                    # existence — a custom user's rc keeps neither spelling.
                    # On this path update_redeploy_library has already
                    # pruned the retired top-level file (update.sh runs it
                    # before this phase), so the legacy [ -f ] guard is
                    # FALSE and the legacy line is inert here — removing it
                    # is text hygiene (the CURRENT-spelling deletion in the
                    # same arm stays load-bearing: that file is freshly
                    # deployed, its guard is TRUE, the hook would load).
                    # (install_deploy_library runs the same retired-path
                    # prune during install — both sides converge to the
                    # same inert-legacy-line state post-run.)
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
            done
        else
            ui_warn "shell-startup hooks skipped: home '$DEFAULT_HOME' of '$DEFAULT_USER' does not exist"
            log "shell-startup hooks skipped: missing developer home $DEFAULT_HOME"
        fi
    else
        # Designed empty arm (#900 a X2): the conf gate emptied
        # DEFAULT_USER — the section skips WITH a row (the
        # announced-never-silent doctrine; pre-diff flag junk reached
        # the missing-home warn, the empty value must not be quieter).
        ui_warn "shell-startup hooks skipped: install.conf has no valid DEFAULT_USER"
        log "shell-startup hooks skipped: DEFAULT_USER empty (invalid conf value)"
    fi
}

update_redeploy_project_roots() {
    # --- .ddev + settings-dir handover (ddev always runs as the opencode user) -----
    # ddev chmods .ddev and the app-type's settings directories unconditionally,
    # and chmod is owner-only — they must belong to the opencode user or
    # `ddev start` fails with "operation not permitted". Searched at ANY depth
    # under each registered root (a root is often a parent of several projects).
    # Unconditional (not just inside the migration) so installs that already
    # migrated — the common upgrade path — are healed too. .git dirs are
    # never chowned — they stay developer-owned (the group baseline makes
    # them group-accessible).
    # Issue #112: the ROUTINE update skips roots whose scan-skip stamp still
    # matches (ddev_handover_stamp_valid — user/group/dev user/dev-owned
    # mode/scan rev), because re-scanning every large tree on every update cost
    # minutes while nothing had changed. Anything doubtful falls back to the
    # full scan; --refresh and every explicit config path (projects add,
    # refresh, handover) always scan and re-stamp.
    if [ -f "$PROJECTS_CONF" ] && [ -n "$NEW_OPENCODE_GROUP" ]; then
        # Shared helper: prefer the copy next to this script (checkout — same
        # vintage as the running update.sh), fall back to the deployed library.
        # First-wins lookup (#211 a F5, ddev-handover site): same fix as the
        # wsl-browser-bridge site above — LIBDIR must never shadow a checkout
        # copy that is present.
        for cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/ddev-handover.sh" "$LIBDIR/sh/ddev-handover.sh"; do
            # -r joins -f (#946, the sibling-loop shape; #1226 a S3).
            if [ -f "$cand" ] && [ -r "$cand" ]; then
                . "$cand"
                # Worker lib path (#479 a F12, the install.sh twin):
                # the scan worker re-sources the copy THIS run
                # sourced — checkout copy first-wins, never a
                # deployed-lib shadow.
                OPK_DDEV_HANDOVER_LIB="$cand"
                export OPK_DDEV_HANDOVER_LIB
                break
            fi
        done
        command -v ddev_handover_root >/dev/null 2>&1 || ddev_handover_root() {
            # Loud like config.sh's stubs (#211 a F2 sweep): a silent no-op
            # let the loop below log "ddev handover pass completed" over a
            # pass that never ran. Near-unreachable (lib_deploy refreshed
            # the library above) — the contract is what matters: fail loud,
            # let set -e stop the update instead of lying in the audit log.
            echo "error: ddev_handover_root unavailable (ddev-handover.sh missing)" >&2
            return 1
        }
        command -v ddev_handover_stamp_valid >/dev/null 2>&1 || ddev_handover_stamp_valid() { return 1; }
        # Single project-root pass (issue #219): --refresh used to pay a
        # second full scan — this loop (stamp-skip opened under REFRESH)
        # already ran ddev_handover_root over every root, then a separate
        # end-of-run block re-scanned the same roots for the group baseline
        # AND the handover again. The baseline arm now rides this loop.
        # The stamp rides INSIDE ddev_handover_root (#568 a D2): written
        # only when the pass completed (find rc 0, every worker rc 0) —
        # this loop no longer stamps on its own. .ddev ownership comes
        # from the handover's chown alone (ddev-handover.sh) — the
        # baseline's chgrp never re-owns, so the per-root end state does
        # not depend on this order.
        if [ "$REFRESH" = true ]; then
            ui_section "Refreshing group baseline"
        fi
        # Sourced on EVERY update now, not only under --refresh (#696):
        # a pass that runs — refresh-forced or stamp-triggered, the
        # stamp carries FS_BASELINE_STAMP_REV — re-applies the baseline
        # per root in the loop below. Shared helper with live per-pass
        # progress (issue #14 — large trees used to run minutes in
        # silence during --refresh).
        for _fsbl_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/fs-baseline.sh" "$LIBDIR/sh/fs-baseline.sh"; do
            # -r joins -f (#946, the sibling-loop shape; #1226 a S3).
            if [ -f "$_fsbl_cand" ] && [ -r "$_fsbl_cand" ]; then
                . "$_fsbl_cand"
                break
            fi
        done
        # Loud like the config.sh twin and the ddev_handover_root stub above
        # (#211 b W3 — the a F2 sweep stopped at this file's handover stub):
        # a silent no-op let --refresh log "group baseline refreshed" over a
        # pass that never ran. Fail loud, let set -e stop the update.
        command -v fs_baseline_root >/dev/null 2>&1 || fs_baseline_root() {
            echo "error: fs_baseline_root unavailable (fs-baseline.sh missing)" >&2
            return 1
        }
        _ho_skip=0
        _ho_ran=0
        _ho_announced=false
        while IFS= read -r root; do
            [ -z "$root" ] && continue
            # Comment line (#660 M6, the status reader's idiom): a comment
            # is not a path attempt — skip it before the form gates instead
            # of warning "not an absolute project path" over an annotation.
            case "$root" in '#'*) continue ;; esac
            # Render strip (issue #1012 b AB6, the #846 idiom): every warn
            # row prints the conf-derived root STRIPPED; the raw value
            # stays the form-gate/blocklist/fs_baseline_root operand.
            _ucr_show="$(printf '%s' "$root" | tr -d '\000-\037\177')"
            # Form gate, writer parity (review a S1/S2, completed b X1,
            # issue #245): `link/.` dodges the [ -L ] gate below and
            # the helper belt's strip (recursive baseline on the link's
            # target); `link//` reaches the belt as `link/` and its
            # rc-1 refusal aborts the whole update under set -e; a bare
            # `.` or relative spelling would hand fs_baseline_root the
            # invoking CWD (measured, b X1). Absolute first, then
            # dots/empty segments, then whitespace — the writer's arm
            # order (path-sane.sh); the system-path blocklist and the
            # agent-home refusal ride below (#247).
            case "$root" in
                /*) ;;
                *)
                    ui_warn "skip $_ucr_show (not an absolute project path)"
                    continue
                    ;;
            esac
            case "$root" in
                *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
                    ui_warn "skip $_ucr_show (malformed project path — dot, empty segment, whitespace, or glob)"
                    continue
                    ;;
            esac
            root="${root%/}"
            [ -n "$root" ] || continue
            # Mirror the normalization on the display copy (issue #1012
            # b AB6): the rows render the same normalized shape the raw
            # operand carries from here on.
            _ucr_show="${_ucr_show%/}"
            # Agent-home refusal (never a project root; #247, the
            # uninstall-core reader's arm — review 0.0.39a S4): this
            # loop runs the recursive group baseline AND the handover
            # (chgrp -R, setfacl -R, chown) over every root — never
            # over the directory that carries the agent's own config
            # and state. Lexical on purpose, before the existence
            # gates: the refusal holds even on a host where the user
            # or its home does not exist. The compare takes the
            # once-stripped form only (the `//` spellings are the dot
            # gate's catch above, so at most one trailing slash was
            # left to strip). getent alongside the literal spelling
            # (pr-00263 a F10, the config.sh twin): a relocated agent
            # home refuses too.
            _ho_agent_home="$(getent passwd "$OPENCODE_USER" 2>/dev/null | cut -d: -f6 || true)"
            if [ "$root" = "/home/$OPENCODE_USER" ] ||
                { [ -n "$_ho_agent_home" ] && [ "$root" = "$_ho_agent_home" ]; }; then
                ui_warn "skip $_ucr_show (agent home — never a project root)"
                continue
            fi
            # Whole-home refusal (#1210, the writer's refusal in
            # sh/path-sane.sh, mirrored for the hand-edited-conf class —
            # the config.sh/uninstall-core reader twins): a conf row on
            # the DEVELOPER's whole home is never re-baselined — the
            # baseline would keep the agent's group-write over every
            # file in it, the rc files included (a planted .bashrc line
            # executes as the developer on the next login shell). Exact
            # match only, lexical, before the existence gates.
            # DEFAULT_HOME is this reader's developer-home base
            # (update.sh's getent derivation); emptiness-gated first.
            # Round a A3: DEFAULT_USER shape-gated to empty leaves
            # DEFAULT_HOME empty (update.sh warns and degrades — the
            # baseline loop still RUNS), so the arm falls back to the
            # sudo invoker's getent home (SUDO_USER — set on every
            # `sudo opk update`, the documented invocation); a
            # direct-root run with a damaged conf keeps the arm inert,
            # the degraded state the WARN row already announced.
            # Round a A1: the realpath leg mirrors the writer's
            # resolved-path arm — an alias spelling of the whole home
            # (the target of a symlinked home entry) is a real directory
            # no lexical compare sees; a missing row whose parent
            # exists still resolves (inert by non-match), a realpath
            # failure empties the leg via the || true degrade.
            _ucr_wh_home="${DEFAULT_HOME:-}"
            if [ -z "$_ucr_wh_home" ] && [ -n "${SUDO_USER:-}" ]; then
                _ucr_wh_home="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)"
            fi
            _ucr_res="$(realpath "$root" 2>/dev/null || true)"
            _ucr_wh_res=""
            [ -n "$_ucr_wh_home" ] &&
                _ucr_wh_res="$(realpath "$_ucr_wh_home" 2>/dev/null || true)"
            if { [ -n "$_ucr_wh_home" ] && [ "$root" = "$_ucr_wh_home" ]; } ||
                { [ -n "$_ucr_res" ] && [ -n "$_ucr_wh_res" ] && [ "$_ucr_res" = "$_ucr_wh_res" ]; }; then
                ui_warn "skip $_ucr_show (your whole home — never a project root; register project subdirectories)"
                continue
            fi
            # Kit-surface refusal (#965, the writer's blacklist in
            # sh/path-sane.sh, mirrored for the hand-edited-conf class the
            # blocklist below covers): the kit's own read/write surfaces
            # under the developer home are never project roots — this loop
            # runs the recursive group baseline over every root, and a
            # conf line pointing at ~/.opencode (the binary pickup source),
            # ~/.config/opencode, ~/.config/openchamber or ~/.ddev would
            # hand the agent group-write over exactly the paths the kit
            # itself trusts. Exact match plus prefix; lexical on purpose,
            # before the existence gates (the agent-home arm's rationale).
            # DEFAULT_HOME is this reader's developer-home base
            # (update.sh's getent derivation); emptiness-gated first — a
            # prefix compare over an empty base accepts everything.
            _ho_kit_surface=""
            if [ -n "${DEFAULT_HOME:-}" ]; then
                for _ho_ks in .opencode .config/opencode .config/openchamber .ddev; do
                    case "$root" in
                        "$DEFAULT_HOME/$_ho_ks" | "$DEFAULT_HOME/$_ho_ks"/*)
                            _ho_kit_surface="$_ho_ks"
                            break
                            ;;
                    esac
                done
            fi
            if [ -n "$_ho_kit_surface" ]; then
                ui_warn "skip $_ucr_show (the kit's own $_ho_kit_surface in the developer home — never a project root)"
                continue
            fi
            # Symlinked root gate (issue #245), before [ -d ] (review
            # a S3): a dangling link is a symlink first — [ -d ] would
            # swallow it silently under the green summary lines.
            if [ -L "$root" ]; then
                ui_warn "skip $_ucr_show (symlink — register the target directory instead)"
                continue
            fi
            [ -d "$root" ] || continue
            # System-path blocklist — writer parity (#247, completing
            # the #245 wave's reader gate): every system path
            # project_path_sane refuses (sh/path-sane.sh), applied to
            # the once-stripped form above exactly like the
            # uninstaller's reader (uninstall-core.sh, #243 b X1 — its
            # trailing-slash strip, its arm list, its arm order), so a
            # hand-edited conf cannot drive the root-run baseline +
            # handover over system trees the sanctioned writer would
            # never store. The writer's whitespace refusal is already
            # mirrored in the form gate above, as in every conf reader
            # now — the uninstaller's #243 a X2 scope-out was resolved
            # to MIRROR by #418 a A2 (every reader's form gate refuses
            # the same spellings; a nonexistent line may still be eaten
            # silently by an existence gate — docs/reference/files.md
            # names the nuance).
            # Deliberate residual, pinned in the unit suite (formerly
            # the uninstaller's documented divergence, closed by
            # #479 a F10): the scratch arms below screen /tmp and
            # /var/tmp like the writer does — the unit-suite seam
            # OPK_READER_TMP_ROOTS=1 re-opens them for the sandboxed
            # fixtures (see the arms for the full rationale).
            case "$root" in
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
                    ui_warn "skip $_ucr_show (system path — never a project root)"
                    continue
                    ;;
            esac
            # Scratch-prefix arms (#479 a F10): the writer (path-sane.sh)
            # refuses /tmp and /var/tmp; the readers used to leave them
            # processable as a documented divergence (unit fixtures live
            # there, no sanctioned writer ever stores them). A
            # hand-edited or stale conf line pointing into the
            # world-writable scratch prefixes reached the ROOT-run
            # recursive group baseline — screen them like the writer
            # now. The unit-suite seam OPK_READER_TMP_ROOTS=1 (the
            # OPK_INSTALL_CONF test-seam pattern) re-opens them: the
            # sandbox policy pins unit-fixture roots under /tmp and
            # /var/tmp; nothing the kit ships ever sets the seam.
            if [ "${OPK_READER_TMP_ROOTS:-}" != "1" ]; then
                case "$root" in
                    /tmp | /tmp/* | /var/tmp | /var/tmp/*)
                        ui_warn "skip $_ucr_show (scratch prefix — never a project root)"
                        continue
                        ;;
                esac
            fi
            if [ "$REFRESH" != true ] &&
                ddev_handover_stamp_valid "$root" "$OPENCODE_USER" "$NEW_OPENCODE_GROUP" "$DEFAULT_USER"; then
                _ho_skip=$((_ho_skip + 1))
                continue
            fi
            if [ "$_ho_announced" = false ]; then
                ui_detail "scanning project roots — group baseline + ddev handover (large trees: this can take a while) ..."
                _ho_announced=true
            fi
            # Unconditional within an executed pass (#696): the pass runs
            # because something changed — --refresh forced it, or the
            # stamp mismatched (an ownership/mode field, or one of the
            # two stamp revs after a semantics wave) — and a pass that
            # runs, runs complete. Baseline before handover, unchanged
            # --refresh order: the baseline's chgrp never re-owns, the
            # handover's chown re-owns .ddev and settings trees
            # afterwards, so the per-root end state does not depend on
            # this order.
            fs_baseline_root "$root" "$NEW_OPENCODE_GROUP" "$OPENCODE_USER"
            ddev_handover_root "$root" "$OPENCODE_USER" "$NEW_OPENCODE_GROUP" "$DEFAULT_USER"
            _ho_ran=$((_ho_ran + 1))
            log "group baseline + ddev handover pass ran under $root (stamp only on a completed pass)"
        done <"$PROJECTS_CONF"
        if [ "$_ho_skip" -gt 0 ]; then
            ui_detail "skipped the ddev handover rescan for $_ho_skip root(s) — nothing changed since the last pass"
            ui_detail "force it with 'sudo opk update --refresh' or 'sudo opk config handover <path>'"
            log "ddev handover rescan skipped for $_ho_skip root(s)"
        fi
        if [ "$REFRESH" = true ]; then
            ui_success "group baseline refreshed (chgrp + setgid + g+rw + default ACLs)"
            log "group baseline refresh requested (--refresh)"
        elif [ "$_ho_ran" -gt 0 ]; then
            ui_detail "group baseline re-applied for $_ho_ran root(s) — the handover stamp was"
            ui_detail "invalid (no stamp yet, or ownership/mode or baseline semantics changed)"
            log "group baseline re-applied for $_ho_ran root(s) (stamp-triggered)"
        else
            ui_detail "skipped group-baseline re-apply (stamps valid — --refresh forces it)"
        fi
    fi
}

update_redeploy_git_safe() {
    # git "dubious ownership" exception for the opencode user (issue #17) —
    # every registered project root is developer-owned, the agent's git needs
    # safe.directory to run there. Unconditional so existing installs get it
    # on the first update; the get guard keeps it idempotent.
    # -C / (issue #116): sudo keeps the invoking user's CWD — run from an
    # unreadable developer home (mode 750), git >= 2.55 dies with
    # "fatal: error reading '<cwd>/.git'" before touching the global config,
    # and safe.directory is never ensured. chdir to / first; --global ignores
    # the worktree anyway.
    # The audit line must match reality (#211 a F4): a failed --add used to
    # print nothing while the log claimed "ensured" — agent git then failed
    # with 'dubious ownership' long after, with nothing in the audit trail
    # pointing at the cause.
    if command -v git >/dev/null 2>&1; then
        # #1264: the update twin of the install-side gate — the get/add
        # legs read and write the AGENT's global config, a standing
        # non-regular carrier at either global-scope location (a FIFO
        # planted in the agent home) hung the root run on the git open.
        # The both-regular gate refuses loud before anything runs; a
        # symlink to a regular file passes and is read through (the
        # accepted pre-existing shape). No agent home keeps the existing
        # flow: the sudo legs fail loud on their own.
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
}

update_redeploy_wsl_mntc() {
    # --- WSL2 /mnt/c restriction (report-only — update.sh stays prompt-free) -------
    # The drvfs mount runs with the Windows session token; NTFS ACLs do not
    # distinguish WSL users, so a world-readable /mnt/c exposes the whole
    # Windows profile to every WSL user incl. the agent's. Hint when open,
    # remind about the pending 'wsl --shutdown' when the restriction is
    # configured but not applied yet.
    if [ -d /mnt/c ]; then
        mnt_mode=$(stat -c %a /mnt/c 2>/dev/null || echo "")
        if [ -n "$mnt_mode" ] && [ $((0$mnt_mode & 0004)) -ne 0 ]; then
            if grep -q '^options *=.*dmask' /etc/wsl.conf 2>/dev/null; then
                ui_warn "/mnt/c restriction configured but still pending 'wsl --shutdown' (Windows)"
                ui_warn "the mount stays world-readable (mode $mnt_mode)""\
 and opencode warns on every start until the distro is reopened."
            else
                ui_warn "/mnt/c is world-readable (mode $mnt_mode) — every WSL user incl. the agent""\
 can read the Windows profile."
                ui_warn "opencode warns on every start until fixed. Recommended fix in /etc/wsl.conf:"
                ui_detail "[automount]"
                ui_detail "enabled = true"
                ui_detail "options = \"uid=$(id -u "$DEFAULT_USER" 2>/dev/null || echo '<uid>'),""\
gid=$(id -g "$DEFAULT_USER" 2>/dev/null || echo '<gid>'),dmask=027,fmask=037\""
                ui_warn "then 'wsl --shutdown' from Windows. The kit never edits /etc/wsl.conf""\
 — apply the snippet yourself."
            fi
        fi
    fi
}

# git-protection consent + recurring pass (#704 O4, the design agreed
# 2026-11-21): `opk update` asks before configuring the git-protection
# storage the FIRST time (kit convention: nothing silent on user
# trees), and — once the feature is enabled (GITDIR_STORAGE set to a
# path) — every update runs the reheal+adopt+nail pass as root:
# every EXISTING storage entry walks through the current gitdir heal
# contract again, new classic .git layouts under the conf roots are
# adopted, pending pointers get their nail (#779 — the re-application
# is contract-idempotent, so a heal-semantics change reaches adopted
# entries through the update; FETCH_HEAD, a transient git cache, is
# re-deleted). That IS the security gain: the conversion rides the
# update, no extra command. The operand heal stays the separate opt-in
# (`opk git-heal on`) it is today — no coupling in either direction.
# States, in order:
#   KIT_GITDIR_STORAGE=none (env)     skip this run, no marker (the
#                                     documented non-interactive out)
#   KIT_GITDIR_STORAGE=<path> (env)   configure with that path, no
#                                     question (automation opt-in)
#   GITDIR_STORAGE=<path> (conf)      enabled: run the pass, no
#                                     question (consent already given)
#   GITDIR_STORAGE=none (conf)        declined: skip silently
#   unset + interactive               ask ONCE [y/N]; y configures,
#                                     n persists the "none" marker
#   unset + non-interactive           skip with a hint, no marker
#                                     (--yes counts as non-interactive:
#                                     its contract is the default, and
#                                     the default of a system-changing
#                                     question is no)
# The subshell around _git_protection_on converts its exit-on-failure
# into a warnable rc — a failed project migration is per-project
# rolled back (atomic), it must not abort the whole update after every
# other phase already ran.
update_git_protection_consent() {
    if [ -z "${GIT_PROTECTION_CORE:-}" ]; then
        ui_detail "git-protection: core lib absent — pass skipped (a full update deploys it)"
        return 0
    fi
    # shellcheck disable=SC1090
    . "$GIT_PROTECTION_CORE"
    # Used-set guard (the cross-lib pairing rule): a present-but-skewed
    # core is a broken kit and refuses loud — a missing function would
    # otherwise abort mid-phase under set -e with a bare "not found".
    for _gpc_fn in _git_protection_on _gp_storage _gp_persist_storage; do
        command -v "$_gpc_fn" >/dev/null 2>&1 || {
            ui_error "git-protection: '$_gpc_fn' missing from the core lib — skewed, aborting"
            return 1
        }
    done
    _gpc_env="${KIT_GITDIR_STORAGE:-}"
    # Quote-strip like the DOCTOR_USER idiom (#786): a hand-quoted
    # decline marker must still hit the "none" check below — unstripped
    # it read as configured and flipped declined consent to enabled.
    _gpc_conf=$(sed -n 's/^GITDIR_STORAGE=//p' "$INSTALL_CONF" 2>/dev/null | tail -n 1 | sed "s/^['\"]//;s/['\"]\$//")
    if [ "$_gpc_env" = "none" ]; then
        return 0
    fi
    if [ -n "$_gpc_env" ]; then
        case "$_gpc_env" in
            /*) ;;
            *)
                ui_warn "KIT_GITDIR_STORAGE must be 'none' or an absolute path — ignored"
                _gpc_env=""
                ;;
        esac
    fi
    if [ -n "$_gpc_env" ]; then
        # Render strip (pr-01066 a A5, issue #1067, the #786 family
        # range): the env value passed only the absolute-form gate —
        # the row shows the stripped copy, the raw value stays the
        # GP_STORAGE operand below.
        _gpc_env_show="$(printf '%s' "$_gpc_env" | tr -d '\000-\037\177')"
        ui_info "git-protection: configuring storage at $_gpc_env_show (KIT_GITDIR_STORAGE)"
        (GP_STORAGE="$_gpc_env" _git_protection_on) ||
            ui_warn "git-protection pass had failures — see the causes above (form-refused paths need a move or rename)"
        return 0
    fi
    if [ "$_gpc_conf" = "none" ]; then
        # Declined on this host — never nagged again; the enable path
        # stays one command away (documented in the how-to; `on`
        # replaces the marker).
        return 0
    fi
    if [ -n "$_gpc_conf" ]; then
        # Enabled: the recurring pass. No question — consent was given
        # when the storage was configured.
        ui_info "git-protection: enabled — running the reheal + adopt + nail pass"
        (_git_protection_on) ||
            ui_warn "git-protection pass had failures — see the causes above (form-refused paths need a move or rename)"
        return 0
    fi
    # First contact: nothing configured. Interactive hosts get the
    # one-time question; non-interactive ones a hint (the tty probe
    # runs in a subshell — a special builtin's failed redirection is
    # FATAL under dash, the config.sh M1 guard shape, conventions.md
    # "Shell semantics").
    if [ "$YES" = true ] || ! (: </dev/tty) 2>/dev/null; then
        ui_detail "git-protection: not configured — enable with: sudo opk git-protection on"
        ui_detail "(set KIT_GITDIR_STORAGE=none to silence this hint on unattended updates)"
        return 0
    fi
    _gpc_stor_rc=0
    _gpc_stor=$(_gp_storage) || _gpc_stor_rc=$?
    if [ "$_gpc_stor_rc" -ne 0 ]; then
        ui_detail "git-protection: no storage path derivable (no usable projects.conf root) —"
        ui_detail "set GITDIR_STORAGE in install.conf, then: sudo opk git-protection on"
        return 0
    fi
    ui_detail "git-protection: .git becomes a chattr+i-nailed pointer file into the storage"
    if ui_confirm "Configure git-protection at $_gpc_stor and migrate all projects to it?" "n"; then
        (_git_protection_on) ||
            ui_warn "git-protection pass had failures — see the causes above (form-refused paths need a move or rename)"
    else
        _gp_persist_storage "none" ||
            ui_warn "could not persist the decline marker — the question will re-appear"
        ui_detail "declined — enable later with: sudo opk git-protection on"
    fi
    return 0
}

# --- opencode binary upgrade (--binary / --binary-path) ----------------------

update_binary_resecure() {
    SYSTEM_BIN="/usr/local/lib/opencode-permissions-kit/bin/opencode"

    # --- re-assert opencode binary permissions ------------------------------------
    # root:$BINARY_GROUP mode 750 lets the opencode user run the binary and
    # keeps unrelated users out — but it is NOT a developer-side bypass guard:
    # the developer is in the sharing group and CAN exec this path directly;
    # the soft layer (deny-all config + warnings) is what deters that, per the
    # kit's declared model. Shared fail-loud helper (was a silent `|| true`
    # pair here — a failed re-assert continued the update with an unsecured
    # binary, the exact 0.0.39e C4 shape).
    BINARY_GROUP="$(id -gn "$OPENCODE_USER" 2>/dev/null || echo "$OPENCODE_USER")"
    if [ -x "$SYSTEM_BIN" ]; then
        secure_binary "$SYSTEM_BIN" "$BINARY_GROUP" ||
            {
                # Display twin (#1076 pr 2 — the _lib_disp class comment;
                # A4, echo-side): SYSTEM_BIN is the kit constant.
                _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                die "cannot re-secure $_sb_disp — update aborted."
            }
    fi
}

# Detect the opencode release target for this host (mirrors the official
# installer; the same string is the npm package suffix, see
# tests/e2e/lib.sh).
detect_target() {
    local os arch target
    os=$(uname -s | tr '[:upper:]' '[:lower:]')
    case "$os" in
        darwin*) os="darwin" ;;
        linux*) os="linux" ;;
        *) return 1 ;;
    esac
    arch=$(uname -m)
    if [ "$arch" = "aarch64" ]; then arch="arm64"; fi
    if [ "$arch" = "x86_64" ]; then arch="x64"; fi
    target="$os-$arch"
    if [ "$arch" = "x64" ] && [ "$os" = "linux" ] && ! grep -qwi avx2 /proc/cpuinfo 2>/dev/null; then
        target="$target-baseline"
    fi
    if [ "$os" = "linux" ] && { [ -f /etc/alpine-release ] ||
        { command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl; }; }; then
        target="$target-musl"
    fi
    echo "$target"
}

# _opk_timeout_ok: cached two-class timeout probe (#248). `command -v`
# proves findability, not function — a findable-but-BROKEN timeout
# (dangling shim, corrupted binary) used to turn every bounded probe
# below into an immediate failure with no named cause (the residual
# hang case is documented below). Presence PLUS a bounded behavior
# check, the installer's python3-gate shape on a smaller scale: only a
# timeout that actually runs `true` counts, everything else takes the
# unguarded fallback arm — the same deliberate trade an absent timeout
# already makes at every site. Residual, accepted: a timeout binary
# that HANGS on trivial use hangs this probe too — no working bounder
# is left to bound it. Probed once per run. Identical copies:
# sh/status-core.sh and bin/opencode-as-opencode (no shared lib reaches
# all three — keep them in sync).
_opk_timeout_ok() {
    case "${_OPK_TIMEOUT_OK:-}" in
        1) return 0 ;;
        2) return 1 ;;
    esac
    if command -v timeout >/dev/null 2>&1 && timeout 2 true >/dev/null 2>&1; then
        _OPK_TIMEOUT_OK=1
        return 0
    fi
    _OPK_TIMEOUT_OK=2
    return 1
}

# Verify a candidate binary actually runs, then install it over $SYSTEM_BIN.
# Bounded `--version` probe (0.0.43b W3): a wedged 2.x service can make
# even --version hang (issue #80) — with a WORKING timeout the update
# paths, including the pre-upgrade major resolution, never block on it
# and empty output means unknown, never a guess. The gate is the #248
# two-class probe: a broken-but-findable timeout degrades to the
# UNBOUNDED arm, not to a failed probe — for install_binary that
# converts the old bounded refusal (probe failed → candidate rejected)
# into an unbounded run of the candidate (review a A4: same deliberate
# trade an absent timeout already made, now named); a broken timeout
# PLUS the #80 wedge can hang the update on such hosts.
opencode_version_line() {
    if _opk_timeout_ok; then
        timeout 10 "$SYSTEM_BIN" --version 2>/dev/null | head -1 || true
    else
        "$SYSTEM_BIN" --version 2>/dev/null | head -1 || true
    fi
}

install_binary() {
    local src="$1" current new _ib_local
    # Trust model (#662 S2, deliberate; #1166 splits the candidate
    # leg): a FETCHED candidate arrives from the
    # upstream channels (npm registry / GitHub releases, fetch_opencode_
    # version) with TLS as the only trust anchor — no digest or signature
    # check, mirroring the official installer's model. Digest pinning was
    # considered and declined: 2.x resolves *latest* at runtime, and a
    # pinned digest means a pinned version — that kills the 2.x resolve
    # (the kit's own SHA256SUMS standard works because the kit controls
    # its release artifacts; upstream's don't stand still). The 1.x
    # channel is statically pinned since #903, where a digest of the
    # pinned release would be design-compatible if a hardening need
    # arises there. Fetched bytes
    # execute as ROOT at every probe of the opencode binary in the
    # update path — the freshly
    # deployed $SYSTEM_BIN (opencode_version_line right after the
    # deploy, the major re-stamp, the xdg-shim redeploy's version
    # read); the pre-upgrade probes of the OLD deployed binary (same
    # trust class: upstream-built bytes from an earlier fetch); and
    # the install-side probes (install-core.sh) — wrapper-mediated
    # runs are the opencode user. A --binary-path candidate is NOT
    # TLS-anchored — operator argv content, the #1166 class — so its
    # probe runs as the opencode user instead (the principal the
    # wrapper runs the deployed binary as): the source gate
    # (update_binary_source_sane) refuses agent-writable sources, and
    # the de-escalated probe keeps the scan-then-act window between
    # gate and probe unprivileged. The runuser idea once named here
    # for the $SYSTEM_BIN probes stays declined: deployed bytes are
    # root-owned and secured (secure_binary) before any of those
    # probes run, so their root exec touches kit-secured content.
    _ib_local=0
    if [ -n "${BINARY_PATH:-}" ] && [ "$src" = "$BINARY_PATH" ]; then
        _ib_local=1
    fi
    if [ "$_ib_local" -eq 1 ] && [ -z "${OPENCODE_USER:-}" ]; then
        # Named-cause guard (#364 class, the #1141 family): the resolved
        # identity cannot be empty in the real flow (update.sh's shape
        # gate falls back to the canonical literal), but a drive without
        # it must refuse with the cause named — never fail a probe that
        # never ran, never fall back to a root probe.
        echo "  error: no opencode user resolved for the unprivileged candidate probe — binary left untouched" >&2
        return 1
    fi
    # Probe legs (#1166): a local (--binary-path) candidate probes as
    # the opencode user — argv content, not a root probe (the source
    # gate refuses suid/sgid sources, so sudo -u's bits-survive execve
    # semantics cannot turn the probe into a root run); a fetched
    # candidate
    # keeps the root probe (TLS anchor, #662 S2 above). Both classes
    # keep the #248 two-class shape: a broken-but-findable timeout
    # degrades to the UNBOUNDED arm, not to a failed probe.
    if [ "$_ib_local" -eq 1 ]; then
        if _opk_timeout_ok; then
            sudo -u "$OPENCODE_USER" timeout 30 "$src" --version >/dev/null 2>&1 || {
                # Named-cause probe guard (#364 class, #1141): the row
                # names the probe leg AND its principal, so the caller's
                # generic "verification/install" row can tell it from
                # the deploy leg (the rc-2 arm below names its step too).
                echo "  error: the candidate binary failed the --version probe (run as $OPENCODE_USER) — binary left untouched" >&2
                return 1
            }
        else
            sudo -u "$OPENCODE_USER" "$src" --version >/dev/null 2>&1 || {
                echo "  error: the candidate binary failed the --version probe (run as $OPENCODE_USER) — binary left untouched" >&2
                return 1
            }
        fi
    else
        if _opk_timeout_ok; then
            timeout 30 "$src" --version >/dev/null 2>&1 || {
                # Named-cause probe guard (#364 class, #1141): the candidate
                # refusing to run refused bare before — the caller's generic
                # "verification/install" row cannot tell the probe leg from
                # the deploy leg (the rc-2 arm below names its step too).
                echo "  error: the candidate binary failed the --version probe — binary left untouched" >&2
                return 1
            }
        else
            "$src" --version >/dev/null 2>&1 || {
                echo "  error: the candidate binary failed the --version probe — binary left untouched" >&2
                return 1
            }
        fi
    fi
    # opencode 2.x keeps a background service daemon running the binary
    # (issue #80): replacing it while the daemon lives fails with "Text
    # file busy". Stop the service best-effort first — 2.x answers the
    # graceful stop, 1.x reports an unknown command and both errors are
    # ignored; the pkill is the belt to that braces (also catches a
    # wedged daemon). The next 2.x command re-ensures the service.
    sudo -u "$OPENCODE_USER" "$SYSTEM_BIN" service stop >/dev/null 2>&1 || true
    sudo pkill -u "$OPENCODE_USER" -f "serve --servic[e]" >/dev/null 2>&1 || true
    current=$(opencode_version_line)
    [ -n "$current" ] || current="unknown"
    # L5 scan-then-act re-check (#1166 round a A1, the install twin's
    # #1007 a B2 idiom): the source gate ran at SRC assignment — the
    # window since (this probe, the daemon stop above that can block
    # seconds) re-opens it, and the copy below is a ROOT read of $src.
    # The local candidate is re-gated IMMEDIATELY before that read; a
    # refusal skips the copy (the gate's own loud rows above are the
    # explanation, re-printed by the re-run). Fetched candidates skip
    # the re-check: they sit in a root-owned mktemp tree the agent
    # cannot write.
    if [ "$_ib_local" -eq 1 ] && ! update_binary_source_sane "$src"; then
        return 1
    fi
    # Named-cause deploy guard (#364 class, #1141): the caller's generic
    # "verification/install" row cannot tell the deploy leg from the probe
    # legs — the rc-2 arm below names its step the same way. The callee
    # renders some refusals itself (the [ -d ] destination arm, #1038);
    # this row adds the deploy step's cause on the caller side regardless.
    copy_binary_atomic "$src" "$SYSTEM_BIN" || {
        echo "  error: deploying the candidate binary failed (copy_binary_atomic) — binary left untouched" >&2
        return 1
    }
    if ! secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"; then
        # rc 2, not 1 (0.0.43a F9): the new binary is ALREADY deployed —
        # the caller must restore from the backup (or report the partial
        # state), never claim "left untouched". The stderr note names the
        # failed step (0.0.44b W7): rc 2 now has more than one source.
        echo "  error: hardening (secure_binary) failed on the deployed candidate" >&2
        return 2
    fi
    new=$(opencode_version_line)
    [ -n "$new" ] || new="unknown"
    # Re-stamp the major so the wrapper's 2.x --standalone gating follows
    # the binary. ONLY when the probe actually returned a line (0.0.44a
    # V5): an empty/failed probe used to persist major 1 over a known-
    # good 2 stamp — the wrapper prefers the stamp, and a 1-stamped 2.x
    # binary attaches sessions to the shared service (the issue-#80 env
    # breakage --standalone exists to prevent). A RETURNED line is always
    # a major (0.0.44b W4): 2.x prints "opencode v2...", 1.x prints the
    # bare version — same parity as current_opencode_major. The old gate
    # treated 1.x lines as "undetermined" and kept a stale 2-stamp across
    # the documented `--major 1` downgrade, so the wrapper passed the
    # 2.x-only --standalone to a 1.x binary on every start.
    # The stamp writes fail loud (0.0.44a V20): rc 2 = post-copy failure,
    # the caller restores from the backup instead of printing "upgraded"
    # over a stale stamp.
    if [ "$new" != "unknown" ]; then
        _new_major=$(printf '%s' "$new" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p')
        if [ -n "$_new_major" ]; then
            : # "opencode v2..." — the 2.x shape
        elif printf '%s' "$new" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
            _new_major=1 # bare version line = 1.x (current_opencode_major
            # parity; FULL-LINE anchored, 0.0.44d F3: "2.0.11-
            # dev" and digit-leading noise like "404 not
            # found" are unparseable, not major 1)
        else
            # Neither shape (0.0.44c C6): a stdout warning line grabbed by
            # head -1, an exotic prefix — unparseable. Treat like an empty
            # probe: keep the previous stamp rather than defaulting to 1
            # over a known-good 2.
            _new_major=""
        fi
        if [ -n "$_new_major" ]; then
            # Three-way stamp gate (#902 D5): the probe's rc is captured —
            # grep rc >= 2 (an ownership-skewed, unreadable conf) must not
            # route like a clean no-match into the append arm, which would
            # plant a DUPLICATE OPENCODE_MAJOR line beside the existing
            # stamp (sourcing readers take the last stamp, grep readers
            # see two).
            _maj_probe_rc=0
            grep -q '^OPENCODE_MAJOR=' "$CONFDIR/install.conf" 2>/dev/null || _maj_probe_rc=$?
            if [ -f "$CONFDIR/install.conf" ] && [ "$_maj_probe_rc" -eq 0 ]; then
                # --follow-symlinks: conf-sweep rider, no-op on the regular
                # file (#893 WO-B); GNU sed required — busybox/BSD seds error
                # on the flag (see install-core's hook-loop block, #895 b B2).
                sudo sed -i --follow-symlinks "s/^OPENCODE_MAJOR=.*/OPENCODE_MAJOR=$_new_major/" "$CONFDIR/install.conf" ||
                    {
                        echo "  error: OPENCODE_MAJOR stamp write failed" >&2
                        return 2
                    }
            elif [ -f "$CONFDIR/install.conf" ] && [ "$_maj_probe_rc" -eq 1 ]; then
                echo "OPENCODE_MAJOR=$_new_major" | sudo tee -a "$CONFDIR/install.conf" >/dev/null ||
                    {
                        echo "  error: OPENCODE_MAJOR stamp write failed" >&2
                        return 2
                    }
            elif [ -f "$CONFDIR/install.conf" ]; then
                # Dead probe: the stamp is conservative state — left
                # unchanged and named, like the unparseable-version arms.
                # Display twin (#1076 pr 2, the ledger's numeric row):
                # $_maj_probe_rc is a grep rc — digits only, no byte
                # hostility possible; C0+DEL for family uniformity,
                # echo-side (the commissioned conversion, vacuous even).
                _mpr_disp="$(printf '%s' "$_maj_probe_rc" | tr -d '\000-\037\177')"
                echo "  warn: OPENCODE_MAJOR stamp probe failed (grep rc=$_mpr_disp) — stamp left unchanged" >&2
                log "rc OPENCODE_MAJOR stamp probe FAILED (grep rc=$_maj_probe_rc)"
            fi
        else
            echo "  warn: new binary's version line is unparseable — OPENCODE_MAJOR stamp left unchanged" >&2
            log "opencode binary upgraded but major unparseable; OPENCODE_MAJOR stamp kept"
        fi
    else
        echo "  warn: new binary's version could not be probed — OPENCODE_MAJOR stamp left unchanged" >&2
        log "opencode binary upgraded but major unknown; OPENCODE_MAJOR stamp kept"
    fi
    # Display twin (#1075 Tier A pr 2): current/new are tool stdout
    # (opencode_version_line) with no scrub between capture and render —
    # byte-hostile by nature. The operator reads the versions back to verify
    # the upgrade, so the C0+DEL value idiom renders them faithfully;
    # backslash survives the strip, so the row renders printf-side (#1083 a
    # A1). The log row below is the log() channel scrub's (#1076 pr 1) —
    # no per-row twin.
    _ub_cur_show="$(printf '%s' "$current" | tr -d '\000-\037\177')"
    _ub_new_show="$(printf '%s' "$new" | tr -d '\000-\037\177')"
    printf '%s\n' "  opencode binary upgraded: ${_ub_cur_show} -> ${_ub_new_show}"
    log "opencode binary upgraded: ${current} -> ${new}"
}

# Major of an opencode --version line (issue #99): 2.x prints
# "opencode v2.0.11" -> 2; 1.x prints the bare version ("1.18.31") -> 1.
version_major() {
    printf '%s' "$1" | sed -n 's/^opencode v\([0-9][0-9]*\).*/\1/p'
}

# Major of the currently installed binary — the source of truth; the
# install.conf stamp is the fallback (older kits), 1 the last resort.
current_opencode_major() {
    _com_ver=$(opencode_version_line)
    if [ -n "$_com_ver" ]; then
        _com_maj=$(version_major "$_com_ver")
        if [ -n "$_com_maj" ]; then
            : # "opencode v2..." — the 2.x shape
        elif printf '%s' "$_com_ver" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
            _com_maj=1 # bare version line = 1.x, full-line anchored —
            # parity with install_binary's re-stamp (0.0.44e
            # E2: this value picks the UPGRADE CHANNEL, a
            # misparsed probe on a 2.x host must not resolve
            # the 1.x channel)
        else
            # unparseable probe line: fall through to the install.conf
            # stamp instead of guessing major 1 (the old mapping would
            # have installed 1.x over a 2.x host on a warning line)
            _com_maj=""
        fi
        if [ -n "$_com_maj" ]; then
            echo "$_com_maj"
            return 0
        fi
    fi
    # The stamp is sanitized at the extraction point (the house tr idiom,
    # #842): install.conf is hand-editable root-owned bytes, the probe
    # above can be unparseable exactly then, and the raw value reached
    # the transcript rows below (ui_detail/ui_warn/log) — interior
    # quotes, tabs, CR and ESC bytes become '?' before any render. The
    # consumers all string-compare, so a charset-clean junk value cannot
    # steer anything; only the transcript was forgeable.
    # The stamp rides the entry's OPK_INSTALL_CONF-covered resolver
    # (#1172 U3, the raw-read sweep arm): update.sh defines INSTALL_CONF
    # before sourcing this core, so both stamp readers resolve one path.
    _com_maj=$(sed -n 's/^OPENCODE_MAJOR=//p' "$INSTALL_CONF" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
    _com_maj="$(printf '%s' "$_com_maj" | tr -c 'A-Za-z0-9_.-' '?' 2>/dev/null || true)"
    echo "${_com_maj:-1}"
}

# Latest version for a major (issue #99): upgrades never hop majors
# silently. 2.x resolves through the npm dist-tag `latest` of
# @opencode/cli-<target> — the channel the official v2 installer resolves
# through; 2.x ships no GitHub release assets
# (internal/records/opencode-2x.md §8). 1.x is STATICALLY PINNED (issue
# #903): since the 2026-12-03 upstream flip, GitHub releases/latest
# answers 2.x, the old live resolve fell through its anchored 1.* case to
# return 1 and blocked the default latest-of-major upgrade resolve
# outright (an explicit --version bypassed the resolver). The pin carries
# the newest 1.x release at flip time (1.19.6, verified non-prerelease),
# the same value the CI -1x lanes carry since pr-901; a future 1.x drop
# re-opens it by hand (the releases-list re-anchor stays the recorded
# alternative, opencode-2x.md §10.5). A resolution outside the requested
# major still fails loudly instead of crossing majors.
resolve_latest_opencode_version() {
    _rlov_major="$1"
    _rlov_target=$(detect_target) || return 1
    if [ "$_rlov_major" = 2 ]; then
        # python3 is the kit's canonical JSON parser (grep/sed on a
        # packument can match an earlier "latest": occurrence elsewhere).
        # -I (#249): a poisoned PYTHONHOME/PYTHONPATH must not break (or
        # steer) the resolver — stdlib-only import, same hardening as the
        # installer gate.
        # Interpreter stderr passes through on the failure path (#244 c
        # S3): an unparseable registry body stays silent (the except
        # path is the expected failure), a broken interpreter names
        # itself before the caller's resolve warn. An ABSENT interpreter
        # stays silent too (#244 d Q1): absence is legitimate
        # mid-lifecycle, not a diagnostic event — guarded off; resolve
        # refuses rc 1 either way.
        _rlov_ver=""
        if command -v python3 >/dev/null 2>&1; then
            _rlov_ver=$(curl -fsSL --max-time 10 "https://registry.npmjs.org/@opencode/cli-$_rlov_target" 2>/dev/null |
                python3 -I -c 'import json,sys
try:
    # Locale-independent decode (#510 M4): a 7-bit host locale decodes
    # the whole packument with the C codec -- unread non-ASCII fields
    # (a description anywhere in the document) would kill the resolve.
    # Buffer read, same pin as the jsonc parser (#485 F22); the printed
    # dist-tag is a version string (ASCII by format).
    dist = json.loads(sys.stdin.buffer.read().decode("utf-8"))["dist-tags"]
    print(dist["latest"])
except Exception:
    sys.exit(1)
' || true)
        fi
        case "$_rlov_ver" in
            2.*)
                echo "$_rlov_ver"
                return 0
                ;;
            *) return 1 ;;
        esac
    else
        # Static pin (issue #903): no resolve request at all — the flip
        # made releases/latest lie about the 1.x channel. The case guards
        # the REQUEST: any major but 1 refuses. The old arm anchored the
        # RESOLVED value instead; with a static pin no off-channel
        # resolution can occur, so the guard moved from the result to the
        # request — the shape re-check below keeps a value-side tripwire.
        case "$_rlov_major" in
            1)
                _rlov_ver="1.19.6"
                # A mis-edited pin literal refuses loud instead of
                # crossing majors (the caller trusts the resolved shape).
                case "$_rlov_ver" in
                    1.*)
                        echo "$_rlov_ver"
                        return 0
                        ;;
                    *) return 1 ;;
                esac
                ;;
            *) return 1 ;;
        esac
    fi
}

# Download + extract one exact opencode version into <dir> (channel by
# version prefix, same split as tests/e2e/lib.sh): 2.* from the npm
# registry (legacy @opencode-ai scope as fallback for pre-migration
# versions, tarball layout package/bin/opencode), 1.x from GitHub release
# assets. Prints the candidate binary path on success, nothing on failure.
# The CALLER owns <dir> — cleanup happens only after the install attempt
# (issue #24).
fetch_opencode_version() {
    _fov_dst="$1" _fov_ver="$2"
    [ -n "$_fov_dst" ] && [ -d "$_fov_dst" ] || return 1
    _fov_target=$(detect_target) || return 1
    case "$_fov_ver" in
        2.*)
            if ! curl -fsSL --max-time 240 \
                "https://registry.npmjs.org/@opencode/cli-$_fov_target/-/cli-$_fov_target-$_fov_ver.tgz" \
                -o "$_fov_dst/opencode.tar.gz" 2>/dev/null; then
                curl -fsSL --max-time 240 \
                    "https://registry.npmjs.org/@opencode-ai/cli-$_fov_target/-/cli-$_fov_target-$_fov_ver.tgz" \
                    -o "$_fov_dst/opencode.tar.gz" || return 1
            fi
            mkdir -p "$_fov_dst/npmx" || return 1
            tar -xzf "$_fov_dst/opencode.tar.gz" -C "$_fov_dst/npmx" || return 1
            [ -x "$_fov_dst/npmx/package/bin/opencode" ] || return 1
            mv "$_fov_dst/npmx/package/bin/opencode" "$_fov_dst/opencode" || return 1
            rm -rf "${_fov_dst:?}/npmx" "${_fov_dst:?}/opencode.tar.gz" || true
            ;;
        *)
            curl -fsSL --max-time 240 \
                "https://github.com/anomalyco/opencode/releases/download/v$_fov_ver/opencode-$_fov_target.tar.gz" \
                -o "$_fov_dst/opencode.tar.gz" || return 1
            tar -xzf "$_fov_dst/opencode.tar.gz" -C "$_fov_dst" || return 1
            rm -f "${_fov_dst:?}/opencode.tar.gz" || true
            ;;
    esac
    [ -x "$_fov_dst/opencode" ] || return 1
    echo "$_fov_dst/opencode"
    return 0
}

# TUI mode display per major (issue #80): the 1.x artifacts (tui.json +
# danger theme) are major-agnostic — 2.x ignores them and they make a 1.x
# swap work instantly. Only the 2.x CLI-plugin dir flips: present on 2.x
# (symlink to kit-mode-2x.tsx, LIBDIR stays the source of truth), removed
# on 1.x. Inert file-path entries from pre-0.0.35 kits are unregistered
# best-effort on both paths.
sync_tui_registration() {
    _str_major="$1"
    for _str_dir_user in "/home/$OPENCODE_USER/.config/opencode:$OPENCODE_USER" \
        "$DEFAULT_HOME/.config/opencode:$DEFAULT_USER"; do
        _str_user_dir="${_str_dir_user%%:*}"
        _str_dir_owner="${_str_dir_user#*:}"
        # Designed empty arm (#900 a X1, home leg added in pr-00900 b
        # B1): the developer entry skips when its owner is empty (the
        # conf gate emptied DEFAULT_USER — the helper's plugins tree
        # would stay root-owned, its chown names no owner) or when the
        # entry's own home directory is missing (a valid user whose
        # home was never provisioned — the tree would be created under
        # a nonexistent /home/<user> chain, the intermediate dirs
        # root-owned; pr-00900 c E3 splits the two states' facts). The
        # agent entry's owner is the gated OPENCODE_USER (canonical
        # fallback) and never empty; when the identities coincide
        # (DEFAULT_USER=opencode) both entries address the same dir and
        # both skip on a missing shared home — the skip is the safe
        # direction, it prevents exactly the misdirected write
        # (pr-00900 c D1).
        if [ -z "$_str_dir_owner" ] || { [ "$_str_dir_owner" = "$DEFAULT_USER" ] && [ ! -d "$DEFAULT_HOME" ]; }; then
            log "tui mode registration skipped for $_str_user_dir: no valid DEFAULT_USER/DEFAULT_HOME"
            continue
        fi
        # Shared per-user sync (sh/tui-plugin.sh): chain gate, plugins
        # gate, plugin dir + symlink + chowns, inert-entry unregister.
        # Skips (rc 2/3) are logged by the helper; rc 1 dies (the old
        # inline body aborted via set -e, now with a message). The
        # explicit if/fi (0.0.41f C1) keeps skip rcs from leaking as the
        # loop's last status — a bare `[ … ] && die` tail would return 1
        # and silently abort the whole update via set -e AFTER it applied.
        if tui_plugin_sync_user "$_str_major" "$_str_user_dir" "$_str_dir_owner" \
            "$NEW_OPENCODE_GROUP" "$LIBDIR" "$OPENCODE_USER" "$DEFAULT_HOME"; then
            :
        else
            _str_tps_rc=$?
            if [ "$_str_tps_rc" -eq 1 ]; then
                die "TUI plugin registration failed for $_str_user_dir"
            fi
        fi
    done
    return 0
}

# update_binary_source_sane <path>
# The update-side twin of install-core's pickup_source_sane (#1007 a A1):
# `opk update --binary-path <path>` copies any operator-named executable
# into SYSTEM_BIN, where every root-run --version probe executes it — and
# the canonical path an operator (or an agent-suggested command) passes is
# the dev-home binary, agent-writable while a whole-home row's persisted
# baseline stands (pre-#1210 registrations; refused/skipped since #1210).
# Refusals (all loud, rc 1 = the caller skips the binary upgrade
# best-effort — the kit update still completes, the update path's
# documented binary contract):
#   - no valid developer identity (#1007 b B2; #1007 c A1 wording): a
#     shape-invalid DEFAULT_USER empties the variable and /home/ becomes
#     the home fallback — the WALK then classifies every realistic path
#     outside-base (probed glob, dash and bash alike). The leaf identity
#     arm would still refuse on the unresolvable identity, but with an
#     imprecise message (an empty user name); this arm fires first and
#     gives the precise fail-closed row — the upgrade skips (the kit
#     update still completes).
#   - a symlink anywhere in the chain below the developer home
#     (dev_home_sane walk, final component included; the gate being
#     unavailable refuses too — fail-closed; since #1011 that verdict
#     holds at both entries with one deliberate exception — update.sh's
#     walker stubs fail closed, uninstall.sh keeps its documented
#     fail-open pass-through),
#   - a source neither the developer user nor root owns (#1007 b A2):
#     --binary-path is operator ARGV, not a fixed candidate set —
#     agent-writable non-home paths (the scratch prefixes) are exactly
#     the relay shape this gate narrows, so the ownership check runs on
#     every source; an agent-owned file is a plant.
#   - an agent-writable or agent-owned source (#1166; round b E1/E2):
#     write bits on the file itself, or on a chain directory without
#     the sticky bit — and every chain DIRECTORY must be root- or
#     dev-owned (its owner controls entry replacement in it whatever
#     the mode bits; owner-w-only shapes 1700/0700 refused since round
#     b). The fs baseline
#     makes every registered project root g+rwxs (dirs) and g+rw
#     (files), so an agent rewrites a dev-owned file's CONTENT with the
#     metadata unchanged — the #1007 arms stay green while the bytes
#     install_binary probes are agent-chosen (the #1166 round-1 probe:
#     dev-owned executable at an out-of-home group-writable path, both
#     arms pass, the planted content ran as root). The content walk
#     stats every chain component from the filesystem root — an
#     out-of-home path never sees the dev_home_sane walk (that walker
#     classifies it out-of-base and returns 0 silently), so THIS walk
#     is the only chain check it gets. A sticky dir (the /tmp shape)
#     stays passable only when ROOT- or DEV-owned: the kernel's sticky
#     rule also lets the DIRECTORY owner replace entries (man 2
#     rename, the EPERM clause — round a A2), so an agent-owned
#     sticky+g+w dir refuses; the e2e stub sources live under
#     root-owned sticky /tmp.
# COVERAGE BOUNDARY (#1166 rewrite, round a A1/A2 + round b E1/E2
# correction): the old boundary accepted "a content swap of a
# dev-owned or root-owned binary passes by design" as the whole-home
# residual — that shape is a gate case now, in home and out. The
# scan-then-act window extends past the probe to the privileged copy
# (the daemon stop between them can block seconds — round a A1);
# install_binary closes that leg with an immediate re-check of the
# local source right before copy_binary_atomic (the install twin's
# #1007 a B2 L5 idiom), and the probe itself runs a --binary-path
# candidate as the opencode user. The residual is the
# re-check-to-copy instant: the chain-dir ownership rule closes the
# rename-replace class for every agent- or third-party-owned chain
# dir (round b — the round-a sticky-scoped rule missed owner-w-only
# shapes), and the re-check re-gates write-bit sources; an agent
# racing the instant needs a write channel that passed both gates.
# The deployed bytes are root-owned and secured (secure_binary)
# before the next root-run probe touches them — a statement about the
# deployed FILE's owner, never about who chose the pre-re-check
# bytes.
update_binary_source_sane() {
    _ubs_loc="$1"
    # Render strip (#1075 Tier A, the pr-01079 ledger line): --binary-path
    # is operator argv — the skip rows below show the sanitized
    # copy; the raw path stays every operand (the walk, the stat, the
    # log rows — the log arm is the log() channel scrub's, #1076 pr 1).
    _ubs_show="$(printf '%s' "$_ubs_loc" | tr -c 'A-Za-z0-9_./-' '?')"
    # Degenerate-base refusal (#1007 b B2; #1007 c A1 wording): a
    # shape-invalid DEFAULT_USER EMPTIES the variable and update.sh
    # resolves NO fallback home (issue #1047 — the pre-#1047 world had
    # /home/ as the fallback, where the WALK below classified every
    # realistic path outside-base; probed then: the `"$DEFAULT_HOME"/*`
    # glob matches nothing single-slash, dash and bash alike), and the
    # leaf identity arm would refuse on the unresolvable identity with
    # an imprecise message (an empty user name). This arm fires first
    # and gives the precise fail-closed row — the upgrade skips (the
    # kit update still completes).
    if [ -z "$DEFAULT_USER" ]; then
        ui_warn "skip $_ubs_show — install.conf records no valid developer user, so the""\
 source gate cannot scope its checks; the binary upgrade skips""\
 (fetch through --binary, the release channels)"
        log "binary upgrade skipped (no valid DEFAULT_USER — gate cannot scope): $_ubs_loc"
        return 1
    fi
    if ! command -v dev_home_sane >/dev/null 2>&1 ||
        ! dev_home_sane "$DEFAULT_HOME" "$_ubs_loc"; then
        ui_warn "skip $_ubs_show — a symlink in the chain to it (user-managed), or the""\
 home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update);""\
 not installing an agent-replaceable binary source"
        log "binary upgrade skipped (link in the chain or gate unavailable): $_ubs_loc"
        return 1
    fi
    # Issue #1180 (the install twin's leg, #1259 a F2): a non-regular
    # leaf is not a binary — a standing mode-700 FIFO passes [ -x ],
    # the walk and every stat arm below (mode and uid are file-type-
    # blind) and the privileged copy then blocks on the pipe forever.
    # The leaf type is read in the same breath as the walk's verdict,
    # before any later arm dereferences the path: a FIFO is refused
    # whatever owns it — this gate accepts dev OR root ownership, so
    # the ownership arm cannot catch a dev-owned FIFO on its own.
    if ! [ -f "$_ubs_loc" ]; then
        ui_warn "skip $_ubs_show — the source is not a regular file (a planted FIFO or""\
 other special file passes [ -x ] and the stat arms, and the copy would block on it)""\
 — fetch the binary through the update channels instead (--binary, no --binary-path)"
        log "binary upgrade skipped (non-regular leaf): $_ubs_loc"
        return 1
    fi
    # Ownership check for EVERY source (#1007 b A2): --binary-path is
    # operator argv, not a fixed candidate set — agent-writable non-home
    # paths (the scratch prefixes agents are steered to) are exactly the
    # relay shape this gate narrows, so the old out-of-base pass-through
    # carried a false rationale. The source must be owned by the
    # developer user or root (a root-owned scratch file is out of the
    # agent's reach); anything else refuses.
    _ubs_dev_uid="$(id -u "$DEFAULT_USER" 2>/dev/null || true)"
    if [ -z "$_ubs_dev_uid" ]; then
        # The unresolvable-identity edge fires BEFORE the comparison arm
        # so the not-owned row never asserts a comparison that did not
        # run (the #1007 b B2 precise-row idiom, one edge later: the
        # shape gate empties a shape-invalid DEFAULT_USER; a SET but
        # nonexistent one lands here).
        ui_warn "skip $_ubs_show — the developer user ($DEFAULT_USER) could not be resolved,""\
 so the ownership checks cannot run — fetch through --binary, the release channels"
        log "binary upgrade skipped (developer identity unresolvable: $DEFAULT_USER): $_ubs_loc"
        return 1
    fi
    _ubs_src_uid="$(stat -c %u "$_ubs_loc" 2>/dev/null || true)"
    if [ -z "$_ubs_src_uid" ] ||
        { [ "$_ubs_src_uid" != "$_ubs_dev_uid" ] && [ "$_ubs_src_uid" != "0" ]; }; then
        ui_warn "skip $_ubs_show — not owned by the developer user ($DEFAULT_USER) or root:""\
 an agent-owned binary source is a plant; fetch the binary through the""\
 update channels instead (--binary, no --binary-path)"
        log "binary upgrade skipped (foreign owner $_ubs_src_uid, expected $_ubs_dev_uid or 0): $_ubs_loc"
        return 1
    fi
    # Suid/sgid refusal: the probe-principal claim is ENFORCED here, not
    # only stated — sudo -u execve's the operand without stripping
    # setuid/setgid bits, so a 4755 source passes the ownership arm
    # above (root allowed) and the write-bits walk below (no g/w bits)
    # and the --version probe would then run it euid 0 instead of as
    # the opencode user the disclosure row names. The gate refuses the
    # bits before any probe exists to run (a stat failure here falls
    # through to the walk's fail-closed stat arm).
    _ubs_mode="$(stat -c %a "$_ubs_loc" 2>/dev/null || true)"
    if [ -n "$_ubs_mode" ] && [ $((0$_ubs_mode & 06000)) -ne 0 ]; then
        ui_warn "skip $_ubs_show — the source carries a setuid or setgid bit: the""\
 unprivileged --version probe would run it under the bit's identity, not the""\
 opencode user's — fetch through --binary, the release channels"
        log "binary upgrade skipped (suid/sgid source, mode $_ubs_mode): $_ubs_loc"
        return 1
    fi
    # Content arm (#1166; round b E1/E2 generalization): the arms above
    # see IDENTITY and LINKS, neither sees write bits or chain-dir
    # ownership. A dev-owned file in a group-baseline tree is content
    # the agent chooses, so the walk stats every chain component
    # from / (literal components; '..' and '.' segments resolve through
    # the kernel, over-refusing only in the fail-closed direction), a
    # relative operand is anchored at the invoking cwd first ($PWD —
    # update.sh never changes directory). Two refusals per component:
    # a DIRECTORY not owned by root or the developer user — its owner
    # controls entry replacement in it WHATEVER the mode bits (the
    # kernel's rename/unlink rule grants the file owner, the DIRECTORY
    # owner, and root; the round-a arm checked this only for
    # sticky+g+w dirs, and owner-w-only shapes — 1700/0700 — passed
    # with no owner check at all, round b probed both) — and write
    # bits (leaf file, or a chain dir without sticky: sticky
    # root/dev-owned dirs — /tmp — keep entry replacement restricted
    # for everyone else, so they stay passable). The leaf is exempt
    # from the owner rule: the ownership arm above checked it, and its
    # own write bits are the content lever below. One stat per
    # component carries mode AND uid (no intra-check swap window);
    # with an access ACL present the group-class mode bits ARE the ACL
    # mask, so the bit check sees ACL-granted group write too. A chain
    # component that cannot be stat'ed refuses fail-closed.
    _ubs_path="$_ubs_loc"
    case "$_ubs_path" in
        /*) ;;
        *) _ubs_path="$PWD/$_ubs_path" ;;
    esac
    _ubs_cur=""
    _ubs_rest="${_ubs_path#/}"
    while [ -n "$_ubs_rest" ]; do
        _ubs_leaf=0
        case "$_ubs_rest" in
            */*)
                _ubs_seg="${_ubs_rest%%/*}"
                _ubs_rest="${_ubs_rest#*/}"
                ;;
            *)
                _ubs_seg="$_ubs_rest"
                _ubs_rest=""
                _ubs_leaf=1
                ;;
        esac
        # a doubled slash's empty segment: the prefix stat below
        # already inspected the same inode — skip it, never refuse on it.
        [ -n "$_ubs_seg" ] || continue
        _ubs_cur="$_ubs_cur/$_ubs_seg"
        _ubs_mu="$(stat -c '%a %u' "$_ubs_cur" 2>/dev/null || true)"
        if [ -z "$_ubs_mu" ]; then
            ui_warn "skip $_ubs_show — a component in its chain could not be inspected""\
 — not installing an uninspectable binary source"
            log "binary upgrade skipped (chain stat failed at $_ubs_cur): $_ubs_loc"
            return 1
        fi
        _ubs_mode="${_ubs_mu%% *}"
        if [ "$_ubs_leaf" -eq 0 ]; then
            # Chain-dir ownership rule (round b E1/E2): every chain dir
            # must be root- or dev-owned. The dev uid is guaranteed
            # non-empty here — the leaf arm's identity split resolved it
            # before the walk (the install twin carries the identity row
            # for its reachable out-of-home edge; update-side the edge
            # cannot reach this arm).
            _ubs_cuid="${_ubs_mu##* }"
            _ubs_devuid2="$_ubs_dev_uid"
            if [ "$_ubs_cuid" != "0" ] && [ "$_ubs_cuid" != "$_ubs_devuid2" ]; then
                ui_warn "skip $_ubs_show — a directory in its chain is not""\
 owned by you or root: its owner can replace entries in it, whatever the mode bits""\
 — fetch through --binary, the release channels"
                log "binary upgrade skipped (chain dir owner uid $_ubs_cuid,""\
 expected $_ubs_devuid2 or 0): $_ubs_loc"
                return 1
            fi
        fi
        if [ $((0$_ubs_mode & 0022)) -ne 0 ] &&
            { [ "$_ubs_leaf" -eq 1 ] || [ $((0$_ubs_mode & 01000)) -eq 0 ]; }; then
            ui_warn "skip $_ubs_show — the file or a chain directory is group- or""\
 world-writable: content the agent can rewrite is agent-chosen, whatever the owner""\
 — fetch through --binary, the release channels"
            log "binary upgrade skipped (agent-writable source, mode $_ubs_mode at $_ubs_cur): $_ubs_loc"
            return 1
        fi
    done
    return 0
}

update_binary_upgrade() {
    ui_section "Upgrading opencode binary"
    SRC=""
    TMP=""
    if [ -n "$BINARY_PATH" ]; then
        if [ -x "$BINARY_PATH" ]; then
            # Source gate (#1007 a A1, the install twin; #1166 adds the
            # content arm): a dev-home path under a whole-home row's
            # persisted baseline (issue #960; refused/skipped since
            # #1210) is agent-writable — link chains, foreign-owned files and
            # agent-writable sources (write bits on the file or a chain
            # dir) refuse loud. rc 1 skips the upgrade
            # best-effort (the kit update still completes); SRC stays
            # empty and the existing binary stays in place.
            if update_binary_source_sane "$BINARY_PATH"; then
                SRC="$BINARY_PATH"
                # Disclosure row (#1166; round a C5 wording: no count —
                # abort arms between this row and the probe, the
                # backup-dir skip among them, execute the file zero
                # times): --binary-path EXECUTES the named file — the
                # --version probe below, as the opencode user. A flag
                # that reads as "install this file" must not carry a
                # hidden execution; the row states the semantics at
                # the moment of use. Principal caveat (round a A3):
                # sudo -u execve's the operand without stripping
                # setuid bits — a suid operand would run the probe
                # euid 0 (root-authored bytes, no escalation), so the
                # source gate refuses suid/sgid sources before the
                # probe and the claim above holds by construction.
                ui_detail "verifying the candidate: it runs as $OPENCODE_USER for the --version probe"
            else
                ui_warn "binary upgrade skipped: --binary-path refused by the source gate""\
 — the current binary stays in place"
                log "opencode binary upgrade skipped: --binary-path refused by the source gate"
            fi
        else
            # Display twin (#1075 Tier A pr 2; the #1083 round-a find A2,
            # formally assigned to this wave): this refusal fires exactly
            # when the source gate has NOT run, so $BINARY_PATH is fully
            # unvalidated operator argv on the render path. Same idiom as
            # the _ubs_show trio (the gate's own rows): the A4 charset
            # strip, twin-interpolated — the strip masks backslash, so the
            # ui_warn render stays byte-safe. This branch's log row is
            # static text; the variable's raw renders live in the gate's
            # own log rows — the log arm is the log() channel scrub's
            # (#1076 pr 1).
            _ubp_show="$(printf '%s' "$BINARY_PATH" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_warn "binary path not found or not executable: $_ubp_show — left untouched"
            log "opencode binary upgrade skipped: --binary-path not executable"
        fi
    else
        # Version resolution (issue #99): --version pin > --major switch >
        # stay on the current major. Never crosses majors silently.
        _up_ver=""
        if [ -n "$UPGRADE_VERSION" ]; then
            _up_ver="$UPGRADE_VERSION"
            ui_detail "target version pinned: $_up_ver"
        else
            _up_major="${UPGRADE_MAJOR:-$(current_opencode_major)}"
            ui_detail "resolving the latest opencode $_up_major.x release"
            if ! _up_ver=$(resolve_latest_opencode_version "$_up_major"); then
                ui_warn "could not resolve the latest opencode $_up_major.x release — binary left untouched"
                if [ -z "$UPGRADE_MAJOR" ]; then
                    ui_detail "to switch the opencode major run: opk upgrade-opencode --major 1|2"
                fi
                log "opencode binary upgrade skipped: no $_up_major.x release resolved"
            else
                case "$_up_major" in
                    1)
                        # Surface the pin where the user watches (issue
                        # #905 round a S1): the 1.x "latest" is the
                        # static pin, not a live resolve.
                        ui_detail "opencode 1.x resolves through the static pin; --version overrides"
                        ;;
                esac
            fi
        fi
        if [ -n "$_up_ver" ]; then
            # Named-cause mktemp guard (#376 B4 class sweep — the
            # fetch_kit/ensure_local_file shape): set -e would abort the
            # whole update on the raw error; the guard degrades to the
            # skip shape below (best-effort, binary left untouched).
            if TMP="$(mktemp -d)"; then
                _BIN_TMP="$TMP"
                if ! SRC=$(fetch_opencode_version "$TMP" "$_up_ver"); then
                    ui_warn "download of opencode $_up_ver failed — binary left untouched"
                    log "opencode binary upgrade skipped: download of $_up_ver failed"
                    rm -rf "$TMP" || true
                    TMP=""
                    _BIN_TMP=""
                    SRC=""
                fi
            else
                ui_warn "mktemp failed (is \$TMPDIR writable?) — opencode binary upgrade skipped, binary left untouched"
                log "opencode binary upgrade skipped: mktemp failed"
                TMP=""
                _BIN_TMP=""
                SRC=""
            fi
        fi
    fi
    if [ -n "$SRC" ]; then
        # Durable backup base (#376, the round-b B3 rider — the #370 a I1
        # loss class): the old volatile mktemp under /tmp died with a
        # reboot (tmpfs wipe, systemd-tmpfiles age-out) — and it held the
        # only restore material exactly when an upgrade FAILED. Same
        # durable root as the lib-tree rollback (see
        # update_ensure_backup_dir); the previous binary lands in bin/.
        # No backup dir, no upgrade (best-effort doctrine: skip loud,
        # binary left untouched — the download-failure shape above).
        BACKUP_DIR=""
        if update_ensure_backup_dir && mkdir -p "$UPD_BACKUP_DIR/bin" 2>/dev/null; then
            BACKUP_DIR="$UPD_BACKUP_DIR/bin"
        else
            ui_warn "no durable backup dir available — opencode binary upgrade skipped (nothing changed)"
            log "opencode binary upgrade skipped: update backup dir unavailable"
            rm -rf "$TMP" || true
            TMP=""
            _BIN_TMP=""
            SRC=""
        fi
    fi
    if [ -n "$SRC" ] && [ -n "$BACKUP_DIR" ]; then
        if [ -x "$SYSTEM_BIN" ]; then
            # Fail-loud (issue #371 A5 class sweep from install.sh): the
            # bare call aborted the whole update with only the raw tool
            # error (the helper adds no kit diagnostic of its own), and
            # a swallowed failure would let the rc-2 restore path below
            # promise a restore point that does not exist. Nothing has
            # been replaced yet — abort leaves the binary untouched.
            copy_binary_atomic "$SYSTEM_BIN" "$BACKUP_DIR/opencode.current" ||
                {
                    # Mode-true tail (round d, #1040): a full update has
                    # re-deployed the kit phases by now; --only-binary
                    # skips every kit step by design (its contract is
                    # "kit files untouched") and `opk upgrade-opencode`
                    # runs that mode — one truthful tail per mode.
                    if [ "$ONLY_BINARY" = true ]; then
                        _ubu_tail="nothing changed"
                    else
                        _ubu_tail="the binary was left unchanged;""\
 earlier update steps have already applied changes"
                    fi
                    # Display twin (#1076 pr 2, the ledger row): the
                    # SYSTEM_BIN operand takes the A4 strip (kit constant,
                    # the _lib_disp class comment); $_ubu_tail is a
                    # kit-defined mode-tail literal — C0+DEL (labels),
                    # echo-side, vacuous-today. Per-site twins, no
                    # fallback (the b-S1 accepted shape).
                    _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                    _ubt_disp="$(printf '%s' "$_ubu_tail" | tr -d '\000-\037\177')"
                    # Candidate cleanup before the abort (#1152): the raw
                    # return skipped the function's tail cleanup and left
                    # the staging dir -- the downloaded candidate included
                    # -- in the host $TMPDIR on every aborted upgrade.
                    # Every rm in this function is failure-exempt
                    # (|| true) because update.sh calls it bare under
                    # set -eu: a failing simple command inside an if
                    # body or an AND-OR final compound kills the whole
                    # run -- the arm's designed contract (render, rc)
                    # would collapse into rm's rc (#1209 a B1, probed
                    # dash + bash; #1209 b C2 for the sibling sites).
                    # Best-effort cleanup, the diagnostics are the
                    # contract.
                    rm -rf "$TMP" || true
                    TMP=""
                    _BIN_TMP=""
                    SRC=""
                    echo "error: pre-upgrade backup of $_sb_disp failed — binary upgrade aborted, $_ubt_disp" >&2
                    log "opencode binary upgrade aborted: pre-upgrade backup copy FAILED"
                    return 1
                }
        fi
        _maj_before=$(current_opencode_major)
        if install_binary "$SRC"; then
            # Display twin (#1076 pr 2 — the _lib_disp class comment; A4):
            # $BACKUP_DIR is the update_binary_upgrade-local bin backup
            # ($UPD_BACKUP_DIR/bin); per-site twin.
            _ubk_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_detail "backup kept in $_ubk_disp (remove once you are satisfied)"
            # A major flip (v1 <-> v2, issue #99) must re-anchor the TUI
            # registration even in --only-binary runs — the plugin dir is
            # binary-coupled, not kit-coupled.
            _maj_after=$(current_opencode_major)
            if [ "$_maj_before" != "$_maj_after" ]; then
                sync_tui_registration "$_maj_after"
                ui_detail "opencode major changed ($_maj_before -> $_maj_after): TUI registration flipped"
                log "opencode major flipped: $_maj_before -> $_maj_after (tui registration synced)"
            fi
        else
            _ib_rc=$?
            if [ "$_ib_rc" = 2 ]; then
                # Post-copy failure (0.0.43a F9): the candidate IS
                # deployed (unhardened, major not re-stamped). Restore
                # the previous binary so "left untouched" becomes true
                # again; only when that is impossible keep the backup
                # and report the partial state honestly — the backup is
                # the recovery material, it must survive this path.
                if [ -f "$BACKUP_DIR/opencode.current" ] &&
                    copy_binary_atomic "$BACKUP_DIR/opencode.current" "$SYSTEM_BIN" 2>/dev/null &&
                    secure_binary "$SYSTEM_BIN" "$BINARY_GROUP" >/dev/null 2>&1; then
                    ui_warn "candidate installed but a post-install step failed — previous binary restored"
                    ui_warn "(the step's own error line above names it: hardening or the OPENCODE_MAJOR stamp)"
                    log "opencode binary upgrade failed post-copy; previous binary restored from $BACKUP_DIR"
                else
                    ui_warn "candidate installed but a post-install step FAILED — installed binary is NOT verified"
                    ui_warn "(the step's own error line above names it: hardening or the OPENCODE_MAJOR stamp)"
                    if [ -f "$BACKUP_DIR/opencode.current" ]; then
                        # Display twin (#1076 pr 2 — the _lib_disp class
                        # comment; A4): paste-duty restore rows (the cp/mv
                        # lines) — no fallback, a tr failure dies loud
                        # under set -e (the b-S1 accepted shape).
                        _ubk_disp="$(printf '%s' "$BACKUP_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
                        _sb_disp="$(printf '%s' "$SYSTEM_BIN" | tr -c 'A-Za-z0-9_./-' '?')"
                        ui_warn "previous binary kept at $_ubk_disp/opencode.current — restore manually:"
                        ui_warn "  sudo cp $_ubk_disp/opencode.current ${_sb_disp}.tmp"
                        ui_warn "  sudo mv ${_sb_disp}.tmp $_sb_disp"
                        log "opencode binary upgrade failed post-copy; PARTIAL state (unhardened), backup kept: $BACKUP_DIR"
                    else
                        # 0.0.43b W6: no binary was executable before the
                        # upgrade, so nothing was copied to the backup —
                        # the restore instruction would name a file that
                        # never existed.
                        ui_warn "no previous binary was backed up (none was installed before this"
                        ui_warn "upgrade) — the unhardened candidate is the only binary present"
                        log "opencode binary upgrade failed post-copy; PARTIAL state (unhardened), no backup existed"
                    fi
                    BACKUP_DIR=""
                fi
            else
                ui_warn "candidate binary failed verification/install — binary left untouched"
                log "opencode binary upgrade skipped: candidate failed verification/install"
            fi
            [ -n "$BACKUP_DIR" ] && rm -rf "$BACKUP_DIR" || true
        fi
        # Candidate dir cleanup AFTER the install attempt — never before
        # verification (issue #24). The if-form — not a `[ … ] &&` tail —
        # keeps the function's return rc at 0: a boolean tail returns 1
        # whenever TMP is unset (--binary-path mode never sets it) and the
        # bare set -e caller dies silently after the binary phase, success
        # runs included (#479 a F2).
        if [ -n "$TMP" ]; then
            rm -rf "$TMP" || true
        fi
    fi
}

# --- finalize sections (update.sh skips this whole area under --only-binary)

update_finalize_opencode_home() {
    # --- ensure default user can access the opencode home -------------------------
    # The home belongs to the opencode user's own usergroup; older installs had it
    # in www-data with mode 750. Apply the current ownership/mode.
    if [ -d "/home/$OPENCODE_USER" ]; then
        sudo chown "$OPENCODE_USER:$NEW_OPENCODE_GROUP" "/home/$OPENCODE_USER"
        sudo chmod 2750 "/home/$OPENCODE_USER"
        ui_success "/home/$OPENCODE_USER re-based to group $NEW_OPENCODE_GROUP (mode 2750)"
    fi
}

update_finalize_default_config() {
    # --- ensure default-user deny-all config (self-update bypass protection) ------
    # Older installs predate this config. Deploy it only if the default user has
    # no config yet — update.sh must not silently clobber an existing one.
    if [ -n "$DEFAULT_USER" ] && [ -d "$DEFAULT_HOME" ]; then
        DEFAULT_OC_CONF="$DEFAULT_HOME/.config/opencode/opencode.jsonc"
        if [ ! -f "$DEFAULT_OC_CONF" ]; then
            sudo mkdir -p "$(dirname "$DEFAULT_OC_CONF")"
            # Atomic deploy (#482 F19, install twin): a plain cp killed
            # mid-write leaves a TRUNCATED deny-all that this gate then
            # reads as existing — the protection layer is silently gone
            # (this arm deploys only-if-absent, the else arm leaves
            # existing files untouched, so nothing ever heals it).
            # staged_write flips content, owner and mode in via one mv.
            staged_write 664 "$DEFAULT_USER:$NEW_OPENCODE_GROUP" \
                "$FILES_ROOT/opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc" \
                "$DEFAULT_OC_CONF"
            ui_success "deny-all config installed for default user: $DEFAULT_OC_CONF"
            log "deny-all config installed for default user: $DEFAULT_OC_CONF"
        else
            # #570 (review a C1): a config byte-identical to a previously
            # SHIPPED deny-all template is kit-owned content, not a user
            # edit — update heals it (backup first, staged_write), so the
            # external_directory/autoupdate hardening reaches existing
            # installs too. A current-shape or user-edited config matches
            # no hash below and keeps the untouched contract.
            _da_stale="ea22893f04f6d0e2c47ed86e2bcb16fca695a9e4c5d29b8e4c220292291a37b4"
            _da_stale="$_da_stale 8acc09a8bdcf044173075cd9504c76c3de3d281fa801ef7a2550c71df39599c1"
            _da_stale="$_da_stale 6bf77d0b32d1d007ac396941a124c8340322b6ec228cedc9a74907aa2014ef5a"
            _da_stale="$_da_stale 3023ff29a8be14b26025762b6f2885e6e10cc2b291b77aff536a53ad62327623"
            _da_hash="$(sha256sum "$DEFAULT_OC_CONF" 2>/dev/null | cut -d" " -f1)"
            if [ -n "$_da_hash" ] &&
                printf '%s' "$_da_stale" | tr ' ' '\n' | grep -qxF "$_da_hash"; then
                _da_stamp=$(date +%Y%m%d-%H%M%S)
                # mv (not cp) mirrors install's backup arm: the backup
                # keeps the dev owner, and staged_write re-creates the
                # file itself. A failed backup must NOT lose the user's
                # file — heal aborts loud instead.
                # Backup-name pre-gate (issue #1038): a directory planted
                # at the generated _BAK_ name absorbs the mv — the live
                # config nests INSIDE it, rc 0, "backed up" claimed while
                # the file is gone from its name. A directory at the name
                # is refused exactly (a stale _BAK_ file still gets
                # overwritten, unchanged); the trip lands in the arm
                # below, the config stays at its path. The probe rides
                # the write's authority (sudo test — the #164 rule,
                # #1036 a V3).
                if ! sudo test -d "${DEFAULT_OC_CONF}_BAK_$_da_stamp" &&
                    sudo mv "$DEFAULT_OC_CONF" "${DEFAULT_OC_CONF}_BAK_$_da_stamp"; then
                    # (#822 U10) backup and write are a PAIR: after a
                    # successful backup mv the file exists only as _BAK_
                    # until staged_write lands — a bare staged_write
                    # failure aborted the update with the default user's
                    # config ABSENT and unnamed. The backup-failure arm's
                    # own contract ("a failed backup must NOT lose the
                    # user's file") mirrored onto the write arm: restore
                    # the original, warn loud (lib_deploy's failed-
                    # restore shape when even that does not complete).
                    if staged_write 664 "$DEFAULT_USER:$NEW_OPENCODE_GROUP" \
                        "$FILES_ROOT/opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc" \
                        "$DEFAULT_OC_CONF"; then
                        ui_success "stale kit deny-all healed for default user"
                        ui_detail "backup: ${DEFAULT_OC_CONF}_BAK_$_da_stamp"
                        log "deny-all config healed for default user: $DEFAULT_OC_CONF"
                    # Restore-name pre-gate (issue #1038): a directory
                    # planted at the live conf name between the backup mv
                    # and this restore absorbs the mv — the _BAK_ file
                    # nests INSIDE it, rc 0, "restored" claimed with the
                    # config absent from its path. The probe rides the
                    # write's authority (sudo test — the #164 rule,
                    # #1036 a V3); the trip lands in the arm below, which
                    # then names the _BAK_ file accurately (the mv never
                    # ran).
                    elif ! sudo test -d "$DEFAULT_OC_CONF" &&
                        sudo mv "${DEFAULT_OC_CONF}_BAK_$_da_stamp" "$DEFAULT_OC_CONF"; then
                        ui_warn "stale deny-all heal failed (staged_write) — the original""\
 config is restored, left untouched"
                        log "deny-all heal aborted: staged_write failed for $DEFAULT_OC_CONF (original restored)"
                    else
                        ui_warn "stale deny-all heal failed (staged_write) AND the automatic restore did not complete —"
                        ui_warn "  the original config is recoverable at ${DEFAULT_OC_CONF}_BAK_$_da_stamp""\
 (restore manually)"
                        log "deny-all heal: staged_write failed and AUTOMATIC RESTORE INCOMPLETE,""\
 manual material: ${DEFAULT_OC_CONF}_BAK_$_da_stamp"
                    fi
                else
                    ui_warn "cannot back up the stale deny-all config — left untouched"
                    log "deny-all heal aborted: backup failed for $DEFAULT_OC_CONF"
                fi
            else
                ui_detail "default-user config exists — left untouched (re-run install.sh to re-deploy)"
            fi
        fi
    fi
}

update_finalize_ddev_stamp() {
    # --- live ddev version for the install.conf refresh (issue #72) ------------------
    # DDEV_VERSION is an install-time stamp; a ddev upgrade leaves it behind.
    # Re-probe on every update so the stamp fallback stays honest. Ask the
    # kit's own helper first: ddev >= 1.25.4 refuses to run as root ("DDEV is
    # not designed to be run with root privileges", exit 1 before any output)
    # and updates run as root — the helper runs ddev exactly the way the kit
    # does (as the opencode user, HOME/DOCKER_HOST re-set). The direct binary
    # (PATH, then the two standard locations) is the fallback; when neither
    # answers, the old stamp survives.
    # The fallback preserves the OLD stamp — it baselines the file the
    # finalize rewrite will replace (#1226 b R1b, the W1 preservation
    # semantics), never the entry's seamed resolver: a seamed conf's
    # DDEV_VERSION must not land in the production conf via this path.
    NEW_DDEV_VERSION="$(sed -n 's/^DDEV_VERSION=//p' "$CONFDIR/install.conf" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)"
    _ddev_probe=""
    if [ -x "$LIBDIR/bin/ddev-as-opencode" ] && id "$OPENCODE_USER" >/dev/null 2>&1 && command -v sudo >/dev/null 2>&1; then
        _ddev_probe=$(sudo -n -u "$OPENCODE_USER" "$LIBDIR/bin/ddev-as-opencode" --version 2>/dev/null |
            grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed "s/^v//" || true)
    fi
    if [ -z "$_ddev_probe" ]; then
        _ddev_bin=""
        for _ddev_cand in "$(command -v ddev 2>/dev/null || true)" /usr/local/bin/ddev /usr/bin/ddev; do
            # Absolute-value gate (issue #1205, the #1120 family
            # shape): only an absolute candidate feeds the probes — a
            # relative command -v hit would classify against this
            # process's CWD.
            case "$_ddev_cand" in
                /*) [ -x "$_ddev_cand" ] && {
                    _ddev_bin="$_ddev_cand"
                    break
                } ;;
            esac
        done
        if [ -n "$_ddev_bin" ]; then
            # pr-309 b M1 (consistency): root-run fallback probe — root never
            # walks (verified round b), the neutral cwd is uniformity only.
            _ddev_probe=$( (cd / && "$_ddev_bin" --version) 2>/dev/null |
                grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed "s/^v//" || true)
        fi
    fi
    if [ -n "$_ddev_probe" ]; then
        NEW_DDEV_VERSION="$_ddev_probe"
    fi
}

update_finalize_install_conf() {
    # --- refresh install.conf (version stamp + group key) --------------------------
    # Atomic re-stamp (review 0.0.39h F6 — the C5 twin site: install.sh's stamp
    # got temp+mv in 0.0.39g, this rewrite still deployed via truncate-in-place
    # `sudo cp`): render the new content BESIDE the target, then mv it in — a
    # mid-write crash never leaves a partial install.conf. The sibling temp is
    # registered in the scratch registry. The grep guard is narrowed (0.0.39h
    # F4): rc 1 (empty result) stays benign, rc 2 (real read error) now dies
    # BEFORE any write — the old `|| true` masked it into a rewrite keeping
    # only the 4 re-stamped keys. The rc is captured OUTSIDE the write
    # pipeline: dash has no pipefail, `|| rc=$?` on the pipeline would only
    # ever see tee's 0.
    # Keys this update owns: VERSION (re-stamped), OPENCODE_GROUP (re-based to
    # the opencode usergroup), KIT_CHANNEL (re-stamped to the ref just updated
    # from), DDEV_VERSION (re-probed above — the fallback stays fresh).
    # The OPENCODE_GROUP write arm is charset-gated like the install twin's
    # stamp arms (#932 round a W1+S2): NEW_OPENCODE_GROUP is the live
    # `id -gn` probe result (update.sh's derivation, or its echo fallback
    # over the already-gated OPENCODE_USER) over a root-owned group
    # database — consumers source this file as root, and a value with a
    # newline injects conf lines the sourcing adopts. Refuse the switch
    # loud, the sanitized form in the message — the stamp is load-bearing,
    # no silent sanitize.
    case "$NEW_OPENCODE_GROUP" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _nog_bad="$(printf '%s' "$NEW_OPENCODE_GROUP" | tr -c 'A-Za-z0-9_.-' '?')"
            die "refusing to write install.conf — OPENCODE_GROUP has an invalid value ('$_nog_bad')"
            ;;
    esac
    # The DDEV_VERSION write arm is charset-gated like the sibling above
    # (issue #992 U5, the #932 round a W1+S2 shape): the conf fallback that
    # survives both probes is read quote-strip-only (update_finalize_ddev_stamp)
    # from the hand-editable conf, and consumers source this file as root —
    # a value with a newline injects conf lines the sourcing adopts. The
    # probe arms are regex-bounded ('v?[0-9]+\.[0-9]+\.[0-9]+', the install
    # twin's shape); only the fallback can carry foreign bytes. Refuse the
    # write loud, the sanitized form in the message — the stamp is
    # load-bearing (status renders it when no ddev binary answers), no
    # silent sanitize. The [.-]*/[.] edge arms refuse dash/dot-led and
    # dot-tailed stamps (garbage forms for a version stamp). The
    # ui_success/log rows below interpolate the gate-passed value — the
    # sibling OPENCODE_GROUP construction, no separate render strip on
    # this path.
    case "$NEW_DDEV_VERSION" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _ndv_bad="$(printf '%s' "$NEW_DDEV_VERSION" | tr -c 'A-Za-z0-9_.-' '?')"
            die "refusing to write install.conf — DDEV_VERSION has an invalid value ('$_ndv_bad')"
            ;;
    esac
    # Per-process suffix (0.0.42f C1): the fixed name let concurrent runs
    # clobber each other's staging file (root-created by the tee below —
    # mktemp cannot create in the root-only conf dir).
    # Stable merge, no sort -u (#965 S7): the old `| sort -u` reordered
    # and deduped the WHOLE file — comment structure destroyed among the
    # keys, duplicate keep-lines collapsed — on bytes the kit itself calls
    # hand-editable (update_finalize_default_config's words). Readers take
    # the LAST occurrence of a key (`tail -1` at the sed readers, last
    # assignment wins in the sourcing readers — status.sh, uninstall-core),
    # so order and duplicates never carried semantics: the
    # keep-lines now stay in the operator's order, comments stay where
    # they were, and the four owned keys (removed from the keep by the
    # grep above) append exactly once each, in a fixed order. The rewrite
    # stays idempotent: a re-run re-stamps the same values over the same
    # keep.
    # Planted-directory gate (#1035 W2, the ensure_local_file gate's
    # shape): mv with a DIRECTORY at the destination relocates the
    # twin INSIDE it, rc 0 — the flip "succeeds" with no conf at the
    # name, the failure arm never fires. Refuse loud before staging
    # (the gate->op window is the accepted house shape); the probe
    # rides the write's authority (sudo — the #164 rule, #1036 a V3).
    if sudo test -d "$CONFDIR/install.conf"; then
        die "cannot rewrite $CONFDIR/install.conf (it is a directory) — install.conf left untouched"
    fi
    _INSTALL_CONF_TMP="$CONFDIR/install.conf.opk-new.$$"
    _tmp_track "$_INSTALL_CONF_TMP"
    # rc 1 here is the unambiguous designed no-match arm (issue #1048
    # family note): this grep runs unwrapped (root here — a masquerade
    # needs a sudo WRAPPER, not privilege) — a sudo-wrapped consumer of
    # this contract must split rc 1 by a stderr side file
    # (management/config.sh projects_remove does).
    _ic_rc=0
    # The rewrite baselines the file it REPLACES: this block stages and
    # flips the canonical $CONFDIR/install.conf, so the keep-read reads
    # that same production file — never the entry's OPK_INSTALL_CONF-
    # seamed resolver (#1226 a W1: the hoisted seam spelling decoupled
    # the two sides, and a seamed root update would have rebuilt the
    # real conf from the seam file's key set). The preserved-input side
    # stays CONFDIR-bound across both finalize functions (the DDEV
    # fallback in update_finalize_ddev_stamp likewise, #1226 b R1b); the
    # seam covers reads (testability), never the rewrite's preserved
    # inputs.
    _ic_keep=$(grep -v -e '^VERSION=' -e '^OPENCODE_GROUP=' -e '^KIT_CHANNEL=' \
        -e '^DDEV_VERSION=' "$CONFDIR/install.conf" 2>/dev/null) || _ic_rc=$?
    [ "$_ic_rc" -le 1 ] || {
        # Display twin (#1076 pr 2 — the _lib_disp class comment; A4):
        # the die row names the conf path; the grep rc stays the
        # recorded numeric disposition.
        _install_conf_disp="$(printf '%s' "$CONFDIR/install.conf" | tr -c 'A-Za-z0-9_./-' '?')"
        die "cannot read $_install_conf_disp (grep rc $_ic_rc) — install.conf left untouched"
    }
    {
        if [ -n "$_ic_keep" ]; then printf '%s\n' "$_ic_keep"; fi
        echo "OPENCODE_GROUP=$NEW_OPENCODE_GROUP"
        echo "KIT_CHANNEL=$KIT_BRANCH"
        echo "VERSION=$VERSION"
        echo "DDEV_VERSION=$NEW_DDEV_VERSION"
    } | sudo tee "$_INSTALL_CONF_TMP" >/dev/null ||
        die "cannot stage the install.conf rewrite — $CONFDIR/install.conf left unchanged"
    sudo chmod 644 "$_INSTALL_CONF_TMP" ||
        die "cannot harden the staged install.conf — $CONFDIR/install.conf left unchanged"
    sudo mv -f "$_INSTALL_CONF_TMP" "$CONFDIR/install.conf" ||
        die "cannot flip the staged install.conf into place — $CONFDIR/install.conf left unchanged"
    ui_success "install.conf updated: VERSION=$VERSION CHANNEL=$KIT_BRANCH""\
 OPENCODE_GROUP=$NEW_OPENCODE_GROUP DDEV_VERSION=$NEW_DDEV_VERSION"
    log "install.conf updated: VERSION=$VERSION CHANNEL=$KIT_BRANCH""\
 OPENCODE_GROUP=$NEW_OPENCODE_GROUP DDEV_VERSION=$NEW_DDEV_VERSION"
}

update_finalize_tui_files() {
    # --- TUI mode display user files (internal/records/_archive/design/plan-ui-tui-opencode.md) ---------
    # Same only-if-absent-or-kit-written policy as install.sh (marker key
    # _opencode_permissions_kit) — for the tui.json FILES: a file WITHOUT
    # the marker is kept (user-authored); the deployed kit-written file
    # keeps the marker and is refreshed — edits to it do NOT survive
    # (take ownership by removing the marker). The danger theme copy
    # below is the install.sh twin without a marker (#661 P6): it
    # refreshes UNCONDITIONALLY whenever the sibling tui.json gate
    # passes — a hand-customized deployed danger theme is overwritten
    # (deliberate, see install.sh step 8c). The write
    # goes through the shared staged_write helper (review 0.0.39g S1 —
    # sourced early, see the top of this script): the target dir is
    # agent-owned, root cp/chown must never follow a planted symlink; a
    # user-managed symlink at the destination is skipped, never written
    # through.
    OC_TUI_DIR="/home/$OPENCODE_USER/.config/opencode"
    OC_TUI_CONF="$OC_TUI_DIR/tui.json"
    # Chain gate BEFORE mkdir -p (review 0.0.39h F2): a linked PARENT
    # (~/.config, ~/.config/opencode) or a linked .config/opencode leaf
    # passes `sudo mkdir -p` silently and would redirect the staged_write mv
    # into the link target. Skip loudly (user-managed).
    if ! agent_home_sane "$OPENCODE_USER" "$OC_TUI_DIR"; then
        ui_detail "the chain to $OC_TUI_CONF contains a symlink — TUI mode display NOT refreshed (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
        log "tui mode display skipped: symlink in the chain to $OC_TUI_CONF — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    else
        sudo mkdir -p "$OC_TUI_DIR"
        if [ -L "$OC_TUI_CONF" ]; then
            log "tui mode display skipped: $OC_TUI_CONF is a symlink (user-managed)"
        elif [ ! -f "$OC_TUI_CONF" ] || grep -q '"_opencode_permissions_kit"' "$OC_TUI_CONF" 2>/dev/null; then
            staged_write 664 "$OPENCODE_USER:$NEW_OPENCODE_GROUP" "$LIBDIR/tui/tui.json" "$OC_TUI_CONF"
            log "tui mode display refreshed: $OC_TUI_CONF"
        fi
    fi
    DEFAULT_TUI_CONF="$DEFAULT_HOME/.config/opencode/tui.json"
    DEFAULT_THEME_DIR="$DEFAULT_HOME/.config/opencode/themes"
    # Designed empty arm (#900 a X1, narrowed to this DEV block in
    # pr-00900 b B1): the agent-addressed tui.json refresh above and the
    # registration below run regardless — only the developer-addressed
    # theme writes are gated. A conf-emptied DEFAULT_USER can never
    # redirect them into /home/.config (the emptied state's DEFAULT_HOME
    # is empty — update.sh resolves no fallback home, issue #1047), a
    # missing developer home never
    # into a nonexistent /home/<user> chain (pr-00900 c E3 splits the
    # two states' destinations). The two causes carry separate rows
    # (pr-00900 b B2), the shell-startup sibling's pattern.
    if [ -z "$DEFAULT_USER" ]; then
        ui_warn "tui theme files skipped: install.conf has no valid DEFAULT_USER"
        log "tui theme files skipped: DEFAULT_USER empty (invalid conf value)"
    elif [ ! -d "$DEFAULT_HOME" ]; then
        ui_warn "tui theme files skipped: home '$DEFAULT_HOME' of '$DEFAULT_USER' does not exist"
        log "tui theme files skipped: missing developer home $DEFAULT_HOME"
    elif ! dev_home_sane "$DEFAULT_HOME" "$DEFAULT_THEME_DIR"; then
        # Dev-side belt (issue #960 — the twin of the agent arm above):
        # a whole-home row's persisted baseline keeps the agent
        # group-write over the developer home (pre-#1210 registrations;
        # later rows are refused or skipped since #1210), so the dev
        # side carries the same planted-link risk as the agent side. Why the walker exists and
        # where the trust boundary stays: staged-write.sh's
        # dev_home_sane docstring. The walk runs BEFORE mkdir -p (the
        # 0.0.39h F2 shape): a linked parent passes `sudo mkdir -p`
        # silently and redirects every write below it.
        ui_detail "the chain to $DEFAULT_THEME_DIR contains a symlink — danger theme NOT refreshed (user-managed)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
        log "tui danger theme skipped: symlink in the chain to $DEFAULT_THEME_DIR — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
    elif [ -L "$DEFAULT_TUI_CONF" ]; then
        log "tui danger theme skipped: $DEFAULT_TUI_CONF is a symlink (user-managed)"
    elif [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then
        log "tui danger theme skipped: $DEFAULT_THEME_DIR/opencode-danger.json is a symlink (user-managed)"
    elif [ ! -f "$DEFAULT_TUI_CONF" ] || grep -q '"_opencode_permissions_kit"' "$DEFAULT_TUI_CONF" 2>/dev/null; then
        sudo mkdir -p "$DEFAULT_THEME_DIR"
        # The destination writes route through staged_write (issue #1026
        # S1 — the install twin's shape): GNU cp writes THROUGH a
        # destination symlink (leaves the link a link, overwrites the
        # pointed file's content — probed 2026-12-09), so a link swapped
        # into the gate→cp window would take the kit-constant theme
        # content at an attacker-chosen path. staged_write's mv REPLACES
        # a planted link instead of following it (the 0.0.39g S1
        # contract); the leaf POLICY (a user-managed link is skipped,
        # never destroyed) is decided by the [ -L ] checks above — the
        # agent-side OC_TUI_CONF arm's exact shape.
        staged_write 664 "$DEFAULT_USER:$NEW_OPENCODE_GROUP" \
            "$LIBDIR/tui/opencode-danger.theme.json" "$DEFAULT_THEME_DIR/opencode-danger.json"
        staged_write 664 "$DEFAULT_USER:$NEW_OPENCODE_GROUP" \
            "$LIBDIR/tui/tui-danger.json" "$DEFAULT_TUI_CONF"
        # Exec-time re-walk (the .config/.agents sibling idiom, pr-00429
        # a C3 — the #267 L5 shape): the chain + leaf gates above precede
        # sixteen sudo spawns (mkdir, two staged_write calls at six each,
        # then the ownership acts), and while a whole-home row stands
        # (issue #960 — registration refuses it since #1210, a pre-#1210
        # baseline persists on disk) the dev home is agent-writable — a link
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
        # re-walk. The acts stay TARGETED (issue #995 W9, the install
        # arm's shape): the recursion of a `chown -h -R` over the
        # themes dir re-owned every pre-existing custom theme in it —
        # the agent group gains whatever those file modes grant (a
        # group-writable theme hands over write access; ownership
        # mutates either way) against the user-managed policy.
        # Measured (GNU chown, default -P): a linked operand
        # is lchowned ITSELF and never descended, but the recursion
        # over a real operand dir re-owns every file inside —
        # re-owned now are the themes dir inode (by kit design, so
        # the developer manages their own themes) and the two
        # kit-written files (staged_write plus the belt legs below);
        # pre-existing custom themes keep their owners. A run from an
        # older kit vintage may already have re-owned custom themes;
        # the original owners are unknowable, that damage cannot be
        # undone here — this run stops applying it.
        if ! dev_home_sane "$DEFAULT_HOME" "$DEFAULT_THEME_DIR" ||
            [ -L "$DEFAULT_TUI_CONF" ] ||
            [ -L "$DEFAULT_THEME_DIR/opencode-danger.json" ]; then
            # Display twin (issue #1295, the S4 rider): DEFAULT_THEME_DIR
            # composes over the un-gated getent home (update.sh's
            # install_dev_home_resolve twin), so a control byte in the
            # root-owned passwd db reaches this row's interpolation. The
            # trip row shows the sanitized copy; the raw path stays every
            # operand (the re-walk probes, the chown/chmod acts, the log
            # row — the log arm is the log() channel scrub's, #1076 pr 1).
            _theme_dir_disp="$(printf '%s' "$DEFAULT_THEME_DIR" | tr -c 'A-Za-z0-9_./-' '?')"
            ui_detail "a chain component or destination leaf turned into a symlink mid-step""\
 — danger theme staged but the themes dir ownership was NOT applied (user-managed);""\
 re-run the update to normalize $_theme_dir_disp (the symlink must go first)""\
 — or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
            log "tui danger theme: exec-time re-walk tripped after the staged writes""\
 — dir ownership skipped for $DEFAULT_THEME_DIR — or the home-sane""\
 gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)"
        else
            sudo chown -h "$DEFAULT_USER:$NEW_OPENCODE_GROUP" -- "$DEFAULT_THEME_DIR"
            sudo chown -h "$DEFAULT_USER:$NEW_OPENCODE_GROUP" -- "$DEFAULT_TUI_CONF"
            sudo chmod 664 "$DEFAULT_TUI_CONF" "$DEFAULT_THEME_DIR/opencode-danger.json"
            log "tui danger theme refreshed: $DEFAULT_TUI_CONF"
        fi
    fi

    # opencode 2.x (issue #80, #99): keep the TUI mode registration anchored
    # to the installed major — register the kit-mode-2x.tsx plugin dir on 2.x,
    # remove it on 1.x (the 1.x tui.json/danger theme are major-agnostic and
    # stay). The major comes from the install.conf stamp, freshly re-stamped
    # by any binary upgrade above.
    # Sanitized at the extraction point (the current_opencode_major twin,
    # #842 — the class sweep found this second extraction of the same
    # hand-editable stamp): control bytes become '?' before the value
    # reaches sync_tui_registration's transcript arms.
    # Rides the entry's OPK_INSTALL_CONF-covered resolver (#1172 U3 —
    # see current_opencode_major above).
    _oc_major=$(sed -n 's/^OPENCODE_MAJOR=//p' "$INSTALL_CONF" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
    _oc_major="$(printf '%s' "$_oc_major" | tr -c 'A-Za-z0-9_.-' '?' 2>/dev/null || true)"
    [ -n "$_oc_major" ] || _oc_major=1
    sync_tui_registration "$_oc_major"
}
