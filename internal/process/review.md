# review.md — the maintainer's side of the review process

Your steering part only. The full process — loop mechanics, tiering,
curation and verification, stop-rule details, reviewer agents — lives
in [agent/review-concept.md](../../agent/review-concept.md); the
archived corpus of the repo-file era lives at tag `review-corpus`
([internal/reviews/README.md](../reviews/README.md) is the pointer).

## Commissioning a case (the PR-native loop)

- **The commission is the scope authority.** Paste the commission
  file as the FIRST prompt into a fresh session (Session MAIN); it
  names the case (issue), the mode, the deliverables/inventory
  (the scope brake's fixed inventory), the loop mechanics (cap,
  tiers, reviewers), and the metrics owed. Keep the file unchanged —
  it is the commission record.
- **Render-output work comes only through the convergence program's
  cases** (#943, #1071, #1073, #1075, #1076 — all closed in
  sequence over 2026-12-14 → 17, the ledger #1056 with them at the
  close, 2026-12-17; the record:
  [internal/records/render-output-convergence.md](../records/render-output-convergence.md)):
  per-cluster render commissions are retired, and render findings
  from other cases' rounds become recorded residuals, not new cases
  (a new-channel MED+ finding stays its own case —
  [agent/review-concept.md](../../agent/review-concept.md),
  "Render-output findings (the convergence frontier)").
- **Modes:** gated commissions fire each round on your go;
  **autonomous** commissions run dispositions autonomously. In BOTH
  modes the agent pushes and creates the PR itself (AGENTS.md Rules (the never-commit-on-master rule): approvals
  only count when the agent is the author and last pusher — the
  opencode permission prompt you approve is the runtime gate; hand the
  initial push to the maintainer only on a `.github/workflows/`
  permission denial, and re-push follow-ups yourself). Loop closure
  (the merge) stays with you in every mode.
- **The birth-PR is the case key.** In autonomous mode the agent
  opens it on your prompt approval. The PR body references the case
  issue as `Closes #<issue>` only when the merge is meant to close
  the issue; a PR delivering just a section of it (an intermediate
  wave of a multi-wave issue) references `Ref #<issue>` instead —
  GitHub auto-closes every issue a closing keyword names, so only
  the final wave closes, earlier waves reference. The PR timeline
  is the case's whole review record — round comments, pushes, CI
  runs. No case folders are created, nothing is committed under
  `internal/reviews/`.
- **The session's model is your session-start choice** — both house
  tiers run main sessions, and the main session's duties (curation,
  verification, loop ownership) are model-independent
  ([agent/review-concept.md](../../agent/review-concept.md),
  "Parallel reviewer agents").

## Commissioning the review tracks

Track selection is mechanical (the blast-radius axis,
[agent/review-concept.md](../../agent/review-concept.md), "Round
typing and tiering" and "Review tracks: shipped and non-shipped"):
any shipped file (`files/**`) in the PR's diff means shipped track;
a non-shipped-only diff means non-shipped track. The implementing
session states the track in the PR body (the Track line's shape and
agent-side rule: agent/gates.md, "The wave tail"); the review
session re-derives it
from the diff before staging round a.

**Who runs the loop (the commission's scope decides):** a
**single-case commission** keeps the single-session shape — the
implementer session (session: implementer) runs the loop itself, as
before (the review pass stays a subagent in every shape). A **batch
commission** splits the roles: the implementing session ONLY
implements and opens one birth-PR per case, and every PR of the
batch is reviewed by ONE fresh review session (session: fresh) —
commission
per PR as its PR opens, rolling, **max 2 parallel review
sessions** (their subagents stay within the 5-seat cap). In a batch
the implementing session may hand axis-prompt hints from its hot
build context into the PR body or the review commission — that is
where its review role ends.

- **Shipped track (shipped code in the diff)** — full weight,
  unchanged: the tier ladder, main curation and verify sizing
  per the review concept; who runs the loop per the paragraph
  above (single case: the implementer session; batch: the fresh
  review session).
- **Non-shipped track (non-shipped-only diff)** — autonomous mode
  is the DEFAULT: dispositions run autonomously, you approve PR
  create and merge only. Staffing per the tier ladder (med tier
  from ~150 lines, CI-gating semantics or root-running `scripts/`
  code; low tier below), main curation and verify sizing per the
  review concept; the non-shipped disposition policy applies
  (LOW/INFO code findings deliberately-not-done, recorded); who
  runs the loop per the paragraph above.
- **Fresh-session entry (the batch shape)** — commission a FRESH
  session (git worktree) per PR: it did not implement the code and
  runs the whole loop (curation, verification, dispositions, fixes,
  comments, closing summary). **One review session per PR — never
  two**: reviews land in fix work almost always, and the first
  case's fix waves would load and anchor the second, spending the
  freshness the entry exists to buy; session startup amortizes
  through parallelism, not stacked PRs. The review pass itself
  stays subagent-only in this entry too — the staffing rules of the
  PR's track decide the axes.

### Batch triage (at commissioning)

- Only **entirely non-shipped issues** go to a non-shipped-track
  batch.
- An issue with a **tiny shipped remainder** goes to the shipped
  track as a
  WHOLE — splitting off the non-shipped part costs more review
  overhead per PR than the full ladder costs on a small diff (the
  #300 lesson).
- An issue with a **dominant non-shipped** part and a real shipped
  part is split EXPLICITLY at commissioning (the #322 pattern): name
  both cases, their tracks and their inventories in the commission.

## Prompt approvals (the ask-gates) and the merge gate

- The opencode config gates the authority operations — `git push`,
  `gh pr create`, `make release`, `gh api` — each fires a prompt to
  you. Approving a per-round push is also your CI checkpoint: CI runs
  on every push, so a red check surfaces at the next gate. Approving
  the prompt lets the AGENT run the command — do not push into the PR
  yourself: a GitHub approval only counts from someone who is neither
  the PR author nor its last pusher, and your push would invalidate
  your own approval (AGENTS.md Rules (the never-commit-on-master rule); the one exception is a
  `.github/workflows/` permission denial, where you run the initial
  push and the agent re-pushes follow-ups).
- The loop's deferred work orders end in ONE bundled ask, not a
  scatter of mid-loop requests: after the last fix wave the agent
  proposes the issues (tracker duplicate-checked, same-topic orders
  bundled, `prio:` label derived from the finding severity) and
  agrees every work order with you in one ask at the very end of its
  report — a plain-markdown block set off by horizontal rules; your
  answer is free-form, per work order or per bundle
  ("A and B yes, C no"); each YES rides the normal `gh` permission
  prompt with the issue body citing this PR as its source (GitHub
  cross-references the timeline automatically — no manual pointer
  comment), every NO is recorded as deliberately not done, and the
  closing summary lists what was filed alongside the declines. The
  mechanics live in the review concept's stop-rule section.
- Render-output work orders answer themselves under the convergence
  frontier ([agent/review-concept.md](../../agent/review-concept.md),
  "Render-output findings (the convergence frontier)"): the batch
  merged (#1056 closed 2026-12-17), so a render finding is a
  recorded residual (no ask) — never a new issue; only a
  new-channel MED+ finding stays its own issue. The campaign's
  interim fold — one population ledger line into #1056 per finding —
  is spent with the close; there is no render drain left to fold
  into.
- When that ask is settled and the issues are filed, the agent's
  disposition report ends by asking you — "run the `opk-improve-docs`
  skill now?" — answer drives the invocation; what the skill then
  does lives in the skill alone, never restated here.
- The filed topics come back to you through the docs loop
  ([agent/docs-loop.md](../../agent/docs-loop.md)): the promotion
  overrides, the wave commission and the monthly sweep and snapshot
  commission are maintainer turns, named there.
- **Required approvals = 1 on master** is the hard merge gate: the
  machine account cannot approve its own PRs, so only your approval
  unlocks a merge. Bot-authored PRs are safe by construction.

## Closure = merge

- The loop's closing summary only PROPOSES closure
  (`"state":"closing-proposed"` in its marker, stop-rule check cited,
  full disposition ledger visible). **Your final review + merge is
  the closure confirmation** — merging also closes every issue the
  PR body names with a closing keyword (`Closes`), while a `Ref`
  reference keeps its issue open by design (see the birth-PR rule
  above).
- The release gate reads the markers: no release while an unmerged PR
  carries an unresolved `opk-review` marker (see
  [agent/review-concept.md](../../agent/review-concept.md), "Release
  gate").

## Workflow-scope policy (CI-touching branches)

The machine token deliberately lacks the `workflow` scope: pushes
touching `.github/workflows/` fail and are **maintainer turns by
design** (first exercised in Case A, PR #293). The scope is never
granted; a CI-touching case simply has one more maintainer turn. The
gate firing is the design working, not a bug — do not "fix" it by
widening the token.

## Your non-transferable roles in autonomous cases

GO-less mode does not remove you: the three roles the loop cannot run
itself are **pattern-level catches** (defect classes no automated
gate sees — the Pilot 3 glue catch), **scope authority** (steering
and freezing scope mid-case; the Pilot 3 scope freeze) and the
**work-order gate** (the bundled loop-end ask over deferred work
orders — a maintainer decision in both modes). Steering
lands in the case's next round comment as a standing disclosure.

## Snapshot-scope reviews — triggers, findings, aftermath

Snapshot-scope reviews (security, bugs, quality, docs, CI) are
**trigger-based**, not on a calendar — the trigger bullet above is
the gate (moved here from CONTRIBUTING, issue #236):

- **Trigger a snapshot-scope review** when a version bump is
  planned (before the release — that arm runs the pre-release review
  cycle below, never a review on the release PR), ~500+ changed
  lines or 10+ merged
  PRs have accumulated on `master` since the last review, or a high
  blast-radius area changed (`sudoers.template`, the wrapper, backend
  provisioning, the security model, `set -e`/pipefail semantics,
  traps).
- Findings from a review become NEW issues labeled `from-review` (their
  origin — the label says where they came from, nothing else); urgency
  travels in the existing `prio:*` labels, and a deliberately deferred
  finding records its reason in the issue itself. Before an implementer
  session is commissioned over a `from-review` issue, the Issue Triage
  process prepares it
  ([agent/issue-triage.md](../../agent/issue-triage.md)):
  verification against the code, the sibling census and the A–E
  verdict with cost notes ride as an issue comment, and the issue is
  labeled `triaged` — commissioning an untriaged issue deliberately
  skips that preparation. A review starts by
  working the backlog, not by re-inventing itself. The one standing
  exception: raw-interpolation render findings (the display-twin
  class) never become issues, wherever they surface — they are
  recorded residuals per the convergence frontier, and only a
  new-channel MED+ finding stays its own issue
  ([agent/review-concept.md](../../agent/review-concept.md),
  "Render-output findings (the convergence frontier)").

After each review, try to shrink the next one: every finding that
could be turned into a lint rule, unit test, or consistency guard
should be — the remaining manual surface is what the checklist
cannot automate.

### Commissioning the pre-release review cycle (the version-bump trigger)

The version-bump trigger runs as its own cycle BEFORE the release
([review concept](../../agent/review-concept.md), "The pre-release
review cycle"): review rounds discover and file, fixes run as normal
cases, the release PR carries only the bump. Every round is
commissioned by YOU — a fresh session per round, possibly days
apart, once the required fix PRs have landed; the agent never
starts a round on its own. Your steps:

1. **Freeze and commission round 1** when the version's features have
   all landed — declare the freeze and the target version in the
   commission (a fresh session per round). The agent branches
   `review/pre-<target>-round-1` from current master with an empty
   commit and opens the PR; the round runs one full snapshot-scope
   pass and files EVERY finding — MED/HIGH included — as issues or
   recorded residuals, bundled by topic (raw-interpolation render
   findings are recorded residuals per the convergence frontier —
   never issues, except that rule's new-channel MED+ arm). Answer its
   work-order ask in the chat (the
   normal gate), then merge the round PR once its closing summary is
   up.
2. **Work the required issues**: each post-tag MED/HIGH issue is its
   own single-case commission (fresh session, own PR, own loop)
   landing in master. LOW/INFO and pre-tag MED/HIGH stay backlog
   (filed or declined, worked when their release comes). You may
   decline any finding — the recorded decline counts as
   dispositioned, and the next round's duplicate-match will not
   re-file it.
3. **Commission the next round** once the cycle's post-tag MED/HIGH
   issues are dispositioned (merged fix or recorded decline). Every
   round snapshots current master — a feature that lands anyway is
   simply reviewed next round.
4. **Stop**: a round with zero MED/HIGH that are both not already in
   the tracker and introduced after the last release tag — a
   MED/HIGH whose introducing commit the last release tag already
   contains (pickaxe + `git tag --contains`; a duplicate-match keys
   on the surfaced finding's introducing commit) is filed-or-declined
   backlog, never a stop or release blocker (the cycle-stop and
   release-gate rules, amended 2026-12-07 after the 0.1.1 cycle's
   first run measured new-MED discovery flat at 6/4/5 across
   rounds, all pre-tag).
   The cycle ends — master is releasable once every post-tag
   MED/HIGH the cycle surfaced (filed or duplicate-matched) is
   dispositioned (with step 3's sequencing that is
   the normal case; the release gate checks it). Commission the
   version bump PR (the
   agent runs the bump chain, pushes and opens the PR; you approve
   and merge) and cut the release per
   [release-handling.md](release-handling.md) §9.

Scope and cadence follow the
[review concept](../../agent/review-concept.md): snapshot-scope
reviews are this trigger-based gate; the fixes themselves get a
**diff-scope review** as rounds of their case's loop (the
re-review's tier keys on the wave's own paths — substantive
shipped-code waves at MED, 2–3 axes, the floor the 0.1.0 loop set,
issue #829) — mandatory when a fix wave changes the semantics
of root-running scripts — and the review → fix → review loop stops
only when a round's
dispositions touch no review-relevant code: severity prioritizes,
but any code-touching round — LOW fixes included — owes its
diff-scope re-review before the loop closes.

## External review machines (bias-reduced checkout)

The second, independent pass of a snapshot-scope review must come
from a genuinely different context — a different model family on a
checkout
without the house's review memory. A normal clone carries that memory
(`agent/`, `.agents/`, `internal/`), so the external machine carves it
out with a sparse checkout; `git status` stays clean, no tracked-file
deletion, stable across pulls:

```bash
cd <repo clone>
git sparse-checkout set --no-cone '/*' '!/agent/' '!/.agents/' '!/internal/'
git status --short   # must be empty (clean)
```

How a pass runs in practice (maintainer recipe):

1. **Fresh second WSL installation** — no global skills, no opencode
   configuration: nothing of the house context exists on that machine
   by construction. Clone the repo and set up the sparse checkout as
   above.
2. **Commission the pass** with opencode's built-in `/review`, naming
   the environment, the scope and where to write:

   ```
   /review You are reviewing a sparse checkout at <tag or SHA>: the
   directories agent/, .agents/ and internal/ are deliberately
   excluded (bias-reduced setup) — links into them dangle by design,
   their absence is not a finding. Full project review of the shipped
   code and docs; do not run the test suite (the house side runs it
   on the full tree). Write the report and all findings to
   /tmp/opencode/review-<topic>/ (create the directory).
   ```

   Use a different model family than the house pass when available —
   the redundancy axis is "and/or", every added difference pays.
   `/tmp` is volatile: hand the result over before a reboot.
3. **Hand over to the house agent:** copy the result directory to the
   house machine and let the house session integrate it — verbatim
   embedding under the release report's header (run provenance names
   the sparse shape), per-finding verification with verification
   marks, and the calibration section naming what each side missed
   ("Parallel reviewer agents" in
   [agent/review-concept.md](../../agent/review-concept.md)).

The reviewed tree is "HEAD minus house memory" — name the sparse shape
in the report's run provenance. The unit suite runs partially red on
that machine BY DESIGN: the guards over `agent/`, `.agents/` and
`internal/` correctly fail when their tracked inputs are absent
(docs dangling links, stale line-length baselines, reviews-meta
aggregate, rules-meta index/revisit, skills lint — the exact count
tracks the suite inventory; re-measure when setting up the machine).
Do not weaken the guards for this — the suite is a full-tree
instrument; that machine reviews, the house side runs it. What stays
visible (AGENTS.md, `docs/`, `tests/`) is deliberate — the reviewer
should understand the product without inheriting the house's
conclusions. The full trade-off analysis (including the rejected
alternatives) lives in
[internal/records/review-independence.md](../records/review-independence.md).
