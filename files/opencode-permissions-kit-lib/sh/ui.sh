# shellcheck shell=sh
# opencode permissions kit — shared UI helpers (ui.sh)
#
# One visual language for every kit script (install/update/config/status).
# POSIX sh, zero dependencies. Style decisions are recorded in
# internal/records/_archive/design/ux-improvement.md: labeled log lines (info/success/warn/error),
# slim banner, Unicode symbols with ASCII fallback.
#
# Rules:
#   - Colors are resolved to REAL bytes once at load time (printf only
#     interprets \033 in the format string, never in %s arguments).
#   - Colors off when NO_COLOR is set (https://no-color.org) or stdout is
#     not a tty — piping output into logs stays clean.
#   - UI_ASCII=1 forces plain ASCII fallbacks for broken locales.
#   - ui_ask/ui_menu print their prompt to stderr and the answer to stdout,
#     so $(...) capture stays clean; they read from /dev/tty when possible
#     (stdin may be the curl|bash script stream).
#   - Severity rows count themselves (UI_ROWS_OK/WARN/BAD, issue #158): a
#     summary can tally findings by CALL SITE, not by color bytes — colors
#     are empty under NO_COLOR/piping and could not be counted.
#   - UI_SILENT=1 mutes every non-interactive print helper while the
#     counters keep running — the base for one-line report modes
#     (status.sh --short). The question helpers (ui_ask/ui_confirm/
#     ui_menu) are deliberately NOT muted: a muted report mode must not
#     fall through to an invisible prompt.
#
# Sourced (never executed):
#   . /usr/local/lib/opencode-permissions-kit/sh/ui.sh

# --- colors ---------------------------------------------------------------------
if [ -n "${NO_COLOR:-}" ] || [ ! -t 1 ]; then
    UI_GREEN=''
    UI_RED=''
    UI_YELLOW=''
    UI_CYAN=''
    UI_BLUE=''
    UI_DIM=''
    UI_BOLD=''
    UI_NC=''
else
    UI_GREEN=$(printf '\033[0;32m')
    UI_RED=$(printf '\033[0;31m')
    UI_YELLOW=$(printf '\033[0;33m')
    UI_CYAN=$(printf '\033[0;36m')
    UI_BLUE=$(printf '\033[0;34m')
    UI_DIM=$(printf '\033[2m')
    UI_BOLD=$(printf '\033[1m')
    UI_NC=$(printf '\033[0m')
fi

if [ -n "${UI_ASCII:-}" ]; then
    UI_SYM_OK='ok'
    UI_SYM_BAD='x'
    UI_SYM_WARN='!'
    UI_SYM_INFO='-'
    UI_SYM_ADD='+'
    UI_SYM_ARROW='->'
    UI_SYM_RULE='-'
else
    UI_SYM_OK='✔'
    UI_SYM_BAD='✖'
    UI_SYM_WARN='⚠'
    UI_SYM_INFO='ℹ'
    UI_SYM_ADD='+'
    UI_SYM_ARROW='→'
    UI_SYM_RULE='─'
fi

# --- severity tallies (issue #158) ---------------------------------------------
# Bumped by the semantic helpers (ui_kv_ok/ui_kv_warn/ui_kv_bad,
# ui_have/ui_atten/ui_miss, ui_warn/ui_error) in the sourcing shell.
# Rows printed inside pipelines run in subshells and do NOT count —
# callers that need the tally keep their ui_* calls in the main shell
# (status.sh feeds such loops from temp files for this reason). Inert
# for scripts that never read the counters.
UI_ROWS_OK=0
UI_ROWS_WARN=0
UI_ROWS_BAD=0

# --- process log lines ------------------------------------------------------------
# info     Checking Node.js...
# success  Node.js v24 found

_ui_label() {
    # _ui_label <color> <label> <message...>
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '  %s%s%s  %s\n' "$1" "$2" "${UI_NC}" "$3"
}

# Counting: warn/error are severity rows (issue #158); info/success are
# progress lines, not findings — they stay uncounted.
ui_info() { _ui_label "$UI_BLUE" 'info   ' "$1"; }
ui_success() { _ui_label "$UI_GREEN" 'success' "$1"; }
ui_warn() {
    UI_ROWS_WARN=$((UI_ROWS_WARN + 1))
    _ui_label "$UI_YELLOW" 'warn   ' "$1"
}
ui_error() {
    UI_ROWS_BAD=$((UI_ROWS_BAD + 1))
    _ui_label "$UI_RED" 'error  ' "$1"
}

# Indented, dimmed detail line (belongs to the previous ui_* line).
ui_detail() {
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '     %s%s%s\n' "$UI_DIM" "$1" "$UI_NC"
}

# --- sections & banner --------------------------------------------------------------

ui_section() {
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    # Section rule:  ── Pre-flight ─────────────────
    _t="$1"
    printf '\n  %s%s── %s ──' "$UI_BOLD" "$UI_CYAN" "$_t"
    _i=$((40 - ${#_t}))
    while [ "$_i" -gt 0 ]; do
        printf '%s' "$UI_SYM_RULE"
        _i=$((_i - 1))
    done
    printf '%s\n\n' "$UI_NC"
}

ui_banner() {
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    # Slim banner.
    printf '\n  %s%s opencode permissions kit%s  %sv%s\n\n' \
        "$UI_BOLD" "$UI_CYAN" "$UI_NC" "$UI_DIM" "${1:-0.0.0}"
    printf '  %s%s%s\n\n' "$UI_DIM" "${2:-UID-separated agent hardening}" "$UI_NC"
}

# --- inventory / checklist -----------------------------------------------------------

_ui_item() {
    # _ui_item <color> <symbol> <label> <note>  (note optional)
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '  %s%s%s  %-30s %s\n' "$1" "$2" "$UI_NC" "$3" "${4:-}"
}

# Counting: the checklist verdicts are severity rows (issue #158);
# ui_add is a plan line, not a finding — uncounted.
ui_have() {
    UI_ROWS_OK=$((UI_ROWS_OK + 1))
    _ui_item "$UI_GREEN" "$UI_SYM_OK" "$1" "$2"
}                                                         # present/ready
ui_add() { _ui_item "$UI_CYAN" "$UI_SYM_ADD" "$1" "$2"; } # will be added
ui_atten() {
    UI_ROWS_WARN=$((UI_ROWS_WARN + 1))
    _ui_item "$UI_YELLOW" "$UI_SYM_WARN" "$1" "$2"
} # needs attention
ui_miss() {
    UI_ROWS_BAD=$((UI_ROWS_BAD + 1))
    _ui_item "$UI_RED" "$UI_SYM_BAD" "$1" "$2"
} # missing/blocked

# --- aligned key/value panels (status, summaries) --------------------------------------

ui_kv() {
    # ui_kv <key> <value> [color-for-value]
    # Informational row — never counted (not a finding). Colored verdicts
    # use the semantic helpers below so the summary can tally them.
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '  %-14s %s%s%s\n' "$1" "${3:-$UI_NC}" "$2" "$UI_NC"
}

ui_kv_warn() {
    # Like ui_kv, but with a warn symbol — value column aligns with ui_kv
    # (2 + 1 sym + 2 + 11 label + 1 space = same offset as 2 + 14 + 1).
    # Count BEFORE the silent guard: a muted row is still a finding.
    UI_ROWS_WARN=$((UI_ROWS_WARN + 1))
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '  %s%s%s  %-11s %s%s%s\n' \
        "$UI_YELLOW" "$UI_SYM_WARN" "$UI_NC" "$1" "$UI_YELLOW" "$2" "$UI_NC"
}

# Semantic severity rows (issue #158): severity by NAME, so a summary can
# count findings without reading color bytes (empty under NO_COLOR/pipes).
# ui_kv_ok/ui_kv_bad render exactly like ui_kv with the color argument;
# for the yellow class use ui_kv_warn (carries the warn symbol).
ui_kv_ok() {
    UI_ROWS_OK=$((UI_ROWS_OK + 1))
    ui_kv "$1" "$2" "$UI_GREEN"
}

ui_kv_bad() {
    UI_ROWS_BAD=$((UI_ROWS_BAD + 1))
    ui_kv "$1" "$2" "$UI_RED"
}

# --- plan list (numbered) ----------------------------------------------------------------

ui_plan() {
    # ui_plan <n> <text> [note]
    if [ "${UI_SILENT:-0}" = 1 ]; then return 0; fi
    printf '    %s%d%s  %-42s %s\n' "$UI_DIM" "$1" "$UI_NC" "$2" "${3:-}"
}

# --- questions ------------------------------------------------------------------------------

# Read one answer line into the variable named by $1. The controlling tty
# is preferred (prompts survive `curl | bash` installs with redirected
# stdin); the stdin fallback stays for pipe-fed runs on callers that do
# NOT set the guard (update.sh's checkout leg keeps answering piped
# bytes). Callers whose stdin IS the script stream — or whose every
# headless run must refuse rather than default-resolve, install.sh
# since #818 b U2 on both legs — set UI_NO_STDIN_FALLBACK=1 and get a
# hard error instead (review 0.0.39b C6).
_ui_read() {
    # No IFS= on purpose (#189 a W2): read's field splitting trims
    # leading/trailing whitespace, so a padded answer (" y", "no ")
    # counts as an explicit answer — the trim uninstall.sh's prompt_yn
    # always had; IFS= here would silently re-open that divergence.
    # The read's OUTCOME lands in _ui_read_ok (1 = a read succeeded,
    # 0 = every read failed) — ui_confirm consults it to harden EOF;
    # ui_ask/ui_menu ignore it (their EOF->default resolution is the
    # documented per-surface behavior, agent/conventions.md).
    # stderr-first redirect order (#1009): the /dev/tty read fails on a
    # headless run — redirections apply left-to-right, so the trailing
    # 2>/dev/null spelling would leak the shell's own open error line.
    if read -r "$1" 2>/dev/null </dev/tty; then
        _ui_read_ok=1
        return 0
    fi
    if [ "${UI_NO_STDIN_FALLBACK:-}" = "1" ]; then
        # "from a checkout" dropped (#818 c U1/S2): the guard is
        # unconditional on install.sh since #818 b U2 — a headless
        # checkout re-run refuses identically; only --yes or a real
        # terminal answers.
        printf '  error     no terminal available for this prompt — rerun with --yes or from an interactive shell\n' >&2
        exit 1
    fi
    if read -r "$1"; then
        _ui_read_ok=1
        return 0
    fi
    _ui_read_ok=0
    :
}

ui_ask() {
    # ui_ask "Question?" "default"  -> prints the answer on stdout.
    # Prompt on stderr (clean $(...) capture). Reads /dev/tty when possible;
    # EOF/empty -> default.
    _q="$1"
    _d="${2:-}"
    if [ -n "$_d" ]; then
        printf '  %s [%s] > ' "$_q" "$_d" >&2
    else
        printf '  %s > ' "$_q" >&2
    fi
    _ui_read _ans
    # CRs stripped (#818 e U3; wording exact since #818 f S1): a piped
    # CRLF answer delivered a carriage return into the captured value
    # (config.sh paths, install directories). Free-text CONTENT stays
    # raw; the strip removes every CR and only the CR — not a
    # control-byte filter.
    _ans="$(printf '%s' "$_ans" | tr -d '\r')"
    [ -z "$_ans" ] && _ans="$_d"
    printf '%s\n' "$_ans"
}

ui_confirm() {
    # ui_confirm "Question?" <default y|n>  -> exit status 0 = yes, 1 = no.
    # Convention (agent/conventions.md): prompt shows [Y/n] / [y/N]
    # with the DEFAULT as the capital letter; Enter accepts the default;
    # y/yes/n/no accepted (case-insensitive); unknown input -> default
    # (0.0.44a V17: unknown input used to return "no" even when the
    # default was y — a trailing space after "y" declined what the
    # prompt's own default promised); EOF -> decline (#924 U3, aligned
    # with the prompt_yn twin's #822 U8 semantics: an answer that never
    # arrived is not consent, so a FAILED read resolves to the decline
    # regardless of the default — where the old EOF->default resolution
    # consented under a y default).
    # (#189 a W2: edge whitespace is trimmed in _ui_read — a padded
    # answer is explicit input, not unknown input.)
    _q="$1"
    _d="${2:-n}"
    [ "$_d" = "y" ] && _hint="[Y/n]" || _hint="[y/N]"
    printf '  %s %s ' "$_q" "$_hint" >&2
    _ui_read _ans
    if [ "${_ui_read_ok:-1}" = 0 ]; then
        # EOF (Ctrl-D, closed input end) is never consent (#924 U3 —
        # the prompt_yn #822 U8 rule). Enter (an empty line that read
        # SUCCEEDS on) still takes the default; unknown input still
        # falls back to it (V17).
        echo "  (EOF — declining)" >&2
        return 1
    fi
    # \r stripped kit-wide since #818 d T3/U3: read's IFS trim covers
    # space/tab but not carriage returns — a CRLF piped answer was
    # unknown input and resolved to the default (an explicit decline
    # consenting on every y-default consumer; agent/conventions.md
    # "Interactive prompts" trimming promise). update.sh's confirm() carries the same strip;
    # ui_menu's key match below the same; prompt_yn (uninstall's
    # standalone twin) since #818 e U1 — its y-default sites (the
    # pointer revert, the audit-log deletion) made the residual a
    # consent surface, so it closed instead of being recorded.
    # ui_ask returns free text with CRs stripped (#818 e U3, wording
    # exact since #818 f S1): values must not carry carriage returns;
    # the CONTENT stays raw — the strip is CR-only, not a
    # control-byte filter.
    _ans="$(printf '%s' "$_ans" | tr '[:upper:]' '[:lower:]' | tr -d '\r')"
    case "$_ans" in
        y | yes) return 0 ;;
        n | no) return 1 ;;
        *) [ "$_d" = "y" ] && return 0 || return 1 ;;
    esac
}

ui_menu() {
    # ui_menu "Question?" <default-key> <"key|description"...> -> prints the chosen KEY.
    # Menu on stderr (clean $(...) capture). Reads /dev/tty when possible;
    # EOF/empty/unknown -> default key.
    _q="$1"
    _d="$2"
    shift 2
    printf '  %s\n' "$_q" >&2
    for _opt in "$@"; do
        _k=${_opt%%|*}
        _desc=${_opt#*|}
        if [ "$_k" = "$_d" ]; then
            printf '    %s[%s]%s  %s\n' "$UI_CYAN" "$_k" "$UI_NC" "$_desc" >&2
        else
            printf '     %s  %s\n' "$_k" "$_desc" >&2
        fi
    done
    printf '  > ' >&2
    _ui_read _ans
    # Keys match case-insensitively (a lowercase "x" must still hit "X|Abort",
    # never fall through to the default — which could be "Confirm"). The
    # canonical key as defined by the caller is printed, not the raw input.
    # \r stripped since #818 d T3/U3: a CRLF key `c\r` would miss every
    # key and fall through to the default (which can be "Confirm").
    _ans="$(printf '%s' "$_ans" | tr '[:upper:]' '[:lower:]' | tr -d '\r')"
    _found=''
    for _opt in "$@"; do
        _k=$(printf '%s' "${_opt%%|*}" | tr '[:upper:]' '[:lower:]')
        if [ "$_ans" = "$_k" ]; then
            _found=1
            _ans="${_opt%%|*}"
        fi
    done
    [ -z "$_found" ] && _ans="$_d"
    printf '%s\n' "$_ans"
}
