#!/bin/sh
# opencode permissions kit -- scripts/release.sh
# Maintainer release helper (issue #38, internal/process/release-handling.md).
# A release is: tag x.y.z on master + fast-forward of the 'stable' mirror
# (byte-identical to master). The script does the mechanics; the judgment
# calls (when to release, release notes, announcements) stay with you.
#
# Usage:
#   scripts/release.sh <x.y.z> [--dry-run] [--skip-tests] [--skip-ci]
#   make release VERSION=x.y.z
#
# Pre-conditions (each verified, fail fast):
#   - clean working tree on master, up to date with origin/master
#   - VERSION file already equals x.y.z — the bump lands via PR first
#     (repo rule: never commit on master directly, so this script never
#     bumps or commits anything)
#   - tag x.y.z not taken (an existing tag pointing at HEAD resumes)
#   - 'stable' (if it exists on origin) is an ancestor of master, so the
#     mirror is a pure fast-forward — a diverged 'stable' aborts, this
#     script never force-pushes
#   - CI on the master commit is green (tests + e2e run on every master
#     push; checked via gh or curl+python3 — --skip-ci overrides)
#   - unit suite + lint + check-version green (unless --skip-tests)
#
# Then: create the annotated tag, move local 'stable' to master, push
# tag + stable. --dry-run runs every read-only pre-flight for real (repo
# state, CI check, suite) and only announces the mutating steps it would
# run next (tag, stable update-ref, push) — the fetch is skipped, not
# announced: no fetch, no push, nothing written. Fetch-derived origin
# truth is as of the last fetch; the CI check and the tag probe query
# origin live. The suite gate needs the full toolchain (or --skip-tests)
# on a preview host.
set -eu

REPO="$(cd "$(dirname "$0")/.." && pwd)"

VERSION=""
DRY_RUN=false
SKIP_TESTS=false
SKIP_CI=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        -h | --help)
            # Print the header comment, stopping at the first non-comment
            # line (0.0.44a V26): the old fixed `2,31p` range rotted every
            # time the header shrank or grew, and printed code lines.
            awk 'NR > 1 && $0 !~ /^#/ {exit} NR > 1' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        --dry-run) DRY_RUN=true ;;
        --skip-tests) SKIP_TESTS=true ;;
        --skip-ci) SKIP_CI=true ;;
        -*)
            echo "error:  unknown option: $1" >&2
            exit 1
            ;;
        *)
            [ -z "$VERSION" ] || {
                echo "error:  only one version argument allowed" >&2
                exit 1
            }
            VERSION="$1"
            ;;
    esac
    shift
done
if [ -z "$VERSION" ]; then
    echo "error:  usage: scripts/release.sh <x.y.z> [--dry-run] [--skip-tests] [--skip-ci]" >&2
    exit 1
fi
if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "error:  '$VERSION' is not a bare x.y.z stamp (no 'v' prefix, no suffix — matches the VERSION file)" >&2
    exit 1
fi

say() { printf '  %s\n' "$*"; }
err() { printf 'error:  %s\n' "$*" >&2; }
step() { printf '\n== %s ==\n' "$*"; }

# run <cmd...>: execute, or just announce in dry-run mode.
run() {
    if [ "$DRY_RUN" = true ]; then
        say "dry-run: $*"
    else
        say "$*"
        "$@"
    fi
}

step "1/5 pre-flight: repo state"

if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
    err "working tree is not clean — commit or stash first."
    exit 1
fi
BRANCH="$(git -C "$REPO" symbolic-ref --short HEAD)"
if [ "$BRANCH" != "master" ]; then
    err "not on master (branch: $BRANCH) — releases are cut from master only."
    exit 1
fi
if [ "$DRY_RUN" != true ]; then
    git -C "$REPO" fetch origin master --tags --quiet
    # The stable fetch is fail-loud (#826 B1): the old `|| true` swallow
    # turned a transient stable-only failure into a false "first go-live"
    # and silently skipped the divergence pre-flight below — the safety
    # net collapsed to the push-time server rejection. The ls-remote probe
    # (the same origin-truth pattern as the tag probe in step 5) separates
    # a genuinely first go-live from a fetch failure, and a probe failure
    # itself aborts: proceeding on no knowledge would print "first
    # go-live" without having looked.
    _stable_probe="$(git -C "$REPO" ls-remote --heads origin refs/heads/stable 2>/dev/null)" &&
        _stable_probe_rc=0 || _stable_probe_rc=$?
    if [ "$_stable_probe_rc" -ne 0 ]; then
        err "cannot probe origin for the 'stable' ref (network?) — the mirror pre-flight needs it."
        exit 1
    fi
    if [ -n "$_stable_probe" ]; then
        git -C "$REPO" fetch origin stable --quiet
    fi
fi
if ! git -C "$REPO" rev-parse -q --verify origin/master >/dev/null; then
    err "origin/master not known — fetch failed or no remote 'origin'."
    exit 1
fi
if [ "$(git -C "$REPO" rev-parse master)" != "$(git -C "$REPO" rev-parse origin/master)" ]; then
    err "master is not in sync with origin/master — push/pull first."
    exit 1
fi
say "clean tree on master, in sync with origin/master"

step "2/5 pre-flight: version stamp"

STAMP="$(cat "$REPO/VERSION")"
if [ "$STAMP" != "$VERSION" ]; then
    err "VERSION file says '$STAMP', requested release is '$VERSION'."
    say "Bump lands via PR first (never commit on master directly):"
    say "  git checkout -b release/$VERSION && make version VERSION=$VERSION"
    say "  git commit VERSION -m 'chore: bump VERSION to $VERSION' && git push -u origin release/$VERSION"
    say "Then merge the PR and re-run this script."
    exit 1
fi

# SHA256SUMS freshness (issue #478): streamed installs verify every
# fetched file against the committed manifest -- a tag cut from a stale
# manifest would make every verification of that release fail, or worse,
# ship a manifest that does not describe what the ref serves. Regenerate
# to a temp and diff; generation failure (a listed file missing) aborts
# the release the same way.
step "2.5/5 pre-flight: SHA256SUMS freshness"

if [ ! -f "$REPO/SHA256SUMS" ]; then
    err "SHA256SUMS is missing — generate and commit via PR:  make sums"
    exit 1
fi
_sums_tmp="$(mktemp)" || {
    err "mktemp failed — cannot verify SHA256SUMS freshness."
    exit 1
}
# First temp file in this script (#493 a B4): a Ctrl-C between mktemp
# and the rm sites must not leak it -- the trap arms every exit path
# after creation and is idempotent with the inline rms.
trap 'rm -f "${_sums_tmp:-}" || true' EXIT
trap 'rm -f "${_sums_tmp:-}" || true; exit 130' INT
trap 'rm -f "${_sums_tmp:-}" || true; exit 143' TERM
if ! "$REPO/scripts/gen-sums.sh" >"$_sums_tmp"; then
    err "SHA256SUMS generation failed — files/ and the fetch lists drifted structurally."
    rm -f "$_sums_tmp" || true
    exit 1
fi
if ! diff -q "$_sums_tmp" "$REPO/SHA256SUMS" >/dev/null; then
    err "SHA256SUMS is stale — regenerate and commit via PR:  make sums"
    diff "$REPO/SHA256SUMS" "$_sums_tmp" | sed 's/^/        /' | head -10
    rm -f "$_sums_tmp" || true
    exit 1
fi
rm -f "$_sums_tmp" || true
say "SHA256SUMS is fresh (matches files/ on disk)"

# Entry-checksum freshness (issue #492): README.md and
# docs/getting-started.md carry a verified-install variant whose literal
# hash must describe the bytes this tree will serve as `stable` after
# the fast-forward. A release cut from a stale block ships a README
# whose verification fails against the served install.sh. The check
# rewrites nothing (release-sums.sh --check) and aborts with the
# regen instruction on drift.
step "2.6/5 pre-flight: entry checksum freshness"

if ! "$REPO/scripts/release-sums.sh" --check; then
    err "entry checksum blocks are stale — regenerate and commit via PR:  make release-sums"
    exit 1
fi
say "entry checksum blocks are fresh (match this tree's install.sh)"

step "3/5 pre-flight: tag + mirror fast-forward check"

HEAD_REV="$(git -C "$REPO" rev-parse master)"
# ^{commit}: an annotated tag resolves to its tag OBJECT — unwrap to the
# commit so the resume path compares commits, not object types.
TAG_REV="$(git -C "$REPO" rev-parse -q --verify "refs/tags/$VERSION^{commit}" || true)"
if [ -n "$TAG_REV" ]; then
    if [ "$TAG_REV" != "$HEAD_REV" ]; then
        err "tag $VERSION already exists on a different commit ($TAG_REV) — pick a new version."
        exit 1
    fi
    say "tag $VERSION already points at master (resuming)"
else
    say "tag $VERSION is free"
fi

STABLE_KNOWN=true
if [ "$DRY_RUN" != true ]; then
    # The probe ran in step 1 and holds origin's truth about the ref's
    # EXISTENCE (#850 a A2): a stale local origin/stable (the remote
    # deleted the branch; tracking refs do not prune) must not announce a
    # fast-forward or "nothing to push" while origin has no stable.
    # Dry-run runs no probe and keeps the local-ref derivation below.
    [ -n "$_stable_probe" ] || STABLE_KNOWN=false
elif ! git -C "$REPO" rev-parse -q --verify origin/stable >/dev/null; then
    STABLE_KNOWN=false
fi
if [ "$STABLE_KNOWN" = false ]; then
    say "origin has no 'stable' yet — this release creates the mirror (first go-live)"
else
    if ! git -C "$REPO" merge-base --is-ancestor origin/stable master; then
        err "origin/stable has diverged from master — a fast-forward is impossible."
        say "Never force-push. Investigate: git log --oneline origin/stable ^master"
        say "Reconcile via a PR master <- stable differences (the mirror must be"
        say "byte-identical to master, internal/process/release-handling.md)."
        exit 1
    fi
    if [ "$(git -C "$REPO" rev-parse origin/stable)" = "$HEAD_REV" ]; then
        say "origin/stable already at master (mirror up to date)"
    else
        say "origin/stable fast-forwards to master"
    fi
fi

if [ "$SKIP_CI" = true ]; then
    say "CI check skipped (--skip-ci)"
else
    # Master pushes run the full CI suite (tests + e2e) — the 'stable'
    # mirror must never be cut from an untested master. Ask whichever
    # tool is available: gh first (embedded jq), then the plain GitHub
    # API via curl+python3 (both are kit host requirements — the gate
    # works on hosts without gh). A definitive red/absent answer aborts;
    # tools that cannot answer (missing, offline, rate-limited) only
    # warn. Both paths yield "<status>\t<conclusion>" lines for THIS
    # master commit only.
    #
    # RESIDUAL, deliberate (#572 B2, maintainer decision 2026-11-17 —
    # documented, not hardened): the cannot-answer arm below is the ONE
    # release precondition that passes by absence of an answer (every
    # sibling arm fails closed: answered-but-empty, still-running and
    # red runs all exit 1). Deliberate so releases stay cuttable from
    # offline/unauthenticated hosts; the local full `make test` below
    # still gates. Operator contract: the warning line is a MANUAL
    # DUTY, not a formality — open Actions in the browser, confirm this
    # master commit's runs are green, and only then continue. Recorded
    # in internal/process/release-handling.md §9.
    _ci_answered=false
    _ci_tsv=""
    if command -v gh >/dev/null 2>&1; then
        if _ci_tsv="$(gh run list --branch master -L 10 \
            --json headSha,status,conclusion \
            --jq ".[] | select(.headSha == \"$HEAD_REV\") | [.status, .conclusion] | @tsv" \
            2>/dev/null)"; then
            _ci_answered=true
        fi
    fi
    if [ "$_ci_answered" != true ] && command -v curl >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
        _repo_slug="$(git -C "$REPO" remote get-url origin 2>/dev/null |
            sed -n 's#.*github\.com[:/]##p' | sed 's#\.git$##')"
        if [ -n "$_repo_slug" ]; then
            if _ci_tsv="$(curl -fsSL --max-time 20 \
                "https://api.github.com/repos/$_repo_slug/actions/runs?branch=master&per_page=20" 2>/dev/null |
                HEAD_SHA="$HEAD_REV" python3 -c '
import json, os, sys
try:
    # Locale-independent decode (#510 M4): a 7-bit host locale decodes
    # the whole runs list with the C codec -- unread non-ASCII fields
    # (a run display title anywhere in the list) would kill the check.
    # Buffer read, same pin as the jsonc parser (#485 F22); the printed
    # status/conclusion are Actions enums (ASCII by format).
    data = json.loads(sys.stdin.buffer.read().decode("utf-8"))
except Exception:
    sys.exit(1)
sha = os.environ.get("HEAD_SHA")
for r in data.get("workflow_runs", []):
    if r.get("head_sha") == sha:
        print("%s\t%s" % (r.get("status", ""), r.get("conclusion") or ""))
' 2>/dev/null)"; then
                _ci_answered=true
            fi
        fi
    fi
    if [ "$_ci_answered" != true ]; then
        say "cannot verify CI status (no gh, no curl+python3 API access) — check Actions manually before releasing"
    elif [ -z "$_ci_tsv" ]; then
        err "no CI runs found for this master commit ($HEAD_REV)."
        say "Push master first and wait for the workflows (tests + e2e run on"
        say "master pushes). First release before any master CI exists?"
        say "Re-run with --skip-ci to override deliberately."
        exit 1
    elif printf '%s' "$_ci_tsv" | grep -qiE '^(in_progress|queued|waiting|requested|pending)'; then
        # Statuses, not conclusions (0.0.44a V27): `action_required` left
        # the still-running list (it is a CONCLUSION of completed runs —
        # dead at line start, fell through to the red count), and
        # `requested` joined it (a run waiting for its workflow to start
        # is unfinished, not red — the old list misreported it as
        # "not green").
        err "CI is still running on this master commit — wait for it to finish."
        printf '%s\n' "$_ci_tsv" | sed 's/^/  say  /'
        exit 1
    else
        # Every run for this sha must be completed + green (success,
        # skipped, neutral). Any other conclusion (failure, cancelled,
        # timed_out, ...) blocks the release.
        _ci_red=$(printf '%s\n' "$_ci_tsv" | grep -cvE '^completed[[:space:]]+(success|skipped|neutral)$' || true)
        if [ "${_ci_red:-0}" -gt 0 ]; then
            err "CI on this master commit is not green — the stable mirror must not be cut from it."
            printf '%s\n' "$_ci_tsv" | sed 's/^/  say  /'
            say "Check: gh run list --branch master  (or the Actions page)"
            exit 1
        fi
        say "CI on this master commit is green"
    fi
fi

if [ "$SKIP_TESTS" = true ]; then
    say "tests skipped (--skip-tests)"
else
    step "3.5/5 pre-flight: suite"
    # The #1186 belt, BOTH channels (#1215 a A1): `make release
    # VERSION=x.y.z` puts the stamp into this script's environment
    # twice — as plain env AND inside MAKEFLAGS (` -- VERSION=x.y.z`,
    # probed) — and -u VERSION alone leaves the MAKEFLAGS channel open:
    # the child make re-applies the definition as a command-line
    # variable and exports it to every recipe below (probed: a
    # grandchild recipe saw the value through the one-var belt; with
    # -u MAKEFLAGS it sees none). The cost: flags propagated via
    # MAKEFLAGS (-j, -s) do not reach this child — the suite run below
    # stays serial. Ambient-shell exports ride the plain-env channel:
    # with an ambient exported VERSION the direct call's `VERSION="$1"`
    # keeps the export flag, so -u VERSION is load-bearing there;
    # without one the version is stored unexported and the strip is a
    # no-op (#1215 a A2). The suite's own #1186 seam drives run `env -i`
    # bare; sibling suites' drives keep the ambient env with their rows
    # pre-init-protected — the belt keeps the documented invocation safe
    # at a future non-hermetic site (#1215 a A3).
    env -u VERSION -u MAKEFLAGS make -C "$REPO" test check-version
fi

step "4/5 tag + mirror"

if [ -z "$TAG_REV" ]; then
    run git -C "$REPO" tag -a "$VERSION" -m "opencode permissions kit $VERSION" master
else
    say "tag $VERSION exists — skipping"
fi
run git -C "$REPO" update-ref refs/heads/stable "$HEAD_REV"
if [ "$DRY_RUN" != true ]; then
    if [ "$(git -C "$REPO" rev-parse stable)" != "$HEAD_REV" ]; then
        err "local stable did not move to master — aborting before push."
        exit 1
    fi
    if ! git -C "$REPO" diff --quiet stable master; then
        err "stable != master (diff not empty) — the mirror invariant is broken, aborting before push."
        exit 1
    fi
fi

step "5/5 push"

PUSH_NEEDED=false
[ -z "$TAG_REV" ] && PUSH_NEEDED=true
{ [ "$STABLE_KNOWN" = true ] && [ "$(git -C "$REPO" rev-parse origin/stable)" != "$HEAD_REV" ]; } && PUSH_NEEDED=true
[ "$STABLE_KNOWN" = false ] && PUSH_NEEDED=true
# 0.0.45c C7: the resume path must check the tag on ORIGIN, not only
# locally — TAG_REV comes from the local refs, so a previous run whose
# push moved stable but FAILED on the tag ref (per-ref partial failure),
# or an unpushed maintainer tag (explicitly welcomed above), printed
# "nothing to push ... released" while tag-pinned installs (the
# KIT_BRANCH=<version> pins AGENTS.md documents) 404'd. ls-remote is
# the origin truth; a failed probe conservatively pushes (idempotent).
if git -C "$REPO" ls-remote --tags origin "refs/tags/$VERSION" 2>/dev/null | grep -q .; then
    :
else
    PUSH_NEEDED=true
fi
if [ "$PUSH_NEEDED" = true ]; then
    run git -C "$REPO" push origin "refs/tags/$VERSION" refs/heads/stable
else
    say "nothing to push (tag + stable already at master on origin)"
fi

step "done"
say "released $VERSION: tag + stable mirror at $HEAD_REV"
if command -v gh >/dev/null 2>&1; then
    say "optional GitHub release:  gh release create $VERSION --generate-notes"
else
    say "optional GitHub release notes: https://github.com/steffenmaechtel/opencode-permissions-kit/releases/new?tag=$VERSION"
fi
say "installs now stream $VERSION: curl .../stable/files/install.sh | sudo env KIT_BRANCH=stable bash"
