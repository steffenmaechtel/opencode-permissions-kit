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

# --- Summary ---------------------------------------------------------------------
suite_done "log tests"
