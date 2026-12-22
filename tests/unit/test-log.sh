#!/bin/sh
# Unit tests for sh/log.sh — the shared audit log (review 0.0.39a C3: it
# had zero direct coverage). Verifies init modes (750 dir / 640 file), the
# one-line-per-event format, the 1 MB x 5 self-rotation, the keep bound,
# and the best-effort contract (an unwritable location never breaks the
# caller). Runs unprivileged: LOG_DIR/LOG_FILE are overridden after
# sourcing — the functions read the globals at call time.
# Run: sh tests/unit/test-log.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_SH="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/log.sh"

# Shared harness (issue #255 stage 2 spike): pass/fail + counters +
# summary gate live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

# Loud scratch guard (#441 a B1 / #454 a C1 class): no set -e here -- a
# failed work_new must abort instead of degenerating fixture writes.
WORK="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# Source the lib once per scenario (log() re-inits every call, but a
# fresh shell keeps the scenarios independent and the assertions local).
# log.sh assigns the defaults at SOURCE time, so the scenario values are
# saved before sourcing and restored right after — the functions read the
# globals at call time.
run_lib() {
    _d="$1/log" _f="$1/log/kit.log" _k=5
    if [ "$#" -ge 3 ]; then _m="$2" _c="$3"; else _m=1048576 _c="$2"; fi
    LOG_DIR="$_d" LOG_FILE="$_f" LOG_MAX_BYTES="$_m" LOG_KEEP="$_k" \
        sh -c '_d="$LOG_DIR" _f="$LOG_FILE" _m="$LOG_MAX_BYTES" _k="$LOG_KEEP"
        . "$1"
        LOG_DIR="$_d"; LOG_FILE="$_f"; LOG_MAX_BYTES="$_m"; LOG_KEEP="$_k"
        eval "$2"' x "$LOG_SH" "$_c"
}

echo ""
echo "Audit Log (log.sh) Tests"
echo "========================"
echo ""

# --- 1. init: dir 750, file 640, idempotent -------------------------------------

run_lib "$WORK" 'log "first"'
dir_mode=$(stat -c %a "$WORK/log" 2>/dev/null || echo "missing")
file_mode=$(stat -c %a "$WORK/log/kit.log" 2>/dev/null || echo "missing")
if [ "$dir_mode" = "750" ]; then
    pass "log_init creates the directory with mode 750"
else
    fail "log_init creates the directory with mode 750 (got ${dir_mode})"
fi
if [ "$file_mode" = "640" ]; then
    pass "log_init creates the file with mode 640"
else
    fail "log_init creates the file with mode 640 (got ${file_mode})"
fi

run_lib "$WORK" 'log "second"'
if [ "$(wc -l <"$WORK/log/kit.log")" = "2" ]; then
    pass "log() appends one line per event (idempotent init)"
else
    fail "log() appends one line per event (got $(wc -l <"$WORK/log/kit.log" 2>/dev/null || echo none) lines)"
fi

# --- 2. line format: <ISO-timestamp> [<script>] <message> -----------------------

line=$(tail -1 "$WORK/log/kit.log")
case "$line" in
    *[[]*[]]*"second") fmt=ok ;;
    *) fmt=bad ;;
esac
ts=$(printf '%s\n' "$line" | cut -d' ' -f1)
if [ "$fmt" = ok ] && printf '%s' "$ts" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z?$'; then
    pass "line format: ISO timestamp + [tag] + message"
else
    fail "line format: ISO timestamp + [tag] + message (got: $line)"
fi

# --- 3. rotation: size threshold creates .1, chain capped at LOG_KEEP -----------

run_lib "$WORK" 10 'log "big one"' >/dev/null 2>&1
# the FIRST write creates a file already >= the tiny threshold (LOG_MAX_BYTES=10);
# the SECOND write's log_rotate sees size >= 10 and moves the old content to .1
run_lib "$WORK" 10 'log "overflow"' >/dev/null 2>&1
if [ -f "$WORK/log/kit.log.1" ] && grep -q "big one" "$WORK/log/kit.log.1"; then
    pass "rotation: oversized file moves to .1 with content intact"
else
    fail "rotation: oversized file moves to .1 with content intact"
fi
if grep -q "overflow" "$WORK/log/kit.log" && ! grep -q "overflow" "$WORK/log/kit.log.1"; then
    pass "rotation: the new event lands in the fresh file"
else
    fail "rotation: the new event lands in the fresh file"
fi

# Seed .1 .. .4, force one more rotation: the chain must reach .5 (keep
# bound) and the freshest generation must be the previous .1.
for i in 1 2 3 4; do
    printf 'gen%s\n' "$i" >"$WORK/log/kit.log.$i"
done
run_lib "$WORK" 10 'log "chain"' >/dev/null 2>&1
if [ -f "$WORK/log/kit.log.5" ] && [ ! -f "$WORK/log/kit.log.6" ]; then
    pass "rotation: chain capped at LOG_KEEP=5 (no .6 escapes)"
else
    fail "rotation: chain capped at LOG_KEEP=5 (no .6 escapes)"
fi
if grep -q "gen4" "$WORK/log/kit.log.5" && grep -q "gen1" "$WORK/log/kit.log.2"; then
    pass "rotation: generations shift by one (.4->.5, .1->.2)"
else
    fail "rotation: generations shift by one (.4->.5, .1->.2)"
fi

# Below the threshold: no rotation artifacts at all.
WORK2="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
run_lib "$WORK2" 1048576 'log "small"' >/dev/null 2>&1
if [ -f "$WORK2/log/kit.log" ] && [ ! -f "$WORK2/log/kit.log.1" ]; then
    pass "no rotation below the size threshold"
else
    fail "no rotation below the size threshold"
fi

# --- 4. best-effort: unwritable location never breaks the caller ----------------

rc=0
out=$(LOG_DIR="/proc/definitely/not/writable" LOG_FILE="/proc/definitely/not/writable/x.log" \
    sh -c '. "$1"; LOG_DIR="$LOG_DIR"; LOG_FILE="$LOG_FILE"; log "unwritable" || echo "LOG-FAILED"' \
    x "$LOG_SH" 2>&1) || rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ]; then
    pass "best-effort: unwritable location is silent and non-fatal"
else
    fail "best-effort: unwritable location is silent and non-fatal (rc=$rc out=$out)"
fi

# --- 5. dry-run records: [DRY] mark, filterable (#961 U3) ----------------------
# A --dry-run run changes nothing; its audit entries must not read as
# unqualified outcome records ("removed" for an op that never ran).
# log() marks them, driven by the caller's plain DRY_RUN shell variable
# (the uninstall arg loop sets it; unset or false = the plain format —
# the control arms pin both spellings). The $-anchored control legs
# match only the marker-free line shape, so a regression that marks
# everything reds the controls and a deleted mark reds the dry leg.
DRYW="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
run_lib "$DRYW" 'DRY_RUN=true; log "dry sudoers removed"'
run_lib "$DRYW" 'DRY_RUN=false; log "false-flag event"'
run_lib "$DRYW" 'log "unset event"'
if grep -qE '\[DRY\] dry sudoers removed$' "$DRYW/log/kit.log"; then
    pass "log(): a DRY_RUN=true record carries the [DRY] mark (#961 U3)"
else
    fail "log(): a DRY_RUN=true record carries the [DRY] mark (#961 U3)"
fi
if grep -qE '\[x\] false-flag event$' "$DRYW/log/kit.log" &&
    grep -qE '\[x\] unset event$' "$DRYW/log/kit.log" &&
    [ "$(grep -c '\[DRY\]' "$DRYW/log/kit.log" || true)" = "1" ]; then
    pass "log(): DRY_RUN unset/false keep the plain format, exactly one marked line (#961 U3)"
else
    fail "log(): control arms — plain format without the mark (#961 U3)"
fi

# --- N. quoted conf: the admin group resolves through the strip (#786 c A2) ----
# log_init reads DEFAULT_USER via OPK_INSTALL_CONF (the test seam, the
# same convention as bin/opk). A hand-quoted value must still resolve
# the admin's primary group into LOG_GROUP — unstripped, the id lookup
# failed and LOG_GROUP stayed root, re-permissioning the log dir to
# root:root 750 with the failure swallowed by || true (the admin loses
# log read access). The chown itself cannot run unprivileged; LOG_GROUP
# is the discriminating observable the chown operand is built from.
printf 'DEFAULT_USER="%s"\n' "$(id -un)" >"$WORK/quoted.conf"
_qgrp=$(
    OPK_INSTALL_CONF="$WORK/quoted.conf" LOG_DIR="$WORK/log" \
        LOG_FILE="$WORK/log/kit.log" sh -c '_d="$LOG_DIR"; _f="$LOG_FILE"
        . "$1"
        LOG_DIR="$_d"; LOG_FILE="$_f"
        log_init >/dev/null 2>&1
        printf "%s" "${LOG_GROUP:-}"' x "$LOG_SH"
)
if [ "$_qgrp" = "$(id -gn)" ]; then
    pass "log_init: a quoted DEFAULT_USER still resolves the admin group (#786 c A2)"
else
    fail "log_init: quoted DEFAULT_USER left LOG_GROUP=${_qgrp:-empty} (want $(id -gn)) (#786 c A2)"
fi

# --- N2. flag-shaped conf: the shape gate degrades to root (#860 F19) ---
# An option-shaped DEFAULT_USER (`-n`) must not steer the id probes:
# `id -u -n` passes with the CALLER's identity and LOG_GROUP would
# become the caller's group instead of the admin's. The gate bounces
# the value to the root fallback — the same observable as an
# unresolvable user. Root-hermetic: under a root runner OR any uid
# whose primary group is root (gid 0 — the container idiom), the
# caller's group IS root and the pre-fix behavior is
# indistinguishable, so the leg is skipped with a disclosed row
# (#890 a C10).
if [ "$(id -u)" != 0 ] && [ "$(id -gn)" != "root" ]; then
    printf 'DEFAULT_USER=-n\n' >"$WORK/flag.conf"
    _fgrp=$(
        OPK_INSTALL_CONF="$WORK/flag.conf" LOG_DIR="$WORK/log" \
            LOG_FILE="$WORK/log/kit.log" sh -c '_d="$LOG_DIR"; _f="$LOG_FILE"
            . "$1"
            LOG_DIR="$_d"; LOG_FILE="$_f"
            log_init >/dev/null 2>&1
            printf "%s" "${LOG_GROUP:-}"' x "$LOG_SH"
    )
    if [ "$_fgrp" = "root" ]; then
        pass "log_init: a flag-shaped DEFAULT_USER takes the root fallback (#860 F19)"
    else
        fail "log_init: flag-shaped DEFAULT_USER left LOG_GROUP=${_fgrp:-empty} (want root) (#860 F19)"
    fi
else
    echo "  pin skipped: the F19 flag-shape leg needs a caller whose primary group is not root (#860 F19)"
fi

# --- N2b. unreadable conf: the read stays silent (#1115) -------------------------
# A mode-000 conf (a permission flip between the -f probe and the
# read) must not leak sed's stderr onto the caller's channel: the
# guarded extraction reads empty and log_init takes the root fallback,
# silent like every arm of this best-effort helper. Channel-split
# drive: the stderr capture is the subject, LOG_GROUP the fallback
# observable. Same skip discipline as F19: a root runner reads mode
# 000 (no denial to observe); a gid-0 caller makes the LOG_GROUP leg
# vacuous (root either way) — the stderr leg would still discriminate
# there, the shared disclosed skip trades that.
if [ "$(id -u)" != 0 ] && [ "$(id -gn)" != "root" ]; then
    printf 'DEFAULT_USER=%s\n' "$(id -un)" >"$WORK/noperm.conf"
    chmod 000 "$WORK/noperm.conf"
    _npgrp="$(
        OPK_INSTALL_CONF="$WORK/noperm.conf" LOG_DIR="$WORK/log" \
            LOG_FILE="$WORK/log/kit.log" sh -c '_d="$LOG_DIR"; _f="$LOG_FILE"
        . "$1"
        LOG_DIR="$_d"; LOG_FILE="$_f"
        log_init 2>"$2"
        printf "%s" "${LOG_GROUP:-}"' x "$LOG_SH" "$WORK/noperm.err"
    )"
    if [ "$_npgrp" = "root" ] && [ ! -s "$WORK/noperm.err" ]; then
        pass "log_init: an unreadable conf takes the root fallback, silently (#1115)"
    else
        _nperr1="$(head -n 1 "$WORK/noperm.err" 2>/dev/null)"
        fail "log_init: mode-000 conf leg (LOG_GROUP=${_npgrp:-empty} stderr=${_nperr1:-}) (#1115)"
    fi
else
    echo "  pin skipped: the #1115 mode-000 leg needs an unprivileged caller whose primary group is not root (#1115)"
fi
# #1115 floor: the conf read carries the family stderr guard —
# site-tied needle (key + operand + guard), strip-riding.
check_live "log_init's conf read carries the family stderr guard (#1115)" \
    "$LOG_SH" -qF "sed -n 's/^DEFAULT_USER=//p' \"\$conf\" 2>/dev/null"

# --- N3. channel scrub: hostile bytes never reach the log file (#1076 pr 1) ------
# The ONE shared drive for the log channel (the Tier-B shared-drive-plus-
# spot-pins process — agent/conventions.md, "Pin-cost budget (unit
# suites)"): log() scrubs the message AND the tag with the C0+DEL value
# idiom, so a hostile value cannot split the one-line-per-event contract
# (an embedded LF) or forge rows (ESC/DEL). The degradation leg executes
# the tr-unavailable path: the RAW line lands (degrade-to-raw — record
# preservation beats byte hygiene). A pure PATH=/nonexistent caller loses
# the record at log_init's mkdir BEFORE the scrub runs (the pre-existing
# best-effort contract) — the leg isolates the scrub's own channel with a
# 127-exiting tr stub, the same failure shape a PATH-stripped caller sees.
SCRW="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
_1076_msg="$(printf 'm1\033[31mm2\177m3\nm4z')"
LOG_DIR="$SCRW/log" LOG_FILE="$SCRW/log/kit.log" HOSTILE_MSG="$_1076_msg" \
    sh -c '_d="$LOG_DIR" _f="$LOG_FILE"
    . "$1"
    LOG_DIR="$_d"; LOG_FILE="$_f"
    log "$HOSTILE_MSG"' x "$LOG_SH" 2>/dev/null
if [ "$(wc -l <"$SCRW/log/kit.log")" = "1" ] &&
    ! grep -q "$(printf '\033')" "$SCRW/log/kit.log" &&
    ! grep -q "$(printf '\177')" "$SCRW/log/kit.log" &&
    grep -qF 'm1[31mm2m3m4z' "$SCRW/log/kit.log"; then
    pass "log(): hostile message bytes (ESC/DEL/LF) are scrubbed, one line per event (#1076 pr 1)"
else
    fail "log(): message scrub leg failed (file: $(cat "$SCRW/log/kit.log" 2>/dev/null | head -3))"
fi

# Tag leg: a hostile $0 basename renders scrubbed.
_1076_tagfile="$(work_new_file)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
_1076_tagdir="$(dirname "$_1076_tagfile")"
LOG_DIR="$_1076_tagdir" LOG_FILE="$_1076_tagfile" \
    sh -c '. "$1"; LOG_DIR="'"$_1076_tagdir"'"; LOG_FILE="'"$_1076_tagfile"'"
    log "tag scrub leg"' "scrub$(printf '\033')tag.sh" "$LOG_SH" 2>/dev/null
if grep -qF '[scrubtag.sh] tag scrub leg' "$_1076_tagfile" &&
    ! grep -q "$(printf '\033')" "$_1076_tagfile"; then
    pass "log(): a hostile \$0 basename renders the scrubbed tag (#1076 pr 1)"
else
    fail "log(): tag scrub leg failed (file: $(cat "$_1076_tagfile" 2>/dev/null | head -3))"
fi

# [DRY] interplay: the kit-owned prefix stays clean, the message is scrubbed.
DRYW1076="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
_1076_drymsg="$(printf '\033[31mhostile\177msg')"
LOG_DIR="$DRYW1076/log" LOG_FILE="$DRYW1076/log/kit.log" DRY_RUN=true HOSTILE_MSG="$_1076_drymsg" \
    sh -c '_d="$LOG_DIR" _f="$LOG_FILE"
    . "$1"
    LOG_DIR="$_d"; LOG_FILE="$_f"
    DRY_RUN=true
    log "$HOSTILE_MSG"' x "$LOG_SH" 2>/dev/null
if [ "$(wc -l <"$DRYW1076/log/kit.log")" = "1" ] &&
    grep -qF '[DRY] [31mhostilemsg' "$DRYW1076/log/kit.log" &&
    ! grep -q "$(printf '\033')" "$DRYW1076/log/kit.log" &&
    ! grep -q "$(printf '\177')" "$DRYW1076/log/kit.log"; then
    pass "log(): the [DRY] prefix stays clean while a hostile message is scrubbed (#1076 pr 1)"
else
    fail "log(): [DRY] scrub leg failed (file: $(cat "$DRYW1076/log/kit.log" 2>/dev/null | head -3))"
fi

# Degradation leg: tr unavailable (the 127 stub) — the RAW line lands, the
# record is not lost.
DEGW="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$DEGW/bin"
printf '#!/bin/sh\nexit 127\n' >"$DEGW/bin/tr"
chmod 755 "$DEGW/bin/tr"
_1076_rawmsg="$(printf 'raw\033keep\177end')"
PATH="$DEGW/bin:$PATH" LOG_DIR="$DEGW/log" LOG_FILE="$DEGW/log/kit.log" HOSTILE_MSG="$_1076_rawmsg" \
    sh -c '_d="$LOG_DIR" _f="$LOG_FILE"
    . "$1"
    LOG_DIR="$_d"; LOG_FILE="$_f"
    log "$HOSTILE_MSG"' x "$LOG_SH" 2>/dev/null
if [ "$(wc -l <"$DEGW/log/kit.log")" = "1" ] &&
    grep -qF "$_1076_rawmsg" "$DEGW/log/kit.log"; then
    pass "log(): tr unavailable — the raw line still lands, no record loss (#1076 pr 1 degrade-to-raw)"
else
    fail "log(): degradation leg failed (file: $(cat "$DEGW/log/kit.log" 2>/dev/null | head -3))"
fi

# Tag-degrade discrimination (#1088 a Q3): the same tr stub must route the
# TAG through its fallback too — a hostile $0 basename lands RAW in the
# tag position. If the `|| _log_tag="$tag"` fallback were lost, the stub
# yields an EMPTY tag (`[]`) and this grep misses — the leg reds.
PATH="$DEGW/bin:$PATH" LOG_DIR="$DEGW/log" LOG_FILE="$DEGW/log/kit.log" \
    sh -c '_d="$LOG_DIR" _f="$LOG_FILE"
    . "$1"
    LOG_DIR="$_d"; LOG_FILE="$_f"
    log "tag degrade leg"' "scrub$(printf '\033')degrade.sh" "$LOG_SH" 2>/dev/null
if grep -qF "$(printf 'scrub\033degrade.sh')" "$DEGW/log/kit.log"; then
    pass "log(): tr unavailable — the raw tag still lands (the tag fallback is discriminated) (#1088 a Q3)"
else
    fail "log(): tag degradation leg failed (file: $(cat "$DEGW/log/kit.log" 2>/dev/null | tr -d '\000-\037\177' | head -3))"
fi

# --- N4. single-writer invariant: nothing outside log.sh writes $LOG_FILE --------
# The channel scrub's premise (the log.sh site comment; the convergence
# record §3 "ends structurally"): log() is the ONE writer — a direct
# writer elsewhere bypasses the scrub silently and reopens the frontier
# mode (#1088 a Q2). Absence pin over the shipped tree: ANY $LOG_FILE
# reference outside sh/log.sh reds. A future legitimate reader owes its
# own classification in the wave that adds it (update this pin then).
# Scope: ALL files under files/ — extension-less kit code (bin/opk,
# git-heal/hooks/*) included (#1088 b Q4). The scanned-count floor keeps
# an empty find set (path drift) from passing vacuously — the live_src
# no-args-guard doctrine (#1088 b Q3).
_n_scanned=$(find "$SCRIPT_DIR/../../files" -type f | wc -l)
_n_log_refs=$(find "$SCRIPT_DIR/../../files" -type f -print0 |
    xargs -0 grep -l 'LOG_FILE' 2>/dev/null |
    grep -v 'opencode-permissions-kit-lib/sh/log.sh$' |
    wc -l)
if [ "$_n_log_refs" = 0 ] && [ "$_n_scanned" -ge 20 ]; then
    pass "single-writer invariant: no LOG_FILE reference outside sh/log.sh ($_n_scanned files scanned) (#1088 a Q2)"
else
    fail "single-writer invariant broken: $_n_log_refs file(s) outside sh/log.sh reference LOG_FILE (scanned: $_n_scanned — a scan below the floor is a broken pin, not a clean verdict) (#1088 a Q2)"
fi

# --- N5. stderr-first redirect order: the size probe's silent fallback (#1009) ---
# log_rotate's size probe reads a LOG_FILE that can be unreadable (mode
# 000) — redirections apply left-to-right, so the old trailing-order
# spelling (`wc -c <"$LOG_FILE" 2>/dev/null`) leaked the shell's own
# "Permission denied" line past the probe's 2>/dev/null on exactly the
# arm the `|| echo "0"` fallback exists for. The verdict is unchanged
# both ways (size 0 -> no rotation, rc 0); the pin asserts the SILENCE
# (the fix's own mechanism) beside the fallback verdict. Root runners
# bypass mode 000 (no open failure — the #1008 a A2 pin caveat): there
# this pin passes for an unrelated reason and carries no regression
# sensitivity; non-root runs (the house norm: CI lanes, sandbox policy)
# discriminate.
N5W="$(work_new)" || {
    echo "log tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
run_lib "$N5W" 'log "seed"'
chmod 000 "$N5W/log/kit.log"
_lrot_rc=0
_lrot_err="$(run_lib "$N5W" 'log_rotate' 2>&1)" || _lrot_rc=$?
chmod 644 "$N5W/log/kit.log" 2>/dev/null || true
if [ "$_lrot_rc" = 0 ] && [ -z "$_lrot_err" ] && [ ! -f "$N5W/log/kit.log.1" ]; then
    pass "log_rotate: unreadable LOG_FILE — fallback verdict, stderr silent (redirect order, #1009)"
else
    fail "log_rotate: unreadable LOG_FILE — rc=$_lrot_rc stderr=$_lrot_err (want rc 0, silent stderr, no rotation) (#1009)"
fi

# --- Summary ---------------------------------------------------------------------
suite_done "log tests"
