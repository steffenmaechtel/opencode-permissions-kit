#!/bin/sh
# Unit tests for CI workflow consistency (issue #123):
#   1. exec bits live in the GIT INDEX, not in workflow chmod lists:
#      100755 <=> executed by path, 100644 <=> sourced lib / interpreter
#      call / data. actions/checkout preserves tracked modes, so CI needs
#      no chmod at all — the chmod lists this file used to enforce
#      compensated index drift and masked it at the same time (a 100644
#      file with a chmod entry looked healthy while every fresh checkout
#      without that workaround was broken).
#   2. no workflow carries chmod lines anymore (regression guard)
#   3. every unit suite on disk runs in exactly one unit-suites matrix
#      arm or gate step of test-unit.yml (0.0.39a D20; matrix form
#      since #1269; the matrix value list and the case arms are pinned
#      to the same label set)
#   4. tsx syntax gate wiring (issue #114)
#   5. opencode 2.x pin jobs (issue #80)
#   6. YAML structure guards (one env block per step; run: block literals)
#   7. e2e path-filter = e2e inputs
#   8. pages re-run hygiene (issue #388)
#   9. e2e strict lever wiring (issue #480 F3)
# Run: sh tests/unit/test-workflows.sh
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
WF_TEST="$REPO/.github/workflows/test-unit.yml"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$REPO/tests/unit/lib/harness.sh"
WF_E2E="$REPO/.github/workflows/test-e2e.yml"
WF_DDEV_E2E="$REPO/.github/workflows/test-e2e-ddev.yml"
WF_ADVISORY="$REPO/.github/workflows/advisory-watch.yml"
WF_PAGES="$REPO/.github/workflows/pages.yml"

# Loud scratch guards (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new_file must abort instead of degenerating writes onto
# root-level literal paths.
TMP_REQ="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_755="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_ARMS="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_DISK="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# --- 1. exec bits in the git index ---------------------------------------------

# The must-be-755 set: everything CI, make targets, or the kit invoke by
# path (shebang entry points). Derived from disk globs so the growth
# axes — new unit tests, new bin/ commands, new scripts/ helpers — are
# enforced automatically. The git-heal/ axis (#671): heal-index-head
# runs via the sudoers grant, the hooks/ bodies run through the
# developer's core.hooksPath — both executed by path, never sourced.
# Everything else (sourced sh/ libs, py/ called
# via python3, umask.sh via profile.d, ux demos and e2e fixtures run
# via `sh`, data templates) must stay 100644 — enforced by the inverse
# check below: a tracked file may only be 100755 if it is in this set.
collect_required_755() {
    for f in "$REPO"/tests/unit/test-*.sh \
        "$REPO"/tests/check-host.sh \
        "$REPO"/tests/tsx-syntax-gate.sh \
        "$REPO"/tests/e2e/run.sh \
        "$REPO"/tests/e2e/run-docker-rootless.sh \
        "$REPO"/tests/e2e/run-ddev.sh \
        "$REPO"/scripts/*.sh \
        "$REPO"/files/install.sh \
        "$REPO"/files/opencode-permissions-kit-lib/bin/* \
        "$REPO"/files/opencode-permissions-kit-lib/git-heal/heal-index-head \
        "$REPO"/files/opencode-permissions-kit-lib/git-heal/hooks/* \
        "$REPO"/files/opencode-permissions-kit-lib/management/*.sh; do
        [ -f "$f" ] || continue
        printf '%s\n' "${f#"$REPO"/}"
    done | sort -u
}
collect_required_755 >"$TMP_REQ"

_missing=""
while IFS= read -r rel; do
    mode="$(git -C "$REPO" ls-files -s -- "./$rel" | awk '{print $1}')"
    if [ -z "$mode" ]; then
        _missing="$_missing $rel(not-tracked)"
    elif [ "$mode" != "100755" ]; then
        _missing="$_missing $rel($mode)"
    fi
done <"$TMP_REQ"
if [ -z "$_missing" ]; then
    pass "every executed-by-path file is 100755 in the git index"
else
    fail "exec-bit drift (git update-index --chmod=+x needed):$_missing"
fi

# Inverse: no tracked file may be 100755 unless it is executed by path.
git -C "$REPO" ls-files -s | awk '$1 == "100755" { print $4 }' | sort -u >"$TMP_755"
_stray="$(comm -13 "$TMP_REQ" "$TMP_755")"
if [ -z "$_stray" ]; then
    pass "no sourced/data file carries the exec bit (755 <=> executed by path)"
else
    fail "100755 on non-executable file(s) — flip with git update-index --chmod=-x:"
    echo "$_stray" | sed 's/^/         /'
fi

# --- 2. workflows carry no chmod lines ------------------------------------------

_chmodhits=""
for _wf in "$WF_TEST" "$WF_E2E" "$WF_DDEV_E2E" "$WF_ADVISORY"; do
    _hit="$(grep -n 'chmod' "$_wf")"
    [ -n "$_hit" ] && _chmodhits="$_chmodhits
${_wf##*/}: $_hit"
done
if [ -z "$_chmodhits" ]; then
    pass "no workflow chmods anything (exec bits come from the git index)"
else
    fail "workflow chmod lines — bits belong in the git index (issue #123):$_chmodhits"
fi

# --- 3. every unit suite on disk is actually RUN (0.0.39a D20) -------------------

# test-update-flags.sh and test-release.sh once sat on a chmod line with
# no run: step — invisible to every check. Since #1269 the CI shape is
# the unit-suites matrix: the suites run as bare whole-line paths inside
# the case arms of one `run: |` block, plus whole-line single-suite
# `run:` invocations in the gate job (test-format-gate.sh runs there —
# the one suite that executes the shfmt binary). matrix_suite_lines
# extracts exactly those lines — comment-stripped first (#481 F5: a
# #-disabled arm line must not count as coverage), whole-line only, so
# prose mentions and argument-position paths never count (the 0.0.42e C2
# class; the fake-workflow pin below holds it). The checks below pin
# BOTH directions plus the one-place invariant: a suite missing from
# the arms never runs in CI, an arm path with no suite on disk (a typo)
# runs nothing and starves its group, and a suite in two places doubles
# its CI load while unbalancing the legs.
matrix_suite_lines() {
    # $1 = workflow file; the arm + gate-step suite paths on stdout,
    # sorted (both forms whole-line: case-arm lines and single-suite
    # run: commands -- argument-position and chained forms match
    # neither).
    live_src "$1" |
        sed -n -e 's/^[[:space:]]*\(\.\/tests\/unit\/test-[A-Za-z0-9_.-]*\.sh\)[[:space:]]*$/\1/p' \
            -e 's/^[[:space:]]*run:[[:space:]]*\(\.\/tests\/unit\/test-[A-Za-z0-9_.-]*\.sh\)$/\1/p' |
        sort
}

matrix_suite_lines "$WF_TEST" >"$TMP_ARMS"
for _t in "$REPO"/tests/unit/test-*.sh; do
    printf './%s\n' "${_t#"$REPO"/}"
done | sort >"$TMP_DISK"
_orphans="$(comm -23 "$TMP_DISK" "$TMP_ARMS")"
_typos="$(comm -13 "$TMP_DISK" "$TMP_ARMS")"
_dups="$(uniq -d <"$TMP_ARMS")"
if [ -z "$_orphans" ] && [ -z "$_typos" ] && [ -z "$_dups" ]; then
    pass "test-unit.yml: every unit suite on disk runs in exactly one arm or gate step"
else
    fail "test-unit.yml: matrix arm coverage broken (0.0.39a D20 / #1269):"
    [ -n "$_orphans" ] && printf '         no arm: %s\n' "$(printf '%s ' $_orphans)"
    [ -n "$_typos" ] && printf '         no suite on disk: %s\n' "$(printf '%s ' $_typos)"
    [ -n "$_dups" ] && printf '         duplicated across arms: %s\n' "$(printf '%s ' $_dups)"
fi

# Parity pin (#1271 a A1): the matrix VALUE list and the case arm
# LABELS must carry the same set, both directions -- the coverage
# checks above read the file's arm lines and cannot see the value
# list: an arm without a matrix entry never runs (its suites count as
# covered, the D20 silent-skip class), and a matrix value without an
# arm greens an empty leg (the runtime default arm catches that one
# late; this pin reds both at review time). The workflow's growth
# comment invites g9, g10... -- a list/arm label mismatch must redden
# HERE; a NEW arm added to both list and case before any suite moves
# in stays green (a wasted empty leg, not a silent skip -- carry the
# first suite line in with the arm, #1271 b C2).
matrix_group_values() {
    # $1 = workflow file; the matrix group values on stdout, sorted.
    live_src "$1" | sed -n 's/^[[:space:]]*group: \[\(.*\)\][[:space:]]*$/\1/p' |
        tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -v '^$' | sort
}
matrix_arm_labels() {
    # $1 = workflow file; the case arm labels on stdout, sorted.
    live_src "$1" | sed -n 's/^[[:space:]]*\(g[0-9][0-9]*\))[[:space:]]*$/\1/p' | sort
}
TMP_VALS="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_LBL="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
matrix_group_values "$WF_TEST" >"$TMP_VALS"
matrix_arm_labels "$WF_TEST" >"$TMP_LBL"
_novalue="$(comm -23 "$TMP_VALS" "$TMP_LBL")"
_nolabel="$(comm -13 "$TMP_VALS" "$TMP_LBL")"
_lbldups="$(uniq -d <"$TMP_LBL")"
if [ -z "$_novalue" ] && [ -z "$_nolabel" ] && [ -z "$_lbldups" ] && [ -s "$TMP_VALS" ]; then
    pass "test-unit.yml: matrix values and case arm labels carry the same set (#1271 a A1)"
else
    fail "test-unit.yml: matrix/arm label parity broken (#1271 a A1):"
    [ -n "$_novalue" ] && printf '         value without arm: %s\n' "$(printf '%s ' $_novalue)"
    [ -n "$_nolabel" ] && printf '         arm without value: %s\n' "$(printf '%s ' $_nolabel)"
    [ -n "$_lbldups" ] && printf '         duplicated arm label: %s\n' "$(printf '%s ' $_lbldups)"
    [ ! -s "$TMP_VALS" ] && printf '         matrix group list not found (shape drift)\n'
fi

# Makefile test: chain parity (review #398 a F8): the CI side is pinned
# above; this is the LOCAL make-test side -- a suite wired into the
# workflow but missing from the test: chain runs in CI yet never under a
# developer's `make test`. Resolves through recipes, not names: the pin
# maps each suite file to the Makefile target whose recipe executes it
# (the 2026-11 rename closed the one alias: test-parser ->
# test-jsonc-parser, #663 T7) and checks that
# target's chain membership. The chain is wrapped one prerequisite per
# line since issue #464 -- the awk span reads the whole continuation
# block (head line + space-indented continuations, up to the first
# recipe line), never assuming a single physical line.
_chain="$(test_chain "$REPO/Makefile")"
_orphans=""
for _t in "$REPO"/tests/unit/test-*.sh; do
    _base="$(basename "$_t")"
    _tgts="$(awk -v f="./tests/unit/$_base" '
        /^[A-Za-z0-9_.-]+:/ { _n = $1; sub(":", "", _n) }
        index($0, f) { print _n }
    ' "$REPO/Makefile" | sort -u)"
    _hit=0
    for _g in $_tgts; do
        printf '%s\n' "$_chain" | grep -qxF "$_g" && _hit=1
    done
    [ "$_hit" -eq 1 ] || _orphans="$_orphans $_base"
done
if [ -z "$_orphans" ]; then
    pass "make test chain: every unit suite runs under make test (recipes resolved)"
else
    fail "make test chain: suite(s) no chain target executes:$_orphans"
fi

# Chain layout pin (issue #464): the wrapped prerequisite form is a RULE --
# .PHONY and test: carry exactly ONE name per physical line. The pin
# rejects TAB-started block lines (a TAB line is recipe syntax, not a
# continuation) and wrong name counts; it does NOT measure indent width
# beyond that, and column 0 by itself is not the loud-failure trigger:
# col-0 continuation lines that still carry their backslash join the
# chain for real make AND for the chain reader alike, so nothing fails
# anywhere. The loud orphan direction comes from a DROPPED BACKSLASH --
# the reader terminates at that line and later names fail membership.
# One-per-line keeps every suite addition a one-line diff
# and the chain reviewable at a glance; the 975-char single-line test:
# chain this replaced was neither. The pin fails when a block line carries
# the wrong count (head: target token + exactly one name; continuation:
# exactly one name), starts with a TAB, or when a block regresses to an
# unwrapped single line.
_layout_bad="$(awk '
    /^\.PHONY:/ || /^test:/ { _in = 1 }
    _in {
        _n = NF
        if ($0 ~ /\\$/) _n--
        _want = 1
        if ($0 ~ /^\.PHONY:/ || $0 ~ /^test:/) _want = 2
        _bad = 0
        if (substr($0, 1, 1) == "\t") _bad = 1
        if (_n != _want) _bad = 1
        if (_bad) print NR ":" $0
        if ($0 !~ /\\$/) _in = 0
    }
' "$REPO/Makefile")"
if [ -z "$_layout_bad" ]; then
    pass "Makefile chain layout: .PHONY and test: keep one prerequisite per line"
else
    fail "Makefile chain layout: unwrapped or multi-name lines:$_layout_bad"
fi

# --- make help <-> .PHONY parity (#476 rot class, pinned per #485 F27) ------
# PR #477 made `make help` echo every .PHONY target but shipped no pin:
# the #476 rot class (targets without a help line, 20 at the time) can
# silently reopen, and `help` itself was absent from its own list.
# Derivation-based, no hand-maintained list: the .PHONY block feeds the
# expected set, the LIVE `make help` output the actual set. Both
# directions compared -- a .PHONY target without a help line AND a help
# line naming a non-.PHONY target redden.
_phony_list() {
    awk '
        /^\.PHONY:/ {
            _in = 1; _cont = ($0 ~ /\\$/)
            sub(/^\.PHONY:[ \t]*/, ""); sub(/\\$/, "")
            gsub(/^[ \t]+|[ \t]+$/, "")
            if (length($0)) print
            if (!_cont) _in = 0
            next
        }
        _in && /^\t/ { _in = 0 }
        _in {
            _cont = ($0 ~ /\\$/)
            sub(/\\$/, "")
            gsub(/^[ \t]+|[ \t]+$/, "")
            if (length($0)) print
            if (!_cont) _in = 0
        }
    ' "$1"
}
TMP_PHONY="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_HELP="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
_phony_list "$REPO/Makefile" | sort >"$TMP_PHONY"
make -C "$REPO" --no-print-directory help 2>/dev/null |
    sed -n 's/^  make \([A-Za-z0-9._-]*\).*/\1/p' | sort -u >"$TMP_HELP"
_help_missing="$(comm -23 "$TMP_PHONY" "$TMP_HELP")"
_help_extra="$(comm -13 "$TMP_PHONY" "$TMP_HELP")"
if [ -z "$_help_missing" ] && [ -z "$_help_extra" ]; then
    pass "make help lists exactly the .PHONY targets, both directions (#485 F27)"
else
    fail "make help <-> .PHONY drift (#485 F27):"
    [ -n "$_help_missing" ] && printf '         no help line: %s\n' "$(printf '%s ' $_help_missing)"
    [ -n "$_help_extra" ] && printf '         help for non-.PHONY: %s\n' "$(printf '%s ' $_help_extra)"
fi

# --- check-py scope is disk-derived (#485 F29) -------------------------------
# check-py's py-file list used to be hand-maintained (2 entries) and
# pinned by nothing -- the rot class the shell gate's disk derivation
# killed ("had silently dropped seven shipped scripts"). The scope is
# derived from disk now; these pins hold the derivation shape, the
# vacuous-pass guard (`python3 -m py_compile` with zero operands exits
# 0) and -- behaviorally -- that the derivation actually resolves to
# every shipped py script (make -n prints the expanded recipe).
check_live "Makefile: check-py scope derived from disk (find over py/, #485 F29)" "$REPO/Makefile" \
    -qF "CHECK_PY_FILES = \$(shell find files/opencode-permissions-kit-lib/py -type f -name '*.py' | sort)"
check_live "Makefile: check-py runs py_compile over the derived list (#485 F29)" "$REPO/Makefile" \
    -qF 'python3 -m py_compile $(CHECK_PY_FILES)'
check_live "Makefile: check-py fails loud on an empty derivation (#485 F29)" "$REPO/Makefile" \
    -qF 'test -n "$(CHECK_PY_FILES)"'
_cpy_recipe="$(make -C "$REPO" --no-print-directory -n check-py 2>/dev/null || true)"
_cpy_missing=""
for _cpy_f in "$REPO"/files/opencode-permissions-kit-lib/py/*.py; do
    printf '%s\n' "$_cpy_recipe" | grep -qF -- "${_cpy_f#"$REPO"/}" ||
        _cpy_missing="$_cpy_missing $(basename "$_cpy_f")"
done
if [ -z "$_cpy_missing" ] && [ -n "$_cpy_recipe" ]; then
    pass "check-py: the derived scope resolves to every shipped py script (make -n, #485 F29)"
else
    fail "check-py: derived scope misses:$_cpy_missing (recipe empty: $([ -z "$_cpy_recipe" ] && echo yes))"
fi

# Behavioral pin of the extraction rule itself (0.0.42e C2 for the
# matrix form): a #-disabled arm line, a prose mention, and an
# argument-position path must NOT count as coverage; a real arm line
# must (and nothing else may).
_FAKEWF="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
TMP_FAKE="$(work_new_file)" || {
    echo "workflows tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
printf '%s\n' \
    '      - name: gate step' \
    '        run: ./tests/unit/test-gate-ok.sh' \
    '      - name: gate step with args (must not count)' \
    '        run: ./tests/unit/test-arg-run.sh ./tests/unit/test-arg-other.sh' \
    '      - name: Run suite group' \
    '        run: |' \
    '          set -e' \
    '          case "g1" in' \
    '            g1)' \
    '              ./tests/unit/test-a.sh' \
    '              # ./tests/unit/test-commented-out.sh' \
    '              echo ./tests/unit/test-prose-mention.sh' \
    '              ./tests/unit/test-arg.sh ./tests/unit/test-other-arg.sh' \
    '              ;;' \
    '          esac' >"$_FAKEWF"
matrix_suite_lines "$_FAKEWF" >"$TMP_FAKE"
if grep -qxF './tests/unit/test-a.sh' "$TMP_FAKE" &&
    grep -qxF './tests/unit/test-gate-ok.sh' "$TMP_FAKE" &&
    [ "$(wc -l <"$TMP_FAKE")" -eq 2 ]; then
    pass "matrix extraction: only live whole-line arm and gate paths count (#481 F5 + C2)"
else
    fail "matrix extraction: commented/prose/argument lines counted as coverage"
fi
rm -f "$_FAKEWF" "$TMP_FAKE"

# --- 4. tsx syntax gate wiring (issue #114) --------------------------------------

# The parse-only gate for the shipped tui/*.tsx assets lives in
# tests/tsx-syntax-gate.sh and runs ONLY in test-unit.yml (CI-only:
# node is not a contributor-host requirement). Silent removal would
# reopen the gap the gate closes (tsx syntax errors shipping green);
# these checks trip on it: run step present, the gate covers the whole
# tui tsx glob instead of a hand-maintained file list, installs via
# npm ci from the committed lockfile (integrity-verified — an
# `npm install` regression would drop that), and the pin/lockfile
# pair in tests/fixtures/tsx-gate/ is exact and in sync (no dist-tags
# or ranges; lockfile version == package.json version).
GATE_SCRIPT="$REPO/tests/tsx-syntax-gate.sh"
GATE_FIXTURE="$REPO/tests/fixtures/tsx-gate"
if [ ! -f "$GATE_SCRIPT" ]; then
    fail "tests/tsx-syntax-gate.sh missing (issue #114 gate)"
else
    _gmissing=""
    # Comment-stripped legs (#481 F5 sweep — same class as the lane
    # pins): a commented-out run step or gate line must not satisfy
    # the wiring pin.
    live_src "$WF_TEST" | grep -qF 'sh tests/tsx-syntax-gate.sh' ||
        _gmissing="$_gmissing no-run-step"
    live_src "$GATE_SCRIPT" | grep -qF 'tui/*.tsx' ||
        _gmissing="$_gmissing no-tsx-glob"
    # Invocation signature (not prose): ci-ness AND the install-scripts
    # hardening in one literal — and comment-stripped, so a header
    # comment quoting "npm ci" (or a commented-out call) satisfies
    # neither.
    live_src "$GATE_SCRIPT" | grep -qF 'npm ci --ignore-scripts' ||
        _gmissing="$_gmissing no-npm-ci"
    # Lockfile (lockfileVersion 3): the typescript block is the only
    # place a "version" key follows the "node_modules/typescript" key
    # inside one object; the range stops at its closing brace.
    _lock="$(sed -n '/"node_modules\/typescript": {/,/^    }/s/.*"version": "\(.*\)".*/\1/p' \
        "$GATE_FIXTURE/package-lock.json" 2>/dev/null | head -1)"
    _integ="$(sed -n '/"node_modules\/typescript": {/,/^    }/s/.*"integrity": "\(.*\)".*/\1/p' \
        "$GATE_FIXTURE/package-lock.json" 2>/dev/null | head -1)"
    _pin="$(sed -n 's/.*"typescript": "\([0-9][0-9.]*\)".*/\1/p' \
        "$GATE_FIXTURE/package.json" 2>/dev/null | head -1)"
    if [ -z "$_pin" ]; then
        _gmissing="$_gmissing package.json-pin-not-exact"
    elif [ -z "$_lock" ]; then
        _gmissing="$_gmissing lockfile-version-not-found"
    elif [ "$_pin" != "$_lock" ]; then
        _gmissing="$_gmissing pin-lockfile-desync($_pin/$_lock)"
    elif [ -z "$_integ" ]; then
        _gmissing="$_gmissing lockfile-integrity-missing"
    fi
    if [ -z "$_gmissing" ]; then
        pass "test-unit.yml: tsx syntax gate wired (run + npm ci lock + exact pin + glob)"
    else
        fail "test-unit.yml: tsx gate wiring incomplete:$_gmissing"
    fi
fi

# --- 5. e2e version lanes (issues #80 + #197) ----------------------------------
#
# Since the 2026-10 flip (issue #197) the 2x lanes run the CURRENT
# opencode 2.x from the npm dist-tag latest (2.x ships no GitHub
# release assets), and the -1x twins keep 1.x an explicit lane —
# statically pinned since the 2026-12-03 upstream flip, when
# releases/latest resolved 2.4.4 and the runtime resolution's anchored
# 1.* guard fired as designed. Job names
# are major-explicit (lane-naming wave 2026-10-23): no bare default
# name survives, and the core suite's git dimension is a pair of
# explicit jobs (e2e-2x-git-distro / e2e-2x-git-latest) instead of a
# matrix. Both resolutions are anchored-validated against their lane's
# major and fail the job loudly on a mismatch (the upstream flip
# signals); the 1x pin reaches the runner as an env value, never
# interpolated into a run: shell. Silent removal, a re-swap of the
# lanes, or one lane drifting onto the wrong registry trips these
# checks. File-level greps cannot tell WHICH job carries which
# resolution — the checks run against the per-job block instead.

job_block() { # $1 = workflow file, $2 = job id -> the job's lines on stdout
    # Comment-stripped at capture (#481 F5): the awk span passes comment
    # lines through verbatim, so a `#`-disabled step env or cache key
    # must not satisfy a lane pin. The strip substitutes empty lines --
    # line bookkeeping stays true (conventions.md "Source-counting
    # pins", the block-strip sanction).
    awk -v hdr="  $2:" '
        index($0, hdr) == 1 { p = 1; next }
        p && /^  [A-Za-z0-9_-]+:/ { exit }
        p { print }
    ' "$1" | sed 's/^[[:space:]]*#.*$//'
}

check_job_lane() { # wf label job ere-pattern...
    _wf="$1"
    _label="$2"
    _job="$3"
    shift 3
    _blk="$(job_block "$_wf" "$_job")"
    if [ -z "$_blk" ]; then
        fail "$_label (job '$_job' not found)"
        return
    fi
    _missing=""
    for _pat in "$@"; do
        printf '%s\n' "$_blk" | grep -qE -- "$_pat" || _missing="$_missing [$_pat]"
    done
    if [ -z "$_missing" ]; then
        pass "$_label"
    else
        fail "$_label:$_missing"
    fi
}

# 2x lanes: npm dist-tag latest, anchored 2.x guard, the former
# 2x-lane cache keys (adopted byte-identical with the flip so the warm
# caches carried over), and the resolved version threaded into the Run
# env (#997 B4): without the env line lib.sh re-resolved npm latest on
# its own — an npm publish landing inside the cron window tested ver-B
# while the cache key — and, on the ddev lane, its Summary — named
# ver-A. The step resolution
# exists for the cache key, the flip signal, and the run's version pin.
for _job in e2e-2x-git-distro e2e-2x-git-latest e2e-rootless-2x; do
    check_job_lane "$WF_E2E" "test-e2e.yml: '$_job' resolves npm 2.x (guard + key + env pin)" "$_job" \
        'registry\.npmjs\.org/@opencode/cli-linux-x64/latest' \
        '\^2\\\.\[0' \
        '::error::npm dist-tag latest' \
        'key: opencode-e2e-2x-' \
        'E2E_OC_VERSION: \$\{\{ steps\.version2x\.outputs\.OC2_VERSION \}\}'
done
check_job_lane "$WF_DDEV_E2E" "test-e2e-ddev.yml: 'e2e-ddev-2x' resolves npm 2.x (guard + key + env pin)" e2e-ddev-2x \
    'registry\.npmjs\.org/@opencode/cli-linux-x64/latest' \
    '\^2\\\.\[0' \
    '::error::npm dist-tag latest' \
    'key: opencode-e2e-2x-npm' \
    'OPK_GH_TOKEN: \$\{\{ github\.token \}\}' \
    'E2E_OC_VERSION: \$\{\{ steps\.version2x\.outputs\.OC2_VERSION \}\}'
# The run-env pin must reach the RUN steps, not only the Summary
# renderers (#997 B4: the ddev lane's Summary carried the pin since the
# flip while its Run step did not — the suite tested an independently
# re-resolved version). Live-source counts of the version2x-threaded
# lines: 3 run + 0 summary in test-e2e.yml (its 2x lanes carry no
# Summary step), 1 run + 1 summary in the ddev twin.
_n2xrun_e2e=$(live_src "$WF_E2E" | grep -c 'E2E_OC_VERSION: ${{ steps.version2x.outputs.OC2_VERSION }}' || true)
_n2xrun_ddev=$(live_src "$WF_DDEV_E2E" | grep -c 'E2E_OC_VERSION: ${{ steps.version2x.outputs.OC2_VERSION }}' || true)
if [ "$_n2xrun_e2e" = 3 ] && [ "$_n2xrun_ddev" = 2 ]; then
    pass "2x lanes thread the resolved version (totals 3 + 2; a lane added later owes its own lane pin + count bump)"
else
    fail "version2x env threading: test-e2e=$_n2xrun_e2e (want 3), ddev=$_n2xrun_ddev (want 2)"
fi

# The git pair must stay explicit and complete (issue #118 / #116):
# the PPA leg is the only lane that can see new-git breakage — a lost
# env value would silently collapse it onto the distro channel. Both
# halves NAME their channel (convention: no git suffix = git-distro).
check_job_lane "$WF_E2E" "test-e2e.yml: 'e2e-2x-git-latest' runs the PPA git leg (E2E_GIT_CHANNEL)" e2e-2x-git-latest \
    'E2E_GIT_CHANNEL: latest'
check_job_lane "$WF_E2E" "test-e2e.yml: 'e2e-2x-git-distro' names the distro channel (E2E_GIT_CHANNEL)" e2e-2x-git-distro \
    'E2E_GIT_CHANNEL: distro'
# Comment-strip riders (#261, the #244 g W1 class): a commented-out
# lane value stops counting; full-line comments only (#244 h W6
# residual).
_n_latest=$(live_src "$WF_E2E" | grep -c 'E2E_GIT_CHANNEL: latest' || true)
_n_distro=$(live_src "$WF_E2E" | grep -c 'E2E_GIT_CHANNEL: distro' || true)
if [ "$_n_latest" = 1 ] && [ "$_n_distro" = 1 ]; then
    pass "git channel values appear exactly once each (latest + distro, git pair only)"
else
    fail "git channel value counts off (latest:$_n_latest, distro:$_n_distro — expected 1/1)"
fi

# --- OLD-version cache-key extraction fails loud (#485 F25) ---------------
# The sed feeding the e2e cache keys is 5x-duplicated in this file and
# shape-pinned to lib.sh's E2E_OLD_VERSION default line: drift there
# used to yield an EMPTY value -- silently cold OLD-binary caches,
# nothing red. Every one of the 5 lanes now anchored-validates the
# extraction (the version-resolution steps' ::error:: shape); the count
# pin keeps all five copies guarded as lanes are added or renamed.
# Comment-stripped: a commented-out validation must stop counting.
_ov_e2e=$(live_src "$WF_E2E" | grep -c '::error::E2E_OLD_VERSION extraction' || true)
if [ "$_ov_e2e" = 5 ]; then
    pass "test-e2e.yml: all 5 lanes validate the OLD_VERSION cache-key extraction (#485 F25)"
else
    fail "test-e2e.yml: OLD_VERSION extraction validation on $_ov_e2e of 5 lanes (#485 F25)"
fi

# --- outage-wave CI hardening (2026-11-11; pins owed by issue #467) -----------
# The launchpad/archive DNS outage hardened every e2e lane; the pins
# were deliberately deferred (debug mode). Live-source counts (the
# comment-strip convention): a disabled step or env must stop counting.

# Host-network builds in every lane (2026-11 archive flakes: RUN steps
# in the docker bridge lost apt DNS while the runner's own resolver
# worked): 5 lanes here, 2 in the ddev twin.
_NB_E2E=$(live_src "$WF_E2E" | grep -cE '^[[:space:]]*E2E_BUILD_NETWORK: host$' || true)
_NB_DDEV=$(live_src "$WF_DDEV_E2E" | grep -cE '^[[:space:]]*E2E_BUILD_NETWORK: host$' || true)
if [ "$_NB_E2E" = 5 ] && [ "$_NB_DDEV" = 2 ]; then
    pass "every e2e lane builds with E2E_BUILD_NETWORK: host (5 + 2)"
else
    fail "E2E_BUILD_NETWORK: host lanes: test-e2e=$_NB_E2E (want 5), ddev=$_NB_DDEV (want 2)"
fi

# Resolver battery in every lane: presence, the docker restart that
# makes dockerd/buildkitd re-read resolv.conf, and PUBLIC-FIRST order
# (Azure's resolver SERVFAILs fastest and dockerd's embedded DNS relays
# the first upstream answer — the Azure upstream must append LAST).
# The order pins via adjacency: each UPSTREAM append sits directly
# behind the public-resolver printf block.
_RB_E2E=$(live_src "$WF_E2E" | grep -c 'Point build DNS at a resolver battery' || true)
_RB_DDEV=$(live_src "$WF_DDEV_E2E" | grep -c 'Point build DNS at a resolver battery' || true)
if [ "$_RB_E2E" = 5 ] && [ "$_RB_DDEV" = 2 ]; then
    pass "resolver battery step in every e2e lane (5 + 2)"
else
    fail "resolver battery steps: test-e2e=$_RB_E2E (want 5), ddev=$_RB_DDEV (want 2)"
fi
_RB_RST_E2E=$(live_src "$WF_E2E" | grep -c 'sudo systemctl restart docker' || true)
_RB_RST_DDEV=$(live_src "$WF_DDEV_E2E" | grep -c 'sudo systemctl restart docker' || true)
if [ "$_RB_RST_E2E" = 5 ] && [ "$_RB_RST_DDEV" = 2 ]; then
    pass "battery ends with the docker restart (re-read resolv.conf, 5 + 2)"
else
    fail "battery docker restarts: test-e2e=$_RB_RST_E2E (want 5), ddev=$_RB_RST_DDEV (want 2)"
fi
# Order pin ridden like its siblings (#481 F4): the raw grep -B1
# adjacency counted a `#`-commented resolver printf too -- the strip
# substitutes an empty line, so a disabled battery line stops counting
# while the line bookkeeping stays true.
_RB_UP_E2E=$(live_src "$WF_E2E" | grep -B1 'UPSTREAM="\$(resolvectl' |
    grep -c 'nameserver 1.1.1.1' || true)
_RB_UP_DDEV=$(live_src "$WF_DDEV_E2E" | grep -B1 'UPSTREAM="\$(resolvectl' |
    grep -c 'nameserver 1.1.1.1' || true)
if [ "$_RB_UP_E2E" = 5 ] && [ "$_RB_UP_DDEV" = 2 ]; then
    pass "battery order: public resolvers print directly BEFORE the Azure append (5 + 2)"
else
    fail "battery public-first order: e2e=$_RB_UP_E2E (want 5), ddev=$_RB_UP_DDEV (want 2)"
fi

# --- e2e strict lever wiring (issue #480 F3) ------------------------------------
# E2E_STRICT=1 (the manual-dispatch strict input) turns counted skips
# into failures (lib.sh skip()); the lever must reach EVERY lane. A lane
# without the export greens through wholesale skips on a degraded
# runner — and the e2e verdict feeds the release gate (scripts/release.sh
# requires EVERY master-sha CI run completed green, name-agnostic over
# all workflows of the commit — #494 a F5). 5 lanes here (3 run.sh + 2
# rootless), 2 in the ddev twin.
_STRICT_EXPORT="E2E_STRICT=\"\${{ inputs.strict == true && '1' || '0' }}\""
_SE_E2E=$(live_src "$WF_E2E" | grep -cF -- "$_STRICT_EXPORT" || true)
_SE_DDEV=$(live_src "$WF_DDEV_E2E" | grep -cF -- "$_STRICT_EXPORT" || true)
if [ "$_SE_E2E" = 5 ] && [ "$_SE_DDEV" = 2 ]; then
    pass "every e2e lane exports E2E_STRICT from the dispatch input (5 + 2)"
else
    fail "E2E_STRICT wiring: test-e2e=$_SE_E2E (want 5), ddev=$_SE_DDEV (want 2)"
fi
# The ddev twin had NO strict dispatch input at all (issue #480 F3): a
# lever that cannot be pulled on the lanes with the most skip sites.
if live_src "$WF_E2E" | grep -qF 'skips count as failures' &&
    live_src "$WF_DDEV_E2E" | grep -qF 'skips count as failures'; then
    pass "both e2e workflows carry the strict dispatch input"
else
    fail "strict dispatch input missing from test-e2e.yml / test-e2e-ddev.yml"
fi

# Explicit 1x lanes (issue #197), statically pinned since the
# 2026-12-03 upstream flip: releases/latest resolved 2.4.4 and the
# runtime resolution's anchored 1.x guard fired as designed — the
# maintainer pinned the lanes to 1.19.6 (the newest 1.x release at
# flip time; the last green resolutions resolved the same release, so
# the v1-era cache keys stayed warm) instead of re-sourcing a dynamic
# resolution. The literal pin feeds the cache-key suffix and the env
# pin below.
for _job in e2e-1x e2e-rootless-1x; do
    check_job_lane "$WF_E2E" "test-e2e.yml: '$_job' pins opencode 1.x statically (1.19.6 + env pin + v1 cache key)" "$_job" \
        'OC_VERSION=1\.19\.6' \
        'E2E_OC_VERSION: \$\{\{' \
        'key: opencode-e2e-old'
done
check_job_lane "$WF_DDEV_E2E" "test-e2e-ddev.yml: 'e2e-ddev-1x' pins opencode 1.x statically (1.19.6 + env pin + v1 cache key)" e2e-ddev-1x \
    'OC_VERSION=1\.19\.6' \
    'E2E_OC_VERSION: \$\{\{' \
    'key: opencode-e2e-latest'
# The 1x restore must reach BOTH key families (#937 B3): its own primaries
# (opencode-e2e-latest<ver>, self-warming across cron days) AND the e2e
# workflow's 1x family (opencode-e2e-old<OLD>-latest<OC> — the prefix
# gained its match only when the old<OLD> bridging line landed; the bare
# opencode-e2e-latest prefix matched nothing of theirs for the whole life
# of this cache block).
check_job_lane "$WF_DDEV_E2E" "test-e2e-ddev.yml: 'e2e-ddev-1x' restore prefix bridges the e2e-1x key family (#937 B3)" e2e-ddev-1x \
    '^[[:space:]]+opencode-e2e-latest$' \
    '^[[:space:]]+opencode-e2e-old$'
# The flip retired releases/latest as an opencode source in CI: its
# URL must stay absent from every e2e workflow file (the -1x
# resolution steps were its only users; a resurfacing step would pin a
# dead resolution class — releases/latest is 2.x since the flip).
# check_absent, not a raw if-grep loop: grep rc >= 2 (missing file,
# bad pattern) must fail loud, never count as absent (#901 round a B3).
check_absent "no releases/latest opencode resolution in test-e2e.yml (dead since the 2026-12-03 flip)" "$WF_E2E" \
    -q 'repos/anomalyco/opencode/releases/latest'
check_absent "no releases/latest opencode resolution in test-e2e-ddev.yml (dead since the 2026-12-03 flip)" "$WF_DDEV_E2E" \
    -q 'repos/anomalyco/opencode/releases/latest'

# The implicit-default job names must stay GONE (lane-naming wave
# 2026-10-23): the bare 'e2e'/'e2e-rootless'/'e2e-ddev' names silently
# changed meaning at every major flip — a surviving or reintroduced
# bare name recreates exactly that ambiguity in branch-protection and
# status references. Names carry the major now.
_bare="$(grep -hE '^  e2e(-rootless|-ddev)?:$' "$WF_E2E" "$WF_DDEV_E2E" || true)"
if [ -z "$_bare" ]; then
    pass "no implicit-default job names (bare e2e/e2e-rootless/e2e-ddev) — names carry the major"
else
    fail "implicit-default job name(s) survive the lane-naming wave:$_bare"
fi

# Structural YAML guard (workflow-upload breakage 2026-09-25: a second
# env: block on a step that already had one made GitHub reject the whole
# file): every step may carry at most ONE env: block.
_dups=0
for _wf in "$WF_TEST" "$WF_E2E" "$WF_DDEV_E2E"; do
    _out=$(awk '/^      - /{ if (c>1) { print FILENAME ": " prev " (" c " env blocks)" }; c=0; prev=$0 }
                /^        env:/{c++}
                END{ if (c>1) { print FILENAME ": " prev " (" c " env blocks)" } }' "$_wf")
    [ -n "$_out" ] && {
        echo "$_out"
        _dups=1
    }
done
if [ "$_dups" = 0 ]; then
    pass "no workflow step carries more than one env block"
else
    fail "no workflow step carries more than one env block"
fi

# YAML scalar guard (test-unit.yml chmod breakage 2026-10-01: a plain
# multi-line `run:` scalar folds every newline to a space, so each shell
# backslash continuation became an escaped space and chmod received
# ' ./path' with a leading blank — file not found). Multi-line run
# scripts MUST use a block literal (`run: |`), never a plain scalar.
_plain=0
for _wf in "$WF_TEST" "$WF_E2E" "$WF_DDEV_E2E"; do
    _out=$(grep -nE '^[[:space:]]+run: [^|>].*\\$' "$_wf")
    [ -n "$_out" ] && {
        echo "$_wf:$_out"
        _plain=1
    }
done
if [ "$_plain" = 0 ]; then
    pass "no plain multi-line run: scalars (block literals only)"
else
    fail "plain multi-line run: scalar(s) above must be 'run: |' block literals"
fi

# --- shfmt toolchain cache (issue #867) ------------------------------------------
# Every unit lane paid the shfmt download fresh (PR #865's transient
# HTTP 618 red was exactly that fetch, 2026-12-01). test-unit.yml now
# resolves the pin from the Makefile into the cache key (the #485 F25
# extraction model), restores ~/.local/bin/shfmt BEFORE the install
# step, and the install verify-and-noops on a digest match (Makefile).
# Pins, comment-stripped: the key + path literals, the anchored
# validation, and the order resolution -> cache -> install (a cache
# that restores after the install re-downloaded is dead weight -- the
# pages-hygiene order-pin model).
check_live "test-unit.yml: shfmt cache key derives from the Makefile pin (#867)" "$WF_TEST" \
    -qF 'key: shfmt-ci-v${{ steps.shfmt-pin.outputs.SHFMT_VERSION }}'
check_live "test-unit.yml: shfmt cache restores the single binary (#867)" "$WF_TEST" \
    -qF 'path: ~/.local/bin/shfmt'
check_live "test-unit.yml: shfmt pin extraction anchored-validated (#867)" "$WF_TEST" \
    -qF '::error::SHFMT_VERSION extraction'
_ext_ln="$(live_src "$WF_TEST" | grep -nF 'Resolve the shfmt pin' | cut -d: -f1 | head -1)"
_cache_ln="$(live_src "$WF_TEST" | grep -nF 'Cache the pinned shfmt' | cut -d: -f1 | head -1)"
_inst_ln="$(live_src "$WF_TEST" | grep -nF 'make install-shfmt && echo' | cut -d: -f1 | head -1)"
if [ -n "$_ext_ln" ] && [ -n "$_cache_ln" ] && [ -n "$_inst_ln" ] &&
    [ "$_ext_ln" -lt "$_cache_ln" ] && [ "$_cache_ln" -lt "$_inst_ln" ]; then
    pass "test-unit.yml: pin resolution -> cache restore -> install, in that order (#867)"
else
    fail "test-unit.yml: shfmt cache wiring order broken (ext=$_ext_ln cache=$_cache_ln inst=$_inst_ln, #867)"
fi

# --- shellcheck toolchain cache (#1269) ------------------------------------------
# The gate job installs shellcheck as a pinned, digest-verified tarball
# (make install-shellcheck, the install-shfmt pattern) instead of the
# old apt step: the pinned ubuntu-24.04 runner image already carried
# 0.9.0, so the apt-get update was pure overhead (9-18s per run). Pins,
# comment-stripped, the #867 shape: the key + path literals, the
# anchored validation, the order resolution -> cache -> install, and
# the apt line GONE (a regression back to apt must redden, not pass as
# a second install path).
check_live "test-unit.yml: shellcheck cache key derives from the Makefile pin (#1269)" "$WF_TEST" \
    -qF 'key: shellcheck-ci-v${{ steps.shellcheck-pin.outputs.SHELLCHECK_VERSION }}'
check_live "test-unit.yml: shellcheck cache holds the verified tarball dir (#1269)" "$WF_TEST" \
    -qF 'path: ~/.local/cache/shellcheck'
check_live "test-unit.yml: shellcheck pin extraction anchored-validated (#1269)" "$WF_TEST" \
    -qF '::error::SHELLCHECK_VERSION extraction'
check_absent "test-unit.yml: no apt shellcheck anymore (pinned binary, #1269)" "$WF_TEST" \
    -Fq 'apt-get install -y shellcheck'
_scext_ln="$(live_src "$WF_TEST" | grep -nF 'Resolve the shellcheck pin' | cut -d: -f1 | head -1)"
_sccache_ln="$(live_src "$WF_TEST" | grep -nF 'Cache the pinned shellcheck' | cut -d: -f1 | head -1)"
_scinst_ln="$(live_src "$WF_TEST" | grep -nF 'make install-shellcheck && echo' | cut -d: -f1 | head -1)"
if [ -n "$_scext_ln" ] && [ -n "$_sccache_ln" ] && [ -n "$_scinst_ln" ] &&
    [ "$_scext_ln" -lt "$_sccache_ln" ] && [ "$_sccache_ln" -lt "$_scinst_ln" ]; then
    pass "test-unit.yml: shellcheck pin resolution -> cache restore -> install, in that order (#1269)"
else
    fail "test-unit.yml: shellcheck cache wiring order broken (ext=$_scext_ln cache=$_sccache_ln inst=$_scinst_ln, #1269)"
fi

# --- 7. e2e path-filter = e2e inputs --------------------------------------------
#
# The e2e workflows' 'code' set must stay the e2e INPUTS only
# (files/**, tests/e2e/**, .github/**, Makefile, VERSION — rationale in
# the workflow headers): the suites source nothing from scripts/ or the
# non-e2e test trees, so those waves must not burn the e2e runners.
# Silent re-broadening (tests/**, scripts/**) trips these checks; a
# DELIBERATE re-widening — wiring a scripts/ helper or a new tests/
# tree into the suite — updates the lists here together with the
# workflow (and necessarily touches tests/e2e/** or the Makefile, which
# trigger the suites anyway).

filter_block() { # print the dorny/paths-filter entry list of a workflow
    awk '/filters: \|/{f=1; next} f && /^[^[:space:]]/ {f=0} f' "$1"
}

check_e2e_filter() {
    _wf="$1"
    _name="${_wf##*/}"
    # Presence legs over the comment-stripped block (#481 F5): in
    # nested YAML a `#`-commented filter entry is exactly how one
    # disables it, so only live entries may satisfy the pin. The
    # broadening legs below stay RAW by the absence carve-out
    # (conventions.md "Source-counting pins"): a commented-out
    # forbidden entry keeps tripping.
    _blk_raw="$(filter_block "$_wf")"
    _blk="$(printf '%s\n' "$_blk_raw" | sed 's/^[[:space:]]*#.*$//')"
    _missing=""
    for _pat in "- 'files/**'" "- 'tests/e2e/**'" "- '.github/**'" "- 'Makefile'" "- 'VERSION'"; do
        printf '%s\n' "$_blk" | grep -qF -- "$_pat" || _missing="$_missing [$_pat]"
    done
    _broad=""
    printf '%s\n' "$_blk_raw" | grep -qF -- "- 'tests/**'" && _broad="$_broad [tests/**]"
    printf '%s\n' "$_blk_raw" | grep -qF -- "- 'scripts/**'" && _broad="$_broad [scripts/**]"
    if [ -z "$_missing" ] && [ -z "$_broad" ]; then
        pass "$_name: code filter = e2e inputs (files/, tests/e2e/, .github/, Makefile, VERSION)"
    else
        fail "$_name: code filter drifted:$_missing$_broad"
    fi
}
check_e2e_filter "$WF_E2E"
check_e2e_filter "$WF_DDEV_E2E"

# Manual dispatches run in their own concurrency group (0.0.44a V13): a
# workflow_dispatch resolves github.ref to refs/heads/master — the push
# run's group — and cancel-in-progress killed the push run, reddening
# scripts/release.sh's CI gate on exactly the release sha. Comment-
# stripped legs (#481 F5): a commented-out group expression must not
# satisfy the pin.
for _wf in test-unit test-e2e test-e2e-ddev; do
    _wfpath="$REPO/.github/workflows/$_wf.yml"
    check_live "$_wf.yml: push/pr runs key their group by ref (V13)" "$_wfpath" \
        -qF "(github.event_name == 'push' || github.event_name == 'pull_request') && github.ref"
    check_live "$_wf.yml: dispatch gets its own concurrency group (V13)" "$_wfpath" \
        -qF "|| 'manual' }}"
done

# --- 8. pages re-run hygiene (issue #388) ---------------------------------------
#
# deploy-pages@v5 fails a run that carries more than one artifact named
# github-pages ("Artifact count is 2", run 41893900784): attempt 1
# uploaded its artifact and died in the Pages deploy timeout, the re-run
# uploaded a second one — artifacts survive a workflow re-run, and a
# re-run reuses the run's original workflow file, so that run could
# never heal. pages.yml must delete this run's stale github-pages
# artifacts BEFORE upload-pages-artifact adds the fresh one, scoped to
# the github-pages name, with actions: write for the delete and the
# fail-loud set -euo pipefail in the cleanup step (the runner default
# for a run: block is bash -e — pipefail must be re-established, or a
# failed listing call left of the pipe exits 0 through the while loop).
# Full-line comments never satisfy these checks (#261 rider).
_pages_body() { live_src "$WF_PAGES"; }

_clean_ln="$(_pages_body | grep -nF 'actions/runs/${GITHUB_RUN_ID}/artifacts' | cut -d: -f1 | head -1)"
_upload_ln="$(_pages_body | grep -nF 'upload-pages-artifact' | cut -d: -f1 | head -1)"
_n_clean=$(_pages_body | grep -cF 'actions/runs/${GITHUB_RUN_ID}/artifacts' || true)
_n_upload=$(_pages_body | grep -cF 'upload-pages-artifact' || true)
_n_aw=$(_pages_body | grep -c '^  actions: write' || true)
_pages_missing=""
[ "$_n_clean" = 1 ] || _pages_missing="$_pages_missing cleanup-endpoint($_n_clean)"
[ "$_n_upload" = 1 ] || _pages_missing="$_pages_missing upload-step($_n_upload)"
if [ -n "$_clean_ln" ] && [ -n "$_upload_ln" ] &&
    [ "$_clean_ln" -lt "$_upload_ln" ]; then
    :
else
    _pages_missing="$_pages_missing cleanup-not-before-upload"
fi
_pages_body | grep -qF 'select(.name == "github-pages")' ||
    _pages_missing="$_pages_missing not-scoped-to-github-pages"
_pages_body | grep -qF -- '-X DELETE' ||
    _pages_missing="$_pages_missing no-delete-verb"
_pages_body | grep -qF 'GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}' ||
    _pages_missing="$_pages_missing no-gh-token"
_pages_body | grep -qF 'set -euo pipefail' ||
    _pages_missing="$_pages_missing no-fail-loud-set"
[ "$_n_aw" = 1 ] || _pages_missing="$_pages_missing actions-write($_n_aw)"
if [ -z "$_pages_missing" ]; then
    pass "pages.yml: re-run hygiene (cleanup before upload, scoped, token, actions: write, fail-loud set)"
else
    fail "pages.yml: re-run hygiene incomplete:$_pages_missing"
fi

# --- explicit job timeouts (#937 B6) ------------------------------------------
# Every lane carries timeout-minutes (the ddev twins chose 60 first; the
# #937 sweep closed the rest): a hung lane must die terminal after an
# hour instead of riding the 360-minute GHA default while release.sh's
# CI gate waits on in_progress runs. Parity pin: runs-on and
# timeout-minutes counts match per workflow file (every job timed), with
# a floor so an emptied file list cannot pass vacuously.
_timeout_total=0
for _wf in "$WF_TEST" "$WF_E2E" "$WF_DDEV_E2E" "$WF_ADVISORY" "$WF_PAGES"; do
    _runs=$(live_src "$_wf" | grep -c '^[[:space:]]*runs-on:' || true)
    _tmo=$(live_src "$_wf" | grep -c '^[[:space:]]*timeout-minutes:' || true)
    _timeout_total=$((_timeout_total + _runs))
    if [ "$_runs" -ge 1 ] && [ "$_runs" = "$_tmo" ]; then
        pass "$(basename "$_wf"): every job carries timeout-minutes ($_runs/$_runs)"
    else
        fail "$(basename "$_wf"): timeout coverage drifted (runs-on=$_runs timeout-minutes=$_tmo)"
    fi
done
[ "$_timeout_total" -ge 12 ] ||
    fail "timeout sweep went vacuous ($_timeout_total jobs across 5 workflows, want >= 12)"

# Summary gate LAST (fail-but-green defect fixed with the e2e path-filter
# wave, the L4 class 0.0.44c C1): this block used to sit two sections
# early — everything checked after it (V13) could print FAIL and still
# exit 0, and any earlier failure skipped those checks entirely.
echo ""
if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All workflow consistency tests passed.$NC"
exit 0
