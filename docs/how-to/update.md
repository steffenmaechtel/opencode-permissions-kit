# Update the kit and the binary

Update the kit's scripts and the opencode binary.

## Channels

The kit ships from two refs; which one you use is stamped into
`install.conf` (`KIT_CHANNEL`) and shown by `opk status`:

| Channel | What it is | Who needs it |
|---|---|---|
| `stable` | Release mirror; byte-identical to `master`, moves only on releases | The default recommendation |
| `master` | Development channel — moves with every merged PR | Testing the newest changes |
| `<branch>` / `x.y.z` | Any feature branch, or an exact version tag (e.g. `0.0.29`) | Testing a PR, pinning a version |

`opk update` follows the stamped channel automatically. The easy switch is
the `--channel` flag — it updates from the given ref and re-stamps
`KIT_CHANNEL` in one go:

```bash
sudo opk update --channel stable    # release mirror (recommended default)
sudo opk update --channel master    # development channel
sudo opk update --channel feature/xyz   # test a branch
sudo opk update --channel 0.0.29    # pin an exact version
```

The `KIT_BRANCH` environment variable does the same for every entry
point. For `opk update` it must ride the sudo invocation:

```bash
sudo env KIT_BRANCH=0.0.29 opk update
```

A bare `KIT_BRANCH=0.0.29 opk update` (without `sudo env`) drops the
variable at opk's sudo boundary — the update then follows the stamped
channel instead (the banner names the effective channel, but nothing
warns about the dropped override). The streamed install/update variants
for any channel (master, a feature branch, an exact version tag) live
in
[Streamed install and update (advanced)](../advanced/streamed-install-update.md).

Updates are supported from kit **0.0.29 onwards**. Older installs
(≤ 0.0.28) predate a breaking change — the 0.0.29 release restructured
the kit's file layout, so an updater that old can no longer fetch the
current tree and aborts. Re-run the installer instead (it backs your
configs up; projects.conf is rebuilt from the selection you make).

## Know when an update is available

Two places tell you a newer kit exists — no extra command needed:

- **The wrapper banner**: the first interactive `opencode` start of the day
  checks the tracking channel's `VERSION` file (one bounded request — 3 s
  worst case with a dead network) and caches the verdict per user in
  `~/.cache/opencode-permissions-kit/update-check`; every later start that
  day replays the cache. An available update prints a `NOTE:` line under
  the banner with the update command. Headless invocations (`serve`, `run`
  with a message argument or piped stdin, queries) never run the check.
- **`opk status`**: the `kit update` row in the Core section compares live
  on every run. An available update counts as a warning (`opk status
  --short` exits 2 — cron sees an outdated security kit); offline or
  blocked stays an uncounted "unknown".

Pinned installs (`KIT_CHANNEL=x.y.z`) skip the check — a pin is deliberate
and the tag never moves. Set `OPK_UPDATE_CHECK=0` in the environment to
disable every update probe (air-gapped hosts, scripted runs).

## Update the kit

From the stamped channel — for a stable install that is simply:

```bash
opk update
```

`update.sh` re-deploys the kit files and refreshes the version stamps. It
does **not** touch `projects.conf` or
`/home/opencode/.config/opencode/opencode.jsonc` — your project list and
deny-list customizations survive.

The ddev handover rescan over your project roots is skipped when nothing
changed since the last pass (a stamp under
`/etc/opencode-permissions-kit/handover/` records it). New or re-registered
roots, a group re-base, a dev-owned toggle — or a kit release that changed
the baseline's semantics (the stamp carries a baseline revision) — re-scan
automatically, and such a run re-applies the group baseline too. To force
the baseline **and** the full rescan regardless:

```bash
opk update --refresh
```

Plain `opk update` runs print a migration note (on every such run —
there is no once-only state): the project-root sticky bits of earlier
heals are removed in the #703 era, and the strip rides the group
baseline — a plain update re-runs that baseline whenever the handover
stamp invalidates (every pre-existing stamp did on the release that
introduced the baseline revision), and `opk update --refresh` (or
`sudo opk config refresh`) forces it for anything that lingers.
`.git` itself and its pinned internals keep the
heal unchanged. The strip covers registered roots and the ancestors of
every `.git` found under them; one corner lingers — an ancestor
stickied for a `.git` that has since been deleted is outside every
current walk (strip those manually: `sudo chmod -t <dir>`).

### The git-protection question (once)

Since #704 an interactive `opk update` asks once, early in the phase
run (right after the re-deploy phases, before the finalize phases —
the re-deploys replace kit-owned files only; your configs stay
untouched throughout), whether to configure the
[git-protection pointer layout](git-protection.md): answering yes
initializes the storage, persists `GITDIR_STORAGE` and migrates every
kit-managed project to the nailed pointer layout in the same run;
answering no persists `GITDIR_STORAGE=none` — the question never
returns, and `sudo opk git-protection on` stays one command away
(the command replaces the decline marker).
Unattended runs (`--yes`, no terminal) skip the question with a hint
and persist nothing; `KIT_GITDIR_STORAGE=none` in the environment
silences the hint, an absolute path configures without asking. Once
enabled, every subsequent update runs the reheal + adopt + nail pass
as part of its phases — every existing storage entry is walked
through the current gitdir heal contract again (contract-idempotent,
issue
[#779](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/779)),
and new clones under your roots are migrated by the update itself.

### Update integrity (SHA256SUMS)

Every `opk update` verifies each fetched kit file against the
`SHA256SUMS` manifest that rides the same ref — nothing deploys over a
mismatch. Two aborts can surface on release day:

- `fetched kit tree failed the SHA256SUMS verification` — the channel
  moved mid-fetch (the `stable` mirror fast-forwards when a release is
  cut); re-run the update.
- `cannot establish the SHA256SUMS verification context` — the pinned
  ref carries no manifest. Every tag up to and including `0.0.60`
  predates the mechanism (it first ships with `0.0.61`), so the
  `--channel 0.0.29`-style pins above fail closed with this error: pin
  `0.0.61` or newer, or a branch.

`KIT_SHA_VERIFY=0` in the environment disables the gate (break-glass
for upstream outages). The trust model — what the manifest does and
does not protect against — lives in
[the security model](../concepts/security-model.md).

## Upgrade the opencode binary

`opencode upgrade` and opencode's auto-updater cannot work behind the
wrapper (the binary is root-owned) — the bundled config sets
`autoupdate: false`, and this is the upgrade entry point:

```bash
opk upgrade-opencode                   # latest release of the current major
opk upgrade-opencode --major 2         # switch to the latest opencode 2.x
opk upgrade-opencode --version 2.0.11  # pin an exact version
opk upgrade-opencode --binary-path ./opencode  # specific file
# equivalent long form:
opk update --only-binary
```

Upgrades never cross majors silently: without `--major` / `--version` the
latest release **of the installed major** is used (2.x resolves through
npm; 1.x is statically pinned to 1.19.6 — the newest 1.x release when the
pin was set, since upstream's GitHub releases endpoint answers 2.x; a
future 1.x drop is re-pinned by hand). Binary upgrades are best-effort: a
failure leaves the current binary in place, the previous one is kept in
`/var/backups/opencode-permissions-kit/update-*/bin/`. A `--binary-path`
operand must contain a `/`: a bare name is rejected up front, because it
would resolve through PATH for the run-verification probe while the checks
and the copy see the file in the current directory — pass `./name` or an
absolute path. The source is checked like the installer's binary pickup: a
symlink in the chain
(or, on a partially deployed kit, an unavailable link gate), a file
owned neither by you nor root, a file — or a directory in its chain —
that is group- or world-writable (the agent shares every registered
project tree, so a shared-writable source's content is not yours even
when the file is; a sticky directory owned by you or root — `/tmp` —
is the exception: entry replacement there is owner-restricted), a
directory in its chain owned neither by you nor root (its owner
controls every entry in it, whatever the mode bits), a file carrying a
setuid or setgid bit (the unprivileged probe would run it under the
bit's identity, not the `opencode` user's), a source that is not a
regular file (a planted FIFO, for example), or an invalid developer
identity in `install.conf` is refused loud and the current
binary stays in place — fetch through `--binary` (the release
channels) instead. The named file is executed at most once to verify
it runs — as the unprivileged `opencode` user (a refused source never
runs).

Every **full** update run (not `--only-binary`, which touches only the
binary) also writes its other recovery material under
`/var/backups/opencode-permissions-kit/update-<timestamp>/`: a copy of the
rc files before the shell-hook rewrites are applied (a symlinked rc file
is skipped as user-managed and gets no backup copy), and — before the
library is re-deployed — a full copy of the previous library tree. A
failed library deploy is rolled back from that copy automatically; if
the automatic restore itself cannot run (for example because a
directory sits at the generated `lib-failed.<pid>` name), the run aborts and
names the copy for a manual restore. The
directories accumulate (like the install backups) and are safe to delete
once an update has proven itself.

## Security advisories

The kit ships a curated database of known opencode security advisories. On
every start the wrapper checks your installed version against it — locally,
offline; when your install is affected, the banner shows the advisory and
the fix:

```text
  WARNING: the installed opencode 1.0.100 is affected by a known security advisory:
  GHSA-vxw4-wv6m-9hhh (high): Unauthenticated HTTP server allows arbitrary command execution
  patched in opencode 1.0.216
  Please upgrade opencode with 'opk upgrade-opencode'.
```

```bash
opk upgrade-opencode
```

- Only advisories that can affect your install warn — the kit deploys the
  binary itself, so npm-only advisories do not match kit installs.
- Fresh advisory entries travel with kit releases: run `sudo opk update` to
  get them. `opk status` shows your install's verdict plus a live upstream
  check that flags advisories newer than your kit release.

## Verify

```bash
opk status
```

Shows the deployed version and the backend state after the update.
