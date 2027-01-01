# shellcheck shell=sh
# opencode permissions kit -- ddev-handover.sh
#
# Shared handover for everything ddev must OWN while running as the
# opencode user. ddev chmods its target directories UNCONDITIONALLY
# (pkg/ddevapp/typo3.go: writeTypo3SettingsFile does util.Chmod(dir, 0755)
# before writing) — there is no writability check that group permissions
# could satisfy, and chmod is owner-only on Linux. So besides .ddev/ the
# app-type's settings directories must belong to the ddev user too:
#
#   .ddev/          at any depth under a registered root (a root is
#                   usually a parent folder of several projects), but
#                   NEVER inside vendor/, node_modules/, testdata/ or
#                   .git/ trees (shipped test fixtures are not projects
#                   — mirrors the hosts-scan pruning, issues #21/#29;
#                   .git additionally pruned for scan cost, issue #112)
#   settings dirs   derived from the project's .ddev/config.yaml `type:`:
#                     typo3     -> config/system, <docroot>/typo3conf,
#                                  typo3conf (covers composer v12+,
#                                  legacy v12 system/, and v11-)
#                     drupal*/backdrop -> <docroot>/sites/default
#                     magento*|maho -> app/etc (maho is the magento
#                                  fork — same layout, issue #149)
#                     modx      -> <docroot>/core/config
#   project root    the directory INODE itself (never recursive) — for
#                   typo3 projects whose TYPO3 is not yet installed
#                   (fresh clone, no vendor/): ddev's settings-path
#                   fallback then targets the APP ROOT, and its chmod
#                   needs ownership. Handed BACK to the developer once
#                   TYPO3 is detected (see ddev_handover_project_root).
#                   Root-FILE types (codeigniter, shopware6, symfony —
#                   issue #149 finding 5) permanently: their settings
#                   file lives at the project root (.env/.env.local)
#                   and ddev's generic CreateSettingsFile chmods
#                   Dir(SiteSettingsPath) = the ROOT on every run —
#                   same mechanics as the typo3 bootstrap, but with no
#                   detection switch to end it. The dev-owned flag is
#                   the durable way out (ddev_handover_project_back
#                   returns the root to the developer once flagged).
#
# Everything is best-effort (|| true) and idempotent. POSIX sh, SOURCED
# (never executed) by install.sh, update.sh and config.sh (projects add,
# refresh, handover). Callers run as root (or via sudo) — plain chown is
# fine. No logging here: the functions echo their actions, callers wrap
# them with their own log calls as needed.
#
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/ddev-handover.sh.
#
# DEV-OWNED MODE (internal/records/ddev-dev-owned-projects.md): when enabled
# (DDEV_DEV_OWNED=true or the install.conf stamp, see
# ddev_devowned_enabled), the scan also writes
# disable_settings_management: true into each project's .ddev/config.yaml.
# A FLAGGED project (repo-committed or mode-written) is dev-owned: ddev
# then never chmods/writes outside .ddev/ (early return in ddev's
# CreateSettingsFile, apptypes.go:329), so settings dirs + project root
# belong to the DEVELOPER permanently (2775/664 via the group baseline)
# and are handed BACK instead of over. Unflagged projects keep the
# handover logic below verbatim.

# ddev_devowned_enabled: true when the dev-owned mode is on — either the
# DDEV_DEV_OWNED variable (set by install.sh before its stamp exists) or
# the install.conf stamp (config.sh/update.sh/hook read it implicitly).
# OPK_INSTALL_CONF overrides the stamp path for tests.
ddev_devowned_enabled() {
    # Case-normalized (issue #823 D2): the old literal set accepted
    # true/TRUE but read a hand-edited True/YES/On OFF silently, while
    # the sibling parser of the per-project flag (ddev_devowned_flagged)
    # accepts mixed case — two readers of one boolean disagreeing. tr
    # normalization admits any casing of the enabled spellings. No warn
    # on unrecognized values: the ddev() hook probes this per `ddev
    # config` and per start/restart hint, and the scan/stamp callers
    # invoke it per root — a per-call warn would spam; an unknown
    # spelling stays OFF (ddev-managed, the documented default). The
    # status row over the same stamp key carries the identical
    # normalized set (status-core.sh _st_ddev_basic), so report and
    # mode can never disagree.
    _dve_env=$(printf '%s' "${DDEV_DEV_OWNED:-}" | tr 'A-Z' 'a-z')
    case "$_dve_env" in
        true | 1 | yes | on) return 0 ;;
    esac
    _dve_conf="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"
    [ -f "$_dve_conf" ] || return 1
    # Quote-strip like the DOCTOR_USER idiom (#790 a A1): the old
    # anchored grep failed a hand-quoted stamp at the $ anchor, so the
    # mode read OFF while the status reader (sed, stripped since #786)
    # displayed ON — two readers of one conf line disagreeing.
    # Case-normalized like the env arm above (issue #823 D2).
    _dve_stamp=$(sed -n 's/^DDEV_DEV_OWNED=//p' "$_dve_conf" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" | tr 'A-Z' 'a-z')
    case "${_dve_stamp:-}" in
        true | 1 | yes | on) return 0 ;;
    esac
    return 1
}

# ddev_devowned_flagged <project-dir>: true when the project's committed
# .ddev/config.yaml carries a top-level disable_settings_management: true
# — the per-project source of truth, regardless of the kit mode.
ddev_devowned_flagged() {
    [ -f "${1:-}/.ddev/config.yaml" ] || return 1
    # tr also strips \r: a Windows-edited config.yaml carries CRLF line
    # endings and "true\r" would miss the grep (issue #46 class of bugs).
    # Boolean spellings (#568 a D1): ddev parses config.yaml with
    # gopkg.in/yaml.v3, which resolves true/True/TRUE (and their false
    # variants) as booleans — matching only lowercase `true` silently
    # flipped a hand-edited `True` project into permanent forward
    # handover. yes/no/on/off stay OUT on purpose: yaml.v3 is YAML 1.2
    # and treats those as plain strings, so ddev does not resolve them
    # to booleans either.
    # Key spellings (issue #823 D1): a quoted key
    # ("disable_settings_management": true) and a trailing comment
    # (true # note) are YAML shapes the old line-shaped subset read
    # UNFLAGGED while ddev resolved true — the unflagged branch then
    # handed settings dirs + project root to the agent against the
    # flag's dev-owned intent. The key pattern admits both quote forms
    # around the key; the comment strip removes a trailing #[...] only
    # after whitespace, mirroring YAML's comment rule for unquoted
    # scalars. A space-before-colon key (`key :` — a valid YAML 1.2
    # mapping separator, issue #843 F3) is admitted too: the old
    # pattern read it UNFLAGGED while ddev resolved true.
    # Quoted VALUES read UNFLAGGED (#844 a S1, reversing the #568 b Z2 /
    # #823 D11 tolerance): yaml.v3 tags a quoted scalar !!str, and
    # decoding !!str into ddev's boolean field is an unmarshal-type
    # error — ddev fails that config's load outright (the same failure
    # class as the zero-space colon below), so the flag is inactive
    # either way — and the value's quote characters deliberately STAY
    # in the pipeline's result (tr strips only whitespace and \r,
    # never quotes), failing the exact-match grep while ddev's decode
    # fails. The tolerance's recorded premise ("ownership churn only")
    # was refuted by round a of pr-00844: kit=flagged while ddev=unflagged
    # drives the handback arms on root-targeting project shapes, where
    # ddev's owner-only chmod EPERMs on the 2775 dev-owned root and
    # `ddev start` aborts.
    # On single-line configs ddev can parse, the check resolves values
    # as yaml.v3 does: true/True/TRUE unquoted (a whitespace-preceded
    # trailing comment included), everything else unflagged. Four
    # line-based residuals: a zero-space colon (`key:true` — yaml.v3
    # rejects the document, an unmarshal-type failure; this reader
    # reads flagged) and duplicate keys (yaml.v3 rejects the document;
    # this reader takes the first line) — both where ddev itself fails
    # the config (#844 b S2) — a multiline-continuation value
    # (`key:` with `true` on the NEXT line: yaml.v3 folds it and
    # resolves true, this reader takes the key line only and reads
    # UNFLAGGED — pr-00868 a S4, ddev resolves true while the kit
    # reads unflagged) — and a glued value after the space-colon
    # spelling (`key :value`: yaml.v3 parses one document-level plain
    # scalar and rejects the document, this reader reads the value —
    # pr-00868 b W1, the after-colon [[:space:]]* matches zero).
    sed -n 's/^["'\'']\{0,1\}disable_settings_management["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$1/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d ' \t\r' | grep -qxE 'true|True|TRUE'
}

# _ddev_handover_show <string>: display-only scrub for every row that
# renders a find-derived or project-derived path (issue #925 D7, the
# #642 a S1 / #646 transcript-forgery class). Non-printable bytes
# degrade to one '?' per RUN and backslash runs collapse to a single
# '?': escape bytes in a planted project-dir name must not forge
# transcript lines at the root-run scan's own messages, and the
# backslash leg is the same duty one step later — a LITERAL backslash
# survives the printable-range scrub, and a raw `echo` renderer's dash
# variant interprets `\033`-style escapes, re-materializing the raw ESC
# byte at display time (bash-as-sh prints it literally; /bin/sh is dash
# on the kit's primary targets). The tr leg feeds the newline to sed
# first (0x0A is sed's record separator — the pattern classes can never
# match it in-line): translated to 0x01 it joins the non-printable run
# collapse like every other control byte (round a A1: a planted LF
# otherwise row-splits the transcript with a fully attacker-chosen
# second line). Display only — the raw value stays the
# data currency everywhere else (operands, argv, paths). Mirrors
# _ddev_migrate_show (sh/ddev-migrate.sh — printable + backslash legs
# there; the bin/ddev-migrate entry scrub carries both legs too, on the
# NUL-safe find route).
_ddev_handover_show() {
    printf '%s' "$1" | LC_ALL=C tr '\n' '\001' |
        LC_ALL=C sed -e 's/[^ -~][^ -~]*/?/g' -e 's/[\\][\\]*/?/g'
}

# ddev_devowned_flag <project-dir>: insert the top-level key into
# .ddev/config.yaml IFF the file exists and the key is absent (one line,
# idempotent — the file is committed team content, the kit adds exactly
# this key and nothing else). Insertion point (issue #28): directly below
# the head section — after corepack_enable, after type: as fallback, at
# the top of the file as last resort — never appended to the end, where
# ddev's default template carries a wall of commented examples that
# hides the change. A blank line before and after the block, never
# doubled. Caller echoes/prints. Callers: the root-run handover scan,
# and the opencode-uid ddev-as-opencode (dev-owned flag mode, issue
# #149 — best-effort there). The success row is EARNED (#994 D8): a
# post-write presence assertion re-reads the written config through
# the reader twin and warns instead of printing success when the flag
# did not persist.
ddev_devowned_flag() {
    [ -f "${1:-}/.ddev/config.yaml" ] || return 0
    # Display twin of $ddf_cfg below: the scrubbed config path for every
    # row that renders it (issue #925 D7). The clean constant tail is
    # appended OUTSIDE the scrub — scrubbing the project prefix and
    # appending "/.ddev/config.yaml" is byte-identical to scrubbing the
    # whole path.
    ddf_show="$(_ddev_handover_show "${1:-}")/.ddev/config.yaml"
    # 0.0.39g S2: the .ddev tree is agent-group-writable — a planted
    # symlink at config.yaml must never be written through by the root
    # cat-rewrite below. A linked config is user structure: skip loudly.
    if [ -L "${1:-}/.ddev/config.yaml" ]; then
        printf '%s\n' "  WARNING: $ddf_show is a symlink — dev-owned flag NOT written""\
 (links are never followed)" >&2
        return 0
    fi
    ddf_cfg="${1:-}/.ddev/config.yaml"
    # Presence gate mirrors the reader's key pattern (issue #823 D1): a
    # quoted key ("disable_settings_management":) counts as present, or
    # the awk insert below would add a SECOND top-level key — yaml.v3
    # (uniqueKeys default true) rejects duplicates outright and ddev
    # fails to read that project's config entirely. Keep this pattern in
    # sync with ddev_devowned_flagged's — including the space-before-
    # colon admission (issue #843 F3): a `key :` spelling ddev can
    # parse must count as present or the insert duplicates it. The
    # post-write presence assertion below rides the READER itself
    # (#994 D8): writer/reader pattern drift can no longer print a
    # false success — a written flag the reader does not recognize
    # warns instead.
    if grep -q '^["'\'']\{0,1\}disable_settings_management["'\'']\{0,1\}[[:space:]]*:' "$ddf_cfg" 2>/dev/null; then
        return 0
    fi
    ddf_anchor=''
    # Anchor greps admit the quoted-key shapes too (issue #843, sibling
    # sweep): a `"type":` config degraded to the top-of-file insert
    # branch before — valid YAML, cosmetic placement only, but the awk
    # anchor below must recognize what its grep selects (a grep-only
    # admission would select a line the awk `$0 ~` never matches and
    # the block would silently NOT be written at all).
    if grep -q '^["'\'']\{0,1\}corepack_enable["'\'']\{0,1\}[[:space:]]*:' "$ddf_cfg" 2>/dev/null; then
        ddf_anchor='^["'\'']*corepack_enable["'\'']*[[:space:]]*:'
    elif grep -q '^["'\'']\{0,1\}type["'\'']\{0,1\}[[:space:]]*:' "$ddf_cfg" 2>/dev/null; then
        ddf_anchor='^["'\'']*type["'\'']*[[:space:]]*:'
    fi
    # Atomic rewrite via sibling temp + mv (#568 a D6): the old
    # temp + `cat >` truncate-write could lose the TAIL of the
    # committed config.yaml on a mid-write failure (ENOSPC), and the
    # retry's grep gate above would then accept — or re-flag — the
    # TRUNCATED file, baking the loss in; an interrupt between the
    # mktemp and the cleanup stranded a runner-owned config.yaml.opk.*
    # temp in the agent-writable .ddev (root-owned in the scan callers,
    # opencode-owned in the hook — #606 a Q4). mv replaces the directory
    # entry — a partial temp never becomes the config. What each gate
    # protects (#606 a Q1/S1/S2/S4): the mktemp is O_EXCL; the awk
    # redirect's open is the one UNGUARDED act on the temp name (a
    # mktemp->awk link swap writes staged content THROUGH the link —
    # pre-existing, the accepted residual of this shape); recheck A
    # refuses a temp or cfg that is a LINK before the dress, so the
    # dress (chmod/chown dereference symlinks — root would act on an
    # agent-chosen target) never runs on a swapped name; recheck B,
    # directly before the mv, refuses links AND a cfg swapped for a
    # DIRECTORY (mv -f would move the temp INTO it and report rc 0 —
    # the #568 c U1 rule), and the mv itself replaces the entry
    # instead of writing through it. Owner, group and mode ride along
    # EXPLICITLY (the old same-inode argument no longer holds): the
    # temp is dressed to the ORIGINAL's captured values BEFORE the mv,
    # so the entry never appears with the 0600 mktemp default; as the
    # opencode uid a dev-owned original legitimately flips to opencode
    # ownership — the post-mv restore (owner needs root, the group is
    # restorable to a member) retries both and the compare discloses
    # whatever stayed changed, never silent. The temp registers with
    # _tmp_track where the caller provides it (the root-run scans;
    # bin/ddev-as-opencode carries its own registry — #606 a S3/M2).
    # 0.0.46a F1: the opencode-uid caller (ddev-as-opencode
    # --opk-devowned-flag, issue #149) can actually fail these writes —
    # a clone whose .ddev arrived 0755/0644 dev-owned is outside the
    # kit's group baseline. Stay best-effort (never fail the caller),
    # but never lie and never go silent: each failed write announces
    # itself like the symlink gates above.
    ddf_tmp=$(mktemp "${ddf_cfg}.opk.XXXXXX") || {
        printf '%s\n' "  WARNING: $(_ddev_handover_show "${1:-}")/.ddev not writable (mktemp failed) —""\
 dev-owned flag NOT written" >&2
        return 0
    }
    command -v _tmp_track >/dev/null 2>&1 && _tmp_track "$ddf_tmp"
    if awk -v opk_anchor="$ddf_anchor" '
        BEGIN {
            c1 = "# opencode permissions kit: dev-owned mode — ddev must not"
            c2 = "# chmod/write settings files outside .ddev/ (permanent 2775/664)."
        }
        # No anchor key at all: the block opens the file (issue #28).
        opk_anchor == "" && !done {
            done = 1
            print c1; print c2
            print "disable_settings_management: true"
            if ($0 !~ /^[ \t]*$/) print ""
        }
        {
            if (pending) {          # line after the anchor: block first,
                pending = 0         # then this line (blank kept single)
                print ""
                print c1; print c2
                print "disable_settings_management: true"
                if ($0 !~ /^[ \t]*$/) print ""
            } else if (!done && $0 ~ opk_anchor) {
                done = 1
                pending = 1
            }
            print
        }
        END {                       # anchor was the last line
            if (pending) {
                print ""; print c1; print c2
                print "disable_settings_management: true"
            } else if (!done && NR == 0) {
                # Zero-record config (#994 D8): an EMPTY (zero-byte)
                # config.yaml has no records, so the per-record insert
                # arms above never fire — zero bytes staged, moved over
                # the config, success row printed over a flag that was
                # never written. The block opens the file, the
                # no-anchor placement (issue #28); no records follow,
                # no trailing blank line.
                print c1; print c2
                print "disable_settings_management: true"
            }
        }
    ' "$ddf_cfg" 2>/dev/null >"$ddf_tmp"; then
        # Exec-time [ -L ] recheck A — directly before the dress (#606 a
        # S1): the chmod/chown below dereference a symlink-swapped temp,
        # and root would chmod/chown an agent-chosen target; the .ddev
        # dir is agent-writable, so the name can be swapped under us.
        if [ ! -L "$ddf_tmp" ] && [ ! -L "$ddf_cfg" ]; then
            # Capture owner, group and mode from the original BEFORE any
            # swap (#568 a D6): a failed stat (file raced away) refuses
            # the write — an undressed 0600 mktemp temp must never become
            # the committed config; a FAILED chmod refuses the swap the
            # same way (a 0600 config.yaml would lock ddev out of the
            # project). A failed chown is best-effort: legal as the
            # opencode uid on a dev-owned original — the post-mv compare
            # discloses the flip.
            ddf_stat=$(stat -c '%u:%g:%a' "$ddf_cfg" 2>/dev/null) || {
                printf '%s\n' "  WARNING: dev-owned flag write to $ddf_show failed""\
 (cannot stat the committed config — original untouched; retry:""\
 sudo opk config handover \"<project-path>\" or sudo opk update --refresh)" >&2
                rm -f "$ddf_tmp" || true
                return 0
            }
            ddf_u=${ddf_stat%%:*}
            ddf_g=${ddf_stat#*:}
            ddf_g=${ddf_g%%:*}
            ddf_mode=${ddf_stat##*:}
            if chmod "$ddf_mode" "$ddf_tmp" && chmod g+w "$ddf_tmp"; then
                chown -h "$ddf_u:$ddf_g" -- "$ddf_tmp" 2>/dev/null || true
                # Exec-time recheck B — directly before the mv (re-check
                # the operand immediately before acting): links refuse
                # (0.0.39g S2), and a DIRECTORY cfg would swallow the
                # temp with mv rc 0 — the #568 c U1 rule.
                if [ -L "$ddf_tmp" ] || [ -L "$ddf_cfg" ]; then
                    printf '%s\n' "  WARNING: $ddf_show (or its temp) changed to a symlink mid-write""\
 — dev-owned flag NOT written (links are never followed)" >&2
                elif [ -d "$ddf_cfg" ]; then
                    printf '%s\n' "  WARNING: $ddf_show changed to a directory mid-write""\
 — dev-owned flag NOT written (the swap is refused, nothing moved into it)" >&2
                elif mv -f "$ddf_tmp" "$ddf_cfg" 2>/dev/null; then
                    # Recheck C — directly before the restore acts (#606 b
                    # B1): chown/chgrp dereference a name swapped for a
                    # symlink after the mv; never act through it. The
                    # write itself landed (mv replaced the entry) — a
                    # tripped swap warns instead of the success note.
                    if [ -L "$ddf_cfg" ]; then
                        printf '%s\n' "  WARNING: $ddf_show changed to a symlink after the write""\
 — owner/group restore skipped (links are never followed)" >&2
                    else
                        # Post-mv restore (#606 a M3): the owner needs root
                        # (fails as the agent uid on a dev-owned original);
                        # the GROUP is restorable to a member — the kit's
                        # shared group keeps the developer's write in the
                        # baseline shape. The compare names exactly what
                        # stayed changed (#606 b B2): a succeeded chgrp
                        # after a failed chown must not read as a lost
                        # group.
                        # -h -- (issue #1012 b AB8, the W9/heal-index-head
                        # idiom): a link swapped into the Recheck-C window
                        # is relabeled ITSELF, never the dereferenced
                        # target; the planted option-named operand dies as
                        # an operand error. The trailing stat derefs a
                        # swapped link — compare-vs-note noise only, the
                        # race-bound residual family (the W9 disposition).
                        chown -h "$ddf_u:$ddf_g" -- "$ddf_cfg" 2>/dev/null || true
                        chgrp -h "$ddf_g" -- "$ddf_cfg" 2>/dev/null || true
                        ddf_now=$(stat -c '%u:%g' "$ddf_cfg" 2>/dev/null || printf '?')
                        ddf_nu=${ddf_now%%:*}
                        ddf_ng=${ddf_now#*:}
                        ddf_ng=${ddf_ng%%:*}
                        ddf_note=''
                        ddf_kept=''
                        [ "$ddf_nu" != "$ddf_u" ] && ddf_note='owner'
                        if [ "$ddf_ng" != "$ddf_g" ]; then
                            if [ -n "$ddf_note" ]; then
                                ddf_note='owner and group'
                            else
                                ddf_note='group'
                            fi
                        elif [ -n "$ddf_note" ]; then
                            ddf_kept=' — group kept'
                        fi
                        if [ -n "$ddf_note" ]; then
                            printf '%s\n' "  note: $ddf_show ownership changed to the running user""\
 (original $ddf_note unrestorable as this user$ddf_kept)" >&2
                        fi
                        # Post-write presence assertion (#994 D8): the
                        # success row is EARNED, never unconditional —
                        # the reader twin re-reads the written config
                        # and its verdict decides the row. The empty-
                        # config shape (flag never inserted, mv landed,
                        # success printed) is gone; every residual
                        # silent-miss shape — an anchor lost between
                        # the presence grep and the awk, a raced mv —
                        # warns loud instead, and the per-scan caller
                        # repeats the write either way.
                        if ddev_devowned_flagged "${1:-}"; then
                            printf '%s\n' "  dev-owned flag written: $ddf_show (disable_settings_management: true — commit it)"
                        else
                            printf '%s\n' "  WARNING: dev-owned flag write to $ddf_show did not persist the flag""\
 (config re-reads as unflagged; retry: sudo opk config handover \"<project-path>\" or""\
 sudo opk update --refresh)" >&2
                        fi
                    fi
                else
                    # mv failed — the ORIGINAL is untouched: the temp
                    # holds the new content and is removed below. And
                    # the retry must be the explicit command — the
                    # stamp-skipped plain `opk update` never comes back
                    # for this root (issue #112). The quoted argument is
                    # a PLACEHOLDER, never the interpolated project path
                    # (#925 D4, the #824 D4 placeholder rule; the
                    # ddev-migrate.sh manifest-field rule is the same
                    # discipline): the path is find-derived and agent-
                    # plantable in a group-writable registered root, and
                    # a quote/escape byte in it breaks the printed quotes
                    # — the pasted line then executes the planted
                    # fragment in the ROOT/sudo terminal (probe:
                    # `p"; touch <marker>; #` as a dirname, the pasted
                    # retry created the marker). The same row's scrubbed
                    # display names the project; the operator carries the
                    # path over by hand. The placeholder keeps the
                    # path-ful quoted shape, so a verbatim paste still
                    # fails loud (file not found), never the bare-form
                    # usage death the verbatim retry existed to avoid
                    # (0.0.46c C1).
                    printf '%s\n' "  WARNING: dev-owned flag write to $ddf_show failed""\
 (original untouched; retry: sudo opk config handover \"<project-path>\" or""\
 sudo opk update --refresh)" >&2
                fi
            else
                printf '%s\n' "  WARNING: dev-owned flag write to $ddf_show failed""\
 (cannot stage the mode — original untouched; retry:""\
 sudo opk config handover \"<project-path>\" or sudo opk update --refresh)" >&2
            fi
        else
            # 0.0.39h F13: the exec-time recheck tripped (the config or its
            # temp turned into a symlink mid-write) — announce the skip like
            # the entry gate above does, instead of ending silently.
            printf '%s\n' "  WARNING: $ddf_show (or its temp) changed to a symlink mid-write""\
 — dev-owned flag NOT written (links are never followed)" >&2
        fi
    else
        # awk died staging the new content (disk full?): the original
        # is untouched — the atomic swap never ran, and the old
        # truncate-write's partial-loss mode is gone with it (#568 a
        # D6). Announce, never go silent (0.0.46a F1 discipline).
        printf '%s\n' "  WARNING: dev-owned flag write to $ddf_show failed""\
 (could not stage the new content — original untouched; retry:""\
 sudo opk config handover \"<project-path>\" or sudo opk update --refresh)" >&2
    fi
    rm -f "$ddf_tmp" || true
    return 0
}

# --- scan-skip stamps (issue #112) -------------------------------------------
# A plain `opk update` used to re-run the full .ddev handover scan over
# every registered root on EVERY run — minutes on large project trees
# for trees that were already fully handed over. The stamp records that
# a complete pass ran for <root> with the CURRENT user, group, dev user,
# dev-owned mode and scan revision; a matching stamp lets the routine
# update skip the rescan. Purely an optimization, never a security
# boundary: the stamps live root-owned under
# /etc/opencode-permissions-kit/handover/ and anything doubtful (missing
# stamp, any field mismatch) falls back to the full scan. Invalidated by
# design on: user/group/dev-user re-base, dev-owned toggles,
# scan-algorithm changes (bump the rev), and new roots (no stamp yet —
# a REMOVED root's orphaned stamp is never consulted again, and projects
# add always scans + re-stamps, so re-registered roots cannot skip on a
# stale pass). The explicit paths (install, --refresh, config
# refresh / handover / projects add) always scan and re-stamp.
# OPK_HANDOVER_STAMP_DIR overrides the directory for tests.

# ddev_reshare_needed <.ddev-dir> <user>: true (0) when the tree carries
# <user>-owned entries WITHOUT group-write — the state ddev's hardcoded
# 0755/0644 modes leave behind (ACL mask capped below g+w) after runs
# that the dev-side ddev() hook did not follow (agent sessions run the
# real ddev directly; issue #94's edge case, issue #149 finding 2). Those
# entries are exactly what the heal (bin/ddev-as-opencode
# --opk-ensure-shared) fixes; dev-owned entries without g+w are the
# developer's own umask business and deliberately not reported. Heavy
# generated subtrees are pruned like the heal itself (db_snapshots is
# chmod 0777 by ddev, import dumps are transient). One capped entry is
# enough (-quit); the .ddev start dir is included in the walk. Tri-state
# rc contract: 0 = drift found, 1 = no drift — the walk ran clean, or
# the entry guards refused (nothing to walk), 2 = skipped — the scan
# could not run (unreadable subtree, vanished mid-scan, mktemp failure,
# signal-killed walk) and the cause is in $_drn_note for the caller to
# render as a counted row. The predicate prints nothing: its only
# caller is status-core's share scan, a ui context, where the counted
# row keeps a skipped scan from vanishing behind a green summary (the
# #165 class).
ddev_reshare_needed() {
    _drn_dir="${1:-}"
    _drn_user="${2:-}"
    # The out-param reset precedes the entry guards: a guard return
    # leaves a consistent state (no stale cause from a prior call
    # surviving into the caller's rc-2 render on a later call).
    _drn_hit=""
    _drn_note=""
    [ -n "$_drn_dir" ] && [ -d "$_drn_dir" ] || return 1
    [ -n "$_drn_user" ] || return 1
    _drn_err=$(mktemp) || _drn_err=""
    if [ -z "$_drn_err" ]; then
        _drn_note="group-write check skipped (mktemp failed — is \$TMPDIR writable?)"
        return 2
    fi
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_drn_err"
    fi
    # The `|| :` masks the assignment rc for the callers' set -e
    # WITHOUT touching the capture: find accumulates errors across
    # `-quit`, so a walk that hits an unreadable entry before the
    # drift match exits non-zero WITH the hit on stdout — wiping the
    # capture here would lose a real finding (the guard below keeps
    # the skip verdict for the empty result only). The side file and
    # the rc together are the failure signal: a signal-killed find
    # writes no stderr at all, so the rc is the second discriminator.
    _drn_rc=0
    _drn_hit=$(find "$_drn_dir" \
        -type d \( -name db_snapshots -o -name import-db -o -name import-files \) -prune -o \
        ! -perm -g+w -user "$_drn_user" -print -quit 2>"$_drn_err") || _drn_rc=$?
    # A real hit is never suppressed by an unrelated stderr line; the
    # skip verdict fires only over an empty (no-verdict) result.
    if { [ -s "$_drn_err" ] || [ "$_drn_rc" -ne 0 ]; } && [ -z "$_drn_hit" ]; then
        _drn_note="group-write check skipped ($(head -1 "$_drn_err" | tr -d '\000-\037\177'))"
        rm -f "$_drn_err" || true
        return 2
    fi
    rm -f "$_drn_err" || true
    [ -n "$_drn_hit" ]
}

# Bump when the scan's semantics change (new prune rules, new targets) —
# every install then re-scans once on the next update.
DDEV_HANDOVER_STAMP_REV=1

# Bump when a wave changes what fs_baseline_root APPLIES (a new heal
# arm, changed pins/modes — the .git metadata heal and the legacy
# sticky strip were such waves): a recorded-value mismatch invalidates
# the stamp, and the next plain `opk update` re-runs the baseline over
# every stamped root (issue #696 — before this rev the baseline
# re-applied only under --refresh, fresh install or a config path).
# Cosmetic fs-baseline.sh changes do NOT bump this: every bump costs
# every installed host one full recursive pass.
FS_BASELINE_STAMP_REV=1

ddev_handover_stamp_dir() {
    printf '%s\n' "${OPK_HANDOVER_STAMP_DIR:-/etc/opencode-permissions-kit/handover}"
}

# ddev_handover_stamp_valid <root> <user> <group> [dev-user]: 0 when a
# stamp for <root> matches the current scan + baseline shape. The root
# path is ALSO part of the compared content — a cksum filename collision
# must never skip a different root's scan. The dev user (the handover's
# 4th input, handback target) is part of the shape too (0.0.40a F1): a
# DEFAULT_USER re-base must invalidate, or pending handbacks would wait
# for --refresh. FS_BASELINE_STAMP_REV rides the same record (#696): a
# baseline-semantics bump invalidates like an ownership change, so the
# next plain update re-applies fs_baseline_root instead of skipping.
ddev_handover_stamp_valid() {
    dhv_root="${1:-}"
    dhv_user="${2:-}"
    dhv_group="${3:-}"
    dhv_dev="${4:-}"
    [ -n "$dhv_root" ] || return 1
    dhv_file="$(ddev_handover_stamp_dir)/$(printf '%s' "$dhv_root" | cksum | cut -d' ' -f1).stamp"
    [ -f "$dhv_file" ] || return 1
    if ddev_devowned_enabled; then dhv_mode=on; else dhv_mode=off; fi
    [ "$(cat "$dhv_file" 2>/dev/null)" = \
        "$dhv_root|$dhv_user|$dhv_group|$DDEV_HANDOVER_STAMP_REV|$dhv_mode|$dhv_dev|$FS_BASELINE_STAMP_REV" ]
}

# ddev_handover_stamp_write <root> <user> <group> [dev-user]: records a
# completed full pass. Best-effort — callers run as root (plain writes
# work); a failed write only costs one extra scan on the next update.
# The only shipped caller is ddev_handover_root itself, at the end of
# a pass whose find and every worker exited 0 (#568 a D2) — the stamp
# is the pass-completeness record, callers stopped stamping on their
# own.
ddev_handover_stamp_write() {
    dhw_root="${1:-}"
    dhw_user="${2:-}"
    dhw_group="${3:-}"
    dhw_dev="${4:-}"
    [ -n "$dhw_root" ] || return 0
    if ddev_devowned_enabled; then dhw_mode=on; else dhw_mode=off; fi
    dhw_dir="$(ddev_handover_stamp_dir)"
    mkdir -p "$dhw_dir" 2>/dev/null || return 0
    printf '%s\n' "$dhw_root|$dhw_user|$dhw_group|$DDEV_HANDOVER_STAMP_REV|$dhw_mode|$dhw_dev|$FS_BASELINE_STAMP_REV" \
        >"$dhw_dir/$(printf '%s' "$dhw_root" | cksum | cut -d' ' -f1).stamp" 2>/dev/null || true
    return 0
}

# _ddev_tree_conforms <dir> <user> <group>: cheap top-inode probe for the
# recursive handover pairs (chown -R + chmod -R g+w, issue #112): when
# the tree's top directory is already <user>:<group> WITH group-write,
# the recursive walk is skipped — the kit is the only actor that hands
# whole trees to <user>, and everything ddev later writes inside them
# stays <user>-owned. Mid-tree drift (developer-owned files inside a
# kit-owned tree, e.g. after a bypassing `git checkout` or a manual
# restore into .ddev/) is NOT seen by the probe; it stays covered by the
# explicit repair paths (--refresh, config handover, the ddev() hook's
# ready-made hint). Fails open: unreadable or unexpected stat answers
# never skip the walk.
_ddev_tree_conforms() {
    _dtc_owner=$(stat -c '%U:%G' "$1" 2>/dev/null) || return 1
    [ "$_dtc_owner" = "$2:$3" ] || return 1
    # %A layout: type + user rwx + GROUP rwx (write = position 6) + other;
    # the trailing * also admits the '+' ACL suffix. No match => full walk.
    case "$(stat -c %A "$1" 2>/dev/null)" in
        ?????w*) return 0 ;;
    esac
    return 1
}

# _ddev_docroot_sane <docroot>: containment gate for the docroot value
# parsed from the group-writable .ddev/config.yaml (0.0.39e S2). The
# value feeds root-run chown -R/chmod -R paths under the project root —
# traversal segments or an absolute path must never escape it (the same
# policy project_path_sane enforces everywhere else). Space-free is part
# of the contract: the settings-dir list is word-split by every caller.
# Fails (warns to stderr) on anything not a contained relative path.
_ddev_docroot_sane() {
    case "$1" in
        "" | ".") return 0 ;;
        /* | *..* | *[!A-Za-z0-9._/-]*)
            # The refusal row renders the REJECTED value — by
            # construction the ungated, agent-plantable bytes (round a
            # A2: the one row that fires exactly when the charset gate
            # refuses must not print them raw). Scrubbed display twin;
            # the raw value stays this function's data currency.
            _dds_show=$(_ddev_handover_show "$1")
            printf '%s\n' "  WARNING: ignoring docroot '$_dds_show' from .ddev/config.yaml — not a contained relative path" >&2
            return 1
            ;;
    esac
    return 0
}

# ddev_type_settings_dirs <project-dir>: echoes the settings dirs ddev
# chmods for the project's app type (empty for unknown types).
# Key spellings + trailing comments (issue #843 F1/F2): `"type": typo3`
# is valid YAML ddev resolves, but the old key-anchored sed read it
# EMPTY — unflagged projects never got the settings-dir handover (the
# EPERM-on-`ddev start` class this handover exists to fix). A
# whitespace-preceded trailing comment corrupted docroot
# (`public # web root` -> `public#webroot`), _ddev_docroot_sane refused
# it with a misleading "not a contained relative path" warn and the
# caller fell back to "." — settings dirs derived from the wrong
# docroot. The key pattern mirrors the flag reader's (#823 D1); the
# strip mirrors YAML's comment rule (a glued `pub#lic` is a plain
# string, stays intact, and keeps falling back via the sane check).
ddev_type_settings_dirs() {
    dts_proj="${1:-}"
    [ -n "$dts_proj" ] && [ -d "$dts_proj/.ddev" ] || return 0
    [ -f "$dts_proj/.ddev/config.yaml" ] || return 0
    dts_type=$(sed -n 's/^["'\'']\{0,1\}type["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dts_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    dts_docroot=$(sed -n 's/^["'\'']\{0,1\}docroot["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dts_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    [ -n "$dts_docroot" ] || dts_docroot="."
    _ddev_docroot_sane "$dts_docroot" || dts_docroot="."
    case "$dts_type" in
        typo3)
            echo "config/system $dts_docroot/typo3conf typo3conf"
            ;;
        drupal* | backdrop)
            echo "$dts_docroot/sites/default"
            ;;
        magento* | maho)
            echo "app/etc"
            ;;
        modx)
            echo "$dts_docroot/core/config"
            ;;
    esac
    return 0
}

# _ddev_handover_run_as <user> <cmd...>
# Runs cmd as <user> with HOME re-set (sudo's env_reset drops it; ddev
# needs HOME for its global config). Callers are root; tests override
# this after sourcing (same pattern as ddev-migrate's
# _ddev_migrate_run_as).
_ddev_handover_run_as() {
    _dhr_u="$1"
    shift
    # Health gate BEFORE the by-name resolution (issue #1278, the
    # #1205 family posture / #1120 absolute-value shape): only an
    # ABSOLUTE command -v hit feeds the [ -x ] probe; a bare name (a
    # shell function/builtin) and a relative hit (a cwd-PATH element
    # classifying against THIS process's CWD) are both non-verdicts
    # and refuse this hop fail-closed, so a cwd-planted bin/getent on
    # a hostile PATH never executes and its answer never feeds HOME.
    # The refusal row is best-effort: the production caller discards
    # output and maps the rc to its own degrade arm.
    _dhr_gbin="$(command -v getent 2>/dev/null || true)"
    _dhr_gok=0
    case "$_dhr_gbin" in
        /*) [ -x "$_dhr_gbin" ] && _dhr_gok=1 ;;
    esac
    if [ "$_dhr_gok" -eq 0 ]; then
        printf '%s\n' "ddev-handover: getent is required but not installed or not executable""\
 — the $_dhr_u home hop is refused" >&2
        return 1
    fi
    _dhr_h=$(getent passwd "$_dhr_u" 2>/dev/null | cut -d: -f6 || true)
    [ -n "$_dhr_h" ] || return 1
    # pr-309 b M2: the hop runs ddev from / — sudo preserves the caller's
    # cwd, and through ddev 1.25.5 ddev's command walk chmodded
    # .ddev/commands/** on every in-project non-root invocation
    # (issue #279), re-capping whatever project the operator stands
    # in. ddev 1.25.6 (ddev#9031/#9032) keeps group-write on command
    # files; the neutral cwd stays as cheap defense for older installs.
    # Every call through this runner is
    # cwd-independent (global config, name-addressed commands), so the
    # neutral cwd costs nothing and closes the vector for every caller.
    sudo -u "$_dhr_u" env HOME="$_dhr_h" sh -c 'cd / && exec "$@"' handover-run "$@"
}

# ddev_rootless_bindmounts <oc-user> <backend> <ddev-version> <ddev-bin>
# ddev 1.25.0-1.25.2 hard-errors on the FIRST `ddev start` against a
# rootless docker daemon without the global no-bind-mounts switch
# ("bind mounts can't be used with Docker Rootless"). Upstream fixed
# rootless bind mounts in v1.25.3, where the switch would needlessly
# force Mutagen file sync — so it is set ONLY for docker-rootless with
# an old ddev. Idempotent, best-effort. Returns 0 = switch set,
# 1 = not needed (modern ddev or non-docker backend), 2 = wanted but
# not possible (binary/version unknown or the call failed).
ddev_rootless_bindmounts() {
    drb_user="$1"
    drb_backend="$2"
    drb_ver="$3"
    drb_bin="$4"
    [ "$drb_backend" = "docker-rootless" ] || return 1
    # Absolute-value gate (issue #1205, the #1120 family shape): the
    # bin arrives from operator-influenced PATH resolution at the
    # callers — a relative value's [ -x ] consult would classify
    # against this process's CWD, so only an absolute binary feeds the
    # recheck; anything else takes the "wanted but not possible" arm.
    case "$drb_bin" in
        /*) [ -x "$drb_bin" ] || return 2 ;;
        *) return 2 ;;
    esac
    [ -n "$drb_ver" ] || return 2
    drb_old=$(awk -v v="$drb_ver" 'BEGIN{
        split(v, a, "."); split("1.25.3", b, ".")
        for (i = 1; i <= 3; i++) {
            if ((a[i] + 0) < (b[i] + 0)) { print "yes"; exit }
            if ((a[i] + 0) > (b[i] + 0)) { print "no"; exit }
        }
        print "no" }')
    [ "$drb_old" = "yes" ] || return 1
    _ddev_handover_run_as "$drb_user" "$drb_bin" config global --no-bind-mounts >/dev/null 2>&1 || return 2
    echo "  ddev global no-bind-mounts set (ddev $drb_ver on docker-rootless requires it)"
    return 0
}

# ddev_handover_project_root <project-dir> <oc-user> <group> [dev-user] [scan-root]
# Manages the project's ROOT DIRECTORY (the inode only, never its
# contents) for the TYPO3 bootstrap case and the root-file types.
#
# Why (typo3): a fresh `git clone` made by the developer with the kit's
# umask 002 + setgid parent is dev-owned mode 2775. Until TYPO3 is
# detectable (vendor/ absent), ddev's setTypo3SiteSettingsPaths fallback
# puts the settings file at the APP ROOT (pkg/ddevapp/typo3.go: "As long
# as TYPO3 is not installed ..."), and CreateSettingsFile then chmods
# Dir(SiteSettingsPath) — the project root — to 0755 (apptypes.go).
# util.Chmod skips only when Perm() == 0755 EXACTLY, so 2775 fires a real
# chmod; chmod is owner-only, the dir belongs to dev, ddev runs as the
# kit user => EPERM, and `ddev start` aborts BEFORE composer install
# could ever make the app detectable (bootstrap deadlock).
#
# Why (codeigniter/shopware6/symfony — issue #149 finding 5): their
# settings file lives at the project root (.env / .env.local,
# setCodeIgniter/setShopware6/setSymfonySiteSettingsPaths: Dir of
# SiteSettingsPath is the ROOT in the standard layout), so ddev's generic
# CreateSettingsFile chmods the ROOT on EVERY run — permanently, with no
# detection switch that would end it (unlike the typo3 bootstrap). While
# the project is UNFLAGGED the root must belong to <oc-user> 2755; the
# moment the dev-owned flag appears, ddev_handover_project_back returns
# it to the developer (2775) and ddev never chmods it again.
#
# The rule (mirrors ddev's own detection, see ddev_typo3_detected):
#   undetected  -> root belongs to <oc-user>, mode 2755: Perm() == 0755
#                  makes ddev's chmod a structural no-op (bootstrap can
#                  create the root-level settings file as owner). No ACL
#                  entry with w: any group-class write would raise the
#                  mask, Perm() would read 0775 again and ddev's next
#                  chmod would reset the mask — capping the developer
#                  anyway. Top-level file creation is therefore
#                  oc-only during bootstrap; files themselves stay
#                  group-writable.
#   detected    -> ddev targets the real settings dirs instead
#                  (config/system, typo3conf — handled above), never the
#                  root: hand the root BACK to [dev-user] with 2775 so
#                  the developer regains full top-level write access.
#                  Only roots currently owned by <oc-user> are touched.
# _ddev_heal_unsticky <proj>: strip the legacy .git-heal root sticky
# after a numeric mode set (#697 site, inverted by #702/#703). The
# handover/handback arms below normalize the project root with chmod
# 27NN — a numeric chmod REPLACES the mode, so the top-folder sticky
# the #655-era heal put on the root goes with it; the strip here is
# the migration belt for roots that still carry the bit (the arms
# cannot know the baseline registration; the fs-baseline heal's own
# strip is the primary channel, #703). The ddev skip logic is
# unaffected: Perm() masks to 0777, sticky rides along outside it.
# The anchor mirrors the heal's ancestor walk — a REAL .git dir at ANY
# depth beneath the root (find -type d -name .git, links never
# followed): the walk strips every ancestor down to each .git's
# parent, so a nested-only repo root strips too; a .git-less root, a
# worktree's .git FILE and a symlinked .git never matched the walk and
# get no strip here. Migration-reach residual (#703, the #698 a S1
# shape inverted): the #655-era DRIVER stickied registered roots
# UNCONDITIONALLY — .git-less roots included — so installed .git-less
# roots do carry a legacy bit this anchor-gated belt skips; the
# primary channel (the fs-baseline heal's unconditional root strip on
# the next baseline run) removes it. rc nonzero only when the anchor
# probe or the
# strip itself failed; callers fold it into their ok-flag like the
# chown/chmod pair above it.
_ddev_heal_unsticky() {
    _dhu_hit=$(find "$1" -type d -name .git -print -quit 2>/dev/null) || return 1
    [ -n "$_dhu_hit" ] || return 0
    chmod -t "$1" 2>/dev/null
}

ddev_handover_project_root() {
    dhq_proj="${1:-}"
    dhq_user="${2:-}"
    dhq_group="${3:-}"
    dhq_dev="${4:-}"
    dhq_scan="${5:-}"
    # Display twin of $dhq_proj: the scrubbed project path for the rows
    # below (issue #925 D7). The raw value stays the operand currency.
    dhq_show=$(_ddev_handover_show "$dhq_proj")
    [ -n "$dhq_proj" ] && [ -d "$dhq_proj" ] || return 0
    # [ -L ] gate (0.0.39g S2 class): chown/chmod/stat below dereference a
    # symlink operand — a linked project root is never handed over/back.
    [ -L "$dhq_proj" ] && return 0
    # Exec-time component re-walk (#266, #420 a A2): a parent swapped
    # since the iteration-head walk resolves this operand into an
    # out-of-tree inode and the single-inode chown/chmod below would act
    # on it — the leaf gate above cannot see that. Skip loud (the .ddev
    # pair discipline; find never printed through a link between the
    # scan root and this operand, so a symlinked component on that chain
    # can only be a swap).
    if [ -n "$dhq_scan" ] && ! _ddev_components_sane "$dhq_scan" "$dhq_proj"; then
        printf '%s\n' "  warn: skipping project-root handover for $dhq_show — a path""\
 component (parent or operand) is a symlink (swapped mid-scan?)" >&2
        return 0
    fi
    [ -f "$dhq_proj/.ddev/config.yaml" ] || return 0
    # Same reader shapes as ddev_type_settings_dirs above (issue #843
    # F1/F2): a quoted `"type":` missed the typo3 project-root branch
    # here — and the pre-843 case had no fallback arm, so NO arm
    # matched and the root was left untouched. What that miss cost
    # depends on the root's pre-state (pr-00868 b Q2): an oc-owned
    # 2755 root stayed oc-owned instead of taking the handback; a
    # dev-owned 2775 root stayed dev-owned instead of taking the
    # handover, whose miss is the documented ddev owner-only-chmod
    # EPERM. A commented `"docroot": web # note` fed corrupt docroot
    # material into the TYPO3 detection.
    dhq_type=$(sed -n 's/^["'\'']\{0,1\}type["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dhq_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    dhq_docroot=$(sed -n 's/^["'\'']\{0,1\}docroot["'\'']\{0,1\}[[:space:]]*:[[:space:]]*//p' \
        "$dhq_proj/.ddev/config.yaml" 2>/dev/null | head -1 |
        sed 's/[[:space:]]#.*//;s/^#.*//' | tr -d " \t\r\"'")
    [ -n "$dhq_docroot" ] || dhq_docroot="."
    _ddev_docroot_sane "$dhq_docroot" || dhq_docroot="."
    case "$dhq_type" in
        typo3)
            if ddev_typo3_detected "$dhq_proj" "$dhq_docroot"; then
                if [ -n "$dhq_dev" ] && [ "$(stat -c %U "$dhq_proj" 2>/dev/null)" = "$dhq_user" ]; then
                    # Single-inode pair, honest like the a F14 -R pairs
                    # (#211 b W9 — the a-wave's sweep stopped at the
                    # recursive pairs): best-effort stays, the line
                    # stops claiming success over a failed op.
                    _dhq_ok=true
                    chown "$dhq_dev:$dhq_group" "$dhq_proj" 2>/dev/null || _dhq_ok=false
                    chmod 2775 "$dhq_proj" 2>/dev/null || _dhq_ok=false
                    _ddev_heal_unsticky "$dhq_proj" || _dhq_ok=false
                    if [ "$_dhq_ok" = true ]; then
                        printf '%s\n' "  project-root handback: $dhq_show -> $dhq_dev (TYPO3 detected, ddev no longer targets the root)"
                    else
                        printf '%s\n' "  warn: project-root handback incomplete for $dhq_show""\
 (chown/chmod/sticky-strip errors — the next update rescans and heals)" >&2
                        _dhr_partial=1
                    fi
                fi
            else
                _dhq_ok=true
                chown "$dhq_user:$dhq_group" "$dhq_proj" 2>/dev/null || _dhq_ok=false
                chmod 2755 "$dhq_proj" 2>/dev/null || _dhq_ok=false
                _ddev_heal_unsticky "$dhq_proj" || _dhq_ok=false
                if [ "$_dhq_ok" = true ]; then
                    printf '%s\n' "  project-root handover: $dhq_show -> $dhq_user""\
 (TYPO3 not yet installed, bootstrap needs root ownership)"
                else
                    printf '%s\n' "  warn: project-root handover incomplete for $dhq_show""\
 (chown/chmod/sticky-strip errors — the next update rescans and heals)" >&2
                    _dhr_partial=1
                fi
            fi
            ;;
        codeigniter | shopware6 | symfony)
            # Root-file types: the root IS the permanent chmod target
            # while unflagged (see function header). 2755 for the same
            # Perm() == 0755 no-op reason as the typo3 bootstrap.
            _dhq_ok=true
            chown "$dhq_user:$dhq_group" "$dhq_proj" 2>/dev/null || _dhq_ok=false
            chmod 2755 "$dhq_proj" 2>/dev/null || _dhq_ok=false
            _ddev_heal_unsticky "$dhq_proj" || _dhq_ok=false
            if [ "$_dhq_ok" = true ]; then
                printf '%s\n' "  project-root handover: $dhq_show -> $dhq_user ($dhq_type settings"
                echo "  file lives at the root; the dev-owned flag hands it back)"
            else
                printf '%s\n' "  warn: project-root handover incomplete for $dhq_show""\
 (chown/chmod/sticky-strip errors — the next update rescans and heals)" >&2
                _dhr_partial=1
            fi
            ;;
    esac
    return 0
}

# ddev_typo3_detected <project-dir> <docroot>
# True (0) when ddev's isTypo3* detection finds an installed TYPO3 —
# mirrored from pkg/ddevapp/typo3.go: composer mode checks
# vendor/typo3/cms-core/Classes/Information/Typo3Version.php, legacy
# modes check the docroot's typo3/ folder. When NONE match, ddev's
# setTypo3SiteSettingsPaths falls back to the APP ROOT for the settings
# files — the case the project-root handover exists for.
ddev_typo3_detected() {
    dht_proj="${1:-}"
    dht_docroot="${2:-.}"
    [ -n "$dht_proj" ] || return 1
    [ -f "$dht_proj/$dht_docroot/vendor/typo3/cms-core/Classes/Information/Typo3Version.php" ] && return 0
    [ -f "$dht_proj/vendor/typo3/cms-core/Classes/Information/Typo3Version.php" ] && return 0
    [ -e "$dht_proj/$dht_docroot/typo3" ] && return 0
    return 1
}

# _ddev_components_sane <root> <operand>: exec-time component walk for
# the .ddev pair (#215, the #211 a F1 / 0.0.39h F2 class). find
# classified the operand at SCAN time; the scanned trees are
# agent-group-writable (fs-baseline deeec30 pattern, 0.0.39g S2), so a
# DIRECTORY component between <root> and <operand> can be swapped for a
# symlink inside the scan->exec window — chmod -R then dereferences the
# operand through it and root-walks an out-of-tree target, while a
# leaf-only gate passes (the leaf itself is a real directory; find
# without -L never descends a symlinked intermediate, so a static plant
# cannot even reach the scan — only a swap can). Chain-walker shape of
# _fsb_pass (fs-baseline.sh, #211 a F1) and agent_home_sane
# (staged-write.sh): re-test EVERY component below the root immediately
# before acting, string ops only (spaces survive). The root's trailing
# slashes are normalized first (#211 b W7 shape: find emits children
# WITHOUT the root's trailing slash — an unnormalized root voids the
# prefix match and with it the whole walk); a root of '/' refuses LOUD
# like _fsb_pass does (pr-00234 a W4) — a whole-filesystem handover
# scan is never legitimate, and silent degradation is not how the
# template behaves. Contract edges (pr-00234 a W4): an operand that IS
# the scan root (a .ddev-named root — no registered root is) or sits
# outside it returns 0 — there is nothing below the root to walk, and
# the caller's leaf gate covers the operand itself. Returns 1 when any
# component below the root (the leaf included — the walk's last step
# is the operand itself) is a symlink NOW; the caller skips the whole
# iteration (skip != failure, the leaf-skip semantics at the loop
# head).
_ddev_components_sane() {
    _dcs_root="$1"
    while [ "${_dcs_root%/}" != "$_dcs_root" ]; do
        _dcs_root="${_dcs_root%/}"
    done
    if [ -z "$_dcs_root" ]; then
        # '/' normalized away (pr-00234 a W4): refuse loud like
        # _fsb_pass — never walk the whole filesystem silently.
        printf '%s\n' "  warn: refusing scan root '$1' in the component walk —""\
 the whole filesystem is never a scan root" >&2
        return 1
    fi
    case "$2" in
        "$_dcs_root"/*)
            _dcs_pre="$_dcs_root"
            _dcs_rest="${2#"${_dcs_root}"/}"
            while [ -n "$_dcs_rest" ]; do
                case "$_dcs_rest" in
                    */*)
                        _dcs_pre="$_dcs_pre/${_dcs_rest%%/*}"
                        _dcs_rest="${_dcs_rest#*/}"
                        ;;
                    *)
                        _dcs_pre="$2"
                        _dcs_rest=""
                        ;;
                esac
                [ -L "$_dcs_pre" ] && return 1
            done
            ;;
    esac
    return 0
}

# _dhr_entry_one <root> <user> <group> <dev> <entry>: processes ONE
# scanned .ddev entry — verbatim the former scan-loop body (#479 a F12).
# Hoisted into a function so the xargs worker in ddev_handover_root can
# re-source this lib and drive it per entry: the operand stream between
# find and the per-entry work is NUL-separated now (the fs-baseline
# _fsb_pass / uninstall _un_revert_chown class sweep) — the former
# newline stream split a directory name containing a newline AT the
# newline and acted on the WRONG (prefix) directory: root handed the
# agent ownership of an unselected subtree (in-tree only — the leaf +
# component gates below still held). `return 0` where the loop body had
# `continue`; every gate and op is the former body, comments included.
_dhr_entry_one() {
    dhr_root="${1:-}"
    dhr_user="${2:-}"
    dhr_group="${3:-}"
    dhr_dev="${4:-}"
    dhr_d="${5:-}"
    # Display twin of $dhr_d: the scrubbed entry path for the rows below
    # (issue #925 D7). The raw value stays the operand currency.
    dhr_show=$(_ddev_handover_show "$dhr_d")
    # Partial-pass propagation (#568 a D2): every incomplete arm below
    # (and in the handover helpers, which set the same shared flag —
    # same worker process) bumps this to 1; the worker then exits
    # non-zero, xargs aggregates rc 123, and ddev_handover_root
    # refuses to write the "completed" stamp. Best-effort itself is
    # unchanged: all work still runs, skip arms still return 0.
    _dhr_partial=0
    # Consume-time leaf gate (roles split by the 0.0.45e W1 order
    # swap; wording corrected for #215 / pr-00234 a W8 — it claimed
    # to catch statically planted links at SCAN time): find's
    # `-type d` keeps planted links out of the scan output entirely
    # (find without -L never classifies a symlink as a directory) —
    # what this [ -L ] catches is a leaf SWAPPED in the
    # emit->consume window, re-tested per entry as the stream is
    # consumed. The scanned trees are agent-group-writable
    # (fs-baseline deeec30 pattern, 0.0.39g S2).
    [ -L "$dhr_d" ] && return 0
    # Exec-time component walk (#215; hoisted above the fast-path
    # probe by pr-00234 a W1): re-test EVERY component between the
    # scan root and the operand immediately before the iteration
    # acts — a parent swapped since the scan resolves the operand
    # outside the scan root, and chmod -R (which dereferences
    # operands) would root-walk the swap target. The walk MUST run
    # before the conform probe, not only before the pair: a swap
    # victim's .ddev is exactly a top inode that already conforms
    # (every previously handed-over project), and the settings
    # pairs' own gates cannot catch a relocated project root —
    # their resolved containment (0.0.42e S2 / 0.0.42f S1)
    # canonicalizes BOTH sides through the swapped parent, so the
    # victim stays "contained". A fired gate skips the WHOLE
    # iteration: the dev-owned flag write and the project handovers
    # below must not act through a swapped parent either. Skip !=
    # failure (the leaf-skip semantics above), but announced: find
    # never descends or prints through a link, so no legitimate
    # tree trips this gate — a symlinked component can only be a
    # swap. Class sweep boundary (#215): the ddev_devowned_flag
    # write's own mid-write TOCTOU (0.0.46a F8, accepted residual)
    # stays out of this gate's scope. Ceiling is caller-dependent
    # (#506 a B6; security-model.md "Dev-owned flag write"): the
    # opencode-uid caller (ddev-as-opencode) caps the effect at
    # opencode privilege; THIS root-run scan performs the same
    # write as root, where that cap does not apply.
    if ! _ddev_components_sane "$dhr_root" "$dhr_d"; then
        printf '%s\n' "  warn: skipping .ddev handover for $dhr_show — a path""\
 component (parent or operand) is a symlink (swapped mid-scan?)" >&2
        return 0
    fi
    # Top-inode fast path (issue #112): skip the recursive pair when
    # the tree already conforms — the steady-state re-scan used to
    # chown -R/chmod -R every .ddev on every update for nothing.
    if _ddev_tree_conforms "$dhr_d" "$dhr_user" "$dhr_group"; then
        :
    else
        # ORDER is direction-dependent (0.0.45c S4 / 0.0.45d W1 in
        # bin/opk; this pair joined with 0.0.45e W1): dev->agent
        # chmods FIRST, while the tree is still dev-owned — the
        # agent cannot swap what it cannot write — and hands
        # ownership over LAST (chown -R lchowns, never
        # dereferences). The old chown-first order ran the walk
        # over a just-re-owned, fully agent-writable tree: an entry
        # swapped between the walk's scan and chmod is followed,
        # root chmod g+w through it on an out-of-tree target.
        # Inherent residual either way: write modes the agent
        # pre-arranged (g+w from an earlier handover, o+w entries
        # it created while owning the tree — modes on owned entries
        # are owner-controlled) keep those subtrees agent-writable
        # through the run; not closed by ordering. The walk above
        # shrunk the swap window from scan length to gate->op
        # length; a swap inside THAT window stays undetected (the
        # mid-recheck below is leaf-only, defense-in-depth for the
        # SECOND op, the chown hand-over — chown -R defaults to -P:
        # lchowns, never traverses, 0.0.44a V24 — and it skips the
        # hand-over echo for a swapped operand).
        _dhr_ok=true
        chmod -R g+w "$dhr_d" 2>/dev/null || _dhr_ok=false
        [ -L "$dhr_d" ] && return 0
        chown -R "$dhr_user:$dhr_group" "$dhr_d" 2>/dev/null || _dhr_ok=false
        if [ "$_dhr_ok" = true ]; then
            printf '%s\n' "  .ddev handover: $dhr_show -> $dhr_user"
        else
            # Best-effort stays (root context, self-heals on the next
            # rescan) but the line must not claim a completed
            # handover (#211 a F14).
            printf '%s\n' "  warn: .ddev handover incomplete for $dhr_show (chmod/chown errors —""\
 the next update rescans and heals)" >&2
            _dhr_partial=1
        fi
    fi
    dhr_p="$(dirname "$dhr_d")"
    # Dev-owned mode (see file header): write the ddev flag first,
    # then branch on the FLAG (per-project truth, mode-independent).
    if ddev_devowned_enabled; then
        ddev_devowned_flag "$dhr_p"
    fi
    if ddev_devowned_flagged "$dhr_p"; then
        ddev_handover_project_back "$dhr_p" "$dhr_user" "$dhr_group" "$dhr_dev" "$dhr_root" || _dhr_partial=1
    else
        # The scan root rides along as the optional last argument
        # (#266): the settings pairs AND the single-inode root ops
        # re-run the component walk per operand against it — see
        # their gates (#420 a A2 closed the root ops' gap).
        ddev_handover_project "$dhr_p" "$dhr_user" "$dhr_group" "$dhr_root" || _dhr_partial=1
        ddev_handover_project_root "$dhr_p" "$dhr_user" "$dhr_group" "$dhr_dev" "$dhr_root" || _dhr_partial=1
    fi
    return "$_dhr_partial"
}

# ddev_handover_root <root> <user> <group> [dev-user]
# Hands every .ddev tree under <root> (any depth) plus the owning
# project's ddev settings directories over to <user>:<group> with g+w.
# Writes the rescan-skip stamp itself, but ONLY for a completed pass
# (find rc 0 and every worker rc 0, #568 a D2); a partial pass warns
# and stays unstamped so the next update rescans.
ddev_handover_root() {
    dhr_root="${1:-}"
    dhr_user="${2:-}"
    dhr_group="${3:-}"
    dhr_dev="${4:-}"
    # Display twin of $dhr_root (issue #1012 e AE1, the #925 D7 sibling
    # idiom): the scrubbed root for the refusal/degradation rows below;
    # the raw value stays every gate's and op's operand.
    dhr_show=$(_ddev_handover_show "$dhr_root")
    # Root-form refusal (review c X1, issue #245): ddev's find below
    # gets the UNSTRIPPED operand — in review c's probe `link/.` and
    # `link//` both descended the TARGET through the belt's one-slash
    # strip. No valid stored root carries these forms (the writer
    # refuses them, the reader loops skip them); the belt for direct
    # and future callers refuses them outright — the writer's form set
    # (absolute, no dot/empty segments, no whitespace, no glob
    # metacharacters #665; blocklist #247).
    case "$dhr_root" in
        /*) ;;
        *)
            printf '%s\n' "  warn: $dhr_show is not an absolute path — refusing the ddev handover" >&2
            return 1
            ;;
    esac
    # Whole-filesystem refusal (issue #728 M1, the fs-baseline #655 b
    # S2/C7 arm mirrored): the form arms below admit a bare `/` — the
    # absolute gate passed it, no dot/empty-segment alternative matches
    # a lone slash, [ -L "${dhr_root%/}" ] probes the empty string, and
    # [ -d / ] passes — so the find below would walk the whole
    # filesystem, its xargs worker chmod/chown'ing every .ddev hit. No
    # shipped caller passes a raw `/` (the conf-reader loops are
    # form-gated with the strip-skip, the config.sh writer arms
    # path-sane their targets); the trigger is the direct/future
    # caller class this belt exists for.
    if [ "$dhr_root" = "/" ]; then
        printf '  warn: %s is never a handover root (the whole filesystem is out of scope) — refusing the ddev handover\n' \
            "$dhr_root" >&2
        return 1
    fi
    case "$dhr_root" in
        *..* | /./ | */./* | ./* | */. | *//* | *[[:space:]]* | *[\*\?\[]*)
            printf '  warn: %s is a malformed root (dot/empty segment, whitespace, or glob) — refusing the ddev handover\n' \
                "$dhr_show" >&2
            return 1
            ;;
    esac
    # Root-operand belt (review a X2, rc hardened b X2, issue #245):
    # [ -d ] below follows a link; every current caller gates before
    # the call (install.sh's handover loop since a X1) — this is the
    # backstop for direct and future callers, the sibling
    # fs_baseline_root belt shape INCLUDING the rc: return 1, not the
    # quiet 0 of the empty/nonexistent arm — a caller that ignores the
    # warn would otherwise write the "applied" stamp over nothing (the
    # false-green both belts prevent; executed in review b X2). The
    # walk on a link root is a silent no-op (find without -L never
    # enters it, measured). The strip covers a trailing-slash spelling
    # ([ -L "path/" ] is false); before [ -d ] so a dangling link
    # refuses as a symlink (a S3).
    if [ -L "${dhr_root%/}" ]; then
        printf '%s\n' "  warn: $dhr_show is a symlink — refusing the ddev handover""\
 (register the target directory instead)" >&2
        return 1
    fi
    [ -n "$dhr_root" ] && [ -d "$dhr_root" ] || return 0
    # Prune vendor/node_modules/testdata (issue #21/#29 pattern): a .ddev
    # found there belongs to a shipped test fixture, not to a project —
    # e.g. a checkout of ddev's own repository carries dozens under
    # cmd/pkg testdata; handing them over would chown third-party files
    # and write dev-owned flags into fixture configs. .git joins the
    # prune list for the scan's cost (issue #112): it is the densest
    # directory structure in a project, and a .ddev inside it is never a
    # project — ddev locates .ddev by walking UP from the cwd, and no
    # ddev command ever runs from inside .git/.
    # NUL operand stream (#479 a F12, the fs-baseline _fsb_pass /
    # uninstall _un_revert_chown class sweep): the former
    # `-print | while IFS= read -r` was newline-based — a directory
    # name containing a newline split at the newline and the loop
    # acted on the WRONG (prefix) directory. The stream is staged
    # NUL-separated into a temp file and consumed by an xargs -0
    # worker that re-sources THIS lib via OPK_DDEV_HANDOVER_LIB (the
    # path of the copy the sourcing entry sourced — this file is
    # definitions-only, re-sourcing is side-effect free) and drives
    # _dhr_entry_one per entry, the former loop body verbatim.
    if [ -z "${OPK_DDEV_HANDOVER_LIB:-}" ] || [ ! -f "$OPK_DDEV_HANDOVER_LIB" ]; then
        printf '%s\n' "  warn: OPK_DDEV_HANDOVER_LIB is unset or missing — the .ddev scan""\
 worker cannot run for $dhr_show (broken kit pairing?)" >&2
        return 1
    fi
    # Named-cause mktemp guard (#431 B4 class, the #479 a F18 family):
    # callers run set -eu — a raw failure aborts with only mktemp's own
    # diagnostic, the interrupted scan unnamed. Loud warn + rc 1 (the
    # entry stubs' refuse-loud contract); the next update rescans.
    _dhr_nul="$(mktemp "${TMPDIR:-/tmp}/opk-dhr-scan.XXXXXXXX")" || {
        printf '%s\n' "  warn: mktemp failed (is \$TMPDIR writable?) — cannot stage the""\
 .ddev scan stream, handover scan refused for $dhr_show" >&2
        return 1
    }
    if command -v _tmp_track >/dev/null 2>&1; then
        _tmp_track "$_dhr_nul"
    fi
    # find's rc tracked (0.0.43b W4 shape, the _fsb_pass twin): a find
    # that died wholesale left an empty/partial stream the consumer
    # no-ops green on — warn honest below; entries self-heal on the
    # next rescan. The per-entry work still never fails the pass
    # (best-effort idempotent, the file-header contract).
    _dhr_frc=0
    find "$dhr_root" -type d \( -name vendor -o -name node_modules -o -name testdata -o -name .git \) -prune -o \
        -type d -name .ddev -prune -print0 2>/dev/null >"$_dhr_nul" || _dhr_frc=$?
    if [ "$_dhr_frc" -ne 0 ]; then
        printf '%s\n' "  warn: the .ddev scan under $dhr_show exited rc=$_dhr_frc — the""\
 pass may be incomplete (the next update rescans and heals)" >&2
    fi
    _dhr_xrc=0
    xargs -0 -r -n1 sh -c '
        # $1..$4: root, user, group, dev; $5: one NUL-delimited entry.
        # Re-source fails only for a lib vanishing mid-run (guarded
        # above). (#568 b Y2): exit NON-zero — the stamp contract
        # (#568 a D2) records only a COMPLETED pass, and an entry
        # skipped here makes the pass incomplete: the rc folds into
        # xargs 123, the stamp gate below withholds the stamp, and the
        # next update rescans this root. Shell truth (verified for
        # this fix): `.` is a special builtin, and a failed source
        # ABORTS the worker shell before this arm — dash AND bash-as-
        # sh, ENOENT and EACCES both — so the non-zero abort rc
        # withholds the stamp everywhere already; this arm is the
        # defensive path for a shell that continues instead, kept
        # honest with the non-zero exit (a wave-a exit 0 here would
        # have stamped a skip green on such a shell).
        . "$OPK_DDEV_HANDOVER_LIB" || {
            # printf with the percent-s conversion plus a bare echo —
            # inside this single-quoted worker string the backslash-n
            # bytes of a printf format are literal to the outer shell
            # (shellcheck SC1012 is right about its own layer); the
            # message itself still goes through the percent-s
            # conversion: a hostile-named tree path reaches this row
            printf '%s' "  warn: cannot re-source $OPK_DDEV_HANDOVER_LIB — .ddev entry\
 skipped (no stamp — the next update rescans)" >&2
            echo >&2
            exit 1
        }
        _dhr_entry_one "$1" "$2" "$3" "$4" "$5"
    ' _ "$dhr_root" "$dhr_user" "$dhr_group" "$dhr_dev" <"$_dhr_nul" || _dhr_xrc=$?
    rm -f "$_dhr_nul" || true
    if [ "$_dhr_xrc" -ne 0 ]; then
        printf '%s\n' "  warn: a .ddev scan worker exited rc=$_dhr_xrc — the pass may""\
 be incomplete (the next update rescans and heals)" >&2
    fi
    # Stamp contract (#568 a D2): the stamp records a COMPLETED pass,
    # so it is written HERE — inside the one function that owns pass
    # completeness — and only when the find and every worker exited 0.
    # A partial pass (find rc, worker rc incl. xargs 123 over per-entry
    # chmod/chown failures) leaves NO stamp: the next plain update
    # rescans this root, which is exactly what the warn lines above
    # promise. Callers no longer stamp on their own (sweep: install-
    # core, update-core and config carried their own unconditional
    # stamp_write — the lie this gate removes).
    if [ "$_dhr_frc" -eq 0 ] && [ "$_dhr_xrc" -eq 0 ]; then
        ddev_handover_stamp_write "$dhr_root" "$dhr_user" "$dhr_group" "$dhr_dev"
    else
        printf '%s\n' "  warn: handover stamp NOT written for $dhr_show (incomplete""\
 pass) — the next update rescans this root" >&2
    fi
    return 0
}

# ddev_handover_project_back <project-dir> <oc-user> <group> <dev-user> [scan-root]
# Dev-owned counterpart of the handovers: for a FLAGGED project (ddev
# settings management off — ddev never chmods outside .ddev/), the
# settings dirs and the project root belong to the DEVELOPER
# permanently. Repairs trees that went through the handover model
# before the flag existed (migration) and keeps fresh clones dev-owned
# (then these are structural no-ops: the dirs never left the developer).
# The optional <scan-root> (ddev_handover_root passes its own root)
# arms the per-pair exec-time component re-walk (#266) — without it the
# leaf gate + resolved containment below remain the caller's protection.
ddev_handover_project_back() {
    dhb_proj="${1:-}"
    dhb_user="${2:-}"
    dhb_group="${3:-}"
    dhb_dev="${4:-}"
    dhb_scan="${5:-}"
    # Display twin of $dhb_proj: the scrubbed project path for the rows
    # below (issue #925 D7). The raw value stays the operand currency.
    # The '$dhb_d' settings-dir rows render through printf like the
    # file's other settings-dir warn rows; the operand is charset-gated
    # upstream (_ddev_docroot_sane admits [A-Za-z0-9._/-] only, the
    # type is a vocabulary case) — no escape byte can reach it.
    dhb_show=$(_ddev_handover_show "$dhb_proj")
    [ -n "$dhb_proj" ] && [ -d "$dhb_proj/.ddev" ] || return 0
    [ -f "$dhb_proj/.ddev/config.yaml" ] || return 0
    [ -n "$dhb_dev" ] || return 0
    for dhb_d in $(ddev_type_settings_dirs "$dhb_proj"); do
        [ "$dhb_d" = "." ] && continue
        # [ -d ] && [ ! -L ] (0.0.39g S2): [ -d ] follows a symlink — a
        # planted settings-dir link would send the recursive pair below
        # into an arbitrary tree through chmod -R (which dereferences
        # operands; chown -R's default -P lchowns and never traverses —
        # 0.0.44a V24). Raceless skip.
        [ -d "$dhb_proj/$dhb_d" ] || continue
        [ -L "$dhb_proj/$dhb_d" ] && continue
        # Resolved containment (0.0.42f S1 — the back-function sibling
        # of the forward fix): an INTERMEDIATE symlinked component still
        # resolves through the operand gates; keep the settings dir
        # inside the resolved project root or skip with a warning.
        dhb_real_root="$(readlink -f "$dhb_proj" 2>/dev/null || printf '%s' "$dhb_proj")"
        dhb_real_dir="$(readlink -f "$dhb_proj/$dhb_d" 2>/dev/null || printf '%s' "$dhb_proj/$dhb_d")"
        case "$dhb_real_dir" in
            "$dhb_real_root" | "$dhb_real_root"/*) ;;
            *)
                printf '%s\n' "  WARNING: skipping settings dir '$dhb_d' — resolves outside the project (symlinked component?)" >&2
                continue
                ;;
        esac
        # Top-inode fast path (issue #112): trees the developer already
        # owns with group-write skip the recursive pair.
        if _ddev_tree_conforms "$dhb_proj/$dhb_d" "$dhb_dev" "$dhb_group"; then
            :
        else
            # Exec-time component re-walk (#266, the #215 unswept
            # sibling): the .ddev iteration's walk ran BEFORE the .ddev
            # pair — this operand's path adds components (config,
            # system, ...) no find ever classified, and a parent swapped
            # since resolves through every gate above: the leaf [ -L ]
            # sees a real dir inside the target, and the resolved
            # containment canonicalizes BOTH sides through the swapped
            # parent (the victim stays "contained"). Re-walk against the
            # scan root immediately before the pair. A hit skips loud —
            # deliberately conservative: between the scan root and .ddev
            # a symlinked component can only be a swap (find never
            # printed through a link), but BELOW .ddev a STATIC, legit
            # symlink (docroot relocated inside the project) also trips
            # the walk — never acting through a link is the safe
            # direction either way, and the warn names the suspicion,
            # not a verdict.
            if [ -n "$dhb_scan" ] && ! _ddev_components_sane "$dhb_scan" "$dhb_proj/$dhb_d"; then
                printf '%s\n' "  warn: skipping settings dir '$dhb_d' — a path""\
 component (parent or operand) is a symlink (static plant or swapped mid-scan?)" >&2
                continue
            fi
            # ORDER is direction-dependent (0.0.45e W1): agent->dev
            # chowns FIRST — after chown -R no entry is agent-owned, so
            # the chmod pass races no one on trees the agent held
            # without pre-arranged write modes (the mirrored argument
            # of the dev->agent pairs above; reverting this to
            # chmod-first would re-open the scan-then-act window for
            # exactly this direction).
            _dhb_ok=true
            chown -R "$dhb_dev:$dhb_group" "$dhb_proj/$dhb_d" 2>/dev/null || _dhb_ok=false
            [ -L "$dhb_proj/$dhb_d" ] && continue
            chmod -R g+w "$dhb_proj/$dhb_d" 2>/dev/null || _dhb_ok=false
            if [ "$_dhb_ok" = true ]; then
                printf '%s\n' "  dev-owned handback: $dhb_show/$dhb_d -> $dhb_dev"
            else
                printf '%s\n' "  warn: dev-owned handback incomplete for $dhb_show/$dhb_d""\
 (chown/chmod errors — the next update rescans and heals)" >&2
                _dhr_partial=1
            fi
        fi
    done
    # Root inode: hand it back only when a previous handover model run
    # gave it to the kit user (never touches developer-owned roots). The
    # [ -L ] gate: stat/chown follow a symlink operand (0.0.39g S2 class).
    # Exec-time component re-walk (#266, #420 a A2): a swapped PARENT
    # resolves the leaf gate AND the stat prefilter below through to an
    # out-of-tree inode — re-walk before the single-inode ops like the
    # settings pairs above; skip loud (never act through a swapped chain).
    if [ -n "$dhb_scan" ] && ! _ddev_components_sane "$dhb_scan" "$dhb_proj"; then
        printf '%s\n' "  warn: skipping root-inode handback for $dhb_show — a path""\
 component (parent or operand) is a symlink (swapped mid-scan?)" >&2
    elif [ ! -L "$dhb_proj" ] && [ "$(stat -c %U "$dhb_proj" 2>/dev/null)" = "$dhb_user" ]; then
        # Single-inode sibling of the recursive pair above (#211 b W9):
        # best-effort stays, the line stops claiming success.
        _dhb_ok=true
        chown "$dhb_dev:$dhb_group" "$dhb_proj" 2>/dev/null || _dhb_ok=false
        chmod 2775 "$dhb_proj" 2>/dev/null || _dhb_ok=false
        _ddev_heal_unsticky "$dhb_proj" || _dhb_ok=false
        if [ "$_dhb_ok" = true ]; then
            printf '%s\n' "  dev-owned handback: $dhb_show (root) -> $dhb_dev (2775)"
        else
            printf '%s\n' "  warn: dev-owned handback incomplete for $dhb_show (root inode""\
 — chown/chmod/sticky-strip errors, the next update rescans and heals)" >&2
            _dhr_partial=1
        fi
    fi
    return 0
}

# ddev_handover_project <project-dir> <user> <group> [scan-root]
# Hands the settings directories ddev chmods for the detected app type
# over to <user>:<group> with g+w. Projects without .ddev/config.yaml or
# with an unknown/unsupported type are skipped (wordpress manages a file
# at the project root — see docs/concepts/ddev-integration.md). Only for
# UNFLAGGED projects — flagged (dev-owned) ones use
# ddev_handover_project_back instead. The optional <scan-root>
# (ddev_handover_root passes its own root) arms the per-pair exec-time
# component re-walk (#266) — see the gate at the pair.
ddev_handover_project() {
    dhp_proj="${1:-}"
    dhp_user="${2:-}"
    dhp_group="${3:-}"
    dhp_scan="${4:-}"
    # Display twin of $dhp_proj: the scrubbed project path for the rows
    # below (issue #925 D7). The raw value stays the operand currency.
    # The '$dhp_d' settings-dir rows render through printf like the
    # file's other settings-dir warn rows; the operand is charset-gated
    # upstream (_ddev_docroot_sane admits [A-Za-z0-9._/-] only, the
    # type is a vocabulary case) — no escape byte can reach it.
    dhp_show=$(_ddev_handover_show "$dhp_proj")
    [ -n "$dhp_proj" ] && [ -d "$dhp_proj/.ddev" ] || return 0
    [ -f "$dhp_proj/.ddev/config.yaml" ] || return 0
    for dhp_d in $(ddev_type_settings_dirs "$dhp_proj"); do
        [ "$dhp_d" = "." ] && continue
        # [ -d ] && [ ! -L ] (0.0.39g S2, raceless variant): [ -d ] follows
        # a symlink — a planted settings-dir link (typo3conf, web, ...) over
        # an agent-group-writable project tree would hand an arbitrary tree
        # to the agent through chmod -R (which dereferences operands;
        # chown -R's default -P lchowns and never traverses — 0.0.44a V24).
        [ -d "$dhp_proj/$dhp_d" ] || continue
        [ -L "$dhp_proj/$dhp_d" ] && continue
        # Containment (0.0.42e S2): the [ -L ] gate above catches a
        # symlink AT the operand — an INTERMEDIATE component (docroot
        # "web" symlinked out of the project, config.yaml being
        # agent-writable after a prior handover) still resolves through
        # and would hand an outside tree to the agent. Resolve both
        # sides and require containment; a resolution failure falls
        # back to the lexical paths (contained by construction above).
        dhp_real_root="$(readlink -f "$dhp_proj" 2>/dev/null || printf '%s' "$dhp_proj")"
        dhp_real_dir="$(readlink -f "$dhp_proj/$dhp_d" 2>/dev/null || printf '%s' "$dhp_proj/$dhp_d")"
        case "$dhp_real_dir" in
            "$dhp_real_root" | "$dhp_real_root"/*) ;;
            *)
                printf '%s\n' "  WARNING: skipping settings dir '$dhp_d' — resolves outside the project (symlinked component?)" >&2
                continue
                ;;
        esac
        # Top-inode fast path (issue #112): trees already handed over with
        # group-write skip the recursive pair.
        if _ddev_tree_conforms "$dhp_proj/$dhp_d" "$dhp_user" "$dhp_group"; then
            :
        else
            # Exec-time component re-walk (#266 — the forward twin of
            # ddev_handover_project_back's gate, same rationale): the
            # .ddev iteration's walk ran before the .ddev pair; this
            # operand's un-classified components (config, system, ...)
            # and any parent swapped since resolve through the leaf gate
            # and the resolved containment above. Re-walk against the
            # scan root immediately before the pair; skip loud on a hit
            # (static legit symlink or mid-scan swap — conservative
            # either way, never act through a link).
            if [ -n "$dhp_scan" ] && ! _ddev_components_sane "$dhp_scan" "$dhp_proj/$dhp_d"; then
                printf '%s\n' "  warn: skipping settings dir '$dhp_d' — a path""\
 component (parent or operand) is a symlink (static plant or swapped mid-scan?)" >&2
                continue
            fi
            # ORDER (0.0.45e W1, same direction argument as
            # ddev_handover_root's pair): dev->agent chmods FIRST while
            # the tree is still dev-owned, chown -R hands over LAST —
            # chmod-while-just-re-owned-to-the-agent is the scan-then-act
            # window the order closed in bin/opk (0.0.45c S4/0.0.45d W1).
            _dhp_ok=true
            chmod -R g+w "$dhp_proj/$dhp_d" 2>/dev/null || _dhp_ok=false
            [ -L "$dhp_proj/$dhp_d" ] && continue
            chown -R "$dhp_user:$dhp_group" "$dhp_proj/$dhp_d" 2>/dev/null || _dhp_ok=false
            if [ "$_dhp_ok" = true ]; then
                printf '%s\n' "  ddev settings handover: $dhp_show/$dhp_d -> $dhp_user"
            else
                printf '%s\n' "  warn: ddev settings handover incomplete for $dhp_show/$dhp_d""\
 (chmod/chown errors — the next update rescans and heals)" >&2
                _dhr_partial=1
            fi
        fi
    done
    return 0
}
