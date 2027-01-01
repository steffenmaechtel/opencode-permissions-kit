# shellcheck shell=sh
# opencode permissions kit -- openchamber-core.sh
#
# The opk openchamber-secure subcommand's logic (#415 wave 1, the
# #346 wave shape): the former case arm of bin/opk, moved verbatim
# (pure code movement -- the normalized body equals the old arm
# modulo indent; in CODE nothing differs at all, and the old arm's
# lead comment was hoisted into this header). The dispatcher
# sources this lib and calls openchamber_core with the args after
# the subcommand. Sourced (never executed) by bin/opk through its
# $LIBDIR (SELF-resolved: the checkout copy when run from a
# checkout, the deployed tree otherwise -- bin/opk always has a
# real $0, no stdin-run anchor needed here), loud abort when the
# lib is missing (the #165 class: no silent arm drop); the pairing
# guard in the dispatcher refuses a version-skewed pairing.
#
# POSIX sh, no top-level side effects (definitions and comments
# only). The function runs in the CALLER's shell (bin/opk sets
# set -u only) and reads the globals the dispatcher sets before
# the call: LIBDIR (the auto-sudo hop re-enters bin/opk through
# it), INSTALL_CONF, the ui_* helpers (or their dispatcher
# fallbacks) and oc_bypass_bin (the bypass-binary probe, which
# stays in bin/opk -- a dispatcher-level helper like the ui
# fallbacks). It exits the script on usage errors and after the
# run (the arm did the same); the flag parse runs BEFORE the
# sudo hop, so usage errors need no elevation.
#
# OpenChamber hardening (issue #154, hoisted from the old arm's
# lead comment, internal/records/openchamber-2x-hardening.md):
# write the admin-owned policy pin (/etc/openchamber/policy.json)
# that makes OpenChamber spawn the kit wrapper -- retroactively
# defusing a one-click settings pin -- record the opt-in (opk
# update re-applies the pin), and with consent remove leftover
# bypass binaries + the settings pin (a pin without binaries
# hangs OpenChamber at startup). Idempotent. Auto-sudo like
# config/update.

openchamber_core() {
    OC_YES=false
    for _oca in "$@"; do
        case "$_oca" in
            --yes) OC_YES=true ;;
            *)
                ui_error "unknown flag for openchamber-secure: $_oca (only --yes)"
                exit 1
                ;;
        esac
    done
    if [ "$(id -u)" -ne 0 ]; then
        # Loop guard (#479 a F24, handover-core's OPK_HANDOVER_ROOT
        # shape): this arm re-enters bin/opk, which dispatches back
        # here — a sudo that exits 0 without actually elevating (fake
        # or broken sudo) would exec this cycle forever. Refuse on the
        # marker the re-exec itself carries.
        if [ "${OPK_OPENCHAMBER_ROOT:-}" = "1" ]; then
            ui_error "openchamber-secure: sudo did not elevate — giving up"
            exit 1
        fi
        exec sudo env OPK_OPENCHAMBER_ROOT=1 sh "$LIBDIR/bin/opk" openchamber-secure "$@"
    fi
    # Running as root from here.
    _oc_duser=$(sed -n 's/^DEFAULT_USER=//p' "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
    if [ -z "$_oc_duser" ]; then
        ui_error "DEFAULT_USER not found in $INSTALL_CONF — is the kit installed?"
        exit 1
    fi
    # Shape-gate the conf value (#892, the #670 a M2 sibling idiom):
    # a flag-shaped value (`-n`, `--`) would reach the getent operand
    # and the sudo -u re-exec below as a FLAG — both refuse there with
    # their own confusing errors past this command's designed conf
    # refusal, and the leftover scan degrades behind them (its F22
    # skip row is where the degradation is named). No canonical
    # literal exists for the developer user — refuse, the sanitized
    # form in the message (pr-00263 a F9 class).
    case "$_oc_duser" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _oc_bad="$(printf '%s' "$_oc_duser" | tr -c 'A-Za-z0-9_.-' '?')"
            ui_error "invalid DEFAULT_USER value in $INSTALL_CONF ('$_oc_bad')"
            exit 1
            ;;
    esac
    ui_info "Writing the OpenChamber policy pin ..."
    # 0.0.47a F1: this explicit command DOES replace divergent content
    # (that is its job) — but never silently: announce the replacement.
    _oc_expected='{ "opencodeBinary": "/usr/local/bin/opencode" }'
    if [ -f /etc/openchamber/policy.json ] &&
        [ "$(cat /etc/openchamber/policy.json 2>/dev/null)" != "$_oc_expected" ]; then
        ui_info "existing /etc/openchamber/policy.json diverges from the kit pin — replacing it"
    fi
    mkdir -p /etc/openchamber
    # Staging-dir gate (issue #933 S4, the staged-write link discipline's
    # dir half; pr-01110 a F1 widens it to the mode): mkdir -p on a
    # PRE-EXISTING dir leaves owner and mode untouched — a third-party
    # OpenChamber deployment's service-account /etc/openchamber (or a
    # root-owned dir with group/other write bits) lets a non-root writer
    # pre-plant a symlink at the pid-predictable temp name below and turn
    # the root open into a write-through-link. Refuse loud before staging
    # — this command's whole job is the pin, so it fails instead of
    # staging unsafely (the final mv arm is safe but never reached from
    # here). A stat failure answers empty -> refuse (fail-closed). The
    # mode compare zero-pads BEFORE the bitwise and (probed in dash and
    # bash: stat prints bare digits with no leading zero, read as
    # decimal — 777 & 18 = 0 masks the 0777-family write bits, 755 &
    # 18 = 18 false-refuses a healthy dir; the zero-pad restores the
    # octal base and makes both correct).
    _oc_dir_owner="$(stat -c %u /etc/openchamber 2>/dev/null)" || _oc_dir_owner=""
    _oc_dir_mode="$(stat -c %a /etc/openchamber 2>/dev/null)" || _oc_dir_mode=""
    if [ "$_oc_dir_owner" != "0" ] || [ -z "$_oc_dir_mode" ] ||
        [ "$((0$_oc_dir_mode & 0022))" -ne 0 ]; then
        ui_error "openchamber-secure: /etc/openchamber is not root-owned, allows""\
 non-root writes, or could not be probed — refusing to stage the policy pin there"
        ui_detail "adopt it: sudo chown root:root /etc/openchamber""\
 && sudo chmod go-w /etc/openchamber, then re-run opk openchamber-secure"
        exit 1
    fi
    # Planted-directory gate (#1035 W2, the ensure_local_file gate's
    # shape): GNU mv with an existing DIRECTORY at the destination
    # relocates the twin INSIDE it, rc 0 — the flip "succeeds" with no
    # file at the name, the failure arm never fires, the staged twin
    # strands inside the planted dir. Refuse loud before staging; the
    # surviving gate->op window is the accepted house shape
    # (doctor-core's own comment).
    if [ -d /etc/openchamber/policy.json ]; then
        ui_error "/etc/openchamber/policy.json is a directory — cannot install the policy pin into it"
        exit 1
    fi
    # Atomic stage+mv (#211 a F17, the 0.0.44a V10 sibling gap): a
    # kill mid-redirect used to leave a truncated/empty policy.json
    # and silently deactivate the pin — the live file now flips via
    # rename only, the truncate window sits on the pid-suffixed
    # temp (0.0.42e C5 shape).
    _ocp_tmp="/etc/openchamber/policy.json.opk-new.$$"
    # The write's rc is gated too (#211 c W7): opk carries no set -e,
    # so a partially-written temp (create ok, write fails — ENOSPC)
    # flowed through chown || true and chmod+mv — both succeed on the
    # truncated file — installing a broken pin under ui_success.
    # (Deliberately an `|| { …; }` one-liner: the F17 pin's extract
    # ends at this block's first 4-space `fi` — a second one would
    # truncate it.)
    printf '{ "opencodeBinary": "/usr/local/bin/opencode" }\n' >"$_ocp_tmp" ||
        {
            rm -f "$_ocp_tmp" || true
            ui_error "could not stage the policy pin (write to the temp failed)"
            exit 1
        }
    chown root:root "$_ocp_tmp" 2>/dev/null || true
    # Failure path cleans the staged temp (#211 b W8): opk carries
    # no cleanup trap, and the pid suffix means a stranded
    # root-owned .opk-new.$$ in /etc is never cleaned by a later
    # run. mv -f replaces a symlink at policy.json rather than
    # writing through it (#211 b W19) — the announced replace is
    # this command's documented job.
    if ! { chmod 644 "$_ocp_tmp" && mv -f "$_ocp_tmp" /etc/openchamber/policy.json; }; then
        rm -f "$_ocp_tmp" || true
        ui_error "could not install the policy pin (chmod/mv on the staged temp failed)"
        exit 1
    fi
    ui_success "policy pin active: /etc/openchamber/policy.json -> /usr/local/bin/opencode"
    # Record the opt-in so update.sh keeps re-applying the pin.
    # --follow-symlinks: conf-sweep rider, no-op on the regular file (#893
    # WO-B); GNU sed required — busybox/BSD seds error on the flag (#895 b B2).
    # Three-way gate + observed writes (#902 D7): a dead probe (rc >= 2)
    # must not route like a clean no-match into the append arm (a duplicate
    # policy line), and a failed write is named — opk runs without set -e,
    # so the bare arms used to flow through silently past the success row
    # above.
    _ocp_probe_rc=0
    grep -q '^OPENCHAMBER_POLICY=' "$INSTALL_CONF" 2>/dev/null || _ocp_probe_rc=$?
    if [ "$_ocp_probe_rc" -eq 0 ]; then
        sed -i --follow-symlinks 's/^OPENCHAMBER_POLICY=.*/OPENCHAMBER_POLICY=yes/' "$INSTALL_CONF" ||
            ui_warn "could not re-stamp the openchamber policy opt-in in $INSTALL_CONF — updates will not re-apply the pin"
    elif [ "$_ocp_probe_rc" -eq 1 ]; then
        printf '\nOPENCHAMBER_POLICY=yes\n' >>"$INSTALL_CONF" ||
            ui_warn "could not record the openchamber policy opt-in in $INSTALL_CONF — updates will not re-apply the pin"
    else
        ui_warn "could not probe $INSTALL_CONF for the openchamber policy opt-in (grep rc=$_ocp_probe_rc) — opt-in not recorded"
    fi
    # Leftover bypass files: inert under the policy, but removing them
    # now avoids the startup hang if the policy ever disappears.
    # HOME via getent, not /home/<user> (0.0.43b W1 class); a kit
    # symlink to the wrapper is never a bypass binary (0.0.47a F3).
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): only an absolute executable getent first-hit feeds the
    # resolution — a planted or broken getent never executes; the empty
    # home takes the degraded skip arm below (fail-soft scan surface).
    _oc_ge_bin="$(command -v getent 2>/dev/null || true)"
    _oc_ge_ok=0
    case "$_oc_ge_bin" in
        /*) [ -x "$_oc_ge_bin" ] && _oc_ge_ok=1 ;;
    esac
    _oc_home=""
    if [ "$_oc_ge_ok" -eq 1 ]; then
        _oc_home=$(getent passwd "$_oc_duser" 2>/dev/null | cut -d: -f6 || true)
    fi
    if [ -z "$_oc_home" ]; then
        # F22 class (the #842 transcript-forgery family, discharged
        # through the #846 render-strip sweep): the conf-extracted
        # developer name prints stripped — raw conf bytes cannot forge
        # the ui row (the getent consumer above degrades loud on such a
        # name; this is the row that names the degradation).
        _oc_du_show="$(printf '%s' "$_oc_duser" | tr -d '\000-\037\177')"
        ui_detail "could not resolve the home of '$_oc_du_show' — leftover scan skipped""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
        ui_detail "restart OpenChamber if it is running (full stop + start)"
        exit 0
    fi
    # Display twin (issue #1263, the #1070/#921 idiom): _oc_home is
    # getent probe output over a hand-editable root-owned passwd db, no
    # shape gate covers it — every byte outside the path allowlist
    # (A-Za-z0-9_./-) becomes '?'; the raw home stays every operand
    # below (the classifier probes, the rm legs, the settings edit).
    _oc_home_disp="$(printf '%s' "$_oc_home" | tr -c 'A-Za-z0-9_./-' '?')"
    _oc_found=""
    _oc_bin_skip=""
    for _ocn in opencode opencode2; do
        if oc_bypass_bin "$_oc_home/.opencode/bin/$_ocn"; then
            _oc_found="x"
        elif [ -e "$_oc_home/.opencode/bin/$_ocn" ] &&
            [ ! -f "$_oc_home/.opencode/bin/$_ocn" ]; then
            # Not a bypass binary AND not a regular file (#1251 a B1,
            # the settings-side idiom at the pin check below): the
            # regular-file probe dropped FIFO/socket/symlink->dir
            # plants from every consumer site silently — name them
            # here instead of the none-found row rendering over them.
            # The arm tests non-regularity ITSELF, never inferring it
            # from the classifier's verdict (#1251 b A1): rc 1 has the
            # second disjoint cause of the F3 kit-symlink exemption,
            # and that shape is a regular file the shell itself calls
            # regular — silent is its correct disposition.
            ui_warn "bin path not checked: $_oc_home_disp/.opencode/bin/$_ocn is not a regular file"
            _oc_bin_skip=1
        fi
    done
    _oc_settings="$_oc_home/.config/openchamber/settings.json"
    _oc_settings_disp="$_oc_home_disp/.config/openchamber/settings.json"
    # Classify before the root grep (#1000 S2): a whole-home row's
    # persisted baseline (pre-#1210 registrations; later rows are
    # refused or skipped since #1210) keeps every file under
    # the developer home agent-writable, so the settings path can carry
    # a planted FIFO as a STANDING file — grep would open it as root and
    # block until a writer appears (the root run hangs; probed rc 124).
    # Only a regular, non-symlink file is read (the update-core
    # marker-grep discipline: [ -L ] first, then [ -f ]); absence stays
    # the silent no-pin case, everything else skips loud. The surviving
    # classify->grep window is the accepted house shape.
    _oc_st_skip=""
    if [ -L "$_oc_settings" ]; then
        ui_warn "settings pin not checked: $_oc_settings_disp is a symlink (user-managed or planted)"
        _oc_st_skip=1
    elif [ -e "$_oc_settings" ] && [ ! -f "$_oc_settings" ]; then
        ui_warn "settings pin not checked: $_oc_settings_disp is not a regular file"
        _oc_st_skip=1
    elif grep -q '"opencodeBinary"' "$_oc_settings" 2>/dev/null; then
        _oc_found="x$_oc_found"
    fi
    if [ -z "$_oc_found" ]; then
        if [ -n "$_oc_bin_skip" ]; then
            ui_detail "no leftover bypass binaries found (non-regular bin paths not checked above)"
        elif [ -n "$_oc_st_skip" ]; then
            ui_detail "no leftover bypass binaries found (settings pin not checked above)"
        else
            ui_detail "no leftover bypass files found"
        fi
        ui_detail "restart OpenChamber if it is running (full stop + start)"
        exit 0
    fi
    echo ""
    ui_info "Leftover bypass files found (inert under the policy):"
    for _ocn in opencode opencode2; do
        oc_bypass_bin "$_oc_home/.opencode/bin/$_ocn" &&
            ui_detail "  $_oc_home_disp/.opencode/bin/$_ocn"
    done
    # Same classification (#1000 S2) — no root grep on a non-regular
    # file (the skip row above already named it).
    if [ ! -L "$_oc_settings" ] && [ -f "$_oc_settings" ] &&
        grep -q '"opencodeBinary"' "$_oc_settings" 2>/dev/null; then
        ui_detail "  settings pin: \"opencodeBinary\" in $_oc_settings_disp"
    fi
    if [ "$OC_YES" != true ]; then
        # (#370 a E3): default n (the conventions' system-change
        # direction, agent/conventions.md "Interactive prompts" —
        # removal changes the system; under the OLD y default an
        # unattended EOF — which then followed the caller's default —
        # REMOVED the bypass files). Since #924 U3 every ui_confirm
        # declines a failed read under any default, so n now guards
        # Enter/garbage resolution; scripted callers use --yes.
        if ! ui_confirm "Remove them now?" "n"; then
            ui_detail "kept — 'sudo opk openchamber-secure' removes them later"
            ui_detail "restart OpenChamber if it is running (full stop + start)"
            exit 0
        fi
    fi
    for _ocn in opencode opencode2; do
        oc_bypass_bin "$_oc_home/.opencode/bin/$_ocn" &&
            rm -f "$_oc_home/.opencode/bin/$_ocn"
    done
    # Post-removal recheck (#1175 W7, the settings-side idiom below):
    # the old success row was unconditional — a surviving plant (a
    # failed rm: permissions, a race under the prompt) printed over
    # it. The same classification re-asks the paths; a survivor names
    # itself and fails the run (the settings failure arm's shape).
    # The survivor list is display data (the error row renders it, no
    # other consumer): it accumulates the SCRUBBED carrier copies
    # (#1263, the home twin above) — a scrub never maps non-empty to
    # empty, so the non-empty gate keeps its discriminating power; the
    # classifier probes below still run on the raw home.
    _oc_bins_left_disp=""
    for _ocn in opencode opencode2; do
        oc_bypass_bin "$_oc_home/.opencode/bin/$_ocn" &&
            _oc_bins_left_disp="$_oc_bins_left_disp $_oc_home_disp/.opencode/bin/$_ocn"
    done
    if [ -n "$_oc_bins_left_disp" ]; then
        ui_error "bypass binaries survived removal:${_oc_bins_left_disp}"
        ui_error "remove them by hand, then re-run: sudo opk openchamber-secure"
        exit 1
    fi
    ui_success "bypass binaries removed (if present)"
    # Reclassified at the recheck (#1000 S2): the consent prompt sat
    # between the first scan and here — the path's state can have
    # changed under the prompt.
    if [ ! -L "$_oc_settings" ] && [ -f "$_oc_settings" ] &&
        grep -q '"opencodeBinary"' "$_oc_settings" 2>/dev/null; then
        # Guard and execution share ONE resolution context (#244 f W2,
        # the e-S1 class): the guard runs inside the sudo context, so
        # a secure_path that differs from the caller's PATH cannot make
        # the two disagree (not-found noise on one arm, a skipped edit
        # sudo could perform on the other). Operands pass as argv to
        # the inner sh; the heredoc feeds python3's stdin through it.
        # -I (#249, review a C2): the tui-plugin twin's shape — the
        # edit must not follow a poisoned PYTHONHOME/PYTHONPATH
        # (sudo's env_reset strips them today; env_keep re-opens it).
        if sudo -u "$_oc_duser" sh -c 'command -v python3 >/dev/null 2>&1 && exec python3 -I "$@"' \
            opk-settings-edit - "$_oc_settings" <<'PYEOF'
import json, sys, pathlib
p = pathlib.Path(sys.argv[1])
try:
    d = json.loads(p.read_text())
except ValueError:
    sys.exit(1)
if isinstance(d, dict) and "opencodeBinary" in d:
    del d["opencodeBinary"]
    p.write_text(json.dumps(d, indent=2) + "\n")
else:
    # No key removed (#244 g S1): the caller's grep hit the literal
    # as a VALUE — report failure instead of a false success.
    sys.exit(1)
PYEOF
        then
            ui_success "settings pin removed from $_oc_settings_disp"
        else
            # Four rc-1 causes share this branch, deliberately
            # (#244 h S3): no key removed (g S1), unparseable
            # JSON, python3 missing, write failure — all fail
            # closed; the unit pin separates via empty stderr.
            # pr-00263 c C2: failing closed includes the rc — the
            # branch used to fall through to exit 0.
            ui_error "could not update $_oc_settings_disp — remove the \"opencodeBinary\""
            ui_error "entry (key or value) by hand — docs/how-to/openchamber.md"
            exit 1
        fi
    fi
    ui_detail "restart OpenChamber if it is running (full stop + start)"
}
