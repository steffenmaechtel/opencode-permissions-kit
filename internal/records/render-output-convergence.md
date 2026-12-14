# Render-output convergence — frontier freeze and the tiered batch

> Status: **CURRENT.** Decided 2026-12-14 in the #1074 planning
> session (decision record: the issue's 2026-12-14 comment). This
> wave wrote the repo-side record and the rule changes; the program's
> implementation waves follow the phase sequence below. Branch:
> `feature/issue-1074`.

## 1. Problem — the treadmill

The display-twin class — raw interpolated display rows: externally
sourced values (getent homes/groups, tool stderr, operator argv,
conf/env values) reaching transcript rows uncleaned — was worked
cluster-by-cluster since the first display strip (2026-11-08, the
#925 handover wave; the #1074 session's git archaeology names commit
fb774846 as patient zero). The process shape could not converge
(numbers per the #1074 decision-basis comment, pr-01072 session):

- 36 days closed 27 direct render issues (+3 mixed), yet the open
  count never shrank and the collection batch #1056 (~354 rows at
  its filing) kept sliding — five collection batches in four weeks
  with the remainder still growing.
- Every surrounding PR's review round re-swept the same render
  surface and filed new rows as issues: the inflow matched the drain
  by construction.
- The per-row gold standard (twin + ESC drive + arm/row pins +
  sabotage, one review round per wave) costs roughly 10x the one-line
  change it guards — 73 g1070 drives in test-uninstall-core.sh alone
  pin one issue's rows.

## 2. Decision (the four picks)

1. **Direction 1+2 combined:** freeze the frontier now, drain once
   via the tiered batch. Direction 3 (the severity gate) was
   rejected: MED bundles are already the norm (#1071/#1073 are MED).
2. **The MED issues #1071 and #1073 stay their own waves** (the
   2026-12-14 ruling stands), sequenced into the program as Tier-A
   precursors — direction 2 thereby becomes a sequencing, not a
   ruling override.
3. **The log-renderer population is in scope, as Tier B:** `log()`
   appends to `$LOG_FILE` only, but uncleaned values land in the
   persistent trail the same way.
4. **#943 runs first as its own wave** — hard dependency: the batch
   builds new scrub twins on the `_ddev_migrate_show` model, and
   that idiom carries the LF hole today (#943); every new twin would
   replicate it.

## 3. The tier program (two-axis criterion)

Channel alone cannot split the echo population — all its rows are
terminal rows (189 stdout / 194 stderr, the 2026-12-14 census). The
tier split keys on value source × channel:

| Tier | Rows | Process |
|---|---|---|
| A | terminal renders (stdout/stderr/paste-me) × external values | twin, ESC drive, arm/row pins, sabotage |
| B | `log` rows (any source) + terminal rows with kit-internal values | one shared drive pattern per file + spot pins |
| C | safely placed rows (quoted, placeholder-spelled, tool-stderr mirrors) | recorded residual, no change |

The Tier-B process is the explicit fixture-class prescription the
pin-cost budget names (agent/conventions.md, "Pin-cost budget (unit
suites)" — the issue-511 override arm, applied to a whole
LOW-exposure population instead of a single pin).

## 4. Phase sequence and issue structure

- **Phase 0 (immediate, interim):** frontier freeze — render findings
  from review rounds become ONE ledger line into #1056, no new
  issues. Interim mechanics: the work-order gate answers fold render
  work orders into #1056; the standing rule (agent/review-concept.md,
  "Render-output findings (the convergence frontier)") binds from
  this wave's merge.
- **Phase 1:** #943 — the scrub-idiom LF fix.
- **Phase 2:** #1071 + #1073 — the MED waves (Tier-A precursors).
- **Phase 3:** the batch via two issues. **#1075** (Tier A): census
  re-derivation at current head, the A/B/C triage ledger posted to
  #1056 (discharging its own owed sweep), twin conversion of the
  Tier-A rows with the full per-site process; folds riding it: #952
  (unquoted paste-me rows), the pr-01058 fold rows (ddev-migrate
  :1268/:1274), the F5 idiom question (value displays through the
  C0+DEL value idiom, aligning uninstall-core with status/doctor).
  **#1076** (Tier B): log-renderer rows and kit-internal terminal
  rows; one shared drive pattern per file plus spot pins; PR series
  by file cluster (batch commission shape); its inventory is the
  Tier-A triage ledger; its final PR carries `Closes #1056`.
  **No Tier-C issue:** Tier C is a disposition (no code change), and
  a triage-only case has no birth-PR — the triage rides #1075's
  first wave, and #1056 stays the collection umbrella (frontier
  ledger + census home) until the last tier PR closes it.
- **Phase 4 (at the last tier PR's merge):** the freeze becomes the
  closure rule — render findings default to recorded residual
  (round-comment ledger), reopen only on a new channel MED+. The
  cluster-per-issue wave sequencing born with the #925 handover case
  retires here.

## 5. What the frontier rule does not freeze

Render-mechanics findings — wrong cause rendered (#1052), wrong
channel (#978, whose ui channel doctrine stays its own
one-decision-one-sweep case), wrong vintage (#936), false-green
truncation gates (#1000) — are real bugs with their own fix shapes,
not the raw-row class; they disposition normally. The mixed list
(#978, #1052, #1042, #936, #996, #1000, #1047, #1009) stays out of
the batch.

## 6. Rule changes in this wave

- agent/review-concept.md — new section "Render-output findings
  (the convergence frontier)": the routing rule and the
  program-as-only-drain rule; the section joins the audit's
  ACTIVE_SECTIONS (scripts/rules-audit.sh).
- agent/conventions.md — the Tier-B fixture-class prescription bullet
  in "Pin-cost budget (unit suites)".
- internal/process/review.md — the commissioning mirror: render work
  orders fold at the gate, render findings bypass the from-review
  default, and render-class commissions come only through the
  program's cases.
- internal/rules-meta/INDEX.md — regenerated (three new metas,
  review-pending).

## 7. Measurements (the decision's data basis)

Session census 2026-12-14, HEAD 2e3eff33 (proxy: continuation-join
per file, then renderer rows whose double-quoted string carries a
`$` interpolation; upper bound — value-channel and constant-text
exclusions not replicated; #1075's sweep re-derives):

| Population | Rows | Channel |
|---|---|---|
| interpolated `echo` rows | 383 (189 stdout / 194 stderr) | terminal |
| interpolated `log` rows | 259 | log file only |
| whole render surface incl. converted | ~2050 (ui 843, printf-fmt 565, echo 383, log 259) | mixed |

Cluster check vs #1056 (its census at 669d3032 → this census):
uninstall-core 79→80, setup-container-backend 39→40, install-core
34→37, update.sh 29→29, install.sh 25→22, uninstall.sh 14→14 — the
~354 reproduces; the population is finite and mapped. Estimate:
Phases 1–3 ≈ 2+ weeks at 4–8 h/day (the pr-01072 session's 1–2
weeks exclude the log population).
