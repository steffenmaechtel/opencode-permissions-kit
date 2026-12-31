# Gates — wave mechanics, sabotage cycles, checksum ordering

> Status: **BINDING** — on-demand detail archive for the AGENTS.md
> Testing section (issue #768): the root file carries one invariant
> sentence per topic plus a trigger line; the narrative, rationale and
> incident history live here. Loaded when a wave runs gates, sabotages
> pins, or ships a diff that touches `files/`.

## Gate chains (one unbroken `&&` chain ending in the commit)

No `| tail` or any pipe on a gate command (the pipeline returns the
last member's rc — a red gate goes green through it), no `;` separator
after a gate (the chain breaks; whatever follows runs on red), `set -o
pipefail` when wrapping is needed anyway; redirect gate output to log
files instead of piping it away. Two live instances on 2026-10-25, both
in pr-00263: the fix wave committed through a red line-length ratchet
behind a piped gate, and the d wave's `; echo` separator let a
121-char resolution row slip past the gate (caught by amending the
still-unpushed commit). The redirect must bind to the WHOLE chain,
never the last member: a redirect after the final command belongs to
that command alone (shell precedence), so when an earlier gate reds
the log is never written and the full output floods the session
context instead (three live floods in pr-00621's gate runs, one more
in its pilot session, one in the docs-loop-623 first chain run; #624,
dedup #627 item 1). House form — per-command logs, rc and a three-line
tail echoed AFTER the chain (diagnostics, not gate members):

```sh
mkdir -p /tmp/opencode/<case> &&
make sums >/tmp/opencode/<case>/sums.log 2>&1 &&
make -j8 test >/tmp/opencode/<case>/test.log 2>&1 &&
git add <paths> && git commit -m "…" && echo "GATE-OK"
rc=$?; tail -3 /tmp/opencode/<case>/test.log; echo "RC=$rc"
```

The `-j8` is the session-side form (measured 2026-12-28 on the
16-core dev host, post-#1241): the suites are sandboxed processes (per-suite
mktemp scratch via the work registry, tests/AGENTS.md; CI executes
every suite standalone), so one invocation may run them concurrently —
the wall time is the slowest suite, not the sum: 167s sequential vs 29s
at -j8 over the same tree, identical PASS-row counts (7334), and the
sequential sum had outgrown session turnaround (median full run 76s
W46 → 171s W52, ~220 runs per week — opencode.db session history).
Concurrent full-gate runs on one host stay independent too (#1239
converted ddev-migrate's fixed /var/tmp fixture root into a registered
work_new receiver — the exception PR #1237 documented is gone). The one-log output is
INTERLEAVED but line-atomic — nothing is lost — and the tail-3 echo
still reads green state (the recipe's final line runs after every
prerequisite). The separate `make lint` member is gone from the
chain above on purpose: lint is `test:`'s first prerequisite, so the
member paid it twice (~9s per chain; maintainer steering 2026-12-27,
round-a conversation) — a lint red now surfaces inside the parallel
run and re-runs alone for its clean log, like every other suite.
Diagnosis on red changes shape: `grep -n '\*\*\*' test.log` names the
failed suite — re-run that suite alone
(`make <suite> >/tmp/opencode/<case>/<suite>.log 2>&1`) for a clean
per-suite log, then `tail -40` it. The red's own wall-time shape is
a bounded drain: make detects the red at the reddening member's own
runtime, the queue freezes (no new member starts), and make waits
for the in-flight members to finish — under -j8 the cheap early
members return their slots within tenths of a second, so the
heavyweight suites are already in flight when an early red lands,
and the red's cost is ≈ the slowest in-flight member's remaining
runtime, not the reddening member's (probed in scratch, 2026-12-28:
14 members dispatched in 0.2 s, a 1 s member reddened at +1.2 s,
the 6 s member drained to +6.2 s and make exited there — 5 s past
the red, zero members started after it, make's own row "Waiting
for unfinished jobs"; a green run of the same shape costs the same
wall, an early red buys no shortening). The fail-fast-order demand
stays meaningful under -j — it governs dispatch order and detection
time, never the paid prefix — and reordering heavyweights-last is
net negative on arithmetic (it buys only on early-red chains and
costs every order-sensitive green chain, the majority); the lever
that improves both directions is critical-path suite slimming. The orderings
below spell the generic target name (`make sums && make test
&& …`); the flag rides the invocation, not the order. Sequential
`make test` stays canonical for the release gate and any
fail-fast-order need; CI lanes never invoke `make test` — the
unit-suites matrix runs the suites as leg-group arms (test-unit.yml,
#1269) and the gate job runs the preflight steps.

Check-then-commit is only protection if the check can fail the chain.

- Chain step zero is a `mkdir -p` naming every directory the
  chain's redirects write into — the case dir AND any per-wave or
  `gates/` subdir the log paths use; where a fix wave's chain
  opens with the posted.log seam check (review-concept.md, "The
  PR-native loop"), the mkdir rides immediately after it, still
  before the first redirected member. A missing redirect
  target fails that member's redirect before its command runs and
  kills the whole chain (probed in scratch, dash and bash): rc 1
  under bash, rc 2 under dash, the shell's "No such file or
  directory" / "Directory nonexistent" on the log path, no log
  written — the post-chain diagnosis tail fails on the same missing
  path. It reads like a gate failure, but no gate ran and nothing
  was measured. Five aborted chains across three sessions, every
  one paid a re-run: pr-0800's fix waves (the a wave's securing
  commit retrofitted an `|| mkdir -p` fallback after its abort; the
  b wave's chain paid the full miss), PR #917's round-c extension
  chain (the audit member's redirect preceded the case's `c/`
  scratch dir), PR #1005's wave chains a and b (the `gates/` subdir
  existed under `a/` only, never re-created under `b/`).
  (opk-agent-feedback#61, three sessions)
- A prose payload the chain passes through double quotes — a commit
  message's `-m` argument above all — carries no backticks: inside
  double quotes a backtick pair is command substitution, so the
  message's own code spans execute at commit time and their output
  splices into the stored message while the chain stays green
  (probed 2026-12-30: an inline `git commit -m` whose prose quoted
  the id command in backticks stored the live id output inside the
  message at rc 0; the assignment-only backtick pair spliced empty —
  no rc failure anywhere, corrupted bytes in the permanent record;
  the substituted fragment's stderr noise, when its parse produces
  one, is the only visible symptom and reads like a fixture problem
  — the incident's tell; the probe's spelling printed none). Rich
  payloads flow through files, never argv: write the body to a
  scratch file and commit with `-F <file>` (the `--body-file`
  free-text rule, conventions.md "Shell security"), or keep the
  payload backtick-free; a corrupted message already committed is
  repaired by the message-only `git commit --amend -F <file>` — the
  working tree is never touched, so the green gates stay valid, but
  the amend commits the CURRENT index: run it only with the index
  matching HEAD (a staged leftover folds into the amended commit at
  rc 0, silently ungated — probed 2026-12-30: the clean-index amend
  left the tree sha identical, the same amend over one staged file
  changed it). The mechanism
  rides every double-quoted prose carrier: a `printf` row spliced
  identically in the probe, and the reviewer subagent's checkpoint
  rows are the sibling composer site (the axis-prompt.md Checkpoints
  discipline). (opk-agent-feedback#100, three sessions) (RM-0257)

### Chain scope: the full gate, mid-run edits, shared lists

The chain's SCOPE for fix waves is the full gate (`make test`), never
only the touched suites: tree-wide invariant suites (rules-meta,
sandbox-policy, workflows, format-gate) redden on changes their own
files never touched — #412's round-b B3 (bare rule-ID citations in new
comment text) was locally invisible and red in CI exactly through that
gap.

A RUNNING chain freezes the tree it reads: while a gate chain runs — a
background chain above all — no file its suites read is edited;
pin-block additions, literal fixes and every other edit wait for the
chain's completion or land before its start. A green `make test` over
a tree that changed mid-run covered a MIXED state — some suites before
the edit, some after, and a suite hitting the file inside an edit
window can red on a half-written file or pass without seeing the final
pins — so an edit that slipped in anyway voids the green for the
edited files' suites — the full gate re-runs over the final state
before the commit rides it (mandatory re-run, not a remembered favor;
#692, PR #689 session — the tell was 0 pin-marker hits in the chain's
log, ambiguous because passing pins grep silently).

A change to a shared list consumed by tests (the rules audit's
`SCOPE_FILES`, `KIT_FILES`, suite inventories) greps every consumer
suite BEFORE the gate run — the gate stops at the first red and masks
later same-cause suites behind it (issue #540 §1: the rules-meta
fixture mirror surfaced only after rules-revisit's was fixed and the
chain re-ran, in PR #539's session).

### Registration points (section libs)

A new function in a section lib (`sh/status-core.sh`,
`sh/doctor-core.sh`) has THREE registration points: the pairing-guard
list in the sourcing entry script (`status_pairing_guard` /
`doctor_pairing_guard`), the `_defs` sourcing list in the lib's unit
suite (with an in-place comment when a list is deliberately
non-exhaustive), and the suite's count message — derive that count
from the list (`_ndefs` from `_defs`, as test-as-opencode-core.sh
does), never hardcode it. Missed points have cost a mid-wave red gate
and review findings (#595, PR #590 rounds a–b).

## Checksums and generated indexes (ordering duties)

A wave whose diff touches `files/` also owes `make sums` IN the chain,
first — `make sums && make test && git add && git commit`: the
freshness pin inside `make test` reddens on a stale `SHA256SUMS`
(issue #478), so the regeneration must land in the log before the
suite reads it (#524 §1 paid one red gate for the order); `make sums`
itself is idempotent (no-op output when the manifest is already
fresh). When the wave stages by explicit path (the co-edit-safe form
below), the **repo-root** `SHA256SUMS` must be named in the same
`git add` — the manifest lives at the repository root, not under
`files/` (a guessed `files/SHA256SUMS` pathspec-kills the chain at the
add, exit 128, after the gates already ran green; #637, PR #633), and
the chain regenerates the file, which the path list does not know
(twice amended in one session, pr-00599 commits 8f7cae87 and c09f13f2;
issue #602).

The POST-COMMIT shape (post-rebase is its classic case) inverts that
order duty: its precondition is inputs-clean-plus-manifest-stale —
every `files/` + VERSION input clean vs HEAD while HEAD's committed
manifest still describes the pre-change tree. A rebase onto a master
that touched `files/` (resolve the per-commit `SHA256SUMS` conflicts
`--theirs` per commit) creates the state; so does EVERY flow whose
commit precedes the gate chain — most commonly the
sabotage-verification securing commit: a `git add -A && git commit`
over the fix's `files/` changes bakes the not-yet-regenerated
manifest into HEAD, and the moment `make sums` refreshes the disk the
committed-manifest leg drifts. The documented
`sums && test && add && commit` order cannot complete there in
either spelling, because the check that must gate the commit reads
a commit that has not happened yet — and it reads `HEAD:SHA256SUMS`,
never the index, so staging the fresh manifest first changes nothing.
Working sequence (rebase shape probed 2026-11-20, one red cycle paid
in the #687 session; securing-commit shape re-probed 2026-12-04 —
the drift state itself is discriminated by test-fetch-integrity's
own ok/skip/drift arms — after three sessions paid the same reds,
opk-agent-feedback#95): `make sums && git add SHA256SUMS && git
commit -m "…" && make test` — from there the normal chain order
applies again.

The entry-checksum blocks in README and `docs/getting-started.md` are
the ONE checksum artifact mid-cycle waves never touch: `make
release-sums` rewrites them from the tree's `files/install.sh`
**release PR only** (issue #492) — a mid-cycle regen would publish a
hash for bytes `stable` does not serve yet; `make release` step 2.6
refuses a stale block, and the release PR's chain is `make version
VERSION=x && make sums && make release-sums && make test`.

The same ordering duty holds for the rules-meta INDEX: a wave that
adds or amends metas regenerates `internal/rules-meta/INDEX.md` inside
the chain BEFORE the suite reads it (`sh scripts/rules-audit.sh`, or
`python3 scripts/gen-rules-index.py`) — the parity suite's freshness
pin reds on a stale INDEX AND restores the stale bytes on red, so the
red persists until the explicit regen runs (issue #549 §1: a fix wave
paid one red gate for the order).

## Sabotage verification (mutation proofs)

Sabotage-verify only against secured work. Before mutating the tree to
prove a pin fails (mutation verification), commit the finished work or
`git stash` it first — a sabotage restore (`git checkout --` /
`git restore`) resets the file to its INDEX state and silently wipes
every edit since the last commit or stage (learned the hard way,
2026-10; recurred 2026-11 in PR #441 round b D1 — that wave pushed a
pin whose recursion-break marker had been silently wiped). A securing
commit over a `files/`-touching wave is itself a POST-COMMIT trigger:
it freezes the pre-fix manifest at HEAD, and the gate chain after the
cycles needs the post-commit sequence above ("Checksums and generated
indexes") — opk-agent-feedback#95. The securing
check is a PER-CYCLE invariant, not one-time phase preparation: every
single sabotage cycle starts from a verified-clean tree (`git status
--porcelain -- "$S"` empty for the target file) — the PR-#441 loss happened in
the SECOND cycle, after a fresh edit had landed uncommitted between two
cycles. The check is a CHAIN MEMBER, not a step the session runs,
reads and then overrides: it opens the cycle's own unbroken `&&` chain
— `[ -z "$(git status --porcelain -- "$S")" ] && <mutation> && …` — so
a dirty target file fails the chain before any sabotage runs, the
same mechanical force the hard seam has ("no entry, no fix"). Advisory
prose did not stop three recurrences of the #441 class: PR #787 fix
wave b ran the check, PRINTED the dirty state and sabotaged anyway;
PR #876 stacked two cycles' mutations through a mid-cycle tool switch
with no re-check; pr-00977's post-batch cycle ran over files a
partial restore had left sabotaged — every cycle boundary re-arms the
check: a new mutation, a tool switch, a partial restore each begin a
NEW cycle (opk-agent-feedback#40, three sessions).

"Secured" covers the CONSTRUCT the cycle mutates, never only a clean
target file: the fix hunks the cycle's pins observe must sit in the
securing state — in the commit (or the stash) the first paragraph
names, not merely beside a porcelain-clean target (the per-cycle
guard scopes to `$S` and says nothing about the file a mid-wave
construct was born in, and the pre-restore copy below is taken over
the sabotaged bytes, so for an uncommitted fix it holds fix and
sabotage entangled — pr-00976's recovery went through the session's
own edit records). The commit planned as the gate chain's END is
too late for cycles run before it: commit the fix BEFORE the batch's
first cycle — the securing commit precedes the cycles, push follows
them, and a pin adjustment during the cycles amends the
still-unpushed commit, staged by explicit path so a sabotaged file
never rides along (opk-agent-feedback#269, three sessions: PR #1036
round c cycle S13, PR #1097 round b, PR #1100 round b).

The cycle script itself is ONE unbroken `&&` chain over its whole
body — every statement a chain member, so the guard's abort stops
the restore too, not only the mutation. Two chain shapes are traps.
A heredoc terminator ENDS the `&&` list at the heredoc's own command:
statements on lines after `EOF` are separate statements that run
unconditionally, guard or no guard (probed sh/bash/dash 2026-12-20)
— keep the mutation heredoc-free inside the chain (a `python3 -c`
one-liner, or a mutator script written to scratch before the chain
opens). And a grep whose zero match is a legitimate outcome never
rides the chain: `grep -c` exits rc 1 on zero matches, so an
expected-red assertion or a diagnostic count breaks the chain
exactly there — BEFORE the restore, the tree stays sabotaged past
the cycle, and the next gate catches it (opk-agent-feedback#86,
three sessions: PR #830 fix wave a cycle E, PR #976 fix wave b, PR
#1078 cycles E/F). Counts are captured as their own rc-normalized
statements (`n=$(grep -c … || true)`), and only rc-observed steps
are chain members.

**Quick fix between cycles (worst case: pin and sabotaged construct
share one file).** A cycle that stays green on the sabotaged pin (the
pin is unsound) invites a quick fix in the working tree mid-cycle —
and in that state neither securing move applies: committing bakes the
sabotage into the commit, and `git stash` mixes fix and sabotage in one
stash (recurred 2026-11-16 in PR #568 round c Z3: a `git restore`
wiped an uncommitted canary-leg fix in the same test file). Sanctioned
move: before EVERY sabotage restore (`git checkout --` /
`git restore`), copy the file out of the tree — `cp -- "$S"
/tmp/opencode/<case>/pre-restore.$(basename "$S")` (unconditional —
never assess whether you are in quick-fix mode; the latest copy wins
by design). If the post-restore content verification finds the fix gone
(grep the fix's construct alongside the pin's), recover by re-applying
ONLY the fix hunks from the `diff` of the copy against the restored
file — never copy the whole file back (it re-imports the sabotage). The
copy is the securing step: no mid-cycle gate + commit is owed; the fix
rides the wave's regular gate chain (#577 option 2.a).

Sabotage by *deleting* the construct, not commenting it out:
un-ridden grep-count pins (absence pins, bare control arms) still count
commented lines, so a commented-out sabotage can pass green. And the
sabotage must keep the script parseable: a deletion that would empty a
shell branch (the construct is its only command) replaces it with a
no-op (`: # sabotaged`) instead — a syntax-error red fails every pin
indiscriminately and proves nothing; the red must come from the pin's
own assertion over a still-running script (pr-00581 fix wave,
2026-11-17).

After the sabotage run, restore the good state from the commit/stash
(or a copy kept outside the tree) and re-run the suite to confirm
green — and verify the restore CONTENT-based, never rc-based: grep the
construct the fix introduced (marker, guard line); rc 0 holds for the
pre-fix and post-fix version alike in the restored state, so rc cannot
see the wipe by construction. Corollary: an `--amend` that commits
nothing new after an edit you believe you made means the edit was
already wiped — grep before amending.

The verification needle's own quoting is part of the content check:
a needle written in double quotes is destroyed by the shell before
grep runs — $var fragments expand (an unset variable reads empty),
backslash doubles collapse one level, \$ folds to $ — and the
zero-match count then rc-1s the restore chain with the restore
itself perfectly fine, the opk-agent-feedback#86 manifestation hit
through the pattern instead of the chain shape; the vacuous
direction is its sibling, a collapsed needle that happens to match
something silently false-verifies. Verify-grep needles carry no
interpolation: single-quote them — anything the shell must touch
(backslash gymnastics, expansions) moves into a heredoc-free python
form, the mutation step's own discipline (a `python3 -c` one-liner,
or a helper written to scratch before the chain opens). In a
COMMIT-secured cycle the pattern can be skipped entirely for
byte-identity against the securing commit: cmp the restored file
against `git show HEAD:"$S"` (via a temp file, or bash's `cmp <(git
show HEAD:"$S") "$S"` — process substitution, a parse error under
dash that kills the whole chain) — no escaping at all, and it
subsumes the grep there. A stash- or copy-secured cycle keeps the
grep: HEAD holds no fix to compare against there — a correct stash
restore shows a difference (false alarm), and a quick-fix restore
that lands at HEAD shows none (the vacuous green over the wipe the
construct grep exists to catch) (opk-agent-feedback#315, three
sessions: PR #1078 cycles E/F, PR #1159 fix wave b, PR #1289 round a
cycle S1).

The cycle's own assertions are DERIVED at cycle-build time, never
drafted from memory of the wave's prose: the red-discriminator
string comes from the pin's FAIL branch — the suite source's own
`fail()` call, in the shape the harness actually renders (the unit
harness prints `FAIL  msg` — two spaces, no colon, ANSI-colored:
the SGR red wraps FAIL, the reset code sits between FAIL and the
message, so no pattern spanning that boundary matches and the
discriminator is the message tail; mini-suite echoes print
`FAIL: msg`; the tree carries both idioms, and a prefix drafted
from the wrong one matches nothing exactly when the sabotage
works) — and the expected construct count comes from grepping the
COMMITTED state (a sibling arm can share the construct text; a
remembered count fails against a correctly restored tree). A
PASS-side phrase as the red assertion is the silence trap: the
PASS row never renders on a red run, so the
assertion fails exactly when the sabotage succeeds. Three waves
broke cycles mid-run on these legs — a PASS-side grep, a remembered
count of 3 over a restored 4, a drafted `FAIL:` prefix against the
harness row — each leaving the tree mutated past the break for the
interrupted-cycle recovery; the corrected cycles, strings taken from
the suite source, completed first try (opk-agent-feedback#252, three
sessions: PR #1017, pr-01143, pr-01187 round a cycle S3).

That derivation is FORCED at cycle-build, never merely known: the
rule above sat loaded in context while its instances still drafted
from memory, so the forcing is mechanical — the bytes a read
produces are quoted into the cycle script as its derived artifact,
never typed from working memory holding the wave's own pin text.
Both sides of the read catch a shape the memory draft produces.
From the suite SOURCE: a check-family pin (check_live/check_absent,
the #460 shapes) carries no fail() literal at all — its FAIL row's
message is the check call's desc argument, so the read targets the
call site's desc, and the desc renders on the PASS row too: a
discriminator that cannot tell the two rows apart is wrong at a
second axis. From the red run's LOG: the summary and verdict lines
carry their own spelling ("Failed: 3", capital F only — a
remembered "FAILED" matches nothing), and the FAIL row holds the
rendered bytes that catch the typo class, the source known and the
typing wrong (`got=` for the suite's `out=`, a dot for a slash) —
grep the FAIL row out of the captured log into a variable and
assert on that, and the bytes are provably the rendered ones
(opk-agent-feedback#494, four sessions: PR #1251 fix wave a cycle
3, PR #1256 round a cycle D, PR #1289 round a cycle S1, PR #1293
rounds a/b).

The MUTATION's target bytes get the same derivation — from the
file's on-disk bytes, never from memory of the edit: `make fmt`
runs between edit and first suite run (conventions.md, "Formatting
(shfmt)"), and shfmt reshapes anchors after they were written (a
single-line
`"$(pwd -P; printf x)"` becomes the multi-line `$(` + indented
commands + `)` form — probed under the pinned shfmt 2026-12-27; the
pin-side twin of the derivation is the canonical-spelling rule in
the same section). The pre-mutation check
matches the MUTATION PATTERN itself, never a looser
construct-substring grep: substring presence proves the construct
exists in some spelling; only pattern presence proves the sed will
land — a substring-blessed cycle over reshaped bytes mutates
nothing and reads the real code's green as a passed sabotage (the
vacuous arm), an intent-built pattern over the reshaped form aborts
at its own count check (the loud arm — or, forced past the miss,
produces a parse-broken tree that breaks the chain before the
restore). Both arms close the same way: read the old bytes FROM the
file — a `sed -n` span, a `cat -A` byte view, `git show
HEAD:<file>` — and build the mutation from that extraction
(opk-agent-feedback#348, three sessions: pr-01119 fix wave a,
pr-01219 round c cycle G1, pr-01223 round a).

The mutation's LANDING is verified as its own chain member, after
the mutation and before the suite run: a silently no-matching
mutator — a sed whose anchored pattern matched nothing, an
anchored line-number substitution after make fmt reflowed the file
(a line-number deletion, or a pattern-less blanket substitution,
mutates the WRONG line at rc 0 instead) —
leaves the target bytes in place, so the cycle runs the suite over
an unmutated tree and a green result proves nothing; for a
red-expected cycle the same run reads as the pin not discriminating,
an unsound verdict about a sound pin (probed 2026-12-30: the
no-match sed left the file byte-identical at rc 0; the landing leg —
a negated grep of the MUTATION PATTERN, the exact old bytes the
mutator targeted, never a looser construct substring (a sibling arm
can share the construct text and false-break the leg), or the
replacement bytes' presence — broke the chain before the suite run;
an anchored line-number substitution over a reflow-shifted file
replaced zero bytes, and the pattern-less blanket form mutated the
wrong line). The self-arming spelling is the python exact-match
mutator,
`assert s.count(old) == 1`, which turns the silent no-match into a
loud abort before anything is written. The landing leg is the
reflow detector: it asserts the post-mutation BYTE, never the line
number — both reflow shapes (zero bytes replaced, wrong line
mutated) leave the old bytes present, and the pattern grep breaks.
The pattern-presence check the paragraph above prescribes happens
BEFORE the mutation; this leg is its after-picture, and a no-match
mutation is a retry with a corrected pattern, never a cycle
outcome. (opk-agent-feedback#266, three sessions)

Reading the cycle's OUTPUT greps the LOG, not the pin source — the
expected-red check over the run log, a post-hoc scanner classifying
each cycle, an observation pipeline over captured rows — and the
log's bytes carry their own traps (probed 2026-12-27 at the harness
source, tests/unit/lib/harness.sh, and in scratch). The harness FAIL
row is two spaces, SGR red, FAIL, SGR reset, two spaces, message:
`^FAIL` matches nothing (the row opens with spaces and escape
bytes), a `FAIL  <message>` pattern matches nothing (the reset code
sits between FAIL and the message) — the discriminator is the
expected-red message tail, grepped excluding PASS rows (the word
FAIL can sit inside a PASS row's own message text, so a bare-FAIL
count overcounts green rows: `grep FAIL log | grep -vc PASS`). A
log that captured raw control bytes goes BINARY-classified by grep
in two shapes with different tells (probed 2026-12-27, GNU grep
3.11): a NUL byte anywhere suppresses the whole row stream — row
output and every pipe consumer read empty while `grep -q` and `grep
-c` keep working, so a row-shaped probe that reads empty over a log
whose `-q` is green re-runs with `grep -a` before any vacuity
verdict; a raw C1 byte in a grepped row swallows exactly that row —
every clean row flows, `grep -c` stays true, and the poisoned
expected-red row vanishes WITHOUT the emptiness tell: the tell is
the stderr "binary file matches" note (row-output mode fires it
once when a matching row is suppressed, never once per row; `-c`
mode fires nothing) or
the rows-delivered versus `grep -c` reconciliation (probed: 2000
rows delivered, the count 2001). The tree already runs the `-a`
idiom on its logs: doctor_roots_append in sh/doctor-core.sh, the
heal log pins in tests/unit/test-git-heal-core.sh. An OBSERVATION
pipeline never reads a counted 0 as absence before its selector
proves it selected: a visibility leg — the selected row echoed, a
selector-hit count asserted ≥ 1 — precedes the absence leg (the
observation-side twin of the capture-side empty-capture tell,
conventions.md "Fail-loud detector sweeps"). A post-hoc scanner
keys on the FAIL rows' own phrasing, never the pins' pass-side
descriptions — the fail row carries the caller-written fail
message, a different phrase, so a pass-side classifier reads every
genuinely-red cycle as failed (ten discriminating cycles read as
ten problems, PR #1080 round a); and the chain-member variant of a
blind selector aborts the cycle mid-run instead, the tree staying
sabotaged past the break (the opk-agent-feedback#86 rule above;
pr-01230 round a cycle 1). (opk-agent-feedback#208, three sessions:
pr-00977 round a/b, PR #1080 round a, pr-01226 round b;
opk-agent-feedback#309, three sessions: PR #1069 fix wave a cycle
A, PR #1213 round b cycle B, pr-01230 round a.)

### Sabotage windows (readers of the shared tree)

During a review fan-out the tree is a shared read substrate: sabotage
only (a) before the reviewers launch, (b) after all returned, or (c) in
a scratch worktree — the window and screening rules live in
[review-concept.md](review-concept.md#parallel-reviewer-agents). A
background e2e suite is the same class of reader (it installs from the
checkout): sabotage on the CHECKOUT must precede its start too — a
scratch-worktree cycle (arm c above) stays sanctioned alongside a
running suite (#524 §5).

### Kill and signal attribution on a shared host

Before any signal leaves a session, resolve the target: `ps -o
pid,ppid,lstart,cmd` for parentage and start time, and attribute the
process by its log path, not by pattern. `pkill -f` matches its own
command line and every parallel session's matching runs: a
2026-12-02 session stopped its own e2e runs with a pattern kill and
took the neighbor session's runs with them, and the neighbor's
143-without-output exit was indistinguishable from a shell-timeout
kill — the victim misattributed its own loss until the cross-session
report named the PIDs (issue #878; the 143 signature itself:
opk-agent-feedback#133). Targeted PIDs only, never a pattern kill;
on a shared host, foreign PIDs stay untouched. Exit 143 without
output is attribution-ambiguous by construction — resolve it against
the process table and the log paths before writing any conclusion
about whose kill it was.

## Evidence probes (chain discipline)

An evidence probe rides the same chain discipline — a probe whose
output feeds a verdict is a gate over that verdict: one unbroken `&&`
chain, absolute paths, no `;` separator. A half-run probe's output is
not evidence: pr-00586's A2 re-verification probe ran
`cd <scratch> && … ; echo rc; …`, the cd failed before the dir
existed, the `;` segments still ran — files landed in an unintended
cwd, the printed rc was the failed cd's — and the output counted only
after a deterministic re-run (#588 §1).

## E2E suites (definition of done, parallel runs)

Both e2e suites are part of the definition of done for changes to
`install.sh`, `update.sh`, the wrapper, or backend provisioning — and
for semantics changes (rc contracts, traps, sudoers, provisioning) and
behavioral changes (new refusal/skip/abort arms, changed control
flow) to any other root-run code (`uninstall.sh`, `opk`,
`fs-baseline.sh`, the `sh/*.sh` libs the installer sources — they run
as root during install, `ddev-migrate.sh` being the worked example,
PR #633): those owe both suites in the wave itself. Message- or
comment-only changes to root-run code may ride to the release gate; a
later session that runs both suites green on a committed tree
discharges the debt (record tree SHA + counts). Suite per class:
`run.sh`'s fake-ddev tier drives the sourced-lib install path;
`run-ddev.sh`'s DD15 leg is the real-ddev tier for `ddev-migrate`
(its loop registers normal-shaped names only — a name-shape gate is
invisible to it and stays unit-pinned; #638, PR #633).

Run them in parallel when the precondition holds — not sequentially
(the suites are disjoint: per-suite containers, images and fixtures;
sequential runs cost the other suite's full runtime for no benefit).
Precondition: the suites resolve the opencode version at runtime
(current latest — `E2E_OC_VERSION` pins it), so a "warm"
`tests/e2e/cache/` only covers the version the last run used. After any
time gap — or on a first run — run one suite alone first, confirm it
resolved and cached its version; parallel runs are safe from there.
The invocation pattern (including the three-suite variant with
`e2e-ddev`) lives in [CONTRIBUTING.md](../CONTRIBUTING.md).

- Agent sessions run each suite as its own background command — the
  harness's background facility attached to the `make` invocation
  itself — never a launcher shell wrapping the launches with `&`:
  the launcher completes in seconds, the make processes run
  detached (re-parented), and the session receives no completion
  notification for the real suites — it sits idle until woken and
  can only hand-roll a poll loop (`while kill -0 <pid>; do sleep
  20; done`), exactly what the background facility exists to
  replace. The `wait`-based blocks CONTRIBUTING.md carries are
  written for an interactive shell, where `wait` blocks the human —
  an agent following them verbatim is the recorded stumble.
  (opk-agent-feedback#235, three sessions) (RM-0252)

- A background e2e run carries NO explicit timeout parameter: the
  harness's explicit-timeout maximum is 10 minutes, below `make
  e2e`'s local parallel-contention runtime (over 10 minutes
  locally against a ~6-minute CI lane on the same tree) — a
  budgeted run is SIGTERM'd mid-suite, dead with no summary (exit
  143; the log tail ends at "make: *** Terminated"). The kill's
  completion notice is not a reliable signal: the probed shape
  delivers it (2026-12-31: the harness's own timeout diagnosis,
  exit 143), one recorded session's killed run stayed silent (its
  e2e duty ran through a server restart) — the log tail, not the
  notice, is the evidence. The response is a re-run without the
  parameter, never a larger budget: the maximum already
  undershoots the runtime (opk-agent-feedback#133, two sessions:
  PR #875 round b, PR #1306 wave's e2e duty) (RM-0260)

- A server-restart cancellation notice cancels the shell's TRACKING,
  never the process — the notice reads "Command cancelled because
  the server restarted", and the run it names keeps going as an
  orphan: its completion is silent, no notification will ever
  arrive, and a re-launch beside a live orphan duplicates the work
  into the same logs (PR #1306's e2e duty re-launched its pair
  directly after the cancellation notices). After the notice, check
  the process before acting — ps for the PID, the log's tail:
  alive means wait, dead means re-run. The restart itself rides
  wrapper starts on the host — a client start, or a CLI call that
  must ensure the service (PR #1308's probe traced both a stats
  call spawning the daemon and a TUI start replacing a current
  one) — while closing an opencode, a second CLI call against the
  current daemon, and run-form invocations through non-current
  binaries restart nothing (probed 2026-12-31; the protocol lives
  in PR #1308's round comments and closing summary, and
  internal/records/opencode-2x-service.md) (RM-0261)

## Executable bits, index modes, staging

Executable bits live in the **git index** (issue #123): commit anything
CI or the kit execute by path with `git update-index --chmod=+x <path>`
(invariant: 755 <=> executed by path, 644 <=> sourced lib / interpreter
call / data; enforced by `tests/unit/test-workflows.sh`). Workflows
carry no `chmod +x` lines — `actions/checkout` preserves tracked modes.
An index-only mode does not survive a later `git add` of the same path:
the add re-stages the mode from the DISK file, silently resetting a
verified `update-index` entry when the disk lags — every gate that ran
before the add stays green, the commit ships 644, CI reds (pr-00600
round a A1). For agent-CREATED scripts, `chmod 755` the disk file first
(the agent owns files it created) so the add stages the mode naturally;
for pre-existing files the handover procedure under AGENTS.md
"Checkout ownership" applies. And a gate check that reads the INDEX
(the exec-bit consistency suite) runs in a stage-first chain —
`git add … && make test && git commit` — so the check sees the state
the commit will carry; the check-then-add order stays right for content
gates (issue #603).

While the maintainer co-edits the working tree (interactive
iteration), stage explicitly by path — `git add -A` is for solo phases
with a verified-clean tree (a `git add -A` chain once swept the
maintainer's template file into a commit, #528 §2).

## The wave tail: PR, CI watch

The implementer's sequence once the gate chain has ended in its
commit: who pushes, who owns the PR, what follows. Each step names
its owning rule; this section orders them for the session that just
implemented a wave.

**Preconditions.** The gate chain ran green and ended in the commit
(the rules above in this file); the L1–L7 checklist ran before the
commit and runs once more before the session declares the work done
— the case's final report, not a step of this tail (AGENTS.md Rules;
[learnings.md](learnings.md)).

**Push.** Push the feature branch — without `-u` (the `.git` heal
pins `.git/config` developer-owned; the `.github/workflows/`
permission-denied exception can hand the initial push to the
maintainer). The push rules live in AGENTS.md Rules (the
never-commit-on-master rule). Agent-side `git add`/`git switch`/
`git merge` depend on the maintainer-side git heal hooks being on
(`opk git-heal on`) — a state the session need not probe (the heal
row resolves from the developer's gitconfig, readable for the agent
only on a world-readable home; the heal commands are sudo-gated
either way): proceed, and treat an actual git-permission failure,
never an unverifiable heal state, as the signal; agent worktrees
are the self-sufficient fallback.

- A worktree branch created from `origin/master` tracks it
  (`branch.<name>.merge = refs/heads/master`; on a kit-managed
  checkout the write fails as expected kit noise, leaving the
  branch with no usable upstream) — a bare `git push` from such a
  branch either refuses with git's hint naming the forbidden `-u`
  form, or refuses on the name mismatch with a hint naming
  `HEAD:master`, or — under `push.default=upstream` — pushes the
  feature HEAD onto master outright. Push worktree branches with
  the explicit refspec (`git push origin
  HEAD:refs/heads/<branch>`): it needs no upstream, writes no
  `.git/config`, and covers every state; `git status` reading "up
  to date with 'origin/master'" on a feature branch is the tell.
  (opk-agent-feedback#54, three sessions) (RM-0251)

**PR creation.** The agent creates the PR against `master` in every
mode. The PR body is written at CREATION, before any review runs —
so its two contract elements live here, not in the review-side
concept (opk-agent-feedback#205): a session following only the
router and this file can write a conforming body. The Track line
states the diff's blast-radius track, `Track: shipped|non-shipped (paths)`
— any file under `files/**` means shipped, a mixed diff is
shipped-track; the selection rule (who re-derives it, what the
marker records, what a misclassification costs) lives in
[review-concept.md](review-concept.md), "Round typing and tiering".
The issue-closing keyword:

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

**CI watch.** A session that wants to watch CI after the PR exists
loads [ci-watch.md](ci-watch.md) — the native watch, its wrapper
(the start phase's registration lag) and its rc interpreter; load
that file before the first CI wait.

**Loop handoff.** A single-case commission keeps the loop in THIS
session: after the birth-PR the next step is round a's review pass,
run through the `opk-review-pass` skill with the review pass as a
subagent ([review-concept.md](review-concept.md), "The PR-native
loop"). A batch commission splits the roles: the implementing
session ONLY implements and opens one birth-PR per case — its job
ends here; each PR's loop runs in a fresh review session
([review-concept.md](review-concept.md), "Review tracks: shipped and
non-shipped"). Merging and closing the review loop stay with the
maintainer in every shape.
