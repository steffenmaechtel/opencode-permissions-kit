#!/bin/sh
# Unit tests for the WSL browser bridge (issues #91, #100):
#   1. bin/browser-bridge stand-in: forwards to the real powershell.exe
#      when the caller may execute it, exit 0 otherwise (the opencode user
#      on a hardened /mnt/c — the login flow must survive the spawn).
#   2. sh/wsl-browser-bridge.sh: install deploys ONLY the stand-in tree and
#      never writes /etc/wsl.conf (consent policy,
#      internal/records/wsl-conf-consent.md) — it merely strips the broken
#      legacy 0.0.36 section. The carrier write (the opk
#      wsl-add-opencode-1-fix path, browser_bridge_write_conf) prepends a
#      pure-comment kit block (WSL-silent by construction, issue #100)
#      whose raw-CR carrier line wins open@<=10's `root =` scan, preserves
#      every foreign line, is idempotent, and the remove path restores the
#      original file byte-for-byte.
# Run: sh tests/unit/test-browser-bridge.sh
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
BRIDGE_BIN="$REPO/files/opencode-permissions-kit-lib/bin/browser-bridge"
BRIDGE_SH="$REPO/files/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$REPO/tests/unit/lib/harness.sh"

# Loud scratch guard (#441 a B1 / #454 a C1 class): the suite never arms
# set -e (its set -e hits are comments and child shells) -- a failed
# work_new must abort here instead of degenerating writes.
WORK="$(work_new)" || {
    echo "browser-bridge tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}

# Hermetic driver: sourced helper + overrides, zero privileges.
CONF="$WORK/etc/wsl.conf"
LIBDIR="$WORK/lib"
FILES_ROOT="$REPO/files"
mkdir -p "$WORK/etc" "$LIBDIR"

# Default environment for every bridge function call below.
bb() {
    OPK_WSL_CONF="$CONF" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
        sh -c '. "$1" && shift && eval "$BB_CALL"' _ "$BRIDGE_SH" "$@"
}

# --- parser simulations -----------------------------------------------------
# python3 stands in for the three consumers of /etc/wsl.conf:

# open@10.1.2 (bundled in opencode 1.18.x): first /(?<!#.*)root\s*=\s*(.*)/
# match in the whole file. Python re has no variable-length lookbehind, so
# the JS semantics are emulated: a match is rejected iff a '#' sits between
# the nearest line terminator (\r counts) and the match position.
opk_scan_ok() {
    python3 - "$1" "$2" <<'PY' 2>/dev/null
import re, sys

conf, libdir = sys.argv[1], sys.argv[2]
content = open(conf, encoding='utf-8', newline='').read()
TERM = '\r\n\u2028\u2029'
res = None
for m in re.finditer(r'root\s*=\s*(?P<mp>.*)', content):
    j = m.start() - 1
    rejected = False
    while j >= 0 and content[j] not in TERM:
        if content[j] == '#':
            rejected = True
            break
        j -= 1
    if not rejected:
        res = m.group('mp')
        break
mp = res if res is not None else '/mnt/'
mp = mp if mp.endswith('/') else mp + '/'
want = libdir + '/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe'
sys.exit(0 if res == libdir + '/wsl' and mp + 'c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe' == want else 1)
PY
}

# wsl-utils (newer open, line-based): skips ^\s*# lines, needs ^\s*root=.
# The kit block must NOT register there — those versions access-check
# powershell.exe themselves and fall back to xdg-open, no bridge needed.
wslutils_ignores_block() {
    python3 - "$1" <<'PY' 2>/dev/null
import re, sys

content = open(sys.argv[1], encoding='utf-8', newline='').read()
found = None
for line in content.split('\n'):
    if re.match(r'^\s*#', line):
        continue
    m = re.match(r'^\s*root\s*=\s*(?P<v>"[^"]*"|\'[^\']*\'|[^#]*)', line)
    if m:
        found = m.group('v').strip().strip('"\'')
        break
sys.exit(0 if found is None else 1)
PY
}

# WSL's wsl.conf parser (configfile.cpp): everything the kit writes must be
# a comment line — WSL can then neither warn nor abort on kit content
# (issue #100: the 0.0.36 section name tripped `wsl: Expected ']'`).
wsl_sees_nothing() {
    python3 - "$1" <<'PY' 2>/dev/null
import sys

lines = open(sys.argv[1], encoding='utf-8', newline='').read().split('\n')
bad = [l for l in lines[:10] if l.strip() and not l.startswith('#')]
sys.exit(1 if bad or len(lines) < 10 else 0)
PY
}

echo ""
echo "--- browser-bridge stand-in ---"

# 1. no real powershell reachable -> exit 0, no output, no crash
if OPK_WSL_C_ROOT="$WORK/nowhere" "$BRIDGE_BIN" -NoProfile -EncodedCommand AAA >/dev/null 2>&1; then
    pass "exit 0 when no real powershell.exe is executable (hardened mount)"
else
    fail "stand-in crashes instead of exit 0 (login flow would die)"
fi

# 2. real powershell reachable -> arguments forwarded verbatim
mkdir -p "$WORK/fakec/Windows/System32/WindowsPowerShell/v1.0"
cat >"$WORK/fakec/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$WORK/fakec/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_fwd=$(OPK_WSL_C_ROOT="$WORK/fakec" "$BRIDGE_BIN" -EncodedCommand SECRET 2>/dev/null)
if [ "$_fwd" = "FORWARDED:-EncodedCommand" ]; then
    pass "forwards to the real powershell.exe with arguments (developer path)"
else
    fail "forwarding broken (got: '$_fwd')"
fi

# 3. a non-executable real powershell is not spawned (opencode user path)
chmod 644 "$WORK/fakec/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
if OPK_WSL_C_ROOT="$WORK/fakec" "$BRIDGE_BIN" >/dev/null 2>&1; then
    pass "exit 0 when the real powershell.exe lacks the exec bit (opencode user)"
else
    fail "stand-in spawns (or fails on) a non-executable powershell.exe"
fi
chmod 755 "$WORK/fakec/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"

echo ""
echo "--- wsl-browser-bridge.sh: install/update path (never touches wsl.conf) ---"

# Pre-existing user conf install must leave alone, byte-for-byte:
cat >"$CONF" <<'CONF'
[boot]
systemd=true

[user]
default=infotest

[automount]
enabled = true
options = "uid=1000,gid=1000,dmask=027,fmask=037"
CONF
cp "$CONF" "$WORK/orig.conf"

# 4. full install: stand-in tree deployed
BB_CALL='browser_bridge_install "$1" "$2"' bb "$FILES_ROOT" "$LIBDIR"
_SHIM="$LIBDIR/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
if [ -f "$_SHIM" ] && [ -x "$_SHIM" ]; then
    pass "install deploys the stand-in at the path open() computes"
else
    fail "stand-in not deployed at $_SHIM"
fi

# 5. the deployed stand-in is the shipped script (not a stale copy)
if cmp -s "$_SHIM" "$BRIDGE_BIN"; then
    pass "deployed stand-in is byte-identical to bin/browser-bridge"
else
    fail "deployed stand-in differs from bin/browser-bridge"
fi

# 6. consent policy: install NEVER writes /etc/wsl.conf
if diff -q "$CONF" "$WORK/orig.conf" >/dev/null 2>&1; then
    pass "install leaves wsl.conf byte-for-byte untouched (consent policy)"
else
    fail "install wrote to wsl.conf — only 'opk wsl-add-opencode-1-fix' may"
fi

# 7. install still strips the broken legacy 0.0.36 section (kit-owned
#    regression cleanup, issue #100) without adding the carrier block
printf '[opencode-permissions-kit]\n# Managed by the opencode permissions kit. WSL ignores this section; it\n# redirects the powershell.exe lookup (issue #91).\nroot = /usr/local/lib/opencode-permissions-kit/wsl\n\n[boot]\nsystemd=true\n' >"$CONF"
BB_CALL='browser_bridge_install "$1" "$2"' bb "$FILES_ROOT" "$LIBDIR"
printf '[boot]\nsystemd=true\n' >"$WORK/strip.expect"
if ! grep -q 'opencode-permissions-kit\]' "$CONF" &&
    ! grep -q '^# opencode permissions kit browser bridge -- begin$' "$CONF" &&
    diff -q "$CONF" "$WORK/strip.expect" >/dev/null 2>&1; then
    pass "install strips the legacy 0.0.36 section, adds nothing (issue #100)"
else
    fail "legacy-section cleanup on install broken"
fi

echo ""
echo "--- wsl.conf carrier write (opk wsl-add-opencode-1-fix path) ---"

# Fresh user conf; the carrier write (write_conf) runs it through the REAL
# functions via the OPK_WSL_CONF/OPK_WSL_SUDO/OPK_WSL_FORCE overrides.
cat >"$CONF" <<'CONF'
[boot]
systemd=true

[user]
default=infotest

[automount]
enabled = true
options = "uid=1000,gid=1000,dmask=027,fmask=037"
CONF
cp "$CONF" "$WORK/orig.conf"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"

# 8. the kit block lands at the TOP (open's scan is first-match)
if head -1 "$CONF" | grep -q '^# opencode permissions kit browser bridge -- begin$'; then
    pass "kit block is the first thing in wsl.conf (wins open's first-match scan)"
else
    fail "kit block is not at the top of wsl.conf"
fi

# 9. the carrier line is a raw-CR comment: '# ---...\rroot = <libdir>/wsl'
if printf '%s\n' "$(sed -n '9p' "$CONF" | cat -v)" | grep -q '\^Mroot = '"$LIBDIR"'/wsl$'; then
    pass "carrier line is comment + raw CR + root = <libdir>/wsl"
else
    fail "carrier line malformed (must be # ---...<CR>root = <libdir>/wsl)"
fi

# 10. open@10.1.2 scan resolves to the stand-in path
if opk_scan_ok "$CONF" "$LIBDIR"; then
    pass "open@10.1.2 scan resolves powershell.exe to the kit stand-in"
else
    fail "open@10.1.2 scan does not resolve to the kit stand-in"
fi

# 11. newer open (wsl-utils, line-based) skips the whole block
if wslutils_ignores_block "$CONF"; then
    pass "wsl-utils line parser ignores the kit block (access-check fallback)"
else
    fail "wsl-utils parser picks up the kit carrier (would break its fallback)"
fi

# 12. WSL itself sees no section and no key from the kit
if wsl_sees_nothing "$CONF"; then
    pass "WSL sees only comments from the kit (no section, no key, no warning)"
else
    fail "kit content would be parsed by WSL (warning/abort risk, issue #100)"
fi

# 13. every foreign line survives below the block (10 block lines + blank)
if tail -n +12 "$CONF" | diff -q - "$WORK/orig.conf" >/dev/null 2>&1; then
    pass "foreign wsl.conf content preserved byte-for-byte below the block"
else
    fail "foreign wsl.conf content altered by the rewrite"
fi

# 14. idempotent: a second carrier write changes nothing
cp "$CONF" "$WORK/after-first.conf"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
if diff -q "$CONF" "$WORK/after-first.conf" >/dev/null 2>&1; then
    pass "carrier write is idempotent (second run is a no-op)"
else
    fail "carrier write is not idempotent (block duplicated or content changed)"
fi

# 15. a stale root = value heals (old kit block replaced, not appended)
printf '# opencode permissions kit browser bridge -- begin\n# stale deploy\n# ----\rroot = /old/lib/wsl\n# opencode permissions kit browser bridge -- end\n\n[boot]\nsystemd=true\n' >"$CONF"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
if ! grep -q '/old/lib' "$CONF" && opk_scan_ok "$CONF" "$LIBDIR"; then
    pass "stale kit block (old root =) is replaced, not duplicated"
else
    fail "stale kit block survives the rewrite"
fi

# 16. the user's own [automount] root = (if they ever set one) stays intact
#     BELOW the kit block — open's first-match still resolves to the kit
printf '[automount]\nroot = /mnt/\nenabled = true\n' >"$WORK/orig-automount.conf"
cp "$WORK/orig-automount.conf" "$CONF"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
if opk_scan_ok "$CONF" "$LIBDIR" &&
    tail -n +12 "$CONF" | diff -q - "$WORK/orig-automount.conf" >/dev/null 2>&1; then
    pass "foreign [automount] root = preserved, kit carrier still first"
else
    fail "rewrite damages a foreign automount root = line"
fi

# 17. carrier write on a legacy 0.0.36 conf (opk wsl-add-opencode-1-fix on a
#     broken install): hyphen section migrated away, user content intact
printf '[opencode-permissions-kit]\n# Managed by the opencode permissions kit. WSL ignores this section; it\n# redirects the powershell.exe lookup of the `open` npm package (bundled in\n# opencode) to the kit stand-in so device logins survive a hardened /mnt/c\n# (issue #91). Do not add other keys here — uninstall removes the section.\nroot = /usr/local/lib/opencode-permissions-kit/wsl\n\n[boot]\nsystemd=true\n' >"$CONF"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
printf '[boot]\nsystemd=true\n' >"$WORK/migrate.expect"
if ! grep -q 'opencode-permissions-kit\]' "$CONF" &&
    grep -q '^# opencode permissions kit browser bridge -- begin$' "$CONF" &&
    opk_scan_ok "$CONF" "$LIBDIR" &&
    tail -n +12 "$CONF" | diff -q - "$WORK/migrate.expect" >/dev/null 2>&1; then
    pass "0.0.36 hyphen section migrated to the comment block (issue #100)"
else
    fail "0.0.36 section migration broken"
fi

# 18. fresh install without any pre-existing wsl.conf works (no read crash)
rm -f "$CONF"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
if [ -f "$CONF" ] && opk_scan_ok "$CONF" "$LIBDIR"; then
    pass "fresh wsl.conf is created when none exists"
else
    fail "fresh-install path broken"
fi

# 18b. write/strip/remove PROPAGATE a failed wsl.conf install (0.0.45c C4):
# an unwritable conf directory makes _bb_install_conf fail — the old
# trailing `rm -f` swallowed that rc and opk unconditionally printed
# "carrier written to /etc/wsl.conf" (and install/update logged the
# legacy strip as done when it was not).
mkdir -p "$WORK/ro-dir"
printf '[boot]\nsystemd=true\n' >"$WORK/ro-dir/wsl.conf"
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' \
    >"$WORK/ro-dir/wsl-legacy.conf"
printf '# opencode permissions kit browser bridge -- begin\n# x\n# opencode permissions kit browser bridge -- end\n\n[boot]\nsystemd=true\n' \
    >"$WORK/ro-dir/wsl-remove.conf"
chmod 555 "$WORK/ro-dir"
if OPK_WSL_CONF="$WORK/ro-dir/wsl.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_write_conf "$2"' _ "$BRIDGE_SH" "$LIBDIR" 2>/dev/null; then
    fail "write_conf returns 1 when the carrier cannot be installed (C4)"
else
    pass "write_conf returns 1 when the carrier cannot be installed (C4)"
fi
check_eq_c4() { # <label> <expected-content-file> <actual-file>
    if diff -q "$2" "$3" >/dev/null 2>&1; then
        pass "$1 (C4)"
    else
        fail "$1 (C4)"
    fi
}
printf '[boot]\nsystemd=true\n' >"$WORK/ro-plain.expect"
check_eq_c4 "failed write leaves wsl.conf untouched" "$WORK/ro-plain.expect" "$WORK/ro-dir/wsl.conf"
if OPK_WSL_CONF="$WORK/ro-dir/wsl-legacy.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_strip_legacy' _ "$BRIDGE_SH" 2>/dev/null; then
    fail "strip_legacy returns 1 when the rewrite cannot be installed (C4)"
else
    pass "strip_legacy returns 1 when the rewrite cannot be installed (C4)"
fi
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' \
    >"$WORK/ro-legacy.expect"
check_eq_c4 "failed strip leaves the legacy section in place" "$WORK/ro-legacy.expect" "$WORK/ro-dir/wsl-legacy.conf"
if OPK_WSL_CONF="$WORK/ro-dir/wsl-remove.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_remove "$2"' _ "$BRIDGE_SH" "$LIBDIR" 2>/dev/null; then
    fail "remove returns 1 when the kit block cannot be removed (C4)"
else
    pass "remove returns 1 when the kit block cannot be removed (C4)"
fi
chmod 755 "$WORK/ro-dir"
# 18b-2. planted-directory gate (#1037, the #1035 W2 class): GNU mv with an
# existing DIRECTORY at the destination relocates the twin INSIDE it, rc 0 —
# the flip "succeeds" with no wsl.conf at the name and the failure arm never
# fires. A directory is not a symlink, so the #965 S3 gate in
# _bb_install_conf does not see it; the [ -d ] gate must refuse before
# staging: rc 1 (the C4 caller contract), the named refusal on stderr, the
# plant stays empty (no staged twin inside).
mkdir -p "$WORK/plant-dir/wsl.conf"
if OPK_WSL_CONF="$WORK/plant-dir/wsl.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_write_conf "$2"' _ "$BRIDGE_SH" "$LIBDIR" 2>"$WORK/plant-err.txt"; then
    fail "write_conf refuses a directory at the wsl.conf name (#1037)"
else
    pass "write_conf refuses a directory at the wsl.conf name (#1037)"
fi
check "planted dir: the refusal is named (loud, stderr)" \
    grep -qF 'is a directory — cannot write the wsl.conf carrier into it' "$WORK/plant-err.txt"
check "planted dir: the plant stays empty (no twin inside)" \
    test -z "$(find "$WORK/plant-dir/wsl.conf" -mindepth 1 -print -quit 2>/dev/null)"
# Authority pin (the #1036 a V3 shape): the probe rides the write's
# authority — the same OPK_WSL_SUDO prefix the flip's mv runs under.
check_live "wsl.conf gate probes at the write's authority (#1037)" \
    "$BRIDGE_SH" -qF 'if ${OPK_WSL_SUDO-sudo} test -d "$_bb_conf"; then'
# 18c. a user-managed /etc/wsl.conf SYMLINK is never replaced (#965 S3, the
# tui.json policy): the rename in _bb_install_conf used to destroy the
# dotfile-manager link structure — the kit's only site that silently
# replaced a user-managed link. All three routes (write_conf, strip_legacy,
# remove) skip loud rc 1 and the link TARGET stays byte-identical.
BB_CONF_TARGET="$WORK/link-target/wsl.conf"
mkdir -p "$WORK/link-target"
CONF="$WORK/link-wsl.conf"
printf '[boot]\nsystemd=true\n' >"$BB_CONF_TARGET"
ln -s "$BB_CONF_TARGET" "$CONF"
cp "$BB_CONF_TARGET" "$WORK/link-plain.expect"
_bb_link_err="$WORK/bb-link-err.txt"
if BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR" 2>"$_bb_link_err"; then
    fail "write_conf skips a user-managed wsl.conf symlink (#965 S3)"
else
    pass "write_conf skips a user-managed wsl.conf symlink (#965 S3)"
fi
check "write_conf names the user-managed link (loud, stderr)" \
    grep -qF "never replaces a user-managed wsl.conf link" "$_bb_link_err"
check_eq_c4 "skipped write leaves the link TARGET untouched" "$WORK/link-plain.expect" "$BB_CONF_TARGET"
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' >"$BB_CONF_TARGET"
cp "$BB_CONF_TARGET" "$WORK/link-legacy.expect"
if BB_CALL='browser_bridge_strip_legacy' bb 2>/dev/null; then
    fail "strip_legacy skips a user-managed wsl.conf symlink (#965 S3)"
else
    pass "strip_legacy skips a user-managed wsl.conf symlink (#965 S3)"
fi
check_eq_c4 "skipped strip leaves the link TARGET untouched" "$WORK/link-legacy.expect" "$BB_CONF_TARGET"
cat >"$BB_CONF_TARGET" <<'CONF'
# opencode permissions kit browser bridge -- begin
# x
# opencode permissions kit browser bridge -- end

[boot]
systemd=true
CONF
cp "$BB_CONF_TARGET" "$WORK/link-remove.expect"
if BB_CALL='browser_bridge_remove "$1"' bb "$LIBDIR" 2>/dev/null; then
    fail "remove skips a user-managed wsl.conf symlink (#965 S3)"
else
    pass "remove skips a user-managed wsl.conf symlink (#965 S3)"
fi
check_eq_c4 "skipped remove leaves the link TARGET untouched" "$WORK/link-remove.expect" "$BB_CONF_TARGET"
rm -f "$CONF"
CONF="$WORK/etc/wsl.conf"
OPK="$REPO/files/opencode-permissions-kit-lib/bin/opk"
if live_src "$OPK" | grep -q 'if browser_bridge_write_conf "$LIBDIR"; then' &&
    live_src "$OPK" | grep -q 'could not write the carrier to /etc/wsl.conf'; then
    pass "opk wsl-add-opencode-1-fix reports failure instead of lying (C4)"
else
    fail "opk wsl-add-opencode-1-fix reports failure instead of lying (C4)"
fi

# 18c. dead-TMPDIR mktemp guards (#364, PR #363 a A2): set -e never
# reaches the three staging mktemps at their real callers — opk is
# set -u ONLY (write_conf), install.sh/update.sh call
# browser_bridge_install inside an if-arm (set -e suppressed in the
# callee -> strip_legacy's mktemp), uninstall.sh sets no flags at all
# (remove). Each guard must fail loud and early: rc 1 through the
# existing rc contract, a stderr WARNING naming mktemp/TMPDIR (every
# caller inherits stderr — none redirects it away), the conf
# byte-untouched, and no empty-path redirect/cp cascade blaming the
# wrong step.
DEAD_TMP="$WORK/no-such-tmpdir"

# (a) write_conf — the opk wsl-add-opencode-1-fix class (set -u host)
printf '[boot]\nsystemd=true\n' >"$WORK/td-plain.conf"
cp "$WORK/td-plain.conf" "$WORK/td-plain.expect"
_out="$(TMPDIR="$DEAD_TMP" OPK_WSL_CONF="$WORK/td-plain.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '
        set -u; . "$1" && browser_bridge_write_conf "$2"
    ' _ "$BRIDGE_SH" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (is $TMPDIR writable?)' &&
    printf '%s' "$_out" | grep -q 'carrier NOT written' &&
    ! printf '%s' "$_out" | grep -q 'cannot create '; then
    pass "write_conf: dead TMPDIR fails loud — mktemp/TMPDIR named, rc 1, no cascade (#364)"
else
    fail "write_conf: dead TMPDIR diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/td-plain.conf" "$WORK/td-plain.expect" >/dev/null 2>&1; then
    pass "write_conf: dead TMPDIR leaves wsl.conf untouched (#364)"
else
    fail "write_conf: dead TMPDIR damaged wsl.conf (#364)"
fi

# (b) browser_bridge_install — the install.sh/update.sh class (set -eu
# host, call inside an if-arm: set -e is suppressed in the callee; the
# deploy_tree half succeeds, the strip_legacy mktemp fails)
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' >"$WORK/td-legacy.conf"
cp "$WORK/td-legacy.conf" "$WORK/td-legacy.expect"
_out="$(TMPDIR="$DEAD_TMP" OPK_WSL_CONF="$WORK/td-legacy.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '
        set -eu; . "$1"; if browser_bridge_install "$2" "$3"; then exit 0; fi; exit 1
    ' _ "$BRIDGE_SH" "$FILES_ROOT" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (is $TMPDIR writable?)' &&
    printf '%s' "$_out" | grep -q 'legacy section NOT stripped' &&
    ! printf '%s' "$_out" | grep -q 'cannot create '; then
    pass "install: dead TMPDIR fails loud through the if-arm, set -e suppressed (#364)"
else
    fail "install: dead TMPDIR diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/td-legacy.conf" "$WORK/td-legacy.expect" >/dev/null 2>&1; then
    pass "install: dead TMPDIR leaves wsl.conf untouched (#364)"
else
    fail "install: dead TMPDIR damaged wsl.conf (#364)"
fi

# (c) browser_bridge_remove — the uninstall.sh class (host sets no
# flags at all); the tree drop stays best-effort (mirrors the
# _bb_install_conf failure arm), wsl.conf is what must not change
printf '# opencode permissions kit browser bridge -- begin\n# x\n# opencode permissions kit browser bridge -- end\n\n[boot]\nsystemd=true\n' \
    >"$WORK/td-block.conf"
cp "$WORK/td-block.conf" "$WORK/td-block.expect"
mkdir -p "$LIBDIR/wsl/c"
_out="$(TMPDIR="$DEAD_TMP" OPK_WSL_CONF="$WORK/td-block.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1"; browser_bridge_remove "$2"' _ "$BRIDGE_SH" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'mktemp failed (is $TMPDIR writable?)' &&
    printf '%s' "$_out" | grep -q 'kit block NOT removed' &&
    ! printf '%s' "$_out" | grep -q 'cannot create '; then
    pass "remove: dead TMPDIR fails loud, tree drop stays best-effort (#364)"
else
    fail "remove: dead TMPDIR diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/td-block.conf" "$WORK/td-block.expect" >/dev/null 2>&1; then
    pass "remove: dead TMPDIR leaves wsl.conf untouched (#364)"
else
    fail "remove: dead TMPDIR damaged wsl.conf (#364)"
fi
if [ ! -e "$LIBDIR/wsl" ]; then
    pass "remove: dead TMPDIR still drops the stand-in tree (best-effort arm) (#364)"
else
    fail "remove: dead TMPDIR left the stand-in tree behind (#364)"
fi

# 18d. awk-failure guards (#935 W2, the 18c class): an awk death on any
# append/filter leg must abort loud BEFORE the install — rc 1 through the
# existing contract, a stderr WARNING naming awk and the consequence,
# wsl.conf byte-untouched. Stub awk via PATH (only awk is stubbed): the
# deterministic forcing — the issue's own probe (chmod 000 conf -> awk
# rc 2) is root-invisible, a stubbed awk fails for every caller the same
# way a dead/missing awk would (rc 127 class).
AWKSTUB="$WORK/awkstub"
mkdir -p "$AWKSTUB"
printf '#!/bin/sh\nexit 2\n' >"$AWKSTUB/awk"
chmod 755 "$AWKSTUB/awk"

# (a) write_conf — the opk wsl-add-opencode-1-fix class
printf '[boot]\nsystemd=true\n' >"$WORK/ak-plain.conf"
cp "$WORK/ak-plain.conf" "$WORK/ak-plain.expect"
_out="$(PATH="$AWKSTUB:$PATH" OPK_WSL_CONF="$WORK/ak-plain.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '
        set -u; . "$1" && browser_bridge_write_conf "$2"
    ' _ "$BRIDGE_SH" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'awk rewrite failed' &&
    printf '%s' "$_out" | grep -q 'carrier NOT written' &&
    printf '%s' "$_out" | grep -q 'wsl.conf untouched'; then
    pass "write_conf: dead awk fails loud — awk named, rc 1 (#935 W2)"
else
    fail "write_conf: dead awk diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/ak-plain.conf" "$WORK/ak-plain.expect" >/dev/null 2>&1; then
    pass "write_conf: dead awk leaves wsl.conf untouched (#935 W2)"
else
    fail "write_conf: dead awk damaged wsl.conf (#935 W2)"
fi
# Wiring belt for the fresh-block write guard (#972 a D3): the behavioral
# failure path (ENOSPC on the staging write) has no deterministic unit
# forcing — the pin-cost budget declines that fixture; the guard's
# presence is pinned here, the accepted residual is named in the round
# comment's dispositions.
check_live "write_conf guards the fresh-block write (D3 belt)" "$BRIDGE_SH" \
    -Fq 'carrier block write failed'
# control: the same call without the stub writes the carrier (the stub
# was the discriminator, not the fixture)
if OPK_WSL_CONF="$WORK/ak-plain.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_write_conf "$2"' _ "$BRIDGE_SH" "$LIBDIR" >/dev/null 2>&1; then
    pass "write_conf: control run with the real awk writes the carrier (#935 W2)"
else
    fail "write_conf: control run failed — fixture, not the guard (#935 W2)"
fi

# (b) strip_legacy — the install.sh/update.sh class (set -eu host, call
# inside an if-arm: the deploy_tree half succeeds with the real tools,
# the strip's awk dies)
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' >"$WORK/ak-legacy.conf"
cp "$WORK/ak-legacy.conf" "$WORK/ak-legacy.expect"
_out="$(PATH="$AWKSTUB:$PATH" OPK_WSL_CONF="$WORK/ak-legacy.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '
        set -eu; . "$1"; if browser_bridge_install "$2" "$3"; then exit 0; fi; exit 1
    ' _ "$BRIDGE_SH" "$FILES_ROOT" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'awk strip failed' &&
    printf '%s' "$_out" | grep -q 'legacy section NOT stripped'; then
    pass "install: dead awk fails loud through the if-arm (#935 W2)"
else
    fail "install: dead awk diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/ak-legacy.conf" "$WORK/ak-legacy.expect" >/dev/null 2>&1; then
    pass "install: dead awk leaves the legacy section in place (#935 W2)"
else
    fail "install: dead awk damaged wsl.conf (#935 W2)"
fi

# (c) remove — the uninstall.sh class; the tree drop stays best-effort
# (mirrors the mktemp arm, 18c)
printf '# opencode permissions kit browser bridge -- begin\n# x\n# opencode permissions kit browser bridge -- end\n\n[boot]\nsystemd=true\n' \
    >"$WORK/ak-block.conf"
cp "$WORK/ak-block.conf" "$WORK/ak-block.expect"
mkdir -p "$LIBDIR/wsl/c"
_out="$(PATH="$AWKSTUB:$PATH" OPK_WSL_CONF="$WORK/ak-block.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1"; browser_bridge_remove "$2"' _ "$BRIDGE_SH" "$LIBDIR" 2>&1)"
_rc=$?
if [ "$_rc" -ne 0 ] &&
    printf '%s' "$_out" | grep -qF 'awk rewrite failed' &&
    printf '%s' "$_out" | grep -q 'kit block NOT removed'; then
    pass "remove: dead awk fails loud, tree drop stays best-effort (#935 W2)"
else
    fail "remove: dead awk diagnostics misleading (rc=$_rc out=$_out)"
fi
if diff -q "$WORK/ak-block.conf" "$WORK/ak-block.expect" >/dev/null 2>&1; then
    pass "remove: dead awk leaves wsl.conf untouched (#935 W2)"
else
    fail "remove: dead awk damaged wsl.conf (#935 W2)"
fi
if [ ! -e "$LIBDIR/wsl" ]; then
    pass "remove: dead awk still drops the stand-in tree (best-effort arm) (#935 W2)"
else
    fail "remove: dead awk left the stand-in tree behind (#935 W2)"
fi

# 19. remove restores the original conf byte-for-byte and drops the tree
cat >"$CONF" <<'CONF'
[boot]
systemd=true

[automount]
enabled = true
options = "uid=1000,gid=1000,dmask=027,fmask=037"
CONF
cp "$CONF" "$WORK/orig2.conf"
BB_CALL='browser_bridge_install "$1" "$2"' bb "$FILES_ROOT" "$LIBDIR"
[ -d "$LIBDIR/wsl" ] || { fail "setup: install did not create the tree"; }
BB_CALL='browser_bridge_remove "$1"' bb "$LIBDIR"
if diff -q "$CONF" "$WORK/orig2.conf" >/dev/null 2>&1; then
    pass "removing the block restores the original conf byte-for-byte"
else
    fail "block removal leaves residue behind"
fi
if [ ! -e "$LIBDIR/wsl" ]; then
    pass "stand-in tree removed with the bridge"
else
    fail "stand-in tree survives browser_bridge_remove"
fi

# 20. remove also strips a legacy 0.0.36 section (uninstall migration)
printf '[opencode-permissions-kit]\n# Managed by the opencode permissions kit. WSL ignores this section; it\n# redirects the powershell.exe lookup (issue #91). Do not add other keys\n# here — uninstall removes the section.\nroot = /usr/local/lib/opencode-permissions-kit/wsl\n\n[boot]\nsystemd=true\n' >"$CONF"
BB_CALL='browser_bridge_remove "$1"' bb "$LIBDIR"
if printf '[boot]\nsystemd=true\n' | diff -q - "$CONF" >/dev/null 2>&1; then
    pass "remove strips a legacy 0.0.36 section"
else
    fail "remove leaves legacy section residue"
fi

# 21. remove is safe on a bridge-free conf (no kit block, no tree)
BB_CALL='browser_bridge_remove "$1"' bb "$LIBDIR"
if printf '[boot]\nsystemd=true\n' | diff -q - "$CONF" >/dev/null 2>&1; then
    pass "remove is a no-op when no kit block exists"
else
    fail "remove mangles a bridge-free wsl.conf"
fi

echo ""
echo "--- helper contract ---"

# 22. sourcing defines the API and executes nothing (deploy is caller-side)
_api=$(OPK_WSL_CONF="$CONF" OPK_WSL_SUDO="" sh -c '
    . "$1"
    command -v browser_bridge_is_wsl >/dev/null 2>&1 \
    && command -v browser_bridge_deploy_tree >/dev/null 2>&1 \
    && command -v browser_bridge_strip_legacy >/dev/null 2>&1 \
    && command -v browser_bridge_write_conf >/dev/null 2>&1 \
    && command -v browser_bridge_install >/dev/null 2>&1 \
    && command -v browser_bridge_remove >/dev/null 2>&1 \
    && command -v browser_bridge_carrier_present >/dev/null 2>&1 \
    && command -v browser_bridge_legacy_present >/dev/null 2>&1 \
    && echo ok' _ "$BRIDGE_SH")
if [ "$_api" = "ok" ]; then
    pass "helper exports the eight bridge functions (sourced, not executed)"
else
    fail "helper API incomplete"
fi

# 23. without OPK_WSL_FORCE the is_wsl probe delegates to /proc/version
#     (whatever that says on the host — WSL dev boxes included)
_raw=no
grep -qi microsoft /proc/version 2>/dev/null && _raw=yes
if OPK_WSL_FORCE=0 sh -c '. "$1" && browser_bridge_is_wsl' _ "$BRIDGE_SH"; then
    _probe=yes
else
    _probe=no
fi
if [ "$_probe" = "$_raw" ]; then
    pass "is_wsl without FORCE follows /proc/version (host: $_raw)"
else
    fail "is_wsl ignores /proc/version without FORCE (probe=$_probe raw=$_raw)"
fi

# 24. install no-ops (gracefully) when the stand-in source is absent —
#     e.g. a partial files/ tree
if OPK_WSL_CONF="$CONF" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_install "$2" "$3"' _ "$BRIDGE_SH" "$WORK/no-such-files-root" "$LIBDIR" >/dev/null 2>&1; then
    pass "install no-ops when the stand-in source file is missing"
else
    fail "install fails on a missing stand-in source"
fi

echo ""
echo "--- diagnostics (debug trace + tty hint) ---"

# 25. without the debug env the no-op path is completely silent (opencode's
#     spawn would show any stdout/stderr noise in the login dialog)
_out="$(OPK_WSL_C_ROOT="$WORK/nowhere" "$BRIDGE_BIN" -EncodedCommand X 2>&1)"
if [ -z "$_out" ]; then
    pass "no-op path is silent without OPK_BROWSER_BRIDGE_DEBUG"
else
    fail "no-op path leaks output without the debug env (got: '$_out')"
fi

# 26. with the debug env the no-op path traces the decision
if OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/nowhere" "$BRIDGE_BIN" -EncodedCommand X 2>&1 |
    grep -q "browser-bridge\[debug\]: no real powershell reachable"; then
    pass "debug env traces the no-op decision"
else
    fail "debug env does not trace the no-op decision"
fi

# 27. with the debug env the forwarding path traces target + decision
if OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/fakec" "$BRIDGE_BIN" 2>&1 |
    grep -q "browser-bridge\[debug\]: forwarding to $WORK/fakec"; then
    pass "debug env traces the forwarding decision"
else
    fail "debug env does not trace the forwarding decision"
fi

# 27b. kernel escaping (#995 W6): /proc/mounts prints a space in a mount
#      point as \040 — the raw $2 never matched the real dir and the
#      stand-in degraded to the /mnt/c fallback. The unescape runs per
#      loop item AFTER the split, so the ESCAPED form drives it: the
#      space-bearing root must resolve and forward.
mkdir -p "$WORK/space root/Windows/System32/WindowsPowerShell/v1.0"
cat >"$WORK/space root/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$WORK/space root/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_fwd=$(OPK_WSL_C_ROOT="$WORK/space\040root" "$BRIDGE_BIN" -EncodedCommand SPACE 2>/dev/null)
if [ "$_fwd" = "FORWARDED:-EncodedCommand" ]; then
    pass "a space-bearing root (kernel \040 escape) resolves and forwards (#995 W6)"
else
    fail "space-bearing root degraded to the fallback (got: '$_fwd')"
fi

# 27c. the \134 rule decodes via a SINGLE-PASS index/substr scan that
#      builds the result in a separate variable — never a gsub
#      replacement (whose backslash handling is POSIX-undefined and
#      mode-dependent: default gawk 5.2.1 AND mawk 1.3.4 both emit the
#      escaped pair literally, gawk --posix folds it — measured
#      2026-12-12, #1049 a C1) and never a rescan of its own output
#      (a name whose literal bytes hold "\134" would over-decode —
#      #1049 a B1). dash echo would also render the decoded name
#      wrong (it re-interprets \040 as an octal escape), hence the
#      printf debug. The literal-name dir must resolve and forward.
mkdir -p "$WORK/bs\040lit/Windows/System32/WindowsPowerShell/v1.0"
cat >"$WORK/bs\040lit/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$WORK/bs\040lit/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_fwd=$(OPK_WSL_C_ROOT="$WORK/bs\134040lit" "$BRIDGE_BIN" -EncodedCommand BS 2>/dev/null)
if [ "$_fwd" = "FORWARDED:-EncodedCommand" ]; then
    pass "a literal-backslash-name root (\134040) decodes order-safe and forwards (#995 W6)"
else
    fail "backslash-order decode broken (got: '$_fwd')"
fi
# D2 (#1049 a D2): the debug trace renders the escaped name FAITHFULLY —
# grep pins the literal backslash-0-4-0 bytes; a revert of the printf
# _bb_dbg to echo reds this leg on a dash-as-sh host (dash echo
# re-interprets \040 as an octal escape). On a bash-as-sh host echo
# renders the bytes literally too — the revert is green there because
# the shipped behavior is not broken on that host class; the pin's
# claim is scoped to where it breaks (#1049 b B1).
_trc="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/bs\134040lit" "$BRIDGE_BIN" -EncodedCommand BS 2>&1 >/dev/null)"
if printf '%s' "$_trc" | grep -qF 'forwarding to '"$WORK/bs\\040lit"'/Windows'; then
    pass "debug trace renders the escaped root bytes faithfully (printf _bb_dbg, #1049 a D2)"
else
    fail "debug trace mangled (echo octal rendering?) got: $_trc"
fi

# 27d. the unescape's awk failure degrades to the no-op path (#995 W6):
#      a dead awk (|| true) yields an empty root — the item is skipped,
#      the list is empty, and the bridge exits 0 through the no-op-hint
#      path (#1049 a C3: under the OPK_WSL_C_ROOT override this test
#      sets, no /mnt/c fallback root exists — the override arm is the
#      whole list). Discriminator: the debug trace carries NO per-item
#      row — a healthy awk over an unreachable root prints one
#      "not executable" line.
_w6d_rc=0
_w6d_out="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/fakec" PATH="/nonexistent" \
    "$BRIDGE_BIN" -EncodedCommand X 2>&1)" || _w6d_rc=$?
if [ "$_w6d_rc" -eq 0 ] &&
    printf '%s' "$_w6d_out" | grep -q 'browser-bridge\[debug\]: invoked' &&
    ! printf '%s' "$_w6d_out" | grep -q 'not executable' &&
    ! printf '%s' "$_w6d_out" | grep -q 'forwarding'; then
    pass "a dead awk skips the item (|| true), the run exits 0 via the no-op path, no candidate traced (#995 W6)"
else
    fail "awk-death leg misbehaves (rc=$_w6d_rc out=$_w6d_out)"
fi

# 27e. the single-pass \134 scan never over-decodes (#1049 a B1): a
#      root whose literal name holds "\134" (backslash + digits 134)
#      reaches the bridge in kernel form "\134134..." — a rescan loop
#      would decode the just-produced backslash together with the
#      following 134 again. The literal-name dir must resolve and
#      forward.
mkdir -p "$WORK/bs\134lit/Windows/System32/WindowsPowerShell/v1.0"
cat >"$WORK/bs\134lit/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$WORK/bs\134lit/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_fwd=$(OPK_WSL_C_ROOT="$WORK/bs\134134lit" "$BRIDGE_BIN" -EncodedCommand BS2 2>/dev/null)
if [ "$_fwd" = "FORWARDED:-EncodedCommand" ]; then
    pass "a literal \\134-name root (\134134 kernel form) never over-decodes and forwards (#1049 a B1)"
else
    fail "single-pass \\134 decode broken (got: '$_fwd')"
fi

# 27f. the \011 tab rule (#1049 a D3): a tab in a mount point prints as
#      \011 — the tab-bearing root must resolve and forward. The dir
#      name's tab is built via printf (a literal tab byte in the test
#      source is one editor pass from destruction).
_tabroot="$WORK/tab$(printf '\t')root"
mkdir -p "$_tabroot/Windows/System32/WindowsPowerShell/v1.0"
cat >"$_tabroot/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$_tabroot/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_fwd=$(OPK_WSL_C_ROOT="$WORK/tab\011root" "$BRIDGE_BIN" -EncodedCommand TAB 2>/dev/null)
if [ "$_fwd" = "FORWARDED:-EncodedCommand" ]; then
    pass "a tab-bearing root (kernel \011 escape) resolves and forwards (#1049 a D3)"
else
    fail "tab-escape decode broken (got: '$_fwd')"
fi

# 27g. #1076 pr 3: the proc-derived debug trace rows render the scrubbed
#      copy. An ESC byte rides the OPK_WSL_C_ROOT seam (operator-only
#      reachable; in production /proc/mounts content reaches the same
#      value channel) — the not-executable row and the forwarding row
#      must both render the C0+DEL trace-scrub copy (degrade-to-raw is
#      the fail-soft debug path; a live tr never degrades here).
_esc6root="$WORK/esc$(printf '\033')root"
mkdir -p "$_esc6root/Windows/System32/WindowsPowerShell/v1.0"
cat >"$_esc6root/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'FORWARDED:%s\n' "$1"
PS
chmod 755 "$_esc6root/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_esc6_fwd="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$_esc6root" "$BRIDGE_BIN" -EncodedCommand ESC 2>&1 >/dev/null)" || true
if printf '%s' "$_esc6_fwd" | grep -qF "forwarding to $WORK/escroot/Windows" &&
    ! printf '%s' "$_esc6_fwd" | grep -q "$(printf '\033')"; then
    pass "forwarding trace renders the mount-scan root scrubbed (ESC deleted mid-name, #1076 pr 3)"
else
    fail "forwarding trace carries raw bytes (got: $(printf '%s' "$_esc6_fwd" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi
_esc6b_out="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/esc2$(printf '\033')root" "$BRIDGE_BIN" -EncodedCommand ESC 2>&1 >/dev/null)" || true
if printf '%s' "$_esc6b_out" | grep -qF 'not executable by this caller' &&
    ! printf '%s' "$_esc6b_out" | grep -q "$(printf '\033')"; then
    pass "not-executable trace renders the mount-scan root scrubbed (ESC deleted, #1076 pr 3)"
else
    fail "not-executable trace carries raw bytes (got: $(printf '%s' "$_esc6b_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi
check_live "candidate twin assigned (construct pin, #1076 pr 3)" \
    "$BRIDGE_BIN" -Fq '_opk_candidate_show="$(printf'
check_live "not-executable row renders the twin (row pin, #1076 pr 3)" \
    "$BRIDGE_BIN" -Fq 'not executable by this caller: $_opk_candidate_show'

# 27h. glob characters never pathname-expand (#1051): the split is
#      word-splitting ONLY — `set -f` confined to the loop's subshell
#      (the ddev_hosts_missing idiom), the chosen root crossing back as
#      the subshell's stdout. Discriminating fixture: the token
#      globr?ot matches ONLY the sibling globroot/ tree (no literal
#      globr?ot exists) whose powershell stub writes an execution
#      marker — a glob-expanding split forwards INTO the stub (the
#      triage probe's live confirmation of the pre-fix shape). The
#      literal token cannot match anything, so the run must take the
#      no-op path: exit 0, no FORWARDED output, the marker ABSENT, and
#      the debug trace names the LITERAL token in the not-executable
#      row.
mkdir -p "$WORK/globroot/Windows/System32/WindowsPowerShell/v1.0"
# The stub bakes $WORK at WRITE time (unquoted delimiter — the house
# stub idiom, conventions.md "Quoting-aware test machinery"): the
# bridge's exec'd child inherits only the test shell's EXPORTED
# environment (WORK is a plain assignment), so a quoted heredoc would
# leave $WORK literal in the stub and degenerate the marker path to
# /glob-exec-marker — the marker assert would be vacuous (pr-01159 a
# A3). \$1 stays escaped so it expands at stub runtime.
cat >"$WORK/globroot/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<PS
#!/bin/sh
: >"$WORK/glob-exec-marker"
printf 'FORWARDED:%s\n' "\$1"
PS
chmod 755 "$WORK/globroot/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_glob27h_rc=0
_glob27h_out="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/globr?ot" "$BRIDGE_BIN" -EncodedCommand GLOB 2>&1)" || _glob27h_rc=$?
if [ "$_glob27h_rc" -eq 0 ] &&
    ! printf '%s' "$_glob27h_out" | grep -q 'FORWARDED' &&
    [ ! -e "$WORK/glob-exec-marker" ] &&
    printf '%s' "$_glob27h_out" | grep -qF "not executable by this caller: $WORK/globr?ot/Windows"; then
    pass "a glob token in the root list stays literal (no pathname expansion, no stub execution) (#1051)"
else
    fail "glob token expanded or the stub ran (rc=$_glob27h_rc out=$(printf '%s' "$_glob27h_out" | tr -d '\000-\037\177')) (#1051)"
fi
check_live "forwarding row scrubs inline (row pin, #1076 pr 3)" \
    "$BRIDGE_BIN" -Fq 'forwarding to $(printf'

# 28. the no-op hint goes to the controlling terminal, not stdout/stderr:
#     under a pty (script -e) it must appear, detached it must not.
if command -v script >/dev/null 2>&1; then
    _pty_out="$(script -qec "OPK_WSL_C_ROOT='$WORK/nowhere' '$BRIDGE_BIN'" /dev/null 2>&1 | tr -d '\r')"
    case "$_pty_out" in
        *"auto-open unavailable for the agent"*)
            pass "tty hint appears on a controlling terminal (pty)"
            ;;
        *)
            fail "tty hint missing under a pty (got: '$_pty_out')"
            ;;
    esac
else
    echo "  SKIP  tty hint under a pty (script(1) not available)"
fi

echo ""
echo "--- xdg-open fallback shim (bin/xdg-open) ---"

# Deployed layout: shim + browser-bridge side by side, reached through a
# /usr/local/bin-style symlink (readlink -f resolution).
XDG_BIN="$WORK/xdgbin"
mkdir -p "$XDG_BIN" "$WORK/localbin"
cp "$REPO/files/opencode-permissions-kit-lib/bin/xdg-open" "$XDG_BIN/xdg-open"
cp "$BRIDGE_BIN" "$XDG_BIN/browser-bridge"
chmod 755 "$XDG_BIN/xdg-open" "$XDG_BIN/browser-bridge"
ln -s "$XDG_BIN/xdg-open" "$WORK/localbin/xdg-open"

# 29. no arguments -> exit 0 (nothing to open, never a crash)
if "$WORK/localbin/xdg-open" >/dev/null 2>&1; then
    pass "xdg-open shim: no-args invocation exits 0"
else
    fail "xdg-open shim: no-args invocation crashes"
fi

# 30. agent path (no reachable powershell): delegates to browser-bridge's
#     no-op -> exit 0, silent without the debug env (login keeps polling)
_xout="$(OPK_WSL_C_ROOT="$WORK/nowhere" "$WORK/localbin/xdg-open" https://opencode.ai 2>&1)"
if [ -z "$_xout" ]; then
    pass "xdg-open shim: agent path exits 0, silent"
else
    fail "xdg-open shim: agent path leaks output (got: '$_xout')"
fi

# 31. developer path: forwards Start-Process '<url>' through browser-bridge
#     to the real powershell.exe (fake prints all args)
mkdir -p "$WORK/fakec2/Windows/System32/WindowsPowerShell/v1.0"
cat >"$WORK/fakec2/Windows/System32/WindowsPowerShell/v1.0/powershell.exe" <<'PS'
#!/bin/sh
printf 'ARGS:%s\n' "$*"
PS
chmod 755 "$WORK/fakec2/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
_xfwd="$(OPK_WSL_C_ROOT="$WORK/fakec2" "$WORK/localbin/xdg-open" 'https://opencode.ai/console/device?user_code=ABCD-EFGH&client_id=opencode-cli' 2>/dev/null)"
case "$_xfwd" in
    *Start-Process*https://opencode.ai/console/device*)
        pass "xdg-open shim: developer path sends Start-Process <url> to powershell.exe"
        ;;
    *)
        fail "xdg-open shim: developer path mangled (got: '$_xfwd')"
        ;;
esac

# 32. debug env traces through the delegation (browser-bridge reports)
if OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/nowhere" "$WORK/localbin/xdg-open" https://opencode.ai 2>&1 |
    grep -q "browser-bridge\[debug\]: no real powershell reachable"; then
    pass "xdg-open shim: debug env traces the delegated no-op decision"
else
    fail "xdg-open shim: debug delegation broken"
fi

# 33. a shim without its browser-bridge sibling degrades to exit 0
mkdir -p "$WORK/lonelybin"
cp "$XDG_BIN/xdg-open" "$WORK/lonelybin/xdg-open"
chmod 755 "$WORK/lonelybin/xdg-open"
if OPK_WSL_C_ROOT="$WORK/fakec2" "$WORK/lonelybin/xdg-open" https://opencode.ai >/dev/null 2>&1; then
    pass "xdg-open shim: missing browser-bridge sibling degrades to exit 0"
else
    fail "xdg-open shim: crashes without its browser-bridge sibling"
fi

# 34. xdg_open_real_exists (0.0.42d S1/C1): the shared never-shadow probe
# scans the whole PATH except /usr/local/bin (the kit shim's slot) — a
# real xdg-open under /usr/sbin or /snap/bin must count, our own shim
# must not.
BB_LIB="$REPO/files/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh"
mkdir -p "$WORK/xre/empty1" "$WORK/xre/empty2" "$WORK/xre/real/xdg-home"
printf '#!/bin/sh\nexit 0\n' >"$WORK/xre/real/xdg-home/xdg-open"
chmod 755 "$WORK/xre/real/xdg-home/xdg-open"
# shellcheck disable=SC1090
. "$BB_LIB"
_op="$PATH"
PATH="$WORK/xre/empty1:$WORK/xre/real/xdg-home:$WORK/xre/empty2"
if xdg_open_real_exists; then
    pass "xdg_open_real_exists: finds a real xdg-open mid-PATH"
else
    fail "xdg_open_real_exists: misses a real xdg-open mid-PATH (0.0.42d S1/C1)"
fi
PATH="$WORK/xre/empty1:$WORK/xre/empty2"
if xdg_open_real_exists; then
    fail "xdg_open_real_exists: no false positive without any xdg-open"
else
    pass "xdg_open_real_exists: no false positive without any xdg-open"
fi
# our shim's own slot must be ignored: an empty PATH except /usr/local/bin
PATH="/usr/local/bin"
if xdg_open_real_exists; then
    fail "xdg_open_real_exists: /usr/local/bin alone must not count (shim slot)"
else
    pass "xdg_open_real_exists: /usr/local/bin alone must not count (shim slot)"
fi
PATH="$_op"
# Non-absolute PATH elements never count (issue #968 W6): "." and a
# relative name RESOLVE a cwd-installed xdg-open — the old empty-only
# skip classified it "real" and would silently drop a needed shim. An
# EMPTY element stays skipped in its own right (the 0.0.42f Q1 case),
# and the absolute leg must answer through a PATH that carries empties.
mkdir -p "$WORK/xre/cwdrel/relsub"
printf '#!/bin/sh\nexit 0\n' >"$WORK/xre/cwdrel/xdg-open"
printf '#!/bin/sh\nexit 0\n' >"$WORK/xre/cwdrel/relsub/xdg-open"
chmod 755 "$WORK/xre/cwdrel/xdg-open" "$WORK/xre/cwdrel/relsub/xdg-open"
if (cd "$WORK/xre/cwdrel" && PATH=".:$WORK/xre/empty1" xdg_open_real_exists); then
    fail "xdg_open_real_exists: a '.' PATH element must not count (cwd-installed) (#968 W6)"
else
    pass "xdg_open_real_exists: a '.' PATH element must not count (cwd-installed) (#968 W6)"
fi
if (cd "$WORK/xre/cwdrel" && PATH="relsub:$WORK/xre/empty1" xdg_open_real_exists); then
    fail "xdg_open_real_exists: a relative PATH element must not count (cwd-installed) (#968 W6)"
else
    pass "xdg_open_real_exists: a relative PATH element must not count (cwd-installed) (#968 W6)"
fi
if (cd "$WORK/xre/cwdrel" && PATH="::$WORK/xre/real/xdg-home" xdg_open_real_exists); then
    pass "xdg_open_real_exists: empty elements stay skipped, the absolute leg still answers (#968 W6)"
else
    fail "xdg_open_real_exists: empty elements must stay skipped while the absolute leg answers (#968 W6)"
fi
unset _op
# wiring: update.sh and status.sh route their guards through the helper
# (update's guard lives in sh/update-core.sh since #346 wave 2)
live_src "$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh" |
    grep -qF 'xdg_open_real_exists' &&
    pass "update.sh never-shadow guard uses the shared probe" ||
    fail "update.sh never-shadow guard uses the shared probe (0.0.42d S1/C1)"
live_src "$REPO/files/opencode-permissions-kit-lib/sh/status-core.sh" |
    grep -qF 'xdg_open_real_exists' &&
    pass "status.sh never-shadow verdict uses the shared probe" ||
    fail "status.sh never-shadow verdict uses the shared probe (0.0.42d S1/C1)"

# 35. a target containing a single quote degrades to the SILENT no-op
# (0.0.42d Q1 — the shim's only injection defense had zero runtime
# coverage; the quote-guard fires BEFORE the browser-bridge exec, so
# the output must stay empty where a bridge invocation would print
# its tty hint).
_qt_out="$(OPK_WSL_C_ROOT="$WORK/fakec2" "$WORK/localbin/xdg-open" "https://x.example/It's" 2>&1)"
_qt_rc=$?
if [ "$_qt_rc" -eq 0 ] && [ -z "$_qt_out" ]; then
    pass "xdg-open shim: single-quote target degrades to the silent no-op"
else
    fail "xdg-open shim: single-quote target must never reach the bridge (rc=$_qt_rc out=$_qt_out)"
fi

# --- F18: marker-less kit block cannot eat foreign comments -----------------------
# The stripper consumed EVERY comment line below a begin marker whose
# end marker was hand-destroyed — "never eat foreign content" held for
# code, not for comments. The consumption is bounded to the kit block's
# 9 inner lines now; anything past that prints. Build the worst case:
# begin + 9 kit lines, NO end marker, then foreign comments + content.
CONF2="$WORK/f18.conf"
{
    printf '%s\n' \
        '# opencode permissions kit browser bridge -- begin' \
        '# Managed by the opencode permissions kit (issues #91, #100). Every line' \
        '# in this block is a comment for WSL -- no section, no key, no effect on' \
        '# WSL itself. The `open` npm package bundled in opencode scans' \
        '# /etc/wsl.conf for the first `root =` line to locate powershell.exe; the' \
        '# carrier line at the end of this block wins that scan and redirects it' \
        '# to the kit stand-in, keeping opencode device logins alive on a' \
        '# hardened /mnt/c. Do not edit -- `opk uninstall` removes this block.' \
        '# ----------------------------------------------------------------------\rroot = /usr/local/lib/opencode-permissions-kit/wsl'
    printf '%s\n' \
        '# my own comment stays (F18)' \
        '[boot]' \
        'systemd=true'
} >"$CONF2"
# Direct call with OPK_WSL_CONF on the fixture (bb() pins the default
# $CONF — routing through it made the first draft of this pin vacuous).
OPK_WSL_CONF="$CONF2" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_write_conf "$2"' _ "$BRIDGE_SH" "$LIBDIR" >/dev/null 2>&1 || true
if grep -q '^# my own comment stays (F18)$' "$CONF2" &&
    grep -q '^systemd=true$' "$CONF2"; then
    pass "marker-less block: foreign comments survive the bounded stripper (#211 a F18)"
else
    fail "marker-less block: foreign comments survive the bounded stripper (#211 a F18)"
fi
# The fresh block's end marker is the discriminator (#211 b W6): the
# fixture's marker-less block has NO '-- end' line — only a real
# browser_bridge_write_conf run puts one there. Without this assert a
# dead/no-op write function passed the old check (the fixture's own
# 'Managed by' line satisfied the count). The lowercase 'managed by'
# disjunct never matched the real 'Managed by' text and is gone
# (#211 b W26).
if grep -q '^# opencode permissions kit browser bridge -- end\r\?$' "$CONF2"; then
    pass "the fresh kit block is written (strip + prepend still work) (#211 a F18)"
else
    fail "the fresh kit block is written (strip + prepend still work) (#211 b W6)"
fi
CONF="$WORK/orig.conf" # restore for any later sections

echo ""
echo "--- CRLF robustness (issue #968 W12): Windows-editor re-save ---"

# A Windows editor re-save gives EVERY line a trailing CR — the W12 legs:
# the `$`-anchored marker greps/awks stop matching, fix re-runs stack
# duplicate carriers, and uninstall skips the conf rewrite while the
# stand-in tree still goes (dangling carrier). _crlf builds that fixture
# shape: every line of an LF file gains \r\n (the carrier's own mid-line
# CR survives — read keeps it, printf re-appends the trailing one).
_crlf() {
    while IFS= read -r _cl; do
        printf '%s\r\n' "$_cl"
    done <"$1" >"$2"
}

# 36. the CRLF-tolerant probes see a re-saved kit block and legacy section
printf '# opencode permissions kit browser bridge -- begin\n# x\n# ---\rroot = /old/lib/wsl\n# opencode permissions kit browser bridge -- end\n\n[boot]\nsystemd=true\n' \
    >"$WORK/crlf-src.conf"
_crlf "$WORK/crlf-src.conf" "$CONF"
if BB_CALL='browser_bridge_carrier_present' bb; then
    pass "carrier probe detects a CRLF re-saved kit block (#968 W12)"
else
    fail "carrier probe misses a CRLF re-saved kit block (W12 warning/uninstall legs stay open)"
fi
printf '[opencode-permissions-kit]\nroot = /old/wsl\n\n[boot]\nsystemd=true\n' >"$WORK/crlf-legacy-src.conf"
_crlf "$WORK/crlf-legacy-src.conf" "$CONF"
if BB_CALL='browser_bridge_legacy_present' bb; then
    pass "legacy probe detects a CRLF re-saved 0.0.36 section (#968 W12)"
else
    fail "legacy probe misses a CRLF re-saved legacy section (W12 strip leg stays open)"
fi
printf '[boot]\nsystemd=true\n' >"$WORK/crlf-plain-src.conf"
_crlf "$WORK/crlf-plain-src.conf" "$CONF"
if BB_CALL='browser_bridge_carrier_present' bb || BB_CALL='browser_bridge_legacy_present' bb; then
    fail "probe false-positives on a CRLF conf without kit content (#968 W12)"
else
    pass "probes stay false on a CRLF conf without kit content (#968 W12)"
fi
# stderr-first redirect order (#1008 a A2): redirections apply left-to-right,
# so a trailing input-redirect failure would leak the shell's own error line
# past the probe's 2>/dev/null. On an unreadable conf the probe must come
# back rc 1 (absent arm) with EMPTY stderr.
# Root-run suites bypass mode 000 (no open failure) — there this pin passes
# for an unrelated reason and carries no regression sensitivity; non-root
# runs (the house norm: CI lanes, sandbox policy) discriminate (#1008 b A7).
printf '[boot]\nsystemd=true\n' >"$WORK/crlf-unreadable.conf"
chmod 000 "$WORK/crlf-unreadable.conf"
_uconf_rc=0
_uconf_err="$(OPK_WSL_CONF="$WORK/crlf-unreadable.conf" OPK_WSL_SUDO="" OPK_WSL_FORCE=1 \
    sh -c '. "$1" && browser_bridge_carrier_present' _ "$BRIDGE_SH" 2>&1)" || _uconf_rc=$?
if [ "$_uconf_rc" -ne 0 ] && [ -z "$_uconf_err" ]; then
    pass "probe on an unreadable conf: rc 1, stderr silent (redirect order, #1008 a A2)"
else
    fail "probe on an unreadable conf: rc=$_uconf_rc stderr=$_uconf_err (must be 1 + silent, #1008 a A2)"
fi

# 37. write leg: a re-run on the CRLF file strips the old block (and a
# CRLF legacy section) instead of stacking a duplicate carrier
printf '[automount]\nenabled = true\n' >"$WORK/crlf-foreign.conf"
# block-only source (begin .. end + the trailing blank) — the same
# consumption bound that preserves foreign content stops the stripper at
# any line after the block, so the fixtures keep block and foreign apart
printf '# opencode permissions kit browser bridge -- begin\n# x\n# ---\rroot = /old/lib/wsl\n# opencode permissions kit browser bridge -- end\n\n' \
    >"$WORK/crlf-block.conf"
{
    cat "$WORK/crlf-foreign.conf"
    cat "$WORK/crlf-block.conf"
    printf '[opencode-permissions-kit]\nroot = /old2/wsl\n\n'
} >"$WORK/crlf-write-src.conf"
_crlf "$WORK/crlf-write-src.conf" "$CONF"
BB_CALL='browser_bridge_write_conf "$1"' bb "$LIBDIR"
if [ "$(tr -d '\r' <"$CONF" | grep -c '^# opencode permissions kit browser bridge -- begin$')" = 1 ] &&
    [ "$(grep -c 'root = '"$LIBDIR"'/wsl' "$CONF")" = 1 ] &&
    ! grep -q '/old/' "$CONF" &&
    ! grep -q 'opencode-permissions-kit\]' "$CONF" &&
    opk_scan_ok "$CONF" "$LIBDIR"; then
    pass "CRLF re-save: re-run replaces the block, no duplicate carrier (#968 W12)"
else
    fail "CRLF re-save: re-run stacks duplicates or mangles the conf (#968 W12)"
fi
_crlf "$WORK/crlf-foreign.conf" "$WORK/crlf-foreign-crlf.conf"
if tail -n +12 "$CONF" | diff -q - "$WORK/crlf-foreign-crlf.conf" >/dev/null 2>&1; then
    pass "CRLF re-save: foreign lines stay byte-for-byte below the fresh block (#968 W12)"
else
    fail "CRLF re-save: foreign lines altered by the rewrite (#968 W12)"
fi

# 38. remove leg: uninstall finds the CRLF block, rewrites the conf AND
# drops the stand-in tree — no dangling carrier, the rc-0 report is honest
{
    cat "$WORK/crlf-foreign.conf"
    cat "$WORK/crlf-block.conf"
} >"$WORK/crlf-remove-src.conf"
_crlf "$WORK/crlf-remove-src.conf" "$CONF"
mkdir -p "$LIBDIR/wsl/c"
if BB_CALL='browser_bridge_remove "$1"' bb "$LIBDIR" &&
    ! tr -d '\r' <"$CONF" | grep -q 'browser bridge -- begin' &&
    ! grep -q 'root = ' "$CONF" &&
    [ ! -e "$LIBDIR/wsl" ] &&
    diff -q "$CONF" "$WORK/crlf-foreign-crlf.conf" >/dev/null 2>&1; then
    pass "CRLF re-save: uninstall removes the block, no dangling carrier (#968 W12)"
else
    fail "CRLF re-save: uninstall leaves a dangling carrier or lies (#968 W12)"
fi

# 39. wiring: the external verdicts route through the CRLF-tolerant probe
# (as-opencode-core sources no bridge lib — its inline tr pass is the one
# non-helper spelling), plus the fail-safe stub arms at the entries
check_live "wrapper warning reads the carrier through a CRLF pass, seam-driveable (#968 W12, #1008 b A6)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/as-opencode-core.sh" \
    -Fq 'tr -d '\''\r'\'' 2>/dev/null <"${OPK_WSL_CONF-/etc/wsl.conf}"'
check_live "install wording routes through the CRLF-tolerant probe (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/install-core.sh" \
    -qF 'browser_bridge_carrier_present'
check_live "update wording routes through the CRLF-tolerant probe (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh" \
    -qF 'browser_bridge_carrier_present'
check_live "status verdict routes through the CRLF-tolerant probe (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/status-core.sh" \
    -qF 'browser_bridge_carrier_present'
check_live "uninstall consent gate routes through the CRLF-tolerant probes (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/uninstall-core.sh" \
    -qF 'browser_bridge_legacy_present'
check_live "declined hint reads the conf through the driveable seam (#1008 a A3)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/uninstall-core.sh" \
    -Fq 'tr -d '\''\r'\'' 2>/dev/null <"${OPK_WSL_CONF-/etc/wsl.conf}"'
check_live "install.sh arms a fail-safe carrier-probe stub (#968 W12)" \
    "$REPO/files/install.sh" \
    -qF 'browser_bridge_carrier_present() { return 1; }'
check_live "update-core arms a fail-safe carrier-probe stub (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh" \
    -qF 'browser_bridge_carrier_present() { return 1; }'
check_live "uninstall.sh arms fail-safe kit-content-probe stubs (#968 W12)" \
    "$REPO/files/opencode-permissions-kit-lib/management/uninstall.sh" \
    -qF 'browser_bridge_legacy_present() { return 1; }'

CONF="$WORK/orig.conf" # restore for any later sections

echo ""
# --- #1075 pr 2: the invocation trace renders the argv twin -------------------
# The trace composes operator argv ($*) plus the resolved identity — the
# C0+DEL scrub (faithful printable bytes) with the already-printf renderer
# (values as arguments). Legs: a raw ESC in argv must not re-materialize on
# stderr; a text-spelled escape must render verbatim text; clean argv
# renders byte-identical. The trace is stderr-only under the debug env —
# the absence legs are sound unscoped.
_bb_esc_rc=0
_bb_esc_out="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/nowhere" "$BRIDGE_BIN" "ar$(printf '\033')g1" arg2 2>&1)" || _bb_esc_rc=$?
if printf '%s' "$_bb_esc_out" | grep -qF 'browser-bridge[debug]: invoked as' &&
    printf '%s' "$_bb_esc_out" | grep -F 'invoked as' | grep -qF 'args: arg1 arg2' &&
    ! printf '%s' "$_bb_esc_out" | grep -q "$(printf '\033')"; then
    pass "invocation trace: ESC argv renders the scrubbed twin, clean args faithful (#1075 pr 2)"
else
    fail "invocation trace ESC scrub broken (out=$(printf '%s' "$_bb_esc_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
_bb_ts_rc=0
_bb_ts_out="$(OPK_BROWSER_BRIDGE_DEBUG=1 OPK_WSL_C_ROOT="$WORK/nowhere" "$BRIDGE_BIN" 'ar\033g' 2>&1)" || _bb_ts_rc=$?
if printf '%s' "$_bb_ts_out" | grep -F 'invoked as' | grep -qF 'args: ar\033g' &&
    ! printf '%s' "$_bb_ts_out" | grep -q "$(printf '\033')"; then
    pass "invocation trace: text-spelled escape renders verbatim, never a real ESC (#1075 pr 2, #1083 a A1 renderer)"
else
    fail "invocation trace text-spelled leg broken (out=$(printf '%s' "$_bb_ts_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "invocation trace pins the trace composition (composition pin; armament held by the sibling _bb_dbg pin, #1075 pr 2)" \
    "$BRIDGE_BIN" -Fq '_bb_trace='
check_live "invocation trace renders the scrubbed compose (row pin, #1075 pr 2)" \
    "$BRIDGE_BIN" -Fq '_bb_dbg "$(printf'

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All browser bridge tests passed.${NC}"
exit 0
