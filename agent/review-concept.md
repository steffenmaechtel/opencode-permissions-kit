# Review concept — when, what scope, and when to stop

Operative rules for the reviewing agent: the PR-native loop, lettering,
review tracks and tiering, curation and verification, stop rule,
reviewer mechanics.
**Process operational since 2026-10-26 (Pilot 1); these rules codify
what the cases ran** (#260→PR #280, #261→PR #284, #283→PR #287,
#290→PR #293) — the pilot directives they formalize (comment format v2,
subagent output contract, tier ladder, scope brake) were adopted
mid-series and are normative text here, not workspace material. The
review corpus of the archived repo-file era (releases 0.0.38–0.0.57)
lives at tag `review-corpus`;
[internal/reviews/README.md](../internal/reviews/README.md) is the
archive pointer. The maintainer's side (triggers, commissioning, gates):
[process/review.md](../internal/process/review.md). Finding-ID
referencing: [conventions.md](conventions.md#referencing-review-findings).
The history, calibration data and incident evidence behind these rules
live in
[review-calibration.md](../internal/records/review-calibration.md).

## Review scope: snapshot and diff

Scope names the review MATERIAL, never a size: **snapshot-scope**
reviews the whole repository state at one commit (a photo — not a
diff X..Y, however large); **diff-scope** reviews one round's diff
(the delta). Diff scope nests: case diff (PR base..HEAD — selects
the track) > round diff (the review material) > fix diff (the
re-review material). The old event-era pair "release review / wave
review" dissolved into this axis (#334): when a review fires is the
TRIGGER (a table row), not a type; "release" survives only as that
trigger's name and in frozen history.

| | Snapshot-scope review | Diff-scope review |
|---|---|---|
| Material | whole repository state at one commit | one round's diff (the delta) |
| Question | "What rotted sideways?" | "Did the fixes break or lie?" |
| Catches | docs-vs-code drift, dead code, naming, undocumented decisions, systemic issues | fix-induced regressions, commit-vs-claim gaps, missed sibling sites |
| Cannot catch | (too broad to pin regressions on a change) | lateral drift outside the diff |
| Trigger | trigger-based (see process/review.md: version bump planned, ~500+ changed lines / 10+ PRs, high blast-radius touched) | **every round of the PR-native loop** — mandatory when root-running script semantics change (`set -e`/pipefail, traps, sudoers, wrapper) |
| Record form | 1–2 independent passes, integrated by the house session | one round comment over the diff |

- A diff of ~2.5k lines is the upper bound one review pass digests;
  cut rounds smaller. (RM-0057)
- The round diff range is `<merge-base>..HEAD`, re-derived at staging
  time — never `master..HEAD`: the two-dot diff compares endpoints,
  so a master advance mid-session (the maintainer merges a parallel
  wave — and with git worktrees sharing `refs/heads`, a master pull
  in the OTHER worktree moves the ref under a session that never
  pulls itself) surfaces as phantom deletions and a line count that
  reverts master's advance instead of showing the round's material,
  and can push the diff into a wrong tier. The merge-base range is
  immune whichever side moved master; the log-vs-diff divergence
  (`git log master..HEAD` shows the wave's own commits only) is the
  tell (PR #642 round a pre-flight: a 16-file +265/−100 endpoint
  diff over a one-commit wave, #649). (RM-0184)

## The PR-native loop

The loop runs in the pull request's timeline — there is no case folder
and nothing is committed to `internal/reviews/`:

```
commission → Session MAIN implements → birth-PR →
loop owner (single case: the implementer session · batch: a fresh review session) →
round a: review (comment) → fixes →
round b: review (comment) → fixes → … → closing summary → merge
```

The alternation in positions — the fixed sequence every loop session
runs, and every resuming session re-derives from its chain state
(commission plus scratch `posted.log`; the write-through rule stands —
position comes from the session's records, never from reading the PR
back):

| You just… | The one next step |
|---|---|
| pushed the birth-PR | round a's review pass, posted as its "Review a" comment |
| posted a round comment | that round's fix wave (the dispositions) |
| pushed a fix wave | the next round's review comment — or, stop rule holding, the closing summary |
| posted the closing summary | report; the maintainer merges (closure = merge) |

- A fix-wave re-review is itself a full round in the loop's strict
  alternation — birth-PR → review a → comment → fix wave a →
  review b → comment → fix wave b → review c → comment → fix wave c →
  … → closing summary → merge: the re-review of a fix wave takes the
  NEXT letter, posts its OWN round comment (format v2), and that
  comment obeys the same hard seam before the round's own fixes —
  there is no smaller comment-less "check" shape, whatever the
  finding count (a two-finding re-review owes the same comment as an
  opening round). After a PUSHED fix wave exactly two next actions
  exist, both PR comments: the next round's review comment (owed
  whenever the wave touched review-relevant code — "The loop and the
  stop rule") or, once the stop rule provably holds, the closing
  summary — a fix push is never a terminal state. Vocabulary: a round
  is its review plus the disposition of its findings; the fix wave
  shares its round's letter ("fix wave a" dispositions round a's
  findings), and a wave never carries its own letter — historical
  "wave b/c/d" spellings (handovers, older timelines, #412's loop
  status among them) read as the named round's fixes. A session that
  fixes a re-review's findings before its comment, or ends its turn
  after a fix push with neither comment posted, has dropped the loop:
  #407 (rounds b–e posted as a batch after their fixes) and #412
  (round b's B2 fixed in cb4b2384 before round b's comment, which
  posted only on the maintainer's request) are the two live instances;
  the resuming session runs the owed step next and discloses the gap
  in that round's run provenance. (RM-0138)
- Before the first review round runs, the birth-PR exists — its number
  is the case key (citations, comment markers, the PR timeline itself).
  The agent creates the PR itself in every mode (AGENTS.md Rules (the never-commit-on-master rule) —
  approval validity needs the agent as author and last pusher; the
  opencode permission prompt is the runtime gate), and in every mode
  the PR is open before review rounds run, keeping parallel features
  safe (GitHub allocates the number at creation). (RM-0058)
- The round comment is posted BEFORE any fix starts (the hard seam).
  Findings must be inspectable on the PR timeline while nothing has
  been done about them yet, and a fix applied mid-verification would
  change the very tree the remaining findings are verified against.
  The seam is MECHANICAL, not remembered: before the first fix commit
  of a wave, the case scratch `posted.log` must contain the current
  round's comment URL — no entry, no fix. The mechanical form rides
  the chain itself: the fix wave's gate chain OPENS with the re-read
  as its first member —
  `grep -qF "<this round's comment URL>" /tmp/opencode/<case>/posted.log`
  as the chain's first link, so a missing entry reds the chain before
  any gate runs; the checksums duty's `make sums` stays first among
  the gates (agent/gates.md, "Checksums and generated indexes") —
  the seam check precedes it, the two duties compose. A remembered
  re-read between verification and the
  fix has no structural force — prose the session carries drops
  exactly at the verification→fix transition: four sessions skipped
  the seam while carrying the rule text in context, long sessions and
  short alike, each discovering the missing round comment only after
  the fix push (opk-agent-feedback#93); the chain member is what
  makes the safe path the cheap one. (RM-0059)
- Lettering: one letter per round, and the review and its fix wave
  SHARE it (round a's review is comment "Review a", its fixes are
  dispositioned in round a's wake). Letters run sequentially from a,
  never reused, never renumbered; a skipped letter stays burned — a
  chain a, c, d records that b was lost, it does not renumber. Gaps
  burn letters; start at a and spend them in order. (RM-0119)
- Write-through: the loop never reads the PR back. Comments are
  composed from the session's own records (checkpoint files,
  verdict files, the curation accounting) and posted; the posted
  comment URLs are logged to
  session scratch (`posted.log`). Reading the timeline back would
  re-import the whole case into context at every round. (RM-0121)
- The posted.log entry is the posting command's own stdout URL,
  captured directly (`url="$(gh pr comment …)"; printf '%s\n'
  "$url" >> posted.log`) — never reconstructed from follow-up api
  calls or supplementary echo scaffolding: in one session such
  scaffolding twice wrote a fabricated second URL into the log (an
  unrelated comment id, then a GraphQL node id), and the log is the
  seam check's substrate — a polluted log invites a false seam pass
  (pr-00605). Where the harness's shell scanner refuses command
  substitution, the same contract holds piped: `gh pr comment …
  --body-file <f> | tee -a posted.log` — the URL is still the
  posting command's own stdout, teed, never reconstructed (#623
  item 3). (RM-0175)
- The loop cap (default 6) is a hard brake, not a target: from round 5
  on, the loop status reports the distance to the cap; reaching the cap
  hands the case to the maintainer instead of starting another round.
  Reaching the cap is a failure state — it means the scope brake or the
  convergence duty was applied too late. (RM-0120)
- Scope brake (binding in autonomous modes): implement only
  (1) what the case's inventory/commission names and (2) defects in
  what the case's own changes built. Everything else — however found,
  whatever severity — becomes `deliberately not done (recorded)` or a
  deferred work order; no new hardening, no in-passing improvements, no
  cleverness. Two channels for out-of-scope findings: a foreign-topic
  finding (improvement, taste, different class) is a hard stop —
  deliberately-not-done with the reason recorded, or a deferred issue;
  a same-class-beyond-inventory finding is a deferred work order WITH
  an inventory-gap note, never silently dropped. The brake does not
  fight the class-sweep duty — it channels the sweep's
  beyond-inventory findings into work orders. Finished out-of-scope
  work is relocated, never discarded: revert it from the branch, and
  the deferred issue carries the exact pre-revert commit SHAs and the
  pin verbatim, so its own (usually micro) case can reapply directly.
  (RM-0122)
- Scope budget (autonomous commissions): the case's diff stays within a
  small multiple of its inventory; guard or test growth beyond the
  inventory's shape needs a one-line justification in the loop status
  of the round that adds it. (RM-0123)

## The loop and the stop rule

```
review → fix → review the fixes (diff-scope, tier keyed to the wave's paths) → fix → …
```

- A round's disposition covers ALL findings of its review — fixed or
  deliberately-not-done, each one. An instruction like "fix F1 first"
  sequences work INSIDE the round; it does not end the round. One
  diff-scope review per round, batching all of the round's fixes —
  never one per finding or per ad-hoc slice. (RM-0106)
- The cadence authority is the commission: gated modes fire each
  round on the maintainer's go; autonomous commissions run rounds
  back to back inside the loop cap. Pushes and PR creation are the
  agent's job in every mode (AGENTS.md Rules (the never-commit-on-master rule): approvals only
  count when the agent is the PR author and last pusher — the opencode
  permission prompts stay the runtime gate), with the
  `.github/workflows/` permission-denied exception handed to the
  maintainer. In both shapes round completion is reported (naming
  owed-but-not-run reviews), never self-advanced past a gate. (RM-0107)

**Stop rule.** A round is a review plus the disposition of its
findings. A round with no findings at all, or with every finding
deliberately not done, is the degenerate case — nothing changed,
nothing to review.

- Stop when a round leaves review-relevant code untouched: the loop
  closes when that disposition changed no review-relevant code. (RM-0064)
- Review-relevant is everything that has or wires behavior: `files/`
  (including the sudoers/config templates), tests and their pins, the
  Makefile, workflows, `scripts/`. Comments, `docs/`, CHANGELOG and
  bookkeeping are not — the axis is the CHANGE KIND, never the file
  class: comment-only or bookkeeping bytes inside a review-relevant
  file (a citation fix in a test file, #412 b B3) close the loop as
  comments/bookkeeping; "touch code" means source bytes changed
  (executable logic, pins, manifest lines). There is deliberately no
  trivial carve-out. (RM-0065)
- A round whose fixes stay in comments/docs/bookkeeping closes the
  loop. (RM-0066)
- On the non-shipped track, a deliberate-not-done disposition of a
  LOW/INFO code finding opens no follow-on round: the disposition
  changes no code, so the loop closes on it like any no-code round —
  stated explicitly for the non-shipped disposition policy, where the
  recording IS the whole disposition. (RM-0134)
- Any round whose fixes touch production or test code — regardless of
  the findings' severity — owes one more review: a diff-scope review
  of the fix diff, not a snapshot-scope pass. The re-review's TIER
  keys on what the wave's own diff changed, never on the findings'
  severity: a wave making substantive changes to shipped code (source
  bytes changed — the stop rule's change-kind axis, comment bytes
  never count) re-reviews at MED staffing, 2–3 axes — 4 when the wave
  spans multiple shipped subsystems (a class sweep, named in the loop
  status) — because the pass hunts the pre-existing surface around
  the fix, not only the fix bytes (PR #818's rounds b–f surfaced
  pre-existing consent holes, wave-false records and sweep twins a
  one-axis pass over the fix bytes misses); a wave whose diff stays
  in comments, docs or tests re-reviews at low tier, one axis — and
  a comments/docs-only disposition closes without a further round
  (the docs-only close). Severity can still upgrade staffing, never
  downgrade it; only code change extends the loop. (RM-0067)
- A round never declares the loop closed: the closing summary PROPOSES
  closure (the marker's `"state":"closing-proposed"`) with the
  stop-rule check cited ("this round's dispositions touched no
  review-relevant code: files touched = …"), and the MERGED PR is the
  confirmation — the maintainer's merge, not the loop's own words.
  (RM-0115)
- Closure is a recorded step, not only a verdict: the recorded closure
  IS the closing summary's marker — `"state":"closing-proposed"` — and
  the vocabulary never contains `"closed"`, which only the merged PR
  expresses. A closure proposal later retracted (a finding reopened the
  loop) is disclosed in the reopening round's comment; the proposed
  marker stays as history on the timeline. (RM-0118)
- Deferred work orders collected during the loop become issues through
  ONE bundled maintainer gate at loop end — collecting is the round's
  job, filing is the gate's: the round comment's dispositions table IS
  the work order's ledger entry, `gh issue create` belongs to the gate
  alone, and autonomous mode covers round cadence and dispositions,
  never this gate (PR #726 round a filed its collected work order
  ahead of the ask and paid the disclosure; a session that files ahead
  anyway follows that recovery shape: closing-summary disclosure,
  keep/fold/decline ask, append-only gate-record comment). After the
  last fix wave and BEFORE the closing summary, the loop owner
  duplicate-checks every collected work order against the tracker — the open list AND a
  search covering issue TITLES AND BODIES (`gh search issues` covers
  both; #407's title-only search missed two live matches), proposes
  the bundling (same-topic orders share one issue) with title, the
  `from-review` label (provenance: the issue came from a
  review pass — urgency NEVER travels in it), the `prio:` label
  derived from the finding's severity
  (INFO→prio:info, LOW→prio:low, MED→prio:med, HIGH→prio:high; no
  label without a severity), and source pointers. The PROPOSAL lives
  on the PR
  timeline (the closing summary's work-order section); the ASK is
  posed to the maintainer in the SESSION CHAT — both modes: the gate
  is a maintainer decision, and the chat is where the maintainer
  answers (#407 buried the ask inside the comment body — retired).
  The answer is free-form, decided per work order or per proposed
  bundle ("A and B yes, C no") — never a single rigid yes/no over the
  whole set. An answer arriving in a LATER turn (the report must end
  the turn to receive it) records as a follow-up PR comment —
  append-only, naming the resolution per work order or bundle (YES
  filed/folded with issue links, NO recorded), citing the closing
  summary's work-order section; from that comment on, it — not the
  closing summary's snapshot — is the gate's record (the PR #515
  shape). For every YES the agent either files a new issue itself
  (`gh issue create` — the opencode permission prompt stays the
  runtime gate), each issue body citing the birth-PR as its source
  (GitHub cross-references the PR timeline automatically), or FOLDS
  the work order into the matched existing issue with a pointer
  comment carrying the finding and its evidence — folding is an equal
  disposition next to creating, not a fallback. Every NO is recorded
  as deliberately not done, and the closing summary lists the created
  issues and folds alongside the recorded declines. The ask's
  canonical CHAT shape — plain markdown ONLY, no HTML (terminal
  clients render tags as literal text):

  ```
  ---

  CREATE ISSUES? → F3 / F5 / F8

  (free-form per work order or bundle — e.g. "F3 and F5 yes, fold F8
  into #27, F2 no")

  ---
  ```

  Either way the round comments' work-order records remain the
  ledger. (RM-0136)
- The gate's proposal and its execution are DERIVED by walking the
  curated findings table, never composed from the session's
  remembered summary of it: every table row lands in exactly one
  disposition column — filed / folded / dup-recorded / declined —
  never in two (a row listed as a bundle member AND marked dup
  forces an either-or question a walk would have answered upfront),
  never in none; the coverage count is reconciled against the
  table's row count BEFORE the ask is posed (a proposal of 14
  bundles covering 48 of 49 posted findings reached the gate, the
  miss invisible until the closing ledger walk); and the execution
  re-walks the maintainer's approved list the same way — an
  approved fold is its row's disposition, written when the bundle
  executes, not an annotation recovered by the closing summary
  later. Both recorded rounds were saved only by the closing
  ledger's own walk, through append-only addenda and a late pointer
  comment (opk-agent-feedback#221, two sessions: PR #984 round 3,
  PR #1165 round 1). (RM-0250)
- The prio label follows the highest-severity finding recorded in the
  issue — at filing (the derivation above) and after: a round's
  verification re-rating a duplicate-matched finding above the issue's
  current label records the re-rate in the round comment's ledger, and
  the tracker-side resolution — the label swap up (`gh issue edit
  --remove-label … --add-label …`) with the annotation comment
  carrying the re-rated evidence — rides the work-order gate. The
  pre-release cycle tracks its pending MED/HIGH by the `prio:`
  labels, so the swap keeps the upgraded severity visible to the
  cycle's tracking without re-filing — the duplicate-match rule
  (recorded, never re-filed) stays true. (opk-agent-feedback#197)
  (RM-0235)
- Every work order filed at the gate carries exactly one AREA label,
  applied by the filing session in the same `gh issue create` that
  carries `from-review` and the `prio:` label — derived mechanically
  from the work order's own diff surface, mutually exclusive,
  evaluated in precedence order: any `files/**` change → `shipped
  code` (docs/tests riders included by definition — a mixed diff is
  shipped-track); else end-user docs only — `docs/` plus the root
  README.md and CONTRIBUTING.md → `documentation` (docs-ONLY: any
  non-docs rider beside them routes the issue internal); else →
  `internal workflow/tests` (tests/, scripts/, agent/, `.agents/`,
  `.github/`, Makefile, internal/ — every other non-shipped surface,
  AGENTS.md and CHANGELOG included). One label per issue: the
  both-labels shapes are the recorded failure mode (#483
  `documentation` + `shipped code`, #1150 `documentation` +
  `internal workflow/tests`), and a work order with no area label at
  all is a live gap (#1254 was the first). A `size:*` label is never
  set at the gate — Issue Triage derives it from its verdict later
  ([issue-triage.md](issue-triage.md)); a fold keeps the target
  issue's existing area label, and re-derives neither label.
  (RM-0254)
- A filed work order carries no milestone of its own — milestone
  assignment stays with the maintainer: a session that wants its
  filings under a milestone agrees it at the work-order gate's
  bundled ask; otherwise the issues are filed without one, and the
  maintainer assigns or moves them later as needed. A predecessor
  round's milestone pattern is precedent to propose, never a rule to
  mirror. (opk-agent-feedback#198) (RM-0236)
- A FILED work order is self-contained at creation: the issue body
  itself carries the finding's evidence — file:line, mechanism,
  severity, provenance. The two places the detail otherwise lives are
  both volatile: round comments carry full mechanisms for MED/HIGH
  only, and the session scratch dies with its host — the #569–#573
  filing had to be rescued by retroactive evidence-appendix comments
  (#573 alone re-attached 34 findings). The folding pointer-comment
  rule (the finding AND its evidence) governs filing too: the issue
  IS the durable record. (RM-0161)
- A deferred-findings COLLECTION issue states its own scope in the
  title or preamble — file class (shipped `files/**` vs non-shipped
  paths), severity range, source pass — so the gate's fold decisions key on
  it at a glance, never by body archaeology: a policy parenthetical
  that mislabels the composition ("non-shipped-track policy" over
  overwhelmingly shipped-code items) can send a fold to the wrong
  home or suppress one (PR #657's fold re-derived #573's composition
  from the full body; #658). (RM-0185)
- After the work-order gate settles (every YES filed or folded, every
  NO recorded, the closing summary's list posted), the loop's chat
  duties extend exactly once more: the disposition report ends by
  ASKING the maintainer — plain markdown, yes/no — "run the
  `opk-improve-docs` skill now?" (`.agents/skills/`), so the
  maintainer never has to remember the skill exists; the ask rides
  the LATER disposition report, it is never appended to the
  work-order ask itself (the work-order ask keeps its last-block
  position, its own rule above).
  What the skill then does lives in the skill alone and is never
  restated here (the skill stays freely editable without this file
  co-moving). The session never runs the reflection uncommissioned —
  the skill invocation is the commission, exactly like a review
  round. (RM-0140)

## Round typing and tiering

Classify the round's TRACK, then its TIER — both BEFORE staging a
round (never after the fan-out ran) — and state both in the loop
status before the fan-out launches. The tier comes from the round's
diff (`git diff --stat` plus content shape); the track from the PR's
diff PATHS — the blast-radius axis. Shipped means any file under
`files/**` (a mixed diff is shipped-track); non-shipped means
`tests/`, `scripts/`, `.github/`, `Makefile`, `docs/`, `agent/`,
`.agents/`, `internal/`. Tier fixes the round's staffing — axes,
budget, read method — and whether a round is owed at all; it never
decides material (scope), findings policy (track) or verification
(the sizing gate).

| Tier | Axes | Budget per axis | When |
|---|---|---|---|
| **high** | 5–10 staged — 2 independent/axis | ~15 min + coverage map | snapshot-scope only; never a fix-loop round |
| **med** | 2–3 | ~8 min | shipped > ~50 lines / substantive logic; non-shipped per the triggers below |
| **low** | 1 | ~5 min | shipped ≤ ~50 lines; non-shipped standard; fix-wave re-reviews of comments/docs/test waves |
| **none** | 0 | — | no round owed (comments / docs only; closure via the diff-shape proof) |

High tier runs its 5–10 axes never more than 5 concurrent (staged,
backfilled — the account-wide burst cap); the second independent
agent per axis is redundancy replacing depth ("Parallel reviewer
agents"). The release-critical option adds it on top of a
snapshot-scope pass; high tier never staffs a fix-loop round. Med
tier's non-shipped triggers: the round diff exceeds ~150 lines,
touches CI-gating semantics (`.github/`, `Makefile`) or ships
root-running `scripts/` code.

- Track selection is mechanical and checked, not taken on trust: the
  implementing session states it in the PR body at PR creation (the
  line's shape lives in agent/gates.md, "The wave tail"; #516's body
  never carried it, noticed mid-review; #520 had it from the start),
  the review
  session re-derives it from the diff — a shipped path anywhere means shipped-track, mixed
  diffs included (the heavier ladder rows are the price of touching
  shipped code) — and the marker records it
  (`"track":"shipped"|"non-shipped"`, a permanent field in every
  round's marker). A shipped diff misclassified as non-shipped is a
  process finding. CI-visible but non-shipped surfaces (`.github/`,
  `Makefile`, root-running `scripts/`) open at med tier, never low —
  CI breakage is still breakage. Let the ladder overrule
  predictions: it measures diff shape, not intent — a deletion-only
  round carrying +84 prose lines IS a med-tier round. Solo means ONE
  subagent, never a main-solo review — the no-solo rule survives
  every tier and track. Severity can upgrade staffing, never
  downgrade it, and the opening tier is precise: a fix wave's
  re-review keys on the wave's own paths — substantive shipped-code
  waves open at MED (the floor, not a return condition; 4 axes when
  the wave spans multiple shipped subsystems), comments/docs/test-only
  waves at low. Tier and track
  travel in the marker (`"tier":"high"|"med"|"low"`) and in the loop
  status prose. (RM-0124)
- Round typing names what a round's findings say about the loop: a
  round whose findings are predominantly fix-induced is BUILDING, not
  converging — new defects in the case's own fixes mean the built
  surface is still growing — and its loop status must say so
  explicitly, before the maintainer has to. A converging round's
  findings shrink in count and severity; rounds must shrink with the
  diff, and review weight shrinks with them. (RM-0125)

## Review tracks: shipped and non-shipped

Track shipped (shipped code in the diff) keeps the heavier opening
tiers — the weight is justified where defects reach user machines via
`curl | sudo bash`. Track non-shipped covers everything else. The
session split changes WHO runs the loop, never how the review pass
works.

- Non-shipped staffing: standard non-shipped diffs open at low tier
  (one axis); med tier (2–3 axes) opens when the diff exceeds ~150
  lines, touches CI-gating semantics (`.github/`, `Makefile`) or
  ships root-running `scripts/` code. Escalation beyond the ladder's
  opening tier is driven by findings, never assumed: med-tier
  staffing returns after a low-tier round only when round a's own
  findings produce a MED/HIGH. Round budgets for the non-shipped
  track: ≤ 2 round comments and ≤ 1 fix push for chains without
  MED/HIGH findings — a MED/HIGH chain scales with its findings
  instead (the budgets describe the common case, not a cap on
  fixing). (RM-0131)
- Fresh-session entry (the batch shape): a BATCH commission splits
  the roles — the implementing session (session: implementer) ONLY
  implements and opens one birth-PR per case; it never runs the review
  loop of its batch's PRs (its context compounds across cases — 303k
  after six, versus 83–110k flat for fresh review sessions). Each PR's
  loop (curation, verification, dispositions, fixes, comments, closing
  summary) runs in ONE fresh review session commissioned per PR — never
  two: reviews land in fix work almost always, and the first case's fix
  waves would load and anchor the second, spending the freshness the entry
  exists to buy; session startup amortizes through PARALLEL sessions, not
  stacked PRs (rolling, max 2 parallel review sessions under the 5-seat
  subagent cap). A single-case commission keeps the single-session shape:
  the implementer session implements and runs the loop itself, the review
  pass staying a subagent as everywhere. In EVERY shape the review pass is
  ALWAYS a subagent — round a runs ≥ 1 axis (2–3 under the med-tier
  triggers; any shipped file runs shipped-track staffing from the start),
  so the contamination rule holds automatically: every round reads the
  tree through fresh subagent eyes that never saw the session's reasoning,
  and a session that fixed something in round X still gets an unbiased
  round X+1 with no freshness bookkeeping. Session is pure provenance in
  the marker (a permanent `"session":"implementer"|"fresh"` field — batch
  loops carry the fresh value); a main-direct review pass (a `reviewers:0`
  marker) stays a disclosed deviation, never a template. (RM-0132)
- Disposition policy on the non-shipped track: MED/HIGH findings —
  code or docs content alike — are fixed with their class sweep,
  like every track.
  LOW/INFO code findings are deliberately not done, RECORDED in the
  round comment — no fix, no follow-on round, and no new LOW issue
  from a non-shipped diff (deferred issues remain a MED/HIGH
  channel). Two in-round exceptions close claims without opening NEW
  rounds of their own: LOW/INFO findings on comments/docs-only
  content may be fixed in the same round — such fixes touch no code,
  so the round closes on them (the comments-only rule); and a pin
  completion of ≤ ~3 lines that closes a behavioral claim of the
  case's own wave may be fixed in-round — the FIX is in-round, the
  re-review is not waived: a pin completion touches test code, so
  the round still owes its low-tier re-review of the pin diff
  before closing. A true-but-unpinned claim is a claim-audit gap,
  not polish. (RM-0133)
- The in-round exceptions above waive the FOLLOW-ON round, never the
  round comment: the finding posts on the timeline before its fix
  starts, whatever the change kind — reading "may be fixed in the
  same round" as license to fix immediately (comment after commit)
  is the pr-00605 round-b deviation, disclosed and recovered per the
  loop rules; the seam — the posted.log entry before the first fix
  commit, enforced as the fix chain's first member — holds for
  docs-only fixes too. (RM-0176)
- The docs-only close is a default, not a ban on re-review: a
  session MAY run one more low-tier (one-axis) re-review over a
  docs-only fix wave at its own judgment, on either track — the
  docs-only close it modifies is track-independent ("The loop and
  the stop rule": a round whose fixes stay in comments, docs or
  bookkeeping closes the loop, no track qualifier) — the round
  budgets referenced are the non-shipped ones; named in the loop
  status as a chosen re-review, never as an owed round; the stop
  rule and the round budgets stay unchanged. The option pays where the record concentrates: a fix wave that
  re-quotes or newly writes factual tokens (PR #711 round b B1 LOW —
  a wrong version era headed for shipped docs), a round a whose top
  finding was MED, above the in-round exceptions' LOW/INFO bound (PR
  #711 again), a fix wave amending a meta Check enumeration (PR #654
  round b B1 LOW). Base rate as history, 2026-11-17 → 2026-11-21:
  nine docs-class fix-wave re-reviews (PRs #589 #592 #605 #617 #622
  #654 #689 #705 #711) surfaced LOW findings in three — two
  substantive (#654 B1, #711 B1), one style-level (#705 A1) — six
  INFO-only or clean, zero MED/HIGH; one further LOW (#589's
  needle asymmetry) entered as a closing-summary work order and was
  filed as #591, its round b itself posting zero findings. A
  blanket obligation would buy six polish rounds per nine.
  (RM-0198)

## Curation and verification

- Curation: the MAIN session merges and de-duplicates the raw
  reviewer checkpoint files into the round's findings table —
  merges named, drops with reasons, raw→curated counts — at ANY
  volume. There is no curator subagent and no volume threshold
  (issue #423): the delegation never paid — main read the
  checkpoints anyway for its audit duty, the digest arrived as an
  ADDITIONAL document on top of them, and a curator's drops were
  invisible downstream, where verification worked from the digest.
  No digest file is owed; the accounting lives in the round comment
  (provenance line `Curated by: main`). (RM-0126)
- Verification: every curated finding is re-verified against the
  code — and the verification is SIZED BY COUNT: at ≤ 30 curated
  findings the main session verifies inline (no verifier subagents)
  — every MED/HIGH fully re-derived, all LOW/INFO checked; above 30,
  exactly ONE verifier batch of 2–3 PARALLEL sessions on the main
  session's model runs (verdict files per batch) — a hard gate: skipping an owed
  batch is a process deviation only a maintainer disclosure can
  carry, never a time-pressure call. The count axis, not severity:
  the finding generator is a fresh-context reviewer either way, the
  main session re-derives every MED/HIGH in EVERY shape, and past
  ~30 inline verifications the main session's context grows too far
  in late waves — the zone where batches earn their cost; the double
  verification the batch shape produced (batch plus main
  re-derivation) was the single largest review-side cost item
  measured (issue #423). The main session audits the verdicts —
  re-deriving every MED/HIGH itself, spot-checking LOW/INFO; at
  inline size that audit IS the verification. Refuted findings are
  retracted with the refuting evidence named and STAY VISIBLE in the
  round comment (verdict column and `"retracted":N` counter) — a bare
  counter drop without the findings visible is a deviation. Fresh
  context is the bias-reduction mechanism where it is load-bearing —
  the REVIEW pass, never main-solo at any size; the verifier batch's
  value is context economy and parallel re-derivation at volume,
  not a second independent judgment. (RM-0127)
- Severity anchors for process/bookkeeping findings (missing Track
  line, closing keyword, marker fields): MED — a required contract
  element is missing and the codifying rule's history shows live
  divergence; LOW — form drift on optional or bookkeeping prose with
  no divergence path, behavior already correct by other means. The
  non-shipped disposition policy splits at this line (MED is fixed
  with its class sweep, scaling the rounds; a LOW one may close
  in-round under the comments-only rule), so the recorded case shape
  (the marker's med counts) follows the anchor instead of per-round
  re-deliberation (PR #747 round a A1: `Issue:` in place of the
  closing keyword on an intermediate wave — MED kept, both readings
  defensible with no citable anchor; issue #751). (RM-0210)

## Reviewer freshness

The PR-native process runs a single-case loop in ONE session
(Session MAIN implements and runs the loop — the review pass stays a
subagent); a batch commission splits the roles: Session MAIN
implements, and each PR's loop runs in a fresh single-PR review
session ("Review tracks: shipped and non-shipped"). The freshness
the old session rotation
bought comes from subagents instead:

- The session that runs the case also applies the fixes — no handoff
  back; what the substitution preserves is the rotation's core: a
  round's author never reviews their own fixes. Review passes run
  fresh-context reviewer subagents; verification runs main-inline,
  with a fresh verifier batch at volume (see "Curation and
  verification"). (RM-0060)
- Rounds chain inside Session MAIN — the pauses that remain are the
  ask-gates (push, PR creation), the maintainer steerings, and the
  loop cap. An autonomous round never consumes the maintainer's
  visibility window silently: round completion is reported (findings,
  dispositions, owed-but-not-run reviews) in the round comment on the
  PR timeline. (RM-0061)
- The round comment's metadata records who ran the pass — reviewers
  (model + axes), curator, verifiers, tier, track, mode, session —
  so freshness stays auditable from the PR timeline after the fact,
  not from memory. (RM-0063)
- Freshness is measured in subagent contexts, not sessions: every
  reviewer and verifier starts fresh by construction; Session MAIN
  never reviews its own wave solo — main-solo is banned at every
  tier, low tier included — and the single-session case is the
  normal shape, not a self-declared exception needing sanction.
  (RM-0109)
- A freshness violation anyway (a pass ran main-solo, or the author's
  loaded context reviewed its own fixes) is recovered, not improvised:
  the round comment records the deviation, the affected verdicts are
  marked non-authoritative (their resolution status stays open), and
  the next round's mandate has two mandatory parts — re-verify the
  deviant round's CLEAN verdicts, not only its findings, and run its
  own pass over the same range. (RM-0110)

## The round comment contract

One comment per review round, format v2 (nested details):

```markdown
## Review <letter> — <case subject> (round N)

**Round N · <count> findings (<sev breakdown>) · <state> · CI <status>**

<details><summary>Round <letter> — metadata · findings · dispositions · loop status</summary>

Base: <tag> @ <sha> · Diff: <range>
Reviewers: N × <fast-tier model> (axes) · Curated by: main
Verified by: main-inline | N × <the session's model> + main audit (MED/HIGH all, LOW/INFO spot)
CI on last push: <status + check names>
Environment: <opencode version · host layout>
Curation accounting: raw N → curated N (merges named) · dropped 0

### Findings
| ID | Sev | Provenance | Verifier verdict | Summary |
|---|---|---|---|---|

<details><summary>finding details</summary>
…MED/HIGH full mechanism; LOW/INFO one line + anchor…
</details>

### Dispositions (from round <prev letter>)
| ID | Disposition | Commit / Issue | Key evidence |

### Loop status
Review-relevant code touched this round: yes/no → …

</details>

<!-- opk-review {"case":"<pr>","wave":"<letter>","raw":N,"curated":N,"posted":N,
     "retracted":N,"dropped":N,"med":N,"high":N,"state":"…",
     "mode":"gated|autonomous","session":"implementer|fresh",
     "track":"shipped|non-shipped","tier":"high|med|low","reviewers":N,
     "curator":"main","verifiers":N} -->
```

- One comment per review round, format v2: visible at level 0 ONLY the
  headline and ONE status line (round, finding count + severity
  breakdown, state, CI status) — notification mails strip details
  content, the status line is what survives. The outer details block
  (level 1) carries metadata, curation accounting, findings and
  dispositions tables, loop status. Per-finding detail prose nests one
  level deeper; TWO levels maximum (deeper nesting renders
  unreliably), and a blank line follows every `<summary>` tag (tables
  and headings inside details render only with it). The `opk-review`
  marker is the LAST line of the comment body, OUTSIDE the details —
  "last line of the comment" is the tooling invariant, not "somewhere
  in a details block". State vocabulary: `"open"` for round comments,
  `"closing-proposed"` for the closing summary — `"closed"` is never
  written by the loop itself; the MERGED PR is the confirmation. The
  closing summary is the one exception to nesting: it keeps the
  disposition ledger table and the stop-rule check visible at top
  level (the one-view chain record) and nests only per-finding
  evidence. (RM-0128)
- Mechanical fields derive from the session records at posting, never
  from the draft: marker counts are an image of the posted findings
  table, and provenance timestamps come from the posting records
  (posted.log, `date -u` in the posting command) — a pre-written
  timestamp estimates a fact GitHub stamps itself (pr-00589 round b
  posted 12:16Z over a 12:13:26Z comment), and a recalled marker count
  corrupts the machine-readable record with no pin able to catch it
  after posting (pr-00593 round a's draft carried a wrong HIGH count
  over a 0-HIGH round — caught re-reading the draft, issue #597).
  The end stamp is never drafted as an estimate: it is either the
  comment's own posting stamp (GitHub stamps it — no draft can carry
  that value) or a boundary record read BEFORE the body is composed,
  never normalized after posting, and the wrong-source arm —
  checkpoint stamps quoted as host stamps — is the recorded stumble
  at the composition step of the rule that reads the boundary
  records first ("Parallel reviewer agents"); the pre-posting
  self-check compares every drafted timestamp against the clock — a
  value in the future of the posting time is provably fabricated
  (opk-agent-feedback#121, three sessions: PR #866 round a's
  13-minutes-future end stamp, pr-00971 round c, pr-00977 round
  b/c). The past-fact half (opk-agent-feedback#151, three sessions):
  a timestamp the session's own records already hold is still
  fabricated when composed from working memory — pr-901 round a
  wrote a rerun-dispatch stamp 29 minutes late, PR #1058's round b
  drafted a precise-but-wrong value recalled from memory (17:12:37Z
  over the record's 18:14:55Z) and PR #1201's later rounds typed
  fuzzy placeholders over complete records (00:39:0xZ over
  00:38:41Z) — the drift hit exactly the recalled-not-read shapes
  while pr-901's paragraph was otherwise log-accurate, PR #1058's
  round-a stamp and PR #1201's round a transcribed correctly — so
  every timestamp line in a round comment is pasted from its record
  at composition time, and a value that cannot be copy-pasted from a
  record does not get written. (RM-0170)
- The closing summary's marker carries `"wave":"z"` and CASE-TOTAL
  counts — raw/curated/posted/retracted and MED/HIGH summed across
  rounds, reviewers summed, tier = the closing round's — never the
  last round's letter (two markers would claim one wave). Corpus
  precedent: PR #564, the pilot shape every closing summary since has
  matched. (RM-0166)
- The CI status fields assert only **completed** runs — the headline's
  `CI <status>` and the metadata's `CI on last push:` alike: while a
  push's run is still in progress the line says so (`CI: push 2 run in
  progress`), and closure/merge waits for the finished state — a
  "green" claim over a running check is true of nothing (PR #531's
  closing summary claimed both pushes green while push 2 still ran;
  the correction comment followed when the lane failed). Completed
  alone is not sufficient either: right after a push, `gh pr checks`
  can serve the PREVIOUS push's completed runs — the assertion keys
  on the CURRENT commit's runs (fresh run IDs for the pushed HEAD),
  never on whatever completed list the CLI happens to serve first;
  the check NAME list is identical across pushes and carries no
  commit identity, the run URLs do (PR #642 pushes 2–4: the watch
  reported 7/7 from push 1's run IDs over push 2's commit, caught by
  keying on run identity, #650). And the identity probe names the
  FULL 40-char sha, DERIVED mechanically — the canonical form `gh
  run list --commit "$(git rev-parse HEAD)"` (agent/ci-watch.md,
  "The empty run list") — never typed from
  memory: the short-sha reflex served an empty list three times
  over runs that were already registered (`gh pr checks` showed
  them in the same second) while the full sha resolved them
  instantly (PR #654's fix push, #656), and a memory-reconstructed
  40-char tail is strictly worse — it queries a commit that does
  not exist and serves the same empty list as registration lag
  (opk-agent-feedback#96, four sessions: the filer's the short-sha
  reflex, the three confirmations' reconstructed tails). The
  completed-and-identity
  assertion this bullet governs is necessary, not sufficient — a watch
  that WAITS on these runs adds the conclusion leg (the CI-watch
  rules, agent/ci-watch.md). (RM-0154)

The watch itself — the native watch, its wrapper, the rc
interpreter, tolerated-red lanes, the empty-run-list diagnosis —
lives in [ci-watch.md](ci-watch.md): load that file before the first
CI wait (the implementer's entry into it: [gates.md](gates.md),
"The wave tail").

- Size guard: GitHub caps one comment at ~64k characters; a comment
  that would exceed ~60k is SPLIT into part 1/2 (each part with its
  own marker and a `"part":1|2` field) — content is NEVER trimmed to
  fit. Preferred over splitting: per-unit comments (one per
  file/round) when the process shape allows them. (RM-0129)
- PR-body edits for wave-authored claims are bookkeeping and
  sanctioned (#516 corrected body claims mid-loop per its round a A2;
  adding a missing `Track:` line at discovery is exactly this
  bookkeeping); the timeline record stays in the append-only comments
  — a body edit never replaces a round-comment entry, and the body's
  CONTENT carries a boundary with it: the body holds the wave's own
  claims and steering records, never the loop's ledgers — findings,
  dispositions, per-round evidence updates, fix-commit enumerations,
  sabotage-cycle lists and CI refresh lines are round-comment
  material only, and a body edit that accumulates them comes back
  out on maintainer steering (pr-839 rounds a–b's findings section,
  pr-01078's per-round evidence updates, pr-01164's disposition
  paragraph and CI lines — opk-agent-feedback#98, three sessions).
  (RM-0153)
- PR-body prose that asserts live tracker state — an issue's
  open/closed, a label's population count — names its observation
  scope ("open at PR creation", "…by 2026-11-16") or is dropped:
  tracker state mutates in seconds (the maintainer closed #542 37 s
  after PR #555's creation, staling its body's "open" claim before CI
  finished), and the round comments, not body prose, are the durable
  record. Correcting such a claim afterwards is the body-edit
  bookkeeping this section sanctions. (RM-0158)

## Fixes close classes, not sites

- A fix wave owes a class sweep: grep the anti-pattern across every
  shipped file — and the docs that claim the invariant — not just the
  finding's file. (RM-0069)
- The sweep result is recorded in the round comment's dispositions
  (what it found beyond the listed lines), so the next review can
  audit it. (RM-0070)

## Render-output findings (the convergence frontier)

The render-output class — raw interpolated display rows, externally
sourced values reaching transcript rows uncleaned (the display-twin
class) — is closed by program, not by review-round accretion: the
2026-12-14 convergence decision (#1074) froze the frontier and
drained the class once. The program — tier criteria, phase sequence,
fold list, the tiered pin process — is the record
[internal/records/render-output-convergence.md](../internal/records/render-output-convergence.md).

- Render-output findings of the raw-interpolation class never become
  their own issue, wherever they surface — review rounds, hygiene
  sweeps and maintainer triage alike: the default disposition is a
  recorded residual in the round comment's dispositions (or the
  sweep's findings list) — reported and verified like any finding,
  but no issue, no in-round fix, no follow-on per-row fix wave. The
  campaign's interim mechanics are spent: while the batch ran
  (frontier freeze 2026-12-14 → close 2026-12-17, #1076's final PR),
  every such finding was ONE ledger line into #1056 (the population
  ledger, format: file:line, value source, one sentence) riding the
  work-order gate's fold arm — collecting was the round's job,
  filing the gate's — and since the close that arm has no live
  target. A raw row the current case's own changes built is that
  case's in-scope defect (the scope brake, "The PR-native loop") and
  fixes in its own wave, not a recorded residual. The exception is a
  finding that surfaces a NEW channel with real forgery potential
  (MED+): it stays its own issue. Render-mechanics findings (wrong
  cause rendered, wrong channel, wrong vintage, false-green gates)
  are not this class — they disposition normally. (RM-0241)
- The class's drain was the convergence sequence — #943
  (scrub-idiom fix) first, then the MED waves #1071 and #1073, then
  #1075 (Tier A: census, triage ledger, twin conversion), then #1076
  (Tier B: log rows, kit-internal rows, shared drive pattern) —
  which drained the mapped population once and closed with the
  ledger #1056 on 2026-12-17; no NEW cluster-per-issue render case
  is commissioned, and a round that finds render rows routes them
  per the frontier rule above. (RM-0242)

## Who records what

Four places carry review knowledge, each with exactly one job:

| Place | Records | Mutability |
|---|---|---|
| Round comment (PR timeline) | **what was found + how dispositioned** — findings with IDs, verifier verdicts, dispositions, loop status | append-only: never edited; corrections land in later rounds or the closing summary |
| Fix commit (message) | **what was done**; finding IDs qualified (`(#293 a S1)`, legacy `(0.0.41f C1)`) | git history |
| Birth-PR (the case key) | the chain itself — comments in letter order, pushes, CI runs; the loop writes it, never reads it back | the timeline is the case's ledger |
| Corpus at tag `review-corpus` | the archived repo-file era (0.0.38–0.0.57) | frozen history — cite the tag |

- The disposition ledger in each round comment is the record the next
  round starts from — the timeline as a whole is the case's ledger,
  and any summary of it is a summary, not a substitute: per-finding
  dispositions with rationale live in the comments' disposition
  tables. (RM-0071)

## Finding provenance

- Every snapshot-scope review records which release introduced each
  finding: `git log -L`/`-S` to the oldest commit touching the
  offending code, then `git tag --contains` for the first release
  that shipped it. (RM-0072)
- Distinguish two dates in the table: *bug-form since* (the reported
  behavior first existed) and *code since* (the site's age — older
  where a fix reshaped an old bug without closing it). (RM-0073)

## Verification duty

- Every reviewer-agent finding is re-verified against the code before
  it enters the round comment — by the fresh verifier subagents, with
  the main session auditing (see "Curation and verification");
  unverifiable claims are
  dropped or marked `unverified`. (RM-0074)
- A finding whose mechanism rests on shell semantics — special
  builtins, `set -e` interactions, xargs rc folding — is probed
  empirically in scratch BEFORE the verdict posts: round b's Y2
  (pr-00568) confirmed a worker re-source failure that was dead code
  in every kit shape (`.` aborts the worker under dash AND bash-as-sh,
  ENOENT and EACCES alike), and the correction had to ride a later
  round comment. A CONFIRMED verdict over an unprobed mechanism is
  `unverified`, not confirmed. (RM-0162)
- The empirical probe owed before a shell-semantics verdict is the
  VERIFIER'S OWN probe. A reviewer-reported "empirical" result is a
  lead-in that may guide what to probe, never evidence that discharges
  the probe: a reviewer checkpoint can carry a probe claim that is
  wrong (PR #729 round a — two reviewer axes asserted the same
  bracket-expression mechanism, one checkpoint claiming an empirical
  on-host match; the verifier's own scratch probes under dash and bash
  refuted it, keeping the wrong MED out of the findings table — it
  retracted into the round comment's "Retracted/ghost findings"
  section, visible as every retraction owes: "the verification probe
  is the record"). Probe artifacts that decide a verdict live in the
  round scratch and are named in the round comment or retraction.
  (RM-0199)
- A CONFIRMED verdict covers the finding's MECHANISM, never the
  incidental factual tokens of its prose — numbers, version eras,
  SHAs, names carried in the finding's own wording. Fix text that
  re-quotes a finding's figures into shipped docs, rule text or
  records re-measures each token at the primary source before it
  lands (PR #711 round b B1 LOW: the re-quoted "0.0.36-era" stamp
  was 0.0.11–0.0.14 by `git log -S`; the mechanism verdict it rode
  on was correct). (RM-0197)
- A figure the session itself generates — probe output, corpus counts,
  suite tallies — and lands in records, rule text, commit messages or
  PR bodies is derived by a counting command whose output is pasted or
  cited, never transcribed by eye from scrolling output: the probe
  output IS the primary source, and an eyeballed count is a draft, not
  a measurement (PR #724 round a C1 — a first-hand figure read off
  probe output landed wrong in record, PR body and commit message; a
  deterministic recount refuted it only after the commit). The
  timestamp twin: a date claim checked against git output derives
  from `git show -s --format=%aI` (authored) or `%cI` (committed)
  with the zone offset CONVERTED to the record's zone, never the
  locale-rendered date — a host rendering `git show` in +01:00 shifts
  day boundaries against UTC-dated records, and the reviewer finding
  built on that rendering retracted only by showing the conversion
  (PR #742 round a A3). The sweep-list twin: a class-sweep grep
  prints a LIST — a figure written beside it is a count the grep
  never produced: the number rides `… | wc -l` (or the structured
  query) with the output pasted and the sites enumerated by open
  class, never an eyeballed read of the list ("15 form-arm sites"
  over a 14-line grep list, PR #791 round a C2; an eyeball-merged
  figure carried for hours from truncated chat-phase greps, PR #813
  round a B1 — opk-agent-feedback#47). The aging leg: a figure
  derived early in the session is re-derived at LANDING time — the
  number was grounded when the greps ran and is a memory hours later;
  the record must land the measurement, not the memory.
  (RM-0200)
- A completeness claim in a commit message or PR body states only what
  the session derived itself, cited by its own grep or sweep pattern.
  Restating a reviewer axis's coverage self-report as the record's
  assertion inherits its unverifiability (PR #724 round b A1 — a fix
  commit restated round a's sweep line as "swept clean"; the re-review
  found two bare sites of the exact class the line claimed gone);
  restating requires an independent derivation or an attributed form
  ("per round a's sweep axis, not re-derived") — never the bare
  assertion. (RM-0201)
- A claim about what a make target touches enumerates its transitive
  scans, not just its prerequisites — the re-derivation includes what
  the named commands recursively traverse: pr-00586 round a's A1 read
  `make release` as the unit lane only (no e2e prerequisite) and
  concluded the dumps tree untouched, while the unit lane's tree-wide
  citation scan walks `tests/e2e/dumps/` — the maintainer's live
  `make test` died rc 2 on container-owned dump files (#587, #588
  §3). (RM-0168)
- Retractions stay visible in the round comment's "Retracted/ghost
  findings" section — they calibrate how much to trust the next
  unverified claim. (RM-0075)
- A review round MAY run sabotage spot-checks — execute a failure
  path instead of reasoning about it: delete (never comment out) the
  construct on a committed, clean tree, observe the failure the way
  production would, restore, re-run green; reader-window conditions
  per "Parallel reviewer agents". When a prior round's verdict was
  reached by reasoning alone, the successor executes at least one
  representative failure path of it. (RM-0112)
- Sabotage spot-checks run only against SECURED work, re-secured
  before EVERY single cycle: the cycle starts from a verified-clean
  tree (`git status --porcelain -- "$S"` empty for the target file;
  commit or `git stash` pending work first), and the post-sabotage
  restore is
  verified content-based — grep the construct the fix introduced,
  never rc alone (rc 0 holds for the pre-fix and post-fix version
  alike, the wipe is invisible to rc by construction; an `--amend`
  that commits nothing new after an edit means the edit was already
  wiped). Restores reset the file to its index state — every edit
  since the last commit or stage is silently lost. A mid-cycle quick
  fix (worst case: pin and sabotaged construct share one file —
  committing would bake the sabotage in, `git stash` mixes both) is
  secured by the unconditional pre-restore copy out of the tree, with
  recovery re-applying only the fix hunks from that copy (recurrence
  2026-11-16: PR #568 round c Z3; #577 option 2.a). Why: PR #441 round
  b D1. The full rule and incident chain: agent/gates.md;
  [learnings.md](learnings.md) L4. (RM-0139)

## Suites are the standing review

Between reviews, the unit/e2e suites are the review (see also the
"shrink the next one" rule in
[process/review.md](../internal/process/review.md)):

- Every finding class that can become a test, lint rule or consistency
  guard becomes one in the same wave that fixes it. (RM-0076)
- Root-script behavior changes owe the e2e suites immediately, not
  "later". (RM-0077)
- The debt's due date splits by change class: root-run code changes
  that alter SEMANTICS (rc contracts, traps, sudoers, provisioning,
  wrapper) or BEHAVIOR (new refusal/skip/abort arms, changed control
  flow — including the `sh/*.sh` libs the installer sources, which
  run as root during install, #638) owe both e2e suites in the wave
  itself; message- or comment-only changes to root-run code may ride
  to the release gate. Either way the debt is recorded once — and
  any later session
  that runs both suites green on a committed tree discharges it (tree
  SHA + counts into the ledger; that record doubles as the fresh
  comparator the next count claim needs). (RM-0113)
- Record the environment in the round comment (opencode binary version,
  host layout). On kit-managed hosts the wrapper intercepts
  `opencode --version` for the agent user (stdout empty first, the
  sudoers refusal then on stderr) — the sanctioned source is the
  kit-managed binary itself:
  `/usr/local/lib/opencode-permissions-kit/bin/opencode --version`
  (maintainer-confirmed, issue #750; the version-probe discipline
  unchanged — strict `grep -oE` extract, empty means unknown, never a
  guess). A probe that stays empty after both legs records the honest
  degradation: wrapper-managed, version not asserted (PR #747's
  Environment line). (RM-0078)
- A disposition claim ("closed", "never dereferences", "any … aborts")
  owes a behavioral test, not prose: every such claim in a round
  comment or code comment names its pinning test in the same wave —
  otherwise it is not a claim, it is a hope. (RM-0079)

## Review focus: shipped code first, pins at a floor

- **Shipped code is the primary scrutiny target; a pin's quality bar is
  a floor, not a ceiling.** The code that runs on user machines —
  `files/` including the sudoers/config templates, the Makefile,
  workflows, `scripts/` — must be very good, and review rounds spend
  their attention there first. A pin's full quality bar is what
  [learnings.md](learnings.md) L4 names: it discriminates
  (sabotage-verified — it fails when its behavior breaks) and it sits
  before the suite's summary gate. A clunky pin that fails loudly is
  DONE. Fixture elegance, wording polish and structural beauty beyond
  the floor are foreign-topic taste findings — the scope brake's
  channel applies: deliberately-not-done with the reason recorded, or a
  deferred issue, never a fix wave. Polishing a WORKING pin inside a
  round (reviewer finding or fix-wave "improvement" alike) is exactly
  that in-passing improvement, and the process is the safety net that
  makes stopping early safe: rounds re-review every fix wave, sabotage
  spot-checks execute failure paths, the standing suites re-run every
  wave — a pin that works today can still be improved later, when a
  real defect shows the need. Sibling rule on the writing side:
  [conventions.md](conventions.md#pin-cost-budget-unit-suites).
  (RM-0130)

## Parallel reviewer agents

Execution choreography (fan-out staging, axis-prompt construction,
checkpoint mechanics, comment writing): load the `opk-review-pass` skill
(`.agents/skills/opk-review-pass/`) — the rules below stay authoritative
here.

- The main agent runs a model the MAINTAINER selected at session
  start — both house tiers run main sessions (GLM-5.3/GLM-5.4 and
  GLM-5.3-Flash; substitute your provider's pair on a foreign
  setup) — and owns the verification duty on whichever model it runs;
  every reviewer subagent runs the provider's cheaper fast tier
  (house instance: GLM-5.3-Flash). The main session's duties —
  curation, verification, the audit, loop ownership — are
  model-independent: whichever model the maintainer picks, the same
  session runs them. The reviewer pairing is a cost decision, not a
  capability ranking: a strong-tier call costs ~20× a fast-tier call
  (maintainer figure, 2026-12-02; per-token ratios vary by pricing
  venue), so a 3–4-reviewer round staged on the strong tier consumes
  a day's budget — and rate-limit guidance that names the strong
  model for large fan-outs describes non-review batches and never
  sets reviewer staffing (reviewers read their tier from this rule;
  the commissioned redundancy pass below is the sanctioned
  strong-tier exception) (2026-12-02: a round-a fan-out was staged
  on the strong main from exactly that reading, caught by the
  maintainer's interjection before launch; issue #877). (RM-0080)
- Reviewer subagents get ad-hoc axis prompts per session (mechanical
  sweep, security, quality); the durable spec any reviewer prompt
  implements is the subagent output contract (the final-chat-answers
  rule below) plus the finding vocabulary: stable finding IDs, house
  severities, findings index, provenance. (RM-0081)
- A coverage claim is NEVER verified via the mechanism that makes
  the claim — guards, manifests and checklists are themselves review
  objects: enumerate the executed commands / on-disk files
  independently before repeating what they report. (RM-0082)
- For snapshot-scope reviews (the release trigger), a second
  independent pass from a different context — a different model
  family and/or an operator setup that
  keeps the house skills out — is the strongest redundancy. Repo-level
  skills are visible to every session in the checkout, so that
  independence is the commissioning operator's doing, not the loading
  agent's self-restraint; a redundancy pass that loaded a house skill
  anyway discloses it in its report's `Skills:` provenance line.
  Integration duties: full per-finding verification by the main
  session, honest provenance in the report header (model, tree, what
  ran on which host), findings recorded as reported with verification
  marks, and a calibration section naming what each side missed and
  why. (RM-0083)
- Invocation shape governs orchestration capacity: a fan-out-capable
  main session is the preferred shape for every review; a setup that
  cannot fan out subagents (the 1.x `/review` subtask shape) is
  merely adequate for diff-scope rounds and never enough for
  snapshot-scope passes. (RM-0084)
- Fan-out is staged, never launched at once: the standard cap is 5
  concurrent reviewer subagents on ANY tier — the provider's burst
  limit is account-wide, not per-model (ten simultaneous flash
  launches cost three restarts in pr-00211; the 2026-10-22 meta run,
  an over-wide 8-seat batch launch, lost 1 of them) — backfilling
  one seat as each agent returns. An explicit USER-named cap for the
  case — up (10, 20, … bigger plans allow more) or down — overrides
  the standard in either direction; the agent never raises the cap
  on its own; a dedicated process may define its own cap for its
  fan-out — it applies within the process's scope only, and no
  process defines a higher cap than the standard (precedence: USER >
  process cap > default 5). (RM-0108)
- Sabotage spot-checks mutate the tree the fan-out reads: they run
  only (a) before the fan-out launches, (b) after all reviewer agents
  returned, or (c) in a scratch worktree. A window that overlapped
  readers anyway is disclosed in run provenance (windows + mutated
  files), and every subagent report is then screened in BOTH
  directions: findings shaped like a sabotage artifact (false
  findings) and clean verdicts on mutated constructs citing no
  clean-tree anchor (false cleans). An unanchored verdict on a
  mutated construct is not evidence — re-verify or re-run that unit. (RM-0111)
- The read-only discipline a reviewer prompt states is
  substrate-wide, never content-scoped: file contents, refs, checkout
  state and the index are all shared substrate. A reviewer verifying
  blob bytes at a commit uses `git show <sha>:<path>` / `git
  cat-file` (read-only object access), never `git checkout` — a
  checkout of a ref swaps the shared working tree to another commit
  with every commit's contents untouched (the tree is clean before
  and after), so the tree each concurrent sibling is reading switches
  mid-read, a mutation a content-scoped "modified nothing" verdict
  cannot see.
  Any ref/checkout movement is disclosed in the checkpoint's process
  note — one line in the checkpoint file naming the movement, beside
  the launch/return timestamp lines (the voluntary disclosure that
  surfaced the first live window: PR #982 round b, RB1).
  (opk-agent-feedback#220) (RM-0237)
- A verification tool that WRITES as a side effect runs against a
  copy of the tree, never the shared tree: the rules-meta audit —
  a docs wave's natural health check — is not read-only; its INDEX
  regeneration (run whenever the meta-tree walk is clean and the
  generator is present) stages a temp file beside the INDEX and
  replaces the INDEX with mv whenever the regenerated bytes differ
  (byte-identical on a fresh tree, a real replacement the moment
  the tree's INDEX is stale), so a reviewer running it bare
  mid-fan-out writes into the shared substrate the substrate-wide
  read-only rule above exists to protect — and on a stale-INDEX
  tree the write also lands the exact mutation the parity suite's
  freshness pin would have reddened on. The sanctioned arm is the
  tool's own root override: copy the tree to session scratch (git
  metadata and the e2e trees excluded — the audit reads rule
  files and metas only), then `RM_AUDIT_ROOT=<scratch-copy> sh
  scripts/rules-audit.sh` — the copy takes the write, the verdict
  is identical, the shared tree stays untouched (probed 2026-12-11:
  the copy-run replaced a deliberately staled INDEX in the copy
  while the shared tree's INDEX kept its mtime and bytes). The arm
  generalizes: any verification instrument with a write side
  effect — audit, generator, report that refreshes its own
  substrate — runs against a copy while the fan-out reads the
  tree. First live workaround: PR #1004 round a's quality-axis
  reviewer tar-copied the tree to scratch and ran the audit there,
  invented from the script's header comment, no rule naming it.
  (opk-agent-feedback#226) (RM-0239)
- Reviewer prompts for recurring blind-spot surfaces name the class
  explicitly, not just the file; a gate or claim about path operands
  is tested against its slash forms (`x/`, `x//`, `x/.`). (RM-0085)
- A shipped code block is reviewed through its failure mode, not its
  happy path: an axis covering docs commands asks what the block does
  WHEN IT FAILS as pasted — "executable as printed" verifies the
  happy path only, and three axes passed a block whose failed check
  gated nothing until the maintainer caught it (pr-00600; the
  compound-shape rule lives in
  [conventions.md](conventions.md#docs-code-blocks-paste-safe-commands)).
  (RM-0172)
- Checkpoint discipline: each reviewer agent appends findings to a
  side file after every completed section (empty sections get a
  `clean` line) — end-synthesis turns are the primary failure mode,
  and checkpoints survive them. Side files live under session scratch
  OUTSIDE the reviewed tree; the round comment's run provenance
  absorbs them. (RM-0086)
- Checkpoint files timestamp every subagent (one line at launch, one
  at return) — the minute budgets are guidance without enforcement;
  the timestamps are the evidence base that will validate or
  recalibrate them. A stamp line is the EXECUTED output of `date -u`
  in the appending command itself — never a value the reviewer
  composes, remembers or estimates, never a script variable, never
  an unexpanded `$(date …)` literal: a hand-composed stamp is a
  fabricated value, and every recorded future-dated return stamp was
  one (written by a plain file write with no `date` run). A reviewer
  that cannot run `date` writes the window as unmeasured, never as a
  guess. (opk-agent-feedback#250, opk-agent-feedback#322) (RM-0092)
- The main agent records one HOST timestamp at fan-out start, at
  every reviewer return (the boundary-stamp rule below) and at end —
  the host records are the run's timing record, and subagent windows
  are read from them. A reviewer's checkpoint stamps are ordering
  evidence inside its own checkpoint file, never clock-grade
  provenance: the recorded future-dated return stamps were estimated
  values, not readings from any clock (verified against the session
  DB — the return lines were written by plain file writes with no
  `date` executed, and the reviewers run on the same host as the
  main session), so the "sandbox clock" framing that licensed them
  is retired; a stamp disagreeing with a host record is quoted as a
  labeled checkpoint value in the completion-disagreement note the
  host-order rule below prescribes. (RM-0114)
- Every phase boundary the run provenance will name — fan-out start,
  each reviewer return notification, verification start and end,
  posting — takes its host `date -u` AT the boundary into the case
  scratch: provenance prose composed later quotes those records only,
  and a window without a stamp is written as unmeasured, never
  approximated (PR #726 round a — reviewer-return and verification
  windows posted as elapsed-time estimates were all falsified by the
  round-b fan-out clock, and the correction had to ride round b's
  provenance, append-only). The collection is a mechanical form, not
  a prose duty (opk-agent-feedback#230, three sessions): a per-round
  stamp file opened at fan-out start, every named boundary appending
  `date -u | tee -a` — a boundary whose stamp was skipped has
  nothing to transcribe, and pr-01006 round b composed estimated
  verification and posting stamps for exactly such unstamped
  boundaries with the rule loaded in context; a return value skewed
  against the host clock (sandbox skew) is unmeasurable at
  normalization — checked, and its window written as unmeasured,
  never normalized into a host value. The composition step is
  mechanical, not remembered: at draft time the boundary records are
  read FIRST and timestamps are transcribed from them — a host
  timestamp never comes from checkpoint material. The reviewer
  checkpoints carry checkpoint stamps (the checkpoint-timestamp rule
  in this section),
  and a checkpoint stamp quoted as a host stamp — or an estimated
  window whose host record exists — is the recorded stumble: a
  checkpoint return value posted as a host stamp with a fabricated
  skew note, an invented future window — three sessions: one quoted
  a checkpoint stamp over host records that sat in the case scratch,
  one filled an unmeasured boundary with the checkpoint value, one
  quoted a checkpoint pair as a window the host records contradicted
  (opk-agent-feedback#45). Checkpoint stamps are ordering evidence
  inside one checkpoint file, never provenance sources for a host
  value — the one sanctioned appearance of a checkpoint stamp in
  provenance is the completion-disagreement note the host-order rule
  below prescribes (host order authoritative, the disagreeing stamps
  quoted as labeled checkpoint values). (RM-0202)
- The async return boundary is stamped FIRST on the resume: the
  first action on a subagent return notification is the host `date
  -u` into the case scratch — labeled as THAT reviewer's return —
  and only then is the checkpoint file read; the
  read-the-checkpoint reflex is the recorded skip (three sessions:
  pr-00950 round a — all three returns unstamped; PR #1034 round a —
  no return stamp taken, one mid-verification stamp mislabeled
  `fanout-end` while the reviewer still ran; pr-01131 round a), and
  a stamp's label names the boundary it records, never a
  neighboring one. The unstamped window is disclosed as unmeasured
  (the boundary-stamp rule's disclosure arm above) — the disclosure
  is the rule failing, not its safety net: every background-result
  resume opens with the stamp. (RM-0244)
- When checkpoint stamps and the host's return notifications disagree
  about completion order, the HOST observation is authoritative for
  the record: the provenance line names the host completion order and
  quotes the disagreeing checkpoint stamps as labeled checkpoint
  values — never as host values, never edited to match the host order
  (the both-sources spelling; the boundary-stamp rule above carves it
  as the one sanctioned appearance of checkpoint stamps in
  provenance). The disagreement is the expected shape, not a
  contradiction: checkpoint stamps are not guaranteed measurements
  (the planning rule's host-measured-only arm; the
  checkpoint-timestamp rule's estimated-stamp shape), so both
  sources are recorded and one of them is authoritative (pr-01131
  round a: checkpoint order C then S, host order S then C, recorded
  together). (RM-0245)
- Med-tier diff-scope rounds: ~8 minutes per agent; low-tier rounds
  (one axis — shipped ≤ ~50 lines, standard non-shipped, fix-wave
  re-reviews of comments/docs/test-only waves) run ~5 — batched greps, targeted
  reads, no whole-file reads of the big scripts; unclear after one
  follow-up
  read → mark `unverified`, move on. The tier ladder above fixes the
  budgets. The numbers in the axis PROMPT are scope-limiters and
  stay there as written; PLANNING (round pipelines, targets) uses
  the observed 8–10 minutes per axis, measured by host timestamps
  only — checkpoint stamps are not guaranteed measurements, so
  budgets and overrun targets are never enforced against them (the
  percentage-overrun target was dropped 2026-10-31, issue #324).
  (RM-0087)
- High-tier snapshot-scope passes: ~15 minutes per agent PLUS a
  coverage map — every
  shipped file gets at least one grep-anchored look, every deferral is
  recorded as one in the checkpoint; the coverage map is the real
  budget, the minutes only its ceiling (agents cannot watch clocks —
  they spend sections). (RM-0088)
- Release-critical high-tier passes: prefer a second independent
  agent per axis over a longer single agent — redundancy replaces
  depth, and ghosts cross-cancel before they reach the main agent.
  (RM-0089)
- Final chat answers are EXACTLY one status line plus the file
  path(s) — no findings, no excerpts, no file content (the subagent
  output contract): the checkpoint/verdict FILE is the
  deliverable; a response beyond the status line enters the lead's
  context and is ignored, and the violation is disclosed in the next
  comment's run provenance. A subagent's final message lands in the
  parent session's context — that IS the bloat path; the file is the
  transport, the response only the pointer. (RM-0090)
- A session close (window, terminal, host) kills running reviewer
  subagents mid-fan-out: the completion notification never arrives,
  and the checkpoint file keeps its launch line only. Recovery is a
  follow-up subagent call WITH the dead child's sessionID — it JOINS
  the existing session and continues it (fresh re-read of what it
  needs, same checkpoint file, same finding-ID namespace), so partial
  work and provenance survive where a fresh re-spawn loses them; the
  restart is disclosed in the round comment's run provenance (PR #655
  round b, #667). (RM-0186)

## The pre-release review cycle

The release trigger ("version bump planned") runs its snapshot-scope
pass as its own cycle BEFORE the release, never on the release PR.
The 0.1.0 gate (PR #818) ran the snapshot pass and five fix waves in
one session — 120 curated findings (21 MED, 1 HIGH), rounds a–f —
because the release PR was the one case carrying every finding
topic's fix detail: the session context passed 500k tokens
(maintainer-reported) before the closing summary. The cycle splits
the jobs: review rounds discover and file, fixes run as normal
PR-native cases. Every round is a fresh MAINTAINER commission — the
agent never commissions or self-advances a round (the
cadence-authority rule of the PR-native loop applies verbatim); the
maintainer's recipe lives in
[process/review.md](../internal/process/review.md).

- A pre-release review round is a PR that carries only its review:
  the maintainer-commissioned session branches
  `review/pre-<target>-round-<N>` from CURRENT master with an EMPTY
  commit (`git commit --allow-empty` — GitHub refuses a PR between
  identical heads) and opens the PR itself; push and PR creation are
  the agent's in every mode, and a review-only PR has no fix waves
  to hand the last-pusher role back (approvals only count from
  someone who is neither author nor last pusher). The round is ONE
  full snapshot-scope pass — round a, high tier, lettering per-PR:
  round a plus the closing summary, the round identity carries the
  branch name, never a letter — and its PR body says
  `Track: non-shipped (review-only)`, the paths parenthetical's
  sanctioned substitute for a zero-path diff. (RM-0219)
- One fresh session runs each round — fan-out, curation,
  verification, disposition, round-a comment, closing summary — and
  it NEVER implements: every finding's fix is commissioned as its
  own single-case PR with its own loop. The economics are the batch
  shape's measurement turned onto the release: the implementing
  session compounds across cases (303k after six), fresh review
  sessions stay flat (83–110k) — the 0.1.0 gate paid the compounding
  shape, the cycle pays the flat one. (RM-0220)
- Disposition at a pre-release round files EVERYTHING: all findings,
  MED/HIGH included, are filed or folded through the work-order gate
  (topic bundles, `prio:` label from severity, self-contained
  evidence, duplicate-checked); the in-round fix exceptions never
  apply here, and the MED/HIGH-fixed policy governs the fix cases
  those issues commission, never the review round. A finding the
  maintainer declines is recorded as deliberately not done in the
  tracker, not fixed. (RM-0221)

The render frontier is a filing-routing rule, not an in-round fix
exception, so it applies to a pre-release round unchanged:
raw-interpolation render findings are recorded residuals per the
convergence frontier (the "Render-output findings" section) — never
issues, except that rule's new-channel MED+ arm.
- The maintainer commissions round N+1 when the cycle's post-tag
  MED/HIGH issues are
  dispositioned — a merged fix or a recorded decline — and every
  round branches from CURRENT master, so fixes and deliberately
  landed features are simply inside the next snapshot: no
  stale-review window exists, and the feature freeze is the
  commission's convention, not a mechanism. The cycle stops at a
  round whose curated findings carry zero MED/HIGH that are both not
  already in the tracker and introduced after the last release tag —
  a finding that duplicate-matches an open or declined issue is
  recorded, never re-filed (a declined MED otherwise re-blocks the
  stop forever), and a MED/HIGH whose introducing commit the last
  release tag already contains (derived per finding via pickaxe +
  `git tag --contains`, the provenance-addendum mechanics rounds 2
  and 3 each produced on request; for a duplicate-match the SURFACED
  finding's commit decides — a post-tag mechanism riding an older
  open issue is a new defect, a pre-tag match is backlog with its
  issue) is backlog by definition: shipped
  with the previous release or earlier, still filed or declined,
  never a stop or release blocker (the 0.1.1 cycle's first run
  measured new-MED discovery flat at 6/4/5 across rounds, all
  pre-tag — the stop secures regression-freedom for the new surface,
  not discovery-exhaustion over the legacy base). With the stop
  holding, the cycle ends; master is releasable once every post-tag
  MED/HIGH the cycle surfaced — its own filed findings and its
  recorded duplicate-matches — is dispositioned (the release gate's
  check; the round-sequencing above already guarantees it for the
  cycle's own filed findings).
  (RM-0222)
- The release PR after a stopped cycle is bookkeeping only — the
  VERSION bump, the regenerated SHA256SUMS and the release-sums docs
  blocks — and owes no review round (tier none, closure via the
  diff-shape proof); the agent runs the bump chain and is the PR's
  author and last pusher. A release PR carrying anything beyond the
  bump chain is not this shape: the normal ladder and track rules
  apply to what it carries. (RM-0224)

## Release gate

- Before cutting a release: the pre-release cycle stopped clean —
  its last round surfaced zero MED/HIGH that are both beyond the
  tracker and introduced after the last release tag, and every
  post-tag MED/HIGH the cycle surfaced (filed or
  duplicate-matched) is dispositioned
  (a merged fix or a recorded decline) — **and**
  no unmerged PR carries an unresolved `opk-review` marker **and**
  both e2e suites are at baseline level with zero skips. Only then
  tag. (RM-0091)
