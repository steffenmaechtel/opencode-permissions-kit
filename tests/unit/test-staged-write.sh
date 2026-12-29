#!/bin/sh
# Unit tests for the 0.0.39g symlink-hardening wave (review 0.0.39g S1/S2 +
# the C3/C4/C5 contract gaps) and the 0.0.39h–k gate follow-ups:
#   - staged_write (sh/staged-write.sh): stage in a root-owned dir, apply
#     owner/mode there, mv onto the destination — a planted symlink at the
#     destination (dangling or not) is REPLACED, never followed; the
#     victim keeps its content, no staging leftovers, failures leave the
#     destination untouched.
#   - ddev-handover.sh gates (S2): a planted settings-dir symlink never
#     reaches chown -R/chmod -R (PATH-stubbed ops, raceless [ -d ] &&
#     [ ! -L ] gate), and the dev-owned flag skips a symlinked config.yaml
#     instead of writing through it as root.
#   - projects_remove pipeline (C3): grep -v exits 1 on an empty result —
#     removing the LAST project must not abort the rewrite under pipefail.
#   - ensure_local_file (C4): refuses failed and empty fetches, never
#     deploys a partial file (stubbed curl, no root).
#   - install.conf stamp rewrite (C5) + staged-write wiring (fetch/deploy
#     lists) — structural.
# Runs as the CURRENT user (SW_SUDO="" / SW_STAGE_DIR override) — no root.
# Run: sh tests/unit/test-staged-write.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
STAGEDWRITE="$REPO/files/opencode-permissions-kit-lib/sh/staged-write.sh"
HANDOVER="$REPO/files/opencode-permissions-kit-lib/sh/ddev-handover.sh"
UPDATE="$REPO/files/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh"
CONFIG="$REPO/files/opencode-permissions-kit-lib/management/config.sh"
INSTALL="$REPO/files/install.sh"
INSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/install-core.sh" # phase lib since #346 wave 3
DEPLOYLIB="$REPO/files/opencode-permissions-kit-lib/sh/deploy-lib.sh"
TUIPLUGIN="$REPO/files/opencode-permissions-kit-lib/sh/tui-plugin.sh"

# Shared harness (issue #255 stage 2 spike): pass/fail, assert_eq,
# check, colors and the summary gate live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

# Deterministic fixture modes (issue #112): the handover's top-inode fast
# path skips chown -R/chmod -R on already-conforming trees — under a
# developer's umask 002 freshly mkdir'ed dirs WOULD conform immediately
# if the calls here passed real ids (they do not: literal ocuser/ocgroup
# never match real stat output — 0.0.40a F7). The guard turns
# load-bearing the moment a call does.
umask 022

# Loud scratch guard (#441 a B1 / #454 a C1 class): the suite runs set -u
# only -- a failed work_new must abort instead of degenerating writes.
WORK=$(work_new) || {
    echo "staged-write tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# Suite-level seam export: the ddev-handover drivers below source the
# real lib; without the seam its stamp writer lands on the
# /etc/opencode-permissions-kit/handover default -- refused only because
# the suite user is unprivileged, a real-tree write attempt all the same
# (#1123; the seam-floor rule text lives in tests/AGENTS.md). Every
# `sh -c` child inherits the export.
OPK_HANDOVER_STAMP_DIR="$WORK/handover-stamps"
export OPK_HANDOVER_STAMP_DIR

# Construct pin (L6): deleting the seam export re-opens the real-tree
# stamp write (/etc default, refused only because the suite user is
# unprivileged). LINE-ANCHORED regex on purpose: a grep -F of the bare
# export text matched the pin's OWN argument line and stayed green over
# the deleted export — the sabotage cycle caught that self-match
# vacuity (#1123, L4).
check "handover stamp seam: OPK_HANDOVER_STAMP_DIR exported to scratch (#1123)" \
    grep -qE '^export OPK_HANDOVER_STAMP_DIR$' "$SCRIPT_DIR/test-staged-write.sh"

echo ""
echo "staged-write + handover symlink gates (0.0.39g S1/S2 + follow-ups)"
echo "====================================================="
echo ""

# --- 1. staged_write semantics --------------------------------------------------

# shellcheck disable=SC1090
. "$STAGEDWRITE"
SW_SUDO=""
SW_STAGE_DIR="$WORK/stage"
mkdir -p "$WORK/stage" "$WORK/src" "$WORK/dst"
OWNER="$(id -un):$(id -gn)"
printf 'KIT-CONTENT-A\n' >"$WORK/src/a"
printf 'KIT-CONTENT-B\n' >"$WORK/src/b"

# 1a. fresh destination
if staged_write 664 "$OWNER" "$WORK/src/a" "$WORK/dst/conf.json"; then
    pass "fresh write: succeeds"
else
    fail "fresh write: succeeds"
fi
assert_eq "fresh write: content" "KIT-CONTENT-A" "$(cat "$WORK/dst/conf.json" 2>/dev/null)"
assert_eq "fresh write: mode 664 applied" "664" "$(stat -c %a "$WORK/dst/conf.json" 2>/dev/null)"
assert_eq "fresh write: no staging leftovers" "" "$(ls -A "$WORK/stage" 2>/dev/null)"

# --- #1232 b S1: the staged write sweeps its stage dir's stale entries --
# A signal-stranded root-owned .opk-stage.* in the root-owned stage dir
# is never cleaned by an unprivileged trap cleanup (the direct
# ./config.sh flow) — every staged_write sweeps the stage dir first at
# the write's authority (SW_SUDO="" here drives the same wrapper the
# production contexts run under).
printf 'stale\n' >"$SW_STAGE_DIR/.opk-stage.stale789"
mkdir "$SW_STAGE_DIR/.opk-stage.staledir654"
if staged_write 664 "$OWNER" "$WORK/src/b" "$WORK/dst/swept.json"; then
    pass "stale sweep: staged_write succeeds"
else
    fail "stale sweep: staged_write succeeds"
fi
check "stale sweep: the stale stage is gone" test ! -e "$SW_STAGE_DIR/.opk-stage.stale789"
check "stale sweep: the planted stale directory is gone too (rm -rf widening, #1232 c C3)" \
    test ! -e "$SW_STAGE_DIR/.opk-stage.staledir654"
assert_eq "stale sweep: no staging leftovers" "" "$(ls -A "$SW_STAGE_DIR" 2>/dev/null)"
check_live "#1232 b S1: the staged write sweeps its stage dir's stale entries at root authority" \
    "$STAGEDWRITE" -qF 'rm -rf "$1"/.opk-stage.*'

# 1b. destination is a symlink to an existing VICTIM file — the overwrite
# variant of S1: cp/chown would follow the link and clobber the victim.
printf 'VICTIM-SECRET\n' >"$WORK/victim"
ln -s "$WORK/victim" "$WORK/dst/linked.json"
if staged_write 664 "$OWNER" "$WORK/src/b" "$WORK/dst/linked.json"; then
    pass "linked dst: write succeeds"
else
    fail "linked dst: write succeeds"
fi
check "linked dst: link itself replaced by a regular file" test ! -L "$WORK/dst/linked.json"
assert_eq "linked dst: new content at the destination" "KIT-CONTENT-B" "$(cat "$WORK/dst/linked.json" 2>/dev/null)"
assert_eq "linked dst: VICTIM untouched (never written through)" "VICTIM-SECRET" "$(cat "$WORK/victim" 2>/dev/null)"

# 1c. destination is a DANGLING symlink — pre-coreutils-9.2 cp created the
# attacker-chosen path through it; the gate [ ! -f ] never sees it.
ln -s "$WORK/never-created" "$WORK/dst/dangling.json"
if staged_write 664 "$OWNER" "$WORK/src/a" "$WORK/dst/dangling.json"; then
    pass "dangling dst: write succeeds"
else
    fail "dangling dst: write succeeds"
fi
check "dangling dst: link target path NOT created" test ! -e "$WORK/never-created"
check "dangling dst: link itself replaced" test ! -L "$WORK/dst/dangling.json"
assert_eq "dangling dst: no staging leftovers" "" "$(ls -A "$WORK/stage" 2>/dev/null)"

# 1d. failure leaves the destination and the staging dir clean — and the
# combined cp/chown/chmod staging arm refuses with its named row (#1041,
# the #479 a F18 family; before the rows the arms below the mktemp guard
# refused bare — rc-only loudness through the caller's set -e).
printf 'PRE-EXISTING\n' >"$WORK/dst/keep.json"
_sw_rc=0
# stderr-only capture (round a S1 fix): the production row renders on
# stderr (echo >&2) — pinning the row on the stderr-only channel makes
# a channel regression (row drifting to stdout) red, which the merged
# 2>&1 capture could not see.
_sw_out="$(staged_write 664 "$OWNER" "$WORK/src/missing" "$WORK/dst/keep.json" 2>&1 1>/dev/null)" || _sw_rc=$?
if [ "$_sw_rc" != 0 ]; then
    pass "failed src: staged_write reports failure"
else
    fail "failed src: staged_write reports failure"
fi
if printf '%s' "$_sw_out" | grep -qF 'staged_write staging failed (cp/chown/chmod) — deploy of'; then
    pass "failed src: the staging arm names its cause (#1041)"
else
    fail "failed src: the staging arm names its cause (#1041)"
fi
assert_eq "failed src: destination untouched" "PRE-EXISTING" "$(cat "$WORK/dst/keep.json" 2>/dev/null)"
assert_eq "failed src: no staging leftovers" "" "$(ls -A "$WORK/stage" 2>/dev/null)"

# 1e. destination is a DIRECTORY (review 0.0.39h F3): `mv -f` would move
# the staged file INSIDE it and return 0 — staged_write must refuse, the
# directory must stay empty. [ -d ] follows a link-to-directory, so that
# variant is covered by the same gate; a link to a FILE is still replaced
# (1b).
mkdir -p "$WORK/dst/asdir"
if staged_write 664 "$OWNER" "$WORK/src/a" "$WORK/dst/asdir" 2>/dev/null; then
    fail "dir dst: staged_write refuses"
else
    pass "dir dst: staged_write refuses"
fi
assert_eq "dir dst: nothing landed inside the directory" "" "$(ls -A "$WORK/dst/asdir" 2>/dev/null)"
assert_eq "dir dst: no staging leftovers" "" "$(ls -A "$WORK/stage" 2>/dev/null)"
ln -s "$WORK/dst/asdir" "$WORK/dst/dirlink"
if staged_write 664 "$OWNER" "$WORK/src/a" "$WORK/dst/dirlink" 2>/dev/null; then
    fail "dir-link dst: staged_write refuses"
else
    pass "dir-link dst: staged_write refuses"
fi
assert_eq "dir-link dst: nothing landed inside the link target" "" "$(ls -A "$WORK/dst/asdir" 2>/dev/null)"

# 1f. flip failure (#1041): a failing mv stub forces the flip arm — rc
# non-zero, the named row, destination untouched, staging cleaned. The
# arm refused bare (rm + return 1) before the rows landed; the stub bin
# carries mv ONLY (the arm's own cleanup rm must stay the real rm).
mkdir -p "$WORK/mv-fail-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/mv-fail-bin/mv"
chmod 755 "$WORK/mv-fail-bin/mv"
printf 'KEEP-ME\n' >"$WORK/dst/flip.json"
_sw_rc=0
# stderr-only capture (round a S1 fix — see 1d): pins the flip row on
# the production stderr channel.
_sw_mvout="$(PATH="$WORK/mv-fail-bin:$PATH" staged_write 664 "$OWNER" "$WORK/src/a" "$WORK/dst/flip.json" 2>&1 1>/dev/null)" || _sw_rc=$?
if [ "$_sw_rc" != 0 ]; then
    pass "flip fail: staged_write reports failure"
else
    fail "flip fail: staged_write reports failure"
fi
if printf '%s' "$_sw_mvout" | grep -qF 'staged_write flip failed (mv) — deploy of'; then
    pass "flip fail: the flip arm names its cause (#1041)"
else
    fail "flip fail: the flip arm names its cause (#1041)"
fi
assert_eq "flip fail: destination untouched" "KEEP-ME" "$(cat "$WORK/dst/flip.json" 2>/dev/null)"
assert_eq "flip fail: no staging leftovers" "" "$(ls -A "$WORK/stage" 2>/dev/null)"

# --- 2. ddev-handover gates (S2) -------------------------------------------------
# PATH-stubbed chown/chmod record their operands; the fixture carries a
# REAL settings dir (web/typo3conf, config/system) and a PLANTED symlink
# named after one (typo3conf -> a tree outside the project). The symlink
# operand must never reach the recursive ops.

STUB="$WORK/stub"
OPS="$WORK/ops.log"
mkdir -p "$STUB"
printf '#!/bin/sh\necho "chown $*" >> "$OPS_LOG"\n' >"$STUB/chown"
printf '#!/bin/sh\necho "chmod $*" >> "$OPS_LOG"\n' >"$STUB/chmod"
chmod +x "$STUB/chown" "$STUB/chmod"

mkdir -p "$WORK/proj/.ddev" "$WORK/proj/web/typo3conf" "$WORK/proj/config/system" "$WORK/victim-tree/typo3conf"
printf 'type: typo3\ndocroot: web\n' >"$WORK/proj/.ddev/config.yaml"
ln -s "$WORK/victim-tree/typo3conf" "$WORK/proj/typo3conf"

OPS_LOG="$OPS"
export OPS_LOG
OUT="$(PATH="$STUB:$PATH" sh -c '. "$1" && ddev_handover_project "$2" ocuser ocgroup' _ "$HANDOVER" "$WORK/proj" 2>&1)"

check "handover: real settings dir reaches chown -R" \
    grep -qxF "chown -R ocuser:ocgroup $WORK/proj/web/typo3conf" "$OPS"
check "handover: real settings dir reaches chmod -R" \
    grep -qxF "chmod -R g+w $WORK/proj/web/typo3conf" "$OPS"
check "handover: config/system reaches chown -R" \
    grep -qxF "chown -R ocuser:ocgroup $WORK/proj/config/system" "$OPS"
if grep -qxF "chown -R ocuser:ocgroup $WORK/proj/typo3conf" "$OPS" ||
    grep -qxF "chmod -R g+w $WORK/proj/typo3conf" "$OPS"; then
    fail "handover: planted settings-dir symlink never reaches chown -R/chmod -R"
else
    pass "handover: planted settings-dir symlink never reaches chown -R/chmod -R"
fi
if echo "$OUT" | grep -qF "ddev settings handover: $WORK/proj/typo3conf"; then
    fail "handover: planted symlink produces no handover echo"
else
    pass "handover: planted symlink produces no handover echo"
fi
# 0.0.45e W1 behavioral order pin: the ops log records invocations in
# execution order — for the dev->agent pair the chmod walk must run
# BEFORE the chown hand-over (walk while the tree is still dev-owned;
# chown-first re-opens the scan-then-act window the swap closed in
# bin/opk). Line numbers in the log ARE the execution order.
_or_chmod=$(grep -n "^chmod -R g+w $WORK/proj/web/typo3conf$" "$OPS" | cut -d: -f1)
_or_chown=$(grep -n "^chown -R ocuser:ocgroup $WORK/proj/web/typo3conf$" "$OPS" | cut -d: -f1)
if [ -n "$_or_chmod" ] && [ -n "$_or_chown" ] && [ "$_or_chmod" -lt "$_or_chown" ]; then
    pass "handover: settings pair chmods before chowning (W1, dev->agent)"
else
    fail "handover: settings pair order violated (W1: chmod=$_or_chmod chown=$_or_chown)"
fi

# 2c. intermediate-symlink containment (0.0.42e S2): docroot "websym"
# symlinked OUT of the project — the settings dir "$proj/websym/typo3conf"
# is a real dir reached THROUGH the link, so the operand-level [ -L ]
# gates pass it. The resolved containment check must skip it before the
# recursive pair; the victim tree outside the project stays untouched.
mkdir -p "$WORK/symproj/.ddev" "$WORK/symproj/config/system" "$WORK/symvictim/typo3conf"
printf 'type: typo3\ndocroot: websym\n' >"$WORK/symproj/.ddev/config.yaml"
ln -s "$WORK/symvictim" "$WORK/symproj/websym"
SYM_OUT="$(PATH="$STUB:$PATH" sh -c '. "$1" && ddev_handover_project "$2" ocuser ocgroup' _ "$HANDOVER" "$WORK/symproj" 2>&1)"
if grep -qF "chown -R ocuser:ocgroup $WORK/symproj/websym/typo3conf" "$OPS" ||
    grep -qF "chmod -R g+w $WORK/symproj/websym/typo3conf" "$OPS" ||
    grep -qF "chown -R ocuser:ocgroup $WORK/symvictim/typo3conf" "$OPS"; then
    fail "handover: settings dir through an intermediate symlink is skipped (0.0.42e S2)"
else
    pass "handover: settings dir through an intermediate symlink is skipped (0.0.42e S2)"
fi
if echo "$SYM_OUT" | grep -qF "resolves outside the project"; then
    pass "handover: intermediate-symlink skip warns with the reason"
else
    fail "handover: intermediate-symlink skip must warn (0.0.42e S2)"
fi
if grep -qxF "chown -R ocuser:ocgroup $WORK/symproj/config/system" "$OPS"; then
    pass "handover: sibling real settings dir still handed over"
else
    fail "handover: sibling real settings dir must still be handed over"
fi

# 2d. back-function containment (0.0.42f S1): the handBACK twin of 2c —
# same intermediate-symlinked docroot, root-run chown -R back to the
# developer must stay inside the resolved project root.
mkdir -p "$WORK/backproj/.ddev" "$WORK/backproj/config/system" "$WORK/backvictim/typo3conf"
printf 'type: typo3\ndocroot: websym\n' >"$WORK/backproj/.ddev/config.yaml"
ln -s "$WORK/backvictim" "$WORK/backproj/websym"
BACK_OUT="$(PATH="$STUB:$PATH" sh -c '. "$1" && ddev_handover_project_back "$2" devuser devgroup dev' _ "$HANDOVER" "$WORK/backproj" 2>&1)"
if grep -qF "chown -R dev:devgroup $WORK/backproj/websym/typo3conf" "$OPS" ||
    grep -qF "chmod -R g+w $WORK/backproj/websym/typo3conf" "$OPS" ||
    grep -qF "chown -R dev:devgroup $WORK/backvictim/typo3conf" "$OPS"; then
    fail "handover back: settings dir through an intermediate symlink is skipped (0.0.42f S1)"
else
    pass "handover back: settings dir through an intermediate symlink is skipped (0.0.42f S1)"
fi
if echo "$BACK_OUT" | grep -qF "resolves outside the project"; then
    pass "handover back: intermediate-symlink skip warns with the reason"
else
    fail "handover back: intermediate-symlink skip must warn (0.0.42f S1)"
fi
if grep -qxF "chown -R dev:devgroup $WORK/backproj/config/system" "$OPS"; then
    pass "handover back: sibling real settings dir still handed back"
else
    fail "handover back: sibling real settings dir must still be handed back"
fi

# 2b. dev-owned flag: a symlinked config.yaml is skipped, never written
# through as root (the cat-rewrite follows the link).
mkdir -p "$WORK/flagproj/.ddev" "$WORK/flagsrc"
printf 'type: typo3\n' >"$WORK/flagsrc/config.yaml"
ln -s "$WORK/flagsrc/config.yaml" "$WORK/flagproj/.ddev/config.yaml"
FLAGOUT="$(PATH="$STUB:$PATH" sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$WORK/flagproj" 2>&1)"
if grep -q 'disable_settings_management' "$WORK/flagsrc/config.yaml"; then
    fail "dev-owned flag: linked config.yaml not written through"
else
    pass "dev-owned flag: linked config.yaml not written through"
fi
check "dev-owned flag: skip is announced" \
    sh -c 'printf "%s\n" "$1" | grep -qF "is a symlink"' _ "$FLAGOUT"
# ... and a REAL config.yaml gets the flag (the function keeps working).
mkdir -p "$WORK/flagproj2/.ddev"
printf 'type: typo3\n' >"$WORK/flagproj2/.ddev/config.yaml"
PATH="$STUB:$PATH" sh -c '. "$1" && ddev_devowned_flag "$2"' _ "$HANDOVER" "$WORK/flagproj2" >/dev/null 2>&1
check "dev-owned flag: real config.yaml gets the flag" \
    grep -q 'disable_settings_management: true' "$WORK/flagproj2/.ddev/config.yaml"
# 0.0.39h F13: the exec-time recheck skip is ANNOUNCED (stderr note), not
# silent like a plain failure.
check_live "dev-owned flag: exec-time recheck skip is announced" "$HANDOVER" -q 'changed to a symlink mid-write'

# --- 2c/2d. ddev_handover_root scan loop (0.0.39h F9 — S2's core had no
# behavioral coverage): the .ddev tree reaches chown -R AND chmod -R, and
# the exec-time [ -L ] recheck BETWEEN them closes the swapped-symlink
# window. Since 0.0.45e W1 chmod -R runs FIRST (dev->agent: walk while
# the tree is still dev-owned) — the racing chmod stub swaps the real
# .ddev for a symlink WHEN the walk runs (the race, deterministically);
# the recheck then skips the chown hand-over.
mkdir -p "$WORK/hr/proj/.ddev" "$WORK/hr/proj/web/typo3conf" "$WORK/hr-victim" "$WORK/stubhr"
printf 'type: typo3\ndocroot: web\n' >"$WORK/hr/proj/.ddev/config.yaml"
printf '#!/bin/sh\necho "chown $*" >> "$OPS_HR_LOG"\n' >"$WORK/stubhr/chown"
printf '#!/bin/sh\necho "chmod $*" >> "$OPS_HR_LOG"\n' >"$WORK/stubhr/chmod"
chmod +x "$WORK/stubhr/chown" "$WORK/stubhr/chmod"
OPS_HR_LOG="$WORK/ops-hr.log"
export OPS_HR_LOG
# OPK_DDEV_HANDOVER_LIB (#479 a F12): the scan worker re-sources the
# lib — hand it the copy under test (what install.sh/config.sh/
# update-core.sh export at their sourcing sites).
OPK_DDEV_HANDOVER_LIB="$HANDOVER"
export OPK_DDEV_HANDOVER_LIB
OUT_HR="$(PATH="$WORK/stubhr:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c '. "$1" && ddev_handover_root "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/hr")"
check "handover_root: .ddev reaches chown -R" \
    grep -qxF "chown -R ocuser:ocgroup $WORK/hr/proj/.ddev" "$OPS_HR_LOG"
check "handover_root: .ddev reaches chmod -R" \
    grep -qxF "chmod -R g+w $WORK/hr/proj/.ddev" "$OPS_HR_LOG"
check "handover_root: scan-loop settings handover runs (web/typo3conf)" \
    grep -qxF "chown -R ocuser:ocgroup $WORK/hr/proj/web/typo3conf" "$OPS_HR_LOG"
check "handover_root: handover echoed" \
    sh -c 'printf "%s\n" "$1" | grep -qF "$2"' _ "$OUT_HR" \
    ".ddev handover: $WORK/hr/proj/.ddev -> ocuser"
# 0.0.45e W1 behavioral order pin: chmod walk before the chown hand-over.
_or_chmod=$(grep -n "^chmod -R g+w $WORK/hr/proj/.ddev$" "$OPS_HR_LOG" | cut -d: -f1)
_or_chown=$(grep -n "^chown -R ocuser:ocgroup $WORK/hr/proj/.ddev$" "$OPS_HR_LOG" | cut -d: -f1)
if [ -n "$_or_chmod" ] && [ -n "$_or_chown" ] && [ "$_or_chmod" -lt "$_or_chown" ]; then
    pass "handover_root: .ddev pair chmods before chowning (W1, dev->agent)"
else
    fail "handover_root: .ddev pair order violated (W1: chmod=$_or_chmod chown=$_or_chown)"
fi
# racing variant: the stub swaps .ddev for a symlink at chmod (walk) time
mkdir -p "$WORK/hr2/proj/.ddev" "$WORK/hr2/proj/web/typo3conf" "$WORK/hr2-victim" "$WORK/stubhr2"
printf 'type: typo3\ndocroot: web\n' >"$WORK/hr2/proj/.ddev/config.yaml"
printf '#!/bin/sh\necho "chown $*" >> "$OPS_HR_LOG"\n' >"$WORK/stubhr2/chown"
printf '#!/bin/sh\ncase " $* " in *" $RACE_D "*) rm -rf "$RACE_D"; ln -s "$RACE_V" "$RACE_D";; esac\necho "chmod $*" >> "$OPS_HR_LOG"\n' >"$WORK/stubhr2/chmod"
chmod +x "$WORK/stubhr2/chown" "$WORK/stubhr2/chmod"
RACE_D="$WORK/hr2/proj/.ddev"
RACE_V="$WORK/hr2-victim"
export RACE_D RACE_V
OUT_HR2="$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$WORK/stubhr2:$PATH" OPK_INSTALL_CONF=/nonexistent \
    sh -c '. "$1" && ddev_handover_root "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/hr2")"
check "handover_root recheck: swapped .ddev still hit the chmod walk (the stub ran first)" \
    grep -qxF "chmod -R g+w $WORK/hr2/proj/.ddev" "$OPS_HR_LOG"
if grep -qxF "chown -R ocuser:ocgroup $WORK/hr2/proj/.ddev" "$OPS_HR_LOG"; then
    fail "handover_root recheck: swapped-symlink .ddev never reaches chown -R"
else
    pass "handover_root recheck: swapped-symlink .ddev never reaches chown -R"
fi
if echo "$OUT_HR2" | grep -qF ".ddev handover: $WORK/hr2/proj/.ddev"; then
    fail "handover_root recheck: swapped .ddev produces no handover echo"
else
    pass "handover_root recheck: swapped .ddev produces no handover echo"
fi

# --- 2c-nl. #479 a F12: a directory name containing a NEWLINE must
# reach the pair WHOLE. The former newline-based operand stream split
# "…/we<newline>ird/.ddev" at the newline and the loop acted on the
# WRONG (prefix) directory "…/we" — chmod -R/chown -R over an
# unselected subtree. The NUL stream hands the worker the unsplit
# name. The stubs map embedded newlines to '?' so the ops log stays
# line-discriminable (a raw newline in the operand would split the LOG
# line at the same byte and make fragment and whole name
# indistinguishable to grep).
mkdir -p "$WORK/nl/we
ird/.ddev" "$WORK/stubnl"
printf 'type: php\n' >"$WORK/nl/we
ird/.ddev/config.yaml"
printf '#!/bin/sh\necho "chown $(printf %%s "$*" | tr "\\n" "?")" >> "$OPS_HR_LOG"\n' >"$WORK/stubnl/chown"
printf '#!/bin/sh\necho "chmod $(printf %%s "$*" | tr "\\n" "?")" >> "$OPS_HR_LOG"\n' >"$WORK/stubnl/chmod"
chmod +x "$WORK/stubnl/chown" "$WORK/stubnl/chmod"
OPK_DDEV_HANDOVER_LIB="$HANDOVER" PATH="$WORK/stubnl:$PATH" OPK_INSTALL_CONF=/nonexistent \
    sh -c '. "$1" && ddev_handover_root "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/nl" >/dev/null 2>&1 || true
_nl_target="$(printf '%s/nl/we?ird/.ddev' "$WORK")"
if grep -qxF "chown -R ocuser:ocgroup $_nl_target" "$OPS_HR_LOG" &&
    grep -qxF "chmod -R g+w $_nl_target" "$OPS_HR_LOG"; then
    pass "handover_root: newline-named .ddev reaches the pair whole (#479 a F12)"
else
    fail "handover_root: newline-named .ddev must reach the pair whole (log: $(tail -6 "$OPS_HR_LOG" | tr '\n' '|')) (#479 a F12)"
fi
# The split fragment — the OLD stream's wrong operand — must never be
# logged as a WHOLE line (the prefix directory must not be chowned).
if grep -qxF "chown -R ocuser:ocgroup $WORK/nl/we" "$OPS_HR_LOG"; then
    fail "handover_root: the newline-split prefix directory never reaches the pair (#479 a F12)"
else
    pass "handover_root: the newline-split prefix directory never reaches the pair (#479 a F12)"
fi

# --- 2c-g. the two rc=1 guard arms of ddev_handover_root (pr-00507 a
# Q2): every other drive in this suite exports the lib env on a live
# TMPDIR, so a broken guard (wrong var name, inverted test, a silent
# return 0) would ship green. Both refusals are discriminated here:
# the missing-env arm (env -u strips the suite's export) and the
# scan-stream mktemp arm (dead TMPDIR, post-#507 wording with the
# hint). The root must pass the belt gates first — they run before
# the env check.
mkdir -p "$WORK/g"
_g_rc=0
_g_out="$(env -u OPK_DDEV_HANDOVER_LIB PATH="$WORK/stubhr:$PATH" OPK_INSTALL_CONF=/nonexistent \
    sh -c '. "$1" && ddev_handover_root "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/g" 2>&1)" || _g_rc=$?
if [ "$_g_rc" -eq 1 ] &&
    printf '%s' "$_g_out" | grep -qF 'OPK_DDEV_HANDOVER_LIB is unset or missing'; then
    pass "handover_root guard: missing lib env refuses loud, rc 1 (#479 a F12)"
else
    fail "handover_root guard: missing lib env must refuse rc 1 (rc=$_g_rc out=$_g_out) (#479 a F12)"
fi
_g2_rc=0
_g2_out="$(OPK_DDEV_HANDOVER_LIB="$HANDOVER" TMPDIR="$WORK/no-such-tmpdir-g" \
    PATH="$WORK/stubhr:$PATH" OPK_INSTALL_CONF=/nonexistent \
    sh -c '. "$1" && ddev_handover_root "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/g" 2>&1)" || _g2_rc=$?
if [ "$_g2_rc" -eq 1 ] &&
    printf '%s' "$_g2_out" | grep -qF 'mktemp failed (is $TMPDIR writable?) — cannot stage the .ddev scan stream'; then
    pass "handover_root guard: scan-stream mktemp failure refuses loud, rc 1 (#479 a F12)"
else
    fail "handover_root guard: scan-stream mktemp failure must refuse rc 1 (rc=$_g2_rc out=$_g2_out) (#479 a F12)"
fi

# --- 2e. ddev_handover_project_back (0.0.39h F9): planted settings-dir
# links never reach the recursive ops; the root-inode handback fires only
# for a kit-owned root (stubbed stat).
mkdir -p "$WORK/bk/proj/.ddev" "$WORK/bk/proj/web/typo3conf" "$WORK/bk/proj/config/system" "$WORK/bk-victim/typo3conf" "$WORK/stubbk"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk/proj/.ddev/config.yaml"
ln -s "$WORK/bk-victim/typo3conf" "$WORK/bk/proj/typo3conf"
printf '#!/bin/sh\necho "chown $*" >> "$OPS_BK_LOG"\n' >"$WORK/stubbk/chown"
printf '#!/bin/sh\necho "chmod $*" >> "$OPS_BK_LOG"\n' >"$WORK/stubbk/chmod"
printf '#!/bin/sh\nprintf "%%s\\n" "$STAT_OWNER"\n' >"$WORK/stubbk/stat"
chmod +x "$WORK/stubbk/chown" "$WORK/stubbk/chmod" "$WORK/stubbk/stat"
OPS_BK_LOG="$WORK/ops-bk.log"
export OPS_BK_LOG
STAT_OWNER=ocuser
export STAT_OWNER
PATH="$WORK/stubbk:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c '. "$1" && ddev_handover_project_back "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/bk/proj" >/dev/null 2>&1
check "project_back: real settings dirs reach chown -R (dev handback)" \
    sh -c 'grep -qxF "chown -R devuser:ocgroup '"$WORK"'/bk/proj/web/typo3conf" "$1" && grep -qxF "chown -R devuser:ocgroup '"$WORK"'/bk/proj/config/system" "$1"' _ "$OPS_BK_LOG"
if grep -q " $WORK/bk/proj/typo3conf" "$OPS_BK_LOG"; then
    fail "project_back: planted settings-dir symlink never reaches chown -R/chmod -R"
else
    pass "project_back: planted settings-dir symlink never reaches chown -R/chmod -R"
fi
check "project_back: kit-owned root (stat=ocuser) is handed back" \
    sh -c 'grep -qxF "chown devuser:ocgroup '"$WORK"'/bk/proj" "$1" && grep -qxF "chmod 2775 '"$WORK"'/bk/proj" "$1"' _ "$OPS_BK_LOG"
# 0.0.45e W1 behavioral order pin: agent->dev chowns FIRST (after it no
# entry is agent-owned, the chmod pass races no one) — the mirrored
# argument of the dev->agent pairs.
_or_chown=$(grep -n "^chown -R devuser:ocgroup $WORK/bk/proj/web/typo3conf$" "$OPS_BK_LOG" | cut -d: -f1)
_or_chmod=$(grep -n "^chmod -R g+w $WORK/bk/proj/web/typo3conf$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_or_chown" ] && [ -n "$_or_chmod" ] && [ "$_or_chown" -lt "$_or_chmod" ]; then
    pass "project_back: settings pair chowns before chmodding (W1, agent->dev)"
else
    fail "project_back: settings pair order violated (W1: chown=$_or_chown chmod=$_or_chmod)"
fi
: >"$OPS_BK_LOG"
STAT_OWNER=devuser
PATH="$WORK/stubbk:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c '. "$1" && ddev_handover_project_back "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/bk/proj" >/dev/null 2>&1
if grep -qxF "chown devuser:ocgroup $WORK/bk/proj" "$OPS_BK_LOG"; then
    fail "project_back: developer-owned root (stat=devuser) is NOT touched"
else
    pass "project_back: developer-owned root (stat=devuser) is NOT touched"
fi

# --- 2e-2. #697 site, inverted by #703: every numeric root chmod
# strips the legacy heal sticky on roots the heal's ancestor walk once
# stickied — a REAL .git dir at ANY depth beneath the root (heal
# #644/#651, walk #655 a C1, strip #702/#703) — and only there: the
# top-folder sticky is REMOVED now (W1/W2 reopen as accepted
# residuals), the handover/handback arms' numeric chmod 2755/2775
# REPLACE the mode anyway — taking any sticky along with it — and the
# explicit strip is the belt for the one case that leaves the bit
# behind: a FAILED chmod (#706 a Q4 — a numeric mode takes the bit,
# 3775 -> chmod 2775 -> 2775).
# Pins: the strip fires in all four arms, AFTER the numeric chmod
# (order), for a direct .git AND a nested-only .git — never for a
# .git-less root, a worktree's .git FILE or a symlinked .git — and a
# failed strip folds into the arm's ok-contract (warn, never
# success).
mkdir -p "$WORK/bk2/proj/.ddev" "$WORK/bk2/proj/.git"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk2/proj/.ddev/config.yaml"
_bk2_run() {
    _bk2_fn=$1 _bk2_p=$2
    : >"$OPS_BK_LOG"
    PATH="$WORK/stubbk:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c \
        '. "$1" && "$2" "$3" ocuser ocgroup devuser' _ "$HANDOVER" "$_bk2_fn" "$_bk2_p" \
        >/dev/null 2>&1
}
# (a+b) dev-owned handback root arm: kit-owned root (stubbed stat) with
# a real .git dir strips the sticky after the numeric chmod.
STAT_OWNER=ocuser
_bk2_run ddev_handover_project_back "$WORK/bk2/proj"
_2775=$(grep -n "^chmod 2775 $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
_plust=$(grep -n "^chmod -t $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_2775" ] && [ -n "$_plust" ] && [ "$_2775" -lt "$_plust" ]; then
    pass "project_back: numeric 2775 strips the heal sticky, after the chmod (#703)"
else
    fail "project_back: sticky strip missing/out of order (#703; 2775=$_2775 -t=$_plust)"
fi
# (a) typo3 bootstrap handover (TYPO3 not detected): 2755 arm strips too.
_bk2_run ddev_handover_project_root "$WORK/bk2/proj"
_2755=$(grep -n "^chmod 2755 $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
_plust=$(grep -n "^chmod -t $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_2755" ] && [ -n "$_plust" ] && [ "$_2755" -lt "$_plust" ]; then
    pass "project_root: typo3 bootstrap 2755 strips the heal sticky (#703)"
else
    fail "project_root: bootstrap sticky strip missing (#703; 2755=$_2755 -t=$_plust)"
fi
# (a) typo3 detected handback: vendor marker flips the detection, the
# kit-owned root (stubbed stat) hands back with 2775 + the strip.
mkdir -p "$WORK/bk2/proj/vendor/typo3/cms-core/Classes/Information"
: >"$WORK/bk2/proj/vendor/typo3/cms-core/Classes/Information/Typo3Version.php"
_bk2_run ddev_handover_project_root "$WORK/bk2/proj"
_2775=$(grep -n "^chmod 2775 $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
_plust=$(grep -n "^chmod -t $WORK/bk2/proj$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_2775" ] && [ -n "$_plust" ] && [ "$_2775" -lt "$_plust" ]; then
    pass "project_root: typo3 handback 2775 strips the heal sticky (#703)"
else
    fail "project_root: typo3 handback sticky strip missing (#703; 2775=$_2775 -t=$_plust)"
fi
# (a) root-file type handover (symfony): the permanent-chmod arm too.
mkdir -p "$WORK/bk6/proj/.ddev" "$WORK/bk6/proj/.git"
printf 'type: symfony\n' >"$WORK/bk6/proj/.ddev/config.yaml"
_bk2_run ddev_handover_project_root "$WORK/bk6/proj"
_2755=$(grep -n "^chmod 2755 $WORK/bk6/proj$" "$OPS_BK_LOG" | cut -d: -f1)
_plust=$(grep -n "^chmod -t $WORK/bk6/proj$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_2755" ] && [ -n "$_plust" ] && [ "$_2755" -lt "$_plust" ]; then
    pass "project_root: root-file type 2755 strips the heal sticky (#703)"
else
    fail "project_root: root-file sticky strip missing (#703; 2755=$_2755 -t=$_plust)"
fi
# (a-nested) #698 a S1 shape: a nested-only .git root (no direct .git)
# is in the walk's strip set as an ANCESTOR — the anchor strips it too,
# after the numeric chmod.
mkdir -p "$WORK/bk7/proj/.ddev" "$WORK/bk7/proj/sub/.git"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk7/proj/.ddev/config.yaml"
_bk2_run ddev_handover_project_back "$WORK/bk7/proj"
_2775=$(grep -n "^chmod 2775 $WORK/bk7/proj$" "$OPS_BK_LOG" | cut -d: -f1)
_plust=$(grep -n "^chmod -t $WORK/bk7/proj$" "$OPS_BK_LOG" | cut -d: -f1)
if [ -n "$_2775" ] && [ -n "$_plust" ] && [ "$_2775" -lt "$_plust" ]; then
    pass "project_back: nested-only .git root strips the heal sticky (#698 shape, #703)"
else
    fail "project_back: nested .git sticky strip missing (#698 shape, #703; 2775=$_2775 -t=$_plust)"
fi
# (c1) anchor: a .git-less root is outside the heal walk's strip set
# (no .git to chain from) — the strip must stay silent.
mkdir -p "$WORK/bk3/proj/.ddev"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk3/proj/.ddev/config.yaml"
_bk2_run ddev_handover_project_back "$WORK/bk3/proj"
if grep -q "^chmod -t $WORK/bk3/proj$" "$OPS_BK_LOG"; then
    fail "project_back: .git-less root must not get a strip (#703 anchor)"
else
    pass "project_back: .git-less root gets no strip (#703 anchor)"
fi
# (c2) anchor: a worktree's .git FILE never triggered the heal's
# enumeration (find -type d) — not the strip's anchor either.
mkdir -p "$WORK/bk4/proj/.ddev"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk4/proj/.ddev/config.yaml"
: >"$WORK/bk4/proj/.git"
_bk2_run ddev_handover_project_back "$WORK/bk4/proj"
if grep -q "^chmod -t $WORK/bk4/proj$" "$OPS_BK_LOG"; then
    fail "project_back: .git FILE root must not get a strip (#703 anchor)"
else
    pass "project_back: worktree .git FILE root gets no strip (#703 anchor)"
fi
# (c3) anchor: a symlinked .git is -type l, never matched by the walk
# (links never followed, the heal's warn arm) — the strip must not
# fire.
mkdir -p "$WORK/bk5/proj/.ddev" "$WORK/bk5/realgit"
printf 'type: typo3\ndocroot: web\n' >"$WORK/bk5/proj/.ddev/config.yaml"
ln -s "$WORK/bk5/realgit" "$WORK/bk5/proj/.git"
_bk2_run ddev_handover_project_back "$WORK/bk5/proj"
if grep -q "^chmod -t $WORK/bk5/proj$" "$OPS_BK_LOG"; then
    fail "project_back: symlinked .git root must not get a strip (#703 anchor)"
else
    pass "project_back: symlinked .git root gets no strip (#703 anchor)"
fi
# (d) ok-contract: a chmod stub failing ONLY on -t makes the arm warn
# "incomplete" — a failed strip never claims success.
mkdir -p "$WORK/stubfail"
printf '#!/bin/sh\n[ "$1" = "-t" ] && exit 1\necho "chmod $*" >> "$OPS_BK_LOG"\nexit 0\n' \
    >"$WORK/stubfail/chmod"
chmod +x "$WORK/stubfail/chmod"
: >"$OPS_BK_LOG"
_bk2_out=$(PATH="$WORK/stubfail:$WORK/stubbk:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c \
    '. "$1" && ddev_handover_project_back "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/bk2/proj" 2>&1 || true)
if printf '%s' "$_bk2_out" | grep -q "handback incomplete for $WORK/bk2/proj"; then
    pass "project_back: failed sticky strip warns incomplete (#703 ok-contract)"
else
    fail "project_back: failed strip must warn (out=$_bk2_out)"
fi
# (d2) #698 b D2: the anchor probe's OWN failure leg, through the REAL
# function (learnings L1: every new probe gets a pin that executes the
# failure path). A PATH find stub failing outright — the chown/chmod
# stubs run green (the numeric chmod lands in the ops log, the -t
# never fires because the probe dies first), so the warn can only come
# from the probe's rc fold.
mkdir -p "$WORK/stubfindfail"
printf '#!/bin/sh\nexit 1\n' >"$WORK/stubfindfail/find"
chmod +x "$WORK/stubfindfail/find"
: >"$OPS_BK_LOG"
_d2_out=$(PATH="$WORK/stubfindfail:$WORK/stubbk:$PATH" OPK_INSTALL_CONF=/nonexistent sh -c \
    '. "$1" && ddev_handover_project_back "$2" ocuser ocgroup devuser' _ "$HANDOVER" "$WORK/bk2/proj" 2>&1 || true)
if printf '%s' "$_d2_out" | grep -q "handback incomplete for $WORK/bk2/proj" &&
    grep -q "^chmod 2775 $WORK/bk2/proj$" "$OPS_BK_LOG" &&
    ! grep -q "^chmod -t $WORK/bk2/proj$" "$OPS_BK_LOG"; then
    pass "project_back: find-failure leg warns, strip probe isolated (#698 b D2)"
else
    fail "project_back: find-failure leg must warn (#698 b D2; out=$_d2_out log=$(cat "$OPS_BK_LOG" 2>/dev/null))"
fi

# --- 2f. 0.0.45e W1 static order pins (mirroring bin/opk's direction-
# aware pins): the two dev->agent executors chmod FIRST (walk while the
# tree is still dev-owned), the back executor chowns FIRST. Line order
# inside each function block; a reverted swap flips the comparison, a
# collapsed (order-shared) executor leaves the grep unmatched (rc 1,
# still discriminating — no count here, unlike bin/opk's exactly-twice
# pins; wording corrected 0.0.45f W3). ddev_handover_root's pair moved
# to _dhr_entry_one with the #479 a F12 NUL-stream worker — the pin
# follows the function that carries the pair.
_dh_order() {
    # comment-stripped at extraction (#385): sed s/// keeps the line
    # numbers stable for the -lt comparison below
    _dh_blk=$(extract_func "$HANDOVER" "$1" | sed 's/^[[:space:]]*#.*$//')
    _dh_cl=$(printf '%s\n' "$_dh_blk" | grep -nF 'chmod -R g+w "' | head -1 | cut -d: -f1)
    _dh_hl=$(printf '%s\n' "$_dh_blk" | grep -nF 'chown -R "' | head -1 | cut -d: -f1)
    [ -n "$_dh_cl" ] && [ -n "$_dh_hl" ] || return 1
    if [ "$2" = chmod ]; then [ "$_dh_cl" -lt "$_dh_hl" ]; else [ "$_dh_hl" -lt "$_dh_cl" ]; fi
}
check "W1 static order: _dhr_entry_one (ex ddev_handover_root) chmods before chowning (dev->agent)" \
    _dh_order _dhr_entry_one chmod
check "W1 static order: ddev_handover_project chmods before chowning (dev->agent)" \
    _dh_order ddev_handover_project chmod
check "W1 static order: ddev_handover_project_back chowns before chmodding (agent->dev)" \
    _dh_order ddev_handover_project_back chown

# --- 2g. #1054: the containment-refusal WARN rows render through printf ------
# The resolved-containment refusal rows (2c forward / 2d back twins above
# assert the warn's BEHAVIOR) kept raw echo while the SAME functions'
# component-sane warns for the SAME operands were printf already —
# converted for consistency (printf is escape-inert; dash echo
# re-materializes backslash bytes in an operand — the #925 D7 class).
# The operand itself cannot carry a hostile byte today: the settings-dir
# name is charset-gated upstream (_ddev_docroot_sane inside
# ddev_type_settings_dirs admits [A-Za-z0-9._/-] only), so the conversion
# closes the class ledger for these rows, not a live forge vector. One
# construct leg per row (a revert of either row reds its own leg).
live_src "$HANDOVER" | grep -F "printf '%s\\n'" | grep -qF "skipping settings dir '\$dhb_d' — resolves outside the project (symlinked component?)" &&
    pass "back settings-dir containment warn renders through printf (#1054)" ||
    fail "back settings-dir containment warn must render through printf (#1054)"
live_src "$HANDOVER" | grep -F "printf '%s\\n'" | grep -qF "skipping settings dir '\$dhp_d' — resolves outside the project (symlinked component?)" &&
    pass "forward settings-dir containment warn renders through printf (#1054)" ||
    fail "forward settings-dir containment warn must render through printf (#1054)"

# --- 3. projects_remove rewrite (C3 / 0.0.39h F4 / #1048) ---------------------------------
# GNU grep -v exits 1 when the result is EMPTY (removing the last project
# — benign) and 2 on a real read error. config.sh's shape captures the rc
# OUTSIDE the write pipeline (dash has no pipefail — an `|| rc=$?` on a
# pipeline would only ever see tee's 0) and dies on rc >= 2 BEFORE the
# .tmp is mv'd over projects.conf: the old `{ grep -v || true; } | tee`
# guard masked rc 2 into an empty rewrite that clobbered the file.
# Issue #1048: under sudo the read's rc 1 is TWO-VALUED — the designed
# empty-match arm vs a sudo failure rc 1 (auth expiry, asymmetric
# sudoers fragment) that would flip an EMPTY file over projects.conf.
# The shipped shape splits them by a stderr side file: grep writes no
# stderr at rc 1, sudo writes a diagnostic on every failure — empty
# side file stays benign, non-empty dies named before staging.

PCONF="$WORK/projects.conf"
printf '/home/some-user-max-mustermann/only-project\n' >"$PCONF"
if sh -c 'rc=0; out=$(grep -vxF "$1" "$2" 2>/dev/null) || rc=$?; [ "$rc" -le 1 ]' _ "/home/some-user-max-mustermann/only-project" "$PCONF"; then
    pass "C3 (0.0.39g) / F4 (0.0.39h): last-project removal (rc 1) stays benign"
else
    fail "C3 (0.0.39g) / F4 (0.0.39h): last-project removal (rc 1) stays benign"
fi
assert_eq "C3 (0.0.39g) / F4 (0.0.39h): empty result, no stale copy" "" "$(grep -vxF "/home/some-user-max-mustermann/only-project" "$PCONF" 2>/dev/null)"
# control: a real read error (grep on a directory) yields rc 2 — the
# narrowed guard must refuse (the old || true masked this class)
if sh -c 'rc=0; out=$(grep -vxF "$1" "$2" 2>/dev/null) || rc=$?; [ "$rc" -le 1 ]' _ "x" "$WORK" 2>/dev/null; then
    fail "C3 (0.0.39g) / F4 (0.0.39h) control: grep rc 2 (read error) refuses the rewrite"
else
    pass "C3 (0.0.39g) / F4 (0.0.39h) control: grep rc 2 (read error) refuses the rewrite"
fi
if live_src "$CONFIG" | grep -qF '_pr_out=$(sudo grep -vxF -e "$_p_rec" -e "$p" "$PROJECTS_CONF" 2>"$_pr_err") || _pr_rc=$?' &&
    live_src "$CONFIG" | grep -qF '[ "$_pr_rc" -le 1 ] || die' &&
    live_src "$CONFIG" | grep -qF 'if [ "$_pr_rc" -eq 1 ]; then' &&
    live_src "$CONFIG" | grep -qF 'if [ -s "$_pr_err" ]; then' &&
    live_src "$CONFIG" | grep -qF 'opk-projects-err-sentinel' &&
    live_src "$CONFIG" | grep -qF 'rc 1 with the side file unopened' &&
    live_src "$CONFIG" | grep -qF 'cannot seed the stderr side file' &&
    live_src "$CONFIG" | grep -qF '[ -f "$_pr_err" ] ||' &&
    live_src "$CONFIG" | grep -qF 'refusing the ambiguous empty match' &&
    live_src "$CONFIG" | grep -qF '_pr_err=$(mktemp) || die' &&
    live_src "$CONFIG" | grep -qF '_tmp_track "$_pr_err"' &&
    live_src "$CONFIG" | grep -qF '_pr_tmp="$PROJECTS_CONF.opk-new.$$"' &&
    live_src "$CONFIG" | grep -qF '_tmp_track "$_pr_tmp"'; then
    pass "C3 (0.0.39g) / F4 (0.0.39h) / 0.0.44a V11 / #502 / #1048 / #1148 a S3 + b D1: guard narrowed, rc 1 split by sentinel-seeded side file (empty=benign, sentinel=unopened, output/missing=refused), per-process .opk-new.$$"
else
    fail "C3 (0.0.39g) / F4 (0.0.39h) / 0.0.44a V11 / #502 / #1048 / #1148 a S3 + b D1: guard narrowed, rc 1 split by sentinel-seeded side file (empty=benign, sentinel=unopened, output/missing=refused), per-process .opk-new.$$"
fi
# #501 mode contract: projects.conf's final mode is umask-dependent by
# design — the projects_remove block carries NO explicit chmod command.
# The pattern is command-anchored because the contract's own comment
# prose mentions chmod (an unanchored absence grep would match its own
# documentation and sit permanently red); absence pins stay un-ridden,
# the anchor is the discrimination. Emptiness probe first — an absence
# leg over an empty extraction would pass vacuously.
_pr_block=$(extract_func "$CONFIG" projects_remove)
if [ -z "$_pr_block" ]; then
    fail "#501: projects_remove block not found in config.sh (extract_func empty)"
elif printf '%s\n' "$_pr_block" | grep -qE '^[[:space:]]*(sudo )?chmod '; then
    fail "#501: projects_remove keeps the umask-dependent mode (no explicit chmod in the block)"
else
    pass "#501: projects_remove keeps the umask-dependent mode (no explicit chmod in the block)"
fi
SD_LIB="$REPO/files/opencode-permissions-kit-lib/sh/sudoers-deploy.sh"
WSL_LIB="$REPO/files/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
if live_src "$SD_LIB" | grep -qF 'mktemp' &&
    live_src "$SD_LIB" | grep -qF 'mv -f "$_sd_stage" "$_sd_conf/sudoers"'; then
    pass "0.0.44b W16/V10: sudoers replace is stage+mv (atomic, not O_TRUNC cp)"
else
    fail "0.0.44b W16/V10: sudoers replace is stage+mv (atomic, not O_TRUNC cp)"
fi
if live_src "$WSL_LIB" | grep -qF '_bb_install_conf' &&
    live_src "$WSL_LIB" | grep -qF 'mv -f "$_bb_stage" "$_bb_conf"'; then
    pass "0.0.44b W16/V10: wsl.conf replace is stage+mv via _bb_install_conf"
else
    fail "0.0.44b W16/V10: wsl.conf replace is stage+mv via _bb_install_conf"
fi
if live_src "$UPDATE_CORE" | grep -qF '_ic_keep=$(grep -v -e '"'"'^VERSION='"'"' -e '"'"'^OPENCODE_GROUP='"'"' -e '"'"'^KIT_CHANNEL='"'"'' &&
    live_src "$UPDATE_CORE" | grep -qF '-e '"'"'^DDEV_VERSION='"'"' "$CONFDIR/install.conf" 2>/dev/null) || _ic_rc=$?' &&
    live_src "$UPDATE_CORE" | grep -qF '_tmp_track "$_INSTALL_CONF_TMP"' &&
    live_src "$UPDATE_CORE" | grep -qF 'mv -f "$_INSTALL_CONF_TMP" "$CONFDIR/install.conf"'; then
    pass "0.0.39h F4/F6: update.sh install.conf rewrite is narrowed + atomic (temp + mv)"
else
    fail "0.0.39h F4/F6: update.sh install.conf rewrite is narrowed + atomic (temp + mv)"
fi
if live_src "$CONFIG" | grep -qF '_ucb_keep=$(grep -v' &&
    live_src "$CONFIG" | grep -qF 'mv -f "$_ucb_tmp" "$INSTALL_CONF"' &&
    live_src "$CONFIG" | grep -qF 'mv -f "$_udd_tmp" "$INSTALL_CONF"'; then
    pass "0.0.39h F4/F6: config.sh conf rewrites are narrowed + atomic (class sweep)"
else
    fail "0.0.39h F4/F6: config.sh conf rewrites are narrowed + atomic (class sweep)"
fi

# --- 4. ensure_local_file (C4) ----------------------------------------------------
# Extracted from update.sh (the CLI runs its main on source), with a
# PATH-stubbed curl: a failed or EMPTY fetch must abort with no partial
# file at FILES_ROOT — the temp-then-mv contract.

BIN="$WORK/bin"
mkdir -p "$BIN"
printf '#!/bin/sh\nout=""\nprev=""\nfor a in "$@"; do\n  [ "$prev" = "-o" ] && out="$a"\n  prev="$a"\ndone\ncase "$CURL_STUB" in\n  fail) exit 1 ;;\n  empty) : > "$out" ;;\n  *) printf "KIT FILE CONTENT\\n" > "$out" ;;\nesac\n' >"$BIN/curl"
chmod +x "$BIN/curl"

eval "$(extract_func "$UPDATE" ensure_local_file)"
FILES_ROOT="$WORK/fr"
KIT_BASE_URL="https://example.invalid"
_tmp_track() { :; } # scratch-registry stub (update.sh's real one is a no-op here)

mkdir -p "$FILES_ROOT"
printf 'PRESENT\n' >"$WORK/fr/present.txt"
if (PATH="$BIN:$PATH" ensure_local_file "present.txt"); then
    pass "ensure_local_file: present file is a no-op"
else
    fail "ensure_local_file: present file is a no-op"
fi
assert_eq "ensure_local_file: present file untouched" "PRESENT" "$(cat "$WORK/fr/present.txt")"

if (PATH="$BIN:$PATH" CURL_STUB=ok ensure_local_file "new.txt"); then
    pass "ensure_local_file: sound fetch is deployed"
else
    fail "ensure_local_file: sound fetch is deployed"
fi
assert_eq "ensure_local_file: fetched content in place" "KIT FILE CONTENT" "$(cat "$WORK/fr/new.txt" 2>/dev/null)"

if (PATH="$BIN:$PATH" CURL_STUB=fail ensure_local_file "fail.txt" 2>/dev/null); then
    fail "ensure_local_file: failed fetch aborts"
else
    pass "ensure_local_file: failed fetch aborts"
fi
check "ensure_local_file: no partial file after failed fetch" test ! -e "$WORK/fr/fail.txt"

if (PATH="$BIN:$PATH" CURL_STUB=empty ensure_local_file "empty.txt" 2>/dev/null); then
    fail "ensure_local_file: empty-body fetch aborts (refuse-empty guard)"
else
    pass "ensure_local_file: empty-body fetch aborts (refuse-empty guard)"
fi
check "ensure_local_file: no empty file deployed" test ! -e "$WORK/fr/empty.txt"

# --- 5. wiring (C5 + the shipped lists) --------------------------------------------

if live_src "$INSTALL_CORE" | grep -qF '_INSTALL_CONF_TMP=' &&
    live_src "$INSTALL_CORE" | grep -qF 'mv -f "$_INSTALL_CONF_TMP"'; then
    pass "C5: install.conf stamp written via temp + mv"
else
    fail "C5: install.conf stamp written via temp + mv"
fi
check_live "wiring: install.sh fetch list carries staged-write.sh" "$INSTALL" \
    -qF 'opencode-permissions-kit-lib/sh/staged-write.sh \'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/sh/staged-write.sh 644' &&
    live_src "$INSTALL_CORE" | grep -qF 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "wiring: install.sh deploys staged-write.sh (lib_deploy manifest)"
else
    fail "wiring: install.sh deploys staged-write.sh (lib_deploy manifest)"
fi
check_live "wiring: update.sh KIT_FILES carries staged-write.sh" "$UPDATE" \
    -qF 'opencode-permissions-kit-lib/sh/staged-write.sh \'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/sh/staged-write.sh 644' &&
    live_src "$UPDATE_CORE" | grep -qF 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "wiring: update.sh deploys staged-write.sh (lib_deploy manifest)"
else
    fail "wiring: update.sh deploys staged-write.sh (lib_deploy manifest)"
fi
check_live "wiring: config.sh sources staged-write.sh" "$CONFIG" \
    -qF 'for cand in "$SCRIPT_DIR/../sh/staged-write.sh" "$LIBDIR/sh/staged-write.sh"'
check_live "wiring: update.sh tui.json write goes through staged_write" "$UPDATE_CORE" \
    -qF 'staged_write 664 "$OPENCODE_USER:$NEW_OPENCODE_GROUP" "$LIBDIR/tui/tui.json"'
# Comment-strip riders (#261, the #244 g W1 class) on the range counts:
# commented-out lines stop counting; full-line comments only (#244 h W6
# residual). Guarded counts (#260): the || true sits INSIDE the
# substitution so a zero-match grep -c cannot abort under set -e; the
# comparison legs carry the failure.
# (#285: the ! grep -q absence legs below stay RAW on purpose -- a
# commented forbidden construct SHOULD keep tripping; the absence
# carve-out in conventions.md "Source-counting pins".)
# #346 wave 3: the render sites moved to install-core.sh; the sed -i
# absence stays RAW on both files (#285 idiom below).
# Issue #372 I6 lowered the floor from 4 to 3: the user-authored-config
# replace arm no longer renders (a jsonc without kit marker and without
# a permission block is KEPT now) — definition + fresh-install +
# re-render calls remain.
_iac_n="$(live_src "$INSTALL_CORE" | grep -c '_oc_install_agent_config' || true)"
check "wiring: install.sh config writes go through staged_write (0.0.39h F8: offline-rendered, ONE write per branch; render sites: $_iac_n, need 3-9)" \
    sh -c '[ "$2" -ge 3 ] && [ "$2" -le 9 ] && ! grep -q "sed -i .*opencode\.jsonc" "$1" && ! grep -q "sed -i .*opencode\.jsonc" "$3"' _ "$INSTALL_CORE" "$_iac_n" "$INSTALL"
_gca_n="$(live_src "$CONFIG" | grep -c 'staged_write 664' || true)"
# Mixed shape (0.0.39h F8): the presence leg rides live_src; the count
# guard and the ABSENCE legs stay bare (a commented-out forbidden sed -i
# SHOULD keep counting -- conventions.md "Source-counting pins").
if live_src "$CONFIG" | grep -qF '_gca_tmp' &&
    [ "$_gca_n" = 2 ] &&
    ! grep -qF 'sed -i '"'"'s|' "$CONFIG"; then
    pass "wiring: config.sh git_config_apply renders offline, ONE staged_write (0.0.39h F8; staged_write sites: $_gca_n of 2)"
else
    fail "wiring: config.sh git_config_apply renders offline, ONE staged_write (0.0.39h F8; staged_write sites: $_gca_n of 2)"
fi
# Issue #1167 (row 2, the mkcert source gate's backup twin): the
# backup arm read the agent config through a standing LEAF link — the
# chain gate above it walks the parents only, `sudo test -f` follows
# the leaf link, and staged_write's staging cp reads through it as
# root, landing the link target bytes in a 664 agent-readable backup
# (the leaf sits in the agent's own home: no whole-home opt-in needed).
# The leaf gate refuses the READ (backup skipped loud, toggle
# proceeds); the drive extracts the backup block and runs it with the
# real test operators (sudo passthrough) and a stubbed staged_write
# whose call is the asserted observable.
_GCA_W="$WORK/gca1167"
mkdir -p "$_GCA_W/agent/.config/opencode"
printf 'secret-config\n' >"$_GCA_W/victim.json"
ln -s "$_GCA_W/victim.json" "$_GCA_W/agent/.config/opencode/opencode.jsonc"
sed -n '/^    backup=""$/,/^    fi$/p' "$CONFIG" | sed 's/^    //' >"$_GCA_W/backup.sh"
if [ -s "$_GCA_W/backup.sh" ]; then
    pass "backup block extracted (#1167)"
else
    fail "backup block extraction failed (#1167)"
fi
_GCA_OUT=$(
    OPENCODE_USER=oc OPENCODE_GROUP=oc sh -c '
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        sudo() { "$@"; }
        staged_write() { echo "STAGED_WRITE: $*"; }
        target="$2"
        . "$1"
        printf "BACKUP=[%s]\n" "$backup"
    ' _ "$_GCA_W/backup.sh" "$_GCA_W/agent/.config/opencode/opencode.jsonc" 2>&1
)
if printf '%s\n' "$_GCA_OUT" | grep -qF 'warn: existing agent config' &&
    printf '%s\n' "$_GCA_OUT" | grep -qF 'is a symlink — backup skipped (user-managed link; the kit never reads through it)' &&
    printf '%s\n' "$_GCA_OUT" | grep -qF 'log: git-config backup skipped:' &&
    ! printf '%s\n' "$_GCA_OUT" | grep -qF 'STAGED_WRITE:' &&
    printf '%s\n' "$_GCA_OUT" | grep -qF 'BACKUP=[]' &&
    test -L "$_GCA_W/agent/.config/opencode/opencode.jsonc" &&
    test -f "$_GCA_W/victim.json"; then
    pass "leaf link: backup skipped loud, no privileged read, link and target untouched (#1167)"
else
    fail "planted-leaf backup arm (out=$_GCA_OUT) (#1167)"
fi
# Control: a regular config file still gets its timestamped backup
# through staged_write (the toggle data-safety path is unchanged).
_GCA_C_OUT=$(
    OPENCODE_USER=oc OPENCODE_GROUP=oc sh -c '
        ui_warn() { echo "warn: $*"; }
        log() { echo "log: $*"; }
        sudo() { "$@"; }
        staged_write() { echo "STAGED_WRITE: $*"; }
        target="$2"
        . "$1"
        printf "BACKUP=[%s]\n" "$backup"
    ' _ "$_GCA_W/backup.sh" "$_GCA_W/victim.json" 2>&1
)
if printf '%s\n' "$_GCA_C_OUT" | grep -qF 'STAGED_WRITE: 664 oc:oc' &&
    ! printf '%s\n' "$_GCA_C_OUT" | grep -qF 'is a symlink' &&
    printf '%s\n' "$_GCA_C_OUT" | grep -qF 'BACKUP=['"$_GCA_W"'/victim.json.bak-'; then
    pass "control: a regular config file is still backed up through staged_write (#1167)"
else
    fail "regular-file backup control (out=$_GCA_C_OUT) (#1167)"
fi
OPK="$REPO/files/opencode-permissions-kit-lib/bin/opk"
# The handover arm's logic lives in sh/handover-core.sh since the #415
# ride-along extraction — the F10/F4 pins follow the movement (the
# dispatcher keeps only the resolver + pairing guard).
HOCORE_SW="$REPO/files/opencode-permissions-kit-lib/sh/handover-core.sh"
if live_src "$HOCORE_SW" | grep -qF '[ -L "$_ho_a" ]' &&
    live_src "$HOCORE_SW" | grep -qF '[ ! -L "$_ho_a" ]'; then
    pass "0.0.39h F10: opk handover refuses symlinked operands + rechecks between the ops"
else
    fail "0.0.39h F10: opk handover refuses symlinked operands + rechecks between the ops"
fi
check_live "0.0.39i F4: opk handover --dry-run previews the symlink refuse" "$HOCORE_SW" -qF "would refuse"
# #675 a M1 (the #661 P2 class swept to the opk.json readers): the
# inline policy reader reads utf-8-sig — a BOM'd hand-edited opk.json
# parses instead of exiting rc 1 that the caller misreads as "unreadable
# opk.json". Source-shape pin only: the reader is INLINE (no extractable
# function), and driving the full handover flow for one decode tolerance
# exceeds the LOW-pin budget (conventions.md "Pin-cost budget"); the
# doctor twin carries the behavioral pin (test-doctor.sh, BOM'd fixture).
check_live "#675 a M1: handover opk.json reader reads utf-8-sig (BOM)" "$HOCORE_SW" \
    -qF 'encoding="utf-8-sig"'
check_absent "0.0.39h F12: no 1;33 color definition remains repo-wide (files/)" \
    "$REPO/files" -rq "1;33"

# --- 6. agent_home_sane (0.0.39h F1/F2) ---------------------------------------------
# The walker asserts every component of a path below the agent home
# (OPK_AGENT_HOME overrides the base for this unprivileged run).
AH="$WORK/ah"
mkdir -p "$AH/oc/.config/opencode" "$AH/other"
ln -s "$AH/other" "$AH/oc/linked"
if (. "$STAGEDWRITE" && OPK_AGENT_HOME="$AH/oc" agent_home_sane oc "$AH/oc/.config/opencode"); then
    pass "walker: clean chain passes silently"
else
    fail "walker: clean chain passes silently"
fi
if OPK_AGENT_HOME="$AH/oc" sh -c '. "$1" && agent_home_sane oc "$2/oc/linked/x"' _ "$STAGEDWRITE" "$AH" 2>/dev/null; then
    fail "walker: linked intermediate component trips"
else
    pass "walker: linked intermediate component trips"
fi
if OPK_AGENT_HOME="$AH/oc" sh -c '. "$1" && agent_home_sane oc "$2/oc/linked"' _ "$STAGEDWRITE" "$AH" 2>/dev/null; then
    fail "walker: linked leaf trips"
else
    pass "walker: linked leaf trips"
fi
if (. "$STAGEDWRITE" && OPK_AGENT_HOME="$AH/oc" agent_home_sane oc "$AH/other/x"); then
    pass "walker: path outside the agent home passes"
else
    fail "walker: path outside the agent home passes"
fi
if (. "$STAGEDWRITE" && OPK_AGENT_HOME="$AH/oc" agent_home_sane oc "$AH/oc"); then
    pass "walker: the home itself passes"
else
    fail "walker: the home itself passes"
fi

# --- 6a. '..' segments refuse outright (#965 S5) ------------------------------------
# The walk tests literal components, so a '..' segment classified as
# agent-home-sane — '/home/<oc>/../<victim>' passed the gate silently and a
# future conf-derived caller would have bypassed it. Both segment positions
# (intermediate and final) refuse rc 1 with the loud skip line; a '.'-led
# control stays clean (the refusal names '..', not dot segments).
_ahs_dd_err="$WORK/ah-dotdot.txt"
if OPK_AGENT_HOME="$AH/oc" sh -c '. "$1" && agent_home_sane oc "$2/oc/../victim"' \
    _ "$STAGEDWRITE" "$AH" 2>"$_ahs_dd_err"; then
    fail "walker: '..' intermediate segment must refuse (#965 S5)"
else
    pass "walker: '..' intermediate segment refuses (#965 S5)"
fi
check "walker: the '..' refusal names the segment and the skip (loud, stderr)" \
    grep -qF "is a '..' segment inside the agent home" "$_ahs_dd_err"
if OPK_AGENT_HOME="$AH/oc" sh -c '. "$1" && agent_home_sane oc "$2/oc/x/.."' \
    _ "$STAGEDWRITE" "$AH" 2>/dev/null; then
    fail "walker: '..' final segment must refuse (#965 S5)"
else
    pass "walker: '..' final segment refuses (#965 S5)"
fi
if (. "$STAGEDWRITE" && OPK_AGENT_HOME="$AH/oc" agent_home_sane oc "$AH/oc/../oc/real"); then
    fail "walker: '..' directly behind the base must refuse (#965 S5)"
else
    pass "walker: '..' directly behind the base refuses (#965 S5)"
fi

# --- 6b. dev_home_sane (issue #960) --------------------------------------------------
# The developer-side twin: the same walk, but the base is passed
# explicitly — DEV_HOME/DEFAULT_HOME come from getent and need not live
# under /home. Fixtures on the fictional dev-home prefix; the walker
# runs as this suite's unprivileged user ([ -L ] checks only).
DH="$WORK/dh"
mkdir -p "$DH/dev/.config/opencode/themes" "$DH/elsewhere"
ln -s "$DH/elsewhere" "$DH/dev/linked"
if (. "$STAGEDWRITE" && dev_home_sane "$DH/dev" "$DH/dev/.config/opencode"); then
    pass "dev walker: clean chain passes silently"
else
    fail "dev walker: clean chain passes silently"
fi
_dhs_err="$WORK/dh-warn.txt"
if sh -c '. "$1" && dev_home_sane "$2" "$2/dev/linked/x"' _ "$STAGEDWRITE" "$DH" 2>"$_dhs_err"; then
    fail "dev walker: linked intermediate component trips"
else
    pass "dev walker: linked intermediate component trips"
fi
check "dev walker: the WARNING leg names the planted link (loud, stderr)" \
    grep -qF "$DH/dev/linked is a symlink inside the developer home" "$_dhs_err"
if sh -c '. "$1" && dev_home_sane "$2" "$2/dev/linked"' _ "$STAGEDWRITE" "$DH" 2>/dev/null; then
    fail "dev walker: linked leaf trips"
else
    pass "dev walker: linked leaf trips"
fi
if (. "$STAGEDWRITE" && dev_home_sane "$DH/dev" "$DH/elsewhere/x"); then
    pass "dev walker: path outside the dev home passes"
else
    fail "dev walker: path outside the dev home passes"
fi
if (. "$STAGEDWRITE" && dev_home_sane "$DH/dev" "$DH/dev"); then
    pass "dev walker: the dev home itself passes"
else
    fail "dev walker: the dev home itself passes"
fi
if (. "$STAGEDWRITE" && dev_home_sane "" "$DH/dev/.config/opencode"); then
    pass "dev walker: empty base no-ops (the legacy-stub/caller-gated shape)"
else
    fail "dev walker: empty base no-ops (the legacy-stub/caller-gated shape)"
fi

# --- 6c. dev walker '..' refusal (#965 S5, the agent twin's sweep) ------------------
# Same literal-component gap, same refusal: the twin gets its own pins so a
# one-sided regression cannot hide behind the sibling.
if sh -c '. "$1" && dev_home_sane "$2" "$2/dev/../victim"' _ "$STAGEDWRITE" "$DH" 2>/dev/null; then
    fail "dev walker: '..' intermediate segment must refuse (#965 S5)"
else
    pass "dev walker: '..' intermediate segment refuses (#965 S5)"
fi
if sh -c '. "$1" && dev_home_sane "$2" "$2/dev/x/.."' _ "$STAGEDWRITE" "$DH" 2>/dev/null; then
    fail "dev walker: '..' final segment must refuse (#965 S5)"
else
    pass "dev walker: '..' final segment refuses (#965 S5)"
fi
_dhs_dd_err="$WORK/dh-dotdot.txt"
if sh -c '. "$1" && dev_home_sane "$2" "$2/dev/../dev/real"' _ "$STAGEDWRITE" "$DH" 2>"$_dhs_dd_err"; then
    fail "dev walker: '..' directly behind the base must refuse (#965 S5)"
else
    pass "dev walker: '..' directly behind the base refuses (#965 S5)"
fi
check "dev walker: the '..' refusal names the segment and the skip (loud, stderr)" \
    grep -qF "is a '..' segment inside the developer home" "$_dhs_dd_err"

# --- 7. wiring: the 0.0.39h gates ----------------------------------------------
UNINSTALL="$REPO/files/opencode-permissions-kit-lib/management/uninstall.sh"
check_live "gates: install.sh ~/.ddev operand gate" "$INSTALL_CORE" \
    -qF 'agent_home_sane "$OPENCODE_USER" "/home/$OPENCODE_USER/.ddev"'
_ahg_n="$(live_src "$INSTALL_CORE" | grep -c 'agent_home_sane "$OPENCODE_USER" /home/opencode/' || true)"
if [ "$_ahg_n" -ge 3 ] &&
    [ "$_ahg_n" -le 9 ]; then
    pass "gates: install.sh Step 8 operand gates (.config/.config/opencode/.agents; gate sites: $_ahg_n, need 3-9)"
else
    fail "gates: install.sh Step 8 operand gates (.config/.config/opencode/.agents; gate sites: $_ahg_n, need 3-9)"
fi
# 0.0.39i F1: the combined top-level mkdir is gone — every Step 8 mkdir
# runs INSIDE its operand gate (three per-operand mkdirs), so no root
# mkdir passes through a linked parent.
_mk8_n="$(live_src "$INSTALL_CORE" | grep -c 'sudo mkdir -p /home/opencode/' || true)"
# #1195 row 32 relabel: the pinned dimensions are absence (the combined
# top-level mkdir is gone) + the 3-9 count — the old wording claimed
# per-site NESTING ("sits inside the operand gates"), which neither leg
# discriminates and which a NR pin would fight (the site count is
# deliberately elastic); the threat model is covered behaviorally.
check "Step 8 has no combined top-level mkdir (0.0.39i F1; sudo mkdir -p /home/opencode/ sites: $_mk8_n, pinned 3-9)" \
    sh -c '! grep -qF "mkdir -p /home/opencode/.config/opencode /home/opencode/.agents" "$1" \
        && [ "$2" -ge 3 ] && [ "$2" -le 9 ]' _ "$INSTALL_CORE" "$_mk8_n"
# 0.0.39j F1: every Step 8 operand carries its own chown — gate 2's mkdir
# runs after gate 1's chown -R, so without its own chown the fresh-install
# leaf ends root-owned.
check_live "gates: install.sh Step 8 chowns every operand it creates (0.0.39j F1)" \
    "$INSTALL_CORE" -qF 'sudo chown -R "$OPENCODE_USER:$OPENCODE_GROUP" /home/opencode/.config/opencode'
check_live "gates: install.sh agents-migration operand gate" \
    "$INSTALL_CORE" -qF 'agent_home_sane "$OPENCODE_USER" "$_opk_dst"'
# 0.0.45e W1: the migration chmod walks run before the chown hand-over
# (walk while the copied-in entries are still dev-owned; chown-first is
# the scan-then-act window on re-installs over a live agent) — static
# line order inside _opk_migrate_one (defined indented inside Step 8a).
# The worker shape since #885 a A1: the chmod legs are the two
# `-exec sh -c` worker statements (the chmod rides inside the worker),
# so the order key is the d-leg's statement line.
_mig_blk="$(sed -n '/^    _opk_migrate_one() {/,/^    }$/p' "$INSTALL_CORE" | sed 's/^[[:space:]]*#.*$//')"
_mig_chmod="$(printf '%s\n' "$_mig_blk" | grep -nF 'find "$_opk_dst" -type d -exec sh -c' | cut -d: -f1)"
_mig_chown="$(printf '%s\n' "$_mig_blk" | grep -nF 'chown -h -R "$OPENCODE_USER:$OPENCODE_GROUP" -- "$_opk_dst"' | cut -d: -f1)"
if [ -n "$_mig_chmod" ] && [ -n "$_mig_chown" ] && [ "$_mig_chmod" -lt "$_mig_chown" ]; then
    pass "gates: install.sh agents migration chmods before chown -R (W1)"
else
    fail "gates: install.sh agents migration order violated (W1: chmod=$_mig_chmod chown=$_mig_chown)"
fi
check_live "gates: install.sh mkcert chain gate" "$INSTALL_CORE" \
    -qF 'agent_home_sane "$OPENCODE_USER" "$caroot"'
# split legs (#346 wave 3): the chain gates live in do_deploy_phase
# (install-core.sh), the kit_source stays in the entry's bootstrap.
if live_src "$INSTALL_CORE" | grep -q 'agent_home_sane "$OPENCODE_USER" /home/opencode/.config/opencode' &&
    live_src "$INSTALL_CORE" | grep -qF 'agent_home_sane "$OPENCODE_USER" "$OC_TUI_DIR"' &&
    live_src "$INSTALL" | grep -qF 'kit_source "$SCRIPT_DIR/opencode-permissions-kit-lib/sh/tui-plugin.sh"'; then
    pass "gates: install.sh agent-config + tui + plugin chain gates"
else
    fail "gates: install.sh agent-config + tui + plugin chain gates"
fi
check_live "gates: update.sh sources staged-write.sh early + walker fallback" "$UPDATE" \
    -qF 'command -v agent_home_sane >/dev/null 2>&1 || agent_home_sane() {'
check_live "gates: update.sh agent walker fallback fails closed loud (#1011, the install idiom)" "$UPDATE" \
    -qF 'error: agent_home_sane unavailable (staged-write.sh incomplete)'
check_live "gates: update.sh dev walker fallback fails closed loud (#1011, the install idiom)" "$UPDATE" \
    -qF 'error: dev_home_sane unavailable (staged-write.sh incomplete)'
check_live "gates: install.sh dev walker stub fails closed (#960)" "$INSTALL" \
    -qF 'command -v dev_home_sane >/dev/null 2>&1 || dev_home_sane() {'
check_live "gates: tui-plugin dev-entry chain gate (#960)" "$TUIPLUGIN" \
    -qF 'dev_home_sane "$_tp_dev_home" "$_tp_user_dir"'
check_live "gates: tui-plugin dev-entry skip row names the developer-home chain (#960)" "$TUIPLUGIN" \
    -qF 'symlink in the developer-home chain to $_tp_user_dir'
# pr-00977 a S2: BOTH skip rows (agent + dev gate) carry the remediation
# clause — the fail-closed install stub makes the dev row's
# gate-unavailable arm reachable, so the clause is not optional there.
_tpfc_n="$(live_src "$TUIPLUGIN" | grep -oF 'staged-write.sh incomplete — fix: sudo opk update' | wc -l | tr -d ' ')"
check "tui-plugin: agent + dev skip rows both carry the fix hint (hint rows: ${_tpfc_n:-0}, need exactly 2) (#977 a S2)" \
    [ "${_tpfc_n:-0}" -eq 2 ]
if live_src "$UPDATE_CORE" | grep -qF 'agent_home_sane "$OPENCODE_USER" "$OC_TUI_DIR"' &&
    live_src "$UPDATE" | grep -qF 'sh/tui-plugin.sh' &&
    live_src "$TUIPLUGIN" | grep -qF 'agent_home_sane "$_tp_oc_user" "$_tp_user_dir"'; then
    pass "gates: update.sh sync_tui_registration + tui.json chain gates"
else
    fail "gates: update.sh sync_tui_registration + tui.json chain gates"
fi
check_live "gates: config.sh git_config_apply chain gate" "$CONFIG" \
    -qF 'agent_home_sane "$OPENCODE_USER" "$(dirname "$target")"'
check_live "gates: uninstall.sh plugin-removal chain gate" \
    "$REPO/files/opencode-permissions-kit-lib/sh/uninstall-core.sh" \
    -qF 'agent_home_sane "$OPENCODE_USER" "$_un_dir"'
check_live "0.0.39h F3: staged-write.sh refuses a directory destination" "$STAGEDWRITE" \
    -qF 'destination '"'"'$_sw_dst_show'"'"' is a directory'
# (#1075 pr 2 consumer update: the refusal row renders the display twin
# $_sw_dst_show now — the pin greps the twin spelling of the same row.)

# --- 5c. deny-all deploys ride staged_write (#482 F19, install + update twin) ------
# Real drives of both write sites' [ ! -f ] blocks (the gate + the write
# the finding is about): each must deploy the REAL template with content
# + mode 664 through the section-1 staged_write (stage+mv — a mid-write
# kill can no longer strand a truncated deny-all that the only-if-absent
# gate then reads as existing), and the install gate must leave an
# existing file untouched (the never-heals contract the finding rides
# on). Owner legs ride a self-chown (unprivileged chown-to-self is the
# verified no-op success; a foreign owner would EPERM the drive).
_F19W="$WORK/f19"
mkdir -p "$_F19W/stage" "$_F19W/i-home/.config/opencode" "$_F19W/u-home/.config/opencode"
_f19_tmpl="$REPO/files/opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc"
_f19_iblock="$(sed -n '/if \[ ! -f "$DEFAULT_OC_CONF" \]; then/,/^    fi$/p' "$INSTALL_CORE")"
_f19_ublock="$(sed -n '/if \[ ! -f "$DEFAULT_OC_CONF" \]; then/,/^        fi$/p' "$UPDATE_CORE")"
if [ -n "$_f19_iblock" ] && [ -n "$_f19_ublock" ]; then
    pass "deny-all blocks extractable, install + update twin (#482 F19)"
    _f19_i_rc=0
    _f19_i_out=$(
        sh -c '
            DEFAULT_OC_CONF="$1/i-home/.config/opencode/opencode.jsonc"
            DEFAULT_USER="$2"
            OPENCODE_GROUP="$3"
            SCRIPT_DIR="$4"
            SW_SUDO=""
            SW_STAGE_DIR="$1/stage"
            ui_success() { echo "success: $*"; }
            log() { echo "log: $*"; }
            . "$5"
            eval "$6"
        ' _ "$_F19W" "$(id -un)" "$(id -gn)" "$REPO/files" "$STAGEDWRITE" "$_f19_iblock"
    ) || _f19_i_rc=$?
    if [ "$_f19_i_rc" -eq 0 ] &&
        [ "$(cat "$_F19W/i-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = "$(cat "$_f19_tmpl")" ] &&
        [ "$(stat -c %a "$_F19W/i-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = 664 ] &&
        [ -z "$(ls -A "$_F19W/stage" 2>/dev/null)" ]; then
        pass "install deny-all: real template via staged_write, mode 664, no staging leftovers (#482 F19)"
    else
        fail "install deny-all staged_write deploy (rc=$_f19_i_rc) (#482 F19)"
    fi
    printf 'USER-OWNED-SENTINEL\n' >"$_F19W/i-home/.config/opencode/opencode.jsonc"
    sh -c '
        DEFAULT_OC_CONF="$1/i-home/.config/opencode/opencode.jsonc"
        DEFAULT_USER="$2"
        OPENCODE_GROUP="$3"
        SCRIPT_DIR="$4"
        SW_SUDO=""
        SW_STAGE_DIR="$1/stage"
        ui_success() { :; }
        . "$5"
        eval "$6"
    ' _ "$_F19W" "$(id -un)" "$(id -gn)" "$REPO/files" "$STAGEDWRITE" "$_f19_iblock"
    if [ "$(cat "$_F19W/i-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = "USER-OWNED-SENTINEL" ]; then
        pass "install deny-all gate: existing config left untouched (#482 F19)"
    else
        fail "install deny-all gate must not overwrite an existing config (#482 F19)"
    fi
    _f19_u_rc=0
    _f19_u_out=$(
        sh -c '
            sudo() { "$@"; }
            DEFAULT_OC_CONF="$1/u-home/.config/opencode/opencode.jsonc"
            DEFAULT_USER="$2"
            NEW_OPENCODE_GROUP="$3"
            FILES_ROOT="$4"
            SW_SUDO=""
            SW_STAGE_DIR="$1/stage"
            ui_success() { echo "success: $*"; }
            ui_detail() { echo "detail: $*"; }
            log() { echo "log: $*"; }
            . "$5"
            eval "$6"
        ' _ "$_F19W" "$(id -un)" "$(id -gn)" "$REPO/files" "$STAGEDWRITE" "$_f19_ublock"
    ) || _f19_u_rc=$?
    if [ "$_f19_u_rc" -eq 0 ] &&
        [ "$(cat "$_F19W/u-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = "$(cat "$_f19_tmpl")" ] &&
        [ "$(stat -c %a "$_F19W/u-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = 664 ]; then
        pass "update twin: real template via staged_write, mode 664 (#482 F19)"
    else
        fail "update deny-all staged_write deploy (rc=$_f19_u_rc out=$_f19_u_out) (#482 F19)"
    fi
    # #570 review a C1 — the update block's else branch: a kit-owned
    # stale shape (byte-identical to a previously SHIPPED template) heals
    # with backup; a user-edited config matches no known hash and stays
    # untouched. The stale bytes come from a COMMITTED fixture (the
    # historical pre-#570 template blob, sha256 3023ff29…), not a
    # `git show <sha>` history lookup — CI checkouts are depth-1 and the
    # lookup broke every CI lane deterministically (round b S1).
    _f19_stale="$REPO/tests/e2e/fixtures/opencode-deny-all-pre570.jsonc"
    if [ -s "$_f19_stale" ]; then
        mkdir -p "$_F19W/h-home/.config/opencode"
        cp "$_f19_stale" "$_F19W/h-home/.config/opencode/opencode.jsonc"
        _f19_h_rc=0
        _f19_h_out=$(
            sh -c '
                sudo() { "$@"; }
                DEFAULT_OC_CONF="$1/h-home/.config/opencode/opencode.jsonc"
                DEFAULT_USER="$2"
                NEW_OPENCODE_GROUP="$3"
                FILES_ROOT="$4"
                SW_SUDO=""
                SW_STAGE_DIR="$1/stage"
                ui_success() { echo "success: $*"; }
                ui_detail() { echo "detail: $*"; }
                ui_warn() { echo "warn: $*"; }
                log() { echo "log: $*"; }
                . "$5"
                eval "$6"
            ' _ "$_F19W" "$(id -un)" "$(id -gn)" "$REPO/files" "$STAGEDWRITE" "$_f19_ublock"
        ) || _f19_h_rc=$?
        if [ "$_f19_h_rc" -eq 0 ] &&
            [ "$(cat "$_F19W/h-home/.config/opencode/opencode.jsonc" 2>/dev/null)" = "$(cat "$_f19_tmpl")" ] &&
            [ -n "$(ls "$_F19W/h-home/.config/opencode/"opencode.jsonc_BAK_* 2>/dev/null)" ] &&
            printf '%s' "$_f19_h_out" | grep -q "healed"; then
            pass "update heal: stale kit shape healed, backup kept (#570 a C1)"
        else
            fail "update heal of a stale kit shape (rc=$_f19_h_rc out=$_f19_h_out) (#570 a C1)"
        fi
        # user-edited config: current template + a custom note — hash
        # matches no shipped shape, the file must stay untouched.
        cat "$_f19_tmpl" >"$_F19W/h-home/.config/opencode/opencode.jsonc"
        printf '// my custom note\n' >>"$_F19W/h-home/.config/opencode/opencode.jsonc"
        rm -f "${_F19W:?}"/h-home/.config/opencode/opencode.jsonc_BAK_* 2>/dev/null || true
        sh -c '
            sudo() { "$@"; }
            DEFAULT_OC_CONF="$1/h-home/.config/opencode/opencode.jsonc"
            DEFAULT_USER="$2"
            NEW_OPENCODE_GROUP="$3"
            FILES_ROOT="$4"
            SW_SUDO=""
            SW_STAGE_DIR="$1/stage"
            ui_success() { :; }
            ui_detail() { :; }
            ui_warn() { :; }
            . "$5"
            eval "$6"
        ' _ "$_F19W" "$(id -un)" "$(id -gn)" "$REPO/files" "$STAGEDWRITE" "$_f19_ublock"
        if grep -q "my custom note" "$_F19W/h-home/.config/opencode/opencode.jsonc" 2>/dev/null &&
            [ -z "$(ls "$_F19W/h-home/.config/opencode/"opencode.jsonc_BAK_* 2>/dev/null)" ]; then
            pass "update heal leaves user-edited configs untouched (#570 a C1)"
        else
            fail "update heal touched a user-edited config (#570 a C1)"
        fi
    else
        fail "stale-shape fixture unavailable (tests/e2e/fixtures/opencode-deny-all-pre570.jsonc) — heal arms not driven (#570 a C1 / b S1)"
    fi
else
    fail "deny-all blocks extractable, install + update twin (#482 F19)"
fi
# #482 F19 sweep: the projects.conf CREATE at install rides the same
# temp+mv shape as config.sh's atomic rewrite of the same file (the
# install.conf stamp C5 pin above is the neighboring idiom).
if live_src "$INSTALL_CORE" | grep -qF '_PRJ_CONF_TMP=' &&
    live_src "$INSTALL_CORE" | grep -qF 'mv -f "$_PRJ_CONF_TMP"' &&
    ! grep -qF 'sudo tee /etc/opencode-permissions-kit/projects.conf' "$INSTALL_CORE"; then
    pass "#482 F19 sweep: projects.conf create is temp + mv (config.sh twin shape)"
else
    fail "#482 F19 sweep: projects.conf create must be atomic (temp + mv)"
fi
# Real drive of the extracted block (#497 a S3 — presence-only pins
# were the finding): the block must land the root list through the
# staged temp and flip projects.conf via mv — no direct write to the
# live name, no temp residue. /etc/opencode-permissions-kit is
# rewritten to scratch (the F17 opk-twin pin's idiom); sudo passes
# through, _tmp_track records.
_F19P="$WORK/f19p"
mkdir -p "$_F19P/etc"
_f19p_block="$(sed -n '/#482 F19 sweep, config.sh/,/Project roots: /p' "$INSTALL_CORE" |
    sed "s|/etc/opencode-permissions-kit|$_F19P/etc|g")"
# (#902 sweep re-anchor: the staging chain's tee/mv arms are observed now —
# each carries a shfmt-multiline `|| { … }` failure arm, so the cut runs to
# the echo line AFTER the chain to keep the fragment balanced. The pre-#902
# /sudo mv -f/ anchor stranded the trailing `||` and failed the eval loud.)
# Sandbox guard (#497 b B1; widened to ALL absolute-path operands by
# #497 c M2 — the quoted-only grep could not see the block's own
# unquoted mv-target style). The pass below claims "sandboxed" — pin
# it: the sed rewrite is verified, not trusted. Future drift adding any
# other real path to the block (quoted or not) makes the drive skip
# loud instead of writing outside its scratch (a confusing red as the
# non-root suite user, a silent out-of-scratch write in any as-root
# run). /dev/null is scanned-out by the scanner; the block carries no
# other non-scratch operands today.
_f19p_leak="$(abs_path_leaks "$_f19p_block" "$_F19P")"
if [ -n "$_f19p_block" ] && [ -z "$_f19p_leak" ]; then
    pass "projects.conf block extractable + sandboxed, every absolute path scratch-prefixed (#482 F19, #497 a S3, #497 b B1, #497 c M2)"
    _f19p_rc=0
    _f19p_out=$(
        sh -c '
            sudo() { "$@"; }
            _tmp_track() { echo "TRACK $1" >&2; }
            log() { echo "log: $*"; }
            PROJECTS_ROOTS="root-a root-b"
            eval "$1"
        ' _ "$_f19p_block" 2>&1
    ) || _f19p_rc=$?
    if [ "$_f19p_rc" -eq 0 ] &&
        [ "$(cat "$_F19P/etc/projects.conf" 2>/dev/null)" = "root-a
root-b" ] &&
        [ "$(ls -A "$_F19P/etc" 2>/dev/null)" = "projects.conf" ] &&
        printf '%s' "$_f19p_out" | grep -qF "TRACK $_F19P/etc/projects.conf.opk-new."; then
        pass "projects.conf drive: staged temp + mv flip, no residue, temp tracked (#482 F19, #497 a S3)"
    else
        fail "projects.conf drive (rc=$_f19p_rc out=$_f19p_out ls=$(ls -A "$_F19P/etc" 2>/dev/null)) (#497 a S3)"
    fi
else
    fail "projects.conf block extraction/sandbox (empty or unrewritten absolute path:$_f19p_leak) (#482 F19, #497 a S3, #497 b B1)"
fi

# W2 (#1035): a DIRECTORY swapped onto the projects.conf name refuses
# loud BEFORE staging — GNU mv relocates the twin INSIDE the dir, rc 0,
# the flip "succeeds" with no conf at the name and the failure arm
# never fires. The gate rides inside the cut, so the green drive above
# exercised its pass-through (dir absent). Planted leg: the refusal
# fires, the dir stays, and no TRACK row proves nothing was staged —
# the gate sits before the temp registration, the first staging op.
if [ -n "$_f19p_block" ] && [ -z "$_f19p_leak" ]; then
    rm -f "${_F19P:?}/etc/projects.conf"
    mkdir -p "$_F19P/etc/projects.conf"
    _f19pd_rc=0
    _f19pd_out=$(
        sh -c '
            sudo() { "$@"; }
            _tmp_track() { echo "TRACK $1" >&2; }
            log() { echo "log: $*"; }
            PROJECTS_ROOTS="root-a root-b"
            eval "$1"
        ' _ "$_f19p_block" 2>&1
    ) || _f19pd_rc=$?
    if [ "$_f19pd_rc" -ne 0 ] &&
        printf '%s' "$_f19pd_out" | grep -qF "$_F19P/etc/projects.conf is a directory — cannot write it" &&
        [ -d "$_F19P/etc/projects.conf" ] &&
        [ -z "$(find "$_F19P/etc/projects.conf" -mindepth 1 -print -quit 2>/dev/null)" ] &&
        ! printf '%s' "$_f19pd_out" | grep -qF 'TRACK'; then
        pass "projects.conf: a directory at the conf name refuses loud before staging (#1035 W2)"
    else
        fail "projects.conf planted-directory arm (rc=$_f19pd_rc out=$_f19pd_out) (#1035 W2)"
    fi
fi

# Sandbox scanner firing pin (#497 c M3): the SAME scanner the drive
# guards gate on stays exercised in-suite — a synthetic foreign
# absolute path must surface as a leak (leak arm) and a scratch-bound
# block must scan clean (clean arm). A broken scanner (dropped leak
# accumulation, inverted pattern) fails one of the two arms loud.
_apl_probe="$(abs_path_leaks 'echo probe | sudo tee "/var/apl-probe/f" >/dev/null' /nonexistent-apl-prefix)"
_apl_clean="$(abs_path_leaks 'mv -f "$t" /tmp/apl-allowed/f ; echo x >/dev/null' /tmp/apl-allowed)"
if printf '%s' "$_apl_probe" | grep -qF '/var/apl-probe/f' && [ -z "$_apl_clean" ]; then
    pass "sandbox scanner: foreign absolute path flagged, scratch-bound block clean (#497 c M3)"
else
    fail "sandbox scanner pin (leak=$_apl_probe clean=$_apl_clean) (#497 c M3)"
fi

# --- #479 a F18 sweep: staged_write's mktemp failure names the write ----
# The shared primitive's raw `|| return 1` aborted callers (set -eu)
# with only mktemp's own diagnostic — same class as install-core's
# agent-config site. A dead stage dir must name the interrupted deploy.
SW_RC=0
# stderr-only capture (round a S1 fix — see 1d in the 1a-1f section):
# the mktemp row renders on stderr; pinning it there sees a channel drift.
SW_OUT="$(SW_SUDO="" SW_STAGE_DIR="$WORK/no-such-stage-f18" sh -c '
    . "$1"
    staged_write 644 "$(id -un):$(id -gn)" /dev/null "$2/nonexistent-dst"
' _ "$STAGEDWRITE" "$WORK" 2>&1 1>/dev/null)" || SW_RC=$?
if [ "$SW_RC" -eq 1 ] &&
    printf '%s' "$SW_OUT" | grep -qF 'staged_write mktemp failed' &&
    printf '%s' "$SW_OUT" | grep -qF 'NOT applied'; then
    pass "staged_write mktemp failure names the interrupted deploy (#479 a F18 sweep)"
else
    fail "staged_write mktemp failure must name the deploy (rc=$SW_RC out=$SW_OUT) (#479 a F18 sweep)"
fi

# --- #1075 pr 2: staged_write's own refusals render the destination twin ------
# $_sw_dst carries getent-derived homes (DEFAULT_HOME joins) — the A4
# charset strip (path-shaped, pr-01066 a A4). Distinct from the already-
# converted dev_home_sane walk rows. Both refusal rows driven REAL over an
# ESC-named destination, the F18 harness shape: the mktemp row via a dead
# stage dir, the directory row via an ESC-named destination directory. The
# mktemp-failure drive's capture is the refusal row only; the
# directory-refusal drive's capture additionally carries the _tmp_track
# TRACK row (neither carries ESC — the absence legs stay sound).
SW2_RC=0
SW2_DST="de$(printf '\033')st-nonexistent"
SW2_OUT="$(SW_SUDO="" SW_STAGE_DIR="$WORK/no-such-stage-p2" sh -c '
    . "$1"
    staged_write 644 "$(id -un):$(id -gn)" /dev/null "$2/$3"
' _ "$STAGEDWRITE" "$WORK" "$SW2_DST" 2>&1)" || SW2_RC=$?
if [ "$SW2_RC" -eq 1 ] &&
    printf '%s' "$SW2_OUT" | grep -qF 'staged_write mktemp failed' &&
    printf '%s' "$SW2_OUT" | grep -qF 'de?st-nonexistent NOT applied' &&
    ! printf '%s' "$SW2_OUT" | grep -q "$(printf '\033')"; then
    pass "mktemp-failure row: ESC-bearing destination renders the scrubbed twin (#1075 pr 2)"
else
    fail "mktemp-failure ESC scrub broken (rc=$SW2_RC out=$SW2_OUT) (#1075 pr 2)"
fi
mkdir -p "$WORK/de$(printf '\033')stdir"
SW3_RC=0
SW3_DST="de$(printf '\033')stdir"
SW3_OUT="$(SW_SUDO="" SW_STAGE_DIR="$WORK/stage-p2" sh -c '
    mkdir -p "$SW_STAGE_DIR"
    . "$1"
    printf staged >"$2/src-p2"
    staged_write 644 "$(id -un):$(id -gn)" "$2/src-p2" "$2/$3"
' _ "$STAGEDWRITE" "$WORK" "$SW3_DST" 2>&1)" || SW3_RC=$?
if [ "$SW3_RC" -eq 1 ] &&
    printf '%s' "$SW3_OUT" | grep -qF "error: staged_write: destination '$WORK/de?stdir' is a directory" &&
    ! printf '%s' "$SW3_OUT" | grep -q "$(printf '\033')"; then
    pass "directory-refusal row: ESC-bearing destination renders the scrubbed twin (#1075 pr 2)"
else
    fail "directory-refusal ESC scrub broken (rc=$SW3_RC out=$SW3_OUT) (#1075 pr 2)"
fi
check_live "staged_write arms the destination display twin (construct pin, #1075 pr 2)" \
    "$STAGEDWRITE" -Fq '_sw_dst_show="$(printf'
check_live "mktemp-failure row renders the twin (row pin, #1075 pr 2)" \
    "$STAGEDWRITE" -Fq 'deploy of $_sw_dst_show NOT applied'
check_live "directory-refusal row renders the twin (row pin, wrap-grepped; #1075 pr 2)" \
    "$STAGEDWRITE" -Fq "destination '\$_sw_dst_show' is a directory"

# --- #1076 pr 3: the dev_home_sane walk WARNING rows -------------------------
# Kit-computed walk base/operand (B, C0+DEL on the printf rows) —
# vacuous-today twins: construct pins; the row spellings carry row pins
# (the walk behavior itself is driven by the symlink-in-home legs above,
# whose clean-path renders stay byte-identical through the twins). The
# base twin is assigned twice (function entry + per-iteration re-derive
# after segment accumulation) — count pin 2.
_dhs_bn="$(live_src "$STAGEDWRITE" | grep -cF '_dhs_base_show="$(printf' || true)"
if [ "$_dhs_bn" = 2 ]; then
    pass "walk base twin assigned at entry + per iteration (count pin 2, #1076 pr 3)"
else
    fail "walk base twin assignments: $_dhs_bn of 2 present (#1076 pr 3)"
fi
check_live "walk operand twin assigned (construct pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq '_dhs_path_show="$(printf'
check_live "stage-seam twin assigned (construct pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq '_sw_stage_show="$(printf'
check_live "mktemp-guard row renders the stage-seam twin (row pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq 'is $_sw_stage_show writable'
check_live "dotdot-segment WARNING renders the twin (row pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq 'WARNING: $_dhs_base_show/../ is'
check_live "base-symlink WARNING renders the twin (row pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq 'WARNING: $_dhs_base_show is a symlink inside'
check_live "trailing-dotdot WARNING renders the twin (row pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq 'WARNING: $_dhs_base_show/.. is'
check_live "path-symlink WARNING renders the twin (row pin, #1076 pr 3)" \
    "$STAGEDWRITE" -Fq 'WARNING: $_dhs_path_show is a symlink inside'

# --- #1211/#1234: the failure-arm cleanup rms carry || true ------------------------
# The #1234 fold (the #1211 PR3 wave): staged_write's three failure
# arms' privileged cleanup rms are completed with || true — the #1232 d
# D2 form (the arm's named error row carries the failure; a sudo-level
# failure of the cleanup itself degrades to the skipped rm, never an
# unnamed abort under the callers' set -eu). Count pin: exactly 3
# completed shapes; absence pin: zero bare _sw_sudo rm-led cleanup
# lines remain.

# The discriminating probe (one per wave, the pr-1209 b C2 pin
# discipline): a stub SW_SUDO succeeds ONLY the mktemp call and fails
# every later privileged call with rc 127 (the #1234 missing-sudo
# trigger shape), so the staging arm is entered (cp fails), the named
# row renders, and the cleanup rm itself fails — the hazard the guard
# exists for. The drive runs in an explicit sh -c child (its own
# set -eu is substitution- and shell-independent, the pr-1281 round a
# F1 shape) and calls staged_write BARE: an if- or ||-consumed call
# suppresses errexit for the whole function body (the
# suppression-propagation shape — vacuous by the language's design,
# caught live by the S1 sabotage cycle). With the guard the child dies
# at the CALL carrying the arm's DESIGNED return 1; without one the
# failing rm kills it INSIDE the arm carrying the stub's 127 — the rc
# leg discriminates (the class contract is the designed return code,
# never rm's rc). The survivor assert proves the hazard was live (the
# rm really failed, the staged temp really stayed).
SWB1_STAGE="$WORK/stage-b1"
SWB1_SRC="$WORK/src/b1-src"
SWB1_DST="$WORK/dst/b1.json"
mkdir -p "$SWB1_STAGE" "$WORK/src" "$WORK/dst"
printf 'b1\n' >"$SWB1_SRC"
_sw_b1_rc=0
_sw_b1_out="$(SW_SUDO=_sw_b1_stub SW_STAGE_DIR="$SWB1_STAGE" \
    sh -c '
        set -eu
        _sw_b1_stub() {
            if [ "$1" = mktemp ]; then
                shift
                command mktemp "$@"
                return $?
            fi
            return 127
        }
        . "$1"
        staged_write 664 root:root "$2" "$3"
    ' _ "$STAGEDWRITE" "$SWB1_SRC" "$SWB1_DST" 2>&1)" || _sw_b1_rc=$?
if [ "$_sw_b1_rc" = 1 ] &&
    printf '%s\n' "$_sw_b1_out" | grep -qF 'staged_write staging failed (cp/chown/chmod)' &&
    [ -n "$(find "$SWB1_STAGE" -name '.opk-stage.*' -print -quit 2>/dev/null)" ]; then
    pass "staging arm: a failing cleanup rm still reaches the designed return 1 (#1234)"
else
    fail "staging arm died on a failing cleanup rm -- || true missing (#1234; rc=$_sw_b1_rc out=$_sw_b1_out)"
fi

_sw_c4="$(live_src "$STAGEDWRITE" | grep -cE '_sw_sudo rm -f "\$_sw_tmp" \|\| true$' || true)"
if [ "${_sw_c4:-0}" -eq 3 ]; then
    pass "staged_write: 3 completed cleanup arms (count pin, #1234)"
else
    fail "staged_write: cleanup-arm count drifted: ${_sw_c4:-0} of 3 (#1234)"
fi
_sw_c4b="$(live_src "$STAGEDWRITE" | grep -E '_sw_sudo rm -f "\$_sw_tmp"' | grep -cvE '\|\| true$' || true)"
if [ "${_sw_c4b:-0}" -eq 0 ]; then
    pass "staged_write: no bare cleanup arm remains (absence pin, #1234)"
else
    fail "staged_write: bare cleanup arms remain: ${_sw_c4b:-0} (#1234)"
fi

# --- summary -----------------------------------------------------------------------

suite_done "staged-write / handover gate tests"
