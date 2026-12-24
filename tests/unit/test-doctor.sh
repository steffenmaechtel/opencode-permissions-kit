#!/bin/sh
# Unit tests for doctor.sh (issue #313, stage 1) — no root, no kit
# install needed. Three layers:
#   1. pure functions extracted from doctor.sh (uid_map shape filter,
#      the uid classifier, the opk.json validator) run against
#      controlled inputs (fixture /proc tree, synthetic find streams,
#      fixture policy files)
#   2. end-to-end runs of the script with OPK_INSTALL_CONF +
#      OPK_DOCTOR_PROC_ROOT fixtures: verdict rows, fix hints and the
#      rc contract (0 healthy / 1 at-risk / 2 warnings only / 64 usage)
#   3. failure paths: missing kit, missing user, unreadable subtrees
#      (the scan must warn, not shrink silently)
# Run: sh tests/unit/test-doctor.sh
set -e
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DOCTOR="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/doctor.sh"
# The section functions live in the sourced core lib since #448 (the
# #346 wave shape) -- entry+lib variable pair per conventions.md
# ("Unit-suite path variables").
DOCTOR_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/doctor-core.sh"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(work_new)"

PROCFIX="$WORK/proc"
CONF="$WORK/install.conf"
PROJ="$WORK/proj"
mkdir -p "$PROCFIX" "$PROJ"
CURUID="$(id -u)"

# root exists everywhere and is never the test user: daemon uid 0 makes
# the scratch files (owned by the test user) at-risk unless a fixture
# range maps them — exactly the two verdicts the suite needs.
printf 'OPENCODE_USER=root\nVERSION=9.9.9\n' >"$CONF"

# doctor_git_heal (#671) seams, exported for every end-to-end run: a
# scratch library with the heal pieces staged (the real /usr/local/lib
# on a kit-managed host may predate #671 — the pieces-warn would turn
# every healthy-fixture rc to 2) and a gitconfig the section can read
# (state off, neutral row). No fixture carries a .git, so the lockout
# classification stays out of the rc contract entirely.
mkdir -p "$WORK/gh/lib/git-heal/hooks"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/heal-index-head" \
    "$WORK/gh/lib/git-heal/"
for _dgh_h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_dgh_h" \
        "$WORK/gh/lib/git-heal/hooks/"
done
: >"$WORK/gh/gitconfig"
GH_LIBDIR="$WORK/gh/lib"
GH_GITCONFIG="$WORK/gh/gitconfig"
export GH_LIBDIR GH_GITCONFIG

# mkmap <pid> <uid_map-row>...  — fixture process with a uid_map
mkmap() {
    _mk_pid="$1"
    shift
    mkdir -p "$PROCFIX/$_mk_pid"
    printf '%s\n' "$@" >"$PROCFIX/$_mk_pid/uid_map"
}

# run_doctor <project-root> [args...] — output on stdout, rc in $?
# setsid + </dev/null on purpose: doctor must never hang on a controlling
# tty (an accidental prompt EOFs to its default instead), and fix-mode
# tests below drive prompts through stdin (run_doctor_ans). RD_OPK wires
# the OPK_DOCTOR_OPK test seam — every fix-mode call MUST set it (the
# default would resolve the REAL dispatcher next to doctor.sh).
run_doctor() {
    OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="${RD_OPK:-}" \
        NO_COLOR=1 setsid sh "$DOCTOR" "$@" </dev/null 2>&1
}

# run_doctor_ans <answers-file> [args...] — like run_doctor, stdin fed
# from a prepared answer file (one line per [y/N] prompt; no tty exists
# under setsid, so ui_confirm falls back to stdin)
run_doctor_ans() {
    _ra_ans="$1"
    shift
    OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="${RD_OPK:-}" \
        NO_COLOR=1 setsid sh "$DOCTOR" "$@" <"$_ra_ans" 2>&1
}

# rc_doctor <desc> <expected-rc> <args...> — runs doctor, asserts rc,
# keeps output in _rd_out for the grep_last_out pins that follow
rc_doctor() {
    _rd_desc="$1" _rd_want="$2"
    shift 2
    _rd_rc=0
    _rd_out="$(run_doctor "$@")" || _rd_rc=$?
    if [ "$_rd_rc" = "$_rd_want" ]; then
        pass "$_rd_desc (rc $_rd_want)"
    else
        fail "$_rd_desc (rc $_rd_want, got $_rd_rc)"
        echo "        output: $_rd_out"
    fi
}

# rc_doctor_ans <desc> <expected-rc> <answers-file> <args...> — the
# rc_doctor shape for prompt-driven runs
rc_doctor_ans() {
    _rd_desc="$1" _rd_want="$2" _ra_file="$3"
    shift 3
    _rd_rc=0
    _rd_out="$(run_doctor_ans "$_ra_file" "$@")" || _rd_rc=$?
    if [ "$_rd_rc" = "$_rd_want" ]; then
        pass "$_rd_desc (rc $_rd_want)"
    else
        fail "$_rd_desc (rc $_rd_want, got $_rd_rc)"
        echo "        output: $_rd_out"
    fi
}

# run_doctor_in <dir> [args...] — run_doctor, but invoked from inside
# <dir>: walk-up discovery (#353) starts at the INVOCATION dir, so the
# cd must happen before exec (a subshell keeps the suite's own cwd)
run_doctor_in() {
    _rin_dir="$1"
    shift
    (
        cd "$_rin_dir" || exit 99
        OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="${RD_OPK:-}" \
            NO_COLOR=1 setsid sh "$DOCTOR" "$@" </dev/null 2>&1
    )
}

# rc_doctor_in <desc> <expected-rc> <dir> [args...] — rc_doctor from a dir
rc_doctor_in() {
    _rdi_desc="$1" _rdi_want="$2" _rdi_dir="$3"
    shift 3
    _rd_rc=0
    _rd_out="$(run_doctor_in "$_rdi_dir" "$@")" || _rd_rc=$?
    if [ "$_rd_rc" = "$_rdi_want" ]; then
        pass "$_rdi_desc (rc $_rdi_want)"
    else
        fail "$_rdi_desc (rc $_rdi_want, got $_rd_rc)"
        echo "        output: $_rd_out"
    fi
}

# grep_last_out <desc> <grep-args...> — asserts the last _rd_out matches
grep_last_out() {
    _gd_desc="$1"
    shift
    if printf '%s' "$_rd_out" | "$@" >/dev/null; then
        pass "$_gd_desc"
    else
        fail "$_gd_desc"
        echo "        output: $_rd_out"
    fi
}

echo "=== doctor.sh unit tests ==="

# --- 1. doctor_userns_ranges: the live-map shape filter (#313) --------------------
RANGES_FN="$DOCTOR_CORE"
# Sourcing leg (#448, the #346 wave shape): the function lives in
# sh/doctor-core.sh now -- sourcing defines it and nothing else (the
# lib's zero-top-level-side-effect contract, pinned in
# test-doctor-core.sh). #396 accounting: conversion, no new extraction
# shapes.
if sh -c '. "$1" && command -v doctor_userns_ranges >/dev/null' _ "$RANGES_FN" 2>/dev/null; then
    pass "doctor_userns_ranges sourceable from sh/doctor-core.sh"
else
    fail "doctor_userns_ranges sourceable from sh/doctor-core.sh"
fi

usrng() { # <daemon-uid> -> sorted range lines from the fixture tree
    (
        # the sourced lib DEFINES functions only (no probes run at
        # source time) and the called one is builtins only -- this
        # subshell adds nothing to PATH on purpose (the test-sandbox
        # rule in agent/conventions.md: sourced code runs on a
        # controlled PATH)
        . "$RANGES_FN"
        doctor_userns_ranges "$PROCFIX" "$1" 2>/dev/null | sort -u
    )
}

# the fixture /proc tree:
#   10  the daemon userns (zero row -> daemon, plus a subuid row)
#   11  the init namespace (full map — must not count as a daemon userns)
#   12  a FOREIGN user's namespace (zero row -> 1234, not the daemon)
#   13  garbage (not a map at all)
#   14  valid rows, then a malformed row (the whole file must be voided)
#   15  valid row with an extra column (voided)
#   16  a second daemon namespace (union across namespaces)
mkmap 10 "0 0 1" "1 200000 65536"
mkmap 11 "0 0 4294967295"
mkmap 12 "0 1234 1" "1 5000 10"
mkmap 13 "not a map"
mkmap 14 "0 0 1" "999999 5" "x 9 9"
mkmap 15 "0 0 1" "1 777777 1 9"
mkmap 16 "0 0 1" "1 300000 1"

_out="$(usrng 0)"
_want="$(printf '0:1\n200000:65536\n300000:1')"
[ "$_out" = "$_want" ] &&
    pass "shape filter: daemon rows kept, everything else dropped" ||
    {
        fail "shape filter: daemon rows kept, everything else dropped"
        echo "        got: $(printf '%s' "$_out" | tr '\n' ' ') (want: $_want)"
    }
# name the individual causes against the same run (a failure names itself)
printf '%s\n' "$_out" | grep -qx '0:1' &&
    pass "daemon zero row collected" ||
    fail "daemon zero row collected"
printf '%s\n' "$_out" | grep -qx '200000:65536' &&
    pass "subuid range collected" ||
    fail "subuid range collected"
if printf '%s\n' "$_out" | grep -q 4294967295; then
    fail "full init map excluded"
else
    pass "full init map excluded"
fi
if printf '%s\n' "$_out" | grep -qE '^(1234|5000):'; then
    fail "foreign-user userns excluded"
else
    pass "foreign-user userns excluded"
fi
if printf '%s\n' "$_out" | grep -qE '^(999999|777777):'; then
    fail "voided files leak no partial rows (buffer discipline)"
else
    pass "voided files leak no partial rows (buffer discipline)"
fi

# --- 2. doctor_classify / doctor_examples: uid classification ---------------------
CLS_FN="$DOCTOR_CORE"
# Sourcing leg (#448): both functions come from the core lib; the runs
# below source it under the controlled PATH (definitions only -- the
# awk externals are the called functions' own).
if sh -c '. "$1" && command -v doctor_classify >/dev/null && command -v doctor_examples >/dev/null' \
    _ "$CLS_FN" 2>/dev/null; then
    pass "doctor_classify/doctor_examples sourceable from sh/doctor-core.sh"
else
    fail "doctor_classify/doctor_examples sourceable from sh/doctor-core.sh"
fi

# controlled PATH with the block's one external (awk) — the test-sandbox
# rule in agent/conventions.md (extracted code, controlled PATH)
SCRATCHBIN="$WORK/bin"
mkdir -p "$SCRATCHBIN"
ln -s "$(command -v awk)" "$SCRATCHBIN/awk"

# synthetic uid stream (one numeric line per find entry): daemon uid,
# range boundaries, unmapped uids (#344 a S1: uid-only, newline-safe)
printf '1000\n1001\n165536\n231071\n231072\n0\n1000\n' >"$WORK/uids"
_cls_run() {
    (
        PATH="$SCRATCHBIN"
        export PATH
        . "$CLS_FN"
        doctor_classify "$1" "$2" "$3" 2>/dev/null
    )
}
_ex_run() {
    (
        PATH="$SCRATCHBIN"
        export PATH
        . "$CLS_FN"
        doctor_examples "$1" "$2" "$3" 2>/dev/null
    )
}
_out="$(_cls_run "$WORK/uids" 1001 "1001 1 165536 65536" | grep '^SUM' | cut -f2,3)"
[ "$_out" = "$(printf '3\t4')" ] &&
    pass "classify counts safe/risk (daemon + range boundaries)" ||
    {
        fail "classify counts safe/risk (daemon + range boundaries)"
        echo "        SUM got: $_out (want 3/4)"
    }
# boundary discrimination: start and last of a range are safe, +1 is not
# (daemon 99999 is absent from the stream — only the range can match)
_out="$(_cls_run "$WORK/uids" 99999 "165536 65536" | grep '^SUM' | cut -f2,3)"
[ "$_out" = "$(printf '2\t5')" ] &&
    pass "range boundaries discriminate (165536..231071 in, 231072 out)" ||
    {
        fail "range boundaries discriminate (165536..231071 in, 231072 out)"
        echo "        SUM got: $_out (want 2/5)"
    }
# unmapped uids tallied per uid (daemon 1001 is safe; 231072 falls out)
_out="$(_cls_run "$WORK/uids" 1001 "165536 65536" | grep '^UID' | sort | tr '\n' ' ')"
[ "$_out" = "$(printf 'UID\t0\t1 UID\t1000\t2 UID\t231072\t1 ')" ] &&
    pass "unmapped uids tallied per uid" ||
    {
        fail "unmapped uids tallied per uid"
        echo "        got: $_out"
    }
# empty ranges string: only the daemon uid is safe (the fallback floor)
_out="$(_cls_run "$WORK/uids" 1001 "" | grep '^SUM' | cut -f2,3)"
[ "$_out" = "$(printf '1\t6')" ] &&
    pass "empty range list -> daemon-uid-only matching" ||
    {
        fail "empty range list -> daemon-uid-only matching"
        echo "        SUM got: $_out (want 1/6)"
    }
# examples pass (TSV stream): capped at three, display-only truncation
# at the first whitespace run (#344 a S1/S2 — the documented contract)
printf '1000\tweb assets/x\n1000\tsecond\n165536\tsafe\n0\tthird\n1000\tfourth\n' \
    >"$WORK/extsv"
_out="$(_ex_run "$WORK/extsv" 1001 "165536 65536" | tr '\n' ' ')"
[ "$_out" = "$(printf 'web second third ')" ] &&
    pass "examples: three max, truncated at whitespace (documented)" ||
    {
        fail "examples: three max, truncated at whitespace (documented)"
        echo "        got: $_out"
    }

# --- 3. doctor_load_policy: opk.json validation (strict JSON) ---------------------
POL_FN="$DOCTOR_CORE"
# Sourcing leg (#448): the validator comes from the core lib; the pol()
# harness below sources it under the controlled PATH (python3).
if sh -c '. "$1" && command -v doctor_load_policy >/dev/null' _ "$POL_FN" 2>/dev/null; then
    pass "doctor_load_policy sourceable from sh/doctor-core.sh"
else
    fail "doctor_load_policy sourceable from sh/doctor-core.sh"
fi
# python3 is not POSIX-baseline: on a host without the interpreter the
# ln shrinks (#955) — the pol() legs hit their rc-captured fail rows
# instead of a set -e setup abort.
if command -v python3 >/dev/null 2>&1; then
    ln -s "$(command -v python3)" "$SCRATCHBIN/python3"
fi

pol() { # <json-string> -> TSV on stdout; stderr lands in $WORK/pol.err
    printf '%s\n' "$1" >"$WORK/opk.json"
    (
        PATH="$SCRATCHBIN"
        export PATH
        . "$POL_FN"
        doctor_load_policy "$WORK" 2>"$WORK/pol.err"
    )
}

_out="$(pol '{"version":1,"containerTrees":[{"path":"web/assets","note":"build outputs"}]}')"
[ "$_out" = "$(printf 'web/assets\tbuild outputs')" ] &&
    pass "object entries parse (path + note)" ||
    fail "object entries parse (path + note) (got: $_out)"
_out="$(pol '{"containerTrees":["pkgs/x"]}')"
[ "$_out" = "$(printf 'pkgs/x\t')" ] &&
    pass "bare string entries parse (note optional, version defaults)" ||
    fail "bare string entries parse (note optional, version defaults) (got: $_out)"
_out="$(pol '{"containerTrees":[{"path":"a","note":"x\ty\tz"}]}')"
[ "$_out" = "$(printf 'a\tx y z')" ] &&
    pass "tabs in notes collapse to spaces (TSV round-trip)" ||
    fail "tabs in notes collapse to spaces (TSV round-trip) (got: $_out)"
_out="$(pol '{"version":1,"futureKey":true,"containerTrees":[{"path":"a","role":"new"}]}')"
[ "$_out" = "$(printf 'a\t')" ] &&
    pass "unknown keys ignored (forward compatibility)" ||
    fail "unknown keys ignored (forward compatibility) (got: $_out)"

# BOM pin (#675 a M1, the #661 P2 class swept beyond the py files): a
# Windows-BOM'd opk.json is a valid file on the docs-invited hand-edit
# path; the loader reads utf-8-sig now, so the policy PARSES instead of
# dying as "not valid JSON" (json's "Unexpected UTF-8 BOM" used to land
# in the ValueError arm). Octal escapes: dash printf has no \xHH;
# \357\273\277 = EF BB BF. The rc is captured BEFORE branching
# (conventions.md "Fail-loud detector sweeps"): a bare assignment over
# the failing cmdsub would abort the whole suite under set -e and skip
# every later pin — the fail must be a ROW, not an abort (caught by the
# wave's own sabotage cycle).
printf '\357\273\277{"version":1,"containerTrees":[{"path":"web/assets","note":"bom"}]}\n' >"$WORK/opk.json"
_bom_rc=0
_out="$(
    (
        PATH="$SCRATCHBIN"
        export PATH
        . "$POL_FN"
        doctor_load_policy "$WORK" 2>"$WORK/pol.err"
    )
)" || _bom_rc=$?
if [ "$_bom_rc" -eq 0 ] && [ "$_out" = "$(printf 'web/assets\tbom')" ]; then
    pass "BOM'd opk.json parses (utf-8-sig, #675 a M1)"
else
    fail "BOM'd opk.json parses (utf-8-sig, #675 a M1) (rc=$_bom_rc got: $_out err: $(cat "$WORK/pol.err" 2>/dev/null))"
fi

# hostile-locale pin (#510, the #485 F23 class beyond the two py files):
# paths and notes tolerate non-ASCII (only control characters are
# gated), and under a 7-bit locale the unpinned TSV write used to raise
# UnicodeEncodeError -- a VALID policy surfaced as "rejected" (the
# caller renders "the policy file was rejected -- fix opk.json"). The
# heredoc reconfigures stdout to utf-8: the TSV must round-trip
# byte-exact. The loader reads via open(encoding="utf-8-sig") (decode
# already locale-independent; BOM-tolerant since #675 a M1); the fixture
# carries literal UTF-8 bytes so the write side is what runs. Control
# arm first (harness #510).
P510="$(hostile_stdio_python)"
if hostile_stdio_control "$P510"; then
    pass "control arm: strict 7-bit stdout kills the -I non-ASCII write (#510)"
else
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
fi
pol_lc() { # <json-string> -> TSV on stdout under the 7-bit locale
    printf '%s\n' "$1" >"$WORK/opk.json"
    (
        PATH="$P510:$SCRATCHBIN" # wrapper python3 first
        export PATH
        LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii
        export LC_ALL LANG PYTHONUTF8 PYTHONCOERCECLOCALE PYTHONIOENCODING
        . "$POL_FN"
        doctor_load_policy "$WORK" 2>"$WORK/pol-lc.err"
    )
}
_out="$(pol_lc '{"version":1,"containerTrees":[{"path":"Prüfung/baubau","note":"Prüfung: nicht-ASCII Notiz"}]}')"
[ "$_out" = "$(printf 'Prüfung/baubau\tPrüfung: nicht-ASCII Notiz')" ] &&
    pass "non-ASCII path+note round-trip under the 7-bit locale (#510)" ||
    fail "non-ASCII path+note must round-trip under LC_ALL=C (got: $_out)"
[ ! -s "$WORK/pol-lc.err" ] &&
    pass "policy loader stays silent under the hostile locale (#510)" ||
    fail "policy loader must stay silent under LC_ALL=C (err=$(cat "$WORK/pol-lc.err")) (#510)"

# every rejection branch: non-zero rc AND a stderr message
for _bad in \
    '{bad json' \
    '{"version":2,"containerTrees":[]}' \
    '{"version":true,"containerTrees":[]}' \
    '{"version":1.0,"containerTrees":[]}' \
    '[]' \
    '{"containerTrees":{"path":"a"}}' \
    '{"containerTrees":[42]}' \
    '{"containerTrees":[{"note":"no path"}]}' \
    '{"containerTrees":[{"path":42}]}' \
    '{"containerTrees":[{"path":""}]}' \
    '{"containerTrees":["."]}' \
    '{"containerTrees":["a//b"]}' \
    '{"containerTrees":[{"path":"/etc/passwd"}]}' \
    '{"containerTrees":[{"path":"a/../../etc"}]}' \
    '{"containerTrees":[{"path":"a\u0001b"}]}' \
    '{"containerTrees":[{"path":"pkgs/*/Public"}]}' \
    '{"containerTrees":[{"path":"a\\b"}]}' \
    '{"containerTrees":[{"path":"a;whoami"}]}' \
    '{"containerTrees":[{"path":"a$b"}]}' \
    '{"containerTrees":[{"path":"a`id`b"}]}' \
    '{"containerTrees":[{"path":"a\"b"}]}' \
    '{"containerTrees":[{"path":"a\u0027b"}]}' \
    '{"containerTrees":[{"path":"a","note":7}]}' \
    '{"containerTrees":[{"path":"a","note":"x\u001by"}]}' \
    '{"containerTrees":[{"path":"a\u007fb"}]}' \
    '{"containerTrees":[{"path":"a\u009bb"}]}' \
    '{"containerTrees":[{"path":"a\u0085b"}]}' \
    '{"containerTrees":[{"path":"a","note":"x\u007fy"}]}'; do
    _pol_rc=0
    pol "$_bad" >/dev/null || _pol_rc=$?
    _pol_msg="$(cat "$WORK/pol.err" 2>/dev/null || true)"
    if [ "$_pol_rc" -ne 0 ] && [ -n "$_pol_msg" ]; then
        pass "rejects: $_bad"
    else
        fail "rejects: $_bad (rc $_pol_rc, stderr '$_pol_msg')"
    fi
done

# --- 4. end-to-end: verdicts, fix hints, rc contract ------------------------------
mkproj() { # fresh project with one tree of two files
    rm -rf "$PROJ"
    mkdir -p "$PROJ/tree"
    echo x >"$PROJ/tree/one"
    echo y >"$PROJ/tree/two"
}
policy() { printf '%s\n' "$1" >"$PROJ/opk.json"; }

# healthy: the fixture namespace maps the test user's uid
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
policy '{"version":1,"containerTrees":[{"path":"tree","note":"build outputs"}]}'
rc_doctor "healthy tree -> rc 0" 0 "$PROJ"
grep_last_out "healthy verdict row" grep -qF "tree — 3 entries mapped-safe"
grep_last_out "summary says all mapped-safe" grep -qF "all declared container trees mapped-safe"
grep_last_out "policy note displayed" grep -qF "declared: build outputs"
if printf '%s' "$_rd_out" | grep -q "at-risk"; then
    fail "healthy run mentions no at-risk rows"
else
    pass "healthy run mentions no at-risk rows"
fi

# at-risk: no range covers the test user (only the daemon-uid row maps)
rm -rf "$PROCFIX"
mkmap 42 "0 0 1"
mkproj
policy '{"containerTrees":["tree"]}'
rc_doctor "at-risk tree -> rc 1" 1 "$PROJ"
grep_last_out "at-risk verdict row" grep -qF "entries at-risk (unmapped owners)"
grep_last_out "at-risk owner tallied" grep -qF "uid $CURUID (3)"
grep_last_out "fix hint names the guided remedy" grep -qF "fix: opk doctor fix"
grep_last_out "result row names the guided remedy" grep -qF "fix with 'opk doctor fix'"
grep_last_out "examples listed" grep -qF "examples:"

# multi-tree project: every declared tree gets its own verdict row
mkproj
mkdir -p "$PROJ/second"
echo z >"$PROJ/second/file"
policy '{"containerTrees":["tree","second"]}'
rc_doctor "multi-tree project with findings -> rc 1" 1 "$PROJ"
grep_last_out "first tree reported" grep -qF "tree — 3 of 3 entries at-risk"
grep_last_out "second tree reported" grep -qF "second — 2 of 2 entries at-risk"

# fallback: no namespace at all -> unverified warn + daemon-uid floor
rm -rf "$PROCFIX"
mkdir -p "$PROCFIX"
mkproj
policy '{"containerTrees":["tree"]}'
rc_doctor "no namespace found -> rc 1 with at-risk files" 1 "$PROJ"
grep_last_out "range-unverified warn shown" grep -qF "unverified — no user namespace"
grep_last_out "unverified consequence told" grep -qF "may classify at-risk"

# warnings only: declared but missing tree -> rc 2
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
policy '{"containerTrees":["not/cloned/yet"]}'
rc_doctor "missing declared tree -> rc 2" 2 "$PROJ"
grep_last_out "missing-tree warn row" grep -qF "declared but missing"

# symlinked tree root: skipped with a warn (declare the real tree)
mkproj
mkdir -p "$PROJ/real"
ln -s real "$PROJ/link"
policy '{"containerTrees":["link"]}'
rc_doctor "symlink tree root -> rc 2 (skipped)" 2 "$PROJ"
grep_last_out "symlink skip warn" grep -qF "a symlink, skipped"

# path with a space works end-to-end (TSV round-trip, quoted find)
mkproj
mkdir -p "$PROJ/web assets"
echo s >"$PROJ/web assets/app.css"
policy '{"containerTrees":["web assets"]}'
rc_doctor "tree path with a space -> rc 0" 0 "$PROJ"
grep_last_out "space-tree verdict" grep -qF "web assets — 2 entries mapped-safe"

# empty declaration: valid, nothing to flag
mkproj
policy '{"version":1,"containerTrees":[]}'
rc_doctor "empty containerTrees -> rc 0" 0 "$PROJ"

# no opk.json at all
mkproj
rm -f "${PROJ:?}/opk.json"
rc_doctor "no opk.json -> rc 2" 2 "$PROJ"
grep_last_out "no-policy warn" grep -qF "no opk.json found"
grep_last_out "no-policy row suggests detect" grep -qF "or run 'opk doctor detect'"

# --- #660 M7: scan-mode rows that name the root render the SANITIZED path ------
# Scan mode deliberately has no cntrl gate on the root (the fix/detect
# gates guard operand round-trips); the display rows must not pass a
# control byte from the directory name on to the terminal. Clean paths
# round-trip byte-identical (doctor_show_sanitize contract).
ESCPROJ="$WORK/esc$(printf '\033')proj"
mkdir -p "$ESCPROJ"
rc_doctor "esc-named root, no policy -> rc 2" 2 "$ESCPROJ"
grep_last_out "M7: header row shows the stripped root" grep -qF "project root   $WORK/escproj"
grep_last_out "M7: no-policy warn shows the stripped root" \
    grep -qF "no opk.json found in $WORK/escproj — nothing to check"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "an esc-named root must not leak its escape byte into any row (#660 M7)"
else
    pass "esc-named root: no raw escape byte in the output (#660 M7)"
fi
rm -rf "${ESCPROJ:?}"

# #660 M7 examples row: the at-risk EXAMPLES under a declared tree are
# find output (agent-choosable names) — the row must show the scrubbed
# spelling. At-risk on purpose: the daemon-only range map leaves the
# suite user's files unmapped, so the examples pass actually runs. The
# mapped fixture around this point is saved and restored.
ESCEX="$WORK/esc-examples"
mkdir -p "$ESCEX/tree"
echo x >"$ESCEX/tree/one"
echo y >"$ESCEX/tree/evil$(printf '\033')name"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ESCEX/opk.json"
rm -rf "$PROCFIX"
mkmap 42 "0 0 1"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="${RD_OPK:-}" \
    NO_COLOR=1 setsid sh "$DOCTOR" "$ESCEX" </dev/null 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF 'examples:' &&
    printf '%s' "$_rd_out" | grep -qF 'evilname' &&
    ! printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    pass "examples row shows the scrubbed entry name (#660 M7)"
else
    fail "the examples row must scrub entry names (#660 M7, rc $_rd_rc)"
fi
rm -rf "${ESCEX:?}" "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"

# --- 4b. walk-up opk.json discovery (#353 / #313 phase 4) ---------------------------
# Without a positional (a plain '.' counts as none) the root is
# discovered upward from the invocation dir, nearest opk.json wins,
# and the used root is REPORTED. An explicit positional stays strict.
# Environment assumption (marked, L4): the no-hit pins walk through the
# mktemp ancestor chain and assert no opk.json lives there — the suite
# scratch sits under /tmp, and an opk.json at /tmp or / would flip them.
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
mkdir -p "$PROJ/sub/deep"
policy '{"containerTrees":["tree"]}'
rc_doctor_in "walk-up from deep inside -> rc 0" 0 "$PROJ/sub/deep"
grep_last_out "discovered root named in header" grep -qF "project root   $PROJ"
grep_last_out "root via row names the start dir" \
    grep -qF "root via       walk-up from $PROJ/sub/deep (nearest opk.json)"
grep_last_out "trees resolve against the discovered root" \
    grep -qF "tree — 3 entries mapped-safe"

# #660 M7 walk-up variant: the "root via" row names the START dir (the
# invocation cwd) -- same display duty while the discovery itself works on
# raw bytes. Runs on the same verified-range fixture as the arms above.
ESCWALK="$(work_new)"
mkdir -p "$ESCWALK/w$(printf '\033')alk/sub"
printf '%s\n' '{"containerTrees":[]}' >"$ESCWALK/w$(printf '\033')alk/opk.json"
rc_doctor_in "M7: walk-up from an esc-named dir -> rc 0" 0 "$ESCWALK/w$(printf '\033')alk/sub"
grep_last_out "M7: root-via row shows the stripped start dir" \
    grep -qF "root via       walk-up from $ESCWALK/walk/sub (nearest opk.json)"
grep_last_out "M7: header row shows the stripped discovered root" \
    grep -qF "project root   $ESCWALK/walk"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "the root-via/header rows must not leak the escape byte (#660 M7)"
else
    pass "root-via and header rows sanitized over an esc-named dir (#660 M7)"
fi
rm -rf "${ESCWALK:?}"

# invocation AT the root: found at depth 0 -- no discovery row (v1
# output unchanged for the workspace-root workflow, #313's primary UX)
rc_doctor_in "invocation at the root -> rc 0" 0 "$PROJ"
if printf '%s' "$_rd_out" | grep -q "root via"; then
    fail "no root-via row when the invocation dir IS the root"
else
    pass "no root-via row when the invocation dir IS the root"
fi

# nearest wins: a nested opk.json shadows the parent's (like nested
# git repos) -- the discrimination pin (delete the walker's stop at
# first hit and the parent's 'tree' declaration reappears in the rows).
# The NESTED policy declares 'deep', the parent's 'tree': from deep/
# the verdict must answer the nested one only.
printf '{"containerTrees":["deep"]}\n' >"$PROJ/sub/opk.json"
rc_doctor_in "nearest opk.json wins -> rc 0" 0 "$PROJ/sub/deep"
grep_last_out "nested root named in header" grep -qF "project root   $PROJ/sub"
grep_last_out "nested policy governs the verdict" grep -qF "deep — 1 entries mapped-safe"
if printf '%s' "$_rd_out" | grep -qF "tree —"; then
    fail "parent policy is not read when a nearer opk.json exists"
else
    pass "parent policy is not read when a nearer opk.json exists"
fi

# no hit anywhere: the root stays the invocation dir (v1 strict shape)
# and the warning says what was searched -- 'strict-cwd' would be a lie.
# Own scratch OUTSIDE the suite's $WORK on purpose: section 3's pol()
# helper leaves a stale $WORK/opk.json behind, and this pin asserts a
# chain with NO opk.json at all (env assumption: none at /tmp or /)
rm -f "${PROJ:?}/sub/opk.json"
WALKNONE="$(work_new)"
mkdir -p "$WALKNONE/inner"
rc_doctor_in "no hit anywhere -> rc 2" 2 "$WALKNONE/inner"
grep_last_out "root stays the invocation dir" grep -qF "project root   $WALKNONE/inner"
grep_last_out "warning names the searched scope" \
    grep -qF "no opk.json found in $WALKNONE/inner (searched upward to /) — nothing to check"
rm -rf "${WALKNONE:?}"

# explicit positional stays authoritative: no discovery, no scope note
policy '{"containerTrees":["tree"]}'
rc_doctor "explicit root without policy: v1 warn, rc 2" 2 "$PROJ/sub"
grep_last_out "plain v1 warn text" grep -qF "no opk.json found in $PROJ/sub — nothing to check"
if printf '%s' "$_rd_out" | grep -qF "searched upward"; then
    fail "explicit root claims a search it never ran"
else
    pass "explicit root claims no search"
fi

# a plain '.' counts as no positional (walk-up applies to it)
rc_doctor_in "plain '.' walks up -> rc 0" 0 "$PROJ/sub/deep" .
grep_last_out "dot invocation discovers the root" grep -qF "root via       walk-up from $PROJ/sub/deep"

# the spelling contract (#357 a A2): './' shares the default arm;
# './.' does NOT -- it is an explicit root and gets strict v1 behavior.
# Pinned so the split is contract, not accident
rc_doctor_in "'./' walks up like the bare dot -> rc 0" 0 "$PROJ/sub/deep" ./
grep_last_out "slash-dot invocation discovers the root" grep -qF "root via       walk-up from $PROJ/sub/deep"
rc_doctor_in "'./.' is an explicit root: strict, rc 2" 2 "$PROJ/sub/deep" ./.
grep_last_out "dot-dot-slash keeps the plain v1 warn" \
    grep -qF "no opk.json found in $PROJ/sub/deep — nothing to check"

# realpath absent (#357 a A1, the fallback arm's class): the fallback
# re-feeds the raw arg -- the cd+pwd normalization must turn "." into
# the absolute invocation dir so the walk still finds the project root.
# A failing realpath stub shadows the real binary via PATH; timeout is
# the discriminator (pre-fix this HUNG: the walker looped on the
# slash-less input)
A1BIN="$WORK/a1-bin"
mkdir -p "$A1BIN"
# python3 in the list is not POSIX-baseline: a host without it shrinks
# the stub instead of a set -e setup abort (#955); the legs keep their
# named fail rows.
for _a1t in dirname sed tail id mktemp awk sort find python3 grep wc; do
    command -v "$_a1t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_a1t")" "$A1BIN/$_a1t"
done
printf '#!/bin/sh\nexit 1\n' >"$A1BIN/realpath"
chmod +x "$A1BIN/realpath"
_rd_rc=0
_rd_out="$(
    cd "$PROJ/sub/deep" &&
        PATH="$A1BIN:$PATH" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
            OPK_DOCTOR_OPK="" NO_COLOR=1 timeout 30 sh "$DOCTOR" </dev/null 2>&1
)" || _rd_rc=$?
[ "$_rd_rc" = 0 ] &&
    pass "realpath absent: cd+pwd normalizes, walk-up still finds the root (A1)" ||
    {
        fail "realpath absent: cd+pwd normalizes, walk-up still finds the root (A1, rc $_rd_rc)"
        echo "        output: $_rd_out"
    }
printf '%s' "$_rd_out" | grep -qF "root via       walk-up from $PROJ/sub/deep" &&
    pass "A1 arm: header still reports the discovered root" ||
    fail "A1 arm: header still reports the discovered root"
rm -rf "${A1BIN:?}"

# static order pin (stripped source, the B1 precedent): the walk-up
# must sit BEFORE the detect gates -- a discovered root of '/' must hit
# the detect refusal, not slip past a gate that ran on the start dir.
# (#448: both markers moved with the section into sh/doctor-core.sh --
# doctor_walkup carries them in order.)
_wu_block=$(live_src "$DOCTOR_CORE" | grep -nF 'case "$DOCTOR_ROOT_ARG" in' | head -1 | cut -d: -f1)
_wu_gate=$(live_src "$DOCTOR_CORE" | grep -nF "refusing to walk the whole filesystem" | head -1 | cut -d: -f1)
if [ -n "$_wu_block" ] && [ -n "$_wu_gate" ] && [ "$_wu_block" -lt "$_wu_gate" ]; then
    pass "walk-up resolves before the detect '/' gate (static order)"
else
    fail "walk-up resolves before the detect '/' gate (static order, walk=$_wu_block gate=$_wu_gate)"
fi

# missing leaf lib: behavioral pin not fixture-able cheaply -- the
# checkout-first resolution falls back to the DEPLOYED lib, which
# exists on every kit-managed host (the same class as the unpinned
# ui.sh hard-fail; accepted residual, pin-cost budget). Structural pin
# instead: the PS_LIB block must sit AFTER the ui.sh sourcing -- the
# error path needs ui_error, which only exists once ui.sh loaded
# round b B2 (class sweep, twin of the ddev sites): || true keeps the
# one-red-row failure path under set -e (a failed strip streams empty
# content; the [ -n ] probes' else branch reds the row -- the greps
# themselves fail silently inside the command substitutions, their
# pipeline tail is cut, rc 0).
_nl_src=$(live_src "$DOCTOR") || true
_nl_uilib=$(printf '%s\n' "$_nl_src" | grep -nF 'UI_LIB=' | head -1 | cut -d: -f1)
_nl_pslib=$(printf '%s\n' "$_nl_src" | grep -nF 'PS_LIB=' | head -1 | cut -d: -f1)
if [ -n "$_nl_uilib" ] && [ -n "$_nl_pslib" ] && [ "$_nl_uilib" -lt "$_nl_pslib" ]; then
    pass "path-sane sourcing sits after ui.sh (its error row needs ui_error)"
else
    fail "path-sane sourcing sits after ui.sh (ui=$_nl_uilib ps=$_nl_pslib)"
fi

# entry/lib wiring (#448, the #346 wave shape): doctor.sh sources
# sh/doctor-core.sh checkout-first (deployed fallback, loud missing-lib
# error -- the ui.sh/#165 class) and runs the pairing guard right after
# the resolver (#413: set -u-only fail-soft means a missing function
# would rc-127 silently past the summary otherwise). Comment-strip
# rider on every conjunct (conventions.md "Source-counting pins",
# #451 a Q3): a commented-out resolver block must not satisfy the pin.
if live_src "$DOCTOR" | grep -qF 'DOCTOR_CORE="$DR_CALL_DIR/../sh/doctor-core.sh"' &&
    live_src "$DOCTOR" | grep -qF '[ -f "$DOCTOR_CORE" ] && [ -r "$DOCTOR_CORE" ] ||' &&
    live_src "$DOCTOR" | grep -qF 'DOCTOR_CORE="/usr/local/lib/opencode-permissions-kit/sh/doctor-core.sh"' &&
    live_src "$DOCTOR" | grep -qF 'doctor-core.sh not found' &&
    live_src "$DOCTOR" | grep -qF 'doctor_pairing_guard || exit 1'; then
    pass "entry sources doctor-core.sh checkout-first + pairing guard (#448)"
else
    fail "entry sources doctor-core.sh checkout-first + pairing guard (#448)"
fi
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the resolver's checkout-first preference (checkout
# assignment precedes the LIBDIR fallback) and the guard call after the
# resolver are textual orders the presence pin above leaves unpinned.
# Missing anchor fails loud.
_doc_ck_ln=$(live_src "$DOCTOR" |
    grep -nF 'DOCTOR_CORE="$DR_CALL_DIR/../sh/doctor-core.sh"' | head -1 | cut -d: -f1) || true
_doc_fb_ln=$(live_src "$DOCTOR" |
    grep -nF 'DOCTOR_CORE="/usr/local/lib/opencode-permissions-kit/sh/doctor-core.sh"' |
    head -1 | cut -d: -f1) || true
_doc_gd_ln=$(live_src "$DOCTOR" |
    grep -nF 'doctor_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_doc_ck_ln" ] && [ -n "$_doc_fb_ln" ] && [ -n "$_doc_gd_ln" ] &&
    [ "$_doc_ck_ln" -lt "$_doc_fb_ln" ] && [ "$_doc_fb_ln" -lt "$_doc_gd_ln" ]; then
    pass "doctor.sh resolver checkout-first + guard-after order""\
 (order: checkout $_doc_ck_ln < fallback $_doc_fb_ln < guard $_doc_gd_ln)"
else
    fail "doctor.sh resolver/guard order violated""\
 (checkout: ${_doc_ck_ln:-missing}, fallback: ${_doc_fb_ln:-missing}, guard: ${_doc_gd_ln:-missing})"
fi

# invalid opk.json end-to-end (python stderr passes through, rc 1)
policy '{"containerTrees":[]}extra'
rc_doctor "invalid JSON -> rc 1" 1 "$PROJ"
grep_last_out "reject message shown" grep -qF "not valid JSON"
grep_last_out "policy rejected error row" grep -qF "policy file was rejected"

# usage errors -> 64
rc_doctor "two args -> rc 64" 64 "$PROJ" "$PROJ"
rc_doctor "flag arg -> rc 64" 64 --short
rc_doctor "nonexistent dir -> rc 64" 64 "$WORK/no-such-project"

# #660 M7: the no-such-directory row renders the sanitized spelling -- the
# operand is operator/argv-sourced and can carry control bytes
rc_doctor "esc-named nonexistent dir -> rc 64" 64 "$WORK/no$(printf '\033')such"
grep_last_out "M7: no-such-directory row sanitized" \
    grep -qF "no such directory: $WORK/nosuch"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "the no-such-directory row must not leak the escape byte (#660 M7)"
else
    pass "no-such-directory row sanitized (#660 M7)"
fi

# --- 4c. multi-project marker scan (#354 / #313 phase 5) -----------------------------
# 'doctor all': opk.json markers DISCOVER the projects (find -maxdepth 3
# below a scan root), one FRESH doctor child per project (each prints its
# own section header -- the count is the re-entrance discriminator), and
# the aggregate rc is worst-of (alert 1 > warning 2 > green 0; nothing
# scanned = 2). Every no-positional arm wires the OPK_DOCTOR_SCAN_ROOTS
# seam: no pin ever scans the real /var/www/vhosts or projects.conf
# (sandbox policy + determinism). The chmod-000 arms are uid-gated with
# disclosed skips (#859 — root reads through 000), the same sensitivity
# the §4 unreadable-subtree pins carry.
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
ALLSCAN="$WORK/allscan"
mkdir -p "$ALLSCAN/org/good/tree" "$ALLSCAN/org/broke" "$ALLSCAN/org/warn" \
    "$ALLSCAN/toodeep/a/b"
echo g >"$ALLSCAN/org/good/tree/file"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLSCAN/org/good/opk.json"
printf '%s\n' '{ broken json' >"$ALLSCAN/org/broke/opk.json"
printf '%s\n' '{"containerTrees":["not/cloned/yet"]}' >"$ALLSCAN/org/warn/opk.json"
# depth 4 below the scan root: NOT a project for the marker scan
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLSCAN/toodeep/a/b/opk.json"
ALLROOTS="$WORK/all-roots.txt"
printf '%s\n' "$ALLSCAN" >"$ALLROOTS"

# run_doctor_roots <roots-file> [args...] / rc_doctor_roots -- the
# run_doctor/rc_doctor shapes plus the scan-roots seam (always set here;
# set-but-empty would fall back to the REAL default roots, which no pin
# may touch)
run_doctor_roots() {
    _rrr_roots="$1"
    shift
    OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="${RD_OPK:-}" \
        OPK_DOCTOR_SCAN_ROOTS="$_rrr_roots" NO_COLOR=1 setsid sh "$DOCTOR" "$@" </dev/null 2>&1
}
rc_doctor_roots() {
    _rrd_desc="$1" _rrd_want="$2" _rrd_roots="$3"
    shift 3
    _rd_rc=0
    _rd_out="$(run_doctor_roots "$_rrd_roots" "$@")" || _rd_rc=$?
    if [ "$_rd_rc" = "$_rrd_want" ]; then
        pass "$_rrd_desc (rc $_rrd_want)"
    else
        fail "$_rrd_desc (rc $_rrd_want, got $_rd_rc)"
        echo "        output: $_rd_out"
    fi
}

# mixed fleet via the seam: green + error + warning -> worst-of rc 1
rc_doctor_roots "all: mixed fleet -> rc 1" 1 "$ALLROOTS" all
grep_last_out "project row names the green root" grep -qF "project        $ALLSCAN/org/good"
grep_last_out "child verdict row from the green project" grep -qF "tree — 2 entries mapped-safe"
grep_last_out "broken policy reported by its own child" grep -qF "policy file was rejected"
grep_last_out "summary projects row" grep -qF "projects       3 scanned under 1 scan root(s)"
grep_last_out "summary findings row" grep -qF "findings       1 project(s) with at-risk findings"
grep_last_out "summary warnings row" grep -qF "warnings    1 project(s) warnings only"
grep_last_out "summary healthy row" grep -qF "healthy        1 project(s) all green"
if printf '%s' "$_rd_out" | grep -q toodeep; then
    fail "a marker 4 levels deep is no project"
else
    pass "a marker 4 levels deep is no project"
fi
# Guarded counts (#724 a A1, the #663 T3 class): grep -c exits 1 on
# zero matches and this suite runs set -e -- a bare count assignment
# aborts before the counted fail row, the exact shape this file's own
# comment ("the fail must be a ROW, not an abort") forbids. Every bare
# count assignment below carries the guard.
_n_child="$(printf '%s' "$_rd_out" | grep -c 'Doctor — container-tree ownership' || true)"
if [ "$_n_child" = 3 ]; then
    pass "one fresh doctor section per project (3 children)"
else
    fail "one fresh doctor section per project (got $_n_child)"
fi

# warnings-only fleet (positional arm): no alert -> rc 2
ALLWARN="$WORK/allwarn"
mkdir -p "$ALLWARN/proj"
printf '%s\n' '{"containerTrees":["not/cloned/yet"]}' >"$ALLWARN/proj/opk.json"
rc_doctor "all: warnings-only fleet -> rc 2" 2 all "$ALLWARN"
grep_last_out "warnings row present" grep -qF "warnings    1 project(s) warnings only"
if printf '%s' "$_rd_out" | grep -qF "findings       1"; then
    fail "no findings row in a warnings-only fleet"
else
    pass "no findings row in a warnings-only fleet"
fi

# all-green fleet (positional): rc 0, and the positional scans EXACTLY
# that tree -- markers outside it never run
ALLGREEN="$WORK/allgreen"
mkdir -p "$ALLGREEN/proj/tree"
echo g >"$ALLGREEN/proj/tree/file"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLGREEN/proj/opk.json"
rc_doctor "all: all-green fleet -> rc 0" 0 all "$ALLGREEN"
grep_last_out "healthy row present" grep -qF "healthy        1 project(s) all green"
if printf '%s' "$_rd_out" | grep -qF "$ALLSCAN"; then
    fail "a positional stays inside its own tree"
else
    pass "a positional stays inside its own tree"
fi

# at-risk fleet: no range maps the test user -> children really classify
rm -rf "$PROCFIX"
mkmap 42 "0 0 1"
rc_doctor "all: at-risk fleet -> rc 1" 1 all "$ALLGREEN"
grep_last_out "at-risk verdict row from the child" grep -qF "entries at-risk (unmapped owners)"
grep_last_out "guided remedy hint from the child" grep -qF "fix: opk doctor fix"
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"

# zero markers under an existing root -> rc 2 (the nothing-to-check class)
ALLEMPTY="$WORK/allempty"
mkdir -p "$ALLEMPTY"
rc_doctor "all: no markers -> rc 2" 2 all "$ALLEMPTY"
grep_last_out "zero-marker warn" \
    grep -qF "no opk.json markers found under the scanned root(s) — nothing to check"

# no scan roots at all (seam file without a single line) -> rc 2
ALLNONE="$WORK/all-none.txt"
: >"$ALLNONE"
rc_doctor_roots "all: no scan roots -> rc 2" 2 "$ALLNONE" all
grep_last_out "no-roots warn" grep -qF "no scan roots available"

# seam set but unreadable -> loud rc 1, never a silent real-tree fallback
# (root-hermetic #859: root reads through 000, the seam reads fine there)
if [ "$(id -u)" != 0 ]; then
    chmod 000 "$ALLROOTS"
    rc_doctor_roots "all: unreadable seam -> rc 1" 1 "$ALLROOTS" all
    grep_last_out "seam error row" grep -qF "OPK_DOCTOR_SCAN_ROOTS is set but not a readable file"
    chmod 644 "$ALLROOTS"
else
    echo "  pin skipped: unreadable-seam arm needs a non-root uid (root reads through 000) (#859)"
fi

# --- #569 M5: a roots-list read failure warns, never silently shrinks -------
# The -f/-r precheck above covers the static case; the precheck-to-read
# race is pinned at the helper seam — grep rc 2 on a vanished path is
# exactly what the raced read observes (deterministic, unlike the race).
(
    . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
    . "$DOCTOR_CORE"
    _m5src="$WORK/m5-roots"
    _m5dst="$WORK/m5-dst"
    : >"$_m5dst"
    printf '/home/some-user-max-mustermann/one\n\n  \n/home/some-user-max-mustermann/two\n' >"$_m5src"
    doctor_roots_append "$_m5src" "$_m5dst" &&
        echo M5-APPEND-OK
    [ "$(wc -l <"$_m5dst")" -eq 2 ] && echo M5-FILTERED-OK
    printf '\n\n\n' >"$_m5src"
    doctor_roots_append "$_m5src" "$_m5dst" >"$WORK/m5-blank.out" 2>&1 &&
        echo M5-BLANK-OK
    grep -qF "unreadable" "$WORK/m5-blank.out" || echo M5-BLANK-NOWARN-OK
    doctor_roots_append "$WORK/m5-vanished" "$_m5dst" >"$WORK/m5-vanish.out" 2>&1
    _m5rc=$?
    [ "$_m5rc" -eq 0 ] && echo M5-RC0-OK
    grep -qF "m5-vanished unreadable — its roots are not scanned" "$WORK/m5-vanish.out" &&
        echo M5-WARN-OK
) >"$WORK/m5.out" 2>&1 || true
_m5ok=0
for _want in M5-APPEND-OK M5-FILTERED-OK M5-BLANK-OK M5-BLANK-NOWARN-OK M5-RC0-OK M5-WARN-OK; do
    if grep -q "$_want" "$WORK/m5.out"; then
        _m5ok=$((_m5ok + 1))
    else
        fail "roots helper: missing $_want ($(cat "$WORK/m5.out"))"
    fi
done
[ "$_m5ok" -eq 6 ] && pass "doctor_roots_append: read failure warns, blank list stays silent (#569 M5)"

# wiring: both roots-read arms route through the rc-observing helper; the
# legacy silent shape is gone — absence leg RAW by design (conventions,
# "Source-counting pins": a commented-out survivor must keep failing here)
if live_src "$DOCTOR_CORE" | grep -qF 'doctor_roots_append "$OPK_DOCTOR_SCAN_ROOTS" "$WORK_ALL/roots"' &&
    live_src "$DOCTOR_CORE" | grep -qF 'doctor_roots_append "$PROJECTS_CONF" "$WORK_ALL/roots"' &&
    ! grep -qF '>>"$WORK_ALL/roots" || true' "$DOCTOR_CORE"; then
    pass "doctor_all: both roots-read arms route through the helper (#569 M5)"
else
    fail "doctor_all: roots-read arms (#569 M5)"
fi

# --- #660: roots-list hygiene (M6 comments, M7 sanitize, M8 dedupe) ---------------
# M7: the unreadable-seam warn row renders the SANITIZED operand -- the
# env/conf-sourced path can carry control bytes, and the row that reports
# the failed read must not pass them on (helper-level, the M5 seam shape:
# a vanished path is the deterministic read failure). stderr is captured
# SEPARATELY: grep's own "No such file..." diagnostic echoes the raw
# operand bytes (tool diagnostics, not a kit-rendered row -- the same
# class as any find/stat error on hostile paths, out of this wave's
# scope); the row itself renders on stdout, the channel production
# observes it on.
(
    . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
    . "$DOCTOR_CORE"
    : >"$WORK/m7-dst"
    doctor_roots_append "$WORK/m7-esc$(printf '\033')gone" "$WORK/m7-dst"
) >"$WORK/m7-esc.out" 2>"$WORK/m7-esc.err"
if grep -qF "m7-escgone unreadable — its roots are not scanned" "$WORK/m7-esc.out" &&
    ! LC_ALL=C grep -q "$(printf '\033')" "$WORK/m7-esc.out"; then
    pass "doctor_roots_append: unreadable warn row is sanitized (#660 M7)"
else
    fail "doctor_roots_append: unreadable warn row must be sanitized (#660 M7)"
fi

# M7: the seam-value error row (env operand) renders the sanitized value.
rc_doctor_roots "all: esc-named seam value -> loud rc 1" 1 "$WORK/esc$(printf '\033')seam" all
grep_last_out "M7: seam error row sanitized" \
    grep -qF "is set but not a readable file: $WORK/escseam"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "the seam error row must not leak the escape byte (#660 M7)"
else
    pass "seam error row sanitized (#660 M7)"
fi

# M6: '#'-lines in a roots list are annotations, not roots -- the old
# reader fed "# note" to the absolute gate and warned over a comment.
ALLCMT="$WORK/all-comments.txt"
{
    printf '%s\n' '# annotated by ops'
    printf '%s\n' "$ALLGREEN"
} >"$ALLCMT"
rc_doctor_roots "all: comment line skipped, real root scanned -> rc 0" 0 "$ALLCMT" all
grep_last_out "M6: the real root under a comment still scans" \
    grep -qF "projects       1 scanned under 1 scan root(s)"
if printf '%s' "$_rd_out" | grep -qF "'#"; then
    fail "a comment line must not render a warn row (#660 M6)"
else
    pass "comment lines render no warn rows (#660 M6)"
fi

# M8: two spellings of one root ('x', 'x/') normalize together -- the tree
# walks ONCE. Pre-fix, the raw-line sort -u kept both: same discovered
# projects (the list dedupes), double scan time, USED count 2.
ALLDUP="$WORK/all-dup.txt"
{
    printf '%s\n' "$ALLGREEN"
    printf '%s/\n' "$ALLGREEN"
} >"$ALLDUP"
rc_doctor_roots "all: duplicate spellings -> green fleet rc 0" 0 "$ALLDUP" all
grep_last_out "M8: normalized duplicates walk as one root" \
    grep -qF "projects       1 scanned under 1 scan root(s)"

# M7: the absolute-gate row renders the sanitized line (the gate itself
# still sees the RAW pre-normalization spelling, #370 a C3).
ALLRESC="$WORK/all-rel-esc.txt"
printf 'rel\033root\n' >"$ALLRESC"
rc_doctor_roots "all: esc-carrying relative line skipped -> rc 2" 2 "$ALLRESC" all
grep_last_out "M7: absolute-gate row sanitized" \
    grep -qF "'relroot' is not an absolute path — skipped"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "the absolute-gate row must not leak the escape byte (#660 M7)"
else
    pass "absolute-gate row sanitized (#660 M7)"
fi

# missing scan root in the seam: warn + skip; nothing was scanned, so
# the summary names THAT state (#360 a F10 -- not a markers message)
ALLGONE="$WORK/all-gone.txt"
printf '%s\n' "$WORK/all-gone-dir" >"$ALLGONE"
rc_doctor_roots "all: missing scan root skipped -> rc 2" 2 "$ALLGONE" all
grep_last_out "missing-root warn row" grep -qF "is missing — skipped"
grep_last_out "names the nothing-scanned state" \
    grep -qF "no scan root could be scanned — every listed root is missing or unusable"

# existing FILE as scan root (#370 a C4): the row must not claim
# "missing" for a path that exists -- not-a-directory is its own state
ALLFILE="$WORK/all-file.txt"
: >"$WORK/root-is-file"
printf '%s\n' "$WORK/root-is-file" >"$ALLFILE"
rc_doctor_roots "all: file as scan root skipped -> rc 2" 2 "$ALLFILE" all
grep_last_out "C4: not-a-directory row (no false 'missing')" \
    grep -qF "'$WORK/root-is-file' is not a directory — skipped"
if printf '%s' "$_rd_out" | grep -qF "'$WORK/root-is-file' is missing"; then
    fail "C4: existing file no longer reported missing"
else
    pass "C4: existing file no longer reported missing"
fi

# control-char marker: skipped loudly; the siblings' children unaffected
ALLCT="$ALLSCAN/we$(printf '\t')ird"
mkdir -p "$ALLCT"
printf '%s\n' '{"containerTrees":[]}' >"$ALLCT/opk.json"
rc_doctor_roots "all: control-char marker skipped, fleet rc 1" 1 "$ALLROOTS" all
grep_last_out "charset skip warn" \
    grep -qF "skipped — control characters or backslashes in the path"
# (round d D1): THIS run fires the SECOND composed tr site (the marker
# gate's display sanitize) -- the absence check here is the plural
# claim's other half (the a-A1 pin covers the first site's run).
if printf '%s' "$_rd_out" | grep -qF "tr: warning"; then
    fail "d D1: no tr portability warning on the marker-gate warn path"
else
    pass "d D1: no tr portability warning on the marker-gate warn path"
fi
_n_child="$(printf '%s' "$_rd_out" | grep -c 'Doctor — container-tree ownership' || true)"
if [ "$_n_child" = 3 ]; then
    pass "the skipped marker runs no child"
else
    fail "the skipped marker runs no child (got $_n_child children)"
fi
rm -rf "${ALLCT:?}"

# unreadable subtree under a scan root: the marker list warns incomplete
# (root-hermetic #859: root reads through 000, the warn never renders)
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$ALLSCAN/locked/sub"
    chmod 000 "$ALLSCAN/locked"
    rc_doctor_roots "all: unreadable subtree -> warn, fleet rc 1" 1 "$ALLROOTS" all
    grep_last_out "incomplete-walk warn row" grep -qF "marker list may be incomplete"
    chmod 755 "$ALLSCAN/locked"
else
    echo "  pin skipped: unreadable-subtree arm needs a non-root uid (root reads through 000) (#859)"
fi

# usage errors: --dry-run is fix-only, grammar stays strict
rc_doctor "all: --dry-run rejected -> rc 64" 64 all --dry-run
grep_last_out "dry-run error names 'all'" grep -qF "the scan and 'all' are read-only"
rc_doctor "all: two positionals -> rc 64" 64 all "$ALLSCAN" "$ALLSCAN"
rc_doctor "all: unknown flag -> rc 64" 64 all --foo

# degraded install: ONE loud pre-flight error before any scanning
_rd_rc=0
_rd_out="$(
    OPK_INSTALL_CONF="$WORK/all-nope.conf" OPK_DOCTOR_SCAN_ROOTS="$ALLROOTS" \
        NO_COLOR=1 setsid sh "$DOCTOR" all </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF "not found — is the kit installed?" &&
    ! printf '%s' "$_rd_out" | grep -q "Doctor all"; then
    pass "degraded install: one pre-flight error, no scanning"
else
    fail "degraded install: one pre-flight error, no scanning (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# --- 4d. round-a fix-wave pins (#360 a) ----------------------------------------------
# One pin per fixed finding: F1 fragment integrity, F4 error-arm seam,
# F5 mktemp guard, F6 set-but-empty seam, F7 directory-valued seam,
# F8 root-line charset gate, F10 used-root count + messages, F11 symlink
# pass + -H root, F12 marker type, F13 wording, F16 all-skipped message.

# F1: a newline inside a name splits the find output -- the fragments
# must never become children (this reproduced phantom + cwd-relative
# scans before the fix)
ALLNL="$WORK/all-nl"
NLDIR="$(printf 'we\nird')"
mkdir -p "$ALLNL/$NLDIR" "$ALLNL/real/tree"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLNL/$NLDIR/opk.json"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLNL/real/opk.json"
echo f >"$ALLNL/real/tree/f"
rc_doctor "a F1: newline-named marker dir -> real fleet stays rc 0" 0 all "$ALLNL"
_n_child="$(printf '%s' "$_rd_out" | grep -c 'corrupted marker path' || true)"
if [ "$_n_child" = 2 ]; then
    pass "a F1: both split fragments warned as corrupt"
else
    fail "a F1: both split fragments warned as corrupt (got $_n_child)"
fi
_n_proj="$(printf '%s' "$_rd_out" | grep -cF 'project        ' || true)"
if [ "$_n_proj" = 1 ]; then
    pass "a F1: no phantom project row -- only the real project ran"
else
    fail "a F1: no phantom project row (got $_n_proj rows)"
fi
if printf '%s' "$_rd_out" | grep -qF 'counted as an alert'; then
    fail "a F1: no false fleet alert from a fragment"
else
    pass "a F1: no false fleet alert from a fragment"
fi

# F12: a directory and a dangling symlink named opk.json are not markers
# (the walk-up rule); the healthy fleet stays rc 0
ALLDT="$WORK/all-dirmark"
mkdir -p "$ALLDT/dirp/opk.json" "$ALLDT/dangp" "$ALLDT/real/tree"
ln -s /nonexistent-opk-target "$ALLDT/dangp/opk.json"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLDT/real/opk.json"
echo f >"$ALLDT/real/tree/f"
rc_doctor "a F12: dir/dangling opk.json no markers -> rc 0" 0 all "$ALLDT"
grep_last_out "a F12: non-regular marker warned" \
    grep -qF "is not a regular file through symlinks — not a marker (the walk-up rule)"
_n_proj="$(printf '%s' "$_rd_out" | grep -cF 'project        ' || true)"
if [ "$_n_proj" = 1 ]; then
    pass "a F12: only the real project ran (2 non-markers skipped)"
else
    fail "a F12: only the real project ran (got $_n_proj rows)"
fi

# F6: set-but-EMPTY seam owns the list -- an empty value is an empty
# list, never a fall-back to the real default roots
_rd_rc=0
_rd_out="$(
    OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_SCAN_ROOTS="" \
        NO_COLOR=1 setsid sh "$DOCTOR" all </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 2 ] &&
    printf '%s' "$_rd_out" | grep -qF "no scan roots available" &&
    ! printf '%s' "$_rd_out" | grep -qF "no opk.json markers found"; then
    pass "a F6: set-but-empty seam -> empty list, no real-tree fallback"
else
    fail "a F6: set-but-empty seam -> empty list, no real-tree fallback (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# F7: a directory-valued seam is refused loudly before any grep
SEAMDIR="$WORK/all-seam-dir"
mkdir -p "$SEAMDIR"
rc_doctor_roots "a F7: directory-valued seam -> rc 1" 1 "$SEAMDIR" all
grep_last_out "a F7: not-a-readable-file error" grep -qF "not a readable file"

# F5: a dead workspace (mktemp fails) exits loud with rc 1
_rd_rc=0
_rd_out="$(
    TMPDIR="$WORK/all-no-tmpdir" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        NO_COLOR=1 setsid sh "$DOCTOR" all "$ALLGREEN" </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "cannot create a temp dir"; then
    pass "a F5: mktemp failure -> loud rc 1"
else
    fail "a F5: mktemp failure -> loud rc 1 (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# F4: a child rc outside 0/1/2 counts as an alert (OPK_DOCTOR_SELF stub)
STUB="$WORK/all-stub.sh"
printf '#!/bin/sh\nexit 3\n' >"$STUB"
chmod +x "$STUB"
_rd_rc=0
_rd_out="$(
    OPK_DOCTOR_SELF="$STUB" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        NO_COLOR=1 setsid sh "$DOCTOR" all "$ALLGREEN" </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF "doctor exited 3 — counted as an alert" &&
    printf '%s' "$_rd_out" | grep -qF "failed         1 scan(s) exited unexpectedly (counted as alerts)"; then
    pass "a F4: child rc 3 -> alert row, failed row, fleet rc 1"
else
    fail "a F4: child rc 3 -> alert row, failed row, fleet rc 1 (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# F10: skipped roots leave the USED count (M counts walked roots only)
ALLMIX="$WORK/all-mix-roots.txt"
printf '%s\n' "$ALLGREEN" "$WORK/all-gone-dir2" >"$ALLMIX"
rc_doctor_roots "a F10: used+missing roots -> green fleet rc 0" 0 "$ALLMIX" all
grep_last_out "a F10: count row names USED roots only" \
    grep -qF "projects       1 scanned under 1 scan root(s)"

# F16: markers found but every one skipped -> its own message
ALLSK="$WORK/all-skip"
mkdir -p "$ALLSK/we$(printf '\t')ird"
printf '%s\n' '{"containerTrees":[]}' >"$ALLSK/we$(printf '\t')ird/opk.json"
rc_doctor "a F16: all markers skipped -> rc 2 with the skip message" 2 all "$ALLSK"
grep_last_out "a F16: all-skipped message" grep -qF "all 1 marker(s) skipped — nothing to check"

# F11: a symlinked project dir is warned (not silently dropped); a
# symlinked SCAN ROOT is followed (-H) and works
ALLSYM="$WORK/all-sym"
mkdir -p "$ALLSYM/realproj/tree"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLSYM/realproj/opk.json"
echo f >"$ALLSYM/realproj/tree/f"
ln -s "$ALLSYM/realproj" "$ALLSYM/linkproj"
rc_doctor "a F11: symlinked project warned, real scanned -> rc 0" 0 all "$ALLSYM"
grep_last_out "a F11: symlink warn row" grep -qF "symlinked project"
grep_last_out "a F11: the real project still ran" grep -qF "tree — 2 entries mapped-safe"
ln -s "$ALLGREEN" "$ALLSYM/rootlink"
rc_doctor "a F11: symlinked scan root followed (-H) -> rc 0" 0 all "$ALLSYM/rootlink"
grep_last_out "a F11: marker found through the root link" grep -qF "tree — 2 entries mapped-safe"

# #660 M7: the symlinked-project row renders the SANITIZED link name -- find
# output carries agent-choosable bytes under the scanned tree.
ln -s "$ALLSYM/realproj" "$ALLSYM/esc$(printf '\033')link"
rc_doctor "all: esc-named project symlink warned -> rc 0" 0 all "$ALLSYM"
grep_last_out "M7: symlink warn row sanitized" \
    grep -qF "symlinked project '$ALLSYM/esclink' is not descended — pass the real directory"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    fail "the symlink warn row must not leak the escape byte (#660 M7)"
else
    pass "symlink warn row sanitized (#660 M7)"
fi

# F8: a control-character root line (CRLF-edited seam) is skipped with a
# sanitized warn row
ALLCRLF="$WORK/all-crlf.txt"
printf '%s\r\n' "$ALLGREEN" >"$ALLCRLF"
rc_doctor_roots "a F8: CRLF root line skipped -> rc 2" 2 "$ALLCRLF" all
grep_last_out "a F8: charset skip warn names the sanitized root" \
    grep -qF "carries control characters or backslashes — skipped"
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\r')"; then
    fail "a F8: the warn row carries no raw CR"
else
    pass "a F8: the warn row carries no raw CR"
fi

# usage: a scan root of '/' is refused like detect's whole-fs walk
rc_doctor "all: scan root '/' -> rc 64" 64 all /

# --- 4e. round-b fix-wave pins (#360 b) ----------------------------------------------
# S1: seam lines spelling the filesystem root variants; S2: a
# relative list line is refused ON THE RAW LINE (#370 a C3 -- realpath
# -m used to anchor it to the cwd first, silently scanning the
# cwd-anchored tree instead of warning; the absolute gate was
# near-unreachable behind the normalization); S3: with realpath
# absent, -H follows a symlinked list root (the belt the b-comment
# documents).

# S1: seam lines spelling the filesystem root variants
ALLFS="$WORK/all-fs.txt"
printf '//\n/./\n' >"$ALLFS"
rc_doctor_roots "b S1: '//' and '/./' refused via normalization -> rc 2" 2 "$ALLFS" all
grep_last_out "b S1: refusal row names the belt" \
    grep -qF "refused — doctor all does not walk the whole filesystem"

# S2 + C3: a relative seam line warns ON THE RAW SPELLING and is
# skipped -- the absolute gate must be reachable on realpath-present
# hosts too, or a hand-edited list silently scans a cwd-anchored tree
ALLREL="$WORK/all-rel.txt"
printf '%s\n' "relative-root" >"$ALLREL"
rc_doctor_roots "b S2+C3: relative root line refused loudly -> rc 2" 2 "$ALLREL" all
grep_last_out "b S2+C3: the warn names the RAW relative line" \
    grep -qF "'relative-root' is not an absolute path — skipped"
if printf '%s' "$_rd_out" | grep -qF "$PWD/relative-root"; then
    fail "b S2+C3: no cwd-anchored scan of a relative line"
else
    pass "b S2+C3: no cwd-anchored scan of a relative line"
fi

# S3: symlinked seam root + failing realpath (the A1 stub pattern) --
# -H is what follows the link then; the marker must be found. The same
# stub pins S2's fallback arm: relative stays relative -> absolute warn
S3BIN="$WORK/b3-bin"
mkdir -p "$S3BIN"
# Same #955 pre-check as the A1 stub above (python3 not POSIX-baseline):
# absence shrinks the stub, never a set -e setup abort.
for _b3t in dirname sed tail id mktemp awk sort find python3 grep wc tr; do
    command -v "$_b3t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_b3t")" "$S3BIN/$_b3t"
done
printf '#!/bin/sh\nexit 1\n' >"$S3BIN/realpath"
chmod +x "$S3BIN/realpath"
_rd_rc=0
_rd_out="$(
    PATH="$S3BIN:$PATH" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        OPK_DOCTOR_SCAN_ROOTS="$ALLREL" NO_COLOR=1 setsid sh "$DOCTOR" all </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 2 ] &&
    printf '%s' "$_rd_out" | grep -qF "is not an absolute path — skipped"; then
    pass "b S2 fallback: realpath absent -- relative line refused loudly"
else
    fail "b S2 fallback: realpath absent -- relative line refused loudly (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi
ALLLINK="$WORK/all-rootlink.txt"
ln -s "$ALLGREEN" "$WORK/all-green-link"
printf '%s\n' "$WORK/all-green-link" >"$ALLLINK"
_rd_rc=0
_rd_out="$(
    PATH="$S3BIN:$PATH" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        OPK_DOCTOR_SCAN_ROOTS="$ALLLINK" NO_COLOR=1 setsid sh "$DOCTOR" all </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 0 ] && printf '%s' "$_rd_out" | grep -qF "tree — 2 entries mapped-safe"; then
    pass "b S3: realpath absent -- -H follows the symlinked list root"
else
    fail "b S3: realpath absent -- -H follows the symlinked list root (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi
rm -rf "${S3BIN:?}"

# S1: the cntrl gate must see the NORMALIZED root -- a clean seam line
# resolving through a symlink to a control-char target is caught too
# (pre-reorder the gate screened only the raw line)
ALLCTGT="$WORK/all-cn-target"
mkdir -p "$ALLCTGT/we$(printf '\t')ird"
ln -s "$ALLCTGT/we$(printf '\t')ird" "$WORK/all-clean-link"
ALLCLN="$WORK/all-clean.txt"
printf '%s\n' "$WORK/all-clean-link" >"$ALLCLN"
rc_doctor_roots "c S1: cntrl target behind a clean symlink skipped -> rc 2" 2 "$ALLCLN" all
grep_last_out "c S1: the normalized value is gated" \
    grep -qF "carries control characters or backslashes — skipped"

# --- (round a A1): the shell-side gates carry the FULL control set ---------------
# A raw C1 byte (0x9B, 8-bit CSI) in a scan-root line is skipped like
# C0 with a sanitized warn row; a valid UTF-8 root (U+00DC = 0xC3 0x9C
# -- a trail byte INSIDE the range a plain byte-bracket would
# over-match) stays scannable: the python decoder decides at character
# level, so completing the class does not refuse legit UTF-8 roots.
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
ALLC1="$WORK/all-c1.txt"
ALLC1ROOT="$WORK/ro$(printf '\233')ot"
mkdir -p "$ALLC1ROOT"
printf '%s\n' "$ALLC1ROOT" >"$ALLC1"
rc_doctor_roots "a A1: C1-byte root line skipped -> rc 2" 2 "$ALLC1" all
grep_last_out "a A1: C1 skip warn (sanitized root)" \
    grep -qF "carries control characters or backslashes — skipped"
if printf '%s' "$_rd_out" | grep -qF "tr: warning"; then
    fail "c C1: no tr portability warning on the warn paths"
else
    pass "c C1: no tr portability warning on the warn paths"
fi
if printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\233')"; then
    fail "a A1: the warn row carries no raw C1 byte"
else
    pass "a A1: the warn row carries no raw C1 byte"
fi
ALLUROOT="$WORK/$(printf '\303\234')proj"
mkdir -p "$ALLUROOT/tree"
echo one >"$ALLUROOT/tree/one"
printf '%s\n' '{"containerTrees":["tree"]}' >"$ALLUROOT/opk.json"
ALLU="$WORK/all-umlaut.txt"
printf '%s\n' "$ALLUROOT" >"$ALLU"
rc_doctor_roots "a A1: valid UTF-8 root stays scannable (rc 0)" 0 "$ALLU" all
grep_last_out "a A1: the UTF-8 root's project scanned green" \
    grep -qF "tree — 2 entries mapped-safe"

# --- (round b B1): display sanitize is UTF-8-aware ---------------------------------
# The old byte-range strip mangled legit names (U+00DF = 0xC3 0x9F --
# trail byte inside 0x80-0x9F): a directory named opk.json under an
# ß-carrying root takes the not-a-marker row, and the ß must survive
# the row intact (the character-level decoder replaces the byte strip).
ALLB1ROOT="$WORK/$(printf '\303\237')dir"
mkdir -p "$ALLB1ROOT/opk.json" # a DIRECTORY named opk.json: hit, not a marker
ALLB1="$WORK/all-b1.txt"
printf '%s\n' "$ALLB1ROOT" >"$ALLB1"
rc_doctor_roots "b B1: ss-name root with dir-marker -> rc 2" 2 "$ALLB1" all
grep_last_out "b B1: the not-a-marker row keeps the UTF-8 name intact" \
    grep -qF "$(printf '\303\237')dir/opk.json"

# --- (round b B2): NUL in a list line is refused, not silently stripped ------------
# POSIX read cannot store NUL -- pre-fix the stripped spelling flowed
# through every gate as a clean path ("is missing" warn, no NUL row).
printf '/definitely/not/there\0junk\n' >"$ALLB1"
rc_doctor_roots "b B2: NUL-carrying list line refused (rc 2)" 2 "$ALLB1" all
grep_last_out "b B2+c C3: the NUL/STX warn row names the class" \
    grep -qF "list line carries a NUL or STX byte — skipped"

# --- (round d D2): the NUL->STX swap's failure is loud ----------------------------
# A failing tr (PATH stub; the swap is the FIRST tr call in the all
# flow) must abort with the named error -- never silently scan the
# unswapped list (the B2 bug's return path, round c C2).
NOTR="$WORK/notr-bin"
mkdir -p "$NOTR"
printf '#!/bin/sh\nexit 1\n' >"$NOTR/tr"
chmod +x "$NOTR/tr"
_rd_rc=0
_rd_out="$(
    PATH="$NOTR:$PATH" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        OPK_DOCTOR_SCAN_ROOTS="$ALLU" OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" all </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF "cannot process the scan-root list (tr failed)"; then
    pass "d D2: swap tr failure -> loud rc 1 with the named error"
else
    fail "d D2: swap tr failure -> loud rc 1 with the named error (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# static source pins (comment-strip rider, the canonical shape): the
# default roots are the vhosts layout plus the kit's own registry, at
# the design's depth -- hermetic execution of the DEFAULT arm would scan
# the host's real tree, so the claim is source-pinned instead. (#448:
# the literals moved with the all block into sh/doctor-core.sh.)
# BOUND literal (#727): /var/www/vhosts must match the SHIPPED bytes
# in sh/doctor-core.sh (the [ -d ... ] default scan root) -- a
# fictional prefix would unpin the product's default, and changing the
# default root is a product decision, not test hygiene. Carries the
# matching ALLOW row in test-sandbox-policy.sh.
_nl_src="$(live_src "$DOCTOR_CORE")" || true
if printf '%s' "$_nl_src" | grep -qF '[ -d /var/www/vhosts ]' &&
    printf '%s' "$_nl_src" | grep -qF 'projects.conf' &&
    printf '%s' "$_nl_src" | grep -qF -- '-maxdepth 3'; then
    pass "source pin: default roots /var/www/vhosts + projects.conf, maxdepth 3"
else
    fail "source pin: default roots /var/www/vhosts + projects.conf, maxdepth 3"
fi

# --- 5. kit-state failure paths ----------------------------------------------------
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$WORK/nope.conf" NO_COLOR=1 sh "$DOCTOR" "$PROJ" 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "not found — is the kit installed?" &&
    pass "missing install.conf -> rc 1 with hint" ||
    fail "missing install.conf -> rc 1 with hint (rc $_rd_rc)"
printf 'VERSION=9.9.9\n' >"$WORK/no-user.conf"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$WORK/no-user.conf" NO_COLOR=1 sh "$DOCTOR" "$PROJ" 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "has no OPENCODE_USER" &&
    pass "install.conf without OPENCODE_USER -> rc 1" ||
    fail "install.conf without OPENCODE_USER -> rc 1 (rc $_rd_rc)"
printf 'OPENCODE_USER=no-such-kit-user\n' >"$WORK/bad-user.conf"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$WORK/bad-user.conf" NO_COLOR=1 sh "$DOCTOR" "$PROJ" 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "does not exist" &&
    pass "unknown daemon user -> rc 1" ||
    fail "unknown daemon user -> rc 1 (rc $_rd_rc)"

# #660 M7: a SHAPE-INVALID conf user falls back to 'opencode' loudly, the
# sibling idiom of status.sh/update.sh/config.sh. No rc assert: the
# fallback user exists on kit hosts and not on CI -- the WARN row, its
# sanitized form and the escape-free output are the deterministic parts.
printf 'OPENCODE_USER=bad\033user\nVERSION=9.9.9\n' >"$WORK/esc-user.conf"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$WORK/esc-user.conf" NO_COLOR=1 sh "$DOCTOR" "$PROJ" 2>&1)" || _rd_rc=$?
if printf '%s' "$_rd_out" | grep -qF "WARN: invalid OPENCODE_USER value in install.conf ('bad?user')" &&
    printf '%s' "$_rd_out" | grep -qF "falling back to 'opencode'" &&
    ! printf '%s' "$_rd_out" | LC_ALL=C grep -q "$(printf '\033')"; then
    pass "shape-invalid OPENCODE_USER: sanitized WARN + fallback to 'opencode' (#660 M7)"
else
    fail "shape-invalid OPENCODE_USER must warn sanitized and fall back (#660 M7, rc $_rd_rc)"
fi

# unreadable subtree: the scan must warn, never shrink silently (L1).
# Root-hermetic (#859): root reads through 000, the warn never renders.
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
policy '{"containerTrees":["tree"]}'
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$PROJ/tree/secret"
    echo h >"$PROJ/tree/secret/file"
    chmod 000 "$PROJ/tree/secret"
    rc_doctor "unreadable subtree -> rc 2 (warn, not silent)" 2 "$PROJ"
    grep_last_out "incomplete-scan warn shown" grep -qF "scan incomplete"
    chmod 755 "$PROJ/tree/secret"
else
    echo "  pin skipped: unreadable-subtree arm needs a non-root uid (root reads through 000) (#859)"
fi

# newline in a FILENAME must not corrupt the verdict (#344 a S1): the
# count stream is uid-only, so a healthy tree stays healthy
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
_nl_name="$(printf 'weird\nname')"
echo n >"$PROJ/tree/$_nl_name"
policy '{"containerTrees":["tree"]}'
rc_doctor "newline filename -> counts intact, rc 0" 0 "$PROJ"
grep_last_out "newline file counted once" grep -qF "tree — 4 entries mapped-safe"
if printf '%s' "$_rd_out" | grep -q "at-risk"; then
    fail "newline filename invents no at-risk rows"
else
    pass "newline filename invents no at-risk rows"
fi

# daemon namespace mapping count>1 at the daemon uid: no duplicate floor
# row in the display (#344 a C5)
rm -rf "$PROCFIX"
mkmap 42 "0 0 65536"
mkproj
policy '{"containerTrees":["tree"]}'
rc_doctor "count>1 zero row covers the tree -> rc 0" 0 "$PROJ"
grep_last_out "daemon uid listed once" grep -qF "0-65535 — live uid_map"
if printf '%s' "$_rd_out" | grep -qF "0, 0-"; then
    fail "no duplicate floor row in the display"
else
    pass "no duplicate floor row in the display"
fi

# --- 6. fix mode (issue #313, increment b) ------------------------------------------
# Orchestration pins against a stub dispatcher (OPK_DOCTOR_OPK seam).
# Sandbox limit, deliberate: a "fix healed the tree -> rc 0" pin needs a
# REAL ownership transition to the daemon uid -- non-root cannot chown
# to it, and re-mapping the fixture uid_map does not reach doctor (the
# mapped-range set is resolved once, before the scan). The heal path is
# therefore e2e-pinned (privileged container, real handover); here the
# stub-rm variant pins the re-check itself via the rc 1 -> 2 flip.
STUB="$WORK/stub-opk"
STUB_RM="$WORK/stub-opk-rm"
STUB_FAIL="$WORK/stub-opk-fail"
CALLS="$WORK/handover-calls"
{
    echo '#!/bin/sh'
    echo "printf '%s\\n' \"\$*\" >>'$CALLS'"
    echo 'echo "stub handover ran: $*"'
    echo 'exit 0'
} >"$STUB"
{
    echo '#!/bin/sh'
    echo "printf '%s\\n' \"\$*\" >>'$CALLS'"
    echo 'rm -rf "$3"'
    echo 'echo "stub handover ran: $*"'
    echo 'exit 0'
} >"$STUB_RM"
{
    echo '#!/bin/sh'
    echo "printf '%s\\n' \"\$*\" >>'$CALLS'"
    echo 'echo "stub handover: simulated failure" >&2'
    echo 'exit 1'
} >"$STUB_FAIL"

atrisk_setup() { # daemon-only namespace: the test uid is unmapped
    rm -rf "$PROCFIX"
    mkmap 42 "0 0 1"
    mkproj
    policy '{"containerTrees":["tree"]}'
}

# grammar: --dry-run is fix-only; unknown flags and extra positionals 64
rc_doctor "--dry-run without fix -> rc 64" 64 --dry-run
rc_doctor "unknown flag in fix mode -> rc 64" 64 fix --bogus
rc_doctor "two positionals in fix mode -> rc 64" 64 fix "$PROJ" extra

# empty root argument (#370 a C6): a usage error, not walk-up
# discovery -- scripted $ROOT-unset invocations must fail their
# caller's contract instead of scanning the wrong tree
rc_doctor "empty root argument -> rc 64" 64 ""
grep_last_out "C6: empty-root refusal row" \
    grep -qF "the project root must not be empty"

# root argument with a newline (#370 a C7): command substitution in
# the normalization strips a TRAILING newline -- doctor would operate
# on a DIFFERENT tree than the argument named. Refuse loudly.
# (printf '%s\nx' + strip-x: command substitution eats trailing
# newlines, so the newline must ride behind a non-newline last char)
C7ROOT="$(printf '%s\nx' "$PROJ")"
C7ROOT="${C7ROOT%x}"
rc_doctor "root argument with trailing newline -> rc 64" 64 "$C7ROOT"
grep_last_out "C7: newline refusal row" \
    grep -qF "the project root must not contain newlines"

# control bytes in the project root: fix mode rejects loudly (the
# candidate TSV round-trip would truncate the handover operand away
# from the tree the prompt named, #348 a C3); scan mode has no OPERAND
# round-trip (its examples pass is display-only) and must keep working
# on such a root. Own fixture state:
# the daemon-only map makes the scratch tree at-risk deterministically
# (the preceding section leaves the 0-65535 map in place).
rm -rf "$PROCFIX"
mkmap 42 "0 0 1"
CTRL_PROJ="$WORK/ta$(printf '\t')b"
mkdir -p "$CTRL_PROJ/tree"
echo x >"$CTRL_PROJ/tree/one"
printf '%s\n' '{"containerTrees":["tree"]}' >"$CTRL_PROJ/opk.json"
RD_OPK="$STUB"
: >"$CALLS"
printf 'y\n' >"$WORK/ans"
# answer file on purpose (#348 b B2): under gate deletion the prompt
# would read this y and invoke the stub -- the CALLS pin can only
# discriminate when a yes is actually on offer
rc_doctor_ans "fix on a root with a control byte -> rc 64" 64 "$WORK/ans" fix "$CTRL_PROJ"
grep_last_out "control-char rejection row" grep -qF "contains control characters"
[ ! -s "$CALLS" ] &&
    pass "control-byte root: gate rejects before the prompt (y on offer)" ||
    fail "control-byte root: gate rejects before the prompt (y on offer)"
rc_doctor "scan on the same root still runs (no fix gate there)" 1 "$CTRL_PROJ"
grep_last_out "scan on ctrl root still classifies" grep -qF "entries at-risk"

# --dry-run passthrough: handover receives the flag, no prompt, rc stays
# the scan verdict (findings remain)
atrisk_setup
RD_OPK="$STUB"
: >"$CALLS"
rc_doctor "fix --dry-run: findings keep rc 1" 1 fix "$PROJ" --dry-run
grep_last_out "dry-run section shown" grep -qF "dry run (nothing is changed)"
grep_last_out "would-run row names the command" grep -qF "would run: opk handover opencode"
grep_last_out "handover dry plan passed through" grep -qF "stub handover ran: handover opencode $PROJ/tree --dry-run"
if printf '%s' "$_rd_out" | grep -qF "? [y/N]"; then
    fail "dry run prompts nothing"
else
    pass "dry run prompts nothing"
fi
grep -qxF "handover opencode $PROJ/tree --dry-run" "$CALLS" &&
    pass "stub argv carries --dry-run" ||
    fail "stub argv carries --dry-run ($(cat "$CALLS" 2>/dev/null))"

# walk-up in fix mode (#353): candidate row, prompt and the handover
# OPERAND must all answer the DISCOVERED root -- invoked from a subdir,
# the stub argv carries the project root's absolute tree path, never an
# invocation-dir-relative one (the discrimination: $PROJ/sub/tree would
# mean the tree paths resolved against the wrong root)
atrisk_setup
mkdir -p "$PROJ/sub"
: >"$CALLS"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(
    cd "$PROJ/sub" &&
        OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="$STUB" \
            NO_COLOR=1 setsid sh "$DOCTOR" fix <"$WORK/ans" 2>&1
)" || _rd_rc=$?
[ "$_rd_rc" = 1 ] &&
    pass "fix via walk-up runs the stub (rc 1: tree stays at-risk)" ||
    fail "fix via walk-up runs the stub (rc 1: tree stays at-risk, rc $_rd_rc)"
printf '%s' "$_rd_out" | grep -qF "root via       walk-up from $PROJ/sub" &&
    pass "fix header reports the discovered root" ||
    fail "fix header reports the discovered root"
printf '%s' "$_rd_out" | grep -qF "running: opk handover opencode '<project-tree>'" &&
    pass "running row carries the placeholder, never the discovered-root path (#954)" ||
    fail "running row carries the placeholder, never the discovered-root path (#954)"
grep -qxF "handover opencode $PROJ/tree" "$CALLS" &&
    pass "handover operand built from the discovered root" ||
    fail "handover operand built from the discovered root ($(cat "$CALLS" 2>/dev/null))"

# fail-loud pin (L1): a handover whose dry run fails must be SEEN
RD_OPK="$STUB_FAIL"
rc_doctor "fix --dry-run, failing handover -> rc 1 with error row" 1 fix "$PROJ" --dry-run
grep_last_out "dry-run failure row" grep -qF "dry run failed for 'tree'"

# hostile root (#954): an apostrophe in the project root is ext4-legal
# and no doctor root gate refuses quotes (#348 a C3 refuses control
# bytes only) -- the paste-me rows must carry the '<project-tree>'
# placeholder, never the interpolated path, while the handover OPERAND
# stays the full real path (execution is argv, never the printed
# line). The payload shape follows the #942 drive: a semicolon +
# touch marker rides the root name, so the OLD interpolated row, once
# pasted, executes it.
atrisk_setup
HOS_PROJ="$WORK/john's-proj; touch $WORK/mark954; #"
mkdir -p "$HOS_PROJ/tree"
echo x >"$HOS_PROJ/tree/one"
printf '%s\n' '{"containerTrees":["tree"]}' >"$HOS_PROJ/opk.json"
RD_OPK="$STUB"
: >"$CALLS"
rc_doctor "hostile root, fix --dry-run: rc 1 (findings remain)" 1 fix "$HOS_PROJ" --dry-run
grep_last_out "hostile root: would-run row carries the placeholder" \
    grep -qF "would run: opk handover opencode '<project-tree>' --dry-run"
if printf '%s' "$_rd_out" | grep -qF "opencode '$WORK"; then
    fail "hostile root: no paste-me row may interpolate the root into quotes (#954)"
else
    pass "hostile root: no paste-me row interpolates the root into quotes (#954)"
fi
grep -qxF "handover opencode $HOS_PROJ/tree --dry-run" "$CALLS" &&
    pass "hostile root: stub argv carries the full real tree path" ||
    fail "hostile root: stub argv carries the full real tree path ($(cat "$CALLS" 2>/dev/null))"
# Executed paste drive: extract the printed row exactly as an operator
# would, paste it (sh) under a PATH that knows touch and nothing else,
# and prove the payload never runs. The OLD interpolation spelling,
# pasted the same way, MUST create the marker -- the drive's red leg
# (L4 arm discrimination: without this leg a vacuous row cannot tell
# inert from broken).
HOSBIN="$WORK/hos954-bin"
mkdir -p "$HOSBIN"
# The stub PATH carries ONLY sh + touch: `opk` stays absent (a pasted
# row dies on it loudly, exactly the operator's shape) and nothing else
# of the host is reachable from the pasted line. sh must be IN the stub
# PATH: an assignment-prefix PATH applies to the lookup of the command
# itself (measured: sh not found, rc 127, no marker).
# The lookups are guarded loud (hostile_stdio_python precedent,
# lib/harness.sh): an empty command -v substitution would make ln fail
# rc!=0 and set -e would abort the suite mid-run with no counted FAIL
# row. touch/sh are POSIX-essential -- the skip arm is the L4-b mark,
# never a silent degradation (#956 a A2).
_hos_touch="$(command -v touch)" || _hos_touch=""
_hos_sh="$(command -v sh)" || _hos_sh=""
if [ -n "$_hos_touch" ] && [ -n "$_hos_sh" ]; then
    ln -s "$_hos_touch" "$HOSBIN/touch"
    ln -s "$_hos_sh" "$HOSBIN/sh"
    HOS_DRIVE_OK=1
else
    HOS_DRIVE_OK=0
    fail "paste drive legs skipped: touch/sh not resolvable on PATH (environment-dependent, L4-b mark)"
fi
if [ "$HOS_DRIVE_OK" = 1 ]; then
    _row="$(printf '%s\n' "$_rd_out" | sed -n 's/^[[:space:]]*would run: //p' | head -n 1)"
    if [ -n "$_row" ]; then
        pass "paste drive: the would-run row was extracted"
    else
        fail "paste drive: the would-run row was not found in the output"
    fi
    printf '%s\n' "$_row" >"$WORK/newrow954"
    # Byte-faithful control: the historical row interpolated $_fx_abs, the
    # TREE abs path (doctor-core.sh DOCTOR_TREE = root + "/" + rel), so the
    # replay embeds "$HOS_PROJ/tree", not the bare root (#956 a A1).
    printf '%s\n' "opk handover opencode '$HOS_PROJ/tree' --dry-run" >"$WORK/oldrow954"
    # rc capture before branching (#520 a A1): `opk` itself is not on the
    # stub PATH and dies 127 -- under set -e the raw run would abort the
    # suite before the marker assertions render (#676 class). The MARKER
    # is the assertion, the rc is not. Each paste asserts IMMEDIATELY
    # after its own run -- the old-shape leg's marker must never bleed
    # into the placeholder leg's verdict.
    _nprc=0
    PATH="$HOSBIN" sh "$WORK/newrow954" >/dev/null 2>&1 || _nprc=$?
    [ ! -e "$WORK/mark954" ] &&
        pass "paste drive: the placeholder row runs no payload (no marker, paste rc $_nprc)" ||
        fail "paste drive: the placeholder row must run no payload (paste rc $_nprc, marker exists)"
    _oprc=0
    PATH="$HOSBIN" sh "$WORK/oldrow954" >/dev/null 2>&1 || _oprc=$?
    [ -e "$WORK/mark954" ] &&
        pass "paste drive: the old interpolation shape WOULD run the payload (marker leg, paste rc $_oprc)" ||
        fail "paste drive: the old-shape leg failed to create the marker (drive does not discriminate, paste rc $_oprc)"
    rm -rf "${HOSBIN:?}"
fi
# Source pins (#954, the #942 discipline): both paste-me rows carry the
# placeholder (exact count 2), and the interpolated spelling is GONE
# (check_absent fails loud on grep death, not silently absent).
_fx_ph=$(live_src "$DOCTOR_CORE" | grep -cF "handover opencode '<project-tree>'") || _fx_ph=0
if [ "${_fx_ph:-0}" = "2" ]; then
    pass "both doctor fix paste-me rows carry the placeholder (${_fx_ph:-0} of 2) (#954)"
else
    fail "doctor fix paste-me rows must carry the placeholder (found ${_fx_ph:-0} of 2) (#954)"
fi
check_absent "doctor fix rows must not interpolate _fx_abs into printed quotes (#954)" \
    "$DOCTOR_CORE" -F "handover opencode '\$_fx_abs'"

# interactive: answer y -> stub runs, re-check happens, honest rc (the
# noop stub heals nothing, so the tree stays at-risk)
atrisk_setup
RD_OPK="$STUB"
: >"$CALLS"
printf 'y\n' >"$WORK/ans"
rc_doctor_ans "fix, answer y, noop stub: honest rc 1" 1 "$WORK/ans" fix "$PROJ"
grep_last_out "prompt shape [y/N] (default n)" grep -qF "? [y/N]"
grep_last_out "running row" grep -qF "running: opk handover opencode"
grep_last_out "re-check section after executed fix" grep -qF "re-check after handover"
grep -qxF "handover opencode $PROJ/tree" "$CALLS" &&
    pass "confirmed answer runs handover (no --dry-run)" ||
    fail "confirmed answer runs handover (no --dry-run) ($(cat "$CALLS" 2>/dev/null))"

# interactive: Enter declines (default n) -- nothing runs
: >"$CALLS"
printf '\n' >"$WORK/ans"
rc_doctor_ans "fix, Enter (default n): rc 1, nothing runs" 1 "$WORK/ans" fix "$PROJ"
grep_last_out "skipped row" grep -qF "skipped 'tree'"
[ ! -s "$CALLS" ] &&
    pass "declined: handover never invoked" ||
    fail "declined: handover never invoked ($(cat "$CALLS" 2>/dev/null))"

# interactive: padded ' y' is an explicit yes (ui_confirm trims)
: >"$CALLS"
printf ' y\n' >"$WORK/ans"
rc_doctor_ans "fix, padded ' y': explicit yes" 1 "$WORK/ans" fix "$PROJ"
grep -qxF "handover opencode $PROJ/tree" "$CALLS" &&
    pass "padded y runs the handover" ||
    fail "padded y runs the handover"

# re-check + counter reset: the stub REMOVES the tree (the one heal a
# non-root sandbox can perform) -> the re-check reports it missing and
# the verdict flips rc 1 -> 2. Without the reset the first pass's alert
# would survive and keep rc 1 -- this pin discriminates both.
: >"$CALLS"
printf 'y\n' >"$WORK/ans"
RD_OPK="$STUB_RM"
rc_doctor_ans "fix, answer y, healing stub: re-check flips rc 1 -> 2" 2 "$WORK/ans" fix "$PROJ"
grep_last_out "re-check reports the removed tree" grep -qF "declared but missing"
if printf '%s' "$_rd_out" | grep -qF "nothing to fix"; then
    fail "post-fix run does not claim 'nothing to fix'"
else
    pass "post-fix run does not claim 'nothing to fix'"
fi

# failing handover: error row + re-check + rc 1
atrisk_setup
RD_OPK="$STUB_FAIL"
printf 'y\n' >"$WORK/ans"
rc_doctor_ans "fix, answer y, failing handover -> rc 1" 1 "$WORK/ans" fix "$PROJ"
grep_last_out "handover failure row" grep -qF "handover failed for 'tree'"
grep_last_out "re-check runs after failure too" grep -qF "re-check after handover"
# (#370 a C5): the failure must survive the re-check's counter reset --
# the header's rc contract promises rc 1 on a failed handover even when
# the post-failure re-scan would read green. The bad row is the trace;
# a green re-scan cannot swallow it (sandbox note at the stub block:
# the rc-0-despite-failure variant needs a real ownership transition
# and stays e2e territory -- this pin holds the row the rc gate keys on).
grep_last_out "C5: failed-handover row survives the counter reset" \
    grep -qF "a handover failed this run"

# two candidates, y then n: fd-3 loop discipline (a loop reading stdin
# would eat the answer lines as candidates) and per-tree prompts
atrisk_setup
mkdir -p "$PROJ/second"
echo z >"$PROJ/second/file"
policy '{"containerTrees":["tree","second"]}'
RD_OPK="$STUB"
: >"$CALLS"
printf 'y\nn\n' >"$WORK/ans"
rc_doctor_ans "two candidates, y then n: rc 1" 1 "$WORK/ans" fix "$PROJ"
grep -qxF "handover opencode $PROJ/tree" "$CALLS" &&
    pass "first candidate handed over" ||
    fail "first candidate handed over ($(cat "$CALLS" 2>/dev/null))"
if grep -qF "$PROJ/second" "$CALLS"; then
    fail "declined candidate not handed over"
else
    pass "declined candidate not handed over"
fi
grep_last_out "second candidate's skip row" grep -qF "skipped 'second'"

# healthy project: nothing to fix, rc 0, stub never called
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
mkproj
policy '{"containerTrees":["tree"]}'
RD_OPK="$STUB"
: >"$CALLS"
rc_doctor "healthy project, fix: rc 0" 0 fix "$PROJ"
grep_last_out "nothing-to-fix row" grep -qF "nothing to fix"
[ ! -s "$CALLS" ] &&
    pass "healthy: handover never invoked" ||
    fail "healthy: handover never invoked"

# warnings-only finding (missing tree): no unambiguous remedy, no offer
policy '{"containerTrees":["not/cloned/yet"]}'
rc_doctor "missing tree, fix: rc 2, nothing offered" 2 fix "$PROJ"
grep_last_out "nothing-to-fix row (warn class has no remedy)" grep -qF "nothing to fix"
if printf '%s' "$_rd_out" | grep -qF "? [y/N]"; then
    fail "warn class never prompts"
else
    pass "warn class never prompts"
fi

# dispatcher resolution failure: loud, rc 1 (L1 probe pin)
RD_OPK="$WORK/no-such-opk"
rc_doctor "fix without a dispatcher -> rc 1" 1 fix "$PROJ"
grep_last_out "dispatcher error row" grep -qF "cannot find the opk dispatcher"
RD_OPK=""

# source-shape pins (comment-strip rider per conventions.md, "Source-
# counting pins"): the C1 trap and the S5 belt are defense-in-depth
# shapes whose failure paths a unit fixture cannot reach cheaply (the
# python gate fires first; a deterministic mid-scan SIGINT fixture is
# the pin-cost-budget class) — pinned stripped so commented-out
# constructs cannot satisfy them. The belt conjuncts pin three
# distinctive fragments spanning the case line START-to-END, so every
# arm is covered (#344 b R1: the former `grep -qF '.'` was vacuous —
# any period matched; #344 c Q1: the b-wave fragments left the
# absolute and backslash arms unpinned — mutation-verified in the
# round-b/c reviews, records on this PR's timeline)
live_src "$DOCTOR_CORE" | grep -qF "trap '_doctor_cleanup; exit 1' INT TERM" &&
    live_src "$DOCTOR_CORE" | grep -qF 'trap _doctor_cleanup EXIT' &&
    pass "signal handlers exit (#344 a C1 house shape, stripped source)" ||
    fail "signal handlers exit (#344 a C1 house shape, stripped source)"
live_src "$DOCTOR_CORE" | grep -qF '/* | */ | . | ./* | .. | ../* | ' &&
    live_src "$DOCTOR_CORE" | grep -qF '*/. | */./* | */.. | */../* | ' &&
    live_src "$DOCTOR_CORE" | grep -qF '*//* | *\\*)' &&
    pass "belt case pinned end-to-end: absolute, trailing/dot/dotdot/empty forms, backslash (#344 a S5 + b R1 + c Q1)" ||
    fail "belt case pinned end-to-end: absolute, trailing/dot/dotdot/empty forms, backslash (#344 a S5 + b R1 + c Q1)"

# --- 7. detect mode (issue #352 / #313 phase 3) -------------------------------------
# Two fixture classes cover both evidence arms without root:
#   A  daemon=root, the test uid mapped as subuid -> every test-owned
#      entry is S-class (subuid twin) evidence, wherever it sits
#   B  daemon=the test user -> test-owned entries are D-class and count
#      ONLY on git-ignored paths (git repo fixture, check-ignore live);
#      the S arm is empty (nothing else can own files in the sandbox)
# The mixed-owner class needs unmapped owners next to evidence -- only
# the privileged e2e lane can build that (same sandbox limit as the fix
# heal path, section 6).
CONF_ME="$WORK/install-me.conf"
printf 'OPENCODE_USER=%s\nVERSION=9.9.9\n' "$(id -un)" >"$CONF_ME"

detproj() { # git repo: ignored build/ with outputs, tracked src/
    rm -rf "$PROJ"
    mkdir -p "$PROJ"
    git init -q "$PROJ"
    # #653 W1: the git-heal section's drift rows are counted warns, so
    # the fixture's .git carries the healed shape (sticky bit, 644
    # config, 755 hooks) — a kit-managed project's repo is healed, and
    # the detect legs below keep their no-findings rc-0 semantics.
    # #840: the healed shape now includes the armed birth net (the
    # gitdir-ACLs absence row is a counted warn too); best-effort — a
    # host without acl tools renders no row either (the getfacl gate).
    chmod +t "$PROJ/.git"
    chmod 644 "$PROJ/.git/config"
    chmod 755 "$PROJ/.git/hooks"
    setfacl -d -m "g:$(id -gn):rwx" "$PROJ/.git" 2>/dev/null || true
    printf 'build/\n' >"$PROJ/.gitignore"
    mkdir -p "$PROJ/build/out" "$PROJ/src"
    echo out >"$PROJ/build/out/app.min.css"
    echo s >"$PROJ/src/a.php"
}

# grammar: detect is a first-token subcommand; --dry-run is fix-only;
# the filesystem root is never a detect scan root
rc_doctor "detect --dry-run -> rc 64" 64 detect --dry-run
rc_doctor "detect with a flag -> rc 64" 64 detect --bogus
rc_doctor "detect with two roots -> rc 64" 64 detect "$PROJ" extra
rc_doctor "detect on / refused -> rc 64" 64 detect /

# fixture A: S evidence everywhere -> candidates build + src, root-level
# evidence (.gitignore) warns, EOF declines everything -> snippets, rc 1
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
detproj
rc_doctor "detect, S evidence, EOF: snippets + rc 1" 1 detect "$PROJ"
grep_last_out "candidate row (build)" grep -qF "candidate      build —"
grep_last_out "candidate row (src)" grep -qF "candidate      src —"
grep_last_out "consent prompt shape [y/N]" grep -qF "? [y/N]"
grep_last_out "declined snippet prints the entry" grep -qF '{"path": "build",'
grep_last_out "undeclared result row" grep -qF "left undeclared — snippets above"
grep_last_out "root-level evidence warns" grep -qF "sit directly in the project root"
if [ -e "$PROJ/opk.json" ]; then
    fail "declined detect writes no opk.json"
else
    pass "declined detect writes no opk.json"
fi

# fixture A, consent y for both candidates -> opk.json written, valid,
# pretty-printed; the root-level evidence warn keeps rc at 2 (family
# contract: warnings never vanish because everything was declared)
detproj
printf 'y\ny\n' >"$WORK/ans"
rc_doctor_ans "detect, S evidence, y/y: written, rc 2 (root warn)" 2 "$WORK/ans" detect "$PROJ"
grep_last_out "declared result row" grep -qF "declared in opk.json — commit it"
grep -qF '"path": "build"' "$PROJ/opk.json" &&
    grep -qF '"path": "src"' "$PROJ/opk.json" &&
    pass "both consented candidates land in opk.json" ||
    fail "both consented candidates land in opk.json ($(cat "$PROJ/opk.json" 2>/dev/null))"
python3 -m json.tool "$PROJ/opk.json" >/dev/null 2>&1 &&
    pass "written opk.json is valid strict JSON" ||
    fail "written opk.json is valid strict JSON"
[ "$(python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])), indent=2))' "$PROJ/opk.json" 2>/dev/null)" \
    = "$(cat "$PROJ/opk.json")" ] &&
    pass "written opk.json is pretty-printed (indent 2)" ||
    fail "written opk.json is pretty-printed (indent 2)"

# fixture B: only D-on-ignored counts -- build is a candidate, the
# tracked src/ is NOT (the discrimination pin for the gitignore arm);
# the map's zero row must point at the DAEMON (the test user) or the
# unverified-range warn would color every rc in this fixture
rm -rf "$PROCFIX"
mkmap 42 "0 $CURUID 1"
detproj
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ]; then
    pass "detect, D evidence, EOF: rc 1 (build undeclared)"
else
    fail "detect, D evidence, EOF: rc 1 (build undeclared) (rc $_rd_rc)"
fi
printf '%s' "$_rd_out" | grep -qF "candidate      build —" &&
    pass "ignored build/ is a candidate" ||
    fail "ignored build/ is a candidate"
if printf '%s' "$_rd_out" | grep -qF "candidate      src —"; then
    fail "tracked src/ is no candidate (D evidence needs the ignore answer)"
else
    pass "tracked src/ is no candidate (D evidence needs the ignore answer)"
fi

# fixture B, consent -> written; re-run: the covered boundary is already
# declared, no candidate remains, rc 0 (no warns in this fixture)
detproj
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" <"$WORK/ans" 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 0 ] &&
    pass "detect, D evidence, y: written, rc 0" ||
    {
        fail "detect, D evidence, y: written, rc 0 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }
printf '%s' "$_rd_out" | grep -qF "no container-write evidence found" &&
    fail "consented run reports its declaration" ||
    pass "consented run reports its declaration"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 0 ] &&
    pass "re-detect after declaring: rc 0" ||
    {
        fail "re-detect after declaring: rc 0 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }
printf '%s' "$_rd_out" | grep -qF "already declared (via build)" &&
    pass "covered boundary shows as already declared" ||
    fail "covered boundary shows as already declared"

# walk-up in detect mode (#353): invoked from a SUBDIR, detect answers
# the discovered root -- the parent policy's declaration covers the
# evidence boundary. Without the walk-up the run would scan src/ alone
# and read "no container-write evidence found" (v1 shape) -- the
# already-declared row is the discrimination
rm -rf "$PROCFIX"
mkmap 42 "0 $CURUID 1"
detproj
printf '{"version":1,"containerTrees":[{"path":"build","note":"outputs"}]}\n' \
    >"$PROJ/opk.json"
_rd_rc=0
_rd_out="$(
    cd "$PROJ/src" &&
        OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
            NO_COLOR=1 setsid sh "$DOCTOR" detect </dev/null 2>&1
)" || _rd_rc=$?
[ "$_rd_rc" = 0 ] &&
    pass "detect via walk-up: covered evidence, rc 0" ||
    {
        fail "detect via walk-up: covered evidence, rc 0 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }
printf '%s' "$_rd_out" | grep -qF "root via       walk-up from $PROJ/src" &&
    pass "detect header reports the discovered root" ||
    fail "detect header reports the discovered root"
printf '%s' "$_rd_out" | grep -qF "already declared (via build)" &&
    pass "parent declarations cover the boundary from a subdir" ||
    fail "parent declarations cover the boundary from a subdir"

# detect's WRITE answers the discovered root too (#353): a candidate
# consented from a subdir lands in the PARENT's opk.json -- and never
# creates one in the invocation dir (the discrimination: v1 strict-cwd
# would write src/opk.json)
rm -rf "$PROCFIX"
mkmap 42 "0 $CURUID 1"
detproj
printf '{"version":1,"containerTrees":[{"path":"src","note":"human"}]}\n' \
    >"$PROJ/opk.json"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(
    cd "$PROJ/src" &&
        OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
            NO_COLOR=1 setsid sh "$DOCTOR" detect <"$WORK/ans" 2>&1
)" || _rd_rc=$?
[ "$_rd_rc" = 0 ] &&
    pass "detect write via walk-up: rc 0" ||
    {
        fail "detect write via walk-up: rc 0 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }
grep -qF '"path": "build"' "$PROJ/opk.json" &&
    grep -qF '"path": "src"' "$PROJ/opk.json" &&
    pass "consented entry lands in the PARENT's opk.json" ||
    fail "consented entry lands in the PARENT's opk.json ($(cat "$PROJ/opk.json" 2>/dev/null))"
[ ! -e "$PROJ/src/opk.json" ] &&
    pass "no opk.json appears in the invocation dir" ||
    fail "no opk.json appears in the invocation dir"

# no evidence at all (fixture B, no ignored paths): rc 0
rm -rf "$PROJ"
mkdir -p "$PROJ/src"
echo s >"$PROJ/src/a.php"
git init -q "$PROJ"
# #653 W1: healed .git shape — see detproj's comment (the #840 birth
# net included, same best-effort note).
chmod +t "$PROJ/.git"
chmod 644 "$PROJ/.git/config"
chmod 755 "$PROJ/.git/hooks"
setfacl -d -m "g:$(id -gn):rwx" "$PROJ/.git" 2>/dev/null || true
rd2() { # detect run with the daemon=me fixture
    _rd_rc=0
    _rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
        NO_COLOR=1 setsid sh "$DOCTOR" "$@" </dev/null 2>&1)" || _rd_rc=$?
}
rd2 detect "$PROJ"
[ "$_rd_rc" = 0 ] && printf '%s' "$_rd_out" | grep -qF "no container-write evidence found" &&
    pass "no evidence -> rc 0, honest empty result" ||
    fail "no evidence -> rc 0, honest empty result (rc $_rd_rc)"

# append to an EXISTING policy: version, unknown keys and the existing
# entry survive, the new entry joins the array
detproj
printf '{"version":1,"futureKey":true,"containerTrees":[{"path":"legacy","note":"kept"}]}\n' \
    >"$PROJ/opk.json"
mkdir -p "$PROJ/legacy"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" <"$WORK/ans" 2>&1)" || _rd_rc=$?
python3 - "$PROJ/opk.json" <<'PYEOF' && pass "existing policy survives an append (version, keys, entry)" ||
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["version"] == 1
assert doc["futureKey"] is True
paths = [e["path"] for e in doc["containerTrees"]]
assert paths == ["legacy", "build"], paths
PYEOF
    fail "existing policy survives an append (version, keys, entry) ($(cat "$PROJ/opk.json"))"

# symlinked opk.json: the writer refuses loudly (the 0.0.39g S2 class)
detproj
printf '{"containerTrees":[]}\n' >"$WORK/real-pol.json"
ln -s "$WORK/real-pol.json" "$PROJ/opk.json"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" <"$WORK/ans" 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "is a symlink — not writing" &&
    pass "symlinked opk.json -> refuse write, rc 1" ||
    {
        fail "symlinked opk.json -> refuse write, rc 1 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }

# unwritable project root: the temp file cannot be created -- loud, rc 1
detproj
chmod 555 "$PROJ"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" OPK_DOCTOR_OPK="" \
    NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" <"$WORK/ans" 2>&1)" || _rd_rc=$?
chmod 755 "$PROJ"
[ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "cannot create a temp file" &&
    pass "unwritable root -> loud failure, rc 1" ||
    {
        fail "unwritable root -> loud failure, rc 1 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }

# unreadable mode of an EXISTING opk.json (#370 a C8): the stat failure
# used to leave the mode variable empty -- chmod "" failed warn-only
# and opk.json landed with mktemp's 0600. Fail loud instead (stat
# shadowed on PATH; only doctor's mode read calls it in this run).
NOSTAT="$WORK/nostat-bin"
mkdir -p "$NOSTAT"
printf '#!/bin/sh\nexit 1\n' >"$NOSTAT/stat"
chmod +x "$NOSTAT/stat"
detproj
printf '{"containerTrees":[]}\n' >"$PROJ/opk.json"
printf 'y\n' >"$WORK/ans"
_rd_rc=0
_rd_out="$(PATH="$NOSTAT:$PATH" OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
    OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" <"$WORK/ans" 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF "cannot read the mode of the existing opk.json"; then
    pass "C8: stat failure on existing opk.json -> loud rc 1"
else
    fail "C8: stat failure on existing opk.json -> loud rc 1 (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi
if printf '%s' "$_rd_out" | grep -qF "candidates above stay valid"; then
    pass "C8: the refusal keeps the candidates recoverable"
else
    fail "C8: the refusal keeps the candidates recoverable"
fi

# git unavailable (broken stub): the ignore answers are gone, D evidence
# cannot be verified -- warn row, not silence; S evidence would still
# work (fixture A would find its candidates without any ignore answers)
NOGIT="$WORK/nogit-bin"
mkdir -p "$NOGIT"
printf '#!/bin/sh\nexit 128\n' >"$NOGIT/git"
chmod +x "$NOGIT/git"
detproj
_rd_rc=0
_rd_out="$(PATH="$NOGIT:$PATH" OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
    OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
[ "$_rd_rc" = 2 ] && printf '%s' "$_rd_out" | grep -qF "git ignore answers unavailable" &&
    printf '%s' "$_rd_out" | grep -qF "only subuid-owner evidence is used" &&
    pass "git unavailable -> warn row + consequence, rc 2" ||
    {
        fail "git unavailable -> warn row + consequence, rc 2 (rc $_rd_rc)"
        echo "        output: $_rd_out"
    }

# git failing WITH a diagnosis (#370 a C2): check-ignore's stderr used
# to land in an unread-back file -- dubious ownership's remedy never
# reached the row. The first stderr line surfaces sanitized instead.
DUBGIT="$WORK/dubious-bin"
mkdir -p "$DUBGIT"
{
    echo '#!/bin/sh'
    echo "printf 'fatal: detected dubious ownership in repository at %s\\n' \"\$2\" >&2"
    echo 'exit 128'
} >"$DUBGIT/git"
chmod +x "$DUBGIT/git"
_rd_rc=0
_rd_out="$(PATH="$DUBGIT:$PATH" OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
    OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 2 ] &&
    printf '%s' "$_rd_out" | grep -qF "git said: fatal: detected dubious ownership"; then
    pass "C2: git's stderr diagnosis surfaces in the fallback row"
else
    fail "C2: git's stderr diagnosis surfaces in the fallback row (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# #1060: the fallback row's strip is the C0+DEL family range -- the
# bytewise C1 extension it replaced eats UTF-8 trail bytes (U+00DF =
# c3 9f leaves a lone invalid c3), corrupting every multibyte message.
# The stub's stderr carries a real szlig (printf octal escapes, the
# suite's umlaut-fixture idiom); the row must surface it intact.
MBGIT="$WORK/mbgit-bin"
mkdir -p "$MBGIT"
{
    echo '#!/bin/sh'
    echo "printf 'fatal: dubious ownership at stra\\303\\237e path\\n' >&2"
    echo 'exit 128'
} >"$MBGIT/git"
chmod +x "$MBGIT/git"
_rd_rc=0
_rd_out="$(PATH="$MBGIT:$PATH" OPK_INSTALL_CONF="$CONF_ME" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
    OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 2 ] &&
    printf '%s' "$_rd_out" | grep -qF "$(printf 'git said: fatal: dubious ownership at stra\303\237e path')"; then
    pass "1060: multibyte survives the fallback row strip (C0+DEL family range)"
else
    fail "1060: multibyte survives the fallback row strip (C0+DEL family range) (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# unusable path forms are dropped at classify time (charset belt): a
# single-quote directory and a non-ASCII directory are evidence-class S
# (fixture A) but never a candidate; the drop count warns under the
# honest label (#356 a A1: non-ASCII is not "control/shell").
# The fixture build stays ungated: the 7a/D1 arms behind this block
# inherit the $PROCFIX map built here (they carry no mkmap of their
# own). Root-hermetic (#859): root reads through 000, the
# drop/incomplete geometry changes — the run and its pins are
# uid-gated with a disclosed skip.
rm -rf "$PROCFIX"
mkmap 42 "0 0 1" "1 $CURUID 65536"
detproj
mkdir -p "$PROJ/qu'ote" "$PROJ/locked"
echo q >"$PROJ/qu'ote/file"
echo l >"$PROJ/locked/file"
mkdir -p "$PROJ/$(printf '\303\234ber')" # non-ASCII (UTF-8 umlaut) dir
echo u >"$PROJ/$(printf '\303\234ber')/file"
if [ "$(id -u)" != 0 ]; then
    chmod 000 "$PROJ/locked"
    rc_doctor "detect drops unusable paths, keeps working ones (rc 1)" 1 detect "$PROJ"
    grep_last_out "drop-count warn row" grep -qF "entries dropped — unusable path forms"
    _drop_label="non-ASCII, control or shell-significant characters"
    grep_last_out "drop label names non-ASCII honestly (#356 a A1)" grep -qF "$_drop_label"
    grep_last_out "incomplete-walk warn row" grep -qF "unreadable entries — evidence may be incomplete"
    if printf '%s' "$_rd_out" | grep -qF "qu'ote"; then
        fail "quoted dir never reaches a row"
    else
        pass "quoted dir never reaches a row"
    fi
    if printf '%s' "$_rd_out" | grep -q "$(printf '\303\234ber')"; then
        fail "non-ASCII dir never reaches a row"
    else
        pass "non-ASCII dir never reaches a row"
    fi
    chmod 755 "$PROJ/locked"
else
    echo "  pin skipped: detect locked-dir arm needs a non-root uid (root reads through 000) (#859)"
fi

# --- 7a. fix-wave pins (#356 a) ------------------------------------------------------
# D1: an EMPTY ignore-answer file voided the whole classification (the
# FNR==NR idiom mis-consumes dcls when file 1 is empty) -- every repo
# without ignored paths and every no-git fallback run read "no evidence"
# while S evidence existed. Two arms: nothing-ignored and broken git.
detproj
rm -f "${PROJ:?}/.gitignore" # a repo with NO ignore rules: check-ignore rc 1
rc_doctor "D1: nothing ignored, S evidence -> candidates (rc 1)" 1 detect "$PROJ"
grep_last_out "D1: candidate appears with an empty ignore set" grep -qF "candidate      build —"
grep_last_out "D1: second candidate appears too" grep -qF "candidate      src —"
# broken git + S evidence: the fallback warn row fires AND the
# subuid-evidence candidates still appear
_rd_rc=0
_rd_out="$(PATH="$NOGIT:$PATH" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
    OPK_DOCTOR_OPK="" NO_COLOR=1 setsid sh "$DOCTOR" detect "$PROJ" </dev/null 2>&1)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] &&
    printf '%s' "$_rd_out" | grep -qF "git ignore answers unavailable" &&
    printf '%s' "$_rd_out" | grep -qF "candidate      build —"; then
    pass "D1: no-git fallback keeps S-evidence candidates + warn row"
else
    fail "D1: no-git fallback keeps S-evidence candidates + warn row (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# B4: a detect root carrying control characters classifies nothing --
# refuse it loudly (64) like fix mode does for its TSV round-trip
TAB_PROJ="$WORK/ta$(printf '\t')b2"
mkdir -p "$TAB_PROJ/tree"
echo x >"$TAB_PROJ/tree/one"
rc_doctor "B4: control-char root refused for detect (rc 64)" 64 detect "$TAB_PROJ"
grep_last_out "B4: refusal row names the class" grep -qF "control characters or backslashes"
BS_PROJ="$WORK/bs\\root"
mkdir -p "$BS_PROJ/tree"
echo x >"$BS_PROJ/tree/one"
rc_doctor "B4: backslash root refused for detect (rc 64)" 64 detect "$BS_PROJ"
C1_PROJ="$WORK/c$(printf '\233')1"
mkdir -p "$C1_PROJ/tree"
echo x >"$C1_PROJ/tree/one"
rc_doctor "B4+a A1: C1-byte root refused for detect (rc 64)" 64 detect "$C1_PROJ"

# B1/B2 order pin: the [ -L ] gate must sit IMMEDIATELY before the
# chmod (the swapped-symlink window spans the python run), the mv gate
# (with the -d conjunct for the directory swap) after it -- line-order
# statics on comment-stripped source, the W1 precedent in
# test-kit-cli.sh. The mid-run swap itself is not fixture-able without
# window injection; the mechanism was mechanically verified in round a
# (verdicts-v1, reproduced by main on the verbatim awk).
_b1_gate=$(live_src "$DOCTOR_CORE" | grep -nF 'if [ -L "$_dt_tmp" ]; then' | head -1 | cut -d: -f1)
_b1_chmod=$(live_src "$DOCTOR_CORE" | grep -nF 'chmod "$_dt_mode" "$_dt_tmp"' | head -1 | cut -d: -f1)
_b1_mv=$(live_src "$DOCTOR_CORE" | grep -nF '[ ! -L "$_dt_tmp" ] && [ ! -L "$DOCTOR_ROOT/opk.json" ] && [ ! -d' | head -1 | cut -d: -f1)
if [ -n "$_b1_gate" ] && [ -n "$_b1_chmod" ] && [ -n "$_b1_mv" ] &&
    [ "$_b1_gate" -lt "$_b1_chmod" ] && [ "$_b1_chmod" -lt "$_b1_mv" ]; then
    pass "B1/B2: [ -L ] gate before chmod before the mv gate (with -d conjunct)"
else
    fail "B1/B2: [ -L ] gate before chmod before the mv gate (gate=$_b1_gate chmod=$_b1_chmod mv=$_b1_mv)"
fi

# --- 7b. fix-wave pins (#361) --------------------------------------------------------
# W1: the SINGLE-root workspace (scan/fix/detect) gets the same dead-
# workspace guard as the all block (#360 a F5): doctor is set -u only (no
# -e -- one failing tree must not kill the remaining verdicts), so an
# unchecked mktemp left WORK empty and every later path collapsed to a
# root-level literal (/ranges, /trees, /uids ...) instead of failing.
_rd_rc=0
_rd_out="$(
    TMPDIR="$WORK/single-no-tmpdir" OPK_INSTALL_CONF="$CONF" OPK_DOCTOR_PROC_ROOT="$PROCFIX" \
        NO_COLOR=1 setsid sh "$DOCTOR" "$PROJ" </dev/null 2>&1
)" || _rd_rc=$?
if [ "$_rd_rc" = 1 ] && printf '%s' "$_rd_out" | grep -qF "cannot create a temp dir"; then
    pass "#361: single-root mktemp failure -> loud rc 1"
else
    fail "#361: single-root mktemp failure -> loud rc 1 (rc $_rd_rc)"
    echo "        output: $_rd_out"
fi

# --- summary gate -----------------------------------------------------------------
echo ""
# --- #249 sweep floor: doctor's python decoders run isolated ----------------------
# (#448: the four sites moved with the sections into sh/doctor-core.sh --
# the pin rides the lib now, as does its exact-count twin in
# test-doctor-core.sh.)
_doc_pi=$(live_src "$DOCTOR_CORE" | grep -c 'python3 -I' || true)
if [ "${_doc_pi:-0}" -ge 4 ]; then
    echo "  ${GREEN}PASS${NC}  doctor's 4 python3 sites run -I ($_doc_pi found) (#249)"
    passed=$((passed + 1))
else
    echo "  ${RED}FAIL${NC}  doctor must run its python decoders with -I (found ${_doc_pi:-0}) (#249)"
    failures=$((failures + 1))
fi

# --- #946: readability joins in the resolver/source guards ------------------
# Construct pin over the shipped entry (root-independent): four
# resolver sites -- ui.sh, path-sane, doctor-core (two-message blocks:
# switch leg + if-leg each) and the fail-soft git-heal resolver
# (switch leg + source gate) -- contributing their switch and gate
# joins = 8 lines. LINE counting is the explicit per-pin decision (all
# sites single-join lines, 1:1 verified). A deletion of any single
# join drops the count and reds.
_dr946_pos="$(live_src "$DOCTOR" | grep -c '\[ -r "' || true)"
if [ "$_dr946_pos" -eq 8 ]; then
    pass "readability joins: all 8 doctor.sh resolver sites present (#946)"
else
    fail "readability joins: doctor.sh site count drifted (pos=$_dr946_pos want=8) (#946)"
fi

# --- #953: the unreadable-ui.sh arm renders through printf -------------------
# Construct leg (a revert of the row reds it): the printf call and the
# message fragment share the physical line. No behavioral twin exists
# for these rows — the resolver's `|| VAR=<deployed>` reassignment
# leaves no sandbox-legal seam (test-status.sh's #953 block documents
# the same constraint); the end-to-end proof for the shared row shape
# lives in test-kit-cli.sh's #953 dispatcher arm (script-relative
# LIBDIR, hostile dir name, dash).
live_src "$DOCTOR" | grep -F "printf" | grep -qF 'ui.sh exists but is not readable' &&
    pass "unreadable-ui.sh row renders through printf (#953)" ||
    fail "unreadable-ui.sh row must render through printf (#953)"

# --- #1076 pr 3: the pairing-guard literal rows -----------------------------
check_live "ui guard twin assigned (construct pin, #1076 pr 3)" \
    "$DOCTOR" -Fq '_dup_disp="$(printf'
check_live "ui guard row renders the twin (row pin, #1076 pr 3)" \
    "$DOCTOR" -Fq "function '\$_dup_disp' missing"
check_live "doctor-core guard twin assigned (construct pin, #1076 pr 3)" \
    "$DOCTOR" -Fq '_dpg_disp="$(printf'
check_live "doctor-core guard row renders the twin (row pin, #1076 pr 3)" \
    "$DOCTOR" -Fq "function '\$_dpg_disp' missing"

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}all doctor tests passed ($passed).${NC}"
exit 0
