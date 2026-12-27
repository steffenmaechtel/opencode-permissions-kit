#!/bin/sh
# rules-revisit.sh -- record a rule-meta revisit (rollout phase 4)
#
# The mechanical half of a revisit (internal/records/rules-meta.md,
# "Revisit workflow"). The judgment half is the agent's: read the
# rationale, run its Check: probe where present, decide whether the
# external fact still holds. Then record the outcome:
#
#   sh scripts/rules-revisit.sh RM-NNNN clean    ["note"]
#   sh scripts/rules-revisit.sh RM-NNNN findings "what no longer holds"
#
#   clean     -- the rationale holds; the ladder goes up one step
#                (1m -> 6m -> 1y -> 2y; 2y is the max, a clean
#                revisit at 2y stays 2y)
#   findings  -- the rationale no longer holds as stated; the
#                interval resets to 1m and the finding enters the
#                normal fix flow (rule text, rationale, or both)
#
# next-revisit is computed from the REVISIT date, never from the
# stale due date -- lateness must not compound. Interval
# math is calendar-correct with end-of-month clamp (Jan 31 + 1m ->
# Feb 28), via python3 stdlib (required contributor tool,
# tests/check-host.sh).
#
# The meta's review log gains exactly one entry ("- DATE revisit
# clean/findings -- ..."), auto-wrapped to the house log shape so the
# ratchet-scoped meta files stay green by construction (#1235): the
# budget is DUAL -- 78 content characters at the house width and 118
# content bytes under the ratchet (an em-dash costs 3), the event
# keyword stays on line 1,
# continuations carry the 2-space indent, the interval suffix stays
# unbroken, and a short entry stays one line. A revisit log line is
# NOT an approval:
# the reviewed: field stays with the maintainer (the audit's
# invariant 9 pairs approvals only). Nothing else in the file is
# touched, and the rewrite lands only after every field change was
# validated (fail-loud). The writeback goes THROUGH the original
# inode: an atomic mv-replace would re-own the file to its caller
# (mktemp's 0600, no ACLs), locking the checkout's owner out on
# kit-managed trees (found in the 2026-11-17 wave).
#
# Exit: 0 -- recorded. 1 -- domain refusal (unknown meta, retired
# meta). 2 -- usage or environment error (bad arguments, note
# shape, missing python3, corrupt frontmatter).
#
# Env: RM_AUDIT_ROOT (revisit a meta in another tree -- tests),
# FORCE_TODAY (pin the revisit date -- tests), RULES_PYTHON
# (python interpreter, default python3).

set -u

PY=${RULES_PYTHON:-python3}

die() {
    echo "rules-revisit: $*" >&2
    exit 2
}
refuse() {
    echo "rules-revisit: $*" >&2
    exit 1
}

if [ -n "${RM_AUDIT_ROOT:-}" ]; then
    ROOT=$(cd -- "$RM_AUDIT_ROOT" && pwd) || die "cannot enter RM_AUDIT_ROOT"
else
    ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd) || die "cannot locate repo root"
fi
TODAY=${FORCE_TODAY:-$(date +%F)}
METAS=internal/rules-meta

case $# in
    2 | 3) ;;
    *) die "usage: sh scripts/rules-revisit.sh RM-NNNN clean|findings [note]" ;;
esac
ID=$1
VERDICT=$2
NOTE=${3:-}

case $ID in
    RM-[0-9][0-9][0-9][0-9]) ;;
    *) die "bad id '$ID' (want RM-NNNN)" ;;
esac
case $VERDICT in
    clean | findings) ;;
    *) die "verdict must be clean or findings, got '$VERDICT'" ;;
esac
if [ "$VERDICT" = findings ] && [ -z "$NOTE" ]; then
    die "findings needs a note saying what no longer holds"
fi
NL='
'
case $NOTE in
    *"$NL"*) die "note must be single-line" ;;
esac
command -v "$PY" >/dev/null 2>&1 || die \
    "$PY unavailable -- python3 is a required contributor tool" \
    "(sh tests/check-host.sh); override via RULES_PYTHON"

digs=${ID#RM-}
b1=$(printf '%s' "$digs" | cut -c1)
b2=$(printf '%s' "$digs" | cut -c2)
b3=$(printf '%s' "$digs" | cut -c3)
META=$ROOT/$METAS/$b1/$b2/$b3/$ID.md
[ -f "$META" ] || refuse "no meta $ID at $METAS/$b1/$b2/$b3/$ID.md"

fm() { # frontmatter value of $1 ('' when absent; ONE paired quote
    # layer stripped, same normalization as the other three
    # extractors, #317 d D1)
    sed -n '2,/^---$/p' "$META" | sed -n "s/^$1:[[:space:]]*//p" | head -1 |
        sed "s/^\([\"']\)\(.*\)\1$/\2/"
}
st=$(fm status)
iv=$(fm revisit-interval)
case $st in
    active) ;;
    retired) refuse "$ID is retired -- retired metas are outside the revisit cycle" ;;
    *) die "$ID: bad status '$st' (run the audit)" ;;
esac
case $iv in
    1m | 6m | 1y | 2y) ;;
    *) die "$ID: bad revisit-interval '$iv' (run the audit)" ;;
esac

case "$VERDICT-$iv" in
    clean-1m)
        NEW=6m
        N=6
        U=m
        ;;
    clean-6m)
        NEW=1y
        N=1
        U=y
        ;;
    clean-1y)
        NEW=2y
        N=2
        U=y
        ;;
    clean-2y)
        NEW=2y
        N=2
        U=y
        ;;
    findings-*)
        NEW=1m
        N=1
        U=m
        ;;
esac

# from the REVISIT date, calendar-correct, month-end clamped
NEXT=$(
    "$PY" - "$TODAY" "$N" "$U" <<'PYEOF'
import sys
from datetime import date

start = date.fromisoformat(sys.argv[1])
n = int(sys.argv[2])
unit = sys.argv[3]
y, m = start.year, start.month
if unit == "m":
    m += n
else:
    y += n
y += (m - 1) // 12
m = (m - 1) % 12 + 1
leap = y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)
last = (31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)[m - 1]
print(date(y, m, min(start.day, last)).isoformat())
PYEOF
) || die "next-revisit computation failed for '$TODAY'"

grep -q '^## Review log$' "$META" || die "$ID: no '## Review log' section"

if [ "$VERDICT" = clean ]; then
    [ -z "$NOTE" ] && NOTE='rationale holds'
    BODY="$TODAY revisit clean — $NOTE"
    SUF="(interval $iv -> $NEW, next $NEXT)."
else
    BODY="$TODAY revisit findings — $NOTE"
    SUF="(interval reset to 1m from $iv, next $NEXT)."
fi

# wrap the entry to the house log shape (#1235): a ratchet-scoped
# meta file must stay green BY CONSTRUCTION, not by hand-wrapping --
# every bulk revisit wave used to pay one red test-line-length cycle
# for its hand-wrapped entries. The budget is DUAL on the line
# content: 78 content CHARACTERS -- the wrap width the hand-wrapped
# revisit entries already use -- AND 118 content BYTES -- the
# ratchet's unit, whose 120-byte ceiling a characters-only budget
# would break on multibyte-heavy notes (an em-dash costs 3: 78
# dash-heavy characters are 234 bytes). Every fill step respects
# BOTH caps, so ASCII notes wrap at the house width and
# multibyte-heavy notes wrap at the byte cap first. Greedy word
# fill: line 1 carries the bullet
# and the event keyword, continuations the 2-space indent, the
# interval suffix travels as ONE token -- the greedy fill never
# splits it, the suffix check below dies loud if a split ever landed,
# and with the interval vocabulary the suffix stays far under the
# budget -- while a single token longer than the
# budget (a space-free URL, say) is hard-split at CHARACTER
# boundaries -- never cutting a multibyte character in half.
# The budget is DUAL (maintainer call 2026-12-27, the #1235 wrap's
# consistency follow-up): 78 content CHARACTERS -- the wrap width
# the hand-wrapped revisit entries already use, continuations
# landing at the 80-column mark -- AND 118 content BYTES -- the
# ratchet's unit, whose
# 120-byte ceiling a characters-only budget would break on
# multibyte-dense lines (an em-dash costs 3 bytes: 78 dash-heavy
# characters are 234 bytes, far past the ratchet the meta files sit
# under). Every fill step respects BOTH caps, so ASCII notes wrap at
# the house width and multibyte-heavy notes wrap at the byte cap
# first; entries that already fit inside both caps keep their
# single-line shape (space runs and leading/trailing spaces
# normalize; a single-spaced short note is byte-identical).
WRAP_BUDGET=78
WRAP_BYTE_BUDGET=118
WRAP=$(
    "$PY" - "$WRAP_BUDGET" "$WRAP_BYTE_BUDGET" "$BODY" "$SUF" <<'PYEOF'
import sys

budget = int(sys.argv[1])
byte_budget = int(sys.argv[2])
body = sys.argv[3]
suffix = sys.argv[4]


def clen(s):
    return len(s)


def blen(s):
    return len(s.encode("utf-8"))


pieces = []
for tok in body.split(" ") + [suffix]:
    if not tok:
        continue
    if clen(tok) <= budget and blen(tok) <= byte_budget:
        pieces.append(tok)
        continue
    cur = ""
    for ch in tok:
        if clen(cur + ch) > budget or blen(cur + ch) > byte_budget:
            pieces.append(cur)
            cur = ch
        else:
            cur += ch
    pieces.append(cur)

lines = []
cur = ""
for p in pieces:
    if not cur:
        cur = p
    elif clen(cur) + 1 + clen(p) <= budget and blen(cur) + 1 + blen(p) <= byte_budget:
        cur = cur + " " + p
    else:
        lines.append(cur)
        cur = p
lines.append(cur)
out = ["- " + lines[0]]
for ln in lines[1:]:
    out.append("  " + ln)
for ln in out:
    if clen(ln) > budget + 2 or blen(ln) > byte_budget + 2:
        sys.stderr.write(
            f"line over cap: {clen(ln)} chars / {blen(ln)} bytes: {ln}\n")
        sys.exit(3)
print("\n".join(out))
PYEOF
) || die "$ID: log entry wrap failed"

# the wrap validates its own shape BEFORE anything is built (fail
# loud): the first line must open with the bullet, the revisit date
# and the event keyword -- which also rules out the doubled marker
# ("- - DATE") a hand-wrap helper once produced --, every line must
# stay inside the byte ceiling the ratchet counts (bullet/indent
# included; the python wrap asserts the dual cap itself and dies on
# a violation, this awk leg is the byte belt in the gate's own
# unit), and the interval suffix must survive whole on one line.
WFIRST=${WRAP%%"$NL"*}
WLAST=${WRAP##*"$NL"}
case $WFIRST in
    "- $TODAY revisit $VERDICT —"*) ;;
    *) die "$ID: wrapped log entry lost its first-line shape" ;;
esac
printf '%s\n' "$WRAP" | LC_ALL=C awk -v lim=$((WRAP_BYTE_BUDGET + 2)) '
    length > lim { bad = 1 }
    END { exit bad }
' || die "$ID: wrapped log entry exceeds the ratchet byte ceiling"
printf '%s\n' "$WRAP" | grep -qF -- "$SUF" ||
    die "$ID: wrapped log entry split the interval suffix"

# rewrite: both frontmatter fields replaced exactly once, log entry
# appended, everything validated BEFORE anything is written back;
# the write goes through the original inode so owner/mode/ACL
# survive (kit-managed checkout, 2026-11-17)
TMP=$(mktemp "${META}.tmp.XXXXXX") || die "mktemp failed"
trap 'rm -f "$TMP"' EXIT
awk -v iv="revisit-interval: $NEW" -v nr="next-revisit: $NEXT" '
    NR == 1 && $0 == "---" { fm = 1; print; next }
    fm && $0 == "---" { fm = 0; print; next }
    fm && /^revisit-interval:/ { print iv; c1++; next }
    fm && /^next-revisit:/ { print nr; c2++; next }
    { print }
    END { if (c1 != 1 || c2 != 1) exit 3 }
' "$META" >"$TMP" || {
    rm -f "$TMP"
    die "$ID: frontmatter fields not found exactly once"
}
printf '%s\n' "$WRAP" >>"$TMP"

sed -n '2,/^---$/p' "$TMP" | grep -qx "revisit-interval: $NEW" ||
    {
        rm -f "$TMP"
        die "$ID: rewrite check failed (revisit-interval)"
    }
sed -n '2,/^---$/p' "$TMP" | grep -qx "next-revisit: $NEXT" ||
    {
        rm -f "$TMP"
        die "$ID: rewrite check failed (next-revisit)"
    }
[ "$(tail -n 1 "$TMP")" = "$WLAST" ] ||
    {
        rm -f "$TMP"
        die "$ID: rewrite check failed (log line)"
    }

# Write through the ORIGINAL file, not an mv-replace: a rename
# swaps the inode and re-owns the file to the caller (mktemp 0600,
# no ACLs) -- on kit-managed checkouts that locks the owner out
# (2026-11-17 wave). The copy is not atomic, but its content was
# fully validated above and git holds the history. One thing the
# validation cannot cover is the temp's own identity: cat resolves
# the NAME and follows a swapped symlink, and the group-writable
# checkout lets the validated temp be replaced by a link between
# the checks above and the write. Re-check immediately before
# consuming it and refuse loud (#991; the release-sums/Makefile
# shape -- the residual gate->cat window after this check is the
# house shape).
if [ -L "$TMP" ]; then
    rm -f "$TMP"
    die "$ID: the rewrite temp turned into a symlink mid-write — not updating $META"
fi
cat "$TMP" >"$META" || {
    rm -f "$TMP"
    die "$ID: cannot update $META (write-through failed)"
}

echo "$ID: $VERDICT — interval $iv -> $NEW, next-revisit $NEXT" \
    "(from revisit date $TODAY); review log +1 entry"
