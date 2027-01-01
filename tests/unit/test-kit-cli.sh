#!/bin/sh
# Test the CLI dispatcher (files/opencode-permissions-kit-lib/bin/opk).
# Builds a fake library dir with stub scripts, symlinks the dispatcher,
# and checks dispatch, help, error handling, and flag pass-through.
# Run: sh tests/unit/test-kit-cli.sh
set -e
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
KIT="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opk"
CONFIG_ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh"
HOCORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/handover-core.sh"
CLI_MD="$SCRIPT_DIR/../../docs/reference/cli.md"
OCCORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/openchamber-core.sh"
# The real ui lib: the openchamber #892 pin calls openchamber_core
# directly (a dispatcher round-trip would die on the sudo loop guard
# before the conf is ever read) and needs its ui_error.
UISRC="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/ui.sh"
# F23 class (the #846 sweep): the management entry scripts render the
# sourced install.conf stamp (banner + report rows) — their sanitize
# lines are pinned beside the dispatcher's.
STATUS_SH="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/status.sh"
CONFIG_SH="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh"

# Shared harness (issue #394 adoption, #415 ride-along): pass/fail,
# assert_eq, extract_func + the counters live in lib/harness.sh now;
# the work registry (issue #395) owns cleanup — the suite carries no
# trap of its own (a local trap would disarm the harness registry).
# assert_eq -> assert_eq kept the 3-arg shape; the inline PASS/FAIL rows
# became pass/fail calls.
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(work_new)"

# Fake library with stub scripts recording how they were invoked.
LIB="$WORK/lib"
mkdir -p "$LIB"
# install.conf carries the deployed VERSION stamp (a standalone VERSION file
# is NOT deployed to the library — regression guard for the v0.0.0 display).
# Users must EXIST for the handover tests (the command validates with id);
# the current user/group double as the fake developer and opencode user.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$WORK/install.conf"
mkdir -p "$LIB/management"
# The dispatcher's handover arm sources the REAL handover-core.sh since
# the #415 ride-along extraction — without it every handover pin below
# dies on the resolver's loud abort.
mkdir -p "$LIB/sh"
cp "$HOCORE" "$LIB/sh/handover-core.sh"
# openchamber-secure's arm sources the REAL openchamber-core.sh since
# the #415 wave-1 extraction — same coupling as handover above.
cp "$OCCORE" "$LIB/sh/openchamber-core.sh"
for s in status doctor config update uninstall; do
    cat >"$LIB/management/$s.sh" <<EOF
#!/bin/sh
echo "$s:euid=\$(id -u):args=\$*"
EOF
done

# Fake sudo: records invocation, then execs the command unchanged. The
# dispatcher's auto-elevation must go through sudo when not root; with the
# fake, the stub still runs as the current user.
FAKEBIN="$WORK/fakebin"
mkdir -p "$FAKEBIN"
cat >"$FAKEBIN/sudo" <<'EOF'
#!/bin/sh
echo "sudo-called" >> "$(dirname "$0")/../sudo-marker"
# Pass through `sudo [-u <user>] <cmd...>`: strip the user hop (-u and
# its argument), exec the rest unchanged. config/update elevate plain;
# ensure-shared hops to the agent user — the stub still runs everything
# as the current user, which is all the dispatch pins need.
while [ "$1" = "-u" ]; do
    shift
    [ "$#" -gt 0 ] && shift
done
exec "$@"
EOF
chmod +x "$FAKEBIN/sudo"
PATH="$FAKEBIN:$PATH"
export PATH

# Dispatch through a symlink like /usr/local/bin does. The dispatcher
# resolves LIBDIR as the parent of its own bin/ location. No sh/ui.sh in
# the fake lib: the dispatcher must fall back to its built-in ui_error
# when the library is incomplete — on stdout, mirroring the renderer it
# stands in for (#978: a damaged-lib run emits identical severities on
# identical channels as a healthy run).
BIN="$WORK/bin"
mkdir -p "$BIN" "$LIB/bin"
ln -s "$LIB/bin/opk" "$BIN/opk"
cp "$KIT" "$LIB/bin/opk"
chmod +x "$LIB/bin/opk"

run_kit() {
    OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" "$@" 2>/dev/null
}

echo "=== CLI dispatcher tests ==="

# help lists every subcommand
# (#282): the capture is guarded -- a non-zero exit of the probe must
# redden the assert_eq below, never abort this set -e suite mid-run.
_rk_rc=0
out="$(run_kit --help)" || _rk_rc=$?
assert_eq "--help exits 0" "0" "$_rk_rc"
for c in status doctor config update uninstall handover help openchamber-secure ensure-shared git-protection; do
    case "$out" in
        *"$c"*)
            pass "--help mentions '$c'"
            ;;
        *)
            fail "--help mentions '$c'"
            ;;
    esac
done
# doctor fix is part of the doctor surface (#313 increment b): the
# two-word phrase must appear (the bare token 'fix' already did)
case "$out" in
    *"doctor fix"*)
        pass "--help mentions 'doctor fix' (#313 increment b)"
        ;;
    *)
        fail "--help mentions 'doctor fix' (#313 increment b)"
        ;;
esac
out_help="$(run_kit help)" || true
assert_eq "help == --help" "$(run_kit --help)" "$out_help"

# version comes from the library VERSION file
case "$out" in
    *"v9.9.9"*)
        pass "version from install.conf stamp"
        ;;
    *)
        fail "version from install.conf stamp (got: $out)"
        ;;
esac

# --version prints just the version, one line (issue #130)
_vk_rc=0
out="$(run_kit --version)" || _vk_rc=$?
assert_eq "--version exits 0" "0" "$_vk_rc"
assert_eq "--version prints 'opk <stamp>'" "opk 9.9.9" "$out"
# No install.conf: fallback stamp, never an error (dev checkouts)
out="$(OPK_INSTALL_CONF="$WORK/no-such.conf" "$BIN/opk" --version 2>/dev/null)" || true
assert_eq "--version without install.conf falls back" "opk 0.0.0" "$out"
# #825 W1: a SINGLE-quoted stamp (valid in a sourced conf) read back
# WITH its quotes through the #786 double-quote-only strip — the
# both-quotes strip at the extraction point answers the behavioral twin
# of the conf-reader-strip gate.
printf "VERSION='9.9.9'\n" >"$WORK/install-sq.conf"
out="$(OPK_INSTALL_CONF="$WORK/install-sq.conf" "$BIN/opk" --version 2>/dev/null)" || true
assert_eq "--version strips single-quoted stamps too (#825 W1)" "opk 9.9.9" "$out"
# F23 (#846 sweep pickup, the #842 class): a hand-edited stamp's
# control bytes render '?' — the banner and --version print SANITIZED
# (the update.sh floor-row precedent). The extraction keeps the
# raw-fsconf operands untouched; only the renders are armed.
printf 'DEFAULT_USER=dev\nOPENCODE_USER=opencode\nOPENCODE_GROUP=opencode\nVERSION=0.0.42\tbroken\n' \
    >"$WORK/install-ctl.conf"
out="$(OPK_INSTALL_CONF="$WORK/install-ctl.conf" "$BIN/opk" --version 2>/dev/null)" || true
assert_eq "--version sanitizes control bytes in the stamp (#846 F23)" "opk 0.0.42?broken" "$out"
out="$(OPK_INSTALL_CONF="$WORK/install-ctl.conf" "$BIN/opk" 2>/dev/null | head -n 1)" || true
assert_eq "the usage banner prints the sanitized stamp (#846 F23)" \
    "opencode permissions kit  v0.0.42?broken" "$out"
# #1115: an unreadable conf (mode 000 — a permission flip between the
# -f probe and the read) leaks no sed stderr: the guarded extraction
# reads empty and the fallback stamp renders. Channel-split drive (the
# arms above all capture 2>/dev/null — this arm owns both channels):
# stdout asserts the stamp, stderr asserts empty. Non-root model: the
# leak needs an unprivileged reader (a root runner reads mode 000
# silently), so the arm is skipped there with a disclosed row.
if [ "$(id -u)" != 0 ]; then
    printf 'VERSION=9.9.9\n' >"$WORK/install-noperm.conf"
    chmod 000 "$WORK/install-noperm.conf"
    _m0_rc=0
    _m0_out="$(OPK_INSTALL_CONF="$WORK/install-noperm.conf" \
        "$BIN/opk" --version 2>"$WORK/noperm.err")" || _m0_rc=$?
    assert_eq "--version over an unreadable conf exits 0 (#1115)" "0" "$_m0_rc"
    assert_eq "--version over an unreadable conf falls back (#1115)" \
        "opk 0.0.0" "$_m0_out"
    assert_eq "--version over an unreadable conf prints no sed stderr (#1115)" \
        "" "$(cat "$WORK/noperm.err")"
else
    echo "  pin skipped: the #1115 mode-000 leg needs an unprivileged reader (root reads mode 000)"
fi
# #1115 floors: each fixed extraction line carries the family stderr
# guard — site-tied needles (key + operand + guard) over the shipped
# bytes, strip-riding through check_live: a reverted OR full-line-commented-out
# guard reds its floor (a trailing in-place comment stays live — the
# #244 h W6 full-line-strip-only residual).
check_live "the --version stamp read carries the family stderr guard (#1115)" \
    "$KIT" -qF "sed -n 's/^VERSION=//p' \"\$INSTALL_CONF\" 2>/dev/null"
check_live "the ddev-hosts root arm's DEFAULT_USER read carries the family stderr guard (#1115)" \
    "$KIT" -qF "sed -n 's/^DEFAULT_USER=//p' \"\$INSTALL_CONF\" 2>/dev/null"
# The class siblings: the entry scripts sanitize the sourced stamp
# before any render (banner + report rows), same at-source placement.
# #1195 rows 22-23: the before-any-render claims as NR-compare order
# pins (the #1023 shape) — the sanitize must sit ahead of the file's
# single render. Missing anchor reds loud.
_kcs_lines="$(live_src "$STATUS_SH" | grep -nF \
    -e "VERSION=\"\$(printf '%s' \"\$VERSION\" | tr -c" \
    -e 'ui_banner "$VERSION" "protection status"' || true)"
_kcs_san="$(printf '%s\n' "${_kcs_lines:-}" | grep -F 'tr -c' | cut -d: -f1)"
_kcs_render="$(printf '%s\n' "${_kcs_lines:-}" | grep -F 'ui_banner' | cut -d: -f1)"
if [ -n "${_kcs_san:-}" ] && [ -n "${_kcs_render:-}" ] &&
    [ "${_kcs_san:-0}" -lt "${_kcs_render:-0}" ]; then
    pass "status.sh sanitizes the sourced stamp before any render (order pin, #846 F23)"
else
    fail "status.sh sanitize/render order (san=${_kcs_san:-} render=${_kcs_render:-}) (#846 F23)"
fi
_kcc_lines="$(live_src "$CONFIG_SH" | grep -nF \
    -e "VERSION=\"\$(printf '%s' \"\${VERSION:-}\" | tr -c" \
    -e 'ui_banner "${VERSION:-}" "config — change settings"' || true)"
_kcc_san="$(printf '%s\n' "${_kcc_lines:-}" | grep -F 'tr -c' | cut -d: -f1)"
_kcc_render="$(printf '%s\n' "${_kcc_lines:-}" | grep -F 'ui_banner' | cut -d: -f1)"
if [ -n "${_kcc_san:-}" ] && [ -n "${_kcc_render:-}" ] &&
    [ "${_kcc_san:-0}" -lt "${_kcc_render:-0}" ]; then
    pass "config.sh sanitizes the sourced stamp before any render (order pin, #846 F23)"
else
    fail "config.sh sanitize/render order (san=${_kcc_san:-} render=${_kcc_render:-}) (#846 F23)"
fi

# --- #932: config.sh's OPENCODE_GROUP shape gate (the sourced-fallback sibling) --
# Presence + extract-and-drive REAL: a garbage-shaped conf group falls back
# to the canonical literal behind a sanitized WARN (the raw value would
# feed the fs-baseline/ddev-handover argv when the live probe cannot
# override); a valid custom group passes through silently; the empty
# shape keeps its silent fallback (the absent-key form).
check_live "config.sh OPENCODE_GROUP shape gate present (#932)" "$CONFIG_SH" \
    -qF 'WARN: invalid OPENCODE_GROUP value in install.conf'
_og932G="$(sed -n '/^case "$OPENCODE_GROUP" in$/,/^esac$/p' "$CONFIG_SH")"
if [ -n "$_og932G" ] && printf '%s' "$_og932G" | grep -q 'falling back'; then
    pass "config.sh OPENCODE_GROUP shape gate extractable (#932)"
else
    fail "config.sh OPENCODE_GROUP shape gate extractable (#932)"
fi
_og932_bad=$(
    OPENCODE_GROUP="devs shared"
    eval "$_og932G" 2>"$WORK/og932-bad.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_ok=$(
    OPENCODE_GROUP="untest-grp"
    eval "$_og932G" 2>"$WORK/og932-ok.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_empty=$(
    OPENCODE_GROUP=""
    eval "$_og932G" 2>"$WORK/og932-empty.log"
    printf '%s' "$OPENCODE_GROUP"
)
if [ "$_og932_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_GROUP value in install.conf' "$WORK/og932-bad.log" &&
    grep -qF 'devs?shared' "$WORK/og932-bad.log" &&
    [ "$_og932_ok" = "untest-grp" ] && [ ! -s "$WORK/og932-ok.log" ] &&
    [ "$_og932_empty" = "" ] && [ ! -s "$WORK/og932-empty.log" ]; then
    pass "config.sh OPENCODE_GROUP gate arms: garbage falls back loud, valid/empty passthrough silent (#932)"
else
    fail "config.sh OPENCODE_GROUP gate arms (#932; bad=$_og932_bad ok=$_og932_ok empty=$_og932_empty)"
fi

# --- #932 round a S1+W2: config.sh's backend-key write arms are gated -----------
# update_install_conf_backend writes both socket keys into the root-sourced
# conf — docker_host from provisioner output, podman_socket a quote-strip
# round-trip. The gates refuse the switch loud before any staging; EMPTY
# stays the designed no-key arm. Driven through the REAL function
# (extracted by its anchor line, scratch conf, die/_tmp_track/sudo stubs).
_ucb932="$(sed -n '/^update_install_conf_backend() {/,/^}/p' "$CONFIG_SH")"
if [ -n "$_ucb932" ] && printf '%s' "$_ucb932" | grep -qF 'refusing to write install.conf — OPENCODE_DOCKER_HOST'; then
    pass "config.sh backend write-arm gates extractable (#932 S1+W2)"
else
    fail "config.sh backend write-arm gates extractable (#932 S1+W2)"
fi
_ucb932w="$(work_new)"
_ucb932_conf="$_ucb932w/install.conf"
_ucb932_drv() { # $1 = function call line; sets _ucb932_out / _ucb932_rc
    _ucb932_rc=0
    _ucb932_out=$(sh -c '
        die() { echo "die: $*"; exit 1; }
        _tmp_track() { :; }
        ui_success() { :; }
        ui_info() { :; }
        ui_warn() { :; }
        sudo() { "$@"; }
        INSTALL_CONF="$1"
        eval "$2"
    ' sh "$_ucb932_conf" "$_ucb932
$1" 2>&1) || _ucb932_rc=$?
}
printf 'SENTINEL=keep\nVERSION=9.9.9\n' >"$_ucb932_conf"
_ucb932_drv 'update_install_conf_backend docker-rootless "unix:///run/user/1000/docker.sock" ""'
if [ "$_ucb932_rc" -eq 0 ] &&
    grep -qF 'OPENCODE_DOCKER_HOST=unix:///run/user/1000/docker.sock' "$_ucb932_conf" &&
    ! grep -q '^OPENCODE_PODMAN_SOCKET=' "$_ucb932_conf"; then
    pass "config backend switch: charset-clean values write through, empty socket stays a no-key arm (#932 S1+W2 green)"
else
    fail "config backend switch green leg broken (rc=$_ucb932_rc out=$_ucb932_out) (#932 S1+W2)"
fi
printf 'SENTINEL=keep\nVERSION=9.9.9\n' >"$_ucb932_conf"
printf 'SENTINEL=keep\nVERSION=9.9.9\n' >"$_ucb932w/expected"
_ucb932_drv 'update_install_conf_backend docker-rootless "unix:///run/x y" ""'
if [ "$_ucb932_rc" -ne 0 ] &&
    printf '%s\n' "$_ucb932_out" | grep -qF 'die: refusing to write install.conf — OPENCODE_DOCKER_HOST has an invalid value' &&
    cmp -s "$_ucb932_conf" "$_ucb932w/expected"; then
    pass "config backend switch: a garbage docker_host dies named, the conf untouched (#932 S1+W2)"
else
    fail "config backend switch garbage-docker arm broken (rc=$_ucb932_rc out=$_ucb932_out) (#932 S1+W2)"
fi
printf 'SENTINEL=keep\nVERSION=9.9.9\n' >"$_ucb932_conf"
_ucb932_drv 'update_install_conf_backend podman-rootless "" "$(printf "unix:///run/p\nEVIL=no")"'
if [ "$_ucb932_rc" -ne 0 ] &&
    printf '%s\n' "$_ucb932_out" | grep -qF 'die: refusing to write install.conf — OPENCODE_PODMAN_SOCKET has an invalid value' &&
    ! grep -qF 'EVIL=no' "$_ucb932_conf"; then
    pass "config backend switch: a newline-bearing socket value cannot inject conf lines (#932 S1+W2)"
else
    fail "config backend switch newline-socket arm broken (rc=$_ucb932_rc out=$_ucb932_out) (#932 S1+W2)"
fi

# --- #965 S7: the ddev-settings conf rewrite stable-merges too -------------------
# update_install_conf_ddev_owned is the third `| sort -u` site on the
# hand-editable install.conf (the backend twin above, update-core's
# re-stamp): keep-lines stay in the operator's order, the owned key
# appends once. Driven through the REAL function (the same extraction
# idiom, scratch conf, stubs).
_udd965="$(sed -n '/^update_install_conf_ddev_owned() {/,/^}$/p' "$CONFIG_SH")"
_udd965w="$(work_new)"
_udd965_conf="$_udd965w/install.conf"
printf '# my hand comment\nSENTINEL=keep\nDDEV_DEV_OWNED=false\n' >"$_udd965_conf"
_udd965_rc=0
_udd965_out=$(sh -c '
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    sudo() { "$@"; }
    INSTALL_CONF="$1"
    eval "$2"
' sh "$_udd965_conf" "$_udd965
update_install_conf_ddev_owned true" 2>&1) || _udd965_rc=$?
if [ "$_udd965_rc" -eq 0 ] &&
    [ "$(cat "$_udd965_conf")" = "$(printf '%s\n' \
        '# my hand comment' \
        'SENTINEL=keep' \
        'DDEV_DEV_OWNED=true')" ]; then
    pass "ddev-settings conf rewrite stable-merges: order and comments kept (#965 S7)"
else
    fail "ddev-settings rewrite must stable-merge (rc=$_udd965_rc got: $(cat "$_udd965_conf"))""\
 (out=$_udd965_out) (#965 S7)"
fi
rm -rf "${_udd965w:?}"

# --- #1043: planted-directory gates on the config.sh conf flips ------------------
# GNU mv with a DIRECTORY at the flip destination relocates the staged
# file INSIDE it, rc 0 — the flip "succeeds" with no conf at the name
# and the failure arm never fires (the #1035 W2 class; config.sh's
# three rewriters were the sweep gap). All three gates refuse loud
# BEFORE any read or staging; the probe rides the write's authority
# (sudo — the #164 rule). Driven through the REAL functions (the
# extraction idiom of #932/#965 above; planted scratch dirs, stubs).
# Captures strip comment lines at capture (the conventions
# "Source-counting pins" block-strip sanction; #1045 a Q1 — a
# commented-out gate must not keep the canary row green) and end at
# the function's own column-0 closing brace.
_1043_ucb="$(sed -n '/^update_install_conf_backend() {/,/^}$/p' "$CONFIG_SH" | sed 's/^[[:space:]]*#.*$//')"
_1043_udd="$(sed -n '/^update_install_conf_ddev_owned() {/,/^}$/p' "$CONFIG_SH" | sed 's/^[[:space:]]*#.*$//')"
_1043_pr="$(sed -n '/^projects_remove() {/,/^}$/p' "$CONFIG_SH" | sed 's/^[[:space:]]*#.*$//')"
if [ -n "$_1043_ucb" ] && [ -n "$_1043_udd" ] && [ -n "$_1043_pr" ] &&
    printf '%s' "$_1043_ucb" | grep -qF 'is a directory' &&
    printf '%s' "$_1043_udd" | grep -qF 'is a directory' &&
    printf '%s' "$_1043_pr" | grep -qF 'is a directory'; then
    pass "config.sh rewriters extractable, gates present (#1043)"
else
    fail "config.sh rewriters extraction/gates broken (#1043)"
fi
_1043_drv() { # $1 = conf path (file or planted dir); $2 = function text;
    # $3 = prelude + call line; $4 = scratch dir, pinned as the drive's
    # TMPDIR — projects_remove's hoisted stderr side-file mktemp
    # (issue #1048) then lands in the registered work tree instead of
    # leaking into /tmp — sets _1043_rc / _1043_out
    _1043_rc=0
    _1043_out=$(sh -c '
        die() { echo "die: $*"; exit 1; }
        _tmp_track() { echo "TRACK $1" >&2; }
        ui_success() { :; }
        ui_info() { :; }
        ui_detail() { :; }
        ui_warn() { :; }
        log() { :; }
        confirm() { return 0; }
        sudo() { "$@"; }
        PROJECTS_CONF="$1"
        INSTALL_CONF="$1"
        TMPDIR="$3"
        export TMPDIR
        eval "$2"
    ' sh "$1" "$2
$3" "$4" 2>&1) || _1043_rc=$?
}
# Leg 1 — update_install_conf_backend: the die fires on a planted dir,
# the plant stays an EMPTY dir (the bug's tell is the staged file
# relocated INSIDE it), nothing staged (no TRACK row).
_1043_w="$(work_new)"
mkdir -p "$_1043_w/install.conf"
_1043_drv "$_1043_w/install.conf" "$_1043_ucb" \
    'update_install_conf_backend docker-rootless "unix:///run/user/1000/docker.sock" ""' \
    "$_1043_w"
if [ "$_1043_rc" -ne 0 ] &&
    printf '%s\n' "$_1043_out" | grep -qF "cannot rewrite $_1043_w/install.conf (it is a directory)" &&
    [ -d "$_1043_w/install.conf" ] &&
    [ -z "$(find "$_1043_w/install.conf" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    ! printf '%s' "$_1043_out" | grep -qF 'TRACK'; then
    pass "backend rewrite: a directory at the conf name dies named before staging (#1043)"
else
    fail "backend rewrite planted-directory arm broken (rc=$_1043_rc out=$_1043_out) (#1043)"
fi
# Leg 2 — update_install_conf_ddev_owned: the same arm through the
# third rewriter.
_1043_ww="$(work_new)"
mkdir -p "$_1043_ww/install.conf"
_1043_drv "$_1043_ww/install.conf" "$_1043_udd" 'update_install_conf_ddev_owned true' "$_1043_ww"
if [ "$_1043_rc" -ne 0 ] &&
    printf '%s\n' "$_1043_out" | grep -qF "cannot rewrite $_1043_ww/install.conf (it is a directory)" &&
    [ -d "$_1043_ww/install.conf" ] &&
    [ -z "$(find "$_1043_ww/install.conf" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    ! printf '%s' "$_1043_out" | grep -qF 'TRACK'; then
    pass "ddev-settings rewrite: a directory at the conf name dies named before staging (#1043)"
else
    fail "ddev-settings rewrite planted-directory arm broken (rc=$_1043_rc out=$_1043_out) (#1043)"
fi
# Leg 3 — projects_remove: the gate sits before the -f probe too. On
# the plant, with ONLY the gate deleted, the flow returns at the -f
# probe ("No projects.conf — nothing to remove." rc 0); "not found: …"
# fires only when gate AND probe are both gone (grep rc 2 routes into
# the not-found arm).
_1043_pw="$(work_new)"
mkdir -p "$_1043_pw/projects.conf"
_1043_drv "$_1043_pw/projects.conf" "$_1043_pr" \
    'TARGETS=/home/some-user-max-mustermann/proj
projects_remove' \
    "$_1043_pw"
if [ "$_1043_rc" -ne 0 ] &&
    printf '%s\n' "$_1043_out" | grep -qF "cannot rewrite $_1043_pw/projects.conf (it is a directory)" &&
    [ -d "$_1043_pw/projects.conf" ] &&
    [ -z "$(find "$_1043_pw/projects.conf" -mindepth 1 -print -quit 2>/dev/null)" ] &&
    ! printf '%s' "$_1043_out" | grep -qF 'TRACK' &&
    ! printf '%s' "$_1043_out" | grep -qF 'nothing to remove'; then
    pass "projects remove: a directory at the conf name dies named before any read (#1043)"
else
    fail "projects remove planted-directory arm broken (rc=$_1043_rc out=$_1043_out) (#1043)"
fi
# Leg 3b — the per-flip re-probe (#1045 a S1): the stateful sudo
# answers "planted" only for a probe that runs AFTER the interactive
# confirm answered (#1045 b B2 — the pin discriminates the placement,
# not just the existence: a re-probe hoisted above the confirm runs
# clean and the flow reaches staging, tripping TRACK/rc/content). The
# entry gate passes clean, confirm answers, then the re-probe dies
# named BEFORE this target's staging; the entry gate cannot fire the
# planted answer by construction.
_1043_lw="$(work_new)"
printf '%s\n' '/home/some-user-max-mustermann/proj' >"$_1043_lw/projects.conf"
_1043_rc=0
_1043_out=$(sh -c '
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { echo "TRACK $1" >&2; }
    ui_success() { :; }
    ui_detail() { :; }
    ui_warn() { :; }
    _1043_c=0
    confirm() { _1043_c=$((_1043_c + 1)); return 0; }
    sudo() {
        if [ "$1" = test ]; then
            # planted only for a probe running after the confirm
            [ "$_1043_c" -ge 1 ] && return 0
            return 1
        fi
        "$@"
    }
    PROJECTS_CONF="$1"
    TMPDIR="$3"
    export TMPDIR
    eval "$2"
' sh "$_1043_lw/projects.conf" "$_1043_pr
TARGETS=/home/some-user-max-mustermann/proj
projects_remove" "$_1043_lw" 2>&1) || _1043_rc=$?
if [ "$_1043_rc" -ne 0 ] &&
    printf '%s\n' "$_1043_out" | grep -qF "cannot rewrite $_1043_lw/projects.conf (it is a directory)" &&
    printf '%s\n' "$_1043_out" | grep -qF 'NOT removed' &&
    [ "$(cat "$_1043_lw/projects.conf")" = "$(printf '%s\n' '/home/some-user-max-mustermann/proj')" ] &&
    # TRACK tolerates the hoisted stderr side-file registration since
    # #1048 (it runs BEFORE the loop on every path reaching the loop);
    # the staging temp (.opk-new) is the registration the pin forbids —
    # a re-probe firing after staging would register it and red here.
    ! printf '%s' "$_1043_out" | grep -qE 'TRACK .*opk-new'; then
    pass "projects remove: a mid-loop plant dies named at the re-probe, before staging (#1045 a S1)"
else
    fail "projects remove mid-loop re-probe arm broken (rc=$_1043_rc out=$_1043_out) (#1045 a S1)"
fi
# Leg 4 — green control: a FILE conf flows through the gate, the
# confirm stub and the whole remove rewrite INCLUDING the flip — the
# asserts pin the post-flip emptied conf (real grep/tee/mv through the
# sudo passthrough; confirm stubbed to yes — production defaults to n;
# the entry gate precedes confirm, the re-probe follows it).
_1043_gw="$(work_new)"
mkdir -p "$_1043_gw/proj"
printf '%s\n' "$_1043_gw/proj" >"$_1043_gw/projects.conf"
_1043_drv "$_1043_gw/projects.conf" "$_1043_pr" "TARGETS=$_1043_gw/proj
projects_remove" "$_1043_gw"
if [ "$_1043_rc" -eq 0 ] &&
    [ ! -s "$_1043_gw/projects.conf" ] &&
    ! printf '%s' "$_1043_out" | grep -qF 'die:' &&
    ! printf '%s' "$_1043_out" | grep -qF 'nothing to remove'; then
    pass "projects remove green control: a file conf rewrites through the gate (#1043)"
else
    fail "projects remove green control broken (rc=$_1043_rc out=$_1043_out) (#1043)"
fi

# status dispatches without sudo (root test envs: euid matches current)
out="$(run_kit status)" || true
assert_eq "status dispatches" "status:euid=$(id -u):args=" "$out"

# doctor dispatches like status: no sudo, path passed through (#313)
out="$(run_kit doctor /tmp)" || true
assert_eq "doctor dispatches with the path" "doctor:euid=$(id -u):args=/tmp" "$out"
check_live "doctor dispatches to management/doctor.sh (no sudo hop)" "$KIT" \
    -qF 'exec sh "$LIBDIR/management/doctor.sh" "$@"'

# config/update dispatch with args passed through (fake sudo passes them on;
# stubs run as the current user either way)
out="$(run_kit config projects list)" || true
assert_eq "config passes args" "config:euid=$(id -u):args=projects list" "$out"
out="$(run_kit update --yes --refresh)" || true
assert_eq "update passes flags" "update:euid=$(id -u):args=--yes --refresh" "$out"

# upgrade-opencode: binary-only shorthand — injects --yes --only-binary,
# extra flags pass through (issue #24)
out="$(run_kit upgrade-opencode --binary-path /tmp/x)" || true
assert_eq "upgrade-opencode injects --yes --only-binary (flags pass through)" \
    "update:euid=$(id -u):args=--yes --only-binary --binary-path /tmp/x" "$out"

# non-root invocations of config/update go through sudo
if [ "$(id -u)" -ne 0 ]; then
    if [ -f "$WORK/sudo-marker" ]; then
        pass "config/update auto-elevate via sudo"
    else
        fail "config/update auto-elevate via sudo"
    fi
else
    pass "config/update auto-elevate (skipped: test runs as root)"
fi

# uninstall dispatches as the current user (no forced sudo)
out="$(run_kit uninstall --dry-run)" || true
assert_eq "uninstall passes flags" "uninstall:euid=$(id -u):args=--dry-run" "$out"

# --- openchamber-secure (issue #154, Tier 3) -----------------------------------
# Static wiring pins (functional run needs root + /etc — covered by the
# e2e suite instead). The arm's body lives in sh/openchamber-core.sh
# since the #415 wave-1 extraction (#396 accounting: the pins that
# grep'd the arm body in bin/opk re-target the lib; the dispatcher
# pins stay on $KIT). oc_bypass_bin stays in bin/opk (dispatcher-level
# helper): its definition is pinned on $KIT, its USE sites on $OCCORE.
check_live "openchamber-secure dispatch exists" "$KIT" -q '    openchamber-secure)'
check_live "openchamber-secure auto-elevates with flags intact (#479 a F24 guard)" "$OCCORE" \
    -qF 'exec sudo env OPK_OPENCHAMBER_ROOT=1 sh "$LIBDIR/bin/opk" openchamber-secure "$@"'
# #895 a A10: class-equality pin (the install/update twins' shape) — every
# sed -i arm in openchamber-core carries --follow-symlinks; the former
# presence-only pin would miss a future second flag-less arm. Continuation
# join first (house dq-splice), occurrence counting.
_ocp_join() { sed -e ':j' -e '/\\$/N' -e 's/\\\n//' -e 'tj'; }
_ocp_all="$(live_src "$OCCORE" | _ocp_join | grep -o 'sed -i' | wc -l)"
_ocp_fl="$(live_src "$OCCORE" | _ocp_join | grep -o 'sed -i --follow-symlinks' | wc -l)"
if [ "${_ocp_all:-0}" -gt 0 ] && [ "${_ocp_all:-0}" = "${_ocp_fl:-0}" ]; then
    pass "openchamber: every sed -i arm carries --follow-symlinks ($_ocp_fl/$_ocp_all) (#893 WO-B, #895 a A10)"
else
    fail "openchamber has sed -i arms without --follow-symlinks ($_ocp_fl of $_ocp_all flagged) (#893 WO-B, #895 a A10)"
fi
# review a S1 (#468): this compound was doubly broken -- the leading
# raw grep duplicated the first half and the trailing OPENCHAMBER grep
# was dead operand bytes (`-q` exits before it), so "records the
# opt-in" was never asserted. Both halves are ridden pins now.
check_live "openchamber-secure writes the policy pin (atomic)" "$OCCORE" \
    -qF 'mv -f "$_ocp_tmp" /etc/openchamber/policy.json'
check_live "openchamber-secure records the policy opt-in" "$OCCORE" \
    -qF 'OPENCHAMBER_POLICY=yes'
# 0.0.47a F1: replacing divergent policy content is announced, never silent
check_live "openchamber-secure announces replacing divergent content (F1)" "$OCCORE" \
    -qF 'diverges from the kit pin — replacing it'
# F22 (#846 sweep pickup): the unresolvable-home row prints the
# conf-extracted developer name through the control-byte strip — the
# render is root-gated upstream, so the strip construct is pinned at
# source (the render line must use the stripped sibling, not the raw
# conf value).
check_live "openchamber: the unresolvable-home row prints the stripped conf name (#846 F22)" "$OCCORE" \
    -qF "home of '\$_oc_du_show'"
# #1263 arm pins: the getent-home display twins are site-unique
# assignments; the ESC-home drive below (joining the FIFO/kit-link
# arms) is the row-only-revert catcher (the #1066 a A11 shape, the
# #1068 uninstall block's layout).
check_live "openchamber arms the leftover-scan home renders with a display copy (#1263)" "$OCCORE" \
    -qF '_oc_home_disp="$(printf'
check_live "openchamber arms the settings-path renders with a display copy (#1263)" "$OCCORE" \
    -qF '_oc_settings_disp="$_oc_home_disp/.config/openchamber/settings.json"'
check_live "openchamber arms the survivor list with a display copy (#1263)" "$OCCORE" \
    -qF '_oc_bins_left_disp="$_oc_bins_left_disp $_oc_home_disp/.opencode/bin/$_ocn"'
check_live "openchamber bin warn row renders the home twin (#1263)" "$OCCORE" \
    -qF 'bin path not checked: $_oc_home_disp/.opencode/bin/$_ocn'
check_live "openchamber settings symlink row renders the settings twin (#1263)" "$OCCORE" \
    -qF 'settings pin not checked: $_oc_settings_disp is a symlink'
check_live "openchamber settings non-regular row renders the settings twin (#1263)" "$OCCORE" \
    -qF 'settings pin not checked: $_oc_settings_disp is not a regular file'
check_live "openchamber leftover settings row renders the settings twin (#1263)" "$OCCORE" \
    -qF 'settings pin: \"opencodeBinary\" in $_oc_settings_disp'
check_live "openchamber leftover bin detail row renders the home twin (#1263, #1309 a C1)" "$OCCORE" \
    -qF 'ui_detail "  $_oc_home_disp/.opencode/bin/$_ocn"'
check_live "openchamber survivor row renders the list twin (#1263)" "$OCCORE" \
    -qF 'bypass binaries survived removal:${_oc_bins_left_disp}'
check_live "openchamber settings success row renders the settings twin (#1263)" "$OCCORE" \
    -qF 'settings pin removed from $_oc_settings_disp'
check_live "openchamber settings failure row renders the settings twin (#1263)" "$OCCORE" \
    -qF 'could not update $_oc_settings_disp'

# #892 (site 3): the root arm's conf read refuses a flag-shaped
# DEFAULT_USER before the policy write — pre-fix the write proceeded
# and the leftover scan degraded behind the getent miss (the F22 skip
# row is where that degradation names itself).
# Simulated root: the id stub answers the BARE caller probe with 0
# (the D7STUB shape, test-ddev-as-opencode.sh) so the core takes its
# root arm without a real elevation. Direct function call in a child:
# through the dispatcher the fake sudo re-enters bin/opk and dies on
# the loop guard before the conf is ever read. The green path never
# reaches /etc (the gate sits before the policy staging), and the
# write verbs are PATH-stubbed to fail (#894 a V2). Fence honesty
# (#894 b B2): the stubs stop policy.json from ever flipping (mv is
# stubbed), but mkdir's stub rc is unchecked — the regression branch
# walks on, and as root with /etc/openchamber pre-existing the builtin
# printf redirect creates a transient pid-suffixed temp there before
# the stubbed chmod/mv abort (the flow's own rm -f cleans it). On
# non-root runners the redirect fails instead — EACCES with the dir
# pre-existing, ENOENT without (#894 c C2) — same W7 arm, same rc.
# The refusal assert is what reds the pin; the fence bounds the blast
# radius.
_OCSTUB="$WORK/ocstub"
mkdir -p "$_OCSTUB"
printf '#!/bin/sh\n[ "$1" = -u ] && [ "$#" -eq 1 ] && echo 0 && exit 0\nexit 1\n' >"$_OCSTUB/id"
chmod +x "$_OCSTUB/id"
for _ocv in mkdir chmod chown mv; do
    printf '#!/bin/sh\necho "fence stub: %s must not run in this pin" >&2\nexit 1\n' "$_ocv" >"$_OCSTUB/$_ocv"
    chmod +x "$_OCSTUB/$_ocv"
done
printf 'DEFAULT_USER=-n\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/install-ocflag.conf"
_ocr_rc=0
_ocr_out="$(PATH="$_OCSTUB:$PATH" NO_COLOR=1 sh -c '
    . "$1"
    . "$2"
    INSTALL_CONF="$3"
    LIBDIR=""
    openchamber_core
' _ "$UISRC" "$OCCORE" "$WORK/install-ocflag.conf" 2>&1)" || _ocr_rc=$?
if [ "$_ocr_rc" -ne 0 ] &&
    printf '%s' "$_ocr_out" | grep -qF "invalid DEFAULT_USER value in" &&
    printf '%s' "$_ocr_out" | grep -qF "('-n')"; then
    pass "openchamber-secure: a flag-shaped DEFAULT_USER refuses at the conf read (#892)"
else
    fail "openchamber-secure: flag-shaped DEFAULT_USER not refused (rc=$_ocr_rc got: $_ocr_out) (#892)"
fi

# W2 (#1035): a DIRECTORY swapped onto the policy.json name refuses loud
# BEFORE staging — GNU mv relocates the twin INSIDE the dir, rc 0, the
# flip "succeeds" with no pin at the name and the failure arm never
# fires. Functional: the policy block is extracted with the scratch
# path substituted (every /etc/openchamber operand rewritten — the
# sandbox assert below verifies the rewrite, not trusting it), then
# driven both ways on real fs: a clean destination flips through, a
# planted directory refuses with the staging untouched.
_ocw2="$WORK/oc-w2"
mkdir -p "$_ocw2"
_ocw2_block="$(sed -n '/^    mkdir -p \/etc\/openchamber$/,/^    ui_success "policy pin active/p' "$OCCORE" |
    sed "s|/etc/openchamber|$_ocw2|g")"
_ocw2_leak="$(printf '%s' "$_ocw2_block" | grep -F '/etc/openchamber' || true)"
if [ -n "$_ocw2_block" ] && [ -z "$_ocw2_leak" ]; then
    pass "openchamber policy block extractable + scratch-prefixed (#1035 W2)"
    _ocw2_drv() { # $1 = the fake stat uid, $2 = the fake stat mode
        _oc_stat_fake="$1" _oc_mode_fake="$2" sh -c '
            ui_error() { echo "error: $*" >&2; }
            ui_detail() { echo "detail: $*" >&2; }
            ui_info() { :; }
            ui_success() { :; }
            stat() { if [ "$2" = %a ]; then echo "$_oc_mode_fake"; else echo "$_oc_stat_fake"; fi; }
            eval "$1"
        ' sh "$_ocw2_block" 2>&1
    }
    # Green leg: the flip lands the pin, nothing stranded beside it.
    _ocw2g_out="$(_ocw2_drv 0 755)" || true
    if [ "$(cat "$_ocw2/policy.json" 2>/dev/null)" = '{ "opencodeBinary": "/usr/local/bin/opencode" }' ] &&
        [ "$(ls -A "$_ocw2")" = "policy.json" ] &&
        ! printf '%s' "$_ocw2g_out" | grep -qF 'error:'; then
        pass "openchamber: the planted-directory gate passes a clean destination (green flow)"
    else
        fail "openchamber green leg broken (out=$_ocw2g_out ls=$(ls -A "$_ocw2")) (#1035 W2)"
    fi
    # Foreign-owned dir (issue #933 S4): the stat probe answers a
    # non-root uid — the ownership gate refuses BEFORE staging, the dir
    # stays empty (no temp, no pin).
    rm -f "${_ocw2:?}/policy.json"
    _ocw2o_rc=0
    _ocw2o_out="$(_ocw2_drv 33 755)" || _ocw2o_rc=$?
    if [ "$_ocw2o_rc" -ne 0 ] &&
        printf '%s' "$_ocw2o_out" | grep -qF 'is not root-owned, allows non-root writes, or could not be probed — refusing to stage the policy pin there' &&
        [ -z "$(find "$_ocw2" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        pass "openchamber: a non-root-owned staging dir refuses before staging (#933 S4)"
    else
        fail "openchamber ownership arm (rc=$_ocw2o_rc out=$_ocw2o_out ls=$(ls -A "$_ocw2")) (#933 S4)"
    fi
    # Planted leg: refusal named, the dir stays empty (no twin inside).
    mkdir -p "$_ocw2/policy.json"
    _ocw2p_rc=0
    _ocw2p_out="$(_ocw2_drv 0 755)" || _ocw2p_rc=$?
    if [ "$_ocw2p_rc" -ne 0 ] &&
        printf '%s' "$_ocw2p_out" | grep -qF "$_ocw2/policy.json is a directory — cannot install the policy pin into it" &&
        [ -z "$(find "$_ocw2/policy.json" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        pass "openchamber: a directory at the pin name refuses loud before staging (#1035 W2)"
    else
        fail "openchamber planted-directory arm (rc=$_ocw2p_rc out=$_ocw2p_out) (#1035 W2)"
    fi
    # Mode-gap leg (pr-01110 a F1): a ROOT-owned but group/world-writable
    # dir (uid 0, mode 1777) refuses like the owner gap — the dir stays
    # empty (no temp, no pin). The planted leg's directory comes down
    # first: the empty-dir assert below owns the whole scratch.
    rmdir "${_ocw2:?}/policy.json"
    _ocw2m_rc=0
    _ocw2m_out="$(_ocw2_drv 0 1777)" || _ocw2m_rc=$?
    if [ "$_ocw2m_rc" -ne 0 ] &&
        printf '%s' "$_ocw2m_out" | grep -qF 'is not root-owned, allows non-root writes, or could not be probed — refusing to stage the policy pin there' &&
        [ -z "$(find "$_ocw2" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        pass "openchamber: a root-owned group/world-writable staging dir refuses too (pr-01110 a F1)"
    else
        fail "openchamber mode-gap arm (rc=$_ocw2m_rc out=$_ocw2m_out ls=$(ls -A "$_ocw2")) (pr-01110 a F1)"
    fi
else
    fail "openchamber policy block extraction/sandbox (empty or unrewritten path:$_ocw2_leak) (#1035 W2)"
fi
check_live "openchamber: the planted-directory gate names the pin path (#1035 W2)" \
    "$OCCORE" -qF 'is a directory — cannot install the policy pin into it'

# (#894 a Q4): the three charset legs are one construct — a leg-only
# deletion must flip a pin. Source half: the full pattern line at every
# gated site (the opk site already carries one at test-ddev-hosts.sh).
check_live "handover gate carries the full three-leg charset pattern (#894 a Q4)" "$HOCORE" \
    -qF '*[!A-Za-z0-9_.-]* | [.-]* | *[.])'
# A5 (issue #1012 a A5): the find-fed chown operand list carries -- — a
# planted option-named file stays an operand error, never an option.
check_live "handover heal chown carries -- before the operand (#1012 a A5)" \
    "$HOCORE" -qF 'chown -h "$_u:$_g" -- "$_p"'
check_live "openchamber gate carries the full three-leg charset pattern (#894 a Q4)" "$OCCORE" \
    -qF '*[!A-Za-z0-9_.-]* | [.-]* | *[.])'
# 0.0.47a F3: the kit-symlink exemption helper exists and is used at the
# detection, listing and removal sites
# Comment-strip riders (#261, the #244 g W1 class): commented-out lines
# must not count. Full-line comments only (#244 h W6 residual): a
# trailing comment after a live line still counts.
_ocb_def="$(live_src "$KIT" | grep -c 'oc_bypass_bin' || true)"
check "openchamber-secure's probe helper stays dispatcher-level (#447)" [ "$_ocb_def" -ge 1 ]
_ocb_n="$(live_src "$OCCORE" | grep -c 'oc_bypass_bin' || true)"
check "openchamber-secure exempts kit-owned symlinks (F3)" [ "$_ocb_n" -ge 3 ]
# 0.0.47c C2: the four HINT paths of openchamber-secure end with the
# restart hint (getent-skip, nothing-found, decline, full run — the
# oc_bypass_bin count precedent; behavioral pinning of the decline path
# would need an interactive ui_confirm, static count is the proxy). The
# two late failure arms of the completing flow exit 1 with ui_error rows
# and NO hint by design (the settings-edit arm and the bin-survivor arm,
# #1251 a B2; the early usage/elevation/conf/staging refusals exit 1
# hint-less too, #1251 b B1 + c B2): the >= 4 count is the proxy for the
# hint paths only and cannot see a hint dropped from any failure arm —
# static, disclosed.
_rh_n="$(live_src "$OCCORE" | grep -c 'restart OpenChamber if it is running' || true)"
check "openchamber-secure prints the restart hint on every completing path (0.0.47c C2)" [ "$_rh_n" -ge 4 ]

# S2 (#1000): the settings-pin greps run as ROOT over developer-home
# bytes — under a whole-home row's persisted baseline (the pre-#1210
# shape; later rows are refused or skipped since #1210) the agent can
# plant a FIFO at the settings path as a STANDING
# file, and grep would open it as root and block until a writer appears
# (verifier probe: grep -q on a writer-less FIFO -> rc 124). The
# classification ([ -L ] first, then [ -f ]) gates every grep site: a
# planted special file skips LOUD instead of hanging, absence stays the
# silent no-pin case. Functional: the leftover-scan tail is extracted
# (from the getent home resolution on — the /etc policy write sits
# before it, nothing in the tail touches a real-tree path), the dev
# home resolves to scratch via the getent stub, and each arm drives the
# tail in a child sh under timeout — a regression back to the ungated
# grep dies rc 124, the discriminator. Budget note: LOW severity, the
# fixture (eight arms as of #1251 b/c: the original five plus survivor,
# bin-FIFO and kit-link) exceeds the ~30-line pin-cost cap — the issue's
# fix shape prescribes the classify-before-root-grep model with the
# FIFO-probe verifier, the override arm applies (conventions.md,
# "Pin-cost budget"), disclosed here per rule.
OCS="$WORK/oc-s2"
mkdir -p "$OCS"
# The span starts at the health gate now (issue #1278): the tail from
# the gate capture through the function end is the eval'd unit, so the
# arms drive the gated resolution and everything after it.
_ocs_tail="$(sed -n '/^    _oc_ge_bin="\$(command -v getent/,/^}/p' "$OCCORE" | sed '$d')"
# The getent stub is a PATH BINARY, not a shell function (issue #1278):
# the tail health-gates getent now — a function stub would be the gate's
# bare-name non-verdict. The binary answers for ocsdev from the
# OCS_HOME env the driver body exports.
mkdir -p "$OCS/bin-getent"
cat >"$OCS/bin-getent/getent" <<'EOF'
#!/bin/sh
[ "${1:-}" = passwd ] && [ "${2:-}" = ocsdev ] && [ -n "${OCS_HOME:-}" ] &&
    printf "x:x:1000:100::%s:/bin/sh\n" "$OCS_HOME"
EOF
chmod 755 "$OCS/bin-getent/getent"
OCS_GETENT_BIN="$OCS/bin-getent"
export OCS_GETENT_BIN
_ocs_drv() { # <home> <yes|ask> <bypass|nobypass> [rmfail]
    timeout 10 sh -c '
        OCS_HOME="$1"
        export OCS_HOME
        PATH="$OCS_GETENT_BIN:$PATH"
        export PATH
        ui_error() { echo "error: $*" >&2; }
        ui_info() { :; }
        ui_success() { echo "success: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_detail() { echo "detail: $*"; }
        ui_confirm() { return 1; }
        # Regular-file requirement modeled (#1175 W7): the stub asks the
        # same [-f] the real helper does, so absent paths classify rc 1
        # and the removal legs exercise real planted files.
        oc_bypass_bin() { [ -f "$1" ] && [ "$OCS_BYPASS" = 1 ]; }
        OCS_BYPASS=0
        [ "$3" = bypass ] && OCS_BYPASS=1
        OC_YES=false
        [ "$2" = yes ] && OC_YES=true
        _oc_duser=ocsdev
        if [ "$4" = rmfail ]; then
            rm() { return 1; }
        fi
        eval "$5"
    ' sh "$1" "$2" "$3" "${4:-}" "$_ocs_tail" 2>&1
}
# FIFO arm — the planted standing file, no bypass binaries: the root
# run completes (rc 0, never 124) and the skip is loud down to the
# degraded summary row.
OCSF="$OCS/fifo"
mkdir -p "$OCSF/.config/openchamber"
mkfifo "$OCSF/.config/openchamber/settings.json"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSF" yes nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'settings pin not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'is not a regular file' &&
    printf '%s' "$_ocs_out" | grep -qF 'no leftover bypass binaries found (settings pin not checked above)' &&
    printf '%s' "$_ocs_out" | grep -qF 'restart OpenChamber if it is running'; then
    pass "openchamber: a planted FIFO at the settings path skips loud, the run completes (#1000 S2)"
else
    fail "openchamber FIFO arm (rc=$_ocs_rc got: $_ocs_out) (#1000 S2)"
fi
# Symlink arm — a settings path symlinked to a real pin file: the link
# is NOT followed (the target carries the pin, the skip fires anyway).
OCSS="$OCS/symlink"
mkdir -p "$OCSS/.config/openchamber"
printf '"opencodeBinary": "x"\n' >"$OCSS/.config/openchamber/real.json"
ln -s real.json "$OCSS/.config/openchamber/settings.json"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSS" yes nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'settings pin not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'is a symlink (user-managed or planted)' &&
    ! printf '%s' "$_ocs_out" | grep -qF 'settings pin: "opencodeBinary" in'; then
    pass "openchamber: a symlink at the settings path skips loud, the target is not read (#1000 S2)"
else
    fail "openchamber symlink arm (rc=$_ocs_rc got: $_ocs_out) (#1000 S2)"
fi
# Regular-file control — the green flow is unchanged: the pin is
# listed, the (stubbed) consent declines, no skip row.
OCSR="$OCS/regular"
mkdir -p "$OCSR/.config/openchamber"
printf '"opencodeBinary": "x"\n' >"$OCSR/.config/openchamber/settings.json"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSR" ask nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'settings pin: "opencodeBinary" in' &&
    ! printf '%s' "$_ocs_out" | grep -qF 'settings pin not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'restart OpenChamber if it is running'; then
    pass "openchamber: a regular settings file with a pin is still detected and listed (#1000 S2 control)"
else
    fail "openchamber regular-file control (rc=$_ocs_rc got: $_ocs_out) (#1000 S2)"
fi
# Hostile-cwd planted getent (issue #1278, the #1205 arm shape): the
# tail's home resolution must never execute a cwd-planted getent. The
# drive runs FROM a scratch cwd whose bin/ carries a plain 755 getent
# with PATH="bin:$PATH" (a RELATIVE first element) — the gate refuses
# the non-verdict, the marker the plant would write stays absent, and
# the degraded skip arm renders (leftover scan skipped).
OCSH="$OCS/hostile"
mkdir -p "$OCSH/bin"
printf '#!/bin/sh\n: >"%s/ocs1278-marker"\n' "$OCS" >"$OCSH/bin/getent"
chmod 755 "$OCSH/bin/getent"
_ocs_rc=0
_ocs_out="$(cd "$OCSH" && timeout 10 sh -c '
    PATH="bin:$PATH"
    export PATH
    ui_error() { echo "error: $*" >&2; }
    ui_info() { :; }
    ui_success() { echo "success: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_confirm() { return 1; }
    oc_bypass_bin() { [ -f "$1" ] && [ "$OCS_BYPASS" = 1 ]; }
    OCS_BYPASS=0
    OC_YES=false
    OCS_HOME="$1"
    export OCS_HOME
    _oc_duser=ocsdev
    eval "$2"
' sh "$OCSH" "$_ocs_tail" 2>&1)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'could not resolve the home' &&
    printf '%s' "$_ocs_out" | grep -qF 'leftover scan skipped' &&
    [ ! -e "$OCS/ocs1278-marker" ]; then
    pass "openchamber: hostile-cwd planted getent — gate refuses the non-verdict, marker never written (#1278)"
else
    fail "openchamber hostile-cwd arm (rc=$_ocs_rc marker=$([ -e "$OCS/ocs1278-marker" ] && echo present || echo absent) got: $_ocs_out) (#1278)"
fi
check_live "openchamber home resolution gates getent health before the by-name exec (#1278)" \
    "$OCCORE" -qF '/*) [ -x "$_oc_ge_bin" ] && _oc_ge_ok=1 ;;'
# Absent-file control — no settings file stays the silent no-pin case
# with the original summary row.
OCSA="$OCS/absent"
mkdir -p "$OCSA/.config/openchamber"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSA" yes nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'no leftover bypass files found' &&
    ! printf '%s' "$_ocs_out" | grep -qF 'settings pin not checked'; then
    pass "openchamber: an absent settings file stays the silent no-pin case (#1000 S2 control)"
else
    fail "openchamber absent-file control (rc=$_ocs_rc got: $_ocs_out) (#1000 S2)"
fi
# Recheck arm — the issue's second grep site: binaries present, the
# consent answered --yes, the FIFO sits at the settings path. The
# binaries are removed (real regular files now, #1175 W7), the
# post-consent recheck skips instead of hanging (pre-fix this leg
# blocked forever at the recheck grep).
OCSW="$OCS/recheck"
mkdir -p "$OCSW/.config/openchamber" "$OCSW/.opencode/bin"
mkfifo "$OCSW/.config/openchamber/settings.json"
printf 'bypass\n' >"$OCSW/.opencode/bin/opencode"
printf 'bypass\n' >"$OCSW/.opencode/bin/opencode2"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSW" yes bypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'success: bypass binaries removed' &&
    printf '%s' "$_ocs_out" | grep -qF 'settings pin not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'restart OpenChamber if it is running'; then
    pass "openchamber: the post-consent recheck skips a planted FIFO instead of hanging (#1000 S2)"
else
    fail "openchamber recheck arm (rc=$_ocs_rc got: $_ocs_out) (#1000 S2)"
fi
# Survivor arm (#1175 W7): a failing rm (stubbed rc 1 — any real cause:
# the old directory plant, permissions) must not print the success row
# over the surviving plant. The post-removal recheck re-asks the
# classification, the survivor names itself in the error row and the
# run exits 1 (the settings failure arm's rc shape).
OCSX="$OCS/survivor"
mkdir -p "$OCSX/.opencode/bin"
printf 'plant\n' >"$OCSX/.opencode/bin/opencode"
printf 'plant\n' >"$OCSX/.opencode/bin/opencode2"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSX" yes bypass rmfail)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 1 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'error: bypass binaries survived removal' &&
    ! printf '%s' "$_ocs_out" | grep -qF 'success: bypass binaries removed'; then
    pass "openchamber: a surviving plant fails the run, no success row overclaim (#1175 W7)"
else
    fail "openchamber survivor arm (rc=$_ocs_rc got: $_ocs_out) (#1175 W7)"
fi
# Bin-FIFO arm (#1251 a B1): a non-regular plant at the bin name is not
# a bypass binary, but the old flow dropped it silently — the none-found
# row rendered over the surviving plant. The scan names it now (the
# settings-side loud-skip idiom) and the none-found arm carries the
# not-checked parenthetical instead of the bare row.
OCSBF="$OCS/binfifo"
mkdir -p "$OCSBF/.opencode/bin"
mkfifo "$OCSBF/.opencode/bin/opencode"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSBF" yes nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF 'warn: bin path not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'is not a regular file' &&
    printf '%s' "$_ocs_out" | grep -qF 'no leftover bypass binaries found (non-regular bin paths not checked above)' &&
    ! printf '%s' "$_ocs_out" | grep -qF 'no leftover bypass files found' &&
    printf '%s' "$_ocs_out" | grep -qF 'restart OpenChamber if it is running'; then
    pass "openchamber: a non-regular bin plant skips loud, no bare none-found row overclaim (#1251 a B1)"
else
    fail "openchamber bin-FIFO arm (rc=$_ocs_rc got: $_ocs_out) (#1251 a B1)"
fi
# Kit-tail symlink arm (#1251 b A1): the classifier rejects the F3-exempt
# kit-wrapper symlink for a SECOND, disjoint cause (the suffix case), and
# that shape IS a regular file — the scan arm must test non-regularity
# itself, never infer it from the classifier's verdict. The drive plants
# a checkout-tail symlink (the #968 W10/#972 a C1 stand-in shape) and
# expects silence: no warn row, the bare none-found row, the hint.
OCSK="$OCS/kitlink"
mkdir -p "$OCSK/.opencode/bin" "$OCSK/checkout/opencode-permissions-kit/bin"
printf '#!/bin/sh\nexit 0\n' >"$OCSK/checkout/opencode-permissions-kit/bin/opencode-as-opencode"
ln -s "$OCSK/checkout/opencode-permissions-kit/bin/opencode-as-opencode" \
    "$OCSK/.opencode/bin/opencode"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSK" yes nobypass)" || _ocs_rc=$?
if [ "$_ocs_rc" -eq 0 ] &&
    ! printf '%s' "$_ocs_out" | grep -qF 'warn: bin path not checked' &&
    printf '%s' "$_ocs_out" | grep -qF 'no leftover bypass files found' &&
    printf '%s' "$_ocs_out" | grep -qF 'restart OpenChamber if it is running'; then
    pass "openchamber: an F3-exempt kit symlink at the bin name stays silent (#1251 b A1)"
else
    fail "openchamber kit-link arm (rc=$_ocs_rc got: $_ocs_out) (#1251 b A1)"
fi
# ESC-home drive (#1263, the #1070/#921 idiom): a control-byte home from
# the passwd stub renders scrubbed on every row that names it — the raw
# bytes must not re-materialize at the terminal (the #842 transcript-
# forgery family). The bin-FIFO arm carries the home in its warn row;
# the drive joins the FIFO/kit-link arms above (the test-install-core.sh
# ho?st shape is the reference).
OCSE="$OCS/ho$(printf '\033')st"
mkdir -p "$OCSE/.opencode/bin"
mkfifo "$OCSE/.opencode/bin/opencode"
_ocs_rc=0
_ocs_out="$(_ocs_drv "$OCSE" yes nobypass)" || _ocs_rc=$?
OCSED="$OCS/ho?st"
if [ "$_ocs_rc" -eq 0 ] &&
    printf '%s' "$_ocs_out" | grep -qF "warn: bin path not checked: $OCSED/.opencode/bin/opencode is not a regular file" &&
    ! printf '%s' "$_ocs_out" | grep -q "$(printf '\033')"; then
    pass "openchamber: an ESC-byte home renders scrubbed on the bin warn row (#1263)"
else
    fail "openchamber ESC-home drive broken (rc=$_ocs_rc got: $_ocs_out) (#1263)"
fi

# unknown flag for openchamber-secure aborts before elevation (runs as
# non-root with the fake sudo, so the flag check fires first). Direct
# call: run_kit swallows stderr, the ui_error row renders on stdout
# (#978 — the fallback mirrors ui.sh's channels).
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" openchamber-secure --bogus 2>&1 || true)"
case "$errout" in
    *"unknown flag"*)
        pass "openchamber-secure rejects unknown flags"
        ;;
    *)
        fail "openchamber-secure rejects unknown flags (got: $errout)"
        ;;
esac

# --- #415 wave-1 extraction wiring: resolver loud abort + pairing guard ----------
# A damaged library (openchamber-core.sh missing) must refuse loud,
# never fall through to "not found" + rc 0 semantics (bin/opk sets no
# set -e); a version-skewed lib (file present, function missing) hits
# the pairing guard with its own cause. Same shape as the #415
# handover wiring block above.
OC_NOLIB="$WORK/oc-nolib"
mkdir -p "$OC_NOLIB/bin" "$OC_NOLIB/sh"
cp "$BIN/opk" "$OC_NOLIB/bin/opk"
_no_rc=0
_no_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$OC_NOLIB/bin/opk" openchamber-secure --yes 2>&1)" || _no_rc=$?
if [ "$_no_rc" -ne 0 ] &&
    printf '%s' "$_no_out" | grep -qF "openchamber-core.sh not found"; then
    pass "resolver: a missing openchamber-core.sh refuses loud (#447, #165 class)"
else
    fail "resolver: a missing openchamber-core.sh must refuse loud (rc=$_no_rc got: $_no_out) (#447)"
fi
printf '# stub lib without the function\n' >"$OC_NOLIB/sh/openchamber-core.sh"
_sk_rc=0
_sk_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$OC_NOLIB/bin/opk" openchamber-secure --yes 2>&1)" || _sk_rc=$?
if [ "$_sk_rc" -ne 0 ] &&
    printf '%s' "$_sk_out" | grep -qF "version-skewed"; then
    pass "pairing guard: a function-less lib refuses with its own cause (#447)"
else
    fail "pairing guard: a function-less lib must refuse with its own cause (rc=$_sk_rc got: $_sk_out) (#447)"
fi

# --- #825 W2/W3: ddev-hosts + wsl arms carry the pairing guard ------------
# The ddev-hosts arm sourced its lib behind a file-exists check only: a
# version-skewed lib (file present, functions missing) degraded the
# check arm into the FALSE-GREEN "already in" list (the not-found
# command substitution is empty) and the add arm into bare not-found
# fall-out; the wsl arm degraded browser_bridge_is_wsl into the
# misleading "not WSL" message on a real WSL host. Both refuse loud
# like the openchamber/git-heal/git-protection/handover sibling arms
# now. The two ddev guards get their own stub leg each (the pin must
# discriminate the arm's OWN guard, not fire on the sibling's).
DH_NOLIB="$WORK/dh-nolib"
mkdir -p "$DH_NOLIB/bin" "$DH_NOLIB/sh"
cp "$BIN/opk" "$DH_NOLIB/bin/opk"
printf 'ddev_hosts_add() { :; }\n' >"$DH_NOLIB/sh/ddev-hosts.sh"
_dhc_rc=0
_dhc_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$DH_NOLIB/bin/opk" ddev-hosts-check "$WORK" 2>&1)" || _dhc_rc=$?
if [ "$_dhc_rc" -ne 0 ] &&
    printf '%s' "$_dhc_out" | grep -qF "ddev_hosts_missing missing"; then
    pass "pairing guard: ddev-hosts-check refuses on a missing ddev_hosts_missing (#825 W2)"
else
    fail "pairing guard: ddev-hosts-check must refuse its own cause (rc=$_dhc_rc got: $_dhc_out) (#825 W2)"
fi
printf 'ddev_hosts_missing() { :; }\n' >"$DH_NOLIB/sh/ddev-hosts.sh"
_dha_rc=0
_dha_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$DH_NOLIB/bin/opk" ddev-hosts-add "$WORK" 2>&1)" || _dha_rc=$?
if [ "$_dha_rc" -ne 0 ] &&
    printf '%s' "$_dha_out" | grep -qF "ddev_hosts_add missing"; then
    pass "pairing guard: ddev-hosts-add refuses on a missing ddev_hosts_add (#825 W2)"
else
    fail "pairing guard: ddev-hosts-add must refuse its own cause (rc=$_dha_rc got: $_dha_out) (#825 W2)"
fi
# wsl arm: the guard fires BEFORE the sudo re-exec (the sibling arm
# shape), so the non-root suite path reaches it. The refusal names the
# skewed lib — never the misleading "not WSL" the missing call used to
# degrade into (#825 W3).
WSL_NOLIB="$WORK/wsl-nolib"
mkdir -p "$WSL_NOLIB/bin" "$WSL_NOLIB/sh"
cp "$BIN/opk" "$WSL_NOLIB/bin/opk"
printf '# stub lib without the function\n' >"$WSL_NOLIB/sh/wsl-browser-bridge.sh"
_wsl_rc=0
_wsl_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$WSL_NOLIB/bin/opk" wsl-add-opencode-1-fix 2>&1)" || _wsl_rc=$?
if [ "$_wsl_rc" -ne 0 ] &&
    printf '%s' "$_wsl_out" | grep -qF "version-skewed" &&
    ! printf '%s' "$_wsl_out" | grep -qF "not WSL"; then
    pass "pairing guard: the wsl arm refuses its skewed lib before the sudo hop (#825 W3)"
else
    fail "pairing guard: the wsl arm must refuse its own cause, not 'not WSL' (rc=$_wsl_rc got: $_wsl_out) (#825 W3)"
fi
# B3 leg: a partial lib that defines the is_wsl + deploy_tree heads but
# lacks the writer — the loop guard must refuse naming the missing
# writer (proving the loop REACHES its third check), before the sudo
# hop (the old single-function guard passed here and the arm fell into
# bare not-found fall-out with a false "nothing was changed" detail).
printf 'browser_bridge_is_wsl() { return 1; }\nbrowser_bridge_deploy_tree() { :; }\n' >"$WSL_NOLIB/sh/wsl-browser-bridge.sh"
_wsl2_rc=0
_wsl2_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$WSL_NOLIB/bin/opk" wsl-add-opencode-1-fix 2>&1)" || _wsl2_rc=$?
if [ "$_wsl2_rc" -ne 0 ] &&
    printf '%s' "$_wsl2_out" | grep -qF "browser_bridge_write_conf missing"; then
    pass "pairing guard: a partial wsl lib refuses naming the missing writer (#866 a B3)"
else
    fail "pairing guard: partial wsl lib must refuse its own cause (rc=$_wsl2_rc got: $_wsl2_out) (#866 a B3)"
fi
# B1: the root exec path's sudo child guards its own sourcing — a lib
# swapped between the parent's pairing guard and the child's source
# refuses with its cause instead of a bare not-found rc 127. Source
# pin: the child only diverges from the parent on a mid-run file
# change, which a unit suite cannot race; the construct is the
# deliverable (LOW-severity budget, agent/conventions.md "Pin-cost
# budget").
check_live "ddev-hosts root exec child guards its own sourcing (#866 a B1)" "$KIT" \
    -qF 'command -v "$2" >/dev/null 2>&1 || {'

# --- #927: the status/doctor exec arms carry the not-found guard -----------
# The two arms exec'd their management scripts unguarded: on a damaged
# library (the script missing) dash died with its raw "cannot open"
# failure and rc 2 -- which the documented verdict contract (0 green,
# 1 alerts, 2 warnings) reads as the tolerable "warnings" verdict on
# automation consumers like `opk status --short`. The guard every
# sibling exec arm carries refuses with the ui_error line and exit 1.
# The rc assert is EXACTLY 1: rc 2 is the unguarded regression this
# pin exists to catch, rc 0 would be a silent fall-through.
SD_NOLIB="$WORK/sd-nolib"
mkdir -p "$SD_NOLIB/bin" "$SD_NOLIB/management"
cp "$KIT" "$SD_NOLIB/bin/opk"
_st_rc=0
_st_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOLIB/bin/opk" status --short 2>&1)" || _st_rc=$?
if [ "$_st_rc" -eq 1 ] &&
    printf '%s' "$_st_out" | grep -qF "status.sh not found"; then
    pass "not-found guard: a missing status.sh refuses with exit 1, not rc 2 (#927)"
else
    fail "not-found guard: a missing status.sh must refuse exit 1 (rc=$_st_rc got: $_st_out) (#927)"
fi
_do_rc=0
_do_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOLIB/bin/opk" doctor "$WORK" 2>&1)" || _do_rc=$?
if [ "$_do_rc" -eq 1 ] &&
    printf '%s' "$_do_out" | grep -qF "doctor.sh not found"; then
    pass "not-found guard: a missing doctor.sh refuses with exit 1, not rc 2 (#927)"
else
    fail "not-found guard: a missing doctor.sh must refuse exit 1 (rc=$_do_rc got: $_do_out) (#927)"
fi
# #978 channel leg: the fallback ui_error mirrors sh/ui.sh's stdout —
# stderr discarded, the not-found row must still surface. A >&2
# regression on the fallback twin empties this capture (the pre-#978
# shape) while every combined capture above stays green through it.
_st_so="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOLIB/bin/opk" status --short 2>/dev/null)" || true
if printf '%s' "$_st_so" | grep -qF "status.sh not found"; then
    pass "fallback channel: the damaged-lib ui_error row renders on stdout (#978)"
else
    fail "fallback channel: the fallback ui_error must mirror ui.sh's stdout (got: $_st_so) (#978)"
fi

# --- #946: the readability twins (found-but-unreadable kit scripts) --------
# The #927 guards test existence only: an existing-but-unreadable kit
# script (the interrupted-deploy trigger -- a half-deploy leaving a file
# root-owned 0600) passes the guard and the raw interpreter failure
# leaks with rc 2 -- the same verdict collision #927 closed for the
# missing shape. Probed (pr-00944 round a, re-probed this wave under
# dash AND bash-as-sh): a failed source is a special-builtin fatality
# under dash (rc 2, "cannot open ... Permission denied"), rc 1 under
# bash-as-sh; a failed exec-of-script dies rc 2 under dash-as-sh (and
# rc 126 under a bash-as-sh /bin/sh, which opens the file itself --
# round b T5). The dispatcher
# now refuses with its own named message and exit 1. Root reads any
# mode bits (DAC bypass), so a mode-000 fixture cannot red on a root
# runner -- these behavioral arms skip as root, marked
# environment-dependent (learnings L4).
if [ "$(id -u)" != 0 ]; then
    # Exec arm (the status arm as the class representative; the doctor
    # twin is construct-pinned by the count pin below): mode-000
    # status.sh must refuse rc 1 with the readable-guard message.
    SD_UNREAD="$WORK/sd-unread"
    mkdir -p "$SD_UNREAD/bin" "$SD_UNREAD/management" "$SD_UNREAD/sh"
    cp "$KIT" "$SD_UNREAD/bin/opk"
    printf '# status stub\n' >"$SD_UNREAD/management/status.sh"
    chmod 000 "$SD_UNREAD/management/status.sh"
    _sr_rc=0
    _sr_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_UNREAD/bin/opk" status --short 2>&1)" || _sr_rc=$?
    chmod 644 "$SD_UNREAD/management/status.sh"
    if [ "$_sr_rc" -eq 1 ] &&
        printf '%s' "$_sr_out" | grep -qF "exists but is not readable for this user"; then
        pass "readability guard: a mode-000 status.sh refuses with exit 1, not rc 2 (#946)"
    else
        fail "readability guard: a mode-000 status.sh must refuse exit 1 (rc=$_sr_rc got: $_sr_out) (#946)"
    fi

    # Resolver degradation (the ui.sh resolver): a mode-000 ui.sh must
    # engage the designed fallback stubs -- the dispatcher survives to
    # its own not-found guard (rc 1, our message) instead of dash's raw
    # special-builtin death (rc 2, "cannot open") at the source. The
    # "cannot open" absence leg is the raw-death discriminator.
    SD_NOUI="$WORK/sd-noui"
    mkdir -p "$SD_NOUI/bin" "$SD_NOUI/management" "$SD_NOUI/sh"
    cp "$KIT" "$SD_NOUI/bin/opk"
    printf '# ui stub\n' >"$SD_NOUI/sh/ui.sh"
    chmod 000 "$SD_NOUI/sh/ui.sh"
    _ru_rc=0
    _ru_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOUI/bin/opk" status --short 2>&1)" || _ru_rc=$?
    if [ "$_ru_rc" -eq 1 ] &&
        printf '%s' "$_ru_out" | grep -qF "not found" &&
        ! printf '%s' "$_ru_out" | grep -qF "cannot open"; then
        pass "resolver degradation: a mode-000 ui.sh engages the fallback stubs (#946)"
    else
        fail "resolver degradation: a mode-000 ui.sh must degrade to the fallback stubs (rc=$_ru_rc got: $_ru_out) (#946)"
    fi

    # Escape re-materialization (#953, the #925 D7 class at the fallback
    # renderers): the mode-000 fixture again, but the staged lib dir NAME
    # carries a literal backslash-n sequence -- the derived LIBDIR flows
    # into the fallback ui_error row ("... /management/status.sh not
    # found"). The old dash echo re-materialized the bytes into a forged
    # transcript row; the printf render showed them literally. Since the
    # #1097 a M1 display twin, the row renders the A4 STRIP of the value
    # (the backslash class is masked to '?' before any renderer — the
    # echo hazard is structurally gone at this rowset), so the pin
    # asserts the stripped spelling AND that no forged second line
    # appears: the hostile dir name must surface as one row with its
    # backslash shown as '?', never as a newline-split transcript.
    # SHELL-FLAVOR disclosure (L4): the old literal-bytes leg
    # discriminated under dash only; the stripped-spelling leg is
    # shell-independent.
    SD_ESC="$WORK/sd-esc\\n"
    mkdir -p "$SD_ESC/bin" "$SD_ESC/management" "$SD_ESC/sh"
    cp "$KIT" "$SD_ESC/bin/opk"
    printf '# ui stub\n' >"$SD_ESC/sh/ui.sh"
    chmod 000 "$SD_ESC/sh/ui.sh"
    _es_rc=0
    _es_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_ESC/bin/opk" status --short 2>&1)" || _es_rc=$?
    if [ "$_es_rc" -eq 1 ] &&
        printf '%s' "$_es_out" | grep -qF 'sd-esc?n/management/status.sh not found' &&
        ! printf '%s' "$_es_out" | grep -qF 'sd-esc\n/management/status.sh'; then
        pass "fallback render: a hostile dir name shows the A4 strip, no forged line (#953, #1097 a M1)"
    else
        fail "fallback render must strip the hostile dir name (rc=$_es_rc got: $_es_out) (#953, #1097 a M1)"
    fi

    # config.sh's fallback twin (#953): runs at TOP LEVEL below the
    # root guard (moved out by #1053 a Q4 — it has no mode-000
    # dependency and must not silently skip on root runners).

    # The path-sane resolver twin: mode-000 lib, no function needed --
    # --version must complete (rc 0) where the pre-fix dash death gave
    # rc 2 at the source. SHELL-FLAVOR disclosure (L4): under a
    # bash-as-sh /bin/sh the pre-fix failed dot was NON-fatal (rc 1,
    # execution continued) and this arm's rc-0 assert would stay green
    # with the guard deleted -- the arm discriminates under dash (the
    # special-builtin fatality) only. The git-heal arm discriminates
    # under BOTH shells (dash: rc-2 rc-leg; bash-as-sh: the pairing
    # guard fires rc 1 with a different message -- message leg). The
    # ui.sh arm -- like path-sane -- discriminates under dash only
    # (round b T4: under bash-as-sh the guard-deleted form still exits
    # 1 with the not-found substring in the shell's command-not-found
    # stderr, so all three legs stay green).
    printf '# path-sane stub\n' >"$SD_NOUI/sh/path-sane.sh"
    chmod 000 "$SD_NOUI/sh/path-sane.sh"
    _rv_rc=0
    _rv_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOUI/bin/opk" --version 2>&1)" || _rv_rc=$?
    if [ "$_rv_rc" -eq 0 ] && printf '%s' "$_rv_out" | grep -q "^opk "; then
        pass "resolver degradation: a mode-000 path-sane.sh keeps --version alive (#946)"
    else
        fail "resolver degradation: --version must survive a mode-000 path-sane.sh (rc=$_rv_rc got: $_rv_out) (#946)"
    fi

    # Source arm (the git-heal arm as the class representative): a
    # mode-000 core must hit the readability elif (rc 1 + message), not
    # dash's raw death before the pairing guard.
    printf '# git-heal stub\n' >"$SD_NOUI/sh/git-heal-core.sh"
    chmod 000 "$SD_NOUI/sh/git-heal-core.sh"
    _gh_rc=0
    _gh_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$SD_NOUI/bin/opk" git-heal status 2>&1)" || _gh_rc=$?
    if [ "$_gh_rc" -eq 1 ] &&
        printf '%s' "$_gh_out" | grep -qF "exists but is not readable for this user"; then
        pass "readability guard: a mode-000 git-heal-core.sh refuses with exit 1 (#946)"
    else
        fail "readability guard: a mode-000 git-heal-core.sh must refuse exit 1 (rc=$_gh_rc got: $_gh_out) (#946)"
    fi
fi
# --- #953: config.sh's fallback twin (top level, #1053 a Q4) -----------------
# The shipped fallback block extracted (live_src: comment-strip ridden)
# and sourced in a scratch sh -- ui_info and ui_error must each render a
# literal backslash-n operand as bytes, not as forged rows. #978: both
# legs capture STDOUT-only — the fallback mirrors sh/ui.sh's channels,
# so the ui_error leg doubles as the channel pin (a >&2 regression
# empties the capture and reds here). ROOT-INDEPENDENT by design (no
# mode-000 dependency), so this arm lives OUTSIDE the `id -u != 0` guard
# and runs on root runners too. SHELL-FLAVOR disclosure (L4):
# discriminates under dash (whose echo interprets the operand) only --
# under a bash-as-sh /bin/sh both spellings print the backslash
# literally and the arm stays green.
_c953="$(live_src "$CONFIG_SH" | sed -n '/^    ui_info() {/,/^    UI_GREEN=/p')"
if [ -n "$_c953" ]; then
    _c953_fb="$WORK/c-953-fb.sh"
    printf '%s\n' "$_c953" >"$_c953_fb"
    _c953_out="$(sh -c '. "$1"; ui_info "esc\\nme"' _ "$_c953_fb" 2>/dev/null)"
    _c953_eout="$(sh -c '. "$1"; ui_error "esc\\nme"' _ "$_c953_fb" 2>/dev/null)"
    if printf '%s' "$_c953_out" | grep -qF 'esc\nme' &&
        printf '%s' "$_c953_eout" | grep -qF 'esc\nme'; then
        pass "config.sh fallback renders a backslash operand literally (#953)"
    else
        fail "config.sh fallback must not re-materialize escapes (out=$_c953_out err=$_c953_eout) (#953)"
    fi
else
    fail "config.sh fallback block extractable (#953)"
fi
# Construct pins over the shipped dispatcher (root-independent): every
# readability guard the wave added, counted against the sanctioned
# sites -- positive joins `[ -r "` = 9 (ui.sh + path-sane resolvers;
# openchamber, ddev-hosts, wsl, git-heal, git-protection, handover
# source arms; the ddev-hosts worker pre-check), negated post-guard
# forms `[ ! -r "` = 2 (the status/doctor exec arms). A deletion of any
# single guard drops its count and reds.
_kr_pos="$(live_src "$KIT" | grep -c '\[ -r "' || true)"
_kr_neg="$(live_src "$KIT" | grep -c '\[ ! -r "' || true)"
if [ "$_kr_pos" -eq 9 ] && [ "$_kr_neg" -eq 2 ]; then
    pass "readability guards: all 11 dispatcher sites present (#946)"
else
    fail "readability guards: dispatcher site count drifted (pos=$_kr_pos want=9, neg=$_kr_neg want=2) (#946)"
fi
check "docs: cli.md names the found-but-unreadable refusal family (#946)" \
    grep -qF -- 'exists but is not readable for this user' "$CLI_MD"

# --- #1111: cli.md's channel-contract doctrine (decision record) -------------
# Docs-presence pins over the doctrine sentence the #1111 decision record
# landed in the channel-contract paragraph (raw un-ridden greps -- the
# canonical docs-pin shape; markdown sources stay exempt from the strip
# rider). Literals chosen against the doc's wrap: each fragment sits on
# ONE physical line of the paragraph, grep -cF = 1 each (probed before
# the gate run). Re-anchored after the round-a fix rewrapped the
# sentence (#1137 a Q1 Q2 Q3): the completed stderr roster (ui_ask and
# ui_menu prompts, the no-terminal abort row) is part of the pinned
# disclosure.
check "docs: cli.md states the channel doctrine, every ui_* severity helper on stdout (#1111)" \
    grep -qF -- 'severity helper renders on stdout by design' "$CLI_MD"
check "docs: cli.md names the doctrine stderr exception surface roster (#1111)" \
    grep -qF -- '(`ui_confirm`, `ui_ask`, `ui_menu`, the no-terminal abort row' "$CLI_MD"

# --- the ensure-shared walk-death note (repair-arm false-clean class) --------
# The heal's best-effort contract discloses its failure signal: a dead
# walk prints a named warn instead of exiting silently. Raw docs-pin
# shape; fragment verified single-line (grep -cF = 1) before the gate.
check "docs: cli.md discloses the ensure-shared walk-death note" \
    grep -qF -- 'prints a warn naming the path and' "$CLI_MD"

# --- round a G1: the fallback stub set covers every sourced core -------------
# A damaged ui.sh engages the six-stub fallback; the dispatcher's sourced
# cores then render through the stub set -- a helper missing from it died
# rc-127 mid-run (the exact leak family the wave closes; G1 found
# git-protection-core's ui_section/ui_kv family). Census: every ui_* name
# the six sourced cores call (comment-strip ridden, word-boundary call
# forms -- the cores CALL helpers, they never define them) must have a
# stub definition in bin/opk's fallback block. Deleting any stub reds.
_kg_missing=""
# The core set derives from bin/opk's OWN sh/*.sh literals (round b T1:
# a hardcoded list silently dropped a renamed or newly sourced core --
# empty extraction, zero iterations, vacuous green). The broad literal
# sweep catches the variable-assigned cores AND the dotted sources; the
# management/*.sh paths carry no sh/ prefix and fall out. A lib calling
# no ui_ helpers (path-sane, ddev-hosts, wsl-browser-bridge) extracts
# zero names and iterates zero times. sh/ui.sh is EXCLUDED as the stub
# SOURCE (its definitions are not calls-through-stubs); if ui.sh is
# renamed, the filter misses, ui.sh enters the census and reds with its
# definition-only names -- honest direction, though the fail message
# then mislabels ui.sh as an unstubbed core (round b B2 disclosure).
for _kgf in $(live_src "$KIT" | grep -oE 'sh/[a-z-]+\.sh' | LC_ALL=C sort -u |
    grep -v '^sh/ui.sh$'); do
    _kgc="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/${_kgf}"
    # B1 (round c): a literal whose file is absent must not iterate
    # vacuously -- the same empty-extraction disease the T1 comment
    # names for the hardcoded form. The guard fails the census loud.
    [ -f "$_kgc" ] || {
        fail "fallback stub census: censused lib missing on disk: $_kgf (B1)"
        continue
    }
    # UNQUOTED substitution: the names must word-split into individual
    # iterations (a quoted for-list makes the whole newline-joined list
    # ONE word, and GNU grep then treats the multi-line grep pattern as
    # alternative patterns -- reducing the census to its last sorted
    # name, probed: the ui_kv_warn stub deletion stayed green that way).
    # Safe splitting: the extraction yields bare ui_identifiers.
    for _kgu in $(live_src "$_kgc" | grep -oE '\bui_[a-z_]+\b' | LC_ALL=C sort -u); do
        [ -n "$_kgu" ] || continue
        live_src "$KIT" | grep -q "^[[:space:]]*${_kgu}()" ||
            _kg_missing="$_kg_missing $_kgu($_kgf)"
    done
done
if [ -z "$_kg_missing" ]; then
    pass "fallback stub census: every sourced core's ui_* calls are stubbed (G1)"
else
    fail "fallback stub census: unstubbed core ui_* helpers:$_kg_missing (G1)"
fi

# --- round a C1: config.sh carries the readability joins ---------------------
# config.sh's own header sanctions the non-root direct call, so its
# executor is the developer -- the candidate loops and the conf read
# carry the joins (9 lines: the ui.sh loop, the log.sh loop, the five
# sibling-lib loops -- fs-baseline, staged-write, sudoers-deploy,
# render-agent-config, path-sane --, the ddev-handover loop, and the
# install.conf gate).
# LINE counting is the explicit per-pin decision (all sites
# single-join lines, 1:1 verified). A deletion of any single join reds.
_cfg946_pos="$(live_src "$CONFIG_ENTRY" | grep -c '\[ -r "' || true)"
if [ "$_cfg946_pos" -eq 9 ]; then
    pass "readability joins: all 9 config.sh resolver sites present (#946 round a C1)"
else
    fail "readability joins: config.sh site count drifted (pos=$_cfg946_pos want=9) (#946 round a C1)"
fi

# (#370 a E3): the bypass-removal prompt defaults to n (the
# conventions' system-change default, agent/conventions.md
# "Interactive prompts"; under the old y default an unattended EOF
# followed the caller's default and REMOVED the files). Since #924 U3
# the fallback ui_confirm resolves a FAILED read (EOF) to the decline
# like its ui.sh twin (the prompt_yn #822 U8 rule) — the header below
# states the TRUE semantics and must not drift back to a claim that an
# unattended EOF follows the default. Comment-strip ridden: a
# commented-out call must not count.
# The prompt call moved to openchamber-core.sh with the #415 wave-1
# extraction; the fallback ui_confirm header pin below stays on $KIT
# (the fallback helper is dispatcher-level).
if live_src "$OCCORE" | grep -qF 'ui_confirm "Remove them now?" "n"'; then
    pass "bypass-removal prompt defaults to n (#370 a E3)"
else
    fail "bypass-removal prompt defaults to n (#370 a E3)"
fi
# #941 a C2: the n-default rationale's old mechanism claim ("the fallback
# confirm follows the caller's default") must stay swept — since #924 U3
# the fallback declines a FAILED read under any default; the comment now
# carries the past-tense form. Absence pin (un-ridden by design).
check_absent "openchamber-core: no pre-#924 EOF-mechanism claim survives (#941 a C2)" \
    "$OCCORE" -qF "follows the caller's default"
# wrap-robust (round a A5): join the extracted lines first -- the old
# single-line grep passed only because the phrase happened to wrap
# mid-comment in bin/opk; a benign reflow would have flipped the pin
# with no semantic change. The joined regex catches the claim in any
# spacing (and the hyphenated spelling).
if printf '%s' "$(sed -n '/^    ui_confirm() {/,/^    }/p' "$KIT" | tr '\n' ' ')" |
    grep -qE 'fails[[:space:]]*-?[[:space:]]*closed'; then
    fail "fallback ui_confirm header states true EOF semantics (#370 a E3)"
else
    pass "fallback ui_confirm header states true EOF semantics (#370 a E3)"
fi
# #825 U1 (the #818 round-f fold): the fallback twin strips \r like
# every closed sibling (ui.sh's ui_confirm/ui_ask/ui_menu, prompt_yn,
# update.sh's confirm) — an icrnl-off CRLF terminal's y\r must match
# the y arm instead of falling to the default. Source pin over the
# fallback block: the fallback reads /dev/tty only (no stdin fallback),
# and the suite owns no terminal — a behavioral probe would blow the
# LOW-severity pin budget (agent/conventions.md "Pin-cost budget").
if live_src "$KIT" | sed -n '/^    ui_confirm() {/,/^    }/p' | grep -qF "tr -d '\\r'"; then
    pass "fallback ui_confirm strips CR like its ui.sh twin (#825 U1)"
else
    fail "fallback ui_confirm lost the CR strip (#825 U1)"
fi

# unknown command fails with exit 1
if run_kit frobnicate >/dev/null 2>&1; then
    fail "unknown command exits non-zero"
else
    pass "unknown command exits non-zero"
fi

# no command fails with exit 1
if run_kit >/dev/null 2>&1; then
    fail "no command exits non-zero"
else
    pass "no command exits non-zero"
fi

# missing script -> clear error, non-zero
rm "${LIB:?}/management/update.sh"
if run_kit update >/dev/null 2>&1; then
    fail "missing script exits non-zero"
else
    pass "missing script exits non-zero"
fi
errout="$("$BIN/opk" update 2>&1 || true)"
case "$errout" in
    *"not found"*)
        pass "missing script names the problem"
        ;;
    *)
        fail "missing script names the problem (got: $errout)"
        ;;
esac

# --- handover: generic ownership switch ------------------------------------
# Validation and --dry-run must work unprivileged and BEFORE any sudo hop.
mkdir -p "$WORK/ho-tree/sub"
: >"$WORK/ho-tree/sub/file"

# no / too few arguments -> usage error
if run_kit handover >/dev/null 2>&1; then
    fail "handover without args exits non-zero"
else
    pass "handover without args exits non-zero"
fi
if run_kit handover me >/dev/null 2>&1; then
    fail "handover without a path exits non-zero"
else
    pass "handover without a path exits non-zero"
fi

# #377 O1 (review #370 a O1): the handover operand gate carries the
# completed /var families (both the exact root and the subpath arm per
# family — presence pin over the system-path case block; the set-level
# writer-parity tripwire lives in test-project-paths.sh).
_ho377_block=$(sed -n '/case "\$_ho_np" in/,/hand over project trees/p' "$HOCORE")
_ho377_n=0
for _ho377_fam in /var/backups /var/opt /var/crash /var/local /var/lock /var/account /var/games /var/run /var/yp; do
    printf '%s\n' "$_ho377_block" | grep -qF "$_ho377_fam |" &&
        printf '%s\n' "$_ho377_block" | grep -qF "$_ho377_fam/*" &&
        _ho377_n=$((_ho377_n + 1))
done
if [ "$_ho377_n" -eq 9 ]; then
    pass "handover gate: all nine completed /var families blocked (#377 O1, pr-00429 a A1)"
else
    fail "handover gate: only $_ho377_n/9 new /var families present (#377 O1, pr-00429 a A1)"
fi

# (#370 a E2): --dry-run is NOT an operand — `handover me --dry-run`
# (a forgotten path) passed the arity gate ($#=2) and every consumer
# loop skipped the flag: silent rc 0, nothing printed, a forgotten path
# read as a clean dry run. Refuse loudly instead.
_e2_rc=0
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me --dry-run 2>&1)" || _e2_rc=$?
if [ "$_e2_rc" -ne 0 ] &&
    printf '%s' "$errout" | grep -qF "need at least one path"; then
    pass "handover me --dry-run without a path refused (#370 a E2)"
else
    fail "handover me --dry-run without a path refused (rc=$_e2_rc got: $errout) (#370 a E2)"
fi

# b A1 (PR #785 round b): the conf extraction strips quotes — a
# hand-quoted DEFAULT_USER would otherwise die at the id-gate on the
# quoted name (loud refusal, the same class the wave fixed at doctor
# and the git-heal/git-protection helpers). A real path is required:
# the arity gate refuses the pathless form BEFORE the conf is ever
# read — this pin's first cut (pathless, like the #370 a E2 pin beside
# it) never reached _ho_getconf and its sabotage cycle caught it.
printf 'DEFAULT_USER="%s"\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -un)" "$(id -gn)" >"$WORK/install-quoted.conf"
mkdir -p "$WORK/ho-quoted-tree"
_qrc=0
out="$(OPK_INSTALL_CONF="$WORK/install-quoted.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-quoted-tree" 2>&1)" || _qrc=$?
if [ "$_qrc" -eq 0 ] && ! printf '%s' "$out" | grep -qF "user '"; then
    pass "handover: a quoted conf value reads back stripped (#785 b A1)"
else
    fail "handover: quoted conf died at the id-gate (rc=$_qrc got: $out) (#785 b A1)"
fi

# #892 (site 1): a flag-shaped user value steers the id probe — GNU
# `id -u -n` self-passes with the CALLER's identity, so the pre-fix
# dry run exited 0 printing the plan. The shared gate is arm-aware,
# per each key's sibling contract (the real host id discriminates:
# no stub needed):
# - the `me` arm (DEFAULT_USER, no canonical literal) refuses;
# - the `opencode` arm (OPENCODE_USER) falls back to the canonical
#   literal, loudly — the ddev-as-opencode / DOCTOR_USER contract.
printf 'DEFAULT_USER=-n\nOPENCODE_USER=%s\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/install-flag.conf"
mkdir -p "$WORK/ho-flag-tree"
_frc=0
out="$(OPK_INSTALL_CONF="$WORK/install-flag.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-flag-tree" 2>&1)" || _frc=$?
if [ "$_frc" -ne 0 ] &&
    printf '%s' "$out" | grep -qF "invalid DEFAULT_USER value in install.conf ('-n')"; then
    pass "handover me: a flag-shaped DEFAULT_USER refuses before the id probe (#892)"
else
    fail "handover me: flag-shaped DEFAULT_USER not refused (rc=$_frc got: $out) (#892)"
fi
printf 'DEFAULT_USER=%s\nOPENCODE_USER=-n\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/install-flag-oc.conf"
_ofrc=0
out="$(OPK_INSTALL_CONF="$WORK/install-flag-oc.conf" "$BIN/opk" handover opencode --dry-run "$WORK/ho-flag-tree" 2>&1)" || _ofrc=$?
# Env-robust asserts only: whether the run then proceeds (opencode user
# exists — kit dev hosts) or refuses ("does not exist" — bare runners)
# depends on the host; the WARN fallback row and the never-steered plan
# hold in BOTH environments.
if printf '%s' "$out" | grep -qF "invalid OPENCODE_USER value in install.conf ('-n') — falling back to 'opencode'" &&
    ! printf '%s' "$out" | grep -qF -- "-n:" &&
    ! printf '%s' "$out" | grep -qF "invalid DEFAULT_USER value"; then
    pass "handover opencode: a flag-shaped OPENCODE_USER falls back to the canonical literal, loudly (#892)"
else
    fail "handover opencode: flag-shaped OPENCODE_USER fallback broken (rc=$_ofrc got: $out) (#892)"
fi

# --- #932 D3/G3: the group side of the same parity -------------------------
# The group feeds the chown walks; it used to carry the empty-only
# refusal. Now: shape gate (canonical fallback, sanitized WARN), the
# LIVE primary group of the agent user wins over a stale conf entry
# (heal-index-head's #818 a G1 shape), and an unresolvable group is the
# one-line refusal — never the per-entry chown failures. The dry-run
# plan prints the resolved user:group (the observable):
#   stale conf group (valid shape): live wins, the plan shows the live
#   group, the conf value never surfaces;
#   garbage conf group: the WARN fires, the plan still shows the live
#   group;
#   unresolvable agent user + nonexistent conf group: the one-line
#   refusal (deterministic on every host — both names exist nowhere).
mkdir -p "$WORK/ho-stale-tree" "$WORK/ho-garbage-tree" "$WORK/ho-grp-refuse-tree"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=zzz-stale-grp\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -un)" >"$WORK/install-grp-stale.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=%s\nOPENCODE_GROUP=devs # shared\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -un)" >"$WORK/install-grp-garbage.conf"
printf 'DEFAULT_USER=%s\nOPENCODE_USER=zzz-932-nobody\nOPENCODE_GROUP=zzz-stale-grp\nVERSION=9.9.9\n' \
    "$(id -un)" >"$WORK/install-grp-refuse.conf"
_g932rc=0
out="$(OPK_INSTALL_CONF="$WORK/install-grp-stale.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-stale-tree" 2>&1)" || _g932rc=$?
if [ "$_g932rc" -eq 0 ] &&
    printf '%s' "$out" | grep -qF -- "-> $(id -un):$(id -gn)" &&
    ! printf '%s' "$out" | grep -qF 'zzz-stale-grp'; then
    pass "handover: a stale conf group loses to the agent's LIVE primary group (#932 G3)"
else
    fail "handover: stale-group live-wins broken (rc=$_g932rc got: $out) (#932 G3)"
fi
_g932rc=0
out="$(OPK_INSTALL_CONF="$WORK/install-grp-garbage.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-garbage-tree" 2>&1)" || _g932rc=$?
# The negative leg keys on the RAW garbage bytes ('devs # shared'): a
# deleted or non-bouncing gate prints them inside the plan line, while
# the WARN row only ever carries the SANITIZED form ('devs???shared') —
# the pair discriminates both the deletion and the echo-only half-fix.
if [ "$_g932rc" -eq 0 ] &&
    printf '%s' "$out" | grep -qF 'WARN: invalid OPENCODE_GROUP value in install.conf' &&
    printf '%s' "$out" | grep -qF -- "-> $(id -un):$(id -gn)" &&
    ! printf '%s' "$out" | grep -qF 'devs # shared'; then
    pass "handover: a garbage conf group falls back loud, the plan stays live-grouped (#932 D3)"
else
    fail "handover: garbage-group fallback broken (rc=$_g932rc got: $out) (#932 D3)"
fi
_g932rc=0
out="$(OPK_INSTALL_CONF="$WORK/install-grp-refuse.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-grp-refuse-tree" 2>&1)" || _g932rc=$?
if [ "$_g932rc" -ne 0 ] &&
    printf '%s' "$out" | grep -qF "group 'zzz-stale-grp' does not exist" &&
    ! printf '%s' "$out" | grep -qF "would hand over"; then
    pass "handover: an unresolvable group is the one-line refusal, not per-entry failures (#932 D3)"
else
    fail "handover: group existence refusal broken (rc=$_g932rc got: $out) (#932 D3)"
fi

# Hostile-cwd planted getent (issue #1278, the #1205 arm shape): the
# group-existence check must never be answered by a cwd-planted getent
# (a planted rc 0 would defeat the refusal and let the handover flow
# toward chown with an unverified group). The drive reuses the refuse
# conf (unresolvable agent user -> the check's else arm) and runs the
# dispatcher FROM a scratch cwd whose bin/ carries a plain 755 getent
# with PATH="bin:$PATH" (a RELATIVE first element — the hostile shape;
# the dispatcher's remaining tools still resolve through the inherited
# tail). The gate refuses fail-closed with the named cause; the marker
# the plant would write stays absent.
mkdir -p "$WORK/ho1278/hostile/bin" "$WORK/ho1278/tree"
printf '#!/bin/sh\n: >"%s/ho1278-marker"\n' "$WORK" >"$WORK/ho1278/hostile/bin/getent"
chmod 755 "$WORK/ho1278/hostile/bin/getent"
_ho1278_rc=0
out="$(cd "$WORK/ho1278/hostile" &&
    PATH="bin:$PATH" OPK_INSTALL_CONF="$WORK/install-grp-refuse.conf" \
        "$BIN/opk" handover me --dry-run "$WORK/ho1278/tree" 2>&1)" || _ho1278_rc=$?
if [ "$_ho1278_rc" -eq 1 ] &&
    printf '%s' "$out" | grep -qF 'getent is required but not installed or not executable' &&
    [ ! -e "$WORK/ho1278-marker" ]; then
    pass "handover: hostile-cwd planted getent — gate refuses fail-closed, marker never written (#1278)"
else
    fail "handover hostile-cwd arm (rc=$_ho1278_rc marker=$([ -e "$WORK/ho1278-marker" ] && echo present || echo absent) got: $out) (#1278)"
fi
check_live "handover group gate refuses fail-closed on an unusable getent (#1278)" \
    "$HOCORE" -qF '/*) [ -x "$_ho_ge_bin" ] && _ho_ge_ok=1 ;;'
check_live "handover dev-home twin gates getent health before the by-name exec (#1278)" \
    "$HOCORE" -qF '/*) [ -x "$_ho_dge_bin" ] && _ho_dge_ok=1 ;;'

# Round a A5, sharpened round b (#932 b C1/C2), comment corrected round
# c (#932 c E1/E2): the me-mode agent-name gate warns loud (the
# sourced-fallback gates' contract). A garbage conf agent user in `me`
# mode: the WARN fires (the value steers which group the live probe
# resolves), the probe falls back to the canonical literal. The WARN
# presence is the deletion discriminator. No plan leg discriminates
# HOST-ROBUSTLY: with the gate deleted, `id -gn "-n"` self-resolves to
# the caller's group — byte-identical to the gated run's plan wherever
# the opencode user is absent or shares the caller's group (this host's
# shape), so a plan pin would be non-discriminating there (the round-a
# `-n:` exclusion additionally false-failed on account names ending in
# `-n` — the L4 environment-dependence class). No rc assert: rc is 0 in
# every host shape — the conf group (the caller's live group) passes
# the existence check even where the opencode user is absent; the WARN
# row holds in all shapes.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=-n\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/install-flag-ag.conf"
_a5rc=0
out="$(OPK_INSTALL_CONF="$WORK/install-flag-ag.conf" "$BIN/opk" handover me --dry-run "$WORK/ho-flag-tree" 2>&1)" || _a5rc=$?
if printf '%s' "$out" | grep -qF "the group probe falls back to 'opencode'" &&
    printf '%s' "$out" | grep -qF "invalid OPENCODE_USER value in install.conf ('-n')"; then
    pass "handover me: a garbage conf agent user warns at the group probe (#932 a A5, b C1/C2)"
else
    fail "handover me: agent-name gate silent (rc=$_a5rc got: $out) (#932 a A5, b C1/C2)"
fi

# unknown target -> usage error naming the choices (hermetic: explicit
# install.conf — CI runners have no /etc/opencode-permissions-kit)
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover nobody "$WORK/ho-tree" 2>&1 || true)"
case "$errout" in
    *"me or opencode"*)
        pass "handover rejects unknown target"
        ;;
    *)
        fail "handover rejects unknown target (got: $errout)"
        ;;
esac

# nonexistent path -> error
if run_kit handover me "$WORK/does-not-exist" >/dev/null 2>&1; then
    fail "handover rejects nonexistent paths"
else
    pass "handover rejects nonexistent paths"
fi

# system roots, their SUBPATHS, and whole home directories are refused
# (0.0.39b S2: /etc/apache2 used to pass the exact-match blocklist)
for _bad in / /usr /etc /var "/home/$(id -un)" /etc/apache2 /usr/local/foo /var/log /var/lib/docker; do
    errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$_bad" 2>&1 || true)"
    case "$errout" in
        *"refusing"*)
            pass "handover refuses $_bad"
            ;;
        *)
            fail "handover refuses $_bad (got: $errout)"
            ;;
    esac
done

# slash-terminated operands are refused (0.0.44a V2): [ -L "x/" ] is FALSE
# while the recursive handover walks and find x/ both act on the link's
# target — the symlink gate cannot see through trailing slashes, so the
# operand FORMS are refused at validation (x/, x//, x/., link/ alike).
for _slashed in "$WORK/ho-tree/sub/" "$WORK/ho-tree//" "$WORK/ho-tree/."; do
    errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$_slashed" 2>&1 || true)"
    case "$errout" in
        *"slash/dotdot path form"*)
            pass "handover refuses slash form $_slashed"
            ;;
        *)
            fail "handover refuses slash form $_slashed (got: $errout)"
            ;;
    esac
done
# mid single-dot form (0.0.45c S7): "x/./y" passed the filter while
# [ -L "x/./y" ] is blind to a symlinked INTERMEDIATE component — the
# handover would run through the link instead of refusing it.
for _middot in "$WORK/ho-tree/./sub" "$WORK/ho-tree/sub/./file"; do
    errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$_middot" 2>&1 || true)"
    case "$errout" in
        *"slash/dotdot path form"*)
            pass "handover refuses mid-dot form $_middot (S7)"
            ;;
        *)
            fail "handover refuses mid-dot form $_middot (S7, got: $errout)"
            ;;
    esac
done
# dotdot forms resolve through a link to its target's PARENT (0.0.44b
# W3): [ -L "x/.." ] is false and realpath follows the link — the same
# gate-blind class as trailing slashes.
ln -s "$WORK/ho-tree" "$WORK/ho-link"
for _dotdot in "$WORK/ho-link/.." "$WORK/ho-tree/sub/../../ho-tree" "$WORK/ho-tree/sub/../sub"; do
    errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$_dotdot" 2>&1 || true)"
    case "$errout" in
        *"slash/dotdot path form"*)
            pass "handover refuses dotdot form $_dotdot (W3)"
            ;;
        *)
            fail "handover refuses dotdot form $_dotdot (W3, got: $errout)"
            ;;
    esac
done
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$WORK/ho-link/" 2>&1 || true)"
case "$errout" in
    *"slash/dotdot path form"*)
        pass "handover refuses symlink-with-slash before any gate"
        ;;
    *)
        fail "handover refuses symlink-with-slash before any gate (got: $errout)"
        ;;
esac

# dash-leading operands are refused with the ./ hint (#962 D6): the
# bare dash form matched none of the slash/dotdot forms above, but the
# raw spelling dies inside argv parsing — realpath -m reads "-x" as an
# option and the workers' find parses it as a predicate, so every act
# failed with no message naming the spelling as the cause. The ./
# prefix is the working shape — the positive control drives it against
# a real dash-named dir from a scratch cwd.
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me -x 2>&1 || true)"
case "$errout" in
    *"starts with a dash"*" './-x'"*)
        pass "handover refuses dash-leading operand with the ./ hint (D6)"
        ;;
    *)
        fail "handover dash-leading operand not refused with hint (got: $errout)"
        ;;
esac
mkdir -p "$WORK/-x"
_dash_out="$(cd "$WORK" && OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me ./-x --dry-run 2>&1 || true)"
case "$_dash_out" in
    *"would hand over: ./-x "*)
        pass "handover accepts the ./-x spelling the hint names (D6)"
        ;;
    *)
        fail "handover ./-x spelling did not plan (got: $_dash_out)"
        ;;
esac

# --dry-run: plan only, no changes, no sudo, exit 0
rm -f "${WORK:?}/sudo-marker"
_hd_rc=0
out="$(run_kit handover me "$WORK/ho-tree" --dry-run)" || _hd_rc=$?
assert_eq "handover --dry-run exits 0" "0" "$_hd_rc"
case "$out" in
    *"would hand over: $WORK/ho-tree -> $(id -un):$(id -gn)"*)
        pass "handover --dry-run prints the plan (user:group)"
        ;;
    *)
        fail "handover --dry-run prints the plan (got: $out)"
        ;;
esac

# --- #1075 pr 2: the group renders through the post-live-wins twin -------------
# The OPENCODE_GROUP charset gate runs BEFORE the live-wins overwrite
# ($_ho_group=$(id -gn …)), so a gate-armed twin would NOT cover the render —
# the census method's order rule. The twin arms AFTER the overwrite (the
# construct pin holds the placement); the drive discriminates the ORDER:
# a stubbed id answers -gn with an ESC-bearing group, and the rendered
# user:group must show the SCRUBBED LIVE-WINS value (an arm-before-overwrite
# twin would render the gate-clean conf value instead). Stub passes every
# other id call through to /usr/bin/id. The capture is the dry-run plan rows
# only (non-tty: no ANSI) — the absence leg is sound unscoped. The /usr/bin/id
# hardcode is a recorded host-dependent-stub residual (the census's sd7/sd8
# /usr/bin/git class): hosts without /usr/bin/id red this drive loud.
_hog_stub="$WORK/hog-stub"
mkdir -p "$_hog_stub"
cat >"$_hog_stub/id" <<'EOF'
#!/bin/sh
[ "$1" = "-gn" ] && { printf 'ba\033dgroup\n'; exit 0; }
exec /usr/bin/id "$@"
EOF
chmod +x "$_hog_stub/id"
_hog_rc=0
_hog_out="$(cd "$WORK" && PATH="$_hog_stub:$PATH" OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me "$WORK/ho-tree" --dry-run 2>&1)" || _hog_rc=$?
if printf '%s\n' "$_hog_out" | grep -qF "$(id -un):badgroup" &&
    ! printf '%s' "$_hog_out" | grep -q "$(printf '\033')"; then
    pass "handover rows: the live-wins group renders the post-overwrite scrubbed twin (#1075 pr 2)"
else
    fail "handover group twin drive broken (rc=$_hog_rc out=$(printf '%s' "$_hog_out" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
check_live "handover arms the group twin (construct pin — placement held by the drive, #1075 pr 2; #1195)" \
    "$HOCORE" -Fq '_ho_group_show="$(printf'
check_live "handover preview row renders the group twin (row pin, #1075 pr 2)" \
    "$HOCORE" -Fq '$_ho_user:$_ho_group_show (recursive, g+w)'
# The two real-run success rows: a true count pin (both sites must render
# the twin — single-site regression reds; #1075 pr 2 round-a C1 relabeled
# the presence-only form).
_hog_count="$(live_src "$HOCORE" | grep -cF 'handover: $_ho_a_show -> $_ho_user:$_ho_group_show' || true)"
if [ "$_hog_count" = "2" ]; then
    pass "handover real-run rows render the group twin, both sites (count pin, #1075 pr 2)"
else
    fail "handover real-run group-twin count drifted (want 2, got $_hog_count) (#1075 pr 2)"
fi
# The real-run progress row renders the twin too (the pr-01085 round-a
# A2/B3/D1 row) — source-pinned only: the row executes on the root route,
# which the sandbox drive cannot reach without a sudo-stub harness (the
# pin-cost budget declines that fixture for a LOW-severity row; the
# construct pin + the order drive hold the twin's mechanism).
check_live "handover progress row renders the group twin (row pin, #1075 pr 2)" \
    "$HOCORE" -Fq 'ui_info "handing over to $_ho_user:$_ho_group_show'
if [ -f "$WORK/sudo-marker" ]; then
    fail "handover --dry-run needs no sudo"
else
    pass "handover --dry-run needs no sudo"
fi

# real run (no --dry-run): elevates via sudo. With the FAKE sudo it cannot
# elevate — the loop guard must stop the re-entry instead of recursing.
rm -f "${WORK:?}/sudo-marker"
if [ "$(id -u)" -ne 0 ]; then
    errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$WORK/ho-tree" 2>&1 || true)"
    if [ -f "$WORK/sudo-marker" ]; then
        pass "handover elevates via sudo"
    else
        fail "handover elevates via sudo"
    fi
    case "$errout" in
        *"did not elevate"*)
            pass "handover loop guard stops non-elevating sudo"
            ;;
        *)
            fail "handover loop guard stops non-elevating sudo (got: $errout)"
            ;;
    esac
else
    # test env is root: the real chown runs; the tree must end up owned by
    # the conf user with group write access.
    out="$(run_kit handover opencode "$WORK/ho-tree")" || true
    _own=$(stat -c '%U:%G' "$WORK/ho-tree/sub/file")
    assert_eq "handover chowns recursively (root env)" "$(id -un):$(id -gn)" "$_own"
    case "$out" in
        *"handover: $WORK/ho-tree"*)
            pass "handover reports each path (root env)"
            ;;
        *)
            fail "handover reports each path (root env, got: $out)"
            ;;
    esac
fi

# 0.0.45c S4 / 0.0.45d W1 direction-aware order pins: the executor is
# per-direction since W1 — `handover opencode` (dev->agent) chmods while
# the tree is dev-owned and hands over LAST; `handover me` (agent->dev)
# re-owns FIRST (after chown -R -h no entry is agent-owned, so the chmod
# pass races no one) and grants group write second. The opencode branch
# comes first in the file; each executor line appears exactly twice.
# Static line-number pins (the race itself is not unit-pinnable);
# reverting an order inside a branch swaps its numbers, collapsing back
# to the old single unconditional executor removes the second match.
# Comment-strip rider on the extraction legs too (#261): a commented-out
# executor line must not be extracted — sed substitutes (never deletes),
# so the grep -n numbers still match the real file.
_ho_chmod_lns=$(live_src "$HOCORE" | grep -n '_ho_gwalk "\$_ho_a"' | cut -d: -f1)
_ho_chown_lns=$(live_src "$HOCORE" | grep -n '_ho_owalk "\$_ho_a" "\$_ho_user" "\$_ho_group"' | cut -d: -f1)
# Guarded counts (#260, the #244 f W1 class — sites beyond the issue's
# list, found by this wave's sweep): an executor line vanishing from the
# kit script leaves grep -c . counting zero non-empty lines, rc 1 —
# under set -e the bare assignment aborted before the order FAIL.
_ho_nchmod=$(printf '%s\n' "$_ho_chmod_lns" | grep -c . || true)
_ho_nchown=$(printf '%s\n' "$_ho_chown_lns" | grep -c . || true)
_ho_c1=$(printf '%s\n' "$_ho_chmod_lns" | head -1)
_ho_c2=$(printf '%s\n' "$_ho_chmod_lns" | tail -1)
_ho_h1=$(printf '%s\n' "$_ho_chown_lns" | head -1)
_ho_h2=$(printf '%s\n' "$_ho_chown_lns" | tail -1)
if [ "$_ho_nchmod" = 2 ] && [ "$_ho_nchown" = 2 ] &&
    [ "$_ho_c1" -lt "$_ho_h1" ] && [ "$_ho_h2" -lt "$_ho_c2" ] &&
    [ "$_ho_c1" -lt "$_ho_c2" ] && [ "$_ho_h1" -lt "$_ho_h2" ]; then
    pass "handover: opencode branch chmod-before-chown, me branch chown-before-chmod (S4+W1)"
else
    fail "handover: per-direction order violated (S4+W1: chmod=$_ho_chmod_lns chown=$_ho_chown_lns)"
fi

# W1 behavioral pin: run the REAL extracted executor loop per direction
# with shims that log every chown/chmod invocation — the log order pins
# the execution order causally (line-number statics above cannot see a
# rewired branch body). chown is shimmed to log+noop (unprivileged env,
# ownership itself is pinned by the root-env block above); chmod logs
# the operand's CURRENT owner at invocation time and then really runs.
_ho_pin_dir="$(work_new)"
mkdir -p "$_ho_pin_dir/bin" "$_ho_pin_dir/tree"
echo keep >"$_ho_pin_dir/tree/file"
printf '#!/bin/sh\necho "chown $*" >> "$HO_LOG"\nexit 0\n' >"$_ho_pin_dir/bin/chown"
printf '#!/bin/sh\nfor _a do case "$_a" in -*) ;; *) [ -e "$_a" ] && echo "chmod $(stat -c %%U "$_a" 2>/dev/null || echo ?) $_a" >> "$HO_LOG" ;; esac; done\nexec /usr/bin/chmod "$@"\n' >"$_ho_pin_dir/bin/chmod"
chmod +x "$_ho_pin_dir/bin/chown" "$_ho_pin_dir/bin/chmod"
_ho_extract() {
    # handover-core.sh since the #415 ride-along: the executor loop is
    # function-body level (4-space base), $HOCORE the subject.
    sed -n '/^    _ho_rc=0$/,/^    done$/p' "$HOCORE"
}
for _ho_tgt in opencode me; do
    rm -f "${_ho_pin_dir:?}/log"
    HO_LOG="$_ho_pin_dir/log" _ho_target="$_ho_tgt" _ho_user="$(id -un)" \
    _ho_group="$(id -gn)" _ho_rc=0 \
    PATH="$_ho_pin_dir/bin:$PATH" sh -c "$(
        printf 'ui_info() { :; }\nui_error() { echo "$1" >&2; }\nset -- "%s"\n' "${_ho_pin_dir}/tree"
        extract_func "$HOCORE" _ho_chain_sane
        # the walk workers since #759 (the loop legs call them; without
        # the extraction the loop fails both passes and the pin reds),
        # plus the display-twin helper the loop arms per operand
        # (issue #1055) — without it the arm line dies and the walk
        # calls lose their copy argument
        extract_func "$HOCORE" _ho_show
        extract_func "$HOCORE" _ho_gwalk
        extract_func "$HOCORE" _ho_owalk
        _ho_extract
    )" >/dev/null 2>&1 || true
    _ho_first_chown=$(grep -n '^chown ' "$_ho_pin_dir/log" 2>/dev/null | head -1 | cut -d: -f1)
    _ho_first_chmod=$(grep -n '^chmod ' "$_ho_pin_dir/log" 2>/dev/null | head -1 | cut -d: -f1)
    if [ -n "$_ho_first_chown" ] && [ -n "$_ho_first_chmod" ]; then
        if [ "$_ho_tgt" = opencode ] && [ "$_ho_first_chmod" -lt "$_ho_first_chown" ]; then
            pass "handover opencode: chmod pass executes before the chown hand-over (W1)"
        elif [ "$_ho_tgt" = me ] && [ "$_ho_first_chown" -lt "$_ho_first_chmod" ]; then
            pass "handover me: chown hand-over executes before the chmod pass (W1)"
        else
            fail "handover $_ho_tgt: execution order wrong (chown=$_ho_first_chown chmod=$_ho_first_chmod, W1)"
        fi
    else
        fail "handover $_ho_tgt: executor did not run both passes (chown=$_ho_first_chown chmod=$_ho_first_chmod, W1)"
    fi
done

# --- #759: the walk workers skip sealed git-protection pointers -----------------------
# Direct-drive of _ho_gwalk/_ho_owalk over a fixture tree: the sealed
# pointer (regular .git file, lsattr-i via the PATH-stub marker) keeps
# mode and owner; every other operand — unnailed worktree-registration
# pointer, plain file, classic .git dir — is processed like before.
# lsattr is a PATH stub (per-file .nailed marker; the real chattr needs
# capabilities the unit sandbox lacks), chown a log+noop stub (the
# ownership flip itself is root territory).
_ho759="$(work_new)"
mkdir -p "$_ho759/tree/classic/.git" "$_ho759/tree/wt" "$_ho759/bin"
printf 'gitdir: /var/tmp/ho759-storage/proj.git\n' >"$_ho759/tree/.git"
printf 'gitdir: /var/tmp/ho759-storage/x.git/worktrees/wt\n' >"$_ho759/tree/wt/.git"
echo keep >"$_ho759/tree/file"
echo keep >"$_ho759/tree/wt/file"
touch "$_ho759/tree/.git.nailed" "$_ho759/tree/classic/.git.nailed"
chmod 600 "$_ho759/tree/.git" "$_ho759/tree/wt/.git" "$_ho759/tree/file" "$_ho759/tree/wt/file"
chmod 700 "$_ho759/tree/classic/.git"
# D7 fixture (#967): a project path with an EMBEDDED NEWLINE. The old
# line-wise preview split it into two wrong rows and missed its sealed
# pointer entirely; the find -exec worker must see it as one argv. The
# LF byte is built per the fixture rule (a bare $(printf '\n') is empty
# — command substitution strips trailing newlines) and self-checked:
# a wrong NL byte would silently turn the count pins into no-ops.
NL=$(printf '\nX')
NL=${NL%X}
_ho759_nl="$_ho759/tree/proj${NL}line"
mkdir -p "$_ho759_nl"
printf 'gitdir: /var/tmp/ho759-storage/nl.git\n' >"$_ho759_nl/.git"
touch "$_ho759_nl/.git.nailed"
chmod 600 "$_ho759_nl/.git"
if [ "$(printf '%s' "$NL" | od -An -tx1 | tr -d ' \n')" = "0a" ]; then
    pass "D7 fixture: the project name carries exactly one LF byte"
else
    fail "D7 fixture: NL byte wrong ($(printf '%s' "$NL" | od -An -tx1))"
fi
cat >"$_ho759/bin/lsattr" <<'EOS'
#!/bin/sh
for _la in "$@"; do
    if [ -e "$_la.nailed" ]; then
        printf -- '----i--------------- %s\n' "$_la"
    else
        printf -- '-------------------- %s\n' "$_la"
    fi
done
exit 0
EOS
cat >"$_ho759/bin/chown" <<'EOS'
#!/bin/sh
echo "chown $*" >>"${HO759_LOG:?}"
exit 0
EOS
chmod 755 "$_ho759/bin/lsattr" "$_ho759/bin/chown"
PATH="$_ho759/bin:$PATH" sh -c '. "$1" && _ho_gwalk "$2" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_ho759/tree" >/dev/null 2>&1
assert_eq "759 gwalk: sealed pointer untouched (600 stays)" "600" \
    "$(stat -c %a "$_ho759/tree/.git")"
assert_eq "759 gwalk: unnailed pointer stays a normal operand (600 -> 620, g+w)" "620" \
    "$(stat -c %a "$_ho759/tree/wt/.git")"
assert_eq "759 gwalk: regular file processed (600 -> 620, g+w)" "620" \
    "$(stat -c %a "$_ho759/tree/file")"
assert_eq "759 gwalk: classic .git dir processed (700 -> 720, g+w)" "720" \
    "$(stat -c %a "$_ho759/tree/classic/.git")"
HO759_LOG="$_ho759/owalk.log" PATH="$_ho759/bin:$PATH" \
    sh -c '. "$1" && _ho_owalk "$2" "$(id -un)" "$(id -gn)" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_ho759/tree" >/dev/null 2>&1
# End-anchored: the log line for the .git.nailed MARKER file would
# false-positive a bare substring grep (the marker is a normal operand
# and legitimately chowned).
if grep -q -- "$_ho759/tree/.git\$" "$_ho759/owalk.log"; then
    fail "759 owalk: the sealed pointer was chowned"
else
    pass "759 owalk: the sealed pointer is never chowned"
fi
if grep -qF -- "$_ho759/tree/file" "$_ho759/owalk.log" &&
    grep -qF -- "$_ho759/tree/classic/.git" "$_ho759/owalk.log" &&
    grep -qF -- "$_ho759/tree/wt/.git" "$_ho759/owalk.log"; then
    pass "759 owalk: every non-sealed entry chowned (file, classic dir, unnailed pointer)"
else
    fail "759 owalk: a non-sealed entry missed its chown (log: $(cat "$_ho759/owalk.log" 2>/dev/null))"
fi
# dry-run preview note (the 0.0.39i F4 match rule): the sealed pointer
# is announced as untouched — count 2 since #967 D7: the EMBEDDED-NEWLINE
# project's pointer now counts too (the old line-wise preview split its
# path and missed it; revert the find -exec worker and this reds at 1).
_ho759_note="$(PATH="$_ho759/bin:$PATH" sh -c '. "$1" && _ho_sealed_note "$2"' \
    _ "$HOCORE" "$_ho759/tree" 2>&1)"
if printf '%s\n' "$_ho759_note" | grep -qF 'would leave 2 sealed .git pointer(s) untouched'; then
    pass "759 dry-run note: both sealed pointers announced, newline project counted (#967 D7)"
else
    fail "759 dry-run note: sealed count wrong (got: $_ho759_note)"
fi
# wiring pin: the note rides the REAL dry-run branch — the direct-drive
# above pins the function alone; deleting the branch call stays green
# without this pin (caught by the sab4 cycle of the #759 wave).
_ho759_dry="$(OPK_INSTALL_CONF="$WORK/install.conf" PATH="$_ho759/bin:$PATH" \
    "$BIN/opk" handover me "$_ho759/tree" --dry-run 2>&1 || true)"
if printf '%s\n' "$_ho759_dry" | grep -qF 'would hand over' &&
    printf '%s\n' "$_ho759_dry" | grep -qF 'would leave 2 sealed .git pointer(s) untouched'; then
    pass "759 dry-run wiring: the sealed-pointer note rides the preview (#967 D7)"
else
    fail "759 dry-run wiring: note missing from the preview (got: $_ho759_dry)"
fi
# the old executor form is gone for good (regression-by-revert guard)
check_absent "handover: the chown -R executor is gone (per-entry _ho_owalk since #759)" \
    "$HOCORE" -qF 'chown -R -h "$_ho_user'

# --- #761 a fix wave b pins (C1-C6) --------------------------------------------------
# C1: the owalk lchowns in-tree symlinks again (the 0.0.44a V24
# semantics round a found silently dropped).
ln -s file "$_ho759/tree/link"
HO759_LOG="$_ho759/owalk2.log" PATH="$_ho759/bin:$PATH" \
    sh -c '. "$1" && _ho_owalk "$2" "$(id -un)" "$(id -gn)" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_ho759/tree" >/dev/null 2>&1
if grep -qF -- "$_ho759/tree/link" "$_ho759/owalk2.log"; then
    pass "C1 owalk: in-tree symlinks are lchowned (V24 restored, #761 a C1)"
else
    fail "C1 owalk: symlink not re-owned (log: $(cat "$_ho759/owalk2.log" 2>/dev/null))"
fi
# C2+C3: the gwalk worker body, extracted and driven with a hand-fed
# batch (find cannot replay a mid-walk parent swap): the body starts
# at the worker head's root assignment — the extraction anchor is
# `_root=$1`, never _fail=0 (the assigns, the display-copy leg and the
# shift sit BEFORE the recheck; the recheck renders the copy, issue
# #1055). The FIRST `_root=$1` in the file is the gwalk head (the
# owalk twin carries the same shape later); the first
# `[ "$_fail" -eq 0 ]` closes the gwalk's own body.
_ho759_gwbody=$(awk '
    !s && /^ *_root=\$1$/ { s = 1 }
    s { print }
    s && /^ *\[ "\$_fail" -eq 0 \]$/ { exit }
' "$HOCORE")
if [ -n "$(printf '%s\n' "$_ho759_gwbody" | grep -F 'chmod g+w "$_p"')" ]; then
    pass "C2 extraction: the gwalk worker body is extractable (anchor: root recheck)"
else
    fail "C2 extraction: gwalk worker body not extracted (empty)"
fi
_ho759c2="$(work_new)"
mkdir -p "$_ho759c2/root/clean" "$_ho759c2/root/a/b" "$_ho759c2/bin" "$_ho759c2/away"
echo x >"$_ho759c2/root/clean/file"
echo x >"$_ho759c2/root/a/b/file"
ln -s "$_ho759c2/root/clean/file" "$_ho759c2/root/link"
# the mid-walk swap: a becomes a symlink AFTER the (hand-fed) scan
mv "$_ho759c2/root/a" "$_ho759c2/away/a"
ln -s "$_ho759c2/away/a" "$_ho759c2/root/a"
cat >"$_ho759c2/bin/chmod" <<'EOS'
#!/bin/sh
for _a in "$@"; do
    case "$_a" in -*) ;; *) echo "chmod $_a" >>"${HO759C2_LOG:?}" ;; esac
done
exit 0
EOS
chmod 755 "$_ho759c2/bin/chmod"
# the body consumes TWO fixed args since the strip-coverage wave
# (issue #1055): $1 the scan root, $2 its display copy — these body
# drives duplicate the root (clean fixture paths: the copy is
# identity); the hostile-name rendering pin drives the FUNCTION level
# below, where the real arming runs.
HO759C2_LOG="$_ho759c2/log" PATH="$_ho759c2/bin:$PATH" \
    sh -c "$_ho759_gwbody" xargs-sh "$_ho759c2/root" "$_ho759c2/root" \
    "$_ho759c2/root/clean/file" "$_ho759c2/root/a/b/file" "$_ho759c2/root/link" \
    >/dev/null 2>&1 || true
if grep -qF -- "$_ho759c2/root/clean/file" "$_ho759c2/log"; then
    pass "C2 gwalk: clean operand processed"
else
    fail "C2 gwalk: clean operand missing (log: $(cat "$_ho759c2/log" 2>/dev/null))"
fi
if grep -qF -- "$_ho759c2/root/a/b/file" "$_ho759c2/log"; then
    fail "C2 gwalk: operand under a swapped parent was acted on (#761 a C2)"
else
    pass "C2 gwalk: operand under a mid-walk parent swap is skipped (#761 a C2)"
fi
if grep -qF -- "$_ho759c2/root/link" "$_ho759c2/log"; then
    fail "C3 gwalk: symlink operand was acted on (#761 a C3)"
else
    pass "C3 gwalk: exec-time [ -L ] recheck skips symlink operands (#761 a C3)"
fi
# C2 root leg: a scan root that IS a symlink now refuses the batch.
ln -s "$_ho759c2/root/clean" "$_ho759c2/rootlink"
_ho759c2r_rc=0
_ho759c2r_out="$(PATH="$_ho759c2/bin:$PATH" \
    sh -c "$_ho759_gwbody" xargs-sh "$_ho759c2/rootlink" "$_ho759c2/rootlink" \
    "$_ho759c2/root/clean/file" 2>&1)" ||
    _ho759c2r_rc=$?
if [ "$_ho759c2r_rc" -ne 0 ] &&
    printf '%s\n' "$_ho759c2r_out" | grep -qF 'became a symlink'; then
    pass "C2 gwalk: a swapped scan root refuses the batch (#761 a C2)"
else
    fail "C2 gwalk: root swap not refused (rc=$_ho759c2r_rc out=$_ho759c2r_out)"
fi
# C2 owalk twin (#962 D8): the same swapped scan root driven through
# the OWALK must refuse the batch too. The historical bug lived in the
# INVOCATION line — it passed the root as the worker's $3, so the head
# recheck lstatted the USERNAME (worker $1) and never fired: the batch
# ran silently through the swap onto out-of-tree entries (rc 0, no
# warn). The drive is therefore FUNCTION-level (the real invocation
# included): a body-only extraction hand-feeds root as $1 and cannot
# see the bug — the sabotage cycle caught exactly that vacuous first
# cut. The root is swapped BEFORE the call (the scan-to-exec window):
# find -P still execs the worker with the link itself as the sole
# entry, and the live recheck refuses it before any act. Asserts the
# named warn and the chown-stub log ABSENCE — the worker's rc is not
# asserted (the function returns find's rc; -exec + rc propagation is
# find-specific and not portable).
_ho962="$(work_new)"
mkdir -p "$_ho962/root" "$_ho962/away" "$_ho962/bin"
echo a >"$_ho962/root/file1"
echo v >"$_ho962/away/file2"
mv "$_ho962/root" "$_ho962/root.bak"
ln -s "$_ho962/away" "$_ho962/root"
cat >"$_ho962/bin/chown" <<'EOS'
#!/bin/sh
echo "chown $*" >>"${HO962_LOG:?}"
exit 0
EOS
chmod 755 "$_ho962/bin/chown"
_ho962_out="$(HO962_LOG="$_ho962/log" PATH="$_ho962/bin:$PATH" \
    sh -c '. "$1" && _ho_owalk "$2" "$(id -un)" "$(id -gn)" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_ho962/root" 2>&1 || true)"
if printf '%s\n' "$_ho962_out" | grep -qF 'became a symlink'; then
    pass "962 owalk: a swapped scan root refuses the batch (D8)"
else
    fail "962 owalk: root swap not refused (out=$_ho962_out)"
fi
if [ -f "$_ho962/log" ]; then
    fail "962 owalk: entries were acted on through the swap (log: $(cat "$_ho962/log"))"
else
    pass "962 owalk: no entry chowned through the swapped root (D8)"
fi
# D7 (#994): the gwalk find carries NO ! -type l filter — a scan root
# swapped to a symlink BEFORE find starts still yields a batch (the
# root itself as the sole operand), so the worker fires and its head
# recheck refuses loud. The old scan-time filter emptied the batch with
# rc 0: no warn, nothing refused, the caller printed its success row
# over a missing g+w leg. Function-level drive, the 962 owalk twin:
# assert the warn AND that nothing was chmodded through the swap (the
# worker rc is find's, not portable — not asserted).
_ho994="$(work_new)"
mkdir -p "$_ho994/root" "$_ho994/away" "$_ho994/bin"
echo a >"$_ho994/root/file1"
echo v >"$_ho994/away/file2"
mv "$_ho994/root" "$_ho994/root.bak"
ln -s "$_ho994/away" "$_ho994/root"
cat >"$_ho994/bin/chmod" <<'EOS'
#!/bin/sh
echo "chmod $*" >>"${HO994_LOG:?}"
exit 0
EOS
chmod 755 "$_ho994/bin/chmod"
_ho994_out="$(HO994_LOG="$_ho994/log" PATH="$_ho994/bin:$PATH" \
    sh -c '. "$1" && _ho_gwalk "$2" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_ho994/root" 2>&1 || true)"
if printf '%s\n' "$_ho994_out" | grep -qF 'became a symlink'; then
    pass "994 gwalk: a scan root symlinked before the scan refuses the batch (D7)"
else
    fail "994 gwalk: symlinked root not refused (out=$_ho994_out)"
fi
if [ -f "$_ho994/log" ]; then
    fail "994 gwalk: entries were chmodded through the swap (log: $(cat "$_ho994/log"))"
else
    pass "994 gwalk: no entry chmodded through the symlinked root (D7)"
fi
# C4: a failing entry fails the walk loud AND names itself (the
# un-masked stderr the wave promises).
cat >"$_ho759c2/bin/chmod" <<'EOS'
#!/bin/sh
for _a in "$@"; do
    case "$_a" in
    -*) ;;
    *badfile*) echo "chmod: simulating EPERM on $_a" >&2; exit 1 ;;
    *) ;;
    esac
done
exit 0
EOS
chmod 755 "$_ho759c2/bin/chmod"
_ho759c2_rc=0
_ho759c2_out="$(PATH="$_ho759c2/bin:$PATH" \
    sh -c "$_ho759_gwbody" xargs-sh "$_ho759c2/root" "$_ho759c2/root" \
    "$_ho759c2/root/badfile" 2>&1)" ||
    _ho759c2_rc=$?
if [ "$_ho759c2_rc" -ne 0 ] &&
    printf '%s\n' "$_ho759c2_out" | grep -qF 'chmod: simulating EPERM on'; then
    pass "C4 gwalk: a failing entry fails the walk and names itself (#761 a C4)"
else
    fail "C4 gwalk: failure not loud (rc=$_ho759c2_rc out=$_ho759c2_out)"
fi
# C5 (re-pinned for the #967 D7 shape): the note no longer touches
# mktemp — an unwritable TMPDIR cannot degrade the preview. The old
# mktemp arm died with the find -print temp file; this drive reddens
# if that shape ever returns (the degrade message would come back and
# the note would vanish).
_ho759c5_out="$(TMPDIR="$_ho759/nonexistent-tmpdir" PATH="$_ho759/bin:$PATH" \
    sh -c '. "$1" && _ho_sealed_note "$2"' _ "$HOCORE" "$_ho759/tree" 2>&1)"
if printf '%s\n' "$_ho759c5_out" | grep -qF 'would leave 2 sealed .git pointer(s) untouched'; then
    pass "C5 note: TMPDIR-independent count, no mktemp degrade arm (#967 D7)"
else
    fail "C5 note: preview degraded or missing (got: $_ho759c5_out)"
fi
# C6: a .git-named FILE operand is refused at validation — both
# spellings (B2: slashed AND bare, resolved against the cwd); the
# capture keeps BOTH streams (B3: production ui_error writes stdout
# via ui.sh and the fake lib's fallback ui_error rides stdout too
# since #978 — a stdout-discard would false-red on either renderer).
_ho759c6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me "$_ho759/tree/.git" 2>&1 || true)"
if printf '%s\n' "$_ho759c6_out" | grep -qF 'refusing .git pointer'; then
    pass "C6 validation: .git file operand refused with the named cause (#761 a C6)"
else
    fail "C6 validation: .git file operand not refused (got: $_ho759c6_out)"
fi
_ho759c6b_out="$(cd "$_ho759/tree" && OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me .git 2>&1 || true)"
if printf '%s\n' "$_ho759c6b_out" | grep -qF 'refusing .git pointer'; then
    pass "C6 validation: bare .git spelling refused too (#761 b B2)"
else
    fail "C6 validation: bare spelling not refused (got: $_ho759c6b_out)"
fi
# B1: a .git DIRECTORY operand stays legal (the classic gitdir — the
# first cut refused it with a sealed-pointer rationale).
_ho759b1_out="$(OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me "$_ho759/tree/classic/.git" --dry-run 2>&1 || true)"
if printf '%s\n' "$_ho759b1_out" | grep -qF 'would hand over' &&
    ! printf '%s\n' "$_ho759b1_out" | grep -qF 'refusing .git pointer'; then
    pass "B1 validation: a .git directory operand is not refused (#761 b B1)"
else
    fail "B1 validation: .git dir refused wrongly (got: $_ho759b1_out)"
fi

# --- strip coverage (issue #1055): the display twins --------------------------------
# The preview/live echo rows and the workers' recheck rows render the
# _ho_show copy — control bytes AND backslash runs collapse run-wise —
# where dash echo would re-materialize \n-style sequences from a raw
# operand into forged transcript rows. Legs: the constructs (helper,
# per-operand arming in both loops, the copy arguments on every walk
# call, both worker recheck rows, the three rendered rows), one
# behavioral preview leg over a hostile-named operand (dry-run — no
# sudo on this path), and one behavioral worker leg over a
# hostile-named swapped root (the #962 D8 drive shape, function level —
# the real arming idiom included).
check_live "handover: _ho_show is defined (the display twin helper, issue #1055)" \
    "$HOCORE" -qF '_ho_show() {'
_ho_arm_n="$(live_src "$HOCORE" | grep -cF '_ho_a_show=$(_ho_show "$_ho_a")' || true)"
if [ "${_ho_arm_n:-0}" -eq 2 ]; then
    pass "handover: both loops arm the display copy per operand (2) (issue #1055)"
else
    fail "handover: the display-copy arming found ${_ho_arm_n:-0} of 2 (issue #1055)"
fi
_ho_gwc_n="$(live_src "$HOCORE" | grep -cF '_ho_gwalk "$_ho_a" "$_ho_a_show"' || true)"
_ho_owc_n="$(live_src "$HOCORE" | grep -cF '_ho_owalk "$_ho_a" "$_ho_user" "$_ho_group" "$_ho_a_show"' || true)"
if [ "${_ho_gwc_n:-0}" -eq 2 ] && [ "${_ho_owc_n:-0}" -eq 2 ]; then
    pass "handover: every walk call travels with its display copy (2+2) (issue #1055)"
else
    fail "handover: walk copy args drifted (gwalk=${_ho_gwc_n:-0} of 2, owalk=${_ho_owc_n:-0} of 2) (issue #1055)"
fi
_ho_wr_n="$(live_src "$HOCORE" | grep -cF 'warn: scan root $_root_show became a symlink' || true)"
if [ "${_ho_wr_n:-0}" -eq 2 ]; then
    pass "handover: both worker recheck rows render the display copy (2) (issue #1055)"
else
    fail "handover: the worker copy renders found ${_ho_wr_n:-0} of 2 (issue #1055)"
fi
_ho_pv_n="$(live_src "$HOCORE" | grep -cF 'would hand over: $_ho_a_show ->' || true)"
_ho_lv_n="$(live_src "$HOCORE" | grep -cF 'handover: $_ho_a_show ->' || true)"
if [ "${_ho_pv_n:-0}" -eq 1 ] && [ "${_ho_lv_n:-0}" -eq 2 ]; then
    pass "handover: preview and live success rows render the copy (1+2) (issue #1055)"
else
    fail "handover: row renders drifted (preview=${_ho_pv_n:-0} of 1, live=${_ho_lv_n:-0} of 2) (issue #1055)"
fi
# Behavioral preview leg: an operand whose name carries a raw ESC byte
# AND a backslash-n two-byte sequence previews COLLAPSED — no raw
# escape byte in the output, the row intact (`?d ->` on one line).
_HOESC="$(work_new)"
_ho_esc_name="ho$(printf '\033')[2Kb\\nd"
mkdir -p "${_HOESC:?}/$_ho_esc_name"
_HOESC_OUT="$(OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me "$_HOESC/$_ho_esc_name" --dry-run 2>&1 || true)"
case "$_HOESC_OUT" in
    *"$(printf '\033')"*)
        fail "preview: a raw escape byte reached the rows (issue #1055)"
        ;;
    *) pass "preview: the hostile-named operand renders with no raw escape byte (issue #1055)" ;;
esac
if printf '%s' "$_HOESC_OUT" | grep -qF 'ho?[2Kb?nd ->'; then
    pass "preview: the collapsed operand form renders in the row (issue #1055)"
else
    fail "preview: the collapsed operand form missing (out=$_HOESC_OUT) (issue #1055)"
fi
# Behavioral LF leg (review #1064 a A1): an operand carrying an interior
# LF byte previews COLLAPSED — the tr leg converts the LF before the sed
# run-collapse, so `a?b ->` stays one contiguous line. The single fixed
# string discriminates both directions: a surviving LF splits the row
# (`a` LF `b ->`) and the fixed string cannot match. Fixture via the
# variable form — `$(printf '\012')` alone is EMPTY (POSIX strips
# trailing newlines from command substitution, the #657 a S3 trap);
# the od leg verifies the planted bytes before the verdict reads them.
_HOLF="$(work_new)"
_ho_lf_nl="$(printf '\012X')"
_ho_lf_nl=${_ho_lf_nl%X}
_ho_lf_name="a${_ho_lf_nl}b"
mkdir -p "${_HOLF:?}/$_ho_lf_name"
[ "$(printf '%s' "$_ho_lf_name" | od -An -c | tr -d ' \n')" = 'a\nb' ] || {
    fail "preview: the LF fixture bytes are wrong (fixture broken, #1064 a A1)"
}
_HOLF_OUT="$(OPK_INSTALL_CONF="$WORK/install.conf" \
    "$BIN/opk" handover me "$_HOLF/$_ho_lf_name" --dry-run 2>&1 || true)"
if printf '%s' "$_HOLF_OUT" | grep -qF 'a?b ->'; then
    pass "preview: the LF-named operand renders collapsed in an intact row (#1064 a A1)"
else
    fail "preview: the LF-named operand row not collapsed/intact (out=$_HOLF_OUT) (#1064 a A1)"
fi
# Construct legs for the A1/A2 fix wave: the LF leg sits in _ho_show
# exactly once, and both walk invocations pass the FUNCTION's copy
# argument through (a revert to the `$(_ho_show "$1")` recompute reds —
# review #1064 a A2's dead-parameter shape).
_ho_lf_n="$(live_src "$HOCORE" | grep -cF "tr '\\012' '\\001'" || true)"
if [ "${_ho_lf_n:-0}" -eq 1 ]; then
    pass "handover: _ho_show carries the LF leg exactly once (#1064 a A1)"
else
    fail "handover: the LF leg found ${_ho_lf_n:-0} of 1 (#1064 a A1)"
fi
check_live "handover: the gwalk invocation forwards the copy argument (#1064 a A2)" \
    "$HOCORE" -qF "' sh \"\$1\" \"\$2\" {} +"
check_live "handover: the owalk invocation forwards the copy argument (#1064 a A2)" \
    "$HOCORE" -qF "' sh \"\$1\" \"\$2\" \"\$3\" \"\$4\" {} +"
# Behavioral worker leg: a hostile-named root swapped for a symlink
# refuses the batch and the recheck row shows the COLLAPSED copy; the
# chown/chmod stub log stays empty (nothing acted through the swap).
_HOWSC="$(work_new)"
mkdir -p "$_HOWSC/away" "$_HOWSC/real" "$_HOWSC/bin"
echo x >"$_HOWSC/real/file"
ln -s "$_HOWSC/away" "$_HOWSC/$_ho_esc_name"
cat >"$_HOWSC/bin/chown" <<'EOS'
#!/bin/sh
echo "chown $*" >>"${HOWSC_LOG:?}"
exit 0
EOS
cat >"$_HOWSC/bin/chmod" <<'EOS'
#!/bin/sh
echo "chmod $*" >>"${HOWSC_LOG:?}"
exit 0
EOS
chmod 755 "$_HOWSC/bin/chown" "$_HOWSC/bin/chmod"
_HOWSC_OUT="$(HOWSC_LOG="$_HOWSC/log" PATH="$_HOWSC/bin:$PATH" \
    sh -c '. "$1" && _ho_owalk "$2" "$(id -un)" "$(id -gn)" "$(_ho_show "$2")"' \
    _ "$HOCORE" "$_HOWSC/$_ho_esc_name" 2>&1 || true)"
case "$_HOWSC_OUT" in
    *"$(printf '\033')"*)
        fail "worker: a raw escape byte reached the recheck row (issue #1055)"
        ;;
    *) pass "worker: the recheck row carries no raw escape byte (issue #1055)" ;;
esac
if printf '%s' "$_HOWSC_OUT" | grep -qF 'ho?[2Kb?nd became a symlink'; then
    pass "worker: the recheck row renders the collapsed copy (issue #1055)"
else
    fail "worker: the collapsed copy missing from the recheck row (out=$_HOWSC_OUT) (issue #1055)"
fi
if [ -f "$_HOWSC/log" ]; then
    fail "worker: entries were acted on through the swapped root (log: $(cat "$_HOWSC/log"))"
else
    pass "worker: no entry chowned/chmodded through the swapped root (issue #1055)"
fi

# --- #422: exec-time component walk before the executors ----------------------------
# The leaf [ -L ] gates cannot see a PARENT swapped for a symlink since
# validation — _ho_chain_sane walks every component of the operand's
# chain (realpath -s: lexical normalize only) and the executor loop
# skips loud on the first link. Three pins: the walker itself, the
# dry-run preview (0.0.39i F4 parity: what --dry-run announces must
# match the real run), and the loop's refuse through the extracted
# executor (nothing reaches chown/chmod). #948 anchors the walk at
# the kernel cwd (pwd -P) — the symlinked-cwd pins below judge the
# PHYSICAL chain, and the dry-run preview reads the same verdict the
# real run acts on. Every sh -c arm that CALLS the walk sources
# $HOCORE inside the arm (dash has no export -f — an unsourced arm's
# walk call dies rc 127, `!` inverts it, and the refuse pin passes
# vacuously; the fixed #948 test defect). The executor-loop arm below
# assembles
# differently: extract_func inlines the walk's definitions, no
# sourcing — and that route carries its OWN vacuity: an empty
# extraction makes the arm die rc 127 inside the refuse branch, which
# prints exactly the grepped string, so both pin legs go green over a
# lib that never ran the walk. Its extraction is therefore
# emptiness-guarded in the config-ESC drives' shape.
HO_WALK="$WORK/ho-walk"
mkdir -p "$HO_WALK/real/tree"
: >"$HO_WALK/real/tree/file"
ln -s "$HO_WALK/real" "$HO_WALK/link-parent"
# walker, direct drive (the lib is definitions-only — sourcing it into
# the suite shell defines handover_core/_ho_chain_sane, never called)
. "$HOCORE"
check "chain walk: a clean absolute chain passes (#422)" \
    _ho_chain_sane "$HO_WALK/real/tree"
check "chain walk: a symlinked parent component refuses (#422)" \
    sh -c '! (. "$1" && _ho_chain_sane "$2")' _ "$HOCORE" "$HO_WALK/link-parent/tree"
if (. "$HOCORE" && cd "$HO_WALK/real" && _ho_chain_sane tree); then
    pass "chain walk: relative operands resolve against the cwd (#422)"
else
    fail "chain walk: relative operands resolve against the cwd (#422)"
fi
if (. "$HOCORE" && mkdir -p "$HO_WALK/spaced root" && _ho_chain_sane "$HO_WALK/spaced root"); then
    pass "chain walk: spaced paths survive the string-op walk (#422)"
else
    fail "chain walk: spaced paths survive the string-op walk (#422)"
fi
# #948: the walk anchors at the kernel cwd (pwd -P), never the logical
# $PWD — from INSIDE a symlinked cwd the verdict rides the PHYSICAL
# chain (the old $PWD join kept the link spelled in the walked chain
# and over-refused every admitted relative form; probed 2026-12-19:
# dash and bash-as-sh alike set the logical PWD on cd into a link).
if (. "$HOCORE" && cd "$HO_WALK/link-parent" && _ho_chain_sane tree); then
    pass "chain walk: from a symlinked cwd the relative operand judges the physical chain (#948)"
else
    fail "chain walk: from a symlinked cwd the relative operand must judge the physical chain (#948)"
fi
# the other direction stays a refuse, judged on the KERNEL chain:
# from inside the link ../link-parent/tree resolves to the linked
# parent, and the walked (normalized) chain carries the symlink
if (. "$HOCORE" && cd "$HO_WALK/link-parent" && _ho_chain_sane "../link-parent/tree"); then
    fail "chain walk: from a symlinked cwd a kernel-chain link refuses (#948)"
else
    pass "chain walk: from a symlinked cwd a kernel-chain link refuses (#948)"
fi
# a S1: the anchor survives an LF-named kernel cwd — command
# substitution strips trailing LF bytes, so a plain $(pwd -P) join
# lost the name's last byte, named a phantom sibling and the belt
# passed vacuously there (probed 2026-12-19); the sentinel-guarded
# anchor keeps the byte and judges the real chain
_s1_nl="$(printf '\012X')"
_s1_nl=${_s1_nl%X}
mkdir -p "$HO_WALK/lfproj$_s1_nl/real"
ln -s "$HO_WALK/real" "$HO_WALK/lfproj$_s1_nl/link"
if (. "$HOCORE" && cd "$HO_WALK/lfproj$_s1_nl" && _ho_chain_sane link/tree); then
    fail "chain walk: an LF-named cwd must keep the anchor faithful (#1119 a S1)"
else
    pass "chain walk: an LF-named cwd keeps the anchor faithful (#1119 a S1)"
fi
if (. "$HOCORE" && cd "$HO_WALK/lfproj$_s1_nl" && _ho_chain_sane real); then
    pass "chain walk: an LF-named cwd admits a clean relative operand (#1119 a S1)"
else
    fail "chain walk: an LF-named cwd must admit a clean relative operand (#1119 a S1)"
fi
# The realpath-absent fallback (#437 a C4): a PATH-shadowed FAILING
# realpath drives the || printf arm — the walk runs on the raw prefixed
# form and still gates the linked parent (and still passes the clean
# chain; string-op walk needs no externals beyond the probed realpath).
_nrb="$WORK/norealpath-bin"
mkdir -p "$_nrb"
printf '#!/bin/sh\nexit 1\n' >"$_nrb/realpath"
chmod +x "$_nrb/realpath"
check "chain walk: realpath-absent fallback still refuses a linked parent (#437 a C4)" \
    sh -c '! (. "$1" && PATH="$2" _ho_chain_sane "$3")' _ "$HOCORE" "$_nrb" "$HO_WALK/link-parent/tree"
check "chain walk: realpath-absent fallback passes a clean chain (#437 a C4)" \
    sh -c '. "$1" && PATH="$2" _ho_chain_sane "$3"' _ "$HOCORE" "$_nrb" "$HO_WALK/real/tree"
# the fallback keeps the kernel anchor too (#948): the pwd -P join runs
# BEFORE the realpath probe, so the raw prefixed form is physical — the
# clean relative operand passes where the old logical join refused it
if (. "$HOCORE" && cd "$HO_WALK/link-parent" && PATH="$_nrb" _ho_chain_sane tree); then
    pass "chain walk: realpath-absent fallback from a symlinked cwd judges the physical chain (#948)"
else
    fail "chain walk: realpath-absent fallback from a symlinked cwd must judge the physical chain (#948)"
fi

# dry-run previews the chain refuse like the leaf refuse (F4 parity)
out="$(run_kit handover me "$HO_WALK/link-parent/tree" --dry-run)"
case "$out" in
    *"would refuse: '$HO_WALK/link-parent/tree' crosses a symlinked path component"*)
        pass "handover --dry-run previews the chain refuse (#422, 0.0.39i F4 parity)"
        ;;
    *)
        fail "handover --dry-run must preview the chain refuse (#422, got: $out)"
        ;;
esac

# #948 side effect (the F4 nuance): the dry run walks the SAME
# kernel-cwd anchor as the real run — from INSIDE the symlinked cwd a
# clean-kernel-chain operand is previewed as a handover, not as the
# phantom refuse the old logical join announced (probed: the wrapper
# inherits the caller's logical PWD, so this drive exercises the
# divergent-PWD shape through the real wrapper)
_dry948="$(cd "$HO_WALK/link-parent" && run_kit handover me tree --dry-run)"
case "$_dry948" in
    *"would refuse"*)
        fail "handover --dry-run from a symlinked cwd must not announce the phantom refuse (#948, got: $_dry948)"
        ;;
    *"would hand over"*)
        pass "handover --dry-run from a symlinked cwd previews the physical-chain verdict (#948)"
        ;;
    *)
        fail "handover --dry-run from a symlinked cwd must preview the handover (#948, got: $_dry948)"
        ;;
esac

# the executor loop refuses the operand; nothing reaches the shims.
# Extraction-emptiness guard (#1119 b Q1): a drifted lib (renamed
# function) would inline NOTHING — the walk call then dies rc 127
# inside `! _ho_chain_sane`, `!` makes the refuse branch RUN and
# print exactly the string below, and both pin legs go green over a
# lib that never ran the walk (the drive discards the arm's rc —
# the stderr grep and the absent log are all that decide)
# (reproduced, round b). House shape (the config-ESC drives): extract
# into a variable, fail loud on empty, assemble from the variable.
rm -f "${_ho_pin_dir:?}/log"
_ho_loop_fn="$(extract_func "$HOCORE" _ho_chain_sane)"
if [ -z "$_ho_loop_fn" ]; then
    fail "executor loop: extract_func came back empty (_ho_chain_sane drift) — pin drives nothing (#1119 b Q1)"
else
    HO_LOG="$_ho_pin_dir/log" _ho_target=me _ho_user="$(id -un)" \
    _ho_group="$(id -gn)" _ho_rc=0 \
    PATH="$_ho_pin_dir/bin:$PATH" sh -c "$(
        printf 'ui_info() { :; }\nui_error() { echo "$1" >&2; }\nset -- "%s"\n' "$HO_WALK/link-parent/tree"
        printf '%s\n' "$_ho_loop_fn"
        _ho_extract
    )" >/dev/null 2>"$WORK/ho-walk-loop.err" || true
    if [ ! -e "$_ho_pin_dir/log" ] &&
        grep -qF "crosses a symlinked path component" "$WORK/ho-walk-loop.err"; then
        pass "executor loop: a symlinked parent refuses the operand loud, no chown/chmod runs (#422)"
    else
        fail "executor loop: a symlinked parent must refuse loud without running the executors (#422)"
    fi
fi

# --- #926: leading-dotdot operands are refused at the form gate ---------------------
# ".." and "../x" match none of the mid/trailing patterns and would slip
# past validation into the executors. Probed 2026-12-05: under a
# symlinked logical cwd the PRE-#948 walk checked a phantom chain (it
# joined the logical $PWD and normalized lexically, so the ".." consumed
# the link's parent on paper) and ADMITTED ../real/tree while the
# kernel-resolved chain carried a symlink. #948 re-anchors the walk at
# the kernel cwd, which closes that phantom mechanism — the gate STAYS
# as the resolution-shape-independent belt (every dotdot class refused,
# see the form-gate comment). Driven through the real wrapper from
# INSIDE the link, on an operand that resolves to a real tree — the
# refusal must name the FORM gate ("slash/dotdot path form", leg-
# specific: the walk's refuse says "crosses a symlinked path
# component"), never the walk's verdict.
for _leaddot in ".." "../real/tree"; do
    _ld_rc=0
    _ld_err="$(cd "$HO_WALK/link-parent" &&
        OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me "$_leaddot" --dry-run 2>&1)" || _ld_rc=$?
    case "$_ld_err" in
        *"slash/dotdot path form"*)
            pass "handover refuses leading-dotdot form '$_leaddot' from a symlinked cwd (#926)"
            ;;
        *)
            fail "handover refuses leading-dotdot form '$_leaddot' from a symlinked cwd (#926, rc=$_ld_rc got: $_ld_err)"
            ;;
    esac
done
# the dot-LEADING forms stay admitted (#926 commission edge): the new
# gate arm must not swallow "." / "./x" — they carry no ".." to
# consume, and since #948 the walk anchors at the kernel cwd, so these
# forms judge the PHYSICAL chain (this comment's pre-#948 text claimed
# a symlinked cwd over-refuses here — that over-refusal is gone; the
# symlinked-cwd pins above pin the new behavior). Both dry-run clean
# from a PHYSICAL cwd and hand the plan back (rc 0, "would hand over").
for _plaindot in "." "./tree"; do
    _pd_rc=0
    _pd_out="$(cd "$HO_WALK/real" && run_kit handover me "$_plaindot" --dry-run)" || _pd_rc=$?
    case "$_pd_out" in
        *"would hand over: $_plaindot ->"*)
            pass "handover --dry-run keeps admitting '$_plaindot' (#926 edge)"
            ;;
        *)
            fail "handover --dry-run must keep admitting '$_plaindot' (#926 edge, rc=$_pd_rc got: $_pd_out)"
            ;;
    esac
    [ "$_pd_rc" = 0 ] ||
        fail "handover --dry-run of '$_plaindot' must exit 0 (#926 edge, got: $_pd_out)"
done
# the documented invariant matches the gate (docs pin, raw shape —
# markdown stays rider-exempt per conventions.md "Source-counting pins")
check "docs: cli.md handover guardrail names the .. refusal invariant (#926)" \
    grep -qF -- 'a `..` component anywhere' "$CLI_MD"
check "docs: cli.md handover guardrail names the dash-spelling refusal (#962 D6)" \
    grep -qF -- 'pass it as `./-x`' "$CLI_MD"

# --- #415 extraction wiring: resolver loud abort + pairing guard --------------------
# A damaged library (handover-core.sh missing) must refuse loud, never
# fall through to "not found" + rc 0 semantics (bin/opk sets no set -e);
# a version-skewed lib (file present, function missing) hits the pairing
# guard with its own cause.
HO_NOLIB="$WORK/ho-nolib"
mkdir -p "$HO_NOLIB/bin" "$HO_NOLIB/sh"
cp "$BIN/opk" "$HO_NOLIB/bin/opk"
_no_rc=0
_no_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$HO_NOLIB/bin/opk" handover me "$WORK" 2>&1)" || _no_rc=$?
if [ "$_no_rc" -ne 0 ] &&
    printf '%s' "$_no_out" | grep -qF "handover-core.sh not found"; then
    pass "resolver: a missing handover-core.sh refuses loud (#415, #165 class)"
else
    fail "resolver: a missing handover-core.sh must refuse loud (rc=$_no_rc got: $_no_out) (#415)"
fi
printf '# stub lib without the function\n' >"$HO_NOLIB/sh/handover-core.sh"
_sk_rc=0
_sk_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$HO_NOLIB/bin/opk" handover me "$WORK" 2>&1)" || _sk_rc=$?
if [ "$_sk_rc" -ne 0 ] &&
    printf '%s' "$_sk_out" | grep -qF "version-skewed"; then
    pass "pairing guard: a function-less lib refuses with its own cause (#415)"
else
    fail "pairing guard: a function-less lib must refuse with its own cause (rc=$_sk_rc got: $_sk_out) (#415)"
fi

rm -rf "${_ho_pin_dir:?}"

# --- handover me: declared container-tree warning (#352 / #313 phase 3) ---------
# Advisory warning when the takeover covers -- or sits inside -- a tree
# the project declares in its opk.json. Fires in the UNPRIVILEGED phase
# (so --dry-run previews it, and the sudo re-entry does not repeat it).
# Policy resolution is WALK-UP discovery since phase 4 (#353): from the
# cwd upward, the NEAREST opk.json wins — the same shared resolution
# site doctor's default uses (sh/path-sane.sh's opk_policy_root, one
# implementation for both commands, not per-command copies).
HO_PROJ="$WORK/ho-proj"
mkdir -p "$HO_PROJ/tree/sub" "$HO_PROJ/other"
: >"$HO_PROJ/tree/sub/file"
printf '{"version":1,"containerTrees":[{"path":"tree","note":"build outputs"}]}\n' \
    >"$HO_PROJ/opk.json"
# The warning's policy resolution lives in sh/path-sane.sh since #353 —
# the fake lib above ships only bin/opk + handover-core.sh + management
# stubs, so the leaf lib must be present or every pin below exercises
# the degraded strict-cwd fallback instead of the walk-up
mkdir -p "$LIB/sh"
cp "$(dirname "$(dirname "$KIT")")/sh/path-sane.sh" "$LIB/sh/path-sane.sh"
_ho_warn_run() { # <cwd> <args...> — opk handover from <cwd>, output+rc
    _hw_dir="$1"
    shift
    (
        cd "$_hw_dir" &&
            OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 "$BIN/opk" handover "$@" 2>&1
    )
}

# operand COVERS the declared tree (the #312 `handover me .` re-poison)
_hw_rc=0
out="$(_ho_warn_run "$HO_PROJ" me . --dry-run)" || _hw_rc=$?
assert_eq "warning run: dry-run still exits 0" "0" "$_hw_rc"
if printf '%s' "$out" | grep -qF "takes back the declared container tree 'tree'" &&
    printf '%s' "$out" | grep -qF "expect a clean rebuild of its outputs"; then
    pass "handover me . warns about the declared tree it covers"
else
    fail "handover me . warns about the declared tree it covers (got: $out)"
fi
# #978 channel leg: the fallback ui_warn mirrors sh/ui.sh's stdout —
# stderr discarded, the warning row must still surface (the pre-#978
# fallback twin redirected it to stderr and emptied this capture).
_hw_so="$(
    cd "$HO_PROJ" &&
        OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 "$BIN/opk" handover me . --dry-run 2>/dev/null
)" || true
if printf '%s' "$_hw_so" | grep -qF "takes back the declared container tree 'tree'"; then
    pass "fallback channel: the damaged-lib ui_warn row renders on stdout (#978)"
else
    fail "fallback channel: the fallback ui_warn must mirror ui.sh's stdout (got: $_hw_so) (#978)"
fi

# operand INSIDE the declared tree (partial takeover re-poisons too)
out="$(_ho_warn_run "$HO_PROJ" me tree/sub --dry-run)" || true
case "$out" in
    *"takes back the declared container tree 'tree'"*)
        pass "handover me inside a declared tree warns too"
        ;;
    *)
        fail "handover me inside a declared tree warns too (got: $out)"
        ;;
esac

# sibling operand: no overlap, no warning
out="$(_ho_warn_run "$HO_PROJ" me other --dry-run)" || true
case "$out" in
    *"takes back the declared container tree"*)
        fail "sibling takeover does not warn"
        ;;
    *)
        pass "sibling takeover does not warn"
        ;;
esac

# the remedy direction never warns (handover opencode IS the fix)
out="$(_ho_warn_run "$HO_PROJ" opencode tree --dry-run)" || true
case "$out" in
    *"takes back the declared container tree"*)
        fail "handover opencode does not warn (it is the remedy)"
        ;;
    *)
        pass "handover opencode does not warn (it is the remedy)"
        ;;
esac

# walk-up (#353): a policy in a PARENT of the cwd IS read -- run from
# tree/, the project policy sits one level above and the operand sub is
# inside its declared tree. v1 stayed strict-cwd here; phase 4 flipped
# the pin (the flipped direction is the discrimination: strict-cwd
# again and this goes red)
out="$(_ho_warn_run "$HO_PROJ/tree" me sub --dry-run)" || true
if printf '%s' "$out" | grep -qF "takes back the declared container tree 'tree'"; then
    pass "walk-up: parent-dir policy warns (phase 4 discovery)"
else
    fail "walk-up: parent-dir policy warns (phase 4 discovery, got: $out)"
fi

# nearest wins (#353): a NESTED opk.json shadows the parent's — from
# tree/sub/ with its own (non-overlapping) policy, the parent's 'tree'
# declaration must NOT warn; delete the nested file and the same run
# warns through the parent (the pair discriminates in both directions).
# Operand 'file' overlaps NEITHER 'elsewhere' (the nested declaration)
# nor anything else -- a 'me .' here would cover every nested tree by
# definition and warn through both policies
printf '{"containerTrees":["elsewhere"]}\n' >"$HO_PROJ/tree/sub/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree/sub" me file --dry-run)" || true
if printf '%s' "$out" | grep -qF "takes back the declared container tree"; then
    fail "nearest wins: nested policy shadows the parent (no warn)"
else
    pass "nearest wins: nested policy shadows the parent (no warn)"
fi
rm -f "${HO_PROJ:?}/tree/sub/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree/sub" me file --dry-run)" || true
if printf '%s' "$out" | grep -qF "takes back the declared container tree 'tree'"; then
    pass "nearest gone: the parent policy warns again"
else
    fail "nearest gone: the parent policy warns again (got: $out)"
fi

# degraded lib (L1 pin for the #353 fallback): path-sane.sh missing —
# the dispatcher must keep working and the warning falls back to v1
# strict-cwd (a SUBSET: it then only sees a policy in the cwd itself;
# the parent policy here must NOT warn). A missing leaf lib may never
# crash a takeover preview
HO_DEG="$WORK/ho-degraded-lib"
mkdir -p "$HO_DEG/bin" "$HO_DEG/sh"
cp "$BIN/opk" "$HO_DEG/bin/opk"
cp "$(dirname "$(dirname "$KIT")")/sh/ui.sh" "$HO_DEG/sh/ui.sh"
# handover-core.sh rides the degraded fixture too (the arm sources it
# since the #415 extraction); path-sane.sh stays ABSENT — that absence
# is the pin's subject (strict-cwd fallback).
cp "$(dirname "$(dirname "$KIT")")/sh/handover-core.sh" "$HO_DEG/sh/handover-core.sh"
(
    cd "$HO_PROJ/tree" &&
        OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 \
            "$HO_DEG/bin/opk" handover me sub --dry-run 2>&1
) >"$WORK/ho-deg.log" || true
deg_out="$(cat "$WORK/ho-deg.log")"
if printf '%s' "$deg_out" | grep -qF "would hand over" &&
    ! printf '%s' "$deg_out" | grep -qF "takes back the declared container tree"; then
    pass "degraded lib: strict-cwd fallback, handover preview intact"
else
    fail "degraded lib: strict-cwd fallback, handover preview intact (got: $deg_out)"
fi
rm -rf "${HO_DEG:?}" "${WORK:?}/ho-deg.log"

# broken opk.json: the advisory read fails loudly (warn row), the
# handover itself proceeds -- a broken policy file never blocks a takeover
printf '{oops\n' >"$HO_PROJ/opk.json"
out="$(_ho_warn_run "$HO_PROJ" me . --dry-run)" || true
if printf '%s' "$out" | grep -qF "is unreadable -- declared-tree warning skipped" &&
    printf '%s' "$out" | grep -qF "would hand over"; then
    pass "broken opk.json: warn-skip row, handover proceeds"
else
    fail "broken opk.json: warn-skip row, handover proceeds (got: $out)"
fi

# belt discrimination (#356 a A4, V1's recipe): a declared path that
# would MATCH the operand when unbelted. Policy "../tree" read from cwd
# $HO_PROJ/tree resolves (unbelted) to $HO_PROJ/tree, which CONTAINS the
# operand tree/sub -- with the belt it is skipped and announced; delete
# the belt and this pin goes red through the appearing warn row (the
# old ../escape pin was byte-identical with the belt deleted).
printf '{"containerTrees":["../tree"]}\n' >"$HO_PROJ/tree/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree" me sub --dry-run)" || true
if printf '%s' "$out" | grep -qF "takes back the declared container tree"; then
    fail "belt skips the unbelted-match path ../tree (no warn)"
else
    pass "belt skips the unbelted-match path ../tree (no warn)"
fi
case "$out" in
    *"declared path '../tree' skipped -- unusable form"*)
        pass "belt skip is announced, never silent (#356 a C7)"
        ;;
    *)
        fail "belt skip is announced, never silent (#356 a C7, got: $out)"
        ;;
esac

# glob metacharacters in a declared path (#729 a A1): doctor's
# path_error refuses the class and the skip row claims parity with
# it -- now the belt does too. The belt sees the RAW declaration
# (case subject, no pathname expansion; the later realpath -m is
# literal too); delete the arm and this pin reds through the
# vanishing skip row.
printf '{"containerTrees":["tr*es"]}\n' >"$HO_PROJ/tree/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree" me sub --dry-run)" || true
case "$out" in
    *"declared path 'tr*es' skipped -- unusable form"*)
        pass "belt refuses glob metacharacters in a declared path (#729 a A1)"
        ;;
    *)
        fail "belt glob refusal for declared paths (got: $out)"
        ;;
esac

# the belt-only class (#736): doctor's path_error has no arm for
# | & < > (verified at doctor_load_policy's validator), so the skip
# row must not claim "doctor rejects it too" for them -- the row
# drops the doctor claim instead. A declaration also carrying a
# doctor-agreeing character keeps the parity row (the belt-only arm
# never overwrites its tag). Sabotage the belt-only arm's guarded
# assignment to 1 and this pin reds through the doctor claim.
printf '{"containerTrees":["tr|ees"]}\n' >"$HO_PROJ/tree/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree" me sub --dry-run)" || true
case "$out" in
    *"declared path 'tr|ees' skipped -- unusable form (doctor accepts |&<>)"*)
        pass "belt-only class row drops the doctor claim (#736)"
        ;;
    *"doctor rejects it too"*)
        fail "belt-only class row still claims doctor parity (#736, got: $out)"
        ;;
    *)
        fail "belt-only class row missing (#736, got: $out)"
        ;;
esac

# mixed declaration (#796 a Q1): a declaration carrying BOTH a
# doctor-agreeing character (the semicolon here) and a belt-only
# pipe must keep the parity row -- the belt-only arm's guard must
# never let a doctor-refused class render the "doctor accepts
# |&<>" row. This pin asserts the class-1 PARENTHETICAL, which no
# other pin covers; sabotage the guard to an unconditional
# assignment and this reds through the belt-only row appearing.
printf '{"containerTrees":["tr;ee|s"]}\n' >"$HO_PROJ/tree/opk.json"
out="$(_ho_warn_run "$HO_PROJ/tree" me sub --dry-run)" || true
case "$out" in
    *"declared path 'tr;ee|s' skipped -- unusable form (doctor rejects it too)"*)
        pass "mixed declaration keeps the parity row (#796 a Q1)"
        ;;
    *"doctor accepts |&<>"*)
        fail "mixed declaration flipped to the belt-only row (#796 a Q1, got: $out)"
        ;;
    *)
        fail "mixed declaration row missing (#796 a Q1, got: $out)"
        ;;
esac

# a top-level non-dict opk.json (the natural "paste a list" mistake)
# takes the same warn row as broken JSON (#356 a A3) -- never a silent
# skip
printf '["tree","other"]\n' >"$HO_PROJ/opk.json"
out="$(_ho_warn_run "$HO_PROJ" me tree/sub --dry-run)" || true
if printf '%s' "$out" | grep -qF "is unreadable -- declared-tree warning skipped" &&
    printf '%s' "$out" | grep -qF "would hand over"; then
    pass "non-dict opk.json: warn row + handover proceeds (#356 a A3)"
else
    fail "non-dict opk.json: warn row + handover proceeds (got: $out)"
fi

# a control character inside a declared path (JSON \n) is a shape
# doctor's validator rejects -- the advisory reader refuses the policy
# instead of letting newline-split fragments reach the matching loop
# (#356 a B3)
printf '{"containerTrees":["tr\\nnee"]}\n' >"$HO_PROJ/opk.json"
out="$(_ho_warn_run "$HO_PROJ" me tree/sub --dry-run)" || true
if printf '%s' "$out" | grep -qF "is unreadable -- declared-tree warning skipped" &&
    printf '%s' "$out" | grep -qF "would hand over"; then
    pass "newline-in-path policy: warn row, no fragment matching (#356 a B3)"
else
    fail "newline-in-path policy: warn row, no fragment matching (got: $out)"
fi

# the OPK_HANDOVER_ROOT=1 re-entry skip arm (#356 a A9): the root pass
# must not repeat the unprivileged warning -- same covering scenario,
# env-armed, no warn row
printf '{"containerTrees":["tree"]}\n' >"$HO_PROJ/opk.json"
out="$(
    cd "$HO_PROJ" &&
        OPK_HANDOVER_ROOT=1 OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 \
            "$BIN/opk" handover me . --dry-run 2>&1
)" || true
if printf '%s' "$out" | grep -qF "takes back the declared container tree"; then
    fail "root re-entry does not repeat the warning (#356 a A9)"
else
    pass "root re-entry does not repeat the warning (#356 a A9)"
fi

# hostile-locale stdout pin (#510 M2): declared tree paths tolerate
# non-ASCII (only control characters are gated), and under a 7-bit
# locale the unpinned heredoc write used to raise UnicodeEncodeError --
# rc non-zero, and the wrapper misreads that as "opk.json is unreadable
# -- declared-tree warning skipped" (2>/dev/null hides the traceback).
# The heredoc reconfigures stdout to utf-8 (#485 F23 shape), so the
# warning must fire with the path intact. The fixture carries the
# non-ASCII as a JSON \u escape: it is ASCII on the wire (printf octal
# is only needed for raw-byte decode fixtures) and decodes to "ü"
# inside python -- the strict-stdout write of the DECODED path is this
# pin's subject. The heredoc runs python3 -I (-E strips
# PYTHONIOENCODING), so hostility comes from the wrapper (-X utf8=0) +
# LC_ALL=C; the control arm proves it before the pin runs.
P510="$(hostile_stdio_python)"
if hostile_stdio_control "$P510"; then
    pass "control arm: strict 7-bit stdout kills the -I non-ASCII write (#510)"
else
    fail "control arm: hostile stdio not effective -- the #510 pins would pass vacuously"
fi
printf '{"version":1,"containerTrees":["Pr\\u00fcfbau"]}\n' >"$HO_PROJ/opk.json"
_hw_rc=0
out="$(
    PATH="$P510:$PATH"
    export PATH
    LC_ALL=C LANG=C PYTHONUTF8=0 PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii
    export LC_ALL LANG PYTHONUTF8 PYTHONCOERCECLOCALE PYTHONIOENCODING
    _ho_warn_run "$HO_PROJ" me . --dry-run
)" || _hw_rc=$?
if [ "$_hw_rc" = 0 ] &&
    printf '%s' "$out" | grep -qF "takes back the declared container tree 'Prüfbau'" &&
    ! printf '%s' "$out" | grep -qF "is unreadable"; then
    pass "handover: non-ASCII declared path warns under the 7-bit locale (#510 M2)"
else
    fail "handover must survive a non-ASCII declared path under LC_ALL=C (rc=$_hw_rc out=$(printf '%s' "$out" | head -3)) (#510 M2)"
fi
# restore the ASCII fixture -- the warning pins below re-declare their
# own shapes, the policy file must not leak the non-ASCII path into them
printf '{"containerTrees":["tree"]}\n' >"$HO_PROJ/opk.json"

# --- sudo-elevation loop guards (#479 a F24) --------------------------------------
# handover-core refuses "sudo did not elevate — giving up" via
# OPK_HANDOVER_ROOT; the four sibling re-exec arms (config|update,
# upgrade-opencode, wsl-add-opencode-1-fix, openchamber-secure) carried
# no guard — a sudo exiting 0 without elevating re-enters the
# dispatcher arm forever. Self-contained fixture (the lib above is
# mutated by intermediate sections): the REAL dispatcher, stub
# management entries, the REAL openchamber core, and a fake sudo that
# ONLY logs (never execs — the unmarked control must not actually run
# anything). Marker set -> the named refusal + rc 1 + NO sudo call;
# marker absent -> the arm reaches sudo (the guard, not a missing
# file, is what fired).
F24="$WORK/f24"
mkdir -p "$F24/lib/bin" "$F24/lib/management" "$F24/lib/sh" "$F24/sbin"
cp "$KIT" "$F24/lib/bin/opk"
chmod +x "$F24/lib/bin/opk"
for _f24_s in config update; do
    printf '#!/bin/sh\necho "%s-stub-ran"\n' "$_f24_s" >"$F24/lib/management/$_f24_s.sh"
done
cp "$OCCORE" "$F24/lib/sh/openchamber-core.sh"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-heal-core.sh" \
    "$F24/lib/sh/git-heal-core.sh"
cp "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/git-protection-core.sh" \
    "$F24/lib/sh/git-protection-core.sh"
: >"$F24/lib/sh/wsl-browser-bridge.sh"
# #825 W3 + #866 a B3: the wsl arm sources its lib and runs the pairing
# guard over EVERY directly-called function in the PARENT now (the
# sibling arm shape) — the stub must define all three or the loop-guard
# pins below die at the guard before they can reach the sudo hop.
printf 'browser_bridge_is_wsl() { return 1; }\nbrowser_bridge_deploy_tree() { :; }\nbrowser_bridge_write_conf() { return 1; }\n' >"$F24/lib/sh/wsl-browser-bridge.sh"
printf '#!/bin/sh\necho "SUDO-CALLED $*" >> "%s/sudo.log"\nexit 0\n' "$F24" >"$F24/sbin/sudo"
chmod +x "$F24/sbin/sudo"
_f24_run() { # <marker-env|-> <cmd...>: rc in _f24_rc, merged out in _f24_out
    _f24_m="$1"
    shift
    : >"$F24/sudo.log"
    _f24_rc=0
    if [ "$_f24_m" = "-" ]; then
        _f24_out="$(OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 \
            PATH="$F24/sbin:$PATH" "$F24/lib/bin/opk" "$@" 2>&1)" || _f24_rc=$?
    else
        _f24_out="$(env "$_f24_m=1" OPK_INSTALL_CONF="$WORK/install.conf" NO_COLOR=1 \
            PATH="$F24/sbin:$PATH" "$F24/lib/bin/opk" "$@" 2>&1)" || _f24_rc=$?
    fi
}
_f24_check() { # <marker-env> <cmd...>
    _f24_marker="$1"
    shift
    _f24_run "$_f24_marker" "$@"
    if [ "$_f24_rc" -eq 1 ] &&
        printf '%s' "$_f24_out" | grep -qF 'sudo did not elevate — giving up' &&
        ! grep -qF 'SUDO-CALLED' "$F24/sudo.log"; then
        pass "loop guard: $_f24_marker set -> refuse before sudo ($*) (#479 a F24)"
    else
        fail "loop guard: $_f24_marker set -> refuse before sudo (rc=$_f24_rc out=$_f24_out sudo-log=$(cat "$F24/sudo.log" 2>/dev/null)) (#479 a F24)"
    fi
    _f24_run - "$@"
    if grep -qF 'SUDO-CALLED' "$F24/sudo.log" &&
        ! printf '%s' "$_f24_out" | grep -qF 'sudo did not elevate'; then
        pass "loop guard: unmarked control reaches sudo ($*) (#479 a F24)"
    else
        fail "loop guard: unmarked control must reach sudo ($*) (out=$_f24_out) (#479 a F24)"
    fi
}
_f24_check OPK_MGMT_ROOT config
_f24_check OPK_MGMT_ROOT update
_f24_check OPK_UPGRADE_ROOT upgrade-opencode
_f24_check OPK_WSLFIX_ROOT wsl-add-opencode-1-fix
_f24_check OPK_OPENCHAMBER_ROOT openchamber-secure
_f24_check OPK_GITHEAL_ROOT git-heal on
_f24_check OPK_GITPROTECT_ROOT git-protection on

# --- ensure-shared: short heal wrapper (issue #159) ----------------------------
# The real helper (bin/ddev-as-opencode) is stubbed with an argument
# recorder — this suite pins dispatch, validation and the sudo hop; the
# heal itself is pinned by test-ddev-as-opencode.sh.
mkdir -p "$WORK/es-proj/.ddev"
cat >"$WORK/es-helper-master" <<'EOF'
#!/bin/sh
echo "args=$*" >> "$ES_MARKER"
exit 0
EOF
cp "$WORK/es-helper-master" "$LIB/bin/ddev-as-opencode"
chmod +x "$LIB/bin/ddev-as-opencode"
export ES_MARKER="$WORK/es-marker"
# Second conf: OPENCODE_USER is an existing user that is never the current
# one (root or not) — forces the sudo -u hop.
printf 'DEFAULT_USER=%s\nOPENCODE_USER=nobody\nOPENCODE_GROUP=%s\nVERSION=9.9.9\n' \
    "$(id -un)" "$(id -gn)" >"$WORK/install-nobody.conf"

# explicit dir, agent user == current user (fake conf): direct call, no sudo
rm -f "${WORK:?}/sudo-marker"
: >"$WORK/es-marker"
_es_rc=0
out="$(run_kit ensure-shared "$WORK/es-proj/.ddev" 2>&1)" || _es_rc=$?
assert_eq "ensure-shared exits 0" "0" "$_es_rc"
case "$out" in
    *"group-write re-asserted on $WORK/es-proj/.ddev"*)
        pass "ensure-shared reports success"
        ;;
    *)
        fail "ensure-shared reports success (got: $out)"
        ;;
esac
assert_eq "ensure-shared passes the dir to the helper" \
    "args=--opk-ensure-shared $WORK/es-proj/.ddev" "$(tail -1 "$WORK/es-marker")"
if [ -f "$WORK/sudo-marker" ]; then
    fail "ensure-shared needs no sudo as the agent user"
else
    pass "ensure-shared needs no sudo as the agent user"
fi

# no argument: defaults to ./.ddev from the current directory
: >"$WORK/es-marker"
(cd "$WORK/es-proj" && OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" ensure-shared >/dev/null 2>&1)
assert_eq "ensure-shared defaults to ./.ddev" \
    "args=--opk-ensure-shared $WORK/es-proj/.ddev" "$(tail -1 "$WORK/es-marker")"

# nonexistent dir -> loud usage error BEFORE any sudo hop (nobody conf:
# the happy path would elevate, the error path must not)
rm -f "${WORK:?}/sudo-marker"
errout="$(OPK_INSTALL_CONF="$WORK/install-nobody.conf" "$BIN/opk" ensure-shared "$WORK/does-not-exist" 2>&1 || true)"
case "$errout" in
    *"no such directory"*)
        pass "ensure-shared rejects nonexistent dirs"
        ;;
    *)
        fail "ensure-shared rejects nonexistent dirs (got: $errout)"
        ;;
esac
if [ -f "$WORK/sudo-marker" ]; then
    fail "ensure-shared validates before the sudo hop"
else
    pass "ensure-shared validates before the sudo hop"
fi

# more than one argument -> usage error
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" ensure-shared a b 2>&1 || true)"
case "$errout" in
    *"exactly one directory"*)
        pass "ensure-shared rejects extra arguments"
        ;;
    *)
        fail "ensure-shared rejects extra arguments (got: $errout)"
        ;;
esac

# no install.conf / no OPENCODE_USER -> loud error, no elevation
errout="$(OPK_INSTALL_CONF="$WORK/no-such.conf" "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1 || true)"
case "$errout" in
    *"is the kit installed"*)
        pass "ensure-shared names a missing install.conf"
        ;;
    *)
        fail "ensure-shared names a missing install.conf (got: $errout)"
        ;;
esac
printf 'DEFAULT_USER=%s\nVERSION=9.9.9\n' "$(id -un)" >"$WORK/install-nouser.conf"
# (#835 W3) an EMPTY conf value falls back to the canonical literal
# silently (the ddev-migrate parity — the old refuse-on-empty arm is
# deliberately replaced): every downstream arm keys on 'opencode', never
# on the raw empty. The downstream shape is host-shaped (opencode exists
# here → the direct heal runs and the helper stub records the call; a
# host without the user names it in the error), so the pin accepts the
# two fallback-keyed outcomes and rejects everything else — above all
# the old refuse-on-empty wording.
: >"$WORK/es-marker"
errout="$(OPK_INSTALL_CONF="$WORK/install-nouser.conf" "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1 || true)"
_es_nouser_ok=0
case "$errout" in
    *"user 'opencode' does not exist"*) _es_nouser_ok=1 ;;
    *)
        [ "$(tail -1 "$WORK/es-marker" 2>/dev/null)" = "args=--opk-ensure-shared $WORK/es-proj/.ddev" ] &&
            _es_nouser_ok=1
        ;;
esac
if [ "$_es_nouser_ok" -eq 1 ]; then
    pass "ensure-shared: an empty conf value falls back to the canonical agent (#835 W3)"
else
    fail "ensure-shared empty-conf fallback (got: $errout marker=$(tail -1 "$WORK/es-marker" 2>/dev/null))"
fi
# F4: when the fallback FIRED, the failure row names the conf context —
# the first cut's row said only "user 'opencode' does not exist" and sent
# the operator's diagnosis to the wrong place (#857 a F4). Source-pinned
# (the behavioral arm above accepts both host shapes; this literal is the
# row's single producer). The literal greps the SECOND line of the house
# dq-splice wrap — pins match the wrap, not the contiguous phrase.
check_live "ensure-shared: the empty-conf fallback names itself in the nonexistent-user row (#857 a F4, #857 b B7)" \
    "$BIN/opk" -qF "OPENCODE_USER is empty or missing (fell back to 'opencode')"
# (#835 W3, #857 a F13) an OPTION-SHAPED OPENCODE_USER (`-u`) used to pass
# the id gate as a FLAG — `id -u "-u"` prints the CALLER's uid, exit 0 —
# and the heal then ran as the caller (the uid-equality takes the DIRECT
# branch; other flag-shaped values reached the sudo -u argv). The charset
# shape-gate falls back loudly; the WARN on stderr is the deterministic
# discriminator (deleting the gate runs the whole heal on the junk value
# without any WARN).
printf 'DEFAULT_USER=%s\nOPENCODE_USER=-u\nVERSION=9.9.9\n' "$(id -un)" >"$WORK/install-flaguser.conf"
errout="$(OPK_INSTALL_CONF="$WORK/install-flaguser.conf" "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1 || true)"
case "$errout" in
    *"invalid OPENCODE_USER value in install.conf ('-u')"*)
        pass "ensure-shared shape-gates an option-shaped OPENCODE_USER (#835 W3)"
        ;;
    *)
        fail "ensure-shared option-shaped conf (got: $errout)"
        ;;
esac

# missing helper -> loud error
rm "${LIB:?}/bin/ddev-as-opencode"
errout="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1 || true)"
case "$errout" in
    *"is the kit installed"*)
        pass "ensure-shared names a missing helper"
        ;;
    *)
        fail "ensure-shared names a missing helper (got: $errout)"
        ;;
esac
cp "$WORK/es-helper-master" "$LIB/bin/ddev-as-opencode"
chmod +x "$LIB/bin/ddev-as-opencode"

# different agent user (nobody): hops through sudo -u, args intact
rm -f "${WORK:?}/sudo-marker"
: >"$WORK/es-marker"
_esn_rc=0
out="$(OPK_INSTALL_CONF="$WORK/install-nobody.conf" "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1)" || _esn_rc=$?
assert_eq "ensure-shared (sudo path) exits 0" "0" "$_esn_rc"
assert_eq "ensure-shared (sudo path) passes the dir to the helper" \
    "args=--opk-ensure-shared $WORK/es-proj/.ddev" "$(tail -1 "$WORK/es-marker")"
if [ -f "$WORK/sudo-marker" ]; then
    pass "ensure-shared hops to the agent user via sudo -u"
else
    fail "ensure-shared hops to the agent user via sudo -u"
fi

# failing sudo: loud error naming the long-form fallback (fail-loud pin —
# the helper itself never fails, so a swallowed sudo failure would look
# like a successful heal)
FAILBIN="$WORK/failbin"
mkdir -p "$FAILBIN"
printf '#!/bin/sh\nexit 1\n' >"$FAILBIN/sudo"
chmod +x "$FAILBIN/sudo"
_es_rc=0
PATH="$FAILBIN:$PATH" OPK_INSTALL_CONF="$WORK/install-nobody.conf" \
    "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" >/dev/null 2>&1 || _es_rc=$?
if [ "$_es_rc" -ne 0 ]; then
    pass "ensure-shared exits non-zero when sudo fails"
else
    fail "ensure-shared exits non-zero when sudo fails"
fi
errout="$(PATH="$FAILBIN:$PATH" OPK_INSTALL_CONF="$WORK/install-nobody.conf" \
    "$BIN/opk" ensure-shared "$WORK/es-proj/.ddev" 2>&1 || true)"
case "$errout" in
    *"could not run"*)
        pass "ensure-shared reports the failed heal"
        ;;
    *)
        fail "ensure-shared reports the failed heal (got: $errout)"
        ;;
esac
case "$errout" in
    *"--opk-ensure-shared"*)
        pass "ensure-shared prints the long-form fallback"
        ;;
    *)
        fail "ensure-shared prints the long-form fallback (got: $errout)"
        ;;
esac

# (#942) the failure hint is a paste-me sudo command: the
# ${1:-$PWD/.ddev} default makes the interpolated path DERIVED (the
# caller's cwd), so a quote/backtick/$ byte in a planted cwd breaks the
# printed quotes and the pasted line executes the planted fragment in
# the sudo shell (the #824/#925 D4 placeholder class). Hostile-cwd
# drive through the failure arm (bare ensure-shared from the planted
# cwd, direct branch, failing helper stub): the hint carries the
# "<project>/.ddev" placeholder, none of the hostile bytes reach the
# pasted command, and the planted fragment never executes (marker
# proof). The assertion scope is the extracted hint ROW — the info row
# above legitimately renders the raw cwd (display, not a paste-me
# command).
_es942_name='p"`;$(touch PWNED942); #'
mkdir -p "${WORK:?}/es-942/$_es942_name/.ddev"
printf '#!/bin/sh\nexit 1\n' >"$WORK/es-helper-fail"
cp "$WORK/es-helper-fail" "$LIB/bin/ddev-as-opencode"
chmod +x "$LIB/bin/ddev-as-opencode"
_es942_rc=0
_es942_out="$(cd "${WORK:?}/es-942/$_es942_name" &&
    OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" ensure-shared 2>&1)" || _es942_rc=$?
_es942_hint="$(printf '%s\n' "$_es942_out" | grep -- '--opk-ensure-shared' || true)"
if [ "$_es942_rc" -ne 0 ] &&
    printf '%s' "$_es942_hint" | grep -qF -- '--opk-ensure-shared "<project>/.ddev"' &&
    ! printf '%s' "$_es942_hint" | grep -qF 'PWNED942' &&
    ! printf '%s' "$_es942_hint" | grep -qF 'p"`' &&
    [ ! -e "${WORK:?}/es-942/$_es942_name/PWNED942" ]; then
    pass "ensure-shared failure hint: placeholder, no hostile bytes, nothing executed (#942)"
else
    fail "ensure-shared failure hint: placeholder, no hostile bytes, nothing executed (#942) (rc=$_es942_rc hint=$_es942_hint)"
fi
cp "$WORK/es-helper-master" "$LIB/bin/ddev-as-opencode"
chmod +x "$LIB/bin/ddev-as-opencode"

# Source pins (the #925 D4 discipline): the placeholder spelled exactly
# once, and no interpolated-hint spelling anywhere in the dispatcher.
_es942_n="$(live_src "$KIT" | grep -cF -- '--opk-ensure-shared \"<project>/.ddev\"' || true)"
[ "$_es942_n" -eq 1 ] &&
    pass "ensure-shared placeholder hint count is 1 (#942)" ||
    fail "ensure-shared placeholder hint drifted (got $_es942_n of 1) (#942)"
check_absent "no ensure-shared hint interpolates the derived dir anymore (#942)" \
    "$KIT" -qF -- '--opk-ensure-shared \"$_es_dir\"'

unset ES_MARKER

# List drift guard: install.sh's fetch_kit() list and update.sh's KIT_FILES
# must carry the same file set — a missing entry means streamed installs
# fetch an incomplete kit and crash at deploy time (set -e).
# extract_func since #441 a A1: this inventory leg stayed literal when
# #437 adopted the harness (byte-identity proven before the swap).
install_list="$(extract_func "$SCRIPT_DIR/../../files/install.sh" fetch_kit |
    grep -v 'mkdir' |
    grep -vE '^[[:space:]]*("\$dir/[^"]*"[[:space:]]*)+\\?$' |
    grep -oE '(install|config|update|uninstall|status)\.sh|opencode(-deny-all)?\.jsonc|sudoers\.template|umask\.sh|VERSION|etc/[a-zA-Z0-9./_-]+|opencode-permissions-kit-lib/[a-zA-Z0-9./_-]+' | sort -u)"
update_list="$(awk '/^KIT_FILES=/{flag=1} flag{printf "%s ", $0} flag && /"[[:space:]]*$/{exit}' "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/update.sh" |
    sed -e 's/^KIT_FILES="//' -e 's/"[[:space:]]*$//' -e 's/\\//g' | tr ' ' '\n' | grep -v '^$' | sort -u)"
if [ "$install_list" = "$update_list" ]; then
    pass "install.sh fetch list == update.sh KIT_FILES"
else
    fail "install.sh fetch list == update.sh KIT_FILES"
    echo "        only in install.sh: $(printf '%s\n' "$install_list" | grep -vxF "$(printf '%s\n' "$update_list")" | tr '\n' ' ')"
    echo "        only in update.sh: $(printf '%s\n' "$update_list" | grep -vxF "$(printf '%s\n' "$install_list")" | tr '\n' ' ')"
    failures=$((failures + 1))
fi

# Compat-stub guard retired with 0.0.29 (internal/records/streamline.md): no
# compatibility stubs are kept for pre-0.0.29 fetch lists — old update.sh
# copies 404 on the moved paths and users migrate via the streamed
# one-liner instead. The stub file and its KIT_FILES entry must both be
# gone.
if [ -e "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/migrate-denies.sh" ]; then
    fail "migrate-denies.sh stub must not exist (stub era ended with 0.0.29)"
else
    pass "no migrate-denies.sh stub (stub era ended with 0.0.29)"
fi
# Absence leg rides the SAME extraction as the equality pin above (#989):
# the old single-line sed substitution `s/^KIT_FILES="\(.*\)"$/\1/p` matched
# no line of the multi-line backslash-continued assignment, extracted zero
# bytes and the pin passed unconditionally — stub entry or not.
if printf '%s\n' "$update_list" | grep -q 'opencode-permissions-kit-lib/migrate-denies.sh'; then
    fail "stub must NOT be in KIT_FILES (never deployed)"
else
    pass "stub not in KIT_FILES (never deployed)"
fi

# ddev-hosts sudo re-exec: HOME via getent (0.0.43b W1). After the re-exec
# ddev_hosts_add runs AS the developer, so its own getent fix (0.0.43a F12)
# never fires on this path — the value passed here is the one ddev sees;
# a hardcoded /home/<user> would reintroduce the F12 symptom on relocated
# homes, on one of the two documented invocation paths.
if grep -qF 'env HOME="$_kit_home"' "$BIN/opk" &&
    grep -qF '_kit_home=$(getent passwd "$_kitsu"' "$BIN/opk" &&
    grep -qF 'cannot resolve the home of' "$BIN/opk" &&
    ! grep -qF 'HOME="/home/$_kitsu"' "$BIN/opk"; then
    pass "ddev-hosts re-exec resolves HOME via getent, REQUIRED refuse (0.0.43b W1, #1047)"
else
    fail "ddev-hosts re-exec resolves HOME via getent (0.0.43b W1, #1047)"
fi

# issue #1278: the re-exec arm's getent health gate — behavioral over
# the SHIPPED bytes via a content-anchored extraction span (the CLI arm
# itself is root-gated, unreachable for the unprivileged suite; the
# extracted statements run from a hostile scratch cwd whose bin/ plants
# a marker-writing getent — command -v answers the RELATIVE bin/getent
# and the pre-fix arm would have executed it by name).
_kitg_span="$(sed -n '/_kitg_bin="\$(command -v getent/,/^            fi$/p' "$BIN/opk")"
# #1317 a S1 (the #211 b W23 shape): bound the extract — the gate
# block is 10 lines shfmt-canonical, slack to 13 — so end-anchor
# drift fails HERE instead of sourcing to EOF (the gate's exit 1
# would otherwise hide the over-capture from every later leg).
if [ -n "$_kitg_span" ] && [ "$(printf '%s\n' "$_kitg_span" | wc -l)" -le 13 ]; then
    pass "opk re-exec gate block extractable, span bounded (#1317 a S1)"
else
    fail "opk re-exec gate span drifted (len=$(printf '%s\n' "$_kitg_span" | wc -l), want <=13) (#1317 a S1)"
fi
mkdir -p "$WORK/kitg-hostile/bin"
printf '#!/bin/sh\n: >"%s"\n' "$WORK/kitg-planted-marker" >"$WORK/kitg-hostile/bin/getent"
chmod 755 "$WORK/kitg-hostile/bin/getent"
printf '%s\n' "$_kitg_span" >"$WORK/kitg-gate.sh"
_kitg_rc=0
_kitg_out="$(cd "$WORK/kitg-hostile" && sh -c '
    ui_error() { printf "  error    %s\n" "$*"; }
    PATH="bin:$PATH"
    export PATH
    . "$1"
' _ "$WORK/kitg-gate.sh" 2>&1)" || _kitg_rc=$?
if [ -n "$_kitg_span" ] &&
    [ "$_kitg_rc" -eq 1 ] &&
    printf '%s' "$_kitg_out" | grep -qF 'getent is required but not installed' &&
    [ ! -e "$WORK/kitg-planted-marker" ]; then
    pass "opk ddev-hosts re-exec gate: hostile-cwd planted getent refuses, never executed (#1278)"
else
    fail "opk ddev-hosts re-exec gate arm drifted (rc=$_kitg_rc span=${#_kitg_span} marker=$([ -e "$WORK/kitg-planted-marker" ] && echo present || echo absent)) (#1278)"
fi
check_live "opk ddev-hosts re-exec getent health gate: only an absolute hit feeds the probe (#1278)" \
    "$BIN/opk" -Fq '/*) [ -x "$_kitg_bin" ] && _kitg_ok=1 ;;'

# --- damaged-library fallback ui_confirm (issue #187 C) -------------------------
# The fallback definition in bin/opk exists only for a damaged library
# (sh/ui.sh missing) — extract it and run it standalone under a real
# pty (script(1)): it reads /dev/tty ONLY (no stdin fallback;
# unrecognized input follows the CALLER'S default, #370 a E3; a FAILED
# read — EOF — declines since #924 U3, pinned below). Mixed-
# case answers must be honored — the old arms y|Y|yes|YES mapped
# Yes/No/yEs to the DEFAULT, silently declining an explicit yes and
# accepting an explicit no under a y default. Unknown input falls
# back to the default; the shape is ui_confirm's marker-less render.
OPK_UC="$(sed -n '/^    ui_confirm() {/,/^    }/p' "$KIT")"
if [ -n "$OPK_UC" ] && printf '%s' "$OPK_UC" | grep -qF "tr '[:upper:]' '[:lower:]'"; then
    pass "opk fallback ui_confirm extractable (lowercased, issue #187 C)"
else
    fail "opk fallback ui_confirm extractable (lowercased, issue #187 C)"
fi
printf '%s\n' "$OPK_UC" >"$WORK/opk-uc-fn.sh"
cat >"$WORK/opk-uc-driver.sh" <<'OCEOF'
#!/bin/sh
eval "$(cat "${OPK_UC_SRC:?}")"
if ui_confirm "Remove them now?" "${1:?}"; then
    echo "RESULT=yes"
else
    echo "RESULT=no"
fi
OCEOF
opk_uc() { # <typed-line> <default> -> last pty line (prompt + RESULT)
    printf '%s\n' "$1" | OPK_UC_SRC="$WORK/opk-uc-fn.sh" \
        script -qec "sh '$WORK/opk-uc-driver.sh' '$2'" /dev/null 2>/dev/null |
        tr -d '\r' | tail -1
}
oc_pin() { # <desc> <typed> <default> <expected result yes|no>
    _ocline=$(opk_uc "$2" "$3")
    case "$_ocline" in
        *"RESULT=$4")
            pass "$1"
            ;;
        *)
            fail "$1 (got: $_ocline)"
            ;;
    esac
}
oc_pin "opk fallback: mixed-case Yes accepted under an n default (issue #187 C)" Yes n yes
oc_pin "opk fallback: mixed-case No declines under a y default (issue #187 C)" No y no
oc_pin "opk fallback: unknown input falls back to a y default (issue #187 A class)" garbage y yes
oc_pin "opk fallback: unknown input falls back to an n default (issue #187 A class)" garbage n no
oc_pin "opk fallback: padded ' y' accepted under an n default (#189 a W2)" " y" n yes
oc_pin "opk fallback: trailing-space 'no ' declines under a y default (#189 a W2)" "no " y no
# #924 U3: EOF is never consent — a FAILED read declines under a y
# default too (the ui.sh twin's alignment with prompt_yn's #822 U8
# rule). The fallback reads /dev/tty ONLY, so the leg runs under a real
# pty (script(1)) with one ^D byte; the driver forces canonical mode
# first (the #838 a D1 note: script copies the invoking terminal's
# termios, a raw-mode parent would deliver \004 as a literal byte and
# false-red the pin through the unknown-input arm).
cat >"$WORK/opk-uc-eof-driver.sh" <<'OCEOF'
#!/bin/sh
stty icanon 2>/dev/null || :
eval "$(cat "${OPK_UC_SRC:?}")"
if ui_confirm "Remove them now?" "${1:?}"; then
    echo "RESULT=yes"
else
    echo "RESULT=no"
fi
OCEOF
oc_eof_pin() { # <desc> <default> <expected result yes|no>
    _oceol=$(printf '\004' | OPK_UC_SRC="$WORK/opk-uc-fn.sh" \
        script -qec "sh '$WORK/opk-uc-eof-driver.sh' '$2'" /dev/null 2>/dev/null |
        tr -d '\r' | grep -a RESULT | tail -1)
    case "$_oceol" in
        "RESULT=$3") pass "$1" ;;
        *) fail "$1 (got: $_oceol)" ;;
    esac
}
oc_eof_pin "opk fallback: EOF declines under a y default — never consent (#924 U3)" y no
oc_eof_pin "opk fallback: EOF declines under an n default (control, #924 U3)" n no
# #1172 U7: the EOF decline explains itself like the healthy twin —
# ui.sh's ui_confirm prints "  (EOF — declining)" on stderr, and the
# fallback block's own contract demands identical severities on
# identical channels; the blank row left the decline unexplained exactly
# when the library is damaged. Same pty leg as the pins above.
_oc_eof_row="$(printf '\004' | OPK_UC_SRC="$WORK/opk-uc-fn.sh" \
    script -qec "sh '$WORK/opk-uc-eof-driver.sh' y" /dev/null 2>/dev/null |
    tr -d '\r' | grep -aF '(EOF — declining)' | tail -1)"
case "$_oc_eof_row" in
    *"  (EOF — declining)"*)
        pass "opk fallback: EOF prints the declining row like the ui.sh twin (#1172 U7)"
        ;;
    *)
        fail "opk fallback: EOF declining row missing (got: $_oc_eof_row)"
        ;;
esac
oc_pin "opk fallback: empty input follows the caller's default (#370 a E3)" "" n no
_ocline=$(opk_uc "" y)
if printf '%s' "$_ocline" | grep -qF '  Remove them now? [Y/n] ' &&
    ! printf '%s' "$_ocline" | grep -qF '[?]'; then
    pass "opk fallback shape: '  <question> [Y/n] ' — no marker (issue #187 B)"
else
    fail "opk fallback shape: '  <question> [Y/n] ' — no marker (got: $_ocline)"
fi

# --- #211 a F2: missing-lib fallbacks for the mutating helpers fail loud ------
# config.sh used to degrade silently when sh/ libs were missing:
# fs_baseline_root and ddev_handover_root were no-op stubs and
# ddev_rootless_bindmounts was not stubbed at all — projects add /
# refresh and the backend switch printed success ("setgid, default-acl",
# "baseline refreshed", "backend switched") over work that never ran.
# The stubs now fail loud like the write helpers (staged_write & co).
# Extract each stub from the real config.sh and execute it the way a
# damaged kit would (the lookup loop found nothing, only the stub ran).
CONFIG="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh"
_stubs=$(work_new)
sed -n '/^\[ -n "\$_handover" \] || ddev_handover_root/,/^}$/p' "$CONFIG" >"$_stubs/ho.sh"
sed -n '/^command -v ddev_rootless_bindmounts/,/^}$/p' "$CONFIG" >"$_stubs/rb.sh"
sed -n '/^\[ -n "\$_handover" \] || ddev_devowned_enabled/,/^}$/p' "$CONFIG" >"$_stubs/dde.sh"
sed -n '/^command -v fs_baseline_root/,/^}$/p' "$CONFIG" >"$_stubs/fsb.sh"
for _s in ho rb fsb dde; do
    if [ -s "$_stubs/$_s.sh" ] && grep -q 'unavailable' "$_stubs/$_s.sh"; then
        pass "F2: $_s stub present and names its cause"
    else
        fail "F2: $_s stub present and names its cause"
    fi
done
_rc=0
_out=$(_handover="" sh -c '. "$1" >/dev/null 2>&1; ddev_handover_root /proj u g d' \
    sh "$_stubs/ho.sh" 2>&1) || _rc=$?
assert_eq "F2: ddev_handover_root stub returns 1 (loud, not 127-silent)" "1" "${_rc:-0}"
case "$_out" in
    *"ddev_handover_root unavailable"*)
        pass "F2: ddev_handover_root stub names the missing lib on stderr"
        ;;
    *)
        fail "F2: ddev_handover_root stub names the missing lib on stderr (got: $_out)"
        ;;
esac
# _rc must be reset before EVERY capture — a stale value from the
# previous block masked a silent-stub regression during the F2 pin's
# own sabotage verification (L4).
_rc=0
_out=$(_handover="" sh -c '. "$1" >/dev/null 2>&1; fs_baseline_root /proj g u' \
    sh "$_stubs/fsb.sh" 2>&1) || _rc=$?
assert_eq "F2: fs_baseline_root stub returns 1 (no false 'baseline refreshed')" "1" "${_rc:-0}"
# The success-line mechanism itself: under set -e the loud stub aborts
# BEFORE any caller success line can print (0.0.44a V9's sibling class).
_reached=""
_rc=0
_out=$(sh -c 'set -e; _handover=""; . "$1" >/dev/null 2>&1; ddev_handover_root /proj u g d; echo REACHED' \
    sh "$_stubs/ho.sh" 2>&1) || _rc=$?
case "$_out" in
    *REACHED*) _reached=yes ;;
esac
if [ -z "$_reached" ]; then
    pass "F2: set -e aborts before any success line (REACHED not printed)"
else
    fail "F2: set -e aborts before any success line (REACHED printed)"
fi
# ddev_rootless_bindmounts: rc 2 = the backend switch's warn arm — the
# gate must not evaluate as success (rc 127 fell through silently).
_rc=0
_handover="" sh -c '. "$1" >/dev/null 2>&1; ddev_rootless_bindmounts u b v bin' \
    sh "$_stubs/rb.sh" >/dev/null 2>&1 || _rc=$?
assert_eq "F2: ddev_rootless_bindmounts stub returns 2 (caller's warn arm)" "2" "$_rc"
# (#370 a D3R): the mode probe's stub must DIE, not return 1 — its only
# call site sits in an if-condition (ddev_settings_status), where rc 1
# reads as false and `config ddev-settings status` FALSE-reported "off"
# over a damaged library (rc 0, "not found" on stderr). The drive below
# reproduces the caller's shape: no OFF verdict may print.
_rc=0
_out=$(_handover="" sh -c '. "$1" >/dev/null 2>&1; if ddev_devowned_enabled; then echo ON; else echo OFF; fi' \
    sh "$_stubs/dde.sh" 2>&1) || _rc=$?
if [ "$_rc" -eq 1 ] &&
    printf '%s' "$_out" | grep -q 'ddev_devowned_enabled unavailable' &&
    ! printf '%s' "$_out" | grep -qF 'OFF'; then
    pass "D3R: ddev_devowned_enabled stub dies in-condition, no false 'off' (#370 a D3R)"
else
    fail "D3R: ddev_devowned_enabled stub dies in-condition (rc=$_rc out=$_out) (#370 a D3R)"
fi
# The update.sh twins of the same stub (#211 a F2 sweep — its loop logs
# "ddev handover pass completed" unconditionally; #211 b W3 — the
# fs_baseline_root stub, riding every executed pass since #696 — before
# that in the refresh arm of the project-root loop since issue #219 —
# was missed by the same sweep): loud rc 1 as well.
# EXECUTED, not just grepped (#211 b W12): a presence-only pin passes a
# `return 0` regression with the echo kept. Both stubs live in
# sh/update-core.sh since #346 wave 2; the fs-baseline stub moved one
# level out with #696 (8-space indent now).
sed -n '/^        command -v ddev_handover_root/,/^        }$/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh" >"$_stubs/uho.sh"
sed -n '/^        command -v fs_baseline_root/,/^        }$/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh" >"$_stubs/ufsbl.sh"
for _stubpair in uho:ddev_handover_root:handover ufsbl:fs_baseline_root:baseline; do
    _short="${_stubpair%%:*}"
    _rest="${_stubpair#*:}"
    _fn="${_rest%%:*}"
    _lbl="${_rest##*:}"
    _rc=0
    _msg=$(sh -c '. "$1"; "$2" u b v' sh "$_stubs/$_short.sh" "$_fn" 2>&1 >/dev/null) || _rc=$?
    if [ "$_rc" -eq 1 ] && printf '%s' "$_msg" | grep -q 'unavailable'; then
        pass "F2 sweep: update.sh $_lbl stub loud (executes: rc 1 + stderr) (#211 b W3, b W12)"
    else
        fail "F2 sweep: update.sh $_lbl stub loud (rc=$_rc msg=$_msg) (#211 b W3, b W12)"
    fi
done
rm -rf "$_stubs"

# --- config arg loop: junk is a usage error, not silence (#211 a F11) -----------
# Unknown tokens fell into TARGETS and were ignored with rc 0 for every
# action that takes no positionals — `config git-config ON` rendered the
# status view as if nothing was wrong. Extract the REAL loop+gate and
# drive it: junk/misplaced die; projects add keeps paths; --yes clean.
_f11_block="$(sed -n '/^for arg; do$/,/#211 a F11 gate end/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh")"
# #211 b W23 (the #198 a W5 / F7 shapes): end anchors are a shipped
# marker comment (F11) — if it ever drifts, the extract runs to EOF and
# the eval fails confusingly. Bound it: the loop+gate is 97 lines
# (shfmt-canonical; 51 pre-#370, 85 after D4/D5, 97 after round a's
# messages, divergence comment and the D5-pin tails — re-measured,
# round b B3: the comment had said 95). Slack is 3 lines to ≤100.
if [ -n "$_f11_block" ] && [ "$(printf '%s\n' "$_f11_block" | wc -l)" -le 100 ]; then
    pass "config arg loop + F11 gate extractable (#211 a F11)"
    _f11_run() {
        (
            YES=false
            ACTION=""
            SUB=""
            TARGETS=""
            _TGT_SPACED=0
            die() {
                echo "die: $*"
                exit 1
            }
            eval "$_f11_block"
            echo "OK ACTION=[$ACTION] SUB=[$SUB] TARGETS=[$TARGETS]"
        )
    }
    _out=$(_f11_run git-config ON) || true
    case "$_out" in
        *"die: unknown or misplaced argument(s):ON"*)
            pass "junk token after an action dies loudly (#211 a F11)"
            ;;
        *)
            fail "junk token after an action dies loudly (out=$_out)"
            ;;
    esac
    _out=$(_f11_run status refresh) || true
    case "$_out" in
        *die:*)
            pass "misplaced second action word dies (#211 a F11)"
            ;;
        *)
            fail "misplaced second action word dies (out=$_out)"
            ;;
    esac
    _out=$(_f11_run projects add /a/proj) || true
    case "$_out" in
        *"OK ACTION=[projects] SUB=[add] TARGETS=[/a/proj]"*)
            pass "projects add keeps its path targets (#211 a F11)"
            ;;
        *)
            fail "projects add keeps its path targets (out=$_out)"
            ;;
    esac
    _out=$(_f11_run git-config status) || true
    case "$_out" in
        *"OK ACTION=[git-config] SUB=[status] TARGETS=[]"*)
            pass "git-config status consumed as SUB, e2e flow intact (#211 a F11)"
            ;;
        *)
            fail "git-config status consumed as SUB (out=$_out)"
            ;;
    esac
    _out=$(_f11_run git-config off status) || true
    case "$_out" in
        *"die: unknown or misplaced argument(s):status"*)
            pass "status no longer clobbers a set SUB — dies loud (#211 b W20)"
            ;;
        *)
            fail "status no longer clobbers a set SUB (out=$_out) (#211 b W20)"
            ;;
    esac
    _out=$(_f11_run refresh status) || true
    case "$_out" in
        *"OK ACTION=[refresh] SUB=[status] TARGETS=[]"*)
            pass "refresh status still consumed (SUB was empty) (#211 b W20)"
            ;;
        *)
            fail "refresh status still consumed (out=$_out) (#211 b W20)"
            ;;
    esac
    _out=$(_f11_run handover /a/proj) || true
    case "$_out" in
        *"OK ACTION=[handover] SUB=[] TARGETS=[/a/proj]"*)
            pass "handover keeps its documented path target (#211 a F11)"
            ;;
        *)
            fail "handover keeps its documented path target (out=$_out)"
            ;;
    esac
    _out=$(_f11_run --yes) || true
    case "$_out" in
        *"OK ACTION=[] SUB=[] TARGETS=[]"*)
            pass "bare --yes stays clean (#211 a F11)"
            ;;
        *)
            fail "bare --yes stays clean (out=$_out)"
            ;;
    esac
    # --- #370 a D4: `projects list` takes no path targets ---------------------
    _out=$(_f11_run projects list) || true
    case "$_out" in
        *"OK ACTION=[projects] SUB=[list] TARGETS=[]"*)
            pass "bare projects list stays clean (#370 a D4)"
            ;;
        *)
            fail "bare projects list stays clean (out=$_out) (#370 a D4)"
            ;;
    esac
    _out=$(_f11_run projects list /junk/path) || true
    case "$_out" in
        *"die: unknown or misplaced argument(s):/junk/path"*)
            pass "junk after projects list dies loudly (#370 a D4)"
            ;;
        *)
            fail "junk after projects list dies loudly (out=$_out) (#370 a D4)"
            ;;
    esac
    # --- #370 a D5: ONE argument carrying whitespace never reaches the
    # word-splitting consumers -- the gate refuses it at parse time
    _out=$(_f11_run projects add "/a/proj with space") || true
    case "$_out" in
        *"die: path arguments must not contain whitespace"*"not supported as project roots"*)
            pass "spaced path operand to projects add refused, names the limit (#370 a D5, a A3)"
            ;;
        *)
            fail "spaced path operand to projects add refused (out=$_out) (#370 a D5, a A3)"
            ;;
    esac
    _out=$(_f11_run handover "/a/b c") || true
    case "$_out" in
        *"die: path arguments must not contain whitespace"*"not expressible through config.sh"*"opk handover <me|opencode>"*)
            pass "spaced path operand to handover refused, hint names the escape (#370 a D5, a A3)"
            ;;
        *)
            fail "spaced path operand to handover refused (out=$_out) (#370 a D5, a A3)"
            ;;
    esac
    _out=$(_f11_run projects add /a/proj /b/other) || true
    case "$_out" in
        *"OK ACTION=[projects] SUB=[add] TARGETS=[/a/proj /b/other]"*)
            pass "separate path arguments keep flowing (#370 a D5)"
            ;;
        *)
            fail "separate path arguments keep flowing (out=$_out) (#370 a D5)"
            ;;
    esac
else
    fail "config arg loop + F11 gate extractable (#211 a F11)"
fi

# --- #1170: the shipped usage gates call a die() that exists -------------------
# The four parse-time usage gates ran BEFORE die()'s definition: their
# refusals exited rc 127 with dash's bare "die: not found" instead of
# the designed refusal row + exit 1 (the only pre-definition callers —
# runtime refusals behind the dispatch already worked). The extract
# pins above drive the block behind a die stub and never see the
# shipped ordering;
# these probes drive the SHIPPED file with the triage's harmless
# operands — the gates run before any mutating work, so the run is
# read-only. Each probe asserts rc 1, the designed guidance row on
# stdout (ui_error renders there), and stderr free of the not-found
# bytes (channels captured separately; the absence leg observes stderr).
_cfg1170_probe() {
    _p1170_lbl="$1"
    _p1170_needle="$2"
    shift 2
    _p1170_rc=0
    _p1170_out="$(sh "$CONFIG_ENTRY" "$@" 2>"$WORK/c1170-stderr")" || _p1170_rc=$?
    _p1170_err="$(cat "$WORK/c1170-stderr")"
    if [ "$_p1170_rc" -eq 1 ] &&
        printf '%s' "$_p1170_out" | grep -qF -- "$_p1170_needle" &&
        ! printf '%s' "$_p1170_err" | grep -qF 'die: not found'; then
        pass "shipped usage gate: rc 1 + row, not rc 127 ($_p1170_lbl) (#1170)"
    else
        fail "gate #1170 ($_p1170_lbl): rc=$_p1170_rc out=[$_p1170_out] err=[$_p1170_err]"
    fi
}
_cfg1170_probe "handover spaced path" "not expressible through config.sh" handover "/a/b c"
_cfg1170_probe "projects add spaced path" "not supported as project roots" projects add "/a/b c"
_cfg1170_probe "projects list junk target" "unknown or misplaced argument(s):/junk" projects list /junk/path
_cfg1170_probe "misplaced target after git-config" "unknown or misplaced argument(s):ON" git-config ON

# --- chained user symlink resolves (#211 a F15) -----------------------------------
# A second hop (~/bin/opk -> $BIN/opk -> lib) used to defeat the
# single-hop readlink: LIBDIR resolved one level short and every
# subcommand reported "not found". readlink -f walks the whole chain
# (sibling shape: ddev-migrate, xdg-open).
mkdir -p "$WORK/bin2"
ln -s "$BIN/opk" "$WORK/bin2/opk"
_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$WORK/bin2/opk" status 2>/dev/null)" || true
case "$_out" in
    *"status:euid="*)
        pass "chained symlink dispatches (readlink -f, #211 a F15)"
        ;;
    *)
        fail "chained symlink dispatches (#211 a F15, got: $_out)"
        ;;
esac

# --- F24: a missing staged-write.sh names itself, not a symlink --------------------
# agent_home_sane returning 127 (lib missing) used to die with "a parent
# is a symlink" — wrong diagnosis for a broken kit. Extract the guard
# block and drive both arms with a fixed $target.
_f24_block="$(sed -n '/#211 a F24/,/^    fi$/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh")"
# #211 b W23: first-fi end anchor — bound the extract (guard block is
# 5 lines) so anchor drift fails HERE instead of eval-ing to EOF.
if [ -n "$_f24_block" ] && [ "$(printf '%s\n' "$_f24_block" | wc -l)" -le 8 ]; then
    pass "F24 guard block extractable"
    _f24_run() {
        # $1 = define sane fn (yes|no)
        # /var/tmp path (#211 b W5): the first draft carried a real-tree
        # /home/... literal — inert (both arms are FS-free) but forbidden
        # by the sandbox shape (the inert-literal sandbox rule).
        (
            OPENCODE_USER=oc
            target=/var/tmp/opk-f24-fixture/settings.json
            die() {
                echo "die: $*"
                exit 1
            }
            if [ "$1" = yes ]; then agent_home_sane() { return 0; }; fi
            eval "$_f24_block"
            echo "NOT-REACHED"
        )
    }
    _out=$(_f24_run no) || true
    case "$_out" in
        *"die: kit file sh/staged-write.sh missing"*)
            pass "missing lib names itself (#211 a F24)"
            ;;
        *)
            fail "missing lib names itself (got: $_out)"
            ;;
    esac
    _out=$(_f24_run yes) || true
    case "$_out" in
        *NOT-REACHED*)
            pass "healthy helper passes through (#211 a F24)"
            ;;
        *)
            fail "healthy helper passes through (got: $_out)"
            ;;
    esac
else
    fail "F24 guard block extractable"
fi

# --- F26: config.sh status shows the backend row like the menu --------------------
if sed -n '/^    status)$/,/^        ;;$/p' \
    "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh" |
    tr '\n' ' ' | grep -qE 'banner +git_config_status +container_backend_status'; then
    pass "config status lists the backend row (menu parity, #211 a F26)"
else
    fail "config status lists the backend row (#211 a F26)"
fi

# --- openchamber-secure settings edit: guard inside the sudo context (#244 f W2) --
# The #244 e-S1 class fix at opk's settings-edit compound: guard and exec
# share ONE PATH (the sudo context). Static shape pins, then functional
# asymmetry arms — the compound is extracted from opk (the F24 idiom)
# and driven with PATH-fixing sudo shims over a binary farm (the
# test-tui-mode arm idiom).
OCW2_BLOCK="$(sed -n '/#244 f W2/,/^        fi$/p' "$OCCORE")"
# Bound is 38 lines: 33 (the #244 f W2 compound) + 2 for pr-00263 c C2
# (the else branch exits 1 instead of falling through to exit 0) + 3
# for the #249 isolation note (review a C2). (End anchor re-dented
# with the body by the #415 wave-1 extraction: the compound's closing
# fi sits at 8 spaces in the lib, was 12 in the bin/opk arm.)
if [ -n "$OCW2_BLOCK" ] &&
    [ "$(printf '%s\n' "$OCW2_BLOCK" | wc -l)" -le 38 ] &&
    printf '%s\n' "$OCW2_BLOCK" |
    grep -qF 'sh -c ' &&
    printf '%s\n' "$OCW2_BLOCK" |
    grep -qF 'command -v python3 >/dev/null 2>&1 && exec python3 -I "$@"'; then
    pass "settings-edit guard runs inside the sudo context (#244 f W2)"
else
    fail "settings-edit guard inside the sudo context (#244 f W2)"
fi
if printf '%s\n' "$OCW2_BLOCK" | grep -qE '^ +if command -v python3'; then
    fail "settings-edit guard is caller-side again (#244 f W2)"
else
    pass "no caller-side guard shape in the settings edit (#244 f W2)"
fi
if [ -z "$OCW2_BLOCK" ]; then
    fail "settings-edit block extractable for asymmetry arms (#244 f W2)"
elif ! command -v python3 >/dev/null 2>&1; then
    # Distinct failure surface (#244 g Q1): extraction failure and
    # the arms' python3 hard-require are different causes — one
    # label each, per the check-host make-test contract.
    fail "settings-edit asymmetry arms need python3 (check-host contract) (#244 g Q1)"
else
    OCW2="$WORK/ocw2"
    OCW2F="$OCW2/farms"
    OCW2BASE="$OCW2F/base"
    mkdir -p "$OCW2BASE"
    for _ocd in /usr/bin /bin /usr/local/bin; do
        for _ocb in "$_ocd"/*; do
            [ -e "$_ocb" ] || continue
            [ "${_ocb##*/}" = python3 ] && continue
            ln -sfn "$_ocb" "$OCW2BASE/${_ocb##*/}"
        done
    done
    # Exec contexts: arm A = base (no python3); arm B = base + the real
    # interpreter. PATH-fixing sudo shims strip -u (the suite-fake
    # idiom), then exec under the fixed PATH (the secure_path stand-in).
    OCW2FIXB="$OCW2F/fixb"
    mkdir -p "$OCW2FIXB"
    for _ocf in "$OCW2BASE"/*; do ln -sfn "$_ocf" "$OCW2FIXB/${_ocf##*/}"; done
    # Arm B adds the host's real interpreter. No absence guard here:
    # the asymmetry gate above already fails named on a python3-less
    # host, so this branch only runs with python3 present — the #955
    # guard that stood here was dead code whose comment narrated an
    # unreachable scenario (#957 a A1).
    ln -s "$(command -v python3)" "$OCW2FIXB/python3"
    mkdir -p "$OCW2F/sudo-a" "$OCW2F/sudo-b"
    cat >"$OCW2F/sudo-a/sudo" <<EOF
#!/bin/sh
while [ "\$1" = -u ]; do shift; [ "\$#" -gt 0 ] && shift; done
PATH="$OCW2BASE" exec "\$@"
EOF
    cat >"$OCW2F/sudo-b/sudo" <<EOF
#!/bin/sh
while [ "\$1" = -u ]; do shift; [ "\$#" -gt 0 ] && shift; done
PATH="$OCW2FIXB" exec "\$@"
EOF
    chmod +x "$OCW2F/sudo-a/sudo" "$OCW2F/sudo-b/sudo"
    # Caller PATHs (whole PATH, so command -v sees exactly these): arm A
    # = base + a NOISY python3 (any execution of the caller's shim is a
    # red); arm B = base only (no python3 anywhere for the caller).
    OCW2NOISY="$OCW2F/noisybin"
    mkdir -p "$OCW2NOISY"
    for _ocf in "$OCW2BASE"/*; do ln -sfn "$_ocf" "$OCW2NOISY/${_ocf##*/}"; done
    printf '#!/bin/sh\necho "ocw2-noisy-python3" >&2\nexit 9\n' >"$OCW2NOISY/python3"
    chmod +x "$OCW2NOISY/python3"
    ln -sfn "$OCW2F/sudo-a/sudo" "$OCW2NOISY/sudo"
    OCW2ABSB="$OCW2F/absbin"
    mkdir -p "$OCW2ABSB"
    for _ocf in "$OCW2BASE"/*; do ln -sfn "$_ocf" "$OCW2ABSB/${_ocf##*/}"; done
    ln -sfn "$OCW2F/sudo-b/sudo" "$OCW2ABSB/sudo"
    _ocw2_run() { # <caller-PATH-dir> — fresh fixture, eval the compound
        mkdir -p "$OCW2/case"
        printf '{ "opencodeBinary": "/home/some-user-max-mustermann/.opencode/bin/opencode", "port": 3000 }\n' \
            >"$OCW2/case/settings.json"
        (
            PATH="$1"
            export PATH
            _oc_settings="$OCW2/case/settings.json"
            _oc_settings_disp="$OCW2/case/settings.json"
            _oc_duser=devuser
            ui_success() { echo "W2:success"; }
            ui_error() { echo "W2:error:$1"; }
            eval "$OCW2_BLOCK"
        ) 2>&1
    }
    # Arm A: caller PATH has (noisy) python3, exec context none — the
    # inner guard skips silently; a caller-side guard would leak sudo's
    # not-found notice (or run the noisy shim). pr-00263 c C2: the
    # compound must also FAIL (rc 1) — it used to fall through to 0.
    _ocrc=0
    _ocout="$(_ocw2_run "$OCW2NOISY")" || _ocrc=$?
    _ocok=0
    case "$_ocout" in *W2:error:*) _ocok=$((_ocok + 1)) ;; esac
    case "$_ocout" in *"not found"* | *"ocw2-noisy-python3"*) ;; *) _ocok=$((_ocok + 1)) ;; esac
    if grep -q opencodeBinary "$OCW2/case/settings.json"; then _ocok=$((_ocok + 1)); fi
    [ "$_ocrc" -eq 1 ] && _ocok=$((_ocok + 1))
    if [ "$_ocok" -eq 4 ]; then
        pass "settings edit arm A: exec context without python3 stays silent, rc 1 (pr-00263 c C2)"
    else
        fail "settings edit arm A (#244 f W2 + pr-00263 c C2, rc=$_ocrc, got: $_ocout)"
    fi
    # Arm B: caller PATH has NO python3, exec context the real one — a
    # caller-side guard would skip the edit; the inner guard runs it
    # (the settings file itself is the proof). Success stays rc 0.
    _ocrc=0
    _ocout="$(_ocw2_run "$OCW2ABSB")" || _ocrc=$?
    if [ "$_ocrc" -eq 0 ] && printf '%s' "$_ocout" | grep -q W2:success &&
        ! grep -q opencodeBinary "$OCW2/case/settings.json" &&
        grep -q '"port": 3000' "$OCW2/case/settings.json"; then
        pass "settings edit arm B: exec-context python3 edits despite caller absence (#244 f W2)"
    else
        fail "settings edit arm B (#244 f W2, rc=$_ocrc, got: $_ocout)"
    fi
    rm -rf "$OCW2"
fi

# --- openchamber-secure settings edit: value-shaped match fails loud (#244 g S1) --
# The outer grep needle '"opencodeBinary"' can hit the literal as a
# VALUE; the edit script must not report success then (#244 g S1
# added the else-exit). Direct behavioral pins on the extracted
# heredoc script — both directions, python3 hard-required (labels
# say so; the check-host make-test contract).
OPYSCR="$(sed -n '/opk-settings-edit/,/^PYEOF$/p' "$OCCORE" | sed '1d;$d')"
if [ -z "$OPYSCR" ] || ! printf '%s\n' "$OPYSCR" | grep -qF 'del d["opencodeBinary"]' ||
    ! printf '%s\n' "$OPYSCR" | grep -qF 'sys.exit(1)'; then
    fail "settings-edit python script extractable (anchors: del d[\"opencodeBinary\"], sys.exit(1)) (#244 g S1)"
elif ! command -v python3 >/dev/null 2>&1; then
    fail "settings-edit S1 pins need python3 (check-host contract) (#244 g S1)"
else
    OCW2S1="$WORK/ocw2s1"
    mkdir -p "$OCW2S1"
    # Value-shaped match: rc != 0, SILENT (exit, not a traceback),
    # file byte-identical — no destructive write on the failure path.
    printf '{ "note": "opencodeBinary", "port": 3000 }\n' >"$OCW2S1/val.json"
    cp "$OCW2S1/val.json" "$OCW2S1/val.exp"
    _s1rc=0
    _s1out="$(printf '%s\n' "$OPYSCR" | python3 - "$OCW2S1/val.json" 2>&1)" || _s1rc=$?
    if [ "$_s1rc" -ne 0 ] && [ -z "$_s1out" ] &&
        cmp -s "$OCW2S1/val.json" "$OCW2S1/val.exp"; then
        pass "value-shaped opencodeBinary match fails silent, file untouched (#244 g S1)"
    else
        fail "value-shaped opencodeBinary match fails silent, file untouched (#244 g S1, rc=$_s1rc out=[$_s1out])"
    fi
    # Key-shaped match: rc 0, key gone, other keys preserved — the
    # S1 change must not break the success path.
    printf '{ "opencodeBinary": "/x", "port": 3000 }\n' >"$OCW2S1/key.json"
    if printf '%s\n' "$OPYSCR" | python3 - "$OCW2S1/key.json" >/dev/null 2>&1 &&
        ! grep -q opencodeBinary "$OCW2S1/key.json" &&
        grep -q '"port": 3000' "$OCW2S1/key.json"; then
        pass "key-shaped opencodeBinary removed, other keys preserved (#244 g S1)"
    else
        fail "key-shaped opencodeBinary removal (#244 g S1)"
    fi
    rm -rf "$OCW2S1"
fi

# pr-00263 a F21: the settings-edit failure message names the entry as
# key-or-value — the grep can match the literal as a VALUE, "remove the
# line" was wrong for that arm.
check_live "settings-edit failure names key-or-value (pr-00263 a F21)" "$OCCORE" -qF 'entry (key or value) by hand'

echo ""
_kit_pi=$(live_src "$OCCORE" | grep -c 'python3 -I' || true)
if [ "${_kit_pi:-0}" -ge 1 ]; then
    pass "openchamber-core's settings edit runs python3 -I ($_kit_pi found) (#249, moved with the #415 wave-1 extraction)"
else
    fail "openchamber-core must run its settings edit with python3 -I (found ${_kit_pi:-0}) (#249)"
fi
_kit_hc_pi=$(live_src "$HOCORE" | grep -c 'python3 -I' || true)
if [ "${_kit_hc_pi:-0}" -ge 1 ]; then
    pass "handover-core's opk.json reader runs python3 -I ($_kit_hc_pi found) (#249, moved with the #415 extraction)"
else
    fail "handover-core must run its opk.json reader with python3 -I (found ${_kit_hc_pi:-0}) (#249)"
fi
_kit_exec_pi=$(live_src "$OCCORE" | grep -c 'exec python3 -I' || true)
if [ "${_kit_exec_pi:-0}" -ge 1 ]; then
    pass "openchamber-core's settings-edit exec runs python3 -I (review a C2, moved with the #415 wave-1 extraction)"
else
    fail "the settings-edit exec must run python3 -I (found ${_kit_exec_pi:-0}) (review a C2)"
fi

# --- #902 D7: the openchamber opt-in stamp answers failure observed ------------
# The gate grepped the conf and BOTH write arms were bare: a dead probe
# (rc >= 2) routed like a clean no-match into the append arm (a duplicate
# policy line), and a failed write flowed through silently — opk runs
# without set -e, so the success row above never noticed. Content-anchored
# extract (awk substring needles), driven with the real ui fallback shapes
# bin/opk provides (no log() there — the shipped arms use ui_warn only).
_k902="$(work_new)"
mkdir -p "$_k902"
_k902_conf="$_k902/install.conf"
_k902_cut() { # $1 = start needle, $2 = stop needle (exclusive) over $OCCORE
    awk -v s="$1" -v t="$2" 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$OCCORE"
}
_k902_eval() { # $1 = fragment; sets _k902_out / _k902_rc
    _k902_rc=0
    _k902_out=$(sh -c '
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        ui_success() { :; }
        ui_info() { :; }
        ui_detail() { :; }
        INSTALL_CONF="$1"
        eval "$2"
    ' sh "$_k902_conf" "$1" 2>&1) || _k902_rc=$?
}
_k902_frag="$(_k902_cut 'Three-way gate + observed writes (#902 D7)' '# Leftover bypass files:')"
# Leg 1 - dead probe: INSTALL_CONF ABSENT (grep rc 2, root-safe injection,
# #902 a A7 - the probe is unsudoed, so an absent path injects rc 2 for
# every uid).
_k902_absent="$_k902/absent.conf"
rm -f "${_k902_absent:?}"
_k902_rc=0
_k902_out=$(sh -c '
    ui_warn() { echo "warn: $*"; }
    ui_error() { echo "error: $*"; }
    ui_success() { :; }
    ui_info() { :; }
    ui_detail() { :; }
    INSTALL_CONF="$1"
    eval "$2"
' sh "$_k902_absent" "$_k902_frag" 2>&1) || _k902_rc=$?
if [ "$_k902_rc" -eq 0 ] &&
    printf '%s\n' "$_k902_out" | grep -qF 'warn: could not probe ' &&
    printf '%s\n' "$_k902_out" | grep -qF 'for the openchamber policy opt-in (grep rc=2)' &&
    [ ! -e "$_k902_absent" ]; then
    pass "openchamber opt-in: a dead gate probe skips named, nothing appended (#902 D7, b B2)"
else
    fail "openchamber dead probe must skip named (rc=$_k902_rc out=$_k902_out) (#902 D7, b B2)"
fi
# Legs 2+3 - failure injection via file modes: root reads/writes through
# modes, so these two legs run only for a non-root uid (the #860 F24 guard
# shape, #902 a A7). The green leg below is root-safe and unguarded.
if [ "$(id -u)" != 0 ]; then
    printf 'DEFAULT_USER=dev\n' >"$_k902_conf"
    chmod 444 "$_k902_conf"
    _k902_eval "$_k902_frag"
    chmod 644 "$_k902_conf"
    _k902_cnt="$(grep -cF 'OPENCHAMBER_POLICY=' "$_k902_conf" || true)"
    if [ "$_k902_rc" -eq 0 ] &&
        printf '%s\n' "$_k902_out" | grep -qF 'warn: could not record the openchamber policy opt-in' &&
        [ "$_k902_cnt" = 0 ]; then
        pass "openchamber opt-in: a failing append warns, no policy line lands (#902 D7)"
    else
        fail "openchamber append failure must warn (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 D7)"
    fi
    printf 'DEFAULT_USER=dev\nOPENCHAMBER_POLICY=yes\n' >"$_k902_conf"
    chmod 444 "$_k902_conf"
    chmod u-w "$_k902"
    _k902_eval "$_k902_frag"
    chmod u+w "$_k902"
    chmod 644 "$_k902_conf"
    if [ "$_k902_rc" -eq 0 ] &&
        printf '%s\n' "$_k902_out" | grep -qF 'warn: could not re-stamp the openchamber policy opt-in' &&
        [ "$(grep -cF 'OPENCHAMBER_POLICY=yes' "$_k902_conf")" = 1 ]; then
        pass "openchamber opt-in: a failing rewrite warns, the line stays single (#902 D7)"
    else
        fail "openchamber rewrite failure must warn (rc=$_k902_rc out=$_k902_out) (#902 D7)"
    fi
else
    echo "  pin skipped: the openchamber opt-in failure legs need a non-root uid (root reads/writes through modes) (#902 a A7, b B1)"
fi
printf 'DEFAULT_USER=dev\n' >"$_k902_conf"
_k902_eval "$_k902_frag"
if [ "$_k902_rc" -eq 0 ] && [ "$(grep -cx 'OPENCHAMBER_POLICY=yes' "$_k902_conf")" = 1 ]; then
    pass "openchamber opt-in: the green append arm records the opt-in once (#902 D7)"
else
    fail "openchamber green append leg broken (rc=$_k902_rc out=$_k902_out) (#902 D7)"
fi

# --- #902 sweep: config.sh projects_add + the install.conf stage chain ---------
# projects_add's gate/append pair gets the D5/D4 treatment (dead probe skips
# named, failing tee warns and SKIPS baseline/handover/success for the
# unregistered root); the _udd stage chain is the config.sh behavioral
# exemplar for the C-group named aborts (a failing tee dies with the named
# die message, the live conf untouched).
_k902_cfg="$_k902/projects.conf"
_k902_cut_cfg() { # $1 = start needle, $2 = stop needle (exclusive) over $CONFIG
    awk -v s="$1" -v t="$2" 'f == 0 && index($0, s) { f = 1; next } f == 1 && index($0, t) { exit } f == 1 { print }' "$CONFIG"
}
_k902_eval_cfg() { # $1 = fragment; sets _k902_out / _k902_rc
    _k902_rc=0
    _k902_out=$(sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        die() { echo "die: $*"; exit 1; }
        fs_baseline_root() { : >"$1.mark-baseline"; }
        ddev_handover_root() { : >"$1.mark-handover"; }
        PROJECTS_CONF="$1"
        sudo() { "$@"; }
        for p in "$3"; do
            _p_typed="$p"  # the dual dup probe (#1168 a M2) rides this window
            eval "$2"
        done
    ' sh "$_k902_cfg" "$1" "$_k902_root" 2>&1) || _k902_rc=$?
}
_k902_frag="$(_k902_cut_cfg 'Three-way gate + observed append (#902 sweep' 'log "project added: $p')"
_k902_root="$_k902/root"
mkdir -p "$_k902_root"
# The unreadable-conf and append-failure legs inject via file modes: root
# reads/writes through modes, so they run only for a non-root uid (the #860
# F24 guard shape, #902 a A7). The missing-conf and green legs below are
# root-safe and unguarded.
if [ "$(id -u)" != 0 ]; then
    printf 'DEFAULT_USER=dev\n' >"$_k902_cfg"
    chmod 000 "$_k902_cfg"
    _k902_eval_cfg "$_k902_frag"
    chmod 644 "$_k902_cfg"
    _k902_cnt="$(grep -cF "$_k902_root" "$_k902_cfg" || true)"
    if [ "$_k902_rc" -eq 0 ] &&
        printf '%s\n' "$_k902_out" | grep -qF "warn: could not probe projects.conf for $_k902_root (grep rc=2)" &&
        [ "$_k902_cnt" = 0 ] &&
        ! printf '%s\n' "$_k902_out" | grep -qF 'success: added'; then
        pass "config add: an unreadable conf skips named, the root stays unregistered (#902 a A1)"
    else
        fail "config add unreadable probe must skip named (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 a A1)"
    fi
    printf 'DEFAULT_USER=dev\n' >"$_k902_cfg"
    chmod 444 "$_k902_cfg"
    _k902_eval_cfg "$_k902_frag"
    chmod 644 "$_k902_cfg"
    _k902_cnt="$(grep -cF "$_k902_root" "$_k902_cfg" || true)"
    if [ "$_k902_rc" -eq 0 ] &&
        printf '%s\n' "$_k902_out" | grep -qF "warn: could not register $_k902_root in projects.conf" &&
        [ "$_k902_cnt" = 0 ] &&
        [ ! -e "$_k902_root.mark-baseline" ] &&
        ! printf '%s\n' "$_k902_out" | grep -qF 'success: added'; then
        pass "config add: a failing append warns and skips baseline/handover/success (#902 sweep)"
    else
        fail "config add append failure must warn+skip (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 sweep)"
    fi
else
    echo "  pin skipped: the config-add failure legs need a non-root uid (root reads/writes through modes) (#902 a A7, b B1)"
fi
# A1 bootstrap leg: an ABSENT conf is CREATED and the root registered (the
# pre-#902 semantic the three-way gate accidentally killed; root-safe).
rm -f "${_k902_cfg:?}"
_k902_eval_cfg "$_k902_frag"
_k902_cnt="$(grep -cxF "$_k902_root" "$_k902_cfg" 2>/dev/null || true)"
_k902_cnt="${_k902_cnt:-0}"
if [ "$_k902_rc" -eq 0 ] &&
    [ "$_k902_cnt" = 1 ] &&
    [ -f "$_k902_root.mark-baseline" ] &&
    [ -f "$_k902_root.mark-handover" ] &&
    printf '%s\n' "$_k902_out" | grep -qF 'success: added'; then
    pass "config add: an absent conf is bootstrapped and the root registered (#902 a A1)"
else
    fail "config add missing-conf bootstrap broken (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 a A1)"
fi
printf 'DEFAULT_USER=dev\n' >"$_k902_cfg"
_k902_eval_cfg "$_k902_frag"
_k902_cnt="$(grep -cxF "$_k902_root" "$_k902_cfg" || true)"
if [ "$_k902_rc" -eq 0 ] &&
    [ "$_k902_cnt" = 1 ] &&
    [ -f "$_k902_root.mark-baseline" ] &&
    [ -f "$_k902_root.mark-handover" ] &&
    printf '%s\n' "$_k902_out" | grep -qF 'success: added'; then
    pass "config add: the green arm registers once and runs baseline/handover (#902 sweep)"
else
    fail "config add green leg broken (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 sweep)"
fi
printf '%s\n' "$_k902_root" >"$_k902_cfg"
rm -f "${_k902_root:?}.mark-baseline" "${_k902_root:?}.mark-handover"
_k902_eval_cfg "$_k902_frag"
_k902_cnt="$(grep -cxF "$_k902_root" "$_k902_cfg" || true)"
if [ "$_k902_rc" -eq 0 ] &&
    printf '%s\n' "$_k902_out" | grep -qF "detail: exists: $_k902_root" &&
    [ "$_k902_cnt" = 1 ] &&
    [ ! -e "$_k902_root.mark-baseline" ]; then
    pass "config add: an already-registered root skips at the gate (#902 sweep)"
else
    fail "config add exists-skip broken (rc=$_k902_rc cnt=$_k902_cnt out=$_k902_out) (#902 sweep)"
fi
_k902_udev="$_k902/udev.conf"
_k902_chain="$(awk -v s='Unique per-process temp (0.0.42e C5) — see update_install_conf_backend' -v t='cannot flip the staged install.conf into place' 'f == 0 && index($0, s) { f = 1; next } f == 1 { print } f == 1 && index($0, t) { exit }' "$CONFIG")"
# (Inclusive-stop cut: the flip-die line itself ends the balanced fragment —
# the exclusive helper would strand the leading `||` of the die arm.)
printf 'DEFAULT_USER=dev\n' >"$_k902_udev"
_k902_uc=0
_k902_uout=$(sh -c '
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    _udd_keep="DEFAULT_USER=dev"
    value=true
    INSTALL_CONF="$1"
    sudo() { "$@"; }
    eval "$2"
' sh "$_k902_udev" "$_k902_chain" 2>&1) || _k902_uc=$?
if [ "$_k902_uc" -eq 0 ] &&
    [ "$(grep -cx 'DDEV_DEV_OWNED=true' "$_k902_udev")" = 1 ] &&
    [ "$(grep -cx 'DEFAULT_USER=dev' "$_k902_udev")" = 1 ]; then
    pass "config stage chain: the green chain stages keep + stamp into the live conf (#902 sweep)"
else
    fail "config stage chain green leg broken (rc=$_k902_uc out=$_k902_uout) (#902 sweep)"
fi
printf 'DEFAULT_USER=dev\n' >"$_k902_udev"
_k902_uc=0
_k902_uout=$(sh -c '
    die() { echo "die: $*"; exit 1; }
    _tmp_track() { :; }
    _udd_keep="DEFAULT_USER=dev"
    value=true
    INSTALL_CONF="$1"
    sudo() { [ "${1:-}" = tee ] && return 1; "$@"; }
    eval "$2"
' sh "$_k902_udev" "$_k902_chain" 2>&1) || _k902_uc=$?
if [ "$_k902_uc" -ne 0 ] &&
    printf '%s\n' "$_k902_uout" | grep -qF 'die: cannot stage the install.conf rewrite' &&
    [ "$(cat "$_k902_udev")" = "DEFAULT_USER=dev" ]; then
    pass "config stage chain: a failing tee dies NAMED, the live conf untouched (#902 sweep)"
else
    fail "config stage chain failure must die named (rc=$_k902_uc out=$_k902_uout) (#902 sweep)"
fi

# Structural count pins: the remove-project chain (:610-shaped) and the
# backend chain carry the same staging/flip guards as the pinned exemplars —
# both sites of each literal must be live (a deletion at either reddens).
_k902_stage_cnt="$(grep -cF 'projects.conf staging failed' "$CONFIG" || true)"
_k902_flip_cnt="$(grep -cF 'projects.conf flip failed' "$CONFIG" || true)"
_k902_die_cnt="$(grep -cF 'cannot stage the install.conf rewrite' "$CONFIG" || true)"
if [ "$_k902_stage_cnt" = 2 ] && [ "$_k902_flip_cnt" = 1 ] && [ "$_k902_die_cnt" = 2 ]; then
    pass "config chains: every staging/flip/die guard present (remove chain both arms, backend + ddev) (#902 sweep)"
else
    fail "config chain guards drifted (stage=$_k902_stage_cnt flip=$_k902_flip_cnt die=$_k902_die_cnt) (#902 sweep)"
fi

# --- pr-01066 a A4 / issue #1067: config refusal rows render the sanitized copy --
# project_path_sane prints its own F9 refusal line (complement scrub)
# and returns 1; the callers' ui_error rows used to re-render the RAW
# refused argv one line later — the ESC byte reached the terminal
# anyway. Both writer surfaces (projects add + handover) drive against
# the LIVE functions (extract_func, rc-guarded — a drifted file must
# red as a counted FAIL, not abort-skip the suite); the refusal path
# runs before the append/baseline/success machinery (the pre-loop
# `sudo mkdir -p` still executes through the stub — a scratch no-op),
# so the stubs stay minimal. The drive sources the real path-sane.sh —
# hermetic, pure definitions.
_k1067_pa="$(extract_func "$CONFIG" projects_add)" || true
_k1067_ho="$(extract_func "$CONFIG" handover)" || true
_k1067_esc="$WORK/nosuch-root/x$(printf '\033')y"
_k1067_show="$(printf '%s' "$_k1067_esc" | tr -c 'A-Za-z0-9_./-' '?')"
if [ -z "$_k1067_pa" ] || [ -z "$_k1067_ho" ]; then
    fail "config ESC drives: extract_func came back empty (config.sh drift) — drives skipped (pr-01066 a A4)"
else
    _k1067_rc=0
    _k1067_out=$(sh -c '
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    sudo() { "$@"; }
    PROJECTS_CONF="$1"
    TARGETS="$2"
    . "$3"
    eval "$4"
    projects_add
' sh "$WORK/nosuch-projects.conf" "$_k1067_esc" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" \
        "$_k1067_pa" 2>&1) || _k1067_rc=$?
    if [ "$_k1067_rc" -eq 0 ] &&
        printf '%s' "$_k1067_out" | grep -qF "refused: '$_k1067_show' carries control characters" &&
        printf '%s' "$_k1067_out" | grep -qF "'$_k1067_show' is not a valid project root" &&
        ! printf '%s' "$_k1067_out" | grep -qF "$(printf '\033')"; then
        pass "config add: ESC argv refusal renders the sanitized copy, sibling lines agree (pr-01066 a A4)"
    else
        fail "config add ESC argv arm broken (rc=$_k1067_rc out=$(printf '%s' "$_k1067_out" | tr -d '\000-\037\177')) (pr-01066 a A4)"
    fi
    _k1067_rc=0
    _k1067_out=$(sh -c '
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    sudo() { "$@"; }
    _handover_rootless_hint() { :; }
    TARGETS="$2"
    . "$3"
    eval "$4"
    handover
' sh "$WORK/unused-projects.conf" "$_k1067_esc" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" \
        "$_k1067_ho" 2>&1) || _k1067_rc=$?
    if [ "$_k1067_rc" -eq 0 ] &&
        printf '%s' "$_k1067_out" | grep -qF "'$_k1067_show' is not a valid project root" &&
        ! printf '%s' "$_k1067_out" | grep -qF "$(printf '\033')"; then
        pass "config handover: ESC argv refusal renders the sanitized copy (pr-01066 a A4)"
    else
        fail "config handover ESC argv arm broken (rc=$_k1067_rc out=$(printf '%s' "$_k1067_out" | tr -d '\000-\037\177')) (pr-01066 a A4)"
    fi
fi

# --- issue #1051: glob characters in TARGETS are refused before the split ---
# The word-splitting consumers (projects add / remove / handover) ran the
# unquoted for split BEFORE project_path_sane — a token carrying ? * [
# was PATHNAME-EXPANDED against the current directory first, and the
# expansion (a matching sibling path) sailed past the glob gate #665
# put INSIDE path-sane. The gate now refuses the whole list at the
# function top (_targets_glob_gate). Each drive seeds the sibling the
# pattern would expand to: a glob-expanding split registers / removes /
# acts on the SIBLING — the asserts pin rc 1, the refusal row, and the
# sibling's absence from the effects (no conf registration, no conf
# rewrite, no baseline run). Drives over the LIVE functions
# (extract_func, rc-guarded), the pr-01066 a A4 stub set — the gate
# helper is extracted and defined beside the consumer so the call
# resolves to the real gate logic.
_k1051_gg="$(extract_func "$CONFIG" _targets_glob_gate)" || true
_k1051_pa="$(extract_func "$CONFIG" projects_add)" || true
_k1051_pr="$(extract_func "$CONFIG" projects_remove)" || true
_k1051_ho="$(extract_func "$CONFIG" handover)" || true
_k1051_stubs='
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    sudo() { "$@"; }
    _tmp_track() { :; }
'
if [ -z "$_k1051_gg" ] || [ -z "$_k1051_pa" ] || [ -z "$_k1051_pr" ] || [ -z "$_k1051_ho" ]; then
    fail "config glob-gate drives: extract_func came back empty (config.sh drift) — drives skipped (issue #1051)"
else
    _k1051_seed="$WORK/globadd/x/projA"
    mkdir -p "$_k1051_seed"
    _k1051_conf="$WORK/projects-1051.conf"
    _k1051_rc=0
    _k1051_out=$(sh -c '
    '"$_k1051_stubs"'
    PROJECTS_CONF="$1"
    TARGETS="$2"
    . "$3"
    eval "$4"
    eval "$5"
    projects_add
' sh "$_k1051_conf" "$WORK/globadd/x/proj?" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" \
        "$_k1051_gg" "$_k1051_pa" 2>&1) || _k1051_rc=$?
    if [ "$_k1051_rc" -eq 1 ] &&
        printf '%s' "$_k1051_out" | grep -qF 'path arguments must not contain glob characters' &&
        [ ! -e "$_k1051_conf" ]; then
        pass "config add: a glob-char target is refused before the split, the sibling match is never registered (#1051)"
    else
        fail "config add glob gate broken (rc=$_k1051_rc out=$(printf '%s' "$_k1051_out" | tr -d '\000-\037\177')) (#1051)"
    fi
    _k1051_rmseed="$WORK/globrm/x/projA"
    mkdir -p "$_k1051_rmseed"
    _k1051_rmconf="$WORK/projects-1051-remove.conf"
    printf '%s\n' "$_k1051_rmseed" >"$_k1051_rmconf"
    _k1051_rc=0
    _k1051_out=$(sh -c '
    '"$_k1051_stubs"'
    PROJECTS_CONF="$1"
    TARGETS="$2"
    . "$3"
    eval "$4"
    eval "$5"
    projects_remove
' sh "$_k1051_rmconf" "$WORK/globrm/x/proj?" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" \
        "$_k1051_gg" "$_k1051_pr" 2>&1) || _k1051_rc=$?
    if [ "$_k1051_rc" -eq 1 ] &&
        printf '%s' "$_k1051_out" | grep -qF 'path arguments must not contain glob characters' &&
        grep -qxF "$_k1051_rmseed" "$_k1051_rmconf"; then
        pass "config remove: a glob-char target is refused before the split, the seeded entry survives (#1051)"
    else
        fail "config remove glob gate broken (rc=$_k1051_rc out=$(printf '%s' "$_k1051_out" | tr -d '\000-\037\177')) (#1051)"
    fi
    _k1051_hoseed="$WORK/globho/x/projA"
    mkdir -p "$_k1051_hoseed"
    _k1051_rc=0
    _k1051_out=$(sh -c '
    '"$_k1051_stubs"'
    TARGETS="$2"
    . "$3"
    eval "$4"
    eval "$5"
    handover
' sh "$WORK/unused-1051.conf" "$WORK/globho/x/proj?" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh" \
        "$_k1051_gg" "$_k1051_ho" 2>&1) || _k1051_rc=$?
    if [ "$_k1051_rc" -eq 1 ] &&
        printf '%s' "$_k1051_out" | grep -qF 'path arguments must not contain glob characters' &&
        ! printf '%s' "$_k1051_out" | grep -qF 'config handover on'; then
        pass "config handover: a glob-char target is refused before the split, no handover run starts (#1051)"
    else
        fail "config handover glob gate broken (rc=$_k1051_rc out=$(printf '%s' "$_k1051_out" | tr -d '\000-\037\177')) (#1051)"
    fi
fi

# --- issue #1071 M1: projects_remove renders the sanitized copy -------------
# The remove path never runs project_path_sane — TARGETS is raw operator
# argv, and the loop's display rows rendered $p verbatim (the not-found
# warn, the confirm prompt, the skip detail, both NOT-removed die rows,
# the success row). The fix arms ONE display twin per loop iteration, the
# pr-01066 a A4 complement form (byte-identical with path-sane.sh's
# _pp_san); raw $p stays every gate/argv operand — the conf grep, the
# -v rewrite, the log row. Five drives, arm↔pin 1:1 over the rendered
# row classes (the issue's five rows; the skip detail rides drive 2), each
# asserting the sanitized form AND the raw byte's absence. Drive 3 also
# pins the operand half: the conf line is actually REMOVED, so raw $p did
# the grep work. Drives 2-5 use a hand-edited raw-ESC conf fixture — the
# only route a raw $p reaches the post-grep rows (the conf DISPLAY reader
# strips its rows, #1012 a A8; refresh()'s reader renders conf-derived
# values raw — the #1075 Tier-A population, different value source).
_k1071_pr="$(extract_func "$CONFIG" projects_remove)" || true
_k1071_esc="$WORK/nosuch-root/x$(printf '\033')y"
_k1071_show="$(printf '%s' "$_k1071_esc" | tr -c 'A-Za-z0-9_./-' '?')"
_k1071_conf="$WORK/projects-1071.conf"
_k1071_stubs='
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    log() { :; }
    _tmp_track() { :; }
'
if [ -z "$_k1071_pr" ]; then
    fail "projects_remove ESC drives: extract_func came back empty (config.sh drift) — drives skipped (issue #1071 M1)"
else
    # Drive 1 — the issue's named trigger: ESC argv, no conf match.
    printf '/home/some-user-max-mustermann/proj-a\n' >"$_k1071_conf"
    _k1071_rc=0
    _k1071_out=$(sh -c "
        $_k1071_stubs
        confirm() { return 1; }
        sudo() { \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1071_conf" "$_k1071_esc" "$_k1071_pr" "$WORK" 2>&1) || _k1071_rc=$?
    if [ "$_k1071_rc" -eq 0 ] &&
        printf '%s' "$_k1071_out" | grep -qF "not found: $_k1071_show" &&
        ! printf '%s' "$_k1071_out" | grep -qF "$(printf '\033')"; then
        pass "config projects remove: not-found row renders the sanitized copy (issue #1071 M1)"
    else
        fail "projects remove not-found arm broken (rc=$_k1071_rc out=$(printf '%s' "$_k1071_out" | tr -d '\000-\037\177')) (issue #1071 M1)"
    fi
    # Drive 2 — confirm prompt + skip detail over the raw-ESC conf match.
    printf '%s\n' "$_k1071_esc" >"$_k1071_conf"
    _k1071_rc=0
    _k1071_out=$(sh -c "
        $_k1071_stubs
        confirm() { echo \"confirm: \$*\"; return 1; }
        sudo() { \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1071_conf" "$_k1071_esc" "$_k1071_pr" "$WORK" 2>&1) || _k1071_rc=$?
    if [ "$_k1071_rc" -eq 0 ] &&
        printf '%s' "$_k1071_out" | grep -qF "confirm: Remove '$_k1071_show' from projects.conf?" &&
        printf '%s' "$_k1071_out" | grep -qF "detail: skip $_k1071_show" &&
        ! printf '%s' "$_k1071_out" | grep -qF "$(printf '\033')"; then
        pass "config projects remove: confirm + skip rows render the sanitized copy (issue #1071 M1)"
    else
        fail "projects remove confirm/skip arm broken (rc=$_k1071_rc out=$(printf '%s' "$_k1071_out" | tr -d '\000-\037\177')) (issue #1071 M1)"
    fi
    # Drive 3 — success row + the operand half: raw $p removed the line.
    printf '%s\n' "$_k1071_esc" >"$_k1071_conf"
    _k1071_rc=0
    _k1071_out=$(sh -c "
        $_k1071_stubs
        confirm() { return 0; }
        sudo() { \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1071_conf" "$_k1071_esc" "$_k1071_pr" "$WORK" 2>&1) || _k1071_rc=$?
    if [ "$_k1071_rc" -eq 0 ] &&
        printf '%s' "$_k1071_out" | grep -qF "success: removed $_k1071_show" &&
        [ -f "$_k1071_conf" ] && [ ! -s "$_k1071_conf" ] &&
        ! printf '%s' "$_k1071_out" | grep -qF "$(printf '\033')"; then
        pass "config projects remove: success row sanitized + raw argv still did the rewrite (issue #1071 M1)"
    else
        fail "projects remove success arm broken (rc=$_k1071_rc out=$(printf '%s' "$_k1071_out" | tr -d '\000-\037\177')) (issue #1071 M1)"
    fi
    # Drive 4 — planted-directory die (#1043/#1045 a S1 arm): the sudo
    # stub flips `test -d` true from the SECOND call (entry gate passes,
    # the per-flip re-probe fires the die before any rewrite).
    printf '%s\n' "$_k1071_esc" >"$_k1071_conf"
    _k1071_rc=0
    _k1071_out=$(sh -c "
        $_k1071_stubs
        confirm() { return 0; }
        _sd_n=0
        sudo() {
            if [ \"\$1\" = \"test\" ] && [ \"\$2\" = \"-d\" ]; then
                _sd_n=\$((_sd_n + 1))
                [ \"\$_sd_n\" -ge 2 ]
                return
            fi
            \"\$@\"
        }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1071_conf" "$_k1071_esc" "$_k1071_pr" "$WORK" 2>&1) || _k1071_rc=$?
    if [ "$_k1071_rc" -eq 1 ] &&
        printf '%s' "$_k1071_out" | grep -qF "it is a directory) — '$_k1071_show' NOT removed" &&
        grep -qF "$(printf '\033')" "$_k1071_conf" &&
        ! printf '%s' "$_k1071_out" | grep -qF "$(printf '\033')"; then
        pass "config projects remove: planted-dir die row renders the sanitized copy, conf untouched (issue #1071 M1)"
    else
        fail "projects remove planted-dir die arm broken (rc=$_k1071_rc out=$(printf '%s' "$_k1071_out" | tr -d '\000-\037\177')) (issue #1071 M1)"
    fi
    # Drive 5 — grep-rc die (0.0.39h F4 arm): sudo grep fails rc 2, the
    # die fires before the staging temp exists.
    printf '%s\n' "$_k1071_esc" >"$_k1071_conf"
    _k1071_rc=0
    _k1071_out=$(sh -c "
        $_k1071_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then return 2; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1071_conf" "$_k1071_esc" "$_k1071_pr" "$WORK" 2>&1) || _k1071_rc=$?
    if [ "$_k1071_rc" -eq 1 ] &&
        printf '%s' "$_k1071_out" | grep -qF "(grep rc 2) — '$_k1071_show' NOT removed" &&
        grep -qF "$(printf '\033')" "$_k1071_conf" &&
        ! printf '%s' "$_k1071_out" | grep -qF "$(printf '\033')"; then
        pass "config projects remove: grep-rc die row renders the sanitized copy, conf untouched (issue #1071 M1)"
    else
        fail "projects remove grep-rc die arm broken (rc=$_k1071_rc out=$(printf '%s' "$_k1071_out" | tr -d '\000-\037\177')) (issue #1071 M1)"
    fi
fi

# --- #1048: projects_remove's rc-1 masquerade split ------------------------------
# The sudo-wrapped keep-read's rc 1 is two-valued: grep's designed
# empty-match arm (last project removed, 0.0.39g C3) vs a sudo FAILURE
# rc 1 (auth expiry, or an asymmetric sudoers fragment refusing grep) —
# the masquerade flipped an EMPTY file over projects.conf with a success
# row (every registration wiped, rc 0). The fix splits them by the
# stderr side file: grep writes no stderr at rc 1, sudo writes a
# diagnostic on every failure. Two drives off the #1071 drive shape:
# the masquerade arm (rc 1 + stderr diagnostic → named refusal, conf
# untouched, no success row) and the designed arm (rc 1 + empty stderr
# → the benign empty flip survives, success row, conf emptied).
_k1048_pr="$(extract_func "$CONFIG" projects_remove)" || true
_k1048_conf="$WORK/projects-1048.conf"
_k1048_entry='/home/some-user-max-mustermann/only-project'
_k1048_stubs='
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    log() { :; }
    _tmp_track() { :; }
'
if [ -z "$_k1048_pr" ]; then
    fail "projects_remove #1048 drives: extract_func came back empty (config.sh drift) — drives skipped (issue #1048)"
else
    # Drive 1 — the masquerade: sudo grep fails rc 1 WITH a diagnostic
    # (the shipped redirect routes it into the side file). The die must
    # fire BEFORE staging: the conf keeps the entry, no success row,
    # the diagnostic renders in the die row.
    printf '%s\n' "$_k1048_entry" >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(sh -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then printf '%s' 'sudo: grep: command not allowed' >&2; return 1; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1048_conf" "$_k1048_entry" "$_k1048_pr" "$WORK" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 1 ] &&
        printf '%s' "$_k1048_out" | grep -qF "(rc 1 with error output: sudo: grep: command not allowed)" &&
        printf '%s' "$_k1048_out" | grep -qF "'$_k1048_entry' NOT removed" &&
        grep -qF "$_k1048_entry" "$_k1048_conf" &&
        ! printf '%s' "$_k1048_out" | grep -qF "success: removed"; then
        pass "config projects remove: sudo-failure rc 1 dies named before staging, conf untouched (issue #1048)"
    else
        fail "projects remove rc-1 masquerade arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048)"
    fi
    # Drive 2 — the designed arm survives the split: sudo grep rc 1 with
    # an EMPTY side file (grep writes none at rc 1) stays benign — the
    # empty flip, success row, conf emptied (0.0.39g C3).
    printf '%s\n' "$_k1048_entry" >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(sh -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then return 1; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1048_conf" "$_k1048_entry" "$_k1048_pr" "$WORK" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 0 ] &&
        printf '%s' "$_k1048_out" | grep -qF "success: removed $_k1048_entry" &&
        [ -f "$_k1048_conf" ] && [ ! -s "$_k1048_conf" ]; then
        pass "config projects remove: designed rc 1 (empty stderr) stays benign — last-project empty flip (issue #1048)"
    else
        fail "projects remove designed rc-1 arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048)"
    fi
    # Drive 3 — the mktemp-failure refusal (#1148 a Q3 arm): TMPDIR
    # pinned at a nonexistent dir — mktemp fails, the whole run refuses
    # named BEFORE the loop, conf untouched.
    printf '%s\n' "$_k1048_entry" >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(sh -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1048_conf" "$_k1048_entry" "$_k1048_pr" "$WORK/nosuch-dir-1048" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 1 ] &&
        printf '%s' "$_k1048_out" | grep -qF "mktemp failed (is \$TMPDIR writable?) — projects.conf entries NOT removed" &&
        grep -qF "$_k1048_entry" "$_k1048_conf"; then
        pass "config projects remove: mktemp failure refuses the whole run named (issue #1048 / #1148 a Q3)"
    else
        fail "projects remove mktemp-failure arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048 / #1148 a Q3)"
    fi
    # Drive 4 — the missing-side-file die (#1148 a S3 arm): the sudo stub
    # deletes the side file after the read's redirect opened it (the
    # same-UID window the leg exists for; the deleted file is NOT
    # recreated — the redirect already ran). Production reaches the
    # rc-1-with-ambiguous-side-file states through DENIED opens (the
    # sentinel leg catches those — drive 5); this leg covers the
    # post-open deletion. rc 1 with the side file gone must refuse the
    # ambiguous empty match, never flip an empty file.
    printf '%s\n' "$_k1048_entry" >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(sh -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then rm -f \"\${TMPDIR:?}\"/tmp.*; return 1; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1048_conf" "$_k1048_entry" "$_k1048_pr" "$WORK" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 1 ] &&
        printf '%s' "$_k1048_out" | grep -qF "rc 1 with the side file missing — refusing the ambiguous empty match" &&
        grep -qF "$_k1048_entry" "$_k1048_conf" &&
        ! printf '%s' "$_k1048_out" | grep -qF "success: removed"; then
        pass "config projects remove: rc 1 with a missing side file refuses the ambiguous empty match (issue #1048 / #1148 a S3)"
    else
        fail "projects remove missing-side-file arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048 / #1148 a S3)"
    fi
    # Drive 5 — the unopened-side-file die (#1148 b D1 arm): the sudo
    # stub re-seeds the sentinel AFTER the read's redirect truncated it,
    # handing the classification the exact denied-open state production
    # reaches under bash-as-sh when the redirect-open is refused
    # (present, sentinel-intact, rc 1 — dash lands rc 2 at the rc>=2
    # arm). The unopened read must refuse the ambiguous empty match.
    printf '%s\n' "$_k1048_entry" >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(sh -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then for _f in \"\${TMPDIR:?}\"/tmp.*; do printf 'opk-projects-err-sentinel' > \"\$_f\"; done; return 1; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " sh "$_k1048_conf" "$_k1048_entry" "$_k1048_pr" "$WORK" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 1 ] &&
        printf '%s' "$_k1048_out" | grep -qF "rc 1 with the side file unopened — refusing the ambiguous empty match" &&
        grep -qF "$_k1048_entry" "$_k1048_conf" &&
        ! printf '%s' "$_k1048_out" | grep -qF "success: removed"; then
        pass "config projects remove: rc 1 with an intact sentinel refuses the unopened read (issue #1048 / #1148 b D1)"
    else
        fail "projects remove unopened-side-file arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048 / #1148 b D1)"
    fi
    # Drive 6 — the iteration>=2 masquerade (#1148 c H1/F1 arm), driven
    # under BASH (the denied redirect-open lands rc 1 only there; dash
    # lands rc 2 and dies at the rc>=2 arm): three projects, two
    # targets — iteration 1 removes proj-a through the real grep, the
    # stub makes the side file unwritable for the later opens, and
    # iteration 2's seed must refuse named BEFORE any flip. The
    # untargeted /home/proj-c MUST survive; fix wave b's per-run seed
    # wiped every registration in this exact shape (round c's execution
    # proof, three independent harnesses).
    printf '/home/proj-a\n/home/proj-b\n/home/proj-c\n' >"$_k1048_conf"
    _k1048_rc=0
    _k1048_out=$(bash -c "
        $_k1048_stubs
        confirm() { return 0; }
        sudo() { if [ \"\$1\" = \"grep\" ]; then chmod 0400 \"\${TMPDIR:?}\"/tmp.* 2>/dev/null; \"\$@\"; return \$?; fi; \"\$@\"; }
        PROJECTS_CONF=\"\$1\"
        TARGETS=\"\$2\"
        TMPDIR=\"\$4\"
        export TMPDIR
        eval \"\$3\"
        projects_remove
    " bash "$_k1048_conf" "/home/proj-a
/home/proj-b" "$_k1048_pr" "$WORK" 2>&1) || _k1048_rc=$?
    if [ "$_k1048_rc" -eq 1 ] &&
        printf '%s' "$_k1048_out" | grep -qF "cannot seed the stderr side file — the read cannot be classified safely, '/home/proj-b' NOT removed" &&
        grep -qF '/home/proj-b' "$_k1048_conf" &&
        grep -qF '/home/proj-c' "$_k1048_conf" &&
        ! printf '%s' "$_k1048_out" | grep -qF "success: removed /home/proj-b"; then
        pass "config projects remove: the per-iteration seed refuses iteration 2's denied open — untargeted entries survive (issue #1048 / #1148 c H1+F1)"
    else
        fail "projects remove iteration-2 seed arm broken (rc=$_k1048_rc out=$(printf '%s' "$_k1048_out" | tr -d '\000-\037\177')) (issue #1048 / #1148 c H1+F1)"
    fi
fi

# --- #1075 Tier A: refresh()'s conf-reader skip rows render the twin ---------------
# pr-01080 C6: the seven `skip $p` refusal rows of refresh()'s projects.conf
# reader interpolated the conf line raw — the form gates refuse only
# dot/segment/whitespace/glob shapes, so quotes, backticks, $ and control
# bytes passed them (a different value source than projects_remove's argv:
# the conf is root-owned, hand-editable). One twin at the loop head arms
# all seven rows; the raw $p stays every gate and acting operand. Arm +
# row pins, then three drives: the form-gate row (relative ESC spelling),
# the scratch-prefix row (absolute ESC spelling, directory planted so the
# existence gate passes), and the trailing-slash spelling (the twin
# renders the ORIGINAL conf spelling — the strip further down is a
# normalization the display does not follow).
check_live "config refresh arms the conf-reader rows with a display twin (#1075 Tier A, pr-01080 C6)" \
    "$CONFIG" -Fq '_rf_show="$(printf'
check_live "refresh row: not-absolute fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (not an absolute project path)'
check_live "refresh row: malformed fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (malformed project path'
check_live "refresh row: agent-home fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (agent home — never a project root)'
check_live "refresh row: kit-surface fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (the kit'"'"'s own $_rf_kit_surface'
check_live "refresh row: symlink fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (symlink — register the target directory instead)'
check_live "refresh row: system-path fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (system path — never a project root)'
check_live "refresh row: scratch-prefix fragment renders the twin (#1075 Tier A)" \
    "$CONFIG" -Fq 'skip $_rf_show (scratch prefix — never a project root)'
_rf_refresh="$(extract_func "$CONFIG" refresh)" || true
if [ -n "$_rf_refresh" ]; then
    _rf_conf="$WORK/projects-rf1075.conf"
    _rf_run() { # <conf-line> — drive refresh() over ONE conf line
        printf '%s\n' "$1" >"$_rf_conf"
        sh -c "
            $_k1071_stubs
            fs_baseline_root() { :; }
            ddev_handover_root() { :; }
            OPENCODE_USER=rf-agent-1075
            OPENCODE_GROUP=rf-group-1075
            PROJECTS_CONF=\"\$1\"
            eval \"\$2\"
            refresh
        " sh "$_rf_conf" "$_rf_refresh" 2>&1
    }
    _rf_esc="rel$(printf '\033')path"
    _rf_out="$(_rf_run "$_rf_esc")"
    if printf '%s' "$_rf_out" | grep -qF "warn: skip rel?path (not an absolute project path)" &&
        ! printf '%s' "$_rf_out" | grep -q "$(printf '\033')"; then
        pass "config refresh: relative ESC conf line renders the scrubbed skip row (#1075 Tier A)"
    else
        fail "config refresh form-gate scrub leg failed (out=$(printf '%s' "$_rf_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
    fi
    mkdir -p "$WORK/rf1075/x$(printf '\033')y"
    _rf_esc2="$WORK/rf1075/x$(printf '\033')y"
    _rf_out="$(_rf_run "$_rf_esc2")"
    if printf '%s' "$_rf_out" | grep -qF "warn: skip $WORK/rf1075/x?y (scratch prefix — never a project root)" &&
        ! printf '%s' "$_rf_out" | grep -q "$(printf '\033')"; then
        pass "config refresh: ESC conf line renders the scrubbed scratch-prefix row (#1075 Tier A)"
    else
        fail "config refresh scratch-prefix scrub leg failed (out=$(printf '%s' "$_rf_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
    fi
    mkdir -p "$WORK/rf1075/slash"
    _rf_out="$(_rf_run "$WORK/rf1075/slash/")"
    if printf '%s' "$_rf_out" | grep -qF "warn: skip $WORK/rf1075/slash/ (scratch prefix — never a project root)"; then
        pass "config refresh: the twin renders the ORIGINAL conf spelling (trailing slash kept) (#1075 Tier A)"
    else
        fail "config refresh original-spelling leg failed (out=$(printf '%s' "$_rf_out" | tr -d '\000-\037\177')) (#1075 Tier A)"
    fi
    rm -rf "${WORK:?}/rf1075"
else
    fail "config refresh extractable (#1075 Tier A drives skipped)"
fi

# --- #1076 pr 3: bin/opk's DDEV_WIN_HOSTS seam rows ---------------------------
check_live "opk hosts twin assigned (construct pin, #1076 pr 3)" \
    "$KIT" -Fq '_khm_hosts_show="$(printf'
check_live "opk already-present row renders the twin (row pin, #1076 pr 3)" \
    "$KIT" -Fq 'all ddev hostnames already in $_khm_hosts_show'
check_live "opk missing-from row renders the twin (row pin, #1076 pr 3)" \
    "$KIT" -Fq 'missing from $_khm_hosts_show:'

# --- #1076 pr 3: config.sh's pairing-guard literal + the add-flow log spot ---
check_live "config guard twin assigned (construct pin, #1076 pr 3)" \
    "$CONFIG_SH" -Fq '_cup_disp="$(printf'
check_live "config guard row renders the twin (row pin, #1076 pr 3)" \
    "$CONFIG_SH" -Fq "function '\$_cup_disp' missing"
# Log spot pin: the remove flow's success row through the REAL log() (no
# stub — stubs bypass the channel scrub; the _1076_log_out shape).
# projects_remove never runs project_path_sane (TARGETS is raw operator
# argv — the #1071 M1 note), so hostile bytes genuinely ride $p here: the
# scratch conf carries the same hostile line, the grep -vxF flip removes
# it, and the scrubbed row must land in LOG_FILE. The double
# LOG_DIR/LOG_FILE set is load-bearing (log.sh resets both at source
# time).
_kp6_pr="$(extract_func "$CONFIG" projects_remove)" || true
if [ -n "$_kp6_pr" ]; then
    KP6LOG="$WORK/pr3-log"
    mkdir -p "$KP6LOG/log"
    _kp6_p="$WORK/pr3$(printf '\033')proj"
    printf '%s\n' "$_kp6_p" >"$KP6LOG/projects.conf"
    _kp6_out=$(sh -c '
    ui_error() { echo "error: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_detail() { echo "detail: $*"; }
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    confirm() { return 0; }
    _tmp_track() { :; }
    sudo() { "$@"; }
    LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
    . "$4/sh/log.sh"
    LOG_DIR="$1/log" LOG_FILE="$1/log/kit.log"
    PROJECTS_CONF="$1/projects.conf"
    TARGETS="$2"
    TMPDIR="$5"
    export TMPDIR
    eval "$3"
    projects_remove
' sh "$KP6LOG" "$_kp6_p" "$_kp6_pr" \
        "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib" "$WORK" 2>&1) || true
    if grep -qF 'project removed: ' "$KP6LOG/log/kit.log" 2>/dev/null &&
        ! grep -q "$(printf '\033')" "$KP6LOG/log/kit.log" 2>/dev/null; then
        pass "log spot pin: the project-removed row lands scrubbed in LOG_FILE through the real loop (hostile argv rides \$p) (#1076 pr 3)"
    else
        fail "log spot pin failed (config project-removed row, out=$(printf '%s' "$_kp6_out" | tr -d '\000-\037\177' | head -3)) (#1076 pr 3)"
    fi
else
    fail "log spot pin: projects_remove not extractable (#1076 pr 3)"
fi

# --- #1076 pr 3: handover-core's Tier-A ESC drives (per-site behavioral) ------
# The operator-argv fold: every refusal arm renders the twin of the value
# that FAILED its gate. The drives plant an ESC byte at the argv/policy
# seam and run the REAL flows — each arm asserts the scrubbed row AND no
# raw ESC anywhere in the output (the discrimination: reverting a row to
# its raw operand reds the no-raw-ESC leg). The walk-loop arms drive the
# #422 executor-loop extraction with ESC-named fixtures.
HO6_ESC="$(printf '\033')"

# 1. slash/dotdot arm ($ ho_a twin)
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "$WORK/ho6${HO6_ESC}tree/sub/" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: '$WORK/ho6tree/sub/' carries a slash/dotdot path form" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the slash/dotdot refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: slash/dotdot arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 2. dash-leading arm ($ ho_a twin, both spellings in the row)
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "-x${HO6_ESC}y" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: '-xy' starts with a dash — pass it as './-xy'" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the dash refusal renders the scrubbed operand in both spellings (#1076 pr 3)"
else
    fail "pr3 ESC drive: dash arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 3. system-path arm ($ ho_np twin — realpath-normalized operand)
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "/etc/ho6${HO6_ESC}sys" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: refusing system path '/etc/ho6sys'" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the system-path refusal renders the scrubbed normalized operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: system-path arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 4. whole-home arm ($ ho_np twin)
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "/home/ho6${HO6_ESC}u" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: refusing whole home directory '/home/ho6u'" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the whole-home refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: whole-home arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 4b. whole-home getent twin (#1214): the relocated-developer-home
# spelling — DEFAULT_USER's passwd home is the refused operand even
# though it is not a /home child (the literal case above cannot see
# it). Arm discrimination: on hosts whose developer home IS a /home
# child the literal arm would refuse first with the OTHER row, so the
# drive stubs getent (PATH prefix — the stat-stub idiom: the real
# binary baked absolute, unquoted delimiter, every $ escaped) to
# answer the DEFAULT_USER query with a scratch home; every other
# getent call passes through. The refusal row's passwd phrase proves
# the twin's arm fired, never the literal one.
_ho1214_real="$(command -v getent || true)"
if [ "$(id -u)" != 0 ] && [ -n "$_ho1214_real" ]; then
    mkdir -p "$WORK/ho1214bin" "$WORK/ho1214real"
    ln -s "$WORK/ho1214real" "$WORK/ho1214home"
    cat >"$WORK/ho1214bin/getent" <<EOF
#!/bin/sh
if [ "\$1" = passwd ] && [ "\$2" = "$(id -un)" ]; then
    echo "$(id -un):x:424242:424242:stub,,,:$WORK/ho1214home:/bin/false"
else
    exec $_ho1214_real "\$@"
fi
EOF
    chmod +x "$WORK/ho1214bin/getent"
    _ho1214_needle="handover: refusing whole home directory '$WORK/ho1214real' (the developer's passwd home)"
    for _ho1214_op in "$WORK/ho1214home" "$WORK/ho1214real"; do
        case "$_ho1214_op" in
            *ho1214home) _ho1214_kind=alias ;;
            *) _ho1214_kind=physical ;;
        esac
        _ho6_out="$(PATH="$WORK/ho1214bin:$PATH" OPK_INSTALL_CONF="$WORK/install.conf" \
            "$BIN/opk" handover me "$_ho1214_op" 2>&1)" || true
        if printf '%s' "$_ho6_out" | grep -qF "$_ho1214_needle" &&
            ! printf '%s' "$_ho6_out" | grep -qF 'no such path'; then
            pass "handover: the symlinked passwd home refuses through the twin ($_ho1214_kind operand) (#1214, #1290 a M1)"
        else
            fail "handover: whole-home getent twin broken (operand=$_ho1214_op got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1214, #1290 a M1)"
        fi
    done
    # The lexical leg's own drive (#1290 b B1): the symlinked fixture
    # above resolves BOTH operands through the resolved leg on any host
    # where realpath works — the lexical compare is only independently
    # exercised in its documented degrade situation (realpath absent or
    # failing: `_ho_np` falls back to the raw operand at the
    # normalization, `_ho_dh_res` empties, the lexical leg is the one
    # refusal left). The drive stubs BOTH binaries: getent answers a
    # plain passwd home, the realpath stub fails — deleting the lexical
    # leg makes this drive lose its refusal (progress past the gates).
    mkdir -p "$WORK/ho1214plain" "$WORK/ho1214bin2"
    cat >"$WORK/ho1214bin2/getent" <<EOF
#!/bin/sh
if [ "\$1" = passwd ] && [ "\$2" = "$(id -un)" ]; then
    echo "$(id -un):x:424242:424242:stub,,,:$WORK/ho1214plain:/bin/false"
else
    exec $_ho1214_real "\$@"
fi
EOF
    printf '#!/bin/sh\nexit 1\n' >"$WORK/ho1214bin2/realpath"
    chmod +x "$WORK/ho1214bin2/getent" "$WORK/ho1214bin2/realpath"
    _ho6_out="$(PATH="$WORK/ho1214bin2:$PATH" OPK_INSTALL_CONF="$WORK/install.conf" \
        "$BIN/opk" handover me "$WORK/ho1214plain" 2>&1)" || true
    if printf '%s' "$_ho6_out" | grep -qF "handover: refusing whole home directory '$WORK/ho1214plain' (the developer's passwd home)" &&
        ! printf '%s' "$_ho6_out" | grep -qF 'no such path'; then
        pass "handover: the twin's lexical leg refuses alone in the realpath-degrade situation (#1290 b B1)"
    else
        fail "handover: whole-home twin lexical leg broken in the degrade situation (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1290 b B1)"
    fi
else
    echo "skip: handover whole-home getent twin did not run (root, or getent unavailable) (#1214)"
fi

# 5. .git pointer arm ($ ho_np twin)
mkdir -p "$WORK/ho6${HO6_ESC}repo"
: >"$WORK/ho6${HO6_ESC}repo/.git"
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "$WORK/ho6${HO6_ESC}repo/.git" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: refusing .git pointer '$WORK/ho6repo/.git'" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the .git-pointer refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: .git-pointer arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 6. no-such-path arm ($ ho_a twin)
_ho6_out="$(OPK_INSTALL_CONF="$WORK/install.conf" "$BIN/opk" handover me \
    "$WORK/ho6${HO6_ESC}missing" 2>&1)" || true
if printf '%s' "$_ho6_out" | grep -qF "handover: no such path: $WORK/ho6missing" &&
    ! printf '%s' "$_ho6_out" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the no-such-path refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: no-such-path arm broken (got: $(printf '%s' "$_ho6_out" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# 7. the declared-tree rows are VACUOUS-TODAY for hostile bytes and stay
#    pin-covered only: the argv operand side can never match a declared
#    tree while carrying an ESC (the realpath match forces identical
#    spellings, the form gates pass ESC but the match still fails), and
#    the policy side is parser-gated (the opk.json read refuses control
#    bytes — the "unreadable" warn arm). The twins are defense-in-depth
#    against a writer/reader regression; the existing clean-value drives
#    (the belt-skip rows, the warn row) cover the render arms.
#    The walk-loop arms ($ ho_a twin — the _ho_show complement twin, ESC
#    renders as '?'): symlink refuse, chain refuse, both walk-failure
#    rows — the #422 executor-loop extraction with ESC-named fixtures.
#    The chown/chmod shims log (the W1 drive shape); the failing-shim
#    variant makes both walks fail so the handover-failed rows fire.
_ho6_pin="$(work_new)"
mkdir -p "$_ho6_pin/bin"
printf '#!/bin/sh\necho "chown $*" >> "$HO_LOG"\n' >"$_ho6_pin/bin/chown"
printf '#!/bin/sh\necho "chmod $*" >> "$HO_LOG"\n' >"$_ho6_pin/bin/chmod"
chmod +x "$_ho6_pin/bin/chown" "$_ho6_pin/bin/chmod"
_ho6_loop_run() { # <target> <operand> -> stderr capture of one loop pass
    _ho6_tgt="$1"
    _ho6_op="$2"
    rm -f "${_ho6_pin:?}/err"
    # Extraction-emptiness guard (#1119 c C1, the 2343 shape): a
    # drifted lib would inline nothing — the walk call dies rc 127
    # inside `! _ho_chain_sane`, `!` makes the refuse branch run and
    # print exactly the chain-refusal leg's grep target, and that leg
    # greens over a lib that never ran the walk. Fail loud on any
    # empty extraction, naming the drifted member.
    _ho6_fn_sane="$(extract_func "$HOCORE" _ho_chain_sane)"
    _ho6_fn_show="$(extract_func "$HOCORE" _ho_show)"
    _ho6_fn_gwalk="$(extract_func "$HOCORE" _ho_gwalk)"
    _ho6_fn_owalk="$(extract_func "$HOCORE" _ho_owalk)"
    for _ho6_chk in "_ho_chain_sane:$_ho6_fn_sane" "_ho_show:$_ho6_fn_show" \
        "_ho_gwalk:$_ho6_fn_gwalk" "_ho_owalk:$_ho6_fn_owalk"; do
        if [ -z "${_ho6_chk#*:}" ]; then
            echo "executor loop (ho6): extract_func came back empty (${_ho6_chk%%:*} drift) — drive skipped (#1119 c C1)" >&2
            return 1
        fi
    done
    HO_LOG="$_ho6_pin/log" _ho_target="$_ho6_tgt" _ho_user="$(id -un)" \
    _ho_group="$(id -gn)" _ho_rc=0 \
    PATH="$_ho6_pin/bin:$PATH" sh -c "$(
        printf 'ui_info() { :; }\nui_error() { echo "$1" >&2; }\nset -- "%s"\n' "$_ho6_op"
        printf '%s\n' "$_ho6_fn_sane"
        printf '%s\n' "$_ho6_fn_show"
        printf '%s\n' "$_ho6_fn_gwalk"
        printf '%s\n' "$_ho6_fn_owalk"
        _ho_extract
    )" >/dev/null 2>"$_ho6_pin/err" || true
    cat "${_ho6_pin:?}/err" 2>/dev/null
}
mkdir -p "$WORK/ho6${HO6_ESC}real/tree"
ln -s "$WORK/ho6${HO6_ESC}real" "$WORK/ho6${HO6_ESC}link"
_ho6_err="$(_ho6_loop_run opencode "$WORK/ho6${HO6_ESC}link")" || true
if printf '%s' "$_ho6_err" | grep -qF "handover: '$WORK/ho6?link' is a symlink — refusing" &&
    ! printf '%s' "$_ho6_err" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the walk-loop symlink refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: walk symlink-refusal arm broken (got: $(printf '%s' "$_ho6_err" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi
_ho6_err="$(_ho6_loop_run opencode "$WORK/ho6${HO6_ESC}link/tree")" || true
if printf '%s' "$_ho6_err" | grep -qF "handover: '$WORK/ho6?link/tree' crosses a symlinked path component — refusing" &&
    ! printf '%s' "$_ho6_err" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the walk-loop chain refusal renders the scrubbed operand (#1076 pr 3)"
else
    fail "pr3 ESC drive: walk chain-refusal arm broken (got: $(printf '%s' "$_ho6_err" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi
# the walk-failure rows: a failing chown shim fails every walk entry —
# both directions render "handover failed: <scrubbed operand>"
printf '#!/bin/sh\nexit 1\n' >"$_ho6_pin/bin/chown"
chmod +x "$_ho6_pin/bin/chown"
mkdir -p "$WORK/ho6${HO6_ESC}fail/tree"
_ho6_err="$(_ho6_loop_run opencode "$WORK/ho6${HO6_ESC}fail/tree")" || true
if printf '%s' "$_ho6_err" | grep -qF "handover failed: $WORK/ho6?fail/tree" &&
    ! printf '%s' "$_ho6_err" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the walk-failure row renders the scrubbed operand (opencode arm, #1076 pr 3)"
else
    fail "pr3 ESC drive: walk-failure opencode arm broken (got: $(printf '%s' "$_ho6_err" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi
_ho6_err="$(_ho6_loop_run me "$WORK/ho6${HO6_ESC}fail/tree")" || true
if printf '%s' "$_ho6_err" | grep -qF "handover failed: $WORK/ho6?fail/tree" &&
    ! printf '%s' "$_ho6_err" | grep -q "$HO6_ESC"; then
    pass "pr3 ESC drive: the walk-failure row renders the scrubbed operand (me arm, #1076 pr 3)"
else
    fail "pr3 ESC drive: walk-failure me arm broken (got: $(printf '%s' "$_ho6_err" | tr -d '\000-\037\177')) (#1076 pr 3)"
fi

# row pins for the fold's rows the drives above (and the existing
# clean-value drives) cover behaviorally, plus the count-2 pairs.
check_live "pr3: sealed-counter row renders the twin (row pin, #1076 pr 3)" \
    "$HOCORE" -Fq 'would leave $_hsn_n_disp sealed .git pointer(s) untouched'
check_live "pr3: declared-tree warn row renders the twins (row pin, #1076 pr 3)" \
    "$HOCORE" -Fq "takes back the declared container tree '\$_ho_decl_show'"
_ho6_n="$(live_src "$HOCORE" | grep -cF '_ho_a_show="$(printf' || true)"
if [ "$_ho6_n" = 2 ]; then
    pass "pr3: both inline argv twins assigned (validation loop + declared-tree loop, count pin 2, #1076 pr 3)"
else
    fail "pr3: inline argv twins: $_ho6_n of 2 present (#1076 pr 3)"
fi
_ho6_n="$(live_src "$HOCORE" | grep -cF 'handover failed: $_ho_a_show' || true)"
if [ "$_ho6_n" = 2 ]; then
    pass "pr3: both walk-failure rows render the twin (count pin 2, #1076 pr 3)"
else
    fail "pr3: walk-failure rows: $_ho6_n of 2 carry the twin spelling (#1076 pr 3)"
fi
_ho6_n="$(live_src "$HOCORE" | grep -cF "declared path '\$_ho_decl_show' skipped" || true)"
if [ "$_ho6_n" = 2 ]; then
    pass "pr3: both belt-skip rows render the twin (count pin 2, #1076 pr 3)"
else
    fail "pr3: belt-skip rows: $_ho6_n of 2 carry the twin spelling (#1076 pr 3)"
fi
check_live "pr3: loop-B argv twin assigned (construct pin, #1076 pr 3)" \
    "$HOCORE" -Fq '_ho_np_show="$(printf'
check_live "pr3: declared-tree twin assigned (construct pin, #1076 pr 3)" \
    "$HOCORE" -Fq '_ho_decl_show="$(printf'

# --- Round a fix wave (#1097 a M1/M2/M3): the opk $LIBDIR cluster, the
# --- wsl guard literal, config.sh's die rows ------------------------------
check_live "opk libdir twin assigned (construct pin, #1097 a M1)" \
    "$KIT" -Fq '_libdir_show="$(printf'
check_live "opk libdir twin raw-degrade fallback armed (#1097 b B4)" \
    "$KIT" -Fq '|| _libdir_show="$LIBDIR"'
check_live "opk wsl guard twin assigned (construct pin, #1097 a M2)" \
    "$KIT" -Fq '_wsl_fn_disp="$(printf'
check_live "opk wsl guard row renders the twin (row pin, #1097 a M2)" \
    "$KIT" -Fq "version-skewed (\$_wsl_fn_disp missing)"
check_live "opk handover resolver row renders the twin (row pin, #1097 b T4)" \
    "$KIT" -Fq 'handover: handover-core.sh not found (expected $_libdir_show/sh/handover-core.sh)'
check_live "opk es-helper twin assigned (construct pin, #1097 b B3)" \
    "$KIT" -Fq '_es_helper_show="$(printf'
check_live "opk es-helper not-found row renders the twin (row pin, #1097 b B3)" \
    "$KIT" -Fq 'ensure-shared: $_es_helper_show not found'
check_live "opk es-helper paste-me row renders the twin (row pin, #1097 b B3)" \
    "$KIT" -Fq -- '$_es_helper_show --opk-ensure-shared'
check_live "opk status resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/status.sh not found'
check_live "opk status-unreadable row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/status.sh exists but is not readable'
check_live "opk doctor resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/doctor.sh not found'
check_live "opk doctor-unreadable row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/doctor.sh exists but is not readable'
check_live "opk management dispatch row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/$cmd.sh not found'
check_live "opk update resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/update.sh not found'
check_live "opk uninstall resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/management/uninstall.sh not found'
check_live "opk ddev-hosts resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/sh/ddev-hosts.sh not found'
check_live "opk ddev-hosts-unreadable row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/sh/ddev-hosts.sh exists but is not readable'
check_live "opk wsl resolver row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/sh/wsl-browser-bridge.sh not found'
check_live "opk wsl-unreadable row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/sh/wsl-browser-bridge.sh exists but is not readable'
check_live "opk openchamber stand-in row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq 'stand-in missing and no $_libdir_show/bin/browser-bridge'
check_live "opk openchamber resolver row renders the twin (row pin, wrap-grepped, #1097 a M1)" \
    "$KIT" -Fq '$_libdir_show/sh/openchamber-core.sh) — is the kit installed?'
check_live "opk git-heal row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq 'git-heal: git-heal-core.sh not found (expected $_libdir_show/sh/git-heal-core.sh)'
check_live "opk git-protection row renders the twin (row pin, #1097 a M1)" \
    "$KIT" -Fq 'git-protection: core not found ($_libdir_show/sh/git-protection-core.sh)'
_m1_n="$(live_src "$KIT" | grep -cF '"$4" >&2' || true)"
if [ "$_m1_n" = 3 ]; then
    pass "opk worker rows render the display arg (count pin 3, #1097 a M1)"
else
    fail "opk worker rows: $_m1_n of 3 carry the display arg (#1097 a M1)"
fi
check_live "opk worker missing-from row renders the display arg (row pin, #1097 a M1)" \
    "$KIT" -Fq 'mid-run\n" "$2" "$4"'
# Operand-order leg (#1097 b T1/T2): the scramble this round caught put
# the display arg at slot 2 with the body written for slot 4 — the
# per-line fragments above cannot see order. This pin anchors the arg
# list itself: fn, then dir, then display LAST (the body binds $2=fn,
# $3=dir, $4=display). Deleting or re-ordering any of the three args
# reds this fragment.
check_live "opk worker arg list: fn, dir, display-last (order pin, #1097 b T1)" \
    "$KIT" -Fq '"$_kitfn" "${1:-$PWD}" "$_libdir_show'
check_live "config libdir twin assigned (construct pin, #1097 a M3)" \
    "$CONFIG_SH" -Fq '_libdir_disp="$(printf'
check_live "config library-missing die renders the twin (row pin, #1097 a M3)" \
    "$CONFIG_SH" -Fq 'Library missing at $_libdir_disp'
check_live "config template-missing die renders the twin (row pin, #1097 a M3)" \
    "$CONFIG_SH" -Fq ', $_libdir_disp/templates/opencode.jsonc'
check_live "config libdir twin raw-degrade fallback armed (#1097 b B2)" \
    "$CONFIG_SH" -Fq '|| _libdir_disp="$LIBDIR"'

# --- issue #1168: writer/consumer spelling contract ---------------------------
# A root registered through a symlinked parent (<scratch>/link/proj with
# link -> real) must land PHYSICAL in projects.conf: the hook fast path
# matches the pwd -P gitdir literally, so a logical conf line silently
# kills the hooks for the whole root (the hook side of this contract is
# pinned in test-git-heal-core.sh). The symlinked-ROOT refusal (#245)
# keeps judging the TYPED path; projects remove matches BOTH spellings;
# handover acts (and stamps) on the physical spelling. The drives cut
# the live fragments (#902 cutter shape, skip-count start for the
# normalization line projects_add and handover share) — project_path_sane
# stays out of every window (the /tmp blocklist refuses scratch roots;
# the sane gate itself is the #1067/#247 suites' subject).
_k1168_cut() { # $1 = file, $2 = start needle, $3 = 1-based occurrence, $4 = stop needle (exclusive)
    awk -v s="$2" -v n="$3" -v t="$4" \
        'f == 0 && index($0, s) { c++; if (c == n) { f = 1; next } } f == 1 && index($0, t) { exit } f == 1 { print }' "$1"
}
_k1168="$(work_new)"
_k1168_real="$_k1168/real"
_k1168_link="$_k1168/link"
_k1168_conf="$_k1168/projects.conf"
mkdir -p "$_k1168_real/proj" "$_k1168/plain" "$_k1168/real2"
ln -s "$_k1168_real" "$_k1168_link"
ln -s "$_k1168_real" "$_k1168/link2"
ln -s "$_k1168/real2" "$_k1168/linkroot"
_k1168_phys="$(cd "$_k1168_link/proj" 2>/dev/null && pwd -P)"

# projects add: the fragment spans the gates + the physical resolution +
# the three-way append (start: the normalization line projects_add
# carries first in the file; stop: add's own final log row).
_k1168_add="$(_k1168_cut "$CONFIG" 'p="${_PP_NORM:-$p}"' 1 'log "project added: $p"')"
_k1168_eval_add() { # $1 = fragment, $2 = conf, $3 = target; sets _k1168_out / _k1168_rc
    _k1168_rc=0
    _k1168_out=$(sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        die() { echo "die: $*"; exit 1; }
        fs_baseline_root() { : >"$1.mark-baseline"; }
        ddev_handover_root() { : >"$1.mark-handover"; }
        # The resolved-spelling re-judge rides the fragment since #1214:
        # the eval env models the TYPED gate as passed (path-sane stays
        # out of these drives — the /tmp blocklist refuses scratch
        # roots, #1168); the re-judge legs below stub it REFUSING to
        # prove the wiring.
        project_path_sane() { return 0; }
        PROJECTS_CONF="$1"
        sudo() { "$@"; }
        for p in "$3"; do
            eval "$2"
        done
    ' sh "$2" "$1" "$3" 2>&1) || _k1168_rc=$?
}

# Leg 1 — the linked-parent registration lands PHYSICAL: conf line,
# baseline/handover marks and the success row all carry the resolution.
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168_link/proj"
_k1168_n="$(grep -cxF "$_k1168_phys" "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    [ "$_k1168_n" = 1 ] &&
    ! grep -qxF "$_k1168_link/proj" "$_k1168_conf" &&
    [ -f "$_k1168_phys.mark-baseline" ] &&
    [ -f "$_k1168_phys.mark-handover" ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "success: added $_k1168_phys"; then
    pass "config add: a linked-parent registration lands PHYSICAL in projects.conf (#1168)"
else
    fail "config add physical recording broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168)"
fi

# Leg 2 — the dup probe matches the recorded spelling: a second alias of
# the same parent resolves to the same line and skips at the gate.
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168/link2/proj"
_k1168_n="$(grep -cxF "$_k1168_phys" "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    [ "$_k1168_n" = 1 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "detail: exists: $_k1168_phys"; then
    pass "config add: the dup probe matches the physical spelling across parent aliases (#1168)"
else
    fail "config add dup probe broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168)"
fi

# Leg 3 — the symlinked-ROOT refusal survives (#245, typed-path gate):
# a final-component link is skipped BEFORE the physical resolution, no
# conf line, no baseline/handover marks on the link target.
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168/linkroot"
_k1168_n="$(grep -cxF "$_k1168_phys" "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "skip $_k1168/linkroot (symlink" &&
    [ "$_k1168_n" = 1 ] &&
    [ ! -e "$_k1168/plain.mark-baseline" ]; then
    pass "config add: the symlinked-ROOT refusal still judges the typed path (#1168, #245 intact)"
else
    fail "config add link-root refusal broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168)"
fi

# Leg 4 — the no-link case is byte-identical: a plain root registers
# under its typed spelling (physical == typed there) and marks land.
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168/plain"
_k1168_n="$(grep -cxF "$_k1168/plain" "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    [ "$_k1168_n" = 1 ] &&
    [ -f "$_k1168/plain.mark-baseline" ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "success: added $_k1168/plain"; then
    pass "config add: the no-link case keeps the typed spelling (regression leg, #1168)"
else
    fail "config add plain-root regression broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168)"
fi

# Leg 4b — the resolved-spelling re-judge skips named BEFORE the append
# and the baseline/handover marks (#1214, the pr-01219 fold). The stub
# models the aliased-parent bypass (the physical resolution landed in a
# spelling the typed window cannot see); path-sane's own arm coverage
# is its suites' subject (#1067/#247). The wiring legs: path-sane's
# refusal echo rode along, the skip row names the re-judge, the conf
# gains NO line, the marks land NOWHERE, the success row is absent.
mkdir -p "$_k1168/refusetgt"
_k1168_n="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
_k1168_rc=0
_k1168_out=$(sh -c '
    log() { echo "log: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_error() { echo "error: $*"; }
    ui_success() { echo "success: $*"; }
    ui_detail() { echo "detail: $*"; }
    die() { echo "die: $*"; exit 1; }
    fs_baseline_root() { : >"$1.mark-baseline"; }
    ddev_handover_root() { : >"$1.mark-handover"; }
    project_path_sane() { echo "  refused: [$1] is your whole home (stub)"; return 1; }
    PROJECTS_CONF="$1"
    sudo() { "$@"; }
    for p in "$3"; do
        eval "$2"
    done
' sh "$_k1168_conf" "$_k1168_add" "$_k1168/refusetgt" 2>&1) || _k1168_rc=$?
_k1168_n2="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    [ "$_k1168_n2" = "$_k1168_n" ] &&
    ! ls "$_k1168/refusetgt".mark-* >/dev/null 2>&1 &&
    printf '%s' "$_k1168_out" | grep -qF "refused: [$_k1168/refusetgt] is your whole home (stub)" &&
    printf '%s' "$_k1168_out" | grep -qF "skip $_k1168/refusetgt (its resolved path fails the registration gates" &&
    ! printf '%s' "$_k1168_out" | grep -qF "success: added"; then
    pass "config add: the re-judge skips a refused resolved spelling named, appendless (#1214)"
else
    fail "config add re-judge broken (rc=$_k1168_rc conf=$(_k1168_n)->$(_k1168_n2) out=$_k1168_out) (#1214)"
fi

# projects remove: the whole live function (extract_func) — the match
# probe and the #1048/#1148 rewrite travel BOTH spellings.
_k1168_pr="$(extract_func "$CONFIG" projects_remove)"
_k1168_eval_remove() { # $1 = conf, $2 = target; sets _k1168_out / _k1168_rc
    _k1168_rc=0
    _k1168_out=$(sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_error() { echo "error: $*"; }
        ui_info() { echo "info: $*"; }
        ui_success() { echo "success: $*"; }
        ui_detail() { echo "detail: $*"; }
        die() { echo "die: $*"; exit 1; }
        confirm() { return 0; }
        _tmp_track() { :; }
        _targets_glob_gate() { :; }
        sudo() { "$@"; }
        PROJECTS_CONF="$1"
        TARGETS="$2"
        eval "$3"
        projects_remove
    ' sh "$1" "$2" "$_k1168_pr" 2>&1) || _k1168_rc=$?
}

# Leg 5 — a post-fix conf line (physical) is removed through the typed
# alias; the success row names the typed spelling.
printf '%s\n' "$_k1168_phys" >"$_k1168/rm.conf"
_k1168_eval_remove "$_k1168/rm.conf" "$_k1168/link/proj"
if [ "$_k1168_rc" -eq 0 ] &&
    [ ! -s "$_k1168/rm.conf" ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "removed $_k1168/link/proj"; then
    pass "config remove: the typed alias removes the physical conf line (#1168)"
else
    fail "config remove typed-alias match broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# Leg 6 — a pre-#1168 stock line (logical, the accepted residual stock)
# stays removable through the spelling it was registered with.
printf '%s\n' "$_k1168/link/proj" >"$_k1168/rm2.conf"
_k1168_eval_remove "$_k1168/rm2.conf" "$_k1168/link/proj"
if [ "$_k1168_rc" -eq 0 ] &&
    [ ! -s "$_k1168/rm2.conf" ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "removed $_k1168/link/proj"; then
    pass "config remove: a legacy logical line stays removable via its own spelling (#1168)"
else
    fail "config remove legacy-stock match broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# Leg 7 — an unregistered root still reports not-found, conf untouched.
printf '%s\n' "$_k1168_phys" >"$_k1168/rm3.conf"
_k1168_eval_remove "$_k1168/rm3.conf" "$_k1168/plain"
_k1168_n="$(grep -cxF "$_k1168_phys" "$_k1168/rm3.conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "not found: $_k1168/plain" &&
    [ "$_k1168_n" = 1 ]; then
    pass "config remove: an unregistered root stays not-found, conf untouched (#1168)"
else
    fail "config remove not-found arm broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168)"
fi

# config handover: the fragment spans the gates + the physical
# resolution + the baseline/handover calls (start: the normalization
# line's SECOND occurrence — handover's; stop: handover's final log row).
_k1168_ho="$(_k1168_cut "$CONFIG" 'p="${_PP_NORM:-$p}"' 2 'log "ddev handover: $p"')"
_k1168_eval_ho() { # $1 = fragment, $2 = target; sets _k1168_out / _k1168_rc
    _k1168_rc=0
    _k1168_out=$(sh -c '
        log() { echo "log: $*"; }
        ui_warn() { echo "warn: $*"; }
        ui_info() { echo "info: $*"; }
        ui_success() { echo "success: $*"; }
        die() { echo "die: $*"; exit 1; }
        fs_baseline_root() { : >"$1.mark-baseline"; }
        ddev_handover_root() { : >"$1.mark-handover"; }
        # The resolved-spelling re-judge rides the fragment since #1214
        # (see _k1168_eval_add): the eval env models the typed gate as
        # passed; the refuse leg stubs it refusing.
        project_path_sane() { return 0; }
        OPENCODE_GROUP="$(id -gn)"
        OPENCODE_USER="$(id -un)"
        DEFAULT_USER="$(id -un)"
        for p in "$2"; do
            eval "$1"
        done
    ' sh "$1" "$2" 2>&1) || _k1168_rc=$?
}

# Leg 8 — handover acts (and would stamp) on the physical spelling.
_k1168_eval_ho "$_k1168_ho" "$_k1168/link/proj"
if [ "$_k1168_rc" -eq 0 ] &&
    [ -f "$_k1168_real/proj.mark-baseline" ] &&
    [ -f "$_k1168_real/proj.mark-handover" ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "handover applied to $_k1168_phys"; then
    pass "config handover: the linked-parent target acts on the physical spelling (#1168)"
else
    fail "config handover physical action broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# Leg 9 — the symlinked-ROOT skip survives in handover (typed-path gate).
_k1168_eval_ho "$_k1168_ho" "$_k1168/linkroot"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "skip $_k1168/linkroot (symlink" &&
    [ ! -e "$_k1168/real2.mark-baseline" ]; then
    pass "config handover: the symlinked-ROOT refusal still judges the typed path (#1168, #245 intact)"
else
    fail "config handover link-root skip broken (rc=$_k1168_rc out=$_k1168_out) (#1168)"
fi

# Leg 9b — the resolved-spelling re-judge skips named BEFORE the root
# baseline/handover (#1214, the pr-01219 fold — the wiring twin of the
# add-side Leg 4b): the refusing stub's echo rode along, the skip row
# names the re-judge, NO marks land, the success row is absent.
mkdir -p "$_k1168/horefusetgt"
_k1168_rc=0
_k1168_out=$(sh -c '
    log() { echo "log: $*"; }
    ui_warn() { echo "warn: $*"; }
    ui_info() { echo "info: $*"; }
    ui_success() { echo "success: $*"; }
    die() { echo "die: $*"; exit 1; }
    fs_baseline_root() { : >"$1.mark-baseline"; }
    ddev_handover_root() { : >"$1.mark-handover"; }
    project_path_sane() { echo "  refused: [$1] is a system path (stub)"; return 1; }
    OPENCODE_GROUP="$(id -gn)"
    OPENCODE_USER="$(id -un)"
    DEFAULT_USER="$(id -un)"
    for p in "$2"; do
        eval "$1"
    done
' sh "$_k1168_ho" "$_k1168/horefusetgt" 2>&1) || _k1168_rc=$?
if [ "$_k1168_rc" -eq 0 ] &&
    [ ! -e "$_k1168/horefusetgt.mark-baseline" ] &&
    [ ! -e "$_k1168/horefusetgt.mark-handover" ] &&
    printf '%s' "$_k1168_out" | grep -qF "refused: [$_k1168/horefusetgt] is a system path (stub)" &&
    printf '%s' "$_k1168_out" | grep -qF "skip $_k1168/horefusetgt (its resolved path fails the registration gates" &&
    ! printf '%s' "$_k1168_out" | grep -qF "handover applied to"; then
    pass "config handover: the re-judge skips a refused resolved spelling named, baselineless (#1214)"
else
    fail "config handover re-judge broken (rc=$_k1168_rc out=$_k1168_out) (#1214)"
fi

# Legs 10-12 — round a fix wave: the resolved spelling's form gate (S1)
# and the dual dup probe (M2). The spaced target exists only BELOW the
# link: the typed spelling stays clean so the typed gates pass and the
# resolution is what carries the bytes.
_k1168_spaced="$_k1168/sp ace"
mkdir -p "${_k1168_spaced:?}/proj"
ln -s "$_k1168_spaced" "$_k1168/slink"

# Leg 10 — a spaced physical resolution is refused named, nothing lands.
_k1168_n="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168/slink/proj"
_k1168_n2="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'its resolved path carries whitespace or glob characters' &&
    [ "$_k1168_n2" = "$_k1168_n" ]; then
    pass "config add: a spaced physical resolution is refused named, conf untouched (#1168 a S1)"
else
    fail "config add resolved-form gate broken (rc=$_k1168_rc n=$_k1168_n/$((_k1168_n2 + 0)) out=$_k1168_out) (#1168 a S1)"
fi

# Leg 11 — the same gate in handover: skip named, no marks on the target.
_k1168_eval_ho "$_k1168_ho" "$_k1168/slink/proj"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'its resolved path carries whitespace or glob characters' &&
    [ ! -e "${_k1168_spaced:?}/proj.mark-baseline" ]; then
    pass "config handover: a spaced physical resolution is refused named (#1168 a S1)"
else
    fail "config handover resolved-form gate broken (rc=$_k1168_rc out=$_k1168_out) (#1168 a S1)"
fi

# Leg 12 — the dup probe matches a legacy logical line (dual spelling):
# the re-add reports exists and no physical duplicate lands beside it.
printf '%s\n' "$_k1168/link/proj" >"$_k1168/dup.conf"
_k1168_eval_add "$_k1168_add" "$_k1168/dup.conf" "$_k1168/link/proj"
_k1168_n="$(grep -c . "$_k1168/dup.conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF "detail: exists: $_k1168_phys" &&
    [ "$_k1168_n" = 1 ]; then
    pass "config add: the dup probe matches a legacy logical line, no physical duplicate (#1168 a M2)"
else
    fail "config add legacy-line dup probe broken (rc=$_k1168_rc cnt=$_k1168_n out=$_k1168_out) (#1168 a M2)"
fi

# Leg 13 — a backslash in the resolved name is refused named (b-M1):
# dash's echo at the append would escape-interpret it into a real
# newline, splitting the conf entry. The typed spelling stays clean —
# the bytes ride only the link target.
_k1168_bsdir="$_k1168/bs\\ash"
mkdir -p "${_k1168_bsdir:?}/proj"
ln -s "$_k1168_bsdir" "$_k1168/bslink"
_k1168_n="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
_k1168_eval_add "$_k1168_add" "$_k1168_conf" "$_k1168/bslink/proj"
_k1168_n2="$(grep -c . "$_k1168_conf" 2>/dev/null || true)"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'its resolved path carries control characters or a backslash' &&
    [ "$_k1168_n2" = "$_k1168_n" ]; then
    pass "config add: a backslash-carrying physical resolution is refused named (#1168 b M1)"
else
    fail "config add backslash arm broken (rc=$_k1168_rc n=$_k1168_n/$((_k1168_n2 + 0)) out=$_k1168_out) (#1168 b M1)"
fi

# Leg 14 — the handover twin of leg 13 (round c c-M1): the identical
# cntrl-or-backslash clause at config handover needs its own witness —
# the byte-twin arms drift independently (the Q4 incident in this family).
_k1168_eval_ho "$_k1168_ho" "$_k1168/bslink/proj"
if [ "$_k1168_rc" -eq 0 ] &&
    printf '%s\n' "$_k1168_out" | grep -qF 'its resolved path carries control characters or a backslash' &&
    [ ! -e "${_k1168_bsdir:?}/proj.mark-baseline" ]; then
    pass "config handover: a backslash-carrying physical resolution is refused named (#1168 c M1)"
else
    fail "config handover backslash arm broken (rc=$_k1168_rc out=$_k1168_out) (#1168 c M1)"
fi

suite_done "CLI dispatcher tests"
