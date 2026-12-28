#!/bin/sh
# Unit tests for sh/sudoers-deploy.sh (0.0.41b wave): the shared sudoers
# pipeline that replaced the triple duplication in install.sh, config.sh
# and update.sh.
#   - happy path: DEFAULT_USER substituted, visudo ran on the RENDERED
#     file, installed mode 440 into CONFDIR, symlinked into sudoers.d,
#     legacy pre-0.0.10 name removed
#   - invalid user charset (sed-interpolated into sudoers) rejected,
#     nothing deployed
#   - missing template rejected, nothing deployed
#   - visudo rejection deploys NOTHING (the 0.0.38 S1 contract: a broken
#     file in /etc/sudoers.d makes sudo itself refuse to run)
#   - the mktemp scratch is gone on every exit path
# Runs as the CURRENT user (SD_SUDO="" + temp CONFDIR/sudoers.d + a
# PATH-stubbed visudo) — no root.
# Run: sh tests/unit/test-sudoers-deploy.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
LIB="$REPO/files/opencode-permissions-kit-lib/sh/sudoers-deploy.sh"
TEMPLATE_SRC="$REPO/files/opencode-permissions-kit-lib/templates/sudoers.template"
# Shared harness (issue #394): pass/fail, colors, counters live in
# lib/harness.sh now. The local check() below deliberately SHADOWS the
# harness form -- it suppresses the checked command's output; keep it
# (review #398 a F2: the shadow is intentional, the generic wording was
# false here).
. "$SCRIPT_DIR/lib/harness.sh"

# AE6 (issue #1012 e): the REFUSAL row renders the REJECTED value
# stripped (the #846 idiom) — the one render whose input is unvalidated
# by definition; the post-gate rows render the charset-clean value raw
# by design (the gate guarantees printable bytes there). Both legs:
# the arming and the render spelling. (Placed AFTER the harness source:
# the first draft sat before it and check_live was not found — the
# pins died rc 127 and the suite stayed green, the L4 shape caught
# in this wave's own log review.)
check_live "sudoers-deploy refusal row renders the stripped user (#1012 e AE6)" \
    "$LIB" -qF "invalid DEFAULT_USER '\$_sd_user_show'"
check_live "sudoers-deploy arms the refusal display twin (#1012 e AE6)" \
    "$LIB" -qF '_sd_user_show="$(printf'
# AF3 (issue #1012 f): the refusal renderer is printf %s (backslash-safe
# under dash) — a plain echo would re-materialize \033-style escapes
# the strip deliberately leaves alone.
check_live "sudoers-deploy refusal row renders via printf %s (#1012 f AF3)" \
    "$LIB" -qF 'printf '"'"'%s\n'"'"' "error: invalid DEFAULT_USER'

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
    echo "sudoers-deploy tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
CONF="$WORK/conf"
SDD="$WORK/sudoers.d"
mkdir -p "$SDD"

# visudo stub: rejects a file containing the marker line REJECT (lets
# individual tests force the validation failure), accepts everything
# else. Counts invocations so the tests can assert it RAN.
VISUDO="$WORK/visudo"
cat >"$VISUDO" <<'EOF'
#!/bin/sh
# test stub: visudo -c -f <file>
[ "$1" = "-c" ] && [ "$2" = "-f" ] && [ $# -eq 3 ] || exit 2
echo run >> "$VISUDO_RUNS"
if grep -q '^REJECT' "$3"; then exit 1; fi
exit 0
EOF
chmod +x "$VISUDO"
VISUDO_RUNS="$WORK/visudo-runs"
export VISUDO_RUNS
: >"$VISUDO_RUNS"

# The template under test: same shape as the shipped one (DEFAULT_USER
# placeholders). The shipped template is used as-is; a reject variant
# renders invalid content via a prepended marker.
TPL="$WORK/sudoers.template"
cp "$TEMPLATE_SRC" "$TPL"

# test env: no sudo, stubbed visudo, redirected dirs
sd_env() {
    SD_SUDO="" SD_VISUDO="$VISUDO" SD_CONF_DIR="$CONF" SD_SUDOERS_D="$SDD"
}

# --- 1. happy path ---------------------------------------------------------

rm -rf "$CONF"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "happy path: rc=0" ;; *) fail "happy path: rc (got [$_sd_out])" ;; esac
check "happy path: CONFDIR/sudoers installed" test -f "$CONF/sudoers"
check "happy path: mode 440" sh -c "[ \"\$(stat -c %a \"$CONF/sudoers\")\" = 440 ]"
check "happy path: DEFAULT_USER substituted" grep -q alice "$CONF/sudoers"
check_absent "happy path: placeholder gone" "$CONF/sudoers" -q DEFAULT_USER
check "happy path: sudoers.d symlink" test -L "$SDD/opencode-permissions-kit"
check "happy path: symlink points at CONFDIR/sudoers" \
    sh -c "[ \"\$(readlink \"$SDD/opencode-permissions-kit\")\" = \"$CONF/sudoers\" ]"
check "happy path: visudo ran on the rendered file" test -s "$VISUDO_RUNS"

# --- 1b. the git heal grant line renders (#671) ----------------------------
# The template must carry the heal grant exactly once, RunAs root
# (every other kit grant runs as the opencode user), naming the exact
# heal script path with the any-args wildcard the hooks need (they
# pass the resolved gitdir).
check "git-heal grant: RunAs-root line for the heal script renders" \
    grep -q '^alice ALL=(root) NOPASSWD: /usr/local/lib/opencode-permissions-kit/git-heal/heal-index-head \*$' \
    "$CONF/sudoers"
_gh_grants=$(grep -c 'heal-index-head' "$CONF/sudoers" || true)
if [ "$_gh_grants" = 1 ]; then
    pass "git-heal grant: exactly one heal grant line (#671)"
else
    fail "git-heal grant: expected exactly 1 heal grant line, found $_gh_grants (#671)"
fi

# --- 1c. env posture pinned: env_reset + !setenv (#677 WO-1) ----------------
# The kit's fragment must not lean on sudo's compiled-in defaults for
# the env posture: an admin edit or another sudoers.d fragment flipping
# env_reset (or enabling setenv) would reopen GH_* env smuggling into
# the root heal. Exact-count pins (not bare presence): a duplicated or
# missing Defaults block reddens either way. Note the visudo above is a
# STUB — real syntax validation of the rendered lines happens inside
# the e2e container install legs (the deploy pipeline's visudo,
# sh/sudoers-deploy.sh); these pins only hold the rendered shape.
_envreset=$(grep -c '^Defaults env_reset$' "$CONF/sudoers" || true)
if [ "$_envreset" = 1 ]; then
    pass "env posture: exactly one 'Defaults env_reset' (#677 WO-1)"
else
    fail "env posture: expected 1 'Defaults env_reset', found $_envreset (#677 WO-1)"
fi
_nosetenv=$(grep -c '^Defaults !setenv$' "$CONF/sudoers" || true)
if [ "$_nosetenv" = 1 ]; then
    pass "env posture: exactly one 'Defaults !setenv' (#677 WO-1)"
else
    fail "env posture: expected 1 'Defaults !setenv', found $_nosetenv (#677 WO-1)"
fi
# Raw per the harness absence contract (harness.sh: "RAW, never
# ridden -- a commented-out forbidden line still counts",
# conventions.md "Source-counting pins"): no uppercase SETENV anywhere
# in the fragment -- grant tags AND commented-out sabotage shapes
# count. The template's prose says lowercase "setenv" by contract of
# this pin (#726 a Q2).
check_absent "env posture: no SETENV tag anywhere in the fragment (#726 a Q2)" \
    "$CONF/sudoers" -q SETENV

# --- 1d. env_keep is command-scoped (#679) ---------------------------------
# The keep must ride a Cmnd_Alias whose ONLY member is the wrapper's exec
# target (the real binary under bin/opencode) — the per-rule audit found
# the other grants need none of the four vars. Exact-count pins lock the
# rendered shape; the absence pins reddens any re-globalized keep. The
# absence and member pins run over a CONTINUATION-JOINED view of the
# fragment: alias widening and merged Defaults ride backslash
# continuations, and the physical-line grep stayed green over a two-line
# widened alias (sabotage cycle B, 2026-11-22) — the pins must see the
# LOGICAL line. Commented-out sabotage shapes count too (harness
# absence contract).
_scoped_keep=$(grep -c '^Defaults!OPK_ENV_CMNDS env_keep += "DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME"$' "$CONF/sudoers" || true)
if [ "$_scoped_keep" = 1 ]; then
    pass "env_keep scoping: exactly one Defaults!OPK_ENV_CMNDS keep line (#679)"
else
    fail "env_keep scoping: expected 1 Defaults!OPK_ENV_CMNDS keep line, found $_scoped_keep (#679)"
fi
_alias_line=$(grep -c '^Cmnd_Alias OPK_ENV_CMNDS = /usr/local/lib/opencode-permissions-kit/bin/opencode \*$' "$CONF/sudoers" || true)
if [ "$_alias_line" = 1 ]; then
    pass "env_keep scoping: alias names exactly the wrapper exec target (#679)"
else
    fail "env_keep scoping: expected 1 exact wrapper-only alias line, found $_alias_line (#679)"
fi
sed -e ':a' -e '/\\$/N' -e 's/\\\n[[:space:]]*//' -e 'ta' "$CONF/sudoers" >"$WORK/sudoers-joined"
# Class pin (#733 round a B2+C1, b D2): every live Defaults mention of
# env_keep except the ONE sanctioned scoped line must be absent. The
# view is comment-stripped BEFORE joining (a backslash-ending comment
# would textually swallow a following live line in a plain join —
# comments are not live sudoers, but the join is textual) and joined
# (merged and widened shapes ride continuations). The class leg counts
# OCCURRENCES, not lines (b D2): a rogue keep backslash-glued onto the
# sanctioned line makes one physical line with two env_keep mentions —
# occurrences 2 vs sanctioned lines 1 reds it (every such glue shape is
# also sudoers-invalid, caught by the real-visudo e2e install legs; the
# occurrence count closes it for the stubbed unit leg too). Catches
# global, user-, host-, runas-scoped, merged-negation (Defaults
# !setenv,env_keep — the shape the old ^Defaults[^!]* pin could not
# cross) and second-alias/second-keep additions, none of which the
# exact-text count pins alone see.
grep -v '^[[:space:]]*#' "$CONF/sudoers" |
    sed -e ':a' -e '/\\$/N' -e 's/\\\n[[:space:]]*//' -e 'ta' >"$WORK/sudoers-class"
_env_class=$(grep -o 'env_keep' "$WORK/sudoers-class" | wc -l)
_env_sanctioned=$(grep -cF 'Defaults!OPK_ENV_CMNDS env_keep += "DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME"' "$WORK/sudoers-class" || true)
if [ "$_env_class" = "$_env_sanctioned" ] && [ "$_env_sanctioned" -ge 1 ]; then
    pass "env_keep scoping: no Defaults env_keep occurrence outside the sanctioned scoped line (#679, #733 a B2+C1, b D2)"
else
    fail "env_keep scoping: expected sanctioned-only env_keep, class-occurrences=$_env_class sanctioned=$_env_sanctioned (#679, #733 a B2+C1, b D2)"
fi
check_absent "env_keep scoping: socket-check NOT in the alias (#679 audit: argv-only)" \
    "$WORK/sudoers-joined" -q 'OPK_ENV_CMNDS = .*socket-check'
check_absent "env_keep scoping: cwd-check NOT in the alias (#679 audit: argv-only)" \
    "$WORK/sudoers-joined" -q 'OPK_ENV_CMNDS = .*cwd-check'
check_absent "env_keep scoping: ddev-as-opencode NOT in the alias (#679 audit: re-derives env)" \
    "$WORK/sudoers-joined" -q 'OPK_ENV_CMNDS = .*ddev-as-opencode'
check_absent "env_keep scoping: heal-index-head NOT in the alias (#679 audit: RunAs-root chown helper)" \
    "$WORK/sudoers-joined" -q 'OPK_ENV_CMNDS = .*heal-index-head'

# --- 2. legacy name cleanup (#746 round a A1 / #748: link-target-gated) --------

# The legacy cleanup is GATED since #748: only a symlink pointing into
# the legacy conf dir (/etc/opencode/*) is kit-owned. A regular file at
# the generic name (the #748 finding's admin drop-in) must SURVIVE —
# the former pin asserted its deletion, which was the finding.
rm -rf "$CONF"
touch "$SDD/opencode"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
) 2>"$WORK/legacy-foreign.err"
check "legacy: foreign regular file at sudoers.d/opencode kept (#748)" test -e "$SDD/opencode"
check "legacy: foreign file announced as not kit-owned (#748)" \
    grep -qF "$SDD/opencode is not kit-owned — left untouched." "$WORK/legacy-foreign.err"

# The kit-owned shape: a legacy symlink INTO the legacy conf dir goes.
# The /etc/opencode/sudoers target literal is a BOUND row (referenced-path
# rule's subject carve-out, #1252): sudoers_deploy classifies the link
# against the hard-coded /etc/opencode/ prefix in shipped bytes
# (sudoers-deploy.sh), so a scratch-owned target would flip the leg into
# the foreign arm.
rm -f "${SDD:?}/opencode"
ln -s /etc/opencode/sudoers "$SDD/opencode"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
# lstat, not -e (#1252): -e follows the link, and the target dangles on
# hosts without the legacy conf — a SURVIVING link passed vacuously
# there; ! -L reds it on every host.
check "legacy: kit symlink to /etc/opencode removed (#748)" test ! -L "$SDD/opencode"

# A foreign symlink target is left untouched with the note. The target
# is the suite's OWN scratch file (#746 b D5): a host path (the first
# draft used /etc/sudoers.d/README) dangles on hosts without it and
# `test -e` false-reds the keep — the CI runner caught exactly that.
touch "$WORK/foreign-sudoers-target"
rm -f "${SDD:?}/opencode"
ln -s "$WORK/foreign-sudoers-target" "$SDD/opencode"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
) 2>"$WORK/legacy-foreignlink.err"
check "legacy: foreign symlink target kept (#748)" test -e "$SDD/opencode"
check "legacy: foreign symlink announced (#748)" \
    grep -qF "$SDD/opencode is not kit-owned — left untouched." "$WORK/legacy-foreignlink.err"
rm -f "${SDD:?}/opencode"

# --- 2b. foreign-name gate at the sudoers.d kit name (issue #933 S1) --------
# The bare ln -sf silently replaced a foreign REGULAR file at the kit's
# sudoers.d name (an admin's narrowed standalone copy) on every
# install/update. The gate classifies BEFORE the conf-side deploy:
# kit-owned = absent, the kit-target symlink, or a byte-identical
# regular file; anything foreign survives with a loud refusal, rc 1,
# and NOTHING is deployed.

rm -rf "$CONF"
# The happy-path section left the kit link at the name — remove it
# FIRST: the printf fixture would otherwise write THROUGH it (the
# link then dangles at exactly the kit target and the classify reads
# it as owned).
rm -f "${SDD:?}/opencode-permissions-kit"
printf '%s\n' 'alice narrowed' >"$SDD/opencode-permissions-kit"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
) 2>"$WORK/fn-gate.err"
case "$_sd_out" in
    *rc=1*) pass "foreign-name: divergent file refused (rc=1, #933 S1)" ;;
    *) fail "foreign-name: divergent file rc (got [$_sd_out]) (#933 S1)" ;;
esac
check "foreign-name: the foreign regular file survives (#933 S1)" \
    test -f "$SDD/opencode-permissions-kit"
check "foreign-name: refusal names the kit sudoers.d name (#933 S1)" \
    grep -qF "opencode-permissions-kit is not kit-owned" "$WORK/fn-gate.err"
check "foreign-name: nothing deployed (gate precedes the conf deploy, #933 S1)" \
    test ! -e "$CONF/sudoers"
rm -f "${SDD:?}/opencode-permissions-kit"

# The byte-identical arm: a regular file carrying exactly the rendered
# grant IS the kit grant (the openchamber content-divergence shape) —
# the deploy claims the name and makes it the kit link again.
rm -rf "$CONF"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
check "foreign-name: first deploy created the kit link" test -L "$SDD/opencode-permissions-kit"
_grant="$(cat "$CONF/sudoers")"
rm -f "${SDD:?}/opencode-permissions-kit"
printf '%s\n' "$_grant" >"$SDD/opencode-permissions-kit"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
case "$_sd_out" in
    *rc=0*) pass "foreign-name: byte-identical file claimed (rc=0, #933 S1)" ;;
    *) fail "foreign-name: identical file rc (got [$_sd_out]) (#933 S1)" ;;
esac
check "foreign-name: identical file is now the kit symlink (#933 S1)" \
    test -L "$SDD/opencode-permissions-kit"
# The kit-target symlink arm: a further re-run re-links idempotently.
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
case "$_sd_out" in
    *rc=0*) pass "foreign-name: kit-target symlink re-linked (rc=0, #933 S1)" ;;
    *) fail "foreign-name: kit symlink re-run rc (got [$_sd_out]) (#933 S1)" ;;
esac

# A foreign SYMLINK survives: the target is the suite's own scratch file
# (the #746 b D5 shape — a host path would dangle on CI).
touch "$WORK/fn-foreign-target"
rm -f "${SDD:?}/opencode-permissions-kit"
ln -s "$WORK/fn-foreign-target" "$SDD/opencode-permissions-kit"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
) 2>"$WORK/fn-gate-link.err"
case "$_sd_out" in
    *rc=1*) pass "foreign-name: foreign symlink refused (rc=1, #933 S1)" ;;
    *) fail "foreign-name: foreign symlink rc (got [$_sd_out]) (#933 S1)" ;;
esac
check "foreign-name: foreign symlink survives (#933 S1)" \
    test -L "$SDD/opencode-permissions-kit"
check "foreign-name: foreign symlink refusal names the name (#933 S1)" \
    grep -qF "opencode-permissions-kit is not kit-owned" "$WORK/fn-gate-link.err"

# A planted DIRECTORY at the name refuses too: ln -sf would create the
# link INSIDE it, rc 0 (the #1037 class at the sudoers.d side).
rm -rf "$CONF"
rm -f "${SDD:?}/opencode-permissions-kit"
mkdir -p "$SDD/opencode-permissions-kit"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
) 2>"$WORK/fn-gate-dir.err"
case "$_sd_out" in
    *rc=1*) pass "foreign-name: planted directory refused (rc=1, #933 S1)" ;;
    *) fail "foreign-name: planted dir rc (got [$_sd_out]) (#933 S1)" ;;
esac
check "foreign-name: the plant stays a directory (#933 S1)" \
    test -d "$SDD/opencode-permissions-kit"
check "foreign-name: no link inside the planted dir (#933 S1)" \
    test ! -e "$SDD/opencode-permissions-kit/opencode-permissions-kit"
check "foreign-name: nothing deployed for the planted dir (#933 S1)" \
    test ! -e "$CONF/sudoers"
rmdir "${SDD:?}/opencode-permissions-kit"
rm -rf "$CONF"

# Source pins: the classify chain at the write's authority and the
# refusal row (site-unique needles, the #896 S5 shape).
check_live "sudoers foreign-name gate classifies at the write's authority (#933 S1)" \
    "$LIB" -qF 'if _sd_sudo test -L "$_sd_link" 2>/dev/null; then'
check_live "sudoers foreign-name gate refuses before the conf deploy (#933 S1)" \
    "$LIB" -qF 'the kit grant is NOT active at this name'

# --- 3. invalid user charset ----------------------------------------------

rm -rf "$CONF"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" 'bad;name'
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "charset: rc=1" ;; *) fail "charset: rc (got [$_sd_out])" ;; esac
check "charset: nothing deployed" test ! -e "$CONF/sudoers"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" ""
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "charset: empty user rejected" ;; *) fail "charset: empty user (got [$_sd_out])" ;; esac
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" ALL
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "charset: ALL rejected (0.0.41f S3 — renders valid sudoers)" ;; *) fail "charset: ALL (got [$_sd_out])" ;; esac
check "charset: ALL deploys nothing" test ! -e "$CONF/sudoers"
# #896 (S5), behavioral: the completed idiom refuses the edge shapes
# the bare pattern admitted — a leading dash (`-n`, the flag shape the
# conf's own gate S4 may let through from its pre-fix vintage) and a
# trailing dot render a dash-leading owner token into /etc/sudoers.d;
# the `[.-]`-leading arm catches the dash/dot edge at the render.
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" '-n'
    echo "rc=$?"
)
case "$_sd_out" in
    *rc=1*) pass "charset: leading-dash user rejected (#896 S5)" ;;
    *) fail "charset: leading-dash user (got [$_sd_out]) (#896 S5)" ;;
esac
check "charset: leading-dash deploys nothing (#896 S5)" test ! -e "$CONF/sudoers"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" 'dev.'
    echo "rc=$?"
)
case "$_sd_out" in
    *rc=1*) pass "charset: trailing-dot user rejected (#896 S5)" ;;
    *) fail "charset: trailing-dot user (got [$_sd_out]) (#896 S5)" ;;
esac
check "charset: trailing-dot deploys nothing (#896 S5)" test ! -e "$CONF/sudoers"
# #896 (S5), source pin: the full pattern line (with the deliberate ALL
# arm) is site-unique — the needle ties the behavioral arms to the
# shipped bytes and reds on a leg-only deletion.
check_live "sudoers render gate carries the full idiom with the ALL arm (#896 S5)" \
    "$LIB" -qF "'' | *[!A-Za-z0-9_.-]* | [.-]* | *[.] | ALL)"

# --- 4. missing template ---------------------------------------------------

_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$WORK/does-not-exist" alice
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "missing template: rc=1" ;; *) fail "missing template: rc (got [$_sd_out])" ;; esac

# --- 5. visudo rejection deploys NOTHING -----------------------------------

rm -rf "$CONF"
rm -f "${SDD:?}/opencode-permissions-kit"
TPL_BAD="$WORK/sudoers-bad.template"
{
    echo "REJECT"
    cat "$TPL"
} >"$TPL_BAD"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL_BAD" alice 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "visudo reject: rc=1" ;; *) fail "visudo reject: rc (got [$_sd_out])" ;; esac
case "$_sd_out" in *"nothing was deployed"*) pass "visudo reject: loud message" ;; *) fail "visudo reject: message" ;; esac
check "visudo reject: no CONFDIR/sudoers" test ! -e "$CONF/sudoers"
check "visudo reject: no sudoers.d link" test ! -e "$SDD/opencode-permissions-kit"

# --- 6. scratch cleanup ----------------------------------------------------

# After all paths above the mktemp scratch must be gone: the only files
# left in TMPDIR from this run are the visudo-runs counter (created by
# the test, not the lib) — assert no world-readable opk leftover.
# mindepth 1: $WORK itself is a mktemp dir named tmp.* — the starting
# point must not count as a leftover.
_n_before=$(find "$WORK" -mindepth 1 -name 'tmp.*' | wc -l)
check "scratch: no mktemp leftovers in the test workdir" test "$_n_before" -eq 0

# --- #479 a F18 sweep: sudoers_deploy's mktemp failure names the render ----
# The file-missing arm is loud; a dead TMPDIR must name the interrupted
# sudoers render too (the config.sh #431 family wording). The template
# must EXIST so the pin drives past the file arm into the mktemp arm.
printf 'u-DEFAULT_USER ALL=(ALL) NOPASSWD: /bin/true\n' >"$WORK/f18-template"
SD_RC=0
SD_OUT="$(TMPDIR="$WORK/no-such-tmpdir-f18" sh -c '
    . "$1"
    SD_CONF_DIR="$2/conf" SD_SUDOERS_D="$2/sudoers.d" sudoers_deploy "$2/f18-template" someuser
' _ "$LIB" "$WORK" 2>&1)" || SD_RC=$?
if [ "$SD_RC" -eq 1 ] &&
    printf '%s' "$SD_OUT" | grep -qF 'mktemp failed (is $TMPDIR writable?) — sudoers render NOT applied'; then
    pass "sudoers mktemp failure names the interrupted render (#479 a F18 sweep)"
else
    fail "sudoers mktemp failure must name the render (rc=$SD_RC out=$SD_OUT) (#479 a F18 sweep)"
fi

# --- #1037: planted-directory gate at the sudoers flip ----------------------
# GNU mv with an existing DIRECTORY at the destination relocates the twin
# INSIDE it and returns 0 — the flip "succeeds" with no sudoers at the name
# and the failure arm never fires (#1035 W2 class). The gate must refuse
# loud BEFORE staging: a real dir is planted at the conf name (SD_SUDO=""
# probes with the real test builtin — the same authority the unprivileged
# drive writes through), and the deploy must answer rc 1 with the named
# refusal, leave the plant empty (the twin never relocates inside), stage
# nothing (no .sudoers.* beside it) and never flip the sudoers.d link.
rm -rf "$CONF"
mkdir -p "$CONF/sudoers"
mkdir -p "$WORK/plant-sdd"
_sd_rc=0
_sd_out=$(
    SD_SUDO="" SD_VISUDO="$VISUDO" SD_CONF_DIR="$CONF" SD_SUDOERS_D="$WORK/plant-sdd"
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice 2>&1
    echo "rc=$?"
)
case "$_sd_out" in *rc=1*) pass "planted dir: rc=1 (#1037)" ;; *) fail "planted dir: rc (got [$_sd_out]) (#1037)" ;; esac
case "$_sd_out" in *"is a directory — cannot install sudoers there"*) pass "planted dir: loud message (#1037)" ;; *) fail "planted dir: message (got [$_sd_out]) (#1037)" ;; esac
check "planted dir: the plant stays a directory" test -d "$CONF/sudoers"
check "planted dir: the plant stays empty (no twin inside)" \
    test -z "$(find "$CONF/sudoers" -mindepth 1 -print -quit 2>/dev/null)"
check "planted dir: no stage file beside the plant" \
    test -z "$(find "$CONF" -maxdepth 1 -name '.sudoers.*' -print -quit 2>/dev/null)"
check "planted dir: no sudoers.d link flipped" test ! -e "$WORK/plant-sdd/opencode-permissions-kit"
# Authority pin (the #1036 a V3 shape): the probe rides the write's
# authority — the same _sd_sudo wrapper the flip's mv runs under.
check_live "sudoers gate probes at the write's authority (#1037)" \
    "$LIB" -qF 'if _sd_sudo test -d "$_sd_conf/sudoers"; then'

# --- #1174: the sudoers stage registers with the context registry ----
# (from pr-01165 round 1 D4) The render temp already registered
# (0.0.39e C3); the stage inside the root-only conf dir is the
# no-later-run-cleans class — an INT/TERM between the stage mktemp and
# the mv strands it there (#1013 a A1 shape; the sourcing
# install.sh/update.sh contexts carry the trap).
check_live "#1174: the sudoers stage registers with the context registry (#1013 a A1 shape)" \
    "$LIB" -qF '_tmp_track "$_sd_stage"'

# --- #1232 a R1: the deploy sweeps its conf dir's stale stages first --
# The direct `./config.sh` flow runs the script unprivileged (per-call
# sudo), so a stranded root-owned stage survives that flow's own trap
# cleanup — every deploy run sweeps the conf dir's stale stages first,
# at the write's root authority (the glob expands inside the root
# shell). Static pin + behavioral twin: a stale stage planted in the
# conf dir does not survive the next deploy, and the deploy stays rc 0.
check_live "#1232 a R1: the deploy sweeps its conf dir's stale stages at root authority" \
    "$LIB" -qF 'rm -rf "$1"/.sudoers.*'
rm -rf "$CONF"
mkdir -p "$CONF"
printf 'stale\n' >"$CONF/.sudoers.stale456"
mkdir "$CONF/.sudoers.staledir789"
_sd_out=$(
    sd_env
    export SD_SUDO SD_VISUDO SD_CONF_DIR SD_SUDOERS_D
    # shellcheck disable=SC2030
    . "$LIB"
    sudoers_deploy "$TPL" alice
    echo "rc=$?"
)
case "$_sd_out" in *rc=0*) pass "stale sweep: deploy rc=0" ;; *) fail "stale sweep: rc (got [$_sd_out])" ;; esac
check "stale sweep: the stale stage is gone" test ! -e "$CONF/.sudoers.stale456"
check "stale sweep: the planted stale directory is gone too (rm -rf widening, #1232 c C3)" \
    test ! -e "$CONF/.sudoers.staledir789"
check "stale sweep: the fresh deploy still installed sudoers" test -f "$CONF/sudoers"

# --- #1076 pr 3: the env-seam echo rows (construct + row pins) ---------------
# The three seam twins are vacuous-today (kit defaults ship; operator-only
# reachable) — construct pins on the assignments, row pins per converted
# row (the #1088 a Q4 shape). The two identical "not kit-owned" note rows
# share a count pin (2).
check_live "sudoers template twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_sd_template_show="$(printf'
check_live "sudoers conf twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_sd_conf_show="$(printf'
check_live "sudoers d twin assigned (construct pin, #1076 pr 3)" \
    "$LIB" -Fq '_sd_d_show="$(printf'
check_live "template-missing row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'template not found: $_sd_template_show'
check_live "render-failed row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot render sudoers template: $_sd_template_show'
check_live "mkdir-failed row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot create $_sd_conf_show'
check_live "planted-dir row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq '$_sd_conf_show/sudoers is a directory'
check_live "stage-failed row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot stage sudoers in $_sd_conf_show'
check_live "install-failed row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot install sudoers to $_sd_conf_show'
check_live "link-failed row renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'cannot link sudoers into $_sd_d_show'
check_live "legacy-symlink note renders the twin (row pin, #1076 pr 3)" \
    "$LIB" -Fq 'legacy sudoers symlink ${_sd_d_show}/opencode'
_sd_d_note_n="$(live_src "$LIB" | grep -cF '${_sd_d_show}/opencode is not kit-owned' || true)"
if [ "$_sd_d_note_n" = 2 ]; then
    pass "both not-kit-owned notes render the twin (count pin 2, #1076 pr 3)"
else
    fail "not-kit-owned notes: $_sd_d_note_n of 2 carry the twin spelling (#1076 pr 3)"
fi

# --- summary ---------------------------------------------------------------

echo ""
echo "===================================="
echo "  Passed: $passed  Failed: $failures"
[ "$failures" -eq 0 ] && echo "  All sudoers-deploy tests passed." || exit 1
exit 0
