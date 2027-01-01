#!/bin/sh
# Unit tests for the git-protection subsystem (issue #704, the O4
# pointer layout):
#
#   files/opencode-permissions-kit-lib/sh/git-protection-core.sh --
#     the `opk git-protection` logic: reader-gate arms, storage
#     resolution (env / conf / sibling derivation / declined marker),
#     persist + drop on a scratch install.conf (the #985 staged-flip
#     contract: a failed flip keeps the original conf intact, the
#     flip adopts mode/ownership), project
#     classification (classic / nailed / unnailed / foreign-pointer /
#     worktree-reg), the atomic migrate (happy path, skip arms,
#     collision suffix, the #820 G7 line-fed worktree repair (a
#     space-bearing path repairs as one word, migrate and revert), the
#     #820 G8 stranded-partial cleanup after a failed move, rollback,
#     the #793/#794
#     bare-/ refusals (gate, migrate, revert, storage root) and the
#     #802 /. dot-form storage refusals), the #779 storage
#     reheal sweep (drift heal, the symlink/foreign/junk skip gates,
#     the #840 birth-net arms: adopt arms the default-ACL template,
#     hooks stays un-armed by pin ordering, strip -> update ->
#     re-armed), the #906 modules arms (the storage-side #655 a C3
#     contract: container + module child gitdirs pinned dev-owned
#     with no group write, module config/hooks like the top-level
#     pair, the child's birth net kept armed, the adoption path's
#     twin, the symlinked container/child skip gates, the
#     free-ground shape gate (registration collections skipped by
#     SHAPE, worktrees-named modules pinned, free-ground symlinks
#     silent — the #779 design, #907 a Q1 + b M1 + c M3/S5), the
#     mktemp and chown-failure loudness
#     arms, the perm-class ACL-strip warn-and-continue arm
#     (#907 a S1), the #908 WO1 top-level config/hooks pin-failure
#     arms (rc-loud pins, perm-class ACL strip), the #908 WO4
#     symlink-lane tally arms and the #1141 W3 named-cause rows
#     (the modules-heal cause row at the heal caller, the unnest
#     pre-clear rm's row),
#     the #853 submodule arms (a checked-out submodule's .git FILE
#     and its relative core.worktree follow the moved gitdir —
#     migrate, the mixed nested-first state, the parent-first nested
#     control, revert, git submodule update --init, a commit inside
#     the module, the submodule-reg classification + D1 nail-sweep
#     twin, the D3 status-rc twin, the rollback wiring pin, the
#     symlink-alias migrate pin, the foreign-gitfile not-our-mess
#     arm, the dangling-module verify diagnostics, the A8 newline
#     refusal, the B2 off-honesty twin),
#     the #856 race-window re-checks (four pointer reads re-gated
#     regular-file immediately before their blocking opens, the nail
#     sweep's behavioral race twin),
#     the #1023 pointer-staging swap guards (every staging act
#     re-checks the temp for a symlink swap immediately before
#     acting, the final-state conjuncts are link-aware and the module
#     twin cleans a link landed at the gitfile name — the chmod/chown
#     window swaps and the mv-stub residual-window injections are
#     executed behaviorally, the rolled-back classic layouts, the
#     surviving swap targets and the surviving victim modes asserted,
#     the conjuncts and the per-act recheck family count/order-pinned),
#     the failure count, the on-pass wiring and its failure
#     propagation (the #820 G9 aggregate remediation naming the
#     folder fix), #820 G9: a form-refused path fails the pass while
#     every other project still migrates, the storage entry
#     naming rule (#764: <parent>-<basename>, its fallbacks), nail gating
#     (storage prefix, dev ownership, chattr failure, lsattr verify),
#     revert (kit-owned only, happy path), status rc semantics, the
#     report rows (#764: fix command per storage state, unreferenced
#     storage entries, the pointer-reference list), the #798
#     diagnostic arms (declined-cause split per storage consumer,
#     the sanity-message class enumeration), the
#     CLI surface (usage rc 64, pre-hop path validation, the
#     loop-guarded sudo re-exec shape), and the #1211 rm-guard class
#     (every cleanup rm in a set-e-reachable arm without its own handler
#     carries || true — the count pins over the live source plus one
#     discriminating drive through a forced failing cleanup rm).
#
# Root code runs UNPRIVILEGED here (the heal-index-head pattern): the
# core's root gate is relaxed via its documented GP_ALLOW_NONROOT
# override and chowns target the running user (permitted no-op
# chowns). chattr/lsattr are PATH STUBS (the controlled-PATH rule):
# a per-file ".nailed" marker records +i/-i, lsattr renders the i
# flag off the same marker — the real two-uid chattr behavior is
# pinned by the Phase A harness (issue #704's artifacts) and the e2e
# suites. The storage leg of heal-index-head and the hook hint live
# in test-git-heal-core.sh (the suites owning those files).
# Run: sh tests/unit/test-git-protection-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_FILES="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib"
CORE="$REPO_FILES/sh/git-protection-core.sh"

# Shared harness (issue #394): pass/fail/assert_eq + the work registry
# (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"
# AB9 (issue #1012 b AB9, the W9 idiom): the three dev-pin chowns carry
# -h -- — a swapped leaf is relabeled itself. (Their sibling chown -R at
# :1100 rides the recorded recursive-walk residual family, not this
# token class; #1012 c AC7 fixed the stale :1105 citation.)
# AC4 (issue #1012 c AC4): COUNT-based — an existence-only pin stays
# green when ONE of the three sibling sites loses its tokens; the count
# discriminates per site (the A6 argv-pin pattern).
_gp_ab9_n="$(live_src "$CORE" | grep -cF 'chown -h "$(_gp_devuser)" --' || true)"
if [ "${_gp_ab9_n:-0}" -eq 3 ]; then
    pass "protection: all three dev-pin chowns carry -h and -- (#1012 b AB9, c AC4)"
else
    fail "protection: all three dev-pin chowns must carry -h and -- (found ${_gp_ab9_n:-0} of 3) (#1012 b AB9, c AC4)"
fi
# AE2 (issue #1012 e): the refused-conf row renders the REJECTED root
# stripped — the one render whose input is malformed by definition
# (IFS= read -r preserves a trailing CR; _gp_root_ok refuses whitespace
# forms, not control bytes).
check_live "protection: refused-conf row renders the stripped root (#1012 e AE2)" \
    "$CORE" -qF '"$_gpp_why" "$(printf '"'"'%s'"'"' "$_gpp_root" | tr -d'
# AF4 (issue #1012 f) + AG1 (issue #1012 g): _gp_revert_one arms the
# display twin and ALL render rows carry it — COUNT-based over the
# function range (arming + 3 pre-gate rows + the post-gate rows the
# round-f scrub scoped out; AG1 completed the enumeration: the raw
# holdout rows were the exact "pin codified an incomplete scrub"
# pattern the AF1 correction documents).
_af4_n="$(sed -n '/^_gp_revert_one() {/,/^}$/p' "$CORE" | grep -cF '_gpr_p_show' || true)"
if [ "${_af4_n:-0}" -eq 28 ]; then
    pass "protection: revert render rows carry the stripped operand (arming + 27) (#1012 f AF4, g AG1)"
else
    fail "protection: the revert display family found ${_af4_n:-0} of 28 (#1012 f AF4, g AG1)"
fi
# AG1 (issue #1012 g): the pointer target twin arms and the recovery/
# failure rows render it (arming + 10 rows).
_af1t_n="$(sed -n '/^_gp_revert_one() {/,/^}$/p' "$CORE" | grep -cF '_gpr_tgt_show' || true)"
if [ "${_af1t_n:-0}" -eq 11 ]; then
    pass "protection: pointer-target rows render the stripped value (arming + 10) (#1012 g AG1)"
else
    fail "protection: the pointer-target display family found ${_af1t_n:-0} of 11 (#1012 g AG1)"
fi
# AG2 (issue #1012 g): _gp_storage_init arms the storage twin and its
# refusal/warn rows render it (arming + 8 rows — the #1317 a H2 gate
# row joined the family, twin'd like its siblings); _git_protection_on's
# storage kv row renders its own armed twin.
_af2s_n="$(sed -n '/^_gp_storage_init() {/,/^}$/p' "$CORE" | grep -cF '_gpsi_stor_show' || true)"
if [ "${_af2s_n:-0}" -eq 9 ]; then
    pass "protection: storage rows render the stripped path (arming + 8, #1317 a H2) (#1012 g AG2)"
else
    fail "protection: the storage display family found ${_af2s_n:-0} of 9 (#1012 g AG2, #1317 a H2)"
fi
_af2k_n="$(sed -n '/^_git_protection_on() {/,/^}$/p' "$CORE" | grep -cF '_gpon_stor_show' || true)"
if [ "${_af2k_n:-0}" -eq 2 ]; then
    pass "protection: storage kv row renders the stripped path (arming + 1) (#1012 g AG2)"
else
    fail "protection: the storage kv display family found ${_af2k_n:-0} of 2 (#1012 g AG2)"
fi
# AH2 + AH3 + AH4 + AH5 (issue #1012 h), AI1-AI3 (issue #1012 i):
# wrap-aware fragment pins — the rows carry the house dq-splice
# continuation, so a contiguous needle spanning the wrap seam can
# NEVER match; that is why each row pins FRAGMENTS. Strip-fragment
# needles are unique per variable; row-text needles are per-row where
# the row's text is distinctive and SHARED where rows share text (the
# storage-sanity and worktree-repair phrases each match several rows)
# — the shared leg asserts the family, the strip leg the strip. A row
# whose text is shared (nail-storage) is pinned by its strip fragment
# alone.
check_live "protection: recovery row keeps both dollars (fragments, #1012 h AH2)" \
    "$CORE" -qF 'mv back failed: $_gpr_tgt_show -> '
check_live "protection: recovery row renders the stripped destination (fragments, #1012 h AH2)" \
    "$CORE" -qF '$_gpr_p_show/.git (manual recovery: sudo chattr -i $_gpr_p_show/.git'
check_live "protection: storage-sanity refusal renders the stripped root (fragments, #1012 h AH3)" \
    "$CORE" -qF 'not reverting: '
check_live "protection: storage-sanity strip fragment (#1012 h AH3)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpr_stor" | tr -d'
check_live "protection: worktree-repair warn renders the stripped path (fragments, #1012 h AH3)" \
    "$CORE" -qF 'worktree repair failed for '
check_live "protection: worktree-repair strip fragment (#1012 h AH3)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpr_wt" | tr -d'
check_live "protection: parent-warn row renders the stripped dirname twin (#1012 h AH4)" \
    "$CORE" -qF 'storage parent $_gpsi_parent_show is group-writable for'
check_live "protection: reheal-skip row renders the stripped root (fragments, #1012 h AH5)" \
    "$CORE" -qF 'storage reheal skipped'
check_live "protection: reheal-skip strip fragment (#1012 h AH5)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gprs_stor" | tr -d'
check_live "protection: verify-fail row renders the stripped project (fragments, #1012 h AH5)" \
    "$CORE" -qF 'verify failed on '
check_live "protection: verify-fail strip fragment (#1012 h AH5)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpv_p" | tr -d'
check_live "protection: storage-sanity refusal text (shared: migrate/nail/revert rows, #1012 h AH5+AH3)" \
    "$CORE" -qF 'storage failed the use-time sanity check'
check_live "protection: migrate-storage strip fragment (#1012 h AH5)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpm_stor" | tr -d'
check_live "protection: nail-decline row renders the stripped gitdir (fragments, #1012 h AH5)" \
    "$CORE" -qF 'not nailing: submodule registration'
check_live "protection: nail-decline strip fragment (#1012 h AH5)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpn_gd" | tr -d'
check_live "protection: nail-storage row renders the stripped root (fragments, #1012 h AH5)" \
    "$CORE" -qF '$(printf '"'"'%s'"'"' "$_gpn_stor" | tr -d'
# AI1-AI3 (issue #1012 i): the wave-i strips and wrap anchors. The
# col-0-anchored needles pin the CONTINUATION bytes themselves: an
# indented continuation puts its indent INSIDE the rendered string
# (the AI1 defect — the splice drops the backslash-newline but keeps
# the leading bytes), so a col-0 anchor reds on re-indent while a
# plain fragment needle stays green.
check_live "protection: verify-fail continuation sits at column 0 (wrap byte-identity, #1012 i AI1)" \
    "$CORE" -qE '^\$\(printf '"'"'%s'"'"' "\$_gpv_p"'
check_live "protection: worktree-repair continuation sits at column 0 (wrap byte-identity, #1012 i AI1)" \
    "$CORE" -qE '^\$\(printf '"'"'%s'"'"' "\$_gpr_wt"'
check_live "protection: verify-fail no-stderr arm renders the stripped project (#1012 i AI2)" \
    "$CORE" -qF 'verify failed on $(printf '"'"'%s'"'"' "$_gpv_p" | tr -d'
check_live "protection: migrate storage-missing row renders the stripped root (#1012 i AI3)" \
    "$CORE" -qF 'storage missing: $(printf '"'"'%s'"'"' "$_gpm_stor" | tr -d'
check_live "protection: nail no-storage-child row renders the stripped gitdir (#1012 i AI3)" \
    "$CORE" -qF '($(printf '"'"'%s'"'"' "$_gpn_gd" | tr -d'
check_live "protection: nail worktree-registration row is wrap-stripped (#1012 i AI3)" \
    "$CORE" -qF 'worktree registration (the main project owns it): ""'
check_live "protection: nail symlink row renders the stripped gitdir (#1012 i AI3)" \
    "$CORE" -qF 'gitdir is a symlink: $(printf '"'"'%s'"'"' "$_gpn_gd" | tr -d'
check_live "protection: nail dev-owned row renders the stripped gitdir (#1012 i AI3)" \
    "$CORE" -qF 'gitdir not dev-owned: $(printf '"'"'%s'"'"' "$_gpn_gd" | tr -d'
# AF5 (issue #1012 f): the scan-incomplete row renders the post-gate
# root STRIPPED — the gate refuses whitespace forms only, so a control
# byte can reach this render (the sudoers post-gate guarantee does not
# exist here).
check_live "protection: scan-incomplete row renders the stripped root (#1012 f AF5)" \
    "$CORE" -qF 'scan may be incomplete under %s (unreadable)'
check_live "protection: scan-incomplete row strip fragment (#1012 f AF5)" \
    "$CORE" -qF '"$(printf '"'"'%s'"'"' "$_gp_root_norm" | tr -d'
WORK="$(work_new)"

command -v git >/dev/null 2>&1 || {
    echo "git is required for these tests" >&2
    exit 1
}

CONF="$WORK/projects.conf"
IC="$WORK/install.conf"

# --- controlled PATH: real tools + the chattr/lsattr/sudo stubs -----------------
mkdir -p "$WORK/bin"
PATH="$WORK/bin:/usr/bin:/bin"
export PATH

# chattr stub: records every call into $GP_STUB_LOG; +i/-i maintain a
# per-file "<path>.nailed" marker (the state lsattr renders).
# GP_CHATTR_FAIL=1 makes every call fail (the fstype-degradation arm).
cat >"$WORK/bin/chattr" <<'EOF'
#!/bin/sh
printf 'chattr %s\n' "$*" >>"${GP_STUB_LOG:?}"
if [ "${GP_CHATTR_FAIL:-}" = "1" ]; then
    echo "chattr: Operation not supported (stub)" >&2
    exit 1
fi
case "$1" in
    +i) touch "$2.nailed" ;;
    -i) rm -f "$2.nailed" ;;
esac
exit 0
EOF
# lsattr stub: renders the immutable flag off the same marker.
# GP_LSATTR_LIE=1 never shows i (the chattr-vs-lsattr verify arm).
cat >"$WORK/bin/lsattr" <<'EOF'
#!/bin/sh
if [ "${GP_LSATTR_LIE:-}" != "1" ] && [ -e "$1.nailed" ]; then
    printf '%s\n' "-----i---------e------- $1"
else
    printf '%s\n' "--------------e------- $1"
fi
EOF
# sudo stub: records argv and succeeds — the re-exec shape assert
# (never elevates; the loop-guard arm relies on exactly that).
cat >"$WORK/bin/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"${GP_SUDO_LOG:?}"
exit 0
EOF
chmod 755 "$WORK/bin/chattr" "$WORK/bin/lsattr" "$WORK/bin/sudo"
GP_STUB_LOG="$WORK/chattr.log"
GP_SUDO_LOG="$WORK/sudo.log"
export GP_STUB_LOG GP_SUDO_LOG

_ui_stubs() {
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_warn() { echo "warn: $*"; }
    # Production-faithful channel (round a S1 fix): the real ui_error
    # renders on STDOUT (sh/ui.sh _ui_label, no fd redirect) — the stub
    # mirrors that channel so the stdout-capture row pins observe what
    # production renders.
    ui_error() { echo "error: $*"; }
    ui_section() { echo "section: $*"; }
    ui_kv() { echo "kv: $1 $2"; }
    ui_kv_ok() { echo "kv-ok: $1 $2"; }
    ui_kv_warn() { echo "kv-warn: $1 $2"; }
    ui_kv_bad() { echo "kv-bad: $1 $2"; }
    ui_confirm() {
        echo "confirm: $*"
        return 0
    }
}

# _core_run <expr> [channel]: ui stubs + core sourced with the scratch
# env (GP_ALLOW_NONROOT relaxes the root gate; GP_CONF_RELAX lets the
# /tmp scratch zones pass the reader gate's system-path arms).
# channel: "stdout" captures ONLY the subshell's stdout (the production
# render channel since the round-a S1 fix — the ui_error stub renders
# stdout, so the row pins observe it there); the default is the merged
# 2>&1 capture for the older pins.
_core_run_body() { # <expr>
    _ui_stubs
    . "$CORE"
    GP_STORAGE="$WORK/storage"
    GP_CONF="$CONF"
    GP_INSTALL_CONF="$IC"
    GP_ALLOW_NONROOT=1
    GP_CONF_RELAX=1
    export GP_STORAGE GP_CONF GP_INSTALL_CONF GP_ALLOW_NONROOT GP_CONF_RELAX
    eval "$1"
}
_core_run() { # <expr> [channel: merged|stdout]
    case "${2:-merged}" in
        stdout) (_core_run_body "$1") 2>/dev/null ;;
        *) (_core_run_body "$1") 2>&1 ;;
    esac
}

# _mkrepo <dir>: a real scratch repo with one commit (identity inline
# — the e2e authoring rule: never rely on a global git identity).
_mkrepo() {
    mkdir -p "$1"
    git -C "$1" init -q
    printf 'hello\n' >"$1/file.txt"
    git -C "$1" add file.txt
    git -C "$1" -c user.email=t@e.st -c user.name=t commit -qm c1
}

printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
mkdir -p "$WORK/roots/r1"

# --- 0. every core function is defined by sourcing (#754 a B10) ---------------------
# The three-registration-points rule (agent/gates.md): entry guard
# (bin/opk's git_protection_cli check) + this list + the derived count.
_defs="_gp_libdir _gp_var _gp_devuser _gp_agentuser _gp_group _gp_root_ok _gp_getent_ok
_gp_conf_path _gp_storage _gp_storage_derive _gp_enabled _gp_nosym _gp_storage_init
_gp_persist_storage
_gp_drop_storage _gp_has_i _gp_devgit _gp_verify _gp_rollback _gp_worktrees
_gp_perm_walk _gp_mod_ok _gp_mod_pin _gphm_free _gp_heal_modules _gp_heal_gitdir _gp_reheal_storage _gp_pform_ok _gp_storage_sane _gp_unnest _gp_conf_root_p
_gp_entry_name _gp_migrate_one _gp_nail_one _gp_revert_one _gp_projects _gp_rows
_gp_disp _gp_q _gp_orphan_rows _gp_declined_rows _gp_revert_all
_gp_submodules
_git_protection_status _git_protection_on _git_protection_adopt
_git_protection_nail _gp_nail_path _git_protection_revert
_git_protection_off git_protection_cli"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$CORE" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
if [ -z "$_missing" ]; then
    pass "all $_ndefs core functions defined by sourcing (#754 a B10)"
else
    fail "functions missing after sourcing:$_missing"
fi

# --- 0b. _gp_devgit's root-arm degradation legs (#1157 A11) ------------------------
# The suite user is unprivileged, so the root arm is driven with stubs: an
# `id` stub answering 0 on -u (every other form through the real id), a
# `sudo` stub that RECORDS argv and succeeds (the hop shape is then an argv
# assert, never a privilege assert), and two `getent` variants (broken =
# empty output, the degradation class; healthy = a passwd line). The stub
# dir rides the FRONT of the suite PATH inside the drive subshell only
# (the appended spelling keeps the driver and every real tool _gp_var's
# reader legs need); the suite's own bin sudo stub is shadowed there, so
# this drive logs into its own file. Channel legs: the named-cause row
# must reach STDERR (stdout is _gp_devgit's data channel) and must honor
# UI_SILENT (ddev_migrate_home's one-line report contract).
_gp_dg_stage() { # <dir> <getent-line-or-empty>
    mkdir -p "$1"
    cat >"$1/id" <<EOF
#!/bin/sh
if [ "\$1" = "-u" ]; then
    echo 0
else
    exec $(command -v id) "\$@"
fi
EOF
    cat >"$1/getent" <<EOF
#!/bin/sh
printf '%s\n' '$2'
EOF
    cat >"$1/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"${GP_DG_SUDO_LOG:?}"
exit 0
EOF
    chmod 755 "$1/id" "$1/getent" "$1/sudo"
}
_gp_dg_body() { # <stubdir> <expr> <conf>
    PATH="$1:$PATH"
    export PATH NO_COLOR=1
    GP_DG_SUDO_LOG="$WORK/a11/sudo.log"
    GP_INSTALL_CONF="$3"
    export GP_DG_SUDO_LOG GP_INSTALL_CONF
    _ui_stubs
    # shellcheck disable=SC1090
    . "$CORE"
    eval "$2"
}
_gp_dg_run() { # <stubdir> <expr> [conf] [channel: merged|stdout]
    case "${4:-merged}" in
        stdout) (_gp_dg_body "$1" "$2" "${3:-$WORK/a11/install.conf}") 2>/dev/null ;;
        *) (_gp_dg_body "$1" "$2" "${3:-$WORK/a11/install.conf}") 2>&1 ;;
    esac
}
mkdir -p "${WORK:?}/a11"
printf 'DEFAULT_USER=gp-dev-1157\nOPENCODE_USER=gp-agent-1157\nOPENCODE_GROUP=gp-agent-1157\n' \
    >"${WORK:?}/a11/install.conf"
printf 'OPENCODE_USER=gp-agent-1157\nOPENCODE_GROUP=gp-agent-1157\n' \
    >"${WORK:?}/a11/install-nouser.conf"
_gp_dg_stage "${WORK:?}/a11/bin-broken" ''
_gp_dg_stage "${WORK:?}/a11/bin-ok" 'gp-dev-1157:x:1001:1001::/var/tmp/gp-dev-home:/bin/sh'

: >"${WORK:?}/a11/sudo.log"
_out=$(_gp_dg_run "${WORK:?}/a11/bin-broken" '_gp_devgit status --porcelain') || _rc=$?
if printf '%s' "$_out" | grep -qF "cannot resolve the home of 'gp-dev-1157'" &&
    printf '%s' "$_out" | grep -qF 'git runs without the HOME= hop' &&
    grep -qxF -- '-u gp-dev-1157 git status --porcelain' "${WORK:?}/a11/sudo.log" &&
    ! grep -q 'env HOME=' "${WORK:?}/a11/sudo.log"; then
    pass "devgit: an empty capture degrades hop-less WITH the named-cause row (#1157 A11)"
else
    fail "devgit: empty-capture leg (out=$(printf '%s' "$_out" | head -2), argv=$(cat "${WORK:?}/a11/sudo.log")) (#1157 A11)"
fi

_out=$(_gp_dg_run "${WORK:?}/a11/bin-broken" '_gp_devgit status --porcelain' \
    "$WORK/a11/install.conf" stdout) || _rc=$?
if [ -z "$_out" ]; then
    # Sound as the PAIR's second half (#1208 a C2): leg 1 above runs the
    # identical body merged — its positive conjuncts exclude the
    # zero-output states this emptiness assert alone would accept
    # vacuously; this leg's genuine red is the row reaching stdout.
    pass "devgit: the named-cause row is stderr-only (stdout stays the data channel) (#1157 A11)"
else
    fail "devgit: channel leg (stdout='$_out') (#1157 A11)"
fi

: >"${WORK:?}/a11/sudo.log"
_out=$(_gp_dg_run "${WORK:?}/a11/bin-broken" 'UI_SILENT=1; export UI_SILENT; _gp_devgit status --porcelain') || _rc=$?
if [ -z "$_out" ] &&
    grep -qxF -- '-u gp-dev-1157 git status --porcelain' "${WORK:?}/a11/sudo.log"; then
    pass "devgit: the named-cause row honors UI_SILENT, the hop-less leg still runs (#1157 A11)"
else
    fail "devgit: UI_SILENT leg (out=$_out) (#1157 A11)"
fi

: >"${WORK:?}/a11/sudo.log"
_out=$(_gp_dg_run "${WORK:?}/a11/bin-ok" '_gp_devgit status --porcelain') || _rc=$?
if [ -z "$_out" ] &&
    grep -qxF -- '-u gp-dev-1157 env HOME=/var/tmp/gp-dev-home git status --porcelain' "${WORK:?}/a11/sudo.log"; then
    pass "devgit: a resolved home keeps the env HOME= hop and renders no row (#1157 A11)"
else
    fail "devgit: hop control leg (out=$_out, argv=$(cat "${WORK:?}/a11/sudo.log")) (#1157 A11)"
fi

# #1264: the standing-FIFO refusal — git opens the target user's
# global-scope carriers at startup (the ambient lookup over env HOME=,
# probed rc 124 over a standing FIFO), so a planted non-regular carrier
# in the dev home hangs every leg. The gate refuses the leg loud
# (stderr row, rc != 0) BEFORE the hop: no sudo spawn, the caller
# failure arms are the designed degrade. Fixture: a third getent
# variant whose home is a scratch dir with a FIFO ~/.gitconfig.
_gp_dg_stage "${WORK:?}/a11/bin-fifo" "gp-dev-1157:x:1001:1001::${WORK:?}/gp-dev-fifo-home:/bin/sh"
mkdir -p "${WORK:?}/gp-dev-fifo-home"
mkfifo "${WORK:?}/gp-dev-fifo-home/.gitconfig"
: >"${WORK:?}/a11/sudo.log"
_gp1264_rc=0
_out=$(_gp_dg_run "${WORK:?}/a11/bin-fifo" '_gp_devgit status --porcelain') || _gp1264_rc=$?
if [ "$_gp1264_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF "is not a regular file — git leg refused" &&
    ! grep -q . "${WORK:?}/a11/sudo.log"; then
    pass "devgit: a standing FIFO carrier refuses the leg loud before the hop, no sudo spawn (#1264)"
else
    fail "devgit: FIFO refusal leg (rc=$_gp1264_rc out=$_out argv=$(cat "${WORK:?}/a11/sudo.log")) (#1264)"
fi
rm -rf "${WORK:?}/gp-dev-fifo-home"
check_live "devgit: the FIFO refusal row rides the source (#1264)" \
    "$CORE" -qF "is not a regular file — git leg refused"
check_live "devgit: the both-regular gate fronts the HOME= hop (#1264)" \
    "$CORE" -qF '[ ! -f "$_gpdg_home/.gitconfig" ]; } ||'

# The negative arm of the new user gate: a conf without DEFAULT_USER makes
# _gp_devuser refuse via ui_error on its own (its ui_error stdout is
# captured by the substitution, then shape-gated to empty and forwarded to
# stderr — muted entirely under UI_SILENT=1, which no drive here sets) —
# the refusal must surface and the degradation row must NOT misname it as
# a getent loss.
_out=$(_gp_dg_run "${WORK:?}/a11/bin-broken" '_gp_devgit status --porcelain' \
    "$WORK/a11/install-nouser.conf") || _rc=$?
if printf '%s' "$_out" | grep -qF 'DEFAULT_USER not found' &&
    ! printf '%s' "$_out" | grep -qF 'cannot resolve the home of'; then
    pass "devgit: a conf-broken user surfaces its own refusal, no getent misname (#1157 A11)"
else
    fail "devgit: empty-user misname leg (out=$(printf '%s' "$_out" | head -3)) (#1157 A11)"
fi

check_live "devgit: the named-cause row literal rides the source, fragment 1 (#1157 A11)" \
    "$CORE" -qF "cannot resolve the home of '%s' (getent missing/broken"
check_live "devgit: the named-cause row literal rides the source, fragment 2 (#1157 A11)" \
    "$CORE" -qF 'or no passwd entry) — git runs without the HOME= hop'
check_live "devgit: the row gate carries the UI_SILENT contract (#1157 A11)" \
    "$CORE" -qF '[ -n "$_gpdg_user" ] && [ "${UI_SILENT:-0}" != 1 ]'

# --- 1. sourcing purity + the CLI surface ----------------------------------------

_purity_rc=0
_purity_out=$(sh -c '. "$1"' _ "$CORE" 2>&1) || _purity_rc=$?
if [ "$_purity_rc" = 0 ] && [ -z "$_purity_out" ]; then
    pass "core: sourcing git-protection-core.sh runs nothing, prints nothing"
else
    fail "core: sourcing must be side-effect free (rc=$_purity_rc out=$_purity_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli bogus' </dev/null) || _rc=$?
if [ "$_rc" = 64 ] && printf '%s' "$_out" | grep -qF 'usage: opk git-protection'; then
    pass "cli: unknown subcommand is a loud usage error (rc 64)"
else
    fail "cli: usage arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli' </dev/null) || _rc=$?
if [ "$_rc" = 64 ]; then
    pass "cli: no subcommand is a usage error"
else
    fail "cli: empty-cmd arm (rc=$_rc)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli adopt' </dev/null) || _rc=$?
if [ "$_rc" = 64 ] && printf '%s' "$_out" | grep -qF 'adopt <path>'; then
    pass "cli: adopt without a path is a usage error"
else
    fail "cli: adopt arity arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli adopt relative/path' </dev/null) || _rc=$?
if [ "$_rc" = 64 ] && printf '%s' "$_out" | grep -qF 'absolute project path'; then
    pass "cli: adopt with a relative path refused before elevation"
else
    fail "cli: adopt path-form arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli revert' </dev/null) || _rc=$?
if [ "$_rc" = 64 ] && printf '%s' "$_out" | grep -qF -- 'revert <path>|--all'; then
    pass "cli: revert without argument is a usage error"
else
    fail "cli: revert arity arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli revert relative' </dev/null) || _rc=$?
if [ "$_rc" = 64 ] && printf '%s' "$_out" | grep -qF -- '--all or an absolute'; then
    pass "cli: revert with a relative path refused"
else
    fail "cli: revert path-form arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'git_protection_cli nail a b' </dev/null) || _rc=$?
if [ "$_rc" = 64 ]; then
    pass "cli: nail takes at most one path"
else
    fail "cli: nail arity arm (rc=$_rc)"
fi

# status needs no root: with the root gate armed (no GP_ALLOW_NONROOT)
# status still runs — here the not-configured shape: nothing is
# persisted, so the storage row is the counted "not configured" warn
# naming the DERIVED default (never a configured-looking path, #764
# topic 3), and no project is actionable (the actionable arm is
# section 8; rc 0 here: r1 is empty).
printf '%s\n' "$WORK/roots/r1" >"$CONF"
rc=0
out=$(
    GP_CONF="$CONF" GP_INSTALL_CONF="$IC" GP_CONF_RELAX=1 sh -c '
        . "$1"
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_kv_ok() { echo "kv-ok: $1 $2"; }
        ui_kv_warn() { echo "kv-warn: $1 $2"; }
        ui_kv_bad() { echo "kv-bad: $1 $2"; }
        ui_detail() { echo "detail: $*"; }
        ui_error() { echo "error: $*" >&2; }
        git_protection_cli status
    ' _ "$CORE" 2>&1
) || rc=$?
if [ "$rc" = 0 ] &&
    printf '%s' "$out" | grep -qF "kv-warn: storage not configured (derived default: $WORK/roots/gitdirs)" &&
    printf '%s' "$out" | grep -qF 'run: sudo opk git-protection on'; then
    pass "cli: status runs unprivileged (no elevation, no GP_ALLOW_NONROOT) — derived default is not configured (#764)"
else
    fail "cli: status unprivileged arm (rc=$rc out=$out)"
fi

# The loop guard (#479 a F24 shape): a sudo that does not elevate
# must not re-exec forever — the marker the re-exec carries refuses.
rc=0
out=$(
    GP_CONF="$CONF" GP_INSTALL_CONF="$IC" OPK_GITPROTECT_ROOT=1 sh -c '
        . "$1"
        ui_error() { echo "ERR: $*" >&2; }
        git_protection_cli on
    ' _ "$CORE" </dev/null 2>&1
) || rc=$?
if [ "$rc" = 1 ] && printf '%s' "$out" | grep -qF 'sudo did not elevate'; then
    pass "cli: loop guard refuses a non-elevating sudo (marker)"
else
    fail "cli: loop-guard arm (rc=$rc out=$out)"
fi

# The re-exec shape: non-root, no marker, root gate armed → exactly one
# sudo spawn with env marker + the subcommand riding along.
: >"$GP_SUDO_LOG"
rc=0
out=$(
    GP_CONF="$CONF" GP_INSTALL_CONF="$IC" sh -c '
        . "$1"
        ui_error() { echo "ERR: $*" >&2; }
        git_protection_cli adopt "$2"
    ' _ "$CORE" "$WORK/roots/r1" </dev/null 2>&1
) || rc=$?
if [ "$rc" = 0 ] && [ "$(wc -l <"$GP_SUDO_LOG")" = 1 ] &&
    grep -qF 'env OPK_GITPROTECT_ROOT=1 sh ' "$GP_SUDO_LOG" &&
    grep -qF 'bin/opk git-protection adopt' "$GP_SUDO_LOG" &&
    grep -qF "$WORK/roots/r1" "$GP_SUDO_LOG"; then
    pass "cli: non-root re-execs sudo once, cmd+args ride along"
else
    fail "cli: re-exec shape (rc=$rc log=$(cat "$GP_SUDO_LOG"))"
fi

# --- 2. _gp_root_ok reader gate ----------------------------------------------------

# form arms never relax (they run without GP_CONF_RELAX).
_rk() { # <expr> — rc in _rk_rc
    _rk_rc=0
    _core_run "_gp_root_ok $1" >/dev/null || _rk_rc=$?
}

_rk 'relative'
[ "$_rk_rc" = 1 ] && pass "root_ok: relative refused" || fail "root_ok: relative (rc=$_rk_rc)"
_rk '"/a/../b"'
[ "$_rk_rc" = 1 ] && pass "root_ok: dot segments refused" || fail "root_ok: dots (rc=$_rk_rc)"
_rk '"/a//b"'
[ "$_rk_rc" = 1 ] && pass "root_ok: empty segment refused" || fail "root_ok: empty (rc=$_rk_rc)"
_rk '"/a b"'
[ "$_rk_rc" = 1 ] && pass "root_ok: whitespace refused" || fail "root_ok: whitespace (rc=$_rk_rc)"
_rk '"/a/b*"'
[ "$_rk_rc" = 1 ] && pass "root_ok: glob refused" || fail "root_ok: glob (rc=$_rk_rc)"

# rc 2/3 arms need the real arms (no relax): run without GP_CONF_RELAX.
_out2=$(
    _ui_stubs
    GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$IC" sh -c '
        . "$1"
        _gp_root_ok "/etc"
        echo "rc3=$?"
        _gp_root_ok "/"
        echo "rcslash=$?"
    ' _ "$CORE" 2>&1
)
if printf '%s' "$_out2" | grep -qF 'rc3=3' && printf '%s' "$_out2" | grep -qF 'rcslash=3'; then
    pass "root_ok: system paths refused with rc 3 (incl. bare /)"
else
    fail "root_ok: system-path arms (out=$_out2)"
fi

_ahome=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f6)
if [ -n "$_ahome" ]; then
    _out3=$(
        _ui_stubs
        GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$IC" sh -c '
            . "$1"
            _gp_root_ok "$2"
            echo "rc2=$?"
        ' _ "$CORE" "$_ahome" 2>&1
    )
    if printf '%s' "$_out3" | grep -qF 'rc2=2'; then
        pass "root_ok: agent home refused with rc 2"
    else
        fail "root_ok: agent-home arm (out=$_out3)"
    fi
else
    # Loud skip row (#827 sweep): without it the pin vanishes silently
    # on hosts where getent cannot resolve a home (absent binary
    # included — the empty capture names no cause).
    echo "skip: root_ok agent-home arm did not run — getent could not resolve a home for $(id -un) here"
fi

# rc 4 arm (#1214, the _ghc_root_ok twin): the developer whole home.
# The suite host's DEFAULT_USER home IS the agent home (rc 2 would eat
# the row first), so the drive stubs getent (PATH prefix — the
# stat-stub idiom: the real binary baked absolute, unquoted delimiter,
# every $ escaped) to answer the DEFAULT_USER query with a scratch
# home while every other query passes through: the dev identity keys a
# RELOCATED home, the exact shape the arm exists for. The alias twin
# rides the resolved leg (realpath collapses the link).
mkdir -p "$WORK/wh1214/home" "$WORK/wh1214bin"
ln -s "$WORK/wh1214/home" "$WORK/wh1214/alias"
_gp1214_real="$(command -v getent || true)"
if [ -n "$_gp1214_real" ]; then
    cat >"$WORK/wh1214bin/getent" <<EOF
#!/bin/sh
if [ "\$1" = passwd ] && [ "\$2" = "wh1214dev" ]; then
    echo "wh1214dev:x:424242:424242:stub,,,:$WORK/wh1214/home:/bin/false"
else
    exec $_gp1214_real "\$@"
fi
EOF
    chmod +x "$WORK/wh1214bin/getent"
    printf 'DEFAULT_USER=wh1214dev\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
        "$(id -un)" "$(id -gn)" >"$WORK/wh1214-dev.conf"
    _out3=$(
        _ui_stubs
        GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$WORK/wh1214-dev.conf" \
            PATH="$WORK/wh1214bin:$PATH" sh -c '
            . "$1"
            _gp_root_ok "$2"
            echo "rc4=$?"
            _gp_root_ok "$3"
            echo "rc4alias=$?"
        ' _ "$CORE" "$WORK/wh1214/home" "$WORK/wh1214/alias" 2>&1
    )
    if printf '%s' "$_out3" | grep -qF 'rc4=4' &&
        printf '%s' "$_out3" | grep -qF 'rc4alias=4'; then
        pass "root_ok: developer whole home refused with rc 4 (getent spelling + resolved twin) (#1214)"
    else
        fail "root_ok: whole-home arm (out=$_out3) (#1214)"
    fi
else
    # Loud skip row (#827 sweep idiom): the arm never ran here.
    echo "skip: root_ok whole-home arm did not run — getent unavailable here"
fi

# trailing slash normalizes (the strip-then-compare parity).
_out4=$(_core_run '_gp_root_ok "$WORK/roots/r1/"; echo "norm=$_gp_root_norm"')
if printf '%s' "$_out4" | grep -qF "norm=$WORK/roots/r1"; then
    pass "root_ok: trailing slash stripped into _gp_root_norm"
else
    fail "root_ok: normalization (out=$_out4)"
fi

# Dot-form normalization (#996 G1/G4, strip-first order): `x//`, `x/.`
# and `x/./` are the same root — the gate accepts exactly the spellings
# the hook strip loop matches (the old form-gate-first order refused
# them and split the fast path from the authority). Interior segments
# keep refusing; "/" and "/." strip EMPTY into the rc-3 system arm.
_out4=$(_core_run '
    _t=0; _gp_root_ok "$WORK/roots/r1//" || _t=$?
    echo "a=$_t n=$_gp_root_norm"
    _t=0; _gp_root_ok "$WORK/roots/r1/." || _t=$?
    echo "b=$_t n=$_gp_root_norm"
    _t=0; _gp_root_ok "$WORK/roots/r1/./" || _t=$?
    echo "c=$_t n=$_gp_root_norm"
    _t=0; _gp_root_ok "$WORK/roots/r1//deep" || _t=$?
    echo "d=$_t"
    _t=0; _gp_root_ok "$WORK/roots/r1/./deep" || _t=$?
    echo "e=$_t"
    _t=0; _gp_root_ok "/." || _t=$?
    echo "f=$_t"
')
if printf '%s' "$_out4" | grep -qF "a=0 n=$WORK/roots/r1" &&
    printf '%s' "$_out4" | grep -qF "b=0 n=$WORK/roots/r1" &&
    printf '%s' "$_out4" | grep -qF "c=0 n=$WORK/roots/r1" &&
    printf '%s' "$_out4" | grep -qF "d=1" &&
    printf '%s' "$_out4" | grep -qF "e=1" &&
    printf '%s' "$_out4" | grep -qF "f=3"; then
    pass "root_ok: trailing x//, x/., x/./. normalize — interior forms and /. refuse (#996 G1/G4)"
else
    fail "root_ok: dot-form arms (out=$_out4)"
fi

# --- 3. storage resolution ---------------------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"
_out=$(_core_run 'unset GP_STORAGE; _gp_storage')
if [ "$_out" = "$WORK/roots/gitdirs" ]; then
    pass "storage: sibling of the first usable conf root derived"
else
    fail "storage: sibling derivation (got $_out)"
fi

# --- M2 (issue #1047): the derive's agent-home compare gates the EMPTY capture -----
# An empty getent capture degenerated "$_gps_ah"/* into /* — every
# candidate was skipped, the derive returned 1, and the caller's
# remediation row misdirected the operator to GITDIR_STORAGE while the
# conf was fine. The gate makes the empty-capture world derive NORMALLY
# (the getent stub sits INSIDE the eval string — the seam rule: an
# assignment prefix never reaches a conf-file reader). Issue #1278: the
# stub is a silent FILE on a stub PATH (absolute, the gate's healthy
# shape) — a getent SHELL FUNCTION is a bare-name non-verdict the
# health gate now refuses, which would flip this drive onto the gate
# arm (rc 1, no derive).
_m2_bin="$WORK/m2-getent-silent"
mkdir -p "$_m2_bin"
printf '#!/bin/sh\nexit 1\n' >"$_m2_bin/getent"
chmod 755 "$_m2_bin/getent"
_m2_rc=0
_m2_out="$(_core_run '
    PATH="'"$_m2_bin"':$PATH"
    export PATH
    _gp_storage_derive
' stdout)" || _m2_rc=$?
if [ "$_m2_rc" -eq 0 ] && [ "$_m2_out" = "$WORK/roots/gitdirs" ]; then
    pass "storage derive: an EMPTY agent-home capture still derives (M2 emptiness gate, #1047)"
else
    fail "storage derive empty-capture arm (rc=$_m2_rc out=$_m2_out) (#1047)"
fi

# --- issue #1278: the getent health gate ---------------------------------------
# _gp_getent_ok (the #1205 family posture / #1120 shape): only an
# ABSOLUTE command -v hit feeds the [ -x ] probe; a bare name (a shell
# function) and a relative (cwd-PATH) hit are non-verdicts and rc 1.
# The behavioral pair drives the REAL lib through _core_run: hostile-cwd
# planted getent over _gp_root_ok (marker-file proof — the home
# exclusions would ride a planted answer) and the bare-name function
# stub. GP_CONF_RELAX is UNSET inside the eval string (the harness
# default relaxes exactly the arms the gate guards; the seam rule).
_gp_hcw="$WORK/gp-hostile-cwd"
mkdir -p "$_gp_hcw/bin" "$WORK/roots/r1278"
printf '#!/bin/sh\n: >"%s"\n' "$WORK/gp-planted-marker" >"$_gp_hcw/bin/getent"
chmod 755 "$_gp_hcw/bin/getent"
_gp_hcw_rc=0
_gp_hcw_out="$(_core_run '
    unset GP_CONF_RELAX
    cd "'$_gp_hcw'" || exit 95
    PATH="bin:$PATH"
    export PATH
    _gp_root_ok "'"$WORK"'/roots/r1278"
' merged)" || _gp_hcw_rc=$?
if [ "$_gp_hcw_rc" -eq 5 ] &&
    printf '%s' "$_gp_hcw_out" | grep -qF 'getent is required but not installed' &&
    [ ! -e "$WORK/gp-planted-marker" ]; then
    pass "hostile-cwd planted getent: root_ok refuses, planted binary never executed (#1278)"
else
    fail "hostile-cwd planted getent arm drifted (rc=$_gp_hcw_rc out=$_gp_hcw_out marker=$([ -e "$WORK/gp-planted-marker" ] && echo present || echo absent)) (#1278)"
fi
_gp_bare_rc=0
_gp_bare_out="$(_core_run '
    unset GP_CONF_RELAX
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    _gp_root_ok "'"$WORK"'/roots/r1278"
' merged)" || _gp_bare_rc=$?
if [ "$_gp_bare_rc" -eq 5 ] &&
    printf '%s' "$_gp_bare_out" | grep -qF 'getent is required but not installed' &&
    ! printf '%s' "$_gp_bare_out" | grep -qF 'planted-answer'; then
    pass "bare-name getent (shell function): the non-verdict refuses, the function never answers (#1278)"
else
    fail "bare-name getent arm drifted (rc=$_gp_bare_rc out=$_gp_bare_out) (#1278)"
fi
# derive gate arm: an unusable getent refuses the derive (rc 1, the
# nothing-derivable contract) instead of deriving past an unprovable
# agent-home exclusion — the M2 twin above pins the healthy-getent side.
_gp_derive_rc=0
_gp_derive_out="$(_core_run '
    getent() { :; }
    _gp_storage_derive
' merged)" || _gp_derive_rc=$?
if [ "$_gp_derive_rc" -eq 1 ] &&
    printf '%s' "$_gp_derive_out" | grep -qF 'getent is required but not installed' &&
    printf '%s' "$_gp_derive_out" | grep -qF 'storage not derivable — getent unusable'; then
    pass "storage derive: an unusable getent refuses the derive, cause + consequence named (#1317 a H2)"
else
    fail "storage derive gate arm drifted (rc=$_gp_derive_rc out=$_gp_derive_out) (#1317 a H2)"
fi
check_live "the enumerate why-case names the gate (rc 5 arm, #1317 a H2)" \
    "$CORE" -Fq '5) _gpp_why="getent unusable — home exclusions unprovable" ;;'
check_live "the storage-init row names the gate instead of the combined causes (#1317 a H2)" \
    "$CORE" -Fq 'storage path refused — getent unusable, home exclusions unprovable'
check_live "the migrate row names the gate instead of the combined causes (#1317 a H2)" \
    "$CORE" -Fq 'project parent refused — getent unusable, home exclusions unprovable'
# devgit gate arm: the staged A11 harness (id answers 0, sudo records)
# plus a getent SHELL FUNCTION — the bare-name non-verdict leaves the
# home empty and the designed hop-less arm runs; the once-row names the
# health cause, the hop-less row names the loss, and the recorded sudo
# argv carries NO env HOME= hop.
_gp_dg_stage "${WORK:?}/a11/bin-gate" ''
rm -f "${WORK:?}/a11/sudo1278.log"
printf 'DEFAULT_USER=gpdev\nVERSION=9.9.9\n' >"${WORK:?}/a11/gate.conf"
_gp_dgg_rc=0
_gp_dgg_out="$(_core_run "
    getent() { :; }
    PATH=\"${WORK:?}/a11/bin-gate:\$PATH\"
    export PATH
    GP_DG_SUDO_LOG=\"${WORK:?}/a11/sudo1278.log\"
    GP_INSTALL_CONF=\"${WORK:?}/a11/gate.conf\"
    export GP_DG_SUDO_LOG GP_INSTALL_CONF
    _gp_devgit -C \"${WORK:?}/roots/r1278\" status --porcelain
" merged)" || _gp_dgg_rc=$?
_gp_dgg_sudo="$(cat "${WORK:?}/a11/sudo1278.log" 2>/dev/null || true)"
if [ "$_gp_dgg_rc" -eq 0 ] &&
    printf '%s' "$_gp_dgg_out" | grep -qF 'getent is required but not installed' &&
    printf '%s' "$_gp_dgg_out" | grep -qF 'cannot resolve the home of' &&
    printf '%s' "$_gp_dgg_sudo" | grep -qF -- '-u' &&
    ! printf '%s' "$_gp_dgg_sudo" | grep -qF 'env'; then
    pass "devgit: unusable getent takes the hop-less degrade, no env HOME hop, causes named (#1278)"
else
    fail "devgit gate arm drifted (rc=$_gp_dgg_rc sudo=$_gp_dgg_sudo out=$_gp_dgg_out) (#1278)"
fi
check_live "the _gp_getent_ok helper carries the absolute-value shape (#1278)" \
    "$CORE" -Fq '/*) [ -x "$_gpgo_bin" ] && _gpgo_ok=1 ;;'

printf 'GITDIR_STORAGE=%s\n' "$WORK/elsewhere" >"$IC.tmp"
mv "$IC.tmp" "$IC"
_out=$(_core_run 'unset GP_STORAGE; _gp_storage')
if [ "$_out" = "$WORK/elsewhere" ]; then
    pass "storage: GITDIR_STORAGE from install.conf wins over derivation"
else
    fail "storage: conf override (got $_out)"
fi

printf 'GITDIR_STORAGE=none\n' >"$IC.tmp"
mv "$IC.tmp" "$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _gp_storage') || _rc=$?
if [ "$_rc" = 2 ] && [ -z "$_out" ]; then
    pass "storage: the declined marker answers rc 2 (no path)"
else
    fail "storage: declined marker (rc=$_rc out=$_out)"
fi

printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\n' "$(id -un)" "$(id -un)" >"$IC"
_out=$(_core_run 'GP_STORAGE="$WORK/envstorage" _gp_storage')
if [ "$_out" = "$WORK/envstorage" ]; then
    pass "storage: GP_STORAGE env wins over everything"
else
    fail "storage: env override (got $_out)"
fi

# Dot-form strip on the value-class loop (#996 G4): the hook's storage
# leg strips the same shapes — `x//` and `x/.` seam values are the one
# storage, not two spellings of a foreign root.
_out=$(_core_run 'GP_STORAGE="$WORK/envstorage//" _gp_storage')
if [ "$_out" = "$WORK/envstorage" ]; then
    pass "storage: a x// seam value strips to the canonical storage (#996 G1)"
else
    fail "storage: x// strip (got $_out)"
fi
_out=$(_core_run 'GP_STORAGE="$WORK/envstorage/." _gp_storage')
if [ "$_out" = "$WORK/envstorage" ]; then
    pass "storage: a x/. seam value strips to the canonical storage (#996 G4)"
else
    fail "storage: x/. strip (got $_out)"
fi

# agent-home roots are skipped by the derivation (the design: the
# storage never lives inside the agent's home).
printf '%s\n' "$_ahome" >"$CONF"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _gp_storage') || _rc=$?
if [ "$_rc" = 1 ]; then
    pass "storage: agent-home conf root skipped, nothing derived"
else
    fail "storage: agent-home skip (rc=$_rc out=$_out)"
fi

: >"$CONF"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _gp_storage') || _rc=$?
if [ "$_rc" = 1 ]; then
    pass "storage: empty conf derives nothing (rc 1)"
else
    fail "storage: empty conf (rc=$_rc)"
fi

# --- 4. persist + drop on a scratch install.conf ------------------------------------

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
_out=$(_core_run '_gp_persist_storage "$WORK/new"; grep "^GITDIR_STORAGE=" "$IC"')
if [ "$_out" = "GITDIR_STORAGE=$WORK/new" ] &&
    [ "$(grep -c '^GITDIR_STORAGE=' "$IC")" = 1 ]; then
    pass "persist: existing key replaced in place, no duplicate"
else
    fail "persist: replace arm (out=$_out)"
fi

printf 'DEFAULT_USER=%s\n' "$(id -un)" >"$IC"
_out=$(_core_run '_gp_persist_storage "$WORK/new"; grep "^GITDIR_STORAGE=" "$IC"')
if [ "$_out" = "GITDIR_STORAGE=$WORK/new" ]; then
    pass "persist: key appended when absent"
else
    fail "persist: append arm (out=$_out)"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/new" >"$IC"
_out=$(_core_run '_gp_drop_storage; grep -c "^GITDIR_STORAGE=" "$IC" || true')
if [ "$_out" = 0 ]; then
    pass "drop: the key is removed, other keys survive"
else
    fail "drop: arm (count=$_out)"
fi

printf 'DEFAULT_USER=%s\n' "$(id -un)" >"$IC"
_out=$(
    GP_INSTALL_CONF="$WORK/missing-install.conf" sh -c '
        . "$1"
        # stdout render (round a S1 fix): production ui_error renders
        # on stdout; the stdout-only capture below pins that channel.
        ui_error() { echo "error: $*"; }
        _gp_persist_storage "$WORK/x"
    ' _ "$CORE" 2>/dev/null
) || true
if printf '%s' "$_out" | grep -qF 'install.conf not found'; then
    pass "persist: missing install.conf is a loud refusal"
else
    fail "persist: missing-conf arm (out=$_out)"
fi

# --- 4a. the staged conf-write contract (#985) --------------------------------------

# The persist/drop writers stage beside the conf and flip with one mv.
# The class contract (#985, the cat-over shape's defect): a FAILED flip
# leaves the original conf byte-intact — the earlier cat-over opened
# the live file O_TRUNC before writing and its failure arm removed the
# only intact copy — and cleans the staging file. A failing mv stub on
# PATH forces the exact failure path (kill/ENOSPC standing in).
mkdir -p "$WORK/mv-fail-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/mv-fail-bin/mv"
chmod 755 "$WORK/mv-fail-bin/mv"
_leftovers() { find "$WORK" -maxdepth 1 -name '*.opk-new.*' 2>/dev/null | wc -l | tr -d ' '; }

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-persist"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/mv-fail-bin:$PATH"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'install.conf flip failed — cannot persist the storage path' &&
    cmp -s "$IC" "$WORK/ic-before-persist" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: a failed flip names its cause, leaves the original conf intact, staging cleaned (#985, #1041)"
else
    fail "persist: failed-flip arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-persist" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-drop"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/mv-fail-bin:$PATH"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'install.conf flip failed — cannot drop the storage key' &&
    cmp -s "$IC" "$WORK/ic-before-drop" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: a failed flip names its cause, leaves the original conf intact, staging cleaned (#985, #1041)"
else
    fail "drop: failed-flip arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-drop" || echo yes) leftovers=$(_leftovers))"
fi

# The flip adopts the original's mode/ownership onto the staged twin
# (the old cat-over's inode-preservation rationale, kept under mv).
# The discriminating shape: a flip WITHOUT the adoption lands mktemp's
# 600 — the 640 below reddens exactly the deleted adoption legs.
# %G is asserted as a no-regression invariant, NOT a discriminator:
# fixture conf, runner and mktemp twin share one process identity (no
# setgid parent), so --reference copies an identical gid and the leg
# cannot redden in this suite — gid adoption itself is not unit-
# exercisable unprivileged (#1013 a A4, round b B1).
printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
chmod 640 "$IC"
_out=$(_core_run '_gp_persist_storage "$WORK/new"; grep "^GITDIR_STORAGE=" "$IC"')
if [ "$_out" = "GITDIR_STORAGE=$WORK/new" ] &&
    [ "$(stat -c '%a' "$IC")" = 640 ] &&
    [ "$(stat -c '%u' "$IC")" = "$(id -u)" ] &&
    [ "$(stat -c '%G' "$IC")" = "$(id -gn)" ] &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: the rewritten conf keeps mode and ownership (staged twin adopted, #985)"
else
    fail "persist: adoption arm (out=$_out mode=$(stat -c '%a' "$IC") owner=$(stat -c '%u' "$IC") grp=$(stat -c '%G' "$IC") leftovers=$(_leftovers))"
fi

# Drop's adoption twin: the drop flip gets the same success-path
# ownership assertions — deleting drop's chown/chmod block reddens
# HERE, the failed-flip pin above never reaches adoption semantics
# (#1013 a A2).
printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
chmod 640 "$IC"
_out=$(_core_run '_gp_drop_storage; grep -c "^GITDIR_STORAGE=" "$IC" || true')
if [ "$_out" = 0 ] &&
    [ "$(stat -c '%a' "$IC")" = 640 ] &&
    [ "$(stat -c '%u' "$IC")" = "$(id -u)" ] &&
    [ "$(stat -c '%G' "$IC")" = "$(id -gn)" ] &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: the rewritten conf keeps mode and ownership (drop adoption twin, #1013 a A2)"
else
    fail "drop: adoption arm (out=$_out mode=$(stat -c '%a' "$IC") owner=$(stat -c '%u' "$IC") grp=$(stat -c '%G' "$IC") leftovers=$(_leftovers))"
fi

# chown/chmod/awk/mktemp failure arms: a failing stub forces each arm —
# rc 1, the named-cause row, the original conf intact, the staging file
# cleaned (the rm -f leg is what the leftover count pins). The mktemp
# pins discriminate by CAUSE: the failed-flip triple above is also the
# mktemp-failure observable, so the pins assert the named-cause message
# (#1013 a A2/A3) — and since #1041 every arm below the mktemp guard
# refuses with its own row, so the chown/chmod/awk pins grep it too
# (those arms were silent before; the awk arm had no pin at all).
mkdir -p "$WORK/chown-fail-bin" "$WORK/chmod-fail-bin" "$WORK/awk-fail-bin" "$WORK/mktemp-fail-bin"
printf '#!/bin/sh\nexit 1\n' >"$WORK/chown-fail-bin/chown"
printf '#!/bin/sh\nexit 1\n' >"$WORK/chmod-fail-bin/chmod"
printf '#!/bin/sh\nexit 1\n' >"$WORK/awk-fail-bin/awk"
printf '#!/bin/sh\nexit 1\n' >"$WORK/mktemp-fail-bin/mktemp"
chmod 755 "$WORK/chown-fail-bin/chown" "$WORK/chmod-fail-bin/chmod" "$WORK/awk-fail-bin/awk" "$WORK/mktemp-fail-bin/mktemp"

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-chown-persist"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chown-fail-bin:$PATH"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'ownership adopt failed (chown) — cannot persist the storage path' &&
    cmp -s "$IC" "$WORK/ic-before-chown-persist" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: a failing chown adoption refuses with its named row, loud and clean (#1013 a A2, #1041)"
else
    fail "persist: chown-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-chown-persist" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-chown-drop"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chown-fail-bin:$PATH"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'ownership adopt failed (chown) — cannot drop the storage key' &&
    cmp -s "$IC" "$WORK/ic-before-chown-drop" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: a failing chown adoption refuses with its named row, loud and clean (#1013 a A2, #1041)"
else
    fail "drop: chown-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-chown-drop" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-chmod-persist"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chmod-fail-bin:$PATH"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'mode adopt failed (chmod) — cannot persist the storage path' &&
    cmp -s "$IC" "$WORK/ic-before-chmod-persist" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: a failing chmod adoption refuses with its named row, loud and clean (#1013 a A2, #1041)"
else
    fail "persist: chmod-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-chmod-persist" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-chmod-drop"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chmod-fail-bin:$PATH"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'mode adopt failed (chmod) — cannot drop the storage key' &&
    cmp -s "$IC" "$WORK/ic-before-chmod-drop" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: a failing chmod adoption refuses with its named row, loud and clean (#1013 a A2, #1041)"
else
    fail "drop: chmod-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-chmod-drop" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-awk-persist"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/awk-fail-bin:$PATH"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'awk staging failed (conf unreadable? planted dir? disk full?) — cannot persist the storage path' &&
    cmp -s "$IC" "$WORK/ic-before-awk-persist" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: a failing awk staging refuses with its named cause (#1041)"
else
    fail "persist: awk-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-awk-persist" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
cp "$IC" "$WORK/ic-before-awk-drop"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/awk-fail-bin:$PATH"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'awk staging failed (conf unreadable? planted dir? disk full?) — cannot drop the storage key' &&
    cmp -s "$IC" "$WORK/ic-before-awk-drop" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: a failing awk staging refuses with its named cause (#1041)"
else
    fail "drop: awk-fail arm (rc=$_rc changed=$(cmp -s "$IC" "$WORK/ic-before-awk-drop" || echo yes) leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/mktemp-fail-bin:$PATH"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (conf dir unwritable?) — cannot persist the storage path' &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: a failing mktemp refuses with its named cause (#1013 a A3)"
else
    fail "persist: mktemp-fail arm (rc=$_rc out=$_out leftovers=$(_leftovers))"
fi

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/mktemp-fail-bin:$PATH"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (conf dir unwritable?) — cannot drop the storage key' &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: a failing mktemp refuses with its named cause (#1013 a A3)"
else
    fail "drop: mktemp-fail arm (rc=$_rc out=$_out leftovers=$(_leftovers))"
fi

# --- the set-e-reachable cleanup-rm guard class (#1211, pr-1209 a B1) --------
# A bare cleanup rm inside a failure arm collapses the arm's designed
# render+rc contract into rm's rc: a failing simple command kills the run
# under set -eu (the pr-1209 a B1 probe, dash + bash), and a `|| handled`
# call site would suppress errexit for the whole body — which is why the
# drive calls the function BARE, inside an EXPLICIT `sh -c 'set -eu'`
# child whose own errexit does not depend on the driving shell's
# substitution semantics (a bash-as-sh suite unsets errexit inside the
# $() capture and neuters the kill form; #1281 a F1, probed both ways).
# The forced failure: the NUL-reader arm's cleanup rm cannot unlink,
# because the python3 stub chmod 000s the scoped TMPDIR (the staging
# temps' parent — unlink needs the directory's write bit) and exits 1,
# so the arm renders its refusal row, then rm fails. Named accepted
# residual: a ROOT-run suite deletes through a 000 dir — the suite is
# unprivileged by design (GP_ALLOW_NONROOT, the CI lanes non-root).
# The DISCRIMINATOR is the rc: the designed contract returns 2 (refused,
# stdout stays empty); an unguarded rm kills at the rm with rc 1 and the
# designed rc never surfaces.
mkdir -p "$WORK/gp1211-bin" "$WORK/gp1211-tmp"
cat >"$WORK/gp1211-bin/python3" <<EOF
#!/bin/sh
# test stub: the NUL reader "fails" (exit 1) after making the scoped
# TMPDIR undeletable — the reader arm's cleanup rm must not kill the
# run (#1211, the pr-1209 b C2 discipline).
chmod 000 "$WORK/gp1211-tmp"
exit 1
EOF
chmod 755 "$WORK/gp1211-bin/python3"
: >"$CONF"
_gp1211_rc=0
_gp1211_out=$(PATH="$WORK/gp1211-bin:$PATH" TMPDIR="$WORK/gp1211-tmp" \
    GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$IC" \
    GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 \
    sh -c 'set -eu; . "$1"; _gp_projects >"$2"' \
    _ "$CORE" "$WORK/gp1211.out" 2>&1) || _gp1211_rc=$?
chmod 755 "$WORK/gp1211-tmp"
if [ "$_gp1211_rc" = 2 ] &&
    printf '%s' "$_gp1211_out" | grep -qF 'the NUL reader failed — cannot enumerate .git entries safely (nothing authorized)' &&
    [ ! -s "$WORK/gp1211.out" ]; then
    pass "projects: the reader-refusal arm keeps its designed rc 2 through a failing cleanup rm (#1211)"
else
    fail "projects: reader-refusal arm died on the cleanup rm -- set -e guard missing (rc=$_gp1211_rc out=$(printf '%s' "$_gp1211_out" | head -2)) (#1211)"
fi

# The class count pins (#1211): the sweep's evidence. Presence — all 65
# member cleanups carry the || true guard (the pr-1209 b C2 product);
# absence — every live rm-led line carries SOME handler (the 65 guards or
# a designed act: the || { recovery handlers and the rc-captured
# rmok arms stay bare-by-design). live_src strips comments, so a
# commented-out guard stops counting (the survivor trap).
_gp1211_g="$(live_src "$CORE" | grep -cE '^[[:space:]]*rm .* \|\| true$' || true)"
if [ "${_gp1211_g:-0}" -eq 65 ]; then
    pass "protection: all 65 set-e-reachable cleanup rms carry the || true guard (#1211)"
else
    fail "protection: rm-guard count drifted: found ${_gp1211_g:-0} of 65 (#1211)"
fi
_gp1211_b="$(live_src "$CORE" | grep -E '^[[:space:]]*rm ' | grep -cvE '\|\|' || true)"
if [ "${_gp1211_b:-0}" -eq 0 ]; then
    pass "protection: no bare rm-led line without a handler remains (#1211)"
else
    fail "protection: bare rm-led lines remain: ${_gp1211_b:-0} (#1211)"
fi

# Production channel contract (round a S1 fix): the stub-driven row pins
# observe the channel the STUB renders, so a regression inside the REAL
# ui.sh/_ui_label would be invisible to them. This pin executes the real
# ui_error (real ui.sh, NO_COLOR=1) in an isolated subshell and asserts
# the row on STDOUT with stderr empty — the channel the named-cause
# rows must land on in production. (The ui.sh path is assigned BEFORE
# the sh -c calls: a `VAR=x cmd "$VAR"` prefix would expand the OLD
# value — empty when unset — and the child's sourcing failure would
# abort the set -e suite; both captures below carry rc guards, so the
# pin renders its fail row instead, round b B1/B2.)
_UI_SH="$REPO_FILES/sh/ui.sh"
_ui_prc=0
_ui_pout="$(NO_COLOR=1 sh -c '. "$1" && ui_error "channel contract probe"' _ "$_UI_SH" 2>/dev/null)" || _ui_prc=$?
# rc-guarded too (round b B2): a ui.sh-level drift (missing file,
# syntax error, renamed ui_error) must fail the PIN, not abort the
# suite mid-run — the channel contract itself is asserted below.
_ui_perr="$(NO_COLOR=1 sh -c '. "$1" && ui_error "channel contract probe"' _ "$_UI_SH" 2>&1 1>/dev/null)" || true
if [ "$_ui_prc" = 0 ] &&
    printf '%s' "$_ui_pout" | grep -qF 'channel contract probe' &&
    [ -z "$_ui_perr" ]; then
    pass "ui_error renders rows on stdout — the production channel (round a S1)"
else
    fail "ui_error channel contract (rc=$_ui_prc out=$_ui_pout err=$_ui_perr)"
fi

# --- 4b. planted-directory gates (#1037, the #1035 W2 class) -----------------
# The [ -f ] entry checks refuse a PRE-planted dir ("install.conf not
# found"), but one planted in the staging WINDOW is absorbed by the flip:
# mv with a DIRECTORY at the destination relocates the twin INSIDE it,
# rc 0, success claimed with no conf at the name. The gates sit
# immediately before the mv (the staged_write placement). The drive plants
# through a stubbed chown — the adoption step INSIDE the window — so the
# real filesystem carries the directory when the gate runs: the refusal
# must fire before any flip, the plant must stay empty (no twin inside)
# and the staging must be cleaned (a sabotaged gate relocates the twin
# and answers rc 0 — both legs red).
mkdir -p "$WORK/chown-plant-bin"
printf '#!/bin/sh\n[ -n "${GP_PLANT_TARGET:-}" ] || exit 97\nrm -f "$GP_PLANT_TARGET"\nmkdir "$GP_PLANT_TARGET" || exit 97\nexit 0\n' \
    >"$WORK/chown-plant-bin/chown"
chmod 755 "$WORK/chown-plant-bin/chown"

printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chown-plant-bin:$PATH"; export GP_PLANT_TARGET="$IC"; _gp_persist_storage "$WORK/new"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "$IC is a directory — cannot persist the storage path" &&
    [ -d "$IC" ] &&
    [ -z "$(find "$IC" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    [ "$(_leftovers)" = 0 ]; then
    pass "persist: an in-window directory plant refuses before the flip (#1037)"
else
    fail "persist: planted-dir arm (rc=$_rc out=$_out leftovers=$(_leftovers))"
fi

# The persist plant replaced the conf file with a directory — the drop
# drive re-arms its own fixture (rm the plant, rewrite the conf), and the
# final restore hands a file back to the sections below.
rm -rf "${IC:?}"
printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/chown-plant-bin:$PATH"; export GP_PLANT_TARGET="$IC"; _gp_drop_storage' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "$IC is a directory — cannot drop the storage key" &&
    [ -d "$IC" ] &&
    [ -z "$(find "$IC" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    [ "$(_leftovers)" = 0 ]; then
    pass "drop: an in-window directory plant refuses before the flip (#1037)"
else
    fail "drop: planted-dir arm (rc=$_rc out=$_out leftovers=$(_leftovers))"
fi

# The plants replaced the conf file — restore it for the sections below.
rm -rf "${IC:?}"
printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=%s\n' "$(id -un)" "$WORK/old" >"$IC"

# Authority pins (the #1036 a V3 shape): the probes sit at the flip's
# authority — the functions run elevated (the consented sudo opk
# git-protection run), so the gates probe bare, under the flip's own mv.
check_live "persist gate probes under the flip's authority (#1037)" \
    "$CORE" -qF 'if [ -d "$_gpps_ic" ]; then'
check_live "drop gate probes under the flip's authority (#1037)" \
    "$CORE" -qF 'if [ -d "$_gpds_ic" ]; then'
# The two-tier row naming (#1039 b B1, the #1035 model at test-kit-cli.sh):
# the behavioral legs above carry the FULL interpolated row (a reversion
# to the pre-fix constant rows reds them); these source pins anchor the
# suffix family itself.
check_live "persist refusal row names the resolved conf path (#1039 b B1)" \
    "$CORE" -qF 'is a directory — cannot persist the storage path'
check_live "drop refusal row names the resolved conf path (#1039 b B1)" \
    "$CORE" -qF 'is a directory — cannot drop the storage key'

# #896 (S2 twin), behavioral: _gp_devuser refuses a flag-shaped conf
# DEFAULT_USER — the empty-only refusal passed such a value verbatim
# to the chown/getent/sudo -u operands (the chown arg becomes a
# dash-leading option-parse error, sudo consumes the token as its -u
# VALUE). The gate refuses loud with the sanitized name in the
# message. The conf seam is injected INSIDE the eval string (the
# _core_run harness assigns GP_INSTALL_CONF unconditionally — the
# outer-prefix discard shape).
printf 'DEFAULT_USER=-n\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$WORK/install-flag966.conf"
_gp966_rc=0
_gp966_out="$(_core_run 'GP_INSTALL_CONF="$WORK/install-flag966.conf"; _gp_devuser')" || _gp966_rc=$?
if [ "$_gp966_rc" -ne 0 ] &&
    printf '%s' "$_gp966_out" | grep -qF 'invalid DEFAULT_USER value in' &&
    printf '%s' "$_gp966_out" | grep -qF "('-n')"; then
    pass "git-protection core: a flag-shaped DEFAULT_USER refuses at the conf read (#896 S2 twin)"
else
    fail "git-protection core: flag-shaped DEFAULT_USER not refused (rc=$_gp966_rc out=$_gp966_out) (#896 S2 twin)"
fi
# #896 (S2 twin), source pin: the needle ties the behavioral arm to the
# shipped bytes and reds on a leg-only deletion. The message names the
# RESOLVED seam (GP_INSTALL_CONF honored — pr-00900 a X4), so the
# needle carries the seam expansion, not a hardcoded filename.
check_live "git-protection core devuser gate carries the DEFAULT_USER charset refusal (#896 S2 twin)" \
    "$CORE" -qF 'invalid DEFAULT_USER value in $_gpd_ic'

# --- 4b. the sharing-group resolution (#932 G3, the live-wins parity) ---------------
# _gp_group used to resolve OPENCODE_GROUP conf-only: a stale conf group
# re-pinned adopted storage gitdirs to a group the agent is not in (the
# lockout — every on/update/reheal pass, round-2 MED), and the two heal
# shapes armed two different groups' birth-net defaults on the same
# storage gitdir (g:CONF here vs g:LIVE in heal-index-head's ref-dir
# leg). The parity pins, keyed on the conf seam injected INSIDE the eval
# string (the _core_run harness assigns GP_INSTALL_CONF
# unconditionally — the outer-prefix discard shape):
#   (a) a resolvable agent user: the LIVE primary group wins over any
#       conf-stale value (heal-index-head's #818 a G1 leg-(a) twin);
#   (b) an unresolvable agent user: the conf value stands (the leg-(b)
#       twin — the arm a deliberately-set sharing group rides where the
#       live probe cannot resolve);
#   (c) a garbage-shaped conf group: bounced to the canonical literal
#       in BOTH live arms — never a garbage operand;
#   (d) a flag-shaped conf USER: gated at the probe — `id -gn -n` would
#       answer with the CALLER's group (the #860 F20 steering shape, now
#       closed at the group probe; the measure-zero window: a host whose
#       suite user's PRIMARY group is literally `opencode` cannot
#       discriminate here, the same documented window heal's leg (a)
#       carries).
_g1live="$(id -gn "$(id -un)")"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=zzz-stale-grp\n' \
    "$(id -un)" "$(id -un)" >"$WORK/ic-grp-stale.conf"
_gp932a="$(_core_run 'GP_INSTALL_CONF="$WORK/ic-grp-stale.conf"; _gp_group')"
if [ "$_gp932a" = "$_g1live" ]; then
    pass "git-protection core: _gp_group resolves the LIVE primary group over a stale conf value (#932 G3)"
else
    fail "git-protection core: stale conf group reached the operands ($_gp932a) (#932 G3)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=zzz-932-nobody\nOPENCODE_GROUP=zzz-div-grp\n' \
    "$(id -un)" >"$WORK/ic-grp-div.conf"
_gp932b="$(_core_run 'GP_INSTALL_CONF="$WORK/ic-grp-div.conf"; _gp_group')"
if [ "$_gp932b" = "zzz-div-grp" ]; then
    pass "git-protection core: an unresolvable agent user falls back to the conf group (#932 G3 leg b)"
else
    fail "git-protection core: conf-group fallback broken ($_gp932b) (#932 G3 leg b)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=zzz-932-nobody\nOPENCODE_GROUP=devs shared\n' \
    "$(id -un)" >"$WORK/ic-grp-garbage.conf"
_gp932c="$(_core_run 'GP_INSTALL_CONF="$WORK/ic-grp-garbage.conf"; _gp_group')"
if [ "$_gp932c" = "opencode" ]; then
    pass "git-protection core: a garbage-shaped conf group never reaches an operand (#932 G3)"
else
    fail "git-protection core: garbage conf group not bounced ($_gp932c) (#932 G3)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=-n\nOPENCODE_GROUP=devs shared\n' \
    "$(id -un)" >"$WORK/ic-grp-flag.conf"
_gp932d="$(_core_run 'GP_INSTALL_CONF="$WORK/ic-grp-flag.conf"; _gp_group')"
if [ "$_gp932d" = "opencode" ]; then
    pass "git-protection core: a flag-shaped conf user is gated at the group probe (#860 F20 shape, #932 G3)"
else
    fail "git-protection core: flag-shaped user steered the group probe ($_gp932d) (#932 G3)"
fi
check_live "git-protection core: the group probe carries the live-wins resolution (#932 G3)" \
    "$CORE" -qF '_gpg_live="$(id -gn "$_gpg_au" 2>/dev/null || true)"'

# --- 5. project classification -------------------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"
mkdir -p "$WORK/storage"
_mkrepo "$WORK/roots/r1/classic"

_mkrepo "$WORK/roots/r1/nailedp"
rm -rf "${WORK:?}/roots/r1/nailedp/.git"
mkdir -p "$WORK/storage/nailedp.git"
printf 'gitdir: %s\n' "$WORK/storage/nailedp.git" >"$WORK/roots/r1/nailedp/.git"
touch "$WORK/roots/r1/nailedp/.git.nailed"

_mkrepo "$WORK/roots/r1/unnailedp"
rm -rf "${WORK:?}/roots/r1/unnailedp/.git"
mkdir -p "$WORK/storage/unnailedp.git"
printf 'gitdir: %s\n' "$WORK/storage/unnailedp.git" >"$WORK/roots/r1/unnailedp/.git"

mkdir -p "$WORK/roots/r1/foreign"
printf 'gitdir: /somewhere/else.git\n' >"$WORK/roots/r1/foreign/.git"
mkdir -p "$WORK/roots/r1/wtreg/.git"

_out=$(_core_run '_gp_projects')
for _want in "classic $WORK/roots/r1/classic" \
    "nailed $WORK/roots/r1/nailedp" \
    "unnailed $WORK/roots/r1/unnailedp" \
    "foreign-pointer $WORK/roots/r1/foreign" \
    "worktree-reg $WORK/roots/r1/wtreg"; do
    if printf '%s\n' "$_out" | grep -qxF "$_want"; then
        pass "classify: $_want"
    else
        fail "classify: $_want (out=$(printf '%s' "$_out" | tr '\n' ';'))"
    fi
done

# a refused conf line authorizes nothing (stdout data channel stays
# empty) and says why on stderr — the loud-skip contract.
printf '%s\n' "/etc" >"$CONF"
_rc=0
_out=$(_core_run 'unset GP_CONF_RELAX; _gp_projects') || _rc=$?
if ! printf '%s' "$_out" | grep -qE '^(classic|nailed|unnailed|foreign-pointer|worktree-reg|submodule-reg) ' &&
    printf '%s' "$_out" | grep -qF 'system path is never a project root'; then
    pass "classify: refused conf line yields no projects, says why"
else
    fail "classify: refused conf line (out=$_out)"
fi

# the developer whole-home conf line joins the family (#1214, rc 4):
# the why row names the whole-home reason on stderr, the data channel
# stays empty. The stubbed-getent environment from the rc-4 gate pin
# above (wh1214dev keys the scratch home — the suite host's own
# DEFAULT_USER home is the agent home, rc 2 would eat the row).
if [ -n "${_gp1214_real:-}" ]; then
    printf '%s\n' "$WORK/wh1214/home" >"$CONF"
    _gp1214_env='unset GP_CONF_RELAX; PATH="$WORK/wh1214bin:$PATH"; export PATH'
    _gp1214_env="$_gp1214_env; GP_INSTALL_CONF='$WORK/wh1214-dev.conf'; _gp_projects"
    _rc=0
    _out=$(_core_run "$_gp1214_env") || _rc=$?
    if ! printf '%s' "$_out" | grep -qE '^(classic|nailed|unnailed|foreign-pointer|worktree-reg|submodule-reg) ' &&
        printf '%s' "$_out" | grep -qF "developer whole home is never a project root: $WORK/wh1214/home"; then
        pass "classify: a whole-home conf line yields no projects, says why (#1214)"
    else
        fail "classify: whole-home conf line (out=$_out) (#1214)"
    fi
else
    echo "skip: classify whole-home arm did not run — getent unavailable here"
fi

# an unreadable subtree under a good root: the scan note fires on
# stderr, the data channel keeps the readable projects (the
# git-heal-status twin shape — find rc 1 must not be silence).
# Root-hermetic (#859): root reads through 000, the note never
# renders there.
printf '%s\n' "$WORK/roots/r1" >"$CONF"
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/roots/r1/locked/sub"
    _mkrepo "$WORK/roots/r1/locked/sub/inner"
    chmod 000 "$WORK/roots/r1/locked/sub"
    _rc=0
    _out=$(_core_run '_gp_projects') || _rc=$?
    chmod 755 "$WORK/roots/r1/locked/sub"
    if printf '%s' "$_out" | grep -qF 'scan may be incomplete under' &&
        printf '%s' "$_out" | grep -qF "classic $WORK/roots/r1/classic"; then
        pass "classify: unreadable subtree renders the incompleteness note, data flows"
    else
        fail "classify: unreadable-subtree arm (out=$_out)"
    fi
else
    echo "  SKIP  unreadable-subtree scan-note arm needs a non-root suite user (root reads through 000) (#859)"
fi

# --- 5b. the storage-parent probe (the #1105 false-clean detector arm) ---------
# BOTH legs of the parent check render their own skip row when they
# cannot run (the false-clean direction on a security-visibility row):
# the stat group read (a vanished parent, a non-searchable ancestor,
# root-squash) and the -maxdepth 0 find probe (the stat→find race).
# The dead-LEG arms are driven by OPERAND-KEYED PATH STUBS (the
# conventions.md stub idiom: real binary baked absolute, unquoted
# delimiter, every $ escaped): only the marked operand dies, every
# other find/stat call in the suite delegates — deterministic and
# root-hermetic. Fixture cost (~65 lines) deliberately exceeds the
# LOW-severity pin budget: the #1105 triage record prescribes the
# operand-keyed stub drive class for this exact fix shape
# (conventions.md "Pin-cost budget", the explicit-prescription arm).
_find_real="$(command -v find)"
cat >"$WORK/bin/find" <<EOF
#!/bin/sh
if [ "\${GP_FIND_DEAD:-}" = "1" ] && [ "\$1" = "\${GP_FIND_DEAD_PARENT:-}" ]; then
    echo "find: '\$1': Permission denied (stub)" >&2
    exit 1
fi
exec $_find_real "\$@"
EOF
chmod 755 "$WORK/bin/find"
_stat_real="$(command -v stat)"
cat >"$WORK/bin/stat" <<EOF
#!/bin/sh
if [ "\${GP_STAT_DEAD:-}" = "1" ] && [ "\$3" = "\${GP_STAT_DEAD_PARENT:-}" ]; then
    echo "stat: cannot stat '\$3' (stub)" >&2
    exit 1
fi
exec $_stat_real "\$@"
EOF
chmod 755 "$WORK/bin/stat"
# The probe fixture sets the conf triple HOST-INDEPENDENTLY: the last
# earlier `$IC` writer is the #1037 planted-dir restore (DEFAULT_USER +
# GITDIR_STORAGE only — no OPENCODE keys), so without this write
# _gp_group would fall back to the canonical 'opencode' group — masked
# on kit-developer hosts (the user exists there) and fatal on foreign
# hosts (the CI runner has no opencode user: chown runner:opencode
# dies). The suite's local convention is per-section conf fixtures;
# this block writes its own before any drive.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
# The probe fixture's arms set the parent mode EXPLICITLY (a mkdir
# follows the suite umask — 002 on user-private-group hosts makes new
# dirs group-writable, which would silently turn the tight arms loose).
mkdir -p "$WORK/sp"
chmod 775 "$WORK/sp"

# Dead-probe arm: the parent is group-writable (the warn WOULD be due),
# the find probe dies — the skip row fires instead, the group-writable
# warn does NOT (a live probe would have warned: the absence leg proves
# the death was observed), and the storage init itself still succeeds
# (the probe is advisory to the shape).
_sp_rc=0
_sp_out="$(GP_FIND_DEAD=1 GP_FIND_DEAD_PARENT="$WORK/sp" \
    _core_run "_gp_storage_init $WORK/sp/storage")" || _sp_rc=$?
_sp_skip=0
_sp_warn=0
printf '%s' "$_sp_out" | grep -qF 'group-write check skipped' && _sp_skip=1
printf '%s' "$_sp_out" | grep -qF 'is group-writable for' && _sp_warn=1
check "protection: dead storage-parent probe still inits (rc 0)" [ "$_sp_rc" = 0 ]
check "protection: dead storage-parent probe renders the skip row" [ "$_sp_skip" = 1 ]
check "protection: dead storage-parent probe never reads as tight (no warn)" \
    [ "$_sp_warn" = 0 ]
check "protection: dead-probe arm leaves the storage shape intact" \
    [ "$(stat -c %a "$WORK/sp/storage")" = "3770" ]

# Healthy-tight control: the same fixture, stub disarmed, parent tight —
# silent (no skip row, no warn). The capture is rc-masked (a drive death
# must fail THIS check loudly, never abort the suite mid-way — the
# pr-00868 partial-assertion class).
chmod 755 "$WORK/sp"
_sp_rc=0
_sp_out="$(_core_run "_gp_storage_init $WORK/sp/storage2")" || _sp_rc=$?
check "protection: healthy tight parent drive runs (rc 0)" [ "$_sp_rc" = 0 ]
check "protection: healthy tight parent renders nothing" [ -z "$_sp_out" ]

# Positive control: parent group-writable, stub live — the warn fires
# (the probe still observes the tight/loose verdict through the stub).
chmod 775 "$WORK/sp"
_sp_rc=0
_sp_out="$(_core_run "_gp_storage_init $WORK/sp/storage3")" || _sp_rc=$?
_sp_warn=0
printf '%s' "$_sp_out" | grep -qF 'is group-writable for' && _sp_warn=1
check "protection: loose parent drive runs (rc 0)" [ "$_sp_rc" = 0 ]
check "protection: loose parent still warns (stub-neutral probe)" [ "$_sp_warn" = 1 ]

# Stat-death arm (the leg the issue's own race window names first): the
# parent is group-writable (a live stat would reach the warn through the
# find probe), the stat group read dies — the skip row fires with the
# stat cause, the warn does NOT, and the storage init still succeeds.
chmod 775 "$WORK/sp"
_sp_rc=0
_sp_out="$(GP_STAT_DEAD=1 GP_STAT_DEAD_PARENT="$WORK/sp" \
    _core_run "_gp_storage_init $WORK/sp/storage4")" || _sp_rc=$?
_sp_stat=0
_sp_warn=0
printf '%s' "$_sp_out" | grep -qF 'stat failed' && _sp_stat=1
printf '%s' "$_sp_out" | grep -qF 'is group-writable for' && _sp_warn=1
check "protection: dead stat leg still inits (rc 0)" [ "$_sp_rc" = 0 ]
check "protection: dead stat leg renders its skip row" [ "$_sp_stat" = 1 ]
check "protection: dead stat leg never reads as tight (no warn)" [ "$_sp_warn" = 0 ]
check "protection: stat-death arm leaves the storage shape intact" \
    [ "$(stat -c %a "$WORK/sp/storage4")" = "3770" ]

# Construct pins: the hoisted parent twin and both skip rows (rider-lint
# canonical shape).
check_live "protection: parent probe arms the stripped dirname twin" \
    "$CORE" -qF '_gpsi_parent_show="$(printf'
check_live "protection: parent skip rows name the skipped check" \
    "$CORE" -qF 'group-write check skipped'
check_live "protection: parent skip rows carry the tightness rule" \
    "$CORE" -qF 'an unreadable parent must not read as tight'
check_live "protection: parent probe captures the walk rc" \
    "$CORE" -qF '_gpsi_hit=$(find "$_gpsi_parent" -maxdepth 0 -perm -g+w 2>"$_gpsi_err")'
check_live "protection: parent mktemp guard names its cause" \
    "$CORE" -qF 'mktemp failed — is \$TMPDIR writable?'
check_live "protection: stat-death skip row names the leg" \
    "$CORE" -qF '(stat failed: $_gpsi_cause)'
# The parent twin family is count-pinned over the function's own range
# (the AG1/AG2 form, the AC4 lesson): arming + the four render rows
# (mktemp guard, group-writable warn, stat-death skip, probe-death skip).
_gp_c12_n="$(sed -n '/^_gp_storage_init() {/,/^}$/p' "$CORE" | grep -cF '_gpsi_parent_show' || true)"
if [ "${_gp_c12_n:-0}" -eq 5 ]; then
    pass "protection: parent twin family renders the stripped dirname (arming + 4)"
else
    fail "protection: the parent display family found ${_gp_c12_n:-0} of 5"
fi

# --- 6. the atomic migrate -----------------------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
rm -rf "${WORK:?}/storage"
mkdir -p "$WORK/storage"
_mkrepo "$WORK/roots/r1/proj1"

_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/proj1" yes') || _rc=$?
_ptr=$(cat "$WORK/roots/r1/proj1/.git" 2>/dev/null)
if [ "$_rc" = 0 ] && [ -d "$WORK/storage/proj1.git" ] &&
    [ "$_ptr" = "gitdir: $WORK/storage/proj1.git" ] &&
    [ -f "$WORK/roots/r1/proj1/.git.nailed" ] &&
    git -C "$WORK/roots/r1/proj1" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "migrate: happy path — pointer written, gitdir moved, nailed, git green"
else
    fail "migrate: happy path (rc=$_rc ptr=$_ptr out=$_out)"
fi

# the migrated gitdir carries the relocated heal: the MODE contract is
# the discriminator (#754 a B11 — ownership legs are vacuous when
# dev==agent==runner; the mode classes separate): config-class 644
# (no group write), operand-class 664, hooks 755 (setgid may ride:
# numeric chmod does NOT clear a directory's setgid on Linux —
# measured; harmless, the contract is no group WRITE), sticky+setgid
# on the gitdir (the #651 group-baseline semantics — the exact base
# mode rides the source tree's umask, only the added bits are the
# contract).
_mode_cfg=$(stat -c %a "$WORK/storage/proj1.git/config")
_mode_idx=$(stat -c %a "$WORK/storage/proj1.git/index")
_mode_msg=$(stat -c %a "$WORK/storage/proj1.git/COMMIT_EDITMSG")
_mode_hooks=$(stat -c %a "$WORK/storage/proj1.git/hooks")
_hooks_ok=0
case "$_mode_hooks" in
    755 | 2755) _hooks_ok=1 ;;
esac
# The index is umask-tolerant: _gp_verify's own status refresh may
# rewrite it under the invoking umask (002 here -> 664, CI's 022 ->
# 644; measured on the CI runner) — git floats operand modes by
# design (#671). The CLASS discriminator is config-no-group-write vs
# COMMIT_EDITMSG-group-write; the index asserts only the two observed
# post-status shapes.
_idx_ok=0
case "$_mode_idx" in
    644 | 664) _idx_ok=1 ;;
esac
if [ "$_mode_cfg" = 644 ] && [ "$_idx_ok" = 1 ] &&
    [ "$_mode_msg" = 664 ] && [ "$_hooks_ok" = 1 ] &&
    [ -k "$WORK/storage/proj1.git" ] && [ -g "$WORK/storage/proj1.git" ]; then
    pass "migrate: relocated heal — mode classes 644/664/755 + sticky+setgid"
else
    fail "migrate: heal contract (cfg=$_mode_cfg idx=$_mode_idx msg=$_mode_msg hooks=$_mode_hooks)"
fi

# --- 6a. the #840 birth-net arming at adopt ---------------------------------------
# The migration heal arms the default-ACL template on every dir of the
# migrated gitdir BY CONSTRUCTION (the scratch roots carry no baseline:
# the net can only come from the heal), while the pins keep hooks/
# deliberately un-armed (arm BEFORE the pins, setfacl -b strips
# defaults too — measured, #836). Tool-gated: the unit host and CI
# carry the acl tools; the getfacl -d probe prints the default entries
# (nothing on an unarmed dir).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _bn_ok=0
    if getfacl -d --omit-header -p "$WORK/storage/proj1.git" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/storage/proj1.git/refs" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/storage/proj1.git/objects" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/storage/proj1.git/hooks" 2>/dev/null)" ]; then
        _bn_ok=1
    fi
    if [ "$_bn_ok" = 1 ]; then
        pass "migrate: the heal arms the birth net (root/refs/objects), hooks stays un-armed (#840)"
    else
        fail "migrate: birth-net leg (root=$(getfacl -d --omit-header -p "$WORK/storage/proj1.git" 2>/dev/null | tr '\n' ' ') hooks=$(getfacl -d --omit-header -p "$WORK/storage/proj1.git/hooks" 2>/dev/null | tr '\n' ' ')) (#840)"
    fi
else
    echo "skip: acl tools unavailable — the #840 adopt-arming arm did not run"
fi

# skip arms: no .git, not a gitdir shape, symlinked .git.
mkdir -p "$WORK/roots/r1/nogit"
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/nogit" yes')
if printf '%s' "$_out" | grep -qF 'skip: no classic .git dir'; then
    pass "migrate: no .git is a skip"
else
    fail "migrate: nogit arm (out=$_out)"
fi

mkdir -p "$WORK/roots/r1/notgit/.git"
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/notgit" yes')
if printf '%s' "$_out" | grep -qF 'skip: not a (common) gitdir shape'; then
    pass "migrate: non-gitdir .git is a skip"
else
    fail "migrate: notgit arm (out=$_out)"
fi

mkdir -p "$WORK/roots/r1/linktarget/.git"
mktarget="$WORK/roots/r1/linktarget/.git"
ln -s "$mktarget" "$WORK/roots/r1/symproj/.git" 2>/dev/null || {
    mkdir -p "$WORK/roots/r1/symproj"
    ln -s "$mktarget" "$WORK/roots/r1/symproj/.git"
}
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/symproj" yes')
if printf '%s' "$_out" | grep -qF 'skip: .git is a symlink'; then
    pass "migrate: symlinked .git refused (L5 final-component gate)"
else
    fail "migrate: symlink arm (out=$_out)"
fi

# naming rule (#764 topic 1): a project NESTED below its conf root is
# named <parent>-<basename>.git — the same basename in two folders no
# longer collides (r1/proj1 above is top-level and keeps proj1.git).
_mkrepo "$WORK/roots/r1/sub/proj1"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/sub/proj1" yes') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/storage/sub-proj1.git" ] &&
    [ "$(cat "$WORK/roots/r1/sub/proj1/.git")" = "gitdir: $WORK/storage/sub-proj1.git" ]; then
    pass "migrate: a nested project is named <parent>-<basename>.git (#764)"
else
    fail "migrate: nested naming arm (rc=$_rc out=$_out)"
fi

# the suffix loop stays the belt for same-parent duplicates: a
# pre-#764 entry (or a since-deleted checkout of that name) already
# holds the name.
mkdir -p "$WORK/storage/sub2-dup.git"
_mkrepo "$WORK/roots/r1/sub2/dup"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/sub2/dup" yes') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/storage/sub2-dup-2.git" ] &&
    [ "$(cat "$WORK/roots/r1/sub2/dup/.git")" = "gitdir: $WORK/storage/sub2-dup-2.git" ] &&
    [ -d "$WORK/storage/sub2-dup.git" ]; then
    pass "migrate: a taken name under one parent gets the -2 suffix (#764)"
else
    fail "migrate: collision arm (rc=$_rc out=$_out)"
fi

# _gp_entry_name matrix (#764 topic 1): one level deep only, the plain
# basename directly under a conf root (trailing slash on the conf line
# or the project path alike), outside every conf root prefixed, an
# absent conf and an over-long parent both falling back to the
# basename. Each row prints the name; r1 is the conf root here.
_en() { # <path> -> sets _en_out (the name) and _en_rc; no command
    # substitution on purpose: a subshell would lose _en_rc for the caller.
    _en_rc=0
    _en_out=$(_core_run "_gp_entry_name \"$1\"") || _en_rc=$?
}
_enlong=$(printf '%0.sx' $(seq 1 250))
for _en_row in \
    "$WORK/roots/r1/proj1|proj1" \
    "$WORK/roots/r1/proj1/|proj1" \
    "$WORK/roots/r1/sub/proj1|sub-proj1" \
    "$WORK/roots/r1/a/b/c|b-c" \
    "$WORK/elsewhere/deep/x|deep-x" \
    "$WORK/elsewhere/$_enlong/x|x"; do
    _en_exp=${_en_row#*|}
    _en_p=${_en_row%|*}
    _en "$_en_p"
    if [ "$_en_rc" = 0 ] && [ "$_en_out" = "$_en_exp" ]; then
        pass "entry-name: $(printf '%s' "${_en_p#*"$WORK"/}" | cut -c1-44) -> $_en_exp"
    else
        fail "entry-name: $(printf '%s' "$_en_p" | cut -c1-60) (expected $_en_exp, got '$_en_out', rc=$_en_rc)"
    fi
done
# conf line with a trailing slash still names the root; with NO conf
# there is no root to compare against — a nested project takes the
# prefix exactly like one outside every conf root (row above).
printf '%s/\n' "$WORK/roots/r1" >"$CONF"
_en "$WORK/roots/r1/p"
if [ "$_en_out" = p ]; then
    pass "entry-name: a trailing-slash conf line still detects the root"
else
    fail "entry-name: trailing-slash conf line (got '$_en_out')"
fi
# conf line with a dot-form spelling (#1100 a S1): the conf-root
# reader strips the /. spelling like every family reader — a project
# directly under that root takes the plain basename, not the prefix.
printf '%s/.\n' "$WORK/roots/r1" >"$CONF"
_en "$WORK/roots/r1/p"
if [ "$_en_out" = p ]; then
    pass "entry-name: a x/. conf line still detects the root (#1100 a S1)"
else
    fail "entry-name: x/. conf line (got '$_en_out')"
fi
_en_out=$(_core_run 'GP_CONF="$WORK/no-such.conf" _gp_entry_name "$WORK/roots/r1/sub/p"')
if [ "$_en_out" = sub-p ]; then
    pass "entry-name: no conf -> no root, the nested project keeps its prefix"
else
    fail "entry-name: absent conf (got '$_en_out')"
fi
printf '%s\n' "$WORK/roots/r1" >"$CONF"

# worktree repair: the worktree's pointer follows the moved gitdir.
_mkrepo "$WORK/roots/r1/wtbase"
git -C "$WORK/roots/r1/wtbase" worktree add "$WORK/roots/r1/wtside" -q 2>/dev/null ||
    git -C "$WORK/roots/r1/wtbase" worktree add -q "$WORK/roots/r1/wtside"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/wtbase" yes') || _rc=$?
_wtptr=$(cat "$WORK/roots/r1/wtside/.git" 2>/dev/null)
if [ "$_rc" = 0 ] && printf '%s' "$_wtptr" | grep -qF "$WORK/storage/wtbase.git/worktrees/"; then
    pass "migrate: worktree pointer follows the moved gitdir (repair)"
else
    fail "migrate: worktree repair (rc=$_rc ptr=$_wtptr out=$_out)"
fi

# #820 G7: a space-bearing worktree path must arrive as ONE argv word.
# The old unquoted expansion split it into two tokens, the repair
# failed, the generic warn swallowed it — the side worktree kept its
# stale pointer naming the (now moved) classic gitdir.
_mkrepo "$WORK/roots/r1/wtsp"
# an explicit branch name: a space is no valid branch, the PATH is
# what carries the finding's character class.
git -C "$WORK/roots/r1/wtsp" worktree add -b wt-side "$WORK/roots/r1/wt side" -q 2>/dev/null ||
    git -C "$WORK/roots/r1/wtsp" worktree add -q -b wt-side "$WORK/roots/r1/wt side"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/wtsp" yes') || _rc=$?
_wtptr=$(cat "$WORK/roots/r1/wt side/.git" 2>/dev/null)
if [ "$_rc" = 0 ] && printf '%s' "$_wtptr" | grep -qF "$WORK/storage/wtsp.git/worktrees/" &&
    ! printf '%s' "$_out" | grep -qF 'worktree repair failed'; then
    pass "migrate: space-bearing worktree path repairs as one word (#820 G7)"
else
    fail "migrate: space worktree repair (rc=$_rc ptr=$_wtptr out=$_out)"
fi

# rollback: pointer out, gitdir back (constructed post-mv state).
_mkrepo "$WORK/roots/r1/rb"
mv "$WORK/roots/r1/rb/.git" "$WORK/storage/rb.git"
printf 'gitdir: %s\n' "$WORK/storage/rb.git" >"$WORK/roots/r1/rb/.git"
_rc=0
_out=$(_core_run '_gp_rollback "$WORK/roots/r1/rb" "$WORK/storage/rb.git"') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r1/rb/.git" ] &&
    [ -e "$WORK/roots/r1/rb/.git/HEAD" ] &&
    [ "$(stat -c %A "$WORK/roots/r1/rb/.git/refs/heads")" = "drwxrwsr-x" ] &&
    git -C "$WORK/roots/r1/rb" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "rollback: pointer out, gitdir back, perm walk re-granted, git green"
else
    fail "rollback: leg (rc=$_rc heads=$(stat -c %A "$WORK/roots/r1/rb/.git/refs/heads" 2>/dev/null) out=$_out)"
fi

# nail failure degrades loud but the migration STAYS (warn-only).
_mkrepo "$WORK/roots/r1/noimm"
_rc=0
_out=$(GP_CHATTR_FAIL=1 _core_run '_gp_migrate_one "$WORK/roots/r1/noimm" yes') || _rc=$?
if [ "$_rc" = 0 ] && [ -f "$WORK/roots/r1/noimm/.git" ] &&
    printf '%s' "$_out" | grep -qF 'stays UNNAILED'; then
    pass "migrate: chattr failure degrades loud, layout stays"
else
    fail "migrate: nail-degrade arm (rc=$_rc out=$_out)"
fi

# #820 G8: a cross-filesystem mv is a copy+delete — a mid-copy death
# strands a partial at the target while the source survives, and
# nothing else would ever clear it (the collision loop suffixes past
# the occupied name forever; the reheal gate skips a non-dev-owned
# entry). A PATH stub plays the ENOSPC: it stages the partial at the
# target and exits 1 for the .git source, delegating everything else
# to the real mv.
REAL_MV=$(command -v mv)
mkdir -p "$WORK/binmv"
cat >"$WORK/binmv/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        mkdir -p "\$2/objects/pack"
        echo "mv: simulated ENOSPC mid-copy (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv/mv"
_mkrepo "$WORK/roots/r1/g8part"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8part" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ ! -e "$WORK/storage/g8part.git" ] &&
    printf '%s' "$_out" | grep -qF 'removed the partial left by the failed move' &&
    printf '%s' "$_out" | grep -qF 'mv failed:'; then
    pass "migrate: a failed move leaves no stranded partial behind (#820 G8)"
else
    fail "migrate: partial-cleanup leg (rc=$_rc partial=$([ -e "$WORK/storage/g8part.git" ] && echo y || echo n) out=$_out)"
fi

# #833 a B1, the removal-phase leg: a cross-filesystem mv can fail
# AFTER the copy completed (source-removal error) — the target is then
# the best copy even when COMPLETE (probed: mv rc 1, target carries
# HEAD+objects, source half-deleted). The gate decides by the SOURCE:
# this fixture damages it (drops the source HEAD, the observable end
# state of a removal-phase death), so the target must be KEPT and the
# message must name both sides.
mkdir -p "$WORK/binmv3"
cat >"$WORK/binmv3/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        mkdir -p "\$2/objects"
        : >"\$2/HEAD"
        rm -f "\$1/HEAD"
        echo "mv: simulated removal-phase failure (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv3/mv"
_mkrepo "$WORK/roots/r1/g8full"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv3:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8full" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ -e "$WORK/storage/g8full.git/HEAD" ] && [ -d "$WORK/storage/g8full.git/objects" ] &&
    printf '%s' "$_out" | grep -qF 'kept for inspection' &&
    printf '%s' "$_out" | grep -qF 'may be the only complete copy' &&
    ! printf '%s' "$_out" | grep -qF 'removed the partial left by the failed move'; then
    pass "migrate: a removal-phase failure keeps the best copy, names both sides (#833 a B1)"
else
    fail "migrate: complete-target leg (rc=$_rc kept=$([ -e "$WORK/storage/g8full.git/HEAD" ] && echo y || echo n) out=$_out)"
fi

# #833 b E1, the copy-phase twin: the TARGET's shape proves nothing —
# a copy that died after HEAD+objects landed leaves a PARTIAL with a
# complete-looking shape while the SOURCE stays intact (probed). The
# source-intact branch must CLEAR it (the source is authoritative);
# keeping it would strand the name forever. The stub stages the
# complete-looking partial (HEAD+objects, no config) and exits 1.
mkdir -p "$WORK/binmv5"
cat >"$WORK/binmv5/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        mkdir -p "\$2/objects"
        : >"\$2/HEAD"
        echo "mv: simulated copy-phase failure after HEAD (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv5/mv"
_mkrepo "$WORK/roots/r1/g8cp"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv5:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8cp" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ ! -e "$WORK/storage/g8cp.git" ] &&
    printf '%s' "$_out" | grep -qF 'intact and authoritative' &&
    ! printf '%s' "$_out" | grep -qF 'kept for inspection'; then
    pass "migrate: a complete-looking partial with an intact source is cleared (#833 b E1)"
else
    fail "migrate: copy-phase-partial leg (rc=$_rc partial=$([ -e "$WORK/storage/g8cp.git" ] && echo y || echo n) out=$_out)"
fi

# #833 a C2: a window-planted FILE at the target name makes the mv fail
# (dir onto file) and is sabotage EVIDENCE — kept like the A7 arm keeps
# its collision shape, never silently deleted.
mkdir -p "$WORK/binmv4"
cat >"$WORK/binmv4/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        printf 'plant\n' >"\$2"
        echo "mv: simulated dir-onto-file refusal (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv4/mv"
_mkrepo "$WORK/roots/r1/g8plant"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv4:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8plant" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ -f "$WORK/storage/g8plant.git" ] &&
    [ "$(cat "$WORK/storage/g8plant.git" 2>/dev/null)" = "plant" ] &&
    printf '%s' "$_out" | grep -qF 'kept as evidence'; then
    pass "migrate: a window-planted file at the target is kept as evidence (#833 a C2)"
else
    fail "migrate: file-plant leg (rc=$_rc kept=$([ -f "$WORK/storage/g8plant.git" ] && echo y || echo n) out=$_out)"
fi

# #833 b E4: a defeated cleanup rm must not print the success line —
# the operator is told the truth (could not remove, name still
# occupied). The rm stub refuses exactly the cleanup operand; the mv
# stub plays the copy-phase partial as before.
REAL_RM=$(command -v rm)
mkdir -p "$WORK/binmv6"
cat >"$WORK/binmv6/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        mkdir -p "\$2/objects"
        echo "mv: simulated copy-phase failure (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
cat >"$WORK/binmv6/rm" <<EOF
#!/bin/sh
case "\$2" in
    */g8rm.git)
        echo "rm: simulated defeated removal (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_RM "\$@"
EOF
chmod 755 "$WORK/binmv6/mv" "$WORK/binmv6/rm"
_mkrepo "$WORK/roots/r1/g8rm"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv6:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8rm" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ -d "$WORK/storage/g8rm.git" ] &&
    printf '%s' "$_out" | grep -qF 'could not remove the partial' &&
    ! printf '%s' "$_out" | grep -qF 'removed the partial left by the failed move'; then
    pass "migrate: a defeated cleanup rm fails loud, no false success (#833 b E4)"
else
    fail "migrate: rm-defeated leg (rc=$_rc partial=$([ -e "$WORK/storage/g8rm.git" ] && echo y || echo n) out=$_out)"
fi

# #833 d J1r: source-intact × dest-free (the stub exits 1 landing
# nothing) must route into the free-name guidance — the twins carry
# the same arm; before J1r only the trailing "mv failed:" printed.
mkdir -p "$WORK/binmv8"
cat >"$WORK/binmv8/mv" <<EOF
#!/bin/sh
case "\$1" in
    */.git)
        echo "mv: simulated no-landing failure (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv8/mv"
_mkrepo "$WORK/roots/r1/g8free"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv8:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_migrate_one "$WORK/roots/r1/g8free" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ ! -e "$WORK/storage/g8free.git" ] &&
    printf '%s' "$_out" | grep -qF 'nothing usable landed at ' &&
    printf '%s' "$_out" | grep -qF 'if a symlink occupies the name'; then
    pass "migrate: the free-name failure names the intact source and the link clause (#833 d J1r)"
else
    fail "migrate: free-name leg (rc=$_rc landed=$([ -e "$WORK/storage/g8free.git" ] && echo y || echo n) out=$_out)"
fi
rm -rf "${WORK:?}/roots/r1/g8free"

# #820 G8 siblings: the two mv-backs (rollback, revert) share the
# class — a stranded partial at the destination name breaks their own
# manual recovery hints (the name they tell the operator to mv INTO is
# occupied). The stub keys on the DESTINATION this time; the real mv
# takes everything else. $REAL_MV is still bound from the migrate arm.
mkdir -p "$WORK/binmv2"
cat >"$WORK/binmv2/mv" <<EOF
#!/bin/sh
case "\$2" in
    */.git)
        mkdir -p "\$2/objects"
        echo "mv: simulated ENOSPC mid-copy (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv2/mv"
_mkrepo "$WORK/roots/r1/g8rb"
mv "$WORK/roots/r1/g8rb/.git" "$WORK/storage/g8rb.git"
printf 'gitdir: %s\n' "$WORK/storage/g8rb.git" >"$WORK/roots/r1/g8rb/.git"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv2:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_rollback "$WORK/roots/r1/g8rb" "$WORK/storage/g8rb.git"') || _rc=$?
if [ "$_rc" = 1 ] && [ ! -e "$WORK/roots/r1/g8rb/.git" ] &&
    [ -d "$WORK/storage/g8rb.git" ] &&
    printf '%s' "$_out" | grep -qF 'ROLLBACK INCOMPLETE'; then
    pass "rollback: a failed move-back leaves no stranded partial, the hint stays true (#820 G8)"
else
    fail "rollback: partial-cleanup leg (rc=$_rc partial=$([ -e "$WORK/roots/r1/g8rb/.git" ] && echo y || echo n) out=$_out)"
fi

_mkrepo "$WORK/roots/r1/g8rv"
_core_run '_gp_migrate_one "$WORK/roots/r1/g8rv" yes' >/dev/null
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv2:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_revert_one "$WORK/roots/r1/g8rv"') || _rc=$?
if [ "$_rc" = 1 ] && [ ! -e "$WORK/roots/r1/g8rv/.git" ] &&
    [ -d "$WORK/storage/g8rv.git" ] &&
    printf '%s' "$_out" | grep -qF "removed the failed move-back's partial" &&
    printf '%s' "$_out" | grep -qF 'revert incomplete'; then
    pass "revert: a failed move-back leaves no stranded partial, names the stranded gitdir (#820 G8, #833 c H1)"
else
    fail "revert: partial-cleanup leg (rc=$_rc partial=$([ -e "$WORK/roots/r1/g8rv/.git" ] && echo y || echo n) out=$_out)"
fi

# #820 G8, the fourth family member: _gp_unnest's move-back. Same
# destination-keyed stub (binmv2) — the nested gitdir survives in the
# storage (mv failure keeps the source), the project's .git name stays
# FREE, the caller's manual-recovery line stays executable.
mkdir -p "$WORK/f8t/.git/objects" "$WORK/f8p"
: >"$WORK/f8t/.git/HEAD"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv2:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_unnest "$WORK/f8t" "$WORK/f8p"') || _rc=$?
if [ "$_rc" = 1 ] && [ ! -e "$WORK/f8p/.git" ] && [ -e "$WORK/f8t/.git/HEAD" ]; then
    pass "unnest: a failed move-back leaves no stranded partial, the source survives (#820 G8)"
else
    fail "unnest: partial-cleanup leg (rc=$_rc partial=$([ -e "$WORK/f8p/.git" ] && echo y || echo n) out=$_out)"
fi

# #833 b F2: the KEPT route at the three sibling arms — a damaged
# source (the removal-phase end state) must keep whatever is at the
# destination, even a complete-shaped copy (the old rm-any shape reds
# every leg here). The stub stages a complete-shaped destination and
# exits 1; the fixtures damage the SOURCE (drop its HEAD) to reach the
# kept arm. binmv7 keys on the destination like binmv2.
mkdir -p "$WORK/binmv7"
cat >"$WORK/binmv7/mv" <<EOF
#!/bin/sh
case "\$2" in
    */.git)
        mkdir -p "\$2/objects"
        : >"\$2/HEAD"
        echo "mv: simulated removal-phase failure (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_MV "\$@"
EOF
chmod 755 "$WORK/binmv7/mv"
_mkrepo "$WORK/roots/r1/g8rbk"
mv "$WORK/roots/r1/g8rbk/.git" "$WORK/storage/g8rbk.git"
printf 'gitdir: %s\n' "$WORK/storage/g8rbk.git" >"$WORK/roots/r1/g8rbk/.git"
rm -f "${WORK:?}/storage/g8rbk.git/HEAD"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv7:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_rollback "$WORK/roots/r1/g8rbk" "$WORK/storage/g8rbk.git"') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ -e "$WORK/roots/r1/g8rbk/.git/HEAD" ] &&
    printf '%s' "$_out" | grep -qF 'kept for inspection' &&
    printf '%s' "$_out" | grep -qF 'may be the only complete copy'; then
    pass "rollback: a damaged source keeps the destination copy, names both sides (#833 b F2)"
else
    fail "rollback: kept-route leg (rc=$_rc kept=$([ -e "$WORK/roots/r1/g8rbk/.git/HEAD" ] && echo y || echo n) out=$_out)"
fi

_mkrepo "$WORK/roots/r1/g8rvk"
_core_run '_gp_migrate_one "$WORK/roots/r1/g8rvk" yes' >/dev/null
rm -f "${WORK:?}/storage/g8rvk.git/HEAD"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv7:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_revert_one "$WORK/roots/r1/g8rvk"') || _rc=$?
if [ "$_rc" = 1 ] &&
    [ -e "$WORK/roots/r1/g8rvk/.git/HEAD" ] &&
    printf '%s' "$_out" | grep -qF 'kept in place' &&
    printf '%s' "$_out" | grep -qF 'may be half-removed'; then
    pass "revert: a damaged source keeps the moved-back copy (#833 b F2)"
else
    fail "revert: kept-route leg (rc=$_rc kept=$([ -e "$WORK/roots/r1/g8rvk/.git/HEAD" ] && echo y || echo n) out=$_out)"
fi

mkdir -p "$WORK/f8t2/.git/objects" "$WORK/f8p2"
rm -f "${WORK:?}/f8t2/.git/HEAD"
_rc=0
_out=$(_core_run 'PATH="$WORK/binmv7:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_unnest "$WORK/f8t2" "$WORK/f8p2"') || _rc=$?
if [ "$_rc" = 1 ] && [ -e "$WORK/f8p2/.git/HEAD" ] &&
    printf '%s' "$_out" | grep -qF 'kept for inspection'; then
    pass "unnest: a damaged source keeps the destination copy, the message names the project side (#833 b F2, E3)"
else
    fail "unnest: kept-route leg (rc=$_rc kept=$([ -e "$WORK/f8p2/.git/HEAD" ] && echo y || echo n) out=$_out)"
fi
# the failed rollbacks leave true orphans under $WORK/storage — inert
# to every later pin (they enumerate dedicated storages), but not left
# to rot: drop the fixture state.
rm -rf "${WORK:?}/storage/g8rb.git" "${WORK:?}/storage/g8rv.git"
rm -rf "${WORK:?}/roots/r1/g8rb" "${WORK:?}/roots/r1/g8rv"
rm -rf "${WORK:?}/storage/g8full.git" "${WORK:?}/storage/g8plant.git"
rm -rf "${WORK:?}/roots/r1/g8full" "${WORK:?}/roots/r1/g8plant"
rm -rf "${WORK:?}/storage/g8cp.git" "${WORK:?}/storage/g8rm.git"
rm -rf "${WORK:?}/roots/r1/g8cp" "${WORK:?}/roots/r1/g8rm"
rm -rf "${WORK:?}/storage/g8rbk.git" "${WORK:?}/storage/g8rvk.git"
rm -rf "${WORK:?}/roots/r1/g8rbk" "${WORK:?}/roots/r1/g8rvk"
rm -rf "${WORK:?}/f8t" "${WORK:?}/f8p"
rm -rf "${WORK:?}/f8t2" "${WORK:?}/f8p2"

# #833 a B2/C1: the three new shipped cleanup rm sites carry the :?
# empty-variable guard (the house standard for NEW shipped rm
# var+suffix sites; the pure-variable migrate operand is exempt).
check_live "G8: the rollback cleanup rm carries the :? guard (#833 a B2)" \
    "$CORE" -qF 'rm -rf "${_gpb_p:?}/.git"'
check_live "G8: the unnest cleanup rm carries the :? guard (#833 a B2)" \
    "$CORE" -qF 'rm -rf "${_gpun_p:?}/.git"'
check_live "G8: the revert cleanup rm carries the :? guard (#833 a B2)" \
    "$CORE" -qF 'rm -rf "${_gpr_p:?}/.git"'

# #833 c H3/H4/H5: the recovery hints carry the chattr step, the
# symlink clause and the both-sides-lost arm — presence pins over the
# live shipped lines (count pins: every hint line of the class must
# carry the step, not just one).
if [ "$(live_src "$CORE" | grep -cF 'sudo chattr -i inside it if rm resists')" -ne 4 ]; then
    fail "G8: the four could-not arms carry the chattr -i step (#833 c H4, #833 d J2)"
else
    pass "G8: the four could-not arms carry the chattr -i step (#833 c H4, #833 d J2)"
fi
if [ "$(live_src "$CORE" | grep -cF 'sudo chattr -i on it if rm resists')" -ne 2 ]; then
    fail "G8: both plant hints carry the on-the-inode chattr form (#833 d J4)"
else
    pass "G8: both plant hints carry the on-the-inode chattr form (#833 d J4)"
fi
if [ "$(live_src "$CORE" | grep -cF 'if a symlink occupies the name, remove the link first')" -ne 3 ]; then
    fail "G8: all three free-name arms carry the symlink clause (#833 c H3, #833 d J1r)"
else
    pass "G8: all three free-name arms carry the symlink clause (#833 c H3, #833 d J1r)"
fi
if [ "$(live_src "$CORE" | grep -cF 'first, if a pointer re-appeared')" -ne 2 ]; then
    fail "G8: both success arms name the chattr-if-replanted clause (#833 d J3)"
else
    pass "G8: both success arms name the chattr-if-replanted clause (#833 d J3)"
fi
check_live "G8: migrate names the both-sides-lost state (#833 c H5)" \
    "$CORE" -qF 'no copy landed at $_gpm_tgt_show and the source'
check_live "G8: revert names the stranded gitdir recovery (#833 c H1)" \
    "$CORE" -qF 'revert incomplete: the gitdir is stranded in the storage'
check_live "G8: migrate's free-name arm names the intact source (#833 d J1r)" \
    "$CORE" -qF 'nothing usable landed at $_gpm_tgt_show and the source'

# --- 6b. the #779 reheal sweep (update-time re-application) ------------------------
# Every gate of _gp_reheal_storage plus its wiring into
# _git_protection_on. Mode classes are the discriminator (the B11
# note: ownership legs are vacuous when dev==agent==runner). The
# sweep's own scratch storages (rhs*) never touch $WORK/storage, so
# the 8b orphan fixtures cannot see these legs.

# The adoption-era shape: a hand-moved gitdir in a dedicated storage,
# drifted (group-writable config, 777 hooks, no sticky, FETCH_HEAD).
mkdir -p "$WORK/rhs"
_mkrepo "$WORK/roots/r1/rhproj"
mv "$WORK/roots/r1/rhproj/.git" "$WORK/rhs/rhproj.git"
chmod 666 "$WORK/rhs/rhproj.git/config"
chmod 777 "$WORK/rhs/rhproj.git/hooks"
chmod -t "$WORK/rhs/rhproj.git"
touch "$WORK/rhs/rhproj.git/FETCH_HEAD"

_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"') || _rc=$?
_mode_cfg=$(stat -c %a "$WORK/rhs/rhproj.git/config")
_mode_hooks=$(stat -c %a "$WORK/rhs/rhproj.git/hooks")
_hooks_ok=0
case "$_mode_hooks" in
    755 | 2755) _hooks_ok=1 ;;
esac
if [ "$_rc" = 0 ] && [ "$_mode_cfg" = 644 ] && [ "$_hooks_ok" = 1 ] &&
    [ -k "$WORK/rhs/rhproj.git" ] && [ -g "$WORK/rhs/rhproj.git" ] &&
    [ ! -e "$WORK/rhs/rhproj.git/FETCH_HEAD" ] &&
    printf '%s' "$_out" | grep -qF 'storage reheal: existing storage entries' &&
    printf '%s' "$_out" | grep -qF 'operand set): 1'; then
    pass "reheal: a drifted storage entry walks back through the contract (#779)"
else
    fail "reheal: drift arm (rc=$_rc cfg=$_mode_cfg hooks=$_mode_hooks out=$_out)"
fi

# Idempotent: a second sweep keeps the contract and stays green.
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"') || _rc=$?
if [ "$_rc" = 0 ] && [ "$(stat -c %a "$WORK/rhs/rhproj.git/config")" = 644 ] &&
    [ -k "$WORK/rhs/rhproj.git" ] && [ -g "$WORK/rhs/rhproj.git" ]; then
    pass "reheal: the sweep is idempotent (#779)"
else
    fail "reheal: idempotence arm (rc=$_rc out=$_out)"
fi

# --- 6b-bn. the #840 re-arm at reheal (strip -> update -> armed) -------------------
# A stripped gitdir (the documents.git incident shape: setfacl -R -b)
# walks back through the heal and is re-armed; hooks stays un-armed
# after the SECOND heal too — the arming walk runs before the pins,
# so the pins' setfacl -b keeps stripping what the walk just armed
# there. That double shape is the ordering pin: arm-after-pins would
# leave hooks armed.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    setfacl -R -b "$WORK/rhs/rhproj.git"
    _rc=0
    _out=$(_core_run '_gp_reheal_storage "$WORK/rhs"') || _rc=$?
    _bn2=0
    if getfacl -d --omit-header -p "$WORK/rhs/rhproj.git" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/rhs/rhproj.git/refs" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/rhs/rhproj.git/objects" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/rhs/rhproj.git/hooks" 2>/dev/null)" ]; then
        _bn2=1
    fi
    if [ "$_rc" = 0 ] && [ "$_bn2" = 1 ]; then
        pass "reheal: a stripped gitdir is re-armed, hooks stays un-armed (strip -> update -> armed) (#840)"
    else
        fail "reheal: birth-net reapply leg (rc=$_rc root=$(getfacl -d --omit-header -p "$WORK/rhs/rhproj.git" 2>/dev/null | tr '\n' ' ') hooks=$(getfacl -d --omit-header -p "$WORK/rhs/rhproj.git/hooks" 2>/dev/null | tr '\n' ' ')) (#840)"
    fi
else
    echo "skip: acl tools unavailable — the #840 re-arm arm did not run"
fi

# The arming walk re-resolves each dir at act time (#851 a A1 class
# closure, a A2): a stale enumerated string whose intermediate
# component is swapped cannot arm a dir outside the storage gitdir.
# A PATH stub delivers the pre-swap enumeration to the worker while
# the heal's other walks pass through to the real find.
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    mkdir -p "$WORK/a2bin" "$WORK/a2-out/leaf" \
        "$WORK/rhs/rhproj.git/refs/heads/deep/leaf"
    chmod 750 "$WORK/a2-out/leaf"
    {
        printf '%s\n' "$WORK/rhs/rhproj.git"
        printf '%s\n' "$WORK/rhs/rhproj.git/refs"
        printf '%s\n' "$WORK/rhs/rhproj.git/refs/heads"
        printf '%s\n' "$WORK/rhs/rhproj.git/refs/heads/deep"
        printf '%s\n' "$WORK/rhs/rhproj.git/refs/heads/deep/leaf"
    } >"$WORK/a2-list"
    cat >"$WORK/a2bin/find" <<STUB_EOF
#!/bin/sh
# test stub: delivers STUB_BN_LIST to the birth-net arming worker
# (the -exec sh worker is the walk's only shape) instead of walking;
# every other invocation passes through to the real find (the path is
# baked at write time, the house stub idiom). STUB_BN_LIST holds one
# dir per line, enumerated pre-swap.
if [ "\${STUB_BN_LIST:-}" = "" ]; then
    exec $(command -v find) "\$@"
fi
_skip=1
_hit=0
for a do
    [ "\$_skip" = 0 ] && [ "\$a" = "sh" ] && _hit=1
    [ "\$a" = "-exec" ] && _skip=0
done
[ "\$_hit" = 1 ] || exec $(command -v find) "\$@"
script=\$7
name=\$8
base=\$9
group=\${10}
shift 10
while [ "\${1:-}" = "{}" ] || [ "\${1:-}" = "+" ]; do
    shift
done
while IFS= read -r p; do
    [ -n "\$p" ] || continue
    set -- "\$@" "\$p"
done < "\$STUB_BN_LIST"
exec sh -c "\$script" "\$name" "\$base" "\$group" "\$@"
STUB_EOF
    chmod +x "$WORK/a2bin/find"
    mv "$WORK/rhs/rhproj.git/refs/heads/deep" "$WORK/rhs/rhproj.git/refs/heads/deep-real"
    ln -s "$WORK/a2-out" "$WORK/rhs/rhproj.git/refs/heads/deep"
    setfacl -R -b "$WORK/rhs/rhproj.git"
    _rc=0
    _out=$(_core_run 'STUB_BN_LIST="$WORK/a2-list" PATH="$WORK/a2bin:$PATH" _gp_reheal_storage "$WORK/rhs"') || _rc=$?
    if [ "$_rc" = 0 ] &&
        getfacl -d --omit-header -p "$WORK/rhs/rhproj.git" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/rhs/rhproj.git/refs/heads" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/a2-out/leaf" 2>/dev/null)" ] &&
        [ "$(stat -c %A "$WORK/a2-out/leaf")" = "drwxr-x---" ]; then
        pass "reheal: a stale arming string skips at act time — no default ACL lands outside the gitdir (#840)"
    else
        fail "reheal: stale-arming leg (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'birth-net' | head -1) leaf=$(getfacl -d --omit-header -p "$WORK/a2-out/leaf" 2>/dev/null | tr '\n' ' ')) (#840)"
    fi
    rm "${WORK:?}/rhs/rhproj.git/refs/heads/deep"
    mv "$WORK/rhs/rhproj.git/refs/heads/deep-real" "$WORK/rhs/rhproj.git/refs/heads/deep"
else
    echo "skip: acl tools unavailable — the #840 stale-arming arm did not run"
fi

# --- 6b-mod. the #906 modules arms (the storage-side #655 a C3 contract) ----------
# A storage entry WITH a module gitdir (the adopted-submodule shape):
# the sweep pins the container and the child gitdir developer-owned
# with NO group write, module config/hooks like the top-level pair,
# the child's birth net stays armed (the status birth-net row's
# designed norm for resolver-fed gitdirs) while module hooks stays
# un-armed (the #840 ordering shape). Mode classes are the
# discriminator (the B11 note: ownership legs are vacuous when
# dev==agent==runner); a numeric chmod keeps a dir's setgid
# (measured), so sticky renders 1755 or 3755, hooks 755 or 2755.
mkdir -p "$WORK/rhsmod"
_mkrepo "$WORK/roots/r1/modproj"
mv "$WORK/roots/r1/modproj/.git" "$WORK/rhsmod/modproj.git"
# the deep module gitdir (git mirrors the submodule's worktree path:
# modules/vendor/pkg — six levels on real hosts) and a flat twin
# (modules/flatmod), both drifted to the pre-#906 steady state.
mkdir -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks" \
    "$WORK/rhsmod/modproj.git/modules/vendor/pkg/objects" \
    "$WORK/rhsmod/modproj.git/modules/flatmod/hooks" \
    "$WORK/rhsmod/modproj.git/modules/flatmod/objects"
printf 'ref: refs/heads/main\n' >"$WORK/rhsmod/modproj.git/modules/vendor/pkg/HEAD"
printf '[core]\n' >"$WORK/rhsmod/modproj.git/modules/vendor/pkg/config"
touch "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks/pre-commit"
printf 'ref: refs/heads/main\n' >"$WORK/rhsmod/modproj.git/modules/flatmod/HEAD"
printf '[core]\n' >"$WORK/rhsmod/modproj.git/modules/flatmod/config"
touch "$WORK/rhsmod/modproj.git/modules/flatmod/hooks/pre-commit"
chmod 2775 "$WORK/rhsmod/modproj.git/modules" \
    "$WORK/rhsmod/modproj.git/modules/vendor" \
    "$WORK/rhsmod/modproj.git/modules/vendor/pkg" \
    "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks" \
    "$WORK/rhsmod/modproj.git/modules/flatmod" \
    "$WORK/rhsmod/modproj.git/modules/flatmod/hooks"
chmod 664 "$WORK/rhsmod/modproj.git/modules/vendor/pkg/config" \
    "$WORK/rhsmod/modproj.git/modules/flatmod/config"

_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
_cont906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules")
_vnd906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/vendor")
_chgd906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/vendor/pkg")
_cfg906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/vendor/pkg/config")
_hks906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks")
_flt906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/flatmod")
_fcfg906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/flatmod/config")
_fhks906=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/flatmod/hooks")
_mod906=1
case "$_cont906" in
    1755 | 3755) ;;
    *) _mod906=0 ;;
esac
case "$_vnd906" in
    1755 | 3755) ;;
    *) _mod906=0 ;;
esac
case "$_chgd906" in
    1755 | 3755) ;;
    *) _mod906=0 ;;
esac
case "$_flt906" in
    1755 | 3755) ;;
    *) _mod906=0 ;;
esac
_hks906ok=1
case "$_hks906" in
    755 | 2755) ;;
    *) _hks906ok=0 ;;
esac
case "$_fhks906" in
    755 | 2755) ;;
    *) _hks906ok=0 ;;
esac
if [ "$_rc" = 0 ] && [ "$_mod906" = 1 ] && [ "$_cfg906" = 644 ] && [ "$_fcfg906" = 644 ] &&
    [ "$_hks906ok" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage reheal: existing storage entries' &&
    printf '%s' "$_out" | grep -qF 'operand set): 1'; then
    pass "reheal: container, deep intermediates and module gitdirs walk back through the contract (#906)"
else
    fail "reheal: modules arm (rc=$_rc cont=$_cont906 vnd=$_vnd906 gd=$_chgd906 cfg=$_cfg906 hks=$_hks906 flt=$_flt906 fcfg=$_fcfg906 fhks=$_fhks906 out=$_out)"
fi

# The gitdirs' birth nets stay armed; module hooks stays un-armed;
# module config carries no extended ACLs (the strip arms).
if command -v setfacl >/dev/null 2>&1 && command -v getfacl >/dev/null 2>&1; then
    _bn906=0
    if getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/flatmod" 2>/dev/null |
        grep -q "group:$(id -gn):rwx" &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks" 2>/dev/null)" ] &&
        [ -z "$(getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/flatmod/hooks" 2>/dev/null)" ] &&
        ! getfacl --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg/config" 2>/dev/null |
        grep -qE '^(user|group):[^:]|^mask::|^default:' &&
        ! getfacl --omit-header -p "$WORK/rhsmod/modproj.git/modules/flatmod/config" 2>/dev/null |
        grep -qE '^(user|group):[^:]|^mask::|^default:'; then
        _bn906=1
    fi
    if [ "$_bn906" = 1 ]; then
        pass "reheal: the module gitdirs' birth nets stay armed, hooks and config stripped (#906)"
    else
        fail "reheal: modules birth-net leg (gd=$(getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg" 2>/dev/null | tr '\n' ' ') flt=$(getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/flatmod" 2>/dev/null | tr '\n' ' ') hooks=$(getfacl -d --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg/hooks" 2>/dev/null | tr '\n' ' ') cfg=$(getfacl --omit-header -p "$WORK/rhsmod/modproj.git/modules/vendor/pkg/config" 2>/dev/null | tr '\n' ' ')) (#906)"
    fi
else
    echo "skip: acl tools unavailable — the #906 modules birth-net arm did not run"
fi

# Idempotent: a second sweep keeps the contract and stays green.
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
_gwa906=$(stat -c %A "$WORK/rhsmod/modproj.git/modules/vendor/pkg")
_gwa906ok=0
case "$_gwa906" in
    ?????w*) ;;
    *) _gwa906ok=1 ;;
esac
if [ "$_rc" = 0 ] && [ "$_gwa906ok" = 1 ] &&
    [ "$(stat -c %a "$WORK/rhsmod/modproj.git/modules/vendor/pkg/config")" = 644 ] &&
    [ -k "$WORK/rhsmod/modproj.git/modules/vendor/pkg" ]; then
    pass "reheal: the modules pin is idempotent (#906)"
else
    fail "reheal: modules idempotence arm (rc=$_rc gwa=$_gwa906 out=$_out)"
fi

# #907 a Q1 + b M1: worktree registration ground is skipped by SHAPE,
# not by name. (a) A modules dir under a REGISTRATION collection
# (git places linked-worktree submodule gitdirs at
# <gitdir>/worktrees/<id>/modules/<sub> — probed) stays free: the
# #779 design keeps agent submodule writes in storage worktrees
# working. (b) A module gitdir whose PATH component is `worktrees`
# (git submodule add <url> worktrees/foo mirrors to
# modules/worktrees/<name> — probed) is gitdir-shaped itself, NOT a
# collection: it pins like any other module — a name-based prune
# would leave it unpinned with permanent drift rows. The fixtures
# cover both: the wt906 collection (main-gitdir registration) and
# a module-level registration under modules/vendor/pkg stay
# untouched; the modules/worktrees/collide/foomod gitdir pins tight.
mkdir -p "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/hooks" \
    "$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/hooks" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/objects"
printf 'ref: refs/heads/main\n' >"$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/HEAD"
printf '[core]\n' >"$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/config"
printf 'ref: refs/heads/main\n' >"$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/HEAD"
printf '[core]\n' >"$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/config"
touch "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/hooks/pre-commit"
printf 'ref: refs/heads/main\n' >"$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1/HEAD"
# #907 c M3/S5: a symlinked entry ON free ground stays SILENT — the
# pre-b-wave scan warned on any symlinked modules dir; the shape
# skip (and the anchored top prune) deliberately drop the tamper
# signal on ground the heal never touches. The assert: no output row
# names reg1 (a warn would). The link points at $WORK (existing at
# fixture time — the skip is string-ancestry only, but a dangling
# link would silently flip under any future target-resolving
# refactor, #907 d Q4).
ln -s "$WORK" "$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1/linked"
chmod 2775 "$WORK/rhsmod/modproj.git/worktrees/wt906/modules" \
    "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906" \
    "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/hooks" \
    "$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/hooks"
chmod 664 "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/config" \
    "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/config"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
_wt906cfg=$(stat -c %a "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906/config")
_wt906ok=0
case "$(stat -c %A "$WORK/rhsmod/modproj.git/worktrees/wt906/modules/sub906")" in
    drwxrwsr-x) _wt906ok=1 ;;
esac
_reg1ok=0
case "$(stat -c %A "$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1")" in
    drwxrwsr-x) _reg1ok=1 ;;
esac
_m1bok=1
case "$(stat -c %a "$WORK/rhsmod/modproj.git/modules/worktrees/collide")" in
    1755 | 3755) ;;
    *) _m1bok=0 ;;
esac
case "$(stat -c %a "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod")" in
    1755 | 3755) ;;
    *) _m1bok=0 ;;
esac
if [ "$_rc" = 0 ] && [ "$_wt906ok" = 1 ] && [ "$_wt906cfg" = 664 ] && [ "$_reg1ok" = 1 ] &&
    [ "$_m1bok" = 1 ] &&
    [ "$(stat -c %a "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod/config")" = 644 ] &&
    ! printf '%s' "$_out" | grep -qF 'wt906' &&
    ! printf '%s' "$_out" | grep -qF 'reg1'; then
    pass "modules heal: registration ground stays free by shape; a worktrees-named module pins; free-ground symlinks stay silent (#907 a Q1, b M1, c M3/S5)"
else
    fail "modules heal: free-ground leg (rc=$_rc cfg=$_wt906cfg reg1=$(stat -c %A "$WORK/rhsmod/modproj.git/modules/vendor/pkg/worktrees/reg1") m1b=$(stat -c %a "$WORK/rhsmod/modproj.git/modules/worktrees/collide/foomod") out=$_out)"
fi

# A symlinked modules DIR is warned, never followed: the target keeps
# its drift and gains no sticky bit (the L5 class, #655 b C3 twin).
# The project dir name is unique on purpose — an earlier arm already
# owns roots/r1/symproj with a symlinked .git (the #793 refusal
# fixture), and reusing the name would move THAT link into the
# storage instead of a real gitdir.
_mkrepo "$WORK/roots/r1/symtarget"
mv "$WORK/roots/r1/symtarget/.git" "$WORK/symtarget-git"
chmod 666 "$WORK/symtarget-git/config"
_mkrepo "$WORK/roots/r1/modsymA"
mv "$WORK/roots/r1/modsymA/.git" "$WORK/rhsmod/modsymA.git"
ln -s "$WORK/symtarget-git" "$WORK/rhsmod/modsymA.git/modules"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'symlinked modules dir not followed' &&
    [ "$(stat -c %a "$WORK/symtarget-git/config")" = 666 ] &&
    [ ! -k "$WORK/symtarget-git" ]; then
    pass "reheal: a symlinked modules dir is warned, never followed (#906)"
else
    fail "reheal: symlinked-modules arm (rc=$_rc out=$_out)"
fi

# A symlinked module ENTRY inside a real container is warned, never
# followed — same discipline, the child side.
_mkrepo "$WORK/roots/r1/modsymB"
mv "$WORK/roots/r1/modsymB/.git" "$WORK/rhsmod/modsymB.git"
mkdir -p "$WORK/rhsmod/modsymB.git/modules"
ln -s "$WORK/symtarget-git" "$WORK/rhsmod/modsymB.git/modules/linked-child"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'symlinked module entry not followed' &&
    [ "$(stat -c %a "$WORK/symtarget-git/config")" = 666 ] &&
    [ ! -k "$WORK/symtarget-git" ]; then
    pass "reheal: a symlinked module entry is warned, never followed (#906)"
else
    fail "reheal: symlinked-module arm (rc=$_rc out=$_out)"
fi

# The mktemp guard (L1): a TMPDIR that cannot host the scan files
# fails the modules scan loud — the named cause + rc 1 — never a
# silent skip. A NONEXISTENT dir keeps the arm root-hermetic: root
# bypasses mode bits and would create inside a 555 dir anyway (the
# #859 class; sibling shape at the #859 arm's SKIP).
_rc=0
_out=$(_core_run 'TMPDIR="$WORK/906-no-such-tmp" _gp_heal_modules "$WORK/rhsmod/modproj.git"') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed'; then
    pass "modules heal: a failing mktemp fails loud (L1, #906)"
else
    fail "modules heal: mktemp arm (rc=$_rc out=$_out)"
fi

# ACL-strip failure class (#907 a S1): setfacl failing ONLY on
# modules operands is PERM class — warn-and-continue per the
# #754 a C1 contract, never a fatal heal: the strip rows warn, the
# entry still heals green, nothing rolls back. (The birth-net walk's
# arming failures warn the same way.)
if command -v setfacl >/dev/null 2>&1; then
    mkdir -p "$WORK/sfacl-bin"
    cat >"$WORK/sfacl-bin/setfacl" <<STUB_EOF
#!/bin/sh
# test stub: setfacl refuses modules operands (perm-failure
# injection); every other call passes to the real binary (the path
# is baked at write time, the house stub idiom).
for a in "\$@"; do
    case "\$a" in
    *modules*)
        echo "stub: refusing modules operand" >&2
        exit 1
        ;;
    esac
done
exec $(command -v setfacl) "\$@"
STUB_EOF
    chmod 755 "$WORK/sfacl-bin/setfacl"
    _rc=0
    _out=$(_core_run 'PATH="$WORK/sfacl-bin:$PATH" _gp_reheal_storage "$WORK/rhsmod"') || _rc=$?
    if printf '%s' "$_out" | grep -qF 'ACL strip incomplete' &&
        ! printf '%s' "$_out" | grep -qF 'storage reheal failed' &&
        printf '%s' "$_out" | grep -qF 'storage reheal: existing storage entries' &&
        [ -k "$WORK/rhsmod/modproj.git/modules/vendor/pkg" ]; then
        pass "modules heal: a failing ACL strip warns and continues — perm class, no rollback (#907 a S1)"
    else
        fail "modules heal: ACL-strip arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'ACL|reheal' | head -2))"
    fi
else
    echo "skip: setfacl unavailable — the #907 a S1 ACL-strip arm did not run"
fi

# Pin-failure propagation (#907 a S1, the fatal arm): chown failing
# ONLY on modules operands is the ownership/mode class — count, fail
# the heal rc 1, the sweep warns its failed-entry row. chown is the
# injection point because the recursive walks chown nothing per
# operand and the top-level pins' chowns sit on non-modules operands.
# The stub reads the OPERAND from the last argument (chown owner path
# — the storage heal's own chown -R form puts the path last too).
mkdir -p "$WORK/chn-bin"
cat >"$WORK/chn-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown refuses modules operands (ownership-failure
# injection); every other call passes to the real binary (the path
# is baked at write time, the house stub idiom).
_last=""
for _last in "\$@"; do :; done
case "\$_last" in
*modules*)
    echo "stub: refusing modules operand" >&2
    exit 1
    ;;
esac
exec $(command -v chown) "\$@"
STUB_EOF
chmod 755 "$WORK/chn-bin/chown"
_rc=0
_out=$(_core_run 'PATH="$WORK/chn-bin:$PATH" _gp_reheal_storage "$WORK/rhsmod"' stdout) || _rc=$?
if printf '%s' "$_out" | grep -qF 'modules pin incomplete' &&
    printf '%s' "$_out" | grep -qF 'modules heal failed on' &&
    printf '%s' "$_out" | grep -qF 'storage reheal failed'; then
    pass "modules heal: a failing chown counts, names the heal, fails the entry loud (#907 a S1, #1141 W3)"
else
    fail "modules heal: chown-failure arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'modules|reheal' | head -3))"
fi

# --- #908 WO1: the top-level config/hooks pins are rc-loud --------------------
# chown or chmod failing ONLY on the top-level config/hooks operands
# fails the heal with the pin's own warn — the modules-pin tally
# shape, one level up. The stubs read the OPERAND from the last
# argument (chown owner path / chmod mode path put the path last);
# every other operand passes to the real binary (the house stub
# idiom). The ACL strip stays perm class: a refusing setfacl warns
# and the heal stays green (#754 a C1, the modules twin's shape).
# Surgicality note (#909 a C2, mechanism corrected #909 b C2): the
# suffix key ALSO matches module operands ending /config|/hooks
# (_gp_mod_pin, the modules ACL strips). For the chown/chmod stubs the
# top-level ownership arms return BEFORE _gp_heal_modules runs; for
# the setfacl stub the top-level ACL strips are warn-and-continue
# (#754 a C1) — there the discrimination rests on the fixture shape
# alone: rhproj.git carries no modules container. A future
# modules-bearing rhproj fixture must re-key all three stubs.
mkdir -p "$WORK/chnconf-bin"
cat >"$WORK/chnconf-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown refuses the top-level config operand (ownership-
# failure injection); every other call passes to the real binary (the
# path is baked at write time, the house stub idiom).
_last=""
for _last in "\$@"; do :; done
case "\$_last" in
*/config)
    echo "stub: refusing top-level config operand" >&2
    exit 1
    ;;
esac
exec $(command -v chown) "\$@"
STUB_EOF
chmod 755 "$WORK/chnconf-bin/chown"
_rc=0
_out=$(_core_run 'PATH="$WORK/chnconf-bin:$PATH" _gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'config pin incomplete' &&
    ! printf '%s' "$_out" | grep -qF 'hooks pin incomplete'; then
    pass "heal: a failing top-level config chown warns and fails the heal loud (#908 WO1)"
else
    fail "heal: config-pin chown arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'pin incomplete' | head -2))"
fi

mkdir -p "$WORK/chmconf-bin"
cat >"$WORK/chmconf-bin/chmod" <<STUB_EOF
#!/bin/sh
# test stub: chmod refuses the top-level config pin's 644 form (mode-
# failure injection); every other call passes to the real binary.
_last=""
for _last in "\$@"; do :; done
_is_cfg=0
case "\$_last" in
*/config) _is_cfg=1 ;;
esac
if [ "\$1" = 644 ] && [ "\$_is_cfg" = 1 ]; then
    echo "stub: refusing top-level config chmod" >&2
    exit 1
fi
exec $(command -v chmod) "\$@"
STUB_EOF
chmod 755 "$WORK/chmconf-bin/chmod"
_rc=0
_out=$(_core_run 'PATH="$WORK/chmconf-bin:$PATH" _gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'config pin incomplete'; then
    pass "heal: a failing top-level config chmod warns and fails the heal loud (#908 WO1)"
else
    fail "heal: config-pin chmod arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'pin incomplete' | head -2))"
fi

mkdir -p "$WORK/chnhooks-bin"
cat >"$WORK/chnhooks-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown refuses the top-level hooks operand (ownership-
# failure injection); every other call passes to the real binary.
_last=""
for _last in "\$@"; do :; done
case "\$_last" in
*/hooks)
    echo "stub: refusing top-level hooks operand" >&2
    exit 1
    ;;
esac
exec $(command -v chown) "\$@"
STUB_EOF
chmod 755 "$WORK/chnhooks-bin/chown"
_rc=0
_out=$(_core_run 'PATH="$WORK/chnhooks-bin:$PATH" _gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'hooks pin incomplete' &&
    ! printf '%s' "$_out" | grep -qF 'config pin incomplete'; then
    pass "heal: a failing top-level hooks chown warns and fails the heal loud (#908 WO1)"
else
    fail "heal: hooks-pin arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'pin incomplete' | head -2))"
fi

# COMMIT_EDITMSG pin (the WO1 sweep's third dev-owned pin, #909 a A3):
# chown refusing ONLY the COMMIT_EDITMSG operand fails the heal with
# the pin's own warn — the config-pin tally shape, one class member
# further. The stub reads the OPERAND from the last argument; every
# other operand passes to the real binary (the house stub idiom).
mkdir -p "$WORK/chnCEM-bin"
cat >"$WORK/chnCEM-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown refuses the COMMIT_EDITMSG operand (ownership-
# failure injection); every other call passes to the real binary.
_last=""
for _last in "\$@"; do :; done
case "\$_last" in
*/COMMIT_EDITMSG)
    echo "stub: refusing COMMIT_EDITMSG operand" >&2
    exit 1
    ;;
esac
exec $(command -v chown) "\$@"
STUB_EOF
chmod 755 "$WORK/chnCEM-bin/chown"
_rc=0
_out=$(_core_run 'PATH="$WORK/chnCEM-bin:$PATH" _gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'COMMIT_EDITMSG pin incomplete' &&
    ! printf '%s' "$_out" | grep -qF 'config pin incomplete' &&
    ! printf '%s' "$_out" | grep -qF 'hooks pin incomplete'; then
    pass "heal: a failing COMMIT_EDITMSG chown warns and fails the heal loud (#909 a A3)"
else
    fail "heal: COMMIT_EDITMSG-pin arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'pin incomplete' | head -2))"
fi

if command -v setfacl >/dev/null 2>&1; then
    mkdir -p "$WORK/faclconf-bin"
    cat >"$WORK/faclconf-bin/setfacl" <<STUB_EOF
#!/bin/sh
# test stub: setfacl refuses the top-level config/hooks operands
# (perm-failure injection); every other call passes to the real
# binary (the path is baked at write time, the house stub idiom).
for a in "\$@"; do
    case "\$a" in
    */config | */hooks)
        echo "stub: refusing top-level ACL strip" >&2
        exit 1
        ;;
    esac
done
exec $(command -v setfacl) "\$@"
STUB_EOF
    chmod 755 "$WORK/faclconf-bin/setfacl"
    _rc=0
    _out=$(_core_run 'PATH="$WORK/faclconf-bin:$PATH" _gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
    if [ "$_rc" -eq 0 ] &&
        printf '%s' "$_out" | grep -qF 'ACL strip incomplete'; then
        pass "heal: a failing top-level ACL strip warns and continues — perm class (#908 WO1)"
    else
        fail "heal: top-level ACL-strip arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'ACL strip' | head -2))"
    fi
else
    echo "skip: setfacl unavailable — the #908 WO1 top-level ACL-strip arm did not run"
fi

# --- #908 WO4: the two symlink lanes count a mid-scan vanish ------------------
# find failing ONLY the lane's own invocation shape (a vanished
# traversed dir: GNU find exits 1, stderr discarded) counts into the
# fatal tally — HEAL-RED where the pre-WO4 lanes returned HEAL-GREEN.
# The pins call the function through an IF exactly like the shipped
# callers (`if _gp_heal_gitdir` in the reheal sweep, `||` in the
# migration): the if-context suppresses the suite's errexit for the
# whole body, so the red comes from the TALLY ARM — a bare failing
# find under the suite's own set -e would instead kill the subshell
# and the pin would stay green through that death (probed, vacuous).
# The top-level lane is the only -type l find WITHOUT -mindepth; the
# per-container lane is the only -mindepth -type l form — each stub
# keys its own lane, and the counted scans' shapes pass through
# untouched (a pin whose failure the old counted arms could manufacture
# is vacuous). On the fail branch the stub plants one partial-output
# row: the redirect file holds what find printed before the vanish,
# and the pin asserts the planted row still warns (L1: the vanish
# must not swallow the lane's warn surface either).
mkdir -p "$WORK/fndtop-bin"
cat >"$WORK/fndtop-bin/find" <<STUB_EOF
#!/bin/sh
# test stub: find fails the TOP-LEVEL symlink lane's invocation form
# (-type l, no -mindepth — the vanished-dir injection); every other
# invocation passes to the real binary (baked at write time). The
# fail branch plants one partial-output row first (STUB_SL).
_tl=0
_md=0
_prev=""
for _a in "\$@"; do
    [ "\$_prev" = -type ] && [ "\$_a" = l ] && _tl=1
    [ "\$_a" = -mindepth ] && _md=1
    _prev="\$_a"
done
$(command -v find) "\$@"
_rc=\$?
if [ "\$_tl" = 1 ] && [ "\$_md" = 0 ]; then
    [ -n "\$STUB_SL" ] && printf '%s\n' "\$STUB_SL"
    exit 1
fi
exit "\$_rc"
STUB_EOF
chmod 755 "$WORK/fndtop-bin/find"
_rc=0
_out=$(_core_run 'STUB_SL="$WORK/fndtop-bin/planted-sl"; export STUB_SL; PATH="$WORK/fndtop-bin:$PATH"; export PATH; if _gp_heal_modules "$WORK/rhs/rhproj.git"; then echo HEAL-GREEN; else echo HEAL-RED; fi; echo SURVIVED') || _rc=$?
if printf '%s' "$_out" | grep -qF 'HEAL-RED' &&
    printf '%s' "$_out" | grep -qF 'SURVIVED' &&
    printf '%s' "$_out" | grep -qF 'symlinked modules dir not followed' &&
    printf '%s' "$_out" | grep -qF 'planted-sl'; then
    pass "modules heal: a vanished dir fails the top-level symlink lane loud, partial output warns (#908 WO4)"
else
    fail "modules heal: top-level lane tally arm (rc=$_rc out=$_out)"
fi

mkdir -p "$WORK/fndmod-bin"
cat >"$WORK/fndmod-bin/find" <<STUB_EOF
#!/bin/sh
# test stub: find fails the PER-CONTAINER symlink lane's invocation
# form (the only -mindepth -type l find) — the vanished-dir injection;
# every other invocation passes to the real binary (baked at write
# time). The fail branch plants one partial-output row first (STUB_SL).
_tl=0
_md=0
_prev=""
for _a in "\$@"; do
    [ "\$_prev" = -type ] && [ "\$_a" = l ] && _tl=1
    [ "\$_a" = -mindepth ] && _md=1
    _prev="\$_a"
done
$(command -v find) "\$@"
_rc=\$?
if [ "\$_tl" = 1 ] && [ "\$_md" = 1 ]; then
    [ -n "\$STUB_SL" ] && printf '%s\n' "\$STUB_SL"
    exit 1
fi
exit "\$_rc"
STUB_EOF
chmod 755 "$WORK/fndmod-bin/find"
_rc=0
_out=$(_core_run 'STUB_SL="$WORK/fndmod-bin/planted-sl"; export STUB_SL; PATH="$WORK/fndmod-bin:$PATH"; export PATH; if _gp_heal_modules "$WORK/rhsmod/modproj.git"; then echo HEAL-GREEN; else echo HEAL-RED; fi; echo SURVIVED') || _rc=$?
if printf '%s' "$_out" | grep -qF 'HEAL-RED' &&
    printf '%s' "$_out" | grep -qF 'SURVIVED' &&
    printf '%s' "$_out" | grep -qF 'planted-sl'; then
    pass "modules heal: a vanished dir fails the per-container symlink lane loud, partial output warns (#908 WO4)"
else
    fail "modules heal: per-container lane tally arm (rc=$_rc out=$_out)"
fi

# The resolve-failure arm (#851 a A1 class, the L1 duty): a storage
# entry the heal cannot cd into warns its own cause — and the
# load-bearing ownership steps still fail the heal loud (the
# #754 a C1 contract: perms warn, ownership fails). Root-hermetic
# (#859): root reads through 000, the unresolvable state never
# arises there.
if [ "$(id -u)" != 0 ]; then
    chmod 000 "$WORK/rhs/rhproj.git"
    _rc=0
    _out=$(_core_run '_gp_heal_gitdir "$WORK/rhs/rhproj.git"') || _rc=$?
    if printf '%s' "$_out" | grep -qF 'birth-net walk incomplete on' &&
        printf '%s' "$_out" | grep -qF '(resolve)' &&
        [ "$_rc" -ne 0 ]; then
        pass "heal: an unresolvable gitdir warns its own cause, the heal fails loud (#840)"
    else
        fail "heal: resolve-failure arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'birth-net' | head -1)) (#840)"
    fi
    chmod 755 "$WORK/rhs/rhproj.git"
else
    echo "  SKIP  resolve-failure arm needs a non-root suite user (root reads through 000) (#859)"
fi

# --- #1171 T1: the storage heal's hardlink census -----------------------------
# The wholesale chown -R re-owns every shared inode it walks; a hardlink
# planted into the agent-writable storage would drag its outside mate
# along the ownership flip. The census refuses the gitdir all-or-nothing
# and names the mates (rc-1, the load-bearing class — the caller wiring
# is the #907 a S1 reheal arm's shape, already pinned there). Arm 1: the
# refusal over a real hardlink (the classic heal's own skip pin,
# test-git-heal-core.sh's hardlink-mate fixture, is the model); the
# sticky act sitting AFTER the census is the did-not-act discriminator.
# Arm 2 injects the race window: the census's find sees a clean tree
# while the operand loop's per-operand gate sees the planted mate (a
# stat stub answering %h=2 for exactly one operand) — the gate must skip
# the chown-to-agent for exactly that operand (a chown stub records the
# argv of every chown the heal attempts).
_mkrepo "$WORK/hlproj"
ln "$WORK/hlproj/.git/config" "$WORK/hl-mate"
_rc=0
_out=$(_core_run '_gp_heal_gitdir "$WORK/hlproj/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'hardlinked files inside' &&
    printf '%s' "$_out" | grep -qF "mate: $WORK/hlproj/.git/config" &&
    [ ! -k "$WORK/hlproj/.git" ]; then
    pass "heal: the hardlink census refuses the gitdir, names the mate, nothing re-owned (#1171)"
else
    fail "heal: hardlink census arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'hardlink' | head -3)) (#1171)"
fi
rm -f "${WORK:?}/hl-mate"
_rc=0
_core_run '_gp_heal_gitdir "$WORK/hlproj/.git"' >/dev/null || _rc=$?
if [ "$_rc" -eq 0 ] && [ -k "$WORK/hlproj/.git" ]; then
    pass "heal: the census is a no-op on a clean gitdir, the heal completes (#1171)"
else
    fail "heal: census no-op arm (rc=$_rc sticky=$([ -k "$WORK/hlproj/.git" ] && echo yes || echo no)) (#1171)"
fi

# The census's own failure paths (L1): a mktemp-less TMPDIR fails the
# census loud (the named cause + rc 1 — root-hermetic via a nonexistent
# dir, the #906 arm's idiom), and a find dying ON THE CENSUS'S OWN
# INVOCATION FORM (the only find in the heal carrying ! -links 1; the
# perm walks and modules lanes carry other shapes) refuses the
# unproven tree instead of reading as healed — a dropped rc guard would
# leave a partial census file reading as clean.
_rc=0
_out=$(_core_run 'TMPDIR="$WORK/1171-no-such-tmp" _gp_heal_gitdir "$WORK/hlproj/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (is $TMPDIR writable?) — cannot run the hardlink census'; then
    pass "heal: a failing census mktemp fails loud with its named cause (L1, #1171)"
else
    fail "heal: census mktemp arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'mktemp' | head -1)) (#1171)"
fi

mkdir -p "$WORK/hlfind-bin"
cat >"$WORK/hlfind-bin/find" <<STUB_EOF
#!/bin/sh
# test stub: find dies ONLY on the census's invocation form (the only
# find in the heal carrying ! -links 1 — the unproven-tree refusal
# injection); every other invocation (the perm walks' -exec walks, the
# modules lanes) passes to the real binary (baked at write time).
for a in "\$@"; do
    [ "\$a" = "-links" ] && exit 1
done
exec $(command -v find) "\$@"
STUB_EOF
chmod 755 "$WORK/hlfind-bin/find"
_mkrepo "$WORK/hlfind"
_rc=0
_out=$(_core_run 'PATH="$WORK/hlfind-bin:$PATH" _gp_heal_gitdir "$WORK/hlfind/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'hardlink census failed on' &&
    [ ! -k "$WORK/hlfind/.git" ]; then
    pass "heal: a dying census find refuses the unproven tree loud, nothing re-owned (L1, #1171)"
else
    fail "heal: census find-death arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'census' | head -1)) (#1171)"
fi

mkdir -p "$WORK/hlrace-bin"
cat >"$WORK/hlrace-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: stat answers nlink=2 for the race fixture's index (the
# census's find sees a clean tree, the operand loop's per-operand gate
# sees the planted mate); every other call passes to the real binary
# (the path is baked at write time, the house stub idiom).
case "\$*" in
    *"$WORK/hlrace/.git/index"*)
        echo 2
        exit 0
        ;;
esac
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlrace-bin/stat"
cat >"$WORK/hlrace-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown records its argv into CHOWN_LOG and succeeds (the
# race drive asserts which operands reached the chown-to-agent).
printf '%s\n' "\$*" >>"\$CHOWN_LOG"
exit 0
STUB_EOF
chmod 755 "$WORK/hlrace-bin/chown"
_mkrepo "$WORK/hlrace"
: >"$WORK/hlrace-chown.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlrace-chown.log" PATH="$WORK/hlrace-bin:$PATH" _gp_heal_gitdir "$WORK/hlrace/.git"') || _rc=$?
if [ "$_rc" -eq 0 ] &&
    grep -qF " $WORK/hlrace/.git/HEAD" "$WORK/hlrace-chown.log" &&
    ! grep -qF " $WORK/hlrace/.git/index" "$WORK/hlrace-chown.log" &&
    grep -qF "$WORK/hlrace/.git" "$WORK/hlrace-chown.log"; then
    pass "heal: the operand loop's hardlink gate skips the planted mate in the census->act window (#1171)"
else
    fail "heal: operand-loop gate arm (rc=$_rc log=$(cat "$WORK/hlrace-chown.log")) (#1171)"
fi

# --- #1225: the dev pins' hardlink gates (config, COMMIT_EDITMSG) -------------
# The census->act window for the load-bearing dev pins: a mate planted
# after the census's find ran must not ride the chown-to-dev either.
# Race injection like the #1171 arm above — the tree stays clean (the
# real census passes), a stat stub answers nlink=2 for exactly one
# operand, a chown stub records every chown the heal attempts. The
# refusal is rc-loud (the WO1 doctrine: a skipped pin must not read as
# a healed gitdir); the sticky bit proves the heal ran PAST the census,
# so the death is the pin's, not the census's.
mkdir -p "$WORK/hlgate-bin"
cat >"$WORK/hlgate-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: stat answers nlink=2 for the race fixture's config (the
# census's find sees a clean tree, the config pin's gate sees the
# planted mate); every other call passes to the real binary (baked at
# write time, the house stub idiom).
case "\$*" in
    *"$WORK/hlgate/.git/config"*)
        echo 2
        exit 0
        ;;
esac
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlgate-bin/stat"
cat >"$WORK/hlgate-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown records its argv into CHOWN_LOG and succeeds (the
# drive asserts which operands reached a chown).
printf '%s\n' "\$*" >>"\$CHOWN_LOG"
exit 0
STUB_EOF
chmod 755 "$WORK/hlgate-bin/chown"
_mkrepo "$WORK/hlgate"
: >"$WORK/hlgate-chown.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlgate-chown.log" PATH="$WORK/hlgate-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'config pin refused: hardlinked file' &&
    ! grep -qF "$WORK/hlgate/.git/config" "$WORK/hlgate-chown.log" &&
    [ -k "$WORK/hlgate/.git" ]; then
    pass "heal: a config mate in the census->act window refuses the pin rc-loud, the pin's chown never runs (#1225)"
else
    fail "heal: config-pin hardlink gate arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'pin' | head -2)) (#1225)"
fi

mkdir -p "$WORK/hlgate2-bin"
cat >"$WORK/hlgate2-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: stat answers nlink=2 for the race fixture's
# COMMIT_EDITMSG; every other call passes to the real binary (baked at
# write time, the house stub idiom).
case "\$*" in
    *"$WORK/hlgate2/.git/COMMIT_EDITMSG"*)
        echo 2
        exit 0
        ;;
esac
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlgate2-bin/stat"
cp "$WORK/hlgate-bin/chown" "$WORK/hlgate2-bin/chown"
chmod 755 "$WORK/hlgate2-bin/chown"
_mkrepo "$WORK/hlgate2"
: >"$WORK/hlgate2-chown.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlgate2-chown.log" PATH="$WORK/hlgate2-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate2/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'COMMIT_EDITMSG pin refused: hardlinked file' &&
    grep -qF "$WORK/hlgate2/.git/config" "$WORK/hlgate2-chown.log" &&
    ! grep -qF "$WORK/hlgate2/.git/COMMIT_EDITMSG" "$WORK/hlgate2-chown.log" &&
    [ -k "$WORK/hlgate2/.git" ]; then
    pass "heal: a COMMIT_EDITMSG mate refuses its pin rc-loud, the config pin ran green before it (#1225)"
else
    fail "heal: COMMIT_EDITMSG-pin hardlink gate arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'pin' | head -2)) (#1225)"
fi

# --- #1291 a C1: the module config pin's hardlink gate ------------------------
# The f g+rw walk keeps the tree group-writable through the pin phase, so
# a fresh hardlink planted AFTER the wholesale re-own reaches the module
# config's chown (the modules find enumerates it, _gp_mod_pin flips it).
# Race injection like the #1225 arms above: the stat stub answers
# nlink=2 for exactly the module config, the chown stub records, the
# setfacl stub records (the strip must NOT touch a refused entry —
# #1291 b C3). FRESH fixture (#1291 b C6): the rhsmod gitdir was already
# sticky from the #906-era arms, which made the sticky leg vacuous — a
# minimal module shape built here keeps the `[ -k ]` leg discriminating
# (the bit lands at the heal's chmod +t, so a census death fails it) and
# drops the fixture-state dependence.
mkdir -p "$WORK/hlgate5/.git/modules/vendor/pkg/hooks" \
    "$WORK/hlgate5/.git/modules/vendor/pkg/objects" \
    "$WORK/hlgate5-bin" "$WORK/hlgate5-sfacl-bin"
printf 'ref: refs/heads/main\n' >"$WORK/hlgate5/.git/modules/vendor/pkg/HEAD"
printf '[core]\n' >"$WORK/hlgate5/.git/modules/vendor/pkg/config"
touch "$WORK/hlgate5/.git/modules/vendor/pkg/hooks/pre-commit"
cat >"$WORK/hlgate5-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: stat answers nlink=2 for the race fixture's module config;
# every other call passes to the real binary (baked at write time).
case "\$*" in
    *"$WORK/hlgate5/.git/modules/vendor/pkg/config"*)
        echo 2
        exit 0
        ;;
esac
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlgate5-bin/stat"
cat >"$WORK/hlgate5-sfacl-bin/setfacl" <<STUB_EOF
#!/bin/sh
# test stub: setfacl records its argv into SFACL_LOG and succeeds (the
# drive asserts which operands the ACL strips touched).
printf '%s\n' "\$*" >>"\$SFACL_LOG"
exit 0
STUB_EOF
chmod 755 "$WORK/hlgate5-sfacl-bin/setfacl"
cp "$WORK/hlgate-bin/chown" "$WORK/hlgate5-bin/chown"
chmod 755 "$WORK/hlgate5-bin/chown"
: >"$WORK/hlgate5-chown.log"
: >"$WORK/hlgate5-sfacl.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlgate5-chown.log" SFACL_LOG="$WORK/hlgate5-sfacl.log" PATH="$WORK/hlgate5-bin:$WORK/hlgate5-sfacl-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate5/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'modules pin refused: hardlinked file' &&
    ! grep -qF "$WORK/hlgate5/.git/modules/vendor/pkg/config" "$WORK/hlgate5-chown.log" &&
    ! grep -qF "$WORK/hlgate5/.git/modules/vendor/pkg/config" "$WORK/hlgate5-sfacl.log" &&
    grep -qF -- '-P -b' "$WORK/hlgate5-sfacl.log" &&
    grep -qF "$WORK/hlgate5/.git/modules/vendor/pkg/hooks" "$WORK/hlgate5-sfacl.log" &&
    [ -k "$WORK/hlgate5/.git" ]; then
    pass "heal: a module config mate refuses the modules pin rc-loud, no pin or strip act runs on it (#1291 a C1, b C3)"
else
    fail "heal: module-config hardlink gate arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'modules pin' | head -2)) (#1291 a C1)"
fi

# The chown -h belt (#1291 b C1): the helper's chown must carry -h and --
# (the family belt — a symlink swapped into the _gp_mod_ok->act window
# passes the gate, stat reads the LINK's own nlink=1, and only -h keeps
# the act on the link inode). Drive the same fixture WITHOUT the stat
# stub (the config's real nlink is 1) and assert the recorded chown argv.
mkdir -p "$WORK/hlgate5-chown-bin"
cp "$WORK/hlgate-bin/chown" "$WORK/hlgate5-chown-bin/chown"
chmod 755 "$WORK/hlgate5-chown-bin/chown"
cp "$WORK/hlgate5-sfacl-bin/setfacl" "$WORK/hlgate5-chown-bin/setfacl"
chmod 755 "$WORK/hlgate5-chown-bin/setfacl"
: >"$WORK/hlgate5-chown.log"
: >"$WORK/hlgate5-sfacl.log"
_rc=0
_core_run 'CHOWN_LOG="$WORK/hlgate5-chown.log" SFACL_LOG="$WORK/hlgate5-sfacl.log" PATH="$WORK/hlgate5-chown-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate5/.git"' >/dev/null 2>&1 || _rc=$?
_hrow=$(grep -F "$WORK/hlgate5/.git/modules/vendor/pkg/config" "$WORK/hlgate5-chown.log" | head -1)
_srow=$(grep -F "$WORK/hlgate5/.git/modules/vendor/pkg/config" "$WORK/hlgate5-sfacl.log" | head -1)
if [ "$_rc" -eq 0 ] &&
    printf '%s' "$_hrow" | grep -qF -- '-h ' &&
    printf '%s' "$_hrow" | grep -qF ' -- ' &&
    printf '%s' "$_srow" | grep -qF -- '-P -b'; then
    pass "heal: the modules config pin chowns -h user:group -- path and strips -P -b on success (#1291 b C1, c C1)"
else
    fail "heal: module chown -h belt arm (rc=$_rc row=$_hrow srow=$_srow) (#1291 b C1)"
fi

# The [ -L ] recheck pairing (#1291 c C1): the acts' belt — a symlink
# swapped into the gate->chown window passes the gate (stat reads the
# LINK's own nlink=1) and -h relabels the link; the recheck must refuse
# before chmod/setfacl reach through it. Injection like the #990 arms:
# the chown stub swaps ONLY the module config operand to a symlink, then
# records + exits 0 (the real chown never runs to flip it).
mkdir -p "$WORK/hlgate6-bin"
cat >"$WORK/hlgate6-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: pass-through (the fixture's config is a real file, the
# gate passes on nlink=1 — real stat baked at write time).
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlgate6-bin/stat"
cat >"$WORK/hlgate6-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown swaps the MODULE CONFIG operand to a symlink (the
# _gp_mod_ok->act window injection), records the argv, exits 0 — the
# recheck must see the link. Every other operand passes unswapped.
_last=""
for _last in "\$@"; do :; done
case "\$_last" in
    *"$WORK/hlgate6/.git/modules/vendor/pkg/config"*)
        ln -sf "$WORK/hlgate6-outside" "\$_last" 2>/dev/null
        ;;
esac
printf '%s\n' "\$*" >>"\$CHOWN_LOG"
exit 0
STUB_EOF
chmod 755 "$WORK/hlgate6-bin/chown"
_mkrepo "$WORK/hlgate6"
mkdir -p "$WORK/hlgate6/.git/modules/vendor/pkg"
printf '[core]\n' >"$WORK/hlgate6/.git/modules/vendor/pkg/config"
printf 'outside\n' >"$WORK/hlgate6-outside"
chmod 600 "$WORK/hlgate6-outside"
: >"$WORK/hlgate6-chown.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlgate6-chown.log" PATH="$WORK/hlgate6-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate6/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'modules pin refused: entry swapped to a symlink' &&
    [ -L "$WORK/hlgate6/.git/modules/vendor/pkg/config" ] &&
    [ "$(stat -c %a "$WORK/hlgate6-outside")" = "600" ]; then
    pass "heal: a swap landing before the recheck refuses rc-loud, chmod never reaches through (#1291 c C1)"
else
    fail "heal: module recheck-swap arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'modules pin' | head -2)) (#1291 c C1)"
fi

# The second recheck's warn (#1291 d C2): a swap landing DURING the
# chmod spawn is the accepted spawn-length residual — the twin's shape
# fires a loud warn (non-fatal) instead of leaving a silent -P-safe
# strip. Injection: the chmod stub chmods the real file FIRST, then
# swaps the operand to a symlink, so the helper's post-chmod recheck
# sees the link.
mkdir -p "$WORK/hlgate7-bin"
cat >"$WORK/hlgate7-bin/chmod" <<STUB_EOF
#!/bin/sh
# test stub: chmod passes to the real binary, THEN swaps the module
# config operand to a symlink — gated on the PIN's numeric chmod forms
# (the perm walk's g+rw batches and the +t pass through unswapped, so
# the injection lands in the config pin's own spawn window, #1291 d C2).
$(command -v chmod) "\$@"
case "\$1" in
    644 | 1755 | 755)
        _last=""
        for _last in "\$@"; do :; done
        case "\$_last" in
            *"$WORK/hlgate7/.git/modules/vendor/pkg/config"*)
                ln -sf "$WORK/hlgate7-outside" "\$_last" 2>/dev/null
                ;;
        esac
        ;;
esac
STUB_EOF
chmod 755 "$WORK/hlgate7-bin/chmod"
_mkrepo "$WORK/hlgate7"
mkdir -p "$WORK/hlgate7/.git/modules/vendor/pkg"
printf '[core]\n' >"$WORK/hlgate7/.git/modules/vendor/pkg/config"
printf 'outside\n' >"$WORK/hlgate7-outside"
_rc=0
_out=$(_core_run 'PATH="$WORK/hlgate7-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate7/.git"') || _rc=$?
if [ "$_rc" -eq 0 ] &&
    printf '%s' "$_out" | grep -qF 'modules pin: operand swapped to a symlink during the chmod' &&
    [ -L "$WORK/hlgate7/.git/modules/vendor/pkg/config" ]; then
    pass "heal: a swap landing during the chmod fires the loud warn, the heal continues (#1291 d C2)"
else
    fail "heal: module post-chmod warn arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'modules pin' | head -2)) (#1291 d C2)"
fi

# --- #1291 a C4: the gates split stat failure from hardlink hit ---------------
# stat yielding EMPTY (vanished entry, EACCES, alien fs) fires the same
# refusal, but its row must name the unresolved nlink, never a mate. The
# stub answers rc 1 (empty stdout) for exactly the config; every other
# call passes through (stat is not _fsb_sudo-wrapped, the drive reads it
# as the test user).
mkdir -p "$WORK/hlgate4-bin"
cat >"$WORK/hlgate4-bin/stat" <<STUB_EOF
#!/bin/sh
# test stub: stat fails (empty stdout, rc 1) for the fixture's config —
# the vanished-entry class; every other call passes to the real binary.
case "\$*" in
    *"$WORK/hlgate4/.git/config"*)
        exit 1
        ;;
esac
exec $(command -v stat) "\$@"
STUB_EOF
chmod 755 "$WORK/hlgate4-bin/stat"
cp "$WORK/hlgate-bin/chown" "$WORK/hlgate4-bin/chown"
chmod 755 "$WORK/hlgate4-bin/chown"
_mkrepo "$WORK/hlgate4"
: >"$WORK/hlgate4-chown.log"
_rc=0
_out=$(_core_run 'CHOWN_LOG="$WORK/hlgate4-chown.log" PATH="$WORK/hlgate4-bin:$PATH" _gp_heal_gitdir "$WORK/hlgate4/.git"') || _rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'config pin refused: nlink unresolved (stat failed)' &&
    ! printf '%s' "$_out" | grep -qF 'config pin refused: hardlinked file' &&
    ! grep -qF "$WORK/hlgate4/.git/config" "$WORK/hlgate4-chown.log"; then
    pass "heal: a failing pin-gate stat reports its own cause, never a hardlink hit (#1291 a C4)"
else
    fail "heal: config-pin stat-failure arm (rc=$_rc out=$(printf '%s' "$_out" | grep -F 'pin refused' | head -2)) (#1291 a C4)"
fi

# _gp_perm_walk (#852, the walk-window class closure): the perm walks'
# worker re-resolves every operand at act time. Direct pins: a stale
# enumerated string whose intermediate component is swapped to a
# symlink after readdir cannot redirect the chmod outside the tree —
# a PATH stub delivers the pre-swap enumeration to the worker while
# the real tree carries the post-swap shape (the a-A2 stub idiom,
# worker args $7-$10 line up: script, name, base, mode).
mkdir -p "$WORK/cwbin" "$WORK/cw-out/leaf" "$WORK/cw-tree/sub/deep"
chmod 750 "$WORK/cw-out/leaf"
{
    printf '%s\n' "$WORK/cw-tree"
    printf '%s\n' "$WORK/cw-tree/sub"
    printf '%s\n' "$WORK/cw-tree/sub/deep"
    printf '%s\n' "$WORK/cw-tree/sub/deep/leaf"
} >"$WORK/cw-list"
cat >"$WORK/cwbin/find" <<STUB_EOF
#!/bin/sh
# test stub: delivers STUB_CW_LIST to the _gp_perm_walk worker (the
# -exec sh worker is the walk's only shape) instead of walking; every
# other invocation passes through to the real find (the path is baked
# at write time, the house stub idiom). STUB_CW_LIST holds one path
# per line — the pre-swap enumeration shape the batch delivers; the
# deep/leaf entry never existed under the real tree, it IS the stale
# string the containment must skip (its resolution leaves via the
# planted symlink below).
if [ "\${STUB_CW_LIST:-}" = "" ]; then
    exec $(command -v find) "\$@"
fi
_skip=1
_hit=0
for a do
    [ "\$_skip" = 0 ] && [ "\$a" = "sh" ] && _hit=1
    [ "\$a" = "-exec" ] && _skip=0
done
[ "\$_hit" = 1 ] || exec $(command -v find) "\$@"
script=\$7
name=\$8
base=\$9
mode=\${10}
shift 10
while [ "\${1:-}" = "{}" ] || [ "\${1:-}" = "+" ]; do
    shift
done
while IFS= read -r p; do
    [ -n "\$p" ] || continue
    set -- "\$@" "\$p"
done < "\$STUB_CW_LIST"
exec sh -c "\$script" "\$name" "\$base" "\$mode" "\$@"
STUB_EOF
chmod +x "$WORK/cwbin/find"
mv "$WORK/cw-tree/sub/deep" "$WORK/cw-tree/sub/deep-real"
ln -s "$WORK/cw-out" "$WORK/cw-tree/sub/deep"
_rc1=0
_core_run 'STUB_CW_LIST="$WORK/cw-list" PATH="$WORK/cwbin:$PATH" _gp_perm_walk "$WORK/cw-tree" d g+rwxs' >/dev/null || _rc1=$?
_rc2=0
_core_run 'STUB_CW_LIST="$WORK/cw-list" PATH="$WORK/cwbin:$PATH" _gp_perm_walk "$WORK/cw-tree" f g+rw' >/dev/null || _rc2=$?
if [ "$_rc1" = 0 ] && [ "$_rc2" = 0 ] &&
    [ "$(stat -c %A "$WORK/cw-tree/sub")" = "drwxrwsr-x" ] &&
    [ "$(stat -c %A "$WORK/cw-out/leaf")" = "drwxr-x---" ]; then
    pass "perm-walk: a stale string skips at act time — both legs' chmod stays inside the tree (#852)"
else
    fail "perm-walk: containment leg (rc1=$_rc1 rc2=$_rc2 sub=$(stat -c %A "$WORK/cw-tree/sub" 2>/dev/null) leaf=$(stat -c %A "$WORK/cw-out/leaf" 2>/dev/null)) (#852)"
fi

# The resolve-failure arm (#852, the L1 duty on the new skip): an
# unresolvable walk root fails the leg rc-loud instead of proceeding
# on an empty base. The fixture is a SELF-REFERENTIAL symlink root on
# purpose: cd fails (ELOOP — a plain-dangling root behaves identically,
# both probed) while find selects nothing and exits 0 — the non-zero
# observable can only come from the resolve arm itself (a 000 root
# would fail find too and mask the guard, the L4 environment-luck
# shape). Both failure modes are resolution failures, uid-independent
# by construction — no root guard, the pin runs on root CI too
# (#885 a S2).
mv "$WORK/cw-tree" "$WORK/cw-tree-real"
ln -s "$WORK/cw-tree/nowhere" "$WORK/cw-tree"
_rc=0
_core_run '_gp_perm_walk "$WORK/cw-tree" d g+rwxs' >/dev/null || _rc=$?
if [ "$_rc" -ne 0 ]; then
    pass "perm-walk: an unresolvable root fails the leg loud, nothing walks (#852)"
else
    fail "perm-walk: resolve arm (rc=$_rc) (#852)"
fi

# The heal's perm legs ride the contained worker (#852 wiring): a
# stripped nested dir and file are repaired, and the PATH stub records
# the worker's chmod spelling (mode -- operand, per-entry) — a raw
# batched find -exec chmod never spells the -- separator.
_mkrepo "$WORK/pw-heal"
chmod 755 "$WORK/pw-heal/.git/refs/heads"
chmod 644 "$WORK/pw-heal/.git/description"
mkdir -p "$WORK/pwbin"
: >"$WORK/pw-chmod.log"
cat >"$WORK/pwbin/chmod" <<STUB_EOF
#!/bin/sh
# test stub: records chmod invocations, then passes through (the
# paths are baked at write time, the house stub idiom).
printf '%s\n' "\$*" >>"\$CHMOD_LOG"
exec $(command -v chmod) "\$@"
STUB_EOF
chmod +x "$WORK/pwbin/chmod"
_rc=0
_core_run 'CHMOD_LOG="$WORK/pw-chmod.log" PATH="$WORK/pwbin:$PATH" _gp_heal_gitdir "$WORK/pw-heal/.git"' >/dev/null || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(stat -c %A "$WORK/pw-heal/.git/refs/heads")" = "drwxrwsr-x" ] &&
    [ "$(stat -c %A "$WORK/pw-heal/.git/description")" = "-rw-rw-r--" ] &&
    grep -qF "g+rwxs -- $WORK/pw-heal/.git/refs/heads" "$WORK/pw-chmod.log" &&
    grep -qF "g+rw -- $WORK/pw-heal/.git/description" "$WORK/pw-chmod.log"; then
    pass "heal: the perm legs repair a stripped dir/file through the contained worker (#852)"
else
    fail "heal: perm-leg wiring (rc=$_rc heads=$(stat -c %A "$WORK/pw-heal/.git/refs/heads" 2>/dev/null) desc=$(stat -c %A "$WORK/pw-heal/.git/description" 2>/dev/null) log=$(grep -c 'g+r' "$WORK/pw-chmod.log" 2>/dev/null)) (#852)"
fi

# L5: a symlinked storage child is never healed THROUGH — the target
# keeps its drift and gains no sticky bit.
_mkrepo "$WORK/rh-outside"
chmod 666 "$WORK/rh-outside/.git/config"
ln -s "$WORK/rh-outside/.git" "$WORK/rhs/link.git"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(stat -c %a "$WORK/rh-outside/.git/config")" = 666 ] &&
    [ ! -k "$WORK/rh-outside/.git" ] &&
    ! printf '%s' "$_out" | grep -qF 'storage reheal failed'; then
    pass "reheal: a symlinked entry is skipped, never followed (L5, #779)"
else
    fail "reheal: symlink arm (rc=$_rc out=$_out)"
fi

# A6 parity: a non-dev-owned child is not kit-owned, never healed.
printf 'DEFAULT_USER=root\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -gn)" >"$IC.tmp"
mv "$IC.tmp" "$IC"
chmod 666 "$WORK/rhs/rhproj.git/config"
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"')
if [ "$(stat -c %a "$WORK/rhs/rhproj.git/config")" = 666 ] &&
    ! printf '%s' "$_out" | grep -qF 'storage reheal failed'; then
    pass "reheal: a foreign-owned entry is skipped (A6 parity, #779)"
else
    fail "reheal: ownership arm (out=$_out)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"

# Non-operand shapes: a plain file and a non-gitdir directory heal
# nothing, fail nothing.
touch "$WORK/rhs/junk-file"
mkdir -p "$WORK/rhs/junk-dir.git"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"') || _rc=$?
if [ "$_rc" = 0 ] && [ ! -k "$WORK/rhs/junk-dir.git" ] &&
    ! printf '%s' "$_out" | grep -qF 'storage reheal failed'; then
    pass "reheal: files and non-gitdir children are no-ops (#779)"
else
    fail "reheal: junk arm (rc=$_rc out=$_out)"
fi

# The sanity arm: the storage itself failing the use-time check skips
# the sweep LOUD — and the skip COUNTS as a pass failure (#783 a A1:
# the counted half was unpinned; b B1 + c C1: the eval prints BOTH
# observables now and asserts both — the old [ rc ] leg discriminated
# only through the suite's set -e abort (a nonzero return dies the
# eval before the printf); the positive rc=0 grep pins the no-abort
# contract directly, the no-errexit reading included).
mkdir -p "$WORK/rhs-real"
ln -s "$WORK/rhs-real" "$WORK/rhs-sym"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs-sym"; _r=$?; printf "flag=%s\n" "$_gprs_failed"; printf "rc=%s\n" "$_r"') || _rc=$?
if printf '%s' "$_out" | grep -qF 'storage reheal skipped: the use-time sanity check failed' &&
    printf '%s' "$_out" | grep -qF 'dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?' &&
    printf '%s' "$_out" | grep -qF 'flag=1' &&
    printf '%s' "$_out" | grep -qF 'rc=0'; then
    pass "reheal: an insane storage skips loud AND fails the pass counter (#779, #783 a A1, b B1; #798 C2)"
else
    fail "reheal: sanity arm (rc=$_rc out=$_out) (#783 a A1, b B1)"
fi

# A missing storage is a clean no-op (the first `on` just made one).
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs-missing"') || _rc=$?
if [ "$_rc" = 0 ] && [ -z "$_out" ]; then
    pass "reheal: a missing storage is a clean no-op (#779)"
else
    fail "reheal: missing-storage arm (rc=$_rc out=$_out)"
fi

# Failure counting: an unresolvable group makes the heal's chown -R fail —
# the entry is named, the count reaches the caller (flag=1), and the
# function still returns 0 (the count is the failure channel, never
# an rc abort under update.sh's set -e — pinned since #783 b B1).
# The trigger rides BOTH resolution legs (#932 G3): the conf agent
# user is unresolvable (the live-wins probe cannot override) AND the
# conf group does not exist — a broken GROUP alone can no longer break
# the heal, the live-wins parity resolves past it.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=zzz-779-nobody\nOPENCODE_GROUP=nosuchgroup-779\n' \
    "$(id -un)" >"$IC.tmp"
mv "$IC.tmp" "$IC"
_rc=0
_out=$(_core_run '_gp_reheal_storage "$WORK/rhs"; _r=$?; printf "flag=%s\n" "$_gprs_failed"; printf "rc=%s\n" "$_r"') || _rc=$?
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
if printf '%s' "$_out" | grep -qF 'flag=1' &&
    printf '%s' "$_out" | grep -qF 'rc=0' &&
    printf '%s' "$_out" | grep -qF 'storage reheal failed on' &&
    printf '%s' "$_out" | grep -qF 'chown -R failed'; then
    pass "reheal: a failed heal counts into _gprs_failed (#779, b B1)"
else
    fail "reheal: failure-count arm (rc=$_rc out=$_out)"
fi

# On-pass wiring, happy path: the full `on` heals an EXISTING drifted
# entry before migrating a new classic project (sweep first, each
# entry healed exactly once — the summary counts 1, not 2). A
# DEDICATED conf root: the shared roots/r1 fixtures (rb must stay
# classic for section 8) are not this leg's to migrate.
mkdir -p "$WORK/rhs2" "$WORK/rr2-roots"
_mkrepo "$WORK/rr2-roots/rhnew"
printf '%s\n' "$WORK/rr2-roots" >"$CONF"
_mkrepo "$WORK/roots/r1/rhold"
mv "$WORK/roots/r1/rhold/.git" "$WORK/rhs2/rhold.git"
chmod 666 "$WORK/rhs2/rhold.git/config"
chmod -t "$WORK/rhs2/rhold.git"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/rhs2"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
if [ "$_rc" = 0 ] &&
    [ "$(stat -c %a "$WORK/rhs2/rhold.git/config")" = 644 ] &&
    [ -k "$WORK/rhs2/rhold.git" ] &&
    [ -f "$WORK/rr2-roots/rhnew/.git" ] &&
    [ -d "$WORK/rhs2/rhnew.git" ] &&
    printf '%s' "$_out" | grep -qF 'storage reheal: existing storage entries' &&
    printf '%s' "$_out" | grep -qF 'operand set): 1'; then
    pass "reheal: the on-pass heals existing entries before migrating (#779)"
else
    fail "reheal: on-pass wiring (rc=$_rc out=$_out)"
fi

# On-pass failure propagation: a chown stub failing ONLY the -R form
# (storage init's plain chown stays real) over an EMPTY conf root (no
# migration can fail the pass) — the reheal failure alone must exit 1.
REAL_CHOWN=$(command -v chown)
mkdir -p "$WORK/binchown"
cat >"$WORK/binchown/chown" <<EOF
#!/bin/sh
case "\$1" in
    -R)
        echo "chown: recursive form refused (stub)" >&2
        exit 1
        ;;
esac
exec $REAL_CHOWN "\$@"
EOF
chmod 755 "$WORK/binchown/chown"
mkdir -p "$WORK/rhs3" "$WORK/rr-roots"
printf '%s\n' "$WORK/rr-roots" >"$CONF"
_mkrepo "$WORK/rh-fail"
mv "$WORK/rh-fail/.git" "$WORK/rhs3/rhfail.git"
_rc=0
_out=$(_core_run 'PATH="$WORK/binchown:$WORK/bin:/usr/bin:/bin"; export PATH; GP_STORAGE="$WORK/rhs3"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage reheal failed on' &&
    printf '%s' "$_out" | grep -qF 'pass had failures (migration or storage reheal' &&
    printf '%s' "$_out" | grep -qF 'needs its folder moved or renamed' &&
    printf '%s' "$_out" | grep -qF 'sudo opk git-protection on'; then
    pass "reheal: a failed sweep fails the on-pass (propagation, #779)"
else
    fail "reheal: propagation arm (rc=$_rc out=$_out)"
fi

# The sticky-failure arm (#783 a A6: the "(chown, sticky)" claim was
# pinned on the chown leg alone): a chmod stub failing ONLY `+t` on
# the sweep's one target — the heal's second return-1 path, with the
# chown -R and the find-walk chmods staying real.
REAL_CHMOD=$(command -v chmod)
mkdir -p "$WORK/binchmod"
cat >"$WORK/binchmod/chmod" <<EOF
#!/bin/sh
if [ "\$1" = "+t" ] && [ "\$2" = "$WORK/rhs3/rhfail.git" ]; then
    echo "chmod: sticky form refused (stub)" >&2
    exit 1
fi
exec $REAL_CHMOD "\$@"
EOF
chmod 755 "$WORK/binchmod/chmod"
printf '%s\n' "$WORK/rr-roots" >"$CONF"
_rc=0
_out=$(_core_run 'PATH="$WORK/binchmod:$WORK/bin:/usr/bin:/bin"; export PATH; GP_STORAGE="$WORK/rhs3"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage reheal failed on' &&
    printf '%s' "$_out" | grep -qF 'cannot set the sticky bit' &&
    printf '%s' "$_out" | grep -qF 'no rollback; the earlier steps already applied'; then
    pass "reheal: a sticky-failure heal fails the pass too (A6, #783 a; A1 tail needle #909 b D6)"
else
    fail "reheal: sticky-failure arm (rc=$_rc out=$_out) (#783 a A6)"
fi

# Banner honesty (#996 G6): nail failures are warn-only BY DESIGN, but
# the success banner used to claim "closed for every migrated project"
# across them — an UNNAILED pointer keeps the replaceable-pointer arm
# open. One classic repo, chattr stubbed to fail: the migration
# completes (rc 0, degraded), the sweep's tally lands, and the banner
# must name the unnailed state and the remediation instead of the
# success wording. The negative is scoped to the success phrase — the
# migration-complete fact stays true and unrendered only in the warn
# wording itself.
mkdir -p "$WORK/bhsto" "$WORK/bh-roots"
_mkrepo "$WORK/bh-roots/rbn"
printf '%s\n' "$WORK/bh-roots" >"$CONF"
_rc=0
_out=$(GP_CHATTR_FAIL=1 _core_run 'GP_STORAGE="$WORK/bhsto"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
if [ "$_rc" = 0 ] &&
    [ -f "$WORK/bh-roots/rbn/.git" ] &&
    [ ! -f "$WORK/bh-roots/rbn/.git.nailed" ] &&
    printf '%s' "$_out" | grep -qF 'stayed UNNAILED' &&
    printf '%s' "$_out" | grep -qF 'sudo opk git-protection nail' &&
    ! printf '%s' "$_out" | grep -qF 'closed for every migrated project'; then
    pass "on: a warn-only nail failure flips the banner to the unnailed warn (#996 G6)"
else
    fail "on: banner honesty arm (rc=$_rc out=$_out)"
fi
# The positive twin: the same pass with a working chattr keeps the
# success wording (the banner condition is the tally, not the warn
# path's existence).
mkdir -p "$WORK/bhsto2" "$WORK/bh-roots2"
_mkrepo "$WORK/bh-roots2/rbn2"
printf '%s\n' "$WORK/bh-roots2" >"$CONF"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/bhsto2"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
if [ "$_rc" = 0 ] &&
    [ -f "$WORK/bh-roots2/rbn2/.git.nailed" ] &&
    printf '%s' "$_out" | grep -qF 'closed for every migrated project' &&
    ! printf '%s' "$_out" | grep -qF 'stayed UNNAILED'; then
    pass "on: a clean nail keeps the success banner (#996 G6)"
else
    fail "on: banner positive arm (rc=$_rc out=$_out)"
fi

# #820 G9: a classic repo whose path fails the migration form gate
# (whitespace here) fails the pass — and the aggregate warn must name
# the remediation that can actually succeed ("move or rename the
# folder", the status row's wording), never a bare re-run that can
# never succeed while the folder keeps its name. Every OTHER project
# in the same pass still migrates. The IC-restore legs below guard the
# TEST's own restore pattern (#833 b F1: the grep runs after the
# restore, so it observes a deleted restore — it cannot observe a
# shipped-side write, which lands in the shared conf by design).
mkdir -p "$WORK/g9sto"
mkdir -p "$WORK/g9roots"
_mkrepo "$WORK/g9roots/okproj"
_mkrepo "$WORK/g9roots/sp ace"
printf '%s\n' "$WORK/g9roots" >"$CONF"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/g9sto"; export GP_STORAGE; _git_protection_on') || _rc=$?
printf '%s\n' "$WORK/roots/r1" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
if [ "$_rc" = 1 ] &&
    [ -f "$WORK/g9roots/okproj/.git" ] &&
    [ -d "$WORK/g9sto/okproj.git" ] &&
    [ -d "$WORK/g9roots/sp ace/.git" ] &&
    ! grep -qF 'g9sto' "$IC" &&
    printf '%s' "$_out" | grep -qF 'needs its folder moved or renamed' &&
    printf '%s' "$_out" | grep -qF 'sudo opk git-protection on'; then
    pass "on: form-refused path names the folder remediation; the IC restore guard holds (#820 G9, #833 b F1)"
else
    fail "on: form-refused remediation leg (rc=$_rc ok=$([ -f "$WORK/g9roots/okproj/.git" ] && echo y || echo n) restore=$(! grep -qF g9sto "$IC" && echo y || echo n) out=$_out)"
fi

# --- 7. nail gating -------------------------------------------------------------------

# target outside the storage never gets sealed.
mkdir -p "$WORK/outsidestorage/x.git"
_rc=0
_out=$(_core_run '_gp_nail_one "$WORK/roots/r1/classic" "$WORK/outsidestorage/x.git"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'does not point at a storage child'; then
    pass "nail: pointer target outside the storage refused"
else
    fail "nail: outside arm (rc=$_rc out=$_out)"
fi

# the bare storage ROOT is never a sealable target (#754 a A3).
_rc=0
_out=$(_core_run '_gp_nail_one "$WORK/roots/r1/classic" "$WORK/storage"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'does not point at a storage child'; then
    pass "nail: the storage root itself is refused (#754 a A3)"
else
    fail "nail: storage-root arm (rc=$_rc out=$_out)"
fi

# gitdir not dev-owned: DEFAULT_USER=root while scratch is runner-owned.
printf 'DEFAULT_USER=root\nOPENCODE_USER=%s\n' "$(id -un)" >"$IC.tmp"
mv "$IC.tmp" "$IC"
_rc=0
_out=$(_core_run '_gp_nail_one "$WORK/roots/r1/classic" "$WORK/storage/proj1.git"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'gitdir not dev-owned'; then
    pass "nail: non-dev-owned gitdir refused"
else
    fail "nail: ownership arm (rc=$_rc out=$_out)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"

# lsattr not showing i after chattr: refuse (the stubs are
# deliberately inconsistent for this arm — GP_LSATTR_LIE).
_rc=0
_out=$(
    PATH="$WORK/bin:/usr/bin:/bin" GP_LSATTR_LIE=1 GP_STORAGE="$WORK/storage" \
        GP_INSTALL_CONF="$IC" sh -c '
        . "$1"
        ui_warn() { echo "warn: $*" >&2; }
        ui_error() { echo "error: $*" >&2; }
        _gp_nail_one "$2" "$3"
    ' _ "$CORE" "$WORK/roots/r1/proj1" "$WORK/storage/proj1.git" 2>&1
) || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'lsattr does not show i'; then
    pass "nail: lsattr-without-i refused (verify gate)"
else
    fail "nail: verify arm (rc=$_rc out=$_out)"
fi

# happy nail: chattr + lsattr both green.
_out=$(_core_run '_gp_nail_one "$WORK/roots/r1/proj1" "$WORK/storage/proj1.git"')
if [ -f "$WORK/roots/r1/proj1/.git.nailed" ] &&
    grep -qF 'chattr +i' "$GP_STUB_LOG"; then
    pass "nail: happy path nails and verifies"
else
    fail "nail: happy arm (out=$_out)"
fi

# The #853 doctrine twin (#930 G2): a MIGRATED submodule registration
# — the pointer names <storage>/<proj>.git/modules/<name> — is never
# sealed (git rewrites the gitfile on submodule updates; the sweep
# never reaches a submodule-reg row, so the direct `nail <path>` call
# is the one leg the doctrine was missing). Refusal must carry the
# doctrine message AND seal nothing (the stub's .nailed marker stays
# absent — without the arm the flow reaches chattr and creates it).
mkdir -p "$WORK/storage/subproj.git/modules/mod1"
_mkrepo "$WORK/roots/r1/submod"
rm -rf "${WORK:?}/roots/r1/submod/.git"
printf 'gitdir: %s\n' "$WORK/storage/subproj.git/modules/mod1" >"$WORK/roots/r1/submod/.git"
_gp930_nailed=$([ -f "$WORK/roots/r1/submod/.git.nailed" ] && echo y || echo n)
_rc=0
_out=$(_core_run '_gp_nail_path "$WORK/roots/r1/submod"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'not nailing: submodule registration' &&
    [ ! -f "$WORK/roots/r1/submod/.git.nailed" ]; then
    pass "nail: submodule registration refused, nothing sealed (#853 doctrine, #930 G2)"
else
    fail "nail: submodule leg (rc=$_rc out=$_out nailed=$_gp930_nailed)"
fi

# --- 8. status rc semantics ------------------------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"
# classic projects exist under r1 → actionable → rc 1.
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'kv-bad:'; then
    pass "status: rc 1 with a classic (unprotected) project"
else
    fail "status: actionable rc (rc=$_rc out=$_out)"
fi

# a clean storage-only tree: rc 0 — ISOLATED legs (#754 a B12): a
# NAILED-only root answers rc 0, the same root with the marker gone
# (unnailed-only) answers rc 1.
mkdir -p "$WORK/roots/r2"
printf '%s\n' "$WORK/roots/r2" >"$CONF"
_mkrepo "$WORK/roots/r2/prot"
rm -rf "${WORK:?}/roots/r2/prot/.git"
mkdir -p "$WORK/storage/prot.git"
printf 'gitdir: %s\n' "$WORK/storage/prot.git" >"$WORK/roots/r2/prot/.git"
touch "$WORK/roots/r2/prot/.git.nailed"
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'pointer + nailed'; then
    pass "status: rc 0 with a nailed-only tree (isolated)"
else
    fail "status: nailed-only rc (rc=$_rc out=$_out)"
fi
rm -f "${WORK:?}/roots/r2/prot/.git.nailed"
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'pointer, NOT nailed'; then
    pass "status: rc 1 with an unnailed-only tree (isolated)"
else
    fail "status: unnailed-only rc (rc=$_rc out=$_out)"
fi

# --- 8b. fix commands per row (#764 topic 3) + unreferenced entries (topic 4) -------
# Fresh root r5 so the earlier fixtures cannot pollute the pins.
# Storage entries: n1.git / u1.git are pointed at (nailed / unnailed),
# n1wt.git only through a WORKTREE-REGISTRATION pointer (a surviving
# worktree keeps the common gitdir alive); everything else is
# unreferenced — a plain dir, a dot-named dir, a symlink, a name that
# is not paste-safe. f1 points outside the storage (never a reference).
_r5="$WORK/roots/r5"
_sto="$WORK/storage"
mkdir -p "$_r5/sub" "$WORK/elsewhere-lnk"
printf '%s\n' "$_r5" >"$CONF"
_mkrepo "$_r5/p1"
_mkrepo "$_r5/sub/p2"
_mkrepo "$_r5/n1"
rm -rf "${WORK:?}/roots/r5/n1/.git"
mkdir -p "$_sto/n1.git"
printf 'gitdir: %s\n' "$_sto/n1.git" >"$_r5/n1/.git"
touch "$_r5/n1/.git.nailed"
_mkrepo "$_r5/u1"
rm -rf "${WORK:?}/roots/r5/u1/.git"
mkdir -p "$_sto/u1.git"
printf 'gitdir: %s\n' "$_sto/u1.git" >"$_r5/u1/.git"
mkdir -p "$_r5/wtside" "$_sto/n1wt.git/worktrees/wtside"
printf 'gitdir: %s\n' "$_sto/n1wt.git/worktrees/wtside" >"$_r5/wtside/.git"
mkdir -p "$_r5/f1"
printf 'gitdir: /somewhere/else.git\n' >"$_r5/f1/.git"
mkdir -p "$_sto/orphan1.git" "$_sto/.orphan2.git" "$_sto/odd name.git"
ln -s "$WORK/elsewhere-lnk" "$_sto/lnk.git"

# the reference list _gp_projects appends to: exactly the storage
# children some pointer targets — mains and the worktree registration
# alike, never the unreferenced entries or the outside pointer. rc on
# the assignment: a missing list makes sort die (rc 2), and a failing
# substitution would abort this set -e suite BEFORE the FAIL row —
# the red must come from the assertion (sabotage c06, #764).
_rc=0
_out=$(_core_run "_gp_projects \"$WORK/r5-ref.out\" >/dev/null; LC_ALL=C sort \"$WORK/r5-ref.out\"") || _rc=$?
if [ "$_out" = "$(printf '%s\n' n1.git n1wt.git u1.git)" ]; then
    pass "projects: the reference list names every pointed-at storage child (#764 topic 4)"
else
    fail "projects: reference list (got: $(printf '%s' "$_out" | tr '\n' ' '))"
fi

# enabled (GP_STORAGE seam): every actionable row names its command
# with the path filled in; two classic rows add the all-at-once hint.
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "kv-bad: $_r5/p1 classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_out" | grep -qF " -- run: sudo opk git-protection adopt $_r5/p1" &&
    printf '%s' "$_out" | grep -qF " -- run: sudo opk git-protection adopt $_r5/sub/p2" &&
    printf '%s' "$_out" | grep -qF "kv-warn: $_r5/u1 pointer, NOT nailed (run: sudo opk git-protection nail $_r5/u1)" &&
    printf '%s' "$_out" | grep -qF "kv-ok: $_r5/n1 pointer + nailed" &&
    printf '%s' "$_out" | grep -qF 'several projects -- one run adopts them all: sudo opk git-protection on'; then
    pass "status: classic rows name adopt <path>, unnailed rows nail <path>, 2+ add the on hint (#764)"
else
    fail "status: fix-command rows (rc=$_rc out=$_out)"
fi

# unreferenced entries render as INFO rows (plain kv:, counted nowhere)
# with the removal hint; referenced entries render nothing; a symlink
# is flagged; a name with a space gets its path SINGLE-QUOTED in the
# hint (paste-safe, #765 a S3) and never raw.
# (`${_sto:?}` inside the expected strings: the sandbox floor walks
# message prose on live lines too, #630 — a literal `rm` next to a
# `"$VAR/suffix"` in one statement reads as an unguarded deletion.)
if printf '%s' "$_out" |
    grep -qF "kv: $_sto/orphan1.git unreferenced storage entry -- no pointer under the configured" &&
    printf '%s' "$_out" | grep -qF "inspect, then remove: sudo rm -rf ${_sto:?}/orphan1.git" &&
    printf '%s' "$_out" | grep -qF "kv: $_sto/.orphan2.git unreferenced storage entry" &&
    printf '%s' "$_out" | grep -qF "kv: $_sto/lnk.git unreferenced storage entry (a symlink)" &&
    ! printf '%s' "$_out" | grep -qF "sudo rm -rf ${_sto:?}/lnk.git/" &&
    printf '%s' "$_out" | grep -qF "kv: $_sto/odd name.git unreferenced storage entry" &&
    printf '%s' "$_out" | grep -qF "inspect, then remove: sudo rm -rf '$_sto/odd name.git'" &&
    ! printf '%s' "$_out" | grep -qF "sudo rm -rf ${_sto:?}/odd name.git" &&
    ! printf '%s' "$_out" | grep -qE "storage/(n1|u1|n1wt)\.git unreferenced"; then
    pass "status: unreferenced entries are INFO rows with a paste-safe removal hint (#764)"
else
    fail "status: orphan rows (out=$_out)"
fi

# INFO means INFO: over a root with no projects, the unreferenced
# entries alone keep rc 0.
mkdir -p "$_r5/clean"
printf '%s\n' "$_r5/clean" >"$CONF"
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
printf '%s\n' "$_r5" >"$CONF"
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF "kv: $_sto/orphan1.git unreferenced"; then
    pass "status: unreferenced entries alone never make the rc non-zero (#764)"
else
    fail "status: orphan-only rc (rc=$_rc out=$_out)"
fi

# the forged-row arm: an entry name carrying a raw newline (the storage
# is agent-writable) renders as ONE row with the byte shown as ?, never
# as a second row. Embedded newline via a variable (POSIX strips
# trailing newlines from command substitution — the intuitive
# `$(printf '\n')` is EMPTY).
NL=$(printf '\nX')
NL=${NL%X}
: >"$_sto/bad${NL}FORGED.git"
# rc capture on the assignment: the root still holds classic projects
# (status answers rc 1), and a failing substitution aborts this
# set -e suite before the tally.
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
rm -f "${WORK:?}/storage/bad${NL}FORGED.git"
if printf '%s' "$_out" | grep -qF "kv: $_sto/bad?FORGED.git unreferenced storage entry" &&
    ! printf '%s' "$_out" | grep -q '^FORGED' &&
    ! printf '%s' "$_out" | grep -qF "sudo rm -rf ${_sto:?}/bad?FORGED.git" &&
    printf '%s' "$_out" | grep -qF 'detail: inspect it by hand -- the name carries a control byte'; then
    pass "status: a newline in an entry name cannot forge a row, and gets no removal command (#764)"
else
    fail "status: forged-row arm (out=$(printf '%s' "$_out" | grep -a FORGED))"
fi

# an absent reference list skips the pass with a counted row — never
# "everything is unreferenced" over a caller bug.
_out=$(_core_run "_gp_orphan_rows \"$WORK/storage\" \"$WORK/no-such-ref\"")
if printf '%s' "$_out" | grep -qF 'kv-warn: git-protection unreferenced-entry check skipped (no readable reference list)' &&
    ! printf '%s' "$_out" | grep -qF 'unreferenced storage entry'; then
    pass "orphans: a missing reference list skips loud, lists nothing (#764)"
else
    fail "orphans: missing-ref arm (out=$_out)"
fi
# ... an UNREADABLE one too (a present file this caller cannot read
# would make every grep fail into "unreferenced"). Root-hermetic: a
# root suite user reads everything, so the arm needs a non-root runner.
if [ "$(id -u)" != 0 ]; then
    : >"$WORK/unreadable-ref"
    chmod 000 "$WORK/unreadable-ref"
    _out=$(_core_run "_gp_orphan_rows \"$WORK/storage\" \"$WORK/unreadable-ref\"")
    chmod 600 "$WORK/unreadable-ref"
    if printf '%s' "$_out" | grep -qF 'unreferenced-entry check skipped (no readable reference list)' &&
        ! printf '%s' "$_out" | grep -qF 'unreferenced storage entry'; then
        pass "orphans: an unreadable reference list skips loud too (#764)"
    else
        fail "orphans: unreadable-ref arm (out=$_out)"
    fi
else
    echo "  SKIP  unreadable-ref arm needs a non-root suite user (#764)"
fi

# both mktemp guards of the status command are live (L1: a new
# fail-soft spot executes its failure path): a broken TMPDIR fails
# the FIRST allocation (the project list) loud.
_rc=0
_out=$(_core_run 'TMPDIR="$WORK/no-such-tmp" git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'error: mktemp failed — cannot enumerate projects'; then
    pass "status: a failed list mktemp names the cause, rc 1 (#764)"
else
    fail "status: first mktemp arm (rc=$_rc out=$_out)"
fi
# the SECOND allocation (the reference list) needs a stub that
# succeeds once and then fails; the guard must name its cause AND
# remove the list file the first allocation left behind.
mkdir -p "$WORK/bin-mk"
cat >"$WORK/bin-mk/mktemp" <<'EOF'
#!/bin/sh
if [ -e "${GP_MKTEMP_MARK:?}" ]; then
    exit 1
fi
: >"$GP_MKTEMP_MARK"
_t=$(/usr/bin/mktemp "$@") || exit 1
printf '%s\n' "$_t" >"${GP_MKTEMP_LOG:?}"
printf '%s\n' "$_t"
EOF
chmod 755 "$WORK/bin-mk/mktemp"
_rc=0
_out=$(
    PATH="$WORK/bin-mk:$PATH" GP_MKTEMP_MARK="$WORK/mktemp.mark" GP_MKTEMP_LOG="$WORK/mktemp.log" \
        GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$IC" \
        sh -c '
        . "$1"
        ui_section() { echo "section: $*"; }
        ui_kv() { echo "kv: $1 $2"; }
        ui_kv_warn() { echo "kv-warn: $1 $2"; }
        ui_kv_bad() { echo "kv-bad: $1 $2"; }
        ui_detail() { echo "detail: $*"; }
        ui_error() { echo "error: $*" >&2; }
        git_protection_cli status
    ' _ "$CORE" 2>&1
) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'error: mktemp failed — cannot collect pointer targets' &&
    [ -s "$WORK/mktemp.log" ] && [ ! -e "$(cat "$WORK/mktemp.log")" ]; then
    pass "status: a failed reference-list mktemp names the cause and removes the list file (#764)"
else
    fail "status: second mktemp arm (rc=$_rc out=$_out)"
fi

# not enabled — derived default (nothing persisted): the storage row
# says "not configured" and names the derived path; a classic row's
# command is `on` (adopt refuses without an initialized storage).
mkdir -p "$WORK/roots/r6"
_mkrepo "$WORK/roots/r6/c1"
printf '%s\n' "$WORK/roots/r6" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "kv-warn: storage not configured (derived default: $WORK/roots/gitdirs)" &&
    printf '%s' "$_out" | grep -qF 'detail: run: sudo opk git-protection on' &&
    printf '%s' "$_out" | grep -qF "kv-bad: $WORK/roots/r6/c1 classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_out" | grep -qF ' -- run: sudo opk git-protection on' &&
    ! printf '%s' "$_out" | grep -qF 'git-protection adopt'; then
    pass "status: not enabled -> derived default is not configured, classic rows name on (#764)"
else
    fail "status: not-enabled arm (rc=$_rc out=$_out)"
fi

# not enabled — nothing derivable (empty conf): the pre-#764 row. rc on
# the assignment like every neighboring arm (#765 a M4): a future
# rc≠0 must reach the comparison, not abort this set -e suite.
: >"$CONF"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if printf '%s' "$_out" | grep -qF 'kv-warn: storage not configured (default would be a sibling' &&
    printf '%s' "$_out" | grep -qF 'detail: run: sudo opk git-protection on'; then
    pass "status: nothing derivable keeps the not-configured row + the on hint (#764)"
else
    fail "status: not-derivable arm (out=$_out)"
fi

# declined (maintainer decision for #764: an explicit `on` replaces
# the marker): the storage row is the COUNTED not-enabled row — the
# same pair the `opk status` section renders (_gp_declined_rows, one
# wording for both surfaces, #765 a Q5) — and a classic row names `on`.
_dec='declined (GITDIR_STORAGE=none) — every project keeps a classic .git (wholesale swap possible)'
printf '%s\n' "$WORK/roots/r6" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "kv-warn: storage $_dec" &&
    printf '%s' "$_out" |
    grep -qF 'detail: run: sudo opk git-protection on (the command replaces the decline marker)' &&
    printf '%s' "$_out" |
    grep -qF "kv-bad: $WORK/roots/r6/c1 classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_out" | grep -qF "arm) -- run: sudo opk git-protection on" &&
    ! printf '%s' "$_out" | grep -qF 'git-protection adopt' &&
    ! printf '%s' "$_out" | grep -qF 'kv: storage declined'; then
    pass "status: declined -> counted storage row (one wording), on is the classic rows' command (#764)"
else
    fail "status: declined arm (rc=$_rc out=$_out)"
fi

# enabled through the PERSISTED key (no GP_STORAGE seam): _gp_enabled
# reads install.conf; one classic row -> the adopt command and NO
# all-at-once hint.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF "kv: storage $WORK/storage" &&
    printf '%s' "$_out" | grep -qF " -- run: sudo opk git-protection adopt $WORK/roots/r6/c1" &&
    ! printf '%s' "$_out" | grep -qF 'one run adopts them all'; then
    pass "status: the persisted key enables adopt <path>; one classic row adds no on hint (#764)"
else
    fail "status: persisted-key arm (rc=$_rc out=$_out)"
fi

# enabled but the storage directory is gone: adopt would refuse — the
# row says so and the classic command is `on` (it re-creates the
# storage).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/no-such-storage" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF "kv-warn: storage configured but missing: $WORK/no-such-storage" &&
    printf '%s' "$_out" | grep -qF 'detail: re-create it: sudo opk git-protection on' &&
    printf '%s' "$_out" | grep -qF "kv-bad: $WORK/roots/r6/c1 classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_out" | grep -qF ' -- run: sudo opk git-protection on' &&
    ! printf '%s' "$_out" | grep -qF 'git-protection adopt'; then
    pass "status: a missing storage dir turns the classic command into on (#764)"
else
    fail "status: missing-storage arm (rc=$_rc out=$_out)"
fi

# `on` on a DECLINED host replaces the marker (the same decision): the
# default storage is derived PAST GITDIR_STORAGE=none, initialized,
# persisted over the marker and the classic project migrated — one
# command, as the how-tos claim. Fixture set HERE (the arm once
# inherited the previous arm's install.conf and ran past the decline).
printf '%s\n' "$WORK/roots/r6" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli on') || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" |
    grep -qF 'info: git-protection was declined on this host (GITDIR_STORAGE=none) -- this run enables it' &&
    [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$IC")" = "$WORK/roots/gitdirs" ] &&
    [ "$(grep -c '^GITDIR_STORAGE=' "$IC")" = 1 ] &&
    [ -d "$WORK/roots/gitdirs" ] && [ -k "$WORK/roots/gitdirs" ] &&
    [ "$(cat "$WORK/roots/r6/c1/.git")" = "gitdir: $WORK/roots/gitdirs/c1.git" ] &&
    git -C "$WORK/roots/r6/c1" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "on: a declined marker is replaced — storage derived, persisted over none, project migrated (#764)"
else
    fail "on: declined-override arm (rc=$_rc out=$_out ic=$(cat "$IC"))"
fi

# ... with no default derivable, `on` still refuses and names the line
# to edit; the marker stays.
: >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli on') || _rc=$?
printf '%s\n' "$WORK/roots/r6" >"$CONF"
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" |
    grep -qF 'error: git-protection is declined on this host (GITDIR_STORAGE=none) and no default' &&
    printf '%s' "$_out" | grep -qF 'replace that line with an absolute storage path' &&
    # the declined-specific refusal is the one that STOPS the run —
    # the generic "no storage path derivable" arm must not follow
    # (sabotage c22: without the arm's own exit the message still
    # prints and the pin stayed green).
    ! printf '%s' "$_out" | grep -qF 'no storage path derivable' &&
    [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$IC")" = none ]; then
    pass "on: declined with no derivable default refuses loud, names the line, keeps the marker (#764)"
else
    fail "on: declined-not-derivable arm (rc=$_rc out=$_out ic=$(cat "$IC"))"
fi

# --- 8c. fix wave a (#765): paste-safe commands, env-carried persist,
# trailing-slash storage ------------------------------------------------------

# _gp_q: paste-safe words (#765 a S3). Every word is printed, then a
# fresh shell of the same dialect parses the printed text as SOURCE —
# the way a pasted command line is read — and the parsed argument must
# be byte-identical to the original and the only one. The shell is the
# authority here, never a hand-rolled quote check (conventions.md
# "Quoting-aware test machinery").
cat >"$WORK/q-words" <<'EOF'
plain.git
/home/some-user-max-mustermann/a+b-c.git
it's
a b.git
a;b
a$(id)git
a`id`.git
ü.git
x\y.git
-dash.git
"
'
''
EOF
_q_fail=""
for _q_sh in dash bash; do
    while IFS= read -r _q_w || [ -n "$_q_w" ]; do
        _q_q=$("$_q_sh" -c '. "$1"; _gp_q "$2"' _ "$CORE" "$_q_w") ||
            {
                _q_fail="$_q_fail refused:[$_q_w]"
                continue
            }
        # rc on the assignment: broken quoting makes the parsing child
        # die (an unterminated quote is a syntax error there) — that
        # must reach the comparison, not abort this set -e suite before
        # its FAIL row (sabotage w02, #765 fix wave a).
        _q_rc=0
        _q_rt=$("$_q_sh" -c 'eval "set -- $1"; printf "%s|%s" "$#" "$1"' _ "$_q_q") || _q_rc=$?
        if [ "$_q_rc" != 0 ] || [ "$_q_rt" != "1|$_q_w" ]; then
            _q_fail="$_q_fail $_q_sh:[$_q_w]->[$_q_q]"
        fi
    done <"$WORK/q-words"
done
if [ -z "$_q_fail" ]; then
    pass "_gp_q: every word round-trips through dash and bash as one identical argument (#765 a S3)"
else
    fail "_gp_q round-trip failures:$_q_fail"
fi
_out=$(_core_run '_gp_q "/home/some-user-max-mustermann/a+b.git"')
if [ "$_out" = "/home/some-user-max-mustermann/a+b.git" ] && [ -n "$_out" ] &&
    _out=$(_core_run '_gp_q "-dash.git"') && [ "$_out" = "'-dash.git'" ]; then
    pass "_gp_q: a plain word stays bare, a leading dash is quoted (#765 a S3)"
else
    fail "_gp_q plain/dash forms (got $_out)"
fi
_q_nl=$(printf '\nX')
_q_nl=${_q_nl%X}
_q_bad=""
for _q_c in "a${_q_nl}b" "$(printf 'a\tb')" "$(printf 'a\033b')"; do
    if sh -c '. "$1"; _gp_q "$2"' _ "$CORE" "$_q_c" >/dev/null 2>&1; then
        _q_bad="$_q_bad accepted"
    fi
done
if [ -z "$_q_bad" ] && [ -n "$_q_nl" ]; then
    pass "_gp_q: a control byte (newline, tab, escape) is refused, nothing printed (#765 a S3)"
else
    fail "_gp_q control-byte arms:$_q_bad"
fi

# --- 8d. fix wave (#756): A8 newline-safe enumeration, WO-2 row keys,
# F4 unnest pre-clear --------------------------------------------------------------

_a8_tab=$(printf '\t')
_a8_nl=$(printf 'a\nb')
_a8_nl=${_a8_nl#a}
_a8_nl=${_a8_nl%b}
_a8="$WORK/roots/r7"
mkdir -p "$_a8/pro${_a8_nl}ject/x/.git/objects" "$_a8/c${_a8_tab}d/.git/objects" "$_a8/plain/.git/objects"
printf 'ref: x\n' >"$_a8/pro${_a8_nl}ject/x/.git/HEAD"
printf 'ref: x\n' >"$_a8/c${_a8_tab}d/.git/HEAD"
printf 'ref: x\n' >"$_a8/plain/.git/HEAD"
printf '%s\n' "$_a8" >"$CONF"
_rc=0
_out=$(_core_run '_gp_projects') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(printf '%s\n' "$_out" | grep -c '^classic ')" = 2 ] &&
    printf '%s' "$_out" | grep -qF "classic $_a8/c${_a8_tab}d" &&
    printf '%s' "$_out" | grep -qF "classic $_a8/plain" &&
    ! printf '%s' "$_out" | grep -qF 'worktree-reg' &&
    printf '%s' "$_out" | grep -qF 'refusing a .git under a newline-bearing path' &&
    printf '%s' "$_out" | grep -qF '\x0a'; then
    pass "enumeration: a newline path is refused loud, no garbage row; tab and plain rows intact (#756 A8)"
else
    fail "enumeration A8 arms (rc=$_rc out=$_out)"
fi

# A8, python3-less arm: command -v python3 failing refuses the WHOLE
# enumeration — authorize nothing, say why (the reader-gate
# doctrine). A PATH without python3 (an empty dir, /bin/sh by
# absolute path) is the simulated host; the sourcing and every helper
# reached before the check are shell builtins, so the refusal is the
# python3 check's own, not a collateral crash.
mkdir -p "$WORK/nopy-bin"
_rc=0
_out=$(
    env PATH="$WORK/nopy-bin" GP_STORAGE="$WORK/storage" GP_CONF="$CONF" \
        GP_INSTALL_CONF="$IC" GP_ALLOW_NONROOT=1 GP_CONF_RELAX=1 \
        /bin/sh -c '. "$1"; _gp_projects' _ "$CORE" 2>&1
) || _rc=$?
if [ "$_rc" = 2 ] &&
    printf '%s' "$_out" | grep -qF 'python3 unavailable' &&
    ! printf '%s' "$_out" | grep -q '^classic '; then
    pass "enumeration: no python3 on the host refuses the sweep loud, nothing authorized (#756 A8, #775 a S1)"
else
    fail "enumeration python3-less arm (rc=$_rc out=$_out)"
fi

# A8, broken-interpreter arm: python3 PRESENT but failing refuses with
# the reader's own named cause — never a silent empty sweep (L1: the
# fail-soft spot executes its failure path).
mkdir -p "$WORK/badpy"
printf '#!/bin/sh\nexit 1\n' >"$WORK/badpy/python3"
chmod 755 "$WORK/badpy/python3"
_rc=0
_out=$(
    PATH="$WORK/badpy:$PATH"
    export PATH
    _core_run '_gp_projects'
) || _rc=$?
if [ "$_rc" = 2 ] &&
    printf '%s' "$_out" | grep -qF 'the NUL reader failed' &&
    ! printf '%s' "$_out" | grep -q '^classic '; then
    pass "enumeration: a failing python3 refuses the sweep under the reader's own name (#756 A8)"
else
    fail "enumeration broken-python3 arm (rc=$_rc out=$_out)"
fi

# A8, mktemp arm: an unwritable TMPDIR refuses at the staging mktemp —
# loud, named, nothing authorized (the 0.0.48b W2 class).
# Root-hermetic (#859): root's mktemp succeeds inside the 000 dir, the
# refusal never fires there.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/ro-tmp"
    chmod 000 "$WORK/ro-tmp"
    _rc=0
    _out=$(
        TMPDIR="$WORK/ro-tmp"
        export TMPDIR
        _core_run '_gp_projects'
    ) || _rc=$?
    chmod 755 "$WORK/ro-tmp"
    if [ "$_rc" = 2 ] &&
        printf '%s' "$_out" | grep -qF 'mktemp failed' &&
        ! printf '%s' "$_out" | grep -q '^classic '; then
        pass "enumeration: a failed staging mktemp refuses the sweep loud (#756 A8)"
    else
        fail "enumeration mktemp arm (rc=$_rc out=$_out)"
    fi
else
    echo "  SKIP  mktemp-refusal arm needs a non-root suite user (root reads through 000) (#859)"
fi

# S1 (#775 a): a refused enumeration (rc 2) must read as FAILURE at
# every sweep caller — never a success banner, never a config drop.
# The broken-python3 stub drives the refusal end-to-end through the
# CLI entry; the authorization side (empty stdout) is asserted by the
# still-classic .git dir.
mkdir -p "$WORK/badpy2"
printf '#!/bin/sh\nexit 1\n' >"$WORK/badpy2/python3"
chmod 755 "$WORK/badpy2/python3"
mkdir -p "$WORK/s1/storage/s1p.git" "$WORK/s1/roots/r10/s1p"
printf 'gitdir: %s\n' "$WORK/s1/storage/s1p.git" >"$WORK/s1/roots/r10/s1p/.git"
printf '%s\n' "$WORK/s1/roots/r10" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/s1/storage" >"$IC"
_s1_fail=""
for _s1_cmd in status on nail off; do
    # B2 (#775 b) + C1 (#775 c): ONE universal banner negative — the
    # ui stub prefixes every ui_success line with "success: ", so a
    # single grep guards all four arms (a per-command text list left
    # status/nail without any negative).
    _s1_rc=0
    _s1_out=$(
        PATH="$WORK/badpy2:$PATH"
        export PATH
        _core_run "git_protection_cli $_s1_cmd"
    ) || _s1_rc=$?
    if [ "$_s1_rc" -eq 0 ]; then
        _s1_fail="$_s1_fail $_s1_cmd:rc0"
    elif ! printf '%s' "$_s1_out" | grep -qF 'the project enumeration refused'; then
        _s1_fail="$_s1_fail $_s1_cmd:no-error-line"
    elif printf '%s' "$_s1_out" | grep -q '^success: '; then
        _s1_fail="$_s1_fail $_s1_cmd:success-banner"
    fi
done
if [ -z "$_s1_fail" ] &&
    [ -f "$WORK/s1/roots/r10/s1p/.git" ] &&
    grep -q '^GITDIR_STORAGE=' "$IC"; then
    pass "S1: a refused enumeration fails status/on/nail/off loud — no success line on any arm, config kept, pointer untouched (#775 a S1, b B2, c C1)"
else
    fail "S1 caller arms ($_s1_fail)"
fi
# rc 1 (absent conf) stays the benign fold — the overload must not
# have leaked fatal semantics into the nothing-to-classify case.
_rc=0
_out=$(_core_run 'GP_CONF="$WORK/absent.conf"; git_protection_cli status') || _rc=$?
if [ "$_rc" = 0 ]; then
    pass "S1: an absent projects.conf still classifies nothing, rc 0 (#775 a S1)"
else
    fail "S1 absent-conf arm (rc=$_rc out=$_out)"
fi

# S2 (#775 a): a staging file truncated mid-entry (no trailing NUL on
# the last fragment) drops the fragment — one missing row, never one
# row for a path that does not exist. Driven through the real reader
# via a find stub whose -print0 stream lacks the final NUL.
mkdir -p "$WORK/trfind/complete/.git/objects" "$WORK/stubfind"
printf 'ref: x\n' >"$WORK/trfind/complete/.git/HEAD"
printf '%s\n' "$WORK/trfind" >"$CONF"
cat >"$WORK/stubfind/find" <<STUBEOF
#!/bin/sh
# one complete NUL-terminated entry, then a truncated fragment
printf '$WORK/trfind/complete/.git\0$WORK/trfind/trunc'
STUBEOF
chmod 755 "$WORK/stubfind/find"
_rc=0
_out=$(
    PATH="$WORK/stubfind:$PATH"
    export PATH
    _core_run '_gp_projects'
) || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF "classic $WORK/trfind/complete" &&
    ! printf '%s' "$_out" | grep -qF 'trunc'; then
    pass "S2: a truncated staged tail is dropped — no row for a nonexistent path (#775 a S2)"
else
    fail "S2 truncation arm (rc=$_rc out=$_out)"
fi

# A4 (#775 a): orphan keys render through _gp_rowkey — a control byte
# masks, a UTF-8 name stays readable (the wave's own key contract).
mkdir -p "$WORK/orph/storage/o${_a8_tab}d.git" "$WORK/orph/storage/büro.git" "$WORK/orph/roots/r9"
printf '%s\n' "$WORK/orph/roots/r9" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/orph/storage" >"$IC"
_rc=0
_out=$(_core_run ': >"$WORK/orph/ref"; _gp_orphan_rows "$WORK/orph/storage" "$WORK/orph/ref"') || _rc=$?
if printf '%s' "$_out" | grep -qF "kv: $WORK/orph/storage/o?d.git unreferenced storage entry" &&
    printf '%s' "$_out" | grep -qF "kv: $WORK/orph/storage/büro.git unreferenced storage entry" &&
    ! printf '%s' "$_out" | grep -qF "o${_a8_tab}d"; then
    pass "A4: orphan keys mask control bytes and keep UTF-8 readable (#775 a A4)"
else
    fail "A4 orphan key arms (rc=$_rc out=$_out)"
fi

# WO-2 (#756, the #765 b F1 class): the row keys of the arms #765 did
# not cover — nailed, foreign-pointer, worktree-reg, and the nail
# sweep's detail lines — render a CONTROL byte through _gp_rowkey
# (the raw byte never reaches the terminal); a merely
# whitespace-bearing path keeps its key readable (a space is not a
# control byte, #765 round c G1).
_w2="$WORK/rows-wo2"
printf 'nailed %s/a%sb\nforeign-pointer %s/c%sd\nworktree-reg %s/e%sf\nnailed %s/büro x\n' \
    "$_a8" "$_a8_tab" "$_a8" "$_a8_tab" "$_a8" "$_a8_tab" "$_a8" >"$_w2"
_out=$(GP_W2="$_w2" _core_run '_gp_rows "$GP_W2" all adopt')
if printf '%s' "$_out" | grep -qF "kv-ok: $_a8/a?b pointer + nailed" &&
    printf '%s' "$_out" | grep -qF "kv: $_a8/c?d pointer outside storage (not managed)" &&
    printf '%s' "$_out" | grep -qF "detail: worktree registration: $_a8/e?f" &&
    printf '%s' "$_out" | grep -qF "kv-ok: $_a8/büro x pointer + nailed" &&
    ! printf '%s' "$_out" | grep -qF "a${_a8_tab}b" &&
    ! printf '%s' "$_out" | grep -qF 'b??ro'; then
    pass "row keys: control bytes sanitize, whitespace keys stay readable on every remaining arm (#756 WO-2)"
else
    fail "row keys WO-2 arms (out=$_out)"
fi
# gaps mode (the `opk status` section) renders none of these arms —
# the informational rows are all-mode only.
_out=$(GP_W2="$_w2" _core_run '_gp_rows "$GP_W2" gaps adopt')
if ! printf '%s' "$_out" | grep -qF 'pointer + nailed' &&
    ! printf '%s' "$_out" | grep -qF 'pointer outside storage' &&
    ! printf '%s' "$_out" | grep -qF 'worktree registration:'; then
    pass "row keys: the informational arms stay gaps-mode silent (#756 WO-2)"
else
    fail "row keys gaps-mode leak (out=$_out)"
fi

# WO-2, the nail sweep's detail lines: an unnailed pointer with a tab
# path names its project sanitized on BOTH arms — nailed (chattr stub
# green) and left unnailed (GP_CHATTR_FAIL) — never the raw byte.
mkdir -p "$WORK/nailsweep/a${_a8_tab}b" "$WORK/storage/ns.git"
printf 'gitdir: %s\n' "$WORK/storage/ns.git" >"$WORK/nailsweep/a${_a8_tab}b/.git"
printf '%s\n' "$WORK/nailsweep" >"$CONF"
_rc=0
_out=$(GP_STUB_LOG="$WORK/stub.log" GP_CHATTR_FAIL=1 _core_run '_git_protection_nail') || _rc=$?
# the negative is scoped to the DETAIL lines: _gp_nail_one's warn
# operands print the path raw by design (the #765 status quo — the
# row keys are this wave's subject).
if printf '%s' "$_out" | grep -qF 'detail: left unnailed: '"$WORK"'/nailsweep/a?b (see warnings above)' &&
    ! printf '%s' "$_out" | grep '^detail:' | grep -qF "a${_a8_tab}b"; then
    _rc=0
    _out=$(GP_STUB_LOG="$WORK/stub.log" _core_run '_git_protection_nail') || _rc=$?
    if printf '%s' "$_out" | grep -qF 'detail: nailed: '"$WORK"'/nailsweep/a?b' &&
        ! printf '%s' "$_out" | grep '^detail:' | grep -qF "a${_a8_tab}b"; then
        pass "nail sweep: both detail lines render the tab path sanitized (#756 WO-2)"
    else
        fail "nail sweep nailed arm (rc=$_rc out=$_out)"
    fi
else
    fail "nail sweep left-unnailed arm (rc=$_rc out=$_out)"
fi

# F4 (#756): _gp_unnest's move-back carries the dir-aware pre-clear —
# a non-empty DIRECTORY planted at the project's .git name in the
# sub-second window is removed before the mv (the F2 invariant: the
# gitdir was moved OUT, a non-symlink dir there is never legit data).
# A plain mv would nest ours INSIDE the plant with rc 0 and claim
# "classic layout restored".
mkdir -p "$WORK/f4/p" "$WORK/f4/t/.git/objects" "$WORK/f4/p/.git/plant"
printf 'ref: x\n' >"$WORK/f4/t/.git/HEAD"
printf 'junk\n' >"$WORK/f4/p/.git/plant/j"
_rc=0
_out=$(GP_F4T="$WORK/f4/t" GP_F4P="$WORK/f4/p" _core_run '_gp_unnest "$GP_F4T" "$GP_F4P"') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ -e "$WORK/f4/p/.git/HEAD" ] &&
    [ -d "$WORK/f4/p/.git/objects" ] &&
    [ ! -e "$WORK/f4/p/.git/.git" ] &&
    [ ! -e "$WORK/f4/p/.git/plant" ] &&
    [ ! -d "$WORK/f4/t" ]; then
    pass "unnest: a planted directory at .git is cleared, ours lands flat, no nest (#756 F4)"
else
    fail "unnest pre-clear arm (rc=$_rc out=$_out)"
fi

# #818 b G4 (the _gp_revert_one twin's leg): _gp_rollback carries the
# same dir-aware pre-clear AND the post-move shape check — a plant at
# .git is cleared and ours lands FLAT (rc 0); the shape check's
# refusal arm rides the same stub shape as revert's (a nest → loud
# rc 1). The F4-shape fixture: plant + junk, ours aside.
mkdir -p "$WORK/f4rb/p" "$WORK/f4rb/t/.git/objects" "$WORK/f4rb/p/.git/plant"
printf 'ref: x\n' >"$WORK/f4rb/t/.git/HEAD"
printf 'junk\n' >"$WORK/f4rb/p/.git/plant/j"
_rc=0
_out=$(GP_F4RBT="$WORK/f4rb/t/.git" GP_F4RBP="$WORK/f4rb/p" _core_run \
    '_gp_rollback "$GP_F4RBP" "$GP_F4RBT"') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ -e "$WORK/f4rb/p/.git/HEAD" ] &&
    [ -d "$WORK/f4rb/p/.git/objects" ] &&
    [ ! -e "$WORK/f4rb/p/.git/plant" ]; then
    pass "rollback: a planted directory at .git is cleared, ours lands flat (#818 b G4)"
else
    fail "rollback pre-clear leg (rc=$_rc out=$_out) (#818 b G4)"
fi
# the post-move shape check: an rm-stub nest (the plant re-appears
# between the pre-clear's rm and the mv) must fail LOUD — mv nests
# ours inside with rc 0 and the shape check turns that into rc 1.
mkdir -p "$WORK/f4rb2/bin" "$WORK/f4rb2/p" "$WORK/f4rb2/t/.git/objects"
printf 'ref: x\n' >"$WORK/f4rb2/t/.git/HEAD"
cat >"$WORK/f4rb2/bin/rm" <<EOF
#!/bin/sh
if [ "\$1" = "-f" ] && [ "\$2" = "$WORK/f4rb2/p/.git" ]; then
    /bin/rm -f "\$2" && mkdir "\$2"
    exit \$?
fi
exec /bin/rm "\$@"
EOF
chmod 755 "$WORK/f4rb2/bin/rm"
_rc=0
_out=$(GP_F4RB2T="$WORK/f4rb2/t/.git" GP_F4RB2P="$WORK/f4rb2/p" PATH="$WORK/f4rb2/bin:$WORK/bin:/usr/bin:/bin" _core_run \
    'PATH="$WORK/f4rb2/bin:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_rollback "$GP_F4RB2P" "$GP_F4RB2T"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'not the moved-back gitdir' &&
    [ -d "$WORK/f4rb2/p/.git/.git" ]; then
    pass "rollback: a plant surviving into the mv fails the shape check loud (#818 b G4)"
else
    fail "rollback shape-check leg (rc=$_rc nested=$([ -d "$WORK/f4rb2/p/.git/.git" ] && echo y || echo n) out=$_out) (#818 b G4)"
fi
# #818 c G2 (the third member's leg): _gp_unnest's move-back nests
# ours inside a re-planted dir with rc 0 pre-c (probed in the
# round-c scratch — no warning, the caller's recovery line never
# printed); the shape check turns the nest into a loud rc 1.
mkdir -p "$WORK/f4un/bin" "$WORK/f4un/p" "$WORK/f4un/t/.git/objects"
printf 'ref: x\n' >"$WORK/f4un/t/.git/HEAD"
cat >"$WORK/f4un/bin/rm" <<EOF
#!/bin/sh
if [ "\$1" = "-f" ] && [ "\$2" = "$WORK/f4un/p/.git" ]; then
    /bin/rm -f "\$2" && mkdir "\$2"
    exit \$?
fi
exec /bin/rm "\$@"
EOF
chmod 755 "$WORK/f4un/bin/rm"
_rc=0
_out=$(GP_F4UNT="$WORK/f4un/t" GP_F4UNP="$WORK/f4un/p" PATH="$WORK/f4un/bin:$WORK/bin:/usr/bin:/bin" _core_run \
    'PATH="$WORK/f4un/bin:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_unnest "$GP_F4UNT" "$GP_F4UNP"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'is not the moved-back gitdir' &&
    [ -d "$WORK/f4un/p/.git/.git" ]; then
    pass "unnest: a plant surviving into the mv fails the shape check loud (#818 c G2)"
else
    fail "unnest shape-check leg (rc=$_rc nested=$([ -d "$WORK/f4un/p/.git/.git" ] && echo y || echo n) out=$_out) (#818 c G2)"
fi

# #1141 W3: the pre-clear rm's failure arm carries its named row — the
# caller's recovery row (the migrate_one unnest arm) names only the
# consequence, and the move-back arm below carries the same-cause rows
# for its own rm (the #833 b E4 family shape). The stub refuses exactly
# the PRE-CLEAR spelling (-rf on the planted dir); the drive asserts
# the row (production channel), the rc, the untouched plant and the
# still-nested gitdir (nothing moved).
mkdir -p "$WORK/f8rm/bin" "$WORK/f8rm/p/.git/plant" "$WORK/f8rm/t/.git/objects"
printf 'ref: x\n' >"$WORK/f8rm/t/.git/HEAD"
cat >"$WORK/f8rm/bin/rm" <<EOF
#!/bin/sh
if [ "\$1" = "-rf" ] && [ "\$2" = "$WORK/f8rm/p/.git" ]; then
    echo "stub: refusing the pre-clear rm" >&2
    exit 1
fi
exec /bin/rm "\$@"
EOF
chmod 755 "$WORK/f8rm/bin/rm"
_rc=0
_out=$(GP_F8RMT="$WORK/f8rm/t" GP_F8RMP="$WORK/f8rm/p" _core_run \
    'PATH="$WORK/f8rm/bin:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_unnest "$GP_F8RMT" "$GP_F8RMP"' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'collision recovery: cannot remove' &&
    [ -d "$WORK/f8rm/p/.git/plant" ] &&
    [ -e "$WORK/f8rm/t/.git/HEAD" ]; then
    pass "unnest: a refused pre-clear rm names its cause, nothing moved (#1141 W3)"
else
    fail "unnest pre-clear rm arm (rc=$_rc out=$_out)"
fi

# the rows (#765 a S3): a path the migration form gate refuses gets NO
# command (adopt would refuse it) and names the rename; a path with a
# shell metacharacter gets its command with the path single-quoted; a
# path with a control byte gets no command at all — and its row KEY is
# rendered through _gp_disp, the raw byte appears nowhere (#765 b F1).
# #798 C3: the no-command detail names the bare root among the causes
# and keeps the move-or-rename remediation.
_s3="$WORK/roots/r6"
mkdir -p "$_s3/sub dir/p/.git/objects" "$_s3/a;b/.git/objects" "$_s3/a\$(id)b/.git/objects"
printf 'ref: x\n' >"$_s3/sub dir/p/.git/HEAD"
printf 'ref: x\n' >"$_s3/a;b/.git/HEAD"
printf 'ref: x\n' >"$_s3/a\$(id)b/.git/HEAD"
_q_tab=$(printf '\t')
mkdir -p "$_s3/a${_q_tab}b" "$_s3/c${_q_tab}d/.git/objects" "$_s3/büro x/.git/objects"
printf 'gitdir: %s\n' "$WORK/storage/u1.git" >"$_s3/a${_q_tab}b/.git"
printf 'ref: x\n' >"$_s3/c${_q_tab}d/.git/HEAD"
printf 'ref: x\n' >"$_s3/büro x/.git/HEAD"
printf '%s\n' "$WORK/roots/r6" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; git_protection_cli status') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" |
    grep -qF "kv-bad: $_s3/sub dir/p classic .git (unprotected -- the mv .git arm) -- no command for this path" &&
    printf '%s' "$_out" | grep -qF "kv-bad: $_s3/a;b classic .git (unprotected -- the mv .git arm)" &&
    printf '%s' "$_out" |
    grep -qF " -- run: sudo opk git-protection adopt '$_s3/a;b'" &&
    printf '%s' "$_out" |
    grep -qF " -- run: sudo opk git-protection adopt '$_s3/a\$(id)b'" &&
    printf '%s' "$_out" |
    grep -qF "kv-warn: $_s3/a?b pointer, NOT nailed -- no command for this path" &&
    printf '%s' "$_out" |
    grep -qF "kv-bad: $_s3/c?d classic .git (unprotected -- the mv .git arm) -- no command for this path" &&
    ! printf '%s' "$_out" | grep -qF "a${_q_tab}b" &&
    ! printf '%s' "$_out" | grep -qF "c${_q_tab}d" &&
    # a whitespace path with a UTF-8 name keeps its key readable — the
    # sanitizer is for control bytes only, not for non-ASCII letters
    printf '%s' "$_out" |
    grep -qF "kv-bad: $_s3/büro x classic .git (unprotected -- the mv .git arm) -- no command for this path" &&
    ! printf '%s' "$_out" | grep -qF 'b??ro' &&
    ! printf '%s' "$_out" | grep -qF "adopt $_s3/a;b" &&
    ! printf '%s' "$_out" | grep -qF "adopt $_s3/sub dir/p" &&
    printf '%s' "$_out" |
    grep -qF 'root itself, dot-dot or dot segment, whitespace, glob character, doubled' &&
    printf '%s' "$_out" | grep -qF 'move or rename the folder, then adopt it'; then
    pass "rows: gate-refused paths get no command, metacharacter paths a quoted one, control bytes never render (#765 a S3, b F1; #798 C3)"
else
    fail "rows: paste-safety arms (rc=$_rc out=$_out)"
fi

# _gp_persist_storage carries the value through the environment: a
# backslash in the storage path survives byte-for-byte (#765 a S2 —
# `awk -v` turned `\n` into a real newline).
_s2v='/home/some-user-max-mustermann/a\nb\\c'
printf 'DEFAULT_USER=%s\nGITDIR_STORAGE=/old\n' "$(id -un)" >"$WORK/ic-s2"
# GP_INSTALL_CONF names the SCRATCH conf: without it the function aims
# at the real /etc install.conf (a root suite user would write it).
_out=$(
    GP_INSTALL_CONF="$WORK/ic-s2" \
        sh -c '. "$1"; ui_error() { echo "error: $*" >&2; }; _gp_persist_storage "$3"; sed -n "s/^GITDIR_STORAGE=//p" "$2"' \
        _ "$CORE" "$WORK/ic-s2" "$_s2v" 2>&1
) || _out="(persist failed)"
if [ "$_out" = "$_s2v" ] && [ "$(grep -c '^GITDIR_STORAGE=' "$WORK/ic-s2")" = 1 ]; then
    pass "persist: a backslash in the storage path round-trips, one line (#765 a S2)"
else
    fail "persist: backslash arm (got [$_out])"
fi

# a trailing-slash GITDIR_STORAGE is the same storage (#765 a M2): the
# path is normalized once in _gp_storage, so classification, the
# reference list and the orphan pass agree — and the pre-existing nail
# gate recognizes the pointer again (same class). Every call UNSETS the
# GP_STORAGE seam first: _core_run always exports it, and the seam
# answers before the conf is ever read (the pin was vacuous until
# sabotage w06 showed it).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s/\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$WORK/ic-slash"
printf '%s\n' "$WORK/roots/r5" >"$CONF"
_m2_ok=0
_out=$(_core_run 'unset GP_STORAGE; GP_INSTALL_CONF="$WORK/ic-slash" _gp_storage')
if [ "$_out" = "$WORK/storage" ]; then
    _rc=0
    _out=$(_core_run 'unset GP_STORAGE; GP_INSTALL_CONF="$WORK/ic-slash" git_protection_cli status') || _rc=$?
    if printf '%s' "$_out" | grep -qF "kv-ok: $WORK/roots/r5/n1 pointer + nailed" &&
        ! printf '%s' "$_out" | grep -qE "storage/?(n1|u1|n1wt)\.git unreferenced"; then
        _m2_ok=1
        _rc=0
        _core_run 'unset GP_STORAGE; GP_INSTALL_CONF="$WORK/ic-slash" _gp_nail_one "$WORK/roots/r5/u1" "$WORK/storage/u1.git"' >/dev/null ||
            _rc=$?
        if [ "$_rc" != 0 ] || [ ! -e "$WORK/roots/r5/u1/.git.nailed" ]; then
            _m2_ok=0
            _out="nail rc=$_rc under the trailing-slash storage"
        fi
    fi
fi
if [ "$_m2_ok" = 1 ]; then
    pass "storage: a trailing slash is normalized — classification, orphans and nail agree (#765 a M2)"
else
    fail "storage: trailing-slash arm (out=$_out)"
fi
printf '%s\n' "$WORK/roots/r6" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"

# --- 9. revert --------------------------------------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"
# foreign pointer: not ours, skipped.
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/foreign"')
if printf '%s' "$_out" | grep -qF 'outside storage (not ours)'; then
    pass "revert: foreign pointer skipped"
else
    fail "revert: foreign arm (out=$_out)"
fi

# #853 doctrine twin at the revert leg (#971 a B1): a MIGRATED
# submodule registration is never MOVED — the direct `revert <path>`
# call must skip with the doctrine line and leave the module gitdir in
# the storage (the sweep never feeds a submodule-reg row here; the
# direct call is the leg the doctrine was missing — without the arm
# the mv displaces the module gitdir and this pin reds on
# moved=y + missing skip line).
mkdir -p "$WORK/storage/revsub.git/modules/mod1"
_mkrepo "$WORK/roots/r1/revsub"
rm -rf "${WORK:?}/roots/r1/revsub/.git"
printf 'gitdir: %s\n' "$WORK/storage/revsub.git/modules/mod1" >"$WORK/roots/r1/revsub/.git"
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/revsub"') || _rc=$?
_gp971_moved=$([ -d "$WORK/roots/r1/revsub/.git" ] && [ ! -L "$WORK/roots/r1/revsub/.git" ] && echo y || echo n)
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'skip: submodule registration' &&
    [ -d "$WORK/storage/revsub.git/modules/mod1" ] &&
    [ -f "$WORK/roots/r1/revsub/.git" ]; then
    pass "revert: submodule registration skipped, module gitdir stays (#853 doctrine, #971 a B1)"
else
    fail "revert: submodule leg (rc=$_rc out=$_out moved=$_gp971_moved)"
fi

# happy revert: pointer + kit-owned target → classic layout back.
# The revert's perm walk must re-grant a stripped dir (#852 wiring):
# strip refs/heads in the storage gitdir before the move back — the
# migrate heal had already armed it, so nothing but the revert's own
# walk can restore the setgid shape.
_gp1store=$(sed -n 's/^gitdir: //p' "$WORK/roots/r1/proj1/.git")
# guarded: an empty read (a non-pointer .git after a pin reorder) fails
# the pin HERE, by design — the degenerate alternative was
# `chmod 755 /refs/heads` aborting the whole set -e suite (#885 a Q5),
# and a silent skip would false-pass: revert_one returns rc 0 on a
# non-pointer .git ("skip: no pointer file") and the chattr grep passes
# on a stale accumulating log (#885 b R2), so the explicit fail is the
# only enforced loud path.
if [ -n "$_gp1store" ]; then
    chmod 755 "$_gp1store/refs/heads"
else
    fail "revert fixture: the pointer read came back empty — the strip precondition is unapplyable (#885 b R2)"
fi
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/proj1"') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r1/proj1/.git" ] &&
    grep -qF 'chattr -i' "$GP_STUB_LOG" &&
    [ "$(stat -c %A "$WORK/roots/r1/proj1/.git/refs/heads")" = "drwxrwsr-x" ] &&
    git -C "$WORK/roots/r1/proj1" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "revert: happy path — chattr -i, pointer out, gitdir back, perm walk re-granted (#852)"
else
    fail "revert: happy leg (rc=$_rc heads=$(stat -c %A "$WORK/roots/r1/proj1/.git/refs/heads" 2>/dev/null) out=$_out)"
fi

# #820 G7 revert twin: the space-bearing worktree path follows the
# gitdir back — the same word-split mechanism at the second repair
# site (the migrate twin pins the first).
_mkrepo "$WORK/roots/r1/rvtsp"
git -C "$WORK/roots/r1/rvtsp" worktree add -b rv-side "$WORK/roots/r1/rv side" -q 2>/dev/null ||
    git -C "$WORK/roots/r1/rvtsp" worktree add -q -b rv-side "$WORK/roots/r1/rv side"
_core_run '_gp_migrate_one "$WORK/roots/r1/rvtsp" yes' >/dev/null
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/rvtsp"') || _rc=$?
_rvptr=$(cat "$WORK/roots/r1/rv side/.git" 2>/dev/null)
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r1/rvtsp/.git" ] &&
    printf '%s' "$_rvptr" | grep -qF "$WORK/roots/r1/rvtsp/.git/worktrees/" &&
    ! printf '%s' "$_out" | grep -qF 'worktree repair failed'; then
    pass "revert: space-bearing worktree path repairs back to the classic gitdir (#820 G7)"
else
    fail "revert: space worktree repair (rc=$_rc ptr=$_rvptr out=$_out)"
fi

# target missing: loud error.
mkdir -p "$WORK/roots/r1/missing"
printf 'gitdir: %s\n' "$WORK/storage/vanished.git" >"$WORK/roots/r1/missing/.git"
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/missing"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'pointer target missing'; then
    pass "revert: vanished target is a loud error"
else
    fail "revert: missing-target arm (rc=$_rc out=$_out)"
fi

# #818 a G4: the rm→mv plant window, two deterministic stub legs (the
# real window is sub-second).
#   (1) PRE-CLEAR leg — a directory takes the .git name between the
#       pointer gates and the chattr (the chattr stub plants): revert
#       must CLEAR the plant, land the gitdir flat, and stay rc 0 (the
#       old code nested ours inside the plant with rc 0 and only the
#       generic trailing status warn);
#   (2) POST-MOVE leg — the plant lands between rm and mv (the rm stub
#       plants): the mv nests ours inside with rc 0, and the post-move
#       shape check must catch it LOUD (rc 1, the sharp message) with
#       the evidence left for manual recovery.
_mkrepo "$WORK/roots/r1/g4a"
_core_run '_gp_migrate_one "$WORK/roots/r1/g4a" yes' >/dev/null
mkdir -p "$WORK/g4bin1"
cat >"$WORK/g4bin1/chattr" <<'EOF'
#!/bin/sh
printf 'chattr %s\n' "$*" >>"${GP_STUB_LOG:?}"
rm -f "$2.nailed"
rm -f "$2"
mkdir -p "$2"
printf 'plant\n' >"$2/plant-junk"
exit 0
EOF
chmod 755 "$WORK/g4bin1/chattr"
_rc=0
_out=$(PATH="$WORK/g4bin1:$WORK/bin:/usr/bin:/bin" _core_run \
    'PATH="$WORK/g4bin1:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_revert_one "$WORK/roots/r1/g4a"') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ -f "$WORK/roots/r1/g4a/.git/HEAD" ] &&
    [ ! -e "$WORK/roots/r1/g4a/.git/plant-junk" ] &&
    git -C "$WORK/roots/r1/g4a" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "revert: a directory planted at .git is cleared, the gitdir lands flat, rc 0 (#818 a G4)"
else
    fail "revert: pre-clear leg (rc=$_rc head=$([ -e "$WORK/roots/r1/g4a/.git/HEAD" ] && echo y || echo n) out=$_out) (#818 a G4)"
fi

_mkrepo "$WORK/roots/r1/g4b"
_core_run '_gp_migrate_one "$WORK/roots/r1/g4b" yes' >/dev/null
mkdir -p "$WORK/g4bin2"
cat >"$WORK/g4bin2/rm" <<EOF
#!/bin/sh
if [ "\$1" = "-f" ] && [ "\$2" = "$WORK/roots/r1/g4b/.git" ]; then
    /bin/rm -f "\$2" && mkdir "\$2"
    exit \$?
fi
exec /bin/rm "\$@"
EOF
chmod 755 "$WORK/g4bin2/rm"
_rc=0
_out=$(PATH="$WORK/g4bin2:$WORK/bin:/usr/bin:/bin" _core_run \
    'PATH="$WORK/g4bin2:$WORK/bin:/usr/bin:/bin"; export PATH; _gp_revert_one "$WORK/roots/r1/g4b"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'not the moved-back gitdir' &&
    [ -d "$WORK/roots/r1/g4b/.git/g4b.git" ]; then
    pass "revert: a plant surviving into the mv nests ours with rc 0 — the shape check fails it loud (#818 a G4)"
else
    fail "revert: post-move leg (rc=$_rc nested=$([ -d "$WORK/roots/r1/g4b/.git/g4b.git" ] && echo y || echo n) out=$_out) (#818 a G4)"
fi

# --- 10. round-a security arms (#754 a) ---------------------------------------------

printf '%s\n' "$WORK/roots/r1" >"$CONF"

# A3: a planted `gitdir: <storage-root>` pointer is foreign, unsealable
# and unrevertable — the equality arm is gone.
mkdir -p "$WORK/roots/r1/rootptr"
printf 'gitdir: %s\n' "$WORK/storage" >"$WORK/roots/r1/rootptr/.git"
_out=$(_core_run '_gp_projects')
if printf '%s' "$_out" | grep -qxF "foreign-pointer $WORK/roots/r1/rootptr"; then
    pass "security A3: the storage root itself classifies foreign-pointer"
else
    fail "security A3: classification (out=$(printf '%s' "$_out" | tr '\n' ';'))"
fi
_rc=0
_out=$(_core_run '_gp_nail_one "$WORK/roots/r1/rootptr" "$WORK/storage"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'does not point at a storage child'; then
    pass "security A3: nailing the storage root refused"
else
    fail "security A3: nail arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r1/rootptr"') || _rc=$?
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'outside storage (not ours)' &&
    [ -d "$WORK/storage" ] && [ -f "$WORK/roots/r1/rootptr/.git" ]; then
    pass "security A3: reverting a storage-root pointer skips (storage intact)"
else
    fail "security A3: revert arm (rc=$_rc out=$_out)"
fi

# A4: the trailing `/..` shape is refused by the FULL-path form gate.
_mkrepo "$WORK/roots/r1/dotdot"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/dotdot/.." yes') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'malformed project path' &&
    [ -d "$WORK/roots/r1/dotdot/.git" ]; then
    pass "security A4: adopt-shaped /.. path refused before any move"
else
    fail "security A4: /.. arm (rc=$_rc out=$_out)"
fi

# A4c (#966 G4): trailing "/" and "/." spellings normalize BEFORE the
# parent derivation — raw, `${p%/*}` derived the PROJECT as its own
# parent and `adopt <agent-home>/proj/` gated `$HOME/proj` while the
# rc-2 exact-match arm checks `$HOME`: a tab-completed slash bypassed
# the refusal. The run is WITHOUT GP_CONF_RELAX so the rc-2 arm is
# live, and no fixture is needed under the agent home — the parent
# gate precedes every existence check, nothing is created or touched.
if [ -n "${_ahome:-}" ]; then
    _out=$(
        GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$IC" \
            GP_ALLOW_NONROOT=1 sh -c '
            # ui stubs ride INSIDE the eval string (the sh -c child
            # inherits no suite functions): migrate renders its refusal
            # through ui_error, and the pin greps that row.
            ui_detail() { echo "detail: $*"; }
            ui_warn() { echo "warn: $*"; }
            ui_error() { echo "error: $*" >&2; }
            ui_kv() { echo "kv: $1 $2"; }
            ui_section() { echo "section: $*"; }
            . "$1"
            _gp_migrate_one "$2/proj/" yes
            echo "slash_rc=$?"
            _gp_migrate_one "$2/proj/." yes
            echo "dot_rc=$?"
        ' _ "$CORE" "$_ahome" 2>&1
    )
    if printf '%s' "$_out" | grep -qF 'project parent refused' &&
        printf '%s' "$_out" | grep -qF 'slash_rc=1' &&
        printf '%s' "$_out" | grep -qF 'dot_rc=1'; then
        pass "security A4c: adopt-shaped x/ and x/. operands take the true parent gate (#966 G4)"
    else
        fail "security A4c: trailing-slash parent arm (out=$_out)"
    fi
else
    echo "  SKIP  A4c needs a resolvable home (getent found none for $(id -un))"
fi
# The positive twin: a trailing slash on an ALLOWED tree still
# migrates — the normalization must not break legit slashy operands.
_mkrepo "$WORK/roots/r1/slashy"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/slashy/" yes') || _rc=$?
if [ "$_rc" = 0 ] && [ -f "$WORK/roots/r1/slashy/.git" ] &&
    [ -d "$WORK/storage/slashy.git" ] &&
    printf '%s' "$_out" | grep -qF "migrated: $WORK/roots/r1/slashy -> "; then
    pass "security A4c: a trailing slash on an allowed tree still migrates (#966 G4)"
else
    fail "security A4c: allowed slashy arm (rc=$_rc out=$_out)"
fi

# A4b (#793): a bare "/" passes the absolute gate and no form arm
# matches a lone slash — the gate refuses it with the sibling
# _gp_root_ok disposition (rc 3, the out-of-scope system root; "/"
# is absolute and not malformed), and migrate/revert render their
# own arm for it instead of the form enumeration ("/" has no parent
# for the parent-gate message, and the old revert path let it reach
# the pointer probes). Sabotage the gate line or a caller's 3-arm
# and these red through rc (pform) and message (migrate/revert).
_rc=0
_out=$(_core_run '_gp_pform_ok /') || _rc=$?
if [ "$_rc" = 3 ]; then
    pass "security A4b: pform gate refuses the bare / root (rc 3, #793)"
else
    fail "security A4b: pform bare-/ arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_pform_ok "$WORK/roots/r1"') || _rc=$?
if [ "$_rc" = 0 ]; then
    pass "security A4b: pform gate keeps passing a normal absolute path"
else
    fail "security A4b: pform normal-path arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_migrate_one / yes') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'the whole filesystem is out of scope'; then
    pass "security A4b: migrate / names the out-of-scope cause (#793)"
else
    fail "security A4b: migrate / arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_revert_one /') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'the whole filesystem is out of scope'; then
    pass "security A4b: revert / refused before the pointer probes (#793)"
else
    fail "security A4b: revert / arm (rc=$_rc out=$_out)"
fi

# A4c (#794): a bare "/" storage root passes the absolute gate and no
# form arm matches a lone slash — the same class A4b closed for the
# project path, at the use-time storage gate: membership compares
# would degenerate to /* and migrate's mv destination would land at
# the filesystem root. Refused rc 1 (every consumer renders the class-
# enumerating sanity message — migrate pinned below, nail/revert in
# the #798 C2 block, reheal's pin extended in place); the negative arm
# keeps a real
# storage passing, and migrate must refuse BEFORE any move.
_rc=0
_out=$(_core_run '_gp_storage_sane /') || _rc=$?
if [ "$_rc" = 1 ]; then
    pass "security A4c: storage sanity gate refuses the bare / root (#794)"
else
    fail "security A4c: storage bare-/ arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_storage_sane "$WORK/storage"') || _rc=$?
if [ "$_rc" = 0 ]; then
    pass "security A4c: storage sanity gate keeps passing the real scratch storage"
else
    fail "security A4c: storage normal-path arm (rc=$_rc out=$_out)"
fi
_mkrepo "$WORK/roots/r1/rootstor"
# c-a-C1 (#796 a C1): root-guarded fixture — with the bare-/ arm
# neutralized (the sabotage window) a root-run migrate leg would mv
# a gitdir to the filesystem root, outside every sanctioned prefix
# (tests/AGENTS.md). Unit suites are user-run by policy; the skip is
# disclosed, never hidden (the test-ddev-as-opencode.sh c-L3 shape).
if [ "$(id -u)" = "0" ]; then
    echo "  note: A4c migrate pin skipped under root (a neutralized gate would write outside scratch)"
else
    _rc=0
    _out=$(_core_run 'GP_STORAGE=/ _gp_migrate_one "$WORK/roots/r1/rootstor" yes') || _rc=$?
    if [ "$_rc" = 1 ] &&
        printf '%s' "$_out" | grep -qF 'use-time sanity check (non-absolute, bare /,' &&
        printf '%s' "$_out" | grep -qF 'dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?' &&
        [ -d "$WORK/roots/r1/rootstor/.git" ]; then
        pass "security A4c: migrate with a / storage refused before any move (#794)"
    else
        fail "security A4c: migrate /-storage arm (rc=$_rc out=$_out)"
    fi
fi

# A4d (#802): the reachable /. spellings (mid /./, trailing /.) pass
# the absolute gate and no pre-#802 form arm matched them — the same
# spellings _gp_root_ok/_gp_pform_ok refuse at init/report time, so
# use-time was WEAKER than init rigor: a storage re-derived with a
# dot component between runs passed every use-time gate while the
# membership compares "$stor"/* then never matched the real pointer
# paths (every project classified foreign). The ./* arm rides along
# for family parity (unreachable behind the absolute gate — the
# wrapper sibling's note). Refused rc 1 with the class-enumerating
# sanity message (the direct sane-gate arms below; MIGRATE never
# reaches the gate with a trailing /. spelling any more — the #996 G4
# reader strip normalizes it first, the flipped arm below pins that).
_rc=0
_out=$(_core_run '_gp_storage_sane "$WORK/storage/."') || _rc=$?
if [ "$_rc" = 1 ]; then
    pass "security A4d: storage sanity gate refuses the trailing /. spelling (#802)"
else
    fail "security A4d: storage trailing-/. arm (rc=$_rc out=$_out)"
fi
_rc=0
_out=$(_core_run '_gp_storage_sane "$WORK/./storage"') || _rc=$?
if [ "$_rc" = 1 ]; then
    pass "security A4d: storage sanity gate refuses the mid-path /./ spelling (#802)"
else
    fail "security A4d: storage mid-/. arm (rc=$_rc out=$_out)"
fi
_mkrepo "$WORK/roots/r1/dotstor"
# #996 G4 flipped this arm's contract: the _gp_storage reader strips
# the trailing /. spelling BEFORE use-time, so migrate acts on the
# canonical bytes and lands the gitdir in the ONE storage (the old
# #802 refusal split the seam spellings into a foreign root the
# membership compares never matched). The sane gate still refuses the
# MID /./ spelling (unstrippable) — pinned above — and the pointer
# must name the STRIPPED storage path, proving no dot bytes survive.
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/storage/." _gp_migrate_one "$WORK/roots/r1/dotstor" yes') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ -f "$WORK/roots/r1/dotstor/.git" ] &&
    [ "$(cat "$WORK/roots/r1/dotstor/.git")" = "gitdir: $WORK/storage/dotstor.git" ]; then
    pass "security A4d: a x/. storage seam normalizes into the canonical storage (#996 G4)"
else
    fail "security A4d: migrate /.-storage arm (rc=$_rc out=$_out)"
fi

# A5: a symlinked storage is refused at use time (migrate leg).
_mkrepo "$WORK/roots/r1/symstor"
rm -rf "${WORK:?}/storage-sym"
ln -s "$WORK/storage" "$WORK/storage-sym"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/storage-sym" _gp_migrate_one "$WORK/roots/r1/symstor" yes') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'use-time sanity check' &&
    [ -d "$WORK/roots/r1/symstor/.git" ]; then
    pass "security A5: symlinked storage refused at use time"
else
    fail "security A5: symstor arm (rc=$_rc out=$_out)"
fi

# A6: revert requires a dev-owned target — a planted, runner-foreign
# gitdir (root-owned here: the runner cannot own it) is skipped. The
# foreign owner rides a SCRATCH install.conf (an env assignment prefix
# never reaches _gp_var's conf read).
mkdir -p "$WORK/roots/r1/plant" "$WORK/storage/evil.git"
printf 'gitdir: %s\n' "$WORK/storage/evil.git" >"$WORK/roots/r1/plant/.git"
printf 'HEAD' >"$WORK/storage/evil.git/HEAD"
printf 'DEFAULT_USER=root\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/ic-a6"
_rc=0
_out=$(_core_run 'GP_INSTALL_CONF="$WORK/ic-a6" _gp_revert_one "$WORK/roots/r1/plant"') || _rc=$?
if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'gitdir not dev-owned' &&
    [ -d "$WORK/storage/evil.git" ]; then
    pass "security A6: non-dev-owned storage entry is not reverted"
else
    fail "security A6: plant arm (rc=$_rc out=$_out)"
fi

# B4: linked worktrees survive revert --all (the registration is never
# moved; the main project's repair leg fixes the worktree pointer).
# Fresh root r3 so leftover section-5 fixtures cannot pollute the sweep.
mkdir -p "$WORK/roots/r3"
printf '%s\n' "$WORK/roots/r3" >"$CONF"
_mkrepo "$WORK/roots/r3/wtrt"
git -C "$WORK/roots/r3/wtrt" worktree add "$WORK/roots/r3/wtrt-side" -q 2>/dev/null ||
    git -C "$WORK/roots/r3/wtrt" worktree add -q "$WORK/roots/r3/wtrt-side"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r3/wtrt" yes') || _rc=$?
if [ "$_rc" = 0 ]; then
    # the worktree path ITSELF is a skip while adopted (the B4 guard).
    _rc=0
    _out=$(_core_run '_gp_revert_one "$WORK/roots/r3/wtrt-side"') || _rc=$?
    if [ "$_rc" = 0 ] && printf '%s' "$_out" | grep -qF 'worktree registration'; then
        pass "security B4: the worktree registration itself is never reverted"
    else
        fail "security B4: wt-path arm (rc=$_rc out=$_out)"
    fi
    _rc2=0
    _out2=$(_core_run '_gp_revert_all') || _rc2=$?
    if [ "$_rc2" = 0 ] && [ -d "$WORK/roots/r3/wtrt/.git" ] &&
        [ -f "$WORK/roots/r3/wtrt-side/.git" ] &&
        git -C "$WORK/roots/r3/wtrt-side" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
        pass "security B4: revert --all leaves linked worktrees working"
    else
        fail "security B4: revert roundtrip (rc=$_rc2 wtptr=$(cat "$WORK/roots/r3/wtrt-side/.git" 2>/dev/null))"
    fi
else
    fail "security B4: migrate leg failed (rc=$_rc out=$_out)"
fi
printf '%s\n' "$WORK/roots/r1" >"$CONF"

# C1 (with the A9 trigger): a heal chown failure rolls the migration
# back — the caller's rollback arm is LIVE. The bad group rides a
# scratch install.conf (env prefixes never reach _gp_var's conf read);
# the conf agent user is unresolvable so the live-wins probe cannot
# rescue (#932 G3) — a nonexistent group alone no longer breaks the
# migrate, the parity resolves past it.
_mkrepo "$WORK/roots/r1/badgrp"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=zzz-c1-nobody\nOPENCODE_GROUP=no-such-group-xyz\n' \
    "$(id -un)" >"$WORK/ic-c1"
_rc=0
_out=$(_core_run 'GP_INSTALL_CONF="$WORK/ic-c1" _gp_migrate_one "$WORK/roots/r1/badgrp" yes') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'chown -R failed' &&
    printf '%s' "$_out" | grep -qF 'birth-net walk incomplete' &&
    printf '%s' "$_out" | grep -qF 'rolling back' &&
    [ -d "$WORK/roots/r1/badgrp/.git" ] &&
    git -C "$WORK/roots/r1/badgrp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "security C1/A9: heal chown failure rolls back loudly"
else
    fail "security C1: badgroup arm (rc=$_rc out=$_out)"
fi

# B2: off with an unresolvable storage over existing pointers refuses
# and keeps the marker (GP_STORAGE unset so the conf's "none" governs).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_off') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage is not resolvable' &&
    [ "$(sed -n 's/^GITDIR_STORAGE=//p' "$IC")" = "none" ]; then
    pass "security B2: off refuses over orphan-able pointers, keeps the config"
else
    fail "security B2: off-honesty arm (rc=$_rc out=$_out)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"

# b A1 (PR #785 round b): the conf extraction strips quotes — a
# hand-quoted DEFAULT_USER would otherwise fail every dev-owner gate
# (silent storage-reheal skips, wrong-reason nail refusals), the same
# class the wave fixed at doctor's owner leg.
printf 'DEFAULT_USER="%s"\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$WORK/ic-quoted"
_out=$(_core_run 'GP_INSTALL_CONF="$WORK/ic-quoted" _gp_var DEFAULT_USER' || true)
if [ "$_out" = "$(id -un)" ]; then
    pass "conf extraction: a quoted DEFAULT_USER reads back stripped (#785 b A1)"
else
    fail "conf extraction: quoted conf value not stripped (got: $_out) (#785 b A1)"
fi

# C5: a getent-failing agent user still refuses the literal agent-home
# root (the bounded degradation the finding names) — scratch conf with
# a NONEXISTENT agent user so getent itself fails.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=no-such-agent-xyz\n' "$(id -un)" >"$WORK/ic-c5"
printf '%s\n' "/home/no-such-agent-xyz" >"$CONF"
_out=$(
    GP_STORAGE="$WORK/storage" GP_CONF="$CONF" GP_INSTALL_CONF="$WORK/ic-c5" sh -c '
        . "$1"
        _gp_root_ok "/home/no-such-agent-xyz"
        echo "rc=$?"
    ' _ "$CORE" 2>&1
)
if printf '%s' "$_out" | grep -qF 'rc=2'; then
    pass "security C5: literal agent-home arm covers a getent failure"
else
    fail "security C5: getent-failure arm (out=$_out)"
fi

# --- 10b. round-b arms (#754 b) ------------------------------------------------------

# D1: the nail sweep never seals a worktree registration (a sealed
# pointer would block the main project's repair leg) — run the REAL
# sweep over a migrated project with a linked worktree.
mkdir -p "$WORK/roots/r4"
printf '%s\n' "$WORK/roots/r4" >"$CONF"
_mkrepo "$WORK/roots/r4/d1p"
git -C "$WORK/roots/r4/d1p" worktree add "$WORK/roots/r4/d1w" -q 2>/dev/null ||
    git -C "$WORK/roots/r4/d1p" worktree add -q "$WORK/roots/r4/d1w"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r4/d1p" yes') || _rc=$?
_rc2=0
_out2=$(_core_run '_git_protection_nail') || _rc2=$?
if [ "$_rc" = 0 ] && [ "$_rc2" = 0 ] &&
    [ ! -e "$WORK/roots/r4/d1w/.git.nailed" ] &&
    [ -e "$WORK/roots/r4/d1p/.git.nailed" ]; then
    pass "security D1: the nail sweep seals the main pointer, never the worktree's"
else
    fail "security D1: nail-sweep arm (rc=$_rc rc2=$_rc2 out=$_out2)"
fi
_out=$(_core_run '_gp_projects')
if printf '%s' "$_out" | grep -qxF "worktree-reg $WORK/roots/r4/d1w" &&
    ! printf '%s' "$_out" | grep -qxE "(nailed|unnailed) $WORK/roots/r4/d1w"; then
    pass "security D1/D3: a migrated worktree classifies worktree-reg (not actionable)"
else
    fail "security D1/D3: classification (out=$(printf '%s' "$_out" | tr '\n' ';'))"
fi
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 0 ]; then
    pass "security D3: status rc 0 with a nailed main + worktree-reg rows only"
else
    fail "security D3: status rc (rc=$_rc out=$_out)"
fi
# and off succeeds end-to-end (no skip-refusal over the worktree row):
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_off') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r4/d1p/.git" ] &&
    git -C "$WORK/roots/r4/d1w" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "security D1/D2: off succeeds over a worktree host (no forced re-run)"
else
    fail "security D1/D2: off arm (rc=$_rc out=$_out)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
printf '%s\n' "$WORK/roots/r1" >"$CONF"

# D7: a storage whose OWN path contains a "worktrees" component does
# not swallow its main gitdirs — classification keys on the
# .git/worktrees/ shape, not the bare component.
rm -rf "${WORK:?}/wtcomp"
mkdir -p "$WORK/wtcomp"
_mkrepo "$WORK/roots/r1/wtc"
mv "$WORK/roots/r1/wtc/.git" "$WORK/wtcomp/wtc.git"
printf 'gitdir: %s\n' "$WORK/wtcomp/wtc.git" >"$WORK/roots/r1/wtc/.git"
_out=$(_core_run 'GP_STORAGE="$WORK/wtcomp" _gp_projects')
if printf '%s' "$_out" | grep -qxF "unnailed $WORK/roots/r1/wtc" &&
    ! printf '%s' "$_out" | grep -qxF "worktree-reg $WORK/roots/r1/wtc"; then
    pass "security D7: a worktrees-named storage keeps classifying its mains"
else
    fail "security D7: wtcomp classification (out=$(printf '%s' "$_out" | tr '\n' ';'))"
fi
# direct nail call on a worktree registration is refused (D1 belt).
_rc=0
_out=$(_core_run '_gp_nail_one "$WORK/roots/r4/d1w" "$WORK/storage/d1p.git/worktrees/d1w"') || _rc=$?
if [ "$_rc" = 1 ] && printf '%s' "$_out" | grep -qF 'worktree registration'; then
    pass "security D1: direct nail of a worktree registration refused"
else
    fail "security D1: nail belt (rc=$_rc out=$_out)"
fi

# --- 10c. the #853 submodule arms ------------------------------------------
# A checked-out submodule's .git is a regular FILE targeting the
# parent's .git/modules/<name> (git's own spelling is RELATIVE), plus
# a relative core.worktree inside the module gitdir. The mv arm moves
# .git/modules with the gitdir; without a rewrite the gitfile dangles
# and git status dies at verify — the parent rolls back and stays
# classic while nested repos inside it already migrated (the #853
# mixed state; plain nested checkouts are unaffected, proven by the
# arms above and the maintainer's minimal repro).
mkdir -p "$WORK/roots/r8" "$WORK/srcs"
printf '%s\n' "$WORK/roots/r8" >"$CONF"
_mksub() { # <parent> <submodule-relpath> <src-repo>
    mkdir -p "$1/$(dirname "$2")"
    git -C "$1" init -q
    _mkrepo "$3"
    # file:// forces the pack transport: a plain local path would
    # hardlink the objects into the module gitdir (git's local clone
    # transport) and trip the storage heal's hardlink census by design
    # (#1171) — the fixtures must carry clean gitdirs.
    git -C "$1" -c protocol.file.allow=always -c user.email=t@e.st \
        -c user.name=t submodule add -q "file://$3" "$2"
    git -C "$1" -c user.email=t@e.st -c user.name=t commit -qm submod
}
_mksub "$WORK/roots/r8/sp" vendor/pkg "$WORK/srcs/pkg1"

# the #853 core: migrate a submodule project green, the gitfile
# re-pointed, core.worktree absolutized, git fully functional.
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/sp" yes') || _rc=$?
_sp_ptr=$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null)
_sp_wt=$(_core_run 'git config --file "$WORK/storage/sp.git/modules/vendor/pkg/config" --get core.worktree')
if [ "$_rc" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/sp/.git" 2>/dev/null)" = "gitdir: $WORK/storage/sp.git" ] &&
    [ "$_sp_ptr" = "gitdir: $WORK/storage/sp.git/modules/vendor/pkg" ] &&
    [ "$_sp_wt" = "$WORK/roots/r8/sp/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null submodule status >/dev/null 2>&1 &&
    [ "$(stat -c '%a' "$WORK/roots/r8/sp/vendor/pkg/.git")" = 664 ] &&
    [ -z "$(ls "$WORK/roots/r8/sp/vendor/pkg/".git.opk* 2>/dev/null || true)" ]; then
    pass "#853: migrate a submodule project — gitfile re-pointed, core.worktree absolutized, git green"
else
    fail "#853: migrate arm (rc=$_rc ptr=$_sp_ptr wt=$_sp_wt out=$_out)"
fi

# the #853 mixed state: a fresh parent whose nested real repo
# migrated FIRST (its pointer file sits in the tree) AND a submodule
# — the parent still migrates green.
_mksub "$WORK/roots/r8/mx" vendor/pkg "$WORK/srcs/pkg-mx"
_mkrepo "$WORK/roots/r8/mx/sub"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/mx/sub" yes') || _rc=$?
_rc2=0
_out2=$(_core_run '_gp_migrate_one "$WORK/roots/r8/mx" yes') || _rc2=$?
if [ "$_rc" = 0 ] && [ "$_rc2" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/mx/.git" 2>/dev/null)" = "gitdir: $WORK/storage/mx.git" ] &&
    [ "$(cat "$WORK/roots/r8/mx/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/storage/mx.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/mx" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "#853: the mixed state clears — nested-pointer-in-tree + submodule parent migrates"
else
    fail "#853: mixed-state arm (rc=$_rc rc2=$_rc2 out2=$_out2)"
fi

# the nested-checkout control (the maintainer's minimal repro shape):
# a parent with a plain nested CLASSIC .git dir, PARENT migrated
# first — the nested .git moves as project data, the parent's verify
# runs over it green, and the nested project migrates afterwards.
# Pins that plain nesting is not the #853 trigger.
_mkrepo "$WORK/roots/r8/pfn"
_mkrepo "$WORK/roots/r8/pfn/sub"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/pfn" yes') || _rc=$?
_rc2=0
_out2=$(_core_run '_gp_migrate_one "$WORK/roots/r8/pfn/sub" yes') || _rc2=$?
if [ "$_rc" = 0 ] && [ "$_rc2" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/pfn/.git" 2>/dev/null)" = "gitdir: $WORK/storage/pfn.git" ] &&
    [ "$(cat "$WORK/roots/r8/pfn/sub/.git" 2>/dev/null)" = "gitdir: $WORK/storage/pfn-sub.git" ] &&
    git -C "$WORK/roots/r8/pfn" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "#853 control: parent-first over a plain nested classic .git stays green (nesting is not the trigger)"
else
    fail "#853 control: parent-first nested leg (rc=$_rc rc2=$_rc2 out=$_out)"
fi

# revert: the gitfile follows the gitdir back, the classic tree works.
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r8/sp"') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r8/sp/.git" ] &&
    [ "$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/roots/r8/sp/.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null submodule status >/dev/null 2>&1; then
    pass "#853: revert re-points the submodule gitfile back — classic layout fully green"
else
    fail "#853: revert leg (rc=$_rc out=$_out ptr=$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null))"
fi

# D1 twin: a submodule gitfile classifies submodule-reg — never
# sealed by the nail sweep, never an actionable row.
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/sp" yes') || _rc=$?
_rc2=0
_out2=$(_core_run '_git_protection_nail') || _rc2=$?
_out3=$(_core_run '_gp_projects')
if [ "$_rc" = 0 ] && [ "$_rc2" = 0 ] &&
    [ ! -e "$WORK/roots/r8/sp/vendor/pkg/.git.nailed" ] &&
    [ -e "$WORK/roots/r8/sp/.git.nailed" ] &&
    printf '%s' "$_out3" | grep -qxF "submodule-reg $WORK/roots/r8/sp/vendor/pkg" &&
    ! printf '%s' "$_out3" | grep -qxE "(nailed|unnailed) $WORK/roots/r8/sp/vendor/pkg"; then
    pass "#853 D1 twin: the nail sweep never seals a submodule gitfile, submodule-reg row"
else
    fail "#853 D1 twin (rc=$_rc rc2=$_rc2 out2=$_out2 out3=$(printf '%s' "$_out3" | tr '\n' ';'))"
fi
_rc=0
_out=$(_core_run 'git_protection_cli status') || _rc=$?
if [ "$_rc" = 0 ]; then
    pass "#853 D3 twin: status rc 0 with a nailed main + submodule-reg rows"
else
    fail "#853 D3 twin (rc=$_rc out=$_out)"
fi

# the docs claim "git submodule update keeps working" carries its pin:
# update --init runs against the STORAGE gitdir (resolved through the
# project's pointer) and leaves the gitfile on the kit spelling — and
# git re-relativizes core.worktree to the storage anchor, which the
# revert arm absolutizes back.
_rc=0
_out=$(_core_run 'git -C "$WORK/roots/r8/sp" -c protocol.file.allow=always submodule update --init') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/storage/sp.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "#853: git submodule update --init works on the migrated layout"
else
    fail "#853: submodule update leg (rc=$_rc out=$_out)"
fi

# round-a Q1: the docs claim "developer-side commits inside a
# submodule keep working" carries its pin: the commit runs AS THE
# OWNER — the module gitdir's refs/index legs (dev-dropped git,
# group-writable refs) that parent-level status never exercises.
# Agent-side module commits fail by design since #906 (the module
# gitdir is pinned with no group write — classic-layout parity, the
# docs' friction list names the cost).
printf 'module-change\n' >>"$WORK/roots/r8/sp/vendor/pkg/file.txt"
_rc=0
_out=$(_core_run 'git -C "$WORK/roots/r8/sp/vendor/pkg" -c user.email=t@e.st -c user.name=t commit -qam c2') || _rc=$?
if [ "$_rc" = 0 ] &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain 2>/dev/null |
    grep -q '^ M vendor/pkg$'; then
    pass "#853 a Q1: a commit inside the submodule works (module gitdir legs)"
else
    fail "#853 a Q1 leg (rc=$_rc out=$_out)"
fi

# #906: the ADOPTION path delivers the same modules contract as the
# reheal sweep — the heal inside _gp_migrate_one pinned the module
# subtree tight (the Q1 commit above ran as the OWNER, so the git legs
# stay green; agent-side module commits carry the classic layout's
# accepted cost — the docs delta names it).
_ado906c=$(stat -c %a "$WORK/storage/sp.git/modules")
_ado906v=$(stat -c %a "$WORK/storage/sp.git/modules/vendor")
_ado906g=$(stat -c %a "$WORK/storage/sp.git/modules/vendor/pkg")
_ado906cfg=$(stat -c %a "$WORK/storage/sp.git/modules/vendor/pkg/config")
_ado906h=$(stat -c %a "$WORK/storage/sp.git/modules/vendor/pkg/hooks")
_ado906ok=1
case "$_ado906c" in
    1755 | 3755) ;;
    *) _ado906ok=0 ;;
esac
case "$_ado906v" in
    1755 | 3755) ;;
    *) _ado906ok=0 ;;
esac
case "$_ado906g" in
    1755 | 3755) ;;
    *) _ado906ok=0 ;;
esac
_ado906hok=0
case "$_ado906h" in
    755 | 2755) _ado906hok=1 ;;
esac
if [ "$_ado906ok" = 1 ] && [ "$_ado906cfg" = 644 ] && [ "$_ado906hok" = 1 ]; then
    pass "#906: adopt pins the module subtree tight (container + intermediates + gitdir + config/hooks)"
else
    fail "#906: adopt modules arm (cont=$_ado906c vnd=$_ado906v gd=$_ado906g cfg=$_ado906cfg hks=$_ado906h)"
fi

# round-a Q4: migrate through a symlink ALIAS (the operator's
# hand-spelled adopt path) — the walk root follows -H, both sides of
# the prefix match canonicalize, so the module gitfile follows.
_mksub "$WORK/roots/r8/real-sub" vendor/pkg "$WORK/srcs/pkg-real"
ln -s real-sub "$WORK/roots/r8/link-sub"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/link-sub" yes') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/link-sub/.git" 2>/dev/null)" = "gitdir: $WORK/storage/link-sub.git" ] &&
    [ "$(cat "$WORK/roots/r8/real-sub/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/storage/link-sub.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/link-sub" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "#853 a Q4: migrate through a symlink alias — the canonical match re-points the module gitfile"
else
    fail "#853 a Q4 leg (rc=$_rc out=$_out ptr=$(cat "$WORK/roots/r8/real-sub/vendor/pkg/.git" 2>/dev/null))"
fi

# round-a Q3: the rollback wiring pin — a DIRECT rollback over a
# migrated submodule project must walk the module gitfile back to the
# classic path (deleting the rollback call, or swapping its src/dst
# arguments, reddens here: the gitfile stays on the storage spelling
# and dangles against the restored .git).
_rc=0
_out=$(_core_run '_gp_rollback "$WORK/roots/r8/sp" "$WORK/storage/sp.git"') || _rc=$?
if [ "$_rc" = 0 ] && [ -d "$WORK/roots/r8/sp/.git" ] &&
    [ "$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/roots/r8/sp/.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/sp" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1; then
    pass "#853 a Q3: rollback walks the module gitfile back (the wiring pin)"
else
    fail "#853 a Q3 leg (rc=$_rc out=$_out ptr=$(cat "$WORK/roots/r8/sp/vendor/pkg/.git" 2>/dev/null))"
fi

# not-our-mess: a planted gitfile with a FOREIGN target is untouched.
mkdir -p "$WORK/roots/r8/sp/planted"
printf 'gitdir: /nonexistent-storage-elsewhere/modules/x\n' \
    >"$WORK/roots/r8/sp/planted/.git"
_rc=0
_out=$(_core_run '_gp_revert_one "$WORK/roots/r8/sp"') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(cat "$WORK/roots/r8/sp/planted/.git" 2>/dev/null)" = "gitdir: /nonexistent-storage-elsewhere/modules/x" ]; then
    pass "#853: a foreign-target gitfile is left exactly as is"
else
    fail "#853: foreign-gitfile leg (rc=$_rc content=$(cat "$WORK/roots/r8/sp/planted/.git" 2>/dev/null))"
fi

# fail loud (#853 diagnostics): a submodule whose module dir is GONE
# dangles by the developer's own hand — the migration rolls back AND
# the verify error now carries git's own stderr line (the issue's
# "does not name which path" complaint).
_mksub "$WORK/roots/r8/dang" vendor/pkg "$WORK/srcs/pkg2"
mv "${WORK:?}/roots/r8/dang/.git/modules/vendor/pkg" "${WORK:?}/srcs/pkg2-gone"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/dang" yes') || _rc=$?
if [ "$_rc" = 1 ] && [ -d "$WORK/roots/r8/dang/.git" ] &&
    printf '%s' "$_out" | grep -qF 'verify failed on' &&
    printf '%s' "$_out" | grep -qF 'gitfile does not point to a valid repository'; then
    pass "#853 diagnostics: a dangling module fails verify with git's own cause, rolled back"
else
    fail "#853 diagnostics arm (rc=$_rc out=$_out)"
fi

# A8 twin: the module walk refuses a newline-bearing path loud.
_mksub "$WORK/roots/r8/nl2" vendor/pkg "$WORK/srcs/pkg3"
_nl=$(printf '\nX')
_nl=${_nl%X}
mkdir -p "$WORK/roots/r8/nl2/dir$_nl"
printf 'gitdir: ../../.git/modules/vendor/pkg\n' >"$WORK/roots/r8/nl2/dir$_nl/.git"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/nl2" yes') || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'refusing a .git under a newline-bearing path' &&
    [ "$(cat "$WORK/roots/r8/nl2/vendor/pkg/.git" 2>/dev/null)" = "gitdir: $WORK/storage/nl2.git/modules/vendor/pkg" ] &&
    [ "$(cat "$WORK/roots/r8/nl2/dir$_nl/.git" 2>/dev/null)" = "gitdir: ../../.git/modules/vendor/pkg" ]; then
    pass "#853 A8 twin: the module walk refuses newline paths loud, the real module still follows"
else
    fail "#853 A8 arm (rc=$_rc out=$_out)"
fi

# B2 twin: off counts a submodule registration as an orphan-able
# pointer (storage unresolvable — the config is its only locator).
# round-a Q2 + round-b Q1: the twin sits on an ISOLATED root — a
# shared root's co-resident foreign-pointer rows keep the OLD grep
# counted and the arm green with the extension deleted
# (sabotage-proven round b). Here the registration is the ONLY
# counted row: with the extension deleted the count is zero, the
# refusal never fires, and the arm reds.
mkdir -p "$WORK/roots/r11/so1/vendor/x"
_mkrepo "$WORK/roots/r11/so1"
printf 'gitdir: %s/modules/vendor/x\n' "$WORK/storage/so1.git" \
    >"$WORK/roots/r11/so1/vendor/x/.git"
printf '%s\n' "$WORK/roots/r11" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_off') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage is not resolvable'; then
    pass "#853 B2 twin: off refuses over an orphan-able submodule registration"
else
    fail "#853 B2 twin (rc=$_rc out=$_out)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
printf '%s\n' "$WORK/roots/r1" >"$CONF"

# The off honesty gate's skip summary (#971 a B4/B5, reshaped #971 b
# E2): the message enumerates the possible causes and points at the
# per-row skip lines — pinned so a regression to a single-cause
# wording reddens ('causes include' and 'mid-pass races' exist only in
# the reshaped wording, #971 b G3; 'unresolvable; config NOT dropped'
# is unique to the summary line, #971 b G2). Isolated root (the
# pointer below is the ONLY enumerated row; its revert skips
# not-dev-owned (A6 — DEFAULT_USER=root while the storage child is
# runner-owned), so the summary fires with the skip count.
mkdir -p "$WORK/storage/skipmsg.git"
_mkrepo "$WORK/roots/r12/sk"
rm -rf "${WORK:?}/roots/r12/sk/.git"
printf 'gitdir: %s\n' "$WORK/storage/skipmsg.git" >"$WORK/roots/r12/sk/.git"
printf '%s\n' "$WORK/roots/r12" >"$CONF"
printf 'DEFAULT_USER=root\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -gn)" >"$IC"
_rc=0
_out=$(_core_run '_git_protection_off') || _rc=$?
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
printf '%s\n' "$WORK/roots/r1" >"$CONF"
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF '1 pointer project(s) were skipped' &&
    printf '%s' "$_out" | grep -qF 'causes include' &&
    printf '%s' "$_out" | grep -qF 'mid-pass races' &&
    printf '%s' "$_out" | grep -qF 'unresolvable; config NOT dropped' &&
    printf '%s' "$_out" | grep -qF 'gitdir not dev-owned'; then
    pass "off: skip summary enumerates causes, points at rows (#971 a B4/B5, #971 b E2)"
else
    fail "off: skip-summary leg (rc=$_rc out=$_out)"
fi

# #1253: the drop failure gates the off success rows. Fixture: an empty
# projects root (no pointers — the revert-all pass is trivially clean
# and the skip summary stays quiet) over a resolvable storage; the
# mv-fail stub (the #985 technique above) forces the drop's flip leg.
# Assert: rc 1, the helper's named flip row AND the caller's consequence
# rows render, no success rows, the conf byte-intact, no staging
# leftovers.
mkdir -p "$WORK/roots/r13"
printf '%s\n' "$WORK/roots/r13" >"$CONF"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$IC"
cp "$IC" "$WORK/ic-before-offdrop"
_rc=0
_out=$(_core_run 'PATH="'"$WORK"'/mv-fail-bin:$PATH"; _git_protection_off' stdout) || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'install.conf flip failed — cannot drop the storage key' &&
    printf '%s' "$_out" | grep -qF 'storage config is NOT dropped' &&
    printf '%s' "$_out" | grep -qF 'fix the cause, then re-run' &&
    ! printf '%s' "$_out" | grep -qF 'classic .git layout and the storage config is dropped' &&
    cmp -s "$IC" "$WORK/ic-before-offdrop" &&
    [ "$(_leftovers)" = 0 ]; then
    pass "off: a failed drop refuses loud, no success rows, conf intact (#1253)"
else
    fail "off: failed-drop arm (rc=$_rc out=$_out conf=$(grep -c '^GITDIR_STORAGE=' "$IC" || true))"
fi

# The healthy twin: without the stub the off run completes — success
# rows render, rc 0, the GITDIR_STORAGE line is gone from the conf.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" "$WORK/storage" >"$IC"
_rc=0
_out=$(_core_run '_git_protection_off' stdout) || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'classic .git layout and the storage config is dropped' &&
    [ "$(grep -c '^GITDIR_STORAGE=' "$IC" || true)" = 0 ]; then
    pass "off: the healthy run completes (rc 0, success rows, conf dropped)"
else
    fail "off: healthy arm (rc=$_rc out=$_out conf=$(grep -c '^GITDIR_STORAGE=' "$IC" || true))"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
printf '%s\n' "$WORK/roots/r1" >"$CONF"

# D6/A1 observables: the pointer is a REGULAR file, no staging residue
# (noimm: migrated in section 6, still on the pointer layout).
if [ -f "$WORK/roots/r1/noimm/.git" ] && [ ! -L "$WORK/roots/r1/noimm/.git" ] &&
    [ -z "$(ls "$WORK/roots/r1/noimm/".git.opk* 2>/dev/null || true)" ]; then
    pass "fix-wave A1: pointer is a regular file, no staging residue"
else
    fail "fix-wave A1: observables (residue=$(ls "$WORK/roots/r1/noimm/".git.opk* 2>/dev/null || true))"
fi

# D6/A7/E1: _gp_unnest restores ours from the nested shape (the only
# reachable nest is depth 1 — probed; junk inside rides along).
_mkrepo "$WORK/roots/r1/nn1"
mkdir -p "$WORK/storage/nn1.git"
mv "$WORK/roots/r1/nn1/.git" "$WORK/storage/nn1.git/.git"
_rc=0
_out=$(_core_run '_gp_unnest "$WORK/storage/nn1.git" "$WORK/roots/r1/nn1"') || _rc=$?
if [ "$_rc" = 0 ] && [ -e "$WORK/roots/r1/nn1/.git/HEAD" ]; then
    pass "fix-wave A7: _gp_unnest restores the nested gitdir (plain)"
else
    fail "fix-wave A7: unnest plain (rc=$_rc out=$_out)"
fi
_mkrepo "$WORK/roots/r1/nn2"
# #754 c E1 regression: junk `.git` planted INSIDE the moved gitdir
# (the reachable state the retired deepest-heuristic misfired on) —
# unnest must still take the depth-1 dir (ours, junk rides along).
mkdir -p "$WORK/storage/nn2.git"
mv "$WORK/roots/r1/nn2/.git" "$WORK/storage/nn2.git/.git"
mkdir -p "$WORK/storage/nn2.git/.git/.git"
_rc=0
_out=$(_core_run '_gp_unnest "$WORK/storage/nn2.git" "$WORK/roots/r1/nn2"') || _rc=$?
if [ "$_rc" = 0 ] && [ -e "$WORK/roots/r1/nn2/.git/HEAD" ] &&
    [ -d "$WORK/roots/r1/nn2/.git/.git" ]; then
    pass "fix-wave E1: unnest takes depth 1 (ours) — junk rides inside"
else
    fail "fix-wave E1: unnest junk arm (rc=$_rc out=$_out)"
fi

# D6/E3: the dir-aware rollback recovers the D8 planted-dir shape —
# plant (with residue) at .git, gitdir external: rollback must put
# the gitdir AT the name, not nested inside the plant.
_mkrepo "$WORK/roots/r1/e2p"
mv "$WORK/roots/r1/e2p/.git" "$WORK/storage/e2p.git"
mkdir -p "$WORK/roots/r1/e2p/.git"
touch "$WORK/roots/r1/e2p/.git/opk-residue"
_rc=0
_out=$(_core_run '_gp_rollback "$WORK/roots/r1/e2p" "$WORK/storage/e2p.git"') || _rc=$?
if [ "$_rc" = 0 ] && [ -e "$WORK/roots/r1/e2p/.git/HEAD" ] &&
    [ ! -e "$WORK/roots/r1/e2p/.git/e2p.git" ] &&
    [ ! -e "$WORK/roots/r1/e2p/.git/opk-residue" ]; then
    pass "fix-wave E2/E3: dir-aware rollback removes the plant, lands the gitdir at the name"
else
    fail "fix-wave E2/E3: rollback arm (rc=$_rc out=$_out)"
fi
# D6/C3: a failed chattr -i on revert is named (GP_CHATTR_FAIL seam).
_mkrepo "$WORK/roots/r1/c3p"
rm -rf "${WORK:?}/storage/c3p.git" "${WORK:?}/roots/r1/c3p/.git"
mkdir -p "$WORK/storage/c3p.git"
printf 'gitdir: %s\n' "$WORK/storage/c3p.git" >"$WORK/roots/r1/c3p/.git"
_rc=0
_out=$(GP_CHATTR_FAIL=1 _core_run '_gp_revert_one "$WORK/roots/r1/c3p"') || _rc=$?
if printf '%s' "$_out" | grep -qF 'chattr -i failed'; then
    pass "fix-wave C3: revert names a failed chattr -i"
else
    fail "fix-wave C3: chattr warn (rc=$_rc out=$_out)"
fi

# D6/C4: a failing worktree enumeration warns (PATH-stubbed git).
mkdir -p "$WORK/badgit"
printf '#!/bin/sh\nexit 1\n' >"$WORK/badgit/git"
chmod 755 "$WORK/badgit/git"
_mkrepo "$WORK/roots/r1/c4p"
_out=$(
    PATH="$WORK/badgit:/usr/bin:/bin" sh -c '
        . "$1"
        ui_warn() { echo "warn: $*" >&2; }
        _gp_worktrees "$2"
    ' _ "$CORE" "$WORK/roots/r1/c4p/.git" 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'worktree enumeration failed'; then
    pass "fix-wave C4: enumeration failure warns"
else
    fail "fix-wave C4: enumeration warn (out=$_out)"
fi

# --- 10c. diagnostic-message bookkeeping (#798) --------------------------------------
#
# Order: this block must stay LAST — it performs the suite's final
# $IC write (GITDIR_STORAGE=none, consumed only here) and reuses the
# A5 storage-sym fixture (#800 a F7); a later section must rewrite
# $IC before use.
#
# S2: the storage consumers split rc 2 (the recorded DECLINE marker,
# GITDIR_STORAGE=none) from every other failure — the declined flow
# names the decline, the generic arm stays "no storage configured".
# The absence legs pipe the capture (grep reads stdin, never the
# capture as a file operand — the vacuous-inverted-rc shape from
# agent/conventions.md, "Fail-loud detector sweeps"); the
# migrate arm additionally proves the refusal happened BEFORE any
# move (.git still classic).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nGITDIR_STORAGE=none\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$IC"
_mkrepo "$WORK/roots/r1/declm"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _gp_migrate_one "$WORK/roots/r1/declm" yes') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage declined (GITDIR_STORAGE=none)' &&
    ! printf '%s' "$_out" | grep -qF 'no storage configured' &&
    [ -d "$WORK/roots/r1/declm/.git" ]; then
    pass "diagnostics S2: a declined storage migrates nothing and names the decline (#798)"
else
    fail "diagnostics S2: migrate declined arm (rc=$_rc out=$_out)"
fi

_mkrepo "$WORK/roots/r1/decla"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_adopt "$WORK/roots/r1/decla"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage declined (GITDIR_STORAGE=none)' &&
    ! printf '%s' "$_out" | grep -qF 'no storage configured'; then
    pass "diagnostics S2: adopt names the recorded decline, not a missing config (#798)"
else
    fail "diagnostics S2: adopt declined arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_nail') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage declined (GITDIR_STORAGE=none)' &&
    ! printf '%s' "$_out" | grep -qF 'no storage configured'; then
    pass "diagnostics S2: nail names the recorded decline, not a missing config (#798)"
else
    fail "diagnostics S2: nail declined arm (rc=$_rc out=$_out)"
fi

# F1 (#800 a): the revert CLI refuses the declined marker like the
# other consumers instead of the false "not ours" skip / the silent
# exit-0 sweep; the hint names the revert intent (fix the config),
# not `on` (which would re-enable). The pointer file must survive.
_mkrepo "$WORK/roots/r1/declr"
rm -rf "${WORK:?}/roots/r1/declr/.git"
printf 'gitdir: %s\n' "$WORK/storage/declr.git" >"$WORK/roots/r1/declr/.git"
_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_revert "$WORK/roots/r1/declr"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage declined (GITDIR_STORAGE=none)' &&
    printf '%s' "$_out" | grep -qF 'fix GITDIR_STORAGE, then re-run' &&
    ! printf '%s' "$_out" | grep -qF 'not ours' &&
    [ -f "$WORK/roots/r1/declr/.git" ]; then
    pass "diagnostics F1: revert <path> refuses the declined storage with the revert-intent hint (#800 a)"
else
    fail "diagnostics F1: revert path arm (rc=$_rc out=$_out)"
fi

_rc=0
_out=$(_core_run 'unset GP_STORAGE; _git_protection_revert --all') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage declined (GITDIR_STORAGE=none)' &&
    ! printf '%s' "$_out" | grep -qF 'not ours'; then
    pass "diagnostics F1: revert --all refuses the declined storage (no silent exit 0) (#800 a)"
else
    fail "diagnostics F1: revert all arm (rc=$_rc out=$_out)"
fi

# C2: nail and revert render the class enumeration at the use-time
# sanity gate too (reheal's arm rides the extended pin in section 6b).
# The fixtures reuse the A5 symlinked storage — sanity refuses before
# any nail/revert act on the target (revert keeps the pointer file).
_mkrepo "$WORK/roots/r1/nlsym"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/storage-sym"
    _gp_nail_one "$WORK/roots/r1/nlsym" "$WORK/storage-sym/nlsym.git"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'not nailing: storage failed the use-time sanity check' &&
    printf '%s' "$_out" | grep -qF 'dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?'; then
    pass "diagnostics C2: the nail sanity refusal enumerates the classes (#798)"
else
    fail "diagnostics C2: nail sanity arm (rc=$_rc out=$_out)"
fi

_mkrepo "$WORK/roots/r1/rvsym"
rm -rf "${WORK:?}/roots/r1/rvsym/.git"
printf 'gitdir: %s\n' "$WORK/storage-sym/rvsym.git" >"$WORK/roots/r1/rvsym/.git"
_rc=0
_out=$(_core_run 'GP_STORAGE="$WORK/storage-sym" _gp_revert_one "$WORK/roots/r1/rvsym"') || _rc=$?
if [ "$_rc" = 1 ] &&
    printf '%s' "$_out" | grep -qF 'storage failed the use-time sanity check' &&
    printf '%s' "$_out" | grep -qF 'dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?' &&
    [ -f "$WORK/roots/r1/rvsym/.git" ]; then
    pass "diagnostics C2: the revert sanity refusal enumerates the classes (#798)"
else
    fail "diagnostics C2: revert sanity arm (rc=$_rc out=$_out)"
fi

# C3: the no-command classic row's refusal causes and remediation are
# pinned behaviorally at the #765 a S3 paste-safety pin above (the
# same else-branch renders for a whitespace-refused path; a bare-root
# ROW itself cannot be planted — conf roots are root_ok-gated).

# --- 10d. the #856 blocking-open re-checks (race windows) --------------------------
#
# The four pointer reads (_gp_revert_one, _gp_projects, _gp_nail_path,
# the nail sweep) each carry a regular-file re-check immediately
# before the blocking sed open: a pointer name swapped to a FIFO
# inside the gate-to-open window would hang the open (no writer) and
# with it the whole root pass. The re-checks are race-window gates —
# any input failing one fails the adjacent first gate too, so they are
# unreachable behaviorally without racing the pass (the residue race
# is the class's named residual, same as every gate) — the pins are
# NR-compare order pins over the live source (the #1023 shape, issue
# #1195): each re-check sits ahead of its blocking sed, a missing
# anchor reds loud, and the count leg keeps the gate-multiplicity
# dimension. The sweep leg carries the one reachable
# shape: its gate-to-open window spans the whole enumeration, so the
# behavioral twin stubs _gp_projects to remove the pointer once the
# list is written (the race, deterministically encoded) and pins the
# named skip over the pre-fix empty-target nail attempt.

_orv_lines="$(live_src "$CORE" | grep -nF -e '[ -f "$_gpr_p/.git" ] || {' -e '_gpr_tgt=$(sed -n' || true)"
_orv_n="$(printf '%s\n' "${_orv_lines:-}" | grep -cF '[ -f "$_gpr_p/.git" ] || {' || true)"
_orv_first="$(printf '%s\n' "${_orv_lines:-}" | grep -F '[ -f "$_gpr_p/.git" ]' | head -1 | cut -d: -f1)"
_orv_last="$(printf '%s\n' "${_orv_lines:-}" | grep -F '[ -f "$_gpr_p/.git" ]' | tail -1 | cut -d: -f1)"
_orv_sd="$(printf '%s\n' "${_orv_lines:-}" | grep -F '_gpr_tgt=$(sed' | cut -d: -f1)"
if [ "${_orv_n:-0}" -eq 2 ] && [ "${_orv_first:-0}" -lt "${_orv_sd:-0}" ] &&
    [ "${_orv_last:-0}" -lt "${_orv_sd:-0}" ]; then
    pass "#856: _gp_revert_one re-checks the pointer regular-file before the blocking sed (order pin)"
else
    fail "#856: revert re-check order (n=${_orv_n:-0} first=${_orv_first:-} last=${_orv_last:-} sed=${_orv_sd:-})"
fi

_opo_lines="$(live_src "$CORE" | grep -nF -e 'if [ ! -f "$_gpp_g" ]; then' -e '_gpp_t=$(sed -n' || true)"
_opo_n="$(printf '%s\n' "${_opo_lines:-}" | grep -cF 'if [ ! -f "$_gpp_g" ]' || true)"
_opo_re="$(printf '%s\n' "${_opo_lines:-}" | grep -F 'if [ ! -f "$_gpp_g" ]' | cut -d: -f1)"
_opo_sd="$(printf '%s\n' "${_opo_lines:-}" | grep -F '_gpp_t=$(sed' | cut -d: -f1)"
if [ "${_opo_n:-0}" -eq 1 ] && [ "${_opo_re:-0}" -lt "${_opo_sd:-0}" ]; then
    pass "#856: _gp_projects re-checks the pointer regular-file before the blocking sed (order pin)"
else
    fail "#856: projects re-check order/count (n=${_opo_n:-0} re=${_opo_re:-} sed=${_opo_sd:-})"
fi

_onp_lines="$(live_src "$CORE" | grep -nF -e '[ -f "$_gpnp_p/.git" ] || {' -e '_gpnp_t=$(sed -n' || true)"
_onp_n="$(printf '%s\n' "${_onp_lines:-}" | grep -cF '[ -f "$_gpnp_p/.git" ] || {' || true)"
_onp_first="$(printf '%s\n' "${_onp_lines:-}" | grep -F '[ -f "$_gpnp_p/.git" ]' | head -1 | cut -d: -f1)"
_onp_last="$(printf '%s\n' "${_onp_lines:-}" | grep -F '[ -f "$_gpnp_p/.git" ]' | tail -1 | cut -d: -f1)"
_onp_sd="$(printf '%s\n' "${_onp_lines:-}" | grep -F '_gpnp_t=$(sed' | cut -d: -f1)"
if [ "${_onp_n:-0}" -eq 2 ] && [ "${_onp_first:-0}" -lt "${_onp_sd:-0}" ] &&
    [ "${_onp_last:-0}" -lt "${_onp_sd:-0}" ]; then
    pass "#856: _gp_nail_path re-checks the pointer regular-file before the blocking sed (order pin)"
else
    fail "#856: nail-path order (n=${_onp_n:-0} first=${_onp_first:-} last=${_onp_last:-} sed=${_onp_sd:-})"
fi

_ons_lines="$(live_src "$CORE" | grep -nF -e '[ -f "$_gpnl_proj/.git" ] || {' -e '_gpnl_t=$(sed -n' || true)"
_ons_n="$(printf '%s\n' "${_ons_lines:-}" | grep -cF '[ -f "$_gpnl_proj/.git" ] || {' || true)"
_ons_re="$(printf '%s\n' "${_ons_lines:-}" | grep -F '[ -f "$_gpnl_proj/.git" ]' | cut -d: -f1)"
_ons_sd="$(printf '%s\n' "${_ons_lines:-}" | grep -F '_gpnl_t=$(sed' | cut -d: -f1)"
if [ "${_ons_n:-0}" -eq 1 ] && [ "${_ons_re:-0}" -lt "${_ons_sd:-0}" ]; then
    pass "#856: the nail sweep re-checks the pointer regular-file before the blocking read (order pin)"
else
    fail "#856: nail sweep order/count (n=${_ons_n:-0} re=${_ons_re:-} sed=${_ons_sd:-})"
fi

if [ "$(live_src "$CORE" | grep -cF 'pointer swapped mid-pass')" -ne 3 ]; then
    fail "#856: all three raced-swap skip arms name the cause (the failure is observed, not silent)"
else
    pass "#856: all three raced-swap skip arms name the cause"
fi

# Behavioral twin (the sweep's reachable race): the pointer vanishes
# between enumeration and the sweep read — the re-check skips the
# raced project with the named cause; pre-fix, the sweep read a
# missing file and handed an EMPTY target to _gp_nail_one (its
# "not nailing" warn). The enumeration is stubbed to encode the race
# deterministically: the rm fires before the stub prints its row —
# the removal is complete before the sweep loop opens the name.
mkdir -p "$WORK/roots/r1/racesw"
printf 'gitdir: %s\n' "$WORK/storage/racesw.git" >"$WORK/roots/r1/racesw/.git"
_rc=0
_out=$(_core_run '_gp_projects() {
        rm -f "${WORK:?}/roots/r1/racesw/.git"
        printf "unnailed %s\n" "$WORK/roots/r1/racesw"
    }
    _git_protection_nail') || _rc=$?
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'pointer swapped mid-pass' &&
    ! printf '%s' "$_out" | grep -qF 'not nailing' &&
    [ ! -e "$WORK/roots/r1/racesw/.git" ]; then
    pass "#856: the nail sweep skips a raced-away pointer with the named cause, never an empty-target nail attempt"
else
    fail "#856: nail-sweep race arm (rc=$_rc out=$_out)"
fi

# Review a A3 (#875): nail <path> refuses a symlink-shaped pointer —
# statically reachable, unlike the race gates above: the [ -f ] gate
# follows symlinks, so a symlink→regular-file pointer passes it. The
# [ -L ] arm skips like the revert twin's (#754); the shared name gate
# in _gp_nail_one (review b B1) backs this up for the sweep and
# migrate legs. The chattr stub's log must not grow.
if [ "$(live_src "$CORE" | grep -cF '[ -L "$_gpnp_p/.git" ] && {')" -ne 1 ]; then
    fail "#875 a A3: _gp_nail_path carries the symlink refusal gate"
else
    pass "#875 a A3: _gp_nail_path carries the symlink refusal gate"
fi
if [ "$(live_src "$CORE" | grep -cF '[ -L "$_gpn_p/.git" ] && {')" -ne 1 ]; then
    fail "#875 b B1: _gp_nail_one carries the shared name-level symlink gate (covers sweep + migrate legs)"
else
    pass "#875 b B1: _gp_nail_one carries the shared name-level symlink gate (covers sweep + migrate legs)"
fi
_mkrepo "$WORK/roots/r1/symnail"
rm -rf "${WORK:?}/roots/r1/symnail/.git"
printf 'gitdir: %s\n' "$WORK/storage/symnail.git" >"$WORK/roots/r1/symnail-ptr-target"
ln -s "$WORK/roots/r1/symnail-ptr-target" "$WORK/roots/r1/symnail/.git"
mkdir -p "${WORK:?}/storage/symnail.git"
_a3_stub_before=$(wc -l <"$GP_STUB_LOG" 2>/dev/null || echo 0)
_rc=0
_out=$(_core_run '_gp_nail_path "$WORK/roots/r1/symnail"') || _rc=$?
_a3_stub_after=$(wc -l <"$GP_STUB_LOG" 2>/dev/null || echo 0)
if [ "$_rc" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'skip: .git is a symlink (not ours)' &&
    ! printf '%s' "$_out" | grep -qF 'nailed:' &&
    [ "$_a3_stub_after" -eq "$_a3_stub_before" ] &&
    [ -L "$WORK/roots/r1/symnail/.git" ]; then
    pass "#875 a A3: nail <path> skips a symlink-shaped pointer — no chattr through the link"
else
    fail "#875 a A3: nail symlink arm (rc=$_rc out=$_out)"
fi

# --- 10e. the #1023 pointer-staging swap guards -------------------------------------
# The pointer temps stage in kit-managed (group-writable) checkout
# dirs and every staging act dereferences the temp's NAME: a
# collaborator can rename over the 0600 mktemp temp during the span
# (rename needs only directory write) and redirect the act — the
# content write truncates the victim, root's chown/chmod/setfacl
# relabel it, the mv lands attacker-chosen bytes at the .git name.
# Both spans therefore pair EVERY act with its immediately-preceding
# symlink recheck and refuse loud (rm removes the link only); the
# final-state conjunct is link-aware ([ -f ] follows links) and the
# module twin cleans a link landed at the gitfile name. The stubs
# inject the swap at a staging fork — the chmod stub lands inside the
# chmod->setfacl window (the next act's recheck catches it), the
# chown stub inside chown->chmod (the pre-chmod recheck must fire
# BEFORE chmod runs for the victim's mode to survive), the mv stub
# inside the recheck->mv residual window. The chmod/chown stubs pass
# through to the real binary first; the mv stubs deliberately invert
# the order — swapping before exec is the only way into the window
# (a pass-then-swap mv stub would land after the rename) — and every
# stub bakes the real binary's path at write time (the house stub
# idiom). Control arms first: the same fixtures unstubbed stay
# green (the stub fires the gate, not the fixture).
printf '%s\n' "$WORK/roots/r1" "$WORK/roots/r8" >"$CONF"

_mkrepo "$WORK/roots/r1/ptctl"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r1/ptctl" yes') || _rc=$?
if [ "$_rc" = 0 ] &&
    [ "$(cat "$WORK/roots/r1/ptctl/.git" 2>/dev/null)" = "gitdir: $WORK/storage/ptctl.git" ]; then
    pass "#1023 control: the plain-pointer fixture migrates green unstubbed"
else
    fail "#1023 control arm (rc=$_rc out=$_out)"
fi

mkdir -p "$WORK/ptsw-bin"
cat >"$WORK/ptsw-bin/chmod" <<STUB_EOF
#!/bin/sh
# test stub: chmod passes through to the real binary, then swaps the
# staged project pointer temp for a symlink to attacker bytes (#1023
# swap injection — the swap lands inside the chmod->setfacl window;
# the following act's recheck catches it before the mv).
$(command -v chmod) "\$@"
for a in "\$@"; do
    case "\$a" in
    *.git.opk*)
        printf 'attacker bytes\n' >"$WORK/ptsw-attacker"
        ln -sf "$WORK/ptsw-attacker" "\$a"
        ;;
    esac
done
STUB_EOF
chmod 755 "$WORK/ptsw-bin/chmod"

_mkrepo "$WORK/roots/r1/ptsw"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptsw-bin:$PATH" _gp_migrate_one "$WORK/roots/r1/ptsw" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the staged pointer temp turned into a symlink mid-stage' &&
    [ -d "$WORK/roots/r1/ptsw/.git" ] && [ ! -L "$WORK/roots/r1/ptsw/.git" ] &&
    git -C "$WORK/roots/r1/ptsw" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    [ "$(cat "$WORK/ptsw-attacker" 2>/dev/null)" = "attacker bytes" ] &&
    [ -z "$(ls "$WORK/roots/r1/ptsw/".git.opk* 2>/dev/null || true)" ]; then
    pass "#1023: a swapped project pointer temp refuses loud, rolls back — the swap target survives (rm removed the link only)"
else
    fail "#1023 project-pointer swap arm (rc=$_rc out=$_out git=$(ls -ld "$WORK/roots/r1/ptsw/.git" 2>/dev/null))"
fi

# the module-pointer twin: same swap shape at the submodule gitfile
# staging. The stub matches the MODULE temp only (the project pointer
# temp stages in the parent dir, the module temp under vendor/pkg),
# so the project pointer lands untouched and the refusal fires at the
# module repair leg — the rollback then walks the module gitfile back
# (the Q3 wiring, #853).
_mksub "$WORK/roots/r8/ptmc" vendor/pkg "$WORK/srcs/pkg-ptmc"
_rc=0
_out=$(_core_run '_gp_migrate_one "$WORK/roots/r8/ptmc" yes') || _rc=$?
_ptr=$(cat "$WORK/roots/r8/ptmc/vendor/pkg/.git" 2>/dev/null)
if [ "$_rc" = 0 ] &&
    [ "$_ptr" = "gitdir: $WORK/storage/ptmc.git/modules/vendor/pkg" ]; then
    pass "#1023 control: the module-pointer fixture migrates green unstubbed"
else
    fail "#1023 module control arm (rc=$_rc ptr=$_ptr out=$_out)"
fi

mkdir -p "$WORK/ptms-bin"
cat >"$WORK/ptms-bin/chmod" <<STUB_EOF
#!/bin/sh
# test stub: chmod passes through to the real binary, then swaps the
# staged MODULE pointer temp (the vendor/pkg staging sibling) for a
# symlink to attacker bytes (#1023 swap injection, the module twin —
# the following act's recheck catches it).
$(command -v chmod) "\$@"
for a in "\$@"; do
    case "\$a" in
    */vendor/pkg/.git.opk*)
        printf 'attacker bytes\n' >"$WORK/ptms-attacker"
        ln -sf "$WORK/ptms-attacker" "\$a"
        ;;
    esac
done
STUB_EOF
chmod 755 "$WORK/ptms-bin/chmod"

_mksub "$WORK/roots/r8/ptms" vendor/pkg "$WORK/srcs/pkg-ptms"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptms-bin:$PATH" _gp_migrate_one "$WORK/roots/r8/ptms" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the staged module pointer temp turned into a symlink mid-stage' &&
    printf '%s' "$_out" | grep -qF 'submodule pointer repair failed' &&
    [ -d "$WORK/roots/r8/ptms/.git" ] && [ ! -L "$WORK/roots/r8/ptms/.git" ] &&
    # the refusal fires at the temp stage — the gitfile was never
    # rewritten, so rollback leaves git's own relative classic
    # spelling in place (it names the restored .git, never storage):
    [ "$(cat "$WORK/roots/r8/ptms/vendor/pkg/.git" 2>/dev/null)" = "gitdir: ../../.git/modules/vendor/pkg" ] &&
    git -C "$WORK/roots/r8/ptms" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    git -C "$WORK/roots/r8/ptms" -c core.fsmonitor=false -c core.hooksPath=/dev/null submodule status >/dev/null 2>&1 &&
    [ "$(cat "$WORK/ptms-attacker" 2>/dev/null)" = "attacker bytes" ] &&
    [ -z "$(ls "$WORK/roots/r8/ptms/vendor/pkg/".git.opk* 2>/dev/null || true)" ]; then
    pass "#1023: a swapped module pointer temp refuses loud at the repair leg — rollback walks the gitfile back"
else
    fail "#1023 module-pointer swap arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'symlink|repair|roll' | head -3))"
fi

# the chown-window arm (round a S1's own mechanism): the stub swaps
# the temp inside the mktemp->chmod span — without the per-act
# rechecks the chmod would run through the link and relabel the
# victim; the pre-chmod recheck must refuse first, so the victim's
# mode survives. The victim's mode IS the discriminator: without the
# per-act check the arm lands the victim at 664.
printf 'attacker bytes\n' >"$WORK/ptcw-victim"
chmod 600 "$WORK/ptcw-victim"
mkdir -p "$WORK/ptcw-bin"
cat >"$WORK/ptcw-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown passes through to the real binary, then swaps the
# staged project pointer temp for a symlink to the pre-staged victim
# (#1023 round a S1 — the pre-chmod recheck must catch the swap).
$(command -v chown) "\$@"
for a in "\$@"; do
    case "\$a" in
    *.git.opk*)
        ln -sf "$WORK/ptcw-victim" "\$a"
        ;;
    esac
done
STUB_EOF
chmod 755 "$WORK/ptcw-bin/chown"

_mkrepo "$WORK/roots/r1/ptcw"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptcw-bin:$PATH" _gp_migrate_one "$WORK/roots/r1/ptcw" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the staged pointer temp turned into a symlink mid-stage' &&
    [ -d "$WORK/roots/r1/ptcw/.git" ] &&
    git -C "$WORK/roots/r1/ptcw" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    [ "$(stat -c %a "$WORK/ptcw-victim")" = 600 ] &&
    [ "$(cat "$WORK/ptcw-victim" 2>/dev/null)" = "attacker bytes" ] &&
    [ -z "$(ls "$WORK/roots/r1/ptcw/".git.opk* 2>/dev/null || true)" ]; then
    pass "#1023: a swap inside the chown window is caught by the pre-chmod recheck — the victim's mode survives (S1)"
else
    fail "#1023 chown-window arm (rc=$_rc out=$_out victim=$(stat -c %a "$WORK/ptcw-victim" 2>/dev/null))"
fi

# the module twin of the chown-window arm: same swap at the submodule
# staging — the refusal fires at the repair leg, the rollback restores
# the classic parent, the victim's mode survives.
printf 'attacker bytes\n' >"$WORK/ptmw-victim"
chmod 600 "$WORK/ptmw-victim"
mkdir -p "$WORK/ptmw-bin"
cat >"$WORK/ptmw-bin/chown" <<STUB_EOF
#!/bin/sh
# test stub: chown passes through to the real binary, then swaps the
# staged MODULE pointer temp for a symlink to the pre-staged victim
# (#1023 round a S1, the module twin).
$(command -v chown) "\$@"
for a in "\$@"; do
    case "\$a" in
    */vendor/pkg/.git.opk*)
        ln -sf "$WORK/ptmw-victim" "\$a"
        ;;
    esac
done
STUB_EOF
chmod 755 "$WORK/ptmw-bin/chown"

_mksub "$WORK/roots/r8/ptmw" vendor/pkg "$WORK/srcs/pkg-ptmw"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptmw-bin:$PATH" _gp_migrate_one "$WORK/roots/r8/ptmw" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the staged module pointer temp turned into a symlink mid-stage' &&
    printf '%s' "$_out" | grep -qF 'submodule pointer repair failed' &&
    [ -d "$WORK/roots/r8/ptmw/.git" ] &&
    [ "$(stat -c %a "$WORK/ptmw-victim")" = 600 ] &&
    [ "$(cat "$WORK/ptmw-victim" 2>/dev/null)" = "attacker bytes" ] &&
    [ -z "$(ls "$WORK/roots/r8/ptmw/vendor/pkg/".git.opk* 2>/dev/null || true)" ]; then
    pass "#1023: the module twin — a chown-window swap is caught before chmod, the victim's mode survives (S1)"
else
    fail "#1023 module chown-window arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'symlink|repair' | head -2) victim=$(stat -c %a "$WORK/ptmw-victim" 2>/dev/null))"
fi

# The residual-window arms: an mv-pass-through stub injects the swap
# INSIDE the recheck->mv window (round a Q3 — the window is
# stub-executable exactly because the recheck sits immediately before
# the mv): the real mv renames the link onto the pointer name and the
# link-aware final-state conjunct must fire behaviorally.
mkdir -p "$WORK/ptmv-bin"
cat >"$WORK/ptmv-bin/mv" <<STUB_EOF
#!/bin/sh
# test stub: mv swaps the staged project pointer temp for a symlink to
# attacker bytes BEFORE exec'ing the real mv (the recheck->mv residual
# window, #1023 round a Q3); every other call passes through (the path
# is baked at write time).
for a in "\$@"; do
    case "\$a" in
    *.git.opk*)
        printf 'attacker bytes\n' >"$WORK/ptmv-attacker"
        ln -sf "$WORK/ptmv-attacker" "\$a"
        ;;
    esac
done
exec $(command -v mv) "\$@"
STUB_EOF
chmod 755 "$WORK/ptmv-bin/mv"

_mkrepo "$WORK/roots/r1/ptmv"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptmv-bin:$PATH" _gp_migrate_one "$WORK/roots/r1/ptmv" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the .git name is not a regular file after the pointer rename' &&
    [ -d "$WORK/roots/r1/ptmv/.git" ] && [ ! -L "$WORK/roots/r1/ptmv/.git" ] &&
    git -C "$WORK/roots/r1/ptmv" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    [ "$(cat "$WORK/ptmv-attacker" 2>/dev/null)" = "attacker bytes" ]; then
    pass "#1023: a swap inside the recheck->mv residual window fires the link-aware conjunct — rolled back (Q3)"
else
    fail "#1023 residual-window arm (rc=$_rc out=$_out git=$(ls -ld "$WORK/roots/r1/ptmv/.git" 2>/dev/null))"
fi

# the module twin — and S2's cleanup pin: the link lands at the
# gitfile NAME (the mv replaced the original), the conjunct refuses
# AND removes the link (the project twin cleans the same state via
# its rollback; the #853 rollback walk skips links, so nothing else
# removes it) — the name must come free.
mkdir -p "$WORK/ptmm-bin"
cat >"$WORK/ptmm-bin/mv" <<STUB_EOF
#!/bin/sh
# test stub: mv swaps the staged MODULE pointer temp for a symlink to
# attacker bytes before exec'ing the real mv (#1023 round a Q3/S2 —
# the residual window at the module span).
for a in "\$@"; do
    case "\$a" in
    */vendor/pkg/.git.opk*)
        printf 'attacker bytes\n' >"$WORK/ptmm-attacker"
        ln -sf "$WORK/ptmm-attacker" "\$a"
        ;;
    esac
done
exec $(command -v mv) "\$@"
STUB_EOF
chmod 755 "$WORK/ptmm-bin/mv"

_mksub "$WORK/roots/r8/ptmm" vendor/pkg "$WORK/srcs/pkg-ptmm"
_rc=0
_out=$(_core_run 'PATH="$WORK/ptmm-bin:$PATH" _gp_migrate_one "$WORK/roots/r8/ptmm" yes') || _rc=$?
if [ "$_rc" != 0 ] &&
    printf '%s' "$_out" | grep -qF 'the .git name is not a regular file after the module pointer rename' &&
    printf '%s' "$_out" | grep -qF 'submodule pointer repair failed' &&
    [ ! -e "$WORK/roots/r8/ptmm/vendor/pkg/.git" ] &&
    [ -d "$WORK/roots/r8/ptmm/.git" ] &&
    git -C "$WORK/roots/r8/ptmm" -c core.fsmonitor=false -c core.hooksPath=/dev/null status --porcelain >/dev/null 2>&1 &&
    [ "$(cat "$WORK/ptmm-attacker" 2>/dev/null)" = "attacker bytes" ]; then
    pass "#1023: a residual-window swap at the module gitfile fires the conjunct and the link is removed — the name comes free (S2)"
else
    fail "#1023 module residual-window arm (rc=$_rc out=$(printf '%s' "$_out" | grep -E 'regular file|repair' | head -2) gitfile=$(ls -ld "$WORK/roots/r8/ptmm/vendor/pkg/.git" 2>/dev/null))"
fi

# The residual window IS stub-executable — the mv-stub arms above
# execute it behaviorally at both spans (round a Q3 corrected the
# first draft's inverted claim). The guards additionally carry source
# pins (the comment-strip rider keeps a commented-out guard from
# counting), and the pins assert PLACEMENT, not presence alone (round
# a Q4): the count pins demand all five per-act rechecks per span,
# the order pins demand the whole family ahead of its mv.
check_live "#1023: the module-pointer staging rechecks the temp before the mv" \
    "$CORE" -qF 'if [ -L "$_gpsu_tmp" ]; then'
check_live "#1023: the project-pointer staging rechecks the temp before the mv" \
    "$CORE" -qF 'if [ -L "$_gpm_tmp" ]; then'
check_live "#1023: the module-pointer final-state check is link-aware" \
    "$CORE" -qF 'if [ ! -f "$_gpsu_g" ] || [ -L "$_gpsu_g" ]; then'
check_live "#1023: the project-pointer final-state check is link-aware" \
    "$CORE" -qF 'if [ ! -f "$_gpm_p/.git" ] || [ -L "$_gpm_p/.git" ]; then'

_gpsu_n="$(live_src "$CORE" | grep -cF 'if [ -L "$_gpsu_tmp" ]; then' || true)"
_gpm_n="$(live_src "$CORE" | grep -cF 'if [ -L "$_gpm_tmp" ]; then' || true)"
if [ "${_gpsu_n:-0}" -eq 5 ] && [ "${_gpm_n:-0}" -eq 5 ]; then
    pass "#1023: all five per-act rechecks present in both spans (write/chown/chmod/setfacl/mv) (Q4)"
else
    fail "#1023 per-act recheck counts (module ${_gpsu_n:-0}/5, project ${_gpm_n:-0}/5) (Q4)"
fi

_gpsu_lines="$(live_src "$CORE" | grep -nF -e 'if [ -L "$_gpsu_tmp" ]; then' -e 'mv -f "$_gpsu_tmp" "$_gpsu_g"' || true)"
_gpm_lines="$(live_src "$CORE" | grep -nF -e 'if [ -L "$_gpm_tmp" ]; then' -e 'mv -f "$_gpm_tmp" "$_gpm_p/.git"' || true)"
_gpsu_first="$(printf '%s\n' "${_gpsu_lines:-}" | head -1 | cut -d: -f1)"
_gpsu_last="$(printf '%s\n' "${_gpsu_lines:-}" | grep -F 'if [ -L' | tail -1 | cut -d: -f1)"
_gpsu_mv="$(printf '%s\n' "${_gpsu_lines:-}" | grep -F 'mv -f' | cut -d: -f1)"
_gpm_first="$(printf '%s\n' "${_gpm_lines:-}" | head -1 | cut -d: -f1)"
_gpm_last="$(printf '%s\n' "${_gpm_lines:-}" | grep -F 'if [ -L' | tail -1 | cut -d: -f1)"
_gpm_mv="$(printf '%s\n' "${_gpm_lines:-}" | grep -F 'mv -f' | cut -d: -f1)"
if [ -n "${_gpsu_first:-}" ] && [ -n "${_gpsu_mv:-}" ] &&
    [ "${_gpsu_first:-0}" -lt "${_gpsu_mv:-0}" ] && [ "${_gpsu_last:-0}" -lt "${_gpsu_mv:-0}" ] &&
    [ -n "${_gpm_first:-}" ] && [ -n "${_gpm_mv:-}" ] &&
    [ "${_gpm_first:-0}" -lt "${_gpm_mv:-0}" ] && [ "${_gpm_last:-0}" -lt "${_gpm_mv:-0}" ]; then
    pass "#1023: every per-act recheck sits ahead of its span's mv (order pins, Q4)"
else
    fail "#1023 recheck order (module first=${_gpsu_first:-} last=${_gpsu_last:-} mv=${_gpsu_mv:-} / project first=${_gpm_first:-} last=${_gpm_last:-} mv=${_gpm_mv:-}) (Q4)"
fi

# --- #1174: both pointer stagings register with the context registry --
# (from pr-01165 round 1 D4) Without the call an INT/TERM between the
# staging mktemp and the rename strands the .git.opkXXXXXX temp in the
# dev's project dir, where no later run sweeps it; the guard keeps a
# trap-less sourcing context a no-op (#1013 a A1 shape).
check_live "#1174: the module-pointer staging registers with the context registry (#1013 a A1 shape)" \
    "$CORE" -qF '_tmp_track "$_gpsu_tmp"'
check_live "#1174: the project-pointer staging registers with the context registry (#1013 a A1 shape)" \
    "$CORE" -qF '_tmp_track "$_gpm_tmp"'

# --- 9. render-strip twins (#931) --------------------------------------------------
# The third batch's sweep arms a display twin at every conf/fs-derived
# render the census folded into the issue: failure/skip rows render the
# tr -d '\000-\037\177' scrub, the raw value stays the gate/op operand.
# The values are genuinely exposed (provenance verified per cluster): the
# enumeration reader refuses newline paths only, _gp_pform_ok's space/
# glob classes do not match ESC, and _gp_var quote-strips the conf raw.
# Behavioral legs drive an ESC-bearing path through the migrate, nail,
# worktree-reg and storage rows; presence pins hold the twin arms; the
# col-0 anchors pin the nail continuations' wrap bytes (the #1012 i AJ2
# completion).
_esc=$(printf '\033')

# behavioral: an ESC-bearing project path migrates clean — the rows
# render the scrubbed path and no control byte reaches the output.
_r9="$WORK/roots/r9"
_mkrepo "$_r9/esc${_esc}x"
printf '%s\n' "$_r9" >"$CONF"
_gp9_rc=0
_gp9_out=$(_core_run '_gp_migrate_one "$WORK/roots/r9/esc${_esc}x" yes') || _gp9_rc=$?
if [ "$_gp9_rc" = 0 ] &&
    printf '%s' "$_gp9_out" | grep -qF "migrated: $_r9/escx" &&
    ! printf '%s' "$_gp9_out" | grep -qF "$_esc"; then
    pass "render-strip: an ESC-bearing project migrates, its rows render scrubbed (#931)"
else
    fail "render-strip migrate leg (rc=$_gp9_rc out=$(printf '%s' "$_gp9_out" | od -c | head -3))"
fi

# behavioral: the nail symlink decline renders the scrubbed project path.
mkdir -p "${_r9:?}/na${_esc}il"
ln -s "$WORK/storage/absent9.git" "${_r9:?}/na${_esc}il/.git"
_gp9_rc=0
_gp9_out=$(_core_run '_gp_nail_one "$WORK/roots/r9/na${_esc}il" "$WORK/storage/absent9.git"') || _gp9_rc=$?
if [ "$_gp9_rc" = 1 ] &&
    printf '%s' "$_gp9_out" | grep -qF "not nailing: .git is a symlink (not ours): $_r9/nail" &&
    ! printf '%s' "$_gp9_out" | grep -qF "$_esc"; then
    pass "render-strip: the nail decline row renders the scrubbed path (#931)"
else
    fail "render-strip nail leg (rc=$_gp9_rc out=$(printf '%s' "$_gp9_out" | od -c | head -3))"
fi

# behavioral: the worktree-registration decline — the per-row
# discriminator for the wrapped strip continuation (#1012 i AJ2: the
# fragment pins alone could not tie the strip to THIS row). The ESC
# rides the POINTER CONTENT (the gitdir the row renders), not the
# project path — the raw byte would reach the terminal verbatim.
mkdir -p "${_r9:?}/wtx" "$WORK/storage/wtreg9.git/worktrees/w1"
printf 'gitdir: %s\n' "$WORK/storage/wtreg${_esc}9.git/worktrees/w1" >"${_r9:?}/wtx/.git"
_gp9_rc=0
_gp9_out=$(_core_run '_gp_nail_one "$WORK/roots/r9/wtx" "$WORK/storage/wtreg${_esc}9.git/worktrees/w1"') || _gp9_rc=$?
if [ "$_gp9_rc" = 1 ] &&
    printf '%s' "$_gp9_out" | grep -qF "not nailing: worktree registration (the main project owns it): $WORK/storage/wtreg9.git/worktrees/w1" &&
    ! printf '%s' "$_gp9_out" | grep -qF "$_esc"; then
    pass "render-strip: the worktree-reg decline row renders the scrubbed gitdir (#931, #1012 i AJ2)"
else
    fail "render-strip worktree-reg leg (rc=$_gp9_rc out=$(printf '%s' "$_gp9_out" | od -c | head -3))"
fi

# behavioral: the storage kv twin — a GP_STORAGE override whose value
# carries ESC renders scrubbed in the configured-but-missing row (the
# on-side twin's status-side counterpart, #1012 i AI5's family).
_gp9_rc=0
_gp9_out=$(_core_run 'GP_STORAGE="$WORK/stor${_esc}x"; git_protection_cli status') || _gp9_rc=$?
if printf '%s' "$_gp9_out" | grep -qF "configured but missing: $WORK/storx" &&
    ! printf '%s' "$_gp9_out" | grep -qF "$_esc"; then
    pass "render-strip: the status storage row renders the scrubbed GP_STORAGE (#931)"
else
    fail "render-strip storage leg (out=$(printf '%s' "$_gp9_out" | od -c | head -3))"
fi

# behavioral: the storage-child decline row — the #1012 a A11-shaped
# survivor the round-a review caught (A1): the row's project half
# renders raw although the twin sits 19 lines above. The ESC rides the
# PROJECT PATH this row renders; the gitdir half is a non-storage
# target (the ordinary foreign-pointer shape).
mkdir -p "${_r9:?}/ns${_esc}x"
printf 'gitdir: %s\n' "$WORK/elsewhere9.git" >"${_r9:?}/ns${_esc}x/.git"
_gp9_rc=0
_gp9_out=$(_core_run '_gp_nail_one "$WORK/roots/r9/ns${_esc}x" "$WORK/elsewhere9.git"') || _gp9_rc=$?
if [ "$_gp9_rc" = 1 ] &&
    printf '%s' "$_gp9_out" | grep -qF "not nailing: $_r9/nsx/.git does not point at a storage child" &&
    ! printf '%s' "$_gp9_out" | grep -qF "$_esc"; then
    pass "render-strip: the storage-child decline row renders the scrubbed project (#1066 a A1)"
else
    fail "render-strip storage-child leg (rc=$_gp9_rc out=$(printf '%s' "$_gp9_out" | od -c | head -3))"
fi

# twin-arm presence pins (one per cluster — a deleted arm reds).
check_live "render-strip: heal gitdir twin armed (#931)" \
    "$CORE" -qF '_gph_gd_show="$(printf'
check_live "render-strip: rollback twins armed (#931)" \
    "$CORE" -qF '_gpb_gd_show="$(printf'
check_live "render-strip: rollback project twin armed (#1066 a A11)" \
    "$CORE" -qF '_gpb_p_show="$(printf'
check_live "render-strip: unnest twins armed (#931)" \
    "$CORE" -qF '_gpun_t_show="$(printf'
check_live "render-strip: unnest project twin armed (#1066 a A11)" \
    "$CORE" -qF '_gpun_p_show="$(printf'
check_live "render-strip: module walk twin armed (#931)" \
    "$CORE" -qF '_gpsu_p_show="$(printf'
check_live "render-strip: module gitdir twin armed in the walk loop (#931)" \
    "$CORE" -qF '_gpsu_g_show="$(printf'
check_live "render-strip: module dir twin armed (#1066 a A11)" \
    "$CORE" -qF '_gpsu_d_show="$(printf'
check_live "render-strip: module config twin armed (#1066 a A11)" \
    "$CORE" -qF '_gpsu_cfg_show="$(printf'
# #1195 row 31 (PR #1266 round a M1): the "before the gates" claim as
# an NR-compare order pin (the #1023 shape) — the migrate project twin
# must be armed before the first gate refusal that renders it, so even
# refused spellings render clean (#931). Variable-qualified needles
# (the bare fragments match 2 lines each). Missing anchor reds loud.
_gpt_lines="$(live_src "$CORE" | grep -nF \
    -e '_gpm_p_show="$(printf' \
    -e 'not an absolute path: $_gpm_p_show' || true)"
_gpt_twin="$(printf '%s\n' "${_gpt_lines:-}" | grep -F '_gpm_p_show="$(printf' | cut -d: -f1)"
_gpt_gate="$(printf '%s\n' "${_gpt_lines:-}" | grep -F 'not an absolute path: $_gpm_p_show' | cut -d: -f1)"
if [ -n "${_gpt_twin:-}" ] && [ -n "${_gpt_gate:-}" ] &&
    [ "${_gpt_twin:-0}" -lt "${_gpt_gate:-0}" ]; then
    pass "render-strip: migrate project twin armed before the gates (order pin, #931)"
else
    fail "render-strip: migrate project twin order (twin=${_gpt_twin:-} gate=${_gpt_gate:-}) (#931)"
fi
check_live "render-strip: migrate storage target twin armed (#931)" \
    "$CORE" -qF '_gpm_tgt_show="$(printf'
check_live "render-strip: nail project twin armed (#931)" \
    "$CORE" -qF '_gpn_p_show="$(printf'
check_live "render-strip: nail-path twin armed (#931)" \
    "$CORE" -qF '_gpnp_p_show="$(printf'
check_live "render-strip: status storage twin armed (#931)" \
    "$CORE" -qF '_gpst_stor_show="$(printf'
# representative row fragments (the renders carry the twin).
check_live "render-strip: migrate refusal row renders the twin (#931)" \
    "$CORE" -qF 'not an absolute path: $_gpm_p_show'
check_live "render-strip: migrate skip row renders the twin (#931)" \
    "$CORE" -qF 'skip: not a directory: $_gpm_p_show'
check_live "render-strip: migrate mv-failure row renders both twins (#931)" \
    "$CORE" -qF 'mv failed: $_gpm_p_show/.git -> $_gpm_tgt_show'
check_live "render-strip: rollback hint rows render the twins (#931)" \
    "$CORE" -qF 'ROLLBACK INCOMPLETE: $_gpb_gd_show is still external'
check_live "render-strip: worktree-repair row renders the twins (#931)" \
    "$CORE" -qF 'worktree repair failed for $_gpm_wt_show -- check: git --git-dir=$_gpm_tgt_show worktree list'
check_live "render-strip: chattr decline row renders the twin (#931)" \
    "$CORE" -qF 'chattr +i failed on $_gpn_p_show/.git'
check_live "render-strip: nail verdict row renders the twin (#931)" \
    "$CORE" -qF 'nailed: $_gpnp_p_show"'
check_live "render-strip: worktree enumeration warn strips its arg (#931)" \
    "$CORE" -qF 'enumeration failed on $(printf'
check_live "render-strip: adopt CLI refusal strips the operand (#931)" \
    "$CORE" -qF 'adopt needs an absolute project path (got: $(printf'
check_live "render-strip: nail CLI refusal strips the operand (#1066 a A11)" \
    "$CORE" -qF 'nail needs an absolute project path (got: $(printf'
check_live "render-strip: revert CLI refusal strips the operand (#1066 a A11)" \
    "$CORE" -qF 'revert needs --all or an absolute project path (got: $(printf'
check_live "render-strip: module pointer write row strips the temp (#1066 a A11)" \
    "$CORE" -qF 'module pointer write failed: $(printf'
check_live "render-strip: adopt storage-missing row strips the value (#931)" \
    "$CORE" -qF 'storage missing: $(printf '\''%s'\'' "$_gpad_stor" | tr -d'
# col-0 wrap anchors over the nail continuations (#1012 i AJ2): a
# re-indent puts its bytes INSIDE the rendered message — the anchor reds
# where the plain fragment needle stays green. The `(`-led anchor
# discriminates the no-storage-child row; the bare anchor covers the
# worktree-reg/submodule family, whose per-row leg is the behavioral
# worktree-reg pin above.
check_live "render-strip: nail no-storage-child continuation sits at column 0 (#1012 i AJ2)" \
    "$CORE" -qE '^\(\$\(printf '\''%s'\'' "\$_gpn_gd"'
check_live "render-strip: nail registration continuations sit at column 0 (#1012 i AJ2)" \
    "$CORE" -qE '^\$\(printf '\''%s'\'' "\$_gpn_gd"'

# --- docs: the sharing-group naming (#996 G3) ---------------------------------------
# Since #932 the storage side resolves the sharing group through the
# agent user's LIVE primary group; the how-to page named the literal
# `opencode` in three places and an operator diffing ls -ln against it
# read every kit-written group as drift. The docs claims below are the
# canonical raw docs-pin shape (markdown exemption, #472 — fragments
# verified single-line against the page's wrap).
DOCS_GP_HOWTO="$SCRIPT_DIR/../../docs/how-to/git-protection.md"
check "docs: the storage constraints name the live primary group (#996 G3)" \
    grep -qF -- '**live primary group**' "$DOCS_GP_HOWTO"
check "docs: the pointer ownership rows name the agent-group placeholder (#996 G3)" \
    grep -qF -- '<developer>:<agent-group> 664' "$DOCS_GP_HOWTO"
check "docs: the storage-parent constraint discloses the skip warning" \
    grep -qF -- 'prints a skip warning naming the parent' "$DOCS_GP_HOWTO"
# The #1291 boundary sentences ride the same raw docs-pin shape (cC10):
# fragments verified single-line against the page's wrap.
check "docs: the hardlink bullet discloses the walk-position boundary (#1291 c C10)" \
    grep -qF -- 'follows the re-own walk' "$DOCS_GP_HOWTO"
check "docs: the hardlink bullet discloses the stat boundary (#1291 c C10)" \
    grep -qF -- 'up to each gate' "$DOCS_GP_HOWTO"
check "docs: the hardlink bullet names the symlink-swap refusal row (#1291 e C3)" \
    grep -qF -- 'modules pin refused: entry swapped to a symlink' "$DOCS_GP_HOWTO"
# The #1297 caught-bound/skip disclosures ride the same raw docs-pin
# shape: fragments verified single-line against the page's wrap.
check "docs: the hardlink bullet bounds the caught claim to the gated pins (#1297)" \
    grep -qF -- 'but only the gated operands are' "$DOCS_GP_HOWTO"
check "docs: the hardlink bullet names the transient loop's silent skip (#1297)" \
    grep -qF -- 'silently skipped by the storage' "$DOCS_GP_HOWTO"
# The user-facing-output rule (conventions.md "Script output style",
# #1291 e C1): rows carry no issue IDs or round cites — the targeted
# absence pins the exact regression this wave shipped (a broad cite
# sweep would false-red the legal comment cites).
check_absent "the shipped post-chmod warn row carries no round cite (conventions.md Script output style, #1291 e C1)" \
    "$CORE" -F -- '(#1291 d C2)'

suite_done "git-protection core tests"
