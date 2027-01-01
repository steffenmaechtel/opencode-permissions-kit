# shellcheck shell=sh
# opencode permissions kit -- handover-core.sh
#
# The opk handover subcommand's logic (issue #346 wave shape, #415
# ride-along): the former case arm of bin/opk, moved verbatim. The
# MOVEMENT is pure code movement -- the normalized body equals the old
# arm (re-verified by PR #437 review a's structural diff: verbatim
# modulo indent; in CODE only the two #422 insertions below differ,
# and the old arm's lead comment was hoisted into this header --
# behaviorally invisible), and the
# dispatcher sources this lib and calls handover_core with the args
# after the subcommand. #422 IS this file's one behavioral delta vs
# the old arm: operands whose path chain crosses a symlinked component
# are refused now (the exec-time component walk) where the old arm
# proceeded -- do not read "moved verbatim" as output-identity for
# those inputs. Sourced (never executed) by bin/opk through
# its $LIBDIR (SELF-resolved: the checkout copy when run from a
# checkout, the deployed tree otherwise -- bin/opk always has a real
# $0, no stdin-run anchor needed here), loud abort when the lib is
# missing (the #165 class: no silent arm drop); the pairing guard in
# the dispatcher refuses a version-skewed pairing.
#
# POSIX sh, no top-level side effects (definitions and comments only).
# The function runs in the CALLER's shell (bin/opk sets set -u only)
# and reads the globals the dispatcher sets before the call: LIBDIR,
# INSTALL_CONF, the ui_* helpers (or their dispatcher fallbacks),
# opk_policy_root + _OPK_POLICY_ROOT (sh/path-sane.sh, when present),
# OPK_HANDOVER_ROOT (sudo loop guard). It exits the script on usage
# errors and after the run (the arm did the same).
#
# The #215-era protection set (leaf [ -L ] refuse up front, [ ! -L ]
# recheck immediately before each executor, direction-dependent
# order, chown -R -h, and the find's scan-time link filter — the
# latter dropped by #994 D7, the worker's exec-time leaf skip and
# batch-head refusal replaced it) is extended by the exec-time
# component walk of #422: _ho_chain_sane re-tests every component of
# the operand's chain immediately before the executors -- a parent
# swapped for a symlink between validation and the executors resolves
# the operand through it while the leaf gates pass (the #266 class's
# last unswept sibling). Skip loud on a hit, mirroring the leaf
# gate's wording. #759 restructures the two executors into per-entry
# batched walk workers (_ho_gwalk for g+w, _ho_owalk for the
# re-own): sealed git-protection pointers are skipped (chattr +i
# refuses chmod/chown even for root), both workers re-test every
# parent component and the scan root at exec time (#761 a C2, the
# _fsb_pass gates), the gwalk's worker skips every link operand at
# exec time (no scan-time filter since #994 D7 — a swapped scan root
# must reach the head recheck) while the owalk lchowns them (the
# 0.0.44a V24 link semantics carried over, #761 a C1), and the old
# wholesale 2>/dev/null over the executors is gone -- a failing
# entry names itself.

# Generic ownership switch between the two kit users, for
# mixed-owner trees (e.g. a checkout where BOTH the developer and
# the agent ran builds, like ddev's .gotmp cache): recursive chown
# to <user> + the kit's SHARING group, then g+w — the same
# semantics as the ddev handovers (ddev-handover.sh), applied to
# any path. Every entry is RE-GROUPED to the sharing group
# (OPENCODE_GROUP — entries that carried a foreign group flip to it
# too, #824 D10); both sides keep group access through g+w on that
# group, and only the owner identity flips between the two users.
#   handover me <path>...        -> DEFAULT_USER:OPENCODE_GROUP
#   handover opencode <path>...  -> OPENCODE_USER:OPENCODE_GROUP
# --dry-run prints the plan and changes nothing (no sudo needed).
# System roots AND their subpaths, and whole home directories, are
# refused: hand over trees, not systems. Validation runs BEFORE
# the sudo hop, so argument errors and --dry-run work unprivileged.
# _ho_chain_sane <operand>: the #422 exec-time component walk. The
# validation gates and the leaf [ -L ] refuse above run up front and
# per-operand — a PARENT directory swapped for a symlink between them
# and the executors resolves the operand THROUGH it (the leaf inside
# the target is real, both leaf gates pass) and root find/chown -R
# walk the out-of-tree victim: the #266 class's last unswept sibling
# (chain-walker shape of _ddev_components_sane, ddev-handover.sh /
# agent_home_sane, staged-write.sh). Walks EVERY component of the
# operand's absolute lexical chain — realpath -s normalizes without
# ever resolving symlinks, so the walk sees the ORIGINAL names the
# executors act on; a relative operand is prefixed with the KERNEL
# cwd (pwd -P — the same cwd the find/chown/chmod executors resolve
# their raw operands from, #948). Never the logical $PWD: under a
# symlinked logical cwd the old $PWD join kept the link spelled in
# the walked chain (a phantom chain the executors never touch) and
# over-refused every admitted relative form. When realpath is absent
# the #437 fallback keeps the raw prefixed form — the pwd -P join
# keeps that arm physical-anchored too. (If the kernel cwd cannot be
# determined at all — the directory deleted under the process — the
# anchor degenerates to empty and the join names a root-anchored
# /operand nothing resolves. A relative operand from a cwd already
# dead at VALIDATION is refused loud by the [ -e ] gate before the
# walk (probed 2026-12-19: chown and find fail ENOENT loud on a named
# operand — only the bare-dot root is silently tolerated; what the
# gate buys is the early UNPRIVILEGED refusal with a named cause); in
# the validation-to-exec race window the operand reaches and passes
# the walk harmlessly — the executors fail loud from that same dead
# cwd. Absolute operands never join an anchor.)
# Validation refuses the dot/dotdot/slash forms outright (leading
# dotdot included, see the form gate). String ops only: spaced paths
# survive.
# Returns 1 on the FIRST link component.
_ho_chain_sane() {
    _hcs_path="$1"
    case "$_hcs_path" in
        /*) ;;
        *)
            # Sentinel-guarded anchor: command substitution strips
            # trailing LF bytes, so a kernel cwd named with a trailing
            # LF loses its last byte in a plain $(pwd -P) and the join
            # names a phantom sibling — the belt passed vacuously
            # there (probed 2026-12-19, #1119 a S1). The sentinel
            # carries the cwd through the substitution whole; the
            # strips peel the sentinel, then pwd's terminating
            # newline. An undeterminable cwd leaves sentinel-only
            # output and degenerates to the empty anchor as before.
            _hcs_anchor="$(
                pwd -P
                printf x
            )"
            _hcs_anchor="${_hcs_anchor%x}"
            _hcs_anchor="${_hcs_anchor%?}"
            _hcs_path="$_hcs_anchor/$_hcs_path"
            ;;
    esac
    _hcs_path="$(realpath -s "$_hcs_path" 2>/dev/null || printf '%s' "$_hcs_path")"
    _hcs_rest="${_hcs_path#/}"
    _hcs_pre=""
    while [ -n "$_hcs_rest" ]; do
        case "$_hcs_rest" in
            */*)
                _hcs_pre="$_hcs_pre/${_hcs_rest%%/*}"
                _hcs_rest="${_hcs_rest#*/}"
                ;;
            *)
                _hcs_pre="$_hcs_path"
                _hcs_rest=""
                ;;
        esac
        [ -L "$_hcs_pre" ] && return 1
    done
    return 0
}

# _ho_gwalk <root> <copy>: the group-write walk — chmod g+w over every
# non-symlink entry below <root>, batched through a find worker
# (#759). <copy> is the stripped display twin (_ho_show) of <root> —
# render-only, the recheck row shows the copy. Sealed git-protection
# pointers (.git as a regular FILE with
# the immutable flag, #704/#754) refuse chmod even for root (EPERM —
# the seal IS the protection) and are SKIPPED: the pointer ships
# dev:opencode 664 before its nail, so g+w already holds on every
# kit-created pointer. Symlinks are never chmod'd by THIS walk: plain
# chmod WOULD follow an operand link, so the worker skips every link
# entry at exec time (the leaf re-check below) — the skip is the
# guard, never chmod itself (#761 a C1/C7; the re-own walk below
# includes links instead, chown -h is an lchown). The find carries NO
# ! -type l filter (#994 D7): the old scan-time drop emptied the batch
# when the scan root itself was a symlink — rc 0, the head recheck
# below never ran, and the me-target arm printed its success row over
# a missing g+w leg. Unfiltered, the swapped root arrives as the
# batch's sole operand, the worker fires, and the recheck refuses it
# loud — the owalk twin's shape. Parents get the
# #211 a F1 treatment (#761 a C2): every component between the scan
# root and the operand is re-tested per entry, and the scan root per
# batch (the #421 shape of the _fsb_pass worker) — an operand whose
# path crosses a link planted mid-walk is skipped, never acted on
# through the swap. Residual: the microsecond gap between an entry's
# recheck and its chmod (the accepted residual the fs-baseline
# worker documents for the same walk). Worker-string rules:
# apostrophe-free comments, no single quotes (an apostrophe would
# terminate the single-quoted worker string) — the lsattr flags
# field is isolated by parameter expansion, never a grepped whole
# line (a path containing i would false-positive the skip). A
# missing lsattr leaves the skip inert: the entry stays a normal
# operand and a real EPERM fails the walk loud.
# _ho_show <value>: the display twin of a handover operand — the
# _ddev_migrate_show model (sh/ddev-migrate.sh): LC_ALL=C sed collapses
# non-printable byte runs AND backslash runs to one '?' each
# (run-collapsing — a multi-byte UTF-8 character shares one '?'). The
# tr leg runs FIRST: sed is line-oriented, so an interior LF (0x0A)
# rides every s/// leg untouched — converting it to a C0 byte hands the
# row-forgery byte to the sed run-collapse (an LF run degrades to one
# '?'), review #1064 a A1; the model's own LF residual is issue #943's
# rowset. The plain echo rows of the preview/live loops and the
# workers' recheck rows render ONLY this copy: dash echo re-materializes
# \n-style sequences from a raw operand into forged transcript rows (the
# #925 D7 class), and an unstripped control byte reaches the terminal
# raw. Display only — the raw operand stays the gates', walks' and
# executors' currency.
_ho_show() {
    printf '%s' "$1" | tr '\012' '\001' | LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/[\\][\\]*/?/g'
}

_ho_gwalk() {
    # No ! -type l filter (the header names the reason: #994 D7) — a
    # symlinked scan root must reach the worker so its head recheck
    # can refuse the batch loud.
    find "$1" -exec sh -c '
        _root=$1
        # Render strip (issue #1055): the display copy travels as the
        # fixed argv AFTER the root — the worker string stays
        # apostrophe-free (the conventions sh -c rule) and the recheck
        # row renders the copy, never the raw root.
        _root_show=$2
        shift 2
        if [ -L "$_root" ]; then
            echo "  warn: scan root $_root_show became a symlink — batch refused" >&2
            exit 1
        fi
        _fail=0
        for _p in "$@"; do
            [ -L "$_p" ] && continue
            case "$_p" in
            "$_root"/*)
                _pre=$_root
                _rest=${_p#"$_root"/}
                while [ -n "$_rest" ]; do
                    case "$_rest" in
                        */*) _pre=$_pre/${_rest%%/*}
                             _rest=${_rest#*/} ;;
                        *) _rest="" ;;
                    esac
                    [ -L "$_pre" ] && continue 2
                done
                ;;
            esac
            case "$_p" in
            */.git)
                if [ -f "$_p" ]; then
                    _v=$(lsattr "$_p" 2>/dev/null)
                    _v=${_v%% *}
                    case "$_v" in
                    *i*) continue ;;
                    esac
                fi
                ;;
            esac
            chmod g+w "$_p" || _fail=1
        done
        [ "$_fail" -eq 0 ]
    ' sh "$1" "$2" {} +
}

# _ho_owalk <root> <user> <group> <copy>: the ownership walk — chown -h per
# entry, batched (#759; replaces the old chown -R -h single command,
# which could not exclude a sealed pointer). <copy> is the stripped
# display twin (_ho_show) of <root> — render-only, the recheck row
# shows the copy. LINKS ARE INCLUDED:
# chown -h acts on the link inode itself (lchown) and never
# dereferences, so every symlink below <root> — scanned or planted
# after the scan — is re-owned as the new owner own link: the
# 0.0.44a V24 semantics of chown -R -h, carried over per entry
# (#761 a C1 — the first cut of this worker skipped links like the
# gwalk does, silently dropping the re-own for them). Sealed
# git-protection pointers are skipped like everywhere (the seal
# refuses chown too). The parent-component recheck and the per-batch
# scan-root recheck are the gwalk's (#761 a C2); the leaf is
# deliberately NOT [ -L ]-checked here — a link operand is a
# legitimate lchown target, and -h makes the act safe by
# construction. user and group travel as fixed argv, never
# interpolated into the worker string. The root travels as the
# worker's $1 — the gwalk's argv order — because the per-batch
# scan-root recheck at the head tests $1: the historical
# <user> <group> <root> order handed the worker the USERNAME
# there, the recheck lstatted that name as a relative path and
# the refusal was dead code — a root swapped between the scan and
# the batch ran silently through the swap onto out-of-tree
# entries (#962 D8). The stripped display copy (_ho_show, issue
# #1055) rides as the LAST fixed argument — render-only, the
# recheck row shows the copy.
_ho_owalk() {
    find "$1" -exec sh -c '
        _root=$1
        _u="$2"
        _g="$3"
        # Render strip (issue #1055): the display copy travels as the
        # LAST fixed argument (after user and group — the #962 D8
        # invariant below is untouched: the recheck still tests the
        # root at $1) and the recheck row renders the copy.
        _root_show=$4
        shift 4
        if [ -L "$_root" ]; then
            echo "  warn: scan root $_root_show became a symlink — batch refused" >&2
            exit 1
        fi
        _fail=0
        for _p in "$@"; do
            case "$_p" in
            "$_root"/*)
                _pre=$_root
                _rest=${_p#"$_root"/}
                while :; do
                    case "$_rest" in
                        */*) _pre=$_pre/${_rest%%/*}
                             _rest=${_rest#*/}
                             [ -L "$_pre" ] && continue 2 ;;
                        *) break ;;
                    esac
                done
                ;;
            esac
            case "$_p" in
            */.git)
                if [ -f "$_p" ]; then
                    _v=$(lsattr "$_p" 2>/dev/null)
                    _v=${_v%% *}
                    case "$_v" in
                    *i*) continue ;;
                    esac
                fi
                ;;
            esac
            chown -h "$_u:$_g" -- "$_p" || _fail=1
        done
        [ "$_fail" -eq 0 ]
    ' sh "$1" "$2" "$3" "$4" {} +
}

# _ho_sealed_note <root>: dry-run preview helper — counts sealed
# pointers below <root> and notes that the real run leaves them
# untouched (#759; what --dry-run announces must match what the run
# does, the 0.0.39i F4 principle). Fail-soft by design: an unreadable
# subtree or a failing helper suppresses the note — the note is
# preview-only, the executor skip is the enforced arm.
_ho_sealed_note() {
    # Newline-safe enumeration (#967 D7): the old preview wrote a
    # `find -print` list and read it line-wise — a project path with an
    # embedded LF split into two wrong rows, lsattr failed soft on
    # both, and the sealed count missed (the note never printed). The
    # count now rides the same find -exec per-file shape the enforced
    # walks below use (newline-safe by construction — the path travels
    # as one argv, never as a printed line): the worker probes one file
    # per lsattr call and prints one marker row per sealed pointer; the
    # parent counts marker rows. No temp file, no mktemp arm — an
    # unwritable $TMPDIR cannot degrade the preview anymore; the
    # fail-soft contract stays (an unreadable subtree or a failing
    # helper yields an empty marker stream and no note).
    _hsn_n=$(
        find "$1" -name .git -type f -exec sh -c '
            for _hsn_p in "$@"; do
                _hsn_v=$(lsattr "$_hsn_p" 2>/dev/null)
                case "${_hsn_v%% *}" in
                *i*) printf "x\n" ;;
                esac
            done
        ' _ {} + 2>/dev/null | wc -l
    )
    # wc shape discipline (#1113 a B2): GNU and busybox print a bare
    # digit on stdin, but a column-padding wc (the BSD shape) would
    # leave leading spaces in the count AND the rendered note below —
    # strip the longest space-ending prefix so both stay digit-only.
    _hsn_n=${_hsn_n##* }
    if [ "$_hsn_n" -gt 0 ]; then
        # Display twin (#1076 pr 3, the ledger's numeric B row): a loop
        # counter — digits only, no byte hostility possible; C0+DEL for
        # family uniformity, echo-side (the commissioned conversion,
        # vacuous even — the update-core :1316 form). Raw $_hsn_n stays
        # the -gt gate's operand.
        _hsn_n_disp="$(printf '%s' "$_hsn_n" | tr -d '\000-\037\177')"
        echo "  would leave $_hsn_n_disp sealed .git pointer(s) untouched (git-protection, chattr +i)"
    fi
    return 0
}

handover_core() {
    _ho_err() {
        ui_error "$1"
        echo "  usage: opk handover <me|opencode> <path>... [--dry-run]" >&2
        exit 1
    }
    [ "$#" -ge 2 ] || _ho_err "handover: need a target (me or opencode) and at least one path"
    _ho_target="$1"
    shift
    _ho_dry=0
    _ho_npaths=0
    for _ho_a in "$@"; do
        if [ "$_ho_a" = "--dry-run" ]; then
            _ho_dry=1
        else
            _ho_npaths=$((_ho_npaths + 1))
        fi
    done
    # (#370 a E2): `handover me --dry-run` (a forgotten path) passed
    # the $#-ge-2 gate above, every consumer loop skipped the flag,
    # and the dry run exited 0 printing NOTHING -- a forgotten path
    # read as a clean dry run. Flags are not operands; refuse.
    if [ "$_ho_npaths" -lt 1 ]; then
        _ho_err "handover: need at least one path (--dry-run only previews real paths)"
    fi
    # Usage errors first: a wrong target must not be masked by a
    # missing install.conf (e.g. dev checkouts without an install).
    case "$_ho_target" in
        me | opencode) ;;
        *) _ho_err "handover: unknown target '$_ho_target' (me or opencode)" ;;
    esac
    [ -f "$INSTALL_CONF" ] || _ho_err "handover: $INSTALL_CONF not found — is the kit installed?"
    # Quote-strip like the DOCTOR_USER idiom (#785 b A1): a hand-quoted
    # value would fail the id-gate below on the quoted name.
    _ho_getconf() { sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"; }
    _ho_group=$(_ho_getconf OPENCODE_GROUP)
    [ -n "$_ho_group" ] || _ho_err "handover: install.conf has no OPENCODE_GROUP"
    case "$_ho_target" in
        me) _ho_user=$(_ho_getconf DEFAULT_USER) ;;
        opencode) _ho_user=$(_ho_getconf OPENCODE_USER) ;;
    esac
    [ -n "$_ho_user" ] || _ho_err "handover: install.conf has no user for '$_ho_target'"
    # Shape-gate the conf value (#892, the #670 a M2 sibling idiom):
    # an option-shaped value (`-n`, `--`) steers the id probe below as
    # a FLAG — `id -u -n` self-passes with the CALLER's identity, and
    # the chown walk then fails per-operand loudly instead of this
    # command's designed "user does not exist" refusal. The contract
    # is arm-aware, per each key's sibling class: DEFAULT_USER (the
    # developer) has no canonical literal — refuse, the sanitized form
    # in the message (pr-00263 a F9 class); OPENCODE_USER falls back
    # to the canonical literal, loudly (the ddev-as-opencode /
    # doctor DOCTOR_USER contract) — the id probe below refuses if
    # even that user does not exist.
    case "$_ho_user" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _ho_bad="$(printf '%s' "$_ho_user" | tr -c 'A-Za-z0-9_.-' '?')"
            case "$_ho_target" in
                me) _ho_err "handover: invalid DEFAULT_USER value in install.conf ('$_ho_bad')" ;;
                opencode)
                    echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ho_bad') — falling back to 'opencode'" >&2
                    _ho_user=opencode
                    ;;
            esac
            ;;
    esac
    id -u "$_ho_user" >/dev/null 2>&1 || _ho_err "handover: user '$_ho_user' does not exist"
    # Group parity with the user side (#932 D3/G3): the group feeds the
    # chown -h walks below with no further check — a hand-edited
    # ('devs # shared': the quote-strip above removes only edge quotes)
    # or renamed conf group passed the empty-only refusal and degraded
    # into per-entry chown failures ("handover failed: <path>") instead
    # of the designed one-line refusal. The user-side treatment,
    # mirrored:
    #   (1) shape gate — the charset twin of the user case above; a
    #       garbage-shaped value falls back to the canonical literal,
    #       sanitized WARN (the OPENCODE_USER arm's contract — the key
    #       has a canonical literal);
    #   (2) live-wins — the LIVE primary group of the agent user wins
    #       over any stale conf entry (heal-index-head's #818 a G1
    #       shape): the sharing group IS the agent's own usergroup, so
    #       the probe keys on OPENCODE_USER in BOTH targets (`me` hands
    #       to DEFAULT_USER:sharing-group, `opencode` to
    #       OPENCODE_USER:sharing-group — the group is the agent's in
    #       both). The agent name for the probe is resolved per target:
    #       in `opencode` mode that is the surfaced `_ho_user` above —
    #       the same read, already shape-gated and WARNed there (no
    #       double WARN); in `me` mode the read is fresh here and gets
    #       the sourced-fallback gates' loud contract (they warn
    #       sanitized — the value steers which group the live probe
    #       resolves, the operator should know; git-protection's
    #       per-call helper gate is the documented quiet exception).
    #   (3) existence — when the live probe cannot resolve (agent user
    #       absent, reachable only in `me` mode: `opencode` mode's
    #       target user IS the agent user and passed the id gate above),
    #       the conf/canonical value is existence-checked: the one-line
    #       refusal, never the per-entry failures.
    case "$_ho_group" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _ho_gbad="$(printf '%s' "$_ho_group" | tr -c 'A-Za-z0-9_.-' '?')"
            echo "WARN: invalid OPENCODE_GROUP value in install.conf ('$_ho_gbad') — falling back to 'opencode'" >&2
            _ho_group=opencode
            ;;
    esac
    if [ "$_ho_target" = opencode ]; then
        _ho_ag=$_ho_user
    else
        _ho_ag=$(_ho_getconf OPENCODE_USER)
        _ho_ag=${_ho_ag:-opencode}
        case "$_ho_ag" in
            *[!A-Za-z0-9_.-]* | [.-]* | *[.])
                _ho_ag_bad="$(printf '%s' "$_ho_ag" | tr -c 'A-Za-z0-9_.-' '?')"
                echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ho_ag_bad') — the group probe falls back to 'opencode'" >&2
                _ho_ag=opencode
                ;;
        esac
    fi
    _ho_live_group="$(id -gn "$_ho_ag" 2>/dev/null || true)"
    if [ -n "$_ho_live_group" ]; then
        _ho_group="$_ho_live_group"
    else
        # Health gate BEFORE the by-name exec (issue #1205, the #1120
        # family shape): a planted or broken getent must never answer
        # the group-existence check, so only an absolute executable
        # first-hit runs it and the gate failure refuses fail-closed
        # with the named cause (the #1205 posture — preserves today's
        # rc-127 refusal on a getent-less host, cause now named). The
        # live-wins arm above never reaches this gate: `id -gn`
        # succeeding needs no getent.
        _ho_ge_bin="$(command -v getent 2>/dev/null || true)"
        _ho_ge_ok=0
        case "$_ho_ge_bin" in
            /*) [ -x "$_ho_ge_bin" ] && _ho_ge_ok=1 ;;
        esac
        if [ "$_ho_ge_ok" -eq 0 ]; then
            _ho_err "handover: getent is required but not installed or not executable — the group""\
 existence check cannot run (install the getent provider, e.g. the libc-bin package)"
        fi
        getent group "$_ho_group" >/dev/null 2>&1 ||
            _ho_err "handover: group '$_ho_group' does not exist (agent user '$_ho_ag' unresolvable)"
    fi
    # Display twin (#1075 Tier A pr 2) — armed AFTER the live-wins overwrite,
    # ORDER-SENSITIVE: the OPENCODE_GROUP charset gate above runs BEFORE this
    # block, and a gate before a live-wins assignment does not cover the
    # render (the census method's order rule). $_ho_group here is the
    # getent-class `id -gn` output (or the gate-clean conf value / literal
    # fallback in the else arm) — a foreign system value the operator must
    # read back, so the C0+DEL value idiom; backslash survives the strip
    # (winbind-style DOMAIN\group), so the rows below render printf-side
    # (#1083 a A1). The three loop rows and the real-run progress row
    # render the twin (the progress row covered since the pr-01085
    # round-a A2/B3/D1 finding). The group-existence refusal in the
    # live-wins else arm renders the raw value — which there is always
    # the gate-clean conf value or the literal fallback (the live-wins
    # value never reaches that arm: it exists only when the probe
    # returned empty). Raw $_ho_group stays the chown/chmod currency.
    _ho_group_show="$(printf '%s' "$_ho_group" | tr -d '\000-\037\177')"
    # Developer-home getent twin (issue #1214): the literal /home
    # children case below keys top-level /home spellings only — a
    # relocated developer home (/var/home/alice, /home/users/alice)
    # passed it while the writer and the #1213 readers key the getent
    # spelling. DEFAULT_USER resolves in-file (the me-target read
    # above); the fresh read here covers the opencode target too (the
    # refusal protects the developer's home regardless of the handover
    # direction). Shape-gated to empty: a damaged conf leaves the leg
    # inert, never an exit (no canonical developer literal).
    # Health gate BEFORE the by-name exec (issue #1205, the #1120
    # family shape): a planted or broken getent never resolves the
    # passwd twin — the empty home keeps the whole-home compare leg
    # inert (this leg's designed degrade: a damaged conf never exits,
    # the /home literal leg still covers — relocated-home spellings
    # degrade with the twin when getent is unusable, the pre-wave
    # parity).
    _ho_dge_bin="$(command -v getent 2>/dev/null || true)"
    _ho_dge_ok=0
    case "$_ho_dge_bin" in
        /*) [ -x "$_ho_dge_bin" ] && _ho_dge_ok=1 ;;
    esac
    _ho_dev_home=""
    _ho_du=$(_ho_getconf DEFAULT_USER)
    case "$_ho_du" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.]) _ho_du="" ;;
    esac
    [ -n "$_ho_du" ] && [ "$_ho_dge_ok" -eq 1 ] &&
        _ho_dev_home="$(getent passwd "$_ho_du" 2>/dev/null | cut -d: -f6 || true)"
    for _ho_a in "$@"; do
        [ "$_ho_a" = "--dry-run" ] && continue
        _ho_np=$(realpath -m "$_ho_a" 2>/dev/null || printf '%s' "$_ho_a")
        # Display twin (#1076 pr 3, the operator-argv fold — the #1056
        # fold-comment cluster): the refusal rows below render the argv
        # value that FAILED each gate. Operator argv, C0+DEL — the
        # renderers are ui_error/printf-family (no re-materialization
        # leg, sh/ui.sh), so the composed rows paste faithfully.
        # Vacuous-today is NOT claimed: argv is live operator input, the
        # one genuinely hostile route in this file. Raw $_ho_a/$_ho_np
        # stay every gate's, realpath's and executor's currency.
        _ho_a_show="$(printf '%s' "$_ho_a" | tr -d '\000-\037\177')"
        _ho_np_show="$(printf '%s' "$_ho_np" | tr -d '\000-\037\177')"
        # Same policy shape as project_path_sane: system roots AND
        # their subpaths are refused — /etc/apache2 or /usr/local/foo
        # must not pass just because they are not the exact root
        # (review 0.0.39b S2). One deliberate difference: /tmp
        # subpaths stay allowed — handing over a temp build tree is
        # a legitimate ops action, and the baseline's reason to
        # refuse /tmp/* (project roots) does not apply here.
        case "$_ho_np" in
            # #377 (review #370 a O1) + pr-00429 a A1: FHS-complete
            # /var families — path-sane.sh parity.
            / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
                /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
                /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /tmp | /var/tmp/* | \
                /usr | /usr/* | /var | /var/tmp | /var/account | /var/account/* | /var/backups | \
                /var/backups/* | /var/cache | /var/cache/* | /var/crash | /var/crash/* | \
                /var/games | /var/games/* | /var/lib | /var/lib/* | /var/local | /var/local/* | \
                /var/lock | /var/lock/* | /var/log | /var/log/* | /var/mail | /var/mail/* | \
                /var/opt | /var/opt/* | /var/run | /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
                _ho_err "handover: refusing system path '$_ho_np_show'""\
 — hand over project trees, not system (sub)paths"
                ;;
        esac
        case "$_ho_np" in
            /home/*) [ "$(dirname "$_ho_np")" = "/home" ] &&
                _ho_err "handover: refusing whole home directory '$_ho_np_show' — hand over subpaths" ;;
        esac
        # The getent twin (#1214): exact match on the resolved operand —
        # realpath -m at the normalization already collapses existing
        # symlinked parents, so an aliased OPERAND spelling of the home
        # lands on the passwd string. (#1290 a M1) The passwd string
        # itself can route through a symlinked component — the twin
        # realpaths the passwd string (the operand side was resolved
        # above; NOT the four-leg reader shape, which realpaths at the
        # comparison — the narration the #1290 b B3 review corrected):
        # a SYMLINKED passwd string refuses through the resolved leg —
        # in that world realpath -m lands BOTH operand spellings on the
        # physical form. An operand aliasing a PHYSICAL passwd string
        # (or the degrade below) refuses through the lexical leg.
        # Degrade: a realpath failure empties the resolved leg via the
        # || true and the normalization's own fallback keeps the raw
        # operand — the lexical leg is the refusal left on a
        # realpath-absent host (pinned in the degrade drive,
        # test-kit-cli.sh). The row names the passwd leg (arm-unique vs
        # the literal /home-children row above — a pin must be able to
        # tell which arm refused, the #626 arm-discrimination duty).
        if [ -n "$_ho_dev_home" ]; then
            _ho_dh_res="$(realpath "$_ho_dev_home" 2>/dev/null || true)"
            if [ "$_ho_np" = "$_ho_dev_home" ] ||
                { [ -n "$_ho_dh_res" ] && [ "$_ho_np" = "$_ho_dh_res" ]; }; then
                _ho_err "handover: refusing whole home directory '$_ho_np_show' (the developer's passwd home)""\
 — hand over subpaths"
            fi
        fi
        # Slash-terminated operands are symlink-gate-blind (0.0.44a
        # V2; dotdot final/mid components added 0.0.44b W3 — same
        # class; the MID single-dot form joined 0.0.45c S7): path
        # resolution goes through the link before lstat ever sees
        # one — [ -L "x/" ], [ -L "x/.." ] and [ -L "x/./y" ] are
        # FALSE while the recursive walk commands and find act on the
        # resolved
        # TARGET (a trailing slash: the link itself; "..": the link
        # target's PARENT; "./": through an intermediate link).
        # Checked on the RAW operand, after the path policy above
        # (which sees the resolved form): "/" is a system root, not
        # a form error, but "x/", "x/..", "a/../b" and "x/./y" into
        # a project tree are exactly the bypasses.
        # LEADING dotdot forms join the refusal (#926): ".." and
        # "../x" matched none of the mid/trailing patterns. Refusing
        # the spelling outright is resolution-shape-independent: the
        # belt keeps every dotdot class refused whatever the exec-time
        # walk anchors at (#948 anchors it at the kernel cwd, where a
        # LEADING ".." happens to consume lexically the way the kernel
        # resolves it — the mid/trailing forms behind a link component
        # stay kernel-divergent and refused above), and the walk never
        # rides a ".." component at all. The dot-LEADING forms stay
        # admitted: "." and "./x" carry no ".." to consume, and with
        # the kernel-cwd anchor (#948) the walked chain IS the chain
        # the executors resolve — realpath -s strips only the leading
        # "./". Validation's realpath -m reading and the walk's pwd -P
        # join AGREE for these forms: the old logical-anchor
        # over-refusal of "." and "./x" under a symlinked cwd is gone
        # (they used to refuse there, they pass now).
        case "$_ho_a" in
            */ | */. | *//* | */./* | */.. | */../* | .. | ../*)
                _ho_err "handover: '$_ho_a_show' carries a slash/dotdot path form — pass the path itself""\
 (symlink gates cannot see through trailing slashes, dot components or .. components)"
                ;;
        esac
        # Dash-leading operands join the refusal (#962 D6): the bare
        # dash form matched none of the slash/dotdot forms above, but
        # raw spelling dies inside argv parsing — realpath -m reads it
        # as an option (the fallback above keeps the raw form) and the
        # workers' find "$1" parses it as a predicate ("unknown
        # predicate"). Every act fails or is refused, nothing silent —
        # but no message named the operand spelling as the cause. The
        # ./ prefix reaches the executors dash-free; refuse the bare
        # form with that hint (--dry-run is consumed above and never
        # reaches this gate).
        case "$_ho_a" in
            -*)
                _ho_err "handover: '$_ho_a_show' starts with a dash — pass it as './$_ho_a_show'""\
 (dash-leading paths parse as command options, never as paths)"
                ;;
        esac
        # A .git FILE operand is the git-protection POINTER itself
        # (#761 a C6): both spellings misbehave — repo/.git matches
        # the walks' sealed-skip pattern (skipped silently, then the
        # success line prints over a no-op) while a bare .git does
        # not match it (EPERM, "handover failed"). A .git DIRECTORY
        # stays a legal operand (the classic gitdir — directories
        # are never sealed; round b caught the first cut refusing
        # it, #761 b B1). Refuse the pointer with the named cause.
        if [ -f "$_ho_np" ]; then
            case "${_ho_np##*/}" in
                .git)
                    _ho_err "handover: refusing .git pointer '$_ho_np_show'""\
 — hand over the project tree, not the pointer"
                    ;;
            esac
        fi
        [ -e "$_ho_np" ] || _ho_err "handover: no such path: $_ho_a_show"
    done
    # Declared container-tree warning (#352 / #313 phase 3): when a
    # 'me' takeover covers -- or sits inside -- a tree the project
    # declares in its opk.json, the re-own destroys exactly the
    # ownership state doctor classifies (#312: 'handover me' over
    # the whole project re-poisons container-written outputs; a
    # partial takeover inside a declared tree does the same).
    # Resolution is walk-up discovery since phase 4 (#353): the
    # policy is found the way doctor finds it by default -- from
    # the cwd upward, the NEAREST opk.json wins (a nested project
    # shadows any parent's) -- through the ONE shared leaf lib
    # (sh/path-sane.sh), not a per-command copy. No hit anywhere:
    # nothing to compare, no row (v1 shape). Advisory only: it
    # never blocks, and fires in --dry-run too (the dry run
    # previews what the real run does, 0.0.39i F4 class). The root
    # re-entry skips it -- the unprivileged pass showed it already.
    if [ "$_ho_target" = me ] && [ "${OPK_HANDOVER_ROOT:-}" != 1 ]; then
        _ho_policy_dir="$(realpath -m . 2>/dev/null || printf '%s' "$PWD")"
        # (#357 a A1, same class as doctor.sh's arm): the fallback
        # re-feeds raw input -- normalize a non-absolute result with
        # cd+pwd so the walker never receives a relative path (its
        # own belt refuses those; when even cd fails the attempt
        # ends without a hang). A logical $PWD with ".." components
        # can still walk ancestors in non-physical order when
        # realpath is absent -- accepted residual, recorded in the
        # round-a comment.
        case "$_ho_policy_dir" in
            /*) ;;
            *)
                _ho_norm="$(cd . 2>/dev/null && pwd)" &&
                    _ho_policy_dir="$_ho_norm"
                ;;
        esac
        if [ "$_OPK_POLICY_ROOT" = 1 ]; then
            if _ho_found="$(opk_policy_root "$_ho_policy_dir")"; then
                _ho_policy_dir="$_ho_found"
            fi
        fi
        if [ -f "$_ho_policy_dir/opk.json" ]; then
            # tolerant advisory read (doctor's strict validation is
            # deliberately not duplicated -- but the policy shapes
            # this reader CHECKS that doctor's validator rejects
            # take the same arm as broken JSON: exit 1 -> the warn
            # row below, the takeover proceeds. Covers top level
            # not an object, containerTrees not an array, and
            # control characters inside a declared path (#356 a
            # A3/B3) -- newline-split fragments can never reach the
            # matching loop this way. Note-field shapes are
            # deliberately tolerated (notes never affect matching).
            _ho_trc=0
            _ho_trees="$(
                python3 -I - "$_ho_policy_dir/opk.json" 2>/dev/null <<'PYEOF'
import json
import sys

# Locale-independent stdout (#510 M2): declared tree paths tolerate
# non-ASCII (only control characters are gated below), and a 7-bit host
# locale (LC_ALL=C with the PEP 538/540 escapes disabled) makes a plain
# sys.stdout.write raise UnicodeEncodeError -- the surrounding shell
# misreads the rc as an unreadable opk.json. Same pin as the jsonc
# parser (#485 F23).
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
try:
    # utf-8-sig, not plain utf-8 (#661 P2 class, #675 a M1): opk.json is
    # hand-edited per the docs, and a leading Windows BOM used to land
    # in this except as a bare rc 1 the caller misreads as "unreadable
    # opk.json". Same pin as the jsonc parser's read paths.
    with open(sys.argv[1], "r", encoding="utf-8-sig") as f:
        doc = json.load(f)
except Exception:
    sys.exit(1)
if not isinstance(doc, dict):
    sys.exit(1)
trees = doc.get("containerTrees", [])


def _cntrl(c):
    # Same set as doctor's validator (#370 a C1 sweep): DEL (0x7F) and
    # C1 (0x80-0x9F) reach the warning text below as display injection.
    o = ord(c)
    return o < 32 or o == 127 or 0x80 <= o <= 0x9F


if not isinstance(trees, list):
    sys.exit(1)
for e in trees:
    p = e.get("path") if isinstance(e, dict) else e
    if not isinstance(p, str) or not p or any(_cntrl(c) for c in p):
        sys.exit(1)
    sys.stdout.write(p + "\n")
PYEOF
            )" || _ho_trc=$?
            if [ "$_ho_trc" -ne 0 ]; then
                ui_warn "opk.json at $_ho_policy_dir is unreadable -- declared-tree warning skipped"
            else
                printf '%s\n' "$_ho_trees" | while IFS= read -r _ho_decl; do
                    [ -n "$_ho_decl" ] || continue
                    # Display twin (#1076 pr 3, the fold's $_ho_decl rows):
                    # the skip/warn rows render the declared-tree value
                    # that failed the form belt or matched the operand —
                    # opk.json policy content (conf-derived, external),
                    # C0+DEL printf-family (ui_detail/ui_warn). Raw
                    # $_ho_decl stays the form gates' and realpath's
                    # currency.
                    _ho_decl_show="$(printf '%s' "$_ho_decl" | tr -d '\000-\037\177')"
                    # belt: only comparable relative path forms can
                    # be matched -- a STRICTER structural+shell set
                    # than doctor's path_error (which rejects globs
                    # too but TOLERATES non-ASCII; this belt refuses
                    # the glob class as well, #729 a A1, and
                    # additionally drops |&<> so fragments of a
                    # mangled policy cannot even reach the warning
                    # TEXT, #356 a A8/B3). A skip is never silent:
                    # the detail row names the declaration that
                    # forfeits the warning (#356 a C7).
                    _ho_badform=0
                    case "$_ho_decl" in
                        /* | */ | . | ./* | .. | ../* | */. | */./* | */.. | */../* | *//* | *\\*) _ho_badform=1 ;;
                    esac
                    # glob metacharacters too (#729 a A1, the class
                    # doctor's path_error refuses) — a separate case
                    # keeps the structural list inside the ratchet.
                    case "$_ho_decl" in
                        *[\*\?\[]*) _ho_badform=1 ;;
                    esac
                    # doctor's path_error refuses these five as shell-
                    # significant (#344 a S3) — for them the skip row
                    # may keep the "doctor rejects it too" parity claim.
                    case "$_ho_decl" in
                        *"'"* | *'"'* | *'`'* | *'$'* | *';'*) _ho_badform=1 ;;
                    esac
                    # | & < > are the belt-only class (#356 a A8/B3):
                    # doctor's path_error has no arm for them (#736),
                    # so they must not overwrite a doctor-agreeing tag
                    # and their row drops the doctor claim.
                    case "$_ho_decl" in
                        *"|"* | *"&"* | *"<"* | *">"*)
                            [ "$_ho_badform" = 0 ] && _ho_badform=2
                            ;;
                    esac
                    if [ "$_ho_badform" = 1 ]; then
                        ui_detail "declared path '$_ho_decl_show' skipped -- unusable form (doctor rejects it too)"
                        continue
                    fi
                    if [ "$_ho_badform" = 2 ]; then
                        ui_detail "declared path '$_ho_decl_show' skipped -- unusable form (doctor accepts |&<>)"
                        continue
                    fi
                    _ho_tree="$(realpath -m "$_ho_policy_dir/$_ho_decl" 2>/dev/null ||
                        printf '%s' "$_ho_policy_dir/$_ho_decl")"
                    for _ho_a in "$@"; do
                        [ "$_ho_a" = "--dry-run" ] && continue
                        _ho_op="$(realpath -m "$_ho_a" 2>/dev/null || printf '%s' "$_ho_a")"
                        # Display twin (the fold's argv operand on the
                        # warn row, #1076 pr 3 — the class comment at the
                        # _ho_decl twin above; fresh per-iteration value,
                        # the loop-B twin is stale here).
                        _ho_a_show="$(printf '%s' "$_ho_a" | tr -d '\000-\037\177')"
                        case "$_ho_op" in
                            "$_ho_tree" | "$_ho_tree"/*) ;; # operand covers/equals the tree
                            *)
                                case "$_ho_tree" in
                                    "$_ho_op"/*) ;; # operand inside the tree
                                    *) continue ;;
                                esac
                                ;;
                        esac
                        ui_warn "handover me: '$_ho_a_show' takes back the declared container tree '$_ho_decl_show'"
                        ui_detail "you are taking back a declared container tree -- expect a clean rebuild of its outputs"
                        ui_detail "'opk doctor' reports the state after; re-declare nothing, rebuild the outputs"
                        break
                    done
                done
            fi
        fi
    fi
    if [ "$_ho_dry" = 1 ]; then
        for _ho_a in "$@"; do
            [ "$_ho_a" = "--dry-run" ] && continue
            # Render strip (issue #1055): every echo row below prints
            # the display copy — dash echo would re-materialize
            # \n-style sequences from the raw operand into forged
            # preview rows. The raw operand stays the gates' currency.
            _ho_a_show=$(_ho_show "$_ho_a")
            # 0.0.39i F4: the dry run previews the symlink refuse too —
            # what --dry-run announces must match what the real run does
            # (cli.md documents the refusal without a dry-run carve-out).
            # Slash-terminated operands never reach here: validation
            # above refuses them loudly BEFORE the dry-run branch, so
            # --dry-run previews exactly what the real run would hit
            # (0.0.44a V2).
            # The #422 chain walk previews with the leaf refuse (same
            # 0.0.39i F4 class: the real run's component-walk refuse
            # must not surprise a dry run that announced a handover).
            if [ -L "$_ho_a" ]; then
                echo "  would refuse: '$_ho_a_show' is a symlink (recursive chown/chmod follow it)"
            elif ! _ho_chain_sane "$_ho_a"; then
                echo "  would refuse: '$_ho_a_show' crosses a symlinked path component (recursive chown/chmod would follow it)"
            else
                printf '%s\n' "  would hand over: $_ho_a_show -> $_ho_user:$_ho_group_show (recursive, g+w)"
                # Sealed-pointer preview (#759, the 0.0.39i F4 match
                # rule): the real run leaves them untouched — say so.
                _ho_sealed_note "$_ho_a"
            fi
        done
        exit 0
    fi
    if [ "$(id -u)" -ne 0 ]; then
        # Loop guard: sudo must actually elevate (fake/broken sudo
        # would re-enter this branch forever).
        [ "${OPK_HANDOVER_ROOT:-}" = "1" ] && _ho_err "handover: sudo did not elevate — giving up"
        exec sudo env OPK_INSTALL_CONF="$INSTALL_CONF" OPK_HANDOVER_ROOT=1 \
            sh "$LIBDIR/bin/opk" handover "$_ho_target" "$@"
    fi
    _ho_rc=0
    ui_info "handing over to $_ho_user:$_ho_group_show (recursive, g+w) ..."
    for _ho_a in "$@"; do
        [ "$_ho_a" = "--dry-run" ] && continue
        # Render strip (issue #1055): the success rows and the worker
        # recheck rows (the copy travels into both walks) print the
        # display copy; the ui_error refusals below render through
        # printf %s — no re-materialization leg — and print the same
        # display copy since #1076 pr 3 (the operator-argv fold; the
        # "raw operands" carve-out above named this file's rows as the
        # render batch's). The raw operand stays every gate's and
        # executor's currency.
        _ho_a_show=$(_ho_show "$_ho_a")
        # [ -L ] refuse + race-aware executors (review 0.0.39h F10;
        # TOCTOU window closed 0.0.43a F16; slash-form bypass closed
        # 0.0.44a V2, mid-dot 0.0.45c S7, leading-dotdot #926 —
        # validation refuses x/, x//, x/., x/./y, .. and ../x
        # before this loop, so both executors below only ever see
        # form-clean operands). ORDER is DIRECTION-
        # DEPENDENT (0.0.45c S4 dev->agent; 0.0.45d W1 restored the
        # reverse for agent->dev — the S4 reorder had closed the
        # dev->agent window but re-opened scan-then-act for `me`):
        #   handover opencode (dev->agent): the tree is dev-owned and
        #   not agent-writable — the group-write walk (_ho_gwalk,
        #   #759) runs FIRST, the agent cannot swap what it cannot
        #   write; the ownership walk (_ho_owalk, chown -h per entry)
        #   runs LAST, race-free by construction (chown -h never
        #   dereferences — a link planted after the scan is re-owned
        #   as the agent's own link, nothing outside the tree,
        #   0.0.44a V24).
        #   handover me (agent->dev): the reclaimed tree is
        #   agent-owned or mixed — chmod FIRST would run while the
        #   agent can still swap a scanned file for a symlink (root
        #   chmod g+w through the link on out-of-tree targets).
        #   The ownership walk to the dev runs FIRST instead: after
        #   it no entry is agent-owned, and on a tree the agent owned
        #   without group write no agent write path remains — the
        #   group-write walk races no one.
        # Inherent residual in EITHER order: any mode-based write
        # path the agent pre-arranged — g+w granted by an earlier
        # handover, or o+w entries it created while it owned the
        # tree (modes on owned entries are owner-controlled) —
        # survives the re-own and keeps those subtrees
        # agent-writable through the run; pre-existing, accepted,
        # not closed by ordering (wording broadened 0.0.45e W2:
        # it was never only the previous-handover g+w case).
        # Plain chmod WOULD follow an operand link — the validation
        # gates plus the gwalk worker's exec-time [ -L ] recheck are
        # load-bearing for the chmod half's operands (the gwalk find
        # carries no link filter, #994 D7: scanned links and a
        # symlinked scan root reach the worker, which skips the link
        # entries and refuses the root at the batch head); BOTH
        # workers additionally re-test every parent
        # component per entry and the scan root per batch (#761 a
        # C2, the _fsb_pass gates) — a mid-walk swap of a parent
        # skips the operand instead of acting through it; a mid-walk
        # swap of the ROOT surfaces only at the next batch's head
        # recheck, so the running batch's remaining entries resolve
        # through it (accepted scan-then-act residual — the batch
        # window of the microsecond gap named in _ho_gwalk;
        # #980 a A1).
        # The owalk needs no leaf gate: chown -h is an lchown, safe
        # on a link operand by construction (#761 a C1).
        if [ -L "$_ho_a" ]; then
            ui_error "handover: '$_ho_a_show' is a symlink — refusing (recursive chown/chmod follow it)"
            _ho_rc=1
            continue
        fi
        # Exec-time component walk (#422): the leaf gates cannot see
        # a PARENT swapped for a symlink since validation — skip loud
        # like the leaf refuse (a skip counts as a failed path, the
        # run continues with the remaining operands).
        if ! _ho_chain_sane "$_ho_a"; then
            ui_error "handover: '$_ho_a_show' crosses a symlinked path component —""\
 refusing (recursive chown/chmod would follow it)"
            _ho_rc=1
            continue
        fi
        if [ "$_ho_target" = opencode ]; then
            # dev->agent: group write while dev-owned, hand over last
            # (#759: the walks skip sealed pointers and surface the
            # per-entry reason on failure — the old wholesale
            # 2>/dev/null mask over both executors is gone)
            if [ ! -L "$_ho_a" ] && _ho_gwalk "$_ho_a" "$_ho_a_show" &&
                _ho_owalk "$_ho_a" "$_ho_user" "$_ho_group" "$_ho_a_show"; then
                printf '%s\n' "  handover: $_ho_a_show -> $_ho_user:$_ho_group_show"
            else
                ui_error "handover failed: $_ho_a_show"
                _ho_rc=1
            fi
        else
            # agent->dev: re-own FIRST (no agent write path once
            # every entry is dev's), then grant group write
            if [ ! -L "$_ho_a" ] && _ho_owalk "$_ho_a" "$_ho_user" "$_ho_group" "$_ho_a_show" &&
                _ho_gwalk "$_ho_a" "$_ho_a_show"; then
                printf '%s\n' "  handover: $_ho_a_show -> $_ho_user:$_ho_group_show"
            else
                ui_error "handover failed: $_ho_a_show"
                _ho_rc=1
            fi
        fi
    done
    [ "$_ho_rc" = 0 ] && ui_success "handover complete"
    exit "$_ho_rc"
}
