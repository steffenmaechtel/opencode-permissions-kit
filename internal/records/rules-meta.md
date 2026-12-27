# Rule-Meta System (RM) — design record

> Status: **CURRENT** — rollout complete.
> This is the design record for the
> rule-rationale system; the governed rule texts live in `agent/*.md`
> and in the `## Rules` section of `AGENTS.md`. Where this record
> conflicts with the implemented audit script, the code wins. The
> decisions in this record are equipped with rule-metas — the record
> documents itself.

## Problem

Rules in `agent/*.md` and `AGENTS.md ## Rules` were correct when they
were introduced, but change — version bumps, restructures, insights
from review waves — makes them obsolete or imprecise, and that rot
surfaces only by accident. The rule-meta system gives every rule a
falsifiable rationale, a revisit cycle, and a history, so a reviewing
agent can detect obsolescence by checking whether the rationale still
holds.

## The main rule

- Every rule carries a falsifiable rationale in an externalized
  meta file, referenced from the rule — this rule included. (RM-0001)

## Decisions

| # | Topic | Decision |
|---|-------|----------|
| 1 | Main rule | every rule carries a rationale, externalized into a meta file referenced from the rule (RM-0020) |
| 2 | Rule unit | one bullet / list item (not file, not section) — an estimated 100+ metas at full rollout (RM-0021) |
| 3 | ID format | `RM-NNNN` — 4 digits zero-padded, globally sequential, never recycled or renumbered (RM-0022) |
| 4 | Reference syntax | `(RM-NNNN)` at the bullet's end; short bullets, mini-why ok, history in the meta (RM-0023) |
| 5 | Storage | `internal/rules-meta/N/N/N/` — three one-digit levels, 10 entries max per node (RM-0024) |
| 6 | Index & report | **both**: `INDEX.md` regenerated per audit run (inv 8 skips) + audit stdout report (RM-0025) |
| 7 | Pilot scope | `agent/` (4 files) + `AGENTS.md ## Rules` from the start |
| 8 | Language | English — repo rule: all content is English (RM-0026) |
| 9 | Rule prose | rule-bearing paragraphs are rewritten as list items — paragraphs stay narrative/lookup (RM-0045) |
| 10 | learnings.md | out of meta scope: rationale = inline corpus stats, lifecycle = meta-analysis runs (RM-0046) |
| 11 | Rule-text detail | the rule plus a one-line why; detailed provenance lives in the meta rationale (RM-0056) |

## Meta format v1.2

```markdown
---
id: RM-NNNN
rule: agent/conventions.md#shell-security-untrusted-input
quote: "first words of the bullet"
created: 2026-10-14
status: active            # active | retired
reviewed: 2026-10-15      # maintainer approval date; absent = review pending
amended: 2026-10-31       # optional: APPROVED meta changed after that
                          # approval -- re-queues as amended -- pending;
                          # the next approval drops the field
revisit-interval: 1m      # ladder: 1m 6m 1y 2y — always starts at 1m
next-revisit: 2026-11-14
---

<!-- 3-6 plain sentences, an approximate guide: the external,
     checkable fact that makes the rule necessary — not a paraphrase
     of the rule. -->

Check: <!-- optional: one sentence — how a revisit verifies the fact still holds. -->

Source: <!-- one line finding/directive/issue — only if one exists. -->

## Review log
- 2026-10-14 created — agent draft; maintainer review pending.
- 2026-10-20 amended — wording fix; maintainer review pending.
```

Body rules:

- **The review log names the true author** ("agent draft" vs. "from
  maintainer raw note") — provenance is never overstated. Rationale
  content originates with the maintainer wherever possible; the agent
  formalizes. (RM-0094)
- **RM references appear only where load-bearing** — the unit's
  trailing ref and genuine dependencies inside a rationale; never as
  narrative decoration in logs or prose. (RM-0034)
- **In meta bodies, cross-references name the rule's text, not its
  ID** — a reader holding one meta cannot resolve an RM number, and
  IDE search hits both refs and prose. (RM-0093)
- **Examples use the abstract token `RM-NNNN`**, never a real meta's
  number — a real number inside an example is indistinguishable from
  a reference in IDE searches. (RM-0035)
- **Post-approval changes set `amended:`** — any change to an approved
  meta appends an amendment log line and sets `amended:` to its date;
  the meta re-joins the approval queue (rendered *amended — pending*)
  until a fresh maintainer approval drops the field. The field always
  equals the date of the NEWEST amendment log line — every new
  amendment line bumps it, a later approval drops it (invariant 9's
  stale class; PR #742's birth commit left the previous amendment's
  date over a newer log line and paid one red gate cycle).
  Whitespace-only layout normalization under a maintainer directive
  is exempt — no amendment, no re-queue. (RM-0135)
- **The `quote:` needle is the bullet's first five words,
  character-normalized** — write the rule bullet first, then take its
  joined first five words: parentheticals and backtick content are
  part of the needle, so a parenthetical between the intended words
  makes the quote unfindable (an invariant-5 failure whose record is
  issue #540 §2; rewording the bullet made the needle words
  contiguous). The needle itself is written backtick- and bold-free:
  the audit strips those characters from the target text but keeps
  them in the needle, so a backtick inside the first five words is
  unfindable by construction — drop the characters, keep the words
  (this rule's own needle does), or reword the bullet so the
  backticked construct starts at word six (the pr-00589 wave's
  release-PR-track meta draft red inv5 this way; issue #591).
  (RM-0156)
- **Quoted strings in meta bodies exist verbatim in a named source**
  — checked before posting; a paraphrase carries no quotation marks,
  and a composite blending two sources' wording is never quoted as
  one string (the incident: a draft's evidence quoted "the whole
  population of 14", matching no source — one half standing prose
  without the count, the other half a PR body's live-state count;
  caught in review, fixed to cite the real string). The needle
  parity rule directly above covers the frontmatter only; body
  citations ride on this rule. (RM-0159)

## Quality bar for rationales

A rationale is a falsifiable claim about the world — the external
fact that necessitates the rule (version pin, incident, upstream
behavior, environment property). Revisit question: *does this fact
still hold?* A rationale that merely restates the rule is a defect. (RM-0027)

## Revisit ladder

- Every new meta starts at `1m`. (RM-0031)
- Clean revisit → up one step: `1m → 6m → 1y → 2y` (`2y` is the max). (RM-0028)
- Revisit with findings or changes → back to `1m`. (RM-0032)
- `next-revisit` = revisit date + new interval — never computed from
  the stale due date (lateness must not compound). (RM-0033)

## Revisit workflow

The ladder defines the intervals; this is how a revisit runs (phase
4). `make rules-report` (`scripts/rules-report.sh`) is the worklist:
overdue metas first (most overdue first), then everything due within
a 30-day horizon (`HORIZON=<days>` overrides), then the approval
queue (metas without maintainer approval — never approved, or
approved-then-amended and re-queued via `amended:`, #333 — the same
membership the INDEX reports), then the unmarked post-approval lane
(#884): approved active metas whose newest content-change line has
no approval after it (log order decides same-day ties —
approve-then-edit queues, edit-then-approve clears) and no marker
invariant 9 could pair — no standalone `amended` token, no
`amended:` field — so the meta renders approved while its
certification is stale (the #880 class, whose ten instances PR #883
backfilled). The wording space (`edited`, `revised`, `corrected`,
…) is open-ended, so the lane yields candidates for manual triage,
never verdicts — the same report-only shape as the audit's inv10
lanes; never-approved metas are the legal in-queue state and stay
out. It is a report, not a gate: overdue work never
reddens CI (the audit's overdue lane is non-blocking by design), and
the report's exit code only signals usage or environment failures.

A revisit has two halves. The judgment half is the agent's: read the
rationale, run its `Check:` probe where present, and decide whether
the external fact still holds. The mechanical half is scripted —
`sh scripts/rules-revisit.sh RM-NNNN clean|findings ["note"]` bumps
the ladder (clean: up one step, 2y max; findings: reset to 1m),
computes the next date calendar-correct from the revisit day itself,
and appends one review-log entry, auto-wrapped to the house shape
(78-character width under the byte ratchet, event keyword on line 1,
2-space continuations, interval suffix unbroken — long evidence notes
need no hand-wrapping, #1235). A revisit log line is not an
approval — `reviewed:` stays with the maintainer; an approval or
re-approval re-anchors `next-revisit` to the approval date +
interval (decided 2026-11-17, #579 a A1). A `findings`
verdict enters the normal fix flow: rule text and rationale are
corrected like any other code, in a PR. The first real wave lands
2026-11-14 – 2026-11-20 (the pilot-era metas, ~100 at once — expect
a bulk session, not one-off touches).

## Approval (maintainer)

The approval queue is the report's third lane ("metas without
maintainer approval", #333 — the INDEX "Actionable" section renders
it). The maintainer owns the verdict, typically a chat acceptance
listing metas by id ("direct chat review"); the agent executes the
mechanical edit on that commission and carries the gate. Two forms:

- **Fresh approval** (never-approved meta, rendered *pending*): add
  `reviewed: DATE` after `status:` and append one review-log line of
  the same date — inv 9 pairs field and line by that date, either
  alone blocks. Canonical line:
  `- DATE approved by maintainer (direct chat review).`
- **Re-approval** (approved-then-amended meta, rendered *amended —
  pending*): the fresh approval drops the `amended:` field (the
  meta-format section owns that rule) and the ladder re-anchors per
  the standing rule (Revisit workflow: approval / re-approval
  re-anchors `next-revisit` to the approval date + interval,
  #579 a A1). Canonical line:
  `- DATE approved by maintainer (direct chat review, fresh approval after amendment).`

inv 9 pins only the `- DATE approved by maintainer` prefix; the
parenthetical is free text by design — the two forms above are the
dominant corpus forms (worked precedent: 52abc696, the seven #565-amended
metas re-approved 2026-11-17; triage #610).

Bulk waves run like any wave: regenerate `INDEX.md` via
`python3 scripts/gen-rules-index.py` inside the committing chain
before the suite reads it — the parity test regenerates and compares
(the ordering duty AGENTS.md states for meta waves).

## Audit invariants (deterministic, CI)

`scripts/rules-audit.sh`, pinned by `tests/unit/test-rules-meta.sh`:

1. Every rule unit in audit scope carries exactly one `(RM-xxxx)` ref.
2. Every ref resolves: `internal/rules-meta/<N>/<N>/<N>/RM-xxxx.md`
   exists (buckets = the ref's first three ID digits).
3. 1:1 — no meta is referenced by two units; an active meta without a
   back-ref fails (orphan).
4. Filename ↔ `id:` identical; IDs unique.
5. The `rule:` back-ref exists; the `quote:` prefix is findable in the
   target file (normalized: code backticks/bold stripped, wrapped
   lines joined; needle = the quote's first five words).
6. Frontmatter complete, ISO dates, `next-revisit` ≥ `created`;
   no duplicate keys — FIRST wins canonically where extraction runs
   ungated (report, INDEX generator on unblocked trees); duplicates
   block (#321, the malformed-hand-edit class of #233).
7. Report (non-blocking): overdue list, sorted by lateness.
8. `INDEX.md` is regenerated on every run, except when the meta walk
   reported `[meta-tree]` errors (skip, so a blocked run never writes
   a truncated INDEX, #232) or python3/gen-rules-index.py is
   unavailable (skip with a warning, non-blocking). The regenerated
   content is date-invariant (#527): a pure function of the meta
   tree, byte-identical to the bare generator run the parity test
   pins — overdue never enters the INDEX (it is stdout-only, inv 7
   and `make rules-report`).
9. Approval consistency: `reviewed:` is set exactly when the review
   log carries an `approved by maintainer` entry of the same date —
   absent field with approval line, or field without line, both fail
   (provenance must never overstate; maintainer decision 2026-10-16).
   Amendment state (#333): an approved meta whose newest state event
   is an amendment must carry `amended: <date>` paired with an
   amendment log line of that date. The field blocks when orphaned
   (no approval before it — never-approved metas are pending via the
   absent `reviewed:`), unpaired (no amendment line of that date), or
   stale (a newer state event supersedes it: a later approval — drop
   the field; a newer amendment — bump it to that date). An amendment
   line is a dated log line carrying the standalone word `amended` —
   canonical `- <date> amended — <note>`; a subject prefix (`rationale
   amended`, the corpus precedent) counts, glued prefixes
   (`amendedness`) do not, and lines opening with another event
   keyword (`approved by maintainer`, `revisit`, `created`) are never
   amendment events. Log ORDER decides same-day ties:
   approve-then-amend re-queues, amend-then-approve is the fresh
   approval.
10. Body-quote parity (#561, the body-rules quote discipline): every
   double-quoted string in a meta's body — frontmatter and review log
   excluded, fenced blocks and inline code spans are code, not
   quotations — is findable (case-folded, inv5 normalization) in the
   union of the in-repo file(s) the `Source:` line resolves to (all
   slash tokens; a path wrapped over a line break heals) and the
   `rule:` back-ref file: metas quote both their source record and
   the rule text itself. The rule-file leg joins that union only
   when at least one Source leg resolved — the parity block is
   gated on a resolvable leg (#719, arm b): an external-only
   `Source:` legitimately quotes its external text (maintainer issue
   comments, PR timelines — not greppable in-tree; measured
   2026-11-21: 27 active metas carry 32 such quotes), so the meta's
   unconditional rule-text anchor stays inv 5's `quote:` field.
   Tokens containing `..` never resolve. A
   token that resolves to an existing directory is ignored — prose
   naming a tree, not a file: neither a parity leg nor unresolved —
   but listed in the audit's ignored sub-lane, so a broken file
   citation colliding with a directory stays visible (#565;
   pr-00581 a A1). A
   `Source:` line whose tokens resolve to nothing — broken path,
   prose-adopted token, or external source naming no in-repo path
   (issue, PR body, chat, man page, named git commit) — and an
   unclosed code fence are REPORTED in the report-only inv10 lane;
   only a meta whose `Source:` line yields no slash token at all (no
   `Source:` line, or external prose without path-shaped words) is
   silently exempt (#564 a A1, b D2) — directory mentions are exempt
   from checking but never silent. The wrap heal fuses every
   slash-space — a ` / ` prose separator next to a named path hijacks
   the leg into one fused token, visible as unresolved unless the
   fused token resolves to a directory (then the ignored sub-lane
   carries it); Source lines must not use ` / ` when naming paths
   (b D3). Retired metas are exempt (the inv5 retire class).

CI blocks on 1–6, 9 and 10 (inv 10's lanes — unresolved-Source,
ignored directory mentions, unclosed fence — are report-only), and on
`[meta-tree]` scope errors (find
failures under the meta tree — #232); an overdue meta is a maintenance
signal, not a broken build. The Phase-2 pending-unit parking valve
(prefix-matched ref-less units reported non-blocking) was retired
2026-10-17 when its five occupants received metas — a ref-less unit
in an active section now always blocks. (RM-0030)

## Retire

The rule bullet is removed from the rule file; the meta stays with
`status: retired`. Metas are never deleted — they are the
institutional memory. Retired metas are exempt from the back-ref
invariant. (RM-0029)

## Rollout

| Phase | Content | Status |
|---|---|---|
| 0 | Pilot `conventions.md` — first metas landed, interval policy set | done |
| 1 | Remaining `conventions.md` units (metas 0004 ff.) | done — approved 2026-10-16 |
| 2 | `scripts/rules-audit.sh` + `tests/unit/test-rules-meta.sh` + CI wiring + INDEX | done |
| 2b | conventions.md coverage complete: every unit carries a meta | done — approved 2026-10-17 |
| 3 | agent files + AGENTS Rules | done — test-fidelity 2026-10-18; review-concept 2026-10-19; AGENTS 2026-10-20 |
| 4 | Revisit workflow: `make rules-report` + agent revisit command | done 2026-10-22 |
| 5 | Self-application: the main rule gets the first number, 0001 | done 2026-10-22 |

The 2026-10-19 review-concept step split the file: operative rules in
`agent/review-concept.md`, history and calibration data in
`internal/records/review-calibration.md`. The review-concept metas and
the record's own body rules and scope defaults were maintainer-approved
the same day (direct chat review); revision details live in the metas'
review logs.

The nine AGENTS Rules metas were maintainer-approved
2026-10-20 (direct chat review).

## Open defaults (the pilot validates them)

- Table rows in rule files are not rule units (lookup info). (RM-0095)
- Narrative-heavy sections start outside the audit scope; the section
  allowlist lives in the audit script and is reviewable. (RM-0096)

learnings.md is out of meta scope (decision 10): its rationales are
the inline corpus statistics and the meta-analysis runs own its
lifecycle; the run-L1–L7 obligation got its meta via the
`AGENTS.md ## Rules` bullet — one of nine Rules units equipped on
2026-10-20. The rule-bearing sentence moved out of
the "Review learnings" narrative (decision 9).

## Rejected alternatives

- `agent/meta/` as storage — violates `agent/`'s own definition
  ("always-on reading"; metas are read only at revisit), and root-level
  rules from `AGENTS.md` would live under `agent/`.
- Mirrored subfolders per source file — drift when rules move between
  files (that happens); needless audit complexity.
- Sidecar folders (`conventions.meta/`) — no repo pattern, poor
  globbing, no answer for `AGENTS.md`.
- Bare `#37` IDs — indistinguishable from GitHub issue numbers; the
  repo is grep-able by design.
- Shared metas for multiple rules — collides with revisit/history
  semantics (which rule is due?).
- Section/file granularity — rejected for single-rule precision; the
  price (100+ files) is paid down by the generated INDEX.
- Per-rule initial intervals (e.g. 2y for stable rules) — superseded
  2026-10-14 by the uniform `1m` start with escalation ladder.
