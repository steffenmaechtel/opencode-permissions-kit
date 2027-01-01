#!/bin/sh
# Test wrapper directory validation logic.
# Creates temp directories and projects.conf, then tests various CWD scenarios.
# Since #449 the wrapper is decomposed (the #346 wave shape): the
# executable sections live in sh/as-opencode-core.sh, the entry
# bin/opencode-as-opencode keeps globals + section sequence + exec. The
# pins span BOTH files: entry-level pins stay on $WRAPPER_FILE, pins on
# moved code target $CORE_LIB, and the block-extraction legs became
# sourcing pins (source the lib, stub its dependencies, drive the REAL
# functions — #396 accounting). The lib's own contract (sourcing
# purity, definition census, pairing guard) lives in
# tests/unit/test-as-opencode-core.sh.
# Run: sh tests/unit/test-opencode-as-opencode.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Shared harness (issue #417 adoption, the #394 pattern): pass/fail,
# assert_eq, extract_func + the counters live in lib/harness.sh now;
# the work registry (issue #395) owns cleanup -- this suite carries no
# trap of its own (a local trap would disarm the harness registry).
# The former local assert_valid had assert_eq's exact 3-arg contract
# (desc expected actual) and was renamed; the inline PASS/FAIL rows
# became pass/fail calls.
. "$SCRIPT_DIR/lib/harness.sh"

# Run the wrapper's validation logic against a given CWD and projects.conf.
# Prints "valid" or "invalid" to stdout. Mirrors wrapper_cwd_member's
# dual-spelling membership (issue #1168 round b Q5 — the replica stayed at
# the pre-#1168 single-spelling compare and its matrix could not catch a
# regression in the direction the writer fix moved): the raw spellings
# judge each other AND the resolved cwd judges against the line's own
# resolution, with the "/"-alias refusal (a line resolving to / never
# admits — the alias twin of the bare-"/" strip guard).
validate_dir() {
    local cwd="$1" conf="$2"

    CWD="$cwd"
    CWD_P="$(cd -- "$cwd" 2>/dev/null && pwd -P)" || CWD_P="$cwd"
    PROJECTS_CONF="$conf"
    VALID=false
    if [ -f "$PROJECTS_CONF" ]; then
        while IFS= read -r root; do
            [ -z "$root" ] && continue
            [ ! -d "$root" ] && continue
            root_clean="${root%/}"
            _vd_phys=""
            if _vd_res=$(cd -- "$root_clean" 2>/dev/null && pwd -P); then _vd_phys="$_vd_res"; fi
            if [ "$_vd_phys" = "/" ]; then
                continue
            fi
            if [ "$CWD" = "$root_clean" ] || [ "${CWD#"$root_clean"/}" != "$CWD" ]; then
                VALID=true
                break
            fi
            if [ -n "$_vd_phys" ] &&
                { [ "$CWD_P" = "$_vd_phys" ] || [ "${CWD_P#"$_vd_phys"/}" != "$CWD_P" ]; }; then
                VALID=true
                break
            fi
        done <"$PROJECTS_CONF"
    fi

    if [ "$VALID" = true ]; then
        echo "valid"
    else
        echo "invalid"
    fi
}

# Replicate the wrapper's version banner logic: read VERSION from the
# install.conf, defaulting to 0.0.0. printf '%b' is used (not echo) so the
# \033 escapes render identically under dash and bash — matching the
# wrapper's colored banner.
banner_line() {
    local conf="$1"
    VERSION="0.0.0"
    if [ -f "$conf" ]; then
        . "$conf"
    fi
    printf '%b\n' "  ${GREEN}SECURED BY opencode permissions kit (${VERSION})${NC}"
}

# --- Setup temp directories ---
# Scratch receiver via the work registry (issue #395): work_new
# registers it, the harness's central EXIT INT TERM trap collects it.
TMPDIR="$(work_new)"

mkdir -p "$TMPDIR/project-a"
mkdir -p "$TMPDIR/project-a/sub"
mkdir -p "$TMPDIR/project-a/deep/nested"
mkdir -p "$TMPDIR/project-b"
mkdir -p "$TMPDIR/project-ab" # partial name match trap
mkdir -p "$TMPDIR/other"

echo ""
echo "Wrapper Directory Validation Tests"
echo "===================================="
echo ""

# --- Test 1: Exact match ---
echo "--- Exact match ---"
printf '%s\n' "$TMPDIR/project-a" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/projects.conf")
assert_eq "exact match on root" "valid" "$result"

# --- Test 2: First-level subdirectory ---
result=$(validate_dir "$TMPDIR/project-a/sub" "$TMPDIR/projects.conf")
assert_eq "first-level subdirectory" "valid" "$result"

# --- Test 3: Deep nested subdirectory ---
result=$(validate_dir "$TMPDIR/project-a/deep/nested" "$TMPDIR/projects.conf")
assert_eq "deep nested subdirectory" "valid" "$result"

# --- Test 4: Partial name match (different dir) ---
result=$(validate_dir "$TMPDIR/project-ab" "$TMPDIR/projects.conf")
assert_eq "partial name match (project-ab vs project-a)" "invalid" "$result"

# --- Test 5: Shorter prefix (project-a/ vs project) ---
result=$(validate_dir "$TMPDIR/other" "$TMPDIR/projects.conf")
assert_eq "unrelated directory" "invalid" "$result"

# --- Test 6: Home directory ---
result=$(validate_dir "$HOME" "$TMPDIR/projects.conf")
assert_eq "home directory (not in projects.conf)" "invalid" "$result"

# --- Test 7: Multiple roots ---
printf '%s\n' "$TMPDIR/project-a" "$TMPDIR/project-b" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-b" "$TMPDIR/projects.conf")
assert_eq "second root in multi-root config" "valid" "$result"

result=$(validate_dir "$TMPDIR/project-a/sub" "$TMPDIR/projects.conf")
assert_eq "subdirectory of first root in multi-root config" "valid" "$result"

result=$(validate_dir "$TMPDIR/other" "$TMPDIR/projects.conf")
assert_eq "unrelated dir in multi-root config" "invalid" "$result"

# --- Test 8: Root with trailing slash in config ---
printf '%s\n' "$TMPDIR/project-a/" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/projects.conf")
assert_eq "trailing-slash root: exact CWD" "valid" "$result"

result=$(validate_dir "$TMPDIR/project-a/sub" "$TMPDIR/projects.conf")
assert_eq "trailing-slash root: subdirectory" "valid" "$result"

# --- Test 9: CWD with trailing slash ---
printf '%s\n' "$TMPDIR/project-a" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a/" "$TMPDIR/projects.conf")
assert_eq "CWD with trailing slash" "valid" "$result"

# --- Test 10: Empty projects.conf ---
true >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/projects.conf")
assert_eq "empty projects.conf" "invalid" "$result"

# --- Test 11: Missing projects.conf ---
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/no-such-file.conf")
assert_eq "missing projects.conf" "invalid" "$result"

# --- Test 12: Line with whitespace / blank lines ---
printf '\n%s\n\n%s\n\n' "$TMPDIR/project-a" "$TMPDIR/project-b" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/projects.conf")
assert_eq "blank lines in projects.conf: valid" "valid" "$result"

result=$(validate_dir "$TMPDIR/other" "$TMPDIR/projects.conf")
assert_eq "blank lines in projects.conf: invalid" "invalid" "$result"

# --- Test 13: Non-existent directory in projects.conf (should skip) ---
printf '%s\n%s\n' "$TMPDIR/project-a" "$TMPDIR/project-nonexistent" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/project-a" "$TMPDIR/projects.conf")
assert_eq "skips non-existent entry, matches valid one" "valid" "$result"

# --- Test 14 (issue #1168 round b Q5): linked-spelling parity --------------
# The conf line carries the physical resolution (the writer fix); the
# caller starts from the linked spelling. The replica must judge BOTH
# spellings like wrapper_cwd_member does — this matrix leg is the
# direction the pre-fix oracle could not see.
mkdir -p "${TMPDIR:?}/linkroot/proj"
ln -s "$TMPDIR/linkroot" "$TMPDIR/linked"
printf '%s\n' "$TMPDIR/linkroot" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/linked/proj" "$TMPDIR/projects.conf")
assert_eq "physical line validates a linked-spelled cwd (#1168 b Q5)" "valid" "$result"
result=$(validate_dir "$TMPDIR/linkroot/proj" "$TMPDIR/projects.conf")
assert_eq "physical line validates the physical spelling (#1168 b Q5)" "valid" "$result"
result=$(validate_dir "$TMPDIR/other" "$TMPDIR/projects.conf")
assert_eq "unrelated cwd stays invalid over a linked fixture (#1168 b Q5)" "invalid" "$result"

# --- Test 15 (issue #1168 round c M4): the replica's /-alias refusal -------
# The "/"-refusal arm mirrors the shipped guard's alias twin (a line
# resolving to / never admits — the raw exact-match would admit here,
# so the leg is the guard's sole witness in this suite).
ln -s / "${TMPDIR:?}/rootlink2"
printf '%s\n' "$TMPDIR/rootlink2" >"$TMPDIR/projects.conf"
result=$(validate_dir "$TMPDIR/rootlink2" "$TMPDIR/projects.conf")
assert_eq "a /-resolving line never admits its own subtree (#1168 c M4)" "invalid" "$result"

# --- Version banner ---
echo ""
echo "--- Version banner ---"

printf 'DEFAULT_USER=dev\nVERSION=1.2.3\n' >"$TMPDIR/install.conf"
result=$(banner_line "$TMPDIR/install.conf")
assert_eq "banner shows version from install.conf" \
    "$(printf '%b' "  ${GREEN}SECURED BY opencode permissions kit (1.2.3)${NC}")" "$result"

result=$(banner_line "$TMPDIR/no-such-install.conf")
assert_eq "banner defaults to 0.0.0 when no conf exists" \
    "$(printf '%b' "  ${GREEN}SECURED BY opencode permissions kit (0.0.0)${NC}")" "$result"

printf 'DEFAULT_USER=dev\n' >"$TMPDIR/no-version.conf"
result=$(banner_line "$TMPDIR/no-version.conf")
assert_eq "banner defaults to 0.0.0 when conf has no VERSION line" \
    "$(printf '%b' "  ${GREEN}SECURED BY opencode permissions kit (0.0.0)${NC}")" "$result"

# --- Soft-only model (DDEV-WORKING phase 2) ---
echo ""
echo "--- Soft-only wrapper/sudoers shape ---"

WRAPPER_FILE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opencode-as-opencode"
CORE_LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/as-opencode-core.sh"
SUDOERS_FILE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/templates/sudoers.template"

# The wrapper surface spans entry + sourced core lib since #449: absence
# pins sweep BOTH files (a reintroduction in either is the regression).
if ! grep -q 'protect-projects' "$WRAPPER_FILE" && ! grep -q 'protect-projects' "$CORE_LIB"; then
    pass "wrapper no longer calls protect-projects"
else
    fail "wrapper still references protect-projects"
fi

if ! grep -qE '\-g\|--gid' "$WRAPPER_FILE" && ! grep -qE '\-g\|--gid' "$CORE_LIB"; then
    pass "wrapper has no -g/--gid docker parsing"
else
    fail "wrapper still parses -g/--gid"
fi

if ! grep -q 'OPENCODE_LAUNCH_CWD' "$WRAPPER_FILE" && ! grep -q 'OPENCODE_LAUNCH_CWD' "$CORE_LIB"; then
    pass "wrapper does not stamp OPENCODE_LAUNCH_CWD"
else
    fail "wrapper still stamps OPENCODE_LAUNCH_CWD"
fi

if ! grep -q 'CONTAINER_GROUP=' "$WRAPPER_FILE" && ! grep -q 'CONTAINER_GROUP=' "$CORE_LIB"; then
    pass "wrapper has no docker-group escalation variable"
else
    fail "wrapper still escalates via CONTAINER_GROUP"
fi

if live_src "$CORE_LIB" | grep -q 'jsonc-parser.py --tools'; then
    pass "wrapper keeps --tools project detection"
else
    fail "wrapper lost --tools detection"
fi

if live_src "$WRAPPER_FILE" | grep -q 'DOCKER_HOST' && live_src "$WRAPPER_FILE" | grep -q 'XDG_RUNTIME_DIR'; then
    pass "wrapper exports DOCKER_HOST/XDG_RUNTIME_DIR for rootless"
else
    fail "wrapper lost the rootless env exports"
fi

if live_src "$WRAPPER_FILE" | grep -q 'sudo -u opencode'; then
    pass "wrapper still execs via sudo -u opencode"
else
    fail "wrapper lost the sudo -u opencode exec"
fi

# --- #449 movement cross-checks: replica vs the REAL lib functions -------------
# The validate_dir/banner_line replicas above predate the decomposition
# and stay (their matrix is the suite's original core); these sourcing
# pins prove the MOVED code still matches them (movement purity at unit
# level — the full-script proof is the #449 purity drive + e2e). The
# moved wrapper_validate_cwd takes no arguments: it resolves CWD=$(pwd)
# itself, so the driver cds into the probe directory. Plain mkdir inside
# the registered work_new receiver -- no new scratch receiver (#283).
_vcwd_root="$TMPDIR/vcwd-root"
mkdir -p "$_vcwd_root/sub"
printf '%s\n' "$_vcwd_root" "$TMPDIR/project-b" >"$TMPDIR/vcwd.conf"
for _pair in \
    "$_vcwd_root:valid" "$_vcwd_root/sub:valid" "$TMPDIR/project-ab:invalid" \
    "$TMPDIR/other:invalid" "$TMPDIR/project-b:valid"; do
    _d="${_pair%:*}"
    _want="${_pair#*:}"
    _rep="$(validate_dir "$_d" "$TMPDIR/vcwd.conf")"
    _real="$(
        cd "$_d" || exit 1
        . "$CORE_LIB"
        PROJECTS_CONF="$TMPDIR/vcwd.conf"
        wrapper_validate_cwd
        if [ "$VALID" = true ]; then echo valid; else echo invalid; fi
    )"
    assert_eq "moved wrapper_validate_cwd matches replica ($_d) -> $_want" "$_rep" "$_real"
done

# banner: drive the moved wrapper_banner and compare its banner line
# against the replica (the section prints blank, banner, kit-name,
# blank; the replica prints the banner line only — sed 2p selects the
# banner row). Both sides render through printf here, and BOTH sides
# carry no color bytes in this drive (GREEN/CYAN/NC are unset — the
# colors are defined only in the later subshell drives), so this
# compare pins the LAYOUT bytes; the escape-fidelity hazard (dash echo
# vs escape spellings in the conf-derived stamp) is the W7
# hostile-VERSION drive's subject below, not this compare's.
_bnr="$(
    . "$CORE_LIB"
    HEADLESS=false
    VERSION=1.2.3
    wrapper_banner
)"
assert_eq "moved wrapper_banner matches the banner_line replica" \
    "$(banner_line "$TMPDIR/install.conf")" \
    "$(printf '%b' "$(printf '%s\n' "$_bnr" | sed -n '2p')")"
# #964 a W7: a hand-edited conf VERSION carrying control bytes renders
# SCRUBBED — the '?' shows in the byte's place, the raw byte never
# reaches the row (the bin/opk doctrine for the same value). The drive
# sources the core lib only: GREEN/CYAN are unset here, so the banner
# line carries no other ESC byte and the absence assert is leg-specific.
_bnr_bad="$(
    . "$CORE_LIB"
    HEADLESS=false
    VERSION="$(printf '1.2.3\033[0m')"
    wrapper_banner
)"
if printf '%s\n' "$_bnr_bad" | sed -n '2p' | grep -qF 'kit (1.2.3??0m)' &&
    ! printf '%s\n' "$_bnr_bad" | sed -n '2p' | grep -q "$(printf '\033')"; then
    pass "banner renders a hostile conf VERSION scrubbed (#964 a W7)"
else
    fail "banner must scrub control bytes from the conf VERSION (#964 a W7, out=$_bnr_bad)"
fi

# --- Version/help passthrough from ANY directory (issue #91) ---
# The official opencode installer probes `opencode --version` from $HOME
# (an invalid directory) while the kit installs; the wrapper must answer
# from the real binary instead of refusing (regression: the mid-install
# "ERROR: opencode cannot be started here" confused users). Since issue
# #91 the passthrough is its own case BEFORE the project-dir check —
# version/help must stay banner-free from valid directories too. The
# arms live in the lib's wrapper_version_passthrough since #449 — the
# pins drive the extracted function (#396 accounting).
_vp_fn="$(extract_func "$CORE_LIB" wrapper_version_passthrough)"
if [ -n "$_vp_fn" ] && printf '%s\n' "$_vp_fn" | grep -q -- '--version'; then
    pass "wrapper answers --version from any directory (installer probe)"
else
    fail "wrapper refuses --version outside a project directory"
fi

if [ -n "$_vp_fn" ] && printf '%s\n' "$_vp_fn" | grep -q 'bin/opencode "\$@"'; then
    pass "version passthrough execs the secured binary"
else
    fail "version passthrough lost the binary exec"
fi

# The passthrough must precede the refusal (exec replaces the process, the
# ERROR banner must stay unreachable for version/help args). Since #449
# both exec arms live in wrapper_version_passthrough and the precedence
# is the ENTRY's call order — pin the exact call lines.
_pass_ln="$(grep -n '^wrapper_version_passthrough "\$@"$' "$WRAPPER_FILE" | cut -d: -f1)"
_refusal_ln="$(grep -n '^wrapper_refusal$' "$WRAPPER_FILE" | cut -d: -f1)"
if [ -n "$_pass_ln" ] && [ -n "$_refusal_ln" ] && [ "$_pass_ln" -lt "$_refusal_ln" ]; then
    pass "passthrough is checked before the refusal"
else
    fail "refusal runs before the version passthrough (pass:$_pass_ln refusal:$_refusal_ln)"
fi

# --- Help in the leading flag region (#370 a E1) -----------------------------------
# `opencode run --help` (tty stdin, non-project cwd) used to hit the
# project-dir refusal instead of help: the #91 any-dir path covered
# flags in $1 only. Classification contract: a -h/--help BEFORE the
# first message argument is a help query (any-dir exec); past the first
# message argument, "--help" is message text. Sourcing pin since #449:
# the scan loop + subcommand case moved into the lib's
# wrapper_headless_classify -- source the lib and drive the REAL
# classifier (#396 accounting; the eval'd text extraction retired).
if [ -n "$(extract_func "$CORE_LIB" wrapper_headless_classify)" ]; then
    pass "leading-region help classifier present (#370 a E1)"
    # <args...> -> the classifier's msg/help state. The lib defines no
    # top-level side effects (pinned in test-as-opencode-core.sh), so
    # sourcing it inside the substitution is safe; the classifier's
    # "$@" resolves to hr_class's arguments.
    hr_class() {
        (
            . "$CORE_LIB"
            wrapper_headless_classify "$@"
            echo "msg=$_hr_msg help=$_hr_help"
        )
    }
    _got="$(hr_class run --help)"
    if [ "$_got" = "msg=false help=true" ]; then
        pass "'run --help' classifies as a help query (#370 a E1)"
    else
        fail "'run --help' classifies as a help query (got: $_got) (#370 a E1)"
    fi
    _got="$(hr_class run "please --help me")"
    if [ "$_got" = "msg=true help=false" ]; then
        pass "'--help' INSIDE a message stays message text (#370 a E1)"
    else
        fail "'--help' INSIDE a message stays message text (got: $_got) (#370 a E1)"
    fi
    _got="$(hr_class run --verbose --help)"
    if [ "$_got" = "msg=false help=true" ]; then
        pass "help behind other leading flags still a query (#370 a E1)"
    else
        fail "help behind other leading flags still a query (got: $_got) (#370 a E1)"
    fi
    # the any-dir exec for _hr_help must ALSO precede the refusal (the
    # classification is worthless if the refusal runs first) — the exec
    # lives in the lib's wrapper_version_passthrough (second arm), the
    # precedence is the entry's call order pinned above. Both the arm's
    # GATE and its EXEC are pinned here (#453 a C3): the exec count over
    # the function must be exactly 2 — the $1 case arm and the _hr_help
    # arm — so an arm reduced to `if …; then :; fi` fails loud (the
    # #370 a E1 regression).
    # Guarded count (#724 b A1, the #663 T3 class): bare grep -c
    # aborts this set -e suite before the counted fail row below.
    _vp_execs="$(printf '%s\n' "$_vp_fn" |
        grep -c 'exec /usr/bin/sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode "\$@"' || true)"
    if printf '%s\n' "$_vp_fn" | grep -q 'if \[ "\$_hr_help" = true \]; then' &&
        [ "$_vp_execs" = 2 ]; then
        pass "the _hr_help exec arm exists in wrapper_version_passthrough (#370 a E1)"
    else
        fail "the _hr_help exec arm missing from wrapper_version_passthrough (execs:$_vp_execs) (#370 a E1)"
    fi
else
    fail "leading-region help classifier present (#370 a E1)"
fi

# --- Headless mode (third-party UIs + orchestrators, issue #42) ---
# Ecosystem tools spawn opencode non-interactively: `opencode serve`
# (OpenChamber, cezar, CodeWalk — stdout parsed for the "listening on"
# line), `opencode run` (CI/eval harnesses, `--format json` stdout),
# `opencode acp` (JSON-RPC over stdio) and query subcommands. The wrapper
# must keep stdout machine-clean and must not refuse non-project CWDs
# there (worktrees, temp checkouts).
echo ""
echo "--- Headless mode (third-party tools) ---"

if live_src "$CORE_LIB" | grep -q 'HEADLESS=false' &&
    live_src "$CORE_LIB" | grep -q 'serve | acp | models | agent | providers'; then
    pass "wrapper classifies headless subcommands (serve/acp/queries)"
else
    fail "wrapper lost headless subcommand classification"
fi

if grep -q 'if \[ "\$VALID" != true \] && \[ "\$HEADLESS" != true \]; then' "$CORE_LIB"; then
    pass "headless mode skips the project-dir refusal"
else
    fail "headless mode still bound to project-dir validation"
fi

# --- Device-login cwd fallback (issue #91, Bun posix_spawn EACCES) ----------
# console/auth logins open the browser through Bun's posix_spawn, which
# fails with EACCES when the opencode process cwd is unreadable for the
# opencode user (developer home, mode 750) — the login died right after
# printing URL + code. The wrapper must move device logins to a readable
# directory (opencode home) before the exec, using the same cwd_probe as
# the serve fallback.
if grep -q '\[ "\${1:-}" = "console" \] || \[ "\${1:-}" = "auth" \]' "$CORE_LIB"; then
    pass "device logins (console/auth) have a cwd fallback branch"
else
    fail "device logins lack the cwd fallback branch (Bun EACCES crash)"
fi

if sed -n '/= "console" \] || \[ "\${1:-}" = "auth" \]/,/^fi$/p' "$CORE_LIB" | grep -q 'cwd_probe'; then
    pass "device-login fallback probes readability (cwd_probe reuse)"
else
    fail "device-login fallback does not probe readability"
fi

if sed -n '/= "console" \] || \[ "\${1:-}" = "auth" \]/,/^fi$/p' "$CORE_LIB" | grep -q 'cd "\$LOGIN_FALLBACK"'; then
    pass "device-login fallback cds before the exec"
else
    fail "device-login fallback never changes directory"
fi

# Classification is executable: source the lib and drive the REAL
# classifier against representative argument vectors (sourcing pin,
# #396 accounting — same technique as hr_class above). tty-less CI
# makes `run` (no message) headless via the stdin check — an
# interactive terminal would keep it bannered; that branch is covered
# by the `-t 0` grep below.
hl_case() { # <desc> <expected> <args...>
    _desc="$1"
    _want="$2"
    shift 2
    _got=$(
        . "$CORE_LIB"
        wrapper_headless_classify "$@"
        echo "$HEADLESS"
    )
    if [ "$_got" = "$_want" ]; then
        pass "headless: $_desc"
    else
        fail "headless: $_desc (want=$_want got=$_got)"
    fi
}
hl_case "serve is headless" true serve
hl_case "run with message is headless" true run "fix the bug"
hl_case "run --format json is headless" true run --format json "hi"
hl_case "acp is headless" true acp
hl_case "models is headless" true models
hl_case "export is headless" true export sess-123
hl_case "2x api is headless" true api GET /config
hl_case "2x auth is headless" true auth login
hl_case "1x console login is headless" true console login
hl_case "2x plugin is headless" true plugin list
hl_case "2x service is headless" true service status
hl_case "2x pair is headless" true pair
hl_case "2x update is headless" true update
hl_case "tui stays interactive" false tui
hl_case "attach stays interactive" false attach
hl_case "2x mini stays interactive" false mini
hl_case "no args stays interactive" false
hl_case "flags-only start stays interactive" false --debug

if live_src "$CORE_LIB" | grep -q '\-t 0'; then
    pass "run without message checks stdin tty (piped = headless)"
else
    fail "run lost the interactive-tty distinction"
fi

if live_src "$CORE_LIB" | grep -q 'if \[ "${1:-}" = "serve" \]; then' &&
    live_src "$CORE_LIB" | grep -q 'CONTAINER_AUTO=false'; then
    pass "serve requests container tools without prompting"
else
    fail "serve lost the silent container-tool request"
fi

# Absence pins in if-found-then-fail shape (removed 0.0.21 constructs):
# a commented-out forbidden line SHOULD keep counting (conventions.md
# "Source-counting pins") -- all legs stay bare by design.
if grep -q 'Press Enter to start opencode' "$WRAPPER_FILE" || grep -q 'Press Enter to start opencode' "$CORE_LIB"; then
    fail "wrapper still pauses on Press Enter (removed 0.0.21)"
else
    pass "no Press-Enter pause (removed 0.0.21 — the TUI shows the kit mode)"
fi

if { grep -q 'Run opencode with .*?\[Y/n\]\|Run opencode with %s? \[Y/n\]' "$WRAPPER_FILE" || grep -qF '"[Y/n]"' "$WRAPPER_FILE"; } ||
    { grep -q 'Run opencode with .*?\[Y/n\]\|Run opencode with %s? \[Y/n\]' "$CORE_LIB" || grep -qF '"[Y/n]"' "$CORE_LIB"; }; then
    fail "wrapper still asks the [Y/n] container question (removed 0.0.21)"
else
    pass "no [Y/n] container question (removed 0.0.21 — state is visible in the TUI)"
fi

if grep -q 'read -r answer' "$WRAPPER_FILE" || grep -q 'read -r answer' "$CORE_LIB"; then
    fail "wrapper still reads an interactive answer"
else
    pass "wrapper is prompt-free (no interactive reads left)"
fi

if grep -A8 '^note()' "$CORE_LIB" | grep -q '>&"\$_fd"\|>&\$_fd' && grep -A8 '^note()' "$CORE_LIB" | grep -q '_fd=2'; then
    pass "headless diagnostics go to stderr (note helper)"
else
    fail "headless diagnostics would pollute stdout"
fi

# The container-tools advisory must also route through note() — a raw
# printf to stdout would pollute `opencode run --format json` output.
# Both-file sweep (#453 a C1) over BOTH anchor spellings (#453 b D3):
# the historical raw-printf line (two leading spaces, gone with the
# note() rewrite) AND the current advisory wording (no leading spaces)
# — a plain note->printf flip on the live line must fail this pin.
if ! grep -qF 'printf "  ${GREEN}opencode will run with' "$WRAPPER_FILE" &&
    ! grep -qF 'printf "  ${GREEN}opencode will run with' "$CORE_LIB" &&
    ! grep -qF 'printf "${GREEN}opencode will run with' "$WRAPPER_FILE" &&
    ! grep -qF 'printf "${GREEN}opencode will run with' "$CORE_LIB"; then
    pass "container advisory uses note() (stdout-safe for orchestrators)"
else
    fail "container advisory prints raw to stdout"
fi

if live_src "$SUDOERS_FILE" | grep -q 'OPENCODE_SERVER_PASSWORD'; then
    pass "sudoers.template keeps OPENCODE_SERVER_PASSWORD across sudo"
else
    fail "sudoers.template drops OPENCODE_SERVER_PASSWORD (headless serve loses auth)"
fi

for marker in '#@docker-group-begin' '#@ddev-delegated-begin' '#@ddev-sandbox-begin' 'DDEV_BIN' 'OPENCODE_LAUNCH_CWD' 'protect-projects'; do
    if ! grep -q "$marker" "$SUDOERS_FILE"; then
        pass "sudoers.template free of '$marker'"
    else
        fail "sudoers.template still contains '$marker'"
    fi
done

if live_src "$SUDOERS_FILE" | grep -q 'Defaults!OPK_ENV_CMNDS env_keep += "DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME"' &&
    ! grep -q 'DDEV_DEBUG' "$SUDOERS_FILE" &&
    grep -q '(opencode) NOPASSWD: /usr/local/lib/opencode-permissions-kit/bin/opencode' "$SUDOERS_FILE" &&
    live_src "$SUDOERS_FILE" | grep -q 'socket-check \*'; then
    pass "sudoers.template keeps base RunAs + socket-check + scoped env_keep (no DDEV_DEBUG)"
else
    fail "sudoers.template lost a required rule"
fi

# --- Headless serve cwd probe (OpenChamber HTTP 500 fix) ---
# OpenChamber spawns `opencode serve` with the developer's $HOME as cwd;
# the opencode user cannot read it (UID separation), so config load for
# that directory turns into HTTP 500. The wrapper probes readability via
# cwd-check (as the opencode user) and falls back to a readable
# projects root, warning on stderr.
echo ""
echo "--- Headless serve cwd probe ---"

CWD_CHECK="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/cwd-check"

# functional: the helper itself (it only stats — runs as the test user)
result=$(sh "$CWD_CHECK" "$TMPDIR/project-a")
assert_eq "cwd-check: existing readable dir reports readable" "readable" "$result"

result=$(sh "$CWD_CHECK" "$TMPDIR/no-such-dir")
assert_eq "cwd-check: missing dir reports unreadable" "unreadable" "$result"

result=$(sh "$CWD_CHECK" "")
assert_eq "cwd-check: empty argument reports unreadable" "unreadable" "$result"

sh "$CWD_CHECK" "$TMPDIR/no-such-dir" >/dev/null 2>&1
assert_eq "cwd-check: always exits 0 (empty output = probe unavailable)" "0" "$?"

# functional: the wrapper's fallback selection (sourcing pin since #449:
# the block moved into the lib's wrapper_serve_cwd_fallback — source the
# lib, stub cwd_probe + note (later definitions win), drive the REAL
# function with $1=serve; #396 accounting)
if [ -n "$(extract_func "$CORE_LIB" wrapper_serve_cwd_fallback)" ]; then
    pass "serve cwd fallback function present"
else
    fail "serve cwd fallback function missing"
fi

# sc_serve <cwd> <readable-dirs, space-separated> — runs the sourced
# section with $1=serve, a stubbed cwd_probe and a silent note(); prints
# "fallback=<dir|none> pwd=<dir> warn=<0|1>"
sc_serve() {
    _cwd="$1"
    _readable="$2"
    (
        . "$CORE_LIB"
        HEADLESS=false
        CWD="$_cwd"
        PROJECTS_CONF="$TMPDIR/sc-projects.conf"
        SERVE_FALLBACK=""
        _warned=0
        RED='' GREEN='' CYAN='' YELLOW='' NC=''
        note() { if [ -n "$1" ]; then _warned=1; fi; }
        cwd_probe() {
            case " $_readable " in *" $1 "*) echo readable ;; *) echo unreadable ;; esac
        }
        wrapper_serve_cwd_fallback serve
        printf 'fallback=%s pwd=%s warn=%s\n' "${SERVE_FALLBACK:-none}" "$(pwd)" "$_warned"
    )
}

mkdir -p "$TMPDIR/sc-root-a" "$TMPDIR/sc-root-b" "$TMPDIR/sc-root-b/sub"
printf '%s\n' "$TMPDIR/sc-root-a" "$TMPDIR/sc-root-b" >"$TMPDIR/sc-projects.conf"

# OpenChamber case: cwd unrelated to any root (like $HOME), both roots
# readable -> first configured readable root wins, warning printed, cd done
result=$(sc_serve "$TMPDIR/other" "$TMPDIR/sc-root-a $TMPDIR/sc-root-b")
assert_eq "serve fallback: unrelated cwd -> first readable root" \
    "fallback=$TMPDIR/sc-root-a pwd=$TMPDIR/sc-root-a warn=1" "$result"

# cwd inside a root's subdir -> that root wins even though it is listed second
result=$(sc_serve "$TMPDIR/sc-root-b/sub" "$TMPDIR/sc-root-a $TMPDIR/sc-root-b")
assert_eq "serve fallback: cwd under a root -> that root (ancestor preferred)" \
    "fallback=$TMPDIR/sc-root-b pwd=$TMPDIR/sc-root-b warn=1" "$result"

# first root unreadable -> pass 2 picks the next readable one
result=$(sc_serve "$TMPDIR/other" "$TMPDIR/sc-root-b")
assert_eq "serve fallback: skips unreadable configured roots" \
    "fallback=$TMPDIR/sc-root-b pwd=$TMPDIR/sc-root-b warn=1" "$result"

# readable cwd -> no probe complaint, no fallback, no cd, no warning
result=$(sc_serve "$TMPDIR/sc-root-a" "$TMPDIR/sc-root-a")
assert_eq "serve cwd: readable cwd is left alone" \
    "fallback=none pwd=$(pwd) warn=0" "$result"

# probe unavailable (sudoers rule missing / sudo denied -> empty output)
# must NOT trigger the fallback path
sc_serve_noprobe() {
    (
        . "$CORE_LIB"
        HEADLESS=false
        CWD="$TMPDIR/other"
        PROJECTS_CONF="$TMPDIR/sc-projects.conf"
        SERVE_FALLBACK=""
        _warned=0
        RED='' GREEN='' CYAN='' YELLOW='' NC=''
        note() { if [ -n "$1" ]; then _warned=1; fi; }
        cwd_probe() { :; }
        wrapper_serve_cwd_fallback serve
        printf 'fallback=%s warn=%s\n' "${SERVE_FALLBACK:-none}" "$_warned"
    )
}
result=$(sc_serve_noprobe)
assert_eq "serve cwd: unavailable probe (empty output) changes nothing" \
    "fallback=none warn=0" "$result"

# issue #1278: the getent health gates over the last-resort fallbacks
# (the #1205 family posture / #1120 shape) — a getent SHELL FUNCTION is
# a bare-name non-verdict the gate refuses, so the fallback stays empty
# and the no-fallback note names getent; the planted answer never feeds
# the cd.
sc_serve_gate() {
    (
        . "$CORE_LIB"
        HEADLESS=false
        CWD="$TMPDIR/other"
        PROJECTS_CONF="$TMPDIR/sc-projects.conf"
        SERVE_FALLBACK=""
        _warned=0
        _notes=""
        RED='' GREEN='' CYAN='' YELLOW='' NC=''
        note() { if [ -n "$1" ]; then
            _warned=1
            _notes="$_notes|$1"
        fi; }
        cwd_probe() { echo unreadable; }
        getent() { printf 'opencode:x:4242:4242::/home/planted-answer:/bin/sh\n'; }
        wrapper_serve_cwd_fallback serve
        printf 'fallback=%s notes=%s\n' "${SERVE_FALLBACK:-none}" "$_notes"
    )
}
_scg="$(sc_serve_gate)"
if printf '%s' "$_scg" | grep -qF 'fallback=none' &&
    printf '%s' "$_scg" | grep -qF 'getent is missing or not executable' &&
    ! printf '%s' "$_scg" | grep -qF 'planted-answer'; then
    pass "serve fallback: bare-name getent refuses the last resort, note names getent (#1278)"
else
    fail "serve fallback gate arm drifted (out=$_scg) (#1278)"
fi
sc_login_gate() {
    (
        . "$CORE_LIB"
        CWD="$TMPDIR/other"
        _notes=""
        YELLOW='' NC=''
        note() { _notes="$_notes|$1"; }
        cwd_probe() { echo unreadable; }
        getent() { printf 'opencode:x:4242:4242::/home/planted-answer:/bin/sh\n'; }
        wrapper_login_cwd_fallback console
        printf 'notes=%s\n' "$_notes"
    )
}
_slg="$(sc_login_gate)"
if printf '%s' "$_slg" | grep -qF 'No login fallback — getent is missing or not executable' &&
    ! printf '%s' "$_slg" | grep -qF 'planted-answer'; then
    pass "login fallback: bare-name getent refuses the last resort, note names getent (#1278)"
else
    fail "login fallback gate arm drifted (out=$_slg) (#1278)"
fi

# static: wrapper wiring + sudoers rule
if live_src "$CORE_LIB" | grep -q 'cwd-check "\$1" 2>/dev/null || true' &&
    live_src "$CORE_LIB" | grep -q 'sudo -n -u opencode.*cwd-check'; then
    pass "wrapper probes the serve cwd via cwd-check (sudo -n, fault-tolerant)"
else
    fail "wrapper lost the fault-tolerant cwd-check probe"
fi

if live_src "$CORE_LIB" | grep -q 'OPENCHAMBER_OPENCODE_CWD'; then
    pass "serve warning names OPENCHAMBER_OPENCODE_CWD as the fix"
else
    fail "serve warning lost the OPENCHAMBER_OPENCODE_CWD hint"
fi

if live_src "$CORE_LIB" | grep -q 'getent passwd opencode'; then
    pass "serve fallback ends at the opencode user's home"
else
    fail "serve fallback lost the opencode-home last resort"
fi

if live_src "$SUDOERS_FILE" | grep -q 'bin/cwd-check \*'; then
    pass "sudoers.template gates cwd-check (NOPASSWD, opencode RunAs)"
else
    fail "sudoers.template lost the cwd-check rule"
fi

# --- OpenChamber bypass guard (issue #154, Tier 1) ---
# openchamber_guard() warns state-specifically about self-installed
# binaries (~/.opencode/bin/opencode + opencode2) and the OpenChamber
# settings pin (~/.config/openchamber/settings.json "opencodeBinary"):
#   bins + pin  -> bypass warning, fix is TWO steps (a half fix hangs
#                  OpenChamber at startup)
#   bins only   -> shadow warning (classic installer re-run)
#   pin only    -> hang warning (pin outlives deleted binaries)
#   kit policy  -> secured note, leftovers inert (Tier 2 defuses the pin)
# Functional via the static-extraction technique (HL_BLOCK et al.): the
# absolute kit paths are rewritten to TMPDIR fixtures so the block runs
# portably (no kit install needed), note() is stubbed, colors distinguish
# warning (W:) from note (C:).
echo ""
echo "--- OpenChamber bypass guard (issue #154) ---"

OC_BLOCK="$(extract_func "$CORE_LIB" openchamber_guard)"
if [ -n "$OC_BLOCK" ]; then
    pass "openchamber_guard function extractable"
else
    fail "openchamber_guard function not extractable"
fi

OC_KIT_WRAPPER="$TMPDIR/oc-kit-tree/opencode-permissions-kit/bin/opencode-as-opencode"
OC_KIT_BIN="$TMPDIR/oc-kit/kit-bin"
OC_POLICY="$TMPDIR/oc-policy.json"
mkdir -p "$(dirname "$OC_KIT_WRAPPER")" "$(dirname "$OC_KIT_BIN")"
: >"$OC_KIT_WRAPPER"
: >"$OC_KIT_BIN"
OC_BLOCK="$(printf '%s\n' "$OC_BLOCK" | sed \
    -e "s|/usr/local/bin/opencode|$OC_KIT_BIN|g" \
    -e "s|/etc/openchamber/policy.json|$OC_POLICY|g")"
# (#1012 a A9) the deployed-wrapper-literal rewrite arm is GONE: the
# guard classifies by the kit-tree suffix pattern now — no literal left
# to rewrite; the KIT_BIN + policy rewrites stay live against their
# surviving literals.
# The rewrite is verified, not trusted (#497 d N2 — the sixth
# trusted-rewrite drive, missed by the #497 c M1 sweep): none of the
# three rewritten forms may survive — a missed literal leaves real host
# operands in the guard eval and the bypass matrix becomes
# host-state-dependent (the 0.0.46a F2 class). The scratch values are
# masked before the literal grep. Read-only consequence class
# (openchamber_guard carries no write verbs), so the token scan is not
# applied here (OCV precedent: variable-bound operands make it
# false-positive-noisy).
_oc_lit="$(printf '%s\n' "$OC_BLOCK" |
    sed "s|$OC_KIT_WRAPPER|@SCRATCH@|g; s|$OC_KIT_BIN|@SCRATCH@|g; s|$OC_POLICY|@SCRATCH@|g" |
    sed 's/^[[:space:]]*//; /^#/d' | tr -d "\"'" |
    grep -F \
        -e '/usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode' \
        -e '/usr/local/bin/opencode' \
        -e '/etc/openchamber/policy.json' |
    head -n 1)"
if [ -n "$OC_BLOCK" ] && [ -z "$_oc_lit" ]; then
    pass "openchamber_guard rewrite hermetic (no host literal survives) (#497 d N2)"
elif [ -n "$OC_BLOCK" ]; then
    # extraction-empty already failed named above — only a non-empty
    # block with a surviving literal fails here (#497 e P1). Recorded
    # residual (#497 e P2): the assert covers the three REWRITTEN
    # literals; a FOREIGN new absolute literal added to the guard is
    # neither rewritten nor asserted (OCV precedent).
    fail "openchamber_guard rewrite sandbox (surviving literal:$_oc_lit) (#497 d N2, #497 e P1)"
fi

# oc_run <home> — eval the block with a stubbed note(), run the guard,
# print every non-empty note prefixed with its color stub (W: warning,
# C: note). Empty output = guard stayed quiet.
oc_run() {
    _home="$1"
    (
        HOME="$_home"
        RED='' GREEN='' CYAN='C:' YELLOW='W:' NC=''
        _oc_notes=""
        note() { if [ -n "$1" ]; then _oc_notes="$_oc_notes
$1"; fi; }
        eval "$OC_BLOCK"
        # Guarded call (#497 f rider — pre-existing): an empty OC_BLOCK
        # (extraction drift) never defines the function, and the
        # unguarded call killed the whole suite rc 127 mid-run — no
        # tally, downstream pins unseen. The guard reads the EXTRACTION
        # (the drift path empties exactly this variable). Under
        # extraction drift every warning-expectation arm reds on its
        # own; the clean-home arm
        # alone passes vacuously — its expectation IS the empty output
        # (#497 f R5) — so suite-level red rides the upstream fails
        # and the other arms.
        if [ -n "$OC_BLOCK" ]; then
            openchamber_guard
        fi
        printf '%s' "$_oc_notes"
    )
}

# fixture helper
oc_mkbin() { # <home> [names...] — real shadow binaries
    _h="$1"
    shift
    mkdir -p "$_h/.opencode/bin"
    for _n in "$@"; do echo "fake" >"$_h/.opencode/bin/$_n"; done
}

# clean home -> quiet
# rc-capture on every oc_run caller below (#499): a broken-non-empty
# OC_BLOCK (extraction truncation, the #396 class) makes the eval
# inside oc_run fatal, the subshell dies, and the bare assignment
# aborted the whole suite mid-run under set -e (empirically rc 2, no
# tally). Each arm now reds on its own rc row; without it the
# quiet-expectation arms would pass vacuously on a dead child (the
# #497 f R5 note).
mkdir -p "$TMPDIR/oc-clean"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-clean") || oc_rc=$?
assert_eq "openchamber guard: clean home child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: clean home -> quiet" "" "$out"

# bins only -> shadow warning, both names, rm -f fix, no bypass wording
mkdir -p "$TMPDIR/oc-bins"
oc_mkbin "$TMPDIR/oc-bins" opencode opencode2
oc_rc=0
out=$(oc_run "$TMPDIR/oc-bins") || oc_rc=$?
assert_eq "openchamber guard: bins only child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: bins only -> warns (shadow)" "1" \
    "$(printf '%s' "$out" | grep -c 'self-installed opencode detected')"
assert_eq "openchamber guard: bins only -> names both binaries (detect + fix lines)" "2" \
    "$(printf '%s' "$out" | grep -c 'bin/opencode .*bin/opencode2')"
assert_eq "openchamber guard: bins only -> rm -f fix, no rm -rf" "1" \
    "$(printf '%s' "$out" | grep -c 'Fix: rm -f ')"

# pin only -> hang warning + settings line fix
mkdir -p "$TMPDIR/oc-pin/.config/openchamber"
printf '{ "opencodeBinary": "%s/.opencode/bin/opencode" }\n' "$TMPDIR/oc-pin" \
    >"$TMPDIR/oc-pin/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-pin") || oc_rc=$?
assert_eq "openchamber guard: pin only child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: pin only -> hang warning" "1" \
    "$(printf '%s' "$out" | grep -c 'will hang')"
assert_eq "openchamber guard: pin only -> fix removes the settings line" "1" \
    "$(printf '%s' "$out" | grep -c 'remove the .opencodeBinary. line')"

# bins + pin -> bypass warning, BOTH steps
mkdir -p "$TMPDIR/oc-both/.config/openchamber"
oc_mkbin "$TMPDIR/oc-both" opencode opencode2
printf '{ "opencodeBinary": "/home/some-user-max-mustermann/.opencode/bin/opencode" }\n' \
    >"$TMPDIR/oc-both/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-both") || oc_rc=$?
assert_eq "openchamber guard: bins+pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: bins+pin -> bypass wording" "1" \
    "$(printf '%s' "$out" | grep -c 'OUTSIDE the kit')"
assert_eq "openchamber guard: bins+pin -> BOTH-steps fix advice" "1" \
    "$(printf '%s' "$out" | grep -c 'BOTH steps')"
assert_eq "openchamber guard: bins+pin -> fix names binaries AND settings line" "2" \
    "$(printf '%s' "$out" | grep -c -e 'rm -f ' -e 'remove the .opencodeBinary. line')"

# pin on the kit wrapper -> secured, quiet
mkdir -p "$TMPDIR/oc-wrapped/.config/openchamber"
printf '{ "opencodeBinary": "%s" }\n' "$OC_KIT_BIN" \
    >"$TMPDIR/oc-wrapped/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-wrapped") || oc_rc=$?
assert_eq "openchamber guard: pin-on-wrapper child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: pin on the kit wrapper -> quiet" "" "$out"

# A7 chain resolution (#974): a settings pin VALUE chained onto the kit
# wrapper secures like the literal -> quiet (the two-link chain
# discriminates the readlink -f walk from a one-level glance)
mkdir -p "$TMPDIR/oc-pinchain/mid" "$TMPDIR/oc-pinchain/deep"
ln -s "$OC_KIT_WRAPPER" "$TMPDIR/oc-pinchain/deep/wrapper"
ln -s "$TMPDIR/oc-pinchain/deep/wrapper" "$TMPDIR/oc-pinchain/mid/oc"
ln -s "$TMPDIR/oc-pinchain/mid/oc" "$TMPDIR/oc-pinchain/entry"
mkdir -p "$TMPDIR/oc-pinchain/.config/openchamber"
printf '{ "opencodeBinary": "%s" }\n' "$TMPDIR/oc-pinchain/entry" \
    >"$TMPDIR/oc-pinchain/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-pinchain") || oc_rc=$?
assert_eq "openchamber guard: chained-pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: pin chained onto the kit wrapper -> quiet (#974 A7)" "" "$out"

# A7 not over-recognized: a chain ending at a FOREIGN binary stays a
# hang warning
: >"$TMPDIR/oc-evil-bin"
ln -s "$TMPDIR/oc-evil-bin" "$TMPDIR/oc-pinchain/mid/evil"
ln -s "$TMPDIR/oc-pinchain/mid/evil" "$TMPDIR/oc-pinchain/entry-evil"
printf '{ "opencodeBinary": "%s" }\n' "$TMPDIR/oc-pinchain/entry-evil" \
    >"$TMPDIR/oc-pinchain/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-pinchain") || oc_rc=$?
assert_eq "openchamber guard: foreign-chain pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: a chain ending outside the kit stays a warning (#974 A7)" "1" \
    "$(printf '%s' "$out" | grep -c 'will hang')"

# empty-string pin -> unset (openchamber optionalText semantics), quiet
mkdir -p "$TMPDIR/oc-empty/.config/openchamber"
printf '{ "opencodeBinary": "" }\n' >"$TMPDIR/oc-empty/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-empty") || oc_rc=$?
assert_eq "openchamber guard: empty pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: empty pin counts as unset" "" "$out"

# kit-owned symlink -> not a shadow; the plain opencode2 shim still is
mkdir -p "$TMPDIR/oc-link/.opencode/bin"
ln -s "$OC_KIT_WRAPPER" "$TMPDIR/oc-link/.opencode/bin/opencode"
echo "sh shim" >"$TMPDIR/oc-link/.opencode/bin/opencode2"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-link") || oc_rc=$?
assert_eq "openchamber guard: kit-symlink child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: kit symlink not listed, shim still is (2 lines)" "2" \
    "$(printf '%s' "$out" | grep -c 'bin/opencode2')"
assert_eq "openchamber guard: kit symlink ignored (no pair listing)" "0" \
    "$(printf '%s' "$out" | grep -c 'bin/opencode .*bin/opencode2')"

# kit policy pins the wrapper -> secured NOTE (cyan), not a bypass warning,
# even with bins + settings pin present
printf '{ "opencodeBinary": "%s" }\n' "$OC_KIT_BIN" >"$OC_POLICY"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-both") || oc_rc=$?
assert_eq "openchamber guard: policy-secures child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: policy secures -> NOTE not WARNING" "1" \
    "$(printf '%s' "$out" | grep -c '^C:NOTE')"
assert_eq "openchamber guard: policy secures -> both leftovers called inert" "2" \
    "$(printf '%s' "$out" | grep -c 'inert')"
assert_eq "openchamber guard: policy secures -> stale settings pin named" "1" \
    "$(printf '%s' "$out" | grep -c 'settings.json is')"
assert_eq "openchamber guard: policy secures -> no bypass wording" "0" \
    "$(printf '%s' "$out" | grep -c 'OUTSIDE the kit')"
# policy + pin-only leftover (0.0.47a F2): the stale settings pin is named,
# no dangling "safe to remove:" list without binaries
oc_rc=0
out=$(oc_run "$TMPDIR/oc-pin") || oc_rc=$?
assert_eq "openchamber guard: policy+pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: policy + pin-only -> NOTE not WARNING" "1" \
    "$(printf '%s' "$out" | grep -c '^C:NOTE')"
assert_eq "openchamber guard: policy + pin-only -> stale pin named" "1" \
    "$(printf '%s' "$out" | grep -c 'settings.json is')"
assert_eq "openchamber guard: policy + pin-only -> no dangling remove list" "0" \
    "$(printf '%s' "$out" | grep -c 'safe to remove:')"
# A7 chain resolution (#974): the POLICY pin VALUE chained onto the kit
# wrapper secures like the literal — the NOTE renders, no bypass wording
printf '{ "opencodeBinary": "%s" }\n' "$TMPDIR/oc-pinchain/entry" >"$OC_POLICY"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-both") || oc_rc=$?
assert_eq "openchamber guard: chained-policy child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: policy chained onto the kit wrapper -> NOTE (#974 A7)" "1" \
    "$(printf '%s' "$out" | grep -c '^C:NOTE')"
assert_eq "openchamber guard: chained policy -> no bypass wording (#974 A7)" "0" \
    "$(printf '%s' "$out" | grep -c 'OUTSIDE the kit')"
# readlink-failure fallback legs (A7 literal pass arm, #1117 a B1): the
# pin value is the bare kit-bin literal while its library dir is WIPED
# — readlink -f fails, the raw value falls through to the literal arm:
# settings counts as unset (quiet), policy secures (NOTE).
# Destroys the oc-kit fixture dir: LAST arms using OC_KIT_BIN.
rm -rf "${TMPDIR:?}/oc-kit"
printf '{ "opencodeBinary": "%s" }\n' "$OC_KIT_BIN" \
    >"$TMPDIR/oc-pinchain/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-pinchain") || oc_rc=$?
assert_eq "openchamber guard: wiped-library literal pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: wiped library, literal settings pin -> quiet via the fallback arm (#1117 a B1)" "" "$out"
printf '{ "opencodeBinary": "%s" }\n' "$OC_KIT_BIN" >"$OC_POLICY"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-both") || oc_rc=$?
assert_eq "openchamber guard: wiped-library policy child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: wiped library, literal policy -> NOTE via the fallback arm (#1117 a B1)" "1" \
    "$(printf '%s' "$out" | grep -c '^C:NOTE')"
: >"$OC_POLICY"
# A2 relative-value guard (#1117 a A2): a RELATIVE pin value never
# resolves (it would classify against this process's CWD, not the spawn
# CWD) — the deterministic pre-#974 verdict stands: a hang warning.
# The run happens FROM a hostile scratch cwd whose bin/oc resolves onto
# the kit-tree wrapper, so the arm discriminates the guard itself
# (#1117 b-M1): deleting the `/*)` guard lets readlink -f resolve the
# value kit-shaped from this cwd and the verdict flips to quiet.
mkdir -p "$TMPDIR/oc-hostile/bin"
ln -s "$OC_KIT_WRAPPER" "$TMPDIR/oc-hostile/bin/oc"
printf '{ "opencodeBinary": "bin/oc" }\n' \
    >"$TMPDIR/oc-pinchain/.config/openchamber/settings.json"
oc_rc=0
out=$(cd "$TMPDIR/oc-hostile" && oc_run "$TMPDIR/oc-pinchain") || oc_rc=$?
assert_eq "openchamber guard: relative-pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: a relative pin value keeps the deterministic warning (#1117 a A2)" "1" \
    "$(printf '%s' "$out" | grep -c 'will hang')"
: >"$OC_POLICY"

# settings.json without the key -> quiet
mkdir -p "$TMPDIR/oc-otherkey/.config/openchamber"
printf '{ "theme": "dark", "port": 3000 }\n' \
    >"$TMPDIR/oc-otherkey/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-otherkey") || oc_rc=$?
assert_eq "openchamber guard: foreign-keys child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: foreign settings keys -> quiet" "" "$out"

# untrusted pin value must never reach the output (printf %b expansion,
# $(...) smuggling — only file and key are named)
mkdir -p "$TMPDIR/oc-evil/.config/openchamber"
printf '{ "opencodeBinary": "/tmp/x\\n\\033[31mFAKE $(touch %s/pwned)" }\n' "$TMPDIR" \
    >"$TMPDIR/oc-evil/.config/openchamber/settings.json"
oc_rc=0
out=$(oc_run "$TMPDIR/oc-evil") || oc_rc=$?
assert_eq "openchamber guard: evil-pin child exits 0 (#499)" "0" "$oc_rc"
assert_eq "openchamber guard: pin VALUE never printed" "0" \
    "$(printf '%s' "$out" | grep -c 'FAKE')"
if [ -e "$TMPDIR/pwned" ]; then
    assert_eq "openchamber guard: pin value not executed" "0" "1"
else
    assert_eq "openchamber guard: pin value not executed" "1" "1"
fi

# static wiring: the wrapper calls the guard and links the how-to
if live_src "$WRAPPER_FILE" | grep -q '^openchamber_guard$' &&
    live_src "$CORE_LIB" | grep -q 'docs/how-to/openchamber.md'; then
    pass "wrapper calls openchamber_guard and links the how-to"
else
    fail "wrapper lost the openchamber_guard call or how-to link"
fi

# --- #935 W9: the shadow warning resolves the full symlink chain --------------
# wrapper_path_shadow_warning compared `command -v opencode` LITERALLY
# against the deployed symlink, so a user convenience symlink chained onto
# wrapper's own real path ($SELF) and the kit-tree suffix pattern. Drive:
# the function is extracted, its KIT_BIN literal rewritten to a scratch
# stand-in (the wrapper membership is the suffix pattern — no wrapper
# literal left to rewrite, #1012 a A9), and PATH/SELF pointed at scratch
# fixtures (#497 d N2 rewrite discipline, hermeticity asserted). This
# block has ONE live rewrite arm (KIT_BIN); the surviving-literal grep
# leg stays as the reintroduction tripwire (#1012 b AB3, wording fixed
# #1012 c AC5 — the two-arm inventory belongs to the openchamber block).
echo ""
echo "--- shadow warning chain resolution (#935 W9) ---"

PSW_BLOCK="$(extract_func "$CORE_LIB" wrapper_path_shadow_warning)"
PSW_KITWRAPPER="$TMPDIR/psw-kit-wrapper" # stands in for the deployed real path
PSW_KITBIN="$TMPDIR/psw-kit-bin"         # stands in for /usr/local/bin/opencode
printf '#!/bin/sh\nexit 0\n' >"$PSW_KITWRAPPER"
chmod 755 "$PSW_KITWRAPPER"           # executable: command -v must FIND the chain fixtures
ln -s "$PSW_KITWRAPPER" "$PSW_KITBIN" # the deployed shape: a symlink to the wrapper
PSW_BLOCK="$(printf '%s\n' "$PSW_BLOCK" | sed \
    -e "s|/usr/local/bin/opencode|$PSW_KITBIN|g")"
# (#1012 a A9) the wrapper-literal sed arm is gone: the membership is the
# kit-tree suffix pattern — no wrapper literal survives to rewrite.
_psw_lit="$(printf '%s\n' "$PSW_BLOCK" |
    sed 's/^[[:space:]]*#.*$//' |
    grep -F \
        -e '/usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode' \
        -e '/usr/local/bin/opencode' |
    head -n 1)"
if [ -n "$PSW_BLOCK" ] && [ -z "$_psw_lit" ]; then
    pass "shadow-warning rewrite hermetic (no kit literal survives) (#935 W9)"
else
    fail "shadow-warning extraction/rewrite drifted (#935 W9)"
fi

# psw_run <self> <path-dir> [pre-body] — eval the rewritten block with a stubbed
# note(), run the section, print every non-empty note (empty = quiet).
# Controlled PATH (#sandbox rule): fixture dir + the function's one
# external (readlink) — never the ambient PATH, which on kit-installed
# dev hosts carries the real /usr/local/bin/opencode the rewritten
# constants deliberately do NOT match.
psw_run() {
    _psw_self="$1"
    _psw_dir="$2"
    _psw_pre="${3:-}"
    (
        PATH="$_psw_dir:$PSW_UTILS"
        RED='' GREEN='' CYAN='' YELLOW='W:' NC=''
        _psw_notes=""
        note() { if [ -n "$1" ]; then _psw_notes="$_psw_notes
$1"; fi; }
        SELF="$_psw_self"
        # Arm-local pre-body (#1204 a Q2): eval'd after the block, before
        # the call — e.g. a shell function that makes command -v print
        # the bare name. Empty for every W9 arm. Fails LOUD (#1204 b R3):
        # a broken snippet lands in the notes instead of dying masked
        # behind the call site's || true — the quiet arms red on it.
        [ -z "$_psw_pre" ] || eval "$_psw_pre" ||
            _psw_notes="psw_run pre-body eval failed (#1204 b R3)"
        # Guarded call (the oc_run precedent): an empty PSW_BLOCK
        # (extraction drift) never defines the function; the
        # warning-expectation arms red on their own and the quiet arms
        # pass vacuously on the dead child, so the extraction fail above
        # carries the suite red.
        if [ -n "$PSW_BLOCK" ]; then
            eval "$PSW_BLOCK"
            wrapper_path_shadow_warning
        fi
        printf '%s' "$_psw_notes"
    )
}

mkdir -p "$TMPDIR/psw-chain" "$TMPDIR/psw-kitbin-link" "$TMPDIR/psw-self-link" \
    "$TMPDIR/psw-foreign" "$TMPDIR/psw-foreign-link" "$TMPDIR/psw-empty"
# Scratch utils dir (tests/AGENTS.md "Test sandbox", the controlled-PATH
# rule): the drive's one external (readlink) via symlink -- never the
# ambient PATH tail, a host /usr/bin/opencode would false-red the
# psw-empty arm (#972 a C3).
PSW_UTILS="$TMPDIR/psw-utils"
mkdir -p "$PSW_UTILS"
if command -v readlink >/dev/null 2>&1; then
    ln -s "$(command -v readlink)" "$PSW_UTILS/readlink"
else
    # Guarded like the wave's other fixture builders (#972 a F2): a raw
    # set -e abort on the missing ln target carries no fail row — the
    # stub reds every psw arm's assert instead.
    fail "psw utils: readlink not found on the suite PATH — W9 arms cannot run (#972 a F2)"
    printf '#!/bin/sh\nexit 97\n' >"$PSW_UTILS/readlink"
    chmod 755 "$PSW_UTILS/readlink"
fi
ln -s "$PSW_KITBIN" "$TMPDIR/psw-chain/opencode"         # W9 shape: two hops onto the kit wrapper
ln -s "$PSW_KITBIN" "$TMPDIR/psw-kitbin-link/opencode"   # one hop: the deployed-symlink shape
ln -s "$PSW_KITWRAPPER" "$TMPDIR/psw-self-link/opencode" # chain ending at $SELF (checkout dev)
printf '#!/bin/sh\nexit 0\n' >"$TMPDIR/psw-foreign/opencode"
chmod 755 "$TMPDIR/psw-foreign/opencode"
ln -s "$TMPDIR/psw-foreign/opencode" "$TMPDIR/psw-foreign-link/opencode"

out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-chain") || true
assert_eq "chained user symlink onto the kit wrapper -> quiet (#935 W9)" "" "$out"
out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-kitbin-link") || true
assert_eq "PATH hit one hop from the kit wrapper (deployed-symlink shape) -> quiet (#935 W9)" "" "$out"
out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-self-link") || true
assert_eq "chain ending at \$SELF (checkout wrapper) -> quiet (#935 W9)" "" "$out"
out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-empty") || true
assert_eq "no opencode on PATH -> quiet (#935 W9)" "" "$out"
out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-foreign") || true
assert_eq "foreign real binary on PATH -> warns (#935 W9)" "1" \
    "$(printf '%s' "$out" | grep -c 'not the kit wrapper')"
out=$(psw_run "$PSW_KITWRAPPER" "$TMPDIR/psw-foreign-link") || true
assert_eq "symlink chained onto a foreign binary -> warns (chain must not over-accept) (#935 W9)" "1" \
    "$(printf '%s' "$out" | grep -c 'not the kit wrapper')"

# --- #1120: the relative-PATH leg -------------------------------------------
# The W9 drive above plants only ABSOLUTE PATH dirs, so the relative leg is
# undriven. command -v output is operator-influenced through PATH: with a
# RELATIVE PATH component it returns a cwd-relative value, and pre-#1120
# logic resolved it with readlink -f against THIS process's cwd. Both arms
# run FROM a hostile scratch cwd, so the first arm discriminates the gate
# itself (the #1117 b-M1 idiom): deleting the /*) guard lets the resolve
# run cwd-colluded and the verdict flips from quiet to warn.
mkdir -p "$TMPDIR/psw-hostile/relbin"
printf '#!/bin/sh\nexit 0\n' >"$TMPDIR/psw-hostile/relbin/opencode"
chmod 755 "$TMPDIR/psw-hostile/relbin/opencode"
# psw_run's PATH arg holds the RELATIVE component verbatim — command -v
# then reports the cwd-relative value the gate exists to refuse.
out=$(cd "$TMPDIR/psw-hostile" && psw_run "$PSW_KITWRAPPER" relbin) || true
assert_eq "relative PATH hit -> quiet, never cwd-classified (#1120)" "" "$out"
# The suppression direction, the issue's probed mechanism: the same
# relative hit linked onto a kit-SUFFIX-shaped plain file planted in the
# hostile cwd — readlink -f classifies _psw_kit=1 and the warning dies,
# cwd-colluded rather than PATH-grounded. Gated and guardless logic are
# quiet ALIKE here (the verdict flip lives in the arm above), so this arm
# pins the mechanism, not the gate.
mkdir -p "$TMPDIR/psw-hostile/evil/opencode-permissions-kit/bin" \
    "$TMPDIR/psw-hostile/relbin2"
printf '#!/bin/sh\nexit 0\n' \
    >"$TMPDIR/psw-hostile/evil/opencode-permissions-kit/bin/opencode-as-opencode"
chmod 755 "$TMPDIR/psw-hostile/evil/opencode-permissions-kit/bin/opencode-as-opencode"
ln -s "$TMPDIR/psw-hostile/evil/opencode-permissions-kit/bin/opencode-as-opencode" \
    "$TMPDIR/psw-hostile/relbin2/opencode"
out=$(cd "$TMPDIR/psw-hostile" && psw_run "$PSW_KITWRAPPER" relbin2) || true
assert_eq "relative hit resolving kit-shaped from a hostile cwd -> quiet (#1120)" "" "$out"
# The bare-name leg (#1204 a Q2): a shell FUNCTION named opencode makes
# command -v print the bare name (the twin's #972 a B3 arm shape,
# test-bypass-guard.sh:161) — the gate refuses it like every
# non-absolute result. Discriminating: with the gate deleted, the bare
# name readlink-resolves against this cwd and the warning prints.
out=$(psw_run "$PSW_KITWRAPPER" "$PSW_UTILS" 'opencode() { :; }') || true
assert_eq "bare-name command -v hit (shell function) -> quiet (#1204 a Q2)" "" "$out"

# --- Container-tool detection from the final merged config (issue #81) ---
# The wrapper asks opencode itself (`opencode debug config`, run as the
# opencode user from the cwd) for the session's FINAL permission config and
# applies the broad-allow detection to that — a broad allow in the opencode
# user's global config counts too. Only when the probe returns nothing does
# it fall back to the pre-#81 project-only scan.
echo ""
echo "--- Merged-config container detection (issue #81) ---"

# static: the probe is wired as designed (fault-tolerant, no prompt)
if live_src "$CORE_LIB" | grep -q '/usr/bin/sudo -n -u opencode' && live_src "$CORE_LIB" | grep -q 'bin/opencode debug config'; then
    pass "wrapper probes the merged config via opencode debug config (sudo -n)"
else
    fail "wrapper lost the opencode debug config probe"
fi

# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the merged-config call must precede the
# project-file fallback — swapped, a present project config would
# shadow the merged one. Missing anchor fails loud.
_oc_merged_ln=$(live_src "$CORE_LIB" | grep -nF 'tools_from_config -' | head -1 | cut -d: -f1) || true
_oc_proj_ln=$(live_src "$CORE_LIB" | grep -nF 'tools_from_config "$PROJECT_CONFIG"' | head -1 | cut -d: -f1) || true
if [ -n "$_oc_merged_ln" ] && [ -n "$_oc_proj_ln" ] && [ "$_oc_merged_ln" -lt "$_oc_proj_ln" ]; then
    pass "wrapper evaluates the merged config first, project file as fallback""\
 (order: merged $_oc_merged_ln < project $_oc_proj_ln)"
else
    fail "wrapper merged/project order violated""\
 (merged: ${_oc_merged_ln:-missing}, project: ${_oc_proj_ln:-missing})"
fi

# --- #249: tools_from_config runs the parser isolated (-I) ------------------------
# The wrapper's own function names the deployed LIBDIR path (unpinnable
# hermetically), so the wiring pin greps the real call site behind the
# comment-strip rider; the mechanism pin (shadow pair) runs at
# REAL_PARSER below, where the parser path is in hand.
if live_src "$CORE_LIB" | grep -q 'python3 -I /usr/local/lib/opencode-permissions-kit/py/jsonc-parser.py --tools'; then
    pass "tools_from_config invokes the parser with -I (#249)"
else
    fail "tools_from_config must run python3 -I (ambient env must not steer it) (#249)"
fi

# --- #248: the wrapper's bounded probes gate on the two-class timeout probe -------
# Sabotage discriminator: reverting a gate to presence-only reintroduces
# the `command -v timeout ...; then` GATE shape — the helper's own
# first class is the `command -v ... && timeout 2 true` pair, which the
# count pin above already requires.
_w248="$(live_src "$CORE_LIB" | grep -c 'if _opk_timeout_ok; then' || true)"
if [ "${_w248:-0}" -ge 4 ]; then
    pass "all four wrapper probe gates use _opk_timeout_ok ($_w248 sites) (#248)"
else
    fail "wrapper probe gates must use the two-class timeout probe (found ${_w248:-0}) (#248)"
fi
if live_src "$WRAPPER_FILE" | grep -q 'command -v timeout >/dev/null 2>&1; then' ||
    live_src "$CORE_LIB" | grep -q 'command -v timeout >/dev/null 2>&1; then'; then
    fail "wrapper must not gate probes on presence-only timeout checks (#248)"
else
    pass "no presence-only timeout gate remains in the wrapper (#248)"
fi

# --- #453 a A1: the re-wrapped "Running WITHOUT container tools" warning ---------
# must render byte-identical to the original single-line string: the
# house `""\` continuation idiom keeps exactly ONE content space at the
# join (a continuation indented into the string adds bytes to the
# rendered output -- the A1 regression, first caught in review round a
# after the purity drive had missed this arm). Sourcing pin on
# wrapper_container_resolve, podman-socket-unreachable arm, colors
# blanked so the assert compares the message bytes themselves.
_wrap_out="$(
    . "$CORE_LIB"
    HEADLESS=false
    RED='' GREEN='' CYAN='' YELLOW='' NC=''
    CONTAINER_REQUESTED=true
    CONTAINER_BACKEND=podman-rootless
    OPENCODE_PODMAN_SOCKET=unix:///run/podman/podman.sock
    _w=""
    note() {
        if [ -n "$1" ]; then
            if [ -n "$_w" ]; then _w="$_w
$1"; else _w="$1"; fi
        fi
    }
    sock_reachable() { return 1; }
    wrapper_container_resolve
    printf '%s' "$_w"
)"
assert_eq "wrapped container warning renders with one join space (#453 a A1)" \
    "$(printf 'WARNING: podman-rootless socket not reachable (unix:///run/podman/podman.sock).\nRunning WITHOUT container tools — not downgrading to a root-equivalent path.')" \
    "$_wrap_out"

# --- #660 (#606 a M4): no numeric fallback on the XDG uid probe ------------------
# With the opencode user missing (half-uninstalled kit) the old probe
# yielded 0 and pointed XDG_RUNTIME_DIR at ROOT's runtime dir — with a
# configured backend and a reachable socket, container tools failed with
# a confusing socket error instead of the loud degradation every other
# unreachable state prints here. Four arms: both backends, user present
# (uid flows into the runtime dir) vs missing (loud warning, container
# tools off, no vars set). id is stubbed as a function — the probe is
# the only caller on this path.
_m4_run() { # <backend> <id-exit-rc: 0=user exists (uid 4242), 1=missing>
    (
        . "$CORE_LIB"
        HEADLESS=false
        RED='' GREEN='' CYAN='' YELLOW='' NC=''
        CONTAINER_REQUESTED=true
        CONTAINER_BACKEND="$1"
        OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock
        OPENCODE_PODMAN_SOCKET=unix:///run/user/1000/podman/podman.sock
        _w=""
        note() {
            if [ -n "$1" ]; then
                if [ -n "$_w" ]; then _w="$_w
$1"; else _w="$1"; fi
            fi
        }
        sock_reachable() { return 0; }
        if [ "$2" = 0 ]; then id() { echo 4242; }; else id() { return 1; }; fi
        wrapper_container_resolve
        printf 'XDG=[%s] DOCKER=[%s] REQ=[%s] WARN=[%s]' \
            "$CONTAINER_XDG" "$CONTAINER_DOCKER_HOST" "$CONTAINER_REQUESTED" "$_w"
    )
}
_m4a=$(_m4_run docker-rootless 0)
if [ "$_m4a" = "XDG=[/run/user/4242] DOCKER=[unix:///run/user/1000/docker.sock] REQ=[true] WARN=[]" ]; then
    pass "docker-rootless: uid probe result flows into XDG_RUNTIME_DIR (#660)"
else
    fail "docker-rootless must derive the runtime dir from the live uid (#660, got $_m4a)"
fi
_m4b=$(_m4_run docker-rootless 1)
case "$_m4b" in
    'XDG=[] DOCKER=[] REQ=[false] WARN=[WARNING: the opencode user is missing'*)
        pass "docker-rootless: missing user degrades loudly, never /run/user/0 (#660)"
        ;;
    *)
        fail "docker-rootless must warn and disable on a missing user (#660, got $_m4b)"
        ;;
esac
_m4c=$(_m4_run podman-rootless 0)
if [ "$_m4c" = "XDG=[/run/user/4242] DOCKER=[unix:///run/user/1000/podman/podman.sock] REQ=[true] WARN=[]" ]; then
    pass "podman-rootless socket path: uid probe result flows into XDG_RUNTIME_DIR (#660)"
else
    fail "podman-rootless must derive the runtime dir from the live uid (#660, got $_m4c)"
fi
_m4d=$(_m4_run podman-rootless 1)
case "$_m4d" in
    'XDG=[] DOCKER=[] REQ=[false] WARN=[WARNING: the opencode user is missing'*)
        pass "podman-rootless: missing user degrades loudly, never /run/user/0 (#660)"
        ;;
    *)
        fail "podman-rootless must warn and disable on a missing user (#660, got $_m4d)"
        ;;
esac
# absence leg RAW by design (conventions, "Source-counting pins"): a
# commented-out survivor of the numeric fallback must keep failing here
if grep -qF 'id -u opencode 2>/dev/null || echo 0' "$CORE_LIB"; then
    fail "the numeric uid fallback must be gone from the wrapper lib (#660)"
else
    pass "no numeric uid fallback remains in the wrapper lib (#660)"
fi

# --- #670 a L3: the podman-CLI arm degrades on a missing user too ----------------
# Daemonless path (no socket to probe) — the uid probe is the only
# half-uninstall signal; podman is a FUNCTION so command -v finds it
# without a host binary.
_m4_run_cli() { # <id-exit-rc: 0=user exists, 1=missing>
    (
        . "$CORE_LIB"
        HEADLESS=false
        RED='' GREEN='' CYAN='' YELLOW='' NC=''
        CONTAINER_REQUESTED=true
        CONTAINER_BACKEND=podman-rootless
        unset OPENCODE_PODMAN_SOCKET
        _w=""
        note() {
            if [ -n "$1" ]; then
                if [ -n "$_w" ]; then _w="$_w
$1"; else _w="$1"; fi
            fi
        }
        sock_reachable() { return 0; }
        podman() { :; }
        if [ "$1" = 0 ]; then id() { echo 4242; }; else id() { return 1; }; fi
        wrapper_container_resolve
        printf 'PODMAN=[%s] REQ=[%s] WARN=[%s]' "$CONTAINER_PODMAN" "$CONTAINER_REQUESTED" "$_w"
    )
}
_m4e=$(_m4_run_cli 0)
if [ "$_m4e" = "PODMAN=[true] REQ=[true] WARN=[]" ]; then
    pass "podman-CLI path resolves with container tools when the user exists (#670 a L3)"
else
    fail "podman-CLI path must resolve with a present user (#670 a L3, got $_m4e)"
fi
_m4f=$(_m4_run_cli 1)
case "$_m4f" in
    'PODMAN=[] REQ=[false] WARN=[WARNING: the opencode user is missing'*)
        pass "podman-CLI path degrades loudly on a missing user (#670 a L3)"
        ;;
    *)
        fail "podman-CLI path must degrade on a missing user (#670 a L3, got $_m4f)"
        ;;
esac

# functional: source the lib's detection section, stub the probe + note,
# run the REAL parser (sourcing pin since #449, #396 accounting — same
# technique as HL/sc_serve: later definitions override the lib's)
if [ -n "$(extract_func "$CORE_LIB" wrapper_container_detect)" ]; then
    pass "detection section function present"
else
    fail "detection section function missing"
fi

mkdir -p "$TMPDIR/dt-project"
REAL_PARSER="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/py/jsonc-parser.py"

# --- #249 mechanism pair: the parser tools_from_config runs survives a shadow -----
# -I keeps the real json module against a functional PYTHONPATH shadow
# (the os.py lesson from #244: json is imported by the parser at call
# time, not preloaded); the control arm proves the shadow is genuinely
# hostile — without it the -I pin would pass vacuously.
_shadow_dir="$TMPDIR/py-shadow-249"
mkdir -p "$_shadow_dir" "$TMPDIR/shadow-proj"
printf 'raise SystemExit("shadow json imported")\n' >"$_shadow_dir/json.py"
printf '{ "permission": { "bash": { "docker *": "allow" } } }\n' >"$TMPDIR/shadow-proj/opencode.jsonc"
if PYTHONPATH="$_shadow_dir" python3 -I "$REAL_PARSER" --tools "$TMPDIR/shadow-proj/opencode.jsonc" 2>/dev/null |
    grep -q '^docker$'; then
    pass "parser under -I ignores a functional json.py shadow (PYTHONPATH) (#249)"
else
    fail "-I must keep the real json module against a PYTHONPATH shadow (#249)"
fi
if PYTHONPATH="$_shadow_dir" python3 "$REAL_PARSER" --tools "$TMPDIR/shadow-proj/opencode.jsonc" >/dev/null 2>&1; then
    fail "control arm: bare python3 must pick the shadow (vacuous -I pin) (#249)"
else
    pass "control arm: bare python3 picks the shadow json.py (#249)"
fi

# dt_run <merged-json|EMPTY> <project-file|-> <project-content>
# Prints "tools=[...] requested=.. auto=.. banner=.." (banner counts the
# non-empty note() calls the section makes).
dt_run() {
    _merged="$1"
    _proj="$2"
    _content="$3"
    (
        cd "$TMPDIR/dt-project" || exit 1
        rm -f opencode.jsonc opencode.json
        if [ "$_proj" != "-" ]; then printf '%s\n' "$_content" >"$_proj"; fi
        . "$CORE_LIB"
        HEADLESS=false
        _banner=0
        note() { if [ -n "$1" ]; then _banner=$((_banner + 1)); fi; }
        merged_config() {
            if [ "$_merged" = "EMPTY" ]; then return 0; fi
            printf '%s\n' "$_merged"
        }
        tools_from_config() { command python3 "$REAL_PARSER" --tools "$@" 2>/dev/null; }
        stop_merged_config_service() { :; }
        wrapper_container_detect run >/dev/null
        printf 'tools=[%s] requested=%s auto=%s banner=%s\n' \
            "$(printf '%s' "$PROJECT_TOOLS" | tr '\n' ' ')" "$CONTAINER_REQUESTED" "$CONTAINER_AUTO" "$_banner"
    )
}

# issue #81 core: broad allows live in the GLOBAL config only (no project
# file) — the merged debug-config output carries them
result=$(dt_run '{ "permission": { "bash": { "*": "allow", "docker *": "allow", "docker-compose *": "deny", "sudo docker *": "deny", "ddev *": "allow", "sudo ddev *": "deny", "ddev auth ssh*": "deny" } } }' - '')
assert_eq "merged: global-config allows → docker+ddev, session requested" \
    "tools=[docker ddev] requested=true auto=true banner=1" "$result"

# merged config without broad allows → nothing enabled, no banner
result=$(dt_run '{ "permission": { "bash": { "ls *": "allow" } } }' - '')
assert_eq "merged: no broad allows → no tools" \
    "tools=[] requested=false auto=false banner=0" "$result"

# probe failed (EMPTY output) + project opencode.jsonc → fallback finds it
result=$(dt_run EMPTY opencode.jsonc '{ "permission": { "bash": { "docker *": "allow" } } }')
assert_eq "fallback: project opencode.jsonc scanned when probe is empty" \
    "tools=[docker] requested=true auto=true banner=1" "$result"

# probe failed + only opencode.json → the .json variant is picked
result=$(dt_run EMPTY opencode.json '{ "permission": { "bash": { "ddev *": "allow" } } }')
assert_eq "fallback: opencode.json variant scanned" \
    "tools=[ddev] requested=true auto=true banner=1" "$result"

# probe SUCCEEDED and says no tools → authoritative; the project file's
# allow must NOT re-enable them through the fallback
result=$(dt_run '{ "permission": { "bash": { "docker *": "deny" } } }' opencode.jsonc '{ "permission": { "bash": { "docker *": "allow" } } }')
assert_eq "merged: successful probe is authoritative (no project fallback)" \
    "tools=[] requested=false auto=false banner=0" "$result"

# probe answered an ERROR OBJECT (cold-start failure, parser exit 3) → not
# trustworthy → the project fallback fires despite non-empty probe output
result=$(dt_run '{ "error": "service starting" }' opencode.jsonc '{ "permission": { "bash": { "docker *": "allow" } } }')
assert_eq "merged: error-object probe falls back to the project scan" \
    "tools=[docker] requested=true auto=true banner=1" "$result"

# 2.x: the probe's background service is stopped again (stale-config guard)
if live_src "$CORE_LIB" | grep -q 'stop_merged_config_service()' &&
    live_src "$CORE_LIB" | grep -q 'service stop'; then
    pass "wrapper stops the 2.x probe service (stale-config guard)"
else
    fail "wrapper lost the probe service stop"
fi

# the probe is time-bounded: a 2.x service blocked from its port makes
# `debug config` retry forever (port is per channel, not per user) — the
# wrapper must fall through instead of hanging even --version
if live_src "$CORE_LIB" | grep -q 'timeout 10' && live_src "$CORE_LIB" | grep -q 'timeout 5'; then
    pass "probe + service stop are time-bounded (port-collision hang)"
else
    fail "wrapper lost the probe/stop timeouts"
fi

# the OPENCODE_MAJOR fallback probe is bounded too (0.0.43a F3): the same
# issue-#80 hang must not block every start when install.conf lacks the
# stamp — timeout + head -1, failure/empty means major 1. Since 0.0.44a
# V21 the unstamped path REUSES the advisories probe's ADV_LINE (the same
# bounded --version first line — a second serial probe only added fail-
# open delay); the direct fallback stays bounded for advisories-less
# stamps and covers the pre-advisories cohort.
if live_src "$CORE_LIB" | grep -qF '_MAJOR_SRC="${ADV_LINE:-}"' &&
    live_src "$CORE_LIB" | grep -qF 'case "$_MAJOR_SRC" in' &&
    live_src "$CORE_LIB" | grep -q '_MAJOR_SRC=$(timeout 10'; then
    pass "OPENCODE_MAJOR fallback probe reuses ADV_LINE, direct fallback bounded (0.0.43a F3, 0.0.44a V21)"
else
    fail "OPENCODE_MAJOR fallback probe is unbounded or duplicated (0.0.43a F3, 0.0.44a V21)"
fi

# the serve fallback cd is guarded like the login twin (0.0.43a F4): the
# fallback was probed AS opencode — the invoking developer may lack
# traversal, and under set -e an unguarded cd would kill serve.
if grep -qF 'cd "$SERVE_FALLBACK" 2>/dev/null || true' "$CORE_LIB"; then
    pass "serve fallback cd fails open (0.0.43a F4)"
else
    fail "serve fallback cd aborts on failure (0.0.43a F4)"
fi

# probe failed + no project config → nothing
result=$(dt_run EMPTY - '')
assert_eq "fallback: no project config → no tools" \
    "tools=[] requested=false auto=false banner=0" "$result"

# --- opencode 2.x session servers: --standalone gating (issue #80) ---
# 2.x runs tools in a shared background service whose env never saw the
# wrapper's DOCKER_HOST — session commands (TUI default, run, mini) get
# --standalone (private server child, full env). 1.x never gets the flag
# (unknown there); an explicit --server/--standalone wins.
echo ""
echo "--- 2.x standalone gating (issue #80) ---"

SM_BLOCK="$(extract_func "$CORE_LIB" standalone_mode)"
if [ -n "$SM_BLOCK" ]; then
    pass "standalone_mode function extractable"
else
    fail "standalone_mode function not extractable"
fi

sm_case() { # <expected: none|append|after-first> <OPENCODE_MAJOR> <args...>
    _want="$1"
    OPENCODE_MAJOR="$2"
    shift 2
    _got=$(
        eval "$SM_BLOCK"
        standalone_mode "$@"
    )
    if [ "$_got" = "$_want" ]; then
        pass "standalone: $3${*:+ }-> $_want"
    else
        fail "standalone: args=[$*] want=$_want got=$_got"
    fi
}
sm_case none 1
sm_case none 1 run "fix"
sm_case none ""
sm_case append 2
sm_case append 2 --debug
sm_case append 2 --port 57222
sm_case after-first 2 run "fix the bug"
sm_case after-first 2 mini
sm_case none 2 serve --port 4199
sm_case none 2 models
sm_case none 2 debug config
sm_case none 2 run --server http://127.0.0.1:1 "hi"
sm_case none 2 --standalone
sm_case none 2 run --standalone "hi"

# arg rewriting: the wrapper's case block inserts/appends correctly
if live_src "$WRAPPER_FILE" | grep -q 'case \$(standalone_mode "\$@")' &&
    live_src "$WRAPPER_FILE" | grep -q 'set -- "\$_sub" --standalone "\$@"'; then
    pass "wrapper rewrites args via standalone_mode"
else
    fail "wrapper lost the standalone arg rewriting"
fi

# runtime fallback detects 2.x from --version output
if grep -q '"opencode v2"\*) OPENCODE_MAJOR=2' "$CORE_LIB"; then
    pass "wrapper runtime-detects 2.x (fallback without stamp)"
else
    fail "wrapper lost the 2.x runtime detection"
fi

# --- #935 W4: conf-key reads have explicit empty-default semantics -----------
# Since the conf-idiom conversion (#967 D9/#973 seam close) the entry
# reads install.conf by single-key extraction behind pre-initialized
# keys: a key the conf does not carry stays at its pre-init value, and
# a CALLING-shell export of a consumed key cannot survive a conf that
# lacks it — "${VAR:-}" means "not stamped by the conf", never "the
# caller's export". (Era note, #1113 b G2: the caller-export leak
# lived only BEFORE #935 — that wave closed it with the
# unset-BEFORE-source block; the conf-idiom conversion then replaced
# the unset block with pre-init + extraction, the same contract in
# the new idiom.) Behavioral drive: the conf-read block (INSTALL_CONF=
# .. the backend case's esac) is extracted, the conf literal rewritten
# to a scratch conf, and the seam driven from both sides (#497 d N2
# rewrite discipline, hermeticity asserted).
echo ""
echo "--- entry env contract (#935 W4/W5) ---"

_W4_BLOCK="$(sed -n '/^INSTALL_CONF=/,/^esac$/p' "$WRAPPER_FILE")"
_W4_CONF="$TMPDIR/w4-install.conf"
_W4_BLOCK="$(printf '%s\n' "$_W4_BLOCK" |
    sed "s|/etc/opencode-permissions-kit/install.conf|$_W4_CONF|g")"
if [ -n "$_W4_BLOCK" ] &&
    [ "$(printf '%s\n' "$_W4_BLOCK" | grep -c '/etc/opencode-permissions-kit' || true)" -eq 0 ]; then
    pass "conf-source block extractable and hermetic (#935 W4)"
else
    fail "conf-source block extraction/rewrite drifted (#935 W4)"
fi

# w4_run <conf-body> <env assignment...> — eval the rewritten block against
# the scratch conf with the caller's exports, print the resolved keys.
w4_run() {
    _w4_body="$1"
    shift
    printf '%s\n' "$_w4_body" >"$_W4_CONF"
    # env -u OPK_INSTALL_CONF first (#1226 a Q1): the wave seamed the
    # shipped block, and the rewritten block keeps the
    # ${OPK_INSTALL_CONF:-…} spelling — an ambient export (GNU make
    # exports command-line variables into every recipe's env, the #1186
    # css_drive note) would steer every arm away from the scratch conf.
    # The floor matches test-conf-source-seam.sh's env -i css_drive
    # shape; the arms' own assignments still apply after the -u.
    env -u OPK_INSTALL_CONF "$@" sh -c 'eval "$1"; printf "V=[%s] CB=[%s] MAJOR=[%s] CH=[%s]\n" \
        "${VERSION:-}" "${CONTAINER_BACKEND:-}" "${OPENCODE_MAJOR:-}" "${KIT_CHANNEL:-}"' sh "$_W4_BLOCK"
}

result=$(w4_run 'DEFAULT_USER=dev
' CONTAINER_BACKEND=docker-rootless OPENCODE_MAJOR=2 KIT_CHANNEL=stable) || true
assert_eq "caller exports + conf lacking the keys -> keys resolve empty (#935 W4)" \
    "V=[0.0.0] CB=[] MAJOR=[] CH=[]" "$result"

result=$(w4_run 'CONTAINER_BACKEND=podman-rootless
OPENCODE_MAJOR=2
KIT_CHANNEL=master
' CONTAINER_BACKEND=docker-rootless OPENCODE_MAJOR=1 KIT_CHANNEL=stable) || true
assert_eq "conf-stamped keys win over caller exports (control) (#935 W4)" \
    "V=[0.0.0] CB=[podman-rootless] MAJOR=[2] CH=[master]" "$result"

result=$(w4_run 'DEFAULT_USER=dev
') || true
assert_eq "no exports + conf lacking the keys -> keys resolve empty (#935 W4)" \
    "V=[0.0.0] CB=[] MAJOR=[] CH=[]" "$result"

# #1226 a Q1: the drive's hermeticity floor — an ambient OPK_INSTALL_CONF
# must not steer the block away from the scratch conf (env -u in w4_run;
# the make-exports-command-line-vars class, the #1186 css_drive note).
# Mutation: drop the env -u and this leg reds — the leaked ambient value
# rides the block's own backend shape gate to "" (not a valid vocabulary
# value), so the row reads CB=[] where the scratch conf's valid value
# must stand.
_amb_conf="$TMPDIR/w4-ambient.conf"
printf 'CONTAINER_BACKEND=ambient-marker\n' >"$_amb_conf"
result=$(OPK_INSTALL_CONF="$_amb_conf" w4_run 'CONTAINER_BACKEND=podman-rootless
') || true
assert_eq "ambient OPK_INSTALL_CONF cannot steer the W4 block (#1226 a Q1)" \
    "V=[0.0.0] CB=[podman-rootless] MAJOR=[] CH=[]" "$result"

# --- #967 D9 / #973 A-arm pins for the extraction conversion ------------------
# The block no longer sources the conf whole-file: conf bytes must stay
# DATA (a metachar line cannot execute as this wrapper's shell — D9),
# the 0.0.0 sentinel must survive an absent VERSION stamp (the
# unconditional-assignment regression the conversion's first draft
# shipped), and a caller-exported VERSION must not outlive a conf that
# lacks the key.
result=$(w4_run 'VERSION=9.9.9
') || true
assert_eq "conf-stamped VERSION wins over the 0.0.0 sentinel (#967 D9)" \
    "V=[9.9.9] CB=[] MAJOR=[] CH=[]" "$result"

result=$(w4_run 'DEFAULT_USER=dev
' VERSION=8.8.8) || true
assert_eq "caller-exported VERSION cannot survive a conf lacking it (#973 seam)" \
    "V=[0.0.0] CB=[] MAJOR=[] CH=[]" "$result"

_W4_D9MARK="$_W4_CONF.d9marker"
result=$(w4_run "VERSION=1; touch $_W4_D9MARK
") || true
if [ ! -e "$_W4_D9MARK" ] &&
    [ "${result#V=[1; touch }" != "$result" ]; then
    pass "metachar conf line stays data — no exec, literal value (#967 D9)"
else
    fail "metachar conf line executed or value mangled (#967 D9; marker=$([ -e "$_W4_D9MARK" ] && echo present || echo absent))"
fi
rm -f "$_W4_D9MARK"

# --- #935 W5: the exec env carries the KIT's socket, never the caller's -------
# sudoers env_keep passes DOCKER_HOST/XDG_RUNTIME_DIR across the sudo hop;
# the disabled/unreachable/daemonless backend arms reached the bare exec
# with nothing exported, so the invoking shell's own exports survived
# env_reset into the agent session the wrapper had just announced as
# container-less. The entry unsets both AFTER the conf read and before
# any section runs (#972 a B2+D2: the version/help passthrough execs are
# among the covered execs); the resolved branch re-exports the kit's own
# values (overwrite, not append). Behavioral drive: the entry head block
# (the W4 extraction carries both unsets + the conf-read block) then the
# exec tail with the sudo exec rewritten to a recorder script (#497 d N2
# rewrite discipline, hermeticity asserted).
_W5_TAIL="$(sed -n '/^if \[ -n "\$CONTAINER_DOCKER_HOST" \]; then$/,$p' "$WRAPPER_FILE")"
_W5_TAILSCRIPT="$TMPDIR/w5-tail.sh"
_W5_REC="$TMPDIR/w5-recorder.sh"
_W5_TAIL="$(printf '%s\n' "$_W5_TAIL" |
    sed "s|exec /usr/bin/sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode|exec \"\$_W5_REC\"|g")"
cat >"$_W5_REC" <<'REC'
#!/bin/sh
printf 'DH=%s|%s\n' "${DOCKER_HOST+SET}" "${DOCKER_HOST:-}"
printf 'XDG=%s|%s\n' "${XDG_RUNTIME_DIR+SET}" "${XDG_RUNTIME_DIR:-}"
REC
chmod 755 "$_W5_REC"
if [ -n "$_W5_TAIL" ] &&
    [ "$(printf '%s\n' "$_W5_TAIL" | grep -cE 'usr/bin/sudo|usr/local/lib' || true)" -eq 0 ]; then
    pass "exec-tail block extractable and hermetic (#935 W5)"
    printf '%s\n' "$_W5_TAIL" >"$_W5_TAILSCRIPT"
else
    fail "exec-tail extraction/rewrite drifted (#935 W5)"
    # Gated, not a row-and-continue (#972 a F1): a drifted rewrite must
    # not leave the literal exec lines in the script arm 2 would source —
    # on a kit-installed host that is a REAL wrapper invocation from the
    # unit suite. The stub reds every arm's assert with rows instead.
    printf '#!/bin/sh\nexit 97\n' >"$_W5_TAILSCRIPT"
fi
# The unset must sit before the FIRST section call (the passthrough execs
# are section calls) — order pin against a tail-only regression (#972 a B2+D2).
_w5_unset_ln="$(live_src "$WRAPPER_FILE" | grep -nF 'unset DOCKER_HOST XDG_RUNTIME_DIR' | head -1 | cut -d: -f1)"
_w5_first_ln="$(live_src "$WRAPPER_FILE" | grep -nF 'wrapper_headless_classify "$@"' | head -1 | cut -d: -f1)"
if [ -n "$_w5_unset_ln" ] && [ -n "$_w5_first_ln" ] && [ "$_w5_unset_ln" -lt "$_w5_first_ln" ]; then
    pass "socket unset precedes the first section call (#972 a B2+D2)"
else
    fail "socket unset missing or behind the section calls (unset:$_w5_unset_ln first:$_w5_first_ln) (#972 a B2+D2)"
fi

# w5_run <docker-host> <xdg> <env assignment...> — run the entry head (the
# W4 extraction carries both unsets + the conf-read block) then the rewritten
# tail, the entry's real order, with the resolver's run-state values and
# the caller's exports.
# The W5 arms eval the SAME rewritten block (the seam spelling rides its
# first line), so the hermeticity floor extends here too — #1226 b R5:
# w4_run's -u alone left an ambient export steering these arms away from
# the scratch conf (false FAIL rows under the make-exports class).
# Pinned by the construct check below; the ambient-marker mutation reds
# the W4 leg.
w5_run() {
    _w5_dh="$1"
    _w5_xdg="$2"
    shift 2
    printf '%s\n' 'DEFAULT_USER=dev' >"$_W4_CONF"
    env -u OPK_INSTALL_CONF "$@" CONTAINER_DOCKER_HOST="$_w5_dh" CONTAINER_XDG="$_w5_xdg" \
        _W5_REC="$_W5_REC" sh -c 'eval "$1"; . "$2"' sh "$_W4_BLOCK" "$_W5_TAILSCRIPT" 2>/dev/null
}

result=$(w5_run '' '' DOCKER_HOST=tcp://remote:2375 XDG_RUNTIME_DIR=/run/user/1000) || true
assert_eq "disabled backend: caller DOCKER_HOST/XDG never reach the session (#935 W5)" \
    "DH=|
XDG=|" "$result"

# b R5: the floor is load-bearing on BOTH drives — the W4 ambient leg above
# discriminates the w4_run side (the ambient-marker fixture fails the
# shipped backend vocabulary gate → CB=[] → the assert reds), and this
# construct pin extracts w5_run's body and asserts the -u there. The W5
# arms' outputs cannot discriminate the conf source: the span READS and
# even vocabulary-gates the conf's backend values itself (the _wbc_get
# block + the CONTAINER_BACKEND case gate are in-span), but their consumer
# (wrapper_container_resolve, which derives CONTAINER_DOCKER_HOST and
# CONTAINER_XDG from them) sits in the un-extracted middle and never runs
# in the drive — the tail gates on CONTAINER_DOCKER_HOST and
# CONTAINER_XDG from w5_run's own assignments alone, so nothing
# conf-derived reaches the recorder's rows and leaked vs stripped ambient
# render the identical shape for any scratch-conf content — hence the
# extraction-scoped pin instead of a behavioral leg.
# Extraction-scoped, not a whole-file needle: a self-referential needle
# would match the pin's own source line and stay green over its own
# mutation (the C8 cycle lesson, two rounds of it).
THIS_SUITE="$SCRIPT_DIR/$(basename "$0")"
_w5_fn="$(sed -n '/^w5_run() {/,/^}/p' "$THIS_SUITE")"
if [ -n "$_w5_fn" ] &&
    printf '%s\n' "$_w5_fn" | grep -qF 'env -u OPK_INSTALL_CONF "$@" CONTAINER_DOCKER_HOST'; then
    pass "w5_run carries the ambient-seam floor (env -u; #1226 b R5)"
else
    fail "w5_run lost the ambient-seam floor (#1226 b R5)"
fi

result=$(w5_run 'unix:///run/user/4711/docker.sock' /run/user/4711 \
    DOCKER_HOST=tcp://remote:2375 XDG_RUNTIME_DIR=/run/user/1000) || true
assert_eq "resolved backend: the kit's own socket overwrites the caller's (#935 W5)" \
    "DH=SET|unix:///run/user/4711/docker.sock
XDG=SET|/run/user/4711" "$result"

result=$(w5_run '' '') || true
assert_eq "disabled backend without caller exports -> session env has neither (#935 W5)" \
    "DH=|
XDG=|" "$result"

# --- F29: note() does not expand escape sequences in interpolated paths ----------
# note() used printf %b — a directory named like a \-sequence garbled the
# warning that interpolates it. Extract the REAL note() and assert a
# literal passthrough.
_f29_fn="$(extract_func "$CORE_LIB" note)"
if [ -n "$_f29_fn" ]; then
    _out=$(HEADLESS=false sh -c 'eval "$1"; note "$2"' sh "$_f29_fn" '\tdangerous-name') || true
    if printf '%s' "$_out" | grep -qF '\tdangerous-name' &&
        ! printf '%s' "$_out" | grep -q "$(printf '\t')dangerous"; then
        pass "note() prints escape-looking names literally (#211 a F29)"
    else
        fail "note() prints escape-looking names literally (got: $_out)"
    fi
else
    fail "note() extractable (#211 a F29)"
fi

# --- #220: bridge gate fails safe without the comparator ---------------------
# The bridge gate keys on ADV_VERSION — a variable owned by the advisories
# probe block. An env-exported ADV_VERSION (name collision) plus a broken
# kit (advisories.sh missing, comparator undefined) made the empty
# substitution satisfy `!= lt` and suppressed the bridge warning (the
# unsafe side, issue #220). Pin: the extracted gate block, eval'd with the
# comparator unset and PATH emptied (a host binary of the same name must
# not satisfy the guard either — 0.0.46a F2 class), keeps _bridge_needed=1
# on both arms and unknown; with the REAL advisories.sh comparator the
# version keying still holds (boundaries on their own arm each). The
# anchors re-dented 4->8 spaces with the #449 move (the gate sits one
# nesting level deeper inside wrapper_wsl_checks).
_b220_block="$(sed -n '/^        _bridge_needed=1$/,/^        fi$/p' "$CORE_LIB")"
_b220_adv_src="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/advisories.sh"
if [ -n "$_b220_block" ] && [ -f "$_b220_adv_src" ]; then
    pass "bridge gate block extractable (#220)"
    # with the real comparator: the gate keys on the version as documented
    _b220_gate() {
        (
            # shellcheck disable=SC1090
            . "$_b220_adv_src"
            ADV_VERSION="$1"
            eval "$_b220_block"
            printf '%s\n' "$_bridge_needed"
        )
    }
    # without any comparator: broken kit + inherited env value
    _b220_gate_nocmp() {
        (
            unset -f advisories_version_cmp
            PATH=
            ADV_VERSION="$1"
            eval "$_b220_block"
            printf '%s\n' "$_bridge_needed"
        )
    }
    if [ "$(_b220_gate 1.19.0)" = 0 ] && [ "$(_b220_gate 1.18.33)" = 0 ] &&
        [ "$(_b220_gate 2.0.19)" = 0 ] && [ "$(_b220_gate 2.0.18)" = 0 ] &&
        [ "$(_b220_gate 1.18.32)" = 1 ] && [ "$(_b220_gate 2.0.17)" = 1 ] &&
        [ "$(_b220_gate '')" = 1 ]; then
        pass "bridge gate keys on ADV_VERSION (1.18.33+/2.0.18+ unneeded)"
    else
        fail "bridge gate version keying drifted (extract: $_b220_block)"
    fi
    if [ "$(_b220_gate_nocmp 1.19.0)" = 1 ] && [ "$(_b220_gate_nocmp 2.0.19)" = 1 ] &&
        [ "$(_b220_gate_nocmp '')" = 1 ]; then
        pass "#220: missing comparator keeps the bridge warning (fails safe)"
    else
        fail "#220: bridge gate lost its fail-safe (extract: $_b220_block)"
    fi
else
    fail "bridge gate block not extractable (#220 anchor drift?)"
fi

# --- #220: the probe initializes its variables (no env inheritance) ----------
# The init before the guarded block kills the collision vector at the
# source: an exported ADV_LINE/ADV_VERSION/ADV_HITS can no longer
# impersonate a probe result while advisories.sh is missing (a1 swept
# the whole ADV_* family, ADV_HITS included). Pin: every init literal
# exists (comment-strip-ridden) and sits BEFORE the advisories.sh gate.
_b220_gate_ln="$(live_src "$CORE_LIB" |
    grep -nF '[ -f /usr/local/lib/opencode-permissions-kit/sh/advisories.sh ] &&' | head -1 | cut -d: -f1)"
_b220_init_n=0
for _v in ADV_LINE ADV_VERSION ADV_HITS; do
    _ln="$(live_src "$CORE_LIB" | grep -nF "${_v}=\"\"" | head -1 | cut -d: -f1)"
    if [ -n "$_ln" ] && [ -n "$_b220_gate_ln" ] && [ "$_ln" -lt "$_b220_gate_ln" ]; then
        _b220_init_n=$((_b220_init_n + 1))
    fi
done
if [ "$_b220_init_n" -eq 3 ]; then
    pass "#220: ADV_LINE/ADV_VERSION/ADV_HITS inits precede the advisories gate"
else
    fail "#220: init(s) missing or behind the gate (got $_b220_init_n/3, gate:$_b220_gate_ln)"
fi

# --- #670 a L1: the refusal list skips '#'-lines ---------------------------------
# The wrapper's "Valid project directories:" screen printed comment lines
# as suggestions and counted them toward the 10-row cap — contradicting
# files.md's every-reader claim. Sourcing pin: refusal state forced, a
# comment + one real root in the conf, exit captured in the subshell.
mkdir -p "$TMPDIR/l1proj"
{
    printf '%s\n' '# ops annotation'
    printf '%s\n' "$TMPDIR/l1proj"
} >"$TMPDIR/l1-conf"
_l1_out="$(
    (
        . "$CORE_LIB"
        HEADLESS=false
        RED='' YELLOW='' NC=''
        CWD=/nowhere-valid
        VALID=false
        PROJECTS_CONF="$TMPDIR/l1-conf"
        wrapper_refusal
    ) 2>&1
)" || true
if printf '%s' "$_l1_out" | grep -qF -- "- $TMPDIR/l1proj" &&
    ! printf '%s' "$_l1_out" | grep -qF '# ops annotation'; then
    pass "refusal list: comment lines are not suggested project directories (#670 a L1)"
else
    fail "the refusal list must skip '#'-lines (#670 a L1, out=$_l1_out)"
fi

# --- #964 a W8: the refusal's cwd row renders literally ---------------------------
# The row used raw dash echo, which interprets \-spelled escapes — a cwd
# named like one garbled the row (pr-00984 verifier probe: 'proj\a\bU'
# rendered as proj + BEL + BS + U). printf %s (the note() #211 a F29
# discipline) prints the bytes literally; the pin greps the LITERAL
# spelling, which only the routed row produces.
# LANE MARKING (pr-01059 a a7, learnings L4(b)): the RED direction is
# dash-lane only — under bash-as-sh echo prints escape spellings
# literally too, so a reverted row would also pass there. The mechanism
# the fix closes IS dash echo interpretation; the canonical suite lane
# (`sh tests/unit/...`, Debian CI) is dash.
_l1b_out="$(
    (
        . "$CORE_LIB"
        HEADLESS=false
        RED='' YELLOW='' NC=''
        CWD='proj\a\bU'
        VALID=false
        PROJECTS_CONF="$TMPDIR/no-such-conf"
        wrapper_refusal
    ) 2>&1
)" || true
if printf '%s' "$_l1b_out" | grep -qF 'proj\a\bU is not a valid project directory'; then
    pass "refusal: the cwd row renders escape-spelled bytes literally (#964 a W8)"
else
    fail "refusal: the cwd row must render literally via printf %s (#964 a W8, out=$_l1b_out)"
fi

# --- #946: readability guards on the wrapper's conf/core sources ------------
# The wrapper runs as the INVOKING user (the sudo hop happens inside the
# core), so the caller-side joins are exact. Construct pin: conf + core
# = 2. Behavioral leg (root-gated): a mode-000 core must hit the
# readability elif (rc 1 + message) instead of dash's raw special-
# builtin death (rc 2) -- marked environment-dependent, learnings L4.
_w946_pos="$(live_src "$WRAPPER_FILE" | grep -c '\[ -r "' || true)"
if [ "$_w946_pos" -eq 2 ]; then
    pass "readability joins: both wrapper sources carry them (#946)"
else
    fail "readability joins: wrapper site count drifted (pos=$_w946_pos want=2) (#946)"
fi
if [ "$(id -u)" != 0 ]; then
    _w946_w="$(work_new)"
    mkdir -p "$_w946_w/bin" "$_w946_w/sh"
    cp "$WRAPPER_FILE" "$_w946_w/bin/opencode-as-opencode"
    printf '# core stub\n' >"$_w946_w/sh/as-opencode-core.sh"
    chmod 000 "$_w946_w/sh/as-opencode-core.sh"
    _w946_rc=0
    _w946_out=$("$_w946_w/bin/opencode-as-opencode" version 2>&1 >/dev/null) || _w946_rc=$?
    chmod 644 "$_w946_w/sh/as-opencode-core.sh"
    if [ "$_w946_rc" -eq 1 ] &&
        printf '%s' "$_w946_out" | grep -qF "exists but is not readable for this user"; then
        pass "readability guard: a mode-000 as-opencode-core.sh refuses with exit 1 (#946)"
    else
        fail "readability guard: mode-000 core must refuse exit 1 (rc=$_w946_rc got: $_w946_out) (#946)"
    fi
fi

# --- #953 round a S1: the not-found row renders through printf ---------------
# Construct leg (a revert of the row reds it): the printf call and the
# message fragment share the physical line. This row's operand is live
# ($WRAPPER_CORE is script-derived and the resolver has no deployed-path
# reroute), so the shipped row comment names the reachability directly.
live_src "$WRAPPER_FILE" | grep -F "printf" | grep -qF 'as-opencode-core.sh not found' &&
    pass "not-found row renders through printf (#953)" ||
    fail "not-found row must render through printf (#953)"

# --- #1076 pr 3: the pairing-guard literal row ------------------------------
check_live "wrapper guard twin assigned (construct pin, #1076 pr 3)" \
    "$WRAPPER_FILE" -Fq '_wpg_disp="$(printf'
check_live "wrapper guard row renders the twin (row pin, #1076 pr 3)" \
    "$WRAPPER_FILE" -Fq 'version-skewed ($_wpg_disp missing)'

suite_done "wrapper tests"
