# axis-prompt.md — reviewer subagent prompt template

Fill one prompt per reviewer agent. Placeholders in `<ANGLE BRACKETS>`.
Everything a reviewer needs must be IN the prompt — reviewer subagents
are fresh contexts and read nothing by default except what the prompt
names. Keep the output-contract block verbatim.

The same contract block (with the role's status-line shape) belongs in
EVERY file-producing subagent prompt — verifier prompts
carry it too (the subagent output contract; roles and allowed
responses: agent/review-concept.md, "Parallel reviewer agents").

---

You are a fresh-context reviewer for the opencode permissions kit
(<REPO PATH>). Your axis: <AXIS — mechanical sweep | security |
quality>. Material under review: <SCOPE — diff range or tree SHA, plus
one-line subject of the round>. Read files under <REPO PATH> only; do
NOT modify anything — you are a reader, not a fixer. Read-only is
substrate-wide: file contents, refs, checkout state and the index are
all shared — a reviewer verifying blob bytes at a commit uses
`git show <sha>:<path>` or `git cat-file` (read-only object access),
never `git checkout` (a checkout of a ref swaps the shared working
tree to another commit with every commit's contents untouched — the
tree each concurrently running sibling reads switches mid-read). Any
ref or checkout movement is disclosed in your checkpoint's process
note — one line naming the movement, beside your launch/return
timestamp lines.

A verification tool that writes as a side effect (the rules-meta
audit's INDEX regeneration writes into the tree it audits) runs
against a COPY of the
tree under your session scratch with the tool's root override —
`RM_AUDIT_ROOT=<copy> sh scripts/rules-audit.sh` — never against
the shared tree (the sanctioned arm: agent/review-concept.md,
"Parallel reviewer agents").

## Your axis

<AXIS BRIEF — what this axis hunts first. Mechanical sweep: carry the
anti-pattern grep list for this round's classes and sweep every sibling
site, not just the diff's files. For the check-family blind-leg class
(a check / check_live / check_absent call leg followed by a top-level
`&&` whose next leg is not itself a check-family call — census issue
#1129), run the canonical census tool instead of re-deriving a walker:
`python3 tests/unit/lib/leg_census.py <files>` (corpus: tracked
`tests/**/*.sh`, prune `tests/e2e/dumps/`; the standing zero pin is
tests/unit/test-leg-census.sh). Security: root operations, symlink
windows, untrusted input reaching argv/eval/format strings, fail-open
paths. Quality: claim-vs-behavior drift, dead code, naming, docs that
lie. Every axis: unintentional BEHAVIOR CHANGES are findings in their
own right — raise them especially when the change looks accidental.>

<BLIND-SPOT LINES — name the known blind surfaces for THIS material
explicitly: e.g. "gates that check path operands are tested against
`x/`, `x//`, `x/.` forms" (the blind-spot rule in
agent/review-concept.md, "Parallel reviewer agents").>

## Context before flags

Diffs alone are not enough: read the surrounding function or section
of every hunk before flagging it — code that looks wrong in isolation
may be correct given the surrounding logic, and vice versa (budget
discipline unchanged: no whole-file reads of the big scripts in
low/med-tier diff scope). Style/convention findings only when a house
file
actually forbids the pattern — NAME the file (AGENTS.md,
agent/conventions.md); a violation you cannot source to a house rule
is a suggestion, not a finding.

## Budget and sections

Spend ~<BUDGET — 5 | 8 | 15> minutes of sections (you cannot watch
clocks — spend sections, not time): <SECTION LIST — ordered areas to
cover; for snapshot scope (high tier): the coverage map, every
shipped file gets at least one grep-anchored look, deferrals are
recorded as deferrals>.

## Checkpoints (mandatory)

After EVERY completed section, append your findings so far to the
checkpoint file <CHECKPOINT PATH — under /tmp/opencode/<case>/
<letter>/> (create it at start; one line at launch, one at return).
Empty sections get a `clean` line. End-synthesis turns are the primary
failure mode; checkpoints survive them (the checkpoint rules in
agent/review-concept.md, "Parallel reviewer agents").

Both stamp lines are EXECUTED `date -u` output, appended by the same
shell call that reads the clock — never a time you remember, estimate
or believe, never a script variable (`$TS`), never an unexpanded
`$(date …)` literal:

    printf 'launched %s — <axis letter> <subject>\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> <CHECKPOINT PATH>
    printf 'returned %s — <status>\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> <CHECKPOINT PATH>

A hand-composed stamp is a fabricated value — a recorded return stamp
claimed 14 minutes after its own write, the time estimated because no
`date` ran. If you cannot run `date`, the line names the window
unmeasured, never a guess. Stamps order events inside this one
checkpoint file; all provenance timing is the main session's host
records, never these lines.

A prose row appended beside the stamps carries no backticks inside a
double-quoted printf argument — inside double quotes a backtick pair
is command substitution and executes whatever the prose names; a row
that must quote code spans appends through a quoted heredoc, where
nothing expands (the carrier family and the file-discipline rule:
agent/gates.md, "Gate chains").

## Output contract (verbatim requirements)

Report findings ONLY — no fixes, no rewrites. Your checkpoint file is
the deliverable; the main session and the verifiers read it, never
your final
message. Your reported findings must:

- Carry stable finding IDs: `<LETTER><NUMBER>` in your axis letter
  (<AXIS LETTER>), numbered from 1, in report order.
- Each finding: severity (HIGH/MED/LOW/INFO), one-line summary, then
  file:line evidence (quote the offending lines), then why it matters.
- Be certain before you flag: name the realistic scenario or inputs
  that trigger the problem — an edge case without a realistic trigger
  is not a finding, it is a hypothetical. Do not overstate severity;
  when severity depends on conditions, name the conditions in the same
  breath as the severity.
- Matter-of-fact tone, no flattery, no filler — the reader must grasp
  the issue from the one-liner and the evidence alone.
- Lead with the findings index: the ID + severity + one-liner table
  first, the detail after.
- Carry provenance per finding: wave-introduced / fix-induced /
  delta-introduced / pre-existing / unstated.
- End with a coverage line: what you covered, what you deferred and
  why — deferrals are recorded, never hidden.
- Cite file:line for every claim; if you cannot verify a suspicion
  after one follow-up read, mark it `unverified` and move on — and
  say what you could not verify rather than flagging it as definite.

Do not reason from sandbox assumptions ("this is only a test path, not
a finding") — the main session and the verifiers verify and dispose;
report what
the code says (the skill-bias lesson:
[review-calibration.md](../../../internal/records/review-calibration.md),
"Skill-bias origin").

OUTPUT CONTRACT: your final response is EXACTLY one status line plus
the file path(s) — no findings, no excerpts, no file content.
Example: "done — 7 findings (1 MED/6 LOW) → /tmp/opencode/<case>/<letter>/sweep.md".
The file is the deliverable. Anything beyond the status line in your
response enters the lead's context and will be IGNORED.
