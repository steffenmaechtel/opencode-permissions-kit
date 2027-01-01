#!/bin/sh
# Unit tests for the git heal hooks subsystem (issue #671):
#
#   files/opencode-permissions-kit-lib/git-heal/heal-index-head --
#     narrow root heal (executed by the hooks via the sudoers grant):
#     argument/allowlist/shape refusals, symlink + hardlink operand
#     skips, the chown-failure and log-failure arms (the chown-failed
#     rows ride the audit log since #820 G6), the successful heal's
#     audit lines.
#   files/opencode-permissions-kit-lib/git-heal/hooks/post-* -- the
#     five identical developer-side hook bodies: byte-identity, the
#     MEASURED carrier matrix (post-checkout on checkout/switch,
#     post-index-change on add/reset/commit + stale-cache status, no
#     fire on fresh-cache status, post-merge on ff-pull, post-rewrite
#     on rebase, post-commit after the commit's final index rename --
#     the #1086 END-state pins observe WHICH index a heal saw --,
#     common-dir resolution for worktrees), the hard no-op outside
#     kit-managed roots, projects.conf comment tolerance, and the
#     fail-loud sudo-failed arm.
#   files/opencode-permissions-kit-lib/sh/git-heal-core.sh -- the
#     `opk git-heal` logic: state machine (off/on/foreign/unknown),
#     `on` (pieces gate, sudoers re-render, dev gitconfig write,
#     one-time heal sweep), `off` (kit-owned value only), usage rc 64,
#     the dispatcher loop-guard marker.
#
# Root code runs UNPRIVILEGED here: the heal script's root gate is
# relaxed via its documented GH_ALLOW_NONROOT override and chowns to
# the running user (a permitted no-op chown whose rc + audit line are
# the observables); the real two-uid ownership flip is pinned by the
# e2e suites. Hooks execute the heal through a stub sudo (exec "$@"),
# so the whole carrier matrix runs as this user on scratch repos.
# Run: sh tests/unit/test-git-heal-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_FILES="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib"
HEAL="$REPO_FILES/git-heal/heal-index-head"
HOOKS="$REPO_FILES/git-heal/hooks"
CORE="$REPO_FILES/sh/git-heal-core.sh"
INSTALL="$SCRIPT_DIR/../../files/install.sh"
UPDATE="$REPO_FILES/management/update.sh"
DEPLOY_LIB="$REPO_FILES/sh/deploy-lib.sh"
DOCS_HEAL_HOWTO="$SCRIPT_DIR/../../docs/how-to/git-heal-hooks.md"
DOCS_SECURITY_MODEL="$SCRIPT_DIR/../../docs/concepts/security-model.md"
DOCS_FILES_REF="$SCRIPT_DIR/../../docs/reference/files.md"

# Shared harness (issue #394): pass/fail/assert_eq + the work registry
# (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"

# AD5 (issue #1012 d AD5, e close-out): _ghc_pt_target arms the display
# twin and all SIX skip rows render it — COUNT-based over the function
# range (the AC4 lesson). Round d recorded the rows as the explicit
# next-wave scoping decision; this closes it.
_ad5_n="$(sed -n '/^_ghc_pt_target() {/,/^}$/p' "$CORE" | grep -cF '_ghc_pt_show' || true)"
if [ "${_ad5_n:-0}" -eq 8 ]; then
    pass "git-heal pointer skip rows render the stripped path (arming + 7 rows, the gate row joined in #1317 a H2) (#1012 d AD5)"
else
    fail "git-heal: the pointer skip display family found ${_ad5_n:-0} of 8 (#1012 d AD5, #1317 a H2)"
fi
# AF2 (issue #1012 f): the foreign-value refusal details render the
# git-config-derived hooksPath value STRIPPED — twins armed in both
# functions (#846 idiom). COUNT-based per function range (arming +
# render = 2), the AC4 pattern.
_af2_on_n="$(sed -n '/^_git_heal_on() {/,/^}$/p' "$CORE" | grep -cF '_ghc_on_cur_show' || true)"
if [ "${_af2_on_n:-0}" -eq 2 ]; then
    pass "git-heal on: foreign-value detail renders the stripped value (#1012 f AF2)"
else
    fail "git-heal: the on foreign-value display family found ${_af2_on_n:-0} of 2 (#1012 f AF2)"
fi
_af2_off_n="$(sed -n '/^_git_heal_off() {/,/^}$/p' "$CORE" | grep -cF '_ghc_off_cur_show' || true)"
if [ "${_af2_off_n:-0}" -eq 2 ]; then
    pass "git-heal off: foreign-value detail renders the stripped value (#1012 f AF2)"
else
    fail "git-heal: the off foreign-value display family found ${_af2_off_n:-0} of 2 (#1012 f AF2)"
fi
# AG3 (issue #1012 g): the two find-derived operand rows render the
# .git path STRIPPED (inline strips — the control-byte skip covers
# pointer targets only, so classic .git entries need the render net).
_ag3_n="$(sed -n '/^_git_heal_on() {/,/^}$/p' "$CORE" | grep -cF '$_ghc_on_gd" | tr -d' || true)"
if [ "${_ag3_n:-0}" -eq 2 ]; then
    pass "git-heal: find-derived operand rows render the stripped path (2) (#1012 g AG3)"
else
    fail "git-heal: the find-derived display family found ${_ag3_n:-0} of 2 (#1012 g AG3)"
fi
# G3 (issue #964): the status foreign rows render the git-config-derived
# hooksPath value STRIPPED — the third sibling of the on/off twins
# (#1012 f AF2, the #846 idiom). The arm leg greps the FULL arming line
# (printf + the tr RANGE — a narrowed strip must red, pr-01059 a a6)
# and the count leg keeps armed+rendered = 2; both legs ride the
# comment-strip sed (the #261 survivor trap — the operand is a sed
# block, the inline strip is the sanctioned stdin shape).
_ghc_g3_block="$(sed -n '/^_git_heal_status() {/,/^}$/p' "$CORE" | sed 's/^[[:space:]]*#.*$//')"
_ghc_g3_arm="$(printf '%s\n' "$_ghc_g3_block" | grep -cF "_ghc_stt_cur_show=\"\$(printf '%s' \"\$_ghc_stt_cur\" | tr -d '\\000-\\037\\177')\"" || true)"
_ghc_g3_n="$(printf '%s\n' "$_ghc_g3_block" | grep -cF '_ghc_stt_cur_show' || true)"
if [ "${_ghc_g3_arm:-0}" -eq 1 ] && [ "${_ghc_g3_n:-0}" -eq 2 ]; then
    pass "git-heal status: foreign row renders the stripped value (#964 G3)"
else
    fail "git-heal: the status foreign display family found arm=${_ghc_g3_arm:-0} (want 1), n=${_ghc_g3_n:-0} (want 2) (#964 G3, pr-01059 a a6)"
fi
WORK="$(work_new)"

# The unit overrides every GH_* consumer documents (git-heal-core.sh
# and heal-index-head headers): allowlist, log, agent user, nonroot
# gate, library base, developer home, privileged-drop prefix. The
# matrix sudo stub strips leading sudo flags (-n and kin) and execs
# the command directly -- git prepends GIT_EXEC_PATH to the hook's
# PATH but passes the rest through unchanged (measured).
CONF="$WORK/projects.conf"
LOG="$WORK/heal.log"
mkdir -p "$WORK/sbin"
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do\n    case "$1" in\n    -*) shift ;;\n    *) break ;;\n    esac\ndone\nexec "$@"\n' >"$WORK/sbin/sudo"
chmod +x "$WORK/sbin/sudo"

# --- 1. heal-index-head: argument + allowlist refusals ----------------------------

mkdir -p "$WORK/r1"
printf '%s\n' "$WORK" >"$CONF"
: >"$LOG"

_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" "$HEAL" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'usage:'; then
    pass "heal: no argument is a loud usage error"
else
    fail "heal: usage arm (rc=$_hr_rc out=$_hr_out)"
fi

# Root-hermetic (#818 a T4): a root runner proceeds past the product's
# root gate, so the refusal row never renders there — gate + disclose,
# like the peers.
if [ "$(id -u)" != 0 ]; then
    _hr_rc=0
    _hr_out=$("$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'must run as root'; then
        pass "heal: non-root without the test override is refused"
    else
        fail "heal: root gate (rc=$_hr_rc out=$_hr_out)"
    fi
else
    echo "  pin skipped: root-gate refusal arm needs a non-root uid (the runner is root) (#818 a T4)"
fi

_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" "$HEAL" r1 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'not an absolute path'; then
    pass "heal: relative gitdir refused"
else
    fail "heal: relative arm (rc=$_hr_rc out=$_hr_out)"
fi

_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" "$HEAL" /tmp 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: gitdir outside the projects.conf roots refused"
else
    fail "heal: allowlist arm (rc=$_hr_rc out=$_hr_out)"
fi

# --- 1b. heal: conf-line reader gate (#674 a A1) — a hand-edited line
# never authorizes a heal. Arms run WITHOUT GH_CONF_RELAX (system-path
# and agent-home arms live) except where a relax arm is named — the
# form arms (absolute, dot/empty segment, whitespace, glob character
# #665) never relax.

printf '%s\n' "/etc" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): system path is never a project root: /etc' &&
    printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: system-path conf line skipped loudly, authorizes nothing"
else
    fail "heal: conf system-path arm (rc=$_hr_rc out=$_hr_out)"
fi

printf '%s\n' "relative/root" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): not an absolute root: relative/root'; then
    pass "heal: non-absolute conf line skipped"
else
    fail "heal: conf absolute arm (rc=$_hr_rc out=$_hr_out)"
fi

_ahome=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)
if [ -n "$_ahome" ]; then
    printf '%s\n' "$_ahome" >"$CONF"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
        "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 1 ] &&
        printf '%s' "$_hr_out" | grep -qF "skip (conf): agent home is never a project root: $_ahome"; then
        pass "heal: agent-home conf line skipped"
    else
        fail "heal: conf agent-home arm (rc=$_hr_rc out=$_hr_out)"
    fi
else
    # Loud skip row (#818 a T4/T3 duty): without it the pin vanishes
    # silently on hosts where getent cannot resolve a home (absent
    # binary included — the empty capture names no cause).
    echo "skip: agent-home conf arm did not run — getent could not resolve a home for $(id -un) here"
fi

# Developer whole-home conf line (#1214, the _ghc_root_ok/_gp_root_ok
# twins' arm joining this gate): the GH_DEV_HOME seam spells the
# refused home — the sandbox never touches real /home spellings. The
# lexical leg first, then the alias twin (the resolved leg: realpath
# collapses the link, the arm must refuse the aliased spelling too).
# The skip ROW is the discriminator, never the rc (#1290 a L5, rc
# model corrected #1290 b B3): in THIS pin's arms-live context a
# deleted arm hands the row to the /tmp blocklist — the system-path
# say-row, and THIS gate's contract stays rc 1 for every refusal (the
# rc-3 taxonomy belongs to the _gp_root_ok/_ghc_root_ok twins), so the
# run rc is unchanged and only the row text catches the deletion.
mkdir -p "$WORK/wh1214"
ln -s "$WORK/wh1214" "$WORK/wh1214-alias"
printf '%s\n' "$WORK/wh1214" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_DEV_HOME="$WORK/wh1214" GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF "skip (conf): developer whole home is never a project root: $WORK/wh1214" &&
    printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: developer whole-home conf line skipped (#1214)"
else
    fail "heal: conf developer whole-home arm (rc=$_hr_rc out=$_hr_out) (#1214)"
fi
printf '%s\n' "$WORK/wh1214-alias" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_DEV_HOME="$WORK/wh1214" GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF "skip (conf): developer whole home is never a project root: $WORK/wh1214-alias"; then
    pass "heal: an aliased whole-home conf line skips through the resolved twin (#1214)"
else
    fail "heal: conf whole-home alias arm (rc=$_hr_rc out=$_hr_out) (#1214)"
fi

# Trailing-slash conf roots match after normalization (writer parity:
# the strip-then-compare shape) — the refusal below is the SHAPE
# gate's, proving the allowlist matched the normalized root.
printf '%s\n' "$WORK/r1/" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape' &&
    ! printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: trailing-slash conf root matches after normalization"
else
    fail "heal: conf trailing-slash arm (rc=$_hr_rc out=$_hr_out)"
fi

# Dot-form normalization (#996 G1/G4, strip-first order): `x//` and
# `x/.` conf lines normalize to their canonical root — the authority
# accepts exactly the spellings the hook strip loop matches (the old
# form-gate-first order refused `x//` while the hook spawned it: the
# dead-heal asymmetry). The malformed class stays for INTERIOR
# segments: `x//y` survives the strip and refuses loud.
printf '%s\n' "$WORK/r1//" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape' &&
    ! printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: a x// conf root normalizes — the authority matches the hook strip (#996 G1)"
else
    fail "heal: x// normalization arm (rc=$_hr_rc out=$_hr_out)"
fi
printf '%s\n' "$WORK/r1/." >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape' &&
    ! printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: a x/. conf root normalizes — the silent-disable class is closed (#996 G4)"
else
    fail "heal: x/. normalization arm (rc=$_hr_rc out=$_hr_out)"
fi
printf '%s\n' "$WORK//r1" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): malformed root' &&
    ! printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape'; then
    pass "heal: an interior empty segment still refuses (normalization is trailing-only, #996 G1)"
else
    fail "heal: interior-empty arm (rc=$_hr_rc out=$_hr_out)"
fi

# Form gates stay live under GH_CONF_RELAX, and a refused line never
# poisons the good ones riding along in the same conf: the malformed
# line is skipped loudly while the well-formed root still matches.
printf '%s\n' "//malformed" "$WORK/r1" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): malformed root' &&
    printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape' &&
    ! printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: malformed line skipped, well-formed sibling still matches (relax keeps form gates)"
else
    fail "heal: conf mixed-lines arm (rc=$_hr_rc out=$_hr_out)"
fi

# The `/` line (strip-to-empty) refuses LOUD in every mode — it sits
# before the relax guard (#674 b D1; silent before).
printf '%s\n' "/" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): system path is never a project root: /'; then
    pass "heal: bare / conf line refuses loud (strip-to-empty arm)"
else
    fail "heal: conf slash arm (rc=$_hr_rc out=$_hr_out)"
fi

# Dot and whitespace form arms execute UNDER relax — the "form arms
# never relax" claim, pinned (#674 b D4); both lines are skipped, so
# the gitdir matches nothing. #665 adds the glob line: its skip line
# names the glob class, and WITHOUT the arm the root would pass the
# form gates (_gh_root_ok never checks existence), leave the allowlist
# unmatched, and the run would exit at "refused: … outside
# kit-managed roots" (discriminating through the loud skip, not
# through absence).
printf '%s\n' "$WORK/r1/../r1" "$WORK /gap" "$WORK/r1*glob" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/r1" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (conf): malformed root' &&
    printf '%s' "$_hr_out" | grep -qF "malformed root (dot, empty segment, whitespace, or glob): $WORK/r1*glob" &&
    ! printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape'; then
    pass "heal: dot, whitespace and glob conf lines refused even under relax (#674 b D4; #665)"
else
    fail "heal: conf form-arms-under-relax (rc=$_hr_rc out=$_hr_out) (#674/#665)"
fi

# --- 1c. heal-index-head: the git-protection storage leg (#704) --------------------
# After adoption the common gitdir lives OUTSIDE every conf root, in
# the external storage — honored like a conf root through the SAME
# _gh_root_ok gate. The storage is a plain dir here (not a gitdir
# shape): reaching the SHAPE refusal proves the allowlist authorized
# it — the conf holds no matching root.
mkdir -p "$WORK/gpstor/migrated.git"
printf '%s\n' "$WORK/r1" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    GH_STORAGE="$WORK/gpstor" "$HEAL" "$WORK/gpstor/migrated.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape' &&
    ! printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: a gitdir under the storage root is authorized (#704)"
else
    fail "heal: storage-allowlist arm (rc=$_hr_rc out=$_hr_out)"
fi

# A bogus (non-absolute) storage value authorizes nothing.
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    GH_STORAGE="not-absolute" "$HEAL" "$WORK/gpstor/migrated.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: a malformed storage value authorizes nothing (#704)"
else
    fail "heal: storage-form arm (rc=$_hr_rc out=$_hr_out)"
fi

# A storage root that is a system path is refused by the reader gate
# (no relax on this arm) — a bogus install.conf line never heals.
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_PROJECTS_CONF="$CONF" \
    GH_STORAGE="/etc/gitdirs" "$HEAL" "$WORK/gpstor/migrated.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_hr_out" | grep -qF 'outside kit-managed roots'; then
    pass "heal: a system-path storage root is refused (#704)"
else
    fail "heal: storage-system-path arm (rc=$_hr_rc out=$_hr_out)"
fi

printf '%s\n' "$WORK" >"$CONF"

# --- 2. heal-index-head: realpath + gitdir-shape refusals --------------------------

# The literal check passes (the link sits under an allowlisted root),
# the realpath-resolved form lands OUTSIDE it -> the second check must
# refuse (a symlinked gitdir must not smuggle an outside path).
mkdir -p "$WORK/inroot-zone" "$WORK/smuggle-target/real"
ln -s "$WORK/smuggle-target/real" "$WORK/inroot-zone/link"
printf '%s\n' "$WORK/inroot-zone" >"$CONF"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" \
    "$HEAL" "$WORK/inroot-zone/link" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'refused after realpath'; then
    pass "heal: symlinked gitdir cannot smuggle an outside path past the literal check"
else
    fail "heal: realpath arm (rc=$_hr_rc out=$_hr_out)"
fi
printf '%s\n' "$WORK" >"$CONF"

mkdir -p "$WORK/plain"
: >"$WORK/plain/HEAD"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" "$HEAL" "$WORK/plain" 2>&1) ||
    _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape'; then
    pass "heal: non-gitdir shape refused"
else
    fail "heal: shape arm (rc=$_hr_rc out=$_hr_out)"
fi

# A worktree registration carries HEAD but no objects/ — rejected by
# the same shape gate, which is why only the COMMON gitdir is healed.
git -C "$WORK" init -q -b main wt-main 2>/dev/null
git -C "$WORK/wt-main" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$WORK/wt-main" worktree add -q "$WORK/wt-second" -b wt-branch 2>/dev/null
_reg=$(find "$WORK/wt-main/.git/worktrees" -mindepth 1 -maxdepth 1 -type d | head -1)
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_PROJECTS_CONF="$CONF" "$HEAL" "$_reg" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_hr_out" | grep -qF 'not a (common) gitdir shape'; then
    pass "heal: worktree registration dir rejected by shape"
else
    fail "heal: worktree-shape arm (rc=$_hr_rc out=$_hr_out)"
fi

# --- 2b. issue #1278: the getent health gates ------------------------------------
# The hook's flow-level flag and the core's _ghc_getent_ok (the #1205
# family posture / #1120 shape): only an ABSOLUTE command -v hit feeds
# the [ -x ] probe; a bare name (a shell function) and a relative
# (cwd-PATH) hit are non-verdicts. Behavioral legs: the hook driven FROM
# a hostile scratch cwd (planted bin/getent writing a marker — the
# pre-fix flow would have executed it at the dev-home resolution and at
# _gh_root_ok's per-line arm) and the core functions under a bare-name
# stub (the designed degrade arms fire, the once-row names the cause).
mkdir -p "$WORK/gh-hostile/bin"
printf '#!/bin/sh\n: >"%s"\n' "$WORK/gh-planted-marker" >"$WORK/gh-hostile/bin/getent"
chmod 755 "$WORK/gh-hostile/bin/getent"
git -C "$WORK" init -q -b main gh1278-repo 2>/dev/null
git -C "$WORK/gh1278-repo" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x 2>/dev/null
_gh_hcw_rc=0
# RELAX is deliberately NOT set (#1317 a H3): with RELAX=1 the per-line
# gate arm never executes and the drive could only catch a regression
# at the dev-home resolution. Unset (production shape), every conf
# line refuses unproven and the hook refuses its verdict with the
# named gate cause (#1317 a H1) — rc 1, deterministic.
_gh_hcw_out="$(cd "$WORK/gh-hostile" && env GH_ALLOW_NONROOT=1 \
    GH_PROJECTS_CONF="$CONF" PATH="bin:$PATH" sh "$HEAL" "$WORK/gh1278-repo/.git" 2>&1)" || _gh_hcw_rc=$?
if [ "$_gh_hcw_rc" -eq 1 ] &&
    printf '%s' "$_gh_hcw_out" | grep -qF 'home exclusions cannot be verified' &&
    printf '%s' "$_gh_hcw_out" | grep -qF 'refused: getent is missing or not executable' &&
    ! printf '%s' "$_gh_hcw_out" | grep -qF 'outside kit-managed roots' &&
    [ ! -e "$WORK/gh-planted-marker" ]; then
    pass "heal hook: hostile-cwd planted getent flagged at flow level, verdict names the gate, never executed (#1278)"
else
    fail "heal hook hostile-cwd arm drifted (rc=$_gh_hcw_rc out=$_gh_hcw_out marker=$([ -e "$WORK/gh-planted-marker" ] && echo present || echo absent)) (#1278)"
fi
_ghc_bare_rc=0
_ghc_bare_err="$WORK/ghc-bare.err"
_ghc_bare_home="$(sh -c '
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    . "$1"
    _ghc_devhome ghdev1278
' _ "$CORE" 2>"$_ghc_bare_err")" || _ghc_bare_rc=$?
if [ "$_ghc_bare_rc" -eq 0 ] && [ -z "$_ghc_bare_home" ] &&
    grep -qF 'getent is required but not installed' "$_ghc_bare_err" &&
    ! grep -qF 'planted-answer' "$_ghc_bare_err"; then
    pass "devhome: bare-name getent answers EMPTY on stdout, the once-row names the cause on stderr (#1278)"
else
    fail "devhome bare-name arm drifted (rc=$_ghc_bare_rc home=$_ghc_bare_home err=$(cat "$_ghc_bare_err")) (#1278)"
fi
_ghc_root_rc=0
_ghc_root_out="$(sh -c '
    getent() { :; }
    . "$1"
    unset GH_CONF_RELAX
    _ghc_root_ok "'"$WORK"'/gh1278-repo/.git"
' _ "$CORE" 2>&1)" || _ghc_root_rc=$?
if [ "$_ghc_root_rc" -eq 5 ] && printf '%s' "$_ghc_root_out" | grep -qF 'getent is required but not installed'; then
    pass "root_ok: bare-name getent refuses the line with its own rc 5 + the named cause (#1317 a H2)"
else
    fail "root_ok gate arm drifted (rc=$_ghc_root_rc out=$_ghc_root_out) (#1317 a H2)"
fi
check_live "the _ghc_getent_ok helper carries the absolute-value shape (#1278)" \
    "$CORE" -Fq '/*) [ -x "$_ghcgo_bin" ] && _ghcgo_ok=1 ;;'
check_live "the hook flow-level gate carries the absolute-value shape (#1278)" \
    "$HEAL" -Fq '/*) [ -x "$_gh_getent_bin" ] && _gh_getent_ok=1 ;;'
check_live "the on-sweep why-case names the gate (rc 5 arm, #1317 a H2)" \
    "$CORE" -Fq '5) _ghc_on_why="getent unusable — home exclusions unprovable" ;;'
check_live "the pointer resolver names the gate instead of the foreign family (#1317 a H2)" \
    "$CORE" -Fq 'skip (pointer): getent unusable — the storage root cannot be validated'
check_live "the on gate row names the health gate, on-arm specific (#1317 b R3-3)" \
    "$CORE" -Fq 'the getent health gate refused — cannot resolve the home of $_ghc_on_dev'
check_live "the off gate row names the health gate, off-arm specific (#1317 b R3-3)" \
    "$CORE" -Fq 'the getent health gate refused — cannot resolve the home of $_ghc_off_dev'
check_live "the on else row keeps the missing-user cause (#1317 b R3-3)" \
    "$CORE" -Fq 'no home for user $_ghc_on_dev — cannot set core.hooksPath'
check_live "the off else row keeps the missing-user cause (#1317 b R3-3)" \
    "$CORE" -Fq 'no home for user $_ghc_off_dev — cannot unset core.hooksPath'

# --- 3. heal-index-head: operand skips + success + failure arms --------------------

git -C "$WORK" init -q -b main repo3 2>/dev/null
git -C "$WORK/repo3" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
rm -f "$LOG" && : >"$LOG"
rm -f "${WORK:?}/repo3/.git/index"
ln -s /dev/null "$WORK/repo3/.git/index"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'skip (symlink)'; then
    pass "heal: symlinked operand skipped, never followed"
else
    fail "heal: symlink-skip arm (rc=$_hr_rc out=$_hr_out)"
fi

rm -f "${WORK:?}/repo3/.git/index"
git -C "$WORK/repo3" read-tree HEAD 2>/dev/null
ln "$WORK/repo3/.git/index" "$WORK/hardlink-mate"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'skip (hardlink, nlink>1)'; then
    pass "heal: hardlinked operand skipped (a chown would re-own the shared inode)"
else
    fail "heal: hardlink-skip arm (rc=$_hr_rc out=$_hr_out)"
fi
rm -f "${WORK:?}/hardlink-mate"

rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
_lines=$(grep -c 'healed' "$LOG" || true)
if [ "$_hr_rc" -eq 0 ] && [ "$_lines" -ge 2 ] &&
    grep -qF 'healed index' "$LOG" && grep -qF 'healed HEAD' "$LOG" &&
    grep -qF "gitdir=$WORK/repo3/.git" "$LOG" && grep -qF 'caller_uid=' "$LOG"; then
    pass "heal: successful run audits one line per file (index + HEAD)"
else
    fail "heal: success arm (rc=$_hr_rc lines=$_lines log=$(cat "$LOG"))"
fi

# A missing operand (index removed; HEAD stays -- the shape gate
# requires it) is a quiet no-op for that file, the other still heals.
rm -f "${WORK:?}/repo3/.git/index"
: >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && [ "$(grep -c healed "$LOG" || true)" = 1 ]; then
    pass "heal: a missing operand is a quiet no-op for that file"
else
    fail "heal: missing-operand arm (rc=$_hr_rc log=$(cat "$LOG"))"
fi
git -C "$WORK/repo3" read-tree HEAD 2>/dev/null

# --- 3b. heal-index-head: the #678 widened operand set ------------------------------
# The measured carriers heal with the same audit contract; proven
# non-carriers stay untouched even when present (discrimination arm).

for _op in ORIG_HEAD REBASE_HEAD packed-refs MERGE_HEAD MERGE_MSG \
    MERGE_MODE AUTO_MERGE CHERRY_PICK_HEAD REVERT_HEAD; do
    : >"$WORK/repo3/.git/$_op"
done
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
_lines=$(grep -c 'healed' "$LOG" || true)
if [ "$_hr_rc" -eq 0 ] && [ "$_lines" -eq 11 ] &&
    grep -qF 'healed ORIG_HEAD' "$LOG" &&
    grep -qF 'healed REBASE_HEAD' "$LOG" &&
    grep -qF 'healed packed-refs' "$LOG" &&
    grep -qF 'healed MERGE_HEAD' "$LOG" &&
    grep -qF 'healed MERGE_MSG' "$LOG" &&
    grep -qF 'healed MERGE_MODE' "$LOG" &&
    grep -qF 'healed AUTO_MERGE' "$LOG" &&
    grep -qF 'healed CHERRY_PICK_HEAD' "$LOG" &&
    grep -qF 'healed REVERT_HEAD' "$LOG"; then
    pass "heal: the #678 operand set heals per existing file (11 audit lines, every operand named — a swap for any present file reds)"
else
    fail "heal: widened-set arm (rc=$_hr_rc lines=$_lines log=$(cat "$LOG"))"
fi

# Gates apply to the widened set exactly as to index/HEAD: a symlinked
# ORIG_HEAD is skipped loudly, the other operands still heal.
rm -f "${WORK:?}/repo3/.git/ORIG_HEAD"
ln -s /dev/null "$WORK/repo3/.git/ORIG_HEAD"
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_hr_out" | grep -qF 'skip (symlink)' &&
    ! grep -qF 'healed ORIG_HEAD' "$LOG" &&
    grep -qF 'healed REBASE_HEAD' "$LOG"; then
    pass "heal: symlink gate holds for the widened set (ORIG_HEAD skipped)"
else
    fail "heal: widened symlink arm (rc=$_hr_rc out=$_hr_out log=$(cat "$LOG"))"
fi
rm -f "${WORK:?}/repo3/.git/ORIG_HEAD"

# Proven non-carriers are NOT healed even when present: FETCH_HEAD and
# COMMIT_EDITMSG write in place and never flip (measured #678) -- the
# operand list must not grow them by accident.
: >"$WORK/repo3/.git/FETCH_HEAD"
: >"$WORK/repo3/.git/COMMIT_EDITMSG"
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! grep -qF 'healed FETCH_HEAD' "$LOG" &&
    ! grep -qF 'healed COMMIT_EDITMSG' "$LOG" &&
    grep -qF 'healed index' "$LOG"; then
    pass "heal: measured non-carriers (FETCH_HEAD, COMMIT_EDITMSG) stay untouched"
else
    fail "heal: non-carrier arm (rc=$_hr_rc log=$(cat "$LOG"))"
fi
rm -f "${WORK:?}/repo3/.git/FETCH_HEAD" "${WORK:?}/repo3/.git/COMMIT_EDITMSG"
for _op in REBASE_HEAD packed-refs MERGE_HEAD MERGE_MSG \
    MERGE_MODE AUTO_MERGE CHERRY_PICK_HEAD REVERT_HEAD; do
    rm -f "${WORK:?}/repo3/.git/$_op"
done

_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER=nosuchuser-gh GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && [ "$(printf '%s' "$_hr_out" | grep -cF 'chown failed')" -ge 2 ] &&
    grep -qF 'chown-failed index' "$LOG" && grep -qF 'chown-failed HEAD' "$LOG"; then
    pass "heal: chown failure warns per operand AND rides the audit log (#820 G6)"
else
    fail "heal: chown-fail arm (rc=$_hr_rc out=$_hr_out log=$(cat "$LOG"))"
fi

# --- 3c. heal-index-head: the group resolution (#818 a G1) -------------------------
# The chown spec's group operand used to be the agent username spelled
# twice — a dead heal (chown: invalid group) wherever the agent's
# primary group is not a same-named usergroup (pre-existing-user
# installs). A recording chown stub observes the spec the run actually
# hands to chown(1):
#   (a) an agent user that EXISTS: the live primary group must WIN over
#       any conf-stale GH_AGENT_GROUP (the config.sh "Sharing group"
#       order: live value over stale conf entry);
#   (b) an agent user that does NOT exist: the conf value stands with
#       the canonical literal fallback — this leg discriminates the
#       old hardcoded user:user spec directly.
mkdir -p "$WORK/g1bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\nexit 0\n' \
    "$WORK/g1-chown.log" >"$WORK/g1bin/chown"
chmod +x "$WORK/g1bin/chown"
_g1_live="$(id -gn "$(id -un)")"
# Leg (a) discriminates the conf-wins regression on every host, but
# the username-hardcode regression only where the running user's
# primary group is NOT the same-named usergroup (#818 b T1: on
# useradd-default hosts — CI runner images — the old spec's log line
# is byte-identical to the pinned one). Leg (b) below is the
# environment-independent backstop for exactly that regression; the
# pair is sound, the condition is named.
: >"$WORK/g1-chown.log"
_hr_rc=0
_hr_out=$(env PATH="$WORK/g1bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" GH_AGENT_GROUP=zzz-stale-conf \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    grep -qF -- "-h $(id -un):$_g1_live --" "$WORK/g1-chown.log" &&
    ! grep -qF 'zzz-stale-conf' "$WORK/g1-chown.log"; then
    pass "heal: chown spec uses the agent's LIVE primary group, conf value loses (#818 a G1)"
else
    fail "heal: live-group leg (rc=$_hr_rc spec=$(cat "$WORK/g1-chown.log" 2>/dev/null | tr '\n' ' '))"
fi
: >"$WORK/g1-chown.log"
_hr_rc=0
_hr_out=$(env PATH="$WORK/g1bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER=opk-g1-nonexistent GH_AGENT_GROUP=zzz-divgrp \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    grep -qF -- '-h opk-g1-nonexistent:zzz-divgrp --' "$WORK/g1-chown.log"; then
    pass "heal: chown spec resolves the group (conf leg), never user:user (#818 a G1)"
else
    fail "heal: conf-group leg (rc=$_hr_rc spec=$(cat "$WORK/g1-chown.log" 2>/dev/null | tr '\n' ' '))"
fi
check_live "heal: the chown operand carries the resolved group, not the username (#818 a G1)" \
    "$HEAL" -qF 'chown -h "$_gh_agent:$_gh_group"'
# A8 (issue #1012 a A8, the #846 idiom): the conf-refusal note arms a
# stripped display copy — the ARMing pin is site+idiom-specific; the
# render itself is behaviorally asserted on the config.sh representative
# (the A8 class's one render-net arm; the asymmetry is the recorded
# AB4 disposition, #1012 b AB4).
check_live "heal: the conf refusal note arms a stripped copy (#1012 a A8)" \
    "$CORE" -Fq '_ghc_on_show="$(printf'

# Leg (c) (#860 F20): a flag-shaped agent user must not steer the id
# probes — `id -gn -n` reports the CALLER's group and the chown spec
# becomes caller-grouped (-h -n:<caller-group>). The shape gate at
# the extraction bounces the value to the canonical literal — the
# WARN rides stderr AND the audit log (the log row survives the
# hooks' stderr discard, #890 a C5); the heal still completes.
# Discriminates on every uid: post-fix the spec always carries
# '-h opencode:', never '-h -n:'.
check_live "heal: the agent value is shape-gated at extraction (#860 F20)" \
    "$HEAL" -qF 'WARN: invalid OPENCODE_USER value'
: >"$WORK/g1-chown.log"
_hr_rc=0
_hr_out=$(env PATH="$WORK/g1bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER=-n GH_AGENT_GROUP=zzz-flag-conf \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    grep -qF -- '-h opencode:' "$WORK/g1-chown.log" &&
    ! grep -qF -- '-h -n:' "$WORK/g1-chown.log" &&
    printf '%s' "$_hr_out" | grep -qF "falling back to 'opencode'" &&
    grep -qF 'heal falls back to opencode' "$LOG"; then
    pass "heal: a flag-shaped agent user falls back to the canonical literal (#860 F20; audit row #890 a C5)"
else
    fail "heal: agent-user shape-gate leg (rc=$_hr_rc spec=$(cat "$WORK/g1-chown.log" 2>/dev/null | tr '\n' ' '))"
fi

# (#932 G3): the group value gets the same treatment — shape gate at
# extraction (WARN stderr + audit log, the #890 a C5 twin), then the
# live-wins resolution. Two arms:
#   (e) a garbage-shaped GH_AGENT_GROUP with a resolvable agent: the
#       WARN rows fire, the spec still carries the LIVE group — the
#       garbage never reaches the chown operand;
#   (f) a garbage-shaped group with an UNRESOLVABLE agent (the live
#       probe cannot override): the canonical literal stands in the
#       spec — the conf/env garbage is never an operand.
: >"$WORK/g1-chown.log"
_hr_rc=0
_hr_out=$(env PATH="$WORK/g1bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" GH_AGENT_GROUP="devs shared" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_hr_out" | grep -qF 'invalid OPENCODE_GROUP value (' &&
    grep -qF 'WARN invalid OPENCODE_GROUP value' "$LOG" &&
    grep -qF -- "-h $(id -un):$_g1_live --" "$WORK/g1-chown.log" &&
    ! grep -qF 'devs shared' "$WORK/g1-chown.log"; then
    pass "heal: a garbage-shaped group falls back loud, the live group still wins the spec (#932 G3)"
else
    fail "heal: group shape-gate leg e (rc=$_hr_rc spec=$(cat "$WORK/g1-chown.log" 2>/dev/null | tr '\n' ' '))"
fi
: >"$WORK/g1-chown.log"
_hr_rc=0
_hr_out=$(env PATH="$WORK/g1bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER=opk-g1-nonexistent GH_AGENT_GROUP="devs shared" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    grep -qF -- '-h opk-g1-nonexistent:opencode --' "$WORK/g1-chown.log" &&
    ! grep -qF 'devs shared' "$WORK/g1-chown.log"; then
    pass "heal: an unresolvable agent cannot smuggle a garbage group into the spec (#932 G3 leg f)"
else
    fail "heal: group shape-gate leg f (rc=$_hr_rc spec=$(cat "$WORK/g1-chown.log" 2>/dev/null | tr '\n' ' '))"
fi
check_live "heal: the group value is shape-gated at extraction (#932 G3)" \
    "$HEAL" -qF 'WARN: invalid OPENCODE_GROUP value'

# the WARN's audit append degrades loud when the log is unwritable
# (the #820 G6 shape, #890 a C5): the say fallback is the observable
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER=-n GH_AGENT_GROUP=zzz-flag-conf \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$WORK/no-such-dir/x/heal.log" \
    "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'WARN could not append'; then
    pass "heal: the shape-gate WARN's log append degrades loud (#890 a C5)"
else
    fail "heal: WARN log-append degrade arm (rc=$_hr_rc out=$_hr_out)"
fi

_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$WORK/no-such-dir/x/heal.log" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'could not append'; then
    pass "heal: an unwritable log degrades loud, the heal still completes"
else
    fail "heal: log-fail arm (rc=$_hr_rc out=$_hr_out)"
fi

# #820 G6 degradation: the FAILURE row's own log append is best-effort
# too — an unwritable log must not turn the heal loud; the say is the
# observation. 'chown failed on' is unique to the failure arm's
# degradation (the success arm says 'healed $p but could not append').
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER=nosuchuser-gh GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$WORK/no-such-dir/x/heal.log" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'chown failed on' &&
    printf '%s' "$_hr_out" | grep -qF 'could not append'; then
    pass "heal: the failure row's append degrades loud, the heal still completes (#820 G6)"
else
    fail "heal: failure-row log-degrade arm (rc=$_hr_rc out=$_hr_out)"
fi

# The storage-module fixture is built OUTSIDE the acl gate below
# (#929 T3): its creation needs no acl tools — the 2755 chmod is not
# acl — and legs on BOTH sides consume it. The #908 WO2 pin inside the
# gate rides its `armed refdir` row from the defaults leg (acl-gated),
# while the repair-side legs after the gate (#918 a S1 + the #787 a A1
# emptiness inversion) must run on every host — inside the gate, an
# acl-less host never saw the fixture and the emptiness leg red with
# a realpath failure reading as product drift. Building it here also
# keeps R.git gitdir-shaped (objects+HEAD) on every host — the shape
# the #908 WO2 pin's decisive `modules` walk reads (the S1 walk exits
# at S's worktrees collection and never reads R.git).
mkdir -p "$WORK/smod/store/R.git/objects" \
    "$WORK/smod/store/R.git/modules/sub/objects" \
    "$WORK/smod/store/R.git/modules/sub/refs/heads/feature"
: >"$WORK/smod/store/R.git/HEAD"
: >"$WORK/smod/store/R.git/modules/sub/HEAD"
chmod 2755 "$WORK/smod/store/R.git/modules/sub/refs/heads/feature"

# --- 3d. heal-index-head: the #840 ref-dir birth-net leg ---------------------------
# The measured lockout class end-to-end on the scratch repo3: a dev-laid
# slash-branch dir born 2755 (umask-022 VS Code shape) and a gitdir
# stripped of its defaults both heal at dev git-op time. Tool-gated like
# every ACL arm in the suites; the arms below build their own fixture
# state per leg (repo3's ref state resets between legs where a later
# leg depends on it).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    mkdir -p "$WORK/repo3/.git/refs/heads/feature"
    # The birth scenario the record measures: the gitdir's refs tree
    # carries NO defaults (adopted outside baselined roots / stripped —
    # earlier suite arms armed this one, so the strip restores the
    # scenario) and the dev lays the slash-branch dir under umask 022.
    setfacl -R -b "$WORK/repo3/.git/refs/heads"
    chmod 2755 "$WORK/repo3/.git/refs/heads" "$WORK/repo3/.git/refs/heads/feature"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    # The mode assert: g+rwxs on a 2755 dir -> 2775 (drwxrwsr-x); the
    # setgid renders 's' — %A is the exact shape ([1357] in %a would
    # admit other group-execute spellings).
    if [ "$_hr_rc" -eq 0 ] &&
        [ "$(stat -c %A "$WORK/repo3/.git/refs/heads")" = 'drwxrwsr-x' ] &&
        [ "$(stat -c %A "$WORK/repo3/.git/refs/heads/feature")" = 'drwxrwsr-x' ] &&
        getfacl -d --omit-header -p "$WORK/repo3/.git/refs/heads/feature" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        grep -qF 'healed refdir refs/heads' "$LOG" &&
        grep -qF 'healed refdir refs/heads/feature' "$LOG" &&
        grep -qF 'armed refdir refs/heads' "$LOG" &&
        grep -qF 'armed refdir refs/heads/feature' "$LOG"; then
        pass "heal: a 2755 slash-branch birth is repaired and armed (the lockout class, end-to-end) (#840)"
    else
        fail "heal: 2755-birth leg (rc=$_hr_rc mode=$(stat -c %A "$WORK/repo3/.git/refs/heads/feature") log=$(grep refdir "$LOG" | tr '\n' ' ')) (#840)"
    fi

    # Steady state: armed + group-write dirs act on nothing — no new
    # refdir rows on a second run (the operand rows keep firing; the
    # ref leg is the conditional one).
    _lines=$(grep -c 'refdir' "$LOG" || true)
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] && [ "$(grep -c 'refdir' "$LOG" || true)" = "$_lines" ]; then
        pass "heal: the ref-dir leg is steady-state-quiet (no rows when nothing to repair) (#840)"
    else
        fail "heal: steady-state arm (rc=$_hr_rc lines=$_lines now=$(grep -c 'refdir' "$LOG" || true)) (#840)"
    fi

    # A stripped gitdir (the documents.git incident shape) re-arms its
    # refs/heads tree at heal time: strip every default, keep the
    # group-write modes, run — armed rows come back, mode stays put.
    setfacl -R -b "$WORK/repo3/.git"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        getfacl -d --omit-header -p "$WORK/repo3/.git/refs/heads" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/repo3/.git/refs/heads/feature" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        grep -qF 'armed refdir refs/heads' "$LOG" &&
        grep -qF 'armed refdir refs/heads/feature' "$LOG" &&
        ! grep -qF 'healed refdir' "$LOG"; then
        pass "heal: a stripped gitdir re-arms its refs/heads tree, modes already green stay row-quiet (#840)"
    else
        fail "heal: stripped-gitdir arm (rc=$_hr_rc log=$(grep refdir "$LOG" | tr '\n' ' ')) (#840)"
    fi

    # Agent-influenced dir names cannot forge audit rows: a newline in
    # a planted refs/heads name sanitizes to one row (the _gp_disp
    # discipline; a raw newline would forge a second log line).
    _hr_nl=$(printf '\nX')
    _hr_nl=${_hr_nl%X}
    mkdir "$WORK/repo3/.git/refs/heads/evil$_hr_nl""forged"
    setfacl -k "$WORK/repo3/.git/refs/heads/evil$_hr_nl""forged"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        grep -aqF 'armed refdir refs/heads/evilforged' "$LOG" &&
        [ "$(grep -acF 'armed refdir refs/heads/evilforged' "$LOG")" = 1 ]; then
        pass "heal: a newline-bearing planted ref-dir name renders one sanitized row (#840)"
    else
        fail "heal: newline-name arm (rc=$_hr_rc rows=$(grep -ac 'evil' "$LOG" || true) log=$(grep -a refdir "$LOG" | tr '\n' ' ')) (#840)"
    fi
    rm -rf "${WORK:?}/repo3/.git/refs/heads/evil$_hr_nl""forged"

    # The failure arm (the #820 G6 class): a dead group resolution
    # makes the setfacl fail — the row rides the log AND the say names
    # the act (stderr is what the hooks discard, the log is the trace).
    # The dir is disarmed first so the defaults leg actually runs.
    chmod 2755 "$WORK/repo3/.git/refs/heads/feature"
    setfacl -k "$WORK/repo3/.git/refs/heads/feature"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER=opk-gh-nonexistent \
        GH_AGENT_GROUP=zzz-gh-nope GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
        "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        printf '%s' "$_hr_out" | grep -qF 'setfacl failed' &&
        grep -qF 'refdir-failed refs/heads/feature' "$LOG" &&
        grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
        pass "heal: a failing setfacl rides the audit log and the stderr row (#840)"
    else
        fail "heal: setfacl-failure arm (rc=$_hr_rc out=$(printf '%s' "$_hr_out" | grep -F 'setfacl' | head -1) log=$(grep refdir "$LOG" | tr '\n' ' ')) (#840)"
    fi

    # Symlink gates (L5): the operand path is per-component [ -L ]
    # gated — refs/heads as a link never walks.
    mv "$WORK/repo3/.git/refs/heads" "$WORK/repo3/.git/heads-bak"
    ln -s /dev/null "$WORK/repo3/.git/refs/heads"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'skip (symlink)' &&
        ! grep -q 'refdir' "$LOG"; then
        pass "heal: a symlinked refs/heads skips the birth-net leg, never walks the link (#840)"
    else
        fail "heal: refs/heads-symlink arm (rc=$_hr_rc out=$_hr_out) (#840)"
    fi
    rm "${WORK:?}/repo3/.git/refs/heads"
    mv "$WORK/repo3/.git/heads-bak" "$WORK/repo3/.git/refs/heads"
    chmod 2775 "$WORK/repo3/.git/refs/heads/feature"

    # The entry gate's other arm (#851 a C4): refs itself as a link
    # skips the leg loud — the same skip say, never a walk.
    mv "$WORK/repo3/.git/refs" "$WORK/repo3/.git/refs-bak"
    ln -s /dev/null "$WORK/repo3/.git/refs"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_hr_out" | grep -qF 'skip (symlink)' &&
        ! grep -q 'refdir' "$LOG"; then
        pass "heal: a symlinked refs skips the birth-net leg at the entry gate (#840)"
    else
        fail "heal: refs-symlink arm (rc=$_hr_rc out=$_hr_out) (#840)"
    fi
    rm "${WORK:?}/repo3/.git/refs"
    mv "$WORK/repo3/.git/refs-bak" "$WORK/repo3/.git/refs"

    # Tool absence (the controlled-PATH rule): getfacl/setfacl off the
    # PATH degrades the defaults leg to a say line while the mode leg
    # still repairs — the two legs are independent.
    mkdir -p "$WORK/noacl-bin"
    # Same pre-check as the emptiness-noacl stub below (#951 b B2):
    # the in-file getent uses are rc-blind (cut-terminated at this
    # suite's :130; `|| true` in heal-index-head:257), so reaching
    # this line proves nothing about getent presence — guard instead
    # of rationalizing.
    for _t in sh id sed tail getent cut realpath readlink stat chown chmod find date grep tr; do
        command -v "$_t" >/dev/null 2>&1 || continue
        ln -s "$(command -v "$_t")" "$WORK/noacl-bin/$_t"
    done
    chmod 2755 "$WORK/repo3/.git/refs/heads/feature"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env PATH="$WORK/noacl-bin" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
        GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
        "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        printf '%s' "$_hr_out" | grep -qF 'ref-dir default-ACL leg skipped (getfacl/setfacl unavailable)' &&
        [ "$(stat -c %A "$WORK/repo3/.git/refs/heads/feature")" = 'drwxrwsr-x' ] &&
        grep -qF 'healed refdir refs/heads/feature' "$LOG" &&
        ! grep -qF 'armed refdir' "$LOG"; then
        pass "heal: without acl tools the defaults leg degrades loud, the mode leg still repairs (#840)"
    else
        fail "heal: noacl leg (rc=$_hr_rc out=$(printf '%s' "$_hr_out" | grep -F 'ref-dir' | head -1) mode=$(stat -c %A "$WORK/repo3/.git/refs/heads/feature")) (#840)"
    fi

    # The chmod-failure arm (#851 a C5): a failing chmod rides the
    # audit log AND stderr — the refdir-failed route. The stub is
    # PATH-scoped to this one hook run; the feature dir is forced
    # into the repair-needing shape first so the mode leg fires.
    mkdir -p "$WORK/chmodfail-bin"
    printf '#!/bin/sh\nexit 1\n' >"$WORK/chmodfail-bin/chmod"
    chmod +x "$WORK/chmodfail-bin/chmod"
    chmod 0700 "$WORK/repo3/.git/refs/heads/feature"
    setfacl -b "$WORK/repo3/.git/refs/heads/feature"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env PATH="$WORK/chmodfail-bin:$PATH" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
        GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
        "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        grep -qF 'refdir-failed refs/heads/feature' "$LOG" &&
        printf '%s' "$_hr_out" | grep -qF 'chmod failed: refs/heads/feature'; then
        pass "heal: a failing chmod rides the audit log and the stderr row (#840)"
    else
        fail "heal: chmod-failure arm (rc=$_hr_rc out=$(printf '%s' "$_hr_out" | grep -F 'chmod failed' | head -1)) (#840)"
    fi
    chmod 2775 "$WORK/repo3/.git/refs/heads/feature"
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/repo3/.git/refs/heads/feature"

    # The stale-string closure (#851 a A1): a dir enumerated before an
    # intermediate-component swap must SKIP at act time — root's
    # chmod/setfacl cannot land outside the gitdir. A PATH stub
    # delivers the pre-swap enumeration to the worker (the
    # deterministic repro of the {} + batch window); the outside leaf
    # must come out untouched (mode + no defaults) and row-silent.
    mkdir -p "$WORK/a1bin" "$WORK/a1-out/leaf" \
        "$WORK/repo3/.git/refs/heads/sub/leaf"
    chmod 750 "$WORK/a1-out/leaf"
    {
        printf '%s\n' "$WORK/repo3/.git/refs/heads"
        printf '%s\n' "$WORK/repo3/.git/refs/heads/sub"
        printf '%s\n' "$WORK/repo3/.git/refs/heads/sub/leaf"
    } >"$WORK/a1-list"
    cat >"$WORK/a1bin/find" <<STUB_EOF
#!/bin/sh
# test stub: delivers STUB_BN_LIST to the #840 ref-dir worker instead
# of walking; every other invocation passes through to the real find
# (the path is baked at write time, the house stub idiom; on a
# find-less host the bake runs empty and the suite reds later via the
# walk-fail arm, not in this pin).
if [ "\${STUB_BN_LIST:-}" = "" ]; then
    exec $(command -v find) "\$@"
fi
[ "\$5" = "sh" ] && [ "\$6" = "-c" ] || exec $(command -v find) "\$@"
script=\$7
name=\$8
g=\$9
lg=\${10}
base=\${11}
acl=\${12}
mleg=\${13}
shift 13
while [ "\${1:-}" = "{}" ] || [ "\${1:-}" = "+" ]; do
    shift
done
while IFS= read -r p; do
    [ -n "\$p" ] || continue
    set -- "\$@" "\$p"
done < "\$STUB_BN_LIST"
printf 'delivered\n' >> "\${STUB_BN_LIST}.seen"
exec sh -c "\$script" "\$name" "\$g" "\$lg" "\$base" "\$acl" "\$mleg" "\$@"
STUB_EOF
    chmod +x "$WORK/a1bin/find"
    mv "$WORK/repo3/.git/refs/heads/sub" "$WORK/repo3/.git/refs/heads/sub-real"
    ln -s "$WORK/a1-out" "$WORK/repo3/.git/refs/heads/sub"
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env PATH="$WORK/a1bin:$PATH" STUB_BN_LIST="$WORK/a1-list" \
        GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        [ -s "$WORK/a1-list.seen" ] &&
        [ "$(stat -c %A "$WORK/a1-out/leaf")" = "drwxr-x---" ] &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/a1-out/leaf" 2>/dev/null)" ] &&
        ! grep -qF 'sub' "$LOG"; then
        pass "heal: a stale enumerated string skips at act time — no act lands outside the gitdir (#840)"
    else
        fail "heal: stale-string leg (rc=$_hr_rc seen=$([ -s "$WORK/a1-list.seen" ] && echo yes || echo no) mode=$(stat -c %A "$WORK/a1-out/leaf") log=$(grep -a 'sub' "$LOG" | tr '\n' ' ')) (#840)"
    fi
    rm "${WORK:?}/repo3/.git/refs/heads/sub"
    mv "$WORK/repo3/.git/refs/heads/sub-real" "$WORK/repo3/.git/refs/heads/sub"
    # Delivery + producer shape (the #851 b F1 closing): the marker
    # proves the stub delivered (passthrough would green the negative
    # asserts vacuously), and the shape pin pins the producer's find
    # argv tail the stub parses — a reorder reds here instead of
    # silently garbling the worker's base.
    check_live "heal: the hook's find argv tail matches the stub's parse shape (#840)" \
        "$HEAL" -qF '_gh_refdirs "$_gh_group" "$_gh_log" "$gd" "$_gh_rdacl" "$_gh_rmode" {} +'

    # Walk failure (the L1 duty): an unreadable refs/heads makes find
    # die mid-walk — the leg degrades to the walk-incomplete say and
    # the heal still exits 0 (never a broken git op). Root-hermetic
    # (#818 a T4): root reads through 000, the say never renders there.
    if [ "$(id -u)" != 0 ]; then
        chmod 000 "$WORK/repo3/.git/refs/heads"
        _hr_rc=0
        _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
            GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" "$HEAL" "$WORK/repo3/.git" 2>&1) || _hr_rc=$?
        if [ "$_hr_rc" -eq 0 ] &&
            printf '%s' "$_hr_out" | grep -qF 'ref-dir birth-net walk incomplete'; then
            pass "heal: a dying ref-dir walk degrades to the walk-incomplete say (#840)"
        else
            fail "heal: walk-fail leg (rc=$_hr_rc out=$(printf '%s' "$_hr_out" | grep -F 'ref-dir' | head -1)) (#840)"
        fi
        chmod 2775 "$WORK/repo3/.git/refs/heads"
    else
        echo "  pin skipped: walk-fail arm needs a non-root uid (root reads through 000) (#818 a T4)"
    fi

    # The #908 WO2 mode-leg scoping, PINNED leg: a STORAGE module
    # gitdir under the #906 whole-subtree pins keeps the
    # no-group-write shape — the g+rwxs repair is scoped off there,
    # only the defaults leg rides (this leg's `armed refdir`
    # assertion needs the acl tools; the repair-side legs live in the
    # acl-independent section below, #918 a M1). GH_STORAGE is the
    # documented seam — the scoping is storage-gated (#918 a Q1).
    # The fixture was built before the gate — its creation needs no
    # acl tools and the post-gate legs consume it too (#929 T3).
    : >"$LOG"
    _hr_rc=0
    _hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
        GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_STORAGE="$WORK/smod/store" \
        "$HEAL" "$WORK/smod/store/R.git/modules/sub" 2>&1) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
        [ "$(stat -c %A "$WORK/smod/store/R.git/modules/sub/refs/heads/feature")" = 'drwxr-sr-x' ] &&
        grep -qF 'armed refdir refs/heads/feature' "$LOG" &&
        ! grep -qF 'healed refdir' "$LOG"; then
        pass "heal: a pinned storage module gitdir keeps the no-group-write shape — only the defaults leg rides (#908 WO2)"
    else
        fail "heal: module-scoping leg (rc=$_hr_rc mode=$(stat -c %A "$WORK/smod/store/R.git/modules/sub/refs/heads/feature") log=$(grep refdir "$LOG" | tr '\n' ' ')) (#908 WO2)"
    fi
else
    echo "skip: acl tools unavailable — the #840 ref-dir birth-net arms and the #908 WO2 scoping pin did not run"
fi

# --- 3e. the #908 WO2 scoping, repair-side legs (acl-independent) -------------------
# The legs pinning where the birth-net REPAIR still rides need no
# setfacl (the defaults leg degrades to a say without it, the mode
# leg's healed row is the observable) — they run on every host, so a
# too-wide scoping reds here even without acl tools (#918 a M1).
#
# Classic (Q1): a classic-shaped module gitdir (<proj>/.git/modules/sub)
# keeps the full birth net — the classic heal pins a container's
# direct children only (fs-baseline -maxdepth 1), its refs/heads tree
# is group-writable by the update's own design, and the pre-wave hook
# repair matched that steady state. No GH_STORAGE: the scoping is
# storage-gated and must stay off classic on every host.
mkdir -p "$WORK/modg/.git/objects" \
    "$WORK/modg/.git/modules/sub/objects" \
    "$WORK/modg/.git/modules/sub/refs/heads/feature"
: >"$WORK/modg/.git/HEAD"
: >"$WORK/modg/.git/modules/sub/HEAD"
chmod 2755 "$WORK/modg/.git/modules/sub/refs/heads/feature"
: >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/modg/.git/modules/sub" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
    [ "$(stat -c %A "$WORK/modg/.git/modules/sub/refs/heads/feature")" = 'drwxrwsr-x' ] &&
    grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
    pass "heal: a classic module gitdir keeps the full birth net — the scoping never reaches classic (#918 a Q1)"
else
    fail "heal: classic-layout leg (rc=$_hr_rc mode=$(stat -c %A "$WORK/modg/.git/modules/sub/refs/heads/feature")) (#918 a Q1)"
fi

# Nested free ground (S1): git mirrors a submodule's worktree path,
# so a submodule T inside a linked worktree w2 of submodule S sits at
# <storage>/<repo>.git/modules/S/worktrees/w2/modules/T (probed #918
# a S1) — the nearest decisive ancestor is the worktrees collection
# under S (gitdir-shaped parent): the ancestral R.git/modules
# container's whole-subtree scan does reach here, and its per-operand
# _gphm_free filters (git-protection-core.sh) skip every operand
# UNDER the deep free side (S itself stays pinned — its ancestry
# never crosses a worktrees collection). The birth net rides.
mkdir -p "$WORK/smod/store/R.git/modules/S/objects" \
    "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/objects" \
    "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/refs/heads/feature"
: >"$WORK/smod/store/R.git/modules/S/HEAD"
: >"$WORK/smod/store/R.git/modules/S/worktrees/w2/HEAD"
: >"$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/HEAD"
chmod 2755 "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/refs/heads/feature"
: >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_STORAGE="$WORK/smod/store" \
    "$HEAL" "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
    [ "$(stat -c %A "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/refs/heads/feature")" = 'drwxrwsr-x' ] &&
    grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
    pass "heal: a doubly-nested free-ground module gitdir keeps the birth net — nearest decisive ancestor wins (#918 a S1)"
else
    fail "heal: nested-free-ground leg (rc=$_hr_rc mode=$(stat -c %A "$WORK/smod/store/R.git/modules/S/worktrees/w2/modules/T/refs/heads/feature")) (#918 a S1)"
fi

# Storage-shaped path WITHOUT a storage (the #787 a A1 emptiness
# inversion): GH_STORAGE=none is the declined marker — the reader
# gate refuses it, _gh_storage_ok stays 0, and the scoping must
# disable entirely; an unguarded prefix would degenerate the case
# pattern to /* and scope every gitdir. The single-level shape with
# the seam refused must therefore keep the full repair.
: >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_STORAGE=none \
    "$HEAL" "$WORK/smod/store/R.git/modules/sub" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
    [ "$(stat -c %A "$WORK/smod/store/R.git/modules/sub/refs/heads/feature")" = 'drwxrwsr-x' ] &&
    grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
    pass "heal: no valid storage, no scoping — the emptiness gate disables the shape test (#918 a Q1, the #787 a A1 shape)"
else
    fail "heal: storage-emptiness leg (rc=$_hr_rc out=$(printf '%s' "$_hr_out" | grep -F 'scoped off' | head -1)) (#918 a Q1)"
fi

# The acl-less host shape (#929 T3): the emptiness leg must green
# WITHOUT the acl tools — the fixture rides outside the acl gate, and
# on such a host the defaults leg degrades to its say while the mode
# leg still repairs. An acl-equipped host reproduces the absence via
# the stub PATH (the gate's noacl leg pattern); a genuinely acl-less
# host renders the same say from the real absence — either way the
# say proves the absence took effect (never a vacuous green).
mkdir -p "$WORK/empt-noacl-bin"
# A listed tool missing from the host shrinks the stub (never an
# empty ln source, never a set -e abort): the heal tolerates getent
# absence (its agent-home probe degrades to empty — and at this
# leg's GH_CONF_RELAX=1 the probe never runs at all), the rest are
# suite-wide baseline the earlier legs already exercised unguarded.
for _t in sh id sed tail getent cut realpath readlink stat chown chmod find date grep tr; do
    command -v "$_t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_t")" "$WORK/empt-noacl-bin/$_t"
done
# The fixture reset rides the house rc idiom (assertion-gated): if the
# fixture is missing — the T3 regression shape on an acl-less host —
# the leg renders its own named FAIL row instead of dying raw in the
# setup under set -e.
_hr_reset_rc=0
chmod 2755 "$WORK/smod/store/R.git/modules/sub/refs/heads/feature" 2>/dev/null || _hr_reset_rc=$?
: >"$LOG"
_hr_rc=0
_hr_out=$(env PATH="$WORK/empt-noacl-bin" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_STORAGE=none \
    "$HEAL" "$WORK/smod/store/R.git/modules/sub" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && [ "$_hr_reset_rc" -eq 0 ] &&
    printf '%s' "$_hr_out" | grep -qF 'ref-dir default-ACL leg skipped (getfacl/setfacl unavailable)' &&
    ! printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
    [ "$(stat -c %A "$WORK/smod/store/R.git/modules/sub/refs/heads/feature")" = 'drwxrwsr-x' ] &&
    grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
    pass "heal: the storage-emptiness leg greens on an acl-less host — say + mode repair ride (#929 T3)"
else
    _hr_mode=$(stat -c %A "$WORK/smod/store/R.git/modules/sub/refs/heads/feature" 2>/dev/null || true)
    _hr_row=$(printf '%s' "$_hr_out" | grep -F 'ref-dir' | head -1)
    fail "heal: emptiness-noacl leg (rc=$_hr_rc reset=$_hr_reset_rc mode=$_hr_mode row=$_hr_row) (#929 T3)"
fi

# Single-level free ground (the #907 d Q1 shape): a module gitdir
# under a worktrees collection does NOT match the pinned shape — the
# nearest decisive ancestor is the worktrees collection (its parent
# store/R.git is gitdir-shaped), so the full birth net rides (the
# agent writes on the free ground). Without this leg a scoping
# written too wide would silently take the agent's submodule-write
# ground out of the birth net.
mkdir -p "$WORK/fgmod/store/R.git/objects" \
    "$WORK/fgmod/store/R.git/worktrees/w1/modules/S/objects" \
    "$WORK/fgmod/store/R.git/worktrees/w1/modules/S/refs/heads/feature"
: >"$WORK/fgmod/store/R.git/HEAD"
: >"$WORK/fgmod/store/R.git/worktrees/w1/HEAD"
: >"$WORK/fgmod/store/R.git/worktrees/w1/modules/S/HEAD"
chmod 2755 "$WORK/fgmod/store/R.git/worktrees/w1/modules/S/refs/heads/feature"
: >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" \
    "$HEAL" "$WORK/fgmod/store/R.git/worktrees/w1/modules/S" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! printf '%s' "$_hr_out" | grep -qF 'refs/heads mode leg scoped off' &&
    [ "$(stat -c %A "$WORK/fgmod/store/R.git/worktrees/w1/modules/S/refs/heads/feature")" = 'drwxrwsr-x' ] &&
    grep -qF 'healed refdir refs/heads/feature' "$LOG"; then
    pass "heal: a free-ground module gitdir keeps the full birth net (#908 WO2)"
else
    fail "heal: free-ground leg (rc=$_hr_rc mode=$(stat -c %A "$WORK/fgmod/store/R.git/worktrees/w1/modules/S/refs/heads/feature")) (#908 WO2)"
fi

# --- 3f. heal.log forgery: the gitdir renders control-byte-stripped (#1169) --------
# A newline-bearing repository path component used to interpolate RAW
# into the root-owned heal.log rows: one heal appended TWO rows, the
# second fully attacker-chosen. Every log row now renders the stripped
# twin; the raw value stays the act operand. Behavioral probe over the
# documented GH seams it drives (GH_LOG / GH_PROJECTS_CONF /
# GH_CONF_RELAX / GH_ALLOW_NONROOT / GH_AGENT_USER; the failure arm
# below leaves GH_AGENT_GROUP at its documented fallback chain, so the
# chown fails on the user operand) — the newline rides in via a
# variable (a $(printf '\n') fixture would be EMPTY, the
# trailing-strip trap) and its presence is asserted before the verdict
# is read.
NL=$(printf '\nX')
NL=${NL%X}
_evil="$WORK/evil${NL}2026-01-01 00:00:00 caller_uid=0 gitdir=/etc healed HEAD"
mkdir -p "${_evil:?}/.git/objects" "${_evil:?}/.git/refs/heads"
: >"${_evil:?}/.git/HEAD"
: >"${_evil:?}/.git/index"
_nl=$(printf '%s\n' "${_evil#"$WORK"/}" | grep -c '')
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "${_evil:?}/.git" 2>&1) || _hr_rc=$?
_forged=$(grep -c '^2026-01-01 00:00:00 caller_uid=0 gitdir=/etc' "$LOG" || true)
_heads=$(grep -c 'healed HEAD$' "$LOG" || true)
_idx=$(grep -c 'healed index$' "$LOG" || true)
if [ "$_hr_rc" -eq 0 ] && [ "${_nl:-0}" -eq 2 ] &&
    [ "${_forged:-0}" -eq 0 ] && [ "${_heads:-0}" -eq 1 ] && [ "${_idx:-0}" -eq 1 ]; then
    pass "heal: a newline-bearing repo path cannot forge a second heal.log row (#1169)"
else
    fail "heal: heal.log forgery (rc=$_hr_rc nl=$_nl forged=$_forged heads=$_heads idx=$_idx log=$(cat "$LOG")) (#1169)"
fi

# The failure twin rides the same probe: a nonexistent agent user makes
# every chown fail, so the chown-failed rows land with the stripped
# twin — reverting the failure row to the raw gitdir re-forges the log
# and reds the forged grep. The failure row is what a locked-out heal
# actually emits, so its twin render is pinned like the success rows'.
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_hr_out=$(env GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER=nosuchuser-gh GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" "$HEAL" "${_evil:?}/.git" 2>&1) || _hr_rc=$?
_cforged=$(grep -c '^2026-01-01 00:00:00 caller_uid=0 gitdir=/etc' "$LOG" || true)
_cidx=$(grep -c 'chown-failed index$' "$LOG" || true)
_chead=$(grep -c 'chown-failed HEAD$' "$LOG" || true)
if [ "$_hr_rc" -eq 0 ] && [ "${_cforged:-0}" -eq 0 ] &&
    [ "${_cidx:-0}" -eq 1 ] && [ "${_chead:-0}" -eq 1 ]; then
    pass "heal: the chown-failed row renders the stripped twin too (#1169)"
else
    fail "heal: heal.log chown-failed twin (rc=$_hr_rc forged=$_cforged cidx=$_cidx chead=$_chead log=$(cat "$LOG")) (#1169)"
fi

# --- 4c. the documented row model (#833 a A1) ---------------------------------------
# The two docs pages describing heal.log must carry the two-row contract
# (healed + chown-failed): the canonical docs-pin shape — raw un-ridden
# grep over a single-line fragment (conventions.md "Source-counting pins",
# markdown exemption #472).
check "docs: the how-to page names the chown-failed row model (#833 a A1)" \
    grep -qF -- 'chown-failed <operand>` row' "$DOCS_HEAL_HOWTO"
check "docs: the reference page names the chown-failed row model (#833 a A1)" \
    grep -qF -- 'chown-failed` row when the operand' "$DOCS_FILES_REF"
# The #996 G5 disposition is a docs claim: the enumeration universe
# boundary lives on the how-to page's Limits list (raw docs-pin shape,
# single-line fragment verified against the wrap).
check "docs: the Limits bullet names the worktree/absolute-gitdir residual (#1168 a Q1)" \
    grep -qF -- 'reports an absolute gitdir' "$DOCS_HEAL_HOWTO"
check "docs: the Limits list states the symlinked-.git enumeration boundary (#996 G5)" \
    grep -qF -- 'is outside that enumeration' "$DOCS_HEAL_HOWTO"
# #1086: single-line fragments (the docs-pin rule -- house wrapping
# splits phrases, the fragment stays on one line in both pages).
check "docs: the how-to names post-commit as the git commit carrier (#1086)" \
    grep -qF -- '`git commit` rides `post-commit`' "$DOCS_HEAL_HOWTO"
check "docs: the security model names post-commit as the git commit carrier (#1086)" \
    grep -qF -- '`git commit` rides `post-commit`' "$DOCS_SECURITY_MODEL"
check "docs: the reference page counts five heal hook bodies (#1086)" \
    grep -qF -- 'The five heal hook bodies' "$DOCS_FILES_REF"

# --- 4. hook bodies: byte-identity -------------------------------------------------

_ident=1
for _h in post-merge post-rewrite post-index-change post-commit; do
    cmp -s "$HOOKS/post-checkout" "$HOOKS/$_h" || _ident=0
done
if [ "$_ident" = 1 ]; then
    pass "hooks: the five shipped bodies are byte-identical (filename selects the event)"
else
    fail "hooks: body drift across post-merge/post-checkout/post-rewrite/post-index-change/post-commit"
fi
# #1086: the fifth body rides every deploy list -- install.sh's fetch
# list, update's KIT_FILES and the deploy manifest's 755 row (executed
# by git itself through core.hooksPath, like its four siblings).
check_live "deploy: install.sh fetch list ships the post-commit hook (#1086)" "$INSTALL" \
    -qF 'opencode-permissions-kit-lib/git-heal/hooks/post-commit'
check_live "deploy: update.sh KIT_FILES ships the post-commit hook (#1086)" "$UPDATE" \
    -qF 'opencode-permissions-kit-lib/git-heal/hooks/post-commit'
check_live "deploy: the deploy manifest carries post-commit at 755 (#1086)" "$DEPLOY_LIB" \
    -qF 'opencode-permissions-kit-lib/git-heal/hooks/post-commit 755'

# --- 5. the carrier matrix (measured, not assumed — #671 pilot) --------------------
# Scratch lib + stub sudo: the hooks resolve the shipped logic against
# GH_LIBDIR, sudo de-escalates to this user, the heal runs with its
# nonroot override. Every assertion compares audit-line counts.
# _mlog: the healed-line count, 0-safe (grep -c already prints 0 on a
# no-match rc 1; only a MISSING file must map to 0 explicitly).

mkdir -p "$WORK/lib/git-heal/hooks" "$WORK/zone"
cp "$HEAL" "$WORK/lib/git-heal/"
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$HOOKS/$_h" "$WORK/lib/git-heal/hooks/"
done
printf '%s\n' "$WORK/zone" "# a comment line rides along (#660 M6)" "" >"$CONF"
: >"$LOG"

_gitenv() { # env prefix for every matrix git call
    printf 'GH_LIBDIR=%s GH_PROJECTS_CONF=%s GH_LOG=%s GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER=%s GP_NO_HINT=1' \
        "$WORK/lib" "$CONF" "$LOG" "$(id -un)"
}
_mgit() { # git in the matrix zone (hooks + env applied)
    env PATH="$WORK/sbin:$PATH" $(_gitenv) git -C "$WORK/zone/repo" "$@"
}
_mlog() {
    _ml_n=$(grep -c 'healed' "$LOG" 2>/dev/null) || true
    printf '%s\n' "${_ml_n:-0}"
}

_settle_tie() { # clock-step guard (#741): spin (bounded) until the
    # index on disk is stamped strictly later than f — the physical
    # invariant the settled half's quiet-guarantee rests on. A backward
    # host-clock step inside the add->rewrite window stamps status #1's
    # rewrite at or before f's second (measured on the WSL2 host: steps
    # up to 2.5 s, ~15/h even idle — #741 journal forensics); in that
    # state a re-fire is git's documented racy-clean behavior, not a
    # heal defect, so wait the step out and let a status re-establish a
    # strictly-newer index before the quiet assertion runs. The body runs
    # whenever the invariant is already violated on entry: a backward step
    # lands it violated, and so does a same-second repair on a fast honest
    # host (the racy leg's pr-01196 rework removed the sleep that used to
    # pre-stamp a later second). Both converge inside the bounded spin.
    _st_tries=0
    while [ "$(stat -c %Y "$WORK/zone/repo/.git/index")" \
        -le "$(stat -c %Y "$WORK/zone/repo/f")" ] &&
        [ "$_st_tries" -lt 5 ]; do
        sleep 1
        _mgit status --porcelain >/dev/null 2>&1
        _st_tries=$((_st_tries + 1))
    done
}

git -C "$WORK/zone" init -q -b main repo
git -C "$WORK/zone/repo" config user.email t@e
git -C "$WORK/zone/repo" config user.name t
git -C "$WORK/zone/repo" config core.hooksPath "$WORK/lib/git-heal/hooks"
echo one >"$WORK/zone/repo/f"
_mgit add f
_mgit commit -q -m c1

_before=$(_mlog)
_mgit checkout -q -b side
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: checkout -b heals via post-checkout"
else
    fail "matrix: checkout -b did not fire a heal"
fi

_before=$(_mlog)
_mgit checkout -q main
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: cross-branch checkout heals via post-checkout"
else
    fail "matrix: cross-branch checkout did not fire a heal"
fi

_before=$(_mlog)
_mgit reset -q --hard HEAD
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: reset --hard heals via post-index-change (no post-reset exists)"
else
    fail "matrix: reset --hard did not fire a heal"
fi

echo two >"$WORK/zone/repo/f"
# Deterministic freshness (the sleep-only settle flaked while two e2e
# suites loaded the host): staging caches this OLD mtime, so the entry
# can never be racily-clean (file mtime < index write second) and the
# fresh-cache status below is provably quiet under any load.
touch -d "@$(($(date +%s) - 120))" "$WORK/zone/repo/f"
_before=$(_mlog)
_mgit add f
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: git add heals via post-index-change"
else
    fail "matrix: git add did not fire a heal"
fi

_before=$(_mlog)
_mgit commit -q -m c2
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: the as-is commit's index write heals via post-index-change (the #1086 end-state pins sit in 5b)"
else
    fail "matrix: commit did not fire a heal"
fi

# Fresh-cache status: the index is CURRENT (f's cached stat is two
# minutes old -- the add/commit writes just refreshed everything), so
# status writes nothing and post-index-change must NOT fire. The racy
# nuance stays documented: a same-second mtime WOULD re-smudge
# (measured -- every same-second status rewrites the index until a
# second passes); the old-mtime staging keeps this arm out of that
# timing class.
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" = "$_before" ]; then
    pass "matrix: fresh-cache status writes nothing and fires nothing"
else
    fail "matrix: fresh-cache status fired a heal (over-firing)"
fi

# Stale-cache status: an mtime-touch without content change makes the
# refreshing status rewrite the index stat cache — the T5 pilot case
# (VS Code/gitk refreshing while the agent edits).
sleep 1
touch "$WORK/zone/repo/f"
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: stale-cache refreshing status heals via post-index-change (T5)"
else
    fail "matrix: stale-cache status did not fire a heal"
fi

# Racy-clean status — the same-second nuance the hook header documents,
# pinned as the racy half of the carrier claim (#674 a C1). A staged
# entry whose cached mtime ties the index-write second is racily clean;
# until a boundary-crossing rewrite stamps a newer index mtime, EVERY
# status re-smudges (rewrites the index, post-index-change fires). The
# tie holds only when the add lands in f's write second: an add that
# straddles the boundary stamps the index strictly AFTER f's cached
# second, the entry is not racily clean, the status writes nothing and
# the hook legitimately never fires — the CI-only flake this leg used
# to bet on (#1010: warm local hosts green while cold CI runners red).
# The leg therefore FORCES the untied state and repairs it in-arm,
# making every assert deterministic under the documented clock class
# (steps below the staging backdate's 120 s — the #741 forensics
# measured 2.5 s): the untied status must stay quiet (proof the tie
# really is defeated — f's cached second sits strictly below any
# index write), then touch -r re-imposes the tie (the index's own
# mtime onto f) and the next status must fire again — via the
# stat-dirty refresh (f's re-stamped mtime differs from the cached
# stat) or the pure racy re-smudge; post-index-change fires either
# way. Residual, kept honest: the quiet assert's own sabotage proof
# (dropping the staging line) rides the warm tie holding — all but
# boundary-crossing sabotage runs redden it; an accidental straddle
# leaves it green (pr-01196 a Q2; estimate, not a measured rate). The
# settled half's quiet-guarantee holds on the
# invariant "index on disk stamped strictly later than f": a backward
# host-clock step inside the window defeats it (#741), and on a fast
# host the repair can land inside the add's own second, leaving the
# tie in place. _settle_tie verifies the invariant instead of trusting
# the status spacing and converges past both; the pin below re-imposes
# the tie to prove the guard discriminates.
echo racy >"$WORK/zone/repo/f"
# force the untied state (#1010) with the fresh-cache leg's own staging
# idiom: this OLD mtime puts f's cached second strictly below any index
# write — immune to the add's timing and to backward clock steps that
# stay inside the backdate window (a ≥ 120 s step re-ties the entry)
touch -d "@$(($(date +%s) - 120))" "$WORK/zone/repo/f"
_mgit add f
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" = "$_before" ]; then
    pass "matrix: forced straddle — the untied status writes nothing and fires nothing"
else
    fail "matrix: untied straddle status fired (straddle setup broken)"
fi
touch -r "$WORK/zone/repo/.git/index" "$WORK/zone/repo/f"
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: re-imposed tie — the status re-smudges and fires again (#674 a C1)"
else
    fail "matrix: re-imposed-tie status did not fire"
fi
_settle_tie
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" = "$_before" ]; then
    pass "matrix: tie broken — the settled status after is quiet"
else
    fail "matrix: settled status fired again (tie not broken)"
fi

# Guard pin (#741): re-impose the tie directly — touch the index back to
# f's cached second, the tie member a ≤ 1 s backward step leaves behind
# (larger steps stamp the index strictly earlier; the guard's -le covers
# the whole family — probe-proven in #741) — and require the guard to
# converge back to a quiet settled status. Discriminates the guard:
# without _settle_tie the assert below reds, because the tie still holds
# when the settled status runs and git legitimately re-smudges.
touch -d "@$(stat -c %Y "$WORK/zone/repo/f")" "$WORK/zone/repo/.git/index"
_settle_tie
_before=$(_mlog)
_mgit status --porcelain >/dev/null
if [ "$(_mlog)" = "$_before" ]; then
    pass "matrix: settled status converges after a re-imposed tie (clock-step guard #741)"
else
    fail "matrix: settled status fired on a re-imposed tie (clock-step guard broken)"
fi

# --- 5b. #1086: the END state, not the fire ---------------------------------------
# post-index-change fires MID-commit for the lock-held commit forms
# (`commit -a`, a pathspec): git writes index.lock, fires the hook while
# the lock is still held and renames the lock over index at the very
# end -- so that heal lands on the OLD index and the row-count pin above
# is green either way. The pin therefore asks WHICH index a heal SAW: an
# observing sudo stub logs the gitdir index's inode and the lock's
# presence at heal time (the hooks pass one operand, the common gitdir),
# and the assertion is "some heal run saw the FINAL index with the lock
# gone". The inode alone discriminates -- the old index and index.lock
# coexist, so they never share one. The as-is commit is the positive
# control (true before #1086 as well); the pathspec, --include, --only
# and -a commits ride post-commit, and the in-suite discrimination arm
# below executes the red path with the file moved aside. The stub's
# one external: stat.
mkdir -p "$WORK/sbin-obs"
cat >"$WORK/sbin-obs/sudo" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do
    case "$1" in
    -*) shift ;;
    *) break ;;
    esac
done
# $1 = the heal script, $2 = the common gitdir (the hooks' one operand)
printf '%s %s\n' "$(stat -c %i -- "$2/index" 2>/dev/null || echo -)" \
    "$([ -e "$2/index.lock" ] && echo lock || echo -)" >>"$GH_OBSERVE"
exec "$@"
EOF
chmod +x "$WORK/sbin-obs/sudo"
_mgit_obs() { # matrix-zone git with every heal observed by the stub
    env PATH="$WORK/sbin-obs:$PATH" GH_OBSERVE="$WORK/observed" $(_gitenv) \
        git -C "$WORK/zone/repo" "$@"
}
_saw_final() { # rc 0 when a logged heal run saw the index on disk NOW
    grep -qxF "$(stat -c %i -- "$WORK/zone/repo/.git/index") -" "$WORK/observed"
}

echo k >"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs add k
# The control observes the commit's OWN heal: its log starts empty
# (#1164 a D1) -- the add's line must not be able to satisfy it.
: >"$WORK/observed"
_mgit_obs commit -q -m ck
if _saw_final; then
    pass "end state: a heal saw the final index of the as-is commit (control)"
else
    fail "end state: no heal saw the final index after the as-is commit"
fi
echo k2 >>"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs commit -q -m ck2 -- k
if _saw_final; then
    pass "end state: a heal saw the final index of the pathspec commit -- post-commit after the final rename (#1086)"
else
    fail "end state: the pathspec commit healed only the old, locked-out index (#1086)"
fi
# --include and --only: the two lock-held forms the header names
# besides -a and a pathspec (#1164 a C3) -- each needs a heal that saw
# the final index.
echo k5 >>"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs commit -q -i k -m ck5
if _saw_final; then
    pass "end state: a heal saw the final index of commit --include -- post-commit after the final rename (#1086)"
else
    fail "end state: commit --include healed only the old, locked-out index (#1086)"
fi
echo k6 >>"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs commit -q -o k -m ck6
if _saw_final; then
    pass "end state: a heal saw the final index of commit --only -- post-commit after the final rename (#1086)"
else
    fail "end state: commit --only healed only the old, locked-out index (#1086)"
fi
echo k3 >>"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs commit -qam ck3
if _saw_final; then
    pass "end state: a heal saw the final index of commit -a -- post-commit after the final rename (#1086)"
else
    fail "end state: commit -a healed only the old, locked-out index (#1086)"
fi
if grep -q ' lock$' "$WORK/observed"; then
    pass "end state: commit -a's mid-commit heal ran against the locked old index (the #1086 mechanism)"
else
    fail "end state: commit -a fired no mid-commit heal on the locked index (mechanism changed -- re-measure)"
fi
: >"$WORK/observed"
_mgit_obs commit -q --amend -m ck3a
if _saw_final; then
    pass "end state: a heal saw the final index of commit --amend (post-commit or post-rewrite -- the stub cannot attribute hooks)"
else
    fail "end state: no heal saw the final index after commit --amend"
fi
# In-suite discrimination (the section 6 carrier idiom): without the
# post-commit file the same commit -a leaves NO heal that saw the final
# index -- the lockout the issue reports. An executed red path, never a
# remembered one.
mv "$WORK/lib/git-heal/hooks/post-commit" "$WORK/pc-aside"
echo k4 >>"$WORK/zone/repo/k"
: >"$WORK/observed"
_mgit_obs commit -qam ck4
if _saw_final; then
    fail "discrimination: commit -a saw a final-index heal without post-commit (the end-state pin cannot discriminate)"
else
    pass "discrimination: without post-commit no heal sees the final index of commit -a (#1086)"
fi
mv "$WORK/pc-aside" "$WORK/lib/git-heal/hooks/post-commit"

# Fast-forward pull: post-merge fires on --ff-only pulls (the pilot's
# scratch-proven carrier). Advance origin/main from a throwaway branch,
# keep local main behind, then pull --ff-only (no clone needed).
git -C "$WORK/zone" init -q --bare origin.git
_mgit remote add origin "$WORK/zone/origin.git"
# The push's own outcome is part of the assertion (#1164 a C5): a
# FAILED push fires nothing either and would otherwise green this pin
# -- so the rc is observed, and the direct env form is used because
# _mgit discards both rc and output by design.
_before=$(_mlog)
_push_rc=0
_push_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/zone/repo" push -q origin main 2>&1) || _push_rc=$?
if [ "$_push_rc" -eq 0 ] && [ "$(_mlog)" = "$_before" ]; then
    pass "push fires no heal: the push succeeded, the heal count stayed equal (#1086)"
else
    fail "push pin: rc=$_push_rc rows before=$_before after=$(_mlog) out=$_push_out -- a failed push or a carrier riding the push (#1086)"
fi
_mgit checkout -q -b throwaway
echo three >"$WORK/zone/repo/g"
_mgit add g
_mgit commit -q -m c3
_mgit push -q origin throwaway:main 2>/dev/null
_mgit checkout -q main
git -C "$WORK/zone/repo" branch -q -D throwaway
_before=$(_mlog)
env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/zone/repo" pull -q --ff-only origin main 2>/dev/null
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: fast-forward pull heals via post-merge"
else
    fail "matrix: ff-pull did not fire a heal"
fi

# Rebase: post-rewrite.
_mgit checkout -q -b feature
echo four >"$WORK/zone/repo/h"
_mgit add h
_mgit commit -q -m c4
_mgit checkout -q main
echo five >"$WORK/zone/repo/i"
_mgit add i
_mgit commit -q -m c5
_before=$(_mlog)
_mgit rebase -q HEAD feature >/dev/null 2>&1 || _mgit rebase feature >/dev/null 2>&1
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: rebase heals via post-rewrite"
else
    fail "matrix: rebase did not fire a heal"
fi

# Worktree: the hook must resolve the COMMON gitdir (the main .git is
# the allowlisted, heal-worthy dir) even when firing inside a worktree.
_before=$(_mlog)
env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/zone/repo" worktree add -q "$WORK/zone/wt2" -b wtb 2>/dev/null
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "matrix: worktree add heals the common gitdir (post-checkout, --git-common-dir)"
else
    fail "matrix: worktree add did not fire a heal"
fi

# --- 6. no-op outside the roots + carrier discrimination + sudo-failed arm ---------

git -C "$WORK" init -q -b main outside 2>/dev/null
# A commit first, or checkout -b runs on an unborn HEAD and never
# fires post-checkout -- the no-op pin would pass vacuously (found by
# sabotage cycle 3: deleting the allowlist left it green).
git -C "$WORK/outside" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$WORK/outside" config user.email t@e
git -C "$WORK/outside" config user.name t
git -C "$WORK/outside" config core.hooksPath "$WORK/lib/git-heal/hooks"
_before=$(_mlog)
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/outside" checkout -q -b wherever 2>&1) || true
if [ "$(_mlog)" = "$_before" ] && [ -z "$_out" ]; then
    pass "no-op: a repo outside the kit roots heals nothing, prints nothing"
else
    fail "no-op: outside arm fired (log grew or stderr: $_out)"
fi

# Carrier discrimination: WITHOUT post-index-change the index-write
# family stops healing while checkout still does — the pin that keeps
# each op tied to its measured carrier.
mv "$WORK/lib/git-heal/hooks/post-index-change" "$WORK/pic-aside"
git -C "$WORK/outside" config --unset core.hooksPath
git -C "$WORK/zone/repo" config core.hooksPath "$WORK/lib/git-heal/hooks"
echo six >"$WORK/zone/repo/j"
_before=$(_mlog)
env PATH="$WORK/sbin:$PATH" $(_gitenv) git -C "$WORK/zone/repo" add j
if [ "$(_mlog)" = "$_before" ]; then
    pass "discrimination: add stops healing without post-index-change"
else
    fail "discrimination: add healed without post-index-change (wrong carrier)"
fi
_before=$(_mlog)
env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/zone/repo" checkout -q -b still-covered
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "discrimination: checkout still heals via post-checkout"
else
    fail "discrimination: checkout stopped healing too (carrier set broken)"
fi
mv "$WORK/pic-aside" "$WORK/lib/git-heal/hooks/post-index-change"

# Sudo exists but fails: the git op itself must survive, one stderr
# line explains the skip — the "did not run" class names the rc and
# relays the failing leg's own output (#966 G6: the old message
# blamed sudoers for what was often the heal's own refusal; the stub
# here exits 1 silently, so the relay adds no lines and the rc row
# alone carries the arm). Nothing heals.
printf '#!/bin/sh\nexit 1\n' >"$WORK/sbin/sudo"
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) \
    git -C "$WORK/zone/repo" checkout -q -b sudo-broken 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF 'heal did not run (rc 1)' &&
    ! printf '%s' "$_out" | grep -qF 'sudo unavailable' &&
    [ "$(_mlog)" = "$_before" ]; then
    pass "sudo-failed: the git op survives, the did-not-run row names the rc, nothing heals (#966 G6)"
else
    fail "sudo-failed arm (rc=$_hr_rc out=$_out)"
fi
# The sudo-unavailable class keeps its own row (#966 G6): a controlled
# PATH without sudo at all — the hook's stderr names unavailability,
# never a fabricated rc. Externals enumerated (conventions.md "Test
# sandbox", controlled PATH): git (rev-parse
# in the repo cwd), sed (the install.conf storage read — silent on the
# seam-less host), sh (the hook's own interpreter); printf is builtin.
mkdir -p "$WORK/nosudo"
ln -sf "$(command -v git)" "$WORK/nosudo/git"
ln -sf "$(command -v sed)" "$WORK/nosudo/sed"
printf '%s\n' "$WORK/zone" >"$CONF" # explicit: independent of the matrix's conf drift
_hr_rc=0
_out=$(cd "$WORK/zone/repo" && env PATH="$WORK/nosudo" GH_LIBDIR="$WORK/lib" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" GP_NO_HINT=1 GP_STORAGE=none \
    "$WORK/lib/git-heal/hooks/post-checkout" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF 'heal skipped (sudo unavailable)' &&
    ! printf '%s' "$_out" | grep -qF 'did not run'; then
    pass "sudo-missing: the unavailable row is its own class, the hook exits 0 (#966 G6)"
else
    fail "sudo-missing arm (rc=$_hr_rc out=$_out)"
fi
# Restore the ORIGINAL flag-stripping stub — a bare `exec "$@"`
# restore (the pre-#704 spelling) leaves a stub that dies on sudo's
# leading `-n` (exec takes `-n` for the command name: "not found",
# rc 127), and every later sudo consumer inherits the breakage
# (found by the #704 storage fast-path arm, measured 2026-11-22).
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do\n    case "$1" in\n    -*) shift ;;\n    *) break ;;\n    esac\ndone\nexec "$@"\n' >"$WORK/sbin/sudo"

# --- 6b. hooks: the git-protection fast path + adopt hint (#704) --------------------
# The storage leg of the fast path: a repo whose COMMON gitdir sits
# under GP_STORAGE fires the heal even when no conf root matches; the
# hint (below) is silenced per-arm instead of via _gitenv's blanket
# GP_NO_HINT=1.
git -C "$WORK" init -q -b main gpstorage-zone 2>/dev/null
git -C "$WORK/gpstorage-zone" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
printf '%s\n' "$WORK/r1" >"$CONF" # conf deliberately does NOT match
git -C "$WORK/gpstorage-zone" config core.hooksPath "$WORK/lib/git-heal/hooks"
_before=$(_mlog)
env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_STORAGE="$WORK/gpstorage-zone" GP_STORAGE="$WORK/gpstorage-zone" \
    git -C "$WORK/gpstorage-zone" checkout -q -b storage-hit 2>/dev/null || true
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a gitdir under the storage root heals (fast path, #704)"
else
    fail "hook: storage fast path did not fire (#704)"
fi

# Trailing-slash normalization (#930 G1): a hand-edited "<root>/" line
# must not silently disable the hook while the readers normalize
# (heal-index-head's own gate and the report-surface readers) and
# `opk git-heal status` shows ON. Conf leg: the zone root spelled with
# a trailing slash still fires. GP_STORAGE=none pins the negative
# control host-independently (#971 a D1) — without it the hook falls
# back to the HOST install.conf's GITDIR_STORAGE, and on a host whose
# storage prefix-matches the scratch a sabotaged conf strip would
# still grow the log via the storage leg.
printf '%s\n' "$WORK/zone/" "# comment" >"$CONF"
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE=none \
    git -C "$WORK/zone/repo" checkout -q -b slashconf 2>&1) || _hr_rc=$?
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a conf root spelled with a trailing slash still heals (fast-path normalization, #930 G1)"
else
    fail "hook: trailing-slash conf root missed the fast path (rc=$_hr_rc out=$_out)"
fi
# Dot-form normalization (#996 G1/G4): the hook's strip loop and the
# authority's strip-first gate share one spelling universe — `x//` and
# `x/.` conf roots fire the fast path AND the spawned heal authorizes
# (the log grows; with the old gate order the heal refused rc 1 and the
# hook printed the sudoers misattribution).
printf '%s\n' "$WORK/zone//" "# comment" >"$CONF"
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE=none \
    git -C "$WORK/zone/repo" checkout -q -B dotconf-slashes 2>&1) || _hr_rc=$?
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a conf root spelled 'x//' still heals (strip parity, #996 G1)"
else
    fail "hook: 'x//' conf root missed the fast path (rc=$_hr_rc out=$_out)"
fi
printf '%s\n' "$WORK/zone/." "# comment" >"$CONF"
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE=none \
    git -C "$WORK/zone/repo" checkout -q -B dotconf-dot 2>&1) || _hr_rc=$?
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a conf root spelled 'x/.' still heals (strip parity, #996 G4)"
else
    fail "hook: 'x/.' conf root missed the fast path (rc=$_hr_rc out=$_out)"
fi
# Storage leg: GP_STORAGE spelled with a trailing slash still fires
# (the strip must leave a non-storage value like `none` untouched --
# it has no trailing slash and never matched this arm anyway).
# GH_STORAGE is the clean spelling for the heal's own reader gate
# (the gate's strip is pinned via its conf arm's slashy root, not via
# a slashy GH_STORAGE value) -- the slash lives on the HOOK's seam
# only, which is the leg this pin discriminates.
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_STORAGE="$WORK/gpstorage-zone" GP_NO_HINT=1 GP_STORAGE="$WORK/gpstorage-zone/" \
    git -C "$WORK/gpstorage-zone" checkout -q -b slash-storage 2>&1) || _hr_rc=$?
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a storage root spelled with a trailing slash still heals (#930 G1)"
else
    fail "hook: trailing-slash storage missed the fast path (rc=$_hr_rc out=$_out)"
fi
# Dot-form storage leg (#996 G4): GP_STORAGE spelled `x/.` still fires.
_before=$(_mlog)
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GH_STORAGE="$WORK/gpstorage-zone" GP_NO_HINT=1 GP_STORAGE="$WORK/gpstorage-zone/." \
    git -C "$WORK/gpstorage-zone" checkout -q -b dot-storage 2>&1) || _hr_rc=$?
if [ "$(_mlog)" -gt "$_before" ]; then
    pass "hook: a storage root spelled 'x/.' still heals (#996 G4)"
else
    fail "hook: dot-form storage missed the fast path (rc=$_hr_rc out=$_out)"
fi

# The refusal relay (#966 G6): the fast path matches, but the heal's
# own reader gate refuses — GH_STORAGE carries a non-absolute value for
# the heal (the hook's strip loop runs on GP_STORAGE, so the two legs
# diverge by seam) and the flag-stripping stub sudo execs the heal with
# the env inherited. The hook's row names the rc AND the refusal cause
# rides through — no more sudoers misattribution for a legitimate
# refusal.
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GP_NO_HINT=1 GP_STORAGE="$WORK/gpstorage-zone" GH_STORAGE=relative \
    git -C "$WORK/gpstorage-zone" checkout -q -b relay-arm 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'heal did not run (rc 1)' &&
    printf '%s' "$_out" | grep -qF 'outside kit-managed roots' &&
    ! printf '%s' "$_out" | grep -qF 'sudo unavailable'; then
    pass "refusal relay: the heal's own cause rides the hook's did-not-run row (#966 G6)"
else
    fail "refusal relay arm (rc=$_hr_rc out=$_out)"
fi

# The relay's render strip (#1100 a X1): the heal's refusal rows echo
# raw $gd — a repo inside a control-byte-named directory puts ESC
# bytes into the capture, and the relay must not forward them raw.
# Fixture: the repo dir name carries an ESC byte; the hook matches via
# the STORAGE seam (GP_STORAGE), the heal's own legs (conf non-matching,
# GH_STORAGE unset) refuse the gitdir, and the refusal row carries the
# raw bytes the strip then removes. The TEXT survives (the strip kills
# control bytes only); the ESC byte itself must not reach stderr.
_esc_zone="$WORK/esc$(printf '\033')zone"
git init -q "$_esc_zone/repo" 2>/dev/null
git -C "$_esc_zone/repo" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$_esc_zone/repo" config core.hooksPath "$WORK/lib/git-heal/hooks"
printf '%s\n' "$WORK/zone" >"$CONF" # deliberately non-matching conf root
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GP_NO_HINT=1 GP_STORAGE="$_esc_zone" \
    git -C "$_esc_zone/repo" checkout -q -B escx 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'heal did not run (rc 1)' &&
    printf '%s' "$_out" | grep -qF 'outside kit-managed roots' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "relay strip: the capture's control bytes die, the refusal text rides (#1100 a X1)"
else
    fail "relay strip arm (rc=$_hr_rc out=$_out)"
fi

# The adopt hint: a MANAGED tree with a classic .git layout carries
# the wholesale arm — the hook says so and names the command. GP_NO_HINT
# is unset for this arm (the matrix blanket silences it).
printf '%s\n' "$WORK/zone" "# comment" "" >"$CONF"
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE="$WORK/gpstor" \
    env -u GP_NO_HINT git -C "$WORK/zone/repo" checkout -q -b hint-arm 2>&1) || _hr_rc=$?
if printf '%s' "$_out" | grep -qF '[opk git-protection post-checkout] kit-managed tree with classic .git layout' &&
    printf '%s' "$_out" | grep -qF 'run: sudo opk git-protection adopt'; then
    pass "hook: classic .git in a managed tree gets the adopt hint (#704)"
else
    fail "hook: hint arm (rc=$_hr_rc out=$_out)"
fi

# Self-silencing: a POINTER .git (adopted layout) gets no hint — git
# works through the pointer, the hint condition is dir-only.
git -C "$WORK" init -q -b main gpadopted 2>/dev/null
git -C "$WORK/gpadopted" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
mkdir -p "$WORK/gpstor"
mv "$WORK/gpadopted/.git" "$WORK/gpstor/adopted.git"
printf 'gitdir: %s\n' "$WORK/gpstor/adopted.git" >"$WORK/gpadopted/.git"
git -C "$WORK/gpadopted" config core.hooksPath "$WORK/lib/git-heal/hooks"
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" GH_LIBDIR="$WORK/lib" GH_PROJECTS_CONF="$CONF" \
    GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 GH_AGENT_USER="$(id -un)" \
    GP_STORAGE="$WORK/gpstor" \
    git -C "$WORK/gpadopted" checkout -q -b adopted-quiet 2>&1) || _hr_rc=$?
if ! printf '%s' "$_out" | grep -qF 'opk git-protection'; then
    pass "hook: an adopted (pointer .git) tree gets no hint — self-silencing (#704)"
else
    fail "hook: pointer-silence arm (rc=$_hr_rc out=$_out)"
fi

# The decline marker silences the hint (a host that said no is not
# nagged on every checkout).
_hr_rc=0
_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE=none \
    env -u GP_NO_HINT git -C "$WORK/zone/repo" checkout -q -b declined-quiet 2>&1) || _hr_rc=$?
if ! printf '%s' "$_out" | grep -qF 'opk git-protection'; then
    pass "hook: GITDIR_STORAGE=none silences the hint (#704)"
else
    fail "hook: decline-marker arm (rc=$_hr_rc out=$_out)"
fi
# restore the conf the matrix expects
printf '%s\n' "$WORK/zone" "# a comment line rides along (#660 M6)" "" >"$CONF"

# --- 6c. hooks: the adopt hint's argument is a paste-safe word (#766) ---------------
# The printed `sudo opk git-protection adopt <toplevel>` line is data
# until pasted -- then it is shell structure. The toplevel path
# (folder names under it are agent-influenceable, group-writable
# trees) must arrive as ONE shell word: bare when plain, single-quoted
# with '\'' escaping otherwise, NO command at all for a control byte
# (a rename hint instead). The round trip parses the printed text as
# SOURCE in a fresh shell of the same dialect -- the way a pasted line
# is read; the shell is the authority, never a hand-rolled quote check
# (the _gp_q matrix model, test-git-protection-core.sh).
_hq_tab=$(printf '\t')
_hq_nl=$(printf 'a\nb')
_hq_fail=""
_hq_n=0
for _hq_name in "my proj" "a;b" "it's" "a \$(id) b" "b\`tick\`x" "hq-plain" "a${_hq_tab}b" "${_hq_nl}"; do
    _hq_n=$((_hq_n + 1))
    _hq_repo="$WORK/zone/$_hq_name"
    git -C "$WORK/zone" init -q -b main "$_hq_name" 2>/dev/null || continue
    git -C "$_hq_repo" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
    git -C "$_hq_repo" config core.hooksPath "$WORK/lib/git-heal/hooks"
    _hq_rc=0
    _hq_out=$(env PATH="$WORK/sbin:$PATH" $(_gitenv) GP_STORAGE="$WORK/gpstor" \
        env -u GP_NO_HINT git -C "$_hq_repo" checkout -q -b "hq-$_hq_n" 2>&1) || _hq_rc=$?
    case "$_hq_name" in
        *[[:cntrl:]]*)
            # control byte: NO command line, the rename hint instead
            if printf '%s' "$_hq_out" | grep -qF 'run: sudo opk git-protection adopt'; then
                _hq_fail="$_hq_fail printed-a-command:[$_hq_name]"
            elif ! printf '%s' "$_hq_out" |
                grep -qF 'toplevel path carries a control byte -- rename the folder'; then
                _hq_fail="$_hq_fail no-rename-hint:[$_hq_name]"
            fi
            ;;
        *)
            _hq_arg=$(printf '%s' "$_hq_out" |
                sed -n 's/^.*run: sudo opk git-protection adopt //p' | head -n 1)
            if [ -z "$_hq_arg" ]; then
                _hq_fail="$_hq_fail no-command:[$_hq_name]"
                continue
            fi
            for _hq_sh in dash bash; do
                _hq_hrc=0
                _hq_rt=$("$_hq_sh" -c 'eval "set -- $1"; printf "%s|%s" "$#" "$1"' _ "$_hq_arg") || _hq_hrc=$?
                if [ "$_hq_hrc" != 0 ] || [ "$_hq_rt" != "1|$_hq_repo" ]; then
                    _hq_fail="$_hq_fail $_hq_sh:[$_hq_name]->[$_hq_arg]"
                fi
            done
            ;;
    esac
done
if [ -z "$_hq_fail" ]; then
    pass "hook hint: the adopt argument round-trips as one word through dash and bash; control bytes get no command (#766)"
else
    fail "hook hint paste-safety ($_hq_fail)"
fi

# --- 7. git-heal-core.sh: state machine + on/off/usage ------------------------------

_purity_out=$(sh -c '. "$1"' _ "$CORE" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "core: sourcing git-heal-core.sh runs nothing, prints nothing"
else
    fail "core: sourcing must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi

_ui_stubs() {
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_error() { echo "error: $*" >&2; }
    ui_warn() { echo "warn: $*"; }
}
_core_run() { # <expr>: sources ui stubs + core with the scratch env
    (
        _ui_stubs
        . "$CORE"
        # exported: the heal sweep and git children must see them
        GH_LIBDIR="$WORK/lib"
        GH_DEV_HOME="$WORK/devhome"
        GH_SUDO=""
        GH_PROJECTS_CONF="$CONF"
        GH_LOG="$LOG"
        GH_ALLOW_NONROOT=1
        GH_CONF_RELAX=1
        GH_AGENT_USER="$(id -un)"
        INSTALL_CONF="$WORK/install.conf"
        export GH_LIBDIR GH_DEV_HOME GH_SUDO GH_PROJECTS_CONF GH_LOG \
            GH_ALLOW_NONROOT GH_CONF_RELAX GH_AGENT_USER INSTALL_CONF
        eval "$1"
    ) 2>&1
}

printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\n' "$(id -un)" "$(id -un)" >"$WORK/install.conf"
mkdir -p "$WORK/devhome"
: >"$WORK/devhome/.gitconfig"

_out=$(_core_run '_ghc_state')
if [ "$_out" = off ]; then
    pass "core: state off with no core.hooksPath"
else
    fail "core: state off (got $_out)"
fi

git config --file "$WORK/devhome/.gitconfig" core.hooksPath "$WORK/lib/git-heal/hooks"
_out=$(_core_run '_ghc_state')
if [ "$_out" = on ]; then
    pass "core: state on when hooksPath holds the kit dir"
else
    fail "core: state on (got $_out)"
fi

git config --file "$WORK/devhome/.gitconfig" core.hooksPath /dev/null
_out=$(_core_run '_ghc_state')
if [ "$_out" = foreign ]; then
    pass "core: state foreign for a non-kit value"
else
    fail "core: state foreign (got $_out)"
fi

rm -f "${WORK:?}/devhome/.gitconfig"
_out=$(GH_DEV_HOME="$WORK/devhome-no-such" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = unknown ]; then
    pass "core: state unknown when the dev gitconfig is unreadable"
else
    fail "core: state unknown (got $_out)"
fi

# #896 (S2), behavioral: _ghc_devuser refuses a flag-shaped conf
# DEFAULT_USER — the empty-only refusal passed such a value verbatim
# to the getent and sudo -u consumers ("sudo: unknown user -n", its -u
# consumes the token as a VALUE — the #894 a Q2 probe shape). The gate
# refuses loud with the sanitized name in the message. The conf seam
# is injected INSIDE the eval string (the _core_run harness assigns
# INSTALL_CONF unconditionally — the outer-prefix discard shape).
printf 'DEFAULT_USER=-n\nOPENCODE_USER=%s\n' "$(id -un)" >"$WORK/install-flag966.conf"
_ghc966_rc=0
_ghc966_out="$(_core_run 'INSTALL_CONF="$WORK/install-flag966.conf"; _ghc_devuser')" || _ghc966_rc=$?
if [ "$_ghc966_rc" -ne 0 ] &&
    printf '%s' "$_ghc966_out" | grep -qF 'invalid DEFAULT_USER value in' &&
    printf '%s' "$_ghc966_out" | grep -qF "('-n')"; then
    pass "git-heal core: a flag-shaped DEFAULT_USER refuses at the conf read (#896 S2)"
else
    fail "git-heal core: flag-shaped DEFAULT_USER not refused (rc=$_ghc966_rc out=$_ghc966_out) (#896 S2)"
fi
# #896 (S2), source pin: the message fragment is site-unique in this
# file (one DEFAULT_USER gate), so the needle ties the behavioral arm
# to the shipped bytes and reds on a leg-only deletion.
check_live "git-heal core devuser gate carries the DEFAULT_USER charset refusal (#896 S2)" \
    "$CORE" -qF 'invalid DEFAULT_USER value in $INSTALL_CONF'

# #818 a G2: XDG-only homes. The write legs are native --global, which
# lands in ~/.config/git/config whenever that file exists and
# ~/.gitconfig does not (probed on git 2.56.1 — no ~/.gitconfig is
# created, --unset removes the key from XDG); the read legs used to
# address ~/.gitconfig only, so `on` activated while `off` printed
# "already off" and the hooks kept firing, and status said unknown.
mkdir -p "${WORK:?}/devhome-xdg/.config/git"
git config --file "$WORK/devhome-xdg/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-xdg" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = on ]; then
    pass "core: state on for an XDG-only home (hooksPath lives in ~/.config/git/config, #818 a G2)"
else
    fail "core: XDG-only state on (got $_out)"
fi

# The MED's harm leg: `off` on an XDG-only home actually unsets the
# kit-owned value (it used to print "already off" while the hooks
# kept firing).
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-xdg" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ -z "$(git config --file "$WORK/devhome-xdg/.config/git/config" core.hooksPath 2>/dev/null)" ] &&
    printf '%s' "$_out" | grep -qF 'core.hooksPath unset'; then
    pass "core: off unsets the kit-owned hooksPath in an XDG-only home (#818 a G2)"
else
    fail "core: XDG off leg (rc=$_hr_rc out=$_out value=$(git config --file "$WORK/devhome-xdg/.config/git/config" core.hooksPath 2>/dev/null))"
fi
# The CI-lane twin (the followup this leg forced): the unset targets
# the CARRIER file explicitly — native --global --unset is
# git-version-dependent (older gits operate on ~/.gitconfig only and
# the CI unit lane reddened exactly there over an XDG-carried value).
# The behavioral XDG leg above executes the -f path; this source pin
# guards its shape (the helper since #818 c G1).
check_live "core: off unsets per carrier file, never git-version-dependent --global (#818 a G2)" \
    "$CORE" -qF 'config -f "$_ghouk_f" --unset core.hooksPath'

# #1264: the standing-FIFO refusal across the read legs, behavioral —
# the merged reader refuses a non-regular carrier rc 3 BEFORE anything
# opens it (a standing FIFO blocked the root run on the git open), the
# state word degrades to the same unknown, and off refuses with nothing
# changed. Harness: the GH_DEV_HOME seam at a scratch home whose
# ~/.gitconfig is a FIFO (mode 700); GH_SUDO set-and-empty keeps every
# leg in place. #1313 a B3: there is no in-suite timeout — a hang blocks
# a LOCAL run until killed; CI's timeout-minutes is the only red backstop.
mkdir -p "${WORK:?}/devhome-fifo"
mkfifo "${WORK:?}/devhome-fifo/.gitconfig"
_ghf_rc=0
_ghf_out="$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-fifo" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; _ghc_dev_hooks_path dgh-fifo-dev' \
    _ "$CORE" 2>&1)" || _ghf_rc=$?
if [ "$_ghf_rc" -eq 3 ]; then
    pass "core: the merged reader refuses a standing FIFO carrier rc 3 (#1264)"
else
    fail "core: FIFO reader leg (rc=$_ghf_rc out=$_ghf_out) (#1264)"
fi
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-fifo" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = unknown ]; then
    pass "core: state unknown over a standing FIFO carrier (#1264)"
else
    fail "core: FIFO state leg (got $_out) (#1264)"
fi
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-fifo" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { :; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'is not a regular file — refusing to unset'; then
    pass "core: off refuses a standing FIFO carrier loud, nothing changed (#1264)"
else
    fail "core: off FIFO refusal leg (rc=$_hr_rc out=$_out) (#1264)"
fi
rm -rf "${WORK:?}/devhome-fifo"
# #1264: the mixed combo — FIFO primary + REGULAR XDG carrier passes the
# old OR-shaped gates; the both-regular refusal must fire before the
# XDG read, and off must not unset the XDG carrier over it.
mkdir -p "${WORK:?}/devhome-mfifo/.config/git"
mkfifo "${WORK:?}/devhome-mfifo/.gitconfig"
printf '[core]\n\thooksPath = %s\n' "$WORK/lib/git-heal/hooks" \
    >"${WORK:?}/devhome-mfifo/.config/git/config"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-mfifo" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { :; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'is not a regular file — refusing to unset' &&
    [ "$(git config --file "${WORK:?}/devhome-mfifo/.config/git/config" core.hooksPath 2>/dev/null)" = "$WORK/lib/git-heal/hooks" ]; then
    pass "core: the mixed combo (FIFO primary + regular XDG) refuses — the XDG carrier untouched (#1264)"
else
    fail "core: mixed-combo refusal leg (rc=$_hr_rc out=$_out) (#1264)"
fi
rm -rf "${WORK:?}/devhome-mfifo"
# #1264 source pins: the reader's refusal rc, the off/on refusal rows
# and the sweep's counted-failed arm anchor the behavioral legs above.
check_live "core: the reader refuses a non-regular carrier rc 3 (#1264)" \
    "$CORE" -qF 'if [ -e "$1" ] && [ ! -f "$1" ]; then'
check_live "core: the merged reader carries the both-regular gate (#1264)" \
    "$CORE" -qF '{ [ -e "$_ghc_dh/.gitconfig" ] && [ ! -f "$_ghc_dh/.gitconfig" ]; } ||'
check_live "core: the on-leg names the non-regular refusal (#1264)" \
    "$CORE" -qF 'is not a regular file — refusing to touch it'
check_live "core: the off-leg names the non-regular refusal (#1264)" \
    "$CORE" -qF 'is not a regular file — refusing to unset'
# #818 b G1: the consent discipline holds for MASKED carriers — a
# foreign value in the XDG file under a kit-owned ~/.gitconfig (the
# merged reader says kit) must survive `off` untouched. The first
# wave's loop unset ANY carrier and destroyed it (probed in the
# round-b scratch: xdg value gone after off).
mkdir -p "${WORK:?}/devhome-b/.config/git"
printf '[core]\n\thooksPath = %s\n' "$WORK/lib/git-heal/hooks" >"$WORK/devhome-b/.gitconfig"
git config --file "$WORK/devhome-b/.config/git/config" core.hooksPath /leftover-foreign-b
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-b" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ -z "$(git config --file "$WORK/devhome-b/.gitconfig" core.hooksPath 2>/dev/null)" ] &&
    [ "$(git config --file "$WORK/devhome-b/.config/git/config" core.hooksPath 2>/dev/null)" = /leftover-foreign-b ]; then
    pass "core: off leaves a masked foreign XDG value untouched, unsets only kit carriers (#818 b G1)"
else
    fail "core: masked-foreign leg (rc=$_hr_rc gitconfig=$(git config --file "$WORK/devhome-b/.gitconfig" core.hooksPath 2>/dev/null) xdg=$(git config --file "$WORK/devhome-b/.config/git/config" core.hooksPath 2>/dev/null)) (#818 b G1)"
fi
rm -rf "${WORK:?}/devhome-b"

# #818 c G1: the mask's other side — a KIT-OWNED XDG copy under a
# foreign primary (the shape the on-leg itself creates when
# ~/.gitconfig is absent, later masked): every branch sweeps the
# carriers, the kit copy is unset and NAMED, the foreign mask stays
# untouched. Pre-c: the copy survived and the hooks resurrected when
# the user cleared the mask (probed in the round-c scratch).
mkdir -p "${WORK:?}/devhome-c/.config/git"
printf '[core]\n\thooksPath = /foreign-mask-c\n' >"$WORK/devhome-c/.gitconfig"
git config --file "$WORK/devhome-c/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-c" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ "$(git config --file "$WORK/devhome-c/.gitconfig" core.hooksPath 2>/dev/null)" = /foreign-mask-c ] &&
    [ -z "$(git config --file "$WORK/devhome-c/.config/git/config" core.hooksPath 2>/dev/null)" ] &&
    printf '%s' "$_out" | grep -qF "masked kit-owned copy unset from: $WORK/devhome-c/.config/git/config" &&
    printf '%s' "$_out" | grep -qF '/foreign-mask-c) — left untouched'; then
    pass "core: off unsets the masked kit-owned XDG copy and names it, the foreign mask stays (#818 c G1)"
else
    fail "core: masked-kit leg (rc=$_hr_rc mask=$(git config --file "$WORK/devhome-c/.gitconfig" core.hooksPath 2>/dev/null) kit=$(git config --file "$WORK/devhome-c/.config/git/config" core.hooksPath 2>/dev/null) out=$_out) (#818 c G1)"
fi
rm -rf "${WORK:?}/devhome-c"

# #818 d T2: the fail-loud arm's executing leg — a MULTI-VALUED kit
# carrier in a masked branch (the read's last value is the kit path →
# the gate passes; `git config --unset` refuses a multi-valued key,
# rc 5) → the helper returns 1 → the arm fires: its message + exit 1
# (pre-d nothing executed this path; a dropped capture or exit would
# report off-success over the surviving copy). Deterministic on every
# git (multi-value semantics stable), root-independent.
mkdir -p "${WORK:?}/devhome-d/.config/git"
printf '[core]\n\thooksPath = /foreign-mask-d\n' >"$WORK/devhome-d/.gitconfig"
git config --file "$WORK/devhome-d/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
# The failing-unset injection: a non-writable CARRIER DIRECTORY (#857 a —
# the former fixture built the failure from a DUPLICATED kit add, whose
# --unset git refused rc 5; that multi shape now refuses at the parent
# pre-scan before the sweep). git config rewrites via lockfile+rename in
# the file's directory, so the unset fails there while every READ still
# succeeds — same #818 d T2 intent: a failing masked unset fails the off
# loud, copy intact.
chmod 555 "$WORK/devhome-d/.config/git"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-d" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
chmod 755 "$WORK/devhome-d/.config/git"
if [ "$_hr_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -qF 'could not unset a masked kit-owned core.hooksPath' &&
    [ "$(git config --file "$WORK/devhome-d/.config/git/config" core.hooksPath 2>/dev/null)" = "$WORK/lib/git-heal/hooks" ]; then
    pass "core: a failing masked unset fails the off loud (rc 1, arm message, copy intact) (#818 d T2)"
else
    fail "core: masked-failure leg (rc=$_hr_rc kit=$(git config --file "$WORK/devhome-d/.config/git/config" core.hooksPath 2>/dev/null) out=$_out) (#818 d T2)"
fi
rm -rf "${WORK:?}/devhome-d"

# #818 d G3: the branch-2 sweep — the hooks-disable EMPTY mask over a
# kit-owned XDG copy (the fix's own first-class motivation): off says
# "already off" AND unsets the masked copy, rc 0.
mkdir -p "${WORK:?}/devhome-e/.config/git"
printf '[core]\n\thooksPath =\n' >"$WORK/devhome-e/.gitconfig"
git config --file "$WORK/devhome-e/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-e" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ -z "$(git config --file "$WORK/devhome-e/.config/git/config" core.hooksPath 2>/dev/null)" ] &&
    printf '%s' "$_out" | grep -qF 'already off' &&
    printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from'; then
    pass "core: the empty-mask sweep unsets the kit copy and says already-off (#818 d G3)"
else
    fail "core: empty-mask leg (rc=$_hr_rc kit=$(git config --file "$WORK/devhome-e/.config/git/config" core.hooksPath 2>/dev/null) out=$_out) (#818 d G3)"
fi
rm -rf "${WORK:?}/devhome-e"

# #818 d G1: branch 1 discards the helper's echo — the carrier PATHS
# must not appear in a successful off's output (the pre-d uncaptured
# call leaked them as a bare unlabeled stdout line).
mkdir -p "${WORK:?}/devhome-f"
printf '[core]\n\thooksPath = %s\n' "$WORK/lib/git-heal/hooks" >"$WORK/devhome-f/.gitconfig"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-f" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'core.hooksPath unset' &&
    ! printf '%s' "$_out" | grep -qF "$WORK/devhome-f/.gitconfig"; then
    pass "core: a successful off leaks no bare carrier-path line (#818 d G1)"
else
    fail "core: branch-1 echo leak leg (rc=$_hr_rc out=$_out) (#818 d G1)"
fi
rm -rf "${WORK:?}/devhome-f"

# #835 W1: MULTI-VALUED carriers. A carrier defining core.hooksPath more
# than once has no single current value (the plain get answers with only
# the LAST line, probed git 2.56.1; the read helpers go through --get-all
# and count). Pre-W1 every reader ranked the carrier on that last value:
# state said on/foreign, off's sweep skipped the carrier silently and the
# kit-owned duplicate survived the off. The rc-2 attribution degrades loud
# instead: state unknown, on/off refuse, the sweep counts the carrier
# failed and the caller names it.
mkdir -p "${WORK:?}/devhome-g"
printf '[core]\n\thooksPath = %s\n\thooksPath = /foreign-last-g\n' \
    "$WORK/lib/git-heal/hooks" >"$WORK/devhome-g/.gitconfig"
_out=$(GH_DEV_HOME="$WORK/devhome-g" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = unknown ]; then
    pass "core: state unknown over a multi-valued carrier (#835 W1)"
else
    fail "core: multi-carrier state (got $_out) (#835 W1)"
fi
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-g" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'defined more than once' &&
    [ "$(git config --file "$WORK/devhome-g/.gitconfig" --get-all core.hooksPath | wc -l)" = 2 ]; then
    pass "core: off refuses a multi-valued carrier loud, values intact (#835 W1)"
else
    fail "core: off multi leg (rc=$_hr_rc out=$_out) (#835 W1)"
fi
rm -rf "${WORK:?}/devhome-g"
# the sweep-level twin: the merged read stays single-valued (the clean
# primary defines the key) while the XDG carrier is multi — off must name
# the skipped carrier, and the clean kit carrier is still unset (kit bytes)
mkdir -p "${WORK:?}/devhome-g2/.config/git"
printf '[core]\n\thooksPath = %s\n' "$WORK/lib/git-heal/hooks" >"$WORK/devhome-g2/.gitconfig"
printf '[core]\n\thooksPath = /a-g2\n\thooksPath = %s\n' \
    "$WORK/lib/git-heal/hooks" >"$WORK/devhome-g2/.config/git/config"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-g2" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'defined more than once' &&
    printf '%s' "$_out" | grep -qF 'refusing to unset (nothing changed)' &&
    printf '%s' "$_out" | grep -qF "$WORK/devhome-g2/.config/git/config" &&
    printf '%s' "$_out" | grep -qF "defined more than once in:$WORK/devhome-g2/.config/git/config —" &&
    [ "$(git config --file "$WORK/devhome-g2/.gitconfig" core.hooksPath 2>/dev/null)" = "$WORK/lib/git-heal/hooks" ] &&
    [ "$(git config --file "$WORK/devhome-g2/.config/git/config" --get-all core.hooksPath | wc -l)" = 2 ]; then
    pass "core: off refuses the sweep-level multi carrier BEFORE anything is unset (#857 a F3, the #1263 scrubbed-list row shape)"
else
    fail "core: off sweep-multi leg (rc=$_hr_rc out=$_out) (#857 a F3, #1263)"
fi
rm -rf "${WORK:?}/devhome-g2"
# F1 discriminator: off under set -u on the already-off branch (branch 2)
# must exit 0 with NO unbound-variable abort — the first cut read the
# helper's subshell-dead global in the parent and died right after the
# success line (bin/opk runs set -u; the opk entry is the production
# shape, the dash here is the same shell family).
mkdir -p "${WORK:?}/devhome-h"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-h" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -uc '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'already off' &&
    ! printf '%s' "$_out" | grep -qi 'parameter not set\|unbound variable'; then
    pass "core: off under set -u completes every arm, no unbound-variable abort (#857 a F1)"
else
    fail "core: off set -u leg (rc=$_hr_rc out=$_out) (#857 a F1)"
fi
rm -rf "${WORK:?}/devhome-h"
# on refuses BEFORE anything is touched: no sudoers render, no write
mkdir -p "${WORK:?}/devhome-g3"
printf '[core]\n\thooksPath = /a-g3\n\thooksPath = /b-g3\n' >"$WORK/devhome-g3/.gitconfig"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-g3" GH_SUDO="" \
    GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
    GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_on' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'defined more than once' &&
    [ "$(git config --file "$WORK/devhome-g3/.gitconfig" --get-all core.hooksPath | wc -l)" = 2 ]; then
    pass "core: on refuses a multi-valued carrier before any write (#835 W1)"
else
    fail "core: on multi leg (rc=$_hr_rc out=$_out) (#835 W1)"
fi
rm -rf "${WORK:?}/devhome-g3"

# --- issue #1263: the getent-home display twins ---------------------------------
# The on/off refusal rows, the off multi-refusal list and the masked-copy
# list derive from the un-gated getent home (hand-editable root-owned
# passwd db): every render rides the #1070/#921 scrubbed copy, the raw
# home stays every operand. Arm pins hold the twins (site-unique
# assignments) and the row fragments (the #1066 a A11 shape — the drives
# below are the row-only-revert catchers).
check_live "git-heal arms the on-refusal rows with a home display copy (#1263)" \
    "$CORE" -qF '_ghc_on_home_disp="$(printf'
check_live "git-heal arms the off-refusal rows with a home display copy (#1263)" \
    "$CORE" -qF '_ghc_off_home_disp="$(printf'
check_live "git-heal arms the multi list with a display copy (#1263)" \
    "$CORE" -qF '_ghc_off_multi_disp="$_ghc_off_multi_disp $_ghc_off_f_disp"'
check_live "git-heal arms the masked list with a display copy (#1263)" \
    "$CORE" -qF '_ghouk_unsets_disp="$_ghouk_unsets_disp $_ghouk_f_disp"'
check_live "git-heal arms the masked list with a per-iteration carrier twin (#1263, the uninstall _un_gh_f_disp mirror — the named twin is the strict assignment-shape sweep's site, #1309 a D3)" \
    "$CORE" -qF '_ghouk_f_disp="$(printf'
check_live "git-heal on-refusal primary row renders the home twin (#1263)" \
    "$CORE" -qF 'git config -f $_ghc_on_home_disp/.gitconfig --get-all core.hooksPath'
check_live "git-heal on-refusal XDG row renders the home twin (#1263)" \
    "$CORE" -qF 'and the same for $_ghc_on_home_disp/.config/git/config'
check_live "git-heal off-refusal primary row renders the home twin (#1263)" \
    "$CORE" -qF 'git config -f $_ghc_off_home_disp/.gitconfig --get-all core.hooksPath'
check_live "git-heal off-refusal XDG row renders the home twin (#1263)" \
    "$CORE" -qF 'and the same for $_ghc_off_home_disp/.config/git/config'
check_live "git-heal multi refusal row renders the list twin — wrap-aware legs, the dq-splice wrap (the #1263 row; the conventions pin rule: match the wrap, not the contiguous phrase)" \
    "$CORE" -qF 'defined more than once in:""'
check_live "git-heal multi refusal row renders the list twin, continuation leg (#1263)" \
    "$CORE" -qF '${_ghc_off_multi_disp# } — refusing to unset'
check_live "git-heal masked row renders the list twin (#1263)" \
    "$CORE" -qF 'masked kit-owned copy unset from: $_ghc_off_masked_disp'
# ESC home drives (#1263): a control-byte home renders scrubbed on every
# row that names it — the raw passwd-db bytes never re-materialize at
# the terminal (the #842 transcript-forgery family; the uninstall
# g1070u/g1070m drives are the row models).
# Drive 1 — on's multi refusal over an ESC home: both inspect rows ride
# the scrubbed carrier (the devhome-g3 shape with the detail rows live).
mkdir -p "${WORK:?}/devhome-k/ho$(printf '\033')st"
printf '[core]\n\thooksPath = /a-k\n\thooksPath = /b-k\n' \
    >"${WORK:?}/devhome-k/ho$(printf '\033')st/.gitconfig"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="${WORK:?}/devhome-k/ho$(printf '\033')st" GH_SUDO="" \
GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_on' \
    _ "$CORE" 2>&1) || _hr_rc=$?
_k1263="${WORK:?}/devhome-k/ho?st"
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'defined more than once — refusing to touch it' &&
    printf '%s' "$_out" | grep -qF "git config -f $_k1263/.gitconfig --get-all core.hooksPath" &&
    printf '%s' "$_out" | grep -qF "and the same for $_k1263/.config/git/config" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "core: on's multi refusal renders the scrubbed carrier over an ESC home (#1263)"
else
    fail "core: on ESC drive broken (rc=$_hr_rc out=$_out) (#1263)"
fi
rm -rf "${WORK:?}/devhome-k"
# Drive 2 — off's sweep-level multi refusal (the :950 list row) over an
# ESC home: the pre-scan list rides the scrubbed copy (the devhome-g2
# shape — clean kit primary, multi XDG).
mkdir -p "${WORK:?}/devhome-l/ho$(printf '\033')st/.config/git"
printf '[core]\n\thooksPath = %s\n' "$WORK/lib/git-heal/hooks" \
    >"${WORK:?}/devhome-l/ho$(printf '\033')st/.gitconfig"
printf '[core]\n\thooksPath = /a-l\n\thooksPath = %s\n' \
    "$WORK/lib/git-heal/hooks" >"${WORK:?}/devhome-l/ho$(printf '\033')st/.config/git/config"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="${WORK:?}/devhome-l/ho$(printf '\033')st" GH_SUDO="" \
GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { :; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
_l1263="${WORK:?}/devhome-l/ho?st"
if [ "$_hr_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF "defined more than once in:$_l1263/.config/git/config —" &&
    printf '%s' "$_out" | grep -qF 'refusing to unset (nothing changed)' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "core: off's sweep-level multi refusal renders the scrubbed list over an ESC home (#1263)"
else
    fail "core: off multi ESC drive broken (rc=$_hr_rc out=$_out) (#1263)"
fi
rm -rf "${WORK:?}/devhome-l"
# Drive 3 — the masked-copy detail row over an ESC home: the sweep's
# echoed list rides the scrubbed copy (the devhome-c shape — foreign
# primary, kit-owned XDG copy).
mkdir -p "${WORK:?}/devhome-m/ho$(printf '\033')st/.config/git"
printf '[core]\n\thooksPath = /foreign-mask-m\n' >"${WORK:?}/devhome-m/ho$(printf '\033')st/.gitconfig"
git config --file "${WORK:?}/devhome-m/ho$(printf '\033')st/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
_hr_rc=0
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="${WORK:?}/devhome-m/ho$(printf '\033')st" GH_SUDO="" \
GH_PROJECTS_CONF="$CONF" GH_LOG="$LOG" GH_ALLOW_NONROOT=1 GH_CONF_RELAX=1 \
GH_AGENT_USER="$(id -un)" INSTALL_CONF="$WORK/install.conf" \
    sh -c '. "$1"; ui_info() { :; }; ui_success() { echo "ok: $*"; }; \
        ui_detail() { echo "detail: $*"; }; ui_error() { echo "ERR: $*" >&2; }; _git_heal_off' \
    _ "$CORE" 2>&1) || _hr_rc=$?
_m1263="${WORK:?}/devhome-m/ho?st"
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "masked kit-owned copy unset from: $_m1263/.config/git/config" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "core: the masked-copy row renders the scrubbed list over an ESC home (#1263)"
else
    fail "core: masked ESC drive broken (rc=$_hr_rc out=$_out) (#1263)"
fi
rm -rf "${WORK:?}/devhome-m"

# The #100 consent discipline survives the XDG fix: a foreign value in
# an XDG-only home is foreign (reported, never touched by off).
git config --file "$WORK/devhome-xdg/.config/git/config" core.hooksPath /dev/null
_out=$(GH_DEV_HOME="$WORK/devhome-xdg" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = foreign ]; then
    pass "core: state foreign for a foreign XDG value (consent discipline, #818 a G2)"
else
    fail "core: XDG foreign state (got $_out)"
fi

# Git's merge order under the merged reader: ~/.gitconfig wins per
# key when both files exist — a KIT value in XDG must not mask a
# foreign value in ~/.gitconfig (#818 b T2: the pre-b fixture left
# the foreign /dev/null in the XDG carrier, so every reader variant —
# primary-only, XDG-only, either precedence — answered foreign and
# the pin could not red; the XDG carrier now holds the KIT value: a
# reader with inverted precedence says ON here and reds).
git config --file "$WORK/devhome-xdg/.config/git/config" \
    core.hooksPath "$WORK/lib/git-heal/hooks"
printf '[core]\n\thooksPath = /foreign-from-gitconfig\n' >"$WORK/devhome-xdg/.gitconfig"
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-xdg" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = foreign ]; then
    pass "core: ~/.gitconfig wins per key over the XDG value (git merge order, #818 a G2)"
else
    fail "core: gitconfig-precedence state (got $_out)"
fi
# #818 b G2: an explicitly EMPTY ~/.gitconfig hooksPath (the
# `git config --global core.hooksPath ""` hooks-disable idiom) MASKS
# the XDG value per git's per-key precedence — the reader must not
# fall through to the XDG carrier (pre-b: state said foreign over an
# XDG value git itself never honors; probed in the round-b scratch:
# rc 0 with empty output is the masked shape).
mkdir -p "${WORK:?}/devhome-b2/.config/git"
printf '[core]\n\thooksPath =\n' >"$WORK/devhome-b2/.gitconfig"
git config --file "$WORK/devhome-b2/.config/git/config" core.hooksPath /foreign-xdg-b2
_out=$(GH_LIBDIR="$WORK/lib" GH_DEV_HOME="$WORK/devhome-b2" INSTALL_CONF="$WORK/install.conf" sh -c \
    '. "$1"; ui_error() { echo "ERR: $*" >&2; }; _ghc_state' _ "$CORE" 2>&1)
if [ "$_out" = off ]; then
    pass "core: an explicitly empty gitconfig hooksPath masks the XDG value (state off, #818 b G2)"
else
    fail "core: empty-value masking leg (got $_out) (#818 b G2)"
fi
rm -rf "${WORK:?}/devhome-b2"
rm -f "${WORK:?}/devhome-xdg/.gitconfig"
rm -rf "${WORK:?}/devhome-xdg"

# `on`: pieces + sudoers re-render + dev gitconfig + one-time heal sweep.
mkdir -p "$WORK/lib/sh" "$WORK/lib/templates" "$WORK/etc" "$WORK/sdd" "$WORK/zone/onroot"
cp "$REPO_FILES/sh/sudoers-deploy.sh" "$WORK/lib/sh/"
cp "$REPO_FILES/templates/sudoers.template" "$WORK/lib/templates/"
printf '#!/bin/sh\nexit 0\n' >"$WORK/visudo"
chmod +x "$WORK/visudo"
git -C "$WORK/zone/onroot" init -q -b main
git -C "$WORK/zone/onroot" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
# the sweep is recursive (find -name .git under each conf root — conf
# entries are scan roots; the heal output below asserts the sweep hit)
printf '%s\n' "$WORK/zone/onroot" "# comment tolerated" >"$WORK/on-projects.conf"
rm -f "${WORK:?}/devhome/.gitconfig"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ "$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath)" = "$WORK/lib/git-heal/hooks" ] &&
    grep -q "^$(id -un) ALL=(root) NOPASSWD: /usr/local/lib/opencode-permissions-kit/git-heal/heal-index-head \*\$" \
        "$WORK/etc/sudoers" &&
    grep -qF "gitdir=$WORK/zone/onroot/.git" "$LOG" &&
    printf '%s' "$_out" | grep -qF "operand set re-pinned for $WORK/zone/onroot/.git" &&
    printf '%s' "$_out" | grep -qF 'success: git heal hooks active'; then
    pass "core: on renders sudoers, writes the dev gitconfig, heals the root once"
else
    fail "core: on leg failed (rc=$_hr_rc gc=$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath 2>&1) sudoers=$(grep -c heal-index-head "$WORK/etc/sudoers" 2>/dev/null) log=$(wc -l <"$LOG"))"
fi
# #695: the sweep must SAY it is operand-only — the old wording read as
# "this .git is healed now" while the gitdir bits ride the fs baseline.
if printf '%s' "$_out" | grep -qF 'operand sweep only: the gitdir-level bits (sticky .git,' &&
    printf '%s' "$_out" | grep -qF "by 'sudo opk update' when its semantics change"; then
    pass "core: on separates the operand sweep from the fs-baseline bits (#695)"
else
    fail "core: on must separate operand sweep and fs-baseline bits (#695)"
fi

# #818 a G3: on refuses a foreign core.hooksPath BEFORE anything is
# touched — the old leg overwrote the developer's value (a lefthook/
# pre-commit setup) unrecoverably while off/uninstall/status refuse
# foreign values by design (the #100 consent discipline). The clean
# arm (no value / the kit value) is the on pin above; this is the
# foreign arm: rc 1, the value untouched, NO sudoers re-render.
git config --file "$WORK/devhome/.gitconfig" core.hooksPath /leftover-foreign-hooks
rm -rf "${WORK:?}/etc-g3" "${WORK:?}/sdd-g3"
_hr_rc=0
_out=$(_core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc-g3" \
    SD_SUDOERS_D="$WORK/sdd-g3" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
    HOME="$WORK/devhome" _git_heal_on') || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] &&
    [ "$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath)" = /leftover-foreign-hooks ] &&
    [ ! -f "$WORK/etc-g3/sudoers" ] &&
    printf '%s' "$_out" | grep -qF 'holds a foreign value — leaving it untouched'; then
    pass "core: on refuses a foreign hooksPath before touching anything (#818 a G3)"
else
    fail "core: foreign-refuse leg (rc=$_hr_rc value=$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath) sudoers=$([ -f "$WORK/etc-g3/sudoers" ] && echo rendered || echo none) out=$_out) (#818 a G3)"
fi
# restore the kit-owned value: later on-arms run the clean leg
git config --file "$WORK/devhome/.gitconfig" core.hooksPath "$WORK/lib/git-heal/hooks"

# #818 a G5: the activation version probe. A git stub answers
# --version with 2.30.1 (the kit's tested floor) and delegates
# everything else to the real git: `on` must WARN (soft floor, never
# an abort — the write still lands) naming the dead carrier; a clean
# re-run with the real git (>= 2.31) shows no warn line.
mkdir -p "$WORK/g5bin"
cat >"$WORK/g5bin/git" <<EOF
#!/bin/sh
if [ "\$1" = "--version" ]; then
    echo "git version 2.30.1"
    exit 0
fi
exec $(command -v git) "\$@"
EOF
chmod 755 "$WORK/g5bin/git"
printf '%s\n' "$WORK/zone/onroot" >"$WORK/on-projects.conf"
_hr_rc=0
_out=$( (
    PATH="$WORK/g5bin:$PATH"
    export PATH
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        HOME="$WORK/devhome" _git_heal_on'
) 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'below 2.31 — the post-index-change carrier' &&
    printf '%s' "$_out" | grep -qF 'the other four hooks cover their operations' &&
    [ "$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath)" = "$WORK/lib/git-heal/hooks" ]; then
    pass "core: on warns below git 2.31 (dead carrier named, the four other hooks counted), still activates (#818 a G5)"
else
    fail "core: version-warn leg (rc=$_hr_rc out=$_out) (#818 a G5)"
fi
# The no-warn control (#818 b T3: through a version stub — the real
# git made the leg environment-fragile: on the kit's own tested floor
# 2.30.x the lib warns BY DESIGN and the leg false-reds; the stub
# answers --version deterministically as a modern git).
mkdir -p "$WORK/g5bin2"
cat >"$WORK/g5bin2/git" <<EOF
#!/bin/sh
if [ "\$1" = "--version" ]; then
    echo "git version 2.56.1"
    exit 0
fi
exec $(command -v git) "\$@"
EOF
chmod 755 "$WORK/g5bin2/git"
_hr_rc=0
_out=$( (
    PATH="$WORK/g5bin2:$PATH"
    export PATH
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        HOME="$WORK/devhome" _git_heal_on'
) 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && ! printf '%s' "$_out" | grep -qF 'below 2.31'; then
    pass "core: on shows no version warn on git >= 2.31 (#818 a G5)"
else
    fail "core: version-warn control leg (rc=$_hr_rc out=$_out) (#818 a G5)"
fi
# #710 a B1: the tee sits on the DATA path — a broken python3 (the
# health probe fails) must degrade to the cat passthrough: the sweep
# still heals and the warn names the degrade, never an empty list over
# a dead tee (the #221 a W3 class). heal-index-head needs no python3,
# so the broken stub can only hit the tee path.
mkdir -p "$WORK/badbin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/badbin/python3"
chmod 755 "$WORK/badbin/python3"
printf '%s\n' "$WORK/zone/onroot" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$( (
    PATH="$WORK/badbin:$PATH"
    export PATH
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        HOME="$WORK/devhome" _git_heal_on'
) 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" -ge 1 ] &&
    printf '%s' "$_out" | grep -qF 'operand set re-pinned for' &&
    printf '%s' "$_out" | grep -qF 'live progress unavailable (python3 missing or broken)'; then
    pass "core: broken python3 degrades to passthrough — sweep still heals, warn names it (#710 a B1)"
else
    fail "core: broken-python3 degrade leg (rc=$_hr_rc heals=$(grep -c 'gitdir=' "$LOG" 2>/dev/null) out=$_out) (#710 a B1)"
fi
# #710 b D2: the pre-probe runs ONCE in the main shell — the per-root
# tee forks inherit the cache, so an N-root sweep on broken python3
# warns EXACTLY once (a per-fork probe would print N+1).
git -C "$WORK/zone/onroot2" init -q -b main 2>/dev/null ||
    { mkdir -p "$WORK/zone/onroot2" && git -C "$WORK/zone/onroot2" init -q -b main; }
printf '%s\n%s\n' "$WORK/zone/onroot" "$WORK/zone/onroot2" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$( (
    PATH="$WORK/badbin:$PATH"
    export PATH
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        HOME="$WORK/devhome" _git_heal_on'
) 2>&1) || _hr_rc=$?
_hr_warns=$(printf '%s' "$_out" | grep -cF 'live progress unavailable (python3 missing or broken)' || true)
_hr_heals=$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)
if [ "$_hr_rc" -eq 0 ] && [ "$_hr_warns" -eq 1 ] && [ "$_hr_heals" -ge 2 ]; then
    pass "core: broken-python3 warn fires exactly once across N roots (#710 b D2)"
else
    fail "core: warn-count leg (warns=$_hr_warns heals=$_hr_heals rc=$_hr_rc) (#710 b D2)"
fi
# #710 a C8: the tee's DATA stream stays verbatim and a non-tty stderr
# emits nothing (captured runs must be byte-identical — the sibling
# verbatim-pin shape from test-status.sh). Runs the REAL tee (healthy
# python3): the probe passes, the python path is the one exercised.
printf 'a\nb\0c\n\nd\n' >"$WORK/tee-in.bin"
(. "$CORE" && _ghc_progress_tee "pin-label" <"$WORK/tee-in.bin" >"$WORK/tee-out.bin") \
    2>"$WORK/tee-err.txt"
if cmp -s "$WORK/tee-in.bin" "$WORK/tee-out.bin" && [ ! -s "$WORK/tee-err.txt" ]; then
    pass "core: tee passes data verbatim, non-tty stderr silent (#710 a C8)"
else
    fail "core: tee verbatim/silence leg (in/out differ or stderr nonempty) (#710 a C8)"
fi

# `on` sweep conf gate (#674 a A1): a hand-edited system-path line is
# skipped loudly and steers no root find — with GH_CONF_RELAX unset the
# blocklist is live even in the unit harness (the sweep's mktemp list
# stays empty, `on` still completes its other legs).
printf '%s\n' "/etc" "$WORK/zone/onroot" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'skip (conf): system path is never a project root: /etc' &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ]; then
    pass "core: on skips a system-path conf line loudly, heals nothing under it"
else
    fail "core: on conf gate (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2))"
fi

# The sweep's agent-home arm (rc 2, #674 b D4): the running user's own
# home as a conf line is skipped with its own reason — the core reads
# the agent from install.conf (OPENCODE_USER=$(id -un)), so getent's
# home for that user is the refused spelling.
_ahome=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)
if [ -n "$_ahome" ]; then
    printf '%s\n' "$_ahome" >"$WORK/on-projects.conf"
    : >"$LOG"
    _hr_rc=0
    _out=$(
        _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
            SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
            GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
    ) || _hr_rc=$?
    if [ "$_hr_rc" -eq 0 ] &&
        printf '%s' "$_out" | grep -qF "skip (conf): agent home is never a project root: $_ahome" &&
        [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ]; then
        pass "core: on skips the agent-home conf line with its own reason"
    else
        fail "core: on agent-home gate (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2))"
    fi
else
    # Loud skip row (#818 a T4/T3 duty): without it the pin vanishes
    # silently on hosts where getent cannot resolve a home (absent
    # binary included — the empty capture names no cause).
    echo "skip: on agent-home arm did not run — getent could not resolve a home for $(id -un) here"
fi

# The sweep's developer whole-home arm (rc 4, #1214 — the #1213 reader
# twins' arm): a conf line on the core's GH_DEV_HOME seam (the scratch
# dev home, never a real /home spelling) is skipped with its own
# reason and steers no root find. The alias twin rides the resolved
# leg (realpath collapses the link).
printf '%s\n' "$WORK/devhome" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "skip (conf): developer whole home is never a project root: $WORK/devhome" &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ]; then
    pass "core: on skips the developer whole-home conf line with its own reason (#1214)"
else
    fail "core: on whole-home gate (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2)) (#1214)"
fi
ln -s "$WORK/devhome" "$WORK/devhome-alias"
printf '%s\n' "$WORK/devhome-alias" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF "skip (conf): developer whole home is never a project root: $WORK/devhome-alias" &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ]; then
    pass "core: on skips an aliased whole-home line through the resolved twin (#1214)"
else
    fail "core: on whole-home alias gate (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2)) (#1214)"
fi
# Shape-gate direction (#1214, gate level): a shape-invalid
# DEFAULT_USER empties the getent leg — the row is refused by the
# SYSTEM-PATH arm (the scratch zone lives under /tmp), never
# mislabeled as a whole home; the arm stays inert on a damaged conf
# instead of refusing every line.
printf 'DEFAULT_USER=-n\nOPENCODE_USER=%s\n' "$(id -un)" >"$WORK/on-flag.conf"
_hr_rc=0
_out=$(INSTALL_CONF="$WORK/on-flag.conf" GH_DEV_HOME="$WORK/devhome" GH_CONF_RELAX= sh -c '
    . "$1"
    _ghc_root_ok "$2"
    echo "rc=$?"
' _ "$CORE" "$WORK/devhome" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'rc=3' &&
    ! printf '%s' "$_out" | grep -qF 'rc=4'; then
    pass "core: the whole-home arm stays inert on a shape-invalid DEFAULT_USER (rc 3, not 4) (#1214)"
else
    fail "core: whole-home shape-gate (rc=$_hr_rc out=$_out) (#1214)"
fi

# The core's `/` -> rc-3 mapping (#674 c E2): the skip line names the
# system-path reason, never the generic form message.
printf '%s\n' "/" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'skip (conf): system path is never a project root: /' &&
    ! printf '%s' "$_out" | grep -qF 'not an absolute root, or malformed' &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ]; then
    pass "core: on maps the bare / line to the system-path reason (rc 3)"
else
    fail "core: on slash mapping (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2))"
fi
# #665: a glob-bearing conf line maps to the FORM why (rc 1) in the
# on-scan's conf loop — the form gate catches it before the
# relax-gated blocklist (GH_CONF_RELAX stays off here: without the
# glob arm the /tmp-scratch root would fall through to the
# system-path skip line, a DIFFERENT reason — the leg discriminates
# through the why-text, not through the skip volume).
printf '%s\n' "$WORK/r1*glob" >"$WORK/on-projects.conf"
: >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'SD_SUDO="" SD_VISUDO="$WORK/visudo" SD_CONF_DIR="$WORK/etc" \
        SD_SUDOERS_D="$WORK/sdd" GH_PROJECTS_CONF="$WORK/on-projects.conf" \
        GH_CONF_RELAX= HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'or malformed (dot, empty segment, whitespace, or glob): '"$WORK/r1*glob" &&
    ! printf '%s' "$_out" | grep -qF 'system path is never a project root'; then
    pass "core: on maps a glob conf line to the form-arm why (#665)"
else
    fail "core: on glob conf line (rc=$_hr_rc out=$(printf '%s' "$_out" | grep 'skip (conf)' | head -2)) (#665)"
fi
printf '%s\n' "$WORK/zone/onroot" "# comment tolerated" >"$WORK/on-projects.conf"

# --- 7a. #777: the sweeps see POINTER-FILE checkouts ------------------------------
# The #704 O4 layout seals every kit-managed checkout as `gitdir:
# <storage>/<name>.git` -- a FILE the sweeps' old `find -type d`
# never matched, so `on` healed nothing and `status` showed no lockout
# on a pointer-shaped host (the live incident: root-owned indexes
# under /var/www/gitdirs, both sweeps green over them). Fixture: an
# adopted-shape main checkout, a linked worktree whose pointer targets
# <gitdir>/worktrees/<id>, a relative (submodule-form) pointer, a
# garbage pointer file and a malformed absolute target.
mkdir -p "$WORK/zone/ptzone" "$WORK/ptstor"
git -C "$WORK/zone/ptzone" init -q -b main pmain
git -C "$WORK/zone/ptzone/pmain" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
mv "$WORK/zone/ptzone/pmain/.git" "$WORK/ptstor/main.git"
printf 'gitdir: %s\n' "$WORK/ptstor/main.git" >"$WORK/zone/ptzone/pmain/.git"
git --git-dir="$WORK/ptstor/main.git" worktree add -q "$WORK/zone/ptzone/pwt" -b ptwb 2>/dev/null
mkdir -p "$WORK/zone/ptzone/psub" "$WORK/zone/ptzone/pjunk" "$WORK/zone/ptzone/pmal"
printf 'gitdir: ../.git/modules/sub\n' >"$WORK/zone/ptzone/psub/.git"
printf 'not a pointer\n' >"$WORK/zone/ptzone/pjunk/.git"
printf 'gitdir: /tmp/has space/x.git\n' >"$WORK/zone/ptzone/pmal/.git"
# Review-a hardening fixtures: a planted pointer nominating a
# gitdir-shaped dir OUTSIDE the storage (C1 — a bare repo, HEAD+
# objects present, would pass every heal gate), a control-byte target
# (C3) and a trailing-slash alias of the legit target (C4).
mkdir -p "$WORK/zone/ptzone/patk" "$WORK/zone/ptzone/pctl" "$WORK/zone/ptzone/pslash"
git -C "$WORK/zone/ptzone" init -q --bare ptmirror.git
printf 'gitdir: %s\n' "$WORK/zone/ptzone/ptmirror.git" >"$WORK/zone/ptzone/patk/.git"
printf 'gitdir: /tmp/ctl-%sx.git\n' "$(printf '\033')" >"$WORK/zone/ptzone/pctl/.git"
printf 'gitdir: %s/\n' "$WORK/ptstor/main.git" >"$WORK/zone/ptzone/pslash/.git"
# #1101 fixtures: the dot-spelled target (value-class x/., own gitdir
# so its heal rows discriminate acceptance) and the bare root-dot
# (the family-split boundary: 2 bytes, never stripped).
mkdir -p "$WORK/zone/ptzone/pdotroot"
git -C "$WORK/zone/ptzone" init -q -b main pdot
git -C "$WORK/zone/ptzone/pdot" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
mv "$WORK/zone/ptzone/pdot/.git" "$WORK/ptstor/dot.git"
printf 'gitdir: %s/.\n' "$WORK/ptstor/dot.git" >"$WORK/zone/ptzone/pdot/.git"
printf 'gitdir: /.\n' >"$WORK/zone/ptzone/pdotroot/.git"
printf '%s\n' "$WORK/zone/ptzone" >"$WORK/pt-projects.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\n' "$(id -un)" "$(id -un)" >"$WORK/install.conf"

# `on` heals the pointer checkout THROUGH its resolved storage gitdir
# (GH_STORAGE must be exported: heal-index-head's allowlist honors the
# storage root, and the unit scratch sits outside every conf root).
rm -f "$LOG" && : >"$LOG"
_hr_rc=0
_out=$(
    _core_run 'export GH_STORAGE="$WORK/ptstor"; SD_SUDO="" SD_VISUDO="$WORK/visudo" \
        SD_CONF_DIR="$WORK/etc" SD_SUDOERS_D="$WORK/sdd" \
        GH_PROJECTS_CONF="$WORK/pt-projects.conf" HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    grep -qF "gitdir=$WORK/ptstor/main.git" "$LOG" &&
    grep -qF 'healed index' "$LOG" &&
    printf '%s' "$_out" | grep -qF "operand set re-pinned for $WORK/ptstor/main.git"; then
    pass "core: on heals a pointer-file checkout through its resolved gitdir (#777)"
else
    fail "core: on pointer arm (rc=$_hr_rc log=$(cat "$LOG") out=$(printf '%s' "$_out" | grep -E 'pointer|re-pinned' | head -3)) (#777)"
fi

# Dedup: the worktree pointer and the main pointer name the SAME common
# gitdir -- exactly one re-pin detail, exactly the common gitdir's own
# operand audits (index + HEAD once each; the registration dir is
# non-sticky by design and never a candidate). The count is
# operand-row-scoped since #840: the ref-dir leg adds its own audit
# rows for the same gitdir (the wiring arm right below).
_repin_n=$(printf '%s' "$_out" | grep -cF "operand set re-pinned for $WORK/ptstor/main.git" || true)
_log_n=$(grep -cF -e "gitdir=$WORK/ptstor/main.git healed index" \
    -e "gitdir=$WORK/ptstor/main.git healed HEAD" "$LOG" || true)
if [ "$_repin_n" = 1 ] && [ "$_log_n" = 2 ] &&
    ! printf '%s' "$_out" | grep -qF "operand heal skipped for $WORK/ptstor/main.git/worktrees"; then
    pass "core: on dedups main and worktree pointers onto one common gitdir (#777)"
else
    fail "core: on pointer dedup (repin=$_repin_n audits=$_log_n — 1/2 expected) (#777)"
fi

# #840 wiring: the on-sweep's heal rides the ref-dir leg too — the
# storage gitdir's refs/heads (freshly moved in, no baseline behind
# it) is armed through the pointer checkout. Tool-gated like every
# ACL arm.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    if grep -qF "gitdir=$WORK/ptstor/main.git armed refdir refs/heads" "$LOG" &&
        getfacl -d --omit-header -p "$WORK/ptstor/main.git/refs/heads" 2>/dev/null |
        grep -q "group:$(id -gn):rwx"; then
        pass "core: the on-sweep heal arms the storage gitdir's ref dirs (#840, #777)"
    else
        fail "core: on-sweep refdir arming (log=$(grep refdir "$LOG" | tr '\n' ' ')) (#840)"
    fi
else
    echo "skip: acl tools unavailable — the #840 on-sweep refdir arm did not run"
fi

# The relative (submodule-form) pointer is skipped LOUDLY and never
# healed: .git/modules is developer-pinned by the fs baseline (#655
# b Q4), healing into it would fight the baseline.
if printf '%s' "$_out" | grep -qF 'skip (pointer): relative target (submodule form' &&
    printf '%s' "$_out" | grep -qF "never healed): $WORK/zone/ptzone/psub/.git" &&
    ! grep -qF 'modules/sub' "$LOG"; then
    pass "core: on skips the relative (submodule) pointer loudly, heals nothing (#777)"
else
    fail "core: on submodule-pointer arm (out=$(printf '%s' "$_out" | grep 'skip (pointer)' | head -2)) (#777)"
fi

# Garbage (no gitdir: line) and malformed absolute targets are skipped
# with their own notes.
if printf '%s' "$_out" | grep -qF "skip (pointer): no gitdir: line: $WORK/zone/ptzone/pjunk/.git" &&
    printf '%s' "$_out" | grep -qF 'skip (pointer): malformed target (dot, empty segment,' &&
    printf '%s' "$_out" | grep -qF "whitespace, or glob): $WORK/zone/ptzone/pmal/.git"; then
    pass "core: on skips garbage and malformed pointer targets with named reasons (#777)"
else
    fail "core: on pointer-refusal arms (out=$(printf '%s' "$_out" | grep 'skip (pointer)' | head -3)) (#777)"
fi

# Review-a C1 (MED): the nomination gate. A planted pointer naming a
# gitdir-shaped directory OUTSIDE the storage (this bare repo carries
# HEAD+objects and sits under the conf root — heal-index-head's
# allowlist and shape gates pass it by construction) must be refused
# loudly and heal NOTHING: without the gate the sweep's nomination
# universe widens to any such directory, which the pre-#777 -type d
# walk could never reach.
if printf '%s' "$_out" | grep -qF 'skip (pointer): target outside the storage root and not a .git dir' &&
    printf '%s' "$_out" | grep -qF 'planted, or a classic submodule worktree' &&
    printf '%s' "$_out" | grep -qF "the hooks heal it): $WORK/zone/ptzone/patk/.git" &&
    ! grep -qF "gitdir=$WORK/zone/ptzone/ptmirror.git" "$LOG"; then
    pass "core: on refuses a pointer nominating an out-of-storage gitdir, the row names the submodule-worktree case (C1 gate, review a; #1171 T2)"
else
    fail "core: on nomination gate (out=$(printf '%s' "$_out" | grep 'outside the storage' | head -2) log=$(grep -c 'gitdir=' "$LOG" || true) healed) (review a C1)"
fi

# #1101: the pointer-target reader carries the family's dot arm -- the
# value-class x/. spelling strips onto its root and heals through the
# sweep (own gitdir, own repin row; pre-fix it refused as malformed),
# while the bare root-dot /. stays unstripped and keeps refusing at
# the form arms (the family split).
if grep -qF "gitdir=$WORK/ptstor/dot.git healed index" "$LOG" &&
    grep -qF "gitdir=$WORK/ptstor/dot.git healed HEAD" "$LOG" &&
    printf '%s' "$_out" | grep -qF "operand set re-pinned for $WORK/ptstor/dot.git" &&
    ! printf '%s' "$_out" | grep -qF 'pdot/.git' &&
    printf '%s' "$_out" | grep -qF 'skip (pointer): malformed target (dot, empty segment,' &&
    printf '%s' "$_out" | grep -qF "whitespace, or glob): $WORK/zone/ptzone/pdotroot/.git"; then
    pass "core: on strips a value-class x/. pointer target onto its root, refuses the bare root-dot (#1101)"
else
    fail "core: on x/. arm (out=$(printf '%s' "$_out" | grep -F pdot | head -1)) (#1101)"
fi

# Review-b B1 (HIGH): the DEFAULT host — no storage configured at all
# (no GITDIR_STORAGE in install.conf, no GH_STORAGE export). The
# storage arm must be DISABLED: an unvalidated empty pattern would
# degenerate to `/*` and accept every absolute target — the mirror
# AND the legit-looking ptstor pointer would heal. Everything
# pointer-shaped is refused (the .git-named class still passes, none
# lives in this fixture); the sweep stays green and heals nothing.
# The eval UNSETS GH_STORAGE (review c C1, rationale corrected per
# round d D1): the subshell would inherit an ambient export from the
# invoking shell — an empty assignment ALSO masks that export for
# the children (verified in bash and dash), and the resolver's
# ${GH_STORAGE:-…} treats empty and unset alike, so either spelling
# resolves the no-storage class HERE. The unset is the explicit-
# absence spelling: the pin's no-storage class rests on the fixture
# install.conf carrying no GITDIR_STORAGE line, and the unset states
# that independence from the invoking environment directly (a future
# ${GH_STORAGE+x}-style check would distinguish it from empty).
: >"$LOG"
_hr_rc=0
_b1_out=$(
    _core_run 'unset GH_STORAGE; SD_SUDO="" SD_VISUDO="$WORK/visudo" \
        SD_CONF_DIR="$WORK/etc" SD_SUDOERS_D="$WORK/sdd" \
        GH_PROJECTS_CONF="$WORK/pt-projects.conf" HOME="$WORK/devhome" _git_heal_on'
) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ "$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)" = 0 ] &&
    printf '%s' "$_b1_out" | grep -qF 'skip (pointer): target outside the storage root and not a .git dir' &&
    printf '%s' "$_b1_out" | grep -qF 'success: git heal hooks active'; then
    pass "core: on with NO storage configured refuses every pointer target (B1, review b)"
else
    fail "core: on empty-storage arm (rc=$_hr_rc healed=$(grep -c 'gitdir=' "$LOG" 2>/dev/null || true)) (review b B1)"
fi

# Review-b B2: a hand-edited storage value (system path) never steers
# the resolver — the reader-side validation disables the storage arm
# and the target gets the loud foreign refusal instead of rows/heals.
# Resolver-direct, NO relax (the production posture of the reader
# mirror).
mkdir -p "$WORK/zone/ptzone/pb2"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nGITDIR_STORAGE=/etc/gitdirs\n' "$(id -un)" "$(id -un)" \
    >"$WORK/install-b2.conf"
printf 'gitdir: /etc/gitdirs/evil.git\n' >"$WORK/zone/ptzone/pb2/.git"
_hr_rc=0
_b2_out=$(sh -c '
    ui_detail() { echo "detail: $*"; }
    . "$1"
    INSTALL_CONF="$2"
    if _ghc_pt_target "$3"; then echo "ACCEPTED"; fi
' _ "$CORE" "$WORK/install-b2.conf" "$WORK/zone/ptzone/pb2/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! printf '%s' "$_b2_out" | grep -qF 'ACCEPTED' &&
    printf '%s' "$_b2_out" | grep -qF 'skip (pointer): target outside the storage root and not a .git dir'; then
    pass "core: a system-path storage value disables the storage arm (B2, review b)"
else
    fail "core: bogus-storage arm (rc=$_hr_rc out=$_b2_out) (review b B2)"
fi

# Review-a C3: control bytes never reach the report rows raw.
if printf '%s' "$_out" | grep -qF 'skip (pointer): target carries a control byte: ' &&
    printf '%s' "$_out" | grep -qF "$WORK/zone/ptzone/pctl/.git" &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033')"; then
    pass "core: on refuses a control-byte target before any row renders it (C3, review a)"
else
    fail "core: on control-byte gate (out=$(printf '%s' "$_out" | grep -c 'control byte' || true) hits) (review a C3)"
fi

# Review-a C4: a trailing-slash alias of the legit target normalizes
# onto the same candidate (no note, no duplicate heal — the dedup
# counts above stay 1/2).
if ! printf '%s' "$_out" | grep -qF 'pslash'; then
    pass "core: on normalizes a trailing-slash target into the deduped candidate (C4, review a)"
else
    fail "core: on trailing-slash arm (out=$(printf '%s' "$_out" | grep pslash | head -1)) (review a C4)"
fi

# Review-a C2: the resolver refuses a FIFO swapped onto a .git name
# BEFORE any read — timeout-wrapped (the test-doctor no-hang idiom):
# without the [ -f ] gate the sed open blocks forever and the run
# dies rc 124.
mkdir -p "$WORK/zone/ptzone/pfifo"
mkfifo "$WORK/zone/ptzone/pfifo/.git"
_hr_rc=0
_fifo_out=$(timeout 10 sh -c '
    ui_detail() { echo "detail: $*"; }
    . "$1"
    INSTALL_CONF="$2"
    if _ghc_pt_target "$3"; then echo "ACCEPTED"; fi
' _ "$CORE" "$WORK/install.conf" "$WORK/zone/ptzone/pfifo/.git" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && ! printf '%s' "$_fifo_out" | grep -qF 'ACCEPTED'; then
    pass "core: the resolver refuses a FIFO .git without reading it (C2, review a)"
else
    fail "core: FIFO gate (rc=$_hr_rc out=$_fifo_out) (review a C2)"
fi

# Claim audit for the extended layer-separation note: the sweep SAYS
# where adopted checkouts' gitdir-level bits come from — the
# git-protection heal at adoption, re-applied by that heal's own pass
# on every update / on run since #779 (the pre-#779 wording asserted
# the gap; the storage reheal sweep closed it).
if printf '%s' "$_out" | grep -qF 'for adopted' &&
    printf '%s' "$_out" | grep -qF 'the git-protection heal sets them at adoption time' &&
    printf '%s' "$_out" | grep -qF '(the storage reheal sweep)'; then
    pass "core: on names the pointer gitdir bits' owner and re-application (#777, #779)"
else
    fail "core: on pointer caveat arm (out=$(printf '%s' "$_out" | grep 'operand sweep' | head -2)) (#777, #779)"
fi

# `on` pieces gate: an incomplete lib refuses before touching anything.
mv "$WORK/lib/git-heal/hooks/post-merge" "$WORK/pm-aside"
_hr_rc=0
_out=$(_core_run '_git_heal_on') || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_out" | grep -qF 'heal hooks incomplete'; then
    pass "core: on refuses on incomplete kit pieces"
else
    fail "core: pieces gate (rc=$_hr_rc out=$_out)"
fi
mv "$WORK/pm-aside" "$WORK/lib/git-heal/hooks/post-merge"

# The #1086 fifth hook is load-bearing in the same gate: an absent
# post-commit is a half kit too (the index would heal mid-commit only).
mv "$WORK/lib/git-heal/hooks/post-commit" "$WORK/pc-aside"
_hr_rc=0
_out=$(_core_run '_git_heal_on') || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_out" | grep -qF 'heal hooks incomplete'; then
    pass "core: on refuses on incomplete kit pieces -- post-commit missing (#1086)"
else
    fail "core: pieces gate missed the absent post-commit hook (rc=$_hr_rc out=$_out) (#1086)"
fi
mv "$WORK/pc-aside" "$WORK/lib/git-heal/hooks/post-commit"

# issue #810: the heal errors' bare root-requiring hints carry the sudo
# prefix now (followable remediations — the house style of the sibling
# 'sudo opk update' hints). The pieces-gate error wraps under the
# 120-column ratchet; its pin greps the WRAP's fragments, not the
# contiguous phrase (conventions.md "Formatting (shfmt)").
if live_src "$CORE" | grep -qF "heal hooks incomplete under \$(_ghc_libdir)/git-heal — run 'sudo opk update' first" &&
    live_src "$CORE" | grep -qF 'sudoers-deploy.sh or sudoers.template missing under' &&
    live_src "$CORE" | grep -qF " \$(_ghc_libdir) — run 'sudo opk update' first" &&
    live_src "$CORE" | grep -qF "'sudo opk git-protection on' (the storage reheal sweep)" &&
    live_src "$CORE" | grep -qF "kit pieces INCOMPLETE under \$(_ghc_libdir)/git-heal — run 'sudo opk update'"; then
    pass "heal hints carry the sudo spelling (issue #810)"
else
    fail "heal hints lost the sudo spelling (issue #810)"
fi

# `off`: kit-owned value unset; foreign untouched; absent no-op.
git config --file "$WORK/devhome/.gitconfig" core.hooksPath "$WORK/lib/git-heal/hooks"
_hr_rc=0
_out=$(_core_run 'HOME="$WORK/devhome" _git_heal_off') || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    ! git config --file "$WORK/devhome/.gitconfig" core.hooksPath >/dev/null 2>&1; then
    pass "core: off unsets the kit-owned hooksPath"
else
    fail "core: off arm (rc=$_hr_rc out=$_out)"
fi
git config --file "$WORK/devhome/.gitconfig" core.hooksPath /dev/null
_hr_rc=0
_out=$(_core_run 'HOME="$WORK/devhome" _git_heal_off') || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] &&
    [ "$(git config --file "$WORK/devhome/.gitconfig" core.hooksPath)" = /dev/null ] &&
    printf '%s' "$_out" | grep -qF 'foreign value'; then
    pass "core: off leaves a foreign value untouched"
else
    fail "core: off foreign leg failed (rc=$_hr_rc out=$_out gc=$(cat "$WORK/devhome/.gitconfig"))"
fi
rm -f "${WORK:?}/devhome/.gitconfig"
_hr_rc=0
_out=$(_core_run 'HOME="$WORK/devhome" _git_heal_off') || _hr_rc=$?
if [ "$_hr_rc" -eq 0 ] && printf '%s' "$_out" | grep -qF 'already off'; then
    pass "core: off on an absent value is a clean no-op"
else
    fail "core: off absent arm (rc=$_hr_rc out=$_out)"
fi

# cli usage + loop-guard marker (parse precedes the sudo hop).
_hr_rc=0
_out=$(sh -c '. "$1"; ui_error() { echo "usage-err" >&2; }; git_heal_cli bogus' \
    _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 64 ]; then
    pass "core: cli usage error exits 64"
else
    fail "core: cli usage (rc=$_hr_rc out=$_out)"
fi
_hr_rc=0
_out=$(OPK_GITHEAL_ROOT=1 sh -c '. "$1"
    ui_error() { echo "ERR: $*" >&2; }
    _ghc_libdir() { printf %s "$WORK/lib"; }
    git_heal_cli on' _ "$CORE" 2>&1) || _hr_rc=$?
if [ "$_hr_rc" -eq 1 ] && printf '%s' "$_out" | grep -qF 'sudo did not elevate'; then
    pass "core: the loop-guard marker refuses before any sudo exec (#479 a F24 shape)"
else
    fail "core: loop guard (rc=$_hr_rc out=$_out)"
fi

# --- 7. status renderer: state vocabulary (#674 a C6), lockout
# classification (a C7) and the recursive lockout enumeration (a C3).
# The core reads the agent user from install.conf (OPENCODE_USER), so
# this section carries its own conf naming a NON-existent agent —
# every real file then counts as foreign-owned and the rows must fire.
mkdir -p "$WORK/zone/scan/nested/repo"
git -C "$WORK/zone/scan/nested/repo" init -q -b main
git -C "$WORK/zone/scan/nested/repo" -c user.email=t@e -c user.name=t \
    commit -q --allow-empty -m x
# An unreadable empty subtree under the scan root (#674 c E4): find
# hits EACCES there (rc 1) while the readable repo still enumerates.
mkdir "$WORK/zone/scan/locked"
chmod 000 "$WORK/zone/scan/locked"
printf '%s\n' "$WORK/zone/scan" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=ghs-render-agent\n' "$(id -un)" \
    >"$WORK/install-render.conf"

# foreign hooksPath: the same state word the opk status / doctor rows
# render — INACTIVE is gone (one vocabulary across the surfaces).
git config --file "$WORK/devhome/.gitconfig" core.hooksPath /dev/null
_out=$(_core_run 'INSTALL_CONF="$WORK/install-render.conf" _git_heal_status')
if printf '%s' "$_out" | grep -qF 'git-heal: OFF — core.hooksPath holds a foreign value' &&
    ! printf '%s' "$_out" | grep -qF 'INACTIVE'; then
    pass "status renderer: foreign state says OFF (opk status vocabulary)"
else
    fail "status renderer: foreign wording (out=$(printf '%s' "$_out" | head -3))"
fi
if printf '%s' "$_out" | grep -qF "lockout risk: $WORK/zone/scan/nested/repo/.git/index"; then
    pass "status renderer: nested repo under a scan root shows its lockout risk"
else
    fail "status renderer: recursive lockout row missing (out=$(printf '%s' "$_out" | grep lockout | head -2))"
fi
# #846 sweep strip arm: the lockout rows render the tr-stripped gitdir
# path (the status/doctor twins' idiom — this surface's first strip).
# A TAB is legal in a filename; the fixture twins the nested repo under
# a tab-named copy — the strip renders it as its tab-less sibling name,
# the raw path must not reach the rows. Still the foreign/OFF state, so
# the rows render the risk form.
git -C "$WORK/zone/scan" init -q -b main "cl$(printf '\t')one5"
: >"$WORK/zone/scan/cl$(printf '\t')one5/.git/index"
_out=$(_core_run 'INSTALL_CONF="$WORK/install-render.conf" _git_heal_status')
if printf '%s' "$_out" | grep -qF "lockout risk: $WORK/zone/scan/clone5/.git/index" &&
    ! printf '%s' "$_out" | grep -qF "scan/cl$(printf '\t')one5/.git/index"; then
    pass "status renderer: lockout rows render the control-byte-stripped path (#846)"
else
    fail "status renderer: #846 strip arm (out=$(printf '%s' "$_out" | grep lockout | head -3)) (#846)"
fi
# Immediate cleanup, the status/doctor twin arms' discipline (#870 a A3):
# the twin's population must not leak into later zone/scan arms (a
# future negative pin there would inherit phantom clone5 rows).
rm -rf "${WORK:?}/zone/scan/cl$(printf '\t')one5"
# The find partial-failure notice rides the same output (#674 c E4):
# one honesty line for the unreadable subtree, rows still rendered.
# Root-hermetic (#818 a T4): root reads through the 000 subtree, the
# notice never renders there.
if [ "$(id -u)" != 0 ]; then
    if printf '%s' "$_out" | grep -qF 'lockout rows may be incomplete under'; then
        pass "status renderer: unreadable subtree renders the incompleteness notice"
    else
        fail "status renderer: find-notice arm (out=$(printf '%s' "$_out" | grep -i incomplete | head -2))"
    fi
else
    echo "  pin skipped: find-notice arm needs a non-root uid (root reads through 000) (#818 a T4)"
fi
# pr-01059 a a4: the find-notice ROOT renders STRIPPED (the #846 idiom
# this function's lockout rows carry) — a control-byte-named unreadable
# root must not re-materialize its bytes in the notice. The root itself
# is chmod 000 (find dies rc 1 ON the root operand, not a subtree), so
# the notice names the hostile root; root reads through the 000, hence
# the non-root guard (#818 a T4). The prior conf is restored so the ON
# drive below keeps its fixture.
if [ "$(id -u)" != 0 ]; then
    _ghc_a4_root="$WORK/zone/esc$(printf '\033')root"
    mkdir "$_ghc_a4_root"
    chmod 000 "$_ghc_a4_root"
    printf '%s\n' "$_ghc_a4_root" >"$CONF"
    _out=$(_core_run 'INSTALL_CONF="$WORK/install-render.conf" _git_heal_status')
    if printf '%s' "$_out" | grep -qF "lockout rows may be incomplete under $WORK/zone/escroot (unreadable)" &&
        ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
        pass "status renderer: find-notice root renders control-byte-stripped (pr-01059 a a4)"
    else
        fail "status renderer: find-notice strip arm (pr-01059 a a4, out=$(printf '%s' "$_out" | grep -i incomplete | head -2))"
    fi
    chmod 755 "$_ghc_a4_root"
else
    echo "  pin skipped: find-notice strip arm needs a non-root uid (pr-01059 a a4)"
fi
printf '%s\n' "$WORK/zone/scan" >"$CONF"

# ON: the same dev-owned operands render transient (the next developer
# git operation heals them), matching the opk status / doctor rows.
git config --file "$WORK/devhome/.gitconfig" core.hooksPath "$WORK/lib/git-heal/hooks"
_out=$(_core_run 'INSTALL_CONF="$WORK/install-render.conf" _git_heal_status')
# #782: the label line stays whole, the operand line carries path +
# owner — both fragments pinned separately (the wrap discipline).
if printf '%s' "$_out" | grep -qF 'lockout (transient — the next developer git operation heals it):' &&
    printf '%s' "$_out" | grep -qF "$WORK/zone/scan/nested/repo/.git/index is $(id -un)-owned"; then
    pass "status renderer: ON classifies the same lockout as transient"
else
    fail "status renderer: transient classification (out=$(printf '%s' "$_out" | grep -i lockout | head -2))"
fi

# #782: ONE fix-all hint after the row set (blank line + label row +
# detail row). Discrimination: in THIS run the state is ON (the state
# row carries no command text) and the transient lockout arm names no
# command either — 'sudo opk git-heal on' can only come from the hint.
if printf '%s' "$_out" | grep -qF 'git-heal: fix all lockouts with:' &&
    printf '%s' "$_out" | grep -qF 'sudo opk git-heal on'; then
    pass "status renderer: the fix-all hint renders once lockouts exist (#782)"
else
    fail "status renderer: fix-all hint missing (#782; out=$(printf '%s' "$_out" | tail -4))"
fi

# The mktemp failure path EXECUTES (#674 b D3): a dead TMPDIR drops
# the lockout rows with a loud line, never silently — and the state
# row above still renders (status never dies).
_out=$(_core_run 'INSTALL_CONF="$WORK/install-render.conf" \
    TMPDIR="$WORK/no-such-tmp" _git_heal_status')
if printf '%s' "$_out" | grep -qF 'git-heal: lockout rows unavailable (mktemp failed)' &&
    printf '%s' "$_out" | grep -qF 'git-heal: ON — heal hooks active'; then
    pass "status renderer: mktemp failure is loud and non-fatal"
else
    fail "status renderer: mktemp arm (out=$(printf '%s' "$_out" | head -3))"
fi
# #782 negative arm: NO lockouts (every operand matches the agent
# user) renders NO hint — the row set is the hint's only trigger.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\n' "$(id -un)" "$(id -un)" \
    >"$WORK/install-noagent.conf"
_out=$(_core_run 'INSTALL_CONF="$WORK/install-noagent.conf" _git_heal_status')
if printf '%s' "$_out" | grep -qF 'git-heal: ON — heal hooks active' &&
    ! printf '%s' "$_out" | grep -qF 'fix all lockouts' &&
    ! printf '%s' "$_out" | grep -qE 'lockout \(transient|lockout risk'; then
    pass "status renderer: no lockouts renders no fix-all hint (#782)"
else
    fail "status renderer: hint must ride the rows only (out=$(printf '%s' "$_out" | tail -3)) (#782)"
fi
# a A2: the fix-all-hint COUNTER's mktemp failing (the third mktemp —
# list, raw, counter) drops only the hint and must leave the rc at 0:
# an AND-list tail returned 1 there and the display command inherited
# it. A dead TMPDIR cannot reach the path (the FIRST mktemp dies and
# returns early) — a stateful mktemp stub failing from call 3 on does.
mkdir -p "$WORK/cntstub"
cat >"$WORK/cntstub/mktemp" <<EOF
#!/bin/sh
_c=\$(cat "\$CNT_STATE" 2>/dev/null || printf '0')
_c=\$((_c + 1))
printf '%s' "\$_c" >"\$CNT_STATE"
[ "\$_c" -ge 3 ] && exit 1
exec $(command -v mktemp) "\$@"
EOF
chmod +x "$WORK/cntstub/mktemp"
: >"$WORK/cntstub/state"
_a2rc=0
_out=$(_core_run 'PATH="$WORK/cntstub:$PATH" CNT_STATE="$WORK/cntstub/state"; export PATH CNT_STATE; INSTALL_CONF="$WORK/install-noagent.conf" _git_heal_status') ||
    _a2rc=$?
if [ "$_a2rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'git-heal: fix-all hint unavailable (mktemp failed)'; then
    pass "status renderer: counter-mktemp failure drops only the hint, rc 0 (#785 a A2)"
else
    fail "status renderer: counter-mktemp arm (rc=$_a2rc; out=$(printf '%s' "$_out" | grep -i 'mktemp' | head -2)) (#785 a A2)"
fi
# b A1: quoted conf values compare stripped — OPENCODE_USER quoted to
# the REAL invoking user must not fire lockout rows (the pre-fix
# compare kept the quotes and rendered every operand as a lockout).
printf 'DEFAULT_USER="%s"\nOPENCODE_USER="%s"\n' "$(id -un)" "$(id -un)" \
    >"$WORK/install-quoted.conf"
_out=$(_core_run 'INSTALL_CONF="$WORK/install-quoted.conf" _git_heal_status' || true)
if ! printf '%s' "$_out" | grep -qE 'lockout \(transient|lockout risk'; then
    pass "status renderer: quoted conf values compare stripped — no false lockouts (#785 b A1)"
else
    fail "status renderer: quoted conf fired false lockout rows (out=$(printf '%s' "$_out" | grep -E 'lockout' | head -2)) (#785 b A1)"
fi
chmod 700 "$WORK/zone/scan/locked"
rmdir "$WORK/zone/scan/locked"
rm -f "${WORK:?}/devhome/.gitconfig"

# --- 7b. #777: status sees pointer-file checkouts ----------------------------------
# The lockout rows must name the RESOLVED gitdir (the operand's real
# location under the storage) -- the diagnosis surface the live
# incident needed. Same mismatch-agent trick as the classic arms: a
# nonexistent OPENCODE_USER makes every present operand render.
printf '%s\n' "$WORK/zone/ptzone" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=ghs-pt-agent\n' "$(id -un)" >"$WORK/install-pt.conf"
_out=$(_core_run 'export GH_STORAGE="$WORK/ptstor"; INSTALL_CONF="$WORK/install-pt.conf" _git_heal_status')
if printf '%s' "$_out" | grep -qF "lockout risk: $WORK/ptstor/main.git/index" &&
    printf '%s' "$_out" | grep -qF "lockout risk: $WORK/ptstor/main.git/HEAD" &&
    ! printf '%s' "$_out" | grep -qF "$WORK/ptstor/main.git/worktrees/"; then
    pass "status renderer: a pointer checkout's rows name the resolved storage gitdir (#777)"
else
    fail "status renderer: pointer rows (out=$(printf '%s' "$_out" | grep lockout | head -2)) (#777)"
fi

# Worktree + main pointer dedup in the status scan too: two entries,
# one common gitdir -- one row per operand, not two.
_ptrow_n=$(printf '%s' "$_out" | grep -cF "lockout risk: $WORK/ptstor/main.git/index" || true)
if [ "$_ptrow_n" = 1 ]; then
    pass "status renderer: main and worktree pointers render one deduped row set (#777)"
else
    fail "status renderer: pointer dedup (rows=$_ptrow_n for one operand — 1 expected) (#777)"
fi

# The refusals ride the status surface as well (display-only, but the
# same resolver: the notes say why a checkout under the root has no
# rows).
if printf '%s' "$_out" | grep -qF 'skip (pointer): relative target (submodule form' &&
    printf '%s' "$_out" | grep -qF "skip (pointer): no gitdir: line: $WORK/zone/ptzone/pjunk/.git"; then
    pass "status renderer: pointer refusals render their skip notes (#777)"
else
    fail "status renderer: pointer skip notes (out=$(printf '%s' "$_out" | grep 'skip (pointer)' | head -2)) (#777)"
fi

# --- issue #1168: the fast path matches the PHYSICAL conf spelling ------------
# The hook canonicalizes its gitdir with pwd -P (the cdg derivation) and
# literal-matches the conf lines: a root registered through a symlinked
# parent must sit PHYSICAL in projects.conf, or the fast path misses
# silently and the hooks are dead for the whole root (the writer side of
# this contract is pinned in test-kit-cli.sh). Scratch repo under a link
# parent — the hook is driven FROM the linked path, the issue's own
# trigger shape, so cdg's pwd -P canonicalization is load-bearing — with
# a heal-less scratch lib: the MISS arm (logical line) is a
# silent rc 0 no-op, the HIT arm (physical line) reaches the spawn leg
# and the stub sudo's exec failure is the loud discriminator. The hook
# always exits 0 — the combined capture, never the rc, carries the
# verdict.
_k1168="$WORK/g1168"
_k1168_sbin="$WORK/sbin-g1168"
mkdir -p "$_k1168/lib/git-heal/hooks" "$_k1168/real/repo" "$_k1168_sbin"
cp "$HOOKS/post-commit" "$_k1168/lib/git-heal/hooks/"
ln -s "$_k1168/real" "$_k1168/link"
git -C "$_k1168/real/repo" init -q -b main
git -C "$_k1168/real/repo" config user.email t@e
git -C "$_k1168/real/repo" config user.name t
# Flag-stripping stub sudo (the matrix shape): `-n` is stripped, the
# exec of the absent heal script fails rc 127 — the hook's fail-loud
# relay line is the HIT-arm signal.
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do\n    case "$1" in\n    -*) shift ;;\n    *) break ;;\n    esac\ndone\nexec "$@"\n' >"$_k1168_sbin/sudo"
chmod +x "$_k1168_sbin/sudo"
_k1168_hook() { # $1 = conf; combined capture on stdout, the hook's rc as the return rc
    (cd "$_k1168/link/repo" &&
        env GH_LIBDIR="$_k1168/lib" GH_PROJECTS_CONF="$1" \
            GP_STORAGE=none GP_NO_HINT=1 PATH="$_k1168_sbin:$PATH" \
            sh "$_k1168/lib/git-heal/hooks/post-commit" 2>&1)
}

# MISS arm — a logical conf line (the pre-#1168 / hand-edited stock):
# rc 0 with ZERO output on both channels, the silent kill from the issue.
printf '%s\n' "$_k1168/link/repo" >"$_k1168/logical.conf"
_k1168_rc=0
_k1168_out=$(_k1168_hook "$_k1168/logical.conf") || _k1168_rc=$?
if [ "$_k1168_rc" -eq 0 ] && [ -z "$_k1168_out" ]; then
    pass "hooks: a logical conf line misses the fast path silently (the #1168 residual shape)"
else
    fail "hooks: logical-line MISS arm broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# HIT arm — the physical line the writer records: the fast path passes
# and the spawn leg runs (the relay line names the failing heal exec).
printf '%s\n' "$_k1168/real/repo" >"$_k1168/physical.conf"
_k1168_rc=0
_k1168_out=$(_k1168_hook "$_k1168/physical.conf") || _k1168_rc=$?
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF '[opk git-heal post-commit] heal'; then
    pass "hooks: the physical conf line hits the fast path and reaches the heal spawn (#1168)"
else
    fail "hooks: physical-line HIT arm broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# Review a A1 (#875): _ghc_pt_target's blocking sed carries the
# regular-file re-check — race-window gates are unreachable
# behaviorally without racing the pass, so the pin is an NR-compare
# order pin over live source (the #1023 shape, issue #1195): first
# gate + re-check both sit ahead of the sed, a missing anchor reds
# loud, and the count leg keeps the = 2 dimension.
_ohp_lines="$(live_src "$CORE" | grep -nF -e '[ -f "$_ghc_pt_file" ] || return 1' -e '_ghc_pt_t=$(sed -n' || true)"
_ohp_n="$(printf '%s\n' "${_ohp_lines:-}" | grep -cF '[ -f "$_ghc_pt_file" ] || return 1' || true)"
_ohp_first="$(printf '%s\n' "${_ohp_lines:-}" | grep -F '[ -f "$_ghc_pt_file" ]' | head -1 | cut -d: -f1)"
_ohp_last="$(printf '%s\n' "${_ohp_lines:-}" | grep -F '[ -f "$_ghc_pt_file" ]' | tail -1 | cut -d: -f1)"
_ohp_sd="$(printf '%s\n' "${_ohp_lines:-}" | grep -F '_ghc_pt_t=$(sed' | cut -d: -f1)"
if [ "${_ohp_n:-0}" -eq 2 ] && [ "${_ohp_first:-0}" -lt "${_ohp_sd:-0}" ] &&
    [ "${_ohp_last:-0}" -lt "${_ohp_sd:-0}" ]; then
    pass "#875 a A1: the heal nomination re-checks the pointer regular-file before the blocking sed (order pin)"
else
    fail "#875 a A1: re-check order (n=${_ohp_n:-0} first=${_ohp_first:-} last=${_ohp_last:-} sed=${_ohp_sd:-})"
fi

suite_done "git heal hooks (heal script + hook matrix + core)"
