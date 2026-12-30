#!/bin/sh
# test-leg-census.sh -- the standing zero gate over the blind check()
# && leg class (opk-agent-feedback#433; the #1129 census, converted by
# PR #1203) + the census tool's discrimination arms.
#
# The class: a check/check_live/check_absent call leg followed by a
# top-level `&&` whose next leg is not itself a check-family call --
# the suffix leg counts nowhere (check ends rc 0 on both verdict
# paths) and under a set -e suite aborts the run. The canonical
# walker is tests/unit/lib/leg_census.py (reuses the pinned
# rider_detect joiner/tokenizer -- single-sourced quoting machinery,
# not a re-derivation). The tree-wide census leg below is the
# enforcement: a new blind leg anywhere in the tracked test tree
# reddens the suite instead of waiting for the next manual census.
#
# Arms (fixtures written to scratch; tags keep the assertions
# leg-specific):
#   members (1 row each): plain top-level, backslash continuation,
#     trailing-&& continuation, two-blind-suffix statement (one row),
#     !-headed suffix, check_live-headed, check_absent-headed, and a
#     trailing comment whose apostrophe forces the tokenizer's
#     commenter pass (the member must survive the rescue),
#   non-members (0 rows): && inside the check's argument string, the
#     conditional-check idiom, both-arms-check, if-form, a
#     subshell-led check, a full-comment line,
#   heredoc data: a member shape inside a heredoc body must NOT flag
#     while the code behind the terminator still does, and a `<<`
#     inside a string must not start a body that swallows the next
#     line,
#   guards: no-args rc 1, unreadable file rc 2, clean file rc 0.
#
# Sabotage duty for the zero leg (committed tree, then content-based
# restore + re-run green): plant a real blind leg into any tracked
# suite file and observe the census leg red with the planted row.
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/lib/harness.sh"

TOOL="$SCRIPT_DIR/lib/leg_census.py"
REPO="$SCRIPT_DIR/../.."
WORK="$(work_new)"

# --- guards -------------------------------------------------------------------
_g_rc=0
_g_out="$(python3 "$TOOL" 2>&1)" || _g_rc=$?
check "guard: no files given fails loud (rc 1)" [ "$_g_rc" = 1 ]
# Captured-output pins: raw printf-stdin shape, not the strict sh -c
# grammar -- the capture carries no comment-line structure, so the
# rider demand does not apply (conventions.md "Source-counting pins");
# the sh -c spelling gates as rule 3 since #1228 registered the
# same-dir TOOL binding transitively into the captures.
if printf '%s' "$_g_out" | grep -q 'leg_census.py: no files given'; then
    pass "guard: the no-files message names the tool"
else
    fail "guard: the no-files message names the tool"
fi

_g2_rc=0
_g2_out="$(python3 "$TOOL" "$WORK/does-not-exist.sh" 2>&1)" || _g2_rc=$?
check "guard: unreadable file fails loud (rc 2, no silent corpus shrink)" [ "$_g2_rc" = 2 ]
if printf '%s' "$_g2_out" | grep -qF "unreadable $WORK/does-not-exist.sh"; then
    pass "guard: the unreadable message names the file"
else
    fail "guard: the unreadable message names the file"
fi

printf 'check "legcensus cleanfile" true\n' >"$WORK/clean.sh"
_g3_rc=0
_g3_out="$(python3 "$TOOL" "$WORK/clean.sh" 2>&1)" || _g3_rc=$?
check "guard: clean file scans rc 0" [ "$_g3_rc" = 0 ]
_g3_n="$(printf '%s\n' "$_g3_out" | grep -c '^MEMBER' || true)"
check "guard: clean file yields zero member rows" [ "$_g3_n" = 0 ]

# --- member arms ---------------------------------------------------------------
# The fixture strings keep every && inside one quoted printf token, so
# this suite's own source stays out of its own tree-wide census.
printf '%s\n' \
    'check "legcensus plainmember" true && [ -z "$V" ]' \
    'check "legcensus contmember" true \' \
    '    && [ -z "$V" ]' \
    'check "legcensus eolmember" true &&' \
    '[ -z "$V" ]' \
    'check "legcensus twosuffix" true && [ -z "$A" ] && ! grep -q x f' \
    'check "legcensus bangsuffix" true && ! grep -q x f' \
    'check_live "legcensus livemember" f -qF x && [ -z "$V" ]' \
    'check_absent "legcensus absentmember" f -q x && [ -z "$V" ]' \
    "check \"legcensus trailcomment\" true && [ -z \"\$V\" ] # it's silent" \
    'x="a << b"' \
    'check "legcensus instrheredoc" true && [ -z "$V" ]' \
    >"$WORK/members.sh"
_m_out="$(python3 "$TOOL" "$WORK/members.sh" 2>/dev/null)"
_m_n="$(printf '%s\n' "$_m_out" | grep -c '^MEMBER' || true)"
check "member arms: the member fixture yields exactly 9 rows" [ "$_m_n" = 9 ]
for _tag in plainmember contmember eolmember twosuffix bangsuffix \
    livemember absentmember trailcomment instrheredoc; do
    _n="$(printf '%s\n' "$_m_out" | grep -c "legcensus $_tag" || true)"
    check "member arm: $_tag flags exactly once" [ "$_n" = 1 ]
done

# --- non-member arms ------------------------------------------------------------
printf '%s\n' \
    'check "legcensus instring" sh -c '"'"'foo && bar'"'"' _ x' \
    'grep -q x f && check "legcensus condidiom" true || check "legcensus condidiom" false' \
    'check "legcensus botharms" true && check "legcensus botharms2" true' \
    'if check_live "legcensus ifform" f -q x; then :; fi' \
    '( check "legcensus subshellled" true ) && [ -z "$V" ]' \
    '# check "legcensus commentedmember" true && [ -z "$V" ]' \
    >"$WORK/nonmembers.sh"
_nm_out="$(python3 "$TOOL" "$WORK/nonmembers.sh" 2>/dev/null)"
_nm_n="$(printf '%s\n' "$_nm_out" | grep -c '^MEMBER' || true)"
check "non-member arms: the non-member fixture yields zero rows" [ "$_nm_n" = 0 ]
for _tag in instring condidiom botharms ifform subshellled commentedmember; do
    _n="$(printf '%s\n' "$_nm_out" | grep -c "legcensus $_tag" || true)"
    check "non-member arm: $_tag stays out (counted compound / both arms / syntax)" \
        [ "$_n" = 0 ]
done

# --- heredoc data arms -----------------------------------------------------------
printf '%s\n' \
    'cat <<EOF' \
    'check "legcensus heredocdata" true && [ -z "$V" ]' \
    'EOF' \
    'check "legcensus afterheredoc" true && [ -z "$V" ]' \
    >"$WORK/heredoc.sh"
_h_out="$(python3 "$TOOL" "$WORK/heredoc.sh" 2>/dev/null)"
_h_body="$(printf '%s\n' "$_h_out" | grep -c 'legcensus heredocdata' || true)"
check "heredoc arm: a member shape inside a heredoc body stays data" [ "$_h_body" = 0 ]
_h_after="$(printf '%s\n' "$_h_out" | grep -c 'legcensus afterheredoc' || true)"
check "heredoc arm: the code behind the terminator still scans (member)" [ "$_h_after" = 1 ]

# --- the standing tree-wide zero gate ---------------------------------------------
_census_files="$(git -C "$REPO" ls-files -- tests/ | grep -E '\.sh$' | grep -v '^tests/e2e/dumps/' || true)"
check "census corpus: tracked test scripts enumerated (a broken corpus must fail loud)" \
    test -n "$_census_files"
_census_rc=0
_census_out="$(printf '%s\n' "$_census_files" | xargs python3 "$TOOL" 2>&1)" || _census_rc=$?
check "census tool: scans the whole corpus without dying" [ "$_census_rc" = 0 ]
_census_n="$(printf '%s\n' "$_census_out" | grep -c '^MEMBER' || true)"
check "tree-wide census: zero blind check-family && legs (standing gate, opk-agent-feedback#433)" \
    [ "$_census_n" = 0 ]

# #1261 b B1: the leg_census driver carries the dont_write_bytecode
# flag BEFORE its rider_detect import — the import's bytecode-cache
# write precedes the imported module's body (the #1261 a A1 class),
# so without this flag a __pycache__ lands beside the lib module on
# every suite run.
_LC_FLAGGED="$(live_src "$SCRIPT_DIR/lib/leg_census.py" | grep -cF 'sys.dont_write_bytecode = True')" || _LC_FLAGGED=0
check "#1261 b B1: leg_census carries the dont_write_bytecode flag" \
    [ "$_LC_FLAGGED" -eq 1 ]

# --- summary -----------------------------------------------------------------------
if [ "$failures" -gt 0 ]; then
    printf '%s\n' "leg-census tests FAILED ($failures) — census output tail:" >&2
    printf '%s\n' "$_census_out" | tail -5 >&2
    exit 1
fi
echo "All leg-census tests passed."
