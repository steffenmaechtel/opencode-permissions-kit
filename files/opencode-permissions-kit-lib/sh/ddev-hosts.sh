# shellcheck shell=sh
# opencode permissions kit -- ddev-hosts.sh
#
# Windows hosts-file bridge for ddev projects on WSL2 (issue #15 follow-up).
#
# Stock ddev on WSL2 manages the WINDOWS hosts file via ddev-hostname.exe
# + WSL interop. For the kit's ddev user that path is closed (/mnt/c is
# restricted to the developer; interop is broken on many WSL2+systemd
# hosts) — ddev then only WARNS and continues (`ddev start` succeeds,
# "Unable to open hosts file ... permission denied"). The BROWSER still
# cannot resolve custom project_tld domains, so the developer ends up
# editing C:\Windows\System32\drivers\etc\hosts by hand.
#
# This helper closes that gap on the DEVELOPER side only — the agent
# (opencode user) gets no hosts-file access at all:
#
#   ddev_hosts_list <project-dir>      hostnames ddev will serve (from
#                                      .ddev/config.yaml: name+project_tld,
#                                      additional_hostnames, additional_fqdns
#                                      — non-wildcard)
#   ddev_hosts_missing <project-dir>   those NOT yet in the Windows hosts
#   ddev_hosts_add <project-dir>       run `ddev hostname <name> 127.0.0.1`
#                                      AS THE DEVELOPER for every missing
#                                      hostname — ddev's own native path:
#                                      it elevates via ddev-hostname.exe
#                                      (interop) and Windows shows the UAC
#                                      confirmation dialog. Requires working
#                                      interop (see docs/troubleshooting.md).
#
# POSIX sh, SOURCED (kit CLI, ddev-terminal.sh hook) and never executed.
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/ddev-hosts.sh.

DDEV_WIN_HOSTS="${DDEV_WIN_HOSTS:-/mnt/c/Windows/System32/drivers/etc/hosts}"

# _ddev_hosts_yaml_list <file> <key>
# Prints the string items of a YAML scalar-list <key> (inline [a, b] and
# block "- a" forms — the subset ddev writes into config.yaml).
_ddev_hosts_yaml_list() {
    [ -f "$1" ] || return 0
    awk -v key="$2" '
        # CRLF guard (issue #46): a Windows-edited config.yaml carries \r
        # line endings; block-list items would keep theirs and the \r
        # would end up mid-hostname ("name\r.tld") — it garbles terminal
        # output (the tail overwrites the line start) and defeats the
        # hosts-file grep, so an added hostname stays "missing" forever.
        { gsub(/\r/, "") }
        # Quoted keys + space-before-colon are YAML spellings whose
        # VALID shapes ddev resolves (issue #843 sibling sweep,
        # pr-00868 a W2): the plain `key:` match read quoted
        # additional_hostnames/additional_fqdns EMPTY and dropped every
        # entry from the hosts list. Trailing-whitespace block scalars
        # and wrapped flow lists are further VALID spellings ddev
        # resolves (issue #934 D1) — trimmed / continuation-joined
        # below, so the list reads as ddev resolves it. A flow list
        # entirely on its own line under the empty-value key joins
        # in the inlist block below too (issue #1173 — it used to
        # be silently dropped from the hosts hint). The remaining
        # admitted class beyond the valid shapes (degenerate quotes,
        # glued `key :value`, and an UNCLOSED flow list — the join
        # below runs to EOF or the next `]`, which can sit in a later
        # value, and its comma fragments can then surface as garbage
        # in the hosts hint; charset-clean fragments pass the hint
        # gate) lands only on configs ddev rejects outright (residual
        # accepted: each hint add is user-confirmed, #1126 a A2).
        $0 ~ "^[[:space:]]*[\"'\'']*" key "[\"'\'']*[[:space:]]*:" {
            line = $0
            sub(/^[^:]*:[[:space:]]*/, "", line)
            sub(/[[:space:]]+#.*$/, "", line)
            if (line ~ /^\[/) {
                # A wrapped flow list (`[a,` newline ` b]`) is a VALID
                # spelling ddev resolves to both hostnames (issue #934
                # D1): the first-fragment exit dropped every
                # continuation item and the hosts hint under-reported.
                # Join lines until the closing bracket. getline records
                # bypass the main-loop CRLF guard, so the strips below
                # carry CR and comments for them per line.
                sub(/^\[/, "", line)
                while (line !~ /\]/ && (getline nxt > 0)) {
                    gsub(/\r/, "", nxt)
                    sub(/[[:space:]]+#.*$/, "", nxt)
                    sub(/^#.*$/, "", nxt)
                    line = line " " nxt
                }
                sub(/\].*$/, "", line)
                n = split(line, a, ",")
                for (i = 1; i <= n; i++) {
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", a[i])
                    gsub(/["'\'']/, "", a[i])
                    if (a[i] != "") print a[i]
                }
                exit
            }
            inlist = 1; next
        }
        inlist {
            if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
                line = $0
                sub(/^[[:space:]]*-[[:space:]]*/, "", line)
                sub(/[[:space:]]+#.*$/, "", line)
                gsub(/["'\'']/, "", line)
                # Trailing whitespace on a block scalar (`- shop   `)
                # survives into the hostname and defeats the
                # hosts-file grep (issue #934 D1 sibling) — trim like
                # the flow arm above.
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                if (line != "") print line
            } else if ($0 ~ /^[[:space:]]*\[/) {
                # A flow list on its OWN line under the empty-value
                # key (`additional_hostnames:` newline
                # `  [extra1, extra2]`) is a VALID spelling ddev
                # resolves to both hostnames (issue #1173): an
                # indented line like this matched neither the item
                # arm above nor the terminator below and was
                # silently dropped — the hosts hint under-reported
                # (a column-0 `[` instead hit the old terminator).
                # Same join as the
                # key-line flow arm. getline records bypass the
                # main-loop CRLF guard, so the strips below carry CR
                # and comments for them per line.
                line = $0
                sub(/[[:space:]]+#.*$/, "", line)
                sub(/^[[:space:]]*\[/, "", line)
                while (line !~ /\]/ && (getline nxt > 0)) {
                    gsub(/\r/, "", nxt)
                    sub(/[[:space:]]+#.*$/, "", nxt)
                    sub(/^#.*$/, "", nxt)
                    line = line " " nxt
                }
                sub(/\].*$/, "", line)
                n = split(line, a, ",")
                for (i = 1; i <= n; i++) {
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", a[i])
                    gsub(/["'\'']/, "", a[i])
                    if (a[i] != "") print a[i]
                }
                exit
            } else if ($0 ~ /^[^[:space:]]/) {
                inlist = 0
            }
            next
        }
    ' "$1" 2>/dev/null
    return 0
}

# ddev_hosts_list <project-dir>
# Prints the hostnames ddev's GetHostnames() would serve for the project
# (mirrors pkg/ddevapp/config.go): "<name>.<project_tld>" (name defaults
# to the directory basename, tld to ddev.site), "<item>.<project_tld>"
# per additional_hostnames, additional_fqdns as-is. Wildcards skipped —
# they cannot live in a hosts file. No .ddev/config.yaml => no output.
ddev_hosts_list() {
    dhl_proj="${1:-}"
    [ -n "$dhl_proj" ] && [ -f "$dhl_proj/.ddev/config.yaml" ] || return 0
    # Quoted keys + whitespace-preceded trailing comments (issue #843,
    # sibling sweep): `"name": x` is valid YAML ddev resolves — the old
    # sed read it EMPTY (basename/tld fallback), and `name: mysite #
    # note` fed `mysite#note` into hostname/tld material for the
    # hosts-missing/add logic. Impact bounded to renamed and
    # non-default-tld projects (the default *.ddev.site needs no hosts
    # entry — ddev's wildcard DNS resolves it).
    dhl_name=$(sed -n 's/^["'\'']\{0,1\}name["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dhl_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'" | tr '[:upper:]' '[:lower:]')
    [ -n "$dhl_name" ] || dhl_name=$(basename "$dhl_proj" | tr '[:upper:]' '[:lower:]')
    dhl_tld=$(sed -n 's/^["'\'']\{0,1\}project_tld["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dhl_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    [ -n "$dhl_tld" ] || dhl_tld="ddev.site"
    # Collect via command substitution (single stream): nested
    # pipe-while subshells write interleaved and can RACE a downstream
    # `read` — the aggregate keeps the output deterministic.
    dhl_extra=$(
        {
            _ddev_hosts_yaml_list "$dhl_proj/.ddev/config.yaml" additional_hostnames |
                while IFS= read -r dhl_h; do printf '%s.%s\n' "$dhl_h" "$dhl_tld"; done
            _ddev_hosts_yaml_list "$dhl_proj/.ddev/config.yaml" additional_fqdns |
                while IFS= read -r dhl_f; do
                    case "$dhl_f" in *\**) continue ;; esac
                    printf '%s\n' "$dhl_f"
                done
        } | sort
    )
    printf '%s.%s\n' "$dhl_name" "$dhl_tld"
    [ -n "$dhl_extra" ] && printf '%s\n' "$dhl_extra"
    return 0
}

# ddev_hosts_missing <project-dir> [hosts-file]
# Prints the project's hostnames that are NOT in the Windows hosts file
# (default $DDEV_WIN_HOSTS) — EXCEPT hostnames under the default tld
# (*.ddev.site): ddev's public wildcard DNS already resolves them to
# 127.0.0.1, no hosts entry is ever needed (issue #21; ddev itself stopped
# managing hosts entries for the default tld). An unreadable hosts file
# counts as "all missing" — the hint then still shows, ddev-host-add
# re-checks.
ddev_hosts_missing() {
    dhmi_proj="${1:-}"
    dhmi_hosts="${2:-$DDEV_WIN_HOSTS}"
    # Aggregate first (single stream — see ddev_hosts_list for the race),
    # then filter line by line in a plain loop writing to stdout directly.
    dhmi_list=$(ddev_hosts_list "$dhmi_proj")
    [ -n "$dhmi_list" ] || return 0
    # Glob-off around the loop (#824 D3, kept as belt after #881 WO-2):
    # the iteration is LINE-WISE now (the for-word split also broke on
    # interior spaces — a space-carrying yaml list item "foo bar" reached
    # the gate as two charset-clean FRAGMENTS, each rendered/added as its
    # own hostname), and `read` never expands what it reads. The glob-off
    # stays confined to this call as cheap defense around list-derived
    # tokens: a wildcard entry (the fqdns leg filters wildcards, the
    # hostnames leg does not) arrives as its raw token and the charset
    # gate refuses it (* is outside the allowed charset) — the 0.0.39a
    # S5 design assumption restored. The loop runs in a SUBSHELL (R-a5):
    # an unconditional `set +f` would flip a `set -f` caller's state back
    # on, and an errexit (printf-EPIPE) mid-loop would skip the restore
    # entirely — the subshell confines the glob-off to this call in both
    # directions; the caller's state is untouched.
    (
        set -f
        # Line-wise iteration (#881 WO-2): the list is newline-separated
        # (one hostname per line, ddev_hosts_list), so a whole line
        # arrives per iteration — a space-carrying item reaches the
        # charset gate WHOLE and is refused (whitespace is outside the
        # allowed charset), instead of passing as fragments. ddev itself
        # does not write such names, so nothing legitimate is lost.
        while IFS= read -r dhmi_h; do
            [ -n "$dhmi_h" ] || continue
            # Hostnames only ever contain letters, digits, dots and hyphens,
            # and must START with a letter or digit — a leading hyphen would
            # reach `ddev hostname` as an option-looking argv. Anything else
            # (whitespace, quotes, metacharacters) is refused here instead of
            # being trusted on the way into argv and printed hints
            # (review 0.0.39a S5, fix-wave review).
            case "$dhmi_h" in
                [!A-Za-z0-9]* | *[!A-Za-z0-9.-]*) continue ;;
            esac
            case "$dhmi_h" in
                *.ddev.site) continue ;;
            esac
            # Exact field comparison (0.0.38 C22): interpolating the hostname into a
            # grep -E pattern mis-matches on regex metacharacters — a name
            # with "[y]" never matched (re-added forever), "+" false-matched
            # other names. Fields 2+ are the names; field 1 is the IP. CR is
            # stripped first — a Windows-edited hosts file carries CRLF and
            # "name\r" would never equal the checked name (issue #46).
            if [ -f "$dhmi_hosts" ] && awk -v h="$dhmi_h" '
                { gsub(/\r/, ""); for (i = 2; i <= NF; i++) if ($i == h) found = 1 }
                END { exit !found }
            ' "$dhmi_hosts" 2>/dev/null; then
                continue
            fi
            printf '%s\n' "$dhmi_h"
        done <<DHMI_LIST
$dhmi_list
DHMI_LIST
    )
    return 0
}

# ddev_hosts_add <project-dir|hostname>
# Adds hostnames via ddev's own elevation path, run AS THE DEVELOPER
# (ddev must not run as the agent user here — the Windows hosts file and
# interop belong to the developer). One ddev call per hostname (ddev
# hostname takes a single name); Windows may show one UAC dialog per call.
# Prints a manual fallback when ddev or interop fails.
# Two modes (issue #21): an existing DIRECTORY adds that project's missing
# hostnames; a HOSTNAME adds exactly that one name — the per-hostname
# commands the status/hints print, so the user sees and adds exactly what
# was reported.
# _dha_hostname <name> (pr-309 c M1): run `ddev hostname <name> 127.0.0.1`
# from / — through ddev 1.25.5 ddev's command walk chmodded
# .ddev/commands/** on every in-project non-root invocation (issue #279),
# and the opk dispatcher preserves the operator's cwd through its sudo
# hop; as the dev user the 0755 chmod even succeeded on dev-owned trees
# (ddev 1.25.6 keeps group-write — the neutral cwd stays cheap defense).
# The hostname subcommand is name-addressed
# and cwd-independent, so the neutral cwd costs nothing (the same
# choke-point pattern as the handover/migrate runners, pr-309 b).
_dha_hostname() {
    if [ -n "$dha_dev" ]; then
        sudo -u "$dha_dev" env HOME="$dha_dev_h" sh -c 'cd / && exec "$@"' hosts-run \
            "$dha_bin" hostname "$1" 127.0.0.1
    else
        (cd / && "$dha_bin" hostname "$1" 127.0.0.1)
    fi
}

ddev_hosts_add() {
    dha_arg="${1:-}"
    [ -n "$dha_arg" ] || dha_arg="$PWD"
    # Display twin (#1076 pr 3, the ledger's DDEV_WIN_HOSTS seam rows —
    # the triage ledger's boundary decision 3): the info rows below
    # render the A4 charset strip of the path-shaped seam value. The
    # strip masks backslash, so the echo rows stay byte-safe.
    # Vacuous-today: the seam ships its kit default and only tests set
    # it (operator-only reachable). Degrade-to-empty on a missing tr is
    # the documented WARN-row choice (no paste duty). Raw
    # $DDEV_WIN_HOSTS stays every read's operand.
    dha_hosts_show="$(printf '%s' "$DDEV_WIN_HOSTS" | tr -c 'A-Za-z0-9_./-' '?')" || dha_hosts_show=""

    dha_conf="${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    dha_dev="${DDEV_HOSTS_DEV_USER:-}"
    [ -n "$dha_dev" ] || {
        [ -f "$dha_conf" ] &&
            dha_dev=$(sed -n 's/^DEFAULT_USER=//p' "$dha_conf" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//")
    }
    # Shape-gate the resolved value (#896 S1, the bin/opk root-arm
    # sibling contract): a flag-shaped value (`-n`, `-nu`) STEERS the
    # caller guard below — GNU id answers `id "-nu"` with rc 0 and
    # `id -u "-nu"` with the CALLER's NAME (not the numeric uid), so
    # the guard self-passes, getent misses and the REQUIRED home
    # refusal (issue #1047) names the value — no /home/<flag> is
    # invented — for a sudo that then never runs. Silent-empty like
    # the root arm (the
    # log.sh F19 contract): the emptied value takes the same
    # SUDO_USER rescue route below, best-effort.
    case "$dha_dev" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.]) dha_dev="" ;;
    esac
    # Resolve the caller: prefer the override/install.conf, fall back to
    # SUDO_USER; empty when already running as that user (or root without
    # either) — then run ddev directly.
    if [ -n "$dha_dev" ] && id "$dha_dev" >/dev/null 2>&1 && [ "$(id -u "$dha_dev")" != "$(id -u)" ]; then
        :
    elif [ -n "${SUDO_USER:-}" ] && [ "$(id -u "${SUDO_USER:-x}")" != "0" ]; then
        dha_dev="$SUDO_USER"
    else
        dha_dev=""
    fi

    # Home via getent, REQUIRED (issue #1047): the old /home/<user>
    # fallback pointed ddev at a guessed registry/config directory. An
    # unusable getent or an unresolvable user refuses this command (raw
    # stderr rows, this file's idiom) — the direct arm in
    # _dha_hostname (empty dha_dev, caller IS the user) needs no home
    # and stays refusal-free.
    dha_dev_h=""
    if [ -n "$dha_dev" ]; then
        # Health gate BEFORE the by-name resolution (issue #1278, the
        # #1205 family posture / #1120 absolute-value shape): only an
        # ABSOLUTE command -v hit feeds the [ -x ] probe; a bare name
        # (a shell function/builtin) and a relative hit (a cwd-PATH
        # element classifying against THIS process's CWD) are both
        # non-verdicts and refuse this command fail-closed, so a
        # cwd-planted bin/getent on a hostile PATH never executes below.
        _dhag_bin="$(command -v getent 2>/dev/null || true)"
        _dhag_ok=0
        case "$_dhag_bin" in
            /*) [ -x "$_dhag_bin" ] && _dhag_ok=1 ;;
        esac
        if [ "$_dhag_ok" -eq 0 ]; then
            echo "ddev-hosts: getent is required but not installed or not executable" >&2
            echo "  install the getent provider (Debian/Ubuntu: the libc-bin package) and re-run" >&2
            return 1
        fi
        dha_dev_h=$(getent passwd "$dha_dev" 2>/dev/null | cut -d: -f6 || true)
        [ -n "$dha_dev_h" ] || {
            # The row renders the STRIPPED display twin (the #921 idiom):
            # dha_dev can arrive via the ungated SUDO_USER rescue — a
            # control-byte value must not forge the transcript row; the
            # raw value stays the getent operand above. "missing"
            # dropped from the cause list (#1317 a S2): the gate above
            # refuses an unusable getent.
            _dha_dev_show="$(printf '%s' "$dha_dev" | tr -d '\000-\037\177')"
            echo "ddev-hosts: cannot resolve the home of '$_dha_dev_show' (getent broken or no passwd entry)" >&2
            echo "  install the getent provider (Debian/Ubuntu: the libc-bin package) and re-run" >&2
            return 1
        }
    fi

    dha_bin="$(command -v ddev 2>/dev/null || true)"
    # Absolute-value gate (issue #1205, the #1120 family shape): a
    # relative command -v hit is never adopted — classifying it via
    # [ -x ] would consult this process's CWD; non-absolute falls to
    # the standard locations, absent stays the not-installed refusal.
    case "$dha_bin" in
        /*) [ -x "$dha_bin" ] || dha_bin="" ;;
        *) dha_bin="" ;;
    esac
    [ -n "$dha_bin" ] || { [ -x /usr/local/bin/ddev ] && dha_bin=/usr/local/bin/ddev; }
    [ -n "$dha_bin" ] || { [ -x /usr/bin/ddev ] && dha_bin=/usr/bin/ddev; }
    [ -n "$dha_bin" ] || {
        echo "ddev-hosts: ddev is not installed"
        return 1
    }

    # Hostname mode: not an existing directory and no path separator; a
    # leading dash would reach `ddev hostname` as a flag (argv-passed and
    # quoted, runs as the dev user — 0.0.39g Q6, below the action bar).
    if [ ! -d "$dha_arg" ]; then
        case "$dha_arg" in
            */*)
                echo "ddev-hosts: no ddev project in $dha_arg"
                return 1
                ;;
            -*)
                echo "ddev-hosts: '$dha_arg' is not a hostname (leading dash)"
                return 1
                ;;
        esac
        echo "adding $dha_arg (Windows may ask for permission) ..."
        _dha_hostname "$dha_arg" || {
            echo "  FAILED: $dha_arg — add it manually (see below)"
            return 1
        }
        echo ""
        echo "  Windows hosts file: $dha_hosts_show"
        echo "  manual fallback (Windows PowerShell as admin):"
        # The hint is a placeholder, never the interpolated hostname — a
        # crafted project name must not land inside a command the user is
        # invited to paste into an admin shell (review 0.0.39a S5).
        echo "    Add-Content -Path 'C:\Windows\System32\drivers\etc\hosts' -Value '127.0.0.1 <hostname>'"
        echo "    (the hostname printed above)"
        return 0
    fi

    dha_proj="$dha_arg"
    [ -f "$dha_proj/.ddev/config.yaml" ] || {
        echo "ddev-hosts: no ddev project in $dha_proj"
        return 1
    }

    dha_missing=$(ddev_hosts_missing "$dha_proj")
    if [ -z "$dha_missing" ]; then
        echo "all hostnames already in $dha_hosts_show — nothing to do"
        return 0
    fi

    dha_failed=""
    dha_rc=0
    # Line-wise iteration over the newline-separated list (ddev_hosts_missing
    # validated every entry's charset) via a heredoc: unlike a while-pipe,
    # the loop stays in this shell so dha_rc survives, and unlike a for-word
    # split it does not rely on hostnames being whitespace-free
    # (review 0.0.39a S5).
    while IFS= read -r dha_h; do
        [ -n "$dha_h" ] || continue
        echo "adding $dha_h (Windows may ask for permission) ..."
        _dha_hostname "$dha_h" ||
            {
                echo "  FAILED: $dha_h — add it manually (see below)"
                dha_rc=1
            }
    done <<DHA_LIST
$dha_missing
DHA_LIST
    echo ""
    echo "  Windows hosts file: $dha_hosts_show"
    echo "  manual fallback (Windows PowerShell as admin):"
    echo "    Add-Content -Path 'C:\Windows\System32\drivers\etc\hosts' -Value '127.0.0.1 <hostname>'"
    return "$dha_rc"
}
