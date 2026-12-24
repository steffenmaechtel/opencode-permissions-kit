# Uninstall

Remove the kit completely — and know what deliberately stays behind.

## Run the uninstall

```bash
opk uninstall
```

Run it as your default user (it asks for `sudo` where needed). Options:
`--yes` (answer yes to every prompt — that includes removing the
`opencode` user with their home directory, see below), `--dry-run` (show
what would be removed), `--debug` (trace execution).

## What is removed

- the `opencode` user (and its usergroup)
- the kit library under `/usr/local/lib/opencode-permissions-kit/` and the
  `/usr/local/bin/opencode` wrapper (plus the `opk` /
  `opencode-permissions-kit` CLI names) — symlink removal is
  ownership-gated: a foreign file that replaced one of those names is
  detected and left untouched; a link is recognized as kit-owned and
  removed when its chain resolves into the kit library tree (routed
  through a convenience name) OR its one-level target merely routes
  through it while ending elsewhere (the name is kit-shaped — `rm`
  removes the link, never its target); a link whose target names the
  tree while the library behind it is wiped (a dangling leftover) is
  removed the same way; a link that neither resolves into the tree nor
  names it in its target is left untouched like any foreign file
- sudoers rules, profile scripts, project ACLs/setgid — sudoers rule
  removal is ownership-gated: a foreign regular file that replaced the
  kit's `/etc/sudoers.d/opencode-permissions-kit` name (for example a
  narrowed standalone copy) is detected and left untouched; a symlink
  whose target is a sudoers file — the kit's own grant, including an
  override deploy's — is removed (its target file survives)
- the `safe.directory '*'` trust-all-repositories grant the kit set in
  the **opencode user's** global git config — removed while the agent
  account still exists (the user-removal prompt below runs after it),
  from both gitconfig carriers (`~opencode/.gitconfig` and
  `~opencode/.config/git/config`); your own path entries survive, a
  wildcard `*` you added yourself cannot be told apart from the kit's
  and goes with it, and the removal is moot when you let `userdel -r`
  delete the home
- the OpenChamber policy pin (`/etc/openchamber/policy.json`) — removed
  only when the file still matches the pin the kit wrote exactly
  (apart from trailing blank lines);
  a file you extended or replaced is detected and left untouched
- legacy kit artifacts, if present (the old `/etc/opencode/` conf dir, the
  `/usr/local/lib/opencode/` library, legacy sudoers and helper symlinks) —
  foreign content living under those names is detected and left untouched
- kit ownership inside the registered project roots: everything the kit
  handed to the `opencode` user (`.ddev/` trees, ddev settings directories,
  bootstrap project roots) and every file the agent/ddev created while
  running as `opencode` is chowned back to you — matched by uid/gid, so it
  also catches files whose owner became an orphaned id after the user
  removal
- `/run/opencode-permissions-kit` and the router-port sysctl file
  (`/etc/sysctl.d/99-ddev-rootless.conf` — removed only when it still
  holds the kit's exact one-line content, apart from trailing blank
  lines; a file you maintain yourself at that name is detected and
  left untouched)

**Project file contents are untouched** — only owner and group revert. If
one of the revert operations cannot complete, the terminal prints a **WARN**
and the [audit log](../reference/audit-log.md) records the root as
**PARTIALLY completed** — never as a plain success. The uninstaller prints a
`setfacl` line to run by hand for orphaned group ids.

On WSL, the uninstaller also **asks** whether to remove the kit's
browser-bridge block from `/etc/wsl.conf` (kit-owned lines: the marked
comment block, plus the legacy `[opencode-permissions-kit]` section if
present; default: no). Decline and it prints the exact line range to
delete by hand. A `--yes` run removes the block without asking.

Since #704 the uninstaller also asks whether to **revert the
[git-protection pointer layout](git-protection.md)** (default: no —
answering yes runs `chattr -i` plus a pointer swap over every
registered project tree, a mass change that is not entered by an
unkeyed Enter): the revert moves every stored gitdir back into its
project (`chattr -i`, pointer out, verify) and drops the storage
config, before the library that performs it is removed. Decline and
the layout simply stays — pointer files are plain git and keep
working without the kit; the decline arm prints the per-project
manual dance (`sudo chattr -i <project>/.git && sudo rm
<project>/.git && sudo mv <storage>/<name>.git <project>/.git`).
`--yes` (or answering `y` at the prompt) still consents.

## What stays behind (harmless)

- A file at the kit's pre-0.0.10 umask name
  (`/etc/profile.d/opencode-umask.sh`) — the name is not kit-namespaced,
  so the uninstall treats any file there as foreign and leaves it for
  its owner to remove (kit-written profiles use the
  `opencode-permissions-kit-umask.sh` name, which IS removed).
- The **git-protection storage directory** (the `GITDIR_STORAGE` path,
  e.g. `/var/www/gitdirs`) stays even after a successful revert —
  empty once every project was reverted; remove it manually if you no
  longer want it.
- Backups under `/var/backups/opencode-permissions-kit/` — `install-*`
  snapshots, `update-*` update backups, and the `.agents-backup-*` /
  `.claude-backup-*` copies of the agent home (kept so the resources
  survive `userdel -r`). All safe to delete once you no longer need
  them. The `ddev-migration-*/` directories hold the install-time
  database exports — after the agent user's rootless container storage
  is gone they can be the only surviving copy; verify and re-import
  them before deleting.
- Shell RC hook lines (`~/.bashrc` / `~/.zshrc` / `~/.profile`, tagged
  `# opencode permissions kit`) — remove the tagged lines manually.
- Entries `opk ddev-hosts-add` wrote into the **Windows hosts file**
  (`C:\Windows\System32\drivers\etc\hosts`) — remove them manually if you
  no longer need them (`*.ddev.site` names were never added).
- The default-user `~/.config/opencode/opencode.jsonc` deny-all lockout
  config — delete or rename it to use opencode as your own user again (see
  [the wrapper](../concepts/wrapper.md)).
- The `opencode` user's home — the script **asks** whether to remove the
  user **and their home directory** (default: no). `--yes` (or answering
  `y` at the prompt) consents to both: the home directory is deleted
  with the account (`userdel -r`), the agent-resource backups above
  excepted.

During an interactive run you are asked whether the
[audit log](../reference/audit-log.md) should be deleted too (recommended).

The prompts take `y`/`n` (Enter accepts the default shown as the capital
letter). Closing the input end instead — **Ctrl-D/EOF** — always declines,
even where the default is yes: an answer that never arrived is not consent.

After the uninstall, **restart your terminal (or log in again)**: the
running session still carries the kit's `ddev` shell function (its sudoers
helper is gone), the PATH/umask additions and your old membership in the
sharing group — a fresh session starts clean.

## Verify the removal

Check from a fresh checkout instead of the deleted library — `status.sh`
runs straight from the repository and works without an install (it reports
"NOT active" then):

```bash
sudo bash files/opencode-permissions-kit-lib/management/status.sh
```
