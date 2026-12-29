#!/bin/sh
# Unit tests for the e2e binary sources (tests/e2e/lib.sh, e2e_fetch_opencode):
# the download channel must be picked by major — 1.x from GitHub release
# assets, 2.x from the npm registry (2.x ships no GitHub assets) with the
# legacy @opencode-ai scope as fallback. Plus the per-worktree
# container-name derivation (issue #366) and the skip-accounting /
# strict-lever class pins across the three runners (issue #480: every
# skip routes through skip(), no double-counted failure tallies, no rc
# leg measured behind a tee pipe). Mostly structural greps (like
# test-bypass-guard.sh — lib.sh's runner-facing plumbing is e2e
# scaffolding), plus behavioral probes of the self-contained helpers
# (npm_dist_latest via a fake curl, the test-update-flags.sh pattern).
# Run: sh tests/unit/test-e2e-sources.sh
set -u

LIB="$(cd "$(dirname "$0")/../e2e" && pwd)/lib.sh"

# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$(cd "$(dirname "$0")" && pwd)/lib/harness.sh"

# Presence pins over lib.sh / the runners ride check_live / live_src
# (#481 F31): the former grep_q wrapper spelled the raw grep — blind to
# comments and, as an indirect $(cd …) binding, outside the rider
# lint's registration — while sibling pins in this file already rode
# live_src.

# --- syntax -------------------------------------------------------------------
check "lib.sh passes POSIX sh syntax check" sh -n "$LIB"

# --- 2.x: npm registry, both scopes -------------------------------------------
check_live "2.x downloads from the npm registry (@opencode scope)" "$LIB" \
    -q 'registry\.npmjs\.org/@opencode/cli-\$target'
check_live "2.x falls back to the legacy @opencode-ai scope" "$LIB" \
    -q 'registry\.npmjs\.org/@opencode-ai/cli-\$target'
check_live "npm tarball layout: package/bin/opencode is moved into the cache" "$LIB" \
    -q 'package/bin/opencode'
check_live "major gate: only 2.* versions take the npm path" "$LIB" \
    -q '2\.\*)'

# --- 1.x: GitHub release assets (unchanged channel) ---------------------------
check_live "1.x downloads stay on GitHub release assets" "$LIB" \
    -q 'github\.com/anomalyco/opencode/releases/download'
check_live "1.x asset name keeps the target suffix" "$LIB" \
    -q 'opencode-\$target\.tar\.gz'

# --- default lane = 2.x (issue #197): with E2E_OC_VERSION empty, lib.sh
# resolves the npm dist-tag 'latest' (the -1x CI lanes carry an explicit
# E2E_OC_VERSION pin — statically 1.19.6 since the 2026-12-03
# releases/latest flip). The resolved value is
# anchored-validated against 2.x before use — registry output is
# untrusted — and an unreachable registry falls back to the newest
# cached binary (the offline chain must stay). ---
check_live "npm_dist_latest helper exists in lib.sh" "$LIB" \
    -q '^npm_dist_latest() {'
check_live "default resolution goes through npm_dist_latest" "$LIB" \
    -q 'OC_VERSION=\$(npm_dist_latest "\$target")'
check_live "npm_dist_latest reads the per-target packument" "$LIB" \
    -q 'registry\.npmjs\.org/@opencode/cli-\$tgt'
check_live "default resolution is gated on an anchored 2.x semver" "$LIB" -q '\^2\\\.\[0'
check_live "2.x gate message names the E2E_OC_VERSION escape hatch" "$LIB" \
    -q 'pin E2E_OC_VERSION=<ver> to test another major'
check_live "offline fallback to the newest cached binary stays" "$LIB" \
    -q 'WARNING: version endpoint unreachable'
check_live "offline fallback prefers the newest cached 2.x (lane major, #224 a W1)" "$LIB" \
    -q 'OC_CACHE_DIR./opencode-2\.\* 2'
check_live "off-major offline degradation is named, never silent (#224 a W1)" "$LIB" \
    -q 'no cached 2x, using cached opencode'
check_live "off-major warning names the E2E_OC_VERSION escape hatch (#224 a W1)" "$LIB" \
    -q "off the default lane's 2.x major"
# Empty-cache hard fail (#224 b W1 follow-up): both halves must exist AND sit
# together — the FAIL message alone without the exit would print red and
# keep going (OC_VERSION empty -> messy failure far downstream), the exit
# without the message fails silently. Presence + adjacency pins the pair.
if live_src "$LIB" | grep -q 'cannot resolve opencode version and no cached version available' &&
    live_src "$LIB" | grep -A1 'cannot resolve opencode version' | grep -q 'exit 1'; then
    pass "empty cache fails loud (FAIL message + adjacent exit 1, #224 b W1)"
else
    fail "empty cache fails loud (FAIL message + adjacent exit 1, #224 b W1)"
fi
# The pin must not just EXIST but WIN: the assignment has to sit before the
# default resolution, or the resolved value is clobbered after the fact
# (#224 a W6 — presence-only would stay green under reordering). Both
# greps run over the comment-stripped lib (#385): a future comment
# quoting either literal must not become the pin's anchor.
_pin_ln=$(live_src "$LIB" | grep -n 'OC_VERSION="\$E2E_OC_VERSION"' | head -1 | cut -d: -f1)
_res_ln=$(live_src "$LIB" |
    grep -n 'OC_VERSION=\$(npm_dist_latest "\$target")' | head -1 | cut -d: -f1)
if [ -n "$_pin_ln" ] && [ -n "$_res_ln" ] && [ "$_pin_ln" -lt "$_res_ln" ]; then
    pass "a pin wins before any resolution (order pinned, line $_pin_ln < $_res_ln)"
else
    fail "pin-before-resolution order violated (pin line: ${_pin_ln:-missing}, resolve line: ${_res_ln:-missing})"
fi

# --- behavioral: npm_dist_latest against a fake registry (fake curl on
# PATH, the test-update-flags.sh pattern). Proves the happy path prints
# the dist-tag version, and that garbage or an unreachable registry
# prints EMPTY (the caller's fallback premise) — never a partial value
# or an abort under lib.sh's set -e. ---
# Loud scratch guard (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new must abort instead of degenerating fixture writes.
NPMWORK="$(work_new)" || {
    echo "e2e-sources tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$NPMWORK/bin"
cat >"$NPMWORK/bin/curl" <<'CURLEOF'
#!/bin/sh
# fake registry endpoint, switched by FAKE_CURL_MODE:
#   ok   -> packument whose dist-tags.latest is 2.1.7
#   junk -> non-JSON body (python3 parse fails)
#   down -> connection refused (curl exit 1)
case "${FAKE_CURL_MODE:-ok}" in
    ok)   printf '{"dist-tags":{"latest":"2.1.7","next":"2.2.0-beta.1"}}\n' ;;
    junk) printf '<html>502 Bad Gateway</html>\n' ;;
    down) exit 1 ;;
esac
CURLEOF
chmod +x "$NPMWORK/bin/curl"
extract_func "$LIB" npm_dist_latest >"$NPMWORK/fn.sh"

_npmres() {
    FAKE_CURL_MODE="$1" PATH="$NPMWORK/bin:$PATH" \
        sh -c '. "$1"; npm_dist_latest linux-x64' _ "$NPMWORK/fn.sh" 2>/dev/null
}
_npmout=$(_npmres ok)
[ "$_npmout" = "2.1.7" ] && pass "npm_dist_latest: dist-tag latest resolves (2.1.7)" ||
    fail "npm_dist_latest: dist-tag latest resolves (got: '$_npmout')"
_npmout=$(_npmres junk)
[ -z "$_npmout" ] && pass "npm_dist_latest: unparseable registry output -> empty (fallback premise)" ||
    fail "npm_dist_latest: unparseable registry output -> empty (got: '$_npmout')"
_npmout=$(_npmres down)
[ -z "$_npmout" ] && pass "npm_dist_latest: unreachable registry -> empty (fallback premise)" ||
    fail "npm_dist_latest: unreachable registry -> empty (got: '$_npmout')"
rm -rf "$NPMWORK"

# --- both fetch paths route through the shared helper -------------------------
check_live "e2e_resolve_cache uses e2e_fetch_opencode" "$LIB" \
    -q 'e2e_fetch_opencode "\$OC_VERSION"'
check_live "e2e_fetch_old uses e2e_fetch_opencode" "$LIB" \
    -q 'e2e_fetch_opencode "\$OLD_VERSION"'

# --- installer cache validation + atomic fetch (#485 F30) ----------------------
# The cached installer used to be probed with `[ ! -f ]` only and
# fetched DIRECTLY to the final name: a mid-transfer curl death left a
# partial install.sh in tests/e2e/cache — persisted via actions/cache,
# propagated across version bumps by restore-key prefixes, recurring
# false reds, no self-heal (the binary path was already guarded).
check_live "lib.sh probes the cached installer with -s, not just -f (#485 F30)" "$LIB" \
    -qF '[ ! -s "$OC_INSTALLER" ]'
check_live "lib.sh fetches the installer to a temp name (temp-first driven behaviorally, #485 F30; #1195 row 17)" \
    "$LIB" \
    -qF -- '-o "$_oc_ins_tmp"'
check_live "lib.sh moves the fetched installer into place atomically (#485 F30)" "$LIB" \
    -qF 'mv -f "$_oc_ins_tmp" "$OC_INSTALLER"'
# #1195 row 18: the chmod-before-mv claim as an NR-compare order pin
# (the #1023 shape). The needles carry the trailing `||` — unique to
# the cold-fetch arm (the refresh twin is elif-formed). Missing anchor
# reds loud.
_e2o_lines="$(live_src "$LIB" | grep -nF \
    -e 'chmod 644 "$_oc_ins_tmp" ||' \
    -e 'mv -f "$_oc_ins_tmp" "$OC_INSTALLER" ||' || true)"
_e2o_chmod="$(printf '%s\n' "${_e2o_lines:-}" | grep -F 'chmod 644' | cut -d: -f1)"
_e2o_mv="$(printf '%s\n' "${_e2o_lines:-}" | grep -F 'mv -f' | cut -d: -f1)"
if [ -n "${_e2o_chmod:-}" ] && [ -n "${_e2o_mv:-}" ] &&
    [ "${_e2o_chmod:-0}" -lt "${_e2o_mv:-0}" ]; then
    pass "lib.sh chmods the fetched installer temp world-readable before the mv (order pin, #601, #628 a M1)"
else
    fail "lib.sh chmod/mv order (chmod=${_e2o_chmod:-} mv=${_e2o_mv:-}) (#601, #628 a M1)"
fi
# #969 B7 source pins: the warm-cache refresh arm (fetch to mktemp,
# byte-equality swap, named keep-on-failure degradation).
check_live "lib.sh refreshes the warm installer cache from a mktemp temp (#969 B7)" "$LIB" \
    -qF 'mktemp "$OC_INSTALLER.refresh.XXXXXX"'
check_live "lib.sh swaps the refreshed installer in byte-equality-aware (#969 B7)" "$LIB" \
    -qF 'cmp -s "$_oc_ins_tmp" "$OC_INSTALLER"'
check_live "lib.sh keeps the cached installer on a failed refresh, named (#969 B7)" "$LIB" \
    -qF 'using the cached copy'
# Mode-heal pins (#724 a B2, closing #628 a M3's claim): the extracted
# binary's chmod is 755, not +x -- the cache probe asserts -x only, so
# a revert to the additive form would ride green while an owner-
# executable-but-unreadable archive mode re-opens the #601 read class.
check_live "e2e_fetch_opencode heals the extracted binary to 755 (#628 a M3)" "$LIB" \
    -qF 'chmod 755 "$dest"'
_DDEV_SH="$(cd "$(dirname "$0")/../e2e" && pwd)/run-ddev.sh"
check_live "run-ddev.sh twin heals the ddev binary to 755 (#628 a M3)" "$_DDEV_SH" \
    -qF 'chmod 755 "$DD_BIN"'
check_live "run-ddev.sh extracts the ddev tarball into a temp dir (#826 B2 sibling)" "$_DDEV_SH" \
    -qF 'tar -xzf "$DD_TMP" -C "$DD_XDIR"'
check_live "run-ddev.sh lands the ddev binary with an atomic mv (#826 B2 sibling)" "$_DDEV_SH" \
    -qF 'mv "$DD_XDIR/ddev" "$DD_BIN"'

# Behavioral drive of the real e2e_resolve_cache against a fake curl:
# the lib copy's OC_CACHE_DIR is rewritten into scratch (the ONE
# rewrite; everything else runs verbatim), a pinned E2E_OC_VERSION
# skips network resolution, and the primary binary is pre-seeded so the
# installer fetch is the only download. The child runs with cwd INSIDE
# the scratch dir: lib.sh's EXIT trap dumps failure evidence relative
# to $0, which must never touch the repo tree (sandbox policy).
INSTWORK="$(work_new)" || {
    echo "e2e-sources tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$INSTWORK/cache/opencode-1.18.15" "$INSTWORK/bin" "$INSTWORK/proj"
printf '#!/bin/sh\n' >"$INSTWORK/cache/opencode-1.18.15/opencode"
chmod +x "$INSTWORK/cache/opencode-1.18.15/opencode"
sed "s|OC_CACHE_DIR=\"\$SCRIPT_DIR/cache\"|OC_CACHE_DIR=\"$INSTWORK/cache\"|" "$LIB" >"$INSTWORK/lib.sh"
if ! grep -qF "OC_CACHE_DIR=\"$INSTWORK/cache\"" "$INSTWORK/lib.sh"; then
    fail "installer-cache drive: the OC_CACHE_DIR rewrite did not apply (lib.sh shape drifted?)"
else
    cat >"$INSTWORK/bin/curl" <<'INSTCURL'
#!/bin/sh
# fake curl, switched by FAKE_CURL_MODE; the download target is the
# argument after -o (lib.sh puts -o LAST on the installer fetch):
#   good    -> a complete installer
#   v2      -> a complete installer with different bytes (the #969 B7
#              refresh arms swap it into a warm cache)
#   partial -> three bytes, then transfer death (exit 1)
_t=""
_prev=""
for _a in "$@"; do
    [ "$_prev" = "-o" ] && _t="$_a"
    _prev="$_a"
done
case "${FAKE_CURL_MODE:-good}" in
    good) printf '#!/bin/sh\necho "fake installer v1"\n' >"$_t" ;;
    v2) printf '#!/bin/sh\necho "fake installer v2"\n' >"$_t" ;;
    partial) printf 'par' >"$_t"; exit 1 ;;
    *) exit 1 ;;
esac
INSTCURL
    chmod +x "$INSTWORK/bin/curl"
    _inst_drive() { # $1 = FAKE_CURL_MODE; prints nothing, rc is the verdict
        (
            cd "$INSTWORK" || exit 99
            E2E_OC_VERSION=1.18.15 TMP_PROJECT="$INSTWORK/proj" \
                FAKE_CURL_MODE="$1" PATH="$INSTWORK/bin:$PATH" \
                sh -c '. "$1"; e2e_resolve_cache' _ "$INSTWORK/lib.sh" 2>/dev/null
        )
    }
    _rc=0
    _inst_drive good >/dev/null || _rc=$?
    if [ "$_rc" -eq 0 ] && [ -s "$INSTWORK/cache/install.sh" ] &&
        grep -q 'fake installer v1' "$INSTWORK/cache/install.sh"; then
        pass "installer cache: complete fetch lands atomically (good path, #485 F30)"
    else
        fail "installer cache: good-path fetch failed or wrong content (rc=$_rc, install.sh present: $([ -s "$INSTWORK/cache/install.sh" ] && echo yes))"
    fi
    # #601: the landed installer must be world-readable — mktemp
    # creates 0600 and mv preserves it; a rootless container reads the
    # cache as a subuid != the owner, and a 0600 install.sh killed the
    # suite at run.sh section 1 (observed twice on 2026-11-17).
    _ins_mode="$(stat -c %a "$INSTWORK/cache/install.sh" 2>/dev/null || echo missing)"
    [ "$_ins_mode" = "644" ] &&
        pass "installer cache: landed installer is world-readable (mktemp 0600 healed, #601)" ||
        fail "installer cache: landed installer must be mode 644, got '$_ins_mode' (#601)"
    rm -f "${INSTWORK:?}/cache/install.sh"
    _rc=0
    _inst_drive partial >/dev/null || _rc=$?
    _ins_tmp_leftover="$(find "$INSTWORK/cache" -name 'install.sh.tmp.*' 2>/dev/null || true)"
    if [ "$_rc" -ne 0 ] && [ ! -e "$INSTWORK/cache/install.sh" ] &&
        [ -z "$_ins_tmp_leftover" ]; then
        pass "installer cache: mid-transfer death leaves NO partial install.sh and no temp (#485 F30)"
    else
        fail "installer cache: partial fetch visible at the final name (rc=$_rc, install.sh: $([ -e "$INSTWORK/cache/install.sh" ] && echo left) tmp:$_ins_tmp_leftover)"
    fi
    # a zero-byte leftover from an interrupted pre-fix run refetches
    # (the -s probe, not just -f)
    : >"$INSTWORK/cache/install.sh"
    _rc=0
    _inst_drive good >/dev/null || _rc=$?
    if [ "$_rc" -eq 0 ] && grep -q 'fake installer v1' "$INSTWORK/cache/install.sh"; then
        pass "installer cache: an empty cached installer refetches (-s probe, #485 F30)"
    else
        fail "installer cache: empty cached installer treated as fresh (rc=$_rc)"
    fi
    # #601 failure arm: a chmod that cannot land 644 must remove the
    # temp (the next run refetches; nothing ever lands at the final
    # name — #628 a M1 moved the chmod before the mv) and fail loud.
    # Driven with an always-failing fake chmod ahead of the fake-curl
    # bin dir; the FAIL line is a console progress line (echo ->
    # stdout, like the neighboring fetch arms), so the drive captures
    # stdout.
    mkdir -p "$INSTWORK/bin2"
    printf '#!/bin/sh\n# fake chmod: always fails (the #601 failure-arm drive)\nexit 1\n' \
        >"$INSTWORK/bin2/chmod"
    chmod +x "$INSTWORK/bin2/chmod"
    rm -f "${INSTWORK:?}/cache/install.sh"
    _rc=0
    (
        cd "$INSTWORK" || exit 99
        E2E_OC_VERSION=1.18.15 TMP_PROJECT="$INSTWORK/proj" \
            FAKE_CURL_MODE=good PATH="$INSTWORK/bin2:$INSTWORK/bin:$PATH" \
            sh -c '. "$1"; e2e_resolve_cache' _ "$INSTWORK/lib.sh" \
            >"$INSTWORK/chmod-fail.out" 2>/dev/null
    ) || _rc=$?
    _ins_tmp2="$(find "$INSTWORK/cache" -name 'install.sh.tmp.*' 2>/dev/null || true)"
    if [ "$_rc" -ne 0 ] && [ ! -e "$INSTWORK/cache/install.sh" ] &&
        [ -z "$_ins_tmp2" ] &&
        grep -q 'cannot make the fetched installer readable' "$INSTWORK/chmod-fail.out"; then
        pass "installer cache: chmod failure cleans the temp and fails loud, nothing lands (#601, #628 a M1)"
    else
        fail "installer cache: chmod failure must clean the temp and fail loud (rc=$_rc, install.sh: $([ -e "$INSTWORK/cache/install.sh" ] && echo left), tmp:$_ins_tmp2)"
    fi
    # #969 B7 refresh arms: a warm cache must not pin the installer
    # bytes until eviction (CI keys are opencode-version-only,
    # restore-key prefixes re-serve stale copies) — the refresh fetches
    # to a mktemp temp and swaps on byte change, keeps the cached copy
    # under a named warning when the fetch fails (offline contract),
    # and never rewrites when upstream is unchanged.
    printf '#!/bin/sh\necho "fake installer v1"\n' >"$INSTWORK/cache/install.sh"
    chmod 644 "$INSTWORK/cache/install.sh"
    _rc=0
    _inst_drive v2 >"$INSTWORK/refresh.out" || _rc=$?
    _ref_tmp_leftover="$(find "$INSTWORK/cache" -name 'install.sh.refresh.*' 2>/dev/null || true)"
    if [ "$_rc" -eq 0 ] &&
        grep -q 'fake installer v2' "$INSTWORK/cache/install.sh" &&
        grep -q 'Refreshed the cached installer' "$INSTWORK/refresh.out" &&
        [ -z "$_ref_tmp_leftover" ]; then
        pass "installer cache: changed upstream bytes swap into the warm cache (#969 B7)"
    else
        fail "installer cache: refresh must swap changed upstream bytes into the cache (rc=$_rc, leftover: $_ref_tmp_leftover) (#969 B7)"
    fi
    printf '#!/bin/sh\necho "fake installer v1"\n' >"$INSTWORK/cache/install.sh"
    chmod 644 "$INSTWORK/cache/install.sh"
    _rc=0
    _inst_drive down >"$INSTWORK/offline.out" || _rc=$?
    _ref_tmp_leftover="$(find "$INSTWORK/cache" -name 'install.sh.refresh.*' 2>/dev/null || true)"
    if [ "$_rc" -eq 0 ] &&
        grep -q 'fake installer v1' "$INSTWORK/cache/install.sh" &&
        grep -q 'using the cached copy' "$INSTWORK/offline.out" &&
        [ -z "$_ref_tmp_leftover" ]; then
        pass "installer cache: a failed refresh keeps the cached copy under a named warning (#969 B7)"
    else
        fail "installer cache: a failed refresh must degrade to the cached copy with rc 0 (rc=$_rc, leftover: $_ref_tmp_leftover)"
    fi
    printf '#!/bin/sh\necho "fake installer v1"\n' >"$INSTWORK/cache/install.sh"
    chmod 644 "$INSTWORK/cache/install.sh"
    : >"$INSTWORK/fresh-marker" # the never-write idiom's mtime marker (agent/conventions.md "Never-write pins")
    _rc=0
    _inst_drive good >"$INSTWORK/same.out" || _rc=$?
    if [ "$_rc" -eq 0 ] &&
        [ ! "$INSTWORK/cache/install.sh" -nt "$INSTWORK/fresh-marker" ]; then
        pass "installer cache: unchanged upstream bytes never rewrite the cached copy (mtime, #969 B7)"
    else
        fail "installer cache: identical upstream bytes must not rewrite the cached copy (rc=$_rc)"
    fi
    # #969 B7 failure arm (the #601 shape on the refresh path): a chmod
    # that cannot land 644 on the refreshed temp must clean the temp
    # and fail loud, the cached copy untouched. Same fake-chmod drive
    # as the cold-fetch arm above.
    printf '#!/bin/sh\necho "fake installer v1"\n' >"$INSTWORK/cache/install.sh"
    chmod 644 "$INSTWORK/cache/install.sh"
    cp "$INSTWORK/cache/install.sh" "$INSTWORK/pre-chmodfail.install.sh"
    _rc=0
    (
        cd "$INSTWORK" || exit 99
        E2E_OC_VERSION=1.18.15 TMP_PROJECT="$INSTWORK/proj" \
            FAKE_CURL_MODE=v2 PATH="$INSTWORK/bin2:$INSTWORK/bin:$PATH" \
            sh -c '. "$1"; e2e_resolve_cache' _ "$INSTWORK/lib.sh" \
            >"$INSTWORK/refresh-chmodfail.out" 2>/dev/null
    ) || _rc=$?
    _ref_tmp3="$(find "$INSTWORK/cache" -name 'install.sh.refresh.*' 2>/dev/null || true)"
    if [ "$_rc" -ne 0 ] &&
        grep -q 'fake installer v1' "$INSTWORK/cache/install.sh" &&
        ! grep -q 'fake installer v2' "$INSTWORK/cache/install.sh" &&
        [ -z "$_ref_tmp3" ] &&
        grep -q 'cannot make the refreshed installer readable' "$INSTWORK/refresh-chmodfail.out"; then
        pass "installer cache: refresh chmod failure cleans the temp and fails loud, cache untouched (#969 B7)"
    else
        fail "installer cache: refresh chmod failure must clean the temp and fail loud (rc=$_rc, tmp:$_ref_tmp3)"
    fi
fi
rm -rf "$INSTWORK"

# --- 1.x arm extracts through temp+mv (#826 B2) ---------------------------------
# The GitHub arm used to tar-extract IN PLACE into the shared cache dir —
# concurrent `make -j e2e-all` fetches of the same version raced on the
# same $dest path and an interrupted writer left a torn binary riding the
# -x-only cache probe (the 2.x npm arm was already temp+mv). Pins: source
# pins over the EXTRACTED 1.x case block (the 2.x arm shares most shapes,
# so the range extraction is what makes these 1.x-specific), plus a
# behavioral drive of the real arm against a fake curl.
ONE_X_ARM="$(work_new_file)"
sed -n '/Downloading opencode \$ver (GitHub/,/;;/p' "$LIB" |
    sed 's/^[[:space:]]*#.*$//' >"$ONE_X_ARM"
if [ -s "$ONE_X_ARM" ] && grep -qF 'cannot extract opencode $ver tarball' "$ONE_X_ARM"; then
    pass "1.x arm block extractable (the pins below are non-vacuous)"
else
    fail "1.x arm block extractable (lib.sh shape drifted?)"
fi
check "1.x arm extracts into a temp dir (#826 B2)" \
    grep -qF 'tar -xzf "$tmp" -C "$xdir"' "$ONE_X_ARM"
check "1.x arm lands the binary with an atomic mv (#826 B2)" \
    grep -qF 'mv "$xdir/opencode" "$dest"' "$ONE_X_ARM"
# Claim audit for the fetch-function header's "every failure edge removes
# it" (#850 a B1, completion #850 b B3r): all FOUR edges count —
# download-fail (`rm -f "$tmp"`), tar-fail / mv-fail / success
# (`rm -rf "$xdir" "$tmp"` x3) — comment-stripped count over the
# extracted block; a commented-out cleanup stops counting.
_1x_rms="$(grep -cF 'rm -rf "$xdir" "$tmp"' "$ONE_X_ARM")"
_1x_rms=$((_1x_rms + $(grep -cF 'rm -f "$tmp"' "$ONE_X_ARM")))
check "1.x arm all four edges clean their temps (download/tar/mv-fail + success, #850 a B1, #850 b B3r)" \
    [ "$_1x_rms" -eq 4 ]
if grep -qF 'tar -xzf "$tmp" -C "$(dirname "$dest")"' "$ONE_X_ARM"; then
    fail "1.x arm still extracts in place into the cache dir (#826 B2)"
else
    pass "1.x arm never extracts in place into the cache dir (#826 B2)"
fi
# Behavioral drive (real arm, fake curl): happy path lands the binary via
# temp+mv with no extraction debris; a corrupt tarball fails loud with the
# named cause, touches NOTHING at $dest, and cleans temp + extraction dir.
FETCHWORK="$(work_new)" || {
    echo "e2e-sources tests: fetch-drive scratch creation failed" >&2
    exit 1
}
mkdir -p "$FETCHWORK/bin" "$FETCHWORK/payload" "$FETCHWORK/cache/opencode-1.9.9"
printf '#!/bin/sh\necho fake-opencode-1.9.9\n' >"$FETCHWORK/payload/opencode"
chmod 755 "$FETCHWORK/payload/opencode"
tar -czf "$FETCHWORK/one-x.tar.gz" -C "$FETCHWORK/payload" opencode
cat >"$FETCHWORK/bin/curl" <<'FETCHCURL'
#!/bin/sh
# fake curl: writes FAKE_TARBALL's bytes to the -o target (lib.sh puts
# -o LAST on the fetch)
_t=""
_prev=""
for _a in "$@"; do
    [ "$_prev" = "-o" ] && _t="$_a"
    _prev="$_a"
done
cat "${FAKE_TARBALL:?}" >"$_t" || exit 1
FETCHCURL
chmod +x "$FETCHWORK/bin/curl"
_1x_drive() { # $1 = tarball to serve; rc is the verdict
    (
        cd "$FETCHWORK" || exit 99
        # target set by the runner (tests/AGENTS.md, "Test sandbox (unit
        # suites)" — the extracted-block runner-variables duty, #850 a B2):
        # the fetch arm expands it in message + URL; lib.sh has no set -u
        # today, but the runner must not depend on that for the variable
        # to exist.
        FAKE_TARBALL="$1" PATH="$FETCHWORK/bin:$PATH" target=linux-x64 \
            sh -c '. "$1"; e2e_fetch_opencode 1.9.9 "$2" "$3"' _ "$LIB" \
            "$FETCHWORK/cache/opencode-1.9.9/opencode" \
            "$FETCHWORK/cache/fetch.tar.gz" 2>/dev/null
    )
}
_1x_rc=0
_1x_drive "$FETCHWORK/one-x.tar.gz" >/dev/null || _1x_rc=$?
_1x_debris="$(find "$FETCHWORK/cache" -name '*.tmp.*' 2>/dev/null || true)"
if [ "$_1x_rc" -eq 0 ] &&
    [ -x "$FETCHWORK/cache/opencode-1.9.9/opencode" ] &&
    grep -q 'fake-opencode-1.9.9' "$FETCHWORK/cache/opencode-1.9.9/opencode" &&
    [ -z "$_1x_debris" ]; then
    pass "1.x fetch: the GitHub arm lands the binary, no debris (outcome drive; the temp+mv mechanism is the source pins' claim, #826 B2/#850 a B3)"
else
    fail "1.x fetch: drive failed or debris left (rc=$_1x_rc debris=$_1x_debris) (#826 B2)"
fi
printf 'not a tarball at all' >"$FETCHWORK/bad.tar.gz"
# The happy drive legitimately landed $dest — the corrupt arm's "nothing
# at $dest" assert needs it gone first (a leftover would red the arm for
# the wrong cause).
rm -f "${FETCHWORK:?}/cache/opencode-1.9.9/opencode"
_1x_rc=0
_1x_drive "$FETCHWORK/bad.tar.gz" >"$FETCHWORK/bad.out" || _1x_rc=$?
_1x_bad_debris="$(find "$FETCHWORK/cache" -name '*.tmp.*' 2>/dev/null || true)"
if [ "$_1x_rc" -ne 0 ] &&
    [ ! -e "$FETCHWORK/cache/opencode-1.9.9/opencode" ] &&
    [ -z "$_1x_bad_debris" ] &&
    grep -qF 'cannot extract opencode 1.9.9 tarball' "$FETCHWORK/bad.out"; then
    pass "1.x fetch: a corrupt tarball fails loud, dest untouched, no debris (#826 B2)"
else
    fail "1.x fetch: corrupt-tarball arm left debris or misreported (rc=$_1x_rc debris=$_1x_bad_debris) (#826 B2)"
fi
rm -rf "$FETCHWORK"

# --- rate-limit resilience (CI crash 2026-09-25: api.github.com 60 req/h
# per IP on shared runners killed the ddev-2x job at version resolution) ---
RUN_DDEV="$(cd "$(dirname "$0")/../e2e" && pwd)/run-ddev.sh"
WF_E2E="$(cd "$(dirname "$0")/../../.github/workflows" && pwd)/test-e2e.yml"
WF_DDEV="$(cd "$(dirname "$0")/../../.github/workflows" && pwd)/test-e2e-ddev.yml"

check_live "gh_latest_tag helper exists in lib.sh" "$LIB" \
    -q '^gh_latest_tag() {'
if live_src "$LIB" | grep -q 'OPK_GH_TOKEN' &&
    live_src "$LIB" | grep -q 'Authorization: Bearer'; then
    pass "version resolution authorizes the API when a token is present"
else
    fail "version resolution authorizes the API when a token is present"
fi
if live_src "$LIB" | grep -q 'url_effective' &&
    live_src "$LIB" | grep -q '/tag/v'; then
    pass "version resolution falls back to the releases/latest redirect"
else
    fail "version resolution falls back to the releases/latest redirect"
fi
# Split from one compound sh -c row (#481 F31 sweep): the presence leg
# rides live_src, the no-bare-API-call absence leg stays raw grep
# (check_absent — the absence carve-out).
check_live "run-ddev.sh resolves ddev through gh_latest_tag" "$RUN_DDEV" \
    -q 'gh_latest_tag ddev/ddev'
check_absent "run-ddev.sh makes no bare api.github.com ddev call" "$RUN_DDEV" \
    -qF 'https://api.github.com/repos/ddev'
# Token backstop (#224 a W3, reshaped 2026-12-03): the ddev workflow
# still calls GitHub's API at run time (run-ddev.sh's gh_latest_tag
# ddev/ddev resolution) and must export the ephemeral token to those
# steps. test-e2e.yml went fully tokenless with the 2026-12-03
# releases/latest flip — its -1x lanes pin 1.19.6 statically now, and
# neither suite it runs calls api.github.com — so its leg inverts into
# the coarse "no bare API call slipped back in" net.
if live_src "$WF_DDEV" | grep -q 'OPK_GH_TOKEN: ${{ github.token }}'; then
    pass "ddev workflow exports the workflow token to its api.github.com-calling steps"
else
    fail "ddev workflow exports the workflow token to its api.github.com-calling steps"
fi
check_absent "test-e2e.yml makes no api.github.com call (tokenless since the 2026-12-03 flip)" "$WF_E2E" \
    -qF 'api.github.com'

# --- tarball temps are mktemp-random (#511, the #509 a S2 remainder) ----------
# e2e_fetch_opencode curled the release tarball to the FIXED cache name
# the caller passed — curl -o writes through a symlink planted at a
# predictable name (the exact class #509 a S2 closed for the installer
# temp, one function below). The temp is now mktemp-random off the
# caller's base, and every failure edge removes it: a dead download
# must not leave random-name debris in tests/e2e/cache (the fixed name
# self-overwrote before). run-ddev.sh's ddev tarball had the same shape
# in the same cache dir — swept with it.
check_live "e2e_fetch_opencode mktemps the tarball temp off the caller's base (#511)" "$LIB" \
    -qF 'tmp="$(mktemp "$3.tmp.XXXXXX")"'
# Order pin (#532 a S2): the mktemp must sit ABOVE the channel split —
# only then do both channels share the random temp. The presence pin
# above matches the line anywhere in the function; a refactor moving it
# into one case arm would keep every pin green while the npm channel
# silently loses the random temp. Comment-stripped, the file's
# order-pin idiom (the pin-before-resolution pin above).
_mk_ln=$(live_src "$LIB" | grep -nF 'tmp="$(mktemp "$3.tmp.XXXXXX")"' | head -1 | cut -d: -f1)
_case_ln=$(live_src "$LIB" | grep -n 'case "$ver" in' | head -1 | cut -d: -f1)
if [ -n "$_mk_ln" ] && [ -n "$_case_ln" ] && [ "$_mk_ln" -lt "$_case_ln" ]; then
    pass "tarball mktemp sits above the channel split (both channels share it, #532 a S2)"
else
    fail "tarball mktemp not above the channel split (mk line: ${_mk_ln:-missing}, case line: ${_case_ln:-missing})"
fi
check_absent "e2e_fetch_opencode never curls to the caller-fixed name (#511)" "$LIB" \
    -qF 'tmp="$3"'
check_live "run-ddev.sh mktemps the ddev tarball temp (#511 sweep)" "$RUN_DDEV" \
    -qF 'DD_TMP="$(mktemp "$DD_CACHE/ddev.tar.gz.tmp.XXXXXX")"'
check_absent "run-ddev.sh never curls to the fixed ddev.tar.gz name (#511 sweep)" "$RUN_DDEV" \
    -qF -- '-o "$DD_CACHE/ddev.tar.gz"'
# Claim audit for the comment above ("every failure edge removes it"):
# 4 cleanups — curl-fail edge (`rm -f "$DD_TMP"`), tar-fail edge, mv-fail
# edge and success path (temp+mv since #826 B2:
# `rm -rf "$DD_XDIR" "$DD_TMP"` ×3) (comment-stripped count; a
# commented-out cleanup must stop counting).
_ddt_rms=$({ live_src "$RUN_DDEV" | grep -cF 'rm -f "$DD_TMP"' || true; })
_ddt_rms=$((_ddt_rms + $(live_src "$RUN_DDEV" | grep -cF 'rm -rf "$DD_XDIR" "$DD_TMP"' || true)))
if [ "$_ddt_rms" -eq 4 ]; then
    pass "run-ddev.sh failure edges + success path all clean the ddev temp (#511 sweep)"
else
    fail "run-ddev.sh ddev temp cleanups: $_ddt_rms (expected 4)"
fi

# Behavioral drive of the real e2e_fetch_opencode against a fake curl
# (the #485 F30 pattern): a symlink planted at the FIXED cache name
# points at a canary — the fetch must never open that name (canary
# intact), land the binary, and leave no temp debris on the good AND
# the mid-transfer-death path. The fake curl's redirect follows the
# symlink exactly like the real curl -o does, so a regression to the
# fixed name clobbers the canary and the pin goes red for the reason it
# exists. GitHub 1.x channel driven; the mktemp sits above the case, so
# both channels share it (order-pinned above — #532 a S2).
TARWORK="$(work_new)" || {
    echo "e2e-sources tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$TARWORK/cache/opencode-1.18.15" "$TARWORK/bin" "$TARWORK/pkg"
printf '#!/bin/sh\necho fake-opencode\n' >"$TARWORK/pkg/opencode"
tar -czf "$TARWORK/fake.tgz" -C "$TARWORK/pkg" opencode
printf 'canary\n' >"$TARWORK/canary"
ln -s "$TARWORK/canary" "$TARWORK/cache/opencode.tar.gz"
cat >"$TARWORK/bin/curl" <<'TARCURL'
#!/bin/sh
# fake curl: the download target is the argument after -o
# (lib.sh puts -o LAST on the tarball fetches)
_t=""
_prev=""
for _a in "$@"; do
    [ "$_prev" = "-o" ] && _t="$_a"
    _prev="$_a"
done
case "${FAKE_CURL_MODE:-good}" in
    good) cat "${FAKE_TGZ:?}" >"$_t" ;;
    partial) printf 'par' >"$_t"; exit 1 ;;
    *) exit 1 ;;
esac
TARCURL
chmod +x "$TARWORK/bin/curl"
extract_func "$LIB" e2e_fetch_opencode >"$TARWORK/fn.sh"
_tar_drive() { # $1 = FAKE_CURL_MODE; prints nothing, rc is the verdict
    target=linux-x64 FAKE_CURL_MODE="$1" FAKE_TGZ="$TARWORK/fake.tgz" \
        PATH="$TARWORK/bin:$PATH" \
        sh -c '. "$1"; e2e_fetch_opencode 1.18.15 "$2" "$3"' \
        _ "$TARWORK/fn.sh" "$TARWORK/cache/opencode-1.18.15/opencode" \
        "$TARWORK/cache/opencode.tar.gz"
}
_canary_ok() { [ "$(cat "$TARWORK/canary" 2>/dev/null)" = "canary" ]; }
_tar_temps() { find "$TARWORK/cache" -name 'opencode.tar.gz.tmp.*' 2>/dev/null; }
_rc=0
_tar_drive good >/dev/null 2>&1 || _rc=$?
if [ "$_rc" -eq 0 ] && _canary_ok &&
    [ -x "$TARWORK/cache/opencode-1.18.15/opencode" ] && [ -z "$(_tar_temps)" ]; then
    pass "tarball fetch: planted symlink at the fixed name stays inert, temp cleaned (#511)"
else
    _ci=no
    _canary_ok && _ci=yes
    _bi=no
    [ -x "$TARWORK/cache/opencode-1.18.15/opencode" ] && _bi=yes
    fail "tarball fetch good path (rc=$_rc canary=$_ci bin=$_bi temps='$(_tar_temps)')"
fi
_rc=0
_tar_drive partial >/dev/null 2>&1 || _rc=$?
if [ "$_rc" -ne 0 ] && _canary_ok && [ -z "$(_tar_temps)" ]; then
    pass "tarball fetch: mid-transfer death cleans its temp, symlink untouched (#511)"
else
    _ci=no
    _canary_ok && _ci=yes
    fail "tarball fetch partial path (rc=$_rc canary=$_ci temps='$(_tar_temps)')"
fi
rm -rf "$TARWORK"

# --- git channel knob (issue #118): lib.sh must forward E2E_GIT_CHANNEL as a
# build-arg on BOTH builder paths (BuildKit + the classic setuid fallback) —
# a knob wired to only one path silently degrades the rootless suite and the
# setuid-rebuild to the distro git. The #116 unreadable-CWD fatal only existed
# on git >= 2.55: without the 'latest' leg the suite cannot see that class. ---
DOCKERFILE="$(cd "$(dirname "$0")/../e2e" && pwd)/Dockerfile"
DOCKERFILE_ROOTLESS="$(cd "$(dirname "$0")/../e2e" && pwd)/Dockerfile.rootless"
RUN_SH="$(cd "$(dirname "$0")/../e2e" && pwd)/run.sh"

check_live "lib.sh reads the E2E_GIT_CHANNEL knob (default distro)" "$LIB" \
    -q 'E2E_GIT_CHANNEL="\${E2E_GIT_CHANNEL:-distro}"'
# Guarded counts (#260, the #244 f W1 class): grep -c exits 1 on zero
# matches. This suite runs set -u only — no -e — so the bare shape
# records its FAIL rather than aborting today; the guard keeps the
# swept count family uniform if set -e ever lands here.
# Comment-strip rider (#261, the #244 g W1 class): a commented-out
# builder line stops counting; full-line comments only (#244 h W6
# residual). lib.sh is repo-internal source, same blindness class.
_git_build_args=$(live_src "$LIB" | grep -c -- '--build-arg GIT_CHANNEL' || true)
if [ "$_git_build_args" -ge 2 ]; then
    pass "git channel forwarded on both builder paths (BuildKit + classic)"
else
    fail "git channel forwarded on $_git_build_args of 2 builder paths"
fi
check_live "non-distro git channels get an image-tag suffix (cache separation)" "$LIB" \
    -q 'E2E_IMAGE="\$E2E_IMAGE-git-\$E2E_GIT_CHANNEL"'
if live_src "$DOCKERFILE" | grep -q '^ARG GIT_CHANNEL=' &&
    live_src "$DOCKERFILE_ROOTLESS" | grep -q '^ARG GIT_CHANNEL='; then
    pass "Dockerfile declares the GIT_CHANNEL build arg"
else
    fail "Dockerfile declares the GIT_CHANNEL build arg"
fi
if live_src "$DOCKERFILE" | grep -q 'ppa:git-core/ppa' &&
    live_src "$DOCKERFILE_ROOTLESS" | grep -q 'ppa:git-core/ppa'; then
    pass "both Dockerfiles upgrade via the git-core PPA on channel latest"
else
    fail "both Dockerfiles upgrade via the git-core PPA on channel latest"
fi
# The git channel pair runs as two explicit jobs (lane-naming wave
# 2026-10-23, was a matrix): stable per-leg check names for branch
# protection, and a job-level skip can no longer collapse the legs.
# The per-leg channel assignment is pinned by test-workflows.sh
# (per-job blocks); this is the presence + no-matrix pin, split from
# one compound sh -c row (#481 F31 sweep): presence legs comment-
# stripped, the no-matrix absence leg raw.
# (#285: the absence leg stays raw on purpose -- a commented forbidden
# construct SHOULD keep tripping; the absence carve-out in
# conventions.md "Source-counting pins".)
check_live "test-e2e.yml: git pair leg 'e2e-2x-git-distro' is an explicit job (issue #118)" "$WF_E2E" \
    -q 'e2e-2x-git-distro:'
check_live "test-e2e.yml: git pair leg 'e2e-2x-git-latest' is an explicit job (issue #118)" "$WF_E2E" \
    -q 'e2e-2x-git-latest:'
check_absent "test-e2e.yml: the git pair is no matrix (issue #118)" "$WF_E2E" \
    -qE 'matrix\.git|git: \[distro'
check_live "run.sh asserts the latest leg really runs PPA git" "$RUN_SH" \
    -q 'E2E_GIT_CHANNEL:-distro}" = "latest"'

# --- base image knob (auth.docker.io 504 outage 2026-10): CI pulls ubuntu
# through the Google Docker Hub mirror; local runs stay on docker.io. Same
# contract class as E2E_GIT_CHANNEL: knob in lib.sh, forwarded on BOTH
# builder paths, ARG-before-FROM in BOTH Dockerfiles, exported by BOTH
# workflow files. ---
check_live "lib.sh reads the E2E_BASE_IMAGE knob (default ubuntu:24.04)" "$LIB" \
    -q 'E2E_BASE_IMAGE="\${E2E_BASE_IMAGE:-ubuntu:24.04}"'
_base_build_args=$(live_src "$LIB" | grep -c -- '--build-arg BASE_IMAGE' || true)
if [ "$_base_build_args" -ge 2 ]; then
    pass "base image forwarded on both builder paths (BuildKit + classic)"
else
    fail "base image forwarded on $_base_build_args of 2 builder paths"
fi
if live_src "$DOCKERFILE" | grep -q '^ARG BASE_IMAGE=ubuntu:24.04' &&
    live_src "$DOCKERFILE_ROOTLESS" | grep -q '^ARG BASE_IMAGE=ubuntu:24.04'; then
    pass "both Dockerfiles pin the default base image (ARG BASE_IMAGE)"
else
    fail "both Dockerfiles pin the default base image (ARG BASE_IMAGE)"
fi
if live_src "$DOCKERFILE" | grep -q '^FROM ${BASE_IMAGE}' &&
    live_src "$DOCKERFILE_ROOTLESS" | grep -q '^FROM ${BASE_IMAGE}'; then
    pass "both Dockerfiles pull the configurable base (FROM \${BASE_IMAGE})"
else
    fail "both Dockerfiles pull the configurable base (FROM \${BASE_IMAGE})"
fi
# Order pin (#663 T5, the #224 a W6 line-number idiom): ARG must sit
# BEFORE FROM -- the two presence conjunctions above are order-blind
# (a swap keeps both green and only the e2e image build fails later:
# an ARG after FROM is unavailable to that FROM).
for _df in "$DOCKERFILE" "$DOCKERFILE_ROOTLESS"; do
    _arg_ln=$(live_src "$_df" | grep -n '^ARG BASE_IMAGE=ubuntu:24.04' | head -1 | cut -d: -f1)
    _from_ln=$(live_src "$_df" | grep -n '^FROM ${BASE_IMAGE}' | head -1 | cut -d: -f1)
    if [ -n "$_arg_ln" ] && [ -n "$_from_ln" ] && [ "$_arg_ln" -lt "$_from_ln" ]; then
        pass "$(basename "$_df"): ARG BASE_IMAGE precedes FROM (order pinned, $_arg_ln < $_from_ln)"
    else
        fail "$(basename "$_df"): ARG/FROM order violated (arg: ${_arg_ln:-missing}, from: ${_from_ln:-missing})"
    fi
done
if live_src "$WF_E2E" | grep -q 'E2E_BASE_IMAGE: mirror.gcr.io/library/ubuntu:24.04' &&
    live_src "$WF_DDEV" | grep -q 'E2E_BASE_IMAGE: mirror.gcr.io/library/ubuntu:24.04'; then
    pass "workflows export the mirror base image to the e2e steps"
else
    fail "workflows export the mirror base image to the e2e steps"
fi

# --- per-worktree container names (issue #366): two checkouts running the
# SAME suite on one docker daemon shared the fixed container name — the
# second start's rm -f tore the first run's container down mid-suite
# (rc 137 + cross-run red checks). lib.sh now suffixes E2E_CONTAINER with
# a slug of the checkout path at source time; the runners must PASS an
# exported E2E_CONTAINER through instead of clobbering it before lib.sh
# reads the env (the pre-fix hardcode silently killed the override). ---
RUN_ROOTLESS="$(cd "$(dirname "$0")/../e2e" && pwd)/run-docker-rootless.sh"

# Comment-stripped (a commented-out assignment must not satisfy the pin).
if live_src "$LIB" |
    grep -q 'E2E_CONTAINER="\$E2E_CONTAINER-$(e2e_worktree_suffix)"'; then
    pass "lib.sh appends the worktree suffix to E2E_CONTAINER at source time"
else
    fail "lib.sh lost the worktree-suffix assignment on E2E_CONTAINER"
fi
check_live "e2e_worktree_suffix helper exists in lib.sh" "$LIB" \
    -q '^e2e_worktree_suffix() {'
if live_src "$RUN_SH" | grep -q 'E2E_CONTAINER:-opencode-e2e-test}"' &&
    live_src "$RUN_ROOTLESS" | grep -q 'E2E_CONTAINER:-opencode-e2e-rootless-test}"' &&
    live_src "$RUN_DDEV" | grep -q 'E2E_CONTAINER:-opencode-e2e-ddev-test}"'; then
    pass "per-suite base names stay distinct (the suites stay disjoint)"
else
    fail "per-suite base names stay distinct (the suites stay disjoint)"
fi
# Passthrough count, comment-stripped: all three runners must read the
# env, not clobber it (guarded count — grep-in-pipe cannot trip set -e).
_pwc=0
for _r in "$RUN_SH" "$RUN_ROOTLESS" "$RUN_DDEV"; do
    if live_src "$_r" | grep -q 'E2E_CONTAINER="\${E2E_CONTAINER:-'; then
        _pwc=$((_pwc + 1))
    fi
done
if [ "$_pwc" -eq 3 ]; then
    pass "all three runners pass an exported E2E_CONTAINER through (issue #366)"
else
    fail "E2E_CONTAINER passthrough present in only $_pwc of 3 runners"
fi
# The effective name must be visible at container start (incident aid:
# with two same-suite runs the log must show which run owns which
# container). Comment-stripped likewise.
if live_src "$LIB" | grep -q 'echo "  container: \$E2E_CONTAINER'; then
    pass "e2e_start_container prints the effective container name"
else
    fail "e2e_start_container does not print the effective container name"
fi

# Behavioral: the slug itself (pure tr/sed, no fakes). Deterministic per
# checkout, discriminating between checkouts, and a valid docker name
# component (the leading '/' slugs away, so the first char stays alnum).
# Example paths only (/tmp/example/...) — the sandbox policy forbids real
# project-tree literals inside unit suites, and a real path here invites a
# later session to reuse it for something destructive.
WTWORK="$(work_new)" || {
    echo "e2e-sources tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
extract_func "$LIB" e2e_worktree_suffix >"$WTWORK/fn.sh"
_wts() {
    REPO_DIR="$1" sh -c '. "$1"; e2e_worktree_suffix' _ "$WTWORK/fn.sh"
}
_wt1=$(_wts /tmp/example/opencode-permissions-kit/repo)
_wt2=$(_wts /tmp/example/opencode-permissions-kit/repo-kasantra)
assert_eq "suffix slugs the checkout path deterministically" \
    "tmp-example-opencode-permissions-kit-repo" "$_wt1"
if [ "$(_wts /tmp/example/opencode-permissions-kit/repo)" = "$_wt1" ]; then
    pass "suffix is stable across calls (same worktree -> same name)"
else
    fail "suffix unstable across calls"
fi
if [ -n "$_wt2" ] && [ "$_wt2" != "$_wt1" ]; then
    pass "suffix discriminates two worktrees"
else
    fail "suffix does not discriminate worktrees (got: '$_wt1' / '$_wt2')"
fi
if printf '%s' "$_wt1" | grep -qE '^[a-zA-Z0-9][a-zA-Z0-9-]*$'; then
    pass "suffix is a valid docker name component (alnum start, no foreign chars)"
else
    fail "suffix is not a valid docker name component: '$_wt1'"
fi
rm -rf "$WTWORK"

# --- lib.sh cleanup traps (#287 a S2 / b S3, reapplied per #289) ----------------
# e2e lib.sh is outside trap_scan's unit-suite floor, so its signal
# arms ride unpinned without this: the EXIT trap alone let an untrapped
# fatal signal kill the runner and leak the host-side TMP_PROJECT.
# Comment-strip rider on both counts (the source-counting convention):
# a commented-out trap must not satisfy the pin.
_LTRAP_EXIT=$(live_src "$LIB" | grep -c '^trap e2e_cleanup EXIT$' || true)
_LTRAP_SIG=$(live_src "$LIB" | grep -cF "trap 'trap - EXIT INT TERM; e2e_cleanup; exit 1' INT TERM" || true)
if [ "$_LTRAP_EXIT" = 1 ] && [ "$_LTRAP_SIG" = 1 ]; then
    pass "lib.sh: cleanup on EXIT plus self-disarming signal arms (INT TERM, exit 1)"
else
    fail "lib.sh cleanup traps: EXIT=$_LTRAP_EXIT signal=$_LTRAP_SIG (expected 1/1)"
fi

# --- outage-wave build knobs (2026-11-11; pins owed by issue #467) ------------
# Comment-strip riders on every count (the source-counting convention):
# a commented-out knob must stop counting.

# E2E_BUILD_NETWORK (CI exports 'host' in all 7 lanes, pinned in
# test-workflows.sh): the default, the banner print, and forwarding on
# BOTH builder paths — the classic-builder fallback (DOCKER_BUILDKIT=0,
# the setuid-quirk arm) losing the forwarding would silently rebuild on
# the flaky bridge in exactly the runs that hit the quirk.
_BN_DEFAULT=$(live_src "$LIB" | grep -cF 'E2E_BUILD_NETWORK="${E2E_BUILD_NETWORK:-}"' || true)
_BN_FWD=$(live_src "$LIB" | grep -cF -- '--network "$E2E_BUILD_NETWORK"' || true)
_BN_BANNER=$(live_src "$LIB" | grep -cF 'build network: ${E2E_BUILD_NETWORK:-docker default bridge}' || true)
if [ "$_BN_DEFAULT" = 1 ] && [ "$_BN_FWD" = 2 ] && [ "$_BN_BANNER" = 1 ]; then
    pass "lib.sh: E2E_BUILD_NETWORK default + banner + both builder paths forward it"
else
    fail "lib.sh E2E_BUILD_NETWORK: default=$_BN_DEFAULT fwd=$_BN_FWD (want 2), banner=$_BN_BANNER"
fi

# E2E_APT_ARCHIVE_MIRROR — pinned AS-IS (issue #467 offered pin-or-drop):
# CI no longer exports it (the resolver battery superseded the Azure
# mirror route), but it stays a working local operator escape for
# Azure-adjacent runners — the machinery must not rot silently: lib.sh
# forwards the build-arg on both paths, and both Dockerfiles rewrite
# the apt sources only when it is set.
E2E_DIR="$(dirname "$LIB")"
_AM_FWD=$(live_src "$LIB" | grep -cF -- '--build-arg APT_ARCHIVE_MIRROR="$E2E_APT_ARCHIVE_MIRROR"' || true)
if [ "$_AM_FWD" = 2 ]; then
    pass "lib.sh: APT_ARCHIVE_MIRROR build-arg forwarded on both builder paths"
else
    fail "lib.sh APT_ARCHIVE_MIRROR forwarding sites: $_AM_FWD (expected 2)"
fi
for _df in "$E2E_DIR/Dockerfile" "$E2E_DIR/Dockerfile.rootless"; do
    _am_arg=$(live_src "$_df" | grep -c '^ARG APT_ARCHIVE_MIRROR=""$' || true)
    _am_sed=$(live_src "$_df" | grep -cF 's|archive.ubuntu.com|${APT_ARCHIVE_MIRROR}|g' || true)
    if [ "$_am_arg" = 1 ] && [ "$_am_sed" -ge 1 ]; then
        pass "$(basename "$_df"): conditional archive-mirror rewrite (ARG + sed, gated on non-empty)"
    else
        fail "$(basename "$_df") archive-mirror machinery: ARG=$_am_arg sed=$_am_sed"
    fi
done

# The CONTRACT text must not regress to the stale CI claim (#937 B2): the
# Dockerfiles and lib.sh once said CI points apt at the Azure mirror —
# CI does not set it (the resolver battery superseded that route); the
# knob is a deliberate local operator escape (#467). Raw absence pins
# (check_absent never strips): a commented-out stale claim must still
# count as present. The TRUE contract sentence lives in comments, so a
# presence pin over it would need the rider-inversion registration —
# declined under the pin-cost budget for this LOW finding; the absence
# legs carry the regression guard alone.
for _af in "$E2E_DIR/Dockerfile" "$E2E_DIR/Dockerfile.rootless" "$LIB"; do
    check_absent "$(basename "$_af"): no stale CI-sets-the-mirror claim (#937 B2)" \
        "$_af" -E 'CI (points apt at|sets) .*zure'
done

# --- skip accounting + strict lever (issue #480: F3/F33/F34/F35) ---------------
# The E2E_STRICT lever (every e2e lane's dispatch input, pinned in
# test-workflows.sh) turns counted skips into failures — it only works
# when every skip site routes through lib.sh's skip(). A hand-incremented
# tally next to a custom SKIP echo is invisible to the lever AND drifts
# from the detail lines printed. Raw absence pins (a commented-out
# forbidden line still trips, the documented semantics) plus positive
# controls on lib.sh so nothing passes vacuously.
for _r in "$RUN_SH" "$RUN_ROOTLESS" "$RUN_DDEV"; do
    check_absent "$(basename "$_r"): no hand-incremented skip tally (all skips via skip(), #480 F3)" \
        "$_r" -F -- 'skipped=$((skipped'
    check_absent "$(basename "$_r"): no uncounted 'skipped:' echo line (#480 F35)" \
        "$_r" -F -- 'echo "  skipped:'
    check_absent "$(basename "$_r"): no rc leg measured behind a tee pipe (dash rc is tee's, #480 F34)" \
        "$_r" -nE '\| *tee [^|]*; *test *\$\?'
done
check_live "lib.sh skip() owns the skip tally (the lever's anchor, #480 F3)" "$LIB" \
    -qF 'skipped=$((skipped + 1))'
check_live "lib.sh skip() escalates to a failure under E2E_STRICT=1" "$LIB" \
    -qF '[ "${E2E_STRICT:-0}" = "1" ]'

# Double-count window (issue #480 F33): one failed event = one failure.
# The pre-fix shape incremented the tally before AND after the log dump
# (2-3 lines apart); genuinely separate failures always sit farther
# apart (an exit/fi and the next guard between them). Positive control:
# the pattern matches run-ddev.sh's 19 live increments (verified in the
# wave), so the pin cannot pass vacuously at zero.
_dc_sites=""
for _r in "$RUN_SH" "$RUN_ROOTLESS" "$RUN_DDEV"; do
    _hits="$(awk '/failures=\$\(\(failures \+ 1\)\)/ { if (_p && NR - _p < 4) print _p ":" NR; _p = NR }' "$_r")"
    [ -n "$_hits" ] && _dc_sites="$_dc_sites $(basename "$_r"):$_hits"
done
if [ -z "$_dc_sites" ]; then
    pass "runners: no failure tally incremented twice within one event window (#480 F33)"
else
    fail "failure tallies double-counted (two increments < 4 lines apart):$_dc_sites"
fi
# Vacuous-pass control (#494 a F3): the window pin consumes the awk in a
# $( ) — empty output (pattern regression, quoting slip) would pass at
# zero forever. This arm proves the SAME pattern still sees run-ddev.sh's
# live increments, so a zero-match window result means "clean", not
# "blind".
check "double-count pattern still matches live increments (vacuous-pass control, #494 a F3)" \
    awk '/failures=\$\(\(failures \+ 1\)\)/ { n++ } END { exit !(n >= 1) }' "$RUN_DDEV"

# --- base-image build retry (mirror.gcr.io 429 rate-limit flakes,
# 2026-12): the e2e image build is the suites' registry flake point — a
# 429 on the base image's metadata HEAD killed whole CI suites at
# "load metadata" before a single check ran, and the manual restart
# always fixed them. The e2e_docker_build wrapper automates exactly that
# restart; both builder paths route through it. Pins: construct presence
# rides check_live, the retry mechanics ride a behavioral drive over a
# fake docker + fake sleep — the WRAPPER's only externals; the whole-lib
# sourcing reaches further host-tail tools (readlink/dirname/tr/sed at
# source, teardown externals at the EXIT trap), all resolving on the
# controlled PATH's host tail per tests/AGENTS.md. ---

check_live "build retry knob defaults to 3 retries" "$LIB" \
    -qF 'E2E_BUILD_RETRIES="${E2E_BUILD_RETRIES:-3}"'
check_live "a non-integer E2E_BUILD_RETRIES refuses loud at source" "$LIB" \
    -qF 'E2E_BUILD_RETRIES must be a non-negative integer'
check_live "e2e_docker_build helper exists" "$LIB" \
    -q '^e2e_docker_build() {'
check_live "default builder path routes through the retry wrapper" "$LIB" \
    -qF 'e2e_docker_build ""'
check_live "classic-builder rebuild routes through the retry wrapper" "$LIB" \
    -qF 'e2e_docker_build "0"'
check_live "exhausted retries fail loud with the retry count named" "$LIB" \
    -qF 'docker build failed after'

RETRYWORK="$(work_new)" || {
    echo "e2e-sources tests: retry-drive scratch creation failed" >&2
    exit 1
}
mkdir -p "$RETRYWORK/bin"
cat >"$RETRYWORK/bin/docker" <<'RETRYDOCKER'
#!/bin/sh
# fake docker: only the `build` subcommand is instrumented — it fails
# while the DOCKER_FAILS_LEFT file holds a count > 0 (decrementing per
# call), then succeeds, and every build invocation appends to the calls
# log. Everything else passes through as success: sourcing lib.sh
# installs an EXIT trap whose cleanup fires `docker rm -f` — and, on
# failing arms, the best-effort `docker cp` dump — inside this drive
# child; neither is a build, and the drive must not count either.
[ "$1" = "build" ] || exit 0
echo call >>"$DOCKER_CALLS"
_left="$(cat "$DOCKER_FAILS_LEFT")"
if [ "$_left" -gt 0 ]; then
    printf '%s\n' "$((_left - 1))" >"$DOCKER_FAILS_LEFT"
    echo "toomanyrequests: 429 (fake)" >&2
    exit 1
fi
exit 0
RETRYDOCKER
cat >"$RETRYWORK/bin/sleep" <<'RETRYSTAT'
#!/bin/sh
# fake sleep: records the requested delay instead of waiting — the
# wrapper's backoff schedule is the assertion, not the wait.
echo "$1" >>"$SLEEPS"
RETRYSTAT
chmod +x "$RETRYWORK/bin/docker" "$RETRYWORK/bin/sleep"

_retry_drive() { # $1 = initial docker failures, $2 = E2E_BUILD_RETRIES
    (
        cd "$RETRYWORK" || exit 99
        : >calls
        : >sleeps
        echo "$1" >fails
        DOCKER_FAILS_LEFT="$RETRYWORK/fails" DOCKER_CALLS="$RETRYWORK/calls" \
            SLEEPS="$RETRYWORK/sleeps" E2E_BUILD_RETRIES="$2" \
            PATH="$RETRYWORK/bin:$PATH" \
            sh -c '. "$1"; e2e_docker_build "" build -t retryprobe .' _ "$LIB"
    )
}

# Recover arm: two flakes then success recovers — exactly 3 attempts,
# backoff grew 15s -> 30s, and the retries are visible on stdout (a
# silent hammer would hide a broken build from the log reader).
_rc=0
_retry_drive 2 3 >"$RETRYWORK/recover.out" 2>/dev/null || _rc=$?
_calls="$(grep -c call "$RETRYWORK/calls")"
_sleeps="$(tr '\n' ',' <"$RETRYWORK/sleeps")"
if [ "$_rc" -eq 0 ] &&
    [ "$_calls" -eq 3 ] &&
    [ "$_sleeps" = "15,30," ] &&
    grep -qF 'retrying in 15s' "$RETRYWORK/recover.out" &&
    grep -qF 'retrying in 30s' "$RETRYWORK/recover.out"; then
    pass "build retry: 2 flakes then success recovers (3 attempts, backoff 15s/30s, retries visible)"
else
    fail "build retry: recover leg wrong (rc=$_rc calls=$_calls sleeps=$_sleeps)"
fi

# Exhaust arm: retries are spent loud — rc != 0 after exactly max
# attempts (2 retries -> 3 attempts), backoff before attempts 2 and 3
# only (no sleep, no promise after the final failure), and the note
# denominator carries the computed max.
_rc=0
_retry_drive 99 2 >"$RETRYWORK/exhaust.out" 2>/dev/null || _rc=$?
_calls="$(grep -c call "$RETRYWORK/calls")"
_sleeps="$(tr '\n' ',' <"$RETRYWORK/sleeps")"
if [ "$_rc" -ne 0 ] &&
    [ "$_calls" -eq 3 ] &&
    [ "$_sleeps" = "15,30," ] &&
    grep -qF 'attempt 2/3' "$RETRYWORK/exhaust.out" &&
    ! grep -qF 'attempt 3/3' "$RETRYWORK/exhaust.out"; then
    pass "build retry: exhausted retries fail loud after exactly max attempts"
else
    fail "build retry: exhaust leg wrong (rc=$_rc calls=$_calls sleeps=$_sleeps)"
fi

# Disable arm: E2E_BUILD_RETRIES=0 is one attempt, no backoff — the
# pre-wrapper behavior stays reachable.
_rc=0
_retry_drive 99 0 >"$RETRYWORK/off.out" 2>/dev/null || _rc=$?
_calls="$(grep -c call "$RETRYWORK/calls")"
if [ "$_rc" -ne 0 ] &&
    [ "$_calls" -eq 1 ] &&
    [ ! -s "$RETRYWORK/sleeps" ]; then
    pass "build retry: E2E_BUILD_RETRIES=0 disables the loop (one attempt, no backoff)"
else
    fail "build retry: disable leg wrong (rc=$_rc calls=$_calls)"
fi

echo ""
if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All e2e binary source tests passed.$NC"
exit 0
