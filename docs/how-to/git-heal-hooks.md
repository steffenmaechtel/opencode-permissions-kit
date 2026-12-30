# Keep the agent's git workflow green (git heal hooks)

Enable the heal hooks that stop developer git operations from locking
the agent out of the shared main checkout.

## The problem this solves

The [`.git` heal](../concepts/security-model.md) pins `.git/config` and
`.git/hooks` developer-owned under a sticky `.git` — but the agent's
workflow metadata must stay writable by both sides, and git rewrites
those files through lock+rename: whichever user last ran a rewriting git
operation owns them. After a developer checkout, pull or `commit -a`,
`.git/index` and `.git/HEAD` are developer-owned, and the sticky bit then
blocks the agent from ever writing them again — `git add` dies with `fatal:
unable to write new index file`, `git switch` with `error: couldn't set
'HEAD'` — and after a developer merge/pull/reset/rebase `.git/ORIG_HEAD` is
developer-owned too, killing the agent's merge and pull with
`fatal: update_ref failed for ref 'ORIG_HEAD'` (issue
[#671](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/671),
widened in
[#678](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/678);
the `commit -a` form is issue
[#1086](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/1086)).
The lockout persists until someone with root re-owns the files.

## The fix: heal hooks on the developer side

```bash
sudo opk git-heal on
```

This is opt-in and idempotent; install and update never activate it.
`on` does three things:

1. Re-renders the sudoers file (the narrow root-heal grant ships in the
   kit's sudoers template — this also closes the gap on a kit installed
   before #671).
2. Sets **your** global `core.hooksPath` to the kit-owned hook
   directory (`/usr/local/lib/opencode-permissions-kit/git-heal/hooks`).
   Side effect, deliberate: repository hooks stop executing for your
   user everywhere — the same protective effect as the
   `core.hooksPath /dev/null` form documented in
   [secure git config](secure-git-config.md), plus the heal. Project
   hook tooling (husky, pre-commit) stops working for you; on a kit
   machine that trade is usually right.
3. Heals every kit-managed main checkout once, immediately. The
   sweep enumerates both `.git` shapes under the configured roots:
   classic directories and pointer files (`gitdir: …`, the
   [pointer layout](git-protection.md)) — a pointer resolves to the
   storage gitdir its operands live in, a linked worktree's pointer
   to its common gitdir (the same target the hooks resolve), and a
   relative (submodule-form) pointer is skipped with a note:
   `.git/modules` is developer-pinned by the baseline and never
   healed. A resolved target is only accepted when it sits under the
   git-protection storage root or is itself a `.git`-named directory —
   the two classes the kit deploys; anything else (a foreign
   `--separate-git-dir` layout, or a pointer planted to nominate an
   arbitrary repository for the root heal) is skipped with a note.
   `opk git-heal status` scans the same universe for its
   lockout rows, and so do the `opk status` git-heal section and
   `opk doctor`'s per-project row — they resolve pointer checkouts
   through the same gate and name the resolved storage paths
   (issue
   [#777](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/777)).

From then on five identical hooks — `post-merge`, `post-checkout`,
`post-rewrite`, `post-index-change`, `post-commit` — run after your git
operations in every repository your user touches, and for kit-managed
roots they re-pin the measured operand set to the agent user via the
root heal, and repair the `refs/heads` birth net (below). Outside
kit-managed roots they are silent no-ops (no sudo call, no
output). They never fail your git operation: if the heal cannot run
(sudo unavailable), you get one stderr line and the operation completes.

The carrier set is measured, not assumed — and version-gated:
`post-index-change` needs **git ≥ 2.31** (the hook type arrived
there; the kit's tested floor is git 2.30). On an older git the hook
name is simply unknown, so the index-write family has no carrier at
all there and the miss is silent — `opk git-heal on` warns when it
detects a git below 2.31. On git ≥ 2.31, `post-index-change` fires
on every index write — mutating commands (`add`, `reset`,
`read-tree`) and refreshing `git status` runs on a stale cache (IDE
refreshes while the agent edits) alike — but not on a fresh-cache
status that writes nothing, which is exactly the case where nothing
flipped. Pull/merge (including fast-forward) rides `post-merge`;
checkouts and switches ride `post-checkout`. There is no
`post-reset` hook in git; `post-index-change` covers that whole
family. The #678 measurement
added the conflict-state carriers: the resolution `git add` fires
`post-index-change` with the merge-state set present
(`MERGE_HEAD`/`MERGE_MSG`/`MERGE_MODE`/`AUTO_MERGE`; the per-operation
`CHERRY_PICK_HEAD`/`REVERT_HEAD` ride their own operations' adds),
and mid-rebase steps fire `post-checkout`/`post-index-change` with
`REBASE_HEAD` present. (`post-rewrite` also carries `REBASE_HEAD`,
but only in a conflicted rebase concluded via `--continue` — an
interactive clean rewrite deletes it first, so the mid-rebase fires
are the robust carrier.)

`git commit` rides `post-commit`. Its lock-held forms — `-a`, `--include`,
`--only`, a pathspec — write `index.lock` and fire `post-index-change`
while the lock is still held: that heal lands on the *old* index, and
git renames the lock over `index` only at the very end of the commit.
`post-commit` runs after that rename — in these forms it is the only
hook that does unless the commit amends (an amend fires `post-rewrite`
too) — so the final index is re-pinned (issue
[#1086](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/1086)).
A plain `git commit` after `git add` was never affected: when it
rewrites the index at all, the rename happens before
`post-index-change` fires — and `commit --amend` was already carried
by `post-rewrite`. A following `git push` changes nothing either way:
it writes no index and runs none of these hooks.

## Turn it off, inspect it

```bash
sudo opk git-heal off      # unsets core.hooksPath — only if it holds
                           # the kit's value; a foreign value is never
                           # touched
sudo opk git-heal status   # state, kit pieces, per-root lockout risks
```

A carrier file defining `core.hooksPath` MORE THAN ONCE (hand-edited
duplicate lines) has no single current value, so `on` and `off` refuse
loud instead of ranking the carriers — inspect each file with
`git config -f <file> --get-all core.hooksPath` and clear the duplicate
lines yourself; `opk uninstall` reports the same shape as a loud WARN
and leaves those carriers untouched.

`opk status` reports the same state as a `Git heal hooks` section, and
`opk doctor` shows a per-project `git-heal` row classifying the current
lockout risk; both also carry the #653 heal-drift, repo-config-key,
planted-hook and worktree integrity rows ([the security
model](../concepts/security-model.md)
describes them). `opk uninstall` unsets the kit-owned `core.hooksPath`
of the configured developer (install.conf `DEFAULT_USER`) before
removing the library — a dangling path would not fail your git, but it
silently bypasses your repos' own hooks (git uses `core.hooksPath`
instead of each repo's `.git/hooks`).

Who can read that state: `opk status` resolves the heal row from the
DEVELOPER's global gitconfig — the configured developer's home
(install.conf `DEFAULT_USER`), never the invoking user's — and
whether a given run can read it is the invoking user's permission on
that home, a host property. On the kit's own host the developer's
home is closed to the agent user (drwxr-x---), so the agent's run
degrades the row to `unknown` — the row names two causes, an
unreadable developer gitconfig and a multi-valued `core.hooksPath`
carrier, and prints its inspection hint beside them — and `opk
git-heal status` is sudo-gated on top of it (measured 2026-12-20 on
the kit's own host: the agent's `opk status` row reads unknown, its
`opk git-heal status` dies at the sudo password prompt). A
world-readable developer home resolves the row for the agent too —
the state is still not the agent's to act on: `opk git-heal on` and
`off` are sudo-gated, and the agent host notes' `opk status` first
stop was removed for exactly that (PR #1087: slow on large hosts,
and the agent's run reports a state it cannot act on). An agent
session treats the state as the developer's to read: the actionable
signal is an actual git failure ([the problem this
solves](#the-problem-this-solves) names the messages), never an
unverifiable heal state.

## What the root heal may and may not do

The heal script runs as root (the sudoers grant names exactly this one
path) but is narrow by construction: it only accepts a gitdir under a
kit-managed project root (`projects.conf`), re-validates every conf
line reader-side (a hand-edited system path, scratch prefix or agent
home never authorizes a heal), re-checks the real path
after symlink resolution, verifies the gitdir shape (a worktree
registration is rejected), skips symlinked and hardlinked operands, and
changes nothing but the ownership of the measured operand set —
`index`, `HEAD`, `ORIG_HEAD`, `REBASE_HEAD`, `packed-refs` and the
conflict pseudo-refs (`MERGE_HEAD`, `MERGE_MSG`, `MERGE_MODE`,
`AUTO_MERGE`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`), each only when it
exists. Every heal attempt appends one audit line to
`/usr/local/lib/opencode-permissions-kit/git-heal/heal.log` — a
`healed <operand>` row on success, a `chown-failed <operand>` row when
that operand's chown failed (#820 G6) — so a full heal of a
conflict-state repository writes up to eleven.

The same heal carries the **ref-dir birth net** (#840): the
`refs/heads/**` *directories* — not the ref files — get group-write
repaired (`chmod g+rwxs`) and the default-ACL template re-armed
(`setfacl -d -m g:<group>:rwx`, a per-directory umask override), each
only where the state is missing, so a steady-state repository writes
no rows. The class it closes: a slash branch you lay in a umask-022
terminal (a VS Code integrated terminal) is born `2755` — setgid, no
group write — and the agent cannot commit to it until the next
`sudo opk update`; the birth net makes every entry born inside the
gitdir group-accessible regardless of the creating shell's umask, and
the hook firing right after the creating operation closes the gap
immediately. On a **pinned storage module gitdir**
(`<storage>/<repo>.git/modules/<sub>`) the group-write repair is
scoped off: the storage heal's modules pins hold every directory
there developer-owned with no group write by design (`1755`
requested; GNU lands `3755` — setgid preserved), and a
birth-net repair would loosen it until the next update re-pins — a
permanent flip-flop. Classic module gitdirs keep the repair: the
classic heal pins a module container's direct children only, so a
classic module gitdir's `refs/heads` tree is group-writable by the
update's own design and the birth net is load-bearing there. The
default-ACL leg keeps running on module gitdirs (the modules pins
strip no ACLs in the subtree except the `config`/`hooks` pairs),
while a module gitdir that sits on free ground — at any nesting
depth (`<gitdir>/worktrees/<id>/modules/<sub>` and the doubly-nested
`<...>/modules/S/worktrees/w2/modules/T` form git produces) — keeps
the full birth net: the pins deliberately never hold there and the
agent writes there. Its repair rows ride the same log —
`healed refdir <path>`, `armed refdir <path>`, `refdir-failed <path>`
(paths relative to the gitdir) — and `refdir-failed` names an act the
heal could not complete (an unreachable group, ACL-less filesystem).

Deliberately NOT healed (measured in #678, not assumed):
`FETCH_HEAD` and `COMMIT_EDITMSG` are written in place and never flip
ownership; reflogs under `logs/` append into a non-sticky directory;
loose ref *files* keep floating with their writer — only the
`refs/heads` *directories* carry the birth-net leg above, while
`refs/remotes` and `refs/tags` directories stay the documented
residual (same birth mechanics, not the measured lockout scope);
`.git/config` stays
developer-owned as the deliberate #651 pin; and the `rebase-merge/` /
`rebase-apply/` directories are left alone — the agent can always
empty them, only their final `rmdir` needs the sticky `.git`, so an
aborted rebase can leave an empty directory behind (cosmetic litter,
removable by the developer with a plain `rmdir`).

Two timing residuals of the widened set, both bounded by "the next
developer git operation": a conflict state your developer abandons
without staging a resolution is only healed when the next
index-writing developer operation fires a hook (a mere refreshing
`git status` qualifies), and a `packed-refs` flip heals on the same
cadence — agent `gc` in between exits rc 0 with a pack-refs failure
on stderr and no packing done (the exit status stays silent about
the no-pack; no lockout).

## Limits

- Worktrees the agent created are unaffected (their gitdirs stay
  agent-manageable by heal design) — worktree use stays optional, not
  required, and the option is the developer's to grant (the ask-first
  rule in the [host notes](agent-host-notes.md)).
- The heal re-pins ownership only; it does not touch file contents.
- If you share the machine with more than one developer user, each who
  wants the protection runs `opk git-heal on` for their own global
  gitconfig.
- The `opk git-heal on` sweep and the `status` lockout scan enumerate
  two `.git` shapes only: the classic directory and the pointer file.
  A hand-made symlinked `.git` (`ln -s`) is outside that enumeration
  universe — the sweep passes over it and the rows render nothing
  (#996, recorded boundary). Self-limiting: the hooks fire on the
  first developer git operation either way and the heal's own gates
  resolve the linked gitdir, so the layout carries no lockout risk —
  only the immediate-heal sweep and the report rows stay blind to it.
- `projects.conf` roots are stored as physical paths (the kit's writers
  resolve them like `pwd -P`), so a checkout reached through a symlinked
  parent — `/vol/www/x` with `/vol/www` a link to `/var/www` — matches
  the hooks' fast path. The hook canonicalizes its gitdir only when git
  reports it relative: a worktree entered through the linked spelling
  reports an absolute gitdir and can still miss. A hand-edited logical
  root line is the other recorded residual: the fast path misses it
  silently, the on-sweep heal refuses after its realpath re-check, and
  the status rows mislabel the resulting lockouts as transient —
  register roots through the kit's writers (`projects add`, the
  installer), which store the physical spelling (issue #1168).

## The git-protection companion (#704)

The same hooks carry the adopt hint for the
[pointer layout](git-protection.md): a kit-managed tree whose `.git`
is still a classic directory gets a two-line hint (`run: sudo opk
git-protection adopt <toplevel>`) on checkout — echo only, never
blocking, self-silencing once adopted or declined. The toplevel path
in that command is paste-safe: a path that is not plain (a space, a
shell metacharacter) is single-quoted with `'\''` escaping — paste
the line exactly as printed (#766). A toplevel carrying a control
character gets no command at all, just the rename hint (no quoting
makes such a byte safe on a pasted line).
And when a project
HAS been adopted, its common gitdir lives in the external storage,
outside every `projects.conf` root — the hooks' fast path accepts
gitdirs under the configured storage by plain prefix match (the root
heal's allowlist then re-validates that value through the same reader
gate as conf roots before authorizing anything), so the heal keeps
working unchanged after adoption. The `opk git-heal on` sweep and the
`status` lockout scan reach adopted checkouts the same way: their
`.git` pointer files resolve to the storage gitdirs, and the rows and
audit lines name those resolved paths (issue
[#777](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/777)
— before, both sweeps matched only directory-shaped `.git` and were
blind on a fully adopted host).
