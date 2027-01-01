# shellcheck shell=sh
# opencode permissions kit -- path-sane.sh
#
# Shared project-root policy — THREE leaf functions:
#   path_sane_tilde_home  PROJECT_TILDE_HOME setup (#340, the #216 sibling)
#   project_path_sane     the system-path gate (below)
#   opk_policy_root       walk-up opk.json discovery (#353 / #313 phase 4)
# project_path_sane has ONE implementation for install.sh (do_plan_phase:
# --projects validation, the standard prompt, the custom dialog) and
# config.sh (projects add/remove, handover): the function existed
# verbatim in both, kept only because sourcing config.sh itself from
# install.sh is impossible — a management script with side effects
# (arg parsing, install.conf, die). A leaf lib is not: install.sh
# already sources a dozen of them (issue #216; the earlier keep-duplication
# dispositions were PR #109 C15 and PR #211 a F32).
# opk_policy_root exists for the same reason: doctor.sh and the bin/opk
# handover-me warning must resolve the policy root through ONE shared
# site (#353: the phase-3 comment pinned "moves doctor and this warning
# at their one shared resolution site, not per-command" — a per-command
# copy would be the #216 duplication class reborn).
#
# WHY THIS IS LOAD-BEARING: project_path_sane bounds the recursive group
# baseline (chgrp -R + setfacl -R, run as root over every project root)
# — a path bug here has the maximum blast radius of anything in the kit.
# The call contract is fail-closed: a caller whose library is damaged
# must refuse every path, never allow them (see the callers' stubs).
#
# Deploy order (the chicken-and-egg from the old dispositions, evaluated
# for issue #216): a streamed install.sh has no siblings only until
# fetch_kit() returns — the COMPLETE file list is fetched before the
# first kit_source call, and the first project_path_sane call happens
# much later, deep inside the interactive phase. `opk update` from an
# older install is covered by update.sh's heal loop (ensure_local_file
# re-fetches every KIT_FILES entry missing from the fetched tree before
# lib_deploy runs). Fetch order inside the lists is cosmetic — placement
# at the head of the sh/ block is convention, not a load-bearing fix.
#
# Reads at CALL time (safe to source early): PROJECT_TILDE_HOME
# (fallback $HOME), OPENCODE_USER (fallback "opencode") and
# DEFAULT_USER (no fallback — unset leaves the whole-home arm's getent
# leg inert; the tilde leg still covers the passwd spelling) — the
# first is set by path_sane_tilde_home below (one implementation,
# issue #340), the other two by the callers long before any call.
# Returns the normalized path in _PP_NORM for the caller.
#
# POSIX sh, SOURCED by install.sh (via kit_source — aborts loud when
# missing) and config.sh (checkout copy first, deployed LIBDIR fallback
# — same rules as staged-write.sh, but with a fail-closed stub). Never
# executed directly. Deployed to
# /usr/local/lib/opencode-permissions-kit/sh/path-sane.sh.

# path_sane_tilde_home
# PROJECT_TILDE_HOME setup, ONE implementation for install.sh
# (do_plan_phase) and config.sh (issue #340, the #216 sibling: the block
# existed near-identically in both — install.sh's copy carried the
# pipefail note, config.sh's cited it). ~ in project paths must expand
# to the DEFAULT user's home, not $HOME: under sudo, $HOME is /root and
# "~/dev" would be rejected as a "/root system path" with a confusing
# error. Sets PROJECT_TILDE_HOME; project_path_sane reads it at call
# time. Call AFTER the sourcing gate (a damaged lib keeps the callers'
# HOME fallback — the gate itself stays fail-closed through its stub).
path_sane_tilde_home() {
    PROJECT_TILDE_HOME="$HOME"
    if [ "$(id -u)" = "0" ] && [ -n "${SUDO_USER:-}" ]; then
        # Health gate BEFORE the by-name exec (issue #1205, the #1120
        # family shape): only an absolute executable getent first-hit
        # resolves the home — a planted or broken getent never executes
        # and PROJECT_TILDE_HOME keeps the $HOME fallback (the stale-
        # SUDO_USER arm's inert shape). The captures carry || true:
        # install.sh/config.sh run this under set -e/pipefail, a stale
        # SUDO_USER must not abort (fix-wave review).
        _th_ge_bin="$(command -v getent 2>/dev/null || true)"
        _th_ge_ok=0
        case "$_th_ge_bin" in
            /*) [ -x "$_th_ge_bin" ] && _th_ge_ok=1 ;;
        esac
        _th=""
        if [ "$_th_ge_ok" -eq 1 ]; then
            _th="$(getent passwd "$SUDO_USER" 2>/dev/null | cut -d: -f6 || true)"
        fi
        if [ -n "$_th" ]; then PROJECT_TILDE_HOME="$_th"; fi
    fi
}

# project_path_sane <path>
# A project root must never be (or live directly under) a system path:
# the group baseline runs chgrp -R + setfacl -R over it. Allowed below
# /home/ and /var/www...; everything else system-ish is rejected. Also
# rejects relative paths, ../. traversal games, and roots that are
# themselves symlinks (issue #245 — the baseline passes no-op on a
# link while callers claim success; register the target instead),
# existing non-directories, and the kit's own read/write surfaces in
# the developer home (#965 — registering one gives the agent
# group-write over paths the kit itself trusts, up to the root-exec
# binary pickup), and the developer's WHOLE home itself (#1210 — the
# baseline would make the rc files agent-writable, a planted line
# executes as the developer on the next login shell). "~" is expanded
# to PROJECT_TILDE_HOME (the DEFAULT user's home when running under
# sudo, $HOME otherwise); the normalized path is returned in _PP_NORM
# for the caller.
project_path_sane() {
    # Strip EVERY trailing slash (#377 F1): ${1%/} removed only one, so
    # "/foo//" entered the checks as "/foo/" — not caught by the *//* arm
    # (no interior // left) and stored/displayed verbatim in _PP_NORM.
    # POSIX loop (no extglob in sh); "/" itself strips to empty and is
    # refused by the [ -n ] guard below (same rc 1 the blocklist gives).
    _pp="${1%/}"
    while [ -n "$_pp" ]; do
        case "$_pp" in
            */) _pp="${_pp%/}" ;;
            *) break ;;
        esac
    done
    [ -n "$_pp" ] || return 1
    # expand ~ / ~/... / ~name is rejected (no user lookup). Note: the ~ in
    # the pattern must be escaped (\~) or it tilde-expands and never matches.
    # ~ resolves against PROJECT_TILDE_HOME (the DEFAULT user's home when
    # running under sudo — $HOME would be /root).
    # shellcheck disable=SC2088  # tilde deliberately literal: matching ~ input
    if [ "$_pp" = "~" ]; then _pp="${PROJECT_TILDE_HOME:-$HOME}"; else case "$_pp" in
        "~/"*) _pp="${PROJECT_TILDE_HOME:-$HOME}${_pp#\~}" ;;
        "~"*) return 1 ;;
    esac fi
    _PP_NORM="$_pp"
    # Display twin (#1075 pr 2): this shared gate library renders
    # caller-passed paths in its refusal/warning rows below — the symlink,
    # file, kit-surface and whole-home rows. Control bytes and backslash are
    # refused upstream by the cntrl gate (the #670 a L2 class), so the live
    # value class reaching these rows is the C1 range (0x80-0x9F — the
    # accepted byte-strip residual recorded in conventions.md, "Render-strip
    # range (display sanitation)"; a raw 0x9B is CSI on a
    # legacy 8-bit terminal) plus the printable odd bytes. The A4 charset
    # strip (pr-01066 a A4) masks all of them to '?' and covers C1 by
    # construction (the complement of an ASCII allowlist replaces every byte
    # from 0x80 up). Consumers asserting clean-path renders see identical
    # bytes (clean paths pass the strip unchanged). Raw $_pp stays every
    # gate's operand.
    _pp_disp="$(printf '%s' "$_pp" | tr -c 'A-Za-z0-9_./-' '?')"
    case "$_pp" in
        /*) ;;
        *) return 1 ;; # relative paths are error-prone in projects.conf
    esac
    case "$_pp" in
        # Dot/empty-segment forms, complete (0.0.45c S1): the old arms
        # caught only INTERIOR dots — a trailing "/." passed and (with
        # no /var/*, /home/* catch-all in the blocklist below, by
        # design) sent the root-side recursive group baseline over /,
        # /var or every home; a leading "//" resolved outside the
        # blocklist too. Same arms as bin/opk's handover form filter.
        *..* | /./ | */./* | ./* | */. | *//*) return 1 ;; # traversal / dot / empty segments
        *[[:space:]]*) return 1 ;;                         # storage format is line-based and
            # space-free (0.0.39b C3)
        *[\*\?\[]*) return 1 ;; # glob metacharacters (#665):
            # install.sh has refused them on RAW --projects values
            # since 0.0.42f S2, but the OTHER writer route stored
            # them — measured on the pre-fix tree, config.sh
            # projects add → project_path_sane returned rc 0 with
            # the glob verbatim in _PP_NORM. One form set at the
            # writer; the belts and reader mirrors refuse/skip the
            # class too (#665 sweep).
    esac
    # Control characters or a backslash (#670 a L2, the doctor operand
    # class): such a root clobbers every reader's verdict rows (raw
    # conf-line bytes reach the terminal — status/config/update print
    # $root unsanitized) and doctor refuses it for its own walks; the
    # writer refusing closes the sanctioned registration route (a
    # hand-edited conf stays the pre-existing display residual). The
    # refusal message shows a sanitized copy (pr-00263 a F9 class).
    if printf '%s' "$_pp" | LC_ALL=C grep -q "$(printf '[[:cntrl:]]')" ||
        printf '%s' "$_pp" | LC_ALL=C grep -qF '\'; then
        # _pp_san, NOT _pps: install.sh sources this lib AND
        # install-core.sh into one shell, where _pps is the
        # ip_unprivileged_port_start reader (#670 b D1) — one global
        # namespace, adjacent assign-then-read today, silently swapped
        # values the day an interleave appears.
        _pp_san="$(printf '%s' "$_pp" | tr -c 'A-Za-z0-9_./-' '?')"
        echo "  refused: '$_pp_san' carries control characters or a backslash — not registrable as a project root" >&2
        return 1
    fi
    # A root ENTRY that is itself a symlink (issue #245): the form is
    # clean and the blocklist below never fires, but every consumer of
    # the conf would operate on the wrong object — chmod g-s and
    # setfacl -R -x dereference the operand (measured, issue #245)
    # while the find-based baseline passes visit nothing, so a link
    # root silently gets NO group baseline under the callers' success
    # lines. Refuse at the writer; the admin registers the target
    # directory instead. Before the blocklist on purpose: a link to
    # /etc is a symlink first, a system path second — and the refusal
    # carries its own reason line. [ -L ] is false for a path that does
    # not exist yet: plan-time validation of future directories passes.
    if [ -L "$_pp" ]; then
        echo "  refused: '$_pp_disp' is a symlink — project roots must be real ""\
directories (register the target directory)" >&2
        return 1
    fi
    # A root that EXISTS but is not a directory (#965, the decision edge):
    # the rc hooks make the dotfiles in the developer home the kit's own
    # write targets, and a file root registered as a project would hand
    # the agent group-write over exactly such a file — the baseline
    # (chgrp -R + setfacl -R) happily runs over a plain file. Real
    # directories only; a not-yet-existing path still passes (plan-time
    # validation of future directories, the [ -L ] note above).
    if [ -e "$_pp" ] && [ ! -d "$_pp" ]; then
        echo "  refused: '$_pp_disp' exists and is not a directory — project roots must be real directories" >&2
        return 1
    fi
    case "$_pp" in
        # /var subprefixes are enumerated, not /var/*: /var/www stays the
        # documented project-home. The named families were completed for
        # #377 (review #370 a O1): /var/backups (dpkg passwd/shadow
        # backups), /var/opt, /var/crash, /var/local and /var/lock had
        # slipped past the "everything else system-ish" claim — and
        # pr-00429 a A1 closed the remaining FHS set (/var/account,
        # /var/games, /var/run — real-dir layouts expose /var/run where
        # mainstream symlinks it to /run); pr-00429 b D2 added /var/yp
        # (the FHS NIS dir). The list is FHS-complete for
        # /var now; non-FHS distro-specific dirs (/var/empty and
        # friends) are an accepted residual — no sanctioned layout
        # registers them as project homes. The same arms ship in every
        # reader mirror (uninstall-core, update-core, config.sh
        # refresh, bin/opk handover).
        / | /bin | /bin/* | /boot | /boot/* | /dev | /dev/* | /etc | /etc/* | /home | /lib* | \
            /media | /media/* | /mnt | /mnt/* | /opt | /opt/* | /proc | /proc/* | /root | /root/* | \
            /run | /run/* | /sbin | /sbin/* | /srv | /srv/* | /sys | /sys/* | /tmp | /tmp/* | /var/tmp/* | \
            /usr | /usr/* | /var | /var/tmp | /var/account | /var/account/* | /var/backups | \
            /var/backups/* | /var/cache | /var/cache/* | /var/crash | /var/crash/* | /var/games | \
            /var/games/* | /var/lib | /var/lib/* | /var/local | /var/local/* | /var/lock | \
            /var/lock/* | /var/log | /var/log/* | /var/mail | /var/mail/* | /var/opt | \
            /var/opt/* | /var/run | /var/run/* | /var/spool | /var/spool/* | /var/yp | /var/yp/*)
            return 1
            ;;
    esac
    # The agent user's own home is never a valid project root: the group
    # baseline (chgrp/setfacl -R) would run over the very directory that
    # carries the agent's config and state (review 0.0.39a S4).
    # pr-00263 a F10: getent alongside the literal spelling — a relocated
    # agent home must refuse too (the uninstall.sh twin, opk pattern).
    # Health gate BEFORE both by-name execs of this function (issue
    # #1205, the #1120 family shape): only an absolute executable getent
    # first-hit resolves the homes below — a planted or broken getent
    # never executes and both compare legs stay inert on the empty
    # values (the literal /home and $HOME-base legs keep covering).
    _pp_ge_bin="$(command -v getent 2>/dev/null || true)"
    _pp_ge_ok=0
    case "$_pp_ge_bin" in
        /*) [ -x "$_pp_ge_bin" ] && _pp_ge_ok=1 ;;
    esac
    _pp_agent_home=""
    if [ "$_pp_ge_ok" -eq 1 ]; then
        _pp_agent_home="$(getent passwd "${OPENCODE_USER:-opencode}" 2>/dev/null | cut -d: -f6 || true)"
    fi
    if [ "$_pp" = "/home/${OPENCODE_USER:-opencode}" ] ||
        { [ -n "$_pp_agent_home" ] && [ "$_pp" = "$_pp_agent_home" ]; }; then
        return 1
    fi
    # The kit's OWN read/write surfaces in the developer home are never
    # project roots (#965, maintainer decision): registering one hands the
    # agent group-write over paths the kit itself trusts — the binary
    # pickup source (~/.opencode, root-exec at the install's version
    # probes), the TUI/theme deploy target (~/.config/opencode), the
    # OpenChamber settings (~/.config/openchamber) and the ddev registry
    # (~/.ddev). Exact match plus prefix (everything below them, e.g.
    # ~/.opencode/bin). The reader mirrors (update-core, uninstall-core,
    # config.sh refresh) skip the same set, so a hand-edited conf cannot
    # drive the root-run baseline over them either. Base: PROJECT_TILDE_HOME
    # with the $HOME fallback — the same developer home the whole-home
    # refusal below keys on (that arm's own emptiness gate keeps the
    # compare inert on an empty base; this blacklist refuses regardless —
    # the safe direction). Emptiness-gated FIRST (a prefix
    # compare over an empty base accepts everything — conventions.md,
    # "Shell security (untrusted input)", the empty-gate rule).
    _pp_th="${PROJECT_TILDE_HOME:-$HOME}"
    if [ -n "$_pp_th" ]; then
        for _pp_ks in .opencode .config/opencode .config/openchamber .ddev; do
            case "$_pp" in
                "$_pp_th/$_pp_ks" | "$_pp_th/$_pp_ks"/*)
                    echo "  refused: '$_pp_disp' covers the kit's own $_pp_ks in your home — the kit""\
 never registers its own read/write surfaces as agent-shared roots" >&2
                    return 1
                    ;;
            esac
        done
    fi
    # The developer's whole home as a root is REFUSED (#1210, maintainer
    # decision 2026-12-25): the baseline gives the agent group-write over
    # every file in it, and the shell startup files in particular are the
    # kit's own rc-hook write targets (install-core.sh's rc loop) — an
    # agent-writable .bashrc/.zshrc/.profile lets a planted line execute
    # as the developer on the next login shell. `opk handover` refuses
    # /home-top-level whole homes with the same posture ("hand over
    # subpaths") — its gate keys the literal /home children plus the
    # getent(DEFAULT_USER) twin, whose passwd-home leg rides a realpath
    # of the passwd string while the operand side is the realpath -m
    # normalization (#1214, #1290 a M1); the update/uninstall/config.sh
    # readers skip a legacy conf row loud instead of re-baselining it.
    # Four spellings, exact match only:
    # $_pp_th (PROJECT_TILDE_HOME, the tilde-expansion base with the
    # $HOME fallback — assigned for the kit-surface loop above) and the
    # getent-resolved DEFAULT_USER home (the pr-00263 a F10 twin idiom —
    # a relocated developer home refuses too). Subdirectories stay
    # registrable (~/dev and friends); the #965/#1166 warning rows are
    # retired — the whole home never reaches the baseline now, so the
    # pickup-source-gate consequence note lives in the gates themselves.
    _pp_dev_home_getent=""
    if [ -n "${DEFAULT_USER:-}" ] && [ "$_pp_ge_ok" -eq 1 ]; then
        _pp_dev_home_getent="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
    fi
    # Resolved-path leg (round a A1, semantics corrected round b B3): an
    # ALIAS spelling of the whole home — the target of a symlinked home
    # entry — is a real directory the lexical compares above never see.
    # realpath resolves the registered path and both home spellings
    # through symlinked ancestors alike, so /data/homes/dev and the
    # passwd /home/dev collapse to one string and the resolved match
    # refuses. Inert paths: a missing operand whose PARENT exists still
    # RESOLVES (GNU realpath succeeds with only the final component
    # missing — plan-time validation of future directories rides a
    # non-match, not an empty leg), while a realpath failure (missing
    # parent, ELOOP, absent binary) empties the leg via the || true
    # degrade — the lexical legs above still cover the passwd spellings
    # either way. Degrade direction: empty leg, never a raw spelling
    # (handover-core's fallback keeps the operand — a different contract,
    # cited for provenance only). Bind-mount aliases stay invisible to
    # realpath — recorded residual (round b B14).
    _pp_res="$(realpath "$_pp" 2>/dev/null || true)"
    _pp_th_res=""
    _pp_dev_res=""
    [ -n "$_pp_th" ] &&
        _pp_th_res="$(realpath "$_pp_th" 2>/dev/null || true)"
    [ -n "$_pp_dev_home_getent" ] &&
        _pp_dev_res="$(realpath "$_pp_dev_home_getent" 2>/dev/null || true)"
    if { [ -n "$_pp_th" ] && [ "$_pp" = "$_pp_th" ]; } ||
        { [ -n "$_pp_dev_home_getent" ] && [ "$_pp" = "$_pp_dev_home_getent" ]; } ||
        { [ -n "$_pp_res" ] && [ -n "$_pp_th_res" ] && [ "$_pp_res" = "$_pp_th_res" ]; } ||
        { [ -n "$_pp_res" ] && [ -n "$_pp_dev_res" ] && [ "$_pp_res" = "$_pp_dev_res" ]; }; then
        echo "  refused: '$_pp_disp' is your whole home — the agent would gain group-write over every file in it,\
 including .bashrc: a planted line executes as you on the next login shell — register project subdirectories" >&2
        return 1
    fi
    return 0
}

# opk_policy_root <start-dir>                                    (#353)
# Walk-up opk.json discovery, like git locates .git: from <start-dir>
# upward to /, the FIRST directory carrying an opk.json wins — the
# NEAREST policy governs (a nested project with its own opk.json
# shadows any parent's, exactly like nested git repos). The opk.json
# marker IS the project registration (#313 phase 5), so no other stop
# condition exists: no .git boundary (the policy is deliberately
# git-independent — detect works without git), no depth limit.
#
# Contract:
#   - <start-dir> must be ABSOLUTE and normalized (no "..", no trailing
#     slash beyond one, no symlinks needing resolution) — both callers
#     realpath'd before calling; the function is pure parameter
#     expansion + test, no cd, no external command.
#   - OUT-OF-CONTRACT INPUT never hangs (#357 a A1): a slash-less
#     string ("." or any relative name) cannot progress through
#     ${var%/*} — the walk refuses with rc 1 instead of looping
#     forever (the belt behind the callers' normalization; output
#     normalization stays the caller's job, a hit echoes the input
#     verbatim, #357 a A4).
#   - prints the discovered root and returns 0 when an opk.json was
#     found (start dir included — a hit at depth 0 prints <start-dir>);
#     prints nothing and returns 1 when no opk.json exists anywhere on
#     the chain (the caller keeps its start dir, the v1 strict shape).
#   - a marker is a REGULAR FILE through symlinks ([ -f ] — existence
#     and file type, NOT readability: an unreadable opk.json IS a
#     marker, discovery stops there, and the later policy read fails
#     loudly): a dangling opk.json symlink, or a symlink to a
#     directory, is NOT a marker — the walk continues to the next
#     ancestor and that ancestor's policy governs (#357 a B3:
#     deliberately; the reported root is the one whose policy was
#     read). Reading through a symlink to a regular file is accepted
#     v1 behavior at the project root; only detect's WRITER refuses
#     links.
#   - set -e safe: no bare `cmd && act` chains (a failed test would
#     abort the sourcing shell mid-walk).
opk_policy_root() {
    _opr_dir="${1%/}"
    if [ -z "$_opr_dir" ]; then _opr_dir="/"; fi
    while :; do
        if [ -f "$_opr_dir/opk.json" ]; then
            printf '%s\n' "$_opr_dir"
            return 0
        fi
        if [ "$_opr_dir" = "/" ]; then
            return 1
        fi
        _opr_prev="$_opr_dir"
        _opr_dir="${_opr_dir%/*}"
        if [ "$_opr_dir" = "$_opr_prev" ]; then
            # nothing stripped: no slash left — relative/degenerate
            # input the contract excludes. Refuse, never loop (#357 a A1)
            return 1
        fi
        if [ -z "$_opr_dir" ]; then _opr_dir="/"; fi
    done
}
