# Manage project directories

Add, list, and remove the directories the agent may work in.

Project roots are stored in `/etc/opencode-permissions-kit/projects.conf`
(one absolute path per line; lines starting with `#` are comments). The
wrapper only allows opencode to start inside one of these directories or
their subdirectories.

## Add a project root

Register the **root that holds your projects** — not each project on its
own. One line covers every checkout below it, at any depth:

```bash
opk config projects add /var/www/vhosts
```

This root line is the standard setup and matches the installer's
project-directory question: every directory below the root — present and
future — is agent-workable, so a project cloned next month needs no extra
step. Adding a root applies the **group baseline** (group `opencode`,
setgid, default ACLs `g:opencode:rwx`) in one step, and the baseline's
inheritance covers content created later below the root.

Listing individual projects instead is the deliberate exception — for
trees where you do not want the agent workable everywhere below one root:

```bash
opk config projects add /var/www/vhosts/project-a /var/www/vhosts/project-b
```

Multiple paths at once are fine, and `~` works. System paths (`/`, `/usr`,
`/home`, `/tmp`, …) are rejected — use a dedicated folder like
`/var/www/vhosts` or `~/dev`.

A project root must be a **real directory** — a path that is itself a
symlink is refused (`projects add`, `handover`, `refresh`, `opk update`,
and the uninstaller all skip it with a warning). The baseline would
silently do nothing on a link while reporting success, so register the
link's target directory instead:

```bash
opk config projects add /var/www/vhosts/new-project   # a real directory, not a link
readlink -f /var/www/vhosts/my-link                   # resolve a link to its target first
```

Registering through a **symlinked parent** is fine: the kit stores the
physical target path in `projects.conf` (resolved like `pwd -P`), so the
git-heal hooks and the heal match the root for checkouts started from
either spelling (a worktree entered through the linked spelling can
still miss — see the [git-heal hooks](git-heal-hooks.md) Limits).
Output rows may name the stored spelling rather than the one you typed,
and `projects remove` matches both spellings.

The same refusal covers a path that exists but is **not a directory**
(a file — for example a dotfile in your home): the baseline would hand
the agent group-write over that one file. A path that does not exist
yet is skipped as well — `projects add` warns
`skip … (not a directory)` and registers nothing, so create the
directory first, then register it.

Glob characters (`*`, `?`, `[`) that reach the kit inside a path argument
are refused outright (`projects add`, `projects remove`, `config
handover`) — the kit's own word-splitting would expand them against its
working directory before validation runs, and `projects add` could
register a different path than the one you typed. The refusal cannot see
tokens your own shell already expanded before `opk` started: an unquoted
`x/proj?` arrives at `opk` as whatever it matched. Quote paths (and keep
metacharacters out of them) so what you type is what arrives.

The kit's **own surfaces in your home are never project roots** —
`~/.opencode` (the binary the installer picks up from there — the
source gates refuse an agent-rewritable pickup, and the blacklist
keeps the kit's own pickup surface out of the shared tree entirely),
`~/.config/opencode`, `~/.config/openchamber` and
`~/.ddev` (including everything below them) are refused at
registration, and `opk update`, `opk config refresh` and the
uninstaller skip such lines in an existing conf. Registering one would
give the agent group-write over paths the kit itself trusts. Normal
home subdirectories (`~/dev` and friends) stay supported.

Roots below your home directory (like `~/dev`) work too: adding or
refreshing a root also grants **traverse-only** ACLs (`g:opencode:--x`, no
listing/reading) on ancestors that would otherwise block the agent — a home
directory is `0750` on Ubuntu 24.04, and without `+x` on every component
above the root, opencode cannot reach it at all.

Your **whole home** as a root is refused: the sharing baseline gives the
agent group-write over every file in it — including your shell startup
files (`.bashrc`, `.zshrc`, `.profile`), where a planted line executes as
you on the next login shell. Register dedicated subdirectories (`~/dev`).
A legacy whole-home line in `projects.conf` is skipped loud: `opk
update` and `opk config refresh` skip the re-baseline, the uninstaller
skips the revert loop, and the `opk git-heal` / `opk git-protection`
sweeps skip the line too. The sweeps' arm keys the install.conf
`DEFAULT_USER` spelling and degrades inert while that key is missing
or shape-invalid; the readers keep judging the invoker-resolved home
via their fallbacks, so with a damaged key and a non-developer
invoker a row on the developer's home can slip both. A skipped row's
old group baseline stays in place — nothing revokes it
automatically; revoke it manually with `chmod`/`chown` if needed —
register subdirectories instead.

### Manual equivalent

The four sharing passes of `projects add` (the group baseline's order
in `files/opencode-permissions-kit-lib/sh/fs-baseline.sh` — group,
per-directory setgid + `g+rwx`, per-file `g+rw`, default ACLs):

```bash
echo /var/www/vhosts/new-project | sudo tee -a /etc/opencode-permissions-kit/projects.conf
sudo chgrp -R opencode /var/www/vhosts/new-project
sudo find /var/www/vhosts/new-project -type d -exec chmod g+rwxs {} +
sudo find /var/www/vhosts/new-project -type f -exec chmod g+rw {} +
sudo setfacl -R -d -m g:opencode:rwx /var/www/vhosts/new-project
```

One residual the raw `find` lines carry (the #852 walk window):
`find -exec chmod` batches the paths it enumerated, and a directory
swapped for a symlink while the walk runs sends a batched `chmod`
outside the tree — `chmod` follows the link. The impact is
additive-only: group perms widen somewhere else, nothing is
disclosed. The kit's own passes narrow the window to a
microsecond-scale residual (every path component is
re-tested right before each command runs), so prefer
them when you can — `opk config projects add`, or `sudo opk config
refresh` to re-apply the baseline on registered roots. If you run
the raw recipe, keep the tree quiet (no agent session moving it
mid-walk) and re-run it if anything moved.

Two more things `projects add` does after those passes, in the same
run: the **`.git` re-narrowing heal** (`.git/config` and
`.git/hooks` pinned developer-owned `644`/`755`, no group write, no
ACLs — the sharing passes just granted exactly that) and the baseline
stamp that lets later `opk update` runs skip an unchanged tree.
Without them a manually prepared tree still works — but the first
stamp-invalidated update re-runs the full baseline over it.

## List configured directories

```bash
opk config projects list
```

## Remove a project directory

```bash
opk config projects remove /var/www/vhosts/old-project
```

Only the `projects.conf` line is removed; files and their group bits stay as
they are.

## What happens to ddev paths

`projects add` also triggers the [ddev handover](../concepts/ddev-integration.md)
for known app types (typo3, drupal, …): the settings directories ddev chmods
are handed over to the `opencode` user, at any depth below the registered
root.
