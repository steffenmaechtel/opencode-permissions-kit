#!/bin/sh
# Unit tests for sh/secure-binary.sh (0.0.41c wave): the shared binary
# hardening that replaced install.sh's secure_binary, update.sh's silent
# re-assert pair and the pair inside install_binary.
#   - happy path: mode 750 applied, rc=0
#   - chown is best-effort: a failing chown (non-root, foreign group)
#     does NOT block the chmod
#   - failing chmod fails LOUD: rc=1 + stderr message + audit-log line
#     when the caller has a log() (the 0.0.39e C4 contract — a silent
#     best-effort chmod reported the binary as secured while it was not)
# Runs as the CURRENT user (SB_SUDO="") — no root.
# Run: sh tests/unit/test-secure-binary.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$REPO/files/opencode-permissions-kit-lib/sh/secure-binary.sh"
# Shared harness (issue #394): pass/fail, colors, counters live in
# lib/harness.sh now. The local check() below deliberately SHADOWS the
# harness form -- it suppresses the checked command's output; keep it
# (review #398 a F2: the shadow is intentional, the generic wording was
# false here).
. "$SCRIPT_DIR/lib/harness.sh"

check() {
    _d="$1"
    shift
    # F6 parity with the harness form (review a S2 class sweep, #468):
    # an empty command fails loud instead of vacuously passing through
    # the redirection-only null command.
    if [ "$#" -eq 0 ]; then
        fail "$_d (check: no command given)"
        return
    fi
    if "$@" >/dev/null 2>&1; then pass "$_d"; else fail "$_d"; fi
}

# Loud scratch guard (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new must abort instead of degenerating fixture writes.
WORK="$(work_new)" || {
    echo "secure-binary tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
BIN="$WORK/opencode"
echo '#!/bin/sh' >"$BIN"
chmod 755 "$BIN"

# --- 1. happy path ----------------------------------------------------------

_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    secure_binary "$BIN" somegroup
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "happy: rc=0" ;; *) fail "happy: rc (got [$_sd_out])" ;; esac
check "happy: mode 750 applied" sh -c "[ \"\$(stat -c %a \"$BIN\")\" = 750 ]"

# --- 2. failing chown is best-effort ---------------------------------------

# chown root:<group> as the current (non-root) user fails — the chmod
# must still run and succeed.
chmod 755 "$BIN"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    secure_binary "$BIN" somegroup
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "chown best-effort: rc=0 despite failing chown" ;; *) fail "chown best-effort: rc (got [$_sd_out])" ;; esac
check "chown best-effort: chmod still applied" sh -c "[ \"\$(stat -c %a \"$BIN\")\" = 750 ]"

# --- 3. failing chmod fails loud + logs ------------------------------------

LOGS="$WORK/logs"
mkdir -p "$LOGS"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    log() { echo "log: $*" >>"$LOGS/audit"; }
    # shellcheck disable=SC2030
    . "$LIB"
    secure_binary "$WORK/does-not-exist" somegroup 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "chmod fail: rc=1" ;; *) fail "chmod fail: rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"cannot chmod 750"*) pass "chmod fail: loud stderr message" ;; *) fail "chmod fail: message" ;; esac
check "chmod fail: audit log written" grep -q "secure_binary FAILED: chmod 750 on $WORK/does-not-exist" "$LOGS/audit"

# --- 4. no log() in scope stays silent-safe ---------------------------------

_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    secure_binary "$WORK/does-not-exist" somegroup 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "no log(): still rc=1, no crash" ;; *) fail "no log(): rc (got [$_sd_out])" ;; esac

# --- 5. copy_binary_atomic: a cp killed mid-write leaves the target intact ----
# Issue #163's recorded reachability: update.sh replaced the managed
# binary with a plain in-place cp — a copy killed mid-write left a
# truncated binary with intact mode bits, dead at the first agent
# session. The atomic deploy (sibling temp + mv) must keep the OLD
# bytes whenever the copy leg dies, and must clean up its temp.

CBA_SRC="$WORK/cba-candidate"
CBA_DST="$WORK/cba-installed"
printf 'NEW-CANDIDATE-BYTES' >"$CBA_SRC"

# 5a. happy path: temp+mv lands the new bytes, no temp litter
printf 'OLD-BINARY-BYTES' >"$CBA_DST"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    copy_binary_atomic "$CBA_SRC" "$CBA_DST" 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "atomic: happy path rc=0" ;; *) fail "atomic: happy path rc (got [$_sd_out])" ;; esac
check "atomic: new bytes in place after the mv" cmp -s "$CBA_DST" "$CBA_SRC"
check "atomic: no temp litter next to the target" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cba-installed.tmp.*" -print)" ]' _ "$WORK"

# 5b. killed cp: the copy leg writes partial bytes and dies — the old
# binary must survive byte-identical (the mv never ran) and the temp
# must be gone. Simulates SIGKILL-mid-copy through a PATH cp stub.
mkdir -p "$WORK/killing-bin"
cat >"$WORK/killing-bin/cp" <<'KILLCP'
#!/bin/sh
# a cp that writes a prefix of the source, then dies like a killed copy
[ "$#" -ge 2 ] || exit 1
_src=$1; _dst=$2
head -c 4 "$_src" > "$_dst" || exit 1
exit 1
KILLCP
chmod +x "$WORK/killing-bin/cp"
printf 'OLD-BINARY-BYTES' >"$CBA_DST"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    PATH="$WORK/killing-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2030
    . "$LIB"
    copy_binary_atomic "$CBA_SRC" "$CBA_DST" 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "atomic: killed cp fails the deploy rc=1" ;; *) fail "atomic: killed cp rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"copy_binary_atomic: staging failed (cp)"*) pass "atomic: killed cp names its cause" ;; *) fail "atomic: killed cp message" ;; esac
check "atomic: killed cp leaves the OLD binary byte-identical (issue #163)" \
    sh -c '[ "$(cat "$1")" = "OLD-BINARY-BYTES" ]' _ "$CBA_DST"
check "atomic: killed cp leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cba-installed.tmp.*" -print)" ]' _ "$WORK"

# 5c. failing mv: the copy landed in the temp but the rename dies —
# the old binary must survive byte-identical, the temp must be cleaned
# (the rm leg of the mv failure), rc=1. Closes the L1 duty for the
# helper's second failure leg (the 5b pins cover only the cp leg).
mkdir -p "$WORK/failing-mv-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/failing-mv-bin/mv"
chmod +x "$WORK/failing-mv-bin/mv"
printf 'OLD-BINARY-BYTES' >"$CBA_DST"
_sd_out=$(
    SB_SUDO=""
    PATH="$WORK/failing-mv-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    copy_binary_atomic "$CBA_SRC" "$CBA_DST" 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "atomic: failing mv fails the deploy rc=1" ;; *) fail "atomic: failing mv rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"copy_binary_atomic: flip failed (mv)"*) pass "atomic: failing mv names its cause" ;; *) fail "atomic: failing mv message" ;; esac
check "atomic: failing mv leaves the OLD binary byte-identical" \
    sh -c '[ "$(cat "$1")" = "OLD-BINARY-BYTES" ]' _ "$CBA_DST"
check "atomic: failing mv cleans its temp up" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cba-installed.tmp.*" -print)" ]' _ "$WORK"

# --- 5d. planted directory at the destination (issue #1038) --------------------
# `mv -f` onto a DIRECTORY at the destination name moves the staged file
# INSIDE it and returns 0 — the deploy would report success with nothing
# at the path (a root-only plant, same uid runs the flip). The [ -d ]
# pre-gate (the staged_write gate shape) must refuse before the mv: rc=1,
# the planted dir stays EMPTY (nothing nested into it), the temp is
# cleaned, and the refusal names the cause.
mkdir -p "$WORK/cba-dir-dst"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2030
    . "$LIB"
    copy_binary_atomic "$CBA_SRC" "$WORK/cba-dir-dst" 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "atomic: directory destination refused rc=1" ;; *) fail "atomic: directory destination rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"is a directory"*) pass "atomic: directory destination names the refusal" ;; *) fail "atomic: directory destination message" ;; esac
check "atomic: directory destination absorbed nothing" \
    sh -c '[ -d "$1" ] && [ -z "$(ls -A "$1")" ]' _ "$WORK/cba-dir-dst"
check "atomic: directory destination leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cba-dir-dst.tmp.*" -print)" ]' _ "$WORK"

# --- 6. copy_file_atomic: mode-atomic file deploys (0.0.49b C1) ---------------
# The umask profile's helper (install.sh + update.sh route their
# /etc/profile.d/ deploys through it — wiring pinned in
# test-bypass-guard.sh): the same failure/ordering axes the lib
# deploys carry (0.0.49a W2) — killed cp, failing mv, and the mode
# BEFORE the mv. Mode discrimination: 640 differs from the cp-natural
# 644 the source carries under the test umask, so a reverted
# cp-then-chmod-after shows 644 at the rename.
# 0.0.49c F4: pin the umask for §6 — the 640-vs-644 discrimination
# collapses under an invoking umask of 027/007 (cp-natural of the 644
# source is then exactly 640), leaving the 6a/6d pins green but blind
# to a chmod-after-mv revert. 022 keeps every §6 pin discriminating
# regardless of the caller's shell (house pattern:
# test-ddev-as-opencode.sh).
umask 022

CFA_SRC="$WORK/cfa-source"
CFA_DST="$WORK/cfa-profile"
printf 'NEW-PROFILE-BYTES' >"$CFA_SRC"
chmod 644 "$CFA_SRC"

# 6a. happy path: new bytes + the EXPLICIT mode land, no litter
printf 'OLD-PROFILE-BYTES' >"$CFA_DST"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$CFA_DST" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "file atomic: happy path rc=0" ;; *) fail "file atomic: happy path rc (got [$_sd_out])" ;; esac
check "file atomic: new bytes in place after the mv" cmp -s "$CFA_DST" "$CFA_SRC"
check "file atomic: explicit mode applied (640, not cp-natural 644)" \
    sh -c '[ "$(stat -c %a "$1")" = 640 ]' _ "$CFA_DST"
check "file atomic: no temp litter next to the target" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-profile.tmp.*" -print)" ]' _ "$WORK"

# 6b. killed cp: the copy leg dies mid-write — the old entry survives
# byte-identical, the temp is cleaned (cp stub from 5b reused).
printf 'OLD-PROFILE-BYTES' >"$CFA_DST"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    PATH="$WORK/killing-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$CFA_DST" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "file atomic: killed cp fails the deploy rc=1" ;; *) fail "file atomic: killed cp rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"copy_file_atomic: staging failed (cp)"*) pass "file atomic: killed cp names its cause" ;; *) fail "file atomic: killed cp message" ;; esac
check "file atomic: killed cp leaves the OLD entry byte-identical (0.0.49b C1)" \
    sh -c '[ "$(cat "$1")" = "OLD-PROFILE-BYTES" ]' _ "$CFA_DST"
check "file atomic: killed cp leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-profile.tmp.*" -print)" ]' _ "$WORK"

# 6c. failing mv: copy + chmod landed in the temp, the rename dies —
# old entry survives byte-identical, temp cleaned (mv stub from 5c).
printf 'OLD-PROFILE-BYTES' >"$CFA_DST"
_sd_out=$(
    SB_SUDO=""
    PATH="$WORK/failing-mv-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$CFA_DST" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "file atomic: failing mv fails the deploy rc=1" ;; *) fail "file atomic: failing mv rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"copy_file_atomic: flip failed (mv)"*) pass "file atomic: failing mv names its cause" ;; *) fail "file atomic: failing mv message" ;; esac
check "file atomic: failing mv leaves the OLD entry byte-identical" \
    sh -c '[ "$(cat "$1")" = "OLD-PROFILE-BYTES" ]' _ "$CFA_DST"
check "file atomic: failing mv cleans its temp up" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-profile.tmp.*" -print)" ]' _ "$WORK"

# 6c2. failing chmod (the bare-arm census fix): the copy landed in the
# temp, the mode leg dies — the old entry survives byte-identical, the
# temp is cleaned, and the arm names its cause (it refused bare — rm +
# return 1, rc-only loudness — before the row). The stub bin carries
# chmod ONLY: the preceding cp and the arm's cleanup rm stay real.
mkdir -p "$WORK/failing-chmod-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/failing-chmod-bin/chmod"
chmod +x "$WORK/failing-chmod-bin/chmod"
printf 'OLD-PROFILE-BYTES' >"$CFA_DST"
_sd_out=$(
    SB_SUDO=""
    PATH="$WORK/failing-chmod-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$CFA_DST" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "file atomic: failing chmod fails the deploy rc=1" ;; *) fail "file atomic: failing chmod rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"copy_file_atomic: mode apply failed (chmod)"*) pass "file atomic: failing chmod names its cause" ;; *) fail "file atomic: failing chmod message" ;; esac
check "file atomic: failing chmod leaves the OLD entry byte-identical" \
    sh -c '[ "$(cat "$1")" = "OLD-PROFILE-BYTES" ]' _ "$CFA_DST"
check "file atomic: failing chmod cleans its temp up" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-profile.tmp.*" -print)" ]' _ "$WORK"

# 6d. mode-before-mv ordering: a capturing mv stub records the staged
# temp's mode at rename time — 640 AT the mv, never the cp-natural 644
# a chmod-after-the-mv shape would show (the 0.0.49a W2 4c axis).
mkdir -p "$WORK/capture-cfa-bin"
MV_REAL="$(command -v mv)"
MODE_CAPT="$WORK/cfa-mv-modes.txt"
export MV_REAL MODE_CAPT
cat >"$WORK/capture-cfa-bin/mv" <<'CAPCFA'
#!/bin/sh
# capture the staged temp's mode at rename time — the SOURCE is the
# last-but-one argument (`mv -f src dst` puts -f first)
_cap_src=
_cap_prev=
for _cap_a in "$@"; do
    _cap_prev=$_cap_src
    _cap_src=$_cap_a
done
printf '%s %s\n' "$(stat -c %a "$_cap_prev" 2>/dev/null || echo none)" "$_cap_prev" >> "$MODE_CAPT"
exec "$MV_REAL" "$@"
CAPCFA
chmod +x "$WORK/capture-cfa-bin/mv"
printf 'OLD-PROFILE-BYTES' >"$CFA_DST"
_sd_out=$(
    SB_SUDO=""
    PATH="$WORK/capture-cfa-bin:$PATH"
    export SB_SUDO PATH
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$CFA_DST" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "file atomic: capturing-mv deploy rc=0" ;; *) fail "file atomic: capturing-mv rc (got [$_sd_out])" ;; esac
check "file atomic: staged temp is 640 at mv time (mode rides before the rename)" \
    sh -c 'grep -q "^640 .*cfa-profile\.tmp\." "$1"' _ "$MODE_CAPT"
check "file atomic: capturing-mv run leaves the deployed mode correct" \
    sh -c '[ "$(stat -c %a "$1")" = 640 ]' _ "$CFA_DST"
check "file atomic: capturing-mv run leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-profile.tmp.*" -print)" ]' _ "$WORK"

# 6e. planted directory at the destination (issue #1038, the binary
# twin's drive): the [ -d ] pre-gate refuses after cp+chmod staged the
# temp — rc=1, the planted dir stays empty, the temp is cleaned.
mkdir -p "$WORK/cfa-dir-dst"
_sd_out=$(
    SB_SUDO=""
    export SB_SUDO
    # shellcheck disable=SC2031
    . "$LIB"
    copy_file_atomic "$CFA_SRC" "$WORK/cfa-dir-dst" 640 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "file atomic: directory destination refused rc=1" ;; *) fail "file atomic: directory destination rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"is a directory"*) pass "file atomic: directory destination names the refusal" ;; *) fail "file atomic: directory destination message" ;; esac
check "file atomic: directory destination absorbed nothing" \
    sh -c '[ -d "$1" ] && [ -z "$(ls -A "$1")" ]' _ "$WORK/cfa-dir-dst"
check "file atomic: directory destination leaves no temp behind" \
    sh -c '[ -z "$(find "$1" -maxdepth 1 -name "cfa-dir-dst.tmp.*" -print)" ]' _ "$WORK"

# pr-00263 a F25: chmod runs before chown in secure_binary — no
# cp-natural-755 window on the live name between the two (the atomic
# helpers' order; line-number compare discriminates a reorder).
# (#285: the walk runs over a comment-stripped copy -- substitute, not
# delete, so NR bookkeeping stays true. Explicit pass/fail pipeline:
# the asserted rc is the pipeline's last member's (awk's, POSIX) --
# functionally equivalent to a check ... sh -c 'sed | awk' wrapper;
# this form reads locally for a two-command pin.)
if live_src "$LIB" |
    awk '/_sb_sudo chmod 750/{c=NR} /_sb_sudo chown/{h=NR} END{exit !(c>0 && h>0 && c<h)}'; then
    pass "secure_binary: chmod before chown (pr-00263 a F25, #285 comment-stripped)"
else
    fail "secure_binary: chmod before chown (pr-00263 a F25, #285 comment-stripped)"
fi

# #285 pin-of-the-pin: the order pin must discriminate -- commenting
# out the live chmod call (disable-by-edit) flips it RED through the
# stripped walk. Executed on a scratch copy; the unsabotaged control
# is the pin above (green every suite run).
CB285="$WORK/cb285-lib"
sed '/_sb_sudo chmod 750/ s/^/#/' "$LIB" >"$CB285"
if live_src "$CB285" |
    awk '/_sb_sudo chmod 750/{c=NR} /_sb_sudo chown/{h=NR} END{exit !(c>0 && h>0 && c<h)}'; then
    fail "#285: order pin green with the chmod call commented out (comment-blind)"
else
    pass "#285: order pin reds with the chmod call commented out"
fi

# --- summary ----------------------------------------------------------------

# --- #1076 pr 3: the destination-constant echo rows + the FAILED log spot ---
# Kit constants (SYSTEM_BIN / profile.d destinations passed by callers —
# vacuous-today): construct pins on the assignments, row pins per
# converted row. The log spot pin runs the chmod-FAILED row through the
# REAL log() (stubs bypass the channel scrub); the double
# LOG_DIR/LOG_FILE set is load-bearing (log.sh resets both at source
# time), hostile bytes ride the $1 operand seam.
check_live "bin twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_sb_bin_show="$(printf'
check_live "binary-dst twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_cba_dst_show="$(printf'
check_live "file-dst twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_cfa_dst_show="$(printf'
check_live "chmod-750 row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot chmod 750 $_sb_bin_show'
check_live "binary-dir refusal renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq "destination '\$_cba_dst_show' is a directory"
check_live "file-dir refusal renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq "destination '\$_cfa_dst_show' is a directory"
SB6LOGS="$WORK/sb6-logs"
mkdir -p "$SB6LOGS/log"
_sb6_out=$(
    SB_SUDO=""
    export SB_SUDO
    LOG_DIR="$SB6LOGS/log" LOG_FILE="$SB6LOGS/log/kit.log"
    # shellcheck disable=SC2030
    . "$REPO/files/opencode-permissions-kit-lib/sh/log.sh"
    LOG_DIR="$SB6LOGS/log" LOG_FILE="$SB6LOGS/log/kit.log"
    . "$LIB"
    secure_binary "$WORK/does$(printf '\033')notexist" somegroup 2>&1
    echo "rc=$?"
) || true
if grep -qF 'secure_binary FAILED: chmod 750 on' "$SB6LOGS/log/kit.log" 2>/dev/null &&
    ! grep -q "$(printf '\033')" "$SB6LOGS/log/kit.log" 2>/dev/null; then
    pass "log spot pin: the chmod-FAILED row lands scrubbed in LOG_FILE through the real loop (#1076 pr 3)"
else
    fail "log spot pin scrub leg failed (secure-binary FAILED row) (#1076 pr 3)"
fi

# --- kit_link_owned: the /usr/local/bin claim-name probe (issue #933 S1) ----
# Ownership classification for install/update's fixed bin names: owned =
# absent or a symlink into the kit library tree (un_link_owned's prefix
# rule, #662 S3 — dangling included); a foreign regular file or foreign
# symlink is NOT owned. Runs SB_SUDO="" over scratch operands with the
# KIT_LINK_OWN_BASE seam (the SW_STAGE_DIR shape).
KLO="$(work_new)"
mkdir -p "$KLO/base" "$KLO/base2" "$KLO/bin"
printf 'kit target\n' >"$KLO/base/target"
printf 'foreign\n' >"$KLO/foreign-target"
ln -s "$KLO/base/target" "$KLO/bin/kit-link"
ln -s "$KLO/base2/target" "$KLO/bin/sibling-link"
ln -s "$KLO/base/gone" "$KLO/bin/dangling-kit-link"
ln -s "$KLO/foreign-target" "$KLO/bin/foreign-link"
printf 'foreign\n' >"$KLO/bin/foreign-file"
_klo_run() {
    (
        SB_SUDO=""
        KIT_LINK_OWN_BASE="$KLO/base"
        export SB_SUDO KIT_LINK_OWN_BASE
        # shellcheck disable=SC2030
        . "$LIB"
        kit_link_owned "$1"
        echo "rc=$?"
    )
}
_klo_a="$(_klo_run "$KLO/bin/absent")"
case "$_klo_a" in *rc=0*) pass "kit_link_owned: absent name is owned (#933 S1)" ;; *) fail "kit_link_owned: absent (got [$_klo_a])" ;; esac
_klo_b="$(_klo_run "$KLO/bin/kit-link")"
case "$_klo_b" in *rc=0*) pass "kit_link_owned: symlink into the base is owned (#933 S1)" ;; *) fail "kit_link_owned: kit link (got [$_klo_b])" ;; esac
_klo_c="$(_klo_run "$KLO/bin/dangling-kit-link")"
case "$_klo_c" in *rc=0*) pass "kit_link_owned: dangling kit link still ours (#933 S1, the un_link_owned rule)" ;; *) fail "kit_link_owned: dangling (got [$_klo_c])" ;; esac
_klo_d="$(_klo_run "$KLO/bin/sibling-link")"
case "$_klo_d" in *rc=1*) pass "kit_link_owned: prefix sibling (base2) is foreign (#933 S1)" ;; *) fail "kit_link_owned: sibling (got [$_klo_d])" ;; esac
_klo_e="$(_klo_run "$KLO/bin/foreign-file")"
case "$_klo_e" in *rc=1*) pass "kit_link_owned: foreign regular file is not owned (#933 S1)" ;; *) fail "kit_link_owned: foreign file (got [$_klo_e])" ;; esac
_klo_f="$(_klo_run "$KLO/bin/foreign-link")"
case "$_klo_f" in *rc=1*) pass "kit_link_owned: foreign symlink is not owned (#933 S1)" ;; *) fail "kit_link_owned: foreign link (got [$_klo_f])" ;; esac
_klo_g="$(
    (
        SB_SUDO=""
        KIT_LINK_OWN_BASE=""
        export SB_SUDO KIT_LINK_OWN_BASE
        # shellcheck disable=SC2030
        . "$LIB"
        kit_link_owned "$KLO/base/target"
        echo "rc=$?"
    )
)"
case "$_klo_g" in
    *rc=1*) pass "kit_link_owned: empty base fails closed (empty-prefix class, #933 S1)" ;;
    *) fail "kit_link_owned: empty base (got [$_klo_g])" ;;
esac
# The probe rides the write's authority (_sb_sudo, the #164 rule) and
# the empty-base guard sits BEFORE the case (the empty-prefix
# degeneration — `"$empty"/*` in a case pattern matches every absolute
# target, probed in this wave).
check_live "kit_link_owned probes at the write's authority (#933 S1)" \
    "$LIB" -qF 'if _sb_sudo [ -L "$_klo_path" ]; then'
# #1195 row 21: the guard-before-case claim as an NR-compare order pin
# (the #1023 shape) — the empty-base guard must sit ahead of the case
# whose pattern degenerates on an empty base (`"$empty"/*` matches
# every absolute target). The behavioral empty-base arm never reaches
# the case branch, so the order is statically pinned here. Missing
# anchor reds loud.
_sbk_lines="$(live_src "$LIB" | grep -nF \
    -e '[ -n "$_klo_base" ] || return 1' \
    -e 'case "$(_sb_sudo readlink' || true)"
_sbk_guard="$(printf '%s\n' "${_sbk_lines:-}" | grep -F '_klo_base' | cut -d: -f1)"
_sbk_case="$(printf '%s\n' "${_sbk_lines:-}" | grep -F 'case "$(_sb_sudo readlink' | cut -d: -f1)"
if [ -n "${_sbk_guard:-}" ] && [ -n "${_sbk_case:-}" ] &&
    [ "${_sbk_guard:-0}" -lt "${_sbk_case:-0}" ]; then
    pass "kit_link_owned guards the empty base before the case (order pin, #933 S1)"
else
    fail "kit_link_owned empty-base guard order (guard=${_sbk_guard:-} case=${_sbk_case:-}) (#933 S1)"
fi

# --- #1211/#1234: the failure-arm cleanup rms carry || true ------------------------
# The #1234 fold (the #1211 PR3 wave): copy_binary_atomic's three arms
# and copy_file_atomic's four arms complete their privileged cleanup
# rms with || true — the #1232 d D2 form (the arm's named error row
# carries the failure; a sudo-level failure of the cleanup itself
# degrades to the skipped rm, never an unnamed abort under the callers'
# set -eu). Count pin: exactly 7 completed shapes across both
# functions; absence pin: zero bare _sb_sudo rm-led cleanup lines
# remain.
_sb_c4="$(live_src "$LIB" | grep -cE '_sb_sudo rm -f "\$_(cba|cfa)_tmp" \|\| true$' || true)"
if [ "${_sb_c4:-0}" -eq 7 ]; then
    pass "secure-binary: 7 completed cleanup arms (count pin, #1234)"
else
    fail "secure-binary: cleanup-arm count drifted: ${_sb_c4:-0} of 7 (#1234)"
fi
_sb_c4b="$(live_src "$LIB" | grep -E '_sb_sudo rm -f "\$_(cba|cfa)_tmp"' | grep -cvE '\|\| true$' || true)"
if [ "${_sb_c4b:-0}" -eq 0 ]; then
    pass "secure-binary: no bare cleanup arm remains (absence pin, #1234)"
else
    fail "secure-binary: bare cleanup arms remain: ${_sb_c4b:-0} (#1234)"
fi

echo ""
echo "===================================="
echo "  Passed: $passed  Failed: $failures"
[ "$failures" -eq 0 ] && echo "  All secure-binary tests passed." || exit 1
exit 0
