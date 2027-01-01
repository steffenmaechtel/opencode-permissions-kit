#!/bin/sh
# Unit tests for the ddev database migration (issue #15):
# opencode-permissions-kit-lib/sh/ddev-migrate.sh + its install.sh wiring.
# Runs against the repo files as the CURRENT user — no root, no real ddev
# required (a fake ddev on PATH records the command sequence). Verifies:
#   - the registry parser (project_list.yaml for ddev >= 1.23 AND the
#     legacy global_config.yaml project_info/approot block)
#   - the root filter (only projects under registered roots)
#   - the omit_containers detection (inline + block YAML, project + global)
#   - the export loop: project NAME arguments (never paths), start ->
#     export-db -> stop per project (one at a time), final poweroff,
#     manifest OK/FAIL/SKIP bookkeeping, dump dir permissions, the
#     setup mkdir arms' named-cause rows (#1141 W3: dump dir + the
#     root-only stage abort rc-loud with their cause)
#   - the import loop: runs as opencode with backend DOCKER_HOST env
#   - install.sh wiring: flag, plan line, Step 4b BEFORE the .ddev
#     handover (order is the whole point — see issue #15), stamp
#   - status.sh / update.sh / Makefile / CI wiring
# Run: sh tests/unit/test-ddev-migrate.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="$SCRIPT_DIR/../../files"
MIG="$FILES/opencode-permissions-kit-lib/sh/ddev-migrate.sh"
BIN_MIG="$FILES/opencode-permissions-kit-lib/bin/ddev-migrate"
INSTALL="$FILES/install.sh"
# Phase literals (export wave, stamps, handover ordering) live in install-core.sh since #346 wave 3.
INSTALL_CORE="$FILES/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$FILES/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$FILES/opencode-permissions-kit-lib/sh/update-core.sh"
STATUS="$FILES/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$FILES/opencode-permissions-kit-lib/sh/status-core.sh"
DEPLOYLIB="$FILES/opencode-permissions-kit-lib/sh/deploy-lib.sh"
MAKEFILE="$SCRIPT_DIR/../../Makefile"
TEST_CI="$SCRIPT_DIR/../../.github/workflows/test-unit.yml"

# Shared harness (issue #394 adoption): pass/fail, colors, counters
# and the summary gate live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"
# AB7 (issue #1012 b AB7, class consistency): the find-fed chowns carry
# -- — steering is already impossible via the -name pins, the token is
# the class standard.
# AB7 + AC4 (issue #1012 b AB7, c AC4): COUNT-based over BOTH find-fed
# sites — an existence-only needle stays green when one site reverts.
_mig_ab7_n="$(live_src "$MIG" | grep -cF '-exec chown --' || true)"
if [ "${_mig_ab7_n:-0}" -eq 2 ]; then
    pass "migrate: both find-fed chowns carry -- (#1012 b AB7, c AC4)"
else
    fail "migrate: both find-fed chowns must carry -- (found ${_mig_ab7_n:-0} of 2) (#1012 b AB7, c AC4)"
fi

check_fail() {
    local desc="$1"
    shift
    if "$@"; then
        fail "$desc (expected absence, got a match)"
    else
        pass "$desc"
    fi
}

WORK=$(work_new)
# The suite-wide fixture root (sections 2/3 tree asserts, the export
# block, the maxmustermann region) is a registered work_new receiver
# (issue #1239): per-run scratch replaces the former shared fixed
# /var/tmp root whose mid-suite rm -rf made concurrent full-gate runs
# collide. Registered with the work registry — the central EXIT INT
# TERM trap in lib/harness.sh collects it.
ROOTS=$(work_new)
# Source-level absence pin over the suite's own bytes (RAW grep — even
# a commented-out fixed-root ref still counts: the inert-literal class
# of the tests/AGENTS.md "sandboxed at the source" rule). The needle
# is assembled at runtime so this pin's own lines cannot self-match
# (#1241 tail-pin idiom).
_mig1239_tok='opencode-ddev-mig-'"roots"
check_absent "fixture root is per-run scratch — no fixed-root token (#1239)" \
    "$SCRIPT_DIR/test-ddev-migrate.sh" -qF "$_mig1239_tok"

echo ""
echo "ddev database migration Tests (issue #15)"
echo "========================================"
echo ""

# --- 1. registry parser --------------------------------------------------------

# _ddev_migrate_show backslash leg (#670 a M1): a LITERAL backslash
# survives the printable-range scrub, and the kit's rows render through
# echo — dash's variant interprets `\033`-style escapes, re-materializing
# the raw ESC byte at display time. The display form collapses backslash
# runs to '?' so no echo variant can re-open the escape surface.
SHOW1=$(sh -c '. "$1" && _ddev_migrate_show "$2"' _ "$MIG" 'p\033[31mX')
assert_eq "scrub collapses literal backslashes (#670 a M1)" 'p?033[31mX' "$SHOW1"
SHOW2=$(sh -c '. "$1" && _ddev_migrate_show "$2"' _ "$MIG" "$(printf 'a\tb\233c')")
assert_eq "scrub keeps the non-printable collapse (TAB/CSI)" 'a?b?c' "$SHOW2"
# _ddev_migrate_show LF leg (#943, the #925 r1 A1 class): 0x0A is sed's
# record separator — the pattern classes can never match it in-line, so
# a planted LF passed byte-identical and row-split whatever row
# rendered the value (the second line fully attacker-chosen). The tr
# leg translates it to 0x01 first: the display form stays ONE line, the
# LF collapsed like every other control byte. MID-value LF — a trailing
# LF would be capture-stripped by the substitution and the leg could
# never red (the same probe spelling as the #925 D4+D7 drive).
SHOW3=$(sh -c '. "$1" && _ddev_migrate_show "$2"' _ "$MIG" "$(printf 'a\nb')")
assert_eq "scrub collapses the planted LF into one line (#943)" 'a?b' "$SHOW3"

mkdir -p "$WORK/devhome/.ddev"
cat >"$WORK/devhome/.ddev/global_config.yaml" <<YML
last_used_version: v1.24.1
project_info:
  alpha:
    approot: $ROOTS/vhosts/alpha
  beta:
    approot: "$ROOTS/vhosts/client/beta"
  outside:
    approot: $ROOTS/elsewhere/outside
webimage: ddev/ddev-webserver
YML

RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/devhome/.ddev") || true
assert_eq "registry parser reads name|approot pairs (quoted + unquoted)" \
    "alpha|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta
outside|$ROOTS/elsewhere/outside" "$RESULT"

# pr-01163 c E1: the registry scanner's awk (and its list_has_db twin)
# reads ddev conf yaml behind only a -f gate — the family stderr guard
# applies here too: the registry arm runs as ANY user (bin
# ddev-migrate registry is a read-only diagnostics arm), so a
# foreign-registry perm-skew (-f true, open denied) would print awk's
# open error into the diagnostics. Behavioral mode-000 drive: the
# reader returns rc 0, empty output, silent. Channel-split: the
# sibling registry drives capture NO stderr at all (it leaks to the
# suite stream) — this arm owns the split, and only its noise leg plus
# the count floor below guard the fix's stderr behavior.
# Non-root model: root reads mode 000 silently — disclosed skip.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/noperm-home/.ddev"
    printf 'project_info:\n  alpha:\n    approot: /tmp/x\n' >"$WORK/noperm-home/.ddev/project_list.yaml"
    chmod 000 "$WORK/noperm-home/.ddev/project_list.yaml"
    _nprc=0
    _npout="$(sh -c '. "$1" && ddev_migrate_registry "$2"' _ "$MIG" \
        "$WORK/noperm-home/.ddev" 2>"$WORK/noperm-registry.err")" || _nprc=$?
    assert_eq "registry scan: an unreadable conf reads empty, fail-soft rc 0 (pr-01163 c E1)" \
        "0" "$_nprc"
    assert_eq "registry scan: an unreadable conf yields no rows (pr-01163 c E1)" \
        "" "$_npout"
    assert_eq "registry scan: an unreadable conf leaks no awk open noise (pr-01163 c E1)" \
        "0" "$(grep -c 'Permission denied' "$WORK/noperm-registry.err" || true)"
    rm -rf "${WORK:?}/noperm-home"
else
    echo "  pin skipped: the pr-01163 c E1 mode-000 leg needs an unprivileged reader (root reads mode 000)"
fi
# pr-01163 c E1 floor: BOTH ddev-migrate awk closings carry the family
# stderr guard (the scanner + its list_has_db twin — the file's only
# two "' \"$1\"" operand lines), counted through live_src so a reverted
# OR full-line-commented guard drops the count and reds (a trailing
# in-place comment stays live — the #244 h W6 residual).
_mig_e1_n="$(live_src "$MIG" | grep -cF "' \"\$1\" 2>/dev/null" || true)"
assert_eq "registry + has_db awk reads carry the family stderr guard, both sites (pr-01163 c E1)" \
    "2" "$_mig_e1_n"

# issue #1126 a A3 (pr-1126 round a): the registry approot reader
# strips the yaml comment-after-value spelling and trims trailing
# whitespace like its sibling scalar readers — a hand-edited registry
# line used to emit a corrupted approot and the project dropped from
# the export candidates. A glued `#` stays part of the path (#843
# settle convention). The trailing-whitespace case rides a printf
# append so the load-bearing bytes stay visible (\040 spells).
mkdir -p "$WORK/reg934/.ddev"
cat >"$WORK/reg934/.ddev/project_list.yaml" <<'YML'
shop:
    approot: /tmp/reg934-shop   # hand note
api934: # inline note
    approot: /tmp/reg934-api
glue:
    approot: /tmp/reg934-glue#tag
YML
printf 'tws:\n    approot: /tmp/reg934-tws\040\040\040\n' >>"$WORK/reg934/.ddev/project_list.yaml"
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/reg934/.ddev") || true
assert_eq "registry: approot comment + trailing whitespace read clean (#1126 a A3)" \
    "shop|/tmp/reg934-shop
api934|/tmp/reg934-api
glue|/tmp/reg934-glue#tag
tws|/tmp/reg934-tws" "$RESULT"

# issue #1126 b R1 (pr-1126 round b): a quoted approot value carrying a
# space-preceded `#` is a ddev-writable shape (a conformant yaml
# emitter quotes any scalar carrying it) — the comment strip must not
# truncate it. The pre-R1 strip did; the emitted value reads whole,
# quotes stripped.
cat >"$WORK/reg934/.ddev/project_list.yaml" <<'YML'
q934:
    approot: "/tmp/reg934-q #1 project"
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/reg934/.ddev") || true
assert_eq "registry: quoted approot value with hash reads whole (#1126 b R1)" \
    "q934|/tmp/reg934-q #1 project" "$RESULT"

# issue #1126 c T1 (pr-1126 round c): single quotes are what conformant
# yaml emitters write for scalars carrying a space-preceded hash — the
# wrapping quote PAIR is removed for BOTH spellings and the value
# reaches candidacy whole (the pre-T1 quote strip handled double
# quotes only, so the single-quoted member kept its quote chars and
# the dir test dropped the project).
cat >"$WORK/reg934/.ddev/project_list.yaml" <<'YML'
sq934:
    approot: '/tmp/reg934-sq #1 x'
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/reg934/.ddev") || true
assert_eq "registry: single-quoted approot value with hash reads whole (#1126 c T1)" \
    "sq934|/tmp/reg934-sq #1 x" "$RESULT"

# issue #1126 c T2 (pr-1126 round c): the scanner emits no awk warnings
# on stderr — the wave-b guard spelled the quote class as a regex
# literal and gawk printed `regexp escape sequence not a known regexp
# operator` on every scan (gawk hosts; silent-but-green elsewhere).
: >"$WORK/reg934/stderr.txt"
sh -c '. "$1" && _ddev_migrate_scan_registry "$2" >/dev/null' \
    _ "$MIG" "$WORK/reg934/.ddev/project_list.yaml" 2>"$WORK/reg934/stderr.txt"
if [ -s "$WORK/reg934/stderr.txt" ]; then
    fail "registry scan emits no awk warnings on stderr (#1126 c T2)"
else
    pass "registry scan emits no awk warnings on stderr (#1126 c T2)"
fi

# --- 2. root filter --------------------------------------------------------------

# Fixtures are written sandboxed at the source (maintainer directive
# 2026-10-04, 0.0.42f C3): unit suites never carry real-tree literals —
# not even inert ones an earlier sed would have rewritten.
mkdir -p $ROOTS/vhosts/alpha $ROOTS/vhosts/client/beta $ROOTS/elsewhere/outside 2>/dev/null || true

RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome/.ddev" "$ROOTS/vhosts") || true
assert_eq "root filter keeps only projects under the registered roots" \
    "alpha|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta" "$RESULT"

# Nonexistent approots are dropped (stale registry entries).
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome/.ddev" "/does/not/exist") || true
assert_eq "root filter with no matching dirs yields nothing" "" "$RESULT"

# A "/" root element (issue #728 M2): the membership pattern strips to
# the empty string. Under dash (the CI lane's sh) the case alternative
# degenerated to the glob /* — every absolute approot counted as
# under-roots, the whole registry exported, the outside warning never
# fired (under bash-as-sh the quoted-empty pattern matched nothing;
# the pins' pre-fix red exists only in the dash lane). The
# stripped-empty guard (#677 WO-2 shape) SKIPS the element: "/" alone
# matches nothing, and a legitimate root after it still decides
# membership — the skip shape, not a whole-call refusal.
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome/.ddev" "/") || true
assert_eq "root filter skips a / root — never a membership root (#728 M2)" "" "$RESULT"

RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\" \"\$4\"" _ "$MIG" "$WORK/devhome/.ddev" "/" "$ROOTS/vhosts") || true
assert_eq "root filter keeps the real root behind a skipped / element (#728 M2)" \
    "alpha|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta" "$RESULT"

# The outside twin: with / skipped every registry project reports
# outside — the warning the silent whole-registry take-over suppressed.
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_outside \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome/.ddev" "/") || true
assert_eq "outside filter with a / root lists every project (#728 M2)" \
    "alpha
beta
outside" "$RESULT"

# (#824 D9) the missing twin: registry entries UNDER the roots whose
# approot dir is gone — the dir filter (ddev_migrate_projects) drops
# them silently and the outside filter does not cover them. Own fixture
# home (one existing dir, one gone): the helper names only the gone
# entry, with its approot (the export warning renders name — path).
mkdir -p "$WORK/gonehome/.ddev" "$WORK/gonearea/real/.ddev"
cat >"$WORK/gonehome/.ddev/global_config.yaml" <<YML
project_info:
  real:
    approot: $WORK/gonearea/real
  gone:
    approot: $WORK/gonearea/vanished
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_missing \"\$2\" \"\$3\"" _ "$MIG" "$WORK/gonehome/.ddev" "$WORK/gonearea") || true
assert_eq "missing filter names the gone-dir entry with its approot (#824 D9)" \
    "gone|$WORK/gonearea/vanished" "$RESULT"
# (R-a7) the "-d exists" negative leg, actually executed: a home whose
# only under-roots entry EXISTS empties via the dir check — the former
# pin drove a root with no registered entries at all, so the ROOT filter
# emptied it and the named leg never ran.
mkdir -p "$WORK/realhome/.ddev"
cat >"$WORK/realhome/.ddev/global_config.yaml" <<YML
project_info:
  real:
    approot: $WORK/gonearea/real
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_missing \"\$2\" \"\$3\"" _ "$MIG" "$WORK/realhome/.ddev" "$WORK/gonearea") || true
assert_eq "missing filter empties via the dir-exists leg (R-a7)" "" "$RESULT"

# --- 2b. ddev >= 1.23 registry: standalone project_list.yaml -----------------------
# ddev >= 1.23.0 (commit 94d77509a) keeps the project list in its own
# project_list.yaml — top-level name map, 4-space indent as written by
# ddev's yaml.Marshal — and clears the legacy project_info: block in
# global_config.yaml on first run. The parser must read BOTH layouts.
mkdir -p "$WORK/devhome123/.ddev"
cat >"$WORK/devhome123/.ddev/project_list.yaml" <<YML
client07-test-260605:
    approot: $ROOTS/vhosts/alpha
    used_host_ports: []
beta:
    approot: "$ROOTS/vhosts/client/beta"
outside:
    approot: $ROOTS/elsewhere/outside
YML
printf 'last_started_version: v1.25.2\nwebimage: ddev/ddev-webserver\n' >"$WORK/devhome123/.ddev/global_config.yaml"

RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/devhome123/.ddev") || true
assert_eq "registry parser reads the ddev >= 1.23 project_list.yaml (quoted + unquoted)" \
    "client07-test-260605|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta
outside|$ROOTS/elsewhere/outside" "$RESULT"

RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome123/.ddev" "$ROOTS/vhosts") || true
assert_eq "root filter applies to project_list.yaml projects too" \
    "client07-test-260605|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta" "$RESULT"

# (R-b5) the missing leg on the MODERN layout: a project_list.yaml
# registry with one gone under-roots entry and one existing one names
# exactly the gone entry — the layout twin of the global_config pins.
mkdir -p "$WORK/modernmiss/.ddev" "$WORK/modernmiss-roots/realentry"
cat >"$WORK/modernmiss/.ddev/project_list.yaml" <<YML
goneentry:
    approot: $WORK/modernmiss-roots/goneentry
realentry:
    approot: $WORK/modernmiss-roots/realentry
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_missing \"\$2\" \"\$3\"" _ "$MIG" "$WORK/modernmiss/.ddev" "$WORK/modernmiss-roots") || true
assert_eq "missing filter names the gone entry on the project_list.yaml layout (R-b5)" \
    "goneentry|$WORK/modernmiss-roots/goneentry" "$RESULT"

# Both layouts side by side (mid-migration home): entries from both
# files are emitted — duplicates are tolerated downstream (the export
# resume logic skips projects already in the manifest).
mkdir -p $ROOTS/vhosts/gamma
cat >"$WORK/devhome123/.ddev/global_config.yaml" <<YML
project_info:
  legacy-only:
    approot: $ROOTS/vhosts/gamma
YML
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_projects \"\$2\" \"\$3\"" _ "$MIG" "$WORK/devhome123/.ddev" "$ROOTS/vhosts") || true
assert_eq "legacy and modern registry files are BOTH scanned" \
    "client07-test-260605|$ROOTS/vhosts/alpha
beta|$ROOTS/vhosts/client/beta
legacy-only|$ROOTS/vhosts/gamma" "$RESULT"

# ddev creates an EMPTY project_list.yaml on fresh homes — no projects.
printf 'last_started_version: v1.25.2\n' >"$WORK/devhome123/.ddev/global_config.yaml"
: >"$WORK/devhome123/.ddev/project_list.yaml"
RESULT=$(sh -c ". \"\$1\" && ddev_migrate_registry \"\$2\"" _ "$MIG" "$WORK/devhome123/.ddev") || true
assert_eq "empty project_list.yaml + bare global config yields nothing" "" "$RESULT"

# --- 2c. ddev_migrate_done: both registry layouts count ----------------------------
# DDEV_MIG_OC_HOME pins the check to the fixture (real path is always
# /home/<opencode-user>).
done_check() { sh -c ". \"\$1\" && if DDEV_MIG_OC_HOME=\"\$2\" ddev_migrate_done oc; then echo yes; else echo no; fi" _ "$MIG" "$1"; }
mkdir -p "$WORK/ochome/.ddev"

printf 'last_started_version: v1.25.2\n' >"$WORK/ochome/.ddev/global_config.yaml"
: >"$WORK/ochome/.ddev/project_list.yaml"
assert_eq "done: bare modern home (empty list) is NOT done" "no" "$(done_check "$WORK/ochome")"

printf 'shopware:\n    approot: /tmp/shopware\n' >"$WORK/ochome/.ddev/project_list.yaml"
assert_eq "done: project_list.yaml entries count" "yes" "$(done_check "$WORK/ochome")"

rm -f "${WORK:?}/ochome/.ddev/project_list.yaml"
printf 'project_info:\n  p:\n    approot: /tmp/p\n' >"$WORK/ochome/.ddev/global_config.yaml"
assert_eq "done: legacy project_info block counts" "yes" "$(done_check "$WORK/ochome")"

rm -rf "${WORK:?}/devhome123" "${WORK:?}/ochome"

# --- 3. omit_containers detection -------------------------------------------------

# The helper mirrors the export loop's PRODUCTION caller shape: the RAW
# home operand with .ddev appended AT THE CALL (the old contract-shape
# spelling — passing the .ddev dir directly — masked the shipped
# caller's raw-home mis-shape: the global-omit pins went green while
# production resolved <home>/global_config.yaml, which never exists;
# issue #934 D5).
has_db() { sh -c ". \"\$1\" && if ddev_migrate_has_db \"\$2\" \"\$3/.ddev\"; then echo yes; else echo no; fi" _ "$MIG" "$1" "$WORK/devhome"; }

mkproj() {
    mkdir -p "$WORK/$1/.ddev"
    printf '%s\n' "$2" >"$WORK/$1/.ddev/config.yaml"
}

mkproj p1 'name: p1
type: typo3'
assert_eq "project without omit_containers HAS a db" "yes" "$(has_db "$WORK/p1")"

mkproj p2 'omit_containers: [db, ddev-ssh-agent]'
assert_eq "inline omit_containers [db] has NO db" "no" "$(has_db "$WORK/p2")"

mkproj p3 'omit_containers:
  - db
  - ddev-ssh-agent'
assert_eq "block omit_containers (- db) has NO db" "no" "$(has_db "$WORK/p3")"

mkproj p4 'omit_containers: [ddev-ssh-agent]'
assert_eq "omit_containers without db keeps the db" "yes" "$(has_db "$WORK/p4")"

mkproj p5 'omit_containers: []
docroot: public'
assert_eq "empty inline list keeps the db" "yes" "$(has_db "$WORK/p5")"

mkproj p6 'omit_containers:
  - ddev-ssh-agent'
assert_eq "block list without db keeps the db" "yes" "$(has_db "$WORK/p6")"

# issue #843 family settle: the key line strips BOTH yaml comment
# positions — comment-after-value (the ddev-hosts list readers
# convention) and comment-as-value. Both shapes resolved before
# through other paths (the inline `]`-strip / the leading strip); the
# pins keep them from regressing while the conventions align.
mkproj p843a 'omit_containers: [db, ddev-ssh-agent] # note'
assert_eq "inline omit_containers with trailing comment has NO db (#843)" "no" "$(has_db "$WORK/p843a")"

mkproj p843b 'omit_containers: # none
  - db'
assert_eq "block omit_containers after comment-as-value has NO db (#843)" "no" "$(has_db "$WORK/p843b")"

mkproj p843c '"omit_containers": [db, ddev-ssh-agent]'
assert_eq "quoted omit_containers has NO db (#868 a W1)" "no" "$(has_db "$WORK/p843c")"

mkproj p843d 'omit_containers : [db]'
assert_eq "space-before-colon omit_containers has NO db (#868 a W3)" "no" "$(has_db "$WORK/p843d")"

mkproj p843e 'omit_containers:
  - '"'"'db'"'"''
assert_eq "single-quoted block omit item has NO db (#868 b Q3)" "no" "$(has_db "$WORK/p843e")"

# issue #934 D1: trailing-whitespace block scalars and wrapped flow
# lists are VALID yaml spellings ddev resolves — the exact match / the
# first-fragment exit read the db omission as absent and the export
# cycle ran against a db-less project. Trailing whitespace is spelled
# with printf octal escapes so the load-bearing bytes stay visible.
mkproj p934a "$(printf 'omit_containers:\n  - db\040\040')"
assert_eq "block omit_containers with trailing whitespace has NO db (#934)" "no" "$(has_db "$WORK/p934a")"

mkproj p934b "$(printf 'omit_containers:\n  - ddev-ssh-agent\040\040')"
assert_eq "block list with trailing whitespace without db keeps the db (#934)" "yes" "$(has_db "$WORK/p934b")"

mkproj p934c 'omit_containers: [ddev-ssh-agent,
 db]'
assert_eq "wrapped flow list with db in the continuation has NO db (#934)" "no" "$(has_db "$WORK/p934c")"

# issue #1173: a flow list ENTIRELY on its own line under the
# empty-value key is a VALID spelling ddev (yaml.v3) resolves — the
# inlist block recognized only "- item" lines and silently skipped
# it, so the db omission went unseen.
mkproj p1173a 'omit_containers:
  [db, ddev-ssh-agent]'
assert_eq "own-line flow omit_containers has NO db (#1173)" "no" "$(has_db "$WORK/p1173a")"

mkproj p1173b 'omit_containers:
  [ddev-ssh-agent]'
assert_eq "own-line flow list without db keeps the db (#1173)" "yes" "$(has_db "$WORK/p1173b")"

printf 'omit_containers_global: [db]\n' >"$WORK/devhome/.ddev/global_config.yaml"
assert_eq "global omit_containers_global [db] has NO db" "no" "$(has_db "$WORK/p1")"
printf 'omit_containers_global:\n  - db\n' >"$WORK/devhome/.ddev/global_config.yaml"
assert_eq "global block omit has NO db" "no" "$(has_db "$WORK/p1")"
rm -f "${WORK:?}/devhome/.ddev/global_config.yaml"
assert_eq "missing global config keeps the db" "yes" "$(has_db "$WORK/p1")"

# The helper above mirrors the export loop's caller shape; this static
# pin holds the SHIPPED call to the same shape — a revert to the raw
# home would re-mask the global-omit gate behind green harness pins
# (issue #934 D5).
check_live "export loop passes the .ddev home to has_db (production caller shape, #934 D5)" \
    "$MIG" -qF 'ddev_migrate_has_db "$dm_ar" "$dm_home/.ddev"'

# --- 4. export loop with a fake ddev ----------------------------------------------
# The fake ddev logs every invocation; export-db writes the dump to the
# --file= path it receives. ddev commands must address projects by NAME
# (registry key), never by path.
mkdir -p "$WORK/bin"
cat >"$WORK/bin/ddev" <<'FAKE'
#!/bin/sh
# Stdin eater (regression: real ddev reads stdin — prompt/TUI probing —
# and silently consumed the export loop's project list: ONE dump per
# run, resume picked the next each time). Enabled explicitly so local
# runs with a terminal don't hang on it.
[ -n "${DDEV_EAT_STDIN:-}" ] && cat > /dev/null
echo "ddev:$*" >> "$DDEV_LOG"
if [ "$1" = "export-db" ]; then
    for a in "$@"; do
        case "$a" in
            --file=*) printf 'FAKEDUMP\n' > "${a#--file=}" ;;
        esac
    done
fi
# "broken" simulates an old production project that no longer starts —
# but only while the DDEV_FAKE_BROKEN marker exists (so a second run can
# simulate "user fixed the project and re-ran install.sh).
if [ "$1" = "start" ] && [ "$2" = "broken" ] && [ -n "${DDEV_FAKE_BROKEN:-}" ]; then
    echo "Failed to start broken: fixture failure" >&2
    exit 1
fi
# "nodbrt" has a db-less runtime (no omit_containers entry, but the db
# service never existed — ddev fails export-db with a classifiable error).
if [ "$1" = "export-db" ] && [ "$2" = "nodbrt" ]; then
    echo "Error: failed to export database for nodbrt: unable to export db: service db does not exist in project nodbrt (state=doesnotexist)" >&2
    exit 1
fi
# DDEV_FAKE_SWAP=<project>:<target> (#264): simulates a mid-export
# operand swap in the gate->export window — export-db writes the dump
# FIRST, then the operand is replaced by a symlink to <target> (what a
# live agent can do between the loop-top gate and ddev opening the
# file). The victim is never written through: only the dump the stub
# just wrote is unlinked.
if [ -n "${DDEV_FAKE_SWAP:-}" ] && [ "$1" = "export-db" ] &&
    [ "$2" = "${DDEV_FAKE_SWAP%%:*}" ]; then
    _sw_tgt=${DDEV_FAKE_SWAP#*:}
    for a in "$@"; do
        case "$a" in
            --file=*) rm -f "${a#--file=}"; ln -s "$_sw_tgt" "${a#--file=}" ;;
        esac
    done
fi
exit 0
FAKE
chmod +x "$WORK/bin/ddev"

# Two exportable projects + one db-less project + one BROKEN project
# (start fails — the loop must continue with the others) + one project
# whose db service does not exist at runtime (export-db fails with
# ddev's "service db does not exist" — classified SKIP, not FAIL).
rm -rf "${ROOTS:?}"
for _p in alpha gamma nodb broken nodbrt; do
    mkdir -p "$ROOTS/vhosts/$_p/.ddev"
done
mkdir -p "$WORK/devhome/.ddev"
cat >"$WORK/devhome/.ddev/global_config.yaml" <<YML
project_info:
  alpha:
    approot: $ROOTS/vhosts/alpha
  gamma:
    approot: $ROOTS/vhosts/gamma
  nodb:
    approot: $ROOTS/vhosts/nodb
  broken:
    approot: $ROOTS/vhosts/broken
  nodbrt:
    approot: $ROOTS/vhosts/nodbrt
  gone:
    approot: $ROOTS/vhosts/gone
YML
printf 'name: alpha\ntype: typo3\n' >$ROOTS/vhosts/alpha/.ddev/config.yaml
printf 'name: gamma\ntype: php\n' >$ROOTS/vhosts/gamma/.ddev/config.yaml
printf 'omit_containers: [db]\n' >$ROOTS/vhosts/nodb/.ddev/config.yaml
printf 'name: broken\ntype: typo3\n' >$ROOTS/vhosts/broken/.ddev/config.yaml
printf 'name: nodbrt\ntype: typo3\n' >$ROOTS/vhosts/nodbrt/.ddev/config.yaml

# Run the library export directly with a controlled backup root; the sudo
# detour is shimmed (CI runs unprivileged) by overriding the run-as helper
# after sourcing. DDEV_MIG_DEV_HOME pins the registry to the fixture (the
# current user may BE "opencode" with a real registry on kit workspaces).
# The "opencode user" argument is root so the handed-over guard (stat
# owner == oc user) never fires for the current-user fixtures.
cat >"$WORK/run-export.sh" <<'WRAP'
#!/bin/sh
. "$1"
_ddev_migrate_run_as() {
    shift 1
    "$@"
}
ddev_migrate_export "$2" "$3" "$4" "$5"
WRAP

OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" DDEV_FAKE_BROKEN=1 DDEV_EAT_STDIN=1 \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null) || true
DUMP_DIR=$(ls -1d "$WORK/backups"/ddev-migration-* 2>/dev/null | tail -1)

check "export produced a dump directory" test -n "$DUMP_DIR"
check "dump for project alpha exists" test -s "$DUMP_DIR/alpha.sql.gz"
check "dump for project gamma exists" test -s "$DUMP_DIR/gamma.sql.gz"
check_fail "no dump for the db-less project nodb" test -e "$DUMP_DIR/nodb.sql.gz"

# (#824 D9) the gone-approot registry entry is named in the export's
# summary (neither dumped nor dumpable — the operator still gets the
# name and the vanished path, scrubbed render: name — approot).
if printf '%s' "$OUT" | grep -q 'have a MISSING approot' &&
    printf '%s' "$OUT" | grep -qF "gone — $ROOTS/vhosts/gone"; then
    pass "export names registry projects with a missing approot (#824 D9)"
else
    fail "export must name registry projects with a missing approot (#824 D9, out=$(printf '%s' "$OUT" | grep -A1 'MISSING approot'))"
fi

# (R-a1) the placement leg, executed: a registry whose under-roots
# entries are ALL gone empties dm_list, so the export takes the
# "no ddev projects" early return — the missing-approot warning must
# fire BEFORE it and name the entries (the round-a placement bug said
# "no ddev projects" and never named them).
mkdir -p "$WORK/allgone/.ddev"
cat >"$WORK/allgone/.ddev/global_config.yaml" <<YML
project_info:
  vanished1:
    approot: $ROOTS/vhosts/gone1
  vanished2:
    approot: $ROOTS/vhosts/gone2
YML
_agrc=0
AG_OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups-ag" DDEV_LOG="$WORK/ag-ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/allgone" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null) || _agrc=$?
_ag_first=$(printf '%s' "$AG_OUT" | grep -n 'have a MISSING approot\|no ddev projects' | head -1)
if printf '%s' "$AG_OUT" | grep -qF "vanished1 — $ROOTS/vhosts/gone1" &&
    printf '%s' "$AG_OUT" | grep -q 'no ddev projects under the registered roots' &&
    case "$_ag_first" in *MISSING\ approot*) true ;; *) false ;; esac then
    pass "export warns FIRST when every under-roots entry is gone (R-a1)"
else
    fail "export must name gone entries before the no-projects return (R-a1, rc=${_agrc:-0}, first=$_ag_first, out=$AG_OUT)"
fi

# (R-b4) the outside twin, placed the same way: entries OUTSIDE the roots
# must be named BEFORE the "no ddev projects" early return — the placement
# the R-a1 move gave the missing leg now covers both legs. The approots
# exist but sit outside the roots operand ($WORK is scratch, never under
# the fixed root).
mkdir -p "$WORK/alloutside/.ddev" "$WORK/elsewhere/one" "$WORK/elsewhere/two"
cat >"$WORK/alloutside/.ddev/global_config.yaml" <<YML
project_info:
  outside1:
    approot: $WORK/elsewhere/one
  outside2:
    approot: $WORK/elsewhere/two
YML
_aorc=0
AO_OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups-ao" DDEV_LOG="$WORK/ao-ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/alloutside" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null) || _aorc=$?
_ao_first=$(printf '%s' "$AO_OUT" | grep -n 'are OUTSIDE the given roots\|no ddev projects' | head -1)
if printf '%s' "$AO_OUT" | grep -qF 'outside1' &&
    printf '%s' "$AO_OUT" | grep -qF 'outside2' &&
    printf '%s' "$AO_OUT" | grep -q 'no ddev projects under the registered roots' &&
    case "$_ao_first" in *OUTSIDE\ the\ given\ roots*) true ;; *) false ;; esac then
    pass "export names outside-roots entries BEFORE the no-projects return (R-b4)"
else
    fail "export must name outside entries before the no-projects return (R-b4, rc=${_aorc:-0}, first=$_ao_first, out=$AO_OUT)"
fi

# (R-b4/R-b6) mixed registry, order pinned: MISSING prints before OUTSIDE,
# both before the no-projects return.
mkdir -p "$WORK/mixedwo/.ddev" "$WORK/elsewhere/three"
cat >"$WORK/mixedwo/.ddev/global_config.yaml" <<YML
project_info:
  goneproj:
    approot: $ROOTS/vhosts/gone3
  farproj:
    approot: $WORK/elsewhere/three
YML
_mwrc=0
MW_OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups-mw" DDEV_LOG="$WORK/mw-ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/mixedwo" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null) || _mwrc=$?
_mw_missing=$(printf '%s' "$MW_OUT" | grep -n 'have a MISSING approot' | head -1 | cut -d: -f1)
_mw_outside=$(printf '%s' "$MW_OUT" | grep -n 'are OUTSIDE the given roots' | head -1 | cut -d: -f1)
_mw_return=$(printf '%s' "$MW_OUT" | grep -n 'no ddev projects' | head -1 | cut -d: -f1)
if [ -n "$_mw_missing" ] && [ -n "$_mw_outside" ] && [ -n "$_mw_return" ] &&
    [ "$_mw_missing" -lt "$_mw_outside" ] && [ "$_mw_outside" -lt "$_mw_return" ]; then
    pass "export warns MISSING before OUTSIDE before the no-projects return (R-b4/R-b6)"
else
    fail "warning order wrong (R-b4/R-b6, missing=$_mw_missing outside=$_mw_outside return=$_mw_return, out=$MW_OUT)"
fi

# Per project: start -> export-db -> stop (one at a time); ONE poweroff at
# the end. ddev is called with project NAMES, never paths.
assert_eq "exactly one final poweroff" \
    "1" "$(grep -c 'ddev:poweroff' "$WORK/ddev.log")"
assert_eq "alpha sequence is start -> export-db -> stop (by name)" \
    "ddev:start alpha ddev:export-db alpha --file=$DUMP_DIR/alpha.sql.gz ddev:stop alpha" \
    "$(grep -E 'ddev:(start|export-db|stop) alpha' "$WORK/ddev.log" | tr '\n' ' ' | sed 's/ $//')"
assert_eq "gamma sequence is start -> export-db -> stop (by name)" \
    "ddev:start gamma ddev:export-db gamma --file=$DUMP_DIR/gamma.sql.gz ddev:stop gamma" \
    "$(grep -E 'ddev:(start|export-db|stop) gamma' "$WORK/ddev.log" | tr '\n' ' ' | sed 's/ $//')"
check_fail "ddev is never called with a project PATH" \
    sh -c "grep -q 'start /var/tmp' \"\$1\"" _ "$WORK/ddev.log"

check "manifest records OK for alpha" sh -c "grep -q '^OK|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "manifest records OK for gamma" sh -c "grep -q '^OK|gamma|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "manifest records SKIP for the db-less project" sh -c "grep -q '^SKIP|nodb|.*no-db-container' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "manifest records FAIL for the unstartable project" sh -c "grep -q '^FAIL|broken|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "runtime-db-less project is classified SKIP (not FAIL)" \
    sh -c "grep -q '^SKIP|nodbrt|.*no-db-service' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "a failed start does not abort the remaining exports" \
    sh -c "grep -q 'export-db gamma' \"\$1\"" _ "$WORK/ddev.log"
check_fail "no stop is issued for the failed project (it never started)" \
    sh -c "grep -q 'ddev:stop broken' \"\$1\"" _ "$WORK/ddev.log"

# --- 4b. resume: an aborted install re-runs the export --------------------------------
# Run 1 above left FAIL|broken (the failed-projects abort path: stamp NOT
# set). Run 2 = user fixed the project and re-ran install.sh: the SAME dump
# directory must be reused, already-exported projects skipped, broken
# retried, stale FAIL entries replaced.
mv "$WORK/ddev.log" "$WORK/ddev-run1.log"
OUT2=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts) || true

assert_eq "resume reuses the SAME dump directory (no second wave)" \
    "1" "$(ls -1d "$WORK/backups"/ddev-migration-* 2>/dev/null | wc -l | tr -d ' ')"
check_fail "already-exported project alpha is NOT started again" \
    sh -c "grep -q 'ddev:start alpha' \"\$1\"" _ "$WORK/ddev.log"
check_fail "already-exported project gamma is NOT started again" \
    sh -c "grep -q 'ddev:start gamma' \"\$1\"" _ "$WORK/ddev.log"
check "fixed project broken IS retried" \
    sh -c "grep -q 'ddev:start broken' \"\$1\"" _ "$WORK/ddev.log"
check "retried project now has a dump" test -s "$DUMP_DIR/broken.sql.gz"
check "manifest records OK for the retried project" \
    sh -c "grep -q '^OK|broken|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_fail "stale FAIL entry is gone after the successful retry" \
    sh -c "grep -q '^FAIL|broken|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
assert_eq "no FAIL entries remain (installer would not re-ask the abort question)" \
    "0" "$(grep -c '^FAIL|' "$DUMP_DIR/manifest.conf")"
assert_eq "manifest has exactly one OK line per project (no duplicates)" \
    "3" "$(grep -c '^OK|' "$DUMP_DIR/manifest.conf")"
assert_eq "SKIP lines stay single too (nodb + nodbrt)" \
    "2" "$(grep -c '^SKIP|' "$DUMP_DIR/manifest.conf")"
check_fail "no leftover .export-*.err capture files in the dump directory" \
    sh -c "ls \"\$1\"/.export-*.err >/dev/null 2>&1" _ "$DUMP_DIR"

# --- 4c. planted symlinks in the agent-writable dump dir (0.0.44a V3) ---------------
# The dump dir is group-writable by design until finalize — the agent can
# plant entries during the minutes-long export loop. Root-side writes
# must never act THROUGH a planted link: manifest mutations ride staging +
# rename (a link at manifest.conf at export START is now REFUSED — the
# seed never reads through it, 0.0.44b W2), err captures live in the
# root-owned .root-stage, and the chmod pass rides find ! -type l.
echo "VICTIM-ERR-CONTENT" >"$WORK/victim-err.conf"
echo "VICTIM-DUMP-CONTENT" >"$WORK/victim-dump.conf"
chmod 755 "$WORK/victim-dump.conf"
ln -s "$WORK/victim-err.conf" "$DUMP_DIR/.export-alpha.err"
ln -s "$WORK/victim-dump.conf" "$DUMP_DIR/evil.sql.gz"
OUT3=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null) || true
check "planted .export-*.err link is never touched (captures live in .root-stage)" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-ERR-CONTENT" _ "$WORK/victim-err.conf"
check "chmod pass skips symlink operands (victim keeps its mode)" \
    sh -c "test \"\$(stat -c %a \"\$1\")\" = 755" _ "$WORK/victim-dump.conf"
check "manifest stays a regular file through the run" \
    sh -c "test -f \"\$1\" && test ! -L \"\$1\"" _ "$DUMP_DIR/manifest.conf"
# Sticky + stage mode act DURING the run (finalize re-modes the dir to
# 750) — pinned statically on the mechanisms (W1): chmod 3770 at setup
# AND on resume, mkdir -m 700 for the stage. Comment-strip rider (#261,
# the #244 g W1 class): a commented-out chmod stops counting.
_grep_n=$(live_src "$MIG" | grep -c 'chmod 3770 "\$DD_MIG_DUMP_DIR"' || true)
[ "$_grep_n" -ge 1 ] &&
    check "dump dir is set sticky (3770) — group rename of root entries blocked (W1)" true ||
    check "dump dir is set sticky (3770) — group rename of root entries blocked (W1; chmod 3770 sites: $_grep_n, need >=1)" false
grep -q 'mkdir -m 700 "\$DM_STAGE"' "$MIG" &&
    check "stage is created mode 700 in one step (no default-mode window, W1)" true ||
    check "stage is created mode 700 in one step (no default-mode window, W1)" false
check_fail "the root staging dir is removed before finalize hands the tree over" \
    test -e "$DUMP_DIR/.root-stage"

# --- 4c2. the dump operand itself: a planted link at the loop top is REFUSED (#264) ----
# The dump dir is agent-group-writable for the whole wave; ddev
# export-db opens --file for WRITING as the dev user, and the resume
# probe's [ -s ] FOLLOWS a link — a planted non-empty alpha.sql.gz plus
# the OK line run 4b left behind would resume-mark the project off the
# plant. The gate must refuse BEFORE the resume probe: no start, no
# export-db, victim intact, FAIL entry, the stale OK line replaced
# (single entry), and the remaining projects still processed
# (per-project refusal, no abort).
mv "$WORK/ddev.log" "$WORK/ddev-4c2-pre.log"
printf 'VICTIM-GATE-CONTENT\n' >"$WORK/victim-gate.conf"
rm -f "${DUMP_DIR:?}/alpha.sql.gz"
ln -s "$WORK/victim-gate.conf" "$DUMP_DIR/alpha.sql.gz"
# A8 discriminator (#420 a): alpha is FIRST in the registry — a
# `continue` must still reach the LATER projects in the SAME run.
# gamma's dump is removed so gamma must actually EXPORT in this run
# (resumed projects log nothing); a break at alpha's refusal leaves the
# log without gamma's export and this pin red.
rm -f "${DUMP_DIR:?}/gamma.sql.gz"
OUTG=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
case "$OUTG" in
    *"REFUSED: $DUMP_DIR/alpha.sql.gz is a symlink"*)
        pass "planted dump operand refused loudly, before the resume probe (#264)"
        ;;
    *) fail "planted dump operand must be refused loudly (got: $OUTG) (#264)" ;;
esac
check_absent "refused operand: the project is never started" \
    "$WORK/ddev.log" -q 'ddev:start alpha'
check_absent "refused operand: export-db never opens the link" \
    "$WORK/ddev.log" -q 'ddev:export-db alpha'
check "refused operand: the victim behind the link keeps its content" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-GATE-CONTENT" _ "$WORK/victim-gate.conf"
check "refused operand: FAIL entry lands in the manifest" \
    sh -c "grep -q '^FAIL|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_fail "the stale OK line is replaced by the refusal (single entry)" \
    sh -c "grep -q '^OK|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
assert_eq "refused run: SKIP projects still processed after the refusal" \
    "2" "$(grep -c '^SKIP|' "$DUMP_DIR/manifest.conf")"
check "refused run: the loop CONTINUES past the refused project (gamma exports, #420 a A8)" \
    sh -c "grep -q 'ddev:export-db gamma' \"\$1\"" _ "$WORK/ddev.log"
check "refused run: the wave still finishes (poweroff ran, no abort)" \
    sh -c "grep -q 'ddev:poweroff' \"\$1\"" _ "$WORK/ddev.log"
check "the refused link stays in place — it is evidence for the operator (#420 a A9)" \
    sh -c "test -L \"\$1\"" _ "$DUMP_DIR/alpha.sql.gz"
# Operator path: remove the tampering link, re-run — the refused
# project exports again and the manifest returns to single OK entries
# (sections 4d+ see the pre-4c2 state).
rm -f "${DUMP_DIR:?}/alpha.sql.gz"
OUTG2=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-g2.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
check "after link removal the refused project exports again" \
    sh -c "grep -q 'ddev:export-db alpha' \"\$1\"" _ "$WORK/ddev-run-g2.log"
check "manifest back to one OK line for the project, FAIL gone" \
    sh -c "grep -q '^OK|alpha|' \"\$1\" && ! grep -q '^FAIL|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"

# --- 4c2b. a FIFO at the dump operand is refused too (#420 a A6) ---------------------
# [ -L ] alone admits a FIFO or device node — and ddev export-db's
# open/write on a FIFO blocks indefinitely (verified from the ddev
# source: open-blocks at ddev HEAD, write-blocks after the pipe buffer
# at v1.25.3), hanging the dev-side export the root installer waits on.
# The manifest path closed this class with find -type f (0.0.44c C2);
# the operand gate now refuses every NOT-REGULAR entry the same way.
if command -v mkfifo >/dev/null 2>&1; then
    mv "$WORK/ddev.log" "$WORK/ddev-4c2b-pre.log"
    rm -f "${DUMP_DIR:?}/alpha.sql.gz"
    mkfifo "$DUMP_DIR/alpha.sql.gz"
    OUTGF=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev.log" \
        DDEV_MIG_DEV_HOME="$WORK/devhome" \
        PATH="$WORK/bin:$PATH" \
        sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
    case "$OUTGF" in
        *"REFUSED: $DUMP_DIR/alpha.sql.gz is not a regular file"*)
            pass "FIFO dump operand refused loudly as not-regular (#420 a A6)"
            ;;
        *) fail "FIFO dump operand must be refused as not-regular (got: $OUTGF) (#420 a A6)" ;;
    esac
    check "FIFO operand: export-db never opens it (no hang)" \
        sh -c "test -f \"\$1\" && ! grep -q 'ddev:export-db alpha' \"\$1\"" _ "$WORK/ddev.log"
    check "FIFO operand counts FAIL like the symlink refusal" \
        sh -c "grep -q '^FAIL|alpha|' \"\$1\" && ! grep -q '^OK|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
    # restore: remove the FIFO (rm never blocks on a fifo inode), alpha
    # re-exports on the next section's runs (4c3 rm's the operand again
    # anyway — state converges regardless).
    rm -f "${DUMP_DIR:?}/alpha.sql.gz"
else
    echo "SKIP  4c2b FIFO operand refusal (mkfifo unavailable on this host)"
fi

# --- 4c2c. the setup mkdir arms refuse with their named rows (#1141 W3) ---------------
# A bare `|| return 1` on the dump-dir/stage setup aborted the export
# unnamed — the installer's completion row ("did not complete — see the
# REFUSED/failed messages above") pointed at messages this arm never
# wrote. Both setup arms now name their cause; the stubs refuse exactly
# the arm's operand (the house stub idiom, baked at write time) and
# pass every other call to the real binary. Fresh backup roots keep
# both drives on the fresh-setup path (no resume probe interference,
# the main flow's fixtures untouched).
mkdir -p "$WORK/mkdump-bin"
cat >"$WORK/mkdump-bin/mkdir" <<STUB_EOF
#!/bin/sh
# test stub: mkdir refuses the dump-dir operand (setup-failure
# injection, #1141 W3); every other call passes to the real binary.
for _a in "\$@"; do
    case "\$_a" in
        *ddev-migration-*)
            echo "stub: refusing the dump dir operand" >&2
            exit 1
            ;;
    esac
done
exec $(command -v mkdir) "\$@"
STUB_EOF
chmod 755 "$WORK/mkdump-bin/mkdir"
_MKD_RC=0
_MKD_OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/bk-mkdump" DDEV_LOG="$WORK/ddev-mkdump.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/mkdump-bin:$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || _MKD_RC=$?
if [ "$_MKD_RC" != 0 ] &&
    printf '%s' "$_MKD_OUT" | grep -qF 'cannot create the dump directory' &&
    ! ls -1d "$WORK/bk-mkdump"/ddev-migration-* >/dev/null 2>&1; then
    pass "dump-dir setup failure: the arm names its cause, the run aborts rc-loud, nothing staged (#1141 W3)"
else
    fail "dump-dir setup arm (rc=$_MKD_RC out=$(printf '%s' "$_MKD_OUT" | head -3))"
fi

mkdir -p "$WORK/mkstage-bin"
cat >"$WORK/mkstage-bin/mkdir" <<STUB_EOF
#!/bin/sh
# test stub: mkdir refuses the root-stage operand (setup-failure
# injection, #1141 W3); every other call passes to the real binary.
for _a in "\$@"; do
    case "\$_a" in
        *.root-stage)
            echo "stub: refusing the root-stage operand" >&2
            exit 1
            ;;
    esac
done
exec $(command -v mkdir) "\$@"
STUB_EOF
chmod 755 "$WORK/mkstage-bin/mkdir"
_MKS_RC=0
_MKS_OUT=$(DDEV_MIG_BACKUP_ROOT="$WORK/bk-mkstage" DDEV_LOG="$WORK/ddev-mkstage.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/mkstage-bin:$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || _MKS_RC=$?
_MKS_DUMP=$(ls -1d "$WORK/bk-mkstage"/ddev-migration-* 2>/dev/null | tail -1)
if [ "$_MKS_RC" != 0 ] &&
    printf '%s' "$_MKS_OUT" | grep -qF 'cannot create the root-only stage' &&
    [ -d "$_MKS_DUMP" ] &&
    [ ! -e "$_MKS_DUMP/.root-stage" ]; then
    pass "stage setup failure: the arm names its cause, the dump dir exists, no stage (#1141 W3)"
else
    fail "stage setup arm (rc=$_MKS_RC dump=$_MKS_DUMP out=$(printf '%s' "$_MKS_OUT" | head -3))"
fi

# --- 4c3. a swap INSIDE the gate->export window fails the export, never OKs (#264) -----
# The loop-top gate re-checks the operand, but the window until ddev
# opens the file stays agent-writable: the fake ddev (DDEV_FAKE_SWAP)
# writes the dump, then replaces the operand with a symlink — the
# success probe must refuse the LINK ([ -s ] alone follows it; with an
# OK line the resume would skip the project forever). The failure arm
# unlinks the LINK only; the victim is never written through.
rm -f "${DUMP_DIR:?}/alpha.sql.gz"
printf 'VICTIM-SWAP-CONTENT\n' >"$WORK/victim-swap.conf"
OUTGS=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-gs.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" DDEV_FAKE_SWAP="alpha:$WORK/victim-swap.conf" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
check "swapped operand: the export counts as FAILED, never OK" \
    sh -c "grep -q '^FAIL|alpha|' \"\$1\" && ! grep -q '^OK|alpha|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "swapped operand: the failure arm unlinks the planted link" \
    sh -c "test ! -e \"\$1\" && test ! -L \"\$1\"" _ "$DUMP_DIR/alpha.sql.gz"
# Seam-sanity leg, NOT gate evidence (#420 a A10): the fake ddev writes
# the dump FIRST and swaps after — nothing in the stub ever writes
# through the link, so this pin stays green under ANY mutation of the
# [ ! -L ] recheck. It guards the stub contract (the rm -f arm never
# follows the link) only; the gate's discriminators are the FAIL-never-
# OK and link-unlinked legs above.
check "swapped operand: stub sanity — the victim's content is untouched by the arm's rm -f" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-SWAP-CONTENT" _ "$WORK/victim-swap.conf"
case "$OUTGS" in
    *"FAILED: ddev export-db — no dump for alpha"*)
        pass "swapped operand: the FAILED line names the project (#264)"
        ;;
    *) fail "swapped operand: expected the FAILED export line (got: $OUTGS) (#264)" ;;
esac
# restore: alpha exports normally again (state identical to pre-4c2)
OUTG3=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-g3.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
check "after the failed swap export the project exports cleanly" \
    sh -c "grep -q 'ddev:export-db alpha' \"\$1\" && grep -q '^OK|alpha|' \"\$2\"" \
    _ "$WORK/ddev-run-g3.log" "$DUMP_DIR/manifest.conf"

# --- 4d. a linked manifest at export START is refused, never read (0.0.44b W2) -------
# The authoritative copy seeds from the dump-dir manifest only when it is
# not a symlink — a planted link there means tampering: loud refuse, the
# link's target is never opened (no read-through disclosure).
echo "VICTIM-MANIFEST-CONTENT" >"$WORK/victim-manifest.conf"
rm -f "${DUMP_DIR:?}/manifest.conf"
ln -s "$WORK/victim-manifest.conf" "$DUMP_DIR/manifest.conf"
OUT4=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run4.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1 || true)
check "export refuses a symlinked manifest.conf at start (tamper, W2)" \
    sh -c "printf '%s' \"\$1\" | grep -q REFUSED" _ "$OUT4"
check "manifest link target was never opened (content intact, W2)" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-MANIFEST-CONTENT" _ "$WORK/victim-manifest.conf"
check_fail "the refused run leaves no staging dir behind" \
    test -e "$DUMP_DIR/.root-stage"
# restore a regular manifest for the suites below
rm -f "${DUMP_DIR:?}/manifest.conf"
printf "OK|alpha|$ROOTS/vhosts/alpha|alpha.sql.gz\n" >"$DUMP_DIR/manifest.conf"

# --- 4d2. a DANGLING manifest link takes the refusal arm (#934 a D2) ------------------
# Two gates abandoned the dangling spelling silently: the resume probe
# ([ -f manifest.conf ] — FALSE for a dangling link) discarded the newest
# dir as a candidate and started a fresh one, so the seed gate ([ -e ]
# alone, also FALSE for a dangling link) never saw the link and the
# loud-tamper contract never fired — a silent full re-export instead.
# Both gates now carry the -L disjunction (git-protection-core idiom):
# the dangling spelling is admitted as a candidate and takes the same
# loud refusal the live-link spelling takes (the W2 pin above drives
# that one).
rm -f "${DUMP_DIR:?}/manifest.conf"
# The fixture dir is FUTURE-stamped: latest_dir picks it as the newest
# (sort | tail -1), and a sabotage-induced abandonment would create a
# fresh dir named with TODAY's stamp — lexicographically OLDER, so the
# abandoned run can never re-enter the fixture dir via the mkdir -p
# no-op of a second-resolution stamp COLLISION (a collision re-enters
# the same dir and the seed gate's own -L refusal rescues the sabotage
# green — probed this wave: same-code runs flipped green/red on the
# second boundary until the fixture went collision-immune).
mkdir -p "$WORK/backups/ddev-migration-20991231-235959"
ln -s "$WORK/victim-dangling-target.conf" \
    "$WORK/backups/ddev-migration-20991231-235959/manifest.conf"
# the target is never created — the link dangles
OUTD=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-rund.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1 || true)
check "export refuses a DANGLING manifest.conf link at start (tamper, #934 a D2)" \
    sh -c "printf '%s' \"\$1\" | grep -q REFUSED" _ "$OUTD"
check "dangling refusal: the link stays in place (evidence, nothing republished over it)" \
    sh -c "test -L \"\$1\" && test ! -e \"\$1\"" \
    _ "$WORK/backups/ddev-migration-20991231-235959/manifest.conf"
check_fail "dangling refusal: no fresh export rode the bypass (alpha never started)" \
    sh -c "grep -q 'ddev:start alpha' \"\$1\"" _ "$WORK/ddev-rund.log"
check_fail "the dangling refusal leaves no staging dir behind" \
    test -e "$WORK/backups/ddev-migration-20991231-235959/.root-stage"
# remove the fixture dir so the suites below resume $DUMP_DIR again
# (the manifest-deletion handoff, #1128 a F-1: this block deleted
# $DUMP_DIR/manifest.conf without restoring it — 4e's `>>` append
# recreates it BEFORE its export run, so the resume probe re-admits
# $DUMP_DIR and 4e's counts hold; a section inserted BETWEEN this block
# and 4e that runs an export first would strand 4e's checks on a stale
# dir — the fresh-dir path)
rm -rf "${WORK:?}/backups/ddev-migration-20991231-235959"

# --- 4d3. the seed read classifies + bounds (#984 a D2, construct pins) ----------------
# The seed read was a bare cat — a root/dev-owned FIFO that reaches the
# gate passed the owner gate ([ -e ] true, [ -L ] false, owner root/dev)
# and the cat BLOCKED forever on an open with no writer (rc 124, probed
# this wave). The read now carries its sibling readers' discipline (the
# gap reader + the import reader): find -type f classifies, timeout 5
# bounds the cat — a FIFO finds no regular manifest, no seed happens,
# the run re-exports into the same dir. The FUNCTIONAL drive of this
# pair is the 4d4 pin below (the resume probe widening, #1128 a S-1,
# made the externally plantable FIFO spelling reach the seed gate —
# before that widening every FIFO spelling was abandoned by the probe
# and the drive was infeasible, the #844 a M2 pattern); these construct
# pins stay as the byte-level tripwires that red on a reformat/rename
# the functional pin cannot see. The seed's happy path (a regular
# manifest seeds and resume works) stays pinned by the 4b resume legs.
_sr_n="$(live_src "$MIG" | grep -cF 'find "$DD_MIG_DUMP_DIR" -maxdepth 1 -type f -name manifest.conf' || true)"
if [ "${_sr_n:-0}" -eq 1 ]; then
    pass "manifest seed read classifies with find -type f (#984 a D2)"
else
    fail "manifest seed read must classify with find -type f (found ${_sr_n:-0} of 1) (#984 a D2)"
fi
_sr_t="$(live_src "$MIG" | grep -cF 'timeout 5 cat "$_seed_reg"' || true)"
if [ "${_sr_t:-0}" -eq 1 ]; then
    pass "manifest seed read bounds the cat with timeout 5 (#984 a D2)"
else
    fail "manifest seed read must bound the cat with timeout 5 (found ${_sr_t:-0} of 1) (#984 a D2)"
fi

# --- 4d4. a root/dev-owned FIFO at the manifest path is classified out of the seed read ----
# (#1128 a S-1 made this spelling reachable; #984 a D2 is the mechanism.)
# The probe widening admits ANY existing manifest entry: a FIFO owned by
# the dev (the suite's current user = the cooperating principal) passes
# the resume probe AND the owner gate; the classification (find -type f)
# skips it, no seed happens, the run re-exports into the SAME dir and
# the publish rename replaces the FIFO with the regular manifest. The
# fixture dir is FUTURE-stamped (the 4d2 collision discipline): a
# sabotage-induced abandonment creates a fresh dir named with TODAY's
# stamp — lexicographically OLDER — so the abandoned run can never
# re-enter the fixture dir via the mkdir -p no-op of a second-resolution
# stamp collision (probed: the first cycle-E drive flipped green/red on
# the second boundary exactly there — the suite's export runs land
# within seconds of each other).
# Discrimination: pre-widening the probe abandoned the fixture dir (the
# exports land in a fresh dir, the FIFO stays) → the FIFO-replaced
# assert reds (the alpha-start log grep greens on the abandoned path —
# alpha exports into the fresh dir there; #1128 b C4/F1); a joint
# deletion of the classification+timeout pair → the bare
# cat hangs on the FIFO → the 20s timeout kills the run, rc 124 reds
# the rc leg. Each leg alone is rescued by its sibling (timeout bounds a
# classification deletion; the classification prevents a timeout
# deletion's hang) — the pair is the pinned end-to-end mechanism and
# 4d3's construct pins hold the bytes individually.
mkdir -p "$WORK/backups/ddev-migration-20991231-235959"
mkfifo "$WORK/backups/ddev-migration-20991231-235959/manifest.conf"
_4d4rc=0
OUTF4=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-runf4.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    timeout 20 sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || _4d4rc=$?
if [ "${_4d4rc:-0}" -eq 0 ]; then
    pass "FIFO manifest: the classified seed read does not hang, the run completes (#1128 a S-1)"
else
    fail "FIFO manifest must not hang (rc=${_4d4rc:-0} — 124 = the bare cat hung) (#1128 a S-1)"
fi
check "FIFO manifest: the run proceeded with exports (alpha started)" \
    sh -c "grep -q 'ddev:start alpha' \"\$1\"" _ "$WORK/ddev-runf4.log"
check "FIFO manifest: the publish rename replaced the FIFO with a regular manifest" \
    sh -c "test -f \"\$1\" && test ! -L \"\$1\"" \
    _ "$WORK/backups/ddev-migration-20991231-235959/manifest.conf"
# remove the fixture dir so the suites below resume $DUMP_DIR again
# (4d4 touches $DUMP_DIR's manifest not at all — the 4d2→4e handoff
# note above covers the still-absent manifest through this block)
rm -rf "${WORK:?}/backups/ddev-migration-20991231-235959"

# --- 4e. fixed-string resume: sh.p must not cross-match shop (0.0.44b W13) -------------
# The resume check and the stale-rewrite are grep -F since 0.0.44a V23 —
# but nothing pinned it: all fixtures were metacharacter-free, so the old
# BRE ("sh.p" cross-matches "shop") was indistinguishable. A hand-edited
# registry (ddev itself enforces [a-z0-9-]) carries both names; the OK
# line for shop must NOT satisfy sh.p's resume check.
cat >>"$WORK/devhome/.ddev/project_list.yaml" <<YML
  shop:
    approot: $ROOTS/vhosts/alpha
  sh.p:
    approot: $ROOTS/vhosts/alpha
YML
printf 'dump\n' >"$DUMP_DIR/shop.sql.gz"
printf 'dump\n' >"$DUMP_DIR/sh.p.sql.gz"
printf "OK|shop|$ROOTS/vhosts/alpha|shop.sql.gz\n" >>"$DUMP_DIR/manifest.conf"
OUT5=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run5.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1 || true)
check "dot-name project sh.p is NOT skipped via shop's OK line (W13)" \
    sh -c "grep -q 'ddev:start sh.p' \"\$1\"" _ "$WORK/ddev-run5.log"
check "shop itself IS skipped (its own OK line matches, both engines)" \
    sh -c "grep -q 'ddev:start shop' \"\$1\" && exit 1 || exit 0" _ "$WORK/ddev-run5.log"
check "the published manifest keeps exactly one OK line per project (W13)" \
    sh -c "test \"\$(grep -c '^OK|' \"\$1\")\" -eq 5" _ "$DUMP_DIR/manifest.conf"

# --- 4e2. name-shape gate: registry names that escape the dump dir (#612) ------------
# $dm_n is registry-derived (agent-ownable YAML; the scanner validates
# no name, the root filter constrains only the approot). A name carrying
# ../ redirects every dump-operand path out of the dump dir — and the
# loop-top symlink/regular-file gates inspect the ESCAPED path, so an
# out-of-dir REGULAR victim passes them both. The name gate must refuse
# BEFORE any acting arm: no start, no export-db write through the
# escape, FAIL entry (the failed-list carrier), loop continues. Sabotage
# discriminator: without the gate the fake ddev's export-db writes
# FAKEDUMP through $DUMP_DIR/../evil.sql.gz (= $WORK/backups/evil.sql.gz,
# inside the suite's own scratch) and OKs the project.
cat >>"$WORK/devhome/.ddev/project_list.yaml" <<YML
  ../evil:
    approot: $ROOTS/vhosts/alpha
  ..:
    approot: $ROOTS/vhosts/alpha
YML
printf 'VICTIM-ESCAPE\n' >"$WORK/backups/evil.sql.gz"
OUTE=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-e.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
case "$OUTE" in
    *"REFUSED — project name escapes the dump dir (../evil)"*)
        pass "slashed registry name refused loudly, before any acting arm (#612)"
        ;;
    *) fail "slashed registry name must be refused loudly (got: $OUTE) (#612)" ;;
esac
check_absent "refused name: ddev is never started with the slashed name" \
    "$WORK/ddev-run-e.log" -q 'ddev:start \.\./evil'
check_absent "refused name: export-db never opens the escaped operand" \
    "$WORK/ddev-run-e.log" -q 'ddev:export-db \.\./evil'
check "refused name: the out-of-dir victim keeps its content (no write through the escape)" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-ESCAPE" _ "$WORK/backups/evil.sql.gz"
check "refused name: FAIL entry lands in the manifest (the failed-list carrier)" \
    sh -c "grep -q '^FAIL|\.\./evil|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_fail "refused name: no OK line is written for the slashed name" \
    sh -c "grep -q '^OK|\.\./evil|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check "bare .. registry name is refused at the pattern level too" \
    sh -c "grep -q '^FAIL|\.\.|' \"\$1\" && ! grep -q '^OK|\.\.|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_absent "bare .. name: no ddev arm runs it (start/stop, EOL-anchored)" \
    "$WORK/ddev-run-e.log" -qE 'ddev:(start|stop) \.\.$'
check "refused names: the loop CONTINUES (a later project's start still runs)" \
    sh -c "grep -q 'ddev:start nodbrt' \"\$1\"" _ "$WORK/ddev-run-e.log"
check "refused names: the wave still finishes (poweroff ran, no abort)" \
    sh -c "grep -q 'ddev:poweroff' \"\$1\"" _ "$WORK/ddev-run-e.log"

# --- 4e3. option-shaped names: dash-leading registry keys never reach ddev
# argv (#635) ------------------------------------------------------------
# The scanner admits a `--all:` key (probe-verified against the awk),
# and the loop's acting arms pass $dm_n by bare name with no `--`
# separator: without the gate the fake ddev logs `start --all` — the
# REAL ddev flag for every registered project at once — and export-db
# runs with `--all` in flag position (unknown-flag on real ddev, but
# the gate must not rely on ddev rejecting it). The in-dir operand
# `--all.sql.gz` stays untouched: refusal happens at the loop top,
# before any acting arm.
cat >>"$WORK/devhome/.ddev/project_list.yaml" <<YML
  --all:
    approot: $ROOTS/vhosts/alpha
YML
OUTD=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-d.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
case "$OUTD" in
    *"REFUSED — option-shaped project name (--all)"*)
        pass "dash-leading registry name refused loudly, before any acting arm (#635)"
        ;;
    *) fail "dash-leading registry name must be refused loudly (got: $OUTD) (#635)" ;;
esac
check_absent "refused dash name: ddev start never sees it as a flag" \
    "$WORK/ddev-run-d.log" -q 'ddev:start --all'
check_absent "refused dash name: export-db never sees it as a flag" \
    "$WORK/ddev-run-d.log" -q 'ddev:export-db --all'
check_absent "refused dash name: stop never sees it as a flag" \
    "$WORK/ddev-run-d.log" -q 'ddev:stop --all'
check "refused dash name: FAIL entry lands in the manifest (the failed-list carrier)" \
    sh -c "grep -q '^FAIL|--all|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_fail "refused dash name: no OK line is written for it" \
    sh -c "grep -q '^OK|--all|' \"\$1\"" _ "$DUMP_DIR/manifest.conf"
check_fail "refused dash name: no in-dir operand is created for it" \
    test -e "$DUMP_DIR/--all.sql.gz"
check "refused dash name: the loop CONTINUES (a later project's start still runs)" \
    sh -c "grep -q 'ddev:start nodbrt' \"\$1\"" _ "$WORK/ddev-run-d.log"
check "refused dash name: the wave still finishes (poweroff ran, no abort)" \
    sh -c "grep -q 'ddev:poweroff' \"\$1\"" _ "$WORK/ddev-run-d.log"

# Display-scrub leg (#642 a S1): an ESC-carrying registry key must be
# REFUSED with a SCRUBBED name in the operator output (escape bytes
# forge transcript lines — the uninstall-core pr-00263 a F9 class),
# while the manifest FAIL line keeps the RAW name (data currency:
# grep -F operands, repair guidance).
printf -- "  -%s[2Kevil:\n    approot: $ROOTS/vhosts/alpha\n" \
    "$(printf '\033')" >>"$WORK/devhome/.ddev/project_list.yaml"
OUTESCR=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run-esc.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export.sh" "$MIG" "$(id -un)" root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1) || true
case "$OUTESCR" in
    *"$(printf '\033')"*)
        fail "raw escape byte reached the operator output (#642 a S1)"
        ;;
    *) pass "operator output carries no raw escape byte (#642 a S1)" ;;
esac
if printf '%s' "$OUTESCR" | grep -qF 'option-shaped project name (-?[2Kevil)'; then
    pass "REFUSED line shows the SCRUBBED name (#642 a S1)"
else
    fail "REFUSED line must show the scrubbed name (#642 a S1)"
fi
_esckey="-$(printf '\033')[2Kevil"
if grep -qF -- "FAIL|${_esckey}|" "$DUMP_DIR/manifest.conf" 2>/dev/null; then
    pass "manifest FAIL line keeps the RAW name — display-only scrub (#642 a S1)"
else
    fail "manifest FAIL line must keep the raw name (#642 a S1)"
fi

# --- 4f. the seed's owner arm refuses a manifest the dev does not own (0.0.44d F4/C3) --
# The manifest in $DUMP_DIR is owned by the CURRENT user; running the
# export with dm_dev=nobody (an existing unrelated user) must hit the
# seed's owner check (owner ∉ {root, dm_dev}) and REFUSE before the loop.
# Root guard (0.0.44e E4): as root everything is root-owned — the seed
# would CORRECTLY accept; the pin only means something unprivileged.
if [ "$(id -u)" = 0 ]; then
    echo "  SKIP  owner-arm pin needs an unprivileged user (root owns the fixture here)"
else
    OUT6=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run6.log" \
        DDEV_MIG_DEV_HOME="$WORK/devhome" \
        PATH="$WORK/bin:$PATH" \
        sh "$WORK/run-export.sh" "$MIG" nobody root "$(id -gn)" $ROOTS/vhosts </dev/null 2>&1 || true)
    check "seed refuses a manifest owned by neither root nor the dev (C3 owner arm, F4)" \
        sh -c "printf '%s' \"\$1\" | grep -q 'not root/dev-owned'" _ "$OUT6"
fi

# --- 4g. accounting and installer ride the authoritative path (0.0.44d F1/F4) -----------
# (#1138 b A1) the extraction is CONTENT-anchored (DD_MIG_OK=$(grep …
# DD_MIG_FAILLIST=$(grep), not indent-anchored: the fix wave moved the
# assignments one indent level into the accounting gate's else-arm and
# the old ^    -anchored range silently degenerated to the init lines —
# the pin went vacuously green. Positive leg: the accounting reads the
# stage copy. Negative leg: it never references the published manifest.
if live_src "$MIG" | sed -n '/DD_MIG_OK=\$(grep/,/DD_MIG_FAILLIST=\$(grep/p' |
    grep -q 'manifest.auth' &&
    ! live_src "$MIG" | sed -n '/DD_MIG_OK=\$(grep/,/DD_MIG_FAILLIST=\$(grep/p' |
    grep -q 'manifest.conf'; then
    pass "export accounting reads the stage copy, not the dump-dir manifest (C2/F4)"
else
    fail "export accounting reads the stage copy, not the dump-dir manifest (C2/F4)"
fi
check_live "finalize keeps the manifest root-owned for the resume seed (F2)" "$MIG" -q 'chown "root:'
check "install.sh prints the FAIL list from the function state, never a re-grep (F1)" \
    sh -c "grep -q 'DD_MIG_FAILLIST' \"\$1\" && ! grep -q \"grep -c '^OK|' \\\"\\\$DD_MIG_DUMP_DIR/manifest.conf\\\"\" \"\$1\"" _ "$INSTALL_CORE"
if live_src "$MIG" | grep -A3 -F 'DD_MIG_DUMP_DIR=""' |
    tr -s '[:space:]' ' ' |
    grep -qF 'DD_MIG_DUMP_DIR="" DD_MIG_OK="" DD_MIG_FAIL="" DD_MIG_FAILLIST=""'; then
    pass "export return state starts EMPTY — counters signal completion (E1)"
else
    fail "export return state starts EMPTY — counters signal completion (E1)"
fi

# --- 4h. refused vs completed: only the accounting fills the counters (0.0.44e E1) -------
cat >"$WORK/run-export-state.sh" <<'WRAP'
#!/bin/sh
. "$1"
_ddev_migrate_run_as() {
    shift 1
    "$@"
}
ddev_migrate_export "$2" "$3" "$4" "$5" >/dev/null 2>&1 || true
printf 'DUMP=[%s] OK=[%s] FAIL=[%s]\n' "${DD_MIG_DUMP_DIR:-}" "${DD_MIG_OK:-}" "${DD_MIG_FAIL:-}"
WRAP
if [ "$(id -u)" != 0 ]; then
    _st_ref=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run7.log" \
        DDEV_MIG_DEV_HOME="$WORK/devhome" \
        PATH="$WORK/bin:$PATH" \
        sh "$WORK/run-export-state.sh" "$MIG" nobody root "$(id -gn)" \
        $ROOTS/vhosts </dev/null 2>/dev/null || true)
    check "a REFUSED export leaves DD_MIG_OK/FAIL empty (E1)" \
        sh -c "printf '%s' \"\$1\" | grep -q 'OK=\[\] FAIL=\[\]' && printf '%s' \"\$1\" | grep -q 'DUMP=\[.'" _ "$_st_ref"
else
    # Visible like the 4f guard's (0.0.44f F5): a silent skip reads as a
    # gap when a root-run suite log is audited.
    echo "  SKIP  refused-state pin needs an unprivileged user (root skips the seed refusal)"
fi
_st_ok=$(DDEV_MIG_BACKUP_ROOT="$WORK/backups" DDEV_LOG="$WORK/ddev-run8.log" \
    DDEV_MIG_DEV_HOME="$WORK/devhome" \
    PATH="$WORK/bin:$PATH" \
    sh "$WORK/run-export-state.sh" "$MIG" "$(id -un)" root "$(id -gn)" \
    $ROOTS/vhosts </dev/null 2>/dev/null || true)
# OK is anchored to >=1 (0.0.44f F2): the fixture exports at least one
# project, so an honest completed run never prints OK=[0] — a zero here
# can only mean the fill never ran (entry zeroing restored + dead
# accounting stayed green under the old [0-9] regex).
check "a COMPLETED export returns numeric counts (E1)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'OK=\[[1-9][0-9]*\] FAIL=\[[0-9][0-9]*\]'" _ "$_st_ok"

# --- 4i. finalize: root-side ops BEFORE the hand-over (0.0.45c S2/S5) --------------
# The swap race itself is not unit-pinnable — the pins are (a) ORDER
# statics on the extracted finalize block (the old order: chown -R first,
# operand chmod/chown after — the trailing `chown root:` dereferenced a
# planted manifest link (S2, arbitrary chgrp) and the find-chmods raced
# swapped dumps (S5, arbitrary mode strip)) and (b) the behavioral end
# state on a fixture with planted links. Restoring any chown -R over the
# dump dir, the bare `chown root:… manifest.conf` operand, or an operand
# op after the hand-over chown fails these pins (sabotage duty).
sed -n '/^    rm -rf "\$DM_STAGE" 2>\/dev\/null || true$/,/^    \[ "\${DD_MIG_OK:-0}" -gt 0 \]$/p' \
    "$MIG" >"$WORK/finblock"
if [ -s "$WORK/finblock" ]; then
    check "finalize block scoping: compact, no EOF over-run (4i)" \
        sh -c "[ \"\$(wc -l < \"\$1\")\" -le 45 ]" _ "$WORK/finblock"
    check_absent "finalize never chown -R's the dump dir — per-entry hand-over only (S2)" \
        "$WORK/finblock" -q 'chown -R'
    check_absent "finalize: the bare manifest operand chown (the S2 dereference shape) is gone" \
        "$WORK/finblock" -qF 'chown "root:$dm_ocg" "$DD_MIG_DUMP_DIR/manifest.conf"'
    check "finalize: the manifest re-take rides the find gate (S2; -- since #1012 b AB7)" \
        sh -c "grep -qF -- '-exec chown -- \"root:\$dm_ocg\" {} +' \"\$1\"" _ "$WORK/finblock"
    # round a B1: || true keeps the one-red-row failure path under
    # set -e (see the _dv_m1_src twin in test-ddev-as-opencode).
    _fm_fin_src=$(live_src "$WORK/finblock") || true
    check "finalize: dir lock (root takes the dir) precedes every operand op (S2/S5)" \
        sh -c 'lock_ln=$(printf "%s\n" "$1" | grep -n "^    chown \"root:\$dm_ocg\" \"\$DD_MIG_DUMP_DIR\" " | head -1 | cut -d: -f1);
            op_ln=$(printf "%s\n" "$1" | grep -n "chmod 640" | head -1 | cut -d: -f1);
            [ -n "$lock_ln" ] && [ -n "$op_ln" ] && [ "$lock_ln" -lt "$op_ln" ]' _ "$_fm_fin_src"
    check "finalize: NO operand mutation after the first agent hand-over (S2/S5)" \
        sh -c 'last_mut=$(printf "%s\n" "$1" | grep -n "chmod" | tail -1 | cut -d: -f1);
            first_ho=$(printf "%s\n" "$1" | grep -n "chown \"\$dm_oc:" | head -1 | cut -d: -f1);
            [ -n "$last_mut" ] && [ -n "$first_ho" ] && [ "$last_mut" -lt "$first_ho" ]' _ "$_fm_fin_src"
    # behavioral end state: planted links survive untouched, dumps and
    # manifest end 640, the dir 750, the stage is gone (unprivileged:
    # chowns fail EPERM into || true — the end STATE is still exactly
    # the contract; the order statics above are the discriminators).
    _fbd="$WORK/fin-fixture"
    mkdir -p "$_fbd/.root-stage"
    : >"$_fbd/.root-stage/stale"
    printf 'dump\n' >"$_fbd/alpha.sql.gz"
    chmod 644 "$_fbd/alpha.sql.gz"
    printf 'manifest\n' >"$_fbd/manifest.conf"
    chmod 644 "$_fbd/manifest.conf"
    printf 'VICTIM-DUMP\n' >"$WORK/fin-victim"
    chmod 755 "$WORK/fin-victim"
    ln -s "$WORK/fin-victim" "$_fbd/evil.sql.gz"
    DD_MIG_DUMP_DIR="$_fbd" DM_STAGE="$_fbd/.root-stage" DD_MIG_OK=1 \
        dm_oc="$(id -un)" dm_ocg="$(id -gn)" \
        sh -c 'eval "$(cat "$1")" >/dev/null 2>&1 || true' _ "$WORK/finblock" || true
    assert_eq "finalize end state: dump dir is 750" "750" "$(stat -c %a "$_fbd")"
    assert_eq "finalize end state: dump is 640" "640" "$(stat -c %a "$_fbd/alpha.sql.gz")"
    assert_eq "finalize end state: manifest is 640" "640" "$(stat -c %a "$_fbd/manifest.conf")"
    check "finalize end state: planted dump link is skipped, victim keeps 755" \
        sh -c "test -L \"\$1/evil.sql.gz\" && test \"\$(stat -c %a \"\$2\")\" = 755" _ "$_fbd" "$WORK/fin-victim"
    check_fail "finalize end state: the root stage is removed" test -e "$_fbd/.root-stage"
else
    fail "finalize block extractable (4i)"
fi

# --- 5. import loop (static wiring) ---------------------------------------------

if live_src "$MIG" | grep -q 'ddev_migrate_import' &&
    live_src "$MIG" | grep -qF '_ddev_migrate_run_as "$dm_oc"'; then
    pass "import reads the manifest and runs as the opencode user (guarded runner)"
else
    fail "import reads the manifest and runs as the opencode user (guarded runner)"
fi
if live_src "$MIG" | grep -qF 'start "$dm_n"' &&
    live_src "$MIG" | grep -qF 'import-db "$dm_n"'; then
    pass "import addresses projects by NAME, not path"
else
    fail "import addresses projects by NAME, not path"
fi
if live_src "$MIG" | grep -q 'OPENCODE_DOCKER_HOST' &&
    live_src "$MIG" | grep -q 'OPENCODE_PODMAN_SOCKET'; then
    pass "import builds DOCKER_HOST from the configured backend"
else
    fail "import builds DOCKER_HOST from the configured backend"
fi
check_absent "import never deletes dumps on failure" "$MIG" -q 'rm -rf.*DDEV_MIG_BACKUP_ROOT'
check_live "standalone list mode exists (bin dispatcher)" "$BIN_MIG" -q 'list)'

# --- 5b. import resume + placeholder hint (#568 a D3/D4, reworked b Y1/X2/X3) -------
# D3: a successfully imported project's OK line must leave the dump-dir
# manifest (re-run after partial failure retries only the remainder —
# the export loop's resume-skip, mirrored); a FAILED project's line
# stays. D4: the paste-me hint uses placeholders, never manifest-
# derived values (the ddev-hosts 0.0.39a S5 house rule). Functional:
# the import loop body plus the drop helper (_dmi_drop_publish) are
# extracted and driven with a run-as stub that succeeds for projA only
# (#824 D6: the hops route through _ddev_migrate_run_as — the stub
# replaces the former sudo shim, same discrimination via "$*").
# b Y1: root never opens a dump-dir path for reading or writing — the
# drop runs on root-owned temps and publishes by rename only; b X2: an
# empty remainder (the last OK line) publishes the EMPTY manifest
# instead of failing; b Z3: the child cleans its temps (TMPDIR is
# scoped, asserted empty after the run).
check_live "D3: the drop helper is called per imported project (b Y1)" \
    "$MIG" -qF '_dmi_drop_publish "$dm_n"'
check_absent "D3/Y1: no write-through temp inside the dump dir (manifest.opk.\$\$)" \
    "$MIG" -q 'manifest\.opk\.'
check_absent "D3/Y1: the drop never reads the dump-dir manifest directly" \
    "$MIG" -qF 'grep -v -F "OK|$dm_n|" "${dm_dir:?}/manifest.conf"'
check_absent "D3/Y1: the drop never redirects into the dump dir (braced or unbraced, #663 V5)" \
    "$MIG" -qE '>"\$\{?dm_dir'
# c V2 (learnings L1 — fail-loud pins for fail-soft arms): every warn
# arm of the drop helper gets a static presence pin, so deleting an
# arm back to silent fail-soft reds; the functional legs below drive
# the reachable arms (grep-rc2 via 5c, publish-mv and mktemp here,
# the dir-guard via the U1 leg).
check_live "X3: mktemp-drop arm warns (static presence)" "$MIG" -qF 'cannot stage the manifest drop for'
check_live "X3: grep-rc2 arm warns (static presence)" "$MIG" -qF 'could not drop $_ddp_show from the dump manifest'
check_live "X3: residual-mv arm warns (static presence)" "$MIG" -qF 'could not update the residual manifest for'
check_live "X3: mktemp-publish arm warns (static presence)" "$MIG" -qF 'cannot stage the manifest republish for'
check_live "X3: copy arm warns (static presence)" "$MIG" -qF 'could not copy the residual manifest for'
check_live "X3: publish-mv arm warns (static presence)" "$MIG" -qF 'could not republish the dump manifest after'
check_live "c U1: directory-destination guard warns, import side (static presence)" \
    "$MIG" -qF 'dump manifest path is a directory'
check_live "c U1: export-side add arm carries the same guard (class sweep)" \
    "$MIG" -qF 'the stage copy stays authoritative'
# W1 (#1035, restaged by #1036 a V1): the republish stages in a
# ROOT-ONLY dir under the dump dir's parent — a twin inside the
# agent-owned dump dir handed the agent a create→open race (round a
# V1). The bare $TMPDIR stage of the pre-#1035 shape could sit on
# another filesystem, where mv degenerates to copy-over onto the live
# name: a kill mid-copy leaves the resume manifest a truncated partial
# (probed on GNU coreutils 9.4), and the flip stops being a rename(2)
# — the block's rename-only contract (V3 layer 2) is only guaranteed
# while the mv renames. The parent-rooted stage is same-fs with dm_dir
# (both live under the backup root) — the cross-fs edges are a
# mountpoint or symlinked dump-dir operand (#1036 b M5, #1036 c T3).
# The twin adopts the
# manifest's owner/mode captured at the gated staging read (#985
# adoption pattern, #1036 c T1) — publish-time paths are never
# re-resolved (#1036 d U1); the capture inherits the staging read's
# import-start trust (the documented S6 stat-to-read residual).
check_live "W1: the republish stages in a root-only dir under the dump dir's parent (#1036 a V1)" \
    "$MIG" -qF 'mktemp -d "$(dirname "${dm_dir:?}")/.root-stage-import.XXXXXX"'
check_live "W1: the republish twin is staged inside the root-only stage (#1036 a V1)" \
    "$MIG" -qF 'mktemp "${_ddp_stage}/manifest.conf.opk-new.XXXXXX"'
check_absent "W1: no staging twin directly inside the agent-owned dump dir (#1036 a V1)" \
    "$MIG" -qF 'mktemp "${dm_dir:?}/manifest.conf.opk-new'
check_absent "W1: no bare-TMPDIR staging twin for the republish (#1035)" \
    "$MIG" -qF '_ddp_p=$(mktemp 2>/dev/null)'
check_live "W1: the staging guard names the staging dir (the #364 class)" \
    "$MIG" -qF '(staging dir unwritable?)'
check_live "W1: the stage-dir guard names the backup root (the #364 class, #1036 a V1)" \
    "$MIG" -qF '(backup root unwritable?)'
check_live "W1: the adoption values are captured in one lstat-default stat beside the gated read (#1036 c T1, #1036 d U1)" \
    "$MIG" -qF "stat -c '%F|%d:%i|%u:%g|%a' \"\$dm_found\""
check_live "W1: the capture is bound by an inode/type re-read (#1036 d U1)" \
    "$MIG" -qF "stat -c '%d:%i|%F' \"\$dm_found\""
check_live "W1: the adoption applies captured values, never re-resolving the dump path (#1036 c T1)" \
    "$MIG" -qF 'chown -- "$dm_ref_own" "$_ddp_p"'
check_absent "W1: no --reference dereference of the manifest.conf operand (#1036 b R2, #1036 c T1)" \
    "$MIG" -q -e '--reference="${dm_dir:?}/manifest.conf"'
check_live "W1: the capture stats run under LC_ALL=C (%F is gettext-translated, #1036 e W1)" \
    "$MIG" -qF "LC_ALL=C stat -c '%F|%d:%i|%u:%g|%a'"
check_live "W1: the capture re-read runs under LC_ALL=C too (#1036 e W1)" \
    "$MIG" -qF "LC_ALL=C stat -c '%d:%i|%F'"
check_live "W1: the type gate arms the adoption only for canonical regular files (#1036 e W2)" \
    "$MIG" -qF '[ "${dm_ref_type:-}" = "regular file" ] &&'
# #1174 (from pr-01165 round 1 D4): the CLI import path stranded its
# root-only .root-stage-import.* staging on INT/TERM — bin/ddev-migrate
# carried no trap registry (the lib's guarded _tmp_track calls were
# no-ops there), and no later run ever swept the dot-prefixed residue
# (the list arm never matches it). Fix pins: the entry carries the
# minimal registry + traps (the bin/ddev-as-opencode #606 a S3/M2
# shape) and the import start sweeps stale stages (the export twin's
# abort-arm parity). Behavioral legs: the #1174 section near the tail.
check_live "#1174: the import start sweeps stale root-only stages (the export twin's abort arm)" \
    "$MIG" -qF 'rm -rf "${dm_parent:?}"/.root-stage-import.*'
if live_src "$BIN_MIG" | grep -qF '_tmp_track()' &&
    live_src "$BIN_MIG" | grep -qF 'trap _opk_tmp_cleanup EXIT' &&
    live_src "$BIN_MIG" | grep -qF "trap '_opk_tmp_cleanup; exit 1' INT TERM" &&
    live_src "$BIN_MIG" | grep -qF 'rm -rf -- "$_opk_te"'; then
    pass "#1174: bin/ddev-migrate carries the minimal registry + EXIT/INT/TERM traps"
else
    fail "#1174: bin/ddev-migrate needs _tmp_track + EXIT/INT/TERM traps (guarded track calls stay no-ops)"
fi
# #1232 a S2 (round a): the export's .root-stage strands in a dump dir
# no later run revisits when an INT/TERM lands before the first
# manifest publish (resume requires manifest.conf) — the stage now
# registers with the sourcing context's registry, whose cleanup is
# dir-capable (the bin's rm -rf; install.sh's loop rm -rf).
check_live "#1232 a S2: the export registers the root-only stage with the context registry" \
    "$MIG" -qF '_tmp_track "$DM_STAGE"'
# d W2 (maintainer steer, 2026-11-16): the two export guards share
# their warn text byte-for-byte, so the statics above are union-shaped
# — per-arm pins scope the grep to each function body, and reverting
# ONE arm reds its own pin.
if live_src "$MIG" | awk '/^    _dm_manifest_add\(\)/,/^    }/' |
    grep -qF 'dump manifest path is a directory'; then
    pass "c U1: export add arm carries the dir guard (per-arm)"
else
    fail "c U1: export add arm lost the dir guard (per-arm)"
fi
if live_src "$MIG" | awk '/^    _dm_manifest_drop\(\)/,/^    }/' |
    grep -qF 'dump manifest path is a directory'; then
    pass "c U1: export drop arm carries the dir guard (per-arm)"
else
    fail "c U1: export drop arm lost the dir guard (per-arm)"
fi
# (#824 D8) the export-side publish mvs carry the X3 warn arms like the
# import twin — static per-arm presence pins (deleting an arm back to
# silent fail-soft reds its own pin) plus the functional legs below that
# drive the fixture-reachable arms (the 5c split: statics pin bytes,
# functionals execute the failure path). The fix shape explicitly
# prescribes mirroring the import side, whose pin family this is.
if live_src "$MIG" | awk '/^    _dm_manifest_add\(\)/,/^    }/' |
    grep -qF 'could not republish the export manifest'; then
    pass "X3: export add arm publish-mv warns (per-arm, #824 D8)"
else
    fail "X3: export add arm lost the publish-mv warn (per-arm, #824 D8)"
fi
if live_src "$MIG" | awk '/^    _dm_manifest_drop\(\)/,/^    }/' |
    grep -qF 'could not drop $_dmd_show from the export manifest'; then
    pass "X3: export drop arm auth-mv warns (per-arm, #824 D8)"
else
    fail "X3: export drop arm lost the auth-mv warn (per-arm, #824 D8)"
fi
if live_src "$MIG" | awk '/^    _dm_manifest_drop\(\)/,/^    }/' |
    grep -qF 'could not republish the export manifest after dropping $_dmd_show'; then
    pass "X3: export drop arm publish-mv warns (per-arm, #824 D8)"
else
    fail "X3: export drop arm lost the publish-mv warn (per-arm, #824 D8)"
fi
# (#1044, generalized per #1138 a A3/A4/A5) the stage-internal rewrite
# carries the #568 c U1 gate idiom like the publish-name arms — a planted
# node at $DM_STAGE/manifest.auth (a directory absorbs the mv rc 0, a
# link is read through, a dangling link installs an EMPTY rewrite, a
# FIFO blocks the open) must not reach the grep/mv. Regular-file-only,
# refuse + warn.
if live_src "$MIG" | awk '/^    _dm_manifest_drop\(\)/,/^    }/' |
    grep -qF 'stage manifest path is not a regular file'; then
    pass "dir-guard: export drop arm refuses a planted stage manifest node (static presence, #1044)"
else
    fail "dir-guard: export drop arm lost the stage manifest node guard (static presence, #1044)"
fi
# (#1138 a A1) the add arm carries the same gate — a planted node must
# not fail the append silently and let the staged twin publish an EMPTY
# manifest.conf (the errexit-ignored caller context never aborts).
if live_src "$MIG" | awk '/^    _dm_manifest_add\(\)/,/^    }/' |
    grep -qF 'stage manifest path is not a regular file'; then
    pass "add-gate: export add arm refuses a planted stage manifest node (static presence, #1138 a A1)"
else
    fail "add-gate: export add arm lost the stage manifest node guard (static presence, #1138 a A1)"
fi
# (#1138 a A2) the accounting gate leaves the counters EMPTY over a
# planted node — numeric 0/0 would let the installer stamp DDEV_EXPORTED=1
# and skip the re-export. The warn tail is unique to the accounting arm.
check_live "accounting-gate: a planted stage manifest node leaves the counters empty (static presence, #1138 a A2)" \
    "$MIG" -qF 'export accounting skipped'
# (#824 D8) executed: the publish mv against a READ-ONLY dump dir fails —
# add and drop warn (stage stays authoritative, the next run re-exports)
# and the drop's scrubbed name renders; with the STAGE read-only the auth
# rewrite warns and KEEPS the project's lines. Extraction drives the
# helpers directly (stage on writable scratch, the dump dir as the mv
# destination — no privilege games beyond the suite's own modes).
_w8="$(work_new)"
mkdir -p "$_w8/dumps" "$_w8/stage" "$_w8/stage2" "$_w8/tmp"
chmod 555 "$_w8/dumps"
printf 'OK|projA|ar|a.sql.gz\n' >"$_w8/stage/manifest.auth"
printf 'OK|projA|ar|a.sql.gz\n' >"$_w8/stage2/manifest.auth"
{
    printf '%s\n' 'DM_STAGE=$2' 'DD_MIG_DUMP_DIR=$1'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dm_manifest_add()/,/^    }/p' "$MIG"
    sed -n '/^    _dm_manifest_drop()/,/^    }/p' "$MIG"
    printf '%s\n' \
        '_dm_manifest_add "OK|projC|ar|c.sql.gz"' \
        '_dm_manifest_drop projA' \
        '_dm_manifest_drop "evil$(printf '"'"'\033'"'"')[2Kcancel]"' \
        'printf "AUTH:%s\n" "$(cat "$DM_STAGE/manifest.auth")"'
} >"$_w8/run.sh"
# (R-a3) the executed legs ride the family uid gate (the _w5v2 twin
# shape): a root suite user's CAP_DAC_OVERRIDE writes through the 555
# phases, so the pins would red spuriously — the fixture bytes and the
# static per-arm pins above stay unconditional, only the executed legs
# skip, loudly.
if [ "$(id -u)" != 0 ]; then
    _w8_out="$(sh "$_w8/run.sh" "$_w8/dumps" "$_w8/stage" 2>&1)" || true
    chmod 755 "$_w8/dumps"
    case "$_w8_out" in
        *"$(printf '\033')"*)
            fail "X8: export drop warn carries a raw escape byte (#824 D8)"
            ;;
        *) pass "X8: export drop warn output carries no raw escape byte (#824 D8)" ;;
    esac
    if printf '%s' "$_w8_out" | grep -qF 'could not republish the export manifest — the stage copy stays authoritative' &&
        printf '%s' "$_w8_out" | grep -qF 'after dropping evil?[2Kcancel'; then
        pass "X8: add + drop publish failures warn, drop name scrubbed (#824 D8)"
    else
        fail "X8: export publish warn arms silent or unscrubbed (out=$_w8_out)"
    fi
    if printf '%s' "$_w8_out" | grep -qF 'AUTH:OK|projC|ar|c.sql.gz' &&
        ! printf '%s' "$_w8_out" | grep -qF 'OK|projA'; then
        pass "X8: the drop still landed in the authoritative stage copy (#824 D8)"
    else
        fail "X8: stage copy wrong after the failed publishes (out=$_w8_out)"
    fi
    chmod 755 "$_w8/dumps"
    chmod 555 "$_w8/stage2"
    _w8_out2="$(sh "$_w8/run.sh" "$_w8/dumps" "$_w8/stage2" 2>&1)" || true
    chmod 755 "$_w8/stage2"
    if printf '%s' "$_w8_out2" | grep -qF 'could not drop projA from the export manifest' &&
        printf '%s' "$_w8_out2" | grep -qF 'AUTH:OK|projA|ar|a.sql.gz'; then
        pass "X8: stage-auth rewrite failure warns and KEEPS the lines (#824 D8)"
    else
        fail "X8: auth-mv warn arm silent or the drop kept wrong (out=$_w8_out2)"
    fi
else
    echo "  SKIP  X8 executed warn-legs need a non-root suite user (555 phases vs CAP_DAC_OVERRIDE, R-a3)"
fi
# (#1044, generalized per #1138 a A3/A4/A5) executed: the drop's
# auth-rewrite against a planted DIRECTORY at the stage-internal
# manifest.auth — the absorption shape (mv -f file dir → rc 0, the temp
# lands INSIDE). The gate refuses before the grep: the warn renders,
# manifest.auth stays a directory, and no manifest.next is created,
# absorbed into it or left beside it. Driven directly like the X8 legs
# (no privilege games — the planted dir is writable; controlled PATH
# per tests/AGENTS.md, #1138 a B1).
mkdir -p "$_w8/stage3/manifest.auth"
{
    printf '%s\n' 'DM_STAGE=$2' 'DD_MIG_DUMP_DIR=$1'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dm_manifest_drop()/,/^    }/p' "$MIG"
    printf '%s\n' '_dm_manifest_drop projA'
} >"$_w8/run3.sh"
_w8_out3="$(PATH="$WORK/bin:$PATH" sh "$_w8/run3.sh" "$_w8/dumps" "$_w8/stage3" 2>&1)" || true
if printf '%s' "$_w8_out3" | grep -qF 'stage manifest path is not a regular file' &&
    [ -d "$_w8/stage3/manifest.auth" ] &&
    [ ! -e "$_w8/stage3/manifest.auth/manifest.next" ] &&
    [ ! -e "$_w8/stage3/manifest.next" ]; then
    pass "planted-dir leg: rewrite refused before the mv, nothing absorbed (#1044)"
else
    fail "planted-dir leg: stage dir guard silent or the rewrite absorbed (out=$_w8_out3)"
fi
# (#1138 a A1) executed: the add arm against a planted DIRECTORY at the
# stage-internal manifest.auth — without the gate the append fails
# silently, the staged twin stays EMPTY and the publish mv REPLACES the
# dump-dir manifest.conf with an empty file. The gate refuses first: the
# warn renders and the published sentinel survives untouched.
mkdir -p "$_w8/stage4/manifest.auth"
printf 'SENTINEL-KEEP\n' >"$_w8/dumps/manifest.conf"
{
    printf '%s\n' 'DM_STAGE=$2' 'DD_MIG_DUMP_DIR=$1'
    sed -n '/^    _dm_manifest_add()/,/^    }/p' "$MIG"
    printf '%s\n' '_dm_manifest_add "OK|projD|ar|d.sql.gz"'
} >"$_w8/run4.sh"
_w8_out4="$(PATH="$WORK/bin:$PATH" sh "$_w8/run4.sh" "$_w8/dumps" "$_w8/stage4" 2>&1)" || true
if printf '%s' "$_w8_out4" | grep -qF 'stage manifest path is not a regular file' &&
    [ -d "$_w8/stage4/manifest.auth" ] &&
    grep -qF 'SENTINEL-KEEP' "$_w8/dumps/manifest.conf"; then
    pass "planted-dir add leg: append refused before the publish, the sentinel survives (#1138 a A1)"
else
    fail "planted-dir add leg: add gate silent or the published copy wiped (out=$_w8_out4)"
fi
# (#1138 b A2) executed: the accounting gate's BOTH arms. The block is
# extracted by its gate-comment anchor (a reword reds these pins loud,
# never vacuous) and driven directly, like the X8 legs — no privilege
# games (writable stage, either uid). Refuse arm: a planted DIRECTORY
# leaves the counters EMPTY (numeric 0/0 would let the installer stamp
# DDEV_EXPORTED=1 over the broken run) plus the warn. Regular arm: a
# known manifest fills them numerically.
mkdir -p "$_w8/stage5/manifest.auth"
{
    printf '%s\n' 'DM_STAGE=$1'
    sed -n '/^    # Accounting gate/,/^    fi$/p' "$MIG"
    printf '%s\n' 'printf "COUNTS:OK=[%s] FAIL=[%s]\n" "${DD_MIG_OK:-}" "${DD_MIG_FAIL:-}"'
} >"$_w8/run5.sh"
_w8_out5="$(PATH="$WORK/bin:$PATH" sh "$_w8/run5.sh" "$_w8/stage5" 2>&1)" || true
if printf '%s' "$_w8_out5" | grep -qF 'export accounting skipped' &&
    printf '%s' "$_w8_out5" | grep -qF 'COUNTS:OK=[] FAIL=[]'; then
    pass "accounting refuse leg: planted node leaves the counters EMPTY, no 0/0 (#1138 b A2)"
else
    fail "accounting refuse leg: counters not empty over the planted node (out=$_w8_out5)"
fi
mkdir -p "$_w8/stage6"
printf 'OK|projE|ar|e.sql.gz\nFAIL|projF|ar|f.sql.gz\n' >"$_w8/stage6/manifest.auth"
_w8_out6="$(PATH="$WORK/bin:$PATH" sh "$_w8/run5.sh" "$_w8/stage6" 2>&1)" || true
if printf '%s' "$_w8_out6" | grep -qF 'COUNTS:OK=[1] FAIL=[1]'; then
    pass "accounting regular leg: a regular manifest fills the counters numerically (#1138 b A2)"
else
    fail "accounting regular leg: counters wrong over a regular manifest (out=$_w8_out6)"
fi
check_live "D4: import hint is placeholder-shaped (0.0.39a S5 rule)" \
    "$MIG" -qF 'import manually: ddev start <project> && ddev import-db <project>'
check_absent "D4: no interpolated paste-me hint left" "$MIG" -q 'import manually: ddev start \$'
# Y3 (#568 b Y3): the closing cleanup hint placeholders the $dm_bin
# slot too — _ddev_migrate_bin's candidates include the opencode
# user's private install paths, an agent-plantable location; the D4
# rule governs every paste-me line.
check_live "Y3: closing cleanup hint is placeholder-shaped (#568 b Y3)" \
    "$MIG" -qF 'sudo -u <dev-user> <ddev-bin> delete --omit-snapshot <project>'
check_absent "Y3: no interpolated \$dm_bin paste-me hint left" \
    "$MIG" -q 'sudo -u <dev-user> \$dm_bin'
# D5 (#568 a D5): the import operand gate refuses manifest names that
# escape the dump dir (slash or bare ..) — the [ -L ] twin above never
# sees a REGULAR out-of-dir file.
check_live "D5: import gate refuses slash/.. manifest operand names (#568 a D5)" \
    "$MIG" -qF 'REFUSED — dump operand escapes the dump dir'
_w5b="$(work_new)"
mkdir -p "$_w5b/dumps" "$_w5b/tmp"
printf 'OK|projA|127.0.0.1|a.sql.gz\nOK|projB|127.0.0.1|b.sql.gz\n' >"$_w5b/dumps/manifest.conf"
printf 'A\n' >"$_w5b/dumps/a.sql.gz"
printf 'B\n' >"$_w5b/dumps/b.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { case "$*" in *projA*) return 0 ;; *) return 1 ;; esac; }' \
        'dm_manifest=$(mktemp)' \
        'dm_resid=$(mktemp)'
    printf 'cat "$1/manifest.conf" >"$dm_manifest" && cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    printf 'rm -f "$dm_manifest" "$dm_resid"\n'
} >"$_w5b/run.sh"
_w5b_out="$(TMPDIR="$_w5b/tmp" sh "$_w5b/run.sh" "$_w5b/dumps" 2>&1)" || true
if grep -q '^OK|projB|' "$_w5b/dumps/manifest.conf" &&
    ! grep -q '^OK|projA|' "$_w5b/dumps/manifest.conf"; then
    pass "D3: imported line dropped, failed line kept for the retry (functional)"
else
    fail "D3: dump manifest after partial import is wrong (=$(cat "$_w5b/dumps/manifest.conf"))"
fi
if printf '%s\n' "$_w5b_out" | grep 'import manually' | grep -qF 'ddev start <project>' &&
    ! printf '%s\n' "$_w5b_out" | grep 'import manually' | grep -qF 'projB'; then
    pass "D4: FAILED hint carries placeholders, not the manifest values (functional)"
else
    fail "D4: FAILED hint interpolated manifest values (out=$(printf '%s\n' "$_w5b_out" | grep 'import manually'))"
fi
if live_src "$MIG" | grep -q 'retry anytime' &&
    live_src "$MIG" | grep -qF 'already-imported projects are skipped'; then
    pass "D3: retry hint names the resume semantics"
else
    fail "D3: retry hint must name the resume semantics"
fi
check_absent "D3: operator output carries no internal review tag (b X4)" \
    "$MIG" -q 'already-imported projects are skipped — a D3'
# b Z3: the child (loop + helper) leaves NO temp behind — every mktemp
# is consumed by a mv or removed; TMPDIR is scoped so this is exact.
if [ -z "$(ls -A "$_w5b/tmp")" ]; then
    pass "D3/Z3: harness child leaves no temp file behind (TMPDIR empty)"
else
    fail "D3/Z3: harness child leaked a temp (found: $(ls -A "$_w5b/tmp"))"
fi
# b Y1 write leg, executed: a pre-planted manifest.opk.$$ symlink (the
# wave-a redirect shape wrote THROUGH such a link as root) must stay
# untouched — the new drop never opens a dump-dir path, the publish is
# a rename. The plant rides the child's own $$ (same shell); the
# canary lives beside the link in the dump dir.
printf 'PRECIOUS\n' >"$_w5b/dumps/canary.txt"
printf 'OK|projA|127.0.0.1|a.sql.gz\nOK|projB|127.0.0.1|b.sql.gz\n' >"$_w5b/dumps/manifest.conf"
{
    printf 'ln -s "$1/canary.txt" "$1/manifest.opk.$$"\n'
    cat "$_w5b/run.sh"
} >"$_w5b/run-y1.sh"
TMPDIR="$_w5b/tmp" sh "$_w5b/run-y1.sh" "$_w5b/dumps" >/dev/null 2>&1 || true
if [ "$(cat "$_w5b/dumps/canary.txt")" = "PRECIOUS" ]; then
    pass "D3/Y1: planted manifest.opk.\$\$ symlink never written through (rename-only publish)"
else
    fail "D3/Y1: the drop opened a dump-dir path through the planted link (canary=$(cat "$_w5b/dumps/canary.txt"))"
fi
# b X2: the FULL drop — the last remaining OK line selects nothing,
# grep -v exits 1 — must publish the EMPTY manifest (the correct
# resume state: the next run imports nothing), not warn-and-keep (the
# wave-a shape re-imported and reset exactly this project).
_w5x2="$(work_new)"
mkdir -p "$_w5x2/dumps" "$_w5x2/tmp"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w5x2/dumps/manifest.conf"
printf 'A\n' >"$_w5x2/dumps/a.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { return 0; }' \
        'dm_manifest=$(mktemp)' \
        'dm_resid=$(mktemp)'
    printf 'cat "$1/manifest.conf" >"$dm_manifest" && cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    printf 'rm -f "$dm_manifest" "$dm_resid"\n'
} >"$_w5x2/run.sh"
_w5x2_out="$(TMPDIR="$_w5x2/tmp" sh "$_w5x2/run.sh" "$_w5x2/dumps" 2>&1)" || true
if [ -f "$_w5x2/dumps/manifest.conf" ] && [ ! -s "$_w5x2/dumps/manifest.conf" ] &&
    ! printf '%s\n' "$_w5x2_out" | grep -q 'could not drop'; then
    pass "D3/X2: the last OK line publishes the empty manifest (full drop is no failure)"
else
    fail "D3/X2: full drop must publish the empty manifest present-and-empty, no warn (out=$(printf '%s\n' "$_w5x2_out" | head -3))"
fi
# c V3: present-AND-empty — a deleted manifest must NOT pass (the
# resume contract is a published empty file, not a missing one).
if [ ! -f "$_w5x2/dumps/manifest.conf" ]; then
    fail "D3/X2: the published manifest vanished (must be present-and-empty)"
fi
# c V2 functional: the publish-mv failure arm — the publish rename
# fails (a prelude mv stub refuses exactly the flip onto the live
# manifest, everything else passes through); the drop must WARN (b X3's
# whole point), never silently keep. Reworked for #1035 W1: the old
# read-only-dir leg fails the staging mktemp first (since #1036 a V1
# the twin stages in the root-only stage dir under the dump dir's
# parent), and the 555 mode is defeated by root's CAP_DAC_OVERRIDE
# anyway — the mv stub drives the publish arm root-safe and
# independent of where the twin is staged.
_w5v2="$(work_new)"
mkdir -p "$_w5v2/dumps" "$_w5v2/tmp"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w5v2/dumps/manifest.conf"
printf 'A\n' >"$_w5v2/dumps/a.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { return 0; }' \
        'dm_manifest=$(mktemp)' \
        'dm_resid=$(mktemp)' \
        'mv() { if [ "$3" = "$dm_dir/manifest.conf" ]; then return 1; fi; command mv "$@"; }'
    printf 'cat "$1/manifest.conf" >"$dm_manifest" && cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    printf 'rm -f "$dm_manifest" "$dm_resid"\n'
} >"$_w5v2/run.sh"
_w5v2_out="$(TMPDIR="$_w5v2/tmp" sh "$_w5v2/run.sh" "$_w5v2/dumps" 2>&1)" || true
if printf '%s\n' "$_w5v2_out" | grep -q 'could not republish the dump manifest' &&
    grep -q '^OK|projA|' "$_w5v2/dumps/manifest.conf" &&
    [ -z "$(find "$_w5v2" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "X3: failed publish warns and keeps the line (publish-mv arm executed)"
else
    fail "X3: publish failure must warn and keep (out=$(printf '%s\n' "$_w5v2_out" | head -4))"
fi
# c U1 functional: a directory swapped over manifest.conf trips the
# guard — warn, and NOTHING is published into the swap (without the
# guard, mv -f absorbs the temp into the directory, rc 0, silent).
_w5u1="$(work_new)"
mkdir -p "$_w5u1/dumps/manifest.conf" "$_w5u1/tmp"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w5u1/dumps/manifest.staged"
printf 'A\n' >"$_w5u1/dumps/a.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { return 0; }' \
        'dm_manifest=$1/manifest.staged' \
        'dm_resid=$(mktemp)'
    printf 'cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    printf 'rm -f "$dm_resid"\n'
} >"$_w5u1/run.sh"
_w5u1_out="$(TMPDIR="$_w5u1/tmp" sh "$_w5u1/run.sh" "$_w5u1/dumps" 2>&1)" || true
if printf '%s\n' "$_w5u1_out" | grep -q 'dump manifest path is a directory' &&
    [ -z "$(ls -A "$_w5u1/dumps/manifest.conf")" ] &&
    [ -z "$(find "$_w5u1" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "U1: directory-shaped manifest trips the guard, nothing absorbed into it, stage cleaned"
else
    fail "U1: dir swap must warn and absorb nothing (out=$(printf '%s\n' "$_w5u1_out" | head -3))"
fi

# W1 functional (#1035), helper-level drives — the republish staging.
# Eight legs, each driving the republish (helper or capture block)
# directly on scratch operands
# operands (real mktemp/cat/mv, no root needed at this layer):
#   a) the staging TEMPLATE is the root-only stage form — the
#      recording mktemp logs the template it is called with, and the
#      bare-TMPDIR call of the pre-fix shape logs none, so this leg is
#      the fix's discriminator on a same-fs host; the run must also
#      leave no stage residue (the twin consumed, the stage removed);
#   b) the rename-only contract: a planted manifest.conf SYMLINK is
#      replaced by the flip, the victim keeps its bytes (never opened);
#   c) the #985 adoption: a pre-existing manifest's mode survives the
#      republish (without adoption the twin flips at mktemp's 600);
#   d) the staging-mktemp failure arm: a mktemp refusing exactly the
#      twin template warns with the named staging cause, keeps the
#      line, and cleans the stage dir (the pre-fix bare call slips
#      past the stub and publishes, so the leg reds on the old shape,
#      root included);
#   e) the adoption-failure arm: a refusing chown warns and SKIPS the
#      flip (the line stays unpublished, no twin, no stage residue);
#   f) the cat-failure arm: a failing cat into the twin warns, keeps
#      the line, and cleans twin and stage;
#   g) the captured-value adoption: a planted manifest.conf symlink
#      cannot steer the published owner/mode (the prelude's captured
#      values win) — the setuid-copy chain of #1036 b R2;
#   h) the capture block itself (drive of the extraction, #1036 e
#      W2): a planted symlink CLEARS the capture (the lstat-default
#      discriminator — a future stat -L would keep the values and red
#      here), a regular file lands the canonical LC_ALL=C %F values.
_w1drv() { # $1 = scratch dir; $2.. = prelude lines; stdout+stderr
    _w1d="$1"
    shift
    {
        printf '%s\n' \
            'mkdir -p "$1/dump"' \
            'dm_dir=$1/dump' \
            'dm_resid=$1/resid' \
            'MKTEMP_LOG=$1/mktemp.log'
        printf '%s\n' "$@"
        printf 'printf "OK|projA|127.0.0.1|a.sql.gz\\nOK|projB|127.0.0.1|b.sql.gz\\n" >"$dm_resid"\n'
        sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
        sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
        printf '_dmi_drop_publish projA\n'
    } >"$_w1d/run.sh"
    sh "$_w1d/run.sh" "$_w1d" 2>&1
}
# a) the root-only staging template (the fix discriminator, #1036 a
# V1). The recording mktemp logs to a MARKER FILE, not stderr: both
# helper mktemp calls carry 2>/dev/null at the call site, so stderr
# logging would be swallowed by the very redirection the shape guard
# carries (the marker-file proof is the #1033 b B3 recurl idiom). The
# logged template must name the root-only stage dir under the scratch
# root (dm_dir's parent) — the random stage suffix makes this a
# pattern assert, not a fixed string.
_w1a="$(work_new)"
mkdir -p "$_w1a"
_w1a_out="$(_w1drv "$_w1a" \
    'mktemp() { printf "%s\n" "$*" >>"$MKTEMP_LOG"; command mktemp "$@"; }')" || true
if grep -qE '\.root-stage-import\.[A-Za-z0-9]{6}/manifest\.conf\.opk-new\.XXXXXX' "$_w1a/mktemp.log" 2>/dev/null &&
    grep -q '^OK|projB|' "$_w1a/dump/manifest.conf" &&
    ! grep -q '^OK|projA|' "$_w1a/dump/manifest.conf" &&
    [ -z "$(find "$_w1a" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "W1 a: the republish stages in the root-only stage dir (template logged), flip renames, stage cleaned"
else
    fail "W1 a: staging template leg (log=$(cat "$_w1a/mktemp.log" 2>/dev/null | tr '\n' ';') manifest=$(cat "$_w1a/dump/manifest.conf" 2>/dev/null | tr '\n' ';') out=$(printf '%s\n' "$_w1a_out" | head -2))"
fi
# b) the rename-only contract against a planted link.
_w1b="$(work_new)"
mkdir -p "$_w1b"
printf 'PRECIOUS\n' >"$_w1b/victim"
mkdir -p "$_w1b/dump"
ln -s "$_w1b/victim" "$_w1b/dump/manifest.conf"
_w1b_out="$(_w1drv "$_w1b")" || true
if [ "$(cat "$_w1b/victim")" = "PRECIOUS" ] &&
    [ -f "$_w1b/dump/manifest.conf" ] && [ ! -L "$_w1b/dump/manifest.conf" ] &&
    grep -q '^OK|projB|' "$_w1b/dump/manifest.conf" &&
    ! grep -q '^OK|projA|' "$_w1b/dump/manifest.conf"; then
    pass "W1 b: a planted manifest.conf symlink is replaced by the rename, victim intact"
else
    fail "W1 b: rename-only contract leg (victim=$(cat "$_w1b/victim" 2>/dev/null) link=$([ -L "$_w1b/dump/manifest.conf" ] && echo yes || echo no) out=$(printf '%s\n' "$_w1b_out" | head -2))"
fi
# c) the #985 adoption leg: the pre-existing manifest's mode survives.
_w1c="$(work_new)"
mkdir -p "$_w1c/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1c/dump/manifest.conf"
chmod 640 "$_w1c/dump/manifest.conf"
_w1c_out="$(_w1drv "$_w1c" \
    'dm_ref_type="regular file"' \
    'dm_ref_own=$(id -u):$(id -g)' \
    'dm_ref_mode=640')" || true
if [ "$(stat -c %a "$_w1c/dump/manifest.conf")" = "640" ] &&
    ! grep -q '^OK|projA|' "$_w1c/dump/manifest.conf"; then
    pass "W1 c: the republished manifest keeps the pre-existing mode (#985 adoption)"
else
    fail "W1 c: adoption leg (mode=$(stat -c %a "$_w1c/dump/manifest.conf" 2>/dev/null) out=$(printf '%s\n' "$_w1c_out" | head -2))"
fi
# d) the staging-mktemp failure arm (root-safe, template-scoped stub):
# the twin twin template refuses, the stage dir is cleaned with it.
_w1d="$(work_new)"
mkdir -p "$_w1d/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1d/dump/manifest.conf"
_w1d_out="$(_w1drv "$_w1d" \
    'mktemp() { case "${1:-}" in *manifest.conf.opk-new*) return 1 ;; esac; command mktemp "$@"; }')" || true
if printf '%s\n' "$_w1d_out" | grep -q 'cannot stage the manifest republish' &&
    printf '%s\n' "$_w1d_out" | grep -q '(staging dir unwritable?)' &&
    grep -q '^OK|projA|' "$_w1d/dump/manifest.conf" &&
    [ -z "$(find "$_w1d" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "W1 d: staging-mktemp failure warns with the named staging cause, line kept, stage cleaned"
else
    fail "W1 d: staging failure arm (out=$(printf '%s\n' "$_w1d_out" | head -3))"
fi
# e) the adoption failure arm (L1: the fail-soft spot executed): a
# chown stub refusing the adoption warns and SKIPS the flip — the
# manifest keeps its line (the drop stays unpublished), no twin leaks,
# never an un-adopted flip.
_w1e="$(work_new)"
mkdir -p "$_w1e/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1e/dump/manifest.conf"
_w1e_out="$(_w1drv "$_w1e" \
    'dm_ref_type="regular file"' \
    'dm_ref_own=$(id -u):$(id -g)' \
    'dm_ref_mode=640' \
    'chown() { return 1; }')" || true
if printf '%s\n' "$_w1e_out" | grep -q 'could not adopt the manifest' &&
    grep -q '^OK|projA|' "$_w1e/dump/manifest.conf" &&
    [ -z "$(find "$_w1e" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "W1 e: failed adoption warns and keeps the line, no un-adopted flip"
else
    fail "W1 e: adoption failure arm (out=$(printf '%s\n' "$_w1e_out" | head -3))"
fi
# f) the cat-failure arm (#1036 b M4: the arm had no functional leg):
# a failing cat into the twin warns, keeps the line, and cleans twin
# and stage.
_w1f="$(work_new)"
mkdir -p "$_w1f/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1f/dump/manifest.conf"
_w1f_out="$(_w1drv "$_w1f" \
    'cat() { return 1; }')" || true
if printf '%s\n' "$_w1f_out" | grep -q 'could not copy the residual manifest' &&
    grep -q '^OK|projA|' "$_w1f/dump/manifest.conf" &&
    [ -z "$(find "$_w1f" \( -name '*.opk-new.*' -o -name '.root-stage-import.*' \) -print -quit 2>/dev/null)" ]; then
    pass "W1 f: cat failure warns and keeps the line, twin and stage cleaned"
else
    fail "W1 f: cat-failure arm (out=$(printf '%s\n' "$_w1f_out" | head -3))"
fi
# g) the adoption uses the CAPTURED values (#1036 b R2, #1036 c T1):
# a manifest.conf symlink planted mid-loop must not influence the
# published manifest — the twin carries the owner/mode captured at the
# gated staging read (the drive prelude stands in for that capture),
# never the plant target's. The plant-target carries a distinctive
# 4755 mode an on-path dereference would copy (the setuid-exec shape
# the capture design exists to break).
_w1g="$(work_new)"
mkdir -p "$_w1g/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1g/plant-target"
chmod 4755 "$_w1g/plant-target"
ln -s "$_w1g/plant-target" "$_w1g/dump/manifest.conf"
_w1g_out="$(_w1drv "$_w1g" \
    'dm_ref_type="regular file"' \
    'dm_ref_own=$(id -u):$(id -g)' \
    'dm_ref_mode=640')" || true
if [ "$(stat -c %a "$_w1g/dump/manifest.conf")" = "640" ] &&
    [ -f "$_w1g/dump/manifest.conf" ] && [ ! -L "$_w1g/dump/manifest.conf" ] &&
    ! grep -q '^OK|projA|' "$_w1g/dump/manifest.conf"; then
    pass "W1 g: a planted manifest.conf link cannot steer the adoption (captured values win)"
else
    fail "W1 g: adoption capture leg (mode=$(stat -c %a "$_w1g/dump/manifest.conf" 2>/dev/null) out=$(printf '%s\n' "$_w1g_out" | head -2))"
fi
# h) the capture block behavioral drive (#1036 e W2: the gate's
# refusal arm had no executing leg — the harness drives only the
# helper, never the capture). The block is extracted and driven
# twice: a planted SYMLINK at dm_found must CLEAR the capture (the
# lstat-default discriminator — a future stat -L/--dereference would
# resolve the link, keep the values, and red here), and a regular
# file must land the canonical LC_ALL=C %F values.
_w1h="$(work_new)"
mkdir -p "$_w1h/dump"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1h/plant-target"
chmod 4755 "$_w1h/plant-target"
ln -s "$_w1h/plant-target" "$_w1h/dump/manifest.conf"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w1h/regular-manifest"
chmod 640 "$_w1h/regular-manifest"
{
    printf '%s\n' 'dm_found=$1'
    sed -n '/^    dm_ref_type=$/,/^    fi$/p' "$MIG"
    printf '%s\n' 'printf "type=[%s] own=[%s] mode=[%s]\n" "${dm_ref_type:-}" "${dm_ref_own:-}" "${dm_ref_mode:-}"'
} >"$_w1h/run.sh"
_w1h_out="$(sh "$_w1h/run.sh" "$_w1h/dump/manifest.conf" 2>&1)" || true
_w1hr_out="$(sh "$_w1h/run.sh" "$_w1h/regular-manifest" 2>&1)" || true
if printf '%s\n' "$_w1h_out" | grep -q 'type=\[\] own=\[\] mode=\[\]' &&
    printf '%s\n' "$_w1hr_out" | grep -q 'type=\[regular file\] own=\[' &&
    printf '%s\n' "$_w1hr_out" | grep -q 'mode=\[640\]' &&
    [ "$(stat -c %a "$_w1h/plant-target")" = "4755" ]; then
    pass "W1 h: the capture clears on a planted symlink (lstat-default) and lands canonical values on a regular file"
else
    fail "W1 h: capture block drive (planted=$_w1h_out regular=$_w1hr_out)"
fi
# c V2 functional: the mktemp failure arm — a dead TMPDIR fails the
# helper's staging mktemp; warn and keep (never a silent skip).
_w5v3="$(work_new)"
mkdir -p "$_w5v3/dumps"
printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w5v3/dumps/manifest.staged"
printf 'A\n' >"$_w5v3/dumps/a.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { return 0; }' \
        'dm_manifest=$1/manifest.staged' \
        'dm_resid=$1/resid'
    printf 'cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
} >"$_w5v3/run.sh"
_w5v3_out="$(TMPDIR="$_w5v3/no-such-dir" sh "$_w5v3/run.sh" "$_w5v3/dumps" 2>&1)" || true
if printf '%s\n' "$_w5v3_out" | grep -q 'cannot stage the manifest drop' &&
    grep -q '^OK|projA|' "$_w5v3/dumps/manifest.staged"; then
    pass "X3: mktemp failure warns and keeps the line (staging arm executed)"
else
    fail "X3: mktemp failure must warn and keep (out=$(printf '%s\n' "$_w5v3_out" | head -4))"
fi
# L1 failure-path pin (reworked b Y1): a read error on the RESIDUAL
# (the drop's only manifest operand now — the dump-dir file is never
# opened) must take the rc >= 2 arm — warn on stderr (the way an
# operator sees it) and keep the line, never silently skip the resume
# bookkeeping. The dump-dir manifest stays untouched by construction.
# Root-hermetic (#859): under root, grep reads through the 000 mode via
# CAP_DAC_OVERRIDE and this leg reds spuriously (same caveat as the
# Y2 legs in the sibling suite) — uid-gated with a disclosed skip.
if [ "$(id -u)" != 0 ]; then
    _w5c="$(work_new)"
    mkdir -p "$_w5c/dumps"
    printf 'OK|projA|127.0.0.1|a.sql.gz\n' >"$_w5c/dumps/manifest.conf"
    printf 'A\n' >"$_w5c/dumps/a.sql.gz"
    # staging copy (readable) mirrors the function's find+cat staging; the
    # residual goes unreadable after seeding so only the drop-grep fails
    cp "$_w5c/dumps/manifest.conf" "$_w5c/dumps/manifest.staged"
    {
        printf '%s\n' \
            'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
            'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
            '_ddev_migrate_run_as() { return 0; }' \
            'dm_manifest=$1/manifest.staged' \
            'dm_resid=$1/resid.unreadable'
        printf 'cat "$dm_manifest" >"$dm_resid" && chmod 000 "$dm_resid"\n'
        sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
        sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
        sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    } >"$_w5c/run.sh"
    _w5c_out="$(sh "$_w5c/run.sh" "$_w5c/dumps" 2>&1)" || true
    if printf '%s\n' "$_w5c_out" | grep -q 'could not drop projA from the dump manifest' &&
        grep -q '^OK|projA|' "$_w5c/dumps/manifest.conf"; then
        pass "D3: unreadable residual warns and keeps the line (drop failure path executed)"
    else
        _w5ccap="$(printf '%s\n' "$_w5c_out" | head -4)"
        fail "D3: drop failure must warn and keep the line (out=$_w5ccap)"
    fi
else
    echo "  SKIP  D3 unreadable-residual pin needs a non-root suite user (root reads through 000) (#859)"
fi

# --- 6. install.sh wiring ----------------------------------------------------------

check_live "install.sh documents --skip-ddev-migration in the header" "$INSTALL" -q -- '--skip-ddev-migration'
check_live "install.sh parses --skip-ddev-migration" \
    "$INSTALL" \
    -q -- '--skip-ddev-migration) SKIP_DDEV_MIGRATION=true'
check_live "install.sh sources ddev-migrate.sh" "$INSTALL" -q 'opencode-permissions-kit-lib/sh/ddev-migrate.sh'
check_live "install.sh fetch list includes ddev-migrate.sh" \
    "$INSTALL" \
    -q 'opencode-permissions-kit-lib/sh/ddev-migrate.sh'
# round a B1: || true keeps the one-red-row failure path under set -e.
_fm_exp_src=$(live_src "$INSTALL_CORE") || true
check "install.sh runs the export in Step 4b (before the Step 5 handover)" \
    sh -c 'export_ln=$(printf "%s\n" "$1" | grep -n "ddev_migrate_export \"" | head -1 | cut -d: -f1);
        hand_ln=$(printf "%s\n" "$1" | grep -n "ddev_handover_root \"" | head -1 | cut -d: -f1);
        [ -n "$export_ln" ] && [ -n "$hand_ln" ] && [ "$export_ln" -lt "$hand_ln" ]' _ "$_fm_exp_src"
check_live "install.sh stamps DDEV_EXPORTED=1 after a successful export" "$INSTALL_CORE" -q 'DDEV_EXPORTED=1'
check_live "install.sh gates the DDEV_EXPORTED stamp on zero failures" "$INSTALL_CORE" -qF '[ "$DD_MIG_FAIL" -eq 0 ]'
# 0.0.44d F1: the counts now come from the export function's return
# state (set from the authoritative stage copy BEFORE the finalize hands
# the tree to the agent). A re-grep of the dump-dir manifest here would
# read an agent-owned file as root — the old pin demanded exactly that.
check "install.sh uses the propagated DD_MIG_* counts, never a manifest re-grep (F1)" \
    sh -c "grep -qF '[ -n \"\${DD_MIG_OK:-}\${DD_MIG_FAIL:-}\" ]' \"\$1\" && ! grep -qF 'grep -c \"^OK|\"' \"\$1\"" _ "$INSTALL_CORE"
# Order pinned (#998): the FAIL list must precede the continue gate —
# presence alone stays green if the list is moved below the question
# (missing anchor fails loud). The || true guards are pipefail
# insurance only: on the suites' dash contract a cut-terminated
# pipeline cannot abort under set -e (#1192 a R2), the loud arm is the
# -n check below.
_fm_list_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'could NOT be exported' | head -1 | cut -d: -f1) || true
_fm_gate_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'Continue the install anyway' | head -1 | cut -d: -f1) || true
if [ -n "$_fm_list_ln" ] && [ -n "$_fm_gate_ln" ] && [ "$_fm_list_ln" -lt "$_fm_gate_ln" ]; then
    pass "install.sh lists failed projects before continuing""\
 (order: list $_fm_list_ln < gate $_fm_gate_ln)"
else
    fail "install.sh FAIL-list order violated""\
 (list: ${_fm_list_ln:-missing}, gate: ${_fm_gate_ln:-missing})"
fi
# (#824 D5) the FAIL list is registry/manifest-derived (the export name
# gate refuses only slash/dash shapes — escape bytes pass) and renders at
# a root-terminal abort question: the display scrubs like the export
# summary's outside-warning list (the #642 a S1 class idiom; the raw
# printf pipeline is pinned absent).
check_live "install.sh scrubs the FAIL list display (#824 D5)" \
    "$INSTALL_CORE" -qF 's/[^ -~][^ -~]*/?/g'
check_absent "no raw FAILLIST display left (#824 D5)" \
    "$INSTALL_CORE" -qF "sed '/^\$/d; s/^/     /'"
# Order pinned (#998, same class): the ask must precede the continue
# marker — moved below the "(failures accepted)" log the install would
# announce accepted failures before the consent question. The default-n
# presence leg stays (the "default: abort" half of the claim); a
# missing anchor fails loud. The || true guards are pipefail insurance
# only (#1192 a R2 — see the twin pin above).
_fm_ask_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'ui_confirm "Continue the install anyway' | head -1 | cut -d: -f1) || true
_fm_def_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'become unreachable)" "n' | head -1 | cut -d: -f1) || true
_fm_go_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'failures accepted' | head -1 | cut -d: -f1) || true
if [ -n "$_fm_ask_ln" ] && [ -n "$_fm_def_ln" ] && [ -n "$_fm_go_ln" ] &&
    [ "$_fm_ask_ln" -lt "$_fm_go_ln" ]; then
    pass "install.sh asks before continuing with failed exports""\
 (default: abort, order: ask $_fm_ask_ln < continue $_fm_go_ln)"
else
    fail "install.sh ask-before-continue order violated""\
 (ask: ${_fm_ask_ln:-missing}, default-n: ${_fm_def_ln:-missing}, continue: ${_fm_go_ln:-missing})"
fi
# Order pinned (#998, weakest member of the class): the decline-abort
# message must sit BEFORE the handover call — a reorder that keeps the
# (then-false) message below the handover stays green on presence only.
# The dot is bracketed (#1192 a R1): a message reword reshaping the
# literal ".ddev" must not keep the anchor alive.
_fm_abort_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'the [.]ddev handover did NOT run' | head -1 | cut -d: -f1) || true
_fm_ho_ln=$(live_src "$INSTALL_CORE" |
    grep -n 'ddev_handover_root "' | head -1 | cut -d: -f1) || true
if [ -n "$_fm_abort_ln" ] && [ -n "$_fm_ho_ln" ] && [ "$_fm_abort_ln" -lt "$_fm_ho_ln" ]; then
    pass "install.sh aborts BEFORE the handover when the user declines""\
 (order: abort $_fm_abort_ln < handover $_fm_ho_ln)"
else
    fail "install.sh decline-abort order violated""\
 (abort: ${_fm_abort_ln:-missing}, handover: ${_fm_ho_ln:-missing})"
fi
check_live "install.sh keeps exporting the remaining projects on failure (non-fatal loop)" "$MIG" -qF 'continue'
check_live "install.sh skips the export when already stamped" "$INSTALL_CORE" -q 'DDEV_EXPORTED_PRE'

# --- 6b. production-WSL findings (nb-laptop burn-in; workspace notes deleted) ----

# ddev detection: version probe falls back to the DEFAULT user — `ddev
# version` can come up empty as root while working as the actual user.
# (HOME rides DEV_HOME since 0.0.44a V14 — getent-resolved, /home/<name>
# only the fallback.)
if live_src "$INSTALL_CORE" | grep -q 'DDEV_BIN_DEV' &&
    live_src "$INSTALL_CORE" | grep -q 'sudo -u "$DEFAULT_USER" env HOME="$DEV_HOME"'; then
    pass "install.sh probes the ddev version as the DEFAULT user too"
else
    fail "install.sh probes the ddev version as the DEFAULT user too"
fi
if live_src "$INSTALL_CORE" | grep -q 'version could not be read' &&
    live_src "$INSTALL_CORE" | grep -q 'not installed (optional'; then
    pass "install.sh inventory distinguishes found-but-unreadable from missing"
else
    fail "install.sh inventory distinguishes found-but-unreadable from missing"
fi
# --- 6c. issue #1279 behavioral: the verdict keys on the gated state ----
#
# The found/missing messaging keyed on a RAW `command -v ddev` beside
# the gated DDEV_BIN state: a gate-rejected relative hit (a planted
# bin/ddev on a relative PATH element) rendered the found-but-
# unreadable warn for a ddev that exists nowhere absolute. Two
# behavioral drives over do_plan_phase pin both directions:
#   A - relative PATH element, executable planted bin/ddev: the
#       not-found arm must render, never the found-unreadable warn,
#       and the canary proves the plant never executed.
#   B - the same stub reached as an ABSOLUTE hit: the gate accepts it,
#       the version probe runs it (canary appears) and the found arm
#       renders - the arm is keyed, not unconditional.
# Drive shape: the lib is sourced, then every upstream gate is stubbed
# (the stub prelude loads AFTER the lib - the invocation-scoped reset),
# PATH is assigned INSIDE the -c body (a PATH assignment prefix would
# resolve the driver itself under the stub), and the flow is bounded at
# the second ui_section ("Inventory", exit 43): the ddev warn renders
# before it and every block between is read-only under the stubs.
# mkdir is stubbed because the backup block's mkdir guard would exit 1
# on the closed stub PATH; tr is the one real external the charset
# sanitize at the phase entry needs.
_1279w="$(work_new)"
cat >"$_1279w/stubs.sh" <<'EOF'
# stub prelude for the #1279 drive - loaded AFTER the lib
banner() { :; }
confirm() { return 0; }
log() { :; }
ui_info() { :; }
ui_detail() { :; }
ui_have() { :; }
ui_atten() { :; }
ui_menu() { :; }
ui_warn() { printf "WARN %s\n" "$*"; }
ui_error() { printf "ERROR %s\n" "$*"; }
mkdir() { :; }
curl() { :; }
setfacl() { :; }
_root_user_gate() { :; }
_distro_gate() { :; }
_py3_health_probe() { :; }
git_check_report() { :; }
path_sane_tilde_home() { :; }
install_dev_home_resolve() { :; }
ui_section() { _n=$((_n+1)); if [ "$_n" -eq 2 ]; then exit 43; fi; }
EOF
# Scenario A fixture: relative PATH element with a planted executable
# ddev; the canary file appears only if the stub ever executes.
mkdir -p "$_1279w/a/bin"
_1279can_a="$_1279w/a/canary-executed"
printf '#!/bin/sh\n: > "%s"\n' "$_1279can_a" >"$_1279w/a/bin/ddev"
chmod +x "$_1279w/a/bin/ddev"
ln -s /usr/bin/tr "$_1279w/a/bin/tr"
# Engagement assert: the plant is live for the SAME lookup the site
# uses - command -v under PATH=bin from the fixture cwd.
_1279hit_a="$(cd "$_1279w/a" && sh -c 'PATH="bin"; command -v ddev')" || _1279hit_a=""
_1279a_rc=0
_1279a_out="$(cd "$_1279w/a" && SUDO_USER=dev SKIP_PROMPTS=true sh -c '
    PATH="bin"
    . "$1"
    . "$2"
    do_plan_phase
' _ "$INSTALL_CORE" "$_1279w/stubs.sh" </dev/null 2>&1)" || _1279a_rc=$?
if [ "$_1279hit_a" = "bin/ddev" ] &&
    [ "$_1279a_rc" -eq 43 ] &&
    printf '%s' "$_1279a_out" | grep -qF 'WARN ddev not found' &&
    ! printf '%s' "$_1279a_out" | grep -qF 'version could not be read' &&
    [ ! -e "$_1279can_a" ]; then
    pass "install ddev verdict: a gate-rejected relative hit takes the not-found arm (#1279)"
else
    fail "install ddev verdict relative-hit arm broken (hit=$_1279hit_a rc=$_1279a_rc) (#1279)"
fi
# Scenario B fixture: the same stub reached through an ABSOLUTE PATH
# element - the gate accepts it and the version probe executes it.
mkdir -p "$_1279w/b/bin"
_1279bin_b="$_1279w/b/bin"
_1279can_b="$_1279w/b/bin-ran"
printf '#!/bin/sh\n: > "%s"\n' "$_1279can_b" >"$_1279w/b/bin/ddev"
chmod +x "$_1279w/b/bin/ddev"
ln -s /usr/bin/tr "$_1279w/b/bin/tr"
export _1279bin_b
_1279hit_b="$(cd "$_1279w/b" && sh -c 'PATH="$_1279bin_b"; command -v ddev')" || _1279hit_b=""
_1279b_rc=0
_1279b_out="$(cd "$_1279w/b" && SUDO_USER=dev SKIP_PROMPTS=true sh -c '
    PATH="$_1279bin_b"
    . "$1"
    . "$2"
    do_plan_phase
' _ "$INSTALL_CORE" "$_1279w/stubs.sh" </dev/null 2>&1)" || _1279b_rc=$?
if [ "$_1279hit_b" = "$_1279bin_b/ddev" ] &&
    [ "$_1279b_rc" -eq 43 ] &&
    printf '%s' "$_1279b_out" | grep -qF 'ddev found but the version could not be read' &&
    ! printf '%s' "$_1279b_out" | grep -qF 'WARN ddev not found' &&
    [ -e "$_1279can_b" ]; then
    pass "install ddev verdict: an accepted absolute hit keeps the found arm and runs the probe (#1279)"
else
    fail "install ddev verdict absolute-hit arm broken (hit=$_1279hit_b rc=$_1279b_rc) (#1279)"
fi
check_live "migration detection is gated on the registry, not the binary" \
    "$INSTALL_CORE" \
    -qF 'if [ -d "$DEV_HOME/.ddev" ]; then'
# _ddev_migrate_bin must consider per-user install paths (sudo -u does not
# inherit the dev user's PATH).
if live_src "$MIG" | grep -q '.local/bin/ddev' &&
    live_src "$MIG" | grep -q '.ddev/bin/ddev'; then
    pass "ddev resolution includes the user's private install paths"
else
    fail "ddev resolution includes the user's private install paths"
fi
# Runtime db-less projects are SKIP, not FAIL (hotfix log: "service db
# does not exist (state=doesnotexist)").
check_live "runtime db-less export failure is classified no-db-service" "$MIG" -q 'no-db-service'
if live_src "$INSTALL" | grep -q 'Ddev dumps' &&
    live_src "$INSTALL" | grep -q 'bin/ddev-migrate import'; then
    pass "install.sh shows the dumps + import hint in the summary"
else
    fail "install.sh shows the dumps + import hint in the summary"
fi
if live_src "$INSTALL_CORE" | grep -q 'ddev projects' &&
    live_src "$INSTALL_CORE" | grep -q 'ddev_migrate_registry'; then
    pass "install.sh inventory counts the dev user's ddev projects"
else
    fail "install.sh inventory counts the dev user's ddev projects"
fi
check_live "install.sh plan mentions the database export when projects exist" \
    "$INSTALL_CORE" \
    -q 'export ddev databases'
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-migrate.sh 644' &&
    live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/bin/ddev-migrate 755' &&
    live_src "$INSTALL_CORE" | grep -q 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys ddev-migrate.sh to the library (lib_deploy manifest)"
else
    fail "install.sh deploys ddev-migrate.sh to the library (lib_deploy manifest)"
fi

# --- 7. update.sh / status.sh wiring ------------------------------------------------

check_live "update.sh KIT_FILES includes ddev-migrate.sh" \
    "$UPDATE" \
    -q 'opencode-permissions-kit-lib/sh/ddev-migrate.sh'
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-migrate.sh 644' &&
    live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/bin/ddev-migrate 755' &&
    live_src "$UPDATE_CORE" | grep -q 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys ddev-migrate.sh (lib_deploy manifest)"
else
    fail "update.sh deploys ddev-migrate.sh (lib_deploy manifest)"
fi
if live_src "$STATUS_CORE" | grep -q 'db dumps' &&
    live_src "$STATUS_CORE" | grep -q 'bin/ddev-migrate import'; then
    pass "status.sh reports dumps waiting for import"
else
    fail "status.sh reports dumps waiting for import"
fi

# --- 7b. status manifest count: regular-only classification (#1128 a S-2) --------------
# Functional drive of _st_ddev_db_dumps (col-0 extract): the shipped
# _mig_root literal is rewritten to the suite scratch in the COPY (the
# rewrite is load-bearing and fail-loud — the byte guard below refuses
# a copy still carrying the real root; the rendered row also names the
# fixture dir's basename, but the case-B assert matches the count
# phrase only, so the byte guard alone carries the break-rewrite
# defense — #1128 b F2); ui_* stubs capture the rows inside
# the child shell. Case A: a planted manifest.conf SYMLINK in the
# agent-owned finalized dir must NOT be followed — no dump row renders
# (the count stays 0; pre-fix the grep followed the link and counted
# the TARGET's OK lines, the S6 line-count oracle the ddev-migrate
# family eliminated). Case B: a regular manifest counts its OK lines
# into the waiting-for-import row (no regression).
S2W="$(work_new)"
mkdir -p "$S2W/root/ddev-migration-20260101-010000"
extract_func "$STATUS_CORE" _st_ddev_db_dumps |
    sed "s|_mig_root=\"/var/backups/opencode-permissions-kit\"|_mig_root=\"$S2W/root\"|" \
        >"$S2W/fn.sh"
if [ -s "$S2W/fn.sh" ] && grep -qF "$S2W/root" "$S2W/fn.sh" &&
    ! grep -qF '/var/backups/opencode-permissions-kit' "$S2W/fn.sh"; then
    pass "status db-dumps drive: extraction + scratch rewrite landed (#1128 a S-2)"
else
    fail "status db-dumps drive: extraction or scratch rewrite failed (#1128 a S-2)"
fi
printf 'OK|ghost|/nowhere|ghost.sql.gz\nOK|ghost2|/nowhere|ghost2.sql.gz\n' >"$S2W/victim.conf"
ln -s "$S2W/victim.conf" "$S2W/root/ddev-migration-20260101-010000/manifest.conf"
S2OUTA="$(sh -c '
    ui_kv_ok() { :; }
    ui_kv_warn() { printf "WARNROW:%s\n" "$2"; }
    ui_detail() { :; }
    LIBDIR="/nonexistent-lib"
    OPENCODE_USER="nosuchuser-s2"
    . "$1"
    _st_ddev_db_dumps
' _ "$S2W/fn.sh" 2>&1)"
check_fail "status count refuses to follow a planted manifest symlink (S6 oracle closed, #1128 a S-2)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'dump(s)'" _ "$S2OUTA"
rm -f "${S2W:?}/root/ddev-migration-20260101-010000/manifest.conf"
printf 'OK|alpha|/roots/alpha|alpha.sql.gz\nOK|gamma|/roots/gamma|gamma.sql.gz\nSKIP|nodb|/roots/nodb|none\n' \
    >"$S2W/root/ddev-migration-20260101-010000/manifest.conf"
S2OUTB="$(sh -c '
    ui_kv_ok() { :; }
    ui_kv_warn() { printf "WARNROW:%s\n" "$2"; }
    ui_detail() { :; }
    LIBDIR="/nonexistent-lib"
    OPENCODE_USER="nosuchuser-s2"
    . "$1"
    _st_ddev_db_dumps
' _ "$S2W/fn.sh" 2>&1)"
case "$S2OUTB" in
    *"2 dump(s) waiting for import"*)
        pass "status count renders a regular manifest into the waiting-for-import row (#1128 a S-2)"
        ;;
    *) fail "status count must render a regular manifest's OK lines (got: $S2OUTB) (#1128 a S-2)" ;;
esac
rm -rf "${S2W:?}"
if live_src "$STATUS_CORE" | grep -q 'project_list.yaml' &&
    live_src "$STATUS_CORE" | grep -q 'approot:'; then
    pass "status.sh import detection knows the ddev >= 1.23 project_list.yaml"
else
    fail "status.sh import detection knows the ddev >= 1.23 project_list.yaml"
fi

# --- 8. Makefile + CI wiring --------------------------------------------------------

if make -C "$SCRIPT_DIR/../.." -n lint 2>/dev/null | grep -q 'ddev-migrate.sh' &&
    live_src "$MAKEFILE" | grep -qF 'shellcheck shell='; then
    pass "make lint covers ddev-migrate.sh (disk-derived list, 0.0.42d C4)"
else
    fail "make lint covers ddev-migrate.sh (disk-derived list, 0.0.42d C4)"
fi
# Chain membership via the wrapped test: span (issue #464): a bare grep
# would also match the suite's .PHONY continuation line and pass without
# chain membership -- the awk span reads the test: block only.
_test_chain="$(test_chain "$MAKEFILE")"
echo "$_test_chain" | grep -qxF 'test-ddev-migrate' &&
    pass "Makefile has a test-ddev-migrate target in the test: list" ||
    fail "Makefile has a test-ddev-migrate target in the test: list"
check_live "test-unit.yml run step mentions the new test" "$TEST_CI" -q 'test-ddev-migrate.sh'
# ddev-migrate.sh is a sourced lib (bin/ddev-migrate dispatcher, status.sh)
# — per the repo invariant (755 <=> executed by path) it must be 100644.
check "ddev-migrate.sh is a sourced lib (git 100644, not executed by path)" \
    sh -c '[ "$(git -C "$2" ls-files -s -- files/opencode-permissions-kit-lib/sh/ddev-migrate.sh | cut -d" " -f1)" = "100644" ]' _ x "$SCRIPT_DIR/../.."

# --- 9. rootless bind-mounts switch (ddev 1.25.0-1.25.2) ---------------------------
# ddev_rootless_bindmounts lives in ddev-handover.sh (sourced by the
# same three callers): docker-rootless + old ddev -> set the global
# no-bind-mounts switch; modern ddev (>= 1.25.3) and podman keep bind
# mounts. Uses the fake ddev from section 4 (logs every call).
HAND="$FILES/opencode-permissions-kit-lib/sh/ddev-handover.sh"
bm_run() {
    sh -c '. "$1"
        _ddev_handover_run_as() { shift 1; "$@"; }
        ddev_rootless_bindmounts oc "$2" "$3" "$4"
        echo "rc=$?"' _ "$HAND" "$1" "$2" "$3"
}
: >"$WORK/ddev-bm.log"
OUT=$(DDEV_LOG="$WORK/ddev-bm.log" PATH="$WORK/bin:$PATH" bm_run docker-rootless 1.25.2 "$WORK/bin/ddev")
check "ddev 1.25.2 on docker-rootless sets the switch" \
    sh -c "printf '%s' \"\$2\" | grep -q 'rc=0' && grep -q 'ddev:config global --no-bind-mounts' \"\$1\"" _ "$WORK/ddev-bm.log" "$OUT"
OUT=$(DDEV_LOG="$WORK/ddev-bm.log" PATH="$WORK/bin:$PATH" bm_run docker-rootless 1.25.0 "$WORK/bin/ddev")
check "ddev 1.25.0 on docker-rootless sets the switch" \
    sh -c "printf '%s' \"\$2\" | grep -q 'rc=0'" _ "$WORK/ddev-bm.log" "$OUT"
_n=$(wc -l <"$WORK/ddev-bm.log" | tr -d ' ')
assert_eq "modern ddev (1.25.3+) keeps bind mounts (no third call)" "2" "$_n"
OUT=$(DDEV_LOG="$WORK/ddev-bm.log" PATH="$WORK/bin:$PATH" bm_run docker-rootless 1.25.3 "$WORK/bin/ddev")
check "ddev 1.25.3 on docker-rootless is a no-op (rc=1)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'rc=1$'" _ "$OUT"
OUT=$(DDEV_LOG="$WORK/ddev-bm.log" PATH="$WORK/bin:$PATH" bm_run podman-rootless 1.25.2 "$WORK/bin/ddev")
check "podman-rootless never touches the switch (rc=1)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'rc=1$'" _ "$OUT"
OUT=$(bm_run docker-rootless 1.25.2 "/does/not/exist")
check "unknown ddev binary reports rc=2 (wanted, not possible)" \
    sh -c "printf '%s' \"\$1\" | grep -q 'rc=2$'" _ "$OUT"
# install.sh/config.sh run under set -e: the "not needed" rc=1 must be
# consumable by the if/else caller pattern without aborting (regression:
# a bare call + `case $?` killed install.sh at Step 4 on modern ddev).
OUT=$(sh -c 'set -e
    . "$1"
    _ddev_handover_run_as() { shift 1; "$@"; }
    if ddev_rootless_bindmounts oc docker-rootless 1.25.4 /bin/true; then :
    else case $? in 2) exit 9 ;; esac
    fi
    echo survived' _ "$HAND")
assert_eq "rc=1 (not needed) never trips set -e in the caller pattern" "survived" "$OUT"

CONFIG_SH="$FILES/opencode-permissions-kit-lib/management/config.sh"
if live_src "$INSTALL_CORE" | grep -q 'ddev_rootless_bindmounts "$OPENCODE_USER"' &&
    live_src "$INSTALL_CORE" | grep -qF '[ -n "$DDEV_BIN" ] && [ -n "$DDEV_VERSION" ]'; then
    pass "install.sh wires the bind-mounts switch (backend + version gated)"
else
    fail "install.sh wires the bind-mounts switch (backend + version gated)"
fi
check_live "config.sh wires the bind-mounts switch on backend changes" \
    "$CONFIG_SH" \
    -q 'ddev_rootless_bindmounts "$OPENCODE_USER"'

# --- 9b. the #1205 absolute-value gates (the #1120 family shape) -------------------
# Tripwires over the three sibling resolution sites the wave gated: a
# relative command -v hit classifies (and later executes) against this
# process's CWD, so only an absolute candidate/probe operand passes.
check_live "migrate bin resolution: only an absolute candidate feeds the probes (#1205)" \
    "$MIG" -qF '/*) [ -f "$dm_c" ] && [ -x "$dm_c" ] && {'
check_live "bindmounts recheck: only an absolute bin feeds the probe (#1205)" \
    "$HAND" -qF '/*) [ -x "$drb_bin" ] || return 2 ;;'
check_live "config.sh bin loop: only an absolute candidate feeds the probe (#1205)" \
    "$CONFIG_SH" -qF '/*) [ -x "$_cand" ] && {'

# --- 10. partial-export hardening (production finding: 1 of 12) --------------------
# Registry fixture preserving the SHAPES of a real-world production
# report (mixed case, digits, dashes, underscores, dotted domain names,
# all approots under one root) with fully synthetic names — no real
# client identifiers in the repo (maintainer directive 2026-10-04).
mkdir -p "$WORK/maxmustermann/.ddev"
cat >"$WORK/maxmustermann/.ddev/project_list.yaml" <<YML
shopone:
    approot: $ROOTS/home/maxmustermann/www/vhosts/shopone
client24-SW6:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client24-SW6
client03-shopware-sw6:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client03-shopware-sw6
client04-sap:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client04-sap
client05-multi-store:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client05-multi-store
client06-advent-calendar:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client06-advent-calendar
client07-test-260605:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client07-test-260605
client08-6-7-0-1:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client08_6_7_0_1
client09-hub:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client09-hub
client10-vinum:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client10-vinum
client11-xmas:
    approot: $ROOTS/home/maxmustermann/www/vhosts/client11-xmas
www.client12-example.test:
    approot: $ROOTS/home/maxmustermann/www/vhosts/www.client12-example.test
YML
assert_eq "real-world registry: all 12 projects parsed (case + dots)" "12" \
    "$(sh -c '. "$1" && ddev_migrate_registry "$2"' _ "$MIG" "$WORK/maxmustermann/.ddev" | grep -c .)"
assert_eq "real-world registry: nothing outside the root" "" \
    "$(sh -c '. "$1" && ddev_migrate_outside "$2" "$3"' _ "$MIG" "$WORK/maxmustermann/.ddev" "$ROOTS/home/maxmustermann/www/vhosts")"
assert_eq "narrow root: the other 11 are reported outside" "11" \
    "$(sh -c '. "$1" && ddev_migrate_outside "$2" "$3"' _ "$MIG" "$WORK/maxmustermann/.ddev" "$ROOTS/home/maxmustermann/www/vhosts/shopone" | grep -c .)"

# The gap detector needs the approots to EXIST (ddev_migrate_projects
# drops stale entries) — mirror the registry into the fixture tree.
mkdir -p "$WORK/maxmustermann2/.ddev"
sed "s|$ROOTS/home/maxmustermann/www/vhosts|$WORK/maxmustermann-vhosts|g" "$WORK/maxmustermann/.ddev/project_list.yaml" \
    >"$WORK/maxmustermann2/.ddev/project_list.yaml"
sh -c '. "$1" && ddev_migrate_registry "$2"' _ "$MIG" "$WORK/maxmustermann2/.ddev" |
    while IFS='|' read -r _gn _ga; do mkdir -p "$_ga"; done
mkdir -p "$WORK/gapbackups/ddev-migration-20260909-232704"
printf 'OK|shopone|%s/maxmustermann-vhosts/shopone|shopone.sql.gz\n' "$WORK" \
    >"$WORK/gapbackups/ddev-migration-20260909-232704/manifest.conf"
GAP=$(DDEV_MIG_BACKUP_ROOT="$WORK/gapbackups" DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" \
    sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2"' _ "$MIG" "$WORK/maxmustermann-vhosts")
assert_eq "gap: 1 dump recorded vs 12 registered -> have/now reported" \
    "1 12 $WORK/gapbackups/ddev-migration-20260909-232704" "$GAP"
for _gn in client24-SW6 client03-shopware-sw6 client04-sap client05-multi-store \
    client06-advent-calendar client07-test-260605 client08-6-7-0-1 client09-hub \
    client10-vinum client11-xmas www.client12-example.test; do
    printf 'OK|%s|%s/maxmustermann-vhosts/x|%s.sql.gz\n' "$_gn" "$WORK" "$_gn" \
        >>"$WORK/gapbackups/ddev-migration-20260909-232704/manifest.conf"
done
if DDEV_MIG_BACKUP_ROOT="$WORK/gapbackups" DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" \
    sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2" >/dev/null' _ "$MIG" "$WORK/maxmustermann-vhosts"; then
    fail "gap: complete manifest reports NO gap"
else
    pass "gap: complete manifest reports NO gap"
fi
# A FAIL entry counts as ATTEMPTED (production: a project whose database
# was never pulled must not nag the gap warning forever) — 11 OK + 1 FAIL
# = 12 attempted vs 12 registered: no gap (OK-only counting would warn).
sed -i '/^OK|client09-hub|/d' "$WORK/gapbackups/ddev-migration-20260909-232704/manifest.conf"
printf 'FAIL|client09-hub|%s/maxmustermann-vhosts/x|client09-hub.sql.gz\n' "$WORK" \
    >>"$WORK/gapbackups/ddev-migration-20260909-232704/manifest.conf"
if DDEV_MIG_BACKUP_ROOT="$WORK/gapbackups" DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" \
    sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2" >/dev/null' _ "$MIG" "$WORK/maxmustermann-vhosts"; then
    fail "gap: FAIL entries count as attempted (no gap)"
else
    pass "gap: FAIL entries count as attempted (no gap)"
fi

# --- 10b. gap/import never read the dump-dir manifest as root (0.0.45c S6) --------
# After finalize the dump dir belongs to the agent — root must never OPEN
# a path inside it: the old `[ -f ]` + grep followed a planted symlink
# (root read the TARGET) and silently passed on a FIFO (warning
# suppressed). Delivery into a root-owned temp via find -type f only:
# links and FIFOs are skipped, never opened; the COPY is parsed.
_GDIR="$WORK/gapbackups/ddev-migration-20260909-232704"
mv "$_GDIR/manifest.conf" "$_GDIR/manifest.conf.keep"
printf 'no manifest lines here\n' >"$WORK/gap-victim.conf"
ln -s "$WORK/gap-victim.conf" "$_GDIR/manifest.conf"
GAP2=$(DDEV_MIG_BACKUP_ROOT="$WORK/gapbackups" DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" \
    timeout 10 sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2"' _ "$MIG" "$WORK/maxmustermann-vhosts" 2>/dev/null || true)
if [ -z "$GAP2" ]; then
    pass "gap: a symlinked manifest is refused, never read through (S6)"
else
    fail "gap: a symlinked manifest is refused, never read through (S6, got: $GAP2)"
fi
check "gap: the symlink target was never parsed as manifest content (S6)" \
    sh -c "test \"\$(cat \"\$1\")\" = 'no manifest lines here'" _ "$WORK/gap-victim.conf"
rm -f "${_GDIR:?}/manifest.conf"
mkfifo "$_GDIR/manifest.conf"
GAP3=$(DDEV_MIG_BACKUP_ROOT="$WORK/gapbackups" DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" \
    timeout 10 sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2"' _ "$MIG" "$WORK/maxmustermann-vhosts" 2>/dev/null || true)
if [ -z "$GAP3" ]; then
    pass "gap: a FIFO manifest is skipped without hanging (S6, fail-safe no-gap)"
else
    fail "gap: a FIFO manifest is skipped without hanging (S6, got: $GAP3)"
fi
rm -f "${_GDIR:?}/manifest.conf"
mv "$_GDIR/manifest.conf.keep" "$_GDIR/manifest.conf"
check "gap: manifest delivery is find -type f into a root-owned temp (S6)" \
    sh -c 'grep -qF "dmg_found=\$(find \"\$dmg_dir\" -maxdepth 1 -type f -name manifest.conf" "$1" && ! grep -q "dmg_dir/manifest.conf" "$1"' _ "$MIG"
check "import: the read loop parses the staged copy, never the dump-dir manifest (S6)" \
    sh -c 'grep -qF "done <\"\$dm_manifest\"" "$1" && ! grep -qF "done <\"\$dm_dir/manifest.conf\"" "$1"' _ "$MIG"
if live_src "$MIG" | grep -qF "dm_found=\$(find \"\$dm_dir\" -maxdepth 1 -type f -name manifest.conf" &&
    live_src "$MIG" | grep -qF "timeout 5 cat \"\$dm_found\" >\"\$dm_manifest\""; then
    pass "import: manifest delivery is find -type f with a bounded cat (S6)"
else
    fail "import: manifest delivery is find -type f with a bounded cat (S6)"
fi

# --- #322: find's stderr is kept — an unreadable dump dir never folds into
# "no manifest". Gap: skip-with-note (no gap claimed, the unreadable dir
# names itself on stderr — the caller-suppressed S6 pins above discard
# stderr, this one captures it). Import: refused by name. Root-hermetic:
# relies on the non-root suite user (same as the W5/W5i pins).
if [ "$(id -u)" != 0 ]; then
    _g322="$(work_new)"
    mkdir -p "$_g322/backups/ddev-migration-20260101-000000"
    printf 'OK|alpha|/roots/alpha|alpha.sql.gz\n' >"$_g322/backups/ddev-migration-20260101-000000/manifest.conf"
    chmod 000 "$_g322/backups/ddev-migration-20260101-000000"
    _g322_out=$(DDEV_MIG_BACKUP_ROOT="$_g322/backups" DDEV_MIG_DEV_HOME="$_g322/devhome" \
        timeout 10 sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2"' \
        _ "$MIG" "$_g322/roots" 2>&1) || true
    if printf '%s\n' "$_g322_out" | grep -qF 'cannot inspect' &&
        printf '%s\n' "$_g322_out" | grep -qF 'partial-export check skipped'; then
        pass "gap: unreadable dump dir notes itself instead of silent no-manifest (#322)"
    else
        fail "gap: unreadable dump dir must skip-with-note, not claim no-manifest (got: $_g322_out) (#322)"
    fi
    # UI_SILENT gate (review a B2): `opk status --short` must keep its
    # one-verdict-line contract — the note mutes under UI_SILENT=1 the
    # way the ui.sh printers do.
    _g322s_out=$(DDEV_MIG_BACKUP_ROOT="$_g322/backups" DDEV_MIG_DEV_HOME="$_g322/devhome" \
        UI_SILENT=1 timeout 10 sh -c '. "$1" && ddev_migrate_gap maxmustermann "$2"' \
        _ "$MIG" "$_g322/roots" 2>&1) || true
    if ! printf '%s\n' "$_g322s_out" | grep -qF 'partial-export check skipped'; then
        pass "gap: the skip-note is UI_SILENT-gated (status --short stays one line) (review a B2)"
    else
        fail "gap: the skip-note must mute under UI_SILENT=1 (review a B2, got: $_g322s_out)"
    fi
    chmod 755 "$_g322/backups/ddev-migration-20260101-000000"
    mkdir -p "$_g322/bin"
    printf '#!/bin/sh\necho 0\n' >"$_g322/bin/id"
    chmod +x "$_g322/bin/id"
    chmod 000 "$_g322/backups/ddev-migration-20260101-000000"
    _i322_out=$(PATH="$_g322/bin:$PATH" timeout 10 sh -c \
        '. "$1" && ddev_migrate_import "$2"' _ "$MIG" \
        "$_g322/backups/ddev-migration-20260101-000000" 2>&1) || true
    chmod 755 "$_g322/backups/ddev-migration-20260101-000000"
    if printf '%s\n' "$_i322_out" | grep -qF 'dump directory unreadable' &&
        printf '%s\n' "$_i322_out" | grep -qF 'refusing to import'; then
        pass "import: unreadable dump dir is refused by name, never 'no manifest' (#322)"
    else
        fail "import: unreadable dump dir must be refused distinctly (got: $_i322_out) (#322)"
    fi
else
    echo "  SKIP  #322 unreadable-dir pins need a non-root suite user (#322)"
fi

# registry subcommand (read-only, no root gate): export/outside view
OUT=$(DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" sh "$BIN_MIG" registry maxmustermann "$WORK/maxmustermann-vhosts")
assert_eq "registry cmd: all 12 under the root classified export" "12" \
    "$(printf '%s\n' "$OUT" | grep -c '^  export:')"
assert_eq "registry cmd: none outside" "0" \
    "$(printf '%s\n' "$OUT" | grep -c '^  outside:')"
OUT=$(DDEV_MIG_DEV_HOME="$WORK/maxmustermann2" sh "$BIN_MIG" registry maxmustermann "$WORK/maxmustermann-vhosts/shopone" 2>/dev/null || true)
assert_eq "registry cmd: narrow root -> 1 export, 11 outside" "1 11" \
    "$(printf '%s\n' "$OUT" | grep -c '^  export:') $(printf '%s\n' "$OUT" | grep -c '^  outside:')"

# wiring: the outside warning + the install/status gap detectors exist
check_live "export warns about registry projects outside the roots" "$MIG" -q 'OUTSIDE the given roots'
check_live "export warns about registry projects with a missing approot (#824 D9)" \
    "$MIG" -qF 'have a MISSING approot'
_mig_gap_n="$(live_src "$INSTALL_CORE" | grep -c '_ddev_mig_gap_warn' || true)"
if live_src "$INSTALL_CORE" | grep -q '_ddev_mig_gap_warn' && [ "$_mig_gap_n" -ge 3 ]; then
    pass "install.sh warns on skip branches when the registry outgrew the manifest (warn sites: $_mig_gap_n, need >=3)"
else
    fail "install.sh warns on skip branches when the registry outgrew the manifest (warn sites: $_mig_gap_n, need >=3)"
fi
if live_src "$STATUS_CORE" | grep -q 'INCOMPLETE — registry lists' &&
    live_src "$STATUS_CORE" | grep -q 'ddev-migrate registry'; then
    pass "status.sh reports INCOMPLETE dumps vs the dev registry"
else
    fail "status.sh reports INCOMPLETE dumps vs the dev registry"
fi
check_live "bin dispatcher has the registry subcommand" "$BIN_MIG" -q 'registry)'

# --- 6c. spaced-home quoting (0.0.43a F6) --------------------------------------------
# A developer home with whitespace must not split the per-user ddev
# candidates (the bare directory prefix used to pass [ -x ] and was
# emitted AS the binary) and env assignments must stay single arguments.
# Hermetic: getent + sudo are PATH shims; a non-executable `ddev` shadows
# nothing (command -v only reports executables); the bin-resolution case
# is skipped on hosts with a system ddev (its absolute-path candidates
# would win by design).
mkdir -p "$WORK/spaced home/.local/bin" "$WORK/spaced"
printf '#!/bin/sh\necho real-ddev\n' >"$WORK/spaced home/.local/bin/ddev"
chmod +x "$WORK/spaced home/.local/bin/ddev"
printf '#!/bin/sh\n' >"$WORK/spaced/ddev"
# non-executable `ddev` on PATH: command -v must not find it
# The fallback exec is WRITE-TIME GUARDED (#970 T2, the #955 shrink
# discipline): unguarded, the write-time expansion degenerates on a
# getent-less host to `exec "$@"` — it EXECS THE SHIM'S FIRST ARGUMENT
# (the round-3 probe: rc 127 "not found", or an unintended host
# command). The guarded capture bakes the ABSOLUTE real path (a PATH
# re-consult inside the shim would resolve the shim itself — the
# self-exec loop) and appends the line only when getent exists at all;
# without it the shim falls through, the tolerated shrink the
# check-host getent row documents.
_getent_real="$(command -v getent 2>/dev/null || true)"
_write_getent_shim() {
    {
        cat <<EOF
#!/bin/sh
[ "\$1" = passwd ] && [ "\$2" = spaced ] && {
    # OPK_GETENT_MODE=empty (R-a2): answers with NO passwd line, so the
    # runner's home resolution is empty — the fail-closed leg's driver.
    [ "\$OPK_GETENT_MODE" = empty ] && exit 0
    printf '%s\n' "spaced:x:\$(id -u):\$(id -g)::$WORK/spaced home:/bin/sh"
    exit 0
}
EOF
        if [ -n "$_getent_real" ]; then
            printf 'exec "%s" "$@"\n' "$_getent_real"
        fi
    } >"${1:-$WORK/getent}"
    chmod +x "${1:-$WORK/getent}"
}
_write_getent_shim
# (#970 T2) the guard, executed hermetically: an EMPTY capture (the
# getent-less host — absence is check_opt-tolerated) writes NO exec
# line, so an unanswered query falls through — rc 1, clean channels.
# The degenerate shapes the guard prevents instead exec or die: the
# first-argument exec (rc 127 + stderr) and the quoted-empty exec
# (rc 126 + stderr) — either shape reds this pin.
_getent_real=""
_write_getent_shim "$WORK/getent-less970"
_ng_rc=0
_ng_out="$(PATH="$WORK:$PATH" sh "$WORK/getent-less970" hosts probe-970 2>&1)" || _ng_rc=$?
if [ "$_ng_rc" = 1 ] && [ -z "$_ng_out" ]; then
    pass "getent shim: getent-less generation writes no fallback exec — unanswered query falls through clean (#970 T2)"
else
    fail "getent shim: guarded fallback regressed — degenerate exec line? (rc=$_ng_rc out=$_ng_out) (#970 T2)"
fi
rm -f "${WORK:?}/getent-less970"
if [ -x /usr/local/bin/ddev ] || [ -x /usr/bin/ddev ]; then
    echo "  SKIP  spaced-home bin resolution (host has a system ddev — absolute-path candidates would win)"
else
    cat >"$WORK/binres.sh" <<'WRAP'
#!/bin/sh
. "$1"
_ddev_migrate_bin spaced
WRAP
    _bin_out="$(PATH="$WORK:$PATH" sh "$WORK/binres.sh" "$MIG" 2>/dev/null || true)"
    assert_eq "spaced home: the real binary resolves (not the directory prefix)" \
        "$WORK/spaced home/.local/bin/ddev" "$_bin_out"
    check_fail "spaced home: the searchable dir is never emitted as the binary" \
        sh -c "[ \"\$_bin_out\" = \"\$1\" ]" _ "$WORK/spaced"
fi

# run-as: each env assignment is ONE argument — a sudo shim prints argv
# one word per line, so a split HOME would show as separate lines.
cat >"$WORK/sudo" <<'EOF'
#!/bin/sh
for _a in "$@"; do printf '%s\n' "$_a"; done
EOF
chmod +x "$WORK/sudo"
cat >"$WORK/runas.sh" <<'WRAP'
#!/bin/sh
. "$1"
_ddev_migrate_run_as spaced /bin/true
WRAP
_runas_out="$(PATH="$WORK:$PATH" sh "$WORK/runas.sh" "$MIG" 2>/dev/null || true)"
check "run-as passes a spaced HOME as one single argument" \
    sh -c "printf '%s\n' \"\$2\" | grep -qxF \"HOME=\$1\"" _ "$WORK/spaced home" "$_runas_out"
# The caller's COMMAND must survive the env rebuild (e2e regression: a
# draft dropped "$@" from the set -- and every call degenerated into a
# command-less `env` print with rc 0 — start "succeeded", no dump).
check "run-as still executes the caller's command after the env words" \
    sh -c "printf '%s\n' \"\$1\" | grep -qxF '/bin/true'" _ "$_runas_out"
check "run-as never runs a command-less env" \
    sh -c "[ \"\$(printf '%s\n' \"\$1\" | tail -n +5)\" != \"\" ]" _ "$_runas_out"

# (#824 D6) the runner's guard legs, executed: an id shim names "spaced"
# a controlled uid — 42424242 has no /run/user dir on any host, so the
# HOME-only fallback must fire (no XDG word in the argv shim); where the
# CURRENT user's runtime dir exists, the same call must carry it (the
# positive leg skips on hosts without the dir — the #322 skip shape).
# The shim rides the fixture getent+sudo shims above (the spaced home).
cat >"$WORK/id" <<EOF
#!/bin/sh
[ "\$1" = -u ] && [ "\$2" = spaced ] && { printf '%s\n' "\${OPK_FAKE_UID:-42424242}"; exit 0; }
exec $(command -v id) "\$@"
EOF
chmod +x "$WORK/id"
_guard_out="$(OPK_FAKE_UID=42424242 PATH="$WORK:$PATH" sh "$WORK/runas.sh" "$MIG" 2>/dev/null || true)"
check "guard: no runtime dir — HOME rides as one word (fallback arm)" \
    sh -c "printf '%s\n' \"\$2\" | grep -qxF \"HOME=\$1\"" _ "$WORK/spaced home" "$_guard_out"
check_fail "guard: no runtime dir — XDG stays out of argv (fallback arm)" \
    sh -c "printf '%s\n' \"\$1\" | grep -q 'XDG_RUNTIME_DIR'" _ "$_guard_out"
if [ -d "/run/user/$(id -u)" ]; then
    _guard_xdg="$(OPK_FAKE_UID="$(id -u)" PATH="$WORK:$PATH" sh "$WORK/runas.sh" "$MIG" 2>/dev/null || true)"
    check "guard: existing runtime dir — XDG rides (guarded arm)" \
        sh -c "printf '%s\n' \"\$1\" | grep -qxF \"XDG_RUNTIME_DIR=/run/user/\$(id -u)\"" _ "$_guard_xdg"
else
    echo "  SKIP  guard positive leg needs /run/user/<uid> (no lingering session here)"
fi
# (R-a2) the fail-closed leg, executed: a getent-empty home (no passwd
# line for the user) makes the runner return 1 — the import hops count
# the project FAILED instead of guessing /home/<user> (the inline-prefix
# fallback the D6 routing deliberately dropped; pinning the wave's own
# delta per the round-a disposition).
_ercrem=0
_empty_out="$(OPK_GETENT_MODE=empty OPK_FAKE_UID=42424242 PATH="$WORK:$PATH" sh "$WORK/runas.sh" "$MIG" 2>/dev/null)" || _ercrem=$?
if [ "${_ercrem:-0}" -eq 1 ] && [ -z "$_empty_out" ]; then
    pass "runner fails closed on a getent-empty home (R-a2)"
else
    fail "runner must return 1 (not guess /home/<user>) on an empty getent home (rc=${_ercrem:-0}, out=$_empty_out)"
fi

# --- 0.0.45d W5: import's failure paths report their real cause --------------------
# The old conflation printed "no dump directory with a manifest found"
# for every failure: a cat timeout / unreadable manifest masqueraded as
# the genuine no-manifest case, a mktemp failure returned 1 SILENTLY.
# Distinct messages now. The root guard is bypassed with an id shim —
# every path under test exits before the first sudo call. The
# unreadable-manifest leg additionally carries a uid gate (#859): the
# id shim bypasses only the product's root guard, the DAC unreadability
# itself needs a non-root suite runner.
_w5dir="$(work_new)"
mkdir -p "$_w5dir/bin" "$_w5dir/bin-mk" "$_w5dir/dump"
printf '#!/bin/sh\necho 0\n' >"$_w5dir/bin/id"
cp "$_w5dir/bin/id" "$_w5dir/bin-mk/id"
printf '#!/bin/sh\nexit 1\n' >"$_w5dir/bin-mk/mktemp"
chmod +x "$_w5dir/bin/id" "$_w5dir/bin-mk/id" "$_w5dir/bin-mk/mktemp"
_w5_import() {
    PATH="$_w5dir/$1:$PATH" sh -c '. "$1" && ddev_migrate_import "$2"' \
        _ "$MIG" "$_w5dir/dump" 2>&1 || true

}
if [ "$(id -u)" != 0 ]; then
    printf 'OK|alpha|/roots/alpha|alpha.sql.gz\n' >"$_w5dir/dump/manifest.conf"
    chmod 000 "$_w5dir/dump/manifest.conf"
    _w5_out="$(_w5_import bin)"
    case "$_w5_out" in
        *"manifest found but unreadable"*)
            pass "import: unreadable manifest reports its cause, not 'no manifest' (W5)"
            ;;
        *"no dump directory"*)
            fail "import: unreadable manifest must not claim 'no dump directory' (W5)"
            ;;
        *)
            fail "import: unreadable manifest must report the unreadable cause (W5, got: $_w5_out)"
            ;;
    esac
else
    echo "  SKIP  W5 unreadable-manifest pin needs a non-root suite user (root reads through 000) (#859)"
fi
rm -f "${_w5dir:?}/dump/manifest.conf"
_w5_out="$(_w5_import bin)"
case "$_w5_out" in
    *"no dump directory with a manifest found"*)
        pass "import: the genuine no-manifest case keeps its message (W5)"
        ;;
    *)
        fail "import: the genuine no-manifest case must keep its message (W5, got: $_w5_out)"
        ;;
esac
_w5_out="$(_w5_import bin-mk)"
case "$_w5_out" in
    *"cannot create a staging temp"*)
        pass "import: mktemp failure reports instead of exiting silently (W5)"
        ;;
    *)
        fail "import: mktemp failure must report its cause (W5, got: $_w5_out)"
        ;;
esac
rm -rf "${_w5dir:?}"

# --- #264's import twin: a symlinked dump operand is refused, never read through ------
# The finalized dump dir is agent-owned — a dump swapped for a symlink
# in the export->import gap must fail BEFORE the first sudo hop
# (import-db would pour an agent-chosen file's content into a project
# database). id shim + _ddev_migrate_bin override keep the drive
# hermetic (the run-export.sh override pattern); the gate fires before
# any ddev call, so no ddev is needed on the host.
_w5i="$(work_new)"
mkdir -p "$_w5i/bin" "$_w5i/dump"
printf '#!/bin/sh\necho 0\n' >"$_w5i/bin/id"
chmod +x "$_w5i/bin/id"
printf 'OK|alpha|/roots/alpha|alpha.sql.gz\n' >"$_w5i/dump/manifest.conf"
printf 'VICTIM-IMPORT-CONTENT\n' >"$_w5i/victim.conf"
ln -s "$_w5i/victim.conf" "$_w5i/dump/alpha.sql.gz"
_w5i_out=$(PATH="$_w5i/bin:$PATH" sh -c \
    '. "$1" && _ddev_migrate_bin() { echo /usr/bin/true; } && ddev_migrate_import "$2"' \
    _ "$MIG" "$_w5i/dump" 2>&1) || true
case "$_w5i_out" in
    *"REFUSED — dump operand is a symlink"*)
        pass "import: a symlinked dump operand is refused loudly (#264)"
        ;;
    *)
        fail "import: a symlinked dump operand must be refused (got: $_w5i_out) (#264)"
        ;;
esac
case "$_w5i_out" in
    *"failed: alpha"*)
        pass "import: the refused project lands in the failed list, rc degrades (#264)"
        ;;
    *)
        fail "import: the refused project must land in the failed list (got: $_w5i_out) (#264)"
        ;;
esac
# Seam-sanity leg, NOT gate evidence (#420 a A10): the drive's ddev is
# /usr/bin/true — nothing ever opens the link's target, with or without
# the gate. The drive's discriminators are the REFUSED and failed-list
# legs above.
check "import: stub sanity — the victim's content is untouched (#264)" \
    sh -c "test \"\$(cat \"\$1\")\" = VICTIM-IMPORT-CONTENT" _ "$_w5i/victim.conf"
rm -rf "${_w5i:?}"

# --- pr-01066 a A6 / issue #1067: the dump-DIR operand renders scrubbed ------
# The import argv (the dump dir) used to render raw in the refusal,
# missing and summary rows while the manifest FILE name rode its armed
# twin — the ESC byte reached the terminal from the dir leg. Three
# drives, one per failure shape: the unreadable dir (find's own error
# quotes the operand, but its quotearg already escapes non-printables —
# the raw byte never rides the diagnostic, so the needle guards the dir
# twin), the unreadable manifest, and the tamper/missing/summary loop
# (the #264 drive shape + a second manifest entry).
_w1067_show() { # the shipped scrub idiom, for computing expected forms
    printf '%s' "$1" | LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/[\\][\\]*/?/g'
}

# leg 1: the dir is unreadable — find's stderr fires the refusal row.
_w1067a="$(work_new)"
mkdir -p "$_w1067a/bin" "$_w1067a/dump$(printf '\033')x"
printf '#!/bin/sh\necho 0\n' >"$_w1067a/bin/id"
chmod +x "$_w1067a/bin/id"
chmod 000 "$_w1067a/dump$(printf '\033')x"
_w1067a_out=$(PATH="$_w1067a/bin:$PATH" sh -c \
    '. "$1" && ddev_migrate_import "$2"' _ "$MIG" "$_w1067a/dump$(printf '\033')x" 2>&1) || true
chmod 755 "$_w1067a/dump$(printf '\033')x"
if printf '%s' "$_w1067a_out" |
    grep -qF "refusing to import from $(_w1067_show "$_w1067a/dump$(printf '\033')x") (" &&
    ! printf '%s' "$_w1067a_out" | grep -qF "$(printf '\033')"; then
    pass "import: the unreadable-dir refusal renders the dir scrubbed (pr-01066 a A6)"
else
    # Diagnostic embeds a STRIPPED copy (#1069 a T1): a red pin must not
    # re-spray the raw ESC byte its own assertion exists to catch.
    fail "import: unreadable-dir refusal must render scrubbed (out=$(printf '%s' "$_w1067a_out" | tr -d '\000-\037\177')) (pr-01066 a A6)"
fi

# leg 2: the manifest is unreadable — the timeout/permissions refusal row.
_w1067b="$(work_new)"
mkdir -p "$_w1067b/bin" "$_w1067b/dump$(printf '\033')x"
printf '#!/bin/sh\necho 0\n' >"$_w1067b/bin/id"
chmod +x "$_w1067b/bin/id"
printf 'OK|alpha|/roots/alpha|alpha.sql.gz\n' >"$_w1067b/dump$(printf '\033')x/manifest.conf"
chmod 000 "$_w1067b/dump$(printf '\033')x/manifest.conf"
_w1067b_out=$(PATH="$_w1067b/bin:$PATH" sh -c \
    '. "$1" && ddev_migrate_import "$2"' _ "$MIG" "$_w1067b/dump$(printf '\033')x" 2>&1) || true
chmod 644 "$_w1067b/dump$(printf '\033')x/manifest.conf"
if printf '%s' "$_w1067b_out" |
    grep -qF "refusing to import from $(_w1067_show "$_w1067b/dump$(printf '\033')x")" &&
    ! printf '%s' "$_w1067b_out" | grep -qF "$(printf '\033')"; then
    pass "import: the unreadable-manifest refusal renders the dir scrubbed (pr-01066 a A6)"
else
    fail "import: unreadable-manifest refusal must render scrubbed (out=$(printf '%s' "$_w1067b_out" | tr -d '\000-\037\177')) (pr-01066 a A6)"
fi

# leg 3: the tamper/missing/summary loop — symlink + missing entries,
# every row the loop and its summary render carries the dir twin.
_w1067c="$(work_new)"
mkdir -p "$_w1067c/bin" "$_w1067c/dump$(printf '\033')x"
printf '#!/bin/sh\necho 0\n' >"$_w1067c/bin/id"
chmod +x "$_w1067c/bin/id"
printf 'OK|alpha|/roots/alpha|alpha.sql.gz\nOK|beta|/roots/beta|beta.sql.gz\n' \
    >"$_w1067c/dump$(printf '\033')x/manifest.conf"
printf 'VICTIM-IMPORT-CONTENT\n' >"$_w1067c/victim.conf"
ln -s "$_w1067c/victim.conf" "$_w1067c/dump$(printf '\033')x/alpha.sql.gz"
_w1067c_out=$(PATH="$_w1067c/bin:$PATH" sh -c \
    '. "$1" && _ddev_migrate_bin() { echo /usr/bin/true; } && ddev_migrate_import "$2"' \
    _ "$MIG" "$_w1067c/dump$(printf '\033')x" 2>&1) || true
_w1067c_show="$(_w1067_show "$_w1067c/dump$(printf '\033')x")"
if printf '%s' "$_w1067c_out" |
    grep -qF "dump operand is a symlink ($_w1067c_show/alpha.sql.gz)" &&
    printf '%s' "$_w1067c_out" | grep -qF "dump missing ($_w1067c_show/beta.sql.gz)" &&
    printf '%s' "$_w1067c_out" | grep -qF "imported 0 database(s) from $_w1067c_show" &&
    printf '%s' "$_w1067c_out" | grep -qF "dumps stay in $_w1067c_show" &&
    ! printf '%s' "$_w1067c_out" | grep -qF "$(printf '\033')"; then
    pass "import: tamper/missing/summary rows render the dir scrubbed (pr-01066 a A6)"
else
    fail "import: loop + summary rows must render the dir scrubbed (out=$(printf '%s' "$_w1067c_out" | tr -d '\000-\037\177')) (pr-01066 a A6)"
fi

# --- 4c3. the operand NAME: a manifest dm_f escaping the dump dir is
# REFUSED before any ddev hop (#568 a D5) ---------------------------------
# The victim is a REGULAR file OUTSIDE the dump dir, reached via ../
# from the manifest operand — the #264 [ -L ] gate above never sees it
# (no symlink involved); without the name gate the drive would proceed
# to "importing" (the stub ddev stands in for the sudo hop). The
# victim is REACHABLE on purpose: pre-gate flow passes both [ -L ] and
# [ -f ], so the red comes from the gate's own assertion, not from
# environment luck. id shim + bin override keep the drive hermetic
# (the #264 drive pattern).
_w5j="$(work_new)"
mkdir -p "$_w5j/bin" "$_w5j/dump"
printf '#!/bin/sh\necho 0\n' >"$_w5j/bin/id"
chmod +x "$_w5j/bin/id"
printf 'OK|alpha|/roots/alpha|../victim.sql.gz\n' >"$_w5j/dump/manifest.conf"
printf 'ESCAPED-OPERAND-CONTENT\n' >"$_w5j/victim.sql.gz"
_w5j_out=$(PATH="$_w5j/bin:$PATH" sh -c \
    '. "$1" && _ddev_migrate_bin() { echo /usr/bin/true; } && ddev_migrate_import "$2"' \
    _ "$MIG" "$_w5j/dump" 2>&1) || true
case "$_w5j_out" in
    *"REFUSED — dump operand escapes the dump dir (../victim.sql.gz)"*)
        pass "import: a slash/.. manifest operand is refused loudly (#568 a D5)"
        ;;
    *)
        fail "import: a slash/.. manifest operand must be refused (got: $_w5j_out) (#568 a D5)"
        ;;
esac
case "$_w5j_out" in
    *"failed: alpha"*)
        pass "import: the escaped-operand project lands in the failed list (#568 a D5)"
        ;;
    *)
        fail "import: the escaped-operand project must land in the failed list (got: $_w5j_out) (#568 a D5)"
        ;;
esac
# Y3 functional leg: the drive reaches the closing cleanup hint — it
# must carry the <ddev-bin> placeholder, never the RESOLVED dm_bin
# (the drive resolved /usr/bin/true; the old code printed it).
check "import: closing cleanup hint carries the <ddev-bin> placeholder (#568 b Y3, functional)" \
    sh -c "printf '%s\n' \"\$1\" | grep -qF 'sudo -u <dev-user> <ddev-bin> delete --omit-snapshot <project>'" _ "$_w5j_out"
if printf '%s\n' "$_w5j_out" | grep -q 'sudo -u <dev-user> /'; then
    fail "import: closing cleanup hint must not interpolate a resolved binary path (#568 b Y3)"
else
    pass "import: closing cleanup hint has no resolved binary path (#568 b Y3)"
fi
rm -rf "${_w5j:?}"

# --- 4c4. the project NAME: a dash-shaped manifest name is REFUSED before
# any ddev hop (#635) — argv option injection --------------------------------
# $dm_n rides `start`/`import-db` argv by bare name; `start` really
# carries `--all` (measured against ddev's source at 319fa3d3d — the
# fact table lives in internal/records/ddev-cli-contract.md), so a
# forged OK line with a dash name would start every opencode-side
# project. The sudo shim records every hop's argv and fails — the
# discriminator is WHAT reached the hop, not its rc: the log file
# exists from the start, so an empty log is "no hop", never a
# missing-file accident. The dump operand is REACHABLE and regular on
# purpose: without the gate the pre-hop flow passes every operand
# check (the #420 a A10 reachability rule), so the red comes from the
# gate's own assertion.
_w5k="$(work_new)"
mkdir -p "$_w5k/bin" "$_w5k/dump"
printf '#!/bin/sh\necho 0\n' >"$_w5k/bin/id"
chmod +x "$_w5k/bin/id"
printf '#!/bin/sh\necho "sudo:$*" >> "%s/sudo.log"\nexit 1\n' "$_w5k" >"$_w5k/bin/sudo"
chmod +x "$_w5k/bin/sudo"
: >"$_w5k/sudo.log"
printf 'OK|--all|/roots/alpha|alpha.sql.gz\n' >"$_w5k/dump/manifest.conf"
printf 'DASH-DUMP\n' >"$_w5k/dump/alpha.sql.gz"
_w5k_out=$(PATH="$_w5k/bin:$PATH" sh -c \
    '. "$1" && _ddev_migrate_bin() { echo /usr/bin/true; } && ddev_migrate_import "$2"' \
    _ "$MIG" "$_w5k/dump" 2>&1) || true
case "$_w5k_out" in
    *"REFUSED — option-shaped project name"*)
        pass "import: a dash-shaped manifest name is refused loudly (#635)"
        ;;
    *)
        fail "import: a dash-shaped manifest name must be refused (got: $_w5k_out) (#635)"
        ;;
esac
case "$_w5k_out" in
    *"failed: --all"*)
        pass "import: the refused dash name lands in the failed list, rc degrades (#635)"
        ;;
    *)
        fail "import: the refused dash name must land in the failed list (got: $_w5k_out) (#635)"
        ;;
esac
check_absent "import: the dash name never reaches a ddev hop as a flag" \
    "$_w5k/sudo.log" -q 'start --all'
check_absent "import: no import-db hop for the dash name either" \
    "$_w5k/sudo.log" -q 'import-db --all'
case "$_w5k_out" in
    *"importing --all"*)
        fail "import: the pre-hop echo must not run for the dash name (#635)"
        ;;
    *)
        pass "import: no importing echo for the dash name (#635)"
        ;;
esac
rm -rf "${_w5k:?}"

# b S1 (#642): an ESC-carrying NON-dash name passes the import name
# gate, imports, and reaches _dmi_drop_publish — the warn arms must
# print the SCRUBBED name (the round-a sweep missed the two
# continuation-wrapped sites here; this pin closes that gap). The
# dir-guard arm is driven deterministically (a directory planted at
# the manifest path — no privilege dependence, unlike the read-only
# 555 legs).
_w5s1="$(work_new)"
mkdir -p "$_w5s1/dumps/manifest.conf" "$_w5s1/tmp"
printf 'OK|%s|127.0.0.1|a.sql.gz\n' "evil$(printf '\033')[2Kcancel" >"$_w5s1/dumps/manifest.staged"
printf 'A\n' >"$_w5s1/dumps/a.sql.gz"
{
    printf '%s\n' \
        'dm_dir=$1' 'dm_bin=ddev' 'dm_oc=x' '' \
        'dm_extra=' 'dm_ok=0' 'dm_failed=""' \
        '_ddev_migrate_run_as() { return 0; }' \
        'dm_manifest=$1/manifest.staged' \
        'dm_resid=$(mktemp)'
    printf 'cat "$dm_manifest" >"$dm_resid"\n'
    sed -n '/^_ddev_migrate_show()/,/^}/p' "$MIG"
    sed -n '/^    _dmi_drop_publish()/,/^    }/p' "$MIG"
    sed -n "/while IFS='|' read -r dm_st dm_n dm_ar dm_f; do/,/done <\"\$dm_manifest\"/p" "$MIG"
    printf 'rm -f "$dm_resid"\n'
} >"$_w5s1/run.sh"
_w5s1_out="$(TMPDIR="$_w5s1/tmp" sh "$_w5s1/run.sh" "$_w5s1/dumps" 2>&1)" || true
case "$_w5s1_out" in
    *"$(printf '\033')"*)
        fail "drop-publish warn carries a raw escape byte (#642 b S1)"
        ;;
    *) pass "drop-publish warn output carries no raw escape byte (#642 b S1)" ;;
esac
if printf '%s' "$_w5s1_out" | grep -qF 'after dropping evil?[2Kcancel'; then
    pass "dir-guard warn shows the SCRUBBED name (#642 b S1)"
else
    fail "dir-guard warn must show the scrubbed name (#642 b S1)"
fi
rm -rf "${_w5s1:?}"

# static (#824 D6): both import hops route through the GUARDED runner —
# the runner owns the getent home (0.0.43a F12) and the conditional
# /run/user/<uid> check; the loop itself carries no env prefix anymore
# (the old unguarded inline XDG shape is pinned absent), and the
# conditional backend vars still ride as single quoted arguments
# (0.0.43a F6).
check_live "import hops route through the guarded run-as runner (#824 D6)" \
    "$MIG" -qF '_ddev_migrate_run_as "$dm_oc"'
check_absent "import carries no inline unguarded XDG prefix (#824 D6)" \
    "$MIG" -qF 'XDG_RUNTIME_DIR=/run/user/$dm_oc_i'
check_live "run-as guard sets XDG only on an existing runtime dir" \
    "$MIG" -qF '[ -d "/run/user/$dm_i" ]'
check_live "run-as resolves the agent HOME via getent (not /home/<user>)" \
    "$MIG" -qF 'dm_h=$(getent passwd'
check_fail "import no longer word-splits an env string" \
    sh -c "grep -q 'env \$dm_env' \"\$1\"" _ "$MIG"

# --- bin/ddev-migrate list: rc 0 means "listed fine" (#211 a F3) ------------------
# The list arm's bare `[ "$dm_found" = 0 ] && echo` tail made the arm
# exit 1 whenever dump directories EXISTED — success read as failure.
# Drive the real binary against a scratch backup root both ways.
F3ROOT=$(work_new)
mkdir -p "$F3ROOT/ddev-migration-20261020-1200"
printf 'db.sql\n' >"$F3ROOT/ddev-migration-20261020-1200/db.sql"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if [ "${F3RC:-0}" -eq 0 ] && printf '%s' "$F3OUT" | grep -q 'ddev-migration-20261020-1200'; then
    pass "list exits 0 with dump directories present (#211 a F3)"
else
    fail "list exits 0 with dump directories present (#211 a F3, rc ${F3RC:-0})"
fi
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT/empty" "$BIN_MIG" list 2>&1)" || F3RC=$?
if [ "$F3RC" -eq 0 ] && printf '%s' "$F3OUT" | grep -q 'no dump directories'; then
    pass "list exits 0 and reports none when empty (#211 a F3)"
else
    fail "list exits 0 and reports none when empty (#211 a F3, rc $F3RC)"
fi
# #646 (PR #642 round c S2): listed entry names come from the
# agent-owned dump dir (finalize hands it to the opencode user) — a
# hostile rename can put terminal-escape bytes into a name, and the
# raw ls output would let them forge/clear transcript lines. The
# listing must carry the scrubbed form (run-collapsing, like
# sh/ddev-migrate.sh's _ddev_migrate_show) and no raw escape byte.
printf 'x' >"$F3ROOT/ddev-migration-20261020-1200/evil$(printf '\033')[2Kclean.sql"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
case "$F3OUT" in
    *"$(printf '\033')"*)
        fail "raw escape byte reached the list output (#646)"
        ;;
    *) pass "list output carries no raw escape byte (#646)" ;;
esac
if printf '%s' "$F3OUT" | grep -qF 'evil?[2Kclean.sql'; then
    pass "list shows the SCRUBBED entry name (#646)"
else
    fail "list must show the scrubbed entry name (#646)"
fi
# Strip-coverage wave (issue #1055): the HEADER operand (the matched
# dump-dir path) passes the same scrub — a hostile-named dump dir (raw
# ESC byte AND a backslash-n two-byte sequence in the name) renders
# COLLAPSED and no raw escape byte reaches the output. Exposure: the
# env-overridable DDEV_MIG_BACKUP_ROOT (#1053 b C2 — the dir name
# itself is dev/root-assigned post-finalize, the env leg is the live
# surface).
mkdir -p "$F3ROOT/ddev-migration-ho$(printf '\033')[2Kb\\nd"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
case "$F3OUT" in
    *"$(printf '\033')"*)
        fail "raw escape byte reached the list header (issue #1055)"
        ;;
    *) pass "list header carries no raw escape byte (issue #1055)" ;;
esac
if printf '%s' "$F3OUT" | grep -qF 'ddev-migration-ho?[2Kb?nd:'; then
    pass "list header shows the SCRUBBED dump-dir path (issue #1055)"
else
    fail "list header must show the scrubbed dump-dir path (issue #1055, out=$F3OUT)"
fi

# #943 (PR #940 rounds a/b, the #925 r1 A1 class): an embedded LF in an
# entry name — in the old `ls -1` pipe the name rendered as TWO
# transcript rows, the second fully attacker-chosen (printable bytes
# only); sed's pattern classes can never match the record separator.
# The NUL-separated find route keeps the name one record and the tr
# leg degrades the content LF before the delimiter NUL becomes the row
# break: the hostile name renders as ONE scrubbed row and the
# attacker-chosen continuation row never appears. MID-name LF (a
# trailing LF is capture-stripped and the leg could never red); the
# attacker-row assert matches the WHOLE row (-x) so the planted
# fragment cannot ride the prefix of a legitimate row.
_d943_lf=$(printf '\nx')
_d943_lf=${_d943_lf%x}
printf 'x' >"$F3ROOT/ddev-migration-20261020-1200/evil943${_d943_lf}  PWNED943.sql"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if printf '%s\n' "$F3OUT" | grep -qF '    evil943?  PWNED943.sql'; then
    pass "list renders the LF-bearing entry as one scrubbed row (#943)"
else
    fail "list must render the LF-bearing entry as one scrubbed row (#943, out=$F3OUT)"
fi
if printf '%s\n' "$F3OUT" | grep -qxF '      PWNED943.sql'; then
    fail "the attacker-chosen continuation row appeared in the list output (#943)"
else
    pass "no attacker-chosen continuation row in the list output (#943)"
fi
# Dotfile parity (#943 scope disclosure): ls -1 never listed dotfiles,
# the find replacement must not start — the entry SET stays identical
# to the old listing, the scrub change is the only behavior delta.
printf 'x' >"$F3ROOT/ddev-migration-20261020-1200/.d943hidden"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if printf '%s\n' "$F3OUT" | grep -qxF '    .d943hidden'; then
    fail "list must not start listing dotfiles (#943 parity leg)"
else
    pass "dotfiles stay unlisted like under ls -1 (#943 parity leg)"
fi
# Backslash child-row drive (pr-01078 a A2): the bin comment claims the
# child rows collapse backslash runs like the helper ("backslash runs
# included") — the claim rode no pin (function/header/registry
# backslash pins existed, child rows did not). A literal backslash in
# the entry name renders '?' through the bin sed's backslash leg.
printf 'x' >"$F3ROOT/ddev-migration-20261020-1200/evil\\bs.sql"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if printf '%s\n' "$F3OUT" | grep -qxF '    evil?bs.sql'; then
    pass "list collapses a backslash-bearing child entry name (pr-01078 a A2)"
else
    fail "list must collapse a backslash-bearing child entry name (pr-01078 a A2, out=$F3OUT)"
fi

# --- #1075 Tier A: the registry-arm header renders the argv twin ------------------
# pr-01078 ledger line: the header echoed $dm_user/$* raw — operator argv,
# ESC bytes re-materialized at the terminal and an LF row-split the header.
# The twin is _ddev_migrate_show (the block's own idiom, :48/:105): the
# roots list is SPACE-joined, so the A4 charset strip would mangle every
# inter-root separator to '?', while the helper preserves printable runs
# and collapses LF like every control byte in any string (its contract
# names registry/manifest strings and, since pr-01066 a A6, the dump-dir
# import argv — this arm extends that scrub to operator argv). Real
# wrapper drives over the checkout: a bogus
# user (getent falls through to the /home fallback), ESC-bearing name +
# root, then an LF-bearing name — the registry dir does not exist, so the
# header is the only row. (The no-roots header twin stays PR 2's census
# row — the handover scopes this wave to the roots header only.)
_dmh_w=$(work_new)
_dmh_rc=0
_dmh_out="$(DDEV_MIG_DEV_HOME="$_dmh_w/home" "$BIN_MIG" \
    registry "u$(printf '\033')ser" "/r$(printf '\033')oot" 2>&1)" || _dmh_rc=$?
if [ "${_dmh_rc:-0}" -eq 0 ] &&
    printf '%s' "$_dmh_out" | grep -qF "ddev registry of u?ser — roots: /r?oot" &&
    ! printf '%s' "$_dmh_out" | grep -q "$(printf '\033')"; then
    pass "registry header: ESC argv renders the scrubbed twin (#1075 Tier A)"
else
    fail "registry header ESC drive broken (out=$(printf '%s' "$_dmh_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi
_dmh_lf=$(printf 'u\nx')
_dmh_lf=${_dmh_lf%x}
_dmh_rc=0
_dmh_out="$(DDEV_MIG_DEV_HOME="$_dmh_w/home" "$BIN_MIG" \
    registry "${_dmh_lf}y" "/plain-root" 2>&1)" || _dmh_rc=$?
if [ "${_dmh_rc:-0}" -eq 0 ] &&
    [ "$(printf '%s\n' "$_dmh_out" | grep -c .)" = "1" ] &&
    printf '%s' "$_dmh_out" | grep -qF "ddev registry of u?y — roots: /plain-root"; then
    pass "registry header: LF argv renders one scrubbed row, no row-split (#1075 Tier A)"
else
    fail "registry header LF drive broken (out=$(printf '%s' "$_dmh_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
fi
check_live "ddev-migrate arms the registry header with the helper twin (#1075 Tier A, pr-01078 ledger line)" \
    "$BIN_MIG" -Fq 'ddev registry of $(_ddev_migrate_show "$dm_user") — roots: $(_ddev_migrate_show "$*")'

# --- #1075 pr 2: the no-roots header renders the same helper twin --------------
# The census twin of the arm above: the bare-list header echoed $dm_user raw
# (operator argv — ESC bytes re-materialize, an LF row-splits). Same helper,
# same drive shape: a bogus ESC-bearing user, no roots args, registry dir
# absent so the header is the only row. The helper collapses ESC to '?' and
# LF into one row (its contract), so both legs ride one drive.
_dmh2_rc=0
_dmh2_out="$(DDEV_MIG_DEV_HOME="$_dmh_w/home" "$BIN_MIG" \
    registry "u$(printf '\033')ser" 2>&1)" || _dmh2_rc=$?
_dmh2_lf="$(printf 'u\nx')"
_dmh2_lf="${_dmh2_lf%x}"
_dmh2b_rc=0
_dmh2b_out="$(DDEV_MIG_DEV_HOME="$_dmh_w/home" "$BIN_MIG" \
    registry "${_dmh2_lf}y" 2>&1)" || _dmh2b_rc=$?
if [ "${_dmh2_rc:-0}" -eq 0 ] &&
    printf '%s' "$_dmh2_out" | grep -qF "ddev registry of u?ser:" &&
    ! printf '%s' "$_dmh2_out" | grep -q "$(printf '\033')"; then
    pass "no-roots registry header: ESC argv renders the scrubbed twin (#1075 pr 2)"
else
    fail "no-roots header ESC drive broken (out=$(printf '%s' "$_dmh2_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
if [ "${_dmh2b_rc:-0}" -eq 0 ] &&
    [ "$(printf '%s\n' "$_dmh2b_out" | grep -c .)" = "1" ] &&
    printf '%s' "$_dmh2b_out" | grep -qF "ddev registry of u?y:"; then
    pass "no-roots registry header: LF argv renders one scrubbed row, no row-split (#1075 pr 2)"
else
    fail "no-roots header LF drive broken (out=$(printf '%s' "$_dmh2b_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "ddev-migrate arms the no-roots header with the helper twin (construct pin, #1075 pr 2)" \
    "$BIN_MIG" -Fq 'ddev registry of $(_ddev_migrate_show "$dm_user"):'
check_live "ddev-migrate no-roots header renders through printf (renderer pin — the sibling form, #1075 pr 2)" \
    "$BIN_MIG" -Fq "printf '%s\\n' \"ddev registry of \$(_ddev_migrate_show \"\$dm_user\"):\""

# Symlink parity drive (pr-01078 a B1): the old `ls -1` followed a
# symlinked dump-dir start point and listed the target's entries; find
# -P would list none (header renders, rows silently vanish). The -L
# restores that parity — the drive plants a symlink dump dir and pins
# the target's entry row; without the -L the row is absent and this
# reds.
mkdir -p "$F3ROOT/real-sym-target"
printf 'x' >"$F3ROOT/real-sym-target/parity-entry.sql"
ln -s "$F3ROOT/real-sym-target" "$F3ROOT/ddev-migration-symlinked"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if printf '%s\n' "$F3OUT" | grep -qxF '    parity-entry.sql'; then
    pass "list follows a symlinked dump-dir start point like ls -1 (pr-01078 a B1)"
else
    fail "list must follow a symlinked dump-dir start point like ls -1 (pr-01078 a B1, out=$F3OUT)"
fi
# Maxdepth tripwire (pr-01078 b F1): the -L safety claim ("child
# symlinks are only named, never descended") is load-bearing on the
# maxdepth bound — with the bound dropped, -L would descend into a
# subdirectory and list its entries. The deep entry must therefore
# stay ABSENT: this absence assert reds on every depth-descent drop
# (maxdepth-only or the pair). The START-POINT absence assert below
# completes the bounds coverage: -mindepth 1 suppresses the dump
# dir's own basename row — drop it and the start-point row surfaces
# (pr-01078 c G1). The presence leg above discriminates -L itself.
mkdir -p "$F3ROOT/real-sym-target/sub"
printf 'x' >"$F3ROOT/real-sym-target/sub/deep-entry.sql"
F3RC=0
F3OUT="$(DDEV_MIG_BACKUP_ROOT="$F3ROOT" "$BIN_MIG" list 2>&1)" || F3RC=$?
if printf '%s\n' "$F3OUT" | grep -qxF '    deep-entry.sql'; then
    fail "list descended below the dump dir — the maxdepth bound is gone (pr-01078 b F1)"
else
    pass "listing stays at maxdepth 1 (deep entries never render) (pr-01078 b F1)"
fi
if printf '%s\n' "$F3OUT" | grep -qxF '    ddev-migration-symlinked'; then
    fail "the dump dir's own basename row rendered — the mindepth bound is gone (pr-01078 c G1)"
else
    pass "listing starts below the start point (mindepth suppresses the basename row) (pr-01078 c G1)"
fi
rm -rf "$F3ROOT"

# --- #660 (pr-00657 a S2): the registry arm scrubs registry-derived names ------
# Names and approots come from <home>/.ddev yamls (the opencode variant reads
# an agent-writable registry) — the dispatcher's rows must carry the scrubbed
# form like every display site in the sourced lib, never the raw bytes. Both
# arms: the roots-filtered loop (export/outside rows) and the bare list.
S2ROOT=$(work_new)
S2HOME=$(work_new)
S2EVIL_NAME="evil$(printf '\033')[2Kname"
S2EVIL_DIR="evil$(printf '\033')[2Kdir"
mkdir -p "$S2HOME/.ddev" "$S2ROOT/under/$S2EVIL_DIR"
printf '%s:\n    approot: "%s/under/%s"\n' \
    "$S2EVIL_NAME" "$S2ROOT" "$S2EVIL_DIR" >"$S2HOME/.ddev/project_list.yaml"
S2WANT="export:  evil?[2Kname  ($S2ROOT/under/evil?[2Kdir)"
S2RC=0
S2OUT="$(DDEV_MIG_DEV_HOME="$S2HOME" "$BIN_MIG" registry someuser "$S2ROOT" 2>&1)" || S2RC=$?
case "$S2OUT" in
    *"$(printf '\033')"*)
        fail "registry arm leaks a raw escape byte into its rows (#660)"
        ;;
    *) pass "registry arm output carries no raw escape byte (#660)" ;;
esac
if printf '%s' "$S2OUT" | grep -qF "$S2WANT"; then
    pass "registry export row shows the SCRUBBED name and approot (#660)"
else
    fail "registry export row must scrub name and approot (#660, out=$S2OUT)"
fi

# (#670 a M1) the backslash twin: a LITERAL `\033` in a registry name —
# printable-range-clean, so only the backslash collapse stops dash's
# echo from re-materializing the ESC byte at render time (the missing
# approot takes the DIRECTORY MISSING variant; the row text is the
# same scrub surface).
printf 'evil\\033[2Kname2:\n    approot: "%s/under/not-there"\n' "$S2ROOT" >>"$S2HOME/.ddev/project_list.yaml"
S2RC=0
S2OUT="$(DDEV_MIG_DEV_HOME="$S2HOME" "$BIN_MIG" registry someuser "$S2ROOT" 2>&1)" || S2RC=$?
case "$S2OUT" in
    *"$(printf '\033')"*)
        fail "registry arm re-materializes an escape from a literal backslash (#670 a M1)"
        ;;
    *) pass "registry rows carry no re-materialized escape byte (#670 a M1)" ;;
esac
if printf '%s' "$S2OUT" | grep -qF 'evil?033[2Kname2'; then
    pass "registry row shows the backslash-collapsed name (#670 a M1)"
else
    fail "registry row must collapse literal backslashes in names (#670 a M1, out=$S2OUT)"
fi
S2RC=0
S2OUT="$(DDEV_MIG_DEV_HOME="$S2HOME" "$BIN_MIG" registry someuser 2>&1)" || S2RC=$?
case "$S2OUT" in
    *"$(printf '\033')"*)
        fail "registry bare list leaks a raw escape byte (#660)"
        ;;
    *) pass "registry bare list carries no raw escape byte (#660)" ;;
esac
S2WANT="  evil?[2Kname|$S2ROOT/under/evil?[2Kdir"
if printf '%s' "$S2OUT" | grep -qF "$S2WANT"; then
    pass "registry bare list shows the SCRUBBED pair (#660)"
else
    fail "registry bare list must scrub the pair (#660, out=$S2OUT)"
fi
rm -rf "$S2ROOT" "$S2HOME"

# --- 844 a M2: the migrate conf reads use the doctor's sed idiom -------------
# The export arm (BIN_MIG) and the import arm (MIG) used to SOURCE
# install.conf — shell semantics stripped both quote forms and trailing
# comments for OPENCODE_USER / CONTAINER_BACKEND / OPENCODE_DOCKER_HOST /
# OPENCODE_PODMAN_SOCKET, while the sibling readers of the same keys
# (doctor-core, handover-core, git-heal-core) sed-read them with the
# double-quote-only idiom: two readers of one value disagreeing. The
# arms now sed-read one key at a time with that same idiom. Pins: the
# sourcing is gone (absence, both files), the idiom bytes are present
# in both readers, and the helper carries the four keys. Functional
# drive disclosed as not feasible: the reads sit in the BIN_MIG
# dispatcher (no conf-path override) and a nested def the harness's
# col-0 extract_func cannot reach — the idiom bytes ARE the pinned
# mechanism.
check_absent "migrate export arm no longer sources install.conf (literal path, #844 a M2)" \
    "$BIN_MIG" -qF '. /etc/opencode-permissions-kit/install.conf'
check_absent "migrate export arm no longer sources the conf variable (#844 a M2)" \
    "$BIN_MIG" -qF '. "$dm_conf"'
check_absent "migrate import arm no longer sources the conf file (#844 a M2)" \
    "$MIG" -qF '. "$dm_conf"'
check_live "migrate export arm reads OPENCODE_USER with the doctor idiom (#844 a M2)" \
    "$BIN_MIG" -qF "sed -n 's/^OPENCODE_USER=//p'"
# #825 W1: the strip is the both-quotes form now; the literal carries
# single AND double quotes, so it is built as a double-quoted shell word
# (\" -> ", \\ -> \, \$ -> $) instead of nested quote splicing.
_strip_lit="tail -1 | sed \"s/^['\\\"]//;s/['\\\"]\\\$//\""
check_live "migrate export arm carries the doctor quote-strip (#844 a M2)" \
    "$BIN_MIG" -qF "$_strip_lit"
check_live "migrate import arm reads conf keys through the shared helper (#844 a M2)" \
    "$MIG" -qF '_dm_conf_val() {'
if [ "$(live_src "$MIG" | grep -c '_dm_conf_val')" -ge 5 ]; then
    pass "migrate import arm: helper defined + all four keys read through it (#844 a M2)"
else
    fail "migrate import arm: helper defined + all four keys read through it (#844 a M2)"
fi

# --- 844 b: export-arm loud gate + absent-conf guard ----------------------------
# S1: the export dispatcher's strict conf read had no loud gate — a
# junk conf user (single-quoted/trailing-comment hand-edit, verbatim
# under the idiom) flowed into dm_ocg's echo fallback and every export
# chown failed || true silently (root-owned 3770 dumps) while the F15
# comment promises the opposite. The gate now mirrors the import arm's
# (ddev-migrate.sh:982). M1: _dm_conf_val guards the absent conf so a
# set -eu -o pipefail caller falls back to the defaults instead of
# dying on the sed pipeline's rc 2 (the old source shape's
# robustness).
#
# Functional gate pin: a scratch `id` stub answers `-u` with 0 (the
# arm's root check passes) and fails EVERYTHING else — so the arm
# passes root-check and the 3-arg check and can only exit at the NEW
# gate. The observed rc 1 + message are arm-unique (before the gate
# this run printed no "does not exist" at all). The asserted message
# fragments are conf-value-independent: the gate names whatever the
# host conf (or the opencode default) holds. (#844 c S1 + d M1: the
# shape gate refuses option-shaped conf values before the USER gate's
# `id` call — the export arm's ROOT check legitimately calls `id -u`
# first, which is exactly what this stub's `-u` arm answers; deleting
# that arm reds both pins through the root-check refusal.)
M2BIN="$(work_new)"
printf '#!/bin/sh\ncase "$1" in -u) echo 0 ;; *) exit 1 ;; esac\n' >"$M2BIN/id"
chmod 755 "$M2BIN/id"
M2_RC=0
M2_OUT=$(PATH="$M2BIN:$PATH" "$BIN_MIG" export devuser /tmp/roota /tmp/rootb 2>&1) || M2_RC=$?
if [ "$M2_RC" = 1 ] &&
    printf '%s' "$M2_OUT" | grep -qF 'ddev-migrate: user ' &&
    printf '%s' "$M2_OUT" | grep -qF ' does not exist'; then
    pass "export arm: junk/unresolvable conf user fails LOUD at the gate (#844 b S1)"
else
    fail "export arm: junk/unresolvable conf user fails LOUD at the gate (#844 b S1, rc=$M2_RC out=$M2_OUT)"
fi
rm -rf "${M2BIN:?}"
check_live "export arm: the loud gate mirrors the import twin's message (#844 b S1)" \
    "$BIN_MIG" -qF 'ddev-migrate: user '"'"'$dm_oc'"'"' does not exist'
check_live "import-arm helper guards the absent conf (#844 b M1)" \
    "$MIG" -qF '[ -f "$dm_conf" ] || return 0'

# --- 844 c S1: the shape gate refuses option-shaped conf values -----
# Round b's gate closed the wellformed-junk class but admitted values
# that flip `id` into flag mode (`OPENCODE_USER=-u` → `id "-u"` prints
# the CALLER's uid, exit 0 — gate passes, export degrades silently,
# the exact outcome the gate exists to refuse; #670 a M2's sibling
# idiom). Both arms now shape-gate ahead of `id`: scrubbed warn on
# stderr + canonical fallback. Functional pin: the OPK_INSTALL_CONF
# override (adopted this wave, the ddev-handover/ddev-as-opencode
# convention) injects the option-shaped value; the id stub makes the
# id-gate behind fire too — the asserted WARN fragment is the shape
# gate's own fingerprint (the id-gate's message says "does not
# exist", never "invalid OPENCODE_USER"), so the arm is unique to the
# shape gate.
M3CONF="$(work_new_file)"
printf 'OPENCODE_USER=-u\n' >"$M3CONF"
M3BIN="$(work_new)"
printf '#!/bin/sh\ncase "$1" in -u) echo 0 ;; *) exit 1 ;; esac\n' >"$M3BIN/id"
chmod 755 "$M3BIN/id"
M3_RC=0
M3_OUT=$(OPK_INSTALL_CONF="$M3CONF" PATH="$M3BIN:$PATH" "$BIN_MIG" export devuser /tmp/roota /tmp/rootb 2>&1) || M3_RC=$?
if [ "$M3_RC" = 1 ] &&
    printf '%s' "$M3_OUT" | grep -qF 'WARN: invalid OPENCODE_USER value in install.conf' &&
    printf '%s' "$M3_OUT" | grep -qF ' does not exist'; then
    pass "export arm: option-shaped conf user refused by the shape gate (#844 c S1)"
else
    fail "export arm: option-shaped conf user refused by the shape gate (#844 c S1, rc=$M3_RC out=$M3_OUT)"
fi
# #1195 rows 15-16: the gate-before-id-gate claims as NR-compare order
# pins (the #1023 shape) — the shape gate must scrub the conf value
# before `id "$dm_oc"` parses it as a flag. Missing anchor reds loud.
_dmx_lines="$(live_src "$BIN_MIG" | grep -nF \
    -e '*[!A-Za-z0-9_.-]* | [.-]* | *[.])' \
    -e 'id "$dm_oc" >/dev/null 2>&1 || {' || true)"
_dmx_gate="$(printf '%s\n' "${_dmx_lines:-}" | grep -F '| [.-]* |' | cut -d: -f1)"
_dmx_id="$(printf '%s\n' "${_dmx_lines:-}" | grep -F 'id "$dm_oc"' | cut -d: -f1)"
if [ -n "${_dmx_gate:-}" ] && [ -n "${_dmx_id:-}" ] &&
    [ "${_dmx_gate:-0}" -lt "${_dmx_id:-0}" ]; then
    pass "export arm: the shape gate precedes the id gate (order pin, #844 c S1)"
else
    fail "export arm gate order (gate=${_dmx_gate:-} id=${_dmx_id:-}) (#844 c S1)"
fi
_dms_lines="$(live_src "$MIG" | grep -nF \
    -e '*[!A-Za-z0-9_.-]* | [.-]* | *[.])' \
    -e 'id "$dm_oc" >/dev/null 2>&1 || {' || true)"
_dms_gate="$(printf '%s\n' "${_dms_lines:-}" | grep -F '| [.-]* |' | cut -d: -f1)"
_dms_id="$(printf '%s\n' "${_dms_lines:-}" | grep -F 'id "$dm_oc"' | cut -d: -f1)"
if [ -n "${_dms_gate:-}" ] && [ -n "${_dms_id:-}" ] &&
    [ "${_dms_gate:-0}" -lt "${_dms_id:-0}" ]; then
    pass "import arm: the shape gate precedes the id gate (order pin, #844 c S1)"
else
    fail "import arm gate order (gate=${_dms_gate:-} id=${_dms_id:-}) (#844 c S1)"
fi

# --- #946: readability guard on the lib source ------------------------------
# The dispatcher execs `list` as the plain caller: a mode-000
# ddev-migrate.sh passed the old -f guard and dash died raw at the
# source (rc 2) -- the new guard refuses rc 1 with its own message.
# Root reads any mode bits, so the behavioral leg skips as root
# (environment-dependent, learnings L4); the construct pin covers the
# site root-independently.
_mig946_neg="$(live_src "$BIN_MIG" | grep -c '\[ ! -r "' || true)"
if [ "$_mig946_neg" -eq 1 ]; then
    pass "readability guard: the ddev-migrate lib source carries it (#946)"
else
    fail "readability guard: ddev-migrate site count drifted (neg=$_mig946_neg want=1) (#946)"
fi
if [ "$(id -u)" != 0 ]; then
    _mig946_w="$(work_new)"
    mkdir -p "$_mig946_w/bin" "$_mig946_w/sh"
    cp "$BIN_MIG" "$_mig946_w/bin/ddev-migrate"
    printf '# lib stub\n' >"$_mig946_w/sh/ddev-migrate.sh"
    chmod 000 "$_mig946_w/sh/ddev-migrate.sh"
    _mig946_rc=0
    _mig946_out=$("$_mig946_w/bin/ddev-migrate" list 2>&1 >/dev/null) || _mig946_rc=$?
    chmod 644 "$_mig946_w/sh/ddev-migrate.sh"
    if [ "$_mig946_rc" -eq 1 ] &&
        printf '%s' "$_mig946_out" | grep -qF "exists but is not readable for this user"; then
        pass "readability guard: a mode-000 ddev-migrate.sh refuses with exit 1 (#946)"
    else
        fail "readability guard: mode-000 ddev-migrate.sh must refuse exit 1 (rc=$_mig946_rc got: $_mig946_out) (#946)"
    fi
fi

# --- Summary ------------------------------------------------------------------------

# Cleanup the fixture sandbox root. Unit-test policy (0.0.42e C1): suites
# touch only their scratch and /tmp,/var/tmp -- never real project trees.
# --- #953 round a S3: the list header row renders through printf -------------
# Construct leg (a revert of the row reds it): the printf call and the
# operand share the physical line — the header prints the matched
# dump-dir path, the same hostile-rename surface whose child rows the
# file scrubs (#646). Since the strip-coverage wave (issue #1055) the
# operand is the _ddev_migrate_show copy — the same scrub the child
# rows carry.
live_src "$BIN_MIG" | grep -F "printf" | grep -qF '"$(_ddev_migrate_show "$dm_d"):"' &&
    pass "list header renders the scrubbed operand through printf (#953, issue #1055)" ||
    fail "list header must render the scrubbed operand through printf (#953, issue #1055)"

# --- #1053 b M1/C1: the dump-surface rows render through printf ---------------
# One construct leg per converted row (a revert of any row reds its own
# leg): the printf call and the operand/message fragment share the
# physical line. The identical no-manifest pair counts == 2 (a revert of
# one instance keeps the other matching — a bare -q would go vacuous).
live_src "$MIG" | grep -F "printf" | grep -qF 'cannot inspect $dmg_dir' &&
    pass "gap-arm row renders through printf (#1053 b M1)" ||
    fail "gap-arm row must render through printf (#1053 b M1)"
live_src "$MIG" | grep -F "printf" | grep -qF 'resuming dump directory' &&
    pass "resume row renders through printf (#1053 b M1)" ||
    fail "resume row must render through printf (#1053 b M1)"
live_src "$MIG" | grep -F "printf" | grep -qF 'REFUSED: $DD_MIG_DUMP_DIR' &&
    pass "refused row renders through printf (#1053 b M1)" ||
    fail "refused row must render through printf (#1053 b M1)"
_m1_pair="$(live_src "$MIG" | grep -F "printf '%s" | grep -cF 'no dump directory with a manifest' || true)"
if [ "$_m1_pair" -eq 2 ]; then
    pass "no-manifest pair renders through printf, both instances (#1053 b M1)"
else
    fail "no-manifest pair must render through printf (got=$_m1_pair want=2) (#1053 b M1)"
fi
live_src "$MIG" | grep -F "printf" | grep -qF 'dump directory unreadable' &&
    pass "unreadable-dir row renders through printf (#1053 b M1)" ||
    fail "unreadable-dir row must render through printf (#1053 b M1)"
live_src "$MIG" | grep -F "printf" | grep -qF 'manifest found but unreadable' &&
    pass "manifest-unreadable row renders through printf (#1053 b M1)" ||
    fail "manifest-unreadable row must render through printf (#1053 b M1)"
live_src "$MIG" | grep -F "printf" | grep -qF 'imported $dm_ok database(s)' &&
    pass "import-summary row renders through printf (#1053 b M1)" ||
    fail "import-summary row must render through printf (#1053 b M1)"
# The failed-list row carries the house dq-splice wrap (its fragment
# sits on the continuation line) — this leg matches the JOINED view
# (backslash-newlines folded), so printf call and fragment must share
# one logical line: a splice reformat alone cannot red it, an echo
# revert does.
_m1_j="$(live_src "$MIG" | sed ':a;N;$!ba;s/\\\n//g')"
printf '%s\n' "$_m1_j" |
    grep -F "printf '%s\\n'" |
    grep -qF 'dumps stay in $dm_dir' &&
    pass "failed-list row renders through printf (#1053 b M1)" ||
    fail "failed-list row must render through printf (#1053 b M1)"
live_src "$BIN_MIG" | grep -F "printf" | grep -qF 'no dump directories under $(_ddev_migrate_show "$DDEV_MIG_BACKUP_ROOT")' &&
    pass "empty-list row renders the scrubbed root through printf (#1053 b C1, issue #1055)" ||
    fail "empty-list row must render the scrubbed root through printf (#1053 b C1, issue #1055)"

# --- #1054: the two missed dump-dir siblings render through printf -------------
# The anti-tampering REFUSED row and the dump-path row kept raw echo while
# their same-operand siblings converted under #1053 b M1 (export-resume,
# REFUSED-manifest): the operand $DD_MIG_DUMP_DIR is the unscrubbed
# dump-dir root (env-overridable DDEV_MIG_BACKUP_ROOT — caller-principal),
# so a hostile name re-materialized backslash bytes into forged transcript
# rows (the #925 D7 class). One construct leg per row (a revert of either
# row reds its own leg).
live_src "$MIG" | grep -F "printf '%s\\n'" | grep -qF '$dm_show.sql.gz is $dm_refuse — tampering? Remove it and re-run' &&
    pass "REFUSED anti-tampering row renders through printf (#1054)" ||
    fail "REFUSED anti-tampering row must render through printf (#1054)"
live_src "$MIG" | grep -F "printf '%s\\n'" | grep -qF '"    dump: $DD_MIG_DUMP_DIR/$dm_show.sql.gz"' &&
    pass "dump path row renders through printf (#1054)" ||
    fail "dump path row must render through printf (#1054)"

# --- #1076 pr 3: the list-pipeline collapse arms + the paste-me row ----------
# The three bare list pipelines (dm_missing, dm_outside, the bin registry
# list) gain collapse-not-delete (the #1083-corrected model, install-core's
# FAILLIST pipeline): an empty entry renders the collapsed `?` row instead
# of an invisible blank line, so the announced grep -c count hides no
# silently dropped row. NO tr LF leg — the producers are line-based, a
# stream-wide tr would merge the whole list into one row. The dm_missing
# pipeline drives (clean/empty/ESC entries — the install-core FAILLIST
# drive shape); the dm_outside and bin arms carry construct pins.
check_live "import paste-me twin assigned (construct pin, #1076 pr 3)" \
    "$MIG" -Fq '_mig_entry_show="$(printf'
check_live "import paste-me twin carries the A4 strip class (#1097 b T5)" \
    "$MIG" -Fq "_mig_entry_show=\"\$(printf '%s' \"\$_mig_entry\" | tr -c"
check_live "import paste-me row renders the twin (row pin, #1076 pr 3)" \
    "$MIG" -Fq 'sudo $_mig_entry_show import'
check_live "dm_missing pipeline arms the collapse row (#1076 pr 3)" \
    "$MIG" -Fq "sed -e 's/[^ -~][^ -~]*/?/g' -e 's/^\$/?/' -e 's/|/ — /'"
check_live "dm_outside pipeline arms the collapse row (construct pin, #1076 pr 3)" \
    "$MIG" -Fq "-e 's/^\$/?/' -e 's/^/    /'"
check_live "bin registry list arms the collapse row (construct pin, #1076 pr 3)" \
    "$BIN_MIG" -Fq "-e 's/^\$/?/' -e 's/^/  /'"
_ddm6_start="$(live_src "$MIG" | grep -nF "-e 's/^$/?/' -e 's/|/ — /'" | head -1 | cut -d: -f1)"
_ddm6_src=""
if [ -n "$_ddm6_start" ] && [ "$_ddm6_start" -gt 1 ]; then
    _ddm6_src="$(sed -n "$((_ddm6_start - 1)),$_ddm6_start p" "$MIG")"
fi
if [ -n "$_ddm6_src" ] && printf '%s' "$_ddm6_src" | grep -qF 'sed -e'; then
    _ddm6_rc=0
    _ddm6_out=$(sh -c '
        dm_missing="$(printf "%s" "$1")"
        eval "$2"
    ' _ "$(printf 'client-a|/m/a\n\nho\033st|/m/b')" "$_ddm6_src" 2>&1) || _ddm6_rc=$?
    if [ "$_ddm6_rc" -eq 0 ] &&
        [ "$(printf '%s\n' "$_ddm6_out" | grep -c .)" = "3" ] &&
        printf '%s\n' "$_ddm6_out" | grep -qF '    client-a — /m/a' &&
        printf '%s\n' "$_ddm6_out" | grep -qF '    ?' &&
        printf '%s\n' "$_ddm6_out" | grep -qF '    ho?st — /m/b' &&
        ! printf '%s' "$_ddm6_out" | grep -q "$(printf '\033')"; then
        pass "dm_missing list: empty entry renders the collapsed row, ESC entries scrub, separator leg kept (#1076 pr 3)"
    else
        fail "dm_missing list drive broken (rc=$_ddm6_rc out=$(printf '%s' "$_ddm6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
    fi
else
    fail "dm_missing pipeline block extractable (#1076 pr 3 drive skipped)"
fi

# --- ddev_migrate_home: the REQUIRED resolver (#1047) -----------------------------
# Override short-circuits (NO getent consult — the hermeticity contract:
# an absent getent with the override set still resolves), unresolvable
# returns 1 with the named stderr row, resolvable prints the passwd
# home. Arms run under a CONTROLLED PATH (tests/AGENTS.md "Test
# sandbox"): the empty bin dir is the absent arm; the fake arm's bin
# carries a hermetic FAKE getent plus the real cut (the capture pipe
# member, the controlled-PATH rule).
_mh_w="$(work_new)"
mkdir -p "$_mh_w/bin" "$_mh_w/fake"
_rc=0
_out="$(PATH="$_mh_w/bin:/usr/bin:/bin" DDEV_MIG_DEV_HOME="$WORK/devhome" \
    sh -c '. "$1" >/dev/null 2>&1; ddev_migrate_home no-such-user-1047' _ "$MIG" 2>&1)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "$WORK/devhome" ]; then
    pass "override short-circuits the resolver — no getent consult, no refusal (#1047)"
else
    fail "resolver override arm (rc=$_rc out=$_out) (#1047)"
fi
# PATH is set INSIDE the drive: a dash assignment prefix steers the
# COMMAND LOOKUP too — `PATH=<empty-dir> sh` would die "sh: not found"
# before the drive body ever runs.
_rc=0
_out="$(sh -c '. "$1" >/dev/null 2>&1; PATH="$2"; ddev_migrate_home no-such-user-1047' _ "$MIG" "$_mh_w/bin" 2>&1)" || _rc=$?
if [ "$_rc" -eq 1 ] && printf '%s' "$_out" | grep -qF "cannot resolve the home of 'no-such-user-1047'"; then
    pass "unresolvable home: the resolver returns 1 with the named stderr row (#1047)"
else
    fail "resolver refuse arm (rc=$_rc out=$_out) (#1047)"
fi
# UI_SILENT-gated row (round a A4): under `opk status --short` the raw
# line would break the one-line contract — the gated refusal renders
# nothing while the rc still fails the caller's capture.
_rc=0
_out="$(sh -c '. "$1" >/dev/null 2>&1; PATH="$2"; UI_SILENT=1 ddev_migrate_home no-such-user-1047' _ "$MIG" "$_mh_w/bin" 2>&1)" || _rc=$?
if [ "$_rc" -eq 1 ] && ! printf '%s' "$_out" | grep -qF "cannot resolve the home of"; then
    pass "UI_SILENT=1: the refusal row stays silent, rc 1 preserved (#1155 a A4)"
else
    fail "UI_SILENT refuse arm (rc=$_rc out=$_out) (#1155 a A4)"
fi
cat >"$_mh_w/fake/getent" <<'EOF'
#!/bin/sh
[ "$1" = passwd ] && printf 'mg-u:x:1000:1000::/home/mg-fake-1047:/bin/sh\n'
EOF
chmod 755 "$_mh_w/fake/getent"
# the capture pipe reaches cut on the controlled PATH (the sandbox rule)
_gw_cut="$(command -v cut 2>/dev/null || true)"
{ [ -n "$_gw_cut" ] && ln -s "$_gw_cut" "$_mh_w/fake/cut"; } || true
_rc=0
_out="$(sh -c '. "$1" >/dev/null 2>&1; PATH="$2"; ddev_migrate_home mg-u' _ "$MIG" "$_mh_w/fake" 2>&1)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "/home/mg-fake-1047" ]; then
    pass "resolvable user: the resolver prints the passwd home (#1047)"
else
    fail "resolver success arm (rc=$_rc out=$_out) (#1047)"
fi
# the gap detector consumes the resolver rc SEPARATELY (no nested
# substitution swallow — an unresolvable home must not read as "no gap")
check_live "the gap detector keeps the home capture outside the count substitution (#1047)" \
    "$MIG" -Fq 'dmg_home="$(ddev_migrate_home "$dmg_dev")" || return 1'
# Hostile-cwd planted getent (issue #1278, the #1205 arm shape): the
# resolver must never execute a cwd-planted getent. The drive runs FROM
# a scratch cwd whose bin/ carries a plain 755 getent with
# PATH="bin:$PATH" (a RELATIVE first element). The gate refuses the
# non-verdict into the fail-closed refusal; the marker the plant would
# write stays absent. (The #1047 arms above answer through PATH-binary
# stubs at absolute work paths — healthy getent shapes.)
mkdir -p "${_mh_w:?}/hostile/bin"
printf '#!/bin/sh\n: >"%s/mh1278-marker"\n' "$_mh_w" >"${_mh_w:?}/hostile/bin/getent"
chmod 755 "${_mh_w:?}/hostile/bin/getent"
_rc=0
_out="$(cd "${_mh_w:?}/hostile" && sh -c '
    . "$1" >/dev/null 2>&1
    PATH="bin:$PATH"
    export PATH
    ddev_migrate_home mg-u
' _ "$MIG" 2>&1)" || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -qF "cannot resolve the home of 'mg-u'" &&
    [ ! -e "${_mh_w:?}/mh1278-marker" ]; then
    pass "hostile-cwd planted getent: gate refuses the non-verdict into the fail-closed refusal, marker never written (#1278)"
else
    fail "hostile-cwd planted getent arm (rc=$_rc marker=$([ -e "${_mh_w:?}/mh1278-marker" ] && echo present || echo absent) out=$_out) (#1278)"
fi
# static tripwires: each of the file's three gate constructs reds here
# when reverted (the behavioral arm above pins one verdict).
check_live "ddev_migrate_home gates getent health before the by-name exec (#1278)" \
    "$MIG" -qF '/*) [ -x "$dmh_ge_bin" ] && dmh_ge_ok=1 ;;'
check_live "run-as gates getent health before the by-name exec (#1278)" \
    "$MIG" -qF '/*) [ -x "$dm_ge_bin" ] && dm_ge_ok=1 ;;'
check_live "bin resolver gates getent health before the by-name exec (#1278)" \
    "$MIG" -qF '/*) [ -x "$dmb_ge_bin" ] && dmb_ge_ok=1 ;;'

# --- #1174 behavioral: INT/TERM strands nothing, a later run sweeps ----
# (from pr-01165 round 1 D4) The fix is twofold — the entry's minimal
# registry + traps make the lib's guarded _tmp_track calls live (an
# INT/TERM between a staging mktemp and its cleanup now cleans every
# registered temp and exits 1), and the import start sweeps stale
# .root-stage-import.* stages under the dump dir's parent (the export
# twin's abort-arm parity). Both legs drive the REAL bin/ddev-migrate
# with a PATH stub: id/getent fake the root/dev identities, ddev
# resolves to a stub hop binary, sudo (the hop runner) exits 0 fast,
# and chown sleeps INSIDE the republish adoption while the gate marker
# file exists — the interrupt window is then deterministic (the stage
# dir is a live registry entry when the signal lands). setsid gives the
# run its own process group, so the TERM reaches the group (the
# sleeping stub dies, the shell processes its pending trap) and never
# the suite. The appended stub spelling keeps every real tool
# reachable; the stub shadows only id/getent/sudo/ddev/chown.
_1174="$(work_new)"
mkdir -p "$_1174/dumps" "$_1174/tmp" "$_1174/stub"
printf 'OK|proj1174|127.0.0.1|p.sql.gz\n' >"$_1174/dumps/manifest.conf"
printf 'P\n' >"$_1174/dumps/p.sql.gz"
printf 'OPENCODE_USER=mg-opencode\n' >"$_1174/install.conf"
cat >"$_1174/stub/id" <<'EOF'
#!/bin/sh
if [ "$1" = "-u" ]; then
    if [ -n "$2" ]; then echo 4711; else echo 0; fi
    exit 0
fi
exit 0
EOF
cat >"$_1174/stub/getent" <<'EOF'
#!/bin/sh
[ "$1" = passwd ] && printf 'mg-opencode:x:4711:4711:mg:/home/mg-fake-1174:/bin/sh\n'
exit 0
EOF
printf '#!/bin/sh\nexit 0\n' >"$_1174/stub/sudo"
printf '#!/bin/sh\nexit 0\n' >"$_1174/stub/ddev"
cat >"$_1174/stub/chown" <<'EOF'
#!/bin/sh
if [ -f "${CHOWN_1174_GATE:-/nonexistent-opk-1174-gate}" ]; then
    sleep 30
fi
exit 0
EOF
chmod 755 "$_1174/stub/id" "$_1174/stub/getent" "$_1174/stub/sudo" \
    "$_1174/stub/ddev" "$_1174/stub/chown"
: >"$_1174/gate"
_1174_rc=0
CHOWN_1174_GATE="$_1174/gate" OPK_INSTALL_CONF="$_1174/install.conf" \
    TMPDIR="$_1174/tmp" PATH="$_1174/stub:$PATH" \
    setsid sh "$BIN_MIG" import "$_1174/dumps" >"$_1174/run.log" 2>&1 &
_1174_pid=$!
_1174_i=0
while [ "$_1174_i" -lt 100 ]; do
    [ -n "$(find "$_1174" -maxdepth 1 -name '.root-stage-import.*' -print -quit 2>/dev/null)" ] && break
    _1174_i=$((_1174_i + 1))
    sleep 0.1
done
sleep 0.5
# The group form spells WITHOUT the `--` separator: dash's kill builtin
# rejects it outright ("Illegal number: -", rc 2 — silently masked by the
# redirect, found 2026-12-27), so the spelled-with--- form degenerated the
# group TERM to the PID-only fallback, whose deferred trap then waited out
# the stub's remaining sleep (~28s of green-path wall time, issue #1241).
kill -TERM "-$_1174_pid" 2>/dev/null ||
    kill -TERM "$_1174_pid" 2>/dev/null || true
wait "$_1174_pid" || _1174_rc=$?
_1174_stage="$(find "$_1174" -maxdepth 1 -name '.root-stage-import.*' -print -quit 2>/dev/null)"
_1174_tmp_left="$(find "$_1174/tmp" -mindepth 1 -print -quit 2>/dev/null)"
if [ "$_1174_rc" -eq 1 ] && [ -z "$_1174_stage" ] && [ -z "$_1174_tmp_left" ]; then
    pass "#1174: SIGTERM mid-republish exits 1 through the trap and strands nothing (stage + staging temps cleaned)"
else
    _1174_diag="$(head -3 "$_1174/run.log" | tr '\n' '|')"
    fail "#1174: SIGTERM arm (rc=$_1174_rc stage=$_1174_stage tmpleft=$_1174_tmp_left out=$_1174_diag)"
fi
# The sweep twin (the export arm's stale-stage line): a planted stale
# stage does not survive a completed import run — and the run's own
# republish stage leaves nothing behind either.
rm -f "${_1174:?}/gate"
mkdir -p "$_1174/.root-stage-import.stale1"
: >"$_1174/.root-stage-import.stale1/leftover"
_1174_rc2=0
OPK_INSTALL_CONF="$_1174/install.conf" TMPDIR="$_1174/tmp" \
    PATH="$_1174/stub:$PATH" \
    sh "$BIN_MIG" import "$_1174/dumps" >"$_1174/sweep.log" 2>&1 ||
    _1174_rc2=$?
_1174_sweep_left="$(find "$_1174" -maxdepth 1 -name '.root-stage-import.*' -print -quit 2>/dev/null)"
_1174_tmp_left2="$(find "$_1174/tmp" -mindepth 1 -print -quit 2>/dev/null)"
if [ "$_1174_rc2" -eq 0 ] && [ -z "$_1174_sweep_left" ] && [ -z "$_1174_tmp_left2" ]; then
    pass "#1174: a completed import run sweeps the planted stale stage and leaves none of its own"
else
    _1174_diag2="$(head -3 "$_1174/sweep.log" | tr '\n' '|')"
    fail "#1174: sweep arm (rc=$_1174_rc2 left=$_1174_sweep_left tmpleft=$_1174_tmp_left2 out=$_1174_diag2)"
fi

# The spelling is LOAD-BEARING under dash (issue #1241): the `--` form
# makes dash's kill refuse the whole invocation, the PID-only fallback
# leaves the stub's sleep standing and the deferred trap pays it — a
# regression mode that is pure latency, invisible to the pins above.
# Needle assembled at runtime so this pin's own lines cannot self-match.
_1241_n1='kill -TERM '
_1241_n2=--
if grep -qF "$_1241_n1$_1241_n2" "$0"; then
    fail "#1241: the SIGTERM leg spells the dash-incompatible -- separator (group TERM degenerates to PID-only)"
else
    pass "#1241: the SIGTERM leg's group kill spells the dash-compatible form"
fi

# $WORK and $ROOTS are registered work_new receivers — the central
# EXIT INT TERM trap in lib/harness.sh collects them on the way out
# (issue #1239); no teardown rm of its own.
suite_done "ddev-migrate tests"
