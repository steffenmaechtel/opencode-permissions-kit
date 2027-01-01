#!/bin/sh
# Unit tests for sh/uninstall-core.sh (issue #346, wave 4): the uninstall
# run's section functions, sourced from the lib the way uninstall.sh
# sources it — the log.sh pin pattern (source the lib, call the function,
# stub the environment). This suite is the #396 payoff of wave 4: the
# block-extraction pins test-uninstall.sh used to carry (project loop,
# rc-observing runner, OPENCODE_USER gate, config-dirs section, prompt_yn,
# group/user/audit-log blocks) became sourcing pins here. Two extraction
# pins remain, deliberately (review-concept.md, "Review focus: shipped
# code first, pins at a floor" — the pins work; converting them is
# recorded as pin polish, not owed here): the W2 agents-backup gate (its
# success fixture needs a readable dir at the literal /home/<agent> path —
# the sed scratch rewrite is the only hermetic shape for THAT leg) and the
# F27 bridge consent arm (kept standalone-eval'd with stubs; a grep-shadow
# sourcing drive is feasible but is the same polish class). The root-run rm
# orchestration is e2e territory (category 3, no coverage promise).
# Covers:
#   - sourcing purity: definitions only, zero top-level side effects
#   - all section/helper functions defined by sourcing (count derives
#     from the _defs list — never hardcoded)
#   - the pairing guard (#413, #452): real lib passes, truncated lib dies
#     loud, and both completeness riders (every core call the entry
#     makes AND every function the lib defines — comment-stripped,
#     boundary-anchored)
#   - the entry resolves the lib checkout-first with the deployed $LIBDIR
#     fallback (the update.sh resolver shape — uninstall.sh runs from the
#     deployed tree via `opk uninstall`, unlike install.sh) and calls the
#     sections in the former top-level order
#   - un_opencode_user_gate: valid/canonical pass, corrupted values fall
#     back loudly (sanitized WARN), pathological spellings refused
#   - un_projects_revert driven REAL through a fixture projects.conf (the
#     screening cluster incl. writer parity, symlink/dot/slash forms,
#     per-root honesty arms, dry-run, agent-home refusal)
#   - un_config_dirs_remove / un_sudoers_remove / un_group_membership_remove
#     / un_user_remove / un_audit_log_remove arms with stubbed sudo
#   - prompt_yn answer semantics + shape under a real pty
# Run: sh tests/unit/test-uninstall-core.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/uninstall-core.sh"
UNINSTALL="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/uninstall.sh"

# Shared harness (issue #394): pass/fail, colors, counters + the work
# registry (issue #395) — no trap of our own, the harness owns cleanup.
. "$SCRIPT_DIR/lib/harness.sh"

WORK="$(work_new)"

# #479 a F10 unit seam (the OPK_INSTALL_CONF pattern): the reader
# blocklists screen /tmp and /var/tmp like the writer does now; this
# suite's fixture roots live in the sandbox scratch under /tmp — re-open
# the prefixes for the drivers below. Nothing shipped ever sets this.
OPK_READER_TMP_ROOTS=1
export OPK_READER_TMP_ROOTS

# The lib under test, sourced ONCE here the way the entry sources it: every
# sourcing pin below calls the real functions with per-arm stubs. Purity is
# pinned first — sourcing must not run anything.
# shellcheck disable=SC1090
. "$LIB"

# --- 0. purity + definitions + resolver ----------------------------------------

_purity_out=$(sh -c '. "$1"' _ "$LIB" 2>&1) || _purity_rc=$?
if [ "${_purity_rc:-0}" = 0 ] && [ -z "$_purity_out" ]; then
    pass "sourcing uninstall-core.sh runs nothing, prints nothing"
else
    fail "sourcing uninstall-core.sh must be side-effect free (rc=${_purity_rc:-0} out=$_purity_out)"
fi

_defs="prompt_yn run_q un_rc_q un_opencode_user_gate un_developer_user_gate un_context_load
un_sudoers_remove un_wrapper_remove un_cli_remove un_xdg_open_remove
un_tui_plugins_remove un_wsl_bridge_remove un_git_heal_remove
_un_gh_cfgread _un_gh_cfgunset _un_sd_as un_safe_directory_remove
_un_getent_ok un_git_protection_remove un_library_remove
un_umask_remove
un_group_membership_remove un_projects_revert un_config_dirs_remove
un_audit_log_remove un_user_remove _un_revert_chown _un_show un_link_owned"
_missing=""
for _fn in $_defs; do
    sh -c '. "$1" && command -v "$2" >/dev/null' _ "$LIB" "$_fn" 2>/dev/null ||
        _missing="$_missing $_fn"
done
# Count derived from the list, never hardcoded (#595): the next list
# edit cannot desync the message.
_ndefs="$(printf '%s\n' $_defs | wc -w | tr -d ' ')"
if [ -z "$_missing" ]; then
    pass "all $_ndefs helper/section functions defined by sourcing"
else
    fail "functions missing after sourcing:$_missing"
fi

# The entry's resolver: checkout-first (the $0-derived caller dir —
# anchored for stdin runs, update.sh parity) WITH the deployed $LIBDIR
# fallback — the update.sh UPDATE_CORE shape, deliberately NOT
# install.sh's kit_source-without-fallback (uninstall.sh runs from the
# deployed tree via `opk uninstall`; install.sh never does). Loud abort
# when both candidates miss. Comment-strip on every positive conjunct
# (conventions.md "Source-counting pins", the #451 a Q3 shape): a
# commented-out resolver block must not satisfy the pin. The negative
# kit_source leg stays stripped deliberately (#455 a Q3): conventions
# keep absence legs un-ridden, but the entry carries a prose kit_source
# mention ("Unlike install.sh's kit_source ..." at its resolver
# comment) that an unstripped absence leg would false-fail on.
if live_src "$UNINSTALL" |
    grep -qF 'UNINSTALL_CORE="$UN_CALL_DIR/../sh/uninstall-core.sh"' &&
    live_src "$UNINSTALL" |
    grep -qF 'UNINSTALL_CORE="/usr/local/lib/opencode-permissions-kit/sh/uninstall-core.sh"' &&
    live_src "$UNINSTALL" | grep -qF 'error: uninstall-core.sh not found' &&
    ! live_src "$UNINSTALL" | grep -q 'kit_source'; then
    pass "entry resolver: checkout-first (anchored caller dir, update.sh parity) + \$LIBDIR fallback, loud abort"
else
    fail "entry resolver shape (checkout-first + LIBDIR fallback)"
fi
# Order pinned (#998): checkout-first is a textual order — the checkout
# assignment must precede the LIBDIR fallback (swapped, the resolver
# would prefer the deployed lib while both literals above stay green).
# Missing anchor fails loud.
_un_ck_ln=$(live_src "$UNINSTALL" |
    grep -nF 'UNINSTALL_CORE="$UN_CALL_DIR/../sh/uninstall-core.sh"' |
    head -1 | cut -d: -f1) || true
_un_fb_ln=$(live_src "$UNINSTALL" |
    grep -nF 'UNINSTALL_CORE="/usr/local/lib/opencode-permissions-kit/sh/uninstall-core.sh"' |
    head -1 | cut -d: -f1) || true
if [ -n "$_un_ck_ln" ] && [ -n "$_un_fb_ln" ] && [ "$_un_ck_ln" -lt "$_un_fb_ln" ]; then
    pass "uninstall.sh resolver prefers checkout over deployed (order: checkout $_un_ck_ln < fallback $_un_fb_ln)"
else
    fail "uninstall.sh checkout-first order violated""\
 (checkout: ${_un_ck_ln:-missing}, fallback: ${_un_fb_ln:-missing})"
fi
# resolver sits before the first section call (order pin)
_res_ln=$(grep -n 'UNINSTALL_CORE="$UN_CALL_DIR/../sh/uninstall-core.sh"' "$UNINSTALL" | cut -d: -f1)
_ctx_ln=$(grep -n '^un_context_load$' "$UNINSTALL" | cut -d: -f1)
_first_sec_ln=$(grep -n '^un_sudoers_remove$' "$UNINSTALL" | cut -d: -f1)
if [ -n "$_res_ln" ] && [ -n "$_ctx_ln" ] && [ -n "$_first_sec_ln" ] &&
    [ "$_res_ln" -lt "$_ctx_ln" ] && [ "$_ctx_ln" -lt "$_first_sec_ln" ]; then
    pass "resolver precedes context load precedes the first section (order pin)"
else
    fail "entry order (resolver=$_res_ln ctx=$_ctx_ln first=$_first_sec_ln)"
fi
# the entry sequences every section in the former top-level order
# (un_projects_revert is indented inside its conf guard — pinned separately
# by the projects-guard pin right below)
_order="un_context_load un_sudoers_remove un_wrapper_remove un_cli_remove
un_xdg_open_remove un_tui_plugins_remove un_wsl_bridge_remove un_git_heal_remove
un_git_protection_remove
un_library_remove un_umask_remove un_user_remove
un_config_dirs_remove un_audit_log_remove"
_prev=0
_order_ok=1
for _fn in $_order; do
    _ln=$(grep -n "^$_fn$" "$UNINSTALL" | cut -d: -f1)
    if [ -z "$_ln" ] || [ "$_ln" -le "$_prev" ]; then
        _order_ok=0
        break
    fi
    _prev=$_ln
done
if [ "$_order_ok" -eq 1 ]; then
    pass "entry calls all sections in the former top-level order"
else
    fail "entry section order (first offender: $_fn)"
fi
# the projects guard stays in the entry around the call (the lib function
# reads UNINSTALL_PROJECTS_CONF; the entry owns the conf existence check).
# All three legs carry comment-strip riders (#458; the two $UNINSTALL
# legs are the beyond-census sweep finds -- same class, same statement,
# conventions.md "Source-counting pins" covers shipped sources, not
# only $LIB): a commented-out wiring line must not count.
if live_src "$UNINSTALL" |
    grep -qF 'if [ -f "$UNINSTALL_PROJECTS_CONF" ]; then' &&
    live_src "$UNINSTALL" | grep -qF '    un_projects_revert' &&
    live_src "$LIB" |
    grep -qF 'done <"$UNINSTALL_PROJECTS_CONF"'; then
    pass "projects guard in the entry, conf redirect in the lib function"
else
    fail "projects guard wiring (entry if + lib redirect)"
fi
# --- 4. system paths in projects.conf are never ACL-cleaned --------------------
# uninstall.sh hardcodes /etc/opencode-permissions-kit/projects.conf (no
# env override), so this is checked by STATIC extraction: pull the pattern
# lines out of the screening case, splice them into a fresh case, and run
# it against representative paths. The real patterns are tested, without
# executing the script against the host's real projects.conf.
# The form gate (#243 a X2) adds earlier `case "$root"` blocks (absolute
# check, dot/empty segments) whose arms are NOT system-path patterns.
# Extraction is keyed to BLOCK IDENTITY, not line shape (#243 b S1: a
# filter that only drops a leading `/*)` line admits the dot arms
# silently the day their pattern line is reordered to start with `/`):
# only the case block whose body echoes "Skipping system path"
# contributes its `/`-leading pattern lines — the form-gate blocks (and
# any future non-blocklist block) are skipped whole, whatever their
# lines look like. The form gate itself is pinned behaviorally in the
# loop driver below (malformed-roots arm). The extractor is a function
# so the block-identity pin right below drives the SAME code, not a
# drifting copy (#243 c S1).
_un_blocklist_tokens() { # <file> — block-identity blocklist extraction
    awk '
        /case "\$root" in[[:space:]]*$/ { inblk=1; keep=0; buf=""; next }
        inblk && /^[[:space:]]*esac[[:space:]]*$/ {
            if (keep && buf != "") printf "%s", buf
            inblk=0; next
        }
        inblk {
            if ($0 ~ /Skipping system path/) keep=1
            line=$0
            sub(/\\$/, "", line)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            sub(/\)$/, "", line)
            sub(/\|$/, "", line)
            if (line ~ /^\//) buf = buf line "|"
        }
    ' "$1" | sed -e 's/|$//'
}
SCREEN_PATTERNS="$(_un_blocklist_tokens "$LIB")"
if [ -n "$SCREEN_PATTERNS" ]; then
    pass "screening patterns extractable from uninstall-core.sh"
else
    fail "screening patterns extractable from uninstall-core.sh"
fi
# Block-identity pin (#243 c S1): a decoy case block with /-leading
# arms — the #243 b-S1 reorder hazard shape, plus a `/*)` arm and a
# backslash continuation — must contribute nothing; only the block
# whose body echoes "Skipping system path" yields tokens. A reversion
# to a shape-keyed grep pulls the decoy arms in and reds this pin.
_un_s1_fixture="$WORK/un-s1-fixture.sh"
cat >"$_un_s1_fixture" <<'EOF'
case "$root" in
    /*) ;;
    /decoy|/decoy/*|/./|*..*|*/./*)
        echo "  Skipping malformed decoy path: $root"
        ;;
esac
case "$root" in
    /keep|/keep/*|\
    /keep2)
        echo "  Skipping system path: $root"
        ;;
esac
EOF
if [ "$(_un_blocklist_tokens "$_un_s1_fixture")" = "/keep|/keep/*|/keep2" ]; then
    pass "blocklist extraction is block-identity-keyed, decoy arms excluded (#243 c S1)"
else
    fail "blocklist extraction is block-identity-keyed, decoy arms excluded (#243 c S1)"
fi
# Wiring pin (#243 d Q5): the pin above drives the FUNCTION; this one
# guards the WIRED value. SCREEN_PATTERNS as extracted must carry no
# dot-form or double-slash token — the form-gate arms a shape-keyed
# reversion of the wiring assignment would splice in (the function pin
# would stay green: it tests the intact function, not the wiring).
# Legit system-path tokens contain neither shape; a future arm that
# legitimately needs one reds this loudly and gets defanged
# consciously.
case "$SCREEN_PATTERNS" in
    *.* | *//*)
        fail "wired SCREEN_PATTERNS free of dot/double-slash tokens (#243 d Q5)"
        ;;
    *)
        pass "wired SCREEN_PATTERNS free of dot/double-slash tokens (#243 d Q5)"
        ;;
esac

# screen <path>: 0 = screened (skipped by the loop), 1 = allowed.
# eval is required: `|` alternation in case patterns is parsed at parse
# time, NOT re-parsed from a variable expansion — a literal $SCREEN_PATTERNS
# would be one big never-matching pattern. The helper mirrors the
# loop's SCREENING chain in full — dot gate, then strip, then
# blocklist, then the #479 a F10 scratch arms (gated by the same
# OPK_READER_TMP_ROOTS seam the shipped block checks, #243 c X1/d X4,
# dot gate #243 e X3; scope sharpened per review f S3): the loop's
# earlier gates (agent-home refusal, [ ! -d ], absolute-path check)
# precede screening and are NOT mirrored here. Malformed dot/empty-
# segment forms are screened exactly like the loop skips them, THEN the
# one-trailing-slash normalization applies (strip once, `/` stays `/` —
# the blocklist `/` arm), so a static slash-form assertion pins the
# same screening semantics the shipped loop has.
screen() {
    case "$1" in
        *..* | /./ | */./* | ./* | */. | *//*) return 0 ;;
    esac
    _un_scr="${1%/}"
    [ -n "$_un_scr" ] || _un_scr="/"
    if [ "${OPK_READER_TMP_ROOTS:-}" != "1" ]; then
        case "$_un_scr" in
            /tmp | /tmp/* | /var/tmp | /var/tmp/*) return 0 ;;
        esac
    fi
    eval "case \"\$_un_scr\" in
        $SCREEN_PATTERNS) return 0 ;;
        *) return 1 ;;
    esac"
}

# Static rejected reps. Slash-form choice (#243 e S3): the discriminating
# trailing-slash spellings hit BARE blocklist arms without `/*` siblings
# (/home/, /var/) — a `/*`-sibling form like /etc/ matches its sibling
# arm with or without the strip and proves nothing. /var// pins the
# helper's dot gate (#243 e X3): without it the strip turns /var// into
# /var/ and the form reports allowed.
for syspath in / /etc /home/ /var/ /var// /etc/nginx /usr /usr/share /bin /boot /root /root/x /proc /sys /dev /run /run/x /lib64; do
    if screen "$syspath"; then
        pass "screening rejects $syspath"
    else
        fail "screening rejects $syspath"
    fi
done
# Writer-parity arms (#243 b X1): sh/path-sane.sh project_path_sane
# (config.sh's and install.sh's shared gate since issue #216) refuses
# these system paths; the reader blocklist mirrors them now — pinned
# here lexically, behaviorally in the 4c blocklist arm below, and as a
# set-equality tripwire in the parity pin after the reps.
for syspath in /var /home /libexec/x /opt/x /srv/x /media/x /mnt/x /var/log/x /var/lib/x /var/spool/x; do
    if screen "$syspath"; then
        pass "screening rejects $syspath"
    else
        fail "screening rejects $syspath"
    fi
done
# #377 O1 (review #370 a O1): the completed /var families — behaviorally
# here, as a set by the parity tripwire below.
for syspath in /var/backups/x /var/opt/x /var/crash/x /var/local/x /var/lock/x; do
    if screen "$syspath"; then
        pass "screening rejects $syspath (#377)"
    else
        fail "screening rejects $syspath (#377)"
    fi
done
# BOUND literals (#727): both /var/www spellings below are the
# assertion's SUBJECT, not fixture input -- uninstall-core's screening
# must never touch /var/www (the documented project-home area that
# path-sane's FHS-complete /var blocklist deliberately spares), and the
# allows-loop proves the screener spares the documented project home
# itself. A fictional prefix would test a different policy. Both
# spellings carry their matching ALLOW entries in test-sandbox-policy.sh
# (bare /var/www is a ratchet tree since #807 w1 -- the rows below are
# the bound exception, never a sweep backdoor: an ALLOW row cannot cover
# a mutation finding).
if printf '%s' "$SCREEN_PATTERNS" | grep -q '/var/www'; then
    fail "screening patterns must not contain /var/www (legit project area)"
else
    pass "screening patterns must not contain /var/www (legit project area)"
fi
# #479 a F10 (the former #243 b X1 pinned divergence, closed): the
# scratch prefixes are SCREENED like the writer screens them now — a
# hand-edited or stale conf line pointing into /tmp or /var/tmp must
# not reach the root-run revert ops. Without the seam (the shipped
# default) the screening skips them; with OPK_READER_TMP_ROOTS=1 (the
# unit seam this suite exports for its own /tmp fixtures) they stay
# processable — the sandbox policy pins unit-fixture roots there.
for projpath in /tmp/x /var/tmp/x; do
    if (
        unset OPK_READER_TMP_ROOTS
        screen "$projpath"
    ); then
        pass "screening skips scratch prefix without the seam: $projpath (#479 a F10)"
    else
        fail "screening must skip scratch prefix without the seam: $projpath (#479 a F10)"
    fi
done
for projpath in /var/www/vhosts /var/www /home/some-user-max-mustermann/x /tmp/x /var/tmp/x; do
    if screen "$projpath"; then
        fail "screening allows $projpath"
    else
        pass "screening allows $projpath"
    fi
done
# Scratch-arm tripwire (#479 a F10): the seam-gated block in the lib
# carries exactly the four writer arms and its own echo text — so the
# block-identity extractor ("Skipping system path") keeps the SYSTEM
# set clean while this variant keys the scratch block ("Skipping
# scratch prefix") and asserts its full, seam-gated shape.
_un_scratch_tokens() { # <file> — scratch-block extraction, #479 a F10
    awk '
        /case "\$root" in[[:space:]]*$/ { inblk=1; keep=0; buf=""; next }
        inblk && /^[[:space:]]*esac[[:space:]]*$/ {
            if (keep && buf != "") printf "%s", buf
            inblk=0; next
        }
        inblk {
            if ($0 ~ /Skipping scratch prefix/) keep=1
            line=$0
            sub(/\\$/, "", line)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
            gsub(/[[:space:]]+/, "", line)
            sub(/\)$/, "", line)
            sub(/\|$/, "", line)
            if (line ~ /^\//) buf = buf line "|"
        }
    ' "$1" | sed -e 's/|$//'
}
SCRATCH_PATTERNS="$(_un_scratch_tokens "$LIB")"
if [ "$SCRATCH_PATTERNS" = "/tmp|/tmp/*|/var/tmp|/var/tmp/*" ] &&
    live_src "$LIB" | grep -qF '[ "${OPK_READER_TMP_ROOTS:-}" != "1" ]'; then
    pass "scratch arms: all four writer arms, seam-gated (#479 a F10)"
else
    fail "scratch arms: expected /tmp /tmp/* /var/tmp /var/tmp/* gated by OPK_READER_TMP_ROOTS (got: $SCRATCH_PATTERNS) (#479 a F10)"
fi
# Parity pin (#243 b X1): reader blocklist == writer blocklist minus
# the four temp-prefix arms — which since #479 a F10 live in their own
# seam-gated block (own echo text, tripwired above), so the SYSTEM set
# comparison keeps filtering them. Both sides extracted statically,
# so writer/reader drift redds here instead of silently diverging (the
# b S-axis coverage note: the a-X2 pins are form-enumerative; this is
# the tripwire for the LIST). The writer-side extraction is shape-keyed
# (/-leading lines minus a lone `/*)` arm) — fail-loud by construction:
# any stray /-leading line in project_path_sane breaks the set
# equality; it can never silently pass.
# The writer-side policy lives in sh/path-sane.sh since issue #216
# (sourced by config.sh and install.sh) — extract the blocklist from
# the single copy. Top-level anchored (the lib's definition, like
# config.sh's former one, sits at indent 0).
PATH_SANE_SH="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh"
WRITER_PATTERNS="$(extract_func "$PATH_SANE_SH" project_path_sane |
    grep -E '^[[:space:]]*/' | grep -vE '^[[:space:]]*/\*\)' |
    sed -e 's/\\$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/)$//' | tr '\n' '|')"
_un_parity_tokens() {
    # Leading AND trailing whitespace stripped: shfmt (#255 stage 0a)
    # re-breaks the blocklists' multi-line case arms per file (indent
    # context), so a token's leading space depends on the break
    # position — the token is the path pattern, wherever the line ends.
    printf '%s\n' "$1" | tr '|' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' | sort -u
}
READER_SET=$(_un_parity_tokens "$SCREEN_PATTERNS")
# Guarded count (#260, the #244 f W1 class; #280 c S1): grep -v exits 1
# when it filters everything — zero surviving tokens (the writer-parity
# regression this pin exists for) aborted the suite under set -e before
# the set-equality FAIL could record. READER_SET above needs no guard:
# _un_parity_tokens ends in sort -u, rc 0 even on empty input.
WRITER_SET=$(_un_parity_tokens "$WRITER_PATTERNS" | grep -vxF \
    -e '/tmp' -e '/tmp/*' -e '/var/tmp' -e '/var/tmp/*' || true)
if [ -n "$READER_SET" ] && [ "$READER_SET" = "$WRITER_SET" ]; then
    pass "screening blocklist at writer parity, /tmp+/var/tmp pinned out (#243 b X1)"
else
    fail "screening blocklist at writer parity, /tmp+/var/tmp pinned out (#243 b X1)"
fi

# --- 4b. ownership revert (issue #74) ---------------------------------------------
# The kit hands .ddev/ trees, settings dirs and typo3 bootstrap roots to
# the opencode user; the agent/ddev create opencode-owned files on top.
# Uninstall must give ALL of it back to the developer — matched by
# uid/gid, because the user removal above may already have orphaned the
# ids. Functional: the project loop is extracted verbatim (it hardcodes
# the conf path, so it is fed a fake root via stdin) and run with a
# logging sudo() stub; the captured uid 60000 and the DISTINCT gids
# (oc 60002 / dev 60001) must land inside the find and the ACL removal,
# with chown to DEFAULT_USER:<dev-group>. The loop
# is extracted verbatim except for its stdin redirect (the conf path is
# hardcoded) — the fake roots are piped in instead.
# #396 payoff (wave 4): the project loop, the rc-observing runner and the
# OPENCODE_USER gate are FUNCTIONS in the sourced lib now (un_projects_revert,
# un_rc_q, un_opencode_user_gate) — the former extraction pins are the
# sourcing pins below; the loop driver calls the real function with a
# fixture UNINSTALL_PROJECTS_CONF (the function reads the variable its
# `done <` redirect names — no stdin surgery anymore). Comment-strip
# rider on the count (conventions.md, "Source-counting pins").
_unq_all="$(live_src "$LIB" | grep -c 'un_rc_q "' || true)"
if printf '%s' "$_unq_all" | grep -qE '^[0-9]+$' && [ "$_unq_all" -gt 10 ]; then
    pass "rc-observing runner wired across the sections (#218)"
else
    fail "rc-observing runner wiring (#218)"
fi
# Gate pins (#243 e X1): a valid custom name passes through untouched
# (the agent-home refusal keeps working for customized agents — its arm
# feeds /home/untest-agent), the canonical literal passes through, and
# a corrupted value (the trailing-slash spelling that silently defanged
# the refusal in review e) falls back to 'opencode' LOUDLY on stderr.
_ou_new=$(
    OPENCODE_USER=untest-agent
    un_opencode_user_gate 2>"$WORK/un-ouc-err.log"
    printf '%s' "$OPENCODE_USER"
)
_ou_bad=$(
    OPENCODE_USER="untest-agent/"
    un_opencode_user_gate 2>"$WORK/un-ouc-err2.log"
    printf '%s' "$OPENCODE_USER"
)
_ou_canon=$(
    OPENCODE_USER=opencode
    un_opencode_user_gate 2>>"$WORK/un-ouc-err.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_ou_new" = "untest-agent" ] && [ "$_ou_canon" = "opencode" ] &&
    [ ! -s "$WORK/un-ouc-err.log" ] &&
    [ "$_ou_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_USER value in install.conf' "$WORK/un-ouc-err2.log"; then
    pass "OPENCODE_USER gate: valid/canonical pass through, corrupted falls back loudly (#243 e X1)"
else
    fail "OPENCODE_USER gate arms (#243 e X1)"
fi
# pr-00263 a F9: the WARN echo is sanitized — a newline-bearing value
# stays exactly one WARN line (the raw echo forged transcript lines).
_ou_nl=$(
    OPENCODE_USER="$(printf 'oco\nd')"
    un_opencode_user_gate 2>"$WORK/un-ouc-nl.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_ou_nl" = "opencode" ] &&
    [ "$(grep -c . "$WORK/un-ouc-nl.log")" = 1 ] &&
    grep -q 'oco?d' "$WORK/un-ouc-nl.log"; then
    pass "gate WARN sanitized: newline value = one line, no raw bytes (pr-00263 a F9)"
else
    fail "gate WARN sanitization (pr-00263 a F9)"
fi
# Pathological corpus (#243 f X1): leading dot/hyphen and trailing
# dot are legal in the writer's charset but not agent names — the
# tightened arms must fall them back LOUDLY; internal dot/hyphen (a
# legit custom-name shape) must pass through untouched. Each arm
# carries its own spelling class: `*[.]` alone deleted → `opencode.`
# passes; `[.-]*` alone deleted → `-x`/`--` pass; the whole tightening
# reverted → all five pass (spot-checked). Over-refusal reds on the
# boundary arm (a future arm refusing ALL hyphens/dots would fall
# `untest-x.9`).
_ou_path_ok=1
: >"$WORK/un-ouc-path-err.log"
for _ou_pv in . .. opencode. -x --; do
    _ou_pv_out=$(
        OPENCODE_USER="$_ou_pv"
        un_opencode_user_gate 2>>"$WORK/un-ouc-path-err.log"
        printf '%s' "$OPENCODE_USER"
    )
    [ "$_ou_pv_out" = "opencode" ] || _ou_path_ok=0
done
_ou_keep=$(
    OPENCODE_USER="untest-x.9"
    un_opencode_user_gate 2>"$WORK/un-ouc-err3.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_ou_path_ok" -eq 1 ] &&
    [ "$(grep -c 'WARN: invalid OPENCODE_USER value' "$WORK/un-ouc-path-err.log")" -eq 5 ] &&
    [ "$_ou_keep" = "untest-x.9" ] &&
    [ ! -s "$WORK/un-ouc-err3.log" ]; then
    pass "OPENCODE_USER gate: pathological spellings fall back, internal dot/hyphen stay legal (#243 f X1)"
else
    fail "OPENCODE_USER pathological corpus (#243 f X1)"
fi
# OPENCODE_GROUP gate (#932, the sourced-fallback sibling): the gate is
# inline in un_context_load — extracted and driven REAL (the suite's
# gate-arm idiom). A garbage-shaped conf group feeds the gpasswd -d and
# chown revert operands below when the live probe cannot override — it
# falls back to the canonical literal behind a sanitized WARN; a valid
# custom group and the empty/absent shape pass through untouched.
_og932G="$(sed -n '/^    case "${OPENCODE_GROUP:-}" in$/,/^    esac$/p' "$LIB")"
if [ -n "$_og932G" ] && printf '%s' "$_og932G" | grep -q 'falling back'; then
    pass "OPENCODE_GROUP shape gate extractable (#932)"
else
    fail "OPENCODE_GROUP shape gate extractable (#932)"
fi
_og932_bad=$(
    OPENCODE_GROUP="devs shared"
    eval "$_og932G" 2>"$WORK/un-og932-bad.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_ok=$(
    OPENCODE_GROUP="untest-grp"
    eval "$_og932G" 2>"$WORK/un-og932-ok.log"
    printf '%s' "$OPENCODE_GROUP"
)
_og932_absent=$(
    unset OPENCODE_GROUP
    eval "$_og932G" 2>"$WORK/un-og932-absent.log"
    printf '%s' "${OPENCODE_GROUP-absent}"
)
if [ "$_og932_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_GROUP value in install.conf' "$WORK/un-og932-bad.log" &&
    grep -qF 'devs?shared' "$WORK/un-og932-bad.log" &&
    [ "$_og932_ok" = "untest-grp" ] && [ ! -s "$WORK/un-og932-ok.log" ] &&
    [ "$_og932_absent" = "absent" ] && [ ! -s "$WORK/un-og932-absent.log" ]; then
    pass "OPENCODE_GROUP gate arms: garbage falls back loud, valid and absent passthrough silent (#932)"
else
    fail "OPENCODE_GROUP gate arms (#932; bad=$_og932_bad ok=$_og932_ok absent=$_og932_absent)"
fi
# DEFAULT_USER gate (#835 W2): the same threat model, no canonical literal —
# an invalid value EMPTIES (the downstream missing-name arms skip loudly)
# instead of falling back to a wrong name. The option-argv shape (`-u`,
# `-x`) is the load-bearing arm: `id -gn "$DEFAULT_USER"` parses a
# dash-leading value as a FLAG. Empty stays untouched (no conf line and
# the entry's whoami default are the normal shapes, silent); a valid
# custom name passes through; a newline value renders exactly one
# sanitized WARN line (the pr-00263 a F9 shape).
_ud_ok=$(
    DEFAULT_USER=untest-dev
    un_developer_user_gate 2>"$WORK/un-dug-err.log"
    printf '%s' "$DEFAULT_USER"
)
_ud_dash=$(
    DEFAULT_USER="-u"
    un_developer_user_gate 2>"$WORK/un-dug-dash.log"
    printf '%s' "$DEFAULT_USER"
)
_ud_empty=$(
    DEFAULT_USER=""
    un_developer_user_gate 2>"$WORK/un-dug-empty.log"
    printf '%s' "$DEFAULT_USER"
)
_ud_nl=$(
    DEFAULT_USER="$(printf 'dev\nd')"
    un_developer_user_gate 2>"$WORK/un-dug-nl.log"
    printf '%s' "$DEFAULT_USER"
)
_ud_dot=$(
    DEFAULT_USER="dev."
    un_developer_user_gate 2>"$WORK/un-dug-dot.log"
    printf '%s' "$DEFAULT_USER"
)
if [ "$_ud_ok" = "untest-dev" ] && [ ! -s "$WORK/un-dug-err.log" ] &&
    [ -z "$_ud_dash" ] &&
    grep -qF "WARN: invalid DEFAULT_USER value in install.conf ('-u')" "$WORK/un-dug-dash.log" &&
    [ -z "$_ud_empty" ] && [ ! -s "$WORK/un-dug-empty.log" ] &&
    [ -z "$_ud_nl" ] &&
    [ "$(grep -c . "$WORK/un-dug-nl.log")" = 1 ] &&
    grep -q 'dev?d' "$WORK/un-dug-nl.log" &&
    [ -z "$_ud_dot" ] &&
    grep -qF "WARN: invalid DEFAULT_USER value in install.conf ('dev.')" "$WORK/un-dug-dot.log"; then
    pass "DEFAULT_USER gate: valid passes, option-shaped/newline/dot values empty loudly, empty stays silent (#835 W2)"
else
    fail "DEFAULT_USER gate arms (#835 W2, ok=$_ud_ok dash=$_ud_dash empty=$_ud_empty nl=$_ud_nl dot=$_ud_dot)"
fi
# F16: the gate-emptied name skips group removal RECORDED — the
# un_developer_user_gate contract promises loud skips, and this consumer
# had no missing-name arm at all (the first cut skipped with zero output
# and zero log rows, #857 a F16). `id ""` fails naturally — no stubs.
_f16_out=$(
    DEFAULT_USER=""
    OPENCODE_GROUP=ocgrp
    DRY_RUN=false
    YES=false
    log() { echo "log: $*"; }
    un_group_membership_remove 2>&1
) || true
if printf '%s' "$_f16_out" | grep -qF 'WARN: group removal skipped — developer name unresolvable' &&
    printf '%s' "$_f16_out" | grep -qF 'log: group removal skipped: DEFAULT_USER unresolvable'; then
    pass "group removal: gate-emptied developer skips recorded, never silent (#857 a F16)"
else
    fail "group removal skip arm (#857 a F16, out=$_f16_out)"
fi
# B2: the RESOLVABLE-not-a-member shape is a silent no-op — the first
# cut's coarse else arm warned "developer name unresolvable" there, a
# false cause on the common re-run path (#857 b B2). The id gate runs
# against the real invoking user (exists on every host); the crafted
# group name cannot match the membership grep, so only the else arm is
# under test.
_f16b_out=$(
    DEFAULT_USER="$(id -un)"
    OPENCODE_GROUP=ocgrp-not-a-member
    DRY_RUN=false
    YES=false
    log() { echo "log: $*"; }
    un_group_membership_remove 2>&1
) || true
if [ -z "$_f16b_out" ]; then
    pass "group removal: a resolvable non-member is a silent no-op, no false WARN (#857 b B2)"
else
    fail "group removal silence arm (#857 b B2, out=$_f16b_out)"
fi
# Loop driver (#218; channels + extra roots #243 a Q3/S3/X2): real
# loop + real runner, per-command sudo stub (logs the call to the sudo
# log, fails the ops named in <fail-ops> — but ONLY on the primary
# root, boundary-matched: $WORK/fakeproj2 must never match fakeproj).
# Output is split into marked sections: the real log() is FILE-ONLY
# (sh/log.sh — the user never sees log: lines on stdout; the stub
# echoes the argument so the AUDIT-LOG WORDING is pinnable), stderr is
# captured separately so the WARN channel (>&2) is pinnable too — a
# merged 2>&1 cannot detect a channel regression (#243 a Q3).
# Positional args keep every arm hermetic — no knob vars leaking:
#   <fail-ops>  space-separated first args to fail (find/setfacl/chmod)
#   <dry-run>   DRY_RUN for the run (true/false)
#   <uid> <oc-gid> <dev-gid>   the id fixture (empty string = unknown;
#               distinct gids by default — 0.0.42g Q2: UN_OC_GID and
#               UN_DEV_GID must differ so the ACL pins can prove BOTH
#               principals are removed)
#   <extra-roots>  optional space-separated extra roots appended to
#               the fixture after the primary root (storage format is
#               space-free, so word-splitting is safe) — two-root
#               isolation (#243 a S3) and malformed-form feeds (#243
#               a X2). Env pins in the driver (#243 c Q1, wording d
#               Q2/e X1): UN_DEV_GROUP and DEFAULT_USER stay fixed
#               literals; OPENCODE_USER is the seventh parameter
#               (default untest-agent) so the e X1 arm can feed the
#               corrupted trailing-slash spelling — the agent-home
#               refusal is lexical, so no arm needs a host directory.
#               DEFAULT_USER is the eighth (default devuser); the
#               ninth arms the mid-revert swap fixture (#1021 leg 1):
#               non-empty stubs the loop's find-chown function to
#               swap the LAST extra root ($WORK/unloop-swap-root) to
#               a symlink inside the running loop.
_un_loop_out() {
    _unlo_fail="$1"
    _unlo_dry="$2"
    _unlo_uid="$3"
    _unlo_ocg="$4"
    _unlo_dg="$5"
    _unlo_extra="${6:-}"
    _unlo_ocu="${7:-untest-agent}"
    _unlo_du="${8:-devuser}"
    _unlo_swap="${9:-}"
    : >"$WORK/unloop-sudo.log"
    : >"$WORK/unloop-out.log"
    : >"$WORK/unloop-err.log"
    _unlo_fixture="$WORK/fakeproj"
    for _unlo_x in $_unlo_extra; do
        _unlo_fixture="$_unlo_fixture
$_unlo_x"
    done
    printf '%s\n/etc\n' "$_unlo_fixture" >"$WORK/unloop-roots.conf"
    (
        DRY_RUN="$_unlo_dry"
        _un_partial=""
        _un_revert_failed=0
        UN_OC_UID="$_unlo_uid"
        UN_OC_GID="$_unlo_ocg"
        UN_DEV_GROUP=devgroup
        UN_DEV_GID="$_unlo_dg"
        DEFAULT_USER="$_unlo_du"
        # Test agent name (#243 c Q1, parameterized e X1): default
        # untest-agent; the shape gate runs BEFORE the loop inside
        # un_context_load at top level — the driver normalizes the same
        # way (real gate, real order: gate right after install.conf
        # sourcing, project loop far below).
        OPENCODE_USER="$_unlo_ocu"
        un_opencode_user_gate
        # Logs to a FILE: the real runner silences its command's stdout
        # and stderr (the shipped behavior), so an echoing stub would
        # be swallowed with them.
        sudo() {
            printf 'sudo %s\n' "$*" >>"$WORK/unloop-sudo.log"
            case " $_unlo_fail " in
                *" $1 "*)
                    # Primary root only, boundary-matched: every op
                    # carries the root as an operand (find/setfacl end
                    # or precede a space, chmod ends it) — fakeproj2
                    # must not match (#243 a S3).
                    case "$*" in
                        *"$WORK/fakeproj "* | *"$WORK/fakeproj") return 1 ;;
                    esac
                    ;;
            esac
            return 0
        }
        log() { echo "log: $*"; }
        if [ -n "$_unlo_swap" ]; then
            # Mid-revert root swap (#1021 leg 1): the function the
            # loop calls for find-chown plants the swap (the real
            # adversary shape — the root moves aside, a link takes its
            # place) and returns green: the state the act-block
            # recheck must catch. Scoped to the EXTRA root, so the
            # primary fixture keeps serving the other arms; the swap
            # runs INSIDE the loop, so the static-link gate has
            # already passed with the root still real.
            _un_revert_chown() {
                if [ "$1" = "$WORK/unloop-swap-root" ]; then
                    rm -rf "${WORK:?}/unloop-moved"
                    mv "$1" "$WORK/unloop-moved"
                    ln -s "$WORK/unloop-outside" "$1"
                fi
                return 0
            }
        fi
        UNINSTALL_PROJECTS_CONF="$WORK/unloop-roots.conf"
        un_projects_revert
    ) >"$WORK/unloop-out.log" 2>"$WORK/unloop-err.log"
    echo "--- stdout ---"
    cat "$WORK/unloop-out.log"
    echo "--- stderr ---"
    cat "$WORK/unloop-err.log"
    echo "--- sudo log ---"
    cat "$WORK/unloop-sudo.log"
}
LOOP_OUT=$(mkdir -p "$WORK/fakeproj" && _un_loop_out "" false 60000 60002 60001 || true)
if printf '%s' "$LOOP_OUT" | grep -qF "find $WORK/fakeproj" &&
    ! printf '%s' "$LOOP_OUT" | grep -qF ' -xdev ' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- '-uid 60000' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- '-gid 60002' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- '-print0' &&
    printf '%s' "$LOOP_OUT" | grep -qF 'xargs -0' &&
    printf '%s' "$LOOP_OUT" | grep -qF 'un-revert-chown' &&
    printf '%s' "$LOOP_OUT" | grep -qF 'devuser:devgroup' &&
    printf '%s' "$LOOP_OUT" | grep -qF "sudo chmod g-s $WORK/fakeproj" &&
    printf '%s' "$LOOP_OUT" | grep -qF "sudo chmod -t $WORK/fakeproj" &&
    printf '%s' "$LOOP_OUT" | grep -qF -- '! -type l'; then
    pass "ownership revert: uid/gid-matched chown to the developer per root (issue #74); both kit-set root mode bits stripped (#821 U9)"
else
    fail "ownership revert loop (out=$(printf '%s' "$LOOP_OUT" | head -5))"
fi
# ! -type l (0.0.42e S1) is the SCAN-time half: it keeps statically
# planted links out of the operand stream — chown follows a symlink
# operand, so an agent-planted link in the project must never make the
# root-run revert chown an arbitrary file OUTSIDE the project. The
# exec-time half (per-operand leaf recheck + component walk inside the
# xargs worker, #267 — `! -type l` classifies at scan time only) is
# pinned functionally in 4b2 below.
# -xdev would stop at mount boundaries — project roots are regularly
# separate mounts (bind mounts, NFS): the revert must follow, like the
# setfacl -R calls in the same loop (checked above via the -xdev grep).
if printf '%s' "$LOOP_OUT" | grep -qF "find \"/etc\""; then
    fail "ownership revert: system paths are never chowned (screened)"
else
    pass "ownership revert: system paths are never chowned (screened)"
fi

# --- 4b2. find-chown worker: exec-time operand recheck (#267) ----------------------
# Functional drive of _un_revert_chown: pass-through sudo stub, PATH-
# stubbed find (streams the NUL operands the scan "found" — all
# classified regular at scan time by the real find's ! -type l, the
# drive's premise) and a logging chown stub. A leaf swapped for a link
# since the scan and an operand whose PARENT is a link NOW must never
# reach chown — and the pass must FAIL on them: entries left behind
# degrade the closing log to PARTIALLY via un_rc_q (the #211 a F14
# honesty class), never a green "ownership reverted".
UNR="$(work_new)"
UNRS="$(work_new)"
mkdir -p "$UNR/root/sub" "$UNR/victim" "$UNRS/bin"
printf 'victim-content\n' >"$UNR/victim/target.conf"
touch "$UNR/root/regular.conf"
ln -s "$UNR/victim/target.conf" "$UNR/root/leaf-link"
ln -s "$UNR/victim" "$UNR/root/sub/link-parent"
cat >"$UNRS/bin/find" <<EOF
#!/bin/sh
# fake find: ignores the expression, streams the three "scanned" NUL
# operands into the helper's temp stream.
printf '%s\\0%s\\0%s\\0' "$UNR/root/regular.conf" "$UNR/root/leaf-link" \\
    "$UNR/root/sub/link-parent/inside.conf"
exit 0
EOF
cat >"$UNRS/bin/chown" <<'EOF'
#!/bin/sh
echo "chown $*" >>"$CHOWN_LOG"
exit 0
EOF
chmod +x "$UNRS/bin/find" "$UNRS/bin/chown"
: >"$WORK/unr-chown.log"
UNR_RC=0
UNR_OUT=$(PATH="$UNRS/bin:$PATH" CHOWN_LOG="$WORK/unr-chown.log" sh -c '
    . "$1"
    sudo() { "$@"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$2"
' _ "$LIB" "$UNR/root" 2>&1) || UNR_RC=$?
assert_eq "worker: only the regular operand reaches chown (#267; -- since #1012 a A5, -h since #1021)" \
    "chown -h -- devuser:devgroup $UNR/root/regular.conf" "$(cat "$WORK/unr-chown.log")"
check_absent "worker: a swapped leaf link never reaches chown (#267)" \
    "$WORK/unr-chown.log" -q leaf-link
check_absent "worker: an operand behind a symlinked parent never reaches chown (#267)" \
    "$WORK/unr-chown.log" -q link-parent
check "worker: skipped swaps fail the pass — PARTIALLY via un_rc_q, never green (#267)" \
    sh -c "[ \"\$1\" -ne 0 ]" _ "$UNR_RC"

# #1021 leg 1 (the mid-revert root-swap window): the act block (setfacl
# -R -x, -d -x, chmod g-s, chmod -t) dereferences its operand, and the
# window from the static-link loop-entry gate to the acts spans the
# whole find-chown pass. The recheck immediately before the act block
# must skip loud — warn row + the partial list, the closing log
# degrades to PARTIALLY, no act runs. Drive: the loop's find-chown
# function is stubbed to plant the swap (mv + ln -s, the real
# adversary shape) and return green — the state the recheck catches.
# The driver's sudo stub only LOGS, so even the red path (recheck
# deleted) never touches the host: the missing rows are the red. The
# swap rides the EXTRA-root slot ($WORK/unloop-swap-root, the same
# second-root mechanism the #243 a S3 arms use) — the primary fixture
# keeps serving untouched, and the absence assertions scope to the
# swapped root's path.
mkdir -p "$WORK/unloop-swap-root" "$WORK/unloop-outside"
SWAP_OUT=$(_un_loop_out "" false 60000 60002 60001 "$WORK/unloop-swap-root" untest-agent devuser swap || true)
if [ -L "$WORK/unloop-swap-root" ]; then
    pass "revert: the mid-revert drive really swapped the root to a symlink (#1021 leg 1)"
else
    fail "revert: mid-revert fixture broken — root never swapped (#1021 leg 1, out=$(printf '%s' "$SWAP_OUT" | head -3))"
fi
if printf '%s' "$SWAP_OUT" | grep -qF 'became a symlink mid-revert — ACL and mode acts skipped' &&
    printf '%s' "$SWAP_OUT" | grep -q 'project revert PARTIALLY completed (root swapped to a symlink mid-revert (ACL/mode acts skipped)): .*unloop-swap-root' &&
    ! printf '%s' "$SWAP_OUT" | grep -q 'project ownership reverted + kit ACL entries removed: .*unloop-swap-root'; then
    pass "revert: a root swapped mid-revert skips loud into the partial list, never a green close (#1021 leg 1)"
else
    fail "revert: mid-revert skip must warn + degrade to PARTIALLY (#1021 leg 1, out=$(printf '%s' "$SWAP_OUT" | head -8))"
fi
if ! grep -q 'setfacl.*unloop-swap-root' "$WORK/unloop-sudo.log" &&
    ! grep -q 'chmod.*unloop-swap-root' "$WORK/unloop-sudo.log"; then
    pass "revert: no ACL/mode act follows the mid-revert swap (#1021 leg 1; the link state + PARTIALLY row prove the root was reached)"
else
    fail "revert: ACL/mode acts ran on the mid-revert-swapped root — recheck missing (#1021 leg 1, log=$(grep 'unloop-swap-root' "$WORK/unloop-sudo.log" | head -5))"
fi

# mktemp failure is loud (the fail-loud pin for the || return 1 arm,
# #420 a A3): the DISTINCT message (not just rc 1 — a silent arm is
# indistinguishable from the find failure below) + rc 1 + find never
# runs. The message is the discriminator: deleting the loud arm leaves
# an accidental rc 1 (the empty redirect fails the find condition) but
# no message — this pin is what reddens.
UNRM="$(work_new)"
mkdir -p "$UNRM/bin"
cat >"$UNRM/bin/mktemp" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$UNRM/bin/mktemp"
: >"$WORK/unr-find.log"
UNRM_RC=0
UNRM_OUT=$(PATH="$UNRM/bin:$PATH" sh -c '
    . "$1"
    _unrm_log="$2"
    sudo() { echo "sudo $*" >>"$_unrm_log"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$3"
' _ "$LIB" "$WORK/unr-find.log" "$UNR/root" 2>&1) || UNRM_RC=$?
case "$UNRM_OUT" in
    *"cannot stage the revert operand stream (mktemp failed)"*)
        pass "worker: mktemp failure announces itself with its own cause (#267, #420 a A3)"
        ;;
    *) fail "worker: mktemp failure must announce its cause (got: $UNRM_OUT) (#267, #420 a A3)" ;;
esac
assert_eq "worker: mktemp failure refuses loud (rc 1, #267)" "1" "$UNRM_RC"
check_absent "worker: mktemp failure runs no find at all (#267)" \
    "$WORK/unr-find.log" -q find
# find's own death fails the pass (0.0.43b W4 shape — a wholesale find
# death never counts as a green revert over a half-walked tree): rc 1
# and xargs never runs. Logging pass-through sudo so the absence of the
# xargs line is OBSERVED, not assumed.
UNRF="$(work_new)"
mkdir -p "$UNRF/bin"
cat >"$UNRF/bin/find" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$UNRF/bin/find"
: >"$WORK/unr-find2.log"
UNRF_RC=0
UNRF_OUT=$(PATH="$UNRF/bin:$PATH" sh -c '
    . "$1"
    _unrf_log="$2"
    sudo() { echo "sudo $*" >>"$_unrf_log"; "$@"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$3"
' _ "$LIB" "$WORK/unr-find2.log" "$UNR/root" 2>&1) || UNRF_RC=$?
assert_eq "worker: a dead find fails the pass (rc 1, no green revert — 0.0.43b W4 shape)" "1" "$UNRF_RC"
check_absent "worker: a dead find never reaches xargs (#267)" \
    "$WORK/unr-find2.log" -q xargs
case "$UNRF_OUT" in
    *"cannot scan the revert operands (find failed)"*)
        pass "worker: find failure announces its own cause (#1141 — the twin of the mktemp arm's distinct message)"
        ;;
    *) fail "worker: find failure must announce its cause (got: $UNRF_OUT) (#1141)" ;;
esac
rm -rf "${UNR:?}" "${UNRS:?}" "${UNRM:?}" "${UNRF:?}"

# --- 4b3. find-chown worker: scan-root recheck (#421) -------------------------------
# The #421 shape: the 4b2 component walk starts BELOW the scan root,
# so a ROOT swapped for a symlink between find and the worker
# redirected every walk test — and the chown — through it (components
# in the target are real directories, no gate fires). Deterministic
# seam: the stub find streams the "scanned" operand, THEN swaps the
# root, then exits — the worker then starts with a linked root. The
# worker head must refuse the batch LOUD (the distinct message, not a
# bare rc): nothing reaches chown, the pass fails, un_rc_q counts the
# root as left behind.
UNR2="$(work_new)"
UNR2S="$(work_new)"
mkdir -p "$UNR2/root" "$UNR2/victim" "$UNR2S/bin"
printf 'scanned\n' >"$UNR2/root/regular.conf"
printf 'victim\n' >"$UNR2/victim/regular.conf"
cat >"$UNR2S/bin/find" <<EOF
#!/bin/sh
# fake find: streams the "scanned" operand, then swaps the scan root
# itself for a symlink — the scan->worker window, deterministically.
printf '%s\\0' "$UNR2/root/regular.conf"
if [ -d "$UNR2/root" ] && [ ! -L "$UNR2/root" ]; then
    mv "$UNR2/root" "$UNR2/root-moved"
    ln -s "$UNR2/victim" "$UNR2/root"
fi
exit 0
EOF
cat >"$UNR2S/bin/chown" <<'EOF'
#!/bin/sh
echo "chown $*" >>"$CHOWN_LOG"
exit 0
EOF
chmod +x "$UNR2S/bin/find" "$UNR2S/bin/chown"
: >"$WORK/unr2-chown.log"
UNR2_RC=0
UNR2_OUT=$(PATH="$UNR2S/bin:$PATH" CHOWN_LOG="$WORK/unr2-chown.log" sh -c '
    . "$1"
    sudo() { "$@"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$2"
' _ "$LIB" "$UNR2/root" 2>&1) || UNR2_RC=$?
if [ -d "$UNR2/root-moved" ] && [ -L "$UNR2/root" ]; then
    pass "worker: root-swap fixture fired (#421 seam)"
else
    fail "worker: root-swap fixture fired (#421 seam — root not swapped)"
fi
check_absent "worker: a swapped scan root never reaches chown (#421)" \
    "$WORK/unr2-chown.log" -q .
case "$UNR2_OUT" in
    *"scan root $UNR2/root was replaced by a symlink"*)
        pass "worker: the swapped root is refused with its own cause (#421)"
        ;;
    *) fail "worker: the swapped root must be refused with its own cause (got: $UNR2_OUT) (#421)" ;;
esac
check "worker: the refused batch fails the pass — never a green revert (#421)" \
    sh -c '[ "$1" -ne 0 ]' _ "$UNR2_RC"

# --- #994: the pre-find starvation window is closed --------------------------
# The #421 head recheck could never fire on an EMPTY operand stream: a
# root swapped to a symlink BEFORE find starts streams nothing (the
# real find's ! -type l excludes the link root), and xargs -r skipped
# the worker entirely — rc 0, a green revert over an unwalked tree.
# xargs now carries no -r: the worker runs even on an empty stream,
# the recheck fires, the pass fails loud. Two arms: the symlinked-root
# starvation refuses; a legitimately-empty tree with a REAL root stays
# green and silent (the no--r regression guard).
UNR3="$(work_new)"
UNR3S="$(work_new)"
mkdir -p "$UNR3/victim" "$UNR3S/bin"
printf 'victim\n' >"$UNR3/victim/regular.conf"
ln -s "$UNR3/victim" "$UNR3/root"
cat >"$UNR3S/bin/find" <<'EOF'
#!/bin/sh
# the real find's ! -type l excludes a symlinked scan root — the
# pre-swap starvation streamed zero operands
exit 0
EOF
cat >"$UNR3S/bin/chown" <<'EOF'
#!/bin/sh
echo "chown $*" >>"$CHOWN_LOG"
exit 0
EOF
chmod +x "$UNR3S/bin/find" "$UNR3S/bin/chown"
: >"$WORK/unr3-chown.log"
UNR3_RC=0
UNR3_OUT=$(PATH="$UNR3S/bin:$PATH" CHOWN_LOG="$WORK/unr3-chown.log" sh -c '
    . "$1"
    sudo() { "$@"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$2"
' _ "$LIB" "$UNR3/root" 2>&1) || UNR3_RC=$?
case "$UNR3_OUT" in
    *"was replaced by a symlink"*)
        pass "worker: an empty stream still fires the root recheck — pre-find starvation closed (#994)"
        ;;
    *) fail "worker: empty-stream starvation must refuse loud (got: $UNR3_OUT) (#994)" ;;
esac
check "worker: the empty-stream refusal fails the pass (#994)" \
    sh -c '[ "$1" -ne 0 ]' _ "$UNR3_RC"
check_absent "worker: nothing chowned through the symlinked empty stream (#994)" \
    "$WORK/unr3-chown.log" -q .

# control: a legitimately-empty tree with a REAL root stays green and
# silent — the no--r regression guard (the worker now runs once with
# zero operands, the recheck passes, nothing chowned).
UNR4="$(work_new)"
UNR4S="$(work_new)"
mkdir -p "$UNR4/root" "$UNR4S/bin"
cp "$UNR3S/bin/find" "$UNR4S/bin/find"
cp "$UNR3S/bin/chown" "$UNR4S/bin/chown"
: >"$WORK/unr4-chown.log"
UNR4_RC=0
UNR4_OUT=$(PATH="$UNR4S/bin:$PATH" CHOWN_LOG="$WORK/unr4-chown.log" sh -c '
    . "$1"
    sudo() { "$@"; }
    UN_OC_UID=60000
    UN_OC_GID=60002
    DEFAULT_USER=devuser
    UN_DEV_GROUP=devgroup
    _un_revert_chown "$2"
' _ "$LIB" "$UNR4/root" 2>&1) || UNR4_RC=$?
check "worker: a legitimately-empty tree with a real root stays green (#994)" \
    sh -c '[ "$1" -eq 0 ]' _ "$UNR4_RC"
case "$UNR4_OUT" in
    *"symlink"*) fail "worker: empty real tree must stay silent (got: $UNR4_OUT) (#994)" ;;
    *) pass "worker: the empty real tree stays silent (#994)" ;;
esac
check_absent "worker: the empty real tree chowns nothing (#994)" \
    "$WORK/unr4-chown.log" -q .

# --- issue #245: a symlinked conf root is skipped, never operated on ----
# Measured (issue #245 comment, ext4 + overlayfs): a projects.conf entry
# that IS a symlink to a directory passes [ ! -d ] (it follows), and the
# loop-tail ops then dereference the operand — chmod g-s and setfacl
# -R -x land on the TARGET directory while the find-chown walk visits
# nothing. The gate (after the #243 normalization, so a `link/` spelling
# is stripped first — [ -L "path/" ] is false, measured) must skip the
# root loudly and issue NO op on the link OR its target; the primary
# root keeps its full revert (isolation).
mkdir -p "$WORK/faketarget"
ln -s "$WORK/faketarget" "$WORK/fakelink"
UN_SYMLINK_OUT=$(_un_loop_out "" false 60000 60002 60001 "$WORK/fakelink" || true)
if printf '%s' "$UN_SYMLINK_OUT" |
    grep -qF "Skipping symlinked project path (register the target directory instead): $WORK/fakelink" &&
    ! printf '%s' "$UN_SYMLINK_OUT" | grep -q "sudo.*$WORK/fakelink" &&
    ! printf '%s' "$UN_SYMLINK_OUT" | grep -q "sudo.*$WORK/faketarget" &&
    printf '%s' "$UN_SYMLINK_OUT" | grep -qF "find $WORK/fakeproj"; then
    pass "symlinked root: skip echo, no revert op on link or target, primary root intact (#245)"
else
    fail "symlinked root must be skipped without ops on link/target (#245; out=$(printf '%s' "$UN_SYMLINK_OUT" | head -8))"
fi
# The trailing-slash spelling feeds the same gate through the #243
# normalization: ops would receive the stripped form (measured: with
# the slash, the find-chown walk and setfacl -R recurse the WHOLE
# target tree) — the skip echo names the normalized path.
UN_SYMLINK_SLASH_OUT=$(_un_loop_out "" false 60000 60002 60001 "$WORK/fakelink/" || true)
if printf '%s' "$UN_SYMLINK_SLASH_OUT" |
    grep -qF "Skipping symlinked project path (register the target directory instead): $WORK/fakelink" &&
    ! printf '%s' "$UN_SYMLINK_SLASH_OUT" | grep -q "sudo.*$WORK/fakelink" &&
    ! printf '%s' "$UN_SYMLINK_SLASH_OUT" | grep -q "sudo.*$WORK/faketarget" &&
    printf '%s' "$UN_SYMLINK_SLASH_OUT" | grep -qF "find $WORK/fakeproj"; then
    pass "symlinked root, trailing-slash spelling: normalized, skipped, no ops (#245)"
else
    fail "trailing-slash symlink root must be normalized and skipped (#245)"
fi

# The uid/gid capture must happen BEFORE the user removal: after userdel
# the name no longer resolves and only the numeric ids can still match
# the orphaned files. (Comment-stripped operands, #385.)
CAPTURE_LINE=$(live_src "$LIB" | grep -n 'UN_OC_UID=' | head -1 | cut -d: -f1)
USERDEL_LINE=$(live_src "$LIB" | grep -n 'sudo userdel -r' | head -1 | cut -d: -f1)
if [ -n "$CAPTURE_LINE" ] && [ -n "$USERDEL_LINE" ] && [ "$CAPTURE_LINE" -lt "$USERDEL_LINE" ]; then
    pass "ownership revert: ids captured before userdel (orphan-proof)"
else
    fail "ownership revert: ids must be captured before userdel (capture=$CAPTURE_LINE userdel=$USERDEL_LINE)"
fi

# 0.0.45c C6: the agents-backup gate probes with sudo and fails SAFE —
# the old unprivileged `ls -A` silently skipped the whole backup block
# when the invoking user could not read the agent home (group dropped,
# different DEFAULT_USER), and userdel -r then deleted .agents/.claude
# without the warning. An unreadable dir counts as NON-EMPTY now.
# Comment-strip riders (#458): commented-out gate lines must not count.
if live_src "$LIB" | grep -qF 'sudo ls -A "$_un_ag_src"' &&
    live_src "$LIB" | grep -qF '_un_ag_ls="probe-failed"'; then
    pass "agents-backup gate: privileged probe + fail-safe on unreadable (C6)"
else
    fail "agents-backup gate: privileged probe + fail-safe on unreadable (C6)"
fi

# 0.0.45d W2: the EXISTENCE probe must be privileged too — the 0.0.45c
# fix kept an unprivileged `[ -d ]` in front of the sudo listing, but
# that stat needs search on /home/<opencode> (2750 opencode:<sharing
# group>) and fails for exactly the invokers C6 exists to protect
# (different DEFAULT_USER, dropped membership in a fresh session): the
# block was skipped silently and userdel -r deleted the resources with
# no backup and no warning. Static pin: the privileged existence gate
# is in, the unprivileged one is gone. The positive leg carries a
# comment-strip rider (#458); the absence leg stays un-ridden by
# design (a commented-out forbidden line SHOULD keep counting).
if live_src "$LIB" | grep -qF 'if sudo test -d "$_un_ag_src"; then' &&
    ! grep -qF 'if [ -d "$_un_ag_src" ]; then' "$LIB"; then
    pass "agents-backup gate: existence probe rides sudo (W2)"
else
    fail "agents-backup gate: existence probe must be privileged, not [ -d ] (W2)"
fi

# W2 behavioral pin: run the REAL extracted gate loop (paths swapped
# onto scratch) with a logging sudo that degrades to the current user.
# Fixture one: the agent home is mode 000 — the unprivileged stat fails
# exactly as in the C6 scenarios; what is pinned is that the privileged
# existence probe is still ISSUED (logged). With the old unprivileged
# [ -d ] short-circuiting, no sudo call happens at all and the block
# skips silently. Fixture two: a readable .agents arms the backup branch
# (test -d, ls -A, mkdir, cp all logged). Fixture three: a nonexistent
# home enters none of them (no WARNING noise for what does not exist).
_un_w2="$(work_new)"
mkdir -p "$_un_w2/fake-home/opencodeux/.agents" "$_un_w2/fake-home/opencodeux2" "$_un_w2/backups"
echo skills >"$_un_w2/fake-home/opencodeux/.agents/agents.md"
printf '#!/bin/sh\necho "sudo $*" >> "%s/log"\nexec "$@"\n' "$_un_w2" >"$_un_w2/sudo"
chmod +x "$_un_w2/sudo"
_un_w2_gate() {
    {
        printf 'DRY_RUN=false\nlog() { :; }\nDEFAULT_USER=%s\nOPENCODE_USER=%s\nPATH="%s:$PATH"\n' \
            "$2" "$1" "$_un_w2"
        sed -n '/^            for _un_ag_dirname in \.agents \.claude; do$/,/^            done$/p' "$LIB" |
            sed -e "s#/home/#$_un_w2/fake-home/#g" -e "s#/var/backups/opencode-permissions-kit#$_un_w2/backups#"
    } >"$_un_w2/run.sh"
    : >"$_un_w2/log"
    sh "$_un_w2/run.sh" >/dev/null 2>&1 || true
    cat "$_un_w2/log" 2>/dev/null || true
}
chmod 000 "$_un_w2/fake-home/opencodeux2"
# #430 mode pin prep: the source .agents gets the WORST agent-settable
# mode (777) — `cp -a src/. dst/` propagates it onto the leaf (observed:
# the mkdir -m 700 alone left a 775 leaf past the copy), so the leaf
# pin below discriminates the trailing chmod, not just the mkdir -m.
chmod 777 "$_un_w2/fake-home/opencodeux/.agents"
# Root-hermetic (#859): under root the 000 home is readable, the
# unreadable-home premise does not hold — the arm is skipped with a
# disclosed row (the sudo-stub log itself is uid-independent).
if [ "$(id -u)" != 0 ]; then
    _un_w2_log="$(_un_w2_gate opencodeux2 devuser)"
    if printf '%s\n' "$_un_w2_log" | grep -q '^sudo test -d '; then
        pass "agents-backup gate: privileged existence probe issued despite unreadable home (W2)"
    else
        fail "agents-backup gate: no privileged probe against the unreadable home (W2 log: $_un_w2_log)"
    fi
else
    echo "  pin skipped: W2 unreadable-home arm needs a non-root uid (root reads through 000) (#859)"
fi
_un_w2_log="$(_un_w2_gate opencodeux devuser)"
if printf '%s\n' "$_un_w2_log" | grep -q '^sudo test -d .*agents$' &&
    printf '%s\n' "$_un_w2_log" | grep -q '^sudo ls -A .*agents$' &&
    printf '%s\n' "$_un_w2_log" | grep -q '^sudo mkdir -p .*backups$' &&
    printf '%s\n' "$_un_w2_log" | grep -q '^sudo mkdir -m 700 .*agents-backup-' &&
    printf '%s\n' "$_un_w2_log" | grep -q '^sudo cp -a .*agents' &&
    printf '%s\n' "$_un_w2_log" | grep -q '^sudo chmod 700 .*agents-backup-'; then
    pass "agents-backup gate: readable .agents arms the backup branch (W2)"
else
    fail "agents-backup gate: readable .agents must issue test-d/ls-A/mkdir/cp (W2 log: $_un_w2_log)"
fi
# LOWS-6 (#430): the leaf on the shared backup root follows the -m 700
# doctrine (install-core.sh / update-core.sh siblings) — the W2 gate's
# sudo stub EXECs, so the leaf is a REAL dir here: pin its mode. The
# 777 source (prep above) makes this pin discriminate the post-copy
# chmod re-assert; the mkdir -m 700 guard is discriminated by the
# log-grep pin above (the pair covers both — deleting only the -m 700
# leaves the re-assert producing 700, #438 a A4). The root stays at
# umask (world-traversable by design — the DEFAULT_USER must reach
# their own chowned leaf).
_un_w2_leaf=$(ls -d "$_un_w2/backups/.agents-backup-"* 2>/dev/null | head -n 1)
if [ -n "$_un_w2_leaf" ] && [ "$(stat -c %a "$_un_w2_leaf" 2>/dev/null)" = "700" ]; then
    pass "agents-backup leaf dir is 700 despite a 777 source (#430)"
else
    fail "agents-backup leaf not 700 (leaf=${_un_w2_leaf:-none} mode=$(stat -c %a "$_un_w2_leaf" 2>/dev/null)) (#430)"
fi
_un_w2_log="$(_un_w2_gate opencodeux-missing devuser)"
if ! printf '%s\n' "$_un_w2_log" | grep -q 'mkdir -p' &&
    ! printf '%s\n' "$_un_w2_log" | grep -q 'cp -a'; then
    pass "agents-backup gate: nonexistent home enters no backup call (W2)"
else
    fail "agents-backup gate: nonexistent home must skip the backup branch (W2 log: $_un_w2_log)"
fi
chmod 700 "$_un_w2/fake-home/opencodeux2" 2>/dev/null || true
rm -rf "${_un_w2:?}"

# --- #1217: the leaf gate — a planted .agents leaf link skips the backup loud ---
# The loop's probes and the copy all DEREFERENCE a planted leaf link
# (`cp -a <link>/.` lands the link TARGET's tree in the backup under the
# success row — live-probed at fix time). Driven like the W2 gate above:
# the REAL extracted loop, a logging sudo stub that EXECs, paths swapped
# onto scratch. Link arm: the privileged leaf probe is issued, NO backup
# op runs, the WARNING renders on stderr, the target's content stays
# untouched and the backup root stays empty. Clean control: a real
# .agents dir arms the backup branch exactly as before (a false trip
# would end the agents backup entirely).
_un_lf="$(work_new)"
mkdir -p "$_un_lf/home/oc/.real-agents" "$_un_lf/backups"
printf 'skill\n' >"$_un_lf/home/oc/.real-agents/SKILL.md"
ln -s "$_un_lf/home/oc/.real-agents" "$_un_lf/home/oc/.agents"
printf '#!/bin/sh\necho "sudo $*" >> "%s/log"\nexec "$@"\n' "$_un_lf" >"$_un_lf/sudo"
chmod +x "$_un_lf/sudo"
_un_lf_drive() {
    {
        printf 'DRY_RUN=false\nlog() { :; }\nDEFAULT_USER=devuser\nOPENCODE_USER=%s\nPATH="%s:$PATH"\n' \
            "$1" "$_un_lf"
        sed -n '/^            for _un_ag_dirname in \.agents \.claude; do$/,/^            done$/p' "$LIB" |
            sed -e "s#/home/#$_un_lf/home/#g" -e "s#/var/backups/opencode-permissions-kit#$_un_lf/backups#"
    } >"$_un_lf/run.sh"
    : >"$_un_lf/log"
    sh "$_un_lf/run.sh" >/dev/null 2>"$_un_lf/err" || true
    cat "$_un_lf/log" 2>/dev/null || true
}
_un_lf_log="$(_un_lf_drive oc)"
if printf '%s\n' "$_un_lf_log" | grep -q '^sudo test -L .*[.]agents$' &&
    ! grep -q 'cp -a' "$_un_lf/log" &&
    ! grep -q 'mkdir' "$_un_lf/log" &&
    grep -qF "WARNING: $_un_lf/home/oc/.agents is a symlink — backup skipped" "$_un_lf/err" &&
    [ -z "$(ls -A "$_un_lf/backups" 2>/dev/null)" ] &&
    [ "$(cat "$_un_lf/home/oc/.real-agents/SKILL.md" 2>/dev/null)" = "skill" ]; then
    pass "leaf gate: planted .agents link skips the backup loud, target untouched (#1217)"
else
    fail "leaf gate link arm (log=$_un_lf_log err=$(cat "$_un_lf/err" 2>/dev/null)) (#1217)"
fi
mkdir -p "$_un_lf/home/oc2/.agents"
printf 'skill\n' >"$_un_lf/home/oc2/.agents/SKILL.md"
_un_lf_log="$(_un_lf_drive oc2)"
if printf '%s\n' "$_un_lf_log" | grep -q '^sudo test -L .*[.]agents$' &&
    printf '%s\n' "$_un_lf_log" | grep -q '^sudo cp -a ' &&
    [ -n "$(ls -A "$_un_lf/backups" 2>/dev/null)" ] &&
    ! grep -q 'is a symlink' "$_un_lf/err"; then
    pass "leaf gate control: a real .agents dir still arms the backup branch (#1217)"
else
    fail "leaf gate control arm (log=$_un_lf_log err=$(cat "$_un_lf/err" 2>/dev/null)) (#1217)"
fi

# --- #1301 a V3: the act-time leaf recheck in the copy chain -------------
# The leaf gate runs at loop top; a dir-to-link swap INSIDE the loop's
# window (gate passed, link planted before the cp) must trip the copy
# arm into the loud could-not-back-up warning, never copy through the
# link. Driven like the leaf gate above, with a flag-file sudo stub: the
# gate's test -L answers no-link (the real dir), the stub's FIRST mkdir
# plants the flag (the swap lands), so the SECOND test -L — the recheck
# — answers link-planted. Assert: the recheck is issued (three test -L
# calls: two gates + the recheck), the warning names the leaf-check
# cause, and no cp -a runs. Without the recheck chain member the stub
# sees two test -L calls and the cp runs — the pin dies with the
# recheck (sabotage-verified in the birth wave's discipline).
_un_rc="$(work_new)"
mkdir -p "$_un_rc/home/oc/.agents" "$_un_rc/backups"
printf 'skill\n' >"$_un_rc/home/oc/.agents/SKILL.md"
{
    printf '#!/bin/sh\n'
    printf 'echo "sudo $*" >> "%s/log"\n' "$_un_rc"
    printf 'if [ "$1" = test ] && [ "$2" = -L ] && [ -e "%s/flag" ]; then\n  exit 0\nfi\n' "$_un_rc"
    printf 'if [ "$1" = mkdir ]; then\n  shift\n  mkdir "$@"\n  _rc=$?\n  : >"%s/flag"\n  exit "$_rc"\nfi\n' "$_un_rc"
    printf 'exec "$@"\n'
} >"$_un_rc/sudo"
chmod +x "$_un_rc/sudo"
{
    printf 'DRY_RUN=false\nlog() { :; }\nDEFAULT_USER=devuser\nOPENCODE_USER=oc\nPATH="%s:$PATH"\n' "$_un_rc"
    sed -n '/^            for _un_ag_dirname in \.agents \.claude; do$/,/^            done$/p' "$LIB" |
        sed -e "s#/home/#$_un_rc/home/#g" -e "s#/var/backups/opencode-permissions-kit#$_un_rc/backups#"
} >"$_un_rc/run.sh"
: >"$_un_rc/log"
sh "$_un_rc/run.sh" >/dev/null 2>"$_un_rc/err" || true
_un_rc_tl=$(grep -c '^sudo test -L ' "$_un_rc/log" 2>/dev/null || true)
if [ "$_un_rc_tl" = 3 ] &&
    grep -q 'could not back up' "$_un_rc/err" &&
    grep -q 'mkdir/cp/leaf-check failed' "$_un_rc/err" &&
    ! grep -q '^sudo cp -a ' "$_un_rc/log"; then
    pass "act-time leaf recheck: a mid-window dir-to-link swap trips the copy arm loud, nothing copied (#1301 a V3)"
else
    fail "act-time leaf recheck arm (tl=$_un_rc_tl err=$(cat "$_un_rc/err" 2>/dev/null)) (#1301 a V3)"
fi

# ACL removal is targeted, not a wipe (0.0.42e C4): the kit baseline adds
# access entries g:<dev-group> and default entries g:<dev-group>:rwx —
# `setfacl -R -b/-k` removed EVERY extended ACL incl. pre-existing user
# entries the kit never owned. -x is a no-op rc 0 on absent entries.
# Qualifiers use the NUMERIC gid (0.0.42f C2): name qualifiers die at
# setfacl parse time when the name does not resolve, silently disabling
# the cleanup; the capture feeds a fallback branch when even the gid is
# unknown.
if printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -x g:60002' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -d -x g:60002' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -x g:60001' &&
    printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -d -x g:60001' &&
    ! printf '%s' "$LOOP_OUT" | grep -qF 'unknown' &&
    ! printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -b' &&
    ! printf '%s' "$LOOP_OUT" | grep -qF -- 'setfacl -R -k'; then
    pass "ACL revert: both kit principals removed via numeric gids, no skip hints (0.0.42g S1 + 0.0.42i Q3)"
else
    fail "ACL revert must remove BOTH principals (opencode group + dev group) via numeric gids (0.0.42g S1)"
fi
# Comment-strip riders on all four legs (#458): the loop, the capture
# line and both log literals must count only in live lines.
if live_src "$LIB" | grep -qF 'UN_DEV_GID=$(id -g "$DEFAULT_USER"' &&
    live_src "$LIB" |
    grep -qF 'for _un_acl_pair in "opencode group:$UN_OC_GID" "dev group:$UN_DEV_GID"' &&
    live_src "$LIB" | grep -qF 'project revert PARTIALLY completed' &&
    live_src "$LIB" |
    grep -qF 'id unknown — its ACL entries left in place'; then
    pass "ACL revert: both gids captured, principal loop, loud per-principal skip + partial log (0.0.42f C2 + 0.0.42g S1 + 0.0.42h S1 + #218)"
else
    fail "ACL revert: principal loop + loud skip + partial-log branch required (0.0.42h S1, #218)"
fi

# --- 4c. revert-loop closing log honesty (#218) ----------------------------------
# The closing log used to claim "project ownership reverted + kit ACL
# entries removed" over rc-blind run_q ops — the deferred #211 c W1
# class sweep. The real loop + runner are driven through the
# per-command sudo stub above; every arm asserts the closing-log
# WORDING (the log() argument — the real log() is file-only, the stub
# echoes what the audit log would record) and, where a WARN exists,
# its CHANNEL: stderr is captured separately, so a WARN that migrates
# to stdout is caught (#243 a Q3; degraded wording #243 a X1).
_unarm_show() {
    # Red-arm diagnostics (#243 a Q4, families completed #243 b Q1,
    # window removed #243 c Q2): surface the line families the arms
    # actually assert — log:/WARN: records, PARTIALLY degradation,
    # Removed. closings, [DRY] echoes, skip echoes in both spellings
    # (Skipping gate / skipped/unknown id notes), and sudo-log lines.
    # No tail window: red arms with many sudo lines (system-path,
    # two-roots) must not push the asserted discriminator out of the
    # shown output. Pinned family-by-family below (#243 c S2).
    printf '%s' "$1" |
        grep -E 'log:|WARN:|PARTIALLY|Removed\.|\[DRY\]|Skipping|skipped|unknown|^sudo '
}
# _unarm_show family pin (#243 c S2): the helper never executes on a
# green run — it lives inside fail messages only — so without this
# pin, a dropped family regresses red-arm diagnostics invisibly. Every
# family line fed here must surface, in order, complete — and every
# regex alternative is isolated by at least one line that matches it
# ALONE (#243 d S1): dropping ANY alternative from the regex reds the
# identity compare (before d S1, `skipped` had no line and `PARTIALLY`
# was dominated by `log:` — both deletions kept the pin green).
_un_s2_in="log: project ownership reverted
WARN: could not fully remove
log: config dirs PARTIALLY removed
Removed.
  [DRY] sudo rm /run/opencode-permissions-kit
  Skipping system path: /var
    opencode group id unknown — hint
sudo chmod g-s /var
revert PARTIALLY completed (chmod g-s failed)
  skipped reverting ownership (not kit-owned)"
if [ "$(_unarm_show "$_un_s2_in")" = "$_un_s2_in" ]; then
    pass "_unarm_show surfaces every asserted family, no window (#243 c S2/Q2)"
else
    fail "_unarm_show surfaces every asserted family, no window (#243 c S2/Q2)"
fi
if printf '%s' "$LOOP_OUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj" &&
    ! printf '%s' "$LOOP_OUT" | grep -qF 'PARTIALLY' &&
    ! printf '%s' "$LOOP_OUT" | grep -qF 'WARN:' &&
    ! printf '%s' "$LOOP_OUT" | grep -qF 'revert FAILED'; then
    pass "revert all ok: full-success closing log, no partial/WARN noise (#218)"
else
    fail "revert all ok: full-success closing log required (out=$(_unarm_show "$LOOP_OUT")) (#218)"
fi
FOUT=$(_un_loop_out "find" false 60000 60002 60001) || true
if printf '%s' "$FOUT" | grep -qF "log: project revert PARTIALLY completed (find-chown failed): $WORK/fakeproj" &&
    printf '%s' "$FOUT" | grep -qF "WARN: could not fully revert $WORK/fakeproj (find-chown failed)" &&
    printf '%s' "$FOUT" | grep -qF "log: project revert FAILED for: $WORK/fakeproj (find-chown failed)" &&
    printf '%s' "$FOUT" | sed -n '/^--- stderr ---$/,/^--- sudo log ---$/p' | grep -qF 'WARN: could not fully revert' &&
    ! printf '%s' "$FOUT" | sed -n '1,/^--- stderr ---$/p' | grep -qF 'WARN:' &&
    ! printf '%s' "$FOUT" | grep -qF 'ownership reverted' &&
    ! printf '%s' "$FOUT" | grep -qF 'kit ACL entries removed:'; then
    pass "find-chown failure: degraded closing names the failed op, WARN stays on stderr, no false completion (#218, #243 a X1/Q3)"
else
    fail "find-chown failure arms (out=$(_unarm_show "$FOUT")) (#218, #243 a X1/Q3)"
fi
FOUT=$(_un_loop_out "setfacl" false 60000 60002 60001) || true
if printf '%s' "$FOUT" | grep -qF 'setfacl -x g:60002 failed' &&
    printf '%s' "$FOUT" | grep -qF 'setfacl -d -x g:60001 failed' &&
    ! printf '%s' "$FOUT" | grep -qF 'find-chown failed' &&
    ! printf '%s' "$FOUT" | grep -qF 'chmod g-s failed' &&
    ! printf '%s' "$FOUT" | grep -qF 'chmod -t failed' &&
    ! printf '%s' "$FOUT" | grep -qF 'kit ACL entries removed:'; then
    pass "setfacl failure: both principals' ops named, other ops not (#218)"
else
    fail "setfacl failure arms — names must discriminate (out=$(_unarm_show "$FOUT")) (#218)"
fi
FOUT=$(_un_loop_out "chmod" false 60000 60002 60001) || true
if printf '%s' "$FOUT" | grep -qF 'PARTIALLY completed (chmod g-s failed, chmod -t failed)' &&
    printf '%s' "$FOUT" | grep -qF 'chmod -t failed' &&
    printf '%s' "$FOUT" | grep -qF 'WARN: could not fully revert' &&
    ! printf '%s' "$FOUT" | grep -qF 'find-chown failed' &&
    ! printf '%s' "$FOUT" | grep -qF 'kit ACL entries removed:'; then
    pass "chmod g-s/-t failures: both named in degraded closing + WARN (#218, #821 U9)"
else
    fail "chmod g-s failure arms (out=$(_unarm_show "$FOUT")) (#218)"
fi
# Unknown opencode gid (0.0.42h S1 semantics, now in the unified
# partial mechanism): loud per-principal skip, dev-group removal still
# runs, closing degrades to PARTIALLY — but a skip is not a failure:
# no WARN, no FAILED log. The chown skip lands in the same list (uid
# and gid are captured together — an unknown gid skips the chown too).
# The manual-hint template is pinned too (#243 a Q1: docs describe it
# as a template with a <gid> placeholder — never as an exact call).
FOUT=$(_un_loop_out "" false 60000 "" 60001) || true
if printf '%s' "$FOUT" | grep -qF 'PARTIALLY completed (opencode user unknown (chown skipped), opencode group id unknown)' &&
    printf '%s' "$FOUT" | grep -qF 'opencode group id unknown — its ACL entries left in place' &&
    printf '%s' "$FOUT" | grep -qF 'remove manually: setfacl -R -x g:<gid> -d -x g:<gid>' &&
    printf '%s' "$FOUT" | grep -qF -- 'setfacl -R -x g:60001' &&
    ! printf '%s' "$FOUT" | grep -qF 'WARN:' &&
    ! printf '%s' "$FOUT" | grep -qF 'revert FAILED' &&
    ! printf '%s' "$FOUT" | grep -qF 'kit ACL entries removed:'; then
    pass "opencode gid unknown: loud skip + template hint + degraded closing, no failure WARN (#218, #243 a Q1)"
else
    fail "opencode gid unknown arms (out=$(_unarm_show "$FOUT")) (#218, #243 a Q1)"
fi
# Unknown uid: chown skipped loudly, ACL ops still run, degraded
# closing names the skip — same not-attempted-is-not-failed rule.
FOUT=$(_un_loop_out "" false "" 60002 60001) || true
if printf '%s' "$FOUT" | grep -qF 'PARTIALLY completed (opencode user unknown (chown skipped))' &&
    printf '%s' "$FOUT" | grep -qF 'chown manually if files are locked' &&
    printf '%s' "$FOUT" | grep -qF -- 'setfacl -R -x g:60002' &&
    ! printf '%s' "$FOUT" | grep -qF 'WARN:' &&
    ! printf '%s' "$FOUT" | grep -qF 'kit ACL entries removed:'; then
    pass "uid unknown: chown skip lands in degraded closing, ACL ops still run (#218)"
else
    fail "uid unknown arms (out=$(_unarm_show "$FOUT")) (#218)"
fi
# Dry run: [DRY] echoes and the success lines despite failing ops —
# the run_q convention since #211 b W1 (dry reports the intended
# outcome; nothing executes, so nothing can fail). Nothing executes =
# the sudo log stays EMPTY — pinned (#243 a Q5): a refactor that
# executes in dry mode while dropping rc observation would otherwise
# stay green.
FOUT=$(_un_loop_out "find setfacl chmod" true 60000 60002 60001) || true
if printf '%s' "$FOUT" | grep -qF '[DRY] sudo find' &&
    printf '%s' "$FOUT" | grep -qF "[DRY] sudo chmod -t $WORK/fakeproj" &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj" &&
    ! printf '%s' "$FOUT" | grep -qF 'PARTIALLY' &&
    ! printf '%s' "$FOUT" | grep -qF 'WARN:' &&
    ! printf '%s' "$FOUT" | sed -n '/^--- sudo log ---$/,$p' | grep -q '^sudo '; then
    pass "dry run: [DRY] echo + full-success closing, sudo log empty despite failing stub (#218, #243 a Q5)"
else
    fail "dry run arms (out=$(_unarm_show "$FOUT")) (#218, #243 a Q5)"
fi
# Per-root reset isolation (#243 a S3): two unscreened roots, find
# fails on the PRIMARY root only (the stub boundary-matches fakeproj,
# never fakeproj2) — root 2's closing must be full success with no
# root-1 causes. A reset moved out of the loop accumulates causes and
# turns root 2's line degraded → red.
mkdir -p "$WORK/fakeproj2"
FOUT=$(_un_loop_out "find" false 60000 60002 60001 "$WORK/fakeproj2") || true
if printf '%s' "$FOUT" | grep -qF "log: project revert PARTIALLY completed (find-chown failed): $WORK/fakeproj" &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj2" &&
    ! printf '%s' "$FOUT" | grep -qF "PARTIALLY completed (find-chown failed): $WORK/fakeproj2" &&
    printf '%s' "$FOUT" | grep -qF "sudo chmod g-s $WORK/fakeproj2"; then
    pass "two roots: root 1 degraded, root 2 closes clean — reset is per-root (#243 a S3)"
else
    fail "two-roots isolation arms (out=$(_unarm_show "$FOUT")) (#243 a S3)"
fi
# Malformed root forms never reach the root-run ops (#243 a X2): the
# reader-side gate mirrors the writer's project_path_sane arms —
# `//etc` (empty segment, bypasses the system-path blocklist
# lexically), `/var/.` (dot segment) and `.` (relative) are skipped
# loudly; the primary root is still processed normally. Op negatives
# cover every op verb (#243 d Q3): find, both setfacl spellings and
# both chmod ops (g-s, and -t since #821 U9).
# #665: a glob-bearing EXISTING root (the [ ! -d ] gate sits before
# the form gates — a nonexistent one would be eaten silently). The
# for-list in _un_loop_out word-splits the extra string; the quoted
# mkdir creates the literal name, and the unique stem keeps the
# for-list pathname expansion self-matching only.
mkdir -p "$WORK/opk665-gl*b"
FOUT=$(_un_loop_out "" false 60000 60002 60001 "//etc /var/. . $WORK/opk665-gl*b") || true
if printf '%s' "$FOUT" | grep -qF 'Skipping malformed project path (dot, empty segment, whitespace, or glob): //etc' &&
    printf '%s' "$FOUT" | grep -qF 'Skipping malformed project path (dot, empty segment, whitespace, or glob): /var/.' &&
    printf '%s' "$FOUT" | grep -qF "Skipping malformed project path (dot, empty segment, whitespace, or glob): $WORK/opk665-gl*b" &&
    printf '%s' "$FOUT" | grep -qF 'Skipping non-absolute project path: .' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo find //etc' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -x g:60002 //etc' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -d -x g:60002 //etc' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod g-s //etc' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod -t //etc' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo find /var/.' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod g-s /var/.' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod -t /var/.' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo find . !' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod g-s .' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod -t .' &&
    ! printf '%s' "$FOUT" | grep -qF "sudo find $WORK/opk665-gl*b" &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj"; then
    pass "malformed roots (//etc, /var/., ., glob) skipped loudly, no root ops on them (#243 a X2; #665)"
else
    fail "malformed-root screening arms (out=$(_unarm_show "$FOUT")) (#243 a X2/#665)"
fi
# Whitespace arm (#418 a A2 — the #247 mirror-or-scope resolution): a
# spaced line naming an EXISTING directory used to pass every gate in
# this loop (the #243 a X2 scope-out) and reach the root-run revert
# ops while the docs claimed loud skips; the arm is mirrored now
# (writer + update-core + config.sh refresh parity — the comment at
# the case arm carries the full history). The spaced root must EXIST:
# the [ ! -d ] gate sits before the form gates and would silently eat
# a nonexistent one (the same ordering the files.md sentence names).
mkdir -p "$WORK/has space"
printf '%s\n/etc\n%s\n' "$WORK/fakeproj" "$WORK/has space" >"$WORK/unloop-ws.conf"
: >"$WORK/unloop-ws-sudo.log"
(
    DRY_RUN=false
    _un_partial=""
    _un_revert_failed=0
    UN_OC_UID=60000
    UN_OC_GID=60002
    UN_DEV_GROUP=devgroup
    UN_DEV_GID=60001
    DEFAULT_USER=devuser
    OPENCODE_USER=untest-agent
    un_opencode_user_gate
    sudo() {
        printf 'sudo %s\n' "$*" >>"$WORK/unloop-ws-sudo.log"
        return 0
    }
    log() { echo "log: $*"; }
    UNINSTALL_PROJECTS_CONF="$WORK/unloop-ws.conf"
    un_projects_revert
) >"$WORK/unloop-ws.log" 2>&1 || true
FOUT=$(cat "$WORK/unloop-ws.log")
if printf '%s' "$FOUT" | grep -qF "Skipping malformed project path (dot, empty segment, whitespace, or glob): $WORK/has space" &&
    ! grep -qF "sudo find $WORK/has space" "$WORK/unloop-ws-sudo.log" &&
    ! grep -qF "sudo setfacl -R -x g:60002 $WORK/has space" "$WORK/unloop-ws-sudo.log" &&
    ! grep -qF "sudo chmod g-s $WORK/has space" "$WORK/unloop-ws-sudo.log" &&
    ! grep -qF "sudo chmod -t $WORK/has space" "$WORK/unloop-ws-sudo.log" &&
    printf '%s' "$FOUT" | grep -qF 'Skipping system path: /etc' &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj"; then
    pass "spaced existing root skipped loudly, no revert ops on it (#418 a A2)"
else
    fail "whitespace screening arm (out=$(_unarm_show "$FOUT")) (#418 a A2)"
fi
# _un_exist_roots <root...> — host-existence-filtered feed set (#243
# c Q3): each feed form passes when its once-stripped form is an
# existing directory (the loop's [ ! -d ] gate would silently skip a
# nonexistent root and defang the arm — so only dirs that can actually
# be skipped are fed). One helper for both arms, and pinned below:
# deleting the filter reds the pin HOST-INDEPENDENTLY (#243 d S2 —
# before, the red condition existed only on hosts missing a fed dir).
_un_exist_roots() {
    _un_er_out=""
    for _un_er in "$@"; do
        [ -d "${_un_er%/}" ] && _un_er_out="${_un_er_out:+$_un_er_out }$_un_er"
    done
    printf '%s' "$_un_er_out"
}
if [ "$(_un_exist_roots "$WORK" /opk-243d-nonexistent-root)" = "$WORK" ]; then
    pass "existence filter feeds only host dirs, deletion-red host-independent (#243 c Q3, d S2)"
else
    fail "existence filter feeds only host dirs, deletion-red host-independent (#243 c Q3, d S2)"
fi
# System-path blocklist, behaviorally (#243 b X1): extra roots the
# writer refuses must be screened loudly and no root op may touch
# them, while the primary root — under the sanctioned /tmp scratch —
# still processes (the pinned divergence). Only host-existent dirs
# feed the driver (#243 c Q3): [ ! -d ] runs BEFORE the blocklist and
# would skip a nonexistent path silently, defanging the arm — and
# /srv, /media are not FHS-mandatory — so the fed set is built by
# existence and every assertion names only fed roots (the pass line
# discloses the fed set; a missing dir degrades coverage, never
# truth). Op negatives cover find, setfacl and chmod (#243 d Q3).
_un_sysroots=$(_un_exist_roots /var /home /opt /srv /media /mnt)
FOUT=$(_un_loop_out "" false 60000 60002 60001 "$_un_sysroots") || true
_un_sys_ok=1
for _un_sys in $_un_sysroots; do
    printf '%s' "$FOUT" | grep -qF "Skipping system path: $_un_sys" || _un_sys_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo find $_un_sys " && _un_sys_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo setfacl -R -x g:60002 $_un_sys" && _un_sys_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo chmod g-s $_un_sys" && _un_sys_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo chmod -t $_un_sys" && _un_sys_ok=0
done
printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj" ||
    _un_sys_ok=0
if [ "$_un_sys_ok" -eq 1 ]; then
    pass "system-path roots (${_un_sysroots:-none fed}) screened, no root ops, primary root processes (#243 b X1, c Q3)"
else
    fail "system-path blocklist arms (out=$(_unarm_show "$FOUT")) (#243 b X1, c Q3)"
fi
# Trailing-slash normalization, behaviorally (#243 c X1): the bare
# arms' /-suffix spellings must be screened after the writer-parity
# strip — /var/ and /home/ normalize onto the bare arms the case
# refuses (pre-fix they passed gate + blocklist lexically while the
# writer refuses the stripped form, sh/path-sane.sh `_pp="${1%/}"`). The
# same arm pins the two hazards the strip could itself create:
# /var// must stay the DOT GATE's catch (a strip placed before the
# gate would turn it into /var/ and open the blocklist hole back
# up), and / must normalize onto the blocklist's `/` arm, never to
# an empty operand. Find negatives are ANCHORED with the op line's
# ` !` continuation (#243 d Q4: the old unanchored `sudo find /var/`
# over-matched any longer /var-prefixed operand) and cover both the
# normalized leak (`sudo find /var !`) and the raw one (strip
# deleted, `sudo find /var/ !`); setfacl/chmod negatives per d Q3,
# line-end anchored (#243 e S5: the root is their LAST operand, so a
# `$` binds each negative to its own spelling — the unanchored forms
# also matched the same-arm /var// op lines and misattributed the
# failure to the trailing-slash arm instead of the dot gate).
_un_tsroots=$(_un_exist_roots /var/ /home/)
FOUT=$(_un_loop_out "" false 60000 60002 60001 "$_un_tsroots / /var//") || true
_un_ts_ok=1
for _un_ts in $_un_tsroots; do
    printf '%s' "$FOUT" | grep -qF "Skipping system path: ${_un_ts%/}" || _un_ts_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo find ${_un_ts%/} !" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo find ${_un_ts%/}/ !" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo setfacl -R -x g:60002 ${_un_ts%/}\$" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo setfacl -R -x g:60002 ${_un_ts%/}/\$" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo chmod g-s ${_un_ts%/}\$" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo chmod g-s ${_un_ts%/}/\$" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo chmod -t ${_un_ts%/}\$" && _un_ts_ok=0
    printf '%s' "$FOUT" | grep -q "sudo chmod -t ${_un_ts%/}/\$" && _un_ts_ok=0
done
printf '%s' "$FOUT" | grep -q 'Skipping system path: /$' || _un_ts_ok=0
printf '%s' "$FOUT" | grep -qE 'Reverting kit ownership in: *$' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -qF 'sudo find / !' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -qF 'Skipping malformed project path (dot, empty segment, whitespace, or glob): /var//' || _un_ts_ok=0
printf '%s' "$FOUT" | grep -qF 'sudo find /var// !' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -q 'sudo setfacl -R -x g:60002 /var//$' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -q 'sudo chmod g-s /var//$' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -q 'sudo chmod -t /var//$' && _un_ts_ok=0
printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj" ||
    _un_ts_ok=0
if [ "$_un_ts_ok" -eq 1 ]; then
    pass "trailing-slash spellings (${_un_tsroots:-none fed} / //) screened; // stays the dot gate's catch (#243 c X1)"
else
    fail "trailing-slash normalization arms (out=$(_unarm_show "$FOUT")) (#243 c X1)"
fi
# Agent-home refusal, behaviorally (#243 c Q1, both spellings #243
# d X2): the driver pins OPENCODE_USER=untest-agent, so the fed
# roots /home/untest-agent (raw) AND /home/untest-agent/ (trailing
# slash — the once-stripped comparator's case, unpinned before d
# X2) hit the mirrored writer refusal — the check is lexical and
# before the [ -d ] gate, so no host dir is needed; no root op may
# touch either form (op negatives incl. both setfacl spellings, d
# Q3). The skip echo prints the RAW root, so each form's echo is
# asserted verbatim — the raw assertion is END-ANCHORED (#243 e S2):
# the raw pattern is a strict prefix of the trailing-slash echo, so
# an unanchored grep is satisfied by either line and cannot red on a
# raw-echo-only omission.
FOUT=$(_un_loop_out "" false 60000 60002 60001 "/home/untest-agent /home/untest-agent/") || true
if printf '%s' "$FOUT" | grep -q 'Skipping agent home (never a project root): /home/untest-agent$' &&
    printf '%s' "$FOUT" | grep -qF 'Skipping agent home (never a project root): /home/untest-agent/' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo find /home/untest-agent' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -x g:60002 /home/untest-agent' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -d -x g:60002 /home/untest-agent' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod g-s /home/untest-agent' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod -t /home/untest-agent' &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj"; then
    pass "agent home refused lexically before [ -d ] (raw + trailing slash), no root ops, primary root processes (#243 c Q1, d X2)"
else
    fail "agent-home refusal arms (out=$(_unarm_show "$FOUT")) (#243 c Q1, d X2)"
fi
# Corrupted-conf chain (#243 e X1): OPENCODE_USER arrives carrying a
# trailing slash (hand-edited install.conf) — the shape gate must
# normalize it to 'opencode' BEFORE the loop, so BOTH /home/opencode
# spellings hit the agent-home refusal and no root op runs. Without
# the gate the single stripped compare misses the trailing-slash
# spelling (the compare TARGET itself carries the slash) and the
# root-run revert ops run over the agent home — the SKIP→OPS flip
# review e probed old-vs-new. Host-independent: the refusal is
# lexical, before the [ -d ] gate. BOUND (#807 w2): the /home/opencode
# spellings below are the assertion's SUBJECTS — the shipped refusal
# keys on the canonical agent-home literal (/home/<agent> + its
# trailing-slash form); a fictional prefix would test a different
# compare target, so the rows stay on the real spelling.
FOUT=$(_un_loop_out "" false 60000 60002 60001 "/home/opencode /home/opencode/" "opencode/") || true
if printf '%s' "$FOUT" | grep -qF 'WARN: invalid OPENCODE_USER value in install.conf' &&
    printf '%s' "$FOUT" | grep -q 'Skipping agent home (never a project root): /home/opencode$' &&
    printf '%s' "$FOUT" | grep -qF 'Skipping agent home (never a project root): /home/opencode/' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo find /home/opencode' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -x g:60002 /home/opencode' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo setfacl -R -d -x g:60002 /home/opencode' &&
    ! printf '%s' "$FOUT" | grep -qF 'sudo chmod g-s /home/opencode' &&
    printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj"; then
    pass "corrupted OPENCODE_USER gated back to canonical, agent home refused, no root ops (#243 e X1)"
else
    fail "corrupted-conf agent-home arms (out=$(_unarm_show "$FOUT")) (#243 e X1)"
fi
# Kit-surface refusal (#965, the writer's blacklist mirrored): the dev-home
# base resolves through getent on DEFAULT_USER with the $HOME fallback —
# the driver pins DEFAULT_USER to the fictional never-in-passwd name, so
# the fallback takes over deterministically and the fed roots (runtime
# $HOME spellings, no host literal) hit the refusal. Lexical, before the
# [ -d ] gate; no root op may touch either spelling; the primary root
# still processes. Both surfaces share ONE driver call (the loop screens
# per root); the .ddev and openchamber names ride the same case loop and
# are covered by the writer/reader set tripwire in test-project-paths.
_un965_roots="$HOME/.opencode $HOME/.config/opencode"
FOUT=$(_un_loop_out "" false 60000 60002 60001 "$_un965_roots" "" untest-dev) || true
_un965_ok=1
for _un965_r in $_un965_roots; do
    printf '%s' "$FOUT" | grep -qF "Skipping the kit's own surface (never a project root): $_un965_r" || _un965_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo find $_un965_r" && _un965_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo setfacl -R -x g:60002 $_un965_r" && _un965_ok=0
    printf '%s' "$FOUT" | grep -qF "sudo chmod g-s $_un965_r" && _un965_ok=0
done
printf '%s' "$FOUT" | grep -qF "log: project ownership reverted + kit ACL entries removed: $WORK/fakeproj" ||
    _un965_ok=0
if [ "$_un965_ok" -eq 1 ]; then
    pass "kit surfaces refused lexically before [ -d ], no root ops, primary root processes (#965)"
else
    fail "kit-surface refusal arms (out=$(_unarm_show "$FOUT")) (#965)"
fi

# --- 4d. config-dirs + openchamber closing-log honesty (#243 a S1/S2) -------------
# The config-dirs section used to run rc-blind `run` rm ops into an
# unconditional "Removed." + success log — the same c W1 class, the
# site the snapshot-a class sweep surfaced. The section is extracted
# and driven REAL (real un_rc_q + real section text) through a
# per-command sudo stub; <fail-spec> entries are "name:substring"
# pairs — fail when the command's first word is <name> AND the full
# command contains <substring> (space-free paths make word-splitting
# safe). The openchamber guard probes (test/grep) can pass while the
# rm fails — exactly the discrimination S2 needs.
# #396 payoff: the section is un_config_dirs_remove now — sourced and
# called below; the extraction pin became this def+content check.
# Comment-strip riders (#458): commented-out section content must not
# satisfy the pin.
if command -v un_config_dirs_remove >/dev/null &&
    live_src "$LIB" | grep -qF 'un_rc_q "rm /etc/opencode-permissions-kit"' &&
    live_src "$LIB" |
    grep -qF 'openchamber policy pin removal FAILED'; then
    pass "config-dirs section present + rc-observing (#243 a S1/S2)"
else
    fail "config-dirs section content/rc observation (#243 a S1/S2)"
fi
_un_cfg_out() {
    _unc_fail="$1"
    _unc_dry="$2"
    # #681 sysctl gate mode: kit (default — the stub answers the content
    # probes with the kit's exact one-line file, so the rm arm runs as
    # it did before the gate), foreign (a divergent file at the name),
    # absent (no file at all), unreadable (present but the cat dies —
    # the shipped 2>/dev/null failure path: empty capture must gate the
    # rm OFF, never crash or partial).
    _unc_sysctl="${3:-kit}"
    # #924 U5 openchamber gate mode: kit (default — the exact one-liner
    # the kit writes, byte-equality holds), extended (the kit substring
    # PLUS admin keys — the U5 discriminator: the old substring grep
    # deleted this whole file), foreign (a wholly different pin),
    # absent (no file at all).
    _unc_oc="${4:-kit}"
    : >"$WORK/uncfg-sudo.log"
    : >"$WORK/uncfg-out.log"
    : >"$WORK/uncfg-err.log"
    (
        DRY_RUN="$_unc_dry"
        # Stale pre-state (#243 b S2): on a real run the project loop
        # executes BEFORE this section and leaves its partial state
        # behind — the section's OWN reset must clear it. Planting a
        # dirty pre-state (instead of the former clean pre-init, which
        # masked a deleted reset) makes every cfg arm discriminate:
        # without the shipped reset the stale cause leaks into the
        # closing and the all-ok/dry arms go red.
        _un_partial="find-chown failed (stale from the project loop)"
        _un_revert_failed=1
        sudo() {
            printf 'sudo %s\n' "$*" >>"$WORK/uncfg-sudo.log"
            # #681 sysctl probes: answer from the mode, never the real
            # host /etc — the harness stays hermetic.
            case "$*" in
                'test -f /etc/sysctl.d/99-ddev-rootless.conf' | 'test -e /etc/sysctl.d/99-ddev-rootless.conf')
                    if [ "$_unc_sysctl" = absent ]; then
                        return 1
                    fi
                    ;;
                'cat /etc/sysctl.d/99-ddev-rootless.conf')
                    if [ "$_unc_sysctl" = kit ]; then
                        printf '%s\n' 'net.ipv4.ip_unprivileged_port_start=80'
                    elif [ "$_unc_sysctl" = unreadable ]; then
                        return 1
                    fi
                    ;;
                # #924 U5 openchamber probes: same hermetic discipline —
                # the byte-equality compare must read the MODE's content,
                # never the host's live /etc/openchamber.
                'test -f /etc/openchamber/policy.json' | 'test -e /etc/openchamber/policy.json')
                    if [ "$_unc_oc" = absent ]; then
                        return 1
                    fi
                    ;;
                'cat /etc/openchamber/policy.json')
                    case "$_unc_oc" in
                        kit) printf '%s\n' '{ "opencodeBinary": "/usr/local/bin/opencode" }' ;;
                        extended) printf '%s\n' '{ "opencodeBinary": "/usr/local/bin/opencode", "adminExtra": true }' ;;
                        foreign) printf '%s\n' '{ "opencodeBinary": "/usr/bin/foreign-oc" }' ;;
                        absent) return 1 ;;
                    esac
                    ;;
            esac
            for _unc_s in $_unc_fail; do
                if [ "$1" = "${_unc_s%%:*}" ]; then
                    case "$*" in
                        *"${_unc_s#*:}"*) return 1 ;;
                    esac
                fi
            done
            return 0
        }
        log() { echo "log: $*"; }
        un_config_dirs_remove
    ) >"$WORK/uncfg-out.log" 2>"$WORK/uncfg-err.log"
    echo "--- stdout ---"
    cat "$WORK/uncfg-out.log"
    echo "--- stderr ---"
    cat "$WORK/uncfg-err.log"
    echo "--- sudo log ---"
    cat "$WORK/uncfg-sudo.log"
}
COUT=$(_un_cfg_out "" false) || true
if printf '%s' "$COUT" | grep -qF 'Removed.' &&
    printf '%s' "$COUT" | grep -qF 'log: config dirs + runtime artifacts removed (/etc/opencode-permissions-kit, /run/opencode-permissions-kit, 99-ddev-rootless.conf)' &&
    printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin removed (kit-owned content only)' &&
    ! printf '%s' "$COUT" | grep -qF 'WARN:' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY' &&
    ! printf '%s' "$COUT" | grep -qF 'stale from the project loop'; then
    pass "config-dirs all ok: Removed. + success logs, stale pre-state cleared, no partial/WARN noise (#243 a S1/S2, b S2)"
else
    fail "config-dirs all-ok arms (out=$(_unarm_show "$COUT")) (#243 a S1/S2, b S2)"
fi
# Openchamber pin rm fails (S2): its success log must NOT fire; the
# failure WARNs on stderr (channel pinned) and lands in the section's
# partial list, degrading the section closing.
COUT=$(_un_cfg_out "rm:/etc/openchamber/policy.json" false) || true
if printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin removal FAILED (rm)' &&
    printf '%s' "$COUT" | grep -qF 'log: config dirs + runtime artifacts PARTIALLY removed (openchamber policy pin rm failed)' &&
    printf '%s' "$COUT" | sed -n '/^--- stderr ---$/,/^--- sudo log ---$/p' | grep -qF 'WARN: could not remove the openchamber policy pin (rm failed)' &&
    printf '%s' "$COUT" | sed -n '/^--- stderr ---$/,/^--- sudo log ---$/p' | grep -qF 'WARN: could not fully remove config dirs + runtime artifacts (openchamber policy pin rm failed)' &&
    ! printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin removed' &&
    ! printf '%s' "$COUT" | grep -qF 'artifacts removed ('; then
    pass "openchamber rm failure: FAILED log + both WARNs on stderr, section closing degrades (#243 a S2, b Q2)"
else
    fail "openchamber rm failure arms (out=$(_unarm_show "$COUT")) (#243 a S2, b Q2)"
fi
# Two section rms fail (S1): both named in the degraded closing, in
# section order; the surviving openchamber pin still logs its success.
COUT=$(_un_cfg_out "rm:99-ddev-rootless.conf rm:/etc/opencode-permissions-kit" false) || true
if printf '%s' "$COUT" | grep -qF 'log: config dirs + runtime artifacts PARTIALLY removed (rm 99-ddev-rootless.conf failed, rm /etc/opencode-permissions-kit failed)' &&
    printf '%s' "$COUT" | grep -qF 'WARN: could not fully remove config dirs + runtime artifacts' &&
    printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin removed (kit-owned content only)' &&
    ! printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "section rm failures: both named in degraded closing + WARN, no false Removed. (#243 a S1)"
else
    fail "section rm failure arms (out=$(_unarm_show "$COUT")) (#243 a S1)"
fi
# Dry run: [DRY] echoes and the success lines despite the failing
# stub — the run_q convention (#211 b W1). The guard probes
# (test/grep/cat) legitimately execute as reads; no rm ever runs.
COUT=$(_un_cfg_out "rm:/etc/opencode-permissions-kit" true) || true
if printf '%s' "$COUT" | grep -qF '[DRY] sudo rm -rf /run/opencode-permissions-kit' &&
    printf '%s' "$COUT" | grep -qF '[DRY] sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf' &&
    printf '%s' "$COUT" | grep -qF '[DRY] sudo rm -f /etc/openchamber/policy.json' &&
    printf '%s' "$COUT" | grep -qF 'Removed.' &&
    printf '%s' "$COUT" | grep -qF 'log: config dirs + runtime artifacts removed' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY'; then
    pass "config-dirs dry: [DRY] echoes + success lines, no partial noise (#243 a S1)"
else
    fail "config-dirs dry arms (out=$(_unarm_show "$COUT")) (#243 a S1)"
fi
# #681 site 3: the sysctl rm is content-gated now. Kit mode (the
# default above) proves the gate still lets the kit's own file go; the
# kit leg is the sudo-log row — plus the A2 closing leg: the success
# enumeration names the file only when it went (#746 a A2).
COUT=$(_un_cfg_out "" false kit) || true
if printf '%s' "$COUT" | sed -n '/^--- sudo log ---$/,$p' |
    grep -qF 'sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf' &&
    printf '%s' "$COUT" |
    grep -qF 'log: config dirs + runtime artifacts removed (/etc/opencode-permissions-kit, /run/opencode-permissions-kit, 99-ddev-rootless.conf)'; then
    pass "sysctl gate: byte-equal kit file is removed + enumerated (#681 site 3, #746 a A2)"
else
    fail "sysctl gate: kit-file rm never executed or mis-enumerated (out=$(_unarm_show "$COUT")) (#681 site 3, #746 a A2)"
fi
# Foreign content at the ddev-flavored name: named, left untouched, no
# rm — the section closing stays green (the skip adds no partial), and
# the enumeration does NOT claim the kept file (#746 a A2) while the
# keep itself lands in the log.
COUT=$(_un_cfg_out "" false foreign) || true
if printf '%s' "$COUT" | grep -qF '/etc/sysctl.d/99-ddev-rootless.conf is not kit-owned — left untouched.' &&
    ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf' &&
    printf '%s' "$COUT" | grep -qF 'log: sysctl drop-in kept: not kit-owned at /etc/sysctl.d/99-ddev-rootless.conf' &&
    printf '%s' "$COUT" |
    grep -qF 'log: config dirs + runtime artifacts removed (/etc/opencode-permissions-kit, /run/opencode-permissions-kit)' &&
    ! printf '%s' "$COUT" | grep -qF 'artifacts removed (/etc/opencode-permissions-kit, /run/opencode-permissions-kit, 99-ddev-rootless.conf)' &&
    printf '%s' "$COUT" | grep -qF 'Removed.' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY' &&
    ! printf '%s' "$COUT" | grep -qF 'WARN:'; then
    pass "sysctl gate: foreign content left untouched, honest enumeration, section stays green (#681 site 3, #746 a A2/A4)"
else
    fail "sysctl gate foreign arms (out=$(_unarm_show "$COUT")) (#681 site 3, #746 a A2/A4)"
fi
# Absent file: quiet — no rm, no not-kit-owned line, no partial noise;
# the enumeration also omits the name (nothing was there to remove).
COUT=$(_un_cfg_out "" false absent) || true
if ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf' &&
    ! printf '%s' "$COUT" | grep -qF 'not kit-owned' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY' &&
    printf '%s' "$COUT" |
    grep -qF 'log: config dirs + runtime artifacts removed (/etc/opencode-permissions-kit, /run/opencode-permissions-kit)' &&
    printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "sysctl gate: absent file is quiet, enumeration omits the name (#681 site 3, #746 a A2)"
else
    fail "sysctl gate absent arms (out=$(_unarm_show "$COUT")) (#681 site 3, #746 a A2)"
fi
# Unreadable file (L1: the shipped 2>/dev/null failure path executes):
# the cat dies, the capture is empty, the gate must treat it as not
# kit-owned — skip message, no rm, honest enumeration, closing green.
COUT=$(_un_cfg_out "" false unreadable) || true
if printf '%s' "$COUT" | grep -qF '/etc/sysctl.d/99-ddev-rootless.conf is not kit-owned — left untouched.' &&
    ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/sysctl.d/99-ddev-rootless.conf' &&
    ! printf '%s' "$COUT" | grep -qF '99-ddev-rootless.conf)' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY' &&
    printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "sysctl gate: unreadable file fails safe — no rm, no crash (#681 site 3, #746 a A2/A4)"
else
    fail "sysctl gate unreadable arms (out=$(_unarm_show "$COUT")) (#681 site 3, #746 a A2/A4)"
fi
# #924 U5: the openchamber removal gate is byte-equality (the update
# twin's update_redeploy_openchamber gate) — the former substring grep
# matched an admin-EXTENDED policy (kit substring + admin keys) and
# deleted the admin's additions whole, contradicting the section's own
# "any other content is admin-owned and stays" comment. Extended mode is
# THE discriminator: the content contains the kit substring, so the old
# gate removed it; byte-equality keeps it.
COUT=$(_un_cfg_out "" false kit extended) || true
if printf '%s' "$COUT" | grep -qF '/etc/openchamber/policy.json is not kit-owned — left untouched.' &&
    ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/openchamber/policy.json' &&
    printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin kept: not kit-owned at /etc/openchamber/policy.json' &&
    ! printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin removed' &&
    printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "openchamber gate: an admin-EXTENDED policy is kept whole — byte-equality, not substring (#924 U5)"
else
    fail "openchamber gate extended arms (out=$(_unarm_show "$COUT")) (#924 U5)"
fi
# A wholly foreign pin (a different binary pinned): kept, named, no rm.
COUT=$(_un_cfg_out "" false kit foreign) || true
if printf '%s' "$COUT" | grep -qF '/etc/openchamber/policy.json is not kit-owned — left untouched.' &&
    ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/openchamber/policy.json' &&
    printf '%s' "$COUT" | grep -qF 'log: openchamber policy pin kept: not kit-owned at /etc/openchamber/policy.json' &&
    printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "openchamber gate: foreign pin kept, no rm (#924 U5)"
else
    fail "openchamber gate foreign arms (out=$(_unarm_show "$COUT")) (#924 U5)"
fi
# Absent policy.json — the most common real state, hermetically driven
# since #941 a B2: quiet — no rm, no not-kit-owned line, no partial
# noise, the section closing stays green.
COUT=$(_un_cfg_out "" false kit absent) || true
if ! printf '%s' "$COUT" | grep -qF 'sudo rm -f /etc/openchamber/policy.json' &&
    ! printf '%s' "$COUT" | grep -qF 'not kit-owned' &&
    ! printf '%s' "$COUT" | grep -qF 'PARTIALLY' &&
    printf '%s' "$COUT" | grep -qF 'Removed.'; then
    pass "openchamber gate: absent file is a quiet no-op (#941 a B2)"
else
    fail "openchamber gate absent arms (out=$(_unarm_show "$COUT")) (#941 a B2)"
fi
# Extended + DRY: no [DRY] rm line for the kept pin — a dry run must not
# announce a removal the gate refuses.
COUT=$(_un_cfg_out "" true kit extended) || true
if ! printf '%s' "$COUT" | grep -qF '[DRY] sudo rm -f /etc/openchamber/policy.json' &&
    printf '%s' "$COUT" | grep -qF '/etc/openchamber/policy.json is not kit-owned — left untouched.' &&
    printf '%s' "$COUT" | grep -qF '[DRY] sudo rm -rf /run/opencode-permissions-kit'; then
    pass "openchamber gate: extended policy is not dry-announced for removal either (#924 U5)"
else
    fail "openchamber gate extended-dry arms (out=$(_unarm_show "$COUT")) (#924 U5)"
fi

# --- prompt_yn: answer semantics + shape (issue #187 A/B) -----------------------
# Extract-and-run under a real pty (script(1), like test-browser-bridge):
# prompt_yn hard-exits without a terminal (by design), so the setsid
# pattern of test-ui.sh cannot drive it. Unknown input must fall back
# to the DEFAULT — the 0.0.44a V17 sweep fixed ui.sh's ui_confirm but
# missed this standalone sibling; mixed-case answers are honored; the
# prompt renders the shared marker-less shape.
# #396 payoff: prompt_yn is sourced from the lib (PY_SRC below) — the
# pty driver calls the real function; the [y/n] arms are pinned by the
# py_pin legs. The [?] marker sweep covers BOTH files now (prompt_yn
# lives in the lib; the entry must stay marker-free too). The positive
# leg carries a comment-strip rider (#458); the two [?] absence legs
# stay un-ridden by design.
if live_src "$LIB" | grep -qF 'n | no)' &&
    ! grep -qF '[?]' "$LIB" && ! grep -qF '[?]' "$UNINSTALL"; then
    pass "prompt_yn in the lib with n|no arm, no [?] marker anywhere"
else
    fail "prompt_yn arms / [?] marker sweep (lib+entry)"
fi
cat >"$WORK/py-driver.sh" <<'PYEOF'
#!/bin/sh
# $1 = default; prints prompt_yn's answer on stdout
RED='' NC='' YES=false
trace() { :; }
# canonical mode is load-bearing for the EOF legs (#838 a D1): script(1)
# copies the INVOKING terminal's termios to the pty, so a raw-mode parent
# would deliver \004 as a literal byte (unknown input -> default) and
# false-red the y-default pin. Force the canonical discipline the pins
# assume; a missing stty degrades to the previous ambient behavior.
stty icanon 2>/dev/null || :
. "${PY_SRC:?}"
prompt_yn "Delete audit log too?" "${1:?}"
PYEOF
py_ask() { # <typed-line> <default> -> last pty line (prompt + answer)
    printf '%s\n' "$1" | PY_SRC="$LIB" \
        script -qec "sh '$WORK/py-driver.sh' '$2'" /dev/null 2>/dev/null |
        tr -d '\r' | tail -1
}
py_pin() { # <desc> <typed> <default> <expected answer y|n>
    _pyline=$(py_ask "$2" "$3")
    case "$_pyline" in
        *" $4") pass "$1" ;;
        *) fail "$1 (got: $_pyline)" ;;
    esac
}
py_pin "prompt_yn: unknown input falls back to a y default (issue #187 A)" j y y
py_pin "prompt_yn: unknown input falls back to an n default (issue #187 A)" j n n
py_pin "prompt_yn: mixed-case Yes accepted under an n default (issue #187 C class)" Yes n y
py_pin "prompt_yn: mixed-case No declines under a y default (issue #187 C class)" No y n
py_pin "prompt_yn: padded ' y' accepted under an n default (#189 a W2 — pins the pre-existing trim)" " y" n y
py_pin "prompt_yn: trailing-space 'no ' declines under a y default (#189 a W2)" "no " y n
py_pin "prompt_yn: Enter accepts the y default (regression guard)" "" y y
# #822 U8: EOF (Ctrl-D) is never a consent. The old read pipeline
# resolved a FAILED read's empty answer to the DEFAULT — at the
# y-default destructive sites (the pointer revert, the audit-log
# deletion) one ^D answered yes (V1 probed on a real pty). The fix
# resolves a failed read to "n"; Enter still takes the default (the
# regression-guard leg above stays green). One ^D byte per pty
# session: post-fix the EOF arm answers after the FIRST failed read
# (the old shape consumed a second stdin read before resolving).
py_eof_ask() { # <default> -> last NON-EMPTY pty line
    # EOF leaves nothing echoed on the prompt line, so the answer is
    # its own line — take the last non-empty line, match it exactly.
    printf '\004' | PY_SRC="$LIB" \
        script -qec "sh '$WORK/py-driver.sh' '$1'" /dev/null 2>/dev/null |
        tr -d '\r' | grep -a . | tail -1
}
py_eof_pin() { # <desc> <default> <expected answer y|n>
    _pyline=$(py_eof_ask "$2")
    case "$_pyline" in
        "$3") pass "$1" ;;
        *) fail "$1 (got: $_pyline)" ;;
    esac
}
py_eof_pin "prompt_yn: EOF declines under a y default — never consent (#822 U8)" y n
py_eof_pin "prompt_yn: EOF declines under an n default (control, #822 U8)" n n
# #818 e U1: the CRLF strip — a behavioral pty leg cannot construct
# the shape under this harness's DEFAULT termios (icrnl translates \r
# before the read ever sees it; the realistic triggers are icrnl-off
# terminals and the tty-EOF-then-fallback race). Not a law of ptys
# (#818 f T1): a py-driver that disables icrnl (stty -icrnl on the
# slave) would deliver literal n\r hermetically — a stronger pin left
# unbuilt; the source-shape pin below plus the pty answer legs hold
# the line meanwhile.
check_live "prompt_yn: the answer processing strips carriage returns (#818 e U1)" \
    "$LIB" -qF "tr '[:upper:]' '[:lower:]' | tr -d '\\r'"
# Shape (issue #187 B): two-space indent, no [?] marker, capital default.
_pyline=$(py_ask "" n)
if printf '%s' "$_pyline" | grep -qF '  Delete audit log too? [y/N] ' &&
    ! printf '%s' "$_pyline" | grep -qF '[?]'; then
    pass "prompt_yn shape: '  <question> [y/N] ' — no marker (issue #187 B)"
else
    fail "prompt_yn shape: '  <question> [y/N] ' — no marker (got: $_pyline)"
fi

# --- F27: bridge removal honesty (#211 a F27) ---------------------------------------
# The silent noop stub + unconditional echo claimed a removal that never
# ran when the helper was missing. Extract the real consent block and
# drive both arms with a stubbed browser_bridge_remove + auto-yes prompt.
# Retargeted extraction, deliberately kept (review-concept.md, "Review
# focus: shipped code first, pins at a floor"): the obstacle WAS the
# marker GUARD's hardcoded /etc/wsl.conf grep — since #968 W12 the guard
# routes through the OPK_WSL_CONF-driveable probes, so a whole-section
# sourcing drive is feasible now; that conversion stays recorded pin
# polish, not owed here. The standalone block with stubbed helpers stays
# hermetic as-is. Its declined arm still greps
# the host's /etc/wsl.conf, silenced — assertions are substring-based and
# survive marker-carrying hosts. Anchors moved with the section into
# un_wsl_bridge_remove (end anchor one level deeper now); over-capture
# after future indent drift stays syntactically consumable — the
# block-identity upgrade rides the same polish order.
_f27_block="$(sed -n "/Remove the kit's wsl.conf bridge block/,/^            fi$/p" \
    "$LIB")"
if [ -n "$_f27_block" ] && printf '%s' "$_f27_block" | grep -q 'browser_bridge_remove'; then
    pass "bridge removal block extractable (#211 a F27)"
    _f27_run() {
        (
            prompt_yn() { printf 'y'; }
            log() { echo "log: $*"; }
            # #211 b W14: the extract spans the declined-consent arm's
            # live `sudo rm -rf` — stub sudo so no future drive can
            # execute it for real on a kit-managed host.
            sudo() {
                echo "sudo: $*"
                return 0
            }
            browser_bridge_remove() {
                [ "$F27MODE" = ok ] && return 0
                return 1
            }
            eval "$_f27_block"
        ) 2>&1
    }
    _out=$(F27MODE=ok _f27_run 0) || true
    case "$_out" in
        *"WSL browser bridge removed"*) pass "helper present: removal reported (#211 a F27)" ;;
        *) fail "helper present: removal reported (got: $_out)" ;;
    esac
    _out=$(F27MODE=fail _f27_run 1) || true
    case "$_out" in
        *"WARN: could not remove the wsl.conf bridge block"*) pass "helper missing: warn, no false removed (#211 a F27)" ;;
        *) fail "helper missing: warn, no false removed (got: $_out)" ;;
    esac
    # (#370 a D2): the WARN names the real arm (helper or staging
    # mktemp -- the log always said so), and the by-hand hint covers
    # BOTH shapes the marker gate serves: the comment block AND the
    # legacy [opencode-permissions-kit] section (the same gate serves
    # both; "comment-only" was false for the section shape).
    case "$_out" in
        *"helper or staging mktemp failed)"*) pass "fail arm names the real cause (#370 a D2)" ;;
        *) fail "fail arm names the real cause (got: $_out) (#370 a D2)" ;;
    esac
    case "$_out" in
        *"[opencode-permissions-kit] section"*) pass "by-hand hint covers the legacy section too (#370 a D2)" ;;
        *) fail "by-hand hint covers the legacy section too (got: $_out) (#370 a D2)" ;;
    esac
    case "$_out" in
        *"comment-only"*) fail "false 'comment-only' claim gone (#370 a D2)" ;;
        *) pass "false 'comment-only' claim gone (#370 a D2)" ;;
    esac
    # (#370 a D1): the consent prompt defaults to n (the conventions'
    # system-change default, agent/conventions.md "Interactive
    # prompts" — a change
    # to the user-owned wsl.conf; the DRY row says the same). Source
    # pins: the consent arm itself stays extraction-pinned (the guard
    # above it routes through the OPK_WSL_CONF-driveable probes since
    # #968 W12, see the F27 note) -- the call spans the dq splice, so
    # the second line carries the default. Comment-strip ridden.
    if printf '%s' "$_f27_block" | sed 's/^[[:space:]]*#.*$//' |
        grep -qF 'kit-owned lines only; your own entries stay)" "n"'; then
        pass "wsl.conf consent defaults to n (#370 a D1)"
    else
        fail "wsl.conf consent defaults to n (#370 a D1)"
    fi
    if live_src "$LIB" |
        grep -qF '[DRY] ask: remove the kit-owned wsl.conf bridge block? (default: no)'; then
        pass "DRY row states the default: no (#370 a D1)"
    else
        fail "DRY row states the default: no (#370 a D1)"
    fi
else
    fail "bridge removal block extractable (#211 a F27)"
fi

# --- #1254: the declined arm's stand-in tree leg rides a WARN row ------------------
# The bare sudo rm used to vanish silently behind the wsl.conf hint rows
# (uninstall runs without set -e, so the failure also never aborted). Drive
# the real sourced function: consent answered n (decline), carrier present,
# sudo stub captures argv and returns the arm rc, OPK_WSL_CONF pointed at a
# scratch conf so the hint rows stay hermetic.
_u1254_w="$(work_new)"
if command -v un_wsl_bridge_remove >/dev/null; then
    pass "wsl bridge remove function present (#1254 drive)"
    _u1254_run() {
        (
            DRY_RUN="${DRY_RUN:-false}"
            OPK_WSL_CONF="$_u1254_w/conf"
            : >"$OPK_WSL_CONF"
            prompt_yn() { printf 'n'; }
            browser_bridge_carrier_present() { return 0; }
            browser_bridge_legacy_present() { return 1; }
            sudo() {
                echo "sudo: $*"
                return "$U1254_RC"
            }
            log() { echo "log: $*"; }
            un_wsl_bridge_remove
        ) 2>&1
    }
    _out=$(U1254_RC=1 _u1254_run) || true
    if printf '%s\n' "$_out" | grep -qF 'sudo: rm -rf /usr/local/lib/opencode-permissions-kit/wsl' &&
        printf '%s\n' "$_out" | grep -qF 'WARN: could not remove /usr/local/lib/opencode-permissions-kit/wsl (left in place; the library removal below retires it)' &&
        printf '%s\n' "$_out" | grep -qF 'log: wsl stand-in tree removal FAILED (left in place)' &&
        printf '%s\n' "$_out" | grep -qF 'wsl.conf left untouched'; then
        pass "declined arm, failing tree drop: warn names the leftover, the decline rows still render (#1254)"
    else
        fail "declined arm failing tree leg broken (out=$(printf '%s' "$_out" | tr -d '\000-\037\177')) (#1254)"
    fi
    _out=$(U1254_RC=0 _u1254_run) || true
    if printf '%s\n' "$_out" | grep -qF 'sudo: rm -rf /usr/local/lib/opencode-permissions-kit/wsl' &&
        ! printf '%s\n' "$_out" | grep -qF 'WARN: could not remove /usr/local/lib/opencode-permissions-kit/wsl' &&
        printf '%s\n' "$_out" | grep -qF 'wsl.conf left untouched'; then
        pass "declined arm, clean tree drop: no false warn, the decline rows still render (#1254)"
    else
        fail "declined arm clean tree leg broken (out=$(printf '%s' "$_out" | tr -d '\000-\037\177')) (#1254)"
    fi
else
    fail "wsl bridge remove function present (#1254 drive skipped)"
fi
check_live "wsl stand-in tree leg observes its rc (#1254)" \
    "$LIB" -Fq 'if ! sudo rm -rf /usr/local/lib/opencode-permissions-kit/wsl; then'

# --- F28: group removal exact + honest (#211 a F28) --------------------------------
# The membership probe was a substring grep (a group 'opencode2' matched
# 'opencode') and the success echo printed over a silenced gpasswd
# failure. Extract the real block; stub id/run_q/log; drive all arms.
# #396 payoff: the block is un_group_membership_remove now — sourced and
# called; id/sudo stubs keep every arm hermetic.
if command -v un_group_membership_remove >/dev/null; then
    pass "group removal function present (#211 a F28)"
    _f28_run() {
        # $1 = groups-print, $2 = gpasswd rc — sudo stubbed (#211 b W1):
        # the block calls sudo directly now (run_q is rc-blind by design
        # and must not be faked into propagating), so the pin drives the
        # real shipped wiring at the real seam.
        (
            DEFAULT_USER=dev
            OPENCODE_GROUP=opencode
            DRY_RUN="${DRY_RUN:-false}"
            id() {
                printf '%s\n' "uid=1(dev) gid=1(dev) groups=1(dev),$F28GRPS"
                return 0
            }
            sudo() { return "$F28GP"; }
            log() { echo "log: $*"; }
            un_group_membership_remove
        )
    }
    _out=$(F28GP=0 F28GRPS="50(opencode)" _f28_run) || true
    case "$_out" in
        *"Removed dev from group opencode."*) pass "member + gpasswd ok: removed reported (#211 a F28)" ;;
        *) fail "member + gpasswd ok: removed reported (got: $_out)" ;;
    esac
    _out=$(F28GP=1 F28GRPS="50(opencode)" _f28_run 2>&1) || true
    case "$_out" in
        *"WARN: could not remove dev from group opencode"*) pass "gpasswd failure: warn, no false removed (#211 a F28)" ;;
        *) fail "gpasswd failure: warn (got: $_out)" ;;
    esac
    _out=$(F28GP=0 F28GRPS="50(opencode2)" _f28_run) || true
    case "$_out" in
        *"Removed"*) fail "opencode2 must NOT count as membership (#211 a F28)" ;;
        *) pass "exact-name match: opencode2 is not opencode (#211 a F28)" ;;
    esac
    _out=$(F28GP=1 F28GRPS="50(opencode)" DRY_RUN=true _f28_run 2>&1) || true
    case "$_out" in
        *"[DRY] sudo gpasswd"*"Removed dev from group opencode."*)
            pass "dry run: [DRY] echo + success lines despite rc (#211 b W1)"
            ;;
        *) fail "dry run: [DRY] echo + success lines (got: $_out)" ;;
    esac
else
    fail "group removal block extractable (#211 a F28)"
fi

# --- #872: the group rows render the SANITIZED display copy ----------
# The rows in un_group_membership_remove use _un_grp_disp, never the raw
# OPENCODE_GROUP: the value is the install.conf default (no shape gate
# covers this key), overridden by the live `id -gn` probe only when the
# agent user resolves — the raw conf value reaches this function exactly
# when it does not. A control-byte group (ESC) must reach the rows as
# the '?' mapping, never as raw bytes. The membership grep still
# compares the RAW value (the stub prints the raw payload form), so the
# success row proves the RENDER arm, not the probe.
_f872_run() {
    (
        DEFAULT_USER=dev
        OPENCODE_GROUP="$(printf 'oc\033grp')"
        DRY_RUN=false
        id() {
            printf '%s\n' "uid=1(dev) gid=1(dev) groups=1(dev),$F872GRPS"
            return 0
        }
        sudo() { return "$F872GP"; }
        log() { echo "log: $*"; }
        un_group_membership_remove
    )
}
_out=$(F872GP=0 F872GRPS="$(printf '50(oc\033grp)')" _f872_run 2>&1) || true
if printf '%s' "$_out" | grep -qF "Removed dev from group oc?grp." &&
    printf '%s' "$_out" | grep -qF "log: removed dev from group oc?grp" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "group rows render the sanitized display copy (#872)"
else
    fail "group row sanitize arm (out=$_out) (#872)"
fi
# #872, behavioral: the [DRY] chown hint in un_projects_revert renders
# the SANITIZED display copy for UN_DEV_GROUP (the live `id -gn` result
# over DEFAULT_USER — probe output, no shape gate). Modeled on the
# whitespace-form harness above: real conf fixture, stubbed sudo, the
# [DRY] arms print instead of executing.
_f872_dry_out=$(
    DRY_RUN=true
    DEFAULT_USER=devuser
    UN_OC_UID=60000
    UN_OC_GID=60002
    UN_DEV_GROUP="$(printf 'dev\033grp')"
    UN_DEV_GID=60001
    OPENCODE_USER=untest-agent
    un_opencode_user_gate
    sudo() { return 0; }
    log() { echo "log: $*"; }
    mkdir -p "$WORK/f872-proj"
    UNINSTALL_PROJECTS_CONF="$WORK/f872-roots.conf"
    printf '%s\n' "$WORK/f872-proj" >"$UNINSTALL_PROJECTS_CONF"
    un_projects_revert 2>&1
) || true
if printf '%s' "$_f872_dry_out" | grep -qF "chown devuser:dev?grp" &&
    ! printf '%s' "$_f872_dry_out" | grep -q "$(printf '\033')"; then
    pass "[DRY] chown hint renders UN_DEV_GROUP sanitized (#872)"
else
    fail "[DRY] chown hint sanitize arm (out=$_f872_dry_out) (#872)"
fi
# #872, source pins: the display-copy assignments are site-unique in
# this file (count 1 each), and the wiring is exact-counted — the
# assignment TARGETS carry no `$`, so the counts are the render uses
# alone (4 group rows + 1 [DRY] chown hint); a reverted render drops
# the count and reds.
check_live "uninstall arms the group rows with a display copy (#872)" \
    "$LIB" -Fq '_un_grp_disp="$(printf'
check_live "uninstall arms the [DRY] chown hint with a display copy (#872)" \
    "$LIB" -Fq '_un_devgrp_disp="$(printf'
# #931: the DEBUG-gated context trace row rides the same idiom — three
# display copies (user/group/devgroup), the raw values stay the id/chown
# operands. Construct pins: the user gates upstream already refuse
# control bytes (the charset shape gates), so no behavioral leg can
# drive a raw byte into the row; the pins hold the twins and both
# continuation halves of the wrapped trace call.
check_live "uninstall arms the context trace row with display copies (#931)" \
    "$LIB" -Fq '_un_ocu_disp="$(printf'
check_live "uninstall context trace row renders the user+group copies (#931)" \
    "$LIB" -Fq 'trace "OPENCODE_USER=$_un_ocu_disp OPENCODE_GROUP=$_un_og_disp'
check_live "uninstall context trace row renders the devgroup copy (#931)" \
    "$LIB" -Fq ' devgroup=$_un_dg_disp devgid=$UN_DEV_GID"'
# Fix wave a (#1066 round a): the trace row's group/devgroup ARMS get
# their own pins — the row pins above grep row text and stay green when
# only an arm is deleted (A11) — plus the git-protection recovery rows'
# new display twin (A3) with arm + row fragments.
check_live "uninstall arms the trace row's group copy (#1066 a A11)" \
    "$LIB" -Fq '_un_og_disp="$(printf'
check_live "uninstall arms the trace row's devgroup copy (#1066 a A11)" \
    "$LIB" -Fq '_un_dg_disp="$(printf'
check_live "uninstall arms the git-protection recovery rows with a display twin (#1066 a A3)" \
    "$LIB" -Fq '_un_gpr_disp="$(printf'
check_live "uninstall git-protection WARN row renders the twin (#1066 a A3)" \
    "$LIB" -Fq 'git-protection is configured ($_un_gpr_disp)'
check_live "uninstall git-protection CLI-missing mv row renders the twin (#1066 b C1)" \
    "$LIB" -Fq '<project>/.git && sudo mv $_un_gpr_disp/<name>.git'
check_live "uninstall git-protection decline mv row renders the twin (#1066 b C1)" \
    "$LIB" -Fq 'sudo mv $_un_gpr_disp/<name>.git <project>/.git (per project)'
# #921: the git-heal [DRY] row and the failed-unset hints render display
# copies — the un-gated getent home and the carrier paths derived from it
# must not ride raw into transcript rows (the #872 twin idiom, PATH
# allowlist A-Za-z0-9_./-). Arm pins hold both twins; the [DRY] row is
# behaviorally driven below (one leg renders both twins), the hint pair
# is pinned by its source rows.
check_live "uninstall arms the git-heal home displays with a path-charset twin (#921)" \
    "$LIB" -Fq '_un_gh_home_disp="$(printf'
check_live "uninstall arms the git-heal [DRY] row's carrier display twin (#921)" \
    "$LIB" -Fq '_un_gh_f_disp="$(printf'
check_live "uninstall git-heal [DRY] row renders the display copies (#921)" \
    "$LIB" -Fq 'env HOME=$_un_gh_home_disp git config -f $_un_gh_f_disp --unset core.hooksPath'
check_live "uninstall git-heal failed-unset hint (primary carrier) renders the display copy (#921; byte-identical needle with the #821 G3 consumer pin below — the pins red together by design, stated redundancy)" \
    "$LIB" -Fq 'git config -f $_un_gh_home_disp/.gitconfig --unset core.hooksPath'
check_live "uninstall git-heal failed-unset hint (XDG carrier) renders the display copy (#921)" \
    "$LIB" -Fq 'git config -f $_un_gh_home_disp/.config/git/config --unset core.hooksPath'
# A5 + A8 (issue #1012; b AB4 wording): the revert-batch chown carries --
# (a planted option-named operand must die as an operand error, never
# steer chown), and the loop ARMS the stripped root copy for its echo
# rows — the arming pin is site+idiom-specific; the render is
# behaviorally asserted on the config.sh representative (recorded AB4
# asymmetry).
check_live "uninstall revert chown carries -h and -- before the operand (#1012 a A5, -h since #1021)" \
    "$LIB" -Fq 'chown -h -- "$_own" "$_p"'
check_live "uninstall arms the conf-root echo rows with a display copy (#1012 a A8)" \
    "$LIB" -Fq '_un_rootshow="$(_un_show "$root")"'
check_live "uninstall arms the worker recheck row with a display copy (#1012 b AB10)" \
    "$LIB" -Fq '_unr_show="$(_un_show "$_unr_root")"'
# Strip-coverage wave (issue #1055) + round a A1: both uninstall display
# copies ride the _un_show helper — the _ddev_migrate_show program with
# the LF leg first (tr converts the interior row-forgery byte before
# the sed run-collapse; sed is line-oriented). COUNT-based over the
# ridden view: the helper defines the program exactly once (backslash
# leg + LF leg), both call sites consume it — a reverted leg or a
# third stray strip reds.
_un_bs_n="$(live_src "$LIB" | grep -cF 's/[\\][\\]*/?/g' || true)"
_un_lf_n="$(live_src "$LIB" | grep -cF "tr '\\012' '\\001'" || true)"
_un_cs_n="$(live_src "$LIB" | grep -cF '_un_show "' || true)"
if [ "${_un_bs_n:-0}" -eq 1 ] && [ "${_un_lf_n:-0}" -eq 1 ] && [ "${_un_cs_n:-0}" -eq 2 ]; then
    pass "uninstall display copies ride _un_show: program once, two call sites (#1055, #1064 a A1)"
else
    fail "uninstall display twins drifted: backslash=${_un_bs_n:-0} of 1, LF=${_un_lf_n:-0} of 1, call sites=${_un_cs_n:-0} of 2 (#1055, #1064 a A1)"
fi
# The || true guards sit INSIDE the substitutions (#1081, the install-
# core twin site): a zero-match drift must reach the -eq comparisons and
# render the FAIL row above, never abort the suite under set -e before
# its own diagnosis.
_ud872_n="$(live_src "$LIB" | grep -cF '$_un_grp_disp' || true)"
_udg872_n="$(live_src "$LIB" | grep -cF '$_un_devgrp_disp' || true)"
if [ "$_ud872_n" -eq 4 ] && [ "$_udg872_n" -eq 1 ]; then
    pass "all 5 name-render sites use the display copies (#872)"
else
    fail "display-copy wiring drifted: group=$_ud872_n of 4, devgrp=$_udg872_n of 1 (#872)"
fi
# #1081 guard probe (the #260 class shape, test-project-paths.sh): the
# drifted-lib leg — every _un_grp_disp line deleted from a scratch copy
# of the lib — must reach the comparison with count=0 (the FAIL row's
# input), never abort the assignment under set -e. The bare leg proves
# the abort shape the guard removes. Both legs run as sh -c children
# carrying their own set -e (a child honors errexit regardless of the
# caller's || context, #280 a Q1); needle and file reach the child as
# arguments, never interpolated.
_u1081w="$(work_new)"
sed '/_un_grp_disp/d' "$LIB" >"$_u1081w/lib-no-grpdisp"
_u1081_bare=$(sh -c 'set -e; _n=$(grep -cF "$1" "$2"); echo "reached n=$_n"' \
    _ '$_un_grp_disp' "$_u1081w/lib-no-grpdisp") || true
_u1081_guarded=$(sh -c 'set -e; _n=$(grep -cF "$1" "$2" || true); echo "reached n=$_n"' \
    _ '$_un_grp_disp' "$_u1081w/lib-no-grpdisp") || true
if [ -z "$_u1081_bare" ] && [ "$_u1081_guarded" = "reached n=0" ]; then
    pass "zero-match drift leg: guarded count reaches the FAIL row, bare aborts (#1081)"
else
    fail "zero-match drift leg: bare='$_u1081_bare' guarded='$_u1081_guarded' (#1081)"
fi

# --- c W1: userdel + audit-log arms honest (#211 c W1) ------------------------------
# The b W1 sweep claim called the remaining run_q uses "bare best-effort
# cleanup" — userdel (the primary destructive op) and the audit-log rm
# both lied in the gpasswd shape: rc-blind call, unconditional success
# echo/log. Extract both real blocks; stub sudo (the REAL seam — run_q
# is rc-blind by design and must not be faked into propagating) and
# drive every arm.
# #396 payoff: the block is un_user_remove now — sourced and called
# (banner + delegated group removal + the userdel flow). The group
# membership probe inside fires first with the stubbed id; its output
# rides along (the assertions below grep their specific lines).
if command -v un_user_remove >/dev/null; then
    pass "user removal function present (#211 c W1)"
    _cw1_udel_run() {
        (
            OPENCODE_USER=oc
            DEFAULT_USER=dev
            DRY_RUN="${CW1DRY:-false}"
            id() {
                [ "$1" = "-u" ] && printf '900\n'
                return 0
            }
            prompt_yn() { printf 'y\n'; }
            sleep() { :; }
            sudo() {
                case "$1" in userdel) return "$CW1UDEL" ;; esac
                return 0
            }
            # run_q comes REAL from the lib (sourced) — the stub the
            # extraction era needed is gone; its calls go to the stubbed
            # sudo like every other op.
            log() { echo "log: $*"; }
            un_user_remove
        )
    }
    _out=$(CW1UDEL=0 _cw1_udel_run) || true
    case "$_out" in
        *"User 'oc' removed."*"log: user removed: oc"*)
            pass "userdel ok: removal reported (#211 c W1)"
            ;;
        *) fail "userdel ok: removal reported (got: $_out) (#211 c W1)" ;;
    esac
    _out=$(CW1UDEL=1 _cw1_udel_run 2>&1) || true
    _cw1_ok=0
    case "$_out" in *"WARN: could not remove user 'oc' (userdel failed)"*) ;; *) _cw1_ok=1 ;; esac
    case "$_out" in *"log: user removal FAILED for oc (userdel)"*) ;; *) _cw1_ok=1 ;; esac
    case "$_out" in *"User 'oc' removed."*) _cw1_ok=1 ;; esac
    if [ "$_cw1_ok" -eq 0 ]; then
        pass "userdel failure: warn + FAILED log, no false removed (#211 c W1)"
    else
        fail "userdel failure arms (got: $_out) (#211 c W1)"
    fi
    _out=$(CW1UDEL=1 CW1DRY=true _cw1_udel_run 2>&1) || true
    case "$_out" in
        *"[DRY] sudo userdel -r oc"*"User 'oc' removed."*)
            pass "userdel dry run: [DRY] echo + success lines despite rc (#211 c W1)"
            ;;
        *) fail "userdel dry run: [DRY] echo + success lines (got: $_out) (#211 c W1)" ;;
    esac
else
    fail "user removal block extractable (#211 c W1)"
fi
# #396 payoff: the block is un_audit_log_remove now — sourced and called.
if command -v un_audit_log_remove >/dev/null; then
    pass "audit-log function present (#211 c W1)"
    _cw1_al_run() {
        (
            DRY_RUN="${CW1DRY:-false}"
            prompt_yn() { printf 'y\n'; }
            sudo() { return "$CW1AL"; }
            log() { echo "log: $*"; }
            un_audit_log_remove
        )
    }
    _out=$(CW1AL=0 _cw1_al_run) || true
    case "$_out" in
        *"Audit log removed."*"log: audit log removed: /var/log/opencode-permissions-kit"*)
            pass "audit rm ok: removal reported after the act (#211 c W1)"
            ;;
        *) fail "audit rm ok: removal reported (got: $_out) (#211 c W1)" ;;
    esac
    _out=$(CW1AL=1 _cw1_al_run 2>&1) || true
    _cw1_ok=0
    case "$_out" in *"WARN: could not remove the audit log"*) ;; *) _cw1_ok=1 ;; esac
    # The arm names the failing command like its siblings (#211 e W3);
    # the log line's changed tail is pinned too, mirroring the userdel
    # sibling's full-wording arm (#211 f W1).
    case "$_out" in *"(rm failed)"*) ;; *) _cw1_ok=1 ;; esac
    case "$_out" in *"log: audit log removal FAILED for /var/log/opencode-permissions-kit (rm)"*) ;; *) _cw1_ok=1 ;; esac
    case "$_out" in *"Audit log removed."*) _cw1_ok=1 ;; esac
    if [ "$_cw1_ok" -eq 0 ]; then
        pass "audit rm failure: warn + FAILED log, no false removed (#211 c W1)"
    else
        fail "audit rm failure arms (got: $_out) (#211 c W1)"
    fi
    _out=$(CW1AL=1 CW1DRY=true _cw1_al_run 2>&1) || true
    case "$_out" in
        *"[DRY] sudo rm -rf /var/log/opencode-permissions-kit"*"Audit log removed."*)
            pass "audit rm dry run: [DRY] echo + success lines despite rc (#211 c W1)"
            ;;
        *) fail "audit rm dry run: [DRY] echo + success lines (got: $_out) (#211 c W1)" ;;
    esac
else
    fail "audit-log block extractable (#211 c W1)"
fi

# --- agents-backup failure arm names the failing commands (#211 f W2) ----------
# Retargeted extraction, deliberately kept (review-concept.md, "Review
# focus: shipped code first, pins at a floor"): this driver stubs
# sudo (test/ls/mkdir/cp) — the /home/<agent> literals are never executed
# as paths, so no rewrite is needed and the failure arm pins verbatim; a
# whole-function sourcing drive (un_user_remove with the same stubs) has
# suite precedent but is recorded pin polish, not owed here. The W2 gate
# pin above is the one that genuinely needs the sed scratch rewrite (its
# sudo stub EXECs, so the readable-.agents fixture must live at a
# rewritable path). Anchors: 12-space nesting inside un_user_remove.
_f2_bak_block="$(sed -n '/^            for _un_ag_dirname in \.agents \.claude; do$/,/^            done$/p' "$LIB")"
if [ -n "$_f2_bak_block" ]; then
    pass "agents-backup loop extractable (#211 f W2)"
    _f2_bak_run() {
        (
            OPENCODE_USER=oc
            DRY_RUN="${F2DRY:-false}"
            sudo() {
                case "$1" in
                    # The #1217 leaf gate must PASS in these drives — they
                    # exercise the backup arms, no link is planted here.
                    test)
                        case "${2:-}" in
                            -L) return 1 ;;
                            *) return 0 ;;
                        esac
                        ;;
                    ls)
                        echo "agent-resource"
                        return 0
                        ;;
                    mkdir | cp) return "${F2BAKRC:-1}" ;;
                    chmod) return "${F2CHMODRC:-0}" ;;
                    *) return 0 ;;
                esac
            }
            log() { echo "log: $*"; }
            eval "$_f2_bak_block"
        )
    }
    _out=$(F2BAKRC=1 _f2_bak_run 2>&1) || true
    _f2_ok=0
    case "$_out" in *"WARNING: could not back up /home/oc/.agents"*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"(mkdir/cp/leaf-check failed)"*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"log: agents backup FAILED before userdel: .agents (mkdir/cp/leaf-check)"*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"Agent resources backed up:"*) _f2_ok=1 ;; esac
    if [ "$_f2_ok" -eq 0 ]; then
        pass "backup failure: warning names mkdir/cp, no false backed-up (#211 f W2)"
    else
        fail "backup failure arm (got: $_out) (#211 f W2)"
    fi
    # #978 channel leg: the WARNING row is a diagnostic — stderr, never
    # the data channel. stderr discarded, the stdout capture must carry
    # the stub's log row (the run happened) but NOT the WARNING text: a
    # dropped >&2 interleaves it into `out=$(opk uninstall --yes)`
    # captures, the issue's motivating scenario.
    _out_so=$(F2BAKRC=1 _f2_bak_run 2>/dev/null) || true
    _f2_ok=0
    case "$_out_so" in *"WARNING: could not back up"*) _f2_ok=1 ;; esac
    case "$_out_so" in *"log: agents backup FAILED before userdel: .agents (mkdir/cp/leaf-check)"*) ;; *) _f2_ok=1 ;; esac
    if [ "$_f2_ok" -eq 0 ]; then
        pass "agents-backup WARNING renders on stderr, stdout stays the data channel (#978)"
    else
        fail "agents-backup WARNING must not ride the stdout data channel (got: $_out_so) (#978)"
    fi
    # LOWS-6 (#430): the mode re-assert sits in the THEN body, after the
    # ownership handover — its failure must degrade LOUD without
    # falsifying the backup claim (the copy already succeeded; routing
    # it to the "could not back up" arm would be the false claim, and
    # set -e would abort the whole uninstall past a made backup).
    # Drive: mkdir/cp succeed (F2BAKRC=0), chmod fails (F2CHMODRC=1).
    _out=$(F2BAKRC=0 F2CHMODRC=1 _f2_bak_run 2>&1) || true
    _f2_ok=0
    case "$_out" in *"WARNING: could not enforce mode 700 on "*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"log: agents backup mode assert failed: "*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"Agent resources backed up:"*) ;; *) _f2_ok=1 ;; esac
    case "$_out" in *"could not back up"*) _f2_ok=1 ;; esac
    if [ "$_f2_ok" -eq 0 ]; then
        pass "mode-assert failure degrades loud, backup claim stays true (#430)"
    else
        fail "mode-assert failure arm (got: $_out) (#430)"
    fi
    # (#438 a A5): the ordering claim — ownership handover BEFORE the
    # chmod re-assert — was behaviorally unobserved (both W2 and the
    # F2 drives skip the chown: absent devuser / unset DEFAULT_USER).
    # Drive the extracted block with id() stubbed so the handover
    # EXECUTES; assert the sudo log ORDER (chown strictly before
    # chmod). (#438 a A2) rides the same driver with id() failing:
    # the skip must be LOUD (WARNING + log) while the backup claim
    # stays true. sudo logs without executing — no real paths run.
    _f2ord_run() {
        (
            OPENCODE_USER=oc
            DEFAULT_USER=dev
            DRY_RUN=false
            id() { return "${F2ORDID:-0}"; }
            sudo() {
                case "$1" in
                    # The #1217 leaf gate must PASS in this drive — it
                    # exercises the handover order, no link is planted here.
                    test)
                        case "${2:-}" in
                            -L) return 1 ;;
                            *) return 0 ;;
                        esac
                        ;;
                    ls) echo "agent-resource" ;;
                    chown)
                        echo "sudo $*"
                        return "${F2CHOWNRC:-0}"
                        ;;
                    *) echo "sudo $*" ;;
                esac
                return 0
            }
            log() { echo "log: $*"; }
            eval "$_f2_bak_block"
        )
    }
    _f2ord_out=$(F2ORDID=0 _f2ord_run 2>&1) || true
    _f2ord_log=$(printf '%s\n' "$_f2ord_out" | grep '^sudo ')
    _f2ord_chn=$(printf '%s\n' "$_f2ord_log" | grep -n 'chown -R' | head -n 1 | cut -d: -f1)
    _f2ord_chm=$(printf '%s\n' "$_f2ord_log" | grep -n 'chmod 700' | head -n 1 | cut -d: -f1)
    if [ -n "$_f2ord_chn" ] && [ -n "$_f2ord_chm" ] &&
        [ "$_f2ord_chn" -lt "$_f2ord_chm" ]; then
        pass "handover executes and precedes the chmod re-assert (#438 a A5)"
    else
        fail "handover order unobserved (chown=${_f2ord_chn:-none} chmod=${_f2ord_chm:-none} log=$_f2ord_log) (#438 a A5)"
    fi
    _f2ord_out=$(F2ORDID=1 _f2ord_run 2>&1) || true
    _f2_ok=0
    case "$_f2ord_out" in *"WARNING: developer 'dev' not found"*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"restoring needs sudo"*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"log: agents backup owner handover skipped: DEFAULT_USER 'dev' missing"*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"Agent resources backed up:"*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"could not back up"*) _f2_ok=1 ;; esac
    # (#438 b B2): the negative leg — an always-chown regression (chown
    # run despite the failed id) must redden, not just the WARNING texts.
    printf '%s\n' "$_f2ord_out" | grep -q 'sudo chown' && _f2_ok=1
    if [ "$_f2_ok" -eq 0 ]; then
        pass "chown-skip is loud, restore hint names sudo, backup claim stays true (#438 a A2)"
    else
        fail "chown-skip arm (got: $_f2ord_out) (#438 a A2)"
    fi
    # (#438 b B1): the handover FAILURE corner — id resolves, chown fails
    # (root_squash/quota/immutable). Loud like the chmod arm: WARNING +
    # log, backup claim stays true (the copy exists; no false
    # could-not-back-up, no silent undeliverable backup).
    _f2ord_out=$(F2ORDID=0 F2CHOWNRC=1 _f2ord_run 2>&1) || true
    _f2_ok=0
    case "$_f2ord_out" in *"WARNING: could not hand the backup to 'dev' — restoring needs sudo."*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"log: agents backup owner handover failed: "*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"Agent resources backed up:"*) ;; *) _f2_ok=1 ;; esac
    case "$_f2ord_out" in *"could not back up"*) _f2_ok=1 ;; esac
    if [ "$_f2_ok" -eq 0 ]; then
        pass "handover failure is loud, backup claim stays true (#438 b B1)"
    else
        fail "handover failure arm (got: $_f2ord_out) (#438 b B1)"
    fi
else
    fail "agents-backup loop extractable (#211 f W2)"
fi

# --- #978: every single-line WARNING row carries >&2 (class pin) --------------
# The four agents-backup WARNING rows are the issue's named set; this
# count guards all four at once — any row losing its redirect drops the
# count below 4. The wrapped ${YELLOW} WARNING siblings and the WARN
# continuation rows (redirect at the splice line's end) are covered by
# their own behavioral arms above and stay outside this pattern by
# spelling (the ${YELLOW} prefix). Line-level blindness, disclosed
# (#1109 round a A1): the pattern matches `echo "WARNING:` and `>&2$`
# on ONE physical line, so a bare-WARNING row in the house dq-splice
# form (echo literal and redirect split across the splice) is invisible
# to this pin with AND without its redirect — such a row needs its own
# behavioral arm; the four named rows have theirs. Count now 3 of the
# original 4: the backup-failure row moved to the splice form with the
# #1301 a V3 leaf-check cause (its message no longer fits one line) —
# its stderr behavior stays pinned by the F2 failure drive and the
# #1301 a V3 act-time-recheck drive, both asserting the row on the
# captured stderr channel.
_un978_n="$(live_src "$LIB" | grep -c 'echo "WARNING:.*>&2$' || true)"
if [ "$_un978_n" = 3 ]; then
    pass "agents-backup WARNING rows render on stderr (count pin, #978)"
else
    fail "agents-backup WARNING rows must carry >&2 (count=$_un978_n expected 3) (#978)"
fi

# --- sudoers section arms, sourcing pin (moved from test-uninstall.sh) --------
# pr-00263 a F3: the sudoers section routes through un_rc_q; driven REAL
# with a stubbed sudo — failure WARNs + FAILED log, no success echo; a
# succeeding stub keeps the success lines. The stale pre-state proves the
# section's own reset. The legacy arms below the first block read host
# state read-only ([ -d /etc/opencode ] — absent on test hosts, the loop
# skips; every rm rides the stubbed sudo either way).
_un_f3_out() { # <scenario> <sudo-rm-rc> — drive the section REAL, sudo stubbed
    # scenario shapes the simulated filesystem (pr-01110 a F2): kit = the
    # kit's own CONFDIR/sudoers link, foreign-file = a regular file at the
    # name, foreign-link = a link elsewhere, absent = nothing at the name;
    # override-link = an SD_CONF_DIR-override deploy's target (pr-01110 b
    # B2 — kit-shaped, removed), sudo-broken = the health probe fails
    # (pr-01110 b B6 — the loud WARN arm), legacy-file = a regular file
    # at the LEGACY name (pr-01110 d D2 — drives the sudo-probed legacy
    # -e arm's verdict row); the rm rc matters in the kit/override
    # scenarios.
    (
        DRY_RUN=false
        _un_partial="stale"
        _un_revert_failed=1
        _un_f3_scenario="$1"
        _un_f3_rc="$2"
        log() { echo "LOG:$*"; }
        sudo() {
            case "$1" in
                test)
                    shift
                    # pr-01110 b B6: the health probe answers 0 on every
                    # scenario except sudo-broken (where sudo itself fails).
                    [ "$_un_f3_scenario" = sudo-broken ] && return 1
                    if [ "$1" = -d ]; then
                        [ "$2" = /etc/sudoers.d ] && return 0
                        return 1
                    fi
                    if [ "$1" = -L ]; then
                        [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] &&
                            { [ "$_un_f3_scenario" = kit ] || [ "$_un_f3_scenario" = foreign-link ] || [ "$_un_f3_scenario" = override-link ]; } && return 0
                        return 1
                    fi
                    if [ "$1" = -e ]; then
                        [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] &&
                            [ "$_un_f3_scenario" = foreign-file ] && return 0
                        # pr-01110 d D2: the LEGACY name's -e probe (sudo
                        # authority since C3) — a regular file at the
                        # legacy name answers through the stub, so a
                        # revert to developer-authority [ -e ] (which
                        # consults the HOST instead) loses the row and
                        # reds the leg.
                        [ "$2" = /etc/sudoers.d/opencode ] &&
                            [ "$_un_f3_scenario" = legacy-file ] && return 0
                        return 1
                    fi
                    return 1
                    ;;
                readlink)
                    [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] || return 0
                    if [ "$_un_f3_scenario" = kit ]; then
                        printf '%s' /etc/opencode-permissions-kit/sudoers
                    elif [ "$_un_f3_scenario" = override-link ]; then
                        # pr-01110 b B2: an SD_CONF_DIR-override deploy's
                        # target — kit-shaped, must be removed
                        printf '%s' /some/where/sudoers
                    elif [ "$_un_f3_scenario" = foreign-link ]; then
                        printf '%s' /somewhere/foreign
                    fi
                    return 0
                    ;;
                rm) return "$_un_f3_rc" ;;
                *)
                    echo "UNLISTED SUDO CALL: $1" >&2
                    return 99
                    ;;
            esac
        }
        un_sudoers_remove
    ) 2>&1
}
_f3fail="$(_un_f3_out kit 1)" || true
_f3ok="$(_un_f3_out kit 0)" || true
if printf '%s' "$_f3fail" | grep -q 'WARN: sudoers removal failed' &&
    printf '%s' "$_f3fail" | grep -q 'LOG:sudoers removal FAILED' &&
    ! printf '%s' "$_f3fail" | grep -q 'sudoers removed\.' &&
    printf '%s' "$_f3ok" | grep -q 'sudoers removed\.' &&
    printf '%s' "$_f3ok" | grep -q 'LOG:sudoers removed'; then
    pass "sudoers section arms: failure WARNs, success echoes (pr-00263 a F3)"
else
    fail "sudoers section arms (pr-00263 a F3, fail-out: $_f3fail / ok-out: $_f3ok)"
fi
# Foreign-name gate (pr-01110 a F2): a foreign regular file or a foreign
# symlink at the kit sudoers.d name survives with a WARN + log row, no rm
# fires; an absent name stays quiet. The rm stub logs through UNLISTED if
# it were ever reached — the no-WARN-no-removed asserts prove it is not.
_f3foreign="$(_un_f3_out foreign-file 0)" || true
_f3flink="$(_un_f3_out foreign-link 0)" || true
_f3absent="$(_un_f3_out absent 0)" || true
if printf '%s' "$_f3foreign" | grep -q 'WARN: /etc/sudoers.d/opencode-permissions-kit is not kit-owned — left untouched' &&
    printf '%s' "$_f3foreign" | grep -q 'LOG:sudoers.d name NOT removed: /etc/sudoers.d/opencode-permissions-kit not kit-owned' &&
    ! printf '%s' "$_f3foreign" | grep -q 'sudoers removed\.'; then
    pass "sudoers foreign regular file survives with the not-kit-owned rows (pr-01110 a F2)"
else
    fail "sudoers foreign-file arm (got: $_f3foreign) (pr-01110 a F2)"
fi
if printf '%s' "$_f3flink" | grep -q 'WARN: /etc/sudoers.d/opencode-permissions-kit is a foreign symlink — left untouched' &&
    ! printf '%s' "$_f3flink" | grep -q 'sudoers removed\.'; then
    pass "sudoers foreign symlink survives with the foreign-symlink row (pr-01110 a F2)"
else
    fail "sudoers foreign-link arm (got: $_f3flink) (pr-01110 a F2)"
fi
if ! printf '%s' "$_f3absent" | grep -q 'sudoers removed\.' &&
    ! printf '%s' "$_f3absent" | grep -q 'WARN' &&
    ! printf '%s' "$_f3absent" | grep -q 'NOT removed'; then
    pass "sudoers absent name stays quiet (pr-01110 a F2)"
else
    fail "sudoers absent arm (got: $_f3absent) (pr-01110 a F2)"
fi
# pr-01110 b B2: an override deploy's link (target /some/where/sudoers)
# is kit-shaped — removed like the default cohort, not left as foreign.
_f3override="$(_un_f3_out override-link 0)" || true
if printf '%s' "$_f3override" | grep -q 'sudoers removed\.' &&
    printf '%s' "$_f3override" | grep -q 'LOG:sudoers removed' &&
    ! printf '%s' "$_f3override" | grep -q 'foreign'; then
    pass "sudoers override-deploy link removed as kit-shaped (pr-01110 b B2)"
else
    fail "sudoers override arm (got: $_f3override) (pr-01110 b B2)"
fi
# pr-01110 b B6: broken sudo routes to the loud WARN arm, no rm, no
# silent absent classification.
_f3sudobroken="$(_un_f3_out sudo-broken 0)" || true
if printf '%s' "$_f3sudobroken" | grep -q 'WARN: /etc/sudoers.d is missing or sudo is unusable — the kit sudoers.d names could not be assessed' &&
    printf '%s' "$_f3sudobroken" | grep -q 'LOG:sudoers.d names NOT assessed' &&
    ! printf '%s' "$_f3sudobroken" | grep -q 'sudoers removed\.'; then
    pass "broken sudo routes to the loud assessment WARN (pr-01110 b B6)"
else
    fail "sudo-broken arm (got: $_f3sudobroken) (pr-01110 b B6)"
fi
# pr-01110 d D2: the legacy chain's verdict row driven through the
# sudo-probed -e arm — the row prints ONLY when the probe answers via
# the stub (a revert to bare developer-authority [ -e ] consults the
# host, finds nothing, and the leg reds).
_f3legacy="$(_un_f3_out legacy-file 0)" || true
if printf '%s' "$_f3legacy" | grep -q '/etc/sudoers.d/opencode exists but is not a kit symlink — left untouched.'; then
    pass "legacy -e verdict row driven through the sudo-probed arm (pr-01110 d D2)"
else
    fail "legacy -e verdict arm (got: $_f3legacy) (pr-01110 d D2)"
fi
# The suppression half (wording per pr-01110 e Q3): with sudo broken the
# legacy chain must NOT print the verdict row. On typical dev hosts this
# assert does NOT discriminate the bare-[ -e ] revert (the host's stat is
# denied too, so both shapes print nothing) — it catches row-emitting
# regressions; the host-conditional bare-revert red belongs to the
# legacy-file leg above.
if ! printf '%s' "$_f3sudobroken" | grep -q 'not a kit symlink'; then
    pass "broken sudo suppresses the legacy verdict row (pr-01110 d D2)"
else
    fail "sudo-broken legacy verdict leak (got: $_f3sudobroken) (pr-01110 d D2)"
fi

# --- pairing guard (#413, the finding's own entry): skewed pairing dies loud --------
# uninstall is fail-soft (no set -e) — an undefined call does NOT
# abort: it rc-127s, the removal is silently skipped and the run still
# prints "Uninstall complete." (the #413 mechanism verbatim). The guard
# pins EVERY function the run needs, sections AND helpers (#452 — a
# helper-level skew skips removals silently behind a green completion
# line). Both directions in fresh children + completeness riders: every
# core call the entry makes AND every function the lib defines. Both
# riders grep a comment-stripped copy of the guard source (#452,
# conventions.md "Source-counting pins" over extracted blocks) and
# match with BOUNDARY-ANCHORED EREs (plain -qF would find section names
# as substrings of helper names in the list and a dropped name would
# false-pass).
_pg_src="$(extract_func "$UNINSTALL" un_pairing_guard)"
_pg_src_s="$(printf '%s\n' "$_pg_src" | sed 's/^[[:space:]]*#.*$//')"
# rc-capture on the assignment (#499): a broken-non-empty extraction
# makes eval itself fatal in the child, and the bare assignment aborted
# the whole suite mid-run under set -e -- no tally, downstream pins
# unseen. The capture routes the child death into the assert's own row
# (the _pg_tr_rc idiom below).
_pg_full_rc=0
_pg_full=$(sh -c 'eval "$1"; . "$2"; un_pairing_guard; echo "rc=$?"' _ "$_pg_src" "$LIB" 2>&1) || _pg_full_rc=$?
_pg_tr_rc=0
_pg_tr_out="$(sh -c 'eval "$1"; un_pairing_guard' _ "$_pg_src" 2>&1)" || _pg_tr_rc=$?
if [ "$_pg_full_rc" -eq 0 ] && printf '%s' "$_pg_full" | grep -q 'rc=0'; then
    pass "pairing guard: real lib passes (every function defined) (#413)"
else
    fail "pairing guard must pass against the real lib (rc=$_pg_full_rc out=$_pg_full) (#413)"
fi
if [ "$_pg_tr_rc" -eq 1 ] &&
    printf '%s' "$_pg_tr_out" | grep -qF "function 'un_context_load' missing from uninstall-core.sh" &&
    printf '%s' "$_pg_tr_out" | grep -qF "version-skewed entry/lib pairing"; then
    pass "pairing guard: truncated lib dies loud before the first prompt (#413)"
else
    fail "pairing guard must refuse a skewed pairing (rc=$_pg_tr_rc out=$_pg_tr_out) (#413)"
fi
# Order pinned (#998, the #224 a W6 class: presence-only stays green
# under a reorder): the guard call must sit AFTER the uninstall-core
# sourcing — moved above it, the guard would check an unloaded lib and
# refuse every healthy pairing. Missing anchor fails loud.
_pg_src_ln=$(live_src "$UNINSTALL" | grep -n '[.] "\$UNINSTALL_CORE"' | head -1 | cut -d: -f1) || true
_pg_call_ln=$(live_src "$UNINSTALL" | grep -nF 'un_pairing_guard || exit 1' | head -1 | cut -d: -f1) || true
if [ -n "$_pg_src_ln" ] && [ -n "$_pg_call_ln" ] && [ "$_pg_call_ln" -gt "$_pg_src_ln" ]; then
    pass "uninstall.sh wires the guard right after the resolver (#413, order: source $_pg_src_ln < guard $_pg_call_ln)"
else
    fail "uninstall.sh guard-after-resolver order violated""\
 (source: ${_pg_src_ln:-missing}, guard: ${_pg_call_ln:-missing})"
fi
_pg_missing=""
# C1 (#460 context note): the whole-line extraction is deliberately
# blind to MID-LINE calls -- uninstall.sh's `ans=$(prompt_yn "Proceed
# with uninstall?" "n")` never matches `^[[:space:]]*prompt_yn$`, so
# prompt_yn's lib definition is not enforced HERE; the _defs sourcing
# pin (the helpers list) covers it redundantly today. Extending the
# ERE to mid-line calls would over-capture (definitions, assignments)
# for no coverage gain -- accepted residual, revisit only if the
# _defs pin goes.
_pg_entfns="$(grep -oE '^[[:space:]]*(un_[a-z_0-9]+|prompt_yn)[[:space:]]*$' "$UNINSTALL" |
    awk '{gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print}' | sort -u)"
# emptiness probe (#457, the #455 a C2 contract -- the sibling-note
# sweep): an empty extraction would run the loop zero times and the
# rider would pass vacuously.
[ -n "$_pg_entfns" ] || _pg_missing="(entry call extraction empty)"
for _fn in $_pg_entfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_missing="$_pg_missing $_fn"
done
if [ -z "$_pg_missing" ]; then
    pass "pairing guard list covers every core call the entry makes (#413)"
else
    fail "core calls in uninstall.sh but absent from the guard:$_pg_missing (#413)"
fi
# completeness rider (helper direction, #452): every function the LIB
# defines must sit in the guard's list too — a helper missing from the
# list is the helper-skew hole the guard-list fix closes. Same boundary
# anchor, same stripped source. The extraction carries an emptiness
# probe (#455 a C2): an empty list would run the loop zero times and
# pass vacuously, and the harness contract puts that probe on the
# caller.
_pg_hmissing=""
_pg_libfns="$(grep -oE '^[A-Za-z_][A-Za-z_0-9]*\(\) \{' "$LIB" | sed 's/() {//' | sort -u)"
[ -n "$_pg_libfns" ] || _pg_hmissing="(lib function extraction empty)"
for _fn in $_pg_libfns; do
    printf '%s\n' "$_pg_src_s" | grep -qE "(^|[[:space:]])$_fn([[:space:];]|\$)" ||
        _pg_hmissing="$_pg_hmissing $_fn"
done
if [ -z "$_pg_hmissing" ]; then
    pass "pairing guard list covers every function the lib defines (#452)"
else
    fail "functions defined by uninstall-core.sh but absent from the guard:$_pg_hmissing (#452, #455 a C2)"
fi

# Cross-lib stub rider (#456), strongest form like the install/update
# twins: every function defined by ANY sh/ lib (ui.sh exempt —
# uninstall sources no ui.sh at all) and CALLED by the entry or the
# core must be DEFINED in uninstall.sh or uninstall-core.sh. This
# entry was already clean (the #455 a Q1 finding's "one surface
# already mitigated": log, browser_bridge_remove and agent_home_sane
# ride pre-source stubs in the entry) — the rider pins it STAYS clean
# (a future core call into an unstubbed lib functions redds here).
_xl_missing=""
UNINSTALL_ENTRY="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/uninstall.sh"
_xl_combined="$(
    live_src "$UNINSTALL_ENTRY"
    live_src "$LIB"
)"
[ -n "$_xl_combined" ] || _xl_missing="(stripped entry+core extraction empty)"
# What THIS RUN sources: the entry's three candidate loops (log,
# wsl-browser-bridge, staged-write) — not the whole sh/ glob, whose
# wrapper-side scripts define shell hooks (ddev(), note()) that are
# not uninstall's callable surface. Token extraction stays
# line-separated: tr -d '[:space:]()' concatenates every definition
# into one token and the loop goes vacuous (the #456 sabotage cycle
# found exactly that on the install twin, L4).
for _xl_rel in opencode-permissions-kit-lib/sh/log.sh \
    opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh \
    opencode-permissions-kit-lib/sh/staged-write.sh; do
    _xl_lib="$SCRIPT_DIR/../../files/$_xl_rel"
    [ -f "$_xl_lib" ] || {
        _xl_missing="$_xl_missing (missing lib $_xl_rel)"
        continue
    }
    for _xl_fn in $(grep -oE '^[[:space:]]*[a-zA-Z_][a-zA-Z0-9_]*\(\)' "$_xl_lib" | tr -d '()'); do
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[^a-zA-Z0-9_])${_xl_fn}([^a-zA-Z0-9_(]|$)" ||
            continue
        printf '%s\n' "$_xl_combined" | grep -qE "(^|[|;[:space:]])${_xl_fn}\(\)" ||
            _xl_missing="$_xl_missing $_xl_fn"
    done
done
if [ -z "$_xl_missing" ]; then
    pass "every lib function entry-or-core calls is stubbed in uninstall.sh/uninstall-core.sh (#456)"
else
    fail "lib functions called but stubbed nowhere in uninstall.sh/uninstall-core.sh:$_xl_missing (#456)"
fi

_unc_pi=$(live_src "$LIB" | grep -c 'python3 -I' || true)
if [ "${_unc_pi:-0}" -ge 1 ]; then
    echo "  ${GREEN}PASS${NC}  tui unregister runs python3 -I ($_unc_pi found) (#249)"
    passed=$((passed + 1))
else
    echo "  ${RED}FAIL${NC}  the tui unregister must run python3 -I (#249)"
    failures=$((failures + 1))
fi

# --- un_git_heal_remove (#671; dev targeting + carrier sweep, #821 U3/G3) ---------
# The section addresses install.conf DEFAULT_USER's gitconfig, NOT the
# invoking user's (U3: a second admin account may run the uninstall;
# the former invoker-read greened "not active" while the developer's
# hooksPath dangled). Reads run at sudo authority; unsets go per
# carrier via sudo -u as the developer, sweeping BOTH carriers for
# kit-owned values (#818 c G1 masked-copy parity) — explicit -f is
# version-independent where native --global is not (G3). Arms drive the
# UN_GH_* seams (sandbox: never a real home, never a real sudo):
# UN_GH_DEV_HOME points at a scratch home, UN_GH_SUDO set-and-empty
# runs git in place with that HOME (the GH_SUDO shape). DRY_RUN=false
# so un_rc_q executes for real; the sudo-hop shapes are driven
# separately through a git-reexecing sudo stub (real reads, recorded
# unsets).
_ghu_run() { # <home> <dev> — the UN_GH_* seams set inside
    (
        HOME="$1"
        DEFAULT_USER="$2"
        UN_GH_DEV_HOME="$1"
        UN_GH_SUDO=""
        DRY_RUN=false
        YES=false
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
}
mkdir -p "$WORK/ghu1" "$WORK/ghu2" "$WORK/ghu3" "$WORK/ghu4/.config/git" \
    "$WORK/ghu5/.config/git"
# Arm 1: the kit's own value in the developer's ~/.gitconfig — unset,
# reported for the conf developer, no masked line over the plain success
# (#818 d G1 parity).
git config --file "$WORK/ghu1/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_ghu_rc=0
_out=$(_ghu_run "$WORK/ghu1" ghu-dev) || _ghu_rc=$?
if [ "${_ghu_rc:-0}" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'core.hooksPath unset (git heal hooks off) for ghu-dev' &&
    printf '%s' "$_out" | grep -qF 'log: git heal hooks: core.hooksPath unset for ghu-dev' &&
    ! grep -qF 'hooksPath' "$WORK/ghu1/.gitconfig" &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy'; then
    pass "git-heal removal: the kit's own core.hooksPath is unset for the conf developer (#671, #821 U3)"
else
    fail "git-heal removal: own-value unset broken (rc=$_ghu_rc out=$_out gc=$(cat "$WORK/ghu1/.gitconfig" 2>/dev/null))"
fi
# Arm 2: a foreign value is named and NEVER touched.
git config --file "$WORK/ghu2/.gitconfig" core.hooksPath /dev/null
_out=$(_ghu_run "$WORK/ghu2" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'foreign value (/dev/null) — left untouched' &&
    grep -qF 'hooksPath = /dev/null' "$WORK/ghu2/.gitconfig" &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy'; then
    pass "git-heal removal: a foreign core.hooksPath stays untouched (#671)"
else
    fail "git-heal removal: foreign leg failed (out=$_out gc=$(cat "$WORK/ghu2/.gitconfig" 2>/dev/null))"
fi
# Arm 3: absent value is a clean no-op.
_out=$(_ghu_run "$WORK/ghu3" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'git heal hooks not active (no core.hooksPath set)' &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy'; then
    pass "git-heal removal: absent value is a clean no-op (#671)"
else
    fail "git-heal removal: absent arm broken (out=$_out)"
fi
# Arm 4 (G3): the kit value carried ONLY in the XDG file (no
# ~/.gitconfig) — unset via explicit -f. The former native --global
# unset is version-dependent here: older gits operate on ~/.gitconfig
# only, the unset failed rc 5 and the printed hint repeated the same
# failing command.
git config --file "$WORK/ghu4/.config/git/config" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(_ghu_run "$WORK/ghu4" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'core.hooksPath unset (git heal hooks off) for ghu-dev' &&
    ! grep -qF 'hooksPath' "$WORK/ghu4/.config/git/config"; then
    pass "git-heal removal: XDG-carried kit value unset via explicit -f (#821 G3)"
else
    fail "git-heal removal: XDG carrier leg failed (out=$_out xdg=$(cat "$WORK/ghu4/.config/git/config" 2>/dev/null))"
fi
# Arm 5 (#818 c G1 parity): a foreign ~/.gitconfig value MASKS a kit
# copy in the XDG carrier — the foreign value stays (#100), the masked
# kit copy is unset (it would resurrect when the mask clears), and the
# masked line names the carrier.
git config --file "$WORK/ghu5/.gitconfig" core.hooksPath /dev/null
git config --file "$WORK/ghu5/.config/git/config" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(_ghu_run "$WORK/ghu5" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'foreign value (/dev/null) — left untouched' &&
    printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from:' &&
    ! grep -qF 'hooksPath' "$WORK/ghu5/.config/git/config" &&
    grep -qF 'hooksPath = /dev/null' "$WORK/ghu5/.gitconfig"; then
    pass "git-heal removal: masked kit copy unset from the XDG carrier, foreign value kept (#821 G3, #818 c G1)"
else
    fail "git-heal removal: masked-copy leg failed (out=$_out gc=$(cat "$WORK/ghu5/.gitconfig" 2>/dev/null)/$(cat "$WORK/ghu5/.config/git/config" 2>/dev/null))"
fi
# Arm 7 (#835 W1): a MULTI-VALUED carrier (duplicate hooksPath lines) —
# the reads go through --get-all with rc 2 attribution: no green
# "not active", the loud WARN names the carrier, nothing unset there
# (git's own --unset refuses a multi-valued key, rc 5), both values
# survive.
mkdir -p "$WORK/ghu7"
printf '[core]\n\thooksPath = /dev/null\n\thooksPath = /usr/local/lib/opencode-permissions-kit/git-heal/hooks\n' \
    >"$WORK/ghu7/.gitconfig"
_out=$(_ghu_run "$WORK/ghu7" ghu-dev) || true
_ghu7_warn_line=$(printf '%s' "$_out" | grep -F 'WARN: core.hooksPath defined more than once in:' || true)
if printf '%s' "$_out" | grep -qF 'WARN: core.hooksPath defined more than once in:' &&
    printf '%s' "$_out" | grep -qF "$WORK/ghu7/.gitconfig" &&
    [ "$(printf '%s\n' "$_ghu7_warn_line" | grep -oF "$WORK/ghu7/.gitconfig" | wc -l)" = 1 ] &&
    ! printf '%s' "$_out" | grep -qF 'not active (no core.hooksPath set)' &&
    [ "$(git config --file "$WORK/ghu7/.gitconfig" --get-all core.hooksPath | wc -l)" = 2 ]; then
    pass "git-heal removal: a multi-valued carrier degrades loud once, no false not-active (#835 W1, #857 a F6)"
else
    fail "git-heal removal: multi-carrier leg failed (out=$_out gc=$(cat "$WORK/ghu7/.gitconfig" 2>/dev/null))"
fi
rm -rf "${WORK:?}/ghu7"
# Arm 8 (#1264): a standing FIFO carrier is refused, never opened. At
# HEAD the UPFRONT gate (uninstall-core.sh, the #1313 a A1 block)
# refuses before the reader and the sweep run — this arm's drive exits
# at the gate; the in-loop collect arms below stay as the between-reads
# defense (the round-a mechanism this arm originally pinned). The WARN
# text is identical at both render sites, which is why the asserts hold
# under either gate. #1313 a B3: no in-suite timeout — a hang blocks a
# LOCAL run until killed; CI's timeout-minutes (test-unit.yml) is the
# only backstop that reds it. GIT_CONFIG_GLOBAL=/dev/null keeps git's OWN
# ambient global-scope lookup off the planted FIFO: _ghu_run sets
# HOME=$1, and every git invocation — including an unrelated -f read —
# opens $HOME/.gitconfig as global scope (probed rc 124 on this exact
# shape; that mechanism is the issue's class live in the harness, not
# in the shipped reader, whose gate refuses the -f operand BEFORE the
# open). The drive's verdict is about the shipped -f reads; the
# ambient lookup is harness noise this spelling silences.
GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_GLOBAL
mkdir -p "${WORK:?}/ghu8/.config/git"
mkfifo "${WORK:?}/ghu8/.gitconfig"
_out=$(_ghu_run "${WORK:?}/ghu8" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'WARN: a gitconfig location is not a regular file in:' &&
    printf '%s' "$_out" | grep -qF "$WORK/ghu8/.gitconfig" &&
    ! printf '%s' "$_out" | grep -qF 'not active (no core.hooksPath set)' &&
    [ -p "${WORK:?}/ghu8/.gitconfig" ]; then
    pass "git-heal removal: a standing FIFO carrier is refused loud, never opened, no false not-active (#1264)"
else
    fail "git-heal removal: standing-FIFO leg failed (out=$_out) (#1264)"
fi
rm -rf "${WORK:?}/ghu8"
# Arm 9 (#1264): the mixed combo — FIFO at the primary + a KIT-OWNED
# value in the regular XDG carrier. At HEAD the upfront gate refuses
# before the merged read and sweep run (nothing read or unset over an
# unrankable home); the asserts key on OUTPUT ROWS, not mechanism, so
# they hold under either gate layering. #1313 a B2: the arm's own
# GIT_CONFIG_GLOBAL guard silences git's ambient lookup (the production
# hazard — git opening the FIFO at the other carrier's position in the
# same home — lives in the shipped code, where the
# gates refuse it), so the pin discriminates through the ASSERTS (the
# masked-row negative + the preserved XDG value), never through a
# hang. Nothing unset in the section, the WARN names the FIFO carrier,
# the XDG kit value stays standing for the re-run.
mkdir -p "${WORK:?}/ghu9/.config/git"
mkfifo "${WORK:?}/ghu9/.gitconfig"
git config --file "${WORK:?}/ghu9/.config/git/config" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
# The XDG value rides a helper: a wrapped `[ x = literal ]` line breaks
# under dash (the newline ends the test command, the RHS executes —
# probed "Permission denied"), so the compare stays single-line.
_un_gh_xdg_v="$(git config --file "${WORK:?}/ghu9/.config/git/config" core.hooksPath 2>/dev/null)"
_out=$(_ghu_run "${WORK:?}/ghu9" ghu-dev) || true
unset GIT_CONFIG_GLOBAL
if printf '%s' "$_out" | grep -qF 'WARN: a gitconfig location is not a regular file in:' &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from:' &&
    ! printf '%s' "$_out" | grep -qF 'not active (no core.hooksPath set)' &&
    [ "$_un_gh_xdg_v" = /usr/local/lib/opencode-permissions-kit/git-heal/hooks ]; then
    pass "git-heal removal: mixed combo — FIFO primary refused, no unset over the unrankable home (#1264)"
else
    fail "git-heal removal: mixed-combo leg failed (out=$_out xdg=$(git config --file "${WORK:?}/ghu9/.config/git/config" core.hooksPath 2>/dev/null)) (#1264)"
fi
rm -rf "${WORK:?}/ghu9"
# Arm 10 (#1313 a A1): the XDG-position hazard the round-a review found
# — kit value in the PRIMARY carrier, standing FIFO at the XDG
# carrier. The merged read takes no XDG fall-through over a rc-0
# primary, so an in-loop guard could not see the refused carrier until
# after the first unset had already opened it; the upfront both-regular
# gate refuses BEFORE any git runs: the WARN renders, the primary kit
# value stays standing (nothing read or unset), no false claims. The
# GIT_CONFIG_GLOBAL guard silences git's own ambient lookup in the
# drive (the asserts discriminate, #1313 a B2 posture).
GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_GLOBAL
mkdir -p "${WORK:?}/ghu10/.config/git"
mkfifo "${WORK:?}/ghu10/.config/git/config"
git config --file "${WORK:?}/ghu10/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
# The primary value rides a helper: a wrapped `[ x = literal ]` line
# breaks under dash (the newline ends the test command, the RHS
# executes) — the compare stays single-line (the #1264 arm-9 probe).
_un_gh10_v="$(git config --file "${WORK:?}/ghu10/.gitconfig" core.hooksPath 2>/dev/null)"
_out=$(_ghu_run "${WORK:?}/ghu10" ghu-dev) || true
unset GIT_CONFIG_GLOBAL
if printf '%s' "$_out" | grep -qF 'WARN: a gitconfig location is not a regular file in:' &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from:' &&
    ! printf '%s' "$_out" | grep -qF 'not active (no core.hooksPath set)' &&
    [ "$_un_gh10_v" = /usr/local/lib/opencode-permissions-kit/git-heal/hooks ] &&
    [ -p "${WORK:?}/ghu10/.config/git/config" ]; then
    pass "git-heal removal: XDG-position FIFO refuses UPFRONT — the primary kit value untouched, nothing run (#1313 a A1)"
else
    fail "git-heal removal: XDG-position upfront leg failed (out=$_out gc=$(git config --file "${WORK:?}/ghu10/.gitconfig" core.hooksPath 2>/dev/null)) (#1313 a A1)"
fi
rm -rf "${WORK:?}/ghu10"
# Arm 11 (#1313 b D1): BOTH carriers non-regular — the display
# accumulator must keep the two paths SEPARATED on the WARN/log rows
# (the no-separator dq-splice form rendered one mashed fake path).
# Directories as carriers: the gate collects, nothing runs (no git
# invocation in this drive — the gate returns first), so no ambient
# guard is needed. Asserts: each sanitized path individually greppable
# (the space separator makes both matchable), no false claims.
mkdir -p "${WORK:?}/ghu11/.config/git/config" "${WORK:?}/ghu11/.gitconfig"
_out=$(_ghu_run "${WORK:?}/ghu11" ghu-dev) || true
# The discriminator is the SPACE-SEPARATED two-path sequence: a
# no-separator accumulator still contains each path as a substring
# (probed — the first round of this assert stayed green over the mashed
# render), only the joined form matches both paths with the separator.
if printf '%s' "$_out" | grep -qF 'WARN: a gitconfig location is not a regular file in:' &&
    printf '%s' "$_out" | grep -qF "${WORK:?}/ghu11/.gitconfig ${WORK:?}/ghu11/.config/git/config" &&
    ! printf '%s' "$_out" | grep -qF "${WORK:?}/ghu11/.gitconfig${WORK:?}/ghu11" &&
    ! printf '%s' "$_out" | grep -qF 'not active (no core.hooksPath set)' &&
    ! printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from:'; then
    pass "git-heal removal: both carriers non-regular — both paths render separated, nothing run (#1313 b D1)"
else
    fail "git-heal removal: two-carrier separator leg failed (out=$_out) (#1313 b D1)"
fi
rm -rf "${WORK:?}/ghu11"
# #1313 a A1 source pin: the upfront collection gate rides the source
# (the in-loop arms alone cannot guard the first unset — the finding).
# The `_un_gh_c` loop var is unique to the upfront gate (the sweep uses
# `_un_gh_f`), so the needle is 1-hit live code, never its own line.
check_live "the upfront ambient-lookup gate collects BEFORE any git (#1313 a A1)" \
    "$LIB" -qF 'for _un_gh_c in "$_un_gh_home/.gitconfig" "$_un_gh_home/.config/git/config"; do'
# #1264: the reader's own rc-3 contract, behavioral (the doctor twin's
# B3 shape) — absent stays rc 1, an existing non-regular carrier is rc
# 3, a regular carrier still reads. UN_GH_SUDO set-and-empty keeps the
# reads in place (never a real sudo); HOME here holds no planted
# carrier, so git's ambient lookup stays regular.
(
    . "$LIB"
    UN_GH_SUDO=""
    export UN_GH_SUDO
    _ghf="$WORK/ghu-rt"
    mkdir -p "$_ghf"
    _v=0
    _un_gh_cfgread "$_ghf/absent" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "1" ] && echo UN-GH-ABSENT-RC1-OK
    mkfifo "$_ghf/fifo"
    _v=0
    _un_gh_cfgread "$_ghf/fifo" >/dev/null 2>&1 || _v=$?
    [ "$_v" = "3" ] && echo UN-GH-FIFO-RC3-OK
    git config --file "$_ghf/gc" core.hooksPath /kit/hooks
    [ "$(_un_gh_cfgread "$_ghf/gc")" = "/kit/hooks" ] && echo UN-GH-REGULAR-OK
    exit 0
) >"$WORK/un-gh-rt.out" 2>&1 || true
_un_gh_rt=0
for _want in UN-GH-ABSENT-RC1-OK UN-GH-FIFO-RC3-OK UN-GH-REGULAR-OK; do
    grep -q "$_want" "$WORK/un-gh-rt.out" && _un_gh_rt=$((_un_gh_rt + 1))
done
[ "$_un_gh_rt" -eq 3 ] && pass "un_gh_cfgread rc contract: absent 1 / FIFO 3 / regular reads (#1264)"
[ "$_un_gh_rt" -eq 3 ] ||
    fail "un_gh_cfgread rc contract (ok=$_un_gh_rt/3, $(cat "$WORK/un-gh-rt.out")) (#1264)"
# #1264 source pins: the reader's refusal gate, the sweep's collect arm
# and the WARN block anchor the behavioral legs above.
check_live "un_gh_cfgread refuses an existing non-regular carrier rc 3 (#1264)" \
    "$LIB" -qF 'if [ -e "$1" ] && [ ! -f "$1" ]; then'
check_live "the sweep collects a non-regular carrier loud (#1264)" \
    "$LIB" -qF '_un_gh_nonreg="$_un_gh_nonreg $_un_gh_f"'
check_live "the non-regular WARN block rides the source (#1264)" \
    "$LIB" -qF 'WARN: a gitconfig location is not a regular file in:'
check_live "the safe.directory section's home-class gate row rides the source (#1264)" \
    "$LIB" -qF 'WARN: an agent gitconfig location is not a regular file in:'
# (the sweep's unset-skip gate is behaviorally pinned by the mixed-combo
# arm above: its XDG kit-value-presence assert reddens on a gate
# deletion — a source pin here would either double-count a shared
# literal or pin a comment line, the rider-inversion class.)
# Arm 6 (U3 discriminator): WITHOUT the in-place seam the unset goes
# through the sudo hop AS THE CONF DEVELOPER — a sudo stub re-execs the
# real git for reads (so the merged read sees the real value) and
# records --unset argv. The recorded line must name -u ghu-dev with the
# resolved scratch HOME, never the invoking user.
mkdir -p "$WORK/ghu6/bin" "$WORK/ghu6/home"
git config --file "$WORK/ghu6/home/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
GHU_SUDO_LOG="$WORK/ghu6/sudo.log"
: >"$GHU_SUDO_LOG"
# PATH stub reaching the real binary (conventions "Quoting-aware test
# machinery"): UNQUOTED delimiter, every $ escaped, exec via PATH (the
# driver's controlled PATH enumerates the real git).
cat >"$WORK/ghu6/bin/sudo" <<EOF
#!/bin/sh
case " \$* " in
    *--unset*)
        printf '%s\n' "\$*" >>"\$GHU_SUDO_LOG"
        exit 0
        ;;
esac
shift
exec git "\$@"
EOF
chmod 755 "$WORK/ghu6/bin/sudo"
_out=$(
    (
        HOME="$WORK/ghu6/home"
        DEFAULT_USER="ghu-dev"
        UN_GH_DEV_HOME="$WORK/ghu6/home"
        PATH="$WORK/ghu6/bin:/usr/bin:/bin"
        DRY_RUN=false
        unset UN_GH_SUDO
        export HOME DEFAULT_USER UN_GH_DEV_HOME PATH DRY_RUN GHU_SUDO_LOG
        log() { :; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || true
if grep -qF -- "-u ghu-dev env HOME=$WORK/ghu6/home git config -f $WORK/ghu6/home/.gitconfig --unset core.hooksPath" "$GHU_SUDO_LOG" &&
    ! grep -qF -- "-u $(id -un) " "$GHU_SUDO_LOG" &&
    printf '%s' "$_out" | grep -qF 'core.hooksPath unset (git heal hooks off) for ghu-dev'; then
    pass "git-heal removal: unset runs as the conf developer via sudo -u, never the invoker (#821 U3)"
else
    fail "git-heal removal: sudo-hop leg failed (out=$_out log=$(cat "$GHU_SUDO_LOG" 2>/dev/null))"
fi
# Arm 7 (G3 hint): a REFUSED unset warns and the manual hint names the
# version-independent -f form per carrier — never the --global command
# that failed the same way.
mkdir -p "$WORK/ghu7/bin" "$WORK/ghu7/home"
git config --file "$WORK/ghu7/home/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
GHU_SUDO_LOG="$WORK/ghu7/sudo.log"
: >"$GHU_SUDO_LOG"
cat >"$WORK/ghu7/bin/sudo" <<EOF
#!/bin/sh
case " \$* " in
    *--unset*)
        printf '%s\n' "\$*" >>"\$GHU_SUDO_LOG"
        exit 1
        ;;
esac
shift
exec git "\$@"
EOF
chmod 755 "$WORK/ghu7/bin/sudo"
_out=$(
    (
        HOME="$WORK/ghu7/home"
        DEFAULT_USER="ghu-dev"
        UN_GH_DEV_HOME="$WORK/ghu7/home"
        PATH="$WORK/ghu7/bin:/usr/bin:/bin"
        DRY_RUN=false
        unset UN_GH_SUDO
        export HOME DEFAULT_USER UN_GH_DEV_HOME PATH DRY_RUN GHU_SUDO_LOG
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'WARN: could not unset core.hooksPath' &&
    printf '%s' "$_out" | grep -qF "git config -f $WORK/ghu7/home/.gitconfig --unset core.hooksPath" &&
    printf '%s' "$_out" | grep -qF "git config -f $WORK/ghu7/home/.config/git/config --unset core.hooksPath" &&
    ! printf '%s' "$_out" | grep -qF -- '--global' &&
    printf '%s' "$_out" | grep -qF 'log: git heal hooks: core.hooksPath unset FAILED' &&
    grep -qF 'hooksPath' "$WORK/ghu7/home/.gitconfig"; then
    pass "git-heal removal: refused unset warns, hint names the -f form per carrier (#821 G3)"
else
    fail "git-heal removal: failed-unset hint leg failed (out=$_out)"
fi
# Arm 8 (degrade, folded into the shape gate — #834 a S1): DEFAULT_USER
# empty — loud WARN (sanitized diagnostic), non-fatal, no gitconfig
# touched.
_ghu_rc=0
_out=$(
    (
        HOME="$WORK/ghu3"
        DEFAULT_USER=""
        UN_GH_DEV_HOME="$WORK/ghu3"
        UN_GH_SUDO=""
        DRY_RUN=false
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO DRY_RUN
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || _ghu_rc=$?
if [ "${_ghu_rc:-0}" = 0 ] &&
    printf '%s' "$_out" | grep -qF "WARN: invalid developer name in install.conf ('')" &&
    printf '%s' "$_out" | grep -qF 'log: git heal hooks: invalid DEFAULT_USER'; then
    pass "git-heal removal: empty DEFAULT_USER degrades loud and non-fatal (#834 a S1)"
else
    fail "git-heal removal: empty-DEFAULT_USER leg failed (rc=$_ghu_rc out=$_out)"
fi
# Arm 8b (S1 discriminator): a dash-leading name is REFUSED by the shape
# gate before any sudo/getent argv — loud WARN, non-fatal.
_ghu_rc=0
_out=$(
    (
        HOME="$WORK/ghu3"
        DEFAULT_USER="-weird"
        UN_GH_DEV_HOME="$WORK/ghu3"
        UN_GH_SUDO=""
        DRY_RUN=false
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO DRY_RUN
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || _ghu_rc=$?
if [ "${_ghu_rc:-0}" = 0 ] &&
    printf '%s' "$_out" | grep -qF "WARN: invalid developer name in install.conf ('-weird')" &&
    printf '%s' "$_out" | grep -qF 'log: git heal hooks: invalid DEFAULT_USER (-weird)'; then
    pass "git-heal removal: dash-leading DEFAULT_USER refused by the shape gate (#834 a S1)"
else
    fail "git-heal removal: dash-leading DEFAULT_USER leg failed (rc=$_ghu_rc out=$_out)"
fi
# Arm 8c (S2 discriminator): a newline-bearing DEFAULT_USER must not
# forge transcript lines — the sanitized diagnostic keeps the output at
# exactly the section's own line count (one WARN, one hint block).
_ghu_rc=0
_out=$(
    (
        HOME="$WORK/ghu3"
        DEFAULT_USER="$(printf 'bad\nname')"
        UN_GH_DEV_HOME="$WORK/ghu3"
        UN_GH_SUDO=""
        DRY_RUN=false
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO DRY_RUN
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || _ghu_rc=$?
if [ "${_ghu_rc:-0}" = 0 ] &&
    printf '%s' "$_out" | grep -qF "WARN: invalid developer name in install.conf ('bad?name')" &&
    [ "$(printf '%s\n' "$_out" | grep -cF 'bad?name')" -eq 2 ] &&
    ! printf '%s' "$_out" | grep -q '^name'; then
    pass "git-heal removal: newline-bearing DEFAULT_USER echoed sanitized (#834 a S2)"
else
    fail "git-heal removal: sanitized-echo leg failed (rc=$_ghu_rc out=$_out)"
fi
# Arm 9 (degrade): the developer has no resolvable home (real getent on
# a nonexistent name — the one arm WITHOUT the home seam) — loud WARN,
# non-fatal.
_ghu_rc=0
_out=$(
    (
        HOME="$WORK/ghu3"
        DEFAULT_USER="opk-ghu-nosuch-9f3"
        UN_GH_SUDO=""
        DRY_RUN=false
        unset UN_GH_DEV_HOME
        export HOME DEFAULT_USER UN_GH_SUDO DRY_RUN
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || _ghu_rc=$?
if [ "${_ghu_rc:-0}" = 0 ] &&
    printf '%s' "$_out" | grep -qF 'WARN: no home for opk-ghu-nosuch-9f3' &&
    printf '%s' "$_out" | grep -qF 'log: git heal hooks: no home for opk-ghu-nosuch-9f3'; then
    pass "git-heal removal: unresolvable dev home degrades loud and non-fatal (#821 U3)"
else
    fail "git-heal removal: no-home leg failed (rc=$_ghu_rc out=$_out)"
fi
# Arm 10 ([DRY]): the intended unset is echoed with the REAL command
# shape (never the helper name, the un_projects_revert house rule), the
# success line reports the intended outcome, and the file is untouched.
mkdir -p "$WORK/ghu8"
git config --file "$WORK/ghu8/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(
    (
        HOME="$WORK/ghu8"
        DEFAULT_USER="ghu-dev"
        UN_GH_DEV_HOME="$WORK/ghu8"
        UN_GH_SUDO=""
        DRY_RUN=true
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO
        log() { :; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF "[DRY] sudo -u ghu-dev env HOME=$WORK/ghu8 git config -f $WORK/ghu8/.gitconfig --unset core.hooksPath" &&
    printf '%s' "$_out" | grep -qF 'core.hooksPath unset (git heal hooks off) for ghu-dev' &&
    grep -qF 'hooksPath' "$WORK/ghu8/.gitconfig"; then
    pass "git-heal removal: dry run echoes the real unset shape, file untouched (#211 b W1)"
else
    fail "git-heal removal: dry-run leg failed (out=$_out gc=$(cat "$WORK/ghu8/.gitconfig" 2>/dev/null))"
fi
# Arm 12 (#921): a control byte in the RESOLVED HOME (the un-gated getent
# probe class) rides the [DRY] row as the '?' mapping, never raw — the
# display copies scrub the home AND the carrier path it derives (the
# `_un_gh_f` operand interpolates the same bytes). ESC bytes are legal in
# scratch dir names, so the fixture is a REAL ESC-named home: the reads
# must reach the carrier for the [DRY] row to fire at all, and the
# scrubbed rendering must survive that real path handling.
GHU10_HOME="$WORK/ghu10/ghux$(printf '\033')y"
mkdir -p "$GHU10_HOME"
git config --file "$GHU10_HOME/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(
    (
        HOME="$GHU10_HOME"
        DEFAULT_USER="ghu-dev"
        UN_GH_DEV_HOME="$GHU10_HOME"
        UN_GH_SUDO=""
        DRY_RUN=true
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO DRY_RUN
        log() { :; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF "[DRY] sudo -u ghu-dev env HOME=$WORK/ghu10/ghux?y git config -f $WORK/ghu10/ghux?y/.gitconfig --unset core.hooksPath" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: control-byte home renders scrubbed in the [DRY] row (#921)"
else
    fail "git-heal removal: [DRY] sanitize leg failed (out=$_out)"
fi
# Arm 11 (#818 b G2 row on the uninstall copy, #834 a Q3/T1): an
# EXPLICITLY EMPTY primary carrier (the hooks-disable idiom) MASKS a kit
# copy in the XDG carrier — "not active" + the masked line, the XDG copy
# unset, the empty primary kept byte-exact.
mkdir -p "$WORK/ghu9/.config/git"
git config --file "$WORK/ghu9/.gitconfig" core.hooksPath ""
git config --file "$WORK/ghu9/.config/git/config" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(_ghu_run "$WORK/ghu9" ghu-dev) || true
if printf '%s' "$_out" | grep -qF 'git heal hooks not active (no core.hooksPath set)' &&
    printf '%s' "$_out" | grep -qF 'masked kit-owned copy unset from:' &&
    ! grep -q 'hooksPath' "$WORK/ghu9/.config/git/config" &&
    grep -q '^[[:space:]]*hooksPath = *$' "$WORK/ghu9/.gitconfig"; then
    pass "git-heal removal: explicit-empty primary masks XDG kit copy, masked line fires (#818 b G2, #834 a Q3)"
else
    fail "git-heal removal: empty-primary masking leg failed (out=$_out gc=$(cat "$WORK/ghu9/.gitconfig" 2>/dev/null)/$(cat "$WORK/ghu9/.config/git/config" 2>/dev/null))"
fi
# Static pins over the load-bearing shapes (comment-stripped,
# conventions "Source-counting pins").
check_live "git-heal removal: unsets run as the conf developer via sudo -u (#821 U3)" \
    "$LIB" -qF 'sudo -u "$DEFAULT_USER" env HOME="$_un_gh_home" git config -f "$1" --unset core.hooksPath'
check_live "git-heal removal: reads run at sudo authority (developer-blind home, the #198 a W1 class)" \
    "$LIB" -qF 'sudo git config -f "$1" --get-all core.hooksPath 2>/dev/null'
check_live "git-heal removal: BOTH carriers swept for kit-owned values (#821 G3)" \
    "$LIB" -qF 'for _un_gh_f in "$_un_gh_home/.gitconfig" "$_un_gh_home/.config/git/config"; do'
check_live "git-heal removal: failed-unset hint names the -f form for the PRIMARY carrier, never --global (#821 G3; the XDG carrier rides the #921 hint pin above — this needle is byte-identical with the #921 PRIMARY-carrier hint pin, the two red together by design, stated redundancy)" \
    "$LIB" -qF 'git config -f $_un_gh_home_disp/.gitconfig --unset core.hooksPath'
check_live "git-heal removal: dev home resolved via getent (relocated homes), seam first" \
    "$LIB" -qF '_un_gh_home="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"'
check_live "uninstall strips the kit-set project-root sticky (#821 U9)" \
    "$LIB" -qF 'un_rc_q "chmod -t" sudo chmod -t "$root"'
check_live "uninstall summary offers the legacy untagged PATH literal grep (#834 a A1)" \
    "$UNINSTALL" -qF 'export PATH=\"/usr/local/bin:\$PATH\"'
check_live "the DEFAULT_USER shape gate diagnostic exists — behavior pinned by arms 8/8b/8c (#834 a S1; the sibling gate's message differs, so this literal is single-producer)" \
    "$LIB" -qF 'invalid developer name in install.conf'
# F17: the gate-emptied name must NOT walk the degenerate /home/ fallback —
# the skip is source-pinned (the function's real-tree [ -x ] gate keeps a
# behavioral drive out of the sandbox; #857 a F17).
check_live "tui plugins: the gate-emptied developer skips recorded, never the junk-home walk (#857 a F17)" \
    "$LIB" -qF 'developer config cleanup skipped'

# --- pr-00977 a Q2: the dev plugin-removal entry gates like its twins -------
# The same real-tree [ -x ] gate keeps behavioral drives out of the sandbox
# (#857 a F17 rationale above) — the gate wiring is source-pinned here; the
# walker mechanics carry their own behavioral pins (test-staged-write 6b,
# test-tui-mode dev drives). The #456 used-set rider above enforces the
# stub side automatically (dev_home_sane is now a called lib function).
check_live "tui plugins: the dev entry gates through dev_home_sane (#977 a Q2)" \
    "$LIB" -qF 'dev_home_sane "$_un_dev_home" "$_un_dir"'
check_live "tui plugins: the plugins leaves are [ -L ]-checked on both entries (#977 a Q2)" \
    "$LIB" -qF '[ -L "$_un_dir/plugins" ] || [ -L "$_un_dir/plugins/opencode-permissions-kit" ]'
check_live "tui plugins: the dev-entry skip row names the developer-home chain (#977 a Q2)" \
    "$LIB" -qF 'symlink in the developer-home chain to $_un_dir'
check_live "tui plugins: the entry stubs the dev walker for the legacy-lib direction (#977 a Q2)" \
    "$UNINSTALL" -qF 'dev_home_sane() { return 0; }'
# The blanket trust sentence the #960 family narrowed must stay gone from
# the uninstall loop comment (the tui-plugin/staged-write mentions QUOTE
# the narrowing; uninstall-core cited it as standing truth). RAW file grep
# via check_absent — the regression class is a full-line COMMENT, which
# live_src's strip would delete before the grep and let pass green
# (#977 b BS1: the round-a live_src form was blind to exactly that).
check_absent "uninstall-core: no blanket dev-home trust citation remains, raw file sees comments (#977 a Q2, #977 b BS1)" \
    "$LIB" -qF 'the developer side is trusted'

# --- un_safe_directory_remove (#924 U1): the agent gitconfig grant ---------------
# install/update ensure `safe.directory '*'` in the AGENT's global gitconfig
# (issue #17); uninstall never removed it — on the kept-user arms (the
# user-removal prompt declined, userdel failed) the account survives with a
# trust-every-repo grant the kit installed. The section sweeps BOTH carriers
# with explicit -f (the #818 a G2 discipline), kit-owned values only:
# `--unset-all safe.directory '^\*$'` takes exactly the `*` values (probed
# git 2.56.1: a bare '*' is an invalid pattern rc 6; an unanchored '[*]'
# would also take foreign values that merely CONTAIN an asterisk), foreign
# entries survive.
# Harness: UN_SD_AGENT_HOME points at a scratch home, UN_SD_SUDO
# set-and-empty runs the command in place (the UN_GH_SUDO shape). id is
# stubbed — the section gates on the agent account existing, and the
# sandbox must not depend on the host carrying one.
_sd_run() { # <home> — the UN_SD_* seams set inside
    (
        UN_SD_AGENT_HOME="$1"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=false
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
}
mkdir -p "$WORK/sd1/.config/git" "$WORK/sd2/.config/git" "$WORK/sd3" \
    "$WORK/sd5" "$WORK/sd7"
# Arm 1: kit '*' (added twice — unset-all must take BOTH) plus foreign
# entries and an unrelated key in ~/.gitconfig, kit '*' in the XDG
# carrier: every '*' gone from both carriers, the foreign entries (an
# asterisk-bearing `a*b` value included — the anchored regex must not
# take it, an unanchored '[*]' would) and the other key byte-intact.
git config --file "$WORK/sd1/.gitconfig" --add safe.directory '*'
git config --file "$WORK/sd1/.gitconfig" --add safe.directory '*'
git config --file "$WORK/sd1/.gitconfig" --add safe.directory "$WORK/sd1/trusted"
git config --file "$WORK/sd1/.gitconfig" --add safe.directory 'a*b'
git config --file "$WORK/sd1/.gitconfig" init.defaultBranch main
git config --file "$WORK/sd1/.config/git/config" --add safe.directory '*'
_out=$(_sd_run "$WORK/sd1") || true
if printf '%s' "$_out" | grep -qF 'git safe.directory '"'"'*'"'"' removed from:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd1/.gitconfig" &&
    printf '%s' "$_out" | grep -qF "$WORK/sd1/.config/git/config" &&
    [ "$(git config --file "$WORK/sd1/.gitconfig" --get-all safe.directory 2>/dev/null)" = "$(printf '%s\n%s' "$WORK/sd1/trusted" 'a*b')" ] &&
    [ "$(git config --file "$WORK/sd1/.gitconfig" init.defaultBranch)" = "main" ] &&
    ! grep -q 'safe' "$WORK/sd1/.config/git/config" &&
    printf '%s' "$_out" | grep -qF 'log: git safe.directory '"'"'*'"'"' removed for opencode'; then
    pass "safe.directory removal: every kit '*' unset from both carriers, foreign entries + other keys survive (#924 U1)"
else
    fail "safe.directory removal: both-carrier sweep broken (out=$_out gc=$(cat "$WORK/sd1/.gitconfig" 2>/dev/null))"
fi
# Arm 2: kit value ONLY in the XDG carrier (no ~/.gitconfig) — the
# version-dependent --global write landed there; explicit -f still unsets.
git config --file "$WORK/sd2/.config/git/config" --add safe.directory '*'
git config --file "$WORK/sd2/.config/git/config" --add safe.directory "$WORK/sd2/own"
_out=$(_sd_run "$WORK/sd2") || true
if printf '%s' "$_out" | grep -qF 'removed from:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd2/.config/git/config" &&
    [ "$(git config --file "$WORK/sd2/.config/git/config" --get-all safe.directory 2>/dev/null)" = "$WORK/sd2/own" ]; then
    pass "safe.directory removal: XDG-carried kit value unset via explicit -f (#924 U1, the #821 G3 class)"
else
    fail "safe.directory removal: XDG-carrier leg failed (out=$_out xdg=$(cat "$WORK/sd2/.config/git/config" 2>/dev/null))"
fi
# Arm 3: foreign entries only — clean "not set", the file byte-untouched
# (the probe-first guard must not run an unset that git would answer rc 5).
git config --file "$WORK/sd3/.gitconfig" --add safe.directory "$WORK/sd3/own"
cp "$WORK/sd3/.gitconfig" "$WORK/sd3/before"
_out=$(_sd_run "$WORK/sd3") || true
if printf '%s' "$_out" | grep -qF 'git safe.directory not set for opencode (nothing to remove)' &&
    cmp -s "$WORK/sd3/before" "$WORK/sd3/.gitconfig" &&
    printf '%s' "$_out" | grep -qF 'log: git safe.directory: not set for opencode'; then
    pass "safe.directory removal: foreign-only carrier is a clean byte-untouched no-op (#924 U1)"
else
    fail "safe.directory removal: not-set leg broken (out=$_out gc=$(cat "$WORK/sd3/.gitconfig" 2>/dev/null))"
fi
# Arm 4: the agent account does not exist (real id, a name no host
# carries) — the quiet gate, no gitconfig touched.
_out=$(
    (
        UN_SD_AGENT_HOME="$WORK/sd5"
        UN_SD_SUDO=""
        OPENCODE_USER="sd-no-such-user-924"
        DRY_RUN=false
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF "User 'sd-no-such-user-924' does not exist — no agent gitconfig to clean" &&
    printf '%s' "$_out" | grep -qF 'log: git safe.directory: agent user missing'; then
    pass "safe.directory removal: missing agent account is a recorded quiet gate (#924 U1)"
else
    fail "safe.directory removal: missing-user gate broken (out=$_out)"
fi
# Arm 5: DRY_RUN — the [DRY] echo names the REAL command shape (the
# un_projects_revert house rule), the carrier stays byte-identical.
mkdir -p "$WORK/sd6"
git config --file "$WORK/sd6/.gitconfig" --add safe.directory '*'
cp "$WORK/sd6/.gitconfig" "$WORK/sd6/before"
_out=$(
    (
        UN_SD_AGENT_HOME="$WORK/sd6"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=true
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF "  [DRY] sudo -u opencode -H git -C / config -f $WORK/sd6/.gitconfig --unset-all safe.directory" &&
    cmp -s "$WORK/sd6/before" "$WORK/sd6/.gitconfig" &&
    printf '%s' "$_out" | grep -qF 'removed from:'; then
    pass "safe.directory removal: dry run names the real command shape, carrier byte-untouched (#924 U1)"
else
    fail "safe.directory removal: dry leg failed (out=$_out gc=$(cat "$WORK/sd6/.gitconfig" 2>/dev/null))"
fi
# Arm 6 (the L1 false-clean the smoke probe caught): an EXISTING carrier
# whose read dies is an UNPROVEN state — WARN, never "not set" (#198 a W1:
# a blinded read must not turn an active grant into a false clean).
mkdir -p "$WORK/sd7/bin"
git config --file "$WORK/sd7/.gitconfig" --add safe.directory '*'
printf '#!/bin/sh\ncase " $* " in *" --get-all "*) exit 3 ;; esac\nexec /usr/bin/git "$@"\n' \
    >"$WORK/sd7/bin/git"
chmod 755 "$WORK/sd7/bin/git"
_out=$(
    (
        UN_SD_AGENT_HOME="$WORK/sd7"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=false
        PATH="$WORK/sd7/bin:/usr/bin:/bin"
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN PATH
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'WARN: could not read the agent gitconfig:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd7/.gitconfig" &&
    printf '%s' "$_out" | grep -qF 'state there is unproven' &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    grep -q 'safe' "$WORK/sd7/.gitconfig"; then
    pass "safe.directory removal: a dead carrier read WARNs unproven, no false not-set (#924 U1)"
else
    fail "safe.directory removal: dead-carrier leg failed (out=$_out gc=$(cat "$WORK/sd7/.gitconfig" 2>/dev/null))"
fi
rm -rf "${WORK:?}/sd7"
# Arm 7: a refused unset — the WARN carries the manual exact-value form
# per carrier and the not-set claim stays silent (the grant WAS there).
mkdir -p "$WORK/sd8/bin"
git config --file "$WORK/sd8/.gitconfig" --add safe.directory '*'
printf '#!/bin/sh\ncase " $* " in *" --unset-all "*) exit 4 ;; esac\nexec /usr/bin/git "$@"\n' \
    >"$WORK/sd8/bin/git"
chmod 755 "$WORK/sd8/bin/git"
_out=$(
    (
        UN_SD_AGENT_HOME="$WORK/sd8"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=false
        PATH="$WORK/sd8/bin:/usr/bin:/bin"
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN PATH
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'WARN: could not remove git safe.directory' &&
    printf '%s' "$_out" | grep -qF "git config -f $WORK/sd8/.gitconfig --unset-all safe.directory" &&
    printf '%s' "$_out" | grep -qF "git config -f $WORK/sd8/.config/git/config --unset-all safe.directory" &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    printf '%s' "$_out" | grep -qF 'log: git safe.directory removal FAILED'; then
    pass "safe.directory removal: refused unset warns with the exact-value manual form, no not-set claim (#924 U1)"
else
    fail "safe.directory removal: failed-unset leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/sd8"
# Arm 9 (#941 a A1): an unsearchable HOME — the classification walk
# cannot LOOK, both carriers dead-list, the WARN names them and NO
# clean claim fires (the false-clean the finding caught). The mode is
# restored immediately so the scratch registry can delete the tree.
mkdir -p "$WORK/sd9/home/.config/git"
git config --file "$WORK/sd9/home/.gitconfig" --add safe.directory '*'
chmod 000 "$WORK/sd9/home"
_out=$(_sd_run "$WORK/sd9/home") || true
chmod 755 "$WORK/sd9/home"
if printf '%s' "$_out" | grep -qF 'WARN: could not read the agent gitconfig:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd9/home/.gitconfig" &&
    printf '%s' "$_out" | grep -qF 'state there is unproven' &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    ! printf '%s' "$_out" | grep -qF 'removed from:'; then
    pass "safe.directory removal: an unsearchable home dead-lists both carriers, no clean claim (#941 a A1)"
else
    fail "safe.directory removal: unsearchable-home leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/sd9"
# Arm 9-bis (#1264): a standing FIFO carrier — git refuses to run under
# this home at all (its startup opens every global-scope carrier of the
# home over -H; probed rc 124 over a standing FIFO), so the section
# skips walk, reads and unsets: the unproven WARN names the carrier,
# the not-set and removed claims stay silent, the XDG kit value stays
# standing. In-place seam (UN_SD_SUDO): HOME here is the runner's real
# home, the ambient lookup never sees the fixture FIFO.
mkdir -p "${WORK:?}/sd10/.config/git"
mkfifo "${WORK:?}/sd10/.gitconfig"
git config --file "${WORK:?}/sd10/.config/git/config" --add safe.directory '*'
_out=$(_sd_run "${WORK:?}/sd10") || true
if printf '%s' "$_out" | grep -qF 'WARN: an agent gitconfig location is not a regular file in:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd10/.gitconfig" &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    ! printf '%s' "$_out" | grep -qF 'removed from:' &&
    [ "$(git config --file "${WORK:?}/sd10/.config/git/config" --get-all safe.directory 2>/dev/null)" = '*' ]; then
    pass "safe.directory removal: a standing FIFO carrier skips the whole section loud, unproven state (#1264)"
else
    fail "safe.directory removal: standing-FIFO leg failed (out=$_out) (#1264)"
fi
rm -rf "${WORK:?}/sd10"
# Arm 10 (#941 a A1 intermediate + #941 a A2): an existing but
# unsearchable INTERMEDIATE component (.config 000) dead-lists only the
# XDG carrier while the readable sibling classifies fine — and the dead
# carrier SUPPRESSES the "not set" claim (A2: the clean line must not
# ride alongside the unproven WARN).
mkdir -p "$WORK/sd10/home/.config/git"
git config --file "$WORK/sd10/home/.gitconfig" --add safe.directory "$WORK/sd10/own"
git config --file "$WORK/sd10/home/.config/git/config" --add safe.directory '*'
chmod 000 "$WORK/sd10/home/.config"
_out=$(_sd_run "$WORK/sd10/home") || true
chmod 755 "$WORK/sd10/home/.config"
if printf '%s' "$_out" | grep -qF 'WARN: could not read the agent gitconfig:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd10/home/.config/git/config" &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    ! printf '%s' "$_out" | grep -qF 'removed from:'; then
    pass "safe.directory removal: unsearchable intermediate dead-lists the XDG carrier, claim suppressed (#941 a A1, A2)"
else
    fail "safe.directory removal: unsearchable-intermediate leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/sd10"
# Arm 11 (#941 a A3): no resolvable home (getent fails for the name; the
# home seam unset) — the loud recorded skip, never a /home fallback
# sweep, no claims, no probes.
_out=$(
    (
        UN_SD_SUDO=""
        OPENCODE_USER="sd-nohome-924"
        DRY_RUN=false
        unset UN_SD_AGENT_HOME
        export UN_SD_SUDO OPENCODE_USER DRY_RUN
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'WARN: no home for sd-nohome-924 — cannot address their gitconfig.' &&
    printf '%s' "$_out" | grep -qF 'log: git safe.directory: no home for sd-nohome-924' &&
    ! printf '%s' "$_out" | grep -qF 'not set' &&
    ! printf '%s' "$_out" | grep -qF 'removed from'; then
    pass "safe.directory removal: unresolvable home is a loud recorded skip, never a fallback sweep (#941 a A3)"
else
    fail "safe.directory removal: no-home leg failed (out=$_out)"
fi
# Arm 12 (#941 b D3): a probe that DIES (rc >= 2 — stat error, infra
# failure) is UNPROVEN — dead-listed, never folded into "missing". The
# classification probes run as the COMMAND `test`, so a subshell
# `test()` function shadows the builtin (PATH stubs cannot — the
# builtin wins over PATH) and answers rc 2 on everything: both
# carriers dead-listed, WARN, no claims. The section's own `[ ... ]`
# uses are a different builtin and stay live. The carrier carries an
# ACTIVE grant (planted like sd9, #970 T3): the dead probes must read
# the active grant as unproven — never missing, never clean — the D3
# scenario as instantiated (the arm previously ran over an ABSENT
# carrier, the weaker shape).
mkdir -p "$WORK/sd11/home/.config/git"
git config --file "$WORK/sd11/home/.gitconfig" --add safe.directory '*'
_out=$(
    (
        UN_SD_AGENT_HOME="$WORK/sd11/home"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=false
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN
        id() { return 0; }
        test() { return 2; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
if printf '%s' "$_out" | grep -qF 'WARN: could not read the agent gitconfig:' &&
    printf '%s' "$_out" | grep -qF "$WORK/sd11/home/.gitconfig" &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    ! printf '%s' "$_out" | grep -qF 'removed from:' &&
    [ "$(git config --file "$WORK/sd11/home/.gitconfig" --get-all safe.directory 2>/dev/null)" = '*' ]; then
    pass "safe.directory removal: probe death (rc>=2) is unproven, never missing — the active grant stays unclaimed (#941 b D3; planted grant, #970 T3)"
else
    fail "safe.directory removal: probe-death leg failed (out=$_out gc=$(git config --file "$WORK/sd11/home/.gitconfig" --get-all safe.directory 2>/dev/null))"
fi
rm -rf "${WORK:?}/sd11"
# Static pins over the load-bearing shapes (comment-stripped,
# conventions "Source-counting pins").
check_live "safe.directory removal: BOTH agent carriers swept (#924 U1, the #818 a G2 class)" \
    "$LIB" -qF 'for _un_sd_f in "$_un_sd_home/.gitconfig" "$_un_sd_home/.config/git/config"; do'
check_live "safe.directory removal: probe and unset run as the agent (developer-blind home, #198 a W1)" \
    "$LIB" -qF 'sudo -u "$OPENCODE_USER" -H "$@"'
# The unset regex sits on its own continuation line (house wrap) — grep
# the fragment, not a contiguous phrase (agent/conventions.md
# "Formatting"); the leading-dash pattern needs the explicit -- guard.
check_live "safe.directory removal: the unset is the exact-value anchored regex (#924 U1; bare '*' rc 6, unanchored '[*]' takes a*b)" \
    "$LIB" -qF -- "--unset-all safe.directory '^\\*\$'"
check_live "safe.directory removal: probe-first guard — rc 5 unreachable (#924 U1)" \
    "$LIB" -qF "grep -qFx '*' || continue"
# #941 b E3: the A3 loud-skip contract holds statically — no /home
# fallback assignment may re-enter the section (arm 11 proves the WARN
# direction; this pins the invisible skip-then-sweep direction). The
# absence literal is the ASSIGNMENT shape, not prose: the skip arm's
# comment legitimately names the former fallback.
_un_sd_fn="$(extract_func "$LIB" un_safe_directory_remove)"
check "safe.directory removal: no /home fallback assignment in the section (#941 b E3, a A3)" \
    sh -c '[ -n "$1" ] && ! printf "%s" "$1" | grep -qF "_un_sd_home=\"/home/"' _ "$_un_sd_fn"
check_live "safe.directory removal: entry calls the section BEFORE the user section (#924 U1 — kept-user arms covered)" \
    "$UNINSTALL" -qF 'un_safe_directory_remove'
# The order discriminator as a real check: the section call must sit on an
# EARLIER line than un_user_remove in the entry (both extractions probed
# non-empty — #455 a C2).
_sd_call_ln=$(grep -n '^un_safe_directory_remove$' "$UNINSTALL" | head -1 | cut -d: -f1)
_sd_user_ln=$(grep -n '^un_user_remove$' "$UNINSTALL" | head -1 | cut -d: -f1)
if [ -n "${_sd_call_ln:-}" ] && [ -n "${_sd_user_ln:-}" ] &&
    [ "${_sd_call_ln:-0}" -lt "${_sd_user_ln:-1}" ]; then
    pass "safe.directory removal: section order precedes un_user_remove (#924 U1)"
else
    fail "safe.directory removal: section order precedes un_user_remove (#924 U1; call=$_sd_call_ln user=$_sd_user_ln)"
fi

# --- issue #1070: the pr-01068 a A1-A3 + b B1-B3 bundle (probe-value renders) -------------
# The un-gated getent home and everything deriving from it (carrier paths,
# the masked/multi/dead/removed lists, the un_rc_q failure labels) render
# the SANITIZED display copies — the #921 complement-form idiom (path
# allowlist A-Za-z0-9_./-, no LC_ALL-C). ESC fixtures per site (the
# pr-01069 model): real ESC-named homes or an ESC-bearing gitconfig VALUE
# drive the row's real code path; every assert demands the scrubbed
# rendering AND the raw byte's absence. Arm pins hold every new twin and
# the display-only label arms; the drives are the row-only-revert
# catchers. The existing #924/#941/#818 arms above keep asserting the raw
# paths of CLEAN fixtures — a clean path passes the scrub byte-identical,
# so those stays green by construction.

# Arm pins: the new twins + the label arms (count 1 each — site-unique).
check_live "uninstall arms the git-heal foreign-value row with a value display twin (#1068 b B3)" \
    "$LIB" -Fq '_un_gh_cur_disp="$(printf'
check_live "uninstall arms the git-heal foreign-value twin with the C0+DEL value idiom (F5 — the status-core/doctor-core alignment; the path allowlist mangled ~)" \
    "$LIB" -Fq "_un_gh_cur_disp=\"\$(printf '%s' \"\$_un_gh_cur\" | tr -d '\000-\037\177')\""
check_live "uninstall arms the git-heal masked list with a display copy (#1068 a A2)" \
    "$LIB" -Fq '_un_gh_masked_disp="$_un_gh_masked_disp $_un_gh_f_disp"'
check_live "uninstall arms the git-heal multi list with a display copy (#1068 a A2)" \
    "$LIB" -Fq '_un_gh_multi_disp="$_un_gh_multi_disp $_un_gh_f_disp"'
check_live "uninstall arms the git-heal failure label with the carrier display copy (#1068 a A2 — the _un_partial WARN/log rows render the label)" \
    "$LIB" -Fq 'un_rc_q "unset $_un_gh_f_disp"'
check_live "uninstall arms the safe.directory home display twin (#1068 a A3)" \
    "$LIB" -Fq '_un_sd_home_disp="$(printf'
check_live "uninstall arms the safe.directory carrier display twin per iteration (#1068 a A2/b B1)" \
    "$LIB" -Fq '_un_sd_f_disp="$(printf'
check_live "uninstall arms the safe.directory dead list with a display copy (#1068 a A3; both dead arms accumulate the same statement — the #941 sd10 drive pins the case arm's row side, the drive below the read-fail arm)" \
    "$LIB" -Fq '_un_sd_dead_disp="$_un_sd_dead_disp $_un_sd_f_disp"'
check_live "uninstall arms the safe.directory removed-list with a display copy (#1068 b B2; DRY + live arms accumulate the same statement — both drives below pin their row sides)" \
    "$LIB" -Fq '_un_sd_files_disp="$_un_sd_files_disp $_un_sd_f_disp"'
check_live "uninstall arms the safe.directory failure label with the carrier display copy (#1068 b B2)" \
    "$LIB" -Fq 'un_rc_q "unset $_un_sd_f_disp"'
# Row pins: the render fragments (count 1 each — verified before writing).
check_live "uninstall git-heal foreign-value row renders the value twin (#1068 b B3)" \
    "$LIB" -Fq '($_un_gh_cur_disp)'
check_live "uninstall git-heal masked echo row renders the list twin (#1068 a A2)" \
    "$LIB" -Fq 'masked kit-owned copy unset from:${_un_gh_masked_disp# }'
check_live "uninstall git-heal masked log row renders the list twin (#1068 a A2)" \
    "$LIB" -Fq 'masked kit-owned copies unset:${_un_gh_masked_disp# }'
check_live "uninstall git-heal multi WARN row renders the list twin (#1068 a A2)" \
    "$LIB" -Fq 'defined more than once in:${_un_gh_multi_disp# }'
check_live "uninstall git-heal multi log row renders the list twin (#1068 a A2)" \
    "$LIB" -Fq 'multi-valued core.hooksPath left in place ($_un_gh_multi_disp)'
check_live "uninstall safe.directory [DRY] row renders the carrier twin (#1068 b B1)" \
    "$LIB" -Fq "\"\$OPENCODE_USER\" \"\$_un_sd_f_disp\" '^\*\$'"
check_live "uninstall safe.directory success rows render the list twin (#1068 b B2)" \
    "$LIB" -Fq 'removed from:${_un_sd_files_disp# }'
check_live "uninstall safe.directory dead rows render the list twin (#1068 a A3)" \
    "$LIB" -Fq 'could not read the agent gitconfig:${_un_sd_dead_disp# }'
# The paste-me hint rows: the printf FORMAT lines are site-unique per
# carrier; the operand (the home twin) is asserted byte-level by the
# failed-unset drive below.
check_live "uninstall safe.directory failed-unset hint (primary carrier) keeps the exact-value form (issue #1070 — the operand renders the home display twin)" \
    "$LIB" -Fq 'git config -f %s/.gitconfig --unset-all safe.directory'
check_live "uninstall safe.directory failed-unset hint (XDG carrier) keeps the exact-value form (issue #1070)" \
    "$LIB" -Fq 'git config -f %s/.config/git/config --unset-all safe.directory'

# Drive: a control-byte FOREIGN VALUE (the merged read's value, not the
# home) renders scrubbed in the foreign-value row (#1068 b B3). The F5
# idiom swap (pr-01072's work-order proposal, this wave) makes the drive
# discriminate BOTH directions: the C0+DEL value strip DELETES the ESC
# (the old path-allowlist rendered it as '?') and PRESERVES the '~' (the
# old allowlist mangled the most common foreign spelling `~/hooks` to
# `?/hooks`) — the expected render `~y/hooks` fails under BOTH the old
# idiom and a too-wide strip. DEL (0x7F) rides in the fixture so the
# idiom's second half is exercised too. The row renders printf-side
# (#1083 a A1): the strip keeps backslash, so a TEXT-spelled `\033` must
# survive as literal text — leg 2 feeds the spelled form and asserts the
# literal bytes render AND no raw ESC byte appears (the dash-echo render
# this row carried before the A1 fix re-materialized the escape).
_g1070_v="$WORK/g1070v"
mkdir -p "$_g1070_v"
git config --file "$_g1070_v/.gitconfig" core.hooksPath "~$(printf '\033')y$(printf '\177')/hooks"
_out=$(_ghu_run "$_g1070_v" g1070-dev) || true
if printf '%s' "$_out" | grep -qF 'foreign value (~y/hooks) — left untouched' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: a control-byte foreign value renders scrubbed, '~' preserved (F5 value idiom)"
else
    fail "git-heal removal: foreign-value scrub leg failed (out=$_out)"
fi
git config --file "$_g1070_v/.gitconfig" core.hooksPath '~\033[31my/hooks'
_out=$(_ghu_run "$_g1070_v" g1070-dev) || true
if printf '%s' "$_out" | grep -qF 'foreign value (~\033[31my/hooks)' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: a text-spelled escape renders as literal text, never re-materialized (#1083 a A1)"
else
    fail "git-heal removal: text-spelled escape leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070v"

# Drive: masked-copy rows over an ESC home — the masked list twin rides
# both the echo and the log row (#1068 a A2).
_g1070_m="$WORK/g1070m/homex$(printf '\033')y"
mkdir -p "$_g1070_m/.config/git"
git config --file "$_g1070_m/.gitconfig" core.hooksPath /dev/null
git config --file "$_g1070_m/.config/git/config" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
_out=$(_ghu_run "$_g1070_m" g1070-dev) || true
_g1070_ms="$WORK/g1070m/homex?y"
if printf '%s' "$_out" | grep -qF "masked kit-owned copy unset from:$_g1070_ms/.config/git/config" &&
    printf '%s' "$_out" | grep -qF "log: git heal hooks: masked kit-owned copies unset:$_g1070_ms/.config/git/config" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: masked-copy rows render the scrubbed carrier over an ESC home (#1068 a A2)"
else
    fail "git-heal removal: masked scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070m"

# Drive: multi-carrier rows over an ESC home — the WARN and the log
# render the scrubbed list twin (#1068 a A2).
_g1070_u="$WORK/g1070u/homex$(printf '\033')y"
mkdir -p "$_g1070_u"
printf '[core]\n\thooksPath = /dev/null\n\thooksPath = /usr/local/lib/opencode-permissions-kit/git-heal/hooks\n' \
    >"$_g1070_u/.gitconfig"
_out=$(_ghu_run "$_g1070_u" g1070-dev) || true
_g1070_us="$WORK/g1070u/homex?y"
if printf '%s' "$_out" | grep -qF "WARN: core.hooksPath defined more than once in:$_g1070_us/.gitconfig —" &&
    printf '%s' "$_out" | grep -qF "log: git heal hooks: multi-valued core.hooksPath left in place ( $_g1070_us/.gitconfig)" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: multi-carrier rows render the scrubbed carrier over an ESC home (#1068 a A2)"
else
    fail "git-heal removal: multi scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070u"

# Drive: FAILED unset (a PATH-stubbed git refuses --unset, the #924 sd8
# idiom) over an ESC home — the _un_partial WARN + log render the
# scrubbed LABEL twin, the hints render the armed home twin (#1068 a A2,
# the #921 hints).
_g1070_fh="$WORK/g1070f/homex$(printf '\033')y"
mkdir -p "$_g1070_fh" "$WORK/g1070f/bin"
git config --file "$_g1070_fh/.gitconfig" \
    core.hooksPath /usr/local/lib/opencode-permissions-kit/git-heal/hooks
# The stub bakes the RESOLVED git path at write time (the drive's PATH
# override must not see the stub itself; #1072 a D1 — the stat-stub
# idiom: unquoted delimiter, every $ escaped, real path expanded).
cat >"$WORK/g1070f/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" --unset "*) exit 4 ;; esac
exec '$(command -v git)' "\$@"
EOF
chmod 755 "$WORK/g1070f/bin/git"
_out=$(
    (
        HOME="$_g1070_fh"
        DEFAULT_USER="g1070-dev"
        UN_GH_DEV_HOME="$_g1070_fh"
        UN_GH_SUDO=""
        DRY_RUN=false
        YES=false
        PATH="$WORK/g1070f/bin:/usr/bin:/bin"
        export HOME DEFAULT_USER UN_GH_DEV_HOME UN_GH_SUDO DRY_RUN PATH
        log() { echo "log: $*"; }
        trace() { :; }
        un_git_heal_remove
    ) 2>&1
) || true
_g1070_fhs="$WORK/g1070f/homex?y"
if printf '%s' "$_out" | grep -qF "WARN: could not unset core.hooksPath (unset $_g1070_fhs/.gitconfig failed) — as g1070-dev, remove manually:" &&
    printf '%s' "$_out" | grep -qF "log: git heal hooks: core.hooksPath unset FAILED (unset $_g1070_fhs/.gitconfig failed)" &&
    printf '%s' "$_out" | grep -qF "git config -f $_g1070_fhs/.gitconfig --unset core.hooksPath" &&
    printf '%s' "$_out" | grep -qF "git config -f $_g1070_fhs/.config/git/config --unset core.hooksPath" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "git-heal removal: failed unset renders the scrubbed label + hint twins over an ESC home (#1068 a A2)"
else
    fail "git-heal removal: failed-unset scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070f"

# Drive: safe.directory [DRY] row over an ESC home — the [DRY] row and
# the DRY-armed success row render the scrubbed carrier/list twins
# (#1068 b B1, b B2). The grant survives DRY, so the live leg reuses the
# fixture.
_g1070_d="$WORK/g1070d/homex$(printf '\033')y"
mkdir -p "$_g1070_d"
git config --file "$_g1070_d/.gitconfig" --add safe.directory '*'
_out=$(
    (
        UN_SD_AGENT_HOME="$_g1070_d"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=true
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
_g1070_ds="$WORK/g1070d/homex?y"
if printf '%s' "$_out" | grep -qF "  [DRY] sudo -u opencode -H git -C / config -f $_g1070_ds/.gitconfig" &&
    printf '%s' "$_out" | grep -qF -- "--unset-all safe.directory '^\*\$'" &&
    printf '%s' "$_out" | grep -qF "removed from:$_g1070_ds/.gitconfig" &&
    printf '%s' "$_out" | grep -qF "log: git safe.directory '*' removed for opencode:$_g1070_ds/.gitconfig" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "safe.directory removal: DRY renders the scrubbed carrier + list twins over an ESC home (#1068 b B1, b B2)"
else
    fail "safe.directory removal: DRY scrub leg failed (out=$_out)"
fi
# Live leg (B2): the success rows render the scrubbed list twin; the
# unset really ran.
_out=$(_sd_run "$_g1070_d") || true
if printf '%s' "$_out" | grep -qF "removed from:$_g1070_ds/.gitconfig" &&
    printf '%s' "$_out" | grep -qF "log: git safe.directory '*' removed for opencode:$_g1070_ds/.gitconfig" &&
    ! grep -qF 'safe.directory' "$_g1070_d/.gitconfig" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "safe.directory removal: live success renders the scrubbed list twin over an ESC home (#1068 b B2)"
else
    fail "safe.directory removal: live scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070d"

# Drive: unreadable carrier (chmod 000 — the read-fail dead arm) over an
# ESC home — the dead WARN + log render the scrubbed list twin; no clean
# claim fires over the unproven carrier (#1068 a A3).
_g1070_x="$WORK/g1070x/homex$(printf '\033')y"
mkdir -p "$_g1070_x"
git config --file "$_g1070_x/.gitconfig" --add safe.directory '*'
chmod 000 "$_g1070_x/.gitconfig"
_out=$(_sd_run "$_g1070_x") || true
chmod 644 "$_g1070_x/.gitconfig"
_g1070_xs="$WORK/g1070x/homex?y"
if printf '%s' "$_out" | grep -qF "WARN: could not read the agent gitconfig:$_g1070_xs/.gitconfig —" &&
    printf '%s' "$_out" | grep -qF "log: git safe.directory: carrier reads FAILED:$_g1070_xs/.gitconfig — state unproven" &&
    ! printf '%s' "$_out" | grep -qF 'not set for opencode' &&
    ! printf '%s' "$_out" | grep -qF 'removed from:' &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "safe.directory removal: unreadable-carrier dead rows render the scrubbed twin over an ESC home (#1068 a A3)"
else
    fail "safe.directory removal: dead scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070x"

# Drive: FAILED safe.directory unset (the sd8 git-stub idiom) over an ESC
# home — the WARN renders the scrubbed LABEL twin, both paste-me hints
# render the armed home twin, the FAILED log renders the scrubbed label
# (#1068 a A3, b B2).
_g1070_h="$WORK/g1070h/homex$(printf '\033')y"
mkdir -p "$_g1070_h" "$WORK/g1070h/bin"
git config --file "$_g1070_h/.gitconfig" --add safe.directory '*'
# The stub bakes the RESOLVED git path at write time (#1072 a D1 — the
# stat-stub idiom: unquoted delimiter, every $ escaped, real path
# expanded).
cat >"$WORK/g1070h/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" --unset-all "*) exit 4 ;; esac
exec '$(command -v git)' "\$@"
EOF
chmod 755 "$WORK/g1070h/bin/git"
_out=$(
    (
        UN_SD_AGENT_HOME="$_g1070_h"
        UN_SD_SUDO=""
        OPENCODE_USER="opencode"
        DRY_RUN=false
        PATH="$WORK/g1070h/bin:/usr/bin:/bin"
        export UN_SD_AGENT_HOME UN_SD_SUDO OPENCODE_USER DRY_RUN PATH
        id() { return 0; }
        log() { echo "log: $*"; }
        trace() { :; }
        un_safe_directory_remove
    ) 2>&1
) || true
_g1070_hs="$WORK/g1070h/homex?y"
if printf '%s' "$_out" | grep -qF "WARN: could not remove git safe.directory '*' (unset $_g1070_hs/.gitconfig failed) —" &&
    printf '%s' "$_out" | grep -qF "git config -f $_g1070_hs/.gitconfig --unset-all safe.directory '^\*\$'" &&
    printf '%s' "$_out" | grep -qF "git config -f $_g1070_hs/.config/git/config --unset-all safe.directory '^\*\$'" &&
    printf '%s' "$_out" | grep -qF "log: git safe.directory removal FAILED (unset $_g1070_hs/.gitconfig failed)" &&
    ! printf '%s' "$_out" | grep -q "$(printf '\033')"; then
    pass "safe.directory removal: failed unset renders the scrubbed label + paste-me twins over an ESC home (#1068 a A3, b B2)"
else
    fail "safe.directory removal: failed-unset scrub leg failed (out=$_out)"
fi
rm -rf "${WORK:?}/g1070h"

# U6: the closing manual-cleanup hint enumerates the whole backup root it
# keeps (install-*, update-*, the uninstall's own agent-home leaves) —
# the former hint named install-* only (#924 U6).
check_live "manual cleanup: the backup hint enumerates the update-* leaves too (#924 U6)" \
    "$UNINSTALL" -qF 'update-* update backups'
check_live "manual cleanup: the backup hint enumerates the agent-home backup leaves (#924 U6)" \
    "$UNINSTALL" -qF '.agents-backup-* / .claude-backup-*'
# U8: the pointer-revert prompt defaults n — a mass tree mutation (chattr
# -i + pointer swap over EVERY registered project) is not entered by an
# unkeyed Enter (agent/conventions.md "Interactive prompts", the
# "Default choice" rule; --yes still consents). The behavioral
# accept/decline arms run through the GPU_ANSWER stub in the #704
# section below; the DEFAULT itself is pinned here.
check_live "git-protection revert prompt defaults n (#924 U8)" \
    "$LIB" -qF '"Revert the git-protection pointer layout (gitdirs move back)?" "n"'

# --- un_git_protection_remove (#704): revert offer before the library goes --------
# Four arms at function level, on the documented UN_GP_* seams (the
# fixed /etc + /usr/local paths stay outside the unit sandbox; a host
# with a real install must not leak into the arms). prompt_yn is
# stubbed per arm via GPU_ANSWER (the decline/accept legs without a
# pty); sudo is a PATH stub that records argv — un_rc_q's real leg
# never reaches a privileged binary here.
mkdir -p "$WORK/gpu-bin"
cat >"$WORK/gpu-bin/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"${GPU_SUDO_LOG:?}"
exit 0
EOF
chmod 755 "$WORK/gpu-bin/sudo"
GPU_SUDO_LOG="$WORK/gpu-sudo.log"
export GPU_SUDO_LOG

_gpu_run() { # output in stdout; the prompt answer rides GPU_ANSWER
    (
        PATH="$WORK/gpu-bin:/usr/bin:/bin"
        export PATH
        DRY_RUN=false
        YES=false
        log() { echo "log: $*"; }
        trace() { :; }
        prompt_yn() {
            echo "${GPU_ANSWER:-n}"
            return 0
        }
        un_git_protection_remove
    ) 2>&1
}

# not configured: clean no-op (both the absent key and the marker) —
# with the CLI present, the B7 probe answers "no pointers" silently.
printf 'DEFAULT_USER=dev\n' >"$WORK/gpu-ic"
: >"$WORK/gpu-opk"
: >"$GPU_SUDO_LOG"
_gpu_out=$(UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'git-protection not configured (no storage)' &&
    ! printf '%s' "$_gpu_out" | grep -qF 'WARN: kit-shaped pointer'; then
    pass "git-protection removal: not configured is a clean no-op (#704)"
else
    fail "git-protection removal: not-configured arm (out=$_gpu_out)"
fi
printf 'DEFAULT_USER=dev\nGITDIR_STORAGE=none\n' >"$WORK/gpu-ic"
_gpu_out=$(UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'git-protection not configured (no storage)' &&
    ! printf '%s' "$_gpu_out" | grep -qF 'WARN: kit-shaped pointer'; then
    pass "git-protection removal: the declined marker is not configured (#704)"
else
    fail "git-protection removal: declined-marker arm (out=$_gpu_out)"
fi

# B7: not configured BUT kit-shaped pointers visible — the probe warns
# (the stubbed opk echoes the status shape the real one renders; the
# recorder sudo is swapped for an exec form so the probe's output can
# flow through the pipe the section greps).
cat >"$WORK/gpu-opk" <<'EOF'
#!/bin/sh
# the row as the real renderer prints it since #764 / #765 a Q8: the
# nail command carries the project path
echo "kv-warn: /home/some-user-max-mustermann/x pointer, NOT nailed (run: sudo opk git-protection nail /home/some-user-max-mustermann/x)"
EOF
chmod 755 "$WORK/gpu-opk"
printf '#!/bin/sh\nexec "$@"\n' >"$WORK/gpu-bin/sudo"
chmod 755 "$WORK/gpu-bin/sudo"
_gpu_out=$(UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'WARN: kit-shaped pointer projects exist' &&
    printf '%s' "$_gpu_out" | grep -qF 'cannot be reverted without the locator'; then
    pass "git-protection removal: orphaned pointers warn on the not-configured arm (#754 a B7)"
else
    fail "git-protection removal: B7 orphan arm (out=$_gpu_out)"
fi
# restore the recorder stub the later arms grep
printf '#!/bin/sh\nprintf '"'"'%%s\\n'"'"' "$*" >>"${GPU_SUDO_LOG:?}"\nexit 0\n' >"$WORK/gpu-bin/sudo"
chmod 755 "$WORK/gpu-bin/sudo"
: >"$WORK/gpu-opk"

# configured but the CLI is gone: WARN with the manual dance.
printf 'DEFAULT_USER=dev\nGITDIR_STORAGE=/var/gitdirs-test\n' >"$WORK/gpu-ic"
_gpu_out=$(UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk-missing" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'kit CLI is' &&
    printf '%s' "$_gpu_out" | grep -qF 'chattr -i'; then
    pass "git-protection removal: CLI-gone WARN names the manual dance (#704)"
else
    fail "git-protection removal: CLI-gone arm (out=$_gpu_out)"
fi

# accept: delegates to `sudo sh <opk> git-protection off` (stubbed).
: >"$WORK/gpu-opk"
: >"$GPU_SUDO_LOG"
_gpu_out=$(GPU_ANSWER=y UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'git-protection reverted (storage config dropped)' &&
    grep -qF "sh $WORK/gpu-opk git-protection off" "$GPU_SUDO_LOG"; then
    pass "git-protection removal: accept runs the off delegation (#704)"
else
    fail "git-protection removal: accept arm (out=$_gpu_out sudo=$(cat "$GPU_SUDO_LOG"))"
fi

# decline: layout left in place, manual instructions, no sudo spawn.
: >"$GPU_SUDO_LOG"
_gpu_out=$(GPU_ANSWER=n UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'left in place' &&
    ! printf '%s' "$_gpu_out" | grep -qF 'storage config dropped' &&
    [ ! -s "$GPU_SUDO_LOG" ]; then
    pass "git-protection removal: decline leaves the layout, no delegation (#704)"
else
    fail "git-protection removal: decline arm (out=$_gpu_out sudo=$(cat "$GPU_SUDO_LOG"))"
fi

# #1253 twin: the off delegation FAILING (rc != 0 — the core's drop
# refusal exits 1 through exactly this path) must render the WARN twin
# and the FAILED log row, never the success claim. The sudo stub records
# argv and exits 1.
printf '#!/bin/sh\nprintf '"'"'%%s\\n'"'"' "$*" >>"${GPU_SUDO_LOG:?}"\nexit 1\n' >"$WORK/gpu-bin/sudo"
chmod 755 "$WORK/gpu-bin/sudo"
: >"$WORK/gpu-opk"
: >"$GPU_SUDO_LOG"
_gpu_out=$(GPU_ANSWER=y UN_GP_INSTALL_CONF="$WORK/gpu-ic" UN_GP_OPK="$WORK/gpu-opk" \
    _gpu_run || true)
if printf '%s' "$_gpu_out" | grep -qF 'WARN: git-protection revert failed (git-protection off failed)' &&
    printf '%s' "$_gpu_out" | grep -qF "re-run 'sudo opk git-protection off', or revert manually" &&
    printf '%s' "$_gpu_out" | grep -qF 'log: git-protection: revert FAILED (git-protection off failed)' &&
    ! printf '%s' "$_gpu_out" | grep -qF 'git-protection reverted (storage config dropped)' &&
    grep -qF "sh $WORK/gpu-opk git-protection off" "$GPU_SUDO_LOG"; then
    pass "git-protection removal: a failing off delegation renders the WARN twin, no success claim (#1253)"
else
    fail "git-protection removal: off-failed WARN arm (out=$_gpu_out sudo=$(cat "$GPU_SUDO_LOG"))"
fi
printf '#!/bin/sh\nprintf '"'"'%%s\\n'"'"' "$*" >>"${GPU_SUDO_LOG:?}"\nexit 0\n' >"$WORK/gpu-bin/sudo"
chmod 755 "$WORK/gpu-bin/sudo"

# --- #662 S3: kit-ownership gate on the fixed /usr/local/bin names ---------------
# un_link_owned is the discriminator (functional, real symlinks in the
# scratch): every era pointed INSIDE the kit library tree
# ($LIBDIR/wrapper, $LIBDIR/kit, $LIBDIR/bin/*), dangling included
# (readlink reads the link, not the target); a foreign target, a
# regular file and an absent path must all refuse.
# The kit-prefix target literals are BOUND rows (referenced-path rule's
# subject carve-out, #1252): un_link_owned classifies against the
# hard-coded /usr/local/lib/opencode-permissions-kit/ prefix in shipped
# bytes (uninstall-core.sh): a scratch-owned target would false-red the
# owned loop loud (every owned fixture refused, rc 1) and vacuate the
# sibling-boundary arm (a scratch target is refused by the generic arm,
# so the prefix-plus-slash boundary is never exercised). Only the
# foreign arm's target is free — any non-kit prefix refuses — and is
# suite scratch (#1252, was /usr/local/bin/other).
mkdir -p "$WORK/s3link"
ln -s /usr/local/lib/opencode-permissions-kit/bin/opk "$WORK/s3link/cur"
ln -s /usr/local/lib/opencode-permissions-kit/kit "$WORK/s3link/legacy"
ln -s /usr/local/lib/opencode-permissions-kit/bin/gone "$WORK/s3link/dangling"
ln -s /usr/local/lib/opencode-permissions-kit-evil/x "$WORK/s3link/evilwin"
ln -s /usr/local/lib/opencode-permissions-kit/../evil "$WORK/s3link/dotdot"
: >"$WORK/s3link/foreign-target"
ln -s "$WORK/s3link/foreign-target" "$WORK/s3link/foreign"
: >"$WORK/s3link/regfile"
_s3_owned=0
for _s3_p in cur legacy dangling dotdot; do
    un_link_owned "$WORK/s3link/$_s3_p" || _s3_owned=1
done
if [ "$_s3_owned" -eq 0 ]; then
    pass "un_link_owned: kit-internal targets of every era (dangling included) are kit-owned (#662 S3)"
else
    fail "un_link_owned must accept kit-internal targets of every era (#662 S3)"
fi
# The prefix is prefix-PLUS-SLASH: a sibling tree name
# (/usr/local/lib/opencode-permissions-kit-evil/…) shares the stem but
# not the literal `/` boundary — it must be refused (a `*`-glob prefix
# without the slash WOULD match it). `..` segments stay inside the
# literal prefix → owned, harmless (rm removes the link NAME, never
# follows the target). Pinned per review a A3: the discriminating
# boundary the header comment asserts.
if un_link_owned "$WORK/s3link/evilwin"; then
    fail "un_link_owned must refuse sibling-name targets (prefix-plus-slash boundary, #662 S3 / review a A3)"
else
    pass "un_link_owned refuses sibling-name targets (prefix-plus-slash boundary) (#662 S3 / review a A3)"
fi
if un_link_owned "$WORK/s3link/foreign" ||
    un_link_owned "$WORK/s3link/regfile" ||
    un_link_owned "$WORK/s3link/absent"; then
    fail "un_link_owned must refuse foreign targets, regular files, absent paths (#662 S3)"
else
    pass "un_link_owned refuses foreign targets, regular files, absent paths (#662 S3)"
fi

# --- A6 chain resolution (#974): ownership follows the chain endpoint ---
# un_link_owned walks the FULL chain (readlink -f): a link routed through
# a foreign convenience name into the kit tree is ours, a chain that
# ends outside the kit is not, and the wipe-leftover contract (dangling
# included) must survive both dangling shapes. The shipped literals are
# rewritten to a scratch base (the OC_BLOCK technique; verified
# hermetic) so every chain shape is REAL and sandbox-owned.
_unl_w="$WORK/a6chain"
_unl_base="$_unl_w/kit"
_unl_src="$(extract_func "$LIB" un_link_owned)"
[ -n "$_unl_src" ] || fail "un_link_owned extractable (A6 span)"
_unl_rw="$(printf '%s\n' "$_unl_src" |
    sed "s|/usr/local/lib/opencode-permissions-kit|$_unl_base|g")"
_unl_lit="$(printf '%s\n' "$_unl_rw" |
    grep -F '/usr/local/lib/opencode-permissions-kit' | head -n 1)"
if [ -n "$_unl_rw" ] && [ -z "$_unl_lit" ]; then
    : # rewrite hermetic — a FOREIGN new literal added to the driven
    # block is neither rewritten nor asserted (the #497 c M4 residual,
    # recorded at the OCV harness)
else
    fail "un_link_owned rewrite sandbox (surviving literal:$_unl_lit)"
fi
# Hermetic bin (tests/AGENTS.md, controlled PATH): readlink is the
# block's only external.
_unl_bin="$_unl_w/bin"
mkdir -p "$_unl_bin"
_unl_missing=""
_unl_tp="$(command -v readlink 2>/dev/null)"
if [ -n "$_unl_tp" ]; then
    ln -s "$_unl_tp" "$_unl_bin/readlink"
else
    _unl_missing="$_unl_missing readlink"
fi
[ -z "$_unl_missing" ] || fail "un_link_owned drive hermetic bin incomplete:$_unl_missing"
_unl_run() { # <path> -> rc of the rewritten gate
    (
        PATH="$_unl_bin"
        export PATH
        eval "$_unl_rw"
        un_link_owned "$1"
    )
}
# chain through a foreign convenience name INTO the kit: owned
mkdir -p "$_unl_w/mid" "$_unl_base/bin" "$_unl_base/kit"
: >"$_unl_base/bin/wrapper"
ln -s "$_unl_base/bin/wrapper" "$_unl_w/mid/kit-oc"
ln -s "$_unl_w/mid/kit-oc" "$_unl_w/link-chain"
if _unl_run "$_unl_w/link-chain"; then
    pass "un_link_owned: a chain routed through a foreign name into the kit is owned (#974 A6)"
else
    fail "un_link_owned must own the foreign-name chain into the kit (#974 A6)"
fi
# chain that ENDS outside the kit (starts AND ends foreign): not owned —
# neither the bytes nor the endpoint name the kit
mkdir -p "$_unl_w/foreign"
: >"$_unl_w/foreign/binary"
ln -s "$_unl_w/foreign/binary" "$_unl_w/mid/foreign-oc"
ln -s "$_unl_w/mid/foreign-oc" "$_unl_w/link-foreign"
if _unl_run "$_unl_w/link-foreign"; then
    fail "un_link_owned must refuse a chain that ends outside the kit (#974 A6)"
else
    pass "un_link_owned: a chain ending outside the kit is not owned (#974 A6)"
fi
# deep-dangling kit link (target file gone, parent dirs exist):
# readlink -f tolerates the missing final component — owned
ln -s "$_unl_base/bin/gone" "$_unl_w/link-dangle-deep"
if _unl_run "$_unl_w/link-dangle-deep"; then
    pass "un_link_owned: deep-dangling kit link still owned (#974 A6, wipe contract)"
else
    fail "un_link_owned must own the deep-dangling kit link (#974 A6)"
fi
# whole-base wipe (an intermediate component of the target path itself
# gone): readlink -f FAILS, the ONE-LEVEL readlink is the pass arm —
# owned (the documented leftover-kit-link contract)
ln -s "$_unl_base/wiped-bin/gone" "$_unl_w/link-dangle-wipe"
if _unl_run "$_unl_w/link-dangle-wipe"; then
    pass "un_link_owned: wiped-base dangling kit link still owned (one-level pass arm, #974 A6)"
else
    fail "un_link_owned must own the wiped-base dangling kit link (#974 A6)"
fi
# pass-through-kit-to-foreign: the one-level target names the kit tree,
# so the name is kit-shaped and REMOVED (the pre-#974 bytes rule kept
# verbatim — rm removes the link NAME, never the target; after the
# library wipe the chain would break anyway, so leaving the name behind
# would litter)
ln -s "$_unl_w/foreign/binary" "$_unl_base/bin/bridge"
ln -s "$_unl_base/bin/bridge" "$_unl_w/link-through"
if _unl_run "$_unl_w/link-through"; then
    pass "un_link_owned: pass-through-kit-to-foreign is owned — the bytes rule kept (#974 A6)"
else
    fail "un_link_owned must own the pass-through-kit-to-foreign route (#974 A6)"
fi
# dotdot-routed bytes (the review a A3 shape): the one-level bytes name
# the tree — owned, the deliberate pre-#974 decision preserved
ln -s "$_unl_base/../evil" "$_unl_w/link-dotdot"
if _unl_run "$_unl_w/link-dotdot"; then
    pass "un_link_owned: dotdot-routed bytes stay owned (review a A3, bytes rule kept)"
else
    fail "un_link_owned must keep the dotdot-routed bytes owned (#974 A6)"
fi

# --- A6 chain resolution (#974): un_xdg_open_remove takes a chained kit
# shim ---------------------------------------------------------------
# The removal gate compares the EXACT shim target on the RESOLVED chain:
# a chained kit shim is removed, a chain ending at any other kit file or
# outside the kit survives. Same technique as un_link_owned above.
_unx_w="$WORK/a6xdg"
_unx_link="$_unx_w/xdg-open"
_unx_tgt="$_unx_w/kit/bin/xdg-open"
_unx_src="$(extract_func "$LIB" un_xdg_open_remove)"
[ -n "$_unx_src" ] || fail "un_xdg_open_remove extractable (A6 span)"
_unx_rw="$(printf '%s\n' "$_unx_src" |
    sed -e "s|/usr/local/bin/xdg-open|$_unx_link|g" \
        -e "s|/usr/local/lib/opencode-permissions-kit/bin/xdg-open|$_unx_tgt|g")"
_unx_lit="$(printf '%s\n' "$_unx_rw" |
    grep -F -e '/usr/local/bin/xdg-open' \
        -e '/usr/local/lib/opencode-permissions-kit/bin/xdg-open' | head -n 1)"
if [ -n "$_unx_rw" ] && [ -z "$_unx_lit" ]; then
    : # rewrite hermetic — a FOREIGN new literal added to the driven
    # block is neither rewritten nor asserted (the #497 c M4 residual,
    # recorded at the OCV harness)
else
    fail "un_xdg_open_remove rewrite sandbox (surviving literal:$_unx_lit)"
fi
_unx_bin="$_unx_w/bin"
mkdir -p "$_unx_bin"
_unx_missing=""
for _unx_t in tr readlink; do
    if _unx_tp="$(command -v "$_unx_t" 2>/dev/null)" && [ -n "$_unx_tp" ]; then
        ln -s "$_unx_tp" "$_unx_bin/$_unx_t"
    else
        _unx_missing="$_unx_missing $_unx_t"
    fi
done
[ -z "$_unx_missing" ] || fail "un_xdg_open_remove drive hermetic bin incomplete:$_unx_missing"
_unx_log="$_unx_w/log"
_unx_run() { # <setup already done>; prints sudo record + rows
    (
        PATH="$_unx_bin"
        export PATH
        : >"$_unx_log"
        sudo() { printf 'sudo %s\n' "$*" >>"$_unx_log"; }
        un_rc_q() {
            shift
            "$@"
        }
        log() { :; }
        eval "$_unx_rw"
        un_xdg_open_remove
    ) 2>&1
}
# one-level kit shim (the deployed shape): removed
mkdir -p "$_unx_w/kit/bin" "$_unx_w/mid" "$_unx_w/foreign"
: >"$_unx_tgt"
ln -s "$_unx_tgt" "$_unx_link"
_unx_out="$(_unx_run)" || true
if printf '%s' "$_unx_out" | grep -q 'xdg-open fallback removed' &&
    grep -qF "rm -f $_unx_link" "$_unx_log"; then
    pass "un_xdg_open_remove: the deployed one-level kit shim is removed (pre-#974 shape)"
else
    fail "un_xdg_open_remove one-level arm broken (out=$_unx_out log=$(cat "$_unx_log"))"
fi
# chained kit shim: removed (the #974 fix)
rm -f "${_unx_link:?}"
: >"$_unx_tgt"
ln -sf "$_unx_tgt" "$_unx_w/mid/shim"
ln -s "$_unx_w/mid/shim" "$_unx_link"
_unx_out="$(_unx_run)" || true
if printf '%s' "$_unx_out" | grep -q 'xdg-open fallback removed' &&
    grep -qF "rm -f $_unx_link" "$_unx_log"; then
    pass "un_xdg_open_remove: a chained kit shim is removed (#974 A6)"
else
    fail "un_xdg_open_remove must remove the chained kit shim (out=$_unx_out log=$(cat "$_unx_log"))"
fi
# chained FOREIGN shim (chain ends outside the kit): left untouched
rm -f "${_unx_link:?}"
: >"$_unx_w/foreign/xdg-open"
ln -sf "$_unx_w/foreign/xdg-open" "$_unx_w/mid/shim"
ln -s "$_unx_w/mid/shim" "$_unx_link"
_unx_out="$(_unx_run)" || true
if printf '%s' "$_unx_out" | grep -q 'not kit-owned' &&
    ! grep -qF 'rm -f' "$_unx_log"; then
    pass "un_xdg_open_remove: a foreign chain is left untouched (#974 A6)"
else
    fail "un_xdg_open_remove must not remove a foreign chain (out=$_unx_out log=$(cat "$_unx_log"))"
fi
# wiped library (readlink -f FAILURE leg, #1117 a B1): the link is the
# deployed ONE-LEVEL shape surviving the library wipe — the bytes arm
# fires (the target text still names the kit shim) and the shim is
# removed. Destroys the kit fixture: LAST arm of this drive.
rm -f "${_unx_link:?}"
ln -s "$_unx_tgt" "$_unx_link"
rm -rf "${_unx_w:?}/kit"
_unx_out="$(_unx_run)" || true
if printf '%s' "$_unx_out" | grep -q 'xdg-open fallback removed' &&
    grep -qF "rm -f $_unx_link" "$_unx_log"; then
    pass "un_xdg_open_remove: wiped library still owns the shim via the bytes arm (#1117 a B1)"
else
    fail "un_xdg_open_remove wiped-base arm broken (out=$_unx_out log=$(cat "$_unx_log"))"
fi

# --- A6 chain resolution (#974): the protect-projects legacy symlink ---
# Same idiom at the legacy prefix: a chained legacy link is removed, a
# foreign chain survives. The block is nested — captured by an awk span
# anchored on its gate line and its col-4 fi.
_unp_w="$WORK/a6pp"
_unp_link="$_unp_w/sbin/protect-projects.sh"
_unp_base="$_unp_w/opencode"
_unp_src="$(awk '/^    if \[ -L \/usr\/local\/sbin\/protect-projects\.sh \]; then$/{f=1} f{print} f&&/^    fi$/{exit}' "$LIB")"
[ -n "$_unp_src" ] || fail "protect-projects block extractable (A6 span)"
_unp_rw="$(printf '%s\n' "$_unp_src" |
    sed -e "s|/usr/local/sbin/protect-projects.sh|$_unp_link|g" \
        -e "s|/usr/local/lib/opencode|$_unp_base|g")"
_unp_lit="$(printf '%s\n' "$_unp_rw" |
    grep -F -e '/usr/local/sbin/protect-projects' \
        -e '/usr/local/lib/opencode' | head -n 1)"
if [ -n "$_unp_rw" ] && [ -z "$_unp_lit" ]; then
    : # rewrite hermetic — a FOREIGN new literal added to the driven
    # block is neither rewritten nor asserted (the #497 c M4 residual,
    # recorded at the OCV harness)
else
    fail "protect-projects rewrite sandbox (surviving literal:$_unp_lit)"
fi
_unp_bin="$_unp_w/bin"
mkdir -p "$_unp_bin"
_unp_missing=""
for _unp_t in tr readlink; do
    if _unp_tp="$(command -v "$_unp_t" 2>/dev/null)" && [ -n "$_unp_tp" ]; then
        ln -s "$_unp_tp" "$_unp_bin/$_unp_t"
    else
        _unp_missing="$_unp_missing $_unp_t"
    fi
done
[ -z "$_unp_missing" ] || fail "protect-projects drive hermetic bin incomplete:$_unp_missing"
_unp_log="$_unp_w/log"
_unp_run() {
    (
        PATH="$_unp_bin"
        export PATH
        : >"$_unp_log"
        sudo() { printf 'sudo %s\n' "$*" >>"$_unp_log"; }
        un_rc_q() {
            shift
            "$@"
        }
        log() { :; }
        eval "$_unp_rw"
    ) 2>&1
}
# chained legacy link: removed (the #974 fix)
mkdir -p "$_unp_w/sbin" "$_unp_w/mid" "$_unp_base/bin"
: >"$_unp_base/bin/protect-projects.sh"
ln -sf "$_unp_base/bin/protect-projects.sh" "$_unp_w/mid/pp"
ln -s "$_unp_w/mid/pp" "$_unp_link"
_unp_out="$(_unp_run)" || true
if printf '%s' "$_unp_out" | grep -q 'Legacy helper symlink removed' &&
    grep -qF "rm -f $_unp_link" "$_unp_log"; then
    pass "protect-projects legacy link: a chained legacy link is removed (#974 A6)"
else
    fail "protect-projects must remove the chained legacy link (out=$_unp_out log=$(cat "$_unp_log"))"
fi
# foreign chain: left untouched
mkdir -p "$_unp_w/foreign"
rm -f "${_unp_link:?}"
: >"$_unp_w/foreign/pp"
ln -sf "$_unp_w/foreign/pp" "$_unp_w/mid/pp"
ln -s "$_unp_w/mid/pp" "$_unp_link"
_unp_out="$(_unp_run)" || true
if printf '%s' "$_unp_out" | grep -q 'not kit-owned' &&
    ! grep -qF 'rm -f' "$_unp_log"; then
    pass "protect-projects legacy link: a foreign chain is left untouched (#974 A6)"
else
    fail "protect-projects must not remove a foreign chain (out=$_unp_out log=$(cat "$_unp_log"))"
fi
# wiped legacy library (readlink -f FAILURE leg, #1117 a B1): the link
# is the deployed ONE-LEVEL shape surviving the wipe — the bytes arm
# fires (the target text still names the legacy library) and the link
# is removed. Destroys the base fixture: LAST arm of this drive.
rm -f "${_unp_link:?}"
ln -s "$_unp_base/bin/protect-projects.sh" "$_unp_link"
rm -rf "${_unp_base:?}"
_unp_out="$(_unp_run)" || true
if printf '%s' "$_unp_out" | grep -q 'Legacy helper symlink removed' &&
    grep -qF "rm -f $_unp_link" "$_unp_log"; then
    pass "protect-projects legacy link: wiped library still owned via the bytes arm (#1117 a B1)"
else
    fail "protect-projects wiped-base arm broken (out=$_unp_out log=$(cat "$_unp_log"))"
fi

# Section-level skip arm, host-state-independent direction: with the
# gate answering NOT owned, no rm may fire whatever the host has at
# the literal paths (foreign file present or absent alike). The owned
# direction is pinned structurally below — driving it for real would
# need the literals in the sandbox.
: >"$WORK/s3-skip.log"
(
    DRY_RUN=false
    sudo() { printf 'sudo %s\n' "$*" >>"$WORK/s3-skip.log"; }
    log() { :; }
    trace() { :; }
    un_link_owned() { return 1; }
    un_wrapper_remove
    un_cli_remove
) >/dev/null 2>&1
if [ ! -s "$WORK/s3-skip.log" ]; then
    pass "wrapper/cli removal: not kit-owned means no rm fires, host state irrelevant (#662 S3)"
else
    fail "wrapper/cli removal must not fire on not-owned paths: $(cat "$WORK/s3-skip.log") (#662 S3)"
fi
# Wiring (structural, comment-stripped, function-scoped — the
# source-counting shape): each section's fixed-path rm sits INSIDE its
# un_link_owned gate (gate line precedes the un_rc_q rm line) and
# carries the left-untouched arm.
_s3_wiring_ok=1
for _s3_fn in un_wrapper_remove un_cli_remove; do
    _s3_src_s="$(extract_func "$LIB" "$_s3_fn" | sed 's/^[[:space:]]*#.*$//')"
    _s3_gate_ln="$(printf '%s\n' "$_s3_src_s" | grep -nF 'un_link_owned' | head -1 | cut -d: -f1)"
    _s3_rm_ln="$(printf '%s\n' "$_s3_src_s" | grep -nF 'un_rc_q "rm' | head -1 | cut -d: -f1)"
    if [ -z "$_s3_gate_ln" ] || [ -z "$_s3_rm_ln" ] ||
        [ "$_s3_gate_ln" -ge "$_s3_rm_ln" ]; then
        _s3_wiring_ok=0
    fi
    printf '%s\n' "$_s3_src_s" | grep -qF 'is not kit-owned — left untouched.' ||
        _s3_wiring_ok=0
done
if [ "$_s3_wiring_ok" -eq 1 ]; then
    pass "wrapper/cli removal: every fixed-path rm gated by un_link_owned, skip arm present (#662 S3)"
else
    fail "wrapper/cli removal wiring: rm must sit inside the ownership gate (#662 S3)"
fi

# --- #881 WO-3: the podman reset gates XDG_RUNTIME_DIR on the runtime dir ---------
# The migrate runner (_ddev_migrate_run_as) sets XDG_RUNTIME_DIR only when
# /run/user/<uid> exists; this reset used to set it unconditionally — and it
# runs AFTER disable-linger/stop, so the dir may already be gone here.
# Structural wiring pin (comment-stripped, the #662 S3 shape): the gate line
# precedes the assignment line, and the ungated arm carries the bare run_q
# spelling (best-effort reset without a nonexistent-dir env assignment).
_un_w3_src="$(extract_func "$LIB" un_user_remove | sed 's/^[[:space:]]*#.*$//')"
_un_w3_gate_ln="$(printf '%s\n' "$_un_w3_src" | grep -nF '[ -d "/run/user/$OC_UID" ]' | head -1 | cut -d: -f1)"
_un_w3_env_ln="$(printf '%s\n' "$_un_w3_src" | grep -nF 'XDG_RUNTIME_DIR=/run/user/"$OC_UID" podman system reset --force' | head -1 | cut -d: -f1)"
if [ -n "$_un_w3_gate_ln" ] && [ -n "$_un_w3_env_ln" ] && [ "$_un_w3_gate_ln" -lt "$_un_w3_env_ln" ] &&
    printf '%s\n' "$_un_w3_src" | grep -qF 'run_q sudo -u "$OPENCODE_USER" podman system reset --force'; then
    pass "podman reset: runtime-dir gate precedes the XDG assignment, bare arm present (order pin) (#881 WO-3)"
else
    fail "podman reset wiring: gate must precede the assignment + bare arm present (gate=$_un_w3_gate_ln env=$_un_w3_env_ln) (#881 WO-3)"
fi

# --- #946: readability join in the conf read --------------------------------
# Construct pin over the shipped lib (root-independent): un_context_load
# reads install.conf as the plain caller -- the readability join = 1.
# A deletion drops the count and reds.
_uc946_pos="$(live_src "$LIB" | grep -c '\[ -r "' || true)"
if [ "$_uc946_pos" -eq 1 ]; then
    pass "readability join: the uninstall-core conf read carries it (#946)"
else
    fail "readability join: uninstall-core site count drifted (pos=$_uc946_pos want=1) (#946)"
fi

# --- #1075 pr 2: the tui-plugin WARNING rows render the loop dir twin ---------
# un_tui_plugins_remove's WARNING rows render $_un_dir raw — the loop's
# SECOND arm carries the getent dev home ($_un_dev_home), so the drive goes
# through the REAL loop (both iterations), never a single call. Harness:
# extract_func + sed-patch of the real-tree [ -x ] gate onto a harness marker
# (deterministic where no kit is deployed — the #857 a F17 sandbox
# constraint — the loop body itself runs unmodified), getent stub answers an
# ESC-bearing home, gates stubbed operand-selectively so arm 1 refuses at
# agent_home_sane (the agent-chain gate) and arm 2 walks to the later rows. The A4 twin
# masks ESC to '?'; the absence legs scope to the WARNING rows (the drive's
# log() STUB captures raw — a stub bypasses the log() channel scrub, the
# #1076 pr 1 decision — the channel discipline: a byte leg observes the
# channel the producer renders on).
_tui_esc_home="$WORK/tui$(printf '\033')home"
mkdir -p "${_tui_esc_home:?}/.config/opencode/plugins-real"
ln -s plugins-real "${_tui_esc_home:?}/.config/opencode/plugins"
_tui_fn="$(extract_func "$LIB" un_tui_plugins_remove |
    sed "s|/usr/local/lib/opencode-permissions-kit/py/tui-register.py|$WORK/tui-register-marker|g")"
: >"$WORK/tui-register-marker" && chmod 755 "$WORK/tui-register-marker"
_tui_run() { # <dev_home_sane-rc> — runs the REAL loop body; the un_rc_q
    # failure mode rides the _tui_rcq GLOBAL (set before the call:
    # 1 = fail-and-accumulate, else the success stub) — not a positional.
    sh -c '
        ESC_HOME="$1" DEV_RC="$2" RCQ_RC="$3"
        log() { printf "log: %s\n" "$*"; }
        case "${RCQ_RC:-0}" in
            1) un_rc_q() { _un_revert_failed=1; _un_partial="${_un_partial:+$_un_partial, }$1 failed"; } ;;
            *) un_rc_q() { return 0; } ;;
        esac
        agent_home_sane() { case "$2" in "$ESC_HOME"/*) return 0 ;; *) return 1 ;; esac; }
        case "$DEV_RC" in
            0) dev_home_sane() { return 0; } ;;
            *) dev_home_sane() { return 1; } ;;
        esac
        getent() { case "$1" in passwd) printf "x:x:1000:1000::%s:/bin/sh\n" "$ESC_HOME" ;; *) return 2 ;; esac; }
        # The drives test the loop rendering, not the health gate — the
        # gate rides as its healthy no-op (a getent SHELL FUNCTION is a
        # bare-name non-verdict the real gate refuses; issue #1278).
        _un_getent_ok() { return 0; }
        YELLOW=""; NC=""
        DEFAULT_USER="untest-dev1075"
        OPENCODE_USER="opencode"
        eval "$4"
        un_tui_plugins_remove
    ' _ "$_tui_esc_home" "$1" "${_tui_rcq:-0}" "$_tui_fn" 2>&1
}
_tui_a="$(_tui_run 1)"
if printf '%s\n' "$_tui_a" | grep -qF 'WARNING: the chain to /home/opencode/.config/opencode contains a symlink' &&
    printf '%s\n' "$_tui_a" | grep -qF 'log: tui plugin removal skipped: symlink in the developer-home chain to' &&
    printf '%s\n' "$_tui_a" | grep -F 'WARNING:' | grep -qF "the chain to $WORK/tui?home/.config/opencode contains a symlink" &&
    ! printf '%s\n' "$_tui_a" | grep -F 'WARNING:' | grep -q "$(printf '\033')"; then
    # The developer-home log row proves arm 2 walked past agent_home_sane
    # into the dev arm (arm discrimination: the two WARNING rows render
    # identical text — only the log channel names the arm).
    pass "tui plugin loop: agent arm renders clean spelling, getent arm renders the scrubbed twin (#1075 pr 2)"
else
    fail "tui plugin loop drive A broken (out=$(printf '%s\n' "$_tui_a" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
_tui_b="$(_tui_run 0)"
if printf '%s\n' "$_tui_b" | grep -F 'WARNING:' | grep -qF "WARNING: $WORK/tui?home/.config/opencode/plugins is a symlink" &&
    ! printf '%s\n' "$_tui_b" | grep -F 'WARNING:' | grep -q "$(printf '\033')"; then
    pass "tui plugin loop: the plugins-leaf arm renders the scrubbed twin (#1075 pr 2)"
else
    fail "tui plugin loop drive B broken (out=$(printf '%s\n' "$_tui_b" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# Drive C (the pr-01085 round-a A1/B1/D4 row): gates pass, no plugins
# symlink, the removal section FAILS (un_rc_q stubbed to fail and
# accumulate) — the removal-failed WARN renders the loop dir through the
# twin. The symlink from drive B is removed first so the flow reaches the
# removal. The absence leg scopes to the WARN rows (the drive's log()
# STUB captures raw — it bypasses the log() channel scrub, #1076 pr 1).
rm -f "${_tui_esc_home:?}/.config/opencode/plugins"
_tui_rcq=1
_tui_c="$(_tui_run 0)"
unset _tui_rcq
if printf '%s\n' "$_tui_c" | grep -F 'WARN:' | grep -qF "remove manually: $WORK/tui?home/.config/opencode/plugins/opencode-permissions-kit" &&
    ! printf '%s\n' "$_tui_c" | grep -F 'WARN:' | grep -q "$(printf '\033')"; then
    pass "tui plugin loop: the removal-failed WARN renders the scrubbed twin (#1085 a A1)"
else
    fail "tui plugin loop drive C broken (out=$(printf '%s\n' "$_tui_c" | tr -d '\000-\037\177')) (#1085 a A1)"
fi
check_live "tui plugin loop: the removal-failed WARN renders the twin (row pin, wrap-grepped; #1085 a A1)" \
    "$LIB" -Fq 'remove manually:'
check_live "tui plugin loop: the removal-failed WARN renders the twin (row pin, second fragment, #1085 a A1)" \
    "$LIB" -Fq '${_un_dir_disp:?}/plugins/opencode-permissions-kit'
# Drive D (issue #1047): getent SILENT — the unresolvable-home cause of
# the loud recorded skip (the DEFAULT_USER-empty arm's twin, the R
# posture: no /home/<name> guess sweeps a directory). The WARN + log
# rows render and the AGENT entry still walks its gate (agent_home_sane
# refuses → its chain WARNING is the proof the loop ran the agent arm).
_tui_d="$(sh -c '
    log() { printf "log: %s\n" "$*"; }
    un_rc_q() { return 0; }
    agent_home_sane() { return 1; }
    dev_home_sane() { return 1; }
    getent() { :; }
    # Healthy-gate stub: this drive tests the empty-capture skip arm,
    # not the health gate (a getent SHELL FUNCTION is a bare-name
    # non-verdict the real gate refuses; issue #1278).
    _un_getent_ok() { return 0; }
    YELLOW=""; NC=""
    DEFAULT_USER="untest-dev1075"
    OPENCODE_USER="opencode"
    eval "$1"
    un_tui_plugins_remove
' _ "$_tui_fn" 2>&1)"
if printf '%s\n' "$_tui_d" | grep -qF "WARN: developer config cleanup skipped — home of 'untest-dev1075' unresolvable" &&
    printf '%s\n' "$_tui_d" | grep -qF "log: dev config cleanup skipped: no resolvable home for untest-dev1075" &&
    printf '%s\n' "$_tui_d" | grep -qF "WARNING: the chain to /home/opencode/.config/opencode contains a symlink"; then
    pass "tui plugin loop: getent-silent dev home is the loud recorded skip, agent entry still runs (#1047)"
else
    fail "tui plugin loop drive D broken (out=$(printf '%s\n' "$_tui_d" | tr -d '\000-\037\177')) (#1047)"
fi
check_live "tui plugin loop: the unresolvable-home skip row (row pin, wrap-grepped; #1047)" \
    "$LIB" -Fq 'developer config cleanup skipped — home of'
check_live "tui plugin loop arms the display twin (construct pin, #1075 pr 2)" \
    "$LIB" -Fq '_un_dir_disp="$(printf'
check_live "tui plugin loop rows render the twin — chain arms (row pin, wrap-grepped; #1075 pr 2)" \
    "$LIB" -Fq 'the chain to $_un_dir_disp contains a symlink'
check_live "tui plugin loop rows render the twin — plugins leaf (row pin, wrap-grepped; #1075 pr 2)" \
    "$LIB" -Fq '$_un_dir_disp/plugins is a symlink'

# --- issue #1278: the uninstall getent health gate -----------------------------
# _un_getent_ok (the #1205 family posture / #1120 shape): only an
# ABSOLUTE command -v hit feeds the [ -x ] probe; a bare name (a shell
# function) and a relative (cwd-PATH) hit are non-verdicts and rc 1.
# The behavioral pair drives the REAL lib: hostile-cwd planted getent
# over un_projects_revert (marker-file proof — the revert loop's home
# exclusions would ride a planted answer) and the bare-name function
# stub (the tui skip arm's gate twin joins the drive family). The
# section refuses into its own designed skip family, nothing acts. The
# conf carries ONE scratch line so the loop body — and with it the
# by-name exec the gate guards — is reachable: the marker leg then
# discriminates live (a gate that always passes sends the planted
# binary into the loop, marker=present), never a vacuous-true row.
_un_hcw="$WORK/un-hostile-cwd"
mkdir -p "$_un_hcw/bin"
printf '#!/bin/sh\n: >"%s"\n' "$WORK/un-planted-marker" >"$_un_hcw/bin/getent"
chmod 755 "$_un_hcw/bin/getent"
printf '%s\n' "$WORK" >"$WORK/un-revert-conf"
_un_hcw_rc=0
_un_hcw_out="$(cd "$_un_hcw" && sh -c '
    PATH="bin:$PATH"
    export PATH
    log() { :; }
    OPENCODE_USER="opencode"
    DEFAULT_USER="untest-dev1278"
    UN_DEV_GROUP=""
    UNINSTALL_PROJECTS_CONF="$1"
    export OPENCODE_USER DEFAULT_USER UN_DEV_GROUP UNINSTALL_PROJECTS_CONF
    . "$2"
    un_projects_revert
' _ "$WORK/un-revert-conf" "$LIB" 2>&1)" || _un_hcw_rc=$?
if [ "$_un_hcw_rc" -eq 0 ] &&
    printf '%s' "$_un_hcw_out" | grep -qF 'project revert skipped — getent is missing or not executable' &&
    [ ! -e "$WORK/un-planted-marker" ]; then
    pass "hostile-cwd planted getent: revert section refuses, planted binary never executed (#1278)"
else
    fail "hostile-cwd planted getent arm drifted (rc=$_un_hcw_rc marker=$([ -e "$WORK/un-planted-marker" ] && echo present || echo absent)) (#1278)"
fi
_un_bare_out="$(sh -c '
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    log() { :; }
    OPENCODE_USER="opencode"
    DEFAULT_USER="untest-dev1278"
    UN_DEV_GROUP=""
    UNINSTALL_PROJECTS_CONF="'"$WORK"'/un-revert-conf"
    export OPENCODE_USER DEFAULT_USER UN_DEV_GROUP UNINSTALL_PROJECTS_CONF
    . "$1"
    un_projects_revert
' _ "$LIB" 2>&1)"
if printf '%s' "$_un_bare_out" | grep -qF 'project revert skipped — getent is missing or not executable' &&
    ! printf '%s' "$_un_bare_out" | grep -qF 'planted-answer'; then
    pass "bare-name getent (shell function): the non-verdict refuses, the function never answers (#1278)"
else
    fail "bare-name getent arm drifted (out=$_un_bare_out) (#1278)"
fi
# drive E: the tui skip arm's gate twin — the same harness as drive D,
# no healthy-gate stub: the getent function stub is a bare-name
# non-verdict, the section joins its skip family with the named cause
# and the agent entry still walks (the chain WARNING is the proof).
_tui_e="$(sh -c '
    log() { printf "log: %s\n" "$*"; }
    un_rc_q() { return 0; }
    agent_home_sane() { return 1; }
    dev_home_sane() { return 1; }
    getent() { printf "x:x:1000:1000::/home/planted-answer:/bin/sh\n"; }
    YELLOW=""; NC=""
    DEFAULT_USER="untest-dev1075"
    OPENCODE_USER="opencode"
    eval "$1"
    un_tui_plugins_remove
' _ "$_tui_fn" 2>&1)"
if printf '%s\n' "$_tui_e" | grep -qF 'developer config cleanup skipped — getent is missing or not executable' &&
    printf '%s\n' "$_tui_e" | grep -qF 'WARNING: the chain to /home/opencode/.config/opencode contains a symlink' &&
    ! printf '%s\n' "$_tui_e" | grep -qF 'planted-answer'; then
    pass "tui plugin loop: bare-name getent joins the skip family, agent entry still runs (#1278)"
else
    fail "tui plugin loop drive E broken (out=$(printf '%s\n' "$_tui_e" | tr -d '\000-\037\177')) (#1278)"
fi
# construct pins, span-scoped per site (extract_func keeps the needle
# off the pin's own argument line — the self-match rule): every site's
# gate line sits inside its own function span.
for _ung_site in un_tui_plugins_remove un_git_heal_remove un_safe_directory_remove un_projects_revert; do
    if extract_func "$LIB" "$_ung_site" | grep -qF '_un_getent_ok'; then
        pass "getent health gate present in $_ung_site (#1278)"
    else
        fail "getent health gate missing in $_ung_site (#1278)"
    fi
done
check_live "the _un_getent_ok helper carries the absolute-value shape (#1278)" \
    "$LIB" -Fq '/*) [ -x "$_ungo_bin" ] && _ungo_ok=1 ;;'

# --- #1076 pr 1: the echo-row family drive (shared construct) --------------------
# $_un_partial is a comma+space joined list of kit-defined step labels (the
# un_rc_q accumulation) — a live hostile value enters only via assignment
# drift, so the drive plants it at the CONSTRUCT level (the g1070 byte
# plant; the shared-drive-plus-spot-pins process — agent/conventions.md,
# "Pin-cost budget (unit suites)", the Tier-B prescription): an un_rc_q
# stub accumulates a hostile label and the REAL section functions run
# (real control flow, real rows — only un_rc_q and the probes' sudo are
# stubbed; the driven sections' routes are host-independent, the
# pr-00263 a F3 precedent). C0+DEL DELETES the planted ESC: every
# twin-rendered WARN row prints without it. The log spot pin rides the
# same construct with
# the REAL log() (sourced, LOG_FILE -> scratch) to cover the log arm —
# the channel scrub's uninstall-side proof; the log row renders the
# scrubbed label in the FILE.
_1076_w="$WORK/r1076"
mkdir -p "$_1076_w"
_1076_out=$(
    (
        # The sudoers section's removal arm now rides the kit-ownership
        # gate (pr-01110 a F2) — the stub answers the gate's probes with
        # the kit link so the rm (and its planted-ESC WARN) stays on the
        # driven path; every other sudo call keeps failing.
        sudo() {
            case "$1" in
                test)
                    shift
                    [ "$1" = -d ] && [ "$2" = /etc/sudoers.d ] && return 0
                    [ "$1" = -L ] && [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] && return 0
                    return 1
                    ;;
                readlink)
                    [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] &&
                        printf '%s' /etc/opencode-permissions-kit/sudoers
                    return 0
                    ;;
                *) return 1 ;;
            esac
        }
        un_rc_q() {
            _un_partial="${_un_partial:+$_un_partial, }rm$(printf '\033')op failed"
            _un_revert_failed=1
        }
        log() { :; }
        trace() { :; }
        un_sudoers_remove
        un_library_remove
        un_umask_remove
    ) 2>&1
) || true
if printf '%s' "$_1076_out" | grep -qF 'WARN: sudoers removal failed (rmop failed)' &&
    printf '%s' "$_1076_out" | grep -qF 'WARN: library removal failed (rmop failed)' &&
    printf '%s' "$_1076_out" | grep -qF 'WARN: umask profile removal failed (rmop failed)' &&
    ! printf '%s' "$_1076_out" | grep -q "$(printf '\033')"; then
    pass "echo-row family: the _un_partial WARN twins render the scrubbed label through the real sections (#1076 pr 1)"
else
    fail "echo-row family scrub leg failed (out=$(printf '%s' "$_1076_out" | tr -d '\000-\037\177')) (#1076 pr 1)"
fi

# Log spot pin: the same hostile-label construct through the REAL log()
# (the g1070 infra shape — no log stub, LOG_FILE pointed at scratch): the
# sudoers FAILED log row lands scrubbed in the file, the raw ESC never
# reaches it.
_1076_log_out=$(
    (
        # Same kit-link stub as the scrub leg above (pr-01110 a F2): the
        # gate's probes must see the kit link so the FAILED log row stays
        # on the driven path.
        sudo() {
            case "$1" in
                test)
                    shift
                    [ "$1" = -d ] && [ "$2" = /etc/sudoers.d ] && return 0
                    [ "$1" = -L ] && [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] && return 0
                    return 1
                    ;;
                readlink)
                    [ "$2" = /etc/sudoers.d/opencode-permissions-kit ] &&
                        printf '%s' /etc/opencode-permissions-kit/sudoers
                    return 0
                    ;;
                *) return 1 ;;
            esac
        }
        un_rc_q() {
            _un_partial="${_un_partial:+$_un_partial, }rm$(printf '\033')op failed"
            _un_revert_failed=1
        }
        trace() { :; }
        LOG_DIR="$_1076_w/log" LOG_FILE="$_1076_w/log/kit.log"
        . "$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/log.sh"
        LOG_DIR="$_1076_w/log" LOG_FILE="$_1076_w/log/kit.log"
        un_sudoers_remove
    ) 2>&1
) || true
if grep -qF 'sudoers removal FAILED (rmop failed)' "$_1076_w/log/kit.log" &&
    ! grep -q "$(printf '\033')" "$_1076_w/log/kit.log"; then
    pass "log spot pin: the sudoers FAILED row lands scrubbed in LOG_FILE through the real loop (#1076 pr 1)"
else
    fail "log spot pin scrub leg failed (out=$(printf '%s' "$_1076_log_out" | tr -d '\000-\037\177'), file: $(cat "$_1076_w/log/kit.log" 2>/dev/null | tr -d '\000-\037\177' | head -3))"
fi
rm -rf "${WORK:?}/r1076"

# --- #1076 pr 1 fix wave a: row pins for the unpinned echo rows (Q4) -------------
# The round-a review found 13 converted rows with no pin of any kind (Q4,
# corrected list): a row-only twin revert ($_x back from $_x_disp) passed
# the suites green. One presence pin per row fragment — row pins, not
# drives (the Tier-B shape); the shared hostile drive above covers the
# class behaviorally. The two gh_dir hint rows carry the IDENTICAL
# physical fragment, so they share a COUNT pin (2 — deleting either row's
# twin drops the count and reds).
check_live "wrapper removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: wrapper removal failed ($_un_partial_disp)'
check_live "xdg-open shim removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: xdg-open shim removal failed ($_un_partial_disp)'
check_live "legacy conf removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: legacy conf removal failed ($_un_partial_disp)'
check_live "legacy sudoers symlink removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: legacy sudoers symlink removal failed ($_un_partial_disp)'
check_live "cli dispatcher removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: cli dispatcher removal failed ($_un_partial_disp)'
check_live "cli not-kit-owned row renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq '$_un_cli_path_disp is not kit-owned'
check_live "git-protection revert WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: git-protection revert failed ($_un_partial_disp)'
check_live "config dirs closing WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'could not fully remove config dirs + runtime artifacts ($_un_partial_disp)'
check_live "legacy library removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: legacy library removal failed ($_un_partial_disp)'
check_live "legacy helper symlink removal WARN renders the twin (row pin, #1088 a Q4)" \
    "$LIB" -Fq 'WARN: legacy helper symlink removal failed ($_un_partial_disp)'
check_live "agents-backup [DRY] paste-me row renders the twins (row pin, #1088 a Q4)" \
    "$LIB" -Fq "sudo mkdir -m 700 '\$_un_ag_dir_disp'"
_ghdir_disp_n="$(live_src "$LIB" | grep -cF 'prints $_un_gh_dir_disp, unset it' || true)"
if [ "$_ghdir_disp_n" = 3 ]; then
    pass "all three gh_dir degrade hints render the twin (count pin 3, #1088 a Q4 + #1278 gate arm)"
else
    fail "gh_dir degrade hints: $_ghdir_disp_n of 3 carry the twin spelling (#1088 a Q4, #1278)"
fi

# --- #1088 b Q1/Q2 + #1088 c C1: pins for fix wave a's own mechanisms -----------
# b-Q1: the three paste-row fallback arms (the A2 degrade-to-raw fix) —
# the fragment is the LEFT side + the `||` join (shfmt canonical form:
# `||` ends the assignment line): it reds on an ARM deletion, on a SCRUB
# deletion that leaves the continuation as an unconditional assignment
# (c C1 — the continuation-only fragment missed exactly that shape), and
# on a join deletion. b-Q2: the two readlink rows pin the RENDERER+twin
# spelling — reverting `printf '%s\n'` back to `echo` reds (the exact
# regression A1 fixes), as does a twin revert.
check_live "agents-backup dir twin degrades-to-raw (fallback pin, #1088 b Q1)" \
    "$LIB" -Fq "_un_ag_dir_disp=\"\$(printf '%s' \"\$_un_ag_dir\" | tr -d '\000-\037\177')\" ||"
check_live "agents-backup src twin degrades-to-raw (fallback pin, #1088 b Q1)" \
    "$LIB" -Fq "_un_ag_src_disp=\"\$(printf '%s' \"\$_un_ag_src\" | tr -d '\000-\037\177')\" ||"
check_live "agents-backup dirname twin degrades-to-raw (fallback pin, #1088 b Q1)" \
    "$LIB" -Fq "_un_ag_dirname_disp=\"\$(printf '%s' \"\$_un_ag_dirname\" | tr -d '\000-\037\177')\" ||"
check_live "sudoers legacy link row renders printf-side with the twin (renderer+twin pin, #1088 b Q2)" \
    "$LIB" -Fq "printf '%s\n' \"/etc/sudoers.d/opencode -> \$_un_leg_link_disp is not kit-owned"
check_live "helper link row renders printf-side with the twin (renderer+twin pin, #1088 b Q2)" \
    "$LIB" -Fq "printf '%s\n' \"/usr/local/sbin/protect-projects.sh -> \$_un_pp_link_disp is not kit-owned"

if [ "$failures" -gt 0 ]; then
    echo "  ${RED}$failures test(s) failed.${NC}"
    exit 1
fi
echo "  ${GREEN}All uninstall-core tests passed.${NC}"
exit 0
