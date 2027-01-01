# shellcheck shell=sh
# opencode permissions kit -- status-core.sh
#
# The status report's section logic (issue #346, wave 1): every report
# section of management/status.sh as a function — pure code movement,
# output order byte-identical. Sourced (never executed) by status.sh,
# checkout-first; POSIX sh, no top-level side effects (definitions and
# comments only), zero runtime dependencies beyond the probes the report
# itself names (world A) and the cross-lib functions the entry sources
# behind file guards (git-check, the ddev/update-check/advisories libs,
# and — for the Git protection section, #764 — sh/git-protection-core.sh;
# every such call site is command-v-guarded with a counted fallback row). The functions run in the CALLER's shell under
# its `set -u`: they read the globals status.sh main sets (LIBDIR,
# VERSION, KIT_CHANNEL, DEFAULT_USER, OPENCODE_USER, OPENCODE_GROUP,
# CONTAINER_BACKEND, DDEV_VERSION, PROJECTS_CONF, STATUS_SHORT) and bump
# the ui.sh severity counters (UI_ROWS_OK/WARN/BAD) with every row they
# print — the summary's verdict tallies exactly what these sections
# printed, in the main shell (that is why the scan loops feed from temp
# files, not pipes). Cross-section state stays global by design:
# ADV_VER (advisories verdict, consumed by the WSL2 bridge row) and the
# _st_py_* progress-interpreter cache.

# _opk_timeout_ok: cached two-class timeout probe (#248) — `command -v`
# proves findability, not function; a findable-but-broken timeout used
# to fail the bounded version probes below outright. Only a timeout
# that actually runs `true` counts; everything else takes the
# unguarded fallback arm (the absent-timeout trade every site already
# makes). Residual, accepted: a timeout that hangs on trivial use
# hangs the probe — nothing left to bound it. Identical copies:
# sh/update-core.sh and bin/opencode-as-opencode (no shared lib reaches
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

# --- live progress for the project-root scans (issue #210) ------------------------
# The ddev share scan and the Windows hosts scan below walk every
# registered project root with find — on WSL with many git projects and
# a cold page cache that runs minutes in complete silence right after
# the "ddev settings" row (issue #210). Same live-counter pattern as
# the group baseline's _fsb_count_tee (issue #14, sh/fs-baseline.sh),
# tuned for a report: the tee sits IN the find pipeline (it starts and
# dies with the stream — no background process that could outlive a
# killed status run), rewrites "<label> — N found, M:SS" on stderr
# once a second and ERASES the line at EOF, so the report surface
# itself stays byte-identical. Only an interactive terminal sees
# movement; piped, --short (UI_SILENT) and python3-less runs keep the
# exact output of the bare find.

_st_progress_tee() {
    # _st_progress_tee <label>: NUL-separated stdin -> stdout VERBATIM
    # (a progress display must never corrupt the scan it reports on),
    # plus — when stderr is a tty — a line "<label> — N found, M:SS"
    # rewritten once a second and erased at EOF. Pipeline member like
    # _fsb_count_tee: terminates with the stream. stderr is written as
    # raw UTF-8 bytes — a non-UTF-8 terminal shows mojibake that the
    # next frame or the erase self-heals, and undecodable argv bytes
    # degrade to "?"; never a traceback (#221 a W10).
    # read1, not read (#221 a W1): a full-buffer read waits for 1 MiB
    # or EOF, and real scans stream kilobytes — every frame said
    # "0 found" for the whole walk. read1 returns what is available.
    # Event, not bool+sleep (#221 a W2): join() waited out the in-flight
    # sleep(1) — up to +1 s dead time per scan on every terminal run;
    # wait(1) wakes on set(). KeyboardInterrupt is swallowed with
    # BrokenPipeError (#221 a W6): Ctrl-C must stay as silent as the
    # bare find it replaced (rc of a pipeline member is discarded —
    # status.sh runs without pipefail). Pinned: the SIGINT pin in
    # tests/unit/test-status.sh (#221 b W1) kills the tee's python3
    # mid-stream and asserts zero stderr and a clean exit.
    # -I (#249): a poisoned PYTHONHOME/PYTHONPATH must not kill the
    # progress display (or its consumer loop) — stdlib-only import.
    python3 -I -c '
import sys, threading, time
# Keep this -c source pure ASCII (#510): the command text reaches the
# interpreter as ARGV, decoded with the locale codec + surrogateescape
# -- a 7-bit locale refuses the non-ASCII bytes at command decode
# ("Unable to decode the command from the command line"), before any
# code runs. The display glyphs ride \u escapes (identical output).
label = sys.argv[1]
count = 0
start = time.monotonic()
done = threading.Event()

def out(text):
    sys.stderr.buffer.write(text.encode("utf-8", "replace"))
    sys.stderr.flush()

def draw():
    if not sys.stderr.isatty():
        return
    el = int(time.monotonic() - start)
    line = "  %s \u2014 %d found, %d:%02d" % (label, count, el // 60, el % 60)
    if len(line) > 76:
        line = "  \u2026" + line[-73:]
    out("\r%-76s" % line)

def ticker():
    while not done.is_set():
        draw()
        done.wait(1)

draw()  # first frame at once: a slow walk with zero hits still shows life
t = threading.Thread(target=ticker)
t.start()
try:
    while True:
        chunk = sys.stdin.buffer.read1(1 << 20)
        if not chunk:
            break
        count += chunk.count(b"\0")
        sys.stdout.buffer.write(chunk)
        sys.stdout.buffer.flush()
except (BrokenPipeError, KeyboardInterrupt):
    pass
finally:
    done.set()
    t.join()
    if sys.stderr.isatty():
        out("\r" + " " * 76 + "\r")
' "$1"
}

_st_ddev_scan() {
    # _st_ddev_scan <label> <root> <outfile>: every .ddev directory
    # under <root>, one path per line, into <outfile> — with the live
    # progress above on a terminal, and silently otherwise (UI_SILENT,
    # non-tty stderr, or no python3: the scan never depends on its
    # progress display). Same prune rules the handover scan set (issues
    # #21, #29, #112, #94/#149): vendor/, node_modules/, testdata/ and
    # .git/ trees are fixtures or dense non-projects — .git additionally
    # the densest tree in a project, pruned for scan cost too.
    _sts_label="$1"
    _sts_root="$2"
    _sts_out="$3"
    # Render strip (#870 a A6, the #846 sweep discipline): label and
    # root carry the conf line — the skip row and the live progress
    # line print the tr-stripped forms; the find operand below stays
    # raw.
    _sts_labelshow="$(printf '%s\n' "$_sts_label" | tr -d '\000-\037\177')"
    _sts_rootshow="$(printf '%s\n' "$_sts_root" | tr -d '\000-\037\177')"
    # Root readability gate (#322): an EXISTING root this caller cannot
    # read used to produce an EMPTY list — the report rendered its rows
    # over that tree as if nothing lived there (false-clean over an
    # unknown). A MISSING root stays green by design (a configured root
    # that is gone simply holds no projects — the W2 control's shape).
    # Unreadable SUBTREES stay suppressed below (deliberate: WSL trees
    # carry foreign-permission dirs; the walk is best-effort) — only the
    # registered ROOT is load-bearing for the row's meaning.
    # Skip-with-note, never block: the remaining roots still scan.
    if [ -e "$_sts_root" ] && { [ ! -r "$_sts_root" ] || [ ! -x "$_sts_root" ]; }; then
        ui_kv_warn "$_sts_labelshow" "scan skipped — root unreadable for this caller: $_sts_rootshow"
        : >"$_sts_out"
        return 0
    fi
    _sts_expr='-type d ( -name vendor -o -name node_modules -o -name testdata -o -name .git )'
    _sts_expr="$_sts_expr -prune -o -type d -name .ddev -prune"
    # Progress only on an interactive terminal. The python3 check is a
    # HEALTH probe, not just presence (#221 a W3): `command -v` alone
    # accepts a findable-but-broken interpreter (pyenv shim to a removed
    # version, poisoned PYTHONHOME/PYTHONPATH) — the tee would die at
    # startup and hand the consumer loop an EMPTY scan list, a silent
    # false-green over a dead scan. Probed once per run (_st_py_checked
    # caches, _st_py_ok carries the verdict), and only on the tty path —
    # piped/--short runs never start python3. On failure the
    # interpreter's own stderr passes through (#244 c S3): the silent
    # progress degrade never hides the cause. -I (#249): the health
    # probe runs the SAME invocation shape as the tee it gates.
    _sts_progress=false
    if [ "${UI_SILENT:-0}" != 1 ] && [ -t 2 ] && [ "${_st_py_checked:-0}" != 1 ]; then
        _st_py_checked=1
        _st_py_ok=0
        command -v python3 >/dev/null 2>&1 &&
            python3 -I -c 'import sys, threading, time' >/dev/null &&
            _st_py_ok=1
    fi
    [ "${UI_SILENT:-0}" != 1 ] && [ -t 2 ] && [ "${_st_py_ok:-0}" = 1 ] && _sts_progress=true
    if [ "$_sts_progress" = true ]; then
        # shellcheck disable=SC2086  # find expression words, built above
        find "$_sts_root" $_sts_expr -print0 2>/dev/null |
            _st_progress_tee "$_sts_labelshow" |
            tr '\0' '\n' >"$_sts_out"
    else
        # shellcheck disable=SC2086  # find expression words, built above
        find "$_sts_root" $_sts_expr -print0 2>/dev/null |
            tr '\0' '\n' >"$_sts_out"
    fi
    return 0
}

# === Core ======================================================================

status_section_core() {
    ui_section "Core"

    ui_kv_ok "Mode" "dedicated user (soft permissions only)"
    # Channel stamp (issue #38): the ref installs/updates track. Unstamped =
    # installed before the beta channel split — such installs update from
    # 'master' until their next opk update re-stamps it. The render is the
    # charset-scrubbed twin (the VERSION scrub's sibling idiom): the stamp
    # is sourced wholesale from install.conf with no shape gate of its
    # own, so a hand-edited value's control bytes must not reach the
    # terminal raw (#931).
    if [ -n "${KIT_CHANNEL:-}" ]; then
        ui_kv "Channel" "$(printf '%s' "$KIT_CHANNEL" | tr -c 'A-Za-z0-9_./-' '?')"
    else
        ui_kv "Channel" "master (unstamped — pre-beta install, opk update re-stamps it)"
    fi

    # Kit update row (issue #358): installed VERSION vs the tracking
    # channel's VERSION file — live on every run (status is on-demand; the
    # once-per-day cache in the developer's ~/.cache belongs to the
    # wrapper's banner, and a root run here must not write the developer's
    # cache). An available update is a counted warning: `opk status
    # --short` exits 2 so cron sees an outdated security kit. Offline or
    # blocked stays an UNCOUNTED unknown (the 0.0.48b W3 rule — a caller
    # who cannot reach the mirror must not read yellow forever). Checkout-
    # first resolution like ui.sh above: a checkout status.sh needs its own
    # lib. A missing lib is the broken-kit class (issue #165): counted
    # warn, never a silently dropped row. Rides the ENTRY's caller-dir
    # anchor (#405, review a A1/C1): status.sh defines ST_CALL_DIR for
    # stdin runs; the fallback covers standalone/extraction contexts
    # (this lib shares the entry's $0 — a bare dirname would resolve
    # against the invoking cwd again).
    _ku_lib="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/update-check.sh"
    [ -f "$_ku_lib" ] && [ -r "$_ku_lib" ] || _ku_lib="$LIBDIR/sh/update-check.sh"
    # -r joins -f (#946, the resolver class): a mode-000 lib passed
    # existence and dash died raw at the source -- the warn row is the
    # designed degradation, its message names both causes now.
    if [ ! -f "$_ku_lib" ] || [ ! -r "$_ku_lib" ]; then
        ui_kv_warn "kit update" "not checked — kit file sh/update-check.sh missing or unreadable (fix: sudo opk update)"
    elif [ "${OPK_UPDATE_CHECK:-1}" = 0 ]; then
        ui_kv "kit update" "checks disabled (OPK_UPDATE_CHECK=0)"
    else
        # shellcheck disable=SC1090  # checkout or deployed lib, resolved above
        . "$_ku_lib"
        # Truncation gate (#456 class sweep, #461 a Q3): a
        # present-but-truncated update-check.sh rc-127s the probes —
        # kit_update_version_cmp's failure inside the $(…) comparison
        # falls into the else arm and renders the GREEN "current" row
        # over a broken comparison. Counted warn row instead (#165
        # class), like the missing-file arm above.
        if command -v kit_update_is_tag >/dev/null 2>&1 &&
            command -v kit_update_fetch_version >/dev/null 2>&1 &&
            command -v kit_update_version_cmp >/dev/null 2>&1; then
            _ku_channel="${KIT_CHANNEL:-master}"
            # Display twin (#931): the kit-update rows render the scrubbed
            # channel; the raw value stays the tag probe's and fetch's
            # operand. Mirrors the Channel row's scrub above — when the
            # stamp is absent the twin holds the same 'master' literal.
            _ku_channel_show="$(printf '%s' "$_ku_channel" | tr -c 'A-Za-z0-9_./-' '?')"
            if kit_update_is_tag "$_ku_channel"; then
                # A pin is deliberate: no fetch, no finding — neutral row like
                # the ".git/config access allowed" choice.
                ui_kv "kit update" "pinned to $_ku_channel_show — pinned installs skip update checks"
            elif ! command -v curl >/dev/null 2>&1; then
                ui_kv "kit update" "unknown — live check unavailable (curl missing)"
            else
                _ku_remote=""
                _ku_remote=$(kit_update_fetch_version "$_ku_channel" || true)
                if [ -z "$_ku_remote" ]; then
                    ui_kv "kit update" "unknown — live check unavailable (offline or blocked)"
                elif [ "$(kit_update_version_cmp "$_ku_remote" "$VERSION")" = gt ]; then
                    ui_kv_warn "kit update" "new kit $_ku_remote available (installed: $VERSION)"
                    ui_detail "update with: sudo opk update"
                else
                    ui_kv_ok "kit update" "current — $VERSION on $_ku_channel_show"
                fi
            fi
        else
            ui_kv_warn "kit update" "not checked — kit file sh/update-check.sh outdated (fix: sudo opk update)"
        fi
    fi
    if id "$OPENCODE_USER" >/dev/null 2>&1; then
        ui_kv "User" "$OPENCODE_USER — exists"
    else
        ui_kv_bad "User" "$OPENCODE_USER — MISSING"
    fi
    ui_kv "Wrapper" "/usr/local/bin/opencode -> $(readlink /usr/local/bin/opencode 2>/dev/null || echo missing)"
    # Display twin (#1076 pr 3, the ledger's $LIBDIR rows — M4): the A4
    # charset strip of the path-shaped kit constant (caller-provided —
    # status.sh's hardcoded value; vacuous-today, family uniformity).
    # ui_kv renders printf-family. Raw $LIBDIR stays every resolver
    # operand.
    _st_libdir_show="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
    ui_kv "Library" "$_st_libdir_show"
    # Config row aligned to the leak scan's -f semantics (issue #382): only a
    # REGULAR file at either path counts as a config. The old ls-probe treated
    # non-regular forms (dangling symlink, dir, fifo) as present — it printed
    # their path as a healthy plain row and such hosts exited clean. Both
    # unusable legs hold the exit code now: install writes opencode.jsonc by
    # default, so a config unusable at BOTH paths is drift from the
    # installed state. Carve-out (deliberate, pinned as "fallback wins"):
    # a regular opencode.json beats a non-regular jsonc — the plain row is
    # right there (same -f fallback as SCAN_CFG below), so an unusable form
    # only warns when no regular config exists at either path.
    _occonf=""
    _ocform=""
    for _oc_c in "/home/$OPENCODE_USER/.config/opencode/opencode.jsonc" \
        "/home/$OPENCODE_USER/.config/opencode/opencode.json"; do
        if [ -f "$_oc_c" ]; then
            _occonf="$_oc_c"
            break
        fi
        if [ -e "$_oc_c" ] || [ -L "$_oc_c" ]; then
            _ocform="$_oc_c"
        fi
    done
    if [ -n "$_occonf" ]; then
        ui_kv "Config" "$_occonf"
    elif [ -n "$_ocform" ]; then
        ui_kv_warn "Config" "unusable — $_ocform is not a regular file"
        ui_detail "restore the config or remove the stale entry (dotfile links go stale when the target moves)"
    else
        ui_kv_warn "Config" "none"
    fi
    # F21 class (the #842 transcript-forgery family, discharged through
    # the #846 render-strip sweep): the conf-rendered group and default
    # user names print through the control-byte strip — OPENCODE_USER
    # above is shape-gated at the entry, these two are not, so a
    # hand-edited conf value cannot forge or clear report rows here.
    _st_gp_show="$(printf '%s' "$OPENCODE_GROUP" | tr -d '\000-\037\177')"
    _st_du_show="$(printf '%s' "${DEFAULT_USER:-unknown}" | tr -d '\000-\037\177')"
    ui_kv "Sharing" "group '$_st_gp_show' (default user: $_st_du_show)"

    # OpenChamber state (issue #154, internal/records/openchamber-2x-hardening.md):
    # policy pin on the wrapper => secured (leftovers inert); no policy but
    # OpenChamber present => advice; bypass files (self-installed binaries,
    # settings pin) without the policy => BYPASSED — binaries only count as a
    # bypass when OpenChamber is actually installed (0.0.47a F4), and a symlink
    # to the kit wrapper is never a bypass binary (wrapper guard semantics,
    # 0.0.47a F3). Evaluated for the default user — the kit's model has exactly
    # one developer.
    _oc_policy="/etc/openchamber/policy.json"
    _oc_secured=false
    if [ -f "$_oc_policy" ]; then
        _oc_pol_val="$(sed -n 's/.*"opencodeBinary"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
            "$_oc_policy" 2>/dev/null | tail -n 1)"
        # Chain resolution (issue #974 A7, the psw twin idiom): a policy
        # pin VALUE whose chain ends at the kit wrapper secures like the
        # literal — OpenChamber spawns through the link and lands on the
        # wrapper. The bare literal stays the pass arm for the
        # readlink-failure leg; the suffix pattern is name-only
        # (#968 W10, #1012 a A2), the same classification the bins loop
        # below runs. Only ABSOLUTE values resolve: a relative value is
        # resolved against THIS process's CWD, which is not the spawn's
        # CWD — relative values take no comparison at all, and the
        # pre-#974 verdict parity holds because they never matched the
        # absolute literals there either (issue #1117 a A2). A literal
        # value resolves through the
        # deployed name — if that name points foreign, the verdict
        # flips (the spawn lands on the foreign binary).
        _oc_pol_kit=0
        case "$_oc_pol_val" in
            /*)
                case "$(readlink -f "$_oc_pol_val" 2>/dev/null || printf '%s' "$_oc_pol_val")" in
                    */opencode-permissions-kit/bin/opencode-as-opencode | /usr/local/bin/opencode) _oc_pol_kit=1 ;;
                esac
                ;;
        esac
        if [ "$_oc_pol_kit" = 1 ]; then
            _oc_secured=true
        fi
    fi
    # Home via getent, REQUIRED (issue #1047): no /home/<user> guess —
    # the verdict below probes the developer home (bins loop, settings
    # pin), and a guessed directory would render false verdicts ("policy
    # pin missing" over a shadow home). An unresolvable home degrades
    # the section into a counted warn row instead (the "2 = warnings
    # only" verdict contract keeps its rc semantics: warn rows never
    # abort). Empty-default chain (#211 a F9): under set -u,
    # ${DEFAULT_USER:-$USER} aborted with rc 2 when BOTH were unset
    # (cron/timer env + conf without the stamp) — colliding with the
    # verdict contract; the strip is the F21 display-twin class (the
    # chain value renders in the row).
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): command -v output is operator-influenced via PATH — only an
    # ABSOLUTE executable first-hit feeds the resolution (a bare name or
    # relative cwd hit is a non-verdict). A planted or broken getent never
    # executes; the empty home takes the counted skip row below (fail-soft
    # report surface — the row's text already names the getent cause).
    _oc_ge_bin="$(command -v getent 2>/dev/null || true)"
    _oc_ge_ok=0
    case "$_oc_ge_bin" in
        /*) [ -x "$_oc_ge_bin" ] && _oc_ge_ok=1 ;;
    esac
    _oc_home=""
    if [ "$_oc_ge_ok" -eq 1 ]; then
        _oc_home=$(getent passwd "${DEFAULT_USER:-${USER:-}}" 2>/dev/null | cut -d: -f6 || true)
    fi
    _oc_home_skip=0
    if [ -z "$_oc_home" ]; then
        _oc_home_skip=1
        _oc_unres_show="$(printf '%s' "${DEFAULT_USER:-${USER:-}}" | tr -d '\000-\037\177')"
        ui_kv_warn "OpenChamber" "not checked — home of '$_oc_unres_show' unresolvable""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
    fi
    _oc_bins=""
    for _ocn in opencode opencode2; do
        _ocp="$_oc_home/.opencode/bin/$_ocn"
        [ -e "$_ocp" ] || continue
        if [ -L "$_ocp" ]; then
            case "$(readlink -f "$_ocp" 2>/dev/null || echo "$_ocp")" in
                # Kit-tree suffix (issue #968 W10, #1012 a A2): name-only
                # classification — checkout copies are the intended kit
                # population; a name-shaped plant classifies kit too
                # (accepted deliberately; the census row is a warning
                # surface).
                */opencode-permissions-kit/bin/opencode-as-opencode) continue ;;
            esac
        fi
        _oc_bins="$_oc_bins ~/.opencode/bin/$_ocn"
    done
    _oc_pin=""
    if [ -f "$_oc_home/.config/openchamber/settings.json" ]; then
        _oc_pin=$(sed -n 's/.*"opencodeBinary"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
            "$_oc_home/.config/openchamber/settings.json" 2>/dev/null | tail -n 1)
        # Chain resolution (issue #974 A7, the policy-pin twin above):
        # a settings pin VALUE whose chain ends at the kit wrapper is
        # not a bypass; the bare literal stays the pass arm for the
        # readlink-failure leg. Only ABSOLUTE values resolve (a
        # relative value would classify against this process's CWD, not
        # OpenChamber's spawn CWD — issue #1117 a A2).
        _oc_pin_kit=0
        case "$_oc_pin" in
            /*)
                case "$(readlink -f "$_oc_pin" 2>/dev/null || printf '%s' "$_oc_pin")" in
                    */opencode-permissions-kit/bin/opencode-as-opencode | /usr/local/bin/opencode) _oc_pin_kit=1 ;;
                esac
                ;;
        esac
        if [ "$_oc_pin_kit" = 1 ]; then
            _oc_pin=""
        fi
    fi
    # OpenChamber installed at all? (command or config dir — the installation
    # markers; without them, binaries are the classic installer shadow)
    _oc_present=false
    command -v openchamber >/dev/null 2>&1 && _oc_present=true
    [ -d "$_oc_home/.config/openchamber" ] && _oc_present=true
    if [ "$_oc_home_skip" = 0 ] && { command -v openchamber >/dev/null 2>&1 || [ -n "$_oc_bins" ] || [ -n "$_oc_pin" ] ||
        [ -d "$_oc_home/.config/openchamber" ] || [ "$_oc_secured" = true ]; }; then
        if [ "$_oc_secured" = true ]; then
            if [ -n "$_oc_bins" ] || [ -n "$_oc_pin" ]; then
                ui_kv_ok "OpenChamber" "secured via policy pin (leftover bypass files present — inert)"
            else
                ui_kv_ok "OpenChamber" "secured via policy pin (/etc/openchamber/policy.json)"
            fi
        elif [ -n "$_oc_pin" ] || { [ -n "$_oc_bins" ] && [ "$_oc_present" = true ]; }; then
            ui_kv_bad "OpenChamber" "BYPASSED — run 'sudo opk openchamber-secure'"
        elif [ -n "$_oc_bins" ]; then
            ui_kv_warn "OpenChamber" "not installed — self-installed opencode present:$_oc_bins (remove it)"
        else
            ui_kv_warn "OpenChamber" "installed, policy pin missing — 'sudo opk openchamber-secure'"
        fi
    fi

    f="/home/$OPENCODE_USER/.config/opencode/opencode.jsonc"
    [ -f "$f" ] || f="/home/$OPENCODE_USER/.config/opencode/opencode.json"
    if [ -f "$f" ]; then
        # Wording (issue #158): ON/OFF said nothing about who may do what.
        # ON  = the deny rules are active  -> agent tools never touch it.
        # OFF = a deliberate config choice -> agent tools may edit it
        #       (kept NEUTRAL: a conscious decision is a hint, not a warning).
        # Markers left over (old kit version, hand edit) are NOT a deliberate
        # choice — same neutral row plus the hint line git-config status
        # shows (issue #205: both outputs agree on all three shapes).
        if grep -qE '^[[:space:]]*"\.git/config"' "$f" 2>/dev/null; then
            ui_kv_ok ".git/config" "protected (soft-only — agent tools blocked)"
        elif grep -q '//SECURE_GIT' "$f" 2>/dev/null; then
            ui_kv ".git/config" "access allowed (agent tools may edit git config)"
            ui_detail "$f (markers present, rules inactive)"
        else
            ui_kv ".git/config" "access allowed (agent tools may edit git config)"
        fi
    fi

    # Host git against the soft tested floor (issue #118): advisory row,
    # same source as the install/update warning (sh/git-check.sh).
    # Missing-lib fallback (issue #165, #199 a W3): git_status_row is
    # undefined when neither the checkout nor the deployed sh/git-check.sh
    # delivered it — a broken kit, not an optional feature. Counted warn
    # row instead of the old noop stub: the verdict must never stay green
    # over a Core check that never ran.
    if command -v git_status_row >/dev/null 2>&1; then
        git_status_row
    else
        ui_kv_warn "git" "not checked — kit file sh/git-check.sh missing, outdated or unreadable (fix: sudo opk update)"
    fi
}

# _st_gh_free <resolved-gitdir>: rc 0 when the gitdir sits on free
# ground — under a worktrees collection whose parent is
# gitdir-shaped (HEAD + objects/). This is the _gphm_free ancestry
# test (git-protection-core.sh) generalized to the drift loop
# (#908 WO3). Two grounds make the pins deliberately never hold
# there: the #779 sweep keeps agent worktrees working in storage
# registration collections, and the classic #655/#906 carve leaves
# the classic layout's worktrees subtrees free too (#655's
# registration contract is the classic half -- fs-baseline.sh's
# sticky-only arm; #906 the storage-side modules twin) — a classic
# nested shape (<proj>/.git/worktrees/w1/modules/S) is free by the
# same walk. The heal twin (heal-index-head's free-ground comment)
# cites the pair jointly -- "the classic #655/#906 design alike"; the
# split is this comment's unpacking of that pair (#919): naming only
# #906 for the classic half sent the reader hunting a storage
# mechanism that does not apply there while missing the #655 contract
# that does. A
# pointer collapsing onto such a common gitdir — a worktree created
# inside a submodule checkout that itself lives in an agent worktree
# (<stor>/R.git/worktrees/w1/modules/S, the #907 d Q1 shape) — must
# not enter the drift list: the pins' per-pass drift rows (the
# gitdir's sticky-missing row always; on classic layouts also the
# worktree-collection row, which is strict-layout-only and never
# renders for storage children) would fire on every pass,
# permanently, on deliberately free ground.
_st_gh_free() {
    _st_gfr_p=$1
    while :; do
        if [ "${_st_gfr_p##*/}" = worktrees ]; then
            _st_gfr_par=${_st_gfr_p%/*}
            if [ -e "$_st_gfr_par/HEAD" ] && [ -d "$_st_gfr_par/objects" ]; then
                return 0
            fi
        fi
        case "$_st_gfr_p" in
            */*) _st_gfr_p=${_st_gfr_p%/*} ;;
            *) break ;;
        esac
    done
    return 1
}

# === Git heal hooks (issue #671) ==================================================
# The hook-heal state row + per-root lockout rows. The heal hooks
# (activated by `opk git-heal on` through the developer's global
# core.hooksPath) re-pin the measured operand set (.git/index,
# .git/HEAD and the widened #678 carriers) to the agent user
# after every developer git operation that flipped their ownership
# (git writes them via lock+rename, so ownership floats with the last
# writer; under the sticky .git of the #651 heal the agent can never
# re-take ownership itself -- its main-checkout git add / git switch
# locks out). GH_GITCONFIG is a unit-test override for the developer's
# global gitconfig path (doctor's twin row uses the same override).
status_section_git_heal() {
    ui_section "Git heal hooks"
    # Kit pieces first (version-skew => counted warn, the #165 class:
    # never green over a check that cannot run).
    _st_gh_ok=1
    [ -f "$LIBDIR/git-heal/heal-index-head" ] || _st_gh_ok=0
    for _st_gh_h in post-merge post-checkout post-rewrite post-index-change post-commit; do
        [ -f "$LIBDIR/git-heal/hooks/$_st_gh_h" ] || _st_gh_ok=0
    done
    # Twin alignment (#847): the doctor twin labels this row
    # "git-heal" (topic label, the state in the value); the old
    # "kit pieces" label split the same condition differently on the
    # two surfaces — one key per state across the twins.
    [ "$_st_gh_ok" = 1 ] || {
        # Display twin (the $LIBDIR rows, #1076 pr 3 — pointer to the
        # Library row's class comment above).
        _st_gh_libdir_show="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
        ui_kv_warn "git-heal" "kit pieces incomplete under $_st_gh_libdir_show/git-heal (fix: sudo opk update)"
    }
    # State: read the developer's global gitconfig directly (status runs
    # unsudoed as the invoking user -- normally the developer).
    # XDG-aware (#818 a G2): the global layer is ~/.gitconfig merged
    # over ~/.config/git/config (per key the ~/.gitconfig value wins);
    # the heal's write leg is native --global and lands in XDG when
    # ~/.gitconfig is absent, so a ~/.gitconfig-only reader reports a
    # wrong state for XDG-only homes. GH_GITCONFIG / GH_GITCONFIG_XDG
    # are the unit-suite overrides.
    _st_gh_home=""
    # #1157 A12: an empty capture means the home itself is unresolvable
    # (getent missing/broken or no passwd entry) — the unknown arm then
    # names THAT cause instead of the dual-cause gitconfig row. The
    # lookup couples to a NON-EMPTY name (#1208 a B1): an empty
    # developer name is "nothing configured", not a getent fault —
    # getent on "" answers empty and would render the misnamed row with
    # the wrong fix advice; the empty-name class keeps the dual-cause
    # row, exactly the doctor twin's shape (its lookup sits behind the
    # same non-empty gate).
    _st_gh_unres=0
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): only an absolute executable getent first-hit runs the
    # lookup — a planted or broken getent never executes and the empty
    # home keeps the counted unres row (the #1157 A12 arm).
    _st_gh_ge_bin="$(command -v getent 2>/dev/null || true)"
    _st_gh_ge_ok=0
    case "$_st_gh_ge_bin" in
        /*) [ -x "$_st_gh_ge_bin" ] && _st_gh_ge_ok=1 ;;
    esac
    if [ -n "$DEFAULT_USER" ]; then
        if [ "$_st_gh_ge_ok" -eq 1 ]; then
            _st_gh_home=$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6)
        fi
        if [ -z "$_st_gh_home" ]; then
            _st_gh_unres=1
        fi
    fi
    _st_gh_gc="${GH_GITCONFIG:-$_st_gh_home/.gitconfig}"
    _st_gh_xgc="${GH_GITCONFIG_XDG:-$_st_gh_home/.config/git/config}"
    # Display twin (the path-allowlist idiom, #1070/#921): the home is
    # getent probe output over a hand-editable root-owned passwd db
    # (GH_GITCONFIG_* are the unit seams), the refusal row below renders
    # the scrubbed copy, the raw home stays every operand.
    _st_gh_home_show="$(printf '%s' "$_st_gh_home" | tr -c 'A-Za-z0-9_./-' '?')"
    _st_gh_state=unknown
    # #1264: a standing non-regular carrier at EITHER global-scope
    # location refuses the read — the flag drives the unknown arm's
    # refusal row. The refusal arm runs BEFORE the readability gate: a
    # standing FIFO is "readable" ([ -r ] is a permission-bit check
    # with no open), so the OR-shaped readability alternative alone
    # leaked the mixed combo (FIFO at one path + regular at the other
    # passes and git opens the FIFO, probed rc 124 in pr-01259 round
    # c). A symlink to a regular file passes and is read through, the
    # accepted pre-existing shape; a symlink to a FIFO refuses.
    # #1264 disposition: the both-regular arm is a standing-non-regular
    # refusal, not an atomicity claim — the regular→FIFO swap in the
    # gate→open window stays accepted (hang-only, no steering, no
    # escalation; the developer's own home), the swap-race class the
    # #1180 markers name.
    _st_gh_nonreg=0
    if [ -n "$_st_gh_home" ] &&
        { { [ -e "$_st_gh_gc" ] && [ ! -f "$_st_gh_gc" ]; } ||
            { [ -e "$_st_gh_xgc" ] && [ ! -f "$_st_gh_xgc" ]; }; }; then
        _st_gh_nonreg=1
    elif [ -n "$_st_gh_home" ] && { [ -r "$_st_gh_gc" ] || [ -r "$_st_gh_xgc" ]; }; then
        _st_gh_cur=""
        _st_gh_cur_rc=0
        # #857 a F2 (the #835 W1 sweep completion): the read goes through
        # --get-all with multi-value attribution — the plain get answers
        # with only the LAST line (probed git 2.56.1), so a carrier with
        # duplicate hooksPath lines was ranked on a value it does not
        # unambiguously define (a false green ON over [foreign, kit-dup]).
        _st_gh_cur=$(_st_hookspath_read "$_st_gh_gc") || _st_gh_cur_rc=$?
        # rc 0 + empty = explicitly empty key (the hooks-disable
        # idiom): per-key masking, no XDG fall-through (#818 b G2).
        # rc 2 (multi-valued) and rc 3 (non-regular, #1264)
        # short-circuit both directions like the git-heal-core reader.
        # The fallback gate is [ -f ], not the former [ -r ]: the
        # readability form passes a standing FIFO.
        if [ "$_st_gh_cur_rc" -ne 0 ] && [ "$_st_gh_cur_rc" -ne 2 ] &&
            [ "$_st_gh_cur_rc" -ne 3 ] && [ -f "$_st_gh_xgc" ]; then
            _st_gh_cur=$(_st_hookspath_read "$_st_gh_xgc") || _st_gh_cur_rc=$?
        fi
        if [ "$_st_gh_cur_rc" -eq 2 ] || [ "$_st_gh_cur_rc" -eq 3 ]; then
            _st_gh_state=unknown
        elif [ -z "$_st_gh_cur" ]; then
            _st_gh_state=off
        elif [ "$_st_gh_cur" = "$LIBDIR/git-heal/hooks" ]; then
            _st_gh_state=on
        else
            _st_gh_state=foreign
        fi
    fi
    case "$_st_gh_state" in
        on)
            ui_kv_ok "git-heal" "ON — developer git ops re-pin the heal operand set to $OPENCODE_USER"
            ;;
        off)
            ui_kv "git-heal" "OFF — 'sudo opk git-heal on' keeps the agent's main-checkout"
            ui_detail "git workflow (git add / git switch) green across developer checkouts/pulls"
            ;;
        foreign)
            # The foreign value is untrusted read-back (the developer's
            # global gitconfig) — it prints stripped, the compare above
            # kept the raw value (#870 a A4, the #846 discipline).
            _st_gh_curshow="$(printf '%s\n' "$_st_gh_cur" | tr -d '\000-\037\177')"
            ui_kv "git-heal" "OFF — core.hooksPath holds a foreign value ($_st_gh_curshow)"
            ui_detail "the heal hooks are not in effect; 'sudo opk git-heal on' refuses foreign values —"
            ui_detail "remove the value yourself, then re-run it (git heal on guard)"
            ;;
        unknown)
            # #857 a F7: the state word cannot carry the cause (unreadable
            # gitconfig AND multi-valued carrier both degrade to unknown) —
            # the row names both causes and renders the inspection form.
            # #1157 A12: an EMPTY home capture is a third unknown cause —
            # getent, not the gitconfig — and gets its own row (counted
            # degradation, the OpenChamber skip row's posture at :384;
            # the conf-derived name prints stripped, the #870 a A1 class).
            if [ "$_st_gh_unres" -eq 1 ]; then
                _st_gh_unres_show="$(printf '%s' "$DEFAULT_USER" | tr -d '\000-\037\177')"
                ui_kv_warn "git-heal" "unknown — home of '$_st_gh_unres_show' unresolvable""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
            elif [ "$_st_gh_nonreg" -eq 1 ]; then
                # #1264: the refusal cause, the unres row's counted-
                # degradation posture (ui_kv_warn bumps the warn
                # counters) — the home rides the scrubbed copy.
                ui_kv_warn "git-heal" "unknown — a developer global gitconfig location is not a regular""\
 file ($_st_gh_home_show) — read skipped"
                ui_detail "inspect with: ls -l $_st_gh_home_show/.gitconfig $_st_gh_home_show/.config/git/config"
            else
                ui_kv "git-heal" "unknown — cannot read the developer's global gitconfig,"
                ui_detail "or core.hooksPath is defined more than once:"
                ui_detail "inspect with: git config -f <file> --get-all core.hooksPath"
            fi
            ;;
    esac
    # Per-gitdir lockout rows: dev-owned operands under a sticky .git
    # lock the agent out of the main checkout until the heal hooks
    # fire (state off/foreign: they never will) or the next developer
    # git operation re-pins them (state on: transient by design). The
    # row set mirrors heal-index-head's operand list (#678 widening;
    # existence-gated — absent files render nothing). The
    # enumeration mirrors the on-sweep's RECURSION (#674 a C3: every
    # .git under each conf root — conf roots are scan roots, config.sh
    # parent registration; the literal <root>/.git would miss every
    # nested repo), deliberately NOT its conf-line reader gate
    # (#674 b D2): status is display-only, no root operation — it
    # renders the conf as written (bounded display residual; the
    # sanctioned writer refuses such lines).
    [ -f "$PROJECTS_CONF" ] || return 0
    # The conf-derived developer name prints stripped inside the drift
    # why-texts below (#870 a A1 — the F21 class completing its own
    # sweep: the path component got the strip, the owner name rode
    # raw). The ownership COMPARES below keep the raw value.
    _st_gh_dushow="$(printf '%s' "$DEFAULT_USER" | tr -d '\000-\037\177')"
    # Loud but never fatal (#674 b D3): a swallowed mktemp failure
    # would silently drop the lockout rows this section exists to
    # show (the on-sweep twin fails loud).
    _st_gh_list=$(mktemp) || {
        ui_kv_warn "git-heal" "lockout rows unavailable (mktemp failed)"
        return 0
    }
    _st_gh_raw=$(mktemp) || {
        ui_kv_warn "git-heal" "lockout rows unavailable (mktemp failed)"
        rm -f "$_st_gh_list" || true
        return 0
    }
    _st_gh_det=$(mktemp) || {
        ui_kv_warn "git-heal" "lockout rows unavailable (mktemp failed)"
        rm -f "$_st_gh_list" "$_st_gh_raw" || true
        return 0
    }
    # Pointer-file resolution (#777, the `opk git-heal` sweeps' twin):
    # the resolver is cross-lib (git-heal-core, sourced by the entry)
    # and call-site-guarded — a missing, outdated or unreadable copy degrades to
    # the classic-dir scan with ONE counted warn row, never silently
    # back to the pointer blindness. _ghc_pt_out is the resolver's
    # out-param (assigned in git-heal-core on its rc-0 path).
    _ghc_pt_out=""
    _st_gh_pt=0
    command -v _ghc_pt_target >/dev/null 2>&1 && command -v _ghc_key >/dev/null 2>&1 &&
        command -v _ghc_root_ok >/dev/null 2>&1 && _st_gh_pt=1
    _st_gh_ptwarned=0
    # Storage root for the worktree arm's layout split (#653 check 4):
    # the registration pointer files' healed contract differs by layout
    # — fs-baseline pins classic registrations' commondir/gitdir
    # developer-owned 644 under a sticky worktrees collection, while
    # the storage re-heal (_gp_heal_gitdir, #779) deliberately leaves
    # the whole storage subtree group-writable so agent worktrees keep
    # working — a group-write row there would fire on every healthy
    # adopted host. (The #906 modules pins carve one exception:
    # modules subtrees OUTSIDE git's worktree registration collections pin
    # developer-owned with no group write; the worktrees subtrees
    # stay free either way.) Same reader-side validation as the resolver's own
    # storage leg (_ghc_root_ok, the #674 a A1 mirror). Read from the
    # root-owned install.conf ONLY (#787 a B2): this is a report-only
    # surface — an env value taking precedence over the conf would let
    # an attacker-controlled invoking environment relax the strict
    # contract onto classic trees (the resolver's own GH_STORAGE seam
    # is #777's, root-sweep scope; the unit harness drives this leg
    # through INSTALL_CONF instead). A skewed lib, a declined
    # (GITDIR_STORAGE=none) or absent key leaves this EMPTY: every
    # gitdir runs strict — exactly right for the degraded pointer mode
    # (storage gitdirs never get enumerated without the resolver) and
    # for a non-adopted host (classic layouts only). The case below
    # re-gates on non-empty (#787 a A1, probe P1): an empty stor would
    # degenerate "$stor"/* to /* — matching EVERY absolute gitdir,
    # the exact inversion (all-relaxed) — the degeneration the
    # resolver's own comment guards (git-heal-core.sh, review b B1).
    _st_gh_stor=""
    if [ "$_st_gh_pt" = 1 ]; then
        _st_gh_stor=$(_ghc_key GITDIR_STORAGE)
        # Out-param pre-assigned (the _ghc_pt_out idiom): _ghc_root_ok
        # writes the normalized value on its rc-0 path.
        _ghc_root_norm=""
        if _ghc_root_ok "$_st_gh_stor"; then
            _st_gh_stor="$_ghc_root_norm"
        else
            _st_gh_stor=""
        fi
    fi
    while IFS= read -r _st_gh_root; do
        case "$_st_gh_root" in '' | '#'*) continue ;; esac
        [ -d "$_st_gh_root" ] || continue
        # Loud on partial failure (#674 c E4): an unreadable subtree
        # silently loses its lockout rows otherwise — one notice per
        # affected root keeps the section honest. BOTH .git shapes
        # (#777): classic directories and pointer FILES.
        find "$_st_gh_root" -name .git \( -type d -o -type f \) >>"$_st_gh_raw" 2>/dev/null || {
            # Render strip (issue #1012 a A8, the #846 idiom): the notice
            # prints the conf-derived root stripped; the find operand
            # above stays raw.
            _st_gh_show="$(printf '%s' "$_st_gh_root" | tr -d '\000-\037\177')"
            ui_detail "git-heal: lockout rows may be incomplete under $_st_gh_show (unreadable)"
        }
    done <"$PROJECTS_CONF"
    # Resolve in the MAIN shell (the on-sweep twin's shape). Dirs land
    # in the lockout list AND the detection list; resolved pointer
    # targets in the lockout list ONLY — the wholesale-swap detection
    # row stays keyed to dir entries under the conf roots (a resolved
    # storage gitdir's dirname is the storage, not a project; the
    # pointer layout's swap detection is the nail + git-protection
    # rows). Dedup: a worktree pointer and its main checkout's dir
    # name the same common gitdir.
    while IFS= read -r _st_gh_e; do
        [ -n "$_st_gh_e" ] || continue
        if [ -d "$_st_gh_e" ]; then
            printf '%s\n' "$_st_gh_e" >>"$_st_gh_list"
            printf '%s\n' "$_st_gh_e" >>"$_st_gh_det"
            continue
        fi
        if [ "$_st_gh_pt" = 1 ]; then
            # Free-ground exemption (#908 WO3 — _st_gh_free): a
            # pointer collapsing onto a free-ground common gitdir
            # (<stor>/R.git/worktrees/w1/modules/S — the pins
            # deliberately never hold there) never enters the drift
            # list; entering it would render the pins' drift rows on
            # every pass. The exemption is enumeration-wide by
            # design: the pin-independent content rows (repo keys,
            # planted hooks, lockout, birth-net ACL) go silent for
            # that gitdir too — free ground is agent-writable by
            # design and the signal there is noise-bounded (the
            # designed trade, #918 a R2).
            if _ghc_pt_target "$_st_gh_e" && ! _st_gh_free "$_ghc_pt_out"; then
                printf '%s\n' "$_ghc_pt_out" >>"$_st_gh_list"
            fi
        elif [ "$_st_gh_ptwarned" = 0 ]; then
            _st_gh_ptwarned=1
            # Wrap discipline: the `kit file sh/<name>.sh missing`
            # fragment stays contiguous — the #165 census in
            # test-status.sh greps it raw.
            ui_kv_warn "git-heal" "pointer-file checkouts not checked —""\
 kit file sh/git-heal-core.sh missing, outdated or unreadable (fix: sudo opk update)"
        fi
    done <"$_st_gh_raw"
    rm -f "$_st_gh_raw" || true
    LC_ALL=C sort -u -o "$_st_gh_list" "$_st_gh_list" 2>/dev/null ||
        ui_kv_warn "git-heal" "lockout rows may render duplicated (dedup sort failed)"
    LC_ALL=C sort -u -o "$_st_gh_det" "$_st_gh_det" 2>/dev/null ||
        ui_detail "git-heal: detection rows may render duplicated (dedup sort failed)"
    while IFS= read -r _st_gh_gd; do
        [ -n "$_st_gh_gd" ] || continue
        # Render strip (#846 sweep, the _st_gh_wkey discipline
        # section-wide): every row below prints the tr-stripped gitdir
        # path — a control byte in an agent-influenced directory name
        # cannot forge or clear report rows. The raw path stays every
        # stat operand.
        _st_gh_gkey=$(printf '%s\n' "$_st_gh_gd" | tr -d '\000-\037\177')
        # Wholesale-swap detection row (#653 family, #702/#703): with
        # the top-folder sticky gone (W1/W2 residuals, fs-baseline.sh
        # #703), the CANONICAL W1 shape (cp-a-copy + swap) leaves a
        # swapper-owned .git under a developer-owned project dir —
        # flag when a gitdir's owner differs from its project dir's
        # owner (#706 b B2/B3: rename-shaped or W2 variants can keep
        # the owners equal and stay quiet; display-only either way). Display-only, no verdict: an
        # agent-cloned repo under a dev-owned tree (the #655 a S3
        # class) trips it too. Catches the quiet variant after the
        # fact; the dev runs opk status regularly.
        _st_gh_pr=$(dirname "$_st_gh_gd")
        # Dead-stat arms (#1202, the storage-parent probe's silent-clean
        # sibling class): a probe that cannot run (the vanish race between
        # the listing and this stat, an ancestor losing search permission)
        # renders the counted unknown row — the wholesale-swap check must
        # not drop its drift row and read clean. Merged 2>&1 capture: on
        # rc 0 the value is the owner, on death the cause; the rows strip
        # it (the agent-influenced path rides inside).
        _st_gh_orc=0
        _st_gh_gown="$(stat -c %U "$_st_gh_gd" 2>&1)" || _st_gh_orc=$?
        _st_gh_pown=""
        _st_gh_prc=0
        if [ "$_st_gh_orc" -eq 0 ]; then
            _st_gh_pown="$(stat -c %U "$_st_gh_pr" 2>&1)" || _st_gh_prc=$?
        fi
        if [ "$_st_gh_orc" -ne 0 ]; then
            _st_gh_ocause="$(printf '%s' "$_st_gh_gown" | head -1 | tr -d '\000-\037\177')"
            ui_kv_warn ".git owner" "$_st_gh_gkey — owner unknown — stat failed: $_st_gh_ocause"
            ui_detail "(the wholesale-swap check could not run — compare the owners by hand)"
        elif [ "$_st_gh_prc" -ne 0 ]; then
            _st_gh_ocause="$(printf '%s' "$_st_gh_pown" | head -1 | tr -d '\000-\037\177')"
            ui_kv_warn ".git owner" "$_st_gh_gkey — project-dir owner unknown — stat failed: $_st_gh_ocause"
            ui_detail "(the wholesale-swap check could not run — compare the owners by hand)"
        elif [ "$_st_gh_gown" != "$_st_gh_pown" ]; then
            ui_kv_warn ".git owner" "$_st_gh_gkey is $_st_gh_gown-owned while the project dir"
            ui_detail "is $_st_gh_pown-owned — wholesale .git swap suspected (or an agent-"
            ui_detail "cloned repo); inspect before trusting git output"
        fi
    done <"$_st_gh_det"
    rm -f "$_st_gh_det" || true
    # Heal-drift and planted-content rows (#653 wave 1, checks 1+2): the
    # healed state is the norm — fs-baseline.sh's contract for classic
    # trees and git-protection's storage-gitdir heal for resolved
    # pointers share the same shape (sticky gitdir, config/hooks
    # developer-owned with no group write, no extended ACLs) — and these
    # rows report DRIFT between heal passes: fresh clones, partial
    # applies, tampering. #836 revision: EXTENDED-ACL PRESENCE on
    # config/hooks is no longer drift — the default ACLs every
    # baselined project root carries re-add masked entries on each
    # config rewrite (the lock-file birth inherits them, git's
    # mode-preserving chmod re-pins the mask to the old group bits), so
    # presence flapped the warn band while nothing was effectively
    # writable; the write legs below key on EFFECTIVE write (on Linux
    # the mode's group bits ARE the ACL mask — stat %A sees every
    # effective grant) and the gitdir-level birth-net row carries the
    # observable. Report-only by issue design: healing and
    # removal stay human decisions; the rows name the state and the
    # re-apply path. The getfacl gate is probed ONCE in the main shell
    # (the loop below is redirect-fed, but the discipline holds anyway):
    # a missing tool degrades the ACL leg to ONE counted warn row, never
    # a silently skipped check (the #165 class).
    # Degrade row over a POPULATION only (#785 a A3): an empty-but-present
    # projects.conf (or roots with no .git) leaves nothing the ACL leg
    # could check — the doctor twin gates the same row on a gitdir
    # existing (_dgh_skip); a getfacl-less host must not carry a
    # permanent counted warn (status exit 2) for checks that never ran.
    _st_gh_acl=1
    if [ -s "$_st_gh_list" ]; then
        command -v getfacl >/dev/null 2>&1 || _st_gh_acl=0
        [ "$_st_gh_acl" = 1 ] ||
            ui_kv_warn "git-heal" "heal drift ACLs not checked — getfacl unavailable"
    fi
    while IFS= read -r _st_gh_gd; do
        [ -n "$_st_gh_gd" ] || continue
        # Render strip (the det-loop twin above): the drift section,
        # the repo-keys/planted/worktree rows and the ACL rows all
        # print the tr-stripped gitdir path.
        _st_gh_gkey=$(printf '%s\n' "$_st_gh_gd" | tr -d '\000-\037\177')
        # Sticky: %A's last position, 't' OR 'T' — the shared-tree model's
        # gitdirs carry o=0 (mode 3770 renders "drwxrws--T"), so the
        # no-other-execute spelling is the live one, not an exotic one.
        # Dead-stat arm (#1202): the old `|| continue` folded a dead probe
        # (the vanish race, an ancestor losing search permission) into a
        # silent skip of BOTH verdict legs — the drift section read clean.
        # The counted unknown row names the death; the child probes below
        # stay skipped (they share the death — the census's
        # existence-gated designed-skip shape).
        _st_gh_grc=0
        _st_gh_perm="$(stat -c %A "$_st_gh_gd" 2>&1)" || _st_gh_grc=$?
        if [ "$_st_gh_grc" -ne 0 ]; then
            _st_gh_gcause="$(printf '%s' "$_st_gh_perm" | head -1 | tr -d '\000-\037\177')"
            ui_kv_warn "heal drift" "$_st_gh_gkey — gitdir mode unknown — stat failed: $_st_gh_gcause"
            ui_detail "(the sticky and group verdicts could not run — verify the"
            ui_detail "gitdir mode by hand)"
            continue
        fi
        case "$_st_gh_perm" in
            ?????????[tT]) ;;
            *)
                ui_kv_warn "heal drift" "$_st_gh_gkey — sticky bit missing on the gitdir"
                ui_detail "(a fresh clone or a partial heal; the baseline heal re-applies"
                ui_detail "it — 'sudo opk update --refresh' / 'opk config refresh')"
                ;;
        esac
        # Group-access/setgid leg (the #653 wave-2 fold, PR #785 round-a
        # B2): wave 1 checked only the sticky position — a 1700 tamper
        # stayed quiet on every surface. Measured shapes (Linux): a
        # numeric chmod NEVER clears a directory's setgid — `chmod 1700`
        # yields 3700 (drwx--S--T: setgid kept, group-x gone — not
        # traversable); only a symbolic g-s strips it (g-rwx,g-s →
        # drwx-----T). The leg keys on the GROUP-EXECUTE slot: 'x' OR
        # 's' (3770 renders rws — setgid + group-x) is live; 'S' and
        # '---' are the two no-traverse shapes and fire. The
        # setgid-only drop (g-s → 1770, group-x kept) stays quiet by
        # design — the agent keeps working, setgid purity is not the
        # row's invariant; plain-x gitdirs (fresh 755 clones) stay
        # quiet — their drift is the sticky row above, one invariant
        # per row — and agent-owned roots fire the owner rows. This leg
        # also works in agent runs: stat on the gitdir path itself
        # succeeds while its children go EACCES (the #785 round-a
        # probe).
        case "$_st_gh_perm" in
            ??????[xs]???) ;;
            *)
                ui_kv_warn "heal drift" "$_st_gh_gkey — group access/setgid missing on the gitdir"
                ui_detail "(the healed gitdir is group-shared 3770; a dropped group leg"
                ui_detail "locks the agent out of .git — re-apply: 'sudo opk"
                ui_detail "update --refresh' / 'opk config refresh')"
                ;;
        esac
        # Traversability notice (#787 a B4): on a non-traversable
        # gitdir (the 1700 tamper class, or a manual chmod 700) every
        # CHILD-entry row below goes stat-EACCES-silent — the find leg
        # has its own partial-failure notice; this is the drift loop's
        # twin. The gitdir-level rows above still fired (stat on the
        # gitdir path itself succeeds), so the tamper stays named.
        [ -x "$_st_gh_gd" ] ||
            ui_kv "git-heal" "entry rows under $_st_gh_gkey may be incomplete (not traversable)"
        # Birth-net row (#836 info-level, flipped by #840): the
        # gitdir's DEFAULT ACLs. The net is now ARMED BY CONTRACT —
        # the migration heal arms the template at adoption and every
        # update re-applies it (git-protection-core's heal; the
        # fs-baseline pass for classic trees) — so "present" is the
        # designed NORM and ABSENCE is a real anomaly: a stripped net
        # (or a gitdir that has not seen the arming yet) births
        # entries by the raw terminal umask, the ref-dir lockout
        # class heal-index-head's ref-dir leg repairs at dev git-op
        # time. A default ACL is a per-directory umask override
        # (POSIX); the row is STABLE where the config-entry probe
        # flapped (the gitdir root's defaults never change between
        # passes), and masked entries on config/hooks are not drift
        # (the write legs key on effective write, #836).
        if [ "$_st_gh_acl" = 1 ]; then
            if getfacl --omit-header -p "$_st_gh_gd" 2>/dev/null | grep -q '^default:'; then
                ui_kv "gitdir ACLs" "$_st_gh_gkey — default ACLs present (the birth net is active, the designed norm)"
                ui_detail "(entries born inside the gitdir inherit group access regardless"
                ui_detail "of the creating shell's umask; masked entries on config/hooks"
                ui_detail "are not drift)"
            else
                ui_kv_warn "gitdir ACLs" "$_st_gh_gkey — default ACLs MISSING (the birth net is off)"
                ui_detail "(a stripped net, or none armed since the arming landed — entries"
                ui_detail "born inside birth by the raw terminal umask, the ref-dir lockout"
                ui_detail "class; re-arm: 'sudo opk update --refresh' (a bare update re-heals"
                ui_detail "storage gitdirs only — the ref-dir leg repairs refs/heads meanwhile)"
            fi
        fi
        for _st_gh_ent in config hooks; do
            _st_gh_p="$_st_gh_gd/$_st_gh_ent"
            # Render strip (#846 sweep): the gitdir component is
            # agent-influenced, the entry literal is not — strip the
            # composed path for the rows, keep it raw for the operands.
            _st_gh_pkey=$(printf '%s\n' "$_st_gh_p" | tr -d '\000-\037\177')
            # A symlinked entry is its own drift: the heal pins regular
            # entries only (its skip rule), and stat/find would report
            # the LINK TARGET's state through the link, not the link.
            if [ -L "$_st_gh_p" ]; then
                ui_kv_warn "heal drift" "$_st_gh_pkey is a symlink (the heal pins regular"
                ui_detail "entries only) — inspect before trusting git output"
                continue
            fi
            _st_gh_own=$(stat -c %U "$_st_gh_p" 2>/dev/null) || continue
            _st_gh_why=""
            # Owner leg gated on a non-empty DEFAULT_USER: an empty dev
            # name (broken/absent install.conf) would fire the row for
            # EVERY owner — the state row above already carries the
            # "unknown" signal for that conf state.
            if [ -n "$DEFAULT_USER" ] && [ "$_st_gh_own" != "$DEFAULT_USER" ]; then
                _st_gh_why="$_st_gh_own-owned (not $_st_gh_dushow)"
            fi
            _st_gh_mode=$(stat -c %A "$_st_gh_p" 2>/dev/null) || continue
            # Write legs key on EFFECTIVE write (#836): on an
            # ACL-carrying entry the mode's group bits render the ACL
            # MASK (not the owning group's base bits), so every
            # effective grant — a raised mask, a base group/other
            # bit — shows in stat %A. The mirror side over-fires: a
            # mask-only raise (setfacl -m m::w over base group r--)
            # renders w while no class is effectively writable — the
            # conservative direction for a warn row (#839 a F4).
            # Group-write is position 6 of the mode string, other-write
            # position 9. Two case blocks: POSIX case runs the FIRST
            # match only, so one block would swallow the other-write
            # leg on a combined group+other write (#839 a F2).
            case "$_st_gh_mode" in
                ?????w*) _st_gh_why="${_st_gh_why:+$_st_gh_why, }group-writable" ;;
            esac
            case "$_st_gh_mode" in
                ????????w*) _st_gh_why="${_st_gh_why:+$_st_gh_why, }other-writable" ;;
            esac
            if [ "$_st_gh_acl" = 1 ] && [ -n "$_st_gh_why" ]; then
                # Extended-ACL probe, the #836 revision — CONTEXT,
                # never a row of its own: presence alone flapped the
                # warn band while nothing was effectively writable
                # (the birth net's masked re-grants). Anything beyond
                # the base user::/group::/other:: triple — a named
                # entry (user:x:, group:x:) or a mask::/default::
                # line — appends to a row that already warns; the
                # latent form stays benign until a mask raises, and
                # that fires the write legs above.
                if getfacl --omit-header -p "$_st_gh_p" 2>/dev/null |
                    grep -qE '^(user|group):[^:]|^mask::|^default:'; then
                    _st_gh_why="${_st_gh_why:+$_st_gh_why, }extended ACLs present"
                fi
            fi
            [ -n "$_st_gh_why" ] || continue
            ui_kv_warn "heal drift" "$_st_gh_pkey — $_st_gh_why"
            ui_detail "(the heal pins $_st_gh_ent developer-owned with no group/other"
            ui_detail "write; masked ACL entries alone are not drift — re-apply:"
            ui_detail "'sudo opk update --refresh'; bare 'sudo opk update' re-heals"
            ui_detail "storage gitdirs only — the classic re-pin is stamp-gated)"
        done
        # Suspicious repo-config keys (#653 check 3, the wave-2 arm):
        # core.fsmonitor, core.hooksPath, core.pager, core.editor at
        # REPO scope — the agent-writable surface the issue names. The
        # heal pins a healed config developer-owned with no group write
        # (future writes blocked there); these rows catch keys planted
        # BEFORE a heal and on unhealed trees. ONE batched read per
        # gitdir (a --name-only key list, not four --get probes — the
        # walk covers every gitdir under the conf roots), and the row
        # carries the KEY NAMES ONLY,
        # filtered out of that list by the awk match: they are the four
        # known-safe literals, so a crafted multi-line or control-byte
        # VALUE can never reach the rows raw (the _gp_rowkey class;
        # values stay for manual inspection). The match and the print
        # are LOWERCASED (#787 a C5, probes P4a-c): git config keys are
        # case-insensitive and --list --name-only renders every key
        # all-lowercase — a camelCase-only pattern would never match
        # `core.hookspath`, silently dropping the hooksPath arm of the
        # issue's own list. A symlinked config is
        # never read through — its own drift row fired above; [include]
        # directives stay off with -f by git's own default, so a
        # planted include cannot pull foreign keys into the row.
        _st_gh_cfg="$_st_gh_gd/config"
        if [ -f "$_st_gh_cfg" ] && [ ! -L "$_st_gh_cfg" ]; then
            _st_gh_keys=$(git config -f "$_st_gh_cfg" --list --name-only 2>/dev/null |
                awk 'tolower($1) ~ /^core\.(fsmonitor|hookspath|pager|editor)$/ {print tolower($1)}' |
                paste -sd, -)
            if [ -n "$_st_gh_keys" ]; then
                ui_kv_warn "repo keys" "suspicious repo-config keys in ${_st_gh_gkey}/config:"
                ui_detail "$_st_gh_keys — the repo-scope config is the agent-writable"
                ui_detail "surface; inspect with 'git config -f ${_st_gh_gkey}/config --list'"
                ui_detail "and remove manually (removal stays a human decision)"
            fi
        fi
        # Planted-content row (#653 check 2, the _fsb_heal_hookwarn
        # twin): the heal pins metadata only — content planted before it
        # survives. Entries, not executables, matching the heal-scan
        # warn's semantics; the gate mirrors it (dir, not symlink).
        # The count prints one TYPE line per entry (#785 a A1), never
        # the name — a newline inside a planted entry's name cannot
        # inflate it (the -print form counted one such file as 2).
        _st_gh_hk="$_st_gh_gd/hooks"
        if [ -d "$_st_gh_hk" ] && [ ! -L "$_st_gh_hk" ]; then
            # The stderr side file AND the rc discriminate (the
            # fs-baseline twin's shape): a dead find piped nothing into
            # wc and the count read 0 — "no planted hooks" — over
            # exactly the unreadable or mid-scan-vanished hooks dir
            # this row exists to catch, and a signal-killed find dies
            # nonzero WITHOUT writing any stderr, so the rc is the
            # second discriminator. A scan that could not run prints
            # its own skip row (counted; ui_kv_warn's silent guard
            # keeps the muted report mode's contract) instead of the
            # clean zero; the count comes from a second side file.
            _st_gh_out=$(mktemp) || _st_gh_out=""
            _st_gh_err=$(mktemp) || _st_gh_err=""
            if [ -z "$_st_gh_out" ] || [ -z "$_st_gh_err" ]; then
                ui_kv_warn "planted" "hooks not scanned in ${_st_gh_gkey}/hooks — mktemp failed (is \$TMPDIR writable?)"
                rm -f "${_st_gh_out:-}" "${_st_gh_err:-}" || true
            else
                command -v _tmp_track >/dev/null 2>&1 &&
                    _tmp_track "$_st_gh_out" &&
                    _tmp_track "$_st_gh_err"
                _st_gh_rc=0
                find "$_st_gh_hk" -mindepth 1 -maxdepth 1 \
                    ! -name '*.sample' -printf '%y\n' >"$_st_gh_out" 2>"$_st_gh_err" || _st_gh_rc=$?
                # stderr-first redirect order (#1009): the count's
                # fallback arm is a missing/unreadable scratch file —
                # redirections apply left-to-right, trailing order leaks.
                _st_gh_ns=$(wc -l 2>/dev/null <"$_st_gh_out" || printf '0')
                if [ "$_st_gh_rc" -ne 0 ]; then
                    ui_kv_warn "planted" "hooks not scanned in ${_st_gh_gkey}/hooks — scan failed"
                    ui_detail "($(head -1 "$_st_gh_err" | tr -d '\000-\037\177'))"
                elif [ "${_st_gh_ns:-0}" -gt 0 ] 2>/dev/null; then
                    ui_kv_warn "planted" "$_st_gh_ns non-sample entries in ${_st_gh_gkey}/hooks"
                    ui_detail "(planted content survives the heal — it runs only if the"
                    ui_detail "entry is executable and that git call uses .git/hooks;"
                    ui_detail "inspect and remove manually)"
                fi
                rm -f "$_st_gh_out" "$_st_gh_err" || true
            fi
        fi
        # Worktree registration arms (#653 check 4, the wave-2 close):
        # the heal's worktree contract, checked from the gitdir side —
        # the side the kit owns. fs-baseline pins CLASSIC registrations
        # (sticky worktrees collection, commondir/gitdir
        # developer-owned 644, no extended ACLs) so the agent can add
        # and grow its own registrations but never repoint a
        # developer-pinned one; the storage layout leaves the subtree
        # group-writable by design (#779; the #906 modules pins
        # excepted — modules outside git's worktree registration
        # collections) — the
        # contract is keyed per
        # gitdir through _st_gh_stor above, and the storage case only
        # matches on a NON-EMPTY root (#787 a A1, probe P1: an empty
        # prefix degenerates to /* and matches every gitdir). Walk by
        # GLOB (the
        # _gp_orphan_rows idiom: a newline in a planted name cannot
        # line-split the walk), never follow a symlinked collection
        # (the heal's own skip rule), and render paths through a
        # control-byte strip — registration names are
        # agent-influenced, a raw one could forge or clear report rows
        # (the _gp_rowkey class, inlined: status-core sources no
        # git-protection core).
        _st_gh_wt="$_st_gh_gd/worktrees"
        if [ -L "$_st_gh_wt" ]; then
            ui_kv_warn "worktree" "${_st_gh_gkey}/worktrees is a symlink (the heal walks regular"
            ui_detail "collections only) — inspect before trusting git output"
        elif [ -d "$_st_gh_wt" ]; then
            _st_gh_wstrict=1
            if [ -n "$_st_gh_stor" ]; then
                case "$_st_gh_gd" in
                    "$_st_gh_stor"/*) _st_gh_wstrict=0 ;;
                esac
            fi
            if [ "$_st_gh_wstrict" = 1 ]; then
                _st_gh_wh1="(the heal pins them developer-owned 644 under a sticky"
                _st_gh_wh2="collection; a fresh agent worktree or tampering — re-apply:"
                _st_gh_wh3="'sudo opk update --refresh' / 'opk config refresh')"
                # Dead-stat arm (#1202): the "" case arm rendered NOTHING on
                # a dead probe — the sticky-drift warn silently skipped and
                # the section read clean. The counted unknown row names the
                # death; the verdict below runs only on a live probe.
                _st_gh_wrc=0
                _st_gh_wperm="$(stat -c %A "$_st_gh_wt" 2>&1)" || _st_gh_wrc=$?
                if [ "$_st_gh_wrc" -ne 0 ]; then
                    _st_gh_wcause="$(printf '%s' "$_st_gh_wperm" | head -1 | tr -d '\000-\037\177')"
                    ui_kv_warn "worktree" "${_st_gh_gkey}/worktrees — sticky state unknown — stat failed: $_st_gh_wcause"
                    ui_detail "(the drift check could not run — verify the collection mode by hand)"
                else
                    case "$_st_gh_wperm" in
                        ?????????[tT]) ;;
                        *)
                            ui_kv_warn "worktree" "${_st_gh_gkey}/worktrees — sticky bit missing on the collection"
                            ui_detail "(the heal pins it sticky so a developer-owned"
                            ui_detail "registration stays un-replaceable; re-apply: 'sudo"
                            ui_detail "opk update --refresh' / 'opk config refresh')"
                            ;;
                    esac
                fi
            else
                _st_gh_wh1="(the storage re-heal pins them developer-owned; a fresh"
                _st_gh_wh2="agent worktree since the last 'sudo opk update' — the next"
                _st_gh_wh3="update pass re-pins)"
            fi
            for _st_gh_w in "$_st_gh_wt"/* "$_st_gh_wt"/.*; do
                case "${_st_gh_w##*/}" in
                    . | ..) continue ;;
                esac
                [ -e "$_st_gh_w" ] || [ -L "$_st_gh_w" ] || continue
                if [ -L "$_st_gh_w" ]; then
                    _st_gh_wkey=$(printf '%s\n' "$_st_gh_w" | tr -d '\000-\037\177')
                    ui_kv_warn "worktree" "$_st_gh_wkey is a symlink (the heal walks regular"
                    ui_detail "registrations only) — inspect before trusting git output"
                    continue
                fi
                [ -d "$_st_gh_w" ] || continue
                _st_gh_wkey=$(printf '%s\n' "$_st_gh_w" | tr -d '\000-\037\177')
                for _st_gh_pf in commondir gitdir; do
                    _st_gh_pp="$_st_gh_w/$_st_gh_pf"
                    # A symlinked entry is its own drift (the heal's pin
                    # skip rule); never stat through it.
                    if [ -L "$_st_gh_pp" ]; then
                        ui_kv_warn "worktree" "$_st_gh_wkey/$_st_gh_pf is a symlink (the heal"
                        ui_detail "pins regular entries only) — inspect before trusting"
                        ui_detail "git output"
                        continue
                    fi
                    _st_gh_pown=$(stat -c %U "$_st_gh_pp" 2>/dev/null) || continue
                    _st_gh_pwhy=""
                    # Owner leg gated on a readable DEFAULT_USER (the
                    # entries-loop twin's #785 b A5 class).
                    if [ -n "$DEFAULT_USER" ] && [ "$_st_gh_pown" != "$DEFAULT_USER" ]; then
                        _st_gh_pwhy="$_st_gh_pown-owned (not $_st_gh_dushow)"
                    fi
                    if [ "$_st_gh_wstrict" = 1 ]; then
                        # classic-only legs: group write, other write
                        # and extended ACLs are contract violations on
                        # a 644 pin; the storage layout leaves them
                        # open by design (#779 — no setfacl -b on the
                        # subtree). The #836 effective-write revision
                        # stops at the config/hooks loop for the
                        # ACL-PRESENCE semantics: these files carry no
                        # git rewrite cycle re-importing masked
                        # entries (born once at worktree creation) —
                        # presence stays drift here. The write legs
                        # themselves mirror the entries loop's
                        # effective-write legs, other-write included
                        # (#839 a F3), split into two case blocks for
                        # the same first-match reason.
                        _st_gh_pperm=$(stat -c %A "$_st_gh_pp" 2>/dev/null) || continue
                        case "$_st_gh_pperm" in
                            ?????w*) _st_gh_pwhy="${_st_gh_pwhy:+$_st_gh_pwhy, }group-writable" ;;
                        esac
                        case "$_st_gh_pperm" in
                            ????????w*) _st_gh_pwhy="${_st_gh_pwhy:+$_st_gh_pwhy, }other-writable" ;;
                        esac
                        if [ "$_st_gh_acl" = 1 ]; then
                            if getfacl --omit-header -p "$_st_gh_pp" 2>/dev/null |
                                grep -qE '^(user|group):[^:]|^mask::|^default:'; then
                                _st_gh_pwhy="${_st_gh_pwhy:+$_st_gh_pwhy, }extended ACLs present"
                            fi
                        fi
                    fi
                    [ -n "$_st_gh_pwhy" ] || continue
                    ui_kv_warn "worktree" "$_st_gh_wkey/$_st_gh_pf — $_st_gh_pwhy"
                    ui_detail "$_st_gh_wh1"
                    ui_detail "$_st_gh_wh2"
                    ui_detail "$_st_gh_wh3"
                done
                # Back-reference arm (fs-baseline.sh:567-573, the
                # "#653 detects" residual): the .git POINTER FILE inside
                # agent worktree trees stays agent-writable — a
                # delete+recreate sidesteps any pin. The registration's
                # gitdir file names that pointer; cross-check it still
                # points back. The pin makes the reference COSTLY to
                # forge, not airtight (#787 a C3): the registration dir
                # stays group-writable by design, so a delete+recreate
                # in it can forge the pair — the recreated file
                # surfaces through the owner leg (gated on a readable
                # DEFAULT_USER, like every owner leg); under the
                # storage layout (#779) the reference is plain
                # group-writable and a consistently rewritten pair
                # stays quiet (documented residual, security-model.md).
                # Content is untrusted
                # either way: the reference runs the same form gates as
                # the pointer resolver before any row names it, and the
                # row texts print it through the control-byte strip
                # (the safe 0x00-0x1F/0x7F range — the 8-bit C1
                # introducers 0x80-0x9F stay a NAMED accepted residual:
                # the same bytes are UTF-8 continuation bytes, so
                # stripping them mangles legit non-ASCII paths in the
                # rows — the #787 b A1 trade; ESC-class sequences stay
                # closed).
                _st_gh_bg="$_st_gh_w/gitdir"
                if [ -f "$_st_gh_bg" ] && [ ! -L "$_st_gh_bg" ]; then
                    # Review a A2 (L5 re-check, #875): the gate above
                    # is stale at open time — a gitdir name swapped to
                    # a FIFO in the window would hang the blocking head
                    # below (no writer); the re-check renders the raced
                    # name as a malformed back-reference.
                    if [ ! -f "$_st_gh_bg" ]; then
                        _st_gh_bref="" _st_gh_bbad=1
                    else
                        _st_gh_bref=$(head -n 1 "$_st_gh_bg" 2>/dev/null)
                        _st_gh_bbad=0
                    fi
                    case "$_st_gh_bref" in
                        '' | *[[:cntrl:]]*)
                            _st_gh_bbad=1
                            ;;
                        /*) ;;
                        *)
                            _st_gh_bbad=1
                            ;;
                    esac
                    if [ "$_st_gh_bbad" = 0 ]; then
                        case "$_st_gh_bref" in
                            *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
                                _st_gh_bbad=1
                                ;;
                        esac
                    fi
                    if [ "$_st_gh_bbad" = 1 ]; then
                        ui_kv_warn "worktree" "$_st_gh_wkey/gitdir — malformed back-reference"
                        ui_detail "(the registration's gitdir file names the worktree's .git"
                        ui_detail "pointer; inspect before trusting git output)"
                    else
                        while :; do
                            case "$_st_gh_bref" in
                                ?*/) _st_gh_bref="${_st_gh_bref%/}" ;;
                                *) break ;;
                            esac
                        done
                        if [ -L "$_st_gh_bref" ]; then
                            ui_kv_warn "worktree" "$_st_gh_wkey — the worktree's .git pointer is"
                            ui_detail "a symlink (a regular pointer file is the only legitimate"
                            ui_detail "shape) — inspect before trusting git output"
                        elif [ ! -f "$_st_gh_bref" ]; then
                            # Stale-but-prunable is git's own routine
                            # state ('worktree prune' owns it) — a
                            # plain uncounted row of its own (#787 a
                            # A2: a bare ui_detail renders indented
                            # under the PREVIOUS registration's row,
                            # misattributed — ui_kv gives it ownership
                            # without counting a warn).
                            ui_kv "worktree" "$_st_gh_wkey names a gone worktree (prunable —"
                            ui_detail "'git worktree prune' cleans stale registrations)"
                        else
                            # Review a A2 (L5 re-check, #875): the gate
                            # above is stale at open time — a pointer
                            # name swapped to a FIFO in the window
                            # would hang the blocking sed below (no
                            # writer); the re-check renders the raced
                            # name as the not-a-pointer row.
                            if [ ! -f "$_st_gh_bref" ]; then
                                _st_gh_btgt=""
                            else
                                _st_gh_btgt=$(sed -n 's/^gitdir: //p' "$_st_gh_bref" 2>/dev/null | head -n 1)
                            fi
                            case "$_st_gh_btgt" in
                                *[[:cntrl:]]*) _st_gh_btgt="" ;;
                            esac
                            if [ -z "$_st_gh_btgt" ]; then
                                ui_kv_warn "worktree" "$_st_gh_wkey — its worktree's .git is not a"
                                ui_detail "pointer file (no 'gitdir: ' line) — inspect before"
                                ui_detail "trusting git output"
                            else
                                while :; do
                                    case "$_st_gh_btgt" in
                                        ?*/) _st_gh_btgt="${_st_gh_btgt%/}" ;;
                                        *) break ;;
                                    esac
                                done
                                _st_gh_trp=$(realpath -m -- "$_st_gh_btgt" 2>/dev/null) || _st_gh_trp=""
                                _st_gh_rrp=$(realpath -m -- "$_st_gh_w" 2>/dev/null) || _st_gh_rrp=""
                                if [ -z "$_st_gh_trp" ] || [ "$_st_gh_trp" != "$_st_gh_rrp" ]; then
                                    _st_gh_btshow=$(printf '%s\n' "$_st_gh_btgt" | tr -d '\000-\037\177')
                                    _st_gh_bfshow=$(printf '%s\n' "$_st_gh_bref" | tr -d '\000-\037\177')
                                    ui_kv_warn "worktree" "$_st_gh_wkey — its worktree's .git does not"
                                    ui_detail "point back (it says $_st_gh_btshow; the registration's"
                                    ui_detail "gitdir file names $_st_gh_bfshow) — swapped pointer;"
                                    ui_detail "inspect before trusting git output"
                                fi
                            fi
                        fi
                    fi
                fi
            done
        fi
    done <"$_st_gh_list"
    while IFS= read -r _st_gh_gd; do
        [ -n "$_st_gh_gd" ] || continue
        # Render strip (#846 sweep, the loop twins above): the lockout
        # rows print the tr-stripped gitdir path, stat keeps the raw one.
        _st_gh_gkey=$(printf '%s\n' "$_st_gh_gd" | tr -d '\000-\037\177')
        # Lockout rows over BOTH populations (dirs and resolved pointer
        # targets — #777): the row set mirrors heal-index-head's operand
        # list (#678 widening; existence-gated).
        for _st_gh_f in index HEAD ORIG_HEAD REBASE_HEAD packed-refs \
            MERGE_HEAD MERGE_MSG MERGE_MODE AUTO_MERGE \
            CHERRY_PICK_HEAD REVERT_HEAD; do
            _st_gh_own=$(stat -c %U "$_st_gh_gd/$_st_gh_f" 2>/dev/null) || continue
            if [ "$_st_gh_own" != "$OPENCODE_USER" ]; then
                if [ "$_st_gh_state" = on ]; then
                    ui_kv "lockout" "$_st_gh_gkey/$_st_gh_f is $_st_gh_own-owned (transient —"
                    ui_detail "the next developer git operation heals it)"
                else
                    ui_kv_warn "lockout" "$_st_gh_gkey/$_st_gh_f is $_st_gh_own-owned — agent git"
                    ui_detail "blocked there; 'sudo opk git-heal on' heals and keeps it healed"
                fi
            fi
        done
    done <"$_st_gh_list"
    rm -f "$_st_gh_list" || true
}

# === Git protection (issue #704 layout, #764 topic 2) =============================
# The install-wide rows for the nailed pointer layout — the feature
# that closes the wholesale .git swap, and the arm the one-command
# health view must not miss. Enabled: every project still on the
# classic layout is a counted alert carrying its adopt command, every
# unnailed pointer a counted warning carrying its nail command (both
# from the git-protection core's shared renderer — one classification
# and one wording for `opk status` and `opk git-protection status`
# alike). NOT enabled (never configured, or declined): one counted
# warning naming the enable command — unlike the optional git-heal OFF
# row above this one counts, because the wholesale swap stays possible
# for every project until the feature is turned on (maintainer
# decision, #764). Unreferenced storage entries render as INFO rows
# (#764 topic 4). Read-only like every section: nothing here calls the
# core's migrate/nail/revert functions (the #368 boundary).
status_section_git_protection() {
    ui_section "Git protection"
    # Cross-lib call-site guard (#456): status is fail-soft, and a
    # missing helper would rc-127 into a silently dropped section
    # behind a green summary — a COUNTED warn row instead (the #165
    # class). Literal command -v per function: the list is every core
    # function this section calls (the cross-lib rider greps the
    # literal guard, not a loop variable).
    if ! command -v _gp_storage >/dev/null 2>&1 || ! command -v _gp_enabled >/dev/null 2>&1 ||
        ! command -v _gp_projects >/dev/null 2>&1 || ! command -v _gp_rows >/dev/null 2>&1 ||
        ! command -v _gp_orphan_rows >/dev/null 2>&1 ||
        ! command -v _gp_declined_rows >/dev/null 2>&1; then
        ui_kv_warn "git-protection" "not checked — kit file sh/git-protection-core.sh missing, outdated or unreadable""\
 (fix: sudo opk update)"
        return 0
    fi
    _st_gp_stor_rc=0
    _st_gp_stor=$(_gp_storage) || _st_gp_stor_rc=$?
    # Display twin (#931): the git-protection section rows render the
    # scrubbed storage — the same quote-strip-only source the wave's
    # _git_protection_status twin covers (a hand-edited GITDIR_STORAGE
    # or a GP_STORAGE override carries its bytes verbatim); the raw
    # value stays the [ -d ] operand.
    _st_gp_stor_show="$(printf '%s' "$_st_gp_stor" | tr -d '\000-\037\177')"
    case "$_st_gp_stor_rc" in
        2)
            _gp_declined_rows git-protection
            return 0
            ;;
        0) _gp_enabled || _st_gp_stor_rc=1 ;;
    esac
    if [ "$_st_gp_stor_rc" -ne 0 ]; then
        ui_kv_warn "git-protection" "not configured — every project keeps a classic .git (wholesale swap possible)"
        ui_detail "run: sudo opk git-protection on"
        return 0
    fi
    # Enabled. The classic rows' fix command follows the storage state
    # (#764 topic 3): `adopt` works only with an initialized storage.
    _st_gp_fix=adopt
    _st_gp_state=""
    if [ -d "$_st_gp_stor" ]; then
        _st_gp_state=ok
    else
        _st_gp_fix=on
        ui_kv_warn "git-protection" "storage missing: $_st_gp_stor_show — pointer projects cannot resolve their gitdir"
        ui_detail "re-create it: sudo opk git-protection on"
    fi
    # Loud but never fatal (#674 b D3): a swallowed mktemp failure
    # would silently drop the rows this section exists to show.
    _st_gp_td=$(mktemp -d) || {
        ui_kv_warn "git-protection" "project rows unavailable (mktemp failed)"
        return 0
    }
    # The reference list must EXIST before the classification pass:
    # _gp_projects only appends to it, so a host with no pointer into
    # the storage left it absent and the orphan pass took its skip arm
    # — a counted warning on a healthy host, and orphans unreported
    # exactly when no live pointer exists (#765 a M1). The CLI status
    # pre-creates its list with mktemp; this is the same shape.
    : >"$_st_gp_td/ref"
    # The core's stderr (refused conf lines, scan notes) is captured
    # and re-rendered as detail rows below: a raw line would print
    # under --short's one-line contract (ui_detail stays muted there).
    # || true: an absent projects.conf (rc 1) classifies nothing. rc 2
    # (the enumeration REFUSED — #775 a S1) must not read as health:
    # the OK-claim row is replaced by a counted warn; the notes below
    # still name the cause.
    _st_gp_prc=0
    _gp_projects "$_st_gp_td/ref" >"$_st_gp_td/list" 2>"$_st_gp_td/err" || _st_gp_prc=$?
    if [ "$_st_gp_prc" -ge 2 ] && [ "$_st_gp_state" = ok ]; then
        ui_kv_warn "git-protection" "project rows unavailable — the enumeration refused (see the notes below)"
    elif [ "$_st_gp_state" = ok ]; then
        _st_gp_n=$(grep -c '^nailed ' "$_st_gp_td/list" || true)
        if [ "${_st_gp_n:-0}" -gt 0 ]; then
            ui_kv_ok "git-protection" "ON — $_st_gp_n project(s) on the nailed pointer layout (storage $_st_gp_stor_show)"
        else
            ui_kv "git-protection" "ON — storage $_st_gp_stor_show; no project under the configured roots is nailed yet"
        fi
    fi
    # B1 (#775 b): a refused enumeration leaves the reference list
    # EMPTY — running the orphan pass over it would report every
    # storage child as unreferenced, a positive claim over a tree the
    # run could not enumerate. An empty ref on a HEALTHY no-pointer
    # host is the CORRECT all-orphans report (#765 a M1), so the skip
    # lives here at the caller, never in _gp_orphan_rows. The rows
    # pass renders nothing either way (the list is empty); guarded
    # with it to keep the two passes visibly one unit.
    if [ "$_st_gp_prc" -lt 2 ]; then
        _gp_rows "$_st_gp_td/list" gaps "$_st_gp_fix"
        _gp_orphan_rows "$_st_gp_stor" "$_st_gp_td/ref"
    fi
    while IFS= read -r _st_gp_note; do
        [ -n "$_st_gp_note" ] || continue
        # The core's own scan note already carries this prefix — strip
        # it, or the row reads "git-protection: git-protection: …"
        # (#765 a M3); the refused-conf lines carry none.
        _st_gp_note=${_st_gp_note#git-protection: }
        ui_detail "git-protection: $_st_gp_note"
    done <"$_st_gp_td/err"
    rm -rf "${_st_gp_td:?}" || true
}

# === Security advisories (issue #107) ============================================
# Two sources, two jobs: the SHIPPED database (sh/advisories.sh) is the
# curated truth — channel-qualified, ranges refined to the patched
# version — and the only source that claims "affected". The UPSTREAM feed
# (GitHub, live) is the freshness signal: an advisory upstream that the
# shipped database lacks means the kit release lags, not that this
# install is affected (upstream ranges are channel-blind — a npm-only
# advisory ranges over standalone versions too). The kit installs the
# binary itself, so its install channel is always 'standalone'.
# Missing-lib fallback (issue #165): the guard below must degrade LOUDLY,
# not silently — a missing advisories database means a damaged or partially
# deployed sh/ tree (a broken kit, not an optional feature), and the C1/D1
# managed-binary gates live inside the guarded block. A counted warn row
# instead of a vanished section: the verdict can never stay green over
# security checks that never ran.
status_section_advisories() {
    # Checkout-first resolution (#936, the 0.0.46a F4 discipline the
    # update-check and ddev-handover siblings follow): a checkout
    # status.sh must render its OWN advisories database even when the
    # deployed kit is older and its lib still lacks the probe functions
    # -- deployed-first would render this section's verdicts from the
    # deployed vintage and fire the false "outdated (fix: sudo opk
    # update)" row even though the checkout copy is current (and opk
    # update pulls from KIT_CHANNEL, not the checkout). Deployed mode
    # resolves to the identical file anyway. Rides the entry's
    # ST_CALL_DIR anchor (#405, review a A1/C1) -- same stdin-run
    # discipline as update-check.sh above.
    _st_adv="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/advisories.sh"
    [ -f "$_st_adv" ] && [ -r "$_st_adv" ] || _st_adv="$LIBDIR/sh/advisories.sh"
    # -r joins -f (#946, the resolver class): a mode-000 lib passed the
    # existence gate, skipped the readable-source block below with its
    # truncation gate, and the section would vanish silently behind a
    # green summary -- the fallback row covers both causes.
    if [ ! -f "$_st_adv" ] || [ ! -r "$_st_adv" ]; then
        ui_section "Security advisories"
        ui_kv_warn "advisories database" "missing or unreadable — security checks skipped (fix: sudo opk update)"
    fi
    # Truncation gate (#456 class sweep, #461 a Q3): a present-but-
    # truncated advisories.sh leaves ADV_HITS empty behind the
    # `|| true` arms and renders the FALSE-GREEN "no known advisory
    # affects this install" row; a missing advisories_ids empties
    # ADV_KNOWN and inflates the upstream-new warn over nothing.
    # -r joins -f (#946, the resolver class): a mode-000 lib passed
    # existence and dash died raw at the source -- extending the
    # condition lets the truncation gate below render its counted warn
    # row instead.
    if [ -f "$_st_adv" ] && [ -r "$_st_adv" ]; then
        # shellcheck disable=SC1090  # checkout or deployed lib, resolved above
        . "$_st_adv"
        # Truncation gate (#456 class sweep, #461 a Q3), INSERTED after
        # the sourcing on purpose: the probes exist only once the lib
        # ran, and an insertion (no wrapper, no dedent) keeps every
        # anchored test extraction over this body stable. A truncated
        # advisories.sh leaves ADV_HITS empty behind the `|| true` arms
        # and renders the FALSE-GREEN "no known advisory affects this
        # install" row; a missing advisories_ids empties ADV_KNOWN and
        # inflates the upstream-new warn over nothing. Counted warn row
        # and return instead (#165 class), like the missing-file arm
        # above.
        # Shared never-shadow probe for the xdg-open verdict (0.0.42d S1/C1)
        # and the CRLF-tolerant carrier probe for the bridge verdict (#968
        # W12): optional like the other libs — a missing, outdated or
        # unreadable lib degrades the verdict to its counted not-checked
        # row whenever the opencode version is not proven safe (a
        # proven-safe version keeps the honest "not needed" green, which
        # derives from these advisories probes and never from the bridge
        # lib; the red "missing" branch holds when the stand-in is gone
        # too, issue #1052), never to a false green.
        # Sourced BEFORE the advisories guards: the bridge verdict runs in a
        # LATER section (status_section_wsl2), so the early advisories
        # return below must not skip this source.
        # -r joins -f (#946, the resolver class -- the advisories block's
        # shape above): the used-set probes downstream keep the verdict
        # off the raw dash death — it lands on its honest rows (the
        # counted not-checked degradation or the version-proven green)
        # instead.
        # Checkout-first resolution (#1172 U2, the pr-01165 round-1
        # finding -- the advisories resolver's discipline above): a
        # checkout status.sh renders the bridge verdicts from its OWN
        # vintage, never the deployed one -- since #968 W12 the lib
        # feeds the carrier verdict, so the LIBDIR-only choice left a
        # checkout run reading the deployed vintage, whose counted
        # not-checked row's remedy ("sudo opk update") mispoints when
        # the checkout copy is current. Deployed mode resolves to the
        # identical file.
        _st_bridge="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/wsl-browser-bridge.sh"
        [ -f "$_st_bridge" ] && [ -r "$_st_bridge" ] || _st_bridge="$LIBDIR/sh/wsl-browser-bridge.sh"
        if [ -f "$_st_bridge" ] && [ -r "$_st_bridge" ]; then
            # shellcheck disable=SC1090
            . "$_st_bridge"
        fi
        if ! command -v advisories_matching >/dev/null 2>&1 ||
            ! command -v advisories_ids >/dev/null 2>&1; then
            ui_section "Security advisories"
            ui_kv_warn "advisories database" "not checked — kit file sh/advisories.sh outdated (fix: sudo opk update)"
            return 0
        fi
        # A present lib can also lose its RECORDS while keeping the
        # probe functions (#1000 U9 — damaged merge, partial write): the
        # presence gate above passes, advisories_matching comes back
        # empty over the empty database, and the body renders the
        # FALSE-GREEN "no known advisory affects this install" row while
        # the freshness diff inflates the upstream-new warn over nothing
        # (probed: functions + empty records render the ok row
        # verbatim). Probe the database content itself: zero usable
        # opencode records route to the counted-warn shape instead.
        ADV_KNOWN_N=$(advisories_ids opencode | grep -c . || true)
        if [ "${ADV_KNOWN_N:-0}" -eq 0 ]; then
            ui_section "Security advisories"
            ui_kv_warn "advisories database" "not checked — no usable opencode records (fix: sudo opk update)"
            return 0
        fi
        ui_section "Security advisories"
        # Installed version: probed fresh through the kit's sudo path (same
        # BOUNDED pattern as the wrapper's check — 0.0.43b W3: a wedged 2.x
        # service can make even --version hang, issue #80, and opk status is
        # the diagnostic for exactly that state; the install.conf stamp would
        # go stale the moment a binary is swapped outside opk). sudo -n never
        # prompts: root needs no password, the developer rides the kit's
        # NOPASSWD rule, anyone else just sees "unknown".
        ADV_VER=""
        # 0.0.48c C1, re-scoped by issue #166: a managed binary NO ONE can
        # execute is a BROKEN KIT, not an unknown — the advisory check cannot
        # run, the wrapper would fail at the first agent session, and no
        # privilege resolves it (not even root: exec needs at least one x
        # bit). Counts; the privilege-unknown shape below does not. "No one"
        # is read from the MODE BITS, caller-independent: [ -x ] speaks for
        # THIS caller, and the deployed binary is 750 root:opencode — a
        # caller outside that audience fails [ -x ] over a healthy kit.
        # That shape is a privilege question (sudo resolves it), not a
        # finding; it falls through to the unknown row below.
        ADV_BIN_ANYX=false
        # stat -L -c %a: TARGET mode bits, octal (GNU coreutils; the kit is
        # Linux/WSL only). -L dereferences (#200 a W1): without it stat
        # reports a symlink's constant 777, so a dangling link or a no-x
        # target reads any-x — silently downgrading a broken kit to the
        # uncounted unknown row. Absent file, dangling symlink, or a stat
        # that cannot answer: empty stays false — the loud direction (a
        # broken kit must not read green). Pure case patterns, no
        # arithmetic: dash has no base#n ($((8#750)) is bash-only), and an
        # octal digit carries the execute bit exactly when it is ODD
        # (1=x 3=wx 5=rx 7=rwx) in one of the
        # last three positions — owner, group, other. The special digit
        # (setuid/setgid/sticky, a 4-digit mode) grants nothing without an
        # x bit and is deliberately not counted.
        ADV_BIN_MODE="$(stat -L -c '%a' "$LIBDIR/bin/opencode" 2>/dev/null || true)"
        case "$ADV_BIN_MODE" in
            *[!0-7]* | '') ;;
            *[1357] | *[1357]? | *[1357]??) ADV_BIN_ANYX=true ;;
        esac
        if [ "$ADV_BIN_ANYX" != true ]; then
            # 0.0.49a W1: upgrade-opencode, not plain update — a plain
            # `opk update` never touches the managed binary (BINARY_UPDATE
            # is opt-in; the deploy manifest ships no bin/opencode), so the
            # old advice dead-ended while update reported success over the
            # broken kit. upgrade-opencode reinstalls in both shapes
            # (missing and corrupt: the major resolves through the
            # install.conf stamp when the probe is empty).
            ui_kv_warn "opencode binary" "missing or not executable — advisory check skipped (fix: sudo opk upgrade-opencode)"
        elif command -v sudo >/dev/null 2>&1; then
            if _opk_timeout_ok; then
                ADV_VER=$(timeout 10 sudo -n -u "$OPENCODE_USER" "$LIBDIR/bin/opencode" --version 2>/dev/null |
                    grep -m1 -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
            else
                ADV_VER=$(sudo -n -u "$OPENCODE_USER" "$LIBDIR/bin/opencode" --version 2>/dev/null |
                    grep -m1 -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
            fi
        fi
        # Issue #201: a caller who can exec the binary directly already
        # holds what the sudo probe could not get — the deployed shape is
        # 750 root:opencode, so root, the sharing group and the agent user
        # (primary group opencode) all pass [ -x ], and --version answers
        # the same version for every one of them (one binary file). #163
        # ran exactly this probe to split corrupt from healthy but
        # DISCARDED the stdout it then reported as "unknown", advising
        # "sudo opk status" — a dead end for a group member without sudo
        # rights (the kit's NOPASSWD rules cover only the developer) over
        # a kit that needs no repair. Capture the output and feed it
        # through the same strict extract as the sudo path: the advisory
        # verdict and every ADV_VER consumer (the browser-bridge row
        # below) then answer at this caller's own privilege. Counting
        # follows the answer, not the caller — a version known at ANY
        # privilege is a real verdict (0.0.48b W3's uncounted rule covers
        # unknowns, and only those stay uncounted). Do NOT infer anything
        # from a failed sudo exit code — sudo -n collapses "refused" and
        # "password required" into rc 1 — the direct probe's own rc is
        # the reliable signal already in hand (bounded like every probe,
        # issue #80).
        ADV_DIRECT_OUT=""
        ADV_DIRECT_RC=""
        if [ -z "$ADV_VER" ] && [ -x "$LIBDIR/bin/opencode" ]; then
            ADV_DIRECT_RC=0
            if _opk_timeout_ok; then
                ADV_DIRECT_OUT=$(timeout 10 "$LIBDIR/bin/opencode" --version 2>/dev/null) ||
                    ADV_DIRECT_RC=$?
            else
                ADV_DIRECT_OUT=$("$LIBDIR/bin/opencode" --version 2>/dev/null) ||
                    ADV_DIRECT_RC=$?
            fi
            if [ "$ADV_DIRECT_RC" = 0 ] && [ -n "$ADV_DIRECT_OUT" ]; then
                ADV_VER=$(printf '%s\n' "$ADV_DIRECT_OUT" |
                    grep -m1 -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
            fi
        fi
        if [ -n "$ADV_VER" ]; then
            ADV_HITS=$(advisories_matching opencode "$ADV_VER" standalone || true)
            if [ -n "$ADV_HITS" ]; then
                ui_kv_bad "opencode $ADV_VER" "AFFECTED by a known advisory — upgrade now"
                while IFS= read -r ADV_LINE; do
                    IFS='|' read -r ADV_PKG ADV_RANGES ADV_PATCHED ADV_CHANNEL ADV_SEV ADV_ID ADV_SUMMARY <<EOF
$ADV_LINE
EOF
                    ui_detail "$ADV_ID ($ADV_SEV): $ADV_SUMMARY"
                    [ -n "$ADV_PATCHED" ] && ui_detail "patched in: opencode $ADV_PATCHED"
                done <<EOF
$ADV_HITS
EOF
                ui_detail "fix: opk upgrade-opencode"
            else
                ui_kv_ok "opencode $ADV_VER" "no known advisory affects this install (kit $VERSION database)"
            fi
        elif [ -n "${ADV_DIRECT_RC:-}" ] && [ "${ADV_DIRECT_RC:-}" != 0 ]; then
            # Issue #163 (the probe itself moved ahead of this render by
            # #201, which needs its output before the matching): exec-ability
            # is caller-independent — a truncated or wrong-arch binary fails
            # for every user the mode bits admit, while a healthy --version
            # exits 0 for any of them (the kit's own runnability criterion,
            # update.sh's candidate check) — so a non-zero direct rc is a
            # BROKEN binary, not a privilege gap; no sudo resolves it.
            # 0.0.49a W1: the repair command is upgrade-opencode (the
            # AFFECTED row's precedent) — plain update cannot fix this.
            ui_kv_warn "opencode binary" "present but broken — direct probe exited rc $ADV_DIRECT_RC""\
 (fix: sudo opk upgrade-opencode)"
        elif [ "${ADV_DIRECT_RC:-}" = 0 ]; then
            # Issue #201: the binary ran (rc 0) but --version carried no
            # parsable version. Still not a finding (0.0.48b W3 — an
            # agent-user or dev cron must not be permanently non-green),
            # and the old "sudo opk status" advice would dead-end twice
            # over: this caller may hold no sudo rights, and sudo would
            # exec the same binary to the same unparsable answer.
            ui_kv "opencode version" "unknown — binary runs for this caller, --version carries no parsable version"
        elif [ "$ADV_BIN_ANYX" = true ]; then
            # Issue #166: the mode bits promise an audience (root / the
            # opencode group) can execute it — THIS caller cannot. A
            # privilege question, not a finding: sudo renders the verdict,
            # and the corrupt-vs-healthy split (#163) is root's to judge —
            # classifying requires exec'ing it, which this caller lacks.
            # Uncounted (W3's reasoning: a caller outside the audience must
            # not read red over a healthy kit); the counted warn stays for
            # the shapes no privilege resolves (missing / no x bit /
            # corrupt).
            ui_kv "opencode version" "unknown — probe failed (run: sudo opk status)"
        fi
        # Upstream freshness (live, best-effort): GitHub's advisory feed vs
        # the ids the shipped database knows. Never decides affectedness.
        # python3 is required to parse the feed — without it (or offline)
        # the live check reports "unavailable", never a false "ok".
        if command -v curl >/dev/null 2>&1; then
            ADV_FEED=""
            ADV_FEED=$(curl -fsSL --max-time 10 \
                "https://api.github.com/repos/anomalyco/opencode/security-advisories" 2>/dev/null || true)
            ADV_PARSE_OK=false
            ADV_NEW=""
            if [ -n "$ADV_FEED" ] && command -v python3 >/dev/null 2>&1; then
                # advisory ids from the feed (ghsa_id per entry); exit 1 on
                # anything that is not JSON — an unparseable feed is
                # "unavailable", not "no advisories". -I (#249): the ambient
                # PYTHONHOME/PYTHONPATH must not steer the freshness row —
                # stdlib-only import.
                if ADV_IDS=$(printf '%s' "$ADV_FEED" | python3 -I -c 'import json,sys
# Locale-independent decode (#510 M4): a 7-bit host locale decodes the
# whole feed document with the C codec -- unread non-ASCII fields (a
# summary anywhere in the feed) would kill the parse and render the
# row "unavailable". Buffer read, same pin as the jsonc parser (#485
# F22); the guarded stdout reconfigure covers the id print (#485 F23).
# Keep this -c source pure ASCII (#510, the argv-decode class): a
# 7-bit locale refuses non-ASCII command bytes at decode, before any
# code runs.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
try:
    feed = json.loads(sys.stdin.buffer.read().decode("utf-8"))
except Exception:
    sys.exit(1)
# pr-00263 a F11: a non-array feed (dict envelope, scalar array) used
# to raise a raw traceback on cron stderr -- shape-invalid is
# "unavailable" (exit 1), a non-dict entry is skipped.
if not isinstance(feed, list):
    sys.exit(1)
for entry in feed:
    if not isinstance(entry, dict):
        continue
    # str(... or ""): a JSON null defeats the .get default (the F7
    # class, 0.0.44a V19 -- advisory-watch got the coercion in 0.0.43a;
    # this twin printed the literal string "None").
    print(str(entry.get("ghsa_id") or ""))'); then
                    ADV_PARSE_OK=true
                    ADV_KNOWN=$(advisories_ids opencode || true)
                    while IFS= read -r ADV_ID; do
                        [ -n "$ADV_ID" ] || continue
                        printf '%s\n' "$ADV_KNOWN" | grep -qxF "$ADV_ID" && continue
                        ADV_NEW="$ADV_NEW $ADV_ID"
                    done <<EOF
$ADV_IDS
EOF
                fi
            fi
            if [ -n "$ADV_NEW" ]; then
                ui_kv_warn "upstream" "new advisory(ies) upstream, not yet in this kit:$ADV_NEW"
                ui_detail "the database travels with kit releases — run: sudo opk update"
                ui_detail "(already current? the entry is being curated — see the upstream advisory page)"
            elif [ "$ADV_PARSE_OK" = true ]; then
                ui_kv_ok "upstream" "live check ok — nothing beyond the shipped database"
            else
                # Uncounted by design (0.0.48b W3, #211 a F8): the caller
                # cannot judge this row (offline, blocked, python3 missing) —
                # a counted warn made every air-gapped/proxied host exit 2
                # forever, which is exactly the "green unattainable, cron
                # alert worthless" case the rule names. Real findings (new
                # advisories, the arm above) stay counted warns.
                ui_kv "upstream" "unknown — live check unavailable (offline, blocked, or python3 missing)"
            fi
        fi
    fi
}

# === Projects ==================================================================

# _st_ancestor_grants_x <dir>: does <dir> let the agent side traverse it?
# Looser than the grant-side check in fs-baseline.sh on purpose
# (report-only): other-x, group-x when the dir's group is the sharing
# group, or ANY named user/group ACL entry with x (the kit only ever
# writes group:<group> entries; a foreign named entry is almost
# certainly a manual traversal fix). Mask reduction is ignored — the
# warning would only be a false negative then.
# rc 2 = a probe failed (#594 class sweep: the #569 M2 sweep covered
# stat %a, but stat %A / %G — and getfacl — fold a dead probe into the
# counted "blocks traversal" warning in exactly the same way).
# _st_root_blocker turns rc 2 into an uncounted unknown row, never a
# counted verdict.
_st_ancestor_grants_x() {
    _stx_mode=$(stat -c %A "$1" 2>/dev/null) || return 2
    # other x: literal x or the sticky form t (/tmp); group x: literal x
    # or the setgid form s (the kit's own 2775 dirs).
    case "$_stx_mode" in
        ?????????x | ?????????t) return 0 ;;
    esac
    # #594 sweep completion: getfacl is a probe too — a dead ACL probe
    # must not fold into the counted blocker verdict (rc 1); it is
    # unknown (rc 2), same discipline as the stat arms. Exception (#621
    # a S1): a host WITHOUT getfacl (acl package lost post-install) must
    # not go audit-blind — the section degrades deliberately to stat-only
    # verdicts with one disclosed row instead.
    if command -v getfacl >/dev/null 2>&1; then
        _stx_acl=$(getfacl -p "$1" 2>/dev/null) || return 2
        printf '%s' "$_stx_acl" | grep -qE '^(user|group):[^:]+:..x' && return 0
    fi
    _stx_grp=$(stat -c %G "$1" 2>/dev/null) || return 2
    if [ "$_stx_grp" = "$OPENCODE_GROUP" ]; then
        case "$_stx_mode" in ??????x??? | ??????s???) return 0 ;; esac
    fi
    return 1
}

# _st_root_blocker <root>: echoes the first ancestor that blocks
# traversal to <root> (empty when the whole chain is passable).
_st_root_blocker() {
    _str_d=$(dirname "$1")
    while [ -n "$_str_d" ] && [ "$_str_d" != "/" ]; do
        _str_rc=0
        _st_ancestor_grants_x "$_str_d" || _str_rc=$?
        if [ "$_str_rc" -eq 2 ]; then
            # #594: a failed stat never becomes the counted blocker warning
            echo "unknown: $_str_d"
            return 0
        fi
        if [ "$_str_rc" -ne 0 ]; then
            echo "$_str_d"
            return 0
        fi
        # Fixed-point guard: a relative root would spin dirname on "."
        # forever (0.0.38 C13) — stop when dirname stops making progress.
        _str_next=$(dirname "$_str_d")
        [ "$_str_next" = "$_str_d" ] && break
        _str_d=$_str_next
    done
    return 0
}
status_section_projects() {
    # Count robustly (0.0.43a F8): `grep -c .` on an EMPTY file prints 0 AND
    # exits 1 — a bare `|| echo 0` appends a second 0 and the captured
    # "0<newline>0" breaks the header across lines. || true keeps the printed
    # 0; the default covers a missing file (grep prints nothing, exits 2).
    # '#'-lines are comments (#660 M6): they count neither as projects nor
    # as verdict rows below — the count matches what the reader processes.
    _st_pc=$(grep -cv -e '^$' -e '^#' "$PROJECTS_CONF" 2>/dev/null || true)
    : "${_st_pc:=0}"
    ui_section "Projects ($_st_pc)"

    if [ -f "$PROJECTS_CONF" ] && [ -s "$PROJECTS_CONF" ]; then
        # (#621 a S1): a missing getfacl degrades the audit deliberately
        # to stat-only verdicts — one disclosed uncounted row, never silence.
        command -v getfacl >/dev/null 2>&1 ||
            ui_kv "ACL probe" "unavailable (getfacl missing) — traversal verdicts are stat-only"
        while IFS= read -r root; do
            [ -z "$root" ] && continue
            # Comment line (#660 M6, the deploy-lib reader idiom): a
            # hand-annotated conf is not an error — the old reader fed
            # "# note" to [ -d ] below and counted a false-red "directory
            # missing" row (exit 1 over an annotation). Writers emit bare
            # paths only; comments are a reader-side affordance.
            case "$root" in '#'*) continue ;; esac
            # Render strip (issue #1012 a A8, the #846 idiom): the
            # conf-derived root prints stripped in every verdict row; the
            # raw value stays the [ -L ]/[ -d ]/stat/blocker operand.
            _st_rootshow="$(printf '%s' "$root" | tr -d '\000-\037\177')"
            # Symlinked root (review a X4, issue #245): a link's mode is
            # always 777, so the setgid check below would fire for EVERY
            # link entry and recommend a refresh that now skips links with
            # a warning — an advice loop with no exit. Name the cause.
            # Before [ -d ] so a dangling link reports as a symlink (S3).
            if [ -L "$root" ]; then
                ui_atten "$_st_rootshow" "symlinked root — register the target directory instead"
                continue
            fi
            [ -d "$root" ] || {
                ui_miss "$_st_rootshow" "directory missing"
                continue
            }
            # setgid on the root is what keeps new files in the sharing group
            root_mode=$(stat -c %a "$root" 2>/dev/null || echo "?")
            if [ "$root_mode" = "?" ]; then
                ui_atten "$_st_rootshow" "mode unreadable (stat failed) — run config.sh refresh"
            elif [ $((0${root_mode} & 02000)) -ne 0 ]; then
                ui_have "$_st_rootshow" "setgid ($root_mode) + ACLs"
            else
                ui_atten "$_st_rootshow" "missing setgid bit — run config.sh refresh"
            fi
            # Ancestor traversal: the baseline fixes the root DOWN, but a
            # blocked ancestor (0750 developer home) keeps the agent from
            # reaching the root at all (EACCES; ddev then claims "a project
            # cannot be created in the DDEV source code").
            _st_block=$(_st_root_blocker "$root")
            case "$_st_block" in
                unknown:*)
                    # #594: uncounted unknown, never the counted
                    # "blocks traversal" warning over a probe that died.
                    # (#621 a M2) rc 2 fires from stat AND ACL probes —
                    # the row names the class, not one tool.
                    ui_kv "$_st_rootshow" "traversal unknown — an ancestor probe failed (stat or ACL)"
                    ;;
                "")
                    ;;
                *)
                    ui_atten "$_st_rootshow" "unreachable for $OPENCODE_USER — $_st_block blocks traversal""\
 (fix: sudo opk config refresh)"
                    ;;
            esac
        done <"$PROJECTS_CONF"
    else
        ui_atten "(none configured)" "run config.sh projects add <path>"
    fi
}

# === Container backend ===========================================================

status_section_backend() {
    ui_section "Container backend"

    case "${CONTAINER_BACKEND:-}" in
        docker-rootless)
            ui_kv_ok "backend" "docker-rootless"
            sock="${OPENCODE_DOCKER_HOST:-}"
            sockpath="$sock"
            case "$sockpath" in unix://*) sockpath="${sockpath#unix://}" ;; esac
            # Render strip (issue #992 U5, the #846 idiom): the conf-derived
            # socket value prints stripped in every verdict row; the raw
            # value stays the [ -S ]/sudo probe operand below.
            _st_sock_show="$(printf '%s' "$sock" | tr -d '\000-\037\177')"
            # The opencode user's runtime dir (/run/user/<uid>) is mode 700
            # opencode:opencode, so a non-root status.sh caller cannot stat the
            # socket inside it. Direct stat first; then sudo -n (non-interactive
            # — status.sh must never prompt for a password); when both fail but
            # the runtime dir exists and is NOT traversable by the caller, the
            # state is UNKNOWN, not broken (same wording pattern as the mkcert
            # CA check below — a red "NOT reachable" made users think the
            # daemon was down). A traversable dir without a socket stays red.
            if [ -n "$sock" ]; then
                if [ -S "$sockpath" ] 2>/dev/null || sudo -n test -S "$sockpath" 2>/dev/null; then
                    ui_kv_ok "socket" "reachable — $_st_sock_show"
                elif [ -d "$(dirname "$sockpath")" ] && [ ! -x "$(dirname "$sockpath")" ]; then
                    ui_kv "socket" "unknown — needs root to check (run: sudo opk status)"
                else
                    ui_kv_bad "socket" "NOT reachable — $_st_sock_show"
                fi
            else
                ui_kv_warn "socket" "not configured"
            fi
            # linger is best-effort: loginctl may need auth, ignore errors.
            if command -v loginctl >/dev/null 2>&1; then
                linger=$(loginctl show-user "$OPENCODE_USER" 2>/dev/null | sed -n 's/^Linger=//p')
                [ -n "$linger" ] && ui_kv "linger" "$linger"
            fi
            ;;
        podman-rootless)
            ui_kv_ok "backend" "podman-rootless"
            sock="${OPENCODE_PODMAN_SOCKET:-}"
            if [ -n "$sock" ]; then
                # Optional podman docker-CLI-compat socket (see docker-rootless
                # branch for the probe rationale).
                sockpath="$sock"
                case "$sockpath" in unix://*) sockpath="${sockpath#unix://}" ;; esac
                # Render strip (issue #992 U5, the #846 idiom): the conf-derived
                # socket value prints stripped in every verdict row; the raw
                # value stays the [ -S ]/sudo probe operand below.
                _st_sock_show="$(printf '%s' "$sock" | tr -d '\000-\037\177')"
                if [ -S "$sockpath" ] 2>/dev/null || sudo -n test -S "$sockpath" 2>/dev/null; then
                    ui_kv_ok "socket" "reachable — $_st_sock_show"
                elif [ -d "$(dirname "$sockpath")" ] && [ ! -x "$(dirname "$sockpath")" ]; then
                    ui_kv "socket" "unknown — needs root to check (run: sudo opk status)"
                else
                    ui_kv_bad "socket" "NOT reachable — $_st_sock_show"
                fi
            elif command -v podman >/dev/null 2>&1; then
                # Daemonless podman-CLI path (no socket needed, §9.8).
                pver=$(podman --version 2>/dev/null | sed -n 's/.*version \([0-9][0-9.]*\).*/\1/p' | head -1)
                ui_kv_ok "podman CLI" "installed${pver:+  ($pver)}"
            else
                ui_kv_bad "podman CLI" "NOT installed"
            fi
            ;;
        *)
            # Render strip (issue #992 U5, the #846 idiom): the conf-derived
            # backend value prints stripped; the empty arm keeps the
            # "none" naming (the bare ${VAR:-none} semantics).
            _st_backend_show="$(printf '%s' "${CONTAINER_BACKEND:-}" | tr -d '\000-\037\177')"
            ui_kv_bad "backend" "unknown ('${_st_backend_show:-none}')"
            ui_detail "re-run install.sh with a rootless backend:"
            ui_detail "sudo bash files/install.sh --container-backend docker-rootless|podman-rootless"
            ;;
    esac
}

# === ddev runtime ================================================================

status_section_ddev() {
    ui_section "ddev runtime (as user $OPENCODE_USER)"
    _st_ddev_basic
    _st_ddev_share_scan
    _st_ddev_router_ports
    _st_ddev_mkcert_ca
    _st_ddev_db_dumps
    _st_ddev_version
    _st_ddev_win_hosts
}
_st_ddev_basic() {
    if [ -d "/home/$OPENCODE_USER/.ddev" ]; then
        ui_kv_ok "ddev home" "present — /home/$OPENCODE_USER/.ddev"
    else
        ui_kv_warn "ddev home" "missing — created by install.sh / update.sh"
    fi
    # ddev always runs as the opencode user: the sudoers helper + the shell
    # function hooked into the default user's rc files.
    if [ -x "$LIBDIR/bin/ddev-as-opencode" ]; then
        ui_kv_ok "helper" "deployed — $LIBDIR/bin/ddev-as-opencode"
    else
        ui_kv_warn "helper" "missing — run 'sudo opk update' to deploy"
    fi
    # ddev() hook row (issue #192): the developer home comes from getent —
    # a hardcoded /home/$DEFAULT_USER missed relocated homes and, on the
    # root-shell installs the installer now refuses, looked in /home/root
    # (never exists): the row degraded to a permanent "not hooked — run opk
    # update" warning that opk update could not heal. A uid-0 developer is
    # reported as the install defect it is, with the reinstall fix.
    # -r joins -f (round a D1): a mode-000 lib passed existence and the
    # row asserted green "active" over a hook that dies at source on
    # every login -- the join routes the unreadable case into the
    # counted fallback row below.
    if [ -n "$DEFAULT_USER" ] && [ -f "$LIBDIR/sh/ddev-terminal.sh" ] &&
        [ -r "$LIBDIR/sh/ddev-terminal.sh" ]; then
        _st_dev_uid="$(id -u "$DEFAULT_USER" 2>/dev/null || echo 1)"
        # Health gate BEFORE the by-name exec (issue #1205, the #1120
        # family shape): only an absolute executable getent first-hit
        # resolves the home — a planted or broken getent never executes
        # and the empty home takes the counted unres row below (#1047).
        _st_ge_bin="$(command -v getent 2>/dev/null || true)"
        _st_ge_ok=0
        case "$_st_ge_bin" in
            /*) [ -x "$_st_ge_bin" ] && _st_ge_ok=1 ;;
        esac
        _st_home=""
        if [ "$_st_ge_ok" -eq 1 ]; then
            _st_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
        fi
        # F21 class (the Sharing row's strip twin in this section): the
        # conf-derived developer name and its resolved home print
        # stripped; the raw operands (id/getent/grep and the [ -d ]
        # probe below) stay raw wherever they sit.
        _st_du_show="$(printf '%s' "$DEFAULT_USER" | tr -d '\000-\037\177')"
        _st_dh_show="$(printf '%s' "$_st_home" | tr -d '\000-\037\177')"
        if [ -z "$_st_home" ]; then
            # REQUIRED (issue #1047): no /home/<name> guess — the probe
            # below would read a guessed directory and render a wrong
            # "not hooked" verdict; the row degrades counted instead
            # (same shape as the missing-lib row below).
            ui_kv_warn "ddev() hook" "not checked — home of '$_st_du_show' unresolvable""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
        elif [ "$_st_dev_uid" = "0" ]; then
            ui_kv_warn "ddev() hook" "install broken — developer '$_st_du_show' has uid 0"
            ui_detail "the install ran from a root shell; reinstall from your"
            ui_detail "normal user — opk update cannot fix this"
        else
            hooked=""
            for cf in "$_st_home/.bashrc" "$_st_home/.zshrc" "$_st_home/.profile"; do
                # Line-anchored probe (#893 WO-A): matches the kit hook line,
                # never a comment mentioning the path — the report must not
                # call a comment-only rc "active".
                [ -f "$cf" ] && grep -q \
                    '^[[:space:]]*\[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh \]' \
                    "$cf" 2>/dev/null &&
                    hooked="$cf" && break
            done
            if [ -n "$hooked" ]; then
                _st_hooked_show="$(printf '%s' "$hooked" | tr -d '\000-\037\177')"
                ui_kv_ok "ddev() hook" "active — $_st_hooked_show"
            elif [ -d "$_st_home" ]; then
                ui_kv_warn "ddev() hook" "not hooked — run 'sudo opk update'"
            else
                ui_kv_warn "ddev() hook" "cannot check — home '$_st_dh_show' of '$_st_du_show' missing"
                ui_detail "if '$_st_du_show' is not your user, the install is broken — reinstall it"
            fi
        fi
    elif [ -n "$DEFAULT_USER" ]; then
        # Issue #165: the terminal-hook lib ships with the kit — a stamped
        # developer plus a missing lib is a damaged tree (broken kit), not an
        # unconfigured feature. Counted warn, never a silently skipped row;
        # the guard stays compound so an unstamped install stays row-free.
        ui_kv_warn "ddev() hook" "not checked — kit file sh/ddev-terminal.sh missing or unreadable (fix: sudo opk update)"
    fi
    # Dev-owned mode (internal/records/ddev-dev-owned-projects.md): on = the kit
    # writes disable_settings_management: true into projects' .ddev/config.yaml
    # and keeps settings dirs + project root developer-owned; off = ddev
    # manages settings (handover model). install.conf is world-readable.
    _dv_stamp=$(sed -n 's/^DDEV_DEV_OWNED=//p' "$INSTALL_CONF" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" | tr 'A-Z' 'a-z')
    # Case-normalized set mirrors ddev_devowned_enabled (issue #823 D2):
    # two readers of one stamp key must never disagree (the #790 a A1
    # class). The on arm carries the enabled spellings; the catch-all
    # arm renders the mode's effective truth for EVERYTHING else
    # (unrecognized spellings read OFF in the lib — #844 a M3), so
    # report and mode agree for every value, not only inside the arm
    # sets.
    case "${_dv_stamp:-}" in
        true | 1 | yes | on)
            ui_kv_ok "ddev settings" "dev-owned — kit writes disable_settings_management (permanent 2775/664)"
            ;;
        *)
            ui_kv "ddev settings" "ddev-managed — handover model (config.sh ddev-settings on to switch)"
            ;;
    esac
}
_st_ddev_share_scan() {
    # Group-write gaps in .ddev trees (issue #94's edge case, issue #149
    # finding 2): ddev's hardcoded 0755/0644 modes cap the ACL mask below
    # g+w, and runs from AGENT sessions get none of the ddev() hook's
    # automatic heals — the developer then fails `git pull` on .ddev/ content
    # with "permission denied". Report-only detection per registered root,
    # same prune rules as the handover scan (vendor/, node_modules/,
    # testdata/ and .git/ trees are fixtures/dense, never projects).
    # 0.0.46a F4: resolve the detection lib like ui.sh/git-check.sh above,
    # but CHECKOUT-FIRST — a checkout status.sh must render its own
    # detection even when the deployed kit is older and its lib still
    # lacks ddev_reshare_needed (deployed-first would leave that case
    # swallowed by the `|| continue` below); deployed mode resolves to the
    # identical file anyway. Rides the entry's ST_CALL_DIR anchor
    # (#405, review a A1/C1) — same stdin-run discipline as ui.sh and
    # update-check.sh above.
    _st_dhl="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/ddev-handover.sh"
    [ -f "$_st_dhl" ] && [ -r "$_st_dhl" ] || _st_dhl="$LIBDIR/sh/ddev-handover.sh"
    # -r joins -f on the lib leg (#946, the resolver class): the raw
    # dash death would kill the whole scan mid-section.
    if [ -f "$_st_dhl" ] && [ -r "$_st_dhl" ] &&
        [ "$(id -u)" != "$(id -u "$OPENCODE_USER" 2>/dev/null || echo 1)" ]; then
        # shellcheck disable=SC1090  # checkout or deployed lib, resolved above
        . "$_st_dhl"
        # Truncation gate (#456, the db-dump gate's pattern): a
        # present-but-truncated ddev-handover.sh would rc-127 the probe
        # under every project — each `|| continue` swallows the failure
        # and the whole scan vanishes behind a green summary. One
        # counted warn row instead (#165 class).
        if ! command -v ddev_reshare_needed >/dev/null 2>&1; then
            ui_kv_warn "ddev share" "not checked — kit file sh/ddev-handover.sh outdated (fix: sudo opk update)"
        elif [ -f "$PROJECTS_CONF" ] && [ -s "$PROJECTS_CONF" ]; then
            # _drn_note is ddev_reshare_needed's out-param (the skip
            # cause on its rc-2 verdict, reset at every call) — the
            # initialization documents the cross-file contract for the
            # set -u reader (the _ghc_pt_out idiom).
            _drn_note=""
            while IFS= read -r _st_root; do
                [ -z "$_st_root" ] && continue
                case "$_st_root" in '#'*) continue ;; esac
                [ -d "$_st_root" ] || continue
                # Findings print in the MAIN shell (issue #158): ui_kv_warn
                # inside a `find | while` pipeline would bump the summary's
                # severity counter inside the pipe's subshell, and the tally
                # would silently lose it. The find output goes to a temp
                # file; the reporting loop reads it via redirect.
                # 0.0.48b W2: mktemp failure skips the scan LOUDLY — the old
                # /dev/null fallback died silently (tally saw nothing, the
                # verdict could be "All green" over a dead scan) and its
                # cleanup rm -f'd the device node when root ran it.
                _st_share_list=$(mktemp) || _st_share_list=""
                # Render strip (#870 a A6): the conf-line root prints
                # stripped (skip row, scan label); the find operand
                # below stays raw.
                _st_rootshow="$(printf '%s\n' "$_st_root" | tr -d '\000-\037\177')"
                if [ -z "$_st_share_list" ]; then
                    ui_kv_warn "ddev share" "scan skipped for $_st_rootshow — mktemp failed (check TMPDIR / /tmp)"
                    continue
                fi
                # Live progress (issue #210): on a terminal the scan helper
                # streams a found-count + elapsed line while the walk runs —
                # minutes on a WSL host with many projects and a cold cache;
                # piped runs stay byte-identical to a bare find.
                _st_ddev_scan "ddev share: scanning $_st_rootshow" "$_st_root" "$_st_share_list"
                while IFS= read -r _st_d; do
                    # Render strip (#846 sweep): the scanned project dir
                    # name is agent-influenced — the rows print the
                    # tr-stripped form, the operand above stays raw.
                    _st_dkey=$(printf '%s\n' "$(dirname "$_st_d")/.ddev" | tr -d '\000-\037\177')
                    # Tri-state contract: 0 = drift (row below), 1 =
                    # no drift (walk ran clean, or the entry guards
                    # refused — no row), 2 = skipped — the cause
                    # rides $_drn_note and renders as a COUNTED warn
                    # row: a scan that could not run must not vanish
                    # behind a green summary (the #165 class — the
                    # mktemp skip above counts the same way).
                    _st_drn_rc=0
                    ddev_reshare_needed "$_st_d" "$OPENCODE_USER" || _st_drn_rc=$?
                    case "$_st_drn_rc" in
                        0)
                            ui_kv_warn "ddev share" "$_st_dkey: group-write missing (a ddev run without the following heal)"
                            ui_detail "fix: any ddev command in this project (your hook heals), or:"
                            # Short form since issue #159 — the dispatcher's ensure-shared
                            # subcommand wraps the sudo -u ddev-as-opencode heal. The
                            # path part stays the "<project>/.ddev" PLACEHOLDER, never
                            # the interpolated $_st_dkey (#942 — the #824/#925 D4
                            # placeholder rule): the scan-derived name is only
                            # control-byte-stripped, so a planted quote/backtick/$
                            # byte survives the strip and breaks the printed quotes —
                            # and the pasted ensure-shared command does the sudo hop
                            # itself. The actual path is on the warn row above.
                            ui_detail "      opk ensure-shared \"<project>/.ddev\""
                            ;;
                        2)
                            ui_kv_warn "ddev share" "$_st_dkey: $_drn_note"
                            ;;
                    esac
                done <"$_st_share_list"
                rm -f "$_st_share_list" || true
            done <"$PROJECTS_CONF"
        fi
    elif [ "$(id -u)" != "$(id -u "$OPENCODE_USER" 2>/dev/null || echo 1)" ]; then
        # Issue #165 (#199 a W1): same broken-kit class as the other lib
        # guards. Checkout-first covers version skew for checkout runs, but a
        # deployed run resolves both candidates to the same path — a
        # non-agent-uid run (developer or root via sudo, the row's two
        # realistic callers) with the detection lib gone is a damaged tree
        # and the resharde scan must not vanish silently behind its guard.
        # The guard stays compound so agent-uid runs stay row-free.
        ui_kv_warn "ddev share" "not checked — kit file sh/ddev-handover.sh missing or unreadable (fix: sudo opk update)"
    fi
}
_st_ddev_router_ports() {
    # Router-port readiness: rootless ddev-router cannot bind 80/443 unless
    # ip_unprivileged_port_start <= 80. Shows the HOST value (the docker-rootless
    # daemon netns inherits it at start; the daemon may need a restart if it
    # started before the sysctl was applied).
    port_start=$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || echo "?")
    if [ "$port_start" = "?" ]; then
        # Uncounted unknown (0.0.48b W3, #211 a F25): an unreadable sysctl
        # used to land in the else-arm as a counted ui_kv_bad "(? > 80)" —
        # a false alarm the caller cannot act on.
        ui_kv "router ports" "unknown — cannot read ip_unprivileged_port_start"
    elif [ "${port_start:-1024}" -le 80 ] 2>/dev/null; then
        ui_kv_ok "router ports" "ready (ip_unprivileged_port_start=$port_start)"
    else
        ui_kv_bad "router ports" "NOT ready (ip_unprivileged_port_start=$port_start > 80)"
        ui_detail "ddev-router cannot bind 80/443 — fix: sudo sysctl -w net.ipv4.ip_unprivileged_port_start=80"
    fi
}
_st_ddev_mkcert_ca() {
    # mkcert CAROOT readiness for the opencode user (ddev HTTPS).
    ca="/home/$OPENCODE_USER/.local/share/mkcert/rootCA.pem"
    if [ -f "$ca" ]; then
        ui_kv_ok "mkcert CA" "present — $ca"
        # Mismatch check (report-only): if a Windows mkcert CA exists but the
        # opencode CAROOT holds a DIFFERENT CA, Windows browsers trust the
        # Windows one and ddev's certs show as "not secure". Happens when the
        # CA was reused from the wrong source (e.g. a second WSL distro).
        win_ca=""
        if [ -d /mnt/c/Users ]; then
            for wca in /mnt/c/Users/*/AppData/Local/mkcert/rootCA.pem; do
                [ -f "$wca" ] && {
                    win_ca="$wca"
                    break
                }
            done
        fi
        if [ -n "$win_ca" ]; then
            oc_fp=$(openssl x509 -in "$ca" -noout -fingerprint -sha256 2>/dev/null || true)
            win_fp=$(openssl x509 -in "$win_ca" -noout -fingerprint -sha256 2>/dev/null || true)
            if [ -n "$oc_fp" ] && [ -n "$win_fp" ] && [ "$oc_fp" != "$win_fp" ]; then
                ui_kv_bad "mkcert CA" "MISMATCH — opencode CA != Windows CA ($win_ca)"
                ui_detail "Windows browsers will show ddev sites as not-secure."
                ui_detail "fix: copy the Windows CA (rootCA.pem + rootCA-key.pem) to"
                ui_detail "$ca's directory, then remove ~/.ddev/traefik/certs/* and 'ddev restart'"
            fi
        fi
    else
        # The CA lives under opencode-only dirs (typically 700) — a non-root
        # caller cannot stat the file, so "missing" may just mean "unchecked".
        # Only root can genuinely confirm absence.
        if [ "$(id -u)" -ne 0 ] && [ -d "/home/$OPENCODE_USER" ]; then
            # 0.0.48b W3: same rule as the socket/version unknowns — an
            # unprivileged caller cannot judge this, so it must not count.
            ui_kv "mkcert CA" "unknown — needs root to check (run: sudo opk status)"
        else
            # 0.0.48b W3: "optional" in the text means exactly that — ddev
            # HTTPS only; not a finding for the verdict.
            ui_kv "mkcert CA" "missing (optional — ddev HTTPS will need a trusted CA)"
        fi
    fi
}

# _st_dbdump_gap lifted from inside the DEFAULT_USER guard to top level
# (issue #346 wave 1): its definition is side-effect-free, it becomes
# directly pinnable, and the guard in _st_ddev_db_dumps still controls
# every call.
_st_dbdump_gap() {
    _stg_user="$1"
    while IFS= read -r _stg_root; do
        [ -n "$_stg_root" ] || continue
        set -- "$@" "$_stg_root"
    done
    [ "$#" -gt 1 ] || return 0
    shift # drop _stg_user; "$@" now holds the roots
    if _mig_gap=$(DDEV_MIG_BACKUP_ROOT="$_mig_root" ddev_migrate_gap "$_stg_user" "$@"); then
        _mig_have=${_mig_gap%% *}
        _mig_rest=${_mig_gap#* }
        _mig_now=${_mig_rest%% *}
        ui_kv_warn "db dumps" "INCOMPLETE — registry lists $_mig_now project(s), only $_mig_have dump(s) recorded"
        ui_detail "missing databases stay in the old daemon — bridge them (docs/troubleshooting.md,"
        ui_detail "'My databases are gone after the install'); check:"
        ui_detail "  $LIBDIR/bin/ddev-migrate registry $_stg_user <configured-root>"
    elif [ -n "$_mig_dir" ] && [ -L "$_mig_dir/manifest.conf" ]; then
        # Planted manifest.conf SYMLINK, dangling or not (issue #1130, the
        # last open gate site of the #1128 manifest census): the count site
        # above classifies regular-only (find -type f) and the gap probe
        # answers "no manifest" the same way, while this arm's old [ ! -f ]
        # gate FOLLOWED the link to its regular target — the status page
        # stayed silent and the operator hit the export's loud REFUSED
        # stall with no explanation. A manifest position carrying a LINK is
        # tampering at this layer (the export's seed gate refuses exactly
        # that shape, ddev-migrate.sh's -e || -L disjunction), so the row
        # renders without a registry gate (unlike the NONE arm below — the
        # section's own reachability gates still apply): the oddity is the
        # finding, and bad severity (the export cannot run over it).
        ui_kv_bad "db dumps" "TAMPERED — manifest.conf is a symlink (${_mig_dir##*/})"
        ui_detail "the export refuses to run over a planted manifest link (tampering?);"
        ui_detail "inspect the link, remove it or restore the real manifest, then re-export:"
        ui_detail "  sudo $LIBDIR/bin/ddev-migrate export $_stg_user <configured-root>"
    elif [ -z "$_mig_dir" ] || [ ! -f "$_mig_dir/manifest.conf" ]; then
        # no manifest at all: warn only when the registry HAS projects
        # (link states never reach this arm — the TAMPERED arm above
        # preempts them; keep it that way, #1130)
        # REQUIRED (issue #1047): the home capture is separate from the
        # count — an unresolvable home degrades into its own counted row
        # instead of a silent no-registry read (the old nested
        # substitution swallowed the refusal into "/.ddev", hiding
        # exactly the "export never ran" state this arm surfaces).
        _mig_home="$(ddev_migrate_home "$_stg_user")" || {
            _mig_u_show="$(printf '%s' "$_stg_user" | tr -d '\000-\037\177')"
            ui_kv_warn "db dumps" "not checked — home of '$_mig_u_show' unresolvable""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
            return 0
        }
        _mig_reg=$(ddev_migrate_projects "$_mig_home/.ddev" "$@" 2>/dev/null |
            grep -c . || true)
        _mig_reg=${_mig_reg:-0}
        if [ "$_mig_reg" -gt 0 ]; then
            ui_kv_warn "db dumps" "NONE — but the ddev registry lists $_mig_reg project(s)"
            ui_detail "the install-time export did not run or found nothing; bridge manually:"
            ui_detail "  sudo $LIBDIR/bin/ddev-migrate export $_stg_user <configured-root>"
        fi
    elif ! ddev_migrate_home "$_stg_user" >/dev/null 2>&1; then
        # REQUIRED residual (round a A3, issue #1153): the gap call above
        # also fails when the home is unresolvable and the manifest is
        # present and regular — the pre-#1153 world read that state as
        # "no gap" and rendered nothing. The counted row is the verdict;
        # the resolver's raw stderr echo (UI_SILENT-gated) stays the
        # named cause. TAMPERED and no-manifest keep preempting (#1130),
        # and a resolvable-home genuine no-gap stays row-free.
        _mig_u_show="$(printf '%s' "$_stg_user" | tr -d '\000-\037\177')"
        ui_kv_warn "db dumps" "not checked — home of '$_mig_u_show' unresolvable""\
 (getent missing/broken or no passwd entry; fix: install the getent provider)"
    fi
}
_st_ddev_db_dumps() {
    # Migration dumps (issue #15): databases exported from the developer's
    # daemon at install time wait here until they are imported into the
    # opencode daemon. Read-only listing — importing is the user's call.
    _mig_root="/var/backups/opencode-permissions-kit"
    _mig_dir=$(ls -1d "$_mig_root"/ddev-migration-* 2>/dev/null | sort | tail -1 || true)
    # Only a REGULAR manifest is classified and counted (find -type f,
    # the ddev-migrate family shape — ddev-migrate.sh:237-240 documents
    # the class): the old [ -f ] gate FOLLOWED links — the finalized
    # dump dir is agent-owned 750, so a planted manifest.conf symlink
    # made root's count grep read the target, a line-count oracle
    # (#1128 a S-2). A FIFO/socket/directory never matches either and
    # counts as no manifest, as before — and a dump-DIR name swapped
    # for a symlink renders no row too (find -P does not descend a
    # symlinked start point; #1128 b C6). The count grep is bounded
    # (timeout 5) like the family's reads: the classify window is
    # agent-swappable (agent-owned dir) — a swap-in FIFO would hang
    # the bare grep's open, and a swap-in symlink-to-regular re-opens
    # the count oracle INSIDE the window (bounded 5s, count-only —
    # the accepted family residual, documented at the import reader
    # ddev-migrate.sh:1094-1103; #1128 b C5).
    _mig_manifest=""
    if [ -n "$_mig_dir" ]; then
        _mig_manifest=$(find "$_mig_dir" -maxdepth 1 -type f -name manifest.conf -print -quit 2>/dev/null)
    fi
    if [ -n "$_mig_manifest" ]; then
        _mig_ok=$(timeout 5 grep -c '^OK|' "$_mig_manifest" 2>/dev/null || true)
        _mig_ok=${_mig_ok:-0}
        if [ "$_mig_ok" -gt 0 ]; then
            _mig_imported=0
            if [ -d "/home/$OPENCODE_USER/.ddev" ]; then
                # ddev >= 1.23 registers into project_list.yaml, older into
                # the project_info: block of global_config.yaml — either
                # means the opencode side already has projects.
                if [ -f "/home/$OPENCODE_USER/.ddev/project_list.yaml" ] &&
                    grep -q 'approot:' "/home/$OPENCODE_USER/.ddev/project_list.yaml" 2>/dev/null; then
                    _mig_imported=1
                else
                    _mig_imported=$(grep -c '^project_info:' \
                        "/home/$OPENCODE_USER/.ddev/global_config.yaml" 2>/dev/null || true)
                    _mig_imported=${_mig_imported:-0}
                fi
            fi
            if [ "$_mig_imported" -gt 0 ]; then
                ui_kv_ok "db dumps" "$_mig_ok dump(s) — ${_mig_dir##*/}"
                ui_detail "if some databases are missing in the opencode projects, import manually:"
                ui_detail "  sudo $LIBDIR/bin/ddev-migrate import"
            else
                ui_kv_warn "db dumps" "$_mig_ok dump(s) waiting for import — ${_mig_dir##*/}"
                ui_detail "import all: sudo $LIBDIR/bin/ddev-migrate import  (first start pulls images)"
                ui_detail "or per project: ddev start <name> && ddev import-db <name> --file=<dump>.sql.gz"
            fi
        fi
    fi
    # Partial-export detector (production finding: 1 of 12 databases
    # exported, every retry silently skipped). Compares the dev user's
    # CURRENT registry under the configured roots against the newest
    # manifest — warns when databases are still missing, with or without a
    # manifest. Needs the lib's parser (checkout or deployed vintage);
    # silently skipped when the registry is unreadable for the caller.
    # Checkout-first resolution (#936, the 0.0.46a F4 discipline the
    # share-scan sibling above follows): a checkout status.sh must render
    # its own detection even when the deployed kit is older and its lib
    # still lacks the gap probe -- deployed-first would fire the false
    # "outdated (fix: sudo opk update)" row even though the checkout copy
    # is current (and opk update pulls from KIT_CHANNEL, not the
    # checkout). Deployed mode resolves to the identical file anyway.
    # Rides the entry's ST_CALL_DIR anchor (#405, review a A1/C1).
    # -r joins -f (#946, the resolver class -- the ddev-handover shape):
    # the raw dash death would kill the section mid-report.
    _st_dml="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/ddev-migrate.sh"
    [ -f "$_st_dml" ] && [ -r "$_st_dml" ] || _st_dml="$LIBDIR/sh/ddev-migrate.sh"
    if [ -n "$DEFAULT_USER" ] && [ -f "$_st_dml" ] &&
        [ -r "$_st_dml" ]; then
        # shellcheck disable=SC1090  # checkout or deployed lib, resolved above
        . "$_st_dml"
        # Truncation gate (#456, the git_status_row pattern above): a
        # PRESENT-but-truncated ddev-migrate.sh would rc-127 the gap
        # probe silently — the row and its severity counter vanish
        # behind a green summary. A counted warn row instead, exactly
        # like the missing-file arm below (#165 class). latest_dir
        # rides the probe set too (#461 a S5): it is defined at :651,
        # ~500 lines AFTER its caller gap (:157) — truncation anywhere
        # in that window keeps the trio and kills the callee. registry
        # (:82) and under_roots (:92) sit before every caller and are
        # unreachable by tail truncation while their callers survive.
        if command -v ddev_migrate_gap >/dev/null 2>&1 &&
            command -v ddev_migrate_projects >/dev/null 2>&1 &&
            command -v ddev_migrate_home >/dev/null 2>&1 &&
            command -v ddev_migrate_latest_dir >/dev/null 2>&1; then
            # Roots ride positional parameters, one per line from projects.conf
            # (0.0.44a V18): the old `tr '\n' ' '` + unquoted call word-split a
            # spaced root (hand-edited conf) into bogus "roots" and spurious
            # INCOMPLETE/NONE diagnostics. ddev_migrate_gap/ddev_migrate_projects
            # take roots one-per-argument; the function keeps the script's own
            # "$@" intact and skips empty lines.
            if [ -f "$PROJECTS_CONF" ]; then
                # Redirect, not a pipe (issue #158): _st_dbdump_gap's ui_kv_warn
                # rows must run in the MAIN shell so the summary's severity
                # counters see them — a `grep | _st_dbdump_gap` pipeline would
                # count inside the pipe's subshell and lose the tally.
                # 0.0.48b W2: same fail-loud rule as the share scan — never a
                # /dev/null fallback for a failed mktemp.
                _st_gap_roots=$(mktemp) || _st_gap_roots=""
                if [ -z "$_st_gap_roots" ]; then
                    ui_kv_warn "db dumps" "gap scan skipped — mktemp failed (check TMPDIR / /tmp)"
                else
                    # '#'-lines stay out of the root argv too (#660 M6):
                    # a comment is not an operand
                    grep -v -e '^[[:space:]]*$' -e '^#' "$PROJECTS_CONF" 2>/dev/null >"$_st_gap_roots" || true
                    _st_dbdump_gap "$DEFAULT_USER" <"$_st_gap_roots" || true
                    rm -f "$_st_gap_roots" || true
                fi
            fi
        else
            ui_kv_warn "db dumps" "not checked — kit file sh/ddev-migrate.sh outdated (fix: sudo opk update)"
        fi
    elif [ -n "$DEFAULT_USER" ]; then
        # Issue #165: same broken-kit class as the other lib guards — the
        # migration-gap check must not vanish silently behind its guard; a
        # stamped developer plus a missing lib is a damaged tree. The row
        # stays away for unstamped installs (guard stays compound).
        ui_kv_warn "db dumps" "not checked — kit file sh/ddev-migrate.sh missing or unreadable (fix: sudo opk update)"
    fi
}
_st_ddev_version() {
    # Live ddev version (issues #56, #72): DDEV_VERSION from install.conf is
    # an install-time stamp and goes stale the moment the developer upgrades
    # ddev — `sudo opk status` kept showing the old version while the
    # terminal's `ddev --version` already answered with the new one. Probe
    # the real binary instead, in two tiers:
    #   1. the binary resolved the SAME way bin/ddev-as-opencode does (PATH,
    #      then the two standard locations), run as the current user —
    #      covers plain `opk status` and checkout runs. Probed from / (pr-309
    #      a M1+S1+Q1): version output never depends on the cwd, but
    #      through ddev 1.25.5 ddev's command walk chmodded
    #      .ddev/commands/** on every in-project non-root invocation
    #      (issue #279; ddev 1.25.6 keeps group-write — the neutral cwd
    #      stays cheap defense) — with the caller's cwd, a plain
    #      `opk status` run from a project directory re-broke the tree it
    #      had just scanned.
    #   2. ddev >= 1.25.4 refuses root outright ("DDEV is not designed to be
    #      run with root privileges", exit 1 before printing anything), so
    #      under `sudo opk status` tier 1 is silent even though the binary
    #      exists. Ask the kit's own helper instead: it runs ddev exactly
    #      the way the kit does (as the opencode user, HOME/DOCKER_HOST
    #      re-set) — the most truthful version there is. sudo -n never
    #      prompts: root needs no password, the developer hits the kit's
    #      NOPASSWD sudoers rule, anyone else fails fast into the fallback.
    # The stamp stays the fallback for hosts where no binary answers at all.
    _st_bin=""
    for _st_cand in "$(command -v ddev 2>/dev/null || true)" /usr/local/bin/ddev /usr/bin/ddev; do
        # Absolute-value gate (issue #1205, the #1120 family shape):
        # only an absolute candidate feeds the probes — a relative
        # command -v hit would classify against this process's CWD.
        case "$_st_cand" in
            /*) [ -x "$_st_cand" ] && {
                _st_bin="$_st_cand"
                break
            } ;;
        esac
    done
    _st_ver=""
    if [ -n "$_st_bin" ]; then
        _st_ver=$( (cd / && "$_st_bin" --version) 2>/dev/null |
            grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//')
    fi
    _st_helper="${LIBDIR:-/usr/local/lib/opencode-permissions-kit}/bin/ddev-as-opencode"
    if [ -z "$_st_ver" ] && [ -x "$_st_helper" ] && command -v sudo >/dev/null 2>&1; then
        _st_ver=$(sudo -n -u "${OPENCODE_USER:-opencode}" "$_st_helper" --version 2>/dev/null |
            grep -m1 -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -1 | sed 's/^v//')
    fi
    if [ -n "$_st_ver" ]; then
        ddev_low=$(awk -v v="$_st_ver" 'BEGIN{split(v,a,"."); \
    if(a[1]+0<1 || (a[1]+0==1 && a[2]+0<25)) print "yes"; else print "no"}' 2>/dev/null)
        if [ "$ddev_low" = yes ]; then
            ui_kv_bad "ddev version" "$_st_ver (ddev < 1.25 — rootless needs ddev >= 1.25, upgrade ddev)"
        else
            ui_kv "ddev version" "$_st_ver"
        fi
    elif [ -n "${DDEV_VERSION:-}" ]; then
        # Render strip (issue #992 U5, the #846 idiom): the conf-derived
        # stamp prints stripped; the live-probe twins above are
        # regex-bounded at the source (the install-core probe shape).
        _st_dver_show="$(printf '%s' "${DDEV_VERSION:-}" | tr -d '\000-\037\177')"
        ui_kv_warn "ddev version" "$_st_dver_show (recorded at install time — ddev binary not found now)"
    fi
}
_st_ddev_win_hosts() {
    # Windows hosts readiness (WSL2): custom-tld projects need their hostnames
    # in the Windows hosts file for the browser; ddev (running as opencode)
    # cannot manage that file. Report-only, per project root.
    # Readiness split (issue #165): host preconditions and the lib guard are
    # separate conditions now — a missing lib on an otherwise-ready host is a
    # broken kit (counted warn), not a silently skipped check, while every
    # unmet host precondition (no /mnt/c, agent-uid run, no developer) stays
    # row-free as before.
    _st_hosts_ready=false
    if [ -d /mnt/c ] && [ -f /mnt/c/Windows/System32/drivers/etc/hosts ] &&
        [ -n "${DEFAULT_USER:-}" ] && [ "$(id -u)" != "$(id -u "$OPENCODE_USER" 2>/dev/null || echo 1)" ]; then
        _st_hosts_ready=true
    fi
    # Checkout-first resolution (#936, the 0.0.46a F4 discipline the
    # share-scan sibling follows): a checkout status.sh must render its
    # own detection even when the deployed kit is older and its lib still
    # lacks ddev_hosts_missing -- deployed-first would fire the false
    # "outdated (fix: sudo opk update)" row even though the checkout copy
    # is current (and opk update pulls from KIT_CHANNEL, not the
    # checkout). Deployed mode resolves to the identical file anyway.
    # Rides the entry's ST_CALL_DIR anchor (#405, review a A1/C1).
    # -r joins -f (#946, the resolver class -- the ddev-handover shape):
    # the raw dash death would kill the section mid-report.
    _st_dhs="${ST_CALL_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}/../sh/ddev-hosts.sh"
    [ -f "$_st_dhs" ] && [ -r "$_st_dhs" ] || _st_dhs="$LIBDIR/sh/ddev-hosts.sh"
    if [ "$_st_hosts_ready" = true ] && [ -f "$_st_dhs" ] &&
        [ -r "$_st_dhs" ]; then
        # shellcheck disable=SC1091  # checkout or deployed lib, resolved above
        . "$_st_dhs"
        # Truncation gate (#456 class sweep, #461 a Q3): a present-but-
        # truncated ddev-hosts.sh rc-127s inside the $(…) probe and the
        # `[ -n "$_st_m" ] || continue` swallows it — every hosts(win)
        # row silently vanishes behind a green summary. One counted
        # warn row instead (#165 class), like the missing-file arm
        # below.
        if ! command -v ddev_hosts_missing >/dev/null 2>&1; then
            ui_kv_warn "hosts (win)" "not checked — kit file sh/ddev-hosts.sh outdated (fix: sudo opk update)"
        elif [ -f "$PROJECTS_CONF" ] && [ -s "$PROJECTS_CONF" ]; then
            while IFS= read -r _st_root; do
                [ -z "$_st_root" ] && continue
                case "$_st_root" in '#'*) continue ;; esac
                [ -d "$_st_root" ] || continue
                # vendor/, node_modules/, testdata/ and .git/ pruned (issues
                # #21, #29, #112): composer/npm packages and test fixtures
                # (e.g. a checkout of ddev's own repository) ship their own
                # .ddev dirs — they are not the user's projects and their
                # hostnames must never hit the Windows hosts file. .git is
                # additionally the densest tree in a project and never holds
                # a real project — pruned for scan cost too.
                # 0.0.48b W2: fail-loud mktemp (no /dev/null fallback — see
                # the ddev share scan above for the rationale).
                _st_hosts_list=$(mktemp) || _st_hosts_list=""
                # Render strip (#870 a A6): the conf-line root prints
                # stripped (skip row, scan label); the find operand
                # below stays raw.
                _st_rootshow="$(printf '%s\n' "$_st_root" | tr -d '\000-\037\177')"
                if [ -z "$_st_hosts_list" ]; then
                    ui_kv_warn "hosts (win)" "scan skipped for $_st_rootshow — mktemp failed (check TMPDIR / /tmp)"
                    continue
                fi
                # Shared scan helper (see the ddev share scan above): same
                # prune rules, same live progress line (issue #210).
                _st_ddev_scan "win hosts: scanning $_st_rootshow" "$_st_root" "$_st_hosts_list"
                # Main-shell loop via redirect (issue #158 — the summary's
                # severity counters must see the ui_kv_warn rows; see the
                # ddev share scan above).
                while IFS= read -r _st_d; do
                    _st_m=$(ddev_hosts_missing "$(dirname "$_st_d")")
                    [ -n "$_st_m" ] || continue
                    # Render strip (#846 sweep): the scanned project dir
                    # name and the parsed hostname list are agent-
                    # influenced; the newline-to-space fold keeps its
                    # order (fold first — the strip would delete the
                    # separators), the probe operand above stays raw.
                    _st_dkey=$(printf '%s\n' "$(dirname "$_st_d")" | tr -d '\000-\037\177')
                    _st_mshow=$(printf '%s' "$_st_m" | tr '\n' ' ' | tr -d '\000-\037\177')
                    ui_kv_warn "hosts (win)" "$_st_dkey: missing $_st_mshow"
                    for _st_h in $_st_m; do
                        _st_hshow=$(printf '%s\n' "$_st_h" | tr -d '\000-\037\177')
                        ui_detail "add: opk ddev-hosts-add $_st_hshow"
                    done
                done <"$_st_hosts_list"
                rm -f "$_st_hosts_list" || true
            done <"$PROJECTS_CONF"
        fi
    elif [ "$_st_hosts_ready" = true ]; then
        # Issue #165: readiness held, only the kit file is missing — broken
        # kit, counted warn (see the readiness split above).
        ui_kv_warn "hosts (win)" "not checked — kit file sh/ddev-hosts.sh missing or unreadable (fix: sudo opk update)"
    fi
}

# === WSL2 /mnt/c exposure (drvfs world-readable by default) =====================
# The 9p/drvfs server runs with the Windows session token, so NTFS ACLs do
# NOT distinguish WSL users — the Linux mode bits are the only filter, and
# the WSL default mounts C: world-readable. Every WSL user (including the
# agent's) can then read the whole Windows profile (.ssh, NTUSER.DAT, ...).
# Report-only; the fix is a host-level wsl.conf change.
status_section_wsl2() {
    if [ -d /mnt/c ]; then
        ui_section "WSL2 /mnt/c exposure"
        mnt_mode=$(stat -c %a /mnt/c 2>/dev/null || echo "")
        if [ -n "$mnt_mode" ] && [ $((0$mnt_mode & 0004)) -ne 0 ]; then
            if grep -q '^options *=.*dmask' /etc/wsl.conf 2>/dev/null; then
                ui_kv_warn "/mnt/c" "fix configured, pending"
                ui_detail "wsl.conf carries the restriction — run 'wsl --shutdown' from Windows to apply"
            else
                ui_kv_bad "/mnt/c" "world-readable (mode $mnt_mode)"
                ui_detail "the agent user can read the whole Windows profile"
                ui_detail "fix: restrict the drvfs mount to the developer in /etc/wsl.conf:"
                ui_detail "  [automount]"
                ui_detail "  enabled = true"
                ui_detail "  options = \"uid=1000,gid=1000,dmask=027,fmask=037\""
                ui_detail "(replace uid/gid with the default user's; install.sh asks)""\
 and run 'wsl --shutdown' from Windows."
            fi
        else
            if [ -n "$mnt_mode" ]; then
                ui_kv_ok "/mnt/c" "restricted (mode $mnt_mode)"
            else
                # Uncounted unknown (0.0.48b W3, #211 a F25): a failing
                # stat used to land here as a counted ui_kv_ok
                # "restricted (mode ?)" — a false green.
                ui_kv "/mnt/c" "unknown — cannot stat the mount"
            fi
            # Browser bridge (issues #91, #100): on the restricted mount the
            # opencode user cannot execute powershell.exe — without the bridge,
            # device logins (`console login` / `auth login`) die on the spawn
            # error. The wsl.conf carrier is an explicit opt-in (the kit never
            # edits wsl.conf implicitly).
            # opencode 1.18.33+ / 2.0.18+ (upstream PR #51414) bundle `open`
            # 11.x: powershell access is checked BEFORE spawning with an
            # xdg-open fallback — no bridge needed there (the kit's xdg-open
            # shim covers that fallback). 2.0.2-2.0.17 bundle open@10.1.2,
            # like 1.x < 1.18.33, and need the carrier. An unknown version
            # (probe failed) keeps the old verdicts (safe side).
            _st_bridge_unneeded=0
            if [ -n "${ADV_VER:-}" ] && command -v advisories_version_cmp >/dev/null 2>&1; then
                case "$ADV_VER" in
                    1.*) if [ "$(advisories_version_cmp "$ADV_VER" 1.18.33)" != lt ]; then _st_bridge_unneeded=1; fi ;;
                    2.*) if [ "$(advisories_version_cmp "$ADV_VER" 2.0.18)" != lt ]; then _st_bridge_unneeded=1; fi ;;
                esac
            fi
            if [ "$_st_bridge_unneeded" -eq 1 ]; then
                ui_kv_ok "browser bridge" "not needed — opencode $ADV_VER ships a WSL-safe opener"
                ui_detail "kit carrier serves 1.x < 1.18.33 and 2.x < 2.0.18 only"
            elif [ -x "$LIBDIR/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" ] &&
                ! command -v browser_bridge_carrier_present >/dev/null 2>&1; then
                # Issue #1052: the carrier probe never loaded — the bridge
                # lib itself is missing, unreadable, or a present copy
                # whose content lacks the probe (a truncated or pre-#968
                # vintage — "outdated" in the family wording), or the
                # advisories section's source gate skipped it (that
                # section's own fallback row names that cause). Broken
                # kit either way: counted not-checked row instead of the
                # unprobed "no wsl.conf carrier" mislabel, whose remedy
                # would send the operator to the consent-gated wsl.conf
                # — a file whose only kit writer is the explicit-consent
                # command — when a plain re-deploy repairs the lib. The
                # stand-in-absent shape keeps the red "missing" row below
                # — that verdict is proven without the lib and its remedy
                # already re-deploys it. Gated on the probe's PRESENCE,
                # not the lib file's readability, so every skip cause
                # that SURVIVES the source reaches this arm (an
                # unbalanced truncation dies at the source itself — the
                # #946 dash-death residual, pre-existing for every lib
                # gate). A proven-safe version (the not-needed arm above)
                # still renders its green ahead of this arm — that green
                # is version-proven, never lib-derived. Presence idiom:
                # the deployed arm below already carries it (#946 wave a)
                # and the xdg verdict uses it for its gate lib. Wrap
                # discipline: the `kit file sh/<name>.sh missing` fragment
                # stays contiguous — the #165 census in test-status.sh
                # greps it raw.
                ui_kv_warn "browser bridge" "not checked — kit file sh/wsl-browser-bridge.sh missing,""\
 outdated or unreadable (fix: sudo opk update)"
            elif [ -x "$LIBDIR/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" ] &&
                command -v browser_bridge_carrier_present >/dev/null 2>&1 &&
                browser_bridge_carrier_present; then
                ui_kv_ok "browser bridge" "deployed (opencode logins survive the hardened mount)"
            elif [ -x "$LIBDIR/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" ]; then
                ui_kv_bad "browser bridge" "stand-in only — no wsl.conf carrier ('console login' fails on this mount)"
                ui_detail "fix: sudo opk wsl-add-opencode-1-fix (explicit consent — the kit never edits wsl.conf itself)"
            else
                ui_kv_bad "browser bridge" "missing — 'console login'/'auth login' fails on this mount"
                ui_detail "fix: sudo opk update (deploys the stand-in),""\
 then sudo opk wsl-add-opencode-1-fix (wsl.conf carrier)"
            fi
            # xdg-open fallback shim (bin/xdg-open): open@11's fallback path
            # (bundled from 1.18.33/2.0.18, upstream PR #51414) crashes
            # device logins when no xdg-open exists — opencode handles a
            # missing xdg-open itself only from 2.0.32 (XDG_SHIM_FIX_VERSION,
            # upstream #52548 / PR #56082; 1.18.33/2.0.18 above are the
            # bridge thresholds, NOT the shim's). Verdict rule = update's
            # deploy gate (xdg_shim_needed_for in sh/deploy-lib.sh, issue
            # #257): a binary with a PROVEN version that opens without one
            # renders green, never the stale alert — an unprovable shape
            # (unknown version, missing gate lib) keeps the red verdict
            # safe-side, never a false green (the bridge block above
            # degrades only ITS OWN unprovable shape — the carrier probe
            # unavailable: its lib missing, outdated or unreadable, or
            # the advisories source gate skipping a healthy lib — to
            # the counted not-checked row while the version is not
            # proven safe; a stand-in-gone host KEEPS its red "missing"
            # verdict there, proven without the lib rather than a
            # degradation product, issue #1052. With the bridge lib
            # healthy, unknown versions keep the proven old verdicts.
            # opk update withheld the shim by the same gate — the old
            # version-blind verdict made status and update disagree
            # forever on that host shape).
            # Dangling-target check (0.0.42d C2): readlink alone reports a
            # kit symlink whose library copy is gone as healthy.
            _st_xdg_unneeded=0
            if [ -n "${ADV_VER:-}" ] && command -v xdg_shim_needed_for >/dev/null 2>&1; then
                case "$ADV_VER" in
                    2.*) if ! xdg_shim_needed_for 2 "$ADV_VER"; then _st_xdg_unneeded=1; fi ;;
                esac
            fi
            # Chain resolution (issue #974 sibling, the un_link_owned
            # OR-rule): kit-owned when the canonical endpoint OR the
            # one-level target text names the shim — the bytes arm
            # covers symlinked LIBDIR parents (where -f canonicalizes
            # away from the literal) and the readlink-failure leg
            # (library wipe; the broken-row leg below keeps its verdict
            # either way).
            _st_xdg_link="$(readlink -f /usr/local/bin/xdg-open 2>/dev/null || true)"
            _st_xdg_bytes="$(readlink /usr/local/bin/xdg-open 2>/dev/null || true)"
            _st_xdg_kit=0
            case "$_st_xdg_link" in "$LIBDIR/bin/xdg-open") _st_xdg_kit=1 ;; esac
            case "$_st_xdg_bytes" in "$LIBDIR/bin/xdg-open") _st_xdg_kit=1 ;; esac
            if [ -L /usr/local/bin/xdg-open ] && [ "$_st_xdg_kit" = 1 ]; then
                if [ -x "$LIBDIR/bin/xdg-open" ]; then
                    ui_kv_ok "xdg-open fallback" "deployed (kit shim at /usr/local/bin/xdg-open)"
                else
                    ui_kv_bad "xdg-open fallback" "broken — shim symlink dangles (library copy missing)"
                    ui_detail "fix: sudo opk update (re-deploys the library)"
                fi
            elif { command -v xdg_open_real_exists >/dev/null 2>&1 && xdg_open_real_exists; } ||
                [ -x /usr/local/bin/xdg-open ]; then
                ui_kv_ok "xdg-open fallback" "not needed — real xdg-open present"
            elif [ "$_st_xdg_unneeded" -eq 1 ]; then
                ui_kv_ok "xdg-open fallback" "not needed — opencode $ADV_VER opens without one"
                ui_detail "the shim serves 1.x and 2.x < $XDG_SHIM_FIX_VERSION only"
            else
                # The threshold literal mirrors XDG_SHIM_FIX_VERSION (sync
                # pin in test-wsl-exposure.sh): this row must render even
                # when deploy-lib.sh is missing, so it cannot read the
                # variable (set -u).
                ui_kv_bad "xdg-open fallback" "missing — logins crash without one (onset 1.18.33/2.0.18; 2.x < 2.0.32)"
                ui_detail "fix: sudo opk update (deploys the shim when no real xdg-open exists)"
            fi
        fi
    fi
}

# === Root-equivalent access audit (issue #37) ====================================
# Root-equivalent surfaces BEYOND the kit's own backends: a rootful docker
# daemon or containerd, LXD/libvirt — and, very common on WSL2, the Docker
# Desktop / Rancher Desktop integration sockets under /mnt/wsl, which the
# distro mounts world-usable. Any of these reachable by the agent user
# breaks the "containers ≠ root" guarantee as thoroughly as a root docker
# group membership. All checks are report-only stat math — no privileged
# probe, no prompt, no fix (removing access is the admin's decision).

# _st_hookspath_read <carrier>: ONE carrier file's own core.hooksPath
# value with multi-value attribution (the #835 W1 read shape, the
# git-heal-core _ghc_hookspath_read mirror): echoes the value; rc 0 = a
# single value or the explicit hooks-disable empty, rc 1 = key absent or
# file missing, rc 2 = the key is defined MORE THAN ONCE — the plain get
# answers with only the LAST line (probed git 2.56.1), so ranking the
# carrier on a plain-get read ranks it on a value the file does not
# unambiguously define (the false-ON shape, #857 a F2). The status/
# doctor display rows and the mutation legs (on/off) must agree on the
# ambiguous carrier: unknown here, refuse there. rc 3 = the carrier is
# NOT a regular file (a standing FIFO et al) — refused, never opened
# (a standing FIFO passed the readability gates and blocked the run on
# the git open, #1264). #1264 disposition: the [ -f ] gate is a
# standing-non-regular refusal, not an atomicity claim — the regular→
# FIFO swap in the gate→open window stays accepted (hang-only, no
# steering, no escalation; the developer's own home), the swap-race
# class the #1180 markers name.
_st_hookspath_read() {
    # absent stays the read's rc 1 (missing) — only an EXISTING
    # non-regular carrier refuses rc 3.
    if [ -e "$1" ] && [ ! -f "$1" ]; then
        return 3
    fi
    _sthr_v=$(git config -f "$1" --get-all core.hooksPath 2>/dev/null) || return 1
    if [ "$(printf '%s\n' "$_sthr_v" | wc -l)" -gt 1 ]; then
        return 2
    fi
    printf '%s' "$_sthr_v"
    return 0
}

# status_groups_hits <groups-list> <danger-list>: prints every group from
# <danger-list> that appears in <groups-list> (word match).
# shellcheck disable=SC2086  # word splitting intended: both are group lists
status_groups_hits() {
    for sgh_g in $2; do
        case " $1 " in *" $sgh_g "*) printf '%s\n' "$sgh_g" ;; esac
    done
    return 0
}

# status_sock_agent_reachable <socket-path> <agent-groups> [groups-probe-rc]:
# exit 0 when the agent user can plausibly connect — socket world-writable,
# or group-writable with its group among <agent-groups>. Pure stat math,
# works unprivileged.
# rc 2 = a probe failed (#569 M2 class sweep, third instance; #594 widened
# it to the second stat and to the caller's id -nG probe): the caller renders
# an uncounted unknown row. An empty group name must never degenerate the
# comparison to *" "* — the padding spaces matched ANY groups list, so a
# dead probe always rendered the counted red (uniformly a false red,
# #621 a Q2), and an id -nG failure must never render a group-writable socket green with
# the comparison never run. <groups-probe-rc> defaults to 0 for callers that
# probed groups independently (unit helpers).
status_sock_agent_reachable() {
    ssr_mode=$(stat -c %a "$1" 2>/dev/null) || return 2
    [ $((0$ssr_mode & 0002)) -ne 0 ] && return 0
    if [ $((0$ssr_mode & 0020)) -ne 0 ]; then
        if [ "${3:-0}" -ne 0 ]; then
            return 2
        fi
        ssr_grp=$(stat -c %G "$1" 2>/dev/null) || return 2
        case " $2 " in *" $ssr_grp "*) return 0 ;; esac
    fi
    return 1
}

# status_win_interop_verdict <cmd.exe path>: echoes exec | blocked | unknown —
# the stat outcome triple the win-interop row renders. Pure stat math, same
# shape as the helpers above (#569 M2: the stat failure must surface as its
# own verdict, not fall into the blocked arm's counted green — live on
# restricted drvfs mounts, where cmd.exe is not statable).
status_win_interop_verdict() {
    swiv_mode=$(stat -c %a "$1" 2>/dev/null) || {
        echo unknown
        return 0
    }
    if [ $((0$swiv_mode & 0001)) -ne 0 ]; then
        echo exec
    else
        echo blocked
    fi
    return 0
}

# status_sudo_verdict <probe-rc> <merged-capture>: echoes rules | none |
# sudoers-trouble | probe-failed for the sudo-rules row. <merged-capture> is
# the combined stdout+stderr of `LC_ALL=C sudo -n -l -U <user>`. The green
# "none" keys on sudo's own ANSWER TEXT, not on rc: verified against real
# sudo 1.9 on the target host (#569) — a healthy no-rules user answers rc 0
# with "User X is not allowed to run sudo on <host>", older generations
# answer rc 1 with the same text, and a NON-fatal sudoers.d syntax error
# still answers rc 0 while the diagnostic rides stderr — no rc value alone
# separates the healthy state from those two broken shapes. Listing shapes
# (the pattern's history, corrected #590 a Q5): the header line, or any
# indented runas-spec line — 0.0.45c S3 re-keyed the check on the listing
# header (the old regex knew only (ALL)/(opencode) runas specs); 0.0.45d W3
# pinned LC_ALL=C at the probe (sudo localizes the -l listing and its
# env_keep preserves LANG/LC_*) AND widened the disjunct to every runas
# spec. Order matters: visible rules win over a broken
# sudoers (the rules are real); a syntax/parse diagnostic voids the none; a
# silent probe (fatal sudoers damage, unknown user) is probe-failed. The
# runas disjunct is structural — ANY indented `(...) cmd` listing line —
# because a manual `(root)` or `(dev)` grant is exactly the later-manual-
# grant class this row exists to surface.
status_sudo_verdict() {
    ssv_pat='may run the following commands|^[[:space:]]*\([^)]+\)'
    if printf '%s\n' "$2" | grep -Eq "$ssv_pat"; then
        echo rules
    elif printf '%s\n' "$2" | grep -Eq 'syntax error|parse error'; then
        echo sudoers-trouble
    elif printf '%s\n' "$2" | grep -Eq 'is not allowed to run sudo|may not run sudo'; then
        echo none
    else
        echo probe-failed
    fi
    return 0
}
status_section_root_equiv() {
    ui_section "Root-equivalent access (audit)"

    # Groups that are root-equivalent (or credential-equivalent) if the AGENT
    # user is a member. The kit never adds them — this catches later manual
    # grants (usermod -aG docker opencode "to make something work").
    # #594 S2: id -nG is a probe too (the installed=true gate only proves it
    # worked moments before). Capture its own rc — never `|| true` — so an
    # NSS hiccup cannot turn an empty group list into a counted green. The
    # rc is passed to the socket helper so group-writable sockets fail loud
    # as unknown instead of falling into "present, not agent-reachable".
    # Reachability (#838 a C1): status.sh exits BEFORE the sections whenever
    # installed=false (whose gate requires the user to exist), so a missing
    # user cannot reach this section through a not-installed report — a
    # probe failing here means the user vanished or NSS hiccuped on an
    # INSTALLED host, and the arms below render it as the counted
    # "incomplete" warn, never as a skipped audit.
    sra_groups_rc=0
    sra_finding=false
    # (#822 U6) every TRANSIENT probe-failure arm counts here (a dead
    # id -nG, an unstatable socket — the [ -S ] skip's EACCES shape
    # (stat failure under a non-traversable parent) included, the
    # #841 arm below —, a broken
    # sudoers, a silent sudo probe); the closing result row keys on it
    # — an affirmative green
    # "no root-equivalent access found" over a degraded audit violated
    # this file's own leak-scan discipline ("rc != 0 renders as
    # 'unscannable', never as clean"). The win-interop unknown stays
    # uncounted: host geometry, the 0.0.48b W3 policy (#838 a C2).
    # Initialized beside sra_finding, BEFORE the probes: the first
    # unknown arm (a dead id -nG below) fires ahead of the section's
    # red/yellow arms.
    sra_unknown=0
    sra_groups=$(id -nG "$OPENCODE_USER" 2>/dev/null) || sra_groups_rc=$?
    if [ "$sra_groups_rc" -ne 0 ]; then
        sra_unknown=$((sra_unknown + 1))
        ui_kv "groups" "unknown — cannot resolve $OPENCODE_USER groups (id -nG failed)"
    fi
    # shellcheck disable=SC2086  # word splitting intended: group lists
    sra_red=$(status_groups_hits "$sra_groups" \
        "docker containerd lxd libvirt libvirt-qemu snap disk sudo admin wheel" | tr '\n' ' ')
    # shellcheck disable=SC2086  # word splitting intended: group lists
    sra_yellow=$(status_groups_hits "$sra_groups" "wireshark adm systemd-journal" | tr '\n' ' ')
    sra_red=${sra_red% }
    sra_yellow=${sra_yellow% }
    if [ -n "$sra_red" ]; then
        ui_kv_bad "groups (root-equiv)" \
            "$OPENCODE_USER in: $sra_red — full root, remove with: sudo gpasswd -d $OPENCODE_USER <group>"
        sra_finding=true
    fi
    if [ -n "$sra_yellow" ]; then
        ui_kv_warn "groups (sensitive)" "$OPENCODE_USER in: $sra_yellow — log/packet access can leak credentials"
        sra_finding=true
    fi

    # Root-equivalent daemon sockets: system-wide paths plus everything the
    # WSL2 desktop integrations mount under /mnt/wsl (Docker Desktop exposes
    # its daemon socket world-usable to every WSL distro user by default).
    # Override the list via ROOT_EQUIV_SOCKS (same pattern as LEAK_SCAN_DIRS).
    sra_sock_list="/var/run/docker.sock /run/containerd/containerd.sock /var/lib/lxd/unix.socket /run/libvirt/libvirt-sock"
    sra_sock_list="${ROOT_EQUIV_SOCKS:-$sra_sock_list}"
    if [ -d /mnt/wsl ]; then
        # stderr stays suppressed by design (#322 disposition): /mnt/wsl
        # is foreign-owned mount surface — unreadable subtrees are normal
        # and sockets found elsewhere still report; a missing partial
        # dir is the best-effort of a probe, not a verdict flip.
        sra_sock_list="$sra_sock_list $(find /mnt/wsl -maxdepth 4 \( -type s -o -type l \) \( -name docker.sock \
            -o -name podman.sock -o -name containerd.sock -o -name crio.sock \) 2>/dev/null)"
    fi
    sra_seen=""
    # The list mixes env-override entries and /mnt/wsl find output
    # (filesystem-derived names): the unquoted `for` split was a
    # PATHNAME-EXPANSION point — a socket path carrying glob characters
    # (* ? [) reaches the split as a pattern and the shell substitutes
    # matching paths for the typed name before the [ -S ] probe sees it
    # (#1051). Iterate LINE-WISE from a temp file instead: `read` never
    # expands what it reads, and the redirect keeps the loop in this
    # shell (the sra_unknown/sra_finding tallies must not run in a
    # pipe's subshell). tr converts the space/tab separators to the
    # line boundaries the reader consumes — the split's word
    # boundaries are preserved exactly.
    sra_sock_file=$(mktemp) || sra_sock_file=""
    if [ -z "$sra_sock_file" ]; then
        # Loud but never fatal (the #674 b D3 shape): a swallowed mktemp
        # failure would silently drop the socket rows this section exists
        # to show — the degraded audit counts as unknown (the #822 U6
        # discipline), never as the clean negative.
        sra_unknown=$((sra_unknown + 1))
        ui_kv "socket" "unknown — mktemp failed (is \$TMPDIR writable?) — socket scan skipped"
    elif ! printf '%s\n' "$sra_sock_list" | tr -s ' \t' '\n' >"$sra_sock_file"; then
        # The write leg gets the same accounting (pr-01159 a A2): the
        # pipeline's rc was discarded (no pipefail — the rc is tr's
        # alone), so a dead tr (rc 127) or a tr/redirect write failure
        # (rc 1) left the file empty or truncated and the
        # loop iterated zero-to-partial rows — the clean negative rendered
        # over a skipped scan. rm -f "$sra_sock_file" first: a partial
        # staging must not survive as a readable file.
        rm -f "$sra_sock_file" || true
        sra_unknown=$((sra_unknown + 1))
        ui_kv "socket" "unknown — socket list staging failed (tr or \$TMPDIR) — socket scan skipped"
    else
        while IFS= read -r sra_s; do
            [ -n "$sra_s" ] || continue
            if [ ! -S "$sra_s" ]; then
                # (#841) a plain [ -S ] skip conflates "not a socket" (ENOENT —
                # the normal host shape, every listed default absent) with a
                # probe FAILURE: under a non-traversable parent (restricted
                # /var/lib/lxd, a 0710 runtime dir) the stat itself fails with
                # EACCES and the socket rendered NO row at all — the section
                # could close green over a degraded audit, the #569 M2 class
                # the rc-2 arm below already covers for statable sockets.
                # POSIX [ -S ] cannot split ENOENT from EACCES, so the failed
                # test re-probes with the diagnostic captured (LC_ALL=C, the
                # status_sudo_verdict discipline): Permission denied renders
                # the counted unknown row (the same wording the rc-2 arm
                # uses), every other rc (ENOENT, ENOTDIR) stays a silent skip.
                sra_probe_out=$(LC_ALL=C ls -Ld "$sra_s" 2>&1)
                sra_probe_rc=$?
                if [ "$sra_probe_rc" -ne 0 ]; then
                    case "$sra_probe_out" in
                        *"Permission denied"*)
                            sra_unknown=$((sra_unknown + 1))
                            ui_kv "socket" "$sra_s — unknown (cannot stat the socket)"
                            ;;
                    esac
                fi
                continue
            fi
            # dedup (symlinked paths resolve to the same socket)
            sra_r=$(readlink -f "$sra_s" 2>/dev/null || echo "$sra_s")
            case " $sra_seen " in *" $sra_r "*) continue ;; esac
            sra_seen="$sra_seen $sra_r"
            status_sock_agent_reachable "$sra_s" "$sra_groups" "$sra_groups_rc"
            sra_s_rc=$?
            if [ "$sra_s_rc" -eq 0 ]; then
                ui_kv_bad "socket" "$sra_s — AGENT-REACHABLE (root-equivalent daemon)"
                sra_finding=true
            elif [ "$sra_s_rc" -eq 2 ]; then
                # #569 M2 class sweep: uncounted unknown, never a counted green
                # over a probe that never ran. #594: rc 2 has two causes now —
                # name the one the caller knows (a dead id -nG probe is not a
                # socket-stat failure; the groups row above already names it).
                sra_unknown=$((sra_unknown + 1))
                if [ "$sra_groups_rc" -ne 0 ]; then
                    ui_kv "socket" "$sra_s — unknown (cannot resolve agent groups)"
                else
                    ui_kv "socket" "$sra_s — unknown (cannot stat the socket)"
                fi
            else
                ui_kv_ok "socket" "$sra_s — present, not agent-reachable"
            fi
        done <"$sra_sock_file"
        rm -f "$sra_sock_file" || true
    fi

    # Windows interop: with a world-executable /mnt/c the agent can run Windows
    # binaries as the Windows session user (no Linux root, but full Windows
    # profile access). The /mnt/c restriction above (fmask) also blocks this
    # exec path — this probe makes the interop outcome explicit.
    if [ -e /mnt/c/Windows/System32 ]; then
        case "$(status_win_interop_verdict /mnt/c/Windows/System32/cmd.exe)" in
            exec)
                ui_kv_bad "win interop" "agent can execute Windows binaries (/mnt/c world-executable)"
                sra_finding=true
                ;;
            unknown)
                # #569 M2: the /mnt/c twin's shape (0.0.48b W3) — a failing
                # stat used to land in the blocked arm's counted green.
                # NOT counted (#838 a C2): this unknown is host GEOMETRY
                # (restricted drvfs — a documented live shape, the helper's
                # header), the permanent kind status.sh's policy note keeps
                # uncounted; the five transient probe failures count
                # (#857 a F9: this enumeration was missed when the #841
                # arm became the fifth).
                ui_kv "win interop" "unknown — cannot stat cmd.exe"
                ;;
            blocked)
                ui_kv_ok "win interop" "blocked for the agent (/mnt/c restricted)"
                ;;
        esac
    fi

    # The agent user itself must have NO sudo rules (the kit grants rules only
    # to the developer, RunAs opencode). Only checkable when status.sh runs as
    # root; otherwise silent. The verdict logic (listing shapes, answer text,
    # sudoers diagnostics) lives in status_sudo_verdict above — pure and
    # unit-pinned.
    if [ "$(id -u)" -eq 0 ] && command -v sudo >/dev/null 2>&1; then
        # #569 M3: the old `sudo ... | grep -Eq` pipe let a failing probe
        # (broken sudoers, silent output, grep rc 1) ride into the counted
        # green "none" — in exactly the broken-host state this row exists to
        # inspect. The probe's rc and merged output are captured now; the
        # green arm is only reachable through sudo's own no-rules answer.
        sra_sudo_out=$(LC_ALL=C sudo -n -l -U "$OPENCODE_USER" 2>&1)
        sra_sudo_rc=$?
        case "$(status_sudo_verdict "$sra_sudo_rc" "$sra_sudo_out")" in
            rules)
                ui_kv_bad "sudo rules" \
                    "$OPENCODE_USER may run sudo — the kit grants it none (investigate)"
                sra_finding=true
                ;;
            sudoers-trouble)
                sra_unknown=$((sra_unknown + 1))
                ui_kv "sudo rules" "unknown — sudo reported a sudoers problem"
                ;;
            probe-failed)
                sra_unknown=$((sra_unknown + 1))
                ui_kv "sudo rules" "unknown — sudo -l answered nothing (rc $sra_sudo_rc)"
                ;;
            none)
                ui_kv_ok "sudo rules" "none for $OPENCODE_USER"
                ;;
        esac
    fi

    if [ "$sra_finding" = false ]; then
        if [ "$sra_unknown" -gt 0 ]; then
            # (#822 U6) the leak-scan discipline mirrored: a degraded
            # audit renders its incompleteness as a counted warn row —
            # never as the affirmative green negative.
            ui_kv_warn "result" "incomplete — $sra_unknown probe(s) unknown, not a clean negative"
        else
            ui_kv_ok "result" "no root-equivalent access found for $OPENCODE_USER"
        fi
    fi
}

# === Sensitive-file leak scan (report-only) =====================================
# Name-based sweep of scratch directories for files matching the global deny
# patterns. The kit protects storage locations, not information flows: a copy
# that left the project roots (cp .env /tmp/backup) is outside every future
# scan. This surfaces such leftovers for manual inspection. REPORT-ONLY —
# no ACL is ever changed outside the project roots, and false positives (a
# developer's own /tmp/foo.env.example) are expected. Renamed copies stay
# invisible: this is a name tripwire, not content DLP. Runs unprivileged;
# copies hidden in 0700 directories are only visible when run as root.
# Override the directories via LEAK_SCAN_DIRS="/tmp /some/dir".
# Noop stub first: log() must exist even when the library (and log.sh with
# it) is already gone — the scan itself never depends on it.
status_section_leak_scan() {
    log() { :; }
    # -r joins -f (#946, the resolver class): the noop stub above stays
    # standing instead of a raw dash death at the source. This one
    # source stays deployed-only deliberately (the checkout-first
    # family's exemption, documented in tests/unit/test-stdin-anchor.sh's
    # resolver note): log.sh is best-effort audit plumbing, the stub
    # neutralizes a missing or unreadable copy, and no verdict row
    # derives from it (#1226 a S5, reference named #1226 b R3b, token
    # sharpened #1226 c R10).
    [ -f "$LIBDIR/sh/log.sh" ] && [ -r "$LIBDIR/sh/log.sh" ] && . "$LIBDIR/sh/log.sh"
    LEAK_DIRS="${LEAK_SCAN_DIRS:-/tmp /var/tmp /dev/shm}"
    PARSER="$LIBDIR/py/jsonc-parser.py"
    SCAN_CFG="/home/$OPENCODE_USER/.config/opencode/opencode.jsonc"
    [ -f "$SCAN_CFG" ] || SCAN_CFG="/home/$OPENCODE_USER/.config/opencode/opencode.json"

    ui_section "Leak scan (report-only)"

    if [ -f "$SCAN_CFG" ] && [ -x "$PARSER" ] && command -v python3 >/dev/null 2>&1; then
        # The parser's rc matters (0.0.44a V8): a non-dict top level used to
        # crash into this `|| true`, and empty output then printed the GREEN
        # "no matches" — the F13 false-green class. rc != 0 now renders as
        # "unscannable", never as clean. The parser's own stderr passes
        # through (#244 c S3): it prints clean "Error ..." lines, so a
        # broken config names its cause above the unscannable verdict.
        scan_unscannable=false
        # -I (#249): ambient PYTHONHOME/PYTHONPATH must not break the
        # leak scan — the parser imports stdlib only.
        if scan_patterns=$(python3 -I "$PARSER" "$SCAN_CFG"); then
            :
        else
            scan_patterns=""
            scan_unscannable=true
        fi
        scan_hits=""
        if [ -n "$scan_patterns" ]; then
            # stderr stays suppressed by design (#322 disposition): the
            # scratch dirs carry other users' 0700 subtrees whose
            # permission noise is NORMAL — the report already cannot see
            # into them, a partial walk is the documented best-effort of
            # a report-only scan, not a silent-negative decision. Only
            # the scan DIRS themselves are load-bearing (the [ -d ] gates
            # above skip missing ones explicitly).
            scan_hits=$(
                for scan_dir in $LEAK_DIRS; do
                    [ -d "$scan_dir" ] || continue
                    while IFS= read -r scan_pat; do
                        [ -z "$scan_pat" ] && continue
                        case "$scan_pat" in
                            */*)
                                find "$scan_dir" -maxdepth 4 -type f -path "*/$scan_pat" -print 2>/dev/null
                                # "*/<pat>" needs a deeper hierarchy — a leading
                                # "**/" pattern must ALSO hit files directly in
                                # the scan dir (same coverage as the -name branch).
                                scan_tail=${scan_pat#\*\*/}
                                if [ "$scan_tail" != "$scan_pat" ] && [ -n "$scan_tail" ]; then
                                    case "$scan_tail" in
                                        */*) find "$scan_dir" -maxdepth 4 -type f -path "$scan_dir/$scan_tail" \
                                            -print 2>/dev/null ;;
                                        *) find "$scan_dir" -maxdepth 4 -type f -name "$scan_tail" -print 2>/dev/null ;;
                                    esac
                                fi
                                ;;
                            *) find "$scan_dir" -maxdepth 4 -type f -name "$scan_pat" -print 2>/dev/null ;;
                        esac
                    done <<EOF
$scan_patterns
EOF
                done | grep -v -e '/systemd-private-' -e '/snap-private-tmp/' | sort -u
            )
        fi
        scan_count=$(printf '%s\n' "$scan_hits" | grep -c . || true)
        if [ "$scan_unscannable" = true ]; then
            ui_kv_warn "result" "skipped — agent config unscannable (top level is not an object? truncated config?)"
            log "leak scan: skipped, parser rejected $SCAN_CFG"
        elif [ "${scan_count:-0}" -gt 0 ]; then
            ui_warn "$scan_count match(es) — deny-pattern files outside the protected roots:"
            # Hit list prints in full mode only — --short reduces the report
            # to the verdict line (the warn row above already counted).
            if [ "$STATUS_SHORT" = false ]; then
                # Render strip (issue #992 U3, the #846 idiom per line): any
                # local user can plant a deny-pattern-named file whose name
                # carries control bytes in the scratch dirs — the hit list
                # prints those names stripped, the raw find output stays
                # the scan_count's line source above. Indentation moves
                # into the printf (the sed indent rode the same raw line).
                printf '%s\n' "$scan_hits" | head -20 | while IFS= read -r _ls_hit; do
                    printf '     %s\n' "$(printf '%s' "$_ls_hit" | tr -d '\000-\037\177')"
                done
                [ "$scan_count" -gt 20 ] && ui_detail "... and $((scan_count - 20)) more"
            fi
            ui_detail "inspect and remove manually (report-only; renamed copies stay invisible)"
            log "leak scan: $scan_count deny-pattern match(es) in scratch dirs (report-only)"
        else
            ui_kv_ok "result" "no matches in: $LEAK_DIRS"
        fi
    elif [ ! -f "$SCAN_CFG" ]; then
        # Issue #217: no agent config at all is a cannot-judge state (no
        # deny patterns to derive) — an uncounted unknown per the W3 idiom,
        # like the offline rows. Scope (#379 a F1, narrowed by b R2): this
        # removes the LEAK SCAN's warn contribution to the exit code. The
        # Config row above holds the host at "warnings present" for every
        # unusable form: plain absence as the pre-existing counted "none"
        # (separate product decision, outside #217's scope), non-regular
        # forms (dir, dangling symlink, fifo) as its counted "unusable" warn
        # since #382 — that row probes with the same -f semantics, so this
        # unknown row is the leak scan's only contribution either way.
        ui_kv "result" "unknown — no agent config to scan (neither opencode.jsonc nor opencode.json is a regular file)"
        log "leak scan: unknown, no agent config ($SCAN_CFG)"
    else
        # Issue #217, the other half of the split: a present config with
        # the kit's parser or the host's python3 gone is a broken state —
        # a counted warn, never an uncounted skip (the #165/#199 "missing
        # lib warns loudly" line for the kit's parser; a missing host
        # interpreter is counted the same way — pre-existing seam noted at
        # the upstream row: that one treats python3-missing as uncounted).
        # Each leg names its actual cause and its real remedy (#379 a F2:
        # opk update re-deploys the parser but installs no interpreter).
        if [ ! -x "$PARSER" ]; then
            ui_kv_warn "result" "skipped — config parser not available (fix: sudo opk update)"
        else
            ui_kv_warn "result" "skipped — python3 not available (fix: apt install python3)"
        fi
        log "leak scan: skipped, parser=$PARSER python3=$(command -v python3 2>/dev/null || echo missing)"
    fi
}

# === Management ==================================================================

# Management hints use the opk shorthand (issue #62): shorter than the
# library paths, and the dispatcher elevates itself where needed.
# --short skips the block: one verdict line means one line (issue #158).
status_section_management() {
    if [ "$STATUS_SHORT" = false ]; then
        echo ""
        ui_info "Management (run in a terminal):"
        ui_detail "sudo opk config      change settings"
        ui_detail "sudo opk update      re-deploy kit after an update"
        ui_detail "opk uninstall        remove the kit"
        echo ""
    fi
}
