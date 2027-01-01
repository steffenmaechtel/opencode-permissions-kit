#!/bin/sh
# Unit tests for the Windows hosts bridge (ddev-hosts.sh + kit CLI +
# ddev() hook): ddev running as opencode cannot manage the Windows hosts
# file; the kit never grants the agent hosts access — instead the
# developer gets a ready-made command that uses ddev's own elevation path
# (`ddev hostname <name> 127.0.0.1` as the dev user -> ddev-hostname.exe
# -> Windows UAC dialog).
# Run: sh tests/unit/test-ddev-hosts.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
FILES="$SCRIPT_DIR/../../files"
HOSTS="$FILES/opencode-permissions-kit-lib/sh/ddev-hosts.sh"
FUNC="$FILES/opencode-permissions-kit-lib/sh/ddev-terminal.sh"
KIT="$FILES/opencode-permissions-kit-lib/bin/opk"
INSTALL="$FILES/install.sh"
INSTALL_CORE="$FILES/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$FILES/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$FILES/opencode-permissions-kit-lib/sh/update-core.sh"
DEPLOYLIB="$FILES/opencode-permissions-kit-lib/sh/deploy-lib.sh"
STATUS="$FILES/opencode-permissions-kit-lib/management/status.sh"
STATUS_CORE="$FILES/opencode-permissions-kit-lib/sh/status-core.sh"
MAKEFILE="$SCRIPT_DIR/../../Makefile"

# Shared harness (issue #394 adoption): pass/fail, colors, counters
# and the summary gate live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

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

echo ""
echo "Windows hosts bridge Tests (ddev-hosts)"
echo "======================================="
echo ""

# --- 1. hostname list from config.yaml ---------------------------------------

mkdir -p "$WORK/proj1/.ddev" "$WORK/proj2/.ddev" "$WORK/proj3/.ddev"
printf 'name: base-typo3-modulset\nproject_tld: local\ntype: typo3\n' >"$WORK/proj1/.ddev/config.yaml"
printf 'type: php\nadditional_hostnames:\n  - shop\n  - api\nadditional_fqdns:\n  - full.example.com\n  - "*.wild.io"\n' >"$WORK/proj2/.ddev/config.yaml"
printf 'name: With_Upper_Case\ntype: php\n' >"$WORK/proj3/.ddev/config.yaml"

# issue #843 (sibling sweep): quoted keys and whitespace-preceded
# trailing comments are YAML shapes ddev resolves — the raw readers fed
# `mysite#note` / `de#germany` into hostname material or read the key
# EMPTY (basename/tld fallback).
mkdir -p "$WORK/proj843/.ddev"
printf '"name": Quoted_Proj\n"project_tld": local # germany\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: quoted keys + trailing comment resolve (#843)" \
    "quoted_proj.local" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name: My_Proj # note\ntype: php\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: commented name resolves (#843)" \
    "my_proj.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name: my#site\ntype: php\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: glued # stays a plain string (#843, yaml comment rule)" \
    "my#site.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name: q868\n"additional_hostnames": ["shop"]\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: quoted additional_hostnames resolves (#868 a W2)" \
    "q868.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name : spaced\ntype: php\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: space-before-colon name resolves (#868 a W3)" \
    "spaced.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf "name: sq868\nadditional_fqdns:\n  - 'full.example.com'\n" >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: single-quoted fqdn item resolves (#868 a W5)" \
    "sq868.ddev.site
full.example.com" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name: tld868\n"project_tld": example.org\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: quoted project_tld resolves (#868 b Q4)" \
    "tld868.example.org" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"
printf 'name: # commented away\ntype: php\n' >"$WORK/proj843/.ddev/config.yaml"
assert_eq "list: comment-as-value name falls back to the basename (#868 b Q4)" \
    "proj843.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj843")"

assert_eq "list: name + custom project_tld" \
    "base-typo3-modulset.local" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj1")"
# NOTE: no `read`-splitting of the function output — dash buffers pipe
# reads and can swallow lines. The primary hostname is line 1, extras are
# sorted by the lib; compare against the sorted whole instead.
assert_eq "list: dir basename + default tld, additional_hostnames + fqdns, wildcards skipped" \
    "api.ddev.site
full.example.com
proj2.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2" | sort' _ "$HOSTS" "$WORK/proj2")"
assert_eq "list: name lowercased (ddev uses ToLower)" \
    "with_upper_case.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj3")"

# #866 a A3: a hand-quoted yaml name/tld reads back clean — the reader
# strips BOTH quote forms like the sibling yaml readers (ddev-handover,
# ddev-terminal); a single-quoted name used to yield `'quoted-proj'.local`
# (quotes survive, the hosts line never matched what ddev serves).
mkdir -p "$WORK/proj4/.ddev"
printf "name: 'quoted-proj'\nproject_tld: 'local'\ntype: typo3\n" >"$WORK/proj4/.ddev/config.yaml"
assert_eq "list: single-quoted yaml name + tld read clean (#866 a A3)" \
    "quoted-proj.local" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj4")"

# issue #46: config.yaml with Windows CRLF line endings — block-list items
# kept their \r and it ended up mid-hostname ("name\r.tld"): the terminal
# renders the tail at column 0 (".localosts (win)", ".localdd:") and the
# hosts-file grep never matches, so an added hostname stays "missing".
mkdir -p "$WORK/projcrlf/.ddev"
printf 'name: crlf-proj\r\nproject_tld: local\r\nadditional_hostnames:\r\n  - extra\r\nadditional_fqdns:\r\n  - full.example.com\r\n' >"$WORK/projcrlf/.ddev/config.yaml"
assert_eq "list: CRLF config.yaml yields clean hostnames (issue #46)" \
    "crlf-proj.local
extra.local
full.example.com" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2" | sort' _ "$HOSTS" "$WORK/projcrlf")"
if sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/projcrlf" | grep -q "$(printf '\r')"; then
    fail "list: CR byte leaked into hostname output (issue #46)"
else
    pass "list: no CR byte in hostname output (issue #46)"
fi

# issue #934 D1: trailing-whitespace block scalars and wrapped flow
# lists are VALID yaml spellings ddev resolves — the untrimmed scalar
# fed whitespace into the hostname (hosts-file grep defeated), the
# first-fragment exit dropped every continuation item (hosts hint
# under-reported). Trailing whitespace is spelled with printf octal
# escapes so the load-bearing bytes stay visible.
mkdir -p "$WORK/proj934/.ddev"
printf 'name: nine34\nadditional_hostnames:\n  - shop\040\040\n' >"$WORK/proj934/.ddev/config.yaml"
assert_eq "list: block scalar with trailing whitespace reads trimmed (#934)" \
    "nine34.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2"' _ "$HOSTS" "$WORK/proj934")"
printf 'name: nine34\nadditional_hostnames: [api,\n  shop]\n' >"$WORK/proj934/.ddev/config.yaml"
assert_eq "list: wrapped flow list keeps the continuation item (#934)" \
    "api.ddev.site
nine34.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2" | sort' _ "$HOSTS" "$WORK/proj934")"
printf 'name: nine34\nadditional_hostnames: [\n  shop]\n' >"$WORK/proj934/.ddev/config.yaml"
assert_eq "list: flow list closed on a continuation line keeps the item (#934)" \
    "nine34.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2" | sort' _ "$HOSTS" "$WORK/proj934")"

# issue #1173: a flow list ENTIRELY on its own line under the
# empty-value key is a VALID spelling ddev (yaml.v3) resolves — the
# inlist block recognized only "- item" lines and silently dropped
# it from the hosts hint (this reader has no runtime backstop).
mkdir -p "$WORK/proj1173/.ddev"
printf 'name: eleven73\nadditional_hostnames:\n  [shop]\n' >"$WORK/proj1173/.ddev/config.yaml"
assert_eq "list: flow list entirely on its own line keeps the item (#1173)" \
    "eleven73.ddev.site
shop.ddev.site" \
    "$(sh -c '. "$1" && ddev_hosts_list "$2" | sort' _ "$HOSTS" "$WORK/proj1173")"

# --- 2. missing check against the Windows hosts file --------------------------

printf '127.0.0.1 localhost\n127.0.0.1 base-typo3-modulset.local other.local\n' >"$WORK/winhosts"

assert_eq "missing: present hostname not reported" "" \
    "$(DDEV_WIN_HOSTS="$WORK/winhosts" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/proj1")"
# issue #21: hostnames under the DEFAULT tld (*.ddev.site) are never
# reported — ddev's public wildcard DNS already resolves them, no hosts
# entry is needed. additional_fqdns with a real domain still count.
assert_eq "missing: *.ddev.site skipped (wildcard DNS), custom fqdns reported" \
    "full.example.com" \
    "$(DDEV_WIN_HOSTS="$WORK/winhosts" sh -c '. "$1" && ddev_hosts_missing "$2" | sort' _ "$HOSTS" "$WORK/proj2")"
assert_eq "missing: custom project_tld hostnames reported (need hosts entries)" \
    "base-typo3-modulset.local" \
    "$(DDEV_WIN_HOSTS="$WORK/nonexistent" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/proj1")"
assert_eq "missing: default-tld project fully silent (wildcard DNS)" "" \
    "$(DDEV_WIN_HOSTS="$WORK/nonexistent" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/proj3")"

# (#824 D3) glob-off around the split: a wildcard additional_hostname
# (the fqdns leg filters wildcards, the hostnames leg does not) used to
# expand against the CALLER's cwd BEFORE the charset gate — an
# agent-plantable file matching the pattern yielded a charset-clean
# token that reached `ddev hostname` argv. Plant the match and run from
# the planted cwd: the raw wildcard token must be refused (only the
# legitimate base name lists), never silently replaced by the file name.
mkdir -p "$WORK/globproj/.ddev" "$WORK/globcwd"
printf 'name: globproj\nproject_tld: example.com\nadditional_hostnames:\n  - "foo*"\n' >"$WORK/globproj/.ddev/config.yaml"
: >"$WORK/globcwd/foo9.example.com"
assert_eq "missing: glob-matching plant does not resolve the wildcard token (#824 D3)" \
    "globproj.example.com" \
    "$(cd "$WORK/globcwd" && DDEV_WIN_HOSTS="$WORK/nonexistent" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/globproj")"
if live_src "$HOSTS" | awk '/^ddev_hosts_missing\(\)/,/^}/' | grep -q 'set -f' &&
    ! live_src "$HOSTS" | awk '/^ddev_hosts_missing\(\)/,/^}/' | grep -q 'set +f'; then
    pass "missing loop runs glob-off inside a subshell (R-a5: no bare restore to skip)"
else
    fail "missing loop lost the subshell-confined set -f (R-a5)"
fi
# (R-a5) executed: a caller running set -f keeps its glob-off state after
# the call — the unconditional set +f restore used to flip it back on;
# the subshell confines the glob-off to the call in both directions. $-
# carries `f` while globbing is OFF (noglob), so *f* = the caller's
# glob-off survived.
_d5_state="$(cd "$WORK/globcwd" && sh -c 'set -f; . "$1" && ddev_hosts_missing "$2" >/dev/null; case $- in *f*) echo GLOB-OFF ;; *) echo GLOB-ON ;; esac' _ "$HOSTS" "$WORK/globproj")"
assert_eq "caller's set -f survives the missing loop (R-a5)" "GLOB-OFF" "$_d5_state"

# (#881 WO-2) a space-carrying yaml list item must arrive at the charset
# gate WHOLE (line-wise read). The old for-word split broke the line on
# its interior space, and both fragments passed the gate as separate
# charset-clean "hostnames" that were rendered and added separately. The
# gate refuses the whole line (whitespace is outside the allowed charset)
# — ddev itself never writes such names.
mkdir -p "$WORK/spaceproj/.ddev"
printf 'name: spaceproj\nproject_tld: example.com\nadditional_hostnames:\n  - "foo bar"\n' >"$WORK/spaceproj/.ddev/config.yaml"
assert_eq "missing: space-carrying yaml item refused whole, not split into fragments (#881 WO-2)" \
    "spaceproj.example.com" \
    "$(DDEV_WIN_HOSTS="$WORK/nonexistent" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/spaceproj")"

# Word-boundary safety: a longer hostname containing the checked one must
# NOT count as present.
printf '127.0.0.1 localhost\n127.0.0.1 xbase-typo3-modulset.localy\n' >"$WORK/winhosts2"
assert_eq "missing: substring hosts do not satisfy the check" \
    "base-typo3-modulset.local" \
    "$(DDEV_WIN_HOSTS="$WORK/winhosts2" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/proj1")"

# C22: regex metacharacters in a hostname (brackets, plus) must compare as
# LITERAL fields — the old grep -E interpolation never matched "[y]" (the
# hostname was re-added forever) and let "+" false-match other names.
mkdir -p "$WORK/projmeta/.ddev"
printf 'type: php\nname: meta-proj\nproject_tld: test\nadditional_fqdns:\n  - weird[y]name.test\n  - plus+name.test\n' >"$WORK/projmeta/.ddev/config.yaml"
printf '127.0.0.1 localhost meta-proj.test weird[y]name.test plus+name.test\n' >"$WORK/winhosts3"
assert_eq "missing: metacharacter hostnames match literally (0.0.38 C22)" "" \
    "$(DDEV_WIN_HOSTS="$WORK/winhosts3" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/projmeta")"

# issue #46 follow-up: a hostname parsed from a CRLF config.yaml must
# match a cleanly added hosts entry (and a CRLF hosts file) — otherwise
# status reports it missing forever no matter how often the user adds it.
printf '127.0.0.1 crlf-proj.local extra.local full.example.com\n' >"$WORK/winhostscrlf"
assert_eq "missing: CRLF-parsed hostnames match clean hosts entries (issue #46)" "" \
    "$(DDEV_WIN_HOSTS="$WORK/winhostscrlf" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/projcrlf")"
printf '127.0.0.1 crlf-proj.local extra.local full.example.com\r\n' >"$WORK/winhostscrlf"
assert_eq "missing: CRLF hosts entries still count as present (issue #46)" "" \
    "$(DDEV_WIN_HOSTS="$WORK/winhostscrlf" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/projcrlf")"

# Unreadable/absent hosts file: everything counts as missing (hint shows).
assert_eq "missing: absent hosts file => all hostnames reported" \
    "base-typo3-modulset.local" \
    "$(DDEV_WIN_HOSTS="$WORK/nonexistent" sh -c '. "$1" && ddev_hosts_missing "$2"' _ "$HOSTS" "$WORK/proj1")"

# --- 3. add: uses ddev's own elevation path as the developer -------------------

if live_src "$HOSTS" | grep -qF '"$dha_bin" hostname "$1" 127.0.0.1' &&
    live_src "$HOSTS" | grep -qF '_dha_hostname "$dha_h"'; then
    pass "add runs ddev hostname <name> 127.0.0.1 (ddev native UAC flow, via _dha_hostname)"
else
    fail "add runs ddev hostname <name> 127.0.0.1 (ddev native UAC flow, via _dha_hostname)"
fi
# absolute-value gate (issue #1205, the #1120 family shape): a relative
# command -v hit is never adopted (its [ -x ] consult would classify
# against this process's CWD) — non-absolute falls to the standard
# locations, absent stays the not-installed refusal.
check_live "ddev-hosts resolution: only an absolute PATH hit is adopted (#1205)" \
    "$HOSTS" -qF '/*) [ -x "$dha_bin" ] || dha_bin="" ;;'
if live_src "$HOSTS" | grep -qF 'sudo -u "$dha_dev" env HOME="$dha_dev_h"' &&
    live_src "$HOSTS" | grep -qF "sh -c 'cd / && exec" &&
    live_src "$HOSTS" | grep -qF 'cannot resolve the home of' &&
    ! live_src "$HOSTS" | grep -qF 'dha_dev_h="/home/$dha_dev"'; then
    pass "add re-execs as the DEFAULT user when called via sudo, REQUIRED home (pr-309 c M1, #1047)"
else
    fail "add re-execs as the DEFAULT user when called via sudo (pr-309 c M1, #1047)"
fi
# REQUIRED (issue #1047): an unresolvable developer home refuses the
# command (rc 1, named stderr row) BEFORE any ddev hop — no /home/<name>
# guess reaches ddev. The drive needs a SECOND existing user for the hop
# arm ('nobody': uid differs from the runner's on every supported host)
# and a silencing getent stub; the stub PATH keeps the run hermetic.
# Issue #1278: the stub is a FILE on the stub PATH (absolute, the gate's
# healthy shape) answering nothing — a getent SHELL FUNCTION is a
# bare-name non-verdict the health gate now refuses, which would flip
# this drive onto the gate arm. The stub dir rides IN FRONT of
# HOSTS_STUB so its getent wins the lookup; the shared HOSTS_STUB stays
# getent-free (the dash-arg drive below relies on reaching the
# hostname check past a resolvable home).
_1047_SILENT="$WORK/getent-silent"
mkdir -p "$_1047_SILENT"
printf '#!/bin/sh\nexit 1\n' >"$_1047_SILENT/getent"
chmod 755 "$_1047_SILENT/getent"
_hosts_rc=0
_hosts_out="$(PATH="$_1047_SILENT:$HOSTS_STUB:$PATH" DDEV_HOSTS_DEV_USER=nobody SUDO_USER="" \
    sh -c '. "$1" >/dev/null 2>&1; ddev_hosts_add no-such-host-1047.test' _ "$HOSTS" 2>&1)" || _hosts_rc=$?
if [ "$_hosts_rc" -eq 1 ] && printf '%s' "$_hosts_out" | grep -qF "cannot resolve the home of 'nobody'"; then
    pass "unresolvable dev home: ddev_hosts_add refuses rc 1, no /home/<name> hop (#1047)"
else
    fail "unresolvable dev home refuse (rc=$_hosts_rc out=$_hosts_out) (#1047)"
fi
# hostile-cwd arm (issue #1278, the #1205 posture / #1120 shape): the
# command runs FROM a hostile scratch cwd whose bin/ carries a plain 755
# getent writing a marker, PATH "bin:$HOSTS_STUB:$PATH" — bin FIRST, so
# command -v answers the RELATIVE bin/getent and the pre-fix resolution
# would have executed it by name. The gate must refuse fail-closed AND
# the planted binary must never EXECUTE (marker-file proof). The dev
# seam names NOBODY (a second existing user, the #1047 drive's shape —
# the SUITE user empties the dev resolution into the direct arm, which
# never reaches the gate) and ddev stays STUBBED on the stub PATH: the
# refusal fires before any hop, the recorder proves it. The arm owns
# its OWN stub dir and recorder: the suite's HOSTS_STUB/DDEV_CALLS are
# defined only further down — up here they read EMPTY, and an empty
# stub PATH would let the real ddev answer the direct arm.
mkdir -p "$WORK/hosts-hostile/bin" "$WORK/hosts-1278-stub"
printf '#!/bin/sh\n: >"%s"\n' "$WORK/hosts-planted-marker" >"$WORK/hosts-hostile/bin/getent"
chmod 755 "$WORK/hosts-hostile/bin/getent"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\n' "$WORK/hosts-1278-ddev.calls" >"$WORK/hosts-1278-stub/ddev"
chmod 755 "$WORK/hosts-1278-stub/ddev"
: >"$WORK/hosts-1278-ddev.calls"
_dh_hcw_rc=0
_dh_hcw_out="$(cd "$WORK/hosts-hostile" && DDEV_HOSTS_DEV_USER=nobody SUDO_USER="" sh -c '
    PATH="bin:$1:$PATH"
    export PATH DDEV_HOSTS_DEV_USER SUDO_USER
    . "$2" >/dev/null
    ddev_hosts_add no-such-host-1278.test
' _ "$WORK/hosts-1278-stub" "$HOSTS" 2>&1)" || _dh_hcw_rc=$?
if [ "$_dh_hcw_rc" -eq 1 ] &&
    printf '%s' "$_dh_hcw_out" | grep -qF 'getent is required but not installed' &&
    [ ! -e "$WORK/hosts-planted-marker" ] &&
    [ ! -s "$WORK/hosts-1278-ddev.calls" ]; then
    pass "hostile-cwd planted getent: fail-closed refusal, planted binary never executed (#1278)"
else
    fail "hostile-cwd planted getent arm drifted (rc=$_dh_hcw_rc out=$_dh_hcw_out marker=$([ -e "$WORK/hosts-planted-marker" ] && echo present || echo absent) ddev=$([ -s "$WORK/hosts-1278-ddev.calls" ] && echo called || echo silent)) (#1278)"
fi
# bare-name arm (issue #1278, the test-install-core.sh triage posture):
# a getent SHELL FUNCTION makes command -v answer the bare name — a
# non-verdict under the gate — so the command refuses before the
# function could answer the home. Hermetic like the drive above: nobody
# keeps the resolution arm reachable, the stubbed ddev recorder proves
# the refusal fires BEFORE any hop. The recorder is the arm's own file.
: >"$WORK/hosts-1278-ddev.calls"
_dh_bare_rc=0
_dh_bare_out="$(PATH="$WORK/hosts-1278-stub:$PATH" DDEV_HOSTS_DEV_USER=nobody SUDO_USER="" sh -c '
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    export DDEV_HOSTS_DEV_USER SUDO_USER
    . "$1" >/dev/null
    ddev_hosts_add no-such-host-1278.test
' _ "$HOSTS" 2>&1)" || _dh_bare_rc=$?
if [ "$_dh_bare_rc" -eq 1 ] &&
    printf '%s' "$_dh_bare_out" | grep -qF 'getent is required but not installed' &&
    ! printf '%s' "$_dh_bare_out" | grep -qF 'planted-answer' &&
    [ ! -s "$WORK/hosts-1278-ddev.calls" ]; then
    pass "bare-name getent (shell function): the non-verdict refuses, the function never answers (#1278)"
else
    fail "bare-name getent arm drifted (rc=$_dh_bare_rc out=$_dh_bare_out ddev=$([ -s "$WORK/hosts-1278-ddev.calls" ] && echo called || echo silent)) (#1278)"
fi
check_live "ddev-hosts getent health gate: only an absolute hit feeds the probe (#1278)" \
    "$HOSTS" -Fq '/*) [ -x "$_dhag_bin" ] && _dhag_ok=1 ;;'
check_live "the refusal row renders the stripped display twin (#1155 a A13)" \
    "$HOSTS" -Fq '_dha_dev_show="$(printf'
check_live "add is a no-op when nothing is missing" "$HOSTS" -q 'nothing to do'
check_live "add prints a manual PowerShell fallback on failure" "$HOSTS" -q 'Add-Content'
check "PowerShell hint uses a placeholder, never the interpolated hostname (0.0.39a S5)" \
    sh -c "! grep -qF -- \"-Value '127.0.0.1 \$dha_arg'\" \"\$1\" && grep -qF -- \"-Value '127.0.0.1 <hostname>'\" \"\$1\"" _ "$HOSTS"
check_live "hostname charset gate: non [A-Za-z0-9.-] names are dropped (0.0.39a S5)" \
    "$HOSTS" \
    -qF '*[!A-Za-z0-9.-]*) continue ;;'
check_fail "add never writes the hosts file itself (no shell redirection)" \
    sh -c "grep -qE '(>>?|tee).*(winhosts|WIN_HOSTS|drivers/etc/hosts)' \"\$1\"" _ "$HOSTS"

# Functional: ddev-hosts-add against a fake ddev on PATH records the calls.
mkdir -p "$WORK/bin"
cat >"$WORK/bin/ddev" <<'FAKE'
#!/bin/sh
echo "ddev:$*" >> "$DDEV_FAKE_LOG"
exit 0
FAKE
chmod +x "$WORK/bin/ddev"

ADD_OUT=$(DDEV_WIN_HOSTS="$WORK/winhosts" DDEV_FAKE_LOG="$WORK/ddev-calls.log" \
    DDEV_HOSTS_DEV_USER="$(id -un)" SUDO_USER="" \
    PATH="$WORK/bin:$PATH" \
    sh -c '. "$1" && ddev_hosts_add "$2" >/dev/null 2>&1 || true' _ "$HOSTS" "$WORK/proj2")
assert_eq "add calls ddev hostname once per missing hostname, 127.0.0.1 (*.ddev.site never)" \
    "ddev:hostname full.example.com 127.0.0.1" \
    "$(grep '^ddev:hostname' "$WORK/ddev-calls.log" | sort)"

# Hostname mode (issue #21): a non-directory argument adds exactly that
# one hostname — the per-hostname commands status/hints print.
rm -f "${WORK:?}/ddev-calls2.log"
DDEV_WIN_HOSTS="$WORK/winhosts" DDEV_FAKE_LOG="$WORK/ddev-calls2.log" \
    DDEV_HOSTS_DEV_USER="$(id -un)" SUDO_USER="" \
    PATH="$WORK/bin:$PATH" \
    sh -c '. "$1" && ddev_hosts_add my-fancy-project.local >/dev/null 2>&1 || true' _ "$HOSTS"
assert_eq "add: hostname mode adds exactly the given name (issue #21)" \
    "ddev:hostname my-fancy-project.local 127.0.0.1" \
    "$(grep '^ddev:hostname' "$WORK/ddev-calls2.log")"

# --- 4. kit CLI wiring ----------------------------------------------------------

check_live "kit CLI has ddev-hosts-add" "$KIT" -q 'ddev-hosts-add'
check_live "kit CLI has ddev-hosts-check" "$KIT" -q 'ddev-hosts-check'
check_live "kit CLI re-execs as the developer when called under sudo" "$KIT" -q 'exec sudo -u "$_kitsu"'
check_live "kit CLI refuses to run the bridge as root without a resolvable user" \
    "$KIT" \
    -q 'cannot resolve the developer user'
# #1195 row 13: the gate-before-steer claim as an NR-compare order pin
# (the #1023 shape) — the shape gate (519) must sit ahead of the id
# steer (521): a flag-shaped conf value must be scrubbed before it can
# steer the guard. Missing anchor reds loud.
_dh1_lines="$(live_src "$KIT" | grep -nF \
    -e '*[!A-Za-z0-9_.-]* | [.-]* | *[.]) _kitsu="" ;;' \
    -e '[ -n "$_kitsu" ] || _kitsu="${SUDO_USER:-}"' || true)"
_dh1_gate="$(printf '%s\n' "${_dh1_lines:-}" | grep -F '_kitsu="" ;;' | cut -d: -f1)"
_dh1_steer="$(printf '%s\n' "${_dh1_lines:-}" | grep -F 'SUDO_USER' | cut -d: -f1)"
if [ -n "${_dh1_gate:-}" ] && [ -n "${_dh1_steer:-}" ] &&
    [ "${_dh1_gate:-0}" -lt "${_dh1_steer:-0}" ]; then
    pass "kit CLI shape-gates the conf DEFAULT_USER before the id steer (order pin, #892)"
else
    fail "kit CLI DEFAULT_USER gate order (gate=${_dh1_gate:-} steer=${_dh1_steer:-}) (#892)"
fi

# #892 (site 2), behavioral: a flag-shaped conf DEFAULT_USER as a
# simulated root caller STEERED the guard — GNU `id -u -n` returns the
# caller's NAME ("root" ≠ "0"), the refusal passed, and the downstream
# consumers then failed past both designed arms: getent silently
# emptied (the code invented /home/<flag>) and sudo refused the
# unknown user (its -u consumes the flag-shaped token as a value —
# #894 c C3 aligns this narrative with the corrected bin/opk comment).
# The id
# stub mimics that flag parse; the gate empties the value, the
# SUDO_USER rescue finds nothing, and the designed refusal fires
# before sudo is ever exec'd. The conf reaches the root path through
# the documented $INSTALL_CONF seam (#892 ride-along: the block read
# the hardcoded /etc path before).
_KSTUB="$WORK/rootstub"
mkdir -p "$_KSTUB"
printf '#!/bin/sh\n[ "$1" = -u ] && [ "$#" -eq 1 ] && echo 0 && exit 0\n[ "$1" = -u ] && [ "$#" -eq 2 ] && [ "$2" = -n ] && echo root && exit 0\nexit 1\n' \
    >"$_KSTUB/id"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$KSUDO_LOG"\nexit 0\n' >"$_KSTUB/sudo"
chmod +x "$_KSTUB/id" "$_KSTUB/sudo"
printf 'DEFAULT_USER=-n\nVERSION=9.9.9\n' >"$WORK/root-flag.conf"
_krc=0
# Both streams: the real ui.sh (sourced from the repo lib) writes the
# error row to stdout — a stderr-only capture (2>&1 >/dev/null) would
# grep empty against the designed refusal.
_kout="$(SUDO_USER="" KSUDO_LOG="$_KSTUB/sudo-calls.log" PATH="$_KSTUB:$PATH" \
    OPK_INSTALL_CONF="$WORK/root-flag.conf" \
    "$KIT" ddev-hosts-check "$WORK/proj1" 2>&1)" || _krc=$?
if [ -e "$_KSTUB/sudo-calls.log" ]; then
    fail "ddev-hosts root path: a flag-shaped conf user reached sudo (want the designed refusal) (#892)"
else
    pass "ddev-hosts root path: a flag-shaped conf user never reaches sudo (#892)"
fi
if [ "$_krc" -ne 0 ] &&
    printf '%s' "$_kout" | grep -qF 'cannot resolve the developer user'; then
    pass "ddev-hosts root path: the designed refusal fires for the flag-shaped conf user (#892)"
else
    fail "ddev-hosts root path: designed refusal broken (rc=$_krc got: $_kout) (#892)"
fi

# #896 (S1), source pin: the dev leg's gate, site-tied to the FULL
# shipped line (the pr-00894 b B1 needle discipline — presence-anywhere
# over bin/opk would survive a leg-only deletion here, the #892 root
# arm carries the same pattern with a different arm body).
check_live "ddev-hosts dev leg shape-gates the conf DEFAULT_USER (#896 S1; order pin below, #1195 row 14)" \
    "$HOSTS" \
    -qF '*[!A-Za-z0-9_.-]* | [.-]* | *[.]) dha_dev="" ;;'
_dh2_lines="$(live_src "$HOSTS" | grep -nF \
    -e '*[!A-Za-z0-9_.-]* | [.-]* | *[.]) dha_dev="" ;;' \
    -e 'id "$dha_dev" >/dev/null 2>&1 &&' || true)"
_dh2_gate="$(printf '%s\n' "${_dh2_lines:-}" | grep -F 'dha_dev="" ;;' | cut -d: -f1)"
_dh2_guard="$(printf '%s\n' "${_dh2_lines:-}" | grep -F 'id "$dha_dev" >/dev/null' | cut -d: -f1)"
if [ -n "${_dh2_gate:-}" ] && [ -n "${_dh2_guard:-}" ] &&
    [ "${_dh2_gate:-0}" -lt "${_dh2_guard:-0}" ]; then
    pass "ddev-hosts dev leg shape-gates the conf DEFAULT_USER before the caller guard (order pin, #896 S1)"
else
    fail "ddev-hosts dev leg gate order (gate=${_dh2_gate:-} guard=${_dh2_guard:-}) (#896 S1)"
fi

# #1115 floor: the dev leg's conf read carries the family stderr guard
# (an unreadable conf reads empty into the shape gate below — no sed
# stderr leak). Site-tied needle (key + operand + guard).
check_live "ddev-hosts dev leg conf read carries the family stderr guard (#1115)" \
    "$HOSTS" -qF "sed -n 's/^DEFAULT_USER=//p' \"\$dha_conf\" 2>/dev/null"

# pr-01163 a A1: the yaml scalar-list reader (awk) is the same file's
# same-channel conf reader beside the guarded seds above — it carries
# the family guard too. Behavioral mode-000 drive first (channel-split:
# the sibling #843 rows capture via command substitution — this arm
# owns stderr): an unreadable conf reads EMPTY, silently, rc 0
# (fail-soft). Non-root model: root reads mode 000 silently — disclosed
# skip, same discipline as the #1115 drives.
if [ "$(id -u)" != 0 ]; then
    mkdir -p "$WORK/yaml-noperm"
    printf 'additional_hostnames:\n  - shop\n' >"$WORK/yaml-noperm/config.yaml"
    chmod 000 "$WORK/yaml-noperm/config.yaml"
    _yv_rc=0
    _yv_out="$(sh -c '. "$1" && _ddev_hosts_yaml_list "$2" additional_hostnames' _ "$HOSTS" \
        "$WORK/yaml-noperm/config.yaml" 2>"$WORK/yaml-noperm.err")" || _yv_rc=$?
    assert_eq "yaml list: an unreadable conf reads empty, fail-soft (pr-01163 a A1)" \
        "0" "$_yv_rc"
    assert_eq "yaml list: an unreadable conf leaks no awk stderr (pr-01163 a A1)" \
        "" "$(cat "$WORK/yaml-noperm.err")"
    assert_eq "yaml list: an unreadable conf yields no items (pr-01163 a A1)" \
        "" "$_yv_out"
else
    echo "  pin skipped: the pr-01163 a A1 mode-000 leg needs an unprivileged reader (root reads mode 000)"
fi
# pr-01163 a A1 floor: the awk operand carries the family stderr guard —
# site-tied needle (the "' \"$1\"" operand line is unique in the file),
# strip-riding through check_live: a reverted OR full-line-commented-out
# guard reds its floor (a trailing in-place comment stays live — the
# #244 h W6 full-line-strip-only residual).
check_live "ddev-hosts yaml-list awk read carries the family stderr guard (pr-01163 a A1)" \
    "$HOSTS" -qF "' \"\$1\" 2>/dev/null"

# #896 (S1), behavioral: the DEV leg of the same command. A COMBINED
# short-flag conf value (`-nu`) steers the caller guard — GNU id
# answers `id "-nu"` rc 0 and `id -u "-nu"` with the CALLER's NAME
# (not the numeric uid), the guard self-passes, getent misses,
# /home/-nu is invented and sudo runs `-u "-nu"` (its -u consumes the
# token as a value). The gate empties the value; with the SUDO_USER
# rescue empty too, ddev runs DIRECTLY (no sudo hop, no flag operand).
# The id/getent stubs mimic the GNU flag parse so the sabotage cycle
# reproduces the steering; the conf reaches the dev leg through the
# same $INSTALL_CONF seam the root arm uses (the S1 ride-along: the
# block read the hardcoded /etc path before).
_DHSTUB="$WORK/devstub966"
mkdir -p "$_DHSTUB"
_DHD_ID="$(command -v id)"
printf '#!/bin/sh\n[ "$1" = "-nu" ] && [ "$#" -eq 1 ] && exit 0\n[ "$1" = "-u" ] && [ "$#" -eq 2 ] && [ "$2" = "-nu" ] && exec %s -un\nexec %s "$@"\n' \
    "$_DHD_ID" "$_DHD_ID" >"$_DHSTUB/id"
printf '#!/bin/sh\nexit 2\n' >"$_DHSTUB/getent"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$DHSTUB_SUDO_LOG"\nexit 0\n' >"$_DHSTUB/sudo"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$DHSTUB_DDEV_LOG"\nexit 0\n' >"$_DHSTUB/ddev"
chmod +x "$_DHSTUB/id" "$_DHSTUB/getent" "$_DHSTUB/sudo" "$_DHSTUB/ddev"
printf 'DEFAULT_USER=-nu\nVERSION=9.9.9\n' >"$WORK/dev-flag.conf"
_dh966_rc=0
_dh966_out="$(SUDO_USER="" DHSTUB_SUDO_LOG="$_DHSTUB/sudo-calls.log" \
    DHSTUB_DDEV_LOG="$_DHSTUB/ddev-calls.log" PATH="$_DHSTUB:$PATH" \
    OPK_INSTALL_CONF="$WORK/dev-flag.conf" \
    "$KIT" ddev-hosts-add myproject.example 2>&1)" || _dh966_rc=$?
if [ -e "$_DHSTUB/sudo-calls.log" ]; then
    fail "ddev-hosts dev leg: a flag-shaped conf user reached sudo (want the direct ddev run) (#896 S1)"
else
    pass "ddev-hosts dev leg: a flag-shaped conf user never reaches sudo (#896 S1)"
fi
if [ "$_dh966_rc" -eq 0 ] &&
    [ -e "$_DHSTUB/ddev-calls.log" ] &&
    grep -qF 'hostname myproject.example 127.0.0.1' "$_DHSTUB/ddev-calls.log"; then
    pass "ddev-hosts dev leg: ddev runs directly when the conf user is flag-shaped (#896 S1)"
else
    fail "ddev-hosts dev leg: direct ddev run broken (rc=$_dh966_rc out=$_dh966_out) (#896 S1)"
fi

# --- 5. ddev() hook: hint after start/restart -----------------------------------

check_live "hook prints the missing-hostnames hint after start/restart" "$FUNC" -qF 'start | restart) _opk_hosts_hint'
check_live "hook hint shows the ready-made add command" "$FUNC" -q 'ddev-hosts-add'
check_live "hook stays silent without a project in the cwd" "$FUNC" -qF '[ -f "$PWD/.ddev/config.yaml" ]'
check_live "hook preserves ddev's exit code" "$FUNC" -q 'return "$_opk_rc"'

# --- 6. deploy wiring -------------------------------------------------------------

check_live "install.sh fetch list includes ddev-hosts.sh" \
    "$INSTALL" \
    -q 'opencode-permissions-kit-lib/sh/ddev-hosts.sh'
# lib_deploy call site: install-core.sh since #346 wave 3
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-hosts.sh 644' &&
    live_src "$INSTALL_CORE" | grep -q 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys ddev-hosts.sh (lib_deploy manifest)"
else
    fail "install.sh deploys ddev-hosts.sh (lib_deploy manifest)"
fi
check_live "update.sh KIT_FILES includes ddev-hosts.sh" "$UPDATE" -q 'opencode-permissions-kit-lib/sh/ddev-hosts.sh'
if live_src "$DEPLOYLIB" | grep -q 'opencode-permissions-kit-lib/sh/ddev-hosts.sh 644' &&
    live_src "$UPDATE_CORE" | grep -q 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys ddev-hosts.sh (lib_deploy manifest)"
else
    fail "update.sh deploys ddev-hosts.sh (lib_deploy manifest)"
fi
check_live "status.sh reports missing Windows hostnames" "$STATUS_CORE" -q 'hosts (win)'
check_live "status.sh scan prunes vendor dirs (issue #21)" "$STATUS_CORE" -qF -e '-name vendor'
check_live "status.sh scan prunes node_modules dirs (issue #21)" "$STATUS_CORE" -qF -e '-name node_modules'
check_live "status.sh prints one add command per hostname (issue #21)" "$STATUS_CORE" -qF 'ddev-hosts-add $_st_hshow'
check_live "hook hint prints one add command per hostname (issue #21)" "$FUNC" -qF 'ddev-hosts-add $_opk_h'
check_live "kit CLI usage documents the hostname mode (issue #21)" "$KIT" -qF 'ddev-hosts-add [dir|hostname]'
check_live "kit CLI check output shows per-hostname add commands" "$KIT" -qF 'ddev-hosts-add /'
if make -C "$SCRIPT_DIR/../.." -n lint 2>/dev/null | grep -q 'ddev-hosts.sh' &&
    live_src "$MAKEFILE" | grep -qF 'shellcheck shell='; then
    pass "make lint covers ddev-hosts.sh (disk-derived list, 0.0.42d C4)"
else
    fail "make lint covers ddev-hosts.sh (disk-derived list, 0.0.42d C4)"
fi
# ddev-hosts.sh is a sourced lib (opk, ddev-terminal, status.sh) — per
# the repo invariant (755 <=> executed by path) it must be tracked 100644;
# the deploy manifest re-asserts its LIBDIR mode on install/update.
check "ddev-hosts.sh is a sourced lib (git 100644, not executed by path)" \
    sh -c '[ "$(git -C "$2" ls-files -s -- files/opencode-permissions-kit-lib/sh/ddev-hosts.sh | cut -d" " -f1)" = "100644" ]' _ x "$SCRIPT_DIR/../.."

# --- behavioral: hostname-mode arg validation (0.0.39g Q6) -------------------------
# A leading dash must be rejected BEFORE it reaches `ddev hostname` as a
# flag; a clean hostname still goes through. ddev is PATH-stubbed with a
# recorder.
HOSTS_WORK=$(work_new)
HOSTS_STUB="$HOSTS_WORK/bin"
mkdir -p "$HOSTS_STUB"
printf '#!/bin/sh\necho "ddev $*" >> "$DDEV_CALLS"\n' >"$HOSTS_STUB/ddev"
chmod +x "$HOSTS_STUB/ddev"
DDEV_CALLS="$HOSTS_WORK/calls"
export DDEV_CALLS
OUT_DASH="$(PATH="$HOSTS_STUB:$PATH" DDEV_HOSTS_DEV_USER="$(id -un)" SUDO_USER="" sh -c '. "$1" >/dev/null 2>&1; ddev_hosts_add --evil-flag' _ "$HOSTS" 2>&1 || true)"
if [ "$(PATH="$HOSTS_STUB:$PATH" DDEV_HOSTS_DEV_USER="$(id -un)" SUDO_USER="" sh -c '. "$1" >/dev/null 2>&1; ddev_hosts_add --evil-flag >/dev/null 2>&1; echo $?' _ "$HOSTS")" = "0" ]; then
    fail "hostname mode: leading dash rejected (rc != 0)"
else
    pass "hostname mode: leading dash rejected (rc != 0)"
fi
if echo "$OUT_DASH" | grep -qF "not a hostname"; then
    pass "hostname mode: leading dash gets a clear message"
else
    fail "hostname mode: leading dash gets a clear message"
fi
if [ -e "$DDEV_CALLS" ]; then
    fail "hostname mode: dash arg never reaches ddev"
else
    pass "hostname mode: dash arg never reaches ddev"
fi
PATH="$HOSTS_STUB:$PATH" DDEV_HOSTS_DEV_USER="$(id -un)" SUDO_USER="" sh -c '. "$1" >/dev/null 2>&1; ddev_hosts_add myhost.test >/dev/null 2>&1' _ "$HOSTS" || true
check "hostname mode: clean hostname reaches ddev hostname" \
    grep -qxF "ddev hostname myhost.test 127.0.0.1" "$DDEV_CALLS"
rm -rf "$HOSTS_WORK"

# --- #1076 pr 3: the DDEV_WIN_HOSTS seam rows (construct + row pins) --------
# Vacuous-today seam twin (kit default ships, operator-only reachable):
# construct pin on the assignment, row pins per converted row; the two
# identical "Windows hosts file" info rows share a count pin (2).
check_live "hosts seam twin assigned (construct pin, #1076 pr 3)" \
    "$HOSTS" -Fq 'dha_hosts_show="$(printf'
_dh6_n="$(live_src "$HOSTS" | grep -cF 'Windows hosts file: $dha_hosts_show' || true)"
if [ "$_dh6_n" = 2 ]; then
    pass "both hosts-file info rows render the twin (count pin 2, #1076 pr 3)"
else
    fail "hosts-file info rows: $_dh6_n of 2 carry the twin spelling (#1076 pr 3)"
fi
check_live "already-present row renders the twin (row pin, #1076 pr 3)" \
    "$HOSTS" -Fq 'all hostnames already in $dha_hosts_show'

# --- Summary -----------------------------------------------------------------------
suite_done "ddev-hosts tests"
