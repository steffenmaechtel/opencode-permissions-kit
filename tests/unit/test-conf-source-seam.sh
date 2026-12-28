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
# source through two variable hops or through argv; carrier-mint
# gaps at exotic quote spellings (glued-quote and escaped-quote RHS
# shapes, (#1113 c H2) — zero corpus occurrences) — the per-site
# helper floors below still guard the seven converted sites
# directly. Verb-in-prose trade, documented (#1113 c H1): the cmd
# verb matches after any whitespace, so a prose string naming the
# conf ("cannot source $INSTALL_CONF" in an echo row) flags as a
# fail-loud false positive — the noise trade the carriers already
# take, extended to the verb; no real corpus line is near today.
# Carrier bias, by design (#1113 b E5/F5): ANY assignment naming the
# conf mints a carrier (the kit's own OPK_INSTALL_CONF convention
# included) and the set is name-sticky — a name reused for a legit
# sourced library flags loudly; zero carrier/use intersections today
# (recomputed round c with the v3 patterns), the noise trade is
# taken on purpose.
#
# Arms (numbered to match the section headers):
#   1.  corpus — zero live whole-file sources over the shipped shell
#                corpus (continuation-joined view, comment lines
#                skipped: a commented source is dead, the strip-gate
#                detector comment model); the scanner's rc is observed
#                through the shared capture helper — a dying python
#                fails the arm (#1113 a C1, b F1)
#   1b. scanner self-probes — the eleven escape spellings the reviews
#                probed (5 round-a + suffix, braced, glued, chain,
#                export-carrier, multi-assignment) redden the detector
#                at an exact count; a dying scanner reddens the rc arm
#   2.  floors — the conversion sites still carry their extraction
#                helpers, and the helper family keeps a site floor
#                (the whole 10-file family: 6 converted + the four
#                pre-existing extraction origins)
#   3.  drives — the caller-export leak stays closed per site (the
#                pre-init + extraction block, extracted and driven
#                hermetically under a controlled PATH whose injection
#                is itself pinned, #1113 b F2, and a bare environment —
#                ambient vars cannot reach a row, #1186); metachar
#                bytes stay data; a set -u reader survives a
#                $-expansion conf line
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
# substitution (the `(` prefix) and the eval-cat indirection; the
# verb takes whitespace or a directly-glued quote (#1113 b E1/E2).
cmd = re.compile(r'(^|[;&|)(\s])(?:\.|source)(?:\s+|(?=["\']))'
                 r'[^#\n]*(INSTALL_CONF|install\.conf)')
evl = re.compile(r'(^|[;&|)(\s])eval\s+[^#\n]*(INSTALL_CONF|install\.conf)')
# One-hop variable dataflow: ANY assignment on the line (several per
# line, export/local/readonly-prefixed included — #1113 b E1/E3)
# whose RHS names the conf mints a carrier; a later `.`/`source`
# command on exactly that name flags, whatever suffix the command
# line carries (redirects, chains — no EOL anchor, #1113 b E1/G1).
asn = re.compile(r'(?:^|[;}&(\s])(?:export\s+|local\s+|readonly\s+)?'
                 r'([A-Za-z_][A-Za-z0-9_]*)=(?:"[^"\n]*|\'[^\'\n]*|[^\s;&|()#"\']*)'
                 r'(?:INSTALL_CONF|[\w./-]*install\.conf)')
use = re.compile(r'(^|[;&|)(\s])(?:\.|source)(?:\s+|(?=["\']))'
                 r'["\']?\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?["\']?')
for path in sys.argv[1:]:
    try:
        src = open(path, encoding="utf-8", errors="replace").read()
    except OSError as e:
        print("%s: unreadable (%s)" % (path, e))
        continue
    joined = src.replace("\\\n", "")
    lines = joined.splitlines()
    carriers = set()
    for line in lines:
        if line.lstrip().startswith("#"):
            continue
        for m in asn.finditer(line):
            carriers.add(m.group(1))
    for lineno, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        if cmd.search(line) or evl.search(line):
            print("%s:%d: %s" % (path, lineno, line.strip()))
            continue
        for m in use.finditer(line):
            if m.group(2) in carriers:
                print("%s:%d: %s" % (path, lineno, line.strip()))
                break
PY
# THE capture shape both arms share (#1113 b F1): the die-arm drives
# THIS function — deleting the || rc capture here reds the die arm,
# not just the corpus arm.
_css_scan_run() {
    _css_scan_rc=0
    _css_rows="$(python3 "$@" 2>/dev/null)" || _css_scan_rc=$?
}
_css_scan_run "$_scan" "$@"
if [ "$_css_scan_rc" -ne 0 ]; then
    fail "corpus: scanner died (rc=$_css_scan_rc — python3 missing, run sh tests/check-host.sh, or a scan.py regression: re-create the scanner from this suite's heredoc and run it on one file for the traceback)"
elif [ -z "$_css_rows" ]; then
    pass "corpus: no whole-file install.conf source in shipped shell"
else
    fail "corpus: whole-file conf source(s) remain ($(printf '%s' "$_css_rows" | tr '\n' ';'))"
fi

# --- 1b. scanner self-probes: the escape spellings redden (#1113 a B1, b E1/E2) --
# The #1113 round-a review probed five escape shapes against the
# first-draft detector; the #1113 round-b pass probed the widening's
# own gaps (suffix, chain, braced, glued, export-prefixed,
# multi-assignment — six new spellings). These arms pin the full
# reach — sabotage shape: the constructs written EXACTLY as probed; a
# detector regression that loses an arm reds here, not in the corpus
# (the corpus is clean either way). The exact-count assert has zero
# tolerance both directions — a future deliberate spelling addition
# to the probe heredoc bumps the asserted count with it (the fail
# row prints n=<actual> for the diff).
_probe="$WORK/probe-escape.sh"
cat >"$_probe" <<'EOF'
_css_conf_v="/etc/opencode-permissions-kit/install.conf"
. "$_css_conf_v"
VAR="$(. "$INSTALL_CONF"; echo hi)"
eval "$(cat "$INSTALL_CONF")"
source "$INSTALL_CONF"
. "$INSTALL_CONF"
. "$_css_conf_v" 2>/dev/null
. "${_css_conf_v}"
."$_css_conf_v"
. "$_css_conf_v" || exit 1
export _css_e="$INSTALL_CONF"
. "$_css_e"
A=x _css_m="/etc/opencode-permissions-kit/install.conf"
. "$_css_m" >/dev/null 2>&1
EOF
_css_scan_run "$_scan" "$_probe"
_css_probe_n="$(printf '%s' "$_css_rows" | grep -c ':' || true)"
if [ "$_css_probe_n" -eq 11 ]; then
    pass "scanner: all eleven escape spellings flag (5 round-a + suffix, braced, glued, chain, export-carrier, multi-assignment)"
else
    fail "scanner: escape spelling(s) missed or double-counted (n=$_css_probe_n rows=$(printf '%s' "$_css_rows" | tr '\n' ';'))"
fi
# The rc arm (#1113 a C1, b F1): a dying scanner reddens THE shared
# capture helper the corpus arm runs — deleting its || rc capture
# reds this arm, not a re-implementation of the shape.
cat >"$WORK/scan-die.py" <<'PY'
import sys
sys.exit(3)
PY
_css_scan_run "$WORK/scan-die.py" "$_probe"
if [ "$_css_scan_rc" -ne 0 ]; then
    pass "scanner rc discipline: a dying python reddens the shared capture helper the corpus arm runs (#1113 a C1, b F1)"
else
    fail "scanner rc discipline: rc discarded in the shared helper (#1113 a C1, b F1)"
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
# The four extraction-origin files carry per-file pins too (#1178 T6):
# the union floor below is blind to a compensating swap between them
# (one site lost, another gained keeps the count at 10), so each origin
# pins its own construct — the floor stays as the collapse guard.
check_live "handover-core carries its extraction origin" "$LIB/sh/handover-core.sh" -qF 's/^$1=//p'
check_live "git-heal-core carries its extraction origin" "$LIB/sh/git-heal-core.sh" -qF 's/^$1=//p'
check_live "ddev-migrate carries its extraction origin" "$LIB/sh/ddev-migrate.sh" -qF 's/^$1=//p'
check_live "git-protection-core carries its extraction origin" "$LIB/sh/git-protection-core.sh" -qF 's/^$1=//p'

# Site floor over the helper family (a count, so it rides live_src):
# the repo reorg that empties the class must redden here, not pass
# green over zero sites.
# (#1113 a B3, b E6): handover-core's _ho_getconf is the idiom's origin
# site, and the three pre-existing family members ride the same floor —
# the union is the whole helper family (10 sites).
_nsites="$(live_src "$STATUS_SH" "$CONFIG_SH" "$UPDATE_SH" "$UNINSTALL_CORE" \
    "$WRAPPER" "$DAU" "$LIB/sh/handover-core.sh" "$LIB/sh/git-heal-core.sh" \
    "$LIB/sh/ddev-migrate.sh" "$LIB/sh/git-protection-core.sh" |
    grep -c 's/\^\$1=//p' || true)"
if [ "${_nsites:-0}" -ge 10 ]; then
    pass "floors: the helper family holds ${_nsites} sites (6 converted + handover/git-heal/ddev-migrate/git-protection extraction origins)"
else
    fail "floors: helper family collapsed (sites=${_nsites:-0})"
fi

# --- 2b. the OPK_INSTALL_CONF seam (#1172 U3, the pr-01165 round-1 gap) -------
# Every entry-level conf reader honors the override (the bin/opk /
# doctor.sh / ddev-as-opencode convention), and the raw stamp reads
# route through $INSTALL_CONF so the seam covers them too. Construct
# pins over the shipped bytes, the test-ddev-as-opencode seam-pin shape.
STATUS_CORE="$LIB/sh/status-core.sh"
check_live "status.sh honors the OPK_INSTALL_CONF seam" "$STATUS_SH" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "config.sh honors the OPK_INSTALL_CONF seam" "$CONFIG_SH" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "update.sh honors the OPK_INSTALL_CONF seam" "$UPDATE_SH" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "uninstall-core.sh honors the OPK_INSTALL_CONF seam" "$UNINSTALL_CORE" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "the wrapper honors the OPK_INSTALL_CONF seam" "$WRAPPER" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "setup-container-backend honors the OPK_INSTALL_CONF seam" "$SCB" \
    -qF 'INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"'
check_live "update.sh's KIT_CHANNEL stamp read rides INSTALL_CONF" "$UPDATE_SH" \
    -qF "s/^KIT_CHANNEL=//p' \"\$INSTALL_CONF\""
check_live "update.sh's VERSION stamp read rides INSTALL_CONF" "$UPDATE_SH" \
    -qF "s/^VERSION=//p' \"\$INSTALL_CONF\""
check_live "status-core's DDEV_DEV_OWNED read rides INSTALL_CONF" "$STATUS_CORE" \
    -qF "s/^DDEV_DEV_OWNED=//p' \"\$INSTALL_CONF\""
UPDATE_CORE_LIB="$LIB/sh/update-core.sh"
# Counted (a 2-site class: current_opencode_major + the sync_tui twin --
# a reverted site must red, not ride its sibling's presence).
_uc_maj="$(live_src "$UPDATE_CORE_LIB" | grep -cF "s/^OPENCODE_MAJOR=//p' \"\$INSTALL_CONF\"" || true)"
if [ "${_uc_maj:-0}" -eq 2 ]; then
    pass "update-core's major stamp reads ride INSTALL_CONF (both sites)"
else
    fail "update-core major stamp read seam drifted (sites=${_uc_maj:-0} want=2)"
fi

# --- 3. behavioral drives ------------------------------------------------------
# The leak drive extracts each site's conf-read block (the #497 d N2
# rewrite discipline: hermetic conf path, env-driven caller exports)
# and asserts the pre-init + extraction shape: caller exports die on a
# conf lacking the keys. The extraction anchors are the wave's block
# comments — one per site, drift-guarded by the helper greps above.
# (#1113 a A4, b F2): the drives eval EXTRACTED SHIPPED CODE, so
# they run under a CONTROLLED PATH — a scratch bin carrying the
# blocks' few externals (sh, tail) plus a RECORDING sed wrapper, never
# the inherited host PATH. The wrapper marks its own invocation: a
# drive run that resolves sed from the host PATH (a dropped PATH
# injection) leaves the marker absent and reddens the F2 arm below.
_css_real_sed="$(command -v sed)" || _css_real_sed="/usr/bin/sed"
CSS_BIN="$WORK/drive-bin"
mkdir -p "$CSS_BIN"
for _css_ext in sh tail; do
    _css_real="$(command -v "$_css_ext")" && ln -s "$_css_real" "$CSS_BIN/$_css_ext"
done
unset _css_ext _css_real
printf '#!/bin/sh\necho css-bin-sed >"%s"\nexec "%s" "$@"\n' \
    "$WORK/css-sed-marker" "$_css_real_sed" >"$CSS_BIN/sed"
chmod 755 "$CSS_BIN/sed"
CSS_CONF="$WORK/drive-install.conf"

css_drive() {
    # css_drive <block> <conf-body> [env assignments...] — eval the
    # block against the scratch conf, print the resolved keys. The
    # trace stub keeps the uninstall block (whose entry defines the
    # real trace) hermetic without the entry.
    # env -i (#1186): the drive runs on a BARE environment. A
    # controlled PATH alone still let ambient vars through — and GNU
    # make exports command-line variables into every recipe's env, so
    # the documented `make release VERSION=x.y.z` reached the rows'
    # ${VERSION:-} reads and reddened the V=[] pins below (local
    # release red / CI green; the 0.0.48 release-blocker class one
    # environment layer deeper — PATH then, ENV now). The arms' own
    # assignments still flow: they ride as env's explicit arguments,
    # applied on top of the bare env.
    _css_block="$1"
    _css_body="$2"
    shift 2
    printf '%s\n' "$_css_body" >"$CSS_CONF"
    env -i INSTALL_CONF="$CSS_CONF" PATH="$CSS_BIN" "$@" \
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

# (#1186) Hermeticity pin — an AMBIENT var cannot reach a row, pinned
# with a poisoned assignment prefix on the call, not with an arm
# argument: an argument would ride env's own list and survive -i, so it
# could never discriminate. The prefix reaches the drive exactly the
# way `make release VERSION=x.y.z`'s exported variable did (GNU make
# exports command-line variables into every recipe's env); it runs
# inside the $() subshell, so any function-call-assignment persistence
# difference between the shells stays confined there. Probed dash and
# bash: hermetic drive → row unchanged; drive without -i →
# V=[poisoned], red — CI included, no special invocation needed.
_out="$(VERSION=poisoned css_drive "$_blk_update" 'OPENCHAMBER_POLICY=yes
VERSION=2.0.0
' OPENCHAMBER_POLICY=no)"
assert_eq "css_drive: an ambient env var cannot reach a row (#1186 hermeticity)" \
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
# the literal string. (#1113 b F3, c I2: under the controlled PATH
# `touch` is unprovisioned BY DESIGN — provisioning it would weaken
# the hermeticity. The MARKER half of the assert is a belt that bites
# only in the COMPOUND world — a whole-file-source revert AND a
# dropped PATH injection together (only then does an exec reach a
# host-PATH touch); the load-bearing half is the literal-output
# compare, which reds an exec regression under every PATH.)
_css_mark="$WORK/metachar-marker"
_out="$(css_drive "$_blk_status" "OPENCODE_USER=hi; touch $_css_mark
")"
if [ ! -e "$_css_mark" ] && [ "${_out#U=[hi; touch }" != "$_out" ]; then
    pass "status.sh: a metachar conf line stays data — no exec, literal value"
else
    fail "status.sh: metachar line executed or value mangled (out=$_out)"
fi
rm -f "$_css_mark"

# (#1113 c I1) F2 canary 1 — css_drive's OWN PATH injection, asserted
# in isolation: the marker is reset FIRST, so the u7 arm's independent
# injection (below) cannot mask this path. Red direction: drop
# css_drive's PATH prefix → this drive resolves sed from the host →
# no marker here, red.
rm -f "${WORK:?}/css-sed-marker"
_out="$(css_drive "$_blk_status" 'VERSION=1.0.0
')"
if [ -f "$WORK/css-sed-marker" ]; then
    pass "F2 canary: css_drive's PATH injection answered (the wrapper minted the marker alone)"
else
    fail "F2 canary: css_drive runs under the host PATH — its injection is gone (#1113 b F2, c I1)"
fi

# set -u arm (representative site): a $-expansion conf line must not
# abort a strict-mode reader — the U7 shape killed status.sh whole
# (rc 2) while it whole-file sourced the conf.
printf 'OPENCODE_USER=$XDG_RUNTIME_DIR\n' >"$CSS_CONF"
# (#1113 b F2, c I1) F2 canary 2 — the u7 arm's OWN PATH injection:
# the reset leaves only this arm able to mint the marker before the
# assert below. Red direction: drop this env's PATH prefix → no
# marker, red.
rm -f "${WORK:?}/css-sed-marker"
_css_u7_rc=0
# env -i here too (#1186): the bare environment subsumes the former
# -u XDG_RUNTIME_DIR — the strict-mode simulation runs ambient-proof,
# not one-var-stripped.
_css_u7="$(env -i INSTALL_CONF="$CSS_CONF" PATH="$CSS_BIN" \
    sh -c 'set -u; eval "$1"; printf "U=[%s]\n" "${OPENCODE_USER:-}"' \
    sh "$_blk_status" 2>&1)" || _css_u7_rc=$?
if [ "$_css_u7_rc" -eq 0 ] && [ "$_css_u7" = 'U=[$XDG_RUNTIME_DIR]' ]; then
    pass "status.sh: set -u survives a \$-expansion conf line (literal value)"
else
    fail "status.sh: strict-mode reader aborted or value wrong (rc=$_css_u7_rc out=$_css_u7)"
fi

# (#1113 b F2, c I1): each injection path has now been asserted alone
# (canary 1 above, canary 2 here) — a partial drop of EITHER PATH
# prefix reds its own canary; the mutual masking the single shared
# marker allowed (c I1) is structurally closed.
if [ -f "$WORK/css-sed-marker" ]; then
    pass "F2 canary: the u7 arm's PATH injection answered (the wrapper minted the marker alone)"
else
    fail "F2 canary: the u7 arm runs under the host PATH — its injection is gone (#1113 b F2, c I1)"
fi

suite_done "conf-source-seam tests"
