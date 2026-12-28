#!/bin/sh
# Unit tests for the wrapper-bypass guard (self-install / absolute-path
# protection). Two layers are checked:
#   (1) Functional: files/opencode-permissions-kit-lib/sh/shell-warn.sh warns
#       when a self-installed opencode binary shadows the wrapper, and stays
#       quiet when the wrapper is in charge.
#   (2) Static wiring: install.sh, update.sh, the wrapper, umask.sh and the
#       git index modes reference the guard consistently so a streamed
#       `curl | bash` install fetches, deploys, hooks, and updates it.
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$SCRIPT_DIR/../.."
WARN="$REPO/files/opencode-permissions-kit-lib/sh/shell-warn.sh"
WRAPPER="$REPO/files/opencode-permissions-kit-lib/bin/opencode-as-opencode"
# Wrapper core lib since #449 (the #346 wave shape): pins on moved
# wrapper code target the lib.
WRAPPER_CORE="$REPO/files/opencode-permissions-kit-lib/sh/as-opencode-core.sh"
INSTALL="$REPO/files/install.sh"
INSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$REPO/files/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh"
SECUREBIN="$REPO/files/opencode-permissions-kit-lib/sh/secure-binary.sh"
DEPLOYLIB="$REPO/files/opencode-permissions-kit-lib/sh/deploy-lib.sh"
UMASK="$REPO/files/etc/umask.sh"
TEST_YML="$REPO/.github/workflows/test-unit.yml"

# Shared harness (issue #444 adoption, full local check()/counter stack):
# pass/fail rows, the counters and the summary gate live in
# lib/harness.sh now; the scratch receivers register with the work
# registry (issue #395) and the local trap is gone (a local trap would
# disarm the central registry trap).
. "$SCRIPT_DIR/lib/harness.sh"

TMP="$(work_new)"

# Scratch stand-ins for the shipped compare constants (#972 a C1/C2): the
# functional arms source a REWRITTEN copy of shell-warn.sh with KIT_WRAPPER/
# KIT_BIN pointed at scratch files. Real-tree literals would leave the chain
# fixtures dangling on every kit-less host (the CI unit lane included) and
# the chain-quiet arms would green vacuously — command -v skips a dangling
# symlink, the compare under test never executes. Hermeticity asserted
# (#497 d N2 discipline).
BG_KITWRAPPER="$TMP/bg-kit-wrapper" # stands in for the deployed real path
BG_KITBIN="$TMP/bg-kit-bin"         # stands in for /usr/local/bin/opencode
printf '#!/bin/sh\nexit 0\n' >"$BG_KITWRAPPER"
chmod 755 "$BG_KITWRAPPER"          # executable: command -v must FIND the chain fixtures
ln -s "$BG_KITWRAPPER" "$BG_KITBIN" # the deployed shape: a symlink to the wrapper
# Scratch utils dir (tests/AGENTS.md "Test sandbox", the controlled-PATH
# rule, class completion of #972 a C3): the functional arms' PATH tail —
# never the ambient /usr/bin:/bin, a host /usr/bin/opencode would
# false-red the quiet arms (#972 a F5).
BG_UTILS="$TMP/bg-utils"
mkdir -p "$BG_UTILS"
# run_warn launches `sh` WITH the prefix assignments — the command search
# honors them, so the interpreter itself must live in the tail; the warn
# arms additionally reach the sourced file's final `cat >&2` heredoc.
ln -s "$(command -v sh)" "$BG_UTILS/sh"
ln -s "$(command -v cat)" "$BG_UTILS/cat"
if command -v readlink >/dev/null 2>&1; then
    ln -s "$(command -v readlink)" "$BG_UTILS/readlink"
else
    fail "bg utils: readlink not found on the suite PATH — functional arms cannot run (#972 a F2)"
    printf '#!/bin/sh\nexit 97\n' >"$BG_UTILS/readlink"
    chmod 755 "$BG_UTILS/readlink"
fi
BG_PATH_TAIL="$BG_UTILS"
WARN_RUN="$TMP/bg-shell-warn.sh"
sed -e "s|^KIT_WRAPPER=.*|KIT_WRAPPER=\"$BG_KITWRAPPER\"|" \
    -e "s|^KIT_BIN=.*|KIT_BIN=\"$BG_KITBIN\"|" "$WARN" >"$WARN_RUN"
if [ -s "$WARN_RUN" ] &&
    [ "$(grep -cE '/usr/local/(bin/opencode|lib/opencode-permissions-kit/bin/opencode-as-opencode)' "$WARN_RUN" || true)" -eq 0 ]; then
    pass "shell-warn rewrite hermetic (no kit literal survives) (#972 a C1)"
else
    # Both modes named (#972 c H2): an empty rewrite (sed drift) and a
    # surviving kit literal red the same row — the diagnosis entry point
    # must not send the debugger to grep for a leak that cannot exist in
    # an empty file.
    fail "shell-warn rewrite empty or leaked a kit literal (#972 a C1)"
fi

# Source the rewritten copy with a controlled HOME/PATH; prints nothing on
# stderr when quiet, the warning text when triggered.
run_warn() {
    local home="$1" path="$2"
    HOME="$home" PATH="$path" sh -c '. "$0"' "$WARN_RUN" 2>&1
}

echo ""
echo "Wrapper-Bypass Guard Tests"
echo "============================"
echo ""

echo "-- shell-warn.sh functional --"
mkdir -p "$TMP/bin"
printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/opencode"
chmod +x "$TMP/bin/opencode"

out=$(run_warn "$TMP/clean-home" "$BG_PATH_TAIL")
check "clean home, no opencode on PATH: quiet" [ -z "$out" ]

mkdir -p "$TMP/home-shadow/.opencode/bin"
echo "not-the-wrapper" >"$TMP/home-shadow/.opencode/bin/opencode"
out=$(run_warn "$TMP/home-shadow" "$BG_PATH_TAIL")
check "shadow real binary: warns" sh -c 'echo "$1" | grep -q "wrapper bypass"' _ "$out"
check "shadow real binary: suggests fix" sh -c 'echo "$1" | grep -q "rm -rf"' _ "$out"
check "shadow real binary: suggests opk shorthand, not the library path (issue #62)" \
    sh -c 'echo "$1" | grep -q "sudo opk update" && ! echo "$1" | grep -q "management/update.sh"' _ "$out"

mkdir -p "$TMP/home-link/.opencode/bin"
ln -s "$BG_KITWRAPPER" "$TMP/home-link/.opencode/bin/opencode"
out=$(run_warn "$TMP/home-link" "$BG_PATH_TAIL")
check "shadow symlink to kit wrapper: quiet" [ -z "$out" ]

out=$(run_warn "$TMP/clean-home" "$TMP/bin:$BG_PATH_TAIL")
check "PATH resolves to non-wrapper opencode: warns" sh -c 'echo "$1" | grep -q "resolves to"' _ "$out"

# Chain resolution (#935 W9 sibling sweep — the bin/opk oc_bypass_bin
# rule): a PATH hit that is a symlink chained ONTO the deployed kit
# symlink is not a shadow — the compare runs on the readlink -f real path
# beside the literal one. A chain onto a foreign binary still warns.
# The chain fixtures link onto the scratch stand-ins (#972 a C1): a
# real-tree target would dangle kit-less and green the quiet arms
# vacuously (command -v skips a dangling link).
mkdir -p "$TMP/path-chain" "$TMP/path-foreign-link"
ln -s "$BG_KITBIN" "$TMP/path-chain/opencode"
out=$(run_warn "$TMP/clean-home" "$TMP/path-chain:$BG_PATH_TAIL")
check "PATH symlink chained onto the deployed kit symlink: quiet (#935 W9)" [ -z "$out" ]
ln -s "$TMP/bin/opencode" "$TMP/path-foreign-link/opencode"
out=$(run_warn "$TMP/clean-home" "$TMP/path-foreign-link:$BG_PATH_TAIL")
check "PATH symlink chained onto a foreign binary: warns (#935 W9)" \
    sh -c 'echo "$1" | grep -q "resolves to"' _ "$out"

# Kit-tree membership (issue #968 W10, #1012 b AB5): classification is
# NAME-ONLY — the suffix pattern accepts every tree whose tail is
# opencode-permissions-kit/bin/opencode-as-opencode, deployed copies and
# checkout copies alike (the checkout-first doctrine's intended
# population); it cannot verify content, so a name-shaped plant
# classifies kit too — accepted deliberately, this warning is the
# developer-side signal, not a gate. Neither the shadow listing nor the
# PATH leg warns on a suffix match; a foreign binary at a non-kit path
# keeps warning.
BG_CHECKOUT="$TMP/bg-checkout/opencode-permissions-kit/bin"
mkdir -p "$BG_CHECKOUT"
printf '#!/bin/sh\nexit 0\n' >"$BG_CHECKOUT/opencode-as-opencode"
chmod 755 "$BG_CHECKOUT/opencode-as-opencode"
mkdir -p "$TMP/home-checkout-link/.opencode/bin"
ln -s "$BG_CHECKOUT/opencode-as-opencode" "$TMP/home-checkout-link/.opencode/bin/opencode"
out=$(run_warn "$TMP/home-checkout-link" "$BG_PATH_TAIL")
check "shadow symlink to a checkout-tree wrapper: quiet (#968 W10)" [ -z "$out" ]
mkdir -p "$TMP/path-checkout-chain"
ln -s "$BG_CHECKOUT/opencode-as-opencode" "$TMP/path-checkout-chain/opencode"
out=$(run_warn "$TMP/clean-home" "$TMP/path-checkout-chain:$BG_PATH_TAIL")
check "PATH symlink chained onto a checkout-tree wrapper: quiet (#968 W10)" [ -z "$out" ]

# B3 regression arm (#972 a B3): a NON-absolute command -v result — a
# shell function named opencode (this file sources into interactive
# shells, where command -v prints the bare name) — stays quiet; the
# widened post-#935 compare warned on it with rm -rf advice.
out=$(HOME="$TMP/clean-home" PATH="$BG_PATH_TAIL" sh -c 'opencode() { :; }; . "$0"' "$WARN_RUN" 2>&1)
check "bare-name command -v hit (shell function): quiet (#972 a B3)" [ -z "$out" ]

if live_src "$WARN" | grep -Eq 'return 0' &&
    ! grep -Eq '^[[:space:]]*exit' "$WARN"; then
    pass "script is sourceable (uses return, not exit)"
else
    fail "script is sourceable (uses return, not exit)"
fi

echo ""
echo "-- umask.sh / wrapper wiring --"
check_live "umask.sh sources shell-warn.sh" "$UMASK" -Fq 'shell-warn.sh'
check_live "wrapper self-checks for shadow binary" "$WRAPPER_CORE" -Fq 'self-installed opencode detected'
check_live "wrapper self-checks PATH resolution" "$WRAPPER_CORE" -Fq "'opencode' on this PATH resolves to"
# Kit-tree membership wiring (issue #968 W10): every kit-wrapper
# membership compare classifies by the kit-tree suffix pattern, so a
# checkout copy counts like the deployed instance (oc_bypass_bin,
# shell-warn, the wrapper's guard twins, the status census).
OPK_BIN="$REPO/files/opencode-permissions-kit-lib/bin/opk"
check_live "oc_bypass_bin classifies by the kit-tree suffix (#968 W10)" \
    "$OPK_BIN" -Fq '*/opencode-permissions-kit/bin/opencode-as-opencode'
check_live "shell-warn membership uses the kit-tree suffix (#968 W10)" \
    "$WARN" -Fq '*/opencode-permissions-kit/bin/opencode-as-opencode'
check_live "wrapper shadow warning accepts the kit-tree suffix (#968 W10)" \
    "$WRAPPER_CORE" -Fq '*/opencode-permissions-kit/bin/opencode-as-opencode'
check_live "status census accepts the kit-tree suffix (#968 W10)" \
    "$REPO/files/opencode-permissions-kit-lib/sh/status-core.sh" -Fq '*/opencode-permissions-kit/bin/opencode-as-opencode'

# --- oc_bypass_bin requires a regular file (#1175 W7) -------------------------
# Behavioral pin over the REAL dispatcher helper (extract_func). The drive
# runs under the suite's BG_UTILS controlled PATH (tests/AGENTS.md
# "Test sandbox" — extracted shipped code never inherits the host
# PATH; the block's readlink resolves through the scratch bin like the
# functional arms' probes; #1251 a C1). A planted DIRECTORY named opencode
# used to classify as a bypass binary ([ -e ]) — rm -f failed rc 1 ("Is a
# directory") while the removal reported success over the surviving plant.
# A directory (or any non-regular path) is not a bypass binary: it cannot
# shadow the wrapper. The kit-tail symlink arm drives the #968 W10 suffix
# pattern against a scratch checkout tail (the #972 a C1 stand-in shape).
# Budget note: LOW severity, the five-arm fixture exceeds the ~30-line LOW
# pin cap — the issue's fix shape prescribes the classification pin with
# the directory-plant discriminator, the override arm applies
# (conventions.md, "Pin-cost budget"), disclosed here per rule.
_OBW="$(work_new)"
mkdir -p "$_OBW/dir-plant" "$_OBW/checkout/opencode-permissions-kit/bin"
printf '#!/bin/sh\nexit 0\n' >"$_OBW/checkout/opencode-permissions-kit/bin/opencode-as-opencode"
printf 'bypass\n' >"$_OBW/regular-plant"
printf 'foreign\n' >"$_OBW/foreign"
ln -s "$_OBW/checkout/opencode-permissions-kit/bin/opencode-as-opencode" "$_OBW/link-kit-tail"
ln -s "$_OBW/foreign" "$_OBW/link-foreign"
_obw_fn="$(extract_func "$OPK_BIN" oc_bypass_bin)"
_obw_run() { # <path> -> rc = the real oc_bypass_bin verdict
    PATH="$BG_UTILS" sh -c 'eval "$1"; oc_bypass_bin "$2" >/dev/null 2>&1' \
        sh "$_obw_fn" "$1"
}
if [ -n "$_obw_fn" ]; then
    check "oc_bypass_bin extractable (#1175 W7)" true
    if _obw_run "$_OBW/regular-plant"; then
        check "regular file classifies as bypass (#1175 W7 control)" true
    else
        check "regular file classifies as bypass (#1175 W7 control)" false
    fi
    if _obw_run "$_OBW/dir-plant"; then
        check "planted directory does NOT classify (#1175 W7)" false
    else
        check "planted directory does NOT classify (#1175 W7)" true
    fi
    if _obw_run "$_OBW/link-kit-tail"; then
        check "kit-tail symlink stays exempt (#1175 W7 control, #968 W10)" false
    else
        check "kit-tail symlink stays exempt (#1175 W7 control, #968 W10)" true
    fi
    if _obw_run "$_OBW/link-foreign"; then
        check "foreign symlink still classifies (#1175 W7 control)" true
    else
        check "foreign symlink still classifies (#1175 W7 control)" false
    fi
    if _obw_run "$_OBW/absent-path"; then
        check "absent path does not classify (#1175 W7 control)" false
    else
        check "absent path does not classify (#1175 W7 control)" true
    fi
else
    check "oc_bypass_bin extractable (#1175 W7)" false
fi

echo ""
echo "-- install.sh wiring --"
check_live "install.sh fetches shell-warn.sh" "$INSTALL" -Fq 'opencode-permissions-kit-lib/sh/shell-warn.sh'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/sh/shell-warn.sh 644' &&
    live_src "$INSTALL_CORE" | grep -qF 'lib_deploy "$SCRIPT_DIR" "$LIBDIR"'; then
    pass "install.sh deploys shell-warn.sh to LIBDIR (lib_deploy manifest)"
else
    fail "install.sh deploys shell-warn.sh to LIBDIR (lib_deploy manifest)"
fi
# #376 B3 class sweep — install.sh's twin of update.sh's VERSION gate
# (behavioral, extraction-driven): the streamed/fetched VERSION is
# remote-mirror content stamped into the root-sourced install.conf; a
# malformed file aborts BEFORE the banner or any step runs.
_BGW="$(work_new)"
sed -n '/^if \[ -f "\$SCRIPT_DIR\/\.\.\/VERSION" \]; then/,/^fi$/p' "$INSTALL" >"$_BGW/vergate.sh"
mkdir -p "$_BGW/proj" # [ -f ] resolves THROUGH proj/.. — without it the gate never fires
printf '0.0.59-suffix\n' >"$_BGW/VERSION"
if _bgw_out=$(SCRIPT_DIR="$_BGW/proj" sh "$_BGW/vergate.sh" 2>&1); then
    _bgw_rc=0
else
    _bgw_rc=$?
fi
if [ "$_bgw_rc" -ne 0 ] &&
    printf '%s\n' "$_bgw_out" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got '0.0.59-suffix')"; then
    pass "install.sh gates its fetched VERSION to x.y.z (#376 B3 sweep)"
else
    fail "install.sh VERSION gate missing (rc=$_bgw_rc out=$_bgw_out) (#376 B3 sweep)"
fi

# --- #1075 pr 2: the fetched-VERSION refusal renders the network-content twin -
# C0+DEL value idiom (the operator reads back what came down the wire),
# printf-side renderer (#1083 a A1). Legs on the extracted REAL gate: a raw
# ESC byte in the fetched VERSION renders deleted; a text-spelled escape
# renders verbatim without becoming a real ESC byte.
printf '1.0.0\033junk\n' >"$_BGW/VERSION"
if _bgw_esc=$(SCRIPT_DIR="$_BGW/proj" sh "$_BGW/vergate.sh" 2>&1); then
    _bgw_esc_rc=0
else
    _bgw_esc_rc=$?
fi
if [ "$_bgw_esc_rc" -ne 0 ] &&
    printf '%s\n' "$_bgw_esc" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got '1.0.0junk')" &&
    ! printf '%s' "$_bgw_esc" | grep -q "$(printf '\033')"; then
    pass "install.sh fetched-VERSION refusal: ESC bytes render the scrubbed twin (#1075 pr 2)"
else
    fail "install.sh fetched-VERSION ESC scrub broken (rc=$_bgw_esc_rc out=$(printf '%s' "$_bgw_esc" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
printf '1.0.0\\033junk\n' >"$_BGW/VERSION"
if _bgw_ts=$(SCRIPT_DIR="$_BGW/proj" sh "$_BGW/vergate.sh" 2>&1); then
    _bgw_ts_rc=0
else
    _bgw_ts_rc=$?
fi
if [ "$_bgw_ts_rc" -ne 0 ] &&
    printf '%s\n' "$_bgw_ts" | grep -qF "error: fetched VERSION file is malformed (expected x.y.z, got '1.0.0\\033junk')" &&
    ! printf '%s' "$_bgw_ts" | grep -q "$(printf '\033')"; then
    pass "install.sh fetched-VERSION refusal: text-spelled escape renders verbatim, never a real ESC (#1075 pr 2, #1083 a A1 renderer)"
else
    fail "install.sh fetched-VERSION text-spelled leg broken (rc=$_bgw_ts_rc out=$(printf '%s' "$_bgw_ts" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "install.sh fetched-VERSION refusal arms the display twin (construct pin, #1075 pr 2)" \
    "$INSTALL" -Fq '_ver_show="$(printf'
# #211 b W4: the sourced-lib mode invariant needs a pin per lib —
# shell-warn.sh was the only one here (log.sh via test-deploy-lib);
# advisories.sh and ui.sh had no mode pin anywhere. Modes flipped 755 ->
# 644 by #377 F2 (review #370 a F2): nothing executes them by path (the
# git index has been 644 all along); the manifest's own "sourced libs
# 644" rule now applies to them too.
check_live "install.sh deploys advisories.sh to LIBDIR (lib_deploy manifest, 644)" \
    "$DEPLOYLIB" -qF 'opencode-permissions-kit-lib/sh/advisories.sh 644'
check_live "install.sh deploys ui.sh to LIBDIR (lib_deploy manifest, 644)" \
    "$DEPLOYLIB" -qF 'opencode-permissions-kit-lib/sh/ui.sh 644'
# The rc-hook emissions live in do_deploy_phase — install-core.sh since
# #346 wave 3 (the fetch-list pins above stay on the entry).
check_live "install.sh hooks shell-warn.sh into rc files" "$INSTALL_CORE" \
    -Fq 'opencode-permissions-kit/sh/shell-warn.sh'
# #331 b b-1: install.sh's hook emissions have no functional unit
# renderer (root/sudo deploy phase; e2e covers them with substring
# greps only). Pin the exact wrap construct on the JOINED source --
# empty-replacement continuation join, the conventions-sanctioned
# view for literals spanning a wrap: the seam quotes stay visible in
# it, and a seam mutation (inserted space, lost quote) survives the
# join as a byte change that fails the -qF match. Source-joined equals
# the emitted bytes here: the fragments carry no expansions (the
# functional counterpart pins the rendered lines in test-update-flags).
# The join runs as a PIPE into grep -- the joined view of a ~150 KB
# script must not travel through argv (the 128 KiB single-argument
# limit makes the whole check E2BIG, a fail-loud trap).
if live_src "$INSTALL_CORE" | sed -e ':a' -e '/\\$/N; s/\\\n//; ta' |
    grep -qF '"[ -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh ] && . ""/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh  # opencode permissions kit"" (wrapper bypass warning)"'; then
    pass "install.sh shell-warn wrap byte-exact on joined source (splice-seam pin)"
else
    fail "install.sh shell-warn wrap byte-exact on joined source (splice-seam pin)"
fi
if live_src "$INSTALL_CORE" | sed -e ':a' -e '/\\$/N; s/\\\n//; ta' |
    grep -qF '"[ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh ] && . ""/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh  # opencode permissions kit"" (ddev always runs as opencode)"'; then
    pass "install.sh ddev wrap byte-exact on joined source (splice-seam pin)"
else
    fail "install.sh ddev wrap byte-exact on joined source (splice-seam pin)"
fi
if live_src "$INSTALL_CORE" | grep -Fq 'secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"' &&
    live_src "$SECUREBIN" | grep -Fq 'chmod 750 "$_sb_bin"'; then
    pass "install.sh restricts binary to root:group 750 (shared helper)"
else
    fail "install.sh restricts binary to root:group 750 (shared helper)"
fi
# absence pin covers BOTH hosts since #346 wave 3 (the phases live in
# the lib; the entry keeps the definitions and fallbacks)
check "install.sh never uses world-executable binary mode" \
    sh -c '! grep -Fq "chmod 755 \"\$SYSTEM_BIN\"" "$1" && ! grep -Fq "chmod 755 \"\$SYSTEM_BIN\"" "$3"' _ "$INSTALL" "$SECUREBIN" "$INSTALL_CORE"
# Issue #163: install.sh's four binary deploys (found-binary menu x2,
# official-installer x2) must go through the shared atomic helper — a
# plain in-place cp killed mid-write leaves a truncated binary with
# intact mode bits (dead at the first agent session). Behavioral pins
# for the helper itself live in test-secure-binary.sh.
# 0.0.49a W6: the count pattern carries the opening quote of the first
# argument, so it counts CALL SITES only (the `command -v` wiring line
# and the fallback definition don't match) — and -eq, not -ge: adding a
# fifth site must be a conscious pin update, not a silent pass.
if live_src "$INSTALL" | grep -A1 -F 'copy_binary_atomic() {' |
    grep -Fq 'echo "error: copy_binary_atomic unavailable'; then
    pass "install.sh defines the atomic-copy fallback for a missing lib (#163)"
else
    fail "install.sh defines the atomic-copy fallback for a missing lib (#163)"
fi
# Comment-strip rider (#261, the #244 g W1 class): commented-out call
# sites must not count. Full-line comments only (#244 h W6 residual):
# a trailing comment after a live line still counts. The four call
# sites live in do_deploy_phase — install-core.sh since #346 wave 3.
_cbina_n="$(live_src "$INSTALL_CORE" | grep -cF 'copy_binary_atomic "' || true)"
check "install.sh deploys the binary through the atomic helper at exactly four call sites (#163, 0.0.49a W6; call sites: $_cbina_n of 4)" \
    [ "$_cbina_n" -eq 4 ]
check "install.sh no longer sudo-cps directly onto SYSTEM_BIN (#163)" \
    sh -c '! grep -Fq "sudo cp \"\$loc\" \"\$SYSTEM_BIN\"" "$1" \
        && ! grep -Fq "sudo cp \"/root/.opencode/bin/opencode\" \"\$SYSTEM_BIN\"" "$1" \
        && ! grep -Fq "sudo cp \"\$DEV_HOME/.opencode/bin/opencode\" \"\$SYSTEM_BIN\"" "$1" \
        && ! grep -Fq "sudo cp \"\$loc\" \"\$SYSTEM_BIN\"" "$2" \
        && ! grep -Fq "sudo cp \"/root/.opencode/bin/opencode\" \"\$SYSTEM_BIN\"" "$2" \
        && ! grep -Fq "sudo cp \"\$DEV_HOME/.opencode/bin/opencode\" \"\$SYSTEM_BIN\"" "$2"' _ "$INSTALL" "$INSTALL_CORE"
# 0.0.49b C1: the umask profile deploys through the mode-atomic file
# helper too — a cp killed mid-write over /etc/profile.d/ leaves a
# truncated profile with intact mode bits, sourced at every login
# (the #163 class on a protection layer). Behavioral pins for the
# helper live in test-secure-binary.sh §6.
# 0.0.49c F2: the wiring pins carry the MODE — 644 is load-bearing
# (an unreadable profile is silently skipped by non-root shells), and
# a 644→600 mutation matched no pin before (greps covered the call
# prefix only; e2e checks existence + content, not mode). The old
# in-place shape matches neither grep (its chmod orders 644 BEFORE
# the path), so the combined pin discriminates both axes.
if live_src "$INSTALL" | grep -A1 -F 'copy_file_atomic() {' |
    grep -Fq 'echo "error: copy_file_atomic unavailable'; then
    pass "install.sh defines the atomic-file fallback for a missing lib (0.0.49b C1)"
else
    fail "install.sh defines the atomic-file fallback for a missing lib (0.0.49b C1)"
fi
if live_src "$INSTALL_CORE" | grep -Fq 'copy_file_atomic "$SCRIPT_DIR/etc/umask.sh"' &&
    live_src "$INSTALL_CORE" | grep -Fq 'opencode-permissions-kit-umask.sh 644'; then
    pass "install.sh deploys the umask profile through the atomic file helper at mode 644 (0.0.49b C1, 0.0.49c F2)"
else
    fail "install.sh deploys the umask profile through the atomic file helper at mode 644 (0.0.49b C1, 0.0.49c F2)"
fi
# 0.0.49c F3: W6's count-pin shape for the new helper — the pattern
# carries the opening quote, so it counts CALL SITES only (the
# command -v wiring line and the fallback definition don't match);
# -eq, not -ge: a second copy_file_atomic deploy must be a conscious
# pin update, not a silent pass.
_cfa_i_n="$(live_src "$INSTALL_CORE" | grep -cF 'copy_file_atomic "' || true)"
check "install.sh routes exactly one deploy through copy_file_atomic (0.0.49c F3; deploy sites: $_cfa_i_n of 1)" \
    [ "$_cfa_i_n" -eq 1 ]
check "install.sh no longer sudo-cps the umask profile in place (0.0.49b C1)" \
    sh -c '! grep -Fq "sudo cp \"\$SCRIPT_DIR/etc/umask.sh\" /etc/profile.d" "$1" \
        && ! grep -Fq "sudo cp \"\$SCRIPT_DIR/etc/umask.sh\" /etc/profile.d" "$2"' _ "$INSTALL" "$INSTALL_CORE"

echo ""
echo "-- update.sh wiring --"
check_live "update.sh fetches shell-warn.sh" "$UPDATE" -Fq 'opencode-permissions-kit-lib/sh/shell-warn.sh'
if live_src "$DEPLOYLIB" | grep -qF 'opencode-permissions-kit-lib/sh/shell-warn.sh 644' &&
    live_src "$UPDATE_CORE" | grep -qF 'lib_deploy "$FILES_ROOT" "$LIBDIR"'; then
    pass "update.sh deploys shell-warn.sh to LIBDIR (lib_deploy manifest)"
else
    fail "update.sh deploys shell-warn.sh to LIBDIR (lib_deploy manifest)"
fi
# #211 b W4: update twins of the advisories/ui mode pins above
# (755 -> 644 by #377 F2, review #370 a F2 — sourced libs, never
# executed by path).
check_live "update.sh deploys advisories.sh to LIBDIR (lib_deploy manifest, 644)" \
    "$DEPLOYLIB" -qF 'opencode-permissions-kit-lib/sh/advisories.sh 644'
check_live "update.sh deploys ui.sh to LIBDIR (lib_deploy manifest, 644)" \
    "$DEPLOYLIB" -qF 'opencode-permissions-kit-lib/sh/ui.sh 644'
check_live "update.sh hooks shell-warn.sh into rc files" "$UPDATE_CORE" -Fq 'opencode-permissions-kit/sh/shell-warn.sh'
# 0.0.49b C1 (update twin of the install pins above): the umask
# re-deploy routes through the atomic file helper, never an in-place
# sudo cp over the sourced profile. 0.0.49c F2/F3: mode-carrying
# deploy pin + call-site count, twin-for-twin with the install pins.
# The call site and literals moved to sh/update-core.sh with the
# re-deploy sections (#346 wave 2); the missing-lib fallback stub and
# the sh/secure-binary.sh sourcing reference stay in update.sh.
if live_src "$UPDATE" | grep -A1 -F 'copy_file_atomic() {' |
    grep -Fq 'echo "error: copy_file_atomic unavailable'; then
    pass "update.sh defines the atomic-file fallback for a missing lib (0.0.49b C1)"
else
    fail "update.sh defines the atomic-file fallback for a missing lib (0.0.49b C1)"
fi
if live_src "$UPDATE_CORE" | grep -Fq 'copy_file_atomic "$FILES_ROOT/etc/umask.sh"' &&
    live_src "$UPDATE_CORE" | grep -Fq 'opencode-permissions-kit-umask.sh 644'; then
    pass "update.sh re-deploys the umask profile through the atomic file helper at mode 644 (0.0.49b C1, 0.0.49c F2)"
else
    fail "update.sh re-deploys the umask profile through the atomic file helper at mode 644 (0.0.49b C1, 0.0.49c F2)"
fi
_cfa_u_n="$(live_src "$UPDATE_CORE" | grep -cF 'copy_file_atomic "' || true)"
check "update.sh routes exactly one deploy through copy_file_atomic (0.0.49c F3; deploy sites: $_cfa_u_n of 1)" \
    [ "$_cfa_u_n" -eq 1 ]
check "update.sh no longer sudo-cps the umask profile in place (0.0.49b C1)" \
    sh -c '! grep -Fq "sudo cp \"\$FILES_ROOT/etc/umask.sh\" /etc/profile.d" "$1" \
        && ! grep -Fq "sudo cp \"\$FILES_ROOT/etc/umask.sh\" /etc/profile.d" "$2"' _ "$UPDATE" "$UPDATE_CORE"
if live_src "$UPDATE_CORE" | grep -Fq 'secure_binary "$SYSTEM_BIN" "$BINARY_GROUP"' &&
    live_src "$SECUREBIN" | grep -Fq 'chmod 750 "$_sb_bin"' &&
    live_src "$UPDATE" | grep -Fq 'sh/secure-binary.sh'; then
    pass "update.sh re-asserts binary 750 (shared helper)"
else
    fail "update.sh re-asserts binary 750 (shared helper)"
fi
check "update.sh never uses world-executable binary mode" \
    sh -c '! grep -Fq "chmod 755 \"\$SYSTEM_BIN\"" "$1" \
        && ! grep -Fq "chmod 755 \"\$SYSTEM_BIN\"" "$2"' _ "$UPDATE" "$UPDATE_CORE"

echo ""
echo "-- CI wiring (issue #123: exec bits live in the git index) --"
# shell-warn.sh is a SOURCED lib (rc files, wrapper) — per the repo
# invariant (755 <=> executed by path) it must be tracked 100644; the
# deploy manifest re-asserts its LIBDIR mode on every install/update.
check "shell-warn.sh is a sourced lib (git 100644, not executed by path)" \
    [ "$(git -C "$REPO" ls-files -s -- files/opencode-permissions-kit-lib/sh/shell-warn.sh | awk '{print $1}')" = "100644" ]
check_live "test-unit.yml runs test-bypass-guard.sh" "$TEST_YML" -Fq './tests/unit/test-bypass-guard.sh'

suite_done "wrapper-bypass guard tests"
