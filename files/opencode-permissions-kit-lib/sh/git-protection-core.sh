# shellcheck shell=sh
# opencode permissions kit -- git-protection-core.sh
#
# The `opk git-protection` subcommand's logic (issue #704, the "O4"
# layout from #702's research; Phase A measured green — the issue's
# harness artifacts): a project's .git DIRECTORY becomes a POINTER
# FILE ("gitdir: <storage>/<name>.git", worktree style) into a
# dev-owned sticky storage OUTSIDE every projects.conf root, and the
# pointer file itself is nailed with chattr +i (ext4/xfs inode flag:
# no rename, no unlink, no replace, no append — for every actor, root
# included until chattr -i). That closes the reopened wholesale arm
# (mv .git, #702's W1/W2) without any top-level sticky bit.
#
# Sourced (never executed) by bin/opk through its SELF-resolved $LIBDIR
# (checkout-first); the pairing guard in the dispatcher refuses a
# version-skewed pairing. update.sh sources it too (the consent phase,
# update_git_protection_consent) with the same lookup order, and
# management/status.sh for the `Git protection` section (#764,
# checkout-first, call-site-guarded). POSIX sh, no top-level side
# effects (definitions and comments only). The functions run in the
# CALLER's shell — every entry sets `set -u`, update.sh adds `-e` —
# and read the globals the dispatcher sets: LIBDIR, INSTALL_CONF and
# the ui_* helpers.
#
# Commands (git_protection_cli parses and validates BEFORE the sudo
# hop — usage errors need no elevation; the re-exec is loop-guarded,
# the #479 a F24 shape):
#   status              per project: classic | nailed | unnailed |
#                       foreign-pointer | worktree-reg |
#                       submodule-reg, plus INFO
#                       rows for unreferenced storage entries (#764
#                       topic 4); rc 1 when any actionable row exists
#                       (the verdict-in-rc rule, conventions.md
#                       "Script output style"), rc 0 when
#                       protected/idle
#   on                  storage init + persist GITDIR_STORAGE, the
#                       #779 reheal sweep over existing storage
#                       entries, then migrate ALL classic projects +
#                       nail (root); an explicit `on` replaces a
#                       GITDIR_STORAGE=none decline marker (#764)
#   adopt <path>        migrate + nail ONE project (root)
#   nail [<path>]       nail pending pointers; with <path> only that
#                       project's pointer (root)
#   revert <path>|--all walk back to the classic layout (root)
#   off                 revert --all + drop GITDIR_STORAGE (root)
#
# Migrations are per-project ATOMIC: verify (pointer content + git
# status) gates every step, rollback (pointer out, gitdir back) on
# failure; existing worktrees follow the moved gitdir through `git
# worktree repair` in the same breath, and submodule gitfiles
# (regular .git FILES targeting the moved .git/modules/) follow it
# through _gp_submodules (#853 — git status dies on a dangling module
# gitfile, which stranded whole projects on the classic layout).
# Storage entries are named
# `<parent>-<basename>.git` for NEW migrations (#764 topic 1, the
# rule and its fallbacks: _gp_entry_name); same-name duplicates take
# -2, -3... suffixes. Entries migrated before #764 keep their
# basename-only names — renaming a nailed pointer is the chattr -i
# dance for no protection gain.
#
# Reporting (one renderer, two surfaces — #764 topics 2-4): every
# actionable row names the command that helps in the CURRENT storage
# state (_gp_rows), and storage children no pointer targets any more
# render as INFO rows (_gp_orphan_rows). `opk git-protection status`
# shows everything; the `opk status` section (sh/status-core.sh,
# status_section_git_protection) shows the state plus the deviations.
#
# Heal contract (Phase A findings, the issue's run log):
#   - The relocated #651 heal pins config/hooks dev (no group write,
#     no ACLs) and the measured operand set (heal-index-head's list)
#     agent — chmod walks run BEFORE the chown walk (L5: the walk
#     order decides who can plant what).
#   - Birth-net walk (#840): the heal ARMS the default-ACL template
#     (setfacl -d -m g:<group>:rwx — the shape the fs-baseline pass
#     materializes, a per-directory umask override) on every dir of
#     the gitdir, BEFORE the config/hooks pins: the pins' setfacl -b
#     strips DEFAULT ACLs too (measured, #836), so arming first keeps
#     hooks/ deliberately un-armed, exactly the "chmod walks BEFORE
#     the pins" order that keeps the pins authoritative (config is a
#     file — -type d never selects it, no defaults possible). The
#     net used to ride the fs-baseline side path (birth inheritance
#     plus the migration mv); the heal carrying it makes every
#     adopted gitdir armed by construction, independent of the source
#     project's baseline state, and every update re-application
#     (#779) re-arms a stripped one.
#   - COMMIT_EDITMSG pins DEV (config class: git only rewrites it
#     in place, and file-owner==dir-owner exempts every opener under
#     fs.protected_regular=2 — an agent-pinned one locks the dev
#     commit out under =2).
#   - FETCH_HEAD stays transient-unpinned: the migration heal DELETES
#     it (a regenerating cache); whichever actor fetches first re-
#     creates it. Under =2 the other actor's first fetch over a
#     foreign-owned FETCH_HEAD is blocked (measured, the issue's d1i
#     cell) — documented residual, same class as the in-tree design.
#   - Re-application (#779): every `on` / update pass re-runs this
#     heal over every existing storage entry (_gp_reheal_storage) —
#     contract-idempotent, so a contract change reaches adopted
#     gitdirs the way the baseline reaches classic ones. The one
#     recurring side effect: FETCH_HEAD (a transient git cache) is
#     re-deleted on every pass — git refetches it.
#
# Test overrides (unit suite only, never set in production — none of
# them survives sudo's env_reset):
#   GP_STORAGE         storage path (default: GITDIR_STORAGE from
#                      install.conf, else the sibling of the first
#                      usable projects.conf root)
#   GP_CONF            projects.conf (default
#                      /etc/opencode-permissions-kit/projects.conf)
#   GP_INSTALL_CONF    install.conf (default $INSTALL_CONF, else
#                      /etc/opencode-permissions-kit/install.conf)
#   GP_LIBDIR          library base (default $LIBDIR, literal
#                      fallback) — the sudo re-exec resolves bin/opk
#   GP_ALLOW_NONROOT   relax the root gate (tests chown to the
#                      running user, a permitted no-op chown)
#   GP_CONF_RELAX      relax the conf-line system-path/agent-home
#                      arms (unit scratch zones live under /tmp)

# _gp_libdir: the library base the sudo re-exec resolves bin/opk
# against (checkout-first by construction — bin/opk resolved it).
_gp_libdir() {
    printf '%s' "${GP_LIBDIR:-${LIBDIR:-/usr/local/lib/opencode-permissions-kit}}"
}

# _gp_var <name>: one KEY=VALUE line from install.conf (doctor-style
# sed read, never a source of a root-owned file). Quote-strip like the
# DOCTOR_USER idiom (#785 b A1): a hand-quoted value would fail every
# dev-owner gate — silent storage-reheal skips, wrong-reason refusals.
_gp_var() {
    _gpv_ic="${GP_INSTALL_CONF:-${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}}"
    sed -n "s/^$1=//p" "$_gpv_ic" 2>/dev/null | tail -n 1 | sed "s/^['\"]//;s/['\"]\$//"
}

# _gp_devuser: the developer username; loud empty on a missing key
# (this is a kit-machine command, install.conf must exist).
_gp_devuser() {
    _gpd_du=$(_gp_var DEFAULT_USER)
    if [ -z "$_gpd_du" ]; then
        ui_error "DEFAULT_USER not found — is the kit installed?"
        exit 1
    fi
    # Shape-gate the conf value (#896 S2 twin, the _ghc_devuser /
    # openchamber #892 sibling contract): a flag-shaped value passes
    # the empty refusal verbatim to the chown/getent/sudo -u operands
    # — the chown arg becomes a dash-leading option-parse error, sudo
    # consumes the token as its -u VALUE ("sudo: unknown user -n").
    # No canonical developer literal — refuse, the sanitized form in
    # the message (pr-00263 a F9 class). The message names the seam the
    # reader resolved (GP_INSTALL_CONF override honored, pr-00900 a X4).
    case "$_gpd_du" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.])
            _gpd_bad="$(printf '%s' "$_gpd_du" | tr -c 'A-Za-z0-9_.-' '?')"
            _gpd_ic="${GP_INSTALL_CONF:-${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}}"
            ui_error "invalid DEFAULT_USER value in $_gpd_ic ('$_gpd_bad')"
            exit 1
            ;;
    esac
    printf '%s' "$_gpd_du"
}

# _gp_agentuser: the agent username (OPENCODE_USER from install.conf,
# canonical fallback on an EMPTY value only — no charset gate here, a
# shape-invalid value is used verbatim; the identity taxonomy lives in
# internal/records/agent-identity-canonical.md).
_gp_agentuser() {
    _gpa_au=$(_gp_var OPENCODE_USER)
    printf '%s' "${_gpa_au:-opencode}"
}

# _gp_group: the sharing group (OPENCODE_GROUP, canonical fallback,
# LIVE primary group of the agent user wins). #932 G3: the conf-only
# resolution re-pinned adopted storage gitdirs to a stale conf group
# the agent is not in — every on/update/reheal pass locked the agent
# out of the storage layout while the operand rows kept saying healed —
# and the two heal shapes armed two different groups' birth-net
# defaults on the same storage gitdir (g:CONF here vs g:LIVE in the
# hook's ref-dir leg, heal-index-head). The live-wins parity with
# heal-index-head's #818 a G1 resolution closes both: the group that
# reaches the chown/setfacl operands is always one the agent actually
# has. Shape gates first (#932 sweep, the heal-index-head charset
# twins): a garbage-shaped conf GROUP or a flag-shaped conf USER would
# steer the probes (the #860 F20 shape — `id -gn -n` answers with the
# CALLER's group) — both bounce to the canonical literal. Quietly, BY
# DESIGN: this helper runs per gitdir and per storage op, a per-call
# WARN would repeat N times per run; the non-canonical conf value is
# surfaced by opk update's pre-flight notice, and a value that survives
# to an operand lands in the existing loud chown refusal arms.
_gp_group() {
    _gpg_gr=$(_gp_var OPENCODE_GROUP)
    case "$_gpg_gr" in
        *[!A-Za-z0-9_.-]* | [.-]* | *[.]) _gpg_gr=opencode ;;
    esac
    _gpg_gr="${_gpg_gr:-opencode}"
    _gpg_au=$(_gp_var OPENCODE_USER)
    case "$_gpg_au" in
        '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.]) _gpg_au=opencode ;;
    esac
    _gpg_live="$(id -gn "$_gpg_au" 2>/dev/null || true)"
    [ -n "$_gpg_live" ] && _gpg_gr="$_gpg_live"
    printf '%s' "$_gpg_gr"
}

# _gp_root_ok <line>: reader-side conf-line gate (the files.md
# contract — every consumer that runs root operations over the roots
# re-validates each line; the uninstall-core reader mirror, #674 a
# A1). rc 0: usable root, trailing "/" and "/." spellings stripped into
# _gp_root_norm. rc 1: refused, form (non-absolute, dot/empty
# segment, whitespace, glob character #665); rc 2: refused, agent
# home; rc 3: refused, system path (incl. the bare "/" that strips
# to empty, #674 b D1); rc 4: refused, developer whole home (#1214,
# the _ghc_root_ok twin's arm); rc 5: refused, the getent health
# gate (#1317 a H2 — its own rc so consumers name the gate instead
# of the form family). The system-path, agent-home and
# whole-home arms sit behind GP_CONF_RELAX (unit scratch zones live
# under /tmp); the form arms never relax.
#
# Strip BEFORE the form gate (#996 G1/G4 — the heal family's one
# shared order: hook fast path, _gh_root_ok, _ghc_root_ok, here): a
# hand-edited "<root>/" or "<root>/." line normalizes to its canonical
# root instead of refusing while the hook strip loop matches it — the
# `x//` asymmetry the round-3 sweep recorded (on succeeded on the
# stripped storage while every spawned heal refused). The gate-class
# strip patterns (`*/`/`*/.`) let "/" and "/." strip to EMPTY for the
# rc-3 arm below; interior empty/dot segments survive and stay refused.
#
# Deliberate divergence from the uninstall-core reader mirror (the
# citation above; #1100 a Q3 acknowledgment): the mirror keeps the
# writer-parity order — form gate FIRST, refusing `x//` and `x/.`
# lines loud — while this gate normalizes them to their canonical
# root. One hand-edited spelling class therefore ACTS under this
# family and SKIPS under uninstall: the safe direction (under-clean,
# loud skip row), and the mirror's own comment names the split.
# _gp_getent_ok: absolute-value health gate over getent (issue #1278,
# the #1205 family posture / #1120 shape): command -v output is
# operator-influenced via PATH — only an ABSOLUTE hit feeds the
# [ -x ] probe. A bare name (a shell function — the unit drives' stub
# spelling) and a relative hit (a cwd-PATH element classifying against
# THIS process's CWD) are both non-verdicts and rc 1. The named-cause
# row renders ONCE PER SHELL (stderr, UI_SILENT-honoring like
# _gp_devgit's rows): the flag dies at every command-substitution
# boundary, so consumers that capture through $() re-render per call —
# the N-render residual is accepted noise. The consumers refuse
# fail-closed with their own verdicts (the rc 5 root refusals, the
# derive's nothing-derivable, the devgit hop-less degrade) and the row
# names the real cause the first time it bites.
_gp_getent_ok() {
    _gpgo_bin="$(command -v getent 2>/dev/null || true)"
    _gpgo_ok=0
    case "$_gpgo_bin" in
        /*) [ -x "$_gpgo_bin" ] && _gpgo_ok=1 ;;
    esac
    if [ "$_gpgo_ok" -eq 1 ]; then
        return 0
    fi
    if [ -z "${_gp_getent_warned:-}" ] && [ "${UI_SILENT:-0}" != 1 ]; then
        printf '%s\n' "git-protection: getent is required but not installed or not executable""\
 — home exclusions cannot be verified; affected operations refuse" >&2
        _gp_getent_warned=1
    fi
    return 1
}

_gp_root_ok() {
    _gpr_ro="$1"
    case "$_gpr_ro" in
        /*) ;;
        *) return 1 ;;
    esac
    while :; do
        case "$_gpr_ro" in
            */) _gpr_ro="${_gpr_ro%/}" ;;
            */.) _gpr_ro="${_gpr_ro%/.}" ;;
            *) break ;;
        esac
    done
    case "$_gpr_ro" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*) return 1 ;;
    esac
    # "/" strips to empty: rc 3 (system path), never the generic
    # rc 1 form message — "/" is absolute and not malformed.
    [ -n "$_gpr_ro" ] || return 3
    if [ "${GP_CONF_RELAX:-}" != "1" ]; then
        # Issue #1278: the home-exclusion legs below resolve through
        # getent; the health gate refuses the line with its OWN rc 5
        # (rc 1 is the form refusal — overloading it made the
        # consumers' `*` arms render "malformed" for valid lines on a
        # broken-getent host, #1317 a H2). The literal /home/<agent>
        # spelling alone cannot prove a relocated home, so nothing
        # about the line is provable and it is not adopted. The
        # gate's once-row names the real cause.
        if ! _gp_getent_ok; then
            return 5
        fi
        _gpr_ah=$(getent passwd "$(_gp_agentuser)" 2>/dev/null | cut -d: -f6) ||
            true
        if [ "$_gpr_ro" = "/home/$(_gp_agentuser)" ] ||
            { [ -n "$_gpr_ah" ] && [ "$_gpr_ro" = "$_gpr_ah" ]; }; then
            return 2
        fi
        # Developer whole-home refusal (rc 4, issue #1214 — the
        # _ghc_root_ok twin's arm, the #1213 mirror shape): a legacy or
        # hand-edited conf row on the DEVELOPER's whole home would feed
        # the protection sweeps' .git enumeration and migrations.
        # BEFORE the blocklist below: a dev home spelled under an FHS
        # prefix (/root, a scratch home under /tmp in the unit suites)
        # is a whole home first. Identity-independent getent spelling
        # (DEFAULT_USER via _gp_var, shape-gated to empty — the arm
        # stays inert on a damaged conf, never a per-line exit) + its
        # resolved twin (realpath both sides; missing-parent rows
        # resolve inert-by-non-match, a realpath failure empties the
        # leg via the || true degrade). No $HOME fallback (the reader
        # twins' round-a A3 direction). Bind-mount aliases of the home
        # stay invisible to realpath — the family's recorded residual
        # (path-sane.sh, round b B14), carried here by name (#1290 a I2).
        _gpr_wh_du=$(_gp_var DEFAULT_USER)
        case "$_gpr_wh_du" in
            *[!A-Za-z0-9_.-]* | [.-]* | *[.]) _gpr_wh_du="" ;;
        esac
        _gpr_wh_dh=""
        [ -n "$_gpr_wh_du" ] &&
            _gpr_wh_dh="$(getent passwd "$_gpr_wh_du" 2>/dev/null | cut -d: -f6 || true)"
        if [ -n "$_gpr_wh_dh" ]; then
            _gpr_wh_res="$(realpath "$_gpr_ro" 2>/dev/null || true)"
            _gpr_wh_dh_res=""
            [ -n "$_gpr_wh_res" ] &&
                _gpr_wh_dh_res="$(realpath "$_gpr_wh_dh" 2>/dev/null || true)"
            if { [ -n "$_gpr_wh_res" ] && [ "$_gpr_ro" = "$_gpr_wh_dh" ]; } ||
                { [ -n "$_gpr_wh_res" ] && [ -n "$_gpr_wh_dh_res" ] &&
                    [ "$_gpr_wh_res" = "$_gpr_wh_dh_res" ]; }; then
                return 4
            fi
        fi
        case "$_gpr_ro" in
            # The writer's FHS-complete blocklist (sh/path-sane.sh
            # project_path_sane — same arms as every reader mirror).
            / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
                /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
                /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /tmp | /tmp/* | /var/tmp/* | \
                /usr | /usr/* | /var | /var/tmp | /var/account | /var/account/* | /var/backups | \
                /var/backups/* | /var/cache | /var/cache/* | /var/crash | /var/crash/* | /var/games | \
                /var/games/* | /var/lib | /var/lib/* | /var/local | /var/local/* | /var/lock | \
                /var/lock/* | /var/log | /var/log/* | /var/mail | /var/mail/* | /var/opt | \
                /var/opt/* | /var/run | /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
                return 3
                ;;
        esac
    fi
    _gp_root_norm="$_gpr_ro"
    return 0
}

# _gp_conf_path: the projects.conf the sweeps read.
_gp_conf_path() {
    printf '%s' "${GP_CONF:-/etc/opencode-permissions-kit/projects.conf}"
}

# _gp_storage: resolve the storage path (the Phase B design, issue
# #704's design comment): explicit conf wins (GP_STORAGE test seam,
# then GITDIR_STORAGE from install.conf — the marker "none" means
# DECLINED, rc 2), else the derived default (_gp_storage_derive).
# Echoes the path on rc 0, TRAILING "/" AND "/." SPELLINGS STRIPPED
# (#765 a M2; dot forms #996 G4 — the same shape the hook strip loops
# carry, so a hand-edited spelling cannot split the fast path from the
# protection CLI): every consumer recognizes the storage by a prefix
# match (`"$stor"/*` -- classification, the reference list, the nail
# and revert gates), and a value spelled `/var/www/gitdirs/` made
# every kit-written pointer look foreign while the orphan pass
# reported the live entries. The slash is spelling, not location; `/`
# itself stays as written (the pattern below needs a character in
# front of the slash). The dot form extends the documented
# spelling-creation class to `none/.` (#1100 a X2, the `none/`
# sibling from #971 a A2): the declined-marker check above runs on
# the RAW value, so `none/.` passes as a path, strips to `none` here,
# and consumers treat it exactly like the documented `none/` shape —
# the CLI labels it "storage missing" rather than declined, by the
# same pre-strip design. rc 1 when nothing is derivable; rc 2 when
# explicitly declined. The caller re-validates any derived path
# through _gp_root_ok before creating anything.
_gp_storage() {
    if [ -n "${GP_STORAGE:-}" ]; then
        _gps_out=$GP_STORAGE
    else
        _gps_s=$(_gp_var GITDIR_STORAGE)
        if [ "$_gps_s" = "none" ]; then
            return 2
        fi
        if [ -n "$_gps_s" ]; then
            _gps_out=$_gps_s
        else
            _gps_out=$(_gp_storage_derive) || return 1
        fi
    fi
    while :; do
        case "$_gps_out" in
            ?*/) _gps_out="${_gps_out%/}" ;;
            ?*/.) _gps_out="${_gps_out%/.}" ;;
            *) break ;;
        esac
    done
    printf '%s\n' "$_gps_out"
}

# _gp_storage_derive: the default storage — the sibling of the first
# usable conf root (/var/www/vhosts -> /var/www/gitdirs; agent-home
# and refused lines are skipped), ignoring anything configured or
# declined in install.conf. Split out of _gp_storage for the one
# caller that must derive PAST a decline marker: `on` (#764, the
# maintainer decision that an explicit `on` outranks a recorded
# decline). Echoes the path on rc 0, rc 1 when nothing is derivable.
_gp_storage_derive() {
    _gps_conf=$(_gp_conf_path)
    [ -f "$_gps_conf" ] || return 1
    _gps_agent=$(_gp_agentuser)
    # Issue #1278: the agent-home exclusion below is getent-resolved;
    # an unusable or plantable binary refuses the derive (rc 1, the
    # nothing-derivable contract) — a planted answer could otherwise
    # steer the exclusion and promote the agent home as the storage
    # sibling. The named-cause row comes from the gate; the second
    # row names the derive consequence (the caller's remediation row
    # would otherwise point at GITDIR_STORAGE while the real fix is
    # the getent provider, #1317 a H2/U2).
    if ! _gp_getent_ok; then
        printf '%s\n' "git-protection: storage not derivable — getent unusable,""\
 the agent-home exclusion cannot be verified" >&2
        return 1
    fi
    _gps_ah=$(getent passwd "$_gps_agent" 2>/dev/null | cut -d: -f6) || true
    while IFS= read -r _gps_root; do
        case "$_gps_root" in '' | '#'*) continue ;; esac
        _gps_rk_rc=0
        _gp_root_ok "$_gps_root" || _gps_rk_rc=$?
        [ "$_gps_rk_rc" -eq 0 ] || continue
        [ -d "$_gp_root_norm" ] || continue
        # Emptiness gate BEFORE the prefix compare (issue #1047 = M2, the
        # conventions' empty-prefix class): an empty capture degenerates
        # "$_gps_ah"/* into /* and skips EVERY candidate — the derive
        # returns 1 and the caller's remediation row misdirects the
        # operator to GITDIR_STORAGE while the conf is fine. The literal
        # agent-home exclusion lives in _gp_root_ok (gated the same way,
        # the :251 twin); with no resolution only that literal applies.
        if [ -n "$_gps_ah" ]; then
            case "$_gp_root_norm" in
                "$_gps_ah" | "$_gps_ah"/*) continue ;;
            esac
        fi
        printf '%s\n' "${_gp_root_norm%/*}/gitdirs"
        return 0
    done <"$_gps_conf"
    return 1
}

# _gp_enabled: rc 0 when git-protection is ENABLED on this host — the
# storage is an explicit configuration (the GP_STORAGE test seam, or a
# GITDIR_STORAGE=<path> that `on` / the update consent persisted into
# install.conf), never the sibling default that _gp_storage merely
# DERIVES from projects.conf. The discriminator the report surfaces
# need (#764 topics 2 and 3): a derived default with classic projects
# is "not configured" — `adopt` refuses without an initialized
# storage — and `off` drops the key while the storage dir stays
# behind, so directory existence is no enable signal.
_gp_enabled() {
    [ -n "${GP_STORAGE:-}" ] && return 0
    _gpenv_v=$(_gp_var GITDIR_STORAGE)
    [ -n "$_gpenv_v" ] && [ "$_gpenv_v" != none ]
}

# _gp_nosym <path>: rc 0 when no path COMPONENT is a symlink (L5:
# gates that check only the final component are bypassed via
# parents). A missing tail component is fine (the storage is about
# to be created); a symlinked EXISTING component is refused.
_gp_nosym() {
    _gpns_p="$1"
    _gpns_acc=""
    _gpns_rest="${_gpns_p#/}"
    while [ -n "$_gpns_rest" ]; do
        _gpns_c=${_gpns_rest%%/*}
        if [ "$_gpns_c" = "$_gpns_rest" ]; then
            _gpns_rest=""
        else
            _gpns_rest=${_gpns_rest#*/}
        fi
        [ -n "$_gpns_c" ] || continue
        _gpns_acc="$_gpns_acc/$_gpns_c"
        [ -L "$_gpns_acc" ] && return 1
    done
    return 0
}

# _gp_storage_init <path>: create + normalize the storage shape
# (Phase A fixture semantics: dev:group, 3770 — sticky+setgid; the
# sticky bit costs nothing there and closes the agent's rename arm
# inside the storage). The path is form-gated and walked for
# symlinked components first (L5); the PARENT must not be
# group-writable for the kit group — else the agent can move the
# whole storage aside (Phase A w11) — warned loud when it is.
_gp_storage_init() {
    _gpsi_stor=$1
    # Display twin (issue #1012 g AG2, the #846 idiom): the refusal/warn
    # rows render the conf-derived storage path STRIPPED; the raw value
    # stays every case/[ -d ]/mkdir operand below.
    _gpsi_stor_show="$(printf '%s' "$_gpsi_stor" | tr -d '\000-\037\177')"
    case "$_gpsi_stor" in
        /*) ;;
        *)
            ui_error "storage path is not absolute: $_gpsi_stor_show"
            return 1
            ;;
    esac
    _gpsi_rk_rc=0
    _gp_root_ok "$_gpsi_stor" || _gpsi_rk_rc=$?
    if [ "$_gpsi_rk_rc" -eq 5 ]; then
        # #1317 a H2: the gate's own rc gets its own row (the generic
        # combined row below would misname the cause).
        ui_error "storage path refused — getent unusable, home exclusions unprovable: $_gpsi_stor_show"
        return 1
    fi
    if [ "$_gpsi_rk_rc" -ne 0 ]; then
        ui_error "storage path refused (system path, agent home, developer whole home, or malformed): $_gpsi_stor_show"
        return 1
    fi
    if ! _gp_nosym "$_gpsi_stor"; then
        ui_error "storage path has a symlinked component: $_gpsi_stor_show"
        return 1
    fi
    [ -L "$_gpsi_stor" ] && {
        ui_error "storage path is a symlink: $_gpsi_stor_show"
        return 1
    }
    mkdir -p "$_gpsi_stor" || {
        ui_error "cannot create $_gpsi_stor_show"
        return 1
    }
    chown "$(_gp_devuser):$(_gp_group)" "$_gpsi_stor" || {
        ui_error "cannot chown $_gpsi_stor_show"
        return 1
    }
    chmod 3770 "$_gpsi_stor" || {
        ui_error "cannot set mode 3770 on $_gpsi_stor_show — the storage shape is load-bearing (sticky+setgid+group-write)"
        return 1
    }
    _gpsi_parent=$(dirname "$_gpsi_stor")
    # The parent check runs BOTH legs with a side file + rc instead of
    # the raw swallowed verdict probes: the stat group read and the find
    # -maxdepth 0 probe each used to die silently (a vanished parent —
    # the stat→find race window —, a non-searchable ancestor,
    # root-squash) and read as "not group-writable" — the false-clean
    # direction on a security-visibility row (the agent could move the
    # whole storage aside). A leg that could not run renders its own
    # skip row: an unreadable parent must not read as tight, on either
    # leg. The side file is created before the group gate because both
    # legs need it: a foreign-group parent now costs one mktemp+rm per
    # check, and a mktemp-broken host renders the skip row where the
    # old shape read silent — the honest direction.
    _gpsi_parent_show="$(printf '%s' "$_gpsi_parent" | tr -d '\000-\037\177')"
    _gpsi_err=$(mktemp) || _gpsi_err=""
    if [ -z "$_gpsi_err" ]; then
        ui_warn "storage parent $_gpsi_parent_show: group-write check skipped""\
 (mktemp failed — is \$TMPDIR writable?)"
        ui_detail "an unreadable parent must not read as tight — verify the parent mode by hand"
        return 0
    fi
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_gpsi_err"
    fi
    # The stat leg stays the gate, and its own death renders: the group
    # read runs with the side file + its rc. rc 0 with a foreign group
    # is the documented clean — the row guards kit-group writability
    # only (the w11 threat is the agent's own group's write path); rc
    # nonzero — the parent vanished between dirname and the call, an
    # ancestor lost search permission, root-squash — read the group as
    # EMPTY and used to skip the whole check silently: the same
    # false-clean direction the find probe guards against, on the leg
    # the issue's own race window names first. stat(2) needs search on
    # the ancestors only, and the find probe below likewise needs no
    # read on the target: a mode 000 PARENT passes BOTH legs and reads
    # legitimately tight with no row — the verdict is computed, not
    # missed. The skip rows are for legs that could not run: an
    # unrunnable leg must never read as tight.
    _gpsi_grp_rc=0
    _gpsi_grp="$(stat -c '%G' "$_gpsi_parent" 2>"$_gpsi_err")" || _gpsi_grp_rc=$?
    if [ "$_gpsi_grp_rc" -ne 0 ]; then
        _gpsi_cause="$(head -1 "$_gpsi_err" | tr -d '\000-\037\177')"
        ui_warn "storage parent $_gpsi_parent_show: group-write check skipped""\
 (stat failed: $_gpsi_cause)"
        ui_detail "an unreadable parent must not read as tight — verify the parent mode by hand"
        rm -f "$_gpsi_err" || true
        return 0
    fi
    if [ "$_gpsi_grp" = "$(_gp_group)" ]; then
        _gpsi_rc=0
        _gpsi_hit=$(find "$_gpsi_parent" -maxdepth 0 -perm -g+w 2>"$_gpsi_err") || _gpsi_rc=$?
        if [ -n "$_gpsi_hit" ]; then
            ui_warn "storage parent $_gpsi_parent_show is group-writable for $(_gp_group)"
            ui_detail "the agent could move the whole storage aside (Phase A w11) — tighten the parent"
        elif [ -s "$_gpsi_err" ] || [ "$_gpsi_rc" -ne 0 ]; then
            _gpsi_cause="$(head -1 "$_gpsi_err" | tr -d '\000-\037\177')"
            ui_warn "storage parent $_gpsi_parent_show: group-write check skipped""\
 (probe failed: $_gpsi_cause)"
            ui_detail "an unreadable parent must not read as tight — verify the parent mode by hand"
        fi
    fi
    rm -f "$_gpsi_err" || true
    return 0
}

# _gp_persist_storage <value>: write GITDIR_STORAGE=<value> into
# install.conf. Staged-then-renamed like the conf-write siblings
# (config.sh's backend writer, update-core's stamp writer): the awk
# render lands in a mktemp sibling of the conf, adopts the original's
# mode/ownership, then one mv flips it in — a kill or write failure
# between staging and the flip leaves the root-owned conf intact.
# The earlier cat-over shape opened the LIVE file O_TRUNC before
# writing, and its failure arm removed the only intact copy (the
# tmp), so a mid-write interrupt destroyed the conf unrecoverably
# (#985). Staging happens IN the conf dir: mktemp in $TMPDIR could
# sit on another filesystem, where mv falls back to copy-over and
# reopens the truncation window — the functions run elevated (the
# consented sudo opk git-protection on/off run), so the root-only
# conf dir accepts the mktemp. mv -f replaces a symlinked conf
# rather than writing through it — the sibling writers' announced
# semantics (#211 b W19). Named-cause mktemp guard (#364 class); every
# failure arm between the entry checks and the flip carries its named
# row too (#1041) — the awk/chown/chmod/flip arms refused bare before
# (rc 1, nothing written, no cause: the audit-trail gap; the mktemp
# guard and the planted-directory gate already carried their rows).
_gp_persist_storage() {
    _gpps_val=$1
    _gpps_ic="${GP_INSTALL_CONF:-${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}}"
    [ -f "$_gpps_ic" ] || {
        ui_error "install.conf not found at $_gpps_ic — cannot persist the storage path"
        return 1
    }
    _gpps_tmp=$(mktemp "$_gpps_ic.opk-new.XXXXXX") || {
        ui_error "mktemp failed (conf dir unwritable?) — cannot persist the storage path"
        return 1
    }
    # A stranded staging file in the root-only conf dir is never
    # cleaned by a later run (the openchamber-core consequence) —
    # register with the sourcing context's temp registry when one
    # exists (update.sh's EXIT/INT/TERM trap cleans the decline-
    # marker path); the guard keeps a trap-less sourcing context
    # (the git-protection CLI run) a no-op (#1013 a A1).
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_gpps_tmp"
    fi
    # The value rides the ENVIRONMENT, never `awk -v`: a -v assignment
    # processes backslash escapes, so a storage path holding `\n`
    # would land as two lines in the root-owned install.conf while
    # mkdir had just created the literal directory (#765 a S2).
    GPPS_VAL="$_gpps_val" awk '
        /^GITDIR_STORAGE=/ { print "GITDIR_STORAGE=" ENVIRON["GPPS_VAL"]; seen = 1; next }
        { print }
        END { if (!seen) print "GITDIR_STORAGE=" ENVIRON["GPPS_VAL"] }
    ' "$_gpps_ic" >"$_gpps_tmp" || {
        ui_error "awk staging failed (conf unreadable? planted dir? disk full?) — cannot persist the storage path"
        rm -f "$_gpps_tmp" || true
        return 1
    }
    # Adopt the original's mode/ownership onto the staged file BEFORE
    # the flip (the old cat-over rationale — the root-owned conf keeps
    # its mode/ownership — now carried by the staged twin; --reference
    # copies uid/gid numerically, no name resolution). chown first:
    # a chown can clear setgid/setuid, so the chmod re-applies the
    # exact mode last. Every failure up to here leaves the original
    # untouched; the flip is a single rename, the one atomic step.
    chown --reference="$_gpps_ic" "$_gpps_tmp" || {
        ui_error "ownership adopt failed (chown) — cannot persist the storage path"
        rm -f "$_gpps_tmp" || true
        return 1
    }
    chmod --reference="$_gpps_ic" "$_gpps_tmp" || {
        ui_error "mode adopt failed (chmod) — cannot persist the storage path"
        rm -f "$_gpps_tmp" || true
        return 1
    }
    # Planted-directory gate (#1037, the #1035 W2 class, staged_write's
    # [ -d ] shape): the [ -f ] entry check refuses a PRE-planted dir
    # ("install.conf not found"), but one planted in the staging WINDOW
    # is absorbed by the flip — mv with a DIRECTORY at the destination
    # relocates the twin INSIDE it, rc 0, success claimed with no conf
    # at the name. The gate sits immediately before the mv (the
    # staged_write placement) so the surviving window is the
    # recheck->mv gap, the accepted house shape; the probe rides the
    # flip's authority (the function runs elevated — the consented
    # `sudo opk git-protection` run — so no sudo prefix). [ -d ] follows
    # a link-to-directory (that variant refuses too); a link to a FILE
    # is replaced by the flip's mv -f (the staged_write S1 contract) —
    # a pre-planted link-to-dir never reaches here (the [ -f ] entry
    # check above refuses it).
    if [ -d "$_gpps_ic" ]; then
        ui_error "$_gpps_ic is a directory — cannot persist the storage path"
        rm -f "$_gpps_tmp" || true
        return 1
    fi
    mv -f "$_gpps_tmp" "$_gpps_ic" || {
        ui_error "install.conf flip failed — cannot persist the storage path"
        rm -f "$_gpps_tmp" || true
        return 1
    }
    return 0
}

# _gp_drop_storage: remove the GITDIR_STORAGE line from install.conf
# (same staged-then-renamed discipline as _gp_persist_storage — a
# mid-write failure never truncates the live conf, #985; kit-owned
# bytes only).
_gp_drop_storage() {
    _gpds_ic="${GP_INSTALL_CONF:-${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}}"
    [ -f "$_gpds_ic" ] || {
        ui_error "install.conf not found at $_gpds_ic — cannot drop the storage key"
        return 1
    }
    _gpds_tmp=$(mktemp "$_gpds_ic.opk-new.XXXXXX") || {
        ui_error "mktemp failed (conf dir unwritable?) — cannot drop the storage key"
        return 1
    }
    # Same registry registration as _gp_persist_storage above (#1013 a A1).
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_gpds_tmp"
    fi
    awk '!/^GITDIR_STORAGE=/' "$_gpds_ic" >"$_gpds_tmp" || {
        ui_error "awk staging failed (conf unreadable? planted dir? disk full?) — cannot drop the storage key"
        rm -f "$_gpds_tmp" || true
        return 1
    }
    chown --reference="$_gpds_ic" "$_gpds_tmp" || {
        ui_error "ownership adopt failed (chown) — cannot drop the storage key"
        rm -f "$_gpds_tmp" || true
        return 1
    }
    chmod --reference="$_gpds_ic" "$_gpds_tmp" || {
        ui_error "mode adopt failed (chmod) — cannot drop the storage key"
        rm -f "$_gpds_tmp" || true
        return 1
    }
    # Planted-directory gate (#1037, the _gp_persist_storage twin's
    # comment above): the [ -f ] entry check refuses a PRE-planted dir,
    # an IN-WINDOW plant is absorbed by the flip (mv relocates the twin
    # INSIDE a directory at the destination, rc 0). Gate immediately
    # before the mv, the probe rides the flip's authority (the elevated
    # consented run — no sudo prefix). [ -d ] follows a link-to-directory
    # (that variant refuses too); a link to a FILE is replaced by the
    # flip's mv -f (the staged_write S1 contract).
    if [ -d "$_gpds_ic" ]; then
        ui_error "$_gpds_ic is a directory — cannot drop the storage key"
        rm -f "$_gpds_tmp" || true
        return 1
    fi
    mv -f "$_gpds_tmp" "$_gpds_ic" || {
        ui_error "install.conf flip failed — cannot drop the storage key"
        rm -f "$_gpds_tmp" || true
        return 1
    }
    return 0
}

# _gp_has_i <file>: rc 0 when lsattr shows the immutable flag
# (unprivileged-readable — the check behind the status rows).
_gp_has_i() {
    lsattr "$1" 2>/dev/null | awk '{print $1}' | grep -q i
}

# _gp_worktrees <gitdir>: echo registered worktree paths (minus the
# main one, which is the project itself). A failed enumeration is a
# LOUD warn (#754 a C4), never a silent empty list — registered
# worktrees would keep dangling pointers with no row at all.
_gp_worktrees() {
    _gpw_out=$(_gp_devgit -c safe.directory='*' -c core.fsmonitor=false \
        -c core.hooksPath=/dev/null --git-dir="$1" worktree list --porcelain 2>/dev/null) ||
        ui_warn "worktree enumeration failed on $(printf '%s' "$1" | tr -d '\000-\037\177') — repair may be skipped"
    printf '%s' "$_gpw_out" | sed -n 's/^worktree //p' | tail -n +2
}

# _gp_submodules <proj> <src> <dst>: the .git/modules pointer arm
# (issue #853). A project with SUBMODULES carries regular-file .git
# entries in its tree — the worktree side of each module: a gitfile
# whose `gitdir:` target is RELATIVE by git's own spelling
# (gitdir: ../../.git/modules/<name>), plus a `core.worktree` anchor
# INSIDE the module gitdir, also relative and anchored at the gitdir.
# The mv arm relocates the whole gitdir — .git/modules included —
# while `git worktree repair` follows worktrees/ only; a module
# gitfile left on the old spelling dangles, git status dies
# mid-verify ("fatal: gitfile does not point to a valid repository"),
# the migration rolls back and the parent stays classic while repos
# nested inside it already migrated — the #853 mixed state. A plain
# nested checkout is NOT affected (its .git directory moves as
# project data, nothing dangles).
#
# The arm rewrites every gitfile whose target resolves INTO
# <src>/modules to the equivalent path under <dst>/modules (the
# absolute kit-pointer spelling), then absolutizes the module's
# RELATIVE core.worktree (the gitdir anchor moved; the WORKTREE —
# the gitfile's own directory — did not). The config legs run
# dev-dropped (A2); the gitfile re-land is the staged-rename
# discipline (mktemp in the gitfile's directory, chown dev, mv -f:
# rename replaces whatever sits at the name, it never writes through
# a link) with the D8 regular-file check after the rename. The walk
# is NUL-delivered with the _gp_projects reader contract (a
# newline-bearing path is refused loud, never split into a line); a
# gitdir without modules/ skips the walk entirely; the walk root
# follows the OPERATOR's spelling (-H: a hand-spelled `adopt` through
# a symlink alias descends the aliased tree — inner components never
# follow links), and the match canonicalizes BOTH sides (realpath -m
# resolves EXISTING symlink components and only tolerates missing
# tails lexically — #854 a Q4: a one-sided canonicalization let
# alias-spelled targets escape the spelled prefix). Only files whose
# canonical target starts with <src>/modules/ and name a module that
# is a non-link DIRECTORY under <dst> act — every other
# gitfile is left exactly as is (not our mess: the caller's failure
# path decides, and the three differ — migrate fails and rolls back
# on an arm failure directly, with verify as its backstop for
# everything the walk never saw or deliberately skipped; revert
# fails loud WITHOUT a rollback behind it, the gitdir is already
# back; rollback warns best-effort, nothing verifies it). rc 0 = no
# rewrite pending or every rewrite landed; rc 1 = one failed (named
# above).
_gp_submodules() {
    _gpsu_p=$1 _gpsu_src=$2 _gpsu_dst=$3
    # Display twins (#931): the scrubbed forms for every error row
    # below; the raw values stay every gate's and op's operand. The
    # module gitfile NAMES come out of the find walk over the
    # agent-writable project tree (only newline-bearing paths are
    # refused there); the gitdir TARGETS come from the gitfile
    # CONTENT (`sed -n '1s/^gitdir: //p'`), which no enumeration gate
    # filters at all — an agent-writable pointer file's control bytes
    # flow through realpath -m into the module path rows. Both render
    # scrubbed (the _gp_pform_ok whitespace/glob gates do not match
    # control bytes either).
    _gpsu_p_show="$(printf '%s' "$_gpsu_p" | tr -d '\000-\037\177')"
    [ -d "$_gpsu_dst/modules" ] || return 0
    # both sides canonical for the prefix match (Q4): realpath -m
    # resolves existing symlink components; a spelled src and a
    # canonicalized target must agree after the same resolution.
    _gpsu_srcm=$(realpath -m -- "$_gpsu_src" 2>/dev/null) ||
        _gpsu_srcm=$_gpsu_src
    if ! command -v python3 >/dev/null 2>&1; then
        ui_error "python3 unavailable — cannot check $_gpsu_p_show for module pointers"
        return 1
    fi
    _gpsu_nul=$(mktemp) || {
        ui_error "mktemp failed — cannot check $_gpsu_p_show for module pointers"
        return 1
    }
    _gpsu_txt=$(mktemp) || {
        ui_error "mktemp failed — cannot check $_gpsu_p_show for module pointers"
        rm -f "${_gpsu_nul:?}" || true
        return 1
    }
    # prune classic .git dirs (nested repos are not ours to follow);
    # the project's own pointer file is skipped in the loop. -H: the
    # walk ROOT follows the operator's spelling (an `adopt` argv
    # naming a symlink alias) — components found INSIDE the tree
    # never follow links (L5).
    if ! find -H "$_gpsu_p" \( -type d -name .git -prune \) \
        -o \( -type f -name .git -print0 \) >"$_gpsu_nul" 2>/dev/null; then
        ui_error "find failed under $_gpsu_p_show — module pointers cannot be checked"
        rm -f "${_gpsu_nul:?}" "${_gpsu_txt:?}" || true
        return 1
    fi
    if ! python3 -I -c '
import sys
with open(sys.argv[1], "rb") as f:
    data = f.read()
paths = data.split(b"\0")
# find -print0 NUL-terminates EVERY entry: a tail without its NUL is a
# truncated write — drop it (#775 a S2, the _gp_projects twin).
if data and not data.endswith(b"\0"):
    paths = paths[:-1]
for path in paths:
    if not path:
        continue
    if b"\n" in path:
        esc = "".join("\\x%02x" % b for b in path)
        sys.stderr.write(
            "git-protection: refusing a .git under a newline-bearing path"
            " (skipped — rename the folder): " + esc + "\n")
        continue
    sys.stdout.buffer.write(path + b"\n")
' "$_gpsu_nul" >"$_gpsu_txt"; then
        ui_error "the NUL reader failed — module pointers cannot be checked"
        rm -f "${_gpsu_nul:?}" "${_gpsu_txt:?}" || true
        return 1
    fi
    rm -f "${_gpsu_nul:?}" || true
    _gpsu_failed=0
    while IFS= read -r _gpsu_g; do
        [ -n "$_gpsu_g" ] || continue
        [ "$_gpsu_g" = "$_gpsu_p/.git" ] && continue
        # S3 (L5 re-check): the walk's -type f is stale at open time —
        # a swapped FIFO would hang the wave's blocking open; a
        # regular-file re-check defeats the swap shape (the residue
        # race is the class's named residual, same as every gate).
        [ -f "$_gpsu_g" ] || continue
        _gpsu_g_show="$(printf '%s' "$_gpsu_g" | tr -d '\000-\037\177')"
        _gpsu_arg=$(sed -n '1s/^gitdir: //p' "$_gpsu_g" 2>/dev/null) ||
            _gpsu_arg=""
        [ -n "$_gpsu_arg" ] || continue
        case "$_gpsu_arg" in
            /*) _gpsu_t=$_gpsu_arg ;;
            *) _gpsu_t="$(dirname "$_gpsu_g")/$_gpsu_arg" ;;
        esac
        _gpsu_t=$(realpath -m -- "$_gpsu_t" 2>/dev/null) || continue
        # Q4: match the CANONICAL src (both sides resolved the same
        # way — a spelled src through a symlink alias agrees with the
        # canonicalized target).
        case "$_gpsu_t" in
            "$_gpsu_srcm/modules/"*) ;;
            *) continue ;;
        esac
        _gpsu_rest=${_gpsu_t#"$_gpsu_srcm/modules/"}
        # the module chain under <dst> must be link-free at EVERY
        # component (round-b S1: a planted INTERMEDIATE link under
        # modules/ routes the dev-run config legs through it — the
        # final-component [ -L ] pair caught only the leaf). The
        # module path is built on the CANONICAL dst (an operator's
        # alias spelling must not refuse its own repair); the chain
        # must resolve to exactly its own spelling — realpath -m
        # resolves every EXISTING component, so a chain that differs
        # from its resolution carries a (non-cyclic) link below
        # <dst>: skip. A CYCLIC component resolves to its own text
        # and passes the compare — the [ -d ] below is what refuses
        # it (ELOOP): the PAIR together is the detector, never drop
        # either half (round-c S1). (not our mess; the caller's
        # failure path decides)
        _gpsu_mod="$(realpath -m -- "$_gpsu_dst" 2>/dev/null)/modules/$_gpsu_rest"
        [ "$(realpath -m -- "$_gpsu_mod" 2>/dev/null)" = "$_gpsu_mod" ] || continue
        [ -d "$_gpsu_mod" ] || continue
        _gpsu_d=$(dirname "$_gpsu_g")
        _gpsu_d_show="$(printf '%s' "$_gpsu_d" | tr -d '\000-\037\177')"
        _gpsu_tmp=$(mktemp "$_gpsu_d/.git.opkXXXXXX") || {
            ui_error "cannot stage the module pointer rewrite in $_gpsu_d_show"
            _gpsu_failed=1
            continue
        }
        # A stranded staging file in the dev's project dir is never
        # cleaned by a later run — register with the sourcing context's
        # temp registry when one exists (install.sh/update.sh's
        # EXIT/INT/TERM traps clean it); the guard keeps a trap-less
        # sourcing context a no-op (#1013 a A1 shape, issue #1174).
        if command -v _tmp_track >/dev/null 2>&1; then
            _tmp_track "$_gpsu_tmp"
        fi
        # #1023 round a S1: EVERY dereferencing act of the staging span
        # pairs with its immediately-preceding identity recheck — a
        # swap landing anywhere in the span (rename needs only
        # directory write on the group-writable checkout dir) would
        # redirect the act onto the link target: the redirect truncates
        # and rewrites the victim, root's chown/chmod/setfacl relabel
        # it (the doctor-core #356 shape, per act). rm removes the LINK
        # only, never the swap's target. Each check's own check->act
        # window stays the house residual.
        if [ -L "$_gpsu_tmp" ]; then
            ui_error "the staged module pointer temp turned into a symlink mid-stage -- not renaming: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        fi
        printf 'gitdir: %s\n' "$_gpsu_mod" >"$_gpsu_tmp" || {
            ui_error "module pointer write failed: $(printf '%s' "$_gpsu_tmp" | tr -d '\000-\037\177')"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        }
        if [ -L "$_gpsu_tmp" ]; then
            ui_error "the staged module pointer temp turned into a symlink mid-stage -- not renaming: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        fi
        chown "$(_gp_devuser):$(_gp_group)" "$_gpsu_tmp" || {
            ui_error "cannot chown the staged module pointer: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        }
        if [ -L "$_gpsu_tmp" ]; then
            ui_error "the staged module pointer temp turned into a symlink mid-stage -- not renaming: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        fi
        # Deliberate residual (#909 a B3, re-reported #909 b D3): the
        # temp is this run's own mktemp output, moments old — a failed
        # chmod here is exotic and lands wrong-mode LOUD at the
        # consumer; a failed strip is silent but access-equivalent
        # (the ACL mask follows the mode) — #909 c A1.
        chmod 664 "$_gpsu_tmp"
        if [ -L "$_gpsu_tmp" ]; then
            ui_error "the staged module pointer temp turned into a symlink mid-stage -- not renaming: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        fi
        setfacl -b "$_gpsu_tmp" 2>/dev/null
        # the mv-side recheck — same per-act pairing, the rename is the
        # one act a swap would land INTO the pointer name (#1023). The
        # residual recheck->mv window is the house shape; the
        # final-state conjunct below is link-aware for it.
        if [ -L "$_gpsu_tmp" ]; then
            ui_error "the staged module pointer temp turned into a symlink mid-stage -- not renaming: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        fi
        mv -f "$_gpsu_tmp" "$_gpsu_g" || {
            ui_error "module pointer rename failed: $_gpsu_g_show"
            rm -f "${_gpsu_tmp:?}" || true
            _gpsu_failed=1
            continue
        }
        # #1023: link-aware final state — [ -f ] follows links, so a
        # link-to-regular-file landing at the name inside the residual
        # window passes the -f leg; [ -L ] refuses it. The message
        # stays accurate: a symlink is not a regular file. Round a S2:
        # the mv has replaced the original gitfile with the link —
        # remove the LINK only (rm never follows), the twin's rollback
        # cleans the same state at the project name; a DIRECTORY at the
        # name stays as evidence (the D8 shape).
        if [ ! -f "$_gpsu_g" ] || [ -L "$_gpsu_g" ]; then
            ui_error "the .git name is not a regular file after the module pointer rename: $_gpsu_g_show"
            if [ -L "$_gpsu_g" ]; then
                rm -f "${_gpsu_g:?}" || true
            fi
            _gpsu_failed=1
            continue
        fi
        # core.worktree: a RELATIVE spelling anchors at the gitdir
        # (which moved) — absolutize to the gitfile's directory, the
        # worktree. git owns the config syntax AND the lockfile dance
        # (a rename, never a write through a link); dev-dropped per
        # A2 the ownership stays dev. round-a S1 + round-b S1 + round-c
        # S1: the module chain is link-free by the compare + [ -d ]
        # pair above (cycles pass the compare; -d refuses them); the
        # config name is the one remaining leaf — refuse it, then
        # read.
        _gpsu_cfg="$_gpsu_mod/config"
        _gpsu_cfg_show="$(printf '%s' "$_gpsu_cfg" | tr -d '\000-\037\177')"
        [ -L "$_gpsu_cfg" ] && continue
        [ -f "$_gpsu_cfg" ] || continue
        _gpsu_wt=""
        _gpsu_wt=$(_gp_devgit -c core.fsmonitor=false \
            -c core.hooksPath=/dev/null config --file "$_gpsu_cfg" \
            --get core.worktree 2>/dev/null) || _gpsu_wt=""
        case "$_gpsu_wt" in
            /* | '') ;;
            *)
                _gp_devgit -c core.fsmonitor=false \
                    -c core.hooksPath=/dev/null config --file "$_gpsu_cfg" \
                    core.worktree "$_gpsu_d" >/dev/null 2>&1 || {
                    ui_error "cannot absolutize core.worktree for $_gpsu_g_show (config: $_gpsu_cfg_show)"
                    _gpsu_failed=1
                }
                ;;
        esac
    done <"$_gpsu_txt"
    rm -f "${_gpsu_txt:?}" || true
    [ "$_gpsu_failed" -eq 0 ]
}

# _gp_perm_walk <root> <type> <mode>: one chmod perm-walk leg (<type>
# is find's -type argument: d or f) with act-time containment (#852,
# the walk-window class): find -exec batches operand strings at
# readdir time, and an intermediate component swapped to a symlink
# after enumeration would redirect a stale string's resolution —
# chmod has no -h form and follows the swap — so the worker
# re-resolves EVERY operand at act time (readlink -f against the
# realpathed root, the 8f262d6e worker shape the birth-net walk and
# heal-index-head's ref-dir leg carry) and skips an operand whose
# resolution leaves the tree. A resolve failure (the root vanished, is
# untraversable or is not a directory — a file-shaped root fails the
# same arm, the old raw find's silent rc-0 on it was the unguarded
# shape) skips the whole walk — fail-safe: the recoverable
# perms stay unrepaired, nothing acts through an unresolved base.
# The documented residual is the instant between the containment
# check and the act itself (the same accepted shape as the fs-baseline
# and handover workers', #420 a A4). Silent by contract: the helper
# returns non-zero on a resolve failure or when any act in any batch
# failed — warn-once semantics belong to the caller (the heal warns
# per leg, the rollback/revert error-path legs discard the rc).
_gp_perm_walk() {
    _gppw_root=$1 _gppw_type=$2 _gppw_mode=$3
    _gppw_base=$(CDPATH='' cd -- "$_gppw_root" 2>/dev/null && pwd -P) || return 1
    find "$_gppw_root" -type "$_gppw_type" -exec sh -c '
        b=$1
        m=$2
        shift 2
        _rc=0
        for d do
            case $(readlink -f -- "$d") in
                "$b" | "$b"/*) ;;
                *) continue ;;
            esac
            chmod "$m" -- "$d" 2>/dev/null || _rc=1
        done
        exit $_rc
    ' _gp_perm_walk "$_gppw_base" "$_gppw_mode" {} + 2>/dev/null
}

# _gp_mod_ok <path>: rc 0 when ONE modules operand is safe to act on —
# not a symlink itself, and no path component turned into one inside
# the scan->act window (the L5 leaf-and-components gate; _gp_nosym is
# the walk, the leaf test is the recheck). A symlinked operand is the
# caller's own warn row (the report surfaces pin regular entries
# only), a component-swapped one skips without following.
_gp_mod_ok() {
    [ -L "$1" ] && return 1
    _gp_nosym "$1"
}

# _gphm_free <path>: rc 0 when the path sits on git's WORKTREE
# REGISTRATION ground — a dir named `worktrees` whose PARENT is
# gitdir-shaped (a HEAD file plus an objects dir, the
# _gp_reheal_storage discriminator) — the #779 free ground the heal
# deliberately leaves alone. The walk checks the path itself and
# every ancestor: git places linked-worktree submodule gitdirs at
# <gitdir>/worktrees/<id>/modules/<sub> (probed, #907 a Q1) and
# module worktrees at modules/<sub>/worktrees/<id>/, both inside
# collections. A submodule whose PATH component is `worktrees`
# (git submodule add <url> worktrees/foo -> modules/worktrees/foo,
# probed, #907 b M1) is itself gitdir-shaped, NOT a collection: it
# pins like any other module — a name-based prune cannot tell the
# two apart, this check can.
_gphm_free() {
    _gphfr_p=$1
    while :; do
        if [ "${_gphfr_p##*/}" = worktrees ]; then
            _gphfr_par=${_gphfr_p%/*}
            if [ -e "$_gphfr_par/HEAD" ] && [ -d "$_gphfr_par/objects" ]; then
                return 0
            fi
        fi
        case "$_gphfr_p" in
            */*) _gphfr_p=${_gphfr_p%/*} ;;
            *) break ;;
        esac
    done
    return 1
}

# _gp_mod_pin <path> <mode>: pin ONE modules operand
# developer-owned — chown -> chmod (the pilot-verified sequence;
# fs-baseline's _fsb_heal_pin is the classic twin). Ownership/mode
# class: rc 1 on a failed op is FATAL by the #754 a C1 contract (an
# un-owned gitdir must not read as protected) — the caller's
# warn-and-count arm names the operand. The ACL strip is deliberately
# NOT this helper's: it is perm class (warn-and-continue, #754 a C1:
# partial perms are recoverable), and only the config/hooks loops
# strip — see _gp_heal_modules.
_gp_mod_pin() {
    _gpmpp_p=$1
    # Hardlink gate (issue #1225's class sweep, #1291 a C1): the config
    # pin's file operand rides this helper, and the d g+rwxs walk above
    # keeps the directories writable until each pin lands its own
    # sticky pin (requested 1755; GNU chmod preserves setgid on
    # directories — it lands 3755, #1291 d C1) — a fresh hardlink
    # planted after the wholesale re-own (the agent may link its own
    # group-rw file) reaches this chown and would flip its outside
    # mate to dev. PREVENTION for its live class (fresh plants — the
    # census refuses pre-existing mates before any pin runs; late
    # plants are bounded by the pins' own sticky landings, #1291 b C4):
    # refused rc-loud per the helper's #754 a C1 contract, the caller's
    # warn-and-count arm tallies the entry.
    # chown -h + -- (#1291 b C1, the family belt): even an operand
    # swapped to a symlink inside the _gp_mod_ok->act window is
    # relabeled ITSELF, never the dereferenced target — [ -f ]
    # dereferences and stat (no -L) reads the link's own nlink=1, so
    # the gate passes the link. The OTHER acts: chmod has no
    # no-dereference flag, so the acts are PAIRED with an immediate
    # [ -L ] recheck (the L5 doctrine, fs-baseline's twin shape, issue
    # #990, pr-01017 a S1): a swap landing before the recheck is
    # refused rc-loud; a swap landing during the chmod spawn ITSELF
    # still re-modes the dereferenced target — the spawn-length
    # residual the twin documents (no atomic check-and-act in POSIX
    # sh); a swap detected after the chmod fires the twin's second
    # recheck as a WARN (the ownership already flipped safely on the
    # link, the propagation was restrictive, the caller's -P strip
    # stays on the link — #1291 d C2). The setfacl acts carry -P
    # themselves (the probed no-dereference form, pr-01017 a Q1).
    # Scoped to regular files: the helper's other three operands are
    # directories (the moot leg — hardlinked directories are
    # impossible). The cause splits stat failure from hit (#1291 a C4).
    if [ -f "$_gpmpp_p" ]; then
        _gpmp_nlink=$(stat -c %h -- "$_gpmpp_p" 2>/dev/null) ||
            _gpmp_nlink=""
        if [ -n "$_gpmp_nlink" ] && [ "$_gpmp_nlink" != "1" ]; then
            ui_warn "modules pin refused: hardlinked file on $(_gp_rowkey "$_gpmpp_p")"
            return 1
        fi
        if [ -z "$_gpmp_nlink" ]; then
            ui_warn "modules pin refused: nlink unresolved (stat failed) on $(_gp_rowkey "$_gpmpp_p")"
            return 1
        fi
    fi
    chown -h "$(_gp_devuser):$(_gp_group)" -- "$_gpmpp_p" || return 1
    [ -L "$_gpmpp_p" ] && {
        ui_warn "modules pin refused: entry swapped to a symlink on $(_gp_rowkey "$_gpmpp_p")"
        return 1
    }
    chmod "$2" "$_gpmpp_p" || return 1
    [ -L "$_gpmpp_p" ] && ui_warn \
        "modules pin: operand swapped to a symlink during the chmod — propagation restrictive, no dereference follows"
    return 0
}

# _gp_heal_modules <gitdir>: the modules container contract,
# storage-side (issue #906 — the #655 a C3 arms for the nailed
# layout, deepened). Every dir named `modules` under the storage
# gitdir is a container (nested modules modules/<a>/modules/<b> ride
# the same find); the container, EVERY dir beneath it, and every
# config/hooks pair wherever they sit are pinned developer-owned
# with NO group write — dirs pinned sticky (requested 1755; GNU
# lands 3755, setgid preserved, #1291 d C1 — the #754 a C1
# ownership/mode class, fatal on failure), config 644, hooks 755,
# with the pair's
# extended ACLs stripped in the loops (perm class: warn-and-continue
# — a host without working setfacl vacuously "fails" the strip while
# the mode pins hold, and the #754 a C1 contract keeps partial perms
# recoverable). The module gitdirs KEEP their birth-net default
# ACLs: the status birth-net row treats presence as the designed
# norm for gitdirs the #777 pointer resolver feeds into the drift
# list, and setfacl -b strips defaults too (measured, #836) — so no
# dir in the subtree is ever ACL-stripped, only config/hooks.
# The whole-subtree shape goes one step past the classic arms (they
# pin a container's DIRECT children): a module gitdir sits at
# arbitrary depth — git mirrors the submodule's worktree path under
# modules/ — and the drift-list gitdir IS the deep one (the #777
# resolver follows the adopted, absolute gitfile pointer), so a
# direct-children-only pin would leave exactly the flagged gitdir
# unpinned. The lost group write is what blocks wholesale-replacing
# a child at every level (#655 b Q4: the sticky bit only restricts
# writers, and post-pin the agent has none), and the config/hooks
# pins close the agent's repo-config and hook-planting write surface
# the classic tree already closes (fs-baseline's _fsb_heal_gitdir is
# the reference shape; before these arms the status drift rows named
# exactly this gap and no re-apply path could clear them — the
# recursive g+rwxs/g+rw walks re-produce the flagged state on every
# pass, so the call site runs this AFTER them). WORKTREE REGISTRATION
# ground is skipped everywhere via _gphm_free — a dir named
# `worktrees` whose parent is gitdir-shaped — the #779 free ground:
# git places linked-worktree submodule gitdirs at <gitdir>/worktrees/
# <id>/modules/<sub> (probed, #907 a Q1 — the reporting host carries
# exactly that shape) and module worktrees at
# modules/<sub>/worktrees/<id>/; both live inside collections, and
# the design keeps agent submodule writes there working, same as the
# registration trees (_gp_heal_gitdir pins no worktree arm either).
# The TOP-level collection is additionally PRUNED at the find level,
# by exact path (`-path <gitdir>/worktrees` — collision-free: no
# module can sit at <gitdir>/worktrees itself): the scans then never
# descend the agent's highest-churn ground, so its ordinary churn
# (find exits nonzero when a traversed dir vanishes mid-scan) cannot
# fail a healthy pass (#907 c S1). The churn-failure class SURVIVES,
# deliberately, at module level: the counted per-container scans
# (the dir, config and hooks inventories) still descend
# module-level registration collections — a find-level shape prune
# cannot exist (the #907 b M1 collision), so a dir vanishing there
# mid-scan counts into the fatal tally — and since #908 WO4 the two
# symlink lanes (top-level and per-container, stderr-discarded) do
# too: they carry the counted scans' `|| _gphm_fail` arm, the
# #907 d M3 / #907 e Q1 no-tally quietness residual is closed. That
# ground is rare and agent-worktree-bound. A name-based prune cannot
# deliver that
# scope: a submodule whose
# PATH component is `worktrees` (probed, #907 b M1) mirrors to
# modules/worktrees/<name> — gitdir-shaped itself, never a
# collection — and a name prune would leave it unpinned with the
# drift rows the whole contract exists to clear. The shape check
# tells the two apart; there is no hookwarn here (the report
# surfaces carry the planted-content rows). A SYMLINKED container
# or anything under one is never followed — surfaced as a warn
# (#655 b C3). Pin failures warn, count, and fail the heal loud
# (rc 1 into
# _gp_heal_gitdir's live caller arms: the migration rolls back, the
# #779 sweep warns) — an entry that cannot hold the contract must
# not read as protected. Loop discipline: find output goes through
# mktemp files and redirect-whiles, never pipeline whiles — the
# failure counter would die with the pipe's subshell (the
# pipeline-tally class, agent/conventions.md "Script output style").
_gp_heal_modules() {
    _gphm_gd=$1
    _gphm_fail=0
    _gphm_ml=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the modules containers"
        return 1
    }
    _gphm_mls=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the modules containers"
        rm -f "$_gphm_ml" || true
        return 1
    }
    _gphm_d=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the module gitdirs"
        rm -f "$_gphm_ml" "$_gphm_mls" || true
        return 1
    }
    _gphm_f=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the module gitdirs"
        rm -f "$_gphm_ml" "$_gphm_mls" "$_gphm_d" || true
        return 1
    }
    _gphm_h=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the module gitdirs"
        rm -f "$_gphm_ml" "$_gphm_mls" "$_gphm_d" "$_gphm_f" || true
        return 1
    }
    _gphm_l=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot scan the module gitdirs"
        rm -f "$_gphm_ml" "$_gphm_mls" "$_gphm_d" "$_gphm_f" "$_gphm_h" || true
        return 1
    }
    find "$_gphm_gd" -path "$_gphm_gd/worktrees" -prune -o -type d -name modules -print >"$_gphm_ml" ||
        _gphm_fail=$((_gphm_fail + 1))
    # The symlink lane tallies a mid-scan vanish like the counted
    # scans (#908 WO4); partial output still warns below.
    find "$_gphm_gd" -path "$_gphm_gd/worktrees" -prune -o -type l -name modules -print >"$_gphm_mls" 2>/dev/null ||
        _gphm_fail=$((_gphm_fail + 1))
    while IFS= read -r _gphm_sl; do
        [ -n "$_gphm_sl" ] || continue
        _gphm_free "$_gphm_sl" && continue
        ui_warn "modules heal: symlinked modules dir not followed — $(_gp_rowkey "$_gphm_sl")"
    done <"$_gphm_mls"
    rm -f "$_gphm_mls" || true
    while IFS= read -r _gphm_m; do
        [ -n "$_gphm_m" ] || continue
        # The #779 free ground first (silent — deliberately out of
        # scope, not a skip-worthy anomaly).
        _gphm_free "$_gphm_m" && continue
        # L5: the container came from a -type d find over an
        # agent-writable tree — leaf and component recheck
        # immediately before the root ops act on it. A refused
        # container takes its whole subtree out of this heal (its
        # children are outside a path we no longer trust).
        if ! _gp_mod_ok "$_gphm_m"; then
            ui_warn "modules heal skipped $(_gp_rowkey "$_gphm_m") (symlinked path — not followed)"
            continue
        fi
        _gp_mod_pin "$_gphm_m" 1755 || {
            ui_warn "modules pin incomplete on $(_gp_rowkey "$_gphm_m")"
            _gphm_fail=$((_gphm_fail + 1))
        }
        # The four scans; free-ground and symlinked operands are
        # filtered at the loops (one warn class, never followed).
        find "$_gphm_m" -mindepth 1 -type d -print >"$_gphm_d" ||
            _gphm_fail=$((_gphm_fail + 1))
        find "$_gphm_m" -mindepth 1 -type f -name config -print >"$_gphm_f" ||
            _gphm_fail=$((_gphm_fail + 1))
        find "$_gphm_m" -mindepth 1 -type d -name hooks -print >"$_gphm_h" ||
            _gphm_fail=$((_gphm_fail + 1))
        find "$_gphm_m" -mindepth 1 -type l -print >"$_gphm_l" 2>/dev/null ||
            _gphm_fail=$((_gphm_fail + 1))
        while IFS= read -r _gphm_sl; do
            [ -n "$_gphm_sl" ] || continue
            _gphm_free "$_gphm_sl" && continue
            ui_warn "modules heal: symlinked module entry not followed — $(_gp_rowkey "$_gphm_sl")"
        done <"$_gphm_l"
        rm -f "$_gphm_l" || true
        while IFS= read -r _gphm_c; do
            [ -n "$_gphm_c" ] || continue
            _gphm_free "$_gphm_c" && continue
            # L5 twin of the container gate, per operand.
            if ! _gp_mod_ok "$_gphm_c"; then
                ui_warn "modules heal skipped $(_gp_rowkey "$_gphm_c") (symlinked path — not followed)"
                continue
            fi
            _gp_mod_pin "$_gphm_c" 1755 || {
                ui_warn "modules pin incomplete on $(_gp_rowkey "$_gphm_c")"
                _gphm_fail=$((_gphm_fail + 1))
            }
        done <"$_gphm_d"
        while IFS= read -r _gphm_c; do
            [ -n "$_gphm_c" ] || continue
            _gphm_free "$_gphm_c" && continue
            if [ -e "$_gphm_c" ] && _gp_mod_ok "$_gphm_c"; then
                # The strip rides the FILE pin's SUCCESS path (#1291
                # b C3): a refused pin means a shared inode — acting on
                # it (even restrictively) must stop with the refusal.
                # The scope is file-only: the hooks loop's dir operands
                # cannot take the file-scoped refusal, their strips
                # stay post-pin (#1291 c C3). -P keeps the strip on the
                # operand's own inode (#1291 c C1, the pr-01017 a Q1
                # probed no-dereference form).
                if _gp_mod_pin "$_gphm_c" 644; then
                    # Perm class, warn-and-continue (#754 a C1): a
                    # vacuous strip on an ACL-less host must not roll a
                    # migration back.
                    setfacl -P -b "$_gphm_c" 2>/dev/null ||
                        ui_warn "modules heal: ACL strip incomplete on $(_gp_rowkey "$_gphm_c")"
                else
                    ui_warn "modules pin incomplete on $(_gp_rowkey "$_gphm_c")"
                    _gphm_fail=$((_gphm_fail + 1))
                fi
            fi
        done <"$_gphm_f"
        while IFS= read -r _gphm_c; do
            [ -n "$_gphm_c" ] || continue
            _gphm_free "$_gphm_c" && continue
            if [ -d "$_gphm_c" ] && _gp_mod_ok "$_gphm_c"; then
                _gp_mod_pin "$_gphm_c" 755 || {
                    ui_warn "modules pin incomplete on $(_gp_rowkey "$_gphm_c")"
                    _gphm_fail=$((_gphm_fail + 1))
                }
                setfacl -P -b "$_gphm_c" 2>/dev/null ||
                    ui_warn "modules heal: ACL strip incomplete on $(_gp_rowkey "$_gphm_c")"
            fi
        done <"$_gphm_h"
    done <"$_gphm_ml"
    rm -f "$_gphm_ml" "$_gphm_d" "$_gphm_f" "$_gphm_h" "$_gphm_l" || true
    [ "$_gphm_fail" -eq 0 ] || return 1
    return 0
}

# _gp_heal_gitdir <gitdir>: the relocated #651 heal + the Phase A
# ownership contract (see header). chmod walks BEFORE the chown walk
# (L5: the walk order decides who can plant what — after the chmod
# pass the moved tree is already group-shared, the chown pass then
# flips ownership without re-opening a plant window). Failure
# semantics (#754 a C1, closing the A9 trigger): the hardlink census
# (#1171), the load-bearing ownership/sticky steps and the
# config/hooks and COMMIT_EDITMSG pins return 1 (the caller's
# rollback arm is LIVE; the pins rc-loud since #908 WO1 / #909 a A3);
# the perm-walk failures warn and continue (partial perms are
# recoverable, an un-owned or un-sticky gitdir is not). The modules
# arm (issue #906) extends the same contract below the gitdir —
# containers and module child gitdirs pinned developer-owned with no
# group write, module config/hooks like the top-level pair, birth-net
# defaults kept on the child gitdirs; its pin failures count into the
# same rc-1 class (see _gp_heal_modules).
_gp_heal_gitdir() {
    _gph_gd=$1
    # Display twin (#931): the walk/arg renders below; the raw value
    # stays every walk's operand. The gitdir arrives from the storage
    # children glob — entry names carry the migrated project path's
    # bytes (an ESC-bearing project name passes the form gates).
    _gph_gd_show="$(printf '%s' "$_gph_gd" | tr -d '\000-\037\177')"
    _gp_perm_walk "$_gph_gd" d g+rwxs ||
        ui_warn "perm walk incomplete on $_gph_gd_show (chmod)"
    _gp_perm_walk "$_gph_gd" f g+rw ||
        ui_warn "perm walk incomplete on $_gph_gd_show (file chmod)"
    # Birth-net walk (#840): arm the default-ACL template on every
    # dir — the full shape fs-baseline materializes (setfacl -d -m
    # g:<group>:rwx, a per-directory umask override, POSIX), in the
    # perm-walk phase: BEFORE the chown walk like the two chmod walks
    # (L5: perm acts before the ownership flip), and BEFORE the
    # config/hooks pins — the pins' setfacl -b strips DEFAULT ACLs
    # too (measured, #836), so arming first keeps hooks/ deliberately
    # un-armed, exactly like "chmod walks BEFORE the pins" keeps the
    # pins authoritative (config is a file: -type d never selects it,
    # no defaults possible). Idempotent by setfacl's merge semantics
    # (the fs-baseline pass re-applies the same command on every
    # update), so a strip — manual or otherwise — cannot persist past
    # the next heal. Warn-only on failure, the perm-walk class
    # (partial perms are recoverable; setfacl -d on a dir that
    # already carries defaults merges, it never narrows).
    # Each dir is re-resolved at act time (readlink -f containment
    # against the gitdir, the #851 a A1 class): an intermediate
    # component swapped between enumeration and the batched exec
    # cannot redirect the arming outside the tree — the dir skips,
    # the walk stays warn-only.
    _gph_bn=$(CDPATH='' cd -- "$_gph_gd" 2>/dev/null && pwd -P) || _gph_bn=""
    if [ -n "$_gph_bn" ]; then
        find "$_gph_gd" -type d -exec sh -c '
            b=$1
            g=$2
            shift 2
            _rc=0
            for d do
                case $(readlink -f -- "$d") in
                    "$b" | "$b"/*) ;;
                    *) continue ;;
                esac
                setfacl -d -m "g:$g:rwx" -- "$d" 2>/dev/null || _rc=1
            done
            exit $_rc
        ' _gp_bnarm "$_gph_bn" "$(_gp_group)" {} + 2>/dev/null ||
            ui_warn "birth-net walk incomplete on $_gph_gd_show (setfacl)"
    else
        ui_warn "birth-net walk incomplete on $_gph_gd_show (resolve)"
    fi
    # Hardlink census (#1171 T1): the wholesale re-own below flips
    # EVERY shared inode it walks — a hardlink planted into the
    # agent-writable storage would drag its outside mate along the
    # ownership change. heal-index-head gates the same Mate-flip
    # direction per operand; fs.protected_hardlinks is the kernel's
    # line, this census is the kit's own for the walk-shaped act. A
    # hit refuses the re-own ALL-OR-NOTHING and names the mates (the
    # rc-1 class of the load-bearing steps: the migration rolls back,
    # the #779 sweep warns per entry; the pass's earlier perm steps
    # stay applied — the reheal sweep's PARTIAL row names the same
    # event from its side). A LEGITIMATE hardlink population
    # (local-clone object links — the default of git's local
    # transport) refuses the same way — the operator decides from
    # the listed mates. The census->act
    # window is the kit's scan-then-act class (smaller than a
    # no-check walk, not zero); the operand loop below re-gates each
    # act against it.
    _gph_hl=$(mktemp) || {
        ui_error "mktemp failed (is \$TMPDIR writable?) — cannot run the hardlink census on $_gph_gd_show"
        return 1
    }
    if ! find "$_gph_gd" -type f ! -links 1 >"$_gph_hl" 2>/dev/null; then
        rm -f "$_gph_hl" || true
        ui_error "hardlink census failed on $_gph_gd_show — refusing to re-own an unproven tree"
        return 1
    fi
    if [ -s "$_gph_hl" ]; then
        ui_error "hardlinked files inside $_gph_gd_show — the re-own would flip their mates too:"
        while IFS= read -r _gph_hl_p; do
            ui_error "  mate: $(printf '%s' "$_gph_hl_p" | tr -d '\000-\037\177')"
        done <"$_gph_hl"
        rm -f "$_gph_hl" || true
        return 1
    fi
    rm -f "$_gph_hl" || true
    chown -R "$(_gp_devuser):$(_gp_group)" "$_gph_gd" || {
        ui_error "chown -R failed on $_gph_gd_show (group '$(_gp_group)' missing?)"
        return 1
    }
    chmod +t "$_gph_gd" || {
        ui_error "cannot set the sticky bit on $_gph_gd_show"
        return 1
    }
    # config-class pins (dev, no group write, no ACLs) — rc-loud
    # (#908 WO1, the modules pin's tally shape): a failing chown or
    # chmod must not read as a healed gitdir — the caller's rollback
    # and sweep arms are live. The ACL strip stays perm class,
    # warn-only per the #754 a C1 vacuous-strip rule (an ACL-less
    # host must not fail the heal), the modules twin's shape.
    if [ -e "$_gph_gd/config" ] && [ ! -L "$_gph_gd/config" ]; then
        # Hardlink gate (issue #1225, heal-index-head's per-operand
        # leg, the #1171 T1 twin's shape): two mate classes reach this
        # gate (#1291 b C4). Mates planted census->re-own are flipped
        # by the wholesale re-own above BEFORE the gate runs — for
        # those the gate is rc-loud DETECTION (the #908 WO1 contract,
        # faithfully extended: a failing chown or chmod must not read
        # as a healed gitdir — a refused pin likewise). Mates planted
        # after the re-own completes reach the gate un-flipped — the
        # refusal then PREVENTS the pin's chown from flipping them
        # (the tree stays group-writable through the pin phase); the
        # class closes where the pins land: the root's sticky above
        # bounds the top-level operands, each module dir's own sticky
        # pin (1755 requested, landing 3755 on GNU) bounds its
        # children (#1291 c C4, d C1).
        # fs-baseline's twin gate is prevention outright (no wholesale
        # walk there). Scoped to regular files like the census's
        # -type f: hardlinked directories are impossible and a
        # directory's nlink reflects its subdir population, never a
        # mate. The cause splits stat failure from hit (#1291 a C4).
        # Residual (the scan-then-act family): a mate planted between
        # this stat and the chown spawn still rides the pin's chown,
        # and the chmod/setfacl acts below share the inode without an
        # nlink recheck — no atomic check-and-act in POSIX sh.
        _gph_nlink=$(stat -c %h -- "$_gph_gd/config" 2>/dev/null) ||
            _gph_nlink=""
        if [ -n "$_gph_nlink" ] && [ "$_gph_nlink" != "1" ]; then
            ui_warn "config pin refused: hardlinked file on $(_gp_rowkey "$_gph_gd/config")"
            return 1
        fi
        if [ -z "$_gph_nlink" ]; then
            ui_warn "config pin refused: nlink unresolved (stat failed) on $(_gp_rowkey "$_gph_gd/config")"
            return 1
        fi
        chown -h "$(_gp_devuser)" -- "$_gph_gd/config" || {
            ui_warn "config pin incomplete on $(_gp_rowkey "$_gph_gd/config")"
            return 1
        }
        chmod 644 "$_gph_gd/config" || {
            ui_warn "config pin incomplete on $(_gp_rowkey "$_gph_gd/config")"
            return 1
        }
        setfacl -b "$_gph_gd/config" 2>/dev/null ||
            ui_warn "config pin: ACL strip incomplete on $(_gp_rowkey "$_gph_gd/config")"
    fi
    if [ -d "$_gph_gd/hooks" ] && [ ! -L "$_gph_gd/hooks" ]; then
        # No hardlink gate here (issue #1225's class sweep): the operand
        # is a directory — hardlinked directories are impossible, so the
        # per-operand leg has no mate to refuse; the hooks CONTENT was
        # re-owned through the census-guarded walks above.
        chown -h "$(_gp_devuser)" -- "$_gph_gd/hooks" || {
            ui_warn "hooks pin incomplete on $(_gp_rowkey "$_gph_gd/hooks")"
            return 1
        }
        chmod 755 "$_gph_gd/hooks" || {
            ui_warn "hooks pin incomplete on $(_gp_rowkey "$_gph_gd/hooks")"
            return 1
        }
        setfacl -b "$_gph_gd/hooks" 2>/dev/null ||
            ui_warn "hooks pin: ACL strip incomplete on $(_gp_rowkey "$_gph_gd/hooks")"
    fi
    # Modules containers + child gitdirs (issue #906): the classic
    # #655 a C3 contract, storage-side. Runs AFTER the recursive walks
    # above on purpose — they loosen every dir under the gitdir, and a
    # pin placed before them would be undone by them.
    # Named cause (#1141 W3): the mktemp guards and the pin arms render
    # inside _gp_heal_modules, but the counted find scans (#907 c S1)
    # tally silently — without this row the tally path reaches the
    # callers' rollback/reheal rows (which name the entry, never the
    # modules cause) unnamed.
    _gp_heal_modules "$_gph_gd" || {
        ui_warn "modules heal failed on $(_gp_rowkey "$_gph_gd")"
        return 1
    }
    # operand set (heal-index-head's measured list) -> agent. The pins
    # here stay untallied deliberately (#908 WO1 scope edge): agent-owned
    # TRANSIENT operands — the status lockout rows class, re-healed on
    # the next developer op — not the load-bearing dev contract the
    # config/hooks pins above hold.
    for _gph_f in index HEAD ORIG_HEAD REBASE_HEAD packed-refs \
        MERGE_HEAD MERGE_MSG MERGE_MODE AUTO_MERGE \
        CHERRY_PICK_HEAD REVERT_HEAD; do
        [ -L "$_gph_gd/$_gph_f" ] && continue
        [ -e "$_gph_gd/$_gph_f" ] || continue
        # Hardlink gate (#1171 T1, heal-index-head's per-operand
        # shape): two mate classes reach this gate — the config
        # gate's two-class framing (#1291 b C4, #1294 WO-A). Mates
        # planted census->re-own are flipped by the wholesale
        # re-own above BEFORE the gate runs — for those the skip
        # is silent DETECTION (this loop tallies nothing). Mates
        # planted after the re-own completes reach the gate
        # un-flipped — the skip then PREVENTS the chown-to-agent
        # from flipping them. Silent skip like every arm of this
        # untallied transient loop — the next heal re-runs.
        [ "$(stat -c %h -- "$_gph_gd/$_gph_f" 2>/dev/null)" = "1" ] || continue
        chown -h "$(_gp_agentuser)" "$_gph_gd/$_gph_f"
        chmod 664 "$_gph_gd/$_gph_f"
    done
    # COMMIT_EDITMSG pins DEV (Phase A finding 2: config class — an
    # agent-owned one locks the dev commit out under =2) — rc-loud like
    # the config/hooks pair above: the third dev-owned pin of the same
    # class, and the transient rationale does NOT describe it (#909 a A3).
    if [ -e "$_gph_gd/COMMIT_EDITMSG" ] && [ ! -L "$_gph_gd/COMMIT_EDITMSG" ]; then
        # Hardlink gate (issue #1225): the config pin's leg — the same
        # detection/prevention contract, file scope and cause split
        # (#1291 a C4). Residual: the same scan-then-act family as the
        # config gate above — the chmod act shares the inode without
        # an nlink recheck (#1291 c C5).
        _gph_nlink=$(stat -c %h -- "$_gph_gd/COMMIT_EDITMSG" 2>/dev/null) ||
            _gph_nlink=""
        if [ -n "$_gph_nlink" ] && [ "$_gph_nlink" != "1" ]; then
            ui_warn "COMMIT_EDITMSG pin refused: hardlinked file on $(_gp_rowkey "$_gph_gd/COMMIT_EDITMSG")"
            return 1
        fi
        if [ -z "$_gph_nlink" ]; then
            ui_warn "COMMIT_EDITMSG pin refused: nlink unresolved (stat failed) on $(_gp_rowkey "$_gph_gd/COMMIT_EDITMSG")"
            return 1
        fi
        chown -h "$(_gp_devuser)" -- "$_gph_gd/COMMIT_EDITMSG" || {
            ui_warn "COMMIT_EDITMSG pin incomplete on $(_gp_rowkey "$_gph_gd/COMMIT_EDITMSG")"
            return 1
        }
        chmod 664 "$_gph_gd/COMMIT_EDITMSG" || {
            ui_warn "COMMIT_EDITMSG pin incomplete on $(_gp_rowkey "$_gph_gd/COMMIT_EDITMSG")"
            return 1
        }
    fi
    rm -f "$_gph_gd/FETCH_HEAD" || true
    return 0
}

# _gp_reheal_storage <stor>: issue #779's re-application sweep — every
# EXISTING storage entry walks through the CURRENT _gp_heal_gitdir
# contract, idempotently (the fs baseline's steady-state shape for
# classic trees; contract-idempotent, not a no-op — the FETCH_HEAD
# leg re-deletes a fresh fetch's cache on every pass, git refetches).
# Before #779 the migration heal ran exactly once per
# entry, at adoption: a later change to the heal's semantics reached
# classic gitdirs through the next baseline run but left every adopted
# storage gitdir at its adoption-time state until a manual revert + on.
# Scope and gates (the storage is agent-writable, mode 3770):
#   - the storage re-runs the use-time sanity check (the
#     _gp_migrate_one discipline); a missing storage is a clean no-op
#     (the first `on` has just created an empty one);
#   - children enumerate by glob (the _gp_orphan_rows idiom — a
#     newline in a planted name cannot forge a second operand) and
#     only DEV-OWNED, gitdir-shaped REAL directories heal: the A6
#     kit-owned discriminator the nail and revert gates carry too. An
#     agent-planted entry stays the status orphan rows' business (the
#     operator inspects and removes it). The gate bounds the entry
#     SET, not a healed entry's SIZE — subtrees stay group-writable by
#     the heal's own contract (the #906 modules pins excepted — they
#     pin the modules subtrees outside git's worktree registration
#     collections), so the agent can grow one between
#     passes and the next update walks it (latency/DoS only: chown -R
#     over agent-created files REDUCES agent control, no symlink is
#     traversed);
#   - [ -L ] re-check on the entry immediately before its heal (L5:
#     the glob->heal window spans the whole loop, so the operand is
#     re-tested right before the root ops act on it).
# Failure semantics: _gp_heal_gitdir's load-bearing failures (chown,
# sticky bit, the hardlink census since #1171, the config/hooks and
# COMMIT_EDITMSG pins since #908 WO1 / #909 a A3, the modules arm since
# #906) return 1 and count
# into _gprs_failed — the caller fails
# its pass like a failed migration: an entry that cannot hold the
# contract must not read as protected. Every other child (a file, a
# symlink, a foreign-owned or non-gitdir shape) is a silent skip:
# drift-row business belongs to the report surfaces, not the sweep.
_gp_reheal_storage() {
    _gprs_stor=$1
    _gprs_failed=0
    _gprs_n=0
    [ -d "$_gprs_stor" ] || return 0
    if ! _gp_storage_sane "$_gprs_stor"; then
        ui_warn "storage reheal skipped: the use-time sanity check failed""\
 (non-absolute, bare /, dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?): ""\
$(printf '%s' "$_gprs_stor" | tr -d '\000-\037\177')"
        _gprs_failed=1
        return 0
    fi
    for _gprs_e in "$_gprs_stor"/* "$_gprs_stor"/.*; do
        _gprs_name=${_gprs_e##*/}
        case "$_gprs_name" in
            . | ..) continue ;;
        esac
        # A no-match glob hands the pattern through unexpanded — the
        # existence guard drops it (the _gp_orphan_rows shape).
        [ -e "$_gprs_e" ] || [ -L "$_gprs_e" ] || continue
        # L5 first: the shape and ownership probes below follow a
        # link; the heal must never act through one.
        if [ ! -L "$_gprs_e" ] && [ -d "$_gprs_e" ] &&
            [ -e "$_gprs_e/HEAD" ] && [ -d "$_gprs_e/objects" ] &&
            [ "$(stat -c '%U' "$_gprs_e" 2>/dev/null)" = "$(_gp_devuser)" ]; then
            if _gp_heal_gitdir "$_gprs_e"; then
                _gprs_n=$((_gprs_n + 1))
            else
                _gprs_failed=$((_gprs_failed + 1))
                # #909 a A1: the row must be true for EVERY failure
                # class — the old text claimed an ownership/sticky drift
                # that the pin failures' post-chown/-sticky state does
                # not have.
                ui_warn "storage reheal failed on $(_gp_rowkey "$_gprs_e") — the entry is left in its PARTIAL"
                ui_warn "healed state (no rollback; the earlier steps already applied —"
                ui_warn "re-heal: sudo opk update --refresh)"
            fi
        fi
    done
    if [ "$_gprs_n" -gt 0 ]; then
        ui_detail "storage reheal: existing storage entries walked through the current"
        ui_detail "gitdir heal contract (sticky, birth-net default ACLs, config/hooks,"
        ui_detail "COMMIT_EDITMSG and modules pins, operand set): $_gprs_n"
    fi
    return 0
}

# _gp_devgit <git-args...>: git AS THE REPOSITORY-OWNING DEVELOPER,
# never as root (#754 a A2): status/worktree-repair honor repo-config
# `core.fsmonitor` (string form runs the configured command) and hooks
# as the INVOKING user — on agent-influenceable trees that is arbitrary
# code execution as root. The dev drop follows the `_ghc_devgit` house
# pattern (sh/git-heal-core.sh) INCLUDING its `env HOME=` hop (#754 b
# D4: without it a HOME-preserving sudo makes dev-git resolve root's
# gitconfig — under a 700 /root that fails every leg); unprivileged
# runs (unit suite, the running user owns the fixtures) execute in
# place — the `-c` arms stay on every leg as defense in depth (they
# also keep a planted fsmonitor from running as the dev).
_gp_devgit() {
    if [ "$(id -u)" -eq 0 ]; then
        _gpdg_user=$(_gp_devuser) || true
        # _gp_devuser renders its refusal through ui_error (stdout), so a
        # conf-broken capture carries that TEXT, not a user name — shape-
        # re-gate it: garbage becomes an empty user, and the captured
        # refusal forwards to stderr — operator-visible at the one
        # stderr-capturing caller (_gp_verify); the other call sites
        # discard stderr (five fire their own generic rows; the
        # submodule read leg's empty fallback swallows its leg silently).
        # The user is unusable either way (#1208 a A2, b D1).
        case "$_gpdg_user" in
            *[!A-Za-z0-9_.-]* | [.-]* | *[.])
                [ -z "$_gpdg_user" ] || printf '%s\n' "$_gpdg_user" >&2
                _gpdg_user=""
                ;;
        esac
        _gpdg_home=""
        # Issue #1278: the health gate keeps the HOME= hop off a
        # planted answer — an unusable or plantable getent leaves the
        # home empty and the designed hop-less degrade below runs
        # instead (its own row names the loss for the operator; the
        # gate's once-row names the health cause precisely).
        if [ -n "$_gpdg_user" ] && _gp_getent_ok; then
            _gpdg_home=$(getent passwd "$_gpdg_user" 2>/dev/null | cut -d: -f6) ||
                true
        fi
        if [ -n "$_gpdg_home" ]; then
            # #1264: git opens the target user's global-scope carriers
            # at startup (the ambient lookup over env HOME=, probed rc
            # 124 over a standing FIFO) — a planted non-regular carrier
            # in the developer home hangs every leg this hop runs, even
            # where the visible operand is a project tree or another
            # -f file. Refuse the leg loud instead: every caller's
            # failure arm is the designed degrade (verify refuses the
            # migration, enumerations warn, reads fold to empty), never
            # a blocked root run.
            # #1264 disposition: the gate is a standing-non-regular
            # refusal, not an atomicity claim — a regular carrier
            # swapped to a FIFO in the gate→spawn window stays accepted
            # (hang-only, no steering, no escalation; the developer's
            # own home), the swap-race class the #1180 markers name.
            if { [ -e "$_gpdg_home/.gitconfig" ] &&
                [ ! -f "$_gpdg_home/.gitconfig" ]; } ||
                { [ -e "$_gpdg_home/.config/git/config" ] &&
                    [ ! -f "$_gpdg_home/.config/git/config" ]; }; then
                # The named-cause row honors UI_SILENT (the A11 one-line
                # report contract; under the muted mode the callers'
                # failure arms carry the cause, the same accepted shape).
                if [ "${UI_SILENT:-0}" != 1 ]; then
                    printf "git-protection: a gitconfig location of '%s' is not a regular file — git leg refused\n" \
                        "$(printf '%s' "$_gpdg_user" | tr -d '\000-\037\177')" >&2
                fi
                return 1
            fi
            sudo -u "$_gpdg_user" env HOME="$_gpdg_home" git "$@"
        else
            # #1157 A11: on an empty capture the env HOME= hop is lost and
            # the leg resolves ROOT's gitconfig under HOME-preserving
            # sudoers (700 /root fails every leg, #754 b D4). The leg
            # still runs hop-less (degrade, not refuse) — but the cause
            # is named BEFORE the git leg: on the _gp_verify capture
            # (2>&1 into the variable) this row is the first stderr line
            # the failure renders, so the operator-facing cause is the
            # getent loss, not the bare git error. stderr, never stdout
            # (this function's stdout is the data channel), UI_SILENT-
            # gated like ddev_migrate_home's note (the one-line report
            # contract). An empty _gpdg_user means the conf reader
            # refused (ui_error) — no second misnamed row here; under
            # inherited UI_SILENT=1 that refusal is muted too (the
            # silence is the mode's contract), so on that arm nothing
            # names the cause anywhere (#1208 a A1).
            if [ -n "$_gpdg_user" ] && [ "${UI_SILENT:-0}" != 1 ]; then
                printf "git-protection: cannot resolve the home of '%s' (getent missing/broken""\
 or no passwd entry) — git runs without the HOME= hop\n" "$_gpdg_user" >&2
            fi
            # #1313 closing WO-1 (the round-a C1 corner): this hop-less
            # arm resolves no home, so the #1264 ambient-lookup gate
            # cannot front it — under HOME-preserving sudoers the git
            # startup opens the target user's global-scope carriers
            # ungated, and a standing non-regular carrier there would
            # hang the leg (the #1264 class, hang-only, no steering).
            # The #1157 A11 trade stands: degrade, not refuse — the
            # carrier path is unresolvable here, the gate unwriteable;
            # the residual is accepted and named at this site.
            sudo -u "$_gpdg_user" git "$@"
        fi
    else
        git "$@"
    fi
}

# _gp_verify <proj> <gitdir>: the migration gate — pointer content,
# git functional — before anything touches the next project. git runs
# through _gp_devgit (A2: never as root). The git-status failure
# names its cause (#853: the generic rollback line left 29 projects
# unnamed — git's first stderr line carries it, e.g. the dangling
# submodule gitfile's "fatal: gitfile does not point to a valid
# repository"; tree paths are agent-influenced, so the line renders
# through _gp_disp).
_gp_verify() {
    _gpv_p=$1 _gpv_gd=$2
    # S3 twin (L5 re-check): a blocking open over a walk-visible name —
    # the cat below would hang on a swapped FIFO; the regular-file
    # gate fails the verify loudly instead.
    [ -f "$_gpv_p/.git" ] || return 1
    [ "$(cat "$_gpv_p/.git" 2>/dev/null)" = "gitdir: $_gpv_gd" ] || return 1
    _gpv_rc=0
    _gpv_err=$(_gp_devgit -c safe.directory="$_gpv_p" -c safe.directory="$_gpv_gd" \
        -c core.fsmonitor=false -c core.hooksPath=/dev/null \
        -C "$_gpv_p" status --porcelain 2>&1 >/dev/null) || _gpv_rc=$?
    [ "$_gpv_rc" -eq 0 ] && return 0
    _gpv_first=$(printf '%s\n' "$_gpv_err" | sed -n '1p')
    if [ -n "$_gpv_first" ]; then
        ui_error "verify failed on ""\
$(printf '%s' "$_gpv_p" | tr -d '\000-\037\177') (git status rc=$_gpv_rc): $(_gp_disp "$_gpv_first")"
    else
        ui_error "verify failed on $(printf '%s' "$_gpv_p" | tr -d '\000-\037\177') (git status rc=$_gpv_rc, no stderr)"
    fi
    return 1
}

# _gp_rollback <proj> <gitdir>: pointer out, gitdir back, best-effort
# group perms. Loud but never fatal (we are already on the error
# path — the caller reports). DIR-AWARE (#754 c E2): when a planted
# DIRECTORY occupies the `.git` name (the D8 post-rename shape, or a
# verify-failure race), `rm -f` no-ops and a plain mv would move the
# gitdir INSIDE the plant with rc 0 — silently defeating the
# ROLLBACK INCOMPLETE arm. The deletion is sound on a verifiable
# invariant: every rollback caller runs AFTER the project's gitdir
# was moved OUT, so a non-symlink directory at the `.git` name is
# never legit project data at this point (the one theoretical
# exception — a developer `git init` racing the sub-second error-path
# window — nested silently under the pre-wave behavior, which was
# strictly worse).
_gp_rollback() {
    _gpb_p=$1 _gpb_gd=$2
    # Display twins (#931): the manual-recovery rows render both
    # operands repeatedly; the raw values stay every gate's and op's
    # operand. The gitdir target comes out of the storage-side move
    # (its name derives from the project path) and the project path
    # passes the whitespace/glob form gates with control bytes intact.
    _gpb_p_show="$(printf '%s' "$_gpb_p" | tr -d '\000-\037\177')"
    _gpb_gd_show="$(printf '%s' "$_gpb_gd" | tr -d '\000-\037\177')"
    if [ -d "$_gpb_p/.git" ] && [ ! -L "$_gpb_p/.git" ]; then
        rm -rf "$_gpb_p/.git" || {
            ui_error "ROLLBACK INCOMPLETE: cannot remove the planted directory at $_gpb_p_show/.git"
            return 1
        }
    fi
    rm -f "$_gpb_p/.git" || true
    mv "$_gpb_gd" "$_gpb_p/.git" 2>/dev/null || {
        # #820 G8 sibling, re-keyed by #833 b E1+E2: the SOURCE
        # ($_gpb_gd) decides — intact means the destination name holds
        # only a disposable partial (cleared, rc-checked per #833 b
        # E4) and the manual hint below stays executable; damaged or
        # missing means the moved-back copy at $_gpb_p/.git may be the
        # ONLY complete one (the storage entry may be half-removed) —
        # kept, and the hint must not send the operator into the
        # occupied name (#833 b E2). A non-link FILE at the name is a
        # window plant kept as evidence; never a link (L5 pairing).
        if [ -e "${_gpb_gd:?}/HEAD" ] && [ -d "${_gpb_gd:?}/objects" ]; then
            _gpb_rmok=0
            if [ -d "${_gpb_p:?}/.git" ] && [ ! -L "${_gpb_p:?}/.git" ]; then
                # #833 c H2: the rm verdict is captured apart from the
                # message lines — a failing ui_error must not print the
                # could-not line after a successful removal.
                rm -rf "${_gpb_p:?}/.git" || _gpb_rmok=1
                if [ "$_gpb_rmok" -eq 0 ]; then
                    ui_error "removed the failed move-back's partial (the storage"
                    ui_error "entry $_gpb_gd_show is intact and authoritative)"
                    ui_error "ROLLBACK INCOMPLETE: $_gpb_gd_show is still external — move it back manually"
                    ui_error "mv $_gpb_gd_show -> $_gpb_p_show/.git (sudo chattr -i $_gpb_p_show/.git first, if a pointer re-appeared)"
                else
                    ui_error "could not remove the failed move-back's partial: $_gpb_p_show/.git"
                    ui_error "(sudo chattr -i inside it if rm resists, remove it, then mv $_gpb_gd_show back)"
                fi
            elif [ -e "${_gpb_p:?}/.git" ] && [ ! -L "${_gpb_p:?}/.git" ]; then
                ui_error "the failed move-back left a window-planted entry at $_gpb_p_show/.git — kept as evidence;"
                ui_error "remove it after inspecting (sudo chattr -i on it if rm resists), then move $_gpb_gd_show back manually"
            else
                ui_error "ROLLBACK INCOMPLETE: $_gpb_gd_show is still external; move it back to $_gpb_p_show/.git manually;"
                ui_error "if a symlink occupies the name, remove the link first"
            fi
        elif [ -e "${_gpb_p:?}/.git" ] && [ ! -L "${_gpb_p:?}/.git" ]; then
            ui_error "ROLLBACK INCOMPLETE: the failed move-back left $_gpb_p_show/.git in place — kept for inspection"
            ui_error "it may be the only complete copy; the storage entry $_gpb_gd_show may be half-removed (inspect both sides)"
        else
            ui_error "ROLLBACK INCOMPLETE: $_gpb_gd_show could not be moved back and no usable copy is at $_gpb_p_show/.git"
        fi
        return 1
    }
    # #818 b G4 (the _gp_revert_one twin): the gitdir's HEAD must sit
    # DIRECTLY under the moved-back .git — a plant surviving the
    # pre-clear above (immutable bit, re-planted in the rm→mv window)
    # leaves the gitdir NESTED one level deep while mv exits 0.
    if [ ! -d "$_gpb_p/.git" ] || [ -L "$_gpb_p/.git" ] || [ ! -e "$_gpb_p/.git/HEAD" ]; then
        ui_error "ROLLBACK INCOMPLETE: $_gpb_p_show/.git is not the moved-back gitdir (planted directory?) — inspect manually"
        return 1
    fi
    # #853: gitfiles this migration re-pointed at the external gitdir
    # follow it back (best-effort — we are already on the error path;
    # a left-dangling module pointer keeps naming the external path
    # for manual recovery, said above).
    _gp_submodules "$_gpb_p" "$_gpb_gd" "$_gpb_p/.git" ||
        ui_warn "module pointers may still name the external gitdir for $_gpb_p_show — check manually"
    _gp_perm_walk "$_gpb_p/.git" d g+rwxs
    _gp_perm_walk "$_gpb_p/.git" f g+rw
    return 0
}

# _gp_pform_ok <path>: FULL-path form gate (#754 a A4): absolute, no
# dot/empty segment, whitespace or glob character — the same shape
# arms _gp_root_ok carries, applied to the WHOLE project path. The
# parent-only gate (`${p%/*}`) strips a trailing `..` away from the
# checked bytes; `/root/x/..` then gated only `/root/x` while the
# migration operated one level above it. rc 0: usable path; rc 1:
# refused form; rc 3: refused, the bare "/" root (#793 — the
# _gp_root_ok disposition: "/" is absolute and not malformed, it is
# the out-of-scope system root).
_gp_pform_ok() {
    case "$1" in
        /*) ;;
        *) return 1 ;;
    esac
    # A lone slash passes the absolute gate and no form arm matches
    # it (#793) — refuse with the sibling rc 3, before the form arms.
    [ "$1" = "/" ] && return 3
    case "$1" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*) return 1 ;;
    esac
    return 0
}

# _gp_storage_sane <stor>: the use-time storage re-check (#754 a A5):
# form gate + no symlinked component + not a link itself. _gp_storage_init
# enforces this at creation; every later consumer (migrate/nail/revert/
# reheal) re-derives the path from env/conf and MUST re-check — an
# agent-writable storage parent (the w11 condition the init warns
# about) allows swapping the storage for a symlink between runs.
# The bare "/" root is refused too (#794, the sibling class #793
# closed for _gp_pform_ok): no form arm matches a lone slash, the
# membership compares would degenerate to /* and migrate's mv
# destination would land at the filesystem root. The /. spellings
# (/./, */./*, ./*, */.) join the same arms _gp_root_ok/_gp_pform_ok
# refuse (#802). The ./* arm is unreachable behind the absolute gate
# and stays so the family's verbatim arm line finds this site (the
# wrapper sibling's note, as-opencode-core.sh); the reachable mid
# /./ and trailing /. forms are the mechanism: a dot-form storage
# passed every use-time gate while the membership compares
# "$stor"/* then never matched the real pointer paths — every
# project classified foreign.
_gp_storage_sane() {
    _gpss_s=$1
    case "$_gpss_s" in
        /*) ;;
        *) return 1 ;;
    esac
    [ "$_gpss_s" = "/" ] && return 1
    case "$_gpss_s" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*) return 1 ;;
    esac
    _gp_nosym "$_gpss_s" || return 1
    [ -L "$_gpss_s" ] && return 1
    return 0
}

# _gp_unnest <tgt> <proj>: recover the A7 collision-nest — the agent
# pre-created <tgt> as a directory in the storage AFTER the collision
# loop checked, so root's `mv .git <tgt>` moved the gitdir INSIDE it
# (<tgt>/.git). GNU mv refuses to overwrite a NON-EMPTY directory
# (probed, #754 c E1) — every reachable nest has ours at depth 1, and
# a `.git` inside the moved gitdir is agent junk that rides back
# harmlessly (selecting it — the retired "deepest" heuristic — would
# strand the real gitdir as an unactionable worktree-reg row).
# Detect, move ours back out, remove the agent shell, restore the
# classic layout; the caller then fails loud (next run picks the next
# suffix). rc 0 = classic layout restored.
# F4 (#756): the move-back carries the same dir-aware pre-clear
# _gp_rollback has (#754 c E2, the F2 invariant): the project's gitdir
# was moved OUT to the storage above, so a non-symlink DIRECTORY
# planted at the .git name in the sub-second window is never legit
# project data — a plain mv would nest ours INSIDE the plant with
# rc 0 while this helper claims "classic layout restored". A planted
# file or symlink falls to the rm -f (mv would overwrite or follow).
_gp_unnest() {
    _gpun_t=$1 _gpun_p=$2
    # Display twins (#931): the recovery rows render both operands;
    # the raw values stay every gate's and op's operand (the nested
    # gitdir's name derives from the project path's bytes).
    _gpun_t_show="$(printf '%s' "$_gpun_t" | tr -d '\000-\037\177')"
    _gpun_p_show="$(printf '%s' "$_gpun_p" | tr -d '\000-\037\177')"
    [ -d "$_gpun_t/.git" ] || return 1
    ui_warn "collision sabotage shape: $_gpun_t_show already existed — gitdir nested inside"
    if [ -d "$_gpun_p/.git" ] && [ ! -L "$_gpun_p/.git" ]; then
        # Named cause (#1141 W3): the caller's recovery row names only
        # the consequence; the move-back arm below carries the
        # same-cause rows for its own rm (the #833 b E4 family shape).
        rm -rf "$_gpun_p/.git" || {
            ui_error "collision recovery: cannot remove the planted directory at $_gpun_p_show/.git"
            return 1
        }
    fi
    rm -f "$_gpun_p/.git" || true
    mv "$_gpun_t/.git" "$_gpun_p/.git" || {
        # #820 G8 sibling (the fourth family member), re-keyed by
        # #833 b E1+E3: the SOURCE ($_gpun_t/.git) decides — intact
        # means the destination holds only a disposable partial
        # (cleared, rc-checked per #833 b E4); damaged or missing
        # means the moved-back copy at $_gpun_p/.git may be the only
        # complete one — kept and NAMED (b E3: the caller's line
        # locates only the storage side). A planted FILE is kept as
        # evidence. Never a link (L5 pairing).
        if [ -e "${_gpun_t:?}/.git/HEAD" ] && [ -d "${_gpun_t:?}/.git/objects" ]; then
            if [ -d "${_gpun_p:?}/.git" ] && [ ! -L "${_gpun_p:?}/.git" ]; then
                rm -rf "${_gpun_p:?}/.git" ||
                    {
                        ui_error "could not remove the partial left by the failed move-back: $_gpun_p_show/.git"
                        ui_error "(sudo chattr -i inside it if rm resists, then mv $_gpun_t_show/.git back)"
                    }
            elif [ -e "${_gpun_p:?}/.git" ] && [ ! -L "${_gpun_p:?}/.git" ]; then
                ui_error "the failed move-back left a window-planted entry at $_gpun_p_show/.git — kept as evidence"
            fi
        elif [ -e "${_gpun_p:?}/.git" ] && [ ! -L "${_gpun_p:?}/.git" ]; then
            ui_error "the failed move-back left $_gpun_p_show/.git in place — kept for inspection"
            ui_error "it may be the only complete copy; the nested gitdir $_gpun_t_show/.git may be half-removed"
        fi
        return 1
    }
    # #818 c G2 (the third template member — revert: round a,
    # rollback: round b): the gitdir's HEAD must sit DIRECTLY under
    # the moved-back .git — a directory re-planted in the rm→mv
    # window nests the gitdir one level deep while mv exits 0, and
    # the caller's manual-recovery line fires on rc 1 only.
    if [ ! -d "$_gpun_p/.git" ] || [ -L "$_gpun_p/.git" ] || [ ! -e "$_gpun_p/.git/HEAD" ]; then
        ui_error "collision recovery incomplete: $_gpun_p_show/.git is not the moved-back gitdir —"
        ui_error "(planted directory?) — inspect manually"
        return 1
    fi
    rmdir "$_gpun_t" 2>/dev/null ||
        ui_warn "could not remove the planted dir $_gpun_t_show — next run suffixes past it"
    return 0
}

# _gp_conf_root_p <dir>: rc 0 when <dir> is a projects.conf ROOT line
# (trailing "/" and "/." spellings stripped — the same reader-gate
# normalization _gp_root_ok carries, the #1100 a S1 parity). The
# naming rule's "directly under a conf root" test (#764 topic 1). A
# lexical compare on purpose: the migration path is form-gated
# upstream (no dot or empty segment), and a path the `on` sweep took
# from a conf line spells its directory exactly as the line does. An
# `adopt <path>` argument brings whatever spelling it was given — a
# differently spelled route to the same folder simply takes the
# prefixed name (cosmetic: a different entry name, nothing else;
# #765 a Q9). An absent or unreadable conf
# answers "no root" (rc 1): with no root to compare against, every
# project takes the prefix — the same answer as a project outside
# every conf root.
_gp_conf_root_p() {
    _gpnr_conf=$(_gp_conf_path)
    [ -f "$_gpnr_conf" ] || return 1
    while IFS= read -r _gpnr_line; do
        case "$_gpnr_line" in '' | '#'*) continue ;; esac
        _gpnr_n="$_gpnr_line"
        while :; do
            case "$_gpnr_n" in
                */) _gpnr_n="${_gpnr_n%/}" ;;
                */.) _gpnr_n="${_gpnr_n%/.}" ;;
                *) break ;;
            esac
        done
        [ "$_gpnr_n" = "$1" ] && return 0
    done <"$_gpnr_conf"
    return 1
}

# _gp_entry_name <proj>: the storage entry name (without ".git") for
# a project about to migrate — "<parent>-<basename>" (#764 topic 1).
# Two checkouts sharing a basename (a main checkout and a git worktree
# of the same repository) used to collide into opaque -2, -3 suffixes,
# and an entry left behind could not be attributed to its folder. The
# rule applies to NEW migrations only: entries migrated before #764
# keep their names (renaming a nailed pointer is the chattr -i dance
# for no protection gain). Three fallbacks to the plain basename:
#   - the project sits DIRECTLY in a projects.conf root: no
#     distinguishing folder exists, and the root's own basename would
#     prefix every such entry alike (maintainer decision, #764);
#   - no parent component resolves (the caller's form gates refuse
#     such paths earlier anyway);
#   - the composed name exceeds 200 bytes: it would not fit a
#     255-byte filename (NAME_MAX on ext4/xfs, the chattr-capable
#     filesystems) next to ".git" and a collision suffix. Measured in
#     BYTES via wc -c — ${#} counts characters under UTF-8 locales.
#     The fallback covers the COMPOSED name only: a basename that is
#     itself too long for `<basename>.git` (252 bytes and more) still
#     fails at the mv, loud — as it did before #764 (#765 a S1).
# Same-name duplicates under one parent (a re-created checkout, a
# pre-#764 entry of that name) still take the -2, -3... suffix loop.
_gp_entry_name() {
    _gpen_p="$1"
    while :; do
        case "$_gpen_p" in
            */) _gpen_p="${_gpen_p%/}" ;;
            *) break ;;
        esac
    done
    _gpen_base="${_gpen_p##*/}"
    _gpen_par="${_gpen_p%/*}"
    _gpen_par="${_gpen_par##*/}"
    _gpen_c="$_gpen_par-$_gpen_base"
    if [ -n "$_gpen_base" ] && [ -n "$_gpen_par" ] &&
        ! _gp_conf_root_p "${_gpen_p%/*}" &&
        [ "$(printf '%s' "$_gpen_c" | wc -c)" -le 200 ]; then
        printf '%s\n' "$_gpen_c"
    else
        printf '%s\n' "$_gpen_base"
    fi
}

# _gp_migrate_one <proj> <nailed:yes|no>: the atomic layout switch.
# Root context required (or GP_ALLOW_NONROOT). The project path is
# form-gated and .git re-checked immediately before the move (L5:
# re-check the operand immediately before acting; a symlinked .git
# is refused — only a real directory migrates).
_gp_migrate_one() {
    _gpm_p=$1 _gpm_nail=$2
    # Operand normalization FIRST (#966 G4, the family's own strip
    # idiom): trailing "/" and "/." spellings come off before every
    # gate. Raw, `${_gpm_p%/*}` derived the PROJECT as its own parent —
    # `adopt <agent-home>/proj/` gated `/home/<agent>/proj` (the rc-2
    # arm is exact-match) instead of the agent home, so a
    # tab-completed trailing slash bypassed the refusal and migrated a
    # tree the kit classifies as refused. The gates and the mv below
    # all act on the canonical bytes from here.
    while :; do
        case "$_gpm_p" in
            ?*/) _gpm_p="${_gpm_p%/}" ;;
            ?*/.) _gpm_p="${_gpm_p%/.}" ;;
            *) break ;;
        esac
    done
    # Display twin (#931): every refusal/skip/failure row below renders
    # the scrubbed form; the raw value stays every gate's and op's
    # operand. The twin arms BEFORE the gates so even the refused
    # spellings render clean — the whitespace/glob form gates do not
    # match control bytes (the enumeration reader refuses newline
    # paths only).
    _gpm_p_show="$(printf '%s' "$_gpm_p" | tr -d '\000-\037\177')"
    case "$_gpm_p" in
        /*) ;;
        *)
            ui_error "not an absolute path: $_gpm_p_show"
            return 1
            ;;
    esac
    # FULL-path form gate first (#754 a A4): a trailing `..` hides
    # from the parent-only gate below. rc 3 is the bare-"/" refusal
    # (#793): "/" has no parent, so the parent gate below could
    # never name that cause.
    _gpm_pf_rc=0
    _gp_pform_ok "$_gpm_p" || _gpm_pf_rc=$?
    case "$_gpm_pf_rc" in
        0) ;;
        3)
            ui_error "project path refused (the whole filesystem is out of scope): $_gpm_p_show"
            return 1
            ;;
        *)
            ui_error "malformed project path (dot, empty segment, whitespace, or glob): $_gpm_p_show"
            return 1
            ;;
    esac
    _gpm_rk_rc=0
    _gp_root_ok "${_gpm_p%/*}" || _gpm_rk_rc=$?
    if [ "$_gpm_rk_rc" -eq 5 ]; then
        # #1317 a H2: the gate's own rc gets its own row (the generic
        # combined row below would misname the cause).
        ui_error "project parent refused — getent unusable, home exclusions unprovable: $_gpm_p_show"
        return 1
    fi
    if [ "$_gpm_rk_rc" -ne 0 ]; then
        ui_error "project parent refused (system path, agent home, developer whole home, or malformed): $_gpm_p_show"
        return 1
    fi
    [ -d "$_gpm_p" ] || {
        ui_detail "skip: not a directory: $_gpm_p_show"
        return 0
    }
    [ -L "$_gpm_p/.git" ] && {
        ui_detail "skip: .git is a symlink (not migrated): $_gpm_p_show"
        return 0
    }
    [ -d "$_gpm_p/.git" ] || {
        ui_detail "skip: no classic .git dir: $_gpm_p_show"
        return 0
    }
    [ -e "$_gpm_p/.git/HEAD" ] && [ -d "$_gpm_p/.git/objects" ] || {
        ui_detail "skip: not a (common) gitdir shape: $_gpm_p_show"
        return 0
    }
    _gpm_stor_rc=0
    _gpm_stor=$(_gp_storage) || _gpm_stor_rc=$?
    # #798 S2: rc 2 is the recorded DECLINE marker (GITDIR_STORAGE=none),
    # not an absent config — the message names the real cause. The hint
    # is the same command either way (#764: `on` replaces the marker and
    # initializes) — unless THIS run's persist step failed (the non-fatal
    # warn in _git_protection_on), in which case the marker survives and
    # the re-run retries once the persist cause is fixed. (#800 a F4)
    if [ "$_gpm_stor_rc" -eq 2 ]; then
        ui_error "storage declined (GITDIR_STORAGE=none) (run: sudo opk git-protection on)"
        return 1
    fi
    if [ "$_gpm_stor_rc" -ne 0 ]; then
        ui_error "no storage configured (run: sudo opk git-protection on)"
        return 1
    fi
    [ -d "$_gpm_stor" ] || {
        ui_error "storage missing: $(printf '%s' "$_gpm_stor" | tr -d '\000-\037\177') (run: sudo opk git-protection on)"
        return 1
    }
    # use-time storage sanity (#754 a A5): form + bare-/ refusal
    # (#794) + no symlinked component — init-time rigor alone trusts
    # a too-wide window.
    if ! _gp_storage_sane "$_gpm_stor"; then
        ui_error "storage failed the use-time sanity check (non-absolute, bare /,""\
 dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?): ""\
$(printf '%s' "$_gpm_stor" | tr -d '\000-\037\177')"
        return 1
    fi

    # entry name: <parent>-<basename> for nested projects, the plain
    # basename directly under a conf root and for over-long names
    # (#764 topic 1, _gp_entry_name).
    _gpm_name=$(_gp_entry_name "$_gpm_p")
    _gpm_tgt="$_gpm_stor/$_gpm_name.git"
    _gpm_n=1
    while [ -e "$_gpm_tgt" ]; do
        _gpm_n=$((_gpm_n + 1))
        _gpm_tgt="$_gpm_stor/$_gpm_name-$_gpm_n.git"
    done

    _gpm_wts=$(_gp_worktrees "$_gpm_p/.git")
    # Display twin (#931): the failure rows below render the storage
    # target; its name derives from the project path's bytes. The raw
    # value stays every op's operand.
    _gpm_tgt_show="$(printf '%s' "$_gpm_tgt" | tr -d '\000-\037\177')"

    mv "$_gpm_p/.git" "$_gpm_tgt" || {
        # #820 G8, re-keyed by #833 b E1: a cross-filesystem mv fails
        # in two phases and the TARGET's shape cannot tell them apart
        # (probed both directions — a copy-phase death can leave
        # HEAD+objects behind while the SOURCE stays intact). The
        # discriminator is the SOURCE: intact means the source is
        # authoritative and the target name holds only a disposable
        # partial directory (cleared — the collision loop would
        # otherwise suffix past the occupied name forever and the
        # reheal gate skips a non-dev-owned entry) or a window-planted
        # FILE kept as evidence (#833 a C2, the A7 posture). A damaged
        # or missing source means the mv died in its removal phase and
        # the target is the best copy — KEPT, with the message naming
        # both sides. Never acted through as a link (L5 pairing); the
        # cleanup rm is rc-checked (#833 b E4) — a defeated removal
        # must not print the success line.
        if [ -e "$_gpm_p/.git/HEAD" ] && [ -d "$_gpm_p/.git/objects" ]; then
            _gpm_rmok=0
            if [ -d "$_gpm_tgt" ] && [ ! -L "$_gpm_tgt" ]; then
                # #833 c H2: the rm verdict is captured apart from the
                # message lines — a failing ui_error must not print the
                # could-not line after a successful removal.
                rm -rf "$_gpm_tgt" || _gpm_rmok=1
                if [ "$_gpm_rmok" -eq 0 ]; then
                    ui_error "removed the partial left by the failed move"
                    ui_error "(the source $_gpm_p_show/.git is intact and authoritative): $_gpm_tgt_show"
                else
                    ui_error "could not remove the partial left by the failed move: $_gpm_tgt_show"
                    ui_error "(sudo chattr -i inside it if rm resists, then re-run)"
                fi
            elif [ -e "$_gpm_tgt" ] && [ ! -L "$_gpm_tgt" ]; then
                ui_error "the failed move left a window-planted entry at $_gpm_tgt_show — kept as evidence"
            else
                # #833 d J1r: the twins route source-intact × dest-free
                # /symlink into this guidance — the trailing mv failed:
                # line alone left the state unnamed.
                ui_error "nothing usable landed at $_gpm_tgt_show and the source $_gpm_p_show/.git is intact —"
                ui_error "if a symlink occupies the name, remove the link first, then re-run"
            fi
        elif [ -e "$_gpm_tgt" ] && [ ! -L "$_gpm_tgt" ]; then
            ui_error "the failed move left $_gpm_tgt_show in place — kept for inspection:"
            ui_error "it may be the only complete copy; the source $_gpm_p_show/.git may be half-removed"
        else
            # #833 c H5: name the both-sides-lost state explicitly —
            # the rollback/revert twins carry the same arm.
            ui_error "no copy landed at $_gpm_tgt_show and the source $_gpm_p_show/.git may be half-removed — inspect manually"
        fi
        ui_error "mv failed: $_gpm_p_show/.git -> $_gpm_tgt_show"
        return 1
    }
    # A7 collision shape: a dir planted at _gpm_tgt between the loop
    # check and the mv nests the gitdir inside it — recover ours and
    # fail loud (the next run suffixes past the planted name).
    if [ -d "$_gpm_tgt/.git" ]; then
        _gp_unnest "$_gpm_tgt" "$_gpm_p" || {
            ui_error "cannot recover the nested gitdir from $_gpm_tgt_show — manual recovery needed"
            return 1
        }
        ui_error "migration aborted after collision sabotage shape: $_gpm_p_show"
        return 1
    fi
    _gp_heal_gitdir "$_gpm_tgt" || {
        ui_error "heal failed on $_gpm_tgt_show -- rolling back"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }

    # A1: the .git name is FREE here and the project dir is
    # agent-writable — never write/chown/chmod through it directly.
    # Land the pointer as a staged O_EXCL temp + rename (rename does
    # not follow symlinks: a plant at .git is replaced, not written
    # through), with the ownership/mode set on the temp BEFORE the
    # rename, and refuse when anything re-occupied the name mid-heal.
    if [ -e "$_gpm_p/.git" ] || [ -L "$_gpm_p/.git" ]; then
        ui_error "the .git name was re-occupied during the heal -- rolling back"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    _gpm_tmp=$(mktemp "$_gpm_p/.git.opkXXXXXX") || {
        ui_error "mktemp failed in $_gpm_p_show — cannot stage the pointer"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }
    # Twin of the module-pointer registration above (#1013 a A1 shape,
    # issue #1174): register with the sourcing context's temp registry
    # when one exists; a trap-less sourcing context stays a no-op.
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_gpm_tmp"
    fi
    # #1023 round a S1: twin of the module-pointer per-act pairing —
    # EVERY dereferencing act of the span re-checks the temp's
    # identity immediately before acting; a swap in the span would
    # redirect the act onto the link target (the redirect truncates
    # the victim, root's chown/chmod/setfacl relabel it). rm removes
    # the LINK only, never the swap's target; each check's own
    # check->act window stays the house residual.
    if [ -L "$_gpm_tmp" ]; then
        ui_error "the staged pointer temp turned into a symlink mid-stage -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    printf 'gitdir: %s\n' "$_gpm_tgt" >"$_gpm_tmp" || {
        ui_error "pointer write failed -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }
    if [ -L "$_gpm_tmp" ]; then
        ui_error "the staged pointer temp turned into a symlink mid-stage -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    chown "$(_gp_devuser):$(_gp_group)" "$_gpm_tmp" || {
        ui_error "cannot chown the staged pointer -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }
    if [ -L "$_gpm_tmp" ]; then
        ui_error "the staged pointer temp turned into a symlink mid-stage -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    # Deliberate residual (#909 a B3): twin of the module-pointer
    # staging disposition at _gp_submodules — same mktemp temp, same
    # exotic-failure shape.
    chmod 664 "$_gpm_tmp"
    if [ -L "$_gpm_tmp" ]; then
        ui_error "the staged pointer temp turned into a symlink mid-stage -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    setfacl -b "$_gpm_tmp" 2>/dev/null
    # the mv-side recheck — same per-act pairing, the rename is the
    # one act a swap would land INTO the .git name (#1023). The
    # residual recheck->mv window is the house shape; the final-state
    # conjunct below is link-aware for it.
    if [ -L "$_gpm_tmp" ]; then
        ui_error "the staged pointer temp turned into a symlink mid-stage -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi
    mv -f "$_gpm_tmp" "$_gpm_p/.git" || {
        ui_error "pointer rename failed -- rolling back"
        rm -f "$_gpm_tmp" || true
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }
    # D8: rename does not follow symlinks, but a DIRECTORY planted at
    # .git after the re-occupation check makes mv -f move the temp
    # INSIDE it (rc 0, pointer at .git/.git.opk*) — the final state
    # must be a REGULAR FILE at the .git name or we roll back (the
    # dir-aware rollback removes the plant including the temp residue,
    # #754 c E2). #1023: the conjunct is link-aware — [ -f ] follows
    # links, so a symlink landing at the name inside the residual
    # window passes the -f leg; [ -L ] refuses it.
    if [ ! -f "$_gpm_p/.git" ] || [ -L "$_gpm_p/.git" ]; then
        ui_error "the .git name is not a regular file after the pointer rename -- rolling back"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi

    # existing worktrees: their .git pointer files must follow the
    # moved gitdir (git worktree repair rewrites them; dev-dropped
    # per A2). Line-fed, never word-split (#820 G7): _gp_worktrees
    # emits newline-separated paths and an unquoted expansion turned
    # a space-bearing path into two argv tokens — the repair failed
    # and the generic warn swallowed it, leaving the worktree on a
    # stale .git pointer after the migration.
    if [ -n "$_gpm_wts" ]; then
        while IFS= read -r _gpm_wt; do
            [ -n "$_gpm_wt" ] || continue
            _gpm_wt_show="$(printf '%s' "$_gpm_wt" | tr -d '\000-\037\177')"
            _gp_devgit -c safe.directory='*' -c core.fsmonitor=false \
                -c core.hooksPath=/dev/null --git-dir="$_gpm_tgt" \
                worktree repair "$_gpm_wt" >/dev/null 2>&1 ||
                ui_warn "worktree repair failed for $_gpm_wt_show -- check: git --git-dir=$_gpm_tgt_show worktree list"
        done <<GPM_WTS
$_gpm_wts
GPM_WTS
        _gp_perm_walk "$_gpm_tgt/worktrees" d g+rwxs
        _gp_perm_walk "$_gpm_tgt/worktrees" f g+rw
    fi

    # .git/modules pointers (#853): submodule gitfiles dangle after
    # the move (git worktree repair follows worktrees/ only) —
    # re-point them BEFORE verify or git status dies on the gitfile
    # and the migration rolls back: the parent stuck classic while
    # repos nested inside it already migrated. An arm failure fails
    # the migration DIRECTLY (#854 a S4: the verify backstop cannot
    # gate a partial walk — git status skips dev-unreadable subtrees,
    # a dangling gitfile there would survive a green migration).
    if ! _gp_submodules "$_gpm_p" "$_gpm_p/.git" "$_gpm_tgt"; then
        ui_error "submodule pointer repair failed for $_gpm_p_show -- rolling back"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    fi

    _gp_verify "$_gpm_p" "$_gpm_tgt" || {
        ui_error "verify failed -- rolling back $_gpm_p_show"
        _gp_rollback "$_gpm_p" "$_gpm_tgt"
        return 1
    }

    if [ "$_gpm_nail" = yes ]; then
        # Warn-only: an unnailed pointer is a degraded, reportable
        # state (the status rows surface it), never a failed
        # migration — the layout switch itself is done and verified.
        _gp_nail_one "$_gpm_p" "$_gpm_tgt" ||
            ui_warn "migrated, but the pointer stays UNNAILED: $_gpm_p_show (see above)"
    fi
    ui_detail "migrated: $_gpm_p_show -> $_gpm_tgt_show"
    return 0
}

# _gp_nail_one <proj> <gitdir>: chattr +i + verify. The pointer
# TARGET is re-checked (a storage CHILD — never the bare storage root,
# #754 a A3: a planted `gitdir: <storage>` pointer would otherwise
# pass every gate and seal the root itself; no symlink; gitdir
# dev-owned) before the nail — a hand-planted pointer pointing
# elsewhere never gets sealed. Storage sanity re-checked at use time
# (#754 a A5).
_gp_nail_one() {
    _gpn_p=$1 _gpn_gd=$2
    # Display twin (#931): the decline rows render the scrubbed
    # project path; the raw value stays every gate's and op's operand.
    _gpn_p_show="$(printf '%s' "$_gpn_p" | tr -d '\000-\037\177')"
    # Review b B1 (L5 name gate, #875): the chattr leg below acts on
    # the NAME — a symlink-shaped pointer name is never ours (the
    # revert twin refuses it at its -L gate), and sealing would land
    # on the link's target while _gp_has_i reports the pointer nailed.
    # This is the SHARED leg gate: it covers all three call sites
    # (the migrate nail leg, `nail <path>`, the sweep) — the A3 gate
    # in _gp_nail_path covered one leg only.
    [ -L "$_gpn_p/.git" ] && {
        ui_warn "not nailing: .git is a symlink (not ours): $_gpn_p_show"
        return 1
    }
    _gpn_stor_rc=0
    _gpn_stor=$(_gp_storage) || _gpn_stor_rc=$?
    [ "$_gpn_stor_rc" -eq 0 ] || return 1
    case "$_gpn_gd" in
        "$_gpn_stor"/*) ;;
        *)
            ui_warn "not nailing: $_gpn_p_show/.git does not point at a storage child ""\
($(printf '%s' "$_gpn_gd" | tr -d '\000-\037\177'))"
            return 1
            ;;
    esac
    # D1 belt: a worktree registration is never sealed — a sealed
    # pointer blocks the main project's repair leg (worktree repair
    # must rewrite it). The classification excludes worktree-reg rows
    # from the sweep; this refuses direct `nail <worktree>` calls.
    # The anchor is the .git/worktrees/ SHAPE: it protects against a
    # bare "worktrees" path component, NOT against a storage whose own
    # path ends in <x>.git/worktrees (self-inflicted config — every
    # main target then carries the shape; #754 c E5).
    case "$_gpn_gd" in
        *.git/worktrees/*)
            ui_warn "not nailing: worktree registration (the main project owns it): ""\
$(printf '%s' "$_gpn_gd" | tr -d '\000-\037\177')"
            return 1
            ;;
    esac
    # #853 doctrine twin (#930 G2, #971 a B3): a checked-out SUBMODULE's
    # pointer targets <something>.git/modules/<name>. Only the MIGRATED
    # spelling (under the storage) ever reaches this arm -- a classic
    # under-project target is refused two checks above by the
    # storage-child gate, without this doctrine message. git rewrites
    # the gitfile on every submodule update, so a sealed pointer breaks
    # the next update: never sealed, the MAIN project's migration owns
    # the repair (_gp_submodules). The classification prints submodule-reg
    # and the sweep never reaches one (unnailed rows only) -- this arm
    # refuses the direct `nail <submodule-checkout>` call, the one leg
    # the doctrine was not yet extended to. The shape anchor shares the
    # worktree arm's E5 caveat: a storage whose OWN path carries a
    # .git/modules/ segment swallows its mains (self-inflicted config,
    # refused nowhere, documented at the classifier twin).
    case "$_gpn_gd" in
        *.git/modules/*)
            ui_warn "not nailing: submodule registration (git rewrites the gitfile on updates;""\
 the main project's migration owns the repair): ""\
$(printf '%s' "$_gpn_gd" | tr -d '\000-\037\177')"
            return 1
            ;;
    esac
    _gp_storage_sane "$_gpn_stor" || {
        ui_warn "not nailing: storage failed the use-time sanity check""\
 (non-absolute, bare /, dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?): ""\
$(printf '%s' "$_gpn_stor" | tr -d '\000-\037\177')"
        return 1
    }
    [ -L "$_gpn_gd" ] && {
        ui_warn "not nailing: gitdir is a symlink: $(printf '%s' "$_gpn_gd" | tr -d '\000-\037\177')"
        return 1
    }
    [ "$(stat -c '%U' "$_gpn_gd" 2>/dev/null)" = "$(_gp_devuser)" ] || {
        ui_warn "not nailing: gitdir not dev-owned: $(printf '%s' "$_gpn_gd" | tr -d '\000-\037\177')"
        return 1
    }
    chattr +i "$_gpn_p/.git" 2>/dev/null || {
        ui_warn "chattr +i failed on $_gpn_p_show/.git (fstype?) -- pointer stays unnailed"
        return 1
    }
    _gp_has_i "$_gpn_p/.git" || {
        ui_warn "lsattr does not show i on $_gpn_p_show/.git -- pointer stays unnailed"
        return 1
    }
    return 0
}

# _gp_revert_one <proj>: chattr -i, pointer out, gitdir back, repair.
# Kit-owned layouts only: a pointer whose target is a storage CHILD
# (never the bare storage root — #754 a A3: `gitdir: <storage>` would
# otherwise mv the WHOLE storage into the project), is not a worktree
# REGISTRATION (#754 a B4: `<stor>/<name>.git/worktrees/<id>` is the
# registration dir of a linked worktree — moving it breaks the
# worktree; the MAIN project's revert repairs its worktrees itself),
# is not a submodule REGISTRATION (#853 doctrine, #971 a B1: git
# rewrites the gitfile on submodule updates — the MAIN project's
# revert re-points the module gitfiles back), and is dev-owned
# (#754 a A6: parity with the nail gate — an agent-planted
# <stor>/evil.git must never be root-mv'd into a project). Storage
# sanity re-checked at use time (#754 a A5).
_gp_revert_one() {
    _gpr_p=$1
    # Display twin (issue #1012 f AF4, g AG1, the #846 idiom): ALL
    # render rows — pre-gate and post-gate — render the CLI-typed
    # operand STRIPPED; the raw value stays the gates' operand below.
    _gpr_p_show="$(printf '%s' "$_gpr_p" | tr -d '\000-\037\177')"
    case "$_gpr_p" in
        /*) ;;
        *)
            ui_error "not an absolute path: $_gpr_p_show"
            return 1
            ;;
    esac
    # FULL-path form gate (#754 a A4 — the `x/..` shape). rc 3 is
    # the bare-"/" refusal (#793): a lone slash must not reach the
    # pointer probes below.
    _gpr_pf_rc=0
    _gp_pform_ok "$_gpr_p" || _gpr_pf_rc=$?
    case "$_gpr_pf_rc" in
        0) ;;
        3)
            ui_error "project path refused (the whole filesystem is out of scope): $_gpr_p_show"
            return 1
            ;;
        *)
            ui_error "malformed project path (dot, empty segment, whitespace, or glob): $_gpr_p_show"
            return 1
            ;;
    esac
    [ -f "$_gpr_p/.git" ] || {
        ui_detail "skip: no pointer file: $_gpr_p_show"
        return 0
    }
    [ -L "$_gpr_p/.git" ] && {
        ui_detail "skip: .git is a symlink (not ours): $_gpr_p_show"
        return 0
    }
    # S3 sweep (L5 re-check, #856): the gates above are stale at open
    # time — a pointer name swapped to a FIFO in the window would hang
    # the blocking sed below (no writer) and with it the whole root
    # pass; the regular-file re-check skips the raced project instead.
    [ -f "$_gpr_p/.git" ] || {
        ui_detail "skip: pointer swapped mid-pass (no longer a regular file): $_gpr_p_show"
        return 0
    }
    _gpr_tgt=$(sed -n 's/^gitdir: //p' "$_gpr_p/.git" 2>/dev/null | head -n 1)
    # Display twin (issue #1012 g AG1, the #846 idiom): the recovery/
    # failure rows render the pointer target STRIPPED; the raw value
    # stays the mv/rm operands below.
    _gpr_tgt_show="$(printf '%s' "$_gpr_tgt" | tr -d '\000-\037\177')"
    case "$_gpr_tgt" in
        /*) ;;
        *)
            ui_detail "skip: pointer target malformed (not ours): $_gpr_p_show"
            return 0
            ;;
    esac
    _gpr_stor_rc=0
    _gpr_stor=$(_gp_storage) || _gpr_stor_rc=$?
    _gpr_ours=1
    if [ "$_gpr_stor_rc" -eq 0 ]; then
        case "$_gpr_tgt" in
            "$_gpr_stor"/*) _gpr_ours=0 ;;
        esac
    fi
    if [ "$_gpr_ours" -ne 0 ]; then
        ui_detail "skip: pointer target outside storage (not ours): $_gpr_p_show"
        return 0
    fi
    # B4/D7: worktree registrations are reverted by their MAIN
    # project's repair leg, never moved themselves — the pattern
    # anchors on the .git/worktrees/ SHAPE so a storage path that
    # itself contains a "worktrees" component cannot swallow main
    # gitdirs.
    case "$_gpr_tgt" in
        *.git/worktrees/*)
            ui_detail "skip: worktree registration (never moved itself): $_gpr_p_show"
            return 0
            ;;
    esac
    # #853 doctrine twin (#971 a B1): a migrated SUBMODULE registration
    # is never MOVED itself — git rewrites the gitfile on every
    # submodule update, and the MAIN project's revert owns the repair
    # (_gp_submodules re-points the module gitfiles back). The
    # classification prints submodule-reg and the sweep never reaches
    # one (nailed/unnailed rows only) — this arm refuses the direct
    # `revert <submodule-checkout>` call, the one leg the doctrine was
    # missing: moving the module gitdir out of the storage strands the
    # main project's entry (the mixed state #853 exists to prevent).
    # The shape anchor shares the worktree arm's E5 caveat: a storage
    # whose OWN path carries a .git/modules/ segment swallows its mains
    # (self-inflicted config, refused nowhere, documented at the
    # classifier twin — anchor-free like the nail twin, #971 b F1).
    case "$_gpr_tgt" in
        *.git/modules/*)
            ui_detail "skip: submodule registration (never moved itself): $_gpr_p_show"
            return 0
            ;;
    esac
    # A5: use-time storage sanity.
    _gp_storage_sane "$_gpr_stor" || {
        ui_error "storage failed the use-time sanity check (non-absolute, bare /,""\
 dot-dot, dot segment, doubled slash, whitespace, glob, or symlinked?) — not reverting: ""\
$(printf '%s' "$_gpr_stor" | tr -d '\000-\037\177')"
        return 1
    }
    [ -d "$_gpr_tgt" ] || {
        ui_error "pointer target missing: $_gpr_tgt_show"
        return 1
    }
    [ -L "$_gpr_tgt" ] && {
        ui_error "pointer target is a symlink: $_gpr_tgt_show"
        return 1
    }
    # A6: ownership parity with the nail gate.
    [ "$(stat -c '%U' "$_gpr_tgt" 2>/dev/null)" = "$(_gp_devuser)" ] || {
        ui_detail "skip: gitdir not dev-owned (not ours): $_gpr_p_show"
        return 0
    }

    # C3: a failed chattr -i is named HERE — the manual recovery this
    # path demands starts with exactly this step.
    chattr -i "$_gpr_p/.git" 2>/dev/null ||
        ui_warn "chattr -i failed on $_gpr_p_show/.git — an immutable pointer blocks the removal below"
    # #818 a G4, the _gp_rollback/_gp_unnest/D8-migrate template: a
    # DIRECTORY planted at the .git name in the rm→mv window makes mv
    # move the gitdir INSIDE the plant with rc 0 — the trailing
    # status verify caught that only as a generic warn. A non-symlink
    # directory at the .git name is never legit project data here
    # (this run's own gate proved the pointer shape before the nail;
    # the one theoretical exception — a racing developer git init —
    # nested silently under the pre-fix behavior, strictly worse).
    if [ -d "$_gpr_p/.git" ] && [ ! -L "$_gpr_p/.git" ]; then
        rm -rf "$_gpr_p/.git" || {
            ui_error "revert: cannot remove the planted directory at $_gpr_p_show/.git"
            ui_error "(manual recovery: sudo chattr -i $_gpr_p_show/.git, rm -rf $_gpr_p_show/.git,"
            ui_error " mv $_gpr_tgt_show $_gpr_p_show/.git)"
            return 1
        }
    fi
    rm -f "$_gpr_p/.git" || true
    mv "$_gpr_tgt" "$_gpr_p/.git" || {
        # #820 G8 sibling, re-keyed by #833 b E1+E2: the SOURCE
        # ($_gpr_tgt) decides — intact means the destination name
        # holds only a disposable partial (cleared, rc-checked per
        # #833 b E4) and the manual hint stays executable; damaged or
        # missing means the moved-back copy may be the ONLY complete
        # one — kept, and no hint sends the operator into the
        # occupied name (#833 b E2). A non-link FILE is a window plant
        # kept as evidence; never a link (L5 pairing).
        if [ -e "${_gpr_tgt:?}/HEAD" ] && [ -d "${_gpr_tgt:?}/objects" ]; then
            _gpr_rmok=0
            if [ -d "${_gpr_p:?}/.git" ] && [ ! -L "${_gpr_p:?}/.git" ]; then
                # #833 c H2: the rm verdict is captured apart from the
                # message lines — a failing ui_error must not print the
                # could-not line after a successful removal.
                rm -rf "${_gpr_p:?}/.git" || _gpr_rmok=1
                if [ "$_gpr_rmok" -eq 0 ]; then
                    ui_error "removed the failed move-back's partial (the storage"
                    ui_error "entry $_gpr_tgt_show is intact and authoritative)"
                    ui_error "revert incomplete: the gitdir is stranded in the storage — move it back manually:" # #833 c H1
                    ui_error "mv $_gpr_tgt_show -> $_gpr_p_show/.git (sudo chattr -i $_gpr_p_show/.git first, if a pointer re-appeared)"
                else
                    ui_error "could not remove the failed move-back's partial: $_gpr_p_show/.git"
                    ui_error "(sudo chattr -i inside it if rm resists, remove it, then mv $_gpr_tgt_show back)"
                fi
            elif [ -e "${_gpr_p:?}/.git" ] && [ ! -L "${_gpr_p:?}/.git" ]; then
                ui_error "the failed move-back left a window-planted entry at $_gpr_p_show/.git — kept as evidence;"
                ui_error "remove it after inspecting (sudo chattr -i on it if rm resists), then mv $_gpr_tgt_show back manually"
            else
                ui_error "mv back failed: $_gpr_tgt_show -> ""\
$_gpr_p_show/.git (manual recovery: sudo chattr -i $_gpr_p_show/.git, then mv;"
                ui_error "if a symlink occupies the name, remove the link first)"
            fi
        elif [ -e "${_gpr_p:?}/.git" ] && [ ! -L "${_gpr_p:?}/.git" ]; then
            ui_error "mv back failed: $_gpr_p_show/.git kept in place — it may be the only complete copy"
            ui_error "the storage entry $_gpr_tgt_show may be half-removed (inspect both sides)"
        else
            ui_error "mv back failed: $_gpr_tgt_show could not be moved back and no usable copy is at $_gpr_p_show/.git"
        fi
        return 1
    }
    # #818 a G4, the post-move shape check: the gitdir's HEAD must sit
    # DIRECTLY under the moved-back .git — a plant surviving the
    # pre-clear (immutable bit, chmod-gated removal) leaves the gitdir
    # NESTED one level deep while mv exits 0. The existing trailing
    # status verify stays (it checks the working tree, not the shape).
    if [ ! -d "$_gpr_p/.git" ] || [ -L "$_gpr_p/.git" ] || [ ! -e "$_gpr_p/.git/HEAD" ]; then
        ui_error "revert verify: $_gpr_p_show/.git is not the moved-back gitdir —"
        ui_error "a planted directory may hold it one level deep (inspect: $_gpr_p_show/.git)"
        return 1
    fi
    _gp_perm_walk "$_gpr_p/.git" d g+rwxs
    _gp_perm_walk "$_gpr_p/.git" f g+rw
    # worktree pointers still point into the (now moved-away) storage
    # (dev-dropped git per #754 a A2). Line-fed per #820 G7 — see the
    # migrate twin for the word-split mechanism.
    _gpr_wts=$(_gp_worktrees "$_gpr_p/.git")
    if [ -n "$_gpr_wts" ]; then
        while IFS= read -r _gpr_wt; do
            [ -n "$_gpr_wt" ] || continue
            _gp_devgit -c safe.directory='*' -c core.fsmonitor=false \
                -c core.hooksPath=/dev/null --git-dir="$_gpr_p/.git" \
                worktree repair "$_gpr_wt" >/dev/null 2>&1 ||
                ui_warn "worktree repair failed for ""\
$(printf '%s' "$_gpr_wt" | tr -d '\000-\037\177') -- check: git --git-dir=$_gpr_p_show/.git worktree list"
        done <<GPR_WTS
$_gpr_wts
GPR_WTS
    fi
    # #853 twin: the migration re-pointed submodule gitfiles at the
    # storage entry — they follow the gitdir back or the reverted
    # classic tree carries dangling module pointers (git status dies
    # on them just like the migration's verify did).
    if ! _gp_submodules "$_gpr_p" "$_gpr_tgt" "$_gpr_p/.git"; then
        ui_error "submodule pointer revert incomplete for $_gpr_p_show — see above"
        return 1
    fi
    # revert verify: .git is a DIRECTORY again — plain status check
    _gp_devgit -c safe.directory="$_gpr_p" -c core.fsmonitor=false \
        -c core.hooksPath=/dev/null -C "$_gpr_p" status --porcelain >/dev/null 2>&1 || {
        ui_warn "verify after revert failed for $_gpr_p_show -- check manually"
        return 1
    }
    ui_detail "reverted: $_gpr_p_show"
    _gp_reverted=1
    return 0
}

# _gp_projects: enumerate the .git entries under the conf roots and
# classify each project. Echo lines: "<state> <path>" with state in
#   classic          real .git directory (the unprotected layout)
#   nailed           pointer into OUR storage, chattr i present
#   unnailed         pointer into OUR storage, no i (degraded)
#   foreign-pointer  pointer somewhere else (not managed)
#   worktree-reg     a worktree registration — either a .git DIR
#                    without HEAD+objects, or (since the #754 b
#                    classification) a pointer FILE targeting
#                    <something>.git/worktrees/<id>; never actionable
#                    (the main project owns repair and nail decisions)
#                    (and, since the #856 re-checks, a pointer name
#                    swapped mid-enumeration — review a A5: the raced
#                    row is never actionable either and re-classifies
#                    on the next pass)
#   submodule-reg    a checked-out submodule's worktree side (#853):
#                    a pointer FILE targeting
#                    <something>.git/modules/<name>; never actionable
#                    for the same D1 reason — the main project's
#                    migration repairs it (_gp_submodules)
# Every conf line runs the reader gate first (the files.md root-op
# contract); refused lines say why and authorize nothing.
# Optional argument <ref-file> (#764 topic 4): when given, every
# pointer whose target lies INSIDE the storage appends the storage
# CHILD it keeps alive (one name per line) — mains and worktree
# registrations alike, because a surviving worktree still uses the
# common gitdir after its main checkout is gone. The orphan pass
# (_gp_orphan_rows) diffs that list against the storage's children.
# The comparison is LEXICAL on the target as written (leading slashes
# collapsed): kit-written and git-repaired pointers are canonical, and
# an unusual spelling can only ever produce an INFO row, never a root
# operation.
# rc contract (#775 a S1): 0 = enumerated (rows on stdout); 1 = absent
# projects.conf — nothing to classify, benign by design since #704;
# 2 = REFUSED (python3 missing or broken, staging mktemp failed, the
# NUL reader failed) — a loud failure whose stdout stays empty, and
# every sweep caller MUST treat it as failure: never a success banner,
# never a config drop over an unenumerated tree (the #754 a B2
# honesty gate counts pointers through this enumeration — a refused
# run reads as zero and must not authorize `off`'s drop).
_gp_projects() {
    _gpp_ref="${1:-}"
    _gpp_conf=$(_gp_conf_path)
    [ -f "$_gpp_conf" ] || return 1
    _gpp_stor_rc=0
    _gpp_stor=$(_gp_storage) || _gpp_stor_rc=$?
    # A8 (#756): NUL-delivered enumeration. The former
    # `find -print | while read` split a .git under a newline-bearing
    # path into garbage rows — and a fragment could name a real
    # classic repo one level up: an unintended MIGRATION, a root op
    # that SUCCEEDS instead of failing loud. The find output is staged
    # NUL-separated and a python3 reader hands the classifier whole
    # paths (dash's read has no -d; pure-POSIX NUL splitting does not
    # exist). A path carrying a NEWLINE is refused loud and produces
    # no row: it can never migrate (the form gate refuses whitespace)
    # and its row would corrupt the line protocol — attacker noise,
    # never a legit checkout (the _fsb_heal_git doctrine,
    # fs-baseline.sh). Other control bytes (a tab) keep flowing: their
    # rows render through _gp_rowkey/_gp_disp at REPORT time (#765
    # b F1, #756). The git-heal sweeps keep the newline idiom
    # DELIBERATELY — in their ON-sweep a split fragment usually
    # vanishes at the pointer resolver's regular-file gate (#777,
    # silently — attacker noise gets no row); when a fragment happens
    # to name an existing regular file it renders an uncounted skip
    # note ("no gitdir: line: <fragment>") — either way, never a heal
    # attempt; pre-#777 the on-sweep
    # healed attacker-planted garbage in-tree and the status twin
    # dropped the fragment's rows silently — while this enumerator's rows drive
    # migrations: the damage profiles differ, hence split idioms by
    # risk class (#775 a A5 scopes this claim). python3 missing or the reader failing refuses
    # the WHOLE enumeration: authorize nothing, say why (the
    # reader-gate doctrine) — never a silent newline downgrade.
    if ! command -v python3 >/dev/null 2>&1; then
        printf 'git-protection: python3 unavailable — cannot enumerate .git entries safely (nothing authorized)\n' >&2
        return 2
    fi
    _gpp_nul=$(mktemp) || {
        printf 'git-protection: mktemp failed (is $TMPDIR writable?) — no enumeration, nothing authorized\n' >&2
        return 2
    }
    _gpp_txt=$(mktemp) || {
        printf 'git-protection: mktemp failed (is $TMPDIR writable?) — no enumeration, nothing authorized\n' >&2
        rm -f "$_gpp_nul" || true
        return 2
    }
    while IFS= read -r _gpp_root; do
        case "$_gpp_root" in '' | '#'*) continue ;; esac
        _gpp_rk_rc=0
        _gp_root_ok "$_gpp_root" || _gpp_rk_rc=$?
        if [ "$_gpp_rk_rc" -ne 0 ]; then
            case "$_gpp_rk_rc" in
                2) _gpp_why="agent home is never a project root" ;;
                3) _gpp_why="system path is never a project root" ;;
                4) _gpp_why="developer whole home is never a project root" ;;
                5) _gpp_why="getent unusable — home exclusions unprovable" ;;
                *) _gpp_why="not an absolute root, or malformed (dot, empty segment, whitespace, or glob)" ;;
            esac
            printf 'refused-conf %s: %s\n' "$_gpp_why" "$(printf '%s' "$_gpp_root" | tr -d '\000-\037\177')" >&2
            continue
        fi
        [ -d "$_gp_root_norm" ] || continue
        # Loud on partial failure (the git-heal status twin): an
        # unreadable subtree silently loses its projects otherwise —
        # the note rides stderr, stdout is the data channel.
        find "$_gp_root_norm" -name .git \( -type d -o -type f \) -print0 >>"$_gpp_nul" 2>/dev/null ||
            printf 'git-protection: scan may be incomplete under %s (unreadable)\n' \
                "$(printf '%s' "$_gp_root_norm" | tr -d '\000-\037\177')" >&2
    done <"$_gpp_conf"
    if ! python3 -I -c '
import sys
with open(sys.argv[1], "rb") as f:
    data = f.read()
paths = data.split(b"\0")
# find -print0 NUL-terminates EVERY entry: a tail without its NUL is a
# truncated write (SIGKILL/ENOSPC mid-staging) — drop it, one missing
# row beats one row for a path that does not exist (#775 a S2).
if data and not data.endswith(b"\0"):
    paths = paths[:-1]
for path in paths:
    if not path:
        continue
    if b"\n" in path:
        esc = "".join("\\x%02x" % b for b in path)
        sys.stderr.write(
            "git-protection: refusing a .git under a newline-bearing path"
            " (skipped — rename the folder): " + esc + "\n")
        continue
    sys.stdout.buffer.write(path + b"\n")
' "$_gpp_nul" >"$_gpp_txt"; then
        printf 'git-protection: the NUL reader failed — cannot enumerate .git entries safely (nothing authorized)\n' >&2
        rm -f "$_gpp_nul" "$_gpp_txt" || true
        return 2
    fi
    rm -f "$_gpp_nul" || true
    while IFS= read -r _gpp_g; do
        _gpp_proj=$(dirname "$_gpp_g")
        if [ -f "$_gpp_g" ]; then
            # S3 sweep (L5 re-check, #856): the -type f gate above is
            # stale at open time — a pointer name swapped to a FIFO in
            # the window would hang the blocking sed below (no writer)
            # and with it the whole enumeration; the raced name
            # re-classifies as worktree-reg, exactly what the chain
            # below prints for a non-file, non-classic .git.
            # Review a A6 honesty note: the raced row also skips the
            # _gpp_ref recording leg — the orphan pass can render its
            # storage child unreferenced until the next clean pass
            # (display-only; the pre-fix delete-swap shape skipped
            # recording identically).
            if [ ! -f "$_gpp_g" ]; then
                printf 'worktree-reg %s\n' "$_gpp_proj"
                continue
            fi
            _gpp_t=$(sed -n 's/^gitdir: //p' "$_gpp_g" 2>/dev/null | head -n 1)
            # referenced storage child, for the orphan pass (#764
            # topic 4) — recorded before any classification branches.
            if [ -n "$_gpp_ref" ] && [ "$_gpp_stor_rc" -eq 0 ]; then
                case "$_gpp_t" in
                    "$_gpp_stor"/*)
                        _gpp_c="${_gpp_t#"$_gpp_stor"}"
                        while :; do
                            case "$_gpp_c" in
                                /*) _gpp_c="${_gpp_c#/}" ;;
                                *) break ;;
                            esac
                        done
                        _gpp_c=${_gpp_c%%/*}
                        if [ -n "$_gpp_c" ]; then
                            printf '%s\n' "$_gpp_c" >>"$_gpp_ref"
                        fi
                        ;;
                esac
            fi
            # Worktree registrations FIRST (#754 b D1/D3/D7): a linked
            # worktree's .git is a pointer file targeting
            # <something>.git/worktrees/<id> — migrated (under the
            # storage) or classic (under the project) alike. They are
            # NEVER actionable: the nail sweep must not seal them (a
            # sealed pointer blocks the main project's repair leg —
            # D1), revert must not move them (round a B4), and status
            # must not advise nailing them. The pattern anchors on the
            # .git/worktrees/ SHAPE — it defeats a bare "worktrees"
            # path component (D7); a storage whose OWN path ends in
            # <x>.git/worktrees still swallows its mains
            # (self-inflicted config, #754 c E5 — refused nowhere,
            # documented here).
            case "$_gpp_t" in
                *.git/worktrees/*)
                    printf 'worktree-reg %s\n' "$_gpp_proj"
                    continue
                    ;;
                # a checked-out SUBMODULE's worktree side (#853): the
                # gitfile targets <something>.git/modules/<name> —
                # classic (under the project) or migrated (under the
                # storage) alike. The D1 doctrine twin: never sealed
                # (git rewrites the gitfile on submodule updates),
                # never reverted, never adoptable — the MAIN
                # project's migration owns the repair
                # (_gp_submodules). A pointer under the storage
                # still counts as a reference (the recording above)
                # — the module keeps the entry alive. The E5 twin
                # (#854 a M3): a storage whose OWN path carries a
                # .git/modules/ segment makes every MAIN pointer
                # targeting it classify here — never actionable,
                # while off counts it — the documented self-inflicted
                # config exposure of the worktree arm above, same
                # shape, refused nowhere.
                *.git/modules/*)
                    printf 'submodule-reg %s\n' "$_gpp_proj"
                    continue
                    ;;
            esac
            _gpp_ours=1
            if [ "$_gpp_stor_rc" -eq 0 ]; then
                case "$_gpp_t" in
                    "$_gpp_stor"/*) _gpp_ours=0 ;;
                esac
            fi
            if [ "$_gpp_ours" -eq 0 ]; then
                if _gp_has_i "$_gpp_g"; then
                    printf 'nailed %s\n' "$_gpp_proj"
                else
                    printf 'unnailed %s\n' "$_gpp_proj"
                fi
            else
                printf 'foreign-pointer %s\n' "$_gpp_proj"
            fi
        elif [ -e "$_gpp_g/HEAD" ] && [ -d "$_gpp_g/objects" ]; then
            printf 'classic %s\n' "$_gpp_proj"
        else
            printf 'worktree-reg %s\n' "$_gpp_proj"
        fi
    done <"$_gpp_txt"
    rm -f "$_gpp_txt" || true
}

# _gp_q <word>: the word as a PASTE-SAFE shell word for a command the
# report prints (#765 a S3) — unquoted when it is plain (letters,
# digits and `._/+-`, not starting with a dash), single-quoted with
# every embedded quote escaped (`'\''`, the POSIX spelling) otherwise;
# rc 1, nothing printed, for a word carrying a control byte (no
# quoting makes a raw newline or escape byte safe to render in a
# report row). A printed `sudo …` line is data until a developer
# pastes it — then it is shell structure, and a project path or a
# storage entry name is agent-influenceable (group-writable trees): an
# unquoted `$(…)` or `;` in a name would run at paste time.
_gp_q() {
    case "$1" in
        *[[:cntrl:]]*) return 1 ;;
    esac
    case "$1" in
        '' | -* | *[!A-Za-z0-9._/+-]*) ;;
        *)
            printf '%s\n' "$1"
            return 0
            ;;
    esac
    _gpq_out="'"
    _gpq_rest=$1
    while :; do
        case "$_gpq_rest" in
            *"'"*)
                _gpq_out="$_gpq_out${_gpq_rest%%"'"*}'\\''"
                _gpq_rest=${_gpq_rest#*"'"}
                ;;
            *)
                _gpq_out="$_gpq_out$_gpq_rest'"
                break
                ;;
        esac
    done
    printf '%s\n' "$_gpq_out"
    return 0
}

# _gp_rows <list> <all|gaps> <adopt|on>: render the per-project
# rows for a classified list (_gp_projects output) — the ONE renderer
# behind both report surfaces: `opk git-protection status` (mode all:
# every state, worktree registrations as detail lines) and the
# `opk status` section (mode gaps: deviations only — the protected
# projects are the state row's count there, #764 topic 2). Rows print
# in the MAIN shell from the temp-file list (never inside a pipeline:
# the ui counters a summary tallies die in a subshell, conventions.md
# "Script output style"). Every actionable row names the command that
# helps in the CURRENT storage state (#764 topic 3 — the house style
# of opk status / opk doctor), selected by the third argument:
#   adopt     storage initialized: sudo opk git-protection adopt <path>
#   anything else (`on`)  no initialized storage — `adopt` refuses
#             without one, while `on` sets it up, migrates everything
#             and (since #764) replaces a GITDIR_STORAGE=none marker
# The path in a command goes through _gp_q, and a path the migration
# form gate refuses (whitespace, glob character, dot-dot or dot
# segment, doubled slash, the bare root — `_gp_pform_ok`: rc 3 for
# the bare root, rc 1 for the rest) gets NO command: `adopt` would
# refuse it, so the row names the move-or-rename instead (#765 a S3,
# #793/#798, #800 b R3). A
# no-command row whose path carries a CONTROL byte renders its key
# through _gp_disp — that byte must not reach the terminal raw (#765
# b F1); a merely whitespace-bearing path keeps its key as is (a
# UTF-8 name must not turn into question marks).
# Two or more classic rows under `adopt` add the all-at-once hint
# (`on` migrates every project in one run — the better fit there).
# _gp_rows_actionable is the callers' counter (1 when a classic or
# unnailed row rendered — the status rc); _gp_rows_classic is this
# function's own, it drives the all-at-once hint.
_gp_rows() {
    _gprl_list=$1 _gprl_mode=$2
    _gp_rows_actionable=0
    _gp_rows_classic=0
    case "$3" in
        adopt) _gprl_fix=" -- run: sudo opk git-protection adopt" ;;
        *) _gprl_fix=" -- run: sudo opk git-protection on" ;;
    esac
    while IFS=' ' read -r _gprl_state _gprl_proj; do
        [ -n "${_gprl_state:-}" ] || continue
        case "$_gprl_state" in
            classic)
                _gprl_q=""
                if _gp_pform_ok "$_gprl_proj" && _gprl_q=$(_gp_q "$_gprl_proj"); then
                    _gprl_msg="classic .git (unprotected -- the mv .git arm)$_gprl_fix"
                    [ "$3" = adopt ] && _gprl_msg="$_gprl_msg $_gprl_q"
                    ui_kv_bad "$_gprl_proj" "$_gprl_msg"
                else
                    _gprl_key=$(_gp_rowkey "$_gprl_proj")
                    ui_kv_bad "$_gprl_key" "classic .git (unprotected -- the mv .git arm) -- no command""\
 for this path"
                    ui_detail "the path fails a migration gate or cannot be pasted safely (the filesystem"
                    ui_detail "root itself, dot-dot or dot segment, whitespace, glob character, doubled"
                    ui_detail "slash or control byte) -- move or rename the folder, then adopt it"
                fi
                _gp_rows_actionable=1
                _gp_rows_classic=$((_gp_rows_classic + 1))
                ;;
            unnailed)
                _gprl_q=$(_gp_q "$_gprl_proj") || _gprl_q=""
                if [ -n "$_gprl_q" ]; then
                    ui_kv_warn "$_gprl_proj" "pointer, NOT nailed (run: sudo opk git-protection nail $_gprl_q)"
                else
                    _gprl_key=$(_gp_rowkey "$_gprl_proj")
                    ui_kv_warn "$_gprl_key" "pointer, NOT nailed -- no command for this path"
                    ui_detail "the path carries a control byte -- rename the folder, then nail it"
                fi
                _gp_rows_actionable=1
                ;;
            nailed)
                [ "$_gprl_mode" = all ] &&
                    ui_kv_ok "$(_gp_rowkey "$_gprl_proj")" "pointer + nailed"
                ;;
            foreign-pointer)
                [ "$_gprl_mode" = all ] &&
                    ui_kv "$(_gp_rowkey "$_gprl_proj")" "pointer outside storage (not managed)"
                ;;
            worktree-reg)
                [ "$_gprl_mode" = all ] &&
                    ui_detail "worktree registration: $(_gp_rowkey "$_gprl_proj")"
                ;;
            submodule-reg)
                [ "$_gprl_mode" = all ] &&
                    ui_detail "submodule registration: $(_gp_rowkey "$_gprl_proj")"
                ;;
        esac
    done <"$_gprl_list"
    if [ "$_gp_rows_classic" -ge 2 ] && [ "$3" = adopt ]; then
        ui_detail "several projects -- one run adopts them all: sudo opk git-protection on"
    fi
    return 0
}

# _gp_disp <string>: a display-safe copy of an agent-influenced name —
# every byte outside printable ASCII becomes "?" (control characters
# included: a storage entry name is agent-writable input, and a raw
# newline or escape byte in a report row would forge or corrupt rows).
# LC_ALL=C pins the class to its byte meaning across locales.
_gp_disp() {
    printf '%s' "$1" | LC_ALL=C tr -c '[:print:]' '?'
}

# _gp_rowkey <path>: the ROW-KEY form of a project path (#756, the
# #765 b F1 class): a path carrying a control byte renders through
# _gp_disp — the byte must not reach the terminal raw (it could forge
# or clear report rows); every other path keeps its key AS IS: _gp_disp
# would also turn a non-ASCII letter into "?", and a merely
# whitespace-bearing path must stay readable (#765 round c G1 — a
# space is not a control byte and keeps its exact key).
_gp_rowkey() {
    case "$1" in
        *[[:cntrl:]]*) _gp_disp "$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# _gp_orphan_rows <storage> <ref-file>: INFO rows for storage children
# no pointer targets any more (#764 topic 4 — a project removed
# without `revert`, a pilot-era leftover). Plain ui_kv/ui_detail rows,
# never counted and never actionable: an unreferenced entry is
# harmless (nothing discovers it) and the removal is the developer's
# call after inspecting it. Display-only — no root operation reads
# this list. Three safety properties, all because the storage is
# AGENT-WRITABLE (mode 3770):
#   - names are enumerated by glob, never line-split (a newline in a
#     name cannot forge a second row) and rendered through _gp_rowkey
#     (a control byte masks, a non-ASCII name stays readable — #775
#     a A4, the same key contract as project rows);
#   - the removal hint prints the path through _gp_q (plain names
#     bare, anything else single-quoted — never a raw shell
#     metacharacter a developer would paste) and never with a trailing
#     slash: `rm -rf <link>/` would follow a planted symlink and
#     delete the target's content; a name carrying a control byte gets
#     no command at all;
#   - an absent or unreadable reference list skips the pass with a
#     counted row instead of reporting every child unreferenced (a
#     caller bug must not read as N orphans).
# Scope: "unreferenced" means no pointer under the CONFIGURED roots
# targets it — a project adopted outside every conf root, or under a
# root since removed from projects.conf, still uses its entry.
_gp_orphan_rows() {
    _gpo_stor=$1 _gpo_ref=$2
    [ -d "$_gpo_stor" ] || return 0
    [ -r "$_gpo_ref" ] || {
        ui_kv_warn "git-protection" "unreferenced-entry check skipped (no readable reference list)"
        return 0
    }
    for _gpo_e in "$_gpo_stor"/* "$_gpo_stor"/.*; do
        _gpo_n=${_gpo_e##*/}
        case "$_gpo_n" in
            . | ..) continue ;;
        esac
        [ -e "$_gpo_e" ] || [ -L "$_gpo_e" ] || continue
        grep -qxF -- "$_gpo_n" "$_gpo_ref" && continue
        _gpo_kind=""
        [ -L "$_gpo_e" ] && _gpo_kind=" (a symlink)"
        ui_kv "$(_gp_rowkey "$_gpo_e")" "unreferenced storage entry$_gpo_kind -- no pointer under the""\
 configured roots targets it"
        if _gpo_q=$(_gp_q "$_gpo_e"); then
            ui_detail "inspect, then remove: sudo rm -rf $_gpo_q"
        else
            ui_detail "inspect it by hand -- the name carries a control byte, so no removal command is printed"
        fi
    done
    return 0
}

# _gp_declined_rows <key>: the declined-state row pair — ONE wording
# for both report surfaces (#765 a Q5): a counted warn plus the enable
# command. A decline is a recorded "no", and the reports count it
# exactly like "never configured": until `on` runs, the wholesale swap
# stays possible for every project. <key> is each surface's row label
# (`storage` in the command, `git-protection` in the status section).
_gp_declined_rows() {
    ui_kv_warn "$1" "declined (GITDIR_STORAGE=none) — every project keeps a classic .git (wholesale swap possible)"
    ui_detail "run: sudo opk git-protection on (the command replaces the decline marker)"
}

_git_protection_status() {
    ui_section "git-protection (pointer layout)"
    _gpst_stor_rc=0
    _gpst_stor=$(_gp_storage) || _gpst_stor_rc=$?
    # Display twin (#931): the conf/env-derived storage renders scrubbed
    # (_gp_var quote-strips only — a hand-edited GITDIR_STORAGE or a
    # GP_STORAGE override carries its bytes verbatim); the raw value
    # stays the [ -d ] operand. The on-side twin _gpon_stor_show is the
    # family's armed shape.
    _gpst_stor_show="$(printf '%s' "$_gpst_stor" | tr -d '\000-\037\177')"
    # The classic rows' fix command follows the storage state (#764
    # topic 3): `adopt` works only with an initialized storage; `on`
    # works in every other state — a declined marker included, the
    # explicit command replaces it.
    _gpst_fix=on
    case "$_gpst_stor_rc" in
        2)
            _gp_declined_rows storage
            ;;
        0)
            if _gp_enabled; then
                if [ -d "$_gpst_stor" ]; then
                    _gpst_fix=adopt
                    ui_kv "storage" "$_gpst_stor_show"
                else
                    ui_kv_warn "storage" "configured but missing: $_gpst_stor_show"
                    ui_detail "re-create it: sudo opk git-protection on"
                fi
            else
                ui_kv_warn "storage" "not configured (derived default: $_gpst_stor_show)"
                ui_detail "run: sudo opk git-protection on"
            fi
            ;;
        *)
            ui_kv_warn "storage" "not configured (default would be a sibling of the first projects.conf root)"
            ui_detail "run: sudo opk git-protection on"
            ;;
    esac
    _gpst_actionable=0
    # Temp files, not a pipeline into the loop (conventions.md
    # "Script output style": rows printed inside a pipeline's subshell
    # would bypass the tally).
    _gpst_list=$(mktemp) || {
        ui_error "mktemp failed — cannot enumerate projects"
        exit 1
    }
    _gpst_ref=$(mktemp) || {
        ui_error "mktemp failed — cannot collect pointer targets"
        rm -f "$_gpst_list" || true
        exit 1
    }
    # || true: an absent projects.conf (rc 1) means "nothing to
    # classify" — stderr (refused conf lines, scan notes) still flows.
    _gpst_prc=0
    _gp_projects "$_gpst_ref" >"$_gpst_list" || _gpst_prc=$?
    if [ "$_gpst_prc" -ge 2 ]; then
        ui_error "the project enumeration refused — no rows, no health claim (see the note above)"
        rm -f "$_gpst_ref" "$_gpst_list" || true
        exit 1
    fi
    _gp_rows "$_gpst_list" all "$_gpst_fix"
    _gpst_actionable=$_gp_rows_actionable
    [ "$_gpst_stor_rc" -eq 0 ] && _gp_orphan_rows "$_gpst_stor" "$_gpst_ref"
    rm -f "$_gpst_ref" "$_gpst_list" || true
    ui_detail "nail check: lsattr is unprivileged -- this row is cheap to re-run"
    [ "$_gpst_actionable" -eq 0 ]
}

_git_protection_on() {
    ui_section "git-protection: on (pointer layout)"
    _gpon_stor_rc=0
    _gpon_stor=$(_gp_storage) || _gpon_stor_rc=$?
    if [ "$_gpon_stor_rc" -eq 2 ]; then
        # A recorded decline never blocks the explicit command
        # (maintainer decision, #764): the marker's job is to keep
        # `opk update` from asking again — `on` IS the consent. The
        # default storage is derived past the marker; persisting it
        # below replaces the `none` line, so every later run — and
        # the status rows that say "'sudo opk git-protection on'
        # enables" — finds the feature enabled.
        _gpon_stor_rc=0
        _gpon_stor=$(_gp_storage_derive) || _gpon_stor_rc=$?
        if [ "$_gpon_stor_rc" -ne 0 ]; then
            ui_error "git-protection is declined on this host (GITDIR_STORAGE=none) and no default"
            ui_error "storage is derivable (no usable projects.conf root)"
            ui_detail "replace that line with an absolute storage path, then run: sudo opk git-protection on"
            exit 1
        fi
        ui_info "git-protection was declined on this host (GITDIR_STORAGE=none) -- this run enables it"
    fi
    if [ "$_gpon_stor_rc" -ne 0 ]; then
        ui_error "no storage path derivable — none configured, no usable projects.conf root"
        ui_detail "set one first: edit GITDIR_STORAGE in install.conf, then re-run"
        exit 1
    fi
    # Display twin (issue #1012 g AG2, h AH1, the #846 idiom): the
    # storage kv row renders the final storage path STRIPPED — armed at
    # TOP LEVEL after the rc branch, covering every surviving path (the
    # round-g placement inside the rc-2 branch left it unset on the
    # normal rc-0 path and aborted the run under the entries' set -u;
    # the round-h AH1 finding). The raw value stays the init/persist
    # operands below.
    _gpon_stor_show="$(printf '%s' "$_gpon_stor" | tr -d '\000-\037\177')"
    _gp_storage_init "$_gpon_stor" || exit 1
    _gp_persist_storage "$_gpon_stor" ||
        ui_warn "could not persist GITDIR_STORAGE (install.conf) — the heal hooks read it there"
    ui_kv "storage" "$_gpon_stor_show"
    # Temp-file list: the loop stays in the main shell (a pipeline
    # would fork it and swallow the exit codes — the temp-file-list
    # rule, conventions.md "Script output style").
    _gpon_list=$(mktemp) || {
        ui_error "mktemp failed — cannot enumerate migration targets"
        exit 1
    }
    _gpon_prc=0
    _gp_projects >"$_gpon_list" || _gpon_prc=$?
    if [ "$_gpon_prc" -ge 2 ]; then
        ui_error "the project enumeration refused — nothing migrated (see the note above)"
        rm -f "$_gpon_list" || true
        exit 1
    fi
    _gpon_failed=0
    # #779 re-application sweep: existing storage entries first, so
    # entries migrated by THIS run heal exactly once (their own
    # _gp_migrate_one heal) and adoption-era entries reach the CURRENT
    # contract. A heal that cannot hold the contract fails the pass
    # like a failed migration.
    _gp_reheal_storage "$_gpon_stor"
    if [ "${_gprs_failed:-0}" -ne 0 ]; then
        _gpon_failed=1
    fi
    while IFS=' ' read -r _gpon_state _gpon_proj; do
        [ "$_gpon_state" = classic ] || continue
        _gp_migrate_one "$_gpon_proj" yes || _gpon_failed=1
    done <"$_gpon_list"
    rm -f "$_gpon_list" || true
    # pending pointers from earlier partial runs get their nail now
    _git_protection_nail
    # Banner honesty (#996 G6): the success wording below is
    # conditional on BOTH tallies — a nail failure is warn-only by
    # design (degraded, reportable), but an UNNAILED pointer keeps the
    # replaceable-pointer arm open, and "closed" over it overclaims.
    if [ "$_gpon_failed" -eq 0 ]; then
        if [ "${_gpnl_failed:-0}" -eq 0 ]; then
            ui_success "migration complete — wholesale .git attacks (mv .git, rename-over,"
            ui_success "rm, append, hardlink) are closed for every migrated project"
        else
            ui_warn "migration complete, but $_gpnl_failed pointer(s) stayed UNNAILED (the"
            ui_warn "chattr warnings above) — the replaceable-pointer arm stays open for them:"
            ui_warn "sudo opk git-protection nail"
        fi
    else
        # #820 G9: the remediation must match what the pass CAN fix. A
        # form-refused path (whitespace, glob, dot segments — the
        # migration gate) can never clear on a re-run: the row the
        # status report renders for it names the real fix ("move or
        # rename the folder", _gp_rows). Only the remaining causes may
        # clear on a re-run.
        ui_warn "pass had failures (migration or storage reheal — see the named causes above):"
        ui_warn "a path the form gate refused needs its folder moved or renamed —"
        ui_warn "a re-run cannot fix that one; the rest may clear on a re-run:"
        ui_warn "sudo opk git-protection on"
        exit 1
    fi
    ui_detail "new clones: the git-heal post-* hooks print the adopt hint for classic trees"
    ui_detail "(needs 'opk git-heal on'; 'opk git-protection status' detects them too)"
    return 0
}

_git_protection_adopt() {
    _gpad_p=$1
    _gpad_stor_rc=0
    _gpad_stor=$(_gp_storage) || _gpad_stor_rc=$?
    # #798 S2: the declined marker names its own cause (the split's
    # reason lives at the _gp_migrate_one storage block).
    if [ "$_gpad_stor_rc" -eq 2 ]; then
        ui_error "storage declined (GITDIR_STORAGE=none) (run: sudo opk git-protection on)"
        exit 1
    fi
    if [ "$_gpad_stor_rc" -ne 0 ]; then
        ui_error "no storage configured (run: sudo opk git-protection on)"
        exit 1
    fi
    [ -d "$_gpad_stor" ] || {
        ui_error "storage missing: $(printf '%s' "$_gpad_stor" | tr -d '\000-\037\177') (run: sudo opk git-protection on)"
        exit 1
    }
    _gp_migrate_one "$_gpad_p" yes || exit 1
    return 0
}

# _gp_nail_path <proj>: nail ONE project's pointer (the `nail <path>`
# form) — reads the pointer target and runs the gated nail.
_gp_nail_path() {
    _gpnp_p=$1
    # Display twin (#931): the skip/verdict rows render the scrubbed
    # path; the raw value stays every gate's and op's operand.
    _gpnp_p_show="$(printf '%s' "$_gpnp_p" | tr -d '\000-\037\177')"
    [ -f "$_gpnp_p/.git" ] || {
        ui_detail "skip: no pointer file: $_gpnp_p_show"
        return 0
    }
    # Review a A3: a symlink-shaped pointer is never ours (the revert
    # twin refuses it at its -L gate) — sealing would run chattr on the
    # NAME while the string gates validated only the content-spelled
    # target; skip so nothing is sealed through a link.
    [ -L "$_gpnp_p/.git" ] && {
        ui_detail "skip: .git is a symlink (not ours): $_gpnp_p_show"
        return 0
    }
    # S3 sweep (L5 re-check, #856): the gate above is stale at open
    # time — a pointer name swapped to a FIFO in the window would hang
    # the blocking sed below (no writer); the regular-file re-check
    # skips the raced project instead.
    [ -f "$_gpnp_p/.git" ] || {
        ui_detail "skip: pointer swapped mid-pass (no longer a regular file): $_gpnp_p_show"
        return 0
    }
    _gpnp_t=$(sed -n 's/^gitdir: //p' "$_gpnp_p/.git" 2>/dev/null | head -n 1)
    if _gp_nail_one "$_gpnp_p" "$_gpnp_t"; then
        ui_detail "nailed: $_gpnp_p_show"
    else
        ui_detail "left unnailed: $_gpnp_p_show (see warnings above)"
        return 1
    fi
    return 0
}

_git_protection_nail() {
    _gpnl_stor_rc=0
    _gpnl_stor=$(_gp_storage) || _gpnl_stor_rc=$?
    # #798 S2: the declined marker names its own cause (the split's
    # reason lives at the _gp_migrate_one storage block).
    if [ "$_gpnl_stor_rc" -eq 2 ]; then
        ui_error "storage declined (GITDIR_STORAGE=none) (run: sudo opk git-protection on)"
        exit 1
    fi
    if [ "$_gpnl_stor_rc" -ne 0 ]; then
        ui_error "no storage configured (run: sudo opk git-protection on)"
        exit 1
    fi
    # `nail <path>`: the one project, no sweep.
    if [ $# -ge 1 ]; then
        _gp_nail_path "$1" || exit 1
        return 0
    fi
    _gpnl_list=$(mktemp) || {
        ui_error "mktemp failed — cannot enumerate nail targets"
        exit 1
    }
    # Failure tally (#996 G6): warn-only by design (a degraded,
    # reportable state — docs "Friction"), but `on` reads the counter
    # to keep its success banner honest across nail failures.
    _gpnl_failed=0
    _gpnl_prc=0
    _gp_projects >"$_gpnl_list" || _gpnl_prc=$?
    if [ "$_gpnl_prc" -ge 2 ]; then
        ui_error "the project enumeration refused — nothing nailed (see the note above)"
        rm -f "$_gpnl_list" || true
        exit 1
    fi
    while IFS=' ' read -r _gpnl_state _gpnl_proj; do
        [ "$_gpnl_state" = unnailed ] || continue
        # S3 sweep (L5 re-check, #856): the enumeration's gate is stale
        # by the time this loop reads — the widest gate-to-open window
        # in this file (the whole walk runs in between); a pointer name
        # swapped to a FIFO there would hang the blocking sed below (no
        # writer). The re-check leaves the raced project unnailed.
        [ -f "$_gpnl_proj/.git" ] || {
            ui_detail "skip: pointer swapped mid-pass (no longer a regular file): $(_gp_rowkey "$_gpnl_proj")"
            continue
        }
        _gpnl_t=$(sed -n 's/^gitdir: //p' "$_gpnl_proj/.git" 2>/dev/null | head -n 1)
        if _gp_nail_one "$_gpnl_proj" "$_gpnl_t"; then
            ui_detail "nailed: $(_gp_rowkey "$_gpnl_proj")"
        else
            _gpnl_failed=$((_gpnl_failed + 1))
            ui_detail "left unnailed: $(_gp_rowkey "$_gpnl_proj") (see warnings above)"
        fi
    done <"$_gpnl_list"
    rm -f "$_gpnl_list" || true
    return 0
}

# _gp_revert_all: every nailed/unnailed project back to classic.
# Returns (never exits): rc 1 when any revert failed. Counters for
# the `off` honesty gate (#754 a B2): _gpra_n reverted, _gpra_skip
# skipped-as-not-ours — since the #754 b classification, worktree
# registrations never reach this filter; a skip means a non-dev-owned
# or otherwise ungated target inside the storage (the A6 plant shape);
# a pointer raced away mid-pass skips the same way (review a A9).
_gp_revert_all() {
    _gpra_list=$(mktemp) || {
        ui_error "mktemp failed — cannot enumerate revert targets"
        return 1
    }
    _gpra_prc=0
    _gp_projects >"$_gpra_list" || _gpra_prc=$?
    if [ "$_gpra_prc" -ge 2 ]; then
        ui_error "the project enumeration refused — nothing reverted (see the note above)"
        rm -f "$_gpra_list" || true
        return 1
    fi
    _gpra_failed=0
    _gpra_n=0
    _gpra_skip=0
    while IFS=' ' read -r _gpra_state _gpra_proj; do
        case "$_gpra_state" in
            nailed | unnailed)
                _gp_reverted=0
                _gp_revert_one "$_gpra_proj" || _gpra_failed=1
                if [ "$_gp_reverted" = 1 ]; then
                    _gpra_n=$((_gpra_n + 1))
                else
                    _gpra_skip=$((_gpra_skip + 1))
                fi
                ;;
        esac
    done <"$_gpra_list"
    rm -f "$_gpra_list" || true
    [ "$_gpra_failed" -eq 0 ]
}

_git_protection_revert() {
    _gprv_mode=${1:-}
    case "$_gprv_mode" in
        --all | /*) ;;
        *)
            ui_error "usage: opk git-protection revert <path>|--all"
            exit 64
            ;;
    esac
    # #800 a F1: the revert flows need the storage resolvable to know
    # kit-owned pointers — refuse with the declined-cause split like
    # the other consumers instead of the false "not ours" skip (the
    # pointers' storage path is what GITDIR_STORAGE must name again).
    _gprv_stor_rc=0
    _gprv_stor=$(_gp_storage) || _gprv_stor_rc=$?
    if [ "$_gprv_stor_rc" -eq 2 ]; then
        ui_error "storage declined (GITDIR_STORAGE=none) -- fix GITDIR_STORAGE, then re-run"
        exit 1
    fi
    if [ "$_gprv_stor_rc" -ne 0 ]; then
        ui_error "no storage configured (run: sudo opk git-protection on)"
        exit 1
    fi
    case "$_gprv_mode" in
        --all)
            _gp_revert_all || exit 1
            ;;
        /*)
            _gp_revert_one "$_gprv_mode" || exit 1
            ;;
    esac
    return 0
}

_git_protection_off() {
    ui_section "git-protection: off (pointer layout)"
    # Honesty gate before anything is dropped (#754 a B2): pointers
    # whose locator this config IS must never be orphaned by a
    # success-shaped run that reverted nothing.
    _gpof_stor_rc=0
    _gpof_stor=$(_gp_storage) || _gpof_stor_rc=$?
    _gpof_list=$(mktemp) || {
        ui_error "mktemp failed — cannot enumerate pointers"
        exit 1
    }
    _gpof_prc=0
    _gp_projects >"$_gpof_list" || _gpof_prc=$?
    if [ "$_gpof_prc" -ge 2 ]; then
        ui_error "the project enumeration refused — config NOT dropped, nothing reverted (see the note above)"
        rm -f "$_gpof_list" || true
        exit 1
    fi
    # #853: submodule registrations count as pointer projects — a
    # dropped config orphans their storage targets just the same.
    # Race residual (review a A4): a pointer swapped away before or
    # during the enumeration classifies worktree-reg — outside this
    # count — so the refusal below does not fire for it. The
    # drop-over-live-pointer outcome is reachable pre- and post-wave
    # (this arm only moves the window); the storage dir survives and
    # on/adopt re-adopts.
    _gpof_ptr=$(grep -cE '^(nailed|unnailed|foreign-pointer|submodule-reg) ' "$_gpof_list" || true)
    if [ "$_gpof_stor_rc" -ne 0 ] && [ "${_gpof_ptr:-0}" -gt 0 ]; then
        ui_error "pointer projects exist ($_gpof_ptr) but the storage is not resolvable —"
        ui_error "the config is their only locator and is NOT dropped; fix GITDIR_STORAGE, then re-run"
        rm -f "$_gpof_list" || true
        exit 1
    fi
    rm -f "$_gpof_list" || true
    # Revert FIRST, drop config only on a clean, non-skipping success:
    # revert needs the storage config to recognize kit-owned pointers.
    if _gp_revert_all; then
        if [ "${_gpra_skip:-0}" -gt 0 ]; then
            # The counter collects EVERY skip class (#930 G4, #971 a B4,
            # reshaped #971 b E2/F2): not kit-owned (the A6 plant shape),
            # pointers raced or swapped away mid-pass (review a A9), and
            # a storage that turned unresolvable at use time — the
            # summary lists the possible causes and points at the
            # per-row skip lines for each row's actual outcome; it does
            # NOT claim the rows name every cause (the storage class
            # renders as "outside storage (not ours)", #971 b E2).
            ui_error "$_gpra_skip pointer project(s) were skipped — the skip lines above show"
            ui_error "each row; causes include not-kit-owned targets, mid-pass races, and a"
            ui_error "storage that turned unresolvable; config NOT dropped;"
            ui_error "inspect 'opk git-protection status', then re-run"
            exit 1
        fi
        # The success rows ride the drop's rc (#1253): the swallowed
        # drop failure (conf unwritable for the dropping context,
        # ENOSPC, read-only session) used to continue into the
        # off-complete rows while GITDIR_STORAGE stayed in
        # install.conf. The helper names each leg's cause; this arm
        # adds the consequence and the re-run path — the pointer
        # reverts above stand, the config is the only residue.
        _gp_drop_storage || {
            ui_error "the storage config is NOT dropped — GITDIR_STORAGE stays in install.conf;"
            ui_error "the pointer reverts above stand; fix the cause, then re-run: sudo opk git-protection off"
            exit 1
        }
        ui_success "git-protection off — every kit-managed project is back on the"
        ui_success "classic .git layout and the storage config is dropped"
    else
        ui_error "revert had failures — config NOT dropped (the remaining pointers"
        ui_error "need it); fix them, then re-run: sudo opk git-protection off"
        exit 1
    fi
    ui_detail "storage dir left in place (remove manually if unwanted)"
    return 0
}

git_protection_cli() {
    _gpc_cmd="${1:-}"
    # Usage validation BEFORE the sudo hop (usage errors need no
    # elevation) — the git-heal shape.
    case "$_gpc_cmd" in
        status | on | off) ;;
        adopt | nail | revert) ;;
        *)
            cat >&2 <<'EOF'
usage: opk git-protection <command> (pointer layout)
  status              per-project layout state (no root needed)
  on                  storage init + re-heal entries + migrate all + nail (root)
  adopt <path>        migrate + nail one project (root)
  nail [<path>]       nail pending pointers (root)
  revert <path>|--all walk back to the classic layout (root)
  off                 revert all + drop config (root)
EOF
            exit 64
            ;;
    esac
    shift
    # Per-subcommand arity + path-shape validation (still pre-hop).
    case "$_gpc_cmd" in
        status | on | off)
            [ $# -eq 0 ] || {
                ui_error "usage: opk git-protection $_gpc_cmd (no arguments)"
                exit 64
            }
            ;;
        adopt)
            [ $# -eq 1 ] || {
                ui_error "usage: opk git-protection adopt <path>"
                exit 64
            }
            case "$1" in
                /*) ;;
                *)
                    ui_error "adopt needs an absolute project path (got: $(printf '%s' "$1" | tr -d '\000-\037\177'))"
                    exit 64
                    ;;
            esac
            ;;
        nail)
            [ $# -le 1 ] || {
                ui_error "usage: opk git-protection nail [<path>]"
                exit 64
            }
            if [ $# -eq 1 ]; then
                case "$1" in
                    /*) ;;
                    *)
                        ui_error "nail needs an absolute project path (got: $(printf '%s' "$1" | tr -d '\000-\037\177'))"
                        exit 64
                        ;;
                esac
            fi
            ;;
        revert)
            [ $# -eq 1 ] || {
                ui_error "usage: opk git-protection revert <path>|--all"
                exit 64
            }
            case "$1" in
                --all | /*) ;;
                *)
                    ui_error "revert needs --all or an absolute project path (got: $(printf '%s' "$1" | tr -d '\000-\037\177'))"
                    exit 64
                    ;;
            esac
            ;;
    esac
    # status needs no root (lsattr is unprivileged); everything else
    # auto-elevates (the config.sh pattern) through the loop-guarded
    # re-exec.
    if [ "$_gpc_cmd" != status ] && [ "$(id -u)" -ne 0 ] &&
        [ "${GP_ALLOW_NONROOT:-}" != "1" ]; then
        # Loop guard (#479 a F24, the git-heal shape): the re-exec
        # enters bin/opk again, which dispatches back into this arm
        # -- a sudo that exits 0 without actually elevating (fake
        # or broken sudo) would exec this cycle forever. Refuse on
        # the marker the re-exec itself carries.
        if [ "${OPK_GITPROTECT_ROOT:-}" = "1" ]; then
            ui_error "git-protection: sudo did not elevate — giving up"
            exit 1
        fi
        exec sudo env OPK_GITPROTECT_ROOT=1 sh "$(_gp_libdir)/bin/opk" git-protection "$_gpc_cmd" "$@"
    fi
    # Running as root from here (or the unit-suite override).
    case "$_gpc_cmd" in
        status) _git_protection_status "$@" ;;
        on) _git_protection_on "$@" ;;
        adopt) _git_protection_adopt "$@" ;;
        nail) _git_protection_nail "$@" ;;
        revert) _git_protection_revert "$@" ;;
        off) _git_protection_off "$@" ;;
    esac
}
