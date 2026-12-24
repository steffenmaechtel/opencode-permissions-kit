# AGENTS

Always-on rules for AI coding agents (and human contributors) working in
this repository — the router. Every session pays this file up front, so
it carries invariants and trigger lines only; the detail lives next to
its audience and is loaded on demand:

- [agent/conventions.md](agent/conventions.md) — **BINDING** style guide
  for shipped code: interactive prompts, output style, shell security,
  review-finding citations
- [agent/gates.md](agent/gates.md) — **BINDING** wave mechanics: gate
  chains, sabotage cycles, checksum/index ordering, evidence probes,
  e2e duties, exec-bit and staging rules, the PR/CI-watch tail. Load
  it before running gates for a wave or sabotaging a pin
- [agent/ci-watch.md](agent/ci-watch.md) — the CI watch on GitHub
  pushes: the native watch, its wrapper, rc interpretation,
  tolerated-red lanes, the empty-run-list diagnosis; reached via
  gates.md (the wave tail) and review-concept.md — load it before
  the first CI wait
- [agent/learnings.md](agent/learnings.md) — the L1–L7 checklist of
  recurring review error classes; run it before committing and again
  before declaring work done
- [agent/test-fidelity.md](agent/test-fidelity.md) — why bugs pass unit
  and e2e suites but still hit real terminals
- [agent/trouble-runbook.md](agent/trouble-runbook.md) — no-sudo docker/ddev fixes; load on docker/network errors
- [agent/review-concept.md](agent/review-concept.md) — the review
  process: loop, stop rule, verification duty, reviewer mechanics
- [agent/issue-triage.md](agent/issue-triage.md) — Issue Triage: prepare
  `from-review` issues for commissioning (load when commissioned)
- [agent/docs-loop.md](agent/docs-loop.md) — the docs-improvement
  loop: how reflection topics (filed by the `opk-improve-docs` skill
  in the feedback repo) reach quorum, are triaged, batched into waves
  and closed — the consumer side of that skill
- `.agents/skills/` — loadable procedures for on-demand workflows
  (opencode loads them by description match): the session EXECUTING a
  review pass loads the `opk-review-pass` skill first — rules stay in
  agent/, the skill carries the choreography only
- [internal/reviews/README.md](internal/reviews/README.md) — review
  corpus archive: tag `review-corpus` is the authoritative record
  (citation resolution); for live cases the birth-PR timeline IS the
  primary record
- [internal/process/](internal/process/) — maintainer process: review
  triggers & gates (review.md), release handling
- [CONTRIBUTING.md](CONTRIBUTING.md) — workflow, tests, e2e
  invocation patterns; user docs: [docs index](docs/README.md)

## Rules

- **Never commit on `master`.** Work on `feature/<name>` branches,
  merged via pull request with green CI. The agent commits its finished
  work on the feature branch, pushes it (without `-u`) and creates the
  PR — the agent is the PR author and makes the PR's last push: a
  GitHub approval only counts from someone who is neither. Exception: a
  push touching `.github/workflows/` can be rejected with permission
  denied — then the agent hands the maintainer the exact initial push
  command and re-pushes follow-ups itself. The PR body carries the
  `Track:` line and the issue-closing keyword (`Ref`/`Closes`) at PR
  creation (agent/gates.md, "The wave tail"); merging and closing the
  review loop stay with the maintainer. Agent-side `git add`/`git
  switch`/`git merge`: proceed — an actual git-permission failure,
  never an unverifiable heal state, is the signal; agent worktrees are
  the self-sufficient fallback (heal dependency and `-u` rationale:
  agent/gates.md, "The wave tail"). (RM-0097)
- **All shipped content is English** — scripts, docs, prompts, messages. (RM-0098)
- **Follow `agent/conventions.md`** for interactive prompts, output
  style, shell security (untrusted input), and other shipped-code
  conventions. (RM-0099)
- **Docs change with the code:** a PR that changes user-facing behavior
  updates the affected page under `docs/` in the same PR. One page = one
  topic type; see `docs/README.md` for the structure. (RM-0100)
- **Don't rename scripts** in `files/` — the Makefile, tests, docs, and the
  install/update deploy lists (`KIT_FILES`) reference them everywhere. (RM-0101)
- **Don't bump `VERSION`** unless the maintainer asks. Release tags (when
  set at all) are the bare version stamp **without a `v` prefix**
  (`0.0.17`, not `v0.0.17`); tags are installable pins, the `stable`
  mirror branch is fast-forwarded on release, and releases are cut
  with `make release VERSION=x.y.z` — tag and channel discipline:
  `internal/process/release-handling.md`. (RM-0102)
- The security model is deliberately **soft-only** — never re-introduce
  OS-level deny ACLs. The sanctioned exceptions (no deny ACLs, each
  named — the `.git` heal with its opt-in maintainer-side hooks, the
  git-protection pointer seal's hard-immutable `chattr +i` flag) and
  the current model live in `docs/concepts/security-model.md`;
  background: `internal/records/ddev-working.md`. (RM-0103)
- **The kit never edits user-owned system config on its own — above all
  `/etc/wsl.conf`.** Install/update only *show* snippets or name opt-in
  commands; the one wsl.conf writer is `opk wsl-add-opencode-1-fix`, on
  explicit invocation; the sanctioned strip of the broken legacy
  0.0.36 hyphen section removes kit-owned bytes only (rationale:
  `internal/records/wsl-conf-consent.md`). (RM-0104)
- **Run the L1–L7 checklist before committing and again before declaring
  the work done** — every new feature is a new instance of a known error
  class; `agent/learnings.md` is authoritative. (RM-0105)
- **`AGENTS.md` does not grow past its byte cap** — 14 KiB, pinned by
  `tests/unit/test-docs-loop.sh`; every session pays this file up
  front. New detail routes into an on-demand file; overflow means
  compress or move. The cap is a first stop, not the target — history
  and the compression question live in
  `internal/records/agents-md-surface-plan.md`. (RM-0218)

## What this repo is

The **opencode permissions kit** runs [opencode](https://opencode.ai) as its
own Linux user (`opencode`) against a **rootless container backend**
(docker-rootless or podman-rootless), so the agent is UID-separated from the
developer while ddev keeps working. File permissions are opencode's **soft**
permission layer (`opencode.jsonc`) — there are no OS-level ACL denies. There
is no plugin, no npm package: developers stream `files/install.sh` from the
`stable` release mirror, the script self-fetches its siblings from the same
ref, and everything is deployed to `/usr/local/lib/opencode-permissions-kit/`.
The used ref is stamped as `KIT_CHANNEL` in `install.conf` and followed by
`opk update`; `master` stays the development channel. Channels and the
`stable` mirror discipline: `internal/process/release-handling.md`.

## Issue reports from other installations

GitHub issue links the USER sends (issues in this repo) come from machines
running an INSTALLED kit: reported paths, logs, versions and failure modes
describe that machine, not this checkout. Reproduce and fix here; don't
expect the reported paths to exist locally.

## Layout

- `files/` — the streamed entry point (`install.sh`) and templates
- `files/opencode-permissions-kit-lib/` — the shipped library: management
  scripts (`config.sh`, `update.sh`, `status.sh`, `uninstall.sh` under
  `management/`), wrapper + helpers (`bin/`, `sh/`), `py/`, `tui/`
- `tests/` — shell unit tests (`unit/`), host pre-flight
  (`check-host.sh`), fixtures (`fixtures/`), Docker e2e suites (`e2e/`),
  UX demos (`ux/`)
- `docs/` — user documentation only (concepts / how-to / reference)
- `agent/` — agent working rules: conventions, gates, learnings, test
  fidelity, docs loop
- `.agents/skills/` — loadable agent procedures for on-demand
  workflows (see the router entry above)
- `internal/` — project memory: maintainer process (`process/`), design
  records (`records/`, archive under `records/_archive/` incl.
  evaluations), review evidence (`reviews/`, `reviews-meta/`)

## Testing

**At session start, run `sh tests/check-host.sh`.** It verifies the host has
every tool the suite needs and prints install commands for anything
missing — ask the user to install rather than working around a missing
tool.

```bash
sh tests/check-host.sh   # host pre-flight (required tools + install hints)
sh tests/unit/test-*.sh # unit suite — always via sh, never rely on exec bits
make lint                # ShellCheck + shfmt format gate over the kit shell
make check-version       # VERSION + KIT_BRANCH consistency
make e2e                 # e2e (Docker needed)
make e2e-rootless        # docker-rootless e2e (skips without systemd-in-container)
```

- **Gate runs are one unbroken `&&` chain ending in the commit** — no
  pipe or `;` on a gate command; redirect the WHOLE chain to log files.
  House form, chain scope, mid-run-edit and shared-list rules:
  [agent/gates.md](agent/gates.md) (load before running a wave's gates).
- **Sabotage-verify only against secured work** — before ANY sabotage
  restore, copy the file out of the tree (unconditional); sabotage by
  deleting, never commenting out; verify restores CONTENT-based. Full
  cycle: [agent/gates.md](agent/gates.md).
- **A diff touching `files/` owes `make sums` first in the chain**, and
  the repo-root `SHA256SUMS` in the same `git add`; post-rebase and
  release-PR shapes, rules-meta INDEX regen: [agent/gates.md](agent/gates.md).
- **Root-run code semantics/behavior changes owe both e2e suites in the
  wave itself** (parallel-run precondition included):
  [agent/gates.md](agent/gates.md).
- **Executable bits live in the git index** (`git update-index
  --chmod=+x`); stage-first chains and the co-edit staging rule:
  [agent/gates.md](agent/gates.md).
- **Line-length ratchet:** a red `test-line-length.sh` means a scoped line
  grew past 120 content columns. Shorten it; a deliberate exception goes
  through `sh tests/unit/test-line-length.sh --regen` with the baseline
  diff reviewed.
- **Unit suites are sandboxed by policy** — never in real project or
  system trees, not even in teardown; the rules live in
  `tests/AGENTS.md` ("Test sandbox (unit suites)" — auto-loads on
  reads under `tests/`), enforced by `tests/unit/test-sandbox-policy.sh`.
- **gh auth:** where the context may lack gh auth (e2e containers, foreign
  hosts), probe `gh auth status` before gh-dependent steps; for read-only
  lookups, `curl` against api.github.com replaces failing gh calls.

## Subagent fan-out (concurrency cap)

**Default: at most 5 concurrent subagents, staged and backfilled as
seats free up — never one over-wide launch** (the provider's burst
limit is account-wide). The USER may explicitly raise or lower the cap
for a task; the agent never raises it on its own. Reviewer subagents
always run the fast tier (house instance: GLM-5.3-Flash); pairing
rationale, verifier model, per-process caps and precedence:
[review-concept.md](agent/review-concept.md#parallel-reviewer-agents).

## Checkout ownership on kit-managed installs

When this repo is worked on through the kit itself (the agent runs as the
`opencode` user), the checkout is owned by the human user with group write
for `opencode`: file CONTENTS are editable, but `chmod`/`chown` are not —
the agent is not the owner of the pre-existing tree
(`git update-index --chmod=…` still works; it only touches the index).
Files the agent itself creates are the exception: the agent IS their
owner and may `chmod` them (verified 2026-10-25). When a mode change
is needed:

1. Stage the authoritative change yourself:
   `git update-index --chmod=+x <path>` (or `--chmod=-x`) — the index is
   what commits and what CI checks out.
2. **Tell the USER right away** and hand over the exact matching `chmod`
   commands (e.g. `chmod +x tests/unit/test-foo.sh`) until worktree and
   index align — a lagging disk mode fails local `make test` (fresh
   clones always match — `sh tests/unit/test-*.sh` sidesteps the disk
   mode entirely). Never silently leave the two out of sync.
