# Audit log

What the kit logs, where, and who can read it.

## Location and modes

Every kit **management** script that changes the system writes to
`/var/log/opencode-permissions-kit/opencode-permissions-kit.log`:

- directory `750`, file `640`, root-owned, in the default user's primary
  group,
- self-rotating at 1 MB (best-effort),
- the `opencode` user **cannot** read it; the default user (the kit admin)
  can read it without `sudo`.

Known unlogged operations: the `opk wsl-add-opencode-1-fix` carrier write
itself, `opk handover`'s recursive pass, and the security arms' own writes
— `opk git-heal on` (sudoers re-render, global `core.hooksPath`, the
recursive gitdir heal), `opk git-protection on` (gitdir storage init,
`GITDIR_STORAGE` persist, the classic-project migration, the
`chattr +i` pointer seal) and `opk openchamber-secure` (the
`/etc/openchamber/policy.json` pin, bypass-binary removal) — their
outcomes are visible in the command output and the filesystem state.

## Notable events

- install/update/uninstall completion
- backend switches (`container backend switched: ...`)
- project roots added/removed (`project added: ...`, `project removed: ...`)
- the git-config toggle (`git-config hardening set to ...`)
- ddev handovers (`ddev handover: ...`, `ddev handover ran under ...`,
  `group baseline + ddev handover pass ran under ...`,
  `ddev handover rescan skipped for ... root(s)`)
- the stamp-triggered baseline re-apply (`group baseline re-applied for ... root(s) ...`)
- ddev-settings changes (`ddev-settings set to ...`)
- the agents migration (`agents migration: moved|copied|skipped ...`)
- ddev database exports (skipped/result lines)
- binary upgrades
- leak-scan findings
- dry runs (`opk uninstall --dry-run`): entries carry a `[DRY]` mark —
  they record what the run would have done, never unqualified outcomes

## At uninstall

During an interactive `uninstall.sh` run you are asked whether the audit log
should be deleted too (recommended).
