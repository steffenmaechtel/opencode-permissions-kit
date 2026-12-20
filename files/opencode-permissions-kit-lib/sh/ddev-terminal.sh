# shellcheck shell=sh
# opencode permissions kit -- ddev-terminal.sh
# Sourced in the DEFAULT user's interactive shells (a guarded source line is
# appended to .bashrc/.zshrc/.profile at install/update). Defines a `ddev`
# shell function that ALWAYS runs ddev as the 'opencode' user, so the
# developer's terminal and the agent share one ddev home
# (/home/opencode/.ddev) and one container daemon — no owner collisions in
# .ddev/ (the "chmod .ddev/.webimageBuild: operation not permitted" bug).
#
# Already the opencode user? Run the real ddev directly (no recursion — the
# agent/opencode session is never wrapped). Otherwise run the kit's NOPASSWD
# sudoers helper at its fixed path (never a PATH-lookalike). No `exec`: this
# runs inside the developer's interactive shell — exec would REPLACE the
# shell, closing the terminal after ddev exits. Must stay POSIX sh, cheap,
# and never exit the parent shell.
#
# Windows hosts hint: after start/restart, ddev (running as opencode) cannot
# manage the Windows hosts file — the browser cannot resolve custom-tld
# domains until the developer adds them. The hook prints the ready-made
# command plus the missing domains; the agent never touches the hosts file.
#
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh (was
# ddev-as-opencode.sh — renamed to decouple it from bin/ddev-as-opencode).
# _opk_browser_open <url>: open a URL AS THE DEVELOPER — the browser open
# needs WSL interop (explorer.exe / xdg-open -> wslview), which the
# opencode user deliberately has not (/mnt/c restricted).
_opk_browser_open() {
    if command -v explorer.exe >/dev/null 2>&1; then
        explorer.exe "$1"
    elif command -v xdg-open >/dev/null 2>&1; then
        xdg-open "$1"
    fi
}

# _opk_ddev_browser <ddev-args...>: issue #20 + follow-up. Covers every
# ddev command that opens a browser — `launch` itself and the wrappers
# that would spawn it (mailpit, the phpmyadmin/adminer add-ons, xhgui).
# The URL is read from `ddev describe -j` run AS OPENCODE (via the
# sudoers helper): running as opencode is what makes it correct — as
# *you*, ddev cannot see the rootless daemon and would decide "not
# running" and run its internal `ddev start` on EVERY call. ddev
# maintains every URL in the describe document from the project config,
# even while the project is stopped (upstream-recommended scripting
# interface, ddev/ddev#8771) — no DDEV_DEBUG log flooding needed
# anymore. A stopped project is started first, exactly like ddev's own
# launch script (whose `ddev start` used to arrive wrapped in debug
# logging). Commands whose URL describe does not carry — the built-in
# phpmyadmin installer prompt (add-on not installed yet), custom
# project commands without a matching service — fall back to a plain
# run AS OPENCODE: output and prompts stay interactive, only the
# browser open is skipped (as opencode there is no interop anyway).
# The URL is printed on stdout and opened AS THE DEVELOPER
# (_opk_browser_open — WSL interop, which the opencode user must not
# have).
_opk_ddev_describe() {
    # -n like every probe (0.0.44a V22, F17's class): a missing/broken
    # sudoers rule must fail the probe, not attempt authentication —
    # this is a best-effort URL lookup (|| true below), never the
    # session exec.
    /usr/bin/sudo -n -u opencode \
        /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode describe -j 2>/dev/null || true
}

# _opk_json_get <json> <key>...: the string value at .raw.<key1>.<key2>...
# of a `ddev describe -j` document (single line); empty when the path is
# absent or not a string. Keys may be passed as separate arguments or
# dot-joined. python3 is a kit prerequisite (the installer already
# depends on it for its jsonc parsing); -I (#249): ambient
# PYTHONHOME/PYTHONPATH must not break the URL resolution — stdlib-only
# import. Expected misses are silent
# (except: pass, empty output); a broken interpreter's own stderr
# passes through (#244 c S3) — the empty-on-miss contract is untouched.
# An absent interpreter is guarded to the same silent empty output
# (#244 d Q1): absence is a legitimate mid-lifecycle state, not a
# diagnostic event. Absence returns 0 — pre-guard, the failed
# pipeline's rc 127 carried (#244 e S2). No caller acts on that rc
# (#244 f S1): every consumer reads stdout via $( ) — the plain
# assignments among them carry the substitution's rc, but only under
# set -e, which the interactive rc-file context does not run; the
# file never exits the parent shell, and the 127->0 delta is the
# fail-safe direction anyway.
_opk_json_get() {
    _opk_gj="$1"
    shift
    command -v python3 >/dev/null 2>&1 || return 0
    printf '%s' "$_opk_gj" | python3 -I -c '
import json, sys
# Locale-independent IO (#510 M4): a 7-bit host locale decodes the
# whole describe document with the C codec and the print of a selected
# value (an approot path can carry non-ASCII) raises -- both die into
# the except arm and the callers silently fall back. Buffer read +
# guarded stdout reconfigure, same pins as the jsonc parser (#485
# F22/F23). The silent-empty miss contract is untouched.
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
try:
    d = json.loads(sys.stdin.buffer.read().decode("utf-8"))["raw"]
    for k in ".".join(sys.argv[1:]).split("."):
        d = d[k]
    if isinstance(d, str):
        print(d)
except Exception:
    pass' "$@"
}

# _opk_scheme_url <json> <https-key> <http-key>: the URL variant matching
# the primary URL's scheme (ddev's launch script picks the mailpit port
# the same way), the other variant as fallback — empty when describe
# carries neither.
_opk_scheme_url() {
    case "$(_opk_json_get "$1" primary_url)" in
        https*) _opk_su="$(_opk_json_get "$1" "$2")" ;;
        *) _opk_su="$(_opk_json_get "$1" "$3")" ;;
    esac
    [ -n "$_opk_su" ] || _opk_su="$(_opk_json_get "$1" "$2")"
    [ -n "$_opk_su" ] || _opk_su="$(_opk_json_get "$1" "$3")"
    printf '%s\n' "$_opk_su"
}

# _opk_browser_url <json> <argv...>: the URL this browser command would
# open, computed from the describe document — empty when the command
# must fall back to a plain run. The `launch` argument handling mirrors
# ddev's launch script: -m switches to the Mailpit URL, -p must run ddev
# itself (ddev prints its phpMyAdmin add-on hint there), `--` ends the
# flags, then one positional — a full URL as-is, :<port> replaces the
# primary URL's port (keeping its scheme), anything else is appended as
# a path.
_opk_browser_url() {
    _opk_bj="$1"
    shift
    _opk_bc="$1"
    case "$_opk_bc" in
        launch)
            shift
            _opk_bl_base="$(_opk_json_get "$_opk_bj" primary_url)"
            while :; do
                case "${1:-}" in
                    -m | --mailpit | --mailhog)
                        _opk_bl_base="$(_opk_scheme_url "$_opk_bj" mailpit_https_url mailpit_url)"
                        ;;
                    -p | --phpmyadmin) return 0 ;;
                    --)
                        shift
                        break
                        ;;
                    -*) ;;
                    *) break ;;
                esac
                shift
            done
            # No usable base in describe (absent or empty — router down,
            # project not configured): the composing arms below would
            # print bare fragments (":<port>" / "/path") for the browser
            # opener, and the full-URL arm would open its operand even
            # without a usable base. Empty output instead sends the
            # caller to its plain-run fallback, the same degradation as a
            # missing add-on URL (issue #934 D8). The guard sits after
            # the flag loop: the -m override above is the last arm that
            # can empty the base. The full-URL operand degrades with it —
            # the plain run keeps the command working, the browser stays
            # closed (ddev's own open is interop-blocked as opencode).
            [ -n "$_opk_bl_base" ] || return 0
            case "${1:-}" in
                "") printf '%s\n' "$_opk_bl_base" ;;
                http://* | https://*) printf '%s\n' "$1" ;;
                :*) printf '%s\n' "${_opk_bl_base%:[0-9]*}$1" ;;
                *) printf '%s\n' "${_opk_bl_base%/}/${1#/}" ;;
            esac
            return 0
            ;;
        mailpit)
            _opk_scheme_url "$_opk_bj" mailpit_https_url mailpit_url
            return 0
            ;;
        xhgui)
            if [ "$(_opk_json_get "$_opk_bj" xhgui_status)" = "enabled" ]; then
                _opk_scheme_url "$_opk_bj" xhgui_https_url xhgui_url
            fi
            return 0
            ;;
    esac
    # phpmyadmin/adminer (+ conf-registered commands): a ddev service of
    # the same name carries the URL in describe
    _opk_scheme_url "$_opk_bj" "services.$_opk_bc.https_url" "services.$_opk_bc.http_url"
}

_opk_ddev_browser() {
    _opk_desc="$(_opk_ddev_describe)"
    _opk_url=""
    if [ -n "$_opk_desc" ]; then
        _opk_url="$(_opk_browser_url "$_opk_desc" "$@")"
    fi
    if [ -z "$_opk_url" ]; then
        # No URL from describe (not a project dir, unknown command,
        # add-on not installed): plain run — ddev's own output, prompts
        # and exit code pass through.
        /usr/bin/sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode "$@"
        return $?
    fi
    if [ "$(_opk_json_get "$_opk_desc" status)" != "running" ]; then
        # Launch-script parity: a stopped project is started first — with
        # the same hints a direct `ddev start` prints (bootstrap hint
        # before, hosts-file hint after): the developer must not lose the
        # "opk ddev-hosts-add" bridge just because OUR arm ran the start.
        _opk_bootstrap_hint 2>/dev/null || true
        /usr/bin/sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode start
        _opk_brc=$?
        # issue #94/#279: this internal start regenerates .ddev content —
        # the ddev() tail's per-command heal covers it (same function,
        # once per invocation; no separate reshare here).
        _opk_hosts_hint 2>/dev/null || true
        if [ "$_opk_brc" -ne 0 ]; then
            return "$_opk_brc"
        fi
        _opk_desc="$(_opk_ddev_describe)"
        _opk_url2="$(_opk_browser_url "$_opk_desc" "$@")"
        if [ -n "$_opk_url2" ]; then
            _opk_url="$_opk_url2"
        fi
    fi
    printf '%s\n' "$_opk_url"
    _opk_browser_open "$_opk_url"
    return 0
}

# _opk_browser_cmds: command names whose ddev run opens a browser —
# `launch` itself plus the wrappers (mailpit, the phpmyadmin/adminer
# add-ons, xhgui). Their URL comes from `ddev describe -j`: the
# built-ins carry theirs in dedicated fields, add-on commands appear as
# raw.services.<name> — CUSTOM project host commands of the same name
# only open their browser when describe carries a service of that name
# too (otherwise they plain-run as opencode and the browser stays
# closed). Extendable via
# /etc/opencode-permissions-kit/ddev-browser-cmds.conf (one name per
# line, '#' comments allowed) for project-specific browser commands.
_opk_browser_cmds() {
    printf '%s\n' launch mailpit phpmyadmin adminer
    _opk_bcc="${OPK_BROWSER_CMDS_CONF:-/etc/opencode-permissions-kit/ddev-browser-cmds.conf}"
    [ -f "$_opk_bcc" ] && grep -v '^[[:space:]]*#' "$_opk_bcc" 2>/dev/null | grep -v '^[[:space:]]*$'
    return 0
}

# _opk_is_browser_cmd <cmd> [subcmd]: true when this ddev invocation
# opens a browser. xhgui only does so bare or as "xhgui launch" — its
# on/off/status are plain daemon commands.
_opk_is_browser_cmd() {
    if [ "$1" = "xhgui" ]; then
        case "${2:-}" in
            "" | launch) return 0 ;;
            *) return 1 ;;
        esac
    fi
    for _opk_bc in $(_opk_browser_cmds); do
        [ "$_opk_bc" = "$1" ] && return 0
    done
    return 1
}

ddev() {
    # No numeric fallback on the probe (#568 a D7): with the opencode
    # user missing (half-uninstalled kit) `id -u opencode || echo 0`
    # made a ROOT shell match the direct arm and run ddev as root (ddev
    # refuses root itself) — the arm means "already running AS the
    # opencode user", and a missing user never satisfies that.
    if _opk_ocuid=$(id -u opencode 2>/dev/null) && [ "$_opk_ocuid" = "$(id -u)" ]; then
        command ddev "$@"
    else
        # Bootstrap hint BEFORE the run: on a fresh typo3 clone `ddev
        # start` fails with a cryptic EPERM (ddev chmods the project
        # root while TYPO3 is undetected — owner-only operation). The
        # hint names the one-command fix while the error is still ahead.
        case "${1:-}" in
            start | restart) _opk_bootstrap_hint 2>/dev/null || true ;;
        esac
        if _opk_is_browser_cmd "${1:-}" "${2:-}"; then
            # Browser commands (issue #20): URL computed as opencode —
            # see _opk_ddev_browser above.
            _opk_ddev_browser "$@"
        else
            /usr/bin/sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode "$@"
        fi
    fi
    _opk_rc=$?
    # ${1:-}: the exported function may land in child scripts running
    # `set -u` that call ddev without arguments (issue #18).
    # issues #94 + #279: through ddev 1.25.5, EVERY ddev invocation
    # re-capped group-write on the project's command files (ddev walked
    # .ddev/commands in its process init and chmodded each file to 0755,
    # capping the inherited ACL mask below g+w — describe/--version/IDE
    # describe-polls included, not just the tree-creating four), so the
    # heal follows every command. ddev 1.25.6 (ddev#9031/#9032) keeps
    # group-write on command files — the heal stays for older installs
    # and the tree-creating writes. Still cheap, still never changes
    # ddev's own exit code.
    _opk_ddev_reshare
    # issue #149 finding 1: dev-owned mode flags the project the moment
    # `ddev config` creates it (silent when off or already flagged).
    case "${1:-}" in
        config) _opk_devowned_flag ;;
    esac
    case "${1:-}" in
        start | restart) _opk_hosts_hint 2>/dev/null || true ;;
    esac
    return "$_opk_rc"
}

# _opk_ddev_reshare (issue #94, widened to every invocation by #279):
# after EVERY ddev command, re-run the group-write heal on the project's
# .ddev through the sudoers helper (bin/ddev-as-opencode --opk-ensure-shared
# — runs as opencode, owner-only chmod on its own files, zero new
# privilege). #94 covered the tree-creating commands (ddev's explicit
# 0755/0644 cap the inherited ACL mask); #279 showed ddev ALSO chmodded
# .ddev/commands/** to 0755 during its process init on every invocation
# (command-list walk), so describe/--version/IDE polls re-capped the
# tree seconds after any heal — without the per-command heal, `git pull`
# on teammate-delivered .ddev/ files failed with "permission denied".
# ddev 1.25.6 (ddev#9031/#9032) keeps group-write on command files; the
# heal stays for older installs and the #94 tree-creating writes. Cheap,
# silent, never changes the ddev command's own exit code.
_opk_ddev_reshare() {
    [ -d "$PWD/.ddev" ] || return 0
    /usr/bin/sudo -u opencode \
        /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --opk-ensure-shared "$PWD/.ddev" \
        >/dev/null 2>&1 || true
    return 0
}

# _opk_devowned_flag (issue #149, finding 1): after `ddev config` created
# a project, dev-owned mode writes the disable_settings_management flag
# into the fresh .ddev/config.yaml via the sudoers helper (as opencode —
# config.yaml was just written by opencode, or is group-writable in a
# clone). New projects are dev-owned from birth; without this they
# silently ran the handover model until the next root-run scan. The
# helper prints the one-line "commit it" note — and its WARNINGs, which
# this mode routes to stdout (0.0.46b W1): the 2>/dev/null on the sudo
# call below discards stderr, which used to swallow every
# ddev_devowned_flag warning on this exact path. Silent whenever anything
# is off: mode off, no project config in the cwd, already flagged, or
# the helper call fails (best-effort, never fails the ddev command).
_opk_devowned_flag() {
    [ -f "$PWD/.ddev/config.yaml" ] || return 0
    # OPK_DDEV_HANDOVER_LIB overrides the lib path for tests (same
    # convention as OPK_BROWSER_CMDS_CONF above / OPK_INSTALL_CONF in the
    # lib) — keeps the hook's gates functionally pinnable on hosts
    # without a deployed kit (0.0.46a F2; the sudo call itself stays
    # static-pinned: it uses the absolute /usr/bin/sudo).
    _opk_dhl="${OPK_DDEV_HANDOVER_LIB:-/usr/local/lib/opencode-permissions-kit/sh/ddev-handover.sh}"
    # -r joins -f (#946, the resolver class): this runs in the developer's
    # interactive shell -- a mode-000 lib passed existence and dash died
    # raw at the source; extending keeps the designed silent skip.
    [ -f "$_opk_dhl" ] && [ -r "$_opk_dhl" ] || return 0
    # shellcheck disable=SC1090  # test override / deployed kit path, checked above
    . "$_opk_dhl"
    ddev_devowned_enabled || return 0
    ddev_devowned_flagged "$PWD" && return 0
    /usr/bin/sudo -n -u opencode \
        /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --opk-devowned-flag "$PWD" \
        2>/dev/null || true
    return 0
}

# _opk_hosts_hint: after start/restart, list the hostnames missing from the
# Windows hosts file together with the ready-made add command. Silent (no
# output, no failure) whenever anything is off: not WSL2, no project in the
# current directory, lib missing, or nothing missing.
_opk_hosts_hint() {
    [ -f /mnt/c/Windows/System32/drivers/etc/hosts ] || return 0
    [ -f /usr/local/lib/opencode-permissions-kit/sh/ddev-hosts.sh ] || return 0
    [ -f "$PWD/.ddev/config.yaml" ] || return 0
    # shellcheck disable=SC1091  # deployed kit path, checked above
    . /usr/local/lib/opencode-permissions-kit/sh/ddev-hosts.sh
    _opk_miss=$(ddev_hosts_missing "$PWD")
    [ -n "$_opk_miss" ] || return 0
    echo ""
    echo "  hint: these hostnames are missing from the Windows hosts file"
    echo "  (your Windows browser cannot resolve them until added):"
    printf '%s\n' "$_opk_miss" | sed 's/^/    /'
    echo ""
    echo "  add them (Windows asks for permission, one command each —"
    echo "  you see exactly what gets added):"
    for _opk_h in $_opk_miss; do
        echo "    opk ddev-hosts-add $_opk_h"
    done
    return 0
}

# _opk_bootstrap_hint: before start/restart, detect the cases that make
# `ddev start` fail with a cryptic EPERM (chmod is owner-only, ddev runs
# as opencode, the target belongs to the developer) and print the
# one-command fix (config.sh handover — root-run; with dev-owned mode on
# it also writes the flag, the durable fix). Covered cases:
#   typo3      fresh clone, TYPO3 undetected: ddev's settings fallback
#              chmods the PROJECT ROOT.
#   maho/modx  settings dirs (app/etc, <docroot>/core/config) chmod'd
#              every start — EPERM when they arrived dev-owned via git
#              (issue #149 finding 5).
#   codeigniter/shopware6/symfony  settings file at the project root
#              (.env/.env.local): ddev chmods the ROOT every start —
#              permanently, no detection switch (issue #149 finding 5).
# Silent whenever anything is off: no project in the cwd, other types,
# TYPO3 detected, targets already opencode-owned, project flagged
# (dev-owned: ddev never touches paths outside .ddev/), or the kit lib
# missing.
_opk_bootstrap_hint() {
    # OPK_DDEV_HANDOVER_LIB: test override like in _opk_devowned_flag
    # above (0.0.46a F2/F6 — functional hint-arm pins need it).
    _opk_dhl="${OPK_DDEV_HANDOVER_LIB:-/usr/local/lib/opencode-permissions-kit/sh/ddev-handover.sh}"
    # -r joins -f (#946, the resolver class -- the _opk_devowned_flag
    # shape above): the designed silent skip instead of a raw dash death.
    [ -f "$_opk_dhl" ] && [ -r "$_opk_dhl" ] || return 0
    [ -f "$PWD/.ddev/config.yaml" ] || return 0
    # Same yaml-subset shapes as the handover readers (issue #843): a
    # quoted key read EMPTY (the hint was suppressed) and a
    # whitespace-preceded trailing comment corrupted docroot past the
    # containment fallback below (".". Read-only consumer — hint
    # placement only, never a write, so no corruption class here.)
    _opk_type=$(sed -n 's/^["'\'']\{0,1\}type["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$PWD/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    case "$_opk_type" in
        typo3 | maho | modx | codeigniter | shopware6 | symfony) ;;
        *) return 0 ;;
    esac
    _opk_docroot=$(sed -n 's/^["'\'']\{0,1\}docroot["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$PWD/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    [ -n "$_opk_docroot" ] || _opk_docroot="."
    # Same containment policy as ddev-handover's _ddev_docroot_sane
    # (sourced further down, so inline here): the agent-writable
    # config.yaml value must stay a contained relative path (0.0.39e S2,
    # wave-f review — read-only consumer, gated for consistency).
    case "$_opk_docroot" in
        /* | *..* | *[!A-Za-z0-9._/-]*) _opk_docroot="." ;;
    esac
    # shellcheck disable=SC1090  # test override / deployed kit path, checked above
    . "$_opk_dhl"
    # Dev-owned (flagged) project: ddev never touches paths outside
    # .ddev/ — the EPERM cannot occur, stay silent.
    ddev_devowned_flagged "$PWD" && return 0
    case "$_opk_type" in
        typo3)
            ddev_typo3_detected "$PWD" "$_opk_docroot" && return 0
            [ "$(stat -c %U "$PWD" 2>/dev/null)" = "opencode" ] && return 0
            echo ""
            echo "  hint: fresh typo3 clone — until composer install, ddev writes its"
            echo "  settings file at the project root and must chmod it (owner-only;"
            echo "  the root belongs to you, ddev runs as opencode). Hand it over once"
            echo "  (the kit hands it back after install):"
            echo ""
            # Placeholder, never the interpolated $PWD (#824 D4, the Y3
            # class's last unfixed site): the cwd's name is agent-plantable
            # in shared trees, and a quote/escape byte in it would break
            # the printed quotes — the pasted line then executes the
            # planted fragment as the dev user. The ddev-migrate.sh
            # import-failure hint and the ddev-hosts.sh manual fallback
            # carry the same rule; the operator is IN the project here,
            # the placeholder loses nothing.
            echo "    sudo opk config handover \"<project-path>\""
            ;;
        maho | modx)
            case "$_opk_type" in
                maho) _opk_tgt="$PWD/app/etc" ;;
                *) _opk_tgt="$PWD/$_opk_docroot/core/config" ;;
            esac
            [ -d "$_opk_tgt" ] || return 0
            [ "$(stat -c %U "$_opk_tgt" 2>/dev/null)" = "opencode" ] && return 0
            echo ""
            echo "  hint: this $_opk_type project's settings dir must be chmod'd by"
            echo "  ddev on every start (owner-only; it arrived dev-owned via git,"
            echo "  ddev runs as opencode). Hand it over once:"
            echo ""
            echo "    sudo opk config handover \"<project-path>\""
            ;;
        codeigniter | shopware6 | symfony)
            [ "$(stat -c %U "$PWD" 2>/dev/null)" = "opencode" ] && return 0
            echo ""
            echo "  hint: this $_opk_type project's settings file lives at the"
            echo "  project root — ddev chmods the ROOT on every start (owner-only;"
            echo "  the root belongs to you, ddev runs as opencode). Hand it over"
            echo "  once (the dev-owned flag is the durable fix):"
            echo ""
            echo "    sudo opk config handover \"<project-path>\""
            ;;
    esac
    # Dev-owned mode: the same command also writes
    # disable_settings_management: true (the durable fix — ddev then never
    # touches paths outside .ddev/, the root stays yours permanently).
    if ddev_devowned_enabled; then
        echo "    (dev-owned mode on: this also writes disable_settings_management:"
        echo "     true into .ddev/config.yaml — commit that line)"
    fi
    echo ""
    return 0
}

# Export for bash child processes (issue #18): vendor scripts like TYPO3's
# vendor/bin/runTests.sh call `ddev` in a CHILD bash shell, where this file
# was never sourced — the script resolved the real binary and ran ddev as
# the developer, colliding with the opencode-owned .ddev/ ("chmod
# .ddev/.webimageBuild: operation not permitted"). Two transports:
#   1. export -f: bash children inherit the function directly via the
#      environment (BASH_FUNC_*). Does NOT survive a #!/bin/sh (dash)
#      wrapper in between — dash drops BASH_FUNC_* entries (invalid
#      identifier names) before exec.
#   2. BASH_ENV: non-interactive bash startups source the file it names
#      before running the script. A plainly-named variable, so dash
#      wrappers (vendor/bin/runTests.sh -> exec the bash target) and
#      Makefile/zsh spawn paths pass it through untouched. Self-
#      referential via BASH_SOURCE (works for repo checkouts and
#      deployed kits alike); never clobbers a user-set BASH_ENV.
# Either way a child bash script — whether it calls `ddev ...` bare or
# resolves it via `command -v ddev` — gets this function and ddev runs as
# opencode there too. sudo's env_reset keeps both out of the opencode
# session (no recursion). Pure dash targets still need the documented
# workarounds — see docs/troubleshooting.md.
# shellcheck disable=SC3045  # bash-only block, guarded above
if [ -n "${BASH_VERSION:-}" ]; then
    export -f ddev _opk_hosts_hint _opk_bootstrap_hint _opk_ddev_reshare _opk_devowned_flag 2>/dev/null || true
    if [ -z "${BASH_ENV:-}" ]; then
        # shellcheck disable=SC3028  # bash-only variable in a guarded block
        _opk_hook="${BASH_SOURCE:-}"
        _opk_hook=$(readlink -f "$_opk_hook" 2>/dev/null || printf '%s' "$_opk_hook")
        [ -n "$_opk_hook" ] && export BASH_ENV="$_opk_hook"
    fi
fi
