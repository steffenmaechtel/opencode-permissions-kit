# tests/unit/lib/harness.sh -- the shared unit-test harness (issue #255
# stage 2 spike). Sourced by suites, never executed directly. It carries
# exactly the helpers the suites duplicate today (30 byte-identical
# pass()/fail() definitions at spike time) plus the two assertion shapes
# and the summary gate -- no runner, no DSL: the contract stays
# `sh tests/unit/test-*.sh`, each suite directly executable (Makefile
# per-suite targets, CI).
#
# Sourcing contract: the suite computes SCRIPT_DIR (nearly every suite
# already does) and then sources this file:
#
#     SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
#     . "$SCRIPT_DIR/lib/harness.sh"
#
# Provides:
#   pass / fail          the counted PASS/FAIL rows -- printf '%b' based,
#                        so the rows print identical bytes under sh/dash
#                        (the suites' runtime) and under bash alike: the
#                        old echo definitions matched only under sh/dash
#                        -- bash echo does not interpret \033 (PR #397 CI
#                        caught the echo form differing there)
#   check <desc> cmd...  pass/fail around a command's rc
#   assert_eq <desc> <expected> <actual>
#                        string-equality assertion with expected/got
#                        output on failure
#   live_src <file>...   the canonical comment-strip rider (#460):
#                        prints each file with full-line comments
#                        stripped, concatenated in argument order. A
#                        presence/count pin over a shipped or
#                        repo-internal source observes only LIVE lines
#                        (the survivor trap, #261/#244 g W1: a
#                        temporarily commented-out pinned construct
#                        stops counting). Full-line strip only --
#                        trailing comments after live lines still count
#                        (#244 h W6 residual, deliberate). The strip
#                        is LINE-PRESERVING (comment lines become
#                        empty lines): grep -n extraction legs keep
#                        raw-file line numbers. Loudness is shape-
#                        dependent (round a A1): single-file presence
#                        fails loud on a missing file (sed's own error
#                        surfaces, downstream grep sees empty input and
#                        reds); a MULTI-FILE count pin or any
#                        zero-count pin passes rc-silently on a
#                        missing operand (the historical sed A B C
#                        masked identically) -- such pins need their
#                        own missing-file conjunct when that drift
#                        matters. A call site may add 2>/dev/null; it
#                        owns the muting then (pre-existing shape,
#                        test-install-args).
#   check_live <desc> <file> <grep-args...>
#                        pass/fail around grep over the file's LIVE
#                        lines -- the dominant single-file presence
#                        shape (#460). The grep flags and pattern pass
#                        through verbatim (-qF, -Eq, -c, --, …): call
#                        sites keep their exact matching semantics,
#                        only the rider moves inside. Multi-file
#                        presence stays `live_src "$A" "$B" | grep …`
#                        or per-file conjunctions; compound shapes
#                        keep live_src in the PARENT and pass the
#                        stripped content into the child as an
#                        argument -- sh -c children never source the
#                        harness, live_src must not appear inside
#                        sh -c code (boundary: the single-file
#                        PRESENCE sugar, no separator parsing).
#   check_absent <desc> <file> <grep-args...>
#                        pass/fail around a RAW fail-on-found grep
#                        over the file (#469, the absence twin of
#                        check_live): rc 0 (found) fails, rc 1 (not
#                        found) passes, rc >= 2 (grep error: missing
#                        file, bad pattern) fails LOUD with its own
#                        row -- the raw `! grep` and grep_absent
#                        shapes PASS VACUOUSLY at rc 2 (`! 2` is 0),
#                        counting a missing operand file as absent.
#                        RAW is deliberate, the documented absence
#                        semantics (conventions.md "Source-counting
#                        pins"): a commented-out forbidden line still
#                        counts -- no live_src here, ever. The grep
#                        flags and pattern pass through verbatim; the
#                        file operand is the grep TARGET (a -r
#                        directory target rides the same shape).
#                        Multi-file absence (`! grep A && ! grep B`)
#                        and compound legs stay the raw sh -c /
#                        if-found-then-fail shapes (the #468 compound
#                        boundary); the strict single-target shape is
#                        gated by the rider lint (rule 4, #469).
#   test_chain <makefile>
#                        the wrapped make-test chain reader (#464): one
#                        prerequisite per output line, `test:` head
#                        stripped; membership pins pipe it through
#                        `grep -qxF <target>` -- a bare grep over the
#                        raw Makefile would also match the suite's
#                        .PHONY continuation line
#   extract_func <file> <name>
#                        print a top-level `name() { … }` definition
#                        block from <file> (issue #396 — consolidating
#                        the nine suite-local extractor helpers). Strict
#                        col-0 anchors: `/^name() {/` .. first `/^}/`;
#                        an indented (nested) definition, same name or
#                        not, is invisible by design (over-capture
#                        guard).
#                        Empty output when absent; rc 1 + stderr on a
#                        bad name or missing file. Callers own the
#                        emptiness probe, the eval, and post-pipelines
#                        (the comment-strip rider composes on stdout).
#                        Catchability boundary (pr-503 round c): an
#                        eval-of-extraction has two shapes with
#                        different blast radii. Inside a CHILD (sh -c,
#                        or a substitution subshell) a broken-non-empty
#                        extraction kills only the child -- the caller
#                        MUST rc-capture the assignment (`_rc=0;
#                        x=$(...) || _rc=$?`, issue #499). A DIRECT
#                        parent eval cannot be captured at all: dash
#                        exits the suite on an eval parse error even
#                        behind `||` (empirically pinned, rc 2) -- that
#                        residual is accepted and recorded HERE so
#                        fresh reviews stop re-deriving it.
#   suite_done <label>   the summary gate: Passed count, the red Failed
#                        count + exit 1 on any failure, the green
#                        "All <label> passed." line + exit 0 otherwise.
#                        Must stay the suite's LAST call (L4: pins sit
#                        before the summary gate).
#   work_new / work_new_file / work_register / work_register_var
#                        the scratch-receiver registry + central EXIT
#                        INT TERM cleanup (issue #395; own section below)
#   hostile_stdio_python #510: writes the 7-bit-stdio `python3` wrapper
#                        (exec ambient interpreter with -X utf8=0) into a
#                        registered scratch dir, prints the dir; run pins
#                        under it with PATH=<dir>:$PATH LC_ALL=C LANG=C
#                        PYTHONUTF8=0 PYTHONCOERCECLOCALE=0
#                        PYTHONIOENCODING=ascii (ascii:strict stdio;
#                        detail at the function)
#   hostile_stdio_control #510: the vacuity detector for those pins —
#                        rc 0 = the hostile stdio killed the -I
#                        non-ASCII write probe (pins discriminate),
#                        rc 1 = not effective (pins would be vacuous)
#
# Deliberately NOT provided: mocking, setup/teardown hooks, filters,
# parallelism -- that is framework territory and was rejected in #255
# (runner lock-in, BDD translation layer in agent review fan-outs).
# Counters (passed/failures) and colors stay globals so existing
# suites read them unchanged.
#
# Standing rules (issue #394 -- the adoption wave's home):
#   1. Rule of three -- a shape moves into the harness at the third
#      real duplication, never speculatively.
#   2. Pin-on-entry -- every function here is pinned by
#      tests/unit/test-harness.sh the moment it lands (counting + rc
#      contracts; the #393 spike's second sabotage arm showed an
#      unpinned harness can print a FAIL row yet exit 0).
#   3. Boundary -- harness = shell test mechanics; suites keep their
#      subject knowledge (drivers, fixtures, seams like run_doctor or
#      run_ui stay local; centralizing them is framework creep, the
#      ShellSpec rejection reason in #255).
#
# Gate scope (review #398 a F4): part of the SHFMT gate -- Makefile
# SHFMT_TEST_FILES covers every tracked tests/*.sh, this file included.
# shellcheck covers files/ + scripts/ only (SHELLCHECK_FILES); this lib
# is NOT in the shellcheck gate.

# --- root-run refusal (#1302) ----------------------------------------------------
#
# The unit suites refuse a root run at SOURCE time, before any pin,
# fixture or chmod executes. The sandbox model's runtime net for
# degenerate permission verbs (chmod/chown on "$VAR/suffix", tests/
# AGENTS.md "Test sandbox") is the non-root uid -- a degenerate target
# fails on permissions for the suite user -- and root executes it for
# real: the recorded damage shape is the #1252 pre-conversion
# through-link chmod that landed 644 -> 664 on a root-owned host file
# under a root-run suite (tests/unit/test-fs-baseline.sh). 63 of the
# 65 unit suites source this file; the two exceptions carry the same
# guard inline: test-sandbox-policy.sh (audits the harness tree,
# predates it) and test-harness.sh (its independence principle keeps
# the main shell from sourcing the harness under test -- its arm()
# children still die at the guard, #1303 a Q1). The coverage floor
# pins the class closed: every tests/unit/test-*.sh sources this
# harness on a live dot-command line or carries its own guard (an
# assignment naming the path is NOT coverage, #1303 a Q2). The
# #858/#859 uid gates in the suites stay as the residual
# second layer for the bypass surface (manually driven snippet runs
# outside the harness). Pinned by tests/unit/test-harness.sh, section 14.
_refuse_root() {
    # $1 = the suite runner uid. uid 0 aborts loud: the documented
    # suite posture is non-root (contributor + CI hosts), so a root
    # run is a posture violation, never a supported mode. An EMPTY
    # uid aborts too -- an unresolvable id (closed-stub PATH, env -i,
    # the stub-PATH drive class conventions.md records) is never proof
    # of non-root: the guard fails closed (#1303 a S2).
    if [ -z "$1" ]; then
        echo "harness: cannot determine the runner uid, refusing to run (id -u empty)" >&2
        exit 1
    fi
    if [ "$1" = 0 ]; then
        echo "harness: refusing to run as root (uid 0), rerun the unit suites as a non-root user" >&2
        exit 1
    fi
}
_refuse_root "$(id -u)"

# Suite-entry env sanitizer (#1222): an ambient UI_* export standing in
# the runner's shell must not flip the suites' pins. UI_SILENT=1 mutes
# every ui_* row (the _ui_label family gates in sh/ui.sh), so ui-row
# stdout pins fail their needle greps over correct code;
# UI_NO_STDIN_FALLBACK=1 hard-exits _ui_read at its no-tty gate,
# emptying the ui_ask/ui_menu EOF-default captures; UI_ASCII=1 swaps
# the symbols ui.sh resolves at source time, breaking the symbol-needle
# pins. All three are unset here, BEFORE any suite pin runs; the
# suites' deliberate per-drive sets (env prefixes and inline exports)
# happen after sourcing and keep working. NO_COLOR stays untouched:
# under capture the colors are empty anyway (the non-tty rule), no pin
# asserts a color byte's presence, and the pty pins control the ambient
# explicitly (#1154). Pinned by tests/unit/test-harness.sh section 13.
unset UI_SILENT UI_NO_STDIN_FALLBACK UI_ASCII

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

passed=0
failures=0

pass() {
    printf '  %bPASS%b  %s\n' "$GREEN" "$NC" "$1"
    passed=$((passed + 1))
}
fail() {
    printf '  %bFAIL%b  %s\n' "$RED" "$NC" "$1"
    failures=$((failures + 1))
}

check() {
    local desc="$1"
    shift
    # review #398 a F6: an empty command must fail loud, not silently
    # pass (a conversion slip dropping the command word would otherwise
    # record a vacuous PASS).
    if [ "$#" -eq 0 ]; then
        fail "$desc (check: no command given)"
        return
    fi
    if "$@"; then
        pass "$desc"
    else
        fail "$desc"
    fi
}

assert_eq() {
    _d="$1" _e="$2" _a="$3"
    if [ "$_e" = "$_a" ]; then pass "$_d"; else fail "$_d (expected [$_e] got [$_a])"; fi
}

# --- live_src / check_live (#460) ------------------------------------------------
#
# The comment-strip rider the conventions rule "Source-counting pins"
# names canonical: BEFORE #460 the rider was a 40-byte magic sed string
# duplicated inline at 200+ pin sites -- unauditable (the round-a
# census needed a joined-continuation parser to find ~40 true positives
# among 411 raw candidates), and every future rider-semantics change
# (the deferred JSONC `//` decision) would have been another
# cross-suite sweep. One named primitive makes the un-ridden census
# class greppable and the semantics changeable in one place.
# Operands whose `#` is not a comment marker never ride it: markdown
# (`#` = heading -- the strip deletes live bytes) stays raw, issue
# #472; the exemption families live in conventions.md
# "Source-counting pins".
live_src() {
    # $@ = source files, stripped and concatenated in argument order.
    # The strip expression is byte-identical to the historical inline
    # rider; the multi-file loop concatenates so `grep -qF pat` matches
    # if ANY file carries the live construct (presence semantics of
    # `grep -qF pat A B`). A concatenation SUMS per-file counts: a
    # multi-file count pin asserts on the union; per-file counts need
    # per-file calls. No-args guard (round a A4): a conversion slip
    # dropping the file must fail loud, never pass vacuously.
    local _ls_f
    if [ "$#" -eq 0 ]; then
        echo "live_src: no files given" >&2
        return 1
    fi
    for _ls_f in "$@"; do
        sed 's/^[[:space:]]*#.*$//' "$_ls_f"
    done
}

check_live() {
    # Arg-count guards BEFORE any shift (round a A5): dash aborts the
    # whole suite on `shift 2` overflow (rc 2, no fail row, no summary
    # gate), and an unbound $2 under set -u kills the 0-arg shape --
    # both slip shapes must land in a counted FAIL row instead.
    if [ "$#" -eq 0 ]; then
        fail "check_live: no arguments given (desc and file required)"
        return
    fi
    if [ "$#" -lt 2 ]; then
        fail "$1 (check_live: file argument missing)"
        return
    fi
    local _cl_desc="$1" _cl_file="$2"
    shift 2
    # Mirror of check's F6 guard: a conversion slip dropping the grep
    # arguments must fail loud, never vacuously pass.
    if [ "$#" -eq 0 ]; then
        fail "$_cl_desc (check_live: no grep arguments given)"
        return
    fi
    if live_src "$_cl_file" | grep "$@"; then
        pass "$_cl_desc"
    else
        fail "$_cl_desc"
    fi
}

# --- check_absent (#469) ---------------------------------------------------------
#
# The absence twin of check_live -- PR #468's "future suggestion",
# adopted: the class already had a suite-local name (test-container-
# backend's grep_absent, 12 call rows at adoption) and hundreds of
# raw `! grep` legs tree-wide; one named primitive makes it greppable
# and the rider lint gates the strict shape by NAME (rule 4,
# test-rider-lint).
# Two contracts differ from check_live, both deliberate:
#   RAW, never ridden -- a commented-out forbidden line still counts
#   (the documented absence semantics: the survivor trap INVERTS for
#   absence pins, stripping would make a still-present forbidden
#   comment pass as absent -- conventions.md "Source-counting pins").
#   rc >= 2 fails loud -- grep error (missing file, bad pattern) must
#   never count as absent; the raw `! grep` / `! grep "$@"` shapes
#   invert rc 2 to 0 and pass vacuously. grep's own stderr surfaces
#   ahead of the fail row (the check_live missing-file precedent).
check_absent() {
    # Arg-count guards mirror check_live's A5 arms: a conversion slip
    # dropping an argument must land in a counted FAIL row (dash
    # aborts the suite on `shift 2` overflow, an unbound $2 kills
    # under set -u).
    if [ "$#" -eq 0 ]; then
        fail "check_absent: no arguments given (desc and file required)"
        return
    fi
    if [ "$#" -lt 2 ]; then
        fail "$1 (check_absent: file argument missing)"
        return
    fi
    local _ca_desc="$1" _ca_file="$2" _ca_rc
    shift 2
    # Mirror of check's F6 guard: no grep arguments, no vacuous pass.
    if [ "$#" -eq 0 ]; then
        fail "$_ca_desc (check_absent: no grep arguments given)"
        return
    fi
    _ca_rc=0
    grep "$@" "$_ca_file" >/dev/null || _ca_rc=$?
    case "$_ca_rc" in
        0) fail "$_ca_desc" ;;
        1) pass "$_ca_desc" ;;
        *)
            fail "$_ca_desc (check_absent: grep rc $_ca_rc -- a missing file or bad pattern fails loud, never passes as absent)"
            ;;
    esac
}

test_chain() {
    # $1 = Makefile path. Prints the test: prerequisite chain one token
    # per line, the `test:` head token stripped. The awk span reads the
    # head line plus the continuation block, ending at the LAST
    # continuation line (the first line without a trailing backslash) or
    # at the first recipe line (TAB), whichever comes first -- the
    # wrapped one-prerequisite-per-line chain layout of issue #464. The
    # backslash-aware termination keeps a non-TAB line between the block
    # and its recipe (a recipe-less rule, say) from leaking into the
    # token stream, and the sed drops empty stream lines: the indent run
    # of the first continuation would otherwise open the stream with an
    # empty token under tr -s, and so would a zero-prerequisite head
    # (round-a B3). Callers pin chain membership
    # with `test_chain ... | grep -qxF <target>`; a bare grep over the
    # raw Makefile would also match the suite's .PHONY continuation line
    # and pass without chain membership (the stray-dog class this
    # replaced).
    if [ "$#" -ne 1 ]; then
        echo "test_chain: exactly one Makefile path required" >&2
        return 1
    fi
    if [ ! -f "$1" ]; then
        echo "test_chain: no such file: $1" >&2
        return 1
    fi
    awk '/^test:/{_in=1; sub(/^test:[ \t]*/, ""); if (length($0)) print; if ($0 !~ /\\$/) _in=0; next}
        _in && /^\t/{_in=0} _in{print; if ($0 !~ /\\$/) _in=0}' "$1" | tr -d '\n\\' | tr -s ' \t' '\n' | sed -e '/^$/d'
}

extract_func() {
    # $1 = subject file, $2 = function name. Prints the block; the
    # caller owns the emptiness probe, the eval, and any post-pipeline
    # (comment-strip rider, inner-range, normalize). Strict col-0
    # anchors are the contract: an shfmt'd `name() {` at column 0,
    # closed by the first `^}` -- for a top-level function that first
    # col-0 close is its own closing brace. Indented (nested)
    # definitions, same name or not, are deliberately invisible: a
    # name-keyed helper that tolerates indent recreates the
    # over-capture anchor class (the fold-comment lesson on #396) --
    # sites needing indent tolerance keep a local extractor (boundary
    # rule, test-project-paths).
    case "$2" in
        '' | *[!A-Za-z0-9_]*)
            echo "extract_func: not a function name: [$2]" >&2
            return 1
            ;;
    esac
    if [ ! -f "$1" ]; then
        echo "extract_func: not a regular file: [$1]" >&2
        return 1
    fi
    sed -n "/^$2() {/,/^}/p" "$1"
}

# abs_path_leaks BLOCK ALLOWED_PREFIX_OR_TOKEN... -- the drive-block
# sandbox scanner (#497 c M1/M2): an eval-drive block whose sed rewrite
# sandboxes it to scratch must be VERIFIED, not trusted. Prints every
# absolute-path token in BLOCK that is neither /dev/null nor prefixed by
# one of the ALLOWED arguments (textual prefix match: the scratch value
# and deeper scratch paths pass; a foreign /var/... or /etc/... operand
# leaks). Comment lines are ignored (prose slashes are not operands)
# and quote characters are stripped before tokenizing, so quoted and
# unquoted drift forms weigh the same. Empty output = clean; the
# answer rides the OUTPUT, never the exit status (call sites run under
# set -e).
#
# Known textual limits (#497 d N4, pinned in test-harness.sh): a token
# must START with '/' to enter the scan — a whole-operand variable
# (`mv x "$_target"`, $_target holding a host path) produces no token
# and stays invisible; a slash-tailed variable (`mv x "$_host/etc/x"`)
# is caught via its literal tail.
#
# Trailing comments on code lines are NOT stripped — their prose
# slashes leak with the code (over-detection, safe direction; pinned
# 12.8, #497 e P4). An allow argument must not end in a slash: 'foo/'
# compiles to patterns that miss the single-slash subpath 'foo/x',
# which leaks (pinned 12.10, #497 e P6); a DOUBLE-slash-formed
# subpath 'foo//x' matches 'foo//*' and would be ALLOWED instead
# (#497 f R4) — neither form is covered, and no current caller passes
# a trailing slash; keep it that way.
abs_path_leaks() {
    local _apl_block="$1" _apl_scan="" _apl_leaks="" _apl_tok _apl_ok _apl_hit
    shift
    # || true normalizes the rc only (errexit-safe in set -e suites):
    # a zero-match scan is the CLEAN result, not a swallowed failure.
    _apl_scan="$(printf '%s\n' "$_apl_block" | sed 's/^[[:space:]]*//; /^#/d' |
        tr -d "\"'" | grep -oE '/[A-Za-z0-9_][A-Za-z0-9_./$-]*' || true)"
    # shellcheck disable=SC2086  # tokens are space-free by construction
    for _apl_tok in $_apl_scan; do
        case "$_apl_tok" in /dev/null) continue ;; esac
        _apl_hit=""
        for _apl_ok in "$@"; do
            case "$_apl_tok" in
                # Token-boundary match (#497 d N3): the allowed token
                # itself or a path BELOW it passes — a sibling
                # extension (/usr/local/bin/opencode2) must leak, not
                # inherit the allowlist.
                "$_apl_ok" | "$_apl_ok"/*) _apl_hit=1 ;;
            esac
        done
        [ -n "$_apl_hit" ] || _apl_leaks="$_apl_leaks $_apl_tok"
    done
    printf '%s' "$_apl_leaks"
}

suite_done() {
    _label="$1"
    echo ""
    echo "===================================="
    printf '  %bPassed: %s%b\n' "$GREEN" "$passed" "$NC"
    if [ "$failures" -gt 0 ]; then
        printf '  %bFailed: %s%b\n' "$RED" "$failures" "$NC"
        exit 1
    fi
    echo "  All $_label passed."
    exit 0
}

# --- work registry (issue #395) -------------------------------------------------
#
# One central trap structurally ends the #283 leak class: receivers
# register at CREATION time into a per-process registry, and the single
# trap below iterates it on EXIT INT TERM -- no per-suite trap widening
# (test-status's nine-receiver _trap_cleanup was the largest of 22
# hand-rolled scaffolds at spike time).
#
# The registry is a FILE, not a shell variable: registration from inside
# command substitution (test-status's _w2_dir shape) must reach the
# parent's trap, and variable appends die with the subshell. The file is
# created lazily by the first append -- a suite that never registers
# (not yet converted, or one whose own trap replaced the harness trap)
# leaves nothing behind. Its name embeds $$; a PID-recycled run appending
# to a crashed run's leftover self-heals (stale paths are rm no-ops, the
# file is removed afterwards).
#
# API (rule of three: ~25 dir + 8 file receivers + 6 custom traps):
#   work_new [template-args...]   mktemp -d + register, prints the path.
#                                 The idiom for every NEW receiver: there
#                                 is no window between creation and
#                                 registration (the #283 window).
#   work_new_file [template-args...]  same for file receivers (mktemp).
#   work_register <path>...       register pre-existing receivers.
#   work_register_var <NAME>...   register variable NAMES, expanded
#                                 unset-safe at exit -- the migration
#                                 shape for custom _trap_cleanup suites:
#                                 their receiver lists collapse to one
#                                 line, same unset-skip semantics.
#
# set -e interplay (the original #283 trigger): a failed mktemp returns
# 1 BEFORE anything exists to leak; a failed registry append removes the
# receiver and returns 1; any later abort fires the EXIT trap, which
# iterates whatever is registered by then. Suite rc is preserved: the
# cleanup is errexit-safe (a receiver it cannot remove is reported on
# stderr and skipped, never fatal) and ends in `return 0`, so the
# pending exit status stands (round A A2 -- under set -e a bare failing
# rm in the trap used to flip the rc AND leak the registry file).
#
# TMPDIR reassignment (round A A6): the registry path freezes at SOURCE
# time -- harmless, appends and cleanup agree on the frozen path. But a
# suite that reassigns TMPDIR after sourcing (the git-config /
# mkcert-reuse / wsl-exposure / ddev-as-opencode shape) must make the
# NEW TMPDIR's scratch a work_new/work_register receiver if its old
# trap covered it: the registry does not auto-adopt it. The reverse
# shape (TMPDIR set before sourcing) embeds the registry inside that
# scratch -- do not rm it mid-suite.
#
# The registry never re-arms itself. A suite that keeps its own trap
# statement after a work_* call silently disarms the central cleanup
# (its trap replaces ours) -- the sandbox floor flags exactly that mix
# (test-sandbox-policy.sh, check 4b). Converted suites carry no trap line
# of their own; unconverted suites keep theirs (they never register, so
# nothing leaks through the lazy file).
_WORK_REG="${TMPDIR:-/tmp}/opk-work-reg.$$"

# Remove one registry receiver (#1103: the mode-defeated class). A
# fixture can leave a directory whose owner-rwx is stripped -- the
# doctor suite's wt2 gitdir (reset `chmod 3770`, then the arm's numeric
# `chmod 000`) ends at mode 2000, because numeric chmod keeps setgid on
# DIRECTORIES (only the symbolic g-s form clears it) -- and rm -rf
# cannot opendir a dir without owner-rx: every doctor-core run leaked
# its whole /tmp work tree through that shape. On rm failure, restore
# owner-rwx best-effort and retry once: GNU chmod -R applies the mode
# to a directory BEFORE descending into it (probed 2026-12-21), so the
# walk re-opens the stripped subtree. The retry's own rc decides the
# report row -- a genuinely unremovable receiver (the /proc A2 pin)
# still fails it and stays loud. Errexit safety: called only as the
# left operand of `||` (the A2 exemption context -- probed in dash and
# bash: the exemption reaches the function body), the rm inside the
# if-condition is exempt by POSIX, and the chmod's rc is normalized so
# a permissions failure cannot abort the cleanup mid-loop.
_work_rm() {
    if rm -rf -- "$1" 2>/dev/null; then
        return 0
    fi
    chmod -R u+rwx -- "$1" 2>/dev/null || true
    rm -rf -- "$1" 2>/dev/null
}

_work_cleanup() {
    [ -f "$_WORK_REG" ] || return 0
    while IFS= read -r _we; do
        case "$_we" in
            '$'*)
                # Round A A1 hardening: a malformed $-line (stale
                # registry, corruption) must SKIP with a warning, never
                # abort the loop -- eval is a special builtin; a syntax
                # error in it used to kill the cleanup mid-loop in dash
                # (even without set -e), leaking every later receiver.
                _we2="${_we#\$}"
                case "$_we2" in
                    '' | *[!A-Za-z0-9_]*)
                        echo "work registry: skipping malformed entry [$_we]" >&2
                        continue
                        ;;
                esac
                eval "_we=\${$_we2:-}"
                ;;
        esac
        # Round A A2: errexit-safe AND fail-loud -- a receiver that
        # cannot be removed is reported and skipped; a bare failing rm
        # here used to flip the suite rc under set -e and leak the
        # registry file. #1103: the removal goes through _work_rm, whose
        # retry defeats the mode-stripped-directory class (see the
        # helper below).
        if [ -n "$_we" ]; then
            _work_rm "$_we" ||
                echo "work registry: could not remove [$_we]" >&2
        fi
    done <"$_WORK_REG"
    rm -f -- "$_WORK_REG" 2>/dev/null ||
        echo "work registry: could not remove the registry file [$_WORK_REG]" >&2
    return 0
}
trap _work_cleanup EXIT INT TERM

_work_emit() {
    # $1 = caller name (the error message prefix), $2 = the freshly
    # created receiver: register it, print it. On a failed append the
    # receiver is removed again -- no unregistered scratch may survive
    # a work_new call.
    printf '%s\n' "$2" >>"$_WORK_REG" 2>/dev/null || {
        echo "$1: registry append failed ($_WORK_REG)" >&2
        rm -rf -- "$2"
        return 1
    }
    printf '%s\n' "$2"
}

work_new() {
    local _wn
    _wn="$(mktemp -d "$@")" || return 1
    _work_emit work_new "$_wn"
}

work_new_file() {
    local _wn
    _wn="$(mktemp "$@")" || return 1
    _work_emit work_new_file "$_wn"
}

# hostile_stdio_python — the #510 hostile-locale reproduction bin.
# Writes a `python3` wrapper into a fresh scratch dir and prints the
# dir. The pin env
#   PATH="<dir>:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 \
#       PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii
# yields 7-bit stdio: strict stdout kills every non-ASCII write
# (UnicodeEncodeError), and stdin kills plain text decodes where the
# interpreter honors PYTHONIOENCODING (UnicodeDecodeError). The bare
# trigger env (LC_ALL=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0) is
# insufficient wherever stdio rides the C-locale surrogateescape
# handler — an unpinned decode survives there (measured on Ubuntu
# 24.04 python3.12.3, where PYTHONUTF8=0 IS honored: utf8_mode 0,
# stdio ascii+surrogateescape) — and not effective at all on builds
# that force UTF-8 mode (they ignore PYTHONUTF8=0, and UTF-8 mode
# ignores PYTHONIOENCODING); there -X utf8=0 is the only honored
# switch, so the wrapper execs the ambient interpreter with it. For
# non-I sites the env alone reaches the same 7-bit state on honoring
# builds (the
# wrapper is a compatible belt there); for -I sites it does NOT -- -E
# strips PYTHONIOENCODING, so only the wrapper's -X utf8=0 forces the
# 7-bit stdio (load-bearing on every build, not just forcing ones).
# -I NUANCE: the shipped embedded sites run `python3 -I`
# (#249) and -I implies -E, which strips PYTHONIOENCODING — an -I site
# under this env gets surrogateescape on BOTH stdio streams: a plain
# stdin decode does NOT die, and surrogate-poisoned values encode back
# to their raw bytes losslessly (the C-locale round-trip). Only REAL
# non-ASCII characters (from strict utf-8 file reads, or decoded from
# buffer) die at the strict stdout write; non-I sites (advisory-watch,
# release.sh feed parses) get the full strict decode. Pins must carry
# RAW UTF-8 bytes in their
# fixtures (octal printf escapes or literal bytes — a JSON \u escape
# is ASCII on the wire and never exercises the decode). Every pin run
# under this bin needs a control arm proving the hostility (the
# unpinned shape must fail), or the pin passes vacuously on a build
# that refuses to go 7-bit.
hostile_stdio_python() {
    local _hsp _hsp_real
    # mktemp + _work_emit, NOT work_new: this lib carries the central
    # registry trap itself, and a work_* call here would trip the
    # sandbox-policy mix check (work_* call + local trap in one file,
    # #395) — _work_emit registers the dir into the same registry the
    # trap iterates, with no work_* call shape.
    _hsp="$(mktemp -d)" || return 1
    _hsp_real="$(command -v python3)" || {
        echo "hostile_stdio_python: no python3 on PATH" >&2
        rm -rf -- "$_hsp"
        return 1
    }
    printf '#!/bin/sh\nexec "%s" -X utf8=0 "$@"\n' "$_hsp_real" \
        >"$_hsp/python3" && chmod 755 "$_hsp/python3" || {
        rm -rf -- "$_hsp"
        return 1
    }
    # LAST statement: _work_emit registers AND prints the dir (a second
    # print would make the captured value two-line)
    _work_emit hostile_stdio_python "$_hsp"
}

# hostile_stdio_control — the vacuity detector for #510 hostile-locale
# pins. Runs the failure probe the shipped -I embedded shape runs
# (stdout write of a non-ASCII string) under the pin env + wrapper dir.
# rc 0 = hostility effective (the write died; the consumer pins can
# discriminate), rc 1 = NOT effective (the pins would pass vacuously —
# e.g. the wrapper dir is missing from PATH or the build refuses the
# 7-bit state). Every suite carrying a #510 pin runs this as its
# control arm FIRST; without it the pin is only a canary.
hostile_stdio_control() {
    printf 'Pr\303\274fung\n' | PATH="$1:$PATH" LC_ALL=C LANG=C \
        PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
        python3 -I -c 'import sys; sys.stdout.write(sys.stdin.buffer.read().decode("utf-8"))' \
        >/dev/null 2>&1 && return 1
    return 0
}

work_register() {
    local _wr
    for _wr in "$@"; do
        # Round A A1/A3: paths only -- a "$"-prefixed argument is the
        # work_register_var contract (or a quoting slip); letting it
        # through put an eval target in the registry (late-bound
        # deletion) or a syntax-error bomb for the cleanup.
        case "$_wr" in
            '$'*)
                echo "work_register takes paths, not \$names: [$_wr] (use work_register_var NAME)" >&2
                return 1
                ;;
        esac
        printf '%s\n' "$_wr" >>"$_WORK_REG" 2>/dev/null || {
            echo "work_register: registry append failed ($_WORK_REG)" >&2
            return 1
        }
    done
    return 0
}

work_register_var() {
    local _wv
    for _wv in "$@"; do
        case "$_wv" in
            '' | *[!A-Za-z0-9_]*)
                echo "work_register_var: not a variable name: [$_wv]" >&2
                return 1
                ;;
        esac
        printf '$%s\n' "$_wv" >>"$_WORK_REG" 2>/dev/null || {
            echo "work_register_var: registry append failed ($_WORK_REG)" >&2
            return 1
        }
    done
    return 0
}
