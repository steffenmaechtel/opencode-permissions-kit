#!/bin/sh
# test-rules-revisit.sh -- pins the phase-4 revisit workflow:
# scripts/rules-report.sh (the worklist) and scripts/rules-revisit.sh
# (the mechanical revisit record).
#
# Report pins: the real tree stays green; a scratch tree lists the
# right metas per lane (overdue first, horizon window, approval
# queue); the due-TODAY boundary counts as horizon, not overdue;
# HORIZON overrides discriminate; retired metas never enter the
# revisit lanes; the unmarked post-approval lane (#884) lists one
# candidate per wording class while the audit stays green, decides
# same-day ties by log order (approve-then-edit queues,
# edit-then-approve clears), excludes marker-line, fielded,
# never-approved and retired metas, and keys on the newest
# content-change line (a revisit line neither clears it nor counts
# as a change); usage/env arms fail loud (bad HORIZON, missing
# python interpreter, missing/bad root, missing meta tree); corrupt
# metas die loud per meta (no id, bad status, bad interval,
# non-ISO next-revisit) before any lane prints.
#
# Revisit pins: clean bumps the ladder and computes the next date
# from the REVISIT date -- never from the stale due date;
# 2y is the max; findings resets to 1m and requires a note; notes
# stay single-line ON INPUT (embedded newlines refused); a long note
# wraps on OUTPUT -- the appended entry is multi-line with the event
# keyword on line 1 and the interval suffix intact, and a planted
# over-long note leaves zero lines over the ratchet budget (#1235);
# unknown and retired metas are refused; corrupt
# frontmatter (bad or missing status, duplicated or missing fields)
# dies loud with the meta untouched; an unparsable revisit date dies
# loud inside the date math; month
# arithmetic clamps at month end (Jan 31 + 1m -> Feb 28); the
# approval state is never touched; the audit stays green on a
# revisited tree (a revisit log line is not an approval); no temp
# files are left behind; a temp swapped for a symlink after
# validation refuses loud with the tracked meta untouched (#991).
#
# Scratch trees carry abstract IDs (RM-9xxx) and live under /tmp only.
#
# Run: sh tests/unit/test-rules-revisit.sh

REPO_ROOT=$(cd -- "$(dirname -- "$0")/../.." && pwd) || exit 1
cd "$REPO_ROOT" || exit 1

# Shared harness (issue #444 adoption, minimal-pass() class): the local
# counter shell is gone -- the silent pass() and the FAILS-buffered
# fail() are replaced by the shared pass/fail rows, and the summary gate
# is suite_done (the same red strength: any fail row exits 1). The
# scratch tree registers with the work registry (issue #395); the local
# trap is gone. Loud scratch guard (#441 a B1 class swept here): no
# set -e in this suite, so a failed work_new must abort instead of
# degrading every pin writer onto root-level literal paths.
. "$REPO_ROOT/tests/unit/lib/harness.sh"

WORK="$(work_new /tmp/test-rules-revisit.XXXXXX)" || {
    echo "rules-revisit pins: FAILED - scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

contains() { # $1 haystack, $2 needle
    case $1 in
        *"$2"*) return 0 ;;
        *) return 1 ;;
    esac
}

line_is() { # $1 file, $2 exact literal line (fixed-string needle, #259 a Q2)
    grep -qxF -- "$2" "$1"
}

out_line_is() { # $1 haystack string, $2 exact line -> anchored needle
    printf '%s\n' "$1" | grep -qxF -- "$2"
}

run_report() { # runs the report; env: SCRATCH T env-HORIZON; sets OUT/RC
    OUT=$(RM_AUDIT_ROOT="$SCRATCH" FORCE_TODAY="$T" \
        HORIZON="${HORIZON:-30}" sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
    RC=$?
}

run_revisit() { # $@ script args; env: SCRATCH T; sets OUT/RC
    OUT=$(RM_AUDIT_ROOT="$SCRATCH" FORCE_TODAY="$T" \
        sh "$REPO_ROOT/scripts/rules-revisit.sh" "$@" 2>&1)
    RC=$?
}

write_meta() { # $1 dir  $2 id  $3 status  $4 interval  $5 next  $6 reviewed|-  [$7 rule]
    digs=${2#RM-}
    b="$1/internal/rules-meta/$(printf '%s' "$digs" | cut -c1)""\
/$(printf '%s' "$digs" | cut -c2)/$(printf '%s' "$digs" | cut -c3)"
    mkdir -p "$b"
    if [ "$6" = - ]; then
        reviewed=""
    else
        reviewed="reviewed: $6"
    fi
    cat >"$b/$2.md" <<EOF
---
id: $2
rule: ${7:-agent/conventions.md#interactive-prompts-yn}
quote: "Demo rule $2"
created: 2026-01-10
status: $3
$reviewed
revisit-interval: $4
next-revisit: $5
---

Body of $2.

## Review log

- 2026-01-10 created — agent draft; maintainer review pending.
- 2026-05-01 approved by maintainer (direct chat review).
EOF
}

meta_path() { # $1 dir  $2 id
    digs=${2#RM-}
    printf '%s/internal/rules-meta/%s/%s/%s/%s.md' "$1" \
        "$(printf '%s' "$digs" | cut -c1)" "$(printf '%s' "$digs" | cut -c2)" \
        "$(printf '%s' "$digs" | cut -c3)" "$2"
}

audit_scratch() { # $1 dir  $2... ids -- audit-legal scaffold with one
    # rule unit per id in conventions.md#interactive-prompts-yn (the
    # #884 lane pins need the audit leg: audit-green on the same
    # scratch is the invisibility claim itself)
    _as_dir=$1
    shift
    mkdir -p "$_as_dir/scripts" "$_as_dir/agent" "$_as_dir/internal/records" \
        "$_as_dir/internal/rules-meta" "$_as_dir/tests"
    cp "$REPO_ROOT/scripts/gen-rules-index.py" "$_as_dir/scripts/"
    : >"$_as_dir/tests/AGENTS.md"
    {
        printf '# Conventions\n\n## Interactive prompts (y/n)\n\n'
        for _i in "$@"; do
            printf '%s\n' "- Demo rule $_i body text. ($_i)"
        done
    } >"$_as_dir/agent/conventions.md"
    : >"$_as_dir/agent/test-fidelity.md"
    : >"$_as_dir/agent/review-concept.md"
    : >"$_as_dir/agent/docs-loop.md"
    : >"$_as_dir/agent/gates.md"
    : >"$_as_dir/agent/ci-watch.md"
    : >"$_as_dir/AGENTS.md"
    printf '# Record\n' >"$_as_dir/internal/records/rules-meta.md"
}

# ----------------------------------------------------------- report pins
# R0. the real tree must report green (living gate, read-only).
#      The frozen FORCE_TODAY IS the gate: a meta whose next-revisit
#      falls before 2026-10-16 (backdated, or a revisit left undone)
#      reddens this pin on purpose -- that is the living gate firing,
#      not a flake; maintain the tree, never the date.
OUT=$(FORCE_TODAY=2026-10-16 sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 0 ] && contains "$OUT" "rule-meta revisit report — 2026-10-16" &&
    out_line_is "$OUT" "overdue: 0" &&
    out_line_is "$OUT" \
        "unmarked post-approval changes (candidates for manual triage): 0"; then
    pass "R0 real tree: report green, overdue 0, no unmarked changes"
else
    fail "R0 real tree: report must be green, got rc=$RC: $OUT"
fi

# R1. lanes list the right metas; retired stays out of the lanes
RSCRATCH=$WORK/report1
write_meta "$RSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
write_meta "$RSCRATCH" RM-9002 active 6m 2026-06-15 2026-05-01
write_meta "$RSCRATCH" RM-9003 active 1m 2026-06-20 2026-05-01
write_meta "$RSCRATCH" RM-9004 active 2y 2026-12-01 2026-05-01
write_meta "$RSCRATCH" RM-9005 retired 1m 2026-06-01 2026-05-01
write_meta "$RSCRATCH" RM-9006 active 1m 2026-07-01 -
SCRATCH=$RSCRATCH
T=2026-06-15
HORIZON=30
run_report
if [ "$RC" -eq 0 ] && out_line_is "$OUT" "overdue: 1" &&
    contains "$OUT" "RM-9001  due 2026-06-01  1m" &&
    out_line_is "$OUT" \
        "due within the horizon (2026-06-15..2026-07-15): 3" &&
    contains "$OUT" "RM-9002  due 2026-06-15  6m" &&
    contains "$OUT" "RM-9003  due 2026-06-20  1m" &&
    contains "$OUT" "RM-9006  due 2026-07-01  1m" &&
    out_line_is "$OUT" "review-pending (approval queue): 1" &&
    contains "$OUT" "next due after the horizon: 2026-12-01 (RM-9004)"; then
    pass "R1 lanes: worklist lists the right metas"
else
    fail "R1 lanes: wrong worklist, rc=$RC: $OUT"
fi
if contains "$OUT" "RM-9005"; then
    fail "R1 retired lane leak: RM-9005 must not appear in the revisit lanes"
else
    pass "R1 retired: RM-9005 absent from the revisit lanes"
fi
# due-TODAY is horizon, never overdue (audit lateness semantics);
# both needles anchored -- a count of 12 would satisfy an unanchored
# "overdue: 1" and dodge the unanchored negation in one move
if out_line_is "$OUT" "overdue: 1" && ! out_line_is "$OUT" "overdue: 2"; then
    pass "R1 boundary: due-today counted as horizon"
else
    fail "R1 boundary: due-today meta counted as overdue"
fi

# R2. HORIZON override discriminates the window boundary
HORIZON=0
run_report
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" \
        "due within the horizon (2026-06-15..2026-06-15): 1" &&
    contains "$OUT" "RM-9002  due 2026-06-15  6m" &&
    contains "$OUT" "next due after the horizon: 2026-06-20 (RM-9003)"; then
    pass "R2 horizon override: window boundary follows HORIZON"
else
    fail "R2 horizon override: wrong window, rc=$RC: $OUT"
fi
unset HORIZON

# R3. bad HORIZON fails loud
SCRATCH=$RSCRATCH
T=2026-06-15
HORIZON=8x
run_report
if [ "$RC" -eq 2 ] && contains "$OUT" "HORIZON must be a day count"; then
    pass "R3 bad HORIZON fails loud"
else
    fail "R3 bad HORIZON: expected rc=2 with message, got rc=$RC: $OUT"
fi
unset HORIZON

# R4. missing interpreter fails loud (fail-loud pin, L1)
SCRATCH=$RSCRATCH
T=2026-06-15
OUT=$(RM_AUDIT_ROOT="$SCRATCH" FORCE_TODAY="$T" \
    RULES_PYTHON=/nonexistent-rules-python \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "/nonexistent-rules-python unavailable"; then
    pass "R4 missing python fails loud"
else
    fail "R4 missing python: expected rc=2 naming the interpreter, got rc=$RC: $OUT"
fi

# R5. empty meta tree fails loud (never a partial worklist)
EMPTY=$WORK/empty$$
mkdir -p "$EMPTY/internal/rules-meta"
OUT=$(RM_AUDIT_ROOT="$EMPTY" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "no metas found"; then
    pass "R5 empty meta tree fails loud"
else
    fail "R5 empty tree: expected rc=2, got rc=$RC: $OUT"
fi

# R6. unparsable pinned date fails loud inside the horizon math
OUT=$(RM_AUDIT_ROOT="$RSCRATCH" FORCE_TODAY=2026-13-99 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "horizon date computation failed"; then
    pass "R6 bad FORCE_TODAY fails loud"
else
    fail "R6 bad FORCE_TODAY: expected rc=2, got rc=$RC: $OUT"
fi

# R7-R10. corrupt metas die loud per meta, before any lane prints
#      (#222 a W3 pin: every per-meta die arm of the report executes)
CSCRATCH=$WORK/corrupt$$
write_meta "$CSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
CM=$(meta_path "$CSCRATCH" RM-9001)

# R7. meta without an id in the frontmatter
sed -i 's/^id: RM-9001$/id:/' "$CM"
SCRATCH=$CSCRATCH
T=2026-06-15
run_report
if [ "$RC" -eq 2 ] && contains "$OUT" "no id in frontmatter"; then
    pass "R7 no id in frontmatter fails loud"
else
    fail "R7 no id: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R8. meta with a status outside the vocabulary
sed -i 's/^id:$/id: RM-9001/; s/^status: active$/status: paused/' "$CM"
run_report
if [ "$RC" -eq 2 ] && contains "$OUT" "bad status 'paused'"; then
    pass "R8 bad status fails loud"
else
    fail "R8 bad status: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R9. active meta with a malformed interval
sed -i 's/^status: paused$/status: active/; s/^revisit-interval: 1m$/revisit-interval: 3w/' "$CM"
run_report
if [ "$RC" -eq 2 ] && contains "$OUT" "bad revisit-interval '3w'"; then
    pass "R9 bad revisit-interval fails loud"
else
    fail "R9 bad interval: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R10. active meta with a non-ISO next-revisit
sed -i -e 's/^revisit-interval: 3w$/revisit-interval: 1m/' \
    -e 's/^next-revisit: 2026-06-01$/next-revisit: soon/' "$CM"
run_report
if [ "$RC" -eq 2 ] && contains "$OUT" "active meta without ISO next-revisit"; then
    pass "R10 non-ISO next-revisit fails loud"
else
    fail "R10 non-ISO next-revisit: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R11. a root without the meta tree is an env failure, not an empty
#      report
NOTREE=$WORK/notree$$
mkdir -p "$NOTREE"
OUT=$(RM_AUDIT_ROOT="$NOTREE" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "no meta tree at"; then
    pass "R11 missing meta tree fails loud"
else
    fail "R11 no meta tree: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R12. an un-enterable RM_AUDIT_ROOT fails loud (env arm)
OUT=$(RM_AUDIT_ROOT="$WORK/gone$$" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "cannot enter RM_AUDIT_ROOT"; then
    pass "R12 un-enterable RM_AUDIT_ROOT fails loud"
else
    fail "R12 bad root: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# R13. #323: the worklist pipeline rc (sort's) dies rc=2 even with an
#      EMPTY finderr -- a sort write failure would otherwise shrink the
#      worklist silently (#318 a A2). Executed via a PATH-injected sort
#      stub failing exactly the no-argument worklist shape (rc 2,
#      sort's write-failure code; the worklist call is the only
#      no-argument sort in the report). Control arm: the same tree
#      unstubbed stays green -- the stub fires the gate, not the
#      fixture.
SCRATCH=$RSCRATCH
T=2026-06-15
run_report
if [ "$RC" -eq 0 ]; then
    pass "R13 control: unstubbed tree stays green"
else
    fail "R13 control: unstubbed tree must stay green, got rc=$RC: $OUT"
fi
SORTSTUB=$WORK/sortstub.$$
mkdir -p "$SORTSTUB"
REAL_SORT=$(command -v sort) || REAL_SORT=/usr/bin/sort
cat >"$SORTSTUB/sort" <<EOF
#!/bin/sh
[ \$# -eq 0 ] && exit 2
exec $REAL_SORT "\$@"
EOF
chmod +x "$SORTSTUB/sort"
OUT=$(RM_AUDIT_ROOT="$RSCRATCH" FORCE_TODAY=2026-06-15 \
    PATH="$SORTSTUB:$PATH" sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "worklist pipeline failed" &&
    ! contains "$OUT" "overdue:" && ! contains "$OUT" "review-pending"; then
    pass "R13 sort rc: rc=2 + die message, no lanes printed"
else
    fail "R13 sort rc: expected rc=2 + die message + no lanes, got rc=$RC: $OUT"
fi

# ---------------------------------------------------------- revisit pins
one_scratch() { # $1 interval  $2 next  -> fresh tree with RM-9001 active
    VSCRATCH=$WORK/one$$.$3
    write_meta "$VSCRATCH" RM-9001 active "$1" "$2" 2026-05-01
}

# V1. clean: 1m -> 6m, next from the REVISIT date, never
#     from the stale due date (due+6m would be 2026-12-01)
one_scratch 1m 2026-06-01 v1
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean "pinned"
M=$(meta_path "$VSCRATCH" RM-9001)
if [ "$RC" -eq 0 ] && contains "$OUT" "RM-9001: clean" &&
    contains "$OUT" "1m -> 6m" && contains "$OUT" "next-revisit 2026-12-15" &&
    line_is "$M" "revisit-interval: 6m" &&
    line_is "$M" "next-revisit: 2026-12-15" &&
    line_is "$M" "reviewed: 2026-05-01" &&
    line_is "$M" \
        "- 2026-06-15 revisit clean — pinned (interval 1m -> 6m, next 2026-12-15)."; then
    pass "V1 clean ladder: interval bumped, next from the revisit date"
else
    fail "V1 clean ladder: wrong update, rc=$RC: $OUT"
fi
if line_is "$M" "next-revisit: 2026-12-01"; then
    fail "V1 revisit-date basis: next computed from the stale due date (2026-12-01)"
else
    pass "V1 basis: next not computed from the stale due date"
fi
if find "$VSCRATCH" -name '*.tmp.*' | grep -q .; then
    fail "V1 leftover temp file next to the meta"
else
    pass "V1 no leftover temp file next to the meta"
fi

# V2. clean at 2y stays 2y (the ladder max)
one_scratch 2y 2026-06-01 v2
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 0 ] &&
    line_is "$(meta_path "$VSCRATCH" RM-9001)" "revisit-interval: 2y" &&
    line_is "$(meta_path "$VSCRATCH" RM-9001)" "next-revisit: 2028-06-15"; then
    pass "V2 2y stays the ladder max"
else
    fail "V2 2y max: expected 2y -> 2y, next 2028-06-15, rc=$RC: $OUT"
fi

# V3. findings: reset to 1m, note lands in the log line
one_scratch 6m 2026-06-01 v3
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 findings "upstream dropped the flag"
if [ "$RC" -eq 0 ] &&
    line_is "$(meta_path "$VSCRATCH" RM-9001)" "revisit-interval: 1m" &&
    line_is "$(meta_path "$VSCRATCH" RM-9001)" "next-revisit: 2026-07-15" &&
    grep -qF -- "upstream dropped the flag" "$(meta_path "$VSCRATCH" RM-9001)" &&
    grep -qF -- "(interval reset to 1m from 6m, next 2026-07-15)." \
        "$(meta_path "$VSCRATCH" RM-9001)"; then
    pass "V3 findings: reset to 1m, note in the log entry"
else
    fail "V3 findings reset: wrong update, rc=$RC: $OUT"
fi

# V4. findings without a note is a usage error
one_scratch 1m 2026-06-01 v4
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 findings
if [ "$RC" -eq 2 ] && contains "$OUT" "findings needs a note"; then
    pass "V4 findings without a note is a usage error"
else
    fail "V4 findings no note: expected rc=2, got rc=$RC: $OUT"
fi

# V5. multi-line notes are refused (they would forge log entries)
one_scratch 1m 2026-06-01 v5
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean "line one
line two"
if [ "$RC" -eq 2 ] && contains "$OUT" "single-line"; then
    pass "V5 multi-line note refused"
else
    fail "V5 newline note: expected rc=2, got rc=$RC: $OUT"
fi

# V6. unknown meta is a domain refusal naming the id
one_scratch 1m 2026-06-01 v6
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9777 clean
if [ "$RC" -eq 1 ] && contains "$OUT" "no meta RM-9777"; then
    pass "V6 unknown meta refused naming the id"
else
    fail "V6 unknown id: expected rc=1 naming RM-9777, got rc=$RC: $OUT"
fi

# V7. retired metas are outside the cycle
VSCRATCH=$WORK/retired$$
write_meta "$VSCRATCH" RM-9001 retired 1m 2026-06-01 2026-05-01
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 1 ] && contains "$OUT" "retired"; then
    pass "V7 retired meta refused"
else
    fail "V7 retired: expected rc=1 naming retired, got rc=$RC: $OUT"
fi

# V8. bad verdict is a usage error
one_scratch 1m 2026-06-01 v8
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 maybe
if [ "$RC" -eq 2 ] && contains "$OUT" "clean or findings"; then
    pass "V8 bad verdict is a usage error"
else
    fail "V8 bad verdict: expected rc=2, got rc=$RC: $OUT"
fi

# V8b. malformed interval in the meta is refused loud (audit owns it,
#      but the revisit must not compute from garbage)
BSCRATCH=$WORK/badiv$$
write_meta "$BSCRATCH" RM-9001 active 3w 2026-06-01 2026-05-01
SCRATCH=$BSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "bad revisit-interval '3w'"; then
    pass "V8b malformed interval refused"
else
    fail "V8b bad interval: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# V8c. a meta without a review-log section is refused (the log line
#      has nowhere to land)
LSCRATCH=$WORK/nolog$$
digs=9001
lb="$LSCRATCH/internal/rules-meta/9/0/0"
mkdir -p "$lb"
cat >"$lb/RM-9001.md" <<'EOF'
---
id: RM-9001
rule: agent/conventions.md#interactive-prompts-yn
quote: "Demo rule RM-9001"
created: 2026-01-10
status: active
revisit-interval: 1m
next-revisit: 2026-06-01
---

Body without a review log.
EOF
SCRATCH=$LSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "Review log"; then
    pass "V8c missing review log refused"
else
    fail "V8c no review log: expected rc=2, got rc=$RC: $OUT"
fi

# V9. month arithmetic clamps at month end (Jan 31 + 1m -> Feb 28;
#     findings resets to 1m, so the clamp is observable in one step)
one_scratch 6m 2026-06-01 v9
SCRATCH=$VSCRATCH
T=2027-01-31
run_revisit RM-9001 findings "rationale rotted"
if [ "$RC" -eq 0 ] &&
    line_is "$(meta_path "$VSCRATCH" RM-9001)" "next-revisit: 2027-02-28"; then
    pass "V9 month arithmetic clamps at month end"
else
    fail "V9 clamp: expected 2027-02-28, rc=$RC: $OUT"
fi

# V10. missing interpreter fails loud before any write (L1); the
#      meta stays byte-identical (cp + cmp, not a field line count)
one_scratch 1m 2026-06-01 v10
M=$(meta_path "$WORK/one$$.v10" RM-9001)
cp "$M" "$WORK/v10.before"
OUT=$(RM_AUDIT_ROOT="$WORK/one$$.v10" FORCE_TODAY=2026-06-15 \
    RULES_PYTHON=/nonexistent-rules-python \
    sh "$REPO_ROOT/scripts/rules-revisit.sh" RM-9001 clean 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "unavailable" &&
    cmp -s "$WORK/v10.before" "$M"; then
    pass "V10 missing python fails loud, meta untouched"
else
    fail "V10 missing python: rc=$RC, meta must stay untouched"
fi

# V11. audit interplay: a revisited tree stays audit-green (the log
#      line pairs with nothing, invariant 9 stays silent)
GSCRATCH=$WORK/green$$
mkdir -p "$GSCRATCH/scripts" "$GSCRATCH/agent" "$GSCRATCH/internal/records" \
    "$GSCRATCH/internal/rules-meta" "$GSCRATCH/tests"
cp "$REPO_ROOT/scripts/gen-rules-index.py" "$GSCRATCH/scripts/"
: >"$GSCRATCH/tests/AGENTS.md"
cat >"$GSCRATCH/agent/conventions.md" <<'EOF'
# Conventions

## Interactive prompts (y/n)

- Demo rule RM-9001 body text. (RM-9001)
EOF
cat >"$GSCRATCH/AGENTS.md" <<'EOF'
# AGENTS
EOF
cat >"$GSCRATCH/agent/test-fidelity.md" <<'EOF'
# Fidelity
EOF
cat >"$GSCRATCH/agent/review-concept.md" <<'EOF'
# Review
EOF
cat >"$GSCRATCH/agent/docs-loop.md" <<'EOF'
# Docs loop
EOF
cat >"$GSCRATCH/agent/gates.md" <<'EOF'
# Gates
EOF
cat >"$GSCRATCH/agent/ci-watch.md" <<'EOF'
# CI watch
EOF
cat >"$GSCRATCH/internal/records/rules-meta.md" <<'EOF'
# Record

## Revisit ladder

- Demo rule RM-9002 body text. (RM-9002)
EOF
write_meta "$GSCRATCH" RM-9001 active 1m 2026-11-16 2026-05-01
write_meta "$GSCRATCH" RM-9002 active 1m 2026-11-16 2026-05-01 \
    internal/records/rules-meta.md#revisit-ladder
SCRATCH=$GSCRATCH
T=2026-10-22
run_revisit RM-9001 clean "rationale re-verified"
AOUT=$(RM_AUDIT_ROOT="$GSCRATCH" FORCE_TODAY=2026-10-16 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
ARC=$?
if [ "$RC" -eq 0 ] && [ "$ARC" -eq 0 ] && contains "$AOUT" "rules-audit: 0 blocking" &&
    line_is "$(meta_path "$GSCRATCH" RM-9001)" "next-revisit: 2027-04-22"; then
    pass "V11 revisited tree stays audit-green"
else
    fail "V11 audit interplay: revisit rc=$RC, audit rc=$ARC: $AOUT"
fi

# V12. duplicated frontmatter field refuses loud BEFORE any write --
#      the rewrite validates each field occurs exactly once (#222 a W1 pin:
#      without the count guard a duplicated field would be rewritten
#      in place and swapped in silently)
DSCRATCH=$WORK/dup$$
db="$DSCRATCH/internal/rules-meta/9/0/0"
mkdir -p "$db"
cat >"$db/RM-9001.md" <<'EOF'
---
id: RM-9001
rule: agent/conventions.md#interactive-prompts-yn
quote: "Demo rule RM-9001"
created: 2026-01-10
status: active
reviewed: 2026-05-01
revisit-interval: 1m
revisit-interval: 1m
next-revisit: 2026-06-01
---

Body of RM-9001.

## Review log

- 2026-01-10 created — agent draft; maintainer review pending.
- 2026-05-01 approved by maintainer (direct chat review).
EOF
SCRATCH=$DSCRATCH
T=2026-06-15
DM="$db/RM-9001.md"
cp "$DM" "$WORK/v12.before"
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "not found exactly once" &&
    cmp -s "$WORK/v12.before" "$DM"; then
    pass "V12 duplicated field refuses before any write"
else
    fail "V12 duplicated field: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V13. a missing next-revisit field hits the same count guard -- the
#      c2=0 direction on an otherwise clean meta (#222 b W2: built from a
#      single-interval fixture so a weakened guard cannot hide behind c1)
MSCRATCH=$WORK/noNext$$
write_meta "$MSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
MN=$(meta_path "$MSCRATCH" RM-9001)
sed -i '/^next-revisit: /d' "$MN"
cp "$MN" "$WORK/v13.before"
SCRATCH=$MSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "not found exactly once" &&
    cmp -s "$WORK/v13.before" "$MN"; then
    pass "V13 missing next-revisit hits the count guard"
else
    fail "V13 missing next-revisit: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V14. an un-enterable RM_AUDIT_ROOT fails loud (env arm)
OUT=$(RM_AUDIT_ROOT="$WORK/gone$$" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-revisit.sh" RM-9001 clean 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "cannot enter RM_AUDIT_ROOT"; then
    pass "V14 un-enterable RM_AUDIT_ROOT fails loud"
else
    fail "V14 bad root: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# V15. wrong argument count is a usage error
one_scratch 1m 2026-06-01 v15
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit
if [ "$RC" -eq 2 ] && contains "$OUT" "usage:"; then
    pass "V15 wrong argument count is a usage error"
else
    fail "V15 usage: expected rc=2 with usage line, got rc=$RC: $OUT"
fi

# V16. a malformed id is a usage error
one_scratch 1m 2026-06-01 v16
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-99 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "bad id 'RM-99'"; then
    pass "V16 malformed id is a usage error"
else
    fail "V16 bad id: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# V17. a corrupt status is an env failure, not a domain refusal
#      (#222 a W4: only a genuine retired meta is refused rc=1); the
#      meta stays byte-identical (cp + cmp, per-shape symmetry with
#      V20 on the same die arm)
PSCRATCH=$WORK/paused$$
write_meta "$PSCRATCH" RM-9001 paused 1m 2026-06-01 2026-05-01
PM=$(meta_path "$PSCRATCH" RM-9001)
cp "$PM" "$WORK/v17.before"
SCRATCH=$PSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "bad status 'paused'" &&
    cmp -s "$WORK/v17.before" "$PM"; then
    pass "V17 corrupt status is an env failure, meta untouched"
else
    fail "V17 corrupt status: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V18. a duplicated next-revisit field (c2=2) is the same violation in
#      the other operand direction -- without the count guard both
#      copies would be silently rewritten to the new value (#222 b W2)
NSCRATCH=$WORK/dupnr$$
write_meta "$NSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
NM=$(meta_path "$NSCRATCH" RM-9001)
sed -i '/^next-revisit: /p' "$NM"
cp "$NM" "$WORK/v18.before"
SCRATCH=$NSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "not found exactly once" &&
    cmp -s "$WORK/v18.before" "$NM"; then
    pass "V18 duplicated next-revisit refuses"
else
    fail "V18 duplicated next-revisit: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V19. an unparsable revisit date dies loud inside the date math (the
#      revisit counterpart of the report's R6) -- #222 b W1: this die arm was
#      the one the a-wave sweep table missed
one_scratch 1m 2026-06-01 v19
SCRATCH=$VSCRATCH
T=2026-13-99
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "next-revisit computation failed"; then
    pass "V19 unparsable revisit date dies in the date math"
else
    fail "V19 bad FORCE_TODAY: expected rc=2 naming it, got rc=$RC: $OUT"
fi

# V20. a missing status field is the corrupt shape that motivated the
#      #222 a W4 split -- it must die rc=2 (run the audit), never fall into a
#      refusal branch (#222 b W3: pinned shape, not just the paused variant)
SSCRATCH=$WORK/nostatus$$
write_meta "$SSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
SM=$(meta_path "$SSCRATCH" RM-9001)
sed -i '/^status: /d' "$SM"
cp "$SM" "$WORK/v20.before"
SCRATCH=$SSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
if [ "$RC" -eq 2 ] && contains "$OUT" "bad status ''" &&
    cmp -s "$WORK/v20.before" "$SM"; then
    pass "V20 missing status dies rc=2, meta untouched"
else
    fail "V20 missing status: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V21. #233 cross-artifact agreement on a bare 'reviewed:' line (key
#      present, no date -- the hand-edit slip): the meta counts as
#      PENDING everywhere -- the report's approval queue lists it, the
#      regenerated INDEX renders it **pending** (never 'approved'),
#      and the audit blocks the malformed line (inv 9).
BSCRATCH=$WORK/bare$$
mkdir -p "$BSCRATCH/scripts" "$BSCRATCH/agent" "$BSCRATCH/internal/records" \
    "$BSCRATCH/internal/rules-meta" "$BSCRATCH/tests"
cp "$REPO_ROOT/scripts/gen-rules-index.py" "$BSCRATCH/scripts/"
: >"$BSCRATCH/tests/AGENTS.md"
cat >"$BSCRATCH/agent/conventions.md" <<'EOF'
# Conventions

## Interactive prompts (y/n)

- Demo rule RM-9003 body text. (RM-9003)
EOF
: >"$BSCRATCH/agent/test-fidelity.md"
: >"$BSCRATCH/agent/review-concept.md"
: >"$BSCRATCH/agent/docs-loop.md"
: >"$BSCRATCH/agent/gates.md"
: >"$BSCRATCH/agent/ci-watch.md"
: >"$BSCRATCH/AGENTS.md"
cat >"$BSCRATCH/internal/records/rules-meta.md" <<'EOF'
# Record

## Revisit ladder

- Demo rule RM-9004 body text. (RM-9004)
EOF
# RM-9003: the bare line (write_meta '' emits 'reviewed: ' with a
# trailing space; normalized to the exact bare form). RM-9004: a
# regular approved meta -- the contrast that makes the pin discriminate.
write_meta "$BSCRATCH" RM-9003 active 1m 2026-11-16 ""
write_meta "$BSCRATCH" RM-9004 active 1m 2026-11-16 2026-05-01 \
    internal/records/rules-meta.md#revisit-ladder
sed -i 's/^reviewed: $/reviewed:/' "$(meta_path "$BSCRATCH" RM-9003)"
SCRATCH=$BSCRATCH
T=2026-10-22
run_report
BAOUT=$(RM_AUDIT_ROOT="$BSCRATCH" FORCE_TODAY=2026-10-22 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
BARC=$?
BROW=$(grep '| \[RM-9003\]' "$BSCRATCH/internal/rules-meta/INDEX.md" | head -1)
BROW4=$(grep '| \[RM-9004\]' "$BSCRATCH/internal/rules-meta/INDEX.md" | head -1)
BHEAD=$(grep '· [0-9]* review-pending' "$BSCRATCH/internal/rules-meta/INDEX.md" |
    head -1)
BBUL=$(grep '^- \*\*Review pending:\*\*' \
    "$BSCRATCH/internal/rules-meta/INDEX.md" | head -1)
BQ=$(printf '%s\n' "$OUT" | sed -n 's/^review-pending (approval queue): //p')
case "$BROW" in *'**pending**'*) _b3_ok=1 ;; *) _b3_ok=0 ;; esac
case "$BROW4" in *'| approved |'*) _b4_ok=1 ;; *) _b4_ok=0 ;; esac
# #317 a F1: the pending LIST feeds the header count and the bullet --
# a regression confined to that list site must redden here too.
case "$BHEAD" in *'· 1 review-pending ·'*) _bh_ok=1 ;; *) _bh_ok=0 ;; esac
case "$BBUL" in *RM-9003*) _bb_ok=1 ;; *) _bb_ok=0 ;; esac
if [ "$RC" -eq 0 ] && [ "$BQ" = "1" ] && contains "$OUT" "RM-9003" &&
    [ "$BARC" -eq 1 ] && contains "$BAOUT" "bare 'reviewed:' line (key without a value)" &&
    [ "$_b3_ok" = 1 ] && [ "$_b4_ok" = 1 ] && [ "$_bh_ok" = 1 ] &&
    [ "$_bb_ok" = 1 ]; then
    pass "V21 bare reviewed line: pending everywhere"
else
    fail "V21 bare reviewed agreement: report rc=$RC queue=$BQ audit rc=$BARC index3=$_b3_ok index4=$_b4_ok hdr=$_bh_ok bul=$_bb_ok: $BAOUT"
fi

# V22. #317 a F2: paired quotes normalize in ALL FOUR extractors --
#      a quoted-empty reviewed: ("") is pending everywhere (report
#      queue, INDEX; the audit reads it as absent and blocks on the
#      template log line), and a quoted date ('2026-05-01') strips to
#      the bare date and stays approved everywhere.
QSCRATCH=$WORK/quoted$$
mkdir -p "$QSCRATCH/scripts" "$QSCRATCH/agent" "$QSCRATCH/internal/records" \
    "$QSCRATCH/internal/rules-meta" "$QSCRATCH/tests"
cp "$REPO_ROOT/scripts/gen-rules-index.py" "$QSCRATCH/scripts/"
: >"$QSCRATCH/tests/AGENTS.md"
cat >"$QSCRATCH/agent/conventions.md" <<'EOF'
# Conventions

## Interactive prompts (y/n)

- Demo rule RM-9005 body text. (RM-9005)
EOF
: >"$QSCRATCH/agent/test-fidelity.md"
: >"$QSCRATCH/agent/review-concept.md"
: >"$QSCRATCH/agent/docs-loop.md"
: >"$QSCRATCH/agent/gates.md"
: >"$QSCRATCH/agent/ci-watch.md"
: >"$QSCRATCH/AGENTS.md"
cat >"$QSCRATCH/internal/records/rules-meta.md" <<'EOF'
# Record

## Revisit ladder

- Demo rule RM-9006 body text. (RM-9006)
EOF
write_meta "$QSCRATCH" RM-9005 active 1m 2026-11-16 ""
write_meta "$QSCRATCH" RM-9006 active 1m 2026-11-16 2026-05-01 \
    internal/records/rules-meta.md#revisit-ladder
sed -i 's/^reviewed: $/reviewed: ""/' "$(meta_path "$QSCRATCH" RM-9005)"
sed -i "s/^reviewed: 2026-05-01\$/reviewed: '2026-05-01'/" \
    "$(meta_path "$QSCRATCH" RM-9006)"
# #317 b B4: assert the quoted-date rewrite actually applied -- a
# write_meta shape drift turns the sed into a silent no-op and drops
# the audit single-quote arm's only coverage.
case "$(sed -n "s/^reviewed: //p" "$(meta_path "$QSCRATCH" RM-9006)")" in
    "'2026-05-01'") _qfix_ok=1 ;; *) _qfix_ok=0 ;;
esac
SCRATCH=$QSCRATCH
T=2026-10-22
run_report
QAOUT=$(RM_AUDIT_ROOT="$QSCRATCH" FORCE_TODAY=2026-10-22 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
QARC=$?
QIDX=$QSCRATCH/internal/rules-meta/INDEX.md
QROW5=$(grep '| \[RM-9005\]' "$QIDX" | head -1)
QROW6=$(grep '| \[RM-9006\]' "$QIDX" | head -1)
QHEAD=$(grep '· [0-9]* review-pending' "$QIDX" | head -1)
QBUL=$(grep '^- \*\*Review pending:\*\*' "$QIDX" | head -1)
QQ=$(printf '%s\n' "$OUT" | sed -n 's/^review-pending (approval queue): //p')
case "$QROW5" in *'**pending**'*) _q5_ok=1 ;; *) _q5_ok=0 ;; esac
case "$QROW6" in *'| approved |'*) _q6_ok=1 ;; *) _q6_ok=0 ;; esac
case "$QHEAD" in *'· 1 review-pending ·'*) _qh_ok=1 ;; *) _qh_ok=0 ;; esac
case "$QBUL" in *RM-9005*) _qb_ok=1 ;; *) _qb_ok=0 ;; esac
if [ "$RC" -eq 0 ] && [ "$QQ" = "1" ] && contains "$OUT" "RM-9005" &&
    [ "$QARC" -eq 1 ] &&
    contains "$QAOUT" "no reviewed field" && ! contains "$QAOUT" "RM-9006" &&
    [ "$_qfix_ok" = 1 ] &&
    [ "$_q5_ok" = 1 ] && [ "$_q6_ok" = 1 ] && [ "$_qh_ok" = 1 ] &&
    [ "$_qb_ok" = 1 ]; then
    pass "V22 quoted reviewed normalizes everywhere"
else
    fail "V22 quoted reviewed agreement: report rc=$RC queue=$QQ audit rc=$QARC fix=$_qfix_ok row5=$_q5_ok row6=$_q6_ok hdr=$_qh_ok bul=$_qb_ok: $QAOUT"
fi

# V23. #317 b B1: paired quotes normalize in the fourth extractor too
#      (rules-revisit.sh fm) -- a quoted status/revisit-interval hand
#      edit reaches the ladder like its bare twin instead of dying as
#      "bad status '\"active\"' (run the audit)" while the audit, the
#      report and the INDEX all accept the same meta.
one_scratch 1m 2026-06-01 v23
QFM=$(meta_path "$VSCRATCH" RM-9001)
sed -i 's/^status: active$/status: "active"/' "$QFM"
sed -i "s/^revisit-interval: 1m\$/revisit-interval: '1m'/" "$QFM"
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean "quoted values normalize"
if [ "$RC" -eq 0 ] && contains "$OUT" "RM-9001: clean" &&
    contains "$OUT" "1m -> 6m" && contains "$OUT" "next-revisit 2026-12-15" &&
    line_is "$QFM" "revisit-interval: 6m" &&
    line_is "$QFM" "next-revisit: 2026-12-15"; then
    pass "V23 quoted frontmatter takes the ladder"
else
    fail "V23 quoted frontmatter: expected clean ladder despite quoted values, rc=$RC: $OUT"
fi

# V24. #317 d D1: the strip peels exactly ONE quote layer, matching
#      gen-rules-index.py's parser -- a double-wrapped value
#      (status: "'active'") stays 'active' for every extractor, so
#      all three shell tools fail loud on it instead of blessing a
#      value the INDEX silently drops from its active/retired
#      buckets (two-layer sed stripped it to active everywhere).
one_scratch 1m 2026-06-01 v24
DWFM=$(meta_path "$VSCRATCH" RM-9001)
sed -i "s/^status: active\$/status: \"'active'\"/" "$DWFM"
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean
DWREV=$RC
DWOUT=$OUT
run_report
DWREP=$RC
DWAOUT=$(RM_AUDIT_ROOT="$VSCRATCH" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
DWARC=$?
case "$DWOUT" in *"bad status ''active''"*) _dwr_ok=1 ;; *) _dwr_ok=0 ;; esac
case "$OUT" in *"bad status ''active''"*) _dwp_ok=1 ;; *) _dwp_ok=0 ;; esac
case "$DWAOUT" in *"bad status: ''active''"*) _dwa_ok=1 ;; *) _dwa_ok=0 ;; esac
if [ "$DWREV" -eq 2 ] && [ "$_dwr_ok" = 1 ] && [ "$DWREP" -eq 2 ] &&
    [ "$_dwp_ok" = 1 ] && [ "$DWARC" -eq 1 ] && [ "$_dwa_ok" = 1 ]; then
    pass "V24 double-wrap strips exactly one layer"
else
    fail "V24 double-wrap one-layer: revisit rc=$DWREV/$_dwr_ok report rc=$DWREP/$_dwp_ok audit rc=$DWARC/$_dwa_ok: $DWAOUT"
fi

# ------------------------------------------------------------- summary
# V25. #232: an unreadable meta subtree kills the report rc=2 BEFORE
#      any lane prints -- the worklist is never partial (the readable
#      sibling meta must not soften that). (#318 a B1): "overdue:" is
#      the FIRST lane -- its absence pins no-partial output; (#318
#      a B7): find's per-path stderr must be relayed ("find error:"
#      lines). Probe runs as the non-root suite user; root skips
#      disclosed, like the peers (#318 a B3) -- the red would be
#      spurious (root reads through chmod 000).
#      (renumbered from V22 at the master merge: #317 took V21-V24;
#      the pr-318 rounds a-c timeline cites this arm as V22)
if [ "$(id -u)" -eq 0 ]; then
    echo "  pin skipped: V25 needs a non-root uid (root reads through 000)"
else
    XSCRATCH=$WORK/unread$$
    write_meta "$XSCRATCH" RM-9001 active 1m 2026-06-01 2026-05-01
    write_meta "$XSCRATCH" RM-9011 active 1m 2026-06-01 2026-05-01
    chmod 000 "$(dirname "$(meta_path "$XSCRATCH" RM-9011)")"
    SCRATCH=$XSCRATCH
    T=2026-06-15
    run_report
    if [ "$RC" -eq 2 ] && contains "$OUT" "find reported errors" &&
        contains "$OUT" "rules-report: find error:" &&
        ! contains "$OUT" "overdue:" && ! contains "$OUT" "review-pending"; then
        pass "V25 unreadable subtree kills the report before lanes"
    else
        fail "V25 unreadable subtree: expected rc=2 + find stderr relay + no lanes, got rc=$RC: $OUT"
    fi
    chmod 755 "$(dirname "$(meta_path "$XSCRATCH" RM-9011)")" # (#318 a B4)
fi

# R14. #321: duplicate frontmatter keys in the report -- FIRST wins
#      (head -1, the canonical rule; the audit blocks duplicates, the
#      report stays deterministic on ungated trees). Both orders from
#      the issue's evidence matrix: bare-first reviewed -> pending
#      (queue 1), dated-first -> approved (queue 0).
D1S=$WORK/dup321a$$
write_meta "$D1S" RM-9001 active 1m 2026-06-01 2026-05-01
sed -i 's/^reviewed: 2026-05-01$/reviewed:\nreviewed: 2026-05-01/' \
    "$(meta_path "$D1S" RM-9001)"
OUT=$(RM_AUDIT_ROOT="$D1S" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 0 ] && contains "$OUT" "review-pending (approval queue): 1" &&
    contains "$OUT" "RM-9001"; then
    pass "R14 bare-first duplicate reads pending (first wins)"
else
    fail "R14 bare-first duplicate: expected queue=1, got rc=$RC: $OUT"
fi
D2S=$WORK/dup321b$$
write_meta "$D2S" RM-9001 active 1m 2026-06-01 2026-05-01
sed -i 's/^reviewed: 2026-05-01$/reviewed: 2026-05-01\nreviewed:/' \
    "$(meta_path "$D2S" RM-9001)"
OUT=$(RM_AUDIT_ROOT="$D2S" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-report.sh" 2>&1)
RC=$?
if [ "$RC" -eq 0 ] && contains "$OUT" "review-pending (approval queue): 0"; then
    pass "R14 dated-first duplicate reads approved"
else
    fail "R14 dated-first duplicate: expected queue=0, got rc=$RC: $OUT"
fi

# R15. #333 amendment re-queue agreement: an approved-then-amended meta
#      is pending EVERYWHERE and legal in the audit -- the report's
#      approval queue lists it with its amendment date (marked as a
#      re-approval, distinct from a first review), the regenerated
#      INDEX renders the row **amended — pending** (never 'approved'),
#      the header count and both Actionable bullets carry it, and the
#      audit stays green (the field pairs with the amendment log
#      line). Contrast arms: a plain approved meta stays out of the
#      queue; a never-approved meta lists unmarked.
ASCRATCH=$WORK/amended$$
mkdir -p "$ASCRATCH/scripts" "$ASCRATCH/agent" "$ASCRATCH/internal/records" \
    "$ASCRATCH/internal/rules-meta" "$ASCRATCH/tests"
cp "$REPO_ROOT/scripts/gen-rules-index.py" "$ASCRATCH/scripts/"
: >"$ASCRATCH/tests/AGENTS.md"
cat >"$ASCRATCH/agent/conventions.md" <<'EOF'
# Conventions

## Interactive prompts (y/n)

- Demo rule RM-9007 body text. (RM-9007)
- Demo rule RM-9009 body text. (RM-9009)
EOF
: >"$ASCRATCH/agent/test-fidelity.md"
: >"$ASCRATCH/agent/review-concept.md"
: >"$ASCRATCH/agent/docs-loop.md"
: >"$ASCRATCH/agent/gates.md"
: >"$ASCRATCH/agent/ci-watch.md"
: >"$ASCRATCH/AGENTS.md"
cat >"$ASCRATCH/internal/records/rules-meta.md" <<'EOF'
# Record

## Revisit ladder

- Demo rule RM-9008 body text. (RM-9008)
EOF
write_meta "$ASCRATCH" RM-9007 active 1m 2026-11-16 2026-05-01
write_meta "$ASCRATCH" RM-9008 active 1m 2026-11-16 - \
    internal/records/rules-meta.md#revisit-ladder
write_meta "$ASCRATCH" RM-9009 active 1m 2026-11-16 2026-05-01
# write_meta always appends an approval log line; the never-approved
# contrast meta must not carry one (the audit's inv 9 would block it)
sed -i '/^- 2026-05-01 approved by maintainer (direct chat review)\.$/d' \
    "$(meta_path "$ASCRATCH" RM-9008)"
AM9=$(meta_path "$ASCRATCH" RM-9009)
sed -i 's/^reviewed: 2026-05-01$/reviewed: 2026-05-01\namended: 2026-06-01/' "$AM9"
printf '%s\n' \
    '- 2026-06-01 amended — scratch amendment; maintainer review pending.' \
    >>"$AM9"
SCRATCH=$ASCRATCH
T=2026-10-22
run_report
AAOUT=$(RM_AUDIT_ROOT="$ASCRATCH" FORCE_TODAY=2026-10-22 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
AARC=$?
AIDX=$ASCRATCH/internal/rules-meta/INDEX.md
AROW7=$(grep '| \[RM-9007\]' "$AIDX" | head -1)
AROW8=$(grep '| \[RM-9008\]' "$AIDX" | head -1)
AROW9=$(grep '| \[RM-9009\]' "$AIDX" | head -1)
AHEAD=$(grep '· [0-9]* review-pending' "$AIDX" | head -1)
ABULP=$(grep '^- \*\*Review pending:\*\*' "$AIDX" | head -1)
ABULA=$(grep '^- \*\*Amended — pending:\*\*' "$AIDX" | head -1)
AQUEUE=$(printf '%s\n' "$OUT" | sed -n '/^review-pending/,/^next due/p')
case "$AROW9" in *'| **amended — pending** |'*) _r9_ok=1 ;; *) _r9_ok=0 ;; esac
case "$AROW7" in *'| approved |'*) _r7_ok=1 ;; *) _r7_ok=0 ;; esac
case "$AROW8" in *'| **pending** |'*) _r8_ok=1 ;; *) _r8_ok=0 ;; esac
case "$AHEAD" in *'· 2 review-pending ·'*) _ah_ok=1 ;; *) _ah_ok=0 ;; esac
case "$ABULP" in *RM-9008*) case "$ABULP" in *RM-9009*) _bp_ok=0 ;; *) _bp_ok=1 ;; esac ;;
*) _bp_ok=0 ;;
esac
case "$ABULA" in *'RM-9009 (2026-06-01)'*) _ba_ok=1 ;; *) _ba_ok=0 ;; esac
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" "review-pending (approval queue): 2" &&
    out_line_is "$OUT" "  RM-9009 (amended 2026-06-01 -- re-approval)" &&
    out_line_is "$OUT" "  RM-9008" &&
    ! out_line_is "$OUT" "  RM-9007" &&
    ! contains "$AQUEUE" "RM-9007" &&
    [ "$AARC" -eq 0 ] && contains "$AAOUT" "0 blocking" &&
    [ "$_r9_ok" = 1 ] && [ "$_r7_ok" = 1 ] && [ "$_r8_ok" = 1 ] &&
    [ "$_ah_ok" = 1 ] && [ "$_bp_ok" = 1 ] && [ "$_ba_ok" = 1 ]; then
    pass "R15 amended meta: re-approval queue everywhere"
else
    fail "R15 amended agreement: report rc=$RC audit rc=$AARC row9=$_r9_ok row7=$_r7_ok row8=$_r8_ok hdr=$_ah_ok bulp=$_bp_ok bula=$_ba_ok: $AAOUT"
fi

# R16. #884: the unmarked post-approval lane -- the wording-class
#      sweep. One approved fixture meta per wording class from the
#      #880 evidence (edited, revised, corrected, instance updated,
#      scope narrowed, gate raise wave): every class lists as a
#      candidate row (id + date + first physical line of the change
#      line), a control meta without any post-approval change stays
#      out, and the audit stays GREEN on the same scratch -- that
#      green is the class claim itself (the wordings are invisible to
#      invariant 9 by construction); the lane is what makes them
#      findable. Fixture dates sit outside the overdue/horizon lanes
#      so every candidate id appears in exactly one row.
WSC=$WORK/wording$$
audit_scratch "$WSC" RM-9051 RM-9052 RM-9053 RM-9054 RM-9055 RM-9056 \
    RM-9057
for _id in RM-9051 RM-9052 RM-9053 RM-9054 RM-9055 RM-9056 RM-9057; do
    write_meta "$WSC" "$_id" active 1m 2027-06-01 2026-05-01
done
for _w in \
    "RM-9051|2026-05-10|edited on maintainer review (chat): wording." \
    "RM-9052|2026-05-11|revised (#291): wording only." \
    "RM-9053|2026-05-12|corrected on the fix wave: the guard shape." \
    "RM-9054|2026-05-13|instance updated to the new seam." \
    "RM-9055|2026-05-14|scope narrowed to the escalation bullet." \
    "RM-9056|2026-05-15|gate raise wave (maintainer direction)."; do
    _id=${_w%%|*}
    _rest=${_w#*|}
    _date=${_rest%%|*}
    _text=${_rest#*|}
    printf '%s\n' "- $_date $_text" >>"$(meta_path "$WSC" "$_id")"
done
SCRATCH=$WSC
T=2026-06-15
run_report
WAOUT=$(RM_AUDIT_ROOT="$WSC" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
WARC=$?
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" \
        "unmarked post-approval changes (candidates for manual triage): 6" &&
    out_line_is "$OUT" \
        "  RM-9051  2026-05-10 edited on maintainer review (chat): wording." &&
    out_line_is "$OUT" "  RM-9052  2026-05-11 revised (#291): wording only." &&
    out_line_is "$OUT" \
        "  RM-9053  2026-05-12 corrected on the fix wave: the guard shape." &&
    out_line_is "$OUT" "  RM-9054  2026-05-13 instance updated to the new seam." &&
    out_line_is "$OUT" \
        "  RM-9055  2026-05-14 scope narrowed to the escalation bullet." &&
    out_line_is "$OUT" \
        "  RM-9056  2026-05-15 gate raise wave (maintainer direction)." &&
    ! contains "$OUT" "RM-9057" &&
    [ "$WARC" -eq 0 ] && contains "$WAOUT" "0 blocking"; then
    pass "R16 wording sweep: six classes listed, audit stays green"
else
    fail "R16 wording sweep: rc=$RC audit rc=$WARC out: $OUT -- audit: $WAOUT"
fi

# R17. #884: same-day ties are order-decided -- approve-then-edit
#      queues (the change is uncertified), edit-then-approve clears
#      (the fresh approval certifies the edited content). Both log
#      lines share one date; file order alone decides. The audit leg
#      proves both fixtures are legal states (the edit is not an
#      invariant-9 event either way).
SDS=$WORK/sameday$$
audit_scratch "$SDS" RM-9061 RM-9062
write_meta "$SDS" RM-9061 active 1m 2027-06-01 2026-05-10
sed -i 's/^- 2026-05-01 approved by maintainer (direct chat review)\.$/- 2026-05-10 approved by maintainer (direct chat review)./' \
    "$(meta_path "$SDS" RM-9061)"
printf '%s\n' '- 2026-05-10 edited on maintainer review (chat): wording.' \
    >>"$(meta_path "$SDS" RM-9061)"
write_meta "$SDS" RM-9062 active 1m 2027-06-01 2026-05-10
sed -i 's/^- 2026-05-01 approved by maintainer (direct chat review)\.$/- 2026-05-10 edited before approval: wording.\n- 2026-05-10 approved by maintainer (direct chat review)./' \
    "$(meta_path "$SDS" RM-9062)"
SCRATCH=$SDS
T=2026-06-15
run_report
SAOUT=$(RM_AUDIT_ROOT="$SDS" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
SARC=$?
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" \
        "unmarked post-approval changes (candidates for manual triage): 1" &&
    out_line_is "$OUT" \
        "  RM-9061  2026-05-10 edited on maintainer review (chat): wording." &&
    ! contains "$OUT" "RM-9062" &&
    [ "$SARC" -eq 0 ] && contains "$SAOUT" "0 blocking"; then
    pass "R17 same-day ties: approve-then-edit queues, edit-then-approve clears"
else
    fail "R17 same-day ties: rc=$RC audit rc=$SARC: $SAOUT"
fi

# R18. #884: the negative arms -- each exclusion reason carries its
#      own discriminating fixture (a pin that only greens when its
#      gate is present). RM-9071 (amended: field + paired marker
#      line) is the legal in-queue state -- visible in the
#      re-approval queue, absent from the lane; RM-9072 (never
#      approved, approval line stripped) is the #880 boundary and
#      stays in the queue unmarked; RM-9073 is retired (exempt);
#      RM-9074 (marker line WITHOUT the field) is audit-visible as a
#      BLOCK -- the lane excludes by token, not only by field;
#      RM-9075 (fielded marker, then a token-free edit after it) is
#      the stale-field shape -- the queue already carries it, the
#      field gate is what keeps it out of the lane. RM-9072/9073
#      carry change lines so dropping the reviewed or active gate
#      reddens here too. RM-9076 (a post-approval created line) and
#      RM-9077 (a retired-opener line on an active meta) discriminate
#      the opener-vocabulary gates (#1006 a B1, A2+B2) -- R16's
#      control meta cannot (its approval line clears the tracked
#      change, so deleting a vocabulary entry leaves every pin green).
NGS=$WORK/negarm$$
audit_scratch "$NGS" RM-9071 RM-9072 RM-9073 RM-9074 RM-9075 RM-9076 \
    RM-9077
write_meta "$NGS" RM-9071 active 1m 2027-06-01 2026-05-01
sed -i 's/^reviewed: 2026-05-01$/reviewed: 2026-05-01\namended: 2026-05-10/' \
    "$(meta_path "$NGS" RM-9071)"
printf '%s\n' '- 2026-05-10 amended — wording fix; maintainer review pending.' \
    >>"$(meta_path "$NGS" RM-9071)"
write_meta "$NGS" RM-9072 active 1m 2027-06-01 -
printf '%s\n' '- 2026-02-10 revised during drafting.' \
    >>"$(meta_path "$NGS" RM-9072)"
sed -i '/^- 2026-05-01 approved by maintainer (direct chat review)\.$/d' \
    "$(meta_path "$NGS" RM-9072)"
write_meta "$NGS" RM-9073 retired 1m 2027-06-01 2026-05-01
printf '%s\n' '- 2026-05-10 revised before retirement.' \
    >>"$(meta_path "$NGS" RM-9073)"
write_meta "$NGS" RM-9074 active 1m 2027-06-01 2026-05-01
printf '%s\n' '- 2026-05-10 amended — wording fix; maintainer review pending.' \
    >>"$(meta_path "$NGS" RM-9074)"
write_meta "$NGS" RM-9075 active 1m 2027-06-01 2026-05-01
sed -i 's/^reviewed: 2026-05-01$/reviewed: 2026-05-01\namended: 2026-05-10/' \
    "$(meta_path "$NGS" RM-9075)"
printf '%s\n' '- 2026-05-10 amended — wording fix; maintainer review pending.' \
    >>"$(meta_path "$NGS" RM-9075)"
printf '%s\n' '- 2026-05-12 edited after the amendment: the example.' \
    >>"$(meta_path "$NGS" RM-9075)"
write_meta "$NGS" RM-9076 active 1m 2027-06-01 2026-05-01
printf '%s\n' \
    '- 2026-05-10 created — a post-approval created line is not a content change.' \
    >>"$(meta_path "$NGS" RM-9076)"
write_meta "$NGS" RM-9077 active 1m 2027-06-01 2026-05-01
printf '%s\n' \
    '- 2026-05-10 retired — mistakenly recorded; the meta stays active.' \
    >>"$(meta_path "$NGS" RM-9077)"
SCRATCH=$NGS
T=2026-06-15
run_report
NAOUT=$(RM_AUDIT_ROOT="$NGS" FORCE_TODAY=2026-06-15 \
    sh "$REPO_ROOT/scripts/rules-audit.sh" 2>&1)
NARC=$?
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" \
        "unmarked post-approval changes (candidates for manual triage): 0" &&
    out_line_is "$OUT" "  RM-9071 (amended 2026-05-10 -- re-approval)" &&
    out_line_is "$OUT" "  RM-9072" &&
    out_line_is "$OUT" "  RM-9075 (amended 2026-05-10 -- re-approval)" &&
    ! contains "$OUT" "  RM-9073" && ! contains "$OUT" "  RM-9074" &&
    ! contains "$OUT" "revised during drafting" &&
    ! contains "$OUT" "revised before retirement" &&
    ! contains "$OUT" "edited after the amendment" &&
    ! contains "$OUT" "  RM-9076" &&
    ! contains "$OUT" "post-approval created line" &&
    ! contains "$OUT" "  RM-9077" &&
    ! contains "$OUT" "mistakenly recorded" &&
    [ "$NARC" -eq 1 ] &&
    contains "$NAOUT" "RM-9074.md -- amended after approval"; then
    pass "R18 negative arms: marker, fielded, never-approved, retired, openers all excluded"
else
    fail "R18 negative arms: rc=$RC audit rc=$NARC out: $OUT -- audit: $NAOUT"
fi

# R19. #884: the newest content-change line wins -- older unmarked
#      changes stay unmarked (the fresh approval certifies current
#      content; the newest event is the triage subject, PR #883's
#      backfill discipline), and a revisit line after the change
#      neither clears it nor counts as a change (a revisit is not an
#      approval).
NWS=$WORK/newest$$
audit_scratch "$NWS" RM-9081 RM-9082
write_meta "$NWS" RM-9081 active 1m 2027-06-01 2026-05-01
printf '%s\n' '- 2026-05-10 revised (old wording).' >>"$(meta_path "$NWS" RM-9081)"
printf '%s\n' '- 2026-05-12 corrected on review: the shape.' \
    >>"$(meta_path "$NWS" RM-9081)"
write_meta "$NWS" RM-9082 active 1m 2027-06-01 2026-05-01
printf '%s\n' '- 2026-05-10 revised (wording).' >>"$(meta_path "$NWS" RM-9082)"
printf '%s\n' \
    '- 2026-05-12 revisit clean — no changes (interval 1m -> 6m, next 2027-06-12).' \
    >>"$(meta_path "$NWS" RM-9082)"
SCRATCH=$NWS
T=2026-06-15
run_report
if [ "$RC" -eq 0 ] &&
    out_line_is "$OUT" \
        "unmarked post-approval changes (candidates for manual triage): 2" &&
    out_line_is "$OUT" "  RM-9081  2026-05-12 corrected on review: the shape." &&
    out_line_is "$OUT" "  RM-9082  2026-05-10 revised (wording)." &&
    ! contains "$OUT" "revised (old wording)"; then
    pass "R19 newest wins: revisit neither clears nor counts"
else
    fail "R19 newest wins: rc=$RC: $OUT"
fi

# V26. the writeback preserves the meta's inode and mode: the
#     rewrite must go through the original file, not an mv-replace
#     (an inode swap re-owns the file to the caller at mktemp's
#     0600 -- on kit-managed checkouts that locks the owner out;
#     found in the 2026-11-17 wave, fixed the same day)
one_scratch 1m 2026-06-01 v13
SCRATCH=$VSCRATCH
T=2026-06-15
M=$(meta_path "$VSCRATCH" RM-9001)
chmod 640 "$M"
INO_BEFORE=$(stat -c %i "$M")
MODE_BEFORE=$(stat -c %a "$M")
run_revisit RM-9001 clean "inode must survive"
INO_AFTER=$(stat -c %i "$M")
MODE_AFTER=$(stat -c %a "$M")
if [ "$RC" -eq 0 ] && [ "$INO_BEFORE" = "$INO_AFTER" ] &&
    [ "$MODE_BEFORE" = "640" ] && [ "$MODE_AFTER" = "640" ]; then
    pass "V26 write-through: inode+mode preserved (mode $MODE_AFTER), file not re-owned"
else
    fail "V26 write-through: rc=$RC inode $INO_BEFORE->$INO_AFTER mode $MODE_BEFORE->$MODE_AFTER: $OUT"
fi

# V27. #991: the validated temp is re-checked for a symlink swap
#      immediately before the write-through consumes it -- cat
#      resolves the NAME, and the group-writable checkout lets the
#      temp be replaced by a link between the checks above and the
#      cat (the release-sums/Makefile guard shape). The tail stub
#      performs the real log-line check, THEN swaps the temp for a
#      link to attacker bytes: validation passed, swap happened, and
#      the guard must refuse loud instead of writing the attacker's
#      content into the tracked meta. Control arm first: the same
#      fixture unstubbed stays green (the stub fires the gate, not
#      the fixture).
one_scratch 1m 2026-06-01 v27control
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean "control arm"
C27M=$(meta_path "$VSCRATCH" RM-9001)
if [ "$RC" -eq 0 ] && line_is "$C27M" "revisit-interval: 6m"; then
    pass "V27 control: unstubbed fixture stays green"
else
    fail "V27 control: fixture must stay green, got rc=$RC: $OUT"
fi

one_scratch 1m 2026-06-01 v27swap
SCRATCH=$VSCRATCH
T=2026-06-15
M=$(meta_path "$VSCRATCH" RM-9001)
cp "$M" "$WORK/v27.before"
ATTACK=$WORK/v27.attacker
printf 'attacker chosen content V27MARKER\n' >"$ATTACK"
TAILSTUB=$WORK/tailstub.$$
mkdir -p "$TAILSTUB"
REAL_TAIL=$(command -v tail) || REAL_TAIL=/usr/bin/tail
cat >"$TAILSTUB/tail" <<EOF
#!/bin/sh
if [ "\$#" -eq 3 ] && [ "\$1" = -n ] && [ "\$2" = 1 ]; then
    _out=\$("$REAL_TAIL" "\$@")
    rm -f "\$3"
    ln -s "$ATTACK" "\$3"
    printf '%s\n' "\$_out"
    exit 0
fi
exec "$REAL_TAIL" "\$@"
EOF
chmod +x "$TAILSTUB/tail"
OUT=$(RM_AUDIT_ROOT="$VSCRATCH" FORCE_TODAY="$T" PATH="$TAILSTUB:$PATH" \
    sh "$REPO_ROOT/scripts/rules-revisit.sh" RM-9001 clean 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && contains "$OUT" "turned into a symlink" &&
    cmp -s "$WORK/v27.before" "$M" &&
    ! grep -qF "V27MARKER" "$M" &&
    [ -f "$ATTACK" ] &&
    ! find "$VSCRATCH" -name '*.tmp.*' | grep -q .; then
    pass "V27 symlink swap: refused loud, meta untouched, no leftovers"
else
    fail "V27 symlink swap: expected rc=2 + untouched meta, got rc=$RC: $OUT"
fi

# V28. #991 source pin: the guard line itself stays live in
#      scripts/rules-revisit.sh (the behavioral twin above reddens on
#      a removed guard through the swap fixture; this row keeps the
#      construct's presence pinned directly).
check_live "V28 guard line live in rules-revisit.sh" \
    "$REPO_ROOT/scripts/rules-revisit.sh" -qF '[ -L "$TMP" ]'

# V29. #1235: an evidence-scale note is auto-wrapped to the house log
#      shape -- the appended entry is multi-line, the event keyword
#      stays on line 1 (the assert keys on '- DATE revisit clean',
#      so the doubled marker '- - DATE' a hand-wrap helper once
#      produced cannot survive), every continuation carries exactly
#      the 2-space indent, and the interval suffix survives whole on
#      one line.
one_scratch 1m 2026-06-01 v29
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean \
    "probe evidence: pinned construct survived the sabotage cycle; \
sibling sweep found both twin sites; restored bytes matched the \
committed state and the lane stayed green"
M=$(meta_path "$VSCRATCH" RM-9001)
V29ENTRY=$(sed -n '/^- 2026-06-15 revisit clean —/,$p' "$M")
V29LINES=$(printf '%s\n' "$V29ENTRY" | wc -l | tr -d ' ')
V29SHAPE=1
case $(printf '%s\n' "$V29ENTRY" | head -n 1) in
    "- 2026-06-15 revisit clean —"*) ;;
    *) V29SHAPE=0 ;;
esac
# a line that is neither the bullet opener (- space non-space) nor an
# EXACT 2-space continuation (two spaces, then non-space content --
# the wrapper's tokens never begin with a space) breaks the house
# indent; 3+-space lines flag (printf pipes the entry -- an absence
# leg over a multiline string goes through stdin, never a file
# operand)
printf '%s\n' "$V29ENTRY" | grep -vE '^- [^ ]|^  [^ ]' >/dev/null && V29SHAPE=0
printf '%s\n' "$V29ENTRY" |
    grep -qF -- "(interval 1m -> 6m, next 2026-12-15)." || V29SHAPE=0
if [ "$RC" -eq 0 ] && [ "$V29SHAPE" = 1 ] && [ "$V29LINES" -ge 2 ]; then
    pass "V29 auto-wrap: multi-line entry, keyword on line 1, indent 2, suffix intact"
else
    fail "V29 auto-wrap: rc=$RC lines=$V29LINES shape=$V29SHAPE entry: $V29ENTRY"
fi

# V30. #1235 ratchet leg: a planted over-long note leaves ZERO lines
#      over the ratchet budget after the script runs. The note is
#      multibyte-dense on purpose: one unit ('—w ') is 5 bytes but
#      3 characters, so a wrap counting CHARACTERS ONLY -- blind to
#      the byte cap of the dual budget -- fills lines to the full
#      78-character width, up to ~130 bytes per line over the
#      120-byte ratchet -- this pin discriminates the byte-blind
#      arm -- and the trailing space-free token exercises the
#      hard-split path (a single 200-byte token cannot stay inside
#      the budget as one word).
one_scratch 1m 2026-06-01 v30
SCRATCH=$VSCRATCH
T=2026-06-15
V30NOTE=$(printf -- '—w %.0s' $(seq 1 60))$(printf 'u%.0s' $(seq 1 200))
run_revisit RM-9001 clean "$V30NOTE"
M=$(meta_path "$VSCRATCH" RM-9001)
V30OVER=$(LC_ALL=C awk '
    { sub(/^[[:space:]]+/, "") }
    length > 120 { c++ }
    END { print c + 0 }
' "$M")
if [ "$RC" -eq 0 ] && [ "$V30OVER" = 0 ] &&
    line_is "$M" "next-revisit: 2026-12-15"; then
    pass "V30 ratchet leg: zero over-budget lines after the wrap"
else
    fail "V30 ratchet leg: rc=$RC over-budget lines=$V30OVER"
fi

# V31. pr-01236 a B2: a glob-metacharacter NOTE payload passes the
#      first-line case gate as literal DATA -- the entry carries the
#      payload verbatim (no glob expansion at the case word, the
#      command substitution or the fixed-string assert;
#      conventions.md shell-security rule 6: payload attempts are
#      unit-tested). The entry wraps at the 78-character house width
#      (the payload plus date and suffix exceed it), so the payload
#      rides verbatim inside the wrapped entry.
one_scratch 1m 2026-06-01 v31
SCRATCH=$VSCRATCH
T=2026-06-15
run_revisit RM-9001 clean '* [a-z]? -- $PATH `x` %s'
M=$(meta_path "$VSCRATCH" RM-9001)
if [ "$RC" -eq 0 ] &&
    grep -qF -- '* [a-z]? -- $PATH `x` %s' "$M" &&
    grep -qF -- '(interval 1m -> 6m, next 2026-12-15).' "$M"; then
    pass "V31 payload note: glob metacharacters stay literal through the wrap gate"
else
    fail "V31 payload note: expected rc=0 with the payload verbatim, got rc=$RC: $OUT"
fi

# V32. the character cap of the dual budget (maintainer call
#      2026-12-27): an ASCII evidence-scale note wraps so that NO
#      line exceeds the 80-column house mark -- a wrap honoring only
#      the 118-byte cap would render this note's 265-byte entry as
#      lines of 120 and 111 columns, both past the mark, and this
#      pin reds on exactly that arm. The guard counts LC_ALL=C BYTES
#      on an ASCII-only note (chars equal bytes there; the marker's
#      em-dash adds 2 bytes to line 1, which is why the green line 1
#      sits at exactly 80 bytes = 78 chars) -- the byte count is the
#      column count for this fixture, and the bytes metric keeps the
#      count locale-stable. Unwrap identity: joining the entry's
#      lines (bullet and indent stripped) must reproduce the
#      note-plus-suffix string byte-identically.
one_scratch 1m 2026-06-01 v32
SCRATCH=$VSCRATCH
T=2026-06-15
V32NOTE=$(printf 'word%.0s ' $(seq 1 40)) && V32NOTE=${V32NOTE% }
run_revisit RM-9001 clean "$V32NOTE"
M=$(meta_path "$VSCRATCH" RM-9001)
V32OVER=$(LC_ALL=C awk '
    length > 80 { c++ }
    END { print c + 0 }
' "$M")
V32UNWRAP=$(sed -n '/^- 2026-06-15 revisit clean/,$p' "$M" |
    sed 's/^- //; s/^  //' | tr '\n' ' ' | sed 's/ $//')
V32WANT="2026-06-15 revisit clean — $V32NOTE (interval 1m -> 6m, next 2026-12-15)."
if [ "$RC" -eq 0 ] && [ "$V32OVER" = 0 ] && [ "$V32UNWRAP" = "$V32WANT" ]; then
    pass "V32 char cap: zero lines over the 80-mark, unwrap identity holds"
else
    fail "V32 char cap: rc=$RC over-80-mark lines=$V32OVER unwrap-mismatch"
fi

# ------------------------------------------------------------- summary
suite_done "rules-revisit pins"
