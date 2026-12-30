#!/bin/sh
# rules-report.sh -- the rule-meta revisit worklist (rollout phase 4)
#
# Companion to scripts/rules-audit.sh: the audit is the gate, this is
# the worklist. One call answers four questions -- which metas are
# due for a revisit now (overdue, most overdue first), which come due
# within the planning horizon (HORIZON days, default 30, earliest
# first), which metas still sit in the maintainer approval queue
# (approved iff reviewed: carries a non-empty value -- a bare
# 'reviewed:' line counts as pending; same definition as INDEX.md and
# the audit's invariant 9, #233; an approved-then-amended meta
# re-joins that queue (#333) with its amended: date, marked as a
# re-approval rather than a first review), and which approved active
# metas carry a post-approval content-change line the audit cannot
# see (#884, the fourth lane): the newest content-change line has no
# approved-by-maintainer line after it -- log order decides same-day
# ties -- and is invisible to invariant 9 (no standalone "amended"
# token, no amended: field), so the meta renders approved while its
# certification is stale (the #880 class). The wording space
# ("edited", "revised", "corrected", ...) is open-ended, so the lane
# yields candidates for manual triage, never verdicts -- the same
# report-only shape as the audit's inv10 lanes.
#
# Rows carry the meta id, the due date, the current interval and the
# rule back-reference -- enough to pick the next revisit without
# opening files; the fourth lane's rows add the change line itself
# (date + first physical line) as the triage evidence.
#
# Exit codes: 0 -- report produced. Overdue work does NOT change the
# exit code: an overdue meta is a maintenance signal, not a broken
# build; CI stays governed by the audit alone. 2 -- usage
# or environment error (bad HORIZON, missing meta tree, unreadable
# meta subtree, missing python3); the report never prints a partial
# worklist.
#
# Retired metas are outside the revisit cycle and never appear in the
# overdue/horizon/unmarked lanes; they may still appear in the
# approval queue -- a retired meta that was never approved keeps a
# pending review log, and the INDEX reports it the same way.
#
# Env: RM_AUDIT_ROOT (report on another tree -- tests), FORCE_TODAY
# (pin the date), HORIZON (day count, default 30), RULES_PYTHON
# (python interpreter, default python3).
#
# Date math runs through python3 (stdlib only, calendar-correct,
# portable beyond GNU date) -- python3 is a required contributor
# tool (tests/check-host.sh).

set -u

PY=${RULES_PYTHON:-python3}

die() {
    echo "rules-report: $*" >&2
    exit 2
}

if [ -n "${RM_AUDIT_ROOT:-}" ]; then
    ROOT=$(cd -- "$RM_AUDIT_ROOT" && pwd) || die "cannot enter RM_AUDIT_ROOT"
else
    ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd) || die "cannot locate repo root"
fi
TODAY=${FORCE_TODAY:-$(date +%F)}
HORIZON=${HORIZON:-30}
METAS=internal/rules-meta

case $HORIZON in
    '' | *[!0-9]*) die "HORIZON must be a day count, got '$HORIZON'" ;;
esac
[ -d "$ROOT/$METAS" ] || die "no meta tree at $ROOT/$METAS"
command -v "$PY" >/dev/null 2>&1 || die \
    "$PY unavailable -- python3 is a required contributor tool" \
    "(sh tests/check-host.sh); override via RULES_PYTHON"

UNTIL=$(
    "$PY" - "$TODAY" "$HORIZON" <<'PYEOF'
import datetime
import sys
day = datetime.date.fromisoformat(sys.argv[1])
print((day + datetime.timedelta(days=int(sys.argv[2]))).isoformat())
PYEOF
) || die "horizon date computation failed for '$TODAY' + ${HORIZON}d"

WORK=$(mktemp -d /tmp/rules-report.XXXXXX) || die "mktemp failed"
trap 'rm -rf "$WORK" || true' EXIT
ACT=$WORK/active
: >"$ACT"
PEND=$WORK/pending
: >"$PEND"
CC=$WORK/unmarked
: >"$CC"

# #232: find errors are loud -- a partially unreadable meta tree dies
# BEFORE any lane prints (the report never prints a partial worklist);
# find's own stderr names the unreadable path.
# #323: the pipeline rc (sort's) is observed too -- a sort write
# failure (e.g. ENOSPC on the worklist target) leaves a partial or
# empty worklist with an EMPTY finderr; the finderr gate below alone
# is blind to it (a concurrent find failure keeps its stderr relay).
if ! find "$ROOT/$METAS" -type f -name 'RM-*.md' 2>"$WORK/finderr" |
    LC_ALL=C sort >"$WORK/files"; then
    [ -s "$WORK/finderr" ] &&
        sed 's/^/rules-report: find error: /' "$WORK/finderr" >&2
    die "worklist pipeline failed (find/sort rc) -- the worklist would be partial, no report printed"
fi
if [ -s "$WORK/finderr" ]; then
    sed 's/^/rules-report: find error: /' "$WORK/finderr" >&2
    die "find reported errors under $METAS -- the worklist would be partial, no report printed"
fi
[ -s "$WORK/files" ] || die "no metas found under $METAS"

date_ok() { # ISO + plausible ranges (same shape as rules-audit.sh)
    case $1 in
        [0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]) ;;
        *) return 1 ;;
    esac
    _m=${1#*-}
    _m=${_m%%-*}
    _d=${1##*-}
    [ "$_m" -ge 1 ] && [ "$_m" -le 12 ] && [ "$_d" -ge 1 ] && [ "$_d" -le 31 ]
}

while IFS= read -r m; do
    fm() { # frontmatter value of $1 ('' when absent; ONE paired quote
        # layer stripped, same normalization as gen-rules-index.py
        # and the other shell extractors, #317 d D1). Duplicate keys:
        # FIRST wins here (head -1, the canonical rule, #321); the
        # audit blocks duplicates, the report stays deterministic.
        sed -n '2,/^---$/p' "$m" | sed -n "s/^$1:[[:space:]]*//p" | head -1 |
            sed "s/^\([\"']\)\(.*\)\1$/\2/"
    }
    id=$(fm id)
    st=$(fm status)
    [ -n "$id" ] || die "$m: no id in frontmatter (run the audit)"
    case $st in
        active | retired) ;;
        *) die "$m: bad status '$st' (run the audit)" ;;
    esac
    # approval queue: approved iff reviewed: carries a non-empty value
    # -- a bare 'reviewed:' line counts as pending; same membership
    # rule as INDEX.md and the audit's invariant 9 (#233). #333: an
    # approved meta with amended: set re-joins the queue -- the row
    # carries the amendment date so the maintainer sees a re-approval.
    amd=$(fm amended)
    rv=$(fm reviewed)
    if [ -z "$rv" ]; then
        printf '%s\n' "$id" >>"$PEND"
    elif [ -n "$amd" ]; then
        printf '%s\t%s\n' "$id" "$amd" >>"$PEND"
    fi
    [ "$st" = active ] || continue
    iv=$(fm revisit-interval)
    nr=$(fm next-revisit)
    case $iv in
        1m | 6m | 1y | 2y) ;;
        *) die "$m: bad revisit-interval '$iv' (run the audit)" ;;
    esac
    date_ok "$nr" || die "$m: active meta without ISO next-revisit '$nr'"
    printf '%s\t%s\t%s\t%s\n' "$nr" "$id" "$iv" "$(fm rule)" >>"$ACT"

    # #884: the unmarked post-approval lane (report-only, the fourth
    # lane). An approved active meta whose newest content-change line
    # has no approval after it and no invariant-9 marker renders
    # approved while its certification is stale (the #880 class; PR
    # #883 backfilled that issue's ten instances). The classifier
    # mirrors the audit's invariant-9 awk grammar in the approval
    # test, the amendment-token predicate and the dated-line walk
    # (same sed range, same first-physical-line boundary); the opener
    # vocabulary is wider than inv-9's (revisit/created) by one
    # entry: retired rides the #880 sweep method's own
    # non-content-change vocabulary (recorded on the tracker, not
    # in-repo). Only "- DATE approved by maintainer" is an approval,
    # and it clears the tracked change -- log order decides same-day
    # ties (approve-then-edit queues, edit-then-approve clears).
    # Revisit openers are never content-change lines (a
    # revisit is not an approval), created and retired openers ride
    # that method vocabulary, and everything else dated is a
    # content-change line, the newest one winning. The candidate is
    # excluded when its line
    # carries the standalone "amended" token (the audit blocks the
    # fieldless shape, the queue carries the fielded one -- both
    # already visible) or the meta has an amended: field. Boundaries:
    # never-approved metas are the legal in-queue state (#880), retired
    # metas are exempt. The walk reads the same sed range as inv 9
    # ("## Review log" to EOF) and sees the same text of each dated
    # entry (the first physical line -- wrapped continuations are
    # ignored there too); the wording space is open-ended, so this
    # lists candidates for manual triage, never verdicts.
    if [ -n "$rv" ] && [ -z "$amd" ]; then
        cc=$(sed -n '/^## Review log/,$p' "$m" | awk '
            function isappr() {
                return $3 == "approved" && $4 == "by" && $5 == "maintainer"
            }
            function tokam(i) {
                for (i = 3; i <= NF; i++)
                    if ($i ~ /^amended([,.;:]*)$/) return 1
                return 0
            }
            BEGIN { cc = ""; cctok = 0 }
            /^## Review log/ { inlog = 1; next }
            inlog && /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] / {
                if (isappr()) {
                    cc = ""
                    cctok = 0
                } else if ($3 != "revisit" && $3 != "created" && $3 != "retired") {
                    cc = substr($0, 3)
                    cctok = tokam()
                }
            }
            END { if (cc != "" && cctok == 0) print cc }
        ')
        [ -n "$cc" ] && printf '%s\t%s\n' "$id" "$cc" >>"$CC"
    fi
done <"$WORK/files"

LC_ALL=C sort "$ACT" >"$WORK/act.s" && mv "$WORK/act.s" "$ACT"
n_all=$(wc -l <"$WORK/files" | tr -d ' ')
n_act=$(wc -l <"$ACT" | tr -d ' ')
n_pend=$(wc -l <"$PEND" | tr -d ' ')

awk -F'\t' -v t="$TODAY" '$1 < t' "$ACT" >"$WORK/od"
awk -F'\t' -v t="$TODAY" -v u="$UNTIL" '$1 >= t && $1 <= u' "$ACT" \
    >"$WORK/hz"
n_od=$(wc -l <"$WORK/od" | tr -d ' ')
n_hz=$(wc -l <"$WORK/hz" | tr -d ' ')
n_cc=$(wc -l <"$CC" | tr -d ' ')

echo "rule-meta revisit report — $TODAY · horizon ${HORIZON}d" \
    "(until $UNTIL) · $n_all metas ($n_act active," \
    "$((n_all - n_act)) retired)"

echo "overdue: $n_od"
awk -F'\t' '{ printf "  %s  due %s  %s  %s\n", $2, $1, $3, $4 }' "$WORK/od"

echo "due within the horizon ($TODAY..$UNTIL): $n_hz"
awk -F'\t' '{ printf "  %s  due %s  %s  %s\n", $2, $1, $3, $4 }' "$WORK/hz"

echo "review-pending (approval queue): $n_pend"
awk -F'\t' '{
    if ($2 == "") print "  " $1
    else print "  " $1 " (amended " $2 " -- re-approval)"
}' "$PEND"

echo "unmarked post-approval changes (candidates for manual triage): $n_cc"
awk -F'\t' '{ printf "  %s  %s\n", $1, $2 }' "$CC"

next_after=$(awk -F'\t' -v u="$UNTIL" '$1 > u { print $1 " (" $2 ")"; exit }' \
    "$ACT")
echo "next due after the horizon: ${next_after:-none}"
