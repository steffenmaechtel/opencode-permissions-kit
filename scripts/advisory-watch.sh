#!/bin/sh
# opencode permissions kit -- scripts/advisory-watch.sh
# Maintainer security-advisory watch (issue #107, internal/records/
# security-advisories.md). Runs from CI (.github/workflows/advisory-watch.yml,
# daily) and compares the upstream opencode advisories against the ids the
# shipped database (files/opencode-permissions-kit-lib/sh/advisories.sh)
# knows. Every unknown upstream id opens ONE GitHub issue (deduped by the
# GHSA id in the title search) with the upstream data and a curation
# checklist — curation and the release stay human decisions, the script
# never modifies the repo.
#
# Usage (CI sets GITHUB_REPOSITORY + GH_TOKEN; locally: export both —
# GH_TOKEN also authenticates the upstream feed fetch, which CI needs:
# anonymous api.github.com traffic shares a 60 req/h per-IP budget with
# every other workflow on the runner's exit IP):
#   scripts/advisory-watch.sh
#   OPK_SCAN_DRY_RUN=1 scripts/advisory-watch.sh   # print instead of create
# NB: the dry run still needs a working `gh` — the dedup probe (#485 F26)
# dies loud on gh failures instead of guessing "not tracked", so a local
# preview requires gh auth just like the real run.
set -eu

REPO="$(cd "$(dirname "$0")/.." && pwd)"
DB="$REPO/files/opencode-permissions-kit-lib/sh/advisories.sh"
UPSTREAM_API="https://api.github.com/repos/anomalyco/opencode/security-advisories"

say() { printf '  %s\n' "$*"; }
die() {
    printf 'error:  %s\n' "$*" >&2
    exit 1
}

[ -f "$DB" ] || die "advisory database missing: $DB"
[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set (CI provides it; locally: export GITHUB_REPOSITORY=owner/repo)"
command -v gh >/dev/null 2>&1 || die "gh (GitHub CLI) is required"
command -v python3 >/dev/null 2>&1 || die "python3 is required (feed parser)"
command -v curl >/dev/null 2>&1 || die "curl is required"

# --- upstream feed -> one '|' line per advisory ---------------------------------
# id|severity|ranges|patched|summary|url — ranges/patched join every
# vulnerabilities[] entry with ", " (an advisory can carry more than one
# package/range pair); newlines in summaries become spaces so the line
# stays one per advisory. The separator is '|' (NOT a tab): tab is POSIX
# IFS whitespace, so empty fields (unpatched advisories: ranges/patched
# are "string or null") would collapse under `read` and shift every
# following column (0.0.43a F2) — the shipped database parses with
# IFS='|' for exactly this reason. JSON null fields coerce to "" (one
# null must not kill the whole feed parse with a TypeError, 0.0.43a F7);
# a null severity then fails the per-line vocabulary check loudly.
# The summary is the one free-text field and is stripped of the separator
# itself (#1177 point 2): an upstream '|' inside a summary would yield a
# 7-field line — SUMMARY truncated at the pipe, URL absorbing the tail —
# at the reader below. The newline collapse above is the same sanitation
# class; '|' is its missed member.
# The fetch AUTHENTICATES when GH_TOKEN is set (CI always sets it, line 12):
# GitHub's anonymous api.github.com budget is 60 req/h per IP, and Actions
# runner IPs are shared across every tenant's workflows — an unauthenticated
# feed curl there races strangers' traffic and the daily watch goes red with
# the die below as its only symptom (2026-11-29: the scheduled run and its
# manual re-run, ~13h apart and on different runner IPs, both failed here
# while the same URL answered 200 authenticated). Without GH_TOKEN (local
# dry runs on a private IP) the fetch stays anonymous. -sS keeps stderr
# error-only, so curl's real HTTP status lands in the log next to the die
# instead of vanishing behind 2>/dev/null — the message below may name
# rate-limiting as a GUESS, the curl line now carries the evidence.
if [ -n "${GH_TOKEN:-}" ]; then
    FEED=$(curl -fsSL --max-time 30 -H "Authorization: Bearer $GH_TOKEN" "$UPSTREAM_API") ||
        die "upstream feed unreachable (offline, blocked, or rate-limited): $UPSTREAM_API"
else
    FEED=$(curl -fsSL --max-time 30 "$UPSTREAM_API") ||
        die "upstream feed unreachable (offline, blocked, or rate-limited): $UPSTREAM_API"
fi
if ! UPSTREAM=$(printf '%s' "$FEED" | python3 -c 'import json,sys
# Locale-independent IO (#510 M3): the feed is UTF-8 JSON with free-text
# summaries; a 7-bit host locale (LC_ALL=C with the PEP 538/540 escapes
# disabled) makes json.load(sys.stdin) and the summary print raise on
# non-ASCII and the caller dies as "failed to parse the upstream feed".
# Buffer read + guarded stdout reconfigure, same pins as the jsonc
# parser (#485 F22/F23).
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")
try:
    feed = json.loads(sys.stdin.buffer.read().decode("utf-8"))
except Exception:
    sys.exit(1)
for adv in feed or []:
    vulns = adv.get("vulnerabilities") or []
    ranges = ", ".join(v.get("vulnerable_version_range", "") for v in vulns if v.get("vulnerable_version_range"))
    patched = ", ".join(v.get("patched_versions", "") for v in vulns if v.get("patched_versions"))
    summary = " ".join(str(adv.get("summary") or "").replace("|", " ").split())
    print("|".join([str(adv.get("ghsa_id") or ""), str(adv.get("severity") or ""), ranges, patched, summary, str(adv.get("html_url") or "")]))
' 2>/dev/null); then
    die "failed to parse the upstream feed (expected a JSON advisory list)"
fi
[ -n "$UPSTREAM" ] || {
    say "upstream feed is empty — nothing to do"
    exit 0
}

# --- ids the shipped database knows --------------------------------------------
# shellcheck disable=SC1090  # the shipped database, checked above
. "$DB"
# The one deliberate fail-open arm in this file (#937 B7): on a skewed
# shipped database (ADVISORY_RECORDS missing after a partial source)
# advisories_ids fails and KNOWN ends up empty — every id then skips the
# shipped-DB fast path into the per-id title dedup below, whose probe
# dies loud on a gh failure (#485 F26). Net effect: no duplicate issue,
# no silent pass; a broken listing costs only the slower dedup route.
KNOWN=$(advisories_ids opencode || true)

# scan_advisory_valid <id> <severity> <ranges> <patched> — shape-validate one
# parsed advisory line BEFORE any field reaches argv (title) or a query
# string (--search). Untrusted-input guard, CWE-74 discipline:
#   - no shell re-parsing risk exists — every expansion stays
#     double-quoted, printf takes fields as %s arguments, free text
#     (summary/url) flows only into the body FILE, nothing is ever eval'd
#   - what CAN be attacked is SEMANTICS: a crafted id ("GHSA-x is:closed",
#     a separator smuggled into a field shifting the columns) would steer the
#     dedup search or garble the issue — so every field that leaves the
#     script as argv/query is charset-allowlisted first, and anything else
#     is SKIPPED loudly instead of interpolated
# Returns 0 = usable, 1 = skip.
scan_advisory_valid() {
    case "$1" in
        GHSA-*) ;;
        *) return 1 ;;
    esac
    # charset allowlist, NOT a prefix glob: a `*` tail would swallow
    # payloads ("GHSA-632h$(...)") — the negated class rejects any char
    # outside [A-Za-z0-9-] (spaces steer --search, quotes/parens smuggle
    # shell syntax into argv text)
    case "$1" in
        *[!A-Za-z0-9-]*) return 1 ;;
    esac
    case "$2" in
        low | moderate | high | critical) ;;
        *) return 1 ;;
    esac
    # patched: the builder joins one entry per vulnerabilities[] package
    # with ", " — validate per ELEMENT like the ranges loop below, never
    # as one blob (0.0.44a V4: "2.0.18, 2.0.18", GitHub's natural
    # multi-package shape, used to die at the comma → the advisory was
    # skipped and the daily watch went red with no tracking issue).
    # Empty elements and an empty whole field (unpatched) stay valid.
    _sav_rest="$4,"
    while [ -n "$_sav_rest" ]; do
        _sav_cmp="${_sav_rest%%,*}"
        _sav_rest="${_sav_rest#*,}"
        _sav_patched=$(printf '%s' "$_sav_cmp" | tr -d ' ')
        [ -n "$_sav_patched" ] || continue
        printf '%s' "$_sav_patched" | grep -qE '^[0-9]+(\.[0-9]+)*$' || return 1
    done
    _sav_rest="$3,"
    while [ -n "$_sav_rest" ]; do
        _sav_cmp="${_sav_rest%%,*}"
        _sav_rest="${_sav_rest#*,}"
        _sav_cmp=$(printf '%s' "$_sav_cmp" | tr -d ' ')
        [ -n "$_sav_cmp" ] || continue
        printf '%s' "$_sav_cmp" | grep -qE '^(>=|<=|<|>|=)?[0-9]+(\.[0-9]+)*$' || return 1
    done
    return 0
}

# ID charset gate alone (0.0.44a V12): the dedup steps below must run
# BEFORE full shape validation (a curated or already-tracked advisory
# must not keep the watch red on upstream shape drift) — but the gh-issue
# dedup embeds the ID into a --search query, so the ID needs its charset
# check BEFORE that, independently of the other fields. Same two cases
# as inside scan_advisory_valid (kept self-contained for extract-based
# unit tests).
scan_id_clean() {
    case "$1" in
        GHSA-*) ;;
        *) return 1 ;;
    esac
    case "$1" in
        *[!A-Za-z0-9-]*) return 1 ;;
    esac
    return 0
}

# --- diff + one issue per unknown advisory --------------------------------------
BODY=$(mktemp)
trap 'rm -f "$BODY" || true' EXIT INT TERM
NEW=0
SKIPPED=0
while IFS='|' read -r ID SEVERITY RANGES PATCHED SUMMARY URL; do
    [ -n "$ID" ] || continue
    # GitHub's repo-advisories endpoint says "medium" where the kit's
    # vocabulary (sh/advisories.sh, the ADVISORY_RECORDS template below)
    # says "moderate" — map at the boundary (0.0.43a F1) so validation
    # and the curation template speak the kit's word.
    case "$SEVERITY" in
        medium) SEVERITY=moderate ;;
    esac
    # ID charset FIRST (0.0.44a V12): both dedups below must run before
    # full shape validation — a curated or already-tracked advisory must
    # not keep the watch red on upstream shape drift (the F1 argument,
    # now applied to the gh-issue dedup too, not just the shipped-DB
    # one). But the gh search embeds the ID into a query, so its charset
    # is checked up here; everything else validates AFTER the dedups.
    if ! scan_id_clean "$ID"; then
        SKIPPED=$((SKIPPED + 1))
        say "WARN: skipping '$ID' — malformed advisory id (feed corruption?)"
        continue
    fi
    # Known-id dedup (grep is injection-safe: fixed string, whole line,
    # quoted — and the id passed the charset gate above anyway).
    if printf '%s\n' "$KNOWN" | grep -qxF "$ID"; then
        say "$ID known (shipped database) — ok"
        continue
    fi
    # dedup: GHSA ids are globally unique, the id alone identifies the
    # issue. Also BEFORE validation (0.0.44a V12): an already-tracked
    # advisory with drifted upstream fields would otherwise redden the
    # daily watch although the tracking issue exists and no argv/query
    # field beyond the charset-gated id is ever used.
    # Fail-loud probe (#485 F26): the old `|| echo 0` read a transient
    # gh failure as "not tracked" — a duplicate tracking issue was
    # opened and the run exited green. The probe dies instead; the
    # one-duplicate window only ever existed between this probe and the
    # create below, and a create failure already dies loud.
    TRACKED=$(gh issue list -R "$GITHUB_REPOSITORY" --state all --search "$ID in:title" \
        --json number --jq 'length') ||
        die "gh issue list failed for '$ID' — cannot establish tracking status, refusing to guess not-tracked (#485 F26)"
    if [ "$TRACKED" -gt 0 ] 2>/dev/null; then
        say "$ID already tracked (issue exists) — ok"
        continue
    fi
    if ! scan_advisory_valid "$ID" "$SEVERITY" "$RANGES" "$PATCHED"; then
        SKIPPED=$((SKIPPED + 1))
        say "WARN: skipping '$ID' — malformed feed fields (severity/ranges/patched shape; feed corruption?)"
        continue
    fi
    NEW=$((NEW + 1))
    {
        printf 'The scheduled security scan found an upstream advisory the\n'
        printf "kit's shipped database does not know yet.\n\n"
        printf 'Upstream advisory:\n\n'
        printf '  - id: %s\n' "$ID"
        printf '  - severity: %s\n' "$SEVERITY"
        printf '  - summary: %s\n' "$SUMMARY"
        printf '  - vulnerable ranges: %s\n' "$RANGES"
        printf '  - patched versions: %s\n' "$PATCHED"
        printf '  - url: %s\n\n' "$URL"
        printf 'Curation checklist (internal/records/security-advisories.md):\n\n'
        printf '  - [ ] Decide the affected install channel — upstream data is channel-blind\n'
        printf '        (npm-only advisories do not hit kit installs, the kit deploys the binary itself)\n'
        printf '  - [ ] Refine the range against the patched version (upstream opens, patched closes)\n'
        printf '  - [ ] Add the record to ADVISORY_RECORDS in\n'
        printf '        files/opencode-permissions-kit-lib/sh/advisories.sh:\n'
        # Schema field 3 is the FIRST patched version; the feed can carry
        # several (one per package, 0.0.44a V4) — pre-split for the
        # curator so a comma'd string cannot land in the schema verbatim.
        _patch_first=$(printf '%s' "$PATCHED" | cut -d, -f1 | tr -d ' ')
        printf '        opencode|%s|%s|<channel>|%s|%s|<one-line summary>\n' "$RANGES" "$_patch_first" "$SEVERITY" "$ID"
        printf '  - [ ] Cover the new record in tests/unit/test-security-advisories.sh\n'
        printf '  - [ ] Cut a release (make release VERSION=x.y.z) so opk update ships it\n'
        printf '  - [ ] Close this issue\n\n'
        printf 'Auto-created by scripts/advisory-watch.sh (.github/workflows/advisory-watch.yml).\n'
    } >"$BODY"
    if [ -n "${OPK_SCAN_DRY_RUN:-}" ]; then
        say "$ID NOT in the shipped database — dry run, would open:"
        sed 's/^/      /' "$BODY"
    else
        ISSUE_URL=$(gh issue create -R "$GITHUB_REPOSITORY" \
            --title "New upstream advisory $ID affects opencode" \
            --body-file "$BODY") || die "gh issue create failed for $ID"
        say "$ID NOT in the shipped database — opened: $ISSUE_URL"
    fi
done <<EOF
$UPSTREAM
EOF

if [ "$SKIPPED" -gt 0 ]; then
    die "$SKIPPED malformed advisory(ies) skipped — inspect the upstream feed (see the WARN lines above)"
fi
say "scan done — $NEW new advisory(ies)"
