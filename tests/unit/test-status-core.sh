#!/bin/sh
# Unit tests for sh/status-core.sh (issue #346, wave 1): the status
# report's section functions, sourced from the lib the way status.sh
# sources them — the log.sh pin pattern (source the lib, call the
# function, stub the environment). The full-script behavioral matrix
# stays in test-status.sh (it runs status.sh end to end); this suite
# pins what only the DECOMPOSED shape can pin:
#   - sourcing purity: definitions only, zero top-level side effects
#   - every section entry point + helper is defined by sourcing
#   - the pairing guard (#413, #452): real lib passes, truncated lib dies
#     loud, and both completeness riders (every call the entry makes
#     AND every function the lib defines — comment-stripped,
#     boundary-anchored)
#   - the Management section's --short gating, at function level
#   - the Core section's missing-lib fallback row (git-check absent)
#   - the Leak scan section's three verdict legs against a scratch
#     LIBDIR (hit list, unscannable config, no config)
#   - the Advisories section's missing-binary gate and healthy-binary
#     verdict against a scratch LIBDIR with the real shipped database
#   - the Git heal section (#653 wave 1/#777): the lockout rows'
#     gitdir population (classic dirs, pointer-resolved targets incl.
#     the worktree registration collapse — top-level and the
#     module-level arm #907 c M1 — and their dedup), the drift rows
#     (sticky, group-access, birth-net, config/hooks write legs,
#     symlinked entries), the planted repo-config keys, the
#     worktree arms (layout split, swapped pointer), and the #1202
#     dead-stat arms (the counted unknown rows, via the operand-keyed
#     stat stub)
#   - the Git protection section (#764): the cross-lib call-site
#     guard (missing and partially skewed core), the not-enabled
#     counted warning, the enabled rows (state, deviations with their
#     commands, INFO orphans), stderr capture, mktemp degradation
# Run: sh tests/unit/test-status-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/status-core.sh"
UI_LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
# git-heal-core.sh (#777): the cross-lib resolver the git-heal section
# call-site-guards after — the entry sources it (management/status.sh);
# the function-level harness mirrors that sourcing (GHS_NO_GHC=1
# unsets it for the degrade arm).
GH_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-heal-core.sh"
REPO_FILES="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib"

# Shared harness (issue #394): pass/fail, colors, counters + the work
# registry (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"
WORK="$(work_new)"

# Controlled PATH (the 0.0.46a F2 environment-dependence class; the
# rule lives in tests/AGENTS.md, "Test sandbox (unit suites)"):
# a scratch bin with stubs for the probes whose HOST state would leak
# into rows. Everything else the sections touch (stat on scratch paths,
# getent for absent users) is deterministic on its own.
STUB="$WORK/bin"
mkdir -p "$STUB"
# readlink: the Wrapper row would answer with this host's real
# /usr/local/bin/opencode target on kit-managed hosts, "missing" on CI.
printf '#!/bin/sh\nexit 1\n' >"$STUB/readlink"
chmod +x "$STUB/readlink"

# --- 1. sourcing purity: definitions only, zero side effects ----------------------
# The lib's core contract (#346): sourcing defines functions and nothing
# else — no ui.sh needed, no probes, no output. A top-level probe or
# print sneaking in shows up here as output or a non-zero rc.
_purity_out=$(PATH="$STUB:$PATH" sh -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing status-core.sh runs nothing, prints nothing"
else
    fail "sourcing status-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi

# --- 2. every section entry point + helper is defined by sourcing -----------------
_defs="status_section_core status_section_git_heal status_section_git_protection
status_section_advisories
status_section_projects status_section_backend status_section_ddev
status_section_wsl2 status_section_root_equiv status_section_leak_scan
status_section_management
_st_progress_tee _st_ddev_scan _st_ancestor_grants_x _st_root_blocker
_st_dbdump_gap _st_ddev_basic _st_ddev_share_scan _st_ddev_router_ports
_st_ddev_mkcert_ca _st_ddev_db_dumps _st_ddev_version _st_ddev_win_hosts
_st_gh_free
status_groups_hits status_sock_agent_reachable _st_hookspath_read
status_sudo_verdict status_win_interop_verdict"
# (#590 b F1 residue) _opk_timeout_ok stays unlisted BY DESIGN: the #248
# sibling block below pins it BEHAVIORALLY (sourcing + broken-vs-healthy
# call) — a removal/rename reddens that pin, so it stays off this list.
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
if [ -z "$_missing" ]; then
    pass "all $_ndefs section/helper functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 3. Management section: --short gating at function level ----------------------
# W4's contract (one verdict line means one line): the hints block is
# the section's whole body — false prints it, true prints nothing.
_mgmt_run() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        STATUS_SHORT="$1"
        status_section_management
    ) 2>&1
}
_out=$(_mgmt_run false || true)
if printf '%s' "$_out" | grep -q 'Management (run in a terminal)' &&
    printf '%s' "$_out" | grep -q 'sudo opk config'; then
    pass "management section prints the hints in full mode"
else
    fail "management section full mode broken (out=$_out)"
fi
_out=$(_mgmt_run true || true)
if [ -z "$(printf '%s' "$_out" | grep -v '^ *$')" ]; then
    pass "management section prints nothing under --short"
else
    fail "management section leaks into --short (out=$_out)"
fi

# --- 4. Core section: missing-lib fallback rows at function level -----------------
# The #165/#199 a W3 contract at FUNCTION level: without git_status_row
# defined (neither checkout nor deployed lib delivered it) and without
# sh/update-check.sh at the resolved lib path, BOTH rows must render as
# counted warns naming the broken kit — never a silent drop.
# OPK_UPDATE_CHECK=0 is deliberately set AND ignored: the missing-lib
# arm fires first. Only UNCONDITIONAL rows are asserted — the
# OpenChamber verdict reads this host's real /etc/openchamber state, so
# its row (and with it the counter totals) is environment-dependent on
# kit-managed hosts vs CI (the 0.0.46a F2 class; the row itself is
# pinned host-independently in test-status.sh's verdict matrix).
_core_run() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        VERSION=0.0.0
        KIT_CHANNEL=master
        DEFAULT_USER=""
        OPENCODE_USER=opencode-no-such-user-424242
        OPENCODE_GROUP=opencode
        LIBDIR="$WORK/no-lib"
        OPK_UPDATE_CHECK=0
        export OPK_UPDATE_CHECK
        status_section_core
    ) 2>&1
}
_out=$(_core_run || true)
if printf '%s' "$_out" | grep -q 'kit update.*not checked — kit file sh/update-check.sh missing' &&
    printf '%s' "$_out" | grep -q 'git.*not checked — kit file sh/git-check.sh missing, outdated or unreadable'; then
    pass "core: missing kit libs render their broken-kit warn rows"
else
    fail "core: missing-lib fallback rows broken (out=$(printf '%s' "$_out" | head -4))"
fi

# F21 (#846 sweep pickup, the #842 class): the Sharing row and the
# ddev()-hook rows print the conf-rendered group/default-user names
# through the control-byte strip — a hand-edited conf value cannot
# forge or clear report rows, and the raw bytes must not appear.
# OPENCODE_USER above is the entry's shape-gated value (clean by
# construction); OPENCODE_GROUP / DEFAULT_USER carry the junk here.
_core_run_f21() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        VERSION=0.0.0
        KIT_CHANNEL=master
        DEFAULT_USER="$(printf 'dev\tuser')"
        OPENCODE_USER=opencode-no-such-user-424242
        OPENCODE_GROUP="$(printf 'grp\tname')"
        LIBDIR="$WORK/f21-lib"
        OPK_UPDATE_CHECK=0
        export OPK_UPDATE_CHECK
        status_section_core
        # The DEFAULT_USER twins live in the ddev section's hook row
        # (_st_ddev_basic) — one run, both surfaces.
        status_section_ddev
    ) 2>&1
}
mkdir -p "$WORK/f21-lib/sh"
cp "$REPO_FILES/sh/ddev-terminal.sh" "$WORK/f21-lib/sh/"
_out=$(_core_run_f21 || true)
if printf '%s' "$_out" | grep -qF "group 'grpname' (default user: devuser)" &&
    printf '%s' "$_out" | grep -qF "not checked — home of 'devuser' unresolvable" &&
    ! printf '%s' "$_out" | grep -qF "$(printf 'grp\tname')" &&
    ! printf '%s' "$_out" | grep -qF "$(printf 'dev\tuser')"; then
    pass "core: conf-rendered group/default-user names print stripped (#846 F21, the #1047 row)"
else
    fail "core: F21 strip arm (out=$(printf '%s' "$_out" | grep -E 'Sharing|ddev\(\) hook' | head -2)) (#846 F21)"
fi

# U5 (#992, the F21 shape at the ddev stamp): the conf-derived
# DDEV_VERSION fallback row prints the stamp STRIPPED — a hand-edited
# install.conf value cannot forge report rows on hosts where no ddev
# binary answers. The live-probe twins above it are regex-bounded at
# the source (the install-core probe shape); only the stamp can carry
# junk. Deterministic on every host: a ddev stub shadows the PATH probe
# AND wins the candidate loop's break (command -v hits the stub before
# the literal /usr/local/bin, /usr/bin candidates are ever probed), the
# stub answers empty so the live rows stay empty, and the helper leg is
# dead under the scratch LIBDIR — the fallback row is the only row.
mkdir -p "$WORK/dv-bin" "$WORK/dv-lib" # dv-bin: the ddev stub; dv-lib: no bin/ddev-as-opencode
printf '#!/bin/sh\nexit 1\n' >"$WORK/dv-bin/ddev"
chmod +x "$WORK/dv-bin/ddev"
_dv_run() {
    (
        PATH="$WORK/dv-bin:$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        OPENCODE_USER=opencode-no-such-user-424242
        LIBDIR="$WORK/dv-lib"
        DDEV_VERSION="$(printf '1.2.3\033[31m')"
        _st_ddev_version
    ) 2>&1
}
_out=$(_dv_run || true)
if printf '%s' "$_out" | grep -qF 'ddev version 1.2.3[31m (recorded at install time' &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033')"; then
    pass "ddev section: the conf stamp fallback row prints stripped (#992 U5)"
else
    fail "ddev section: stamp strip arm (out=$(printf '%s' "$_out" | head -2)) (#992 U5)"
fi
# the candidate-loop absolute-value gate (issue #1205, the #1120 family
# shape): only an absolute candidate feeds the loop's [ -x ] probes —
# a relative command -v hit would classify against this process's CWD.
check_live "ddev candidate loop: only an absolute candidate feeds the probe (#1205)" \
    "$LIB" -qF '/*) [ -x "$_st_cand" ] && {'

# --- 4b. Git heal hooks section: state rows + lockout classification (#671) -------
# The section's whole state machine at FUNCTION level, sandboxed via
# GH_GITCONFIG (the documented unit override) + a scratch LIBDIR and
# PROJECTS_CONF: OFF renders the opt-in hint, ON renders the active
# row and mutes the lockout warn, a foreign value names itself, and a
# dev-owned index/HEAD under a heal-off state renders the counted
# lockout warn with its fix hint.
# #1086: the kit-pieces loop names the post-commit carrier too — an
# entry silently dropped from the loop passes the gate on a half kit.
check_live "status-core: the kit-pieces loop names post-commit (#1086)" \
    "$LIB" -qF 'for _st_gh_h in post-merge post-checkout post-rewrite post-index-change post-commit; do'
_ghs_stage() {
    mkdir -p "$WORK/ghs/lib/git-heal/hooks" "$WORK/ghs/devhome" "$WORK/ghs/root"
    cp "$REPO_FILES/git-heal/heal-index-head" "$WORK/ghs/lib/git-heal/"
    cp "$REPO_FILES/git-heal/hooks/post-checkout" "$WORK/ghs/lib/git-heal/hooks/"
    cp "$REPO_FILES/git-heal/hooks/post-commit" "$WORK/ghs/lib/git-heal/hooks/"
    cp "$REPO_FILES/git-heal/hooks/post-index-change" "$WORK/ghs/lib/git-heal/hooks/"
    cp "$REPO_FILES/git-heal/hooks/post-merge" "$WORK/ghs/lib/git-heal/hooks/"
    cp "$REPO_FILES/git-heal/hooks/post-rewrite" "$WORK/ghs/lib/git-heal/hooks/"
    git -C "$WORK/ghs/root" init -q
    : >"$WORK/ghs/root/.git/index"
    : >"$WORK/ghs/root/.git/HEAD"
    # A widened-operand file in the fixture pins the mirror loop's row
    # set (#684 a a10): a dropped/typo'd operand name in status-core's
    # list silently under-reports lockout rows with nothing red.
    : >"$WORK/ghs/root/.git/ORIG_HEAD"
    : >"$WORK/ghs/devhome/.gitconfig"
    # The worktree arm's layout discriminator reads the storage root
    # from install.conf ONLY since #787 a B2 (no env precedence on
    # report surfaces) -- the harness mirrors that contract: the conf
    # carries the scratch storage, GH_STORAGE stays the RESOLVER's
    # seam only (the #777 pointer arms).
    printf 'GITDIR_STORAGE=%s\n' "$WORK/ghs/ptstor" >"$WORK/ghs/install.conf"
    printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"
}
_ghs_run() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # The entry's cross-lib sourcing (#777), mirrored: without the
        # resolver the section's pointer arm degrades (GHS_NO_GHC=1
        # drives that arm).
        if [ "${GHS_NO_GHC:-}" != 1 ]; then
            # shellcheck disable=SC1090
            . "$GH_CORE"
            # The resolver's nomination gate (#777 review a C1) reads
            # the storage root through the documented seam, and the
            # storage value runs through _ghc_root_ok's reader mirror
            # (review b B1/B2) -- the relax seam is the documented
            # unit override for /tmp scratch zones; the e2e arms
            # exercise the real install.conf leg unrelaxed.
            export GH_STORAGE="$WORK/ghs/ptstor" GH_CONF_RELAX=1
        fi
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
        # #851 a C3: the warn-tally pin reads the section's counter —
        # the entry verdict (rc 2 = warnings only) tallies THIS counter,
        # so a row that counts here is a warn the verdict sees. Off by
        # default: the flag is opt-in, no other caller sees the row.
        [ "${GHS_EMIT_TALLY:-0}" = 1 ] &&
            printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1
}
_ghs_stage
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q "git-heal.*OFF — 'sudo opk git-heal on'" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/root/.git/index is $(id -un)-owned — agent git" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/root/.git/ORIG_HEAD is $(id -un)-owned"; then
    pass "git-heal section: OFF state renders the hint + lockout rows incl. a widened operand"
else
    fail "git-heal section: OFF/lockout rows broken (out=$(printf '%s' "$_out" | head -4))"
fi

# Parent-root registration (config.sh "parent of several projects"):
# the lockout enumeration recurses — a nested repo under the conf root
# renders its row (#674 a C3; the literal <root>/.git shape above
# still works, this pins the scan-root shape the on-sweep heals).
mkdir -p "$WORK/ghs/scan/deep/repo"
git -C "$WORK/ghs/scan/deep/repo" init -q
: >"$WORK/ghs/scan/deep/repo/.git/index"
: >"$WORK/ghs/scan/deep/repo/.git/HEAD"
printf '%s\n' "$WORK/ghs/scan" >"$WORK/ghs/projects.conf"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/scan/deep/repo/.git/index is $(id -un)-owned — agent git"; then
    pass "git-heal section: nested repo under a parent-root conf shows its lockout"
else
    fail "git-heal section: recursive lockout row missing (out=$(printf '%s' "$_out" | grep lockout | head -2))"
fi

# --- #777: pointer-file checkouts render lockout rows through the
# RESOLVED storage gitdir — the `opk status` twin of the git-heal sweep
# fix. Before it, a fully adopted host showed the state row and NO
# lockout (the same blindness the issue reports for `opk git-heal
# status`). Fixture: adopted-shape main + worktree pointer + relative
# (submodule-form) pointer under the scan root; the nonexistent-agent
# OPENCODE_USER above makes every present operand render.
mkdir -p "$WORK/ghs/ptstor"
git -C "$WORK/ghs/scan" init -q -b main ptmain
git -C "$WORK/ghs/scan/ptmain" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
mv "$WORK/ghs/scan/ptmain/.git" "$WORK/ghs/ptstor/ptmain.git"
printf 'gitdir: %s\n' "$WORK/ghs/ptstor/ptmain.git" >"$WORK/ghs/scan/ptmain/.git"
git --git-dir="$WORK/ghs/ptstor/ptmain.git" worktree add -q "$WORK/ghs/scan/ptwt" -b ptwb 2>/dev/null
# The .git-named leg (review a C1's accepted second class): a worktree
# of a fresh CLASSIC repo under the scan root collapses onto its main
# .git DIR — accepted with no storage involved (the find already
# lists that dir; the pointer's contribution dedups onto it). The
# deep/repo fixture cannot serve here: its .git/HEAD is truncated on
# purpose (the nested-repo arm's row fixture) and no git op runs
# against it.
git -C "$WORK/ghs/scan" init -q -b main clsmain
git -C "$WORK/ghs/scan/clsmain" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$WORK/ghs/scan/clsmain" worktree add -q "$WORK/ghs/scan/clswt" -b cwb 2>/dev/null
# #907 c M1: a worktree-of-a-submodule registration pointer — the
# on-disk shape of `git worktree add` inside a checked-out submodule
# (probed): gitdir: <stor>/<repo>.git/modules/<sub>/worktrees/<id>.
# It must collapse onto its module gitdir like the top-level form;
# the registration dir itself is free ground (group-writable,
# non-sticky by design) and would render a permanent sticky-missing
# drift row on a healthy host without the arm.
mkdir -p "$WORK/ghs/scan/ptmodwt" "$WORK/ghs/ptstor/ptmain.git/modules/sub"
printf 'gitdir: %s\n' "$WORK/ghs/ptstor/ptmain.git/modules/sub/worktrees/ptmw" \
    >"$WORK/ghs/scan/ptmodwt/.git"
printf '%s\n' "$WORK/ghs/scan" >"$WORK/ghs/projects.conf"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/ptstor/ptmain.git/index is $(id -un)-owned — agent git" &&
    ! printf '%s' "$_out" | grep -qF "$WORK/ghs/ptstor/ptmain.git/worktrees/"; then
    pass "git-heal section: a pointer checkout's lockout rows name the resolved gitdir (#777)"
else
    fail "git-heal section: pointer lockout rows (out=$(printf '%s' "$_out" | grep lockout | head -2)) (#777)"
fi
_ptr_n=$(printf '%s' "$_out" | grep -c "lockout.*$WORK/ghs/ptstor/ptmain.git/index is" || true)
if [ "$_ptr_n" = 1 ]; then
    pass "git-heal section: main and worktree pointers render one deduped row set (#777)"
else
    fail "git-heal section: pointer dedup (rows=$_ptr_n for one operand — 1 expected) (#777)"
fi
# The .git-named leg (review a C1): the classic repo's worktree
# pointer collapses onto the main .git DIR and dedups onto its rows.
_deep_n=$(printf '%s' "$_out" | grep -c "lockout.*$WORK/ghs/scan/clsmain/.git/index is" || true)
if [ "$_deep_n" = 1 ]; then
    pass "git-heal section: a classic worktree pointer dedups onto the main .git dir (review a)"
else
    fail "git-heal section: .git-named leg (rows=$_deep_n for one operand — 1 expected) (review a)"
fi
# #907 c M1: the module-level registration pointer collapses onto its
# module gitdir — the drift row names the MODULE gitdir (unpinned
# fixture dir, so the sticky row fires there and proves the
# enumeration took the collapsed path), and the registration dir
# itself never appears as a checked gitdir.
if printf '%s' "$_out" | grep -qF "$WORK/ghs/ptstor/ptmain.git/modules/sub — sticky bit missing" &&
    ! printf '%s' "$_out" | grep -qF "worktrees/ptmw"; then
    pass "git-heal section: a module-level registration pointer collapses onto its module gitdir (#907 c M1)"
else
    fail "git-heal section: module-level collapse (out=$(printf '%s' "$_out" | grep -E 'modules/sub|ptmw' | head -2)) (#907 c M1)"
fi
# #908 WO3: the NESTED worktree-of-module-in-worktree pointer (a
# worktree created inside a submodule checkout that itself lives in
# an agent worktree) collapses onto the module common gitdir ON
# FREE GROUND — <stor>/<repo>.git/worktrees/w1/modules/S — where
# the pins deliberately never hold. The drift loop's _st_gh_free
# ancestry test must exempt it: entering the drift list would
# render the pins' drift rows on every pass (the gitdir's
# sticky-missing row; classic layouts also the worktree-collection
# row, which is strict-layout-only and never renders for storage
# children — #918 a R1). Positive anchor: the pinned main gitdir's
# rows still render (the section still enumerates — the exemption
# is shape-scoped, never a blindness).
mkdir -p "$WORK/ghs/scan/ptnested" \
    "$WORK/ghs/ptstor/ptmain.git/worktrees/w1/modules/S/worktrees/wt2"
printf 'gitdir: %s\n' \
    "$WORK/ghs/ptstor/ptmain.git/worktrees/w1/modules/S/worktrees/wt2" \
    >"$WORK/ghs/scan/ptnested/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/ptstor/ptmain.git/index is $(id -un)-owned" &&
    ! printf '%s' "$_out" | grep -qF "worktrees/w1/modules/S" &&
    ! printf '%s' "$_out" | grep -qF "wt2"; then
    pass "git-heal section: a pointer onto free-ground module ground renders no drift rows (#908 WO3)"
else
    fail "git-heal section: free-ground exemption (out=$(printf '%s' "$_out" | grep -E 'w1/modules/S|wt2|ptmain.git/index' | head -2)) (#908 WO3)"
fi
# The degrade arm: resolver unavailable (entry's sourcing failed) —
# ONE counted warn row names it, the classic rows still render, and
# the section never dies.
_out=$(GHS_NO_GHC=1 _ghs_run || true)
if printf '%s' "$_out" | grep -qF "pointer-file checkouts not checked — kit file sh/git-heal-core.sh" &&
    printf '%s' "$_out" | grep -qF "missing, outdated or unreadable (fix: sudo opk update)" &&
    printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/scan/deep/repo/.git/index is $(id -un)-owned"; then
    pass "git-heal section: resolver unavailable degrades to a counted warn, classic rows stay (#777)"
else
    fail "git-heal section: resolver-degrade arm (out=$(printf '%s' "$_out" | grep -E 'git-heal|lockout' | head -3)) (#777)"
fi
printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"

# Wholesale-swap detection row (#653 family, #703): with the top-folder
# sticky gone, owner(.git) != owner(project dir) is the cheap
# after-the-fact detector. Discrimination via a stat stub keyed on the
# operand path: the gitdir reads "rogue"-owned, the project dir
# "devuser"-owned — the row must render with both names; the CONTROL
# (real stat, equal owners) renders nothing.
mkdir -p "$WORK/detstub"
cat >"$WORK/detstub/stat" <<'EOF'
#!/bin/sh
_p=$(eval "echo \${$#}")
case "$_p" in
*/.git) printf 'rogue\n' ;;
*) printf 'devuser\n' ;;
esac
EOF
chmod +x "$WORK/detstub/stat"
_out=$(
    (
        PATH="$WORK/detstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q "\.git owner.*$WORK/ghs/root/\.git is rogue-owned while the project dir" &&
    printf '%s' "$_out" | grep -q "is devuser-owned — wholesale .git swap suspected"; then
    pass "git-heal section: owner-mismatch detection row renders (#703)"
else
    fail "git-heal section: detection row missing (#703; out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2))"
fi
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF '.git owner'; then
    fail "git-heal section: equal owners render no detection row (#703 control)"
else
    pass "git-heal section: equal owners render no detection row (#703 control)"
fi

# --- #653 wave 1: heal-drift and planted-content rows -----------------------------
# The drift checks walk the SAME population as the lockout rows (dirs +
# resolved pointer targets) and report divergence from the healed
# contract: sticky gitdir, dev-owned config/hooks, no group write, no
# extended ACLs. Arms below use a DEDICATED fixture repo (the shared
# ghs/root would couple arms) with explicit modes — the ambient umask
# decides git's defaults (002 here, 022 on CI), so every asserted state
# is chmod'd, never inherited. The healed control probes ACL-freedom
# of the scratch itself (measured 2026-11-25: clean, no default ACLs
# ride work_new dirs).
mkdir -p "$WORK/ghs/drift/clone"
git -C "$WORK/ghs/drift/clone" init -q -b main
_ghd_reset() {
    # Healed shape: sticky gitdir, 644 config, 755 hooks, clean content.
    chmod +t "$WORK/ghs/drift/clone/.git"
    chmod 644 "$WORK/ghs/drift/clone/.git/config"
    chmod 755 "$WORK/ghs/drift/clone/.git/hooks"
    rm -f "${WORK:?}/ghs/drift/clone/.git/hooks/pre-commit"
}
printf '%s\n' "$WORK/ghs/drift" >"$WORK/ghs/projects.conf"
# Fresh-clone arm: git init leaves no sticky bit — the row must name
# the gitdir and the re-apply path.
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git — sticky bit missing on the gitdir" &&
    printf '%s' "$_out" | grep -qF "'sudo opk update --refresh' / 'opk config refresh'"; then
    pass "git-heal section: fresh clone renders the sticky-drift row (#653 W1)"
else
    fail "git-heal section: sticky-drift row missing (#653 W1; out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2))"
fi
_ghd_reset
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "sticky bit missing"; then
    fail "git-heal section: healed gitdir renders no sticky row (#653 W1 control)"
else
    pass "git-heal section: healed gitdir renders no sticky row (#653 W1 control)"
fi
# Group-write arms: config 664 / hooks 775 re-grant what the heal pins
# away — one row per entry, the reason inline.
chmod 664 "$WORK/ghs/drift/clone/.git/config"
chmod 775 "$WORK/ghs/drift/clone/.git/hooks"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git/config — group-writable" &&
    printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git/hooks — group-writable"; then
    pass "git-heal section: group-writable config/hooks render drift rows (#653 W1)"
else
    fail "git-heal section: group-write rows missing (#653 W1; out=$(printf '%s' "$_out" | grep -E 'config —|hooks —' | head -2))"
fi
# Planted-content arm: one non-sample entry in hooks (the hookwarn
# semantics — entries, not executables).
_ghd_reset
: >"$WORK/ghs/drift/clone/.git/hooks/pre-commit"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "1 non-sample entries in $WORK/ghs/drift/clone/.git/hooks" &&
    printf '%s' "$_out" | grep -qF 'that git call uses .git/hooks;' &&
    printf '%s' "$_out" | grep -qF 'survives the heal'; then
    pass "git-heal section: planted non-sample hook renders its row (#653 W1)"
else
    fail "git-heal section: planted row missing (#653 W1; out=$(printf '%s' "$_out" | grep -F 'non-sample' | head -2))"
fi
# a A1: the count is TYPE-based (`-printf '%y\n'`) — a newline inside
# a planted entry's NAME cannot inflate it (the -print form counted one
# such file as 2, probed in round a). The newline is built via the
# variable idiom (a bare $(printf '\n') is empty — command substitution
# strips trailing newlines); the fixture self-check guards the
# embedding, so the arm cannot pass vacuously on a broken newline.
_ghd_reset
_NL=$(printf '\nX')
_NL=${_NL%X}
: >"$WORK/ghs/drift/clone/.git/hooks/evil${_NL}hook"
if [ -f "$WORK/ghs/drift/clone/.git/hooks/evil${_NL}hook" ] &&
    [ ! -f "$WORK/ghs/drift/clone/.git/hooks/evilhook" ]; then
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "1 non-sample entries in $WORK/ghs/drift/clone/.git/hooks"; then
        pass "git-heal section: a newline-named entry counts as one (#785 a A1)"
    else
        fail "git-heal section: newline-name count (out=$(printf '%s' "$_out" | grep -F 'non-sample' | head -1)) (#785 a A1)"
    fi
else
    fail "git-heal section: newline fixture did not embed (#785 a A1)"
fi
rm -f "${WORK:?}/ghs/drift/clone/.git/hooks/evil${_NL}hook"
# Healed control (full): sticky, pinned modes, clean content — none of
# the row texts render. Absence greps the three row texts, not the
# 'heal drift' key: the getfacl DEGRADE row shares the key and would
# false-red the control on hosts without the acl tools.
_ghd_reset
_out=$(_ghs_run || true)
if ! printf '%s' "$_out" | grep -qF 'sticky bit missing' &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries' &&
    ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
    pass "git-heal section: the fully-healed fixture renders no drift/planted rows (#653 W1 control)"
else
    fail "git-heal section: healed control fired (#653 W1; out=$(printf '%s' "$_out" | grep -E 'heal drift|planted' | head -3))"
fi
# #912 (the detector-probe false-clean class, the doctor twin): the
# planted probe kept find's stderr suppressed and piped the count
# through wc, so a find that could not run (unreadable or vanished
# hooks dir) yielded 0 and the row silently skipped. A PATH stub
# failing ONLY on the fixture hooks operand forces that death through
# the intended arm; the run must render the skip row with find's own
# cause, never a planted row. (The probe's mktemp-degradation arm is
# unreachable here — the section's list mktemps abort first — and
# stays unpinned, recorded as the accepted residual.)
_912_find="$(command -v find)"
mkdir -p "$WORK/ghs/findfail912"
cat >"$WORK/ghs/findfail912/find" <<EOF
#!/bin/sh
[ "\$1" = "$WORK/ghs/drift/clone/.git/hooks" ] && { echo "find: '\$1': Permission denied" >&2; exit 1; }
exec "$_912_find" "\$@"
EOF
chmod +x "$WORK/ghs/findfail912/find"
# Deliberately a DEGRADED resolver configuration (differs from _ghs_run):
# GH_CORE is sourced WITHOUT the GH_STORAGE/GH_CONF_RELAX seam, so the
# resolver runs storage-refused (deterministic empty, refused) — the
# planted probe is pin-independent of the pointer/storage arms; recorded
# so a reader does not mis-assume the driver's seams.
_ghd_reset
_out=$(
    (
        PATH="$WORK/ghs/findfail912:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "hooks not scanned in $WORK/ghs/drift/clone/.git/hooks — scan failed" &&
    printf '%s' "$_out" | grep -qF 'Permission denied' &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries'; then
    pass "git-heal section: a dead hooks find renders the skip row, not a clean zero (#912)"
else
    fail "git-heal section: planted skip row missing (#912; out=$(printf '%s' "$_out" | grep -F 'planted' | head -2))"
fi
# (#1099 b D2) the rc is the second discriminator: a signal-killed find
# dies nonzero WITHOUT writing any stderr — the side file stays empty
# and the skip row must render anyway (the pre-#1099-b shape read the
# empty side file as a clean zero).
_912_find="$(command -v find)"
mkdir -p "$WORK/ghs/silent912"
cat >"$WORK/ghs/silent912/find" <<EOF
#!/bin/sh
[ "\$1" = "$WORK/ghs/drift/clone/.git/hooks" ] && exit 1
exec "$_912_find" "\$@"
EOF
chmod +x "$WORK/ghs/silent912/find"
_ghd_reset
_out=$(
    (
        PATH="$WORK/ghs/silent912:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "hooks not scanned in $WORK/ghs/drift/clone/.git/hooks — scan failed" &&
    ! printf '%s' "$_out" | grep -qF 'non-sample entries'; then
    pass "git-heal section: a silent (no-stderr) find death renders the skip row (#1099 b D2)"
else
    fail "git-heal section: silent-death skip row missing (#1099 b D2; out=$(printf '%s' "$_out" | grep -F 'planted' | head -2))"
fi
# Owner-mismatch arm: a FORMAT-AWARE stat stub (the detstub twin keys
# on the last arg only and would corrupt the %A legs). %A on the
# gitdir reports the healed sticky shape (the sticky row stays quiet —
# the owner row is the arm), %U on config a foreign owner, everything
# else the real user (lockout rows keep rendering; the wholesale-swap
# row stays quiet — both owners read as the invoking user).
mkdir -p "$WORK/ghs/driftstub"
cat >"$WORK/ghs/driftstub/stat" <<'EOF'
#!/bin/sh
case "$2" in
%A)
    case "$3" in
    */.git) printf 'drwxrws--T\n' ;;
    *) printf -- '---\n' ;;
    esac
    ;;
%U)
    case "$3" in
    */.git/config) printf 'rogue\n' ;;
    *) printf '%s\n' "$(id -un)" ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/ghs/driftstub/stat"
_out=$(
    (
        PATH="$WORK/ghs/driftstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git/config — rogue-owned (not $(id -un))" &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "git-heal section: foreign config owner renders the drift row, sticky stays quiet (#653 W1)"
else
    fail "git-heal section: owner arm (out=$(printf '%s' "$_out" | grep -E 'heal drift' | head -2)) (#653 W1)"
fi
# ACL arm (tool-gated): a named ACL entry on config is the re-grant
# the heal strips. setfacl's mask makes the group-write leg fire TOO
# (the mask IS the effective group perms in %A) — the pin asserts the
# ACL fragment; the combined row is the honest report.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ghd_reset
    setfacl -m "u:$(id -un):rw" "$WORK/ghs/drift/clone/.git/config"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git/config — group-writable, extended ACLs present"; then
        pass "git-heal section: an extended ACL on config renders its drift fragment (#653 W1)"
    else
        fail "git-heal section: ACL arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#653 W1)"
    fi
    setfacl -b "$WORK/ghs/drift/clone/.git/config"
else
    echo "skip: acl tools unavailable — the #653 W1 ACL arm did not run"
fi
# #836 masked-ACL arm (tool-gated): entries WITHOUT effective write
# (mask r--) are the state the default-ACL birth net re-adds on every
# config rewrite — NOT drift, the row stays quiet. The setfacl birth
# then chmod 644 mirrors git's mode-preserving rewrite (the mask
# re-pins to the old group bits while the entries survive); the
# fixture self-check guards the embedding so the arm cannot pass
# vacuously on a stripped file.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ghd_reset
    setfacl -m "u:$(id -un):rw" "$WORK/ghs/drift/clone/.git/config"
    chmod 644 "$WORK/ghs/drift/clone/.git/config"
    if getfacl --omit-header -p "$WORK/ghs/drift/clone/.git/config" 2>/dev/null |
        grep -qF "user:$(id -un):"; then
        _out=$(_ghs_run || true)
        if ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
            pass "git-heal section: masked ACL entries alone render no drift row (#836)"
        else
            fail "git-heal section: masked-ACL arm fired (out=$(printf '%s' "$_out" | grep -E 'config —|hooks —' | head -1)) (#836)"
        fi
    else
        fail "git-heal section: masked-ACL fixture did not embed entries (#836)"
    fi
    setfacl -b "$WORK/ghs/drift/clone/.git/config"
else
    echo "skip: acl tools unavailable — the #836 masked-ACL arm did not run"
fi
# #836 birth-net arm (tool-gated; flipped by #840): default ACLs on
# the gitdir root render the PRESENCE row — the designed norm since
# the heal arms them — stable, the gitdir root's defaults never
# change between passes — while the warn band stays quiet for the
# same fixture (the healed control's absence grep rebased: the info
# row's key is not 'heal drift').
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ghd_reset
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/ghs/drift/clone/.git"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git — default ACLs present (the birth net is active, the designed norm)" &&
        ! printf '%s' "$_out" | grep -qE '\.git/(config|hooks) — '; then
        pass "git-heal section: gitdir default ACLs render the birth-net norm row, not drift (#836/#840)"
    else
        fail "git-heal section: birth-net arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -1)) (#836/#840)"
    fi
    setfacl -b "$WORK/ghs/drift/clone/.git"
else
    echo "skip: acl tools unavailable — the #836 birth-net arm did not run"
fi
# #840 absence arm (tool-gated): a gitdir whose defaults were stripped
# (or never armed) renders the MISSING row — a real anomaly signal
# now that the heal contract arms the net; warn-class, it names the
# re-arm path. The fixture: the same clone with any defaults stripped
# (setfacl -b strips defaults too, measured #836 — a fresh scratch
# clone carries none, the strip keeps the state explicit).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ghd_reset
    setfacl -b "$WORK/ghs/drift/clone/.git"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git — default ACLs MISSING (the birth net is off)" &&
        printf '%s' "$_out" | grep -qF 'raw terminal umask' &&
        printf '%s' "$_out" | grep -qF 'a bare update re-heals' &&
        ! printf '%s' "$_out" | grep -qF 'default ACLs present'; then
        pass "git-heal section: a stripped net renders the MISSING row, the anomaly signal (#840)"
    else
        fail "git-heal section: birth-net absence arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -2)) (#840)"
    fi
    # the absence row is a COUNTED warn (#851 a C3): the differential —
    # the same fixture with the net armed vs stripped — the stripped
    # run's tally must exceed the armed run's by the MISSING row; a
    # flip to ui_kv leaves both tallies equal (delta 0 = red).
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/ghs/drift/clone/.git"
    _ghs_t_armed=$(GHS_EMIT_TALLY=1 _ghs_run | grep -oE '^tally=[0-9]+$' | grep -oE '[0-9]+$') || _ghs_t_armed=""
    setfacl -b "$WORK/ghs/drift/clone/.git"
    _ghs_t_stripped=$(GHS_EMIT_TALLY=1 _ghs_run | grep -oE '^tally=[0-9]+$' | grep -oE '[0-9]+$') || _ghs_t_stripped=""
    # both captures must exist (#851 b F2): empty on a total emit
    # failure would make the bare defaults green the pass vacuously
    if [ -n "${_ghs_t_armed:-}" ] && [ -n "${_ghs_t_stripped:-}" ] &&
        [ "${_ghs_t_stripped}" -gt "${_ghs_t_armed}" ]; then
        pass "git-heal section: the MISSING row counts as a warn in the tally (#840)"
    else
        fail "git-heal section: absence warn tally (armed=${_ghs_t_armed:-unset} stripped=${_ghs_t_stripped:-unset}) (#840)"
    fi
else
    echo "skip: acl tools unavailable — the #840 birth-net absence arm did not run"
fi
# #839 a F5 strip arm (tool-gated): the birth-net row renders the
# tr-stripped gitdir path — a control byte in an agent-influenced
# path component cannot forge or clear the row (the _st_gh_wkey
# discipline). A TAB is legal in a filename; the fixture copies the
# healed drift repo to a tab-named twin and arms default ACLs there.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _ghd_reset
    _ghtab="$WORK/ghs/drift/cl$(printf '\t')one2"
    cp -a "$WORK/ghs/drift/clone" "$_ghtab"
    setfacl -d -m "g:$(id -gn):rwx" "$_ghtab/.git"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone2/.git — default ACLs present" &&
        ! printf '%s' "$_out" | grep -qF "$_ghtab/.git — default ACLs"; then
        pass "git-heal section: the birth-net row renders the control-byte-stripped path (#839 a F5)"
    else
        fail "git-heal section: birth-net strip arm (out=$(printf '%s' "$_out" | grep -F 'default ACLs' | head -2)) (#839 a F5)"
    fi
    rm -rf "${_ghtab:?}"
else
    echo "skip: acl tools unavailable — the #839 a F5 birth-net strip arm did not run"
fi
# #846 sweep strip arm: the drift loop and the lockout loop render the
# tr-stripped gitdir path too (the F5 twin shape, extended from the
# birth-net row to the whole section). A TAB is legal in a filename;
# the fixture twins the drift repo under a tab-named copy — the strip
# renders it as its tab-less sibling name, the raw path must not reach
# the rows. State is OFF here (the global gitconfig is untouched until
# the ON arms further down), so the lockout rows render the warn form.
_ghd_reset
chmod -t "$WORK/ghs/drift/clone/.git"
_ghstab="$WORK/ghs/drift/cl$(printf '\t')one4"
cp -a "$WORK/ghs/drift/clone" "$_ghstab"
# git init stages no index — the lockout rows are existence-gated per
# file, so the twin (and its rows) need one (the #684 a a10 idiom).
: >"$_ghstab/.git/index"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone4/.git — sticky bit missing on the gitdir" &&
    ! printf '%s' "$_out" | grep -qF "$_ghstab/.git — sticky" &&
    printf '%s' "$_out" | grep -q "lockout.*drift/clone4/.git/index is $(id -un)-owned" &&
    ! printf '%s' "$_out" | grep -qF "$_ghstab/.git/index is"; then
    pass "git-heal section: drift + lockout rows render the control-byte-stripped path (#846)"
else
    fail "git-heal section: #846 strip arm (out=$(printf '%s' "$_out" | grep -E 'sticky|lockout' | head -3)) (#846)"
fi
_ghd_reset
rm -rf "${_ghstab:?}"
# A1 (#870 a): the drift why-texts print the conf-derived developer
# name STRIPPED — a junk DEFAULT_USER reaches the value column only
# through the show sibling (the ownership compares keep the raw
# value; with the junk name every owner leg fires, so the healed
# drift fixture suffices). The junk name forces the UNKNOWN state
# (getent miss — the hooksPath read never happens); the drift loops
# are state-independent and the lockout loop's FIRING too, but its
# row WORDING varies with state (transient vs blocked) — the asserts
# key on the drift why-texts (#870 b T-1, #870 c R1).
_ghs_run_dujunk() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        . "$GH_CORE"
        export GH_STORAGE="$WORK/ghs/ptstor" GH_CONF_RELAX=1
        DEFAULT_USER="$(printf 'dev\tjunk')"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1
}
_ghd_reset
_out=$(_ghs_run_dujunk || true)
if printf '%s' "$_out" | grep -qF "(not devjunk)" &&
    ! printf '%s' "$_out" | grep -qF "$(printf 'dev\tjunk')"; then
    pass "git-heal section: drift why-texts print the control-byte-stripped conf name (#870 a A1)"
else
    fail "git-heal section: A1 why-text strip arm (out=$(printf '%s' "$_out" | grep -F 'not dev' | head -2)) (#870 a A1)"
fi
# A6 (#870 a): the scan helper's skip row prints the conf-line label
# and root STRIPPED — a TAB-named unreadable root reaches the row only
# through the show siblings (the find operand keeps the raw root).
# Root-hermetic guard like the git-heal-core find-notice arm: root
# reads through the 000 dir, the skip row never fires there.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/scan6/x$(printf '\t')y"
    chmod 000 "$WORK/scan6/x$(printf '\t')y"
    _out=$(
        (
            PATH="$STUB:$PATH"
            export PATH NO_COLOR=1
            . "$UI_LIB"
            . "$LIB"
            _st_ddev_scan "ddev share: scanning $WORK/scan6/x$(printf '\t')y" \
                "$WORK/scan6/x$(printf '\t')y" "$WORK/scan6-out"
        ) 2>&1 || true
    )
    if printf '%s' "$_out" | grep -qF "root unreadable for this caller: $WORK/scan6/xy" &&
        ! printf '%s' "$_out" | grep -qF "$(printf 'x\ty')"; then
        pass "ddev share: the scan skip row renders the control-byte-stripped label and root (#870 a A6)"
    else
        fail "ddev share: A6 scan strip arm (out=$(printf '%s' "$_out" | head -2)) (#870 a A6)"
    fi
    rm -rf "${WORK:?}/scan6"
else
    echo "  pin skipped: A6 scan strip arm needs a non-root uid (root reads through 000) (#870 a A6)"
fi
# A9 (#870 a): source pins for the two F21 strip siblings the F21
# behavioral arm does not reach (the uid-0 and active-hook rows) —
# dropping either strip must fail loud.
check_live "ddev() hook uid-0 row prints the stripped conf name (#870 a A9)" \
    "$LIB" -qF "developer '\$_st_du_show' has uid 0"
check_live "ddev() hook active row prints the stripped rc path (#870 a A9)" \
    "$LIB" -qF 'active — $_st_hooked_show'
# #836 mechanism pins (tool-gated; both surfaces rest on these — the
# doctor twin pins its own rendering, the mechanism once): (1) POSIX —
# a default ACL is a per-directory umask override, births under a
# defaulted dir at umask 022 stay group-writable; (2) git — the
# config rewrite under a defaulted gitdir inherits entries on the
# lock-file birth and git's mode-preserving chmod re-pins the mask to
# the old group bits (644 stays 644, entries present). The rendering
# of state (2) as no-drift is the masked arm above.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    mkdir -p "$WORK/ghs/birth"
    setfacl -d -m "g:$(id -gn):rwx" "$WORK/ghs/birth"
    (
        umask 022
        mkdir "$WORK/ghs/birth/n1"
    )
    (
        umask 022
        mkdir "$WORK/ghs/birthctl"
    )
    if [ "$(stat -c %A "$WORK/ghs/birth/n1")" = 'drwxrwxr-x' ] &&
        [ "$(stat -c %A "$WORK/ghs/birthctl")" = 'drwxr-xr-x' ]; then
        pass "git-heal section: a default ACL overrides the umask at birth (POSIX) (#836)"
    else
        fail "git-heal section: umask-override mechanism (net=$(stat -c %A "$WORK/ghs/birth/n1") ctl=$(stat -c %A "$WORK/ghs/birthctl")) (#836)"
    fi
    git -C "$WORK/ghs/birth" init -q -b main netrepo
    chmod 644 "$WORK/ghs/birth/netrepo/.git/config"
    setfacl -b "$WORK/ghs/birth/netrepo/.git/config"
    git -C "$WORK/ghs/birth/netrepo" config probe.key v1
    if [ "$(stat -c %A "$WORK/ghs/birth/netrepo/.git/config")" = '-rw-r--r--' ] &&
        getfacl --omit-header -p "$WORK/ghs/birth/netrepo/.git/config" 2>/dev/null |
        grep -q '^group:[^:]'; then
        pass "git-heal section: a git config rewrite preserves 644 and re-imports masked entries (#836)"
    else
        fail "git-heal section: git-rewrite mechanism (mode=$(stat -c %A "$WORK/ghs/birth/netrepo/.git/config"); acl=$(getfacl --omit-header -p "$WORK/ghs/birth/netrepo/.git/config" 2>/dev/null | grep -c '^group:[^:]'))) (#836)"
    fi
else
    echo "skip: acl tools unavailable — the #836 mechanism arms did not run"
fi
# #836 other-write leg: the effectively-writable key covers
# other-write too (position 9 of stat %A) — a 646 config is drift
# even with the group leg quiet.
_ghd_reset
chmod 646 "$WORK/ghs/drift/clone/.git/config"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/drift/clone/.git/config — other-writable" &&
    ! printf '%s' "$_out" | grep -qF 'group-writable'; then
    pass "git-heal section: other-writable config renders its drift row, group leg quiet (#836)"
else
    fail "git-heal section: other-write arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#836)"
fi
# #839 a F2: a combined group+other write names BOTH grants — two
# case blocks (POSIX case runs the first match only; one block would
# swallow the other-write leg on 666-class modes).
_ghd_reset
chmod 666 "$WORK/ghs/drift/clone/.git/config"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF 'config — group-writable, other-writable'; then
    pass "git-heal section: a 666 config names group and other write (combined shape) (#839 a F2)"
else
    fail "git-heal section: combined-write arm (out=$(printf '%s' "$_out" | grep -F 'config —' | head -1)) (#839 a F2)"
fi
# #839 a F1: the drift hint names the remedy that actually repairs —
# '--refresh' (bare update is stamp-gated; storage re-heals on every
# bare update, the classic re-pin does not).
_ghd_reset
chmod 664 "$WORK/ghs/drift/clone/.git/config"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "'sudo opk update --refresh'; bare 'sudo opk update' re-heals"; then
    pass "git-heal section: the drift hint names --refresh, bare update as storage-only (#839 a F1)"
else
    fail "git-heal section: drift-hint arm (out=$(printf '%s' "$_out" | grep -F 're-apply' | head -2)) (#839 a F1)"
fi
# getfacl-missing degrade arm (restricted PATH, the controlled-PATH
# rule): the ACL leg degrades to ONE counted warn row while the other
# checks keep rendering — never a silently skipped check.
mkdir -p "$WORK/ghs/nogfacl"
# A listed tool missing from the host shrinks the stub (never an empty
# ln source, never a set -e setup abort, #955). Absence is rare —
# probed 2026-12-06: Alpine 3.12/3.20 and debian-slim all carry getent
# — and the getent consumers are rc-blind (getent | cut pipelines, the
# product tolerates the miss), so the shrink degrades rows instead of
# dying; the rest are POSIX-baseline, the guard costs nothing on full
# hosts.
# The list is one variable on purpose: the stub loop and the symlink
# pins below iterate the SAME set, so they can never drift apart
# (#1209 b C1). Its contents: the git-heal section's runtime external
# set minus getfacl (the one leg this arm means to take away —
# status is display-only, so the section's inline cleanup rm's dying
# rc 127 on a stub without rm were the #1152 leak: 8 files per run —
# the sticky-drift raw/list/det trio with content, the planted-hooks
# out/err pair, the comment-only drive's three empty receivers). Every
# other external stays present, or further rows silently drop
# (dirname/awk/paste/realpath were missing before #1152's stub widen —
# the owner-mismatch, repo-keys and pointer-resolve legs all lost;
# tail rides the storage-leg reader _ghc_key through the cross-lib
# helpers, #1209 b C1). id is NOT a section external: the drive
# harness's own DEFAULT_USER resolution below calls it inside the
# restricted subshells, so the stub must carry it.
# Derivation (per round, re-enumerated on every edit of this list):
# dictionary scan over status_section_git_heal (status-core.sh 539-1358,
# comments stripped) UNION the git-heal-core helpers it actually
# reaches (_ghc_key, _ghc_pt_target, _ghc_root_ok, and transitively
# _ghc_agentuser) UNION status-core's own _st_gh_free and
# _st_hookspath_read UNION the drive harness's own id call.
_ghd_tools="stat find git getent cut grep wc mktemp sort rm tr head \
sed tail awk paste dirname realpath id"
for _ghd_b in $_ghd_tools; do
    command -v "$_ghd_b" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_ghd_b")" "$WORK/ghs/nogfacl/$_ghd_b"
done
# The stub dir itself is pinned per tool — CONDITIONALLY, mirroring the
# loop's #955 shrink: a tool the host lacks shrinks the stub by design,
# and pinning it unconditionally would false-red the suite on
# distroless images (#1209 b R3). On hosts that carry the tool, a drop
# from the list above leaves no symlink here and reds below,
# behaviorally, wrap-immune.
for _s2t in $_ghd_tools; do
    if command -v "$_s2t" >/dev/null 2>&1; then
        check "nogfacl stub symlinks $_s2t (#1209 a S2)" test -e "$WORK/ghs/nogfacl/$_s2t"
    fi
done
# The WIDENED set (the #1152/#1209 additions) is pinned at the source,
# host-independent -- the behavioral pins above shrink with the host
# (#955), so a widened tool silently dropped from _ghd_tools would
# otherwise red nothing (#1209 b C1 class, twice). The base dozen rides
# the derivation comment's re-enumeration duty instead. Split needle:
# no single source line may carry the contiguous bytes this greps for
# except the list itself (self-match trap). If the list grows and
# shfmt rewraps it, extend the needle halves -- the red is the
# reminder.
_s2_needle="sed tail awk paste"
check_live "nogfacl stub list carries the widened externals (#1209 b C1)" \
    "$SCRIPT_DIR/test-status-core.sh" -qF "${_s2_needle} dirname realpath id"
chmod -t "$WORK/ghs/drift/clone/.git"
_out=$(
    (
        PATH="$WORK/ghs/nogfacl:$STUB"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        # Hermetic storage leg (#1209 b C1): the conf is a fixture, so
        # _ghc_key's value never depends on the host. Pre-fix the drive
        # ran the reader with INSTALL_CONF unset (empty operand, empty
        # value) -- this assignment is hermeticity insurance; the
        # storage leg's actual fix was +tail in the stub list above
        # (the per-call "tail: not found" noise line is gone).
        INSTALL_CONF="$WORK/ghs/install.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF 'heal drift ACLs not checked — getfacl unavailable' &&
    printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "git-heal section: missing getfacl degrades the ACL leg loudly, checks survive (#653 W1)"
else
    fail "git-heal section: getfacl-degrade arm (out=$(printf '%s' "$_out" | head -3)) (#653 W1)"
fi
# a A3: the degrade row needs a POPULATION — a comment-only projects.conf
# leaves nothing the ACL leg could check, and the row must not render
# (the doctor twin gates the same row on a gitdir existing). Same
# restricted PATH as the arm above; the conf is comment-only.
printf '# no roots registered\n' >"$WORK/ghs/projects.conf"
_out=$(
    (
        PATH="$WORK/ghs/nogfacl:$STUB"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        INSTALL_CONF="$WORK/ghs/install.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if ! printf '%s' "$_out" | grep -qF 'heal drift ACLs not checked — getfacl unavailable'; then
    pass "git-heal section: an empty population renders no getfacl-degrade row (#785 a A3)"
else
    fail "git-heal section: degrade row fired over an empty population (#785 a A3)"
fi
# Pointer-target arm: drift rows name the RESOLVED storage gitdir (the
# #777 twin — before it, adopted hosts showed state and nothing else).
printf '%s\n' "$WORK/ghs/scan" >"$WORK/ghs/projects.conf"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/ptstor/ptmain.git — sticky bit missing on the gitdir"; then
    pass "git-heal section: a pointer checkout's drift rows name the resolved gitdir (#653 W1)"
else
    fail "git-heal section: pointer drift rows (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W1)"
fi
printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"

# --- #653 wave 2: group/setgid leg, repo-config keys, worktree arms ---------------
# Dedicated fixture (the drift/clone repo has no worktrees): a classic
# repo with ONE real worktree, explicit modes everywhere (the ambient
# umask decides git's defaults: 002 here, 022 on CI). The reset heals
# the full W2 contract: 3770 gitdir, 644 config, 755 hooks, 3770
# worktrees collection, 644 registration pointer files, and the reg
# files' CONTENT restored from pristine copies (the arms tamper content
# — mode-only resets would keep the tamper).
mkdir -p "$WORK/ghs/wt2"
git -C "$WORK/ghs/wt2" init -q -b main repo
git -C "$WORK/ghs/wt2/repo" -c user.email=t@e -c user.name=t commit -q --allow-empty -m x
git -C "$WORK/ghs/wt2/repo" worktree add -q "$WORK/ghs/wt2/awt" -b awtb 2>/dev/null
mkdir -p "$WORK/ghs/wt2/regkeep"
cp "$WORK/ghs/wt2/repo/.git/worktrees/awt/commondir" "$WORK/ghs/wt2/regkeep/"
cp "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir" "$WORK/ghs/wt2/regkeep/"
_wt2_reset() {
    chmod 3770 "$WORK/ghs/wt2/repo/.git"
    chmod 644 "$WORK/ghs/wt2/repo/.git/config"
    chmod 755 "$WORK/ghs/wt2/repo/.git/hooks"
    chmod 3770 "$WORK/ghs/wt2/repo/.git/worktrees"
    cp "$WORK/ghs/wt2/regkeep/commondir" "$WORK/ghs/wt2/repo/.git/worktrees/awt/commondir"
    cp "$WORK/ghs/wt2/regkeep/gitdir" "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
    chmod 644 "$WORK/ghs/wt2/repo/.git/worktrees/awt/commondir" \
        "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
    rm -f "${WORK:?}/ghs/wt2/repo/.git/hooks/pre-commit"
    git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" \
        --unset-all core.fsmonitor 2>/dev/null || true
    git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" \
        --unset-all core.editor 2>/dev/null || true
    git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" \
        --unset-all core.pager 2>/dev/null || true
}
printf '%s\n' "$WORK/ghs/wt2" >"$WORK/ghs/projects.conf"
# Group-access/setgid leg (the #785 fold): a 1700 tamper keeps the
# sticky bit and kills the group leg — exactly the shape that stayed
# quiet on every surface in wave 1. Measured: numeric chmod preserves
# a directory's setgid, so chmod 1700 renders drwx--S--T (the S arm);
# the second arm strips setgid symbolically for the true '---' shape.
_wt2_reset
chmod 1700 "$WORK/ghs/wt2/repo/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git — group access/setgid missing on the gitdir" &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir'; then
    pass "git-heal section: a 1700 gitdir renders the group-access row, sticky stays quiet (#653 W2)"
else
    fail "git-heal section: group leg 1700 arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
_wt2_reset
chmod g-rwx,g-s "$WORK/ghs/wt2/repo/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git — group access/setgid missing on the gitdir" &&
    [ "$(stat -c %A "$WORK/ghs/wt2/repo/.git")" = 'drwx-----T' ]; then
    pass "git-heal section: the fully-stripped group leg renders the row too (--- arm) (#653 W2)"
else
    fail "git-heal section: group leg --- shape (mode=$(stat -c %A "$WORK/ghs/wt2/repo/.git"); out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
# Plain-x discrimination: a fresh 755 clone (group-x, no setgid) keeps
# the group leg quiet — its drift is the sticky row's (one invariant
# per row; the [xs] key, never plain setgid-purity).
_wt2_reset
chmod 755 "$WORK/ghs/wt2/repo/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir' &&
    ! printf '%s' "$_out" | grep -qF 'group access/setgid'; then
    pass "git-heal section: a 755 clone fires the sticky row only, never the group row (#653 W2)"
else
    fail "git-heal section: group leg 755 arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#653 W2)"
fi
# Suspicious repo-config keys: planted core.* keys at repo scope
# render ONE row per gitdir naming the keys.
_wt2_reset
git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" core.fsmonitor /usr/bin/false
git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" core.editor nano
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "suspicious repo-config keys in $WORK/ghs/wt2/repo/.git/config:" &&
    printf '%s' "$_out" | grep -qF 'core.fsmonitor,core.editor'; then
    pass "git-heal section: planted repo-config keys render their row (#653 W2)"
else
    fail "git-heal section: repo-keys arm (out=$(printf '%s' "$_out" | grep -F 'repo keys' | head -2)) (#653 W2)"
fi
# Value-injection arm: crafted VALUES (escape byte, multi-line) never
# reach the row — only the awk-filtered key names render (the
# _gp_rowkey class; a raw value could forge or clear report rows).
git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" \
    core.editor "$(printf 'ev\033[31mil')"
printf '[core]\n\tpager = line1\\\n\tline2\n' >>"$WORK/ghs/wt2/repo/.git/config"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF 'core.fsmonitor,core.editor,core.pager' &&
    ! printf '%s' "$_out" | grep -qF 'line2' &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033[31m')"; then
    pass "git-heal section: repo-key row carries key names only, never values (#653 W2)"
else
    fail "git-heal section: repo-keys injection arm (out=$(printf '%s' "$_out" | grep -F 'repo keys' | head -2)) (#653 W2)"
fi
# Symlinked-config skip arm: a planted symlink fires the wave-1
# symlink row and the key probe NEVER reads through it.
_wt2_reset
mv "$WORK/ghs/wt2/repo/.git/config" "$WORK/ghs/wt2/cfg-real"
printf '[core]\n\tfsmonitor = planted\n' >"$WORK/ghs/wt2/cfg-decoy"
ln -s "$WORK/ghs/wt2/cfg-decoy" "$WORK/ghs/wt2/repo/.git/config"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/config is a symlink" &&
    ! printf '%s' "$_out" | grep -qF 'suspicious repo-config keys'; then
    pass "git-heal section: a symlinked config renders the symlink row, no key read-through (#653 W2)"
else
    fail "git-heal section: symlinked-config arm (out=$(printf '%s' "$_out" | grep -E 'heal drift|repo keys' | head -2)) (#653 W2)"
fi
rm -f "${WORK:?}/ghs/wt2/repo/.git/config"
mv "$WORK/ghs/wt2/cfg-real" "$WORK/ghs/wt2/repo/.git/config"
rm -f "${WORK:?}/ghs/wt2/cfg-decoy"
# Worktree arms: group-write on a registration pointer file (classic
# contract — the storage twin below pins the relaxed side).
_wt2_reset
chmod 664 "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir — group-writable" &&
    printf '%s' "$_out" | grep -qF 'the heal pins them developer-owned 644 under a sticky'; then
    pass "git-heal section: a group-writable registration pointer renders its row (#653 W2)"
else
    fail "git-heal section: worktree group-write arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Other-write on a registration pointer (classic contract): the
# strict legs mirror the entries loop's effective-write legs
# (#839 a F3) — a 646 pointer fires the other-write leg.
_wt2_reset
chmod 646 "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir — other-writable"; then
    pass "git-heal section: an other-writable registration pointer renders its row (#839 a F3)"
else
    fail "git-heal section: worktree other-write arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#839 a F3)"
fi
# Collection sticky arm: the heal pins .git/worktrees sticky so
# developer-owned registrations stay un-replaceable.
_wt2_reset
chmod -t "$WORK/ghs/wt2/repo/.git/worktrees"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees — sticky bit missing on the collection"; then
    pass "git-heal section: a non-sticky worktrees collection renders its row (#653 W2)"
else
    fail "git-heal section: collection sticky arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# --- #1202: the dead-stat arms render counted unknown rows --------------------
# The four status conversions (gitdir verdict legs, the worktrees
# collection, both .git owner legs) each render their own unknown row
# when the probe cannot run — the pre-fix shape folded the death into a
# silent clean. The arms drive the OPERAND-KEYED PATH STUB (the
# pr-01099 drive class: real binary baked absolute, unquoted delimiter,
# every runtime $ escaped): only the marked operand dies, every other
# stat call delegates — deterministic and root-hermetic. The cause line
# carries the (stub) marker so the pin discriminates the intended arm.
_ghs_stat_real="$(command -v stat)"
mkdir -p "$WORK/ghs/dstbin"
cat >"$WORK/ghs/dstbin/stat" <<EOF
#!/bin/sh
if [ "\${GHS_STAT_DEAD:-}" = "1" ] &&
    [ "\$2" = "\${GHS_STAT_DEAD_FMT:-}" ] &&
    [ "\$3" = "\${GHS_STAT_DEAD_PATH:-}" ]; then
    echo "stat: cannot statx '\$3': Permission denied (stub)" >&2
    exit 1
fi
exec "$_ghs_stat_real" "\$@"
EOF
chmod 755 "$WORK/ghs/dstbin/stat"
# The dead-stat drive: the stub in front, the section run in the same
# subshell shape _ghs_run uses (the wtstub drive's bespoke pattern —
# _ghs_run hardcodes PATH and cannot take a prefix).
_ghs_dst_run() {
    (
        PATH="$WORK/ghs/dstbin:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        export GH_STORAGE="$WORK/ghs/ptstor" GH_CONF_RELAX=1
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1
}
# Gitdir verdict legs: %A dies on the standing root fixture — the
# unknown row names the death and the sticky verdict stays silent (the
# fixture is drifted: a live probe would render the sticky row, so the
# absence leg proves the death was observed). The conf names the root
# fixture here and is restored to the W2 block's standing value after
# the root-fixture arms — the pins below read the region's conf state.
printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"
_ghs_rc=0
_out="$(GHS_STAT_DEAD=1 GHS_STAT_DEAD_FMT=%A \
    GHS_STAT_DEAD_PATH="$WORK/ghs/root/.git" _ghs_dst_run)" || _ghs_rc=$?
if [ "$_ghs_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "gitdir mode unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing'; then
    pass "git-heal section: a dead gitdir stat renders the unknown row, verdicts stay silent (#1202)"
else
    fail "git-heal section: gitdir dead-stat arm (out=$(printf '%s' "$_out" | grep -F 'heal drift' | head -2)) (#1202)"
fi
# .git owner gitdir leg: %U dies on the gitdir — the unknown row fires,
# the wholesale-swap row never reads a compared owner pair.
_ghs_rc=0
_out="$(GHS_STAT_DEAD=1 GHS_STAT_DEAD_FMT=%U \
    GHS_STAT_DEAD_PATH="$WORK/ghs/root/.git" _ghs_dst_run)" || _ghs_rc=$?
if [ "$_ghs_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "$WORK/ghs/root/.git — owner unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'wholesale .git swap suspected'; then
    pass "git-heal section: a dead gitdir owner stat renders the unknown row (#1202)"
else
    fail "git-heal section: owner gitdir dead-stat arm (out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2)) (#1202)"
fi
# .git owner project-dir leg: %U dies on the project dir (the gitdir
# probe stays alive) — the project-leg wording fires.
_ghs_rc=0
_out="$(GHS_STAT_DEAD=1 GHS_STAT_DEAD_FMT=%U \
    GHS_STAT_DEAD_PATH="$WORK/ghs/root" _ghs_dst_run)" || _ghs_rc=$?
if [ "$_ghs_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "$WORK/ghs/root/.git — project-dir owner unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)'; then
    pass "git-heal section: a dead project-dir owner stat renders its unknown row (#1202)"
else
    fail "git-heal section: owner project dead-stat arm (out=$(printf '%s' "$_out" | grep -F '.git owner' | head -2)) (#1202)"
fi
# Worktrees collection: %A dies on the non-sticky collection — the
# unknown row fires and the collection verdict stays silent. The conf
# is back on the W2 block's standing value (the fixture parent — the
# walk finds the repo under it), the state the following pins read.
printf '%s\n' "$WORK/ghs/wt2" >"$WORK/ghs/projects.conf"
_wt2_reset
chmod -t "$WORK/ghs/wt2/repo/.git/worktrees"
_ghs_rc=0
_out="$(GHS_STAT_DEAD=1 GHS_STAT_DEAD_FMT=%A \
    GHS_STAT_DEAD_PATH="$WORK/ghs/wt2/repo/.git/worktrees" _ghs_dst_run)" || _ghs_rc=$?
if [ "$_ghs_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "worktrees — sticky state unknown — stat failed" &&
    printf '%s' "$_out" | grep -qF '(stub)' &&
    ! printf '%s' "$_out" | grep -qF 'sticky bit missing on the collection'; then
    pass "git-heal section: a dead collection stat renders the unknown row, verdict stays silent (#1202)"
else
    fail "git-heal section: collection dead-stat arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#1202)"
fi
# Disarmed control: the stub sits in PATH with no arm env — every
# probe delegates, and the drifted collection renders its verdict as
# before (the stub is neutral; the verdict path survives it).
_wt2_reset
chmod -t "$WORK/ghs/wt2/repo/.git/worktrees"
_ghs_rc=0
_out="$(_ghs_dst_run)" || _ghs_rc=$?
if [ "$_ghs_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "sticky bit missing on the collection" &&
    ! printf '%s' "$_out" | grep -qE 'state unknown|mode unknown|owner unknown'; then
    pass "git-heal section: the disarmed stub delegates; verdicts as before (#1202 control)"
else
    fail "git-heal section: dead-stub control (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#1202 control)"
fi
# Owner arm (FORMAT-AWARE stat stub, the driftstub discipline): %U on
# a registration gitdir file answers rogue, everything else the real
# user; %A carries the healed shapes so no mode leg fires.
mkdir -p "$WORK/ghs/wtstub"
cat >"$WORK/ghs/wtstub/stat" <<'EOF'
#!/bin/sh
case "$2" in
%A)
    case "$3" in
    */.git | */.git/worktrees) printf 'drwxrws--T\n' ;;
    *) printf -- '-rw-r--r--\n' ;;
    esac
    ;;
%U)
    case "$3" in
    */worktrees/*/gitdir) printf 'rogue\n' ;;
    *) printf '%s\n' "$(id -un)" ;;
    esac
    ;;
esac
EOF
chmod +x "$WORK/ghs/wtstub/stat"
_wt2_reset
_out=$(
    (
        PATH="$WORK/ghs/wtstub:$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir — rogue-owned (not $(id -un))"; then
    pass "git-heal section: a foreign-owned registration pointer renders its row (#653 W2)"
else
    fail "git-heal section: worktree owner arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Back-reference swap arm: the worktree's .git POINTER FILE (the
# fs-baseline.sh:567-573 agent-writable residual) repointed elsewhere
# mismatches the registration's dev-pinned gitdir reference.
_wt2_reset
printf 'gitdir: %s\n' "$WORK/ghs/wt2/repo/.git" >"$WORK/ghs/wt2/awt/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt — its worktree's .git does not" &&
    printf '%s' "$_out" | grep -qF 'swapped pointer'; then
    pass "git-heal section: a swapped worktree .git pointer renders the back-reference row (#653 W2)"
else
    fail "git-heal section: swap arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
printf 'gitdir: %s\n' "$WORK/ghs/wt2/repo/.git/worktrees/awt" >"$WORK/ghs/wt2/awt/.git"
# Prunable arm: a gone worktree is git's own routine state — a detail
# line, never a counted warn (a warn would make every stale
# registration a status rc-2).
_wt2_reset
mv "$WORK/ghs/wt2/awt/.git" "$WORK/ghs/wt2/awt/.git.orig"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt names a gone worktree (prunable" &&
    printf '%s' "$_out" | grep -qE '^  worktree .*gone worktree' &&
    ! printf '%s' "$_out" | grep -qF "does not"; then
    pass "git-heal section: a prunable registration renders an owning plain row, no warn (#653 W2, #787 a A2)"
else
    fail "git-heal section: prunable arm (out=$(printf '%s' "$_out" | grep 'worktree' | head -2)) (#653 W2, #787 a A2)"
fi
mv "$WORK/ghs/wt2/awt/.git.orig" "$WORK/ghs/wt2/awt/.git"
# Malformed back-reference arm: control bytes in the reg's gitdir
# content are refused by the form gates, never rendered raw.
_wt2_reset
printf 'ev\033[31mil\n' >"$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir — malformed back-reference" &&
    ! printf '%s' "$_out" | grep -qF "$(printf '\033[31m')"; then
    pass "git-heal section: a malformed back-reference renders its row without the payload (#653 W2)"
else
    fail "git-heal section: malformed-ref arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
# Healed control: the full W2 contract renders none of the new rows.
_wt2_reset
_out=$(_ghs_run || true)
if ! printf '%s' "$_out" | grep -qE 'worktree|repo keys|group access/setgid'; then
    pass "git-heal section: the fully-healed W2 fixture renders no new rows (#653 W2 control)"
else
    fail "git-heal section: healed W2 control fired (out=$(printf '%s' "$_out" | grep -E 'worktree|repo keys|group access' | head -3)) (#653 W2)"
fi

# --- #787 review a: fix-wave pins --------------------------------------------------
# a A1/a B2: the empty-storage degeneration. Helpers present, NO
# storage key in install.conf, and an env GH_STORAGE pointing AT the
# classic tree (the env must not relax anything on a report surface):
# the classic 664 registration file must render its group-write row
# (pre-fix, the empty prefix degenerated "$stor"/* to /* -- every
# gitdir matched and the strict legs were dead on the default host;
# probe P1).
_wt2_reset
chmod 664 "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir"
printf '# no storage key here\n' >"$WORK/ghs/install-nostor.conf"
_out=$(
    (
        GH_STORAGE="$WORK/ghs/wt2"
        # GH_CONF_RELAX: the simulated attack value must PASS the
        # reader-side validation (a blocklisted value would be refused
        # and the pin would green over the refusal, not the precedence
        # -- the L4 wrong-mechanism trap this arm first shipped with).
        export GH_STORAGE GH_CONF_RELAX=1 NO_COLOR=1 GH_GITCONFIG="$WORK/ghs/devhome/.gitconfig"
        PATH="$STUB:$PATH"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install-nostor.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -qF "$WORK/ghs/wt2/repo/.git/worktrees/awt/gitdir — group-writable"; then
    pass "git-heal section: no storage key keeps the strict contract; env GH_STORAGE cannot relax it (#787 a A1/a B2)"
else
    fail "git-heal section: empty-stor strict arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#787 a A1/a B2)"
fi
# a C5: git renders --list keys all-lowercase (probes P4a-c); a
# camelCase-written hooksPath key must still render its row naming the
# lowercased form.
_wt2_reset
git -C "$WORK/ghs/wt2/repo" config -f "$WORK/ghs/wt2/repo/.git/config" core.hooksPath /tmp/e2e-evil
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF 'suspicious repo-config keys in' &&
    printf '%s' "$_out" | grep -qF 'core.hookspath'; then
    pass "git-heal section: a camelCase hooksPath plant renders its lowercased row (#787 a C5)"
else
    fail "git-heal section: hooksPath tolower arm (out=$(printf '%s' "$_out" | grep -F 'repo keys' | head -1)) (#787 a C5)"
fi
# b A1 (the round-a B3 arm reworked): the row strip keeps the safe
# 0x00-0x1F/0x7F range -- UTF-8 continuation bytes must SURVIVE into
# the row text (legit non-ASCII worktree names render intact); the
# 8-bit C1 class stays the named accepted residual (the #787 b A1
# trade: same byte range).
_wt2_reset
_en=$(printf '\342\200\223')
printf 'gitdir: %s%s\n' "$WORK/ghs/wt2/repo/.git" "$_en" >"$WORK/ghs/wt2/awt/.git"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -qF "its worktree's .git does not" &&
    printf '%s' "$_out" | grep -qF "$_en"; then
    pass "git-heal section: the swap row preserves UTF-8 pointer content (#787 b A1)"
else
    fail "git-heal section: UTF-8 preservation arm (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#787 b A1)"
fi
printf 'gitdir: %s\n' "$WORK/ghs/wt2/repo/.git/worktrees/awt" >"$WORK/ghs/wt2/awt/.git"
# a B4: a non-traversable gitdir (no execute for anyone -- the 1700
# agent-run shape's generalized form) renders the incompleteness
# notice; the gitdir-level rows keep firing. Root-hermetic (#827
# sweep): root reads through 000, the notice never renders there.
if [ "$(id -u)" != 0 ]; then
    _wt2_reset
    chmod 000 "$WORK/ghs/wt2/repo/.git"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF "entry rows under $WORK/ghs/wt2/repo/.git may be incomplete (not traversable)" &&
        printf '%s' "$_out" | grep -qF 'sticky bit missing on the gitdir'; then
        pass "git-heal section: a non-traversable gitdir renders the incompleteness notice (#787 a B4)"
    else
        _tcap=$(printf '%s' "$_out" | grep -F 'traversable' | head -1)
        fail "git-heal section: traversability notice arm (out=$_tcap) (#787 a B4)"
    fi
    # #861: the 000 tamper leaves this gitdir with NO permission bits —
    # numeric chmod preserves a directory's setgid (the same measured
    # behavior the 1700 arm documents above), so the end mode is 2000 and
    # the fixture is done being read here. Left in place, the work
    # registry's EXIT cleanup cannot traverse the no-perm dir: the .git
    # subtree and its parent-dir chain survive in /tmp and the registry
    # prints "could not remove" on every run. Restore the 3770 baseline —
    # the same discipline the suite's other tamper arms apply via
    # _wt2_reset.
    chmod 3770 "$WORK/ghs/wt2/repo/.git"
else
    echo "  pin skipped: traversability notice needs a non-root uid (root reads through 000) (#827)"
fi
# Layout-split arm (the storage contract): group-writable registration
# pointer files under the storage root stay QUIET — the #779 re-heal
# leaves the whole storage subtree group-writable by design, and a
# group-write row would fire on every healthy adopted host. The §777
# ptstor fixture carries a real worktree; the reg files get the
# g+rw shape pinned explicitly.
chmod 664 "$WORK/ghs/ptstor/ptmain.git/worktrees/ptwt/commondir" \
    "$WORK/ghs/ptstor/ptmain.git/worktrees/ptwt/gitdir"
printf '%s\n' "$WORK/ghs/scan" >"$WORK/ghs/projects.conf"
_out=$(_ghs_run || true)
if ! printf '%s' "$_out" | grep -qF "$WORK/ghs/ptstor/ptmain.git/worktrees/ptwt"; then
    pass "git-heal section: storage-layout registration pointer files stay quiet at g+rw (#653 W2)"
else
    fail "git-heal section: storage relaxed arm fired (out=$(printf '%s' "$_out" | grep -F 'worktree' | head -2)) (#653 W2)"
fi
printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"

# The mktemp failure path EXECUTES for the status-core twin too
# (#674 b D3): a dead TMPDIR drops the lockout rows with a loud warn,
# never silently — and the state row above still renders.
_out=$(TMPDIR="$WORK/ghs/no-such-tmp" _ghs_run || true)
if printf '%s' "$_out" | grep -qF 'lockout rows unavailable (mktemp failed)' &&
    printf '%s' "$_out" | grep -q "git-heal.*OFF — 'sudo opk git-heal on'"; then
    pass "git-heal section: mktemp failure is loud and non-fatal"
else
    fail "git-heal section: mktemp arm (out=$(printf '%s' "$_out" | head -3))"
fi

# The find partial-failure notice for the status-core twin (#674 c
# E4): an unreadable subtree under the conf root renders one honesty
# line while the readable repo's row still renders. Root-hermetic
# (#827 sweep): root reads through 000, the notice never renders there.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/ghs/scan/locked"
    chmod 000 "$WORK/ghs/scan/locked"
    printf '%s\n' "$WORK/ghs/scan" >"$WORK/ghs/projects.conf"
    _out=$(_ghs_run || true)
    if printf '%s' "$_out" | grep -qF 'lockout rows may be incomplete under' &&
        printf '%s' "$_out" | grep -q "lockout.*$WORK/ghs/scan/deep/repo/.git/index"; then
        pass "git-heal section: unreadable subtree renders the notice, rows still render"
    else
        fail "git-heal section: find-notice arm (out=$(printf '%s' "$_out" | grep -iE 'incomplete|lockout' | head -2))"
    fi
    chmod 700 "$WORK/ghs/scan/locked"
    rmdir "$WORK/ghs/scan/locked"
else
    echo "  pin skipped: find-notice arm needs a non-root uid (root reads through 000) (#827)"
fi
printf '%s\n' "$WORK/ghs/root" >"$WORK/ghs/projects.conf"
git config -f "$WORK/ghs/devhome/.gitconfig" core.hooksPath "$WORK/ghs/lib/git-heal/hooks"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q 'git-heal.*ON — developer git ops re-pin' &&
    ! printf '%s' "$_out" | grep -q 'is .*-owned — agent git'; then
    pass "git-heal section: ON state renders the active row, lockout turns transient"
else
    fail "git-heal section: ON rows broken (out=$(printf '%s' "$_out" | head -4))"
fi
if printf '%s' "$_out" | grep -q 'transient'; then
    pass "git-heal section: ON + dev-owned index classifies transient, not warn"
else
    fail "git-heal section: transient row missing on ON+dev-owned (out=$(printf '%s' "$_out" | head -4))"
fi
git config -f "$WORK/ghs/devhome/.gitconfig" core.hooksPath /dev/null
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q 'git-heal.*OFF — core.hooksPath holds a foreign value (/dev/null)'; then
    pass "git-heal section: foreign hooksPath is named, never silently overridden"
else
    fail "git-heal section: foreign row broken (out=$(printf '%s' "$_out" | head -4))"
fi
# A4 (#870 a): the foreign value prints STRIPPED — git round-trips
# control bytes verbatim through config storage (probed, review a),
# so a TAB-bearing hooksPath reaches the row only through the show
# sibling. Restore the /dev/null ambient for the arms below.
git config -f "$WORK/ghs/devhome/.gitconfig" core.hooksPath \
    "$(printf '/tmp/x\ty/hooks')"
_out=$(_ghs_run || true)
if printf '%s' "$_out" | grep -q 'git-heal.*foreign value (/tmp/xy/hooks)' &&
    ! printf '%s' "$_out" | grep -qF "$(printf '/tmp/x\ty/hooks')"; then
    pass "git-heal section: the foreign value renders the control-byte-stripped form (#870 a A4)"
else
    fail "git-heal section: A4 foreign strip arm (out=$(printf '%s' "$_out" | grep -F 'foreign' | head -2)) (#870 a A4)"
fi
git config -f "$WORK/ghs/devhome/.gitconfig" core.hooksPath /dev/null

# #818 a G2, the status twin: the XDG-only home. GH_GITCONFIG points
# at a primary that does not exist, GH_GITCONFIG_XDG carries the kit
# value — the row must render ON (a ~/.gitconfig-only reader said
# "unknown" while the hooks were active). The inline subshell mirrors
# _ghs_run with the two gitconfig seams swapped.
mkdir -p "$WORK/ghs-xdg/.config/git" "$WORK/ghs-xdg/devhome"
git config --file "$WORK/ghs-xdg/.config/git/config" \
    core.hooksPath "$WORK/ghs/lib/git-heal/hooks"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs-xdg/devhome/.gitconfig" \
            GH_GITCONFIG_XDG="$WORK/ghs-xdg/.config/git/config"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'git-heal.*ON — developer git ops re-pin'; then
    pass "git-heal section: XDG-only home renders ON (hooksPath in ~/.config/git/config, #818 a G2)"
else
    fail "git-heal section: XDG-only ON row missing (out=$(printf '%s' "$_out" | head -3)) (#818 a G2)"
fi
# #818 b G2, the twin's share: the rc-aware primary read (an
# explicitly empty ~/.gitconfig hooksPath MASKS the XDG value —
# git's per-key precedence; the pre-b reader fell through). The
# core reader's behavioral leg lives in test-git-heal-core; this
# source pin guards the twin's shape.
check_live "git-heal section: the twin reads the primary rc-aware, empty masks (#818 b G2, #857 a F2)" \
    "$LIB" -qF '_st_gh_cur=$(_st_hookspath_read "$_st_gh_gc") ||'
check_live "git-heal section: the twin's XDG fallback is rc-gated (#818 b G2, #857 a F2, #1264)" \
    "$LIB" -qF '[ "$_st_gh_cur_rc" -ne 3 ] && [ -f "$_st_gh_xgc" ]'
rm -rf "${WORK:?}/ghs-xdg"
git config -f "$WORK/ghs/devhome/.gitconfig" --unset core.hooksPath
# #857 b B6: the rc-2 → unknown MAPPING arm, driven behaviorally — a
# multi-valued carrier renders the dual-cause unknown row, never the OFF
# row (with only the mapping line deleted, an rc-2 carrier fell into the
# empty-value OFF arm — cur is empty on rc 2 — and re-opened the
# false-ranking shape while every source pin stayed green).
mkdir -p "${WORK:?}/ghs-multi/devhome"
printf '[core]\n\thooksPath = /kit/hooks\n\thooksPath = /other\n' \
    >"$WORK/ghs-multi/devhome/.gitconfig"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs-multi/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs/lib"
        INSTALL_CONF="$WORK/ghs/install.conf"
        PROJECTS_CONF="$WORK/ghs/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'git-heal.*unknown — cannot read the developer' &&
    printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin'; then
    pass "git-heal section: a multi-valued carrier renders the dual-cause unknown, never OFF (#857 b B6)"
else
    fail "git-heal section: multi-carrier mapping leg (out=$(printf '%s' "$_out" | head -3)) (#857 b B6)"
fi
rm -rf "${WORK:?}/ghs-multi"

# --- 4a-bis. the standing-FIFO refusal arms (#1264) ---------------------------------
# A mode-700 FIFO at a global-scope location passes the old readability
# gate ([ -r ] is a permission-bit check with no open) and hung the run
# on the git open. The reshaped gate refuses BEFORE the read: the
# unknown arm names the non-regular cause in a counted warn row (the
# unres row's posture), never ON/OFF. Kit pieces ride complete so the
# tally is exactly 1 (the verdict reads this counter).
mkdir -p "${WORK:?}/ghs-fifo1/lib/git-heal/hooks" "${WORK:?}/ghs-fifo1/devhome"
for _f in heal-index-head; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/$_f" \
        "${WORK:?}/ghs-fifo1/lib/git-heal/"
done
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/ghs-fifo1/lib/git-heal/hooks/"
done
mkfifo "${WORK:?}/ghs-fifo1/devhome/.gitconfig"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs-fifo1/devhome/.gitconfig"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs-fifo1/lib"
        INSTALL_CONF="$WORK/ghs-fifo1/install.conf"
        PROJECTS_CONF="$WORK/ghs-fifo1/projects.conf"
        status_section_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'unknown — a developer global gitconfig location is not a regular' &&
    printf '%s' "$_out" | grep -q 'read skipped' &&
    printf '%s' "$_out" | grep -q '^tally=1$' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin' &&
    ! printf '%s' "$_out" | grep -q "OFF — 'sudo opk git-heal on'"; then
    pass "git-heal section: a standing FIFO carrier refuses loud — counted unknown, never ON/OFF (#1264)"
else
    fail "git-heal section: standing-FIFO refusal leg (out=$(printf '%s' "$_out" | head -4)) (#1264)"
fi
rm -rf "${WORK:?}/ghs-fifo1"
# #1264: the mixed combo, behavioral — FIFO at the primary + REGULAR XDG
# carrier passes the old OR-shaped gate and git opened the FIFO (rc 124,
# pr-01259 round c). The refusal arm must fire BEFORE any read: unknown
# + the refusal row, never the XDG value reported as the merged state.
mkdir -p "${WORK:?}/ghs-fifo2/lib/git-heal/hooks" \
    "${WORK:?}/ghs-fifo2/devhome/.config/git"
for _f in heal-index-head; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/$_f" \
        "${WORK:?}/ghs-fifo2/lib/git-heal/"
done
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/ghs-fifo2/lib/git-heal/hooks/"
done
mkfifo "${WORK:?}/ghs-fifo2/devhome/.gitconfig"
git config --file "${WORK:?}/ghs-fifo2/devhome/.config/git/config" \
    core.hooksPath "${WORK:?}/ghs-fifo2/lib/git-heal/hooks"
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1 GH_GITCONFIG="$WORK/ghs-fifo2/devhome/.gitconfig" \
            GH_GITCONFIG_XDG="$WORK/ghs-fifo2/devhome/.config/git/config"
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER="$(id -un)"
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs-fifo2/lib"
        INSTALL_CONF="$WORK/ghs-fifo2/install.conf"
        PROJECTS_CONF="$WORK/ghs-fifo2/projects.conf"
        status_section_git_heal
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'unknown — a developer global gitconfig location is not a regular' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin'; then
    pass "git-heal section: the mixed combo (FIFO primary + regular XDG) refuses — no XDG value reported (#1264)"
else
    fail "git-heal section: mixed-combo refusal leg (out=$(printf '%s' "$_out" | head -4)) (#1264)"
fi
rm -rf "${WORK:?}/ghs-fifo2"
# #1264 source pins: the refusal row bytes anchor the drive's row, the
# flag keys the cause, the gate literal ties the both-regular form.
check_live "git-heal section: the non-regular refusal row rides the source (#1264)" \
    "$LIB" -qF 'unknown — a developer global gitconfig location is not a regular'
check_live "git-heal section: the refusal flag drives the cause row (#1264)" \
    "$LIB" -qF '_st_gh_nonreg=1'
check_live "git-heal section: the both-regular gate refuses the standing FIFO (#1264)" \
    "$LIB" -qF '{ [ -e "$_st_gh_gc" ] && [ ! -f "$_st_gh_gc" ]; } ||'
# --- 4b. the unresolvable-home unknown arm (#1157 A12) -----------------------------
# A DEFAULT_USER with no passwd entry empties the getent capture — the
# section must name THAT cause (getent) in a counted warn row, never the
# dual-cause gitconfig row. The kit pieces ride complete so the tally is
# exactly 1: the row is ui_kv_warn (the OpenChamber skip row's counted
# posture), and the verdict reads this counter.
mkdir -p "${WORK:?}/ghs-unres/lib/git-heal/hooks" "${WORK:?}/ghs-unres/devhome"
for _f in heal-index-head; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/$_f" \
        "${WORK:?}/ghs-unres/lib/git-heal/"
done
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${WORK:?}/ghs-unres/lib/git-heal/hooks/"
done
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER=no-such-user-1157
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs-unres/lib"
        INSTALL_CONF="$WORK/ghs-unres/install.conf"
        PROJECTS_CONF="$WORK/ghs-unres/projects.conf"
        status_section_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q "home of 'no-such-user-1157' unresolvable" &&
    printf '%s' "$_out" | grep -q 'fix: install the getent provider' &&
    ! printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'ON — developer git ops re-pin' &&
    printf '%s' "$_out" | grep -q '^tally=1$'; then
    pass "git-heal section: an unresolvable home names getent in ONE counted warn row (#1157 A12)"
else
    fail "git-heal section: unresolvable-home leg (out=$(printf '%s' "$_out" | head -4)) (#1157 A12)"
fi
# (#1208 a B1) the empty-name route: DEFAULT_USER="" is "nothing
# configured", not a getent fault — the lookup couples to the NON-EMPTY
# name, so the class renders the dual-cause row UNCOUNTED (tally=0),
# never the misnamed getent row for ''.
_out=$(
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        # shellcheck disable=SC1090
        . "$GH_CORE"
        DEFAULT_USER=""
        OPENCODE_USER=opencode-ghs-agent
        LIBDIR="$WORK/ghs-unres/lib"
        INSTALL_CONF="$WORK/ghs-unres/install.conf"
        PROJECTS_CONF="$WORK/ghs-unres/projects.conf"
        status_section_git_heal
        printf 'tally=%s\n' "${UI_ROWS_WARN:-0}"
    ) 2>&1 || true
)
if printf '%s' "$_out" | grep -q 'defined more than once' &&
    ! printf '%s' "$_out" | grep -q 'unresolvable' &&
    ! printf '%s' "$_out" | grep -q "home of ''" &&
    printf '%s' "$_out" | grep -q '^tally=0$'; then
    pass "git-heal section: an empty developer name keeps the dual-cause row, uncounted (#1208 a B1)"
else
    fail "git-heal section: empty-name leg (out=$(printf '%s' "$_out" | head -4)) (#1208 a B1)"
fi
rm -rf "${WORK:?}/ghs-unres"
check_live "git-heal section: the unres row literal rides the source, fragment 1 (#1157 A12)" \
    "$LIB" -qF "unknown — home of '\$_st_gh_unres_show' unresolvable"
# Fragment 2's bytes are shared with FOUR other continuation lines in
# this file (the OpenChamber skip row and the #1047-class unres rows) —
# a lone presence grep would survive deleting THIS row's continuation,
# so the pin reads the PAIR (line 2 right after line 1 of the unres row)
# through the live_src pipe, anchored on fragment 1, which is unique to
# this row (#1208 a C3).
if live_src "$LIB" | grep -A1 -F "unknown — home of '\$_st_gh_unres_show'" |
    grep -qF 'fix: install the getent provider'; then
    pass "git-heal section: the unres row's getent continuation follows fragment 1 (#1157 A12)"
else
    fail "git-heal section: unres row pair pin (#1157 A12)"
fi
check_live "git-heal section: the unres flag keys off the empty capture (#1157 A12)" \
    "$LIB" -qF '_st_gh_unres=1'

# --- 4c. hostile-cwd planted getent (issue #1278, the #1205 arm shape) -------------
# All three of this lib's by-name getent execs (openchamber verdicts, the
# git-heal section, the ddev() hook row) sit behind a health gate: only an
# ABSOLUTE executable first-hit runs the lookup. The behavioral arm drives
# the git-heal section FROM a hostile scratch cwd whose bin/ carries a
# plain 755 getent with PATH="bin:$PATH" (a RELATIVE first element — the
# threat model's hostile shape; the section's remaining tools still
# resolve through the inherited tail). Pre-fix the planted binary executed
# (marker file present) and its answer fed the section; post-fix the gate
# refuses the non-verdict, the marker stays absent, and the counted unres
# row renders. The pieces ride complete so the tally is exactly 1 (the
# #1157 A12 fixture's shape).
_h1278="$(work_new)"
mkdir -p "${_h1278:?}/hostile/bin" "${_h1278:?}/lib/git-heal/hooks"
for _f in heal-index-head; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/$_f" "${_h1278:?}/lib/git-heal/"
done
for _h in post-merge post-checkout post-rewrite post-index-change post-commit; do
    cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/git-heal/hooks/$_h" \
        "${_h1278:?}/lib/git-heal/hooks/"
done
printf '#!/bin/sh\n: >"%s/marker"\n' "$_h1278" >"${_h1278:?}/hostile/bin/getent"
chmod 755 "${_h1278:?}/hostile/bin/getent"
_h1278_rc=0
_h1278_out=$(cd "${_h1278:?}/hostile" && sh -c '
    # PATH replaces INSIDE the body (the controlled-PATH rule): the
    # relative "bin" element sits FIRST, the inherited tail keeps the
    # section tools resolvable.
    PATH="bin:$PATH"
    export PATH NO_COLOR=1
    . "$1"
    . "$2"
    . "$3"
    DEFAULT_USER=no-such-user-1278
    OPENCODE_USER=opencode-1278-agent
    LIBDIR="$4/lib"
    INSTALL_CONF="$4/install.conf"
    PROJECTS_CONF="$4/projects.conf"
    status_section_git_heal
    printf "tally=%s\n" "${UI_ROWS_WARN:-0}"
' _ "$UI_LIB" "$LIB" "$GH_CORE" "$_h1278" 2>&1) || _h1278_rc=$?
if printf '%s' "$_h1278_out" | grep -q "home of 'no-such-user-1278' unresolvable" &&
    printf '%s' "$_h1278_out" | grep -q 'fix: install the getent provider' &&
    printf '%s' "$_h1278_out" | grep -q '^tally=1$' &&
    [ ! -e "${_h1278:?}/marker" ]; then
    pass "hostile-cwd planted getent: gate refuses the non-verdict, marker never written, counted unres row (#1278)"
else
    fail "hostile-cwd planted getent arm drifted (marker=$([ -e "${_h1278:?}/marker" ] && echo present || echo absent) out=$(printf '%s' "$_h1278_out" | head -4)) (#1278)"
fi
# bare-name leg (the #1205 triage decision): a getent SHELL FUNCTION makes
# command -v answer the bare name — a non-verdict under the gate, so the
# function never answers and the unres row renders over the planted home.
_h1278b_out=$(sh -c '
    export NO_COLOR=1
    . "$1"
    . "$2"
    . "$3"
    getent() { printf "x:x:1000:1000::/home/planted-answer-1278:/bin/sh\n"; }
    DEFAULT_USER=no-such-user-1278
    OPENCODE_USER=opencode-1278-agent
    LIBDIR="$4/lib"
    INSTALL_CONF="$4/install.conf"
    PROJECTS_CONF="$4/projects.conf"
    status_section_git_heal
' _ "$UI_LIB" "$LIB" "$GH_CORE" "$_h1278" 2>&1) || true
if printf '%s' "$_h1278b_out" | grep -q "home of 'no-such-user-1278' unresolvable" &&
    ! printf '%s' "$_h1278b_out" | grep -q 'planted-answer-1278'; then
    pass "bare-name getent (shell function): the non-verdict degrades, the function never answers (#1278)"
else
    fail "bare-name getent arm drifted (out=$(printf '%s' "$_h1278b_out" | head -4)) (#1278)"
fi
# static tripwires: each gate construct reds here when reverted (the
# behavioral arm above pins one verdict; these tie all three sites).
check_live "openchamber verdicts gate getent health before the by-name exec (#1278)" \
    "$LIB" -qF '/*) [ -x "$_oc_ge_bin" ] && _oc_ge_ok=1 ;;'
check_live "git-heal section gates getent health before the by-name exec (#1278)" \
    "$LIB" -qF '/*) [ -x "$_st_gh_ge_bin" ] && _st_gh_ge_ok=1 ;;'
check_live "ddev() hook row gates getent health before the by-name exec (#1278)" \
    "$LIB" -qF '/*) [ -x "$_st_ge_bin" ] && _st_ge_ok=1 ;;'
rm -rf "${_h1278:?}"

# --- 5. Leak scan section: the no-config leg at function level -------------------
# The section derives SCAN_CFG from OPENCODE_USER's home itself (pure
# movement — no env seam was added), so only the no-config leg runs
# sandboxed (an absent home config). The hit-list, --short and
# unscannable legs stay pinned by test-status.sh's block-level harness
# (#217/#379), which drives the section's scan block with a controlled
# SCAN_CFG.
LK="$WORK/lk"
mkdir -p "$LK"
_lk_run() {
    (
        PATH="$STUB:$PATH"
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        LIBDIR="$LK" # no sh/log.sh: the noop log stays, the sandbox holds
        OPENCODE_USER=opencode-no-such-user-424242
        STATUS_SHORT=false
        status_section_leak_scan
    ) 2>&1
}
_out=$(_lk_run || true)
if printf '%s' "$_out" | grep -q 'unknown — no agent config to scan'; then
    pass "leak scan: absent config renders the uncounted unknown (#217)"
else
    fail "leak scan: absent-config leg broken (out=$(printf '%s' "$_out" | head -4))"
fi

# --- 6. Advisories section: missing-binary gate + healthy verdict ------------------
# Scratch LIBDIR with the REAL shipped advisory database and a stub
# opencode binary. Controlled PATH (tests/AGENTS.md, "Test sandbox
# (unit suites)" — the controlled-PATH rule): a scratch bin with
# symlinks to the section's externals — stat, grep, sed, head, cut,
# sort, tail, tr — and
# deliberately NO sudo, NO timeout, NO curl (every network / privilege
# probe degrades deterministically instead of hitting the host's tools).
# 9.9.9 is beyond every shipped range -> ok row.
# cut, sort, tail and tr ride the harness PATH since #1000 U9: they are
# REAL dependencies of the shipped advisories internals (cut in
# advisories_matching/advisories_ids, sort AND tail in
# advisories_version_cmp, tr in advisory_range_holds) — the old
# stat/grep/sed/head PATH made those calls fail silently, the ok row
# rendered over a matching that never ran (12 "cut: not found" errors
# on the pre-fix host: the pin was green vacuously, the U9 class inside
# the harness itself), and without tail version_cmp answers "lt" for
# every pair (the empty _avc_hi falls to the lt branch — every range
# "holds", 9.9.9 reads AFFECTED). The U9 record-count gate, which calls
# advisories_ids on every run, surfaced the flaw.
# The resolver runs through its DIRECT arm (#1212): ST_CALL_DIR points
# at the scratch call/ layout — call/management beside call/sh, whose
# advisories.sh is the shipped database plus a source-time resolve
# marker — so every leg with a readable scratch copy resolves that
# copy directly, never the LIBDIR fallback (the one deliberate
# exception is the mode-000 leg below: both copies dark, the
# resolver's fallback assignment fires, and the unreadable-source
# gate skips the source). The pre-fix drive carried no ST_CALL_DIR
# and its closed stub PATH had no dirname, so the $0 fallback
# resolution failed and every leg silently rode the fallback copy —
# the direct leg never ran, masked because both copies were the same
# file. The marker is
# the resolve pin's discriminator below: a re-route sources the
# marker-less LIBDIR copy and the needle goes dark, while the row
# content alone stays green either way. No dirname in the stub list —
# ST_CALL_DIR short-circuits the resolver's dirname arm — and the
# section's wsl-browser-bridge resolver stays missing under both arms
# by design (no bridge file in either scratch layout).
ADV="$WORK/adv"
mkdir -p "$ADV/sh" "$ADV/bin" "$ADV/call/management" "$ADV/call/sh" "$WORK/advbin"
# The direct-arm copy's resolve marker (#1212): appended after every
# rewrite of the call/ copy, never to the LIBDIR copy.
_adv_mark() {
    printf 'printf "ADV-RESOLVE=direct-arm\\n"\n' >>"${ADV:?}/call/sh/advisories.sh"
}
# The #955 guard (#970 T5): a listed tool missing from the host shrinks
# the stub — never an empty ln source under set -e, never a silent
# shrink; the ghs/nogfacl loop's comment names the class.
for _t in stat grep sed head cut sort tail tr; do
    command -v "$_t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_t")" "$WORK/advbin/$_t"
done
cp "$REPO_FILES/sh/advisories.sh" "${ADV:?}/call/sh/advisories.sh"
_adv_mark
cp "$REPO_FILES/sh/advisories.sh" "$ADV/sh/"
printf '#!/bin/sh\necho "opencode version 9.9.9"\n' >"$ADV/bin/opencode"
chmod 755 "$ADV/bin/opencode"
_adv_run() {
    (
        PATH="$WORK/advbin" # only the section's externals: no sudo/timeout/curl
        export PATH NO_COLOR=1
        . "$UI_LIB"
        . "$LIB"
        ST_CALL_DIR="$ADV/call/management" # the hermetic direct arm (#1212)
        LIBDIR="$ADV"
        VERSION=0.0.0
        OPENCODE_USER=opencode-no-such-user-424242
        status_section_advisories
        printf 'COUNTS warn=%s bad=%s ok=%s\n' \
            "${UI_ROWS_WARN:-0}" "${UI_ROWS_BAD:-0}" "${UI_ROWS_OK:-0}"
    ) 2>&1
}
_out=$(_adv_run || true)
if printf '%s' "$_out" | grep -q 'opencode 9.9.9' &&
    printf '%s' "$_out" | grep -q 'no known advisory affects this install' &&
    printf '%s' "$_out" | grep -q 'COUNTS warn=0 bad=0 ok='; then
    pass "advisories: healthy binary renders the no-advisory ok row"
else
    fail "advisories: healthy-binary leg broken (out=$(printf '%s' "$_out" | head -5))"
fi
# The resolve discriminator (#1212): the marker rides ONLY the direct
# arm's copy — the LIBDIR fallback copy never emits it, so this pin
# reddens on exactly the re-route the drive carried silently before
# (ST_CALL_DIR dropped, the call/ copy gone) while every row-content
# needle above stays green through both arms.
if printf '%s' "$_out" | grep -qF 'ADV-RESOLVE=direct-arm'; then
    pass "advisories: the drive resolves through the ST_CALL_DIR direct arm, never the LIBDIR fallback (#1212)"
else
    fail "advisories: fallback re-route — no resolve marker (out=$(printf '%s' "$_out" | head -3)) (#1212)"
fi
# U9 (#1000): a present lib that lost its RECORDS while keeping the
# probe functions (damaged merge / partial write) passes the
# function-presence gate, ADV_HITS comes back empty over the empty
# database, and the section used to render the FALSE-GREEN ok row
# (probed verbatim on the pre-fix code) while the freshness diff
# inflated the upstream-new warn over nothing. The record-count gate
# routes the shape to its counted warn row instead. Fixture: the real
# lib with every record commented out — the parsers skip '#'-lines, so
# the functions stay real and the database reads empty. The damage
# moves to the RESOLVED copy (#1212): since the direct arm, the call/
# copy is the file the section sources, the LIBDIR copy is only the
# fallback leg's real database.
sed 's/^opencode|/#opencode|/' "$REPO_FILES/sh/advisories.sh" >"${ADV:?}/call/sh/advisories.sh"
_adv_mark
_out=$(_adv_run || true)
if printf '%s' "$_out" | grep -q 'no usable opencode records' &&
    printf '%s' "$_out" | grep -q 'COUNTS warn=1' &&
    ! printf '%s' "$_out" | grep -q 'no known advisory affects this install'; then
    pass "advisories: a records-empty lib fires the counted warn, no false green (#1000 U9)"
else
    fail "advisories: records-empty lib must warn counted, not render the ok row (out=$(printf '%s' "$_out" | head -5)) (#1000 U9)"
fi
# control: the real database restores the ok row (the legs below need
# the healthy shape back) — the direct-arm copy, marker re-applied.
cp "$REPO_FILES/sh/advisories.sh" "${ADV:?}/call/sh/advisories.sh"
_adv_mark
_out=$(_adv_run || true)
if printf '%s' "$_out" | grep -q 'no known advisory affects this install' &&
    printf '%s' "$_out" | grep -q 'COUNTS warn=0'; then
    pass "advisories: the real database returns the ok row (U9 control)"
else
    fail "advisories: ok row must return with the real database (out=$(printf '%s' "$_out" | head -5)) (U9 control)"
fi
# missing binary: the C1/#166 gate — counted warn, upgrade-opencode fix
rm -f "${ADV:?}/bin/opencode"
_out=$(_adv_run || true)
if printf '%s' "$_out" | grep -q 'missing or not executable — advisory check skipped' &&
    printf '%s' "$_out" | grep -q 'sudo opk upgrade-opencode' &&
    printf '%s' "$_out" | grep -q 'COUNTS warn=1'; then
    pass "advisories: missing binary counts the broken-kit warn (C1/#166)"
else
    fail "advisories: missing-binary gate broken (out=$(printf '%s' "$_out" | head -5))"
fi
# mode-000 lib (#946, the resolver class): an existing-but-unreadable
# advisories.sh passed the old -f guard and dash died raw at the source
# (special-builtin fatality, rc 2) -- with -r joined, the truncation
# gate below the source renders its counted warn row instead and the
# section completes. Root reads any mode bits, so the leg skips as root
# (environment-dependent, learnings L4). The "Permission denied"
# absence leg is the raw-death discriminator. Both copies go dark
# (#1212): the resolver falls back when the direct arm fails -r, so an
# unreadable call/ copy alone would silently source the readable
# LIBDIR copy — the deployed-mode shape (both arms one file) is
# reproduced by darkening the fallback leg too.
if [ "$(id -u)" != 0 ]; then
    chmod 000 "${ADV:?}/call/sh/advisories.sh" "${ADV:?}/sh/advisories.sh"
    _out=$(_adv_run || true)
    chmod 644 "${ADV:?}/call/sh/advisories.sh" "${ADV:?}/sh/advisories.sh"
    if printf '%s' "$_out" | grep -q 'missing or unreadable — security checks skipped' &&
        printf '%s' "$_out" | grep -q 'COUNTS warn=1' &&
        ! printf '%s' "$_out" | grep -qF 'Permission denied'; then
        pass "advisories: a mode-000 lib engages the counted warn row, no raw death (#946)"
    else
        fail "advisories: mode-000 lib must degrade to the counted warn row (out=$(printf '%s' "$_out" | head -5)) (#946)"
    fi
fi

# --- 6b. advisory feed parse under the hostile locale (#510 M4) ---------------------
# The freshness check decodes the whole advisory feed document; under a
# 7-bit locale the unpinned json.load used to degrade the row to "live
# check unavailable" when the decode died (an unread non-ASCII field on
# strict-stdin hosts) or when the id print died. Buffer read + guarded
# stdout reconfigure (#485 F22/F23 shapes). CANARY note (honesty): the
# shipped parser runs python3 -I (#249), whose -E strips
# PYTHONIOENCODING — under LC_ALL=C the stdin decode is surrogateescape,
# so with the ASCII ghsa_id the unpinned shape survives on C-locale
# hosts; the write side and the decode kill still discriminate on
# strict-stdin (exotic-locale) hosts, and the control arm proves the
# env's strict stdout. Control arm first (harness #510).
P510="$(hostile_stdio_python)"
if hostile_stdio_control "$P510"; then
    pass "control arm: strict 7-bit stdout kills the -I non-ASCII write (#510)"
else
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
fi
mkdir -p "$WORK/advbin510"
# cut, sort, tail, tr: real advisories internals — the advbin repair
# comment names the gap and the mechanisms (#1000 U9).
# The #955 guard (#970 T5): tool absence shrinks the stub; the old
# silent form (`2>/dev/null || true`) also buried real ln errors.
for _t in stat grep sed head cut sort tail tr cat python3; do
    command -v "$_t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_t")" "$WORK/advbin510/$_t"
done
printf '#!/bin/sh\ncat "%s"\n' "$WORK/adv-feed-nb.json" >"$WORK/advbin510/curl"
chmod 755 "$WORK/advbin510/curl"
cat >"$WORK/adv-feed-nb.json" <<'EOF'
[{"ghsa_id":"GHSA-9999-9999-9999","severity":"medium","html_url":"https://example/9",
  "summary":"Prüfung: nicht-ASCII Zusammenfassung",
  "vulnerabilities":[]}]
EOF
printf '#!/bin/sh\necho "opencode version 9.9.9"\n' >"$ADV/bin/opencode"
chmod 755 "$ADV/bin/opencode"
_adv_nb_rc=0
_out=$(
    export LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii
    PATH="$P510:$WORK/advbin510" # wrapper python3 + stub curl + externals
    export PATH NO_COLOR=1
    . "$UI_LIB"
    . "$LIB"
    ST_CALL_DIR="$ADV/call/management" # the hermetic direct arm (#1212)
    LIBDIR="$ADV"
    VERSION=0.0.0
    OPENCODE_USER=opencode-no-such-user-424242
    status_section_advisories
) 2>&1 || _adv_nb_rc=$?
# The third needle is the drive's own resolve pin (pr-1275 a A1): the
# ST_CALL_DIR assignment above is pinned by the same marker the
# section-6 resolve pin greps — a dropped assignment re-routes to the
# marker-less LIBDIR copy and this leg reds with its rows unchanged.
if printf '%s' "$_out" | grep -qF 'new advisory(ies) upstream, not yet in this kit: GHSA-9999-9999-9999' &&
    ! printf '%s' "$_out" | grep -qF 'live check unavailable' &&
    printf '%s' "$_out" | grep -qF 'ADV-RESOLVE=direct-arm'; then
    pass "advisories: non-ASCII feed parses under the 7-bit locale, freshness row renders (#510 M4)"
else
    fail "advisories feed parse must survive a non-ASCII summary under LC_ALL=C (rc=$_adv_nb_rc out=$(printf '%s' "$_out" | head -5)) (#510 M4)"
fi
rm -rf "${WORK:?}/advbin510" "${WORK:?}/adv-feed-nb.json"
rm -f "${ADV:?}/bin/opencode"

# -c source purity (#510, the argv-decode class): the -c command text
# reaches the interpreter as ARGV (locale codec + surrogateescape) --
# a 7-bit locale refuses non-ASCII command bytes at decode, before any
# code runs. The ticker's display glyphs ride \u escapes, comments
# stay "--"; all THREE -c regions are scanned (ticker, advisory ids,
# capability probe); ui text OUTSIDE them is deliberately UTF-8 and
# not scanned (doctor prefilter idiom: any 8th-bit byte).
for _510_range in \
    "/^    python3 -I -c '\$/,/^' \"\\\$1\"\$/p" \
    "/python3 -I -c 'import json,sys/,/ghsa_id\") or \"\"))'); then/p" \
    "/python3 -I -c 'import sys, threading, time'/p"; do
    if sed -n "$_510_range" "$LIB" |
        LC_ALL=C grep -q "$(printf '[\200-\377]')"; then
        fail "-c source must stay pure ASCII (range $_510_range) (#510 argv-decode class)"
        _510_bad=1
    fi
done
if [ "${_510_bad:-0}" = 0 ]; then
    pass "all three -c sources (ticker, advisory ids, capability probe) stay pure ASCII (#510 argv-decode class)"
else
    : # the per-range fail rows above carry the detail
fi

# --- 7. pairing guard (#413): a version-skewed entry/lib pairing dies loud -----------
# status is deliberately fail-soft (set -u only) — an undefined call
# does NOT abort, the report silently loses the section while the
# summary still prints. The guard refuses the skewed pairing before any
# section renders; it pins EVERY function the run needs, sections AND
# helpers (#452 — a helper-level skew would degrade rows silently
# behind a green summary). Both directions in fresh children +
# completeness riders over the entry's own calls and the lib's own
# definitions.
STATUS_ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
_pg_src="$(extract_func "$STATUS_ENTRY" status_pairing_guard)"
# comment-stripped copy of the guard source for the riders below
# (#452, conventions.md "Source-counting pins" over extracted blocks):
# a full-line comment inside the guard naming a function must not count.
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
# rc-capture on the assignment (#499): a broken-non-empty extraction
# makes eval itself fatal in the child, and the bare assignment aborted
# the whole suite mid-run under set -e -- no tally, downstream pins
# unseen. The capture routes the child death into the assert's own row
# (the _pg_tr_rc idiom below).
_pg_full_rc=0
_pg_full=$(sh -c 'eval "$1"; . "$2"; status_pairing_guard; echo "rc=$?"' _ "$_pg_src" "$LIB" 2>&1) || _pg_full_rc=$?
_pg_tr_rc=0
_pg_tr_out="$(sh -c 'eval "$1"; status_pairing_guard' _ "$_pg_src" 2>&1)" || _pg_tr_rc=$?
if [ "$_pg_full_rc" -eq 0 ] && printf '%s' "$_pg_full" | grep -q 'rc=0'; then
    pass "pairing guard: real lib passes (every function defined) (#413)"
else
    fail "pairing guard must pass against the real lib (rc=$_pg_full_rc out=$_pg_full) (#413)"
fi
if [ "$_pg_tr_rc" -eq 1 ] &&
    printf '%s' "$_pg_tr_out" | grep -qF "function 'status_section_core' missing from status-core.sh" &&
    printf '%s' "$_pg_tr_out" | grep -qF "version-skewed entry/lib pairing"; then
    pass "pairing guard: truncated lib dies loud before any section renders (#413)"
else
    fail "pairing guard must refuse a skewed pairing (rc=$_pg_tr_rc out=$_pg_tr_out) (#413)"
fi
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the guard call must sit AFTER the status-core
# sourcing — moved above it, the guard would check an unloaded lib and
# refuse every healthy pairing. Missing anchor fails loud.
_pg_src_ln=$(live_src "$STATUS_ENTRY" | grep -n '[.] "\$STATUS_CORE"' | head -1 | cut -d: -f1) || true
_pg_call_ln=$(live_src "$STATUS_ENTRY" | grep -nF 'status_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_pg_src_ln" ] && [ -n "$_pg_call_ln" ] && [ "$_pg_call_ln" -gt "$_pg_src_ln" ]; then
    pass "status.sh wires the guard right after the resolver (#413, order: source $_pg_src_ln < guard $_pg_call_ln)"
else
    fail "status.sh guard-after-resolver order violated""\
 (source: ${_pg_src_ln:-missing}, guard: ${_pg_call_ln:-missing})"
fi
# completeness rider (entry direction): every section the entry CALLS
# (the report order) must sit in the guard's list — a section added to
# the run order without the guard is exactly the wiring bug #413
# describes. The grep is BOUNDARY-ANCHORED (#452): plain -qF would find
# section names as substrings of helper names in the list and a dropped
# name would false-pass.
_pg_missing=""
_pg_entfns="$(grep -oE '^[[:space:]]*status_section_[a-z_0-9]+[[:space:]]*$' "$STATUS_ENTRY" |
    awk '{gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print}' | sort -u)"
# emptiness probe (#457, the #455 a C2 contract -- the sibling-note
# sweep): an empty extraction would run the loop zero times and the
# rider would pass vacuously.
[ -n "$_pg_entfns" ] || _pg_missing="(entry call extraction empty)"
for _fn in $_pg_entfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_missing="$_pg_missing $_fn"
done
if [ -z "$_pg_missing" ]; then
    pass "pairing guard list covers every section the entry calls (#413)"
else
    fail "sections called by status.sh but absent from the guard:$_pg_missing (#413)"
fi
# completeness rider (helper direction, #452): every function the LIB
# defines must sit in the guard's list too — a helper missing from the
# list is the helper-skew hole the guard-list fix closes. Same boundary
# anchor, same stripped source. The extraction carries an emptiness
# probe (#455 a C2): an empty list would run the loop zero times and
# pass vacuously, and the harness contract puts that probe on the
# caller.
_pg_hmissing=""
_pg_libfns="$(grep -oE '^[A-Za-z_][A-Za-z_0-9]*\(\) \{' "$LIB" | sed 's/() {//' | sort -u)"
[ -n "$_pg_libfns" ] || _pg_hmissing="(lib function extraction empty)"
for _fn in $_pg_libfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_hmissing="$_pg_hmissing $_fn"
done
if [ -z "$_pg_hmissing" ]; then
    pass "pairing guard list covers every function the lib defines (#452)"
else
    fail "functions defined by status-core.sh but absent from the guard:$_pg_hmissing (#452, #455 a C2)"
fi
# B2 pin (#461 b): both wiring-abort guards (ui + core pairing) carry
# the repair hint — docs/reference/cli.md's exit-code row promises
# "the named function and the repair hint land on stderr with
# fix: sudo opk update"; before the fix no abort path printed any
# hint (the row lied). Comment-stripped count pin: exactly two
# refusal lines, each with the hint. Guarded count (#663 T3): grep -c
# exits 1 on zero matches and this suite runs set -e (unlike the
# e2e-sources count family) — the bare shape aborted the suite before
# any fail row, a non-counted red; the guard records 0 instead.
_pg_hint=$(live_src "$STATUS_ENTRY" | grep -c 'refusing to run (fix: sudo opk update)' || true)
if [ "$_pg_hint" -eq 2 ]; then
    pass "both wiring-abort guards print the repair hint (docs row is true) (#461 b B2)"
else
    fail "wiring-abort guards must carry the repair hint, count 2 (got $_pg_hint) (#461 b B2)"
fi

# Cross-lib protection-map rider (#456): status's cross-lib surface is
# call-site-guarded, not stubbed (fail-soft report — a missing helper
# must degrade into a COUNTED warn row, never a silent skip), so the
# sibling stub riders' shape does not fit. Same extraction, status's
# requirement: every lib function (ui.sh exempt — the entry's
# used-set guard owns that surface, rider in test-ui.sh) CALLED by
# entry or core and defined NOWHERE in them must have a literal
# `command -v <fn>` guard at its call surface. The two truncation
# gates this wave added are what make that true today (ddev-migrate
# trio, ddev_reshare_needed); git_status_row and xdg_open_real_exists
# carried theirs (0.0.46a F4, #199 a W3).
_xl_missing=""
_xl_combined="$(
    live_src "$STATUS_ENTRY"
    live_src "$LIB"
)"
[ -n "$_xl_combined" ] || _xl_missing="(stripped entry+core extraction empty)"
# What THIS RUN sources: the entry resolves git-check.sh and ui.sh;
# status-core resolves ddev-migrate.sh, ddev-handover.sh,
# ddev-hosts.sh, update-check.sh and advisories.sh behind file guards
# (#461 a Q3 extended the list past the original four — the rider once
# pinned the incompleteness green; #764 added git-protection-core.sh,
# the Git protection section's cross-lib; #777 added git-heal-core.sh,
# the git-heal section's pointer resolver); wsl-browser-bridge.sh's
# never-shadow probe is the optional surface the xdg call site
# command-v-guards; deploy-lib.sh rides the same shape (the xdg-open
# version gate xdg_shim_needed_for, issue #257's verdict-parity wave). Not the whole sh/ glob — its wrapper-side scripts
# define shell hooks (ddev(), note()) that are not status's callable
# surface. Token extraction stays line-separated: a
# tr -d '[:space:]()' concatenates every definition into one token and
# the loop goes vacuous (the #456 sabotage cycle found exactly that on
# the install twin, L4).
for _xl_rel in opencode-permissions-kit-lib/sh/git-check.sh \
    opencode-permissions-kit-lib/sh/ddev-migrate.sh \
    opencode-permissions-kit-lib/sh/ddev-handover.sh \
    opencode-permissions-kit-lib/sh/ddev-hosts.sh \
    opencode-permissions-kit-lib/sh/update-check.sh \
    opencode-permissions-kit-lib/sh/advisories.sh \
    opencode-permissions-kit-lib/sh/git-protection-core.sh \
    opencode-permissions-kit-lib/sh/git-heal-core.sh \
    opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh \
    opencode-permissions-kit-lib/sh/deploy-lib.sh; do
    _xl_lib="$SCRIPT_DIR/../../files/$_xl_rel"
    [ -f "$_xl_lib" ] || {
        _xl_missing="$_xl_missing (missing lib $_xl_rel)"
        continue
    }
    for _xl_fn in $(grep -oE '^[[:space:]]*[a-zA-Z_][a-zA-Z0-9_]*\(\)' "$_xl_lib" | tr -d '()'); do
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[^a-zA-Z0-9_])${_xl_fn}([^a-zA-Z0-9_(]|$)" ||
            continue
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[|;[:space:]])${_xl_fn}\(\)" &&
            continue
        printf '%s\n' "$_xl_combined" | grep -qF "command -v $_xl_fn" ||
            _xl_missing="$_xl_missing $_xl_fn"
    done
done
if [ -z "$_xl_missing" ]; then
    pass "every lib call site carries a command-v guard or stub (#456)"
else
    fail "lib functions called unguarded (no command -v, no stub):$_xl_missing (#456)"
fi
# The truncation gates this wave added, verbatim: present-but-truncated
# libs must land in a COUNTED warn row, not a silent skip — the row
# text is the user-visible contract (fix hint, #165 idiom).
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF 'ui_kv_warn "db dumps" "not checked — kit file sh/ddev-migrate.sh outdated (fix: sudo opk update)"'; then
    pass "db-dump truncation gate renders a counted warn row (#456)"
else
    fail "db-dump truncation gate must render a counted warn row (#456)"
fi
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF 'ui_kv_warn "ddev share" "not checked — kit file sh/ddev-handover.sh outdated (fix: sudo opk update)"'; then
    pass "share-scan truncation gate renders a counted warn row (#456)"
else
    fail "share-scan truncation gate must render a counted warn row (#456)"
fi
# #846 sweep: the ddev-share and hosts(win) rows render the scanned
# project paths and the parsed hostname list through the control-byte
# strip — source-pinned like the truncation gates around here (the
# behavioral drive is environment-dependent, the L4b class the next
# comment block documents for the hosts gate).
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF '"$(dirname "$_st_d")/.ddev" | tr -d' &&
    printf '%s\n' "$(live_src "$LIB")" | grep -qF '$_st_dkey: group-write missing' &&
    printf '%s\n' "$(live_src "$LIB")" | grep -qF '_st_mshow=$(printf' &&
    printf '%s\n' "$(live_src "$LIB")" | grep -qF 'hosts (win)" "$_st_dkey: missing $_st_mshow' &&
    printf '%s\n' "$(live_src "$LIB")" | grep -qF 'ddev-hosts-add $_st_hshow'; then
    pass "ddev-share + hosts(win) rows render the control-byte-stripped paths (#846)"
else
    fail "ddev-share + hosts(win) strip pins missing (#846)"
fi
# The #461 a Q3 sibling gates, same counted-warn contract: ddev-hosts,
# update-check, advisories — grep-pinned; the PATTERN itself is
# executed-pinned twice above (db-dump, share-scan). No hosts-gate
# executed twin: _st_ddev_win_hosts gates readiness behind
# [ -d /mnt/c ] absolute literals — a full-function drive is
# environment-dependent (vacuous on non-WSL CI, the L4b class), and
# weakening the extraction to reach the gate would pin a copy, not
# the code.
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF 'ui_kv_warn "kit update" "not checked — kit file sh/update-check.sh outdated (fix: sudo opk update)"'; then
    pass "update-check truncation gate renders a counted warn row (#461 a Q3)"
else
    fail "update-check truncation gate must render a counted warn row (#461 a Q3)"
fi
# #931: the channel renders scrubbed everywhere — the Channel row and
# both kit-update rows ride display twins; the raw value stays the tag
# probe's and fetch's operand.
check_live "channel row renders the charset-scrubbed stamp (#931)" \
    "$LIB" -Fq 'ui_kv "Channel" "$(printf'
check_live "kit-update channel twin armed (#931)" \
    "$LIB" -Fq '_ku_channel_show="$(printf'
check_live "kit-update pinned row renders the twin (#931)" \
    "$LIB" -Fq 'pinned to $_ku_channel_show'
check_live "kit-update current row renders the twin (#931)" \
    "$LIB" -Fq 'current — $VERSION on $_ku_channel_show'
# Fix wave a (#1066 round a A2): the git-protection section's storage
# rows ride the same scrub — twin arm + representative row fragments.
check_live "git-protection section storage twin armed (#1066 a A2)" \
    "$LIB" -Fq '_st_gp_stor_show="$(printf'
check_live "git-protection storage-missing row renders the twin (#1066 a A2)" \
    "$LIB" -Fq 'storage missing: $_st_gp_stor_show'
check_live "git-protection ON >0-project row renders the twin (#1066 a A2)" \
    "$LIB" -Fq 'nailed pointer layout (storage $_st_gp_stor_show)'
check_live "git-protection ON 0-project row renders the twin (#1066 b C2)" \
    "$LIB" -Fq 'ON — storage $_st_gp_stor_show; no project'
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF 'ui_kv_warn "advisories database" "not checked — kit file sh/advisories.sh outdated (fix: sudo opk update)"'; then
    pass "advisories truncation gate renders a counted warn row (#461 a Q3)"
else
    fail "advisories truncation gate must render a counted warn row (#461 a Q3)"
fi
if printf '%s\n' "$(live_src "$LIB")" |
    grep -qF 'ui_kv_warn "hosts (win)" "not checked — kit file sh/ddev-hosts.sh outdated (fix: sudo opk update)"'; then
    pass "hosts(win) truncation gate renders a counted warn row (#461 a Q3)"
else
    fail "hosts(win) truncation gate must render a counted warn row (#461 a Q3)"
fi
# Behavioral pins (L1, #456): the truncation gates EXECUTED, not just
# present — fresh child per gate, scratch tree carrying a present-but-
# truncated lib copy (the skew shape), controlled PATH (/usr/bin:/bin,
# tests/AGENTS.md "Test sandbox" controlled-PATH rule: the extracted
# code must not see a contributor's nvm & co),
# the warn row observed the way production renders it (stdout).
_gate_scratch="$(work_new)"
mkdir -p "${_gate_scratch:?}/lib/sh" "${_gate_scratch:?}/call/sh" "${_gate_scratch:?}/call/management"
printf '# truncated copy: definitions gone\n' >"${_gate_scratch:?}/lib/sh/ddev-migrate.sh"
printf '# truncated copy: definitions gone\n' >"${_gate_scratch:?}/call/sh/ddev-handover.sh"
_gate_ui="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
_gate_db_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    DEFAULT_USER=dev
    LIBDIR="$2/lib"
    PROJECTS_CONF=""
    eval "$3"
    _st_ddev_db_dumps
' x "$_gate_ui" "$_gate_scratch" "$(extract_func "$LIB" _st_ddev_db_dumps)" 2>&1)"
if printf '%s' "$_gate_db_out" | grep -qF 'sh/ddev-migrate.sh outdated'; then
    pass "db-dump gate fires on a truncated ddev-migrate.sh (executed, #456)"
else
    fail "db-dump gate must fire on a truncated ddev-migrate.sh (out=$_gate_db_out) (#456)"
fi
# S5 variant (#461 a): PARTIAL truncation — the trio (gap/projects/home)
# survives, only ddev_migrate_latest_dir (defined :651, ~500 lines after
# its caller) is gone. The pre-fix gate passed this shape and the gap
# probe rc-127'd inside $(…) with no counted row.
printf '# partial: trio present, callee gone\nddev_migrate_gap() { :; }\nddev_migrate_projects() { :; }\nddev_migrate_home() { :; }\n' \
    >"${_gate_scratch:?}/lib/sh/ddev-migrate.sh"
_gate_db2_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    DEFAULT_USER=dev
    LIBDIR="$2/lib"
    PROJECTS_CONF=""
    eval "$3"
    _st_ddev_db_dumps
' x "$_gate_ui" "$_gate_scratch" "$(extract_func "$LIB" _st_ddev_db_dumps)" 2>&1)"
if printf '%s' "$_gate_db2_out" | grep -qF 'sh/ddev-migrate.sh outdated'; then
    pass "db-dump gate fires when ONLY ddev_migrate_latest_dir is missing (executed, #461 a S5)"
else
    fail "db-dump gate must fire on the latest_dir-only truncation (out=$_gate_db2_out) (#461 a S5)"
fi
# OPENCODE_USER names a nonexistent user so the uid guard enters the
# scan arm deterministically on every host (an environment-dependent
# pin is vacuous somewhere, L4b).
_gate_share_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    OPENCODE_USER=nosuchopkuser456
    ST_CALL_DIR="$2/call/management"
    LIBDIR="$2/lib"
    PROJECTS_CONF=""
    eval "$3"
    _st_ddev_share_scan
' x "$_gate_ui" "$_gate_scratch" "$(extract_func "$LIB" _st_ddev_share_scan)" 2>&1)"
if printf '%s' "$_gate_share_out" | grep -qF 'sh/ddev-handover.sh outdated'; then
    pass "share-scan gate fires on a truncated ddev-handover.sh (executed, #456)"
else
    fail "share-scan gate must fire on a truncated ddev-handover.sh (out=$_gate_share_out) (#456)"
fi

# (#1099 b D1) the tri-state contract EXECUTED at the caller: a skipped
# (rc 2) leg must render the COUNTED warn row — the #165 class (a scan
# that could not run must not vanish behind a green summary). The
# detection lib is the scratch truncated copy (definitions gone, so the
# child's own stub is the only ddev_reshare_needed definition command-v
# can see); the stub answers 2 with a cause whose fragment no other row
# carries (arm discrimination), the real ui helpers render, and the
# tally marker proves the row COUNTED (UI_ROWS_WARN bumped).
printf '%s\n' "${_gate_scratch:?}/proj" >"${_gate_scratch:?}/projects.conf"
mkdir -p "${_gate_scratch:?}/proj/.ddev"
# Both functions eval: the share scan calls _st_ddev_scan (the walk
# helper), which the single-function extraction would leave undefined.
_gate_d1_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    OPENCODE_USER=nosuchopkuser456
    ST_CALL_DIR="$2/call/management"
    LIBDIR="$2/lib"
    PROJECTS_CONF="$2/projects.conf"
    ddev_reshare_needed() {
        _drn_note="group-write check skipped (find: boom)"
        return 2
    }
    eval "$3"
    eval "$4"
    _st_ddev_share_scan
    printf "TALLY=%s\n" "${UI_ROWS_WARN:-0}"
' x "$_gate_ui" "$_gate_scratch" "$(extract_func "$LIB" _st_ddev_share_scan)" "$(extract_func "$LIB" _st_ddev_scan)" 2>&1)"
if printf '%s' "$_gate_d1_out" | grep -qF 'group-write check skipped (find: boom)' &&
    printf '%s' "$_gate_d1_out" | grep -qF 'TALLY=1'; then
    pass "share scan: a skipped (rc 2) leg renders the counted warn row (#1099 b D1)"
else
    fail "share scan: rc-2 counted row missing (#1099 b D1; out=$_gate_d1_out)"
fi

# (#942) executed hostile drive through the share scan's fix hint: the
# hint row is a paste-me command, and the scan-derived project name is
# only control-byte-stripped — a planted quote/backtick/$ byte survives
# the strip and would break the printed quotes of the pasted line, which
# does the sudo hop itself (the #824/#925 D4 placeholder class). The
# detection lib is a scratch stub here: the drive's subject is the
# RENDER row, not the detector (that one is driven in
# test-ddev-as-opencode.sh), so the drive needs no user-owned fixture
# and stays host-shape-free. The sh -c sources ui.sh (the real render
# helpers) and status-core.sh (the extracted function's scan helper
# _st_ddev_scan) beside the extracted function itself. The assertion
# scope is the extracted hint
# ROW — the warn row above legitimately renders the (tr-stripped) path
# for the operator to copy.
_942_work="$(work_new)"
_942_name='q"`;$(touch PWNED942); #'
mkdir -p "${_942_work:?}/roots/r/$_942_name/.ddev" "${_942_work:?}/lib/sh"
printf 'ddev_reshare_needed() { return 0; }\n' >"${_942_work:?}/lib/sh/ddev-handover.sh"
printf '%s\n' "$_942_work/roots/r" >"${_942_work:?}/projects.conf"
_942_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    . "$4"
    OPENCODE_USER=nosuchopkuser456
    ST_CALL_DIR="$2/call/management"
    LIBDIR="$2/lib"
    PROJECTS_CONF="$2/projects.conf"
    eval "$3"
    _st_ddev_share_scan
' x "$_gate_ui" "$_942_work" "$(extract_func "$LIB" _st_ddev_share_scan)" "$LIB" 2>&1)"
_942_hint="$(printf '%s\n' "$_942_out" | grep -- 'opk ensure-shared' || true)"
if printf '%s' "$_942_hint" | grep -qF 'opk ensure-shared "<project>/.ddev"' &&
    ! printf '%s' "$_942_hint" | grep -qF 'PWNED942' &&
    ! printf '%s' "$_942_hint" | grep -qF 'q"`' &&
    [ ! -e "${_942_work:?}/roots/r/$_942_name/PWNED942" ]; then
    pass "hostile project name through the share-scan fix hint: placeholder, no hostile bytes (#942)"
else
    fail "hostile project name through the share-scan fix hint: placeholder, no hostile bytes (#942) (out=$_942_out)"
fi

# --- 7c. checkout-first lib resolution: db-dumps, hosts(win), advisories (#936) -----
# The vintage-mixing fix (#936 U2 + round-2 U1): the db-dumps, hosts(win)
# and advisories-database rows resolve their libs CHECKOUT-FIRST now --
# the 0.0.46a F4 discipline the share-scan and update-check siblings
# already follow. A checkout run (ST_CALL_DIR at the scratch checkout's
# management dir) against an OLDER deployed lib (LIBDIR at a scratch
# tree whose copy lacks the probe functions -- the deployed vintage's
# truncation shape) must render the CHECKOUT vintage's verdicts, never
# the deployed lib's false "outdated (fix: sudo opk update)" row (opk
# update pulls from KIT_CHANNEL, not the checkout -- the old advice
# dead-ended). Sabotage target per pin: the resolver line's checkout
# candidate in sh/status-core.sh (reverting it to deployed-only re-fires
# the outdated row and loses the marker).
_936="$(work_new)"
mkdir -p "${_936:?}/lib/sh" "${_936:?}/call/sh" "${_936:?}/call/management" \
    "${_936:?}/roots/r/proj/.ddev"
# Deployed vintage: truncated (definitions gone). Checkout vintage: the
# probe functions present, answering markers the deployed stub cannot
# produce (arm discrimination, L4).
printf '# truncated copy: definitions gone\n' >"${_936:?}/lib/sh/ddev-migrate.sh"
printf 'ddev_migrate_gap() { printf "CHKOUT-DUMPS 0 0\\n"; }\n' \
    >"${_936:?}/call/sh/ddev-migrate.sh"
printf 'ddev_migrate_projects() { :; }\nddev_migrate_home() { :; }\nddev_migrate_latest_dir() { :; }\n' \
    >>"${_936:?}/call/sh/ddev-migrate.sh"
printf '%s\n' "$_936/roots/r" >"${_936:?}/projects.conf"
# db-dumps: the checkout stub's gap probe answers the marker; the row
# renders it through _st_dbdump_gap's INCOMPLETE row (both functions
# extracted -- the single-function extraction would leave the callee
# undefined, the #1099 b D1 note's shape).
_936_db_out="$(PATH='/usr/bin:/bin' sh -c '
    . "$1"
    DEFAULT_USER=dev
    ST_CALL_DIR="$2/call/management"
    LIBDIR="$2/lib"
    PROJECTS_CONF="$2/projects.conf"
    eval "$3"
    eval "$4"
    _st_ddev_db_dumps
' x "$_gate_ui" "$_936" "$(extract_func "$LIB" _st_ddev_db_dumps)" "$(extract_func "$LIB" _st_dbdump_gap)" 2>&1)"
if printf '%s' "$_936_db_out" | grep -qF 'CHKOUT-DUMPS' &&
    ! printf '%s' "$_936_db_out" | grep -qF 'sh/ddev-migrate.sh outdated'; then
    pass "db-dumps: checkout run against an older deployed lib renders the checkout verdict (#936)"
else
    fail "db-dumps: checkout-first vintage resolution broken (out=$_936_db_out) (#936)"
fi
# hosts(win): same fixture shape. The readiness guard needs /mnt/c with
# the real Windows hosts file -- environment-dependent (WSL hosts only),
# so the leg skips with a named marker where the mount is absent
# (learnings L4(b) marking duty -- the house skip-echo idiom this suite
# uses at the ACL arms) and the resolver wiring pin in
# test-stdin-anchor.sh carries the non-WSL hosts.
if [ -d /mnt/c ] && [ -f /mnt/c/Windows/System32/drivers/etc/hosts ]; then
    printf '# truncated copy: definitions gone\n' >"${_936:?}/lib/sh/ddev-hosts.sh"
    printf 'ddev_hosts_missing() { echo "CHKOUT-HOSTS"; }\n' >"${_936:?}/call/sh/ddev-hosts.sh"
    _936_wh_out="$(PATH='/usr/bin:/bin' sh -c '
        . "$1"
        DEFAULT_USER=dev
        OPENCODE_USER=nosuchopkuser456
        ST_CALL_DIR="$2/call/management"
        LIBDIR="$2/lib"
        PROJECTS_CONF="$2/projects.conf"
        eval "$3"
        eval "$4"
        _st_ddev_win_hosts
    ' x "$_gate_ui" "$_936" "$(extract_func "$LIB" _st_ddev_win_hosts)" "$(extract_func "$LIB" _st_ddev_scan)" 2>&1)"
    if printf '%s' "$_936_wh_out" | grep -qF 'CHKOUT-HOSTS' &&
        ! printf '%s' "$_936_wh_out" | grep -qF 'sh/ddev-hosts.sh outdated'; then
        pass "hosts(win): checkout run against an older deployed lib renders the checkout verdict (#936)"
    else
        fail "hosts(win): checkout-first vintage resolution broken (out=$_936_wh_out) (#936)"
    fi
else
    echo "skip: hosts(win) vintage leg needs /mnt/c with the Windows hosts file — the resolver wiring pin (test-stdin-anchor.sh) carries the non-WSL hosts (#1107 a F2)"
fi
# advisories: the deployed vintage is the truncated stub; the checkout
# vintage is the REAL shipped database (copied beside the scratch
# management dir). The section then renders its healthy verdict through
# the stub binary -- the section-6 fixture shape (controlled PATH: no
# sudo/timeout/curl, the privilege probes degrade deterministically).
# cut/sort/tail/tr ride the harness PATH since #1000 U9: real
# dependencies of the shipped advisories internals (the #1108 note on
# the section-6 fixture names the silent-failure record).
printf '# truncated copy: definitions gone\n' >"${_936:?}/lib/sh/advisories.sh"
cp "$REPO_FILES/sh/advisories.sh" "${_936:?}/call/sh/advisories.sh"
mkdir -p "${_936:?}/lib/bin" "${_936:?}/libbin"
# The #955 guard (#970 T5): a listed tool missing from the host shrinks
# the stub, never an empty ln source under set -e.
for _t in stat grep sed head cut sort tail tr sh; do
    command -v "$_t" >/dev/null 2>&1 || continue
    ln -s "$(command -v "$_t")" "${_936:?}/libbin/$_t"
done
printf '#!/bin/sh\necho "opencode version 9.9.9"\n' >"${_936:?}/lib/bin/opencode"
chmod 755 "${_936:?}/lib/bin/opencode"
_936_adv_out="$(PATH="${_936:?}/libbin" NO_COLOR=1 sh -c '
    . "$1"
    ST_CALL_DIR="$2/call/management"
    LIBDIR="$2/lib"
    VERSION=0.0.0
    OPENCODE_USER=nosuchopkuser456
    eval "$3"
    status_section_advisories
' x "$_gate_ui" "$_936" "$(extract_func "$LIB" status_section_advisories)" 2>&1)"
if printf '%s' "$_936_adv_out" | grep -qF 'no known advisory affects this install' &&
    ! printf '%s' "$_936_adv_out" | grep -qF 'sh/advisories.sh outdated'; then
    pass "advisories: checkout run against an older deployed lib renders the checkout verdict (#936)"
else
    fail "advisories: checkout-first vintage resolution broken (out=$_936_adv_out) (#936)"
fi

# --- 8. Git protection section (issue #764 topic 2) ---------------------------------
# status_section_git_protection at function level: the real status-core
# plus the real git-protection core, the ui helpers stubbed to tagged
# lines (the tag IS the severity), a scratch conf / storage /
# install.conf, and the lsattr marker stub of test-git-protection-core
# (the i flag reads a "<path>.nailed" marker — the real flag needs
# root to set). Every row the section renders carries a fix command
# or is a state row; the not-enabled states are COUNTED warnings with
# no project rows (maintainer decision, #764).
GP_CORE="$REPO_FILES/sh/git-protection-core.sh"
_gpc_work="$(work_new)"
mkdir -p "$_gpc_work/bin" "$_gpc_work/roots/r1/sub" "$_gpc_work/roots/r2" "$_gpc_work/storage"
cat >"$_gpc_work/bin/lsattr" <<'EOF'
#!/bin/sh
if [ -e "$1.nailed" ]; then
    printf -- "----i---------e------- %s\n" "$1"
else
    printf -- "--------------e------- %s\n" "$1"
fi
EOF
chmod 755 "$_gpc_work/bin/lsattr"
_gpc_repo() { # a scratch repo with one commit (identity inline)
    mkdir -p "$1"
    git -C "$1" init -q
    printf 'hello\n' >"$1/file.txt"
    git -C "$1" add file.txt
    git -C "$1" -c user.email=t@e.st -c user.name=t commit -qm c1
}
_gpc_repo "$_gpc_work/roots/r1/top"
_gpc_repo "$_gpc_work/roots/r1/sub/nested"
_gpc_repo "$_gpc_work/roots/r1/unnailedp"
rm -rf "${_gpc_work:?}/roots/r1/unnailedp/.git"
mkdir -p "$_gpc_work/storage/unnailedp.git" "$_gpc_work/storage/orphan1.git"
printf 'gitdir: %s\n' "$_gpc_work/storage/unnailedp.git" >"$_gpc_work/roots/r1/unnailedp/.git"
mkdir -p "$_gpc_work/roots/r1/wtreg/.git"
_gpc_repo "$_gpc_work/roots/r2/nailedp"
rm -rf "${_gpc_work:?}/roots/r2/nailedp/.git"
mkdir -p "$_gpc_work/storage/nailedp.git"
printf 'gitdir: %s\n' "$_gpc_work/storage/nailedp.git" >"$_gpc_work/roots/r2/nailedp/.git"
touch "$_gpc_work/roots/r2/nailedp/.git.nailed"
printf '%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$_gpc_work/storage" >"$_gpc_work/install.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$_gpc_work/install-declined.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$_gpc_work/no-such-storage" >"$_gpc_work/install-nodir.conf"
_gpc_run() { # <real|none|trunc> <install.conf> [VAR=VALUE ...] -> rows on stdout, stderr apart
    _gpc_mode=$1 _gpc_ic=$2
    shift 2
    (
        PATH="$_gpc_work/bin:$STUB:$PATH"
        export PATH NO_COLOR=1
        # env carries the scratch seams (plus the caller's extras, if
        # any) into a fresh sh mirroring status.sh's own shell flags:
        # set -u yes, set -e no (the report is fail-soft by design).
        env GP_CONF="$_gpc_work/projects.conf" GP_CONF_RELAX=1 INSTALL_CONF="$_gpc_ic" "$@" sh -cu '
            . "$1"
            case "$2" in
                real) . "$3" ;;
                trunc) _gp_storage() { :; } ;;
            esac
            ui_section() { echo "section: $*"; }
            ui_kv() { echo "kv: $1 $2"; }
            ui_kv_ok() { echo "kv-ok: $1 $2"; }
            ui_kv_warn() { echo "kv-warn: $1 $2"; }
            ui_kv_bad() { echo "kv-bad: $1 $2"; }
            ui_detail() { echo "detail: $*"; }
            status_section_git_protection
        ' _ "$LIB" "$_gpc_mode" "$GP_CORE"
    ) 2>"$_gpc_work/err"
}
_gpc_tag() { # <tag> -> number of rows carrying it
    printf '%s\n' "$_gpc_out" | grep -c "^$1: " || true
}

# a) cross-lib call-site guard: no core at all, and a PARTIAL skew
# (the #461 a S5 shape — only _gp_storage survives) — both land in the
# COUNTED warn row, never a silently dropped section (an undefined
# call would rc-127 under status.sh's set -u without set -e). The
# literal spans the row's dq-splice wrap: the unwrapped phrase pinned
# whole is the execution proof that the wrap is byte-identical.
_gpc_full='not checked — kit file sh/git-protection-core.sh missing, outdated or unreadable (fix: sudo opk update)'
_gpc_out=$(_gpc_run none "$_gpc_work/install.conf" || true)
if printf '%s' "$_gpc_out" | grep -qF "kv-warn: git-protection $_gpc_full" &&
    [ "$(_gpc_tag kv-warn)" = 1 ] && [ "$(_gpc_tag kv-bad)" = 0 ]; then
    pass "git-protection section: missing core renders the counted warn row (#764)"
else
    fail "git-protection section: missing core (out=$_gpc_out)"
fi
_gpc_out=$(_gpc_run trunc "$_gpc_work/install.conf" || true)
if printf '%s' "$_gpc_out" | grep -qF "kv-warn: git-protection $_gpc_full" &&
    [ "$(_gpc_tag kv-warn)" = 1 ]; then
    pass "git-protection section: a partially skewed core (one helper left) is caught too (#764)"
else
    fail "git-protection section: partial skew (out=$_gpc_out)"
fi

# b) not enabled: ONE counted warning naming the enable command, no
# project rows — the classic layout is not a finding before the
# opt-in, the open arm is.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$_gpc_work/install-nokey.conf"
_gpc_out=$(_gpc_run real "$_gpc_work/install-nokey.conf" || true)
if printf '%s' "$_gpc_out" | grep -qF 'kv-warn: git-protection not configured — every project keeps a classic .git' &&
    printf '%s' "$_gpc_out" | grep -qF 'detail: run: sudo opk git-protection on' &&
    [ "$(_gpc_tag kv-warn)" = 1 ] && [ "$(_gpc_tag kv-bad)" = 0 ] &&
    ! printf '%s' "$_gpc_out" | grep -qF 'classic .git (unprotected'; then
    pass "git-protection section: not configured = one counted warning, no project rows (#764)"
else
    fail "git-protection section: not-configured arm (out=$_gpc_out)"
fi
_gpc_full='declined (GITDIR_STORAGE=none) — every project keeps a classic .git (wholesale swap possible)'
_gpc_out=$(_gpc_run real "$_gpc_work/install-declined.conf" || true)
if printf '%s' "$_gpc_out" | grep -qF "kv-warn: git-protection $_gpc_full" &&
    printf '%s' "$_gpc_out" |
    grep -qF 'detail: run: sudo opk git-protection on (the command replaces the decline marker)' &&
    [ "$(_gpc_tag kv-warn)" = 1 ] && [ "$(_gpc_tag kv-bad)" = 0 ] &&
    ! printf '%s' "$_gpc_out" | grep -qF 'classic .git (unprotected'; then
    pass "git-protection section: declined = one counted warning naming the one-command enable (#764)"
else
    fail "git-protection section: declined arm (out=$_gpc_out)"
fi

# S1 (#775 a): a refused enumeration (rc 2) replaces the OK-claim row
# with a counted warn — `opk status` never reports health over a sweep
# that could not enumerate (the broken-python3 stub drives the
# refusal; the notes rows below the warn name the cause).
mkdir -p "$_gpc_work/badpy"
printf '#!/bin/sh\nexit 1\n' >"$_gpc_work/badpy/python3"
chmod 755 "$_gpc_work/badpy/python3"
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" PATH="$_gpc_work/badpy:$PATH" || true)
if [ "$(_gpc_tag kv-warn)" -ge 1 ] &&
    printf '%s' "$_gpc_out" | grep -qF 'project rows unavailable — the enumeration refused' &&
    ! printf '%s' "$_gpc_out" | grep -qF 'kv-ok: git-protection ON'; then
    pass "git-protection section: a refused enumeration renders the counted warn, no OK claim (#775 a S1)"
else
    fail "git-protection section: refused-enum arm (out=$_gpc_out)"
fi
# B1 (#775 b): the refused enumeration must also skip the ORPHAN pass
# — the reference list stayed empty, and running the pass would label
# every storage child (the fixture has three) "unreferenced", a
# positive claim over a tree the run could not enumerate.
if ! printf '%s' "$_gpc_out" | grep -qF 'unreferenced storage entry'; then
    pass "git-protection section: no orphan claims over a refused enumeration (#775 b B1)"
else
    fail "git-protection section: orphan rows over refused enumeration (out=$_gpc_out)"
fi

# c) enabled with deviations: the state row counts the protected
# projects, classic rows are alerts and unnailed rows warnings — each
# with its command and path — and no per-project green row, no
# worktree-registration line and nothing on stderr (the core's notes
# re-render as detail rows). `${_gpc_sto:?}` inside the expected
# string: the sandbox floor walks message prose on live lines too
# (#630) — a literal `rm` next to a `"$VAR/suffix"` in one statement
# reads as an unguarded deletion.
_gpc_r1="$_gpc_work/roots/r1"
_gpc_sto="$_gpc_work/storage"
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" || true)
if printf '%s' "$_gpc_out" | grep -qF "kv: git-protection ON — storage $_gpc_sto; no project under the configured roots is nailed yet" &&
    printf '%s' "$_gpc_out" | grep -qF "kv-bad: $_gpc_r1/top classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_gpc_out" | grep -qF " -- run: sudo opk git-protection adopt $_gpc_r1/top" &&
    printf '%s' "$_gpc_out" | grep -qF " -- run: sudo opk git-protection adopt $_gpc_r1/sub/nested" &&
    printf '%s' "$_gpc_out" |
    grep -qF "kv-warn: $_gpc_r1/unnailedp pointer, NOT nailed (run: sudo opk git-protection nail $_gpc_r1/unnailedp)" &&
    [ "$(_gpc_tag kv-bad)" = 2 ] && [ "$(_gpc_tag kv-warn)" = 1 ] && [ "$(_gpc_tag kv-ok)" = 0 ] &&
    ! printf '%s' "$_gpc_out" | grep -qF 'pointer + nailed' &&
    ! printf '%s' "$_gpc_out" | grep -qF 'worktree registration' &&
    printf '%s' "$_gpc_out" | grep -qF "kv: $_gpc_sto/orphan1.git unreferenced storage entry" &&
    printf '%s' "$_gpc_out" | grep -qF "detail: inspect, then remove: sudo rm -rf ${_gpc_sto:?}/orphan1.git" &&
    [ ! -s "$_gpc_work/err" ]; then
    pass "git-protection section: enabled rows = state + alert/warn deviations with commands + INFO orphans (#764)"
else
    fail "git-protection section: enabled arm (out=$_gpc_out err=$(cat "${_gpc_work:?}/err"))"
fi

# d) all protected: one green state row carrying the count, no finding.
printf '%s\n' "$_gpc_work/roots/r2" >"$_gpc_work/projects.conf"
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" || true)
if printf '%s' "$_gpc_out" |
    grep -qF "kv-ok: git-protection ON — 1 project(s) on the nailed pointer layout (storage $_gpc_sto)" &&
    [ "$(_gpc_tag kv-ok)" = 1 ] && [ "$(_gpc_tag kv-warn)" = 0 ] && [ "$(_gpc_tag kv-bad)" = 0 ] &&
    ! printf '%s' "$_gpc_out" | grep -qF 'nailedp pointer'; then
    pass "git-protection section: an all-nailed root renders one green state row, no per-project rows (#764)"
else
    fail "git-protection section: all-nailed arm (out=$_gpc_out)"
fi
printf '%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"

# d2) enabled with NO pointer into the storage (#765 a M1): the
# reference list is pre-created by the section — _gp_projects only
# appends to it — so a healthy host renders no "check skipped"
# warning, and a storage entry nothing points at is listed (the
# orphan pass used to skip exactly when no live pointer existed).
mkdir -p "$_gpc_work/roots/r7"
printf '%s\n' "$_gpc_work/roots/r7" >"$_gpc_work/projects.conf"
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" || true)
printf '%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"
if printf '%s' "$_gpc_out" |
    grep -qF "kv: git-protection ON — storage $_gpc_sto; no project under the configured roots is nailed yet" &&
    ! printf '%s' "$_gpc_out" | grep -qF 'check skipped' &&
    [ "$(_gpc_tag kv-warn)" = 0 ] && [ "$(_gpc_tag kv-bad)" = 0 ] &&
    printf '%s' "$_gpc_out" | grep -qF "kv: $_gpc_sto/orphan1.git unreferenced storage entry" &&
    printf '%s' "$_gpc_out" | grep -qF "inspect, then remove: sudo rm -rf ${_gpc_sto:?}/orphan1.git"; then
    pass "git-protection section: no pointer into the storage -> no skip warning, orphan listed (#765 a M1)"
else
    fail "git-protection section: zero-pointer arm (out=$_gpc_out)"
fi

# d3) the core's own scan note carries one prefix (#765 a M3). Root-
# hermetic: a root suite user reads the 000 subtree, so the note
# never fires there.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$_gpc_work/roots/r8/locked/sub"
    chmod 000 "$_gpc_work/roots/r8/locked/sub"
    printf '%s\n' "$_gpc_work/roots/r8" >"$_gpc_work/projects.conf"
    _gpc_out=$(_gpc_run real "$_gpc_work/install.conf" || true)
    chmod 755 "$_gpc_work/roots/r8/locked/sub"
    printf '%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"
    if printf '%s' "$_gpc_out" |
        grep -qF 'detail: git-protection: scan may be incomplete under' &&
        ! printf '%s' "$_gpc_out" | grep -qF 'git-protection: git-protection:' &&
        [ ! -s "$_gpc_work/err" ]; then
        pass "git-protection section: the core's scan note renders with one prefix (#765 a M3)"
    else
        fail "git-protection section: doubled-prefix arm (out=$_gpc_out)"
    fi
else
    echo "  SKIP  scan-note prefix arm needs a non-root suite user (#765 a M3)"
fi

# e) enabled but the storage dir is gone: a counted row, and the
# classic command becomes `on` (adopt would refuse).
_gpc_out=$(_gpc_run real "$_gpc_work/install-nodir.conf" || true)
if printf '%s' "$_gpc_out" |
    grep -qF "kv-warn: git-protection storage missing: $_gpc_work/no-such-storage — pointer projects cannot" &&
    printf '%s' "$_gpc_out" | grep -qF 'detail: re-create it: sudo opk git-protection on' &&
    printf '%s' "$_gpc_out" | grep -qF "kv-bad: $_gpc_r1/top classic .git (unprotected -- the mv .git arm) -- run: sudo opk git-protection on" &&
    ! printf '%s' "$_gpc_out" | grep -qF 'git-protection adopt' &&
    ! printf '%s' "$_gpc_out" | grep -qF 'unreferenced storage entry'; then
    pass "git-protection section: a missing storage dir warns, switches the classic command to on, lists no orphans (#764)"
else
    fail "git-protection section: missing-storage arm (out=$_gpc_out)"
fi

# f) the core's stderr never leaks raw (the --short one-line
# contract): a refused conf line re-renders as a detail row. Enabled
# conf — only the enabled arm reaches the classification pass whose
# notes this captures.
printf 'relative/path\n%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" || true)
printf '%s\n' "$_gpc_work/roots/r1" >"$_gpc_work/projects.conf"
if printf '%s' "$_gpc_out" | grep -qF 'detail: git-protection: refused-conf not an absolute root' &&
    [ ! -s "$_gpc_work/err" ]; then
    pass "git-protection section: the core's stderr re-renders as a detail row, stderr stays empty (#764)"
else
    fail "git-protection section: stderr capture (out=$_gpc_out err=$(cat "$_gpc_work/err"))"
fi

# g) a failed scratch allocation is a counted row, never a dropped
# section (the #674 b D3 twin — TMPDIR points nowhere, mktemp -d dies).
_gpc_out=$(_gpc_run real "$_gpc_work/install.conf" "TMPDIR=$_gpc_work/no-such-dir" || true)
if printf '%s' "$_gpc_out" | grep -qF 'kv-warn: git-protection project rows unavailable (mktemp failed)' &&
    [ "$(_gpc_tag kv-bad)" = 0 ]; then
    pass "git-protection section: mktemp failure degrades into a counted row (#764)"
else
    fail "git-protection section: mktemp arm (out=$_gpc_out)"
fi

# h) entry wiring: status.sh resolves the core checkout-first (the
# ui.sh / git-check.sh resolver shape) — a deployed-first lookup would
# run an older core against a checkout's status-core.
if live_src "$STATUS_ENTRY" | grep -qF 'GIT_PROTECTION_CORE="$ST_CALL_DIR/../sh/git-protection-core.sh"' &&
    live_src "$STATUS_ENTRY" | grep -qF '. "$GIT_PROTECTION_CORE"'; then
    pass "status.sh resolves sh/git-protection-core.sh checkout-first and sources it (#764)"
else
    fail "status.sh must resolve + source sh/git-protection-core.sh checkout-first (#764)"
fi
# Order pinned (#998): checkout-first is a textual order — the checkout
# assignment must precede the LIBDIR fallback (swapped, a deployed-
# first lookup would run an older core against a checkout's status-core
# while both literals above stay green). Missing anchor fails loud.
_st_ck_ln=$(live_src "$STATUS_ENTRY" |
    grep -nF 'GIT_PROTECTION_CORE="$ST_CALL_DIR/../sh/git-protection-core.sh"' |
    head -1 | cut -d: -f1) || true
_st_fb_ln=$(live_src "$STATUS_ENTRY" |
    grep -nF 'GIT_PROTECTION_CORE="$LIBDIR/sh/git-protection-core.sh"' |
    head -1 | cut -d: -f1) || true
if [ -n "$_st_ck_ln" ] && [ -n "$_st_fb_ln" ] && [ "$_st_ck_ln" -lt "$_st_fb_ln" ]; then
    pass "status.sh git-protection resolver prefers checkout (order: checkout $_st_ck_ln < fallback $_st_fb_ln, #764)"
else
    fail "status.sh git-protection checkout-first order violated""\
 (checkout: ${_st_ck_ln:-missing}, fallback: ${_st_fb_ln:-missing}, #764)"
fi

# --- progress tee under hostile PYTHONHOME (#249) ---------------------------------
# _st_progress_tee runs `python3 -I` on the scan pipeline: a poisoned
# PYTHONHOME must not kill the progress display (or corrupt the stream
# it reports on — passthrough must stay byte-exact).
_tee_out=$(printf 'a\0b\0c\0' | PYTHONHOME="$WORK/nonexistent-py-home" \
    sh -c '. "$1" && _st_progress_tee label' _ "$LIB" 2>/dev/null |
    od -An -tx1 | tr -s ' ')
if [ "$_tee_out" = " 61 00 62 00 63 00" ]; then
    pass "progress tee: hostile PYTHONHOME leaves the stream intact (-I, #249)"
else
    fail "progress tee must ignore PYTHONHOME under -I (got [$_tee_out]) (#249)"
fi

# --- scan-root readability gate (#322) --------------------------------------------
# A registered root that is missing (or unreadable for the caller) used
# to scan EMPTY — the report rendered its rows over that tree as a
# false-clean. The gate renders a counted warn and skips just that
# root. Root-hermetic: runs as the suite user; skipped when the suite
# itself runs as root (a root caller reads everything).
if [ "$(id -u)" != 0 ]; then
    _srw="$(work_new)"
    mkdir -p "$_srw/locked"
    chmod 000 "$_srw/locked"
    _srw_out=$(
        UI_SILENT=1 sh -c '. "$1"
            ui_kv_warn() { echo "warn: $1 $2"; }
            _st_ddev_scan "ddev share" "$2/locked" "$2/out"
            echo "outfile-lines=$(wc -l <"$2/out" 2>/dev/null || echo 0)"
        ' _ "$LIB" "$_srw" 2>&1
    )
    chmod 755 "$_srw/locked"
    if printf '%s\n' "$_srw_out" | grep -qF 'warn: ddev share scan skipped — root unreadable' &&
        printf '%s\n' "$_srw_out" | grep -qF 'outfile-lines=0'; then
        pass "scan root gate: unreadable root warns and skips instead of scanning empty (#322)"
    else
        fail "unreadable scan root must warn, not false-clean (out=$_srw_out) (#322)"
    fi
else
    echo "  SKIP  scan root gate needs a non-root suite user (root reads everything) (#322)"
fi

# --- sweep floor: status-core's four sites run isolated (#249; the
# tree-wide absence pin in test-update-core.sh is the ceiling) --------
_pc=$(live_src "$LIB" | grep -c 'python3 -I' || true)
if [ "${_pc:-0}" -ge 4 ]; then
    pass "sweep floor: status-core.sh python3 calls run -I ($_pc site(s), #249)"
else
    fail "status-core.sh must run its 4 python3 sites with -I (found ${_pc:-0}) (#249)"
fi

# --- #248 sibling copy: the local _opk_timeout_ok executes its failure path -------
# Same probe as update-core.sh (kept in sync per the copies' comments);
# the broken-timeout arm runs against THIS copy so a drifted sibling
# cannot ride on the twin's pin. Arms: broken timeout -> rc 1 (the
# fallback arm), the suite's own healthy PATH -> rc 0 (the bounded arm).
_TO2="$(work_new)"
mkdir -p "$_TO2/bin"
printf '#!/bin/sh\nexit 1\n' >"$_TO2/bin/timeout"
chmod +x "$_TO2/bin/timeout"
if PATH="$_TO2/bin:/usr/bin:/bin" sh -c '. "$1" && ! _opk_timeout_ok' _ "$LIB" &&
    sh -c '. "$1" && _opk_timeout_ok' _ "$LIB"; then
    pass "status-core timeout probe: broken timeout degrades, healthy passes (#248)"
else
    fail "the status-core timeout probe must discriminate broken vs healthy (#248)"
fi

# --- #660 M6 wiring: every projects.conf reader in this lib skips '#'-lines ------
# The projects-section pin (test-status.sh) covers the false-red arm
# behaviorally; the share/hosts loops and the db-dump root argv have no
# observable row change (comments already skipped silently via [ -d ]) --
# their comment tolerance is pinned at the wiring level so a future gate
# reorder cannot flip an annotation into a verdict or an operand. The
# one-line case tail is identical in all three loops; the db-dump argv
# leg is a COUNT pin on purpose (#670 a L4): the quote-free `grep -v -e`
# fragment also matches the systemd-private filter line (status-core's
# `done | grep -v -e '/systemd-private-' ...`) — presence alone stayed
# green over a reverted db-dump line, == 2 discriminates (a regressed
# dbdump line loses the `grep -v -e` spelling entirely).
_pc6=$(live_src "$LIB" | grep -cF "in '#'*) continue ;; esac" || true)
_pc6b=$(live_src "$LIB" | grep -cF 'grep -v -e' || true)
if [ "${_pc6:-0}" = 3 ] &&
    [ "${_pc6b:-0}" = 2 ] &&
    live_src "$LIB" | grep -qF 'grep -cv -e'; then
    pass "projects/share/hosts loops, count and db-dump argv exclude '#'-lines (#660 M6)"
else
    fail "every projects.conf reader must exclude '#'-lines (loops: ${_pc6:-0} of 3, grep -v -e: ${_pc6b:-0} of 2) (#660 M6)"
fi

# --- issue #810: the status hint rows carry the sudo spelling ----------------
# The ddev-runtime remediation rows must be followable verbatim; their
# sibling rows ('fix: sudo opk update') were already aligned.
if live_src "$LIB" | grep -qF "missing — run 'sudo opk update' to deploy" &&
    live_src "$LIB" | grep -qF "not hooked — run 'sudo opk update'"; then
    pass "ddev hint rows name 'sudo opk update' (issue #810)"
else
    fail "ddev hint rows lost the sudo spelling (issue #810)"
fi

# Review a A2 (#875): the status renderer's two blocking pointer reads
# (the registration gitdir head, the worktree pointer sed — the
# doctor twins) carry regular-file re-checks — race-window gates are
# unreachable behaviorally without racing the pass, so the pins are
# NR-compare order pins over live source (the #1023 shape, issue
# #1195): each re-check line must sit ahead of its blocking read and a
# missing anchor reds loud; the count leg keeps the old dimension (the
# bref needle matches the elif + the re-check = 2).
_osb_lines="$(live_src "$LIB" | grep -nF -e 'if [ ! -f "$_st_gh_bg" ]; then' -e '_st_gh_bref=$(head' || true)"
_osb_n="$(printf '%s\n' "${_osb_lines:-}" | grep -cF 'if [ ! -f "$_st_gh_bg" ]' || true)"
_osb_re="$(printf '%s\n' "${_osb_lines:-}" | grep -F 'if [ ! -f "$_st_gh_bg" ]' | head -1 | cut -d: -f1)"
_osb_hd="$(printf '%s\n' "${_osb_lines:-}" | grep -F '_st_gh_bref=$(head' | cut -d: -f1)"
if [ "${_osb_n:-0}" -eq 1 ] && [ "${_osb_re:-0}" -lt "${_osb_hd:-0}" ]; then
    pass "#875 a A2: the status renderer re-checks the registration gitdir before the blocking head (order pin)"
else
    fail "#875 a A2: gitdir re-check order/count (n=${_osb_n:-0} re=${_osb_re:-} head=${_osb_hd:-})"
fi
_osr_lines="$(live_src "$LIB" | grep -nF -e 'if [ ! -f "$_st_gh_bref" ]; then' -e '_st_gh_btgt=$(sed -n' || true)"
_osr_n="$(printf '%s\n' "${_osr_lines:-}" | grep -cF 'if [ ! -f "$_st_gh_bref" ]' || true)"
_osr_first="$(printf '%s\n' "${_osr_lines:-}" | grep -F 'if [ ! -f "$_st_gh_bref" ]' | head -1 | cut -d: -f1)"
_osr_last="$(printf '%s\n' "${_osr_lines:-}" | grep -F 'if [ ! -f "$_st_gh_bref" ]' | tail -1 | cut -d: -f1)"
_osr_sd="$(printf '%s\n' "${_osr_lines:-}" | grep -F '_st_gh_btgt=$(sed' | cut -d: -f1)"
if [ "${_osr_n:-0}" -eq 2 ] && [ "${_osr_first:-0}" -lt "${_osr_sd:-0}" ] &&
    [ "${_osr_last:-0}" -lt "${_osr_sd:-0}" ]; then
    pass "#875 a A2: the status renderer re-checks the worktree pointer before the blocking sed (order pin)"
else
    fail "#875 a A2: bref order (n=${_osr_n:-0} first=${_osr_first:-} last=${_osr_last:-} sed=${_osr_sd:-})"
fi

# --- #968 W12: the bridge sourcing precedes the advisories early return ----
# The bridge verdict (browser_bridge_carrier_present) runs in a LATER
# section (status_section_wsl2); the sourcing inside
# status_section_advisories must precede that section's early return, or
# an advisories-missing host never sources the lib and the verdict
# degrades to its counted not-checked row on a stand-in-present host
# (the red "missing" row when the stand-in is gone; issue #1052: the
# carrier probe never loaded — and advisories-missing never assigns
# ADV_VER, its writers all sitting inside the present-branch, so the
# not-needed green cannot preempt here). Order pin
# over the extracted
# function body (inline strip: a commented-out source must not count).
_w12_fn="$(sed -n '/^status_section_advisories() {/,/^}/p' "$LIB")"
_w12_src="$(printf '%s\n' "$_w12_fn" | sed 's/^[[:space:]]*#.*$//' | grep -n 'wsl-browser-bridge\.sh' | head -1 | cut -d: -f1)"
_w12_ret="$(printf '%s\n' "$_w12_fn" | sed 's/^[[:space:]]*#.*$//' | grep -n 'return 0' | head -1 | cut -d: -f1)"
if [ -n "$_w12_src" ] && [ -n "$_w12_ret" ] && [ "$_w12_src" -lt "$_w12_ret" ]; then
    pass "#968 W12: the bridge sourcing precedes the advisories early return"
else
    fail "#968 W12: bridge sourcing lost its place before the advisories early return (src=$_w12_src ret=$_w12_ret)"
fi

# --- #946: the readability joins in the resolver guards ---------------------
# Construct pins over the shipped lib (root-independent): the wave's
# readability joins counted against the sanctioned sites -- positive
# `[ -r "` = 14 LINES (round a joins: advisories, wsl-browser-bridge,
# ddev-handover, ddev-migrate, ddev-hosts, log.sh; fix-wave joins: the
# update-check and ddev-handover candidate-switch legs + the
# ddev-terminal section gate; plus ONE remaining PRE-EXISTING git-config
# probe line at the _st_gh_* gate, kept in the count so the composition
# stays explicit -- the XDG-fallback twin dropped its `[ -r "` join to
# the class-honest `[ -f "` form (#1264: the readability spelling
# passes a standing FIFO; the refusal arm in front of the gate now
# carries that class); #936 adds the three checkout-first
# candidate-switch joins -- advisories, ddev-migrate, ddev-hosts;
# #1172 U2 adds the bridge's checkout-first candidate-switch join --
# the pair's FIRST line in file order (the resolver assignment; the
# gate line below it pre-existed inside the old 14), negated
# `[ ! -r "` = 3 (the update-check
# and advisories fallback gates + the PRE-EXISTING leak-scan root
# probe). LINE counting is the
# explicit per-pin decision, with ONE disclosed composition caveat: the
# _st_gh_gc||xgc probe line carries TWO joins on one line -- deleting
# ONE clause of that pair keeps the line matching and the count green;
# the pin reds on deleting the whole line or any single-join site.
_scp_pos="$(live_src "$LIB" | grep -c '\[ -r "' || true)"
_scp_neg="$(live_src "$LIB" | grep -c '\[ ! -r "' || true)"
if [ "$_scp_pos" -eq 14 ] && [ "$_scp_neg" -eq 3 ]; then
    pass "readability joins: all 17 status-core resolver sites present (#946, #1264)"
else
    fail "readability joins: status-core site count drifted (pos=$_scp_pos want=14, neg=$_scp_neg want=3) (#946, #1264)"
fi

# --- Round a fix wave (#1097 a M4): the status-core $LIBDIR rows -------------
check_live "core Library row twin assigned (construct pin, #1097 a M4)" \
    "$LIB" -Fq '_st_libdir_show="$(printf'
check_live "core Library row renders the twin (row pin, #1097 a M4)" \
    "$LIB" -Fq 'ui_kv "Library" "$_st_libdir_show"'
check_live "git-heal row twin assigned (construct pin, #1097 a M4)" \
    "$LIB" -Fq '_st_gh_libdir_show="$(printf'
check_live "git-heal row renders the twin (row pin, #1097 a M4)" \
    "$LIB" -Fq 'incomplete under $_st_gh_libdir_show/git-heal'

# --- #1076 pr 3: the leak-scan log spot pin ----------------------------------
# The leak-scan rows log through the REAL log() — and the section
# RE-SOURCES log.sh from $LIBDIR mid-call, so the fixture carries a
# scratch COPY of log.sh with its default LOG_DIR pointed at the scratch
# (the copy is the real log(): the channel scrub is byte-untouched; a
# source-time reset to /var/log would point the write at the host's real
# log). The unknown-config row fires deterministically on every host: a
# guaranteed-nonexistent user makes [ -f $SCAN_CFG ] false; hostile bytes
# ride the OPENCODE_USER seam into the row.
mkdir -p "$WORK/ls6-lib/sh" "$WORK/ls6-log"
sed "s|^LOG_DIR=\"/var/log/opencode-permissions-kit\"|LOG_DIR=\"$WORK/ls6-log\"|" \
    "$REPO_FILES/sh/log.sh" >"$WORK/ls6-lib/sh/log.sh"
_ls6_out=$(
    PATH="$STUB:$PATH"
    export PATH NO_COLOR=1
    # shellcheck disable=SC1090
    . "$UI_LIB"
    # shellcheck disable=SC1090
    . "$LIB"
    OPENCODE_USER="op$(printf '\033')k-ls6"
    LIBDIR="$WORK/ls6-lib"
    LEAK_SCAN_DIRS="$WORK/ls6-dirs"
    mkdir -p "$WORK/ls6-dirs"
    status_section_leak_scan
) 2>&1 || true
if grep -qF 'leak scan: unknown, no agent config (/home/opk-ls6/' "$WORK/ls6-log/opencode-permissions-kit.log" 2>/dev/null &&
    ! grep -q "$(printf '\033')" "$WORK/ls6-log/opencode-permissions-kit.log" 2>/dev/null; then
    pass "log spot pin: the leak-scan unknown row lands scrubbed in LOG_FILE through the real loop (#1076 pr 3)"
else
    fail "log spot pin scrub leg failed (leak-scan unknown row, out=$(printf '%s' "$_ls6_out" | tr -d '\000-\037\177' | head -2)) (#1076 pr 3)"
fi

suite_done "status core tests"
