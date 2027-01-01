#!/bin/sh
# Unit tests for status.sh (no root, no install needed): runs the script
# against a fake /usr/local + /etc layout via PATH/mount-point shims and
# greps its output. Covers the regressions the script already shipped:
#   - unknown/missing CONTAINER_BACKEND must not crash (unset var under
#     set -u — the B1 bug) and report "unknown"
#   - docker-rootless without socket configured
#   - not-installed state prints the install hint and exits 0
#   - sudo probes are non-interactive (sudo -n) — a fake sudo that would
#     prompt fails the test
# Run: sh tests/unit/test-status.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
STATUS="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
# Section lib (issue #346 wave 1): the report sections live in
# sh/status-core.sh now, sourced checkout-first by status.sh. Source-grep
# pins whose literal moved follow it there; behavioral pins keep running
# status.sh end to end (the movement is output-pure, so their
# expectations are unchanged).
STATUS_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/status-core.sh"
GIT_HEAL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-heal-core.sh"
# Raw-grepped by the semantic-helpers pin below (#804 a A1): a pinned
# source like the other three, defined here so the #713 guard reads it
# at suite start.
GIT_CHECK_SH="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-check.sh"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(mktemp -d)"
# Widen the trap to every bare receiver of the suite (#283): W3,
# _gap_work, _c1dir, _d1dir, F25P, F25 and _f2bW lived outside $WORK
# with only inline rm on their normal paths — a set-e abort inside the
# window leaked them. The receivers anchored under $WORK (the *165
# dirs) are covered by $WORK itself. The list is a function (nine
# receivers do not fit one line); unset-safe operands skip cleanly.
# _lk_work (#379 a F3): trap-only by design — the leak-scan pin block
# has no inline rm even on its normal path, so the trap is the cleanup.
# _cfg_work (#382): same shape — the Config-row block has no rm either.
# w2_run's _w2_dir is subshell-contained and cleaned inside w2_run.
_trap_cleanup() {
    rm -rf "${WORK:-}" "${W3:-}" "${_gap_work:-}" "${_c1dir:-}" \
        "${_d1dir:-}" "${F25P:-}" "${F25:-}" "${_f2bW:-}" "${_lk_work:-}" \
        "${_cfg_work:-}"
}
trap _trap_cleanup EXIT INT TERM

# --- pinned-source guards (#713, #804 a A1): a vanished pin target fails loud -----
# Every source FILE the suite greps raw as a single-file operand is in
# the guard list. grep rc 2 (a missing/unreadable operand) lands in the
# PASS arm of the raw absence shapes — the pin greens its own row over
# zero inspected bytes; the #244 c S3 trio below is rc-mapped per pin,
# the negated conjunction legs keep their shape. The guards add a
# counted FAIL row up front, so the SUITE cannot green over a missing
# pin target — the individual pin's row may still read PASS (its
# branch shape is unchanged; the guard's FAIL row is what reddens the
# run). ($UI_LIB is sourced, never grepped — its absence already kills
# the sourcing arms. $ADV_SRC's #201 block is an existence-conditioned
# sourcing group whose absent-file arm is a counted FAIL row, not a
# raw grep. The W2 mktemp-fallback class sweep below greps the whole
# files/ tree as a DIRECTORY operand — outside this single-file guard
# class by shape, and since #805 rc-mapped in its own case arm: a
# total-tree vanish trips these four guards transitively, and the
# scan-error shapes the guards cannot see (a subtree unreadable, an
# entry vanished mid-walk) die in the sweep's grep rc 2+ arm; a
# tracked file vanishing under files/ aborts gen-sums and reds the
# manifest freshness pin in test-fetch-integrity.sh.)
for _g713 in "$STATUS" "$STATUS_CORE" "$GIT_HEAL_CORE" "$GIT_CHECK_SH"; do
    if [ -f "$_g713" ]; then
        pass "pinned source present: $_g713"
    else
        fail "pinned source MISSING: $_g713 — pins below grep its bytes (#713)"
    fi
done

# --- 0. dev-owned mode line (internal/records/ddev-dev-owned-projects.md) -------------
if live_src "$STATUS_CORE" | grep -q 'ui_kv "ddev settings"' &&
    live_src "$STATUS_CORE" | grep -q 'dev-owned — kit writes disable_settings_management' &&
    live_src "$STATUS_CORE" | grep -qF 'DDEV_DEV_OWNED='; then
    pass "status.sh reports the ddev settings mode (stamp-driven)"
else
    fail "status.sh reports the ddev settings mode (stamp-driven)"
fi

# #823 D2 + #844 a M3: the stamp reader normalizes case, admits the
# on spellings, and carries a CATCH-ALL arm rendering the mode's
# effective OFF truth for every unrecognized value — report and mode
# agree for every stamp, not only inside the arm sets (the reader sits
# behind a hardcoded /etc path, so the agreement is pinned on the
# source arms, not driven).
if live_src "$STATUS_CORE" | grep -qF 'true | 1 | yes | on' &&
    live_src "$STATUS_CORE" | grep -A2 -E '^[[:space:]]*\*\)$' |
    grep -qF 'ddev-managed — handover model' &&
    live_src "$STATUS_CORE" | grep -qF "| tr 'A-Z' 'a-z')"; then
    pass "status ddev settings row mirrors ddev_devowned_enabled's normalized set (#823 D2)"
else
    fail "status ddev settings row mirrors ddev_devowned_enabled's normalized set (#823 D2)"
fi

# --- 0b. git row (issue #118): the Core section shows the host git against
# the soft tested floor, from the shared helper. Missing-lib behavior since
# #199 a W3: a missing or outdated helper renders the counted warn row at
# the call site (section g2 pins it); the old fail-soft contract
# ("a missing helper just drops the row") is retired.
if live_src "$STATUS_CORE" | grep -q 'git_status_row' &&
    live_src "$STATUS" | grep -q 'sh/git-check.sh' &&
    live_src "$STATUS_CORE" | grep -q 'command -v git_status_row'; then
    pass "status.sh reports the host git via the shared git-check helper"
else
    fail "status.sh reports the host git via the shared git-check helper"
fi

# A8 (issue #1012 a A8, the #846 idiom): the conf-derived renders carry
# stripped display copies — the projects-verdict rows and the
# lockout-incomplete notice; the raw values stay the filesystem operands.
# The verdict-row literal is leg-specific: its printf has no trailing \n
# and reads $root — the two pre-existing share-section strips (#870 a A6)
# read $_st_root with %s\n and must not satisfy this pin.
check_live "status arms the projects-verdict rows with a display copy (#1012 a A8)" \
    "$STATUS_CORE" -qF "_st_rootshow=\"\$(printf '%s' \"\$root\""
check_live "status arms the lockout notice with a display copy (#1012 a A8)" \
    "$STATUS_CORE" -qF '_st_gh_show="$(printf'

# --- 0c. division of labor (issue #368): status is the install-wide
# green-board — read-only by design. It never prompts (no ui_ask /
# ui_menu / ui_confirm call anywhere in the source) and never repairs
# (no active chown/chmod/mv line — full-line comment mentions do not
# count, and the rm -f sites are status.sh's own mktemp cleanup). Deep
# dives and guided fixes are opk doctor's job; this pin enforces the
# boundary the cli.md division-of-labor passage states. Since the
# #346 wave-1 move the sections live in sh/status-core.sh — the pin
# covers BOTH files (a main-only check would be vacuous).
if ! grep -qE 'ui_(ask|menu|confirm)[[:space:]]' "$STATUS" &&
    ! grep -qE 'ui_(ask|menu|confirm)[[:space:]]' "$STATUS_CORE" &&
    ! {
        cat "$STATUS" "$STATUS_CORE" |
            grep -E '^[[:space:]]*[^#[:space:]]' |
            grep -qE '(^|[[:space:];&|(])(chown|chmod|mv)[[:space:]]'
    }; then
    pass "status.sh never prompts and never repairs (#368 boundary)"
else
    fail "status.sh never prompts and never repairs (#368 boundary)"
fi

# status.sh reads absolute paths (LIBDIR, /etc/...). Since #1172 U3 the
# install.conf path honors the OPK_INSTALL_CONF seam (the bin/opk /
# doctor.sh convention), so a drive can point the stamp reads at a
# scratch conf without root — PROJECTS_CONF and the opencode home it
# inspects stay host-bound. The interesting branches here (backend case,
# install.conf reads) are exercised by pointing the script at a
# controlled conf dir through the seam or a shimmed environment.

# --- 1. unknown backend does not crash (B1 regression) --------------------------
# Run the script verbatim on THIS host in the not-installed state (no
# opencode user) — it must exit 0 with the install hint. (Before #1172
# U3 a crafted install.conf was unreachable without root (/etc); the
# OPK_INSTALL_CONF seam makes the stamp reads pointable now, and the
# behavioral seam drives live with the entry's own suite surfaces.)
# Then, for the backend case, call the real status_section_backend from
# the sourced section lib with controlled variables (the #346 wave-1
# replacement for the old sed extraction of the case block — a sourcing
# pin, the log.sh pattern).

if sh -c '. "$1" && command -v status_section_backend >/dev/null' _ "$STATUS_CORE" 2>/dev/null; then
    pass "status_section_backend sourceable from sh/status-core.sh"
else
    fail "status_section_backend sourceable from sh/status-core.sh"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi

# ui_kv is defined by ui.sh — source the real one
UI_LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"

# Live-scan helpers (issue #210): the #165 control harnesses below eval
# the real scan sites (which call _st_ddev_scan since #210) and the
# issue-210 pins exercise both helpers directly. Since the #346 wave-1
# move the helpers are top-level definitions in the section lib — the
# old sed extraction became a plain sourcing include.
SCAN_HELPERS=". \"$STATUS_CORE\""

run_case() {
    (
        # Everything inside: PATH (with the shims below), set -u (the B1
        # regression needs it), and the install.conf variables status.sh
        # would have sourced by now. A 4th argument replaces the PATH
        # with JUST that directory (#440): the podman-CLI legs must not
        # inherit the host PATH — a host podman would flip the
        # NOT-installed leg exactly the way a host openchamber flipped
        # the verdict matrix (the 0.0.46a F2 class; hermetic bin there
        # since 0.0.48).
        if [ -n "${4:-}" ]; then
            PATH="$4"
        else
            PATH="$WORK:$PATH"
        fi
        export PATH
        # Mirror status.sh's own shell flags: set -u yes (that is the B1
        # regression), but NOT set -e — the subshell inherits errexit from
        # this test script, and the section legitimately ends in
        # `[ -n "$linger" ] && ui_kv ...` whose false status would abort
        # the subshell on linger-less hosts (CI runners) — the exact
        # false failure this guard prevents.
        set -u
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        CONTAINER_BACKEND="$1"
        OPENCODE_DOCKER_HOST="${2:-}"
        OPENCODE_PODMAN_SOCKET="${3:-}"
        # status.sh reads install.conf before this block — OPENCODE_USER
        # is always set there (the linger probe uses it). Mirror that.
        OPENCODE_USER="${OPENCODE_USER:-opencode}"
        status_section_backend
        # Do NOT rely on the section's trailing status: it legitimately
        # ends in `[ -n "$linger" ] && ui_kv ...`, whose status depends on
        # the host's loginctl (dev host with linger: 0 / CI runner: 1) — and
        # the caller runs under set -e. exit 0 only normalizes that benign
        # trailing status; a set -u crash aborts the subshell EARLY, long
        # before this line, and stays non-zero.
        exit 0
    ) 2>&1
}

# a) unknown backend value: must print unknown('...') and NOT crash
# || true on every capture: when the extracted block aborts (the B1 bug —
# unset var under set -u), the subshell exits non-zero and this script's
# own set -e would kill the TEST instead of reporting FAIL. The output is
# what the assertions judge; the status is discarded by design.
out=$(run_case "kubernetes" "" "" || true)
if printf '%s' "$out" | grep -q "unknown ('kubernetes')" &&
    ! printf '%s' "$out" | grep -q "parameter not set"; then
    pass "unknown backend reports unknown('kubernetes') without crashing (set -u)"
else
    fail "unknown backend reports unknown('kubernetes') without crashing (out=$out)"
fi

# b) empty backend: reports unknown('none')
out=$(run_case "" "" "" || true)
if printf '%s' "$out" | grep -q "unknown ('none')" &&
    ! printf '%s' "$out" | grep -q "parameter not set"; then
    pass "empty backend reports unknown('none') without crashing (set -u)"
else
    fail "empty backend reports unknown('none') without crashing (out=$out)"
fi

# c) docker-rootless with a configured socket that does not exist: NOT
#    reachable, and the probe must not prompt (sudo -n). A prompting sudo
#    shim fails the test. NOTE: the shim must actually be IN the PATH of
#    run_case's subshell (see run_case) — a `PATH=... cmd; f` prefix would
#    apply the assignment only to `cmd`, never to f.
# The shim's prompt marker ($SUDO_PROMPT_MARKER, #440) is the observable
# channel for "no interactive sudo": the arm's own 2>/dev/null on the
# sudo call swallows the shim's stderr echo, so judging the captured
# output would prove nothing (the 0.0.46b W1 class — observe the message
# the way production does). Every leg that can reach sudo deletes the
# marker first and asserts it never appeared.
SUDO_PROMPT_MARKER="$WORK/sudo-prompt.marker"
export SUDO_PROMPT_MARKER
rm -f "$SUDO_PROMPT_MARKER"
cat >"$WORK/sudo" <<'EOF'
#!/bin/sh
# fail on any interactive sudo attempt: -n must already be in the args;
# a prompt attempt also touches $SUDO_PROMPT_MARKER so callers that
# discard stderr stay observable. Defense-in-depth limit (#442 a A2):
# if the env var is ever UNSET here, this guard's own expansion error
# goes to stderr — swallowed by the same redirect — and the channel
# dies silently with every leg green; the export in the suite is
# load-bearing, do not drop it.
case " $* " in
    *" -n "*) exit 1 ;;
    *)
        echo "PROMPT-ATTEMPT" >&2
        : >"${SUDO_PROMPT_MARKER:?}"
        exit 42
        ;;
esac
EOF
chmod +x "$WORK/sudo"
out=$(run_case "docker-rootless" "unix:///run/user/99999/docker.sock" "" || true)
if printf '%s' "$out" | grep -q "NOT reachable" &&
    ! printf '%s' "$out" | grep -q "parameter not set" &&
    [ ! -f "$SUDO_PROMPT_MARKER" ]; then
    pass "docker-rootless: unreachable socket reported without sudo prompt"
else
    fail "docker-rootless: unreachable socket reported without sudo prompt (out=$out)"
fi

# d) docker-rootless with the socket inside a NON-TRAVERSABLE runtime dir
#    (production finding: /run/user/<uid> is 700 opencode:opencode — a
#    non-root caller cannot stat inside, sudo -n has no cached credentials;
#    the old output said red "NOT reachable" and users thought the daemon
#    was down). Must report "unknown — needs root", never red.
#    Root-hermetic (#859): the suite-runner uid makes the dir opaque for
#    a non-root runner only — root stats through it and the arm is
#    skipped with a disclosed row (the simulated caller is unaffected).
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/locked-runtime"
    chmod 700 "$WORK/locked-runtime" # 700 of a nonexistent other user is untestable; 000 works for everyone
    chmod 000 "$WORK/locked-runtime"
    rm -f "$SUDO_PROMPT_MARKER"
    out=$(run_case "docker-rootless" "unix://$WORK/locked-runtime/docker.sock" "" || true)
    if printf '%s' "$out" | grep -q "unknown — needs root to check" &&
        ! printf '%s' "$out" | grep -q "NOT reachable" &&
        ! printf '%s' "$out" | grep -q "parameter not set" &&
        [ ! -f "$SUDO_PROMPT_MARKER" ]; then
        pass "docker-rootless: socket in inaccessible runtime dir reports unknown (needs root)"
    else
        fail "docker-rootless: socket in inaccessible runtime dir reports unknown (needs root) (out=$out)"
    fi
    chmod 755 "$WORK/locked-runtime" 2>/dev/null || true
else
    echo "  pin skipped: docker-rootless unknown-arm needs a non-root uid (root reads through 000) (#859)"
fi

# e)–h) podman-rootless run_case legs (issue #440): the podman arm of
#    status_section_backend — the backend row, the optional socket probe
#    with the docker twin's unknown-vs-red geometry, and the daemonless
#    podman-CLI fallback — was pinned structurally only
#    (test-container-backend.sh rows/dispatch, #403/#439); no behavioral
#    leg executed the arm, so probe-logic drift from the docker twin or
#    a set -u crash inside the arm (the B1 class this harness exists
#    for) would ship green for podman. Legs mirror the docker-rootless
#    geometry of c)/d) above.

# e) podman + configured socket that does not exist: NOT reachable, and
#    the probe must not prompt (sudo -n — same shim and marker channel
#    as the docker twin). Host dependence, accepted with the twin
#    (#442 a A1): a host WITH an existing non-traversable
#    /run/user/99999 (a uid-99999 system user) sees "unknown — needs
#    root" instead and this leg fails spuriously — the 0.0.46a F2
#    class, mirrored from leg c rather than healed (CI runners have no
#    such user; healing only the podman twin would de-mirror the
#    twins this wave exists to keep identical).
rm -f "$SUDO_PROMPT_MARKER"
out=$(run_case "podman-rootless" "" "unix:///run/user/99999/podman.sock" || true)
if printf '%s' "$out" | grep -q "NOT reachable" &&
    ! printf '%s' "$out" | grep -q "parameter not set" &&
    [ ! -f "$SUDO_PROMPT_MARKER" ]; then
    pass "podman-rootless: unreachable socket reported without sudo prompt"
else
    fail "podman-rootless: unreachable socket reported without sudo prompt (out=$out)"
fi

# f) podman + socket inside a NON-TRAVERSABLE runtime dir: unknown —
#    needs root, never red (same production geometry as the docker twin:
#    000 works for every non-root caller; the suite itself must not run
#    as root for the same reason — uid-gated with a disclosed skip,
#    #859).
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/locked-runtime-podman"
    chmod 000 "$WORK/locked-runtime-podman"
    rm -f "$SUDO_PROMPT_MARKER"
    out=$(run_case "podman-rootless" "" "unix://$WORK/locked-runtime-podman/podman.sock" || true)
    if printf '%s' "$out" | grep -q "unknown — needs root to check" &&
        ! printf '%s' "$out" | grep -q "NOT reachable" &&
        ! printf '%s' "$out" | grep -q "parameter not set" &&
        [ ! -f "$SUDO_PROMPT_MARKER" ]; then
        pass "podman-rootless: socket in inaccessible runtime dir reports unknown (needs root)"
    else
        fail "podman-rootless: socket in inaccessible runtime dir reports unknown (needs root) (out=$out)"
    fi
    chmod 755 "$WORK/locked-runtime-podman" 2>/dev/null || true
else
    echo "  pin skipped: podman-rootless unknown-arm needs a non-root uid (root reads through 000) (#859)"
fi

# The podman-CLI legs (g/h) run WITHOUT the host PATH: a host podman
# (the maintainer machine develops podman-rootless support) would flip
# the NOT-installed leg exactly the way a host openchamber flipped the
# verdict matrix (0.0.46a F2 class, hermetic bin since 0.0.48). The bin
# carries just the --version pipeline's externals (sed/head); the
# socket-less arm calls no sudo, so no shim is needed. run_case's 4th
# argument switches its subshell to this PATH alone.
PODMAN_HERMIT="$WORK/podman-hermit-bin"
mkdir -p "$PODMAN_HERMIT"
_hmiss=""
for _t in sed head; do
    if _tp="$(command -v "$_t" 2>/dev/null)"; then
        ln -s "$_tp" "$PODMAN_HERMIT/$_t"
    else
        _hmiss="$_t $_hmiss"
    fi
done
if [ -z "$_hmiss" ]; then
    pass "podman hermetic bin complete (sed/head linked)"
else
    fail "podman hermetic bin incomplete: $_hmiss"
fi

# g) podman + no socket + podman CLI absent from the hermetic PATH: the
#    red NOT-installed row (daemonless podman is the only way ddev
#    could run on this backend — its absence is a finding).
out=$(run_case "podman-rootless" "" "" "$PODMAN_HERMIT" || true)
if printf '%s' "$out" | grep -qE 'podman CLI[[:space:]]+NOT installed' &&
    ! printf '%s' "$out" | grep -q "parameter not set"; then
    pass "podman-rootless: no socket + no podman CLI reports NOT installed"
else
    fail "podman-rootless: no socket + no podman CLI reports NOT installed (out=$out)"
fi

# h) control: the same leg with a stub podman on the hermetic PATH —
#    the installed row must carry the version parsed from --version.
printf '#!/bin/sh\necho "podman version 5.4.2"\n' >"$PODMAN_HERMIT/podman"
chmod +x "$PODMAN_HERMIT/podman"
out=$(run_case "podman-rootless" "" "" "$PODMAN_HERMIT" || true)
if printf '%s' "$out" | grep -qE 'podman CLI[[:space:]]+installed[[:space:]]+\(5\.4\.2\)' &&
    ! printf '%s' "$out" | grep -q 'NOT installed' &&
    ! printf '%s' "$out" | grep -q "parameter not set"; then
    pass "podman-rootless: daemonless install reported via stub podman --version"
else
    fail "podman-rootless: daemonless install reported via stub podman --version (out=$out)"
fi

# i)–k) render-strip legs (issue #992 U5): the conf-derived socket and
#    backend values print STRIPPED (#846 idiom) — ESC/CSI bytes in a
#    hand-edited install.conf must not reach the terminal raw (row
#    forgery). The captured output is colorless (ui.sh: no tty → colors
#    empty), so a raw ESC byte could only come from the conf value —
#    the no-ESC assertion is the discriminator, the stripped residue
#    ([31m…) proves the row still names its value.
# i) docker socket with an ESC-renamed socket path: NOT reachable row
#    carries the stripped bytes, never the raw ESC.
rm -f "$SUDO_PROMPT_MARKER"
out=$(run_case "docker-rootless" "unix:///tmp/$(printf '\033[31m')sock" "" || true)
if printf '%s' "$out" | grep -qF 'NOT reachable — unix:///tmp/[31msock' &&
    ! printf '%s' "$out" | grep -q "$(printf '\033')" &&
    ! printf '%s' "$out" | grep -q "parameter not set" &&
    [ ! -f "$SUDO_PROMPT_MARKER" ]; then
    pass "docker-rootless: ESC-bearing socket value renders stripped (#992 U5)"
else
    fail "docker-rootless: ESC-bearing socket value leg (out=$out) (#992 U5)"
fi
# j) podman twin: the identical strip must hold in the podman arm.
rm -f "$SUDO_PROMPT_MARKER"
out=$(run_case "podman-rootless" "" "unix:///tmp/$(printf '\033[31m')podman.sock" || true)
if printf '%s' "$out" | grep -qF 'NOT reachable — unix:///tmp/[31mpodman.sock' &&
    ! printf '%s' "$out" | grep -q "$(printf '\033')" &&
    ! printf '%s' "$out" | grep -q "parameter not set" &&
    [ ! -f "$SUDO_PROMPT_MARKER" ]; then
    pass "podman-rootless: ESC-bearing socket value renders stripped (#992 U5)"
else
    fail "podman-rootless: ESC-bearing socket value leg (out=$out) (#992 U5)"
fi
# k) unknown backend value with an ESC byte: the unknown row renders the
#    stripped name (the clean twin, leg a, pins the unstripped spelling).
out=$(run_case "$(printf 'kube\033[31mnetes')" "" "" || true)
if printf '%s' "$out" | grep -qF "unknown ('kube[31mnetes')" &&
    ! printf '%s' "$out" | grep -q "$(printf '\033')" &&
    ! printf '%s' "$out" | grep -q "parameter not set"; then
    pass "unknown backend value renders stripped (#992 U5)"
else
    fail "unknown backend value leg (out=$out) (#992 U5)"
fi

# --- 1b. root-equivalent access audit (issue #37) --------------------------------
# The audit ships two pure helpers (stat math only); they are extracted and
# unit-tested directly, plus static assertions on the section wiring.
if live_src "$STATUS_CORE" | grep -q 'ui_section "Root-equivalent access' &&
    live_src "$STATUS_CORE" | grep -q 'ROOT_EQUIV_SOCKS' &&
    live_src "$STATUS_CORE" | grep -q '/mnt/wsl'; then
    pass "status.sh carries the root-equivalent access section (issue #37)"
else
    fail "status.sh carries the root-equivalent access section (issue #37)"
fi

(
    . "$UI_LIB"
    # Helpers are top-level definitions in the section lib since the
    # #346 wave-1 move — sourcing replaces the old sed extraction.
    . "$STATUS_CORE"

    # groups: word match, no substring false positives (adm vs admin)
    _out=$(status_groups_hits "opencode www-data" "docker sudo admin adm wheel")
    [ "$_out" = "" ] && echo GROUPS-CLEAN-OK
    _out=$(status_groups_hits "opencode docker adm" "docker sudo admin adm wheel" | tr '\n' ' ')
    [ "$_out" = "docker adm " ] && echo GROUPS-HIT-OK

    # socket reachability: real unix socket, perm math without root
    _sock="$WORK/fake-daemon.sock"
    python3 - "$_sock" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
PYEOF
    _grp=$(id -gn)
    chmod 666 "$_sock"
    status_sock_agent_reachable "$_sock" "" && echo SOCK-WORLDW-OK
    chmod 660 "$_sock"
    chgrp "$_grp" "$_sock"
    status_sock_agent_reachable "$_sock" "$_grp" && echo SOCK-GROUPW-OK
    status_sock_agent_reachable "$_sock" "othergrp" || echo SOCK-GROUPW-DENY-OK
    chmod 660 "$_sock"
    chgrp "$_grp" "$_sock"
    status_sock_agent_reachable "$_sock" "" || echo SOCK-NOOTHER-OK
    status_sock_agent_reachable "$WORK/absent.sock" "" || echo SOCK-ABSENT-OK
) >"$WORK/audit.out" 2>&1
_audit_ok=0
for _want in GROUPS-CLEAN-OK GROUPS-HIT-OK SOCK-WORLDW-OK SOCK-GROUPW-OK SOCK-GROUPW-DENY-OK SOCK-NOOTHER-OK SOCK-ABSENT-OK; do
    if grep -q "$_want" "$WORK/audit.out"; then
        _audit_ok=$((_audit_ok + 1))
    else
        fail "audit helper: missing $_want ($(cat "$WORK/audit.out"))"
    fi
done
[ "$_audit_ok" -eq 7 ] && pass "root-equivalent audit helpers (groups + socket math)"

# --- F2 pins: the status git-heal row reads multi-value-aware ---------------
# The #835 W1 sweep completion: the display rows must rank a carrier like
# the mutation legs do — _st_hookspath_read's rc table (rc 2 multi) is the
# mechanism; deleting the helper or reverting the call to a plain get
# reds these pins and the wiring pin (#857 a F2).
(
    . "$STATUS_CORE"
    # set -e suite: every failing-probe rc is captured with the house
    # `|| _v=$?` shape — a bare `fn; echo $?` substitution aborts the
    # block on the function's nonzero rc.
    _f2gc="$WORK/f2-gc"
    printf '[core]\n\thooksPath = /kit/hooks\n\thooksPath = /other\n' >"$_f2gc"
    _v=0
    _st_hookspath_read "$_f2gc" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "2" ] && echo F2-MULTI-RC2-OK
    printf '[core]\n\thooksPath = /only\n' >"$_f2gc"
    [ "$(_st_hookspath_read "$_f2gc")" = "/only" ] && echo F2-SINGLE-OK
    printf '[core]\n\thooksPath =\n' >"$_f2gc"
    [ -z "$(_st_hookspath_read "$_f2gc")" ] && echo F2-EMPTY-OK
    _v=0
    _st_hookspath_read "$WORK/f2-absent" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "1" ] && echo F2-ABSENT-RC1-OK
) >"$WORK/f2.out" 2>&1 || true
_f2_ok=0
for _want in F2-MULTI-RC2-OK F2-SINGLE-OK F2-EMPTY-OK F2-ABSENT-RC1-OK; do
    grep -q "$_want" "$WORK/f2.out" && _f2_ok=$((_f2_ok + 1))
done
[ "$_f2_ok" -eq 4 ] && pass "git-heal row read helper: 4/4 rc table (#857 a F2)"
[ "$_f2_ok" -eq 4 ] ||
    fail "git-heal row read helper rc table (ok=$_f2_ok/4, $(cat "$WORK/f2.out")) (#857 a F2)"
if live_src "$STATUS_CORE" | grep -qF '_st_gh_cur=$(_st_hookspath_read "$_st_gh_gc")' &&
    live_src "$STATUS_CORE" | grep -qF 'or core.hooksPath is defined more than once'; then
    pass "git-heal row wiring: multi-value read + dual-cause unknown row (#857 a F2, #857 a F7)"
else
    fail "git-heal row wiring drifted (#857 a F2)"
fi

# --- 1c. audit section body executes without crashing (review 0.0.22) -----------
# The helper units above cover the math; this runs the WHOLE section body
# (extraction like the backend case) against a fake agent user + a real
# fake socket, under set -u — a crash here would otherwise only surface on
# an installed host (the e2e grep hits an earlier line and passes anyway).
# || true on the captures: the subshell deliberately runs under set -u and
# its exit status must not kill this script (same pattern as run_case).
AUDIT_SECTION="$(sed -n '/^# === Root-equivalent access audit/,/^# === Sensitive-file leak scan/p' "$STATUS_CORE" | sed '$d')"
[ -n "$AUDIT_SECTION" ] || {
    echo "  ${RED}audit section not extractable${NC}"
    exit 1
}
_sock2="$WORK/fake-agent-sock"
python3 - "$_sock2" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
PYEOF
audit_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"            # exists everywhere; id -nG works
        ROOT_EQUIV_SOCKS="$_sock2"      # the fake socket, world-writable
        chmod 666 "$_sock2" 2>/dev/null # bind honors umask: force 666
        eval "$AUDIT_SECTION"
        # the extracted text carries the function wrapper since the #346
        # wave-1 move — defining is not running; call the section
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
if printf '%s' "$audit_out" | grep -q "Root-equivalent access" &&
    printf '%s' "$audit_out" | grep -q "AGENT-REACHABLE" &&
    ! printf '%s' "$audit_out" | grep -q "parameter not set"; then
    pass "audit section body runs (fake world-writable socket flagged red)"
else
    fail "audit section body runs (out=$(printf '%s' "$audit_out" | head -3))"
fi
# The same socket at 660 with a group the agent user is NOT in must NOT be
# flagged reachable (perm-math negative inside the section body).
audit_out2=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"
        ROOT_EQUIV_SOCKS="$_sock2"
        chmod 660 "$_sock2" 2>/dev/null
        eval "$AUDIT_SECTION"
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
if printf '%s' "$audit_out2" | grep -q "not agent-reachable"; then
    pass "audit section body: group-w socket with foreign group stays green"
else
    fail "audit section body: foreign-group socket flagged or crashed (out=$(printf '%s' "$audit_out2" | head -3))"
fi

# --- 1c2. probe-failure verdicts (#569): unknown rows, never false greens --
# M2/M3 render through pure helpers (plus the socket helper's new rc 2), so
# the failure paths are pinnable without /mnt/c or root: every assert
# executes the verdict the row renders on a dead/unreadable probe. The
# sudo shapes mirror real sudo 1.9 behavior verified on the target host.
(
    . "$UI_LIB"
    . "$STATUS_CORE"

    _vexe="$WORK/cmd.exe"
    : >"$_vexe"
    chmod 755 "$_vexe"
    [ "$(status_win_interop_verdict "$_vexe")" = exec ] && echo WIN-EXEC-OK
    chmod 644 "$_vexe"
    [ "$(status_win_interop_verdict "$_vexe")" = blocked ] && echo WIN-BLOCKED-OK
    [ "$(status_win_interop_verdict "$WORK/absent.exe")" = unknown ] && echo WIN-UNKNOWN-OK

    status_sock_agent_reachable "$WORK/absent.sock" "" 2>/dev/null || _vrc=$?
    [ "${_vrc:-1}" -eq 2 ] && echo SOCK-STATFAIL-RC2-OK

    [ "$(status_sudo_verdict 0 'User opencode is not allowed to run sudo on x.')" = none ] &&
        echo SUDO-NONE-OK
    [ "$(status_sudo_verdict 1 'User opencode is not allowed to run sudo on x.')" = none ] &&
        echo SUDO-NONE-RC1-OK
    _vrules=$(printf 'User opencode may run the following commands on x:\n    (ALL) NOPASSWD: /bin/true')
    [ "$(status_sudo_verdict 0 "$_vrules")" = rules ] && echo SUDO-RULES-OK
    [ "$(status_sudo_verdict 1 '')" = probe-failed ] && echo SUDO-SILENT-OK
    _vtrouble=$(printf 'User opencode is not allowed to run sudo on x.\n/etc/sudoers.d/broken:1:9: syntax error')
    [ "$(status_sudo_verdict 0 "$_vtrouble")" = sudoers-trouble ] && echo SUDO-TROUBLE-OK
    _vnoise=$(printf 'sudo: unable to resolve host x: Name or service not known\nUser opencode is not allowed to run sudo on x.')
    [ "$(status_sudo_verdict 0 "$_vnoise")" = none ] && echo SUDO-BENIGN-STDERR-OK
    _vboth=$(printf '/etc/sudoers.d/broken:1:9: syntax error\nUser opencode may run the following commands on x:\n    (ALL) NOPASSWD: /bin/true')
    [ "$(status_sudo_verdict 0 "$_vboth")" = rules ] && echo SUDO-RULES-PRECEDENCE-OK
) >"$WORK/verdicts.out" 2>&1 || true
_verdicts_ok=0
for _want in WIN-EXEC-OK WIN-BLOCKED-OK WIN-UNKNOWN-OK SOCK-STATFAIL-RC2-OK \
    SUDO-NONE-OK SUDO-NONE-RC1-OK SUDO-RULES-OK SUDO-SILENT-OK SUDO-TROUBLE-OK \
    SUDO-BENIGN-STDERR-OK SUDO-RULES-PRECEDENCE-OK; do
    if grep -q "$_want" "$WORK/verdicts.out"; then
        _verdicts_ok=$((_verdicts_ok + 1))
    else
        fail "verdict helper: missing $_want ($(cat "$WORK/verdicts.out"))"
    fi
done
[ "$_verdicts_ok" -eq 11 ] && pass "probe-failure verdict helpers: 11/11 (#569 M2/M3)"

# --- 1c3. sudo-rules row through the real section body (#569 M3) -----------
# The root guard keeps the row out of non-root unit runs — a PATH-stubbed
# id/sudo pair drives the section itself through the four probe states.
# The failure states must render the uncounted unknown row and must NOT
# render the counted green "none for".
_m3bin="$WORK/m3stub"
mkdir -p "$_m3bin"
cat >"$_m3bin/id" <<'STUBEOF'
#!/bin/sh
[ "$1" = "-u" ] && { echo 0; exit 0; }
[ "$1" = "-nG" ] && { echo ""; exit 0; }
exec /usr/bin/id "$@"
STUBEOF
cat >"$_m3bin/sudo" <<'STUBEOF'
#!/bin/sh
case "${OPK_SUDO_STUB:-}" in
    fatal)
        printf 'sudo: /etc/sudoers is owned by uid 1000, should be 0\n' >&2
        exit 1
        ;;
    syntax)
        printf '/etc/sudoers.d/broken:1:9: syntax error\n' >&2
        printf 'User opencode is not allowed to run sudo on x.\n'
        exit 0
        ;;
    clean)
        printf 'User opencode is not allowed to run sudo on x.\n'
        exit 0
        ;;
    rules)
        printf 'User opencode may run the following commands on x:\n'
        printf '    (ALL) NOPASSWD: /bin/true\n'
        exit 0
        ;;
esac
exit 0
STUBEOF
chmod +x "$_m3bin/id" "$_m3bin/sudo"
# T1 (#590 a): the socket list MUST be a controlled non-empty override — a
# set-but-empty ROOT_EQUIV_SOCKS falls through to the REAL default list
# (the :- default) and the ambient /mnt/wsl find + /mnt/c gate keep scanning
# the host; the asserts below stay ambient-host-independent on purpose
# (the result-row leg the clean assert once carried is exactly the part
# that was ambient — dropped, T4's narrow sra_finding gap recorded).
_m3sock="$WORK/m3-absent.sock"
m3_run() {
    OPK_SUDO_STUB="$1" PATH="$_m3bin:$PATH" ROOT_EQUIV_SOCKS="$_m3sock" sh -c '
        set +e
        . "$1"
        . "$2"
        OPENCODE_USER=opencode
        status_section_root_equiv
    ' m3run "$UI_LIB" "$STATUS_CORE" 2>&1 || true
}
_m3out_fatal=$(m3_run fatal)
if printf '%s' "$_m3out_fatal" | grep -qF 'unknown — sudo -l answered nothing (rc 1)' &&
    ! printf '%s' "$_m3out_fatal" | grep -qF 'none for opencode'; then
    pass "sudo row: silent probe renders unknown, never the green none (#569 M3)"
else
    fail "sudo row: silent probe (out=$(printf '%s' "$_m3out_fatal" | head -3))"
fi
_m3out_syn=$(m3_run syntax)
if printf '%s' "$_m3out_syn" | grep -qF 'unknown — sudo reported a sudoers problem' &&
    ! printf '%s' "$_m3out_syn" | grep -qF 'none for opencode'; then
    pass "sudo row: sudoers.d syntax error renders unknown (#569 M3)"
else
    fail "sudo row: syntax-error probe (out=$(printf '%s' "$_m3out_syn" | head -3))"
fi
_m3out_clean=$(m3_run clean)
if printf '%s' "$_m3out_clean" | grep -qF 'none for opencode' &&
    ! printf '%s' "$_m3out_clean" | grep -qF 'unknown — sudo'; then
    pass "sudo row: healthy no-rules answer stays the counted green none (#569 M3)"
else
    fail "sudo row: healthy probe (out=$(printf '%s' "$_m3out_clean" | head -3))"
fi
_m3out_rules=$(m3_run rules)
if printf '%s' "$_m3out_rules" | grep -qF 'may run sudo' &&
    ! printf '%s' "$_m3out_rules" | grep -qF 'no root-equivalent access found'; then
    pass "sudo row: visible rules stay red and flip the result row (#569 M3)"
else
    fail "sudo row: rules probe (out=$(printf '%s' "$_m3out_rules" | head -3))"
fi

# --- 1c3b. #822 U6: unknown-only degradation suppresses the green result row ------
# Every unknown arm above renders its row, but the CLOSING result row keyed
# only on sra_finding — an audit where id -nG (and any other probe) died
# still printed the affirmative green "no root-equivalent access found",
# violating the leak scan's own "rc != 0 renders as 'unscannable', never
# as clean" discipline. The counter keys the closing row: unknown-only
# renders the counted "incomplete" warn, and a healthy audit keeps the
# green negative. Counted are the FIVE TRANSIENT probe failures (dead
# id -nG, unstatable socket, sudoers-trouble, silent sudo probe, and
# the #841 socket hidden under a non-traversable parent — its skip arm
# counts since it is the same degraded-audit shape); the
# win-interop stat unknown stays UNCOUNTED — host geometry, the 0.0.48b
# W3 policy (#838 a C2) — which also makes the healthy leg ambient-robust
# on WSL hosts (#838 a C5). The id stub kills -nG while keeping -u (=root)
# so the sudo row runs; the stat stub fails cmd.exe paths so the
# win-interop arm renders deterministically on WSL hosts too (on this
# host /mnt/c is absent and the arm skips); ROOT_EQUIV_SOCKS points at an
# absent socket (the T1 controlled-override rule).
_u6bin="$WORK/u6stub"
mkdir -p "$_u6bin"
cat >"$_u6bin/id" <<'STUBEOF'
#!/bin/sh
[ "$1" = "-u" ] && { echo 0; exit 0; }
[ "$1" = "-nG" ] && { echo "id: cannot resolve opencode" >&2; exit 1; }
exec /usr/bin/id "$@"
STUBEOF
cat >"$_u6bin/sudo" <<'STUBEOF'
#!/bin/sh
[ "$2" = "-l" ] && {
    printf 'User opencode is not allowed to run sudo on x.\n'
    exit 0
}
exec /usr/bin/sudo "$@"
STUBEOF
cat >"$_u6bin/stat" <<'STUBEOF'
#!/bin/sh
case "$*" in *cmd.exe*) echo "stat: cannot stat" >&2; exit 1 ;; esac
exec /usr/bin/stat "$@"
STUBEOF
chmod +x "$_u6bin/id" "$_u6bin/sudo" "$_u6bin/stat"
u6_run() { # <id-stub-mode: dead|live> -> merged section output
    if [ "$1" = dead ]; then
        _u6_idbin="$_u6bin"
    else
        # live leg: the m3 healthy stub (empty group list, rc 0). The
        # m3 sudo stub answers healthy only with OPK_SUDO_STUB=clean —
        # unset it renders a SILENT probe (probe-failed = unknown),
        # which would leak into this leg's healthy assertion.
        _u6_idbin="$_m3bin"
    fi
    (
        PATH="$_u6_idbin:$_u6bin:$PATH" ROOT_EQUIV_SOCKS="$WORK/absent-u6.sock"
        if [ "$1" = live ]; then
            OPK_SUDO_STUB=clean
            export OPK_SUDO_STUB
        fi
        export PATH ROOT_EQUIV_SOCKS
        set +e
        . "$2"
        . "$3"
        OPENCODE_USER=opencode
        status_section_root_equiv
    ) 2>&1 || true
}
_u6out_dead=$(u6_run dead "$UI_LIB" "$STATUS_CORE")
if printf '%s' "$_u6out_dead" | grep -qF 'unknown — cannot resolve opencode groups (id -nG failed)' &&
    ! printf '%s' "$_u6out_dead" | grep -qF 'no root-equivalent access found' &&
    printf '%s' "$_u6out_dead" | grep -qF 'incomplete — ' &&
    printf '%s' "$_u6out_dead" | grep -qF 'probe(s) unknown, not a clean negative'; then
    pass "result row: unknown-only audit renders incomplete, never the green negative (#822 U6)"
else
    fail "result row: unknown-only audit must not print the green negative (#822 U6, out=$(printf '%s' "$_u6out_dead" | tail -4))"
fi
_u6out_live=$(u6_run live "$UI_LIB" "$STATUS_CORE")
# ambient-robust since #838 a C2: a WSL host's win-interop unknown renders
# as a plain uncounted row, so this negative assert holds on every host
if ! printf '%s' "$_u6out_live" | grep -qF 'incomplete — ' &&
    ! printf '%s' "$_u6out_live" | grep -qF 'unknown — cannot resolve'; then
    pass "result row: healthy audit never prints the incomplete warn (#822 U6)"
else
    fail "result row: healthy audit must not render incomplete (out=$(printf '%s' "$_u6out_live" | tail -4))"
fi
# source wiring: the seven transient unknown arms count (the win-interop
# geometry-unknown is deliberately uncounted, #838 a C2; the #1051
# mktemp-failure arm is the sixth, the pr-01159 a A2 write-leg arm the
# seventh), and the closing
# row gates on the counter (comment-stripped presence legs + the count)
if live_src "$STATUS_CORE" | grep -qF 'sra_unknown=$((sra_unknown + 1))' &&
    [ "$(live_src "$STATUS_CORE" | grep -cF 'sra_unknown=$((sra_unknown + 1))')" -eq 7 ] &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv_warn "result" "incomplete — $sra_unknown probe(s) unknown, not a clean negative"' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv_ok "result" "no root-equivalent access found for $OPENCODE_USER"'; then
    pass "result row wiring: 7 transient arms count, closing row gates on the counter (#822 U6, #838 a C2, #841, #1051, #1159 a A2)"
else
    fail "result row wiring: unknown arms/counter gate drifted (#822 U6)"
fi
# the round-a missing-user gate leg was REMOVED with its gate (#838 a C1):
# status.sh exits before the sections whenever installed=false, so the
# gate was unreachable in every not-installed shape and silently skipped
# the audit on its only reachable trigger (an installed host)

# --- 1c4. #1051: glob characters in the socket list never pathname-expand --
# ROOT_EQUIV_SOCKS and the /mnt/wsl find output flowed the unquoted for
# split as PATTERNS: a token carrying ? * [ expanded against the
# filesystem before the [ -S ] probe (the bridge twin's live shape, the
# #1051 triage probe). The list now iterates line-wise from a temp file
# (`read` never expands). Discriminating fixture: the override pattern
# names ONLY a real, world-writable sibling socket — a glob-expanding
# split would probe the sibling and flag it AGENT-REACHABLE; the literal
# token cannot exist, so the run must never name the sibling (the ENOENT
# skip). The positive control run (direct override, same extracted
# section) proves the loop-probe machinery actually iterates — the
# negative leg alone would stay green over a scan that never ran.
_glob_sock="$WORK/root-sock"
python3 - "$_glob_sock" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
PYEOF
chmod 666 "$_glob_sock" 2>/dev/null
_glob_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"
        ROOT_EQUIV_SOCKS="$WORK/ro?t-sock"
        eval "$AUDIT_SECTION"
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
_globpos_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"
        ROOT_EQUIV_SOCKS="$_glob_sock"
        eval "$AUDIT_SECTION"
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
if printf '%s' "$_glob_out" | grep -q "Root-equivalent access" &&
    ! printf '%s' "$_glob_out" | grep -qF "$_glob_sock" &&
    printf '%s' "$_globpos_out" | grep -qF "$_glob_sock" &&
    printf '%s' "$_globpos_out" | grep -qF "AGENT-REACHABLE" &&
    ! printf '%s' "$_glob_out" | grep -q "parameter not set"; then
    pass "socket list: a glob token stays literal (sibling never probed), the direct control still flags (#1051)"
else
    fail "socket list: glob token expanded, the control failed, or the section crashed (neg-out tail: $(printf '%s' "$_glob_out" | tail -2)) (#1051)"
fi

# the #1051 mktemp-failure arm (#674 b D3 shape, #822 U6 discipline): a
# dead mktemp degrades the socket scan to a COUNTED unknown row — the
# closing verdict renders incomplete, never the clean negative. Executed
# through a PATH-prepended stub (mktemp exits 1; every other external
# resolves from the real PATH behind it).
_m1051bin="$WORK/mktemp-dead-bin"
mkdir -p "$_m1051bin"
printf '#!/bin/sh\nexit 1\n' >"$_m1051bin/mktemp"
chmod 755 "$_m1051bin/mktemp"
_mkdead_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"
        ROOT_EQUIV_SOCKS="$_glob_sock"
        PATH="$_m1051bin:$PATH"
        export PATH ROOT_EQUIV_SOCKS
        eval "$AUDIT_SECTION"
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
if printf '%s' "$_mkdead_out" | grep -qF 'unknown — mktemp failed (is $TMPDIR writable?) — socket scan skipped' &&
    printf '%s' "$_mkdead_out" | grep -qF 'incomplete — '; then
    pass "socket scan: a dead mktemp renders the counted unknown, never the clean negative (#1051, #822 U6)"
else
    fail "socket scan: mktemp-failure arm misbehaves (out=$(printf '%s' "$_mkdead_out" | tail -4)) (#1051)"
fi

# the pr-01159 a A2 write-leg arm: a dead tr (or a failing redirect-open)
# used to leave the staged file empty/truncated and the loop iterated
# zero-to-partial rows with NO accounting — the clean negative rendered
# over a skipped scan. The arm now counts the unknown and skips (same
# #822 U6 discipline), rendered through its OWN row so the two degraded
# arms stay leg-distinguishable. Executed through a PATH-prepended stub
# (tr exits 1; the section's other tr consumers degrade harmlessly in
# this drive — their rows are not the asserts' subject).
_trdead_bin="$WORK/tr-dead-bin"
mkdir -p "$_trdead_bin"
printf '#!/bin/sh\nexit 1\n' >"$_trdead_bin/tr"
chmod 755 "$_trdead_bin/tr"
_trdead_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        OPENCODE_USER="root"
        ROOT_EQUIV_SOCKS="$_glob_sock"
        PATH="$_trdead_bin:$PATH"
        export PATH ROOT_EQUIV_SOCKS
        eval "$AUDIT_SECTION"
        status_section_root_equiv
        exit 0
    ) 2>&1
) || true
if printf '%s' "$_trdead_out" | grep -qF 'unknown — socket list staging failed (tr or $TMPDIR) — socket scan skipped' &&
    printf '%s' "$_trdead_out" | grep -qF 'incomplete — '; then
    pass "socket scan: a dead tr renders the counted unknown, never the clean negative (#1159 a A2)"
else
    fail "socket scan: write-leg arm misbehaves (out=$(printf '%s' "$_trdead_out" | tail -4)) (#1159 a A2)"
fi

# wiring: the section routes the win-interop and socket probes through the
# verdict helpers, and the stat-failure rows exist as uncounted unknowns
if live_src "$STATUS_CORE" | grep -qF 'status_win_interop_verdict /mnt/c/Windows/System32/cmd.exe' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv "win interop" "unknown — cannot stat cmd.exe"' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv "socket" "$sra_s — unknown (cannot stat the socket)"'; then
    pass "section wiring: stat-failed win-interop and socket rows render unknown (#569)"
else
    fail "section wiring: unknown rows for stat-failed probes (#569)"
fi

# --- 1c3c. #841: a socket under a non-traversable parent renders unknown ----
# The old `[ -S ] || continue` skip conflated "not a socket" (ENOENT, the
# normal host shape — silent skip) with a probe FAILURE (EACCES under a
# restricted parent): the socket rendered NO row at all and the section
# could close the affirmative green over a degraded audit. The failed test
# now re-probes with the diagnostic captured: Permission denied renders the
# counted unknown row (the rc-2 arm's wording), ENOENT stays a silent skip.
# Real socket, real ls, real permissions — no stubs can fake the kernel's
# EACCES. The jail dir returns to 0755 before the arm ends: the harness
# EXIT trap's rm cannot cross a 000 dir. Root-hermetic (#859): root stats
# through the 000 jail, the EACCES never arises — uid-gated, disclosed skip.
if [ "$(id -u)" != 0 ]; then
    _audit_jail="$WORK/e841-jail"
    mkdir -p "$_audit_jail"
    python3 - "$_audit_jail/hidden.sock" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
PYEOF
    chmod 666 "$_audit_jail/hidden.sock"
    chmod 000 "$_audit_jail"
    _e841_out=$(
        (
            PATH="$_m3bin:$PATH" # the healthy id stub (-nG rc 0), healthy sudo
            OPK_SUDO_STUB=clean
            export PATH OPK_SUDO_STUB
            set +e
            . "$UI_LIB"
            . "$STATUS_CORE"
            OPENCODE_USER=opencode
            ROOT_EQUIV_SOCKS="$_audit_jail/hidden.sock"
            status_section_root_equiv
        ) 2>&1 || true
    )
    chmod 755 "$_audit_jail" # restore BEFORE the harness trap (rm vs 000 dir)
    if printf '%s' "$_e841_out" | grep -qF 'unknown (cannot stat the socket)' &&
        printf '%s' "$_e841_out" | grep -qF 'incomplete — ' &&
        ! printf '%s' "$_e841_out" | grep -qF 'no root-equivalent access found'; then
        pass "socket row: EACCES parent renders the counted unknown, never the green negative (#841)"
    else
        _e841cap=$(printf '%s' "$_e841_out" | tail -4)
        fail "socket row: EACCES-parent socket skipped or audit stayed green (#841, out=$_e841cap)"
    fi
else
    echo "  pin skipped: #841 EACCES-jail arm needs a non-root uid (root reads through 000) (#859)"
fi
# the ENOENT negative: an absent path under a TRAVERSABLE parent stays a
# silent skip — no unknown row, and the healthy audit keeps the green
_e841_absent=$(
    (
        PATH="$_m3bin:$PATH"
        OPK_SUDO_STUB=clean
        export PATH OPK_SUDO_STUB
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        OPENCODE_USER=opencode
        ROOT_EQUIV_SOCKS="$WORK/e841-truly-absent.sock"
        status_section_root_equiv
    ) 2>&1 || true
)
if ! printf '%s' "$_e841_absent" | grep -qF 'unknown (cannot stat the socket)' &&
    ! printf '%s' "$_e841_absent" | grep -qF 'incomplete — ' &&
    printf '%s' "$_e841_absent" | grep -qF 'no root-equivalent access found'; then
    pass "socket row: ENOENT stays a silent skip, audit stays green (#841)"
else
    fail "socket row: ENOENT over-reports unknown or lost the green negative (#841, out=$(printf '%s' "$_e841_absent" | tail -4))"
fi

# --- 1c4. #594: group-probe failures are unknown, never counted verdicts --------
# The root-equiv lane's two group probes (the helper's second stat %G and
# the section's id -nG) used to fold a dead probe into a counted red/green.
# The class sweep also covers the ancestry stat %A / %G whose failure used
# to render the counted "blocks traversal" warning. Every failure path is
# executed here through PATH stubs, observed through the shipped helpers.
_s4bin="$WORK/s4statstub"
_s4ibin="$WORK/s4idstub"
mkdir -p "$_s4bin" "$_s4ibin"
_real_stat=$(command -v stat)
_real_id=$(command -v id)
cat >"$_s4bin/stat" <<STUBEOF
#!/bin/sh
case "\$1 \$2" in
    "-c %G" | "-c %A") exit 1 ;;
esac
exec "$_real_stat" "\$@"
STUBEOF
cat >"$_s4ibin/id" <<STUBEOF
#!/bin/sh
[ "\$1" = "-nG" ] && exit 1
exec "$_real_id" "\$@"
STUBEOF
chmod +x "$_s4bin/stat" "$_s4ibin/id"

# A real group-writable socket with a resolvable group name.
_s4sock="$WORK/s4-group.sock"
python3 - "$_s4sock" <<'PYEOF'
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
PYEOF
chmod 660 "$_s4sock"
_s4grp=$(id -gn)

# S1 — second stat failure returns rc 2 for an empty AND a non-empty groups
# list: the old empty ssr_grp made *" "* match ANY list (the padding
# spaces guarantee a space), so a dead %G always rendered the counted red
# AGENT-REACHABLE — uniformly a false red, never a false green (#621 a Q2).
(
    . "$UI_LIB"
    . "$STATUS_CORE"
    PATH="$_s4bin:$PATH"
    export PATH
    _s4rc=0
    status_sock_agent_reachable "$_s4sock" "" || _s4rc=$?
    [ "$_s4rc" -eq 2 ] && echo S1-EMPTY-RC2-OK
    _s4rc=0
    status_sock_agent_reachable "$_s4sock" "$_s4grp" || _s4rc=$?
    [ "$_s4rc" -eq 2 ] && echo S1-GROUPS-RC2-OK
) >"$WORK/s4-s1.out" 2>&1 || true

# S2 helper — the groups-probe rc argument alone (real stat, no stub) must
# turn the group arm into rc 2, while a world-writable socket stays visibly
# reachable and a non-group-writable one stays a valid counted green.
(
    . "$UI_LIB"
    . "$STATUS_CORE"
    _s4rc=0
    status_sock_agent_reachable "$_s4sock" "$_s4grp" 1 || _s4rc=$?
    [ "$_s4rc" -eq 2 ] && echo S2-GROUPW-RC2-OK
    chmod 666 "$_s4sock"
    status_sock_agent_reachable "$_s4sock" "" 1 && echo S2-WORLDW-OK
    chmod 644 "$_s4sock"
    _s4rc=0
    status_sock_agent_reachable "$_s4sock" "$_s4grp" 1 || _s4rc=$?
    [ "$_s4rc" -eq 1 ] && echo S2-NONGROUPW-GREEN-OK
    chmod 660 "$_s4sock"
) >"$WORK/s4-s2.out" 2>&1 || true

# Sweep helper — a failed ancestry stat returns the distinct "unknown:"
# marker rather than the counted blocker path.
_s4root="$WORK/s4root"
mkdir -p "$_s4root/proj"
(
    . "$UI_LIB"
    . "$STATUS_CORE"
    PATH="$_s4bin:$PATH"
    export PATH
    case "$(_st_root_blocker "$_s4root/proj")" in
        unknown:*) echo S4-BLOCKER-UNKNOWN-OK ;;
    esac
) >"$WORK/s4-sweep.out" 2>&1 || true

# Sweep completion — a dead getfacl probe is unknown too (rc 2), and the
# restructured capture still honors a named ACL entry with x. The 0700 dir
# keeps the %A arm from short-circuiting so both reach the getfacl arm.
_s4gbin="$WORK/s4getfaclfail"
_s4gbin2="$WORK/s4getfaclgrant"
mkdir -p "$_s4gbin" "$_s4gbin2" "$WORK/s4acl/proj"
cat >"$_s4gbin/getfacl" <<'GFAILEOF'
#!/bin/sh
exit 1
GFAILEOF
cat >"$_s4gbin2/getfacl" <<'GGRANTEOF'
#!/bin/sh
printf 'user:named-user:r-x\n'
GGRANTEOF
chmod +x "$_s4gbin/getfacl" "$_s4gbin2/getfacl"
chmod 700 "$WORK/s4acl"
(
    . "$UI_LIB"
    . "$STATUS_CORE"
    PATH="$_s4gbin:$PATH"
    export PATH
    _s4rc=0
    _st_ancestor_grants_x "$WORK/s4acl" || _s4rc=$?
    [ "$_s4rc" -eq 2 ] && echo G-GETFACL-RC2-OK
    case "$(_st_root_blocker "$WORK/s4acl/proj")" in
        unknown:*) echo G-BLOCKER-UNKNOWN-OK ;;
    esac
    PATH="$_s4gbin2:$PATH"
    _st_ancestor_grants_x "$WORK/s4acl" && echo G-GETFACL-GRANT-OK
) >"$WORK/s4-getfacl.out" 2>&1 || true

# (#621 a Q1, b B1) — the ancestry stat %G rc-2 arm, pinned behaviorally:
# %A succeeds without other-x, getfacl succeeds with only base entries (no
# named grant), %G dies -> rc 2, and the blocker carries the unknown marker.
# Stub heredoc UNQUOTED on purpose: the real stat path is baked at write
# time (the quoted shape left exec "$_real_stat" literal and killed %A —
# rc 2 then fired from the %A arm, not the %G arm the pin pins).
_s4g2bin="$WORK/s4statgfail"
_s4g3bin="$WORK/s4getfaclbase"
mkdir -p "$_s4g2bin" "$_s4g3bin" "$WORK/s4aclg/proj"
cat >"$_s4g2bin/stat" <<STGEOF
#!/bin/sh
case "\$1 \$2" in
    "-c %G") exit 1 ;;
esac
exec "$_real_stat" "\$@"
STGEOF
cat >"$_s4g3bin/getfacl" <<'GFNLEOF'
#!/bin/sh
printf 'user::rwx\ngroup::---\nother::---\n'
GFNLEOF
chmod +x "$_s4g2bin/stat" "$_s4g3bin/getfacl"
chmod 700 "$WORK/s4aclg"
(
    . "$UI_LIB"
    . "$STATUS_CORE"
    PATH="$_s4g2bin:$_s4g3bin:$PATH"
    export PATH
    _s4rc=0
    _st_ancestor_grants_x "$WORK/s4aclg" || _s4rc=$?
    [ "$_s4rc" -eq 2 ] && echo A-G-RC2-OK
    case "$(_st_root_blocker "$WORK/s4aclg/proj")" in
        unknown:*) echo A-G-BLOCKER-UNKNOWN-OK ;;
    esac
) >"$WORK/s4-aclg.out" 2>&1 || true

_s4_ok=0
for _want in S1-EMPTY-RC2-OK S1-GROUPS-RC2-OK S2-GROUPW-RC2-OK S2-WORLDW-OK \
    S2-NONGROUPW-GREEN-OK S4-BLOCKER-UNKNOWN-OK G-GETFACL-RC2-OK \
    G-BLOCKER-UNKNOWN-OK G-GETFACL-GRANT-OK A-G-RC2-OK A-G-BLOCKER-UNKNOWN-OK; do
    if grep -q "$_want" "$WORK/s4-s1.out" "$WORK/s4-s2.out" "$WORK/s4-sweep.out" \
        "$WORK/s4-getfacl.out" "$WORK/s4-aclg.out"; then
        _s4_ok=$((_s4_ok + 1))
    else
        fail "group-probe failure pin: missing $_want"
    fi
done
[ "$_s4_ok" -eq 11 ] && pass "group-probe failure helpers: 11/11 (#594 S1/S2 + sweep)"

# S2 section — id -nG fails mid-run; the group-writable socket must render
# the uncounted unknown rows and never the counted green "not agent-reachable".
_s4out=$(
    (
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        OPENCODE_USER=root
        ROOT_EQUIV_SOCKS="$_s4sock"
        PATH="$_s4ibin:$PATH"
        export PATH
        status_section_root_equiv
    ) 2>&1
) || true
if printf '%s' "$_s4out" | grep -qF 'unknown — cannot resolve root groups (id -nG failed)' &&
    printf '%s' "$_s4out" | grep -qF 'unknown (cannot resolve agent groups)' &&
    ! printf '%s' "$_s4out" | grep -qF 'cannot stat the socket' &&
    ! printf '%s' "$_s4out" | grep -qF 'not agent-reachable'; then
    pass "id -nG failure: groups row + cause-named socket row, never counted green (#594 S2)"
else
    fail "id -nG failure section (out=$(printf '%s' "$_s4out" | head -5))"
fi

# Sweep section — a failed ancestry stat renders the uncounted unknown row
# and never the counted "blocks traversal" warning.
_s4projects="$WORK/s4-projects.conf"
printf '%s\n' "$_s4root/proj" >"$_s4projects"
_s4out3=$(
    (
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        OPENCODE_USER=root
        PROJECTS_CONF="$_s4projects"
        PATH="$_s4bin:$PATH"
        export PATH
        status_section_projects
    ) 2>&1
) || true
if printf '%s' "$_s4out3" | grep -qF 'traversal unknown — an ancestor probe failed (stat or ACL)' &&
    ! printf '%s' "$_s4out3" | grep -qF 'blocks traversal'; then
    pass "ancestry stat failure: uncounted unknown, never counted blocker (#594 sweep)"
else
    fail "ancestry stat failure section (out=$(printf '%s' "$_s4out3" | head -5))"
fi

# --- #660 M6: comment lines in projects.conf render no false-red rows ------------
# The reader used to feed "# note" to [ -d ] and count a ui_miss "directory
# missing" row per comment -- a hand-annotated conf read as exit-1 red. The
# count row must also name the real entries only.
_m6conf="$WORK/s4-m6-projects.conf"
mkdir -p "$WORK/s4m6/proj"
{
    printf '%s\n' '# ops annotation'
    printf '%s\n' "$WORK/s4m6/proj"
} >"$_m6conf"
_m6out=$(
    (
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        OPENCODE_USER=root
        PROJECTS_CONF="$_m6conf"
        status_section_projects
    ) 2>&1
) || true
if ! printf '%s' "$_m6out" | grep -qF 'directory missing' &&
    ! printf '%s' "$_m6out" | grep -qF '# ops annotation'; then
    pass "comment lines render no miss rows (#660 M6)"
else
    fail "a comment line must not render a miss row (#660 M6, out=$(printf '%s' "$_m6out" | head -5))"
fi
if printf '%s' "$_m6out" | grep -qF 'Projects (1)' &&
    printf '%s' "$_m6out" | grep -qF "$WORK/s4m6/proj"; then
    pass "comment lines do not count as projects; the real root renders (#660 M6)"
else
    fail "the projects count/rows must skip comments (#660 M6, out=$(printf '%s' "$_m6out" | head -5))"
fi

# (#621 a S1) — a host without getfacl: the audit degrades disclosed, not
# blind — stat-only verdicts stay counted, the unknown row stays away, and
# the section names the missing probe once.
_s4min="$WORK/s4minpath"
mkdir -p "$_s4min" "$WORK/s4aclmin/proj"
ln -s "$(command -v stat)" "$_s4min/stat"
ln -s "$(command -v grep)" "$_s4min/grep"
ln -s "$(command -v dirname)" "$_s4min/dirname"
chmod 700 "$WORK/s4aclmin"
_s4minconf="$WORK/s4-min-projects.conf"
printf '%s\n' "$WORK/s4aclmin/proj" >"$_s4minconf"
_s4out4=$(
    (
        set +e
        . "$UI_LIB"
        . "$STATUS_CORE"
        OPENCODE_USER=root
        PROJECTS_CONF="$_s4minconf"
        PATH="$_s4min"
        export PATH
        status_section_projects
    ) 2>&1
) || true
if printf '%s' "$_s4out4" | grep -qF 'unavailable (getfacl missing) — traversal verdicts are stat-only' &&
    printf '%s' "$_s4out4" | grep -qF 'blocks traversal' &&
    ! printf '%s' "$_s4out4" | grep -qF 'traversal unknown'; then
    pass "getfacl-less host: disclosed stat-only degradation, counted blocker stays (#621 a S1)"
else
    fail "getfacl-less section (out=$(printf '%s' "$_s4out4" | head -5))"
fi

if live_src "$STATUS_CORE" | grep -qF 'ssr_grp=$(stat -c %G "$1" 2>/dev/null) || return 2' &&
    live_src "$STATUS_CORE" | grep -qF 'sra_groups=$(id -nG "$OPENCODE_USER" 2>/dev/null) || sra_groups_rc=$?' &&
    live_src "$STATUS_CORE" | grep -qF 'status_sock_agent_reachable "$sra_s" "$sra_groups" "$sra_groups_rc"' &&
    live_src "$STATUS_CORE" | grep -qF '_stx_acl=$(getfacl -p "$1" 2>/dev/null) || return 2' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv "socket" "$sra_s — unknown (cannot resolve agent groups)"' &&
    live_src "$STATUS_CORE" | grep -qF '_stx_grp=$(stat -c %G "$1" 2>/dev/null) || return 2' &&
    live_src "$STATUS_CORE" | grep -qF 'if command -v getfacl >/dev/null 2>&1; then' &&
    live_src "$STATUS_CORE" | grep -qF 'traversal unknown — an ancestor probe failed (stat or ACL)'; then
    pass "source wiring: group/ACL probes capture their own rc, rows name the cause (#594, #621 a Q1/S1/M2)"
else
    fail "source wiring: group/ACL probes capture their own rc, rows name the cause (#594, #621 a Q1/S1/M2)"
fi

# --- 1d. live ddev version probe (issue #56) -------------------------------------
# DDEV_VERSION in install.conf is an install-time stamp; status.sh must
# report the LIVE binary version instead (the stale stamp showed 1.25.3
# while the terminal's `ddev --version` answered 1.25.4). Extract the
# whole _st_ddev_version function and run it with a fake ddev shim ahead
# on PATH — command -v resolves the shim first, so the host's own ddev
# cannot interfere. (#402 a c1: the fragment must be a balanced unit —
# the #221 a W8 sh -n discipline is pinned here too, not just assumed.)
DDEV_PROBE="$(extract_func "$STATUS_CORE" _st_ddev_version)"
if [ -n "$DDEV_PROBE" ] && printf '%s\n' "$DDEV_PROBE" | sh -n; then
    pass "ddev version probe function extractable from sh/status-core.sh (sh -n clean)"
else
    fail "ddev version probe function extractable from sh/status-core.sh (sh -n clean)"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
printf '#!/bin/sh\necho "ddev version v1.25.4"\n' >"$WORK/ddev"
chmod +x "$WORK/ddev"
probe_out=$(
    (
        PATH="$WORK:$PATH"
        export PATH
        set -u
        set +e
        . "$UI_LIB"
        DDEV_VERSION="1.25.3"
        eval "$DDEV_PROBE"
        _st_ddev_version
        exit 0
    ) 2>&1
) || true
if printf '%s' "$probe_out" | grep -q "1.25.4" &&
    ! printf '%s' "$probe_out" | grep -q "1.25.3"; then
    pass "ddev version: live probe wins over the install-time stamp (issue #56)"
else
    fail "ddev version: live probe wins over the stamp (out=$probe_out)"
fi

# the < 1.25 gate must judge the LIVE version too
printf '#!/bin/sh\necho "ddev version v1.24.2"\n' >"$WORK/ddev"
probe_low=$(
    (
        PATH="$WORK:$PATH"
        export PATH
        set -u
        set +e
        . "$UI_LIB"
        DDEV_VERSION="1.24.2"
        eval "$DDEV_PROBE"
        _st_ddev_version
        exit 0
    ) 2>&1
) || true
if printf '%s' "$probe_low" | grep -q "rootless needs ddev >= 1.25"; then
    pass "ddev version: live version < 1.25 keeps the red gate"
else
    fail "ddev version: live version < 1.25 keeps the red gate (out=$probe_low)"
fi

# fallback: no binary answers -> the stamp, annotated (static assert: the
# standard locations /usr/local/bin/ddev and /usr/bin/ddev exist on real
# hosts and cannot be shadowed in-process)
if live_src "$STATUS_CORE" | grep -q 'recorded at install time'; then
    pass "ddev version: stamp fallback annotated when no binary answers"
else
    fail "ddev version: stamp fallback annotated when no binary answers"
fi

# --- 1d-2. helper probe tier (issue #72) -------------------------------------------
# ddev >= 1.25.4 refuses root ("DDEV is not designed to be run with root
# privileges", exit 1 before printing anything): a root-run `sudo opk
# status` got an EMPTY `ddev --version` and fell back to the stale
# install-time stamp. When the direct probe stays silent, the block must
# ask the kit's ddev-as-opencode helper AS THE OPENCODE USER — it runs
# ddev exactly the way the kit does (root needs no password for sudo -u,
# the developer hits the kit's NOPASSWD sudoers rule). Functional with
# stubs: a "present but silent" ddev mirrors the root failure exactly
# (binary found, no version), the fake sudo answers the helper call, and
# LIBDIR points at a stub kit with an executable helper.
mkdir -p "$WORK/fakekit/bin" "$WORK/quiet"
printf '#!/bin/sh\nexit 1\n' >"$WORK/fakekit/bin/ddev-as-opencode"
chmod +x "$WORK/fakekit/bin/ddev-as-opencode"
printf '#!/bin/sh\necho "ddev version v1.26.0"\n' >"$WORK/sudo"
chmod +x "$WORK/sudo"
printf '#!/bin/sh\nexit 1\n' >"$WORK/quiet/ddev"
chmod +x "$WORK/quiet/ddev"
probe_helper=$(
    (
        PATH="$WORK/quiet:$WORK:$PATH"
        export PATH
        set -u
        set +e
        . "$UI_LIB"
        LIBDIR="$WORK/fakekit"
        OPENCODE_USER="opencode"
        DDEV_VERSION="1.25.3"
        eval "$DDEV_PROBE"
        _st_ddev_version
        exit 0
    ) 2>&1
) || true
if printf '%s' "$probe_helper" | grep -q "1.26.0" &&
    ! printf '%s' "$probe_helper" | grep -q "1.25.3"; then
    pass "ddev version: helper probe answers when root-run ddev stays silent (issue #72)"
else
    fail "ddev version: helper probe tier (out=$(printf '%s' "$probe_helper" | head -3))"
fi

# the helper tier must never prompt for a password inside a status output
if live_src "$STATUS_CORE" | grep -q 'sudo -n -u'; then
    pass "ddev version: helper probe uses sudo -n (no password prompt)"
else
    fail "ddev version: helper probe uses sudo -n (no password prompt)"
fi

# --- 1e. channel stamp display (issue #38) ----------------------------------------
# status.sh shows the KIT_CHANNEL stamp from install.conf; unstamped
# (pre-beta) installs must say so instead of crashing under set -u.
channel_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        KIT_CHANNEL="stable"
        eval "$(sed -n '/# Channel stamp (issue #38)/,/^[[:space:]]*fi$/p' "$STATUS_CORE")"
        exit 0
    ) 2>&1
) || true
if printf '%s' "$channel_out" | grep -q "stable" &&
    ! printf '%s' "$channel_out" | grep -q "unstamped"; then
    pass "channel: stamped value shown"
else
    fail "channel: stamped value shown (out=$channel_out)"
fi
channel_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        unset KIT_CHANNEL
        eval "$(sed -n '/# Channel stamp (issue #38)/,/^[[:space:]]*fi$/p' "$STATUS_CORE")"
        exit 0
    ) 2>&1
) || true
if printf '%s' "$channel_out" | grep -q "unstamped" &&
    ! printf '%s' "$channel_out" | grep -q "parameter not set"; then
    pass "channel: unstamped install reports master (unstamped) without crashing"
else
    fail "channel: unstamped install reports master (unstamped) without crashing (out=$channel_out)"
fi
# #931: the stamp is sourced wholesale with no shape gate of its own —
# a control byte in the conf value renders as the scrub character, never
# raw (the VERSION scrub's sibling idiom).
channel_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        KIT_CHANNEL="$(printf 'stab\033le')"
        eval "$(sed -n '/# Channel stamp (issue #38)/,/^[[:space:]]*fi$/p' "$STATUS_CORE")"
        exit 0
    ) 2>&1
) || true
if printf '%s' "$channel_out" | grep -qF 'stab?le' &&
    ! printf '%s' "$channel_out" | grep -q "$(printf '\033')"; then
    pass "channel: control bytes in the stamp render scrubbed (#931)"
else
    fail "channel: control-byte stamp scrub (out=$channel_out)"
fi

# --- 1f. management footer uses the opk shorthand (issue #62) ---------------------
# The footer is the hint users copy-paste; it must print the short CLI
# commands, not the library paths behind them.
if live_src "$STATUS_CORE" | grep -qF 'ui_detail "sudo opk config' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_detail "sudo opk update' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_detail "opk uninstall' &&
    ! grep -q 'management/config\.sh.*change settings' "$STATUS" "$STATUS_CORE" &&
    ! grep -q 'management/update\.sh.*re-deploy' "$STATUS" "$STATUS_CORE" &&
    ! grep -q 'management/uninstall\.sh.*remove the kit' "$STATUS" "$STATUS_CORE"; then
    pass "management footer prints opk shorthand, not library paths (issue #62)"
else
    fail "management footer prints opk shorthand, not library paths (issue #62)"
fi

# --- 2. not-installed state: exit 0 + install hint ------------------------------

if ! id opencode >/dev/null 2>&1; then
    out=$(sh "$STATUS" 2>&1)
    rc=$?
    if [ "$rc" = "0" ] && printf '%s' "$out" | grep -q "Hardening NOT active"; then
        pass "not-installed host: hint shown, exit 0"
    else
        fail "not-installed host: hint shown, exit 0 (rc=$rc)"
    fi
else
    echo "  info   opencode user exists on this host — skipping not-installed check"
fi

# --- 3. traversal warning helpers (ancestor chain of a root) --------------------

# Extract the two helpers verbatim from status.sh and exercise them on a
# fixture chain: W (700) / t (700) / w (755) / proj — walking up from
# proj, t is the first blocker; after a traverse-only ACL on t and W the
# chain is clean.
# helpers are top-level definitions in the section lib (#346 wave 1)
. "$STATUS_CORE"
OPENCODE_GROUP="$(id -gn)"
W3=$(mktemp -d)
mkdir -p "$W3/t/w/proj"
chmod 700 "$W3" "$W3/t"
chmod 755 "$W3/t/w"
if [ "$(_st_root_blocker "$W3/t/w/proj")" = "$W3/t" ]; then
    pass "blocker check names the first blocking ancestor"
else
    fail "blocker check names the first blocking ancestor (got '$(_st_root_blocker "$W3/t/w/proj"))')"
fi
setfacl -m "g:$OPENCODE_GROUP:X" "$W3" "$W3/t"
if [ -z "$(_st_root_blocker "$W3/t/w/proj")" ]; then
    pass "blocker check accepts traverse-only ACL entries"
else
    fail "blocker check accepts traverse-only ACL entries (got '$(_st_root_blocker "$W3/t/w/proj"))')"
fi
rm -rf "$W3"

# --- 1c. empty projects.conf header (0.0.43a F8) ---------------------------------
# `grep -c .` on an empty file prints 0 AND exits 1 — the old `|| echo 0`
# appended a second 0 and the captured "0<newline>0" broke the "Projects"
# header across lines. The shipped counting block is extracted and run
# with a stubbed ui_section against an empty and a missing projects.conf.
sed -n '/_st_pc=/,/ui_section "Projects/p' "$STATUS_CORE" >"$WORK/pc-block.sh"
if [ -s "$WORK/pc-block.sh" ] && grep -q 'ui_section "Projects' "$WORK/pc-block.sh"; then
    pass "the projects-count block is extractable from status.sh"
else
    fail "the projects-count block is extractable from status.sh"
fi
: >"$WORK/empty-projects.conf"
_pc_empty="$(PROJECTS_CONF="$WORK/empty-projects.conf" sh -c '
    ui_section() { printf "%s" "$1"; }
    . "$1"
' sh "$WORK/pc-block.sh" 2>/dev/null || true)"
if [ "$_pc_empty" = "Projects (0)" ]; then
    pass "empty projects.conf renders a one-line 'Projects (0)' header"
else
    fail "empty projects.conf renders a one-line 'Projects (0)' header (got '$_pc_empty')"
fi
_pc_missing="$(PROJECTS_CONF="$WORK/nope-projects.conf" sh -c '
    ui_section() { printf "%s" "$1"; }
    . "$1"
' sh "$WORK/pc-block.sh" 2>/dev/null || true)"
if [ "$_pc_missing" = "Projects (0)" ]; then
    pass "missing projects.conf renders 'Projects (0)' too"
else
    fail "missing projects.conf renders 'Projects (0)' too (got '$_pc_missing')"
fi
printf '/var/tmp/one\n/var/tmp/two\n' >"$WORK/two-projects.conf"
_pc_two="$(PROJECTS_CONF="$WORK/two-projects.conf" sh -c '
    ui_section() { printf "%s" "$1"; }
    . "$1"
' sh "$WORK/pc-block.sh" 2>/dev/null || true)"
if [ "$_pc_two" = "Projects (2)" ]; then
    pass "populated projects.conf counts its roots"
else
    fail "populated projects.conf counts its roots (got '$_pc_two')"
fi

# --- 1d. advisory version probe is bounded (0.0.43b W3) ---------------------------
# The comment claims parity with the wrapper's check — true only with the
# timeout envelope the wrapper got in 0.0.43a F3. A wedged 2.x service can
# make even --version hang (issue #80); opk status, the diagnostic for
# exactly that state, must never hang on it.
if awk '/ADV_VER=\$\(/,/head -1 \|\| true/' "$STATUS_CORE" | grep -q 'timeout 10'; then
    pass "advisory probe is timeout-bounded (0.0.43b W3)"
else
    fail "advisory probe is timeout-bounded (0.0.43b W3)"
fi
# Inversion (conventions.md "Source-counting pins", the #459 a B3
# class): the pinned literal IS a full-line comment (status-core.sh's
# parity note) -- a rider would delete the pinned bytes. Bare grep is
# the sanctioned shape. (No in-place marker here: this pin is an
# if-form, not a rule-2 check shape -- the marker would be decorative;
# review a Q7, #468.)
if grep -qF 'BOUNDED pattern as the wrapper' "$STATUS_CORE"; then
    pass "the probe comment states the bounded parity truthfully"
else
    fail "the probe comment states the bounded parity truthfully"
fi

# --- 0.0.44b W12b/W15/W16: unscannable render, line-wise roots, null coercion -----------
if live_src "$STATUS_CORE" | grep -qF 'scan_unscannable=true' && live_src "$STATUS_CORE" | grep -qF 'agent config unscannable'; then
    pass "status.sh renders unscannable (never false-green) for parser rc != 0 (W12b)"
else
    fail "status.sh renders unscannable (never false-green) for parser rc != 0 (W12b)"
fi
if grep -qF 'str(entry.get("ghsa_id") or "")' "$STATUS_CORE"; then
    pass "status.sh coerces a null ghsa_id (the F7 class twin, V19)"
else
    fail "status.sh coerces a null ghsa_id (the F7 class twin, V19)"
fi
_gap_fn=$(extract_func "$STATUS_CORE" _st_dbdump_gap)
if [ -n "$_gap_fn" ]; then
    pass "status.sh: gap function extractable (W15)"
    _gap_work=$(mktemp -d)
    printf '/var/tmp/root-one\n/var/tmp/my projects\n' >"$_gap_work/projects.conf"
    _gap_args=""
    _gap_rc=0
    (
        PROJECTS_CONF="$_gap_work/projects.conf"
        _mig_root=""
        _mig_dir=""
        # the stubs write to files: _st_dbdump_gap runs inside the pipe's
        # subshell, variables would not propagate out
        ddev_migrate_gap() {
            shift
            printf '%s\n' "$#" >"$_gap_work/argc"
            printf '%s\n' "$*" >"$_gap_work/args"
            return 1
        }
        ddev_migrate_projects() { printf ''; }
        ddev_migrate_home() { printf '/home/some-user-max-mustermann/x'; }
        ui_kv_warn() { :; }
        ui_detail() { :; }
        eval "$_gap_fn"
        grep -v '^[[:space:]]*$' "$PROJECTS_CONF" | _st_dbdump_gap devuser || true
    ) >"$_gap_work/out" 2>/dev/null || _gap_rc=$?
    _got_n=$(sed -n '1p' "$_gap_work/argc")
    _got_roots=$(sed -n '1p' "$_gap_work/args")
    if [ "$_got_n" = "2" ] && [ "$_got_roots" = "/var/tmp/root-one /var/tmp/my projects" ]; then
        pass "gap check feeds roots line-wise: spaced root stays ONE argument (W15)"
    else
        fail "gap check feeds roots line-wise: spaced root stays ONE argument (W15, n=$_got_n roots=$_got_roots)"
    fi
    rm -rf "$_gap_work"
else
    fail "status.sh: gap function extractable (W15)"
fi

# --- issue #1130: a planted manifest.conf symlink renders the tamper row -------
# The NONE arm's old [ ! -f ] gate FOLLOWED a planted link to its regular
# target: the export refused the plant loudly while the status page stayed
# silent (the count site classifies regular-only, the gap probe answers "no
# manifest" the same way). The dedicated link arm names the tamper — no
# registry gate, bad severity. Functional drive of _st_dbdump_gap (extracted
# like the W15 block above): the gap probe is stubbed rc 1 (no INCOMPLETE
# verdict), the ui printers write helper-tagged markers to a file — the
# drive runs in a subshell, variables do not propagate out (the #158
# redirect rule), and the helper tag pins the SEVERITY contract (bad, not
# warn) together with the row (the leg-specific-phrase duty, #520 a B1).
_1130_fn=$(extract_func "$STATUS_CORE" _st_dbdump_gap)
if [ -n "$_1130_fn" ]; then
    pass "status.sh: gap function extractable for the planted-link drive (#1130)"
    _1130_work="$WORK/issue-1130"
    mkdir -p "${_1130_work:?}"
    _1130_reg=""
    _1130_out=""
    _1130_run() {
        _1130_out="$1"
        (
            PATH='/usr/bin:/bin'
            export PATH
            _mig_root=""
            ddev_migrate_gap() { return 1; }
            ddev_migrate_projects() {
                if [ -n "$_1130_reg" ]; then printf '%s\n' "$_1130_reg"; fi
            }
            ddev_migrate_home() {
                # _1130_home_silent=1: the #1047 arm — the resolver rc 1
                # (getent silent) must degrade into its counted skip row.
                [ "${_1130_home_silent:-}" = 1 ] && return 1
                printf '%s' '/home/some-user-max-mustermann/x'
            }
            ui_kv_bad() { printf 'BAD %s\n' "$*" >>"$_1130_out"; }
            ui_kv_warn() { printf 'WARN %s\n' "$*" >>"$_1130_out"; }
            ui_detail() { printf 'DETAIL %s\n' "$*" >>"$_1130_out"; }
            eval "$_1130_fn"
            printf '/var/tmp/one\n' | _st_dbdump_gap devuser || true
        ) >/dev/null 2>&1
    }
    # Arm 1: link to a REGULAR target (the issue's plant) — TAMPERED row,
    # no registry needed, and nothing on the warn channel.
    mkdir -p "${_1130_work:?}/sym/dump"
    printf 'OK|seeded|\n' >"${_1130_work:?}/sym/target.conf"
    ln -s "${_1130_work:?}/sym/target.conf" "${_1130_work:?}/sym/dump/manifest.conf"
    _mig_dir="${_1130_work:?}/sym/dump"
    : >"${_1130_work:?}/sym/out"
    _1130_run "${_1130_work:?}/sym/out"
    if grep -q "BAD db dumps TAMPERED — manifest.conf is a symlink (dump)" "${_1130_work:?}/sym/out" &&
        ! grep -q '^WARN' "${_1130_work:?}/sym/out"; then
        pass "planted manifest symlink (regular target) renders the bad TAMPERED row without a registry (#1130)"
    else
        fail "planted manifest symlink (regular target) silent or mislabeled (#1130, out=$(cat "${_1130_work:?}/sym/out"))"
    fi
    # Arm 2: a DANGLING link is the same tamper (the export seed gate's
    # -e || -L disjunction refuses both spellings — the status row matches).
    mkdir -p "${_1130_work:?}/dang/dump"
    ln -s "${_1130_work:?}/dang/nowhere/manifest.real" "${_1130_work:?}/dang/dump/manifest.conf"
    _mig_dir="${_1130_work:?}/dang/dump"
    : >"${_1130_work:?}/dang/out"
    _1130_run "${_1130_work:?}/dang/out"
    if grep -q '^BAD db dumps TAMPERED' "${_1130_work:?}/dang/out" &&
        ! grep -q '^WARN' "${_1130_work:?}/dang/out"; then
        pass "dangling manifest symlink renders the bad TAMPERED row too (#1130)"
    else
        fail "dangling manifest symlink silent or mislabeled (#1130, out=$(cat "${_1130_work:?}/dang/out"))"
    fi
    # Arm 3: a REGULAR manifest with no gap and an empty registry stays
    # row-free — the new arm must not widen loudness over the quiet state.
    mkdir -p "${_1130_work:?}/reg/dump"
    printf 'OK|proj|\n' >"${_1130_work:?}/reg/dump/manifest.conf"
    _mig_dir="${_1130_work:?}/reg/dump"
    : >"${_1130_work:?}/reg/out"
    _1130_run "${_1130_work:?}/reg/out"
    if [ ! -s "${_1130_work:?}/reg/out" ]; then
        pass "regular manifest, no gap, empty registry stays row-free (#1130 over-loudness guard)"
    else
        fail "regular manifest state grew rows it must not carry (#1130, out=$(cat "${_1130_work:?}/reg/out"))"
    fi
    # Arm 4: a MISSING manifest with a populated registry keeps the
    # pre-existing NONE warn row — the arm moved, its behavior did not.
    mkdir -p "${_1130_work:?}/none/dump"
    _mig_dir="${_1130_work:?}/none/dump"
    _1130_reg='proj|/home/some-user-max-mustermann/one'
    : >"${_1130_work:?}/none/out"
    _1130_run "${_1130_work:?}/none/out"
    if grep -q '^WARN db dumps NONE —' "${_1130_work:?}/none/out" &&
        ! grep -q '^BAD' "${_1130_work:?}/none/out"; then
        pass "missing manifest with a populated registry keeps the NONE warn row (#1130 behavior preserved)"
    else
        fail "NONE arm regressed by the link-arm insertion (#1130, out=$(cat "${_1130_work:?}/none/out"))"
    fi
    # Arm 5 (issue #1047): getent-silent — the resolver's rc 1 degrades
    # into the counted skip row (the old nested substitution swallowed the
    # refusal into "/.ddev", read an empty registry, and rendered NOTHING
    # over a resolvable-looking state). The strip twin names the user; no
    # BAD row appears.
    mkdir -p "${_1130_work:?}/silent/dump"
    _mig_dir="${_1130_work:?}/silent/dump"
    _1130_reg='proj|/home/some-user-max-mustermann/one'
    _1130_home_silent=1
    : >"${_1130_work:?}/silent/out"
    _1130_run "${_1130_work:?}/silent/out"
    unset _1130_home_silent
    if grep -q "^WARN db dumps not checked — home of 'devuser' unresolvable" "${_1130_work:?}/silent/out" &&
        grep -q 'no passwd entry' "${_1130_work:?}/silent/out" &&
        ! grep -q '^BAD' "${_1130_work:?}/silent/out"; then
        pass "getent-silent home: the counted skip row replaces the silent empty-registry read (#1047)"
    else
        fail "dbdump getent-silent arm broken (#1047, out=$(cat "${_1130_work:?}/silent/out"))"
    fi
    # Arm 6 (round a A3): manifest PRESENT + resolver rc 1 — the residual
    # of the gap call's new refusal cause gets its own counted row (the
    # pre-#1153 world read that state as "no gap" and rendered nothing).
    mkdir -p "${_1130_work:?}/gap/dump"
    printf 'OK|proj|\n' >"${_1130_work:?}/gap/dump/manifest.conf"
    _mig_dir="${_1130_work:?}/gap/dump"
    _1130_reg='proj|/home/some-user-max-mustermann/one'
    _1130_home_silent=1
    : >"${_1130_work:?}/gap/out"
    _1130_run "${_1130_work:?}/gap/out"
    unset _1130_home_silent
    if grep -q "^WARN db dumps not checked — home of 'devuser' unresolvable" "${_1130_work:?}/gap/out" &&
        grep -q 'no passwd entry' "${_1130_work:?}/gap/out" &&
        ! grep -q '^BAD' "${_1130_work:?}/gap/out"; then
        pass "manifest-present + unresolvable home: counted row, never a silent no-gap (#1155 a A3)"
    else
        fail "dbdump gap-arm silent shape (#1155 a A3, out=$(cat "${_1130_work:?}/gap/out"))"
    fi
    rm -rf "${_1130_work:?}"
    # no state left behind for a later _st_dbdump_gap drive (#1131 a C3)
    unset _mig_dir _1130_reg _1130_work _1130_fn _1130_out
else
    fail "status.sh: gap function extractable for the planted-link drive (#1130)"
fi

# --- 0.0.45c S3 / 0.0.45d W3: sudo-rules audit flags ANY listing, locale-proof --
# The old regex ('\((ALL|opencode)[^)]*\)') printed the green "none for
# opencode" for a manual `(root)` or `(dev)` grant — the exact later-
# manual-grant class the row exists to catch (S3). W3: the header grep
# alone was locale-fragile — sudo localizes the -l listing and its
# default env_keep preserves LANG/LC_*, so a translated header escaped
# the English pattern; the probe now pins LC_ALL=C and the pattern gains
# a structural runas disjunct. Verbatim pins on both, behavioral replay
# of the REAL extracted pattern against representative listings incl. a
# TRANSLATED header. (#569 M3: the pattern lives in status_sudo_verdict
# as ssv_pat now, and the probe CAPTURES its output instead of piping it
# through grep — the pipe was the rc-masking bug.)
_sudo_grep="$(live_src "$STATUS_CORE" | grep -F 'sudo -n -l -U "$OPENCODE_USER" 2>&1' | head -1 | sed 's/^ *//')"
# (#590 b F2) the pattern leg rides live_src too — a comment carrying
# `ssv_pat=` above the live assignment must not re-anchor the extraction
_sra_pat="$(live_src "$STATUS_CORE" | grep -F "ssv_pat=" | head -1 | sed -e 's/^ *//' -e "s/^ssv_pat=//" -e "s/^'//" -e "s/'\$//")"
if printf '%s\n' "$_sudo_grep" | grep -q 'LC_ALL=C' &&
    ! printf '%s' "$_sudo_grep" | grep -q 'grep'; then
    pass "sudo-rules audit probes with LC_ALL=C, capture not pipe (#569 M3, W3 verbatim pin)"
else
    fail "sudo-rules audit must pin LC_ALL=C and capture its rc (#569 M3/W3)"
fi
if printf '%s\n' "$_sra_pat" | grep -qF 'may run the following commands' &&
    printf '%s\n' "$_sra_pat" | grep -qF '\([^)]+\)'; then
    pass "audit pattern: listing header + structural runas disjunct (W3)"
else
    fail "audit pattern must keep the header and add the runas disjunct (W3)"
fi
if [ -n "$_sra_pat" ]; then
    _s3_flag() { printf '%s\n' "$1" | grep -Eq "$_sra_pat" >/dev/null 2>&1; }
    if _s3_flag 'User opencode may run the following commands on host:
    (root) NOPASSWD: /usr/bin/systemctl restart foo'; then
        pass "a (root) runas grant is flagged red (S3)"
    else
        fail "a (root) runas grant is flagged red (S3)"
    fi
    if _s3_flag 'User opencode may run the following commands on host:
    (dev) NOPASSWD: /bin/foo'; then
        pass "a (dev) runas grant is flagged red (S3)"
    else
        fail "a (dev) runas grant is flagged red (S3)"
    fi
    if _s3_flag 'User opencode may run the following commands on host:
    (ALL : ALL) ALL'; then
        pass "an (ALL) runas grant stays flagged (S3, old regex parity)"
    else
        fail "an (ALL) runas grant stays flagged (S3, old regex parity)"
    fi
    if _s3_flag 'Benutzer opencode darf die folgenden Befehle auf diesem Host ausfuehren:
    (root) NOPASSWD: /usr/bin/foo'; then
        pass "a TRANSLATED header with a runas grant is still flagged (W3)"
    else
        fail "a translated header with a runas grant must be flagged via the runas disjunct (W3)"
    fi
    if _s3_flag 'User opencode is not allowed to run sudo on host.'; then
        fail "the not-allowed wording stays green (S3)"
    else
        pass "the not-allowed wording stays green (S3)"
    fi
    if _s3_flag 'Benutzer opencode darf sudo auf diesem Host nicht ausfuehren.'; then
        fail "the translated not-allowed wording stays green (W3)"
    else
        pass "the translated not-allowed wording stays green (W3)"
    fi
else
    # (#590 b F2): an empty extraction must fail loudly — the replay block
    # skipping silently would leave the W3/S3 replays vacuously green.
    fail "ssv_pat extraction empty — the S3/W3 replay block was skipped"
fi

# OpenChamber state line (issue #154, Tier 3): the verdicts — secured via
# the policy pin, BYPASSED (leftover binaries/settings pin without it),
# advice when OpenChamber is present but unpinned, shadow note when only
# self-installed binaries exist without OpenChamber (0.0.47a F4). Static
# pins below; the verdict matrix itself runs functionally further down.
if live_src "$STATUS_CORE" | grep -q 'secured via policy pin' &&
    live_src "$STATUS_CORE" | grep -q 'BYPASSED' &&
    live_src "$STATUS_CORE" | grep -q "sudo opk openchamber-secure"; then
    pass "status shows the OpenChamber state (secured/bypassed/advice)"
else
    fail "status lost the OpenChamber state line"
fi
# detection reuses the wrapper's semantics: a pin on the kit wrapper itself
# is not a bypass, an empty pin counts as unset; the compare is
# chain-resolved (#974 A7) — the suffix pattern is name-only like the
# bins loop, the bare literal stays the readlink-failure pass arm, and
# only ABSOLUTE values resolve (the #1117 a A2 CWD guard)
if live_src "$STATUS_CORE" | grep -q '_oc_secured=true' &&
    live_src "$STATUS_CORE" | grep -qF '*/opencode-permissions-kit/bin/opencode-as-opencode | /usr/local/bin/opencode) _oc_pin_kit=1 ;;' &&
    live_src "$STATUS_CORE" | grep -qF '*/opencode-permissions-kit/bin/opencode-as-opencode | /usr/local/bin/opencode) _oc_pol_kit=1 ;;'; then
    pass "status pin detection matches the wrapper semantics (chain-resolved, #974 A7)"
else
    fail "status pin detection diverges from the wrapper (#974 A7)"
fi
# home resolution via getent, REQUIRED (0.0.47b W2 heritage; #1047 flip):
# the /home/<user> fallback is GONE — an unresolvable home degrades the
# section into the counted skip row instead of probing a guessed
# directory. The default chain keeps the #211 a F9 depth (set -u
# survives both-unset, cron env — same resolution, one level deeper).
if live_src "$STATUS_CORE" | grep -q 'getent passwd "${DEFAULT_USER:-${USER:-}}"' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv_warn "OpenChamber" "not checked — home of' &&
    ! live_src "$STATUS_CORE" | grep -qF '_oc_home="${_oc_home:-/home/'; then
    pass "openchamber verdicts resolve the home via getent, no fallback (#1047)"
else
    fail "openchamber home resolution drifted (#1047)"
fi
# 0.0.47c C1 heritage, #1047 value flip: EXECUTE the real home-resolution
# lines (the matrix below rewrites them away, so neither getent nor the
# old fallback ever runs there). root's passwd home (/root) differs from
# any fallback on every suite host, so anything that discards getent's
# result fails the first assert; an unresolvable user yields the EMPTY
# home (#1047 — the old "/home/<user>" fallback is gone; empty is what
# the skip row renders, the L1 failure path stays executed).
# Environment-dependent (0.0.46a F2 class): needs getent + root's home
# at /root — true on every Linux host the suite runs on.
OCV_HOME_SRC="$(awk '/^[[:space:]]*_oc_policy=/{_ocv=1} _ocv{ if ($0 ~ /^[[:space:]]*f="\/home/) exit; print }' "$STATUS_CORE" |
    grep '^[[:space:]]*_oc_home=' || true)"
if [ -n "$OCV_HOME_SRC" ]; then
    pass "openchamber home-resolution lines extractable (0.0.47c C1)"
else
    fail "openchamber home-resolution lines not extractable (0.0.47c C1)"
fi
_oc_home_probe() {
    (
        DEFAULT_USER="$1"
        USER=_oc_probe_unused
        eval "$OCV_HOME_SRC"
        printf '%s\n' "$_oc_home"
    )
}
_oc_probe_root="$(_oc_home_probe root)" || true
if [ "$_oc_probe_root" = "/root" ]; then
    pass "openchamber home resolution: getent wins (0.0.47c C1)"
else
    fail "openchamber home resolution discards getent — expected /root, got '$_oc_probe_root' (0.0.47c C1)"
fi
_oc_probe_none="$(_oc_home_probe oc-no-such-user-0.0.47c)" || true
if [ -z "$_oc_probe_none" ]; then
    pass "openchamber home resolution: unresolvable user yields EMPTY — no fallback (#1047)"
else
    fail "openchamber home resolution invented a fallback home — got '$_oc_probe_none' (#1047)"
fi

# --- OpenChamber verdict matrix — functional (0.0.47a F3/F4) ---------------------
# Extract the verdict block, rewrite the absolute paths (policy file, kit
# wrapper, kit bin, default-user home) to fixtures, eval it with a stubbed
# ui_kv under a hermetic PATH, and drive every state — including the
# kit-symlink exemption (F3: wrapper guard semantics) and the
# shadow-binary-without-OpenChamber verdict (F4: BYPASSED only when
# OpenChamber is actually installed).
OCV_ROOT="$WORK/ocv"
OCV_POLICY="$OCV_ROOT/policy.json"
OCV_HOME="$OCV_ROOT/home"
# Kit-tree suffix shape (#968 W10): the census classifies by the
# opencode-permissions-kit/bin/opencode-as-opencode SUFFIX — the
# stand-in must carry it or the kit-symlink exemption never fires.
OCV_WRAPPER="$OCV_ROOT/opencode-permissions-kit/bin/opencode-as-opencode"
OCV_KITBIN="$OCV_ROOT/kit/bin-opencode"
OCV_BINDIR="$OCV_ROOT/bin"
mkdir -p "$OCV_HOME" "$OCV_BINDIR" "$OCV_ROOT/kit" "$(dirname "$OCV_WRAPPER")"
: >"$OCV_WRAPPER"
: >"$OCV_KITBIN"
# Hermetic PATH for the eval below (0.0.48 release blocker, the 0.0.46a
# F2 environment-dependence class): the block probes `command -v
# openchamber`, so the host PATH must never be inherited — the
# maintainer machine runs a real OpenChamber (nvm install) that flipped
# the "without" verdicts and broke `make release` locally while CI
# stayed green. The scratch bin symlinks the block's only externals
# (sed, tail, readlink — getent/cut sit on the rewritten-away _oc_home
# lines); nothing else on PATH is reachable from the eval.
OCV_HBIN="$OCV_ROOT/hermit-bin"
OCV_HMISSING=""
mkdir -p "$OCV_HBIN"
for _ocvh in sed tail readlink; do
    if _ocvt="$(command -v "$_ocvh" 2>/dev/null)"; then
        ln -s "$_ocvt" "$OCV_HBIN/$_ocvh"
    else
        OCV_HMISSING="$_ocvh $OCV_HMISSING"
    fi
done
if [ -z "$OCV_HMISSING" ]; then
    pass "verdict matrix hermetic bin complete (sed/tail/readlink linked)"
else
    fail "verdict matrix hermetic bin incomplete: $OCV_HMISSING"
fi
# Extract from `_oc_policy=` up to (excluding) the `f="/home/...` line that
# follows the block — the block contains col-0 `fi` lines of its inner ifs,
# so a sed range on `^fi$` would stop early.
OCV_BLOCK="$(awk '/^[[:space:]]*_oc_policy=/{_ocv=1} _ocv{ if ($0 ~ /^[[:space:]]*f="\/home/) exit; print }' "$STATUS_CORE" |
    sed -e "s|/etc/openchamber/policy.json|$OCV_POLICY|g" \
        -e "s|/usr/local/bin/opencode|$OCV_KITBIN|g" \
        -e "s|^[[:space:]]*_oc_home=.*|_oc_home=\"$OCV_HOME\"|")"
# (#1012 a A9) the wrapper-literal rewrite arm is gone — the census
# classifies by the kit-tree suffix pattern now; OCV_WRAPPER keeps its
# suffix-shaped scratch name and matches the pattern WITHOUT a rewrite.
if [ -n "$OCV_BLOCK" ]; then
    pass "openchamber verdict block extractable from sh/status-core.sh"
else
    fail "openchamber verdict block not extractable from sh/status-core.sh"
fi
# The rewrite is verified, not trusted (#497 c M4): none of the four
# rewritten forms may survive the hermetic rewrite — a missed literal
# (pattern drift) leaves real host operands in the verdict eval and the
# matrix becomes host-state-dependent. Comment lines are excluded (the
# prose mentions /home/<user>); the block's variable-bound uses
# ($_oc_home/...) are bound to the rewritten assignment and stay inside
# the fixture root by construction. A FOREIGN new path added to the
# block is NOT caught here — recorded residual (#497 c M4): the token
# scan is false-positive-noisy on this block's sed programs and
# variable-bound operands.
_ocv_lit="$(printf '%s\n' "$OCV_BLOCK" | sed 's/^[[:space:]]*//; /^#/d' | tr -d "\"'" |
    grep -F \
        -e '/etc/openchamber/policy.json' \
        -e '/usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode' \
        -e '/usr/local/bin/opencode' \
        -e '/home/' |
    head -n 1)"
if [ -n "$OCV_BLOCK" ] && [ -z "$_ocv_lit" ]; then
    pass "openchamber verdict block hermetically rewritten (no host literal survives) (#497 c M4)"
elif [ -n "$OCV_BLOCK" ]; then
    # extraction-empty already failed named above — only a non-empty
    # block with a surviving literal fails here (#497 d N5)
    fail "openchamber verdict block rewrite sandbox (surviving literal:$_ocv_lit) (#497 c M4, #497 d N5)"
fi
# ocv_run <with|without> — eval the block under the hermetic PATH;
# "with" prepends the fake-openchamber bin, "without" sees no openchamber
# at all — the host's real one included. Prints the ui_kv lines. The
# semantic verdict helpers (issue #158 sweep) are stubbed to the same
# shape — the matrix judges the VERDICT TEXT, not the counting.
ocv_run() {
    (
        PATH="$OCV_HBIN"
        [ "$1" = with ] && PATH="$OCV_BINDIR:$PATH"
        ui_kv() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_ok() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_warn() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_bad() { printf '%s %s\n' "$1" "$2"; }
        eval "$OCV_BLOCK"
    )
}

# 1. clean home, no OpenChamber -> no line at all
out="$(ocv_run without)" || true
if [ -z "$out" ]; then
    pass "verdict matrix: clean state prints no OpenChamber line"
else
    fail "verdict matrix: clean state prints no OpenChamber line (got: $out)"
fi

# 2. F3: a symlink to the kit wrapper is NOT a bypass binary -> still quiet
mkdir -p "$OCV_HOME/.opencode/bin"
ln -s "$OCV_WRAPPER" "$OCV_HOME/.opencode/bin/opencode"
out="$(ocv_run without)" || true
if [ -z "$out" ]; then
    pass "verdict matrix: kit-owned symlink ignored (0.0.47a F3)"
else
    fail "verdict matrix: kit-owned symlink ignored (0.0.47a F3) (got: $out)"
fi

# 3. F4: plain shadow binary, OpenChamber not installed -> shadow note,
#    never the red BYPASSED verdict
rm -f "${OCV_HOME:?}/.opencode/bin/opencode"
echo fake >"$OCV_HOME/.opencode/bin/opencode"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'not installed' &&
    ! printf '%s' "$out" | grep -q 'BYPASSED'; then
    pass "verdict matrix: shadow binary without OpenChamber is not BYPASSED (0.0.47a F4)"
else
    fail "verdict matrix: shadow binary without OpenChamber is not BYPASSED (0.0.47a F4) (got: $out)"
fi

# 4. settings pin (config dir present) -> BYPASSED
mkdir -p "$OCV_HOME/.config/openchamber"
printf '{ "opencodeBinary": "/tmp/evil-opencode" }\n' \
    >"$OCV_HOME/.config/openchamber/settings.json"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'BYPASSED'; then
    pass "verdict matrix: settings pin without policy -> BYPASSED"
else
    fail "verdict matrix: settings pin without policy -> BYPASSED (got: $out)"
fi

# 4a. A7 chain resolution (#974): a settings pin VALUE chained onto the
#     kit wrapper is not a bypass — the chain-resolved compare recognizes
#     the endpoint (a two-link chain discriminates the readlink -f walk
#     from a one-level glance). Arm 3's fake shadow binary is removed
#     first, so the verdict isolates the PIN (no bins, no policy).
rm -f "${OCV_HOME:?}/.opencode/bin/opencode"
mkdir -p "$OCV_ROOT/pinchain/mid" "$OCV_ROOT/pinchain/deep"
ln -s "$OCV_WRAPPER" "$OCV_ROOT/pinchain/deep/wrapper"
ln -s "$OCV_ROOT/pinchain/deep/wrapper" "$OCV_ROOT/pinchain/mid/oc"
ln -s "$OCV_ROOT/pinchain/mid/oc" "$OCV_ROOT/pinchain/entry"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_ROOT/pinchain/entry" \
    >"$OCV_HOME/.config/openchamber/settings.json"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'policy pin missing' &&
    ! printf '%s' "$out" | grep -q 'BYPASSED'; then
    pass "verdict matrix: settings pin chained onto the kit wrapper is not a bypass (#974 A7)"
else
    fail "verdict matrix: chained settings pin must not read as a bypass (#974 A7) (got: $out)"
fi

# 4b. not over-recognized: a chain ending at a FOREIGN binary stays a bypass
: >"$OCV_ROOT/evil-bin"
ln -sf "$OCV_ROOT/evil-bin" "$OCV_ROOT/pinchain/mid/evil"
ln -sf "$OCV_ROOT/pinchain/mid/evil" "$OCV_ROOT/pinchain/entry-evil"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_ROOT/pinchain/entry-evil" \
    >"$OCV_HOME/.config/openchamber/settings.json"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'BYPASSED'; then
    pass "verdict matrix: a chain ending outside the kit stays a bypass (#974 A7)"
else
    fail "verdict matrix: foreign chain must stay BYPASSED (#974 A7) (got: $out)"
fi

# 5. policy pins the kit bin -> secured, leftovers noted as inert
printf '{ "opencodeBinary": "%s" }\n' "$OCV_KITBIN" >"$OCV_POLICY"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'secured via policy pin' &&
    printf '%s' "$out" | grep -q 'leftover bypass files present'; then
    pass "verdict matrix: policy secures, leftovers called inert"
else
    fail "verdict matrix: policy secures, leftovers called inert (got: $out)"
fi

# 5a. A7 chain resolution (#974): the policy pin VALUE chained onto the
#     wrapper secures like the literal — leftovers (the 4b foreign-chain
#     settings pin) stay inert
printf '{ "opencodeBinary": "%s" }\n' "$OCV_ROOT/pinchain/entry" >"$OCV_POLICY"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'secured via policy pin'; then
    pass "verdict matrix: policy pin chained onto the kit wrapper secures (#974 A7)"
else
    fail "verdict matrix: chained policy pin must secure (#974 A7) (got: $out)"
fi

# 5b. readlink-failure fallback legs (A7 literal pass arm, #1117 a B1):
#     the pin value is the bare kit-bin literal while its library dir is
#     WIPED — readlink -f fails, the raw value falls through to the
#     literal arm: policy secures, settings counts as unset (advice).
#     Destroys the kit fixture dir: arms 6+ never reference it.
rm -rf "${OCV_ROOT:?}/kit"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_KITBIN" >"$OCV_POLICY"
rm -f "${OCV_HOME:?}/.config/openchamber/settings.json"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'secured via policy pin'; then
    pass "verdict matrix: wiped library, literal pin value -> secured via the fallback arm (#1117 a B1)"
else
    fail "verdict matrix: the policy fallback leg must secure the literal pin (got: $out)"
fi
rm -f "${OCV_POLICY:?}"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_KITBIN" \
    >"$OCV_HOME/.config/openchamber/settings.json"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'policy pin missing' &&
    ! printf '%s' "$out" | grep -q 'BYPASSED'; then
    pass "verdict matrix: wiped library, literal settings pin -> not a bypass via the fallback arm (#1117 a B1)"
else
    fail "verdict matrix: the settings fallback leg must clear the literal pin (got: $out)"
fi
# arm 6 runs under a policy again — restored with the literal value (the
# wiped kit dir keeps it secured through the fallback arm)
rm -f "${OCV_HOME:?}/.config/openchamber/settings.json"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_KITBIN" >"$OCV_POLICY"

# 5c. guard discrimination (#1117 b-M1): a RELATIVE pin value under a
#     hostile CWD — the drive runs FROM a scratch dir whose bin/oc
#     resolves onto the kit-tree wrapper. With the `/*)` guard the
#     relative value never resolves (the settings arm keeps the pin as
#     a leftover, the policy arm stays unsecured — the deterministic
#     pre-#974 verdicts); deleting the guard makes readlink -f resolve
#     it kit-shaped from this cwd and the verdict flips — the arm reds.
#     Exercises both status-core guards (the OCV block carries policy
#     AND settings).
mkdir -p "$OCV_ROOT/hostile/bin"
ln -s "$OCV_ROOT/pinchain/deep/wrapper" "$OCV_ROOT/hostile/bin/oc"
ocv_run_from() { # <cwd> — ocv_run with the eval cwd relocated
    (
        cd "$1" || exit 1
        PATH="$OCV_HBIN"
        export PATH
        ui_kv() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_ok() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_warn() { printf '%s %s\n' "$1" "$2"; }
        ui_kv_bad() { printf '%s %s\n' "$1" "$2"; }
        eval "$OCV_BLOCK"
    )
}
printf '{ "opencodeBinary": "bin/oc" }\n' \
    >"$OCV_HOME/.config/openchamber/settings.json"
out="$(ocv_run_from "$OCV_ROOT/hostile")" || true
if printf '%s' "$out" | grep -q 'leftover bypass files present'; then
    pass "verdict matrix: relative settings pin stays a leftover under a hostile cwd (guard on, #1117 b-M1)"
else
    fail "verdict matrix: the settings /*) guard must keep the relative value unresolved (got: $out)"
fi
rm -f "${OCV_HOME:?}/.config/openchamber/settings.json"
printf '{ "opencodeBinary": "bin/oc" }\n' >"$OCV_POLICY"
out="$(ocv_run_from "$OCV_ROOT/hostile")" || true
if printf '%s' "$out" | grep -q 'policy pin missing'; then
    pass "verdict matrix: relative policy value stays unsecured under a hostile cwd (guard on, #1117 b-M1)"
else
    fail "verdict matrix: the policy /*) guard must keep the relative value unresolved (got: $out)"
fi
rm -f "${OCV_POLICY:?}"
printf '{ "opencodeBinary": "%s" }\n' "$OCV_KITBIN" >"$OCV_POLICY"

# 6. F3 under policy: only the kit symlink remains (plain binary and
#    settings pin removed) -> secured without a leftover note
rm -f "${OCV_HOME:?}/.opencode/bin/opencode" "${OCV_HOME:?}/.config/openchamber/settings.json"
ln -s "$OCV_WRAPPER" "$OCV_HOME/.opencode/bin/opencode"
out="$(ocv_run without)" || true
if printf '%s' "$out" | grep -q 'secured via policy pin' &&
    ! printf '%s' "$out" | grep -q 'leftover'; then
    pass "verdict matrix: kit symlink under policy is not a leftover (0.0.47a F3)"
else
    fail "verdict matrix: kit symlink under policy is not a leftover (0.0.47a F3) (got: $out)"
fi

# 7. advice state via the command marker (no files, fake openchamber on PATH)
rm -f "${OCV_HOME:?}/.opencode/bin/opencode" "${OCV_POLICY:?}" \
    "${OCV_HOME:?}/.config/openchamber/settings.json"
printf '#!/bin/sh\n' >"$OCV_BINDIR/openchamber"
chmod +x "$OCV_BINDIR/openchamber"
out="$(ocv_run with)" || true
if printf '%s' "$out" | grep -q 'policy pin missing'; then
    pass "verdict matrix: command marker alone -> advice line"
else
    fail "verdict matrix: command marker alone -> advice line (got: $out)"
fi

# 8. a host openchamber on the CALLER's PATH must not leak into the matrix
#    (the 0.0.48 release blocker: a real openchamber — nvm-installed on
#    the maintainer host, absent on CI — flipped cases 1-3 red only on
#    `make release` runs from that machine). The poisoned prefix is the
#    old bug's exact channel: ocv_run used to inherit the host PATH on
#    "without" runs; under the hermetic PATH the prefix dies with it.
rm -rf "${OCV_HOME:?}/.config" "${OCV_HOME:?}/.opencode"
out="$(PATH="$OCV_BINDIR:$PATH" ocv_run without)" || true
if [ -z "$out" ]; then
    pass "verdict matrix ignores a host openchamber on PATH (0.0.48 leak)"
else
    fail "verdict matrix leaks the host PATH into the verdicts (got: $out)"
fi

# (#282) capture-guard pin, representative for the guarded capture
# family (run_kit / ocv_run / run_summary / probe and export
# captures): a probe regression (non-zero exit) must NEVER abort this
# set -e suite mid-run -- the guard records the rc, the neighboring
# assert fails as a tally line, everything after still runs. Executed
# with a planted failing block through the family's own helper; the
# bare (unguarded) form aborts at the assignment -- the failure path
# this pin executes and observes (#260's sibling zero-path pin shape).
_282_saved_block=$OCV_BLOCK
OCV_BLOCK='exit 3'
_c282=0
_p282="$(ocv_run without)" || _c282=$?
if [ "$_c282" = 3 ]; then
    pass "#282: guarded capture records the probe rc (3), no set -e abort"
else
    fail "#282: guard must record the probe rc (got ${_c282:-unset}) instead of aborting"
fi
if [ -z "$_p282" ]; then
    pass "#282: failed probe leaves the captured output empty for the assert"
else
    fail "#282: failed probe output leaked into the capture: '$_p282'"
fi
OCV_BLOCK=$_282_saved_block

# --- xdg-open fallback row: chain resolution (#974 sibling) ----------------------
# The row block is extracted by span (from _st_xdg_unneeded=0 through the
# row cascade's fi), the /usr/local/bin/xdg-open literal rewritten to a
# scratch link, LIBDIR pointed at a scratch kit tree (the OC_BLOCK
# technique; rewrite verified hermetic, hermetic readlink PATH). A
# chained kit shim renders the "deployed" row — the pre-#974 code
# mislabeled it "not needed — real xdg-open present"; a foreign chain
# still falls to the real-xdg arm; the one-level deployed shape keeps
# its row; the dangling leg keeps its "broken" verdict.
_stx_w="$WORK/stxdg"
_stx_link="$_stx_w/xdg-open"
_stx_tgt="$_stx_w/kit/bin/xdg-open"
_stx_src="$(awk '/^            _st_xdg_unneeded=0$/{f=1} f{print}
    f&&/deploys the shim when no real xdg-open exists/{g=1} g&&/^            fi$/{exit}' "$STATUS_CORE")"
[ -n "$_stx_src" ] || fail "xdg row block extractable by span (#974 sibling)"
_stx_rw="$(printf '%s\n' "$_stx_src" | sed "s|/usr/local/bin/xdg-open|$_stx_link|g")"
_stx_lit="$(printf '%s\n' "$_stx_rw" | grep -F '/usr/local/bin/xdg-open' | head -n 1)"
if [ -n "$_stx_rw" ] && [ -z "$_stx_lit" ]; then
    : # rewrite hermetic — a FOREIGN new literal added to the block is
    # neither rewritten nor asserted here (the #497 c M4 residual,
    # recorded at the OCV harness)
else
    fail "xdg row rewrite sandbox (surviving literal:$_stx_lit)"
fi
_stx_bin="$_stx_w/bin"
mkdir -p "$_stx_bin" "$_stx_w/kit/bin" "$_stx_w/mid" "$_stx_w/foreign"
_stx_missing=""
_stx_tp="$(command -v readlink 2>/dev/null)"
if [ -n "$_stx_tp" ]; then
    ln -s "$_stx_tp" "$_stx_bin/readlink"
else
    _stx_missing="$_stx_missing readlink"
fi
[ -z "$_stx_missing" ] || fail "xdg row drive hermetic bin incomplete:$_stx_missing"
: >"$_stx_tgt"
chmod 755 "$_stx_tgt"
: >"$_stx_w/foreign/xdg-open"
chmod 755 "$_stx_w/foreign/xdg-open"
_stx_run() {
    (
        PATH="$_stx_bin"
        export PATH
        LIBDIR="$_stx_w/kit"
        ADV_VER=""
        ui_kv_ok() { printf 'OK %s\n' "$2"; }
        ui_kv_bad() { printf 'BAD %s\n' "$2"; }
        ui_detail() { :; }
        xdg_open_real_exists() { return 1; }
        eval "$_stx_rw"
    ) 2>&1
}
# one-level deployed shape: "deployed" (pre-#974 verdict preserved)
ln -s "$_stx_tgt" "$_stx_link"
_stx_out="$(_stx_run)" || true
if printf '%s' "$_stx_out" | grep -qF 'deployed (kit shim at'; then
    pass "xdg row: the deployed one-level kit shim renders deployed (pre-#974 shape)"
else
    fail "xdg row one-level arm broken (out=$_stx_out)"
fi
# chained kit shim: "deployed" — never the mislabeled real-xdg row (#974)
rm -f "${_stx_link:?}"
ln -s "$_stx_tgt" "$_stx_w/mid/shim"
ln -s "$_stx_w/mid/shim" "$_stx_link"
_stx_out="$(_stx_run)" || true
if printf '%s' "$_stx_out" | grep -qF 'deployed (kit shim at' &&
    ! printf '%s' "$_stx_out" | grep -qF 'not needed — real xdg-open present'; then
    pass "xdg row: a chained kit shim renders deployed (#974 sibling)"
else
    fail "xdg row must recognize the chained kit shim (out=$_stx_out)"
fi
# dangling target: "broken" (the readlink-failure pass arm keeps the leg)
chmod 000 "$_stx_tgt"
_stx_out="$(_stx_run)" || true
if printf '%s' "$_stx_out" | grep -qF 'broken — shim symlink dangles'; then
    pass "xdg row: the dangling leg keeps its broken verdict (#974 sibling)"
else
    fail "xdg row dangling arm broken (out=$_stx_out)"
fi
chmod 755 "$_stx_tgt"
# foreign chain: falls to the real-xdg arm (not over-recognized)
rm -f "${_stx_link:?}"
ln -sf "$_stx_w/foreign/xdg-open" "$_stx_w/mid/shim"
ln -s "$_stx_w/mid/shim" "$_stx_link"
_stx_out="$(_stx_run)" || true
if printf '%s' "$_stx_out" | grep -qF 'not needed — real xdg-open present'; then
    pass "xdg row: a foreign chain still falls to the real-xdg arm (#974 sibling)"
else
    fail "xdg row must not claim a foreign chain (out=$_stx_out)"
fi
# wiped library (readlink -f FAILURE leg, #1117 a B1): the link is the
# deployed ONE-LEVEL shape surviving the wipe — the bytes arm fires and
# renders "broken" (the target is gone with the library). Destroys the
# kit fixture: LAST arm of this drive.
rm -f "${_stx_link:?}"
ln -s "$_stx_tgt" "$_stx_link"
rm -rf "${_stx_w:?}/kit"
_stx_out="$(_stx_run)" || true
if printf '%s' "$_stx_out" | grep -qF 'broken — shim symlink dangles'; then
    pass "xdg row: wiped library keeps the broken verdict via the bytes arm (#1117 a B1)"
else
    fail "xdg row wiped-base arm broken (out=$_stx_out)"
fi

# --- issue #158: verdict summary, --short, .git/config wording --------------------
# Static pins first (wording + sweep invariants), then the extracted
# summary block driven through every verdict/exit-code combination.

# .git/config wording: "protected"/"access allowed" instead of ON/OFF;
# OFF deliberately NEUTRAL (a conscious config choice is a hint, not a
# warning — maintainer decision on the ticket).
if grep -qF 'ui_kv_ok ".git/config" "protected (soft-only — agent tools blocked)"' "$STATUS_CORE" &&
    grep -qF 'ui_kv ".git/config" "access allowed (agent tools may edit git config)"' "$STATUS_CORE" &&
    ! grep -qF '"ON (soft-only' "$STATUS" "$STATUS_CORE" &&
    ! grep -qF 'ui_kv ".git/config" "OFF"' "$STATUS" "$STATUS_CORE"; then
    pass ".git/config row reads protected / access allowed (issue #158)"
else
    fail ".git/config row wording regressed to ON/OFF"
fi

# Sweep invariant: status.sh carries NO raw color-argument ui_kv rows
# anymore — every verdict row goes through the semantic helpers, so the
# summary cannot miss one (class sweep of the 62 sites, 0.0.46a F2 style).
if ! grep -qE '"\$UI_(GREEN|YELLOW|RED)"' "$STATUS" "$STATUS_CORE" &&
    live_src "$STATUS_CORE" | grep -q 'ui_kv_ok ' && live_src "$STATUS_CORE" | grep -q 'ui_kv_bad '; then
    pass "status.sh: all colored rows use semantic helpers (countable)"
else
    fail "status.sh: raw colored ui_kv row survived the sweep"
fi
# (GIT_CHECK_SH is defined with the pinned sources at the top — the
# #713 guard reads it there; #804 a A1.)
if ! grep -qE 'ui_kv .*"\$UI_(GREEN|YELLOW|RED)"' "$GIT_CHECK_SH"; then
    pass "git-check.sh: Core row uses semantic helpers too"
else
    fail "git-check.sh still colors rows via raw ui_kv (uncounted)"
fi

# Severity tallies only see MAIN-shell rows: the three scanning loops
# feed from temp files via redirect, never from a `cmd | while` pipe
# (counter bumps inside a pipe subshell die there). Shape pins per site.
if live_src "$STATUS_CORE" | grep -qF 'done <"$_st_share_list"' &&
    live_src "$STATUS_CORE" | grep -qF 'done <"$_st_hosts_list"' &&
    live_src "$STATUS_CORE" | grep -qF '_st_dbdump_gap "$DEFAULT_USER" <"$_st_gap_roots"'; then
    pass "scan loops run in the main shell (redirect, not pipe)"
else
    fail "a scan loop prints its findings from a pipe subshell again"
fi

# One-line mode must be exactly one line: no raw echo/printf leaks past
# UI_SILENT (the hosts-scan add-lines and the leak-scan hit list are the
# two raw-print sites; both are guarded/converted).
if live_src "$STATUS_CORE" | grep -qF 'ui_detail "add: opk ddev-hosts-add' &&
    ! grep -qF 'echo "     add' "$STATUS" "$STATUS_CORE"; then
    pass "--short: raw-print sites converted/guarded (one-line discipline)"
else
    fail "a raw print site can leak past UI_SILENT"
fi

# Checkout-first lib resolution (0.0.46a F4 pattern): a checkout run must
# source ITS OWN ui.sh/git-check.sh — a deployed pre-#158 copy would drop
# every ui_kv_ok/ui_kv_bad row (command not found) and the verdict. The
# resolvers ride ST_CALL_DIR (#405): the caller dir for real script runs
# (checkout-first, unchanged) with stdin runs pinned to the deployed lib;
# resolved through readlink since #434 (a symlinked entry keeps the
# checkout-first lookup).
if live_src "$STATUS" | grep -qF 'UI_LIB="$ST_CALL_DIR/../sh/ui.sh"' &&
    live_src "$STATUS" | grep -qF 'GIT_CHECK_LIB="$ST_CALL_DIR/../sh/git-check.sh"' &&
    live_src "$STATUS" | grep -qF 'ST_CALL_DIR="$(dirname "$(readlink -f "$0" 2>/dev/null || printf '"'"'%s'"'"' "$0")")"'; then
    pass "status.sh resolves ui.sh/git-check.sh checkout-first"
else
    fail "status.sh resolves ui.sh/git-check.sh deployed-first (pre-#158 skew)"
fi
# Order pinned (#998): checkout-first is a textual order — each
# checkout assignment must precede its LIBDIR fallback (swapped, the
# resolver would prefer the deployed lib while the literals above stay
# green). Missing anchor fails loud.
_st_uick_ln=$(live_src "$STATUS" |
    grep -nF 'UI_LIB="$ST_CALL_DIR/../sh/ui.sh"' | head -1 | cut -d: -f1) || true
_st_uifb_ln=$(live_src "$STATUS" |
    grep -nF '[ -f "$UI_LIB" ] && [ -r "$UI_LIB" ] || UI_LIB=' | head -1 | cut -d: -f1) || true
_st_gcck_ln=$(live_src "$STATUS" |
    grep -nF 'GIT_CHECK_LIB="$ST_CALL_DIR/../sh/git-check.sh"' | head -1 | cut -d: -f1) || true
_st_gcfb_ln=$(live_src "$STATUS" |
    grep -nF 'GIT_CHECK_LIB="$LIBDIR/sh/git-check.sh"' | head -1 | cut -d: -f1) || true
if [ -n "$_st_uick_ln" ] && [ -n "$_st_uifb_ln" ] && [ -n "$_st_gcck_ln" ] && [ -n "$_st_gcfb_ln" ] &&
    [ "$_st_uick_ln" -lt "$_st_uifb_ln" ] && [ "$_st_gcck_ln" -lt "$_st_gcfb_ln" ]; then
    pass "status.sh resolver prefers checkout for ui.sh/git-check.sh""\
 (order: ui $_st_uick_ln < $_st_uifb_ln, git-check $_st_gcck_ln < $_st_gcfb_ln)"
else
    fail "status.sh checkout-first order violated (ui: ${_st_uick_ln:-missing}""\
/${_st_uifb_ln:-missing}, git-check: ${_st_gcck_ln:-missing}/${_st_gcfb_ln:-missing})"
fi

# usage error: unknown flag -> exit 64 + usage line, before any probing
# (deterministic on every host, installed or not). rc=0 sentinel + `|| u_rc=$?`
# — the test script runs under set -e and a bare failing capture would
# abort the whole suite here.
u_rc=0
u_out=$(sh "$STATUS" --bogus 2>&1) || u_rc=$?
if [ "$u_rc" = "64" ] && printf '%s' "$u_out" | grep -q 'usage:'; then
    pass "unknown flag: usage error, exit 64"
else
    fail "unknown flag must exit 64 with a usage line (rc=$u_rc out=$u_out)"
fi

# Summary block, functional: extract from the snapshot lines to the final
# exit and drive every verdict/exit-code combination (0.0.45d W3-style
# behavioral replay; the extraction rewrites nothing).
SUMMARY_BLOCK="$(sed -n '/^_st_alerts=/,/^exit "\$_st_rc"$/p' "$STATUS")"
if [ -n "$SUMMARY_BLOCK" ] && printf '%s\n' "$SUMMARY_BLOCK" | grep -q '^exit "\$_st_rc"$'; then
    pass "summary block extractable from status.sh"
else
    fail "summary block not extractable (anchor drift?)"
fi
if [ -n "$SUMMARY_BLOCK" ]; then
    # run_summary <bad> <warn> <ok> <short true|false> — prints the block
    # output plus its exit code. ui_section records itself so the pin can
    # prove --short suppresses the section header. The `|| _rs_rc=$?`
    # capture keeps the suite's set -e alive through the verdict exits.
    # 0.0.48b W4: the harness presets UI_SILENT exactly the way the arg
    # parser does (1 iff --short) — without that, the mute→restore
    # interplay was never simulated and deleting the block's
    # UI_SILENT=0 restore kept every pin green while real --short went
    # fully silent.
    run_summary() {
        _rs_rc=0
        _rs_out=$(
            (
                set -u
                set +e
                . "$UI_LIB"
                UI_ROWS_BAD=$1
                UI_ROWS_WARN=$2
                UI_ROWS_OK=$3
                STATUS_SHORT=$4
                if [ "$STATUS_SHORT" = true ]; then UI_SILENT=1; else UI_SILENT=0; fi
                ui_section() { printf 'SECTION:%s\n' "$1"; }
                eval "$SUMMARY_BLOCK"
            ) 2>&1
        ) || _rs_rc=$?
        printf '%s\nrc=%s\n' "$_rs_out" "$_rs_rc"
    }
    _sum=$(run_summary 1 2 5 false) || true
    if printf '%s' "$_sum" | grep -q '1 alert(s), 2 warning(s)' &&
        printf '%s' "$_sum" | grep -q 'see the sections above' &&
        printf '%s' "$_sum" | grep -q 'SECTION:Summary' &&
        printf '%s' "$_sum" | grep -q 'rc=1'; then
        pass "verdict: alerts+warnings rendered, exit 1, full mode"
    else
        fail "verdict alert case broken (got: $_sum)"
    fi
    # counts snapshot BEFORE the verdict row: the alert row itself bumps
    # UI_ROWS_BAD — a snapshot after it would print 2 alert(s)
    _sum=$(run_summary 1 2 5 false) || true
    if ! printf '%s' "$_sum" | grep -q '2 alert(s)'; then
        pass "verdict row excluded from its own tally (snapshot first)"
    else
        fail "verdict row counts itself (snapshot sits too late)"
    fi
    _sum=$(run_summary 0 1 5 false) || true
    if printf '%s' "$_sum" | grep -q '1 warning(s)' &&
        printf '%s' "$_sum" | grep -q 'rc=2'; then
        pass "verdict: warnings only, exit 2"
    else
        fail "verdict warning case broken (got: $_sum)"
    fi
    _sum=$(run_summary 0 0 7 false) || true
    if printf '%s' "$_sum" | grep -q 'All green' &&
        printf '%s' "$_sum" | grep -q '7 checks passed' &&
        printf '%s' "$_sum" | grep -q 'rc=0'; then
        pass "verdict: all green with the pass count, exit 0"
    else
        fail "verdict green case broken (got: $_sum)"
    fi
    _sum=$(run_summary 1 2 5 true) || true
    if printf '%s' "$_sum" | grep -q "run 'opk status' for the full report" &&
        ! printf '%s' "$_sum" | grep -q 'SECTION:Summary' &&
        printf '%s' "$_sum" | grep -q 'rc=1'; then
        pass "verdict --short: one line, no section header, exit 1"
    else
        fail "verdict --short case broken (got: $_sum)"
    fi
fi

# not-installed + --short: one line, exit 1 (machine mode reports the
# loudest not-green state; full mode keeps exit 0 — pin below stays).
if ! id opencode >/dev/null 2>&1; then
    ni_rc=0
    ni_out=$(sh "$STATUS" --short 2>&1) || ni_rc=$?
    if [ "$ni_rc" = "1" ] && printf '%s' "$ni_out" | grep -q 'not installed — hardening NOT active' &&
        [ "$(printf '%s\n' "$ni_out" | grep -c .)" = "1" ]; then
        pass "not-installed + --short: exactly one line, exit 1"
    else
        fail "not-installed + --short broken (rc=$ni_rc out=$ni_out)"
    fi
else
    echo "  info   opencode user exists on this host — skipping not-installed --short check"
fi
# wording pin for the same path (runs everywhere)
if grep -qF 'not installed — hardening NOT active (run' "$STATUS"; then
    pass "not-installed --short line wording pinned"
else
    fail "not-installed --short line wording drifted"
fi

# --- 0.0.48b W2: mktemp failure is LOUD — never a /dev/null fallback ------
# Behavioral failure-path pins (L1): each scan site's mktemp block is
# extracted verbatim and run with a FAILING mktemp — the skip warning
# must fire (a warn row counts, so the summary reflects the dead scan),
# the scan itself must NOT run, and nothing may be rm'd (the wave's
# /dev/null fallback silently killed the tally and its cleanup rm -f'd
# the device node when root ran it). A control run with a working mktemp
# proves the harness exercises the real block (find flows, cleanup runs).
W2_BLOCK_SHARE="$(sed -n '/_st_share_list=\$(mktemp)/,/^ *rm -f "\$_st_share_list" || true$/p' "$STATUS_CORE")"
W2_BLOCK_HOSTS="$(sed -n '/_st_hosts_list=\$(mktemp)/,/^ *rm -f "\$_st_hosts_list" || true$/p' "$STATUS_CORE")"
W2_BLOCK_GAP="$(sed -n '/_st_gap_roots=\$(mktemp)/,/^ *fi$/p' "$STATUS_CORE")"
if [ -n "$W2_BLOCK_SHARE" ] && [ -n "$W2_BLOCK_HOSTS" ] && [ -n "$W2_BLOCK_GAP" ]; then
    pass "W2 scan blocks extractable from status.sh"
else
    fail "W2 scan blocks not extractable (anchor drift?)"
fi
# #873: the control arm below runs the REAL _st_ddev_scan — it resolves
# through the suite's top-level `. "$STATUS_CORE"` sourcing. If that
# sourcing ever moves or goes, the block's scan call would die rc 127
# stderr-only, the loop would zero-iterate, and the control assert could
# green on the rm marker alone — the #873 vacuity shape. Fail loud here
# instead of silently changing what the control arm exercises.
if command -v _st_ddev_scan >/dev/null 2>&1; then
    pass "W2 harness: the real scan helper is defined (top-level status-core source intact)"
else
    fail "W2 harness: _st_ddev_scan undefined — control arm would be cleanup-marker-only (#873)"
fi

# w2_run <block> <mktemp-works true|false> [flow] — runs an extracted scan block
# in the loop context the real script provides (`continue` is legal
# there), with the scan helpers stubbed to markers. The suite runs under
# set -e: callers capture with `|| true`. The third argument `flow` is
# the control arm's mode (#873): ddev_reshare_needed reports a hit, so
# the report loop renders, and a flow-mode tail inspects the scan's list
# file directly — the find marker's ride into the list is pinned
# structurally, not via the rendered rows (the render-strip wave re-keyed
# the rows to derived forms; #874 a A4). The scan itself is the REAL
# _st_ddev_scan (the suite's top-level status-core source defines it);
# the guard row below fails loud if that definition ever goes away.
w2_run() {
    (
        # Controlled PATH (tests/AGENTS.md, "Test sandbox (unit
        # suites)", the controlled-PATH rule; #870 b T-2): the
        # eval'd block's exercised external is tr (the A6 render strip
        # compute) — a scratch bin with a symlink pins it. The block's
        # other externals are stubbed or unreached on the exercised
        # arms (the control arm's pre-existing _st_ddev_scan
        # not-found shape is recorded, #870 c R3).
        _w2_bin="$(command mktemp -d)"
        ln -s "$(command -v tr)" "$_w2_bin/tr"
        PATH="$_w2_bin:$PATH"
        export PATH
        # the subshell trap owns _w2_dir and the bin on every path:
        # abort and signal included (#283; the pre-wave end-of-body
        # cleanup ran on the normal path only). command rm because rm()
        # is stubbed below at fire time.
        trap 'command rm -rf "${_w2_dir:-}" "${_w2_bin:-}"' EXIT INT TERM
        if [ "$2" = true ]; then
            _w2_dir=$(command mktemp -d)
            mktemp() { printf '%s/list\n' "$_w2_dir"; }
        else
            mktemp() { return 1; }
        fi
        find() { echo "FIND-CALLED"; }
        rm() { echo "RM-CALLED $*"; }
        grep() { echo "GREP-CALLED"; }
        ui_kv_warn() { echo "WARN|$1|$2"; }
        if [ "$3" = flow ]; then
            # flow mode (#873): a hit sends the list's row through the
            # report loop, so the report rows render into the capture.
            # dirname is stubbed so the loop body never resolves a host
            # PATH external.
            ddev_reshare_needed() { return 0; }
            dirname() { echo "DIRNAME-CALLED"; }
            ui_detail() { echo "DETAIL|$1"; }
        else
            ui_detail() { :; }
            ddev_reshare_needed() { return 1; }
        fi
        ddev_hosts_missing() { echo ""; }
        _st_dbdump_gap() { echo "GAP-CALLED"; }
        OPENCODE_USER=opencode
        LIBDIR=/usr/local/lib/opencode-permissions-kit
        PROJECTS_CONF=/nonexistent-w2-projects.conf
        DEFAULT_USER=w2user
        while IFS= read -r _st_root; do
            eval "$1"
        done <<EOF
/home/some-user-max-mustermann/w2-proj
EOF
        # #874 a A4: the find marker's ride is pinned STRUCTURALLY — the
        # scan's list file is inspected directly, because the rendered
        # rows carry derived forms, not raw list text (the render-strip
        # wave re-keyed them). command grep because grep() is stubbed
        # above; the marker in the list plus the report rows in the
        # capture pin scan→list→report→cleanup without coupling to the
        # rows' rendered bytes.
        if [ "$3" = flow ] && [ -f "${_w2_dir:-}/list" ]; then
            command grep -qF 'FIND-CALLED' "${_w2_dir:?}/list" &&
                echo "LIST-CARRIED-FIND-MARKER"
        fi
        # no inline tail rm: the subshell trap above owns _w2_dir on
        # every path now (normal, abort, signal — #287 a Q6 removed the
        # redundant double cleanup)
    )
}

if [ -n "$W2_BLOCK_SHARE" ]; then
    _w2out=$(w2_run "$W2_BLOCK_SHARE" false || true)
    if printf '%s' "$_w2out" | grep -q '^WARN|ddev share|scan skipped for /home/some-user-max-mustermann/w2-proj' &&
        ! printf '%s' "$_w2out" | grep -q 'FIND-CALLED' &&
        ! printf '%s' "$_w2out" | grep -q 'RM-CALLED'; then
        pass "W2 share scan: mktemp failure warns loudly, no find, no rm"
    else
        fail "W2 share scan: mktemp failure must warn and skip (got: $_w2out)"
    fi
    _w2out=$(w2_run "$W2_BLOCK_SHARE" true flow || true)
    if ! printf '%s' "$_w2out" | grep -q 'scan skipped' &&
        printf '%s' "$_w2out" | grep -q '^WARN|ddev share|DIRNAME-CALLED/.ddev: group-write missing' &&
        printf '%s' "$_w2out" | grep -qF 'opk ensure-shared' &&
        printf '%s' "$_w2out" | grep -q 'LIST-CARRIED-FIND-MARKER' &&
        printf '%s' "$_w2out" | grep -q 'RM-CALLED'; then
        pass "W2 share scan: working mktemp flows scan→report→cleanup (control)"
    else
        fail "W2 share scan control broken (got: $_w2out)"
    fi
fi
if [ -n "$W2_BLOCK_HOSTS" ]; then
    _w2out=$(w2_run "$W2_BLOCK_HOSTS" false || true)
    if printf '%s' "$_w2out" | grep -q '^WARN|hosts (win)|scan skipped for /home/some-user-max-mustermann/w2-proj' &&
        ! printf '%s' "$_w2out" | grep -q 'FIND-CALLED' &&
        ! printf '%s' "$_w2out" | grep -q 'RM-CALLED'; then
        pass "W2 hosts scan: mktemp failure warns loudly, no find, no rm"
    else
        fail "W2 hosts scan: mktemp failure must warn and skip (got: $_w2out)"
    fi
fi
if [ -n "$W2_BLOCK_GAP" ]; then
    _w2out=$(w2_run "$W2_BLOCK_GAP" false || true)
    if printf '%s' "$_w2out" | grep -q '^WARN|db dumps|gap scan skipped' &&
        ! printf '%s' "$_w2out" | grep -q 'GAP-CALLED' &&
        ! printf '%s' "$_w2out" | grep -q 'RM-CALLED'; then
        pass "W2 dbdump gap: mktemp failure warns loudly, scan skipped"
    else
        fail "W2 dbdump gap: mktemp failure must warn and skip (got: $_w2out)"
    fi
fi
# class sweep (L2, widened per issue #168): no mktemp whose failure falls
# back to a FIXED PATH survives in any shipped script — pattern-based, not
# var-name-based (the pre-#168 sweep knew only the three 0.0.48b W2 names
# in status.sh; a fresh name anywhere else sailed past it). Shapes covered
# (single-line, the historical W2 form):
#   (a) assignment fallback: X=$(mktemp ...) || X=/dev/null — any
#       /dev/null, /tmp, /var/tmp literal, quoted or not ([^/]? eats one
#       leading quote); an optional prefix (sudo mktemp) is allowed
#   (b) fallback inside the substitution: X=$(mktemp ... || echo /dev/null),
#       with 2>/dev/null muffling before the || included
# Sanctioned fallbacks do not match (|| return 1 / || exit 1, || X="",
# warn-only || { ... } braces). A brace that ASSIGNS a fixed path
# (X=$(mktemp) || { X=/dev/null; }) DOES match shape (a) — by design:
# that is the dangerous form (#202 a W2).
# Deliberately NOT swept (scope decision, #168): a bare 2>/dev/null
# swallowing into a fixed file with no || fallback (stderr redirects are
# ubiquitous in sanctioned code; a line-blind grep false-positives) and
# multi-line fallbacks (grep is line-scoped). Class history (0.0.48b W2):
# the /dev/null fallback silently killed the tally and its cleanup rm -f'd
# the device node when root ran it.
# (#805) The sweep's operand is a DIRECTORY, so grep rc carries scan-
# error information the old `|| true` discarded: rc 2 — the tree
# missing, or an entry unreadable/vanished mid-walk — fell into the
# empty-hits pass arm over whatever bytes remained (a false-green ROW:
# coverage loss, not a green suite — the total-tree vanish already
# trips the four pinned-source guards above). Mapped now like the #713
# single-file pins, hit-sweep semantics inverted: rc 0 = a hit = fail,
# rc 1 = clean = pass, rc 2+ = scan error = fail loud. A subtree
# absent BEFORE the walk is invisible to grep (clean rc 1 over
# narrowed bytes) — that shape is the manifest freshness pin's arm in
# test-fetch-integrity.sh (gen-sums aborts on a missing listed file),
# not this sweep's.
W2_FIXPATH_A='\$\(([^)|]*[[:space:]])?mktemp[^)]*\)[^|]*\|\|[^|]*=[[:space:]]*[^/]?/(dev/null|tmp|var/tmp)'
W2_FIXPATH_B='\$\(([^)|]*[[:space:]])?mktemp[^|)]*\|\|[^)]*echo[[:space:]]+[^/]?/(dev/null|tmp|var/tmp)'
_w2_fall_rc=0
_w2_fall_hits="$(grep -rnE "$W2_FIXPATH_A|$W2_FIXPATH_B" "$SCRIPT_DIR/../../files")" || _w2_fall_rc=$?
case "$_w2_fall_rc" in
    0) fail "W2 class sweep: mktemp fixed-path fallback survived (got: $_w2_fall_hits)" ;;
    1) pass "W2 class sweep: no mktemp fixed-path fallback in any shipped script (#168)" ;;
    *) fail "W2 class sweep: grep rc $_w2_fall_rc — files/ tree scan error, sweep fails loud (#805)" ;;
esac
# canary (#202 a W1, extended #202 b W1, #202 c W1): the sweep above
# greps real files/ and finds nothing by design — its FAIL branch never
# runs in-suite, so a broken regex would stay green while blind. Pin
# every discrimination claim the comment above makes: six offending
# lines (assignment, muffled in-substitution, brace-assign fixed path,
# quoted /tmp literal, sudo-prefixed /var/tmp, un-muffled echo /tmp)
# must match; every must-not-match claim (return/exit, X="", warn-only
# brace, bare 2>/dev/null without ||, the three-line multi-line
# fallback) must not — SAME expression (test-kit-files §4 class: a
# guard that cannot fail is decoration).
_w2_can_file="$WORK/w2-canary.sh"
{
    echo '_w2_can_a=$(mktemp) || _w2_can_a=/dev/null'
    echo '_w2_can_b=$(mktemp 2>/dev/null || echo /dev/null)'
    echo '_w2_can_c=$(mktemp) || { _w2_can_c=/dev/null; }'
    echo '_w2_can_ok=$(mktemp) || return 1'
    echo '_w2_can_ok2=$(mktemp) || exit 1'
    echo '_w2_can_ok3=$(mktemp) || _w2_can_ok3=""'
    echo '_w2_can_ok4=$(mktemp) || { echo warn >&2; }'
    echo '_w2_can_d=$(mktemp) || _w2_can_d="/tmp"'
    echo '_w2_can_e=$(sudo mktemp) || _w2_can_e=/var/tmp'
    echo '_w2_can_ok5=$(mktemp 2>/dev/null)'
    echo '_w2_can_f=$(mktemp || echo /tmp)'
    echo '_w2_can_g=$(mktemp) || {'
    echo '    _w2_can_g=/dev/null'
    echo '}'
} >"$_w2_can_file"
_w2_can_hits="$(grep -nE "$W2_FIXPATH_A|$W2_FIXPATH_B" "$_w2_can_file" || true)"
if printf '%s' "$_w2_can_hits" | grep -q '^1:' &&
    printf '%s' "$_w2_can_hits" | grep -q '^2:' &&
    printf '%s' "$_w2_can_hits" | grep -q '^3:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^4:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^5:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^6:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^7:' &&
    printf '%s' "$_w2_can_hits" | grep -q '^8:' &&
    printf '%s' "$_w2_can_hits" | grep -q '^9:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^10:' &&
    printf '%s' "$_w2_can_hits" | grep -q '^11:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^12:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^13:' &&
    ! printf '%s' "$_w2_can_hits" | grep -q '^14:'; then
    pass "W2 sweep canary: catches all six offending lines (incl. quoted, prefixed, un-muffled), spares all eight non-match lines"
else
    fail "W2 sweep canary: pattern is blind or over-broad (got: $_w2_can_hits)"
fi

# --- 0.0.48b W3: privilege-unknown and optional rows never count -------------
# The verdict counts findings, not unknowns: "unknown — needs root" and
# "missing (optional …" rows are plain ui_kv (uncounted) — otherwise every
# unprivileged or HTTPS-less host would be permanently non-green and the
# cron alert worthless. Pins the five converted rows incl. both socket
# twins, plus the negative sweep (no unknown/optional row via ui_kv_warn).
# Comment-strip rider (#261, the #244 g W1 class) on the socket-twin
# count: commented-out rows stop counting; full-line comments only
# (#244 h W6 residual).
_sock_n="$(live_src "$STATUS_CORE" |
    grep -cF 'ui_kv "socket" "unknown — needs root to check' || true)"
if live_src "$STATUS_CORE" | grep -qF 'ui_kv "opencode version" "unknown — probe failed' &&
    [ "$_sock_n" = "2" ] &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv "mkcert CA" "unknown — needs root to check' &&
    live_src "$STATUS_CORE" | grep -qF 'ui_kv "mkcert CA" "missing (optional' &&
    ! grep -qE 'ui_kv_warn "[^"]*" "unknown — (needs root|probe failed)' "$STATUS" "$STATUS_CORE" &&
    ! grep -qF 'ui_kv_warn "mkcert CA" "missing (optional' "$STATUS" "$STATUS_CORE"; then
    pass "W3: unknown/optional rows are uncounted (plain ui_kv, both socket twins)"
else
    fail "W3: an unknown/optional row still counts (or the conversion drifted; socket-twin rows: $_sock_n of 2)"
fi

# --- 0.0.48b W4: the --short output guards are pinned behaviorally ------------
# The static one-line pin covered only the hosts-scan echo conversion;
# the leak-scan hit-list guard and the management-block guard now run as
# extracted blocks through both STATUS_SHORT states — muted means really
# nothing prints, full mode means the content prints.
w4_run() {
    (
        head() { echo "HEAD-CALLED"; }
        sed() { cat; }
        ui_info() { echo "INFO|$1"; }
        ui_detail() { echo "DETAIL|$1"; }
        scan_hits="w4hit"
        scan_count=1
        STATUS_SHORT=$2
        eval "$1"
    )
}
W4_BLOCK_HITLIST="$(sed -n '/# Hit list prints in full mode only/,/^ *fi$/p' "$STATUS_CORE")"
W4_BLOCK_MGMT="$(sed -n '/^    if \[ "\$STATUS_SHORT" = false \]; then$/,/^    fi$/p' "$STATUS_CORE")"
if [ -n "$W4_BLOCK_HITLIST" ] && [ -n "$W4_BLOCK_MGMT" ]; then
    pass "W4 guard blocks extractable from status.sh"
else
    fail "W4 guard blocks not extractable (anchor drift?)"
fi
if [ -n "$W4_BLOCK_HITLIST" ]; then
    _w4out=$(w4_run "$W4_BLOCK_HITLIST" true || true)
    if [ -z "$(printf '%s' "$_w4out" | grep -v '^ *$')" ]; then
        pass "W4 hit list: --short prints none of it"
    else
        fail "W4 hit list leaks into --short (got: $_w4out)"
    fi
    _w4out=$(w4_run "$W4_BLOCK_HITLIST" false || true)
    if printf '%s' "$_w4out" | grep -q 'HEAD-CALLED'; then
        pass "W4 hit list: full mode prints it (control)"
    else
        fail "W4 hit list control broken (got: $_w4out)"
    fi
fi
if [ -n "$W4_BLOCK_MGMT" ]; then
    _w4out=$(w4_run "$W4_BLOCK_MGMT" true || true)
    if ! printf '%s' "$_w4out" | grep -q 'INFO|'; then
        pass "W4 management block: --short prints none of it"
    else
        fail "W4 management block leaks into --short (got: $_w4out)"
    fi
    _w4out=$(w4_run "$W4_BLOCK_MGMT" false || true)
    if printf '%s' "$_w4out" | grep -q 'INFO|Management (run in a terminal)'; then
        pass "W4 management block: full mode prints it (control)"
    else
        fail "W4 management control broken (got: $_w4out)"
    fi
fi

# --- 0.0.48c C1: a missing/unexecutable managed binary is a FINDING ------------
# W3's uncounted "unknown" class must not swallow a broken kit: with
# $LIBDIR/bin/opencode gone, the gate warns (counted) and never reaches
# the probe; with a working binary, the probe path runs and no warn
# fires. Behavioral: the extracted gate block against fixture LIBDIRs.
W48C_BLOCK_ADV="$(sed -n '/^        ADV_VER=""$/,/^        fi$/p' "$STATUS_CORE")"
if printf '%s' "$W48C_BLOCK_ADV" | grep -q 'ui_kv_warn "opencode binary"' &&
    printf '%s' "$W48C_BLOCK_ADV" | grep -q 'elif command -v sudo'; then
    pass "C1 gate block extractable (warn + elif shape)"
else
    fail "C1 gate block not extractable (anchor drift?)"
fi
w48c_run() {
    (
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_kv() { echo "KV|$1|$2"; }
        # timeout is external — it would exec the REAL sudo, invisible to
        # the stub below; drop the duration and exec in-shell instead.
        timeout() {
            shift 1
            "$@"
        }
        sudo() {
            shift 3
            "$@"
        }
        LIBDIR="$1"
        OPENCODE_USER=opencode
        eval "$2"
        echo "ADV_VER=${ADV_VER:-unset}"
    )
}
if [ -n "$W48C_BLOCK_ADV" ]; then
    # broken kit: no bin/opencode under LIBDIR
    _c1dir=$(mktemp -d)
    _c1out=$(w48c_run "$_c1dir" "$W48C_BLOCK_ADV" || true)
    if printf '%s' "$_c1out" | grep -q '^WARN|opencode binary|missing or not executable' &&
        printf '%s' "$_c1out" | grep -q '^ADV_VER=unset$'; then
        pass "C1: missing binary warns (counted), probe never runs"
    else
        fail "C1: missing binary must warn loudly (got: $_c1out)"
    fi
    # control: executable fake binary -> probe path runs, no warn
    mkdir -p "$_c1dir/bin"
    printf '#!/bin/sh\necho "opencode 9.9.9"\n' >"$_c1dir/bin/opencode"
    chmod +x "$_c1dir/bin/opencode"
    _c1out=$(w48c_run "$_c1dir" "$W48C_BLOCK_ADV" || true)
    if ! printf '%s' "$_c1out" | grep -q '^WARN|' &&
        printf '%s' "$_c1out" | grep -q '^ADV_VER=9.9.9$'; then
        pass "C1: working binary probes (control), no warn"
    else
        fail "C1 control broken (got: $_c1out)"
    fi
    rm -rf "$_c1dir"
fi

# --- 0.0.48d D1: the unknown row is present-binary shapes ONLY -----------------
# The 0.0.48c prescription's second leg, pinned: with the binary missing
# the stale "unknown — probe failed (run: sudo opk status)" row must NOT
# print (the counted warn above already spoke; the advice cannot work for
# that shape) — while the privilege-unknown shape keeps the W3 row
# (over-suppression would hide the legit shape). Behavioral: gate +
# render blocks against fixture LIBDIRs. Issue #163 re-specifies the
# third fixture: a present-but-failing binary is no longer one class —
# the direct classifier splits it into corrupt (rc != 0, counted warn)
# vs. privilege-gap (sudo refused, binary healthy, uncounted row).
W48D_BLOCK_RENDER="$(sed -n '/^        if \[ -n "\$ADV_VER" \]; then$/,/^        fi$/p' "$STATUS_CORE")"
# Issue #201: the capture block is a third extracted region — the
# harness below evals gate + capture + render; a construct placed
# outside all three would be untested here and drift silently.
W201_BLOCK_CAPTURE="$(sed -n '/^        ADV_DIRECT_OUT=""$/,/^        fi$/p' "$STATUS_CORE")"
if printf '%s' "$W48D_BLOCK_RENDER" | grep -qF 'elif [ -n "${ADV_DIRECT_RC:-}" ]' &&
    printf '%s' "$W48D_BLOCK_RENDER" | grep -qF 'ui_kv "opencode version" "unknown — probe failed'; then
    pass "D1 render block extractable (elif-gated unknown row)"
else
    fail "D1 render block not extractable (anchor drift?)"
fi
# Issue #163/#201: the classifier now lives in the capture block and
# feeds ADV_VER/ADV_DIRECT_RC into the render — pin both halves.
if [ -n "$W201_BLOCK_CAPTURE" ] &&
    printf '%s' "$W201_BLOCK_CAPTURE" | grep -qF 'ADV_DIRECT_RC=$?' &&
    printf '%s' "$W201_BLOCK_CAPTURE" | grep -qF 'grep -m1 -oE' &&
    printf '%s' "$W48D_BLOCK_RENDER" | grep -qF 'present but broken'; then
    pass "#201/#163: capture block extractable (rc + version extract), render keeps the broken arm"
else
    fail "#201/#163: capture block not extractable (anchor drift?)"
fi
# Issue #201: the dead-end advice lives ONLY in the #166 cell now —
# exactly one literal (a second occurrence would mean a healthy-direct
# or unparsable cell advising sudo again).
_sudo_n="$(live_src "$STATUS_CORE" | grep -cF 'unknown — probe failed (run: sudo opk status)' ||
    true)"
if [ "$_sudo_n" = "1" ]; then
    pass "#201: the sudo-opk-status advice is #166-cell only (one literal)"
else
    fail "#201: the sudo-advice literal count drifted (got $_sudo_n, expected exactly 1)"
fi
# Issue #201 claim audit: the direct capture stays timeout-bounded
# (issue #80) like the sudo probe it complements.
if printf '%s' "$W201_BLOCK_CAPTURE" | grep -qF 'timeout 10 "$LIBDIR/bin/opencode"'; then
    pass "#201: direct capture probe is timeout-bounded (issue #80)"
else
    fail "#201: direct capture probe lost its timeout envelope"
fi
# Issue #201 claim audit: the direct capture strengthens ADV_VER consumers
# too — the browser-bridge verdict keys on ADV_VER (status.sh's WSL
# section). Behavioral pin: the extracted guard block with the REAL
# advisories.sh comparator (not a stub) discriminates every shape the
# verdict names — both eq boundaries (1.18.33, 2.0.18) asserted on
# their own arm, above (1.19.0, 2.0.19) and below (1.18.32, 2.0.17)
# per arm, and unknown — so neither the comparator direction nor a
# boundary constant can drift silently (#209 a W1, b W1).
ADV_SRC="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/advisories.sh"
W201_BLOCK_BRIDGE="$(sed -n '/^            _st_bridge_unneeded=0$/,/^            fi$/p' "$STATUS_CORE")"
if [ -f "$ADV_SRC" ] && [ -n "$W201_BLOCK_BRIDGE" ]; then
    w201_bridge() {
        (
            # shellcheck disable=SC1090
            . "$ADV_SRC"
            ADV_VER="$1"
            eval "$W201_BLOCK_BRIDGE"
            printf '%s\n' "$_st_bridge_unneeded"
        )
    }
    if [ "$(w201_bridge 1.19.0)" = 1 ] && [ "$(w201_bridge 1.18.33)" = 1 ] &&
        [ "$(w201_bridge 2.0.19)" = 1 ] && [ "$(w201_bridge 2.0.18)" = 1 ] &&
        [ "$(w201_bridge 2.0.17)" = 0 ] && [ "$(w201_bridge 1.18.32)" = 0 ] &&
        [ "$(w201_bridge "")" = 0 ]; then
        pass "#201: bridge verdict keys on ADV_VER (1.18.33+/2.0.18+ unneeded, older/unknown keep the carrier)"
    else
        fail "#201: bridge ADV_VER keying drifted (extract: $W201_BLOCK_BRIDGE)"
    fi
    # #209 b W2: the comparator-availability guard is load-bearing, not
    # decorative — without it, a broken kit (advisories.sh missing) plus
    # a successful version probe renders a false "not needed" row (an
    # empty command substitution satisfies `!= lt`). Pin: the same
    # block, eval'd with NO comparator available — function unset, PATH
    # emptied so a host binary of the same name cannot satisfy the
    # guard either (0.0.46a F2 class) — keeps the carrier verdict on
    # both arms and unknown.
    w201_bridge_nocmp() {
        (
            unset -f advisories_version_cmp
            PATH=
            ADV_VER="$1"
            eval "$W201_BLOCK_BRIDGE"
            printf '%s\n' "$_st_bridge_unneeded"
        )
    }
    if [ "$(w201_bridge_nocmp 1.19.0)" = 0 ] && [ "$(w201_bridge_nocmp 2.0.18)" = 0 ] &&
        [ "$(w201_bridge_nocmp "")" = 0 ]; then
        pass "#201: missing comparator keeps the carrier (guard fails safe)"
    else
        fail "#201: bridge guard lost its fail-safe (extract: $W201_BLOCK_BRIDGE)"
    fi
else
    fail "#201: bridge guard block not extractable (anchor drift?)"
fi
w48d_run() {
    (
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_kv() { echo "KV|$1|$2"; }
        ui_kv_ok() { echo "OK|$1|$2"; }
        ui_kv_bad() { echo "BAD|$1|$2"; }
        ui_detail() { echo "DETAIL|$1"; }
        # render-only stub: no advisories database in the fixture — the
        # OK branch is the one under test, not the matching logic.
        advisories_matching() { return 1; }
        timeout() {
            shift 1
            "$@"
        }
        # "refuse-sudo": mirror sudo -n's password refusal (rc 1, empty
        # output) — the W3 privilege shape. Otherwise the working-sudo
        # stub (strip the -n -u <user> prefix, exec as-is).
        if [ "$2" = "refuse-sudo" ]; then
            sudo() { return 1; }
        else
            sudo() {
                shift 3
                "$@"
            }
        fi
        LIBDIR="$1"
        OPENCODE_USER=opencode
        VERSION=0.0.0
        ADV_VER=""
        eval "$W48C_BLOCK_ADV"
        eval "${W201_BLOCK_CAPTURE:-}"
        eval "$W48D_BLOCK_RENDER"
    )
}
if [ -n "$W48C_BLOCK_ADV" ] && [ -n "$W48D_BLOCK_RENDER" ] && [ -n "$W201_BLOCK_CAPTURE" ]; then
    _d1dir=$(mktemp -d)
    # missing binary: warn row, NO unknown row (the D1 property); the
    # advice must name the working repair — upgrade-opencode, not plain
    # update (0.0.49a W1: a plain update never touches the binary).
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|' &&
        printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|.*fix: sudo opk upgrade-opencode' &&
        ! printf '%s' "$_d1out" | grep -q 'fix: sudo opk update)' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "D1: missing binary warns, naming the working repair (0.0.49a W1)"
    else
        fail "D1: missing binary warn must name upgrade-opencode, not plain update (got: $_d1out)"
    fi
    # working binary: probe renders the OK row, no unknown row
    mkdir -p "$_d1dir/bin"
    printf '#!/bin/sh\necho "opencode 9.9.9"\n' >"$_d1dir/bin/opencode"
    chmod +x "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^OK|opencode 9.9.9|' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "D1: working binary renders the OK row, no unknown row"
    else
        fail "D1: working binary must render via ADV_VER (got: $_d1out)"
    fi
    # present but BROKEN binary (issue #163): the recorded reachability
    # was a cp killed mid-write — a truncated binary with intact mode
    # bits. The direct probe classifies it (rc != 0, caller-independent)
    # into a COUNTED warn; the "sudo opk status" advice must not print
    # because no privilege resolves this shape.
    printf '\177ELFbroken-fixture' >"$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|present but broken' &&
        printf '%s' "$_d1out" | grep -q 'fix: sudo opk upgrade-opencode' &&
        ! printf '%s' "$_d1out" | grep -q 'fix: sudo opk update)' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "D1/#163: corrupt binary counts a warn with the working repair (0.0.49a W1)"
    else
        fail "D1/#163: corrupt binary must warn (counted) naming upgrade-opencode, not plain update (got: $_d1out)"
    fi
    # issue #201 (was the 0.0.48b W3 shape under #163): sudo refuses,
    # the binary itself is healthy — the capture now USES the stdout
    # #163 used to discard: the caller gets the real advisory verdict
    # at their own privilege, never the dead-end "sudo opk status"
    # advice they cannot act on. The 007 pins below keep the genuinely
    # privilege-bound shapes uncounted (W3 survives there).
    printf '#!/bin/sh\necho "opencode 9.9.9"\n' >"$_d1dir/bin/opencode"
    chmod +x "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" refuse-sudo || true)
    if printf '%s' "$_d1out" | grep -q '^OK|opencode 9.9.9|' &&
        ! printf '%s' "$_d1out" | grep -q '^WARN|' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed' &&
        ! printf '%s' "$_d1out" | grep -q 'sudo opk status'; then
        pass "#201: sudo-refused + healthy binary renders the real verdict, no dead-end advice"
    else
        fail "#201: healthy binary at a sudo-less caller must answer, not advise (got: $_d1out)"
    fi
    # issue #201 residual cell: rc 0 but --version carries no parsable
    # semver (a dev build) — informational unknown WITHOUT the sudo
    # advice: this caller may hold no sudo rights, and sudo would exec
    # the same binary to the same unparsable answer.
    printf '#!/bin/sh\necho "opencode dev-custom-build"\n' >"$_d1dir/bin/opencode"
    chmod +x "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" refuse-sudo || true)
    if printf '%s' "$_d1out" | grep -q '^KV|opencode version|unknown — binary runs for this caller' &&
        ! printf '%s' "$_d1out" | grep -q '^WARN|' &&
        ! printf '%s' "$_d1out" | grep -q 'sudo opk status'; then
        pass "#201: rc 0 without a parsable version stays informational, no dead-end advice"
    else
        fail "#201: unparsable --version must not advise sudo (got: $_d1out)"
    fi
    # issue #166: the C1 gate reads the MODE BITS, not the caller's [ -x ]
    # (the deployed binary is 750 root:opencode — a caller outside that
    # audience must not read a counted warn over a healthy kit). The
    # simulation is real, not a stub: this fixture is owned by the suite
    # user with mode 007 — the owner class carries --- (the caller's
    # [ -x ] fails), other carries rwx (stat reports any-x). A root-run
    # suite cannot produce the shape (root execs anything with an x
    # bit); that environment notes the skip instead of counting vacuous
    # passes (the 0.0.46a F2 class).
    chmod 007 "$_d1dir/bin/opencode"
    if [ -x "$_d1dir/bin/opencode" ]; then
        echo "  info   suite runs as root — 007 fixture cannot simulate a caller outside the audience (issue #166)"
    else
        _d1out=$(w48d_run "$_d1dir" refuse-sudo || true)
        if ! printf '%s' "$_d1out" | grep -q '^WARN|' &&
            printf '%s' "$_d1out" | grep -q '^KV|opencode version|unknown — probe failed'; then
            pass "#166: binary executable only by its audience (007, caller denied) renders the unknown row, no warn"
        else
            fail "#166: caller-denied binary must not count a warn over a healthy kit (got: $_d1out)"
        fi
        # #200 a W2: the compound shape — corrupt CONTENT behind the
        # caller-denied mode — must render the SAME unknown row: the
        # #163 classifier is [ -x ]-gated, so content cannot change this
        # arm's verdict (the corrupt-vs-healthy split stays root's to
        # judge, the elif's documented contract).
        chmod 700 "$_d1dir/bin/opencode"
        printf '\177ELFbroken-fixture' >"$_d1dir/bin/opencode"
        chmod 007 "$_d1dir/bin/opencode"
        _d1out=$(w48d_run "$_d1dir" refuse-sudo || true)
        if ! printf '%s' "$_d1out" | grep -q '^WARN|' &&
            printf '%s' "$_d1out" | grep -q '^KV|opencode version|unknown — probe failed'; then
            pass "#200 a W2: corrupt content behind a caller-denied mode keeps the unknown row (content-independent)"
        else
            fail "#200 a W2: caller-denied arm must not observe content (got: $_d1out)"
        fi
    fi
    # the re-scoped warn shape: present but NO execute bit for anyone —
    # broken kit, counted warn. Mode bits only, caller-independent, so
    # this pin holds under a root-run suite too.
    chmod 644 "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|missing or not executable' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "#166: no-execute-bit binary keeps the counted warn (broken kit)"
    else
        fail "#166: no-execute-bit binary must stay a counted warn (got: $_d1out)"
    fi
    # #200 a W2: the special digit grants nothing — setuid with no x
    # bit for anyone is still a counted warn (the comment's claim,
    # pinned; caller-independent, so root-run suites hold too).
    chmod 4400 "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|missing or not executable' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "#200 a W2: setuid with no x bit (4400) keeps the counted warn"
    else
        fail "#200 a W2: special digit must not fake any-x (got: $_d1out)"
    fi
    # #200 a W1: stat must DEREFERENCE. A symlink's own mode is always
    # 777 — without -L a dangling link or a no-x target reads any-x and
    # downgrades the counted warn to the uncounted unknown row (dead-end
    # advice: even root cannot exec these shapes). Both pins judge the
    # TARGET's bits and fail for every caller equally — they hold under
    # a root-run suite too.
    ln -sf /nonexistent-opk-166 "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|missing or not executable' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "#200 a W1: dangling symlink counts the warn (broken kit)"
    else
        fail "#200 a W1: dangling symlink must stay a counted warn (got: $_d1out)"
    fi
    printf 'x' >"$_d1dir/nox-target"
    chmod 644 "$_d1dir/nox-target"
    ln -sf "$_d1dir/nox-target" "$_d1dir/bin/opencode"
    _d1out=$(w48d_run "$_d1dir" || true)
    if printf '%s' "$_d1out" | grep -q '^WARN|opencode binary|missing or not executable' &&
        ! printf '%s' "$_d1out" | grep -q 'unknown — probe failed'; then
        pass "#200 a W1: symlink judged by its TARGET's bits (no-x target counts the warn)"
    else
        fail "#200 a W1: symlink must be judged by its target, not the link's 777 (got: $_d1out)"
    fi
    rm -rf "$_d1dir"
fi

# --- ddev() hook row via getent home (issue #192) --------------------------------
# The row must find the hook in the REAL home (getent), not a hardcoded
# /home/$DEFAULT_USER: on the root-shell installs the installer now
# refuses, that path was /home/root (never exists) and the row degraded
# to a permanent "not hooked — run opk update" warning that opk update
# could never heal. A uid-0 developer is reported as the install defect
# it is. Arms run the extracted block with stubbed id/getent and a fake
# LIBDIR; all homes live under $WORK.
_hk_block="$(sed -n '/# ddev() hook row (issue #192)/,/^    fi$/p' "$STATUS_CORE")"
# The getent stub is a PATH BINARY, not a shell function (issue #1278):
# the block health-gates getent now, and a function stub is the gate's
# bare-name non-verdict — a binary stub at an absolute $WORK path passes
# the gate and answers like production. The body reads the HK_* env the
# drivers export; the quoted heredoc keeps it literal at write time.
mkdir -p "$WORK/hk-bin"
cat >"$WORK/hk-bin/getent" <<'EOF'
#!/bin/sh
[ "${1:-}" = passwd ] && [ "${2:-}" = "$HK_USER" ] && [ -n "${HK_HOME:-}" ] &&
    printf 'x:x:1000:1000::%s:/bin/sh\n' "$HK_HOME"
EOF
chmod 755 "$WORK/hk-bin/getent"
if [ -n "$_hk_block" ]; then
    pass "ddev() hook row block extractable from status.sh (issue #192)"
    mkdir -p "$WORK/libkit/sh"
    : >"$WORK/libkit/sh/ddev-terminal.sh"
    # _hk_run <user> <uid|empty=id-fails> <home|empty-for-getent-miss>:
    # prints the row output; the id stub and the PATH-binary getent stub
    # ($WORK/hk-bin) decide the identities so no arm depends on host
    # users. An EMPTY uid makes id fail, executing the probe's
    # `|| echo 1` fallback arm (#196 a T2).
    _hk_run() {
        (
            HK_USER="$1"
            HK_UID="$2"
            HK_HOME="$3"
            export HK_USER HK_UID HK_HOME DEFAULT_USER LIBDIR
            DEFAULT_USER="$HK_USER"
            LIBDIR="$WORK/libkit"
            PATH="$WORK/hk-bin:$PATH"
            export PATH
            id() {
                [ "${1:-}" = "-u" ] || return 1
                [ -n "$HK_UID" ] &&
                    printf '%s\n' "$HK_UID" || return 1
            }
            ui_kv_ok() { echo "OK|$1|$2"; }
            ui_kv_warn() { echo "WARN|$1|$2"; }
            ui_detail() { echo "DETAIL|$1"; }
            eval "$_hk_block"
        ) 2>&1
    }
    # root developer: the loud install-defect row, never "not hooked"
    _rc=0
    _out=$(_hk_run root 0 "$WORK/anywhere") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -q "WARN|ddev() hook|install broken — developer 'root' has uid 0" &&
        printf '%s' "$_out" | grep -q 'opk update cannot fix this' &&
        ! printf '%s' "$_out" | grep -q 'not hooked'; then
        pass "uid-0 developer reports the broken install + reinstall fix"
    else
        fail "uid-0 developer reports the broken install + reinstall fix (rc=$_rc out=$_out)"
    fi
    # relocated home with the hook line: active, via the getent home
    mkdir -p "$WORK/hk-homeA"
    printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh\n' \
        >"$WORK/hk-homeA/.bashrc"
    _rc=0
    _out=$(_hk_run hk-dev 1000 "$WORK/hk-homeA") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF "OK|ddev() hook|active — $WORK/hk-homeA/.bashrc"; then
        pass "relocated home: hook found active via getent home"
    else
        fail "relocated home: hook found active via getent home (rc=$_rc out=$_out)"
    fi
    # home exists, no hook line: the classic repairable warning stays
    mkdir -p "$WORK/hk-homeB"
    printf '# plain rc without kit hooks\n' >"$WORK/hk-homeB/.bashrc"
    _rc=0
    _out=$(_hk_run hk-dev 1000 "$WORK/hk-homeB") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF "WARN|ddev() hook|not hooked — run 'sudo opk update'"; then
        pass "existing home without hook keeps the repairable warning"
    else
        fail "existing home without hook keeps the repairable warning (rc=$_rc out=$_out)"
    fi
    # home missing: honest "cannot check" instead of unfulfillable advice
    _rc=0
    _out=$(_hk_run hk-dev 1000 "$WORK/hk-missing") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -q 'WARN|ddev() hook|cannot check — home' &&
        ! printf '%s' "$_out" | grep -q 'opk update'; then
        pass "missing home: cannot-check row, no unfulfillable update advice"
    else
        fail "missing home: cannot-check row, no unfulfillable update advice (rc=$_rc out=$_out)"
    fi
    # getent miss (REQUIRED, #1047): no /home/<name> fallback — the row
    # degrades into the counted unresolvable-home row (the old fallback
    # probed a guessed directory before rendering its honest cannot-check)
    _rc=0
    _out=$(_hk_run rug-nouser-x 1000 "") || _rc=$?
    if [ "$_rc" -eq 0 ] &&
        printf '%s' "$_out" | grep -q "WARN|ddev() hook|not checked — home of 'rug-nouser-x' unresolvable" &&
        printf '%s' "$_out" | grep -q 'no passwd entry' &&
        ! printf '%s' "$_out" | grep -q '/home/rug-nouser-x'; then
        pass "getent miss: counted unresolvable-home row, no /home/<name> fallback (#1047)"
    else
        fail "getent miss: unresolvable-home row (rc=$_rc out=$_out) (#1047)"
    fi
    # id-probe failure arm (#196 a T2): id fails -> `|| echo 1` sentinel ->
    # NOT the uid-0 defect row; the hook is still read via the real home.
    mkdir -p "$WORK/hk-idfail"
    printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh\n' \
        >"$WORK/hk-idfail/.bashrc"
    _rc=0
    _out=$(_hk_run hk-idfail "" "$WORK/hk-idfail") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF "OK|ddev() hook|active — $WORK/hk-idfail/.bashrc" &&
        ! printf '%s' "$_out" | grep -q 'install broken'; then
        pass "id-probe failure: sentinel uid reads the hook, no false uid-0 row (executed)"
    else
        fail "id-probe failure: sentinel uid reads the hook, no false uid-0 row (rc=$_rc out=$_out)"
    fi
else
    fail "ddev() hook row block extractable from status.sh (issue #192)"
fi

# --- issue #165: silently-droppable lib guards warn LOUDLY (counted) -------------
# status.sh sources its section libs behind existence guards; a damaged
# or partially deployed sh/ tree must not vanish a whole check family
# while the verdict stays green. Five #165-spec sites owe a counted
# warn row (advisories, ddev-terminal, ddev-migrate, ddev-hosts, and —
# since issue #1052 reversed the family's original keep-as-is for it —
# the wsl2 bridge verdict, whose not-checked arm gates on the carrier
# probe's presence so every skip cause that survives the source
# reaches it, a proven-safe opencode version still rendering the
# not-needed green ahead); one stays as designed (log.sh, a silent
# best-effort audit line). The exact-wording class-set pin below (f)
# counts NINE rows, not five: the #165-spec ddev sites (ddev-terminal,
# ddev-migrate, ddev-hosts) and the bridge arm plus the later joiners
# named there (ddev-handover #199 a W1,
# update-check #358, git-check #199 a W3, git-protection-core #764,
# git-heal-core #777 review a S3) — advisories stays outside it by
# its variant row wording. Behavioral per site: the extracted block against fixture
# LIBDIRs — missing-lib arm (row fires, guarded body skipped) and
# present-lib control (body renders, no row) — plus the compound-guard
# negatives (unstamped install / unready host stay row-free) and the
# verdict/exit-code leg through the REAL ui.sh + summary block (the
# way production observes it).

# a) advisories: negated-guard fallback, complete block
_a165="$(sed -n '/^    _st_adv=/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_a165" | grep -qF '_st_adv="$LIBDIR/sh/advisories.sh"' &&
    printf '%s' "$_a165" | grep -qF 'if [ ! -f "$_st_adv" ] || [ ! -r "$_st_adv" ]' &&
    printf '%s' "$_a165" | grep -qF 'ui_kv_warn "advisories database" "missing or unreadable — security checks skipped (fix: sudo opk update)"'; then
    pass "#165: advisories fallback block extractable (resolver + negated guard + counted row)"
else
    fail "#165: advisories fallback block not extractable (anchor drift?)"
fi
_a165_run() {
    (
        ui_section() { printf 'SECTION|%s\n' "$1"; }
        ui_kv_warn() { printf 'WARN|%s|%s\n' "$1" "$2"; }
        LIBDIR="$1"
        eval "$_a165"
    )
}
_a165_dir=$(mktemp -d "$WORK/a165.XXXXXX")
_a165_out=$(_a165_run "$_a165_dir" || true)
if printf '%s' "$_a165_out" | grep -q '^SECTION|Security advisories$' &&
    printf '%s' "$_a165_out" | grep -q '^WARN|advisories database|missing or unreadable — security checks skipped'; then
    pass "#165: missing advisories lib renders the counted row, section named"
else
    fail "#165: missing advisories lib must warn loudly (got: $_a165_out)"
fi
# control: lib present -> fallback silent; then through the REAL guard
# head (shipped guard + shipped sourcing + shipped section header; the
# harness appends only the closing fi) the section still renders. The
# fixture lib DEFINES the two probes: a healthy shape — since #461 a
# Q3 an empty (truncated) advisories.sh correctly fires the outdated
# gate instead of rendering the section. Since #1000 U9 the real guard
# head also probes the record count (advisories_ids), so the healthy
# stub prints one id line — an empty id list would fire the new
# records gate and break the control.
mkdir -p "$_a165_dir/sh"
printf 'advisories_matching() { :; }\nadvisories_ids() { echo GHSA-stub-id; }\n' >"$_a165_dir/sh/advisories.sh"
_a165_out=$(_a165_run "$_a165_dir" || true)
if [ -z "$_a165_out" ]; then
    pass "#165: present advisories lib keeps the fallback silent (control)"
else
    fail "#165: present advisories lib must not fire the fallback (got: $_a165_out)"
fi
# The head's end anchor is EXACTLY-8sp ui_section: the #461 a Q3
# truncation gate inserted between sourcing and body carries its own
# 12sp ui_section — the extraction must span past the gate to the
# body's real section header.
# The head starts at the PRESENT-and-readable guard (4sp, distinct from
# the 12sp truncation-gate if) and ends at the body's real 8sp section
# header -- the #461 a Q3 truncation gate inserted between sourcing and
# body carries its own 12sp ui_section, the extraction must span past
# it. The drive evals _a165 (resolver + fallback, ends at the fallback
# fi) + _a165_head + fi -- the faithful shipped prefix of the section.
_a165_r1='/^    if \[ -f "\$_st_adv" \] && \[ -r "\$_st_adv" \]; then$/'
_a165_r2='/^        ui_section "Security advisories"$/p'
_a165_head="$(sed -n "$_a165_r1,$_a165_r2" "$STATUS_CORE")"
if [ -n "$_a165_head" ]; then
    _a165_out=$(
        (
            ui_section() { printf 'SECTION|%s\n' "$1"; }
            ui_kv_warn() { printf 'WARN|%s|%s\n' "$1" "$2"; }
            LIBDIR="$_a165_dir"
            eval "$(printf '%s\n%s\nfi\n' "$_a165" "$_a165_head")"
        ) 2>&1
    ) || true
    if printf '%s' "$_a165_out" | grep -q '^SECTION|Security advisories$' &&
        ! printf '%s' "$_a165_out" | grep -q '^WARN|'; then
        pass "#165: present advisories lib renders the section via the real guard (control)"
    else
        fail "#165: advisories real-guard control broken (got: $_a165_out)"
    fi
else
    fail "#165: advisories guard head not extractable (anchor drift?)"
fi

# b) ddev-terminal: compound guard + elif — complete block
# The D1 join moved the gate's tail onto a continuation line -- the start
# anchor matches the FIRST physical line (ending in &&).
_t165="$(sed -n '/^[[:space:]]*if \[ -n "\$DEFAULT_USER" \] && \[ -f "\$LIBDIR\/sh\/ddev-terminal.sh" \] &&$/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_t165" | grep -qF 'elif [ -n "$DEFAULT_USER" ]; then' &&
    printf '%s' "$_t165" | grep -qF 'ui_kv_warn "ddev() hook" "not checked — kit file sh/ddev-terminal.sh missing or unreadable (fix: sudo opk update)"'; then
    pass "#165: ddev-terminal block extractable (compound guard + elif row)"
else
    fail "#165: ddev-terminal block not extractable (anchor drift?)"
fi
_t165_run() {
    (
        _t165_user="$1"
        _t165_lib="$2"
        _t165_home="$3"
        DEFAULT_USER="$_t165_user"
        LIBDIR="$_t165_lib"
        # The getent stub is the shared $WORK/hk-bin PATH BINARY (issue
        # #1278): a function stub would be the gate's bare-name
        # non-verdict. HK_USER/HK_HOME carry the per-arm identities.
        HK_USER="$_t165_user"
        HK_HOME="$_t165_home"
        export HK_USER HK_HOME
        PATH="$WORK/hk-bin:$PATH"
        export PATH
        id() {
            [ "${1:-}" = "-u" ] || return 1
            printf '%s\n' 1000
        }
        ui_kv_ok() { echo "OK|$1|$2"; }
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_detail() { echo "DETAIL|$1"; }
        eval "$_t165"
        exit 0
    ) 2>&1
}
_t165_dir=$(mktemp -d "$WORK/t165.XXXXXX")
mkdir -p "$_t165_dir/hooked"
printf '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh\n' >"$_t165_dir/hooked/.bashrc"
if [ -n "$_t165" ]; then
    _t165_out=$(_t165_run dev "$_t165_dir" "" || true)
    if printf '%s' "$_t165_out" | grep -q '^WARN|ddev() hook|not checked — kit file sh/ddev-terminal.sh missing'; then
        pass "#165: missing ddev-terminal lib warns (counted), row not silently dropped"
    else
        fail "#165: missing ddev-terminal lib must warn (got: $_t165_out)"
    fi
    _t165_out=$(_t165_run "" "$_t165_dir" "" || true)
    if [ -z "$_t165_out" ]; then
        pass "#165: unstamped install stays row-free (compound guard holds)"
    else
        fail "#165: unstamped install must not fire the row (got: $_t165_out)"
    fi
    # control: lib present -> the hook row renders through the real body
    mkdir -p "$_t165_dir/sh"
    : >"$_t165_dir/sh/ddev-terminal.sh"
    _t165_out=$(_t165_run dev "$_t165_dir" "$_t165_dir/hooked" || true)
    if printf '%s' "$_t165_out" | grep -qF "OK|ddev() hook|active — $_t165_dir/hooked/.bashrc" &&
        ! printf '%s' "$_t165_out" | grep -q '^WARN|'; then
        pass "#165: present ddev-terminal lib renders the hook row (control)"
    else
        fail "#165: ddev-terminal control broken (got: $_t165_out)"
    fi
    # The anchored probe's own semantics (#893 WO-A): a comment-only rc is
    # NOT "active" — the row must say not hooked (a comment never wired a
    # hook, and the old substring probe reported exactly that falsely).
    mkdir -p "$_t165_dir/comment"
    printf '# kit hook line: opencode-permissions-kit/sh/ddev-terminal.sh\n' >"$_t165_dir/comment/.bashrc"
    _t165_out=$(_t165_run dev "$_t165_dir" "$_t165_dir/comment" || true)
    if printf '%s' "$_t165_out" | grep -qF 'WARN|ddev() hook|not hooked — run' &&
        ! printf '%s' "$_t165_out" | grep -qF '|active|'; then
        pass "#893 WO-A: comment-only rc reports not hooked, never active"
    else
        fail "#893 WO-A: comment-only rc must report not hooked (got: $_t165_out)"
    fi
fi

# c) ddev-migrate: compound guard + elif — complete block
# The #946 join moved the guard's tail onto a continuation line — the
# start anchor matches the FIRST physical line (ending in &&).
_m165="$(sed -n '/^    _st_dml=/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_m165" | grep -qF 'ui_kv_warn "db dumps" "not checked — kit file sh/ddev-migrate.sh missing or unreadable (fix: sudo opk update)"'; then
    pass "#165: ddev-migrate block extractable (elif row present)"
else
    fail "#165: ddev-migrate block not extractable (anchor drift?)"
fi
_m165_dir=$(mktemp -d "$WORK/m165.XXXXXX")
_m165_run() {
    (
        _m165_user="$1"
        _m165_lib="$2"
        _m165_conf="$3"
        set -u
        set +e
        DEFAULT_USER="$_m165_user"
        LIBDIR="$_m165_lib"
        PROJECTS_CONF="$_m165_conf"
        _mig_root="$_m165_dir"
        _mig_dir="$_m165_dir"
        ui_kv_ok() { echo "OK|$1|$2"; }
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_detail() { echo "DETAIL|$1"; }
        # Self-sufficient harness (#402 a c2): the hoisted _st_dbdump_gap
        # definition comes from the lib itself, not from an unrelated
        # earlier leg's top-level sourcing — same pattern as _h165_run.
        eval "$SCAN_HELPERS"
        eval "$_m165"
        exit 0
    ) 2>&1
}
if [ -n "$_m165" ]; then
    _m165_out=$(_m165_run dev "$_m165_dir" "$_m165_dir/no-projects.conf" || true)
    if printf '%s' "$_m165_out" | grep -q '^WARN|db dumps|not checked — kit file sh/ddev-migrate.sh missing'; then
        pass "#165: missing ddev-migrate lib warns (counted)"
    else
        fail "#165: missing ddev-migrate lib must warn (got: $_m165_out)"
    fi
    _m165_out=$(_m165_run "" "$_m165_dir" "$_m165_dir/no-projects.conf" || true)
    if [ -z "$_m165_out" ]; then
        pass "#165: unstamped install stays row-free (migrate guard holds)"
    else
        fail "#165: unstamped install must not fire the migrate row (got: $_m165_out)"
    fi
    # control: lib present, its gap stub answers -> the guarded body
    # renders the real INCOMPLETE row (proves the check family ran)
    mkdir -p "$_m165_dir/sh"
    printf 'ddev_migrate_gap() { echo "1 2"; }\nddev_migrate_projects() { echo p1; echo p2; }\nddev_migrate_home() { echo "$1"; }\nddev_migrate_latest_dir() { :; }\n' >"$_m165_dir/sh/ddev-migrate.sh"
    printf '%s/root-a\n' "$_m165_dir" >"$_m165_dir/projects.conf"
    _m165_out=$(_m165_run dev "$_m165_dir" "$_m165_dir/projects.conf" || true)
    if printf '%s' "$_m165_out" | grep -q '^WARN|db dumps|INCOMPLETE — registry lists 2 project(s), only 1 dump(s) recorded$' &&
        ! printf '%s' "$_m165_out" | grep -q 'not checked'; then
        pass "#165: present ddev-migrate lib renders the gap check (control)"
    else
        fail "#165: ddev-migrate control broken (got: $_m165_out)"
    fi
fi

# d) ddev-hosts: readiness flag split + lib guard + elif
_h165pre="$(sed -n '/# Readiness split (issue #165):/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_h165pre" | grep -qF '[ -d /mnt/c ]' &&
    printf '%s' "$_h165pre" | grep -qF '[ -f /mnt/c/Windows/System32/drivers/etc/hosts ]' &&
    printf '%s' "$_h165pre" | grep -qF '[ -n "${DEFAULT_USER:-}" ]' &&
    printf '%s' "$_h165pre" | grep -qF 'id -u "$OPENCODE_USER"'; then
    pass "#165: hosts readiness block extractable, preconditions preserved verbatim"
else
    fail "#165: hosts readiness block not extractable (anchor drift?)"
fi
# The #946 join moved the guard's tail onto a continuation line — the
# start anchor matches the FIRST physical line (ending in &&).
_h165="$(sed -n '/^    _st_dhs=/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_h165" | grep -qF 'ui_kv_warn "hosts (win)" "not checked — kit file sh/ddev-hosts.sh missing or unreadable (fix: sudo opk update)"'; then
    pass "#165: hosts guard block extractable (flag + lib + elif row)"
else
    fail "#165: hosts guard block not extractable (anchor drift?)"
fi
_h165_dir=$(mktemp -d "$WORK/h165.XXXXXX")
_h165_run() {
    (
        _h165_ready="$1"
        _h165_lib="$2"
        _h165_conf="$3"
        set -u
        set +e
        _st_hosts_ready="$_h165_ready"
        LIBDIR="$_h165_lib"
        PROJECTS_CONF="$_h165_conf"
        ui_kv_ok() { echo "OK|$1|$2"; }
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_detail() { echo "DETAIL|$1"; }
        eval "$SCAN_HELPERS"
        eval "$_h165"
        exit 0
    ) 2>&1
}
if [ -n "$_h165" ]; then
    _h165_out=$(_h165_run true "$_h165_dir" "$_h165_dir/no-projects.conf" || true)
    if printf '%s' "$_h165_out" | grep -q '^WARN|hosts (win)|not checked — kit file sh/ddev-hosts.sh missing'; then
        pass "#165: ready host + missing ddev-hosts lib warns (counted)"
    else
        fail "#165: ready host + missing ddev-hosts lib must warn (got: $_h165_out)"
    fi
    _h165_out=$(_h165_run false "$_h165_dir" "$_h165_dir/no-projects.conf" || true)
    if [ -z "$_h165_out" ]; then
        pass "#165: unready host stays row-free (readiness split holds)"
    else
        fail "#165: unready host must not fire the hosts row (got: $_h165_out)"
    fi
    # control: lib present, project root with .ddev, stub answers ->
    # the guarded body renders its real missing-hosts row
    mkdir -p "$_h165_dir/sh" "$_h165_dir/root/p1/.ddev"
    printf 'ddev_hosts_missing() { echo "tld.example"; }\n' >"$_h165_dir/sh/ddev-hosts.sh"
    printf '%s/root\n' "$_h165_dir" >"$_h165_dir/projects.conf"
    _h165_out=$(_h165_run true "$_h165_dir" "$_h165_dir/projects.conf" || true)
    if printf '%s' "$_h165_out" | grep -qF "WARN|hosts (win)|$_h165_dir/root/p1: missing tld.example" &&
        printf '%s' "$_h165_out" | grep -q '^DETAIL|add: opk ddev-hosts-add tld.example$' &&
        ! printf '%s' "$_h165_out" | grep -q 'not checked'; then
        pass "#165: present ddev-hosts lib renders the hosts check (control)"
    else
        fail "#165: ddev-hosts control broken (got: $_h165_out)"
    fi
fi

# d3) hosts readiness CHAIN semantics (#199 a W2): the arms in d)
# inject _st_hosts_ready directly, and the /mnt/c file tests are
# host-fixed, so the chain's operator/sentinel semantics are pinned by
# EXECUTING the real uid condition — carved out of the real readiness
# line (the #196 sentinel-pin pattern), run with id stubs: flipping !=
# to = or dropping the || echo 1 sentinel turns arms red. The full
# chain is additionally executed once (any host): it must yield a
# boolean, never an error.
_h165r_cond="$(sed -n 's/^        \[ -n "${DEFAULT_USER:-}" \] && \(.*\); then$/\1/p' "$STATUS_CORE")"
if [ -n "$_h165r_cond" ] &&
    printf '%s' "$_h165r_cond" | grep -qF '[ "$(id -u)" != "$(id -u "$OPENCODE_USER" 2>/dev/null || echo 1)" ]'; then
    pass "#165: readiness uid condition extractable from the real chain line"
else
    fail "#165: readiness uid condition not extractable (anchor drift?)"
fi
_h165r_run() {
    (
        _h165r_myuid="$1"
        _h165r_ocuid="$2"
        set -u
        set +e
        OPENCODE_USER=opencode
        id() {
            [ "${1:-}" = "-u" ] || return 1
            if [ "$#" -eq 1 ]; then
                printf '%s\n' "$_h165r_myuid"
                return 0
            fi
            if [ "${2:-}" = "$OPENCODE_USER" ] && [ -n "$_h165r_ocuid" ]; then
                printf '%s\n' "$_h165r_ocuid"
                return 0
            fi
            return 1
        }
        if eval "$_h165r_cond"; then echo ready; else echo unready; fi
    ) 2>&1
}
if [ -n "$_h165r_cond" ]; then
    # operator pin: caller uid == agent uid (agent-side run) must NOT be
    # ready — a flipped != to = in status.sh fails exactly here.
    _h165r_out=$(_h165r_run 1000 1000 || true)
    if [ "$_h165r_out" = "unready" ]; then
        pass "#165: readiness uid condition: agent-uid run stays unready (!= executed)"
    else
        fail "#165: readiness uid condition: agent-uid must stay unready — != drifted? (got: $_h165r_out)"
    fi
    _h165r_out=$(_h165r_run 1000 1500 || true)
    if [ "$_h165r_out" = "ready" ]; then
        pass "#165: readiness uid condition: developer-uid run is ready (!= executed)"
    else
        fail "#165: readiness uid condition: developer-uid must be ready (got: $_h165r_out)"
    fi
    # sentinel pin: an unresolvable agent user resolves to uid 1, and a
    # developer-uid caller is ready — dropping || echo 1 fails here (the
    # half-empty test errors and reads as unready).
    _h165r_out=$(_h165r_run 1000 "" || true)
    if [ "$_h165r_out" = "ready" ]; then
        pass "#165: readiness uid condition: unresolvable agent user -> sentinel 1, developer ready"
    else
        fail "#165: readiness uid condition sentinel drifted (got: $_h165r_out)"
    fi
fi
# full-chain execution smoke (host-independent by design): the /mnt/c
# file tests answer whatever THIS host answers; the pin only asserts
# the chain still executes to a boolean under set -u.
_h165r_chain=$(
    (
        set -u
        set +e
        DEFAULT_USER=dev
        OPENCODE_USER=opencode
        eval "$_h165pre"
        printf '%s\n' "$_st_hosts_ready"
    ) 2>&1
) || true
case "$_h165r_chain" in
    true | false) pass "#165: readiness chain executes to a boolean (real block, set -u)" ;;
    *) fail "#165: readiness chain no longer executes cleanly (got: $_h165r_chain)" ;;
esac

# g) ddev-handover (#199 a W1): the resharde scan's lib guard is the
# same broken-kit class — developer-uid run + missing lib renders the
# counted row, agent-uid runs stay row-free, and a present lib runs the
# real scan (control). The harness runs from tests/, so the checkout-first
# candidate never exists and the deployed LIBDIR fixture decides.
_s165="$(sed -n '/^    _st_dhl=/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_s165" | grep -qF 'ui_kv_warn "ddev share" "not checked — kit file sh/ddev-handover.sh missing or unreadable (fix: sudo opk update)"'; then
    pass "#165: ddev-handover block extractable (elif row present)"
else
    fail "#165: ddev-handover block not extractable (anchor drift?)"
fi
_s165_dir=$(mktemp -d "$WORK/s165.XXXXXX")
_s165_run() {
    (
        _s165_myuid="$1"
        _s165_ocuid="$2"
        _s165_lib="$3"
        _s165_conf="$4"
        set -u
        set +e
        OPENCODE_USER=opencode
        LIBDIR="$_s165_lib"
        PROJECTS_CONF="$_s165_conf"
        id() {
            [ "${1:-}" = "-u" ] || return 1
            if [ "$#" -eq 1 ]; then
                printf '%s\n' "$_s165_myuid"
                return 0
            fi
            if [ "${2:-}" = "$OPENCODE_USER" ] && [ -n "$_s165_ocuid" ]; then
                printf '%s\n' "$_s165_ocuid"
                return 0
            fi
            return 1
        }
        ui_kv_ok() { echo "OK|$1|$2"; }
        ui_kv_warn() { echo "WARN|$1|$2"; }
        ui_detail() { echo "DETAIL|$1"; }
        eval "$SCAN_HELPERS"
        eval "$_s165"
        exit 0
    ) 2>&1
}
if [ -n "$_s165" ]; then
    _s165_out=$(_s165_run 1000 1500 "$_s165_dir" "$_s165_dir/no-projects.conf" || true)
    if printf '%s' "$_s165_out" | grep -q '^WARN|ddev share|not checked — kit file sh/ddev-handover.sh missing or unreadable'; then
        pass "#165: missing ddev-handover lib warns on developer-uid runs (counted)"
    else
        fail "#165: missing ddev-handover lib must warn (got: $_s165_out)"
    fi
    _s165_out=$(_s165_run 1000 1000 "$_s165_dir" "$_s165_dir/no-projects.conf" || true)
    if [ -z "$_s165_out" ]; then
        pass "#165: agent-uid run stays row-free (handover guard holds)"
    else
        fail "#165: agent-uid run must not fire the handover row (got: $_s165_out)"
    fi
    # control: lib present + a project root with .ddev, stub flags a gap
    # -> the guarded body renders the real share row (family ran)
    mkdir -p "$_s165_dir/sh" "$_s165_dir/root/proj/.ddev"
    printf 'ddev_reshare_needed() { return 0; }\n' >"$_s165_dir/sh/ddev-handover.sh"
    printf '%s/root\n' "$_s165_dir" >"$_s165_dir/projects.conf"
    _s165_out=$(_s165_run 1000 1500 "$_s165_dir" "$_s165_dir/projects.conf" || true)
    if printf '%s' "$_s165_out" | grep -qF "WARN|ddev share|$_s165_dir/root/proj/.ddev: group-write missing" &&
        ! printf '%s' "$_s165_out" | grep -q 'not checked'; then
        pass "#165: present ddev-handover lib renders the share scan (control)"
    else
        fail "#165: ddev-handover control broken (got: $_s165_out)"
    fi
fi

# g2) git floor row (#199 a W3): the Core git row must not vanish
# silently when neither resolution candidate delivers git_status_row —
# counted warn row at the call site; control with the helper defined
# renders its row and stays row-free.
_g165="$(sed -n '/^[[:space:]]*if command -v git_status_row >\/dev\/null 2>&1; then$/,/^    fi$/p' "$STATUS_CORE")"
if printf '%s' "$_g165" | grep -qF 'ui_kv_warn "git" "not checked — kit file sh/git-check.sh missing, outdated or unreadable (fix: sudo opk update)"'; then
    pass "#165: git-floor fallback block extractable (helper check + counted row)"
else
    fail "#165: git-floor fallback block not extractable (anchor drift?)"
fi
if [ -n "$_g165" ]; then
    _g165_out=$(
        (
            set -u
            set +e
            ui_kv_warn() { echo "WARN|$1|$2"; }
            ui_kv_ok() { echo "OK|$1|$2"; }
            eval "$_g165"
            exit 0
        ) 2>&1
    ) || true
    if printf '%s' "$_g165_out" | grep -q '^WARN|git|not checked — kit file sh/git-check.sh missing'; then
        pass "#165: undefined git_status_row renders the counted fallback row"
    else
        fail "#165: undefined git_status_row must warn (got: $_g165_out)"
    fi
    _g165_out=$(
        (
            set -u
            set +e
            git_status_row() { echo "OK|git|2.39.0 — ok (>= 2.30 tested floor)"; }
            ui_kv_warn() { echo "WARN|$1|$2"; }
            ui_kv_ok() { echo "OK|$1|$2"; }
            eval "$_g165"
            exit 0
        ) 2>&1
    ) || true
    if printf '%s' "$_g165_out" | grep -q '^OK|git|' &&
        ! printf '%s' "$_g165_out" | grep -q '^WARN|'; then
        pass "#165: defined git_status_row renders its row, no fallback (control)"
    else
        fail "#165: git-floor control broken (got: $_g165_out)"
    fi
fi

# e) verdict/exit leg (L1: observe the way production does) — the row
# must COUNT through the real ui.sh into the real summary block: full
# mode renders it and exits 2; --short mutes the row but keeps the
# count, printing only the verdict line, exit 2 (issue #158 contract).
_a165v_dir=$(mktemp -d "$WORK/a165v.XXXXXX")
_a165v_rc=0
_a165v_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        STATUS_SHORT=false
        LIBDIR="$_a165v_dir"
        eval "$_a165"
        eval "$SUMMARY_BLOCK"
    ) 2>&1
) || _a165v_rc=$?
if [ "$_a165v_rc" = "2" ] &&
    printf '%s' "$_a165v_out" | grep -q 'advisories database' &&
    printf '%s' "$_a165v_out" | grep -q '1 warning(s)'; then
    pass "#165: full mode counts the row (warning verdict, exit 2)"
else
    fail "#165: full mode must count the row into exit 2 (rc=$_a165v_rc out=$_a165v_out)"
fi
_a165v_rc=0
_a165v_out=$(
    (
        set -u
        set +e
        . "$UI_LIB"
        UI_SILENT=1
        STATUS_SHORT=true
        LIBDIR="$_a165v_dir"
        eval "$_a165"
        eval "$SUMMARY_BLOCK"
    ) 2>&1
) || _a165v_rc=$?
if [ "$_a165v_rc" = "2" ] &&
    printf '%s' "$_a165v_out" | grep -q "1 warning(s) — run 'opk status' for the full report" &&
    ! printf '%s' "$_a165v_out" | grep -q 'advisories database'; then
    pass "#165: --short mutes the row but counts it (one verdict line, exit 2)"
else
    fail "#165: --short must count silently and exit 2 (rc=$_a165v_rc out=$_a165v_out)"
fi

# f) keep-as-is sites, class-set pin (issue #165 spec, #199 a W5):
# log.sh stays a silent best-effort audit line — it may not grow a row
# of this class (over-sweep would fire for legitimate optional states).
# wsl-browser-bridge was this class's second keep-as-is site until
# issue #1052 reversed that decision: its red rows mislabeled a
# mode-damaged lib as a wsl.conf/carrier problem and sent the operator
# to the consent-gated wsl.conf, so the bridge verdict now owns a
# not-checked arm of exactly this wording instead.
# Hardened from two exact strings to the full class set: the
# "kit file sh/<name>.sh missing" rows in status-core.sh must be EXACTLY
# the broken-kit sites — any over-sweep with this wording, any file,
# fails with the actual set printed (a growing set is a deliberate
# ratchet edit: extend _k165_want alongside the new site; update-check
# joined with issue #358, git-protection-core with #764,
# git-heal-core with #777 review a S3, wsl-browser-bridge with #1052).
_k165_want='kit file sh/ddev-handover.sh missing
kit file sh/ddev-hosts.sh missing
kit file sh/ddev-migrate.sh missing
kit file sh/ddev-terminal.sh missing
kit file sh/git-check.sh missing
kit file sh/git-heal-core.sh missing
kit file sh/git-protection-core.sh missing
kit file sh/update-check.sh missing
kit file sh/wsl-browser-bridge.sh missing'
_k165_got="$(grep -o 'kit file sh/[a-z0-9-]*\.sh missing' "$STATUS_CORE" | LC_ALL=C sort -u)"
if [ "$_k165_got" = "$_k165_want" ]; then
    pass "#165: missing-lib rows are exactly the broken-kit sites (log keeps its design)"
else
    fail "#165: missing-lib row set drifted (got: $(printf '%s' "$_k165_got" | tr '\n' ';'))"
fi

# h) browser bridge verdict (issue #1052): the wsl2 carrier arms render
# from probes the unsourced bridge lib cannot supply — the OLD chain
# fell through to the unprobed "stand-in only — no wsl.conf carrier"
# mislabel whenever the lib was missing, unreadable, or skipped by the
# advisories source gate AND the opencode version was unknown or not
# proven safe (a proven-safe version rendered the
# not-needed green ahead of it, then as now — pinned by arm 5 below);
# the mislabel's remedy pointed at the consent-gated wsl.conf instead
# of re-deploying the lib. The not-checked
# arm — gated on the carrier probe's PRESENCE, so every skip cause
# that survives the source reaches it (a present copy whose content
# lacks the probe routes here too: truncated or pre-#968 vintage,
# "outdated" in the row's wording) — replaces that mislabel; the
# stand-in-absent shape
# keeps its red "missing" verdict (proven without the lib) and the
# carrier-probed shapes keep their rows. Behavioral per arm over the
# extracted verdict chain; the sourcing seam the chain depends on is
# the #968 W12 order pin in test-status-core.sh.
_b1052="$(sed -n '/^            if \[ "\$_st_bridge_unneeded" -eq 1 \]; then$/,/^            fi$/p' "$STATUS_CORE")"
if printf '%s' "$_b1052" | grep -qF 'elif [ -x "$LIBDIR/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" ] &&' &&
    printf '%s' "$_b1052" | grep -qF '! command -v browser_bridge_carrier_present >/dev/null 2>&1; then' &&
    printf '%s' "$_b1052" | grep -qF 'ui_kv_warn "browser bridge" "not checked' &&
    printf '%s' "$_b1052" | grep -qF 'kit file sh/wsl-browser-bridge.sh missing,""'; then
    pass "#1052: bridge not-checked arm extractable (presence gate + counted row)"
else
    fail "#1052: bridge not-checked arm not extractable (anchor drift?)"
fi
_b1052_run() {
    (
        ui_kv_ok() { printf 'OK|%s|%s\n' "$1" "$2"; }
        ui_kv_warn() { printf 'WARN|%s|%s\n' "$1" "$2"; }
        ui_kv_bad() { printf 'BAD|%s|%s\n' "$1" "$2"; }
        ui_detail() { printf 'DET|%s\n' "$1"; }
        LIBDIR="$1"
        eval "$2"
        eval "$_b1052"
    )
}
_b1052_dir=$(mktemp -d "$WORK/b1052.XXXXXX")
_b1052_si="$_b1052_dir/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
mkdir -p "$(dirname "$_b1052_si")"
: >"$_b1052_si"
chmod 755 "$_b1052_si"
_b1052_empty=$(mktemp -d "$WORK/b1052e.XXXXXX")
# arm 1 — the issue's trigger: stand-in present, carrier probe absent
_b1052_out=$(_b1052_run "$_b1052_dir" '_st_bridge_unneeded=0' || true)
if printf '%s' "$_b1052_out" | grep -q 'not checked — kit file sh/wsl-browser-bridge.sh missing, outdated or unreadable (fix: sudo opk update)' &&
    ! printf '%s' "$_b1052_out" | grep -q 'wsl.conf'; then
    pass "#1052: unsourced bridge lib renders the counted not-checked row (no carrier mislabel)"
else
    fail "#1052: unsourced lib must render the not-checked row, not the mislabel (got: $_b1052_out)"
fi
# arm 2 — control: probe loaded, carrier present keeps the green
_b1052_out=$(_b1052_run "$_b1052_dir" '_st_bridge_unneeded=0
browser_bridge_carrier_present() { return 0; }' || true)
if printf '%s' "$_b1052_out" | grep -q '^OK|browser bridge|deployed (opencode logins survive the hardened mount)'; then
    pass "#1052: carrier probe present keeps the deployed green (control)"
else
    fail "#1052: deployed control must hold (got: $_b1052_out)"
fi
# arm 3 — control: probe loaded, carrier genuinely absent keeps the
# stand-in row — its claim is now probed, never assumed
_b1052_out=$(_b1052_run "$_b1052_dir" '_st_bridge_unneeded=0
browser_bridge_carrier_present() { return 1; }' || true)
if printf '%s' "$_b1052_out" | grep -q '^BAD|browser bridge|stand-in only — no wsl.conf carrier' &&
    ! printf '%s' "$_b1052_out" | grep -q 'not checked'; then
    pass "#1052: probed carrier-absent keeps the stand-in row (control)"
else
    fail "#1052: carrier-absent control must keep the stand-in row (got: $_b1052_out)"
fi
# arm 4 — stand-in absent, probe absent: the red "missing" verdict is
# proven without the lib and must not be swallowed by the not-checked row
_b1052_out=$(_b1052_run "$_b1052_empty" '_st_bridge_unneeded=0' || true)
if printf '%s' "$_b1052_out" | grep -q "^BAD|browser bridge|missing — 'console login'/'auth login' fails" &&
    ! printf '%s' "$_b1052_out" | grep -q 'not checked'; then
    pass "#1052: stand-in-absent keeps the red missing verdict (proven without the lib)"
else
    fail "#1052: stand-in-absent must keep the missing verdict (got: $_b1052_out)"
fi
# arm 5 — control: the not-needed green (advisories-derived, no bridge
# lib involved) stays ahead of the lib gate
_b1052_out=$(_b1052_run "$_b1052_dir" '_st_bridge_unneeded=1
ADV_VER=2.0.32' || true)
if printf '%s' "$_b1052_out" | grep -q '^OK|browser bridge|not needed — opencode 2.0.32 ships a WSL-safe opener' &&
    ! printf '%s' "$_b1052_out" | grep -q 'not checked'; then
    pass "#1052: not-needed green stays ahead of the lib gate (control)"
else
    fail "#1052: not-needed control must hold (got: $_b1052_out)"
fi

# id-probe sentinel value (#196 a T2): `|| echo 1` must yield exactly "1"
# for an unresolvable developer — `|| true` (empty uid) keeps every branch
# pin above green while silently re-arming the uid-0 defect row for ghosts.
_st_line="$(grep '^ *_st_dev_uid=' "$STATUS_CORE" | head -1)"
if [ -n "$_st_line" ]; then
    _rc=0
    _out=$(
        (
            DEFAULT_USER="hk-stval"
            export DEFAULT_USER
            id() { return 1; }
            eval "$_st_line"
            printf '%s\n' "${_st_dev_uid:-}"
        )
    ) || _rc=$?
    if [ "$_rc" -eq 0 ] && [ "$_out" = "1" ]; then
        pass "status.sh id probe: unresolvable developer resolves to sentinel 1 (executed)"
    else
        fail "status.sh id probe: unresolvable developer resolves to sentinel 1 (rc=$_rc out=$_out)"
    fi
else
    fail "status.sh id probe line extractable from status.sh"
fi

# --- upstream "unavailable" row is uncounted (0.0.48b W3, #211 a F8) -----------
# The row the caller cannot judge (offline/blocked/python3-less) used to
# be a counted ui_kv_warn: every air-gapped host exited 2 forever — the
# exact "green unattainable, cron alert worthless" case the file's own
# W3 rule names. Extract the real three-arm block and drive it: the
# unknown arm must render as a plain (uncounted) row; a REAL finding
# (new advisories) must still count as a warn.
_f8_block="$(sed -n '/^            if \[ -n "\$ADV_NEW" \]; then$/,/^            fi$/p' "$STATUS_CORE")"
if [ -n "$_f8_block" ]; then
    pass "upstream verdict block extractable from status.sh (#211 a F8)"
    _f8_run() {
        (
            ADV_NEW="$1"
            ADV_PARSE_OK=false
            ui_kv() { echo "kv: $*"; }
            ui_kv_ok() { echo "kvok: $*"; }
            ui_kv_warn() { echo "kvwarn: $*"; }
            ui_detail() { :; }
            eval "$_f8_block"
        ) 2>&1
    }
    _out=$(_f8_run "") || true
    if printf '%s' "$_out" | grep -q 'kv: upstream unknown' &&
        ! printf '%s' "$_out" | grep -q 'kvwarn:'; then
        pass "unavailable arm: plain uncounted row, no warn bump (#211 a F8)"
    else
        fail "unavailable arm: plain uncounted row, no warn bump (out=$_out)"
    fi
    _out=$(_f8_run "GHSA-test-1") || true
    if printf '%s' "$_out" | grep -q 'kvwarn: upstream'; then
        pass "new-advisory arm still a counted warn (#211 a F8)"
    else
        fail "new-advisory arm still a counted warn (out=$_out)"
    fi
else
    fail "upstream verdict block extractable from status.sh (#211 a F8)"
fi

# --- set -u survives unset USER + DEFAULT_USER (#211 a F9, #1047 value flip) ------
# ${DEFAULT_USER:-$USER} aborted status.sh with rc 2 under set -u when
# both were unset (cron/timer env + conf without the stamp) — the rc
# the contract defines as "warnings only", printed over NO verdict at
# all. Extract the real probe lines and run them with both unset:
# rc must be 0. The degraded value is the EMPTY home (#1047 — the old
# "/home/" fallback is gone; the skip row renders the empty chain).
# Hermetic — the host's install.conf never runs (0.0.46a F2 class).
_f9_lines="$(sed -n '/^        _oc_home=\$(getent passwd/p' "$STATUS_CORE")"
if [ -n "$_f9_lines" ]; then
    pass "_oc_home probe lines extractable from status.sh (#211 a F9)"
    _f9_rc=0
    _f9_out=$(env -u USER sh -c '
        set -u; unset DEFAULT_USER 2>/dev/null || true
        eval "$1"; printf "home=[%s]" "$_oc_home"' sh "$_f9_lines" 2>&1) || _f9_rc=$?
    if [ "$_f9_rc" -eq 0 ] && printf '%s' "$_f9_out" | grep -qF 'home=[]'; then
        pass "both unset: no set -u abort, degraded value is the empty home (#211 a F9, #1047)"
    else
        fail "both unset: no set -u abort, degraded home (rc=$_f9_rc out=$_f9_out)"
    fi
else
    fail "_oc_home probe lines extractable from status.sh (#211 a F9)"
fi

# --- F25: unjudgeable probes render as uncounted unknowns (#211 a F25) ------------
# Both blocks used the probe's fallback glyph ("?") inside a COUNTED
# verdict: a failed /proc read printed ui_kv_bad "(? > 80)" (false
# alarm), a failed stat printed ui_kv_ok "restricted (mode ?)" (false
# green). Extract both real blocks, drive them with failing probes.
_f25_ports="$(sed -n '/^    port_start=\$(cat \/proc\/sys\/net\/ipv4\/ip_unprivileged_port_start/,/^    fi$/p' "$STATUS_CORE")"
if [ -n "$_f25_ports" ]; then
    F25P=$(mktemp -d)
    mkdir -p "$F25P/bin"
    printf '#!/bin/sh\nexit 1\n' >"$F25P/bin/cat"
    chmod +x "$F25P/bin/cat"
    _f25_sh="$(command -v sh)"
    _out=$(PATH="$F25P/bin" "$_f25_sh" -c '
        ui_kv()     { echo "kv: $*"; }
        ui_kv_ok()  { echo "kvok: $*"; }
        ui_kv_bad() { echo "kvbad: $*"; }
        ui_detail() { :; }
        eval "$1"
    ' sh "$_f25_ports" 2>&1) || true
    rm -rf "$F25P"
    if printf '%s' "$_out" | grep -q 'kv: router ports unknown' &&
        ! printf '%s' "$_out" | grep -q 'kvbad:'; then
        echo "  ${GREEN}PASS${NC}  unreadable port_start: uncounted unknown, no false alarm (#211 a F25)"
        passed=$((passed + 1))
    else
        echo "  ${RED}FAIL${NC}  unreadable port_start: uncounted unknown (out=$_out)"
        failures=$((failures + 1))
    fi
else
    echo "  ${RED}FAIL${NC}  F25 ports block extractable"
    failures=$((failures + 1))
fi
_f25_mnt="$(sed -n '/^        mnt_mode=\$(stat -c %a \/mnt\/c/,/^        fi$/p' "$STATUS_CORE")"
if [ -n "$_f25_mnt" ]; then
    F25=$(mktemp -d)
    mkdir -p "$F25/bin"
    printf '#!/bin/sh\nexit 1\n' >"$F25/bin/stat"
    chmod +x "$F25/bin/stat"
    _f25_sh="$(command -v sh)"
    _out=$(PATH="$F25/bin" "$_f25_sh" -c '
        ui_kv()     { echo "kv: $*"; }
        ui_kv_ok()  { echo "kvok: $*"; }
        ui_kv_warn(){ echo "kvwarn: $*"; }
        ui_kv_bad() { echo "kvbad: $*"; }
        ui_detail() { :; }
        eval "$1"
    ' sh "$_f25_mnt" 2>&1) || true
    if printf '%s' "$_out" | grep -q 'kv: /mnt/c unknown' &&
        ! printf '%s' "$_out" | grep -q 'kvok:.*mode ?'; then
        echo "  ${GREEN}PASS${NC}  failing /mnt/c stat: uncounted unknown, no false green (#211 a F25)"
        passed=$((passed + 1))
    else
        echo "  ${RED}FAIL${NC}  failing /mnt/c stat: uncounted unknown (out=$_out)"
        failures=$((failures + 1))
    fi
    rm -rf "$F25"
else
    echo "  ${RED}FAIL${NC}  F25 mnt block extractable"
    failures=$((failures + 1))
fi

# --- issue #210: live progress for the project-root scans ------------------------
# The ddev share scan and the Windows hosts scan walk every registered
# root with find — minutes in complete silence on a WSL host with many
# git projects and a cold page cache (the report froze right after the
# "ddev settings" row). Both sites now run through _st_ddev_scan with
# _st_progress_tee in the pipeline — the fs-baseline live-counter
# pattern (issue #14), tuned for a report: found-count + elapsed line
# on a terminal, erased at EOF, byte-identical output everywhere else.
# Pins: tee passthrough verbatim (a progress display must never corrupt
# the scan it reports on), the three fallback paths keep the exact
# bytes of the pre-#210 bare find, a terminal sees the live line AND
# its erase, --short never does, and both scan sites call the helper.
# NOT pinned (documented): a killed find mid-walk truncates the scan
# list silently — unchecked rc is the pre-#210 behavior of the bare
# find (parity, not a new fail-soft spot).
# Since the #346 wave-1 move the helpers are top-level definitions in the
# section lib — the structural checks read the lib file directly.
if grep -q '^_st_progress_tee() {' "$STATUS_CORE" &&
    grep -q '^_st_ddev_scan() {' "$STATUS_CORE"; then
    pass "#210: scan helpers present in sh/status-core.sh"
else
    fail "#210: scan helpers not found in the section lib (anchor drift?)"
fi
if live_src "$STATUS_CORE" | grep -qF '_st_ddev_scan "ddev share: scanning $_st_rootshow" "$_st_root" "$_st_share_list"' &&
    live_src "$STATUS_CORE" | grep -qF '_st_ddev_scan "win hosts: scanning $_st_rootshow" "$_st_root" "$_st_hosts_list"' &&
    ! grep -qE 'find "\$_st_root" .* -name \.ddev' "$STATUS" "$STATUS_CORE"; then
    pass "#210: both scan sites run through the shared helper (emitter sweep)"
else
    fail "#210: a scan site bypasses _st_ddev_scan (sweep incomplete)"
fi

# Fixture: two projects plus one pruned .ddev per prune class — the
# reference file is the PRE-#210 bare find, verbatim.
T210="$WORK/t210-tree"
mkdir -p "$T210/p1/.ddev" "$T210/p1/vendor/pkg/.ddev" "$T210/p1/node_modules/x/.ddev" \
    "$T210/p1/testdata/f/.ddev" "$T210/p1/sub/.git/.ddev" "$T210/p2/.ddev" \
    "$T210/p2/deep/nested/.ddev"
find "$T210" \( -type d \( -name vendor -o -name node_modules -o -name testdata \
    -o -name .git \) \) -prune \
    -o -type d -name .ddev -prune -print 2>/dev/null >"$WORK/t210-ref.txt"
if [ "$(grep -c . "$WORK/t210-ref.txt")" = "3" ]; then
    pass "#210: fixture has exactly the 3 unpruned .ddev trees"
else
    fail "#210: fixture prune expectation broken ($(grep -c . "$WORK/t210-ref.txt") trees)"
fi

# 1) non-tty run: byte-identical scan list, zero stderr bytes
T210_ERR="$WORK/t210.err"
(
    eval "$SCAN_HELPERS"
    _st_ddev_scan "ddev share: scanning $T210" "$T210" "$WORK/t210-new.txt"
) 2>"$T210_ERR"
if cmp -s "$WORK/t210-ref.txt" "$WORK/t210-new.txt" && [ ! -s "$T210_ERR" ]; then
    pass "#210: non-tty run: scan bytes identical, stderr empty (logs/cron unchanged)"
else
    fail "#210: non-tty run must be byte-identical and silent"
fi

# 2) python3-less host (L1: the new gate must degrade to the FULL scan,
#    never to a skipped one) — hermetic bin with find/tr only
T210_BIN="$WORK/t210-bin"
mkdir -p "$T210_BIN"
for _t210_t in find tr; do
    ln -s "$(command -v "$_t210_t")" "$T210_BIN/$_t210_t"
done
(
    eval "$SCAN_HELPERS"
    PATH="$T210_BIN"
    export PATH
    _st_ddev_scan "ddev share: scanning $T210" "$T210" "$WORK/t210-nopy.txt"
) 2>"$T210_ERR"
if cmp -s "$WORK/t210-ref.txt" "$WORK/t210-nopy.txt" && [ ! -s "$T210_ERR" ]; then
    pass "#210: python3-less host: fallback scan stays complete (L1 fail-soft observed)"
else
    fail "#210: python3-less host must scan identically (L1)"
fi

# 3) tee contract: the NUL stream passes through VERBATIM — a progress
#    display must never corrupt the scan it reports on
printf 'a\0b\0c\0d' >"$WORK/t210-in.bin"
(
    eval "$SCAN_HELPERS"
    _st_progress_tee "label-t210" <"$WORK/t210-in.bin" >"$WORK/t210-out.bin"
) 2>"$T210_ERR"
if cmp -s "$WORK/t210-in.bin" "$WORK/t210-out.bin" && [ ! -s "$T210_ERR" ]; then
    pass "#210: progress tee passes scan bytes through verbatim"
else
    fail "#210: progress tee corrupted the scan stream"
fi

# 4) terminal run (pty): the live line draws (label + "found,"), the
#    erase run (76 spaces, longer than any draw pad with this label)
#    follows, the scan list stays byte-identical, and output after the
#    scan continues cleanly. The first frame is drawn synchronously
#    before any byte is pumped, so "found," is deterministic even on an
#    instant scan; later frames may carry a live count (race, not
#    asserted).
#    (#745) The label is FIXED-LENGTH, deliberately decoupled from the
#    scan root: a label embedding "$T210" grows with TMPDIR, and the
#    draw truncates over-76 lines from the left ("  …" + the last 73
#    bytes) — a long TMPDIR evicted the "scanning" prefix from the raw
#    capture and reddened exactly this pin (deterministic red, wrong
#    environmental attribution during #741). Fixed label => green under
#    any TMPDIR; the truncation boundary is 4b's own pin (its
#    deliberately over-long label), and the no-leader leg below makes 4
#    and 4b complements: 4 = short label draws fully, 4b = over-long
#    label truncates.
export SCAN_HELPERS
cat >"$WORK/t210-pty.sh" <<EOF
eval "\$SCAN_HELPERS"
_st_ddev_scan "ddev share: scanning t210" "$T210" "$WORK/t210-pty.txt"
echo "SCAN-FINISHED"
EOF
script -qec "sh $WORK/t210-pty.sh" /dev/null >"$WORK/t210-pty.raw" 2>&1
if grep -aq "found," "$WORK/t210-pty.raw" &&
    grep -aq "scanning" "$WORK/t210-pty.raw" &&
    ! grep -aq "$(printf '\342\200\246')" "$WORK/t210-pty.raw" &&
    grep -aq "SCAN-FINISHED" "$WORK/t210-pty.raw" &&
    grep -aqE ' {70,}' "$WORK/t210-pty.raw" &&
    cmp -s "$WORK/t210-ref.txt" "$WORK/t210-pty.txt"; then
    pass "#210: terminal run: live line + erase, scan bytes identical"
else
    fail "#210: terminal run must show the live line and stay byte-identical"
fi
# 4b) a >76-char label truncates with a leader instead of wrapping the
#     tty line (the tail carries — the path end matters more than the
#     prefix). Separate driver: truncation drops "scanning" from the
#     drawn line, so the label assertions above cannot run against it.
cat >"$WORK/t210-trunc.sh" <<EOF
eval "\$SCAN_HELPERS"
_st_ddev_scan "ddev share: scanning $T210/p2/very/deep/nested/path/to/a/long/root" \
    "$T210" "$WORK/t210-trunc.txt"
echo "SCAN-FINISHED"
EOF
script -qec "sh $WORK/t210-trunc.sh" /dev/null >"$WORK/t210-trunc.raw" 2>&1
if grep -aq "found," "$WORK/t210-trunc.raw" &&
    grep -aq "long/root" "$WORK/t210-trunc.raw" &&
    grep -aq "$(printf '\342\200\246')" "$WORK/t210-trunc.raw" &&
    cmp -s "$WORK/t210-ref.txt" "$WORK/t210-trunc.txt"; then
    pass "#210: over-long labels truncate with a leader, keep the path tail"
else
    fail "#210: label truncation broken (>76-char label)"
fi

# 5) --short (UI_SILENT) on a terminal: no live line at all — the
#    one-line discipline holds even where drawing would be possible.
#    (#745) Fixed label for the same reason as pin 4: with a
#    TMPDIR-length label the truncated draw would lack "scanning" even
#    when UI_SILENT leaked, making that negative leg vacuous.
cat >"$WORK/t210-silent.sh" <<EOF
eval "\$SCAN_HELPERS"
UI_SILENT=1 _st_ddev_scan "ddev share: scanning t210" "$T210" "$WORK/t210-sil.txt"
echo "SCAN-FINISHED"
EOF
script -qec "sh $WORK/t210-silent.sh" /dev/null >"$WORK/t210-sil.raw" 2>&1
if ! grep -aq "found," "$WORK/t210-sil.raw" &&
    ! grep -aq "scanning" "$WORK/t210-sil.raw" &&
    grep -aq "SCAN-FINISHED" "$WORK/t210-sil.raw" &&
    cmp -s "$WORK/t210-ref.txt" "$WORK/t210-sil.txt"; then
    pass "#210: UI_SILENT (--short) draws nothing on a terminal either"
else
    fail "#210: UI_SILENT must never draw the progress line"
fi

# 5b) (#244 c S3) interpreter-stderr transparency on the degrade paths:
#     a present-but-broken python3 names its problem (probe, advisory
#     feed, scan parser) while every EXPECTED failure stays silent —
#     the empty/warn output contracts are untouched. Line-shape pins
#     first (re-adding a stderr discard goes red), behavior after.
#     (#713) The three line-shape pins are rc-mapped (check_absent
#     semantics, multi-file): grep rc 2 — a vanished/unreadable pinned
#     file — fails loud instead of falling into the pass arm and
#     greening the pin over zero inspected bytes. The greps stay BARE
#     (un-ridden) on purpose: a commented-out forbidden line should
#     keep counting (conventions.md "Source-counting pins").
_s3a_rc=0
grep -qF "import sys, threading, time' >/dev/null 2>&1" \
    "$STATUS" "$STATUS_CORE" "$GIT_HEAL_CORE" || _s3a_rc=$?
case "$_s3a_rc" in
    0) fail "#244 c S3: probe must not discard interpreter stderr (2>&1 found)" ;;
    1) pass "#244 c S3: probe no longer discards interpreter stderr" ;;
    *) fail "#244 c S3: grep rc $_s3a_rc — pinned file missing/unreadable, fails loud (#713)" ;;
esac
_s3b_rc=0
grep -qF 'or ""))'"'"' 2>/dev/null); then' "$STATUS" "$STATUS_CORE" || _s3b_rc=$?
case "$_s3b_rc" in
    0) fail "#244 c S3: advisory parse must not discard interpreter stderr" ;;
    1) pass "#244 c S3: advisory parse no longer discards interpreter stderr" ;;
    *) fail "#244 c S3: grep rc $_s3b_rc — pinned file missing/unreadable, fails loud (#713)" ;;
esac
# Absence pin in rc-mapped shape: the leak-scan parser must NOT discard
# its stderr — a commented-out forbidden line SHOULD keep counting
# (conventions.md "Source-counting pins"), bare by design; a vanished
# pinned file fails loud instead of passing as absent (#713).
_s3c_rc=0
grep -qF 'python3 "$PARSER" "$SCAN_CFG" 2>/dev/null' "$STATUS" "$STATUS_CORE" || _s3c_rc=$?
case "$_s3c_rc" in
    0) fail "#244 c S3: leak-scan parser must not discard its diagnostic stderr" ;;
    1) pass "#244 c S3: leak-scan parser no longer discards its diagnostic stderr" ;;
    *) fail "#244 c S3: grep rc $_s3c_rc — pinned file missing/unreadable, fails loud (#713)" ;;
esac
# Probe behavior, on a real tty (the probe only runs on the tty path):
# the shim's diagnostic must appear in the terminal transcript while
# the scan output stays byte-identical to the reference — the scan
# never depends on its progress display. The diagnostic literal
# lives in a variable — consuming grep lines quoting it inline used
# to chain into the sandbox scanner's raw-line rm-suffix pattern,
# via the word-final rm in 'platform' (#244 c S1; the definition
# line is clean). Check 3 carries a left word boundary since #913,
# so the inline shape is clean now; the variable form stays.
C244DIAG='platform independent libraries'
mkdir -p "$WORK/t244c-noisy"
printf '#!/bin/sh\necho "%s" >&2\nexit 9\n' "$C244DIAG" >"$WORK/t244c-noisy/python3"
chmod +x "$WORK/t244c-noisy/python3"
cat >"$WORK/t244c-pty.sh" <<EOF
eval "\$SCAN_HELPERS"
UI_SILENT=0 _st_ddev_scan "c244: scanning $T210" "$T210" "$WORK/t244c-out.txt"
echo "SCAN-FINISHED"
EOF
script -qec "PATH=\"$WORK/t244c-noisy:\$PATH\" sh $WORK/t244c-pty.sh" /dev/null >"$WORK/t244c.raw" 2>&1
if grep -aqF "$C244DIAG" "$WORK/t244c.raw" &&
    grep -aq "SCAN-FINISHED" "$WORK/t244c.raw" &&
    cmp -s "$WORK/t210-ref.txt" "$WORK/t244c-out.txt"; then
    pass "#244 c S3: status probe surfaces a broken interpreter's diagnostic (tty path)"
else
    fail "#244 c S3: status probe must pass interpreter stderr through on a terminal"
fi
# Advisory behavior — the shipped program, extracted, keeps its
# contract: garbage in -> rc 1, SILENT (the except path is the
# expected failure; the passthrough must not add noise to it).
C244ADVPGM="$(sed -n "/if ADV_IDS=\$(printf/,/); then\$/p" "$STATUS_CORE" |
    sed "1s/^.*python3 -I -c '//" | sed "\$s/'[[:space:]]*); then\$//")"
if printf 'not json' | python3 -c "$C244ADVPGM" >/dev/null 2>"$WORK/t244c-adv.err"; then
    fail "#244 c S3: advisory program must reject an unparseable feed (rc 1)"
elif [ ! -s "$WORK/t244c-adv.err" ]; then
    pass "#244 c S3: advisory parse fails SILENT on an unparseable feed (expected path)"
else
    fail "#244 c S3: advisory parse must stay silent on expected failures (err=$(cat "$WORK/t244c-adv.err"))"
fi
# Leak-scan parser behavior: a broken config surfaces the parser's own
# clean error line (not a traceback) — that is what now passes through.
C244PARSER="$(dirname "$STATUS_CORE")/../py/jsonc-parser.py"
printf 'not json at all\n' >"$WORK/t244c-bad.jsonc"
C244PRC=0
python3 "$C244PARSER" "$WORK/t244c-bad.jsonc" >/dev/null 2>"$WORK/t244c-par.err" || C244PRC=$?
if [ "$C244PRC" -ne 0 ] && grep -q 'Error' "$WORK/t244c-par.err" &&
    ! grep -q 'Traceback' "$WORK/t244c-par.err"; then
    pass "#244 c S3: leak-scan parser failure prints a clean diagnostic (no traceback)"
else
    fail "#244 c S3: parser diagnostic shape (rc=$C244PRC err=$(cat "$WORK/t244c-par.err"))"
fi

# 3b) (#221 a W11) multi-chunk verbatim passthrough: ~2.5 MB — several
#     read1 chunks with NULs inside each and a NUL-less tail. read1 must
#     forward byte-for-byte across chunk boundaries (reorder/drop reds
#     the cmp; a single-chunk 7-byte probe cannot see this class).
T210_BIG="$WORK/t210-big.bin"
python3 -c 'import sys
buf = b"".join((b"chunk%d" % i) * 70000 + b"\0" for i in range(5)) + b"tail-no-nul"
sys.stdout.buffer.write(buf)' >"$T210_BIG"
(
    eval "$SCAN_HELPERS"
    _st_progress_tee "label-big" <"$T210_BIG" >"$WORK/t210-big-out.bin"
) 2>"$T210_ERR"
if cmp -s "$T210_BIG" "$WORK/t210-big-out.bin" && [ ! -s "$T210_ERR" ]; then
    pass "#221: multi-chunk (2.5 MB) stream passes through verbatim"
else
    fail "#221: multi-chunk passthrough corrupted the scan stream"
fi

# 3c) (#221 a W1) counter timeliness: records available at t=0, EOF at
#     t=2 — the 0:01 frame must already carry "3 found". A full-buffer
#     read starves the counter (every frame "0 found" until EOF); read1
#     returns available bytes at once. 1 s of margin on both sides of
#     the 0:01 draw makes this deterministic, not a race.
cat >"$WORK/t210-w1.sh" <<EOF
eval "\$SCAN_HELPERS"
( printf 'a\0b\0c\0'; sleep 2 ) | _st_progress_tee "w1pin" > /dev/null
EOF
script -qec "sh $WORK/t210-w1.sh" /dev/null >"$WORK/t210-w1.raw" 2>&1
if grep -aq 'w1pin — 3 found, 0:01' "$WORK/t210-w1.raw"; then
    pass "#221: found-counter engages mid-stream (read1, not buffered read)"
else
    fail "#221: counter starved — frames show 0 found while records flow"
fi

# 4c) (#221 a W2) join latency: an instant scan must not pay the
#     ticker's second — Event.set wakes the wait, bool+sleep made join()
#     sit out the full sleep (>= 1 s floor, measured 1014 ms). Min of 3
#     runs vs a 700 ms bound: ~5x above a healthy pty run, 300 ms under
#     the broken floor. TIMING-SENSITIVE (L4b): the min-of-3 absorbs CI
#     load spikes; if this ever flakes, fix is a slower bound, not a
#     sleep — the broken floor scales with the tick period, not load.
T210_MIN=999999
for _t210_i in 1 2 3; do
    cat >"$WORK/t210-w2.sh" <<EOF
eval "\$SCAN_HELPERS"
_s=\$(date +%s%N)
_st_ddev_scan "w2pin" "$T210" "$WORK/t210-w2.txt"
_e=\$(date +%s%N)
echo "W2-ELAPSED-MS=\$(( (_e - _s) / 1000000 ))"
EOF
    script -qec "sh $WORK/t210-w2.sh" /dev/null >"$WORK/t210-w2.raw" 2>&1
    _t210_ms=$(grep -ao 'W2-ELAPSED-MS=[0-9]*' "$WORK/t210-w2.raw" | tail -1 | cut -d= -f2)
    [ -n "$_t210_ms" ] || _t210_ms=999999
    [ "$_t210_ms" -lt "$T210_MIN" ] && T210_MIN=$_t210_ms
done
if [ "$T210_MIN" -lt 700 ] && cmp -s "$WORK/t210-ref.txt" "$WORK/t210-w2.txt"; then
    pass "#221: instant scan joins immediately (min ${T210_MIN}ms of 3, bound 700ms)"
else
    fail "#221: join latency — instant scan took >= 700ms (min ${T210_MIN}ms)"
fi

# 6) (#221 a W4) gate drift made observable: on a non-tty run python3
#    must not be invoked AT ALL. The shim writes a marker FILE, not
#    stderr — the production probe discards its own stderr, so a
#    stderr-observing pin would prove nothing (L1). Catches a
#    dropped/inverted [ -t 2 ] (probe would start, marker appears) and
#    the pre-fix shape (command -v alone — tee runs, dies, list empties,
#    cmp reds too).
T210_PYBIN="$WORK/t210-pybin"
T210_PROBE="$WORK/t210-probe.log"
mkdir -p "$T210_PYBIN"
printf '#!/bin/sh\necho x >> "%s"\nexit 9\n' "$T210_PROBE" >"$T210_PYBIN/python3"
chmod +x "$T210_PYBIN/python3"
rm -f "$T210_PROBE"
(
    eval "$SCAN_HELPERS"
    PATH="$T210_PYBIN:$PATH"
    export PATH
    _st_ddev_scan "ddev share: scanning $T210" "$T210" "$WORK/t210-gate.txt"
) 2>"$T210_ERR"
if cmp -s "$WORK/t210-ref.txt" "$WORK/t210-gate.txt" && [ ! -f "$T210_PROBE" ]; then
    pass "#221: non-tty run never invokes python3 (gate drift observable)"
else
    fail "#221: non-tty run started python3 — gate drifted"
fi

# 7) (#221 a W3, a W12) broken-but-findable python3 on a TERMINAL: the
#    health probe fires exactly ONCE (cache across both scans), drops
#    both scans to the bare-find branch — full lists, no live line, no
#    traceback, run proceeds. Pre-fix shape: tee branch taken, tee dies
#    at startup, EMPTY list (the false-green), marker written twice.
cat >"$WORK/t210-broken.sh" <<EOF
PATH="$T210_PYBIN:\$PATH"
export PATH
eval "\$SCAN_HELPERS"
_st_ddev_scan "ddev share: scanning $T210" "$T210" "$WORK/t210-brk1.txt"
_st_ddev_scan "win hosts: scanning $T210" "$T210" "$WORK/t210-brk2.txt"
echo "SCAN-FINISHED"
EOF
rm -f "$T210_PROBE" # pin isolation: pin 6's gate-drift probe must not seed this count
script -qec "sh $WORK/t210-broken.sh" /dev/null >"$WORK/t210-brk.raw" 2>&1
if cmp -s "$WORK/t210-ref.txt" "$WORK/t210-brk1.txt" &&
    cmp -s "$WORK/t210-ref.txt" "$WORK/t210-brk2.txt" &&
    grep -aq "SCAN-FINISHED" "$WORK/t210-brk.raw" &&
    ! grep -aq "found," "$WORK/t210-brk.raw" &&
    [ -f "$T210_PROBE" ] &&
    [ "$(wc -l <"$T210_PROBE" 2>/dev/null || echo 0)" = 1 ]; then
    pass "#221: broken python3 on a tty: probe once, bare-find fallback, full scans"
else
    fail "#221: broken python3 must fall back to complete scans (probe cached)"
fi

# 8) (#221 a W8) integrity beyond presence: the sourced lib must PARSE
#    (sh -n) and carry the tee's full body — an early col-0 brace in the
#    lib leaves def ticker/draw behind; unterminated quoting fails sh -n.
if sh -n "$STATUS_CORE" 2>/dev/null &&
    live_src "$STATUS_CORE" | grep -q 'def draw' &&
    live_src "$STATUS_CORE" | grep -q 'def ticker' &&
    live_src "$STATUS_CORE" | grep -q 'read1'; then
    pass "#221: section lib parses and carries the full tee body"
else
    fail "#221: sh/status-core.sh truncated or unparsable"
fi

# 9) (#221 b W1) SIGINT mid-stream: the tee's KeyboardInterrupt path
#    must stay SILENT. A pty Ctrl-C is flaky to aim (snapshot a W6:
#    the repro delivered the signal to the shell, not python), and a
#    backgrounded pipeline is NO alternative either: POSIX starts
#    async commands with SIGINT set to SIG_IGN, a non-interactive
#    shell cannot reset an ignored signal, and python keeps it — the
#    kill lands, nothing happens, the pin passes vacuously green
#    (found the hard way in this wave's own sabotage run). So the tee
#    stays FOREGROUND (default SIGINT disposition) and only the
#    SENDER is async: it polls until the record has been forwarded
#    (the tee then sits blocked in read1) and kill -INTs the pid that
#    the PATH-first wrapper recorded before exec'ing the real
#    interpreter. Green = signal delivered (sender rc), zero stderr
#    (no traceback), forwarded byte intact, exit 0. Sabotaging the
#    except tuple drops the traceback into the stderr asserted empty.
T210_SIGBIN="$WORK/t210-sigbin"
T210_SIGPID="$WORK/t210-sigpid"
mkdir -p "$T210_SIGBIN"
# python3 is not POSIX-baseline: the assignment normalizes rc so a
# missing interpreter cannot abort HERE (#955); the empty exec target
# then dies at exec time inside the stub (non-zero rc — 126 under
# dash, 127 under bash — captured by the legs' rc idiom). This
# suite's earlier bare python3 fixture drivers still gate a
# python3-less host long before this leg; the guard keeps the
# stub-build class clean, it does not lift that earlier gate (#957 a A2, A3).
_t210_realpy="$(command -v python3 2>/dev/null || true)"
printf '#!/bin/sh\necho $$ > "%s"\nexec "%s" "$@"\n' \
    "$T210_SIGPID" "$_t210_realpy" >"$T210_SIGBIN/python3"
chmod +x "$T210_SIGBIN/python3"
# async sender: poll for the forwarded byte, then INT the tee's pid
cat >"$WORK/t210-sig-send.sh" <<EOF
_n=0
while [ ! -s "$WORK/t210-sig.out" ] && [ "\$_n" -lt 100 ]; do
    _n=\$((_n + 1))
    sleep 0.05
done
[ -s "$T210_SIGPID" ] && kill -INT "\$(cat "$T210_SIGPID")"
EOF
sh "$WORK/t210-sig-send.sh" &
_t210_sender=$!
_t210_wrc=0
(
    eval "$SCAN_HELPERS"
    PATH="$T210_SIGBIN:$PATH"
    export PATH
    (
        printf 'a\0'
        sleep 2
    ) | _st_progress_tee "sigpin" \
        >"$WORK/t210-sig.out" 2>"$WORK/t210-sig.err"
) || _t210_wrc=$?
_t210_krc=0
wait "$_t210_sender" || _t210_krc=$?
printf 'a\0' >"$WORK/t210-sig.exp"
if [ "$_t210_krc" -eq 0 ] &&
    [ "$_t210_wrc" -eq 0 ] &&
    cmp -s "$WORK/t210-sig.exp" "$WORK/t210-sig.out" &&
    [ ! -s "$WORK/t210-sig.err" ]; then
    pass "#221: SIGINT mid-stream: tee silent, bytes intact, exit 0 (b W1)"
else
    fail "#221: KeyboardInterrupt must not print a traceback (b W1)"
fi

# --- pr-00263 a F2(b): OPENCODE_USER shape gate in status.sh (#243 e X1 mirror) --
# Extract and drive REAL (the uninstall-suite idiom): valid custom name
# and canonical literal pass through silently; the trailing-slash
# spelling that feeds id -gn and the report rows falls back loudly; a
# newline-bearing value cannot forge a second transcript line
# (sanitized WARN — the a F9 class: one line, sanitized form).
_f2bW="$(mktemp -d)"
_f2bG="$(sed -n '/^case "$OPENCODE_USER" in$/,/^esac$/p' "$STATUS")"
if [ -n "$_f2bG" ] && printf '%s' "$_f2bG" | grep -q 'falling back'; then
    pass "status.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
else
    fail "status.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
fi
_f2b_new=$(
    OPENCODE_USER=untest-agent
    eval "$_f2bG" 2>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_canon=$(
    OPENCODE_USER=opencode
    eval "$_f2bG" 2>>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_bad=$(
    OPENCODE_USER="untest-agent/"
    eval "$_f2bG" 2>"$_f2bW/bad.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_nl=$(
    OPENCODE_USER="$(printf 'oco\nd')"
    eval "$_f2bG" 2>"$_f2bW/nl.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_f2b_new" = "untest-agent" ] && [ "$_f2b_canon" = "opencode" ] &&
    [ ! -s "$_f2bW/ok.log" ] && [ "$_f2b_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_USER value in install.conf' "$_f2bW/bad.log" &&
    [ "$_f2b_nl" = "opencode" ] &&
    [ "$(grep -c . "$_f2bW/nl.log")" = 1 ] &&
    grep -q 'oco?d' "$_f2bW/nl.log"; then
    pass "status.sh gate arms: passthrough silent, fallback loud, newline sanitized (pr-00263 a F2b)"
else
    fail "status.sh gate arms (pr-00263 a F2b)"
fi

# --- #896 (S3): the DEFAULT_USER twin gate (the sourced-pipeline site,
# the un_developer_user_gate contract). Extract and drive REAL (the
# same idiom as the OPENCODE_USER block above): a flag-shaped value
# EMPTIES with a sanitized WARN (no canonical developer literal — the
# report rows degrade on their existing empty arms), a valid custom
# name and the empty value fall through untouched.
_du966G="$(sed -n '/^case "$DEFAULT_USER" in$/,/^esac$/p' "$STATUS")"
if [ -n "$_du966G" ] && printf '%s' "$_du966G" | grep -q 'developer rows degrade'; then
    pass "status.sh DEFAULT_USER shape gate extractable (#896 S3)"
else
    fail "status.sh DEFAULT_USER shape gate extractable (#896 S3)"
fi
_du966_flag=$(
    DEFAULT_USER="-n"
    eval "$_du966G" 2>"$_f2bW/du966-flag.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_ok=$(
    DEFAULT_USER="untest-agent"
    eval "$_du966G" 2>"$_f2bW/du966-ok.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_empty=$(
    DEFAULT_USER=""
    eval "$_du966G" 2>"$_f2bW/du966-empty.log"
    printf '%s' "$DEFAULT_USER"
)
if [ "$_du966_flag" = "" ] &&
    grep -q 'WARN: invalid DEFAULT_USER value in install.conf' "$_f2bW/du966-flag.log" &&
    grep -qF "('-n')" "$_f2bW/du966-flag.log" &&
    [ "$_du966_ok" = "untest-agent" ] && [ ! -s "$_f2bW/du966-ok.log" ] &&
    [ "$_du966_empty" = "" ] && [ ! -s "$_f2bW/du966-empty.log" ]; then
    pass "status.sh DEFAULT_USER gate arms: flag empties loud, valid and empty passthrough silent (#896 S3)"
else
    fail "status.sh DEFAULT_USER gate arms (#896 S3; flag=$_du966_flag ok=$_du966_ok empty=$_du966_empty)"
fi

# --- #932: the OPENCODE_GROUP shape gate (the sourced-fallback sibling) ---------
# Extract and drive REAL (the same idiom as the OPENCODE_USER block
# above): a garbage-shaped conf group falls back to the canonical
# literal behind a sanitized WARN (the raw value would feed id -gn and
# the report rows when the live probe cannot override); a valid custom
# group passes through silently; an EMPTY value keeps its silent
# fallback arm (the absent-key shape — only corruption warns).
_og932G="$(sed -n '/^case "$OPENCODE_GROUP" in$/,/^esac$/p' "$STATUS")"
if [ -n "$_og932G" ] && printf '%s' "$_og932G" | grep -q 'falling back'; then
    pass "status.sh OPENCODE_GROUP shape gate extractable (#932)"
else
    fail "status.sh OPENCODE_GROUP shape gate extractable (#932)"
fi
_og932_bad=$(
    OPENCODE_GROUP="devs shared"
    eval "$_og932G" 2>"$_f2bW/og932-bad.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_ok=$(
    OPENCODE_GROUP="untest-grp"
    eval "$_og932G" 2>"$_f2bW/og932-ok.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_empty=$(
    OPENCODE_GROUP=""
    eval "$_og932G" 2>"$_f2bW/og932-empty.log"
    printf '%s' "$OPENCODE_GROUP"
)
if [ "$_og932_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_GROUP value in install.conf' "$_f2bW/og932-bad.log" &&
    grep -qF 'devs?shared' "$_f2bW/og932-bad.log" &&
    [ "$_og932_ok" = "untest-grp" ] && [ ! -s "$_f2bW/og932-ok.log" ] &&
    [ "$_og932_empty" = "" ] && [ ! -s "$_f2bW/og932-empty.log" ]; then
    pass "status.sh OPENCODE_GROUP gate arms: garbage falls back loud, valid and empty passthrough silent (#932)"
else
    fail "status.sh OPENCODE_GROUP gate arms (#932; bad=$_og932_bad ok=$_og932_ok empty=$_og932_empty)"
fi

# --- pr-00263 a F11: a shape-invalid advisory feed is "unavailable", never a traceback
# The embedded python is extracted and driven REAL both directions: a
# dict envelope exits 1 SILENT (the old shape raised a raw traceback on
# cron stderr); a list with null and scalar entries yields exactly the
# real ids.
ADVPY="$(sed -n "/python3 -I -c 'import json,sys$/,/'); then\$/p" "$STATUS_CORE" | sed -e "1s/^.*python3 -I -c '//" -e "\$s/'); then\$//")"
if [ -n "$ADVPY" ] && printf '%s' "$ADVPY" | grep -q 'isinstance(feed, list)'; then
    pass "advisory feed parser extractable + shape gate present (pr-00263 a F11)"
else
    fail "advisory feed parser extraction/shape gate (pr-00263 a F11)"
fi
_adv_rc1=0
_adv_rc2=0
_adv_err="$(printf '{"envelope":1}' | python3 -c "$ADVPY" 2>&1 >/dev/null)" || _adv_rc1=$?
_adv_out="$(printf '[{"ghsa_id":"GHSA-1"},{"ghsa_id":null},3]' | python3 -c "$ADVPY" 2>/dev/null)" || _adv_rc2=$?
if [ "$_adv_rc1" -ne 0 ] && [ -z "$_adv_err" ] &&
    [ "$_adv_rc2" -eq 0 ] &&
    [ "$(printf '%s' "$_adv_out" | grep -c .)" = 1 ] &&
    printf '%s' "$_adv_out" | grep -q 'GHSA-1'; then
    pass "shape-invalid feed silent-unavailable; list feed yields ids only (pr-00263 a F11)"
else
    fail "advisory feed shape arms (pr-00263 a F11, rc1=$_adv_rc1 rc2=$_adv_rc2 err=$_adv_err out=$_adv_out)"
fi

# --- leak-scan skip arms split by cause (issue #217) -----------------------------
# The old tail counted BOTH skip causes as warns: a host with no agent
# config at all (cannot judge — the W3 unknown idiom, uncounted) and a
# broken kit (parser/python3 gone — counted per #165). Extract the REAL
# outer block and drive the three skip-side arms: absent config renders
# a plain uncounted row (no kvwarn), broken kit and unscannable config
# stay counted warns. Controlled PATH per the 0.0.46a F2 class: only the
# block's few externals are visible.
_lk_block="$(sed -n '/^[[:space:]]*if \[ -f "\$SCAN_CFG" \] && \[ -x "\$PARSER" \]/,/^    fi$/p' "$STATUS_CORE")"
if [ -n "$_lk_block" ] && printf '%s' "$_lk_block" | grep -q 'agent config unscannable'; then
    pass "leak-scan outer block extractable from status.sh (issue #217)"
    _lk_work=$(mktemp -d)
    mkdir -p "$_lk_work/bin" "$_lk_work/bin-nopy3"
    # python3 in the list is not POSIX-baseline: the guard shrinks the
    # with-parser bin on a python3-less host (#955). Narrow claim — a
    # python3-less host already dies at this suite's earlier bare
    # python3 fixture drivers, so the "pin fails named" benefit is
    # unreachable here; the guard keeps the stub-build class clean,
    # nothing more (#957 a A2).
    for _lk_t in python3 grep find sort head sed tr; do
        command -v "$_lk_t" >/dev/null 2>&1 || continue
        ln -s "$(command -v "$_lk_t")" "$_lk_work/bin/$_lk_t"
    done
    # bin-nopy3: everything except python3 — drives the else arm's
    # python3-gone leg (#379 a F5): the row must render its own cause.
    for _lk_t in grep find sort head sed tr; do
        ln -s "$(command -v "$_lk_t")" "$_lk_work/bin-nopy3/$_lk_t"
    done
    printf '{"top": 1}\n' >"$_lk_work/cfg.jsonc"
    printf 'import sys\nsys.exit(1)\n' >"$_lk_work/parser-fails.py"
    chmod +x "$_lk_work/parser-fails.py"
    _lk_run() {
        (
            PATH="${3:-$_lk_work/bin}"
            export PATH
            SCAN_CFG="$1"
            PARSER="$2"
            LEAK_DIRS="$_lk_work/scan-dir"
            STATUS_SHORT=false
            ui_kv() { echo "kv: $*"; }
            ui_kv_ok() { echo "kvok: $*"; }
            ui_kv_warn() { echo "kvwarn: $*"; }
            ui_warn() { echo "warn: $*"; }
            ui_detail() { :; }
            log() { :; }
            eval "$_lk_block"
        ) 2>&1
    }
    _out=$(_lk_run "$_lk_work/absent.jsonc" "$_lk_work/parser-fails.py") || true
    if printf '%s' "$_out" | grep -q 'kv: result unknown' &&
        ! printf '%s' "$_out" | grep -q 'kvwarn:'; then
        pass "absent-config arm: plain uncounted row, no warn bump (issue #217)"
    else
        fail "absent-config arm: plain uncounted row, no warn bump (out=$_out)"
    fi
    _out=$(_lk_run "$_lk_work/cfg.jsonc" "$_lk_work/no-parser.py") || true
    if printf '%s' "$_out" | grep -q 'kvwarn: result skipped — config parser not available'; then
        pass "broken-kit arm (parser gone): still a counted warn, cause named (#379 a F4)"
    else
        fail "broken-kit arm (parser gone): still a counted warn, cause named (out=$_out)"
    fi
    _out=$(_lk_run "$_lk_work/cfg.jsonc" "$_lk_work/parser-fails.py" "$_lk_work/bin-nopy3") || true
    if printf '%s' "$_out" | grep -q 'kvwarn: result skipped — python3 not available'; then
        pass "broken-host arm (python3 gone): counted warn, its own cause + remedy (#379 a F5)"
    else
        fail "broken-host arm (python3 gone): counted warn, its own cause + remedy (out=$_out)"
    fi
    _out=$(_lk_run "$_lk_work/cfg.jsonc" "$_lk_work/parser-fails.py") || true
    if printf '%s' "$_out" | grep -q 'kvwarn: result skipped' &&
        printf '%s' "$_out" | grep -q 'agent config unscannable'; then
        pass "unscannable-config arm: still a counted warn (issue #217)"
    else
        fail "unscannable-config arm: still a counted warn (out=$_out)"
    fi
    # Hit-list render strip (#992 U3): any local user can plant a
    # deny-pattern-named file whose name carries control bytes in the
    # scratch dirs — the section exists to flag exactly those files, so a
    # raw ESC byte would forge rows in the operator's terminal. A stub
    # parser prints the pattern, the scan dir holds a clean hit and an
    # ESC-renamed twin: both render indented and STRIPPED, no ESC byte
    # reaches the captured output (colorless capture — the no-ESC
    # assertion is the discriminator).
    printf 'import sys\nsys.stdout.write("*.env\\n")\n' >"$_lk_work/parser-prints.py"
    chmod +x "$_lk_work/parser-prints.py"
    mkdir -p "$_lk_work/scan-dir"
    : >"$_lk_work/scan-dir/.env"
    : >"$_lk_work/scan-dir/$(printf '\033[31m.env')"
    _out=$(_lk_run "$_lk_work/cfg.jsonc" "$_lk_work/parser-prints.py") || true
    if printf '%s' "$_out" | grep -qF 'warn: 2 match(es)' &&
        printf '%s' "$_out" | grep -qF '/[31m.env' &&
        printf '%s' "$_out" | grep -qF '/.env' &&
        ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
        pass "leak-scan hit list: ESC-bearing hit name renders stripped, indent kept (#992 U3)"
    else
        fail "leak-scan hit-list strip leg (out=$_out) (#992 U3)"
    fi
else
    fail "leak-scan outer block extractable from status.sh (issue #217)"
fi

# --- Config row probe aligned to the leak scan (issue #382) ------------------------
# The old ls-probe counted a non-regular form at the config path (dangling
# symlink, dir, fifo) as PRESENT: a healthy plain row, host exited clean —
# while plain absence counted as the "none" warn. Extract the REAL block
# and drive every form. OPENCODE_USER carries a ../-prefixed scratch path
# so the block's own /home/$OPENCODE_USER interpolation lands inside this
# suite's mktemp scratch: the real code path runs unmodified and the
# sandbox floor (no /home writes) holds.
_cfg_block="$(sed -n '/^    _occonf=""$/,/^    fi$/p' "$STATUS_CORE")"
if [ -n "$_cfg_block" ] && printf '%s' "$_cfg_block" | grep -q 'is not a regular file'; then
    pass "Config row block extractable from status.sh (issue #382)"
    _cfg_work=$(mktemp -d)
    _cfg_case() {
        # $1 = case name; creates the case's opencode home and sets _u to
        # the OPENCODE_USER value routing /home/$OPENCODE_USER there (no
        # command substitution: _cfg_dir must survive into the caller).
        _cfg_dir="$_cfg_work/$1"
        _u="../$_cfg_dir/oc"
        mkdir -p "$_cfg_dir/oc/.config/opencode"
    }
    _cfg_run() {
        (
            OPENCODE_USER="$1"
            ui_kv() { echo "kv: $*"; }
            ui_kv_warn() { echo "kvwarn: $*"; }
            ui_detail() { :; }
            eval "$_cfg_block"
        ) 2>&1
    }
    _cfg_case regular &&
        printf '{}' >"$_cfg_dir/oc/.config/opencode/opencode.jsonc"
    _out=$(_cfg_run "$_u")
    if printf '%s' "$_out" | grep -q 'kv: Config ' &&
        ! printf '%s' "$_out" | grep -q 'kvwarn:'; then
        pass "regular config: plain row, no warn bump (issue #382)"
    else
        fail "regular config: plain row, no warn bump (out=$_out)"
    fi
    _cfg_case absent
    _out=$(_cfg_run "$_u")
    if printf '%s' "$_out" | grep -q 'kvwarn: Config none'; then
        pass "plain absence: counted none warn stays (issue #382)"
    else
        fail "plain absence: counted none warn stays (out=$_out)"
    fi
    _cfg_case dangling &&
        ln -s "$_cfg_work/nonexistent-target" \
            "$_cfg_dir/oc/.config/opencode/opencode.jsonc"
    _out=$(_cfg_run "$_u")
    if printf '%s' "$_out" | grep -q 'kvwarn: Config unusable' &&
        printf '%s' "$_out" | grep -q 'is not a regular file' &&
        ! printf '%s' "$_out" | grep -q 'kv: Config'; then
        pass "dangling symlink: counted unusable warn, not a healthy row (issue #382)"
    else
        fail "dangling symlink: counted unusable warn, not a healthy row (out=$_out)"
    fi
    _cfg_case dirform &&
        mkdir "$_cfg_dir/oc/.config/opencode/opencode.jsonc"
    _out=$(_cfg_run "$_u")
    if printf '%s' "$_out" | grep -q 'kvwarn: Config unusable'; then
        pass "dir at config path: counted unusable warn (issue #382)"
    else
        fail "dir at config path: counted unusable warn (out=$_out)"
    fi
    _cfg_case fallback &&
        ln -s "$_cfg_work/nonexistent-target" \
            "$_cfg_dir/oc/.config/opencode/opencode.jsonc" &&
        printf '{}' >"$_cfg_dir/oc/.config/opencode/opencode.json"
    _out=$(_cfg_run "$_u")
    if printf '%s' "$_out" | grep -q 'kv: Config ' &&
        printf '%s' "$_out" | grep -q 'opencode\.json$' &&
        ! printf '%s' "$_out" | grep -q 'kvwarn:'; then
        pass "dangling jsonc + regular json: fallback wins, plain row (issue #382)"
    else
        fail "dangling jsonc + regular json: fallback wins, plain row (out=$_out)"
    fi
else
    fail "Config row block extractable from status.sh (issue #382)"
fi

echo ""
# --- #946: readability joins in the resolver/source guards ------------------
# Construct pin over the shipped entry (root-independent). Count = 13
# lines: the six resolver switches (UI_LIB, GIT_CHECK_LIB,
# GIT_PROTECTION_CORE, GIT_HEAL_CORE, DEPLOY_LIB, STATUS_CORE -- each
# switch keys the fallback candidate on -f && -r), the four fail-soft
# cross-lib source gates, the install.conf gate, and the two-message
# if-legs of ui.sh + STATUS_CORE. LINE counting is the explicit per-pin
# decision (conventions.md "Source-counting pins"): every site is a
# single-join line (1:1 lines-to-occurrences verified at pin time), so
# a rogue glued join would grow the count and red. A deletion of any
# single join drops the count and reds.
_st946_pos="$(live_src "$STATUS" | grep -c '\[ -r "' || true)"
if [ "$_st946_pos" -eq 13 ]; then
    pass "readability joins: all 13 status.sh resolver sites present (#946)"
else
    fail "readability joins: status.sh site count drifted (pos=$_st946_pos want=13) (#946)"
fi
# the conf-unreadable degradation renders as a COUNTED row (round b R1):
# ui_kv_warn bumps UI_ROWS_WARN, so a conf-damaged cron --short run
# exits 2 instead of a silent green. Construct pin (the behavioral leg
# has no sandbox-legal seam: install.conf's path is hardcoded /etc).
check_live "conf-unreadable arm renders the counted row (#946 round b R1)" "$STATUS" \
    -qF 'ui_kv_warn "install.conf" "exists but is not readable'

# --- #953: escape re-materialization in raw derived-path render rows --------
# The found-but-unreadable resolver arms render the expected path into
# the row; the old dash echo re-materialized backslash sequences in the
# operand, so a hostile-named library directory forged transcript rows
# at the operator's terminal (the #925 D7 class). The rows now render
# through printf '%s\n' with the whole line as one argument. Construct
# legs here (a revert of either row reds its own pin: printf call and
# message fragment share the physical line) -- the behavioral leg has
# no sandbox-legal seam (the resolver's `|| UI_LIB=<deployed>` clause
# reroutes an unreadable STAGED candidate to the deployed path, and
# planting that path is out of bounds; the same reason the #946 round b
# R1 pin went construct-only). The end-to-end proof for the shared row
# shape lives in test-kit-cli.sh's #953 dispatcher arm (script-relative
# LIBDIR, hostile dir name, dash).
live_src "$STATUS" | grep -F "printf" | grep -qF 'ui.sh exists but is not readable' &&
    pass "unreadable-ui.sh row renders through printf (#953)" ||
    fail "unreadable-ui.sh row must render through printf (#953)"
live_src "$STATUS" | grep -F "printf" | grep -qF 'status-core.sh exists but is not readable' &&
    pass "unreadable status-core row renders through printf (#953)" ||
    fail "unreadable status-core row must render through printf (#953)"

# --- #1076 pr 3: the $LIBDIR resolver rows + the pairing-guard literals -----
check_live "libdir twin assigned (construct pin, #1076 pr 3)" \
    "$STATUS" -Fq '_libdir_show="$(printf'
check_live "libdir twin raw-degrade fallback armed (#1097 a S1)" \
    "$STATUS" -Fq '|| _libdir_show="$LIBDIR"'
check_live "ui.sh-not-found row renders the twin (row pin, #1076 pr 3)" \
    "$STATUS" -Fq 'expected $_libdir_show/sh/ui.sh'
check_live "status-core-not-found row renders the twin (row pin, #1076 pr 3)" \
    "$STATUS" -Fq 'expected $_libdir_show/sh/status-core.sh'
check_live "ui guard twin assigned (construct pin, #1076 pr 3)" \
    "$STATUS" -Fq '_sup_disp="$(printf'
check_live "ui guard row renders the twin (row pin, #1076 pr 3)" \
    "$STATUS" -Fq "function '\$_sup_disp' missing"
check_live "status-core guard twin assigned (construct pin, #1076 pr 3)" \
    "$STATUS" -Fq '_spg_disp="$(printf'
check_live "status-core guard row renders the twin (row pin, #1076 pr 3)" \
    "$STATUS" -Fq "function '\$_spg_disp' missing"

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All status tests passed.${NC}"
exit 0
