#!/bin/sh
# Unit tests for jsonc-parser.py edge cases.
# Verifies: block comments, URLs in strings, escaped quotes, malformed input,
# missing permission key, bash-only config, mixed allow/deny, trailing comments,
# --tools mode (container tool detection).
# Run: ./tests/unit/test-jsonc-parser.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PARSER="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/py/jsonc-parser.py"
FIXTURES="$SCRIPT_DIR/../fixtures/jsonc"

# Shared harness (issue #444 adoption, full local check()/counter stack):
# pass/fail rows, the counters and the summary gate live in
# lib/harness.sh now; the four assert_* helpers stay suite-local (they
# carry the parser-output subject knowledge) and delegate their verdicts
# to the shared pass/fail; the scratch receiver registers with the work
# registry (issue #395) and the local trap is gone.
. "$SCRIPT_DIR/lib/harness.sh"

assert_contains() {
    local desc="$1" pattern="$2" list="$3"
    if echo "$list" | grep -qF "$pattern"; then
        pass "$desc"
    else
        fail "$desc (expected pattern '$pattern' in output)"
    fi
}

assert_not_contains() {
    local desc="$1" pattern="$2" list="$3"
    if ! echo "$list" | grep -qF "$pattern"; then
        pass "$desc"
    else
        fail "$desc (pattern '$pattern' should NOT be present)"
    fi
}

assert_empty() {
    local desc="$1" list="$2"
    if [ -z "$(echo "$list" | tr -d '[:space:]')" ]; then
        pass "$desc"
    else
        fail "$desc (expected empty output, got: $list)"
    fi
}

assert_exitcode() {
    local desc="$1" expected="$2"
    shift 2
    if
        "$@" >/dev/null 2>&1
        ec=$?
        [ "$ec" = "$expected" ]
    then
        pass "$desc"
    else
        fail "$desc (expected exit code $expected, got $ec)"
    fi
}

echo ""
echo "JSONC Parser Edge-Case Tests"
echo "=============================="
echo ""

# --- 1. Block comments ---
OUT=$(python3 "$PARSER" "$FIXTURES/block-comments.jsonc" 2>/dev/null || true)
assert_contains "block-comments: .env* extracted" ".env*" "$OUT"
assert_contains "block-comments: **/*.env extracted" "**/*.env" "$OUT"

# --- 2. URL in string (// must not be treated as comment start) ---
OUT=$(python3 "$PARSER" "$FIXTURES/url-in-string.jsonc" 2>/dev/null || true)
assert_contains "url-in-string: .env* extracted" ".env*" "$OUT"
assert_contains "url-in-string: **/*.env extracted" "**/*.env" "$OUT"
assert_not_contains "url-in-string: url NOT in deny patterns" "https://opencode.ai/foo" "$OUT"

# --- 3. Escaped quote in string ---
OUT=$(python3 "$PARSER" "$FIXTURES/escaped-quote-in-string.jsonc" 2>/dev/null || true)
assert_contains "escaped-quote: .env* extracted" ".env*" "$OUT"
assert_contains "escaped-quote: escaped pattern extracted" 'escaped"quote' "$OUT"

# --- 4. Malformed JSON → non-zero exit ---
assert_exitcode "malformed: exits non-zero" 1 python3 "$PARSER" "$FIXTURES/malformed.jsonc"

# --- 5. Missing permission key → empty output, exit 0 ---
OUT=$(python3 "$PARSER" "$FIXTURES/missing-permission.jsonc" 2>/dev/null || true)
assert_empty "missing-permission: empty deny patterns" "$OUT"
assert_exitcode "missing-permission: exits 0" 0 python3 "$PARSER" "$FIXTURES/missing-permission.jsonc"

# --- 6. Bash-only config → empty deny patterns (parser only reads read+edit) ---
OUT=$(python3 "$PARSER" "$FIXTURES/bash-only.jsonc" 2>/dev/null || true)
assert_empty "bash-only: no deny patterns emitted" "$OUT"

# --- 7. Mixed allow/deny: deny mode returns only denies ---
OUT=$(python3 "$PARSER" "$FIXTURES/mixed-allow-deny.jsonc" 2>/dev/null || true)
assert_contains "mixed-deny: .env* in deny list" ".env*" "$OUT"
assert_contains "mixed-deny: **/*.env in deny list" "**/*.env" "$OUT"
assert_not_contains "mixed-deny: README.md NOT in deny list" "README.md" "$OUT"

# --- 9. Trailing comment after value ---
OUT=$(python3 "$PARSER" "$FIXTURES/trailing-comment.jsonc" 2>/dev/null || true)
assert_contains "trailing-comment: .env* extracted" ".env*" "$OUT"

# --- 9b. Trailing commas (legal JSONC, strict json would reject) ---
OUT=$(python3 "$PARSER" "$FIXTURES/trailing-comma.jsonc" 2>/dev/null || true)
RC=$?
assert_exitcode "trailing-comma: exits zero" 0 sh -c "exit $RC"
assert_contains "trailing-comma: **/.env* extracted" "**/.env*" "$OUT"
assert_contains "trailing-comma: README.md extracted" "*README.md" "$OUT"
assert_contains "trailing-comma: README.txt extracted" "*README.txt" "$OUT"
OUT=$(python3 "$PARSER" --tools "$FIXTURES/trailing-comma.jsonc" 2>/dev/null || true)
assert_contains "trailing-comma --tools: ddev detected" "ddev" "$OUT"
assert_contains "trailing-comma --tools: docker detected" "docker" "$OUT"

# --- 10. Missing file → non-zero exit ---
assert_exitcode "missing-file: exits non-zero" 1 python3 "$PARSER" "$FIXTURES/nonexistent.jsonc"

# --- 11. No args → non-zero exit ---
assert_exitcode "no-args: exits non-zero" 1 python3 "$PARSER"

# --- 12. Bundled template parses cleanly ---
OUT=$(python3 "$PARSER" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc" 2>/dev/null || true)
assert_contains "bundled: .env* present" ".env*" "$OUT"
assert_contains "bundled: auth.json present" "auth.json" "$OUT"
assert_contains "bundled: README.md present" "README.md" "$OUT"
assert_contains "bundled: README.txt present (deny again — soft-only, ddev-safe)" "README.txt" "$OUT"
assert_not_contains "bundled: //SECURE_GIT NOT present (commented)" "//SECURE_GIT" "$OUT"

# --- 13. Bundled template: deny mode only (SECURE_GIT lines are comments) ---
OUT=$(python3 "$PARSER" "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc" 2>/dev/null || true)
assert_not_contains "bundled: .git/config NOT emitted (commented)" ".git/config" "$OUT"
# The removed --allow mode must fail loudly if anything still calls it.
assert_exitcode "no --allow mode: exits non-zero" 1 python3 "$PARSER" --allow "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc"

# --- 13b. Bundled template: TYPO3 ext_localconf.php carve-out (issue #23) ---
# opencode applies the LAST matching rule, so each "*ext_localconf.php":
# "allow" must sit after a "*conf.php": "deny" (read AND edit section).
# JSONC comments (//) are stripped before the line greps (#385): the
# template carries 90+ // lines, a commented rule must not anchor a pin.
# The strip substitutes (never deletes) — numbering stays real.
TPL="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc"
TPL_STRIPPED="$(sed 's/^[[:space:]]*\/\/.*$//' "$TPL")"
D1=$(printf '%s\n' "$TPL_STRIPPED" | grep -n '"\*conf\.php": "deny"' | sed -n 1p | cut -d: -f1)
D2=$(printf '%s\n' "$TPL_STRIPPED" | grep -n '"\*conf\.php": "deny"' | sed -n 2p | cut -d: -f1)
A1=$(printf '%s\n' "$TPL_STRIPPED" | grep -n '"\*ext_localconf\.php": "allow"' | sed -n 1p | cut -d: -f1)
A2=$(printf '%s\n' "$TPL_STRIPPED" | grep -n '"\*ext_localconf\.php": "allow"' | sed -n 2p | cut -d: -f1)
assert_exitcode "carve-out: read allow after deny (issue #23)" 0 \
    sh -c "[ \"${A1:-0}\" -gt \"${D1:-999999}\" ]"
assert_exitcode "carve-out: edit allow after deny (issue #23)" 0 \
    sh -c "[ \"${A2:-0}\" -gt \"${D2:-999999}\" ]"

# --- 13c. Bundled template: redirect denies moved (#391) -----------------
# History: the raw-disk redirect deny shipped broken twice — ">: /dev/sd*"
# (stray colon, #378), then "> /dev/sd*" / ">> /dev/sd*" plus the
# "> /etc/*" append siblings (#390 round a, A2). Issue #391 verified in
# live sessions that leading-literal redirect rules are dead for real
# (in-command) redirects: opencode matches a bash rule against the whole
# command text, so the rule needs a leading "*" (v2's commandless corner
# is the one exception). The corrected operator-agnostic shapes
# ("*>*/dev/sd*" ...) and their behavior matrix are pinned by
# test-template-bash-rules.sh (single ownership — no duplicate literals
# here).

# --- 14. --tools: no permission.bash → no tools ---
OUT=$(python3 "$PARSER" --tools "$FIXTURES/block-comments.jsonc" 2>/dev/null || true)
assert_empty "tools: no bash section → no tools" "$OUT"

TMP="$(work_new)"

# --- 15. --tools: catch-all allow → docker AND ddev ---
printf '%s\n' '{ "permission": { "bash": { "*": "allow" } } }' >"$TMP/catchall.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/catchall.jsonc" 2>/dev/null || true)
assert_contains "tools: catch-all allow → docker" "docker" "$OUT"
assert_contains "tools: catch-all allow → ddev" "ddev" "$OUT"

# --- 16. --tools: "docker *": "allow" → docker only ---
printf '%s\n' '{ "permission": { "bash": { "docker *": "allow" } } }' >"$TMP/docker.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/docker.jsonc" 2>/dev/null || true)
assert_contains "tools: docker * allow → docker" "docker" "$OUT"
assert_not_contains "tools: docker * allow → no ddev" "ddev" "$OUT"

# --- 17. --tools: subcommand-only allow does NOT trigger ---
printf '%s\n' '{ "permission": { "bash": { "ddev composer *": "allow" } } }' >"$TMP/subcmd.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/subcmd.jsonc" 2>/dev/null || true)
assert_empty "tools: ddev composer * does NOT trigger ddev" "$OUT"

# --- 18. --tools: bare "docker": "allow" counts ---
printf '%s\n' '{ "permission": { "bash": { "docker": "allow" } } }' >"$TMP/bare.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/bare.jsonc" 2>/dev/null || true)
assert_contains "tools: bare docker allow → docker" "docker" "$OUT"

# --- 19. --tools: last match wins — "docker ps" allow then "docker *" deny ---
printf '%s\n' '{ "permission": { "bash": { "docker ps": "allow", "docker *": "deny" } } }' >"$TMP/deny-last.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/deny-last.jsonc" 2>/dev/null || true)
assert_not_contains "tools: later docker * deny wins over docker ps allow" "docker" "$OUT"

# --- 20. --tools: shorthand "permission.bash": "allow" and "permission": "allow" ---
printf '%s\n' '{ "permission": { "bash": "allow" } }' >"$TMP/shorthand.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/shorthand.jsonc" 2>/dev/null || true)
assert_contains "tools: shorthand bash allow → docker" "docker" "$OUT"
printf '%s\n' '{ "permission": "allow" }' >"$TMP/toplevel.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/toplevel.jsonc" 2>/dev/null || true)
assert_contains "tools: top-level allow → ddev" "ddev" "$OUT"

# --- 21. --tools: "sudo docker *" and "docker compose *" do NOT trigger ---
printf '%s\n' '{ "permission": { "bash": { "sudo docker *": "allow" } } }' >"$TMP/sudo.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/sudo.jsonc" 2>/dev/null || true)
assert_empty "tools: sudo docker * does NOT trigger" "$OUT"
printf '%s\n' '{ "permission": { "bash": { "docker compose *": "allow" } } }' >"$TMP/compose.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/compose.jsonc" 2>/dev/null || true)
assert_empty "tools: docker compose * does NOT trigger" "$OUT"

# --- 22. --tools: catch-all allow + "docker *" deny → docker granted via
#     docker-compose (matches only "*", like opencode itself) ---
printf '%s\n' '{ "permission": { "bash": { "*": "allow", "docker *": "deny" } } }' >"$TMP/slip.jsonc"
OUT=$(python3 "$PARSER" --tools "$TMP/slip.jsonc" 2>/dev/null || true)
assert_contains "tools: catch-all allow + docker * deny → docker (compose slips through)" "docker" "$OUT"

# --- 23. --tools: bundled template → no container tools (all deny) ---
OUT=$(python3 "$PARSER" --tools "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/opencode.jsonc" 2>/dev/null || true)
assert_empty "tools: bundled template → no container tools" "$OUT"

# --- 24. --tools: project fixture (ddev composer only) → no tools ---
OUT=$(python3 "$PARSER" --tools "$SCRIPT_DIR/../fixtures/project-opencode.jsonc" 2>/dev/null || true)
assert_empty "tools: project fixture → no container tools" "$OUT"

# --- 25. stdin mode: piped `opencode debug config` JSON (issue #81) ---
# The wrapper pipes the session's final merged config (global + project)
# into the parser; "-" must read it from stdin with key order intact.
OUT=$(printf '%s\n' '{ "$schema": "https://opencode.ai/config.json", "permission": { "read": { "*.env*": "deny" }, "bash": { "*": "allow", "docker *": "allow", "docker-compose *": "deny", "sudo docker *": "deny", "ddev *": "allow", "sudo ddev *": "deny", "ddev auth ssh*": "deny" } } }' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_contains "tools-stdin: merged debug-config JSON → docker" "docker" "$OUT"
assert_contains "tools-stdin: merged debug-config JSON → ddev" "ddev" "$OUT"

OUT=$(printf '%s\n' '{ "share": "disabled", "permission": { "bash": { "ls *": "allow" } } }' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_empty "tools-stdin: merged config without broad allows → no tools" "$OUT"

# last match wins on the MERGED key order: a later broader deny kills the
# broad allow (both TOOL_COMMANDS probes match "docker*")
OUT=$(printf '%s\n' '{ "permission": { "bash": { "docker *": "allow", "docker*": "deny" } } }' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_not_contains "tools-stdin: later docker* deny wins over docker * allow" "docker" "$OUT"

# deny mode also reads stdin (generic "-")
OUT=$(printf '%s\n' '{ "permission": { "read": { "*.env*": "deny" } } }' | python3 "$PARSER" - 2>/dev/null || true)
assert_contains "deny-stdin: .env* extracted from stdin" ".env*" "$OUT"

# --- 26. --tools stdin: opencode 2.x `debug config` Entry[] shape (issue #80) ---
# 2.x prints a LIST of documents (lowest priority first) whose normalized
# `permissions` arrays carry {action, resource, effect} records; the v1
# permission.bash map was migrated ("bash" action became "shell").
OUT=$(printf '%s\n' '[
  { "type": "directory", "path": "/smoke/proj" },
  { "type": "document", "path": "/root/.config/opencode/opencode.jsonc", "info": {
      "$schema": "https://opencode.ai/config.json", "share": "disabled",
      "permissions": [
        { "action": "shell", "resource": "*", "effect": "allow" },
        { "action": "shell", "resource": "docker *", "effect": "deny" },
        { "action": "shell", "resource": "docker-compose *", "effect": "deny" },
        { "action": "shell", "resource": "sudo docker *", "effect": "deny" },
        { "action": "shell", "resource": "ddev *", "effect": "deny" },
        { "action": "shell", "resource": "sudo ddev *", "effect": "deny" },
        { "action": "edit", "resource": "*.env*", "effect": "deny" }
      ] } },
  { "type": "document", "path": "/smoke/proj/opencode.jsonc", "info": {
      "permissions": [
        { "action": "shell", "resource": "docker *", "effect": "allow" }
      ] } }
]' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_contains "tools-2x: project doc overrides global docker deny" "docker" "$OUT"
assert_not_contains "tools-2x: global ddev deny stands (no project allow)" "ddev" "$OUT"

# global document grants both (the issue #81 scenario on 2.x)
OUT=$(printf '%s\n' '[
  { "type": "document", "info": { "permissions": [
      { "action": "shell", "resource": "docker *", "effect": "allow" },
      { "action": "shell", "resource": "ddev *", "effect": "allow" }
  ] } }
]' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_contains "tools-2x: global allows detected (docker)" "docker" "$OUT"
assert_contains "tools-2x: global allows detected (ddev)" "ddev" "$OUT"

# empty list / documents without permissions -> no tools, no crash
OUT=$(printf '%s\n' '[]' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_empty "tools-2x: empty entry list -> no tools" "$OUT"
OUT=$(printf '%s\n' '[{ "type": "directory", "path": "/x" }, { "type": "document", "info": { "share": "disabled" } }]' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_empty "tools-2x: documents without permissions -> no tools" "$OUT"

# stdin error-object shape (e.g. a failed/cold 2.x service answering the
# debug-config probe) must exit 3 = "not trustworthy, fall back" (issue #80)
assert_exitcode "tools-stdin: error object shape exits 3 (fall back)" 3 sh -c 'printf "%s\n" "{ \"error\": \"cold start\" }" | python3 "$0" --tools - >/dev/null 2>&1' "$PARSER"
assert_exitcode "tools-stdin: garbage top-level exits 3 (fall back)" 3 sh -c 'printf "%s\n" "\"garbage\"" | python3 "$0" --tools - >/dev/null 2>&1' "$PARSER"
OUT=$(printf '%s\n' '{ "permission": {} }' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_empty "tools-stdin: dict WITH permission key stays valid (empty tools)" "$OUT"

# --- 0.0.43a F13: string shorthand "permission": "deny" must not crash
# extract_patterns (the default mode status.sh uses for the leak scan) ---
printf '%s\n' '{ "permission": "deny" }' >"$TMP/strdeny.jsonc"
assert_exitcode "patterns: string shorthand exits cleanly (no AttributeError)" 0 \
    sh -c 'python3 "$0" "$1" >/dev/null 2>&1' "$PARSER" "$TMP/strdeny.jsonc"
OUT=$(python3 "$PARSER" "$TMP/strdeny.jsonc" 2>/dev/null || true)
assert_empty "patterns: string shorthand carries no per-path deny patterns" "$OUT"
printf '%s\n' '{ "permission": "allow" }' >"$TMP/strallow.jsonc"
assert_exitcode "patterns: string allow shorthand exits cleanly" 0 \
    sh -c 'python3 "$0" "$1" >/dev/null 2>&1' "$PARSER" "$TMP/strallow.jsonc"

# --- 0.0.43a F14: "permissions": null in a 2.x debug-config document must
# not raise TypeError on iteration ---
assert_exitcode "tools-2x: permissions:null exits 0 (no TypeError)" 0 \
    sh -c 'printf "%s\n" "[{ \"type\": \"document\", \"info\": { \"permissions\": null } }]" | python3 "$0" --tools - >/dev/null 2>&1' "$PARSER"
OUT=$(printf '%s\n' '[{ "type": "document", "info": { "permissions": null } }]' | python3 "$PARSER" --tools - 2>/dev/null || true)
assert_empty "tools-2x: permissions:null document -> no tools, no crash" "$OUT"

# --- 2x. top-level non-dict is a loud rc 1, never a swallowed crash (0.0.44a V8) ---
# A hand-mangled/truncated config ([..]/42/"x") used to raise inside
# extract_patterns and the status.sh caller's `|| true` printed a green
# "no matches" — the F13 false-green class's uncovered shape.
printf '%s\n' '[1, 2, 3]' >"$TMP/nondict.jsonc"
assert_exitcode "patterns: top-level list exits 1 (V8)" 1 python3 "$PARSER" "$TMP/nondict.jsonc"
OUT=$(python3 "$PARSER" "$TMP/nondict.jsonc" 2>/dev/null || true)
assert_empty "patterns: top-level list prints no patterns (V8)" "$OUT"
printf '42\n' >"$TMP/nondict.jsonc"
assert_exitcode "patterns: top-level number exits 1 (V8)" 1 python3 "$PARSER" "$TMP/nondict.jsonc"
printf '"denied"\n' >"$TMP/nondict.jsonc"
assert_exitcode "patterns: top-level string exits 1 (V8)" 1 python3 "$PARSER" "$TMP/nondict.jsonc"

# --- 2y. the stderr NOTE discriminates the fix from the old traceback (0.0.44b W12) ----
# The rc-1/empty-stdout pins above also hold for the old uncaught
# AttributeError (traceback, stdout empty) — the pins that discriminate
# are the clean stderr note and the absent traceback.
printf '%s\n' '[1, 2, 3]' >"$TMP/nondict.jsonc"
_nd_err=$(python3 "$PARSER" "$TMP/nondict.jsonc" 2>&1 >/dev/null || true)
assert_contains "non-dict stderr carries the clean note (W12)" "top-level config is not an object" "$_nd_err"
assert_not_contains "non-dict stderr carries no traceback (W12)" "Traceback" "$_nd_err"

# --- 28. locale hardening (#485 F22, #514 wrapper treatment) -------------------
# The hostile-locale reproduction from the finding: without the UTF-8
# pins, open()/sys.stdin.read() decode with the 7-bit C codec
# (PYTHONUTF8=0 AND PYTHONCOERCECLOCALE=0 kill both PEP escapes) and any
# non-ASCII config dies — file mode with a raw UnicodeDecodeError
# traceback (escaping load_config's except arms), stdout mode even after
# the read pin (strict stdout). The doctor-core.sh embedded python
# already pinned encoding="utf-8"; the parser matches it now.
# #514: the bare trigger env (the #485 shape this section ran before)
# is insufficient: on this host (Ubuntu 24.04, python3.12.3 — the
# distro the #510 finding named) PYTHONUTF8=0 IS honored, but stdio
# rides the C-locale surrogateescape handler — an unpinned stdin
# decode SURVIVES non-ASCII bytes, so the stdin/stdout arms passed
# vacuously (the file-mode arms were not vacuous here: the bare env's
# file codec is strict ascii). #510 also measured builds that ignore
# PYTHONUTF8=0 entirely (forced UTF-8 mode) — there no 7-bit state is
# reached at all. The wrapper treatment covers both:
# PYTHONIOENCODING=ascii makes stdio strict (honored — the parser
# runs WITHOUT -I), the bin's -X utf8=0 restores the 7-bit state on
# forcing builds, control arm FIRST and fail-loud, per the 8-suite
# pattern from PR #512.
# NB: the fixtures are written with OCTAL escapes (\303\274 = UTF-8
# "ü", \377\376 = invalid UTF-8 bytes) — dash's printf does not
# interpret \xHH and would write the literal backslash text.
P514="$(hostile_stdio_python)"
check "control arm: 7-bit hostility effective (#514)" hostile_stdio_control "$P514"
F22_ENV="LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii"
printf '{"permission": {"read": {"/home/some-user-max-mustermann/\303\274bung/**": "deny"}}}\n' >"$TMP/nonascii.json"
# shellcheck disable=SC2086  # F22_ENV is a fixed word list, set above
OUT=$(env PATH="$P514:$PATH" $F22_ENV python3 "$PARSER" "$TMP/nonascii.json" 2>/dev/null || true)
assert_contains "locale: non-ASCII config decoded, pattern emitted (F22)" "/home/some-user-max-mustermann/übung/**" "$OUT"
assert_exitcode "locale: non-ASCII config exits 0 (F22)" 0 \
    env PATH="$P514:$PATH" $F22_ENV python3 "$PARSER" "$TMP/nonascii.json"
# stdin path of the same pin (the wrapper pipes `opencode debug config`)
# shellcheck disable=SC2086
OUT=$(env PATH="$P514:$PATH" $F22_ENV python3 "$PARSER" - <"$TMP/nonascii.json" 2>/dev/null || true)
assert_contains "locale: non-ASCII stdin decoded, pattern emitted (F22)" "/home/some-user-max-mustermann/übung/**" "$OUT"
# undecodable bytes: the old code escaped as a raw UnicodeDecodeError
# traceback; the diagnostic + clean rc 1 discriminate the except arm.
printf '{"permission": {"read": "/var/\377\376/**": "deny"}}\n' >"$TMP/badutf8.json"
assert_exitcode "locale: invalid UTF-8 exits 1 (F22)" 1 \
    env PATH="$P514:$PATH" $F22_ENV python3 "$PARSER" "$TMP/badutf8.json"
_f22_err=$(env PATH="$P514:$PATH" $F22_ENV python3 "$PARSER" "$TMP/badutf8.json" 2>&1 >/dev/null || true)
assert_contains "locale: invalid UTF-8 carries the decode diagnostic (F22)" "Error decoding" "$_f22_err"
assert_not_contains "locale: invalid UTF-8 carries no traceback (F22)" "Traceback" "$_f22_err"

# --- 29. UTF-8 BOM (#661 P2): a leading U+FEFF (Windows editors on WSL
# write one) used to survive the decode AND the comment strip, so
# json.loads died and the status leak scan degraded to "unscannable"
# forever. utf-8-sig strips it on BOTH read paths — file and stdin.
# Octal escapes (dash printf has no \xHH): \357\273\277 = EF BB BF. ---
printf '\357\273\277{"permission": {"read": {"*.env*": "deny"}}}\n' >"$TMP/bom.jsonc"
OUT=$(python3 "$PARSER" "$TMP/bom.jsonc" 2>/dev/null || true)
assert_contains "bom: file mode strips the BOM, pattern emitted (P2)" ".env*" "$OUT"
assert_exitcode "bom: file mode exits 0 (P2)" 0 python3 "$PARSER" "$TMP/bom.jsonc"
OUT=$(python3 "$PARSER" - <"$TMP/bom.jsonc" 2>/dev/null || true)
assert_contains "bom: stdin path strips the BOM, pattern emitted (P2)" ".env*" "$OUT"

# --- 30. RecursionError (#661 P3): a deeply nested document used to
# escape load_config's except arms as a raw traceback — RecursionError
# is a RuntimeError, not a ValueError, so no arm caught it. The tuple
# arm prints the polished diagnostic instead. ---
python3 -c 'print("[" * 200000 + "]" * 200000)' >"$TMP/deep.json"
assert_exitcode "deep: nested doc exits 1, no crash (P3)" 1 python3 "$PARSER" "$TMP/deep.json"
_deep_err=$(python3 "$PARSER" "$TMP/deep.json" 2>&1 >/dev/null || true)
assert_contains "deep: stderr carries the parse diagnostic (P3)" "Error parsing" "$_deep_err"
assert_not_contains "deep: no traceback on stderr (P3)" "Traceback" "$_deep_err"

# --- 31. Unterminated trailing block comment fails loud (#661 P7): the
# comment text used to be silently dropped — a truncated config parsed
# clean rc 0 and its deny patterns read as if complete. The raise rides
# the polished JSONDecodeError arm of load_config. ---
printf '%s' '{"permission": {"read": {"*.env*": "deny"}}} /* truncated' >"$TMP/unterm.jsonc"
assert_exitcode "unterminated block comment: exits 1 (P7)" 1 python3 "$PARSER" "$TMP/unterm.jsonc"
_unterm_err=$(python3 "$PARSER" "$TMP/unterm.jsonc" 2>&1 >/dev/null || true)
assert_contains "unterminated: diagnostic names the cause (P7)" "unterminated block comment" "$_unterm_err"
assert_not_contains "unterminated: no traceback (P7)" "Traceback" "$_unterm_err"
# The trailing-comma PEEK loop walks past EOF without its own raise — the
# MAIN loop's raise must catch this shape too (class-sweep leg).
printf '%s' '{"permission": {"read": {"*.env*": "deny"},} /* truncated' >"$TMP/unterm2.jsonc"
assert_exitcode "unterminated after trailing comma: exits 1 (P7)" 1 python3 "$PARSER" "$TMP/unterm2.jsonc"
# Control: a TERMINATED trailing block comment still parses clean.
printf '%s' '{"permission": {"read": {"*.env*": "deny"}}} /* fine */' >"$TMP/term.jsonc"
OUT=$(python3 "$PARSER" "$TMP/term.jsonc" 2>/dev/null || true)
assert_contains "terminated trailing comment: still parses (P7 control)" ".env*" "$OUT"

# --- 32. 2.x top-level permissions array (#825 W4): a project FILE in
# the 2.x shape (the normalized {action, resource, effect} records
# `opencode debug config` reports; the extract_tools file fallback has
# read the array since 0.0.38 C14) used to yield ZERO patterns rc 0 —
# the status leak scan then printed its green "no matches" over
# exactly the configs that deny the most. extract_patterns reads the
# array now: read/edit/* deny records contribute their resource globs;
# the blanket "*" resource stays excluded (v1 "*" parity); shell
# actions, allow/ask effects and non-deny records stay out. ---
printf '%s\n' '{ "permissions": [
  { "action": "read", "resource": "*.env*", "effect": "deny" },
  { "action": "edit", "resource": "**/*.pem", "effect": "deny" },
  { "action": "*", "resource": "/var/tmp/**", "effect": "deny" },
  { "action": "shell", "resource": "docker *", "effect": "deny" },
  { "action": "read", "resource": "README.md", "effect": "allow" },
  { "action": "*", "resource": "*", "effect": "deny" },
  { "action": "read", "resource": "*.tmp", "effect": "ask" },
  "not-a-rule"
] }' >"$TMP/2xarray.jsonc"
OUT=$(python3 "$PARSER" "$TMP/2xarray.jsonc" 2>/dev/null || true)
assert_eq "patterns-2x: exact deny-pattern set from the 2.x array (W4)" \
    "**/*.pem
*.env*
/var/tmp/**" "$OUT"
assert_exitcode "patterns-2x: 2.x array exits 0 (W4)" 0 python3 "$PARSER" "$TMP/2xarray.jsonc"
# union: v1 map and 2.x array in one file both contribute
printf '%s\n' '{ "permission": { "read": { ".aws/**": "deny" } }, "permissions": [
  { "action": "edit", "resource": ".ssh/*", "effect": "deny" }
] }' >"$TMP/2xunion.jsonc"
OUT=$(python3 "$PARSER" "$TMP/2xunion.jsonc" 2>/dev/null || true)
assert_contains "patterns-2x: v1 map still read (union)" ".aws/**" "$OUT"
assert_contains "patterns-2x: 2.x array joined into the union" ".ssh/*" "$OUT"
# a non-list permissions key (2.x string shorthand sibling) stays out —
# the #661 P12 disclosed blanket class, no crash
printf '%s\n' '{ "permissions": "deny" }' >"$TMP/2xstr.jsonc"
assert_exitcode "patterns-2x: string shorthand exits cleanly" 0 \
    sh -c 'python3 "$0" "$1" >/dev/null 2>&1' "$PARSER" "$TMP/2xstr.jsonc"
OUT=$(python3 "$PARSER" "$TMP/2xstr.jsonc" 2>/dev/null || true)
assert_empty "patterns-2x: string shorthand carries no path patterns (P12 class)" "$OUT"

# --- Summary ---
suite_done "jsonc parser edge-case tests"
