#!/bin/sh
# Conf-identity charset-gate idiom census (issues #670 a M2, #860,
# #892, #896): every shipped charset gate over a conf-derived
# user/group name carries the full three-leg house pattern,
# byte-identical:
#
#   *[!A-Za-z0-9_.-]* | [.-]* | *[.]
#
# The class drifted twice before it had a gate: the #896 S4/S5 sites
# were pre-idiom spellings (missing the [.-]*/[.] edge arms) that no
# suite caught for months — the 15-site idiom census in the pr-00894
# round a review found them, not a gate. This suite is the
# learnings.md "When a rule fails" escalation for the class: the
# invariant itself fails the suite, so the next partial-idiom or
# re-spelled gate reddens the unit lane instead of a review round.
#
# The floor numbers are CURRENT-CENSUS floors, not rosters: a wave
# that legitimately removes a gate (or adds one) updates them in the
# same PR and says so in its record — a silent drop means a gate lost
# the idiom bytes.
# Run: sh tests/unit/test-charset-gate-idiom.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Shared harness (issue #394): pass/fail + counters + the work registry
# (issue #395) -- the harness owns cleanup, no trap of our own.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)" || {
    echo "charset-gate census: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

echo ""
echo "Charset-Gate Idiom Census (#670 a M2 class: #860, #892, #896)"
echo "============================================================="
echo ""

# The scan set: every shipped shell surface (the conf-reader-strip
# corpus shape — entry, umask.sh, bin/, management/, sh/, git-heal
# scripts and hooks). The identity gates live in the same corpus that
# owns the conf readers; the tui TSX readers carry no shell case gate.
set --
for f in "$REPO/files/install.sh" "$REPO/files/etc/umask.sh" \
    "$REPO/files/opencode-permissions-kit-lib"/bin/* \
    "$REPO/files/opencode-permissions-kit-lib"/management/*.sh \
    "$REPO/files/opencode-permissions-kit-lib"/sh/*.sh \
    "$REPO/files/opencode-permissions-kit-lib"/git-heal/heal-index-head \
    "$REPO/files/opencode-permissions-kit-lib"/git-heal/hooks/*; do
    [ -f "$f" ] && set -- "$@" "$f"
done

# --- 1. the checks discriminate both directions (executed, not inferred) ----
# Scratch copies of the real shapes; the same grep pair the corpus scan
# runs decides each. The sabotage shape is the DRIFTED spelling, never
# a commented-out line (the drift is the finding).
printf 'case "$u" in\n    *[!A-Za-z0-9_.-]*) echo bad ;;\nesac\n' >"$WORK/partial.sh"
_p="$(grep -hF '*[!A-Za-z0-9_.-]*' "$WORK/partial.sh" | grep -vF '| [.-]* | *[.]' || true)"
if [ -n "$_p" ]; then
    pass "scanner: a partial-idiom gate line is flagged (red direction)"
else
    fail "scanner: partial-idiom probe not flagged"
fi

printf 'case "$u" in\n    *[!A-Za-z0-9_.-]* | [.-]* | *[.]) echo bad ;;\nesac\n' >"$WORK/full.sh"
_p="$(grep -hF '*[!A-Za-z0-9_.-]*' "$WORK/full.sh" | grep -vF '| [.-]* | *[.]' || true)"
if [ -z "$_p" ]; then
    pass "scanner: a canonical gate line stays clean (green direction)"
else
    fail "scanner: canonical probe flagged ($_p)"
fi

# An arm-REORDERED spelling keeps both arms but breaks the canonical
# byte order — the same-line check must flag it too (the census pins
# byte-identity, not arm presence).
printf 'case "$u" in\n    *[.] | [.-]* | *[!A-Za-z0-9_.-]*) echo bad ;;\nesac\n' >"$WORK/reordered.sh"
_p="$(grep -hF '*[!A-Za-z0-9_.-]*' "$WORK/reordered.sh" | grep -vF '| [.-]* | *[.]' || true)"
if [ -n "$_p" ]; then
    pass "scanner: an arm-reordered gate line is flagged"
else
    fail "scanner: reordered probe not flagged"
fi

# A different-class charset (the files.md path gate at
# git-protection-core's _gp_root_ok) stays OUT of the identity census —
# the needle is the identity charset's own bracket expression.
printf 'case "$p" in\n    *[!A-Za-z0-9._/+-]*) echo bad ;;\nesac\n' >"$WORK/other-class.sh"
_p="$(grep -hF '*[!A-Za-z0-9_.-]*' "$WORK/other-class.sh" || true)"
if [ -z "$_p" ]; then
    pass "scanner: a different-class charset gate stays out of the census"
else
    fail "scanner: foreign-class probe matched the identity needle ($_p)"
fi

# --- 2. the shipped corpus: no partial idiom -------------------------------------
# Every shipped line naming the identity charset's negated class also
# carries the two edge arms, byte-identical, on the SAME line (POSIX
# case grammar keeps one arm's alternatives on one physical line —
# agent/conventions.md "Shell semantics"; a wrapped list is
# unparseable shell and lint-red, so the same-line check cannot miss a
# real gate).
_partial="$(grep -hF '*[!A-Za-z0-9_.-]*' -- "$@" | grep -vF '| [.-]* | *[.]' || true)"
if [ -z "$_partial" ]; then
    pass "corpus: every identity-charset gate line carries the full three-leg pattern"
else
    fail "corpus: partial/re-spelled charset gate(s) ($(printf '%s' "$_partial" | head -3 | tr '\n' ';'))"
fi

# --- 3. the exact pattern, counted -----------------------------------------------
# Byte-exact census floor: the full pattern as ONE fixed string. The
# partial check above enforces the canonical bytes on every needle
# line; this floor catches a corpus collapse (a wave deleting gates
# without updating the census — the floor regen is a conscious act,
# the header says so).
_exact="$(grep -hF '*[!A-Za-z0-9_.-]* | [.-]* | *[.]' -- "$@" | wc -l)"
_hfiles="$(grep -lF '*[!A-Za-z0-9_.-]*' -- "$@" | wc -l)"
if [ "${_exact:-0}" -ge 35 ] && [ "${_hfiles:-0}" -ge 19 ]; then
    pass "corpus: ${_exact} canonical pattern lines over ${_hfiles} files (floors 35/19)"
else
    fail "corpus: census collapsed (lines=${_exact:-0} files=${_hfiles:-0}, floors 35/19 — a gate lost the idiom bytes or the floors are stale)"
fi

suite_done "charset-gate idiom census tests"
