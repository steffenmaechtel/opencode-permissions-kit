#!/bin/sh
# Unit tests for scripts/reviews-meta-aggregate.py: the aggregator behind
# the reviews-meta runs. Nine pins: (1) COMPAT — regenerating the frozen
# 2026-10-10 extraction data must reproduce its committed stats.json
# byte-for-byte (a schema/ordering drift in the aggregator would corrupt
# every future run's comparability); (2) PR-STEM ERA — the 2026-10-22
# corpus added pr-NNNNN stems (cases pr-00179+); grouping, ordering
# (version groups before PR groups, PR groups by number), and crossref
# edges must handle both eras; (3) LOCALE — batch IO pins utf-8, so a
# 7-bit-locale host survives a batch with raw non-ASCII (#513 A3);
# (4) PRINT — the console summary survives a non-ASCII PRINTED field
# under the same locale (#517 S1); (5) RECIPE — the reusable extract.py
# pins its text IO (#517 S2, source pins); (6) NORMALIZE — the
# 2026-11-25 M3 normalize step drops closing summaries in every era
# spelling and keeps ground-truth PR identity (#780 a B4/B1,
# execution pins over the real script); (7) STEM-GATE — a malformed
# batch stem dies with a named cause, never a bare traceback: string
# malformation is the live crash site (#826 B3), non-string batch stems
# coerce into the same named exit (#850 a C1), and the vgroup twin is
# defensive depth (#850 a C2); (8) STAGING — the stats.json write is
# staged (#997 B3): mode preservation, temp consumption, and a
# named-cause abort that leaves the previous stats.json intact;
# (9) STAGING FAILURE — the mid-dump death: with the temp already on
# disk, a dying dump must consume the temp (no leftover) and leave the
# previous stats.json byte-identical (#1191).
# Run: sh tests/unit/test-reviews-meta-aggregate.sh
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$REPO/scripts/reviews-meta-aggregate.py"
OLD_DATA="$REPO/internal/reviews-meta/2026-10-10/data"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$REPO/tests/unit/lib/harness.sh"

# Loud scratch guard (#441 a B1 / #454 a C1 class): the suite runs set -u
# only -- a failed work_new must abort instead of degenerating writes.
WORK="$(work_new /tmp/opencode-test-meta-aggregate.XXXXXX)" || {
    echo "reviews-meta aggregate tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# --- compat: frozen 2026-10-10 data regenerates identically -------------------
mkdir -p "$WORK/old"
cp "$OLD_DATA"/b*.json "$WORK/old/"
python3 "$SCRIPT" "$WORK/old" >/dev/null 2>&1
if cmp -s "$WORK/old/stats.json" "$OLD_DATA/stats.json"; then
    pass "2026-10-10 data regenerates its frozen stats.json byte-for-byte"
else
    fail "2026-10-10 regeneration differs from the frozen stats.json"
fi

# --- PR-stem era: synthetic two-era corpus ------------------------------------
mkdir -p "$WORK/new"
cat >"$WORK/new/b1.json" <<'EOF'
{
  "batch": "b1",
  "snapshots": [
    {
      "stem": "pr-00211a", "file": "synthetic", "date": "2026-10-20",
      "scope": "full", "reviewer": "GLM-5.3", "subject": "synthetic full pass",
      "stop_rule": "not_met",
      "stated_counts": {"HIGH": 1, "MED": 0, "LOW": 0, "INFO": 0},
      "findings": [
        {"id": "F1", "severity": "HIGH", "severity_inferred": false,
         "class": "race-toctou", "secondary_class": null, "area": "sh-lib",
         "provenance": "pre-existing", "summary": "synthetic leaf-only gate",
         "cross_refs": ["0.0.39h F2"], "status": "reported"},
        {"id": "F2", "severity": "INFO", "severity_inferred": false,
         "class": "claim-drift", "secondary_class": null, "area": "docs",
         "provenance": null, "summary": "synthetic same-case backref",
         "cross_refs": ["pr-00211 a F1"], "status": "reported"}
      ],
      "process_notes": []
    },
    {
      "stem": "0.0.47a", "file": "synthetic", "date": "2026-10-10",
      "scope": "wave", "reviewer": "GLM-5.3", "subject": "synthetic legacy wave",
      "stop_rule": "met",
      "stated_counts": {"HIGH": 0, "MED": 1, "LOW": 0, "INFO": 0},
      "findings": [
        {"id": "W1", "severity": "MED", "severity_inferred": false,
         "class": "silent-failure", "secondary_class": null, "area": "update.sh",
         "provenance": "wave-introduced", "summary": "synthetic swallowed error",
         "cross_refs": ["0.0.44a V2"], "status": "reported"}
      ],
      "process_notes": []
    }
  ],
  "resolutions": []
}
EOF
python3 "$SCRIPT" "$WORK/new" >/dev/null 2>&1

json_has() {
    python3 -c "
import json, sys
stats = json.load(open('$WORK/new/stats.json'))
expr = sys.argv[1]
sys.exit(0 if eval(expr) else 1)
" "$1"
}

check "PR stem groups by case (vgroup pr-00211 exists)" \
    json_has "'pr-00211' in stats['vgroup_order']"
check "legacy stem groups by version (vgroup 0.0.47 exists)" \
    json_has "'0.0.47' in stats['vgroup_order']"
check "version groups sort before PR groups" \
    json_has "stats['vgroup_order'] == ['0.0.47', 'pr-00211']"
check "the HIGH severity survives sev_norm into the class table" \
    json_has "stats['classes']['race-toctou']['sev'].get('HIGH') == 1"
check "cross-ref pr-00211 a F1 -> 0.0.39 counts as backward edge" \
    json_has "any(e['to_group'] == '0.0.39' for e in stats['crossref_backward'])"
check "legacy -> legacy edge recorded (0.0.47 stem, 0.0.44 target)" \
    json_has "any(e['from_group'] == '0.0.47' and e['to_group'] == '0.0.44' for e in stats['crossref_edges'])"
check "same-case ref is an edge (pr-00211 -> pr-00211)" \
    json_has "any(e['from_group'] == 'pr-00211' and e['to_group'] == 'pr-00211' for e in stats['crossref_edges'])"
check "same-case ref is NOT a backward edge" \
    json_has "not any(e['from_group'] == 'pr-00211' and e['to_group'] == 'pr-00211' for e in stats['crossref_backward'])"

# --- #513 A3: locale-hardened batch IO (utf-8 pinned) --------------------------
# The #485 F22 / #510 locale class as it remained at this script
# (beyond #510's sh-lib sweep scope): json.load(open(f)) and the
# stats.json write rode the locale codec, so a 7-bit-locale host
# (LC_ALL=C with the PEP 538/540 escapes disabled, #510's measured
# trigger) died reading any batch with raw non-ASCII (an em-dash in a
# summary) as a UnicodeDecodeError. Both opens pin utf-8 now, like
# scripts/gen-rules-index.py. Load-bearing per the #510 convention:
# control arm first, then the unpinned read shape must die on the exact
# fixture (non-vacuity proof), then the aggregator must survive it.
# The fixture writer emits RAW em-dash bytes (ensure_ascii=False) — a
# JSON \u2014 escape is ASCII on the wire and never exercises the
# locale decode.
HSP="$(hostile_stdio_python)" || {
    echo "reviews-meta aggregate tests: hostile-locale bin setup failed" >&2
    exit 1
}
check "control arm: 7-bit hostility effective (#513 A3)" \
    hostile_stdio_control "$HSP"
mkdir -p "$WORK/loc"
python3 - "$WORK/loc/b1.json" <<'PY'
import json, sys
em = chr(0x2014)  # em-dash, written as raw UTF-8 below
batch = {
    "batch": "b1",
    "snapshots": [{
        "stem": "0.0.47a", "file": "synthetic", "date": "2026-10-10",
        "scope": "wave", "reviewer": "GLM-5.3",
        "subject": "em" + em + "dash run", "stop_rule": "met",
        "stated_counts": {"HIGH": 0, "MED": 0, "LOW": 0, "INFO": 1},
        "findings": [{
            "id": "L1", "severity": "INFO", "severity_inferred": False,
            "class": "claim-drift", "secondary_class": None, "area": "docs",
            "provenance": None, "summary": "em" + em + "dash",
            "cross_refs": [], "status": "reported"}],
        "process_notes": []}],
    "resolutions": [],
}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(batch, f, ensure_ascii=False, indent=1)
    f.write("\n")
PY
if PATH="$HSP:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 \
    PYTHONIOENCODING=ascii python3 -c 'import json,sys; json.load(open(sys.argv[1]))' \
    "$WORK/loc/b1.json" >/dev/null 2>&1; then
    fail "unpinned json.load(open(f)) must die on the em-dash batch under the hostile locale (#513 A3)"
else
    pass "unpinned json.load(open(f)) dies on the em-dash batch under the hostile locale (#513 A3)"
fi
_A3_RC=0
PATH="$HSP:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 \
    PYTHONIOENCODING=ascii python3 "$SCRIPT" "$WORK/loc" >/dev/null 2>&1 || _A3_RC=$?
check "aggregator reads the em-dash batch and writes stats under the hostile locale (#513 A3)" \
    [ "$_A3_RC" -eq 0 ]
check "hostile-locale stats.json groups the batch stem (#513 A3)" \
    grep -q '"0.0.47"' "$WORK/loc/stats.json"

# --- #517 S1: locale-hardened console summary -----------------------------------
# PR #515 round a S1 (deferred to #517): the console summary printed
# batch-derived values (areas, class names, reviewer keys) with no
# stdout pin — a 7-bit-locale host died at the print AFTER writing a
# correct stats.json (rc!=0 despite correct output). The guard now
# reconfigures stdout like jsonc-parser.py. The stdout death control is
# hostile_stdio_control above (it IS the non-ASCII stdout write probe).
# Fixture: the em-dash rides a PRINTED field (area) — the #513 A3
# fixture deliberately keeps printed fields ASCII, so only this
# fixture drives the print arm.
mkdir -p "$WORK/pr"
python3 - "$WORK/pr/b1.json" <<'PY'
import json, sys
em = chr(0x2014)  # em-dash in a PRINTED field (area) — raw UTF-8 below
batch = {
    "batch": "b1",
    "snapshots": [{
        "stem": "0.0.47a", "file": "synthetic", "date": "2026-10-10",
        "scope": "wave", "reviewer": "GLM-5.3",
        "subject": "print-arm run", "stop_rule": "met",
        "stated_counts": {"HIGH": 0, "MED": 0, "LOW": 0, "INFO": 1},
        "findings": [{
            "id": "P1", "severity": "INFO", "severity_inferred": False,
            "class": "claim-drift", "secondary_class": None,
            "area": "docs" + em + "internal", "provenance": None,
            "summary": "print arm", "cross_refs": [],
            "status": "reported"}],
        "process_notes": []}],
    "resolutions": [],
}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(batch, f, ensure_ascii=False, indent=1)
    f.write("\n")
PY
_S1_RC=0
PATH="$HSP:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 \
    PYTHONIOENCODING=ascii python3 "$SCRIPT" "$WORK/pr" >/dev/null 2>&1 || _S1_RC=$?
check "aggregator prints a non-ASCII area under the hostile locale (#517 S1)" \
    [ "$_S1_RC" -eq 0 ]
check "print-arm run wrote stats.json with the area escaped (#517 S1)" \
    grep -q 'docs\\u2014internal' "$WORK/pr/stats.json"

# --- #517 S2: the reusable extraction recipe pins its text IO -------------------
# The 2026-11-07 recipe is what the next run copies (reviews-meta
# README); the pins landed in place via #517 (post-run — the 2026-11-07
# run itself executed unpinned, recorded in the recipe's docstring).
# Source pins: the recipe runs against live gh + the session db, so no
# unit execution exists — check_live guards the constructs in
# comment-stripped live source.
EXTRACT="$REPO/internal/reviews-meta/2026-11-07/data/extract.py"
check_live "recipe: gh call decodes utf-8, not locale (#517 S2)" "$EXTRACT" \
    -qF 'capture_output=True, encoding="utf-8", check=True'
check_live "recipe: marker-comments write pins utf-8 (#517 S2)" "$EXTRACT" \
    -qF 'open("marker-comments.jsonl", "w", encoding="utf-8")'
check_live "recipe: markers-parsed write pins utf-8 (#517 S2)" "$EXTRACT" \
    -qF 'open("markers-parsed.jsonl", "w", encoding="utf-8")'
check_live "recipe: rounds write pins utf-8 (#517 S2)" "$EXTRACT" \
    -qF 'open("rounds.jsonl", "w", encoding="utf-8")'
check_live "recipe: subagents write pins utf-8 (#517 S2)" "$EXTRACT" \
    -qF 'open("subagents.jsonl", "w", encoding="utf-8")'
# #518 a S1: the five rows above guard the constructs; this absence
# leg guards two SHAPES — text=True and w/a-mode opens without
# encoding — the realistic reintroduction paths of the #517 class in
# a recipe copy (#518 b S1: the label claims exactly that, no more).
# Deliberately not covered (speculative growth — the next copy's own
# reviewed case owns them): plus-modes, read-mode opens, pathlib
# read_text/write_text, universal_newlines, a second text-mode
# subprocess, variable-mode opens.
_UNPINNED="$(live_src "$EXTRACT" | grep -cE 'text=True|open\([^)]*"[wa]"\)')"
check "recipe: no unpinned w/a-mode open or text=True remains (#518 a S1, #518 b S1)" \
    [ "$_UNPINNED" -eq 0 ]

# --- #780 a B4/B1: the M3 normalize step (closing exclusion, case identity) ----
# Round a of PR #780: normalize.py excluded closing summaries only by
# the OLD-era spellings (state "closed", wave "close"), so the new-era
# closing markers (wave "z" carrying case-total counts, wave
# "closing") passed the filter and double-counted into the era totals;
# the marker's own "case" field overrode the ground-truth PR identity
# (a marker on PR #563 claimed pr-00562). Execution pins over the real
# script (no gh): every era spelling of a dedicated closing comment
# drops; the pilot-era round comment that carried state
# "closing-proposed" with a round-letter wave STAYS (round-level
# counts, frozen 2026-11-07 precedent); ground truth beats a forged
# marker case, logged as an anomaly.
NORM="$REPO/internal/reviews-meta/2026-11-25/data/normalize.py"
mkdir -p "$WORK/norm"
cat >"$WORK/norm/rounds-raw.jsonl" <<'EOF'
{"case":"pr-00600","wave":"a","state":"open","raw":3,"med":1,"high":0,"pr":600,"mergedAt":"2026-11-20T10:00:00Z","commentAt":"2026-11-20T10:00:00Z"}
{"case":"pr-00600","wave":"z","state":"closing-proposed","raw":3,"med":1,"high":0,"pr":600,"mergedAt":"2026-11-20T10:00:00Z","commentAt":"2026-11-21T10:00:00Z"}
{"case":"pr-00601","wave":"closing","state":"closing-proposed","raw":2,"med":0,"high":0,"pr":601,"mergedAt":"2026-11-20T10:00:00Z","commentAt":"2026-11-20T10:00:00Z"}
{"case":"pr-00602","wave":"close","state":"open","raw":9,"med":9,"high":9,"pr":602,"mergedAt":"2026-11-20T10:00:00Z","commentAt":"2026-11-20T10:00:00Z"}
{"case":"603","wave":"e","state":"closed","raw":9,"med":9,"high":9,"pr":603,"mergedAt":"2026-11-20T10:00:00Z","commentAt":"2026-11-20T10:00:00Z"}
{"case":"pr-00287","wave":"e","state":"closing-proposed","raw":1,"med":0,"high":0,"pr":287,"mergedAt":"2026-10-27T10:00:00Z","commentAt":"2026-10-27T10:00:00Z"}
{"case":"pr-00562","wave":"a","state":"open","raw":2,"med":0,"high":0,"pr":563,"mergedAt":"2026-11-19T10:00:00Z","commentAt":"2026-11-19T10:00:00Z"}
EOF
(cd "$WORK/norm" && python3 "$NORM") >/dev/null 2>"$WORK/norm/err.log"
norm_has() {
    python3 -c "
import json, sys
rows = [json.loads(l) for l in open('$WORK/norm/rounds.jsonl')]
expr = sys.argv[1]
sys.exit(0 if eval(expr) else 1)
" "$1"
}
check "wave-z closing summary (case-total marker) is excluded (#780 a B4)" \
    norm_has "not any(r['wave'] == 'z' for r in rows)"
check "wave-closing spelling is excluded (#780 a B4)" \
    norm_has "not any(r['wave'] == 'closing' for r in rows)"
check "legacy wave-close is excluded (#780 a B4)" \
    norm_has "not any(r['wave'] == 'close' for r in rows)"
check "legacy state-closed is excluded (#780 a B4)" \
    norm_has "not any(r.get('state') == 'closed' for r in rows)"
check "pilot-era closing-proposed round STAYS with round-level counts (#780 a B4)" \
    norm_has "any(r['pr'] == 287 and r['wave'] == 'e' and r['raw'] == 1 for r in rows)"
check "the open round stays (#780 a B4)" \
    norm_has "any(r['pr'] == 600 and r['wave'] == 'a' and r['raw'] == 3 for r in rows)"
check "ground-truth PR beats the forged marker case (#780 a B1)" \
    norm_has "any(r['pr'] == 563 and r['wave'] == 'a' for r in rows) and not any(r['pr'] == 562 for r in rows)"
check "case-mismatch anomaly is logged to stderr (#780 a B1)" \
    grep -q "CASE-MISMATCH pr=563 marker case='pr-00562'" "$WORK/norm/err.log"
check "normalize output counts the three surviving rounds (#780 a B4)" \
    [ "$(wc -l <"$WORK/norm/rounds.jsonl")" -eq 3 ]

# --- #826 B3: a malformed batch stem dies with a named cause --------------------
# A stem matching neither pr-N nor x.y.z (a typo like prx-00211 — the V3
# probe shape) used to die as a bare AttributeError traceback out of
# stem_key's m.groups(): rc 1, nothing written, and the malformed stem
# unnamed in a wall of frames. stem_key's second match is the live crash
# site and exits naming the stem; vgroup's .group(0) guard is defensive
# depth (#850 a C2 — unreachable while stem_key gates ahead of it). Both
# functions str()-coerce their input first (#850 a C1): a non-string
# batch stem (JSON int/null) used to die as a bare TypeError out of
# re.match. The control arm is the compat pin at the top: the frozen
# two-era corpus still aggregates green.
mkdir -p "$WORK/bad"
cat >"$WORK/bad/b1.json" <<'EOF'
{
  "batch": "b1",
  "snapshots": [
    {
      "stem": "prx-00211", "file": "synthetic", "date": "2026-11-28",
      "scope": "wave", "reviewer": "GLM-5.3", "subject": "malformed stem",
      "stop_rule": "met",
      "stated_counts": {"HIGH": 0, "MED": 0, "LOW": 0, "INFO": 0},
      "findings": [], "process_notes": []
    }
  ],
  "resolutions": []
}
EOF
_BAD_RC=0
_BAD_ERR="$(python3 "$SCRIPT" "$WORK/bad" 2>&1 >/dev/null)" || _BAD_RC=$?
check "malformed stem aborts rc 1 (#826 B3)" \
    [ "$_BAD_RC" -eq 1 ]
if printf '%s' "$_BAD_ERR" | grep -qF 'unrecognized stem: prx-00211'; then
    pass "the abort names the malformed stem (#826 B3)"
else
    fail "the abort names the malformed stem (#826 B3, err=$_BAD_ERR)"
fi
# Absence over captured output pipes the capture to grep's stdin (a
# multiline capture as a file operand would rc-2 and invert into a pass).
if printf '%s' "$_BAD_ERR" | grep -q Traceback; then
    fail "the abort carries no bare traceback (#826 B3, err=$_BAD_ERR)"
else
    pass "the abort carries no bare traceback (#826 B3)"
fi
check "no stats.json is written on the malformed-stem death (#826 B3)" \
    [ ! -e "$WORK/bad/stats.json" ]

# Non-string stems (#850 a C1): a JSON int stem used to die as a bare
# TypeError out of re.match (main's round-a probe); the str() coercion
# routes it into the same named exit.
mkdir -p "$WORK/bad2"
python3 - "$WORK/bad2/b1.json" <<'PY'
import json, sys
batch = {"batch": "b1", "snapshots": [{
    "stem": 211, "file": "synthetic", "date": "2026-11-28",
    "scope": "wave", "reviewer": "GLM-5.3", "subject": "non-string stem",
    "stop_rule": "met",
    "stated_counts": {"HIGH": 0, "MED": 0, "LOW": 0, "INFO": 0},
    "findings": [], "process_notes": []}], "resolutions": []}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(batch, f)
PY
_BAD2_RC=0
_BAD2_ERR="$(python3 "$SCRIPT" "$WORK/bad2" 2>&1 >/dev/null)" || _BAD2_RC=$?
check "non-string stem aborts rc 1 (#850 a C1)" \
    [ "$_BAD2_RC" -eq 1 ]
if printf '%s' "$_BAD2_ERR" | grep -qF 'unrecognized stem: 211'; then
    pass "the non-string stem abort names the coerced stem (#850 a C1)"
else
    fail "the non-string stem abort names the coerced stem (#850 a C1, err=$_BAD2_ERR)"
fi
if printf '%s' "$_BAD2_ERR" | grep -q Traceback; then
    fail "the non-string stem abort carries no bare traceback (#850 a C1, err=$_BAD2_ERR)"
else
    pass "the non-string stem abort carries no bare traceback (#850 a C1)"
fi
check "no stats.json after the non-string-stem death (#850 a C1)" \
    [ ! -e "$WORK/bad2/stats.json" ]

# --- staged write (#997 B3) -----------------------------------------------------
# The stats.json write is staged (#997 B3, the #572-B5 rationale): a
# dot-temp beside the target is renamed into place only after the full
# dump succeeded — a mid-dump failure can no longer leave a truncated
# stats.json in the run folder. Pins: first generation lands the house
# 664 regardless of the invoker umask (#976 a S1 class, mkstemp rides
# 0600 + fchmod), the success path consumes the temp (no stray
# dot-temp), a regen preserves the previous file's mode, and the
# failure path (unwritable run folder) dies with a named cause and a
# byte-identical previous stats.json. Probe runs as the non-root suite
# user; root skips disclosed, like the peers (#318 a B3) — root writes
# through 555.
if [ "$(id -u)" -eq 0 ]; then
    echo "  pin skipped: #997 B3 staging probe needs a non-root uid (root writes through 555)"
else
    mkdir -p "$WORK/stage"
    cp "$OLD_DATA"/b*.json "$WORK/stage/"
    if python3 "$SCRIPT" "$WORK/stage" >/dev/null 2>&1; then
        pass "#997 B3 control: first generation into a writable scratch succeeds"
    else
        fail "#997 B3 control: regen into a writable scratch must succeed"
    fi
    check "#997 B3 first generation lands the house 664 (mkstemp rides no umask)" \
        [ "$(stat -c %a "$WORK/stage/stats.json")" = 664 ]
    _STAGED_LEFT=0
    for _f in "$WORK/stage"/.stats.staged.*; do
        [ -e "$_f" ] && _STAGED_LEFT=$((_STAGED_LEFT + 1))
    done
    check "#997 B3 success consumes the staging temp (no stray dot-temp)" \
        [ "$_STAGED_LEFT" -eq 0 ]
    chmod 644 "$WORK/stage/stats.json"
    if python3 "$SCRIPT" "$WORK/stage" >/dev/null 2>&1; then
        pass "#997 B3 regen over an existing stats.json succeeds"
    else
        fail "#997 B3 regen over an existing stats.json must succeed"
    fi
    check "#997 B3 regen preserves the previous file's mode (#976 a S1 class)" \
        [ "$(stat -c %a "$WORK/stage/stats.json")" = 644 ]
    cp "$WORK/stage/stats.json" "$WORK/stage.keep"
    chmod 555 "$WORK/stage"
    _STAGE_RC=0
    _STAGE_ERR="$(python3 "$SCRIPT" "$WORK/stage" 2>&1 >/dev/null)" || _STAGE_RC=$?
    chmod 755 "$WORK/stage" # teardown
    check "#997 B3 unwritable run folder aborts rc 1" \
        [ "$_STAGE_RC" -eq 1 ]
    if printf '%s' "$_STAGE_ERR" | grep -qF 'staging temp'; then
        pass "the staging abort names its cause (#997 B3)"
    else
        fail "the staging abort names its cause (#997 B3, err=$_STAGE_ERR)"
    fi
    if printf '%s' "$_STAGE_ERR" | grep -q Traceback; then
        fail "the staging abort carries no bare traceback (#997 B3)"
    else
        pass "the staging abort carries no bare traceback (#997 B3)"
    fi
    check "#997 B3 failed staging leaves the previous stats.json byte-identical" \
        cmp -s "$WORK/stage/stats.json" "$WORK/stage.keep"
    # Arm 2 (#997 B3, the claimed mechanism exact): an unwritable run
    # folder with NO stats.json yet — the staged run must die at the
    # temp CREATION (named, no traceback, nothing written). A reverted
    # direct write dies in open() with a bare traceback instead — the
    # existing-file arm above cannot see that shape (an existing target
    # is writable by file mode alone, dir 555 or not; S1 sabotage:
    # there the direct write SUCCEEDED (rc 0, empty stderr) and the
    # rc-1 + named-cause pins red).
    mkdir -p "$WORK/stage2"
    cp "$OLD_DATA"/b*.json "$WORK/stage2/"
    chmod 555 "$WORK/stage2"
    _STG2_RC=0
    _STG2_ERR="$(python3 "$SCRIPT" "$WORK/stage2" 2>&1 >/dev/null)" || _STG2_RC=$?
    chmod 755 "$WORK/stage2" # teardown
    check "#997 B3 no-artifact arm: unwritable run folder aborts rc 1" \
        [ "$_STG2_RC" -eq 1 ]
    if printf '%s' "$_STG2_ERR" | grep -qF 'staging temp'; then
        pass "#997 B3 no-artifact arm: the abort names its cause"
    else
        fail "#997 B3 no-artifact arm: the abort names its cause (err=$_STG2_ERR)"
    fi
    if printf '%s' "$_STG2_ERR" | grep -q Traceback; then
        fail "#997 B3 no-artifact arm: abort carries no bare traceback"
    else
        pass "#997 B3 no-artifact arm: abort carries no bare traceback"
    fi
    check "#997 B3 no-artifact arm: nothing is written into the dead folder" \
        [ ! -e "$WORK/stage2/stats.json" ]
fi

# --- mid-dump staging failure (#1191) -------------------------------------------
# The #997 B3 arms above pin failure at temp CREATION (the 555-dir
# shapes -- mkstemp fails, the unlink never runs). The failure path the
# staging EXISTS for is the mid-dump death: the temp is already on disk
# and the dump dies (the ENOSPC class) -- the except arm must consume
# the temp via its os.unlink and leave the previous stats.json
# byte-identical (#1191). Fault injection cannot ride a fixture (the
# batch data comes from json.load, so no corpus value can make the dump
# raise) and the mkstemp file is suite-user-owned (fchmod cannot be
# made to fail as owner): the realistic shape is the exec wrapper --
# runpy.run_path with json.dump patched to raise OSError(ENOSPC) on its
# first call (the staged dump is the script's only json.dump call).
# Nothing here rides a permission bit: no root skip, unlike the 555
# arms above.
cat >"$WORK/dumpfail.py" <<'PY'
import runpy, sys, json
_calls = {"n": 0}
_real = json.dump
def _enospc_dump(*a, **k):
    _calls["n"] += 1
    if _calls["n"] == 1:
        raise OSError(28, "No space left on device")
    return _real(*a, **k)
json.dump = _enospc_dump
sys.argv = [sys.argv[1], sys.argv[2]]
runpy.run_path(sys.argv[0], run_name="__main__")
PY
mkdir -p "$WORK/stage3"
cp "$OLD_DATA"/b*.json "$WORK/stage3/"
if python3 "$SCRIPT" "$WORK/stage3" >/dev/null 2>&1; then
    pass "#1191 control: first generation into a writable scratch succeeds"
else
    fail "#1191 control: first generation into a writable scratch must succeed"
fi
cp "$WORK/stage3/stats.json" "$WORK/stage3.keep"
_MW_RC=0
_MW_ERR="$(python3 "$WORK/dumpfail.py" "$SCRIPT" "$WORK/stage3" 2>&1 >/dev/null)" || _MW_RC=$?
check "#1191 mid-dump failure aborts rc 1" [ "$_MW_RC" -eq 1 ]
if printf '%s' "$_MW_ERR" | grep -qF 'cannot write the staged stats.json'; then
    pass "#1191 the mid-dump abort names its cause"
else
    fail "#1191 the mid-dump abort names its cause (err=$_MW_ERR)"
fi
if printf '%s' "$_MW_ERR" | grep -q Traceback; then
    fail "#1191 the mid-dump abort carries no bare traceback"
else
    pass "#1191 the mid-dump abort carries no bare traceback"
fi
_MW_LEFT=0
for _f in "$WORK/stage3"/.stats.staged.*; do
    [ -e "$_f" ] && _MW_LEFT=$((_MW_LEFT + 1))
done
check "#1191 the mid-dump failure consumes the staging temp (no leftover)" \
    [ "$_MW_LEFT" -eq 0 ]
check "#1191 the mid-dump failure leaves the previous stats.json byte-identical" \
    cmp -s "$WORK/stage3/stats.json" "$WORK/stage3.keep"

# --- summary gate --------------------------------------------------------------
echo
if [ "$failures" -gt 0 ]; then
    echo "  ${RED}test-reviews-meta-aggregate: $failures FAILED, $passed passed${NC}"
    exit 1
fi
echo "  ${GREEN}test-reviews-meta-aggregate: all $passed passed${NC}"
