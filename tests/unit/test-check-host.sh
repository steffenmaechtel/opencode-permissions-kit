#!/bin/sh
# test-check-host.sh — gh version warning arms in check-host.sh (issue #335).
# MINI pin by maintainer direction: behavioral arms only.
# Run: sh tests/unit/test-check-host.sh

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# Shared harness (issue #444 adoption, trap-only class): the suite keeps
# its own arm()/fails rows -- adoption covers the scratch receiver, which
# registers with the work registry (issue #395); the local trap is gone
# (a local trap would disarm the central registry trap).
. "$REPO_ROOT/tests/unit/lib/harness.sh"
# Loud scratch guard (#441 a B1 class swept to the adopted suites): no
# set -e here, so a failed work_new would leave WORK empty and every
# fixture write would degenerate to a root-level literal ("/gh"). Abort
# loud instead.
WORK="$(work_new)" || {
    echo "test-check-host: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
fails=0
# the threshold under test comes from the script itself, so a GH_MIN bump
# cannot leave the pin asserting a stale number (col-0 anchor: a commented
# GH_MIN line does not match)
# Readability guard (#938 T1, the #818 a T1 peer discipline): an
# unreadable check-host.sh yielded an empty GHMIN — the arms then
# mismatched their phrase rows and the suite reds as "gh X should
# report 'warn'" instead of naming the real cause. Die loud naming the
# file, before the extraction (the suite's setup-death shape).
[ -r "$REPO_ROOT/tests/check-host.sh" ] || {
    echo "test-check-host: unreadable input: $REPO_ROOT/tests/check-host.sh — fix host perms (#938)" >&2
    exit 1
}
GHMIN="$(sed -n 's/^GH_MIN="//p' "$REPO_ROOT/tests/check-host.sh" | sed 's/"$//')"

arm() { # <fake-gh-version> <want: warn|ok>
    printf '#!/bin/sh\necho "gh version %s (2026-02-23)"\n' "$1" >"$WORK/gh"
    chmod +x "$WORK/gh"
    out="$(PATH="$WORK:$PATH" sh "$REPO_ROOT/tests/check-host.sh" 2>&1)"
    hits() { printf '%s\n' "$out" | grep -qF -- "$1"; }
    if [ "$2" = warn ]; then
        if ! hits "issue #335" || ! hits "--json" || ! hits "below gh $GHMIN" ||
            printf '%s\n' "$out" | grep -q "missing:.*gh"; then rc=1; else rc=0; fi
    elif hits "agent issue/PR workflow ($1 >= $GHMIN)"; then rc=0; else rc=1; fi
    if [ "$rc" -eq 0 ]; then
        echo "ok:   gh $1 -> $2"
    else
        echo "FAIL: gh $1 should report '$2'"
        fails=$((fails + 1))
    fi
}

arm 2.45.0 warn # the Ubuntu-ESM-pinned distro version
arm 2.9 warn    # numeric compare: 9 < 87 — a string compare reads "2.9" as
#            >= "2.87" and would report ok (the discriminating arm, #339 a F1)
arm devel warn # unparseable version -> sed extraction non-match (empty capture)
arm 2.87 ok    # the minimum itself
arm 2.87.3 ok

# Header↔row agreement (#970 T1): every blocking `check` row's tool is
# named in the script's own "Required for the unit suite" header block.
# The rows anchor col-0 (`check`, never `check_opt` — opt rows are
# informational; a commented-out row drops out by the same anchor, so
# the required set only counts live rows). The header span stays RAW by
# design: the pinned bytes ARE comment lines (a comment-strip rider
# would delete them — the recorded inversion class); the #970 T1
# omission survived two header edit waves as exactly this drift.
chk_rows="$(grep -E '^check [A-Za-z0-9_]+' "$REPO_ROOT/tests/check-host.sh" | awk '{print $2}')"
chk_hdr="$(sed -n '/^# Required for the unit suite/,/^# Optional/{/^# Optional/!p;}' "$REPO_ROOT/tests/check-host.sh")"
chk_miss=""
# A span that still contains live `check` rows can only come from the
# end anchor no longer matching (the sed range ran to EOF) — the
# vacuous green this pin exists to prevent (#1187 a A1): fail loud.
if printf '%s\n' "$chk_hdr" | grep -q '^check '; then
    chk_miss="$chk_miss hdr-span(eof-run)"
fi
for t in $chk_rows; do
    printf '%s\n' "$chk_hdr" | grep -qE "(^|[^A-Za-z0-9_-])$t([^A-Za-z0-9_-]|$)" || chk_miss="$chk_miss $t"
done
chk_n="$(printf '%s' "$chk_rows" | wc -w | tr -d ' ')"
if [ -n "$chk_rows" ] && [ -z "$chk_miss" ]; then
    echo "ok:   header required-list names every blocking check row ($chk_n tools)"
else
    echo "FAIL: header required-list omits blocking tool(s):$chk_miss (rows: $chk_rows)"
    fails=$((fails + 1))
fi

[ "$fails" -eq 0 ] && echo "test-check-host: passed" || exit 1
