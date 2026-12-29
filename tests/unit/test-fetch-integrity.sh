#!/bin/sh
# tests/unit/test-fetch-integrity.sh -- SHA256SUMS download verification
# (issue #478):
#   1. generator (scripts/gen-sums.sh): coreutils line format, coverage
#      == KIT_FILES, path sort order, no self-entry, sample digests,
#      determinism, loud failures (missing file)
#   2. repo freshness: the committed SHA256SUMS matches files/ on disk
#      (the drift gate every `make test` runs), plus a discriminating
#      scratch-tamper arm; 2c adds the committed-manifest leg (#572
#      T4: fresh-on-disk but stale-at-HEAD — the forgotten `git add`
#      — reddens locally at the drift moment), discriminated by 2d's
#      scratch git repo over all three verdicts
#   3. fetch_kit end-to-end against a file-server curl stub (no network,
#      no real curl dependency -- check-host keeps curl an e2e-only
#      tool): success, tampered body, missing manifest, malformed
#      manifest, missing entry, duplicate entry, KIT_SHA_VERIFY=0
#      break-glass, missing sha256sum, install.sh twin parity, failed
#      manifest flip (mv stub, #1014), the per-file staging guard
#      (counting mktemp stub, #1033 a A7)
#   4. ensure_local_file heal path: verified re-fetch + tamper abort +
#      the #1014 staged-flip contract (staging beside the destination,
#      failed flip aborts named and leaves no twin) + the planted-
#      directory refuse gate (#1033 a A3)
#   5. update.sh tree verification: the old-fetcher window (_fk_sums_
#      resolve fetches a manifest the pre-manifest fetcher never pulled,
#      verify_fetched_tree gates the staged tree) + checkout carve-out
#   6. wiring pins (check_live): the gate and its seam exist in both hosts
#
# Every failure arm also asserts the issue's no-deployment + cleanup
# contract: the file never lands in the staged tree, no temp leaks.
#
# Run: sh tests/unit/test-fetch-integrity.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
INSTALL="$REPO/files/install.sh"
UPDATE="$REPO/files/opencode-permissions-kit-lib/management/update.sh"
GENSUMS="$REPO/scripts/gen-sums.sh"
MAKEFILE="$REPO/Makefile"
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(work_new)" || {
    echo "fetch integrity tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# KIT_LIST: update.sh's KIT_FILES, one flat space-separated line (same
# normalize idiom as tests/unit/test-kit-files.sh, which pins it equal
# to install.sh's inline fetch list).
KIT_LIST="$(sed -n '/^KIT_FILES="/,/"$/p' "$UPDATE" |
    sed -e 's/^KIT_FILES="//' -e 's/"$//' -e 's/\\$//' |
    tr '\n' ' ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//')"
if [ -z "$KIT_LIST" ]; then
    echo "fetch integrity tests: KIT_FILES extraction came up empty" >&2
    exit 1
fi
KIT_COUNT="$(printf '%s\n' $KIT_LIST | wc -l | tr -d ' ')"

# --- 1. generator ----------------------------------------------------------------

GEN_OUT="$(sh "$GENSUMS")"
GEN_RC=$?
GEN_OUT2="$(sh "$GENSUMS")"
GEN_RC2=$?
if [ "$GEN_RC" -eq 0 ] && [ -n "$GEN_OUT" ]; then
    pass "generator runs against the checkout ($(printf '%s\n' "$GEN_OUT" | wc -l | tr -d ' ') lines)"
else
    fail "generator runs against the checkout (rc=$GEN_RC)"
fi

# 1a. line format: every line exactly `<64 lc hex><2 spaces><ref path>`.
if printf '%s\n' "$GEN_OUT" | grep -vEq '^[0-9a-f]{64}  [A-Za-z0-9._/-]+$'; then
    fail "generator lines are coreutils sha256sum format (a line deviates)"
else
    pass "generator lines are coreutils sha256sum format"
fi

# 1b. coverage: names == KIT_FILES (both directions via sorted diff;
# the files/ prefix is the generator's repo-root-relative form).
printf '%s\n' "$GEN_OUT" | awk '{print $2}' | sed 's|^files/||' | LC_ALL=C sort >"$WORK/gen-names.txt"
printf '%s\n' $KIT_LIST | LC_ALL=C sort >"$WORK/list-names.txt"
if diff -q "$WORK/gen-names.txt" "$WORK/list-names.txt" >/dev/null; then
    pass "generator covers exactly the KIT_FILES set ($KIT_COUNT names)"
else
    fail "generator names and KIT_FILES drifted:"
    diff "$WORK/list-names.txt" "$WORK/gen-names.txt" | sed 's/^/        /'
fi

# 1c. deterministic byte-for-byte (sorted paths, no timestamps).
if [ "$GEN_RC2" -eq 0 ] && [ "$GEN_OUT" = "$GEN_OUT2" ]; then
    pass "generator output is deterministic"
else
    fail "generator output differs between two runs"
fi

# 1d. path-sorted (stable diffs when the fetch list is reordered).
if printf '%s\n' "$GEN_OUT" | awk '{print $2}' | LC_ALL=C sort -c; then
    pass "generator output is sorted by path"
else
    fail "generator output is not sorted by path"
fi

# 1e. no self-entry (a manifest cannot carry its own digest).
if printf '%s\n' "$GEN_OUT" | grep -q '  SHA256SUMS$'; then
    fail "generator emits no SHA256SUMS self-entry (found one)"
else
    pass "generator emits no SHA256SUMS self-entry"
fi

# 1f. sample digests: recompute three files the way production does and
# compare with the generator's lines (generator vs verifier are
# different code paths -- the awk lookup vs sha256sum itself).
_fi_sample_ok=1
for _fi_n in VERSION install.sh opencode-permissions-kit-lib/sh/ui.sh; do
    if [ "$_fi_n" = "VERSION" ]; then
        _fi_p="$REPO/VERSION"
        _fi_mname="VERSION"
    else
        _fi_p="$REPO/files/$_fi_n"
        _fi_mname="files/$_fi_n"
    fi
    _fi_h="$(sha256sum "$_fi_p" | awk '{print $1}')"
    if ! printf '%s\n' "$GEN_OUT" | grep -qF "$_fi_h  $_fi_mname"; then
        _fi_sample_ok=0
    fi
done
if [ "$_fi_sample_ok" -eq 1 ]; then
    pass "generator digests match recomputed sha256sum (3-file sample)"
else
    fail "generator digests match recomputed sha256sum (sample deviates)"
fi

# 1g. loud failures: a scratch clone with one listed file removed must
# abort naming the file (never emit a partial manifest). The clone gets
# the real generator, a real update.sh copy and symlinks for every
# listed file -- the removal breaks exactly one link. NOTHING in this
# suite ever writes through a clone symlink into the repo tree.
_fi_clone="$WORK/genclone"
mkdir -p "$_fi_clone/scripts" "$_fi_clone/files/opencode-permissions-kit-lib/management"
cp "$GENSUMS" "$_fi_clone/scripts/gen-sums.sh"
cp "$UPDATE" "$_fi_clone/files/opencode-permissions-kit-lib/management/update.sh"
ln -s "$REPO/VERSION" "$_fi_clone/VERSION"
for _fi_n in $KIT_LIST; do
    [ "$_fi_n" = "VERSION" ] && continue
    mkdir -p "$_fi_clone/files/$(dirname "$_fi_n")"
    ln -s "$REPO/files/$_fi_n" "$_fi_clone/files/$_fi_n"
done
rm -f "${_fi_clone:?}/files/etc/umask.sh"
if sh "$_fi_clone/scripts/gen-sums.sh" >"$WORK/clone-out.txt" 2>"$WORK/clone-err.txt"; then
    fail "generator aborts on a missing listed file (it exited 0)"
else
    if grep -q 'etc/umask.sh' "$WORK/clone-err.txt" &&
        grep -q 'missing from the checkout' "$WORK/clone-err.txt" &&
        [ ! -s "$WORK/clone-out.txt" ]; then
        pass "generator aborts on a missing listed file, names it, emits nothing"
    else
        fail "generator missing-file abort names the file and emits nothing (err=$(cat "$WORK/clone-err.txt"))"
    fi
fi

# --- 2. repo freshness (the CI drift gate) ---------------------------------------

if [ ! -f "$REPO/SHA256SUMS" ]; then
    fail "committed SHA256SUMS exists (run: make sums)"
else
    pass "committed SHA256SUMS exists"
    printf '%s\n' "$GEN_OUT" >"$WORK/sums-now.txt"
    if diff -q "$WORK/sums-now.txt" "$REPO/SHA256SUMS" >/dev/null; then
        pass "committed SHA256SUMS is fresh (matches files/ on disk)"
    else
        fail "committed SHA256SUMS is STALE — regenerate and commit: make sums"
        diff "$REPO/SHA256SUMS" "$WORK/sums-now.txt" | sed 's/^/        /' | head -10
    fi
fi

# 2b. the freshness check discriminates: a tampered scratch copy must
# produce a manifest that differs from the committed one (the L4 duty —
# a drift gate that cannot go red is decoration). The tampered file is
# a real COPY in the clone, never a symlink write into the repo tree.
rm -f "${_fi_clone:?}/files/install.sh"
printf 'tampered\n' >"$_fi_clone/files/install.sh"
ln -s "$REPO/files/etc/umask.sh" "$_fi_clone/files/etc/umask.sh"
if sh "$_fi_clone/scripts/gen-sums.sh" >"$WORK/clone-tampered.txt" &&
    ! diff -q "$WORK/clone-tampered.txt" "$REPO/SHA256SUMS" >/dev/null; then
    pass "freshness check discriminates (tampered tree yields a different manifest)"
else
    fail "freshness check discriminates (tampered tree produced the committed manifest)"
fi

# 2c. committed-manifest leg (#572 T4): the freshness pin above compares
# working-tree vs working-tree — a `make sums` output forgotten to
# `git add` (the #602 class) passes green locally at exactly the drift
# moment, while CI's clean checkout reds. When the manifest's inputs
# (files/ + VERSION) are clean vs HEAD, the on-disk SHA256SUMS must
# equal HEAD's committed one: fresh-on-disk + stale-in-HEAD is exactly
# that drift. Mid-wave (inputs dirty or untracked) the leg skips by
# design — the sanctioned chain runs `make test` BEFORE `git add`, and
# the disk-vs-disk pin above covers that moment. Depth-1 CI is safe:
# only HEAD is read, never a historical object.
_fi_head_state() {
    # $1 = repo dir; prints "<verdict>[:<reason>]": ok / drift / skip
    if ! [ -f "$1/SHA256SUMS" ]; then
        printf 'skip:no SHA256SUMS on disk'
        return 0
    fi
    if ! git -C "$1" rev-parse --git-dir >/dev/null 2>&1; then
        printf 'skip:not a git checkout'
        return 0
    fi
    if [ -n "$(git -C "$1" status --porcelain -- files VERSION 2>/dev/null)" ]; then
        printf 'skip:manifest inputs dirty vs HEAD (mid-wave)'
        return 0
    fi
    if ! git -C "$1" show HEAD:SHA256SUMS >"$WORK/head-sums.txt" 2>/dev/null; then
        printf 'skip:no committed SHA256SUMS at HEAD'
        return 0
    fi
    if cmp -s "$WORK/head-sums.txt" "$1/SHA256SUMS"; then
        printf 'ok'
    else
        printf 'drift:fresh on disk, stale at HEAD'
    fi
    return 0
}
_st="$(_fi_head_state "$REPO")"
case "$_st" in
    ok)
        pass "committed SHA256SUMS matches HEAD (no forgotten git add, #572 T4)"
        ;;
    drift:*)
        fail "git add SHA256SUMS with the wave — fresh on disk but stale at HEAD (#572 T4, the #602 class)"
        ;;
    skip:*)
        # environment-marked (L4): mid-wave runs and non-git checkouts
        # legitimately skip — the disk-vs-disk pin stays in force there
        pass "committed-manifest leg skipped ($_st)"
        ;;
esac

# 2d. the committed-manifest leg discriminates (L4): a scratch git repo
# walks the three verdicts — committed-clean (ok), mid-wave dirty
# inputs (skip: the sanctioned pre-add gate moment), fresh-on-disk
# manifest (drift: the forgotten git add).
_fg="$WORK/headleg"
mkdir -p "$_fg/files" "$_fg/scripts"
printf 'a\n' >"$_fg/files/a"
printf 'v1\n' >"$_fg/VERSION"
printf 'hasha  files/a\nhashv  VERSION\n' >"$_fg/SHA256SUMS"
git -C "$_fg" init -q >/dev/null 2>&1
git -C "$_fg" add -A >/dev/null 2>&1
git -C "$_fg" -c user.email=kit@test.invalid -c user.name=kit-test \
    commit -qm init >/dev/null 2>&1
_fg_ok=0
[ "$(_fi_head_state "$_fg")" = "ok" ] && _fg_ok=$((_fg_ok + 1))
printf 'a2\n' >"$_fg/files/a"
_fg_v="$(_fi_head_state "$_fg")"
case "$_fg_v" in skip:*) _fg_ok=$((_fg_ok + 1)) ;; esac
git -C "$_fg" checkout -q -- files/a
printf 'hashb  files/a\nhashv  VERSION\n' >"$_fg/SHA256SUMS"
_fg_v="$(_fi_head_state "$_fg")"
case "$_fg_v" in drift:*) _fg_ok=$((_fg_ok + 1)) ;; esac
if [ "$_fg_ok" -eq 3 ]; then
    pass "committed-manifest leg discriminates ok/skip/drift (#572 T4)"
else
    fail "committed-manifest leg verdicts drifted ($_fg_ok of 3 arms)"
fi

# --- shared fixture machinery (sections 3-5) -------------------------------------

# extract_sums_helpers <host>: the marker-delimited fetch-integrity
# helper block, executed by the inner shells below (behavioral probe,
# raw by the conventions carve-out).
extract_sums_helpers() {
    sed -n '/^# --- fetch integrity (issue #478) ---/,/^# --- end fetch integrity ---/p' "$1" |
        sed '1d;$d'
}

# srvbin: the file-server curl stub + the tools the extracted code
# needs. Real sha256sum on purpose -- the arms hash real bytes.
SRVBIN="$WORK/srvbin"
mkdir -p "$SRVBIN"
for _fi_t in mktemp mkdir chmod mv rm cat sed awk grep sort head tr diff find; do
    _fi_w="$(command -v "$_fi_t" 2>/dev/null || true)"
    [ -n "$_fi_w" ] && ln -s "$_fi_w" "$SRVBIN/$_fi_t"
done
cat >"$SRVBIN/curl" <<'FAKECURL'
#!/bin/sh
# File-server stub: strips $KIT_BASE_URL from the URL and copies the
# fixture file to the -o target. Missing file = exit 1 (curl -f shape).
_out=""
_url=""
while [ $# -gt 0 ]; do
    if [ "$1" = "-o" ]; then
        _out="$2"
        shift 2
        continue
    fi
    _url="$1"
    shift
done
case "$_url" in
    "$KIT_BASE_URL"/*) ;;
    *) exit 1 ;;
esac
_p="${_url#"$KIT_BASE_URL"/}"
[ -f "$KIT_BASE_ROOT/$_p" ] || exit 1
cat "$KIT_BASE_ROOT/$_p" >"$_out" || exit 1
FAKECURL
chmod 755 "$SRVBIN/curl"
# NOSHBIN: same as SRVBIN but WITHOUT any sha256sum at all — the tool
# probe must abort on absence (#493 a C9: the previous dead-644-file
# variant relied on dash's command -v refusing non-executable files;
# bash accepts them, which reddened the arm under kcov's sh→bash shim
# — evidence in issue #486. Absence trips the probe under every shell).
NOSHBIN="$WORK/noshbin"
cp -R "$SRVBIN" "$NOSHBIN"
rm -f "${NOSHBIN:?}/sha256sum"
# env(1) must still resolve the interpreter itself with this PATH.
_fi_w="$(command -v sh 2>/dev/null || true)"
[ -n "$_fi_w" ] && ln -s "$_fi_w" "$NOSHBIN/sh"
# NOCURLBIN: the resolve/verify checkout arm — the tools the extracted
# block itself needs, deliberately NO curl: a resolve that wrongly
# reached for the network dies "curl: not found" and the arm reddens
# (discrimination).
NOCURLBIN="$WORK/nocurlbin"
mkdir -p "$NOCURLBIN"
for _fi_t in sha256sum cat sh; do
    _fi_w="$(command -v "$_fi_t" 2>/dev/null || true)"
    [ -n "$_fi_w" ] && ln -s "$_fi_w" "$NOCURLBIN/$_fi_t"
done

# build_fixture <root>: repo-root-shaped tree (files/ + VERSION) with a
# stub body per listed name and a matching SHA256SUMS (name-sorted like
# the generator's output).
build_fixture() {
    _fx_root="$1"
    mkdir -p "$_fx_root/files"
    for _fi_n in $KIT_LIST; do
        if [ "$_fi_n" = "VERSION" ]; then
            printf '9.9.9\n' >"$_fx_root/VERSION"
        else
            mkdir -p "$_fx_root/files/$(dirname "$_fi_n")"
            printf 'fixture-body %s\n' "$_fi_n" >"$_fx_root/files/$_fi_n"
        fi
    done
    fixture_manifest "$_fx_root"
}

# fixture_manifest <root>: (re)write <root>/SHA256SUMS from the tree's
# CURRENT contents, repo-root-relative names like the generator's
# output (`files/<name>` / `VERSION`). Arms that tamper a body AFTER
# this call test the stale-manifest direction without regenerating.
fixture_manifest() {
    _fm_root="$1"
    (
        cd "$_fm_root" || exit 1
        for _fi_n in $KIT_LIST; do
            if [ "$_fi_n" = "VERSION" ]; then
                _fm_p="VERSION"
                _fm_mname="VERSION"
            else
                _fm_p="files/$_fi_n"
                _fm_mname="files/$_fi_n"
            fi
            printf '%s  %s\n' "$(sha256sum "$_fm_p" | awk '{print $1}')" "$_fm_mname"
        done | LC_ALL=C sort -k2,2
    ) >"$_fm_root/SHA256SUMS"
}

# run_fetch_kit <host> <fixture-root> [NAME=VALUE...]: runs the host's
# extracted fetch_kit + integrity helpers against the fixture via the
# curl stub; extra arguments become environment assignments. Sets
# RUN_RC / RUN_OUT / RUN_BASE / RUN_DIR / RUN_TMP. The per-arm TMPDIR
# is fresh so the leftover probe below is honest.
run_fetch_kit() {
    _rk_host="$1"
    _rk_root="$2"
    shift 2
    _rk_tmp="$(work_new "$WORK/tmp-run.XXXXXX")" || return 1
    extract_sums_helpers "$_rk_host" >"$WORK/helpers.sh"
    extract_func "$_rk_host" fetch_kit >"$WORK/fetchkit.sh"
    if [ "$_rk_host" = "$UPDATE" ]; then
        printf 'KIT_FILES="%s"\n' "$KIT_LIST" >"$WORK/kitfiles.env"
    else
        : >"$WORK/kitfiles.env"
    fi
    _rk_script='
        _tmp_track() { :; }
        . "$1"
        . "$2"
        eval "$(cat "$3")"
        fetch_kit
        _rc=$?
        printf "BASE %s\n" "${_FETCH_TREE:-}"
        [ "$_rc" -eq 0 ] && printf "DIR %s\n" "${_FK_DIR:-}"
        exit "$_rc"
    '
    RUN_OUT="$(TMPDIR="$_rk_tmp" env KIT_BASE_URL="file://$_rk_root" \
        KIT_BASE_ROOT="$_rk_root" PATH="$SRVBIN:$PATH" "$@" \
        sh -c "$_rk_script" fetchrun "$WORK/kitfiles.env" \
        "$WORK/helpers.sh" "$WORK/fetchkit.sh" 2>&1)"
    RUN_RC=$?
    RUN_TMP="$_rk_tmp"
    RUN_BASE="$(printf '%s\n' "$RUN_OUT" | sed -n 's/^BASE //p')"
    RUN_DIR="$(printf '%s\n' "$RUN_OUT" | sed -n 's/^DIR //p')"
    if [ -n "$RUN_BASE" ] && [ -d "$RUN_BASE" ]; then
        work_register "$RUN_BASE"
    fi
    return 0
}

# assert_no_leftovers <tmpdir> <label>: no leaked fetch temp survives
# a failure path (issue #478 cleanup criterion) — in EITHER staging
# location: the fetch tree must hold no stranded `.opk-new.*` staging
# twin (the beside-destination staging location, issue #1014), and the
# per-arm TMPDIR must be empty once the staging base itself is removed
# (the base lives under TMPDIR — the removal order is load-bearing).
# Both faults report together (#1033 a A9). The base is removed after
# the twin probe, before the TMPDIR probe.
assert_no_leftovers() {
    _al_twin=""
    if [ -n "${RUN_BASE:-}" ]; then
        _al_twin="$(find "$RUN_BASE" -name '*.opk-new.*' -print -quit 2>/dev/null)"
    fi
    rm -rf "${RUN_BASE:-}"
    _al_tmp="$(ls -A "${1:?}" 2>/dev/null)"
    if [ -n "$_al_twin" ] || [ -n "$_al_tmp" ]; then
        fail "$2 (temp leftovers: twin=$_al_twin tmp=$_al_tmp)"
    else
        pass "$2 (no temp leftovers)"
    fi
}

# --- 3. fetch_kit end-to-end -----------------------------------------------------

# 3a. success (update.sh): everything fetched, verified, staged.
FIX="$WORK/fix-good"
build_fixture "$FIX"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -eq 0 ] && [ -n "$RUN_DIR" ]; then
    pass "update.sh fetch_kit: verified fetch succeeds (rc 0)"
else
    fail "update.sh fetch_kit: verified fetch succeeds (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
if [ -n "$RUN_DIR" ] &&
    [ "$(find "$RUN_DIR" -type f | wc -l | tr -d ' ')" = "$((KIT_COUNT - 1))" ]; then
    pass "staged tree carries every listed file (VERSION at the root)"
else
    _fi_got=0
    [ -n "$RUN_DIR" ] && _fi_got="$(find "$RUN_DIR" -type f | wc -l | tr -d ' ')"
    fail "staged tree file count (want $((KIT_COUNT - 1)) under files/, got $_fi_got)"
fi
if [ -n "$RUN_BASE" ] && [ -f "$RUN_BASE/SHA256SUMS" ]; then
    pass "the verified manifest itself landed at the staging root"
else
    fail "the verified manifest itself landed at the staging root"
fi
# The flip must carry the staged 644 into the tree (issue #1014): the
# beside-destination rename swaps the inode, so the explicit chmod on
# the twin is the only mode source — a mode lost in the flip would
# land mktemp's 600 in every fetched file. No-regression invariant
# for the rename flip, not a discriminator (the old TMPDIR mv carried
# the mode too).
if [ "$(stat -c %a "$RUN_BASE/files/etc/umask.sh" 2>/dev/null)" = "644" ]; then
    pass "the flip carries the staged 644 into the tree"
else
    fail "staged file mode drifted (want 644, got $(stat -c %a "$RUN_BASE/files/etc/umask.sh" 2>/dev/null))"
fi

# 3b. tampered remote body: the hash gate fires BEFORE the file stages.
FIX="$WORK/fix-tamper"
build_fixture "$FIX"
printf 'captive-portal-html\n' >>"$FIX/files/etc/umask.sh"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'SHA256 mismatch' &&
    printf '%s' "$RUN_OUT" | grep -qF 'etc/umask.sh' &&
    printf '%s' "$RUN_OUT" | grep -q 'expected:' &&
    printf '%s' "$RUN_OUT" | grep -q 'actual:'; then
    pass "tampered body aborts with file + expected/actual digests"
else
    fail "tampered body aborts with file + expected/actual digests (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -4))"
fi

# --- #1075 pr 2: the expected-digest row renders the fetched field twin ------
# $_ksc_want is awk field 1 of the manifest line. C0+DEL twin,
# printf-side renderer (#1083 a A1). Reachability note (corrected across
# the pr-01085 rounds — B1 reworded the sibling-divergence phrasing, C1
# corrected the load-bearing clause): fetch_kit's _kit_sums_fetch
# shape-gates the whole manifest (`grep -vEq '^[0-9a-f]{64} …'`) in BOTH
# siblings, and both check arms take the awk field raw — no sibling
# divergence exists at head (the census's ":172" record misattributed
# the fetch gate to the check arm). The twin is LOAD-BEARING today, not
# defensive-only: the checkout route (the committed manifest beside the
# checkout tree) reaches the check UNGATED, so a committed SHA256SUMS
# whose digest field carries control bytes renders the expected: row
# raw without this scrub; the network-fetch route is gated upstream.
# The drive exercises the REAL check helpers directly over an
# ESC-bearing manifest — the exact surface the row renders.
FIXSUMS="$WORK/fix-sums-esc"
build_fixture "$FIXSUMS"
printf 'ab\033cd0  files/etc/umask.sh\n' >"$FIXSUMS/SHA256SUMS"
printf '%s  VERSION\n' "$(sha256sum "$FIXSUMS/VERSION" | awk '{print $1}')" >>"$FIXSUMS/SHA256SUMS"
mkdir -p "$FIXSUMS/files/etc"
printf 'fixture-body files/etc/umask.sh\n' >"$FIXSUMS/files/etc/umask.sh"
extract_sums_helpers "$UPDATE" >"$WORK/sums-helpers-p2.sh"
_fi_esc_rc=0
_fi_esc_out="$(sh -c '
    _tmp_track() { :; }
    . "$1"
    _kit_sums_check "$3/files/etc/umask.sh" etc/umask.sh "$3/SHA256SUMS"
' _ "$WORK/sums-helpers-p2.sh" "" "$FIXSUMS" 2>&1)" || _fi_esc_rc=$?
_fi_esc_row="$(printf '%s\n' "$_fi_esc_out" | grep -F 'expected:')"
if [ "$_fi_esc_rc" -ne 0 ] &&
    printf '%s' "$_fi_esc_row" | grep -qF 'expected: abcd0' &&
    ! printf '%s' "$_fi_esc_out" | grep -q "$(printf '\033')"; then
    pass "fetched-manifest hash field: ESC bytes render the scrubbed twin (check helpers driven real, #1075 pr 2)"
else
    fail "fetched-manifest ESC scrub broken (rc=$_fi_esc_rc out=$(printf '%s' "$_fi_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "expected-digest row arms the display twin (construct pin, #1075 pr 2)" \
    "$UPDATE" -Fq '_ksc_want_show="$(printf'
check_live "expected-digest row renders the twin (row pin, #1075 pr 2)" \
    "$UPDATE" -Fq 'expected: $_ksc_want_show'
if [ -n "$RUN_DIR" ]; then
    fail "tampered body never enters the staged tree (DIR marker set)"
elif [ -n "$RUN_BASE" ] && [ -e "$RUN_BASE/files/etc/umask.sh" ]; then
    fail "tampered body never enters the staged tree (file present)"
else
    pass "tampered body never enters the staged tree"
fi
assert_no_leftovers "$RUN_TMP" "tamper abort cleans its temps"

# 3c. missing manifest (pre-manifest ref / broken origin): fail closed
# with the named causes + the break-glass hint.
FIX="$WORK/fix-nomanifest"
build_fixture "$FIX"
rm -f "${FIX:?}/SHA256SUMS"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'could not fetch the integrity manifest' &&
    printf '%s' "$RUN_OUT" | grep -q 'KIT_SHA_VERIFY=0'; then
    pass "missing manifest fails closed with the break-glass hint"
else
    fail "missing manifest fails closed with the break-glass hint (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
assert_no_leftovers "$RUN_TMP" "missing-manifest abort cleans its temps"

# 3d. malformed manifest (an HTML body at the manifest URL): the shape
# gate refuses garbage before any verification runs.
FIX="$WORK/fix-htmlmanifest"
build_fixture "$FIX"
printf '<html>login page</html>\n' >"$FIX/SHA256SUMS"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -ne 0 ] && printf '%s' "$RUN_OUT" | grep -q 'malformed'; then
    pass "malformed manifest (HTML body) fails closed at the shape gate"
else
    fail "malformed manifest (HTML body) fails closed at the shape gate (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
assert_no_leftovers "$RUN_TMP" "malformed-manifest abort cleans its temps"

# 3e. missing entry: a manifest without the file the fetcher is on must
# abort (manifest/list drift), never skip that file's verification.
FIX="$WORK/fix-noentry"
build_fixture "$FIX"
grep -v '  files/etc/umask.sh$' "$FIX/SHA256SUMS" >"$FIX/SHA256SUMS.new" &&
    mv "$FIX/SHA256SUMS.new" "$FIX/SHA256SUMS"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'no unique SHA256SUMS entry' &&
    printf '%s' "$RUN_OUT" | grep -qF 'etc/umask.sh'; then
    pass "a file without a manifest entry aborts the fetch"
else
    fail "a file without a manifest entry aborts the fetch (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
assert_no_leftovers "$RUN_TMP" "missing-entry abort cleans its temps"

# 3f. duplicate entry: ambiguity is drift, not a pick-one situation.
FIX="$WORK/fix-dupentry"
build_fixture "$FIX"
_fi_dup="$(grep '  VERSION$' "$FIX/SHA256SUMS")"
{
    printf '%s\n%s\n' "$_fi_dup" "$_fi_dup"
    grep -v '  VERSION$' "$FIX/SHA256SUMS"
} >"$FIX/SHA256SUMS.new"
mv "$FIX/SHA256SUMS.new" "$FIX/SHA256SUMS"
run_fetch_kit "$UPDATE" "$FIX"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'no unique SHA256SUMS entry' &&
    printf '%s' "$RUN_OUT" | grep -qF 'VERSION'; then
    pass "a duplicate manifest entry aborts the fetch (ambiguity is drift)"
else
    fail "a duplicate manifest entry aborts the fetch (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi

# 3g. KIT_SHA_VERIFY=0: the documented break-glass disables the gate
# (the tampered body from 3b passes -- the seam is real, not cosmetic).
FIX="$WORK/fix-verifyoff"
build_fixture "$FIX"
printf 'captive-portal-html\n' >>"$FIX/files/etc/umask.sh"
run_fetch_kit "$UPDATE" "$FIX" KIT_SHA_VERIFY=0
if [ "$RUN_RC" -eq 0 ] && [ -n "$RUN_DIR" ]; then
    pass "KIT_SHA_VERIFY=0 disables the gate (break-glass seam)"
else
    fail "KIT_SHA_VERIFY=0 disables the gate (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi

# 3h. missing sha256sum: loud abort, never a silently unverified fetch
# (absence from the stub PATH — shell-agnostic, see NOSHBIN above).
FIX="$WORK/fix-nosh"
build_fixture "$FIX"
_fi_tmpnosh="$(work_new "$WORK/tmp-nosh.XXXXXX")"
extract_sums_helpers "$UPDATE" >"$WORK/helpers.sh"
extract_func "$UPDATE" fetch_kit >"$WORK/fetchkit.sh"
printf 'KIT_FILES="%s"\n' "$KIT_LIST" >"$WORK/kitfiles.env"
_fi_script='
    _tmp_track() { :; }
    . "$1"
    . "$2"
    eval "$(cat "$3")"
    fetch_kit
'
_fi_out="$(TMPDIR="$_fi_tmpnosh" env KIT_BASE_URL="file://$FIX" \
    KIT_BASE_ROOT="$FIX" PATH="$NOSHBIN" \
    sh -c "$_fi_script" fetchrun \
    "$WORK/kitfiles.env" "$WORK/helpers.sh" "$WORK/fetchkit.sh" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -ne 0 ] &&
    printf '%s' "$_fi_out" | grep -q 'sha256sum is required'; then
    pass "missing sha256sum aborts the fetch loudly"
else
    fail "missing sha256sum aborts the fetch loudly (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -2))"
fi
_fi_noshbase="$(find "$_fi_tmpnosh" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | head -1)"
[ -n "$_fi_noshbase" ] && work_register "$_fi_noshbase"

# 3i. install.sh twin parity: the same success + tamper gates on the
# other host (inline list, no KIT_FILES global).
FIX="$WORK/fix-install-good"
build_fixture "$FIX"
run_fetch_kit "$INSTALL" "$FIX"
if [ "$RUN_RC" -eq 0 ] && [ -n "$RUN_DIR" ]; then
    pass "install.sh fetch_kit (twin): verified fetch succeeds"
else
    fail "install.sh fetch_kit (twin): verified fetch succeeds (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
FIX="$WORK/fix-install-tamper"
build_fixture "$FIX"
printf 'captive-portal-html\n' >>"$FIX/files/etc/umask.sh"
run_fetch_kit "$INSTALL" "$FIX"
if [ "$RUN_RC" -ne 0 ] && printf '%s' "$RUN_OUT" | grep -q 'SHA256 mismatch'; then
    pass "install.sh fetch_kit (twin): tampered body aborts"
else
    fail "install.sh fetch_kit (twin): tampered body aborts (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
assert_no_leftovers "$RUN_TMP" "twin tamper abort cleans its temps"

# 3j. the manifest flip's failure arm (issue #1014): the staged twin
# flips into the tree root via mv; a failing mv (the ENOSPC/kill race
# standing in) aborts NAMED, leaves no stranded twin, and fetch_kit
# exits 1 (no DIR marker). Executed only on the update.sh host — the
# install.sh twin is byte-identical in this arm (presence pins in
# section 6 cover both hosts' shape).
FIX="$WORK/fix-mvfail"
build_fixture "$FIX"
mkdir -p "$WORK/mvfail-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/mvfail-bin/mv"
chmod 755 "$WORK/mvfail-bin/mv"
run_fetch_kit "$UPDATE" "$FIX" PATH="$WORK/mvfail-bin:$SRVBIN:$PATH"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'could not stage the integrity manifest' &&
    [ -n "$RUN_BASE" ] &&
    [ ! -e "$RUN_BASE/SHA256SUMS" ] &&
    [ -z "$(find "$RUN_BASE" -name '*.opk-new.*' -print -quit 2>/dev/null)" ]; then
    pass "a failed manifest flip aborts named, leaves no twin (#1014)"
else
    fail "manifest flip failure arm (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3) twin=$(find "${RUN_BASE:-/nonexistent}" -name '*.opk-new.*' -print -quit 2>/dev/null))"
fi
assert_no_leftovers "$RUN_TMP" "manifest flip failure cleans its temps"

# 3k. the per-file staging guard's behavioral arm (the #1033 a A7
# coverage note): a counting mktemp stub passes calls 1-2 through to
# the real tool (the fetch tree base, then the manifest staging twin —
# proven consumed by the SHA256SUMS assert below) and fails from call
# 3, the first per-file twin. The per-file guard's own message tail
# ("— aborting") is leg-specific: the manifest leg's guard ends
# "cannot fetch the integrity manifest" instead.
FIX="$WORK/fix-callfail"
build_fixture "$FIX"
mkdir -p "$WORK/callfail-bin"
rm -f "${WORK:?}/callfail-cnt"
cat >"$WORK/callfail-bin/mktemp" <<FAKE
#!/bin/sh
_n=\$(( \$(cat "$WORK/callfail-cnt" 2>/dev/null || echo 0) + 1 ))
echo "\$_n" >"$WORK/callfail-cnt"
if [ "\$_n" -ge 3 ]; then
    echo "mktemp: stubbed per-file failure" >&2
    exit 1
fi
exec "$(command -v mktemp)" "\$@"
FAKE
chmod 755 "$WORK/callfail-bin/mktemp"
run_fetch_kit "$UPDATE" "$FIX" PATH="$WORK/callfail-bin:$SRVBIN:$PATH"
if [ "$RUN_RC" -ne 0 ] &&
    printf '%s' "$RUN_OUT" | grep -q 'mktemp failed (staging dir unwritable?) — aborting' &&
    [ -n "$RUN_BASE" ] &&
    [ -f "$RUN_BASE/SHA256SUMS" ]; then
    pass "the per-file staging guard fires on call 3 (manifest twin flipped first)"
else
    fail "per-file staging guard arm (rc=$RUN_RC out=$(printf '%s' "$RUN_OUT" | tail -3))"
fi
assert_no_leftovers "$RUN_TMP" "per-file guard abort cleans its temps"

# --- 4. ensure_local_file heal path ----------------------------------------------

FIX="$WORK/fix-elf"
build_fixture "$FIX"
# A partially staged tree (one file missing) + the fetched manifest --
# the resolve context update.sh establishes before the heal loop.
ELF_ROOT="$WORK/elf-tree"
mkdir -p "$ELF_ROOT/files"
cp "$FIX/SHA256SUMS" "$ELF_ROOT/SHA256SUMS"
for _fi_n in $KIT_LIST; do
    [ "$_fi_n" = "VERSION" ] && continue
    [ "$_fi_n" = "opencode-permissions-kit-lib/sh/ui.sh" ] && continue
    mkdir -p "$ELF_ROOT/files/$(dirname "$_fi_n")"
    printf 'fixture-body %s\n' "$_fi_n" >"$ELF_ROOT/files/$_fi_n"
done
extract_sums_helpers "$UPDATE" >"$WORK/helpers.sh"
extract_func "$UPDATE" ensure_local_file >"$WORK/elf.fn"
_fi_tmpelf="$(work_new "$WORK/tmp-elf.XXXXXX")"
_fi_elfscript='
    _tmp_track() { :; }
    . "$2"
    eval "$(cat "$3")"
    _fk_sums="$4"
    ensure_local_file "opencode-permissions-kit-lib/sh/ui.sh"
'
_fi_out="$(TMPDIR="$_fi_tmpelf" env KIT_BASE_URL="file://$FIX" \
    KIT_BASE_ROOT="$FIX" FILES_ROOT="$ELF_ROOT/files" PATH="$SRVBIN:$PATH" \
    sh -c "$_fi_elfscript" elfrun _ "$WORK/helpers.sh" "$WORK/elf.fn" \
    "$ELF_ROOT/SHA256SUMS" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -eq 0 ] &&
    [ "$(cat "$ELF_ROOT/files/opencode-permissions-kit-lib/sh/ui.sh" 2>/dev/null)" = \
        "fixture-body opencode-permissions-kit-lib/sh/ui.sh" ]; then
    pass "ensure_local_file: verified re-fetch lands the healed file"
else
    fail "ensure_local_file: verified re-fetch lands the healed file (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -3))"
fi
# 4b. tampered remote body: no heal into the deploy tree.
rm -f "${ELF_ROOT:?}/files/opencode-permissions-kit-lib/sh/ui.sh"
printf 'evil-heal\n' >>"$FIX/files/opencode-permissions-kit-lib/sh/ui.sh"
_fi_out="$(TMPDIR="$_fi_tmpelf" env KIT_BASE_URL="file://$FIX" \
    KIT_BASE_ROOT="$FIX" FILES_ROOT="$ELF_ROOT/files" PATH="$SRVBIN:$PATH" \
    sh -c "$_fi_elfscript" elfrun _ "$WORK/helpers.sh" "$WORK/elf.fn" \
    "$ELF_ROOT/SHA256SUMS" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -ne 0 ] &&
    printf '%s' "$_fi_out" | grep -q 'SHA256 mismatch' &&
    [ ! -e "$ELF_ROOT/files/opencode-permissions-kit-lib/sh/ui.sh" ]; then
    pass "ensure_local_file: tampered re-fetch aborts, nothing staged"
else
    fail "ensure_local_file: tampered re-fetch aborts, nothing staged (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -3))"
fi
if [ -z "$(ls -A "$_fi_tmpelf" 2>/dev/null)" ] &&
    [ -z "$(find "$ELF_ROOT" -name '*.opk-new.*' -print -quit 2>/dev/null)" ]; then
    pass "ensure_local_file failure path leaves no temp (TMPDIR + staging dir)"
else
    fail "ensure_local_file failure path leaves no temp (tmp=$(ls -A "$_fi_tmpelf") tree=$(find "$ELF_ROOT" -name '*.opk-new.*' -print -quit 2>/dev/null))"
fi

# 4c. the staged-flip contract (issue #1014): the heal stages BESIDE
# the destination, and a FAILED flip (an mv stub standing in for the
# ENOSPC/kill race on the rename) aborts with the named cause, leaves
# the target absent and removes the staging twin. The earlier bare mv
# shape died unnamed and leaked its temp in a trap-less context; the
# beside-destination staging location itself is what makes the flip a
# rename (a TMPDIR stage could cross a filesystem boundary and
# degenerate to truncate-then-copy onto the live file). The fixture
# body is restored first — 4b tampered it, and this arm needs a SOUND
# fetch so the flow reaches the flip.
printf 'fixture-body opencode-permissions-kit-lib/sh/ui.sh\n' \
    >"$FIX/files/opencode-permissions-kit-lib/sh/ui.sh"
mkdir -p "$WORK/mvfail-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/mvfail-bin/mv"
chmod 755 "$WORK/mvfail-bin/mv"
rm -f "${ELF_ROOT:?}/files/opencode-permissions-kit-lib/sh/ui.sh"
_fi_out="$(TMPDIR="$_fi_tmpelf" env KIT_BASE_URL="file://$FIX" \
    KIT_BASE_ROOT="$FIX" FILES_ROOT="$ELF_ROOT/files" \
    PATH="$WORK/mvfail-bin:$SRVBIN:$PATH" \
    sh -c "$_fi_elfscript" elfrun _ "$WORK/helpers.sh" "$WORK/elf.fn" \
    "$ELF_ROOT/SHA256SUMS" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -ne 0 ] &&
    printf '%s' "$_fi_out" | grep -q 'could not stage' &&
    printf '%s' "$_fi_out" | grep -qF 'opencode-permissions-kit-lib/sh/ui.sh' &&
    [ ! -e "$ELF_ROOT/files/opencode-permissions-kit-lib/sh/ui.sh" ] &&
    [ -z "$(find "$ELF_ROOT" -name '*.opk-new.*' -print -quit 2>/dev/null)" ] &&
    [ -z "$(ls -A "$_fi_tmpelf" 2>/dev/null)" ]; then
    pass "a failed flip aborts named and leaves no temp (TMPDIR + staging dir, #1014)"
else
    fail "ensure_local_file failed-flip arm (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -3) tmp=$(ls -A "$_fi_tmpelf" 2>/dev/null) tree=$(find "$ELF_ROOT" -name '*.opk-new.*' -print -quit 2>/dev/null))"
fi

# 4d. the planted-directory gate (#1033 a A3): a DIRECTORY at the
# destination name must refuse loud BEFORE any staging — the flip
# would otherwise relocate the twin INSIDE the dir and report success
# (GNU mv's dest-is-dir handling, rc 0; probed in the round-a
# verification scratch). The ordering clauses are pinned, not just
# claimed (#1033 b B3): the curl on this arm's PATH is a RECORDING
# stub — it drops a marker file, then serves the fixture — so a gate
# relocated below curl reddens on the marker assert. The dir stays,
# no twin ever exists, curl never runs (the gate precedes it).
rm -f "${ELF_ROOT:?}/files/opencode-permissions-kit-lib/sh/ui.sh"
mkdir -p "$ELF_ROOT/files/opencode-permissions-kit-lib/sh/ui.sh"
mkdir -p "$WORK/recurl-bin"
cat >"$WORK/recurl-bin/curl" <<FAKE
#!/bin/sh
: >"$WORK/recurl-marker"
exec "$SRVBIN/curl" "\$@"
FAKE
chmod 755 "$WORK/recurl-bin/curl"
rm -f "${WORK:?}/recurl-marker"
_fi_out="$(TMPDIR="$_fi_tmpelf" env KIT_BASE_URL="file://$FIX" \
    KIT_BASE_ROOT="$FIX" FILES_ROOT="$ELF_ROOT/files" \
    PATH="$WORK/recurl-bin:$SRVBIN:$PATH" \
    sh -c "$_fi_elfscript" elfrun _ "$WORK/helpers.sh" "$WORK/elf.fn" \
    "$ELF_ROOT/SHA256SUMS" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -ne 0 ] &&
    printf '%s' "$_fi_out" | grep -q 'is a directory — cannot re-fetch into it' &&
    [ -d "$ELF_ROOT/files/opencode-permissions-kit-lib/sh/ui.sh" ] &&
    [ -z "$(find "$ELF_ROOT" -name '*.opk-new.*' -print -quit 2>/dev/null)" ] &&
    [ ! -e "$WORK/recurl-marker" ]; then
    pass "a directory at the destination name refuses loud before staging (#1033 a A3)"
else
    fail "ensure_local_file planted-directory arm (rc=$_fi_rc marker=$([ -e "$WORK/recurl-marker" ] && echo set || echo unset) out=$(printf '%s' "$_fi_out" | tail -3))"
fi

# --- 5. update.sh tree verification (the old-fetcher window) ----------------------

extract_sums_helpers "$UPDATE" >"$WORK/helpers.sh"
extract_func "$UPDATE" _fk_sums_resolve >"$WORK/resolve.fn"
extract_func "$UPDATE" verify_fetched_tree >"$WORK/verify.fn"
_fi_script='
    _tmp_track() { :; }
    . "$2"
    eval "$(cat "$3")"
    eval "$(cat "$4")"
    _fk_sums_resolve || { printf "RESOLVE-FAIL\n"; exit 1; }
    verify_fetched_tree || { printf "VERIFY-FAIL\n"; exit 1; }
    printf "SUMS %s\n" "${_fk_sums:-none}"
'
_fi_tmptree="$(work_new "$WORK/tmp-tree.XXXXXX")"

# 5a. resolve fetches the manifest an old (pre-manifest) fetcher never
# pulled, then the tree verify passes -- the upgrade path into the
# SHA-verified era on an already-installed machine.
FIX="$WORK/fix-tree"
build_fixture "$FIX"
TREE_A="$WORK/tree-a"
cp -R "$FIX" "$TREE_A"
rm -f "${TREE_A:?}/SHA256SUMS"
_fi_out="$(TMPDIR="$_fi_tmptree" env _FETCH_TREE="$TREE_A" \
    FILES_ROOT="$TREE_A/files" KIT_BASE_URL="file://$FIX" KIT_BASE_ROOT="$FIX" \
    PATH="$SRVBIN:$PATH" sh -c "$_fi_script" treerun _ \
    "$WORK/helpers.sh" "$WORK/resolve.fn" "$WORK/verify.fn" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -eq 0 ] &&
    printf '%s' "$_fi_out" | grep -qF "SUMS $TREE_A/SHA256SUMS"; then
    pass "old-fetcher window: resolve pulls the missing manifest, tree verifies"
else
    fail "old-fetcher window: resolve pulls the missing manifest, tree verifies (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -3))"
fi
if [ -f "$TREE_A/SHA256SUMS" ]; then
    pass "the fetched manifest persisted in the staging tree"
else
    fail "the fetched manifest persisted in the staging tree"
fi

# 5b. tampered staged tree: the whole-tree gate refuses before deploy.
# A1 pin (#493 a): the refusal must NOT offer the KIT_SHA_VERIFY=0
# bypass -- verification ran and failed; the hint would invite
# deploying exactly the refused content.
printf 'staged-corruption\n' >>"$TREE_A/files/etc/umask.sh"
_fi_out="$(TMPDIR="$_fi_tmptree" env _FETCH_TREE="$TREE_A" \
    FILES_ROOT="$TREE_A/files" KIT_BASE_URL="file://$FIX" KIT_BASE_ROOT="$FIX" \
    PATH="$SRVBIN:$PATH" sh -c "$_fi_script" treerun _ \
    "$WORK/helpers.sh" "$WORK/resolve.fn" "$WORK/verify.fn" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -ne 0 ] &&
    printf '%s' "$_fi_out" | grep -q 'failed the SHA256SUMS verification' &&
    printf '%s' "$_fi_out" | grep -qF 'etc/umask.sh' &&
    ! printf '%s' "$_fi_out" | grep -q 'KIT_SHA_VERIFY=0'; then
    pass "tampered staged tree fails verify_fetched_tree before deploy (no bypass hint)"
else
    fail "tampered staged tree fails verify_fetched_tree before deploy, without the bypass hint (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -3))"
fi

# 5c. checkout carve-out: no _FETCH_TREE and no manifest anywhere --
# resolve must not reach for the network (PATH carries neither curl nor
# mktemp; a wrong fetch dies loudly at _kit_sums_fetch's first external,
# whichever it is -- #493 a C5) and verify is an rc 0 no-op: a dirty
# checkout must not read as a corrupted fetch.
_fi_tmp5c="$(work_new "$WORK/tmp-5c.XXXXXX")"
mkdir -p "$_fi_tmp5c/files"
_fi_out="$(TMPDIR="$_fi_tmp5c" env _FETCH_TREE="" FILES_ROOT="$_fi_tmp5c/files" \
    KIT_BASE_URL="file://$FIX" PATH="$NOCURLBIN" \
    sh -c "$_fi_script" treerun _ \
    "$WORK/helpers.sh" "$WORK/resolve.fn" "$WORK/verify.fn" 2>&1)"
_fi_rc=$?
if [ "$_fi_rc" -eq 0 ] && printf '%s' "$_fi_out" | grep -q '^SUMS none$'; then
    pass "checkout run without a manifest: resolve + verify are no-ops"
else
    fail "checkout run without a manifest: resolve + verify are no-ops (rc=$_fi_rc out=$(printf '%s' "$_fi_out" | tail -2))"
fi

# --- 5b. make sums recipe: mktemp temp + mode preservation (#937 B4/B8) ----------
# Functional arms run the REAL Makefile recipe in a scratch clone (the
# recipe's full input set: Makefile, VERSION, gen-sums.sh, the whole
# files/ tree). Sandbox-safe: reads from the repo, writes only under
# $WORK. The seeded manifest is stale so the mv path — the only path
# that can drift a mode — actually executes.
_mk_repo="$WORK/mkrepo"
mkdir -p "$_mk_repo/scripts"
cp "$MAKEFILE" "$_mk_repo/Makefile"
cp "$REPO/VERSION" "$_mk_repo/VERSION"
cp "$GENSUMS" "$_mk_repo/scripts/gen-sums.sh"
cp -R "$REPO/files" "$_mk_repo/files"
# 5b-1. mode preservation (the commissioned arm): a stale manifest seeded
# at 664 must STILL be 664 after a regen under umask 077 — the old
# redirect+mv chain rode the invoker umask into the tree and dropped the
# group-read bit kit-managed checkouts rely on (#819 class).
cp "$REPO/SHA256SUMS" "$_mk_repo/SHA256SUMS"
printf 'stale-seed  files/no-such-file\n' >>"$_mk_repo/SHA256SUMS"
chmod 664 "$_mk_repo/SHA256SUMS"
_mk_rc=0
(umask 077 && make -C "$_mk_repo" sums) >"$WORK/mk-sums.log" 2>&1 || _mk_rc=$?
_mk_mode="$(stat -c %a "$_mk_repo/SHA256SUMS" 2>/dev/null)"
if [ "$_mk_rc" -eq 0 ] && [ "$_mk_mode" = "664" ] &&
    cmp -s "$_mk_repo/SHA256SUMS" "$REPO/SHA256SUMS"; then
    pass "make sums preserves the manifest mode under umask 077 (664, #937 B4)"
else
    fail "make sums mode/refresh drifted (rc=$_mk_rc mode=$_mk_mode)"
fi
# 5b-2. bootstrap: a missing manifest (deleted locally; the fresh-clone
# state before the first commit) must still regenerate — the mode arm is
# skipped, nothing to preserve.
mv "$_mk_repo/SHA256SUMS" "$WORK/mk-sums-moved-away"
_mk_rc=0
make -C "$_mk_repo" sums >"$WORK/mk-sums2.log" 2>&1 || _mk_rc=$?
if [ "$_mk_rc" -eq 0 ] && [ -f "$_mk_repo/SHA256SUMS" ] &&
    [ "$(stat -c %a "$_mk_repo/SHA256SUMS" 2>/dev/null)" = "664" ] &&
    cmp -s "$_mk_repo/SHA256SUMS" "$REPO/SHA256SUMS"; then
    pass "make sums bootstraps a missing manifest at the house 664 (#976 a Q2)"
else
    fail "make sums bootstrap failed (rc=$_mk_rc mode=$(stat -c %a "$_mk_repo/SHA256SUMS" 2>/dev/null))"
fi
# 5b-3. fresh path + temp cleanup: one more run over the now-fresh
# manifest takes the cmp-equal path (no mv), so the temp-cleanup check
# below observes exactly the arm whose rm it guards — the check sits
# AFTER that run, never before it (a leftovers pin over a fresh-path
# leak is blind while the fresh path has not executed yet, sabotage
# cycle 6a this wave).
_mk_rc=0
make -C "$_mk_repo" sums >"$WORK/mk-sums3.log" 2>&1 || _mk_rc=$?
_grep_fresh=$(grep -c 'already fresh' "$WORK/mk-sums3.log" || true)
_mk_leftovers=$(find "$_mk_repo" -maxdepth 1 -name 'SHA256SUMS.*tmp*' | wc -l | tr -d ' ')
if [ "$_mk_rc" -eq 0 ] && [ "$_grep_fresh" -ge 1 ] && [ "$_mk_leftovers" -eq 0 ]; then
    pass "make sums fresh path is idempotent and leaves no temp behind"
else
    fail "make sums fresh path/cleanup drifted (rc=$_mk_rc fresh=$_grep_fresh leftovers=$_mk_leftovers)"
fi
# 5b-4. mid-run destination swap (#1177 point 1): a concurrent writer
# swapping the tracked manifest for a DIRECTORY between the entry refusal
# and the mv makes mv move the temp INSIDE it and return 0 over a broken
# tree (a "regenerated" row over no manifest at all). Deterministic probe:
# the clone's gen-sums.sh is a wrapper that emits the real manifest and
# THEN performs the swap — by then the recipe already owns the temp (its
# stdout redirect), and cmp against a directory fails, so the replace path
# reaches the mv. Sandbox: the wrapper's relative rm/mkdir run under
# make -C's cwd, the scratch repo; the real generator is referenced by the
# suite's $GENSUMS variable, baked at write time.
cp "$GENSUMS" "$_mk_repo/scripts/gen-sums.sh"
cat >"$_mk_repo/scripts/gen-sums.sh" <<EOF
sh "$GENSUMS"
rm -f SHA256SUMS
mkdir SHA256SUMS
EOF
_mk_rc=0
make -C "$_mk_repo" sums >"$WORK/mk-sums4.log" 2>&1 || _mk_rc=$?
if [ "$_mk_rc" -ne 0 ] &&
    grep -q 'SHA256SUMS turned into a directory mid-run' "$WORK/mk-sums4.log" &&
    [ -d "$_mk_repo/SHA256SUMS" ] &&
    [ "$(find "$_mk_repo" -maxdepth 1 -name 'SHA256SUMS.*tmp*' | wc -l | tr -d ' ')" -eq 0 ]; then
    pass "make sums refuses a manifest swapped to a directory mid-run (#1177 point 1)"
else
    fail "make sums mid-run destination swap not refused (rc=$_mk_rc)"
fi

# 5b-5. source pins (the literals are the MAKE-ESCAPED file bytes —
# $$ in the recipe source — and live_src strips comments, so these
# target recipe code lines only).
check_live "Makefile sums temp is mktemp-shaped (#937 B8)" \
    "$MAKEFILE" -qF 'mktemp SHA256SUMS.tmp.XXXXXX'
check_live "Makefile sums rechecks the temp for a symlink swap (#937 B8)" \
    "$MAKEFILE" -qF '[ -L "$$_sums_tmp" ]'
check_live "Makefile sums records the destination mode (#937 B4)" \
    "$MAKEFILE" -qF 'stat -c %a SHA256SUMS'
check_live "Makefile sums chmods the recorded mode onto the temp (#937 B4)" \
    "$MAKEFILE" -qF 'chmod "$$_sums_mode"'
check_live "Makefile sums refuses a directory swapped onto the manifest (#1177 point 1)" \
    "$MAKEFILE" -qF '[ -d SHA256SUMS ]'
check_absent "Makefile sums has no PID-predictable temp name (#937 B8)" \
    "$MAKEFILE" -F 'SHA256SUMS.$$$$.tmp'

# --- 6. wiring pins (source-level) ------------------------------------------------

# B6 pin (#493 a): the marker range must capture ONLY the helper block.
# An over-capture (the second block header once shared the start
# pattern's prefix) would drag update.sh's flow code into every inner
# eval; _fk_sums_resolve lives after the end marker by construction.
extract_sums_helpers "$UPDATE" >"$WORK/helpers-pin.sh"
if grep -q '_fk_sums_resolve' "$WORK/helpers-pin.sh" ||
    grep -q 'exec bash' "$WORK/helpers-pin.sh"; then
    fail "helper extraction stops at the end marker (over-capture, B6)"
else
    pass "helper extraction stops at the end marker (B6)"
fi
if grep -q '^_kit_sums_check() {' "$WORK/helpers-pin.sh"; then
    pass "helper extraction carries the four helpers (B6 sane leg)"
else
    fail "helper extraction carries the four helpers (B6 sane leg)"
fi

check_live "update.sh gates the fetch loop on KIT_SHA_VERIFY" "$UPDATE" -qF 'KIT_SHA_VERIFY:-1'
check_live "install.sh gates the fetch loop on KIT_SHA_VERIFY (twin)" "$INSTALL" -qF 'KIT_SHA_VERIFY:-1'
# #1195 rows 19-20: the verify-before-mv claims as NR-compare order
# pins (the #1023 shape) — the staged temp must pass _kit_sums_check
# before it is moved into the fetch tree. Missing anchor reds loud.
_fiv_lines="$(live_src "$UPDATE" | grep -nF \
    -e '_kit_sums_check "$_fk_tmp" "$f" "$_fk_sums"' \
    -e 'mv "$_fk_tmp" "$_fk_dst"' || true)"
_fiv_verify="$(printf '%s\n' "${_fiv_lines:-}" | grep -F '_kit_sums_check' | cut -d: -f1)"
_fiv_mv="$(printf '%s\n' "${_fiv_lines:-}" | grep -F 'mv "$_fk_tmp"' | cut -d: -f1)"
if [ -n "${_fiv_verify:-}" ] && [ -n "${_fiv_mv:-}" ] &&
    [ "${_fiv_verify:-0}" -lt "${_fiv_mv:-0}" ]; then
    pass "update.sh verifies each staged temp before the mv (order pin, #478)"
else
    fail "update.sh verify/mv order (verify=${_fiv_verify:-} mv=${_fiv_mv:-}) (#478)"
fi
_fii_lines="$(live_src "$INSTALL" | grep -nF \
    -e '_kit_sums_check "$_fk_tmp" "$f" "$_fk_sums"' \
    -e 'mv "$_fk_tmp" "$_fk_dst"' || true)"
_fii_verify="$(printf '%s\n' "${_fii_lines:-}" | grep -F '_kit_sums_check' | cut -d: -f1)"
_fii_mv="$(printf '%s\n' "${_fii_lines:-}" | grep -F 'mv "$_fk_tmp"' | cut -d: -f1)"
if [ -n "${_fii_verify:-}" ] && [ -n "${_fii_mv:-}" ] &&
    [ "${_fii_verify:-0}" -lt "${_fii_mv:-0}" ]; then
    pass "install.sh verifies each staged temp before the mv (order pin, #478)"
else
    fail "install.sh verify/mv order (verify=${_fii_verify:-} mv=${_fii_mv:-}) (#478)"
fi
# Presence-of-CALL only, anchored to the indented statement (the bare
# name also matches the function DEFINITION, col 0, and its comment
# mentions; the functional 5b arm extracts the function directly). The
# description deliberately claims presence, not order — #493 a C4: a
# pin must not claim what it does not check.
check_live "update.sh calls the whole-tree verify (call site anchored)" "$UPDATE" -Eq '^[[:space:]]+verify_fetched_tree$'
check_live "update.sh heals through the verified path (ensure_local_file gate)" "$UPDATE" -qF 're-fetched $_f_disp failed the SHA256SUMS check'
check_live "update.sh names the break-glass in the abort messages" "$UPDATE" -qF 'KIT_SHA_VERIFY=0 disables verification'
check_live "install.sh names the break-glass too (twin)" "$INSTALL" -qF 'KIT_SHA_VERIFY=0 disables verification'
# The #1014 staged-flip shape: every fetch staging mktemp carries a
# beside-destination template — the same-filesystem property that
# keeps the flip a rename, pinned structurally per host and leg (the
# behavioral flip-failure arms in 3j/4c execute the update.sh side).
check_live "update.sh stages the manifest beside its destination (#1014)" "$UPDATE" -qF 'mktemp "$_ksf_base/SHA256SUMS.opk-new.XXXXXX"'
check_live "install.sh stages the manifest beside its destination (twin, #1014)" "$INSTALL" -qF 'mktemp "$_ksf_base/SHA256SUMS.opk-new.XXXXXX"'
check_live "update.sh stages each file beside its destination (#1014)" "$UPDATE" -qF 'mktemp "$_fk_dst.opk-new.XXXXXX"'
check_live "install.sh stages each file beside its destination (twin, #1014)" "$INSTALL" -qF 'mktemp "$_fk_dst.opk-new.XXXXXX"'
check_live "ensure_local_file stages beside the live destination (#1014)" "$UPDATE" -qF 'mktemp "$FILES_ROOT/$f.opk-new.XXXXXX"'

# --- #1076 pr 2: the fetch-row family drive (shared construct) --------------------
# Hostile bytes planted at the value seams; the REAL code renders the
# twin rows. Three routes, one construct:
#   a) update.sh's fetch loop with a hostile KIT_FILES entry (the
#      harness's own KIT_LIST seam, saved/restored around the run):
#      the "fetching" row renders the A4 '?'-mask and the 404 arm
#      renders the could-not-fetch row's $f operand twin. The row's
#      $_fk_url operand STAYS RAW by the recorded S4 disposition, so
#      this leg has NO whole-output ESC-absence assertion — the
#      scrubbed twin fragments are the assertion (the handover's
#      scoped-absence form).
#   b) update.sh's ensure_local_file with hostile $f AND $FILES_ROOT
#      (the parameter seam): the planted-directory refusal renders
#      both A4 twins.
#   c) install.sh's _kit_sums_fetch with a hostile staging base and a
#      failing mv (the flip seam): the stage-failure row renders the
#      C0+DEL read-back twin (printf-side).
_1076fi_kl="$KIT_LIST"
_1076fi_kc="$KIT_COUNT"
KIT_LIST="VERSION x$(printf '\033')y"
run_fetch_kit "$UPDATE" "$FIX"
KIT_LIST="$_1076fi_kl"
KIT_COUNT="$_1076fi_kc"
if printf '%s' "$RUN_OUT" | grep -qF 'fetching x?y ...' &&
    printf '%s' "$RUN_OUT" | grep -qF 'could not fetch x?y from'; then
    pass "fetch-row family: the KIT_FILES twin '?'-masks the hostile name through the real loop, both rows (#1076 pr 2)"
else
    fail "fetch-row family loop leg failed (out=$(printf '%s' "$RUN_OUT" | tr -d '\000-\037\177' | tail -3)) (#1076 pr 2)"
fi

extract_func "$UPDATE" ensure_local_file >"$WORK/elf1076.fn"
if [ -s "$WORK/elf1076.fn" ]; then
    _1076ef_out=$(
        sh -c '
            _tmp_track() { :; }
            FILES_ROOT="$1/fr$(printf "\033")oot"
            mkdir -p "$FILES_ROOT/f$(printf "\033")ile"
            . "$2"
            ensure_local_file "f$(printf "\033")ile"
        ' _ "$WORK" "$WORK/elf1076.fn" 2>&1
    ) || true
    if printf '%s' "$_1076ef_out" | grep -qF 'fr?oot/f?ile is a directory' &&
        ! printf '%s' "$_1076ef_out" | grep -q "$(printf '\033')"; then
        pass "ensure_local_file: the planted-directory refusal renders both A4 twins (#1076 pr 2)"
    else
        fail "ensure_local_file drive leg failed (out=$(printf '%s' "$_1076ef_out" | tr -d '\000-\037\177')) (#1076 pr 2)"
    fi
else
    fail "ensure_local_file extractable (#1076 pr 2 drive skipped)"
fi

extract_func "$INSTALL" _kit_sums_fetch >"$WORK/ksf1076.fn"
if [ -s "$WORK/ksf1076.fn" ]; then
    _1076ks_out=$(
        sh -c '
            _tmp_track() { :; }
            curl() { printf "%s  files/x\n" "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" > "$4"; }
            mv() { return 1; }
            . "$2"
            _kbase="$1/ksf$(printf "\033")d"
            mkdir -p "$_kbase"
            _kit_sums_fetch "$_kbase"
        ' _ "$WORK" "$WORK/ksf1076.fn" 2>&1
    ) || true
    if printf '%s' "$_1076ks_out" | grep -qF 'ksfd — aborting' &&
        ! printf '%s' "$_1076ks_out" | grep -q "$(printf '\033')"; then
        pass "_kit_sums_fetch: the stage-failure row renders the C0+DEL read-back twin printf-side, ESC deleted (#1076 pr 2)"
    else
        fail "_kit_sums_fetch drive leg failed (out=$(printf '%s' "$_1076ks_out" | tr -d '\000-\037\177')) (#1076 pr 2)"
    fi
else
    fail "_kit_sums_fetch extractable (#1076 pr 2 drive skipped)"
fi

# --- #1076 pr 2: row + construct pins ---------------------------------------------
# ONE row pin per converted row no other test covers (rows already
# pinned by updated #1075/#478 pins are skipped and named in the PR
# body); fragment uniqueness checked with grep -cF at pin-writing time.
check_live "install.sh manifest-stage row renders the twin (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq 'into $_ksf_base_disp — aborting'
check_live "install.sh no-unique-entry row renders the twin (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq "no unique SHA256SUMS entry for '\$_ksc_name_disp'"
check_live "install.sh mismatch row renders the twin (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq 'SHA256 mismatch for $_ksc_name_disp'
check_live "install.sh fetching row renders the twin (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq 'fetching $_f_disp ...'
check_live "install.sh could-not-fetch row renders the f twin, URL stays raw (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq 'could not fetch $_f_disp from $_fk_url'
check_live "install.sh stage row renders the twin (row pin, #1076 pr 2)" \
    "$INSTALL" -Fq 'could not stage $_f_disp into the fetch tree'
_1076fi_ikn="$(live_src "$INSTALL" | grep -cF '_ksc_name_disp="$(printf' || true)"
if [ "$_1076fi_ikn" = 2 ]; then
    pass "install.sh manifest-ref construct armed at 2 sites (count pin, #1076 pr 2)"
else
    fail "install.sh manifest-ref construct: $_1076fi_ikn of 2 assignment sites (#1076 pr 2)"
fi
_1076fi_ifn="$(live_src "$INSTALL" | grep -cF '_f_disp="$(printf' || true)"
if [ "$_1076fi_ifn" = 3 ]; then
    pass "install.sh KIT_FILES construct armed at 3 sites (count pin, #1076 pr 2)"
else
    fail "install.sh KIT_FILES construct: $_1076fi_ifn of 3 assignment sites (#1076 pr 2)"
fi
check_live "install.sh ksf construct (construct pin, #1076 pr 2)" \
    "$INSTALL" -Fq '_ksf_base_disp="$(printf'
check_live "update.sh manifest-stage row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'into $_ksf_base_disp — aborting'
check_live "update.sh no-unique-entry row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq "no unique SHA256SUMS entry for '\$_ksc_name_disp'"
check_live "update.sh mismatch row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'SHA256 mismatch for $_ksc_name_disp'
check_live "update.sh fetching row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'fetching $_f_disp ...'
check_live "update.sh could-not-fetch row renders the f twin, URL stays raw (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'could not fetch $_f_disp from $_fk_url'
check_live "update.sh stage row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'could not stage $_f_disp into the fetch tree'
check_live "update.sh directory-refusal row renders both twins (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq '$_files_root_disp/$_f_disp is a directory'
check_live "update.sh re-fetching row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 're-fetching missing $_f_disp'
check_live "update.sh mktemp-guard row renders the twin (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'cannot re-fetch $_f_disp'
check_live "update.sh base-URL fetch row renders the f twin, URL stays raw (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'could not fetch $_f_disp from $KIT_BASE_URL'
check_live "update.sh stage-into-root row renders both twins (row pin, #1076 pr 2)" \
    "$UPDATE" -Fq 'could not stage $_f_disp into $_files_root_disp'
_1076fi_ukn="$(live_src "$UPDATE" | grep -cF '_ksc_name_disp="$(printf' || true)"
if [ "$_1076fi_ukn" = 2 ]; then
    pass "update.sh manifest-ref construct armed at 2 sites (count pin, #1076 pr 2)"
else
    fail "update.sh manifest-ref construct: $_1076fi_ukn of 2 assignment sites (#1076 pr 2)"
fi
_1076fi_ufn="$(live_src "$UPDATE" | grep -cF '_f_disp="$(printf' || true)"
if [ "$_1076fi_ufn" = 4 ]; then
    pass "update.sh KIT_FILES construct armed at 4 sites (count pin, #1076 pr 2)"
else
    fail "update.sh KIT_FILES construct: $_1076fi_ufn of 4 assignment sites (#1076 pr 2)"
fi
check_live "update.sh ksf construct (construct pin, #1076 pr 2)" \
    "$UPDATE" -Fq '_ksf_base_disp="$(printf'
# #1195 row 30: the hoisted claim as an NR-compare order pin (the
# #1023 shape) — the files-root twin must be armed before the first
# render that prints it. Missing anchor reds loud.
_fif_lines="$(live_src "$UPDATE" | grep -nF \
    -e '_files_root_disp="$(printf' \
    -e 'is a directory — cannot re-fetch into it' || true)"
_fif_twin="$(printf '%s\n' "${_fif_lines:-}" | grep -F '_files_root_disp="$(printf' | cut -d: -f1)"
_fif_render="$(printf '%s\n' "${_fif_lines:-}" | grep -F 'cannot re-fetch' | cut -d: -f1)"
if [ -n "${_fif_twin:-}" ] && [ -n "${_fif_render:-}" ] &&
    [ "${_fif_twin:-0}" -lt "${_fif_render:-0}" ]; then
    pass "update.sh files-root construct hoisted before the first render (order pin, #1076 pr 2)"
else
    fail "update.sh files-root arm order (twin=${_fif_twin:-} render=${_fif_render:-}) (#1076 pr 2)"
fi
check_live "install.sh expected-digest row renders the twin (row pin, #1076 pr 2 round a S1)" \
    "$INSTALL" -Fq 'expected: $_ksc_want_show'
check_live "install.sh expected-digest construct (construct pin, #1076 pr 2 round a S1)" \
    "$INSTALL" -Fq '_ksc_want_show="$(printf'

suite_done "fetch integrity tests"
