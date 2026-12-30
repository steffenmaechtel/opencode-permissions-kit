#!/bin/sh
# test-render-ratchet.sh -- render-row ratchet over the shipped scripts:
# the machine guard for NEW unsanitized render rows (issue #1098).
#
# The convergence campaign (#921 -> #1074) converted the raw-
# interpolation display population and pinned every converted row, but
# those pins guard the EXISTING rows: deleting a twin reds the suite,
# while nothing reddens when a session ADDS a new raw render row --
# that catch rode the review round's class sweep. This ratchet makes
# the catch mechanical, independent of reviewer attention.
#
# Metric: the census counting core from
# internal/records/render-output-convergence.md section 7 (the five
# classifier regexes, the comment skip, the continuation join -- byte-
# verbatim in tests/unit/lib/render_census.py), with the ONE
# discriminating refinement documented record-side in section 8: the
# printf leg counts a row only when the double-quoted FORMAT string
# carries a `$` (argument interpolation is the campaign's clean fix
# shape, `printf '%s\n' "text $value"`). Counted classes: echo rows +
# printf-format rows. Out of scope, deliberately (the issue's scope
# decision): log rows (the `log()` channel scrub guards them since
# #1076 pr 1) and ui rows (the clean form still interpolates -- a
# count cannot discriminate raw from twin'd; that gap closes with
# #1084's render-lint, not with a wider count).
#
# Ratchet mechanics (mirroring test-line-length.sh):
#
#   - the baseline file next to this test records, per file, the
#     echo count and the printf-format count; growth fails, shrinkage
#     passes and prints a "can tighten" hint,
#   - --regen rewrites the baseline from the current tree (deliberate
#     exception path -- review the diff, never regenerate to silence a
#     fail; a regen that grows a count rides the wave's diff review
#     with the growth NAMED),
#   - the exemption register (render-ratchet-exemptions.txt) is the
#     reason channel: hand-maintained, never touched by --regen, one
#     `path|content-anchor|reason` row per deliberately-raw row. Each
#     anchor must match EXACTLY ONE live (non-comment) line of its
#     file: zero matches reds (the row drifted, was converted, or was
#     commented out -- a spelling drift on a named row reddens), two
#     or more reds (ambiguous anchor).
#
# Sabotage legs live INSIDE the suite (the metric self-probe pins the
# exact per-class counts on a scratch fixture, so a broken comment
# skip, a broken continuation join, a dropped format-discrimination or
# a regressed recursive walk reds the probe on every run -- class
# breadth beyond the fixture rides the real-tree growth and stale
# checks against the baseline), plus mirror-
# tree legs: a planted raw echo row over a seeded baseline reds naming
# file and count, converting it to the printf clean form goes green
# with the baseline byte-identical (issue #1098 acceptance b -- the fix
# channel and the exception channel are provably disjoint), and a
# spaced scope file reds as a malformed census row (a filename with
# spaces word-splits the census output -- it must never silently
# skip the growth check).
#
# Run: sh tests/unit/test-render-ratchet.sh

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO_ROOT" || exit 1

# Shared harness (trap-only class): the ratchet's own verdict rows and
# its baseline mechanics stay suite-local; scratch comes from the work
# registry (issue #395) and the central EXIT INT TERM trap cleans it.
. "$REPO_ROOT/tests/unit/lib/harness.sh"

BASELINE="$(dirname "$0")/render-ratchet-baseline.txt"
REGISTER="$(dirname "$0")/render-ratchet-exemptions.txt"
CENSUS="$(dirname "$0")/lib/render_census.py"

# census <root> -- the ONE metric entry point (the measure()
# discipline: regen, growth check and probes all go through it).
census() {
    python3 "$CENSUS" "$1"
}

# register_scan <register> <root> -- verify every exemption entry: the
# anchor must match EXACTLY ONE live (non-comment) line of its file
# (live_src strips full-line comments, so a commented-out exemption
# row goes stale on purpose -- the survivor trap read as drift here).
# Prints FAIL rows for stale, ambiguous and missing-file entries;
# rc 1 on any, silent rc 0 when clean.
register_scan() {
    _rs_reg="$1"
    _rs_root="$2"
    _rs_rc=0
    while IFS='|' read -r _rs_path _rs_anchor _rs_reason; do
        case "$_rs_path" in
            '' | '#'* | ' '*)
                # blank line or a comment row: register data, not an entry
                continue
                ;;
        esac
        # Round a C2 (pr-01293): a register path that escapes the tree
        # (absolute or dot-dot) points the read-only consumers outside
        # REPO_ROOT -- refused loud.
        case "$_rs_path" in
            /* | *..*)
                echo "FAIL register: path escapes the tree: '$_rs_path'"
                _rs_rc=1
                continue
                ;;
        esac
        # Round a S1 (pr-01293): an empty anchor (a path||reason typo)
        # matches every line -- grep -cF '' counts them all -- and a
        # one-line file would pass vacuously.
        case "$_rs_anchor" in
            '')
                echo "FAIL register: $_rs_path: empty anchor -- malformed row (path|anchor|reason)"
                _rs_rc=1
                continue
                ;;
        esac
        if [ ! -f "$_rs_root/$_rs_path" ]; then
            echo "FAIL register: $_rs_path: file missing (anchor '$_rs_anchor')"
            _rs_rc=1
            continue
        fi
        _rs_n=0
        _rs_n="$(live_src "$_rs_root/$_rs_path" | grep -cF -- "$_rs_anchor" || true)"
        case "$_rs_n" in
            1)
                ;;
            0)
                echo "FAIL register: $_rs_path: anchor has no live match: '$_rs_anchor'"
                echo "    (row drifted, was converted, or was commented out -- update the"
                echo "     register entry or drop it)"
                _rs_rc=1
                ;;
            *)
                echo "FAIL register: $_rs_path: anchor matches $_rs_n lines: '$_rs_anchor'"
                echo "    (make the anchor unique)"
                _rs_rc=1
                ;;
        esac
    done <"$_rs_reg"
    return "$_rs_rc"
}

# --regen: rewrite the baseline from the current tree (deliberate
# exception path -- review the diff, never regenerate to silence a
# fail). Atomic: rows land in scratch, the baseline is replaced only
# after the whole census succeeded; an unreadable scope file aborts
# loud (the #818 a T1 discipline), an empty scope refuses loud (zero
# measured files is not a clean verdict -- it would silently wipe the
# baseline and green every later check over nothing).
if [ "${1:-}" = "--regen" ]; then
    _regen_tmp="$(work_new_file)" || {
        echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
        exit 1
    }
    _regen_rc=0
    census "$REPO_ROOT" >"$_regen_tmp" || _regen_rc=$?
    if [ "$_regen_rc" -ne 0 ]; then
        echo "render ratchet: FAILED (--regen aborted: a scope file was unreadable -- named on stderr above)" >&2
        exit 1
    fi
    if [ ! -s "$_regen_tmp" ]; then
        echo "render ratchet: FAILED (--regen measured no files -- scope walk broken, or the tree hit zero deliberately: re-baseline by hand)" >&2
        exit 1
    fi
    _regen_mode=""
    [ -f "$BASELINE" ] && _regen_mode=$(stat -c %a "$BASELINE" 2>/dev/null)
    mv "$_regen_tmp" "$BASELINE"
    # Restore the replaced baseline's mode: the regen tmp file inherits
    # the runner's umask (600 on restrictive hosts) and the mv replaces
    # the baseline wholesale -- without this a maintainer of another
    # account loses read access (#1012 g, live instance this wave).
    chmod "${_regen_mode:-664}" "$BASELINE"
    echo "baseline regenerated: $(wc -l <"$BASELINE" | tr -d ' ') entries -> $BASELINE"
    exit 0
fi

# Loud scratch guards (no set -e here): a failed work_new_file would
# leave the receiver variable empty and every redirect would degenerate
# to a root-level literal. Abort loud.
TMP_CUR="$(work_new_file)" || {
    echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_PROBE="$(work_new_file)" || {
    echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

[ -f "$BASELINE" ] || {
    echo "render ratchet: FAILED (baseline missing)"
    exit 1
}
[ -f "$REGISTER" ] || {
    echo "render ratchet: FAILED (exemption register missing)"
    exit 1
}

# --- metric self-probe (the classes must discriminate, L4) --------------
# Runs the REAL census helper on a scratch fixture whose rows pin every
# class boundary: the commented render row must not count (comment
# skip), the two-physical-line continuation row must count ONCE (the
# join -- the second half carries the `$`, so an unjoined walk counts
# zero and a double-counted join counts two), the printf argument row
# must not count (the clean form), the three format-interpolating
# spellings must count, and the log/ui rows must not count (the scope
# decision). Any metric drift -- a broken leg, a dropped format
# discrimination, or a regressed recursive walk (the hooks-subtree
# row above) -- changes the counts and reds here.
PROBE_DIR="$(work_new)" || {
    echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$PROBE_DIR/files" "$PROBE_DIR/files/opencode-permissions-kit-lib/git-heal/hooks"
cat >"$PROBE_DIR/files/probe.sh" <<'EOF'
# echo "commented raw $VALUE" -- full-comment rows never count
echo "raw $VALUE"
echo "joined plain first half"\
 "second half $JOINED"
printf '%s\n' "arg interpolation is the clean form $VALUE"
printf "format interpolation $VALUE\n"
printf -- "flagged form $VALUE\n"
printf -v _probe_out "assigned form $VALUE\n"
log "log rows are out of ratchet scope $VALUE"
ui_warn "ui rows are out of ratchet scope $VALUE"
EOF
# Round b B1 (pr-01293): the hooks-subtree row pins the RECURSIVE walk
# -- reverting the rglob to a top-level iterdir drops this row from
# the census output and reds the probe, closing the fail-open gap the
# round found (every real git-heal file counts zero rows, so the
# real-tree checks alone pin nothing for the walk).
cat >"$PROBE_DIR/files/opencode-permissions-kit-lib/git-heal/hooks/probe-hook" <<'EOF'
echo "hook row $HOOK"
EOF
_mp_want="$(printf '%s\n' \
    'files/opencode-permissions-kit-lib/git-heal/hooks/probe-hook 1 0' \
    'files/probe.sh 2 3')"
_mp_rc=0
_mp_out="$(census "$PROBE_DIR")" || _mp_rc=$?
if [ "$_mp_rc" -eq 0 ] && [ "$_mp_out" = "$_mp_want" ]; then
    echo "  probe ok: comments skipped, continuations joined, printf-args clean, format-raw counted, log/ui out, hooks subtree walked"
else
    echo "  PROBE BROKEN: metric probe rc=$_mp_rc out='$_mp_out' want='$_mp_want'" >>"$TMP_PROBE"
fi

# --- register self-probe: the anchor rules must discriminate ------------
# A scratch register over a scratch file with one live match, one
# commented-only match, one two-line match and one missing file: the
# clean entry scans silent rc 0, the drift entries FAIL their own
# wordings (the failure path executes, L1), and a control run over a
# clean register stays rc 0 with empty output.
RP="$(work_new)" || {
    echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$RP/files/x"
cat >"$RP/files/x/reg.sh" <<'EOF'
echo "live anchor row $A"
# echo "commented anchor row $B"
echo "twin row $C"
echo "twin row $C"
EOF
cat >"$RP/reg-bad.list" <<'EOF'
files/x/reg.sh|live anchor row|probe: matches exactly one live line
files/x/reg.sh|commented anchor row|probe: only a commented line matches -- must go stale
files/x/reg.sh|twin row|probe: two live lines match -- ambiguous anchor
files/x/missing.sh|any anchor text|probe: missing file fails loud
files/x/reg.sh||probe: empty anchor -- malformed row, must fail loud
../etc/passwd|shadow|probe: escaping path, must be refused
EOF
cat >"$RP/reg-clean.list" <<'EOF'
files/x/reg.sh|live anchor row|probe: the clean control
EOF
_rsp_rc=0
_rsp_out="$(register_scan "$RP/reg-clean.list" "$RP")" || _rsp_rc=$?
if [ "$_rsp_rc" -eq 0 ] && [ -z "$_rsp_out" ]; then
    echo "  probe ok: a clean register scans silent (rc 0, no rows)"
else
    echo "  PROBE BROKEN: clean-register control rc=$_rsp_rc out='$_rsp_out'" >>"$TMP_PROBE"
fi
_rsp_rc=0
_rsp_out="$(register_scan "$RP/reg-bad.list" "$RP" 2>&1)" || _rsp_rc=$?
if [ "$_rsp_rc" -eq 1 ] &&
    printf '%s' "$_rsp_out" | grep -qF "anchor has no live match" &&
    printf '%s' "$_rsp_out" | grep -qF "anchor matches 2 lines" &&
    printf '%s' "$_rsp_out" | grep -qF "file missing" &&
    printf '%s' "$_rsp_out" | grep -qF "empty anchor" &&
    printf '%s' "$_rsp_out" | grep -qF "path escapes the tree"; then
    echo "  probe ok: stale, ambiguous, missing-file, empty-anchor and escaping-path rows all FAIL loud"
else
    echo "  PROBE BROKEN: drift-register rc=$_rsp_rc tail='$(printf '%s' "$_rsp_out" | tail -3 | tr '\n' '|')'" >>"$TMP_PROBE"
fi

# --- mirror legs (the acceptance sabotage, run on every suite pass) ------
# The #818 a T1 mirror: --regen refuses an unreadable scope file (rc 1)
# AND leaves the baseline untouched; an empty scope refuses too. Runs a
# mirrored copy of this suite (harness + census + data) in a scratch
# tree, cwd inside it.
T1M="$(work_new)" || {
    echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
_t1_dir="$(dirname "$0")"
mkdir -p "$T1M/tests/unit/lib" "$T1M/files/x"
cp "$_t1_dir/test-render-ratchet.sh" "$T1M/tests/unit/"
cp "$_t1_dir/lib/harness.sh" "$T1M/tests/unit/lib/"
cp "$_t1_dir/lib/render_census.py" "$T1M/tests/unit/lib/"
cp "$BASELINE" "$T1M/tests/unit/render-ratchet-baseline.txt"
cp "$BASELINE" "$T1M/baseline-orig.txt"
cp "$REGISTER" "$T1M/tests/unit/render-ratchet-exemptions.txt"
printf 'echo "mirror raw row $M1"\n' >"$T1M/files/x/mirror.sh"
printf 'echo "mirror raw row $M2"\n' >"$T1M/files/x/mirror2.sh"
_reg_out=""
if [ "$(id -u)" -eq 0 ]; then
    echo "  pin skipped: unreadable-file leg needs a non-root uid (root reads through 000) (#818 a T1)"
else
    chmod 000 "$T1M/files/x/mirror2.sh"
    _reg_rc=0
    _reg_out=$(cd "$T1M" && sh tests/unit/test-render-ratchet.sh --regen 2>&1) || _reg_rc=$?
    if [ "$_reg_rc" -eq 1 ] &&
        printf '%s' "$_reg_out" | grep -qF 'unreadable scope file' &&
        printf '%s' "$_reg_out" | grep -qF 'regen aborted' &&
        cmp -s "$T1M/tests/unit/render-ratchet-baseline.txt" "$T1M/baseline-orig.txt"; then
        echo "  probe ok: --regen refuses an unreadable scope file, baseline untouched (#818 a T1)"
    else
        echo "  PROBE BROKEN: regen refusal rc=$_reg_rc baseline-kept=$(cmp -s "$T1M/tests/unit/render-ratchet-baseline.txt" "$T1M/baseline-orig.txt" && echo y || echo n) out='$(printf '%s' "$_reg_out" | tail -2)' (#818 a T1)" >>"$TMP_PROBE"
    fi
    chmod 644 "$T1M/files/x/mirror2.sh"
fi

# Mode preservation (#1012 g): the regen tmp file inherits the runner's
# umask -- on a restrictive host the replaced baseline came out 600 and
# a maintainer of another account lost read access. The fix restores
# the pre-regen mode; the probe forces umask 077 so the discrimination
# is deterministic on any host.
chmod 664 "$T1M/files/x/mirror2.sh"
chmod 664 "$T1M/tests/unit/render-ratchet-baseline.txt"
(cd "$T1M" && umask 077 && sh tests/unit/test-render-ratchet.sh --regen >/dev/null 2>&1)
if cmp -s "$T1M/tests/unit/render-ratchet-baseline.txt" "$T1M/baseline-orig.txt"; then
    echo "  PROBE BROKEN: regen did not change the mirrored baseline -- the mode assert would green vacuously (#1012 h AH6)" >>"$TMP_PROBE"
fi
_m=$(stat -c %a "$T1M/tests/unit/render-ratchet-baseline.txt" 2>/dev/null)
if [ "$_m" = "664" ]; then
    echo "  probe ok: --regen preserves the baseline's group-writable mode under umask 077 (#1012 g)"
else
    echo "  PROBE BROKEN: regen baseline mode=$_m want 664 (#1012 g)" >>"$TMP_PROBE"
fi
# Restore the mirrored baseline: this probe's successful regen
# legitimately replaced it -- the empty-scope probe below compares it
# against baseline-orig and must see the original.
cp "$T1M/baseline-orig.txt" "$T1M/tests/unit/render-ratchet-baseline.txt"
chmod 664 "$T1M/tests/unit/render-ratchet-baseline.txt"
# the empty-scope refusal (any uid): no files/ tree at all -> the regen
# must refuse loud instead of wiping the baseline to zero rows.
rm -rf "${T1M:?}/files"
_reg_rc=0
_reg_out=$(cd "$T1M" && sh tests/unit/test-render-ratchet.sh --regen 2>&1) || _reg_rc=$?
if [ "$_reg_rc" -eq 1 ] &&
    printf '%s' "$_reg_out" | grep -qF 'measured no files' &&
    cmp -s "$T1M/tests/unit/render-ratchet-baseline.txt" "$T1M/baseline-orig.txt"; then
    echo "  probe ok: --regen refuses an empty scope, baseline untouched (#818 a T1)"
else
    echo "  PROBE BROKEN: empty-scope refusal rc=$_reg_rc out='$(printf '%s' "$_reg_out" | tail -2)' (#818 a T1)" >>"$TMP_PROBE"
fi
rm -rf "${T1M:?}"

# The growth-check red path, in a minimal mirror (issue #1098
# acceptance a + b): a seeded baseline (one echo row in seed.sh), a
# planted raw echo row in grow.sh -> the run reds naming file and
# count; converting the planted row to the printf clean form -> green
# with the baseline byte-identical (cmp, non-vacuous both directions).
# The mirror run sets RR_SKIP_GROWTH_LEG=1: this leg runs the suite
# PLAIN (the T1M legs above run --regen, which exits before them), so
# an unguarded mirror would recurse into itself -- the env seam is the
# depth bound, and it carries a non-empty value (the :- consumption
# rule).
if [ -z "${RR_SKIP_GROWTH_LEG:-}" ]; then
    T1G="$(work_new)" || {
        echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
        exit 1
    }
    mkdir -p "$T1G/tests/unit/lib" "$T1G/files/x"
    cp "$_t1_dir/test-render-ratchet.sh" "$T1G/tests/unit/"
    cp "$_t1_dir/lib/harness.sh" "$T1G/tests/unit/lib/"
    cp "$_t1_dir/lib/render_census.py" "$T1G/tests/unit/lib/"
    printf 'echo "seed row $SEED"\n' >"$T1G/files/x/seed.sh"
    printf 'echo "planted raw row $GROW"\n' >"$T1G/files/x/grow.sh"
    printf '# comment-only register stub -- the mirror carries no exemptions\n' \
        >"$T1G/tests/unit/render-ratchet-exemptions.txt"
    printf 'files/x/seed.sh 1 0\n' >"$T1G/tests/unit/render-ratchet-baseline.txt"
    chmod 664 "$T1G/tests/unit/render-ratchet-baseline.txt"
    cp "$T1G/tests/unit/render-ratchet-baseline.txt" "$T1G/baseline-snap.txt"
    _g_rc=0
    _g_out=$(cd "$T1G" && RR_SKIP_GROWTH_LEG=1 sh tests/unit/test-render-ratchet.sh 2>&1) || _g_rc=$?
    if [ "$_g_rc" -eq 1 ] &&
        printf '%s' "$_g_out" | grep -qF '1 new raw echo row(s)' &&
        printf '%s' "$_g_out" | grep -qF 'not in the baseline' &&
        printf '%s' "$_g_out" | grep -qF 'convert the row'; then
        echo "  probe ok: a planted raw echo row reds naming file, count and recipe (#1098 a)"
    else
        echo "  PROBE BROKEN: growth-row wording rc=$_g_rc tail='$(printf '%s' "$_g_out" | tail -8 | tr '\n' '|')' (#1098 a)" >>"$TMP_PROBE"
    fi
    # acceptance (b): the SAME tree with the row converted to the clean
    # form passes with the baseline byte-identical -- the fix channel
    # and the exception channel are disjoint by construction.
    cat >"$T1G/files/x/grow.sh" <<'EOF'
printf '%s\n' "planted raw row $GROW"
EOF
    _g2_rc=0
    _g2_out=$(cd "$T1G" && RR_SKIP_GROWTH_LEG=1 sh tests/unit/test-render-ratchet.sh 2>&1) || _g2_rc=$?
    if [ "$_g2_rc" -eq 0 ] &&
        cmp -s "$T1G/tests/unit/render-ratchet-baseline.txt" "$T1G/baseline-snap.txt"; then
        echo "  probe ok: the printf clean form goes green with the baseline untouched (#1098 b)"
    else
        echo "  PROBE BROKEN: convert-green rc=$_g2_rc baseline-kept=$(cmp -s "$T1G/tests/unit/render-ratchet-baseline.txt" "$T1G/baseline-snap.txt" && echo y || echo n) tail='$(printf '%s' "$_g2_out" | tail -6 | tr '\n' '|')' (#1098 b)" >>"$TMP_PROBE"
    fi
    rm -rf "${T1G:?}"
    # Round a C1 (pr-01293): a spaced filename word-splits the census
    # row -- the suite must FAIL loud on the malformed row, never
    # silently skip the file (the pre-fix suite greened rc 0 over this
    # exact tree shape, probed in the round's verification).
    T1C="$(work_new)" || {
        echo "render ratchet: FAILED (scratch creation failed, TMPDIR=${TMPDIR:-unset})" >&2
        exit 1
    }
    mkdir -p "$T1C/tests/unit/lib" "$T1C/files/x"
    cp "$_t1_dir/test-render-ratchet.sh" "$T1C/tests/unit/"
    cp "$_t1_dir/lib/harness.sh" "$T1C/tests/unit/lib/"
    cp "$_t1_dir/lib/render_census.py" "$T1C/tests/unit/lib/"
    printf '# comment-only register stub -- the mirror carries no exemptions\n' \
        >"$T1C/tests/unit/render-ratchet-exemptions.txt"
    printf 'files/x/seed.sh 1 0\n' >"$T1C/tests/unit/render-ratchet-baseline.txt"
    chmod 664 "$T1C/tests/unit/render-ratchet-baseline.txt"
    printf 'echo "seed row $SEED"\n' >"$T1C/files/x/seed.sh"
    printf 'echo "raw row $R1"\necho "raw row $R2"\n' >"$T1C/files/x/seed.sh copy.sh"
    _c1_rc=0
    _c1_out=$(cd "$T1C" && RR_SKIP_GROWTH_LEG=1 sh tests/unit/test-render-ratchet.sh 2>&1) || _c1_rc=$?
    if [ "$_c1_rc" -eq 1 ] &&
        printf '%s' "$_c1_out" | grep -qF 'malformed census row'; then
        echo "  probe ok: a spaced scope file FAILs loud as a malformed census row (#1293 a C1)"
    else
        echo "  PROBE BROKEN: malformed-row rc=$_c1_rc tail='$(printf '%s' "$_c1_out" | tail -6 | tr '\n' '|')' (#1293 a C1)" >>"$TMP_PROBE"
    fi
    rm -rf "${T1C:?}"
fi

# Current state: "path echo printf-fmt" for every scope file with a
# nonzero count. Paths in this repo contain no spaces. The census dies
# loud on an unreadable scope file (name on stderr, rc 1) -- the walk
# aborts instead of greening over a file that stopped being measured.
_cur_rc=0
census "$REPO_ROOT" >"$TMP_CUR" || _cur_rc=$?
if [ "$_cur_rc" -ne 0 ]; then
    echo "render ratchet: FAILED (a scope file was unreadable -- named on stderr above)"
    exit 1
fi

rc=0

# 1. growth check: every current entry must exist in the baseline and
#    not exceed either count. Round a C1 (pr-01293): a census row whose
#    count fields are not integers -- a filename with spaces
#    word-splits the row -- must FAIL loud: dash errors the [ -gt ]
#    comparison rc 2 (falsy) and the pre-fix row silently passed both
#    the growth and the hint arms.
hints=""
while read -r path cur_e cur_p; do
    _bad_row=""
    case "$cur_e" in '' | *[!0-9]*) _bad_row=1 ;; esac
    case "$cur_p" in '' | *[!0-9]*) _bad_row=1 ;; esac
    if [ -n "$_bad_row" ]; then
        echo "FAIL $path: malformed census row (count fields '$cur_e'/'$cur_p' -- a spaced filename or a broken walk)"
        rc=1
        continue
    fi
    base_row="$(awk -v p="$path" '$1 == p { print $2, $3 }' "$BASELINE")"
    if [ -z "$base_row" ]; then
        echo "FAIL $path: $cur_e new raw echo row(s), $cur_p new printf-format row(s) (not in the baseline)"
        echo "    fix: convert the row (twin / printf-with-args / placeholder), or regen with a"
        echo "        register entry naming the reason"
        rc=1
    else
        base_e="${base_row%% *}"
        base_p="${base_row##* }"
        # Round a S4 (pr-01293): the baseline side of the same parse
        # class -- a hand-mangled count field errors the numeric arms
        # rc 2 and silently passes.
        _bad_base=""
        case "$base_e" in '' | *[!0-9]*) _bad_base=1 ;; esac
        case "$base_p" in '' | *[!0-9]*) _bad_base=1 ;; esac
        if [ -n "$_bad_base" ]; then
            echo "FAIL $path: malformed baseline row (count fields '$base_e'/'$base_p' -- regenerate)"
            rc=1
            continue
        fi
        if [ "$cur_e" -gt "$base_e" ] || [ "$cur_p" -gt "$base_p" ]; then
            echo "FAIL $path: raw render rows grew (echo $cur_e > baseline $base_e, printf-fmt $cur_p > baseline $base_p)"
            rc=1
        elif [ "$cur_e" -lt "$base_e" ] || [ "$cur_p" -lt "$base_p" ]; then
            hints="$hints $path"
        fi
    fi
done <"$TMP_CUR"

# 2. stale-baseline check: entries whose file vanished or got clean must
#    be regenerated (a stale baseline hides growth behind wrong counts).
while read -r b_path b_e b_p; do
    if ! awk -v p="$b_path" '$1 == p { found = 1 } END { exit !found }' "$TMP_CUR"; then
        echo "FAIL $b_path: stale baseline entry (file gone or now clean) -- regenerate"
        rc=1
    fi
done <"$BASELINE"

# 3. the exemption register: every named row still matches exactly one
#    live line (drift reds with the entry's path and anchor).
_reg_rc=0
register_scan "$REGISTER" "$REPO_ROOT" || _reg_rc=$?
if [ "$_reg_rc" -ne 0 ]; then
    rc=1
fi

_nfiles=$(wc -l <"$TMP_CUR" | tr -d ' ')
_e_rows=$(awk '{ n += $2 } END { print n + 0 }' "$TMP_CUR")
_p_rows=$(awk '{ n += $3 } END { print n + 0 }' "$TMP_CUR")
_r_entries=$(grep -c '^[^#]' "$REGISTER" || true)

if [ -s "$TMP_PROBE" ]; then
    echo "render ratchet: FAILED"
    cat "$TMP_PROBE"
    exit 1
fi
if [ "$rc" -ne 0 ]; then
    echo "render ratchet: FAILED"
    echo "  fix the rows above, or (deliberate exception, review the diff):"
    echo "    sh tests/unit/test-render-ratchet.sh --regen"
    echo "  (a growth regen names the new rows in a register entry with the reason)"
    exit 1
fi

echo "render ratchet: OK ($_nfiles files, $_e_rows echo rows + $_p_rows printf-format rows at baseline; register: $_r_entries entries verified)"
[ -z "$hints" ] || echo "  can tighten the baseline (counts shrank):$hints"
exit 0
