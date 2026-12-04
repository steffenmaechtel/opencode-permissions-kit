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
  implementing session states it in the PR body at PR creation
  (`Track: shipped|non-shipped (paths)` — #516's body never carried
  it, noticed mid-review; #520 had it from the start), the review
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
- The PR body's closing keyword is the issue-closure selector,
  stated at PR creation like the Track line: a wave that fully
  dispositions its case issue writes `Closes #<issue>`, an
  intermediate wave writes `Ref #<issue>` — GitHub auto-closes
  everything a closing keyword names, so only the final wave closes
  (the commissioning-side rule, process/review.md "Commissioning a
  case (the PR-native loop)"). Two live misses drove this, both
  2026-11-16: PR #557's merge left #556 open (closed by hand), and
  PR #559's body lacked its `Closes` until the maintainer edited it
  in. (RM-0160)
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
  exactly ONE verifier batch of 2–3 PARALLEL strong-tier sessions
  runs (verdict files per batch) — a hard gate: skipping an owed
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
Verified by: main-inline | N × <strong-tier model> + main audit (MED/HIGH all, LOW/INFO spot)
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
  (RM-0170)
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
  FULL 40-char sha: `gh run list --commit <short-sha>` served an
  empty list three times over runs that were already registered
  (`gh pr checks` showed them in the same second) while the full sha
  resolved them instantly — a short-sha match is not a reliable
  identity probe (PR #654's fix push, #656). The completed-and-identity
  assertion this bullet governs is necessary, not sufficient — a watch
  that WAITS on these runs adds the conclusion leg (the CI-watch rule
  directly below). (RM-0154)
- The preferred CI watch is the NATIVE watch — `gh pr checks <PR>
  --watch` (gh 2.106.0): it blocks until every check finishes and
  exits 0 when no check failed or still pends — a skipped lane counts
  as green (the e2e path filter's designed skip shape on docs-only
  diffs), so the completed-AND-success conjunction these CI lines
  gate on holds over the lanes that ran — keyed on the PR's current
  head with no hand-rolled counting. `--fail-fast` bounds the wait on red,
  `--interval <seconds>` bounds the poll rate (house shape: 30),
  `--required` narrows to merge-required checks; rc=0 is the green
  assertion for the CI line, rc=1 is interpreted, never read bare —
  the watch exits 1 on an empty check list, a conflicting PR or
  registration lag, exactly as on a failed check (the wrapper and
  interpreter rules directly below). The native watch keys on the
  PR's current head, never on one pinned commit: run-identity claims
  over a specific full sha (the CI-fields rule above), per-lane
  verdicts with tolerated-red lanes excluded, and continuation past
  an accepted red lane keep the hand-rolled polling loop as the
  documented FALLBACK. The fallback keeps every rule of this unit:
  it gates on the per-run conjunction — `status: completed` AND
  `conclusion: success`, keyed on the same current-commit run
  identity (probed by the full 40-char sha) — never on a count of
  completed entries: a completed count is
  blind to failure by construction, and the `gh run list --json
  status,conclusion` output carries both fields per run (pr-00732's
  closing-phase watch counted completed entries and would have
  reported ALL-COMPLETED over two completed-but-failed runs — the
  maintainer's cross-check caught it; cancelled lanes show the same
  shape: completed with a non-success conclusion). The counting leg:
  the watch's own count goes through `grep -o … | wc -l` or a
  structured query (`jq 'length'`), never `grep -c` or `grep -oc` —
  gh serves the `--json` run list as ONE line (the default table
  prints one line per run, and a count grep there matches free text —
  titles, branch and workflow names can carry the counted word — not
  structured fields) and `grep -c` counts LINES, so
  an `-ge 2` gate over the one-line form can never fire past 1 and
  the loop burns its whole
  polling budget while its own captured output already shows both
  runs completed and successful (pr-801's closing watch, ~9 minutes
  and 28 polls; pr-808's, killed mid-budget — both failed in the safe
  direction: a lost cycle, no false verdict; the
  line-versus-occurrence rule is owned by conventions.md
  "Source-counting pins" — opk-agent-feedback#60). (RM-0206)
- The native watch runs inside a WRAPPER whose START phase pays the
  registration lag: GitHub can take up to about a minute after a
  push before the runs are served to the check query, so the wrapper
  opens with `sleep 90` — free on wall time, the slowest lane
  dominates a 7-lane watch at ~6–8 minutes and the only lost case is
  a lane that starts fast AND fails red inside the window (rare,
  minutes cheaper than a misdiagnosed empty list) — then up to 3
  attempts of `gh pr checks <PR> --watch --fail-fast --interval 30`
  in a BACKGROUND shell, retrying only on `no checks reported`, the
  lane table to a TS-suffixed scratch log and the rc to its own
  `watch-rc-$TS.txt` file (parallel e2e logs share the TS scheme and
  never mix). Non-tty output appends the FULL lane table per
  refresh — a 7-lane log holds the table ~8 times over a ~7-minute
  watch — so the log is read from the TAIL, never whole; the lane
  table is one row per lane, so `tail -<lane-count>` is the whole
  verdict (7 rows for today's 7 lanes — the count grows with the
  lane set). The retry leg never fired across the pilot
  series (PRs #890, #891, #905, #915, #916 — every watch exited
  rc=0 on attempt 1). Canonical invocation, session scratch,
  background shell:

  ```sh
  TS=$(date +%Y%m%d-%H%M%S)
  mkdir -p "/tmp/opencode/<case>"
  log="/tmp/opencode/<case>/watch-$TS.log"
  rcfile="/tmp/opencode/<case>/watch-rc-$TS.txt"
  sleep 90
  for i in 1 2 3; do
      rc=0
      gh pr checks <PR> --watch --fail-fast --interval 30 \
          >"$log" 2>&1 || rc=$?
      printf 'attempt %s: rc=%s\n' "$i" "$rc" >>"$rcfile"
      [ "$rc" = 0 ] && break
      grep -q 'no checks reported' "$log" && { sleep 90; continue; }
      break  # real red lane or conflict — interpret, never retry
  done
  tail -7 "$log"  # whole verdict — one row per lane, widen on growth
  ```

  The rc capture rides `|| rc=$?` with rc zeroed first — the
  `cmd; rc=$?` spelling aborts under a `set -e` script before the
  loop can branch on the failure (the rc-capture rule in
  conventions.md, "Fail-loud detector sweeps"). (RM-0232)
- The MIDDLE phase interprets the watch exit — rc=1 is never read
  bare: an empty check list and a failed check need different fixes.
  (1) `gh pr view <PR> --json mergeable,mergeStateStatus` — only
  `CONFLICTING`/`DIRTY` is a conflict (`BLOCKED` just says checks or
  reviews pending and coexisted with clean rc=0 watches); a
  conflicting PR runs no workflows at all, the diagnosis stops, the
  rebase lands with its manifest commit BEFORE `make test` (the
  post-commit sequence in agent/gates.md — post-rebase is its
  classic case), and the watch re-runs on
  the pushed head. A `CONFLICTING`/`DIRTY` read in the first ~90 s
  after ANY push — plain or forced — is a lag candidate, not a
  verdict: the PR view can still serve the PRE-push snapshot with
  the old head sha; re-probe after ~90 s with `headRefOid` paired
  before diagnosing anything. (2) Mergeable with no checks served:
  registration lag — the wrapper's retry leg; the run-list side of
  the same state is the empty-run-list rule below. (3) The lane
  table populated: a real red lane — name the lane; `gh pr checks
  --log-failed` refuses while a run is in progress, and the per-job
  log via `gh api repos/<org>/<repo>/actions/jobs/<id>/logs`
  delivers the failing step while the remaining lanes still run
  (PR #899). rc=0 needs no interpreter — a post-watch mergeable
  probe is a cross-check, never a requirement. (RM-0233)
- A PR carrying TOLERATED-RED lanes — the maintainer's decision that
  named lanes run red for reasons outside the wave's code, another
  session owning the fix — is watched on the LANE SET, never on the
  bare rc, and the wrapper's `--fail-fast` leg is dropped: the
  tolerated lanes fail within seconds (9–14 s) and would end the
  watch before any deciding lane finishes (minutes — the cited
  comments' e2e tables span 2 m 21 s to 6 m 36 s). Shapes that
  hold: pair `--fail-fast` with `--required` where the tolerated
  lanes are non-required checks (the suggested, not yet live-run
  shape), or run the watch WITHOUT `--fail-fast` to completion and
  read the FINAL lane table keyed on the non-tolerated lanes — the
  workflow-level conclusion can be red while the lane table is
  green-minus-tolerated (unit and e2e are separate runs; the
  per-lane table carries the verdict). Continuation past an accepted
  red exit: `gh pr checks --watch` cannot wait for the REMAINING
  lanes — every re-run exits 1 immediately on the still-red lane —
  so watch each run by id, `gh run watch <run-id>` WITHOUT
  `--exit-status`, and read the final `gh pr checks` table after.
  Run selection iterates ALL ids: `gh run list --commit <full-sha>
  --jq '.[0].databaseId'` returns one run per WORKFLOW — an `.[0]`
  pick watches only the unit run while e2e lanes still pend
  (PR #899). (RM-0234)
- An EMPTY run list over the full sha is diagnosed by the PR's
  `mergeable` state FIRST: a CONFLICTING PR runs no workflows at all —
  the website shows the conflict banner while the API's run list just
  looks empty (`mergeable: CONFLICTING` / `mergeStateStatus: DIRTY` is
  the only API-visible tell) — so the round comment's CI line names
  the conflict, the diagnosis stops there, and the CI checkpoint
  moves to the post-rebase push. Two waves regenerating the same
  artifact (INDEX.md, SHA256SUMS) serialize: the second PR opens
  conflicting after the first merges and owes its rebase before any
  CI claim (PR #742, born conflicting from PR #740's minutes-earlier
  merge, its round a mis-diagnosed lost push events over the empty
  list — the fix push showed the same emptiness, and CI started only
  after the rebase). The third state: an empty list over the full sha
  on a NON-conflicting PR is registration lag, never "no runs" — the
  runs are registered but not yet served by the commit query (three
  instances: pr-0800 round b, after a force-push with mergeable
  UNKNOWN — `gh pr checks` served the lanes with run URLs while the
  commit query stayed empty, `gh run view --json headSha` settled
  identity; pr-808 push 2, a plain push with MERGEABLE/BLOCKED — the
  checks-watch served "no checks reported" and a later full-sha
  re-probe resolved; PR #839's round-b closing phase — the same
  full-sha query listed both runs minutes later;
  opk-agent-feedback#63). The probe that settles it: `gh pr checks`
  for the lanes, then
  `gh run view <run-id> --json headSha` — the full sha in the RUN
  object is the identity, and the CI line waits for that re-probe
  instead of concluding no runs. (RM-0207)
- Size guard: GitHub caps one comment at ~64k characters; a comment
  that would exceed ~60k is SPLIT into part 1/2 (each part with its
  own marker and a `"part":1|2` field) — content is NEVER trimmed to
  fit. Preferred over splitting: per-unit comments (one per
  file/round) when the process shape allows them. (RM-0129)
- PR-body edits for wave-authored claims are bookkeeping and
  sanctioned (#516 corrected body claims mid-loop per its round a A2;
  adding a missing `Track:` line at discovery is exactly this
  bookkeeping); the timeline record stays in the append-only comments
  — a body edit never replaces a round-comment entry. (RM-0153)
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
  tree (`git status --porcelain` empty for the target file; commit or
  `git stash` pending work first), and the post-sabotage restore is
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

- The main agent runs a strong default model and owns the
  verification duty; every reviewer subagent runs the provider's
  cheaper fast tier (house instance: GLM-5.3 or GLM-5.4 as the
  strong main, GLM-5.3-Flash as the fast tier — substitute your
  provider's strong/fast pair). The pairing is a cost decision, not
  a capability ranking: a strong-tier call costs ~20× a fast-tier
  call (maintainer figure, 2026-12-02; per-token ratios vary by
  pricing venue), so a 3–4-reviewer round staged on the strong main
  consumes a day's budget — and rate-limit guidance that names the
  strong model for large fan-outs describes non-review batches and
  never sets reviewer staffing (reviewers read their tier from this
  pairing; the commissioned redundancy pass below is the sanctioned
  strong-tier exception) (2026-12-02: a round-a fan-out was staged on
  the strong main from exactly that reading, caught by the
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
  launches cost three restarts in pr-00211) — backfilling one seat as
  each agent returns. An explicit USER-named cap for the case (10, 20,
  … bigger plans allow more) overrides the standard upward; the agent
  never raises the cap on its own. (RM-0108)
- Sabotage spot-checks mutate the tree the fan-out reads: they run
  only (a) before the fan-out launches, (b) after all reviewer agents
  returned, or (c) in a scratch worktree. A window that overlapped
  readers anyway is disclosed in run provenance (windows + mutated
  files), and every subagent report is then screened in BOTH
  directions: findings shaped like a sabotage artifact (false
  findings) and clean verdicts on mutated constructs citing no
  clean-tree anchor (false cleans). An unanchored verdict on a
  mutated construct is not evidence — re-verify or re-run that unit. (RM-0111)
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
  recalibrate them. (RM-0092)
- Agents stamp with their own (sandbox) clock — the main agent records
  one HOST timestamp at fan-out start and end so subagent windows can
  be normalized against it, and notes observed skew in run
  provenance. (RM-0114)
- Every phase boundary the run provenance will name — fan-out start,
  each reviewer return notification, verification start and end,
  posting — takes its host `date -u` AT the boundary into the case
  scratch: provenance prose composed later quotes those records only,
  and a window without a stamp is written as unmeasured, never
  approximated (PR #726 round a — reviewer-return and verification
  windows posted as elapsed-time estimates were all falsified by the
  round-b fan-out clock, and the correction had to ride round b's
  provenance, append-only). The composition step is mechanical, not
  remembered: at draft time the boundary records are read FIRST and
  timestamps are transcribed from them — a timestamp never comes from
  checkpoint material. The reviewer checkpoints carry sandbox stamps
  (the checkpoint-timestamp rule in this section), and a sandbox stamp
  quoted as a host stamp — or an estimated window whose host record
  exists — is the recorded stumble: a sandbox return value posted as
  a host stamp with a fabricated skew note, an invented future
  window — three sessions: one quoted a sandbox stamp over host
  records that sat in the case scratch, one filled an unmeasured
  boundary with the sandbox value, one quoted a sandbox pair as a
  window the host records contradicted (opk-agent-feedback#45).
  Checkpoint stamps are normalization input for the sandbox-clock
  rule, never provenance sources. (RM-0202)
- Med-tier diff-scope rounds: ~8 minutes per agent; low-tier rounds
  (one axis — shipped ≤ ~50 lines, standard non-shipped, fix-wave
  re-reviews of comments/docs/test-only waves) run ~5 — batched greps, targeted
  reads, no whole-file reads of the big scripts; unclear after one
  follow-up
  read → mark `unverified`, move on. The tier ladder above fixes the
  budgets. The numbers in the axis PROMPT are scope-limiters and
  stay there as written; PLANNING (round pipelines, targets) uses
  the observed 8–10 minutes per axis, measured by host timestamps
  only — sandbox clocks drift, so budgets and overrun targets are
  never enforced against them (the percentage-overrun target was
  dropped 2026-10-31, issue #324). (RM-0087)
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
- The maintainer commissions round N+1 when the cycle's MED/HIGH
  issues are
  dispositioned — a merged fix or a recorded decline — and every
  round branches from CURRENT master, so fixes and deliberately
  landed features are simply inside the next snapshot: no
  stale-review window exists, and the feature freeze is the
  commission's convention, not a mechanism. The cycle stops at a
  round whose curated findings carry zero MED/HIGH not already in
  the tracker — a finding that duplicate-matches an open or declined
  issue is recorded, never re-filed (a declined MED otherwise
  re-blocks the stop forever). With the stop holding, the cycle ends;
  master is releasable once every MED/HIGH the cycle surfaced — its
  own filed findings and its recorded duplicate-matches — is
  dispositioned (the release gate's check; the round-sequencing
  above already guarantees it for the cycle's own filed findings).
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
  its last round surfaced zero MED/HIGH beyond what the tracker
  already held, and every MED/HIGH the cycle surfaced (filed or
  duplicate-matched) is dispositioned
  (a merged fix or a recorded decline) — **and**
  no unmerged PR carries an unresolved `opk-review` marker **and**
  both e2e suites are at baseline level with zero skips. Only then
  tag. (RM-0091)
