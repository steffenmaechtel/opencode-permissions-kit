#!/bin/sh
# test-format-gate.sh -- pins for the shfmt format gate (issue #255
# stage 0a). The gate itself lives in `make lint`; this suite pins its
# load-bearing properties so regressions fail loud:
#
#   1. Version pin consistency: the Makefile SHFMT_VERSION and the
#      check-host.sh SHFMT_PINNED literal must be the same version --
#      two literals drift silently otherwise. The HOST's shfmt must
#      match too (the gate refuses other versions; this suite runs
#      under the same pin).
#   2. EditorConfig equivalence: .editorconfig and the gate flags
#      (-ln dash -i 4 -ci) must produce byte-identical formatting.
#      Pinned by formatting the same misformatted probe twice (once
#      bare/editorconfig-driven, once flags-driven) and comparing.
#      This is the class that bit during adoption: a brace glob
#      ([*.{sh}]) silently matched nothing and bare shfmt fell back
#      to tabs.
#   3. Gate discrimination: a deliberately misformatted probe IS
#      listed by `shfmt -l` under both configuration paths -- a gate
#      that cannot go red protects nothing.
#   4. The committed tree is clean under both paths (bare -l and
#      flags -l over the gate scope list are empty) -- the same
#      assertion `make lint` makes, executed the way the suite
#      observes it.
#   5. install-shfmt (B1/B2 + review b D1/D2/D5/D7 + review c
#      F1/F2/F3): fails loud on a modeled broken transfer (partial
#      bytes + invocation marker, rc 22), downloads atomically (an
#      existing install survives), lands in SHFMT_BIN_DIR positively
#      (succeeding stub: redirect + version probe + age-guarded sweep
#      -- stale orphan gone, fresh temp kept), the recipe's curl
#      invocation shape is pinned (fail-stub argv model), and
#      set-but-empty SHFMT_BIN_DIR fails at the mkdir edge (marker
#      absent). #1176: the temp is mktemp-random with two [ -L ]
#      rechecks (structural), and a stub-planted mid-fetch symlink at
#      the temp name is refused with the victim intact (behavioral).
#      Scratch joins the trap.
#   6. shellmetrics download integrity (#572 B3): the marker-extracted
#      fetch+verify block from scripts/shellmetrics.sh runs under a
#      controlled PATH (curl stub + real externals) -- a well-formed
#      but wrong artifact is refused before execution, a matching
#      digest installs atomically, a poisoned cache dies loud and is
#      removed, and the SM_SHA256 pin literal is well-formed.
#      #1176: mktemp-random temp + [ -L ] rechecks pinned structurally,
#      with the same stub-planted symlink refusal arm as section 5.
#   7. install-shellcheck (#1269): the pinned 0.9.0 tarball toolchain
#      of the CI gate job -- fail-loud on a broken transfer, the digest
#      gate fires before any extraction (F28), a digest-matching cached
#      tarball installs with NO network call (the #867 warm-cache
#      model), the binary lands in SHELLCHECK_BIN_DIR through a real
#      tar extraction + probe + age-guarded sweep (the section 5 arms,
#      tarball shape), and the platform/URL/brew-refusal shape pins
#      cover every host including darwin/arm64.
#
# Run: sh tests/unit/test-format-gate.sh

set -u
REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$REPO_ROOT/tests/unit/lib/harness.sh"
cd "$REPO_ROOT" || exit 1

if ! command -v shfmt >/dev/null 2>&1; then
    echo "  error  shfmt is not installed -- run tests/check-host.sh"
    exit 1
fi

# Derived at run time (review a B3/C8 + b E1 + c G1, #301): flags and
# scope come from the Makefile, the single source the gate itself
# uses. The FLAGS extraction carries a documented fallback (keeps the
# discrimination/equivalence pins runnable; the drift itself is the
# recorded failure). A SCOPE failure ABORTS below -- the tree checks
# are meaningless without a scope, and a path-less `shfmt -l` reads
# stdin (a hang in interactive runs). --no-print-directory is capture
# armor: a -w-carrying parent make (release.sh runs `make -C`, the pin
# below) must not leak directory lines into the scope list.
SHFMT_FLAGS="$(sed -n 's/^SHFMT_FLAGS = //p' Makefile | head -1)"
if [ -n "$SHFMT_FLAGS" ]; then
    pass "gate flags derived from the Makefile (SHFMT_FLAGS)"
else
    fail "SHFMT_FLAGS literal not extractable from Makefile"
    SHFMT_FLAGS="-ln dash -i 4 -ci"
fi
_gs_rc=0
GATE_SCOPE="$(make -s --no-print-directory fmt-scope)" || _gs_rc=$?
if [ "$_gs_rc" -eq 0 ] && [ -n "$GATE_SCOPE" ]; then
    pass "gate scope derived from the Makefile (make fmt-scope)"
else
    fail "make fmt-scope failed (rc=$_gs_rc) or returned an empty scope"
    echo "  error  aborting: the sections below need the scope (G1)"
    exit 1
fi
# git-less halving (review b D9): a checkout without .git makes
# git ls-files return empty inside the Makefile -- the scope must
# still carry its tests half.
if printf '%s\n' "$GATE_SCOPE" | grep -q 'tests/'; then
    pass "gate scope carries the tests half (not git-less-halved)"
else
    fail "gate scope lost its tests half (git-less checkout shape?)"
fi

# release.sh:236 runs `make -C "$REPO" test check-version`; -C implies
# -w and the flag rides MAKEFLAGS into every sub-make -- an unarmored
# capture swallows the Entering/Leaving lines (the 2026-10 release red).
# Leg 1: the capture's flag must WIN over env -w. Leg 2: the flag stays
# on the capture line (a dropped flag is invisible in the CI shape).
_scope_w="$(MAKEFLAGS=-w make -s --no-print-directory fmt-scope)"
if [ "$_scope_w" = "$GATE_SCOPE" ] &&
    sed -n '/^GATE_SCOPE=/p' tests/unit/test-format-gate.sh |
    grep -q -- '--no-print-directory'; then
    pass "gate scope capture survives a -w-carrying make (no print-directory leak)"
else
    fail "print-directory leak: capture armor broken (flag dropped or no longer wins over env -w)"
    printf '%s\n' "${_scope_w:-<empty scope>}" | head -4 | sed 's/^/        /'
fi

# --- 1. version pin consistency ------------------------------------------------
_ver_make="$(sed -n 's/^SHFMT_VERSION = //p' Makefile | head -1)"
_ver_hostpin="$(sed -n 's/^SHFMT_PINNED="//p' tests/check-host.sh | head -1 | sed 's/"$//')"
_ver_running="$(shfmt --version 2>/dev/null)"

if [ -n "$_ver_make" ] && [ -n "$_ver_hostpin" ] &&
    [ "v$_ver_make" = "$_ver_hostpin" ]; then
    pass "Makefile SHFMT_VERSION and check-host.sh pin agree (v$_ver_make)"
else
    fail "version pin drift: Makefile='$_ver_make' check-host='$_ver_hostpin'"
fi
if [ "$_ver_running" = "v$_ver_make" ]; then
    pass "installed shfmt is the pinned version ($_ver_running)"
else
    fail "installed shfmt is '$_ver_running', pin is 'v$_ver_make' (make install-shfmt)"
fi

# --- 2+3. editorconfig equivalence + discrimination (scratch probe) -------------
# Loud scratch guard (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new must abort instead of degenerating fixture writes.
# The post-hoc D4 check below stays as belt-and-suspenders.
_scratch="$(work_new)" || {
    echo "format gate: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
if [ ! -d "$_scratch" ]; then
    echo "  error  scratch setup failed (work_new) -- aborting (D4 guard)"
    exit 1
fi

# The probe violates every gate dimension (review a C8, #301 — carry
# the axes a flags/editorconfig drift would change): tab indent,
# unindented case arms, compact case-pattern pipes, semicolon-joined
# statements, and a spaced redirect (`> f` — sensitive to
# space_redirects).
printf '#!/bin/sh\ncase "$1" in\na|b) echo one; echo two ;;\nesac\n\tif [ -n "$1" ]; then X=1; Y=2; fi\necho hi > probe.out\n' >"$_scratch/probe.sh"

# the repo .editorconfig must reach the probe: a copy sits next to it
# (root=true keeps parent lookups out of the scratch dir)
cp .editorconfig "$_scratch/.editorconfig"

_bad_flags="$(shfmt -l $SHFMT_FLAGS "$_scratch/probe.sh" 2>&1)"
_bad_bare="$(shfmt -l "$_scratch/probe.sh" 2>&1)"
if [ -n "$_bad_flags" ] && [ -n "$_bad_bare" ]; then
    pass "gate discriminates: misformatted probe listed (flags AND editorconfig)"
else
    fail "gate blind: probe not listed (flags='$_bad_flags' bare='$_bad_bare')"
fi

mkdir "$_scratch/a" "$_scratch/b"
cp "$_scratch/probe.sh" "$_scratch/a/probe.sh"
cp "$_scratch/probe.sh" "$_scratch/b/probe.sh"
cp .editorconfig "$_scratch/a/.editorconfig"
cp .editorconfig "$_scratch/b/.editorconfig"
shfmt -w $SHFMT_FLAGS "$_scratch/a/probe.sh"
shfmt -w "$_scratch/b/probe.sh"
if cmp -s "$_scratch/a/probe.sh" "$_scratch/b/probe.sh"; then
    pass "editorconfig and gate flags format byte-identically"
else
    fail "editorconfig/flags formatting differs:"
    diff -u "$_scratch/a/probe.sh" "$_scratch/b/probe.sh" | sed 's/^/        /'
fi

# --- 4. the committed tree is clean under both paths ------------------------------
# Parse errors surface on STDERR with an empty stdout list (rc 1 either
# way -- the stream is the only discriminator); the gate keys on that,
# so this suite does too: stderr non-empty in scope = fail, not pass.
# shellcheck disable=SC2086 -- GATE_SCOPE is a newline list of
# space-free repo paths, word-split on purpose.
_err_flags="$(shfmt -l $SHFMT_FLAGS $GATE_SCOPE 2>&1 >/dev/null)"
if [ -z "$_err_flags" ]; then
    pass "gate scope parses clean (no shfmt stderr)"
else
    fail "shfmt parse error(s) in scope:"
    printf '%s\n' "$_err_flags" | sed 's/^/        /'
fi
# The parse-error arm itself discriminates (L1: a broken file must not
# pass the gate silently -- probed on a scratch file, never the tree).
printf '#!/bin/sh\necho "unterminated\n' >"$_scratch/broken.sh"
_pe_err="$(shfmt -l $SHFMT_FLAGS "$_scratch/broken.sh" 2>&1 >/dev/null)"
_pe_out="$(shfmt -l $SHFMT_FLAGS "$_scratch/broken.sh" 2>/dev/null)"
if [ -n "$_pe_err" ] && [ -z "$_pe_out" ]; then
    pass "parse errors land on stderr with an empty list (gate goes red)"
else
    fail "parse-error observability drifted (stderr='$_pe_err' stdout='$_pe_out')"
fi
# shellcheck disable=SC2086
_err_bare="$(shfmt -l $GATE_SCOPE 2>&1 >/dev/null)"
if [ -z "$_err_bare" ]; then
    pass "gate scope parses clean under bare shfmt too"
else
    fail "bare shfmt parse error(s) in scope:"
    printf '%s\n' "$_err_bare" | sed 's/^/        /'
fi
# shellcheck disable=SC2086
_dirty_flags="$(shfmt -l $SHFMT_FLAGS $GATE_SCOPE 2>/dev/null)"
if [ -z "$_dirty_flags" ]; then
    pass "gate scope is canonically formatted (flags run clean)"
else
    fail "files differ from canonical format:"
    printf '%s\n' "$_dirty_flags" | sed 's/^/        /'
fi
# shellcheck disable=SC2086
_dirty_bare="$(shfmt -l $GATE_SCOPE 2>/dev/null)"
if [ -z "$_dirty_bare" ]; then
    pass "gate scope is clean under bare shfmt too (editorconfig agrees)"
else
    fail "bare shfmt lists files (.editorconfig vs flags drift):"
    printf '%s\n' "$_dirty_bare" | sed 's/^/        /'
fi

# --- 5. install-shfmt fails loud, atomically, and into the override dir
# (B1/B2 + review b D1/D2/D5/D7, #301) -------------------------------------------
# The failure stub MODELS the broken transfer (review b D1: writing
# garbage to the -o target before failing -- a non-atomic recipe that
# writes the destination directly must break the survival rider), the
# success stub proves the SHFMT_BIN_DIR destination redirect positively
# (review b D2: failure-path assertions alone cannot), a stale
# .shfmt.tmp.* orphan is swept by a successful run (review b D7), and
# the scratch dir registers with the work registry (#395; review b D5
# made it trap-covered). No network anywhere.
_isf="$(work_new)" || {
    echo "format gate: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
if [ -d "$_isf" ]; then
    mkdir -p "$_isf/bin"
    # failing curl: resolves the -o target order-independently (the
    # #867 retry flags moved the target out of argv position $3 -- a
    # positional stub would scatter garbage into the cwd unnoticed);
    # writes garbage to the -o target before failing -- a non-atomic
    # recipe that writes the destination directly must break the
    # survival rider (review b D1); records its own invocation (F2
    # discriminates WHERE a run failed)
    cat >"$_isf/curl" <<'ISFCURL'
#!/bin/sh
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
printf garbage >"$_out"
touch "$0.ran"
exit 22
ISFCURL
    chmod +x "$_isf/curl"
    # a pre-existing "install" for the B2 rider -- it must survive untouched
    printf '#!/bin/sh\necho v3.14.1\n' >"$_isf/bin/shfmt"
    chmod +x "$_isf/bin/shfmt"
    PATH="$_isf:$PATH" SHFMT_BIN_DIR="$_isf/bin" make install-shfmt >/dev/null 2>&1
    _isf_rc=$?
    if [ "$_isf_rc" -ne 0 ]; then
        pass "install-shfmt exits non-zero when the download fails (fail-loud)"
    else
        fail "install-shfmt swallowed the download failure (rc 0)"
    fi
    _isf_tmp="$(find "$_isf/bin" -name '.shfmt.tmp.*' 2>/dev/null || true)"
    if [ -z "$_isf_tmp" ]; then
        pass "failed install leaves no temp garbage behind"
    else
        fail "failed install left temp file(s): $_isf_tmp"
    fi
    if [ "$("$_isf/bin/shfmt" 2>/dev/null)" = "v3.14.1" ]; then
        pass "existing install survives a failed re-download (atomic, B2)"
    else
        fail "failed re-download damaged the existing shfmt (non-atomic recipe?)"
    fi
    # positive arm (review b D2): a succeeding stub (its own PATH dir --
    # the recipe resolves plain `curl`) downloads a working "shfmt"; the
    # recipe must run it through the digest gate (#485 F28: the stub's
    # own digest is passed as the platform's SHFMT_SHA256_* override --
    # plain make variables, so the command line wins over the file pin
    # without weakening the real gate) and the --version probe, and
    # install it INTO the override dir; a stale .shfmt.tmp.* orphan
    # there must be swept (review b D7).
    _isf_plat=""
    case "$(uname -s)/$(uname -m)" in
        Linux/x86_64) _isf_plat=linux_amd64 ;;
        Linux/aarch64) _isf_plat=linux_arm64 ;;
        Darwin/x86_64) _isf_plat=darwin_amd64 ;;
        Darwin/arm64) _isf_plat=darwin_arm64 ;;
    esac
    mkdir -p "$_isf/okstub" "$_isf/okbin"
    cat >"$_isf/okstub/curl" <<'OKSTUB'
#!/bin/sh
# order-independent -o resolution (see the fail stub above, #867)
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
printf '#!/bin/sh\necho v9.9.9-stub\n' >"$_out"
exit 0
OKSTUB
    chmod +x "$_isf/okstub/curl"
    printf '#!/bin/sh\necho v9.9.9-stub\n' >"$_isf/okstub-payload"
    if command -v sha256sum >/dev/null 2>&1; then
        _ok_sha="$(sha256sum "$_isf/okstub-payload" | awk '{print $1}')"
    else
        _ok_sha="$(shasum -a 256 "$_isf/okstub-payload" | awk '{print $1}')"
    fi
    _ok_override=""
    [ -n "$_isf_plat" ] && _ok_override="SHFMT_SHA256_${_isf_plat}=$_ok_sha"
    # the orphan is planted OLD (round c F3 made the sweep age-guarded:
    # only 30min+ temps match) -- and a FRESH in-flight temp must
    # survive it (concurrent-run safety).
    printf 'orphan\n' >"$_isf/okbin/.shfmt.tmp.99999"
    touch -t 197001010000 "$_isf/okbin/.shfmt.tmp.99999"
    printf 'in-flight\n' >"$_isf/okbin/.shfmt.tmp.$$"
    # shellcheck disable=SC2086  # _ok_override is one KEY=VALUE word (or empty)
    PATH="$_isf/okstub:$PATH" SHFMT_BIN_DIR="$_isf/okbin" make install-shfmt $_ok_override >/dev/null 2>&1
    _ok_rc=$?
    if [ "$_ok_rc" -eq 0 ] &&
        [ "$("$_isf/okbin/shfmt" 2>/dev/null)" = "v9.9.9-stub" ] &&
        [ ! -e "$_isf/okbin/.shfmt.tmp.99999" ] &&
        [ -e "$_isf/okbin/.shfmt.tmp.$$" ]; then
        pass "install lands in SHFMT_BIN_DIR, digest+version probed; stale orphan swept, fresh temp kept (F3/F28)"
    else
        fail "destination redirect/probe/sweep broken (rc=$_ok_rc bin=$("$_isf/okbin/shfmt" 2>/dev/null))"
    fi
    rm -f "${_isf:?}/okbin/.shfmt.tmp.$$"
    # F28 (#485): the digest gate must REFUSE a well-formed but wrong
    # artifact BEFORE anything is executed or installed -- the ok-curl
    # stub (a "shfmt" that happily reports v9.9.9-stub) with NO sha
    # override models exactly the compromised/corrupted release that
    # satisfies --version: the pinned digest must reject it, loudly,
    # with nothing installed and no temp left behind.
    mkdir -p "$_isf/evilbin"
    PATH="$_isf/okstub:$PATH" SHFMT_BIN_DIR="$_isf/evilbin" make install-shfmt >"$_isf/evil.log" 2>&1
    _evil_rc=$?
    _evil_tmp="$(find "$_isf/evilbin" -name '.shfmt.tmp.*' 2>/dev/null || true)"
    if [ "$_evil_rc" -ne 0 ] &&
        grep -q 'checksum mismatch' "$_isf/evil.log" &&
        [ ! -e "$_isf/evilbin/shfmt" ] &&
        [ -z "$_evil_tmp" ]; then
        pass "install-shfmt refuses a digest mismatch loudly, installs nothing (F28)"
    else
        fail "install-shfmt digest gate broken (rc=$_evil_rc installed=$([ -e "$_isf/evilbin/shfmt" ] && echo yes) tmp=$_evil_tmp)"
    fi
    # Shape pin: every platform the recipe routes to carries a pinned
    # digest -- an empty SHFMT_SHA256_* would fail every real install
    # (got != ''), but the shape pin catches the missing/deformed entry
    # at review time, not at first use.
    _n_sha="$(grep -cE '^SHFMT_SHA256_(linux|darwin)_(amd64|arm64) = [0-9a-f]{64}$' Makefile || true)"
    if [ "$_n_sha" = 4 ]; then
        pass "all four SHFMT_SHA256_* platform pins present and well-formed (F28)"
    else
        fail "SHFMT_SHA256_* platform pins: $_n_sha of 4 present/well-formed"
    fi
    # F1 (round c, #867): the stubs resolve the -o target
    # order-independently, so the shape pin holds the full curl line --
    # retry backoff included (PR #865's red was a transient failure of
    # exactly this fetch); a flag drift must be LOUD, not a silently
    # vacuous atomicity/retry pin.
    if grep -qF 'curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors -o "$$tmp"' Makefile; then
        pass "install-shfmt curl shape pinned (retry backoff + -o target)"
    else
        fail "install-shfmt curl invocation shape changed -- retry backoff or -o target drifted (#867/F1)"
    fi
    # #1176 structural: the download temp is mktemp-created in the bin
    # dir (the old $$ spelling gone), and the chmod and mv acts carry
    # the two [ -L ] rechecks guarding them (the exec between them is
    # the disclosed house residual, #1256 a S1) -- the sums-recipe /
    # rules-audit #969 B4 shape. check_live / live_src shapes over the
    # Makefile (the survivor-trap canonical for repo-internal sources);
    # the absence pin below stays raw (sanctioned absence semantics).
    check_live "install-shfmt download temp is mktemp-random (#1176)" \
        Makefile -qF 'mktemp "$$bin/.shfmt.tmp.XXXXXX"'
    _n_recheck="$(live_src Makefile | grep -cF '[ -L "$$tmp" ]')"
    if [ "$_n_recheck" = 2 ]; then
        pass "install-shfmt [ -L ] recheck count holds at 2 (#1176)"
    else
        fail "install-shfmt [ -L ] recheck count drifted: $_n_recheck of 2 (#1176)"
    fi
    if grep -qF 'shfmt.tmp.$$' Makefile; then
        fail "install-shfmt old predictable temp spelling is back (#1176 regression)"
    else
        pass "install-shfmt old predictable temp spelling absent (#1176)"
    fi
    # #867 verify-and-noop: an existing binary whose digest matches the
    # platform pin skips the download -- the CI cache-hit path. The skip
    # is DIGEST-based, never --version-based: the noop must not execute
    # the candidate (the F28 discipline carried onto the warm path).
    # Positive arm: matching digest (passed as the platform override,
    # the ok-arm seam) and a recording FAIL-curl stub -- the noop must
    # never reach the network: rc 0, curl not invoked, bytes untouched,
    # exec bit kept, skip observable in the log.
    mkdir -p "$_isf/noopbin" "$_isf/recstub"
    printf '#!/bin/sh\necho v9.9.9-noop\n' >"$_isf/noop-payload"
    printf '#!/bin/sh\ntouch "$0.ran"\nexit 22\n' >"$_isf/recstub/curl"
    chmod +x "$_isf/recstub/curl"
    cp "$_isf/noop-payload" "$_isf/noopbin/shfmt"
    chmod +x "$_isf/noopbin/shfmt"
    if command -v sha256sum >/dev/null 2>&1; then
        _noop_sha="$(sha256sum "$_isf/noop-payload" | awk '{print $1}')"
    else
        _noop_sha="$(shasum -a 256 "$_isf/noop-payload" | awk '{print $1}')"
    fi
    _noop_override=""
    [ -n "$_isf_plat" ] && _noop_override="SHFMT_SHA256_${_isf_plat}=$_noop_sha"
    # shellcheck disable=SC2086  # _noop_override is one KEY=VALUE word (or empty)
    PATH="$_isf/recstub:$PATH" SHFMT_BIN_DIR="$_isf/noopbin" make install-shfmt $_noop_override >"$_isf/noop.log" 2>&1
    _noop_rc=$?
    if [ "$_noop_rc" -eq 0 ] &&
        [ ! -e "$_isf/recstub/curl.ran" ] &&
        cmp -s "$_isf/noopbin/shfmt" "$_isf/noop-payload" &&
        [ -x "$_isf/noopbin/shfmt" ] &&
        grep -q 'already installed' "$_isf/noop.log"; then
        pass "install-shfmt noops a digest-matching install: no download, bytes kept (#867)"
    else
        _noop_state="rc=$_noop_rc"
        _noop_state="$_noop_state curl-ran=$([ -e "$_isf/recstub/curl.ran" ] && echo yes || echo no)"
        if cmp -s "$_isf/noopbin/shfmt" "$_isf/noop-payload"; then
            _noop_state="$_noop_state bytes=ok"
        else
            _noop_state="$_noop_state bytes=CHANGED"
        fi
        fail "install-shfmt verify-and-noop broken ($_noop_state)"
    fi
    # #1176 plant arm: the stub serves the payload, then swaps the -o
    # target for a symlink to a victim carrying the same bytes -- the
    # digest reads through the link and PASSES, so only a [ -L ]
    # recheck can refuse. The recipe must refuse loud BEFORE the
    # chmod/exec/mv acts dereference the link: victim intact, nothing
    # installed, no temp left. The victim carries the exec bit on
    # purpose: a recipe WITHOUT the rechecks sails through the --version
    # probe (executing the victim) and lands the LINK at the destination
    # with rc 0 -- the red must come from the recheck arm, never from an
    # earlier accident (the arm-discrimination duty).
    mkdir -p "$_isf/plantstub" "$_isf/plantbin"
    printf '#!/bin/sh\necho v9.9.9-plant\n' >"$_isf/plant-payload"
    cp "$_isf/plant-payload" "$_isf/plantbin/victim"
    chmod +x "$_isf/plantbin/victim"
    cat >"$_isf/plantstub/curl" <<ISFCURL
#!/bin/sh
_out=""
while [ \$# -gt 0 ]; do
    if [ "\$1" = "-o" ]; then
        _out="\$2"
        shift 2
        continue
    fi
    shift
done
[ -n "\$_out" ] || exit 1
cat "$_isf/plant-payload" >"\$_out" || exit 1
rm -f "\$_out"
ln -s "$_isf/plantbin/victim" "\$_out"
exit 0
ISFCURL
    chmod +x "$_isf/plantstub/curl"
    if command -v sha256sum >/dev/null 2>&1; then
        _plant_sha="$(sha256sum "$_isf/plant-payload" | awk '{print $1}')"
    else
        _plant_sha="$(shasum -a 256 "$_isf/plant-payload" | awk '{print $1}')"
    fi
    _plant_override=""
    [ -n "$_isf_plat" ] && _plant_override="SHFMT_SHA256_${_isf_plat}=$_plant_sha"
    # shellcheck disable=SC2086  # _plant_override is one KEY=VALUE word (or empty)
    PATH="$_isf/plantstub:$PATH" SHFMT_BIN_DIR="$_isf/plantbin" make install-shfmt $_plant_override >"$_isf/plant.log" 2>&1
    _plant_rc=$?
    if [ "$_plant_rc" -ne 0 ] &&
        grep -q 'symlink' "$_isf/plant.log" &&
        cmp -s "$_isf/plantbin/victim" "$_isf/plant-payload" &&
        [ ! -e "$_isf/plantbin/shfmt" ] &&
        [ -z "$(find "$_isf/plantbin" -name '.shfmt.tmp.*' 2>/dev/null || true)" ]; then
        pass "install-shfmt refuses a mid-fetch symlink plant: victim intact, nothing installed (#1176)"
    else
        _plant_state="rc=$_plant_rc"
        _plant_state="$_plant_state victim=$([ -e "$_isf/plantbin/victim" ] && echo present || echo GONE)"
        _plant_state="$_plant_state installed=$([ -e "$_isf/plantbin/shfmt" ] && echo yes || echo no)"
        fail "install-shfmt symlink-plant refusal broken ($_plant_state)"
    fi
    # Decline arm: the B2 rider above now doubles as the noop-decline
    # pin -- its fixture binary PRINTS v3.14.1 (version matches the pin)
    # but its digest cannot, so the run must fall through to the
    # download and fail loud: a noop that accepted on the version probe
    # instead of the digest would flip that arm's rc to 0 and redden it.
    # (The --version-first order is exactly the compromised-release
    # shape #485 F28 refuses.)
    # F2 (round c): set-but-EMPTY SHFMT_BIN_DIR must fail loud AT THE
    # MKDIR EDGE (the `-` form keeps the empty value; mkdir -p ""
    # errors). rc!=0 alone cannot discriminate -- the curl stub fails
    # too -- so the run must fail BEFORE curl is ever invoked: the
    # stub records its invocation, the marker must stay absent.
    rm -f "${_isf:?}/curl.ran"
    SHFMT_BIN_DIR="" PATH="$_isf:$PATH" make install-shfmt >/dev/null 2>&1
    _efb_rc=$?
    if [ "$_efb_rc" -ne 0 ] && [ ! -e "$_isf/curl.ran" ]; then
        pass "set-but-empty SHFMT_BIN_DIR fails loud at mkdir (D6/F2)"
    else
        fail "empty SHFMT_BIN_DIR passed or failed too late (rc=$_efb_rc curl-ran=$([ -e "$_isf/curl.ran" ] && echo yes))"
    fi
else
    fail "scratch setup failed (work_new) -- install-shfmt pins not run (D4 guard)"
fi

# --- 6. shellmetrics download integrity (#572 B3) --------------------------------
# The kit's other own-tool download meets the same F28 standard as
# install-shfmt: the fetch+verify block is extracted between its markers
# and executed under a controlled PATH (agent/conventions.md, "Test
# sandbox (unit suites)" -- the controlled-PATH rule) -- curl is a stub
# serving a payload that "runs" happily (models the compromised release
# that satisfies --version), the digest gate must refuse it BEFORE
# execution. Three arms + the pin-literal shape check; the fixture class
# is the one this issue prescribes (the digest-gate pins, §5's model).
_smf="$(work_new)" || {
    echo "format gate: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
if [ -d "$_smf" ]; then
    mkdir -p "$_smf/bin"
    # enumerate fallback arms too (#616 S1 residue): the block's
    # sha256sum->shasum fallback needs shasum in the controlled PATH or
    # macOS-class hosts (shasum-but-no-sha256sum) false-red every arm;
    # mktemp rode in with #1176 (the mktemp-random temp name), ln with
    # the #1176 plant arm's stub
    for _sm_t in sha256sum shasum awk rm mkdir chmod mv bash cat mktemp ln; do
        _sm_w="$(command -v "$_sm_t" 2>/dev/null || true)"
        [ -n "$_sm_w" ] && ln -s "$_sm_w" "$_smf/bin/$_sm_t"
    done
    cat >"$_smf/bin/curl" <<'SMCURL'
#!/bin/sh
# shellmetrics download stub: order-independent -o resolution; serves
# the payload file (SM_PAYLOAD) or fails.
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
cat "$SM_PAYLOAD" >"$_out" || exit 1
SMCURL
    chmod +x "$_smf/bin/curl"
    printf '#!/bin/sh\necho v0.5.0-stub\n' >"$_smf/payload"
    _sm_block="$(sed -n '/^# --- fetch + verify (issue #572 B3/,/^# --- end fetch + verify ---/p' \
        scripts/shellmetrics.sh | sed '1d;$d')"
    # the shipped pin (the evil arm models an UNoverridden run) and the
    # stub payload's real digest (the ok arm rides the override seam)
    _sm_pin="$(sed -n 's/^SM_SHA256="\${SM_SHA256:-\([0-9a-f]*\)}"$/\1/p' scripts/shellmetrics.sh)"
    # host-side digest with the same fallback (#616): the suite host may
    # itself be the shasum-only class (§5's shape)
    if command -v sha256sum >/dev/null 2>&1; then
        _sm_sha="$(sha256sum "$_smf/payload" | awk '{print $1}')"
    else
        _sm_sha="$(shasum -a 256 "$_smf/payload" | awk '{print $1}')"
    fi
    if [ -n "$_sm_block" ] && [ "${#_sm_pin}" -eq 64 ]; then
        pass "shellmetrics fetch block extractable, SM_SHA256 pin literal well-formed (B3)"
    else
        fail "shellmetrics fetch block/pin extraction came up empty (block=${#_sm_block} pin=${#_sm_pin})"
    fi
    # _sm_run <cache-dir> <SM_SHA256 value>: execute the extracted block
    # in a controlled subshell; die() records the guard message on stderr.
    _sm_run() {
        (
            PATH="$_smf/bin"
            SM_DIR="$1"
            SM_URL="https://stub.invalid/shellmetrics"
            SM_SHA="stub-sha"
            SM_SHA256="$2"
            SM_PAYLOAD="$_smf/payload"
            export PATH SM_DIR SM_URL SM_SHA SM_SHA256 SM_PAYLOAD
            die() {
                echo "die: $*" >&2
                exit 1
            }
            eval "$_sm_block"
        )
    }
    # evil arm: the stub payload satisfies --version but NOT the shipped
    # pin -- refuse before anything is executed or installed.
    _sm_out="$(_sm_run "$_smf/evil" "$_sm_pin" 2>&1)"
    _sm_rc=$?
    if [ "$_sm_rc" -ne 0 ] &&
        printf '%s\n' "$_sm_out" | grep -q 'checksum mismatch' &&
        [ ! -e "$_smf/evil/shellmetrics" ] &&
        [ -z "$(find "$_smf/evil" -name '.shellmetrics.tmp.*' 2>/dev/null)" ]; then
        pass "shellmetrics digest gate refuses a wrong artifact, installs nothing (B3/F28)"
    else
        fail "shellmetrics digest gate broken (rc=$_sm_rc out=$_sm_out)"
    fi
    # ok arm: the matching digest (override seam) installs atomically.
    _sm_out="$(_sm_run "$_smf/ok" "$_sm_sha" 2>&1)"
    _sm_rc=$?
    if [ "$_sm_rc" -eq 0 ] &&
        cmp -s "$_smf/ok/shellmetrics" "$_smf/payload" &&
        [ -x "$_smf/ok/shellmetrics" ] &&
        [ -z "$(find "$_smf/ok" -name '.shellmetrics.tmp.*' 2>/dev/null)" ]; then
        pass "shellmetrics download with matching digest lands atomically, no temp left (B3)"
    else
        fail "shellmetrics verified install broken (rc=$_sm_rc out=$_sm_out)"
    fi
    # poisoned-cache arm: a planted executable copy with wrong bytes
    # (the cache dir is user-writable) dies loud at the every-run gate
    # and the bytes are removed for the next fetch.
    mkdir -p "$_smf/pois"
    printf '#!/bin/sh\necho poisoned\n' >"$_smf/pois/shellmetrics"
    chmod +x "$_smf/pois/shellmetrics"
    _sm_out="$(_sm_run "$_smf/pois" "$_sm_pin" 2>&1)"
    _sm_rc=$?
    if [ "$_sm_rc" -ne 0 ] &&
        printf '%s\n' "$_sm_out" | grep -q 'fails its digest pin' &&
        [ ! -e "$_smf/pois/shellmetrics" ]; then
        pass "shellmetrics poisoned cache dies loud and is removed (B3)"
    else
        fail "shellmetrics cached-copy gate broken (rc=$_sm_rc out=$_sm_out)"
    fi
    # #1176 structural: the download temp is mktemp-created in the cache
    # dir (no PID spelling left), and the chmod/mv acts carry the two
    # [ -L ] rechecks -- the block's first pin surface for the temp
    # shape. Canonical shapes: check_live (single-file presence),
    # live_src pipe (count), check_absent (raw absence semantics).
    check_live "shellmetrics download temp is mktemp-random (#1176)" \
        scripts/shellmetrics.sh -qF 'mktemp "$SM_DIR/.shellmetrics.tmp.XXXXXX"'
    # #1195 row 33: the pairing claims as an NR-compare order pin (the
    # #1023 shape) on top of the count leg — recheck 1 ahead of the
    # chmod it pairs, recheck 2 ahead of the mv it pairs. The two
    # recheck lines carry identical bytes (first/last of the capture).
    # Missing anchor reds loud. #1270 a M2: the count derives from the
    # SAME capture as the order legs — one needle source, no
    # one-sided-divergence hazard.
    _sm_lines="$(live_src scripts/shellmetrics.sh | grep -nF \
        -e '[ -L "$_sm_tmp" ]' \
        -e 'chmod +x "$_sm_tmp"' \
        -e 'mv -f "$_sm_tmp" "$SM_DIR/shellmetrics"' || true)"
    _sm_n_recheck="$(printf '%s\n' "${_sm_lines:-}" | grep -cF '[ -L "$_sm_tmp" ]' || true)"
    _sm_first="$(printf '%s\n' "${_sm_lines:-}" | grep -F '[ -L "$_sm_tmp" ]' | head -1 | cut -d: -f1)"
    _sm_last="$(printf '%s\n' "${_sm_lines:-}" | grep -F '[ -L "$_sm_tmp" ]' | tail -1 | cut -d: -f1)"
    _sm_chmod="$(printf '%s\n' "${_sm_lines:-}" | grep -F 'chmod +x' | cut -d: -f1)"
    _sm_mv="$(printf '%s\n' "${_sm_lines:-}" | grep -F 'mv -f "$_sm_tmp"' | cut -d: -f1)"
    if [ "${_sm_n_recheck:-0}" = 2 ] && [ -n "${_sm_chmod:-}" ] && [ -n "${_sm_mv:-}" ] &&
        [ "${_sm_first:-0}" -lt "${_sm_chmod:-0}" ] && [ "${_sm_last:-0}" -lt "${_sm_mv:-0}" ]; then
        pass "shellmetrics carries both [ -L ] rechecks ahead of their chmod/mv windows (order pin, #1176)"
    else
        fail "shellmetrics recheck order (n=$_sm_n_recheck r1=$_sm_first r2=$_sm_last c=$_sm_chmod m=$_sm_mv) (#1176)"
    fi
    check_absent "shellmetrics PID-predictable temp spelling absent (#1176)" \
        scripts/shellmetrics.sh -F 'shellmetrics.tmp.$$'
    # #1176 plant arm: the stub serves the payload, then swaps the -o
    # target for a symlink to a victim carrying the same bytes -- the
    # digest reads through the link and PASSES, so only a [ -L ]
    # recheck can refuse. Victim must stay intact and UN-exec-bit
    # (chmod never dereferenced), nothing installed, no temp left; the
    # victim rides the SM_VICTIM env seam, the stub's own scratch-path
    # idiom.
    cp "$_smf/payload" "$_smf/plant-victim"
    mkdir -p "$_smf/plant"
    cat >"$_smf/bin/curl" <<'SMCURLPLANT'
#!/bin/sh
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
cat "$SM_PAYLOAD" >"$_out" || exit 1
rm -f "$_out"
ln -s "$SM_VICTIM" "$_out"
SMCURLPLANT
    chmod +x "$_smf/bin/curl"
    _sm_out="$(SM_VICTIM="$_smf/plant-victim" _sm_run "$_smf/plant" "$_sm_sha" 2>&1)"
    _sm_rc=$?
    if [ "$_sm_rc" -ne 0 ] &&
        printf '%s\n' "$_sm_out" | grep -q 'symlink' &&
        cmp -s "$_smf/plant-victim" "$_smf/payload" &&
        [ ! -x "$_smf/plant-victim" ] &&
        [ ! -e "$_smf/plant/shellmetrics" ] &&
        [ -z "$(find "$_smf/plant" -name '.shellmetrics.tmp.*' 2>/dev/null)" ]; then
        pass "shellmetrics refuses a mid-fetch symlink plant: victim intact, nothing installed (#1176)"
    else
        fail "shellmetrics symlink-plant refusal broken (rc=$_sm_rc out=$_sm_out)"
    fi
else
    fail "scratch setup failed (work_new) -- shellmetrics pins not run (D4 guard)"
fi

# --- 7. install-shellcheck: pinned tarball, digest-gated, atomic (#1269) ---------
# The gate job's shellcheck toolchain: a pinned release TARBALL gates on
# its digest BEFORE any extraction or execution (#485 F28), a verified
# tarball persists in SHELLCHECK_CACHE_DIR (warm cache = no network),
# and the binary lands atomically in SHELLCHECK_BIN_DIR. The section 5
# arms, adapted to the tarball shape: the ok-stub serves a REAL tarball
# (one 'shellcheck' member -- a stub script), so the tar extraction,
# the member checks, the --version probe and the mv all run for real.
# No network anywhere.
_isc="$(work_new)" || {
    echo "format gate: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
if [ -d "$_isc" ]; then
    mkdir -p "$_isc/failstub" "$_isc/okstub" "$_isc/okbin" "$_isc/evilbin" \
        "$_isc/warmbin" "$_isc/coldcache" "$_isc/popcache" "$_isc/evilcache" "$_isc/warmcache"
    _isc_plat=""
    case "$(uname -s)/$(uname -m)" in
        Linux/x86_64) _isc_plat=linux_amd64 ;;
        Linux/aarch64) _isc_plat=linux_arm64 ;;
        Darwin/x86_64) _isc_plat=darwin_amd64 ;;
        Darwin/arm64) _isc_plat=darwin_arm64 ;;
    esac
    if [ -n "$_isc_plat" ] && [ "$_isc_plat" != darwin_arm64 ]; then
        # the pin's version, derived from the Makefile: the stub tarball
        # models the REAL upstream layout (a versioned member dir
        # shellcheck-v<ver>/ carrying the binary) and the recipe resolves
        # that member by the pin -- a version drift breaks the arm loudly,
        # and every real CI run re-verifies the layout against the actual
        # release artifact (the gate job IS the layout oracle: PR #1271's
        # first run reddened in 8s on exactly this class).
        _isc_ver="$(sed -n 's/^SHELLCHECK_VERSION *= *//p' Makefile | head -1)"
        if [ -z "$_isc_ver" ]; then
            fail "install-shellcheck: SHELLCHECK_VERSION derivation from the Makefile is empty"
        fi
        # the payload and a REAL tarball around it: the stub serves this
        # file verbatim, so the digest the test passes as the platform
        # override is the digest of exactly what curl delivers.
        mkdir -p "$_isc/payload/shellcheck-v$_isc_ver"
        printf '#!/bin/sh\necho v9.9.9-stub\n' >"$_isc/payload/shellcheck-v$_isc_ver/shellcheck"
        chmod +x "$_isc/payload/shellcheck-v$_isc_ver/shellcheck"
        tar -cJf "$_isc/okstub/curl.tarball" -C "$_isc/payload" "shellcheck-v$_isc_ver"
        if command -v sha256sum >/dev/null 2>&1; then
            _isc_sha="$(sha256sum "$_isc/okstub/curl.tarball" | awk '{print $1}')"
        else
            _isc_sha="$(shasum -a 256 "$_isc/okstub/curl.tarball" | awk '{print $1}')"
        fi
        _isc_override="SHELLCHECK_SHA256_${_isc_plat}=$_isc_sha"
        # ok-stub: order-independent -o resolution (the section 5 F2
        # model); serves the tarball and records its own invocation.
        cat >"$_isc/okstub/curl" <<'ISCOKCURL'
#!/bin/sh
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
cat "$0.tarball" >"$_out" || exit 1
touch "$0.ran"
exit 0
ISCOKCURL
        chmod +x "$_isc/okstub/curl"
        # fail stub: garbage to the -o target, then rc 22 (the section 5
        # D1 model -- a non-atomic recipe writing the destination
        # directly must break the survival rider).
        cat >"$_isc/failstub/curl" <<'ISCFAILCURL'
#!/bin/sh
_out=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    shift
done
[ -n "$_out" ] || exit 1
printf garbage >"$_out"
touch "$0.ran"
exit 22
ISCFAILCURL
        chmod +x "$_isc/failstub/curl"
        printf '#!/bin/sh\necho v0.9.0-existing\n' >"$_isc/okbin/shellcheck"
        chmod +x "$_isc/okbin/shellcheck"
        PATH="$_isc/failstub:$PATH" SHELLCHECK_BIN_DIR="$_isc/okbin" \
            SHELLCHECK_CACHE_DIR="$_isc/coldcache" make install-shellcheck \
            >"$_isc/fail.log" 2>&1
        _isc_rc=$?
        _isc_tmp="$({
            find "$_isc/coldcache" -name '*.tmp'
            find "$_isc/okbin" -name '.shellcheck.tmp.*'
        } 2>/dev/null || true)"
        if [ "$_isc_rc" -ne 0 ] &&
            [ "$("$_isc/okbin/shellcheck" 2>/dev/null)" = "v0.9.0-existing" ] &&
            [ -z "$_isc_tmp" ]; then
            pass "install-shellcheck: broken transfer fails loud, no temp left, install intact (B1/B2)"
        else
            fail "install-shellcheck: fail-loud/atomicity broken (rc=$_isc_rc tmp=$_isc_tmp)"
        fi
        # positive arm: digest override, redirect, cached tarball, probe,
        # age-guarded sweep -- stale orphan gone, fresh temp kept.
        printf 'orphan\n' >"$_isc/okbin/.shellcheck.tmp.99999"
        touch -t 197001010000 "$_isc/okbin/.shellcheck.tmp.99999"
        printf 'in-flight\n' >"$_isc/okbin/.shellcheck.tmp.$$"
        # shellcheck disable=SC2086  # _isc_override is one KEY=VALUE word
        PATH="$_isc/okstub:$PATH" SHELLCHECK_BIN_DIR="$_isc/okbin" \
            SHELLCHECK_CACHE_DIR="$_isc/popcache" make install-shellcheck \
            $_isc_override >"$_isc/ok.log" 2>&1
        _isc_okrc=$?
        if [ "$_isc_okrc" -eq 0 ] &&
            [ "$("$_isc/okbin/shellcheck" 2>/dev/null)" = "v9.9.9-stub" ] &&
            [ -f "$_isc/popcache/shellcheck-v$_isc_ver.$_isc_plat.tar.xz" ] &&
            [ ! -e "$_isc/okbin/.shellcheck.tmp.99999" ] &&
            [ -e "$_isc/okbin/.shellcheck.tmp.$$" ]; then
            pass "install-shellcheck: lands in SHELLCHECK_BIN_DIR, tarball cached, orphan swept, fresh temp kept (F3/F28)"
        else
            fail "install-shellcheck: success arm broken (rc=$_isc_okrc bin=$("$_isc/okbin/shellcheck" 2>/dev/null))"
        fi
        rm -rf "${_isc:?}/okbin/.shellcheck.tmp.$$"
        # F28 (#485): a well-formed but wrong digest -- no override -- must
        # be refused before anything is extracted or installed.
        PATH="$_isc/okstub:$PATH" SHELLCHECK_BIN_DIR="$_isc/evilbin" \
            SHELLCHECK_CACHE_DIR="$_isc/evilcache" make install-shellcheck \
            >"$_isc/evil.log" 2>&1
        _isc_evrc=$?
        _isc_evtmp="$({
            find "$_isc/evilcache" -name '*.tmp'
            find "$_isc/evilbin" -name '.shellcheck.tmp.*'
        } 2>/dev/null || true)"
        if [ "$_isc_evrc" -ne 0 ] &&
            grep -q 'checksum mismatch' "$_isc/evil.log" &&
            [ ! -e "$_isc/evilbin/shellcheck" ] &&
            [ -z "$_isc_evtmp" ]; then
            pass "install-shellcheck: refuses a digest mismatch loudly, installs nothing (F28)"
        else
            fail "install-shellcheck: digest gate broken (rc=$_isc_evrc installed=$([ -e "$_isc/evilbin/shellcheck" ] && echo yes) tmp=$_isc_evtmp)"
        fi
        # warm-cache arm: a digest-matching cached tarball installs with
        # NO network call -- the stub's invocation marker must stay
        # absent (the #867 verify-and-noop model, tarball form).
        rm -f "${_isc:?}/okstub/curl.ran"
        cp "$_isc/okstub/curl.tarball" "$_isc/warmcache/shellcheck-v$_isc_ver.$_isc_plat.tar.xz"
        # shellcheck disable=SC2086  # _isc_override is one KEY=VALUE word
        PATH="$_isc/okstub:$PATH" SHELLCHECK_BIN_DIR="$_isc/warmbin" \
            SHELLCHECK_CACHE_DIR="$_isc/warmcache" make install-shellcheck \
            $_isc_override >"$_isc/warm.log" 2>&1
        _isc_wrc=$?
        if [ "$_isc_wrc" -eq 0 ] &&
            [ "$("$_isc/warmbin/shellcheck" 2>/dev/null)" = "v9.9.9-stub" ] &&
            [ ! -e "$_isc/okstub/curl.ran" ]; then
            pass "install-shellcheck: warm cache installs without a network call (#867 model)"
        else
            fail "install-shellcheck: warm-cache skip broken (rc=$_isc_wrc curl-ran=$([ -e "$_isc/okstub/curl.ran" ] && echo yes))"
        fi
    fi
    # darwin/arm64 hosts skip the behavioral arms above (the recipe
    # refuses the platform before any fetch -- pinned below); shape pins
    # run on every host: the platform digests, the upstream URL, the
    # mktemp-random extraction temp, and the brew refusal.
    _isc_nsha="$(grep -cE '^SHELLCHECK_SHA256_(linux|darwin)_(amd64|arm64) = [0-9a-f]{64}$' Makefile || true)"
    if [ "$_isc_nsha" = 3 ]; then
        pass "all three SHELLCHECK_SHA256_* platform pins present and well-formed (F28)"
    else
        fail "SHELLCHECK_SHA256_* platform pins: $_isc_nsha of 3 present/well-formed"
    fi
    check_live "install-shellcheck fetches the pinned upstream release" Makefile \
        -qF 'koalaman/shellcheck/releases/download/v$(SHELLCHECK_VERSION)'
    check_live "install-shellcheck extraction temp is mktemp-random (#1176 model)" Makefile \
        -qF 'mktemp -d "$$bin/.shellcheck.tmp.XXXXXX"'
    check_live "install-shellcheck darwin/arm64 refuses with the brew hint (#1269)" Makefile \
        -qF 'brew install shellcheck'
fi

echo ""
if [ "$failures" -gt 0 ]; then
    echo "  $failures test(s) failed."
    exit 1
fi
echo "  All format-gate pins passed."
exit 0
