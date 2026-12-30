# Files and paths

Every file and directory the kit manages, and every key in `install.conf`.

## /etc/wsl.conf

Never written by the kit — your WSL configuration stays yours: install and
update only *print* snippets for you to apply yourself. One optional kit
artifact can live in it, written by a single explicit command:
`sudo opk wsl-add-opencode-1-fix` places the browser-bridge **comment
block** at the top (WSL only; it redirects opencode's powershell lookup to
the browser bridge stand-in; WSL itself only ever sees comments, so no
warning, no restart needed). Only relevant for opencode
**1.x < 1.18.33 and 2.x < 2.0.18** — newer versions ship a WSL-safe browser
opener. The `[automount]` hardening is yours to add manually. Uninstall
asks before removing the kit block (`--yes` assumes yes); your own
entries always stay. The kit's block detection tolerates a
Windows-editor re-save of the file (CRLF line endings, issue #968): the
fix command stays idempotent on such a file and uninstall still finds
and removes the block.
If `/etc/wsl.conf` is a **symlink** (a dotfile manager carries it as a
link), the kit never replaces it: the fix command, the legacy-section
strip on install/update and the uninstall removal all skip with a loud
warning and the link target stays untouched — manage the link target
yourself.

## /etc/opencode-permissions-kit/

| Path | Purpose |
|---|---|
| `install.conf` | Install settings (keys below) |
| `projects.conf` | Project roots, one per line (`#` comments) |
| `handover/` | Scan-skip stamps for the ddev handover + group-baseline pass |
| `sudoers` | Deployed sudoers rules (root-owned; symlinked as `/etc/sudoers.d/opencode-permissions-kit`) |
| `ddev-browser-cmds.conf` | Extra ddev command names for the browser bridge (one per line, `#` comments) |

- `ddev-browser-cmds.conf` is optional and user-created — the kit reads it
  but never writes or ships it
- `projects.conf` paths must not contain spaces — the writer splits on
  them and every consumer reads the file line-by-line. Control
  characters and backslashes are refused by the writer (they clobber
  the report rows that render conf lines), and so are glob characters
  (`*`, `?`, `[`, issue #665): install.sh has rejected them in
  `--projects` values since 0.0.43, and every reader that runs root
  operations over the roots skips them like the other malformed
  forms. The display-only readers (status rows, the doctor `all`
  scan roots, `config projects list`) render such lines as written.
  The opencode wrapper applies the same form gate (issue #735): a
  line that is not an absolute path, or that carries `..`, dot or
  empty segments, whitespace or glob characters, is never a valid
  project directory and is never picked as the `serve` fallback
  directory; the start refusal drops it from the list (a bare `/`
  is dropped there too) and notes how many malformed lines it
  skipped. Lines starting with `#` are comments and are ignored by every
  reader (status counts, the doctor `all` scan roots, the config/update
  refresh passes — an
  annotated conf renders no verdict rows). Entries are
  written by install and `opk config` only: every consumer that runs
  root operations over the roots (`opk update`, `opk config refresh`,
  `opk uninstall`, `opk git-heal on` and the heal itself) re-validates
  each line reader-side and skips
  malformed entries, system paths, the scratch prefixes (`/tmp`,
  `/var/tmp`), the agent home and the kit's own surfaces in the
  developer home (`~/.opencode`, `~/.config/opencode`,
  `~/.config/openchamber`, `~/.ddev`, everything below them included)
  loudly — a hand-edited line cannot
  drive the recursive group baseline over system, scratch or kit-owned
  trees.
  (A line naming a path that does NOT exist is skipped
  silently by the existence gates before the loud arms — the safety
  property is the refusal, not the volume.)
- `handover/` holds one root-owned file per project root recording the
  last completed handover pass. A matching stamp lets a plain `opk update`
  skip the rescan; `update --refresh` and the `opk config` paths always
  re-scan. The record also carries the baseline-semantics revision: a kit
  release that changes what the group baseline applies invalidates every
  stamp, so the next plain `opk update` re-runs the baseline over each
  root automatically — that rescan is the kit's migration path onto
  existing installs, not waste. Deleting the directory costs one extra
  full pass per root (the recursive baseline included), not just a scan.

### `install.conf` keys

| Key | Meaning |
|---|---|
| `DEFAULT_USER` | The developer's user (kit admin) — acceptance contract in the key notes below |
| `OPENCODE_USER` | The agent user — always `opencode`; a stamp, not a setting (see the key notes) |
| `CONTAINER_BACKEND` | `docker-rootless` \| `podman-rootless` |
| `OPENCODE_DOCKER_HOST` | `docker-rootless` socket, e.g. `unix:///run/user/<opencode-uid>/docker.sock` |
| `OPENCODE_PODMAN_SOCKET` | Optional podman docker-CLI-compat socket |
| `DDEV_VERSION` | ddev version recorded at install time, re-probed by every `opk update` |
| `DDEV_DEV_OWNED` | `true` = dev-owned settings mode, `false` = ddev-managed (handover model) |
| `DDEV_EXPORTED` | `1` once a ddev database export wave completed — later installs/updates skip the export |
| `OPENCODE_MAJOR` | installed opencode binary's major (1 or 2); gates the wrapper's 2.x-only flags |
| `OPENCHAMBER_POLICY` | `yes` = the OpenChamber policy pin is active |
| `KIT_CHANNEL` | Ref installs/updates track (`stable`, `master`, a feature branch, or a pinned tag) |
| `OPENCODE_GROUP` | The sharing group — always the `opencode` usergroup (informational; see the key notes) |
| `GITDIR_STORAGE` | git-protection storage root for relocated `.git` dirs (`none` = declined) |
| `VERSION` | Deployed kit version |

Removed keys: `HARD_DENY_REMOVED` — a 0.0.11–0.0.14-era migration
stamp; installs that crossed the migration while on ≤ 0.0.14 may
still carry it in `install.conf` (harmless, ignored — the kit stopped
writing it at the 0.0.14 upgrade floor).

Key notes:

- **Rewrites preserve your layout.** The conf is hand-editable
  root-owned bytes: `opk update`'s re-stamp and the `opk config`
  rewrites (backend switch, ddev-settings) keep your lines — comments,
  their order and duplicate lines included — exactly where they are
  and write only the keys they own (removed from their old spot,
  appended once at the end). The conf is never reordered or deduped;
  readers use the last occurrence of a key, so a duplicate line is
  harmless.
- `DEFAULT_USER` acceptance contract: charset `A-Za-z0-9_.-`, no
  leading `-` or `.`, no trailing `.`, and never `ALL` (the `ALL` leg
  is enforced at the sudoers render). The sudoers render gate validates
  the conf value and refuses out-of-contract shapes loud; the install
  plan gate validates the name install derives (`SUDO_USER`/`whoami` —
  install never reads this key). `opk update` and `opk config` degrade
  the developer-addressed steps behind one gate WARN: the shell-startup
  and tui theme skips carry their own console row, the tui registration
  skip logs to the audit file, and the ddev handover and deny-all steps
  skip quietly (the WARN is their announcement). `opk status` has no
  skips — the affected rows degrade to unknown.
- `OPENCODE_USER` / `OPENCODE_GROUP` are stamps, not settings. The
  installer writes both keys as the canonical agent identity
  (`opencode`, its own usergroup — a re-run of `install.sh` rewrites
  them), update re-stamps the group from the user's live primary
  group, and the wrapper, the sudoers rules and the ddev hook are
  pinned to that literal. A hand-edited value is unsupported: it
  leaves the kit split (the agent still runs as `opencode` while
  handover, heal and report surfaces act on the named user), and
  `opk update` warns before its confirmation prompt. Every consumer
  resolves the sharing group as the agent user's LIVE primary group —
  the conf value only falls back (a stale entry cannot lock the agent
  out of its own storage). A garbage-shaped value falls back to the
  canonical literal — behind a sanitized WARN at every conf-value
  fallback, handover and the heal hooks (git-protection's per-call
  helper gate bounces quietly; `opk update`'s pre-flight notice
  surfaces the value) — and every writer of the keys refuses to write
  a shape-invalid `OPENCODE_GROUP` / backend / `DDEV_VERSION` value
  into the conf at all (the readers extract single keys — conf bytes
  stay data, never shell — and the writer gates keep every value
  shape-clean for the rows and operands that consume it).
- `DDEV_VERSION` is a fallback — `status.sh` reports the live
  `ddev --version` (directly, or through the ddev-as-opencode helper when
  run as root, since ddev ≥ 1.25.4 refuses root).
- `DDEV_DEV_OWNED`: dev-owned mode makes the kit write
  `disable_settings_management: true`; toggled by
  `opk config ddev-settings`. Hand-edited stamps are read
  case-insensitively — `1`/`yes`/`on` enable too, and the next scan
  after such an enable writes the flag into every registered project.
- `OPENCODE_MAJOR` is best effort — the wrapper detects the major at
  runtime when missing.
- `OPENCHAMBER_POLICY`: opt-in from the install prompt,
  `--openchamber-policy yes`, or `opk openchamber-secure`; `opk update`
  re-applies the pin only on `yes`.
- Value quoting: the kit writes every key unquoted. A hand-edited
  quoted value (`KEY="value"`, `KEY='value'`) reads back the same as
  its unquoted form — the conf readers strip both single and double
  surrounding quotes at extraction (issue #786; single quotes since
  issue #825 W1).
- `VERSION` must stay the bare `major.minor.patch` triple without
  leading-zero components (`0.0.8`, never `0.0.08`). `opk update`
  validates the stamp before comparing it against the 0.0.29 upgrade
  floor and refuses a malformed value loudly (fix the line or re-run
  the installer) — an unparseable or zero-padded stamp used to die
  with a shell arithmetic error mid-update, or to skip the floor
  check entirely.

## /etc/openchamber/

| Path | Purpose |
|---|---|
| `policy.json` | OpenChamber system policy — kit-owned while it is byte-identical to the kit pin |

Kit-owned when it pins `opencodeBinary` to `/usr/local/bin/opencode`
(`root:root` 0644): makes OpenChamber spawn the kit wrapper machine-wide
(web, desktop, VS Code) regardless of its settings pin — see
[the how-to](../how-to/openchamber.md#prevent-the-bypass-the-policy-pin).
Written by the install opt-in or `opk openchamber-secure`, re-applied by
`opk update` only while the file still matches the kit one-liner — a file
with other content is admin-owned and never overwritten by install or
update (`opk openchamber-secure` announces and replaces it). `opk uninstall`
removes it only when it is byte-identical to the pin the kit wrote
(apart from trailing blank lines — a file you extended is admin-owned
and stays).

## /etc/sudoers.d/

| Path | Purpose |
|---|---|
| `opencode-permissions-kit` | `(opencode)` RunAs: kit binary, probes, ddev helper + one `(root)` git-heal rule |

Grants `(opencode)` RunAs for the kit binary, the socket-check/cwd-check
probes, and the ddev-as-opencode helper, plus one `(root)` rule for the
git heal (`heal-index-head`); keeps `DOCKER_HOST`,
`XDG_RUNTIME_DIR` and the `OPENCODE_SERVER_*` pair in env_keep —
command-scoped to the wrapper's sudo exec of the kit binary (`Cmnd_Alias
OPK_ENV_CMNDS` → `Defaults!OPK_ENV_CMNDS env_keep += …`, #679; sudo
matches per-command, not per-grant): the
per-rule audit found the wrapper's sudo exec of the real binary the sole
reader of the four vars, so every other sudo invocation on the host —
any user, any command — gets the plain `env_reset` environment again.
The fragment also pins the env posture
explicitly — `Defaults env_reset` and `Defaults !setenv` (#677): stock
sudo compiles both in as defaults, and pinning them keeps an admin edit
of the main sudoers from reopening env smuggling into the root-run git
heal. Two disclosed limits: the pins (and the keep's narrowing — a
`--only-binary` host keeps the pre-#679 global env_keep) are subject to
the re-deploy skip (a
deliberate host-wide `setenv`/`!env_reset` posture is flipped back on
the next kit install or full update; `opk update --only-binary` skips
the sudoers re-deploy), and a lexicographically later sudoers.d
fragment still overrides both lines.

The symlink name is only ever claimed when it is absent, already the
kit's own link, or a regular file whose content is identical to the
freshly rendered grant apart from trailing blank lines — a foreign file
at the name (for example a narrowed standalone copy an admin installed
to narrow the grant) is left untouched, the deploy refuses with an
error, and the kit grant stays inactive until that file is removed and
install/update re-run.

## /etc/profile.d/

| Path | Purpose |
|---|---|
| `opencode-permissions-kit-umask.sh` | umask 002 + PATH precedence + wrapper-bypass warning at login |

## /home/

| Path | Purpose |
|---|---|
| `/home/opencode/.config/opencode/opencode.jsonc` | opencode config with the soft deny list |
| `/home/opencode/.ddev/` | opencode user's global ddev home |
| `/home/opencode/.config/opencode/tui.json` | TUI mode display registration (kit-managed) |
| `/home/opencode/.gitconfig` | the agent's global gitconfig — kit-ensured `safe.directory` entry |
| `/home/opencode/.local/share/mkcert` | ddev TLS CA incl. its 0600 private key (copied at install) |
| `/home/<dev>/.config/opencode/opencode.jsonc` | deny-* lockout config (self-update bypass) |
| `/home/<dev>/.config/opencode/tui.json` | TUI mode display registration for the default user |
| `/home/<dev>/.config/opencode/themes/opencode-danger.json` | red danger theme (the bypass warning) |
| `/home/<dev>/.config/opencode/plugins/opencode-permissions-kit/` | opencode 2.x local CLI plugin dir |
| `/home/<dev>/.bashrc` | tagged rc-hook lines: opk PATH export, wrapper-bypass warning, ddev hook |
| `/home/<dev>/.zshrc` | same tagged rc-hook lines as `.bashrc` |
| `/home/<dev>/.profile` | same tagged rc-hook lines as `.bashrc` |
| `~/.cache/opencode-permissions-kit/` | per-user cache of the daily update-check verdict |

`tui.json` is kit-managed for the mode registration only — the user's own
theme choice is never touched. The plugin dir carries the kit-mode-2x
registration; it is skipped when user-managed symlinks are present. The
danger theme file carries no marker (unlike the `tui.json` templates): it
is refreshed whenever the default user's `tui.json` is written or refreshed
(absent, or still kit-marked) — so with a kit-managed `tui.json`,
customizations of the deployed danger theme do not survive install/update
(the bypass warning look stays current; a user-managed default `tui.json`
also pauses the theme refresh; the deny-all lockout still guards either
way). The TUI/theme/plugin-registration writes on the developer side run
only on a symlink-free chain: a user-managed symlink at `~/.config`,
`~/.config/opencode`, the `themes` or `plugins` dirs, or at either
destination file skips the write (logged on every surface) instead of
being written through — the same rule the agent-side installs
always enforced (it matters on the developer side too when a
whole-home project root shares the developer home with the
agent — refused for new registrations, skipped loud as a legacy
conf row for existing ones by the conf readers; the sweeps'
whole-home screening additionally keys the install.conf
`DEFAULT_USER` spelling and degrades inert while that key is
unresolvable — and it extends to the
uninstall-side
plugin cleanup). The
rc-hook writes take the same gate: a symlinked
`.bashrc`/`.zshrc`/`.profile` is skipped loud as user-managed on install
and update — hook lines are never knowingly appended through a link
(the millisecond gate→write swap-in race stays disclosed in the
[security model](../concepts/security-model.md)). The
deny-all lockout config above is the deliberate exception: it installs
without the chain gate — documented trust, because skipping the lockout
install on a planted chain would let the plant defeat the protection
itself.

## /usr/local/

The deployed library mirrors the repository layout
(`files/opencode-permissions-kit-lib/`) one-to-one. Folder semantics:
`bin/` = commands (no extension), `sh/` = sourced shell libraries,
`py/` = python, `management/` = management entry scripts,
`templates/` = render sources and the agent host notes, `tui/` = TUI
assets, `git-heal/` = the git heal hooks subsystem (#671; root-owned,
executed by git and sudo — see [the how-to](../how-to/git-heal-hooks.md)).

The fixed bin names are claimed only when absent or already kit-owned
(the name is a symlink pointing into the kit library): a foreign file or
a foreign symlink at `/usr/local/bin/opencode`, `/usr/local/bin/opk` or
the legacy alias `/usr/local/bin/opencode-permissions-kit` is left
untouched and the install/update rows say so loudly.

| Path | Purpose |
|---|---|
| `/usr/local/bin/opencode` | Wrapper symlink → `bin/opencode-as-opencode` |
| `/usr/local/bin/opk` | CLI dispatcher symlink (see [CLI](cli.md)) |
| `/usr/local/bin/xdg-open` | xdg-open fallback shim symlink → `bin/xdg-open` |
| `/usr/local/lib/opencode-permissions-kit/bin/opencode` | The actual opencode binary (`root:opencode` 750) |
| `/usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode` | The wrapper: validation, opt-in, rootless exec |
| `/usr/local/lib/opencode-permissions-kit/bin/opk` | CLI dispatcher (status/doctor/config/update/uninstall routing) |
| `/usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode` | Sudoers helper: runs ddev as `opencode` |
| `/usr/local/lib/opencode-permissions-kit/bin/ddev-migrate` | Database bridge CLI for the daemon switch |
| `/usr/local/lib/opencode-permissions-kit/bin/setup-container-backend` | Rootless backend provisioning |
| `/usr/local/lib/opencode-permissions-kit/bin/socket-check` | Rootless socket probe (`test -S` only) |
| `/usr/local/lib/opencode-permissions-kit/bin/cwd-check` | Headless serve cwd probe (readable-for-opencode check) |
| `/usr/local/lib/opencode-permissions-kit/bin/browser-bridge` | WSL browser bridge stand-in source (`wsl/` tree) |
| `/usr/local/lib/opencode-permissions-kit/bin/xdg-open` | xdg-open fallback shim → `bin/browser-bridge` |
| `/usr/local/lib/opencode-permissions-kit/git-heal/heal-index-head` | Root heal: measured operand set (#671, #678) |
| `/usr/local/lib/opencode-permissions-kit/git-heal/hooks/` | The five heal hook bodies (`opk git-heal on`, #704 hint) |
| `/usr/local/lib/opencode-permissions-kit/wsl/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe` | WSL bridge |
| `/usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh` | Sourced `ddev()` terminal function |
| `/usr/local/lib/opencode-permissions-kit/sh/ddev-handover.sh` | Shared helper: `.ddev` + settings-dir chown |
| `/usr/local/lib/opencode-permissions-kit/sh/ddev-hosts.sh` | Shared helper: Windows hosts bridge |
| `/usr/local/lib/opencode-permissions-kit/sh/ddev-migrate.sh` | Shared helper: migration functions |
| `/usr/local/lib/opencode-permissions-kit/sh/advisories.sh` | Shared helper: security-advisory database |
| `/usr/local/lib/opencode-permissions-kit/sh/fs-baseline.sh` | Shared helper: group baseline recursion |
| `/usr/local/lib/opencode-permissions-kit/sh/git-check.sh` | Shared helper: git presence/version probe |
| `/usr/local/lib/opencode-permissions-kit/sh/install-core.sh` | Shared helper: the install run's phase functions |
| `/usr/local/lib/opencode-permissions-kit/sh/wsl-browser-bridge.sh` | Shared helper: WSL browser bridge deploy |
| `/usr/local/lib/opencode-permissions-kit/sh/log.sh` | Shared helper: audit logging |
| `/usr/local/lib/opencode-permissions-kit/sh/path-sane.sh` | Shared helper: project-root policy gate |
| `/usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh` | Shared helper: bypass warnings |
| `/usr/local/lib/opencode-permissions-kit/sh/staged-write.sh` | Shared helper: symlink-safe privileged writes |
| `/usr/local/lib/opencode-permissions-kit/sh/status-core.sh` | Shared helper: the status report's section functions |
| `/usr/local/lib/opencode-permissions-kit/sh/git-heal-core.sh` | Shared helper: the `opk git-heal` subcommand (#671) |
| `/usr/local/lib/opencode-permissions-kit/sh/git-protection-core.sh` | `opk git-protection` subcommand (#704) |
| `/usr/local/lib/opencode-permissions-kit/sh/sudoers-deploy.sh` | Shared helper: the sudoers pipeline |
| `/usr/local/lib/opencode-permissions-kit/sh/secure-binary.sh` | Shared helper: binary hardening |
| `/usr/local/lib/opencode-permissions-kit/sh/deploy-lib.sh` | Shared helper: library deployment manifest |
| `/usr/local/lib/opencode-permissions-kit/sh/render-agent-config.sh` | Shared helper: opencode.jsonc render |
| `/usr/local/lib/opencode-permissions-kit/sh/tui-plugin.sh` | Shared helper: TUI 2.x plugin registration |
| `/usr/local/lib/opencode-permissions-kit/sh/ui.sh` | Shared helper: labeled output |
| `/usr/local/lib/opencode-permissions-kit/sh/update-check.sh` | Shared helper: kit update probes + daily banner cache |
| `/usr/local/lib/opencode-permissions-kit/sh/update-core.sh` | Shared helper: the update run's phase functions |
| `/usr/local/lib/opencode-permissions-kit/sh/uninstall-core.sh` | Shared helper: the uninstall run's sections |
| `/usr/local/lib/opencode-permissions-kit/sh/doctor-core.sh` | Shared helper: the doctor run's section functions |
| `/usr/local/lib/opencode-permissions-kit/sh/handover-core.sh` | Shared helper: the `opk handover` subcommand |
| `/usr/local/lib/opencode-permissions-kit/sh/openchamber-core.sh` | Shared helper: `opk openchamber-secure` |
| `/usr/local/lib/opencode-permissions-kit/sh/as-opencode-core.sh` | Shared helper: the `opencode` wrapper's sections |
| `/usr/local/lib/opencode-permissions-kit/management/config.sh` | Management: projects, git-config, backend, refresh |
| `/usr/local/lib/opencode-permissions-kit/management/doctor.sh` | Management: ownership diagnosis + guided fix |
| `/usr/local/lib/opencode-permissions-kit/management/update.sh` | Management: re-deploy, binary upgrades |
| `/usr/local/lib/opencode-permissions-kit/management/status.sh` | Management: status + leak scan |
| `/usr/local/lib/opencode-permissions-kit/management/uninstall.sh` | Management: uninstall |
| `/usr/local/lib/opencode-permissions-kit/py/jsonc-parser.py` | Shared helper: config parsing |
| `/usr/local/lib/opencode-permissions-kit/py/tui-register.py` | Shared helper: cli.json plugin-entry cleanup |
| `/usr/local/lib/opencode-permissions-kit/templates/sudoers.template` | Template: sudoers rendering |
| `/usr/local/lib/opencode-permissions-kit/templates/opencode.jsonc` | Template: the agent's soft deny config |
| `/usr/local/lib/opencode-permissions-kit/templates/opencode-deny-all.jsonc` | Template: default-user lockout config |
| `/usr/local/lib/opencode-permissions-kit/templates/AGENTS-HOST.md` | Host notes for AI agents (#721) |
| `/usr/local/lib/opencode-permissions-kit/tui/` | TUI mode display: plugin + theme/config templates |

Deployment notes:

- `/usr/local/bin/xdg-open` is deployed only while no real xdg-open exists
  AND the installed opencode still needs it: from 1.18.33/2.0.18 the bundled
  opener falls back to `xdg-open`, so a missing one crashes device logins
  there; opencode ≥ 2.0.32 opens without one and the kit withholds/removes
  the shim (the 1.x line keeps it).
- `bin/browser-bridge` is deployed into the `wsl/` tree; re-deployed by
  `opk wsl-add-opencode-1-fix`. The powershell.exe stand-in forwards to the
  real powershell.exe when the caller may execute it, `exit 0` otherwise
  (see [security model](../concepts/security-model.md)).
- `sh/advisories.sh` — the kit's static advisory database; checked by the
  wrapper on every start, diffed against the upstream feed by `opk status`.
- `sh/update-check.sh` — compares the installed version against the tracking
  channel: live row in `opk status`, once-per-day note in the wrapper banner
  (cached per user in `~/.cache/opencode-permissions-kit/`).
- `sh/ddev-terminal.sh` is hooked into the default user's rc files.
- `templates/AGENTS-HOST.md` — the notes AI agents read on an installed
  kit: the git failures the kit causes on purpose, and what to do
  instead. An agent reaches them through the pointer block you copy
  into its `AGENTS.md` — see
  [Tell your agent about the kit](../how-to/agent-host-notes.md).
  Deployed `644`: the agent user must be able to read it.

## /var/log/opencode-permissions-kit/

| Path | Purpose |
|---|---|
| `opencode-permissions-kit.log` | Audit log (mode 750/640, self-rotating) — see [audit log](audit-log.md) |

The git-heal audit log lives outside this tree by design (next to the
heal script it serves): `/usr/local/lib/opencode-permissions-kit/git-heal/heal.log`,
runtime-created, one line per heal attempt — a `healed` row on success,
a `chown-failed` row when the operand's chown failed (#820 G6), plus
the ref-dir birth-net rows (`healed refdir`, `armed refdir` — each
only where the state is missing — and `refdir-failed` when the leg
could not complete an act, #840); a full heal of a conflict-state
repository writes up to eleven operand rows, plus the ref-dir rows
where state is missing.

## Project-side: opk.json

Not kit-managed — yours, committed with the project. The `opk doctor`
command reads it to know which directory trees your container builds
**write** (build outputs, their `node_modules`); each declared tree is
checked for owners unmapped in the rootless backend's user namespace
(the EPERM build-breaker class). The full format — strict JSON,
project-root-relative paths, one entry per container tree — is documented
with the command: [opk doctor](cli.md#doctor). Keep it out of your
deployment like `.ddev/`.

## ddev-managed directories

Which project directories the kit hands over to the `opencode` user is
explained in [ddev integration](../concepts/ddev-integration.md).

## Repository root: SHA256SUMS

Not deployed — the integrity manifest for the streamed downloads
([issue #478](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/478)).
One coreutils `sha256sum` line per streamed kit file
(`<digest>  files/<path>` plus `VERSION`), fetched by `install.sh` and
`update.sh` from the same ref as the files and enforced before anything
is staged — details and trust model:
[security model](../concepts/security-model.md#download-integrity-sha256sums).
Regenerate with `make sums` after any change under `files/` or a
VERSION bump, and commit it with your PR; the suite reddens on a
stale manifest.
