# Issue Triage — pilot record and calibration

> Status: **CURRENT** (living reference). The operative rules live in
> [agent/issue-triage.md](../../agent/issue-triage.md); this record
> carries why the process has its shape, the pilot data behind its
> calibration constants, and the open follow-ups. The pilot ran with
> working documents kept outside the repository (maintainer-local
> handover and run notes); this record is the durable summary.

## The problem

Review passes over PRs keep finding pre-existing, out-of-scope
defects; the loop's scope brake correctly defers them, and the
work-order gate files them as `from-review` issues. That conveyor
produced a queue of well-recorded but *unprepared* findings:

- the maintainer — not the code author — has to assess them without
  code detail knowledge;
- an implementer session commissioned over one paid the discovery
  tax every time (drift, sibling hunt, pin landscape) before the
  first fix;
- sibling classes surfaced one wave at a time — a review round found
  one more site, deferred it, and the next wave repeated the cycle.

The Issue Triage process moves that discovery work to a cheap,
dedicated, commissioned session BEFORE the wave: verify the finding
against the code, census the sibling class, price the fix, post an
A–E verdict comment, label `triaged`. The implementer session then
starts with a current, complete inventory.

## The process in brief

A commissioned session takes a batch (the five oldest open
`from-review` issues without `triaged`, or an explicit list — the
batch is a work budget, not an issue count), runs the per-issue
procedure from [agent/issue-triage.md](../../agent/issue-triage.md),
and posts one verdict comment plus the `triaged` label per issue. The
maintainer keeps all decisions: implementation order, priorities
(`prio:*`), closing (verdict D recommends, the maintainer closes),
fold decisions, and the E answers. Triage is deliberately just-in-time
— it runs roughly one batch ahead of commissioning, not as a backlog
drain: triaged information decays in days (measured: a filing
snapshot's cites all drifted within one day; a body's own corrected
line numbers were stale again within days), and merged waves shift
lines massively. Milestone need overrides FIFO: when the triaged pool
points at the next release target but the current one needs food, the
maintainer names the batch explicitly.

## Pilot scope and data

Six runs, 2026-12-19 to 2026-12-21, all on the main-tier model, every
run inside the session budget, zero skips:

| Run | Date | Mode / note | Issues | Verdicts | Queue after |
|---|---|---|---|---|---|
| 1 | 12-19 | default, pre-sizing-rule handover | #934–#949 | 3 C, 1 B, 1 A | 29 |
| 2 | 12-19 | default | #970–#997 | 5 B | 24 |
| 3 | 12-20 | default; first E | #998–#1011 | 4 B, 1 A, 1 E | 17 |
| 4 | 12-20 | explicit milestone batch (0.1.2) | #1019–#1048 | 5 B, all root-run | 19 |
| 5 | 12-20 | default; first B with 0 siblings | #1027–#1052 | 5 B | 8 |
| 6 | 12-21 | default; first planned amortization | #1081–#1115 | 5 B, zero root-run | 3 |

30 issues total; the queue went 34 → 3 (six issues left the queue
between sessions — closures count against inflow). Two of run 1's
three Cs were over-splits under the pre-sizing handover (see below);
the third ran as a deliberate three-PR experiment. The first E
(#1011) closed inside the same session: the maintainer decided in
chat, the warm session posted the answer comment, no re-triage
needed. Implementation waves over triaged issues produced PR #1119
(252 changed lines), #1116 (290) and #1117 (916 first push → 1238
after the review rounds) — the size data that calibrated the bands.

## Calibration findings

1. **Sizing bands** (the verdict B/C boundary). The repo had no
   single-PR size value — only the ~2.5k review-pass digest bound
   (review-concept.md, "Review scope") and the ~150-line non-shipped
   med-tier trigger. The
   pilot first used a ~400-line estimate threshold, then two
   measurements corrected it: estimates must price PINS by class
   (grep pin ~3–8 lines, behavioral probe ~15–30, symlink/chain
   fixture ~30–50 all-in — the #974 estimate priced sites and came
   out ~6x light against the landed wave), and the ceiling is the
   maintainer's lived upper bound — PR #1117 at 916 first-push /
   1238 final changed lines ("roughly the upper limit, maybe 20–40%
   more"). Final bands: comfort ≤ ~900 estimated total diff lines
   (code + pins, comments included — comments are ~25% measured,
   over 50% in shipped files); split above ~1250; review rounds grow
   waves ~35% (916 → 1238). All bands are Richtwerte.
2. **Multi-topic is not a split trigger.** The first C rule split by
   topic count; the #934 experiment (17 rows, 4 topics, ~220–350
   estimated lines, one track) showed the over-split — two of three
   slices collapsed back to one-wave shape. Decomposition still
   always happens (it bounds the sweeps and structures the
   inventory), but only the sizing rule decides B vs C.
3. **The flood pipeline.** A sibling flood (three layers in a row
   each finding unrecorded members — #1041's bare-failure-arm class)
   is drained by a definitive census plus a one-time partition, in
   the convergence-program shape (cf. the render-output convergence
   record): the
   warm wave deposits the census (every layer's patterns, angles
   saturated, consumer-classified member/context/non-member rows, a
   partition proposal), the partition runs as planned waves.
   Validated end-to-end on #1141 — three waves, all fixed, class
   closed.

## Learned failure modes → countermeasures

Each entry is a live incident; its countermeasure is now a rule in
[agent/issue-triage.md](../../agent/issue-triage.md):

- **Mechanism-keyed sweeps miss same-resource siblings.** Live case
  #1130: the triage sweep, review round a and the wave's grep all
  missed a warning-suppression sibling; one plain `manifest.conf`
  census would have found it. Countermeasure: the resource census as
  the third net; angle saturation for shape-diverse classes.
- **Implementer waves treat the triage comment as complete.** Live
  case #1128: the wave re-derived a boundary-bounded grep instead of
  the recorded kit and was blind beyond the inventory.
  Countermeasure: the comment's patterns are marked a reusable kit;
  the wave's own L2 sweep duty is stated in the comment — validated
  next by #1141, whose sibling was caught by the wave's own sweep.
- **The scope-brake reflex defers cheap same-class work.** Live
  cases #934 PR1, PR2 and #1141: three waves filed work orders for
  finds the maintainer would have folded in on a one-line ask.
  Countermeasure: ask-first — same-class finds before the first fix
  ask the maintainer; deferral only on NO.
- **Sibling floods via drip-feed.** Live case #1041 → #1141 →
  reviewers finding more. Countermeasure: the flood rule — definitive
  census plus one-time partition plus the end-of-wave depot (the
  scope-brake law itself stays binary — open follow-up below).
- **Body claims decay in days.** Five claim classes measured:
  consequence prose, numbers, inventory counts, pin-landscape claims,
  connective tissue. Countermeasure: every claim class is audited
  against HEAD; probes over reading where executable; forensics
  before reproduction.

## Open follow-ups

Each item is deliberately OUT of the integration PR; each is its own
PR over the normal wave process when picked up:

- **Repo-law candidates** (five, groupable into four PRs):
  1. the scope brake (review-concept.md, "The PR-native loop") is
     binary — "everything else becomes
     deliberately not done or a deferred work order" — and needs a
     third arm: the immediate maintainer ask on same-class finds from
     the wave's own sweep (three live cases above);
  2. proportional deferral — the in-round fix exception list
     (comments/docs-only, ≤3-line pin completions) has no arm for
     ≤ ~3–5-line code fixes in the wave's own family, so a one-line
     fix pays full work-order bureaucracy;
  3. filing sweep notes: the two-independent-angles rule should bind
     note AUTHORS too (single-pattern notes missed members in three
     of five measured cases), and classified sweep TABLES in issue
     bodies (the pr-01099 form) make confirmation sweeps minutes
     cheap — one filing-process PR covering both;
  4. loud inventory-gap notes: a beyond-inventory finding in a review
     round should carry the scope brake's inventory-gap note audibly
     and
     mandate the named class sweep (in #1128 round a it deferred
     "the broader surface" unnamed, and round b paid 12 findings).
- **Marker conventions** (pilot observation, decision pending): do
  no-action context rows belong in `siblings` (one run counted 8 of
  11 "siblings" as context), and should amortized issues carry an
  `amortized-in` marker field so statistics do not undercount.
- **Model tier sampling:** six runs all ran the main tier, all in
  budget; the flash-tier candidate (a mechanical docs-only batch)
  never appeared. Unsampled, not urgent.

## Maintainer-side forms

The maintainer's paste crib stays maintainer-local (it is convenience
layering, not canon); the shapes it carries:

- **Batch commission:** point a session at
  [agent/issue-triage.md](../../agent/issue-triage.md) with a batch
  spec — default (leave empty), explicit list (`Issues: 1019, 1021,
  …`), or a milestone list; steerings optional ("max 3 today").
- **Implementer commission:** the task line plus one paragraph
  pointing at "Implementer-wave duties over a triaged issue" in the
  agent doc — re-anchor, own sweep from the kit, all inventory rows
  in scope, ask-first on same-class finds.
- **E answer while the session is warm:** decide in chat; the session
  posts the decision comment (its wording, the maintainer's
  decision); a pure decision needs no re-triage.
- **Flood steering:** on a flooding class, halt single-find intake —
  commission the definitive census and the one-time partition; the
  warm wave's last work product is the census depot on the
  class-carrier issue.
