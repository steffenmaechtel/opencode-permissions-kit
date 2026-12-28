#!/bin/sh
# Unit tests for the TUI mode display payload
# (internal/records/_archive/design/plan-ui-tui-opencode.md — option A' + B, spike-validated
# 2026-08-23):
#   - files/opencode-permissions-kit-lib/tui/ contains the plugin
#     (kit-mode.tsx), the danger theme, and both tui.json templates
#   - templates carry the _opencode_permissions_kit ownership marker
#   - the plugin renders the agreed strings (wording:
#     "opencode-permissions-kit Mode: no ddev/docker" /
#     "... with ddev/docker") and derives the mode from install.conf
#     live (no theme key on the opencode user — theme freedom)
#   - install.sh/update.sh deploy the payload (LIBDIR + both users,
#     only-if-absent-or-kit-written) and list it in their fetch lists
#     (test-kit-files.sh guards the rest of the list consistency)
#   - uninstall.sh mentions the leftovers
#   - the per-user sync's write-failure arms name their causes (#1141
#     W3: mkdir/ln/chown/rm each fail their drive with rc 1 + row +
#     state leg)
#
# Run: sh tests/unit/test-tui-mode.sh
set -u

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TUIPLUGIN="$REPO/files/opencode-permissions-kit-lib/sh/tui-plugin.sh"
STAGEDWRITE="$REPO/files/opencode-permissions-kit-lib/sh/staged-write.sh"
TUIDIR="$REPO/files/opencode-permissions-kit-lib/tui"
PLUGIN="$TUIDIR/kit-mode.tsx"
THEME="$TUIDIR/opencode-danger.theme.json"
TUIJSON="$TUIDIR/tui.json"
TUIDANGER="$TUIDIR/tui-danger.json"
INSTALL="$REPO/files/install.sh"
INSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/install-core.sh"
UPDATE="$REPO/files/opencode-permissions-kit-lib/management/update.sh"
UPDATE_CORE="$REPO/files/opencode-permissions-kit-lib/sh/update-core.sh"
DEPLOYLIB="$REPO/files/opencode-permissions-kit-lib/sh/deploy-lib.sh"
UNINSTALL="$REPO/files/opencode-permissions-kit-lib/management/uninstall.sh"
UNINSTALL_CORE="$REPO/files/opencode-permissions-kit-lib/sh/uninstall-core.sh"
# Shared harness (issue #394): pass/fail, colors, counters live in
# lib/harness.sh now. The local check() below deliberately SHADOWS the
# harness form -- it suppresses the checked command's output; keep it
# (review #398 a F2: the shadow is intentional, the generic wording was
# false here).
. "$REPO/tests/unit/lib/harness.sh"

check() {
    desc="$1"
    shift
    # review a S2 (#468): mirror the harness F6 guard -- an empty
    # command must fail loud, not pass as a redirection-only rc 0 (the
    # shadow stays because it suppresses the checked command's output,
    # review #398 a F2).
    if [ "$#" -eq 0 ]; then
        fail "$desc (check: no command given)"
        return
    fi
    if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

echo "== TUI mode display payload =="

# --- payload files ------------------------------------------------------------
check "plugin exists (kit-mode.tsx)" test -f "$PLUGIN"
check "danger theme exists" test -f "$THEME"
check "opencode-user template exists (tui.json)" test -f "$TUIJSON"
check "default-user template exists (tui-danger.json)" test -f "$TUIDANGER"

check_no() {
    desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then fail "$desc"; else pass "$desc"; fi
}

check "opencode-user template carries the ownership marker" \
    grep -q '"_opencode_permissions_kit"' "$TUIJSON"
check "default-user template carries the ownership marker" \
    grep -q '"_opencode_permissions_kit"' "$TUIDANGER"
check "opencode-user template registers the plugin by absolute path" \
    grep -q '"/usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx"' "$TUIJSON"
check_no "opencode-user template sets NO theme (user theme freedom)" \
    grep -q '"theme":' "$TUIJSON"
check "default-user template sets the danger theme" \
    grep -q '"theme": "opencode-danger"' "$TUIDANGER"
check "default-user template registers the plugin (bypass warning row)" \
    grep -q '"/usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx"' "$TUIDANGER"
check "danger theme is valid JSON with a theme object" \
    python3 -c "import json,sys; d=json.load(open('$THEME')); sys.exit(0 if 'theme' in d and 'defs' in d else 1)"

# every dark/light ref in the theme resolves against defs
check "danger theme refs all resolve against defs" \
    python3 -c "
import json,sys
t=json.load(open('$THEME'))
defs=set(t['defs'])
for k,v in t['theme'].items():
    vals=v if isinstance(v,dict) else {'x':v}
    for ref in vals.values():
        if isinstance(ref,str) and not ref.startswith('#') and ref not in ('transparent','textMuted','none'):
            assert ref in defs, (k,ref)
sys.exit(0)"

# --- plugin content -----------------------------------------------------------
check "plugin renders the kit-prefixed mode string" \
    grep -qF '{prefix} Mode: {mode}' "$PLUGIN"
check "plugin reads the kit VERSION stamp from install.conf" \
    grep -q 'VERSION=' "$PLUGIN"
check "plugin renders the bypass warning string (exact wording)" \
    grep -qF 'WARNING UNSECURE (bypass of opencode-permissions-kit detected)' "$PLUGIN"
check "plugin detects the bypass via the real process user" \
    grep -q 'os.userInfo()' "$PLUGIN"
check "plugin reads OPENCODE_USER from install.conf for bypass detection" \
    grep -q 'OPENCODE_USER' "$PLUGIN"
check "bypass warning renders in the theme error color" \
    grep -q 'theme?.error' "$PLUGIN"
# #825 W6: optional-chaining parity with the 2x twin (#661 P5) — an
# undefined api.theme.current used to throw into the render catch and
# vanish the bypass WARNING row (the exact case the row exists for).
check "1x plugin reads theme tokens via optional chaining: error (W6, the 2x twin's P5 hardening)" \
    grep -qF 'theme?.error' "$PLUGIN"
check "1x plugin reads theme tokens via optional chaining: info (W6, the 2x twin's P5 hardening)" \
    grep -qF 'theme?.info' "$PLUGIN"
check "1x plugin reads theme tokens via optional chaining: textMuted (W6, the 2x twin's P5 hardening)" \
    grep -qF 'theme?.textMuted' "$PLUGIN"
check "plugin wording: with ddev/docker" \
    grep -q '"with ddev/docker"' "$PLUGIN"
check "plugin wording: no ddev/docker" \
    grep -q '"no ddev/docker"' "$PLUGIN"
check "plugin derives the mode live from install.conf" \
    grep -q 'CONTAINER_BACKEND' "$PLUGIN"
check "plugin registers the app_bottom slot (universal append)" \
    grep -q 'app_bottom' "$PLUGIN"
check "plugin has bottom padding (does not hug the terminal edge)" \
    grep -q 'paddingBottom' "$PLUGIN"
check "plugin render is defensive (try/catch)" \
    grep -q 'catch' "$PLUGIN"
check_no "plugin never touches the user's theme (no theme.set/install)" \
    grep -qE 'theme\.(set|install)' "$PLUGIN"

# --- install.sh wiring --------------------------------------------------------
check_live "install.sh fetch list includes the tui payload" "$INSTALL" \
    -q 'opencode-permissions-kit-lib/tui/kit-mode.tsx'
if live_src "$DEPLOYLIB" | grep -qF "opencode-permissions-kit-lib/tui/kit-mode.tsx 644" &&
    live_src "$INSTALL_CORE" | grep -qF "lib_deploy \"\$SCRIPT_DIR\" \"\$LIBDIR\""; then
    pass "install.sh deploys the plugin to LIBDIR/tui (lib_deploy manifest)"
else
    fail "install.sh deploys the plugin to LIBDIR/tui (lib_deploy manifest)"
fi
check_live "install.sh installs the opencode-user tui.json (marker policy)" "$INSTALL_CORE" \
    -q 'grep -q .\"_opencode_permissions_kit\". \"\$OC_TUI_CONF\"'
check_live "install.sh installs the default-user danger theme" "$INSTALL_CORE" \
    -q 'opencode-danger.theme.json" "$DEFAULT_THEME_DIR'
check_live "install.sh keeps user-managed tui.json (skip branch)" "$INSTALL_CORE" -q 'existing $OC_TUI_CONF kept'

# --- update.sh wiring ---------------------------------------------------------
check_live "update.sh KIT_FILES includes the tui payload" "$UPDATE" -q 'opencode-permissions-kit-lib/tui/kit-mode.tsx'
if live_src "$DEPLOYLIB" | grep -qF "opencode-permissions-kit-lib/tui/kit-mode.tsx 644" &&
    live_src "$UPDATE_CORE" | grep -qF "lib_deploy \"\$FILES_ROOT\" \"\$LIBDIR\""; then
    pass "update.sh re-deploys the plugin to LIBDIR/tui (lib_deploy manifest)"
else
    fail "update.sh re-deploys the plugin to LIBDIR/tui (lib_deploy manifest)"
fi
check_live "update.sh refreshes the opencode-user tui.json (marker policy)" "$UPDATE_CORE" \
    -q 'grep -q .\"_opencode_permissions_kit\". \"\$OC_TUI_CONF\"'
check_live "update.sh refreshes the default-user danger theme" "$UPDATE_CORE" \
    -q 'opencode-danger.theme.json" "$DEFAULT_THEME_DIR'

# --- uninstall.sh hints -------------------------------------------------------
check_live "uninstall.sh documents the tui.json leftovers" "$UNINSTALL" -q 'tui.json'

# --- opencode 2.x port (issue #80) ---------------------------------------------
PLUGIN2X="$TUIDIR/kit-mode-2x.tsx"
REGISTER="$REPO/files/opencode-permissions-kit-lib/py/tui-register.py"

check "2x plugin exists (kit-mode-2x.tsx)" test -f "$PLUGIN2X"
check "2x plugin uses the v2 Plugin.define entrypoint" \
    grep -q 'Plugin.define' "$PLUGIN2X"
check "2x plugin has a stable id" \
    grep -q "id: \"opencode-permissions-kit-mode\"" "$PLUGIN2X"
check "2x plugin renders the kit-prefixed mode string" \
    grep -qF '{prefix} Mode: {mode}' "$PLUGIN2X"
check "2x plugin renders the bypass warning string (exact wording)" \
    grep -qF 'WARNING UNSECURE (bypass of opencode-permissions-kit detected)' "$PLUGIN2X"
check "2x plugin wording: with ddev/docker" \
    grep -q '"with ddev/docker"' "$PLUGIN2X"
check "2x plugin wording: no ddev/docker" \
    grep -q '"no ddev/docker"' "$PLUGIN2X"
check "2x plugin detects the bypass via the real process user" \
    grep -q 'os.userInfo()' "$PLUGIN2X"
check "2x plugin derives the mode live from install.conf" \
    grep -q 'CONTAINER_BACKEND' "$PLUGIN2X"
check "2x plugin renders its own footer rows (home slot)" \
    grep -q '"home.footer"' "$PLUGIN2X"
check "2x plugin renders its own footer rows (app slot)" \
    grep -q '"app"' "$PLUGIN2X"
check "2x plugin keeps one row per screen (app slot renders in sessions only)" \
    grep -q 'route?.type === "session" ?' "$PLUGIN2X"
check "2x plugin session row has bottom padding (does not hug the terminal edge)" \
    grep -q 'paddingBottom={1}' "$PLUGIN2X"
check "2x plugin rows have left padding (aligned with the TUI content)" \
    grep -q 'paddingLeft={2}' "$PLUGIN2X"
check "2x plugin colors follow theme tokens: subdued (#661 P5)" \
    grep -qF 'theme?.text?.subdued' "$PLUGIN2X"
check "2x plugin colors follow theme tokens: info default (#661 P5)" \
    grep -qF 'theme?.text?.feedback?.info?.default' "$PLUGIN2X"
check "2x plugin colors follow theme tokens: error default (#661 P5)" \
    grep -qF 'theme?.text?.feedback?.error?.default' "$PLUGIN2X"
check "2x plugin render is defensive (try/catch)" \
    grep -q 'catch' "$PLUGIN2X"
check_live "install.sh fetch list includes the 2x plugin" "$INSTALL" \
    -q 'opencode-permissions-kit-lib/tui/kit-mode-2x.tsx'
if live_src "$DEPLOYLIB" | grep -qF "opencode-permissions-kit-lib/tui/kit-mode-2x.tsx 644" &&
    live_src "$INSTALL_CORE" | grep -qF "lib_deploy \"\$SCRIPT_DIR\" \"\$LIBDIR\""; then
    pass "install.sh deploys the 2x plugin to LIBDIR/tui (lib_deploy manifest)"
else
    fail "install.sh deploys the 2x plugin to LIBDIR/tui (lib_deploy manifest)"
fi
# review a S2 (#468): the vacuous no-command check row plus the bare
# rc-discarded sh -c below are one real pin now -- both legs ridden
# (kit_source on the entry, the sync call in the deploy lib).
if live_src "$INSTALL" | grep -qF 'kit_source "$SCRIPT_DIR/opencode-permissions-kit-lib/sh/tui-plugin.sh"' &&
    live_src "$INSTALL_CORE" | grep -qF 'tui_plugin_sync_user "$OPENCODE_MAJOR"'; then
    pass "install.sh registers the 2x plugin as a discovered plugin dir (major-gated, shared helper)"
else
    fail "install.sh registers the 2x plugin as a discovered plugin dir (major-gated, shared helper)"
fi
check_live "install.sh unregisters inert cli.json path entries (2x cleanup, via sh/tui-plugin.sh)" "$TUIPLUGIN" \
    -qF 'tui-register.py" "$_tp_user_dir/cli.json" unregister'
check_live "update.sh fetch list includes the 2x plugin" "$UPDATE" -q 'opencode-permissions-kit-lib/tui/kit-mode-2x.tsx'
if live_src "$UPDATE_CORE" | grep -qF "tui_plugin_sync_user \"\$_str_major\"" &&
    live_src "$UPDATE_CORE" | grep -q "sync_tui_registration \"\$_oc_major\"" &&
    live_src "$UPDATE" | grep -qF "sh/tui-plugin.sh" &&
    live_src "$UPDATE_CORE" | grep -q 'sync_tui_registration "$_maj_after"'; then
    pass "update.sh re-registers the 2x plugin dir (major-gated, sync function)"
else
    fail "update.sh re-registers the 2x plugin dir (major-gated, sync function)"
fi
if live_src "$UNINSTALL_CORE" | grep -q "plugins/opencode-permissions-kit" &&
    live_src "$UNINSTALL_CORE" | grep -q "kit-mode-2x.tsx"; then
    pass "uninstall.sh removes the 2x plugin dir and cli.json entries"
else
    fail "uninstall.sh removes the 2x plugin dir and cli.json entries"
fi

# #786, extended by #825 W1: the conf regex reads strip BOTH quote forms —
# the TSX sibling of the shell readers' DOCTOR_USER idiom. A hand-quoted
# install.conf value must not flip the mode facts or fire a false bypass
# warning (opencodeUser comparing against the quoted name); the
# double-quote-only form is the #786 residual the W1 sweep closed.
check_live "kit-mode.tsx: conf reads strip both quote forms (#786, #825 W1)" "$PLUGIN" \
    -qF ".replace(/^['\"]|['\"]\$/g, \"\")"
check_live "kit-mode-2x.tsx: conf reads strip both quote forms (#786, #825 W1)" "$PLUGIN2X" \
    -qF ".replace(/^['\"]|['\"]\$/g, \"\")"

# #964 W13: the conf-derived VERSION reaches the footer render — the
# charset scrub rides the RENDERED value, unified onto the bin/opk
# #842 per-value doctrine (pr-01059 a a9: every sh surface '?'-replaces
# hostile VERSION bytes, the footer shows the same glyphs as the
# banner). backend/opencodeUser stay raw (compare operands, never
# rendered).
check_live "kit-mode.tsx: the conf VERSION render carries the charset scrub (#964 W13)" "$PLUGIN" \
    -qF '.replace(/[^A-Za-z0-9_.-]/g, "?")'
check_live "kit-mode-2x.tsx: the conf VERSION render carries the charset scrub (#964 W13)" "$PLUGIN2X" \
    -qF '.replace(/[^A-Za-z0-9_.-]/g, "?")'

# tui-register.py functional behavior (cli.json is user-owned state)
check "tui-register.py exists" test -f "$REGISTER"
# Loud scratch guard (#441 a B1 / #454 a C1 class): the suite runs set -u
# only -- a failed work_new must abort instead of degenerating writes.
T2X=$(work_new) || {
    echo "tui-mode tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
# (#1127 a B2) the register rc and the entry shape each get their own
# counted row — a bare top-level && leg after check() cannot red the
# suite (probed: check "x" true && [ 1 = 2 ] stays green).
_t2x_create_rc=0
python3 "$REGISTER" "$T2X/cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx || _t2x_create_rc=$?
check "register: creates minimal cli.json (register exits 0)" \
    test "$_t2x_create_rc" -eq 0
check "register: creates minimal cli.json (package entry present)" \
    grep -q '"package": "/usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx"' "$T2X/cli.json"
# #938 T2 rework: the idempotence count counts OCCURRENCES (grep -o |
# wc -l, the #902 D4 idiom), never lines: grep -c is blind to duplicate
# entries whenever the output collapses to one physical line — the
# writer contract (py/tui-register.py json.dump indent=2) was the only
# thing keeping one entry per line. The old count leg also sat OUTSIDE
# check() as a bare top-level && leg, so a wrong count could not red
# the suite at all (probed: check "x" true && [ 1 = 2 ] stays green).
# The register rc and the count each get their own counted row; the
# count's red path is executed on duplicate-entry fixtures below.
_t2x_rc=0
python3 "$REGISTER" "$T2X/cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx || _t2x_rc=$?
check "register: idempotent (second register run exits 0)" \
    test "$_t2x_rc" -eq 0
check "register: idempotent (second run, still exactly one entry)" \
    test "$(grep -o kit-mode-2x.tsx "$T2X/cli.json" | wc -l)" -eq 1
# #938 T2 red path, executed once (conventions.md "Quoting-aware test
# machinery"): a duplicate-entry cli.json must yield 2 — in the compact
# single-line form (the grep -c blind spot: it counted 1 line) and an
# indent-2 form (stylized variant of the writer's json.dump indent=2
# output — the writer emits a 3-line entry; one path per line either
# way, pr-01127 a B5).
cat >"$T2X/dup-compact.json" <<'EOF'
{"plugins": [{"package": "/x/kit-mode-2x.tsx"}, {"package": "/x/kit-mode-2x.tsx"}]}
EOF
check "count pin red path: duplicate-entry cli.json (compact single-line) yields 2 (#938)" \
    test "$(grep -o kit-mode-2x.tsx "$T2X/dup-compact.json" | wc -l)" -eq 2
cat >"$T2X/dup-indent.json" <<'EOF'
{
  "plugins": [
    {"package": "/x/kit-mode-2x.tsx"},
    {"package": "/x/kit-mode-2x.tsx"}
  ]
}
EOF
check "count pin red path: duplicate-entry cli.json (indent-2) yields 2 (#938)" \
    test "$(grep -o kit-mode-2x.tsx "$T2X/dup-indent.json" | wc -l)" -eq 2
printf '{\n  // user comment survives\n  "theme": {"name": "gruvbox"},\n  "plugins": ["user-pkg", {"package": "/usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx"}]\n}\n' >"$T2X/cli2.json"
_t2x_jsonc_rc=0
python3 "$REGISTER" "$T2X/cli2.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx --drop /usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx || _t2x_jsonc_rc=$?
check "register: JSONC input (register exits 0)" \
    test "$_t2x_jsonc_rc" -eq 0
check "register: JSONC input — user-pkg survives" \
    grep -qF '"user-pkg"' "$T2X/cli2.json"
check "register: JSONC input — theme key survives" \
    grep -qF 'gruvbox' "$T2X/cli2.json"
check "register: JSONC input — v2 entry present" \
    grep -qF kit-mode-2x.tsx "$T2X/cli2.json"
check_absent "register: JSONC input — legacy v1 entry dropped" \
    "$T2X/cli2.json" -qF '"package": "/usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx"'
_t2x_unreg_rc=0
python3 "$REGISTER" "$T2X/cli2.json" unregister /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx || _t2x_unreg_rc=$?
check "unregister: removes the kit entry, keeps the rest (unregister exits 0)" \
    test "$_t2x_unreg_rc" -eq 0
check_absent "unregister: the kit entry is removed" \
    "$T2X/cli2.json" -qF kit-mode-2x.tsx
check "unregister: keeps the rest" \
    grep -qF '"user-pkg"' "$T2X/cli2.json"
echo "garbage" >"$T2X/bad.json"
check_no "register: refuses to touch unparseable cli.json" \
    python3 "$REGISTER" "$T2X/bad.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
printf '{"plugins": "not-a-list"}' >"$T2X/bad2.json"
check_no "register: refuses non-list plugins key" \
    python3 "$REGISTER" "$T2X/bad2.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx

# 0.0.39g C2: a symlinked cli.json is user structure — stat would restore
# the TARGET's owner/mode and os.replace would destroy the link; the
# register must refuse, leaving link and target untouched.
mkdir -p "$T2X/symhome" "$T2X/dotfiles"
printf '{"existing": true}\n' >"$T2X/dotfiles/cli.json"
ln -s "$T2X/dotfiles/cli.json" "$T2X/symhome/cli.json"
check_no "register: refuses a symlinked cli.json (C2)" \
    python3 "$REGISTER" "$T2X/symhome/cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "symlink refusal: the link itself survives" \
    test -L "$T2X/symhome/cli.json"
check_absent "symlink refusal: the link target keeps its content" \
    "$T2X/dotfiles/cli.json" -q kit-mode-2x
# no-op unregister (nothing to change) stays rc 0 — the refusal only
# applies when a write would be needed
check "unregister on a symlinked cli.json without changes is a no-op" \
    python3 "$REGISTER" "$T2X/symhome/cli.json" unregister /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "no-op unregister: link still intact" \
    test -L "$T2X/symhome/cli.json"
# #995 W5: the C2 gate is a single instant check (#1049 a C5 wording) —
# a cli.json swapped to a symlink anywhere in the write block below it
# (a dotfile manager's atomic swap) used to be silently DESTROYED by
# os.replace (rename removes the link inode; the pointed file
# survives). The write path re-lstats immediately before the replace
# and refuses a late swap like the gate. The harness imports the
# module and swaps the path to a symlink on the SECOND lstat of that
# path (the gate's is the first) — the deterministic probe for the ms
# window; SWAPS:2 proves both legs ran.
_w5_target="$T2X/w5dotfiles/cli.json"
mkdir -p "$T2X/w5dotfiles"
printf '{"existing": true}\n' >"$_w5_target"
mkdir -p "$T2X/w5home"
printf '{"plugins": []}\n' >"$T2X/w5home/cli.json"
cat >"$T2X/w5swap.py" <<'PY'
import importlib.util
import os
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("tui_register", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
path = sys.argv[2]
backup = path + ".dotfile-backup"
target = sys.argv[3]
action = sys.argv[4]
real_lstat = os.lstat
seen = {"n": 0}


def fake_lstat(p, *a, **kw):
    st = real_lstat(p, *a, **kw)
    if os.path.abspath(p) == os.path.abspath(path):
        seen["n"] += 1
        if seen["n"] == 2:
            # the dotfile-manager move: the real file goes aside, then
            # "swap" plants the symlink in its place while "remove"
            # leaves the name gone — the late re-lstat then raises
            # FileNotFoundError, the pass-through leg under test
            os.rename(path, backup)
            if action == "swap":
                os.symlink(target, path)
            st = real_lstat(p, *a, **kw)
    return st


os.lstat = fake_lstat
rc = mod.main([
    "tui-register.py", path, "register",
    "/usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx",
])
sys.stderr.write("SWAPS:%d\n" % seen["n"])
sys.exit(rc)
PY
_w5_rc=0
_w5_out="$(python3 "$T2X/w5swap.py" "$REGISTER" "$T2X/w5home/cli.json" "$_w5_target" swap 2>&1)" || _w5_rc=$?
if [ "$_w5_rc" -eq 1 ] &&
    printf '%s' "$_w5_out" | grep -qF 'turned into a symlink mid-write' &&
    printf '%s' "$_w5_out" | grep -qF 'SWAPS:2' &&
    test -L "$T2X/w5home/cli.json" &&
    grep -qF '"existing": true' "$_w5_target" &&
    grep -qF '"plugins": []' "$T2X/w5home/cli.json.dotfile-backup" &&
    [ -z "$(find "$T2X/w5home" -name 'cli.json.opk.*' -print -quit)" ]; then
    pass "register: a cli.json swapped to a symlink mid-write is refused — link, target and backup survive, no temp orphan (#995 W5)"
else
    fail "late-swap refusal broken (rc=$_w5_rc out=$_w5_out)"
fi
# D6 (#1049 a D6): a mid-window REMOVAL passes through as a first-run
# shape — the late lstat raises FileNotFoundError, the write proceeds,
# and cli.json is recreated as a regular kit file (the backup keeps the
# user's bytes). Deleting the except arm reds this leg: the error would
# propagate to the outer OSError handler and fail the run rc 1.
mkdir -p "$T2X/w5rmhome"
printf '{"plugins": []}\n' >"$T2X/w5rmhome/cli.json"
_w5r_rc=0
_w5r_out="$(python3 "$T2X/w5swap.py" "$REGISTER" "$T2X/w5rmhome/cli.json" "$_w5_target" remove 2>&1)" || _w5r_rc=$?
if [ "$_w5r_rc" -eq 0 ] &&
    printf '%s' "$_w5r_out" | grep -qF 'SWAPS:2' &&
    [ -f "$T2X/w5rmhome/cli.json" ] &&
    grep -qF 'kit-mode-2x.tsx' "$T2X/w5rmhome/cli.json" &&
    grep -qF '"plugins": []' "$T2X/w5rmhome/cli.json.dotfile-backup" &&
    ! test -L "$T2X/w5rmhome/cli.json"; then
    pass "register: a cli.json removed mid-write passes through as a first-run write (#1049 a D6)"
else
    fail "mid-window-removal pass-through broken (rc=$_w5r_rc out=$_w5r_out)"
fi
# 0.0.39g S4: a first-run creation is owned by the config DIR's owner
# with 0644 (the dir owner is the test user here — assert the mode half)
mkdir -p "$T2X/fresh"
check "first-run register creates cli.json (S4)" \
    python3 "$REGISTER" "$T2X/fresh/cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "first-run cli.json has mode 0644" \
    sh -c '[ "$(stat -c %a "$1")" = "644" ]' _ "$T2X/fresh/cli.json"
check "first-run cli.json parses and carries the plugin entry" \
    sh -c 'python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert any(e.get(\"package\",\"\").endswith(\"kit-mode-2x.tsx\") for e in d[\"plugins\"])" "$1"' _ "$T2X/fresh/cli.json"

# #1191: the staged rewrite's FAILURE path consumes the temp. The w5/D6
# arms above pin the refusal and pass-through legs of the write block;
# the atomicity machinery (mkstemp + fsync + os.replace, the entry-time
# stale sweep) only helps if a mid-write death — the temp already on
# disk, json.dump dying (the ENOSPC class) — consumes the temp via the
# except arm's os.unlink and leaves the previous cli.json
# byte-identical. Fault injection cannot ride a fixture (no cli.json
# content can make json.dump raise) and the mkstemp file is
# suite-user-owned (fchmod cannot fail as owner), so the deterministic
# probe imports the module the w5 way (spec import — the DRIVER pins
# dont_write_bytecode BEFORE exec_module: get_code's bytecode-cache
# write precedes the module body, the module's own pin covers only its
# later parser import (#1261 a A1)) and patches
# json.dump to raise OSError(ENOSPC) on its first call — the staged
# rewrite holds the script's only json.dump call. The failing run
# registers the OTHER plugin literal, so the change detector routes it
# into the write path (a same-plugin run is a no-op and never writes).
# Runs on every uid: nothing here rides a permission bit.
cat >"$T2X/midfail.py" <<'PY'
import importlib.util
import json
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("tui_register", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
real_dump = json.dump
state = {"n": 0}


def enospc_dump(*a, **kw):
    state["n"] += 1
    if state["n"] == 1:
        raise OSError(28, "No space left on device")
    return real_dump(*a, **kw)


json.dump = enospc_dump
rc = mod.main([
    "tui-register.py", sys.argv[2], "register",
    "/usr/local/lib/opencode-permissions-kit/tui/kit-mode.tsx",
])
sys.exit(rc)
PY
mkdir -p "$T2X/midhome"
check "#1191 control: a normal register into the scratch succeeds" \
    python3 "$REGISTER" "$T2X/midhome/cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
cp "$T2X/midhome/cli.json" "$T2X/midhome/cli.json.keep"
_mw_rc=0
_mw_out="$(python3 "$T2X/midfail.py" "$REGISTER" "$T2X/midhome/cli.json" 2>&1)" || _mw_rc=$?
if [ "$_mw_rc" -eq 1 ] &&
    printf '%s' "$_mw_out" | grep -qF 'cannot write' &&
    ! printf '%s' "$_mw_out" | grep -q Traceback &&
    [ -z "$(find "$T2X/midhome" -name 'cli.json.opk.*' -print -quit)" ] &&
    cmp -s "$T2X/midhome/cli.json" "$T2X/midhome/cli.json.keep"; then
    pass "register: a mid-write dump death consumes the temp and leaves the previous cli.json byte-identical (#1191)"
else
    fail "mid-write temp consumption broken (rc=$_mw_rc out=$_mw_out)"
fi

# #1261 a A1: both spec-import drivers (w5 + mid-write) pin
# dont_write_bytecode BEFORE exec_module — get_code's bytecode-cache
# write precedes the module body, so the module's own body-level flag
# cannot cover its own import; without the driver-side flag a
# __pycache__ lands beside the shipped module on every suite run.
# Split needle: no contiguous needle bytes in the pin's own lines
# (the self-match trap, conventions "Source-counting pins"); the file
# carries exactly 2 drivers, so the green count is 2.
_TMW_FLAGA='sys.dont'
_TMW_FLAGB='_write_bytecode = True'
_TMW_SELF="$REPO/tests/unit/test-tui-mode.sh"
_TMW_FLAGGED="$(live_src "$_TMW_SELF" | grep -cF "${_TMW_FLAGA}${_TMW_FLAGB}")" || _TMW_FLAGGED=0
check "#1261 a A1: both spec-import drivers pin dont_write_bytecode before exec_module" \
    [ "$_TMW_FLAGGED" -eq 2 ]

# #485 F23: locale-hardened read — a 7-bit-locale host (LC_ALL=C with
# PYTHONUTF8=0 AND PYTHONCOERCECLOCALE=0, the finding's measured
# trigger) used to fail register/unregister with rc 1 whenever cli.json
# carried non-ASCII; load() now pins encoding="utf-8-sig" (BOM-tolerant
# since the #661 P2 sweep) like jsonc-parser's read_config. The write side pins its codec too now
# (#513 A4 — see the source pin below; json.dump's default
# ensure_ascii=True keeps the temp file ASCII, which is also why the
# parse probes below are locale-independent). Octal fixture
# escapes: dash printf does not interpret \xHH.
# #514: the two hostile arms below run under the #510 wrapper
# treatment now — the bare env was insufficient: stdio rides the
# C-locale surrogateescape handler (an unpinned decode survives), and
# on builds that ignore PYTHONUTF8=0 it reaches no 7-bit state at
# all. Wrapper bin + PYTHONIOENCODING=ascii (strict stdio; honored:
# register runs WITHOUT -I) + control arm first, the jsonc §28 shape.
F23_HSP="$(hostile_stdio_python)"
check "control arm: 7-bit hostility effective (#514)" hostile_stdio_control "$F23_HSP"
printf '{"plugins": ["pkg-\303\274"], "label": "gr\303\274n"}\n' >"$T2X/utf8-cli.json"
check "register: non-ASCII cli.json under a 7-bit locale (F23, #514 wrapper)" \
    env PATH="$F23_HSP:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 \
    PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
    python3 "$REGISTER" "$T2X/utf8-cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "register: the non-ASCII user entry survives the round-trip (F23)" \
    python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert 'pkg-'+chr(0xfc) in d['plugins']; assert any(isinstance(e,dict) and e['package'].endswith('kit-mode-2x.tsx') for e in d['plugins'])" "$T2X/utf8-cli.json"
check "unregister: non-ASCII cli.json under a 7-bit locale (F23, #514 wrapper)" \
    env PATH="$F23_HSP:$PATH" LC_ALL=C LANG=C PYTHONUTF8=0 \
    PYTHONCOERCECLOCALE=0 PYTHONIOENCODING=ascii \
    python3 "$REGISTER" "$T2X/utf8-cli.json" unregister /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "unregister: the non-ASCII user entry still intact (F23)" \
    python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert 'pkg-'+chr(0xfc) in d['plugins']; assert not any(isinstance(e,dict) and e.get('package','').endswith('kit-mode-2x.tsx') for e in d['plugins'])" "$T2X/utf8-cli.json"

# #513 A4: the temp write pins its codec as well — os.fdopen(fd, "w",
# encoding="utf-8"). Latent belt: ensure_ascii=True keeps the file ASCII
# today (it activates only under a future ensure_ascii=False), so the
# hostile-locale runs above pass on the unpinned shape too and no
# runtime pin can discriminate — source-shape pin instead (check_live,
# comment-stripped: only the live construct satisfies it).
check_live "tui-register write side pins utf-8 (#513 A4, latent belt)" "$REGISTER" \
    -qF 'with os.fdopen(fd, "w", encoding="utf-8") as f:'

# #661 P2 sweep (same shape as jsonc-parser's read paths): a BOM'd
# cli.json — Windows-edited user state — used to die at json.loads (the
# BOM survives the comment-strip fallback too); load() reads utf-8-sig
# now, so register parses it and appends the kit entry. Octal escapes
# (dash printf has no \xHH): \357\273\277 = EF BB BF.
printf '\357\273\277{"plugins": ["user-pkg"]}\n' >"$T2X/bom-cli.json"
check "register: BOM'd cli.json parses (P2 utf-8-sig)" \
    python3 "$REGISTER" "$T2X/bom-cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "BOM'd cli.json: user entry intact, kit entry appended (P2)" \
    sh -c 'python3 -c "import json,sys; d=json.load(open(sys.argv[1], encoding=\"utf-8-sig\")); assert \"user-pkg\" in d[\"plugins\"]; assert any(isinstance(e,dict) and e[\"package\"].endswith(\"kit-mode-2x.tsx\") for e in d[\"plugins\"])" "$1"' _ "$T2X/bom-cli.json"

# #661 P3: a deeply nested cli.json used to escape main()'s
# (OSError, ValueError) arm as a raw traceback — RecursionError is a
# RuntimeError, not a ValueError. The widened arm prints the polished
# refusal instead.
python3 -c 'print("[" * 200000 + "]" * 200000)' >"$T2X/deep-cli.json"
check_no "register: deeply nested cli.json refused rc 1 (P3)" \
    python3 "$REGISTER" "$T2X/deep-cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
_deep_err=$(python3 "$REGISTER" "$T2X/deep-cli.json" register /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx 2>&1 >/dev/null || true)
if echo "$_deep_err" | grep -q 'cannot parse' && ! echo "$_deep_err" | grep -q 'Traceback'; then
    pass "register: nested refusal carries the diagnostic, no traceback (P3)"
else
    fail "register: nested refusal carries the diagnostic, no traceback (P3) (err=$_deep_err)"
fi

# #825 W5: a SIGKILL between mkstemp and os.replace orphans a
# cli.json.opk.* temp (the write path's except-cleanup cannot run on
# SIGKILL); the entry-time sweep removes AGE-GUARDED stale temps — a
# fresh temp of a concurrent run survives, and the sweep runs even on a
# no-op command (entry placement, before the changed early return).
# Each assertion is its own check leg (a && chain around one check call
# would leave the file-state legs outside the verdict — sabotaged-pin
# cycle proof, #825 wave).
mkdir -p "$T2X/sweepdir"
printf '{"plugins": []}\n' >"$T2X/sweepdir/cli.json"
printf 'orphaned bytes\n' >"$T2X/sweepdir/cli.json.opk.stale1"
touch -d '2 hours ago' "$T2X/sweepdir/cli.json.opk.stale1"
printf 'fresh temp\n' >"$T2X/sweepdir/cli.json.opk.fresh01"
printf 'user backup\n' >"$T2X/sweepdir/cli.json.opk.bak"
touch -d '2 hours ago' "$T2X/sweepdir/cli.json.opk.bak"
check "unregister no-op on the sweep fixture stays rc 0 (W5 entry placement)" \
    python3 "$REGISTER" "$T2X/sweepdir/cli.json" unregister /usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx
check "W5 sweep: the stale orphaned temp is gone" \
    [ ! -e "$T2X/sweepdir/cli.json.opk.stale1" ]
check "W5 sweep is age-guarded: the fresh temp survives" \
    test -f "$T2X/sweepdir/cli.json.opk.fresh01"
check "C3: a manual backup temp (suffix too short for the mktemp shape) is never swept" \
    test -f "$T2X/sweepdir/cli.json.opk.bak"
check "W5 sweep leaves cli.json itself untouched (no-op run)" \
    grep -q '"plugins": \[\]' "$T2X/sweepdir/cli.json"

# --- shared per-user sync (sh/tui-plugin.sh, 0.0.41e wave) ----------------------
# tui_plugin_sync_user replaces the twin inline bodies in install.sh
# Step 8c and update.sh's sync_tui_registration. Runs here as the
# current user: TR_SUDO wraps sudo with a stub that drops chown (a
# non-root chown always fails; ownership is asserted by the e2e suites).
TUIWORK=$(work_new) || {
    echo "tui-mode tests: scratch creation failed (TMPDIR=${TMPDIR:-unset})" >&2
    exit 1
}
mkdir -p "$TUIWORK/tps/bin"
cat >"$TUIWORK/tps/bin/sudo-stub" <<'EOF'
#!/bin/sh
# test sudo stub: execute everything except chown (unownable as non-root)
case "$1" in chown) exit 0 ;; esac
exec "$@"
EOF
chmod +x "$TUIWORK/tps/bin/sudo-stub"
TPS="$TUIWORK/tps/home/oc/.config/opencode"
mkdir -p "$TPS"

_tps_run() {
    _tps_desc="$1"
    _tps_expect="$2"
    shift 2
    TR_SUDO="${_tps_sudo:-$TUIWORK/tps/bin/sudo-stub}"
    OPK_AGENT_HOME="${_tps_ah:-$TUIWORK/tps/home/oc}"
    export TR_SUDO OPK_AGENT_HOME
    log() { :; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    if [ -n "${_tps_errfile:-}" ]; then
        # (#244 e Q3) stderr separated for the emptiness pin; the
        # default stays the merged 2>&1 contract the noisy cases
        # assert against.
        tui_plugin_sync_user "$@" 2>"$_tps_errfile"
    else
        tui_plugin_sync_user "$@" 2>&1
    fi
    echo "rc=$?"
}

_LIBROOT="$REPO/files/opencode-permissions-kit-lib"
_tps_out=$(_tps_run "register" 0 2 "$TPS" ocuser ocgroup "$_LIBROOT" opencode)
case "$_tps_out" in *rc=0*) check "sync 2.x: rc=0 (registered)" true ;; *) check "sync 2.x: rc=0 (got [$_tps_out])" false ;; esac
check "sync 2.x: plugin dir exists" test -d "$TPS/plugins/opencode-permissions-kit"
check "sync 2.x: tui.tsx symlink points into the tree" \
    sh -c '[ "$(readlink "$1/plugins/opencode-permissions-kit/tui.tsx")" = "$2/tui/kit-mode-2x.tsx" ]' _ "$TPS" "$_LIBROOT"

_tps_out=$(_tps_run "remove" 0 1 "$TPS" ocuser ocgroup "$_LIBROOT" opencode)
case "$_tps_out" in *rc=0*) check "sync 1.x: rc=0 (removed)" true ;; *) check "sync 1.x: rc=0 (got [$_tps_out])" false ;; esac
check "sync 1.x: plugin dir removed" test ! -e "$TPS/plugins/opencode-permissions-kit"

# chown -h argv pin (issue #968 W9): the directory chowns carry -h —
# a link swapped into an operand between the leaf gates and the sudo
# act is relabeled ITSELF, never the target it points at (the
# git-heal/heal-index-head idiom). Argv capture through the TR_SUDO
# seam: the stub logs every wrapped call, and the class pin asserts
# EVERY chown line in the log carries -h (no dereferencing chown
# remains on the sync path).
mkdir -p "$TUIWORK/tps/logbin" "$TUIWORK/tps/chownlog" \
    "$TUIWORK/tps/home/log/.config/opencode"
cat >"$TUIWORK/tps/logbin/sudo-log" <<'EOF'
#!/bin/sh
# test sudo stub: log the wrapped argv, execute everything except chown
printf '%s\n' "$*" >>"$TUI_CHOWN_LOG"
case "$1" in chown) exit 0 ;; esac
exec "$@"
EOF
chmod +x "$TUIWORK/tps/logbin/sudo-log"
TPS_LOG="$TUIWORK/tps/chownlog/calls"
TUI_CHOWN_LOG="$TPS_LOG"
export TUI_CHOWN_LOG
_tps_sudo="$TUIWORK/tps/logbin/sudo-log"
_tps_out=$(_tps_run "chown-log" 0 2 "$TUIWORK/tps/home/log/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_sudo TUI_CHOWN_LOG
_tp_chown_n=$(grep -c '^chown ' "$TPS_LOG" || true)
_tp_chown_h_n=$(grep -c '^chown -h ' "$TPS_LOG" || true)
_tp_chown_n="${_tp_chown_n:-0}"
_tp_chown_h_n="${_tp_chown_h_n:-0}"
if [ "$_tp_chown_n" -ge 2 ] && [ "$_tp_chown_n" = "$_tp_chown_h_n" ]; then
    check "sync chowns: every chown the sync issues carries -h (#968 W9)" true
else
    check "sync chowns: every chown must carry -h ($((_tp_chown_n - _tp_chown_h_n)) dereferencing of $_tp_chown_n) (#968 W9)" false
fi
if grep -q '^chown -h ocuser:ocgroup ' "$TPS_LOG"; then
    check "sync chowns: the dir chown names owner:group after -h (#968 W9)" true
else
    check "sync chowns: the dir chown must name owner:group after -h (#968 W9)" false
fi

# chain gate: a symlinked parent chain inside the agent home is skipped
# (rc 2), never followed (_tps_ah redirects the walker's base)
mkdir -p "$TUIWORK/tps/ah/real"
ln -s "$TUIWORK/tps/ah/real" "$TUIWORK/tps/ah/linked"
_tps_ah="$TUIWORK/tps/ah"
_tps_out=$(_tps_run "chain-skip" 2 2 "$TUIWORK/tps/ah/linked/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_ah
case "$_tps_out" in *rc=2*) check "chain gate: rc=2 (user-managed skip)" true ;; *) check "chain gate: rc=2 (got [$_tps_out])" false ;; esac

# plugins-symlink gate: a symlinked plugins/ dir is skipped (rc 3)
mkdir -p "$TUIWORK/tps/ah/real2/.config/opencode" "$TUIWORK/tps/real-plugins"
ln -s "$TUIWORK/tps/real-plugins" "$TUIWORK/tps/ah/real2/.config/opencode/plugins"
_tps_ah="$TUIWORK/tps/ah/real2"
_tps_out=$(_tps_run "plugins-skip" 3 2 "$TUIWORK/tps/ah/real2/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_ah
case "$_tps_out" in *rc=3*) check "plugins gate: rc=3 (user-managed skip)" true ;; *) check "plugins gate: rc=3 (got [$_tps_out])" false ;; esac

# planted-directory gate (#1039 a M1): a real DIRECTORY at the tui.tsx
# entrypoint name absorbs the flip — ln -sfn creates the link INSIDE it
# and returns 0, "tui mode registered" claimed with nothing at the name.
# The [ -L ] gates above see only links; the leaf -d gate must refuse
# BEFORE any root-side act (rc 3, the skip family): the log row names
# the planted path, the plant stays empty (no link inside), no
# entrypoint lands at the name and no "registered" row is claimed.
mkdir -p "$TUIWORK/tps/ah/real3/.config/opencode/plugins/opencode-permissions-kit/tui.tsx"
_tps_plant_out=$(
    TR_SUDO="$TUIWORK/tps/bin/sudo-stub"
    OPK_AGENT_HOME="$TUIWORK/tps/ah/real3"
    export TR_SUDO OPK_AGENT_HOME
    log() { echo "LOG $*" >&2; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    tui_plugin_sync_user 2 "$TUIWORK/tps/ah/real3/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode 2>&1
    echo "rc=$?"
)
case "$_tps_plant_out" in
    *rc=3*) check "planted-leaf gate: rc=3 (skip, #1039 a M1)" true ;;
    *) check "planted-leaf gate: rc=3 (got [$_tps_plant_out]) (#1039 a M1)" false ;;
esac
check "planted-leaf gate: the refusal is named (log row, #1039 a M1)" \
    sh -c 'printf "%s" "$1" | grep -qF "is a directory (planted) — left untouched"' _ "$_tps_plant_out"
check "planted-leaf gate: no registered row is claimed (#1039 a M1)" \
    sh -c '! printf "%s" "$1" | grep -q "tui mode registered"' _ "$_tps_plant_out"
check "planted-leaf gate: the plant stays empty (no link inside, #1039 a M1)" \
    test -z "$(find "$TUIWORK/tps/ah/real3/.config/opencode/plugins/opencode-permissions-kit/tui.tsx" -mindepth 1 -print -quit 2>/dev/null)"
check "planted-leaf gate: the name holds no symlink (state assertion, #1039 a M1)" \
    test ! -L "$TUIWORK/tps/ah/real3/.config/opencode/plugins/opencode-permissions-kit/tui.tsx"

# dev-entry chain gate (#960): the dir sits OUTSIDE the agent home (the
# agent walker above passes it) — a link planted below the passed DEV
# home base must trip the dev walker instead (rc 2, never followed).
# The 7th argument is the developer home the callers hand over.
mkdir -p "$TUIWORK/tps/dh/dev" "$TUIWORK/tps/dh/real"
ln -s "$TUIWORK/tps/dh/real" "$TUIWORK/tps/dh/dev/linked"
_tps_out=$(_tps_run "dev-chain-skip" 2 2 "$TUIWORK/tps/dh/dev/linked/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode "$TUIWORK/tps/dh/dev")
case "$_tps_out" in *rc=2*) check "dev chain gate: rc=2 (a planted dev-home link is skipped, #960)" true ;; *) check "dev chain gate: rc=2 (got [$_tps_out])" false ;; esac

# control: the same dir under a CLEAN dev base registers (rc 0) — the
# dev gate must not over-block the happy path.
mkdir -p "$TUIWORK/tps/dh/real/.config/opencode"
_tps_out=$(_tps_run "dev-clean" 0 2 "$TUIWORK/tps/dh/real/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode "$TUIWORK/tps/dh/real")
case "$_tps_out" in *rc=0*) check "dev chain control: rc=0 (clean dev base registers, #960)" true ;; *) check "dev chain control: rc=0 (got [$_tps_out])" false ;; esac
check "dev chain control: plugin dir exists under the dev base (#960)" \
    test -d "$TUIWORK/tps/dh/real/.config/opencode/plugins/opencode-permissions-kit"

# hard failure (0.0.41f C5): a failing privileged op returns rc 1 — the
# path both callers map to die/exit 1. Stub fails mkdir only; the #1141
# W3 row names the cause (log renders, the drive asserts it).
mkdir -p "$TUIWORK/tps/bin2"
cat >"$TUIWORK/tps/bin2/sudo-stub" <<'EOF'
#!/bin/sh
case "$1" in mkdir) exit 1 ;; esac
exec "$@"
EOF
chmod +x "$TUIWORK/tps/bin2/sudo-stub"
TPS4="$TUIWORK/tps/home4/oc/.config/opencode"
mkdir -p "$TPS4"
_tps_out=$(
    TR_SUDO="$TUIWORK/tps/bin2/sudo-stub"
    OPK_AGENT_HOME="$TUIWORK/tps/home4/oc"
    export TR_SUDO OPK_AGENT_HOME
    log() { echo "LOG $*" >&2; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    tui_plugin_sync_user 2 "$TPS4" ocuser ocgroup "$_LIBROOT" opencode 2>&1
    echo "rc=$?"
)
case "$_tps_out" in *rc=1*) check "hard failure: rc=1 (mapped to die/exit at callers)" true ;; *) check "hard failure: rc=1 (got [$_tps_out])" false ;; esac
check "hard failure: the mkdir arm names its cause (#1141 W3)" \
    sh -c 'printf "%s" "$1" | grep -qF "cannot create the plugin dir"' _ "$_tps_out"
check "hard failure: no plugin dir left behind" test ! -e "$TPS4/plugins"

# --- the remaining #1141 W3 arms: ln / chown / rm each fail their drive ----
# Same shape as the mkdir drive: the stub refuses exactly the wrapped
# command under test and passes everything else (the planted-leaf
# `test` gate included); the drive asserts rc 1, the arm's own row and
# the state leg (what the passing prefix legs created stays).
mkdir -p "$TUIWORK/tps/bin3"
for _tpc in ln chown rm; do
    cat >"$TUIWORK/tps/bin3/sudo-$_tpc-fail" <<EOF
#!/bin/sh
# test sudo stub: refuses $_tpc (the #1141 W3 arm under test); every
# other wrapped command passes.
case "\$1" in $_tpc) exit 1 ;; esac
exec "\$@"
EOF
    chmod +x "$TUIWORK/tps/bin3/sudo-$_tpc-fail"
done

TPS5="$TUIWORK/tps/home5/oc/.config/opencode"
mkdir -p "$TPS5"
_tps_out=$(
    TR_SUDO="$TUIWORK/tps/bin3/sudo-ln-fail"
    OPK_AGENT_HOME="$TUIWORK/tps/home5/oc"
    export TR_SUDO OPK_AGENT_HOME
    log() { echo "LOG $*" >&2; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    tui_plugin_sync_user 2 "$TPS5" ocuser ocgroup "$_LIBROOT" opencode 2>&1
    echo "rc=$?"
)
case "$_tps_out" in *rc=1*) check "ln arm: rc=1 after mkdir passed" true ;; *) check "ln arm: rc=1 (got [$_tps_out])" false ;; esac
check "ln arm: the row names the entrypoint link failure (#1141 W3)" \
    sh -c 'printf "%s" "$1" | grep -qF "cannot link the entrypoint tui.tsx"' _ "$_tps_out"
check "ln arm: plugin dir created, no entrypoint link" \
    sh -c 'test -d "$1" && test ! -L "$1/tui.tsx"' _ "$TPS5/plugins/opencode-permissions-kit"

TPS6="$TUIWORK/tps/home6/oc/.config/opencode"
mkdir -p "$TPS6"
_tps_out=$(
    TR_SUDO="$TUIWORK/tps/bin3/sudo-chown-fail"
    OPK_AGENT_HOME="$TUIWORK/tps/home6/oc"
    export TR_SUDO OPK_AGENT_HOME
    log() { echo "LOG $*" >&2; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    tui_plugin_sync_user 2 "$TPS6" ocuser ocgroup "$_LIBROOT" opencode 2>&1
    echo "rc=$?"
)
case "$_tps_out" in *rc=1*) check "chown arm: rc=1 after mkdir+ln passed" true ;; *) check "chown arm: rc=1 (got [$_tps_out])" false ;; esac
check "chown arm: the row names the ownership flip failure (#1141 W3)" \
    sh -c 'printf "%s" "$1" | grep -qF "ownership flip failed"' _ "$_tps_out"
check "chown arm: dir and entrypoint link exist (the passing prefix legs)" \
    sh -c 'test -d "$1" && test -L "$1/tui.tsx"' _ "$TPS6/plugins/opencode-permissions-kit"

TPS7="$TUIWORK/tps/home7/oc/.config/opencode/plugins/opencode-permissions-kit"
mkdir -p "$TPS7"
_tps_out=$(
    TR_SUDO="$TUIWORK/tps/bin3/sudo-rm-fail"
    OPK_AGENT_HOME="$TUIWORK/tps/home7/oc"
    export TR_SUDO OPK_AGENT_HOME
    log() { echo "LOG $*" >&2; }
    # shellcheck disable=SC2030,SC2031
    . "$TUIPLUGIN"
    # shellcheck disable=SC2030,SC2031
    . "$STAGEDWRITE"
    tui_plugin_sync_user 1 "$TUIWORK/tps/home7/oc/.config/opencode" ocuser ocgroup "$_LIBROOT" opencode 2>&1
    echo "rc=$?"
)
case "$_tps_out" in *rc=1*) check "rm arm: rc=1 (removal refused)" true ;; *) check "rm arm: rc=1 (got [$_tps_out])" false ;; esac
check "rm arm: the row names the removal failure (#1141 W3)" \
    sh -c 'printf "%s" "$1" | grep -qF "cannot remove the plugin dir"' _ "$_tps_out"
check "rm arm: the plugin dir is NOT removed (rm refused)" test -d "$TPS7"

# (#244 d W1) interpreter-stderr transparency at the unregister cleanup:
# a present-but-broken python3 names itself above the best-effort
# silence (stdout still discarded), an absent one is guarded to silence
# (#244 d Q1), and the healthy no-op prints nothing (tui-register.py is
# silent when there is nothing to clean). Diagnostic literal in a
# variable — consuming grep lines quoting it inline used to chain
# into the sandbox scanner's rm-suffix pattern (the word-final rm in
# 'platform', #244 c S1); clean since the #913 left word boundary,
# the variable form stays.
TPSDIAG='platform independent libraries'
TPSNZ="$TUIWORK/tps/nz"
mkdir -p "$TPSNZ"
printf '#!/bin/sh\necho "%s" >&2\nexit 9\n' "$TPSDIAG" >"$TPSNZ/python3"
chmod +x "$TPSNZ/python3"
TPSW="$TUIWORK/tps/w"
mkdir -p "$TPSW"
_tps_out=$(PATH="$TPSNZ:$PATH" _tps_run "noisy-unregister" 0 2 "$TPSW" ocuser ocgroup "$_LIBROOT" opencode)
case "$_tps_out" in
    *"$TPSDIAG"*rc=0*) check "unregister cleanup: broken python3 names itself, sync still rc=0 (#244 d W1)" true ;;
    *) check "unregister cleanup: broken python3 names itself, sync still rc=0 (#244 d W1) (got [$_tps_out])" false ;;
esac
rm -rf "$TPSW"
# absent python3: PATH restricted to a farm of the usual binaries minus
# python3 — the cleanup must stay silent (no shell not-found noise).
TPSABS="$TUIWORK/tps/absbin"
mkdir -p "$TPSABS"
for _tpd in /usr/bin /bin /usr/local/bin; do
    for _tpb in "$_tpd"/*; do
        [ -e "$_tpb" ] || continue
        [ "${_tpb##*/}" = python3 ] && continue
        ln -sfn "$_tpb" "$TPSABS/${_tpb##*/}"
    done
done
TPSW="$TUIWORK/tps/w3"
mkdir -p "$TPSW"
_tps_out=$(PATH="$TPSABS" _tps_run "absent-unregister" 0 2 "$TPSW" ocuser ocgroup "$_LIBROOT" opencode)
case "$_tps_out" in
    *rc=0*) _tpcase=true ;;
    *) _tpcase=false ;;
esac
case "$_tps_out" in
    *"not found"* | *"Not found"* | *"$TPSDIAG"*) _tpcase=false ;;
    *) ;;
esac
check "unregister cleanup: absent python3 stays silent, sync still rc=0 (#244 d Q1)" "$_tpcase"
rm -rf "$TPSW" "$TPSABS" "$TPSNZ"
# healthy no-op: the cleanup prints nothing of its own — asserted as
# an EMPTY stderr stream (#244 e Q3), not two enumerated error shapes
# (any future warning line — deprecation, loader notice, a renamed
# prefix — reds the pin instead of sailing past fixed literals; the
# claim the W1 comment makes). The cleanup's stdout is discarded by
# the shipped >/dev/null either way.
TPSW="$TUIWORK/tps/w4"
mkdir -p "$TPSW"
TPSWERR="$TUIWORK/tps/w4.err"
: >"$TPSWERR"
_tps_errfile="$TPSWERR"
_tps_out=$(_tps_run "healthy-noop" 0 2 "$TPSW" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_errfile
case "$_tps_out" in *rc=0*) check "unregister cleanup: healthy no-op rc=0 (#244 d W1)" true ;; *) check "unregister cleanup: healthy no-op rc=0 (got [$_tps_out])" false ;; esac
check "unregister cleanup: healthy no-op, stderr empty (#244 e Q3)" test ! -s "$TPSWERR"
rm -rf "$TPSW" "$TPSWERR"

# (#244 e S1) guard/execution resolution asymmetry: the guard now
# runs INSIDE the _tp_sudo context, so guard and exec share ONE PATH.
# The sudo stubs below force a FIXED PATH (the secure_path stand-in)
# on top of the default stub's chown drop — the sync's major-2 branch
# needs the usual binaries in the exec context too.
# Arm A: caller PATH has python3 (noisy shim), exec context has none —
# a caller-side guard leaks sudo's not-found notice here; the inner
# guard must skip silently.
TPSNZ2="$TUIWORK/tps/nz2"
mkdir -p "$TPSNZ2"
printf '#!/bin/sh\necho "%s" >&2\nexit 9\n' "$TPSDIAG" >"$TPSNZ2/python3"
chmod +x "$TPSNZ2/python3"
TPSFIXA="$TUIWORK/tps/fixa"
mkdir -p "$TPSFIXA"
for _tpd in /usr/bin /bin /usr/local/bin; do
    for _tpb in "$_tpd"/*; do
        [ -e "$_tpb" ] || continue
        [ "${_tpb##*/}" = python3 ] && continue
        ln -sfn "$_tpb" "$TPSFIXA/${_tpb##*/}"
    done
done
cat >"$TUIWORK/tps/bin/sudo-fixa" <<EOF
#!/bin/sh
case "\$1" in chown) exit 0 ;; esac
PATH="$TPSFIXA" exec "\$@"
EOF
chmod +x "$TUIWORK/tps/bin/sudo-fixa"
TPSW="$TUIWORK/tps/w6"
mkdir -p "$TPSW"
_tps_sudo="$TUIWORK/tps/bin/sudo-fixa"
_tps_out=$(PATH="$TPSNZ2:$PATH" _tps_run "asym-a" 0 2 "$TPSW" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_sudo
case "$_tps_out" in
    *rc=0*) _tpcase=true ;;
    *) _tpcase=false ;;
esac
case "$_tps_out" in
    *"not found"* | *"Not found"* | *"$TPSDIAG"*) _tpcase=false ;;
    *) ;;
esac
check "unregister cleanup: exec context without python3 stays silent despite caller PATH (#244 e S1 arm A)" "$_tpcase"
rm -rf "$TPSW" "$TPSNZ2"
# Arm B: caller PATH has NO python3, exec context has one (recording
# shim) — a caller-side guard skips the cleanup here; the inner guard
# must run it (the marker proves execution).
TPSFIXB="$TUIWORK/tps/fixb"
mkdir -p "$TPSFIXB"
for _tpf in "$TPSFIXA"/*; do
    [ -e "$_tpf" ] || continue
    ln -sfn "$_tpf" "$TPSFIXB/${_tpf##*/}"
done
TPSMARK="$TUIWORK/tps/armb.marker"
cat >"$TPSFIXB/python3" <<EOF
#!/bin/sh
echo "asym-b exec seen: \$*" >> "$TPSMARK"
exit 0
EOF
chmod +x "$TPSFIXB/python3"
cat >"$TUIWORK/tps/bin/sudo-fixb" <<EOF
#!/bin/sh
case "\$1" in chown) exit 0 ;; esac
PATH="$TPSFIXB" exec "\$@"
EOF
chmod +x "$TUIWORK/tps/bin/sudo-fixb"
TPSABS2="$TUIWORK/tps/absbin2"
mkdir -p "$TPSABS2"
for _tpd in /usr/bin /bin /usr/local/bin; do
    for _tpb in "$_tpd"/*; do
        [ -e "$_tpb" ] || continue
        [ "${_tpb##*/}" = python3 ] && continue
        ln -sfn "$_tpb" "$TPSABS2/${_tpb##*/}"
    done
done
TPSW="$TUIWORK/tps/w7"
mkdir -p "$TPSW"
_tps_sudo="$TUIWORK/tps/bin/sudo-fixb"
_tps_out=$(PATH="$TPSABS2" _tps_run "asym-b" 0 2 "$TPSW" ocuser ocgroup "$_LIBROOT" opencode)
unset _tps_sudo
case "$_tps_out" in *rc=0*) check "unregister cleanup: caller PATH without python3, sync rc=0 (#244 e S1 arm B)" true ;; *) check "unregister cleanup: caller PATH without python3, sync rc=0 (got [$_tps_out])" false ;; esac
check "unregister cleanup: exec-context python3 runs despite caller absence (#244 e S1 arm B)" test -f "$TPSMARK"
rm -rf "$TPSW" "$TPSABS2" "$TPSFIXA" "$TPSFIXB" "$TPSMARK"

# --- #249 sweep floor: the unregister exec runs isolated -------------------------
_tpm_pi=$(live_src "$TUIPLUGIN" | grep -c 'exec python3 -I' || true)
if [ "${_tpm_pi:-0}" -ge 1 ]; then
    echo "  ${GREEN}PASS${NC}  tui-plugin's unregister exec runs python3 -I (#249)"
    passed=$((passed + 1))
else
    echo "  ${RED}FAIL${NC}  the unregister exec must run python3 -I (#249)"
    failures=$((failures + 1))
fi

# --- #1076 pr 3: the skip-reason log spot pin --------------------------------
# The registration-skip rows log through the REAL log() (no stub — stubs
# bypass the channel scrub and prove nothing; the _1076_log_out shape).
# Hostile bytes ride the $_tp_user_dir arg seam; the home-sane gates are
# stubbed to refuse so the first skip row fires before any filesystem
# act. The double LOG_DIR/LOG_FILE set is load-bearing: log.sh resets
# both at source time to /var/log — without the re-set the pin writes
# the host's real log.
TUI6LOG="$TUIWORK/pr3-log"
mkdir -p "$TUI6LOG/log"
_tui6_out=$(
    agent_home_sane() { return 1; }
    dev_home_sane() { return 1; }
    LOG_DIR="$TUI6LOG/log" LOG_FILE="$TUI6LOG/log/kit.log"
    # shellcheck disable=SC1090
    . "$REPO/files/opencode-permissions-kit-lib/sh/log.sh"
    LOG_DIR="$TUI6LOG/log" LOG_FILE="$TUI6LOG/log/kit.log"
    # shellcheck disable=SC1090
    . "$TUIPLUGIN"
    tui_plugin_sync_user 2 "$TUIWORK/tui$(printf '\033')dir" ocuser ocgroup "$REPO/files/opencode-permissions-kit-lib" ocagent "" 2>&1
) || true
if grep -qF 'tui plugin registration skipped: symlink in the chain to' "$TUI6LOG/log/kit.log" 2>/dev/null &&
    ! grep -q "$(printf '\033')" "$TUI6LOG/log/kit.log" 2>/dev/null; then
    pass "log spot pin: the tui skip row lands scrubbed in LOG_FILE through the real loop (#1076 pr 3)"
else
    fail "log spot pin scrub leg failed (tui skip row, out=$(printf '%s' "$_tui6_out" | tr -d '\000-\037\177' | head -2)) (#1076 pr 3)"
fi

# --- summary ------------------------------------------------------------------
echo ""
if [ "$failures" -gt 0 ]; then
    echo "  ${RED}Failed: $failures${NC}"
    exit 1
fi
echo "  ${GREEN}All TUI mode tests passed.${NC}"
