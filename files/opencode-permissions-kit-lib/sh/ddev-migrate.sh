# shellcheck shell=sh
# opencode permissions kit -- ddev-migrate.sh
#
# Database bridge for the ddev switch that happens at install time
# (issue #15): pre-kit ddev projects live in the DEFAULT user's registry
# and run against the developer's daemon. After the kit takes over, ddev
# ALWAYS runs as the 'opencode' user against a fresh rootless daemon —
# the developer's containers and database volumes become unreachable.
# Containers cannot move between daemons; SQL dumps are the only
# portable copy. This helper exports them while the developer-side ddev
# still works (install.sh runs it BEFORE the .ddev handover, which
# chowns .ddev to opencode and breaks dev-side `ddev start`).
#
# Modes (see the usage block at the bottom):
#   export  run as root: per registered project (under the given roots)
#          `ddev start` + `ddev export-db` + `ddev stop` as the DEFAULT
#          user — ONE project at a time (a production machine may hold
#          dozens; running them all at once would exhaust RAM) — then one
#          final `ddev poweroff` to free the ports. Dumps land in
#          $DDEV_MIG_BACKUP_ROOT/ddev-migration-<timestamp>/.
#   import  run as root: post-install convenience — per dump `ddev start`
#          + `ddev import-db` as the opencode user. Importing manually
#          per project (`ddev import-db --file=...`) is always possible;
#          dumps are never deleted by the kit.
#   list    show dump directories and their contents.
#
# ddev commands address projects by NAME (the registry key), never by
# path. Projects without a db container (`omit_containers: [db]` in
# .ddev/config.yaml, or `omit_containers_global` in the global config —
# ddev only allows "db"/"ddev-ssh-agent" there) have nothing to export
# and are skipped with a manifest SKIP entry.
#
# Dumps are the safety net, the import is best-effort convenience: every
# per-project failure is non-fatal and reported. Only the DEFAULT
# database of each project is exported; extra named databases need a
# manual `ddev export-db --database=<name>`.
#
# Sourced (install.sh calls the ddev_migrate_* functions) — the CLI
# dispatch lives in bin/ddev-migrate. No ui.sh dependency — plain output,
# callers wrap with their own UI/log calls as needed.
#
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/ddev-migrate.sh.

DDEV_MIG_BACKUP_ROOT="${DDEV_MIG_BACKUP_ROOT:-/var/backups/opencode-permissions-kit}"

# _ddev_migrate_scan_registry <yaml-file>
# Prints "name|approot" pairs from a ddev project-list YAML. No ddev
# binary, no jq — pure awk over the YAML subset ddev actually writes
# (name -> approot map; leading indentation is stripped, so one scanner
# covers both the standalone top-level map and the project_info:-nested
# variant):
#   <name>:
#     approot: /path/to/project
_ddev_migrate_scan_registry() {
    [ -f "${1:-}" ] || return 0
    awk '
        {
            line = $0
            sub(/^[ \t]+/, "", line)
            if (line ~ /^#/) next
            # A yaml comment on the NAME key (`shop: # note`) resolves
            # away — the old end-of-line pattern dropped the whole pair
            # (#1126 a A3).
            if (line ~ /^[^ \t:]+:[[:space:]]*(#.*)?$/) {
                name = line; sub(/:.*/, "", name)
            } else if (line ~ /^approot:/) {
                sub(/^approot:[[:space:]]*/, "", line)
                # A QUOTED value (first char a single or double quote)
                # loses its wrapping quote PAIR only: inside quotes a
                # ` #` is literal data — yaml quotes any scalar
                # carrying it (single quotes are what conformant
                # emitters write), so the quoted shape must reach
                # candidacy whole (#1126 b R1, both spellings since
                # #1126 c T1). A comment AFTER the closing quote stays
                # in the value (hand-edit residual). An UNQUOTED value
                # keeps the A3 behavior: a trailing comment resolves
                # away, a glued `#` stays part of the path — and reads
                # whole where EVERY earlier vintage of this reader
                # corrupted an interior double quote (the whole-line
                # quote gsub; declared delta, #1126 d U2). Mid-value
                # apostrophes in plain paths stay intact. ESCAPED
                # interior characters exceed the pair search: yaml
                # single-quote style DOUBLES an interior apostrophe,
                # and the search stops at the first pair-char — a path
                # carrying BOTH an apostrophe and ` #` (the doubled
                # spelling an emitter writes for it) emits mangled,
                # and the dir test drops the project: the SAME net
                # outcome as every earlier vintage (accepted residual,
                # subset reader contract; #1126 d U1 — the same
                # limitation exists for escaped interior characters in
                # double-quoted values). An empty quoted value emits
                # nothing (the line empties).
                q = substr(line, 1, 1)
                if (q == "\"" || q ~ "[\"'\'']") {
                    rest = substr(line, 2)
                    i = index(rest, q)
                    if (i > 0) line = substr(rest, 1, i - 1) substr(rest, i + 1)
                    else line = rest
                } else {
                    sub(/[[:space:]]+#.*$/, "", line)
                }
                # Trailing whitespace is excluded from yaml plain
                # scalars — trim like the sibling readers before the
                # emit (#1126 a A3).
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                if (name != "" && line != "") printf "%s|%s\n", name, line
            }
        }
    ' "$1" 2>/dev/null
    return 0
}

# ddev_migrate_registry <ddev-home>
# Prints "name|approot" for every project in ddev's global registry —
# from BOTH registry layouts ddev has used: project_list.yaml (ddev >=
# 1.23.0 moved the list into its own file, commit 94d77509a) and the
# legacy project_info: block inside global_config.yaml (ddev < 1.23 and
# not-yet-migrated homes — ddev clears it on first run of a newer
# version). A name present in both (mid-migration) is printed twice —
# harmless: callers filter by approot and the export resume logic skips
# projects whose dump is already in the manifest.
ddev_migrate_registry() {
    dm_rh="${1:-}"
    [ -n "$dm_rh" ] || return 0
    _ddev_migrate_scan_registry "$dm_rh/project_list.yaml"
    _ddev_migrate_scan_registry "$dm_rh/global_config.yaml"
    return 0
}

# ddev_migrate_under_roots <approot> <root> [root ...]
# True (0) when <approot> lies under one of the roots (or equals one).
# A "/" root element is skipped: it strips to the empty pattern, which
# must never become a membership operand — under dash it matched every
# absolute approot, under bash-as-sh a quoted-empty pattern matches
# nothing; either way a stripped-empty element decides nothing
# (issue #728 M2, the #677 WO-2 strip-empty guard).
ddev_migrate_under_roots() {
    dmur_p="${1%/}"
    shift
    for dmur_r in "$@"; do
        # A "/" root strips to the empty string: under dash the
        # membership alternative below degenerates to the glob /*,
        # taking in every absolute approot — an export fed "/"
        # silently took over the whole registry and the outside
        # warning never fired (under bash-as-sh the quoted-empty
        # pattern matched nothing — the safe direction by accident;
        # either way a stripped-empty element must never become a
        # membership pattern; issue #728 M2; the acting caller is
        # bin/ddev-migrate's export arm with operator-typed roots).
        # Skip the element; the remaining roots decide membership
        # (#677 WO-2, the strip-empty guard shape).
        [ -n "${dmur_r%/}" ] || continue
        case "$dmur_p" in "${dmur_r%/}" | "${dmur_r%/}"/*) return 0 ;; esac
    done
    return 1
}

# ddev_migrate_home <user>
# The user's home via getent, DDEV_MIG_DEV_HOME as override (keeps the
# unit tests hermetic — never read a real user's registry there; the
# override also short-circuits the REQUIRED refusal below, so a
# getent-less test drive needs no stubbed user). REQUIRED (issue
# #1047): the old /home/<name> fallback made a relocated home's
# migration read a guessed registry — an empty capture returns 1 with
# the named cause on stderr; the callers render their own skip/refuse
# rows.
ddev_migrate_home() {
    if [ -n "${DDEV_MIG_DEV_HOME:-}" ]; then
        printf '%s\n' "$DDEV_MIG_DEV_HOME"
        return 0
    fi
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): only an absolute executable getent first-hit resolves —
    # a planted or broken getent never executes and lands in the same
    # fail-closed refusal as an empty capture (the row already names
    # the getent cause).
    dmh_ge_bin="$(command -v getent 2>/dev/null || true)"
    dmh_ge_ok=0
    case "$dmh_ge_bin" in
        /*) [ -x "$dmh_ge_bin" ] && dmh_ge_ok=1 ;;
    esac
    dmh_h=""
    if [ "$dmh_ge_ok" -eq 1 ]; then
        dmh_h=$(getent passwd "$1" 2>/dev/null | cut -d: -f6 || true)
    fi
    [ -n "$dmh_h" ] || {
        # UI_SILENT-gated like the sibling finderr note (:277): under
        # `opk status --short` the raw line would break the one-line
        # contract — the consumers render their own counted rows.
        if [ "${UI_SILENT:-0}" != 1 ]; then
            echo "ddev-migrate: cannot resolve the home of '$1' (getent missing/broken or no passwd entry)" >&2
        fi
        return 1
    }
    printf '%s\n' "$dmh_h"
}

# ddev_migrate_projects <ddev-home> <root> [root ...]
# Like ddev_migrate_registry, but only projects whose approot lies under
# one of the registered roots (those are the projects the kit takes over)
# and whose directory still exists.
ddev_migrate_projects() {
    dm_ph="${1:-}"
    shift
    [ -n "$dm_ph" ] || return 0
    ddev_migrate_registry "$dm_ph" | while IFS='|' read -r dm_n dm_ar; do
        [ -n "$dm_ar" ] || continue
        [ -d "$dm_ar" ] || continue
        if ddev_migrate_under_roots "$dm_ar" "$@"; then
            printf '%s|%s\n' "$dm_n" "${dm_ar%/}"
        fi
    done
    return 0
}

# ddev_migrate_outside <ddev-home> <root> [root ...]
# Names of registry projects whose approot is NOT under any of the given
# roots — BEFORE the dir-existence filter: the point is to expose what
# the root filter silently drops (production finding: one of twelve
# projects exported, no hint why).
ddev_migrate_outside() {
    dmo_ph="${1:-}"
    shift
    [ -n "$dmo_ph" ] || return 0
    ddev_migrate_registry "$dmo_ph" | while IFS='|' read -r dmo_n dmo_ar; do
        [ -n "$dmo_ar" ] || continue
        ddev_migrate_under_roots "$dmo_ar" "$@" || printf '%s\n' "$dmo_n"
    done
    return 0
}

# ddev_migrate_missing <ddev-home> <root> [root ...]
# Registry projects UNDER the given roots whose approot directory no
# longer exists, as "name|approot" (#824 D9): ddev_migrate_projects
# drops them silently and ddev_migrate_outside names only NOT-under-
# roots entries — a deleted project the registry still carries got
# neither dump nor mention in the export. The under-roots twin of the
# outside filter; ddev-migrate's list arm already shows such rows
# ("DIRECTORY MISSING"), the export summary now names them too.
ddev_migrate_missing() {
    dmm_ph="${1:-}"
    shift
    [ -n "$dmm_ph" ] || return 0
    ddev_migrate_registry "$dmm_ph" | while IFS='|' read -r dmm_n dmm_ar; do
        [ -n "$dmm_ar" ] || continue
        if ddev_migrate_under_roots "$dmm_ar" "$@"; then
            [ -d "$dmm_ar" ] || printf '%s|%s\n' "$dmm_n" "${dmm_ar%/}"
        fi
    done
    return 0
}

# ddev_migrate_gap <dev-user> <root> [root ...]
# Partial-export detector: prints "<recorded> <registered> <dump-dir>"
# when the CURRENT registry under the roots lists MORE projects than
# the newest manifest ever ATTEMPTED (OK, SKIP and FAIL entries count —
# a project that failed export-db for real, e.g. it never had a
# database, must not nag forever), exit 0; exit 1 when there is no
# manifest, no registry, or no gap. Production finding: a
# legacy-registry install exported 1 of 12 databases, stamped
# DDEV_EXPORTED=1, and every retry silently skipped while eleven
# databases stayed behind in the old daemon.
ddev_migrate_gap() {
    dmg_dev="$1"
    shift
    dmg_dir=$(ddev_migrate_latest_dir)
    [ -n "$dmg_dir" ] || return 1
    # Root never opens a path inside the agent-replaceable dump dir (the
    # invariant the export setup states for itself; 0.0.45c S6): the old
    # `[ -f ]` + grep followed a planted symlink (root read the TARGET —
    # a line-count oracle) and silently failed on a FIFO, suppressing
    # the partial-export warning. Delivery into a root-owned temp
    # instead: find -type f selects only a REGULAR manifest (links and
    # FIFOs are skipped, never opened), the bounded cat caps the
    # residual stat-to-read swap window at 5s (rc 124 fails safe into
    # "no manifest" instead of hanging the installer), and the COPY is
    # parsed, never the original. An empty copy legitimately counts as
    # 0 attempted (the gap warning then fires — correct).
    dmg_stage=$(mktemp) || return 1
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$dmg_stage"
    dmg_finderr=$(mktemp) || {
        rm -f "$dmg_stage" 2>/dev/null || true
        return 1
    }
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$dmg_finderr"
    # find's stderr is kept (#322, the #232 rules-audit idiom): an
    # unreadable dump dir used to masquerade as "no manifest" — this
    # rc 1 silently suppressed the partial-export warning over a tree
    # nobody can read, the exact blind spot this detector exists for.
    # Decision: skip-with-note — no gap is CLAIMED (rc 1 keeps its "no
    # verdict" meaning for both callers), but the unreadable dir names
    # itself on stderr for install/status output.
    dmg_found=$(find "$dmg_dir" -maxdepth 1 -type f -name manifest.conf -print -quit 2>"$dmg_finderr")
    if [ -s "$dmg_finderr" ]; then
        # UI_SILENT-gated (review a B2): status --short's one-verdict-line
        # contract (agent/conventions.md, "Script output style") must
        # survive the note — the ui.sh printers are muted under it, a raw
        # echo is not. The CLI and install paths (no UI_SILENT) keep the
        # stderr note.
        if [ "${UI_SILENT:-0}" != 1 ]; then
            printf '%s\n' "ddev-migrate: cannot inspect $dmg_dir ($(head -1 "$dmg_finderr"))\
 — partial-export check skipped" >&2
        fi
        rm -f "$dmg_stage" "$dmg_finderr" 2>/dev/null || true
        return 1
    fi
    if [ -z "$dmg_found" ] || ! timeout 5 cat "$dmg_found" >"$dmg_stage" 2>/dev/null; then
        rm -f "$dmg_stage" "$dmg_finderr" 2>/dev/null || true
        return 1
    fi
    dmg_have=$(grep -cE '^(OK|SKIP|FAIL)\|' "$dmg_stage" 2>/dev/null || true)
    rm -f "$dmg_stage" "$dmg_finderr" 2>/dev/null || true
    dmg_have=${dmg_have:-0}
    # The home capture is SEPARATE from the projects count (issue #1047):
    # ddev_migrate_home refuses (rc 1 + named stderr row) on an
    # unresolvable home — swallowed inside the old nested substitution it
    # would have degraded the gap detector into "no gap", silently
    # re-arming the very partial-export skip this function exists to
    # surface.
    dmg_home="$(ddev_migrate_home "$dmg_dev")" || return 1
    dmg_now=$(ddev_migrate_projects "$dmg_home/.ddev" "$@" 2>/dev/null | grep -c . || true)
    dmg_now=${dmg_now:-0}
    [ "$dmg_now" -gt "$dmg_have" ] || return 1
    printf '%s %s %s\n' "$dmg_have" "$dmg_now" "$dmg_dir"
    return 0
}

# ddev_migrate_done <opencode-user>
# True (0) when the opencode user already has registered ddev projects —
# the switch already happened, an export would find a broken dev side.
# Both registry layouts count (see ddev_migrate_registry): modern
# project_list.yaml and the legacy project_info: block. DDEV_MIG_OC_HOME
# overrides the home base (keeps unit tests hermetic — the real path is
# always /home/<opencode-user>).
ddev_migrate_done() {
    dm_ocd="${DDEV_MIG_OC_HOME:-/home/${1:-opencode}}/.ddev"
    { [ -f "$dm_ocd/project_list.yaml" ] && grep -q 'approot:' "$dm_ocd/project_list.yaml" 2>/dev/null; } && return 0
    [ -f "$dm_ocd/global_config.yaml" ] && grep -q '^project_info:' "$dm_ocd/global_config.yaml" 2>/dev/null
}

# _ddev_migrate_run_as <user> <cmd...>
# Runs cmd as <user> with HOME/XDG_RUNTIME_DIR set (sudo's env_reset
# drops them; ddev needs HOME for its registry and XDG_RUNTIME_DIR for
# a rootless socket). Callers are root (install.sh / sudo standalone).
_ddev_migrate_run_as() {
    dm_u="$1"
    shift
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): a planted or broken getent never resolves the hop's HOME —
    # the gate failure lands in the same fail-closed return 1 as an
    # empty capture.
    dm_ge_bin="$(command -v getent 2>/dev/null || true)"
    dm_ge_ok=0
    case "$dm_ge_bin" in
        /*) [ -x "$dm_ge_bin" ] && dm_ge_ok=1 ;;
    esac
    dm_h=""
    if [ "$dm_ge_ok" -eq 1 ]; then
        dm_h=$(getent passwd "$dm_u" 2>/dev/null | cut -d: -f6 || true)
    fi
    [ -n "$dm_h" ] || return 1
    dm_i=$(id -u "$dm_u" 2>/dev/null)
    # Each env assignment is ONE argument (0.0.43a F6): a home path with
    # whitespace must never split into a bogus env word. Positional
    # parameters are per-function scope — `set --` rebuilds the command
    # with the caller's "$@" APPENDED (the e2e caught an intermediate
    # draft that dropped them: every helper call degenerated into a
    # command-less `env` print with rc 0 — start "succeeded", no dump).
    if [ -n "$dm_i" ] && [ -d "/run/user/$dm_i" ]; then
        set -- env "HOME=$dm_h" "XDG_RUNTIME_DIR=/run/user/$dm_i" "$@"
    else
        set -- env "HOME=$dm_h" "$@"
    fi
    # pr-309 b M3: the hop runs ddev from / — sudo preserves the caller's
    # cwd, the migrate loops address projects BY NAME while ddev's command
    # walk derives from os.Getwd() (issue #279): through ddev 1.25.5, from
    # a project directory the walk re-capped THAT (possibly unrelated)
    # project — as the dev user even on dev-owned trees, where the 0755
    # chmod succeeded. ddev 1.25.6 (ddev#9031/#9032) keeps group-write on
    # command files; the neutral cwd stays as cheap defense. Every command
    # through this runner is name-addressed or global; the neutral cwd
    # closes the vector.
    sudo -u "$dm_u" sh -c 'cd / && exec "$@"' migrate-run "$@"
}

# _ddev_migrate_bin [user]
# Resolves the real ddev binary: root's PATH, the standard locations,
# then (when <user> is given) that user's private install paths — ddev's
# installer offers a per-user install, and `sudo -u` does not inherit it.
_ddev_migrate_bin() {
    dmb_u="${1:-}"
    dmb_h=""
    # Health gate BEFORE the by-name exec (issue #1205, the #1120 family
    # shape): a planted or broken getent never feeds the per-user ddev
    # candidates — the gate failure empties dmb_h, the per-user legs
    # drop out of the candidate list (the standard locations still
    # resolve).
    dmb_ge_bin="$(command -v getent 2>/dev/null || true)"
    dmb_ge_ok=0
    case "$dmb_ge_bin" in
        /*) [ -x "$dmb_ge_bin" ] && dmb_ge_ok=1 ;;
    esac
    if [ -n "$dmb_u" ] && [ "$dmb_ge_ok" -eq 1 ]; then
        dmb_h=$(getent passwd "$dmb_u" 2>/dev/null | cut -d: -f6 || true)
    fi
    # The per-user candidates are separate quoted words (0.0.43a F6): a
    # home with whitespace used to re-split a string list, and the bare
    # directory prefix passed [ -x ] — emitting a DIRECTORY as the ddev
    # binary. ${dmb_h:+...} expands to nothing (no word) when unset.
    for dm_c in "$(command -v ddev 2>/dev/null || true)" /usr/local/bin/ddev /usr/bin/ddev \
        "${dmb_h:+$dmb_h/.local/bin/ddev}" "${dmb_h:+$dmb_h/bin/ddev}" "${dmb_h:+$dmb_h/.ddev/bin/ddev}"; do
        # -f besides -x: a traversable directory must never qualify.
        # Absolute-value gate (issue #1205, the #1120 family shape):
        # only an absolute candidate feeds the probes — the command -v
        # leg is operator-influenced via PATH, the home legs inherit
        # the passwd db's home field; a relative hit would classify
        # against this process's CWD (the exec hops below run
        # cd /-neutralized, but the classification itself is not).
        case "$dm_c" in
            /*) [ -f "$dm_c" ] && [ -x "$dm_c" ] && {
                echo "$dm_c"
                return 0
            } ;;
        esac
    done
    return 1
}

# _ddev_migrate_list_has_db <yaml-file> <key>
# Prints yes/no: does the YAML scalar-list <key> (omit_containers,
# omit_containers_global) in <file> contain the item "db"? Handles both
# ddev-written forms — inline ("[db, ddev-ssh-agent]") and block
# ("- db" items on following lines). A missing file is "no".
_ddev_migrate_list_has_db() {
    [ -f "$1" ] || {
        echo no
        return 0
    }
    # NOTE: awk `exit` still runs the END block — decide there, once.
    awk -v key="$2" '
        # CRLF guard (issue #46): Windows-edited config.yaml — block-list
        # items would keep their \r and "- db\r" would miss the comparison.
        { gsub(/\r/, "") }
        # Quoted keys + space-before-colon are YAML spellings whose
        # VALID shapes ddev resolves (issue #843 sibling sweep,
        # pr-00868 a W1): the plain `key:` match read a quoted/`key :`
        # omit list as absent, so the exporter ran against a project
        # whose db ddev omits. Trailing-whitespace block scalars and
        # wrapped flow lists are further VALID spellings ddev
        # resolves (issue #934 D1) — trimmed / continuation-joined
        # below, so the omission reads as ddev resolves it. A flow
        # list entirely on its own line under the empty-value key
        # joins in the inlist block below too (issue #1173 — it used
        # to be silently skipped while the inlist scan stayed
        # armed). The remaining admitted class beyond the valid
        # shapes (degenerate quotes, glued `key :value`, and an
        # UNCLOSED flow list — the
        # join below runs to EOF or the next `]`, which can sit in a
        # later value, so a standalone `db` token there misreads as an
        # omit hit) lands only on configs ddev rejects outright. The
        # over-skip direction is safe: no dump is taken from a broken
        # project; on an unclosed list the SKIP row replaces the loud
        # ddev failure with a wrong reason (accepted residual,
        # #1126 a A1).
        $0 ~ "^[[:space:]]*[\"'\'']*" key "[\"'\'']*[[:space:]]*:" {
            line = $0
            sub(/^[^:]*:[[:space:]]*/, "", line)
            # YAML comment positions on the value side (issue #843
            # family settle): comment-after-value — the convention of
            # the ddev-hosts list readers — and comment-as-value
            # (`key: # none`), which must not read as a scalar value
            # and end the list scan.
            sub(/[[:space:]]+#.*$/, "", line)
            sub(/^#.*$/, "", line)
            if (line ~ /^\[/) {
                # A wrapped flow list (`[a,` newline ` b]`) is a VALID
                # spelling ddev resolves to both items (issue #934
                # D1): the first-fragment exit dropped every
                # continuation item and the db omission went unseen.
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
                gsub(/["'\'']/, "", line)
                if (line ~ /(^|[^A-Za-z0-9_-])db([^A-Za-z0-9_-]|$)/) found = 1
                done = 1; exit
            }
            if (line != "" && line != "{}") { done = 1; exit }
            inlist = 1; next
        }
        inlist {
            if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
                line = $0
                sub(/^[[:space:]]*-[[:space:]]*/, "", line)
                sub(/[[:space:]]+#.*$/, "", line)
                gsub(/["'\'']/, "", line)
                # A trailing-whitespace scalar (`- db   `) is a VALID
                # spelling yaml.v3 resolves to `db` (issue #934 D1):
                # the exact match below read the omission as absent
                # and the export ran against a db-less project. Trim
                # like the hosts flow arm first.
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                if (line == "db") found = 1
            } else if ($0 ~ /^[[:space:]]*\[/) {
                # A flow list on its OWN line under the empty-value
                # key (`omit_containers:` newline `  [db,
                # ddev-ssh-agent]`) is a VALID spelling ddev resolves
                # to both items (issue #1173): an indented line like
                # this matched neither the item arm above nor the
                # terminator below and was silently skipped while
                # inlist stayed armed (a column-0 `[` instead hit the
                # old terminator). Same
                # join as the key-line flow arm. getline records
                # bypass the main-loop CRLF guard, so the strips
                # below carry CR and comments for them per line.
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
                gsub(/["'\'']/, "", line)
                if (line ~ /(^|[^A-Za-z0-9_-])db([^A-Za-z0-9_-]|$)/) found = 1
                done = 1; exit
            } else if ($0 ~ /^[^[:space:]]/) {
                inlist = 0
            }
            next
        }
        END { if (found) print "yes"; else print "no" }
    ' "$1" 2>/dev/null
}

# ddev_migrate_has_db <approot> <dev-ddev-home>
# <dev-ddev-home> is the dev user's .ddev DIRECTORY (the global config
# is read from there) — callers append .ddev to the raw getent home.
# True (0) when the project at <approot> HAS a db container — only those
# are exportable. False when `omit_containers: [db]` (project config) or
# `omit_containers_global: [db]` (global config) omits it — ddev only
# ever allows "db" and "ddev-ssh-agent" there (pkg/nodeps/values.go).
ddev_migrate_has_db() {
    dm_root="${1:-}"
    dm_home="${2:-}"
    [ -n "$dm_root" ] || return 1
    [ "$(_ddev_migrate_list_has_db "$dm_root/.ddev/config.yaml" omit_containers)" = "yes" ] && return 1
    [ "$(_ddev_migrate_list_has_db "$dm_home/global_config.yaml" omit_containers_global)" = "yes" ] && return 1
    return 0
}

# _ddev_migrate_show <value>
# Sanitized-for-DISPLAY form of a registry/manifest-derived string (and,
# since pr-01066 a A6 / issue #1067, of the dump-dir import argv): every
# byte outside printable ASCII becomes '?', and backslash RUNS
# collapse to a single '?' — an embedded newline joins the collapse
# (the #943 tr leg, below). Escape bytes in a tampered name, approot or
# dump operand must not forge transcript lines at the very messages
# that report the tampering (#642 a S1, the uninstall-core pr-00263
# a F9 class); the backslash leg is the same duty one step later
# (#670 a M1): a LITERAL backslash survives the printable-range scrub,
# and the kit's rows render through `echo`, whose dash variant
# interprets `\033`-style escapes — a scrubbed `p\033[31m` would
# re-materialize the raw ESC byte at display time (bash-as-sh prints
# it literally; /bin/sh is dash on the kit's primary targets). Display
# only — the raw value stays the data currency (manifest lines, grep
# -F operands, argv, paths).
_ddev_migrate_show() {
    # Run-collapsing (#642 b S2): non-printable bytes degrade to one
    # '?' per RUN — a multi-byte UTF-8 character (and any adjacent
    # ones) share a single '?', not one per byte or per character.
    # Backslash runs share the collapse for the same reason (the
    # doctor display copies strip them outright, doctor-core's
    # `tr -d '\\'` sites). The tr leg feeds the newline to sed first
    # (issue #943, the #925 r1 A1 class): 0x0A is sed's record
    # separator — the pattern classes can never match it in-line, so a
    # planted LF passed byte-identical and row-split whatever row
    # rendered the value with a fully attacker-chosen second line;
    # translated to 0x01 it joins the non-printable run collapse like
    # every other control byte (the same leg _ddev_handover_show has
    # carried since its #925 wave, commit c6e39680).
    printf '%s' "$1" | LC_ALL=C tr '\n' '\001' |
        LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/[\\][\\]*/?/g'
}

# ddev_migrate_export <dev-user> <opencode-user> <opencode-group> <root> [root ...]
# Creates a fresh dump directory, exports every eligible project's
# database as the dev user, powers the old daemon down, then hands the
# dumps to the opencode user (group-readable for the developer). Sets
# DD_MIG_DUMP_DIR / DD_MIG_OK / DD_MIG_FAIL / DD_MIG_FAILLIST for the
# caller. OK/FAIL stay EMPTY until the accounting ran (0.0.44e E1; the
# FAILLIST reset joined them 0.0.44f F3 — the completion contract now
# covers every state var): a refused or aborted export leaves them
# empty, so the caller can tell a COMPLETED export (numeric counts)
# from an incomplete one — the old entry-time zeroing made a
# tamper-refused run indistinguishable from a clean 0/0 one and the
# installer stamped DDEV_EXPORTED=1 over it. Returns 0 when at least
# one dump was written.
ddev_migrate_export() {
    dm_dev="$1"
    dm_oc="$2"
    dm_ocg="$3"
    shift 3
    DD_MIG_DUMP_DIR=""
    DD_MIG_OK=""
    DD_MIG_FAIL=""
    DD_MIG_FAILLIST=""
    dm_bin=$(_ddev_migrate_bin "$dm_dev") || {
        echo "  ddev not found — cannot export databases."
        return 1
    }
    # The dev user's ddev home (DDEV_MIG_DEV_HOME override keeps the
    # unit tests hermetic — never read a real user's registry there).
    # REQUIRED (issue #1047): the resolver refuses an unresolvable home
    # with its named stderr row — exporting against a guessed
    # /home/<name> registry would silently export nothing.
    dm_home=$(ddev_migrate_home "$dm_dev") || {
        echo "  cannot resolve the developer home — cannot export databases."
        return 1
    }
    # Same silently-shrinking-dump-set duty for registry entries whose
    # approot dir is GONE (#824 D9; placement R-a1): the dir filter drops
    # them without a dump and the outside warning does not cover them —
    # name them like the outside leg. BEFORE the dm_list empty-check
    # below: when every under-roots entry's dir is gone, dm_list is empty
    # and the early return would say "no ddev projects" without naming
    # the registry's entries — the warning must fire first.
    dm_missing=$(ddev_migrate_missing "$dm_home/.ddev" "$@")
    if [ -n "$dm_missing" ]; then
        echo "  WARNING: $(printf '%s\n' "$dm_missing" | grep -c .) registered ddev project(s)""\
 have a MISSING approot — NOT exported:"
        # Registry-derived names and paths: scrubbed for display (#642 a S1),
        # run-collapsing like the helper (#642 b S2); the first | renders
        # as the name/path separator (further pipes stay literal data).
        # Collapse-not-delete (the #1083-corrected model, install-core's
        # re-seed pipeline): an empty entry renders as the collapsed `?`
        # row — the announced grep -c count hides no silently dropped
        # row. NO tr LF leg: the producer is line-based (a stream-wide
        # tr would merge the whole list into one row — the LF leg is
        # per-VALUE, never stream-wide).
        printf '%s\n' "$dm_missing" |
            LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/^$/?/' -e 's/|/ — /' -e 's/^/    /'
    fi
    # Same placement duty for registry entries OUTSIDE the given roots
    # (R-b4, the placement twin of R-a1): the early return below would
    # say "no ddev projects under the registered roots." without naming
    # them. These entries are legal by design (the kit only takes over
    # registered roots) — but a silently shrinking dump set is the #1
    # migration surprise. Say it loudly, with names.
    dm_outside=$(ddev_migrate_outside "$dm_home/.ddev" "$@")
    if [ -n "$dm_outside" ]; then
        echo "  WARNING: $(printf '%s\n' "$dm_outside" | grep -c .) registered ddev project(s)""\
 are OUTSIDE the given roots — NOT exported:"
        # Names are registry-derived: scrubbed for display (#642 a S1),
        # run-collapsing like the helper (#642 b S2). Collapse-not-delete
        # (the #1083-corrected model — pointer to the dm_missing
        # pipeline's class comment); no tr LF leg (line-based producer).
        printf '%s\n' "$dm_outside" | LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/^$/?/' -e 's/^/    /'
    fi
    dm_list=$(ddev_migrate_projects "$dm_home/.ddev" "$@")
    [ -n "$dm_list" ] || {
        echo "  no ddev projects under the registered roots."
        return 1
    }

    dm_stamp=$(date +%Y%m%d-%H%M%S)
    # Resume: an interrupted install (Ctrl-C mid-export, or the
    # failed-projects abort question) may have left a dump directory
    # behind. Re-use the newest one instead of starting a fresh wave:
    # already-exported projects are skipped, only missing/failed ones are
    # retried — and there is exactly ONE self-contained directory per
    # migration wave (import always reads the newest).
    DD_MIG_DUMP_DIR=$(ddev_migrate_latest_dir)
    # The candidate probe carries the -e || -L disjunction (issue #934
    # D2 + #1128 a S-1): [ -f ] alone is FALSE for a dangling manifest
    # link — the tamper candidate was silently abandoned (a fresh dir
    # started, the loud seed refusal never fired) — and equally blind to
    # the other non-regular classes: a FIFO/socket/directory planted at
    # manifest.conf of an agent-owned FINALIZED dir (750, no sticky)
    # satisfied neither -f nor -L and was abandoned silently, while the
    # seed gate below refuses every not-root/dev-owned entry loudly.
    # ANY existing entry is a resume candidate or tamper evidence —
    # admit it and let the seed gate decide: links and agent-owned
    # entries refuse loudly; a root/dev-owned non-regular entry
    # classifies out of the read (find -type f below), no seed happens
    # and the run re-exports into the same dir (the publish rename
    # heals a FIFO/socket oddity at the first manifest write; a
    # DIRECTORY oddity is never published over — the [ -d ] guard in
    # the publish helpers warns every run until it is removed by
    # hand, #1128 b C1/C2).
    if [ -n "$DD_MIG_DUMP_DIR" ] &&
        { [ -e "$DD_MIG_DUMP_DIR/manifest.conf" ] ||
            [ -L "$DD_MIG_DUMP_DIR/manifest.conf" ]; }; then
        printf '%s\n' "  resuming dump directory: $DD_MIG_DUMP_DIR"
    else
        DD_MIG_DUMP_DIR="$DDEV_MIG_BACKUP_ROOT/ddev-migration-$dm_stamp"
    fi
    # Named cause (#1141 W3): a bare failure here aborted the export
    # unnamed — the installer's completion row ("did not complete — see
    # the REFUSED/failed messages above") pointed at messages this arm
    # never wrote.
    mkdir -p "$DD_MIG_DUMP_DIR" || {
        printf '%s\n' "  cannot create the dump directory $DD_MIG_DUMP_DIR""\
 (backup root unwritable? disk full?) — export aborted" >&2
        return 1
    }
    # dev writes the dumps, the opencode group (dev is a member) keeps
    # them group-readable; finalized below. Mode 3770 (0.0.44b W1):
    # setgid AND sticky — the sticky bit is the load-bearing half. In a
    # plain 2770 dir any group member (the AGENT — the wave's own threat
    # premise) could RENAME root's stage/manifest aside by parent write
    # alone and plant their own; with sticky, rename/unlink of an entry
    # is limited to the entry's owner (root for stage + published
    # manifest; dev keeps full reign over their own dumps). The dir
    # OWNER (dev) stays above sticky by POSIX — accepted: dev is the
    # cooperating principal, the agent is the contained one.
    # The trailing 2>/dev/null || true on these two legs is a RECORDED
    # deliberate leave (the repair-arm false-clean class): the operand
    # is the dir root created earlier in this function — no walk runs,
    # and the act cannot miss a subtree. Failure classes: a vanished
    # mid-run dir or ENOSPC abort the export loudly below (a chown
    # failure leaves the dir root-owned, the dev cannot create dumps);
    # a chmod failure AFTER a successful chown is the quiet sub-case —
    # the dir lands dev-owned 755, the owner keeps write, the export
    # proceeds and only the sticky/setgid window stays unhealed for
    # this run. A skip row would name that dump-dir-local window in a
    # root-run UI; the finalize twins share this disposition.
    chown "$dm_dev:$dm_ocg" "$DD_MIG_DUMP_DIR" 2>/dev/null || true
    chmod 3770 "$DD_MIG_DUMP_DIR" 2>/dev/null || true
    # Root-owned staging (0.0.44a V3, hardened 0.0.44b W1/W2): the dump
    # dir is agent-writable at group level for the whole (minutes-long)
    # export loop, so root must never open a path inside it for writing
    # OR reading (a planted symlink would be truncated/appended THROUGH;
    # reading one copies its target into the agent-readable manifest —
    # a disclosure, not merely content). Three layers:
    #   1. .root-stage (mkdir -m 700: no default-mode window) is a NAME
    #      the agent cannot take or replace — sticky (above) protects
    #      root-owned entries from group rename, and mkdir fails EEXIST
    #      on the taken name;
    #   2. the AUTHORITATIVE manifest lives at $DM_STAGE/manifest.auth —
    #      root reads/writes only there; the dump-dir manifest.conf is a
    #      published COPY (build-new + mv: rename replaces a planted
    #      link itself, never opens its target);
    #   3. the one-time seed reads the dump-dir manifest.conf only when
    #      it classifies as a regular file (a link there means tampering
    #      — abort loudly); after the first publish it is root-owned and
    #      sticky-protected, so the check cannot be raced by the agent.
    # The stage is removed before finalize so chown -R never hands it
    # to the agent.
    DM_STAGE="$DD_MIG_DUMP_DIR/.root-stage"
    rm -rf "$DM_STAGE" 2>/dev/null || true # stale stage from an aborted run
    # Named cause (#1141 W3): EEXIST on the taken name is the designed
    # plant defense (the stage comment above) — a bare failure left the
    # operator without the cause (the installer's completion row points
    # at messages that were never written).
    mkdir -m 700 "$DM_STAGE" || {
        printf '%s\n' "  cannot create the root-only stage $DM_STAGE""\
 (name taken in the window — planted? parent unwritable?) — export aborted" >&2
        return 1
    }
    # Register with the sourcing context's temp registry when one
    # exists (#1232 a S2): an INT/TERM before the first manifest publish
    # strands this dir in a dump dir no later run ever revisits (resume
    # requires manifest.conf, the fresh-dir branch takes a new stamp) —
    # the trap cleanup removes it. The CLI bin's cleanup is dir-capable
    # (rm -rf); install.sh's registry loop carries the same capability.
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$DM_STAGE"
    # Seed (0.0.44b W2, hardened 0.0.44c C3, issue #934 D2 + #984 a D2):
    # trust only a REGULAR file owned by root or the dev — an agent-owned
    # entry (regular or link) is tampering: a forged OK|<project>| line
    # makes the loop silently skip real exports, and wave-a-era resume
    # dirs were non-sticky for the whole inter-run gap, so planting needs
    # no race there. The entry gate carries the -e || -L disjunction (the
    # git-protection-core idiom): [ -e ] alone is FALSE for a dangling
    # link, the whole refusal arm was skipped and the resume candidate
    # silently re-exported fresh — the loud-tamper contract never fired
    # for the dangling spelling.
    if [ -e "$DD_MIG_DUMP_DIR/manifest.conf" ] ||
        [ -L "$DD_MIG_DUMP_DIR/manifest.conf" ]; then
        _seed_owner=$(stat -c %U "$DD_MIG_DUMP_DIR/manifest.conf" 2>/dev/null || true)
        if [ -L "$DD_MIG_DUMP_DIR/manifest.conf" ] ||
            { [ "$_seed_owner" != root ] && [ "$_seed_owner" != "$dm_dev" ]; }; then
            printf '%s\n' "  REFUSED: $DD_MIG_DUMP_DIR/manifest.conf is a symlink\
 or not root/dev-owned — tampering?" >&2
            rm -rf "$DM_STAGE" || true
            return 1
        fi
        # The read carries its two sibling readers' discipline (the gap
        # reader and the import reader — #984 a D2's reference shape):
        # only a REGULAR file is classified and opened (find -type f
        # never matches a FIFO/device node/socket — the bare cat blocked
        # forever on a root/dev-owned FIFO, probed rc 124), and the cat
        # is bounded (timeout 5). Classification or read failure keeps
        # the seed's own safe direction — no seed, an empty stage
        # manifest, the run re-exports everything. find's stderr is
        # discarded: the dump dir is created/resumed and re-permissioned
        # by this same run (root executes the export), root reads it by
        # construction, and the no-seed direction is the safe re-export.
        _seed_reg=$(find "$DD_MIG_DUMP_DIR" -maxdepth 1 -type f -name manifest.conf -print -quit 2>/dev/null)
        if [ -n "$_seed_reg" ]; then
            timeout 5 cat "$_seed_reg" >"$DM_STAGE/manifest.auth" 2>/dev/null || true
        fi
    fi
    [ -f "$DM_STAGE/manifest.auth" ] || : >"$DM_STAGE/manifest.auth"
    # _dm_manifest_add <line>: append to the AUTHORITATIVE copy inside
    # the root-only stage, then publish a fresh copy via atomic rename.
    _dm_manifest_add() {
        # Stage-internal gate (#1138 a A1, the drop arm's gate extended
        # to the append): only a REGULAR file is written — a planted
        # dir/link/FIFO must not fail the append silently and let the
        # staged twin below REPLACE the published manifest with an empty
        # file (the errexit-ignored caller context — the installer's
        # || true — never aborts, the CLI wrapper runs set -u only).
        # Refuse + warn + keep the stage state; a re-run re-exports the
        # project.
        if [ ! -f "${DM_STAGE:?}/manifest.auth" ] ||
            [ -L "${DM_STAGE:?}/manifest.auth" ]; then
            echo "  warn: stage manifest path is not a regular file — could not record""\
 the export line (a re-run will re-export it)" >&2
            return 0
        fi
        printf '%s\n' "$1" >>"$DM_STAGE/manifest.auth"
        _dma_pub="$DM_STAGE/manifest.$$"
        cat "$DM_STAGE/manifest.auth" >"$_dma_pub"
        # Directory-destination guard (#568 c U1, class sweep with the
        # import side's _dmi_drop_publish): mv -f into an existing
        # DIRECTORY absorbs the temp silently (rc 0) — warn instead,
        # never publish into the swap; the next run's seed refuses an
        # agent-owned manifest path loudly either way.
        if [ -d "$DD_MIG_DUMP_DIR/manifest.conf" ]; then
            rm -f "$_dma_pub" 2>/dev/null || true
            echo "  warn: dump manifest path is a directory — could not republish""\
 the export manifest (the stage copy stays authoritative)" >&2
        else
            # Publish-mv warn arm (#824 D8, the #568 c X3 contract the
            # import twin already carries): every arm warns, never
            # silent fail-soft — a failed publish lags manifest.conf
            # behind the stage (the run's own accounting still reads the
            # stage), so the next run re-exports what this line covered.
            mv -f "$_dma_pub" "$DD_MIG_DUMP_DIR/manifest.conf" 2>/dev/null || {
                rm -f "$_dma_pub" 2>/dev/null || true
                echo "  warn: could not republish the export manifest — the stage copy""\
 stays authoritative, a re-run will re-export it" >&2
            }
        fi
    }
    # _dm_manifest_drop <project>: remove this project's OK/FAIL/SKIP
    # lines from the authoritative copy and publish the rewrite (same
    # build-new + rename discipline as _dm_manifest_add). All four call
    # sites use it (#1138 a A11): the #264 dump refusal and the two
    # name-shape refusal arms replace the project's entry (drop + FAIL
    # line), the retry path drops alone — so a project never carries two
    # lines: a stale FAIL would
    # re-arm the installer's abort question per re-run, and a stale OK
    # would keep counting DD_MIG_OK over a project that no longer has a
    # dump.
    _dm_manifest_drop() {
        # Display form scrubbed (#642 a S1) — registry-derived name at a
        # root-terminal warn line (the import twin's _ddp_show shape).
        _dmd_show=$(_ddev_migrate_show "$1")
        # Stage-internal gate (#1044, the #568 c U1 idiom generalized to
        # regular-file-only per #1138 a A3/A4/A5): the rewrite is not
        # just a mv — the grep below READS the node (through a planted
        # link: a disclosure), a dangling link installs an EMPTY rewrite
        # rc 0 (both manifests wiped silently) and a FIFO blocks the
        # open. Only a REGULAR file proceeds; refuse + warn + keep the
        # stage state (the #824 D8 contract) — the next run's fresh
        # stage re-exports the project.
        if [ ! -f "${DM_STAGE:?}/manifest.auth" ] ||
            [ -L "${DM_STAGE:?}/manifest.auth" ]; then
            echo "  warn: stage manifest path is not a regular file — could not rewrite""\
 the export manifest (a re-run will re-export it)" >&2
            return 0
        fi
        grep -v -F -e "OK|$1|" -e "FAIL|$1|" -e "SKIP|$1|" \
            "$DM_STAGE/manifest.auth" >"$DM_STAGE/manifest.next" || true
        # Auth-rewrite warn arm (#824 D8): a failed stage rewrite keeps
        # the project's lines — the run continues on the stale stage and
        # the publish below carries the same stale set, so the next run
        # re-exports the project. Never silent.
        mv -f "$DM_STAGE/manifest.next" "$DM_STAGE/manifest.auth" 2>/dev/null || {
            rm -f "${DM_STAGE:?}/manifest.next" 2>/dev/null || true
            echo "  warn: could not drop $_dmd_show from the export manifest —""\
 a re-run will re-export it" >&2
            return 0
        }
        _dma_pub="$DM_STAGE/manifest.$$"
        cat "$DM_STAGE/manifest.auth" >"$_dma_pub"
        # Directory-destination guard (#568 c U1): same class as the
        # add arm above — never publish into a directory swap.
        if [ -d "$DD_MIG_DUMP_DIR/manifest.conf" ]; then
            rm -f "$_dma_pub" 2>/dev/null || true
            echo "  warn: dump manifest path is a directory — could not republish""\
 the export manifest (the stage copy stays authoritative)" >&2
        else
            # Publish-mv warn arm (#824 D8, the #568 c X3 contract):
            # every arm warns, never silent fail-soft.
            mv -f "$_dma_pub" "$DD_MIG_DUMP_DIR/manifest.conf" 2>/dev/null || {
                rm -f "$_dma_pub" 2>/dev/null || true
                echo "  warn: could not republish the export manifest after dropping $_dmd_show —""\
 a re-run will re-export it" >&2
            }
        fi
    }

    # NOTE on loop hygiene: this loop's stdin IS the project list (the
    # printf pipe), and ddev reads stdin (prompt/TUI probing) — without
    # the explicit </dev/null on every ddev invocation below, the first
    # ddev call consumed the remaining list and the loop silently ended
    # after ONE project per run (production finding: 12 databases, one
    # dump per export invocation, resume picked up the next each time).
    printf '%s\n' "$dm_list" | while IFS='|' read -r dm_n dm_ar; do
        # Display forms are scrubbed (#642 a S1) — the raw $dm_n/$dm_ar
        # stay the data currency for manifest lines and operands.
        dm_show=$(_ddev_migrate_show "$dm_n")
        dm_ashow=$(_ddev_migrate_show "$dm_ar")
        echo "  exporting $dm_show ($dm_ashow) ..."
        # Name-shape gate (#612, the export-side twin of the import
        # operand gate #568 a D5 / PR #606): $dm_n is REGISTRY-derived
        # content (project_list.yaml or the legacy project_info block —
        # agent-ownable files, scanned with no name validation; the
        # root filter constrains only the approot). A name carrying a
        # slash or a bare `..` redirects every dump-dir operand
        # "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" out of the dump dir: the
        # symlink/regular-file gates below inspect the ESCAPED path
        # (an out-of-dir REGULAR file passes both), and the acting
        # arms follow it — export-db's --file= write as the dev user,
        # the root rm -f in the failure arms, the $DM_STAGE err
        # redirect. ddev's own project-name validation refuses these
        # shapes too (measured against ddev's source at 319fa3d3d —
        # internal/records/ddev-cli-contract.md; the option-shapes note
        # below carries the detail); this gate closes the class
        # kit-side. Bare `..` builds an in-dir
        # "...sql.gz" operand (no traversal) — refused at the pattern
        # level anyway, same shape hardening as the import gate.
        # Option shapes (#635, the argv arm of the same gate): a
        # dash-leading name rides the ddev command line as an OPTION —
        # start/export-db/stop below address projects by bare name with
        # no `--` separator — and ddev's cobra CLI parses flags in that
        # position: `start` and `stop` really carry `--all`
        # (cmd/ddev/cmd/start.go / stop.go — start: every registered
        # project; stop: every running or container-stopped one —
        # fleet-wide either way, and the one-at-a-time discipline
        # exists for RAM, see the stop comment below), so a forged
        # registry key `--all` reaches
        # exactly that arm as the dev user. ddev-side a `--`
        # end-of-options separator WOULD work (pflag terminates flag
        # parsing at `--`), but the name would have to move after every
        # flag — export-db/import-db take the name before `--file=`, a
        # `--` in front of it would swallow that flag as a positional —
        # rewriting all five acting arms to end in ddev's "could not
        # find requested project" over a name ddev itself can never
        # register: ValidateProjectName enforces RFC 1123 hostname
        # labels (pkg/ddevapp/config.go), which never start with a
        # dash — measured at 319fa3d3d (fact table:
        # internal/records/ddev-cli-contract.md), so the refusal has
        # no false-positive arm. The sibling gate in ddev-hosts.sh
        # (0.0.39g Q6) made the same call for `ddev hostname`: refuse
        # the dash shape, never trust it into argv.
        # Per-project refusal like the operand gates below: FAIL entry
        # (drop-then-add keeps the manifest single-entry), continue
        # with the other projects.
        case "$dm_n" in
            */* | ..)
                echo "    REFUSED — project name escapes the dump dir ($dm_show) — tampering? Repair the registry and re-run" >&2
                _dm_manifest_drop "$dm_n"
                _dm_manifest_add "FAIL|$dm_n|$dm_ar|"
                continue
                ;;
            -*)
                echo "    REFUSED — option-shaped project name ($dm_show) — tampering? Repair the registry and re-run" >&2
                _dm_manifest_drop "$dm_n"
                _dm_manifest_add "FAIL|$dm_n|$dm_ar|"
                continue
                ;;
        esac
        # Dump-operand gates (#264 + #420 a A6): the dump dir is
        # agent-group-writable for the whole minutes-long loop (3770
        # above), and ddev export-db opens --file for WRITING as the dev
        # user — a planted $dm_n.sql.gz link would be truncated THROUGH,
        # clobbering an arbitrary dev-writable path with dump content.
        # The resume probe below cannot catch it: its [ -s ] FOLLOWS the
        # link, so a non-empty target plus an old OK line would
        # resume-mark the project off the plant (and the post-export
        # check comes too late — the write already happened). A6 rounds
        # the gate to NOT-REGULAR (not just links): a FIFO or device
        # node passes [ -L ] and blocks export-db's open/write
        # indefinitely — the dev-side hang this file already closed on
        # the manifest path (find -type f, 0.0.44c C2). REFUSED, never
        # unlinked by the kit: the entry is evidence of tampering, the
        # operator removes it and re-runs. Drop-then-FAIL keeps the
        # manifest single-entry. Per-project continue, not an abort: the
        # loop body is a piped subshell (return cannot exit the
        # function) and the other projects' exports are independent of
        # this operand.
        dm_refuse=""
        [ -L "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ] && dm_refuse="a symlink"
        if [ -z "$dm_refuse" ] && [ -e "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ] &&
            [ ! -f "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ]; then
            dm_refuse="not a regular file"
        fi
        if [ -n "$dm_refuse" ]; then
            printf '%s\n' "    REFUSED: $DD_MIG_DUMP_DIR/$dm_show.sql.gz is $dm_refuse — tampering? Remove it and re-run" >&2
            _dm_manifest_drop "$dm_n"
            _dm_manifest_add "FAIL|$dm_n|$dm_ar|"
            continue
        fi
        # Resume: intact dump + OK entry in THIS directory — skip the
        # start/export/stop cycle and keep the existing dump. Reads the
        # AUTHORITATIVE stage copy (0.0.44b W2), never the dump-dir file.
        # (Fixed-string match, 0.0.44a V23: a project name must never be
        # interpolated as a BRE/ERE — "sh.p" cross-matched "shop".)
        if [ -s "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ] &&
            grep -qF "OK|$dm_n|" "$DM_STAGE/manifest.auth" 2>/dev/null; then
            echo "    already exported — skipping (resume)"
            continue
        fi
        # Drop stale entries for this project (a FAILED or SKIPped run is
        # being retried; the old line must not linger — the installer
        # counts FAIL entries and would re-ask the abort question).
        # Same authoritative-copy discipline (0.0.44b W2) and fixed
        # strings (V23): rewrite auth, publish via rename.
        _dm_manifest_drop "$dm_n"
        # Already handed over? dev-side ddev cannot start it anymore.
        if [ -d "$dm_ar/.ddev" ] && [ "$(stat -c %U "$dm_ar/.ddev" 2>/dev/null)" = "$dm_oc" ]; then
            echo "    SKIP: .ddev already owned by '$dm_oc' (handover done) — dev-side export"
            echo "    is impossible; see docs/troubleshooting.md"
            _dm_manifest_add "SKIP|$dm_n|$dm_ar|handover-done"
            continue
        fi
        # Projects without a db container (omit_containers in the
        # project config, omit_containers_global in the global config)
        # have nothing to export — ddev export-db would just fail.
        # dm_home is the RAW getent home and the global config lives
        # INSIDE <home>/.ddev — pass the .ddev dir (a raw home
        # resolved <home>/global_config.yaml, nonexistent, and the
        # global-omit gate never fired; issue #934 D5).
        if ! ddev_migrate_has_db "$dm_ar" "$dm_home/.ddev"; then
            echo "    SKIP: no db container (omit_containers / omit_containers_global)"
            _dm_manifest_add "SKIP|$dm_n|$dm_ar|no-db-container"
            continue
        fi
        if ! _ddev_migrate_run_as "$dm_dev" "$dm_bin" start "$dm_n" </dev/null >/dev/null 2>&1; then
            echo "    FAILED: ddev start — project left untouched, import this one manually"
            _dm_manifest_add "FAIL|$dm_n|$dm_ar|"
            continue
        fi
        # err file inside the root-owned stage (0.0.44a V3): the dump dir
        # itself is agent-writable — a planted .export-<name>.err link
        # there would be truncated THROUGH by this very redirect.
        dm_err="$DM_STAGE/export-$dm_n.err"
        # [ ! -L ] (#264): the loop-top gate re-checked the operand, but
        # the gate->export window is agent-writable — a link planted
        # there makes export-db write THROUGH it above, and the old
        # success probe ([ -s ] alone) FOLLOWS the link: with an OK line
        # added, the resume would skip the project off the plant forever.
        # The rm -f in the failure arms below unlinks the LINK, never
        # its target.
        if _ddev_migrate_run_as "$dm_dev" "$dm_bin" export-db "$dm_n" \
            --file="$DD_MIG_DUMP_DIR/$dm_n.sql.gz" </dev/null >"$dm_err" 2>&1 &&
            [ ! -L "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ] &&
            [ -s "$DD_MIG_DUMP_DIR/$dm_n.sql.gz" ]; then
            printf '%s\n' "    dump: $DD_MIG_DUMP_DIR/$dm_show.sql.gz"
            _dm_manifest_add "OK|$dm_n|$dm_ar|$dm_n.sql.gz"
        elif grep -q "service db does not exist" "$dm_err" 2>/dev/null; then
            # Runtime twin of omit_containers: the db service never came up
            # (state=doesnotexist) — nothing to export, not a failure.
            rm -f "${DD_MIG_DUMP_DIR:?}/$dm_n.sql.gz" 2>/dev/null || true
            echo "    SKIP: no running db service in this project"
            _dm_manifest_add "SKIP|$dm_n|$dm_ar|no-db-service"
        else
            rm -f "${DD_MIG_DUMP_DIR:?}/$dm_n.sql.gz" 2>/dev/null || true
            echo "    FAILED: ddev export-db — no dump for $dm_show"
            _dm_manifest_add "FAIL|$dm_n|$dm_ar|"
        fi
        rm -f "$dm_err" 2>/dev/null || true
        # Stop this project before the next one starts: a production
        # machine may hold dozens of ddev projects — running them all at
        # once would exhaust RAM. Volumes are kept by plain `ddev stop`.
        _ddev_migrate_run_as "$dm_dev" "$dm_bin" stop "$dm_n" </dev/null >/dev/null 2>&1 ||
            echo "    NOTE: ddev stop failed — stop $dm_show manually to free its resources"
    done

    # One poweroff stops every project AND the old ddev-router: the ports
    # are free for the opencode-side router later. Containers are removed
    # but database volumes stay — nothing is destroyed.
    _ddev_migrate_run_as "$dm_dev" "$dm_bin" poweroff </dev/null >/dev/null 2>&1 &&
        echo "  old ddev powered off (database volumes kept)" ||
        echo "  NOTE: ddev poweroff failed — stop the old projects manually before the first opencode-side start"

    # Accounting reads the AUTHORITATIVE stage copy (0.0.44c C2): the old
    # finalize grep -c opened the dump-dir manifest AFTER chown -R handed
    # dir and file to the agent — a replaced FIFO there would hang root's
    # grep (and the installer) forever. The stage copy is root-only until
    # removed right below. The FAIL project list rides the same copy
    # (0.0.44d F1): the installer's abort question prints it — re-greping
    # the agent-owned manifest there was the sibling site C2's class
    # sweep missed.
    # grep -c always prints the count (0 on no match); || true keeps a
    # zero count from tripping set -e via the assignment's exit status.
    # Only a missing file yields an empty result, hence the :-0 defaults.
    # Accounting gate (#1138 a A2): a planted dir/link/FIFO must not
    # route the empty results into numeric 0/0 — the installer would
    # stamp DDEV_EXPORTED=1 over the broken run and skip the re-export
    # (the exact shape the 503-510 contract exists to prevent). Not a
    # regular file → leave the counters EMPTY (the caller skips the
    # stamp, a re-install re-attempts the export) and warn; the probe
    # is stat-only, a FIFO cannot hang it.
    if [ ! -f "${DM_STAGE:?}/manifest.auth" ] ||
        [ -L "${DM_STAGE:?}/manifest.auth" ]; then
        echo "  warn: stage manifest path is not a regular file — export accounting skipped""\
 (the run reports no counts; a re-install re-attempts the export)" >&2
    else
        DD_MIG_OK=$(grep -c '^OK|' "$DM_STAGE/manifest.auth" 2>/dev/null || true)
        DD_MIG_FAIL=$(grep -c '^FAIL|' "$DM_STAGE/manifest.auth" 2>/dev/null || true)
        DD_MIG_OK=${DD_MIG_OK:-0}
        DD_MIG_FAIL=${DD_MIG_FAIL:-0}
        DD_MIG_FAILLIST=$(grep '^FAIL|' "$DM_STAGE/manifest.auth" 2>/dev/null | cut -d'|' -f2 || true)
    fi

    # Finalize — order per 0.0.45c S2/S5: ALL root-side operand operations
    # happen BEFORE the hand-over, never after it. The old order ran
    # `chown -R` first: from that moment the agent owned the dump dir (no
    # sticky restrains the OWNER), could swap manifest.conf for a symlink
    # and let the trailing root `chown root:<grp>` dereference it
    # (arbitrary chgrp on e.g. /etc/shadow, 0.0.45c S2), and could swap
    # dump entries between find's lstat and chmod's resolution (root mode
    # strip through the link, 0.0.45c S5). New order, three phases:
    #   1. LOCK: root takes the dir itself and drops group-write — the
    #      agent (a group member with the old 3770) loses every write
    #      path into it; sticky is pointless on a root-owned
    #      non-group-writable dir, 750 keeps the dev's read access.
    #   2. operand ops on the LOCKED dir: find ! -type l gates static
    #      plants, and with no agent write path there is no swap race
    #      either. The root stage went first (above) — nothing of it is
    #      ever handed over (0.0.44a V3).
    #   3. hand-over LAST, per entry: the dumps to the agent (import
    #      reads them as the agent), then the dir itself. Never chown -R
    #      over the dir — it would hand the root-owned manifest along
    #      (0.0.44d F2).
    rm -rf "$DM_STAGE" 2>/dev/null || true
    # The 2>/dev/null || true legs below share the pre-loop disposition:
    # direct acts (or -maxdepth 1 walks) over the LOCKED root-owned dir —
    # on local filesystems root's CAP_DAC_OVERRIDE reads every entry, so
    # the walk cannot die by permission and there is no subtree to miss
    # (a squash-NFS backup root is the accepted edge where root CAN be
    # denied — the same cause class the storage-parent probe names).
    # Best-effort by design, not a false-clean (see the pre-loop
    # chown/chmod above).
    chown "root:$dm_ocg" "$DD_MIG_DUMP_DIR" 2>/dev/null || true
    chmod 750 "$DD_MIG_DUMP_DIR" 2>/dev/null || true
    find "$DD_MIG_DUMP_DIR" -maxdepth 1 ! -type l -name '*.sql.gz' \
        -exec chmod 640 {} + 2>/dev/null || true
    # The manifest stays ROOT-owned (0.0.44d F2): an agent-owned manifest
    # would be refused by the resume seed's owner check (0.0.44c C3) —
    # the documented fix-and-re-run path would dead-end on the kit's own
    # finalize output. root:<sharing-group> 0640. NB the finalized dir is
    # 750 agent-owned, no sticky (0.0.44e E3): the agent CAN rename the
    # root-owned manifest there. What actually protects the resume is
    # the seed's refusal — the agent cannot forge a root- or dev-OWNED
    # replacement, so anything it plants is refused loudly.
    find "$DD_MIG_DUMP_DIR" -maxdepth 1 ! -type l -name 'manifest.conf' \
        -exec chown -- "root:$dm_ocg" {} + 2>/dev/null || true
    find "$DD_MIG_DUMP_DIR" -maxdepth 1 ! -type l -name 'manifest.conf' \
        -exec chmod 640 {} + 2>/dev/null || true
    find "$DD_MIG_DUMP_DIR" -maxdepth 1 ! -type l -name '*.sql.gz' \
        -exec chown -- "$dm_oc:$dm_ocg" {} + 2>/dev/null || true
    chown "$dm_oc:$dm_ocg" "$DD_MIG_DUMP_DIR" 2>/dev/null || true
    [ "${DD_MIG_OK:-0}" -gt 0 ]
}

# ddev_migrate_latest_dir
# Newest ddev-migration-* dump directory (or empty).
ddev_migrate_latest_dir() {
    ls -1d "$DDEV_MIG_BACKUP_ROOT"/ddev-migration-* 2>/dev/null | sort | tail -1
}

# ddev_migrate_import [dump-dir]
# Root-only post-install convenience: imports every dump in the (newest)
# dump directory as the opencode user. `ddev start` per project
# registers it in the opencode registry and pulls images on first run.
ddev_migrate_import() {
    _mig_entry='/usr/local/lib/opencode-permissions-kit/bin/ddev-migrate'
    # Display twin (#1076 pr 3, the ledger's paste-me row): the fixed
    # kit literal renders the A4 charset strip (path-shaped constant —
    # the menu row; echo byte-safe since the strip masks backslash;
    # vacuous even — the literal is hardcoded one line up). Raw
    # $_mig_entry stays the paste-me operand.
    _mig_entry_show="$(printf '%s' "$_mig_entry" | tr -c 'A-Za-z0-9_./-' '?')"
    [ "$(id -u)" = 0 ] || {
        echo "ddev-migrate: import must run as root (sudo $_mig_entry_show import)"
        return 1
    }
    dm_dir="${1:-$(ddev_migrate_latest_dir)}"
    # d-M1 (pr-309 d): the empty-dir refusal comes BEFORE the
    # absolutization — the c-S1 case turned "" into "$PWD/", defeating
    # this guard and pointing root's manifest find at the caller's cwd.
    [ -n "$dm_dir" ] || {
        printf '%s\n' "ddev-migrate: no dump directory with a manifest found under $DDEV_MIG_BACKUP_ROOT"
        return 1
    }
    # pr-309 c S1: absolutize — the import hop runs ddev from / (pr-309 b
    # M3), so a RELATIVE dump-dir would resolve its --file arguments
    # against / inside the hop while every pre-flight check ran in the
    # caller's cwd. The default and absolute callers are unaffected.
    case "$dm_dir" in
        /*) ;;
        *) dm_dir="$PWD/$dm_dir" ;;
    esac
    # Stale-stage sweep (#1174, from pr-01165 round 1 D4): an INT/TERM
    # between the republish staging's mktemp -d and its rm -rf strands
    # a root-only .root-stage-import.* under the dump dir's parent —
    # dot-prefixed (the list arm never matches it) and mktemp-random
    # (no later run reuses the name), so the residue sat forever. The
    # mktemp-random names make this glob PARENT-scoped — wider than the
    # export twin's abort arm (the .root-stage rm inside the per-run
    # dump dir, #1232 a Q1): a concurrent import's LIVE stage under the
    # same parent is deleted too, and that run degrades into its
    # best-effort warn arms (a re-run re-imports it) — bounded, warned,
    # never a wrong write; imports are operator-serialized in practice.
    # Residue hygiene for every interrupted run; best-effort and silent
    # (a no-match glob leaves rm the literal pattern, the swallowed
    # error IS the designed no-op).
    dm_parent=$(dirname "${dm_dir:?}")
    rm -rf "${dm_parent:?}"/.root-stage-import.* 2>/dev/null || true
    # Display twin (pr-01066 a A6, issue #1067): the dump-dir operand is
    # the operator's import argv — every row renders the scrubbed form,
    # the raw value stays the gate/argv operand (manifest find, the
    # [ -L ]/[ -f ] gates, --file).
    dm_dirshow=$(_ddev_migrate_show "$dm_dir")
    # Same S6 discipline as ddev_migrate_gap (0.0.45c): the dump dir is
    # agent-owned after finalize, so root never READS its manifest.conf
    # directly — the old `[ -f ]` + `while read <` followed a planted
    # symlink (root read an attacker-chosen target, line by line).
    # Delivery into a root-owned temp via find -type f (only a REGULAR
    # manifest qualifies; links/FIFOs are refused, never opened) with a
    # bounded cat; the loop below parses the COPY.
    # (The empty-dir refusal itself moved ABOVE the absolutization —
    # d-M1, pr-309 d.)
    # 0.0.45d W5: the three failure causes report distinctly — the old
    # conflation printed "no dump directory with a manifest found" for
    # all of them: a mktemp failure returned 1 SILENTLY, and a cat
    # timeout (rc 124, the S6 stat-to-read swap residual) or an
    # unreadable manifest masqueraded as the genuine no-manifest case.
    # #322 adds the fourth cause: find's own stderr is kept (the #232
    # idiom) — an unreadable dump dir is REFUSED by name, never folded
    # into the no-manifest arm it used to silently degrade to.
    dm_manifest=$(mktemp) || {
        echo "ddev-migrate: cannot create a staging temp for the manifest (disk full?)"
        return 1
    }
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$dm_manifest"
    dm_finderr=$(mktemp) || {
        rm -f "$dm_manifest" 2>/dev/null || true
        echo "ddev-migrate: cannot create a staging temp for find errors (disk full?)"
        return 1
    }
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$dm_finderr"
    dm_found=$(find "$dm_dir" -maxdepth 1 -type f -name manifest.conf -print -quit 2>"$dm_finderr")
    if [ -s "$dm_finderr" ]; then
        # The dir leg renders scrubbed (pr-01066 a A6); find's own error
        # line stays as the tool wrote it — its quotearg already escapes
        # non-printables (\033 becomes literal text, probed 2026-12-14),
        # so no raw operand byte rides the diagnostic into this row.
        printf '%s\n' "ddev-migrate: dump directory unreadable — refusing to import from $dm_dirshow""\
 ($(head -1 "$dm_finderr"))"
        rm -f "$dm_manifest" "$dm_finderr" 2>/dev/null || true
        return 1
    fi
    if [ -z "$dm_found" ]; then
        rm -f "$dm_manifest" "$dm_finderr" 2>/dev/null || true
        printf '%s\n' "ddev-migrate: no dump directory with a manifest found under $DDEV_MIG_BACKUP_ROOT"
        return 1
    fi
    if ! timeout 5 cat "$dm_found" >"$dm_manifest" 2>/dev/null; then
        rm -f "$dm_manifest" "$dm_finderr" 2>/dev/null || true
        printf '%s\n' "ddev-migrate: manifest found but unreadable (timeout or permissions)\
 — refusing to import from $dm_dirshow"
        return 1
    fi
    # Capture the manifest's type/inode/owner/mode for the republish
    # adoption (#985 pattern, #1036 c T1): ONE stat beside the gated
    # staging read (GNU stat defaults to lstat — a planted symlink
    # reports as "symbolic link", never its target's 4755), and a
    # second stat re-reads type+inode so a swap between the two reads
    # discards the capture (#1036 d U1). The republish adoption
    # applies the verified literals to the twin in the root-only
    # stage and never re-resolves any dump-dir path at publish time
    # (#1036 b R2's chain, closed at the publish site). LC_ALL=C on
    # both reads: %F is gettext-translated — under a non-C locale a
    # regular file never matches the canonical text and the adoption
    # silently disarms (#1036 e W1; the house scrub idiom). Residual,
    # disclosed: the capture inherits the staging read's import-start
    # trust — values captured at import start, beside the content
    # read; a swap in the cat→capture window pairs legit content with
    # foreign owner/mode, bounded by the ino re-read (capture↔re-read)
    # and by the manifest being a data file in a dir the agent can
    # already replace outright (the documented S6 stat-to-read
    # residual, once per import; anything but a regular — including
    # regular empty — file at the name publishes the kit-default
    # mktemp mode).
    dm_ref_type=
    dm_ref_own=
    dm_ref_mode=
    if [ -n "$dm_found" ]; then
        _dm_cap=$(LC_ALL=C stat -c '%F|%d:%i|%u:%g|%a' "$dm_found" 2>/dev/null) || _dm_cap=
        dm_ref_type=${_dm_cap%%|*}
        _dm_rest=${_dm_cap#*|}
        _dm_ref_ino=${_dm_rest%%|*}
        _dm_rest=${_dm_rest#*|}
        dm_ref_own=${_dm_rest%%|*}
        dm_ref_mode=${_dm_rest##*|}
        # "regular empty file" is GNU %F's shape for a zero-byte file —
        # the resume contract publishes empty manifests (#1036 e W3).
        case "$dm_ref_type" in
            "regular file" | "regular empty file") ;;
            *)
                dm_ref_type=
                dm_ref_own=
                dm_ref_mode=
                ;;
        esac
        if [ -n "$dm_ref_own" ]; then
            _dm_now=$(LC_ALL=C stat -c '%d:%i|%F' "$dm_found" 2>/dev/null) || _dm_now=
            { [ "${_dm_now%%|*}" = "$_dm_ref_ino" ] &&
                [ "${_dm_now##*|}" = "regular file" ]; } || {
                dm_ref_type=
                dm_ref_own=
                dm_ref_mode=
            }
        fi
    fi

    # The residual manifest (#568 b Y1): a root-owned working copy of
    # the staged manifest — the loop's drops edit IT, never a path in
    # the dump dir. The dump dir is agent-owned 750/no-sticky (the
    # operand gate's own words below), and root must never open a path
    # inside it for reading OR writing — the sanctioned exceptions are
    # the gated staging read below (regular-file gate + bounded
    # cat, S6: never through a name that can be a link) and the
    # republish twin's root-only staging dir under the dump dir's
    # parent (a 700 mktemp -d dir the agent cannot reach — #1036 a V1)
    # (0.0.44a V3 / 0.0.45c S6 in this file): the wave-a drop shape
    # (grep from + redirect into the
    # dump dir) re-opened both symlink holes those invariants ban.
    # Publication goes through cat-into-staging-twin + mv only — the
    # staging twin lives in the root-only stage dir under the dump
    # dir's parent (same filesystem as dm_dir, so the mv is a pure
    # rename — unless the dump-dir operand crosses a filesystem
    # boundary itself (a mountpoint or a symlinked operand — dm_dir is
    # used as-is, no canonicalization), where the copy-over window
    # returns: #1036 b M5, #1036 c T3):
    # rename replaces a planted link, never follows it — V3 layer 2,
    # the export side's _dma_pub discipline; a $TMPDIR stage could
    # cross a filesystem boundary, where mv degenerates to copy-over
    # onto the live name, #1035 W1.
    dm_resid=$(mktemp) || {
        rm -f "$dm_manifest" "$dm_finderr" 2>/dev/null || true
        echo "ddev-migrate: cannot create a residual manifest temp (disk full?)"
        return 1
    }
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$dm_resid"
    cat "$dm_manifest" >"$dm_resid" 2>/dev/null || {
        rm -f "$dm_manifest" "$dm_finderr" "$dm_resid" 2>/dev/null || true
        echo "ddev-migrate: cannot seed the residual manifest (disk full?)"
        return 1
    }
    # _dmi_drop_publish <project> (#568 b Y1/X2/X3): drop <project>'s
    # OK line from the residual and republish the residual into the
    # dump dir — every operand below is a root-owned temp except the
    # final mv's destination. grep rc 1 (empty selection) is the
    # LEGITIMATE full drop — the last OK line — and publishes the
    # empty manifest: an empty manifest is the correct resume state
    # (the next run imports nothing); the wave-a shape lost exactly
    # that line (#568 b X2). Only rc >= 2 (a real read error) warns
    # and keeps. Every failure arm warns and keeps the line — a failed
    # update costs a re-import on the next run (warned at each arm),
    # never a wrong skip (#568 b X3: the publish mv warns too).
    # Best-effort on purpose: never fails the loop, the import itself
    # already succeeded.
    _dmi_drop_publish() {
        _ddp_n=$1
        # display form scrubbed (#642 a S1) — manifest-derived name
        _ddp_show=$(_ddev_migrate_show "$_ddp_n")
        _ddp_g=$(mktemp 2>/dev/null) || {
            echo "    warn: cannot stage the manifest drop for $_ddp_show —""\
 a re-run will re-import it" >&2
            return 0
        }
        command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$_ddp_g"
        _ddp_rc=0
        grep -v -F "OK|$_ddp_n|" "$dm_resid" >"$_ddp_g" 2>/dev/null || _ddp_rc=$?
        if [ "$_ddp_rc" -ge 2 ]; then
            rm -f "$_ddp_g" 2>/dev/null || true
            echo "    warn: could not drop $_ddp_show from the dump manifest —""\
 a re-run will re-import it" >&2
            return 0
        fi
        mv -f "$_ddp_g" "$dm_resid" 2>/dev/null || {
            rm -f "$_ddp_g" 2>/dev/null || true
            echo "    warn: could not update the residual manifest for $_ddp_show —""\
 a re-run will re-import it" >&2
            return 0
        }
        # Stage in a ROOT-ONLY directory (mktemp -d 700) under the dump
        # dir's PARENT — the backup root for the default flow (root-owned
        # 755: the agent traverses, never writes; a custom dump-dir
        # operand keeps its own parent's exposure — root chose that
        # operand). Staging INSIDE the agent-owned dump dir handed the
        # agent a create→open race (#1036 a V1): rename the fresh twin
        # aside, plant a symlink at the now-known name, and root streams
        # the residual through it — the redirect and the --reference
        # legs follow the link (probed). The parent-rooted stage is
        # agent-untouchable, and dm_dir lives inside the same tree, so
        # the flip stays a same-filesystem rename(2) (the #985/#1013
        # staged-flip shape — a $TMPDIR stage could cross a filesystem
        # boundary, where mv replaces the destination with a fresh
        # streamed copy: probed on GNU coreutils 9.4, a kill mid-copy
        # left the live manifest a truncated partial, the pre-copy
        # content gone). Named-cause guards per the #364 class — each
        # cause names its staging location.
        _ddp_stage=$(mktemp -d "$(dirname "${dm_dir:?}")/.root-stage-import.XXXXXX" 2>/dev/null) || {
            echo "    warn: cannot create a root-only staging dir for $_ddp_show""\
 (backup root unwritable?) — a re-run will re-import it" >&2
            return 0
        }
        command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$_ddp_stage"
        _ddp_p=$(mktemp "${_ddp_stage}/manifest.conf.opk-new.XXXXXX" 2>/dev/null) || {
            rm -rf "$_ddp_stage" 2>/dev/null || true
            echo "    warn: cannot stage the manifest republish for $_ddp_show""\
 (staging dir unwritable?) — a re-run will re-import it" >&2
            return 0
        }
        command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$_ddp_p"
        cat "$dm_resid" >"$_ddp_p" 2>/dev/null || {
            rm -f "$_ddp_p" 2>/dev/null || true
            rm -rf "$_ddp_stage" 2>/dev/null || true
            echo "    warn: could not copy the residual manifest for $_ddp_show —""\
 a re-run will re-import it" >&2
            return 0
        }
        # Adopt the manifest's owner/mode CAPTURED at the gated
        # staging read (#985 adoption pattern, #1036 c T1): the values
        # come from the verified regular file — the apply targets the
        # twin in the root-only stage and never re-resolves any
        # dump-dir path, so a mid-loop plant at manifest.conf cannot
        # inject a setuid mode (the R2 chain stays closed; a symlinked
        # or special manifest.conf at publish time is simply replaced
        # by the rename — V3 layer 2). No captured values = the
        # kit-default mktemp mode publishes. Best-effort like every
        # arm in this helper: a failed adoption skips the flip (the
        # drop stays unpublished, a re-run re-imports), never flips an
        # un-adopted twin.
        if [ "${dm_ref_type:-}" = "regular file" ] &&
            [ -n "$dm_ref_own" ] && [ -n "$dm_ref_mode" ]; then
            if ! {
                chown -- "$dm_ref_own" "$_ddp_p" 2>/dev/null &&
                    chmod -- "$dm_ref_mode" "$_ddp_p" 2>/dev/null
            }; then
                rm -f "$_ddp_p" 2>/dev/null || true
                rm -rf "$_ddp_stage" 2>/dev/null || true
                echo "    warn: could not adopt the manifest's mode/ownership for $_ddp_show —""\
 a re-run will re-import it" >&2
                return 0
            fi
        fi
        # Directory-destination guard (#568 c U1): mv -f into an
        # existing DIRECTORY moves the temp INTO it (rc 0, silent) —
        # an agent-owned dir swap mid-run must not turn the publish
        # into a silent no-op plus a stray root file in the dump dir.
        if [ -d "${dm_dir:?}/manifest.conf" ]; then
            rm -f "$_ddp_p" 2>/dev/null || true
            rm -rf "$_ddp_stage" 2>/dev/null || true
            echo "    warn: dump manifest path is a directory — could not republish""\
 after dropping $_ddp_show — a re-run will re-import it" >&2
            return 0
        fi
        # Rename-only publish: replaces a planted manifest.conf link
        # itself, never opens its target (V3 layer 2). dm_dir rides :?
        # (L5 belt — this runs as root). The twin is stage-side, so the
        # mv renames across the dump dir boundary (same filesystem —
        # the stage sits under the dump dir's parent; mountpoint or
        # symlinked dump-dir operands are the cross-fs edges,
        # #1036 b M5, #1036 c T3).
        mv -f "$_ddp_p" "${dm_dir:?}/manifest.conf" 2>/dev/null || {
            rm -f "$_ddp_p" 2>/dev/null || true
            rm -rf "$_ddp_stage" 2>/dev/null || true
            echo "    warn: could not republish the dump manifest after""\
 dropping $_ddp_show — a re-run will re-import it" >&2
            return 0
        }
        rm -rf "$_ddp_stage" 2>/dev/null || true
        return 0
    }

    dm_conf="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    # Conf values via the doctor's sed idiom, one key at a time (#844
    # a M2): the former whole-conf source made these reads tolerate
    # quoted and commented values that the sibling key-readers render
    # verbatim — two readers of one value disagreeing, the wave's own
    # #790 a A1 / #823 D2 class. The idiom is the house conf-reader
    # invariant: the corpus gate (test-conf-reader-strip) enforces the
    # quote-strip on every install.conf extraction tree-wide, so this
    # comment names no member list (#844 c S3/S4). The absent-file
    # guard keeps the old source shape's robustness (#844 b M1): any
    # conf that is not a regular file — missing, directory, fifo,
    # dangling link (#844 c M4) — falls back to the defaults under a
    # set -eu -o pipefail caller instead of dying on the sed pipeline's
    # rc 2. The idiom's own quote/comment tolerance is #825 W1's filed
    # class. The conf path honors the kit's OPK_INSTALL_CONF override.
    _dm_conf_val() {
        [ -f "$dm_conf" ] || return 0
        sed -n "s/^$1=//p" "$dm_conf" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"
    }
    dm_oc=$(_dm_conf_val OPENCODE_USER)
    [ -n "$dm_oc" ] || dm_oc="opencode"
    # Shape-gate mirroring the export arm's and the ddev-as-opencode
    # sibling (#670 a M2, #844 c S1): an option-shaped value flips `id`
    # into flag mode (the caller's uid, exit 0) and the id-gate below
    # would pass the junk. Scrubbed warn + canonical fallback, printf
    # not echo (#844 c S7).
    case "$dm_oc" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _dmo_bad="$(printf '%s' "$dm_oc" | tr -c 'A-Za-z0-9_.-' '?')"
            printf '%s\n' "WARN: invalid OPENCODE_USER value in install.conf ('$_dmo_bad')\
 — falling back to 'opencode'" >&2
            dm_oc=opencode
            ;;
    esac
    dm_be=$(_dm_conf_val CONTAINER_BACKEND)
    dm_dh=$(_dm_conf_val OPENCODE_DOCKER_HOST)
    dm_ps=$(_dm_conf_val OPENCODE_PODMAN_SOCKET)
    id "$dm_oc" >/dev/null 2>&1 || {
        rm -f "$dm_manifest" "$dm_finderr" "$dm_resid" 2>/dev/null || true
        printf '%s\n' "ddev-migrate: user '$dm_oc' does not exist"
        return 1
    }
    dm_bin=$(_ddev_migrate_bin "$dm_oc") || {
        rm -f "$dm_manifest" "$dm_finderr" "$dm_resid" 2>/dev/null || true
        echo "ddev-migrate: ddev is not installed"
        return 1
    }

    # The conditional backend assignment rides ${dm_extra:+"$dm_extra"}
    # (empty when the backend needs none) — passed to the import hops as
    # ONE additional env argument (0.0.43a F6). HOME and XDG_RUNTIME_DIR
    # resolution moved to _ddev_migrate_run_as (#824 D6): the getent
    # home (0.0.43a F12) and the guarded /run/user check live there,
    # shared with the export loop.
    dm_extra=""
    case "$dm_be" in
        docker-rootless) [ -n "$dm_dh" ] && dm_extra="DOCKER_HOST=$dm_dh" ;;
        podman-rootless) [ -n "$dm_ps" ] && dm_extra="DOCKER_HOST=$dm_ps" ;;
    esac

    dm_ok=0
    dm_failed=""
    while IFS='|' read -r dm_st dm_n dm_ar dm_f; do
        [ "$dm_st" = "OK" ] && [ -n "$dm_n" ] && [ -n "$dm_ar" ] && [ -n "$dm_f" ] || continue
        # Display forms are scrubbed (#642 a S1) — the raw fields stay
        # the data currency (manifest drops, argv, operand paths).
        dm_show=$(_ddev_migrate_show "$dm_n")
        dm_ashow=$(_ddev_migrate_show "$dm_ar")
        dm_fshow=$(_ddev_migrate_show "$dm_f")
        # Project-name gate (#635, the import twin of the export loop's
        # name gate above): $dm_n is manifest-derived (agent-ownable
        # after finalize) and reaches ddev argv by bare name — start and
        # import-db below, no `--` separator — so a dash-shaped entry is
        # parsed as a ddev OPTION, not a project: `--all` hits start's
        # real all-projects flag as the opencode user. The operand gate
        # below validates $dm_f only; this arm closes the name side (the
        # `--`-separator decision lives at the export gate). Refusal
        # counts the project failed; the operator repairs the manifest
        # and re-runs.
        case "$dm_n" in
            -*)
                echo "  $dm_show: REFUSED — option-shaped project name — tampering? Repair the manifest and re-run"
                dm_failed="$dm_failed $dm_n"
                continue
                ;;
        esac
        # Operand gate (#264's import twin): the finalized dump dir is
        # agent-owned (750 since finalize, no sticky) — a dump swapped
        # for a symlink in the export->import gap must never be imported
        # THROUGH: [ -f ] follows links, and import-db would read an
        # agent-chosen OUT-OF-DIR file into a project database. The
        # operand NAME is gated too (#568 a D5): the manifest is
        # agent-ownable content, and an $dm_f carrying a slash
        # redirects --file="$dm_dir/$dm_f" out of the dump dir through
        # a REGULAR file no [ -L ] gate ever sees — the export side
        # writes plain "<project>.sql.gz" manifest names only, so
        # every slash operand is tampering. A bare `..` is refused as
        # the same class at the pattern level (#606 a Q2): it resolves
        # to a directory and would die at the [ -f ] gate anyway —
        # shape hardening, not the regular-file redirect the slash
        # forms carry. Honest scope
        # (#420 a A11): both refusals are tamper-refusals, not a
        # content-integrity boundary — the agent owns the dir outright
        # and can rewrite any REGULAR in-dir dump's content directly;
        # the gates remove the out-of-dir redirection, nothing more.
        # Refuse loudly and count the project failed; the operator
        # removes the link (or repairs the manifest) and re-imports.
        case "$dm_f" in
            */* | ..)
                echo "  $dm_show: REFUSED — dump operand escapes the dump dir ($dm_fshow) — tampering? Repair the manifest and re-run"
                dm_failed="$dm_failed $dm_n"
                continue
                ;;
        esac
        if [ -L "$dm_dir/$dm_f" ]; then
            echo "  $dm_show: REFUSED — dump operand is a symlink ($dm_dirshow/$dm_fshow) — tampering? Remove it and re-run"
            dm_failed="$dm_failed $dm_n"
            continue
        fi
        [ -f "$dm_dir/$dm_f" ] ||
            {
                echo "  $dm_show: dump missing ($dm_dirshow/$dm_fshow)"
                dm_failed="$dm_failed $dm_n"
                continue
            }
        echo "  importing $dm_show ($dm_ashow) ..."
        # </dev/null: this loop's stdin IS the staged manifest copy
        # ($dm_manifest, the root temp — S6) — ddev reads stdin and
        # would consume it mid-iteration (same class as the
        # export-loop finding).
        # Both hops through the guarded runner (#824 D6): the inline env
        # prefix set XDG_RUNTIME_DIR unconditionally, while the export
        # side's _ddev_migrate_run_as sets it only when /run/user/<uid>
        # exists (fresh boot, no lingering session) — import and export
        # then resolved the rootless socket differently and the import
        # failed where the export worked (consequence reasoned from env
        # contracts at review, not live-run). The backend env rides
        # through as one more env assignment (env takes many).
        if _ddev_migrate_run_as "$dm_oc" ${dm_extra:+"$dm_extra"} \
            sh -c 'cd / && exec "$@"' migrate-import "$dm_bin" start "$dm_n" </dev/null >/dev/null 2>&1 &&
            _ddev_migrate_run_as "$dm_oc" ${dm_extra:+"$dm_extra"} \
                sh -c 'cd / && exec "$@"' migrate-import "$dm_bin" import-db "$dm_n" --file="$dm_dir/$dm_f" \
                </dev/null >/dev/null 2>&1; then
            echo "    imported: $dm_fshow"
            # Resume discipline (#568 a D3, reworked #568 b Y1/X2/X3):
            # drop the imported project's line via the root-staged
            # helper above — a re-run after partial failure must retry
            # only the FAILED remainder, never re-import (and reset)
            # an already-imported database.
            _dmi_drop_publish "$dm_n"
            dm_ok=$((dm_ok + 1))
        else
            # Placeholder, never the interpolated names (#568 a D4, the
            # ddev-hosts.sh 0.0.39a S5 house rule): the manifest is
            # agent-ownable content and this line is the suggested next
            # step for a ROOT shell — manifest-derived fields must not
            # land inside a command the operator is invited to paste.
            # The failed project's name is printed by the status lines
            # above; the dump file by the loop's import row.
            echo "    FAILED — import manually: ddev start <project> && ddev import-db <project>""\
 --file=<dump-dir>/<file>"
            echo "    (project and dump names of this run are printed above)"
            dm_failed="$dm_failed $dm_n"
        fi
    done <"$dm_manifest"
    rm -f "$dm_manifest" "$dm_finderr" "$dm_resid" 2>/dev/null || true

    echo ""
    printf '%s\n' "  imported $dm_ok database(s) from $dm_dirshow"
    [ -n "$dm_failed" ] && printf '%s\n' "  failed:$(_ddev_migrate_show "$dm_failed")\
 — dumps stay in $dm_dirshow (retry anytime;""\
 already-imported projects are skipped)"
    echo "  old containers/volumes remain in the dev daemon; remove them with:"
    # Placeholder, never the interpolated $dm_bin (#568 b Y3, the
    # #568 a D4 rule two hints up): _ddev_migrate_bin's candidate list
    # includes the OPENCODE user's private install paths — ddev absent
    # from root's PATH lets the agent plant the binary there, and the
    # interpolated hint would invite the operator to paste it (executed
    # as the dev user, the ddev-hosts.sh 0.0.39a S5 class).
    echo "    sudo -u <dev-user> <ddev-bin> delete --omit-snapshot <project>"
    [ -z "$dm_failed" ]
}

# --- usage (printed by bin/ddev-migrate, the CLI dispatcher) ---------------------

_ddev_migrate_usage() {
    echo "Usage: ddev-migrate <command> [args]"
    echo "  export <dev-user> <project-root> [root ...]   export ddev databases as <dev-user> (root)"
    echo "  import [dump-dir]                              import dumps as the opencode user (root)"
    echo "  list                                           show dump directories + contents"
    echo "  registry <dev-user> [root ...]                 print the dev user's ddev registry; with"
    echo "                                                 roots: which projects an export would"
    echo "                                                 take and which fall outside (read-only)"
}
