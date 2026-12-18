#!/bin/sh
# Whole-file-source class gate (issues #973/#967, the conf-idiom wave):
# every install.conf reader in shipped files/** extracts single keys
# (sed + quote-strip, the sh/handover-core.sh _ho_getconf family idiom)
# — no shipped surface sources the conf file whole.
#
# Why a gate: the whole-file source carried three failure modes at once
# (probed in the wave's scratch, pr for #973/#967) — conf bytes are
# SHELL, so a hand-edited metachar line EXECUTED as the reading user
# (#967 D9/D5), a $-expansion line ABORTED every set -u/-eu reader
# whole (rc 2, #967 U7), and a caller-exported key survived a conf
# lacking it (#973 A1–A3). The conversion wave closed the named sites;
# this suite reddens when a converted site reverts or a new whole-file
# source appears — the learnings.md "When a rule fails" escalation, the
# test-conf-reader-strip.sh sibling shape. DETECTOR REACH (#1113 a B1,
# honestly scoped): the `.`/`source` command spellings (including
# command-substitution and eval-cat forms) with an operand naming the
# conf, plus a one-hop variable dataflow (a variable assigned from a
# conf path in the same file, later `.`- or `source`-commanded).
# Beyond the reach, deliberately accepted: a conf path reaching a
# source through two variable hops or through argv — the per-site
# helper floors below still guard the seven converted sites directly.
#
# Arms:
#   1. corpus  — zero live whole-file sources over the shipped shell
#                corpus (continuation-joined view, comment lines
#                skipped: a commented source is dead, the strip-gate
#                detector comment model); the scanner's rc is observed
#                — a dying python fails the arm (#1113 a C1)
#   2. scanner self-probes — the escape spellings the round-a review
#                probed (indirect var, $(. , eval-cat, source) redden
#                the detector; a dying scanner reddens the rc arm)
#   3. floors  — the conversion sites still carry their extraction
#                helpers, and the helper family keeps a site floor
#                (6 converted + handover-core's _ho_getconf = 7)
#   4. drives  — the caller-export leak stays closed per site (the
#                pre-init + extraction block, extracted and driven
#                hermetically under a controlled PATH); metachar bytes
#                stay data; a set -u reader survives a $-expansion
#                conf line
# Run: sh tests/unit/test-conf-source-seam.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$REPO/files/opencode-permissions-kit-lib"

# Shared harness (issue #394): pass/fail + counters + the work registry
# (issue #395) -- the harness owns cleanup, no trap of our own.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)" || {
    echo "conf-source-seam gate: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

echo ""
echo "Conf Source Seam Gate (issues #973/#967)"
echo "========================================"
echo ""

# --- 1. the shipped corpus: no whole-file conf source -------------------------
# The scan joins backslash continuations BEFORE matching (the sweep
# discipline: the house dq-splice puts operands on the second physical
# line) and skips comment lines. The detector (#1113 a B1, widened):
# (a) any `.` or `source` command — including command-substitution and
# eval-cat forms — whose operand names the conf; (b) a one-hop
# variable dataflow: a variable assigned from a conf path in the same
# file, later `.`- or `source`-commanded. The scanner's rc is observed
# (#1113 a C1): a dying python fails the arm instead of false-greening.
set --
for f in "$REPO/files/install.sh" "$REPO/files/etc/umask.sh" \
    "$LIB"/bin/* \
    "$LIB"/management/*.sh \
    "$LIB"/sh/*.sh \
    "$LIB"/git-heal/heal-index-head \
    "$LIB"/git-heal/hooks/*; do
    [ -f "$f" ] && set -- "$@" "$f"
done

_scan="$WORK/scan.py"
cat >"$_scan" <<'PY'
import re
import sys

# Command spellings: `.` or `source`, at a command position (line
# start or after a statement separator), including inside a command
# substitution (the `(` prefix) and the eval-cat indirection.
cmd = re.compile(r'(^|[;&|)(\s])(?:\.|source)\s+[^#\n]*(INSTALL_CONF|install\.conf)')
evl = re.compile(r'(^|[;&|)(\s])eval\s+[^#\n]*(INSTALL_CONF|install\.conf)')
# One-hop variable dataflow: VAR="...install.conf..." (or from
# $INSTALL_CONF) creates a conf-carrying name; a later `.`/`source`
# command on exactly that name flags.
asn = re.compile(r'^\s*([A-Za-z_][A-Za-z0-9_]*)=(\"[^\n#]*|\'[^\n#]*|[^\n#]*)'
                 r'(INSTALL_CONF|/[\w./-]*install\.conf)')
use = re.compile(r'(^|[;&|)(\s])(?:\.|source)\s+["\']?\$([A-Za-z_][A-Za-z0-9_]*)["\']?\s*$')
for path in sys.argv[1:]:
    try:
        src = open(path, encoding="utf-8", errors="replace").read()
    except OSError as e:
        print("%s: unreadable (%s)" % (path, e))
        continue
    joined = src.replace("\\\n", "")
    carriers = set()
    for lineno, line in enumerate(joined.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        if cmd.search(line) or evl.search(line):
            print("%s:%d: %s" % (path, lineno, line.strip()))
            continue
        m = asn.search(line)
        if m:
            carriers.add(m.group(1))
    if carriers:
        for lineno, line in enumerate(joined.splitlines(), 1):
            if line.lstrip().startswith("#"):
                continue
            m = use.search(line.strip())
            if m and m.group(2) in carriers:
                print("%s:%d: %s" % (path, lineno, line.strip()))
PY
_css_scan_rc=0
_rows="$(python3 "$_scan" "$@" 2>/dev/null)" || _css_scan_rc=$?
if [ "$_css_scan_rc" -ne 0 ]; then
    fail "corpus: scanner died (rc=$_css_scan_rc — python3 missing? run sh tests/check-host.sh)"
elif [ -z "$_rows" ]; then
    pass "corpus: no whole-file install.conf source in shipped shell"
else
    fail "corpus: whole-file conf source(s) remain ($(printf '%s' "$_rows" | tr '\n' ';'))"
fi

# --- 1b. scanner self-probes: the escape spellings redden (#1113 a B1) ---------
# The round-a review probed five escape shapes against the first-draft
# detector; these arms pin the widened reach. Sabotage shape: the
# constructs written EXACTLY as the review probed them — a detector
# regression that loses an arm reds here, not in the corpus (the
# corpus is clean either way).
_probe="$WORK/probe-escape.sh"
cat >"$_probe" <<'EOF'
_css_conf_v="/etc/opencode-permissions-kit/install.conf"
. "$_css_conf_v"
VAR="$(. "$INSTALL_CONF"; echo hi)"
eval "$(cat "$INSTALL_CONF")"
source "$INSTALL_CONF"
. "$INSTALL_CONF"
EOF
_rows="$(python3 "$_scan" "$_probe" 2>/dev/null)"
if [ "$(printf '%s' "$_rows" | grep -c ':' || true)" -ge 5 ]; then
    pass "scanner: all five escape spellings flag (indirect var, \$(., eval-cat, source, direct)"
else
    fail "scanner: escape spelling(s) missed (rows=$(printf '%s' "$_rows" | tr '\n' ';'))"
fi
# The rc arm (#1113 a C1): a dying scanner fails the corpus branch —
# the capture shape with || rc, over a scanner that exits non-zero.
cat >"$WORK/scan-die.py" <<'PY'
import sys
sys.exit(3)
PY
_css_die_rc=0
_rows="$(python3 "$WORK/scan-die.py" "$_probe" 2>/dev/null)" || _css_die_rc=$?
if [ "$_css_die_rc" -ne 0 ]; then
    pass "scanner rc discipline: a dying python reddens the corpus arm (C1)"
else
    fail "scanner rc discipline: rc discarded (C1)"
fi

# --- 2. floors: the conversion sites keep their extraction helpers ------------
# Presence pins over the seven converted sites — a reverted site loses
# its helper (or its inline extraction) and reds here even before the
# corpus arm fires.
STATUS_SH="$LIB/management/status.sh"
CONFIG_SH="$LIB/management/config.sh"
UPDATE_SH="$LIB/management/update.sh"
UNINSTALL_CORE="$LIB/sh/uninstall-core.sh"
WRAPPER="$LIB/bin/opencode-as-opencode"
DAU="$LIB/bin/ddev-as-opencode"
SCB="$LIB/bin/setup-container-backend"

check_live "status.sh carries the extraction helper" "$STATUS_SH" -qF '_stc_get'
check_live "config.sh carries the extraction helper" "$CONFIG_SH" -qF '_cfg_get'
check_live "update.sh carries the extraction helper" "$UPDATE_SH" -qF '_upd_get'
check_live "uninstall-core.sh carries the extraction helper" "$UNINSTALL_CORE" -qF '_unc_get'
check_live "the wrapper carries the extraction helper" "$WRAPPER" -qF '_wbc_get'
check_live "ddev-as-opencode carries the extraction helper" "$DAU" -qF '_dau_conf_get'
check_live "setup-container-backend extracts OPENCODE_USER inline" "$SCB" -qF 's/^OPENCODE_USER=//p'

# Site floor over the helper family (a count, so it rides live_src):
# the repo reorg that empties the class must redden here, not pass
# green over zero sites.
# (#1113 a B3): handover-core's _ho_getconf IS the idiom's origin site —
# it rides the floor like the converted six (7 sites total).
_nsites="$(live_src "$STATUS_SH" "$CONFIG_SH" "$UPDATE_SH" "$UNINSTALL_CORE" \
    "$WRAPPER" "$DAU" "$LIB/sh/handover-core.sh" | grep -c 's/\^\$1=//p' || true)"
if [ "${_nsites:-0}" -ge 7 ]; then
    pass "floors: the helper family holds ${_nsites} sites (6 converted + _ho_getconf)"
else
    fail "floors: helper family collapsed (sites=${_nsites:-0})"
fi

# --- 3. behavioral drives ------------------------------------------------------
# The leak drive extracts each site's conf-read block (the #497 d N2
# rewrite discipline: hermetic conf path, env-driven caller exports)
# and asserts the pre-init + extraction shape: caller exports die on a
# conf lacking the keys. The extraction anchors are the wave's block
# comments — one per site, drift-guarded by the helper greps above.
# (#1113 a A4): the drives eval EXTRACTED SHIPPED CODE, so
# they run under a CONTROLLED PATH — a scratch bin carrying the
# blocks' few externals (sh, sed, tail) as symlinks, never the
# inherited host PATH.
CSS_BIN="$WORK/drive-bin"
mkdir -p "$CSS_BIN"
for _css_ext in sh sed tail; do
    _css_real="$(command -v "$_css_ext")" && ln -s "$_css_real" "$CSS_BIN/$_css_ext"
done
unset _css_ext _css_real
CSS_CONF="$WORK/drive-install.conf"

css_drive() {
    # css_drive <block> <conf-body> [env assignments...] — eval the
    # block against the scratch conf, print the resolved keys. The
    # trace stub keeps the uninstall block (whose entry defines the
    # real trace) hermetic without the entry.
    _css_block="$1"
    _css_body="$2"
    shift 2
    printf '%s\n' "$_css_body" >"$CSS_CONF"
    env INSTALL_CONF="$CSS_CONF" PATH="$CSS_BIN" "$@" \
        sh -c 'trace() { :; }; eval "$1"; printf "U=[%s] D=[%s] G=[%s] C=[%s] V=[%s] I=[%s] OCP=[%s] DV=[%s]\n" \
            "${OPENCODE_USER:-}" "${DEFAULT_USER:-}" "${OPENCODE_GROUP:-}" \
            "${CONTAINER_BACKEND:-}" "${VERSION:-}" "${INSTALLED_VERSION:-}" \
            "${OPENCHAMBER_POLICY:-}" "${DDEV_VERSION:-}"' sh "$_css_block"
}

_blk_status="$(sed -n '/^# Conf keys by single-key extraction/,/^fi$/p' "$STATUS_SH")"
_blk_config="$(sed -n '/^# Conf keys by single-key extraction/,/^fi$/p' "$CONFIG_SH")"
_blk_update="$(sed -n '/^# Conf keys by single-key extraction/,/^fi$/p' "$UPDATE_SH")"
_blk_uninstall="$(sed -n '/^    # install.conf (canonical path since 0.0.10) — read by single-key/,/^    fi$/p' "$UNINSTALL_CORE")"
# uninstall-core carries the /etc literal INSIDE the block (it lives in
# un_context_load) — rewrite it to the scratch conf like the wrapper W4
# discipline; the other three sites read $INSTALL_CONF from the env.
_blk_uninstall="$(printf '%s\n' "$_blk_uninstall" |
    sed "s|/etc/opencode-permissions-kit/install.conf|$CSS_CONF|g")"

_css_evil='OPENCODE_USER=evil DEFAULT_USER=evil2 OPENCODE_GROUP=evil3 CONTAINER_BACKEND=evil4'

_out="$(css_drive "$_blk_status" 'VERSION=1.0.0
' $_css_evil)"
assert_eq "status.sh: caller exports die on a conf lacking the keys" \
    "U=[opencode] D=[] G=[] C=[] V=[1.0.0] I=[] OCP=[] DV=[]" "$_out"

_out="$(css_drive "$_blk_config" 'VERSION=1.0.0
' $_css_evil)"
assert_eq "config.sh: caller exports die on a conf lacking the keys" \
    "U=[opencode] D=[] G=[opencode] C=[] V=[1.0.0] I=[] OCP=[] DV=[]" "$_out"

# update.sh consumes DEFAULT_USER/OPENCODE_USER/OPENCODE_GROUP (plus the
# section-lib var keys below) — no backend keys, so the drive exports
# exactly its consumed set.
_out="$(css_drive "$_blk_update" 'VERSION=1.0.0
' OPENCODE_USER=evil DEFAULT_USER=evil2 OPENCODE_GROUP=evil3 OPENCHAMBER_POLICY=no)"
assert_eq "update.sh: caller exports die on a conf lacking the keys" \
    "U=[opencode] D=[] G=[] C=[] V=[] I=[1.0.0] OCP=[] DV=[]" "$_out"

# The section-lib var keys (the e2e 12k catch): OPENCHAMBER_POLICY feeds
# update-core's opt-in gate as a VARIABLE — the extraction must provide
# it when the conf stamps it, or the policy pin silently stops
# re-applying. DDEV_VERSION feeds status-core's ddev row fallback the
# same way.
_out="$(css_drive "$_blk_update" 'OPENCHAMBER_POLICY=yes
VERSION=2.0.0
' OPENCHAMBER_POLICY=no)"
assert_eq "update.sh: a stamped OPENCHAMBER_POLICY reaches update-core's gate (12k)" \
    "U=[opencode] D=[] G=[] C=[] V=[] I=[2.0.0] OCP=[yes] DV=[]" "$_out"

_out="$(css_drive "$_blk_status" 'DDEV_VERSION=1.25.6
')"
assert_eq "status.sh: a stamped DDEV_VERSION reaches the ddev row fallback" \
    "U=[opencode] D=[] G=[] C=[] V=[0.0.0] I=[] OCP=[] DV=[1.25.6]" "$_out"

_out="$(css_drive "$_blk_uninstall" 'VERSION=1.0.0
' OPENCODE_USER=evil DEFAULT_USER=evil2 OPENCODE_GROUP=evil3)"
assert_eq "uninstall-core: caller exports die on a conf lacking the keys" \
    "U=[opencode] D=[] G=[] C=[] V=[] I=[] OCP=[] DV=[]" "$_out"

# Metachar arm (representative site, status.sh — the wrapper has its own
# in test-opencode-as-opencode.sh): conf bytes stay DATA. A metachar
# line must not execute as the reading shell; the extracted value is
# the literal string.
_css_mark="$WORK/metachar-marker"
_out="$(css_drive "$_blk_status" "OPENCODE_USER=hi; touch $_css_mark
")"
if [ ! -e "$_css_mark" ] && [ "${_out#U=[hi; touch }" != "$_out" ]; then
    pass "status.sh: a metachar conf line stays data — no exec, literal value"
else
    fail "status.sh: metachar line executed or value mangled (out=$_out)"
fi
rm -f "$_css_mark"

# set -u arm (representative site): a $-expansion conf line must not
# abort a strict-mode reader — the U7 shape killed status.sh whole
# (rc 2) while it whole-file sourced the conf.
printf 'OPENCODE_USER=$XDG_RUNTIME_DIR\n' >"$CSS_CONF"
_css_u7_rc=0
_css_u7="$(env -u XDG_RUNTIME_DIR INSTALL_CONF="$CSS_CONF" PATH="$CSS_BIN" \
    sh -c 'set -u; eval "$1"; printf "U=[%s]\n" "${OPENCODE_USER:-}"' \
    sh "$_blk_status" 2>&1)" || _css_u7_rc=$?
if [ "$_css_u7_rc" -eq 0 ] && [ "$_css_u7" = 'U=[$XDG_RUNTIME_DIR]' ]; then
    pass "status.sh: set -u survives a \$-expansion conf line (literal value)"
else
    fail "status.sh: strict-mode reader aborted or value wrong (rc=$_css_u7_rc out=$_css_u7)"
fi

suite_done "conf-source-seam tests"
