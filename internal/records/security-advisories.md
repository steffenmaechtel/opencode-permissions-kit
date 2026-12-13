# Security advisory warnings

> Status: **CURRENT** — the shipped advisory database and the warning
> paths (wrapper, `opk status`, maintainer scan). Issue #107. Claims
> verified against the code 2026-10-23 (issue #176).

## Problem

opencode publishes security advisories on GitHub
(`anomalyco/opencode` → Security). A user running an affected version
must notice — without every client hammering the GitHub feed on every
start, and without the wrapper (the hot path of every `opencode`
invocation) going online.

## Design

Two sources, two jobs:

| Source | Job |
|---|---|
| **Shipped database** — `sh/advisories.sh`, static, curated, travels with every kit release | The only source that claims **"your install is affected"** |
| **Upstream feed** — GitHub's advisory API, fetched live | The **freshness signal** for `opk status` and the maintainer scan |

### The shipped database

`files/opencode-permissions-kit-lib/sh/advisories.sh` is a sourced
shell library — no real database, no service, no runtime network. One
static list (`ADVISORY_RECORDS`) plus pure helpers
(`advisories_version_of`, `advisories_version_cmp`,
`advisory_range_holds`, `advisories_matching`, `advisories_ids`).

Record fields, `|`-separated:

1. **package** — `opencode` now; `ddev` etc. later, the schema is ready
2. **ranges** — comma-separated comparators (conjunction); **refined**
   against upstream data: GitHub only opens a range (`>=1.14.30`),
   the patched version closes it here (`>=1.14.30,<1.18.22`) so
   patched installs do not warn
3. **patched** — first patched version
4. **channel** — `npm` or `standalone`; empty = every channel. The kit
   deploys the binary itself (1.x release tarball, 2.x npm tarball
   extracted — never a package manager owning the binary), so kit
   installs are always `standalone`: npm-only advisories
   (GHSA-632h-h47v-g4x4) do not match them — by design, not by luck
5. **severity**, **id**, **summary**

The upstream ecosystem of an advisory is **channel-blind** (everything
ships as npm-package advisories) — that is why channel is a *curation*
field, never inferred from upstream data.

### Wrapper warning

`bin/opencode-as-opencode` checks the database **locally on every
start** (the user-facing decision for #107: always, never throttled):

- The installed version is probed **fresh** — `sudo -n -u opencode
  <binary> --version` per start, never a stale `install.conf` stamp
  (the same lesson as the ddev version probe, issues #56/#72). Cost on
  a real host: ~4 ms; the wrapper already runs a sudo probe per start.
- `timeout(1)` bounds the probe — a wedged 2.x service makes even
  `--version` hang (issue #80). Fail-open: a failed, hung, or
  unparseable probe skips the check — a warning must never keep a
  session from starting.
- The `--version|-v|-h|--help` early-exec stays **ahead** of the check
  (issue #91): that output is parsed by scripts and the official
  installer and must stay clean.
- On a hit: red `WARNING` line, one line per advisory (id, severity,
  summary, patched version), then
  `Please upgrade opencode with 'opk upgrade-opencode'.` — stderr in
  headless mode like every wrapper warning.
- One probe serves three consumers (0.0.44a V21): the advisory check,
  the wrapper's `OPENCODE_MAJOR` resolution, and the browser-bridge
  version gate all read the same bounded `--version` line.

### `opk status`

A dedicated **Security advisories** section:

- probes the version (same sudo path; a failed sudo probe falls back
  to a direct `--version` exec), matches the shipped database →
  red `AFFECTED` + advisory lines + fix hint, or green
  `no known advisory affects this install (kit $VERSION database)`
- **live upstream check** (the user-facing decision for #107): fetches
  GitHub's advisory list with a 10 s timeout, diffs the ids against the
  shipped database. An unknown upstream id means **the kit release
  lags, not that this install is affected** — output is a warn line
  plus `run: sudo opk update`. Offline / blocked / python3 missing →
  `live check unavailable`, never a false green (the row is
  deliberately uncounted; without `curl` the upstream row is skipped
  entirely).

Arms added since the first cut (verified 2026-10-23, issue #176): a
missing advisory database counts a warn; a managed binary without the
exec bit gates on `opk upgrade-opencode`; a broken binary is named;
rows that cannot be judged render as uncounted unknowns.

### Maintainer scan (the curation loop)

`.github/workflows/advisory-watch.yml` (daily 05:23 UTC, manual runs
possible; concurrency group, explicit `contents: read` / `issues:
write` permissions, runner pinned to ubuntu-24.04) runs
`scripts/advisory-watch.sh`: fetch the upstream feed,
diff against `advisories_ids opencode`, open **one issue per unknown
advisory** (deduped by the GHSA id in the title search) with the
upstream data and a curation checklist. The script never modifies the
repo — curation and the release stay human decisions:

new issue → curate the record (channel, refined range) → cover it in
`tests/unit/test-security-advisories.sh` → `make release VERSION=x.y.z`
→ stable mirror → users get it via `opk update`.

Boundary notes: GitHub's repo-advisories endpoint says `medium` where
the kit's vocabulary says `moderate` — the watch maps it at the feed
boundary, so issues and `ADVISORY_RECORDS` rows agree. An advisory
already present in the shipped database is deduped *before* shape
validation, so curating an advisory greens the watch even if upstream
fields drift.

Freshness therefore rides the normal release cadence (~1 advisory per
month upstream — the daily scan + release channel comfortably keep up).

**Untrusted input** (the feed is external data, the token has
`issues:write`): no shell re-parsing path exists — every expansion is
double-quoted, `printf '%s'`-style takes fields as arguments, free text
(summary/url) flows only into the body FILE, nothing is ever `eval`'d.
What can still be attacked is *semantics*: a crafted id could steer the
`--search` query, a smuggled tab could shift the TSV columns. The
validation order reflects that (0.0.44a V12; corrected here
2026-10-23, issue #176): the **id charset is checked first**
(`scan_id_clean`, negated-class match, never a prefix glob — a `*`
tail would swallow payloads) so the id may safely enter the two dedup
queries — the shipped-database and already-tracked dedups run before
full validation (a curated or tracked advisory must not keep the watch
red on upstream shape drift). Only then does `scan_advisory_valid`
gate the remaining argv/body fields: anchored regexes for ranges and
patched (patched validates per comma element — GitHub's feed can list
several), vocabulary for severity. A malformed advisory is skipped
loudly and fails the run. Payload
attempts (command substitution, qualifier smuggling, column shifts) are
unit-tested in `tests/unit/test-security-advisories.sh` (§8). The
rules are codified repo-wide in
[conventions.md — Shell security (untrusted input)](../../agent/conventions.md#shell-security-untrusted-input).

## Initial database (2026-09)

All three upstream advisories shipped as records:

| Advisory | Severity | Ranges | Channel |
|---|---|---|---|
| GHSA-vxw4-wv6m-9hhh | high | `<1.0.216` | every |
| GHSA-c83v-7274-4vgp | critical | `<1.1.10` | every |
| GHSA-632h-h47v-g4x4 | high | `>=1.14.30,<1.18.22` | npm |

The first two predate realistic kit installs by far (the kit is young,
its opencode versions are current) — they exist so the upstream diff
stays green and so even an exotic `opk upgrade-opencode --version`
pin of an ancient release warns.

## Curation log

| Advisory | Severity | Ranges | Channel | Curated |
|---|---|---|---|---|
| GHSA-6rrh-crf8-pfvx | high | `>=2.0.0,<2.2.6` | every | 2026-12, issue #1057 |

The first record a realistic kit install matches: the vulnerable
component is the 2.x local web UI the kit-deployed binary itself
serves — upstream ecosystem data is npm, but the packaging path is not
what is vulnerable (channel-blind upstream, curated any-channel).
The e2e suites stay unaffected: their 2.x lanes resolve the npm
`latest` dist-tag — measured 2.5.1 on 2026-12-13, and every version
the tag moves to sits at or past the 2.2.6 patched floor — while the
statically pinned versions sit below the window: the 1.x lanes pin
1.19.6 and the upgrade test's OLD binary pins E2E_OLD_VERSION=1.18.15
(tests/e2e/lib.sh); no committed e2e check pins the advisory warning
text.

## Decisions

| # | Decision | Why |
|---|---|---|
| 1 | Static shipped database, checked locally — no client-side feed fetches | Hot path stays offline/fast; freshness rides releases |
| 2 | Version probed fresh per start (no stamp) | Stamps go stale the moment a binary is swapped outside `opk` (issues #56/#72) |
| 3 | Warn on every start, never throttled | Cheap (local), and a security nag that hides itself is not a warning |
| 4 | Fail-open on probe/parse errors | Availability of the session over the warning |
| 5 | Upstream feed never decides affectedness | Upstream ranges are channel-blind; only the curated record may claim a hit |
| 6 | `opk status` does the only live check | Interactive, not hot path; offline-fallback wording |
| 7 | Scan opens issues, never PRs | Curation (channel, refined ranges) needs judgment; automation only notices |

## Test coverage

`tests/unit/test-security-advisories.sh`: version parsing (1.x/2.x
lines), `sort -V` segment order (1.10.0 > 1.9.0), range conjunctions
and boundaries, record shape (7 fields, vocabulary, comparators),
matching against the real shipped database — including the headline
property (patched versions and standalone installs do not hit the
npm-only advisory) — the wrapper/status wiring (early-exec order,
timeout-bounded probe, upgrade hints), the scan script's
untrusted-input guard (§8), and the feed boundary — `|` separator
against IFS whitespace, JSON null fields, `medium` → `moderate`
mapping (§9; noted 2026-10-23, issue #176). The e2e suites run the
wrapper with the database deployed (its npm-only record stays silent
on kit installs, so golden outputs are unaffected).
