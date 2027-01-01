# CLI reference

The kit's commands and flags.

## openchamber-secure

Pin OpenChamber to the kit wrapper (sudo — the command elevates itself):

```bash
sudo opk openchamber-secure [--yes]
```

Writes the admin-owned policy `/etc/openchamber/policy.json`
(`opencodeBinary` → `/usr/local/bin/opencode`), which makes OpenChamber's
web UI, desktop app, and VS Code extension spawn the kit wrapper regardless
of their own settings pin — defusing a one-click bypass retroactively.
OpenChamber's self-update affordances stop working; updates go through
`opk upgrade-opencode` exclusively. The command also removes leftover bypass
binaries (`~/.opencode/bin/opencode`, `opencode2`) and the `opencodeBinary`
settings pin (asks first; `--yes` skips the question) and records the opt-in
so `opk update` re-applies the pin. Idempotent. A pre-existing policy file
with other content is announced and replaced by this command; `opk update`
and the install opt-in never overwrite such a file. `opk uninstall` removes
the file only when it is still byte-identical to the pin the kit wrote
(apart from trailing blank lines).
Manual steps: [the how-to](../how-to/openchamber.md#prevent-the-bypass-the-policy-pin).

## wsl-add-opencode-1-fix

Write the WSL browser-bridge carrier into `/etc/wsl.conf` (sudo — the
command elevates itself):

```bash
sudo opk wsl-add-opencode-1-fix
```

Keeps opencode device logins (`console login` / `auth login`) alive on a
hardened `/mnt/c`: the carrier redirects the login's powershell.exe lookup
to the kit stand-in (forwards for you, exits 0 for the agent). Takes effect
immediately — no `wsl --shutdown` needed. Relevant for opencode
1.x **< 1.18.33** and 2.x **< 2.0.18**; newer versions fall back to
`xdg-open` on their own (the kit ships a fallback shim for that path).

This is the **only** kit command that writes `/etc/wsl.conf` — install and
update never touch the file. The command is idempotent. If the rewrite step
fails (a dead filter tool, a killed process), it aborts loudly with the
step named and `/etc/wsl.conf` is left byte-untouched — a partial carrier
or a silently dropped foreign setting cannot happen. `opk uninstall`
asks before removing the block again (`--yes` assumes yes).

## git-heal

Toggle the git heal hooks (sudo — the command elevates itself):

```bash
sudo opk git-heal on      # activate (idempotent)
sudo opk git-heal off     # deactivate
sudo opk git-heal status  # state, kit pieces, lockout risks
```

`on` keeps the agent's git workflow in the shared main checkout green:
developer git operations rewrite the heal's operand metadata —
`.git/index`, `.git/HEAD` and the measured lock+rename carriers
(`ORIG_HEAD`, `REBASE_HEAD`, `packed-refs`, the conflict pseudo-refs;
git lock+rename — ownership follows the last writer) — and under the
sticky `.git` of the `.git` heal the agent cannot re-take ownership
itself. The hooks re-pin the operand set to the agent user after every
developer git operation, via a narrow root heal behind a sudoers grant
(each operand only when it exists). `on` sets your
global `core.hooksPath` to the kit's root-owned hook dir (repo hooks
stop executing for you — the `core.hooksPath /dev/null` trade plus the
heal), re-renders sudoers and heals kit-managed main checkouts once.
`status` closes with a single fix-all hint (`sudo opk git-heal on`)
whenever lockout rows rendered. `off` unsets the value again — only if
it holds the kit's path; a
foreign value is never touched. Explicit consent: install/update never
activate the hooks. `opk uninstall` unsets the kit-owned value before
removing the library. Manual steps and limits:
[the how-to](../how-to/git-heal-hooks.md).

## git-protection

Convert projects to the nailed pointer layout (sudo for everything
except `status` — the command elevates itself):

```bash
sudo opk git-protection on            # storage init + re-heal storage entries
                                       #   + migrate all + nail (#779)
sudo opk git-protection adopt <path>  # migrate + nail one project
sudo opk git-protection nail [<path>] # nail pending pointers
sudo opk git-protection revert <path>|--all   # back to classic .git
sudo opk git-protection off           # revert --all + drop the config
opk git-protection status             # per-project layout state (no sudo)
```

Each project's `.git` directory becomes a pointer file into an
external developer-owned sticky storage (default
`/var/www/gitdirs`, sibling of the first `projects.conf` root;
`GITDIR_STORAGE` in `install.conf` overrides), stored as
`<folder>-<name>.git` — a project directly under a `projects.conf`
root keeps its plain basename — and nailed with `chattr +i`
— closing the mv-`.git` wholesale arm of #702 for every actor. The
migration is per-project atomic (verify + rollback), existing
worktrees follow via `git worktree repair` (and are repaired the same
way on revert — a worktree registration is never moved itself),
submodule gitfiles follow the moved `.git/modules` (rewritten to the
stored gitdir, their `core.worktree` anchor absolutized — issue
#853; the same walk-back happens on revert), and
the relocated #651 heal normalizes each stored gitdir. `status` needs
no root, shows classic / nailed / unnailed / foreign-pointer /
worktree-reg / submodule-reg rows plus INFO rows for storage entries
no pointer targets
any more (with the manual-removal hint), and exits non-zero when a row
is actionable (classic or unnailed) — each actionable row naming its
command (`adopt <path>`, `nail <path>`, or `on` while no storage is
set up). The `Git protection` section of `opk status` shows the same
state and deviation rows. Consent: `opk
update` asks once before configuring the storage — declining persists
`GITDIR_STORAGE=none` (an explicit `sudo opk git-protection on`
replaces the marker); once enabled, every update runs the reheal +
adopt + nail pass — every existing storage entry re-healed through
the current gitdir contract first (#779). The adopt hint
prints on your first checkout in a managed classic tree (needs `opk
git-heal on` — git runs no hook at clone time). The measured friction
(worktree remove dance, fstype limits, the `FETCH_HEAD` residual) and
the walk-back: [the how-to](../how-to/git-protection.md).

## The `opk` command

After installation, one command manages everything (works from anywhere):

```bash
opk status
opk config projects add /var/www/vhosts  # the root that holds your projects
opk doctor            # in a project dir: ownership diagnosis (read-only)
opk doctor fix        # ... and offer the handover fix per at-risk tree
opk doctor detect     # ... and propose opk.json entries from evidence
opk doctor all        # one scan per project (opk.json markers decide)
opk update --binary
opk upgrade-opencode   # just the opencode binary
opk ddev-hosts-add     # in a ddev project dir
opk handover me .gotmp # mixed-owner tree -> yours again
opk ensure-shared      # re-assert group-write on ./.ddev (ddev share fix)
opk openchamber-secure # pin OpenChamber to the kit wrapper
opk wsl-add-opencode-1-fix   # opt in to the WSL browser-bridge carrier
sudo opk git-heal on   # opt in to the git heal hooks (#671)
sudo opk git-protection on   # opt in to the nailed pointer layout (#704)
opk uninstall
opk help        # commands + arguments overview
opk --version   # the deployed kit version
```

Everything after the subcommand goes to the underlying script unchanged, so
all flags below work with both forms. `config`, `update` and `handover`
elevate via sudo automatically; `ensure-shared` hops to the agent user
automatically; `status` and `doctor` need no sudo (`doctor fix` runs
`opk handover`, which elevates itself); `uninstall` runs as your
user and asks for sudo itself; `ddev-hosts-*` run as your user (they drive
Windows-side elevation through ddev itself).

`opk --version` prints the deployed kit version in one line (`opk <x.y.z>`)
— the same value `opk status` reports. Without an install it answers
`opk 0.0.0` instead of failing.

## doctor

Per-project deep diagnosis for the rootless ownership failure class
(read-only, no sudo — run it anywhere inside the project):

```bash
opk doctor                       # anywhere inside the project
opk doctor /var/www/vhosts/<project>
```

The division of labor with `opk status` (issue #368): **status is the
install-wide green-board** — run from anywhere, always the same
whole-install picture, read-only, no prompts, no repairs (registered
projects appear there as summary rows, never as deep dives). **doctor
is the per-project counterpart** — deep diagnosis of one project plus
the guided remedy. Diagnosis may sweep — [`doctor all`](#doctor-all)
scans every project at once — but repair never sweeps: `fix` and
`detect` stay per-project, one consent prompt at a time.

Without a path argument, doctor searches **upward** from the current
directory for the project's `opk.json` — like git locates `.git`: the
nearest one wins, a nested `opk.json` shadows any parent's, and the
filesystem root is the stop. The doctor report includes the #703
wholesale-swap detection row: a `.git owner` warn when this project's
`.git` directory owner differs from the project root's owner
(`opk status` carries the install-wide twin across every registered
root), and the #653 twin of the status integrity rows — `heal
drift` warns for this project's gitdir (sticky bit, group
access/setgid, developer-owned `config`/`hooks`, no group or other
write — masked ACL entries alone are the #836 birth-net state, not
drift) and a `gitdir ACLs` row for the gitdir's default ACLs (the
umask-independent birth net — issue #836, armed by the migration heal
and re-applied by every update per #840: presence is the designed
norm, absence warns); re-apply via
`sudo opk update --refresh` (bare `sudo opk update` re-heals storage
gitdirs only), a `repo keys`
warn for suspicious repo-scope config
keys, a `planted` warn for non-`.sample` hook content (an unreadable or
vanished `hooks` dir renders a `planted` skip note naming the cause
instead of a silent zero), and `worktree`
warns for the registration pointer arms (display-only either way). A
mode or owner probe that cannot run — an operand vanished between its
own gate and the probe (the gitdir's not-a-directory skip gate; the
worktrees collection's `-d` gate; the swap-check's live gitdir owner
probe — the pointer layout's gitdir window runs from the pointer
resolution to the probe), or an ancestor lost search permission —
renders a counted `unknown — stat failed` row naming the cause instead
of a silent clean. A marker is an
existing regular file (a
symlink to one counts; a dangling symlink or a directory named
`opk.json` does not — discovery continues to the next ancestor, and
that ancestor's policy governs). The header reports the root it used:
the `project root` row, plus — when the discovered root differs from
the directory you invoked from — a `root via` row naming that
directory (invoking the project root itself prints no extra row).
Every declared tree path resolves against exactly that root. With an
explicit path argument that path **is** the project root — no
discovery runs, so scripts get predictable behavior (a named directory
without an `opk.json` says so, naming nothing above it). The spellings
`.` and `./` count as "no argument" and walk up; any other form —
`./.` included — is an explicit root.

Classifies every entry in the **container trees** the project declares in
its `opk.json` (format below) as **mapped-safe** or **at-risk**: under the
kit's rootless backend a container process can write file *contents*
through the sharing group, but setting *metadata* — timestamps
(`futime`/`utimensat`), `chmod`, `chown` — only works for owners mapped
into the daemon's user namespace, and your own uid is not. At-risk files
are exactly where container builds die with
`EPERM: operation not permitted, futime` after writing the output
correctly (the "container build fails with EPERM ... futime" entry in
[Troubleshooting](../troubleshooting.md)). Every finding names the guided
remedy (`opk doctor fix`); the scan itself never changes anything — the
guided remedy is [`doctor fix`](#doctor-fix) below, and for a project
without an `opk.json` yet the scan says so — including how far up it
searched — and points at [`doctor detect`](#doctor-detect).

The mapped-uid set is resolved from the **live user namespaces**: every
process carries its `uid_map` in `/proc`, world-readable, so no docker
socket access is involved. `/etc/subuid` is deliberately not consulted —
it can be empty even when the mapping demonstrably exists. When no user
namespace of the daemon user is found (backend down), doctor falls back
to matching the daemon uid only and says so in a warning — re-run it
with the containers up before trusting a clean verdict.

Exit codes like `opk status`: `0` all declared trees healthy, `1`
at-risk finding(s), a rejected `opk.json`, or a degraded-install error
(missing kit config), `2` warning(s) only, `64` usage error.

### doctor all

The fleet view: run the [doctor](#doctor) scan for **every project at
once** — `opk.json` doubles as the project registration marker, so the
projects are discovered, not configured:

```bash
opk doctor all                  # /var/www/vhosts + the projects.conf roots
opk doctor all /home/dev/work   # any other tree carrying markers
```

Every `opk.json` found up to **3 levels below** a scan root is one
project — the `/var/www/vhosts/<org>/<project>` layout resolves itself:
no `opk.json`, no project. No central registry and no project-name
heuristics; a marker nested deeper is not a project for this scan, and a
nested marker inside a project is simply its own project. A marker is an
**existing regular file through symlinks** (the walk-up rule: anything
but a regular file through symlinks — a dangling link, a directory, a
link to a directory — does not count; such entries are reported and
skipped). A project directory that is itself a **symlink** is not
descended (the scan root operand is followed, nested symlinks are not)
— doctor reports such links within the scanned levels; pass the real
directory. Each project gets **one full doctor scan in a fresh
process**, preceded by a `project` row naming its root — findings stay
aggregated per project.

Default scan roots: `/var/www/vhosts` when it exists, plus every root
registered via `opk config projects` (reading the kit's existing
registry — not building a new one; its entries are often parents of
several projects). A positional scans exactly that tree instead. List
roots must be absolute — a relative line is refused on its raw
spelling with a warning and never resolved against the working
directory; the surviving spellings are normalized, and a root that
has gone missing, is not a directory, or carries control characters
or backslashes is reported and skipped; a partially unreadable root
warns that its marker list may be incomplete.

The exit code aggregates **worst-of** in the usual severity order: `1`
when any project has at-risk findings — or a per-project scan fails
outright, counted as an alert with its own warn row — `2` when every
project is warnings-only **or nothing was scanned** (no usable scan root
— none listed, or every listed one missing/unusable — or no `opk.json`
markers found under them, all of them skipped included), `0` when every
project is green. `fix` and `detect` do not combine with `all` (their
per-finding prompts assume one project in focus): `all` joins `fix` and
`detect` as a reserved first word.

### doctor fix

The guided remedy for the at-risk findings of the same scan:

```bash
opk doctor fix                 # anywhere inside the project (or: fix <path>)
opk doctor fix --dry-run       # show what would run, change nothing
```

`doctor fix` prints the full scan report first, then offers exactly one
remedy per finding that has one — a declared, existing container tree with
at-risk entries: handing that tree to the agent user via the existing
[`opk handover opencode <tree>`](#handover). Findings without an
unambiguous remedy (missing, symlinked or non-directory trees, rejected
path forms) are reported by the scan but never offered. The offer follows
handover's own path policy: a tree under a system prefix (`/srv`, `/opt`,
`/mnt`, …) is still offered, but a confirmed answer ends in handover's
loud "refusing system path" error — doctor does not duplicate the refusal
list.

- One `[y/N]` prompt per tree, **default `n`** — Enter skips that tree and
  its scan row keeps the remedy hint (`opk doctor fix` re-offers it any
  time). Answers are read from the terminal; a piped stdin works only
  where no terminal exists (scripts, CI) — the same rule as every kit
  prompt.
- `--dry-run` passes through to `opk handover ... --dry-run`: no prompts,
  no sudo, nothing changed — handover prints what it would do.
- `doctor fix` itself never elevates: every confirmed answer runs
  `opk handover`, which does its own sudo hop. No new sudoers surface —
  the remedy is the same handover the scan's hint has pointed at all
  along.
- After any executed handover the declared trees are re-checked, and the
  final verdict row and exit code describe the **post-fix** state.

Exit codes like `opk doctor`: `0` all declared trees healthy (post-fix),
`1` at-risk findings remain — declined, `--dry-run`, a failed handover, or
a succeeded handover whose tree was re-written before the re-check — or a
rejected `opk.json` or a degraded-install error (missing kit config, no
dispatcher: exit `1` in all modes, like the scan), `2` warning(s) only,
`64` usage error.

### doctor detect

Proposes `opk.json` entries from **ownership evidence** — for the fresh
project that has no policy yet, or one that grew a new build tree:

```bash
opk doctor detect              # anywhere inside the project (or: detect <path>)
```

Detect walks the project (skipping `.git`) and classifies every entry's
owner through the same live user-namespace map the scan uses. Evidence of
a container-written tree, never a path-name heuristic:

- **Subuid twins** — entries owned by a mapped uid that is neither you nor
  the daemon user (the `UNKNOWN(231069)`-style owners builds converge to).
  No host process creates those, wherever they sit.
- **Daemon-owned entries on git-ignored paths** — regenerable content the
  agent's container wrote. Tracked, committed files never count: agent
  session edits are normal project life, not container evidence.

A candidate's boundary is the evidence entry's directory, extended up
through the ignored chain — gitignore already defines the regenerable
region; an ignored single file proposes its containing directory (the
[#312](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/312)
rule: inputs and outputs share one tree). Nested candidates merge into
the outermost. When the boundary also contains human-owned files it is
**mixed** — exactly the build-breaker class — and the proposed `note`
says so.

- `opk.json` is a **committed project file**: every candidate needs an
  explicit `[y/N]` consent (default `n`) before it is written. A declined
  candidate prints its entry snippet to paste instead.
- The write is atomic and appends to an existing policy (unknown keys
  and existing entries survive; a missing `version` key is added); a
  symlinked `opk.json` is refused.
- Without git (no repository, unreadable, git absent) only subuid-twin
  evidence works — a warn row says so whenever there is evidence to
  qualify.
- Evidence paths are ASCII-only: filenames with non-ASCII characters
  (umlauts) cannot be proposed and land in the drop-count warn row —
  declare such trees manually.
- Purely human-owned trees carry no evidence at all. The state after a
  `handover me` over the whole project is invisible to detect by design —
  that blind spot is closed by the [handover warning](#handover) below,
  at exactly the moment the evidence is destroyed.

Exit codes: `0` nothing to declare (no evidence, everything already
declared, or every candidate consented and written), `1` candidates left
undeclared, a failed write, a rejected `opk.json`, or a degraded install,
`2` warnings only, `64` usage error. Detect never needs sudo and changes
nothing except the consented `opk.json` writes.

### opk.json — the project's container-tree policy

```json
{
    "version": 1,
    "containerTrees": [
        {
            "path": "packages/ext/<ext>/Resources/Public",
            "note": "frontend build tree — inputs and outputs share one owner"
        }
    ]
}
```

- **Committed to the project's git**: every developer with the kit gets
  the policy on clone — nothing is configured per machine. Dev-only like
  `.ddev/`: add it to your deployment excludes.
- **Strict JSON** (no comments — documentation lives in `note` fields),
  pretty-printed with one entry per line so diffs stay readable, and
  readable by `jq` and other tooling.
- `version` is reserved for future format migrations (only `1` exists);
  unknown keys are ignored.
- Each entry declares a tree the container **writes** (build outputs,
  the `node_modules` it installs into), not one it only reads —
  ownership follows the writer. Declare the smallest tree that contains
  both the build's inputs and its outputs, otherwise outputs drift to
  odd subuid owners (the troubleshooting entry above explains why).
- Paths are relative to the project root: no absolute paths, no `..`,
  no globs, and no shell-significant characters (`'` `"` `` ` `` `$` `;`)
  — policy paths flow into fix-mode prompts and fix status rows, so the
  policy gate keeps them out entirely. The `would run:` / `running:`
  command rows carry the `<project-tree>` placeholder instead of the
  real tree path: the absolute operand embeds the project root, which
  arrives from the command line, the working directory, or walk-up, and
  is never checked for quote characters — the placeholder keeps a
  pasted row inert whatever the directories are named, like every
  paste-me hint (#925, #954).
  The real tree reads off the candidate row plus the report header. A
  bare string entry (`"some/path"`) works too when a tree needs no
  note. The project root is the directory whose `opk.json` was read —
  with walk-up discovery that is the discovered root, never the
  directory you invoked doctor from.

## handover

Switch file ownership between the two kit users — you and the agent:

```bash
# You and the agent both ran builds in the same checkout; ddev's .gotmp
# cache now contains files of both users and every build complains
# ("chmod ... Operation not permitted"). Make the whole tree yours again:
cd /var/www/vhosts/ddev
opk handover me .gotmp

# Same idea the other way — give a folder to the agent user:
opk handover opencode /var/www/vhosts/some-project

# Not sure yet? Show what would happen, without sudo:
opk handover me .gotmp --dry-run
```

`me` and `opencode` resolve to your default user and the agent user from the
kit's install configuration — no usernames to remember, no root shell.

The change is recursive and only flips the **owner** — the group stays the
kit's sharing group and group-write access is re-applied, so both sides keep
their group access to the tree (the same semantics as the ddev handovers,
see [ddev integration](../concepts/ddev-integration.md)). The command
elevates via sudo itself; `--dry-run` validates and prints the plan without
sudo.

Guardrails: system roots and their subpaths (`/etc`, `/usr/local/...`) and
whole home directories are refused — hand over project trees, not systems
(`/tmp` subpaths are allowed). Symlinked paths — the operand itself or any
component of the chain leading to it — are refused too, as are operands
carrying a trailing or doubled slash, a `..` component anywhere in the
path, or a `.` component in mid-path or trailing position (`.` and `./x`
stay fine), or a spelling that starts with a dash (`-x` parses as a
command option — pass it as `./-x`): the kit never hands a tree over
through a link (`--dry-run` previews the link refusals — the form
refusals enumerated above abort the run before any preview). The
chown/chmod passes are ordered per direction so a planted link cannot steer
them; pre-arranged group/world-writable paths survive the passes in either
order. Sealed [git-protection](../how-to/git-protection.md) pointers (a `.git` pointer
file nailed with `chattr +i`) are skipped by both passes and stay untouched
— the seal refuses `chown`/`chmod` even for root, and the pointer already
carries `<developer>:opencode 664`; `--dry-run` announces how many a tree
has (issue #759). A `.git` pointer file as the OPERAND (`opk handover me
repo/.git`) is refused outright — hand over the project tree, not the
pointer (a plain `.git` directory stays a legal operand).

Direction — **ownership follows the writer**: `handover me` is for trees
*you* write (source code you take back, your checkouts);
`handover opencode` is for trees *container processes or the agent* write
into — ddev caches, build output trees, generated assets. The group never
changes, so either direction keeps full data-write access on both sides;
only metadata rights (explicit timestamps, `chmod`, `chown`) move with the
owner — hand a source tree over and it is *your* `chmod` and exec-bit
`git checkout` on it that fail next. Under the
rootless container backend that direction matters for
builds: container tooling that restores file metadata (gulp/vinyl-fs
`dest`, `rsync -t`, `cp -p`, `tar -xpf`) needs the owner to be the agent
user and aborts with `EPERM: ... futime`/`chmod` on developer-owned
outputs — after the data write already went through. If a container build
fails that way, hand its tree over:

```bash
opk handover opencode /var/www/vhosts/some-project/packages/ext/<ext>/Resources/Public
```

Careful with `opk handover me <whole project>` on projects with
container-written output trees: it re-owns those outputs to you, and the
next container build that restores their metadata fails with EPERM again —
expect a clean rebuild of container-written outputs afterwards.

When the takeover covers — or sits inside — a tree the project declares in
its `opk.json`, `handover me` warns before acting:

```bash
# from the project root:
opk handover me . --dry-run
```

```text
  warn     handover me: '.' takes back the declared container tree 'packages/ext/nb/Resources/Public'
     you are taking back a declared container tree -- expect a clean rebuild of its outputs
     'opk doctor' reports the state after; re-declare nothing, rebuild the outputs (#312)
```

The warning is advisory (the handover proceeds), fires before any sudo hop
— so `--dry-run` previews it too — and finds the policy exactly the way
[`opk doctor`](#doctor) does by default: searching upward from the
current directory, the nearest `opk.json` wins, and the declared paths
anchor at that root — not at the cwd. A broken `opk.json` skips the
warning with a warn row instead of blocking the takeover. After such a
takeover, re-run `opk doctor`: the at-risk rows it reports are
precisely the re-poisoned state, and `opk doctor fix` offers the
remedy per tree.

The
sibling command `opk config handover <project-root>` covers ddev's own
settings directories (a different writer); both failure modes live in
[troubleshooting](../troubleshooting.md).

## ensure-shared

Re-assert group-write on a `.ddev` tree a ddev run left without it — the
short form of the fix `opk status` prints for its
`ddev share … group-write missing` line. When the status scan cannot walk
a `.ddev` tree, it renders a counted `ddev share` skip warning instead of
a silent clean; no drift row is claimed for a tree that was not actually
scanned. Needed for agent-side ddev
sessions (they run without the healing hook), for ddev installs older
than 1.25.6 (every invocation re-capped the modes), and for the
tree-creating commands' explicit `0755`/`0644` writes, which ddev 1.25.6
still applies:

```bash
opk ensure-shared                     # heals ./.ddev
opk ensure-shared /var/www/vhosts/some-project/.ddev
```

Runs the kit's heal helper as the agent user (passwordless through the
kit's sudoers grant). The heal is an **owner-only chmod**: it widens the
mode of agent-owned entries to `g+w` and never touches ownership —
dev-owned entries without group-write are deliberately left alone
(`opk config handover <project-root>` re-runs the full handover if a tree
needs more). Heavy generated subtrees (`db_snapshots`, import dumps) are
pruned. Idempotent and best-effort: the heal never fails the calling
command, but it is not silent — when the tree walk dies (an unreadable
subtree, a vanished directory), it prints a warn naming the path and
cause, and the entries the walk could not reach stay unrepaired (re-run
once the cause is fixed). The warn surfaces on this command and on
direct helper runs; the automatic per-command heal inside the
developer's `ddev()` shell function stays silent by its own contract
(cheap, per-invocation). For tree state, `opk status`'s `ddev share`
scan reports drift on trees it can read (an unreadable `.ddev` entry
itself surfaces as a counted row) and deliberately stays silent on
subtrees it cannot reach and missing roots — the direct check for a
suspect tree is this command, whose walk-death note names the cause.
Background:
[ddev integration](../concepts/ddev-integration.md#team-git-workflows-group-write-on-ddev-created-content).

## ddev-hosts-add / ddev-hosts-check

Windows hosts bridge (WSL2): ddev runs as `opencode` and cannot manage the
Windows hosts file — your Windows browser cannot resolve custom-
`project_tld` domains. These commands stay on the developer side; the agent
never gets hosts-file access.

```bash
opk ddev-hosts-check   # what is missing?
opk ddev-hosts-add     # add it (Windows asks permission)
```

`ddev-hosts-add` runs `ddev hostname <name> 127.0.0.1` as your user for
every hostname missing from `C:\Windows\System32\drivers\etc\hosts` (project
name + TLD, `additional_hostnames`, non-wildcard `additional_fqdns`); ddev
elevates via `ddev-hostname.exe` and Windows shows its confirmation dialog
(needs working WSL interop). Both take an optional project directory
argument (default: the current directory); a hostname argument works from
anywhere:

```bash
opk ddev-hosts-add my-fancy-project.local
```

Hostnames under the default `*.ddev.site` TLD are never reported or added —
ddev's public wildcard DNS already resolves them. The status scan skips
`vendor/`, `node_modules/`, and `testdata/`: composer/npm packages ship
their own `.ddev` dirs which are not your projects.

## install.sh

Installs the kit. Stream it from GitHub or run it from a checkout; when
streamed, it self-fetches its sibling files from the same ref. The
stable one-liner lives in
[Getting started](../getting-started.md#install); master, branch, and
tag-pin streaming live in
[Streamed install and update (advanced)](../advanced/streamed-install-update.md).

| Flag | Meaning |
|---|---|
| `--yes`, `-y` | Skip all prompts, assume Yes (Standard mode with defaults) |
| `--projects <path...>` | Pre-define project roots, skip interactive selection |
| `--container-backend <docker-rootless\|podman-rootless>` | Non-interactive backend choice |
| `--skip-ddev-migration` | Do not export the dev user's ddev databases (no `Step 4b` dumps) |
| `--openchamber-policy <yes\|no>` | Pre-decide the OpenChamber policy pin (non-interactive installs) |
| `--ddev-settings <dev-owned\|ddev>` | Pre-decide the settings mode: `dev-owned` (recommended) or `ddev` |
| `--secure-git-config` | Enable `.git/config` hardening up front |
| `--force-unsupported-distro` | Skip the Ubuntu version whitelist, install anyway — at your own risk |
| `--migrate-agents <move\|copy\|skip>` | Bring the developer's agent resources into `/home/opencode` |

Flags may appear in any order; unknown options abort the install.
`--projects` consumes every following non-flag argument.

Flag notes:

- `--ddev-settings dev-owned` writes
  `disable_settings_management: true`; `ddev` keeps ddev managing
  settings.
- `--force-unsupported-distro`: the whitelist covers Ubuntu 22.04/24.04;
  Debian and other distros are never version-gated — see the
  [support matrix](../getting-started.md#supported-distros).
- `--migrate-agents` moves `~/.agents` **whole** (opencode's own
  namespace) plus `~/.claude/skills` **skills/ only** — credentials like
  `~/.claude/.credentials.json` stay in your home. Values: `move`
  (recommended), `copy`, or `skip`; default: ask (`--yes` = move).

Environment: `KIT_BRANCH` (default `master`) selects the ref to fetch
siblings from — any branch or version tag works (`stable` release mirror,
`master` dev channel, `feature/...`, `0.0.29`; see
[update channels](../how-to/update.md#channels)). The value is stamped as
`KIT_CHANNEL` in `install.conf`, which later `opk update` runs follow. Refs
are limited to `A-Z a-z 0-9 . _ / -` — anything else is refused before
anything runs, and `..` inside the ref is refused too (git refnames
cannot carry it).

## config.sh

Change settings on an installed kit.

```bash
sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh <command>
```

Flags: `--yes` (alias `-y`) assumes yes where config.sh would ask.

| Command | Meaning |
|---|---|
| `status` | Quick overview: git-config state + configured project roots |
| `projects list` | Show configured project roots |
| `projects add <path...>` | Register roots + apply group baseline + ddev handover |
| `projects remove <path...>` | Remove the `projects.conf` lines (files untouched) |
| `git-config on\|off\|status` | Manage the `.git/config` deny ([hardening how-to](../how-to/secure-git-config.md)) |
| `container-backend docker-rootless\|podman-rootless` | Switch the rootless backend |
| `container-backend status` | Show the configured backend + socket state |
| `refresh` | Re-apply the group baseline (chgrp/setgid/default ACLs) |
| `handover <path...>` | Re-run the group baseline + ddev handover for one project |
| `ddev-settings on\|off\|status` | Dev-owned projects: kit writes `disable_settings_management: true` |

Command notes: `container-backend` — see
[switch the backend](../how-to/switch-container-backend.md); `handover` is
the fresh-clone EPERM repair — see
[ddev integration](../concepts/ddev-integration.md); `ddev-settings` — see
[dev-owned projects](../how-to/dev-owned-projects.md).

## update.sh

Re-deploy the kit after an update; upgrades the opencode binary. The
regular interface is `sudo opk update` — see the
[update guide](../how-to/update.md). The streamed variant for any
channel lives in
[Streamed install and update (advanced)](../advanced/streamed-install-update.md).

Without `KIT_BRANCH` set, the deployed `update.sh` follows the channel
stamped in `install.conf`. Switch channels without editing it:

```bash
sudo opk update --channel stable   # or master, a feature branch, or a tag
```

Each fetched file is verified against the ref's `SHA256SUMS` manifest
before deploy (tags up to `0.0.60` predate it and abort with a named
error; `KIT_SHA_VERIFY=0` is the break-glass) — details in the
[security model](../concepts/security-model.md).

| Flag | Meaning |
|---|---|
| `--yes`, `-y` | Skip the confirmation prompt |
| `--refresh` | Force the full rescan; re-apply the group baseline (plain updates re-apply when stamps invalidate) |
| `--binary` | Also upgrade the opencode binary to the latest release **of the current major** |
| `--only-binary` | Skip every kit step, only upgrade the opencode binary |
| `--binary-path <file>` | Install a binary file (path needs a `/`; runs at most once as the opencode user to verify) |
| `--channel <ref>` | Switch the tracking ref for this and every future update (re-stamps `KIT_CHANNEL`) |
| `--major 1\|2` | Switch the opencode major (TUI registration flips with it) |
| `--version <ver>` | Upgrade to exactly this opencode version |
| `-h`, `--help` | Print the usage block |

Upgrades never cross majors silently: without `--major` / `--version` the
latest release **of the installed major** is used (2.x resolves through
npm; 1.x is statically pinned to 1.19.6 — the newest 1.x release when the
pin was set, since upstream's GitHub releases endpoint answers 2.x; a
future 1.x drop is re-pinned by hand). `opk upgrade-opencode` is the
shorthand for `update --yes --only-binary` — extra flags pass through:

```bash
sudo opk upgrade-opencode                 # latest of the current major
sudo opk upgrade-opencode --major 2       # switch 1.x -> 2.x (latest 2.x)
sudo opk upgrade-opencode --major 1       # switch back to latest 1.x
sudo opk upgrade-opencode --version 2.0.11
```

A hand-edited `install.conf` identity (`OPENCODE_USER` or
`OPENCODE_GROUP` other than `opencode`) is called out before the
confirmation prompt — both are stamps, not settings; see
[Files and paths](files.md).

Never touches `projects.conf` or the agent's `opencode.jsonc`. See
[update](../how-to/update.md).

## status.sh

Show the protection status: mode, the kit-update check (issue #358:
installed version vs the tracking channel; an available update counts
as a warning, offline stays an uncounted "unknown"), backend + socket
reachability, project roots, ddev runtime readiness, migration state,
the security-advisory check, the WSL2 `/mnt/c` exposure (including the
browser-bridge state), the
root-equivalent-access audit — whose closing `result` row reports
`no root-equivalent access found` only when every probe that ran
answered; a failed probe (`id -nG`, a socket stat, a socket hidden
under a non-traversable parent directory, a broken sudoers, a silent
sudo probe) renders an `incomplete` warning row instead, never a
clean negative, while the win-interop "unknown" on restricted drvfs
mounts stays an uncounted row (host geometry, not a failed scan). The
sudo-rules leg
runs as root only (`sudo opk status`) and renders no row without it —
and the leak
scan — followed by management
hints and the one-line verdict (the **Summary** row: *All green* or the
alert/warning tally). The git-heal section also carries the #703
wholesale-swap detection: a `.git owner` warn row per repository whose
`.git` directory owner differs from its project directory's owner, plus
the #653 integrity rows — a `heal drift` warn per gitdir whose
healed state diverged (sticky bit missing, group access/setgid dropped
from the group-shared 3770 shape, `config`/`hooks` not developer-owned
or effectively writable — group or other write; on ACL-carrying
entries the mask decides, and masked entries alone are the #836
birth-net state, not drift — or a symlinked `config`/`hooks` entry;
re-apply via `sudo opk update --refresh` (bare `sudo opk update`
re-heals storage gitdirs on every update; the classic re-pin is
stamp-gated), a
`gitdir ACLs` row for the gitdir's default ACLs (the
umask-independent birth net — issue #836, armed by the migration heal
and re-applied by every update per #840: presence is the designed
norm, absence warns), a `repo keys` warn for suspicious repo-scope config
keys (`core.fsmonitor`, `core.hooksPath`, `core.pager`, `core.editor`
— the row names the keys; the agent-writable surface the issue
names), a `planted` warn for non-`.sample` entries in
`.git/hooks` (an unreadable or vanished `hooks` dir renders a
`planted` skip note naming the cause instead of a silent zero),
and `worktree` warns for registration pointer files that
left the healed contract (developer-owned; classic trees also sticky
collection, no group write — the storage layout leaves them
group-writable by design) or for a worktree's `.git` pointer that no
longer points back at its registration (a swapped pointer; a stale
registration renders a prunable hint instead) (all display-only —
inspect before trusting git output; see
[the security model](../concepts/security-model.md)). A mode or owner
probe that cannot run — the gitdir, the worktrees collection or a
swap-check operand vanished between the listing and the probe, or an
ancestor lost search permission — renders a counted
`unknown — stat failed` row naming the cause instead of a silent
clean (the gitdir-level `heal drift` rows, the `.git owner` pair and
the `worktree` collection row). The
`Git protection` section reports the
[nailed pointer layout](../how-to/git-protection.md) — its rows and
their commands are described with the command.

`status` is the install-wide **green-board**: run it from anywhere —
it reads state and reports, never prompts, never repairs. Per-project
deep dives and guided fixes are [`opk doctor`](#doctor)'s job (the
[division of labor](#doctor), issue #368).

```bash
sudo bash /usr/local/lib/opencode-permissions-kit/management/status.sh
```

| Flag | Meaning |
|---|---|
| `--short`, `-s` | Print only the verdict line; the exit code carries the verdict |

Exit codes: `0` all green, `1` alert(s), `2` warning(s) only, `64` for a
usage error — the full report uses the same codes, so scripts can judge an
installed-but-degraded kit (pre-install exception: full mode exits 0,
`--short` exits 1 — use `--short` when absence must fail). A wiring abort
(a version-skewed kit library — the entry's guards refuse before any
section renders) also exits `1` in both modes: rc-only consumers cannot
tell it from alert(s); the discriminator is stdout (a wiring abort prints
no verdict line — the named function and the repair hint land on stderr
with `fix: sudo opk update`). The dispatcher's not-found guard (issue
#927) refuses `opk status`/`opk doctor` on a partially deployed kit the
same way: a missing entry script fails with the not-found line ("…
not found — is the kit installed?" is the message family, not
status.sh's internal repair hint) and exit `1` — never the shell's raw
missing-script failure, whose exit code (2 under dash) would collide
with the warnings verdict. The not-found line itself rides the ui
renderer's stdout channel — with an intact ui.sh and with the
dispatcher's plain damaged-library fallback alike (issue #978: the
fallback mirrors sh/ui.sh's channels, so a partially deployed kit
never shifts severities between streams); the stdout discriminator
above is unaffected because the row is not a verdict line. This is
the ui renderer's channel doctrine (decision record: issue
#1111): every `ui_*` severity helper renders on stdout by design —
`ui_error`'s hard aborts included — while stderr stays reserved for
the exception surface alone: the entry guards' bare-echo wiring-abort
repair hints (`fix: sudo opk update`) and the question helpers'
prompts (`ui_confirm`, `ui_ask`, `ui_menu`, the no-terminal abort row
and the EOF-decline note included). The same guards cover the
found-but-unreadable shape (issue #946): an existing-but-unreadable
entry script or sourced library (e.g. a half-deployed kit leaving a
file root-owned 0600) refuses with the readable-guard line ("…
exists but is not readable for this user" names the cause, with the
`fix: sudo opk update` repair hint) and exit `1` — the same raw rc-2
collision closed for the missing shape. Sites whose executor is root
by construction (the dispatcher's auto-sudo `config`/`update` arms) carry no
readability probe on purpose: root reads any mode bits, so a
caller-side probe could only wrong-refuse working deploys. The report's
own install.conf-unreadable shape degrades to a counted warn row ("install.conf
exists but is not readable for this user" — rows fall back to defaults;
`fix: sudo opk update`), so a conf-damaged cron `--short` run exits 2
instead of a silent green. Rows the
caller cannot judge at their own
privilege ("unknown — needs root to check") and optional-feature rows never
count toward the verdict: `sudo opk status` resolves the privilege
unknowns. Exceptions that always count include a managed binary that is missing,
unexecutable or corrupt (no privilege can fix that), a missing kit
library file from the checked helper families (a damaged deploy — the row
names the missing kit file and
the repair hint `fix: sudo opk update`; the advisories row names the
skipped security checks instead), and a
[git-protection](../how-to/git-protection.md) that is not enabled —
never configured, or declined (issue #764: the wholesale `.git` swap
stays possible for every project until the feature is turned on, so
that state is a warning, not an optional feature that is simply off).

The agent-config row in the Core section counts the same way (issue
#382): only a regular file at the agent's config path (`opencode.jsonc`,
fallback `opencode.json`) is a config — plain absence warns as `none`,
and a non-regular form at that path (dangling symlink, directory, fifo)
warns as `unusable`. On an installed host an effectively gone agent
config never exits clean; the pre-install exception above applies
unchanged (full mode exits 0 before the Core section runs).

On a terminal, the two project-root scans (the ddev-share group-write check
and the Windows-hosts check) show a live progress line while they walk your
project roots. The line is transient: it never appears in piped output, log
files, cron mail or `--short` mode. The scans run identically without
`python3` (losing only the progress display); a broken `python3` names
itself at each python-backed step — a missing one stays silent.

`--short` is cron/timer friendly — alert yourself only when something is
off:

```bash
# daily check: one line when green, the verdict line + non-zero when not
opk status --short || echo "opk: protection degraded — run 'opk status'"
```

Runs from a checkout too
(`sudo bash files/opencode-permissions-kit-lib/management/status.sh`) and
works **before** an install or after an uninstall — it reports "NOT active"
when the kit is not installed. Use it to check whether hardening is active
from any machine.

## uninstall.sh

Remove what the kit installed — a few documented leftovers stay behind
(see [uninstall](../how-to/uninstall.md)).

```bash
bash /usr/local/lib/opencode-permissions-kit/management/uninstall.sh
```

| Flag | Meaning |
|---|---|
| `--yes`, `-y` | Skip all prompts — each answered yes, the `opencode` user + home removal included |
| `--dry-run` | Show what would be removed, change nothing |
| `--debug` | Trace execution (`set -x`) |
