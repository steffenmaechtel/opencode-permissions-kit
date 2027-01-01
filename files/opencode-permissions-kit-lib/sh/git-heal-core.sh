# shellcheck shell=sh
# opencode permissions kit -- git-heal-core.sh
#
# The `opk git-heal` subcommand's logic (issue #671): the on/off/status
# toggle for the git heal hooks. The hooks themselves (git-heal/hooks/,
# five identical post-* bodies) re-pin the measured operand set
# (index, HEAD, ORIG_HEAD, REBASE_HEAD, packed-refs and the conflict
# pseudo-refs — heal-index-head's header, widened in #678) to the
# agent user after every developer git operation that flipped their
# ownership (git lock+rename -- under the sticky .git of the #651 heal
# the agent can never re-take ownership itself, its main-checkout
# workflow locks out). Sourced (never executed) by bin/opk through its
# $LIBDIR (SELF-resolved, checkout-first); the pairing guard in the
# dispatcher refuses a version-skewed pairing.
#
# POSIX sh, no top-level side effects (definitions and comments only).
# The functions run in the CALLER's shell (bin/opk sets set -u only)
# and read the globals the dispatcher sets: LIBDIR, INSTALL_CONF and
# the ui_* helpers. git_heal_cli parses the subcommand BEFORE the sudo
# hop (usage errors need no elevation), then re-enters bin/opk as root
# (loop-guarded, the #479 a F24 shape) and dispatches.
#
# Explicit consent like wsl-add-opencode-1-fix (the issue #100 consent
# family): install/update never activate the hooks -- only `opk git-heal
# on` does. `on` (idempotent):
#   1. verifies the shipped pieces (heal script + five hooks),
#   2. re-renders the sudoers file from the template (the heal grant
#      line ships there; an install older than #671 would not carry
#      it yet -- this closes that gap without waiting for a kit
#      update),
#   3. sets the developer's global core.hooksPath to the kit hook dir
#      (repo hooks stay disabled for the developer -- the same
#      protective effect secure-git-config.md documents for the
#      /dev/null form, plus the heal),
#   4. heals every kit-managed gitdir once: enumerates every .git
#      under the conf roots RECURSIVELY (roots are scan roots like
#      /var/www/vhosts, the config.sh parent-registration shape --
#      depth-1 <root>/.git would find nothing), BOTH shapes -- the
#      classic directory and the POINTER FILE the git-protection
#      layout seals adopted checkouts into (#704 O4, issue #777: a
#      -type d find never matched the pointer, so the sweep healed
#      nothing on a pointer-shaped host); a pointer resolves through
#      _ghc_pt_target before it reaches the heal list -- after
#      re-validating every conf line reader-side (the files.md
#      root-op contract, #674 a A1: the uninstall-core reader mirror
#      -- a hand-edited system/scratch/agent-home line never steers
#      the root sweep).
# `off` removes ONLY the kit-owned hooksPath value (a foreign value is
# never touched) and leaves the sudoers grant in place (narrow,
# nothing invokes it without the hooksPath). `status` reports the
# state, the pieces and the per-root lockout situation.
#
# Test overrides (unit suite only, never set in production):
#   GH_SUDO     privileged-drop prefix (default sudo; "" runs the
#               developer-side git calls in place)
#   GH_LIBDIR   library base (default $LIBDIR, literal fallback)
#   GH_DEV_HOME developer home (default: getent on the install.conf
#               DEFAULT_USER; the override keeps unit tests off real
#               homes -- the sandbox policy forbids touching /home)

# _ghc_libdir: the library base everything below resolves against.
_ghc_libdir() {
    printf '%s' "${GH_LIBDIR:-${LIBDIR:-/usr/local/lib/opencode-permissions-kit}}"
}

# _ghc_key <key>: read one key from install.conf (doctor-style sed,
# never a source of a root-owned file). Quote-strip like the DOCTOR_USER
# idiom (#785 b A1): a hand-quoted value would keep its quotes through
# the owner compares — false lockout rows on every gitdir.
_ghc_key() {
    sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -n 1 | sed "s/^['\"]//;s/['\"]\$//"
}

# _ghc_devuser: the developer username; loud empty on a missing key
# (this is a kit-machine command, install.conf must exist).
_ghc_devuser() {
    _ghc_du=$(_ghc_key DEFAULT_USER)
    if [ -z "$_ghc_du" ]; then
        ui_error "DEFAULT_USER not found in $INSTALL_CONF — is the kit installed?"
        exit 1
    fi
    # Shape-gate the conf value (#896 S2, the openchamber #892 sibling
    # contract): a flag-shaped value passes the empty refusal verbatim
    # to the getent and sudo -u consumers — sudo's -u consumes the
    # token as its VALUE ("sudo: unknown user -n"), the confusing flag
    # error past this command's designed conf refusal. No canonical
    # developer literal — refuse, the sanitized form in the message
    # (pr-00263 a F9 class).
    case "$_ghc_du" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _ghc_bad="$(printf '%s' "$_ghc_du" | tr -c 'A-Za-z0-9_.-' '?')"
            ui_error "invalid DEFAULT_USER value in $INSTALL_CONF ('$_ghc_bad')"
            exit 1
            ;;
    esac
    printf '%s' "$_ghc_du"
}

# _ghc_agentuser: the agent username (OPENCODE_USER from install.conf,
# canonical fallback on an EMPTY value only — no charset gate here, a
# shape-invalid value is used verbatim; the identity taxonomy lives in
# internal/records/agent-identity-canonical.md).
_ghc_agentuser() {
    _ghc_au=$(_ghc_key OPENCODE_USER)
    printf '%s' "${_ghc_au:-opencode}"
}

# _ghc_getent_ok: absolute-value health gate over getent (issue #1278,
# the #1205 family posture / #1120 shape — the _gp_getent_ok twin):
# command -v output is operator-influenced via PATH — only an ABSOLUTE
# hit feeds the [ -x ] probe. A bare name (a shell function — the unit
# drives' stub spelling) and a relative hit (a cwd-PATH element
# classifying against THIS process's CWD) are both non-verdicts and
# rc 1. The named-cause row renders ONCE PER SHELL (stderr,
# UI_SILENT-honoring): the flag dies at every command-substitution
# boundary, so consumers that capture through $() (the devhome and
# dev-hooks-path captures) re-render per call — the N-render residual
# is accepted noise. Consumers refuse fail-closed with their own
# verdicts (_ghc_root_ok's rc 5, _ghc_devhome's empty answer and its
# callers' designed empty-home arms) and the row names the real cause
# the first time it bites.
_ghc_getent_ok() {
    _ghcgo_bin="$(command -v getent 2>/dev/null || true)"
    _ghcgo_ok=0
    case "$_ghcgo_bin" in
        /*) [ -x "$_ghcgo_bin" ] && _ghcgo_ok=1 ;;
    esac
    if [ "$_ghcgo_ok" -eq 1 ]; then
        return 0
    fi
    if [ -z "${_ghc_getent_warned:-}" ] && [ "${UI_SILENT:-0}" != 1 ]; then
        printf '%s\n' "git-heal: getent is required but not installed or not executable""\
 — home exclusions cannot be verified; affected operations refuse" >&2
        _ghc_getent_warned=1
    fi
    return 1
}

# _ghc_devhome <devuser>: home via getent (relocated homes included).
# GH_DEV_HOME is the unit-suite override (sandbox: never touch /home).
_ghc_devhome() {
    if [ -n "${GH_DEV_HOME:-}" ]; then
        printf '%s' "$GH_DEV_HOME"
        return 0
    fi
    # Issue #1278: the health gate keeps the by-name exec off a planted
    # binary; an unusable getent answers EMPTY (rc 0) so every caller's
    # designed empty-home arm fires — the same contract the
    # missing-user case has always had, now also covering the
    # planted-binary window. The gate's once-row names the cause.
    if ! _ghc_getent_ok; then
        return 0
    fi
    getent passwd "$1" 2>/dev/null | cut -d: -f6 || true
}

# _ghc_devgit <devuser> <devhome> <git-args...>: git AS THE DEVELOPER.
# The sudo hop drops to the user with the right HOME; the unit override
# (GH_SUDO set-and-empty) runs git in place with the scratch HOME --
# the -u/env prefix only exists on the sudo leg (an empty expansion
# would otherwise turn -u into the command word).
_ghc_devgit() {
    _gd_user="$1"
    _gd_home="$2"
    shift 2
    if [ -n "${GH_SUDO+x}" ] && [ -z "${GH_SUDO:-}" ]; then
        HOME="$_gd_home" git "$@"
    else
        ${GH_SUDO-sudo} -u "$_gd_user" env HOME="$_gd_home" git "$@"
    fi
}

# _ghc_hooksdir: the kit hook directory core.hooksPath must point at.
_ghc_hooksdir() {
    printf '%s/git-heal/hooks' "$(_ghc_libdir)"
}

# _ghc_hookspath_read <carrier>: ONE carrier file's own core.hooksPath
# value with multi-value attribution (#835 W1): echoes the value; rc 0 =
# a single value or the explicit hooks-disable empty, rc 1 = key absent
# or file missing, rc 2 = the key is defined MORE THAN ONCE, rc 3 = the
# carrier is NOT a regular file (a standing FIFO et al — refused, never
# opened; the root run would hang on the FIFO open). The read goes
# through --get-all and counts the lines: a multi-valued carrier
# has no single current value — the plain get answers with only the
# LAST line (probed git 2.56.1; older gits answered rc 2 empty), so a
# kit-owned duplicate hid behind a foreign last value and every
# plain-get reader ranked the carrier by a value the file does not
# unambiguously define. rc 2 propagates: callers refuse loud (git's own
# --unset refuses a multi-valued key too, rc 5). rc 3 propagates the
# same refusal posture — an unreadable-class carrier is as unrankable
# as a multi-valued one.
# #1264 disposition: the [ -f ] gate is a standing-non-regular refusal,
# not an atomicity claim — a regular carrier swapped to a FIFO in the
# one-spawn window between the gate and the git open still reaches the
# open (hang-only, no steering, no escalation; the developer's own
# home). Accepted residual, the swap-race class the #1180 markers name.
_ghc_hookspath_read() {
    # absent stays the read's rc 1 (missing) — only an EXISTING
    # non-regular carrier refuses rc 3.
    if [ -e "$1" ] && [ ! -f "$1" ]; then
        return 3
    fi
    _ghr_v=$(git config -f "$1" --get-all core.hooksPath 2>/dev/null) || return 1
    if [ "$(printf '%s\n' "$_ghr_v" | wc -l)" -gt 1 ]; then
        return 2
    fi
    printf '%s' "$_ghr_v"
    return 0
}

# _ghc_dev_hooks_path <devuser>: the developer's current global
# core.hooksPath value ('' when unset or the gitconfig unreadable).
# XDG-aware (#818 a G2): git's global layer is ~/.gitconfig MERGED
# over ~/.config/git/config — per key the ~/.gitconfig value wins. The
# write legs are native `--global` and land in XDG whenever
# ~/.gitconfig is absent (probed on git 2.56.1: no ~/.gitconfig gets
# created), so a reader addressing ~/.gitconfig only sees "unset" in
# an XDG-only home while the hooks keep firing.
# rc (new contract, #835 W1): rc 0 = a single merged value (possibly
# empty), rc 2 = a defining carrier is MULTI-VALUED — ambiguous, the
# callers refuse loud instead of ranking the carriers, rc 3 = a carrier
# at EITHER global-scope location is NOT a regular file (a standing
# FIFO et al) — refused the same way: the merge cannot be ranked while
# any carrier is unreadable-class, and the XDG fallback must not open a
# standing FIFO (the mixed-combo leak, probed rc 124 in pr-01259 round
# c). #1264 disposition: the both-regular gate below is a
# standing-non-regular refusal, not an atomicity claim — the regular→
# FIFO swap in the gate→open window stays accepted (hang-only, no
# steering; the developer's own home, the #1180 markers' posture).
_ghc_dev_hooks_path() {
    _ghc_dh=$(_ghc_devhome "$1")
    [ -n "$_ghc_dh" ] || return 0
    # #1264: a standing non-regular carrier at EITHER location refuses
    # the whole merged read BEFORE anything is opened — the OR-shaped
    # readability alternative would leak the mixed combo (FIFO at one
    # path + regular at the other passes an [ -r ] OR and git opens the
    # FIFO); the symlink-to-regular passes and is read through, the
    # accepted pre-existing shape.
    if { [ -e "$_ghc_dh/.gitconfig" ] && [ ! -f "$_ghc_dh/.gitconfig" ]; } ||
        { [ -e "$_ghc_dh/.config/git/config" ] &&
            [ ! -f "$_ghc_dh/.config/git/config" ]; }; then
        return 3
    fi
    _ghc_dv=""
    _ghc_dv_rc=0
    _ghc_dv=$(_ghc_hookspath_read "$_ghc_dh/.gitconfig") || _ghc_dv_rc=$?
    # rc 0 with empty output = the key is EXPLICITLY empty
    # (`git config --global core.hooksPath ""` — a real hooks-disable
    # idiom): git's per-key masking applies, the XDG value stays
    # masked, no fall-through (#818 b G2). Any other non-zero rc
    # (rc 1: key absent or file missing — the probed 2.56.1 table;
    # rc 128: malformed file — both non-zero either way) = the primary
    # does not define the key → XDG fallback (#818 c G3: the rc
    # attribution corrected; rc 1 and rc 128 behave identically here).
    # rc 2 (the multi-value carrier) and rc 3 (the non-regular carrier)
    # short-circuit BOTH directions: an ambiguous primary must not fall
    # through to a clean XDG value, and an ambiguous XDG must not
    # surface as the merged value.
    if [ "$_ghc_dv_rc" -eq 2 ] || [ "$_ghc_dv_rc" -eq 3 ]; then
        return "$_ghc_dv_rc"
    fi
    # [ -f ], not the former [ -r ]: the readability form passes a
    # standing FIFO (#1264 — unreachable past the gate above, kept as
    # the class-honest spelling).
    if [ "$_ghc_dv_rc" -ne 0 ] && [ -f "$_ghc_dh/.config/git/config" ]; then
        _ghc_dv=$(_ghc_hookspath_read "$_ghc_dh/.config/git/config") || _ghc_dv_rc=$?
        if [ "$_ghc_dv_rc" -eq 2 ] || [ "$_ghc_dv_rc" -eq 3 ]; then
            return "$_ghc_dv_rc"
        fi
    fi
    printf '%s' "$_ghc_dv"
}

# _ghc_state: echoes on | off | foreign | unknown. `foreign` means a
# hooksPath WE did not set (left untouched by `off`, warned about in
# `status`); `unknown` means the developer's gitconfig cannot be read —
# or core.hooksPath is defined more than once, so no single value
# exists to rank (#835 W1; the status row names both causes).
_ghc_state() {
    _ghc_st_dev=$(_ghc_devuser)
    _ghc_st_home=$(_ghc_devhome "$_ghc_st_dev")
    [ -n "$_ghc_st_home" ] || {
        echo unknown
        return 0
    }
    # XDG-aware readability gate (#818 a G2): either global file being
    # readable makes the state readable — an XDG-only home is a
    # readable home, not "unknown". The readability form passes a
    # standing FIFO ([ -r ] is a permission-bit check with no open,
    # #1264) — that is fine HERE: the only reads behind it run through
    # _ghc_dev_hooks_path, whose both-regular gate refuses the
    # non-regular carrier rc 3 before anything opens, and the mapping
    # below degrades it to the same unknown.
    if [ ! -r "$_ghc_st_home/.gitconfig" ] &&
        [ ! -r "$_ghc_st_home/.config/git/config" ]; then
        echo unknown
        return 0
    fi
    _ghc_st_cur=""
    _ghc_st_cur_rc=0
    _ghc_st_cur=$(_ghc_dev_hooks_path "$_ghc_st_dev") || _ghc_st_cur_rc=$?
    if [ "$_ghc_st_cur_rc" -eq 2 ] || [ "$_ghc_st_cur_rc" -eq 3 ]; then
        # #835 W1 / #1264: a multi-valued OR non-regular carrier has no
        # single rankable value — the state cannot be on/off/foreign,
        # so it degrades to the same loud unknown the unreadable-
        # gitconfig arm renders.
        echo unknown
        return 0
    fi
    if [ -z "$_ghc_st_cur" ]; then
        echo off
    elif [ "$_ghc_st_cur" = "$(_ghc_hooksdir)" ]; then
        echo on
    else
        echo foreign
    fi
}

# _ghc_pieces_ok: rc 0 when heal script + all five hooks exist in the
# library (version-skew guard -- `on` refuses to activate half a kit).
_ghc_pieces_ok() {
    _ghc_pc_dir="$(_ghc_libdir)/git-heal"
    [ -f "$_ghc_pc_dir/heal-index-head" ] || return 1
    [ -d "$_ghc_pc_dir/hooks" ] || return 1
    for _ghc_pc_h in post-merge post-checkout post-rewrite post-index-change post-commit; do
        [ -f "$_ghc_pc_dir/hooks/$_ghc_pc_h" ] || return 1
    done
    return 0
}

# _ghc_heal_once <gitdir>: run the root heal on one gitdir (already
# root here; GH_* env overrides pass through for the unit suite).
_ghc_heal_once() {
    "$(_ghc_libdir)/git-heal/heal-index-head" "$1"
}

# _ghc_py_probe: once-per-run python3 health probe (the status-core
# _st_py_ok / fs-baseline _fsb_py_ok shape, #710 a B1): the tee sits on
# the sweeps' DATA path, so a findable-but-broken interpreter (pyenv
# shim to a removed version) or a missing one must degrade LOUDLY to
# the plain cat passthrough — never hand the consumer loops an empty
# list over a dead tee (the silent false-green #221 a W3 exists for).
# The probe runs the SAME invocation shape as the tee it gates, with
# the interpreter's stderr VISIBLE (#244 c S3, the status-core shape;
# #710 b D1: the first probe is the diagnostic surface — a broken
# python3 names its real problem above the warn, an absent one is
# guarded off). No top-level state (definitions only, like the file
# header demands) — the :- guards carry it. Call ONCE from the MAIN
# shell before the sweep loops (#710 b D2): the tee call sites are
# pipeline forks, and a cache written inside a fork dies with it —
# forks inherit the main shell's cache vars.
_ghc_py_probe() {
    if [ "${_ghc_py_checked:-0}" != 1 ]; then
        _ghc_py_checked=1
        _ghc_py_ok=0
        command -v python3 >/dev/null 2>&1 &&
            python3 -I -c 'import sys, threading, time' >/dev/null &&
            _ghc_py_ok=1
        if [ "${_ghc_py_ok:-0}" != 1 ]; then
            printf '  warn: git-heal live progress unavailable (python3 missing or broken) — sweeps run without it\n' >&2
        fi
    fi
}

# _ghc_progress_tee <label>: newline-separated stdin -> stdout verbatim,
# plus — when stderr is a tty AND python3 is healthy — a "<label> — N
# done, M:SS" line rewritten once a second and erased at EOF. The
# status-core _st_progress_tee shape, line-based here (issue #695: the
# sweeps read newline lists, not NUL streams — the long walks used to
# run silent for minutes). python3 -I like every kit inline (a poisoned
# PYTHONHOME must not kill the display); non-tty stderr (pipes,
# captured output) sees the plain stream only, so nothing downstream
# parses progress frames. A failed health probe degrades to the plain
# passthrough (#710 a B1): the data path keeps its pre-#695 shape —
# zero python3 dependency — and the warn above names the reason.
_ghc_progress_tee() {
    _ghc_py_probe
    if [ "${_ghc_py_ok:-0}" != 1 ]; then
        # Bare cat: rc-preserving passthrough (the #265 class; #710 b
        # INFO adoption) — no call site observes the tee's rc today,
        # the honesty is free.
        cat
        return
    fi
    python3 -I -c '
import sys, threading, time
# Pure-ASCII source, glyphs via \u escapes (the argv-decode rule every
# kit python inline follows on 7-bit locales).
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
    line = "  %s \u2014 %d done, %d:%02d" % (label, count, el // 60, el % 60)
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
        line = sys.stdin.buffer.readline()
        if not line:
            break
        count += 1
        sys.stdout.buffer.write(line)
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

# _ghc_root_ok <line>: reader-side conf-line gate for the on-sweep
# (files.md contract — every consumer that runs root operations over
# the roots re-validates each line; the uninstall-core reader mirror,
# #674 a A1). rc 0: usable root, trailing "/" and "/." spellings
# stripped into _ghc_root_norm. rc 1: refused, form (non-absolute,
# dot/empty segment, whitespace, glob character #665); rc 2: refused,
# agent home; rc 3: refused, system path (incl. the bare "/"
# that strips to empty, #674 b D1); rc 4: refused, developer whole
# home (#1214, the #1213 reader twins' arm); rc 5: refused, the
# getent health gate (#1317 a H2 — its own rc so consumers name the
# gate instead of the form family) —
# the caller maps each rc to its skip line.
# The system-path, agent-home, whole-home and getent-gate arms sit
# behind GH_CONF_RELAX (unit scratch zones live under /tmp — under
# RELAX=1 no rc 5 returns); the form arms never relax.
# Strip BEFORE the form gate (#996 G1/G4, the _gh_root_ok/_gp_root_ok
# order): the report surfaces must accept the same spellings the hook
# fast path matches — a `x//` or `x/.` conf line renders rows instead
# of silently disagreeing with the hooks.
_ghc_root_ok() {
    _ghc_ro="$1"
    case "$_ghc_ro" in
        /*) ;;
        *) return 1 ;;
    esac
    while :; do
        case "$_ghc_ro" in
            */) _ghc_ro="${_ghc_ro%/}" ;;
            */.) _ghc_ro="${_ghc_ro%/.}" ;;
            *) break ;;
        esac
    done
    case "$_ghc_ro" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*) return 1 ;;
    esac
    # "/" strips to empty: rc 3 (system path), never the generic rc 1
    # form message — "/" is absolute and not malformed (#674 b D1).
    [ -n "$_ghc_ro" ] || return 3
    if [ "${GH_CONF_RELAX:-}" != "1" ]; then
        # Issue #1278: the home-exclusion legs below resolve through
        # getent; the health gate refuses the line with its OWN rc 5
        # (rc 1 is the form refusal — overloading it made every
        # consumer's `*` arm render "malformed" for valid lines on a
        # broken-getent host, #1317 a H2). The literal /home/<agent>
        # spelling alone cannot prove a relocated home, so the line is
        # not provably safe. The gate's once-row names the real cause.
        if ! _ghc_getent_ok; then
            return 5
        fi
        _ghc_ah=$(getent passwd "$(_ghc_agentuser)" 2>/dev/null | cut -d: -f6) ||
            true
        if [ "$_ghc_ro" = "/home/$(_ghc_agentuser)" ] ||
            { [ -n "$_ghc_ah" ] && [ "$_ghc_ro" = "$_ghc_ah" ]; }; then
            return 2
        fi
        # Developer whole-home refusal (rc 4, issue #1214 — the #1213
        # reader twins' arm joins the heal/protection reader family): a
        # legacy or hand-edited conf row on the DEVELOPER's whole home
        # would ride the on-sweep's find over every .git in the home and
        # re-pin the operand sets TO the agent (heal-index-head's own
        # gate carries the same arm). BEFORE the blocklist below: a
        # dev home spelled under an FHS prefix (/root, a scratch home
        # under /tmp in the unit suites) is a whole home first.
        # Identity-independent getent spelling (DEFAULT_USER from
        # install.conf, shape-gated to empty — the arm stays inert on a
        # damaged conf, never a per-line exit: this gate refuses conf
        # rows, it does not judge the conf's identity keys) + its
        # resolved twin, the #1213 mirror shape (realpath both sides —
        # an alias spelling of the home through a symlinked parent
        # matches too; a missing row whose parent exists still resolves
        # inert-by-non-match, a realpath failure empties the leg via
        # the || true degrade). No $HOME fallback (the reader twins'
        # round-a A3 direction: a direct-root run with a damaged conf
        # keeps the arm inert). Bind-mount aliases of the home stay
        # invisible to realpath — the family's recorded residual
        # (path-sane.sh, round b B14), carried here by name (#1290 a I2).
        _ghc_wh_du=$(_ghc_key DEFAULT_USER)
        case "$_ghc_wh_du" in
            *[!A-Za-z0-9_.-]* | [.-]* | *[.]) _ghc_wh_du="" ;;
        esac
        _ghc_wh_dh=""
        [ -n "$_ghc_wh_du" ] && _ghc_wh_dh="$(_ghc_devhome "$_ghc_wh_du")"
        if [ -n "$_ghc_wh_dh" ]; then
            _ghc_wh_res="$(realpath "$_ghc_ro" 2>/dev/null || true)"
            _ghc_wh_dh_res=""
            [ -n "$_ghc_wh_res" ] &&
                _ghc_wh_dh_res="$(realpath "$_ghc_wh_dh" 2>/dev/null || true)"
            if { [ -n "$_ghc_wh_res" ] && [ "$_ghc_ro" = "$_ghc_wh_dh" ]; } ||
                { [ -n "$_ghc_wh_res" ] && [ -n "$_ghc_wh_dh_res" ] &&
                    [ "$_ghc_wh_res" = "$_ghc_wh_dh_res" ]; }; then
                return 4
            fi
        fi
        case "$_ghc_ro" in
            # The writer's FHS-complete blocklist (sh/path-sane.sh
            # project_path_sane — same arms as every reader mirror).
            / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
                /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
                /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /tmp | /tmp/* | /var/tmp/* | \
                /usr | /usr/* | /var | /var/tmp | /var/account | /var/account/* | /var/backups | \
                /var/backups/* | /var/cache | /var/cache/* | /var/crash | /var/crash/* | /var/games | \
                /var/games/* | /var/lib | /var/lib/* | /var/local | /var/local/* | /var/lock | \
                /var/lock/* | /var/log | /var/log/* | /var/mail | /var/mail/* | /var/opt | \
                /var/opt/* | /var/run | /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
                return 3
                ;;
        esac
    fi
    _ghc_root_norm="$_ghc_ro"
    return 0
}

# _ghc_pt_target <file>: validate a .git POINTER FILE and derive the
# gitdir its heal-worthy operands live in (issue #777: the #704 O4
# layout seals every kit-managed checkout as `gitdir: <storage>/
# <name>.git` -- a FILE the sweeps' old -type d find never matched --
# and plain linked worktrees carry the same shape pointing at
# <gitdir>/worktrees/<id>). rc 0: candidate in _ghc_pt_out. rc 1:
# refused -- every arm except the regular-file gate rides a ui_detail
# skip note. Semantics:
#   - a REGULAR file only (review a C2): an entry swapped to a FIFO
#     in the find->resolve window is refused without a read -- the
#     one SILENT refusal class (a vanished or swapped entry is
#     attacker noise, no row -- the git-protection doctrine), and the
#     check->open window stays bounded, not eliminated (the pin
#     covers the pre-gate case; the race itself is the L5
#     accepted-window class);
#   - the first `gitdir: ` line wins (git writes exactly one);
#   - targets are ABSOLUTE, carry no control byte (a crafted target
#     must not reach report rows raw -- the _gp_rowkey class,
#     git-protection-core) and are form-gated after the strip-first
#     normalization -- trailing "/" and value-class "/." spellings
#     strip before the form arms, the shared _ghc_root_ok order
#     (#996/#966 conf-root family; parity made true, #1101);
#   - the relative spelling is the submodule form (gitdir: ../.git/
#     modules/<name>), and .git/modules is developer-pinned with no
#     group write by the fs baseline (#655 b Q4) -- healing into it
#     would fight the baseline, so the submodule class is out of the
#     sweep's scope by design;
#   - a NOMINATION restriction (review a C1): the resolved target
#     must be a child of the git-protection storage root or a
#     `.git`-named directory. Pointer files sit in agent-writable
#     trees, and heal-index-head's gates pass ANY HEAD+objects-shaped
#     directory under an allowlisted root -- without this restriction
#     a planted pointer could nominate, say, a developer's bare
#     `mirror.git` for a root chown of its operand set, a target the
#     pre-#777 -type d walk could never reach. The two accepted
#     classes are exactly the ones the kit itself deploys: storage
#     children and `.git`-named gitdirs (which the find already
#     enumerates as directories under the conf roots -- no widening).
#     The storage class is NOT plant-proof (#930 G6): the storage is
#     sticky+setgid+group-writable (3770, dev-owned) -- the sticky bit
#     blocks rename and removal of foreign entries, not creation, so
#     the agent CAN plant a directory there (docs/how-to/
#     git-protection.md "Limits" documents the same). This arm is
#     nomination hygiene, not a plant gate: a planted storage child
#     resolves here, and the impact is bounded because the heal only
#     ever WIDENS agent access (heal-index-head re-pins the operand
#     set TO the agent; it never re-owns to root or restricts). The
#     git-protection reheal sweep gates dev-owned entries separately
#     (_gp_reheal_storage) and never heals a plant.
#     Storage resolves like heal-index-head's own allowlist leg
#     (GH_STORAGE seam, then GITDIR_STORAGE from install.conf,
#     reader-side validated through _ghc_root_ok with its
#     trailing-slash and value-class "/." strip (#996/#966) --
#     review b B1/B2);
#   - a worktree registration target collapses to its COMMON gitdir
#     first (the hooks' --git-common-dir parity); a registration whose
#     common dir the pattern cannot recognize (a bare repo not named
#     *.git) is a foreign nomination and refused here, not by the
#     downstream shape gate; the module-level form collapses the same
#     way — `*.git/modules/<sub>/worktrees/<id>` (a worktree of a
#     checked-out submodule — probed, #907 c M1) maps to the module
#     gitdir, which the #906 pins hold: without the arm the
#     registration dir itself would be enumerated and drift-flagged
#     (sticky missing) on deliberately free ground; on a CLASSIC host
#     the collapsed module gitdir is no accepted class (not a .git
#     name, no storage behind it) — it refuses at the nomination
#     gate, whose skip row names the case (#1171 T2);
#   - everything downstream (allowlist, realpath, shape) stays
#     heal-index-head's own gate: this is enumeration hygiene — the
#     resolver never heals anything itself. It DOES steer which
#     gitdir the downstream surfaces enumerate and act on: the
#     module-level form's collapsed target (the module gitdir)
#     passes heal-index-head's gates and IS healed by the on-sweep —
#     the operand re-pin matches the hook path's pre-existing
#     behavior (--git-common-dir of a submodule worktree is the
#     module gitdir); the birth-net MODE leg is scoped off the
#     STORAGE layout's pinned module gitdirs there (#908 WO2 — the
#     storage-side #907 d M1 flip-flop closed; the classic heal pins
#     a container's direct children only, so the classic refs/heads
#     subtrees were never pinned and keep the full birth net —
#     re-derived #918 a Q1), so the on-sweep no longer loosens what
#     the storage pins hold.
_ghc_pt_target() {
    _ghc_pt_file=$1
    # Display twin (issue #1012 d AD5, e close-out, the #846 idiom): the
    # skip rows render the find-derived pointer path STRIPPED — the raw
    # value stays every [ -f ]/sed/case operand below.
    _ghc_pt_show="$(printf '%s' "$_ghc_pt_file" | tr -d '\000-\037\177')"
    [ -f "$_ghc_pt_file" ] || return 1
    # Review a A1 (L5 re-check, #875): the gate above is stale at open
    # time — a pointer name swapped to a FIFO in the window would hang
    # the blocking sed below (no writer); the regular-file re-check
    # fails the nomination instead.
    [ -f "$_ghc_pt_file" ] || return 1
    _ghc_pt_t=$(sed -n 's/^gitdir: //p' "$_ghc_pt_file" 2>/dev/null | head -n 1)
    case "$_ghc_pt_t" in
        '')
            ui_detail "skip (pointer): no gitdir: line: $_ghc_pt_show"
            return 1
            ;;
    esac
    case "$_ghc_pt_t" in
        /*) ;;
        *)
            ui_detail "skip (pointer): relative target (submodule form -- .git/modules is developer-pinned,""\
 never healed): $_ghc_pt_show"
            return 1
            ;;
    esac
    case "$_ghc_pt_t" in
        *[[:cntrl:]]*)
            ui_detail "skip (pointer): target carries a control byte: $_ghc_pt_show"
            return 1
            ;;
    esac
    # Strip-first (#1101, the conf-root family's shared order): the
    # value-class "/." spelling normalizes beside the trailing "/"
    # before the form gate -- the bare "/." is 2 bytes and stays
    # unstripped, refusing at the form arms (the family split).
    # The ? anchors are the split's other half (review a S1/Q4): a
    # residual dot spelling ("//.", "<stor>/.") strips to a
    # gate-passing plain value and refuses at the FOREIGN arm where
    # its raw form refused malformed (same rc 1), and bare "/"
    # refuses foreign here while _ghc_root_ok's *-anchored arms
    # strip it to empty for the rc-3 system-path refusal --
    # acceptance parity holds on every spelling.
    while :; do
        case "$_ghc_pt_t" in
            ?*/) _ghc_pt_t="${_ghc_pt_t%/}" ;;
            ?*/.) _ghc_pt_t="${_ghc_pt_t%/.}" ;;
            *) break ;;
        esac
    done
    [ -n "$_ghc_pt_t" ] || {
        ui_detail "skip (pointer): target is the filesystem root: $_ghc_pt_show"
        return 1
    }
    case "$_ghc_pt_t" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
            ui_detail "skip (pointer): malformed target (dot, empty segment, whitespace, or glob): $_ghc_pt_show"
            return 1
            ;;
    esac
    case "$_ghc_pt_t" in
        *.git/worktrees/*) _ghc_pt_t="${_ghc_pt_t%/worktrees/*}" ;;
        *.git/modules/*/worktrees/*) _ghc_pt_t="${_ghc_pt_t%/worktrees/*}" ;;
    esac
    # nomination gate (review a C1): storage child or `.git`-named.
    case "${_ghc_pt_t##*/}" in
        .git)
            _ghc_pt_out="$_ghc_pt_t"
            return 0
            ;;
    esac
    _ghc_pt_stor="${GH_STORAGE:-$(_ghc_key GITDIR_STORAGE)}"
    # Storage validation — heal-index-head's own leg's parity (review
    # b B1/B2): the value is reader-side re-validated through
    # _ghc_root_ok (absolute, form-clean, no system path or agent
    # home — the #674 a A1 reader mirror; _ghc_root_norm carries the
    # family strip arms -- trailing "/" and value-class "/." --
    # #996/#966 + #765 a M2). An empty (missing key — the
    # DEFAULT, non-adopted host), relative, `none`-marked or refused
    # storage DISABLES the storage arm entirely: an unvalidated empty
    # pattern would degenerate to `/*` and accept EVERY absolute
    # target (review b B1), and a hand-edited value would steer the
    # read-only report surfaces (B2). `.git`-named targets stay the
    # only accepted class without a storage.
    _ghc_pt_stor_ok=0
    _ghc_pt_rk=0
    _ghc_root_ok "$_ghc_pt_stor" || _ghc_pt_rk=$?
    if [ "$_ghc_pt_rk" -eq 0 ] && [ -n "$_ghc_root_norm" ]; then
        _ghc_pt_stor="$_ghc_root_norm"
        _ghc_pt_stor_ok=1
    fi
    if [ "$_ghc_pt_stor_ok" = 1 ]; then
        case "$_ghc_pt_t" in
            "$_ghc_pt_stor"/*)
                _ghc_pt_out="$_ghc_pt_t"
                return 0
                ;;
        esac
    fi
    # #1317 a H2: the gate's own rc (5) gets its own row — the
    # fall-through below would misattribute an unvalidated storage arm
    # to the "foreign, planted" family.
    if [ "$_ghc_pt_rk" -eq 5 ]; then
        ui_detail "skip (pointer): getent unusable — the storage root cannot be validated: $_ghc_pt_show"
        return 1
    fi
    # #1171 T2: the row NAMES the classic submodule-worktree case (the
    # module-worktree collapse lands here on classic hosts — a
    # git-produced kit-adjacent shape, dev-pinned by design, which the
    # heal hooks DO heal via --git-common-dir) so the operator stops
    # hunting a plant that is not there. The gate stays closed: a
    # module gitdir is developer-pinned by the fs baseline (#655
    # b Q4), the relative-form refusal's rationale above stands.
    ui_detail "skip (pointer): target outside the storage root and not a .git dir -- foreign, planted, or""\
 a classic submodule worktree .git/modules/<sub> (dev-pinned by design, the hooks heal it):""\
 $_ghc_pt_show"
    return 1
}

_git_heal_on() {
    _ghc_on_dev=$(_ghc_devuser)
    _ghc_on_home=$(_ghc_devhome "$_ghc_on_dev")
    if [ -z "$_ghc_on_home" ] || [ ! -d "$_ghc_on_home" ]; then
        # #1317 a H5: the gate's empty answer is not a missing user —
        # name the gate when it refused, the passwd-entry cause else.
        if ! _ghc_getent_ok; then
            ui_error "git-heal: the getent health gate refused — cannot resolve the home of $_ghc_on_dev"
        else
            ui_error "git-heal: no home for user $_ghc_on_dev — cannot set core.hooksPath"
        fi
        exit 1
    fi
    # Display twin (issue #1263, the #1070/#921 idiom): _ghc_on_home is
    # getent probe output over a hand-editable root-owned passwd db
    # (GH_DEV_HOME is the unit seam, never set in production), no shape
    # gate covers it — every byte outside the path allowlist
    # (A-Za-z0-9_./-) becomes '?'; the raw home stays every operand
    # below (the carrier reads, the config writes).
    _ghc_on_home_disp="$(printf '%s' "$_ghc_on_home" | tr -c 'A-Za-z0-9_./-' '?')"
    # Foreign-value guard (#818 a G3, the issue #100 consent
    # discipline): `on` is the one leg that WRITES the global
    # core.hooksPath, and it used to overwrite a foreign value (a
    # developer's lefthook/pre-commit setup) unrecoverably — while
    # off, uninstall and status all deliberately refuse foreign
    # values. Refuse loud BEFORE anything is touched (the sudoers
    # render below would already be a mutation), name the value, leave
    # it untouched.
    _ghc_on_cur=""
    _ghc_on_cur_rc=0
    _ghc_on_cur=$(_ghc_dev_hooks_path "$_ghc_on_dev") || _ghc_on_cur_rc=$?
    # Display twin of the git-config-derived hooksPath value (issue
    # #1012 f AF2, the #846 idiom): the refusal detail renders STRIPPED;
    # the raw value stays the comparison operand below.
    _ghc_on_cur_show="$(printf '%s' "$_ghc_on_cur" | tr -d '\000-\037\177')"
    if [ "$_ghc_on_cur_rc" -eq 3 ]; then
        # #1264: refuse BEFORE anything is touched (the foreign-value
        # guard's consent discipline): a non-regular carrier (a standing
        # FIFO et al) cannot be ranked, and the write legs would open it
        # — the merged read refused it rc 3 before any open.
        ui_error "git-heal: a global gitconfig location for $_ghc_on_dev is not a regular file — refusing to touch it"
        ui_detail "(inspect with: ls -l $_ghc_on_home_disp/.gitconfig"
        ui_detail "and $_ghc_on_home_disp/.config/git/config — remove or replace the"
        ui_detail "non-regular file yourself, then re-run 'sudo opk git-heal on')"
        exit 1
    fi
    if [ "$_ghc_on_cur_rc" -eq 2 ]; then
        # #835 W1: refuse BEFORE anything is touched (the foreign-value
        # guard's consent discipline): a multi-valued carrier has no
        # single current value, and the write below would collapse it
        # to one value unrecoverably.
        ui_error "git-heal: core.hooksPath for $_ghc_on_dev is defined more than once — refusing to touch it"
        ui_detail "(inspect with: git config -f $_ghc_on_home_disp/.gitconfig --get-all core.hooksPath"
        ui_detail "and the same for $_ghc_on_home_disp/.config/git/config — clear the duplicate"
        ui_detail "lines yourself, then re-run 'sudo opk git-heal on')"
        exit 1
    fi
    if [ -n "$_ghc_on_cur" ] && [ "$_ghc_on_cur" != "$(_ghc_hooksdir)" ]; then
        ui_error "git-heal: core.hooksPath for $_ghc_on_dev holds a foreign value — leaving it untouched"
        ui_detail "($_ghc_on_cur_show)"
        ui_detail "remove it yourself as $_ghc_on_dev (git config --global --unset core.hooksPath, or"
        ui_detail "delete the core.hooksPath line from ~/.gitconfig / ~/.config/git/config —"
        ui_detail "the unset can miss the XDG carrier on older gits),"
        ui_detail "then re-run 'sudo opk git-heal on'"
        exit 1
    fi
    if ! _ghc_pieces_ok; then
        ui_error "git-heal: heal hooks incomplete under $(_ghc_libdir)/git-heal — run 'sudo opk update' first"
        exit 1
    fi
    # Sudoers first: without the grant the hooks would fire but the
    # heal could never elevate (a kit installed before #671 carries a
    # template without the line). Sudoers_deploy validates with visudo
    # and stages atomically; it refuses loud on any failure.
    if [ -f "$(_ghc_libdir)/sh/sudoers-deploy.sh" ] &&
        [ -f "$(_ghc_libdir)/templates/sudoers.template" ]; then
        # shellcheck disable=SC1090
        SD_SUDO="" . "$(_ghc_libdir)/sh/sudoers-deploy.sh" ||
            {
                ui_error "git-heal: could not source sudoers-deploy.sh"
                exit 1
            }
        if ! SD_SUDO="" sudoers_deploy "$(_ghc_libdir)/templates/sudoers.template" "$_ghc_on_dev"; then
            ui_error "git-heal: sudoers re-render failed — nothing else was changed"
            exit 1
        fi
    else
        ui_error "git-heal: sudoers-deploy.sh or sudoers.template missing under""\
 $(_ghc_libdir) — run 'sudo opk update' first"
        exit 1
    fi
    ui_info "Setting the developer's global core.hooksPath to the kit heal hooks ..."
    # #818 a G5: post-index-change needs git >= 2.31 (the hook type
    # arrived there; the kit's tested floor is 2.30 — git-check.sh).
    # Below 2.31 the index-write family (add/reset/read-tree/stale
    # status refresh) has NO carrier — git does not know the hook name
    # — and the miss is invisible to the audit log: the hook never
    # fires, so the log gains no rows at all (success or #820 G6
    # failure rows alike). Warn at activation (soft floor, never an
    # abort — the other four carriers still cover their operations;
    # the probe runs through the developer's own git invocation shape).
    _ghc_on_gitver=$(_ghc_devgit "$_ghc_on_dev" "$_ghc_on_home" --version 2>/dev/null || true)
    _ghc_on_gv=$(printf '%s\n' "$_ghc_on_gitver" |
        sed -n 's/^git version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p')
    [ -n "$_ghc_on_gv" ] || _ghc_on_gv="0 0"
    if printf '%s\n' "$_ghc_on_gv" |
        awk '{ exit ($1 < 2 || ($1 == 2 && $2 < 31)) ? 0 : 1 }'; then
        ui_warn "git-heal: git $_ghc_on_gitver is below 2.31 — the post-index-change carrier"
        ui_warn "never fires there (the index-write family: add/reset/read-tree/stale status);"
        ui_warn "the other four hooks cover their operations; upgrade git for full coverage"
    fi
    if ! _ghc_devgit "$_ghc_on_dev" "$_ghc_on_home" \
        config --global core.hooksPath "$(_ghc_hooksdir)"; then
        ui_error "git-heal: could not write core.hooksPath for $_ghc_on_dev"
        exit 1
    fi
    # Heal every kit-managed gitdir once: enumerate the .git dirs
    # under each projects.conf root (the same universe the hook
    # allowlist covers — roots are SCAN roots like /var/www/vhosts,
    # not project dirs, so depth-1 would find nothing), with every
    # conf line re-validated reader-side first (files.md contract,
    # #674 a A1). No path-sane sourcing here by design: the reader
    # mirror is the house shape (uninstall-core, update-core, config
    # refresh, bin/opk handover all ship inline mirrors).
    _ghc_on_conf="${GH_PROJECTS_CONF:-/etc/opencode-permissions-kit/projects.conf}"
    if [ -f "$_ghc_on_conf" ]; then
        # Main-shell pre-probe (#710 b D2): the tee call sites below
        # are pipeline forks — without this the probe re-runs and the
        # warn re-prints once per root (N+1 on a broken-python3 host).
        # Forks inherit the cache the main shell just wrote.
        _ghc_py_probe
        _ghc_on_list=$(mktemp) || {
            ui_error "git-heal: mktemp failed — cannot enumerate heal targets"
            exit 1
        }
        # Raw .git entries stage separately from the resolved candidate
        # list (#777): the resolver's skip notes ride ui_detail (stdout)
        # and must never leak into the data list a pipeline feeds.
        _ghc_on_raw=$(mktemp) || {
            ui_error "git-heal: mktemp failed — cannot stage the .git scan"
            rm -f "$_ghc_on_list" || true
            exit 1
        }
        while IFS= read -r _ghc_on_root; do
            case "$_ghc_on_root" in '' | '#'*) continue ;; esac
            _ghc_rk_rc=0
            _ghc_root_ok "$_ghc_on_root" || _ghc_rk_rc=$?
            if [ "$_ghc_rk_rc" -ne 0 ]; then
                case "$_ghc_rk_rc" in
                    2) _ghc_on_why="agent home is never a project root" ;;
                    3) _ghc_on_why="system path is never a project root" ;;
                    4) _ghc_on_why="developer whole home is never a project root" ;;
                    5) _ghc_on_why="getent unusable — home exclusions unprovable" ;;
                    *) _ghc_on_why="not an absolute root, or malformed (dot, empty segment, whitespace, or glob)" ;;
                esac
                # Render strip (issue #1012 a A8/b AB2, the #846 idiom): the
                # refusal note prints the REFUSED conf line stripped —
                # the malformed population is exactly the class
                # wrapper_refusal strips. The raw value was the
                # normalizer's operand ABOVE; the accepted path continues
                # on the normalized form.
                _ghc_on_show="$(printf '%s' "$_ghc_on_root" | tr -d '\000-\037\177')"
                ui_detail "skip (conf): $_ghc_on_why: $_ghc_on_show"
                continue
            fi
            _ghc_on_root="$_ghc_root_norm"
            [ -d "$_ghc_on_root" ] || continue
            # rc contract (#710 a B2): the pipeline's rc is the tee's —
            # the cat fallback passes find's stream through unchanged,
            # and find's own rc (partial walk on an unreadable subtree)
            # was already swallowed by the pre-#695 `|| true` shape.
            # BOTH .git shapes (#777): the classic directory and the
            # pointer FILE — the _gp_projects spelling. The
            # enumeration universe ENDS here (#996 G5, recorded
            # boundary): a symlinked .git matches neither type and is
            # deliberately not enumerated (rare, self-limiting — the
            # hooks cover the layout from the first developer git op;
            # docs/how-to/git-heal-hooks.md "Limits").
            find "$_ghc_on_root" -name .git \( -type d -o -type f \) 2>/dev/null |
                _ghc_progress_tee "finding .git entries" >>"$_ghc_on_raw" || true
        done <"$_ghc_on_conf"
        # Resolve in the MAIN shell (#777): directories pass through,
        # pointer files through _ghc_pt_target (a worktree pointer
        # contributes its common gitdir — the same target the main
        # checkout's pointer names, so dedup follows). Main shell on
        # purpose: skip notes are ui_detail calls, and a pipeline fork
        # would fold them into the data list.
        while IFS= read -r _ghc_on_e; do
            [ -n "$_ghc_on_e" ] || continue
            if [ -d "$_ghc_on_e" ]; then
                printf '%s\n' "$_ghc_on_e" >>"$_ghc_on_list"
                continue
            fi
            if _ghc_pt_target "$_ghc_on_e"; then
                printf '%s\n' "$_ghc_pt_out" >>"$_ghc_on_list"
            fi
        done <"$_ghc_on_raw"
        rm -f "$_ghc_on_raw" || true
        LC_ALL=C sort -u -o "$_ghc_on_list" "$_ghc_on_list" 2>/dev/null ||
            ui_detail "git-heal: dedup sort failed — duplicate candidates may heal twice"
        _ghc_progress_tee "re-pinning operands" <"$_ghc_on_list" |
            while IFS= read -r _ghc_on_gd; do
                if _ghc_heal_once "$_ghc_on_gd"; then
                    # rc-true is "the heal ran", not "every chown
                    # succeeded": the heal exits 0 even when an operand's
                    # chown failed (it must never break a git op), so the
                    # detail line names the run, not a per-file result
                    # (#674 a A2 — the audit log carries those; the
                    # failure rows ride it too since #820 G6).
                    ui_detail "operand set re-pinned for $(printf '%s' "$_ghc_on_gd" | tr -d '\000-\037\177')"
                else
                    ui_detail "operand heal skipped for $(printf '%s' "$_ghc_on_gd" | tr -d '\000-\037\177') (see messages above)"
                fi
            done
        # Layer separation (issue #695: the old "heal ran for" wording
        # read as "this .git is healed now" while only the operand set
        # was re-pinned): name what the sweep did NOT do, and where
        # those bits come from — the fs baseline, which a plain
        # `opk update` re-applies when its semantics change (issue #696),
        # and for adopted checkouts the git-protection heal, whose own
        # pass re-applies them since #779 (the storage reheal sweep).
        if [ -s "$_ghc_on_list" ]; then
            # Wrap discipline (#782): quoted commands never break across
            # output lines — "'sudo opk / update'" read as two commands.
            # The "issue #779" tail is gone with this re-wrap: #695's
            # no-issue-IDs-in-user-facing-output sweep missed this site
            # (it shipped after that sweep); the row names the thing.
            ui_detail "operand sweep only: the gitdir-level bits (sticky .git,"
            ui_detail "dev-owned config/hooks) ride the group baseline — re-applied"
            ui_detail "by 'sudo opk update' when its semantics change; for adopted"
            ui_detail "(pointer-file) checkouts those bits live on the storage"
            ui_detail "gitdir — the git-protection heal sets them at adoption time"
            ui_detail "and re-applies them on every 'sudo opk update' /"
            ui_detail "'sudo opk git-protection on' (the storage reheal sweep)"
        fi
        rm -f "$_ghc_on_list" || true
    fi
    ui_success "git heal hooks active — developer git operations now re-pin"
    ui_success "the measured operand set (.git/index, .git/HEAD and the widened"
    ui_success "operand carriers, each only when present) to the agent user (repo"
    ui_success "hooks stay off for the developer; hooksPath=$(_ghc_hooksdir))"
}

# _ghc_off_unset_kit <dev> <home>: unset every carrier file whose OWN
# value is the kit hooksdir — kit bytes only, the #100 consent
# discipline: a foreign value is never modified, only reported.
# Version-independent by explicit -f (older gits operate on
# ~/.gitconfig only; the CI unit lane caught that split, #818 a G2
# followup). A kit copy in both files is masked-but-real: every
# kit-owned carrier is unset, or a stale one resurfaces as the next
# read's value. A MULTI-VALUED carrier (#835 W1) is neither unset nor
# ranked: it is counted failed — the caller's pre-scan (in _git_heal_off)
# refuses before this sweep runs, so the rc-2 arm here is the
# between-reads defense only. Echoes the carrier paths actually unset as
# DISPLAY copies (issue #1263, the per-iteration #1070/#921 scrub — the
# caller renders the list, never an operand); rc 1 when any unset failed
# (a multi carrier counts).
_ghc_off_unset_kit() {
    _ghouk_dev=$1
    _ghouk_home=$2
    _ghouk_ok=1
    _ghouk_unsets_disp=""
    for _ghouk_f in "$_ghouk_home/.gitconfig" \
        "$_ghouk_home/.config/git/config"; do
        # The readability form passes a standing FIFO ([ -r ] is a
        # permission-bit check with no open, #1264) — safe HERE: the
        # reader behind refuses the non-regular carrier rc 3 before any
        # open (the counted-failed arm below), the same posture as the
        # _ghc_state gate.
        [ -r "$_ghouk_f" ] || continue
        _ghouk_v=""
        _ghouk_v_rc=0
        _ghouk_v=$(_ghc_hookspath_read "$_ghouk_f") || _ghouk_v_rc=$?
        if [ "$_ghouk_v_rc" -eq 2 ]; then
            # #835 W1: ambiguous carrier — counted failed (defense in
            # depth: the caller's pre-scan already refused every multi
            # carrier before anything was unset).
            _ghouk_ok=0
            continue
        fi
        if [ "$_ghouk_v_rc" -eq 3 ]; then
            # #1264: non-regular carrier — counted failed like the multi
            # arm (the reader refused it rc 3 without opening it; the
            # caller's pre-scan arm catches a standing one, this is the
            # between-reads defense).
            _ghouk_ok=0
            continue
        fi
        [ "$_ghouk_v_rc" -eq 0 ] || continue
        [ "$_ghouk_v" = "$(_ghc_hooksdir)" ] || continue
        if _ghc_devgit "$_ghouk_dev" "$_ghouk_home" \
            config -f "$_ghouk_f" --unset core.hooksPath; then
            # The list is display data (the caller renders it, never an
            # operand): the carrier twin derives per iteration (issue
            # #1263, the uninstall _un_gh_f_disp mirror) — the NAMED
            # twin keeps the site visible to the strict assignment-shape
            # sweep the inline-per-append form dodged (#1309 a D3); the
            # raw path stays every operand above (the read, the unset).
            _ghouk_f_disp="$(printf '%s' "$_ghouk_f" | tr -c 'A-Za-z0-9_./-' '?')"
            _ghouk_unsets_disp="$_ghouk_unsets_disp $_ghouk_f_disp"
        else
            _ghouk_ok=0
        fi
    done
    printf '%s' "${_ghouk_unsets_disp# }"
    [ "$_ghouk_ok" -eq 1 ]
}

_git_heal_off() {
    _ghc_off_dev=$(_ghc_devuser)
    _ghc_off_home=$(_ghc_devhome "$_ghc_off_dev")
    if [ -z "$_ghc_off_home" ] || [ ! -d "$_ghc_off_home" ]; then
        # #1317 a H5: the on-arm twin above — gate refusal vs missing
        # user carry their own rows.
        if ! _ghc_getent_ok; then
            ui_error "git-heal: the getent health gate refused — cannot resolve the home of $_ghc_off_dev"
        else
            ui_error "git-heal: no home for user $_ghc_off_dev — cannot unset core.hooksPath"
        fi
        exit 1
    fi
    # Display twin (issue #1263, the #1070/#921 idiom — the on-arm twin
    # above): _ghc_off_home is getent probe output over a hand-editable
    # root-owned passwd db, no shape gate covers it — every byte outside
    # the path allowlist (A-Za-z0-9_./-) becomes '?'; the raw home stays
    # every operand below (the carrier reads, the unsets).
    _ghc_off_home_disp="$(printf '%s' "$_ghc_off_home" | tr -c 'A-Za-z0-9_./-' '?')"
    _ghc_off_cur=""
    _ghc_off_cur_rc=0
    _ghc_off_cur=$(_ghc_dev_hooks_path "$_ghc_off_dev") || _ghc_off_cur_rc=$?
    # Display twin (issue #1012 f AF2, the #846 idiom): the refusal
    # detail renders STRIPPED; the raw value stays the operands below.
    _ghc_off_cur_show="$(printf '%s' "$_ghc_off_cur" | tr -d '\000-\037\177')"
    if [ "$_ghc_off_cur_rc" -eq 3 ]; then
        # #1264: a non-regular carrier (a standing FIFO et al) cannot be
        # ranked and the sweep below would open it — refuse with NOTHING
        # changed (the consent-first shape the multi refusal carries).
        ui_error "git-heal: a global gitconfig location for $_ghc_off_dev is not a regular file — refusing to unset"
        ui_detail "(inspect with: ls -l $_ghc_off_home_disp/.gitconfig"
        ui_detail "and $_ghc_off_home_disp/.config/git/config — remove or replace the"
        ui_detail "non-regular file yourself, then re-run 'sudo opk git-heal off')"
        exit 1
    fi
    if [ "$_ghc_off_cur_rc" -eq 2 ]; then
        # #835 W1: a multi-valued carrier hides a kit-owned line behind
        # the last value (or behind git's own multi-refusal) — off
        # cannot tell which bytes are kit-owned, so it refuses loud
        # instead of leaving a resurrector behind.
        ui_error "git-heal: core.hooksPath for $_ghc_off_dev is defined more than once — refusing to unset"
        ui_detail "(inspect with: git config -f $_ghc_off_home_disp/.gitconfig --get-all core.hooksPath"
        ui_detail "and the same for $_ghc_off_home_disp/.config/git/config — if every value is the kit"
        ui_detail "hook dir, --unset-all clears them; a mixed kit+foreign carrier is yours to edit)"
        exit 1
    fi
    # #857 a F1/F3: the sweep below runs in command-substituted
    # subshells in the off arms — a helper-owned global cannot carry
    # state back to the parent (the first cut read it under set -u and
    # died "parameter not set" right after its success line). The
    # multi detection therefore runs HERE, in the parent, BEFORE
    # anything is unset — the consent-first shape: any ambiguous
    # carrier refuses the whole off with NOTHING changed (the first
    # cut unset the clean kit carrier and then reported "left
    # untouched", a dishonest partial refusal).
    _ghc_off_multi=""
    _ghc_off_multi_disp=""
    _ghc_off_nonreg=""
    _ghc_off_nonreg_disp=""
    for _ghc_off_f in "$_ghc_off_home/.gitconfig" \
        "$_ghc_off_home/.config/git/config"; do
        # The readability form passes a standing FIFO ([ -r ] is a
        # permission-bit check with no open, #1264) — safe HERE: the
        # reader behind refuses the non-regular carrier rc 3 before any
        # open (the collect arm below), the same posture as the
        # _ghc_state gate.
        [ -r "$_ghc_off_f" ] || continue
        # Carrier display twin derives per iteration (issue #1263, the
        # uninstall _un_gh_multi_disp idiom): the carrier derives from
        # the un-gated getent home, so the refusal row rides the
        # scrubbed copy; the raw path stays the read operand below.
        _ghc_off_f_disp="$(printf '%s' "$_ghc_off_f" | tr -c 'A-Za-z0-9_./-' '?')"
        _ghc_off_pre_rc=0
        _ghc_off_pre_v=$(_ghc_hookspath_read "$_ghc_off_f") || _ghc_off_pre_rc=$?
        if [ "$_ghc_off_pre_rc" -eq 2 ]; then
            _ghc_off_multi="$_ghc_off_multi $_ghc_off_f"
            _ghc_off_multi_disp="$_ghc_off_multi_disp $_ghc_off_f_disp"
        elif [ "$_ghc_off_pre_rc" -eq 3 ]; then
            # #1264: the between-reads defense — the merged read above
            # already refused a standing non-regular carrier, this arm
            # catches one planted in the window before the sweep. The
            # reader refused it rc 3 without opening it.
            _ghc_off_nonreg="$_ghc_off_nonreg $_ghc_off_f"
            _ghc_off_nonreg_disp="$_ghc_off_nonreg_disp $_ghc_off_f_disp"
        fi
    done
    if [ -n "$_ghc_off_nonreg" ]; then
        # Visible byte change vs the pre-#1263 multi row is not the
        # model here — this arm mirrors it verbatim for its own cause
        # (#1264): nothing was unset, the row names the refused files.
        ui_error "git-heal: a global gitconfig location is not a regular file in:""\
${_ghc_off_nonreg_disp# } — refusing to unset (nothing changed)"
        ui_detail "(inspect with: ls -l <file>; remove or replace the non-regular"
        ui_detail "file yourself, then re-run 'sudo opk git-heal off')"
        exit 1
    fi
    if [ -n "$_ghc_off_multi" ]; then
        # Visible byte change vs the pre-#1263 row (#1309 a D2): the old
        # accumulator rendered "in: path" (a leading space from
        # accumulate-onto-empty); the ${# } strip mirrors the uninstall
        # refusal row and renders "in:path".
        ui_error "git-heal: core.hooksPath defined more than once in:""\
${_ghc_off_multi_disp# } — refusing to unset (nothing changed)"
        ui_detail "(inspect with git config -f <file> --get-all core.hooksPath;"
        ui_detail "clear the duplicate lines yourself, then re-run 'sudo opk git-heal off')"
        exit 1
    fi
    # #818 c G1: the merged read can say foreign or empty while a
    # KIT-OWNED copy sits masked in a carrier (the on-leg itself
    # writes XDG whenever ~/.gitconfig is absent; a later foreign
    # writer or the documented hooks-disable empty value masks it —
    # the hooks RESURRECT when the mask clears). The kit's own copy
    # is kit bytes, never #100-protected: every branch sweeps the
    # carriers and unsets kit-owned values, with a detail line when
    # a masked copy was removed. Foreign carriers stay untouched. The
    # captured list is the helper's DISPLAY copy (its own scrub, #1263):
    # the detail row below renders it, nothing else consumes it.
    _ghc_off_masked_disp=""
    _ghc_off_mask_rc=0
    if [ "$_ghc_off_cur" = "$(_ghc_hooksdir)" ]; then
        # #818 d G1: the helper's echo is discarded here — the merged
        # value IS the kit path (nothing is masked), the success row
        # already names what happened, and an uncaptured call would
        # leak the carrier paths as a bare unlabeled stdout line
        # outside the ui vocabulary (branches 2/3 capture for the
        # masked-copy detail).
        if _ghc_off_unset_kit "$_ghc_off_dev" "$_ghc_off_home" >/dev/null; then
            ui_success "git heal hooks off — core.hooksPath unset for $_ghc_off_dev"
        else
            ui_error "git-heal: could not unset core.hooksPath for $_ghc_off_dev"
            exit 1
        fi
    elif [ -z "$_ghc_off_cur" ]; then
        _ghc_off_masked_disp=$(_ghc_off_unset_kit "$_ghc_off_dev" "$_ghc_off_home") ||
            _ghc_off_mask_rc=$?
        ui_success "git heal hooks already off (no core.hooksPath set)"
    else
        _ghc_off_masked_disp=$(_ghc_off_unset_kit "$_ghc_off_dev" "$_ghc_off_home") ||
            _ghc_off_mask_rc=$?
        ui_success "git heal hooks off — core.hooksPath holds a foreign value"
        ui_detail "($_ghc_off_cur_show) — left untouched"
    fi
    if [ -n "$_ghc_off_masked_disp" ]; then
        ui_detail "masked kit-owned copy unset from: $_ghc_off_masked_disp"
    fi
    if [ "$_ghc_off_mask_rc" -ne 0 ]; then
        ui_error "git-heal: could not unset a masked kit-owned core.hooksPath for $_ghc_off_dev"
        exit 1
    fi
}

_git_heal_status() {
    _ghc_stt_dev=$(_ghc_devuser)
    _ghc_stt_agent=$(_ghc_agentuser)
    _ghc_stt_state=$(_ghc_state)
    case "$_ghc_stt_state" in
        on)
            ui_info "git-heal: ON — heal hooks active (core.hooksPath=$(_ghc_hooksdir))"
            ;;
        off)
            ui_info "git-heal: OFF — run 'sudo opk git-heal on' to keep the agent's"
            ui_info "        main-checkout git workflow (git add / git switch) green"
            ;;
        foreign)
            # Same state word the opk status / doctor rows render for a
            # foreign hooksPath ("OFF — ...", #674 a C6): one vocabulary
            # across the two surfaces the how-to documents as parallel.
            # Guard hint mirrors the status-core/doctor-core twins; its
            # #818 a G3 cite moved here from the rendered rows.
            _ghc_stt_cur=""
            # rc absorbed (pr-01059 a a5): the state word above already
            # consumed the rc-2 multi-valued refusal (unknown) — this
            # display-only re-read degrades to the empty-parens row on
            # a mid-run race, the pre-inline-call shape.
            _ghc_stt_cur=$(_ghc_dev_hooks_path "$_ghc_stt_dev") || true
            # Display twin of the git-config-derived hooksPath value
            # (issue #964 G3, the #846 idiom — the on/off twins ride
            # #1012 f AF2): the status row renders STRIPPED; the state
            # word above kept the raw read-back for its compare.
            _ghc_stt_cur_show="$(printf '%s' "$_ghc_stt_cur" | tr -d '\000-\037\177')"
            ui_info "git-heal: OFF — core.hooksPath holds a foreign value"
            ui_info "        ($_ghc_stt_cur_show) — heal hooks not in effect;"
            ui_info "        'sudo opk git-heal on' refuses foreign values —"
            ui_info "        remove the value yourself, then re-run it (git heal on guard)"
            ;;
        unknown)
            # #857 a F7: the state word cannot carry the cause (the
            # unreadable-gitconfig, multi-valued-carrier and — since
            # #1264 — non-regular-carrier shapes all degrade to
            # unknown; since #1317 a H5 the getent health gate's
            # empty home answer does too) — the row names the causes
            # and renders the actionable inspection form.
            ui_info "git-heal: UNKNOWN — cannot read the developer's gitconfig, a global"
            ui_info "        location is not a regular file, core.hooksPath is defined"
            ui_info "        more than once, the developer has no resolvable home, or"
            ui_info "        the getent health gate refused: inspect with:"
            ui_info "        git config -f <file> --get-all core.hooksPath"
            ;;
    esac
    if _ghc_pieces_ok; then
        ui_detail "kit pieces present (heal script + five hooks)"
    else
        ui_detail "kit pieces INCOMPLETE under $(_ghc_libdir)/git-heal — run 'sudo opk update'"
    fi
    # Per-gitdir lockout rows: dev-owned operands under a sticky .git
    # lock the agent out until the heal hooks fire (off/foreign) or
    # the next developer git operation re-pins them (on: transient —
    # the same classification the opk status / doctor rows render,
    # #674 a C7). The row set mirrors heal-index-head's operand list
    # (#678 widening; existence-gated — absent files render nothing). The enumeration mirrors the on-sweep's RECURSION
    # (#674 a C3: every .git under each conf root — conf roots are
    # scan roots, config.sh parent registration; the literal
    # <root>/.git would miss every nested repo), deliberately NOT its
    # conf-line reader gate (#674 b D2): status is display-only, no
    # root operation — it renders the conf as written, so a
    # hand-edited line the sweep refuses loudly can still show rows
    # here (a bounded display residual; the sanctioned writer refuses
    # such lines, and the rows say something is off).
    _ghc_stt_conf="${GH_PROJECTS_CONF:-/etc/opencode-permissions-kit/projects.conf}"
    [ -f "$_ghc_stt_conf" ] || return 0
    # Loud but never fatal (#674 b D3): status must not die, but a
    # swallowed mktemp failure would silently drop the lockout rows
    # this section exists to show (the on-sweep twin fails loud).
    _ghc_stt_list=$(mktemp) || {
        ui_detail "git-heal: lockout rows unavailable (mktemp failed)"
        return 0
    }
    _ghc_stt_raw=$(mktemp) || {
        ui_detail "git-heal: lockout rows unavailable (mktemp failed)"
        rm -f "$_ghc_stt_list" || true
        return 0
    }
    # Fix-all-hint counter (#782): the lockout loop prints inside the
    # tee's pipeline FORK, so a main-shell counter variable would die
    # with the fork (the pipeline-tally class, conventions.md "Script
    # output style") — findings ride this temp file back instead. A
    # failed mktemp drops only the hint (loud), never the rows.
    _ghc_stt_cnt=$(mktemp) || {
        ui_detail "git-heal: fix-all hint unavailable (mktemp failed)"
        _ghc_stt_cnt=""
    }
    ui_detail "git-heal: scanning conf roots for .git entries (dirs and pointer"
    ui_detail "files — large trees: this can take a while) ..."
    # Main-shell pre-probe (#710 b D2): the lockout row loop's tee is a
    # pipeline fork — probe here so the cache survives into the forks.
    _ghc_py_probe
    while IFS= read -r _ghc_stt_root; do
        case "$_ghc_stt_root" in '' | '#'*) continue ;; esac
        [ -d "$_ghc_stt_root" ] || continue
        # Loud on partial failure (#674 c E4): an unreadable subtree
        # silently loses its lockout rows otherwise — one notice per
        # affected root keeps the section honest (find rc 1 = errors
        # encountered, output still collected). BOTH .git shapes
        # (#777): classic directories and pointer FILES. Symlinked
        # .git layouts are outside the universe by disposition
        # (#996 G5 — see the on-sweep comment above and the docs
        # "Limits" note; the hooks cover them from the first op).
        find "$_ghc_stt_root" -name .git \( -type d -o -type f \) >>"$_ghc_stt_raw" 2>/dev/null ||
            {
                # The root renders STRIPPED (pr-01059 a a4, the #846
                # idiom this function's lockout rows carry): the
                # conf-line render class is separate from the #674 b D2
                # gate skip.
                _ghc_stt_rootshow="$(printf '%s' "$_ghc_stt_root" | tr -d '\000-\037\177')"
                ui_detail "git-heal: lockout rows may be incomplete under $_ghc_stt_rootshow (unreadable)"
            }
    done <"$_ghc_stt_conf"
    # Resolve in the MAIN shell (the on-sweep twin's #777 shape):
    # directories pass through, pointer files through _ghc_pt_target,
    # dedup on the resolved list (a worktree pointer and its main
    # checkout's pointer name the same common gitdir).
    while IFS= read -r _ghc_stt_e; do
        [ -n "$_ghc_stt_e" ] || continue
        if [ -d "$_ghc_stt_e" ]; then
            printf '%s\n' "$_ghc_stt_e" >>"$_ghc_stt_list"
            continue
        fi
        if _ghc_pt_target "$_ghc_stt_e"; then
            printf '%s\n' "$_ghc_pt_out" >>"$_ghc_stt_list"
        fi
    done <"$_ghc_stt_raw"
    rm -f "$_ghc_stt_raw" || true
    LC_ALL=C sort -u -o "$_ghc_stt_list" "$_ghc_stt_list" 2>/dev/null ||
        ui_detail "git-heal: dedup sort failed — rows may render duplicated"
    _ghc_progress_tee "checking lockouts" <"$_ghc_stt_list" |
        while IFS= read -r _ghc_stt_gd; do
            [ -n "$_ghc_stt_gd" ] || continue
            # Render strip (#846 sweep, the status/doctor twins' idiom):
            # the rows print the tr-stripped gitdir path, stat keeps the
            # raw operand.
            _ghc_stt_gkey=$(printf '%s\n' "$_ghc_stt_gd" | tr -d '\000-\037\177')
            for _ghc_stt_f in index HEAD ORIG_HEAD REBASE_HEAD packed-refs \
                MERGE_HEAD MERGE_MSG MERGE_MODE AUTO_MERGE \
                CHERRY_PICK_HEAD REVERT_HEAD; do
                _ghc_stt_own=$(stat -c %U "$_ghc_stt_gd/$_ghc_stt_f" 2>/dev/null) || continue
                if [ "$_ghc_stt_own" != "$_ghc_stt_agent" ]; then
                    if [ "$_ghc_stt_state" = on ]; then
                        # #782: the label line stays whole, the operand
                        # line carries path + owner — the old wrap broke
                        # the sentence mid-verb ("operation / heals it):").
                        ui_detail "lockout (transient — the next developer git operation heals it):"
                        ui_detail "$_ghc_stt_gkey/$_ghc_stt_f is $_ghc_stt_own-owned"
                    else
                        ui_detail "lockout risk: $_ghc_stt_gkey/$_ghc_stt_f is $_ghc_stt_own-owned —"
                        ui_detail "'sudo opk git-heal on' heals and keeps it healed"
                    fi
                    # Hint counter (the temp file above): one mark per
                    # rendered row; a write failure past a successful
                    # mktemp is an accepted residual (disk full between
                    # the two) — the rows above are the finding, the
                    # hint is a nicety.
                    if [ -n "$_ghc_stt_cnt" ]; then
                        printf 'x\n' >>"$_ghc_stt_cnt" 2>/dev/null || true
                    fi
                fi
            done
        done
    rm -f "$_ghc_stt_list" || true
    # #782: ONE fix-all hint for the whole row set (blank line + two
    # rows), rendered only when lockout rows did — the state row above
    # already names the command when nothing is locked out.
    if [ -n "$_ghc_stt_cnt" ] && [ -s "$_ghc_stt_cnt" ]; then
        [ "${UI_SILENT:-0}" = 1 ] || printf '\n'
        ui_info "git-heal: fix all lockouts with:"
        ui_detail "sudo opk git-heal on"
    fi
    # rc-neutral tail (#785 a A2): an AND-list here would return 1 when
    # the counter mktemp failed -- and the display command's exit code
    # would claim a failure its complete, loud report does not contain.
    if [ -n "$_ghc_stt_cnt" ]; then
        rm -f "$_ghc_stt_cnt" || true
    fi
}

git_heal_cli() {
    _ghc_cmd="${1:-}"
    [ $# -gt 0 ] && shift
    if [ "$_ghc_cmd" != "on" ] && [ "$_ghc_cmd" != "off" ] &&
        [ "$_ghc_cmd" != "status" ]; then
        ui_error "usage: opk git-heal <on|off|status>"
        exit 64
    fi
    [ $# -eq 0 ] || {
        ui_error "usage: opk git-heal <on|off|status>"
        exit 64
    }
    if [ "$(id -u)" -ne 0 ]; then
        # Loop guard (#479 a F24, the openchamber shape): the re-exec
        # enters bin/opk again, which dispatches back into this arm --
        # a sudo that exits 0 without actually elevating (fake or
        # broken sudo) would exec this cycle forever. Refuse on the
        # marker the re-exec itself carries.
        if [ "${OPK_GITHEAL_ROOT:-}" = "1" ]; then
            ui_error "git-heal: sudo did not elevate — giving up"
            exit 1
        fi
        exec ${GH_SUDO-sudo} env OPK_GITHEAL_ROOT=1 sh "$(_ghc_libdir)/bin/opk" git-heal "$_ghc_cmd"
    fi
    # Running as root from here.
    case "$_ghc_cmd" in
        on) _git_heal_on "$@" ;;
        off) _git_heal_off "$@" ;;
        status) _git_heal_status "$@" ;;
    esac
}
