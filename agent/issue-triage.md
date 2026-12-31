# Issue Triage — prepare deferred-work issues for commissioning

Operative rules for the triaging session: batch selection, the
per-issue procedure, verdicts, the comment contract — plus the duties
a commissioned implementer wave owes over a triaged issue. Design
history, pilot data and the calibration constants live in
[internal/records/issue-triage-pilot.md](../internal/records/issue-triage-pilot.md);
the maintainer side (batch steering, commissioning forms) is
documented there. Every rule below carries its live pilot incident —
six runs, 2026-12-19 to 2026-12-21, 30 issues.

## Mission

A triage session PREPARES deferred-work issues so a later implementer
session starts working without a discovery phase. It implements
nothing: its outputs per issue are exactly one comment, the
`triaged` label, and — on A/B/C verdicts — one `size:*` label
derived from the cost estimate. Implementation order and priorities
stay with the maintainer; `triaged` is a preparation statement, never
a scheduling or priority one — and the size label is the same kind
of statement: a triage-time estimate of the implementing wave's
diff, never a commitment over it.

## Load before starting

- [learnings.md](learnings.md) — L2 (sweep discipline) and L3 (claim
  audit) govern every sweep; L2's loose-scan-first and wrap-blind
  rules are mandatory, and the continuation-join-before-grepping duty
  rides the same file's Keep-doing list.
- [conventions.md](conventions.md) — "Referencing review findings":
  qualify provenance as `(#<PR> <round> <ID>)` when re-quoting it.

## Pre-flight (once per session)

1. `gh auth status` — if it fails, report and stop.
2. Run `sh tests/check-host.sh` (the AGENTS.md session-start duty; it
   is cheap, and one pilot run skipped it).
3. Ensure the labels exist (create only if missing; every
   description must stay under GitHub's 100-character cap — a longer
   one dies with HTTP 422):

   ```sh
   gh label list --json name --jq '.[].name' | grep -qx triaged ||
       gh label create triaged --color 1d76db \
           --description "Issue Triage: verified, sibling-swept, verdict posted (priorities stay in prio:* labels)"
   gh label list --json name --jq '.[].name' | grep -qx size:S ||
       gh label create size:S --color c5def5 \
           --description "Triage estimate ≤ 150 diff lines"
   gh label list --json name --jq '.[].name' | grep -qx size:M ||
       gh label create size:M --color fef2c0 \
           --description "Triage estimate > 150, one PR per the sizing rule"
   gh label list --json name --jq '.[].name' | grep -qx size:L ||
       gh label create size:L --color e99695 \
           --description "Triage estimate: 2+ PRs (verdict C split plan)"
   ```

4. `git fetch origin --prune`; compare `git rev-parse HEAD` with
   `git rev-parse origin/master`. On divergence, say so in the
   report, proceed against local HEAD, and record that HEAD sha in
   every verdict comment.

## Batch selection

Default (unless the maintainer named issues):

```sh
gh issue list --label from-review --state open --limit 200 \
    --json number,title,labels \
    --jq '[.[] | select(.labels | map(.name) | any(. == "triaged") | not)]
          | sort_by(.number) | .[0:5] | .[].number'
```

Oldest first (lowest numbers — they carry the most drift). Fewer than
five is normal. Empty result: report "queue empty" and stop.

The batch is a WORK budget, not an issue count — a single fat issue
(one that itself carries several findings) is a perfectly normal
batch. **Batch honesty:** if the batch turns out heavier than it
looked, finish the issue you are on — comment plus label, clean —
then stop and report the skipped issues; they stay unlabeled and the
next session picks them up. Never stretch the session budget.

Explicitly named issues override the query (any labels;
`from-review` is not required for them). The maintainer steers the
cadence: just-in-time batches over the issues they intend to
commission next, milestone batches feeding the current release
target, or a single fat issue on purpose.

## Per-issue procedure

For each issue in the batch:

1. **Read** the body and its existing comments (`gh issue view <N>`).
   If an earlier triage comment is present (grep for the
   `opk-triage` marker — a crashed prior session), complete its work
   instead of duplicating it. An open maintainer question in the
   comments is an INPUT, not noise: answer what your verification can
   answer (in the verdict comment's Notes); name what you cannot
   answer as an E blocker.

2. **Decompose multi-topic issues.** A body carrying several distinct
   findings (common in residual-collection issues) is listed as topics
   T1..Tk; each topic gets its own bounded sweep. The decomposition
   structures the inventory table — it never decides the verdict by
   itself: topic count and site count alone are NOT split triggers
   (the #934 pilot experiment — a 17-row, four-topic inventory was
   over-split into three PRs under a topic-count rule; two of the
   three collapsed back to one-wave shape under the sizing rule).

3. **Verify the finding against current code.** Re-derive every site
   the issue names at current HEAD; record line drift. Mind the cite
   conventions in bodies: shipped-lib sites are often cited
   lib-relative (`sh/ddev-migrate.sh` meaning
   `files/opencode-permissions-kit-lib/sh/ddev-migrate.sh`) while
   `tests/` and `docs/` cites are repo-relative — resolve a
   not-found cite via
   `find files/opencode-permissions-kit-lib -name <basename>`, never
   by guessing the subdirectory. A cite that stays not-found gets a
   three-stage check: (a) lib prefix plus find/glob, (b) a tree-wide
   construct grep (wrong file?), (c) `git log -S <token> -- <file>`
   — only (c) separates drift from a filing error (a cited
   `sh/handover-core.sh:390` never contained its token in file
   history). Numeric cites are stale on arrival — even a body's own
   "corrected to actual: ..." numbers can be wrong again within
   days. Consequence prose in bodies older than ~a month is
   re-derived before quoting (`git log -S` / `-L` first; weeks of
   traffic can close a filed consequence silently).

   For a runtime mechanism that is cheap to execute, probe it LIVE
   with a negative control — "CONFIRMED" over an executable
   mechanism is never pure code reading. Probe discipline (each form
   caught a live pilot incident):

   - design the probe to DISCRIMINATE: before running, ask what the
     mechanism-ABSENT world predicts — the arm must lead competing
     explanations to different observations (a literal name that
     matches its own glob pattern lets both hypotheses predict the
     same observation and proves nothing);
   - when you restrict PATH, invoke the interpreter by absolute path
     (`/bin/sh`), make sure the probe's own write tool exists in the
     restricted bin, and read the proof rc before any pipe member —
     `… | head` reports head's rc and masks the refusal;
   - when a probe WRITES a fixture (hook, stub, shim), read the
     fixture body back (`cat`) and arm a guaranteed-firing positive
     control so a broken fixture cannot pass as a REFUTED verdict;
   - never export `UI_SILENT` in a probe (it mutes every ui_* row
     including the control); capture BOTH channels separately (ui_*
     helpers render on stdout, not stderr); drive multi-section
     functions in PRODUCTION section order — the source seam can
     live in an earlier section;
   - the INSPECTION commands around a probe are probes too — no
     swallow-redirects in your own observation, read both channels;
   - when the body's mechanism rests on host/shell semantics (mode
     arithmetic, rm behavior, rc semantics), REPLAY it in scratch,
     never derive it from reading (`chmod 000` on a setgid directory
     leaves mode 2000 — the setgid bit survives numeric chmod forms,
     invisible in code);
   - for "happens on every run" claims, count the EXISTING traces
     first, then reproduce (a leak corpus proved determinism for
     free in one pilot run);
   - correctly named endpoints do not certify the middle: derive the
     body's connective tissue or mark it unverified.

4. **Sweep per topic** — the sibling census. Derive the
   anti-pattern class from the issue (the body usually names it,
   often with pre-executed sweep notes from the filing — those are a
   HEAD START, never a boundary: adopt their patterns, read their
   scope as a claim, deliberately sweep beyond it; their line
   numbers are stale by definition, and single-pattern notes missed
   members in three of five pilot cases). Tree-wide:

   - loose character-class scans whose boundaries accept every
     non-member boundary; classify every hit (construct, comment,
     quoted string);
   - at least two independent angles: token shape AND
     call-site/consumer shape — and for shape-diverse classes
     (failure arms!) iterate pattern spellings until a fresh angle
     finds ZERO new live members (angle saturation; the #1041
     bare-arm class needed four spellings and three layers each
     found a different one);
   - a third net, the RESOURCE census: when the class centers on a
     resource (file name, config key, message, variable), census
     the resource token itself tree-wide and classify every hit —
     mechanism-keyed and resource-keyed are different nets (#1130:
     three mechanism-keyed sweeps — triage, review round a, wave —
     all missed a same-resource sibling with a different mechanism,
     warning suppression; one plain `manifest.conf` census would
     have shown it). More than ~30 resource hits enter census mode
     PROACTIVELY: group by consumer form, verify members plus
     samples;
   - token form alone never decides membership: classify by the
     caller's gate and the consumer's rc/row semantics (one token
     carried three meanings across 33 sites in a pilot census); a
     MITIGATED shape is a CONTEXT row, not a member (a bare arm
     whose caller provides the user-facing row);
   - an awk INSERT whose rules are purely per-record never fires on
     zero records (false success); a FILTER over empty input is
     correct — ask whether the rewrite's correctness depends on
     records existing;
   - docs claiming the invariant are sweep sites of the same rank as
     code — and docs-recipe classes have a SECOND surface: shipped
     hint rows (`echo`/`ui_detail`/`ui_warn` … `sudo -u` … over
     `files/`);
   - join backslash continuations before grepping; re-check a
     returning-empty phrase with its single distinctive word; derive
     physical file:line cites ONLY from the raw (unjoined) grep —
     joined views renumber;
   - prune `tests/e2e/dumps/` and `cache/` from tree-wide `tests/`
     scans (generated evidence copies);
   - any filter pipeline over a raw scan gets checked against the
     issue's own site FIRST — the site must still be in the output,
     or the pre-filter filtered the class away;
   - self-built SCANNERS derive their has-row condition from the
     class DEFINITION (every channel, every helper family), never
     from one spelling;
   - title- and note-scope ("… in the suite") bound the SEARCH
     SPACE, never the class — the sweep follows the class definition
     tree-wide; the issue file is only the seed.

5. **Dedupe against the tracker:** search open issues by title AND
   body, ALWAYS repo-scoped
   (`gh search issues --repo steffenmaechtel/opencode-permissions-kit
   "<tokens>"` — an unscoped search returned a foreign-repo hit whose
   title looked exactly like a house sibling), plus the cheap
   queue-local pass once per session: skim the remaining unlabeled
   `from-review` titles and hold your batch's classes against them.
   A same-class open issue is a tracker sibling — name it and
   suggest the fold/close-dup decision; never decide it. Two batch
   members of the same class AMORTIZE: sweep ONCE, document in the
   first issue's comment, reference from the second.

6. **Prep checks** (all greps; they feed the comment's prep block):

   - **Pins & consumers:** which existing suites/pins reference these
     sites (must-move-with pins for the fix wave); whether any
     discriminating pin exists at all (none = a new pin must be
     built — cost signal). A body's pin-landscape claim ("… is
     pinned in …") is a claim-audit object: verify against the
     suite, never inherit — and the PASS LINES of existing pins are
     audit objects too (a pin's prose claimed "refuses loud" over a
     live-silent arm in one pilot case).
   - **Fix shape:** an issue-named fix shape/idiom is verified at its
     reference site and cited (the implementer copies a proven
     pattern); no reference found → "new pattern needed" — and if a
     design decision hides behind it, say so (E note).
   - **Docs to co-update** in the same PR.
   - **Cost estimate** in TOTAL diff lines including comments: price
     the PINS, not the sites — grep pin ~3–8 lines, behavioral
     probe ~15–30, symlink/chain fixture ~30–50 all-in (scaffold,
     cleanup trap, comments; the #974 estimate priced sites and came
     out ~6x light); house guard comments ride every fix site
     (~25% measured, over 50% in shipped files). Before pricing,
     classify by CONSUMER form, never by capture form — inventory
     claims ("N sites of one shape", "same window") are claim-audit
     objects and consumer semantics have corrected them in BOTH
     directions. Do NOT restate track or predict a review tier: the
     issue's own labels carry the track, and the tier is derived
     from the actual wave diff at staging time; flag only a MISMATCH
     (verified or sibling sites crossing the issue's track labels —
     the wave becomes shipped-track with the heavier ladder).
   - **Named references:** resolve only the references the issue
     itself names; an unresolved named dependency goes in as an E
     note ("cannot start before #N").

7. **Verdict** — the sizing rule (Richtwerte; the real question is
   "one normal fix wave?"): total estimate (code + pins,
   consumer-classified) ≤ ~900 diff lines, one track, no staged
   dependency ⇒ one PR; more than ~1250 ⇒ split. Calibrated on
   PR #1117 (the maintainer's lived upper bound: 916 first push,
   1238 after the review rounds).

   - **A** — no siblings beyond the issue's own sites, all sites
     verified at HEAD, AND a clean pin landscape: no vacuous or
     missing pin in the same family (even a test-side one the body
     did not name — that makes it B). Implement exactly as filed.
   - **B** — one fix wave plausible by the sizing rule; MULTIPLE
     TOPICS ARE FINE (list them, T1..Tk; they ride one PR). The
     comment's inventory = issue sites + siblings.
   - **C** — a split is needed: estimate over ~1250, OR track
     crossing in the inventory, OR non-shipped total over ~150
     (splitting keeps each PR in low tier), OR a staged dependency
     (one slice must land first), OR the maintainer's steering wish
     (partial landing, risk isolation, an open design fork that
     must not block the rest). The non-shipped trigger is bounded
     by its own rationale, not its letter: it fires only when a
     candidate split would actually put each PR's non-shipped
     share under the tier line — splitting is what buys the low
     tier. A wave inside the ~900 one-PR band whose non-shipped
     share stays over ~150 in every partition — a
     shipped-dominated wave with a heavy pin share, a single-suite
     tests wave, a census guard alone over ~150 — meets the letter
     without the rationale and stays B; "the non-shipped part
     dominates" is not the test, a tests-only wave under the band
     is one PR (opk-agent-feedback#546, two sessions: the #1264
     pin-heavy shipped wave, the #1282 tests-only wave). Census:
     full site list via grep,
     grouped by topic/file (deep per-site verification only as
     samples — implementer waves re-verify in their review rounds).
     Then a split plan: partition by pin family / shared idiom
     first, track second, dependency order third; keep each PR in
     the ~150–900 comfort band (up to ~1250 justified).
   - **D** — already fixed / obsolete / routed elsewhere. Cite the
     evidence; recommend closing; the maintainer closes. Exception:
     raw-interpolation render findings (the display-twin class, the
     render-output convergence frontier) are never re-inventoried —
     verdict D with the pointer.
   - **E** — an implementer cannot start from the issue as-is.
     Deliver what IS clear (the site inventory) plus the concrete
     questions. A single decision sub-topic does NOT make an issue
     E — hold it as "held for your decision" and keep the rest
     implementable. If the maintainer hands you the answer while
     your session is live, record it as an append-only comment
     (his wording, his decision — you only post); a pure-decision
     answer closes the E without a re-triage: the inventory already
     sits in the E comment.

8. **Post the verdict comment** (template below, via `--body-file`),
   then `gh issue edit <N> --add-label triaged --add-label size:<X>`
   — comment first, labels second. A crash between the two leaves
   the issue unlabeled; the next session completes the half-finished
   comment instead of duplicating. The size label derives from THIS
   verdict's cost estimate — never re-estimated later: A/B →
   `size:S` for estimates ≤ ~150 diff lines, `size:M` above (one PR
   per the sizing rule; the same ~150 the C verdict's non-shipped
   trigger and the med-tier opening use — no new constant); C →
   `size:L` (the split plan is the size signal; #1211's 3-PR split
   is the reference shape); D and E add `triaged` only — D suggests
   closing, E cannot start (E: no size while blocked, and none is
   owed once the blocker resolves — a resolved E commissions on the
   E comment's recorded inventory and cost note; a maintainer who
   wants the tracker signal can hand-set one, the set-or-swap arm at
   the end of this step). A borderline estimate straddling the
   ~150 line is a maintainer question, not a coin flip: ask in the
   session chat and post the answer's size.
   The one size-label CHANGE a session may make is that steering
   while it is live — a maintainer-agreed swap (`gh issue edit
   --remove-label … --add-label …`), recorded in the verdict
   comment's Notes line. Otherwise an issue that already carries a
   size label keeps it (the session never stacks a second); a
   disagreement with the fresh estimate rides the Notes line too.
   Once the session has ended, no relabeling case exists: the label
   is the triage-time estimate — a wave landing smaller or larger
   than estimated does not correct it — the maintainer may set or
   swap it while the issue is open, and a closed issue stays as
   filed.

## The verdict comment contract

```markdown
## Issue Triage — verdict <A|B|C|D|E> (HEAD <short sha>)

**<one-line verdict — e.g. "3 sibling sites found; one PR covers the
full inventory (4 sites)." or "estimate ~700 diff lines, crosses into
tests/ → 2 PRs proposed."**

<details><summary>Verification — the finding today</summary>

- <issue site 1 / topic T1>: confirmed at <file>:<line>
  (drift <old>→<new>)
- …

</details>

<details><summary>Sibling sweep — patterns, scopes, classification</summary>

Patterns run (loose scans, continuations joined, comment hits
classified — REUSABLE KIT for the implementer wave's own class
sweep: reuse and extend these; never re-derive boundary-bounded
greps from the incident's example form):

- `<pattern>` over `<scope>` → <n> raw hits → <k> live sites
- …

</details>

### Inventory for the implementer

| # | Site | Kind | Note |
|---|---|---|---|
| 1 | <file>:<line> | issue site | <one-line mechanism> |
| 2 | <file>:<line> | sibling | <one-line> |

*(Preparation, not absolution: the implementer wave still owes its
own class sweep at fix time — start from the kit patterns above,
re-anchor at its HEAD, extend for its own fix shapes. All rows of
this inventory — issue sites AND siblings — are the wave's scope;
the Kind column marks provenance, never scope.)*

<details><summary>Prep for the implementer — cost, pins, fix shape, docs</summary>

- Cost: ~<x> sites ≈ ~<y> diff lines · root-run semantics
  <yes → both e2e suites owed | no> · L5 applies <y/n>
- Existing pins referencing these sites (must move with the fix):
  <test-x.sh:12, … | none — new pin needed>
- Fix shape: <house idiom confirmed — reference at file:line> /
  <new pattern needed — note any design decision owed>
- Docs to co-update in the same PR: <docs/… | none>
- Named references resolved: <#978 closed · pr-01113 matches |
  #N still open — cannot start before it>

</details>

### Split plan (C only)

- **PR1 — <topic>:** <files/slices> — rationale (idiom/track/
  dependency)
- **PR2 — <topic, builds on PR1's …>:** <files/slices>
- Order and dependency notes; wave-size estimate per PR.

Scope note: every inventory row that belongs to a slice is IN SCOPE
for that wave — the Kind column marks PROVENANCE, never scope; a
wave defers only findings BEYOND its slice's rows.

### Notes

- Tracker duplicates: <none found — searched open issues by title
  and body for "…"> / <#N is the same class — suggest fold>
- <prio re-rate suggestion, if the sweep found a more severe shape —
  recommendation only, the label stays untouched>
- <track label mismatch — only when verified or sibling sites cross
  the issue's track labels>
- <size label mismatch — only when the verdict's fresh estimate
  disagrees with an existing size label; recommendation only, a swap
  needs the maintainer's agreement (step 8)>

<!-- opk-triage {"issue":<N>,"verdict":"<A-E>","siblings":<n>,"sites":<total>,"head":"<short sha>"} -->
```

Marker rules: the `opk-triage` marker is the LAST line of the
comment body, outside any details block. Counting convention:
`sites` counts ALL inventory table rows (context and no-action rows
included); `siblings` counts only rows the issue body did NOT name.
No timestamps in the marker — GitHub stamps the comment itself.

Table-cell markdown: a raw `|` inside a table cell splits the cell —
GitHub parses table rows at block level BEFORE inline code spans, so
a code span does not shield a pipe, and cells beyond the header's
column count are dropped from the rendered view entirely (the raw
comment source stays intact; the render truncates mid-row, typically
at a stranded opening backtick). Write every `|` inside a table cell
as `\|`, code spans included — GFM consumes the backslash at table
level and renders the pipe (`[ -f "$x" ] \|\| {` renders as
`[ -f "$x" ] || {`). Live incident: #1211's inventory rows 18 and 35
(2026-12-29) — the `|| {` handler shape lost its tail cells in the
render; the correction landed as an append-only follow-up comment.

## Hard rules

- **Implement nothing** — not even trivial in-passing fixes; the
  pull scales with the fix's proximity to work already in hand (the
  sharpest pilot instance: "the probe is already running, the fix
  is three lines from where I stand"). The comment IS the work
  product.
- **Close nothing, reopen nothing, edit no issue body, change no
  label other than adding `triaged` and the verdict's `size:*` label
  (the one exception: a size swap the maintainer agreed to while
  your session is live, step 8).** Priorities travel in the
  maintainer's `prio:*` labels; you only recommend.
- **No cross-issue ordering analysis** — resolve only the references
  an issue names; never read or rank issues outside your batch;
  implementation order is the maintainer's call.
- **Comments are append-only** — corrections land as follow-up
  comments.
- **Every count claim carries its evidence:** a "no siblings"
  verdict without the named patterns and scopes is a claim without
  a pin.
- **Time guard:** a single topic whose sweep exceeds ~30 minutes
  switches to census mode (grep + group + samples) and takes the C
  path; never let one issue eat the batch.

## Sibling floods (a third layer finds unrecorded members)

When a THIRD layer in a row — triage, then the wave's own sweep,
then a review round — finds unrecorded in-class members, the class
is flooding. It is drained by a DEFINITIVE census plus a ONE-TIME
partition (the convergence-program shape, cf. the render-output
convergence record), not by per-wave drip-feed where every future wave
discovers one more sibling. The review findings of a running wave
collect as work orders — they are census evidence, not a failure.
Validated end-to-end on #1141: the warm wave deposited the census
(all patterns from every layer, angle-saturated), the partition ran
as three waves, the class closed. A small flood's one-time
partition may be the single wave over the definitive census — the
sizing rule governs the drain like any wave, and the non-shipped
trigger applies there by its rationale too: one wave when no split
would buy the low tier (opk-agent-feedback#546).

## Implementer-wave duties over a triaged issue

A commissioned implementer wave over a triaged issue reads the
triage comment as its STARTING POINT, not its conclusion:

- **Re-anchor:** every line number in the triage comment is
  historical; derive all sites fresh at the wave's HEAD.
- **Own sweep (the L2 duty):** re-run the comment's kit patterns
  against the wave's HEAD and extend the sweep for the fix's own
  shapes. The triage comment is a head start, never the discharge
  of the wave's class-sweep duty — and all rows of the inventory
  (issue sites AND siblings) are the wave's scope: the Kind column
  marks PROVENANCE, never scope; a wave defers only what is BEYOND
  the listed rows.
- **Ask-first on same-class finds:** a same-class find from the
  wave's own sweep (which typically happens very early, before the
  first fix) is NOT reflex-deferred. The wave asks the maintainer
  immediately — "N further sites of the same class, ~X additional
  diff lines — take them into this wave?" — and defers only on NO.
  The scope decision is the maintainer's (scope authority); a
  reflex deferral costs a whole second wave where the ask costs one
  line. Live cases: #934 PR1 and PR2, #1141.

## End-of-session report

Post in the session chat (plain markdown, the last block):

```
---

ISSUE TRIAGE DONE → #<n> A · #<n> B (<k> siblings) · #<n> C (needs
your split decision, <x> PRs proposed) · #<n> D (suggest close) ·
#<n> E (your questions in the comment)
SKIPPED (budget): #<n> <reason> — unlabeled, next session picks
them up

<one line per issue: the key fact an implementer or you must know
first — for B/C the cost estimate, for E the blocking question>
```
