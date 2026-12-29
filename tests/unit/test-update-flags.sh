#!/bin/sh
# Unit tests for update.sh's binary-upgrade flow + --only-binary (issue #24):
#   - latest-fetch composition (resolve_latest_opencode_version +
#     fetch_opencode_version): functional test with a fake curl on PATH —
#     the extracted candidate must SURVIVE until the caller installs it
#     (the old flow `rm -rf $TMP`'d it before verification, so every
#     downloaded upgrade failed with "candidate failed verification")
#   - TMP cleanup happens AFTER the install attempt (static order check)
#   - --only-binary: parsing, gating, confirm text, summary, docs
# The phase sections live in sh/update-core.sh since #346 wave 2 — pins
# whose literal moved are retargeted to $UPDATE_CORE, absence pins cover BOTH
# files (the wave-1 sweep idiom), extraction anchors are exact-indent and
# balanced inside their function.
# No root required.
# Run: sh tests/unit/test-update-flags.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UPDATE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh"
UNINSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/uninstall-core.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
KIT="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opk"
TUIPLUGIN="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/tui-plugin.sh"
CLI_MD="$SCRIPT_DIR/../../docs/reference/cli.md"

# Shared harness (issue #394 adoption): pass/fail, colors, counters
# and the summary gate live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

# Readability guards (#938 T1; pr-01127 a A1/A2) — at the suite HEAD,
# before the FIRST reads, because the first read of $UPDATE (the
# re-deploy-hint extraction) is a bare assignment that raw-aborts under
# this suite's set -e, and the first read of $UPDATE_CORE (the
# resolve_latest_opencode_version extraction) sits in a condition
# context and reds with a MISATTRIBUTED "function defined" row before
# exiting. Guards placed before later extractions only would be
# unreachable for both triggers.
[ -r "$UPDATE" ] || {
    fail "unreadable update.sh — fix host perms (#938)"
    exit 1
}
[ -r "$UPDATE_CORE" ] || {
    fail "unreadable update-core.sh — fix host perms (#938)"
    exit 1
}

WORK="$(mktemp -d)"
# Widen the trap to every bare receiver of the suite (#283): DL, F5,
# F6, F17 and _f2bW lived outside $WORK with only inline rm on their
# normal paths — a set -e abort inside the window leaked them (DL is
# rm'd and recreated inside its block; the trap reads the current
# value at fire time). The list is a function (six receivers do not
# fit one line); unset-safe operands skip cleanly.
_trap_cleanup() {
    rm -rf "${WORK:-}" "${DL:-}" "${F5:-}" "${F6:-}" \
        "${F17:-}" "${_f2bW:-}"
}
trap _trap_cleanup EXIT INT TERM

# --- 0.0.45d W4: update.sh's ui.sh-less fallback covers its one prompt ----------
# The body's confirm() calls ui_confirm; the old fallback defined only
# output helpers, so a ui.sh-less run (damaged checkout + predating
# library) died rc 127 at the confirm instead of failing with the
# re-deploy hint — the exact class 0.0.45c C9 fixed in config.sh (the
# C9 sweep missed this fallback). The fallback must fail loudly.
_updfb="$(sed -n '/^    ui_info() {/,/^    UI_GREEN=/p' "$UPDATE")"
if [ -n "$_updfb" ]; then
    if printf '%s\n' "$_updfb" | grep -q '_ui_no_prompt()' &&
        printf '%s\n' "$_updfb" | grep -q 'ui_confirm()'; then
        pass "update.sh ui.sh fallback fails loudly at its one prompt (W4)"
    else
        fail "update.sh ui.sh fallback must define the ui_confirm loud-fail stub (W4)"
    fi
else
    fail "update.sh ui.sh fallback block extractable (W4)"
fi

# --- #953: the fallback renders hostile operands literally -------------------
# Extract the shipped fallback block (live_src: comment-strip ridden) and
# source it in a scratch sh; a literal backslash-n operand must show its
# bytes in both rendered rows. The old dash echo re-materialized the
# bytes into forged transcript rows (#953, the #925 D7 class).
# #978: both legs capture STDOUT-only — the fallback mirrors sh/ui.sh's
# channels, so the ui_error leg doubles as the channel pin (a >&2
# regression empties the capture and reds here). SHELL-FLAVOR
# disclosure (L4): discriminates under dash (whose echo interprets the
# operand) only -- under a bash-as-sh /bin/sh both spellings print the
# backslash literally and the arm stays green.
_up953="$(live_src "$UPDATE" | sed -n '/^    ui_info() {/,/^    UI_GREEN=/p')"
if [ -n "$_up953" ]; then
    _up953_fb="$WORK/up-953-fb.sh"
    printf '%s\n' "$_up953" >"$_up953_fb"
    _up953_out="$(sh -c '. "$1"; ui_info "esc\\nme"' _ "$_up953_fb" 2>/dev/null)"
    _up953_eout="$(sh -c '. "$1"; ui_error "esc\\nme"' _ "$_up953_fb" 2>/dev/null)"
    if printf '%s' "$_up953_out" | grep -qF 'esc\nme' &&
        printf '%s' "$_up953_eout" | grep -qF 'esc\nme'; then
        pass "update.sh fallback renders a backslash operand literally (#953)"
    else
        fail "update.sh fallback must not re-materialize escapes (out=$_up953_out err=$_up953_eout) (#953)"
    fi
else
    fail "update.sh fallback block extractable (#953)"
fi

# --- 1. flag parsing (static extraction, same pattern as test-install-args) ------
# The binary helpers are top-level definitions in sh/update-core.sh
# since #346 wave 2, so function extraction works on that file.
if [ -n "$(extract_func "$UPDATE_CORE" resolve_latest_opencode_version)" ]; then
    pass "resolve_latest_opencode_version defined in update-core.sh"
else
    fail "resolve_latest_opencode_version defined in update-core.sh"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi

# --- 2. functional: major-aware resolution + candidate survives (issue #99) ------
# Fake curl on PATH: registry.npmjs.org answers the dist-tags doc (no -o)
# or "downloads" an npm-layout tarball (-o); the api.github.com/catch-all
# arms answer the FLIPPED upstream (v2.4.4, 2026-12-03) — the shipped
# major-1 resolver must never call them (it pins statically, issue #903);
# a regression to the live resolve would surface 2.4.4 and red the 2b
# pin. The -o arm still serves the GitHub-layout 1.x tarball fetch.
mkdir -p "$WORK/bin" "$WORK/fixture" "$WORK/fixture-npm/package/bin"
printf '#!/bin/sh\necho "opencode version 9.9.9"\n' >"$WORK/fixture/opencode"
chmod +x "$WORK/fixture/opencode"
tar -czf "$WORK/fixture/release.tar.gz" -C "$WORK/fixture" opencode
printf '#!/bin/sh\necho "opencode v2.1.99"\n' >"$WORK/fixture-npm/package/bin/opencode"
chmod +x "$WORK/fixture-npm/package/bin/opencode"
tar -czf "$WORK/fixture/release-npm.tgz" -C "$WORK/fixture-npm" package
cat >"$WORK/bin/curl" <<FAKE
#!/bin/sh
_args="\$*"
case " \$_args " in
    *" -o "*)
        _out=""
        while [ \$# -gt 0 ]; do
            [ "\$1" = "-o" ] && _out="\$2" && break
            shift
        done
        if printf '%s' "\$_args" | grep -q 'registry.npmjs.org'; then
            cp "$WORK/fixture/release-npm.tgz" "\$_out"
        else
            cp "$WORK/fixture/release.tar.gz" "\$_out"
        fi
        ;;
    *registry.npmjs.org*)
        printf '{"_id":"cli","dist-tags":{"latest":"2.1.99","next":"2.2.0-beta.1"},"versions":{}}\n'
        ;;
    *api.github.com*)
        printf '{"tag_name":"v2.4.4"}\n'
        ;;
    *)
        printf '{"tag_name":"v2.4.4"}\n'
        ;;
esac
FAKE
chmod +x "$WORK/bin/curl"

# Extract every version-resolution function into one sourceable file.
# Top-level definitions in sh/update-core.sh since #346 wave 2.
FUNCS="$WORK/funcs.sh"
{
    extract_func "$UPDATE_CORE" detect_target
    extract_func "$UPDATE_CORE" version_major
    extract_func "$UPDATE_CORE" opencode_version_line
    extract_func "$UPDATE_CORE" current_opencode_major
    extract_func "$UPDATE_CORE" resolve_latest_opencode_version
    extract_func "$UPDATE_CORE" fetch_opencode_version
} >"$FUNCS"

# Stubs for current_opencode_major (2.x and 1.x --version shapes).
printf '#!/bin/sh\necho "opencode v2.0.11"\n' >"$WORK/stub-v2"
chmod +x "$WORK/stub-v2"
printf '#!/bin/sh\necho "1.18.31"\n' >"$WORK/stub-v1"
chmod +x "$WORK/stub-v1"
mkdir -p "$WORK/conf"

# 2a. major detection from the binary's --version shape
run_resolver() {
    # run_resolver <curl-bin-dir> <stub> <expr>
    env PATH="$1:$PATH" SYSTEM_BIN="$2" CONFDIR="$WORK/conf" \
        sh -c ". '$FUNCS' && $3" 2>/dev/null
}
# rc-capture on every run_resolver caller (#503 a M2): FUNCS is a
# concatenation of extract_func outputs with no syntax guard -- a
# broken-non-empty extraction makes the child's `.` fatal (rc 2,
# silenced by the run_resolver 2>/dev/null), and the bare assignment
# aborted the whole suite mid-run under set -e: no tally, downstream
# pins unseen. The capture routes the child death into the assert's
# own row; the rc conjunct rides the existing folded condition.
_re_rc=0
_re=$(run_resolver "$WORK/bin" "$WORK/stub-v2" 'current_opencode_major') || _re_rc=$?
[ "$_re_rc" -eq 0 ] && [ "$_re" = "2" ] && pass "resolve: 2.x --version line maps to major 2" ||
    fail "resolve: 2.x --version line maps to major 2 (rc=$_re_rc got: '$_re')"
_re_rc=0
_re=$(run_resolver "$WORK/bin" "$WORK/stub-v1" 'current_opencode_major') || _re_rc=$?
[ "$_re_rc" -eq 0 ] && [ "$_re" = "1" ] && pass "resolve: bare 1.x --version line maps to major 1" ||
    fail "resolve: bare 1.x --version line maps to major 1 (rc=$_re_rc got: '$_re')"

# The probes are BOUNDED (0.0.43b W3): a wedged 2.x service can make even
# --version hang (issue #80) — opk update, the remediation path, must
# never block on it. Every --version call site routes through the
# timeout-wrapped helper.
if live_src "$UPDATE_CORE" | grep -q 'timeout 10 "$SYSTEM_BIN" --version' &&
    live_src "$UPDATE_CORE" | grep -q 'opencode_version_line() {'; then
    pass "update-core: bounded --version helper exists (timeout 10 + head -1)"
else
    fail "update-core: bounded --version helper exists (timeout 10 + head -1)"
fi
# Comment-strip riders (#261, the #244 g W1 class): commented-out lines
# stop counting; full-line comments only (#244 h W6 residual). The count
# binds the CALL FORM (#439 a S1, the #408 discipline): the bare name
# also matched the definer (opencode_version_line() {), inflating the
# >=4 floor to 5 — deleting one of the four real probe sites stayed
# green. For a no-argument helper the call form is the name followed by
# `)` (the $(...) invocations); the definer's `(` cannot match.
_ova_n="$(live_src "$UPDATE_CORE" | grep -c 'opencode_version_line)' || true)"
check "update-core: all --version probes route through the bounded helper (call sites: $_ova_n, need exactly 4 — #439 a S1)" \
    [ "$_ova_n" -eq 4 ]
if live_src "$UPDATE_CORE" | grep -qF 'no previous binary was backed up' &&
    live_src "$UPDATE_CORE" | grep -qF '[ -f "$BACKUP_DIR/opencode.current" ]'; then
    pass "update-core: post-copy failure message never names a backup that was never taken (W6)"
else
    fail "update-core: post-copy failure message never names a backup that was never taken (W6)"
fi

# 2b. latest resolution per major (npm dist-tag for 2, static pin for 1)
_re_rc=0
_re=$(run_resolver "$WORK/bin" "$WORK/stub-v2" 'resolve_latest_opencode_version 2') || _re_rc=$?
[ "$_re_rc" -eq 0 ] && [ "$_re" = "2.1.99" ] && pass "resolve: major 2 resolves through the npm dist-tag" ||
    fail "resolve: major 2 resolves through the npm dist-tag (rc=$_re_rc got: '$_re')"
_re_rc=0
_re=$(run_resolver "$WORK/bin" "$WORK/stub-v1" 'resolve_latest_opencode_version 1') || _re_rc=$?
[ "$_re_rc" -eq 0 ] && [ "$_re" = "1.19.6" ] && pass "resolve: major 1 resolves the static 1.19.6 pin (issue #903)" ||
    fail "resolve: major 1 resolves the static 1.19.6 pin (rc=$_re_rc got: '$_re')"

# 2b-2. the pinned arm keeps the #99 fail-loud contract: a junk major
# (neither 1 nor 2 reaching the resolver) refuses rc != 0 with no output
# — the assert checks both shapes, not rc alone.
_re_rc=0
_re=$(run_resolver "$WORK/bin" "$WORK/stub-v2" 'resolve_latest_opencode_version 9') || _re_rc=$?
[ "$_re_rc" -ne 0 ] && [ -z "$_re" ] && pass "resolve: junk major refused with no output (issue #99)" ||
    fail "resolve: junk major refused with no output (rc=$_re_rc got: '$_re')"

# 2b-3. the pin literal re-validates its channel shape at runtime: a
# mis-edited literal resolving to a 2.x value refuses loud instead of
# crossing majors (the caller trusts the resolved shape, issue #99).
sed 's/"1\.19\.6"/"2.9.9"/' "$FUNCS" >"$WORK/funcs-badpin.sh"
_badrc=0
_bad=$(PATH="$WORK/bin:$PATH" SYSTEM_BIN="$WORK/stub-v2" CONFDIR="$WORK/conf" \
    sh -c ". '$WORK/funcs-badpin.sh' && resolve_latest_opencode_version 1" 2>/dev/null) || _badrc=$?
[ "$_badrc" -ne 0 ] && [ -z "$_bad" ] && pass "resolve: mis-edited pin literal refuses loud (issue #99)" ||
    fail "resolve: mis-edited pin literal must refuse loud (rc=$_badrc got: '$_bad')"

# 2c. a dist-tag outside the wanted major fails loudly (no silent crossing)
mkdir -p "$WORK/bin3"
sed 's/"latest":"2.1.99"/"latest":"3.0.0"/' "$WORK/bin/curl" >"$WORK/bin3/curl"
chmod +x "$WORK/bin3/curl"
_re=$(run_resolver "$WORK/bin3" "$WORK/stub-v2" 'resolve_latest_opencode_version 2' >/dev/null && echo resolved || echo refused)
[ "$_re" = "refused" ] && pass "resolve: dist-tag off the wanted major is refused (issue #99)" || fail "resolve: dist-tag off the wanted major is refused (got: '$_re')"

# 2c-2. (#244 c S3) the resolve pipe passes interpreter stderr through:
# a broken python3 names itself (diagnostic visible, resolve still
# refuses rc 1); an unparseable registry body stays SILENT (the except
# path is the expected failure — the passthrough adds no noise to it).
# Diagnostic literal in a variable: consuming grep lines quoting it
# inline used to chain into the sandbox scanner's raw-line rm-suffix
# pattern, via the word-final rm in 'platform' (#244 c S1). Check 3
# carries a left word boundary since #913 — the inline shape is clean
# now; the variable form stays.
RLVDIAG='platform independent libraries'
# Site-scoped needle (#244 d Q2): read only the resolve function — a
# same-shape redirect elsewhere in update-core.sh must not red this pin
# with a misleading "resolve:" message.
RLVFN="$(extract_func "$UPDATE_CORE" resolve_latest_opencode_version)"
if [ -z "$RLVFN" ]; then
    fail "resolve: function extractable for the site-scoped redirect pin (#244 d Q2)"
elif printf '%s\n' "$RLVFN" | grep -qF "' 2>/dev/null || true)"; then
    fail "resolve: pipe must not discard interpreter stderr (#244 c S3)"
else
    pass "resolve: pipe no longer discards interpreter stderr (#244 c S3; site-scoped, #244 d Q2)"
fi
mkdir -p "$WORK/noisy-py"
printf '#!/bin/sh\necho "%s" >&2\nexit 9\n' "$RLVDIAG" >"$WORK/noisy-py/python3"
chmod +x "$WORK/noisy-py/python3"
RLV_RC=0
PATH="$WORK/bin:$WORK/noisy-py:$PATH" SYSTEM_BIN="$WORK/stub-v2" CONFDIR="$WORK/conf" \
    sh -c ". '$FUNCS' && resolve_latest_opencode_version 2" >/dev/null 2>"$WORK/rlov.err" || RLV_RC=$?
if [ "$RLV_RC" -ne 0 ] && grep -qF "$RLVDIAG" "$WORK/rlov.err"; then
    pass "resolve: broken python3 surfaces its diagnostic, resolve still refuses (#244 c S3)"
else
    fail "resolve: interpreter stderr passthrough (rc=$RLV_RC err=$(cat "$WORK/rlov.err"))"
fi
mkdir -p "$WORK/bin4"
printf '#!/bin/sh\necho "this is :: not json"\n' >"$WORK/bin4/curl"
chmod +x "$WORK/bin4/curl"
RLV_RC=0
PATH="$WORK/bin4:$PATH" SYSTEM_BIN="$WORK/stub-v2" CONFDIR="$WORK/conf" \
    sh -c ". '$FUNCS' && resolve_latest_opencode_version 2" >/dev/null 2>"$WORK/rlov2.err" || RLV_RC=$?
if [ "$RLV_RC" -ne 0 ] && [ ! -s "$WORK/rlov2.err" ]; then
    pass "resolve: unparseable registry body fails SILENT (expected path)"
else
    fail "resolve: expected parse failure must stay silent (rc=$RLV_RC err=$(cat "$WORK/rlov2.err"))"
fi
# 2c-3. (#244 d Q1) absent python3: the guard keeps absence silent — no
# shell not-found noise on a legitimate mid-lifecycle state; resolve
# still refuses rc 1 (empty result, same as any unresolvable body).
RLVABS="$WORK/abs-bin"
mkdir -p "$RLVABS"
for _rld in /usr/bin /bin; do
    for _rlb in "$_rld"/*; do
        [ -e "$_rlb" ] || continue
        [ "${_rlb##*/}" = python3 ] && continue
        ln -sfn "$_rlb" "$RLVABS/${_rlb##*/}"
    done
done
RLV_RC=0
PATH="$RLVABS" SYSTEM_BIN="$WORK/stub-v2" CONFDIR="$WORK/conf" \
    sh -c ". '$FUNCS' && resolve_latest_opencode_version 2" >/dev/null 2>"$WORK/rlov3.err" || RLV_RC=$?
if [ "$RLV_RC" -ne 0 ] && [ ! -s "$WORK/rlov3.err" ]; then
    pass "resolve: absent python3 stays silent, resolve still refuses (#244 d Q1)"
else
    fail "resolve: absent python3 must stay silent (rc=$RLV_RC err=$(cat "$WORK/rlov3.err"))"
fi
rm -rf "$RLVABS"

# 2d. exact-version download: npm layout (2.*) and GitHub layout (1.x)
DL="$(mktemp -d)"
OUT=$(PATH="$WORK/bin:$PATH" sh -c ". '$FUNCS' && fetch_opencode_version '$DL' '2.1.99'" 2>/dev/null || true)
check "fetch: 2.* downloads through npm (package/bin/opencode)" [ "$OUT" = "$DL/opencode" ]
check "fetch: 2.* candidate runs and reports the 2.x version" \
    sh -c "\"\$1\" --version 2>/dev/null | grep -q '^opencode v2\.1\.99\$'" _ "$DL/opencode"
rm -rf "$DL"
DL="$(mktemp -d)"
OUT=$(PATH="$WORK/bin:$PATH" sh -c ". '$FUNCS' && fetch_opencode_version '$DL' '1.18.99'" 2>/dev/null || true)
check "fetch: 1.x downloads through GitHub (tarball-root opencode)" [ "$OUT" = "$DL/opencode" ]
check "fetch: 1.x candidate runs (--version works for install_binary)" \
    sh -c "\"\$1\" --version >/dev/null 2>&1" _ "$DL/opencode"
rm -rf "$DL"

# 2e. latest-fetch composition (formerly fetch_latest_opencode, C20): the
# default stays on the CURRENT major (no 2.x -> 1.x downgrade); explicit
# major picks the channel. Composed from the two shipped functions exactly
# like the upgrade-opencode flow does.
DL="$(mktemp -d)"
OUT=$(PATH="$WORK/bin:$PATH" SYSTEM_BIN="$WORK/stub-v2" CONFDIR="$WORK/conf" \
    sh -c ". '$FUNCS' && _fl_ver=\$(resolve_latest_opencode_version \"\$(current_opencode_major)\") && fetch_opencode_version '$DL' \"\$_fl_ver\"" 2>/dev/null || true)
check "fetch: current major 2 -> npm candidate (issue #99: no downgrade)" \
    sh -c "[ \"\$1\" = \"\$2/opencode\" ] && \"\$1\" --version 2>/dev/null | grep -q '^opencode v2'" _ "$OUT" "$DL"
rm -rf "$DL"
DL="$(mktemp -d)"
OUT=$(PATH="$WORK/bin:$PATH" SYSTEM_BIN="$WORK/stub-v1" CONFDIR="$WORK/conf" \
    sh -c ". '$FUNCS' && _fl_ver=\$(resolve_latest_opencode_version \"\$(current_opencode_major)\") && fetch_opencode_version '$DL' \"\$_fl_ver\"" 2>/dev/null || true)
check "fetch: current major 1 -> GitHub candidate" \
    sh -c "[ \"\$1\" = \"\$2/opencode\" ] && \"\$1\" --version >/dev/null 2>&1" _ "$OUT" "$DL"
rm -rf "$DL"

# --- 3. TMP cleanup order: never before the install attempt ----------------------
# (comment-stripped operands, #385; both lines live in update_binary_upgrade
# in sh/update-core.sh since #346 wave 2)
IB_LINE=$(live_src "$UPDATE_CORE" | grep -n 'install_binary "\$SRC"' | head -1 | cut -d: -f1)
LAST_TMP_RM=$(live_src "$UPDATE_CORE" | grep -n 'rm -rf "\$TMP"' | tail -1 | cut -d: -f1)
check "cleanup: candidate dir removed only AFTER the install attempt (issue #24)" \
    sh -c "[ -n \"\$1\" ] && [ -n \"\$2\" ] && [ \"\$2\" -gt \"\$1\" ]" _ "$IB_LINE" "$LAST_TMP_RM"

# --- 3a. atomic binary replacement (issue #163) ---------------------------------
# update.sh:940's plain in-place `sudo cp` was the recorded reachability
# for a corrupt managed binary: a copy killed mid-write left a truncated
# binary with intact mode bits, and opk status reported "All green" over
# it. Every binary-writing site must go through the shared
# copy_binary_atomic helper (sh/secure-binary.sh — behavioral pins in
# test-secure-binary.sh): the deploy, the pre-upgrade backup (a
# half-written backup is a poisoned restore source) and the fallback
# restore. Sites live in sh/update-core.sh since #346 wave 2 (the
# missing-lib fallback stub stays in update.sh's sourcing cluster).
check_live "#163: install_binary deploys through the atomic helper" \
    "$UPDATE_CORE" \
    -qF 'copy_binary_atomic "$src" "$SYSTEM_BIN"'
check_live "#163: the pre-upgrade backup copy is atomic" \
    "$UPDATE_CORE" \
    -qF 'copy_binary_atomic "$SYSTEM_BIN" "$BACKUP_DIR/opencode.current"'
check_live "#163: the fallback restore is atomic" \
    "$UPDATE_CORE" \
    -qF 'copy_binary_atomic "$BACKUP_DIR/opencode.current" "$SYSTEM_BIN"'
# A5 (#870 a): the install.conf fallback arm (the deployed norm — no
# VERSION file ships to the library) sanitizes the extracted stamp at
# extraction; the floor gate alone lets CR-bearing junk through
# (probed, review a). The repo-VERSION arm is anchored-gated at 647
# and needs no arm.
check_live "update.sh: the conf fallback arm sanitizes the stamp (#870 a A5)" \
    "$UPDATE" \
    -qF "VERSION=\"\$(printf '%s' \"\$VERSION\" | tr -c"
check "#163: no direct sudo-cp onto/from SYSTEM_BIN remains" \
    sh -c "! grep -qF 'sudo cp \"\$src\" \"\$SYSTEM_BIN\"' \"\$1\" \
        && ! grep -qF 'sudo cp \"\$SYSTEM_BIN\" \"\$BACKUP_DIR/opencode.current\"' \"\$1\" \
        && ! grep -qF 'sudo cp \"\$BACKUP_DIR/opencode.current\" \"\$SYSTEM_BIN\"' \"\$1\" \
        && ! grep -qF 'sudo cp \"\$src\" \"\$SYSTEM_BIN\"' \"\$2\" \
        && ! grep -qF 'sudo cp \"\$SYSTEM_BIN\" \"\$BACKUP_DIR/opencode.current\"' \"\$2\" \
        && ! grep -qF 'sudo cp \"\$BACKUP_DIR/opencode.current\" \"\$SYSTEM_BIN\"' \"\$2\"" _ "$UPDATE" "$UPDATE_CORE"
if live_src "$UPDATE" | grep -A1 -F 'copy_binary_atomic() {' |
    grep -qF 'echo "error: copy_binary_atomic unavailable'; then
    pass "#163: the missing-lib fallback fails loud for the helper too"
else
    fail "#163: the missing-lib fallback fails loud for the helper too"
fi
check_live "#163: the manual-restore advice teaches the atomic shape" \
    "$UPDATE_CORE" \
    -qF 'sudo mv ${_sb_disp}.tmp $_sb_disp'

# --- 4. --only-binary (issue #24 feature) -----------------------------------------
if live_src "$UPDATE" | grep -q -- '--only-binary)' &&
    live_src "$UPDATE" | grep -A4 -- '--only-binary)' | grep -q 'BINARY_UPDATE=true'; then
    pass "flag: --only-binary parsed, implies BINARY_UPDATE"
else
    fail "flag: --only-binary parsed, implies BINARY_UPDATE"
fi
check_live "flag: help text documents --only-binary" "$UPDATE" -q -- '--only-binary    skip every kit step'
_obw_n="$(live_src "$UPDATE" | grep -cF 'if [ "$ONLY_BINARY" != true ]; then' || true)"
check "gating: kit re-deploy sections are wrapped (2 skip zones; wrap sites: $_obw_n, need >=2)" \
    [ "$_obw_n" -ge 2 ]
if live_src "$UPDATE" | grep -qF 'for _opk_a in "$@"' &&
    live_src "$UPDATE" | grep -qF '[ "$_opk_binonly" != true ] && { [ "$_opk_stdin" = true ] ||' &&
    live_src "$UPDATE" | grep -qF '[ ! -f "$SCRIPT_DIR/../../../VERSION" ]; }; then'; then
    pass "no kit self-fetch in binary-only mode (library runs stay offline for kit files)"
else
    fail "no kit self-fetch in binary-only mode (library runs stay offline for kit files)"
fi
if live_src "$UPDATE" | grep -A2 -F -- '--only-binary)' |
    tr -s '[:space:]' ' ' | grep -qF '_opk_binonly=true break'; then
    pass "--binary-path alone does NOT skip the self-fetch (full update + binary swap, review 0.0.29)"
else
    fail "--binary-path alone does NOT skip the self-fetch (full update + binary swap, review 0.0.29)"
fi
check_live "library runs fall back to the installed version stamp" "$UPDATE" -q 's/^VERSION=//p'
check_live "gating: confirm prompt reflects binary-only mode" "$UPDATE" -q 'Only upgrade the opencode binary'
check_live "summary: binary-only mode reports Mode instead of Kit/Configs" \
    "$UPDATE" \
    -q 'binary-only (kit files untouched)'

# --- 4b. --binary-path shape gate (bare-name operands PATH-resolve for
# the --version probe while the source gate and the copy see the
# cwd-relative file — the verification signal would come from different
# bytes than the gated and deployed ones) ----------------------------------
if live_src "$UPDATE" | grep -A12 -- '--binary-path)' | grep -qF '*/*) ;;'; then
    pass "flag: --binary-path shape gate allows dotted/absolute operands (case arm)"
else
    fail "flag: --binary-path shape gate allow-arm missing (bare-name rejection)"
fi
_bpn_rc=0
_bpn_out="$(sh "$UPDATE" --binary-path bare-opencode 2>&1)" || _bpn_rc=$?
if [ "$_bpn_rc" -ne 0 ] &&
    printf '%s' "$_bpn_out" | grep -qF "requires a path containing a '/'"; then
    pass "flag: a slashless --binary-path operand refuses (rc $_bpn_rc)"
else
    fail "flag: slashless --binary-path operand must refuse (rc=$_bpn_rc,""\
 out=$(printf '%s' "$_bpn_out" | tr -d '\000-\037\177'))"
fi
check_live "flag: --binary-path pre-scan rejects the shape pre-fetch in every layout (1265 a A1)" "$UPDATE" \
    -qF 'if [ "$_opk_prev_bp" = "--binary-path" ]; then'
check_live "kit CLI usage documents --only-binary" "$KIT" -q -- '--only-binary'
if live_src "$KIT" | grep -q 'upgrade-opencode)' &&
    live_src "$KIT" | grep -q -- '--yes --only-binary'; then
    pass "kit CLI has the upgrade-opencode shorthand (injects --yes --only-binary)"
else
    fail "kit CLI has the upgrade-opencode shorthand (injects --yes --only-binary)"
fi
# Markdown operand -- RAW grep, no strip rider (#472): the rider deletes
# #-initial headings (25 in this file), the false-alarm direction for a
# docs pin; markdown rows are live content, not comments.
check "docs: cli.md update flag table lists --only-binary" \
    grep -q -- '--only-binary' "$CLI_MD"

# --- 5. channel resolution (issue #38: env KIT_BRANCH > KIT_CHANNEL stamp > master)
# The stamp read + fallback chain is extracted verbatim and executed with
# a fake sed on PATH (the stamp comes from install.conf via sed); the fake
# answers whatever stamp the case needs, independent of the host's /etc.
CHAN_BLOCK="$(grep -F '_kit_stamped_channel=' -A1 "$UPDATE" | head -2)
$(grep -F 'KIT_BRANCH="${KIT_BRANCH:-${_kit_stamped_channel:-master}}"' "$UPDATE" | head -1)"
if [ -n "$(printf '%s' "$CHAN_BLOCK" | grep -F '_kit_stamped_channel=')" ]; then
    pass "channel resolution block extractable from update.sh"
else
    fail "channel resolution block extractable from update.sh"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
mkdir -p "$WORK/chanbin"
chan_case() {
    # $1 = what the fake sed answers (the stamp), $2 = KIT_BRANCH env (or "")
    printf '#!/bin/sh\n[ -n "%s" ] && echo "%s"\nexit 0\n' "$1" "$1" >"$WORK/chanbin/sed"
    chmod +x "$WORK/chanbin/sed"
    (
        PATH="$WORK/chanbin:$PATH"
        export PATH
        [ -n "$2" ] && export KIT_BRANCH="$2"
        [ -z "$2" ] && unset KIT_BRANCH
        eval "$CHAN_BLOCK"
        printf '%s' "$KIT_BRANCH"
    )
}
# rc-capture on every chan_case caller (#503 a M1): CHAN_BLOCK is
# grep-extracted raw source (needle + -A1 neighbor + the KIT_BRANCH
# line) and the extractability probe above checks substring presence
# only -- a broken-non-empty block (update.sh refactor moving the
# stamped-channel assignment into multi-line/heredoc context) makes
# the eval inside chan_case fatal, and the bare assignment aborted
# the whole suite mid-run under set -e: no tally, downstream pins
# unseen. The capture routes the child death into the row's own rc.
_rc=0
out=$(chan_case "stable" "") || _rc=$?
[ "$_rc" -eq 0 ] && [ "$out" = "stable" ] && pass "channel: stamp wins when no env is set" ||
    fail "channel: stamp wins when no env is set (rc=$_rc out=$out)"
_rc=0
out=$(chan_case "stable" "master") || _rc=$?
[ "$_rc" -eq 0 ] && [ "$out" = "master" ] && pass "channel: explicit env overrides the stamp" ||
    fail "channel: explicit env overrides the stamp (rc=$_rc out=$out)"
_rc=0
out=$(chan_case "" "") || _rc=$?
[ "$_rc" -eq 0 ] && [ "$out" = "master" ] && pass "channel: master fallback when nothing is stamped" ||
    fail "channel: master fallback when nothing is stamped (rc=$_rc out=$out)"
_rc=0
out=$(chan_case "" "feature/x") || _rc=$?
[ "$_rc" -eq 0 ] && [ "$out" = "feature/x" ] && pass "channel: any branch env passes through" ||
    fail "channel: any branch env passes through (rc=$_rc out=$out)"
check_live "channel: KIT_BASE_URL builds from the resolved ref" \
    "$UPDATE" \
    -F 'KIT_BASE_URL="${KIT_BASE_URL:-https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit/$KIT_BRANCH}"'
if live_src "$UPDATE_CORE" | grep -qF -- "-e '^KIT_CHANNEL='" &&
    live_src "$UPDATE_CORE" | grep -qF 'echo "KIT_CHANNEL=$KIT_BRANCH"'; then
    pass "channel: install.conf refresh strips and re-stamps KIT_CHANNEL"
else
    fail "channel: install.conf refresh strips and re-stamps KIT_CHANNEL"
fi

# --- 6. ddev version stamp refresh (issue #72) -------------------------------------
# DDEV_VERSION in install.conf is an install-time stamp; ddev upgrades leave
# it behind, and ddev >= 1.25.4 even refuses root-run probes (update.sh runs
# as root). The refresh must re-probe via the kit's helper (ddev exactly as
# the kit runs it) and keep the old stamp when nothing answers.
if live_src "$UPDATE_CORE" | grep -qF -- "-e '^DDEV_VERSION='" &&
    live_src "$UPDATE_CORE" | grep -qF 'echo "DDEV_VERSION=$NEW_DDEV_VERSION"'; then
    pass "ddev stamp: refresh strips and re-stamps DDEV_VERSION"
else
    fail "ddev stamp: refresh strips and re-stamps DDEV_VERSION"
fi
check_live "ddev stamp: probe asks the ddev-as-opencode helper (ddev >= 1.25.4 refuses root)" \
    "$UPDATE_CORE" \
    -q 'sudo -n -u "$OPENCODE_USER" "$LIBDIR/bin/ddev-as-opencode" --version'
check_live "ddev stamp: old stamp survives when no binary answers" "$UPDATE_CORE" -q 's/^DDEV_VERSION=//p'
check_live "ddev stamp: summary line reports the refreshed value" "$UPDATE_CORE" -q 'DDEV_VERSION=$NEW_DDEV_VERSION'

# --- 7. --channel (switch the tracking ref without editing install.conf) --------
_prescan_ln=$(live_src "$UPDATE" | grep -n '_prev_arg' | head -1 | cut -d: -f1)
_resolv_ln=$(live_src "$UPDATE" | grep -n '_kit_stamped_channel=' | head -1 | cut -d: -f1)
if [ -n "$_prescan_ln" ] && [ -n "$_resolv_ln" ] && [ "$_prescan_ln" -lt "$_resolv_ln" ]; then
    pass "channel: pre-scan runs before the stamp resolution (fetch uses the new ref)"
else
    fail "channel: pre-scan runs before the stamp resolution (fetch uses the new ref)"
fi
if live_src "$UPDATE" | grep -q -- '--channel)' &&
    live_src "$UPDATE" | grep -qF -- '--channel requires a ref'; then
    pass "channel: arg loop accepts --channel with a value (not 'unknown option')"
else
    fail "channel: arg loop accepts --channel with a value (not 'unknown option')"
fi
check_live "channel: help text documents --channel" "$UPDATE" -q -- '--channel <ref>'
check_live "channel: switch persists via the KIT_CHANNEL re-stamp" "$UPDATE_CORE" -qF 'KIT_CHANNEL=$KIT_BRANCH'
if ! sh "$UPDATE" --channel >/dev/null 2>&1; then
    pass "channel: missing ref is rejected (arg loop, from a checkout)"
else
    fail "channel: missing ref is rejected (arg loop, from a checkout)"
fi
if sh "$UPDATE" --channel testref --help >/dev/null 2>&1; then
    pass "channel: --help with --channel still works (pre-scan is silent)"
else
    fail "channel: --help with --channel still works (pre-scan is silent)"
fi
if ! sh "$UPDATE" --channel 'foo;rm' >/dev/null 2>&1; then
    pass "channel: ref charset is enforced — metacharacters rejected (0.0.39b S1)"
else
    fail "channel: ref charset is enforced — metacharacters rejected (0.0.39b S1)"
fi
if ! sh "$UPDATE" --channel 'a..b' >/dev/null 2>&1; then
    pass "channel: ref charset is enforced — '..' rejected (URL traversal off the repo prefix, 0.0.39e S4)"
else
    fail "channel: ref charset is enforced — '..' rejected (URL traversal off the repo prefix, 0.0.39e S4)"
fi
if ! env KIT_BRANCH=$(printf 'a\nb') sh "$UPDATE" --help >/dev/null 2>&1; then
    pass "channel: ref charset is enforced — newline rejected, also via env"
else
    fail "channel: ref charset is enforced — newline rejected, also via env"
fi
if sh "$UPDATE" --channel stable --help >/dev/null 2>&1; then
    pass "channel: a real ref shape passes the gate (stable)"
else
    fail "channel: a real ref shape passes the gate (stable)"
fi

# --- 7b. scratch cleanup (review 0.0.39a C1) --------------------------------------
# Split by #346 wave 2: the trap and the fetch-tree hand-off stay in
# update.sh's bootstrap; the install.conf staging temp moved with the
# finalize sections into sh/update-core.sh.
if live_src "$UPDATE" | grep -qF 'trap cleanup EXIT' &&
    live_src "$UPDATE" | grep -qF "trap 'cleanup; exit 1' INT TERM" &&
    live_src "$UPDATE" | grep -qF '_FETCH_TREE="$base"'; then
    pass "cleanup: EXIT/INT/TERM trap removes the fetch tree"
else
    fail "cleanup: EXIT/INT/TERM trap removes the fetch tree"
fi
check_live "cleanup: the conf staging temp is trap-registered in the phase lib" "$UPDATE_CORE" -qF '_CONF_TMP='
check_live "cleanup: fetched tree survives the self re-exec via the environment" "$UPDATE" -qF 'export _FETCH_TREE'

# --- 8. --major / --version (issue #99: upgrades never cross majors) ------------
if live_src "$UPDATE" | grep -q -- '--major)' &&
    live_src "$UPDATE" | grep -q -- '--major must be 1 or 2'; then
    pass "flag: --major parsed, only 1 or 2 accepted"
else
    fail "flag: --major parsed, only 1 or 2 accepted"
fi
if live_src "$UPDATE" | grep -q -- '--version)' &&
    live_src "$UPDATE" | grep -q -- '--version requires an opencode version'; then
    pass "flag: --version parsed with a value"
else
    fail "flag: --version parsed with a value"
fi
if ! sh "$UPDATE" --binary --major 3 >/dev/null 2>&1; then
    pass "flag: --major 3 is rejected"
else
    fail "flag: --major 3 is rejected"
fi
if ! sh "$UPDATE" --binary --version >/dev/null 2>&1; then
    pass "flag: --version without a value is rejected"
else
    fail "flag: --version without a value is rejected"
fi
if live_src "$UPDATE" | grep -q -- '--major 1|2' &&
    live_src "$UPDATE" | grep -q -- '--version <ver>'; then
    pass "flag: help text documents --major and --version"
else
    fail "flag: help text documents --major and --version"
fi
# The requested-major guard moved with the static pin (issue #903): the
# 2.x arm still echoes the live resolve, the 1.x arm guards the major
# argument and re-validates the pin literal's shape before echoing it.
if live_src "$UPDATE_CORE" | grep -A1 -F '2.*)' | grep -qF 'echo "$_rlov_ver"' &&
    live_src "$UPDATE_CORE" | grep -A1 -F 'case "$_rlov_major" in' | grep -qF '1)' &&
    live_src "$UPDATE_CORE" | grep -qF '_rlov_ver="1.19.6"'; then
    pass "resolve: latest-version resolution guards the requested major"
else
    fail "resolve: latest-version resolution guards the requested major"
fi
if live_src "$UPDATE_CORE" | grep -q 'registry.npmjs.org/@opencode/cli-' &&
    live_src "$UPDATE_CORE" | grep -q 'registry.npmjs.org/@opencode-ai/cli-'; then
    pass "resolve: 2.x channel is the npm registry (with scope fallback)"
else
    fail "resolve: 2.x channel is the npm registry (with scope fallback)"
fi
if live_src "$UPDATE_CORE" | grep -q '^sync_tui_registration() {' &&
    live_src "$UPDATE_CORE" | grep -q 'tui_plugin_sync_user "$_str_major"' &&
    live_src "$TUIPLUGIN" | grep -qF 'rm -rf "${_tp_user_dir:?}/plugins/opencode-permissions-kit"'; then
    pass "tui: registration flips with the major (sync function, both directions)"
else
    fail "tui: registration flips with the major (sync function, both directions)"
fi
if live_src "$UPDATE_CORE" | grep -n 'sync_tui_registration "$_maj_after"' |
    head -1 | cut -d: -f1 | grep -q .; then
    pass "tui: a major flip re-anchors the registration even in --only-binary runs"
else
    fail "tui: a major flip re-anchors the registration even in --only-binary runs"
fi

# OPENCODE_MAJOR re-stamp discipline (0.0.44a V5/V20, hardened 0.0.44b
# W4): a RETURNED version line is always a major (2.x prints "opencode
# vN...", 1.x the bare version — current_opencode_major parity; the old
# gate treated 1.x as undetermined and kept a stale 2-stamp across the
# documented `--major 1` downgrade). Only an empty probe (unknown) keeps
# the previous stamp; both stamp writes fail loud (rc 2 = post-copy).
_restamp_block=$(sed -n '/^    if \[ "\$new" != "unknown" \]; then/,/^    fi$/p' "$UPDATE_CORE")
_restamp_writes=$(printf '%s\n' "$_restamp_block" | sed 's/^[[:space:]]*#.*$//' |
    grep -c 'OPENCODE_MAJOR=$_new_major' || true)
_restamp_guards=$(printf '%s\n' "$_restamp_block" | sed 's/^[[:space:]]*#.*$//' |
    grep -c 'return 2' || true)
if grep -qF 'OPENCODE_MAJOR stamp left unchanged' "$UPDATE_CORE" &&
    [ "$_restamp_writes" -eq 2 ] && [ "$_restamp_guards" -ge 2 ]; then
    pass "re-stamp only on a probed line, writes fail loud (V5/V20, W4 shape)"
else
    fail "re-stamp only on a probed line, writes fail loud (V5/V20, W4 shape, writes=$_restamp_writes guards=$_restamp_guards)"
fi
# behavioral: the extracted block runs against a fixture conf with a
# direct sudo shim — 0.0.44b W4's regression case (bare 1.x line) must
# stamp 1 over a stale 2 (the old code kept 2 and the wrapper passed the
# 2.x-only --standalone to a 1.x binary).
if [ -n "$_restamp_block" ]; then
    _rst_conf="$WORK/install.conf"
    _rst_run() {
        printf 'OPENCODE_MAJOR=2\n' >"$_rst_conf"
        (
            CONFDIR="$WORK"
            sudo() { "$@"; }
            log() { :; }
            new="$_rst_line"
            eval "$_restamp_block"
        ) >/dev/null 2>&1
        sed -n 's/^OPENCODE_MAJOR=//p' "$_rst_conf" | tail -1
    }
    _rst_line="opencode v2.0.11"
    [ "$(_rst_run)" = "2" ] &&
        pass "re-stamp: 2.x line stamps 2 (W4)" ||
        fail "re-stamp: 2.x line stamps 2 (W4)"
    _rst_line="1.18.31"
    [ "$(_rst_run)" = "1" ] &&
        pass "re-stamp: bare 1.x line stamps 1 over a stale 2 (W4)" ||
        fail "re-stamp: bare 1.x line stamps 1 over a stale 2 (W4)"
    _rst_line="unknown"
    [ "$(_rst_run)" = "2" ] &&
        pass "re-stamp: unknown probe keeps the previous stamp (V5)" ||
        fail "re-stamp: unknown probe keeps the previous stamp (V5)"
    # a NON-matching non-empty line (a warning grabbed by head -1) is
    # unparseable, not major 1 — it must keep the stamp too (0.0.44c C6)
    _rst_line="warn: something odd on stdout"
    [ "$(_rst_run)" = "2" ] &&
        pass "re-stamp: unparseable line keeps the previous stamp (C6)" ||
        fail "re-stamp: unparseable line keeps the previous stamp (C6)"
    # dev-suffixed and digit-leading noise are unparseable too (0.0.44d
    # F3: the bare-version arm is full-line anchored)
    _rst_line="2.0.11-dev"
    [ "$(_rst_run)" = "2" ] &&
        pass "re-stamp: dev-suffixed line keeps the previous stamp (F3)" ||
        fail "re-stamp: dev-suffixed line keeps the previous stamp (F3)"
    _rst_line="404 not found"
    [ "$(_rst_run)" = "2" ] &&
        pass "re-stamp: digit-leading noise keeps the previous stamp (F3)" ||
        fail "re-stamp: digit-leading noise keeps the previous stamp (F3)"

    # current_opencode_major anchors the same way (0.0.44e E2): this value
    # picks the UPGRADE CHANNEL — a misparsed probe on a 2.x host must fall
    # through to the install.conf stamp, not resolve the 1.x channel.
    _com_fns=$(extract_func "$UPDATE_CORE" version_major)
    _com_c=$(extract_func "$UPDATE_CORE" current_opencode_major)
    # literal newline in quotes: $(printf '\n') strips it and glues the
    # function bodies together (Syntax error: Bad function name)
    _com_fns="$_com_fns
$_com_c"
    if [ -n "$_com_fns" ]; then
        _com_dir="$WORK/comconf"
        mkdir -p "$_com_dir"
        printf 'OPENCODE_MAJOR=2\n' >"$_com_dir/install.conf"
        _com_run() {
            (
                CONFDIR="$_com_dir"
                INSTALL_CONF="$_com_dir/install.conf"
                opencode_version_line() { printf '%s\n' "$_probe"; }
                eval "$_com_fns"
                current_opencode_major
            )
        }
        _probe="opencode v2.0.11"
        [ "$(_com_run)" = "2" ] &&
            pass "major probe: 2.x line -> 2 (E2)" ||
            fail "major probe: 2.x line -> 2 (E2)"
        _probe="1.18.31"
        [ "$(_com_run)" = "1" ] &&
            pass "major probe: bare 1.x line -> 1 (E2)" ||
            fail "major probe: bare 1.x line -> 1 (E2)"
        _probe="404 not found"
        [ "$(_com_run)" = "2" ] &&
            pass "major probe: noise falls through to the stamp, not 1 (E2)" ||
            fail "major probe: noise falls through to the stamp, not 1 (E2)"
        _probe="2.0.11-dev"
        [ "$(_com_run)" = "2" ] &&
            pass "major probe: dev-suffixed line falls through to the stamp (E2)" ||
            fail "major probe: dev-suffixed line falls through to the stamp (E2)"
    else
        fail "current_opencode_major extractable (E2)"
    fi
else
    fail "re-stamp block extractable (W4)"
fi

# --- install.sh install-time major stamp + preflight probe (0.0.44f F1) -----------
# Statics: the anchored shape must exist at the third site of the class,
# the bare default-to-1 must be gone, and the preflight must probe the
# reused binary bounded. The arm statics are scoped to the extracted
# STAMP block — the preflight probe carries the same idiom and would
# satisfy a file-wide grep (the 0.0.42d token-blindness class).
# Behavioral pins for the anchored semantics live above (E2 probes);
# e2e covers the parseable paths with real binaries.
INSTALL="$SCRIPT_DIR/../../files/install.sh"
_f1_dir="$WORK/f1stamp"
mkdir -p "$_f1_dir"
# The major-stamp block moved with do_deploy_phase — install-core.sh
# since #346 wave 3.
sed -n '/_stamp_ver=/,/major stamp skipped/p' "$INSTALL_CORE" >"$_f1_dir/stampblock"
if [ -s "$_f1_dir/stampblock" ]; then
    # Scoping tripwires (0.0.44g G1): the end anchor above is PROSE (the
    # log line) — a rewording would silently run the range to EOF and
    # decay the arm greps back to file-wide/token-blind (the 0.0.42d
    # class). Both decay modes fail LOUD instead: preflight tokens inside
    # the block, or a block grown past every legitimate edit's size.
    check_absent "stamp block scoping: no preflight tokens inside (G1)" \
        "$_f1_dir/stampblock" -q '_pf_oc'
    check "stamp block scoping: block stays compact, no EOF over-run (G1)" \
        sh -c "[ \"\$(wc -l < \"\$1\")\" -le 58 ]" _ "$_f1_dir/stampblock"
    check "install-time stamp anchors the sed major arm (F1)" \
        sh -c 'grep -qF "s/^opencode v\\([0-9][0-9]*\\).*" "$1"' _ "$_f1_dir/stampblock"
    check "install-time stamp anchors the bare-version arm (F1)" \
        sh -c 'grep -qF "grep -qE '"'"'^[0-9]+(\\.[0-9]+)*$'"'"'" "$1"' _ "$_f1_dir/stampblock"
    check "unparseable probe keeps the stamp and warns (F1)" \
        sh -c "grep -qF 'OPENCODE_MAJOR stamp left unchanged' \"\$1\" && grep -qF 'stamp skipped: version probe unparseable' \"\$1\"" _ "$_f1_dir/stampblock"
else
    fail "install-time stamp block extractable (F1)"
fi
# #407 a P2: the guarded stamp block lives in install-core.sh since
# wave 3 — the absence covers BOTH files (the suite's own idiom).
check "install-time stamp has no bare default-to-1 (F1)" \
    sh -c "! grep -qE '^[[:space:]]+OPENCODE_MAJOR=1\$' \"\$1\" && ! grep -qE '^[[:space:]]+OPENCODE_MAJOR=1\$' \"\$2\"" _ "$INSTALL" "$INSTALL_CORE"
check_live "preflight probes the reused binary bounded (F1)" "$INSTALL_CORE" -qF 'timeout 10 "$_pf_oc_bin" --version'
if live_src "$INSTALL_CORE" | grep -qF 'does not answer --version' &&
    live_src "$INSTALL_CORE" | grep -qF "the install reuses this binary"; then
    pass "preflight warns instead of aborting on an unresponsive binary (F1)"
else
    fail "preflight warns instead of aborting on an unresponsive binary (F1)"
fi

# --- streamed stdin guard (0.0.45c S8) + help-text drift (D2) ---------------------
# A streamed update (curl | sudo bash) has the script body on stdin: the
# prompt helpers must never fall back to reading it — install.sh has set
# UI_NO_STDIN_FALLBACK since 0.0.39b C6; update.sh, the one remaining
# streamed entry point, consumed script bytes as the confirm answer and
# unknown input silently resolved to the default y. Set AND exported:
# the re-exec'd fetched copy below inherits it.
if live_src "$UPDATE" | grep -qE '^[[:space:]]*UI_NO_STDIN_FALLBACK=1$' &&
    live_src "$UPDATE" | grep -qE '^[[:space:]]*export UI_NO_STDIN_FALLBACK$' &&
    live_src "$UPDATE" | grep -qF 'export UI_NO_STDIN_FALLBACK'; then
    pass "streamed update never reads the confirm answer from the script stream (S8)"
else
    fail "streamed update never reads the confirm answer from the script stream (S8)"
fi
# #818 e T1 (the install.sh twin's hardening): full-line anchors —
# update.sh's pair is legitimately indented inside the arm, so the
# anchor tolerates leading whitespace but demands the line be EXACTLY
# the assignment/export; the one-line joined spellings are forbidden
# by the check_absent twin. A re-gate (indented pair inside a
# conditional) stays caught by the anchors' full-line shape unless
# the gated body keeps the exact lines — a shape the shfmt gate
# rejects (#818 e T2: the invariant is lint+pin, not pin alone).
check_absent "update.sh guards on neither one-line joined spelling (#818 e T1)" \
    "$UPDATE" -qF 'UI_NO_STDIN_FALLBACK=1; export UI_NO_STDIN_FALLBACK'
check_absent "update.sh guards on neither &&-joined spelling (#818 e T1)" \
    "$UPDATE" -qF 'UI_NO_STDIN_FALLBACK=1 && export'
# #818 e U2: the binonly stdin leg carries its own guard — the count
# pin: exactly TWO full-line guard sites in update.sh (the fetch arm
# and the binonly leg; a third would be loud, a missing one red).
if [ "$(live_src "$UPDATE" | grep -cE '^[[:space:]]*UI_NO_STDIN_FALLBACK=1$')" = 2 ]; then
    pass "u2: the streamed --only-binary leg carries the consent guard (#818 e U2)"
else
    fail "u2: binonly guard count (got $(live_src "$UPDATE" | grep -cE '^[[:space:]]*UI_NO_STDIN_FALLBACK=1$')) (#818 e U2)"
fi

# --- #818 a U2: the checkout leg's headless guard ---------------------------------
# The deploy gate's confirm() (extracted from update.sh, comment-stripped
# via live_src — an unextractable body fails every leg below loud) runs
# DETACHED (setsid: no controlling terminal), stdin at EOF: the y default
# must NOT fire — the gate refuses loud instead (a root re-deploy with no
# consent on record was the defect). Piped stdin carrying actual bytes
# still answers (n declines; an empty line is Enter, the documented y
# default), and --yes short-circuits before any read.
_u2_dir="$WORK/u2"
mkdir -p "$_u2_dir"
live_src "$UPDATE" | awk '/^confirm\(\) \{/,/^\}/' >"$_u2_dir/confirm-body.sh"
check "u2: the confirm body is extractable and carries the guard (#818 a U2)" \
    sh -c 'grep -qF "no terminal for the deploy confirmation" "$1"' _ "$_u2_dir/confirm-body.sh"
_u2_rc=0
_u2_out=$(setsid sh -c '. "$1"; YES=false; confirm "Deploy the kit?"' \
    _ "$_u2_dir/confirm-body.sh" </dev/null 2>&1) || _u2_rc=$?
if [ "$_u2_rc" -eq 1 ] &&
    printf '%s' "$_u2_out" | grep -qF 'no terminal for the deploy confirmation and stdin is at EOF'; then
    pass "u2: headless checkout-run refuses the deploy gate (no tty + EOF, #818 a U2)"
else
    fail "u2: headless leg (rc=$_u2_rc out=$_u2_out) (#818 a U2)"
fi
_u2_rc=0
printf 'n\n' | setsid sh -c '. "$1"; YES=false; confirm "Deploy the kit?"' \
    _ "$_u2_dir/confirm-body.sh" >/dev/null 2>&1 || _u2_rc=$?
if [ "$_u2_rc" -eq 1 ]; then
    pass "u2: piped stdin with a real answer still declines on n (#818 a U2)"
else
    fail "u2: piped-n leg (rc=$_u2_rc) (#818 a U2)"
fi
_u2_rc=0
printf '\n' | setsid sh -c '. "$1"; YES=false; confirm "Deploy the kit?"' \
    _ "$_u2_dir/confirm-body.sh" >/dev/null 2>&1 || _u2_rc=$?
if [ "$_u2_rc" -eq 0 ]; then
    pass "u2: a piped empty line is Enter — the documented y default holds (#818 a U2)"
else
    fail "u2: piped-Enter leg (rc=$_u2_rc) (#818 a U2)"
fi
# #818 c U6: a CRLF decline must DECLINE — read's IFS trim covers
# space/tab but not \r, so `n\r` reached the case as unknown input and
# resolved to the y default (an explicit decline consenting a root
# re-deploy). The \r strip closes it; the leg pins the shape.
_u2_rc=0
printf 'n\r\n' | setsid sh -c '. "$1"; YES=false; confirm "Deploy the kit?"' \
    _ "$_u2_dir/confirm-body.sh" >/dev/null 2>&1 || _u2_rc=$?
if [ "$_u2_rc" -eq 1 ]; then
    pass "u6: a CRLF piped decline declines, not consents (#818 c U6)"
else
    fail "u6: CRLF decline leg (rc=$_u2_rc) (#818 c U6)"
fi
_u2_rc=0
setsid sh -c '. "$1"; YES=true; confirm "Deploy the kit?"' \
    _ "$_u2_dir/confirm-body.sh" </dev/null >/dev/null 2>&1 || _u2_rc=$?
if [ "$_u2_rc" -eq 0 ]; then
    pass "u2: --yes short-circuits before any read (headless stays green, #818 a U2)"
else
    fail "u2: --yes leg (rc=$_u2_rc) (#818 a U2)"
fi
# #818 b U1: the streamed arm's shape — UI_NO_STDIN_FALLBACK set,
# no controlling terminal, SCRIPT BYTES on stdin (the re-exec'd copy
# inherits the var; the pre-b confirm consumed the bytes as the
# answer and unknown input resolved to the y default — the 0.0.45c S8
# class reopened). The gate must refuse BEFORE reading stdin: under
# the bug this exact shape confirmed (rc 0, the garbage line eaten);
# the refusal's rc 1 + message IS the discrimination.
_u1_rc=0
_u1_out=$(
    UI_NO_STDIN_FALLBACK=1 setsid sh -c '. "$1"; YES=false; confirm "Deploy the kit?"' \
        _ "$_u2_dir/confirm-body.sh" 2>&1 <<'EOF'
mktemp "${TMPDIR:-/tmp}/opk-fsb-heal.XXXXXXXX" || {
EOF
) || _u1_rc=$?
if [ "$_u1_rc" -eq 1 ] &&
    printf '%s' "$_u1_out" | grep -qF 'no terminal available for the deploy confirmation'; then
    pass "u1: streamed arm (var set, script bytes on stdin) refuses before reading stdin (#818 b U1)"
else
    fail "u1: streamed leg (rc=$_u1_rc out=$_u1_out) (#818 b U1)"
fi
check_absent "update.sh --help no longer claims prompt-free defaults (D2)" \
    "$UPDATE" -qF 'No prompts by default'

# --- OpenChamber policy pin re-apply (issue #154, Tier 2) -------------------------
# Opt-in only: the pin is re-applied when install.conf says
# OPENCHAMBER_POLICY=yes (sourced above), never created without the
# opt-in, and an admin-owned policy.json without the opt-in stays
# untouched.
if live_src "$UPDATE_CORE" | grep -qF '[ "${OPENCHAMBER_POLICY:-}" = "yes" ]' &&
    live_src "$UPDATE_CORE" | grep -qF 'sudo mv -f "$_ocp_tmp" /etc/openchamber/policy.json'; then
    pass "update re-applies the policy pin when opted in"
else
    fail "update re-applies the policy pin when opted in"
fi
check "update never creates the policy pin without the opt-in" \
    sh -c "! grep -qF 'OPENCHAMBER_POLICY=\"yes\"' \"\$1\" && ! grep -qF 'OPENCHAMBER_POLICY=\"yes\"' \"\$2\"" _ "$UPDATE" "$UPDATE_CORE"
# 0.0.47a F1: the re-apply never overwrites admin content — byte-gate on
# the kit one-liner, loud skip (not a silent tee) when the file diverges,
# and the write sits in the gated else branch.
if live_src "$UPDATE_CORE" | grep -qF '_oc_expected=' &&
    live_src "$UPDATE_CORE" | grep -qF '!= "$_oc_expected" ]' &&
    live_src "$UPDATE_CORE" | grep -qF 'diverges from the kit pin (admin-owned content) — left untouched'; then
    pass "update re-apply is byte-gated on kit-shaped content (0.0.47a F1)"
else
    fail "update re-apply is byte-gated on kit-shaped content (0.0.47a F1)"
fi
check_live "install twin carries the same admin-content gate (0.0.47a F1)" \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh" \
    -qF 'diverges from the kit pin'

# --- issue #164: presence probes run at the write's authority ---------------------
# The openchamber gate probed /etc/openchamber/policy.json at INVOKING-user
# level while its else branch writes via sudo: with an admin-created 0700
# /etc/openchamber a direct non-root run read "absent" and the sudo write
# reconfigured admin-owned state.
# Sweep account (#198 a W2 — reproducible): the literal pattern
# '\[ -[fde] /etc' over install.sh/update.sh/uninstall.sh yields 12 hits
# at the wave base. Fixed in the wave: the three openchamber gates
# (update.sh re-apply, install.sh install-time twin, uninstall.sh
# removal gate incl. its content grep). Deliberately plain: install.sh's
# /etc/opencode-permissions-kit backup/heal/install.conf reads (root==root
# or a benign re-prompt; the opt-in detection's branch writes nothing),
# update.sh's /etc/alpine-release OS detect (no write branch), and
# uninstall's [ -e /etc/sudoers.d/opencode ] message-only arm and
# [ -d /etc/opencode ] legacy conf-dir gate — the account's 12th hit
# (#198 b B1): /etc is world-searchable on every realistic host, so
# the probe cannot read developer-blind; disagreement leaves inactive
# legacy files, and no active grant rides it (the grant is the a W1
# symlink). Outside
# the pattern's letters but inside its class, checked and left plain:
# update.sh's old-layout rm ([ -e "$_opk_old" ] under $LIBDIR —
# disagreement leaves a benign leftover) and the xdg-open never-shadow
# gate (/usr/local/bin — ln without -f cannot overwrite a hidden
# target). #198 a W1 closed the class's one live sibling the pattern
# cannot see (-L is not in [fde]): uninstall's legacy sudoers symlink
# gate — its [ -L ] + readlink now ride sudo.
check "update openchamber presence probe escalates like the write (issue #164)" \
    sh -c "grep -qF 'sudo test -f /etc/openchamber/policy.json' \"\$1\" \
        && ! grep -qF '[ -f /etc/openchamber/policy.json ]' \"\$1\" \
        && ! grep -qF '[ -f /etc/openchamber/policy.json ]' \"\$2\"" _ "$UPDATE_CORE" "$UPDATE"
check_live "install twin probes at the same authority (issue #164)" \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh" \
    -qF 'sudo test -f /etc/openchamber/policy.json'
if live_src "$UNINSTALL_CORE" | grep -qF 'sudo test -f /etc/openchamber/policy.json' &&
    live_src "$UNINSTALL_CORE" | grep -qF '[ "$(sudo cat /etc/openchamber/policy.json 2>/dev/null)" = "$_un_oc_expected" ]'; then
    pass "uninstall twin probes at the same authority (issue #164)"
else
    fail "uninstall twin probes at the same authority (issue #164)"
fi

# Behavioral (L1/L4): the extracted gate block runs verbatim against a
# fixture /etc/openchamber, mode 000 — caller-blind, root-visible (the
# sudo stub models root's DAC override by flipping the dir open around
# read-only probes only; writes are logged, never executed). Fixed probe
# + divergent admin file under the blind dir -> warn branch, NO write.
# Control (readable dir, kit-shaped file) -> the write branch still flows.
# In-vitro sabotage (plain [ -f ] re-planted) -> the bug fires: the same
# blind state slips into the sudo write, proving the pin discriminates.
OC164_BLOCK="$(sed -n '/^        _oc_expected=/,/^        fi$/p' "$UPDATE_CORE")"
# #198 a W5: a drifted end anchor over-captures to EOF — bound the block
# so anchor drift fails HERE, loudly, instead of surfacing later as a
# confusing S1/S2 'got:' dump (the block is 93 lines at the pr-01110
# round-b fix wave, MEASURED with this sed range after the round-b
# edits — the round-b ledger first said 83/+16 computed from guessed
# deltas and the sweep axis's measurement corrected it to 93/+26 over
# the pre-fix 67: 41 before it — 21 after #211 a F17's atomic stage+mv,
# +7 from #211 b W8's trap registration and mv-semantics comments, +1
# from the #346 wave-2 area comment shape, +12 from #902's observed
# staging if/else — the tee/chmod/mv arms branch (21+7+1+12 = 41) —
# then +11 from #1035 W2's
# planted-directory gate, whose sudo test -d refusal arm rides inside
# the cut with the stub flowing through test's rc; then +15 from the
# #933 S4 staging-dir ownership gate — comment block + stat probe +
# if/else/fi around the unchanged staging chain, whose sudo stat arm
# the stub below answers; then +26 from the pr-01110 fix waves (the F1
# mode arm with its second stat probe + zero-pad compare, the F5
# adoption detail, the F6 pin-coherence elif, and their widened
# comments); bound = block + 4,
# the slack the ledger has carried since the 41-line era).
if [ -n "$OC164_BLOCK" ] &&
    [ "$(printf '%s\n' "$OC164_BLOCK" | wc -l)" -le 97 ] &&
    printf '%s' "$OC164_BLOCK" | grep -qF 'sudo test -f /etc/openchamber/policy.json'; then
    pass "openchamber gate block extractable from update-core.sh (issue #164)"
else
    fail "openchamber gate block not extractable (anchor drift?)"
    OC164_BLOCK=""
fi
OC164_ETC="$WORK/oc164-root/etc/openchamber"
mkdir -p "$OC164_ETC"
# oc164_run <block> <dir-mode> — helpers stubbed to markers; sudo models
# root: test/cat flip the fixture dir open for the probe and restore the
# scenario mode afterwards, every write verb logs SUDO-WRITE.
oc164_run() {
    (
        _oc_dir="$OC164_ETC"
        ui_warn() { echo "WARN|$1"; }
        ui_detail() { echo "DETAIL|$*"; }
        ui_success() { echo "OK|$1"; }
        log() { :; }
        sudo() {
            case "$1" in
                test | cat)
                    _oc_cmd="$1"
                    shift
                    chmod 700 "$_oc_dir"
                    if [ "$_oc_cmd" = test ]; then
                        [ "-f" = "$1" ] && [ -f "$2" ]
                        _oc_rc=$?
                    else
                        command cat "$1" 2>/dev/null
                        _oc_rc=$?
                    fi
                    chmod "$OC164_MODE" "$_oc_dir"
                    return "$_oc_rc"
                    ;;
                tee)
                    command cat >/dev/null
                    echo "SUDO-WRITE tee"
                    ;;
                # The #933 S4 ownership probe: root's stat answers the
                # scenario uid — 0 (root-owned) everywhere by default, a
                # non-root uid only in the S4 foreign-dir leg; the mode
                # answer defaults 755, 1777 only in the F1 mode-gap leg.
                stat)
                    shift
                    if [ "$2" = %a ]; then echo "${OC164_MODE:-755}"; else echo "${OC164_UID:-0}"; fi
                    ;;
                *) echo "SUDO-WRITE $*" ;;
            esac
        }
        # The block registers its staged temp via _tmp_track (update-core's
        # trap helper); the driver never defined it, so every leg printed
        # an "eval: _tmp_track: not found" stderr row (#1123). No-op stub:
        # temp tracking is not this pin's asserted channel.
        _tmp_track() { :; }
        eval "$1"
    )
}
# The rewrite is verified, not trusted (#497 c M1): every absolute-path
# token in the rewritten block must be scratch-prefixed — the expected
# content's /usr/local/bin/opencode is data, not an operand — and no
# /etc/openchamber literal may survive: a missed literal would make the
# stub's REAL probe arms read the HOST's file instead of the fixture.
OC164_FIXED="$(printf '%s' "$OC164_BLOCK" | sed "s|/etc/openchamber|$OC164_ETC|g")"
OC164_SABOTAGE="$(printf '%s' "$OC164_FIXED" |
    sed 's|sudo test -f \([^ ]*\) |[ -f \1 ] |')"
_oc164_leak="$(abs_path_leaks "$OC164_FIXED" "$OC164_ETC" '/usr/local/bin/opencode')"
_oc164_lit="$(printf '%s\n' "$OC164_FIXED" | sed "s|$OC164_ETC|@SCRATCH@|g" |
    sed 's/^[[:space:]]*//; /^#/d' |
    tr -d "\"'" | grep -F '/etc/openchamber' | head -n 1)"
if [ -n "$OC164_BLOCK" ] && [ -z "$_oc164_leak" ] && [ -z "$_oc164_lit" ]; then
    # S1: admin 0700 dir (mode 000 = caller-blind), divergent content.
    # uid 0 has no caller-blind state (CAP_DAC_OVERRIDE sees through
    # mode 000), so the arm is uid-gated with a disclosed skip (the
    # S3 sibling's L4b shape; #859).
    if [ "$(id -u)" = 0 ]; then
        echo "  SKIP  #164 S1 blind-admin-dir arm (uid 0: no caller-blind state; needs non-root)"
    else
        printf '{ "opencodeBinary": "/usr/local/bin/somewhere-else" }\n' \
            >"$OC164_ETC/policy.json"
        chmod 000 "$OC164_ETC"
        OC164_MODE=000
        _out="$(oc164_run "$OC164_FIXED" || true)"
        if printf '%s' "$_out" | grep -q '^WARN|openchamber policy pin NOT re-applied' &&
            ! printf '%s' "$_out" | grep -q 'SUDO-WRITE'; then
            pass "#164 S1: blind admin dir + divergent file -> warn, no write"
        else
            fail "#164 S1: gate must warn and not write (got: $_out)"
        fi
    fi
    # S2 control: readable dir, kit-shaped content -> write branch flows.
    chmod 755 "$OC164_ETC"
    printf '{ "opencodeBinary": "/usr/local/bin/opencode" }\n' \
        >"$OC164_ETC/policy.json"
    chmod 755 "$OC164_ETC"
    OC164_MODE=755
    _out="$(oc164_run "$OC164_FIXED" || true)"
    if printf '%s' "$_out" | grep -q '^OK|openchamber policy pin re-applied' &&
        printf '%s' "$_out" | grep -q 'SUDO-WRITE'; then
        pass "#164 S2: readable dir + kit shape -> write branch (control)"
    else
        fail "#164 S2: control must reach the write branch (got: $_out)"
    fi
    # S4 (issue #933): foreign-owned staging dir — the stat probe answers
    # a non-root uid, the ownership gate skips the pin loud BEFORE any
    # staging op (no SUDO-WRITE tee row, no OK row; the divergence gate
    # above is not even reached for kit-shaped content).
    OC164_UID=33
    _out="$(oc164_run "$OC164_FIXED" || true)"
    OC164_UID=0
    if printf '%s' "$_out" | grep -q '^WARN|openchamber policy pin NOT re-applied: .* is not root-owned or allows non-root writes, or could not be probed' &&
        printf '%s' "$_out" | grep -q '^DETAIL|adopt it: sudo chown root:root .* && sudo chmod go-w .*, then re-run update' &&
        ! printf '%s' "$_out" | grep -q 'SUDO-WRITE tee' &&
        ! printf '%s' "$_out" | grep -q '^OK|'; then
        pass "#933 S4: non-root-owned staging dir -> warn + adoption detail, no staging op"
    else
        fail "#933 S4: ownership gate must warn and not stage (got: $_out)"
    fi
    # F1 mode-gap leg: a ROOT-owned but group/world-writable dir — the
    # mode probe answers 1777 while the uid answers 0; the same skip arm
    # fires on the mode bits, no staging op.
    OC164_MODE=1777
    _out="$(oc164_run "$OC164_FIXED" || true)"
    OC164_MODE=755
    if printf '%s' "$_out" | grep -q '^WARN|openchamber policy pin NOT re-applied: .* is not root-owned or allows non-root writes, or could not be probed' &&
        ! printf '%s' "$_out" | grep -q 'SUDO-WRITE tee' &&
        ! printf '%s' "$_out" | grep -q '^OK|'; then
        pass "pr-01110 a F1: root-owned group/world-writable staging dir -> warn, no staging op"
    else
        fail "pr-01110 a F1: mode-gap arm must warn and not stage (got: $_out)"
    fi
    # S3 in-vitro sabotage: the old plain [ -f ] shape over the same blind
    # state MUST fire the sudo write — the discrimination proof. The
    # replacement keeps the test command BALANCED ([ -f <path> ]; #198 a
    # W3: the unbalanced form discriminated via a broken-test rc-2
    # fallthrough, not the blind-probe mechanism). uid 0 has no
    # caller-blind state (CAP_DAC_OVERRIDE sees through mode 000), so the
    # pin is environment-marked and skipped for root (L4b).
    if [ "$(id -u)" = 0 ]; then
        echo "  SKIP  #164 S3 sabotage discrimination (uid 0: no caller-blind state; needs non-root)"
    else
        chmod 000 "$OC164_ETC"
        OC164_MODE=000
        _out="$(oc164_run "$OC164_SABOTAGE" || true)"
        if printf '%s' "$_out" | grep -q 'SUDO-WRITE'; then
            pass "#164 S3: plain [ -f ] sabotage slips into the write (discriminates)"
        else
            fail "#164 S3: sabotage run must fire the write (pin is vacuous?)"
        fi
    fi
    chmod 755 "$OC164_ETC"
else
    # extraction-empty already failed named above (#198 a W5 arm) —
    # only a non-empty block with a sandbox failure fails here
    # (#497 d N5: the diagnosis must name the cause).
    if [ -n "$OC164_BLOCK" ]; then
        fail "gate block sandbox (lit:$_oc164_lit leak:$_oc164_leak) (#164, #497 c M1, #497 d N5)"
    fi
fi

# --- shell-startup hook re-apply via getent home (issue #192) --------------------
# The rc-hook section must reach the REAL developer home (getent-resolved
# DEFAULT_HOME). On the root-shell installs the installer now refuses,
# the old /home/$DEFAULT_USER gate pointed at /home/root (never exists)
# and this whole section SKIPPED SILENTLY — while status.sh kept telling
# users "run opk update". Pins: uid-0 developer -> loud skip, no writes;
# missing home -> loud skip; healthy home -> the hook line is appended.
_hk_block="$(sed -n '/^    # Root-shell installs (issue #192)/,/^    fi$/p' "$UPDATE_CORE")"
if [ -n "$_hk_block" ]; then
    pass "shell-startup hook block extractable from update-core.sh (issue #192)"
    _hk_run() {
        # $1=DEFAULT_USER $2=uid|empty=id-fails $3=DEFAULT_HOME — sudo runs
        # inlined (the suite is rootless), ui/log echo, so arms assert on
        # output. An EMPTY uid makes id fail, executing the probe's
        # `|| echo 1` fallback arm (#196 a T2). $4=OPENCODE_USER (default
        # 'opencode' — update.sh always provides the value, the extraction
        # must mirror its caller's environment, #824 D7: the gate legs
        # drive both arms through it).
        (
            DEFAULT_USER="$1"
            DEFAULT_HOME="$3"
            export DEFAULT_USER DEFAULT_HOME
            OPENCODE_USER="${4:-opencode}"
            export OPENCODE_USER
            HK_UID="$2"
            export HK_UID
            id() {
                [ "${1:-}" = "-u" ] || return 1
                [ -n "$HK_UID" ] &&
                    printf '%s\n' "$HK_UID" || return 1
            }
            sudo() { "$@"; }
            ui_warn() { echo "warn: $*"; }
            ui_detail() { echo "detail: $*"; }
            ui_success() { echo "success: $*"; }
            log() { echo "log: $*"; }
            # The eval'd section carries the #986 rc-loop link gate; the
            # walker stub mirrors update.sh's legacy-parity contract (the
            # walker's own verdicts are pinned in test-staged-write.sh 6b).
            dev_home_sane() { return 0; }
            eval "$_hk_block"
        ) 2>&1
    }
    _rc=0
    _out=$(_hk_run root 0 "$WORK/hku-root") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -q 'shell-startup hooks skipped' &&
        printf '%s' "$_out" | grep -q 'uid 0' &&
        ! printf '%s' "$_out" | grep -q 'ddev terminal hook installed'; then
        pass "uid-0 developer: loud skip, no hook provisioning for root"
    else
        fail "uid-0 developer: loud skip, no hook provisioning for root (rc=$_rc out=$_out)"
    fi
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-missing") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -q 'does not exist' &&
        ! printf '%s' "$_out" | grep -q 'ddev terminal hook installed'; then
        pass "missing home: loud skip instead of the old silent one"
    else
        fail "missing home: loud skip instead of the old silent one (rc=$_rc out=$_out)"
    fi
    mkdir -p "$WORK/hku-home"
    printf '# plain rc\n' >"$WORK/hku-home/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-home") || _rc=$?
    if [ "$_rc" -eq 0 ] && grep -q 'opencode-permissions-kit/sh/ddev-terminal.sh' "$WORK/hku-home/.bashrc" &&
        grep -q 'opencode-permissions-kit/sh/shell-warn.sh' "$WORK/hku-home/.bashrc" &&
        printf '%s' "$_out" | grep -qF "ddev terminal hook installed into $WORK/hku-home/.bashrc"; then
        pass "healthy home: shell-warn + ddev hook lines appended to the real rc"
    else
        fail "healthy home: shell-warn + ddev hook lines appended to the real rc (rc=$_rc out=$_out rcfile=$(cat "$WORK/hku-home/.bashrc" 2>/dev/null))"
    fi
    # Exact rendered hook lines (#331 a a-1): the splice-seam
    # discriminator. The wraps in install.sh/update.sh emit these lines
    # through dq-splice continuations; every substring-shaped pin (and
    # every gate -- lint, ratchet, join guard) stays green on a seam
    # mutation, while grep -qxF on the full rendered line fails on any
    # seam-space or word-split regression. Expected bytes regenerated
    # from the committed emissions.
    if grep -qxF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)' "$WORK/hku-home/.bashrc" &&
        grep -qxF '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit (ddev always runs as opencode)' "$WORK/hku-home/.bashrc"; then
        pass "healthy home: hook lines rendered byte-exactly (splice-seam pin)"
    else
        fail "healthy home: hook lines rendered byte-exactly (splice-seam pin; rcfile=$(cat "$WORK/hku-home/.bashrc" 2>/dev/null))"
    fi
    # Heal arms (#331 b b-1): a legacy rc (pre-/sh/ paths) takes the sed
    # REWRITE branch -- until this fixture no test executed it. The
    # healed lines must land byte-exactly on the current hook lines; a
    # seam mutation in the sed splices changes the BRE or the healed
    # bytes and fails these -qxF pins while every substring-shaped
    # check stays green.
    mkdir -p "$WORK/hku-heal"
    {
        printf '# plain rc\n'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # opencode permissions kit (ddev always runs as opencode)'
    } >"$WORK/hku-heal/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-heal") || _rc=$?
    if [ "$_rc" -eq 0 ] && grep -qxF '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)' "$WORK/hku-heal/.bashrc" &&
        grep -qxF '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit (ddev always runs as opencode)' "$WORK/hku-heal/.bashrc"; then
        pass "legacy rc healed byte-exactly (sed rewrite arms executed + pinned)"
    else
        fail "legacy rc healed byte-exactly (sed rewrite arms executed + pinned; rc=$_rc out=$_out rcfile=$(cat "$WORK/hku-heal/.bashrc" 2>/dev/null))"
    fi
    # Coexisting spellings (#881 WO-1, the update residual): when BOTH the
    # current and the legacy line existed (reachable via the install side's
    # pre-WO-1 re-install shape), the legacy->current rewrite yielded TWO
    # identical current lines and nothing deduped. Exactly one current hook
    # line and zero legacy lines must survive. Production order is
    # legacy-first and adjacent per spelling: the two legacy lines survive
    # from the old install (shell-warn emitted before ddev, 4023b861), and
    # the re-install appends both current lines in one pass (arm order
    # shell-warn -> ddev) — the fixture mirrors those bytes
    # (pr-891 a F9, b G5).
    mkdir -p "$WORK/hku-both"
    {
        printf '# plain rc\n'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # opencode permissions kit (ddev always runs as opencode)'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit (wrapper bypass warning)'
        printf '%s\n' '[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit (ddev always runs as opencode)'
    } >"$WORK/hku-both/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-both") || _rc=$?
    _hkboth_n="$(grep -cF '/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh' "$WORK/hku-both/.bashrc" || true)"
    _hkboth_legacy="$(grep -cF '/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh' "$WORK/hku-both/.bashrc" || true)"
    _hkboth_warn="$(grep -cF '/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh' "$WORK/hku-both/.bashrc" || true)"
    _hkboth_warnleg="$(grep -cF '/opencode-permissions-kit/shell-warn.sh' "$WORK/hku-both/.bashrc" || true)"
    if [ "$_rc" -eq 0 ] && [ "$_hkboth_n" = 1 ] && [ "$_hkboth_legacy" = 0 ] &&
        [ "$_hkboth_warn" = 1 ] && [ "$_hkboth_warnleg" = 0 ]; then
        pass "coexisting spellings: rewrite + dedupe leaves exactly one hook line per hook, ddev + shell-warn (#881 WO-1)"
    else
        fail "coexisting spellings must dedupe to one hook line each (rc=$_rc ddev=$_hkboth_n/leg=$_hkboth_legacy warn=$_hkboth_warn/leg=$_hkboth_warnleg) (#881 WO-1)"
    fi
    # id-probe failure arm (#196 a T2): unresolvable developer → id fails
    # → `|| echo 1` sentinel → NOT the uid-0 loud skip; the healthy home
    # still provisions. Fresh rc file — hku-home above is already hooked,
    # a re-run would take the sed branch and stay silent.
    mkdir -p "$WORK/hku-idfail"
    printf '# plain rc\n' >"$WORK/hku-idfail/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev2 "" "$WORK/hku-idfail") || _rc=$?
    if [ "$_rc" -eq 0 ] && grep -q 'opencode-permissions-kit/sh/ddev-terminal.sh' "$WORK/hku-idfail/.bashrc" &&
        ! printf '%s' "$_out" | grep -q 'uid 0'; then
        pass "id-probe failure: sentinel uid provisions, no false uid-0 skip (executed)"
    else
        fail "id-probe failure: sentinel uid provisions, no false uid-0 skip (rc=$_rc out=$_out)"
    fi
    # (#824 D7) the canonical-user gate, executed on the update side: a
    # hand-edited OPENCODE_USER run installs NO hook line, and a stale
    # line from an earlier canonical install is REMOVED — the update heal
    # would otherwise reinstall the broken wrapper on every run, undoing
    # the install-side gate.
    mkdir -p "$WORK/hku-custom"
    # Plant BOTH spellings (R-a4): the removal arm matches LINE TEXT, not
    # file existence (update_redeploy_library prunes the retired top-level
    # file earlier in the same update run — removing the LEGACY line is
    # rc-text hygiene there, while the current-spelling deletion stays
    # load-bearing; install_deploy_library runs the same prune during
    # install, so both sides converge to inert legacy lines post-run and
    # the guard-true case is the mid-run window only).
    printf '# plain rc\n' >"$WORK/hku-custom/.bashrc"
    printf "[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . \
/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit (ddev always runs as opencode)\n" >>"$WORK/hku-custom/.bashrc"
    printf "[ -f /usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh ] && . \
/usr/local/lib/opencode-permissions-kit/ddev-as-opencode.sh  # opencode permissions kit (ddev always runs as opencode)\n" >>"$WORK/hku-custom/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-custom" customagent) || _rc=$?
    if [ "$_rc" -eq 0 ] &&
        ! grep -q 'opencode-permissions-kit/sh/ddev-terminal.sh' "$WORK/hku-custom/.bashrc" &&
        ! grep -q 'opencode-permissions-kit/ddev-as-opencode.sh' "$WORK/hku-custom/.bashrc" &&
        printf '%s' "$_out" | grep -qF 'stale ddev-terminal hook removed from'; then
        pass "custom OPENCODE_USER: no hook install, stale lines (both spellings) removed (#824 D7)"
    else
        fail "custom OPENCODE_USER: gate refused or stale removal silent (#824 D7, rc=$_rc rcfile=$(cat "$WORK/hku-custom/.bashrc" 2>/dev/null))"
    fi
    # the canonical run still provisions (the gate's then-arm, same block)
    mkdir -p "$WORK/hku-canonical"
    printf '# plain rc\n' >"$WORK/hku-canonical/.bashrc"
    _rc=0
    _out=$(_hk_run hku-dev 1000 "$WORK/hku-canonical" opencode) || _rc=$?
    if [ "$_rc" -eq 0 ] && grep -q 'opencode-permissions-kit/sh/ddev-terminal.sh' "$WORK/hku-canonical/.bashrc"; then
        pass "canonical OPENCODE_USER: hook still installed (gate then-arm, #824 D7)"
    else
        fail "canonical OPENCODE_USER: gate must not refuse the canonical user (#824 D7)"
    fi
else
    fail "shell-startup hook block extractable from update-core.sh (issue #192)"
fi
# DEFAULT_HOME is getent-resolved once, beside the DEFAULT_USER default
# (V14 sibling resolution — every developer-side site below rides it).
# Negative sweep tightened (#196 a T1; braced spelling added by
# #196 b B2; survivor list completed by #196 c C2): every slash form
# of the literal /home/$DEFAULT_USER spelling counts, braced included
# — the old gate was exactly the slash-less
# `[ -d "/home/$DEFAULT_USER" ]`. Allowed survivors: comment lines,
# the getent-failure fallback (`|| var="/home/$DEFAULT_USER"`), and
# the braced self-default fallback
# (`var="${var:-/home/${DEFAULT_USER:-$USER}}"` — sanctioned shape,
# status.sh's openchamber home). Both files since #346 wave 2: the
# developer-side sections moved into sh/update-core.sh and could
# re-introduce the literal there.
_up_bad="$(cat "$UPDATE" "$UPDATE_CORE" | grep -e '/home/\$DEFAULT_USER' -e '/home/\${DEFAULT_USER' 2>/dev/null |
    grep -v '^[[:space:]]*#' |
    grep -v '|| [[:alnum:]_]\{1,\}="/home/\$DEFAULT_USER"$' |
    grep -v '[[:alnum:]_]\{1,\}="\${[[:alnum:]_]\{1,\}:-/home/\${DEFAULT_USER:-\$USER}}"$' || true)"
if grep -q 'DEFAULT_HOME="$(getent passwd "$DEFAULT_USER"' "$UPDATE" &&
    [ -z "$_up_bad" ]; then
    pass "update.sh resolves DEFAULT_HOME via getent, no hardcoded usage site"
else
    fail "update.sh resolves DEFAULT_HOME via getent, no hardcoded usage site (${_up_bad:-no getent})"
fi

# --- DEFAULT_HOME resolution executes (#196 a T2 heritage, #1047 flip) -----------
# The resolution block runs with a stubbed getent: the miss arm MUST
# REFUSE (rc 1, the named cause — the #1047 R posture; the old
# /home/<name> fallback is gone), the hit arm MUST keep the passwd home,
# the conf-emptied DEFAULT_USER arm MUST keep its designed skip
# (DEFAULT_HOME stays empty, no refusal). Value/rc pins — a deleted
# refusal or a broken getent line fails on the VALUE, not just on a
# missing branch.
_dh_block="$(sed -n '/^DEFAULT_HOME=""$/,/^fi$/p' "$UPDATE")"
if [ "$(printf '%s\n' "$_dh_block" | wc -l | tr -d ' ')" -gt 2 ]; then
    pass "DEFAULT_HOME resolution block extractable from update.sh"
    # getent rides a PATH FILE (the stub reads the exported DH_HOME, so
    # one file serves both arms): the block's health gate (#1205)
    # refuses a bare-name command -v result (never a verdict), so the
    # old getent() function stub stopped passing it — a PATH file
    # resolves ABSOLUTE and the gate keeps executing for real.
    mkdir -p "$WORK/dhbin"
    cat >"$WORK/dhbin/getent" <<'EOF'
#!/bin/sh
[ -n "$DH_HOME" ] && printf 'x:x:1000:1000::%s:/bin/sh\n' "$DH_HOME"
EOF
    chmod 755 "$WORK/dhbin/getent"
    _dh_arm() {
        (
            DEFAULT_USER="$1"
            DH_HOME="$2"
            export DEFAULT_USER DH_HOME
            PATH="$WORK/dhbin:$PATH"
            eval "$_dh_block"
            # Sentinel prefix: a command substitution strips trailing
            # newlines, so the conf-emptied arm's empty DEFAULT_HOME
            # would arrive as an EMPTY capture — unassertable. The
            # prefix makes every arm's value visible.
            printf 'DEFAULT_HOME=[%s]\n' "$DEFAULT_HOME"
        )
    }
    _rc=0
    _out=$(_dh_arm hku-dh "" 2>&1) || _rc=$?
    if [ "$_rc" -eq 1 ] &&
        printf '%s' "$_out" | grep -q "cannot resolve the home of 'hku-dh'" &&
        ! printf '%s' "$_out" | grep -q '/home/hku-dh'; then
        pass "DEFAULT_HOME getent miss refuses rc 1 with the named cause, no /home/<name> (#1047)"
    else
        fail "DEFAULT_HOME getent miss refuses (rc=$_rc out=$_out) (#1047)"
    fi
    _rc=0
    _out=$(_dh_arm hku-dh "/relocated/home") || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF 'DEFAULT_HOME=[/relocated/home]'; then
        pass "DEFAULT_HOME getent hit keeps the passwd home (executed)"
    else
        fail "DEFAULT_HOME getent hit keeps the passwd home (rc=$_rc out=$_out)"
    fi
    _rc=0
    _out=$(_dh_arm "" "" 2>&1) || _rc=$?
    if [ "$_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF 'DEFAULT_HOME=[]'; then
        pass "conf-emptied DEFAULT_USER keeps the designed skip: DEFAULT_HOME empty, no refusal (#1047)"
    else
        fail "conf-emptied DEFAULT_USER arm drifted (rc=$_rc out=$_out) (#1047)"
    fi
    # hostile-cwd arm (issue #1205, the #1117 b-M1 idiom): the block
    # evals FROM a hostile scratch cwd whose bin/ carries a plain 755
    # getent with PATH="bin" (a RELATIVE component). The gate must
    # refuse fail-closed BEFORE the by-name `getent passwd` resolves —
    # pre-fix the block ran the resolution FIRST, so the planted binary
    # executed (the marker) and only the error text differed.
    mkdir -p "$WORK/uh-cwd/bin"
    printf '#!/bin/sh\n: >"%s"\n' "$WORK/uh-planted-marker" >"$WORK/uh-cwd/bin/getent"
    chmod 755 "$WORK/uh-cwd/bin/getent"
    _rc=0
    _out=$(cd "$WORK/uh-cwd" && DEFAULT_USER="hku-dh" sh -c '
        # PATH replaces INSIDE the body, never as the driver prefix
        # (tests/AGENTS.md controlled-PATH rule).
        PATH="bin"
        eval "$1"
        printf "DEFAULT_HOME=[%s]\n" "$DEFAULT_HOME"
        exit 0
    ' _ "$_dh_block" 2>&1) || _rc=$?
    if [ "$_rc" -eq 1 ] &&
        printf '%s' "$_out" | grep -q 'getent is required' &&
        [ ! -e "$WORK/uh-planted-marker" ]; then
        pass "hostile-cwd planted getent: the gate refuses before any by-name execution (#1205)"
    else
        fail "hostile-cwd planted getent arm drifted (rc=$_rc out=$_out marker=$([ -e "$WORK/uh-planted-marker" ] && echo present || echo absent)) (#1205)"
    fi
    check_live "update.sh getent gate: only an absolute path feeds the probe (#1205)" \
        "$UPDATE" -qF '/*) [ -x "$_uh_bin" ] && _uh_ok=1 ;;'
else
    fail "DEFAULT_HOME resolution block extractable from update.sh (#1047)"
fi

# id-probe sentinel value (#196 a T2): `|| echo 1` must yield exactly "1"
# for an unresolvable developer — `|| true` (empty uid) keeps every branch
# pin above green while silently re-arming the uid-0 loud skip for ghosts.
_du_line="$(grep '^ *_du_uid=' "$UPDATE_CORE" | head -1)"
if [ -n "$_du_line" ]; then
    _rc=0
    _out=$(
        (
            DEFAULT_USER="hku-duval"
            export DEFAULT_USER
            id() { return 1; }
            eval "$_du_line"
            printf '%s\n' "${_du_uid:-}"
        )
    ) || _rc=$?
    if [ "$_rc" -eq 0 ] && [ "$_out" = "1" ]; then
        pass "update.sh id probe: unresolvable developer resolves to sentinel 1 (executed)"
    else
        fail "update.sh id probe: unresolvable developer resolves to sentinel 1 (rc=$_rc out=$_out)"
    fi
else
    fail "update.sh id probe line extractable from update-core.sh"
fi

# --- git safe.directory audit honesty (#211 a F4) --------------------------------
# A failed `git config --global --add safe.directory '*'` used to print
# nothing while the audit log unconditionally recorded "ensured" — the
# agent's git then failed with 'dubious ownership' long after, with no
# trail pointing at the cause. Extract the real block and drive all
# three arms with stubbed sudo/git (hermetic: the test user's real
# ~/.gitconfig never matters — environment-dependence class 0.0.46a F2).
_f4_block="$(sed -n '/^    # The audit line must match reality/,/^    fi$/p' "$UPDATE_CORE")"
if [ -n "$_f4_block" ]; then
    pass "safe.directory block extractable from update-core.sh (#211 a F4)"
    _f4_run() {
        (
            OPENCODE_USER=ocuser
            F4_MODE="$1"
            sudo() {
                # Answer both git invocations here — a pass-through
                # "$@" would choke on sudo's own flags (-u ocuser -H).
                case " $* " in
                    *" --add "*)
                        [ "$F4_MODE" = fail ] && return 1
                        return 0
                        ;;
                    *" --get-all "*)
                        [ "$F4_MODE" = alreadysel ] && {
                            echo '*'
                            return 0
                        }
                        return 0
                        ;;
                esac
                return 0
            }
            ui_success() { echo "success: $*"; }
            ui_warn() { echo "warn: $*"; }
            log() { echo "log: $*"; }
            eval "$_f4_block"
        ) 2>&1
    }
    _out=$(_f4_run fail) || true
    if printf '%s' "$_out" | grep -q "warn: could not set git safe.directory" &&
        printf '%s' "$_out" | grep -q 'log: git safe.directory NOT ensured' &&
        ! printf '%s' "$_out" | grep -q 'success:'; then
        pass "failed --add: warn + NOT-ensured log, no success line (#211 a F4)"
    else
        fail "failed --add: warn + NOT-ensured log, no success line (out=$_out)"
    fi
    _out=$(_f4_run ok) || true
    if printf '%s' "$_out" | grep -q 'success: git safe.directory' &&
        printf '%s' "$_out" | grep -q 'log: git safe.directory ensured for ocuser' &&
        ! printf '%s' "$_out" | grep -q 'NOT ensured'; then
        pass "successful --add: success line + ensured log (#211 a F4)"
    else
        fail "successful --add: success line + ensured log (out=$_out)"
    fi
    _out=$(_f4_run alreadysel) || true
    if printf '%s' "$_out" | grep -q 'log: git safe.directory ensured for ocuser (already set)' &&
        ! printf '%s' "$_out" | grep -q 'success:'; then
        pass "already set: audit notes it, no redundant add (#211 a F4)"
    else
        fail "already set: audit notes it, no redundant add (out=$_out)"
    fi
else
    fail "safe.directory block extractable from update-core.sh (#211 a F4)"
fi
# The install.sh twin carries the same honest arms (sweep pin; the
# safe.directory arms live in install-core.sh since #346 wave 3).
if grep -q 'git safe.directory NOT ensured' "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"; then
    pass "install.sh twin logs NOT-ensured on failure too (#211 a F4 sweep)"
else
    fail "install.sh twin logs NOT-ensured on failure too (#211 a F4 sweep)"
fi

# --- first-wins lib lookups (#211 a F5) --------------------------------------------
# update.sh sourced the checkout copy AND the deployed LIBDIR copy of
# wsl-browser-bridge.sh / ddev-handover.sh back-to-back — LIBDIR last,
# its definitions silently won, inverting the documented "prefer the
# checkout copy". Extract both real loops and drive them with fixture
# libs whose markers name their origin: checkout must win when present,
# LIBDIR is the fallback only.
F5=$(mktemp -d)
mkdir -p "$F5/froot/opencode-permissions-kit-lib/sh" "$F5/ldir/sh"
printf 'wbb_marker() { echo CHECKOUT; }\n' >"$F5/froot/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
printf 'wbb_marker() { echo LIBDIR; }\n' >"$F5/ldir/sh/wsl-browser-bridge.sh"
printf 'dh_marker() { echo CHECKOUT; }\n' >"$F5/froot/opencode-permissions-kit-lib/sh/ddev-handover.sh"
printf 'dh_marker() { echo LIBDIR; }\n' >"$F5/ldir/sh/ddev-handover.sh"
_f5_loop_wbb="$(sed -n '/#211 a F5, wsl-browser-bridge site/,/^    done$/p' "$UPDATE_CORE")"
_f5_loop_dh="$(sed -n '/#211 a F5, ddev-handover site/,/^        done$/p' "$UPDATE_CORE")"
if [ -n "$_f5_loop_wbb" ] && [ -n "$_f5_loop_dh" ]; then
    pass "both first-wins loops extractable from update-core.sh (#211 a F5)"
    _f5_eval() {
        (
            FILES_ROOT="$F5/froot"
            LIBDIR="$F5/ldir"
            eval "$1"
            "$2"
        )
    }
    if [ "$(_f5_eval "$_f5_loop_wbb" wbb_marker)" = CHECKOUT ]; then
        pass "checkout copy wins over LIBDIR (wsl-browser-bridge) (#211 a F5)"
    else
        fail "checkout copy wins over LIBDIR (wsl-browser-bridge) (#211 a F5)"
    fi
    if [ "$(_f5_eval "$_f5_loop_dh" dh_marker)" = CHECKOUT ]; then
        pass "checkout copy wins over LIBDIR (ddev-handover) (#211 a F5)"
    else
        fail "checkout copy wins over LIBDIR (ddev-handover) (#211 a F5)"
    fi
    rm -rf "${F5:?}/froot"
    if [ "$(_f5_eval "$_f5_loop_wbb" wbb_marker)" = LIBDIR ]; then
        pass "LIBDIR fallback when checkout copy absent (bridge) (#211 a F5)"
    else
        fail "LIBDIR fallback when checkout copy absent (bridge) (#211 a F5)"
    fi
    if [ "$(_f5_eval "$_f5_loop_dh" dh_marker)" = LIBDIR ]; then
        pass "LIBDIR fallback when checkout copy absent (handover) (#211 a F5)"
    else
        fail "LIBDIR fallback when checkout copy absent (handover) (#211 a F5)"
    fi
else
    fail "both first-wins loops extractable from update-core.sh (#211 a F5)"
fi
rm -rf "$F5"

# --- #1172 U4: update.sh's sourced-lib resolvers join -r ---------------------
# A found-but-unreadable (mode-000, interrupted-deploy) candidate used to
# pass the -f-only candidate gates, get selected, and kill dash raw at
# the source (rc 2, the special-builtin fatality) before any named
# refusal — the input class #946 closed in the sibling entries. The
# nine candidate loops carry the join as a count pin; the UPDATE_CORE
# resolver additionally names the found-but-unreadable cause (the
# status.sh two-message shape) and is pinned behaviorally over the
# shipped block (extraction drive, the #211 a F5 shape).
if [ "$(live_src "$UPDATE" | grep -c '\[ -r "' || true)" -eq 11 ]; then
    pass "readability joins: all 11 update.sh resolver gates present (#1172 U4, #946 class)"
else
    fail "readability joins: update.sh gate count drifted (want 11) (#1172 U4, #946 class)"
fi
# LINE counting is the explicit per-pin decision, with the same disclosed
# composition caveat the sibling #946 pin in test-status-core.sh carries:
# a rogue `[ -r "` glued onto an already-counting line (or one clause of
# a future two-joins-on-one-line edit) keeps this count green. The
# behavioral backstops below narrow that window: leg B reds on
# resolver-join deletion, leg A on the elif arm's row/exit.
_uc_core="$(sed -n '/^UPDATE_CORE="\$SCRIPT_DIR/,/^fi$/p' "$UPDATE")"
if [ -n "$_uc_core" ]; then
    pass "#1172 U4: the UPDATE_CORE resolver block extractable (drive substrate)"
else
    fail "#1172 U4: the UPDATE_CORE resolver block not extractable (anchor drift?)"
fi
if [ "$(id -u)" -eq 0 ]; then
    echo "  SKIP  #1172 U4 mode-000 legs (uid 0 reads through 000; needs non-root)"
else
    UCR="$(mktemp -d)"
    # Layout mirrors the block's resolution shape: the checkout candidate
    # sits at $SCRIPT_DIR/../sh/ (SCRIPT_DIR = the management dir), the
    # deployed candidate at $LIBDIR/sh/ — a mode-000 checkout copy must
    # be REACHABLE at the checkout path or the resolver join under test
    # never fires (probed: the management-dir placement left the
    # candidate absent and the legs vacuous).
    mkdir -p "$UCR/management" "$UCR/sh" "$UCR/ldir/sh" "$UCR/bin"
    # Controlled PATH (tests/AGENTS.md): the extracted block renders
    # through printf (builtin) and tr (the else arm) — the closed stub
    # carries the interpreter itself (tests/AGENTS.md, the closed-stub
    # rule).
    for _t in sh tr; do
        command -v "$_t" >/dev/null 2>&1 && ln -s "$(command -v "$_t")" "$UCR/bin/$_t"
    done
    printf '#!/bin/sh\necho dead\n' >"$UCR/sh/update-core.sh"
    cp "$UCR/sh/update-core.sh" "$UCR/ldir/sh/update-core.sh"
    chmod 000 "$UCR/sh/update-core.sh" "$UCR/ldir/sh/update-core.sh"
    _ucr_rc=0
    _ucr_out="$(PATH="$UCR/bin" sh -c '
        SCRIPT_DIR="$1"
        LIBDIR="$2"
        eval "$3"
        echo "NO-REFUSAL"
    ' _ "$UCR/management" "$UCR/ldir" "$_uc_core" 2>&1)" || _ucr_rc=$?
    if [ "$_ucr_rc" -eq 1 ] &&
        printf '%s' "$_ucr_out" | grep -qF 'exists but is not readable for this user' &&
        ! printf '%s' "$_ucr_out" | grep -qF 'NO-REFUSAL'; then
        pass "#1172 U4: a mode-000 core takes the named refusal row (rc 1, no raw dash death)"
    else
        fail "#1172 U4: mode-000 core must refuse named (rc=$_ucr_rc out=$_ucr_out)"
    fi
    # The join's mechanism: the readable LIBDIR copy wins when the
    # checkout candidate is mode-000 (the fallback, not a refusal).
    chmod 644 "$UCR/ldir/sh/update-core.sh"
    printf 'uc_join_marker() { echo LIBDIR; }\n' >"$UCR/ldir/sh/update-core.sh"
    # Rc capture on the assignment (the #1129 class): a sabotaged
    # resolver makes the drive exit 1 — a bare assignment would abort
    # the set -e suite before this leg's FAIL row renders.
    _ucr_join_rc=0
    _ucr_join="$(PATH="$UCR/bin" sh -c '
        SCRIPT_DIR="$1"
        LIBDIR="$2"
        eval "$3"
        uc_join_marker 2>/dev/null || echo MISSING
    ' _ "$UCR/management" "$UCR/ldir" "$_uc_core" 2>&1)" || _ucr_join_rc=$?
    if [ "$_ucr_join" = "LIBDIR" ]; then
        pass "#1172 U4: the resolver falls through a mode-000 checkout copy to the readable LIBDIR copy"
    else
        fail "#1172 U4: mode-000 checkout copy must fall to the readable LIBDIR copy (got: $_ucr_join)"
    fi
    rm -rf "${UCR:?}"
fi
# W2: the refusal row's operand renders through the A4 strip twin (the
# _lib_disp shape the else arm carries; #1226 a W2). The leg A assertion
# above pins the message fragment; this pins the strip construct.
check_live "update-core refusal row strips its operand (A4 twin, #1226 a W2)" \
    "$UPDATE" -Fq '_uc_disp="$(printf'

# --- umask skip is loud like its sudoers twin (#211 a F6) ---------------------------
# A missing $FILES_ROOT/etc/umask.sh used to skip the umask re-deploy
# with zero output while the sudoers twin above logs its identical
# conservative skip (0.0.41f S2: "the skip must not be silent").
# Extract the real block and drive both arms.
_f6_block="$(sed -n '/^    if \[ -f "\$FILES_ROOT\/etc\/umask.sh" \]; then$/,/^    fi$/p' "$UPDATE_CORE")"
if [ -n "$_f6_block" ]; then
    pass "umask block extractable from update-core.sh (#211 a F6)"
    _f6_run() {
        # $1 = FILES_ROOT (missing or present umask.sh)
        (
            FILES_ROOT="$1"
            copy_file_atomic() { return 0; }
            sudo() { return 0; }
            die() {
                echo "die: $*"
                exit 1
            }
            ui_success() { echo "success: $*"; }
            ui_detail() { echo "detail: $*"; }
            log() { echo "log: $*"; }
            eval "$_f6_block"
        ) 2>&1
    }
    F6=$(mktemp -d)
    _out=$(_f6_run "$F6/missing-root") || true
    # pr-00263 a F7: log() alone degrades to the no-op stub when log.sh
    # is missing from both roots — the skip needs the terminal line too.
    if printf '%s' "$_out" | grep -q 'log: umask profile re-deploy skipped' &&
        printf '%s' "$_out" | grep -q 'detail: umask profile re-deploy skipped'; then
        pass "missing umask.sh: skip is terminal-loud, not log-only (pr-00263 a F7 over #211 a F6)"
    else
        fail "missing umask.sh: skip is logged, not silent (out=$_out)"
    fi
    mkdir -p "$F6/root/etc"
    printf 'umask 027\n' >"$F6/root/etc/umask.sh"
    _out=$(_f6_run "$F6/root") || true
    if printf '%s' "$_out" | grep -q 'log: umask profile re-deployed' &&
        ! printf '%s' "$_out" | grep -q 'skipped'; then
        pass "present umask.sh: deploy path unchanged (#211 a F6)"
    else
        fail "present umask.sh: deploy path unchanged (out=$_out)"
    fi
    # #681 site 1 (absence over an extracted span stays raw by design —
    # a commented-out forbidden line SHOULD keep counting): the update
    # path no longer rms the legacy pre-0.0.10 umask name.
    if printf '%s' "$_f6_block" | grep -qF 'opencode-umask.sh'; then
        fail "umask re-deploy still names the legacy umask path (#681 site 1)"
    else
        pass "umask re-deploy no longer touches the legacy name (#681 site 1)"
    fi
    rm -rf "$F6"
else
    fail "umask block extractable from update-core.sh (#211 a F6)"
fi
# Static sweep leg (#681 site 1): the update lib names the legacy path
# nowhere at all.
check_absent "update-core no longer names the legacy umask path (#681 site 1)" \
    "$UPDATE_CORE" -qF 'opencode-umask.sh'

# --- xdg_open_real_exists fail-safe stub (#211 a F7) --------------------------------
# Without the stub, a missing wsl-browser-bridge.sh made both call
# sites see rc 127: `if xdg_open_real_exists` kept the shim, and
# `! xdg_open_real_exists` INSTALLED it — both the shadowing direction
# (0.0.42d S1's never-shadow probe silently gone). The stub answers
# rc 0 = "assume a real one might exist". Pin: the stub is extracted
# from the real update.sh and executed — rc must be 0 (deleting the
# stub yields 127 and the pin goes red).
# Guarded extraction (#260, the #244 f W1 class; #280 a S1): grep -m1
# exits 1 on zero matches exactly like grep -c — under set -e the bare
# assignment aborted before the [ -n ] FAIL below could record.
_f7_stub="$(grep -m1 '^ *command -v xdg_open_real_exists' "$UPDATE_CORE" || true)"
if [ -n "$_f7_stub" ]; then
    pass "xdg_open_real_exists stub extractable from update-core.sh (#211 a F7)"
    _f7_rc=0
    _f7_out=$(
        eval "$_f7_stub" >/dev/null 2>&1
        xdg_open_real_exists
    ) || _f7_rc=$?
    if [ "$_f7_rc" -eq 0 ]; then
        pass "stub answers rc 0 — never-shadow direction when probe missing (#211 a F7)"
    else
        fail "stub answers rc 0 (got rc $_f7_rc) (#211 a F7)"
    fi
else
    fail "xdg_open_real_exists stub extractable from update-core.sh (#211 a F7)"
fi

# --- xdg shim removal arm requires the sourced-lib marker (#681 site 2) ------------
# The never-shadow stub answers rc 0 whenever the real probe is
# unavailable — identical to a CONFIRMED real xdg-open. A bare
# `if xdg_open_real_exists` removal arm therefore deleted a deployed
# kit shim on the stub's maybe (shim churn for a 1.x binary that still
# needs it, #681 site 2). The arm must additionally require the
# _upd_bb_sourced marker, set ONLY when update_redeploy_wsl_bridge
# sourced a real wsl-browser-bridge.sh. Pin: the real arm bytes are
# extracted and driven through both rc-0 states — marker set (removes),
# stub standing (keeps); rc alone cannot discriminate them.
_xds_arm="$(sed -n '/^        if \[ "\${_upd_bb_sourced:-0}" = 1 \] && xdg_open_real_exists; then$/,/^        fi$/p' "$UPDATE_CORE")"
if [ -n "$_xds_arm" ]; then
    pass "xdg removal arm extractable from update-core.sh (#681 site 2)"
    _xds_run() { # $1 = _upd_bb_sourced ("1"|"")
        (
            _upd_bb_sourced="$1"
            # Both states answer rc 0 — the marker is the only
            # discriminator (the stub verbatim, #211 a F7).
            xdg_open_real_exists() { return 0; }
            sudo() {
                printf 'sudo %s\n' "$*" >>"${XDS_LOG:?}"
                return 0
            }
            ui_detail() { echo "detail: $*"; }
            log() { echo "log: $*"; }
            eval "$_xds_arm"
        ) 2>&1
    }
    XDS_LOG="$(mktemp)"
    _xds_out=$(_xds_run 1) || true
    if printf '%s' "$_xds_out" | grep -q 'detail: xdg-open fallback removed' &&
        grep -qF 'sudo rm -f /usr/local/bin/xdg-open' "$XDS_LOG"; then
        pass "confirmed probe (marker+rc0) removes the kit shim (#681 site 2)"
    else
        fail "confirmed-probe arm (out=$_xds_out) (#681 site 2)"
    fi
    : >"$XDS_LOG"
    _xds_out=$(_xds_run "") || true
    if printf '%s' "$_xds_out" | grep -q 'detail: xdg-open fallback active' &&
        ! grep -qF 'sudo rm -f /usr/local/bin/xdg-open' "$XDS_LOG"; then
        pass "stub-only rc0 (no marker) KEEPS the kit shim — no churn (#681 site 2)"
    else
        fail "stub-only arm kept nothing (out=$_xds_out) (#681 site 2)"
    fi
    rm -f "${XDS_LOG:?}"
else
    fail "xdg removal arm extractable from update-core.sh (#681 site 2)"
fi
# --- marker set-site pins (#746 round a C3/B1/B2) ----------------------------------
# C3 hardened: presence alone cannot catch the assignment being hoisted
# outside its guard. Pins: exactly TWO assignment sites (the wipe at
# function entry + the guarded set), and the set line sits BEFORE the
# stub arms (line order over comment-stripped source) — hoisting or
# duplicating it elsewhere reds one of the two.
_sd_set_ln="$(live_src "$UPDATE_CORE" | grep -n '_upd_bb_sourced=1' | cut -d: -f1)"
_sd_stub_ln="$(live_src "$UPDATE_CORE" | grep -nF 'xdg_open_real_exists() { return 0; }' | cut -d: -f1)"
_sd_wipe_ln="$(live_src "$UPDATE_CORE" | grep -n '_upd_bb_sourced=0' | cut -d: -f1)"
if [ "$(live_src "$UPDATE_CORE" | grep -c '_upd_bb_sourced=[01]')" -eq 2 ] &&
    [ -n "$_sd_set_ln" ] && [ -n "$_sd_stub_ln" ] && [ -n "$_sd_wipe_ln" ] &&
    [ "$_sd_wipe_ln" -lt "$_sd_set_ln" ] &&
    [ "$_sd_set_ln" -lt "$_sd_stub_ln" ]; then
    pass "marker: wipe + guarded set before the stub, exactly 2 sites (#746 a C3/B1)"
else
    fail "marker set-site shape (wipe=$_sd_wipe_ln set=$_sd_set_ln stub=$_sd_stub_ln) (#746 a C3/B1)"
fi
# Behavioral B1/B2: the real function, driven through the states that
# matter — a sourced probe-defining bridge sets the marker, a sourced
# PRE-PROBE bridge does NOT (B1), an inherited exported value is wiped
# (B2), no candidates leaves it 0.
_brb_fn="$(sed -n '/^update_redeploy_wsl_bridge() {/,/^}/p' "$UPDATE_CORE")"
if [ -n "$_brb_fn" ]; then
    pass "bridge function extractable from update-core.sh (#746 a B1/B2)"
    BRB="$(mktemp -d)"
    mkdir -p "$BRB/root/opencode-permissions-kit-lib/sh" "$BRB/lib/sh"
    printf '#!/bin/sh\nbridge_helper() { :; }\n' \
        >"$BRB/root/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
    _brb_run() { # $1 = FILES_ROOT, $2 = LIBDIR; env may carry _upd_bb_sourced
        (
            FILES_ROOT="$1"
            LIBDIR="$2"
            sudo() { return 0; }
            ui_success() { :; }
            ui_detail() { :; }
            ui_warn() { :; }
            grep() { command grep "$@"; }
            eval "$_brb_fn"
            update_redeploy_wsl_bridge
            printf '%s' "${_upd_bb_sourced:-unset}"
        )
    }
    # Probe-defining vintage: the sourced lib defines the probe.
    printf '#!/bin/sh\nxdg_open_real_exists() { return 1; }\n' \
        >"$BRB/root/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
    _brb_out=$(_brb_run "$BRB/root" "$BRB/lib") || true
    if [ "$_brb_out" = 1 ]; then
        pass "bridge: probe-defining sourced lib sets the marker (#746 a B1)"
    else
        fail "bridge: probe-defining lib did not set marker (got $_brb_out) (#746 a B1)"
    fi
    # B2: inherited exported 1 must be wiped when nothing is sourced.
    rm -rf "${BRB:?}/root"
    _brb_out=$(_upd_bb_sourced=1 _brb_run "$BRB/missing-root" "$BRB/lib") || true
    if [ "$_brb_out" = 0 ]; then
        pass "bridge: inherited exported marker wiped to 0 (#746 a B2)"
    else
        fail "bridge: inherited marker survived (got $_brb_out) (#746 a B2)"
    fi
    # B1: a sourced pre-probe-vintage bridge (helper only, no probe
    # definition) must NOT set the marker.
    mkdir -p "$BRB/root/opencode-permissions-kit-lib/sh"
    printf '#!/bin/sh\nbridge_helper() { :; }\n' \
        >"$BRB/root/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
    _brb_out=$(_brb_run "$BRB/root" "$BRB/lib") || true
    if [ "$_brb_out" = 0 ]; then
        pass "bridge: pre-probe-vintage sourced lib leaves marker 0 (#746 a B1)"
    else
        fail "bridge: pre-probe lib set marker anyway (got $_brb_out) (#746 a B1)"
    fi
    # D1: a persisted stub from an EARLIER invocation must not flip the
    # marker in a later one — second call with no candidates must stay
    # at 0 even though the first armed the rc-0 stub (probed red
    # pre-fix: the stub survived `command -v` and set marker=1).
    rm -rf "${BRB:?}/root"
    _brb_out=$(
        FILES_ROOT="$BRB/missing-root" LIBDIR="$BRB/lib" sh -c '
            sudo() { return 0; }
            ui_success() { :; }
            ui_detail() { :; }
            ui_warn() { :; }
            grep() { command grep "$@"; }
            eval "$1"
            update_redeploy_wsl_bridge
            update_redeploy_wsl_bridge
            printf "%s" "${_upd_bb_sourced:-unset}"
        ' _ "$_brb_fn"
    ) || true
    if [ "$_brb_out" = 0 ]; then
        pass "bridge: double invocation with persisted stub keeps marker 0 (#746 b D1)"
    else
        fail "bridge: double invocation flipped marker (got $_brb_out) (#746 b D1)"
    fi
    rm -rf "${BRB:?}"
else
    fail "bridge function extractable from update-core.sh (#746 a B1/B2)"
fi

# --- openchamber policy pin: atomic stage+mv (#211 a F17) --------------------------
# Both write sites (update.sh re-apply + opk openchamber-secure) used
# truncate-in-place writes — a kill mid-write left a truncated/empty
# policy.json and a silently inactive pin (the 0.0.44a V10 atomic-write
# wave's unswept siblings). Mechanism pins: recording stubs prove the
# content lands on a pid-suffixed temp and the live file flips via mv
# only; no write may target the final path directly.
_f17_block="$(sed -n '/_ocp_tmp="\/etc\/openchamber\/policy.json.opk-new.\$\$"/,/rc openchamber policy staging FAILED/p' "$UPDATE_CORE")"
# (#902 sweep re-anchor: the staging chain grew an observed if/else — the
# tee sits inside the if — so the content cut lands INSIDE the outer if
# and the fragment owes one closing fi, appended explicitly below. A
# future reshaping that changes the open-if count at the cut fails the
# eval loud, not silent.)
_f17_block="$_f17_block
fi"
if [ -n "$_f17_block" ]; then
    pass "openchamber stage+mv block extractable (#211 a F17)"
    _out=$(sh -c '
        _tmp_track() { echo "TRACK $1" >&2; }
        ui_success() { :; }
        ui_warn() { :; }
        log() { :; }
        sudo() {
            case "$1" in
                mkdir|chown|chmod) return 0 ;;
                tee) shift; printf "TEE %s\n" "$1" >&2 ;;
                mv)  shift; case "$1" in -*) shift ;; esac
                     printf "MV %s -> %s\n" "$1" "$2" ;;
            esac
        }
        eval "$1"
    ' sh "$_f17_block" 2>&1) || true
    if printf '%s' "$_out" | grep -q 'TEE /etc/openchamber/policy.json.opk-new\.' &&
        printf '%s' "$_out" | grep -q 'MV /etc/openchamber/policy.json.opk-new\.[0-9]* -> /etc/openchamber/policy.json' &&
        printf '%s' "$_out" | grep -q 'TRACK /etc/openchamber/policy.json.opk-new\.' &&
        ! printf '%s' "$_out" | grep -q 'TEE /etc/openchamber/policy.json$'; then
        pass "update.sh: content staged on temp, live file flips via mv (#211 a F17)"
    else
        fail "update.sh: staged write + mv (out=$_out)"
    fi
    if printf '%s' "$_out" | grep -q 'TRACK /etc/openchamber/policy.json.opk-new\.'; then
        pass "update.sh: staged temp registered with the cleanup trap (#211 b W8)"
    else
        fail "update.sh: staged temp registered with the cleanup trap (out=$_out) (#211 b W8)"
    fi
    # Order (#211 c W3): registration must precede staging — an abort
    # DURING the tee (temp created, write fails) strands the temp unless
    # the trap already knows it. The stub recording is chronological,
    # so the TRACK line must carry the smaller line number.
    _f17_trk=$(printf '%s\n' "$_out" | grep -n 'TRACK /etc/openchamber/policy.json.opk-new\.' | cut -d: -f1)
    _f17_tee=$(printf '%s\n' "$_out" | grep -n 'TEE /etc/openchamber/policy.json.opk-new\.' | cut -d: -f1)
    if [ -n "$_f17_trk" ] && [ -n "$_f17_tee" ] && [ "$_f17_trk" -lt "$_f17_tee" ]; then
        pass "update.sh: temp registered BEFORE staging (#211 c W3)"
    else
        fail "update.sh: temp registered before staging (trk=${_f17_trk:-none} tee=${_f17_tee:-none}) (#211 c W3)"
    fi
else
    fail "openchamber stage+mv block extractable (#211 a F17)"
fi
_f17_opk_block="$(sed -n '/#211 a F17, the 0.0.44a V10 sibling gap/,/^    fi$/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/openchamber-core.sh")"
# (Re-targeted from bin/opk by the #415 wave-1 extraction: the arm's
# body moved to the lib and dedented 4 — the end anchor's `fi` now
# sits at 4 spaces, matching the moved comment inside the block.)
# Hermetic: rewrite /etc/openchamber to scratch so the redirect can
# actually write (the mechanism — temp + mv to the final name — is
# what the pin asserts). The rewrite is verified, not trusted (#497 c
# M1): every absolute-path token in the rewritten block must be
# scratch-prefixed — the policy content's /usr/local/bin/opencode is
# data and the /mv in the ui_error text is prose, neither is an
# operand — and no /etc/openchamber literal may survive (the scratch
# value itself is masked before the literal grep). The /mv allow is
# exact-token-bound under the boundary match, by fail-loud intent
# (#497 f R3, the in-tree P7 record): a wording change to that
# ui_error text yielding a different /-token is a DELIBERATE
# sandbox-fail red — extend the allowlist consciously, never re-read
# it as a boundary-match regression.
F17=$(mktemp -d)
mkdir -p "$F17/oc"
_f17_opk_block="$(printf '%s\n' "$_f17_opk_block" | sed "s|/etc/openchamber|$F17/oc|g")"
_f17_opk_leak="$(abs_path_leaks "$_f17_opk_block" "$F17" '/usr/local/bin/opencode' '/mv')"
_f17_opk_lit="$(printf '%s\n' "$_f17_opk_block" | sed "s|$F17|@SCRATCH@|g" |
    sed 's/^[[:space:]]*//; /^#/d' |
    tr -d "\"'" | grep -F '/etc/openchamber' | head -n 1)"
if [ -n "$_f17_opk_block" ] && [ -z "$_f17_opk_leak" ] && [ -z "$_f17_opk_lit" ]; then
    _out=$(sh -c 'mv() { case "$1" in -*) shift ;; esac; printf "MV %s -> %s\n" "$1" "$2"; }; ui_error() { echo "UIERR" >&2; }; eval "$1"' \
        sh "$_f17_opk_block" 2>&1) || true
    if printf '%s' "$_out" | grep -q "MV $F17/oc/policy.json.opk-new\.[0-9]* -> $F17/oc/policy.json"; then
        pass "opk twin: same stage+mv shape (#211 a F17 sweep)"
    else
        fail "opk twin: same stage+mv shape (out=$_out)"
    fi
    # The happy-path drive's mv is a stub — its temp stays on disk.
    # Clean it so the failure-arm residue count below sees only its own
    # drive's file. (:? guard per the sandbox empty-var rule — the sandbox policy caught
    # the first spelling.)
    rm -f "${F17:?}/oc"/policy.json.opk-new.* 2>/dev/null || true
    # Failure arm (#211 b W8): chmod failing must clean the staged temp
    # and die loud — no stranded root-owned residue. rm runs REAL (the
    # temp really exists on disk — the printf above wrote it), so the
    # residue assert discriminates the actual deletion.
    _f17_rc=0
    _out=$(sh -c 'chmod() { return 1; }; mv() { return 0; }; ui_error() { echo "UIERR" >&2; }; eval "$1"' \
        sh "$_f17_opk_block" 2>&1) || _f17_rc=$?
    _f17_residue=$(find "$F17/oc" -name 'policy.json.opk-new.*' 2>/dev/null | wc -l)
    if [ "$_f17_rc" -eq 1 ] && [ "$_f17_residue" -eq 0 ] &&
        printf '%s' "$_out" | grep -q 'UIERR'; then
        pass "opk twin: chmod failure cleans the temp, dies loud (#211 b W8)"
    else
        fail "opk twin: chmod failure cleanup (rc=$_f17_rc residue=$_f17_residue out=$_out) (#211 b W8)"
    fi
    # Staging-write gate (#211 c W7): opk has no set -e, so a partial
    # write (printf fails mid-file) must die loud itself — chown's
    # `|| true` and a succeeding chmod+mv would otherwise install the
    # truncated temp as the live pin.
    _f17_rc=0
    _out=$(sh -c 'printf() { return 1; }; chmod() { return 0; }; mv() { return 0; }; ui_error() { echo "UIERR" >&2; }; eval "$1"' \
        sh "$_f17_opk_block" 2>&1) || _f17_rc=$?
    _f17_residue=$(find "$F17/oc" -name 'policy.json.opk-new.*' 2>/dev/null | wc -l)
    if [ "$_f17_rc" -eq 1 ] && [ "$_f17_residue" -eq 0 ] &&
        printf '%s' "$_out" | grep -q 'UIERR'; then
        pass "opk twin: staging write failure dies loud, no flip (#211 c W7)"
    else
        fail "opk twin: staging write gate (rc=$_f17_rc residue=$_f17_residue out=$_out) (#211 c W7)"
    fi
else
    if [ -z "$_f17_opk_block" ]; then
        fail "opk openchamber block extractable (#211 a F17)"
    else
        fail "opk twin block sandbox (lit:$_f17_opk_lit leak:$_f17_opk_leak) (#211 a F17, #497 c M1, #497 d N5)"
    fi
fi
rm -rf "${F17:?}"

# --- pr-00263 a F2(b): OPENCODE_USER shape gate in update.sh (#243 e X1 mirror) --
# Extract and drive REAL (the uninstall-suite idiom): valid custom name
# and canonical literal pass through silently; the trailing-slash
# spelling that feeds the sudo -u hop and the ddev-handover argv falls
# back loudly; a newline-bearing value cannot forge a second transcript
# line (sanitized WARN — the a F9 class: one line, sanitized form).
_f2bW="$(mktemp -d)"
_f2bG="$(sed -n '/^case "$OPENCODE_USER" in$/,/^esac$/p' "$UPDATE")"
if [ -n "$_f2bG" ] && printf '%s' "$_f2bG" | grep -q 'falling back'; then
    pass "update.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
else
    fail "update.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
fi
_f2b_new=$(
    OPENCODE_USER=untest-agent
    eval "$_f2bG" 2>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_canon=$(
    OPENCODE_USER=opencode
    eval "$_f2bG" 2>>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_bad=$(
    OPENCODE_USER="untest-agent/"
    eval "$_f2bG" 2>"$_f2bW/bad.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_nl=$(
    OPENCODE_USER="$(printf 'oco\nd')"
    eval "$_f2bG" 2>"$_f2bW/nl.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_f2b_new" = "untest-agent" ] && [ "$_f2b_canon" = "opencode" ] &&
    [ ! -s "$_f2bW/ok.log" ] && [ "$_f2b_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_USER value in install.conf' "$_f2bW/bad.log" &&
    [ "$_f2b_nl" = "opencode" ] &&
    [ "$(grep -c . "$_f2bW/nl.log")" = 1 ] &&
    grep -q 'oco?d' "$_f2bW/nl.log"; then
    pass "update.sh gate arms: passthrough silent, fallback loud, newline sanitized (pr-00263 a F2b)"
else
    fail "update.sh gate arms (pr-00263 a F2b)"
fi

# --- #896 (S3 sibling): the DEFAULT_USER twin gate in update.sh (the
# sourced-pipeline sweep find — the un_developer_user_gate contract).
# Extract and drive REAL (the same idiom): a flag-shaped value EMPTIES
# with the sanitized WARN (no canonical developer literal — the
# developer-home getent and the update-core consumers take their
# designed empty arms); a valid custom name and the empty value fall
# through untouched.
_du966G="$(sed -n '/^case "$DEFAULT_USER" in$/,/^esac$/p' "$UPDATE")"
if [ -n "$_du966G" ] && printf '%s' "$_du966G" | grep -q 'developer-addressed steps'; then
    pass "update.sh DEFAULT_USER shape gate extractable (#896 S3 sibling)"
else
    fail "update.sh DEFAULT_USER shape gate extractable (#896 S3 sibling)"
fi
_du966_flag=$(
    DEFAULT_USER="-n"
    eval "$_du966G" 2>"$_f2bW/du966-flag.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_ok=$(
    DEFAULT_USER="untest-agent"
    eval "$_du966G" 2>"$_f2bW/du966-ok.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_empty=$(
    DEFAULT_USER=""
    eval "$_du966G" 2>"$_f2bW/du966-empty.log"
    printf '%s' "$DEFAULT_USER"
)
if [ "$_du966_flag" = "" ] &&
    grep -q 'WARN: invalid DEFAULT_USER value in install.conf' "$_f2bW/du966-flag.log" &&
    grep -qF "('-n')" "$_f2bW/du966-flag.log" &&
    [ "$_du966_ok" = "untest-agent" ] && [ ! -s "$_f2bW/du966-ok.log" ] &&
    [ "$_du966_empty" = "" ] && [ ! -s "$_f2bW/du966-empty.log" ]; then
    pass "update.sh DEFAULT_USER gate arms: flag empties loud, valid and empty passthrough silent (#896 S3 sibling)"
else
    fail "update.sh DEFAULT_USER gate arms (#896 S3 sibling; flag=$_du966_flag ok=$_du966_ok empty=$_du966_empty)"
fi

# --- #881 WO-4: canonical-identity notice in the update pre-flight ----------------
# Extract and drive REAL (the _f2bG idiom above): a conf user or group
# other than 'opencode' renders its warn row plus the remediation rows;
# canonical values render nothing; a newline-bearing value cannot forge
# a second transcript line (the rows are sanitized -- the pr-00263 a F9
# class; OPENCODE_GROUP reaches update.sh without a shape gate of its
# own). The row assertions key on the ROW PREFIX: the remediation
# detail names both keys, so a bare 'OPENCODE_GROUP=' phrase would match
# the detail and never discriminate the group arm. The seat pin holds
# the block after the user shape gate (whose fallback the user row
# relies on) and before the confirmation prompt it refers to.
_f881G="$(sed -n '/^if \[ "\$OPENCODE_USER" != "opencode" \] ||/,/^fi$/p' "$UPDATE")"
if [ -n "$_f881G" ] && printf '%s' "$_f881G" | grep -q 'OPENCODE_USER=' &&
    printf '%s' "$_f881G" | grep -q 'OPENCODE_GROUP=' && printf '%s' "$_f881G" | grep -q 'ui_detail'; then
    pass "update.sh canonical-identity notice extractable (#881 WO-4)"
else
    fail "update.sh canonical-identity notice extractable (#881 WO-4)"
fi
_f881_run() {
    (
        INSTALL_CONF="$WORK/ic.conf"
        OPENCODE_USER="$1"
        case "$2" in
            unset) unset OPENCODE_GROUP ;;
            *) OPENCODE_GROUP="$2" ;;
        esac
        ui_warn() { echo "warn: $1"; }
        ui_detail() { echo "detail: $1"; }
        log() { echo "log: $1"; }
        eval "$_f881G"
    ) 2>&1
}
_f881_user=$(_f881_run agent-x opencode)
_f881_grp=$(_f881_run opencode devs-x)
_f881_both=$(_f881_run agent-x devs-x)
_f881_none=$(_f881_run opencode opencode)
_f881_nl=$(_f881_run "$(printf 'oco\nd')" opencode)
if printf '%s\n' "$_f881_user" | grep -qF "warn: install.conf names OPENCODE_USER='agent-x'" &&
    ! printf '%s\n' "$_f881_user" | grep -qF 'warn: install.conf names OPENCODE_GROUP=' &&
    printf '%s\n' "$_f881_user" | grep -qF "detail: answer 'n' below unless this is intended" &&
    printf '%s\n' "$_f881_user" | grep -qF "detail: in $WORK/ic.conf" &&
    printf '%s\n' "$_f881_user" | grep -qF "OPENCODE_USER='agent-x' OPENCODE_GROUP='opencode')" &&
    printf '%s\n' "$_f881_user" | grep -q 'log: install.conf: non-canonical agent identity' &&
    printf '%s\n' "$_f881_grp" | grep -qF "warn: install.conf names OPENCODE_GROUP='devs-x'" &&
    ! printf '%s\n' "$_f881_grp" | grep -qF 'warn: install.conf names OPENCODE_USER=' &&
    printf '%s\n' "$_f881_both" | grep -qF "warn: install.conf names OPENCODE_USER='agent-x'" &&
    printf '%s\n' "$_f881_both" | grep -qF "warn: install.conf names OPENCODE_GROUP='devs-x'" &&
    [ -z "$_f881_none" ]; then
    pass "update.sh identity notice arms: user / group / both / canonical-silent (#881 WO-4)"
else
    fail "update.sh identity notice arms (#881 WO-4)"
    printf 'user:[%s]\ngrp:[%s]\nboth:[%s]\nnone:[%s]\n' "$_f881_user" "$_f881_grp" "$_f881_both" "$_f881_none"
fi
_f881_nl_rows=$(printf '%s\n' "$_f881_nl" | grep -c '^warn:' || true)
_f881_nl_lines=$(printf '%s\n' "$_f881_nl" | grep -c . || true)
_f881_nl_foreign=$(printf '%s\n' "$_f881_nl" | grep -cvE '^(warn|detail|log): ' || true)
if [ "$_f881_nl_rows" = 1 ] && [ "$_f881_nl_lines" = 7 ] && [ "$_f881_nl_foreign" = 0 ] &&
    printf '%s\n' "$_f881_nl" | grep -qF "warn: install.conf names OPENCODE_USER='oco?d'"; then
    pass "update.sh identity notice: newline value sanitized, no forged row (#881 WO-4)"
else
    fail "update.sh identity notice: newline value sanitized (#881 WO-4)"
    printf '        rows=%s lines=%s foreign=%s\n' "$_f881_nl_rows" "$_f881_nl_lines" "$_f881_nl_foreign"
fi
# (#887 a A1) an UNSET group key renders 'absent' in the audit log --
# the key is not in the conf, so the log must not say it is empty --
# and no group warn row fires; an EMPTY value still renders '' (that is
# what the conf carries).
_f881_unset=$(_f881_run agent-x unset)
if printf '%s\n' "$_f881_unset" | grep -qF "warn: install.conf names OPENCODE_USER='agent-x'" &&
    ! printf '%s\n' "$_f881_unset" | grep -qF 'warn: install.conf names OPENCODE_GROUP=' &&
    printf '%s\n' "$_f881_unset" | grep -qF "OPENCODE_USER='agent-x' OPENCODE_GROUP='absent')"; then
    pass "update.sh identity notice: unset group renders 'absent' in the log, no group row (#887 a A1)"
else
    fail "update.sh identity notice: unset group render (#887 a A1)"
    printf '        unset:[%s]\n' "$_f881_unset"
fi
_f881_empty=$(_f881_run agent-x '')
if printf '%s\n' "$_f881_empty" | grep -qF "OPENCODE_USER='agent-x' OPENCODE_GROUP='')" &&
    ! printf '%s\n' "$_f881_empty" | grep -qF 'warn: install.conf names OPENCODE_GROUP='; then
    pass "update.sh identity notice: empty group renders '' truthfully (#887 a A1)"
else
    fail "update.sh identity notice: empty group render (#887 a A1)"
    printf '        empty:[%s]\n' "$_f881_empty"
fi
if live_src "$UPDATE" | awk '/^if \[ "\$OPENCODE_USER" != "opencode" \] \|\|/{s=NR}
    /^case "\$OPENCODE_USER" in$/{g=NR}
    /^if ! confirm "\$_uc_msg"; then$/{c=NR}
    END{exit !(g && s && c && g < s && s < c)}'; then
    pass "update.sh identity notice seat: after shape gate, before confirm prompt (#881 WO-4, #887 a B1)"
else
    fail "update.sh identity notice seat: after shape gate, before confirm prompt (#881 WO-4, #887 a B1)"
fi

# pr-00263 a F7: both conservative re-deploy skips carry a terminal
# line — log() alone is the no-op stub when log.sh is missing from
# both roots, and the in-code contract says the skip must not be silent.
# Both literals moved to sh/update-core.sh with their sections (#346
# wave 2).
if live_src "$UPDATE_CORE" | grep -qF 'ui_detail "sudoers re-deploy skipped' &&
    live_src "$UPDATE_CORE" | grep -qF 'ui_detail "umask profile re-deploy skipped'; then
    echo "  ${GREEN}PASS${NC}  both re-deploy skips are terminal-loud (pr-00263 a F7)" && passed=$((passed + 1))
else
    echo "  ${RED}FAIL${NC}  a re-deploy skip is log-only again (pr-00263 a F7)"
    failures=$((failures + 1))
fi

# --- 10. fetched VERSION shape gate + ensure_local_file mktemp guard (#376 B3/B4) --
# B3 behavioral: the VERSION-read fragment is extracted and executed —
# a fetched VERSION (remote mirror content, later stamped into the
# root-sourced install.conf) that is not EXACTLY x.y.z aborts before
# anything is deployed; the good shape passes through; the local
# fallback (no fetched file) keeps its 0.0.0 contract. Scratch under
# $WORK (this suite owns a LOCAL trap — no work_* registry here).
_VSG="$WORK/vsg"
mkdir -p "$_VSG/froot"
sed -n '/^if \[ "\$_opk_binonly" != true \] && \[ -f "\$FILES_ROOT\/\.\.\/VERSION" \]; then/,/^fi$/p' \
    "$UPDATE" >"$_VSG/vergate.sh"
if [ -s "$_VSG/vergate.sh" ]; then
    pass "VERSION gate fragment extracted (#376 B3)"
else
    fail "VERSION gate fragment extraction failed (#376 B3)"
fi
printf 'not-a-version\n' >"$_VSG/VERSION"
if _vsg_out=$(FILES_ROOT="$_VSG/froot" sh "$_VSG/vergate.sh" 2>&1); then
    _vsg_rc=0
else
    _vsg_rc=$?
fi
if [ "$_vsg_rc" -eq 1 ] &&
    printf '%s\n' "$_vsg_out" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got 'not-a-version')"; then
    pass "malformed fetched VERSION aborts loud, nothing deployed (#376 B3)"
else
    fail "malformed fetched VERSION must abort rc 1 (rc=$_vsg_rc out=$_vsg_out) (#376 B3)"
fi
printf '1.2.3\njunk-line\n' >"$_VSG/VERSION"
if _vsg_ml=$(FILES_ROOT="$_VSG/froot" sh "$_VSG/vergate.sh" 2>&1); then
    _vsg_mlrc=0
else
    _vsg_mlrc=$?
fi
if [ "$_vsg_mlrc" -eq 1 ]; then
    pass "multi-line fetched VERSION refuses too (one x.y.z line, nothing else) (#376 B3)"
else
    fail "multi-line VERSION must abort (rc=$_vsg_mlrc out=$_vsg_ml) (#376 B3)"
fi
printf '0.1.2\n' >"$_VSG/VERSION"
_vsg_ok=$(FILES_ROOT="$_VSG/froot" sh -c '. "$1" >/dev/null 2>&1; printf "V=%s\n" "$VERSION"' _ "$_VSG/vergate.sh")
if [ "$_vsg_ok" = "V=0.1.2" ]; then
    pass "well-shaped fetched VERSION passes the gate (#376 B3)"
else
    fail "well-shaped VERSION must pass (got $_vsg_ok) (#376 B3)"
fi
_vsg_fb=$(FILES_ROOT="$_VSG/froot" sh -c '_opk_binonly=true; . "$1" >/dev/null 2>&1; printf "V=%s\n" "$VERSION"' _ "$_VSG/vergate.sh")
# Host-state tolerant: with a kit installed the fallback reads its
# real stamp (this suite may run on an installed host — a READ of the
# root-owned conf, no writes); without one it is 0.0.0. Either way the
# fallback never aborts and always yields a bare x.y.z shape.
if printf '%s\n' "$_vsg_fb" | grep -qxE 'V=[0-9]+\.[0-9]+\.[0-9]+'; then
    pass "library fallback stays ungated, local, x.y.z-shaped (#376 B3)"
else
    fail "library fallback broken (got $_vsg_fb) (#376 B3)"
fi
# pr-00429 a B1: the fallback read survives bash+pipefail — the bare
# assignment died silently (rc 2, zero output) on a missing/unreadable
# install.conf before the banner, the entry-shell divergence between
# `sudo bash update.sh` and `opk upgrade-opencode` (sh). The §10 pins
# above run bare sh and cannot see this class; this pin runs the
# production context. HOST NOTE: with a kit installed the read
# succeeds — the survival assert still exercises the pipefail path; on
# a bare host it is the discriminating arm (sabotage: drop the || true).
# The child uses set -e WITHOUT -u: -u is not part of what this pin
# discriminates (pipefail-promoted rc is).
if _vsg_b1=$(FILES_ROOT="$_VSG/froot" bash -c '
        set -e
        (set -o pipefail) 2>/dev/null && set -o pipefail || true
        _opk_binonly=true
        . "$1" >/dev/null 2>&1
        printf "V=%s\n" "$VERSION"
    ' _ "$_VSG/vergate.sh" 2>&1); then
    _vsg_b1rc=0
else
    _vsg_b1rc=$?
fi
if [ "$_vsg_b1rc" -eq 0 ] &&
    printf '%s\n' "$_vsg_b1" | grep -qxE 'V=[0-9]+\.[0-9]+\.[0-9]+'; then
    pass "fallback read survives bash+set -e+pipefail (pr-00429 a B1)"
else
    fail "fallback read dies under bash+pipefail (rc=$_vsg_b1rc out=$_vsg_b1) (pr-00429 a B1)"
fi
# Static arm (discriminates on installed hosts where the behavioral arm
# above cannot force a missing install.conf): the fallback read carries
# #786 co-move: the same pipe gained the quote-strip and the line wraps —
# both fragments pinned (conventions "Formatting": a pin matches the WRAP,
# not the contiguous phrase; the 8-space continuation prefix keeps
# fragment 2 on the VERSION read, not the KIT_CHANNEL sibling above it).
# #825 W1: the strip is the both-quotes form now. The literal carries
# single AND double quotes, so it is built as a double-quoted shell word
# (\" -> ", \\ -> \, \$ -> $) instead of nested quote splicing.
_strip_frag="        2>/dev/null | tail -1 | sed \"s/^['\\\"]//;s/['\\\"]\\\$//\" || true)"
if live_src "$UPDATE" |
    grep -qF 'sed -n '"'"'s/^VERSION=//p'"'"' "$INSTALL_CONF"' &&
    live_src "$UPDATE" |
    grep -qF "$_strip_frag"; then
    pass "fallback read carries the pipefail || true guard (pr-00429 a B1, static arm)"
else
    fail "fallback read lost its || true guard (pr-00429 a B1, static arm)"
fi
# pr-00429 a B2: an existing-but-unreadable VERSION file must route
# into the named empty-content abort, not a silent set -e death. The
# chmod-000 injection only bites for NON-ROOT runners (root reads
# through it — uid 0 trivially exits 0 and the unreadable path is not
# exercisable), so the arm is uid-gated with a disclosed skip (#859,
# the L4b shape); either way the fragment must never exit with a raw
# rc > 1 and no message.
if [ "$(id -u)" = 0 ]; then
    echo "  SKIP  pr-00429 a B2 unreadable-VERSION arm (uid 0 reads through 000; needs non-root)"
else
    printf '0.1.2\n' >"$_VSG/VERSION"
    chmod 000 "$_VSG/VERSION"
    if _vsg_b2=$(FILES_ROOT="$_VSG/froot" bash -c '
            set -e
            (set -o pipefail) 2>/dev/null && set -o pipefail || true
            _opk_binonly=false
            . "$1"
        ' _ "$_VSG/vergate.sh" 2>&1); then
        _vsg_b2rc=0
    else
        _vsg_b2rc=$?
    fi
    chmod 644 "$_VSG/VERSION"
    if [ "$_vsg_b2rc" -le 1 ] &&
        { [ "$_vsg_b2rc" -eq 0 ] ||
            printf '%s\n' "$_vsg_b2" | grep -qF 'error: fetched VERSION file is malformed'; }; then
        pass "unreadable VERSION routes into the named abort, never silent death (pr-00429 a B2)"
    else
        fail "unreadable VERSION must not die silently (rc=$_vsg_b2rc out=$_vsg_b2) (pr-00429 a B2)"
    fi
fi

# B4 behavioral: ensure_local_file with an uncreatable STAGING location
# fails with the NAMED cause (file + staging hint) instead of set -e's
# raw mktemp diagnostic. Since #1014 the leg stages BESIDE the
# destination, so the staging location is the target's own directory —
# a dead $TMPDIR no longer reaches this leg's mktemp at all. The
# induction plants a FILE at the staging dir's path (ENOTDIR): unlike
# a chmod 555 dir (#1033 a A6) this fails under EVERY uid, so the arm
# stays deterministic under a root runner — the guard fires before any
# curl can run. Reachability note (#1033 b B1): the harness runs the
# extracted function WITHOUT set -e, so it reaches the guard; the
# shipped caller (set -eu, heal loop) aborts un-named at the bare
# `mkdir -p` above the guard for this exact trigger — the guard's
# real-flow reachability is the existing-staging-dir failure class
# (ROFS, ENOSPC). The arm pins the guard's message contract, not the
# real flow's trigger path. The healthy arm re-fetches beside the
# target and renames it in (fake curl on PATH — the suite's
# established pattern).
mkdir -p "$_VSG/elfroot" "$_VSG/tmp" "$_VSG/bin"
extract_func "$UPDATE" ensure_local_file >"$_VSG/elf.sh"
printf '#!/bin/sh\n_prev=\nwhile [ $# -gt 0 ]; do\n  if [ "$_prev" = "-o" ]; then printf "fetched-body\\n" >"$1"; exit 0; fi\n  _prev="$1"\n  shift\ndone\nexit 0\n' >"$_VSG/bin/curl"
chmod +x "$_VSG/bin/curl"
printf 'not-a-dir\n' >"$_VSG/elfroot/sub"
_elf_out=$(TMPDIR="$_VSG/tmp" FILES_ROOT="$_VSG/elfroot" sh -c '
    _tmp_track() { :; }
    . "$1"
    if ensure_local_file "sub/missing.txt"; then echo "BAD rc0"; else echo "rc=$?"; fi
' _ "$_VSG/elf.sh" 2>&1)
case "$_elf_out" in
    *"error: mktemp failed (staging dir unwritable?) — cannot re-fetch sub/missing.txt"*rc=1*)
        pass "ensure_local_file mktemp failure names file + cause (#376 B4)"
        ;;
    *)
        fail "ensure_local_file mktemp guard missing (out=$_elf_out) (#376 B4)"
        ;;
esac
rm -f "${_VSG:?}/elfroot/sub"
mkdir -p "$_VSG/elfroot/sub"
_elf_ok=$(PATH="$_VSG/bin:$PATH" TMPDIR="$_VSG/tmp" FILES_ROOT="$_VSG/elfroot" sh -c '
    _tmp_track() { :; }
    . "$1"
    ensure_local_file "sub/missing.txt" && echo "rc=0"
' _ "$_VSG/elf.sh" 2>&1)
if [ "$(cat "$_VSG/elfroot/sub/missing.txt" 2>/dev/null)" = "fetched-body" ] &&
    printf '%s\n' "$_elf_ok" | grep -q 'rc=0'; then
    pass "ensure_local_file healthy arm still fetches and moves in (#376 B4)"
else
    fail "ensure_local_file healthy arm broken (out=$_elf_ok) (#376 B4)"
fi

# --- #257: the xdg shim section follows the binary swap ----------------------------
# The shim gate reads the DEPLOYED binary's version, so the section must
# run AFTER update_binary_upgrade in update.sh's phase order (a downgrade
# + update re-deploys the shim in the same run; an upgrade past the fix
# removes it). Both the run order and the pairing-guard list are pinned
# — they must agree.
_xdg_pos() {
    _phase_lines="$(live_src "$1" | grep -nE '^[[:space:]]*(update_binary_upgrade|update_redeploy_xdg_shim)[[:space:]]*$' | cut -d: -f1)"
    _bin=""
    _xdg=""
    for _ln in $_phase_lines; do
        case "$(sed -n "${_ln}p" "$1" | tr -d '[:space:]')" in
            update_binary_upgrade) _bin="$_ln" ;;
            update_redeploy_xdg_shim) _xdg="$_ln" ;;
        esac
    done
    [ -n "$_bin" ] && [ -n "$_xdg" ] && [ "$_bin" -lt "$_xdg" ]
}
if _xdg_pos "$UPDATE"; then
    pass "xdg shim section runs after the binary upgrade (#257)"
else
    fail "the xdg shim gate must see the post-swap binary version (#257)"
fi
# Pairing guard list: binary upgrade before xdg shim, same as the run
# order above (the guard pins the section list — keep them in agreement).
# The list spans backslash-continued lines — joined first, comments
# stripped (the rider idiom — a comment inside the guard must not carry
# the order proof, review a C3), then the ORDER is proven by whole-token
# positions.
# A3 (#460, the #453 b D1 prefix-window class): the old case arms
# matched UNANCHORED substrings on the flattened list — an identifier
# merely CONTAINING a pinned name (update_binary_upgrade_v2, a
# pre_update_redeploy_xdg_shim helper) satisfied the order proof.
# Whole-token equality in awk closes that window (and avoids the
# delimiter-sharing trap of space-anchored case patterns on
# single-space-separated tokens). First-occurrence semantics: a and b
# take only the FIRST position of each token (review a Q6, #468) — a
# reordered list with a later duplicate now fails loud where the old
# prefix match passed it.
_pg_list="$(extract_func "$UPDATE" update_pairing_guard | sed 's/^[[:space:]]*#.*$//' | tr -d '\\' | tr -s '[:space:]' ' ')"
_pg_a="$(printf '%s\n' "$_pg_list" | awk '{
    a = 0; b = 0
    for (i = 1; i <= NF; i++) {
        if ($i == "update_binary_upgrade" && a == 0) a = i
        if ($i == "update_redeploy_xdg_shim" && b == 0) b = i
    }
    print a, b
}')"
_pg_first=${_pg_a% *}
_pg_second=${_pg_a#* }
if [ "${_pg_second:-0}" -gt 0 ] && [ "${_pg_first:-0}" -gt 0 ] &&
    [ "$_pg_first" -lt "$_pg_second" ]; then
    pass "pairing guard list keeps the same order (#257)"
elif [ "${_pg_second:-0}" -gt 0 ]; then
    fail "pairing guard must list update_redeploy_xdg_shim after update_binary_upgrade (#257)"
else
    fail "pairing guard must list update_redeploy_xdg_shim (#257)"
fi

# --- LOWS-6 (#428 disposition): the re-deploy confirm stays default-y ------------
# The PR-#426 decline rationale, pinned so an accidental flip to n
# reddens: the y IS the command's purpose (explicit `opk update`
# invocation, this prompt is its final confirmation; "no" leaves the
# declared intent half-done), the action touches kit-owned files only
# (the message promises configs stay untouched) and --yes covers
# unattended runs — the conventions' carve-out ("y only where no is
# the surprising/riskier answer", agent/conventions.md "Interactive
# prompts"). Comment-stripped grep for the default itself; the
# rationale comment must exist at the site too.
# Since #818 a U2 the gate is self-contained (EOF-with-no-tty refuses
# loud instead of defaulting — see the u2 block above); the y default
# lives in the empty-answer line now, still #428's deliberate default.
if live_src "$UPDATE" | grep -qF '[ -z "$_uc_ans" ] && _uc_ans="y"' &&
    grep -qF '#428 disposition' "$UPDATE"; then
    pass "re-deploy confirm stays default-y, disposition documented (#428)"
else
    fail "re-deploy confirm default flipped or undocumented (#428)"
fi

# --- #710 a C1/C8: the migration note is true in BOTH states ----------------------
# The note prints on EVERY plain full update (no once-state): from the
# second plain update on, stamps are valid and NO rescan runs — the
# text must not claim "this run" strips anything. True shape: name the
# mechanism (a stamp-invalidated update runs the baseline) + the force
# command. Comment-stripped like the pin above.
if live_src "$UPDATE" | grep -qF 'ui_info "Migration note: the project-root sticky bits of earlier heals are gone;"' &&
    live_src "$UPDATE" | grep -qF 'the baseline pass strips them — a stamp-invalidated update runs it;' &&
    live_src "$UPDATE" | grep -qF 'force it with: sudo opk update --refresh' &&
    ! live_src "$UPDATE" | grep -qF "this run's rescan"; then
    pass "migration note true in both states (no this-run claim, #710 a C1)"
else
    fail "migration note overclaims a run action (#710 a C1)"
fi

# --- #822 U1: floor_check refuses malformed stamps instead of dying per shell -----
# The upgrade-floor comparison used to feed raw stamp text into shell
# arithmetic: dash died whole-shell ("Illegal number"), bash died
# whole-script via set -u ("unbound variable"), and a DIGIT-LEADING
# suffix stamp ("0.0.9rc1" — the %%-* split strips hyphenated suffixes
# only) aborted just the comparison's if-statement, so a below-floor
# version UPDATED anyway, rc 0. The fix shape-gates both stamps
# (anchored numeric triple after the suffix split) and refuses loud
# with a remediation hint. Driven through BOTH interpreters — the
# failure modes were per-interpreter; this is a behavioral probe
# (sourcing + executing the extracted function), raw by design.
_fc_fn="$(extract_func "$UPDATE" floor_check)"
if [ -n "$_fc_fn" ] && printf '%s\n' "$_fc_fn" | sh -n; then
    pass "floor_check extractable from update.sh (sh -n clean)"
else
    fail "floor_check extractable from update.sh (sh -n clean)"
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
mkdir -p "$WORK/fc"
printf '%s\n' "$_fc_fn" >"$WORK/fc/floorcheck.sh"
cat >"$WORK/fc/driver.sh" <<'FCEOF'
#!/bin/sh
set -eu
INSTALL_CONF="${FC_CONF:?}"
. "${FC_FN:?}"
if floor_check "0.0.29" "${1:?}"; then
    echo FLOOR-PASS
else
    echo FLOOR-REFUSE
    exit 1
fi
FCEOF
_fc_run() { # <interpreter> <stamp>; sets _fc_rc and _fc_out
    _fc_rc=0
    _fc_out=$(FC_CONF="$WORK/fc/install.conf" FC_FN="$WORK/fc/floorcheck.sh" \
        "$1" "$WORK/fc/driver.sh" "$2" 2>&1) || _fc_rc=$?
}
# Valid stamps compare as before (rc 0 pass; below-floor refuses
# WITHOUT the malformed-stamp error; the hyphenated suffix splits).
_fc_run bash 0.0.29
if [ "$_fc_rc" -eq 0 ] && printf '%s' "$_fc_out" | grep -qF FLOOR-PASS; then
    pass "floor_check: the floor stamp passes (bash)"
else
    fail "floor_check: 0.0.29 must pass (bash, rc=$_fc_rc out=$_fc_out)"
fi
_fc_run bash 0.0.28
if [ "$_fc_rc" -eq 1 ] && printf '%s' "$_fc_out" | grep -qF FLOOR-REFUSE &&
    ! printf '%s' "$_fc_out" | grep -qF 'malformed version stamp'; then
    pass "floor_check: the retired-band edge refuses without the malformed error (bash)"
else
    fail "floor_check: 0.0.28 refusal shape broken (rc=$_fc_rc out=$_fc_out)"
fi
_fc_run bash 1.0.0-beta
if [ "$_fc_rc" -eq 0 ] && printf '%s' "$_fc_out" | grep -qF FLOOR-PASS; then
    pass "floor_check: hyphenated suffix stripped before the compare (bash)"
else
    fail "floor_check: 1.0.0-beta must pass (bash, rc=$_fc_rc out=$_fc_out)"
fi
# the single-digit-nonzero class the docs' legal form names (#838 b F1):
# minor/patch exercise [1-9][0-9]* with zero repetitions, the major slot
# its single-digit-nonzero shape comes via the 0 alternative ("0") and
# the 1.0.0-beta leg's "1"
_fc_run bash 0.9.9
if [ "$_fc_rc" -eq 0 ] && printf '%s' "$_fc_out" | grep -qF FLOOR-PASS; then
    pass "floor_check: single-digit-nonzero components pass (0.9.9, #838 b F1)"
else
    fail "floor_check: 0.9.9 must pass (bash, rc=$_fc_rc out=$_fc_out)"
fi
# and the below-floor single-digit stamp refuses WITHOUT the malformed
# error — shape-valid, just under the floor
_fc_run bash 0.0.8
if [ "$_fc_rc" -eq 1 ] && printf '%s' "$_fc_out" | grep -qF FLOOR-REFUSE &&
    ! printf '%s' "$_fc_out" | grep -qF 'malformed version stamp'; then
    pass "floor_check: legal single-digit form refuses below floor without the malformed error (0.0.8, #838 b F1)"
else
    fail "floor_check: 0.0.8 refusal shape broken (rc=$_fc_rc out=$_fc_out)"
fi
# Malformed stamps: refuse loud under BOTH shipped runtimes — bash and
# sh (dash on the target hosts) — with the named error and the
# remediation hint; never a shell arithmetic death, and never the old
# fail-open continue.
for _fc_shell in bash sh; do
    for _fc_stamp in abc garbage.version 0.1.0rc1 0.0.9rc1 0.0.61.4 \
        0.0.08 08.0.1 0.9.09; do
        _fc_run "$_fc_shell" "$_fc_stamp"
        if [ "$_fc_rc" -eq 1 ] &&
            printf '%s' "$_fc_out" | grep -qF 'malformed version stamp' &&
            printf '%s' "$_fc_out" | grep -qF 're-run install.sh' &&
            ! printf '%s' "$_fc_out" | grep -qF FLOOR-PASS; then
            pass "floor_check: '$_fc_stamp' refuses loud ($_fc_shell)"
        else
            fail "floor_check: '$_fc_stamp' must refuse loud ($_fc_shell, rc=$_fc_rc out=$_fc_out)"
        fi
    done
done

# --- #822 U5: the conf re-stamp follows the library deploy immediately ------------
# The old order re-stamped install.conf LAST: an abort between the
# library redeploy and the finalize block left lib=new + stamp=old —
# the status banner reported the old version and the stale KIT_CHANNEL
# fed the NEXT update's channel resolution. The phases block must order
# library -> ddev probe -> conf re-stamp adjacent, with the re-stamp
# GONE from the old finalize position (same extraction shape as the
# run-order pin in test-update-core.sh).
check "update.sh re-stamps install.conf right after the library deploy (#822 U5)" \
    sh -c '_tail=$(sed -n "/^# --- phases, in run order/,/^# --- done/p" "$1")
        _c=$(printf "%s\n" "$_tail" | grep -cF "    update_finalize_install_conf")
        _p1=$(printf "%s\n" "$_tail" | grep -nF "    update_redeploy_library" | head -1 | cut -d: -f1)
        _p2=$(printf "%s\n" "$_tail" | grep -nF "    update_finalize_ddev_stamp" | head -1 | cut -d: -f1)
        _p3=$(printf "%s\n" "$_tail" | grep -nF "    update_finalize_install_conf" | head -1 | cut -d: -f1)
        _p4=$(printf "%s\n" "$_tail" | grep -nF "    update_redeploy_wsl_bridge" | head -1 | cut -d: -f1)
        _p5=$(printf "%s\n" "$_tail" | grep -nF "update_binary_resecure" | head -1 | cut -d: -f1)
        _p6=$(printf "%s\n" "$_tail" | grep -nF "    update_finalize_tui_files" | head -1 | cut -d: -f1)
        [ "$_c" -eq 1 ] && [ -n "$_p1" ] && [ -n "$_p2" ] && [ -n "$_p3" ] &&
        [ -n "$_p4" ] && [ -n "$_p5" ] && [ -n "$_p6" ] &&
        [ "$_p1" -lt "$_p2" ] && [ "$_p2" -lt "$_p3" ] && [ "$_p3" -lt "$_p4" ] &&
        [ "$_p3" -lt "$_p5" ] && [ "$_p5" -lt "$_p6" ]' _ "$UPDATE"

# --- #902 sweep: the openchamber re-apply staging chain answers failure observed --
# The atomic stage+mv chain (tee/chmod/mv) was bare under update.sh's set -eu —
# a failing stage died un-named mid-update. The restructured chain answers with
# the #164 "NOT re-applied" row family; the success row only fires on rc 0.
# Content-anchored extract, /etc/openchamber rewritten to scratch, one closing
# fi appended (the cut lands inside the outer if). Scratch follows the suite's
# own mktemp idiom under $WORK (the suite carries a local trap — no work_new
# mixing, #395).
_uf902="$WORK/uf902"
mkdir -p "$_uf902"
_uf902_frag="$(awk -v s='Observed staging chain (#902 sweep): a failing tee/chmod/mv' -v t='rc openchamber policy staging FAILED' 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$UPDATE_CORE")
fi"
_uf902_frag="$(printf '%s' "$_uf902_frag" | sed "s|/etc/openchamber|$_uf902|g")"
_uf902_run() { # $1 = optional sudo override; sets _uf902_out / _uf902_rc
    _uf902_rc=0
    _uf902_script='
        ui_warn() { echo "WARN|$1"; }
        ui_success() { echo "OK|$1"; }
        ui_detail() { :; }
        log() { :; }
        _tmp_track() { :; }
        sudo() { "$@"; }
        '"$1"'
        _ocp_tmp="$2/policy.json.opk-new.$$"
        eval "$1"
    '
    _uf902_out=$(sh -c "$_uf902_script" sh "$_uf902_frag" "$_uf902" 2>&1) || _uf902_rc=$?
}
# Failing-stage injection via a sudo stub failing ONLY the tee (root-safe,
# #902 a A7 — the pre-wave u-w dir injection reds spuriously under root).
_uf902_run 'sudo() { [ "${1:-}" = tee ] && return 1; "$@"; }'
if [ "$_uf902_rc" -eq 0 ] &&
    printf '%s\n' "$_uf902_out" | grep -qF 'WARN|openchamber policy pin NOT re-applied: staging failed' &&
    ! printf '%s\n' "$_uf902_out" | grep -qF 'OK|openchamber policy pin re-applied'; then
    pass "openchamber re-apply: a failing staging warns named, no success row (#902 sweep)"
else
    fail "openchamber staging failure must warn named (rc=$_uf902_rc out=$_uf902_out) (#902 sweep)"
fi
_uf902_run
if [ "$_uf902_rc" -eq 0 ] &&
    printf '%s\n' "$_uf902_out" | grep -qF 'OK|openchamber policy pin re-applied' &&
    [ "$(cat "$_uf902/policy.json")" = '{ "opencodeBinary": "/usr/local/bin/opencode" }' ]; then
    pass "openchamber re-apply: the green chain flips the pin via mv (#902 sweep)"
else
    fail "openchamber staging green leg broken (rc=$_uf902_rc out=$_uf902_out) (#902 sweep)"
fi

# --- #941 a C1/C3/C4: the docs claim sweep (openchamber + safe.directory) ----------
# The byte-equality wording lives on four pages (files.md row + sentence,
# cli.md, openchamber.md, uninstall.md) with the trailing-blank-lines
# nuance named, and the stale pre-#924 claims stay swept. Docs pins are
# the raw un-ridden shape (agent/conventions.md "Source-counting pins");
# counts verified 1 per file at pin time.
FILES_MD="$SCRIPT_DIR/../../docs/reference/files.md"
UNINSTALL_MD="$SCRIPT_DIR/../../docs/how-to/uninstall.md"
OPENCHAMBER_MD="$SCRIPT_DIR/../../docs/how-to/openchamber.md"
check_absent "files.md: the stale 'pins the kit wrapper' uninstall claim stays swept (#941 a C1)" \
    "$FILES_MD" -qF 'pins the kit wrapper'
check "files.md: the uninstall removal claim carries the trailing-blank-lines nuance (#941 a C3)" \
    grep -qF -- 'apart from trailing blank lines' "$FILES_MD"
check "cli.md: the uninstall removal claim carries the trailing-blank-lines nuance (#941 a C3)" \
    grep -qF -- 'apart from trailing blank lines' "$CLI_MD"
check "openchamber.md: the uninstall removal claim carries the trailing-blank-lines nuance (#941 a C3)" \
    grep -qF -- 'apart from trailing blank lines' "$OPENCHAMBER_MD"
check "uninstall.md: the uninstall removal claim carries the trailing-blank-lines nuance (#941 a C3)" \
    grep -qF -- 'apart from trailing blank lines' "$UNINSTALL_MD"
check "uninstall.md: the safe.directory survival claim distinguishes wildcard from path entries (#941 a C4)" \
    grep -qF 'cannot be told apart from the kit' "$UNINSTALL_MD"

# --- #1075 pr 2: the operator-input rows render display twins -------------------
# Three rows, one discipline per idiom: the channel-ref refusal and
# the unknown-option refusal render operator input the operator must read
# back — C0+DEL (faithful printable bytes), printf-side renderer (#1083 a
# A1: the strip keeps backslash; dash echo would re-materialize
# text-spelled escapes). The fetched-VERSION refusal renders network
# content through the same idiom. Each row: a raw-ESC leg (no ESC byte in
# the render) + a text-spelled leg (verbatim text, never a real ESC byte).
# The captures are the refusal rows only (the script exits at the gate) —
# the absence legs are sound unscoped.
_updf_esc_run() { # $@ = update.sh argv; sets _updf_esc_rc/_updf_esc_out
    _updf_esc_rc=0
    _updf_esc_out="$(sh "$UPDATE" "$@" 2>&1)" || _updf_esc_rc=$?
}
# channel-ref refusal (raw ESC argv)
_updf_esc_run --channel "bad$(printf '\033')ref"
if [ "$_updf_esc_rc" -eq 1 ] &&
    printf '%s' "$_updf_esc_out" | grep -qF "error: channel ref 'badref' is invalid" &&
    ! printf '%s' "$_updf_esc_out" | grep -q "$(printf '\033')"; then
    pass "channel-ref refusal: ESC channel renders the scrubbed twin (#1075 pr 2)"
else
    fail "channel-ref ESC scrub broken (rc=$_updf_esc_rc out=$(printf '%s' "$_updf_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# text-spelled leg (the A1 renderer discriminator; the stale census-era
# line cite removed in the pr-01085 round-c C2 sweep)
_updf_esc_run --channel 'bad\033ref'
if [ "$_updf_esc_rc" -eq 1 ] &&
    printf '%s' "$_updf_esc_out" | grep -qF "error: channel ref 'bad\\033ref' is invalid" &&
    ! printf '%s' "$_updf_esc_out" | grep -q "$(printf '\033')"; then
    pass "channel-ref refusal: text-spelled escape renders verbatim, never a real ESC (#1075 pr 2, #1083 a A1 renderer)"
else
    fail "channel-ref text-spelled leg broken (rc=$_updf_esc_rc out=$(printf '%s' "$_updf_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# unknown-option refusal
_updf_esc_run "--bad$(printf '\033')opt"
if [ "$_updf_esc_rc" -eq 1 ] &&
    printf '%s' "$_updf_esc_out" | grep -qF 'error: unknown option: --badopt' &&
    ! printf '%s' "$_updf_esc_out" | grep -q "$(printf '\033')"; then
    pass "unknown-option refusal: ESC argv renders the scrubbed twin (#1075 pr 2)"
else
    fail "unknown-option ESC scrub broken (rc=$_updf_esc_rc out=$(printf '%s' "$_updf_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# fetched-VERSION refusal — ESC + text-spelled bytes in the fetched file
printf '1.0.0\033junk\n' >"$_VSG/VERSION"
if _vsg_esc=$(FILES_ROOT="$_VSG/froot" sh "$_VSG/vergate.sh" 2>&1); then
    _vsg_esc_rc=0
else
    _vsg_esc_rc=$?
fi
if [ "$_vsg_esc_rc" -eq 1 ] &&
    printf '%s\n' "$_vsg_esc" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got '1.0.0junk')" &&
    ! printf '%s' "$_vsg_esc" | grep -q "$(printf '\033')"; then
    pass "fetched-VERSION refusal: ESC bytes in network content render the scrubbed twin (#1075 pr 2)"
else
    fail "fetched-VERSION ESC scrub broken (rc=$_vsg_esc_rc out=$(printf '%s' "$_vsg_esc" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
printf '1.0.0\\033junk\n' >"$_VSG/VERSION"
if _vsg_ts=$(FILES_ROOT="$_VSG/froot" sh "$_VSG/vergate.sh" 2>&1); then
    _vsg_ts_rc=0
else
    _vsg_ts_rc=$?
fi
if [ "$_vsg_ts_rc" -eq 1 ] &&
    printf '%s\n' "$_vsg_ts" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got '1.0.0\\033junk')" &&
    ! printf '%s' "$_vsg_ts" | grep -q "$(printf '\033')"; then
    pass "fetched-VERSION refusal: text-spelled escape renders verbatim, never a real ESC (#1075 pr 2, #1083 a A1 renderer)"
else
    fail "fetched-VERSION text-spelled leg broken (rc=$_vsg_ts_rc out=$(printf '%s' "$_vsg_ts" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# Construct + row pins (count 1 each — site-unique fragments).
check_live "channel-ref refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$UPDATE" -Fq '_kbr_show="$(printf'
check_live "channel-ref refusal renders the twin (row pin, wrap-grepped; #1075 pr 2)" \
    "$UPDATE" -Fq "error: channel ref '\$_kbr_show' is invalid"
check_live "unknown-option refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$UPDATE" -Fq '_upd_opt_show="$(printf'
check_live "unknown-option refusal renders the twin (row pin, #1075 pr 2)" \
    "$UPDATE" -Fq 'error: unknown option: $_upd_opt_show'
check_live "fetched-VERSION refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$UPDATE" -Fq '_ver_show="$(printf'
check_live "fetched-VERSION refusal renders the twin (row pin, #1075 pr 2)" \
    "$UPDATE" -Fq "expected x.y.z, got '\$_ver_show'"

# --- #1076 pr 2: update.sh conf/resolver/guard rows render display twins ----------
check_live "floor-compare conf row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'fix VERSION in $_install_conf_disp'
check_live "identity-notice conf row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'ui_detail "in $_install_conf_disp"'
check_live "core-resolver row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'expected $_lib_disp/sh/update-core.sh'
check_live "ui pairing-guard row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq "function '\$_uup_disp' missing from ui.sh"
check_live "core pairing-guard row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq "function '\$_upg_disp' missing from update-core.sh"
_1076uf_icn="$(live_src "$UPDATE" | grep -cF '_install_conf_disp="$(printf' || true)"
if [ "$_1076uf_icn" = 2 ]; then
    pass "INSTALL_CONF construct armed at 2 sites (count pin, #1076 pr 2)"
else
    fail "INSTALL_CONF construct: $_1076uf_icn of 2 assignment sites (#1076 pr 2)"
fi
check_live "LIBDIR construct at the resolver (construct pin, #1076 pr 2)" \
    "$UPDATE" -Fq '_lib_disp="$(printf'
check_live "ui pairing-guard construct (construct pin, #1076 pr 2)" \
    "$UPDATE" -Fq '_uup_disp="$(printf'
check_live "core pairing-guard construct (construct pin, #1076 pr 2)" \
    "$UPDATE" -Fq '_upg_disp="$(printf'

# --- #1011: the walker fallback stubs fail CLOSED (the install.sh idiom) -----------
# Pre-#1011 both stubs were fail-open return-0: a legacy/truncated deployed
# staged-write.sh silently opened every update-flow link gate (the #1011
# masked-leg census: rc-hook writes, the binary source walk, the theme arms,
# the TUI registration). Now the stubs answer rc 1 + the named loud row —
# matching install.sh's fail-closed stubs (#461 a X1 pins the install twin).
# Executable shape pins (the loud-refusal probe idiom, #1008 a A2): extract
# the shipped stub bytes, source them, call the function, assert rc 1 + the
# message. A revert to return-0 reds on rc; a deleted stub reds first on
# the definition-present pins below (the rc-127 leg sits behind them).
_1011_dir="$WORK/1011"
mkdir -p "$_1011_dir"
live_src "$UPDATE" | awk '/^command -v agent_home_sane .* agent_home_sane\(\) \{/,/^\}/' \
    >"$_1011_dir/agent-stub.sh"
live_src "$UPDATE" | awk '/^command -v dev_home_sane .* dev_home_sane\(\) \{/,/^\}/' \
    >"$_1011_dir/dev-stub.sh"
check "#1011: the agent stub is extractable from the entry (definition present)" \
    sh -c 'grep -qF "agent_home_sane() {" "$1"' _ "$_1011_dir/agent-stub.sh"
check "#1011: the dev stub is extractable from the entry (definition present)" \
    sh -c 'grep -qF "dev_home_sane() {" "$1"' _ "$_1011_dir/dev-stub.sh"
_1011_rc=0
_1011_err="$(sh -c '. "$1"; agent_home_sane' _ "$_1011_dir/agent-stub.sh" 2>&1)" || _1011_rc=$?
if [ "$_1011_rc" -eq 1 ] &&
    printf '%s' "$_1011_err" | grep -qF 'agent_home_sane unavailable (staged-write.sh incomplete)' &&
    printf '%s' "$_1011_err" | grep -qF 'link gate closed, gated writes skip loudly'; then
    pass "#1011: agent stub refuses loud on an unavailable walker (rc 1 + named row)"
else
    fail "#1011: agent stub must fail closed loud (rc=$_1011_rc err=$_1011_err)"
fi
_1011_rc=0
_1011_err="$(sh -c '. "$1"; dev_home_sane' _ "$_1011_dir/dev-stub.sh" 2>&1)" || _1011_rc=$?
if [ "$_1011_rc" -eq 1 ] &&
    printf '%s' "$_1011_err" | grep -qF 'dev_home_sane unavailable (staged-write.sh incomplete)' &&
    printf '%s' "$_1011_err" | grep -qF 'link gate closed, gated writes skip loudly'; then
    pass "#1011: dev stub refuses loud on an unavailable walker (rc 1 + named row)"
else
    fail "#1011: dev stub must fail closed loud (rc=$_1011_rc err=$_1011_err)"
fi
# The update-flow gate-fail rows name the unavailable case (the two-run
# convergence story rides on the fired rows carrying the fix hint —
# 20 of install-core's 21 gate sites carry the clause; the install-side
# exec-time re-walk row is the pre-existing exception, pr-01139 a R3).
# Neighbor pins: the row's own fragment + the clause on the wrap line after
# it (the leg-specific grep shape, the #520 a B1 discipline).
if live_src "$UPDATE_CORE" | grep -A1 -F 'TUI mode display NOT refreshed (user-managed)' |
    grep -qF 'or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)'; then
    pass "#1011: agent TUI chain-gate row names the unavailable gate (update-core)"
else
    fail "#1011: agent TUI chain-gate row must name the unavailable gate (update-core)"
fi
if live_src "$UPDATE_CORE" | grep -A1 -F 'danger theme NOT refreshed (user-managed)' |
    grep -qF 'or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)'; then
    pass "#1011: theme chain-gate row names the unavailable gate (update-core)"
else
    fail "#1011: theme chain-gate row must name the unavailable gate (update-core)"
fi
if live_src "$UPDATE_CORE" | grep -A2 -F 're-run the update to normalize $DEFAULT_THEME_DIR' |
    grep -qF 'or the home-sane gate was unavailable (staged-write.sh incomplete — fix: sudo opk update)'; then
    pass "#1011: theme re-walk row names the unavailable gate (update-core)"
else
    fail "#1011: theme re-walk row must name the unavailable gate (update-core)"
fi

# --- Summary ----------------------------------------------------------------------
suite_done "update-flags tests"
