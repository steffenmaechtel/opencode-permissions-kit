# Security model

What the kit guarantees, what it deliberately does not, and which residual
gaps remain.

## The three hard guarantees

The kit's hard guarantees are UID-level — file permissions are opencode's own
**soft** layer (see below):

| Guarantee | Mechanism |
|---|---|
| Agent ≠ developer | wrapper execs `sudo -u opencode`; the developer's home is `750` and not group-shared |
| Containers ≠ root | rootless backend owned by `opencode` (per-user socket / daemonless podman) |
| No developer-RunAs | sudoers: `(opencode)` rules (kit binary, socket/cwd checks, ddev helper) + `(root)` heal rule |

Concretely:

- the agent's processes run as `opencode`, never as the developer — no
  credentials, SSH keys, or dotfiles in `/home/<developer>` are reachable,
- the agent-resources migration moves `~/.agents` whole but only
  `~/.claude/skills` — credentials such as `~/.claude/.credentials.json`
  never cross into the agent's home,
- containers run under the `opencode` host UID via a rootless backend —
  through the kit's backend the agent never reaches a root-equivalent
  docker socket (a developer-shell `DOCKER_HOST` export cannot arm it:
  the wrapper unsets both socket variables before every exec — the
  remaining sudoers keep passes only the kit's own resolved socket and
  the serve credential),
- no code path executes as the developer (no RunAs-developer sudoers rule).

## The soft permission layer (deliberate trade-off)

File denies (`.env`, keys, `settings.php`, …) live in `opencode.jsonc` and
gate **opencode's own read/edit tools** plus lexical bash tripwires. They are
the "ddev must work" decision:

> Processes spawned outside opencode's tools (ddev, its containers, `cat` in
> bash) can read every project file — including `settings.php`, which ddev's
> web container needs to boot.

| Guarantee | Mechanism |
|---|---|
| File denies (`.env`, keys, …) | `opencode.jsonc` soft rules — opencode's tools + bash tripwires |
| Developer ↔ agent file sharing | the `opencode` usergroup: setgid + default group ACLs + umask 002 |
| ddev runs as one user | the `ddev()` function + the sudoers helper exec ddev as `opencode` |

The baseline's blast radius is bounded at registration time: a project
root can never be a system path, a symlink, an existing non-directory,
the agent's own home, the kit's own surfaces in the developer home, or
the developer's whole home — the
whole home refused since the rc-file escalation
([#1210](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/1210)):
an agent-writable `.bashrc` executes planted lines as the developer on
the next login shell. Existing conf rows on the whole home are skipped
loud by the update/refresh/uninstall readers and the git-heal and
git-protection sweeps (including the heal the hooks spawn) instead of
re-baselined — the sweeps' arm keys the install.conf `DEFAULT_USER`
spelling and degrades inert when that key is missing or shape-invalid.
The readers keep judging the INVOKER-resolved home via their fallbacks
(sudo-user/home): with a damaged key and a non-developer invoker, a
row on the developer's home can slip both; restoring a resolvable conf
key restores the sweeps' screening.

One exception: **browser-opening commands** (`launch`, `mailpit`,
`phpmyadmin`, …) compute the URL as `opencode`, but the browser open runs as
the developer — it needs the Windows interop the agent must not have. See
[ddev integration](ddev-integration.md#browser-opening-commands).

A second, deliberate exception — **the `.git` heal** (issue
[#644](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/644),
wave #651): the sharing baseline above still shares `.git` wholesale (the
agent must be able to commit), but every baseline run *re-narrows the
execution-bearing metadata* OS-side, because the developer's git executes
from agent-writable surfaces there:

- `.git` itself (and the `worktrees` collections) get the sticky bit;
  `.git/config` and `.git/hooks` (and the `modules` containers with
  their gitdirs, and the worktree `commondir`/`gitdir` pointer files —
  top gitdir and submodule gitdirs alike) are pinned
  **developer-owned, no group write, no extended ACLs**. The project
  root and the `.git` ancestor directories deliberately carry **no**
  sticky bit (decision
  [#702](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/702),
  wave #703): the #655-era bits were removed again — measured on
  kit-managed hosts, their everyday costs (issues
  [#699](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/699),
  [#682](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/682),
  [#701](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/701),
  [#697](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/697))
  outweighed the wholesale-swap prevention, and a baseline run now
  strips any sticky it finds on those directories (migration —
  indiscriminate by necessity: the mechanism cannot tell a kit-era
  bit from an operator's, so an operator-set sticky on a scan root
  or `.git` ancestor goes with it at every baseline run). The strip
  covers registered roots and the ancestors of every `.git` found
  under them; one corner lingers — an ancestor stickied for a
  `.git` that has since been deleted is outside every current walk
  (strip those manually: `sudo chmod -t <dir>`). What that trade reopens
  — the wholesale `.git` / project-dir swap arms — is documented with
  the residuals below.
- Why that works: the sticky bit sits on the PARENT of whatever must
  not be replaced — renaming or unlinking an entry needs write on its
  parent directory, and a developer-owned entry in a sticky parent is
  untouchable for the agent. Git *reads* the config for plain
  commits/pushes but writes it through lock+rename — that rename dies
  on the sticky bit. Planted hooks, `core.fsmonitor`, `core.hooksPath`
  overrides, diff-driver registrations and repo-config
  `core.pager`/`core.editor` arms can no longer be placed or
  rewritten by the agent. The agent's commit/push workflow stays green
  on files the heal pinned; `index` and `HEAD` were deliberately left
  floating (the agent must stage and switch branches), which has its
  own cost — see the **git heal hooks** below.
- **The git heal hooks** (issue
  [#671](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/671),
  operand set widened in
  [#678](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/678)):
  git rewrites `.git/index` and `.git/HEAD` through lock+rename too, so
  their ownership floats with the last writer — and a sticky `.git`
  blocks the agent from renaming over a developer-owned entry ever
  again. The first developer checkout or pull after a merge therefore
  locks the agent's staging and branch operations (`git add`, `git
  switch`) out of the main checkout; a developer merge/pull/reset/rebase
  flips `ORIG_HEAD` the same way and kills the agent's merge and pull.
  The baseline cannot close that
  (every developer git operation re-flips the ownership, and lifecycle
  re-heals would only ping-pong). The closure is opt-in and
  maintainer-side: `opk git-heal on` points the developer's global
  `core.hooksPath` at the kit-owned hook directory
  (`git-heal/hooks/`), whose `post-merge`, `post-checkout`,
  `post-rewrite`, `post-index-change` and `post-commit` bodies re-pin
  the measured operand set —
  `index`/`HEAD`/`ORIG_HEAD`/`REBASE_HEAD`/`packed-refs`
  plus the conflict pseudo-refs, each only when it exists —
  to the agent user after every developer git operation, via a narrow
  root heal (`git-heal/heal-index-head`) behind a sudoers grant. The
  carrier set is measured, not assumed — and version-gated:
  `post-index-change` needs **git ≥ 2.31** (the hook type arrived
  there; the kit's tested floor is git 2.30, and on an older git the
  index-write family has no carrier at all — `opk git-heal on` warns
  below 2.31). On git ≥ 2.31, `post-index-change` fires on
  EVERY index write — mutating commands (`add`, `reset`, `read-tree`)
  and refreshing `git status` runs on a stale cache (IDE refreshes
  while the agent edits) alike — but not on a fresh-cache status that
  writes nothing, which is exactly the no-flip case; pull/merge
  (including fast-forward) rides `post-merge`, checkouts/switches ride
  `post-checkout` (there is no `post-reset` hook in git;
  `post-index-change` is that family's real carrier); the resolution
  `git add` fires `post-index-change` with the merge-state set
  present, and mid-rebase steps fire `post-checkout`/
  `post-index-change` with `REBASE_HEAD` present (`post-rewrite`
  also carries it, but only in a conflicted rebase concluded via
  `--continue` — the mid-rebase fires are the robust carrier). The
  lock-held commit forms (`-a`, a pathspec) fire `post-index-change`
  while git still holds `index.lock` — that heal lands on the old
  index — so `git commit` rides `post-commit`, the carrier that runs
  after its final index rename (issue
  [#1086](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/1086)).
  The global
  `core.hooksPath` doubles as defense in depth: repo hooks stop
  executing for the developer (the effect the `/dev/null` form in
  [secure git config](../how-to/secure-git-config.md) documents), and
  the kit's own hooks are the only ones left — root-owned, outside the
  agent's reach. See [the git heal hooks how-to](../how-to/git-heal-hooks.md).
- This is OS-level narrowing — the one place the kit deliberately steps
  out of the pure soft model, scoped to `.git` internals that ddev
  never touches. Workflow costs
  accepted with it: repo-scope `git config` and `git submodule add`
  fail for the agent (`submodule add` dies at the clone stage — the
  `modules` container accepts no agent writes; for `git config` the
  write IS the operation); a first `git push -u` and
  `git branch --set-upstream-to` fail at their tracking write while the
  push transfer itself completes (field-reported 2026-11-18, recorded
  in issue #644) — so agents push without `-u`
  (`git push origin <branch>`); agent-side `git gc` can
  hit the sticky bit on `packed-refs`; and a repo the agent cloned
  INTO a developer-owned project tree is healed to the root's owner —
  the agent loses repo-config writes in its own nested clone (work in
  the main checkout or an agent-owned root instead). A cost that is
  GONE again with #703: the agent once could not rename or delete
  developer-owned top-level entries (project-root sticky) — see the
  reopened-residual entries below for the flip side.
- What it does **not** close: the post-heal residual inventory —
  agent-controlled worktree gitdirs, agent-owned trees, the timing
  class between heal runs, content planted before the heal, the
  nuisance arms of the shared `.git`, and the pre-heal context with
  the one complete closure — lives in
  [Known residual gaps](#known-residual-gaps) below (documented with
  issue #652 after the heal was piloted).
- The heal survives `opk uninstall` where it matters: the revert walks
  never touch the sticky bit or the **uid** of developer-owned pinned
  entries (their *group* is reverted to the developer's login group by
  the gid-matched chown pass — protection unaffected either way: no
  group write in either group). On an agent-owned healed root the uid
  arm of the same walk flips the pinned entries to the developer — the
  desirable direction there. A healed `.git` keeps protecting the solo
  developer.

## Download integrity (SHA256SUMS)

The streamed installer and updater fetch every kit file from
`raw.githubusercontent.com`. Since issue #478 each fetched file is
verified against the repo's **`SHA256SUMS`** manifest (fetched from the
same ref) before it enters the staging tree: the digest must match
exactly, or the install/update aborts — nothing is deployed, temps are
cleaned, and the error names the file plus expected/actual digests. The
manifest itself is shape-gated line by line (an HTML error body never
becomes a "manifest"), and `opk update` additionally re-verifies the
whole staged tree before any deploy phase runs. That tree pass also
covers trees an older deployed updater fetched without verification —
for updaters that export their staging tree (vintage 0.0.40 and later).
Vintages 0.0.29–0.0.39 re-exec the new updater without the export
marker and are indistinguishable from a manifest-less checkout, so
their **first** update into the verified era deploys unverified; the
update after that verifies.

What this buys:

- **Corruption detection** — truncated transfers, a broken mirror, or a
  captive portal's HTML page masquerading as a 200 file body can no
  longer reach `/usr/local/lib` as root.

What it deliberately does **not** buy:

- **Origin-compromise protection.** The manifest rides the same origin
  and ref as the files: an attacker able to replace the files can
  replace the manifest too, with matching digests. Protecting against
  that requires signed manifests (a public key shipped independently of
  the streamed scripts) — a deliberate Phase 2 non-goal for now.

### The entry scripts themselves (verified install)

The manifest cannot cover the script you pipe into bash — it runs
before any verification code exists (the bootstrap gap). The stable
channel documents a verified-install variant for exactly that gap:
download `install.sh` as a file, check its sha256 — printed in the
README, in [Getting started](../getting-started.md#install) and on the
install page — then execute it. The install page's hash is rendered at
deploy time from the exact bytes the site serves; README and Getting
started carry the literal hash, rewritten only in the release PR
(`make release-sums`; `make release` refuses to cut from a stale
block).

What this adds over the manifest alone:

- **Entry-script corruption detection** — a captive portal, CDN fault
  or broken mirror serving garbage instead of `install.sh` fails the
  check as a clean named error instead of a cryptic bash syntax error
  (or worse, unverified execution).
- **Cross-channel visibility** — the README hash rides github.com
  while the checked bytes come from the Pages site; the two channels
  failing to agree is itself the tamper signal.

It inherits the manifest's honest limit: **no origin-compromise
protection** — README, Pages site and repository share the GitHub
account; an attacker with write access replaces both. Signed artifacts
remain the Phase 2 answer.

One local residual: the recipe checks and then runs a fixed
`/tmp/opk-install.sh`. On a sticky `/tmp` (the WSL2/Linux default) the
classic race is closed — a pre-planted file fails the download or is
truncated before the check, and a post-check swap needs control of a
file you own. On a shared host with a non-sticky `/tmp`, a co-located
user could swap the bytes between check and execution — use a
user-private download path there.

Operational notes:

- `KIT_SHA_VERIFY=0` disables the mechanism (break-glass for tag pins
  that predate the manifest and for odd mirrors; only the operator sets
  their own environment — an attacker on the wire cannot).
- A missing or unusable `sha256sum` binary aborts the fetch loudly —
  verification is never silently skipped on the fetch paths. The one
  documented carve-out: a checkout of a pre-manifest vintage (no
  `SHA256SUMS` in the tree) heals a missing file without verification
  and without a message — local trust, see the code comments in
  `management/update.sh`.
- Refs without a manifest (tags older than the mechanism) fail closed
  under new code with a named error. Streaming an *old* tag's own
  `install.sh` keeps working as before: that script predates the
  mechanism entirely.
- Maintainer side: the manifest is regenerated with `make sums` and
  committed; the unit suite's freshness pin reddens on a stale manifest
  and `make release` refuses to cut a release from one.
- Maintainer side, entry checksums (issue #492): README and Getting
  started carry the verified-install hash for the `stable` bytes. It is
  rewritten by `make release-sums` — **release PR only**: a mid-cycle
  regen would publish a hash for bytes `stable` does not serve yet
  (users' verification would fail falsely until the release). Mid-cycle
  waves touching `files/install.sh` owe nothing here; `make release`
  pre-flights the block's freshness and refuses a stale one.

## Known residual gaps

- **Bash-spawned reads** (`cat .env`) are only caught by the template's
  lexical ask-tripwires, never by the OS.
- **Git diff drivers render denied files:** `git diff *` and `git log *`
  are allowlisted, and the agent can write `.gitattributes` itself
  (`*.env diff=secret`). A planted `[diff "secret"] command = cat` driver
  then makes `git log -p` render denied file content, and the command
  text names no protected file, so no bash tripwire fires. The
  `.git/config`-planted arm is closed OS-side by the `.git` heal (above)
  — the agent can no longer write a local driver registration, whatever
  the git-config toggle says (a default install renders them active; `opk
  config git-config off` disables them — soft-only either way). The
  remaining arm is the agent's global gitconfig (kit-created
  for `safe.directory`, matched by no template rule): `git config
  --global diff.secret.command cat` hits no allow and no tripwire and
  persists across sessions for every repo — but it only affects the
  AGENT's own git runs, never the developer's.
- **Git execution in agent-controlled gitdirs (the `.git` heal's main
  residual):** the heal protects the developer's git in the shared
  main checkout; wherever the agent controls the gitdir, its
  protection is absent or moot:
  - an **agent-created worktree** keeps an agent-writable `.git`
    pointer *file* in its tree — delete+recreate repoints git at any
    gitdir the agent chooses, and the config and hooks there execute
    as whoever runs git in that worktree (the developer, if they cd
    into it; `opk git-heal on` bypasses those repo hooks for the
    developer via the global `core.hooksPath`, but the opt-in is off
    by default and the repointed gitdir's config arms stay armed).
    Rule: the developer works in the protected main checkout, not in
    agent worktrees (a worktree the developer sanctioned is the
    designed fallback while the git heal hooks are off).
  - an **agent-owned tree as a whole** (a root the agent created):
    the heal pins to the tree's owner — it buys nothing there.
  - **state created between heal runs:** the heal re-runs with the
    group baseline (install, `opk config projects add`, `opk config
    refresh`, `opk config handover`, `opk update --refresh`, and every
    stamp-invalidated plain `opk update`) — a worktree registration
    created after
    the last run keeps agent-owned `gitdir`/`commondir` pointer files
    until the next. The git heal hooks do not close this either:
    they re-pin only the measured operand set inside a validated
    gitdir; worktree registrations stay agent-manageable by design.
  - **content planted before the heal** survives metadata pinning (a
    planted hook keeps its exec bit and contents; the heal warns
    about non-sample entries in `hooks/` — removal stays a human
    decision), and a symlinked `modules` container is never followed
    (warned, not healed).

  What the heal closes repo-side can still be armed in the agent's
  own global gitconfig — scoped to the agent's own runs (the
  diff-driver bullet above). Issue
  [#653](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/653)
  tracks report-only detection (heal drift, planted hooks) for `opk
  status`/`opk doctor` and is closed: its first wave shipped alongside
  the #703 wholesale-swap row (owner `.git` vs owner project dir), its
  second closed the folded group/setgid blind spot and the remaining
  checks. Both commands
  report heal drift per gitdir — sticky bit missing, group
  access/setgid dropped (the healed gitdir is group-shared 3770),
  `config`/`hooks`
  not developer-owned or effectively writable (group or other write;
  on ACL-carrying entries the mode's group bits are the ACL mask, so
  every effective grant is visible — masked entries alone are the #836
  birth-net state, not drift), or
  a symlinked `config`/`hooks` entry — plus a `gitdir ACLs` row for
  the gitdir's default ACLs (the umask-independent birth net — issue
  #836; the migration heal arms it and every update re-applies it,
  #840, so presence is the designed norm and its absence warns: the
  net is off and entries born inside key on the raw terminal umask)
  — non-`.sample` entries in
  `.git/hooks` as a planted-hook warning, suspicious repo-scope
  config keys (`core.fsmonitor` class; the row names the keys, values
  never render), and the worktree arms: registration pointer files
  off the healed contract (developer-owned; classic trees also a
  sticky collection with no group write — the storage layout keeps
  the whole subtree group-writable by design, #779, except the
  `modules` subtrees outside git's worktree registration collections, pinned
  developer-owned with no group write since #906) and a swapped
  worktree `.git` pointer caught by the back-reference cross-check
  against the registration's `gitdir` file (a stale registration
  renders a prunable hint instead; a consistently rewritten
  registration pair can hide under EITHER layout — the registration
  dir keeps group write by design, the recreated file surfaces only
  through the owner row, which is gated on a readable developer name;
  the storage layout's registration trees staying group-writable,
  #779, is that trade's broad form — the `modules` subtrees outside
  them are pinned tight since #906; the STATUS drift enumeration
  mirrors that split and skips a pointer collapsed onto a free-ground
  common gitdir (#908 WO3 — a worktree created inside a submodule
  checkout that itself lives in an agent worktree sits where the pins
  deliberately never hold, so none of the status git-heal rows render
  for it: the pins' drift rows there are by-design noise, and the
  pin-independent content rows (planted hooks, suspicious repo keys,
  lockout, birth-net ACL) go silent with it — the designed trade,
  free ground being agent-writable by design; the doctor names its
  subject's rows as-is — pointed at such a checkout it still renders
  the never-sticky gitdir rows on every run, the subject-selected
  residual of the same disposition))
  (a missing `getfacl` degrades the ACL leg to one warn row; removal
  stays a human decision). A mode or owner probe that cannot run —
  the gitdir, the worktrees collection or a swap-check operand
  vanished between the listing (status) or the operand's own gate
  (doctor) and the probe, or an ancestor lost search permission —
  renders a counted `unknown — stat failed` row naming the cause
  instead of a silent clean.
- **Wholesale swap of `.git` or a whole project dir (W1/W2 — the
  #703 trade):** with the top-folder sticky bits removed (decision
  [#702](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/702)),
  the agent can again rename/unlink developer-owned TOP-LEVEL entries
  on the group-writable project root. The #644 execution impact
  returns with the stealth variants:
  - **W1 — stealth `.git` swap:** `cp -a .git .git.new`, edit the
    copy's `config`/`hooks` (agent-owned), `mv .git .git.old && mv
    .git.new .git`. The repo keeps working, so the developer's next
    `git status`/commit executes the planted hook or fsmonitor arm
    as the developer. The sticky never blocked the copy — only the
    final rename — and no pin inside `.git` survives the gitdir being
    swapped wholesale.
  - **W2 — project-dir swap at depth:** `mv <project> <project>.old &&
    mkdir <project>` (or the stealth copy variant) in a grouping dir
    — same class one level up.
  - **W3 — rename/unlink of developer-owned top-level entries** by
    the agent: marginal elevation only (the soft model already
    grants content overwrite via group write; git-tracked files are
    recoverable). Real loss surface: developer-owned *untracked*
    top-level files become silently deletable.
  Why the trade is still right: the sticky's documented costs were
  the dominant, everyday failure classes, each reproduced live
  (issues
  [#699](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/699),
  [#682](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/682),
  [#701](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/701),
  [#697](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/697)),
  while W1–W3 need a deliberately malicious agent. Compensating
  controls and dead ends:
  - **Detection (#703, shipped):** `opk status` and `opk doctor`
    flag `owner(.git) != owner(project dir)` per project. That
    catches the canonical W1 shape — the cp-a-copy-and-swap arm,
    where the swapped-in `.git` under a developer-owned project dir
    is owned by the swapper (a cross-project rename of a
    developer-owned `.git` evades the row: rename preserves
    ownership, owners stay equal). It does **not** catch the W2
    variants: the stealth project-dir swap leaves dir and `.git`
    both agent-owned (owners equal, row quiet), and the
    move-original variant keeps a developer-owned `.git` inside the
    renamed dir — for W2 the row is no control at all. Display-only,
    after the fact; run `opk status` regularly. (An agent-cloned
    repo under a developer-owned tree trips the same row — inspect,
    then trust.)
  - **The pointer layout (#704, shipped):** `opk git-protection on`
    converts each project's `.git` directory into a `chattr +i`-nailed
    pointer file into an external developer-owned sticky storage —
    W1's final rename and every wholesale variant die on the immutable
    inode flag, for both actors, on both `fs.protected_regular`
    settings (Phase A measured, issue
    [#704](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/704)).
    It closes the `.git` swap completely but not W2's project-dir
    swap at depth (the nailed entry protects only `.git` itself).
    The storage heal pins each entry's `modules` subtrees like the
    classic tree (issue
    [#906](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/906),
    closing the agent's repo-config/hook write surface on module
    gitdirs the classic pins already closed; modules on the worktree
    registration collections stay free — the #779 agent-worktree
    design). Opt-in like the heal
    hooks; `opk status` reports the layout in its
    `Git protection` section; measured friction and the walk-back:
    [the how-to](../how-to/git-protection.md).
  - **`fs.protected_regular` is irrelevant here:** it gates
    O_CREAT opens, never renames — no sysctl value mitigates W1–W3.
    The kit ships at the Ubuntu/WSL default (`=2`); the `=1`
    hotfix once briefed for #699 is obsolete and may be reverted
    (remove `/etc/sysctl.d/99-protected-regular.conf` if you wrote
    it — the kit never writes it).
  - **A global `core.hooksPath = /dev/null` does NOT defend W1:**
    repo config overrides the global — `core.hooksPath` is not
    protected config (established in issue #644). Do not "fix" it
    this way.
  - **The complete closure remains a separate agent-owned clone**
    with developer-side fetch+review — a workflow change, out of
    scope for the kit's shared-tree model.
- **Nuisance arms of the shared `.git` (DoS-grade, no code
  execution):** the heal keeps `.git` itself group-writable — the
  agent's git must keep creating lockfiles, objects and refs — and
  the sticky bit blocks replacing developer-owned entries, not
  creating new ones. So the agent can still plant a stale
  `config.lock` (every config write then fails with `File exists`
  until it is removed) and junk top-level entries in `.git` (git
  ignores unknown names). Both are trivially removed by the directory
  owner; neither executes anything.
- **Git execution — pre-heal context and the complete closure:** the
  soft layer alone never closed this. Its tripwires match command
  text, so `cd .git && mv config-evil config` renamed a planted
  config into place naming nothing protected — and live probes (issue
  [#644](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/644))
  showed agent-planted hooks executing as the developer uid (groups
  including `sudo` and `docker`, `~/.ssh` readable). The heal — the
  baseline plus the opt-in git heal hooks — closes the shared-tree
  arms OS-side at accepted workflow costs (repo-scope `git config`
  and `git submodule add` fail for the agent, the first `push -u`
  tracking-write cost, the gc/packed-refs nuance; listed with the
  heal above). The one *complete* closure remains a separate agent
  clone — a workflow change, the conclusion of the upstream
  ddev.com discussion referenced in issue #644.
- **Bind-mounted containers** read the mounted tree freely (they run as the
  opencode host UID).
- **Renamed copies** of secrets are invisible to the name-based
  [leak scan](../how-to/customize-deny-list.md).
- **Handover symlink swaps:** the root-run `.ddev` handover and the ddev
  settings-dir pairs re-test every path component immediately before
  acting, but the gates are not atomic — a swap in the short window
  between a gate and its recursive pair stays undetected.
- **Dev-owned flag write (accepted race):** the dev-owned flag write into
  `.ddev/config.yaml` screens for symlinks but is not atomic — dev-owned
  mode's flag-write TOCTOU stays accepted. Its ceiling depends on the
  caller: the opencode-uid path (`ddev-as-opencode`) caps the effect at
  opencode privilege, while the root-run scan (install/update/
  `opk config` handovers) performs the same write as root, where that
  cap does not apply (see [ddev integration](ddev-integration.md)).
- **rc-edit link gate (narrow residual):** the install/update shell-hook
  loops refuse a linked rc path before any root write — a symlink at
  `.bashrc`/`.zshrc`/`.profile` (dotfile-manager or planted) is skipped
  loud as user-managed structure, and the dev-home chain gate
  (`dev_home_sane`) refuses planted parents (issue #986, the #960 policy
  extended to the rc loops). What stays: the probe→edit windows are
  separate processes and not atomic — a link swapped in after the gate is
  edited at its target in place (`sed -i --follow-symlinks`) or appended
  through (`tee -a`; same accepted race class as the handover swaps
  above); there is no ownership check on
  the rc target, but the bytes root writes are kit-constant (fixed hook
  lines, line-anchored deletes, constant rewrite strings). The
  old-library walker-fallback window closed with the #1011
  adjudication: the update side's fallback stubs fail CLOSED now (the
  install.sh idiom — an unavailable gate skips the gated writes loudly,
  and a second `sudo opk update` run completes them with the real
  walker in place), while uninstall keeps its fail-open pass-through
  by design (removal must not be held hostage on exactly the
  broken/old installs that most need a clean way out; the leaf
  `[ -L ]` check still holds everywhere).
- **git-config backup gate (narrow residual):** the `opk config
  git-config` backup arm refuses a linked config leaf before the root
  read (the mkcert source gate's backup twin, #1167). What stays: the
  probe→copy window — the `sudo test -L`/`sudo test -f` pair sits one
  to two sudo spawns ahead of the staging cp, the same accepted race
  class as the rc-edit and handover gates above (a link swapped in
  after the probes redirects that one read); the standing-link
  disclosure the gate exists for is closed.
- **Gitconfig carrier reads (FIFO refusal, #1264):** the global-scope
  gitconfig reads refuse a standing non-regular carrier (a planted
  FIFO) before any open. The surfaces so far (history, not a roster —
  the next member extends the list): the four hookspath readers
  (uninstall `_un_gh_cfgread`, doctor, status, git-heal — rc 3, the
  ambiguous-carrier posture), the report gates (doctor/status unknown
  with a counted refusal row), the mutation legs (`git-heal on`/`off`
  refuse loud with nothing changed; the uninstall git-heal and
  safe.directory sections collect the carrier UPFRONT — before any git
  runs under the home — and skip everything: a sweep iterating the
  primary carrier first cannot guard its first unset against a FIFO at
  the other position, #1313 a A1), the install gitconfig backups and
  the install/update safe.directory ensures (a both-regular gate in
  front of the sudo leg), and the git-protection dev-git hop
  (`_gp_devgit` refuses the leg before its `env HOME=` hop; the
  empty-home hop-less degrade arm stays ungated — the carrier path is
  unresolvable there, the #1157 A11 trade). What stays: the same
  probe→open window as the gates above — a regular carrier swapped to
  a FIFO between the gate and the git open still reaches the open
  (hang-only, no steering, no escalation; the target user's own home,
  one spawn window); disposition markers at the sites name it (the
  `#1264 disposition:` idiom; the install backup gates carry their
  birth-wave `#1180 disposition:` labels). A symlink to a regular file
  passes and is read through (the accepted pre-existing shape); a
  symlink to a FIFO refuses.
- **Agent-home leaf reads (closed class, #1217):** three privileged
  reads classified or copied agent-home leaf content through a
  standing link with only a parent-chain gate (or none) in front: the
  uninstall agents-backup loop (`sudo test -d`/`ls -A`/`cp -a` over
  `.agents`/`.claude` — the backup landed the link target's tree under
  a promising success row), the step-8a agent-config classification
  and its re-render backup (a planted config leaf classified and
  copied the target's content), and the mkcert CA-leaf classification
  (whose silent trip skipped the whole provisioning block). All three
  leaf-gate before reading now (`sudo test -L` for the loop and its
  copy, a `[ -L ]`+`[ -e ]` pair on the config leaves in step-8a, the
  walker walk including the final component for the mkcert CA leaf)
  — a planted leaf link whose target exists skips the arm loud as
  user-managed, the #1167 family idiom; a dangling opencode.jsonc
  link still falls through to the step-8a fresh arm, whose
  staged_write mv replaces it (the config self-heal keeps working —
  pr-01301 a V1; with a regular opencode.json sitting beside it the
  chain keeps that file as user-authored instead — the pre-existing
  keep semantics, no link advantage). A dangling opencode.json link
  is left standing by the same arm (it installs jsonc beside it and
  the link suppresses nothing). The harm was contained
  throughout: both backup destinations are dev/root-owned (no
  agent-readable landing), wrong-content integrity only.
- **TMPDIR-rooted scratch re-open windows:** the root-run passes stage
  their work in `${TMPDIR:-/tmp}` and re-open staged files by name —
  the fs-baseline worker and uninstall's chown revert re-read their
  operand streams, the sudoers deploy installs a staged copy of the
  file visudo validated a moment earlier, and a streamed install later
  sources its whole verified fetch tree as the script directory. Under
  the defaults (sticky `/tmp`, `0600` temps, sudo `env_reset` — the
  sudoers template keeps no `TMPDIR`) those windows are benign; arming
  them takes an operator who points `TMPDIR` into an agent-writable,
  non-sticky directory before running the kit (`sudo -E`, `sudo env
  TMPDIR=…`). Uninstall's revert is the sharp edge: it runs as the
  developer with an inner `sudo`, so a dev-shell `TMPDIR` inside a
  group-writable project tree arms that site without `sudo -E`.
- The kit protects **locations, not information flows** — once content
  leaves the project roots, no scan recaptures it.
- **mkcert CA key in the agent's home (deliberate):** ddev signs its
  `*.ddev.site` certificates on the host, as the user running ddev — and
  that user is `opencode`. Install copies the CA (including the private
  key, mode `0600`) into `/home/opencode/.local/share/mkcert`; without a
  readable key ddev silently degrades to HTTP-only URLs. The reuse source
  is link-gated like every other privileged operand: a planted link in the
  chain to the developer's CAROOT skips the reuse, so the agent cannot
  steer the root copy at a file of its choice. Residual risk: the
  agent user can mint leaf certificates your browsers trust (a TLS-MITM
  capability). The keyless alternative is ddev's `.ddev/custom_certs/`
  flow, at the cost of per-project manual provisioning.
- **Supply chain (trust assumption):** install and update stream kit files
  and the opencode binary over HTTPS. Kit files carry SHA256SUMS
  integrity verification ([above](#download-integrity-sha256sums)) —
  corruption detection, not origin-compromise protection. The opencode
  binary is still verified only by a liveness check (`opencode --version`
  runs, not an integrity check), and rootless backend provisioning runs
  get.docker.com as root. Installing means trusting GitHub, the opencode
  releases, the npm registry and `opencode.ai/v2/install` (2.x binary
  resolution and the optional root-run installer fallback), and
  get.docker.com at install time. The `KIT_BASE_URL` env
  override replaces the fetch target entirely — treat the install
  environment as trusted.
- **OpenChamber serve password in the agent env:** when the serve feature is
  configured, `OPENCODE_SERVER_PASSWORD` (and username) survive sudo's
  `env_reset` into the agent's environment (the keep is command-scoped to
  the wrapper's exec target, #679 — the credential no longer rides along
  into unrelated sudo invocations on the host). Not a privilege
  escalation — but pick a strong password.
- **Agent-authored container opt-in:** the per-project container-tools
  opt-in is designed as project-owner consent, but the wrapper's probe
  cannot tell an owner-written `./opencode.jsonc` from one the agent
  wrote itself (the template's edit rules allow `*`): a
  `"docker *": "allow"` entry the agent writes flips the probe to
  "enabled by this project" without any prompt — only a note prints.
  The probe reads the merged final config, so the opencode user's
  global `~/.config/opencode/opencode.json[c]` arms the same opt-in —
  that file is agent-replaceable (kit-installed, user-authored or
  agent-written — the probe cannot tell), so owner consent cannot be
  verified at probe time.
  Bounded by the rootless, agent-UID backend: the opt-in changes which
  tools run, not whose privileges they run with.
- **Checkout-first `opk` runs checkout code as root:** `opk` resolves its
  library relative to its own path, so an `opk` (or management script)
  invoked from a checkout executes that checkout's code — with root
  privileges via internal sudo for the elevating subcommands (`opk
  config`, `opk update` run `exec sudo sh` when the caller is not
  root) or a leading `sudo` for direct script calls, while `opk
  status`, `opk doctor` and unsudoed direct calls stay the invoking
  uid (still checkout code). On kit-managed machines the checkout is
  agent-group-writable, so an agent session could have planted
  content in `files/`. Deliberate design ("checkout-first by
  construction" — the developer's own sudo password is the gate where
  root is involved); see the repository's CONTRIBUTING.md for the
  contributor-side warning.

## WSL2: the /mnt/c exposure

`C:` is mounted with the Windows session token — NTFS ACLs do not
distinguish WSL users, so with the default world-readable mount **every WSL
user (including the agent's) can read the whole Windows profile** (`.ssh/`,
`NTUSER.DAT`, browser data). The kit's UID separation only covers the Linux
side.

The kit reports the exposure in `opk status` and warns on every `opencode`
start until it is fixed. Manual fix via `/etc/wsl.conf` (the kit never edits
that file itself):

```ini
[automount]
enabled = true
options = "uid=1000,gid=1000,dmask=027,fmask=037"
```

Replace `uid`/`gid` with your default WSL user's values (check with
`id -u` / `id -g`): the goal is that the agent user ends up as "other", with
no bits.

> **After editing, restart WSL completely:** run `wsl --shutdown` from
> Windows, then reopen your WSL terminal — the mount options only take
> effect on a fresh WSL start.

## WSL2: the browser bridge

Device logins (`opencode console login` on 1.x, `opencode auth login` on 2.x)
open their verification URL through powershell.exe — which the `opencode`
user may not execute on a restricted mount. The kit keeps the login alive
without granting the agent anything:

- `sudo opk wsl-add-opencode-1-fix` — the only kit command that ever writes
  `/etc/wsl.conf` — places a kit-managed comment block at the top of the
  file. Its carrier line (a `#` comment) wins the bundled `open` package's
  scan, so the powershell lookup resolves into the kit library. Takes effect
  immediately; WSL itself only ever sees comments.
- There, `powershell.exe` is a harmless stand-in (`bin/browser-bridge`): it
  forwards to the real powershell.exe whenever the caller may execute it
  (you — the browser opens exactly as before) and exits 0 otherwise (the
  agent — the login keeps polling; open the printed URL in any browser).

Newer opencode versions (1.x ≥ 1.18.33, 2.x ≥ 2.0.18) bundle an opener that
access-checks powershell and falls back to `xdg-open` — no bridge needed.
Because WSL distros ship no `xdg-open` by default, the kit deploys a fallback
shim at `/usr/local/bin/xdg-open` (only while no real one exists;
`sudo apt install xdg-utils` works too) and only while the installed
opencode still needs it — opencode ≥ 2.0.32 opens without one itself, so
on current 2.x the kit withholds the shim (1.x never got the upstream fix
and always keeps it).

`opk status` reports the bridge and shim states. The shim row mirrors the
deploy gate's chain outcome by outcome: kit shim present and intact —
green "deployed"; kit shim present but dangling (library copy missing) —
red "broken"; a real `xdg-open` on PATH — green "not needed"; a proven
opencode 2.x ≥ 2.0.32 without either — green "not needed"; the serving
range (1.x and 2.x < 2.0.32) without either, or any unprovable state
(unknown version, missing gate library) — red. Within that red the
missing-shim crash itself starts at 1.18.33/2.0.18 (the open@11
fallback); older openers have no fallback path. The wrapper warns on
every start while the carrier is missing. A bridge row whose carrier
probe never loaded — the verdict's kit library missing, outdated or
unreadable, or skipped by the source gate — degrades to a counted
"not checked" row pointing at `sudo opk update` instead of claiming a
missing wsl.conf carrier, unless the opencode version is proven safe
(1.x ≥ 1.18.33, 2.x ≥ 2.0.18): that version keeps its green "not
needed" verdict with or without the stand-in, while a version that is
not proven safe keeps the red "missing" verdict when the stand-in is
gone.
`OPK_BROWSER_BRIDGE_DEBUG=1`
before a direct invocation traces the decision. Uninstall asks before
removing the block (`--yes` assumes yes) and always removes the
stand-in tree and the shim symlink.

## Other root-equivalent surfaces (audit)

Docker is not the only tool whose daemon socket means root. `opk status`
ships a **report-only audit** ("Root-equivalent access" section) that checks
these surfaces for agent reachability — the kit never changes them; removing
access is an admin decision:

| Surface | Why it matters | Default on WSL2 |
|---|---|---|
| Rootful docker socket (`/var/run/docker.sock`) / `docker` group | full root, classic escape | common on dev hosts |
| Docker/Rancher Desktop sockets under `/mnt/wsl` | root-equivalent, world-usable | present when integration is on |
| `containerd` socket | full root | root-only by default |
| LXD/LXC, libvirt (`lxd`, `libvirt` groups + sockets) | full root (host VMs/mounts) | not installed by default |
| `sudo`/`admin`/`wheel`/`disk`/`snap` groups for the agent user | full root | never granted by the kit |
| `wireshark`/`adm`/`systemd-journal` groups | not root, but can leak credentials | not granted by the kit |
| Windows interop (executing `.exe` via `/mnt/c`) | runs code as Windows user | blocked via the `/mnt/c` restriction |

Deliberately **not** flagged: `snapd`'s socket (gated by peer credentials)
and `newuidmap`/`newgidmap` (setuid, but bounded to `/etc/subuid` ranges —
required by the rootless backends). The audit is stat math only — no
privileged probes. A listed socket the audit cannot even stat because a
parent directory is restricted to another group (e.g. LXD hosts keeping
`/var/lib/lxd` to the `lxd` group) renders an `unknown` row and counts
into the `incomplete` result — the restricted-parent shape is never a
silent skip. Other unstatable shapes (a parent path that is a file, a
symlink loop) stay silent skips. Override the socket list with
`ROOT_EQUIV_SOCKS="…"`.
