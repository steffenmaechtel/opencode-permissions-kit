#!/bin/sh
# Unit tests for sh/as-opencode-core.sh (issue #346 wave shape, #449):
# the opencode wrapper's section functions, sourced from the lib the
# way bin/opencode-as-opencode sources them -- the doctor-core /
# status-core pin pattern. The full-wrapper behavioral matrix stays in
# test-opencode-as-opencode.sh (block pins retargeted there, sourcing
# legs included); this suite pins what only the DECOMPOSED shape can:
#   - sourcing purity: definitions only, zero top-level side effects
#   - every section entry point + helper is defined by sourcing
#   - the resolver: a missing lib refuses loud (the #165 class), and
#     the entry wires sourcing + pairing guard before any section
#   - the pairing guard (#413): real lib passes, a section-less
#     (version-skewed) lib dies loud naming the missing section, and
#     the guard list covers every section the entry calls
#   - the guard's failure is observed the way production observes it:
#     on stderr, before any banner or diagnostic byte of the wrapper
# Run: sh tests/unit/test-as-opencode-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/as-opencode-core.sh"
ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opencode-as-opencode"

# Shared harness (issue #394): pass/fail, assert_eq, extract_func +
# the counters live in lib/harness.sh; the work registry (issue #395)
# owns cleanup -- no trap of our own.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)"

# --- 1. sourcing purity: definitions only, zero side effects ---------------------
# The lib's core contract (#346): sourcing defines functions and nothing
# else -- no probes, no output, no file writes. A top-level probe or
# print sneaking in shows up here (the wrapper sources this lib on EVERY
# start, before the first user-visible byte).
_purity_out=$(sh -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing as-opencode-core.sh runs nothing, prints nothing"
else
    fail "sourcing as-opencode-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi
# structural twin: nothing appeared next to the receiver
_noside="$(find "$WORK" -mindepth 1 | wc -l)"
if [ "$_noside" = 0 ]; then
    pass "sourcing created no scratch receivers"
else
    fail "sourcing must not create scratch (found: $_noside)"
fi

# --- 2. every section entry point + helper is defined by sourcing ----------------
# _defs is a registration point for new lib functions (next to the
# entry's pairing-guard list): a helper added to the lib is added here.
_defs="wrapper_headless_classify wrapper_validate_cwd wrapper_root_form_ok
wrapper_cwd_member wrapper_version_passthrough wrapper_refusal wrapper_banner
wrapper_update_note wrapper_advisories wrapper_path_shadow_warning
wrapper_wsl_checks wrapper_resolve_major wrapper_container_detect
wrapper_container_resolve wrapper_container_advisory
wrapper_serve_cwd_fallback wrapper_login_cwd_fallback
openchamber_guard standalone_mode note _opk_timeout_ok merged_config
tools_from_config stop_merged_config_service sock_reachable cwd_probe"
# census size for the message + the guard rider below
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
if [ -z "$_missing" ]; then
    pass "all $_ndefs section/helper functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 2b. structural purity: nothing executable at col 0 (#453 a C6) -------------
# The purity pin above observes output/rc/scratch only; a top-level
# ASSIGNMENT or `set` flag produces none of those yet contradicts the
# "definitions and comments only" contract. Structural twin: every
# col-0 non-blank line must be a comment, a function opener/closer, or
# one of the two heredoc payload/terminator lines inside
# wrapper_advisories (col 0 by contract, unindented); INDENTED lines
# are function-body bytes and out of this pin's scope.
_stray="$(awk 'NF && $0 !~ /^[ \t]/ && $0 !~ /^#/ && $0 !~ /^[a-z_]+\(\) \{$/ &&
    $0 !~ /^(}|\$ADV_HIT|\$ADV_HITS|EOF)$/ {print FNR": "$0}' "$LIB")"
if [ -z "$_stray" ]; then
    pass "lib carries no col-0 executable lines (definitions/comments only)"
else
    fail "col-0 side-effect candidates in the lib: $(printf '%s' "$_stray" | head -3)"
fi

# --- 3. resolver: a missing lib refuses loud (#165 class) ------------------------
# A damaged deployment (lib not deployed / deleted) must refuse with a
# NAMED error on stderr, never fall through to the exec or die with a
# bare shell message. The failure is observed the way production
# observes it: stderr, before any wrapper output. The entry copy runs
# from a scratch lib root that has no sh/as-opencode-core.sh -- the
# checkout fallback path in the entry resolves the scratch dir first.
_rm_root="$WORK/resolver-missing"
mkdir -p "$_rm_root/bin"
cp "$ENTRY" "$_rm_root/bin/opencode-as-opencode"
_rm_rc=0
_rm_out="$(cd "$WORK" && sh "$_rm_root/bin/opencode-as-opencode" 2>&1 >/dev/null)" || _rm_rc=$?
if [ "$_rm_rc" -ne 0 ] &&
    printf '%s' "$_rm_out" | grep -qF 'as-opencode-core.sh not found'; then
    pass "resolver: a missing as-opencode-core.sh refuses loud (#449, #165 class)"
else
    fail "resolver: a missing lib must refuse loud, rc!=0 (rc=$_rm_rc got: $_rm_out)"
fi
# and the refusal is the FIRST thing the wrapper ever prints: stdout
# stays empty (no banner, no diagnostics ahead of the wiring error)
_rm_stdout="$(cd "$WORK" && sh "$_rm_root/bin/opencode-as-opencode" 2>/dev/null)" || true
if [ -z "$_rm_stdout" ]; then
    pass "resolver: the missing-lib refusal prints nothing on stdout"
else
    fail "resolver: wiring error must precede every stdout byte (got: $_rm_stdout)"
fi

# --- 4. pairing guard (#413): a version-skewed lib dies loud ---------------------
_pg_src="$(extract_func "$ENTRY" wrapper_pairing_guard)"
if [ -n "$_pg_src" ]; then
    pass "wrapper_pairing_guard extractable from the entry"
else
    fail "wrapper_pairing_guard not extractable from the entry"
fi
# 4a. the real lib passes the guard
if [ -n "$_pg_src" ] &&
    sh -c '. "$1"; eval "$2"; wrapper_pairing_guard' _ "$LIB" "$_pg_src" 2>/dev/null; then
    pass "pairing guard: the real lib passes (no skew)"
else
    fail "pairing guard: the real lib must pass the guard"
fi
# 4b. a lib missing ONE section (version skew: renamed/newly-added
# section not yet deployed) is refused loud, naming the section -- the
# unset emulates a truncated/skewed vintage without a second fixture
_sk_out="$(sh -c '. "$1"; unset -f wrapper_refusal; eval "$2"; wrapper_pairing_guard' \
    _ "$LIB" "$_pg_src" 2>&1)" && _sk_rc=0 || _sk_rc=$?
if [ "$_sk_rc" -ne 0 ] &&
    printf '%s' "$_sk_out" | grep -qF 'version-skewed (wrapper_refusal missing)'; then
    pass "pairing guard: a section-less lib refuses naming the section (#413)"
else
    fail "pairing guard: skew refusal must name the section (rc=$_sk_rc got: $_sk_out)"
fi
# 4c. the guard is wired AFTER the resolver and BEFORE the first
# section call (a guard that runs after sections protects nothing)
_src_ln="$(grep -nF '. "$WRAPPER_CORE"' "$ENTRY" | cut -d: -f1)"
_guard_ln="$(grep -nF 'wrapper_pairing_guard || exit 1' "$ENTRY" | cut -d: -f1)"
_first_ln="$(grep -nF 'wrapper_headless_classify "$@"' "$ENTRY" | cut -d: -f1)"
if [ -n "$_src_ln" ] && [ -n "$_guard_ln" ] && [ -n "$_first_ln" ] &&
    [ "$_src_ln" -lt "$_guard_ln" ] && [ "$_guard_ln" -lt "$_first_ln" ]; then
    pass "entry wires resolver -> guard -> sections in order"
else
    fail "entry wiring order broken (src:$_src_ln guard:$_guard_ln first:$_first_ln)"
fi
# 4d. completeness riders (#453 a A2/B1/C5, brought to the four-suite
# standard by #457): the guard's list must cover EVERY function the lib
# defines -- sections AND helpers -- extracted from the lib itself, so
# a future helper addition that misses the guard fails here (the old
# rider compared entry calls only and left the 7 helpers uncovered).
# #457 fixes the substandard mechanics: the match source is a
# comment-stripped copy of the guard source (the comment-survivor
# trap was armed -- a comment inside wrapper_pairing_guard naming a
# dropped function would have counted as coverage; no such comment
# exists today, the raw-source match was the latent hazard, #459 a
# B2), the extraction uses the family ERE (digit-bearing and
# uppercase names visible, latent -- no such name exists among
# today's 24 defs; the old '^[a-z_]+' form was blind to them), the
# match is BOUNDARY-ANCHORED
# (the old " $_c[ ;]" prefix shape let a strict-prefix name of a listed
# one match, #453 b D1), and the extraction carries an emptiness probe
# (#455 a C2 contract): an empty list must fail loud, not run the loop
# zero times and pass vacuously.
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
_pg_hmissing=""
_pg_libfns="$(grep -oE '^[A-Za-z_][A-Za-z_0-9]*\(\) \{' "$LIB" | sed 's/() {//' | sort -u)"
[ -n "$_pg_libfns" ] || _pg_hmissing="(lib function extraction empty)"
for _fn in $_pg_libfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_hmissing="$_pg_hmissing $_fn"
done
if [ -z "$_pg_hmissing" ]; then
    pass "guard list covers every lib-defined function ($(printf '%s\n' "$_pg_libfns" | wc -l | tr -d ' ') names)"
else
    fail "guard list misses function(s):$_pg_hmissing"
fi
# 4e. completeness rider (entry direction, #457): every function the
# ENTRY calls at col 0 (the run sequence) plus the standalone_mode
# gate -- whose call shape `case $(standalone_mode "$@") in` does NOT
# put the name at col 0, so the extraction normalizes it first
# (#459 a B1: the original form claimed the gate while the anchored
# grep could never see it; class sweep: this is the only non-col-0
# call of a covered function in THIS entry -- the sibling entries are
# covered by their own extraction shapes: update's and uninstall's
# riders tolerate indentation / whole-line calls, uninstall's one
# mid-line call `ans=$(prompt_yn ...)` escapes its entry rider but
# is forced into the guard by the lib-defs rider, #459 b C1) -- must
# sit in the guard's list too. The #453 fix had replaced the old
# entry-calls rider with the lib-defs rider above, so the wrapper's
# own calls were enforced by nothing (latent: no unguarded call
# exists today, verified at #457 filing). Same stripped guard source,
# same boundary anchor, same emptiness probe as 4d.
_pg_missing=""
_pg_entfns="$(live_src "$ENTRY" |
    sed 's/^case \$(standalone_mode.*/standalone_mode/' |
    grep -oE '^(wrapper_[a-z_0-9]+|openchamber_guard|standalone_mode)' |
    grep -v '^wrapper_pairing_guard$' | sort -u)"
[ -n "$_pg_entfns" ] || _pg_missing="(entry call extraction empty)"
for _fn in $_pg_entfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_missing="$_pg_missing $_fn"
done
if [ -z "$_pg_missing" ]; then
    pass "guard list covers every function the entry calls (#457)"
else
    fail "functions called by opencode-as-opencode but absent from the guard:$_pg_missing (#457)"
fi

# --- 5. wrapper_validate_cwd behavior: the "/" conf line fails CLOSED -----------
# (#674 c E1 — the D1 class's one fail-open variant before the guard:
# root_clean="" matched every absolute cwd). Function-level: source
# the lib, set the conf, cd into a scratch project, read $VALID.
mkdir -p "$WORK/val/root/proj"
printf '%s\n' "/" >"$WORK/val/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val/conf"
    cd "$WORK/val/root/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "false" ]; then
    pass "wrapper: bare / conf line validates no cwd (membership guard stays closed)"
else
    fail "wrapper: / conf line fail-open (VALID=$_vc)"
fi
# Positive arm with a trailing slash: the strip still normalizes a
# legitimate spelling and the registered root validates its project.
printf '%s\n' "$WORK/val/root/" >"$WORK/val/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val/conf"
    cd "$WORK/val/root/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "true" ]; then
    pass "wrapper: trailing-slash root still validates its project cwd"
else
    fail "wrapper: positive validation arm (VALID=$_vc)"
fi

# --- issue #1168 round a M1: the membership judges BOTH spellings ----------
# The conf line carries the PHYSICAL resolution since the writer fix;
# the developer's cd through a symlinked parent keeps the logical `pwd`.
# A single-spelling membership refused the start from the linked
# spelling ("cannot be started here" where pre-#1168 it worked). Arms:
# a physical line validates a linked-spelled cwd; the legacy logical
# line still validates its own spelling; an unrelated root stays closed.
mkdir -p "$WORK/val1168/real/proj"
ln -s "$WORK/val1168/real" "$WORK/val1168/link"
printf '%s\n' "$WORK/val1168/real" >"$WORK/val1168/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val1168/conf"
    cd "$WORK/val1168/link/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "true" ]; then
    pass "wrapper: a physical conf line validates a cwd reached through the linked spelling (#1168 a M1)"
else
    fail "wrapper: physical-line/linked-cwd membership broken (VALID=$_vc) (#1168 a M1)"
fi
printf '%s\n' "$WORK/val1168/link" >"$WORK/val1168/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val1168/conf"
    cd "$WORK/val1168/link/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "true" ]; then
    pass "wrapper: a legacy logical conf line still validates its own spelling (#1168 a M1)"
else
    fail "wrapper: legacy-line raw membership broken (VALID=$_vc) (#1168 a M1)"
fi
printf '%s\n' "$WORK/val/root" >"$WORK/val1168/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val1168/conf"
    cd "$WORK/val1168/link/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "false" ]; then
    pass "wrapper: an unrelated root keeps the membership closed (negative control, #1168 a M1)"
else
    fail "wrapper: unrelated-root membership opened (VALID=$_vc) (#1168 a M1)"
fi

# --- issue #1168 round b: the resolution arm's sole witnesses --------------
# b-M2: the round-a legs witnessed the raw arm and the arm-2-or-3 PAIR —
# deleting either physical arm singly shipped the suite green. Shapes:
# the legacy logical line with the developer starting at the PHYSICAL
# target (raw arm misses, the resolution arm alone admits); and a conf
# line resolving to "/" never admits (b-S2, the alias twin of the
# bare-"/" strip guard — the literal line is stripped to empty by the
# callers, the link line is not).
printf '%s\n' "$WORK/val1168/link" >"$WORK/val1168/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val1168/conf"
    cd "$WORK/val1168/real/proj" || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "true" ]; then
    pass "wrapper: the resolution arm alone admits a legacy line's physical start (#1168 b M2)"
else
    fail "wrapper: resolution-arm sole witness broken (VALID=$_vc) (#1168 b M2)"
fi
# Bound (tests/AGENTS.md, "Test sandbox (unit suites)", the real-tree
# ratchet's subject class): the fixture symlink's TARGET is the literal
# "/" — the assertion's own subject (the alias twin of the "/"-line
# guard); no mutation touches the host tree, and the verdict is
# host-independent.
ln -s / "$WORK/val1168/rootlink"
printf '%s\n' "$WORK/val1168/rootlink" >"$WORK/val1168/conf"
_vc=$( (
    . "$LIB"
    PROJECTS_CONF="$WORK/val1168/conf"
    cd / || exit 9
    wrapper_validate_cwd
    printf '%s' "$VALID"
) 2>/dev/null)
if [ "$_vc" = "false" ]; then
    pass "wrapper: a line resolving to / never admits cwd=/ (alias twin of the bare-/ guard, #1168 b S2)"
else
    fail "wrapper: /-resolving line admitted cwd=/ (VALID=$_vc) (#1168 b S2)"
fi

# --- issue #1168 round c M3: the raw arm's sole witness (race-free) --------
# Arm 1's unique contribution is the resolution-failure corner: the line
# cannot cd, so the resolution arm stays inert and the raw arm alone
# judges. A no-execute directory (0644) passes the caller's [ -d ] and
# fails the helper's cd — the corner without a race. Direct helper drive
# (CWD/CWD_P set as strings — the drive establishes no cwd inside the
# tree; the helper's own cd into it IS the corner under test).
# DAC-dependent by construction, with a per-leg root outcome: in the
# admit leg as uid 0 the raw arm answers first (CWD IS under the line)
# and the corner ceases to exist — vacuous green; in the refuse leg as
# uid 0 the resolution arm admits (CWD_P rides the line) and the leg
# goes false-RED — the guard is load-bearing for both legs (round d
# d-M1) — the house guard applies (test-kit-cli.sh's mode-000 arms skip
# as root, marked environment-dependent, learnings L4).
if [ "$(id -u)" = 0 ]; then
    echo "  pin skipped: the 0644 resolution-failure corner needs DAC (root bypasses mode bits) (#1168 c M3 / d M4)"
else
    mkdir -p "$WORK/val1168/noperm/proj"
    chmod 644 "$WORK/val1168/noperm"
    _va=$( (
        . "$LIB"
        cd "$WORK/val1168" || exit 9
        CWD="$WORK/val1168/noperm/proj"
        CWD_P="$CWD"
        if wrapper_cwd_member "$WORK/val1168/noperm"; then printf yes; else printf no; fi
    ) 2>/dev/null)
    if [ "$_va" = "yes" ]; then
        pass "wrapper: the raw arm alone admits through a no-execute line (resolution-failure corner, #1168 c M3)"
    else
        fail "wrapper: raw-arm sole witness broken (got=$_va) (#1168 c M3)"
    fi
    # The corner's REFUSE half (round d d-M4): mixed spellings — the cwd
    # an unrelated spelling while CWD_P rides the raw line — with the
    # resolution inert: the raw arm misses, the resolution arm has
    # nothing, the helper refuses. A regression re-admitting the corner
    # (re-adding the deleted raw-physical arm) reddens exactly here.
    _va=$( (
        . "$LIB"
        cd "$WORK/val1168" || exit 9
        CWD="$WORK/val1168/real/proj"
        CWD_P="$WORK/val1168/noperm/proj"
        if wrapper_cwd_member "$WORK/val1168/noperm"; then printf yes; else printf no; fi
    ) 2>/dev/null)
    if [ "$_va" = "no" ]; then
        pass "wrapper: the mixed-spelling resolution-failure corner refuses (#1168 d M4)"
    else
        fail "wrapper: the resolution-failure corner admitted mixed spellings (got=$_va) (#1168 d M4)"
    fi
fi

# --- 6. wrapper_serve_cwd_fallback: a "/" conf line never reaches the probe -----
# (#677 WO-2 — the E1 guard shape for the two serve readers). Function-level
# with a RECORDING cwd_probe override, defined AFTER sourcing (calls
# resolve at runtime, the later definition wins): every probe argument
# lands in the log, so the pins see what the empty strip result would
# have fed the real helper. The real cwd-check answers "unreadable" for
# "" (its [ -n "$target" ] gate) -- both passes stay benign today; the
# probe-log pins hold the belt if that ever changes. Result-level
# assertions alone CANNOT see pass 2's guard (an unguarded pass 2 would
# probe "", get "unreadable", move on to the real root and still return
# the right fallback) -- the log is the discriminating witness.
mkdir -p "$WORK/serve/root/proj"
PROBELOG="$WORK/serve/probes"
# stub semantics: "" answers unreadable (the real helper's empty gate),
# the scratch root answers readable, everything else unreadable
serve_arm() {
    _sa_desc="$1" _sa_conf="$2" _sa_cwd="$3" _sa_want="$4"
    : >"$PROBELOG"
    _sf=$( (
        . "$LIB"
        RED='' YELLOW='' NC='' HEADLESS=true
        cwd_probe() {
            printf '%s\n' "$1" >>"$PROBELOG"
            case "$1" in
                "") printf 'unreadable' ;;
                "$WORK/serve/root") printf 'readable' ;;
                "$WORK/serve/rootlink") printf 'readable' ;;
                *) printf 'unreadable' ;;
            esac
        }
        PROJECTS_CONF="$_sa_conf"
        CWD="$_sa_cwd"
        SERVE_FALLBACK=""
        wrapper_serve_cwd_fallback serve
        printf '%s' "$SERVE_FALLBACK"
    ) 2>/dev/null)
    if [ "$_sf" = "$_sa_want" ]; then
        pass "$_sa_desc (fallback [$_sf])"
    else
        fail "$_sa_desc (got [$_sf], want [$_sa_want])"
    fi
    _sa_empty=$(grep -c '^$' "$PROBELOG" || true)
    if [ "$_sa_empty" = 0 ]; then
        pass "$_sa_desc: the empty strip result is never probed"
    else
        fail "$_sa_desc: probed an empty candidate $_sa_empty times (#677 WO-2)"
    fi
}

# 6a. negative arm: a bare "/" line, cwd inside nothing configured --
# with the guard both passes skip it; without, pass 1's membership
# matches every absolute cwd and pass 2 probes it as a candidate.
printf '%s\n' "/" >"$WORK/serve/conf-only-slash"
serve_arm "serve fallback: bare / conf line promotes no fallback" \
    "$WORK/serve/conf-only-slash" "/home/some-user-max-mustermann/not-configured" ""
# 6b. positive pass-1 arm: trailing-slash root containing the cwd --
# the guard must not over-skip legitimate spellings.
printf '%s\n' "$WORK/serve/root/" >"$WORK/serve/conf-trailing"
serve_arm "serve fallback: trailing-slash root still wins pass 1" \
    "$WORK/serve/conf-trailing" "$WORK/serve/root/proj" "$WORK/serve/root"
# 6c. positive pass-2 arm: "/" first, then a readable root, cwd outside
# both -- pass 2 must skip the "/" line and pick the root; the log is
# the witness that "" was never a candidate.
printf '%s\n' "/" "$WORK/serve/root/" >"$WORK/serve/conf-slash-then-root"
serve_arm "serve fallback: pass 2 skips the / line and picks the root" \
    "$WORK/serve/conf-slash-then-root" "/home/some-user-max-mustermann/not-configured" "$WORK/serve/root"
# 6d. issue #1168 round c S1: the ALIAS twin — a line that is a symlink
# resolving to / passes the form gate and -d, and pass 2 probes the RAW
# spelling with no membership call: without the skip it would promote
# the server start at / via the alias (the stub answers readable for
# the line, so the leg discriminates the skip, not the unreadability).
# The next configured root must win instead.
ln -s / "$WORK/serve/rootlink"
printf '%s\n' "$WORK/serve/rootlink" "$WORK/serve/root/" >"$WORK/serve/conf-rootlink"
serve_arm "serve fallback: pass 2 skips the /-resolving line and picks the root" \
    "$WORK/serve/conf-rootlink" "/home/some-user-max-mustermann/not-configured" "$WORK/serve/root"

# --- 7. form gate over projects.conf lines (#735) ---------------------------------
# The wrapper's four conf loops -- cwd validation, refusal listing and
# both serve-fallback passes -- share ONE lexical gate,
# wrapper_root_form_ok: the form class the root-run reader mirrors
# refuse (non-absolute, dot/empty segment, whitespace, glob), which the
# writer refuses and a hand-edited conf can still carry. Measured on
# the pre-gate tree: an EXISTING directory named by such a line
# validated as a project root, was suggested as a valid project
# directory, and was promoted to SERVE_FALLBACK. Every discriminating
# arm names an EXISTING directory of the malformed shape: the
# existence gates sit behind the form gate, so a nonexistent line
# would be eaten by them and the arm would stay green over a deleted
# gate (environment luck).
# Historical naming constraint, lifted (#913): check 3's receiver now
# carries a left word boundary, so a one-line `..._arm "label"
# "$VAR/..."` call no longer reads as an unguarded rm operand there;
# a STANDALONE rm token before the quoted literal would still chain.
mkdir -p "$WORK/form/root/proj" "$WORK/form/has space" "$WORK/form/gl*b" "$WORK/serve/has space"

# 7a. the gate itself, function-level (source the lib, call it): one
# arm per refused form -- deleting a DISCRIMINATING alternative reds
# exactly its row (the redundant `/./` and `./*` alternatives are
# family-verbatim and deletion-invisible: `*/./*` matches what `/./`
# would catch, `./*` dies at the absolute gate first -- probed,
# #789 a C1) -- and the shapes the writer DOES store pass (a single
# dot inside a name, one trailing slash the callers strip after the
# gate).
form_case() { # <label> <conf-line> <want: refuse|pass>
    if (. "$LIB" && wrapper_root_form_ok "$2"); then _fa=pass; else _fa=refuse; fi
    if [ "$_fa" = "$3" ]; then
        pass "form gate (#735): $1 -> $3"
    else
        fail "form gate (#735): $1 (want $3, got $_fa)"
    fi
}
form_case "relative line" "form/root" refuse
form_case "parent segment" "$WORK/form/../x" refuse
form_case "interior dot segment" "$WORK/form/./x" refuse
form_case "trailing dot segment" "$WORK/form/root/." refuse
form_case "empty segment" "$WORK/form//root" refuse
form_case "whitespace" "$WORK/form/has space" refuse
form_case "glob star" "$WORK/form/gl*b" refuse
form_case "glob question mark" "$WORK/form/qu?st" refuse
form_case "glob bracket" "$WORK/form/br[a]ck" refuse
form_case "clean root" "$WORK/form/root" pass
form_case "one trailing slash" "$WORK/form/root/" pass
form_case "single dot inside a name" "$WORK/form/a.b" pass

# 7b. wrapper_validate_cwd: the discriminating arms cd INTO an
# existing malformed-shaped directory named by the conf -- the pre-gate
# loop validated both (measured). The positive arm proves the skip does
# not end the loop: a clean root between malformed lines still wins.
valid_case() { # <label> <conf> <cwd> <want: true|false>
    _vl_rc=0
    _vl=$( (
        . "$LIB"
        PROJECTS_CONF="$2"
        cd "$3" || exit 9
        wrapper_validate_cwd
        printf '%s' "$VALID"
    ) 2>/dev/null) || _vl_rc=$?
    if [ "$_vl_rc" -ne 0 ]; then
        fail "wrapper (#735): $1 (fixture run died rc=$_vl_rc)"
    elif [ "$_vl" = "$4" ]; then
        pass "wrapper (#735): $1 (VALID=$_vl)"
    else
        fail "wrapper (#735): $1 (VALID=$_vl, want $4)"
    fi
}
printf '%s\n' "$WORK/form/has space" >"$WORK/form/conf-space"
printf '%s\n' "$WORK/form/gl*b" >"$WORK/form/conf-glob"
printf '%s\n' "$WORK/form/has space" "$WORK/form/root" "$WORK/form/gl*b" >"$WORK/form/conf-mixed"
valid_case "an existing spaced dir is no project root" \
    "$WORK/form/conf-space" "$WORK/form/has space" false
valid_case "an existing glob-named dir is no project root" \
    "$WORK/form/conf-glob" "$WORK/form/gl*b" false
valid_case "a clean root between malformed lines still validates its project" \
    "$WORK/form/conf-mixed" "$WORK/form/root/proj" true

# 7c. wrapper_serve_cwd_fallback: neither pass promotes a malformed
# line, even where the readability probe would answer "readable" for it
# (a real spaced directory is readable). One arm per pass, each
# discriminating exactly its own pass's gate: in the pass-1 arm a clean
# root listed AFTER the malformed one contains the cwd too -- gated,
# pass 1 picks it and pass 2 never runs, so only pass 1's gate stands
# between the malformed line and the promotion (with a clean root that
# does not contain the cwd, pass 2 would promote the line instead and
# the arm went red over EITHER gate's deletion -- measured); in the
# pass-2 arm the cwd lies under no root, so pass 1 cannot match and
# only pass 2 can pick. The probe log is the witness that the malformed
# candidate was never probed -- a result-level assert alone cannot see
# which pass dropped it.
serve_form_case() { # <label> <conf> <cwd> <want-fallback>
    : >"$PROBELOG"
    _fm_rc=0
    _fm=$( (
        . "$LIB"
        RED='' YELLOW='' NC='' HEADLESS=true
        cwd_probe() {
            printf '%s\n' "$1" >>"$PROBELOG"
            if [ -n "$1" ] && grep -qxF -- "$1" "$WORK/form/readable"; then
                printf 'readable'
            else
                printf 'unreadable'
            fi
        }
        PROJECTS_CONF="$2"
        CWD="$3"
        SERVE_FALLBACK=""
        wrapper_serve_cwd_fallback serve
        printf '%s' "$SERVE_FALLBACK"
    ) 2>/dev/null) || _fm_rc=$?
    if [ "$_fm_rc" -ne 0 ]; then
        fail "$1 (fixture run died rc=$_fm_rc)"
    elif [ "$_fm" = "$4" ]; then
        pass "$1 (fallback [$_fm])"
    else
        fail "$1 (got [$_fm], want [$4])"
    fi
    # whole-line match: the pass-1 arm's cwd probe logs
    # <spaced root>/proj, which a substring grep would mistake for a
    # candidate probe
    if grep -qxF -- "$WORK/serve/has space" "$PROBELOG"; then
        fail "$1: the malformed line was probed as a candidate (#735)"
    else
        pass "$1: the malformed line is never probed"
    fi
}
printf '%s\n' "$WORK/serve/has space" "$WORK/serve/root" "$WORK/serve" >"$WORK/form/readable"
printf '%s\n' "$WORK/serve/has space" "$WORK/serve" >"$WORK/serve/conf-form-p1"
printf '%s\n' "$WORK/serve/has space" "$WORK/serve/root" >"$WORK/serve/conf-form"
serve_form_case "serve fallback (#735): pass 1 skips a malformed root containing the cwd" \
    "$WORK/serve/conf-form-p1" "$WORK/serve/has space/proj" "$WORK/serve"
serve_form_case "serve fallback (#735): pass 2 skips a malformed readable root" \
    "$WORK/serve/conf-form" "$WORK/serve/elsewhere" "$WORK/serve/root"

# 7d. wrapper_refusal: the listing suggests no line the form gate
# refuses (the cwd validation refuses it as a root), and accounts for
# the dropped ones -- the count names how many malformed lines it read,
# the enumeration names every skip cause of the gate.
refusal_out() { # <conf> — the refusal screen (stdout+stderr), refusal forced
    (
        . "$LIB"
        HEADLESS=false
        RED='' YELLOW='' NC=''
        CWD="$WORK/form/elsewhere"
        VALID=false
        PROJECTS_CONF="$1"
        wrapper_refusal
    ) 2>&1
}
printf '%s\n' '# ops annotation' "$WORK/form/has space" "$WORK/form/gl*b" "$WORK/form/root" \
    >"$WORK/form/conf-list-mixed"
printf '%s\n' '# ops annotation' "$WORK/form/root" >"$WORK/form/conf-list-clean"
printf '%s\n' "$WORK/form/has space" >"$WORK/form/conf-list-bad-only"
_rf_rc=0
_rf_out="$(refusal_out "$WORK/form/conf-list-mixed")" || _rf_rc=$?
if [ "$_rf_rc" -eq 1 ] &&
    printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/root" &&
    ! printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/has space" &&
    ! printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/gl*b"; then
    pass "refusal list (#735): malformed lines are not suggested as project directories"
else
    fail "refusal list (#735): malformed lines must not be suggested (rc=$_rf_rc out=$_rf_out)"
fi
if printf '%s' "$_rf_out" | grep -qF '(2 malformed line(s) skipped in projects.conf' &&
    printf '%s' "$_rf_out" | grep -qF 'without .., dot or empty segments, whitespace, or glob)'; then
    pass "refusal list (#735): the skip count and its causes are named"
else
    fail "refusal list (#735): the dropped lines must be counted with their causes (out=$_rf_out)"
fi
# A bare "/" line is dropped from the listing without counting
# (#674 c E1; #789 a A2+B2+C2): the gate passes it, the validation
# refuses it -- the screen suggests only what the next start accepts.
# Exact-line match for the forbidden row: every other line in the
# capture carries more bytes.
printf '%s\n' "/" "$WORK/form/root" >"$WORK/form/conf-list-slash"
_rf_rc=0
_rf_out="$(refusal_out "$WORK/form/conf-list-slash")" || _rf_rc=$?
if [ "$_rf_rc" -eq 1 ] && printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/root" &&
    ! printf '%s' "$_rf_out" | grep -qxF '  - /' &&
    ! printf '%s' "$_rf_out" | grep -q 'malformed'; then
    pass "refusal list (#735): a bare / line is neither suggested nor counted (#789 a)"
else
    fail "refusal list (#735): bare / must be dropped from the listing without counting (rc=$_rf_rc out=$_rf_out)"
fi
_rf_rc=0
_rf_out="$(refusal_out "$WORK/form/conf-list-bad-only")" || _rf_rc=$?
if [ "$_rf_rc" -eq 1 ] && ! printf '%s' "$_rf_out" | grep -q '^  - ' &&
    printf '%s' "$_rf_out" | grep -qF '(1 malformed line(s) skipped in projects.conf'; then
    pass "refusal list (#735): a conf of malformed lines only lists none and says so"
else
    fail "refusal list (#735): malformed-only conf must list nothing and count one (rc=$_rf_rc out=$_rf_out)"
fi
_rf_rc=0
_rf_out="$(refusal_out "$WORK/form/conf-list-clean")" || _rf_rc=$?
if [ "$_rf_rc" -eq 1 ] && printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/root" &&
    ! printf '%s' "$_rf_out" | grep -q 'malformed'; then
    pass "refusal list (#735): no skip note over a well-formed conf"
else
    fail "refusal list (#735): a well-formed conf must list its root with no skip note (rc=$_rf_rc out=$_rf_out)"
fi

# 7d+. render strip (issue #968 W11): the listing runs every conf-derived
# value through the #846 tr-strip before it prints — the form gate
# refuses whitespace, glob and dot-form bytes but not the remaining
# controls (ESC, DEL), and a hand-edited line carrying them must not
# reach the terminal raw. The raw line stays the gate's operand: the
# ESC root is still LISTED, with its control bytes stripped from the
# displayed row.
printf '%s\n' "$WORK/form/root" >"$WORK/form/conf-list-esc"
printf '%b\n' "$WORK/form/esc\033inj" >>"$WORK/form/conf-list-esc"
_rf_rc=0
_rf_out="$(refusal_out "$WORK/form/conf-list-esc")" || _rf_rc=$?
if [ "$_rf_rc" -eq 1 ] && printf '%s' "$_rf_out" | grep -qF -- "- $WORK/form/escinj"; then
    pass "refusal render strip (#968 W11): the ESC line is listed with its control bytes stripped"
else
    fail "refusal render strip (#968 W11): ESC line missing or unstripped (rc=$_rf_rc out=$_rf_out)"
fi
if printf '%s' "$_rf_out" | grep -q "$(printf '\033')"; then
    fail "refusal render strip (#968 W11): a raw ESC byte reached the refusal screen"
else
    pass "refusal render strip (#968 W11): no raw ESC byte on the refusal screen"
fi

# the serve-fallback notes carry the same strip: a conf-promoted
# fallback renders tr-stripped, the raw value stays the cd operand
# (exercised through the same stubbed probe shape as the 7c arms).
_scf_dir="$WORK/serve/esc$(printf '\033')inj"
mkdir -p "$_scf_dir"
printf '%s\n' "$_scf_dir" >"$WORK/serve/conf-esc"
_scf_rc=0
_scf_out=$(
    (
        . "$LIB"
        RED='' YELLOW='' NC='' HEADLESS=false
        CWD="$WORK/serve/unreachable-cwd"
        cwd_probe() {
            case "$1" in
                "$CWD") printf unreadable ;;
                *) printf readable ;;
            esac
        }
        PROJECTS_CONF="$WORK/serve/conf-esc"
        wrapper_serve_cwd_fallback serve
    ) 2>&1
) || _scf_rc=$?
if [ "${_scf_rc:-0}" -eq 0 ] &&
    printf '%s' "$_scf_out" | grep -qF 'Falling back to' &&
    printf '%s' "$_scf_out" | grep -qF -- "$WORK/serve/escinj"; then
    pass "serve fallback render strip (#968 W11): the promoted root prints with its control bytes stripped"
else
    fail "serve fallback render strip (#968 W11): fallback row missing or unstripped (rc=${_scf_rc:-0} out=$_scf_out)"
fi
if printf '%s' "$_scf_out" | grep -q "$(printf '\033')"; then
    fail "serve fallback render strip (#968 W11): a raw ESC byte reached the fallback notes"
else
    pass "serve fallback render strip (#968 W11): no raw ESC byte in the fallback notes"
fi

# pr-01059 a a1: the refusal's cwd row renders the directory STRIPPED
# (the W11 idiom this function's listing rows carry) — a
# control-byte-named cwd must not re-materialize its bytes in the
# terminal row. The raw CWD stays the membership compare's operand
# above; the conf is absent so no listing row can carry a stray byte.
_rf2_rc=0
_rf2_out="$(
    (
        . "$LIB"
        HEADLESS=false
        RED='' YELLOW='' NC=''
        CWD="$WORK/form/esc$(printf '\033')cwd-inj"
        VALID=false
        PROJECTS_CONF="$WORK/form/no-such-conf"
        wrapper_refusal
    ) 2>&1
)" || _rf2_rc=$?
if [ "${_rf2_rc:-0}" -eq 1 ] &&
    printf '%s' "$_rf2_out" | grep -qF "$WORK/form/esccwd-inj is not a valid project directory" &&
    ! printf '%s' "$_rf2_out" | grep -q "$(printf '\033')"; then
    pass "refusal cwd row renders control-byte-stripped (pr-01059 a a1)"
else
    fail "refusal cwd row strip (pr-01059 a a1, rc=${_rf2_rc:-0} out=$_rf2_out)"
fi

# pr-01059 a a2: the serve arm's cwd warning row renders STRIPPED (the
# W11 idiom the fallback row carries) — the raw CWD stays the probe's
# operand (the stub keeps the hostile cwd unreadable so the arm fires,
# every other path readable so the fallback resolution walks the
# absent conf and renders no byte-bearing row). With the conf absent
# the lib falls through to the REAL getent home (as-opencode-core.sh
# names the third resolution stage): hosts with an opencode user
# render its "Falling back to" row — the needle anchors on the
# hostile-cwd rows and a real home carries no control bytes, so the
# ESC-absence leg holds (pr-01059 b b3).
_scf2_out="$(
    (
        . "$LIB"
        RED='' YELLOW='' NC='' HEADLESS=false
        CWD="$WORK/serve/esc$(printf '\033')cwd-inj"
        cwd_probe() {
            case "$1" in
                "$CWD") printf unreadable ;;
                *) printf readable ;;
            esac
        }
        PROJECTS_CONF="$WORK/serve/no-such-conf"
        wrapper_serve_cwd_fallback serve
    ) 2>&1
)" || true
if printf '%s' "$_scf2_out" | grep -qF "$WORK/serve/esccwd-inj" &&
    ! printf '%s' "$_scf2_out" | grep -q "$(printf '\033')"; then
    pass "serve cwd warning row renders control-byte-stripped (pr-01059 a a2)"
else
    fail "serve cwd row strip (pr-01059 a a2, out=$_scf2_out)"
fi

# pr-01059 a a3: the login fallback renders the getent home STRIPPED
# (the serve twin's W11 idiom — same source); the cd below the rows
# keeps the raw operand. The getent stub feeds a hostile home, the
# probe stub keeps it readable so the arm fires and the cwd unreadable.
_lcf_out="$(
    (
        . "$LIB"
        RED='' YELLOW='' NC='' HEADLESS=false
        CWD="$WORK/login/unreachable-cwd"
        _lcf_home="$WORK/login/esc$(printf '\033')home"
        getent() {
            case "$1" in
                passwd) printf 'opencode:x:1000:1000::%s\n' "$_lcf_home" ;;
            esac
        }
        # Healthy-gate stub: this drive tests the STRIPPED rendering, not
        # the health gate (a getent SHELL FUNCTION is a bare-name
        # non-verdict the real gate refuses; issue #1278).
        wrapper_getent_ok() { return 0; }
        cwd_probe() {
            case "$1" in
                "$CWD") printf unreadable ;;
                *) printf readable ;;
            esac
        }
        wrapper_login_cwd_fallback console
    ) 2>&1
)" || true
if printf '%s' "$_lcf_out" | grep -qF "Login runs from $WORK/login/eschome" &&
    ! printf '%s' "$_lcf_out" | grep -q "$(printf '\033')"; then
    pass "login fallback renders the control-byte-stripped home (pr-01059 a a3)"
else
    fail "login fallback strip (pr-01059 a a3, out=$_lcf_out)"
fi

# 7e. wiring census: the gate sits in every conf loop -- one call in
# the validation and in the listing, two in the serve fallback (one
# per pass) -- and the lib's conf-reading loops number exactly those
# four. A dropped call, or a fifth conf loop added without the gate,
# reds here.
_fg_calls() { # <function> — live gate calls inside the extracted block
    extract_func "$LIB" "$1" | sed 's/^[[:space:]]*#.*$//' |
        grep -c 'wrapper_root_form_ok "\$root"' || true
}
_fg="validate=$(_fg_calls wrapper_validate_cwd) refusal=$(_fg_calls wrapper_refusal)"
_fg="$_fg serve=$(_fg_calls wrapper_serve_cwd_fallback)"
_fg_loops="$(live_src "$LIB" | grep -c 'done <"\$PROJECTS_CONF"' || true)"
if [ "$_fg" = "validate=1 refusal=1 serve=2" ] && [ "$_fg_loops" = 4 ]; then
    pass "form gate (#735): wired into every conf loop ($_fg, loops=$_fg_loops)"
else
    fail "form gate (#735): conf-loop wiring drift ($_fg loops=$_fg_loops; want validate=1 refusal=1 serve=2 loops=4)"
fi

# --- 8. the advisories version probe is fail-open (#995 W7) ----------------------
# wrapper_advisories runs UNCONDITIONALLY on every wrapper start; the
# deployed advisories.sh is a cross-lib surface (the pairing guard lists
# only as-opencode-core functions). A version-skewed deployed lib missing
# advisories_version_of used to die rc 127 right here under the entry's
# set -e — EVERY wrapper start, headless included, with the
# partial-output death the pairing guard exists to prevent. The probe is
# fail-open now (the advisories_matching twin's shape): the missing
# helper degrades the row to empty and the start survives. Behavioral:
# the extracted function with the deployed-path seam rewritten to a
# scratch lib (sandbox) and a sudo fake answering the version line, run
# under the entry's set -e.
check_live "the advisories version probe carries the fail-open guard (#995 W7)" \
    "$LIB" -qF 'ADV_VERSION=$(advisories_version_of "$ADV_LINE" || true)'
_w7_dir="$WORK/w7-advisories"
mkdir -p "$_w7_dir/bin"
printf '#!/bin/sh\n# sudo fake: the version line the wrapper probes\necho "opencode v2.0.11"\n' \
    >"$_w7_dir/bin/sudo"
chmod 755 "$_w7_dir/bin/sudo"
{
    echo "# skewed advisories stub: advisories_matching defined, the helper missing"
    echo "advisories_matching() { :; }"
} >"$_w7_dir/advisories.sh"
extract_func "$LIB" wrapper_advisories |
    sed -e "s|/usr/local/lib/opencode-permissions-kit/sh/advisories.sh|$_w7_dir/advisories.sh|" \
        -e "s|/usr/bin/sudo|$_w7_dir/bin/sudo|g" >"$_w7_dir/block.sh"
# D1 (#1049 a D1): the seam rewrite must have landed — without this
# assert a future rename of the deployed advisories path silently
# un-rewrites the extraction and the drive runs against the real host
# lib (vacuous green on kit-less hosts, misleading red on kit hosts).
if [ -n "$(grep -F "$_w7_dir/advisories.sh" "$_w7_dir/block.sh")" ] &&
    [ -n "$(grep -F "$_w7_dir/bin/sudo" "$_w7_dir/block.sh")" ] &&
    ! grep -qF '/usr/local/lib/opencode-permissions-kit/sh/advisories.sh' "$_w7_dir/block.sh"; then
    pass "W7 drive seam: the deployed paths are rewritten to the scratch lib (extraction valid)"
else
    fail "W7 drive seam broken — block.sh still names the deployed paths; the behavioral pin below would not execute the scratch lib"
fi
_w7_rc=0
_w7_out="$(sh -c '
    set -e
    note() { :; }
    _opk_timeout_ok() { return 1; }
    . "$1"
    wrapper_advisories
    printf "SURVIVED ADV_VERSION=[%s]\n" "$ADV_VERSION"
' _ "$_w7_dir/block.sh" 2>&1)" || _w7_rc=$?
if [ "$_w7_rc" -eq 0 ] &&
    printf '%s' "$_w7_out" | grep -qF 'SURVIVED ADV_VERSION=[]'; then
    pass "a skewed advisories.sh missing the helper degrades the row to empty, never kills the start (#995 W7)"
else
    fail "skewed-advisories start must survive rc 0 (rc=$_w7_rc out=$_w7_out)"
fi
# #1049 a B3: a SYNTAX-broken deployed lib must not kill the start
# either — the source of a file with a syntax error dies rc 2 mid-run
# (probed under dash: even `. file || true` cannot catch it), so the
# gate validates with sh -n BEFORE sourcing; a broken lib degrades the
# row to empty exactly like a missing one.
printf 'advisories_matching() { :; }\nif ( {\n' >"$_w7_dir/broken.sh"
extract_func "$LIB" wrapper_advisories |
    sed -e "s|/usr/local/lib/opencode-permissions-kit/sh/advisories.sh|$_w7_dir/broken.sh|" \
        -e "s|/usr/bin/sudo|$_w7_dir/bin/sudo|g" >"$_w7_dir/broken-block.sh"
_w7b_rc=0
_w7b_out="$(sh -c '
    set -e
    note() { :; }
    _opk_timeout_ok() { return 1; }
    . "$1"
    wrapper_advisories
    printf "SURVIVED-BROKEN\n"
' _ "$_w7_dir/broken-block.sh" 2>&1)" || _w7b_rc=$?
if [ "$_w7b_rc" -eq 0 ] &&
    printf '%s' "$_w7b_out" | grep -qF 'SURVIVED-BROKEN'; then
    pass "a syntax-broken advisories.sh degrades the check to empty, never kills the start (#1049 a B3)"
else
    fail "broken-advisories start must survive rc 0 (rc=$_w7b_rc out=$_w7b_out)"
fi

# --- #1076 pr 3: the numeric counter row (the ledger's B row) ----------------
# Vacuous even (digits cannot carry a control byte — the update-core
# :1316 commissioned form): construct + row pins; the behavioral drive
# above (the malformed-line legs) covers the row's render with clean
# counts, byte-identical through the twin.
check_live "counter twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_wr_bad_disp="$(printf'
check_live "counter row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq '($_wr_bad_disp malformed line(s) skipped'

suite_done "as-opencode-core lib tests"
