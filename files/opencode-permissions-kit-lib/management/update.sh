#!/bin/sh
# opencode permissions kit -- update.sh
# Re-deploys the KIT onto a system that has already been installed via
# install.sh: the wrapper and cli symlinks, the full library via the
# deploy-lib.sh manifest (~40 files — layout and modes live there),
# sudoers, the umask profile and the agent/binary state. Does NOT touch:
#   - existing /etc/opencode-permissions-kit/projects.conf
#   - existing /etc/opencode-permissions-kit/install.conf (except the
#     keys this script writes: the VERSION stamp, KIT_CHANNEL,
#     DDEV_VERSION and the OPENCODE_MAJOR stamp (own blocks), and the
#     OPENCODE_GROUP re-base)
#   - existing /home/opencode/.config/opencode/opencode.json[c]
#   - the DEFAULT user's existing opencode config (a deny-all config is only
#     deployed when that user has no opencode.jsonc yet)
#   - the opencode binary at /usr/local/lib/opencode-permissions-kit/bin/opencode — UNLESS
#     --binary is given (fetch the latest release and install it) or
#     --binary-path <file> (install the given binary without downloading).
#
# Supported upgrade floor: the installed kit must be >= 0.0.29. Older
# installs abort with instructions (re-run install.sh).
#
# One-liner (fetches the new update.sh + all kit files at $KIT_BRANCH) —
# the URL is split at the repo boundary; join it when copying:
#   curl -fsSL https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit\
# /stable/files/opencode-permissions-kit-lib/management/update.sh | sudo env KIT_BRANCH=stable bash
#
# From a checkout (uses the local files):
#   sudo bash files/opencode-permissions-kit-lib/management/update.sh --yes     # skip prompts
#   sudo bash files/opencode-permissions-kit-lib/management/update.sh --refresh # re-apply group baseline
#   sudo bash files/opencode-permissions-kit-lib/management/update.sh --binary  # upgrade the opencode binary
#
# `opencode upgrade` cannot work behind the wrapper (the binary is root-owned
# and opencode runs as an unprivileged user), so this script is the upgrade
# entry point. Binary upgrades are best-effort: a download/verify failure warns
# and leaves the current binary in place — the kit update still completes.
#
# Use install.sh for the very first setup (it asks the questions).
# Use config.sh to change project roots or git-config hardening.
# -u/pipefail rationale: see install.sh (review 0.0.39a C2).
set -eu
(set -o pipefail) 2>/dev/null && set -o pipefail || true

# Scratch-file cleanup (review 0.0.39a C1): temp artifacts are removed on
# ANY exit path — failure, Ctrl-C, TERM, and success. The upgrade backup
# directory is deliberately kept (recovery material, reported to the
# user). _FETCH_TREE survives the self re-exec below via the environment,
# so the re-exec'd copy cleans the tree its parent fetched.
_FETCH_TREE="${_FETCH_TREE:-}"
# Result dir of a fetched tree — set by fetch_kit, read by the caller
# below (never stdout: the export + trap registration must happen in THIS
# shell, and a command substitution would void both; wave-f review).
_FK_DIR="${_FK_DIR:-}"
_BIN_TMP=""
# Registry for short-lived scratch files created inside functions
# (ensure_local_file fetch temps, wsl-browser-bridge rewrites) — the
# trap empties it on every exit path (review 0.0.39e C3).
_TMP_REGISTRY=""
# Newline-separated registry (#479 a F8, the install.sh twin): a TMPDIR
# containing whitespace must not word-split an entry at cleanup — each
# entry leaves as ONE quoted operand. A newline inside a path stays an
# accepted residual, like install.sh: no mktemp template produces one.
_tmp_track() {
    _TMP_REGISTRY="${_TMP_REGISTRY}${1}
"
}
cleanup() {
    if [ -n "${_FETCH_TREE:-}" ]; then rm -rf "$_FETCH_TREE" || true; fi
    if [ -n "${_BIN_TMP:-}" ]; then rm -rf "$_BIN_TMP" || true; fi
    if [ -n "${_TMP_REGISTRY:-}" ]; then
        printf '%s' "$_TMP_REGISTRY" | while IFS= read -r _cl_e; do
            if [ -n "$_cl_e" ]; then rm -f "$_cl_e" || true; fi
        done
    fi
}
# A signal handler must EXIT (see install.sh); the EXIT trap re-runs the
# idempotent cleanup.
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

# install.conf (canonical path since 0.0.10). OPK_INSTALL_CONF overrides
# the path for tests (the bin/opk / doctor.sh seam convention) — the
# entry-level stamp reads below (KIT_CHANNEL, VERSION) route through
# this variable, so the definition precedes them (#1172 U3, the
# pr-01165 round-1 seam gap).
INSTALL_CONF="${OPK_INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}"

# Ref the kit updates from. Resolution (issue #38, internal/process/
# release-handling.md): --channel flag (pre-scanned below) > explicit
# KIT_BRANCH env > KIT_CHANNEL stamp in install.conf (the channel this
# machine installed/last updated from) > master (development channel;
# 'stable' is the release mirror the docs one-liners use). Must run BEFORE
# the self-fetch below. Overridable for testing:
# KIT_BASE_URL=https://example.invalid/<branch>
#
# --channel <ref> pre-scan: 'opk update --channel <ref>' switches the
# tracking ref for THIS update and every future one — update.sh re-stamps
# KIT_CHANNEL immediately after the library re-deploy (#822 U5), so the
# switch persists even when a later phase aborts. The scan must happen
# before the resolution below and before the fetch; the regular arg loop
# below consumes and validates the flag again.
_prev_arg=""
for _arg in "$@"; do
    if [ "$_prev_arg" = "--channel" ]; then
        [ -n "$_arg" ] || {
            echo "error: --channel requires a ref (stable, master, a branch, or a tag)" >&2
            exit 1
        }
        KIT_BRANCH="$_arg"
    fi
    _prev_arg="$_arg"
done
# || true on the optional-file reads: with pipefail the sed failure on a
# missing install.conf must not abort (the old tail-masking hid it).
_kit_stamped_channel="$(sed -n 's/^KIT_CHANNEL=//p' "$INSTALL_CONF" \
    2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)"
KIT_BRANCH="${KIT_BRANCH:-${_kit_stamped_channel:-master}}"
# The resolved ref is re-stamped as KIT_CHANNEL into install.conf, which
# privileged scripts source wholesale — refuse anything outside a git-ref
# charset, whatever its source (--channel flag, env, or a stale stamp)
# (review 0.0.39b S1).
case "$KIT_BRANCH" in
    *[!A-Za-z0-9._/-]* | *..*)
        # Display twin (#1075 Tier A pr 2): the refusal renders the operator
        # channel (argv/env/stamped) that FAILED this gate — a foreign value
        # the operator must read back, so the C0+DEL value idiom (faithful
        # printable bytes), not the A4 path strip that would '?'-mask the
        # offending characters. Backslash survives the strip (0x5C outside
        # C0+DEL), so the row renders printf-side (#1083 a A1).
        _kbr_show="$(printf '%s' "$KIT_BRANCH" | tr -d '\000-\037\177')"
        printf '%s\n' "error: channel ref '$_kbr_show' is invalid — a ref is letters, digits, ""\
'.', '_', '/', '-' (no '..'; git refnames cannot carry it)" >&2
        exit 1
        ;;
esac
KIT_BASE_URL="${KIT_BASE_URL:-https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit/$KIT_BRANCH}"

# --- fetch integrity (issue #478) ---------------------------------------------
# Every file fetch_kit and ensure_local_file stage is verified against
# the repo's SHA256SUMS manifest (same ref) before it enters the fetch
# tree. Trust model: the manifest rides the same origin and ref as the
# files, so this detects corruption and non-file bodies -- a captive
# portal's HTML passes curl -f and the non-empty guard (PR #479 round a
# F20) -- but NOT a compromise of the origin itself: attacker-replaced
# files come with attacker-replaced sums. Origin-compromise protection
# needs signed manifests (internal/process/release-handling.md, Phase 2)
# and stays out of scope. KIT_SHA_VERIFY=0 disables the mechanism
# (break-glass for pre-manifest tag pins and odd mirrors; only the
# operator sets their own environment -- an attacker on the wire
# cannot).

# Loud probe: a missing or unusable sha256sum aborts the fetch -- a
# silently skipped verification would be worse than none. The probe
# EXECUTES the tool instead of a bare command -v: bash's command -v
# accepts non-executable PATH files while dash refuses (measured,
# #493 a C9; evidence in issue #486), and a found-but-broken tool
# would otherwise surface one step later as a digest mismatch with an
# empty actual.
_kit_sha_probe() {
    sha256sum --version >/dev/null 2>&1 && return 0
    echo "error: sha256sum is required to verify fetched kit files (coreutils) — aborting" >&2
    echo "       (KIT_SHA_VERIFY=0 disables verification for pre-manifest pins)" >&2
    return 1
}

# Fetch the manifest into <base> and shape-gate every line to exactly
# `<64 lowercase hex><two spaces><files/-prefixed name or VERSION>`:
# the verifier's input must never be garbage (an HTML error body, a
# truncated transfer, a CRLF-mangled mirror), and keys outside the two
# generator spellings (absolute paths, aliases) never enter lookup or
# the whole-tree `sha256sum -c` (#493 a A3). Same temp discipline as
# the file fetches: registers, moves in only when sound.
_kit_sums_fetch() {
    _ksf_base="$1"
    _ksf_url="$KIT_BASE_URL/SHA256SUMS"
    echo "  fetching SHA256SUMS ..." >&2
    # Stage BESIDE the destination — the #985/#1013 staged-flip shape
    # (issue #1014): mv across a filesystem boundary cannot rename, it
    # copies onto the destination name (open O_TRUNC, then stream), so
    # a kill mid-copy (Ctrl-C, OOM, ENOSPC) leaves the target
    # truncated. The staging tree happens to share $TMPDIR with a bare
    # mktemp, which keeps this flip a rename today — a coincidence of
    # defaults, not a pinned contract; staging in the destination's own
    # directory makes the same-filesystem property structural. The
    # tree root pre-exists (fetch_kit's mktemp -d), so the mktemp
    # always has its staging location. Named-cause guard per the #364
    # class — the cause is the staging dir now, no longer $TMPDIR.
    _ksf_tmp=$(mktemp "$_ksf_base/SHA256SUMS.opk-new.XXXXXX") || {
        echo "error: mktemp failed (staging dir unwritable?) — cannot fetch the integrity manifest" >&2
        return 1
    }
    _tmp_track "$_ksf_tmp"
    if ! curl -fsSL "$_ksf_url" -o "$_ksf_tmp" || [ ! -s "$_ksf_tmp" ]; then
        rm -f "$_ksf_tmp" || true
        echo "error: could not fetch the integrity manifest from $_ksf_url (failed or empty) — aborting" >&2
        echo "       the ref may predate integrity manifests or the origin is broken;" >&2
        echo "       KIT_SHA_VERIFY=0 disables verification (pre-manifest pins)" >&2
        return 1
    fi
    # -v inverts: a rc 0 line selection means a NON-matching line exists.
    if grep -vEq '^[0-9a-f]{64}  (files/[A-Za-z0-9._/-]+|VERSION)$' "$_ksf_tmp"; then
        rm -f "$_ksf_tmp" || true
        echo "error: integrity manifest from $_ksf_url is malformed (expected sha256sum lines) — aborting" >&2
        return 1
    fi
    chmod 644 "$_ksf_tmp"
    # The destination never pre-exists (a fresh mktemp -d tree), so the
    # explicit 644 above IS the mode contract — no adoption leg. The
    # failure arm keeps the no-leak contract honest even where errexit
    # is suppressed (fetch_kit's callee): a bare failing mv would fall
    # through silently and unnamed; the registered twin is still
    # reclaimed by the EXIT trap in every shipped flow — in a trap-less
    # context it would leak, which is what the arm's rm -f covers.
    if ! mv "$_ksf_tmp" "$_ksf_base/SHA256SUMS"; then
        rm -f "$_ksf_tmp" || true
        # Display twin (#1076 pr 2, the Tier-B echo family — this file's
        # class comment; the install.sh sibling row converts identically):
        # read-backs the operator must see faithfully (mktemp staging
        # paths — a spaced $TMPDIR is realistic) take C0+DEL with the
        # printf-side renderer (the strip keeps backslash, dash echo would
        # re-materialize text-spelled escapes — #1083 a A1); path-shaped
        # KIT_FILES literals take the A4 charset strip and stay echo-side;
        # pairing-guard names are kit literals (C0+DEL, echo ok,
        # vacuous-today). Assignment drift is the only live-hostile route;
        # no twin carries a fallback — a tr failure dies loud under set -e
        # (the b-S1 accepted shape). The raw value stays every operand.
        _ksf_base_disp="$(printf '%s' "$_ksf_base" | tr -d '\000-\037\177')"
        printf '%s\n' "error: could not stage the integrity manifest into $_ksf_base_disp — aborting" >&2
        return 1
    fi
}

# The pinned digest for <name> from <manifest>: stdout, rc 1 when the
# name has no entry or is ambiguous (duplicates) -- both are manifest
# drift and fail closed.
_kit_sums_expected() {
    awk -v p="$2" '$2 == p { n++; h = $1 } END { if (n == 1) print h; else exit 1 }' "$1"
}

# Verify one fetched file against the manifest: names the file and both
# digests on mismatch (issue #478's reporting requirement). The manifest
# key is the repo-root-relative path (`files/<name>` / `VERSION`) — the
# generator's format; the caller passes the KIT_FILES name.
_kit_sums_check() {
    _ksc_file="$1" _ksc_name="$2" _ksc_man="$3"
    case "$_ksc_name" in
        VERSION) _ksc_key="VERSION" ;;
        *) _ksc_key="files/$_ksc_name" ;;
    esac
    if ! _ksc_want=$(_kit_sums_expected "$_ksc_man" "$_ksc_key"); then
        # Display twin (#1076 pr 2 — the class comment at the _ksf_base
        # row; the install.sh sibling converts identically): the
        # manifest-ref class renders printf-side with C0+DEL, the
        # operator diagnoses the drifted name.
        _ksc_name_disp="$(printf '%s' "$_ksc_name" | tr -d '\000-\037\177')"
        printf '%s\n' "error: no unique SHA256SUMS entry for '$_ksc_name_disp'""\
 (manifest and fetch list drifted) — aborting" >&2
        return 1
    fi
    _ksc_got=$(sha256sum "$_ksc_file" | awk '{print $1}')
    if [ "$_ksc_want" != "$_ksc_got" ]; then
        # Display twin (#1076 pr 2 — the _ksc_name class comment above).
        _ksc_name_disp="$(printf '%s' "$_ksc_name" | tr -d '\000-\037\177')"
        printf '%s\n' "error: SHA256 mismatch for $_ksc_name_disp — aborting""\
 (the fetched file is NOT the released one)" >&2
        # Display twin (#1075 pr 2): $_ksc_want is awk field 1 of the
        # manifest line — network content on the fetch route and committed-
        # checkout content on the local-checkout route (the committed
        # manifest beside the checkout tree); no charset gate at this arm
        # in EITHER sibling (both fetches carry the identical manifest
        # shape grep — the census's recorded sibling divergence is phantom
        # at head, corrected in the pr-01085 round-a D2/D3/A4 finding).
        # The operator compares the hash byte-by-byte, so the C0+DEL value
        # idiom renders the field faithfully; backslash survives the
        # strip, so the row renders printf-side (#1083 a A1). The sibling
        # below ($_ksc_got) is the local sha256sum contract — kit-invoked
        # tool output, recorded Tier C, deliberately raw.
        _ksc_want_show="$(printf '%s' "$_ksc_want" | tr -d '\000-\037\177')"
        printf '%s\n' "       expected: $_ksc_want_show" >&2
        echo "       actual:   $_ksc_got" >&2
        return 1
    fi
}
# --- end fetch integrity ------------------------------------------------------

# Canonical kit file list. Single source of truth shared by fetch_kit() and
# the pre-deploy verification (ensure_local_file), so the two can never drift
# and a stale installed update.sh fetching an incomplete temp dir is healed
# before the deploy cp's run.
# Layout (internal/records/streamline.md): bin/ = commands, sh/ = sourced libs,
# py/ = python, tui/ = assets; the management scripts and templates keep
# their files/ root paths (streamed entry points) and deploy into
# management/ and templates/.
# BREAKING (0.0.29): the pre-0.0.29 flat layout moved — `opk update` from
# an older install aborts on the old fetch list (404); migrate once via
#   curl -fsSL .../files/opencode-permissions-kit-lib/management/update.sh | sudo bash
# which deploys the new layout and removes the old files (see the cleanup
# section below). No compatibility stubs are kept for the old paths.
#
# FORMAT RULE: one file per line, backslash-continued — packed multi-name
# lines make every diff unreadable (test-kit-files compares word-wise and
# does not care about layout; this format is convention). Keep it when
# adding files. install.sh's fetch_kit list follows the same rule.
KIT_FILES="install.sh \
VERSION \
opencode-permissions-kit-lib/sh/path-sane.sh \
opencode-permissions-kit-lib/sh/install-core.sh \
opencode-permissions-kit-lib/sh/uninstall-core.sh \
opencode-permissions-kit-lib/sh/handover-core.sh \
opencode-permissions-kit-lib/sh/openchamber-core.sh \
opencode-permissions-kit-lib/management/config.sh \
opencode-permissions-kit-lib/management/doctor.sh \
opencode-permissions-kit-lib/management/update.sh \
opencode-permissions-kit-lib/management/status.sh \
opencode-permissions-kit-lib/management/uninstall.sh \
opencode-permissions-kit-lib/templates/opencode.jsonc \
opencode-permissions-kit-lib/templates/opencode-deny-all.jsonc \
opencode-permissions-kit-lib/templates/sudoers.template \
opencode-permissions-kit-lib/templates/AGENTS-HOST.md \
etc/umask.sh \
opencode-permissions-kit-lib/bin/opencode-as-opencode \
opencode-permissions-kit-lib/bin/opk \
opencode-permissions-kit-lib/py/jsonc-parser.py \
opencode-permissions-kit-lib/py/tui-register.py \
opencode-permissions-kit-lib/sh/log.sh \
opencode-permissions-kit-lib/sh/render-agent-config.sh \
opencode-permissions-kit-lib/sh/tui-plugin.sh \
opencode-permissions-kit-lib/sh/ui.sh \
opencode-permissions-kit-lib/sh/update-check.sh \
opencode-permissions-kit-lib/sh/update-core.sh \
opencode-permissions-kit-lib/sh/advisories.sh \
opencode-permissions-kit-lib/sh/shell-warn.sh \
opencode-permissions-kit-lib/bin/setup-container-backend \
opencode-permissions-kit-lib/bin/socket-check \
opencode-permissions-kit-lib/bin/cwd-check \
opencode-permissions-kit-lib/sh/ddev-terminal.sh \
opencode-permissions-kit-lib/bin/ddev-as-opencode \
opencode-permissions-kit-lib/sh/ddev-handover.sh \
opencode-permissions-kit-lib/sh/ddev-migrate.sh \
opencode-permissions-kit-lib/bin/ddev-migrate \
opencode-permissions-kit-lib/sh/ddev-hosts.sh \
opencode-permissions-kit-lib/sh/fs-baseline.sh \
opencode-permissions-kit-lib/sh/git-check.sh \
opencode-permissions-kit-lib/sh/doctor-core.sh \
opencode-permissions-kit-lib/sh/as-opencode-core.sh \
opencode-permissions-kit-lib/sh/status-core.sh \
opencode-permissions-kit-lib/sh/staged-write.sh \
opencode-permissions-kit-lib/sh/sudoers-deploy.sh \
opencode-permissions-kit-lib/sh/secure-binary.sh \
opencode-permissions-kit-lib/sh/deploy-lib.sh \
opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh \
opencode-permissions-kit-lib/bin/browser-bridge \
opencode-permissions-kit-lib/bin/xdg-open \
opencode-permissions-kit-lib/git-heal/heal-index-head \
opencode-permissions-kit-lib/git-heal/hooks/post-checkout \
opencode-permissions-kit-lib/git-heal/hooks/post-commit \
opencode-permissions-kit-lib/git-heal/hooks/post-index-change \
opencode-permissions-kit-lib/git-heal/hooks/post-merge \
opencode-permissions-kit-lib/git-heal/hooks/post-rewrite \
opencode-permissions-kit-lib/sh/git-heal-core.sh \
opencode-permissions-kit-lib/sh/git-protection-core.sh \
opencode-permissions-kit-lib/tui/kit-mode.tsx \
opencode-permissions-kit-lib/tui/kit-mode-2x.tsx \
opencode-permissions-kit-lib/tui/opencode-danger.theme.json \
opencode-permissions-kit-lib/tui/tui.json \
opencode-permissions-kit-lib/tui/tui-danger.json"

# Downloads every kit file from KIT_BASE_URL into a temp checkout layout
# (files/ + VERSION) and prints the files/ directory. Used when this script
# is streamed via `curl | sudo bash` or run from the installed library
# (which only holds the previously deployed, possibly older, files).
fetch_kit() {
    local base dir f
    # Guarded (#364 sweep sibling): the caller runs `fetch_kit || {...}`
    # — set -e is suppressed in this callee, and an empty base from a
    # dead TMPDIR collapsed every path below onto root-level literals
    # (the pre-create ran mkdir -p /files/... as root, the #360 a F5
    # class) before the fetch errors blamed curl.
    base="$(mktemp -d)" || {
        echo "error: mktemp failed (is \$TMPDIR writable?) — cannot stage the kit fetch" >&2
        return 1
    }
    # Registered for the EXIT/INT/TERM cleanup (survives the re-exec via
    # the export below): a failed fetch must not leave the partial tree.
    _FETCH_TREE="$base"
    dir="$base/files"
    # Pre-create every subdirectory referenced by KIT_FILES (bin/, sh/,
    # py/, tui/): curl -o cannot write into a missing directory and aborts
    # the fetch with error 23 ("Failure writing output to destination").
    mkdir -p "$dir/opencode-permissions-kit-lib/bin" "$dir/opencode-permissions-kit-lib/sh" \
        "$dir/opencode-permissions-kit-lib/py" "$dir/opencode-permissions-kit-lib/tui" \
        "$dir/opencode-permissions-kit-lib/management" "$dir/opencode-permissions-kit-lib/templates" \
        "$dir/opencode-permissions-kit-lib/git-heal/hooks" \
        "$dir/etc"
    # Integrity manifest first (issue #478): every file below is verified
    # against it before it enters this tree. Gate order is deliberate:
    # tool probe, manifest fetch + shape gate, then the per-file loop.
    _fk_sums=""
    if [ "${KIT_SHA_VERIFY:-1}" != 0 ]; then
        _kit_sha_probe || return 1
        _kit_sums_fetch "$base" || return 1
        _fk_sums="$base/SHA256SUMS"
    fi
    for f in $KIT_FILES; do
        # Display twin (#1076 pr 2 — the class comment at the _ksf_base
        # row): $f is a KIT_FILES literal (kit-internal path shape) — the
        # A4 strip, echo-side; per-iteration twin (assignment drift).
        _f_disp="$(printf '%s' "$f" | tr -c 'A-Za-z0-9_./-' '?')"
        echo "  fetching $_f_disp ..." >&2
        # Fetch to a temp file and refuse anything unsound (0.0.39e C1):
        # an empty-but-200 body landed in the deploy tree as root before —
        # the same guard ensure_local_file already carries.
        if [ "$f" = "VERSION" ]; then
            _fk_dst="$base/VERSION"
            _fk_url="$KIT_BASE_URL/VERSION"
        else
            _fk_dst="$dir/$f"
            _fk_url="$KIT_BASE_URL/files/$f"
        fi
        # Same class as the base guard above (#364 sweep sibling): a
        # dead per-file mktemp surfaced as a curl "could not fetch" —
        # name the cause instead. Stage BESIDE the destination (issue
        # #1014, the _kit_sums_fetch rationale above): a $TMPDIR stage
        # can cross a filesystem boundary, where mv degenerates to
        # truncate-then-copy onto the target; same-dir staging renames.
        _fk_tmp=$(mktemp "$_fk_dst.opk-new.XXXXXX") || {
            echo "error: mktemp failed (staging dir unwritable?) — aborting" >&2
            return 1
        }
        _tmp_track "$_fk_tmp"
        if ! curl -fsSL "$_fk_url" -o "$_fk_tmp" || [ ! -s "$_fk_tmp" ]; then
            rm -f "$_fk_tmp" || true
            # Display twin (#1076 pr 2 — the fetching-row twin above; the
            # mixed census row): the $f operand joins the twin set;
            # $_fk_url STAYS raw (the S4 fetch-URL residual, recorded
            # deliberately not done).
            _f_disp="$(printf '%s' "$f" | tr -c 'A-Za-z0-9_./-' '?')"
            echo "error: could not fetch $_f_disp from $_fk_url (failed or empty) — aborting" >&2
            return 1
        fi
        # Integrity gate (issue #478): the staged temp must match the
        # manifest before it is moved into the fetch tree.
        if [ -n "${_fk_sums:-}" ] && ! _kit_sums_check "$_fk_tmp" "$f" "$_fk_sums"; then
            rm -f "$_fk_tmp" || true
            return 1
        fi
        chmod 644 "$_fk_tmp"
        if ! mv "$_fk_tmp" "$_fk_dst"; then
            rm -f "$_fk_tmp" || true
            # Display twin (#1076 pr 2 — the fetching-row twin above; A4).
            _f_disp="$(printf '%s' "$f" | tr -c 'A-Za-z0-9_./-' '?')"
            echo "error: could not stage $_f_disp into the fetch tree — aborting" >&2
            return 1
        fi
    done
    # Global, NOT stdout — see install.sh's copy (subshell registrations
    # would void the cleanup trap; wave-f review).
    _FK_DIR="$dir"
}

# Re-fetch any single kit file that is missing under $FILES_ROOT (best-effort).
# Heals an incomplete temp-fetch when an older installed update.sh re-exec'd
# this freshly fetched copy with a smaller file list. For a real local
# checkout every file is present and this is a no-op.
ensure_local_file() {
    local f="$1"
    [ -f "$FILES_ROOT/$f" ] && return 0
    # Display twin (#1076 pr 2 — the class comment at the _ksf_base row):
    # $f is a KIT_FILES literal (A4, echo-side) and $FILES_ROOT is the
    # kit-computed deploy root (A4). Hoisted: every terminal row in this
    # function renders one of the two; per-site drift is impossible
    # within the function (f is parameter-bound). The raw values stay
    # every operand (the probes, the curl, the flip).
    _f_disp="$(printf '%s' "$f" | tr -c 'A-Za-z0-9_./-' '?')"
    _files_root_disp="$(printf '%s' "$FILES_ROOT" | tr -c 'A-Za-z0-9_./-' '?')"
    # A directory swapped onto a kit-file name makes the flip succeed
    # by relocating the twin INSIDE it — GNU mv's dest-is-dir handling,
    # rc 0 (rename(2) itself would fail EISDIR file->dir) — so the
    # failure arm never fires, the twin strands inside the dir, and no
    # kit file lands at the name (#1033 a A3). The doctor-core
    # opk.json gate's DIRECTORY conjunct is the analogue here (its
    # gate->op note rides that gate's symlink conjunct); this gate's
    # own surviving gate->op window is the same house shape. Refuse
    # loud before staging.
    if [ -d "$FILES_ROOT/$f" ]; then
        echo "error: $_files_root_disp/$_f_disp is a directory — cannot re-fetch into it" >&2
        return 1
    fi
    mkdir -p "$(dirname "$FILES_ROOT/$f")"
    echo "  re-fetching missing $_f_disp ..." >&2
    # A failed fetch must never leave a partial (empty or HTML-error-body)
    # file in place — it would be deployed with sudo cp further down
    # (review 0.0.39a S3). Fetch to a temp file, move in only when sound.
    local _elf_tmp
    # Named-cause guard (#376 B4, review #370 a B4): the #364 sweep
    # guarded both fetch_kit mktemps with kit diagnostics but left this
    # one bare — set -e aborts on the raw failure; the guard names the
    # file that could not be re-fetched (same wording family as the
    # fetch_kit siblings above). Stage BESIDE the destination (issue
    # #1014): the target is live tree content, so the staging file is
    # created in the destination's own directory — the cause is that
    # dir's writability, no longer $TMPDIR.
    if ! _elf_tmp="$(mktemp "$FILES_ROOT/$f.opk-new.XXXXXX")"; then
        echo "error: mktemp failed (staging dir unwritable?) — cannot re-fetch $_f_disp" >&2
        return 1
    fi
    _tmp_track "$_elf_tmp"
    if ! curl -fsSL "$KIT_BASE_URL/files/$f" -o "$_elf_tmp" 2>/dev/null || [ ! -s "$_elf_tmp" ]; then
        rm -f "$_elf_tmp" || true
        # Display twin (#1076 pr 2 — the hoisted twins; $KIT_BASE_URL
        # STAYS raw — the S4 fetch-URL residual, recorded).
        echo "error: could not fetch $_f_disp from $KIT_BASE_URL — aborting (partial files are never deployed)" >&2
        return 1
    fi
    # Same integrity gate as fetch_kit (issue #478): a re-fetched file
    # enters the deploy tree only when it matches the manifest.
    if [ -n "${_fk_sums:-}" ] && ! _kit_sums_check "$_elf_tmp" "$f" "$_fk_sums"; then
        rm -f "$_elf_tmp" || true
        echo "error: re-fetched $_f_disp failed the SHA256SUMS check — aborting (partial files are never deployed)" >&2
        return 1
    fi
    chmod 644 "$_elf_tmp"
    # Stage BESIDE the destination (issue #1014): this leg's target IS
    # live tree content — in the checkout shape $FILES_ROOT sits on the
    # developer's disk while a bare mktemp lands in $TMPDIR (commonly
    # tmpfs), so mv degenerated to truncate-then-copy onto the live
    # file and an interrupt mid-copy truncated it. Same-dir staging
    # keeps the flip a pure rename; the mkdir -p above guarantees the
    # staging dir exists, and any run able to land the file at all can
    # create the twin beside it.
    if ! mv "$_elf_tmp" "$FILES_ROOT/$f"; then
        rm -f "$_elf_tmp" || true
        echo "error: could not stage $_f_disp into $_files_root_disp — aborting (partial files are never deployed)" >&2
        return 1
    fi
}

# The readlink fallback (#437 a B1) keeps a degraded readlink from
# resolving the dir to the invoking cwd. Two degraded shapes (#437 c
# E1, measured): a $0 through a broken INTERMEDIATE component fails
# LOUD via the cd under set -e (deliberate, #437 b D2); a dangling
# FINAL symlink -- readlink -f refuses to resolve it -- degrades
# silently to the LINK'S OWN dir, still not the cwd. Both are
# strictly narrower than the old spelling's silent cwd trust.
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")")" && pwd)"
# Streamed stdin runs (curl ... | sudo bash, issue #405): $0 is the
# interpreter, not this script — readlink resolves it against the
# INVOKING cwd, so SCRIPT_DIR above is cwd-derived and every
# checkout-first lookup below (ui.sh through update-core.sh) would
# source whatever sibling files the cwd happens to sit next to, as
# root, with no vintage pinning. Detect the shape once, for the whole
# class of lookups (#433 hardening, same discriminator at all six
# #405 anchors): a streamed run's $0 IS the interpreter's own argv[0]
# — /proc/$$/cmdline's first field names exactly that, so a planted
# cwd FILE named like the interpreter no longer defeats the check
# (the #405 file probe alone resolved it to an existing file and
# re-opened the cwd trust). Without /proc the file probe remains the
# fallback (best effort, the pre-#433 surface).
_opk_stdin=false
# The || fallback keeps the no-/proc arm of the discriminator reachable:
# under bash+pipefail an unreadable /proc/$$/cmdline fails the tr member
# and errexit would kill the entry before the elif below (#479 a F1).
_opk_argv0="$(tr '\0' '\n' 2>/dev/null </proc/$$/cmdline | head -n 1)" || _opk_argv0=""
if [ -n "$_opk_argv0" ]; then
    if [ "$0" = "$_opk_argv0" ]; then
        _opk_stdin=true
    fi
elif ! [ -f "$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")" ]; then
    _opk_stdin=true
fi
# Binary-only mode (--only-binary) needs no kit FETCH — when running
# from the installed library, skip the self-fetch (and the per-file heal
# loop below, which would re-fetch the whole kit for the deployed
# layout). Since #346 wave 2 the phase functions live in
# sh/update-core.sh, so binary-only still needs that lib present next to
# this script or in $LIBDIR (the resolver below fails loud otherwise —
# run one full update first when upgrading from a pre-wave library).
# --binary-path ALONE does a full update PLUS the binary swap, so it must NOT
# skip the fetch (review 0.0.29: from the installed library it would have
# crashed the deploy section with FILES_ROOT=/usr/local/lib).
_opk_binonly=false
for _opk_a in "$@"; do
    case "$_opk_a" in
        --only-binary)
            _opk_binonly=true
            break
            ;;
    esac
done
# --binary-path pre-scan: a slashless operand is refused BEFORE the
# fetch block below, so the deployed layout (no local checkout — the
# self-fetch would run first) rejects the shape without its full
# self-update side effect. The parse loop's shape gate stays as the
# second belt: the arg-count check lives there, and checkout-shaped
# runs reject at parse either way.
_opk_prev_bp=""
for _opk_a in "$@"; do
    if [ "$_opk_prev_bp" = "--binary-path" ]; then
        case "$_opk_a" in
            */*) ;;
            *)
                echo "error: --binary-path requires a path containing a '/' — a bare""\
 name resolves through PATH for the probe but not for the gate and the copy;""\
 use ./name or an absolute path" >&2
                exit 1
                ;;
        esac
    fi
    _opk_prev_bp="$_opk_a"
done
# Stdin runs never trust the cwd-derived checkout test below (#405): a
# kit checkout adjacent to the invoking cwd would pass it spuriously
# and run an unpinned local vintage. The fetch re-pins the vintage
# (KIT_BASE_URL) and the re-exec gives the fetched copy a real $0.
if [ "$_opk_binonly" != true ] && { [ "$_opk_stdin" = true ] ||
    [ ! -f "$SCRIPT_DIR/../../../VERSION" ]; }; then
    echo "No local checkout — fetching kit files from $KIT_BASE_URL ..."
    # Direct call, NOT SCRIPT_DIR="$(fetch_kit)" — a subshell's variable
    # writes (incl. the _FETCH_TREE export below and the trap
    # registrations) never reach this shell (wave-f review).
    fetch_kit || {
        echo "error: Failed to fetch kit files from $KIT_BASE_URL" >&2
        exit 1
    }
    SCRIPT_DIR="$_FK_DIR"
    # A streamed update's stdin IS the script body (curl | sudo bash):
    # the prompt helpers must never fall back to reading it — they would
    # consume script bytes as the confirm answer and unknown input
    # silently resolves to the default y, an update without any consent
    # on the record (review 0.0.39b C6 closed this for install.sh; the
    # update path lacked it — 0.0.45c S8). See _ui_read in sh/ui.sh.
    # The arm covers EVERY fetch-side run, not only streamed ones
    # (#818 c U4/d U2): a deployed run without a local checkout
    # (SCRIPT_DIR in LIBDIR, no ../../../VERSION) takes the same arm —
    # its stdin is caller input, not script bytes, but headless it is
    # EOF or unsupervised, and the y default must not fire there
    # either.
    # Exported: the re-exec'd copy below inherits it.
    UI_NO_STDIN_FALLBACK=1
    export UI_NO_STDIN_FALLBACK
    # Do NOT continue executing this (installed, possibly older) copy: the
    # deploy below overwrites $LIBDIR/management/update.sh with the freshly fetched one,
    # which would replace the very file we are still running from. bash reads
    # a script incrementally, so a self-modifying script corrupts its parser
    # mid-run ("syntax error near unexpected token '('"). Re-exec the fetched
    # copy instead — its own overwrite of $LIBDIR/management/update.sh is then harmless.
    # exec replaces this shell, so the EXIT trap cannot fire here — hand the
    # fetched tree to the new process via the environment; its own cleanup
    # trap removes it on exit.
    export _FETCH_TREE
    exec bash "$SCRIPT_DIR/opencode-permissions-kit-lib/management/update.sh" "$@"
fi
# --only-binary skips the fetch by design, so a stdin run gets no
# fetch-and-re-exec to re-anchor SCRIPT_DIR: pin it to the DEPLOYED
# library (the installed vintage, root-owned) instead of the invoking
# cwd, and refuse loudly when nothing is installed — a cwd-sibling
# update-core.sh is not a substitute (#405).
if [ "$_opk_stdin" = true ] && [ "$_opk_binonly" = true ]; then
    if [ -f /usr/local/lib/opencode-permissions-kit/sh/update-core.sh ]; then
        # The DEPLOYED management dir on the flat library layout — a
        # stdin run then resolves exactly like a deployed run (every
        # checkout-first candidate misses, the LIBDIR fallbacks hit;
        # review a B1: the repo-layout path does not exist deployed).
        SCRIPT_DIR="/usr/local/lib/opencode-permissions-kit/management"
        # #818 e U2: this leg's stdin IS the streamed script body —
        # the fetch arm's guard rationale applies verbatim (the deploy
        # gate's confirm would otherwise consume script bytes as the
        # consent answer; the same class 0.0.45c S8 closed and waves
        # b/d re-closed on the other legs). The tty-first leg keeps
        # interactive streamed shells answering.
        UI_NO_STDIN_FALLBACK=1
        export UI_NO_STDIN_FALLBACK
    else
        echo "error: streamed --only-binary run found no installed kit library at" >&2
        echo "       /usr/local/lib/opencode-permissions-kit — install the kit first," >&2
        echo "       or run a full streamed update without --only-binary" >&2
        exit 1
    fi
fi
# The files/ root this update deploys from: SCRIPT_DIR is never exported
# (it cannot survive the exec -- the environment carries _FETCH_TREE and
# UI_NO_STDIN_FALLBACK across it, above), so after the fetch+re-exec the
# re-exec'd copy re-derives it at the top from its own $0:
# <fetch-tree>/files/opencode-permissions-kit-lib/management -- the
# CHECKOUT shape (#936; a real checkout run resolves the identical
# shape). ../.. is therefore the fetched files/ root -- or the
# checkout's.
FILES_ROOT="$(cd "$SCRIPT_DIR/../.." 2>/dev/null && pwd -P)"

# --- post-re-exec manifest context (issue #478) ---------------------------------
# fetch_kit above verifies per file when THIS copy fetched the tree. Two
# residual paths need the manifest resolved HERE, after the re-exec:
#   (a) the streamed/deployed flow: _fk_sums dies with the pre-exec
#       shell while the fetched manifest survives at the tree root;
#   (b) an older deployed update.sh fetched the tree without any
#       manifest and re-exec'd THIS copy -- the resolve step fetches
#       the manifest the old fetcher never pulled, and the tree verify
#       below checks the whole staged tree before anything deploys (the
#       issue #478 acceptance criterion). Scope (#493 b A1, measured
#       against TAGS): this works only when the old copy EXPORTED
#       _FETCH_TREE (first shipped in tag 0.0.40). Vintages 0.0.29
#       through 0.0.39 re-exec WITHOUT the export and are
#       indistinguishable from a manifest-less checkout (tarball
#       vintages share the shape), so their FIRST hop into the
#       verified era deploys unverified -- the update after it
#       verifies. (Vintages <= 0.0.28 cannot re-exec at all: they
#       predate the new layout and 404-abort before reaching it.)
#       Documented in docs/concepts/security-model.md.
# Checkout behavior (both directions, deliberate):
#   - a checkout WITH the committed repo-root SHA256SUMS resolves it
#     into _fk_sums: a heal re-fetch is then verified against the
#     LOCAL manifest (stale after local edits without `make sums` --
#     the heal aborts loudly on the mismatch; no tree verify runs).
#   - a checkout WITHOUT a manifest (a pre-manifest vintage, e.g. a
#     tarball) resolves nothing: a heal re-fetch stays unverified
#     (local trust), silently -- the one documented carve-out from
#     "verification is never silently skipped" (security-model.md).
# Either way no tree-wide verify runs for checkouts: a dirty checkout
# must not read as a corrupted fetch.
_fk_sums_resolve() {
    if [ "${KIT_SHA_VERIFY:-1}" = 0 ]; then
        return 0
    fi
    if [ -f "$FILES_ROOT/../SHA256SUMS" ]; then
        _fk_sums="$FILES_ROOT/../SHA256SUMS"
    elif [ -n "${_FETCH_TREE:-}" ]; then
        _kit_sha_probe || return 1
        _kit_sums_fetch "$_FETCH_TREE" || return 1
        _fk_sums="$_FETCH_TREE/SHA256SUMS"
    fi
    return 0
}
_fk_sums_resolve || {
    echo "error: cannot establish the SHA256SUMS verification context — aborting" >&2
    exit 1
}

# Whole-tree verification before any deploy phase runs (issue #478):
# covers trees an OLDER deployed fetcher staged unverified (the
# pre-manifest fetcher + re-exec window, case (b) above) and a channel
# that moved between an old fetch and this manifest. Fetch trees only
# -- the resolve block's checkout carve-out applies here too. The
# manifest paths are repo-root-relative and the fetch tree mirrors the
# repo root (files/ + VERSION), so `sha256sum -c` reads it in place;
# --quiet prints the failing lines only.
verify_fetched_tree() {
    [ -n "${_FETCH_TREE:-}" ] || return 0
    [ -n "${_fk_sums:-}" ] || return 0
    echo "Verifying fetched kit tree against SHA256SUMS ..." >&2
    if ! (cd "$_FETCH_TREE" && sha256sum -c --quiet SHA256SUMS); then
        echo "error: fetched kit tree failed the SHA256SUMS verification — aborting" >&2
        echo "       re-run the update (a channel that moved mid-fetch shows exactly this);" >&2
        echo "       do NOT disable verification here — the staged tree is not the released one" >&2
        return 1
    fi
    return 0
}

# Heal an incomplete fetched temp dir (see ensure_local_file above) before we
# touch any of the files. No-op for a real local checkout; skipped entirely
# for binary-only runs from the installed library.
if [ "$_opk_binonly" != true ]; then
    for f in $KIT_FILES; do
        [ "$f" = "VERSION" ] && continue
        ensure_local_file "$f"
    done
    # Plain statement on purpose (the phase-call idiom): under set -e a
    # failed verification aborts the update with the named errors above.
    verify_fetched_tree
fi
# Library runs have no ../VERSION — fall back to the installed stamp so the
# banner/summary show the real version (binary-only runs never re-stamp it).
# The empty-output case is closed explicitly: sed "succeeding" with no
# match would otherwise leave VERSION empty instead of "0.0.0"
# (review 0.0.39b Q3).
if [ "$_opk_binonly" != true ] && [ -f "$FILES_ROOT/../VERSION" ]; then
    # || true (pr-00429 a B2): an existing-but-unreadable file makes cat
    # fail — the bare assignment would die silently under set -e; the
    # || true routes it into the empty-content arm of the gate (named
    # abort with got '<empty>').
    VERSION="$(cat "$FILES_ROOT/../VERSION" 2>/dev/null)" || true
    # Shape gate (#376 B3, review #370 a B3): the fetched VERSION is
    # remote-mirror content that ends up re-stamped into install.conf
    # (sourced by root) — previously only non-empty was checked, while
    # sh/update-check.sh gates the same remote file to exactly x.y.z.
    # Fail closed on ANY deviation (empty, multi-line, suffixed, a
    # mirror's HTML error body) BEFORE anything is fetched onward or
    # deployed; the install.conf fallback below stays local,
    # root-owned input. Newline reject FIRST (the update-check.sh
    # two-step): grep -x alone would accept "1.2.3\njunk" — any single
    # fully-matching line passes -q, interior garbage rides along.
    _vsg_nl='
'
    case "$VERSION" in
        *"$_vsg_nl"*)
            echo "error: fetched VERSION file is malformed (multi-line, expected one x.y.z line) — aborting" >&2
            exit 1
            ;;
    esac
    if ! printf '%s\n' "$VERSION" | grep -qxE '[0-9]+\.[0-9]+\.[0-9]+'; then
        # Display twin (#1075 Tier A pr 2): the fetched VERSION is network
        # content rendered raw in the refusal — the C0+DEL value idiom (the
        # operator must read back what came down the wire), printf-side
        # renderer because backslash survives the strip (#1083 a A1). The
        # <empty> placeholder is printable and passes the strip unchanged.
        _ver_show="$(printf '%s' "${VERSION:-<empty>}" | tr -d '\000-\037\177')"
        printf '%s\n' "error: fetched VERSION file is malformed (expected x.y.z, got '$_ver_show') — aborting" >&2
        exit 1
    fi
else
    # || true (pr-00429 a B1, the :96-98 pattern): with pipefail the sed
    # failure on a missing/unreadable install.conf must not abort — the
    # old chain's `|| echo "0.0.0"` protected exactly this arm, and the
    # preflight's named "Not installed yet" die (not a silent rc 1
    # before the banner) is the contract.
    VERSION=$(sed -n 's/^VERSION=//p' "$INSTALL_CONF" \
        2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//" || true)
    [ -n "$VERSION" ] || VERSION="0.0.0"
    # The stamp prints SANITIZED (the bin/opk F23 sibling, #870 b M1):
    # the floor gate validates only the SUFFIX-STRIPPED stamp
    # (${2%%-*}) — junk after the first hyphen (a CR-edited
    # "0.0.42-rc1" stamp) passes the floor and would reach the
    # banner/Kit rows raw. Every byte outside the charset becomes '?',
    # the same at-source placement the other entry scripts carry.
    VERSION="$(printf '%s' "$VERSION" | tr -c 'A-Za-z0-9_.-' '?')"
fi
LIBDIR="/usr/local/lib/opencode-permissions-kit"
CONFDIR="/etc/opencode-permissions-kit"
PROJECTS_CONF="$CONFDIR/projects.conf"

# === Shared UI helpers ===
# Checkout copy first, then the deployed library; a plain fallback keeps
# update.sh working on an install whose library predates ui.sh entirely.
# A PRESENT-but-older ui.sh (partial update, mid-deploy state) is a
# different case: the fallback stubs never fire, the bare ui_* calls
# rc-127 under set -e — the cryptic mid-run abort the core guard below
# exists to prevent. The used-set guard after the block refuses that
# state BEFORE any phase runs (#456, the #455 a Q1 mechanism); on the
# fallback path it passes vacuously (the stub set below is complete for
# the list).
UI_LIB=""
# -r joins -f on every candidate gate below (#946, the sibling-loop
# shape; #1172 U4, the pr-01165 round-1 finding): a found-but-unreadable
# (mode-000, interrupted-deploy) copy used to pass and kill dash raw at
# the source (rc 2) before any named refusal.
for _cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/ui.sh" "$LIBDIR/sh/ui.sh"; do
    if [ -f "$_cand" ] && [ -r "$_cand" ]; then
        UI_LIB="$_cand"
        break
    fi
done
if [ -n "$UI_LIB" ]; then
    . "$UI_LIB"
else
    # Every row with an interpolated operand renders through printf '%s\n'
    # with the whole line as ONE argument (#953, the bin/opk fallback
    # twin): dash echo re-materializes backslash sequences in the
    # operand — the #925 D7 class — printf never interprets it. The
    # constant prefixes stay verbatim (no label normalization here); the
    # bare echo spacers are constant text; ui_kv keeps its two-argument
    # %-14s format (already printf — equally safe, differently shaped).
    # Channels mirror sh/ui.sh (#978): every severity renders on stdout
    # like the renderer it stands in for. The old ui_error >&2 was a
    # fossil of the pre-restyle `die() { echo … >&2; exit 1; }` it
    # replaced (5912827f) — the channel was copied from the replaced
    # code, never checked against the renderer (config.sh/update.sh/
    # bin/opk aligned in one sweep).
    ui_info() { printf '%s\n' "  info     $1"; }
    ui_success() { printf '%s\n' "  success  $1"; }
    ui_warn() { printf '%s\n' "  warn     $1"; }
    ui_error() { printf '%s\n' "  error    $1"; }
    ui_detail() { printf '%s\n' "     $1"; }
    ui_section() {
        echo ""
        printf '%s\n' "  --- $1 ---"
        echo ""
    }
    ui_banner() {
        echo ""
        printf '%s\n' "  opencode permissions kit  v${1:-}"
        echo ""
    }
    ui_kv() { printf '  %-14s %s\n' "$1" "$2"; }
    # 0.0.45d W4 (historical): the body's confirm() used to call
    # ui_confirm — without a stub a ui.sh-less update died rc 127 at
    # the confirm prompt instead of failing with a re-deploy hint
    # (0.0.45c C9 fixed the same class in config.sh; the C9 sweep
    # missed this fallback). Since #818 a U2 the deploy gate's
    # confirm() is self-contained (its refusal path must not depend
    # on the library), but the stub stays: it is the loud-fail shape
    # for every OTHER ui_confirm consumer a ui.sh-less update can
    # reach, and the pairing guard below lists the name.
    # Loud-fail stub: non-interactive paths keep working, the one
    # prompt fails with a message instead of "command not found".
    _ui_no_prompt() {
        echo "error: this prompt needs sh/ui.sh — library too old, re-deploy with 'sudo opk update'" >&2
        return 1
    }
    ui_confirm() { _ui_no_prompt; }
    UI_GREEN=''
    UI_RED=''
    UI_YELLOW=''
    UI_CYAN=''
    UI_BLUE=''
    UI_NC=''
fi

# UI used-set guard (#456): the resolver above accepts a checkout or
# deployed ui.sh; this closes the present-but-skewed twin the fallback
# stubs cannot catch (they fire only when NO ui.sh was found). The list
# is every ui function the entry AND update-core call — pinned BEFORE
# any phase runs, like update_pairing_guard below: a mid-update rc 127
# aborts set -e cryptically after earlier phases already ran. The
# test-suite riders enforce both directions; the fallback stub block
# above must stay complete for this list (its own rider).
update_ui_pairing_guard() {
    for _uup in ui_info ui_success ui_warn ui_error ui_detail \
        ui_section ui_banner ui_kv ui_confirm; do
        command -v "$_uup" >/dev/null 2>&1 || {
            # Display twin (#1076 pr 2 — the class comment at the _ksf_base
            # row): $_uup iterates this hardcoded kit function list —
            # C0+DEL, echo ok, vacuous-today.
            _uup_disp="$(printf '%s' "$_uup" | tr -d '\000-\037\177')"
            echo "error: function '$_uup_disp' missing from ui.sh — version-skewed (older or truncated), aborting" >&2
            return 1
        }
    done
}
update_ui_pairing_guard || exit 1

# === Audit log ===
# Best-effort shared logger (/var/log/opencode-permissions-kit/). Covers all
# three run modes: repo checkout, streamed temp dir, installed library.
log() { :; }
for cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/log.sh" "$LIBDIR/sh/log.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$cand" ] && [ -r "$cand" ]; then
        . "$cand"
        break
    fi
done

# install.conf is resolved at the top, before the first stamp read (see
# the OPK_INSTALL_CONF seam note there). (upgrade floor 0.0.29: the
# canonical path always exists)

# Shared symlink-safe privileged-write helper (review 0.0.39g S1) +
# agent-home link gates (review 0.0.39h F1/F2): the tui.json refresh and
# sync_tui_registration below write into the AGENT-owned
# ~/.config/opencode — root cp/chown must never follow a planted symlink
# there, and a linked PARENT (~/.config, ~/.config/opencode) must never
# redirect the writes. Sourced EARLY (moved from the tui.json section,
# 0.0.39h): sync_tui_registration also runs from the binary-upgrade
# section above that old point. Same lookup order as ui.sh.
_swl=""
for _swl_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/staged-write.sh" "$LIBDIR/sh/staged-write.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_swl_cand" ] && [ -r "$_swl_cand" ]; then
        . "$_swl_cand"
        _swl="$_swl_cand"
        break
    fi
done
[ -n "$_swl" ] || staged_write() {
    echo "error: staged_write unavailable (staged-write.sh missing)" >&2
    return 1
}
# Old-library fallback (pre-0.0.39h deployed copy): no walker yet —
# since issue #1011 (2026-12-20) the stub fails CLOSED (the install
# twin's idiom), REVERSING the fail-open verdict this block recorded
# through #662 S1. The precondition analysis stands: the stub arms only
# on a legacy (<0.0.39h — only 0.0.39g ever shipped staged_write
# without the walker — the weeks-old alpha cohort, shrinking with every
# update) or truncated deployed lib, and the ops behind the update-side
# gates (the tui.json refresh, sync_tui_registration,
# tui_plugin_sync_user) are kit-side fixed-path mkdir/ln/chown/rm -rf,
# the staged_write family (cp/chown/chmod/mv on a staged temp) and the
# kit-owned tui-register.py via python3 -I (agent-home paths only as
# data operands, #249 guards the interpreter env) — no root exec of
# agent content; since #986 the same gates also sit under the rc-hook
# heal loop's root sed/tee writes at developer-home rc paths
# (kit-constant bytes, leaf-gated). What changed the weighing: the
# earlier decline priced fail-closed as a root-run semantics change
# (both e2e suites) against a "near-dead path" — but the near-dead
# premise read the arm case as a broken download, and no half-loaded
# file can ever sit at the deployed path (every fetch lands on a temp
# name and flips atomically). The realistic arm is an OLD-VINTAGE or
# truncated deployed staged-write.sh, and the walker gates guard only
# the WRITE arms (rc-hook writes, the binary source arm, theme
# ownership, TUI registration) — not the file deploy itself: a run with
# the stub armed still deploys the new staged-write.sh, the gated
# writes skip loudly (every update-flow consumer carries the "gate was
# unavailable — fix: sudo opk update" row), and run 2 sources the real
# walker and everything runs — two-run convergence with visible error
# rows instead of one run that writes into user files UNVERIFIED while
# reporting success. A fetched/streamed run re-execs from the fresh
# tree (walker present); the deployed-only shapes (stdin --only-binary,
# direct deployed invocation) hit the LIBDIR fallback — current libs
# carry the walkers there too. The vintage bounds are PER-WALKER: the
# agent walker arrived with the 0.0.39h wave, so the agent stub arms
# only on the <0.0.39h cohort named above; the dev walker shipped much
# later, at 0.1.0 (#960) — a deployed staged-write.sh from the
# 0.0.39h-era..pre-0.1.0 span carries agent_home_sane but NOT
# dev_home_sane, so the dev stub arms on that whole span too.
# Visibility residual (pr-01139 a R5): the tui-plugin legs' consumer
# rows are audit-file-only (log() writes the kit log, never stderr) —
# terminal-side those two legs show this stub's stderr line alone; the
# "fix: sudo opk update" hint for them sits in the audit log.
command -v agent_home_sane >/dev/null 2>&1 || agent_home_sane() {
    echo "error: agent_home_sane unavailable (staged-write.sh incomplete)""\
 — link gate closed, gated writes skip loudly" >&2
    return 1
}
# dev_home_sane (issue #960): the developer-side twin walker, same
# lookup order and — since #1011 — the same fail-closed stub contract
# as the agent_home_sane stub above (that block names the precondition
# family and the two-run rationale). The boundary notes from the
# fail-open era stand: the "writes above still refuse via staged_write
# itself" backstop covers the dev-theme arms too — they route through
# staged_write (the mv replaces a planted leaf link, never follows
# it) — but the DEV-side CHAIN gate is this walker: a planted parent
# link redirects the staged mv into its target (rename follows linked
# components). Under the old stubbed-open walker that risk stayed
# gated only by the leaf [ -L ] skips; the fail-closed refusal covers
# the whole chain loudly instead.
command -v dev_home_sane >/dev/null 2>&1 || dev_home_sane() {
    echo "error: dev_home_sane unavailable (staged-write.sh incomplete)""\
 — link gate closed, gated writes skip loudly" >&2
    return 1
}

# Shared sudoers pipeline (render + visudo validation + install): one
# implementation for install.sh, config.sh and update.sh. Same lookup
# order as staged-write.sh.
_sdl=""
for _sdl_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/sudoers-deploy.sh" "$LIBDIR/sh/sudoers-deploy.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_sdl_cand" ] && [ -r "$_sdl_cand" ]; then
        . "$_sdl_cand"
        _sdl="$_sdl_cand"
        break
    fi
done
[ -n "$_sdl" ] ||
    sudoers_deploy() {
        echo "error: sudoers_deploy unavailable (sudoers-deploy.sh missing)" >&2
        return 1
    }

# Shared binary hardening (chown root:<group> best-effort + the
# load-bearing chmod 750, fail-loud): one implementation for
# install.sh and update.sh. Same lookup order as staged-write.sh.
_sbl=""
for _sbl_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/secure-binary.sh" "$LIBDIR/sh/secure-binary.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_sbl_cand" ] && [ -r "$_sbl_cand" ]; then
        . "$_sbl_cand"
        _sbl="$_sbl_cand"
        break
    fi
done
[ -n "$_sbl" ] ||
    secure_binary() {
        echo "error: secure_binary unavailable (secure-binary.sh missing)" >&2
        return 1
    }
# Availability-guarded like kit_link_owned below (pr-01110 b B9): the
# $_sbl load flag skips these stubs when a PRE-0.0.49b deployed library
# (secure_binary present, copy_*_atomic not) was the sourced candidate —
# the claims then rc-127 into their callers' die with the shell's
# "not found" as the only diagnostic instead of this named cause.
command -v copy_binary_atomic >/dev/null 2>&1 ||
    copy_binary_atomic() {
        echo "error: copy_binary_atomic unavailable (secure-binary.sh missing)" >&2
        return 1
    }
command -v copy_file_atomic >/dev/null 2>&1 ||
    copy_file_atomic() {
        echo "error: copy_file_atomic unavailable (secure-binary.sh missing)" >&2
        return 1
    }
# kit_link_owned stub (install.sh's #456 used-set arm twin): update-core
# asks it before claiming /usr/local/bin/opencode, opk and the legacy
# alias name (issue #933 S1). Fail-CLOSED policy-gate semantics — when
# the probe is unavailable the only safe answer is "not owned" (rc 1),
# so the claim skips loud and a foreign file can never be unlinked
# through a missing gate. Guarded by AVAILABILITY, not the $_sbl load
# flag (pr-01110 a F4): a sourced PRE-WAVE deployed library sets $_sbl
# without defining this function, so a load-flag guard would leave the
# claims rc-127ing into the skip rows; the stub answers LOUD (the
# agent_home_sane family shape) instead of silently.
command -v kit_link_owned >/dev/null 2>&1 || kit_link_owned() {
    echo "error: kit_link_owned unavailable (secure-binary.sh incomplete)""\
 — bin-name claim gates closed, claims skip loudly" >&2
    return 1
}

# Shared library deployment manifest (what ships into $LIBDIR, from
# ONE list — install.sh deploys through it too). Same lookup order as
# staged-write.sh.
_dll=""
for _dll_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/deploy-lib.sh" "$LIBDIR/sh/deploy-lib.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_dll_cand" ] && [ -r "$_dll_cand" ]; then
        . "$_dll_cand"
        _dll="$_dll_cand"
        break
    fi
done
[ -n "$_dll" ] ||
    lib_deploy() {
        echo "error: lib_deploy unavailable (deploy-lib.sh missing)" >&2
        return 1
    }
# Core-called sibling (#456 stub sweep, the never-shadow fail-safe
# update-core's own xdg_open_real_exists stub carries): update-core asks
# deploy-lib whether the xdg-open shim is needed — when the probe is
# unavailable the only safe answer is "no" (rc 1): a withheld shim
# degrades browser opening, a wrong one shadows a real xdg-open for
# every other user.
command -v xdg_shim_needed_for >/dev/null 2>&1 || xdg_shim_needed_for() { return 1; }

# Shared TUI 2.x plugin registration (per-user plugin-dir sync): one
# implementation for update.sh's sync_tui_registration and install.sh
# Step 8c. Same lookup order as staged-write.sh.
_tpl=""
for _tpl_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/tui-plugin.sh" "$LIBDIR/sh/tui-plugin.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_tpl_cand" ] && [ -r "$_tpl_cand" ]; then
        . "$_tpl_cand"
        _tpl="$_tpl_cand"
        break
    fi
done
[ -n "$_tpl" ] ||
    tui_plugin_sync_user() {
        echo "error: tui_plugin_sync_user unavailable (tui-plugin.sh missing)" >&2
        return 1
    }

# Shared git presence/version check (soft floor, issue #118): same
# advisory as install.sh's pre-flight — #116 surfaced during `opk
# update`, so the upgrade path warns here too. No-op stub keeps an
# old-library update running when neither copy is around (the check is
# advisory by design, see git-check.sh's header). Same lookup order as
# staged-write.sh.
_tgc=""
for _tgc_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/git-check.sh" "$LIBDIR/sh/git-check.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_tgc_cand" ] && [ -r "$_tgc_cand" ]; then
        . "$_tgc_cand"
        _tgc="$_tgc_cand"
        break
    fi
done
[ -n "$_tgc" ] || git_check_report() { :; }

# git-protection core (#704 O4): the update's consent phase
# (update-core.sh, update_git_protection_consent) runs the layout's
# reheal+adopt+nail pass as root. Checkout-first like every helper above; the
# file is definitions-only, so a no-op here stays safe — the phase
# skips with a visible row when the lib is absent (a pre-#704 checkout
# serving an older deployed lib) and refuses loud when present-but-
# skewed (its own used-set guard).
GIT_PROTECTION_CORE=""
for _gpc_cand in "$FILES_ROOT/opencode-permissions-kit-lib/sh/git-protection-core.sh" \
    "$LIBDIR/sh/git-protection-core.sh"; do
    # -r joins -f (#946, the sibling-loop shape; #1172 U4).
    if [ -f "$_gpc_cand" ] && [ -r "$_gpc_cand" ]; then
        GIT_PROTECTION_CORE="$_gpc_cand"
        break
    fi
done

# Conf keys by single-key extraction, never a whole-file source (#973
# sweep site, the #967 D9/U7 class close — this reader whole-file
# sourced the conf beyond both issues' named inventories): sourced
# bytes are SHELL — a metachar line executed in this update run, a
# $-expansion line aborted this set -eu command, and a caller-exported
# key survived a conf that lacks it. The pre-inits are the
# not-stamped shape; the extraction assigns each key what the conf
# stamps. The old save/restore dance around VERSION died with the
# source: the repo's freshly-read VERSION can no longer be clobbered
# by the conf's old stamp. OPENCHAMBER_POLICY rides the same
# extraction — update-core's opt-in gate reads it as a variable
# (the 12k e2e drive caught its absence). Idiom mirror:
# sh/handover-core.sh _ho_getconf (last stamp wins, quotes stripped —
# the #786 class gate).
DEFAULT_USER=""
OPENCODE_USER="opencode"
OPENCODE_GROUP=""
INSTALLED_VERSION=""
OPENCHAMBER_POLICY=""
_upd_get() { sed -n "s/^$1=//p" "$INSTALL_CONF" 2>/dev/null | tail -1 | sed "s/^['\"]//;s/['\"]\$//"; }
if [ -f "$INSTALL_CONF" ]; then
    INSTALLED_VERSION="$(_upd_get VERSION)"
    _upd_v="$(_upd_get DEFAULT_USER)"
    [ -n "$_upd_v" ] && DEFAULT_USER="$_upd_v"
    _upd_v="$(_upd_get OPENCODE_USER)"
    [ -n "$_upd_v" ] && OPENCODE_USER="$_upd_v"
    _upd_v="$(_upd_get OPENCODE_GROUP)"
    [ -n "$_upd_v" ] && OPENCODE_GROUP="$_upd_v"
    _upd_v="$(_upd_get OPENCHAMBER_POLICY)"
    [ -n "$_upd_v" ] && OPENCHAMBER_POLICY="$_upd_v"
    unset _upd_v
fi
DEFAULT_USER="${DEFAULT_USER:-${SUDO_USER:-$(whoami)}}"
# Shape-gate the conf value (#243 e X1 mirror, pr-00263 a F2b): the
# conf is root-owned but hand-editable; a shape-invalid value feeds the
# id check, the sudo -u hop and the ddev-handover argv over the
# projects.conf roots below — fall back to the canonical literal,
# loudly; the WARN is sanitized (pr-00263 a F9 class).
case "$OPENCODE_USER" in
    '' | *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _ou_bad="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid OPENCODE_USER value in install.conf ('$_ou_bad') — falling back to 'opencode'" >&2
        OPENCODE_USER=opencode
        ;;
esac
# The DEFAULT_USER twin (#896 S3 sibling, the sourced-pipeline site —
# the un_developer_user_gate contract): a shape-invalid developer name
# has no canonical literal — it EMPTIES with a sanitized WARN. The
# downstream consumers then take their designed empty arms (pr-00900
# b C2 names the exact arm map): the sudoers re-deploy refuses the
# empty value loud; the shell-startup section and the tui theme block
# warn on the console; the tui registration skip logs to the audit
# file; the ddev handover leg and the deny-all block skip without
# their own row — the WARN here is the announcement for those.
case "$DEFAULT_USER" in
    *[!A-Za-z0-9_.-]* | [.-]* | *[.])
        _du_bad="$(printf '%s' "$DEFAULT_USER" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "WARN: invalid DEFAULT_USER value in install.conf ('$_du_bad') — developer-addressed steps will skip" >&2
        DEFAULT_USER=""
        ;;
esac
# Developer home via getent (issue #192, the 0.0.44a V14 class in the
# sibling management scripts). REQUIRED (issue #1047): the old
# /home/$DEFAULT_USER fallback provisioned developer-side config into a
# guessed directory under a success banner (#958 class) — an unusable
# getent or an unresolvable user refuses this update instead, with the
# named cause. The conf-gate-emptied DEFAULT_USER keeps its designed
# arm (the developer-addressed sections take their designed skip arms
# below — the WARN above is the announcement, pr-00900 b C2's map):
# DEFAULT_HOME stays empty for them, no refusal here. The user name
# renders raw in the rows: the shape gate above EMPTIED the value for
# anything outside A-Za-z0-9_.- (invalid names never reach this
# block), so nothing invalid renders raw.
DEFAULT_HOME=""
if [ -n "$DEFAULT_USER" ]; then
    # Health gate BEFORE the by-name resolution — the
    # install_dev_home_resolve twin posture (issue #1205): the probe
    # carries the absolute-value gate (the #1120 family shape — command
    # -v output is operator-influenced via PATH; only an ABSOLUTE path
    # feeds the [ -x ] probe), so a broken or cwd-planted getent never
    # executes below and the refusal fires fail-closed.
    _uh_bin="$(command -v getent 2>/dev/null || true)"
    _uh_ok=0
    case "$_uh_bin" in
        /*) [ -x "$_uh_bin" ] && _uh_ok=1 ;;
    esac
    if [ "$_uh_ok" -eq 0 ]; then
        printf '%s\n' "error: getent is required but not installed or not executable — the kit resolves""\
 every user home through it. Install the getent provider (Debian/Ubuntu:""\
 the libc-bin package) and re-run 'sudo opk update'." >&2
        exit 1
    fi
    DEFAULT_HOME="$(getent passwd "$DEFAULT_USER" 2>/dev/null | cut -d: -f6 || true)"
    if [ -z "$DEFAULT_HOME" ]; then
        printf '%s\n' "error: cannot resolve the home of '$DEFAULT_USER' — no passwd entry or an empty""\
 home field. The developer-side provisions would have no target directory;""\
 fix the passwd entry (usermod -d) and re-run 'sudo opk update'." >&2
        exit 1
    fi
fi

# --- upgrade floor: >= 0.0.29 -------------------------------------------------
# Updates are only supported from 0.0.29 onwards (pre-0.0.29 vintages are
# retired alpha-era installs). Compare numerically: major*1000000 + minor*1000 + patch.
floor_check() {
    # Shape-validate BOTH stamps before any arithmetic (#822 U1; #838 a A1):
    # the %%-* split below strips hyphenated pre-release suffixes on
    # purpose ("1.0.0-rc1"), but every other non-triple shape fed raw
    # arithmetic and died per interpreter — dash whole-shell ("Illegal
    # number"), bash whole-script via set -u ("unbound variable") — a
    # DIGIT-LEADING suffix stamp ("0.1.0rc1") aborted only this
    # comparison's if-statement so a below-floor version UPDATED anyway,
    # and a ZERO-PADDED triple ("0.0.08") passes a plain digits-regex
    # and hits the octal-invalid arithmetic — where bash FAILED OPEN
    # (the error aborts only the guard's if-statement: a below-floor
    # update proceeded, rc 0, re-probed #838 b E1) and dash died
    # whole-shell. The gate therefore rejects leading zeros per component
    # too ("0" alone stays legal). Malformed input refuses loud (rc 1
    # fires the caller's refuse arm; the hint names the stamp,
    # sanitized — the F9 class; the caller's own ui_error line
    # sanitizes separately, see its extraction below).
    _fv="${1%%-*}" _av="${2%%-*}"
    _fc_bad=""
    printf '%s\n' "$_fv" | grep -qE '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' || _fc_bad="$1"
    printf '%s\n' "$_av" | grep -qE '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' || _fc_bad="$_fc_bad $2"
    if [ -n "$_fc_bad" ]; then
        _fc_show="$(printf '%s' "$_fc_bad" | tr -c 'A-Za-z0-9_.-' '?')"
        echo "error: malformed version stamp ('$_fc_show') — floor comparison refused" >&2
        echo "  a stamp must be major.minor.patch (digits, two dots, no leading" >&2
        # Display twin (#1076 pr 2 — the class comment at the _ksf_base
        # row; A4): $INSTALL_CONF is the kit-computed conf path.
        _install_conf_disp="$(printf '%s' "$INSTALL_CONF" | tr -c 'A-Za-z0-9_./-' '?')"
        echo "  zeros); fix VERSION in $_install_conf_disp or re-run install.sh" >&2
        return 1
    fi
    _f1=${_fv%%.*}
    _rest=${_fv#*.}
    _f2=${_rest%%.*}
    _f3=${_rest#*.}
    _a1=${_av%%.*}
    _rest=${_av#*.}
    _a2=${_rest%%.*}
    _a3=${_rest#*.}
    _f1=${_f1:-0}
    _f2=${_f2:-0}
    _f3=${_f3:-0}
    _a1=${_a1:-0}
    _a2=${_a2:-0}
    _a3=${_a3:-0}
    [ $((_a1 * 1000000 + _a2 * 1000 + _a3)) -ge $((_f1 * 1000000 + _f2 * 1000 + _f3)) ]
}
if [ -f "$INSTALL_CONF" ]; then
    if [ -z "$INSTALLED_VERSION" ] || ! floor_check "0.0.29" "$INSTALLED_VERSION"; then
        # The stamp prints SANITIZED (hand-edited conf bytes — the F9
        # class, #838 a A2): control bytes become '?' before the line
        # reaches the transcript; a shape-refused but charset-clean
        # stamp ("0.0.08") shows as the user wrote it.
        _uv_show="$(printf '%s' "${INSTALLED_VERSION:-unknown}" | tr -c 'A-Za-z0-9_.-' '?')"
        ui_error "Unsupported upgrade path: installed kit version is '$_uv_show'."
        echo ""
        echo "  Updates are only supported from kit 0.0.29 onwards (earlier"
        echo "  installs predate the current kit layout). Re-run install.sh instead:"
        echo "    curl -fsSL https://raw.githubusercontent.com/steffenmaechtel""\
/opencode-permissions-kit/stable/files/install.sh | sudo env KIT_BRANCH=stable bash"
        echo ""
        exit 1
    fi
fi

YES=false
REFRESH=false
BINARY_UPDATE=false
ONLY_BINARY=false
BINARY_PATH=""
UPGRADE_MAJOR=""
UPGRADE_VERSION=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --yes | -y) YES=true ;;
        --refresh) REFRESH=true ;;
        --binary) BINARY_UPDATE=true ;;
        --only-binary)
            # issue #24: skip every kit step, only upgrade the binary
            ONLY_BINARY=true
            BINARY_UPDATE=true
            ;;
        --binary-path)
            [ "$#" -ge 2 ] || {
                echo "error: --binary-path requires a file path" >&2
                exit 1
            }
            # Shape gate: a slashless operand PATH-resolves for the
            # --version probe while the source gate and the copy see the
            # cwd-relative file — the verification signal would come from
            # different bytes than the gated and deployed ones. Refuse the
            # bare-name shape at parse; ./name and absolute paths pass.
            case "$2" in
                */*) ;;
                *)
                    echo "error: --binary-path requires a path containing a '/' — a bare""\
 name resolves through PATH for the probe but not for the gate and the copy;""\
 use ./name or an absolute path" >&2
                    exit 1
                    ;;
            esac
            BINARY_UPDATE=true
            BINARY_PATH="$2"
            shift
            ;;
        --channel)
            # consumed by the pre-scan above (before the self-fetch);
            # accepted here so it never reaches the unknown-option trap
            [ "$#" -ge 2 ] ||
                {
                    echo "error: --channel requires a ref (stable, master, a feature branch, or a tag)" >&2
                    exit 1
                }
            shift
            ;;
        --major)
            # issue #99: switch the opencode major (1 <-> 2); without it
            # upgrades stay within the current major
            [ "$#" -ge 2 ] || {
                echo "error: --major requires a number (1 or 2)" >&2
                exit 1
            }
            case "$2" in
                1 | 2) UPGRADE_MAJOR="$2" ;;
                *)
                    echo "error: --major must be 1 or 2" >&2
                    exit 1
                    ;;
            esac
            shift
            ;;
        --version)
            # issue #99: pin an exact opencode version; the download
            # channel follows the version prefix (2.* npm, 1.x GitHub)
            [ "$#" -ge 2 ] || {
                echo "error: --version requires an opencode version (e.g. 2.0.11)" >&2
                exit 1
            }
            UPGRADE_VERSION="$2"
            shift
            ;;
        -h | --help)
            cat <<EOF
opencode permissions kit -- update.sh  v$VERSION
Re-deploys the kit on an already-installed system. Asks one confirmation
question unless --yes is given (tty-less streamed runs without --yes fail
the prompt loudly instead of reading script bytes — 0.0.45c S8).
Usage: ./update.sh [--yes] [--refresh] [--binary] [--only-binary] [--binary-path <file>]
                  [--channel <ref>] [--major 1|2] [--version <ver>]
  --yes            skip the confirmation prompt
  --refresh        also re-apply the group baseline (chgrp/setgid/default ACLs)
  --binary         also upgrade the opencode binary to the latest release
                   of the CURRENT major (never crosses majors)
  --only-binary    skip every kit step, ONLY upgrade the opencode binary
  --binary-path    install the given binary file instead of downloading
                   (a path containing a '/' is required — a bare name is
                   refused; executed at most once — as the opencode user —
                   to verify it runs; refused sources never run)
  --channel        switch the tracking ref for this and every future update
                   (stable, master, a feature branch, or a pinned tag)
  --major          switch the opencode major: 1 or 2 (default: stay on the
                   current major; the TUI registration flips with it)
  --version        upgrade to exactly this opencode version (channel by
                   prefix: 2.* from npm, 1.x from GitHub)
Environment:
  KIT_GITDIR_STORAGE=none    skip the one-time git-protection storage
                             question on unattended updates;
                             an absolute path configures it without
                             asking (automation opt-in)
EOF
            exit 0
            ;;
        *)
            # Display twin (#1075 Tier A pr 2): operator argv in the refusal
            # — the C0+DEL value idiom (faithful multi-word display),
            # printf-side renderer (#1083 a A1 backslash rationale).
            _upd_opt_show="$(printf '%s' "$1" | tr -d '\000-\037\177')"
            printf '%s\n' "error: unknown option: $_upd_opt_show" >&2
            exit 1
            ;;
    esac
    shift
done

banner() {
    ui_banner "$VERSION" "update — channel '$KIT_BRANCH' — re-deploys the kit, keeps your configuration"
}

die() {
    ui_error "$*"
    exit 1
}

confirm() {
    # Convention: agent/conventions.md — [Y/n] default capital,
    # Enter accepts it, y/yes/n/no case-insensitive.
    # The y default is deliberate (#428 disposition, uniform with
    # install-core.sh's re-configure ask): `opk update` is an explicit
    # invocation whose yes IS the command's purpose — this prompt is
    # its final confirmation, so "no" is the surprising answer (it
    # leaves the declared intent half-done). The conventions' carve-
    # out applies ("y only where no is the surprising/riskier
    # answer", agent/conventions.md "Interactive prompts", like the
    # audit-log deletion): the action touches kit-owned files only —
    # the message itself promises configs stay untouched — and
    # unattended runs pass --yes and never see it.
    [ "$YES" = true ] && return 0
    # #818 a U2: a headless checkout-run (ssh -n, cron, CI — no
    # controlling terminal, stdin already at EOF) used to resolve this
    # y-default gate without anyone seeing the prompt: _ui_read's
    # /dev/tty leg fails, the stdin fallback reads EOF, and the empty
    # answer resolves to the default — a root re-deploy with no
    # consent on record. The checkout leg refuses loud here: an
    # answer that never arrived is not consent. The legs keep their
    # contracts — a tty answers interactively (including streamed
    # shells: curl|bash keeps its controlling tty, 0.0.39b C6), the
    # UI_NO_STDIN_FALLBACK var set by the streamed arm refuses BEFORE
    # any stdin read (stdin is script bytes there, #818 b U1), piped
    # stdin with actual bytes (tests, CI feeding answers, no tty)
    # answers, an empty piped line is Enter (the default), only
    # EOF-with-no-tty aborts. Self-contained on purpose: no
    # ui_confirm dependency in the refusal paths.
    printf '  %s [Y/n] ' "$1" >&2
    # stderr-first redirect order (#1009): the /dev/tty read fails on a
    # tty-less run — redirections apply left-to-right, so the trailing
    # 2>/dev/null spelling would leak the shell's own open error line.
    if read -r _uc_ans 2>/dev/null </dev/tty; then
        :
    elif [ "${UI_NO_STDIN_FALLBACK:-}" = "1" ]; then
        # #818 b U1: the streamed arm's stdin IS the script body — a
        # stdin fallback here consumes script bytes as the answer and
        # unknown input resolves to the y default: a root re-deploy
        # consented from source text (the 0.0.45c S8 class, reopened
        # when this gate went self-contained). The arm covers every
        # fetch-side run — streamed AND deployed without a local
        # checkout (#818 c U4): both carry the var, both must
        # refuse. A controlling tty still answers (the 0.0.39b C6
        # design: prompts survive curl|bash shells).
        printf '  error     no terminal available for the deploy confirmation —\n' >&2
        printf '            update gate: re-run with --yes, or answer from a tty\n' >&2
        exit 1
    elif ! read -r _uc_ans; then
        printf '  error     no terminal for the deploy confirmation and stdin is at EOF —\n' >&2
        printf '            consent gate: re-run with --yes, or answer from a tty\n' >&2
        exit 1
    fi
    _uc_ans=$(printf '%s' "$_uc_ans" | tr '[:upper:]' '[:lower:]' | tr -d '\r')
    # \r stripped (#818 c U6): read's IFS trim covers space/tab but
    # not carriage returns — a CRLF piped decline `n\r` was unknown
    # input and resolved to the y default (an explicit decline
    # consenting a root re-deploy, against conventions' trimming
    # promise). ui_confirm/ui_menu carry the same strip since
    # #818 d T3, prompt_yn since #818 e U1 — the class is closed
    # kit-wide.
    [ -z "$_uc_ans" ] && _uc_ans="y"
    case "$_uc_ans" in
        y | yes) return 0 ;;
        n | no) return 1 ;;
        *) return 0 ;;
    esac
}

# --- phase logic: sh/update-core.sh (issue #346, wave 2) -----------------------
# Every phase section below lives in the sourced lib — checkout-first
# like status.sh's status-core.sh (a checkout update.sh runs its own
# phases; an older deployed lib could predate one). A deployed run
# resolves both candidates to the same path, so a missing lib is a
# broken kit (issue #165 class): loud error, no silent phase drops.
UPDATE_CORE="$SCRIPT_DIR/../sh/update-core.sh"
# -r joins -f (#946, the resolver class; #1172 U4, the pr-01165 round-1
# finding): a mode-000 copy used to pass the -f gate and kill dash raw
# at the source (rc 2) before any named refusal. The candidate switch
# reassigns the variable BEFORE the diagnostics below — the elif/else
# rows name the RESOLVED copy (#1226 b R2b, both sub-cases): a
# found-but-unreadable checkout copy with an ABSENT LIBDIR copy reports
# through the else arm's "not found" row; with an unreadable LIBDIR copy
# it reports through the elif arm's "exists but is not readable" row.
# Every outcome exits loud and closed (#1226 a W3, accepted).
[ -f "$UPDATE_CORE" ] && [ -r "$UPDATE_CORE" ] || UPDATE_CORE="$LIBDIR/sh/update-core.sh"
# Two-message precision (#946, the status.sh block's shape): the elif
# names found-but-unreadable, the raw dash death would otherwise leak
# rc 2 into the update contract.
if [ -f "$UPDATE_CORE" ] && [ -r "$UPDATE_CORE" ]; then
    # shellcheck disable=SC1090
    . "$UPDATE_CORE"
elif [ -f "$UPDATE_CORE" ]; then
    # The operand renders through the A4 strip twin (#1076 display-twin
    # family, the _lib_disp shape below; #1226 a W2): the path-shaped
    # value cannot carry control bytes into the terminal row. printf
    # '%s\n' with the whole line as one argument stays (#953).
    _uc_disp="$(printf '%s' "$UPDATE_CORE" | tr -c 'A-Za-z0-9_./-' '?')"
    printf '%s\n' "error: update-core.sh exists but is not readable for this user (expected \
$_uc_disp) — a damaged or half-deployed kit (fix: sudo opk update)" >&2
    exit 1
else
    # Display twin (#1076 pr 2 — the class comment at the _ksf_base
    # row; A4): $LIBDIR is the kit-computed library root; the row
    # names the expected deployment path.
    _lib_disp="$(printf '%s' "$LIBDIR" | tr -c 'A-Za-z0-9_./-' '?')"
    echo "error: update-core.sh not found (expected $_lib_disp/sh/update-core.sh""\
 or next to update.sh in a checkout)" >&2
    exit 1
fi

# Pairing guard (#413, PR #412 round a S2): the resolver dies loud on a
# missing FILE; this closes the missing-FUNCTION twin — a version-skewed
# entry/lib pairing makes a bare call into the core fail with rc 127,
# and under set -e that aborts cryptically mid-update ("not found", no
# named cause) after earlier phases already ran. The guard converts it
# into a diagnosed abort BEFORE any phase runs and pins every function
# the paired core defines — the phases the entry calls AND the helpers
# they call internally (#452, the doctor precedent: a helper-level skew
# aborts mid-update after partial work, e.g. a missing install_binary
# strands the upgrade after the download). Functions from other sourced
# libs sit outside this guard by design — the core pairing is what is
# pinned here; the ui.sh surface is pinned by the used-set guard after
# the ui.sh resolver, the per-lib stub arms cover the rest (#456,
# closing the #455 a Q1 boundary). The
# list is kept equal to
# update-core.sh's function definitions (the test-suite completeness
# riders enforce both directions; a phase added to the core without the
# entry calling it is equally a wiring bug this list makes reviewable).
update_pairing_guard() {
    for _upg in update_redeploy_library update_redeploy_wsl_bridge \
        update_redeploy_cli_links \
        update_redeploy_sudoers update_redeploy_umask \
        update_redeploy_openchamber update_redeploy_shell_hooks \
        update_redeploy_project_roots update_redeploy_git_safe \
        update_redeploy_wsl_mntc update_git_protection_consent \
        update_binary_resecure \
        update_binary_source_sane update_binary_upgrade update_redeploy_xdg_shim \
        update_finalize_opencode_home \
        update_finalize_default_config update_finalize_ddev_stamp \
        update_finalize_install_conf update_finalize_tui_files \
        _opk_timeout_ok current_opencode_major detect_target \
        fetch_opencode_version install_binary opencode_version_line \
        resolve_latest_opencode_version sync_tui_registration \
        update_ensure_backup_dir version_major; do
        command -v "$_upg" >/dev/null 2>&1 || {
            # Display twin (#1076 pr 2 — the _uup class comment; kit
            # literal list, C0+DEL, echo ok, vacuous-today).
            _upg_disp="$(printf '%s' "$_upg" | tr -d '\000-\037\177')"
            echo "error: function '$_upg_disp' missing from update-core.sh — version-skewed entry/lib pairing, aborting" >&2
            return 1
        }
    done
}
update_pairing_guard || exit 1

# --- pre-flight ---------------------------------------------------------------

banner
log "update started (version $VERSION, refresh=$REFRESH)"

# Soft git floor advisory (issue #118): same warn-only check as the
# install pre-flight — right behind the banner so it is seen with the
# confirmation prompt, before any git-touching phase runs (#116
# surfaced during an update).
git_check_report

if [ ! -f "$INSTALL_CONF" ]; then
    die "Not installed yet. Run install.sh first."
fi

if ! id "$OPENCODE_USER" >/dev/null 2>&1; then
    die "User '$OPENCODE_USER' missing. Run install.sh first."
fi

# The new sharing group: the opencode user's primary usergroup.
NEW_OPENCODE_GROUP="$(id -gn "$OPENCODE_USER" 2>/dev/null || echo "$OPENCODE_USER")"

# Canonical-identity notice (#881 WO-4; the contract lives in
# internal/records/agent-identity-canonical.md): the agent user and the
# sharing group are always 'opencode' -- the wrapper exec, the sudoers
# RunAs target and the ddev hook are pinned to that literal -- so a
# hand-edited install.conf value leaves the kit split: the agent still
# runs as 'opencode' while handover, heal and report surfaces act on the
# named user. update.sh is the live path that sources a hand-edited conf
# (install.sh pins the canonical default and never sources it), and its
# phases act on the named user as root: install_binary stops that user's
# service and processes, update_redeploy_git_safe writes that user's
# global git config, update_finalize_opencode_home re-bases that user's
# home. Hence the seat: the pre-flight, seen with the confirmation
# prompt (the soft git floor's seat above). Advisory, not a refusal --
# the operator decides at the prompt. Both values render sanitized:
# OPENCODE_USER passed the shape gate above, OPENCODE_GROUP is sourced
# ungated (the pr-00263 a F9 transcript-forgery class).
if [ "$OPENCODE_USER" != "opencode" ] || [ "${OPENCODE_GROUP:-opencode}" != "opencode" ]; then
    _ai_u="$(printf '%s' "$OPENCODE_USER" | tr -c 'A-Za-z0-9_.-' '?')"
    _ai_g="$(printf '%s' "${OPENCODE_GROUP-absent}" | tr -c 'A-Za-z0-9_.-' '?')" # unset renders 'absent' (#887 a A1)
    # The LIVE primary group renders through the same stamp allowlist
    # (the #1076 user/group twin class) — since #932 it, not the conf
    # value, reaches the kit's ownership operands (_gp_group). The
    # resolution is re-derived here rather than read from
    # NEW_OPENCODE_GROUP: that variable's own fallback echoes the user
    # NAME on a failed id -gn, which must never render labeled as a
    # group (#1100 a Q5) — an unresolvable user renders "unresolvable
    # here" and the warn stays honest.
    _ai_g_live="$(id -gn "$OPENCODE_USER" 2>/dev/null || true)"
    if [ -n "$_ai_g_live" ]; then
        _ai_gl="$(printf '%s' "$_ai_g_live" | tr -c 'A-Za-z0-9_.-' '?')"
    else
        _ai_gl="unresolvable here"
    fi
    [ "$OPENCODE_USER" = "opencode" ] ||
        ui_warn "install.conf names OPENCODE_USER='$_ai_u' — the agent user is always 'opencode'"
    [ "${OPENCODE_GROUP:-opencode}" = "opencode" ] ||
        ui_warn "install.conf names OPENCODE_GROUP='$_ai_g' — the sharing group follows the agent user's live"
    [ "${OPENCODE_GROUP:-opencode}" = "opencode" ] ||
        ui_warn "primary group '$_ai_gl' — this conf value does not drive the kit's ownership ops"
    ui_detail "the wrapper, the sudoers rules and the ddev hook are pinned to 'opencode' — a hand-edited value"
    ui_detail "leaves the kit split: the agent still runs as 'opencode', other surfaces act on the named user"
    ui_detail "root phases on the named user: service stop (binary updates), git config + home re-base (full updates)"
    ui_detail "answer 'n' below unless this is intended; restore OPENCODE_USER=opencode and OPENCODE_GROUP=opencode"
    # Display twin (#1076 pr 2 — the class comment at the _ksf_base row;
    # A4): the notice block's closing row names the conf path; the
    # _ai_u/_ai_g twins above are the #887-a-A1 idiom, unchanged.
    _install_conf_disp="$(printf '%s' "$INSTALL_CONF" | tr -c 'A-Za-z0-9_./-' '?')"
    ui_detail "in $_install_conf_disp"
    log "install.conf: non-canonical agent identity (OPENCODE_USER='$_ai_u' OPENCODE_GROUP='$_ai_g')"
fi

if [ "$ONLY_BINARY" = true ]; then
    _uc_msg="Only upgrade the opencode binary (kit files untouched)?"
else
    _uc_msg="Re-deploy kit files (existing configs will NOT be touched)?"
fi
if ! confirm "$_uc_msg"; then
    echo "Aborted."
    exit 0
fi

# #211 a F33: the group-baseline refresh lives in the kit (non-
# only-binary) block below — the combination used to drop --refresh
# without a word.
if [ "$ONLY_BINARY" = true ] && [ "$REFRESH" = true ]; then
    ui_detail "note: --refresh is skipped under --only-binary (no kit state is touched)"
    log "update --refresh --only-binary: refresh skipped by design"
fi

# --- phases, in run order (the sections live in sh/update-core.sh) -------------
# Kit re-deploy is skipped under --only-binary (issue #24); the binary
# re-assert and the optional upgrade always run; the finalize sections
# re-stamp state only a full update touches.
if [ "$ONLY_BINARY" != true ]; then
    update_redeploy_library
    # (#822 U5) the conf re-stamp follows the library deploy
    # IMMEDIATELY: lib and stamp must never disagree for longer than
    # one phase. The old order re-stamped LAST — an abort anywhere in
    # the ~15 phases between them left lib=new + stamp=old, the status
    # banner reported the old version, and the stale KIT_CHANNEL fed
    # the NEXT update's channel resolution. The ddev probe runs first
    # (it feeds the re-stamp's DDEV_VERSION — cross-phase state, the
    # contract update-core.sh documents). Later phases are idempotent
    # re-deploys; the next update heals them, and the banner/channel
    # stay honest through any abort.
    update_finalize_ddev_stamp
    update_finalize_install_conf
    update_redeploy_wsl_bridge
    update_redeploy_cli_links
    update_redeploy_sudoers
    update_redeploy_umask
    update_redeploy_openchamber
    update_redeploy_shell_hooks
    update_redeploy_project_roots
    update_redeploy_git_safe
    update_redeploy_wsl_mntc
    update_git_protection_consent
fi

update_binary_resecure
if [ "$BINARY_UPDATE" = true ]; then
    update_binary_upgrade
else
    ui_detail "opencode binary left untouched (use --binary to upgrade)"
fi

if [ "$ONLY_BINARY" != true ]; then
    # After the optional binary swap by design (#257): the shim gate
    # reads the DEPLOYED binary's version — a downgrade + full update
    # re-deploys the shim in the same run, an upgrade past the fix
    # removes it. (Full updates and --binary runs only: under
    # --only-binary this block is skipped by design — review a B5 —
    # so `opk upgrade-opencode` alone leaves a stale shim until the
    # next full update, matching that mode's "kit files untouched"
    # contract and the docs' full-update advice.)
    update_redeploy_xdg_shim
    update_finalize_opencode_home
    update_finalize_default_config
    update_finalize_tui_files
fi

# --- done --------------------------------------------------------------------

ui_section "Update complete"

if [ "$ONLY_BINARY" = true ]; then
    ui_kv "Mode" "binary-only (kit files untouched)"
else
    ui_kv "Kit" "v$VERSION"
    ui_kv "Configs" "projects.conf and opencode.jsonc untouched"
    # Migration notice (#703 — prints on EVERY plain full update;
    # the refresh run itself skips it, and there is deliberately no
    # once-state (#706 a S1, re-corrected b B1)): this version removes
    # the #655-era top-folder sticky bits — the .git heal itself is
    # unchanged. The strip rides the group-baseline heal; since #696 a
    # plain update runs that heal whenever the handover stamp
    # invalidates (this release's stamp-format change invalidates
    # every pre-existing stamp, so the first plain update strips),
    # and --refresh forces it for anything that lingers. SHOW, never
    # run — the kit never edits user-owned system config on its own
    # (AGENTS.md, Rules).
    if [ "$REFRESH" != true ]; then
        ui_info "Migration note: the project-root sticky bits of earlier heals are gone;"
        ui_detail "the baseline pass strips them — a stamp-invalidated update runs it;"
        ui_detail "force it with: sudo opk update --refresh"
    fi
fi
[ "$BINARY_UPDATE" = true ] || ui_kv "Binary" "untouched (use --binary to upgrade)"
ui_info "Next:"
ui_detail "opk status   verify the protection"
ui_detail "opk upgrade-opencode    upgrade the opencode binary"
log "update complete (version $VERSION)"
