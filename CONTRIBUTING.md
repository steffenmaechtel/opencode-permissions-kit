# Contributing

Thanks for your interest in the opencode permissions kit. This page explains
how to work on the code. For what the kit does, see the
[README](README.md) and the [documentation index](docs/README.md).

This guide is written for human contributors. An agent session's execution
mechanics — gate chains, agent-side e2e invocation, CI watch, review loops —
live in [agent/](agent/README.md), with `AGENTS.md` as the entry point.

## Workflow

1. Create a feature branch off `master`: `feature/<name>`.
2. Work there until stable.
3. Open a pull request against `master`. CI must be green before merge.
4. Never push directly to `master`: it is the development head — the
   install one-liner streams `files/install.sh` from the `stable`
   release mirror, which is fast-forwarded to `master` only on release
   (`KIT_CHANNEL` in `install.conf` records what an install tracks).
5. **Changed anything under `files/`? Regenerate the integrity
   manifest** (`make sums`) and commit the repo-root `SHA256SUMS`
   with your PR — the manifest lives at the repository root, not
   under `files/` (#637). The
   streamed install/update verify every fetched file against it
   (issue #478); the suite's freshness pin reddens `make test` on a
   stale manifest, and `make release` refuses to cut one.

### Checkout scripts run as root

`opk` and the management scripts resolve their library relative to
their own path, so anything invoked from a checkout executes that
checkout's code — with your uid or root's depending on the command:
the elevating subcommands self-elevate (`opk config`, `opk update` run
`exec sudo sh` on the checkout's scripts when you are not root),
direct script calls take a leading `sudo`, while `opk status`,
`opk doctor` and an unsudoed direct call stay your uid — still
checkout code, from a tree an AI session may have written into
(`files/` is agent-group-writable on kit-managed machines; see
AGENTS.md, "Checkout ownership"). That is deliberate ("checkout-first
by construction"), and your own sudo password is the gate where root
is involved. Review `git status` or the diff against `master` before
running checkout scripts, or run them from a tree no agent can write
to.

### Re-wrapping prose blocks

Markdown prose wraps at roughly 78 columns; edits across several waves
often leave ragged line breaks. To re-flow a single block, run it
through coreutils `fmt` via a scratch file:

```bash
fmt -w 78 block.txt > result.txt
```

Paste the block (one paragraph or one bullet — `fmt` keeps the
continuation indent) into `block.txt`, then paste `result.txt` back
into the document. Never run `fmt` over a whole markdown file: it
joins everything between blank lines and destroys tables and fenced
code blocks. A clipboard round-trip (`wl-paste | fmt -w 78 |
wl-copy`) mangles indentation on WSL hosts whose IDE runs on
Windows — use the scratch-file route there.

### Composing long gh bodies (issues, PRs, comments)

Long bodies for `gh issue create`, `gh pr create` or `gh pr comment`
go through a file: write the body with the write tool, then pass
`--body-file <path>` — never inline it as a heredoc
(`gh … <<EOF`). Every shell command passes opencode's fail-loud
pre-flight analyzer before it runs, and a command the analyzer
cannot statically decompose — an accidentally unterminated heredoc
or quote being the real-world case — is rejected outright with
`Portable shell scanner cannot analyze command: …`; the call never
executes. The file route sidesteps that entire class. Well-formed
heredocs (closing delimiter present) do pass the analyzer, so a
short inline heredoc is fine when it is actually the clearest shape.
Shipped scripts follow the same file-not-argv pattern for a
different reason (injection surface, argv steering) — see "Shell
security (untrusted input)" in `agent/conventions.md`.

## Tests

First make sure your host has everything installed (shellcheck and
shfmt are part of `make test` via `make lint` — shfmt is version-
pinned exactly, `make install-shfmt` fetches the right one and skips
the download once a digest-verified copy is in place). The make
targets find the installed shfmt in `~/.local/bin` regardless of your
shell's PATH; only direct `shfmt` calls need the dir on PATH (new
login shells usually pick it up from `~/.profile` once the dir
exists):

```bash
sh tests/check-host.sh  # prints install commands for anything missing
```

```bash
sh tests/unit/test-*.sh   # unit suite — always invoke via sh, never rely on exec bits
make check-version     # VERSION stamp + KIT_BRANCH consistency
make e2e               # Docker-based end-to-end suite (podman-rootless install)
make e2e-rootless      # docker-rootless daemon suite (needs systemd-in-container, skips otherwise)
```

- **Coverage (`make coverage`) was removed 2026-11** (issue #486): the
  kcov run diverged from the plain unit run often enough that its
  prio:info report cost more than it returned — runner, CI job, and pin
  suite are gone. The measured dead ends and the removal decision live
  in `internal/records/_archive/kcov-coverage.md`; the complete working
  setup is snapshotted by the `kcov-coverage-corpus` tag.

- **Contributor hosts are Linux** (GNU coreutils, util-linux, acl);
  macOS/BSD are not currently supported — the suites fail closed there.
- **Call test and helper scripts with `sh <script>`.** Executable bits are
  tracked in git, so a fresh Linux clone runs `make test` directly —
  but the bits are lost on Windows filesystems, WSL trees on `/mnt/c`, and
  by mode-stripping transfer channels (ZIP downloads, shared folders,
  `cp`/`scp` without `-p`). `sh <script>` works everywhere.
- **The unit gate runs parallel in agent sessions**: `make -j8 test`
  executes the same suites concurrently — every suite is a sandboxed
  process (per-suite `mktemp` scratch via the work registry; CI runs
  each suite standalone), so the wall time is the slowest suite, not
  the sum (measured 2026-12-28 on the 16-core dev host, post-#1241: 167s
  sequential vs 29s at -j8 over the same tree, identical PASS-row
  counts (7334)). One sanctioned exception: ddev-migrate pins a fixed
  `/var/tmp` fixture root — a single `-j8` invocation is always safe
  (every suite runs once), but concurrent full-gate runs on one host
  must serialize, or that suite can red nondeterministically (#1239).
  The redirected log is interleaved but line-atomic; on red,
  `grep -n '\*\*\*' <log>` names the failed suite — re-run that one
  suite alone for a clean diagnosis log. The sequential `make test`
  stays canonical (fail-fast prerequisite order, release gate); CI is
  unaffected — its unit lane runs per-suite steps and never invokes
  `make test`.
- After changes to `install.sh`, `update.sh`, the wrapper, or backend
  provisioning, **both** e2e suites are part of the definition of done — a
  green `make e2e` alone is not sufficient. The same duty covers
  semantics and behavioral changes (new refusal/skip/abort arms,
  changed control flow) to any other root-run code, including the
  `sh/*.sh` libs the installer sources (#638).
- The e2e suites **should run in parallel** on one Docker host whenever
  the cache precondition below holds — sequential runs cost the other
  suite's full runtime for no benefit: their
  scaffolding is disjoint (per-suite container names and images,
  `mktemp -d` project fixtures, no published host ports, no docker-wide
  cleanup — each suite removes only its own container). One
  precondition: the suites resolve the opencode version at runtime
  (current latest unless `E2E_OC_VERSION` pins it), so a warm shared
  binary cache (`tests/e2e/cache/`) only covers the version the last
  run used — after any time gap, or on a first run, run one suite
  alone first and confirm it resolved and cached its version; parallel
  runs are safe from there.
  Each suite gets slower under the CPU contention of a parallel run;
  `e2e-ddev` is the heavyweight (golden image + inner rootless daemon).
  Define `TS` before the first `&` — in `A && B & C`, C runs before the
  backgrounded assignments take effect. The same precedence swallows a
  leading `cd … &&`: it joins the backgrounded chain too, so the
  foreground shell keeps the old cwd (and its variables) — relative log
  paths like `../logs/…` then resolve against the wrong directory and
  the redirect fails before the suite even starts. Run `cd` as its own
  statement first, never `cd … && make e2e … &`:

  ```bash
  TS=$(date +%Y%m%d-%H%M%S); make e2e > /tmp/e2e-$TS.log 2>&1 & P1=$!
  make e2e-rootless > /tmp/e2e-rootless-$TS.log 2>&1 & P2=$!
  wait $P1; R1=$?; wait $P2; R2=$?; echo "e2e=$R1 e2e-rootless=$R2"
  ```

  All three at once — the ddev suite dominates the wall clock, so the
  total barely exceeds a lone `make e2e-ddev`; watch RAM/CPU pressure on
  smaller hosts:

  ```bash
  TS=$(date +%Y%m%d-%H%M%S); make e2e > /tmp/e2e-$TS.log 2>&1 & P1=$!
  make e2e-rootless > /tmp/e2e-rootless-$TS.log 2>&1 & P2=$!
  make e2e-ddev > /tmp/e2e-ddev-$TS.log 2>&1 & P3=$!
  wait $P1; R1=$?; wait $P2; R2=$?; wait $P3; R3=$?
  echo "e2e=$R1 e2e-rootless=$R2 e2e-ddev=$R3"
  ```

- Background e2e while a review runs is a sanctioned combination
  (validated in PR #515) — the suites write only untracked paths
  (`tests/e2e/cache/`, `tests/e2e/dumps/`) while reviewers read
  tracked files, and e2e debt owed by a wave discharges inside the
  wave's wall-clock. The fan-out mechanics — sabotage windows and
  when the suites may start — are agent-session rules and live in
  agent/gates.md (the e2e suite as a same-class tree reader).

- A red e2e lane that fails in a **build step** (`[N/M] RUN` while the
  Docker image builds, before any repo content executes) is an upstream
  transient until proven otherwise: the git-core PPA has failed image
  builds with Launchpad's `GPGKeyTemporarilyNotFoundError` from
  `add-apt-repository -y ppa:git-core/ppa` — the verified instance —
  and apt `Err:`/hash-sum classes are the same signature family
  (issue #534 §1's list) (PR #531: a red `e2e-2x-git-latest` lane on
  a comment-only push; the job re-run went green with near-identical
  runtime). Re-run the failed job — CI lanes and local `make e2e` runs
  alike. Suspect the diff only when the failure sits in a test step or
  reproduces across re-runs.

- Same-suite runs from **two worktrees of one workspace** are hermetic at
  the container-name level (issue #366): every runner suffixes the
  container-name base with a slug of the checkout's absolute path
  (`opencode-e2e-test-…-repo-kasantra`), so concurrent worktree runs each
  own their container — the second start no longer `rm -f`s the first
  run's container mid-suite. Image tags stay shared on purpose (a retag
  never affects a running container — only the other run's next container
  start or image probe could see a divergent worktree's build): the layer
  cache and the ddev golden image keep their cross-worktree value. An
  exported `E2E_CONTAINER` now really overrides the base name (it composes
  with the suffix). Two concurrent runs **inside the same checkout** still
  derive the same name — serialize them; a leftover from a deleted
  worktree keeps its suffixed name, so remove it manually
  (`docker rm -f <suffixed-name>`) — a run only cleans its own worktree's
  leftover.
- Executable bits live in the **git index** (issue #123): commit anything
  executed by path with `git update-index --chmod=+x <path>` — a new test
  under `tests/unit/`, a new `bin/` command, or a new `scripts/` helper
  is enforced automatically by `tests/unit/test-workflows.sh`
  (755 <=> executed by path, 644 <=> sourced lib / interpreter call /
  data). Workflows carry no `chmod +x` lines; `actions/checkout`
  preserves the tracked modes.
- Besides PRs and `master` pushes, CI runs a **daily scheduled** burn-in
  on `master` (05:07–05:27 UTC staggered; issue #78 ran it weekly until
  2026-10-23): the e2e suites install the *latest* opencode/ddev
  releases at runtime, so the schedule catches environment drift on a
  "green" master even when nothing was pushed. Scheduled runs use their
  own concurrency group — they never cancel push/PR runs, and a red
  scheduled run blocks the next release by design.
- One gate is **CI-only** on purpose: the `tui/*.tsx` parse gate
  (`tests/tsx-syntax-gate.sh`, issue #114). It needs node + typescript,
  which are not contributor-host requirements, so it never runs in
  `make test`. Its typescript install is supply-chain-hardened: the
  version is pinned exactly in `tests/fixtures/tsx-gate/package.json`
  and installed with `npm ci --ignore-scripts` from the committed
  lockfile — npm verifies the tarball's integrity hash, and package
  lifecycle hooks (pre/postinstall) never execute. (A tripwire package
  such as `@lavamoat/preinstall-always-fail` is only needed when a
  project must run *legitimate* postinstall scripts.) The wiring — run
  step, pin/lockfile sync — is guarded by
  `tests/unit/test-workflows.sh`, so the gate cannot be
  silently dropped or weakened.

## Testing a branch on a real machine

CI covers the unit and e2e suites, but some changes deserve a real install.
Stream `install.sh` from any branch — `KIT_BRANCH` makes the installer
self-fetch its sibling files from the same branch:

```bash
curl -fsSL https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit/refs/heads/<branch>/files/install.sh \
  | sudo env KIT_BRANCH=<branch> bash
```

Example (replace `<branch>` with your feature branch):

```bash
curl -fsSL https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit/refs/heads/<branch>/files/install.sh \
  | sudo env KIT_BRANCH=<branch> bash
```

An installed kit updates from a branch the same way (stream `update.sh`
instead of re-installing — your `projects.conf` and deny list survive):

```bash
curl -fsSL https://raw.githubusercontent.com/steffenmaechtel/opencode-permissions-kit/refs/heads/feature/simplify-script-calls/files/opencode-permissions-kit-lib/management/update.sh \
  | sudo env KIT_BRANCH=feature/simplify-script-calls bash
```

Switching back to a channel later is the same call with `stable` (or
`master`) as `KIT_BRANCH` — the switch re-stamps `KIT_CHANNEL` in
`install.conf`, so subsequent plain `opk update` runs stay there (see the
[update guide](docs/how-to/update.md#channels)).

(`make check-version` ensures `KIT_BRANCH` stays consistent for `master`.)
Use a throwaway WSL2/dev box for branch testing — this runs unreleased
development code, not the released `stable` channel (see the README
status note).

## Maintainer process

Releases, full project reviews, and the external review machines are
maintainer-only — their runbooks live in
[`internal/process/`](internal/process/): release handling with the
cheat sheet in
[release-handling.md](internal/process/release-handling.md), triggers,
gates and the external redundancy pass in
[review.md](internal/process/review.md). This page stays focused on what
a contributor needs (issue #236).

## Documentation

User-facing documentation lives in `docs/` and is organized by topic type
(concepts, how-to guides, reference — see `docs/README.md`):

- A PR that changes user-facing behavior updates the affected page **in the
  same PR**.
- One page = one topic type, with a first-line purpose statement.
- All shipped content (scripts, docs, messages) is in English.

Design records for larger decisions live in `internal/records/`, historical
security analyses in `internal/records/_archive/security/` — both are historical
records; where wording differs from the code, the code wins.

## Version

Do not bump `VERSION` unless the maintainer asks for a release.
