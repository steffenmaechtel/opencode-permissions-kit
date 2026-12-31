#!/bin/sh
# Unit tests for uninstall.sh (no root, no install needed):
#   - the dry-run arms echo [DRY] + the success lines, nothing executes
#   - root / opencode invocations are refused
#   - project-path screening: system paths from projects.conf are never
#     passed to setfacl/chmod (protects against a tampered conf)
#   - the manual-cleanup hints match what install.sh actually leaves
#     behind (rc lines, deny-all config)
#
# Static extraction where possible; behavioural checks run the script
# with --dry-run against a fake sudo that only logs.
# Since #346 wave 4 the removal sections live in sh/uninstall-core.sh
# (sourced by the entry); lib-level pins live in
# tests/unit/test-uninstall-core.sh, statics below reference both files
# via UNINSTALL/UNINSTALL_CORE (agent/conventions.md, unit-suite path
# variables).
# Run: sh tests/unit/test-uninstall.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
UNINSTALL="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/uninstall.sh"
UNINSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/uninstall-core.sh" # uninstall section lib since #346 wave 4
INSTALL="$SCRIPT_DIR/../../files/install.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh" # install phase lib since #346 wave 3
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(work_new)"

# Fake sudo: logs the command line, always succeeds. Keeps the test
# unprivileged while letting uninstall.sh build its full command list.
cat >"$WORK/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >> "${FAKE_SUDO_LOG:?}"
exit 0
EOF
chmod +x "$WORK/sudo"

# Fake id: the userdel branch is only entered when the opencode user
# exists — true on a dev host with the kit installed, false on a CI
# runner. Pretend it always exists so the removal plan is complete (and
# the test hermetic) on every host. -u/-g also feed the ownership-revert
# capture (issue #74): uid 60000 must flow into the find; the gids stay
# DISTINCT per user (opencode 60002, dev 60001 — 0.0.42h C2) so
# full-script runs never reshape UN_OC_GID == UN_DEV_GID.
cat >"$WORK/id" <<'EOF'
#!/bin/sh
case "$1" in
    -u)  echo 60000 ;;
    -g)  case "$2" in opencode) echo 60002 ;; *) echo 60001 ;; esac ;;
    -gn) case "$2" in opencode) echo opencodegroup ;; *) echo devgroup ;; esac ;;
    *)   exit 0 ;;
esac
EOF
chmod +x "$WORK/id"

# --- 1. guards: refuses root / opencode --------------------------------------

run_uninstall_as() {
    _user="$1"
    shift
    # whoami is hardcoded via a PATH shim; the script reads no other
    # user context before the guard.
    printf '#!/bin/sh\necho %s\n' "$_user" >"$WORK/whoami"
    chmod +x "$WORK/whoami"
    PATH="$WORK:$PATH" FAKE_SUDO_LOG="$WORK/log" sh "$UNINSTALL" --yes "$@" >/dev/null 2>&1
}

if run_uninstall_as root; then
    fail "refuses to run as root"
else
    pass "refuses to run as root"
fi
if run_uninstall_as opencode; then
    fail "refuses to run as the opencode user"
else
    pass "refuses to run as the opencode user"
fi

# --- 2. dry-run executes nothing ----------------------------------------------

printf '#!/bin/sh\necho devuser\n' >"$WORK/whoami"
chmod +x "$WORK/whoami"
rm -f "${WORK:?}/log"
if PATH="$WORK:$PATH" FAKE_SUDO_LOG="$WORK/log" sh "$UNINSTALL" --yes --dry-run >/dev/null 2>&1 &&
    [ ! -e "$WORK/log" ]; then
    pass "--dry-run executes no sudo command (log stayed empty)"
else
    # The credential probe (sudo -n true) is expected and harmless; so are
    # the agents-backup probes (0.0.45c C6 + 0.0.45d W2: sudo ls -A and
    # sudo test -d — read-only, the gate must fail safe in dry-run too),
    # the issue #164 openchamber presence/content probes (sudo test -f +
    # sudo cat — read-only, and deliberately unwrapped so they
    # see the file at the rm's authority), the #198 a W1 legacy
    # sudoers probes (sudo test -L + sudo readlink — same read-only
    # gate-at-the-write's-authority class), the #681 sysctl content
    # probes (sudo test -f / sudo cat / sudo test -e — read-only, same
    # class), the #821 U3 git-heal hooksPath READ probes (sudo git
    # config -f <carrier> core.hooksPath — read-only at the same
    # authority; the anchored shape cannot match an --unset line), and
    # the #924 U1 safe.directory READ probes (sudo -u <agent> -H test
    # -f/-e/-x over the carrier path and every component on it — the
    # #941 a A1 classification walk — plus the git --get-all read,
    # read-only at the AGENT's authority; the
    # anchored shapes cannot match an --unset-all line); any OTHER sudo
    # command in dry-run mode is a bug.
    _destructive="$(grep -vE '^sudo -n true( |$)|^sudo ls -A /home/[^ ]*/\.(agents|claude)$|^sudo test -d /home/[^ ]*/\.(agents|claude)$|^sudo test -L /home/[^ ]*/\.(agents|claude)$|^sudo (test -f|test -e|cat) /etc/openchamber/policy\.json$|^sudo test -L /etc/sudoers\.d/opencode$|^sudo readlink /etc/sudoers\.d/opencode$|^sudo test -L /etc/sudoers\.d/opencode-permissions-kit$|^sudo readlink /etc/sudoers\.d/opencode-permissions-kit$|^sudo test -d /etc/sudoers\.d$|^sudo test -e /etc/sudoers\.d/opencode$|^sudo (test -f|cat|test -e) /etc/sysctl\.d/99-ddev-rootless\.conf$|^sudo git config -f [^ ]+( --get-all)? core\.hooksPath$|^sudo -u [^ ]+ -H test -[efx] [^ ]+$|^sudo -u [^ ]+ -H git -C / config -f [^ ]+ --get-all safe\.directory$' "$WORK/log" 2>/dev/null || true)"
    if [ -z "$_destructive" ]; then
        pass "--dry-run executes no destructive sudo command (only read-only probes)"
    else
        fail "--dry-run executed commands: $_destructive"
    fi
fi

# Issue #164 behavioral: uninstall.sh runs as the developer (root is
# refused above), so the openchamber gate MUST probe through sudo — an
# admin 0700 /etc/openchamber would otherwise hide a kit pin from
# removal. The fake sudo logs the probe in the real call sequence
# (#924 U5: the content read is a sudo cat — the byte-equality compare).
if grep -q '^sudo test -f /etc/openchamber/policy\.json$' "$WORK/log" 2>/dev/null &&
    grep -q '^sudo cat /etc/openchamber/policy\.json$' "$WORK/log" 2>/dev/null; then
    pass "openchamber gate probes via sudo in the real call sequence (issue #164)"
else
    fail "openchamber gate must probe via sudo, not at developer authority (issue #164)"
fi

# #198 a W1 behavioral: the legacy sudoers gate must probe at the rm's
# authority too — /etc/sudoers.d is 0750 on hardened hosts, and a
# developer-blind dir would hide an ACTIVE kit grant from removal. The
# fake sudo exits 0, so both the -L probe and the readlink fire in the
# real call sequence (a plain [ -L ] re-plant drops them from the log).
if grep -q '^sudo test -L /etc/sudoers\.d/opencode$' "$WORK/log" 2>/dev/null &&
    grep -q '^sudo readlink /etc/sudoers\.d/opencode$' "$WORK/log" 2>/dev/null; then
    pass "legacy sudoers gate probes via sudo in the real call sequence (#198 a W1)"
else
    fail "legacy sudoers gate must probe via sudo, not at developer authority (#198 a W1)"
fi

# #681 site 3 behavioral: the sysctl content gate must probe at the
# rm's authority too — an admin-hardened /etc/sysctl.d must not hide a
# kit file from removal, and the developer must not cat a root-owned
# file on his own authority either. The fake sudo exits 0 without
# running cat, so the gate's else arm fires — the PROBE SEQUENCE is
# the assertion here, exactly the #164 shape above.
if grep -q '^sudo test -f /etc/sysctl\.d/99-ddev-rootless\.conf$' "$WORK/log" 2>/dev/null &&
    grep -q '^sudo cat /etc/sysctl\.d/99-ddev-rootless\.conf$' "$WORK/log" 2>/dev/null; then
    pass "sysctl content gate probes via sudo in the real call sequence (#681)"
else
    fail "sysctl content gate must probe via sudo, not at developer authority (#681)"
fi

# --- 3. dry-run plans the removals --------------------------------------------

PLAN="$(PATH="$WORK:$PATH" FAKE_SUDO_LOG="$WORK/log" sh "$UNINSTALL" --yes --dry-run 2>/dev/null || true)"
# /etc/sudoers.d/opencode-permissions-kit moved OUT of the unconditional
# list below (pr-01110 a F2): its rm row is ownership-gated behind sudo
# probes, and the fake sudo logs without answering readlink — the plan
# therefore cannot assert a kit-owned removal here. The PROBE SEQUENCE
# is the assertion (the #198 a W1 / issue #164 shape below): both gate
# probes must appear in the real call sequence.
for want in \
    "/usr/local/lib/opencode-permissions-kit" \
    "/etc/profile.d/opencode-permissions-kit-umask.sh" \
    "/etc/opencode-permissions-kit"; do
    if printf '%s' "$PLAN" | grep -qF -- "$want"; then
        pass "dry-run plans removal of $want"
    else
        fail "dry-run plans removal of $want"
    fi
done
# pr-01110 a F2 behavioral: the kit sudoers.d name is ownership-gated at
# the rm's authority — the -L probe and the readlink fire in the real
# call sequence (the #198 a W1 shape: a developer-blind dir must not
# hide an ACTIVE kit grant from removal).
if grep -q '^sudo test -d /etc/sudoers\.d$' "$WORK/log" 2>/dev/null &&
    grep -q '^sudo test -L /etc/sudoers\.d/opencode-permissions-kit$' "$WORK/log" 2>/dev/null &&
    grep -q '^sudo readlink /etc/sudoers\.d/opencode-permissions-kit$' "$WORK/log" 2>/dev/null; then
    pass "kit sudoers gate probes via sudo in the real call sequence (pr-01110 a F2, b B6 health probe)"
else
    fail "kit sudoers gate must probe via sudo, not at developer authority (pr-01110 a F2, b B6)"
fi
# The wrapper/cli names are KIT-OWNERSHIP-gated since #662 S3 (like the
# xdg-open shim before them, which was never in the list above): their
# [DRY] rows exist only for kit-owned links, so a bare CI runner (no
# kit, names absent) plans NOTHING there and a foreign file at a name
# plans a skip, not a removal. Two-arm, host-state-conditional on the
# SAME predicate the shipped gate uses (symlink into the kit lib tree):
# kit-owned → the row must be planned; anything else (absent, foreign
# file, foreign link) → the row must NOT be. Both arms fail loud in both
# directions — a gate broken to never plan reds on kit hosts, one broken
# to plan unconditionally reds on bare runners.
_tu_owned_link() { # <path>: mirrors un_link_owned (uninstall-core.sh)
    [ -L "$1" ] || return 1
    case "$(readlink -f "$1" 2>/dev/null || true)" in
        /usr/local/lib/opencode-permissions-kit/*) return 0 ;;
    esac
    case "$(readlink "$1" 2>/dev/null || true)" in
        /usr/local/lib/opencode-permissions-kit/*) return 0 ;;
    esac
    return 1
}
for gated in /usr/local/bin/opencode /usr/local/bin/opk; do
    if _tu_owned_link "$gated"; then
        # End-anchored needle (review b B1): the unanchored form
        # substring-matches the legacy-alias row ("rm -f /usr/local/bin/
        # opencode" prefixes ".../opencode-permissions-kit"), which
        # false-greens this arm on alias-bearing hosts and false-reds
        # the not-owned arm.
        if printf '%s\n' "$PLAN" | grep -q -- "rm -f $gated\$"; then
            pass "dry-run plans removal of kit-owned $gated (#662 S3)"
        else
            fail "dry-run plans removal of kit-owned $gated (#662 S3)"
        fi
    else
        if printf '%s\n' "$PLAN" | grep -q -- "rm -f $gated\$"; then
            fail "dry-run must not plan removal of non-kit-owned $gated (#662 S3)"
        else
            pass "dry-run plans nothing for non-kit-owned/absent $gated (#662 S3)"
        fi
    fi
done
if printf '%s' "$PLAN" | grep -qF 'userdel -r'; then
    pass "dry-run plans user removal (userdel -r)"
else
    fail "dry-run plans user removal (userdel -r)"
fi

# --- 3b. legacy pre-0.0.10 artifacts (0.0.43a F5) --------------------------------
# The umask-name cleanup is GONE (#681 site 1): /etc/profile.d/
# opencode-umask.sh is NOT kit-namespaced — its unconditional rm was the
# last ungated deletion of a foreign-nameable path — and its cohort
# (pre-0.0.10, never updatable past 0.0.14) is empty, so a file at the
# old name is foreign by default and the uninstall must plan NOTHING
# for it. The gated legacy removals below stay: they take down ACTIVE
# root grants (sudoers symlink, root-runnable library) the same empty
# cohort could still hold, and their link-target/marker gates carry no
# foreign-file risk — removing them is a different wave's call.
if printf '%s' "$PLAN" | grep -qF -- "/etc/profile.d/opencode-umask.sh"; then
    fail "dry-run must not plan removal of the foreign-nameable legacy umask path (#681 site 1)"
else
    pass "dry-run plans nothing for the legacy umask name (#681 site 1)"
fi
# Static sweep leg (#681 site 1, class sweep): the uninstall lib no
# longer names the legacy path anywhere (the update twin lives in
# test-update-flags.sh).
check_absent "uninstall-core no longer names the legacy umask path (#681 site 1)" \
    "$UNINSTALL_CORE" -qF 'opencode-umask.sh'
# The gated legacy removals (sudoers symlink, /etc/opencode conf files,
# legacy lib dir, sbin helper symlink) branch on the REAL /etc state and
# cannot be staged hermetically — their names and marker gates are pinned
# statically here (the behavior ships via the e2e suites).
for _pin in \
    'sudo test -L /etc/sudoers.d/opencode' \
    '/etc/sudoers.d/opencode' \
    'case "$_un_leg_link" in' \
    '/etc/opencode/*)' \
    'for _un_leg in sudoers install.conf projects.conf setup.conf' \
    '/usr/local/lib/opencode/wrapper' \
    '/usr/local/lib/opencode/protect-projects.sh' \
    'case "$_un_pp_link" in'; do
    if live_src "$UNINSTALL_CORE" | grep -qF -- "$_pin"; then
        pass "legacy removal pinned: $_pin"
    else
        fail "legacy removal pinned: $_pin"
    fi
done
# The generic legacy names must stay MARKER-GATED, never blanket-removed:
# anything else living at /etc/sudoers.d/opencode or /usr/local/lib/opencode
# is not kit-owned.
if live_src "$UNINSTALL_CORE" | grep -qF 'not kit-owned — left untouched' &&
    ! grep -Eq 'rm -rf /etc/opencode($|[^-])' "$UNINSTALL" &&
    ! grep -Eq 'rm -rf /etc/opencode($|[^-])' "$UNINSTALL_CORE"; then
    pass "legacy names are marker-gated (foreign content survives)"
else
    fail "legacy names are marker-gated (foreign content survives)"
fi

# --- 5. cleanup hints match what install.sh leaves behind ----------------------

if live_src "$UNINSTALL" | grep -qF "still contain" && live_src "$UNINSTALL" | grep -qF 'opencode permissions kit'; then
    pass "manual-cleanup section mentions the rc lines"
else
    fail "manual-cleanup section mentions the rc lines"
fi
if live_src "$UNINSTALL" | grep -qF '.config/opencode/opencode.jsonc'; then
    pass "manual-cleanup section mentions the default-user config"
else
    fail "manual-cleanup section mentions the default-user config"
fi
# The backup path hint must match the durable backup root (#370 a I1):
# the entry names /var/backups/opencode-permissions-kit (since #924 U6
# with the WHOLE root enumerated, and since #941 a A4 split — kit
# leaves install-*/update-* are safe to delete, the agent-home copies
# are recovery material to check), and since #961 U4 names all four
# families: the ddev-migration-*/ dumps hold the exported project
# databases — check-first material like the agent-home copies. Neither
# file carries the retired /tmp mktemp shape. The positive legs strip
# comments first (the source-counting rider).
if live_src "$UNINSTALL" |
    grep -qF '/var/backups/opencode-permissions-kit:' &&
    live_src "$UNINSTALL" | grep -qF 'install-* snapshots' &&
    live_src "$UNINSTALL" | grep -qF 'update-* update backups' &&
    live_src "$UNINSTALL" | grep -qF '.agents-backup-* / .claude-backup-*' &&
    live_src "$UNINSTALL" | grep -qF 'check them before deleting' &&
    live_src "$UNINSTALL" | grep -qF 'ddev-migration-* directories' &&
    live_src "$UNINSTALL" | grep -qF 'hold your exported project databases' &&
    live_src "$INSTALL_CORE" |
    grep -qF 'BACKUP_DIR="$_bk_root/install-' &&
    ! grep -qF '/tmp/opencode-install-backup' "$UNINSTALL" &&
    ! grep -qF '/tmp/opencode-install-backup' "$INSTALL" &&
    ! grep -qF '/tmp/opencode-install-backup' "$INSTALL_CORE"; then
    pass "backup paths use the durable /var/backups root"
else
    fail "backup paths use the durable /var/backups root"
fi
# The banner scopes the removal honestly (#961 Q1): the old "removes ALL
# changes" overclaimed — the stays list documents what the run leaves
# behind (backups, RC hook lines, the lockout config, ...), and --yes
# consents past the prompts without changing that. The absence leg is
# the sanctioned raw negative shape — bare grep over the source bytes,
# no live_src (conventions "Source-counting pins": absence pins stay
# un-ridden, a commented-out retired line must keep the pin red —
# the residue class); the pointer legs pin the stays-list reference
# that replaces the overclaim.
if ! grep -qF 'ALL changes' "$UNINSTALL" &&
    live_src "$UNINSTALL" | grep -qF 'stay behind' &&
    live_src "$UNINSTALL" | grep -qF 'docs/how-to/uninstall.md'; then
    pass "banner scopes the removal and points at the stays list (#961 Q1)"
else
    fail "banner scopes the removal and points at the stays list (#961 Q1)"
fi
# Session hint (issue #73): the running shell keeps the ddev function
# (helper deleted), PATH/umask and group membership — the uninstall must
# tell the user to restart the terminal.
if live_src "$UNINSTALL" | grep -q 'Restart your terminal'; then
    pass "final output tells the user to restart the terminal (issue #73)"
else
    fail "final output tells the user to restart the terminal (issue #73)"
fi

# Unknown options are rejected loudly (0.0.44a V7): `--dryrun --yes`
# (typo) used to silently drop --dryrun and run a REAL unprompted
# uninstall — the arg loop now dies on unknowns like every sibling.
u7_rc=0
u7_out=$(PATH="$WORK:$PATH" sh "$UNINSTALL" --dryrun --yes 2>&1 >/dev/null) || u7_rc=$?
if [ "$u7_rc" -eq 1 ] && printf '%s' "$u7_out" | grep -q 'unknown option: --dryrun'; then
    pass "unknown option aborts before anything runs (V7)"
else
    fail "unknown option aborts before anything runs (V7, rc=$u7_rc out=$u7_out)"
fi

# uninstall side of the conf-user homes (0.0.44b W16)
live_src "$UNINSTALL_CORE" | grep -q '"/home/$OPENCODE_USER/.config/opencode"' &&
    pass "uninstall plugin-unregister rides the conf user (V16)" ||
    fail "uninstall plugin-unregister rides the conf user (V16)"

# OpenChamber policy pin removal (issue #154, Tier 2): kit-owned content
# only — the policy.json goes when (and only when) it is byte-identical
# to the pin the kit wrote (#924 U5, the update twin's gate); any other
# content — an admin-EXTENDED policy included, which the former substring
# grep deleted whole — is admin-owned and must survive the uninstall.
# Issue #164: presence + content run at the rm's authority (sudo) — the
# script runs as the developer, an admin 0700 /etc/openchamber must not
# hide a kit pin from removal.
if live_src "$UNINSTALL_CORE" | grep -qF "_un_oc_expected='{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }'" &&
    live_src "$UNINSTALL_CORE" | grep -qF 'rm -f /etc/openchamber/policy.json' &&
    live_src "$UNINSTALL_CORE" | grep -qF 'rmdir /etc/openchamber' &&
    live_src "$UNINSTALL_CORE" | grep -qF 'sudo test -f /etc/openchamber/policy.json' &&
    live_src "$UNINSTALL_CORE" | grep -qF '[ "$(sudo cat /etc/openchamber/policy.json 2>/dev/null)" = "$_un_oc_expected" ]' &&
    live_src "$UNINSTALL_CORE" | grep -qF '/etc/openchamber/policy.json is not kit-owned — left untouched.'; then
    pass "openchamber policy removed marker-gated (byte-equality, kit content only)"
else
    fail "openchamber policy removal lost its marker gate"
fi

# --- developer home via getent (issue #192, V14 sibling) ---------------------------
# The plugin-cleanup loop must reach the REAL developer home: a root-shell
# install recorded root as the developer, and the hardcoded
# /home/$DEFAULT_USER dir never exists — the cleanup silently missed
# root's config dir. Shape pins (execution needs the tui-register gate).
# Negative sweep tightened (#196 a T1; braced spelling added by
# #196 b B2, survivor diagnostic by #196 b B7; survivor list completed
# by #196 c C1): flag every slash form of the literal
# /home/$DEFAULT_USER spelling, braced included — not just the
# trailing-slash form. Survivors allowed are comment lines, the
# getent-failure fallback (`|| var="/home/$DEFAULT_USER"`), and the
# braced self-default fallback (`var="${var:-/home/${DEFAULT_USER:-$USER}}"`
# — sanctioned shape, status.sh's openchamber home).
_un_bad="$(grep -e '/home/\$DEFAULT_USER' -e '/home/\${DEFAULT_USER' "$UNINSTALL_CORE" 2>/dev/null |
    grep -v '^[[:space:]]*#' |
    grep -v '|| [[:alnum:]_]\{1,\}="/home/\$DEFAULT_USER"$' |
    grep -v '[[:alnum:]_]\{1,\}="\${[[:alnum:]_]\{1,\}:-/home/\${DEFAULT_USER:-\$USER}}"$' || true)"
if live_src "$UNINSTALL_CORE" | grep -qF '_un_dev_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"' &&
    live_src "$UNINSTALL_CORE" | grep -qF '"$_un_dev_home/.config/opencode"' &&
    [ -z "$_un_bad" ]; then
    pass "uninstall.sh resolves the developer home via getent for the cleanup loop"
else
    fail "uninstall.sh resolves the developer home via getent for the cleanup loop (${_un_bad:-no getent})"
fi

echo ""
# --- W11: the no-markers bridge arm follows the helper's rc (#211 b W11) ----------
# The consent arm went honest in a F27; this sibling arm (no wsl.conf
# markers found — library wsl/ tree drop only) kept its unconditional
# success log. Wiring pin (F14's sites-2/3 precedent: the arm is the
# near-unreachable stub path): the call is if-wrapped and the FAILED
# log line exists.
if grep -q 'if browser_bridge_remove "/usr/local/lib/opencode-permissions-kit"; then' "$UNINSTALL_CORE" &&
    grep -q 'wsl browser bridge removal FAILED (no wsl.conf content found; helper or tree drop)' "$UNINSTALL_CORE"; then
    pass "no-markers bridge arm conditions its log on the rc (#211 b W11)"
else
    fail "no-markers bridge arm conditions its log on the rc (#211 b W11)"
fi

# pr-00263 a F10: uninstall twin of the config.sh agent-home refusal.
live_src "$UNINSTALL_CORE" | grep -q '_un_agent_home' &&
    pass "uninstall agent-home refusal getent-aware (pr-00263 a F10)" ||
    fail "uninstall agent-home refusal literal-only (pr-00263 a F10)"

# --- pr-00263 a F3: the six early removal sections are rc-observing (#211 c W1) --
# The #243 a S1/S2 sweep covered the config-dirs section only; six
# earlier `run` rm ops (sudoers, wrapper, cli dispatcher, xdg-open
# shim, library, umask x2) still fed unconditional success lines —
# plus the legacy-shape siblings (legacy sudoers symlink, legacy conf
# dir, legacy library, legacy helper symlink). Pins: (a) no rc-blind
# `run sudo rm` remains anywhere — the plugins loop (the last
# claim-less pair, #246 site 7) converted in the pr-00263 d round;
# (b) the sudoers section driven REAL with a failing
# sudo stub: WARN + FAILED log, no success echo; (c) a succeeding
# stub keeps the success line. The stale pre-state proves the
# section's own reset (the #243 b S2 discipline).
if [ "$(grep -c 'run sudo rm' "$UNINSTALL")" = 0 ] &&
    [ "$(grep -c 'run sudo rm' "$UNINSTALL_CORE")" = 0 ]; then
    pass "zero rc-blind 'run sudo rm' ops remain (#246 closed, pr-00263 a F3 + d)"
else
    fail "rc-blind 'run sudo rm' survived in uninstall.sh (pr-00263 a F3)"
fi
# wave 4: the loop lives in un_tui_plugins_remove (sh/uninstall-core.sh),
# one nesting level deeper (8-space for/done anchors). head is a runaway
# guard only — the anchors bound the range; the bound follows the loop's
# grown size (the #977 a Q2 gate insert grew the region 34→51 lines:
# comment +5, dev gate +6, leaf checks +6; a tight bound truncates the
# block and the count pin reds mid-wave; the #1075 pr-2 twin + its
# comment grew it 51→63 — the old 60 bound TRUNCATED SILENTLY (the
# round-a B5 "growth reds loud" model was wrong: the pinned fragments
# sit above the cut, so growth past the bound is invisible on green
# runs), fixed in the pr-01085 round-b B2 finding: the bound follows the
# region again, with margin).
PLGSEC="$(sed -n '/for _un_dir in/,/^        done$/p' "$UNINSTALL_CORE" | head -80)"
# Comment-strip rider (#261, the #244 g W1 class — sweep find beyond the
# issue list): the extracted block is stripped before counting, so a
# commented-out un_rc_q call stops counting; full-line comments only
# (#244 h W6 residual).
_unq_n="$(printf '%s' "$PLGSEC" | sed 's/^[[:space:]]*#.*$//' | grep -cF 'un_rc_q "' || true)"
if printf '%s' "$PLGSEC" | grep -qF 'un_rc_q "plugins rm"' &&
    printf '%s' "$PLGSEC" | grep -qF 'plugin removal failed' &&
    [ "$_unq_n" = 2 ]; then
    pass "plugins loop rc-observing, failure WARNs, both ops converted (#246 site 7)"
else
    fail "plugins loop not rc-observing (#246 site 7, pr-00263 d; un_rc_q calls: $_unq_n of 2)"
fi
# pr-00263 e W3: run() lost its last callers to un_rc_q (#246 site 7) and
# is removed — run_q (silenced best-effort) keeps its callers; a
# resurrected def without callers must fail loud here. pr-00263 f W1:
# the pattern counts every def spelling at line start with ANY leading
# whitespace (run() { house style, run () { spaced, indented defs) —
# the e-round draft '^run ()' caught only the spaced form, which no
# def in this file ever used; comments cannot match (after the
# indentation comes '#', never 'run').
[ "$(grep -c '^[[:space:]]*run *()' "$UNINSTALL")" = 0 ] &&
    [ "$(grep -c '^[[:space:]]*run *()' "$UNINSTALL_CORE")" = 0 ] &&
    pass "run() helper gone, no orphaned runner (pr-00263 e W3)" ||
    fail "run() def present without callers (pr-00263 e W3)"
# The F3SEC extraction + sudoers-section arms moved to
# tests/unit/test-uninstall-core.sh with the section (wave 4): they drive
# un_sudoers_remove there as a sourcing pin.

# --- #946: readability joins in the candidate loops -------------------------
# Construct pin over the shipped entry (root-independent): uninstall.sh
# runs as the plain caller (it refuses root); its three candidate loops
# (log.sh, wsl-browser-bridge.sh, staged-write.sh), the UNINSTALL_CORE
# resolver switch and its two-message block (round a C2 + round b J1)
# carry the readability join = 5. LINE counting is the explicit
# per-pin decision (all sites single-join lines). A deletion of any
# single join drops the count and reds.
_un946_pos="$(live_src "$UNINSTALL" | grep -c '\[ -r "' || true)"
if [ "$_un946_pos" -eq 5 ]; then
    pass "readability joins: all 5 uninstall.sh sites present (#946)"
else
    fail "readability joins: uninstall.sh site count drifted (pos=$_un946_pos want=5) (#946)"
fi

# --- #953: the unreadable-core arm renders through printf --------------------
# Construct leg (a revert of the row reds it): the printf call and the
# message fragment share the physical line. No behavioral twin exists
# for these rows — the resolver's `|| VAR=<deployed>` reassignment
# leaves no sandbox-legal seam (test-status.sh's #953 block documents
# the same constraint); the end-to-end proof for the shared row shape
# lives in test-kit-cli.sh's #953 dispatcher arm (script-relative
# LIBDIR, hostile dir name, dash).
live_src "$UNINSTALL" | grep -F "printf" | grep -qF 'uninstall-core.sh exists but is not readable' &&
    pass "unreadable uninstall-core row renders through printf (#953)" ||
    fail "unreadable uninstall-core row must render through printf (#953)"

# --- #1075 pr 2: the unknown-option refusal renders the argv twin -------------
# C0+DEL value idiom (faithful display of refused operator argv), printf-side
# renderer (#1083 a A1). The capture is the refusal pair only (the script
# exits) — the absence leg is sound unscoped.
_uni_esc_rc=0
_uni_esc_out="$(sh "$UNINSTALL" "--bad$(printf '\033')opt" 2>&1)" || _uni_esc_rc=$?
if [ "$_uni_esc_rc" -eq 1 ] &&
    printf '%s' "$_uni_esc_out" | grep -qF 'error: unknown option: --badopt' &&
    ! printf '%s' "$_uni_esc_out" | grep -q "$(printf '\033')"; then
    pass "uninstall unknown-option refusal: ESC argv renders the scrubbed twin (#1075 pr 2)"
else
    fail "uninstall unknown-option ESC scrub broken (rc=$_uni_esc_rc out=$(printf '%s' "$_uni_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "uninstall unknown-option refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$UNINSTALL" -Fq '_uni_opt_show="$(printf'
check_live "uninstall unknown-option refusal renders the twin (row pin, #1075 pr 2)" \
    "$UNINSTALL" -Fq 'error: unknown option: $_uni_opt_show'

# --- #1076 pr 1: the pairing-guard refusal renders the $_npg twin ---------------
# The list literal ($_npg) has no hostile route (vacuous-today) — the twin is
# the defensive C0+DEL scrub; the rendered output for clean values is pinned
# behaviorally by test-uninstall-core.sh's pairing-guard drive (#413).
check_live "pairing-guard refusal arms the display twin (construct pin, #1076 pr 1)" \
    "$UNINSTALL" -Fq '_npg_disp="$(printf'
check_live "pairing-guard refusal renders the twin (row pin, #1076 pr 1)" \
    "$UNINSTALL" -Fq "function '\$_npg_disp' missing from uninstall-core.sh"

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All uninstall tests passed.${NC}"
exit 0
