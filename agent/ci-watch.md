# CI watch — waiting on GitHub checks after a push

> Status: **BINDING** — the CI-watch rules, split out of
> review-concept.md ("The round comment contract", 2026-12-07,
> opk-agent-feedback#205) so both roles reach them from their own
> file: the implementing session through agent/gates.md ("The wave
> tail"), the review session through review-concept.md. Load this
> file before the first CI wait.

Every session that owns a push may need to wait on its CI: the
implementer after a wave's birth-PR push, the loop session after
every fix-wave push and in the closing phase. The rules below govern
HOW a wait runs and how its exit is read. WHAT the round comment
asserts about CI — completed runs only, keyed on the current
commit's run identity — is the assertion contract and stays in
[review-concept.md](review-concept.md#the-round-comment-contract),
"The round comment contract".

## The native watch

- The preferred CI watch is the NATIVE watch — `gh pr checks <PR>
  --watch` (gh 2.106.0): it blocks until every check finishes and
  exits 0 when no check failed or still pends — a skipped lane counts
  as green (the e2e path filter's designed skip shape on docs-only
  diffs), so the completed-AND-success conjunction the round comment's
  CI lines gate on holds over the lanes that ran — keyed on the PR's
  current head with no hand-rolled counting. `--fail-fast` bounds the
  wait on red, `--interval <seconds>` bounds the poll rate (house
  shape: 30), `--required` narrows to merge-required checks; rc=0 is
  the green assertion for the CI line, rc=1 is interpreted, never read
  bare — the watch exits 1 on an empty check list, a conflicting PR or
  registration lag, exactly as on a failed check (the wrapper and
  interpreter rules directly below). The native watch keys on the
  PR's current head, never on one pinned commit: run-identity claims
  over a specific full sha (the CI status fields rule in
  review-concept.md,
  "The round comment contract"), per-lane verdicts with
  tolerated-red lanes excluded, and continuation past an accepted red
  lane keep the hand-rolled polling loop as the documented FALLBACK.
  The fallback keeps every rule of this unit: it gates on the
  per-run conjunction — `status: completed` AND `conclusion:
  success`, keyed on the same current-commit run identity (probed by
  the full 40-char sha) — never on a count of completed entries: a
  completed count is blind to failure by construction, and the
  `gh run list --json status,conclusion` output carries both fields
  per run (pr-00732's closing-phase watch counted completed entries
  and would have reported ALL-COMPLETED over two completed-but-failed
  runs — the maintainer's cross-check caught it; cancelled lanes show
  the same shape: completed with a non-success conclusion). The
  counting leg: the watch's own count goes through `grep -o … | wc
  -l` or a structured query (`jq 'length'`), never `grep -c` or
  `grep -oc` — gh serves the `--json` run list as ONE line (the
  default table prints one line per run, and a count grep there
  matches free text — titles, branch and workflow names can carry the
  counted word — not structured fields) and `grep -c` counts LINES,
  so an `-ge 2` gate over the one-line form can never fire past 1 and
  the loop burns its whole polling budget while its own captured
  output already shows both runs completed and successful (pr-801's
  closing watch, ~9 minutes and 28 polls; pr-808's, killed mid-budget
  — both failed in the safe direction: a lost cycle, no false
  verdict; the line-versus-occurrence rule is owned by conventions.md
  "Source-counting pins" — opk-agent-feedback#60). (RM-0206)

## The wrapper (the start phase)

- The native watch runs inside a WRAPPER whose START phase pays the
  registration lag: GitHub can take up to about a minute after a
  push before the runs are served to the check query, so the wrapper
  opens with `sleep 90` — free on wall time, the slowest lane
  dominates a 15-lane watch at ~6–8 minutes and the only lost case is
  a lane that starts fast AND fails red inside the window (rare,
  minutes cheaper than a misdiagnosed empty list) — then up to 3
  attempts of `gh pr checks <PR> --watch --fail-fast --interval 30`
  in a BACKGROUND shell, retrying only on `no checks reported`, the
  lane table to a TS-suffixed scratch log and the rc to its own
  `watch-rc-$TS.txt` file (parallel e2e logs share the TS scheme and
  never mix). Non-tty output appends the FULL lane table per
  refresh — a 15-lane log holds the table ~8 times over a ~7-minute
  watch — so the log is read from the TAIL, never whole; the lane
  table is one row per lane, so `tail -<lane-count>` is the whole
  verdict (15 rows for today's 15 lanes — the count grows with the
  lane set: the #1271 unit split took it from 7 to 15 while the
  wrapper's hardcoded tail stayed 7, and the truncated read
  understated the completed-run record, opk-agent-feedback#572).
  The retry leg never fired across the pilot series
  (PRs #890, #891, #905, #915, #916 — every watch exited rc=0 on
  attempt 1). Canonical invocation, session scratch, background
  shell:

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
  tail -15 "$log"  # whole verdict — one row per lane, widen on growth
  ```

  The rc capture rides `|| rc=$?` with rc zeroed first — the
  `cmd; rc=$?` spelling aborts under a `set -e` script before the
  loop can branch on the failure (the rc-capture rule in
  conventions.md, "Fail-loud detector sweeps"). (RM-0232)

## Interpreting the watch exit

- The MIDDLE phase interprets the watch exit — rc=1 is never read
  bare: an empty check list and a failed check need different fixes.
  (1) `gh pr view <PR> --json mergeable,mergeStateStatus` — only
  `CONFLICTING`/`DIRTY` is a conflict (`BLOCKED` just says checks or
  reviews pending and coexisted with clean rc=0 watches); a
  conflicting PR runs no workflows at all, the diagnosis stops, the
  rebase lands with its manifest commit BEFORE `make test` (the
  post-commit sequence in agent/gates.md — post-rebase is its
  classic case), and the watch re-runs on the pushed head. A
  `CONFLICTING`/`DIRTY` read in the first ~90 s after ANY push —
  plain or forced — is a lag candidate, not a verdict: the PR view
  can still serve the PRE-push snapshot with the old head sha;
  re-probe after ~90 s with `headRefOid` paired before diagnosing
  anything. (2) Mergeable with no checks served: registration lag —
  the wrapper's retry leg; the run-list side of the same state is the
  empty-run-list rule below. (3) The lane table populated: a real red
  lane — name the lane; `gh pr checks --log-failed` refuses while a
  run is in progress, and the per-job log via `gh api
  repos/<org>/<repo>/actions/jobs/<id>/logs` delivers the failing
  step while the remaining lanes still run (PR #899). rc=0 needs no
  interpreter — a post-watch mergeable probe is a cross-check, never
  a requirement. (RM-0233)

## Tolerated-red lanes

- A PR carrying TOLERATED-RED lanes — the maintainer's decision that
  named lanes run red for reasons outside the wave's code, another
  session owning the fix — is watched on the LANE SET, never on the
  bare rc, and the wrapper's `--fail-fast` leg is dropped: the
  tolerated lanes fail within seconds (9–14 s) and would end the
  watch before any deciding lane finishes (minutes — the cited
  comments' e2e tables span 2 m 21 s to 6 m 36 s). Shapes that hold:
  pair `--fail-fast` with `--required` where the tolerated lanes are
  non-required checks (the suggested, not yet live-run shape), or run
  the watch WITHOUT `--fail-fast` to completion and read the FINAL
  lane table keyed on the non-tolerated lanes — the workflow-level
  conclusion can be red while the lane table is green-minus-tolerated
  (unit and e2e are separate runs; the per-lane table carries the
  verdict). Continuation past an accepted red exit: `gh pr checks
  --watch` cannot wait for the REMAINING lanes — every re-run exits 1
  immediately on the still-red lane — so watch each run by id,
  `gh run watch <run-id>` WITHOUT `--exit-status`, and read the final
  `gh pr checks` table after. Run selection iterates ALL ids: `gh
  run list --commit "$(git rev-parse HEAD)" --jq
  '.[0].databaseId'` returns one run per WORKFLOW — an `.[0]` pick
  watches only the unit run while
  e2e lanes still pend (PR #899). (RM-0234)

## The empty run list

- An EMPTY run list over the full sha is diagnosed by the PR's
  `mergeable` state FIRST: a CONFLICTING PR runs no workflows at all —
  the website shows the conflict banner while the API's run list just
  looks empty (`mergeable: CONFLICTING` / `mergeStateStatus: DIRTY`
  is the only API-visible tell) — so the round comment's CI line
  names the conflict, the diagnosis stops there, and the CI checkpoint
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
  for the lanes, then `gh run view <run-id> --json headSha` — the
  full sha in the RUN object is the identity, and the CI line waits
  for that re-probe instead of concluding no runs. (RM-0207)
- The identity probe's sha is DERIVED, never typed: the canonical
  form is `gh run list --commit "$(git rev-parse HEAD)"` — the
  command substitution resolves the full 40-char sha mechanically
  and closes both typing failure directions the full-sha prose
  rule leaves open (the CI status fields rule, review-concept.md).
  The short-sha reflex is one (an empty list over registered runs);
  the memory-reconstructed full sha is the other, strictly worse —
  a 40-char spelling whose tail bytes come from recall queries a
  commit that does not exist, and the empty list it serves is
  indistinguishable from registration lag while the lag lasts,
  inviting exactly the wrong diagnosis. The same mechanical form
  governs every `--commit` value a session types — the
  tolerated-red run selection, the fallback polls, the
  closing-phase registration-lag re-probe — and where the emptiness stays
  ambiguous the identity assertion quotes the run object's own
  `headSha` (`gh run view <run-id> --json headSha`) against `git
  rev-parse HEAD`, the settling probe the empty-run-list rule
  above names. (opk-agent-feedback#96, four sessions: PR #839
  round b, PR #875 rounds a/b, PR #1012 round j, PR #1030's
  closing phase) (RM-0238)
