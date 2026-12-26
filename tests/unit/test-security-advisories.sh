#!/bin/sh
# Unit tests for the known security advisories database (issue #107):
#   - sh/advisories.sh sources clean and its helpers behave (version
#     parsing for 1.x/2.x --version lines, sort -V comparisons, range
#     conjunctions, channel matching)
#   - every shipped record is well-formed (7 fields, valid vocabulary)
#   - the shipped database matches affected installs and — the headline
#     property — does NOT warn for patched versions or non-matching
#     channels (kit installs are 'standalone', GHSA-632h-h47v-g4x4 is
#     npm-only)
#   - the wrapper and status.sh wiring exists (fresh --version probe with
#     timeout, warning + upgrade hint, upstream live check)
# No root, no network — the upstream feed is only faked in fixtures.
# Run: sh tests/unit/test-security-advisories.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/advisories.sh"
WRAPPER="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opencode-as-opencode"
# Wrapper core lib since #449 (the #346 wave shape): pins on moved
# wrapper code target the lib.
WRAPPER_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/as-opencode-core.sh"
STATUS="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/status-core.sh"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

# shellcheck disable=SC1090  # the shipped database, checked below
[ -f "$LIB" ] && . "$LIB"

# --- 1. version parsing ----------------------------------------------------------

[ "$(advisories_version_of "1.18.31")" = "1.18.31" ] &&
    pass "version_of: 1.x bare line (1.18.31)" ||
    fail "version_of: 1.x bare line (got '$(advisories_version_of "1.18.31")')"
[ "$(advisories_version_of "opencode v2.0.11")" = "2.0.11" ] &&
    pass "version_of: 2.x prefixed line (opencode v2.0.11 -> 2.0.11)" ||
    fail "version_of: 2.x prefixed line (got '$(advisories_version_of "opencode v2.0.11")')"
[ -z "$(advisories_version_of "unknown")" ] &&
    pass "version_of: garbage yields empty" ||
    fail "version_of: garbage yields empty (got '$(advisories_version_of "unknown")')"
[ -z "$(advisories_version_of "")" ] &&
    pass "version_of: empty yields empty" ||
    fail "version_of: empty yields empty"

# --- 2. comparisons ---------------------------------------------------------------

[ "$(advisories_version_cmp 1.18.31 1.18.22)" = "gt" ] &&
    pass "version_cmp: 1.18.31 > 1.18.22" ||
    fail "version_cmp: 1.18.31 > 1.18.22"
[ "$(advisories_version_cmp 2.0.11 2.0.11)" = "eq" ] &&
    pass "version_cmp: 2.0.11 = 2.0.11" ||
    fail "version_cmp: 2.0.11 = 2.0.11"
[ "$(advisories_version_cmp 1.0.216 1.1.10)" = "lt" ] &&
    pass "version_cmp: 1.0.216 < 1.1.10" ||
    fail "version_cmp: 1.0.216 < 1.1.10"
# Gate boundaries the wrapper/status routing depends on (0.0.42d Q2):
# 1.x < 1.18.33 and 2.x < 2.0.18 keep the carrier warning; the
# thresholds themselves and the unknown-version fail-safe are pinned
# here so the case routing in bin/opencode-as-opencode and status.sh
# cannot drift silently.
[ "$(advisories_version_cmp 1.18.32 1.18.33)" = "lt" ] &&
    pass "gate boundary: 1.18.32 needs the carrier (< 1.18.33)" ||
    fail "gate boundary: 1.18.32 needs the carrier (< 1.18.33)"
[ "$(advisories_version_cmp 1.18.33 1.18.33)" = "eq" ] &&
    pass "gate boundary: 1.18.33 itself needs no carrier" ||
    fail "gate boundary: 1.18.33 itself needs no carrier"
[ "$(advisories_version_cmp 2.0.17 2.0.18)" = "lt" ] &&
    pass "gate boundary: 2.0.17 needs the carrier (< 2.0.18)" ||
    fail "gate boundary: 2.0.17 needs the carrier (< 2.0.18)"
[ "$(advisories_version_cmp 2.0.18 2.0.18)" = "eq" ] &&
    pass "gate boundary: 2.0.18 itself needs no carrier" ||
    fail "gate boundary: 2.0.18 itself needs no carrier"
[ "$(advisories_version_cmp "" 1.18.33)" = "lt" ] &&
    pass "gate fail-safe: unknown/empty version keeps the warning" ||
    fail "gate fail-safe: unknown/empty version keeps the warning"
# segment order, not lexicographic: 1.10.0 > 1.9.0
[ "$(advisories_version_cmp 1.10.0 1.9.0)" = "gt" ] &&
    pass "version_cmp: 1.10.0 > 1.9.0 (segment order, not lexicographic)" ||
    fail "version_cmp: 1.10.0 > 1.9.0 (segment order, not lexicographic)"

# --- 3. ranges ---------------------------------------------------------------------

if advisory_range_holds 1.14.30 ">=1.14.30"; then
    pass "range: boundary version is inside (>= includes)"
else
    fail "range: boundary version is inside (>= includes)"
fi
if advisory_range_holds 1.14.29 ">=1.14.30"; then
    fail "range: version below a >= range is outside"
else
    pass "range: version below a >= range is outside"
fi
if advisory_range_holds 1.18.22 "<1.18.22"; then
    fail "range: patched version is outside a < range"
else
    pass "range: patched version is outside a < range"
fi
if advisory_range_holds 1.18.21 ">=1.14.30,<1.18.22"; then
    pass "range: conjunction holds inside the window"
else
    fail "range: conjunction holds inside the window"
fi
if advisory_range_holds 1.18.22 ">=1.14.30,<1.18.22"; then
    fail "range: conjunction closes at the patched version"
else
    pass "range: conjunction closes at the patched version"
fi
# 0.0.42e Q1: the OLD form asserted 1.1.10 against ">= 1.0.0, < 1.1.10"
# and treated false as success — false is also the outcome when
# whitespace parsing is broken, so the test passed for the wrong
# reason. An IN-RANGE version makes true the only correct outcome.
if advisory_range_holds 1.1.9 ">= 1.0.0, < 1.1.10"; then
    pass "range: spaces inside comparators are tolerated"
else
    fail "range: spaces inside comparators are tolerated"
fi
if advisory_range_holds 1.1.10 "1.1.10"; then
    pass "range: bare version is an exact match"
else
    fail "range: bare version is an exact match"
fi
if advisory_range_holds 1.1.10 "not-a-range"; then
    fail "range: malformed comparator fails safe (outside)"
else
    pass "range: malformed comparator fails safe (outside)"
fi
if advisory_range_holds "" ">=1.0.0"; then
    fail "range: empty version fails safe (outside)"
else
    pass "range: empty version fails safe (outside)"
fi
# #479 a F21: an EMPTY version component is malformed too — "1..2" and
# "1...0" passed the old shape gate (only the negated class was
# checked), and sort -V ranks "1..2" between real releases, so a
# ">=1..2" comparator HELD for real 1.x installs and warned
# false-positive (measured). Every multi-dot spelling must fail safe;
# the dotted control keeps discriminating (a class-wide rejection of
# dots would break it). The versions are the measured sort -V ranks:
# "1..2" sits between 1.0.216 and 2.0.11 — 2.0.11 makes >=1..2 HOLD
# under the OLD gate (the false-positive warn), 1.1.0 does the same
# for <=1...0; both arms discriminate, not just match.
if advisory_range_holds 2.0.11 ">=1..2"; then
    fail "range: multi-dot comparator (1..2) fails safe (outside) (#479 a F21)"
else
    pass "range: multi-dot comparator (1..2) fails safe (outside) (#479 a F21)"
fi
if advisory_range_holds 1.1.0 "<=1...0"; then
    fail "range: multi-dot comparator (1...0) fails safe (outside) (#479 a F21)"
else
    pass "range: multi-dot comparator (1...0) fails safe (outside) (#479 a F21)"
fi
if advisory_range_holds 1.1.0 ".."; then
    fail "range: bare dots comparator fails safe (outside) (#479 a F21)"
else
    pass "range: bare dots comparator fails safe (outside) (#479 a F21)"
fi
if advisory_range_holds 1.14.30 ">=1.14.30"; then
    pass "range: dotted comparators still hold (control, #479 a F21)"
else
    fail "range: dotted comparators must keep working (#479 a F21)"
fi

# --- 4. shipped record shape ---------------------------------------------------------

shape_ok=true
shape_msg=""
while IFS= read -r rec; do
    case "$rec" in
        '' | '#'*) continue ;;
    esac
    IFS='|' read -r R_PKG R_RANGES R_PATCHED R_CHANNEL R_SEV R_ID R_SUMMARY R_EXTRA <<EOF
$rec
EOF
    [ -z "$R_EXTRA" ] || {
        shape_ok=false
        shape_msg="$shape_msg [$R_ID: more than 7 fields]"
        continue
    }
    [ -n "$R_PKG" ] && [ -n "$R_RANGES" ] && [ -n "$R_PATCHED" ] && [ -n "$R_ID" ] && [ -n "$R_SUMMARY" ] ||
        {
            shape_ok=false
            shape_msg="$shape_msg [$R_ID: empty required field]"
            continue
        }
    case "$R_CHANNEL" in
        '' | npm | standalone) ;;
        *)
            shape_ok=false
            shape_msg="$shape_msg [$R_ID: unknown channel '$R_CHANNEL']"
            ;;
    esac
    case "$R_SEV" in
        low | moderate | high | critical) ;;
        *)
            shape_ok=false
            shape_msg="$shape_msg [$R_ID: unknown severity '$R_SEV']"
            ;;
    esac
    printf '%s' "$R_ID" | grep -q '^GHSA-[0-9a-z-]*$' ||
        {
            shape_ok=false
            shape_msg="$shape_msg [$R_ID: not a GHSA id]"
        }
    # every comparator of every range must parse
    _rest="$R_RANGES,"
    while [ -n "$_rest" ]; do
        _c="${_rest%%,*}"
        _rest="${_rest#*,}"
        _c=$(printf '%s' "$_c" | tr -d ' ')
        [ -n "$_c" ] || continue
        printf '%s' "$_c" | grep -qE '^(>=|<=|<|>|=)?[0-9]+(\.[0-9]+)*$' ||
            {
                shape_ok=false
                shape_msg="$shape_msg [$R_ID: bad comparator '$_c']"
            }
    done
done <<EOF
$ADVISORY_RECORDS
EOF
if [ "$shape_ok" = true ]; then
    pass "every shipped record is well-formed (7 fields, vocabulary, comparators)"
else
    fail "shipped record shape:$shape_msg"
fi

# --- 5. matching against the shipped database ------------------------------------------

if printf '%s' "$(advisories_matching opencode 1.18.21 npm)" | grep -q 'GHSA-632h-h47v-g4x4'; then
    pass "matching: npm-managed 1.18.21 hits GHSA-632h-h47v-g4x4"
else
    fail "matching: npm-managed 1.18.21 hits GHSA-632h-h47v-g4x4"
fi
# the headline property: kit installs are 'standalone', the advisory is npm-only
if [ -z "$(advisories_matching opencode 1.18.21 standalone)" ]; then
    pass "matching: standalone 1.18.21 (kit installs) does NOT hit the npm-only advisory"
else
    fail "matching: standalone 1.18.21 (kit installs) does NOT hit the npm-only advisory"
fi
if [ -z "$(advisories_matching opencode 1.18.22 npm)" ]; then
    pass "matching: patched 1.18.22 does not hit"
else
    fail "matching: patched 1.18.22 does not hit"
fi
if [ -z "$(advisories_matching opencode 1.14.29 npm)" ]; then
    pass "matching: 1.14.29 (below the range) does not hit"
else
    fail "matching: 1.14.29 (below the range) does not hit"
fi
# any-channel records hit regardless of the channel
if printf '%s' "$(advisories_matching opencode 1.0.100 standalone)" | grep -q 'GHSA-vxw4-wv6m-9hhh'; then
    pass "matching: any-channel record hits standalone 1.0.100"
else
    fail "matching: any-channel record hits standalone 1.0.100"
fi
if printf '%s' "$(advisories_matching opencode 1.0.100 npm)" | grep -q 'GHSA-vxw4-wv6m-9hhh'; then
    pass "matching: any-channel record hits npm 1.0.100"
else
    fail "matching: any-channel record hits npm 1.0.100"
fi
# issue #1057 record: 2.x web-UI RCE, any channel — kit installs
# (standalone) in the 2.0.0-2.2.5 window ARE affected, the first record
# that warns on a realistic kit install. Both edges discriminate:
# 1.19.6 sits below the >= edge, 2.2.6 closes it (patched).
if printf '%s' "$(advisories_matching opencode 2.0.0 standalone)" | grep -q 'GHSA-6rrh-crf8-pfvx'; then
    pass "matching: the range opens inclusive (standalone 2.0.0 itself hits #1057)"
else
    fail "matching: the range opens inclusive (standalone 2.0.0 itself hits #1057)"
fi
if printf '%s' "$(advisories_matching opencode 2.2.5 standalone)" | grep -q 'GHSA-6rrh-crf8-pfvx'; then
    pass "matching: standalone 2.2.5 (kit installs) hits the 2.x RCE advisory (#1057)"
else
    fail "matching: standalone 2.2.5 (kit installs) hits the 2.x RCE advisory (#1057)"
fi
if [ -z "$(advisories_matching opencode 2.2.6 standalone)" ]; then
    pass "matching: patched 2.2.6 (kit installs) does not hit (#1057)"
else
    fail "matching: patched 2.2.6 (kit installs) does not hit (#1057)"
fi
if [ -z "$(advisories_matching opencode 1.19.6 standalone)" ]; then
    pass "matching: 1.19.6 (below the 2.x range) does not hit (#1057)"
else
    fail "matching: 1.19.6 (below the 2.x range) does not hit (#1057)"
fi
if [ -z "$(advisories_matching ddev 1.18.21 npm)" ]; then
    pass "matching: other packages do not hit opencode records"
else
    fail "matching: other packages do not hit opencode records"
fi

# --- 6. ids ------------------------------------------------------------------------------

_ids=$(advisories_ids opencode)
for want_id in GHSA-632h-h47v-g4x4 GHSA-c83v-7274-4vgp GHSA-vxw4-wv6m-9hhh GHSA-6rrh-crf8-pfvx; do
    if printf '%s\n' "$_ids" | grep -qxF "$want_id"; then
        pass "ids: $want_id known"
    else
        fail "ids: $want_id known"
    fi
done

# --- 7. wiring -----------------------------------------------------------------------------

if live_src "$WRAPPER_CORE" | grep -q '/sh/advisories.sh' &&
    live_src "$WRAPPER_CORE" | grep -q "WARNING: the installed opencode .* is affected by a known security advisory" &&
    live_src "$WRAPPER_CORE" | grep -q "Please upgrade opencode with 'opk upgrade-opencode'"; then
    pass "wrapper: sources the database, warns, hints the upgrade command"
else
    fail "wrapper: sources the database, warns, hints the upgrade command"
fi
# the --version early-exec must stay ahead of the advisory block: scripts and
# the official installer parse that output, the warning must never pollute it
# (comment-stripped operands, #385 — comments around both blocks name the
# subjects; one quoting a full literal must not become the anchor). Both
# blocks live in the lib since #449 — their relative order there mirrors
# the entry's call order (wrapper_version_passthrough runs before
# wrapper_advisories), and THAT order is what executes: pin the entry's
# call lines (#453 a C2 — definition order in the lib constrains nothing).
_verline=$(live_src "$WRAPPER_CORE" | grep -n -m1 -- '--version | -v | -h | --help)' | cut -d: -f1)
_advline=$(live_src "$WRAPPER_CORE" | grep -n -m1 '/sh/advisories.sh' | cut -d: -f1)
_call_pass=$(grep -n '^wrapper_version_passthrough "\$@"$' "$WRAPPER" | cut -d: -f1)
_call_adv=$(grep -n '^wrapper_advisories$' "$WRAPPER" | cut -d: -f1)
if [ -n "$_verline" ] && [ -n "$_advline" ] && [ "$_verline" -lt "$_advline" ] &&
    [ -n "$_call_pass" ] && [ -n "$_call_adv" ] && [ "$_call_pass" -lt "$_call_adv" ]; then
    pass "wrapper: --version early-exec stays ahead of the advisory check"
else
    fail "wrapper: --version early-exec stays ahead of the advisory check ($_verline vs $_advline; calls $_call_pass vs $_call_adv)"
fi
if live_src "$WRAPPER_CORE" | grep -q 'timeout 5 /usr/bin/sudo -n -u opencode' && live_src "$WRAPPER_CORE" | grep -q 'bin/opencode --version'; then
    pass "wrapper: the --version probe is timeout-bounded (wedged 2.x service, issue #80)"
else
    fail "wrapper: the --version probe is timeout-bounded (wedged 2.x service, issue #80)"
fi
if live_src "$STATUS_CORE" | grep -q 'ui_section "Security advisories"' &&
    live_src "$STATUS_CORE" | grep -q 'https://api.github.com/repos/anomalyco/opencode/security-advisories' &&
    live_src "$STATUS_CORE" | grep -q 'opk upgrade-opencode'; then
    pass "status.sh: advisory section, upstream live check, upgrade hint"
else
    fail "status.sh: advisory section, upstream live check, upgrade hint"
fi

# --- 8. scan script: untrusted-input guard --------------------------------------------

# scripts/advisory-watch.sh feeds EXTERNAL data (the GitHub advisory feed)
# into gh argv and a --search query. No shell re-parsing exists (all
# expansions double-quoted, printf %s, free text only in the body file),
# but semantics can be attacked — the guard function shape-validates
# every field that leaves the script as argv/query. Static extraction,
# same technique as test-status.sh's backend case.
SCAN="$SCRIPT_DIR/../../scripts/advisory-watch.sh"
if [ -n "$(extract_func "$SCAN" scan_advisory_valid)" ]; then
    pass "advisory-watch.sh: guard function extractable"
else
    fail "advisory-watch.sh: guard function extractable"
fi
eval "$(extract_func "$SCAN" scan_advisory_valid)"

# the real feed shape stays usable (spaces in comparators tolerated)
if scan_advisory_valid "GHSA-632h-h47v-g4x4" "high" ">=1.14.30, < 1.18.22" "1.18.22"; then
    pass "scan guard: well-formed advisory passes"
else
    fail "scan guard: well-formed advisory passes"
fi
# no patched version yet (real advisories can lack one) stays usable
if scan_advisory_valid "GHSA-632h-h47v-g4x4" "critical" "<1.0.216" ""; then
    pass "scan guard: empty patched (no fix yet) passes"
else
    fail "scan guard: empty patched (no fix yet) passes"
fi
# semantic injection into the dedup search query: space + GitHub qualifier
if scan_advisory_valid "GHSA-x is:closed in:title" "high" "<1.0.216" "1.0.216"; then
    fail "scan guard: search-qualifier smuggling rejected"
else
    pass "scan guard: search-qualifier smuggling rejected"
fi
# shell metacharacters must stay literal data — and be rejected outright;
# single quotes hand the payload to the guard as TEXT, the marker file
# proves nothing anywhere ever executed it
PWNED_DIR="$(work_new)"
PWNED="$PWNED_DIR/pwned"
if scan_advisory_valid 'GHSA-632h$(touch '"$PWNED"')' "high" "<1.0.216" "1.0.216"; then
    fail "scan guard: command-substitution payload rejected"
else
    pass "scan guard: command-substitution payload rejected"
fi
if [ -e "$PWNED" ]; then
    fail "scan guard: payload never executed (marker file must not exist)"
else
    pass "scan guard: payload never executed (marker file must not exist)"
fi
rm -rf "$PWNED_DIR"
if scan_advisory_valid "GHSA-x; gh repo delete" "high" "<1.0.216" "1.0.216"; then
    fail "scan guard: semicolon payload rejected"
else
    pass "scan guard: semicolon payload rejected"
fi
# a tab smuggled into a field shifts the TSV columns — the shape checks
# catch the resulting garbage severity
if scan_advisory_valid "GHSA-x" "high	extra" "<1.0.216" "1.0.216"; then
    fail "scan guard: TSV column shift (garbage severity) rejected"
else
    pass "scan guard: TSV column shift (garbage severity) rejected"
fi
if scan_advisory_valid "GHSA-x" "high" ">=1.0.0 || rm -rf /" "1.0.216"; then
    fail "scan guard: shell-syntax in ranges rejected"
else
    pass "scan guard: shell-syntax in ranges rejected"
fi
if scan_advisory_valid "GHSA-x" "high" ">=1.0.0" "1.0.216 && evil"; then
    fail "scan guard: shell-syntax in patched rejected"
else
    pass "scan guard: shell-syntax in patched rejected"
fi
# quoting discipline stays in place: the id only ever reaches argv inside
# double quotes, free text only the body file
if live_src "$SCAN" | grep -q -- '--search "\$ID in:title"' &&
    live_src "$SCAN" | grep -q -- '--title "New upstream advisory \$ID affects opencode"' &&
    ! grep -q 'eval ' "$SCAN"; then
    pass "advisory-watch.sh: quoted argv only, no eval"
else
    fail "advisory-watch.sh: quoted argv only, no eval"
fi

# --- 9. feed boundary: separator, null fields, medium vocabulary ---------------
# 0.0.43a F1/F2/F7: the feed line format is '|'-separated (a tab is POSIX
# IFS whitespace — empty fields collapse and shift columns under read),
# JSON null fields coerce to "" instead of killing the parse, and the
# shell boundary maps GitHub's "medium" onto the kit's "moderate".
FEED_PY="$(work_new_file)"
sed -n "/python3 -c '/,/2>\\/dev\\/null); then/p" "$SCAN" |
    sed -e "1s/^.*python3 -c '//" -e '$d' >"$FEED_PY"
if [ -s "$FEED_PY" ] && grep -q '^import json,sys' "$FEED_PY"; then
    pass "advisory-watch.sh: feed parser extractable"
else
    fail "advisory-watch.sh: feed parser extractable"
fi
FEED_JSON="$(work_new_file)"
cat >"$FEED_JSON" <<'EOF'
[
 {"ghsa_id":"GHSA-1111-1111-1111","severity":"medium","html_url":"https://example/1",
  "summary":"medium advisory",
  "vulnerabilities":[{"vulnerable_version_range":">=1.0.0","patched_versions":null}]},
 {"ghsa_id":"GHSA-2222-2222-2222","severity":null,"html_url":"https://example/2",
  "summary":"null severity",
  "vulnerabilities":[{"vulnerable_version_range":"<2.0.0","patched_versions":null}]},
 {"ghsa_id":null,"severity":null,"html_url":null,"summary":null,"vulnerabilities":[]},
 {"ghsa_id":"GHSA-4444-4444-4444","severity":"low","html_url":"https://example/4",
  "summary":"path traversal | arbitrary file write",
  "vulnerabilities":[{"vulnerable_version_range":">=1.0.0","patched_versions":null}]}
]
EOF
FEED_OUT="$(python3 "$FEED_PY" <"$FEED_JSON" 2>/dev/null)" &&
    pass "feed parser: null fields do not kill the parse (F7)" ||
    fail "feed parser: null fields do not kill the parse (F7)"
EXPECT1='GHSA-1111-1111-1111|medium|>=1.0.0||medium advisory|https://example/1'
EXPECT2='GHSA-2222-2222-2222||<2.0.0||null severity|https://example/2'
EXPECT3='|||||'
if printf '%s\n' "$FEED_OUT" | grep -qxF "$EXPECT1"; then
    pass "feed parser: empty patched field survives as an empty '|' field (F2)"
else
    fail "feed parser: empty patched field survives as an empty '|' field (F2)"
fi
if printf '%s\n' "$FEED_OUT" | grep -qxF "$EXPECT2"; then
    pass "feed parser: null severity coerces to an empty field (F7)"
else
    fail "feed parser: null severity coerces to an empty field (F7)"
fi
if printf '%s\n' "$FEED_OUT" | grep -qxF "$EXPECT3"; then
    pass "feed parser: an all-null advisory yields six empty fields"
else
    fail "feed parser: an all-null advisory yields six empty fields"
fi
EXPECT4='GHSA-4444-4444-4444|low|>=1.0.0||path traversal arbitrary file write|https://example/4'
if printf '%s\n' "$FEED_OUT" | grep -qxF "$EXPECT4"; then
    pass "feed parser: a '|' in the summary is stripped to a space — six fields stay six (#1177 point 2)"
else
    fail "feed parser: summary pipe not stripped, fields shift (#1177 point 2)"
fi

# hostile-locale pin (#510 M3): the feed is UTF-8 JSON with free-text
# summaries; under a 7-bit locale the unpinned parser used to die on
# the whole-document json.load decode AND on the summary print, and the
# caller reports the misleading "failed to parse the upstream feed".
# Buffer read + guarded stdout reconfigure (#485 F22/F23 shapes): the
# summary must round-trip. The shipped parser invokes python3 WITHOUT
# -I, so PYTHONIOENCODING=ascii is honored here (strict stdin AND
# strict stdout — the full failure mode); the extracted parser below
# runs under the same shape. Control arm first (harness #510).
P510="$(hostile_stdio_python)"
if printf '{"k":"Pr\303\274fung"}' | PATH="$P510:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 \
    PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
    python3 -c 'import json,sys; json.load(sys.stdin)' >/dev/null 2>&1; then
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
else
    pass "control arm: strict 7-bit stdin kills the unpinned decode (#510)"
fi
FEED_JSON_NB="$(work_new_file)"
cat >"$FEED_JSON_NB" <<'EOF'
[{"ghsa_id":"GHSA-3333-3333-3333","severity":"low","html_url":"https://example/3",
  "summary":"Prüfung: nicht-ASCII Zusammenfassung",
  "vulnerabilities":[{"vulnerable_version_range":">=1.0.0","patched_versions":null}]}]
EOF
FEED_NB_RC=0
FEED_NB_OUT="$(PATH="$P510:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 \
    PYTHONIOENCODING=ascii python3 "$FEED_PY" <"$FEED_JSON_NB" 2>/dev/null)" || FEED_NB_RC=$?
if [ "$FEED_NB_RC" = 0 ] &&
    printf '%s\n' "$FEED_NB_OUT" | grep -qF "Prüfung: nicht-ASCII Zusammenfassung"; then
    pass "feed parser: non-ASCII summary round-trips under the 7-bit locale (#510 M3)"
else
    fail "feed parser must survive a non-ASCII summary under LC_ALL=C (rc=$FEED_NB_RC out=$FEED_NB_OUT) (#510 M3)"
fi

rm -f "$FEED_PY" "$FEED_JSON"

# reader side: '|' IFS + the medium->moderate boundary mapping + known-id
# dedup BEFORE shape validation (a curated advisory must not keep the
# daily watch red on upstream shape drift).
if grep -qF "while IFS='|' read -r ID SEVERITY RANGES PATCHED SUMMARY URL" "$SCAN"; then
    pass "advisory-watch.sh: reader parses the non-whitespace separator (F2)"
else
    fail "advisory-watch.sh: reader parses the non-whitespace separator (F2)"
fi
if grep -qF 'medium) SEVERITY=moderate ;;' "$SCAN"; then
    pass "advisory-watch.sh: GitHub's medium maps to the kit's moderate (F1)"
else
    fail "advisory-watch.sh: GitHub's medium maps to the kit's moderate (F1)"
fi
_known_ln="$(live_src "$SCAN" | grep -n 'grep -qxF "\$ID"' | head -1 | cut -d: -f1)"
_valid_ln="$(live_src "$SCAN" | grep -n 'scan_advisory_valid "\$ID"' | head -1 | cut -d: -f1)"
if [ -n "$_known_ln" ] && [ -n "$_valid_ln" ] && [ "$_known_ln" -lt "$_valid_ln" ]; then
    pass "advisory-watch.sh: known-id dedup runs before shape validation (F1)"
else
    fail "advisory-watch.sh: known-id dedup runs before shape validation (F1)"
fi
# V12: the gh-issue dedup must also run before validation, and the id
# charset gate must precede BOTH dedups (the gh search embeds the id).
_tracked_ln="$(live_src "$SCAN" | grep -n 'TRACKED=\$(gh issue list' | head -1 | cut -d: -f1)"
_idclean_ln="$(live_src "$SCAN" | grep -n 'scan_id_clean "\$ID"' | head -1 | cut -d: -f1)"
if [ -n "$_idclean_ln" ] && [ -n "$_tracked_ln" ] && [ "$_idclean_ln" -lt "$_tracked_ln" ] &&
    [ -n "$_valid_ln" ] && [ "$_tracked_ln" -lt "$_valid_ln" ]; then
    pass "advisory-watch.sh: id gate -> both dedups -> validation (V12)"
else
    fail "advisory-watch.sh: id gate -> both dedups -> validation (V12)"
fi
if [ -n "$(extract_func "$SCAN" scan_id_clean)" ]; then
    eval "$(extract_func "$SCAN" scan_id_clean)"
    if scan_id_clean "GHSA-632h-h47v-g4x4"; then
        pass "scan id gate: well-formed id passes"
    else
        fail "scan id gate: well-formed id passes"
    fi
    if scan_id_clean "GHSA-x is:closed in:title"; then
        fail "scan id gate: search-qualifier smuggling rejected"
    else
        pass "scan id gate: search-qualifier smuggling rejected"
    fi
else
    fail "advisory-watch.sh: id gate extractable (V12)"
fi
# V4: the builder joins multi-package patched_versions with ", " — the
# validator must accept per-element shape, not reject the comma outright.
if scan_advisory_valid "GHSA-632h-h47v-g4x4" "high" ">=1.14.30, < 1.18.22" "2.0.18, 2.0.18"; then
    pass "scan guard: multi-package patched (two same-target entries) passes (V4)"
else
    fail "scan guard: multi-package patched (two same-target entries) passes (V4)"
fi
if scan_advisory_valid "GHSA-632h-h47v-g4x4" "high" ">=1.14.30" "1.18.22, 1.19.0"; then
    pass "scan guard: comma'd backport patch string passes (V4)"
else
    fail "scan guard: comma'd backport patch string passes (V4)"
fi
if scan_advisory_valid "GHSA-632h-h47v-g4x4" "high" "<1.0.216" "1.2, abc"; then
    fail "scan guard: garbage element inside patched rejected (V4)"
else
    pass "scan guard: garbage element inside patched rejected (V4)"
fi

# --- 10. dedup probe fails loud (#485 F26) ---------------------------------
# The gh-issue dedup used to swallow probe failures (`|| echo 0`): a
# transient gh error read as "not tracked" — a duplicate tracking issue
# was opened and the daily watch exited GREEN. Behavioral drive, the
# way CI observes it: the whole script runs against a fake feed (curl
# stub) and a gh stub that fails exactly like a transient API error;
# the probe must die loudly instead of falling through to the create
# arm (OPK_SCAN_DRY_RUN keeps that arm inert either way).
AWWORK="$(work_new)" || {
    echo "security advisory tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$AWWORK/bin"
cat >"$AWWORK/bin/curl" <<'AWCURL'
#!/bin/sh
# fake upstream feed: one unknown but well-formed advisory
cat <<'JSON'
[{"ghsa_id":"GHSA-9999-zzzz-9999","severity":"low","html_url":"https://example/x","summary":"probe pin","vulnerabilities":[{"vulnerable_version_range":">=1.0.0","patched_versions":"1.0.1"}]}]
JSON
AWCURL
cat >"$AWWORK/bin/gh" <<'AWGH'
#!/bin/sh
echo "gh-stub: simulated transient failure" >&2
exit 1
AWGH
chmod +x "$AWWORK/bin/curl" "$AWWORK/bin/gh"
_aw_rc=0
GITHUB_REPOSITORY=owner/repo OPK_SCAN_DRY_RUN=1 PATH="$AWWORK/bin:$PATH" \
    sh "$SCAN" >"$AWWORK/out" 2>"$AWWORK/err" || _aw_rc=$?
if [ "$_aw_rc" -ne 0 ] && grep -q "gh issue list failed" "$AWWORK/err"; then
    pass "advisory-watch.sh: transient gh failure dies loud, never reads as not-tracked (F26)"
else
    fail "advisory-watch.sh: dedup probe fail-open (rc=$_aw_rc, stderr: $(head -2 "$AWWORK/err" 2>/dev/null))"
fi
if ! grep -q "would open" "$AWWORK/out"; then
    pass "advisory-watch.sh: a failed probe never reaches the create arm (F26)"
else
    fail "advisory-watch.sh: the failed probe fell through to issue creation (F26)"
fi
# The fail-open shape stays gone (raw grep, the absence carve-out: a
# commented-out residue still trips).
check_absent "advisory-watch.sh: no fail-open '|| echo 0' probe residue (F26)" "$SCAN" \
    -F -- ' || echo 0)'
rm -rf "$AWWORK"

# --- 11. feed fetch authenticates when GH_TOKEN is set (shared runner IPs) --
# The feed curl used to run anonymous: api.github.com's anonymous budget is
# 60 req/h per IP and CI runner IPs are shared across every tenant's
# workflows, so the daily watch raced strangers' traffic and died red at the
# fetch before the parser ran (2026-11-29: scheduled run and its manual
# re-run, ~13h apart, both failed there while the same URL answered 200
# authenticated). Behavioral pins on the argv the fetch actually sends:
# Bearer header with GH_TOKEN, no header without — and BOTH arms must still
# reach the dry-run create arm ("would open"), so the new conditional cannot
# rot into a path that silently skips the feed.
AWWORK2="$(work_new)" || {
    echo "security advisory tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$AWWORK2/bin"
cat >"$AWWORK2/bin/curl" <<'AWCURL2'
#!/bin/sh
# record the invocation, then serve a well-formed fake feed
printf '%s\n' "$@" >>"${OPK_AW_CURL_ARGS:?}"
cat <<'JSON'
[{"ghsa_id":"GHSA-7777-xxxx-7777","severity":"low","html_url":"https://example/z","summary":"auth pin","vulnerabilities":[{"vulnerable_version_range":">=3.0.0","patched_versions":"3.0.1"}]}]
JSON
AWCURL2
cat >"$AWWORK2/bin/gh" <<'AWGH2'
#!/bin/sh
# dedup probe: nothing tracked (dry run keeps the create arm inert)
echo 0
AWGH2
chmod +x "$AWWORK2/bin/curl" "$AWWORK2/bin/gh"
AW_RC=0
GH_TOKEN=ghs_test-token-not-real GITHUB_REPOSITORY=owner/repo OPK_SCAN_DRY_RUN=1 \
    OPK_AW_CURL_ARGS="$AWWORK2/capture-auth" PATH="$AWWORK2/bin:$PATH" \
    sh "$SCAN" >"$AWWORK2/out-auth" 2>"$AWWORK2/err-auth" || AW_RC=$?
if [ "$AW_RC" -eq 0 ] &&
    grep -qF "Bearer ghs_test-token-not-real" "$AWWORK2/capture-auth" &&
    grep -qF "would open" "$AWWORK2/out-auth"; then
    pass "advisory-watch.sh: feed fetch sends the GH_TOKEN bearer header (shared-runner-IP fix)"
else
    fail "advisory-watch.sh: feed fetch missed the GH_TOKEN bearer header (rc=$AW_RC, stderr: $(head -2 "$AWWORK2/err-auth" 2>/dev/null))"
fi
AW_RC=0
GH_TOKEN= GITHUB_REPOSITORY=owner/repo OPK_SCAN_DRY_RUN=1 \
    OPK_AW_CURL_ARGS="$AWWORK2/capture-anon" PATH="$AWWORK2/bin:$PATH" \
    sh "$SCAN" >"$AWWORK2/out-anon" 2>"$AWWORK2/err-anon" || AW_RC=$?
if [ "$AW_RC" -eq 0 ] &&
    ! grep -qi '^authorization' "$AWWORK2/capture-anon" &&
    grep -qF "would open" "$AWWORK2/out-anon"; then
    pass "advisory-watch.sh: feed fetch stays anonymous without GH_TOKEN"
else
    fail "advisory-watch.sh: anonymous fetch regressed (rc=$AW_RC, argv: $(head -3 "$AWWORK2/capture-anon" 2>/dev/null))"
fi
rm -rf "$AWWORK2"

echo ""
if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All security advisory tests passed.$NC"
exit 0
