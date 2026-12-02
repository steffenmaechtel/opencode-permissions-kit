# Agent identity — the canonical `opencode` user and group

> Status: **CURRENT** (living reference). Decided 2026-12-02 from
> #881 WO-4; the open decision is tracked in #886.

## Decision

The agent user is always `opencode`, and the sharing group is always
that user's own usergroup `opencode`. `install.conf`'s `OPENCODE_USER`
and `OPENCODE_GROUP` are **stamps** the kit writes — not settings. A
hand-edited value is unsupported: `opk update` says so before its
confirmation prompt, and nothing in the kit follows such a value into
the surfaces the agent runs through.

## Why the keys exist at all

Two different origins (`git log -S` and `git grep <sha>`, measured
2026-12-02):

- `OPENCODE_GROUP` is the remnant of a removed feature. The initial
  commit carried `WWW_GROUP="www-data"` (`ca586e1f`, 2026-08-08,
  `files/setup.sh`): in the delegated model the sharing group was the
  developer's `www-data` or a custom group
  ([ddev-working.md](ddev-working.md) §5). The soft-only redesign made
  the agent user's primary usergroup the sharing group; the key lost its
  function and was renamed instead of removed (`2412bd6e`, 2026-08-15,
  legacy-key fallback kept).
- `OPENCODE_USER` was never a switch. It is in `install.sh` from the
  setup split on (`534bc3e9`, 2026-08-09) as a stamp: the installer pins
  the literal (`files/install.sh`, the `OPENCODE_USER="opencode"` default
  near the ui pairing guard) and never sources `install.conf`
  (`sh/install-core.sh`, the canonical-user gate's reachability note).
  The readers treat the key as untrusted input because the conf-value
  hardening waves taught them to (each gate cites its round:
  `#243 e X1`, `#670 a M2`, `#835 W3`, the `#842` class) — that is what
  makes the key look configurable.

## State (measured 2026-12-02 at 7acc0da5)

Enumerated by class; the raw sweep finds candidates, reading
classifies them:

- **Conf-reading surfaces** — resolve the identity from `install.conf`.
  The sweep (`git grep -E 'OPENCODE_USER' <sha> -- files/`, comment
  lines dropped: 296 references in 22 files; `OPENCODE_GROUP`: 82 in
  12) is an upper bound — it counts stamp defaults beside true conf
  reads — so the split below reads the sites, not the grep.
  Resolution runs in three shapes:
  - charset gate + canonical fallback on an EMPTY or shape-invalid
    value: `management/update.sh` (the `OPENCODE_USER` case gate),
    `sh/uninstall-core.sh` (`un_opencode_user_gate`), `bin/opk`
    (ensure-shared);
  - ungated read + canonical fallback on an EMPTY value only — a
    shape-invalid value is USED verbatim: `sh/git-protection-core.sh`
    (`_gp_agentuser`), `sh/git-heal-core.sh` (`_ghc_agentuser`),
    `git-heal/heal-index-head`, `sh/status-core.sh` (the
    ddev-as-opencode hop);
  - no gate, no fallback — REFUSES on an empty value and existence
    checks the name: `sh/handover-core.sh` (`opk handover opencode`).
  The ownership-deciding readers span the last two shapes: the heal
  and consent surfaces pass a shape-invalid value onward, handover
  refuses. (Three-shape split measured at 7acc0da5 and re-verified at
  HEAD in the PR #887 review-a fix wave; it replaces the earlier
  "one shared charset-gate idiom" claim.)
- **Pinned surfaces** — the literal `opencode`, no conf read
  (`/home/opencode`, `-u opencode`, `id -u opencode`,
  `ALL=(opencode)`; comment lines dropped: 63 code lines in 5 files).
  Classes: the sudoers RunAs target (`templates/sudoers.template` —
  `sh/sudoers-deploy.sh` substitutes `DEFAULT_USER` only), the wrapper's
  exec (`bin/opencode-as-opencode`, `sh/as-opencode-core.sh`), the
  developer's ddev hook (`sh/ddev-terminal.sh`), and the installer's
  home baseline (`sh/install-core.sh`, the `/home/opencode` operand
  paths beside a `$OPENCODE_USER` owner).
- **The kit knows.** The canonical-user gates (#824 D7) in
  `sh/install-core.sh` and `sh/update-core.sh` withhold the ddev hook on
  a non-canonical conf and remove a stale hook line.

### What a hand-edited conf does today

- The agent still runs as `opencode`: the wrapper exec and the sudoers
  RunAs target do not read the conf.
- `opk status`, `opk doctor`, `opk handover`, the heal hooks and the
  TUI mode display act on the named user.
- `opk update` (root) acts on the named user: `install_binary` stops
  that user's service and processes, `update_redeploy_git_safe` writes
  that user's global git config, `update_finalize_opencode_home`
  re-bases `/home/<user>`. That is why the notice sits before the
  confirmation prompt, not after the run.

## The notice (`opk update`)

`management/update.sh`, pre-flight, before the confirmation prompt: a
conf user or group other than `opencode` renders one warn row per
deviating key plus the remediation rows; canonical values render
nothing. Advisory by decision — the operator decides at the prompt.
Both values render sanitized: the user key passed the shape gate
upstream, the group key reaches `update.sh` without one. Pins:
`tests/unit/test-update-flags.sh` (extract-and-drive, the shape-gate
pin's idiom; the row assertions key on the row prefix because the
remediation detail names both keys).

Why doctor and status carry no gate: the unit suites drive both with
deliberately non-canonical fixture users — `tests/unit/test-doctor.sh`
runs its whole verdict matrix on `OPENCODE_USER=root` (uid 0 is the one
daemon uid every host has), `tests/unit/test-status-core.sh` on
`opencode-ghs-agent`. A hard "not `opencode` → refuse" gate there would
redden those suites, and the alternatives cost more than the hazard: a
production seam that disables the gate, or a suite-wide fixture rewrite
onto the real `opencode` user (host-dependent — present on kit hosts,
absent on CI; `tests/AGENTS.md` "Test sandbox" is the reason the
fixtures carry fake names).

## Rules for new code

Live in [agent/conventions.md](../../agent/conventions.md) "Agent
identity (user and group)".

## Open decision

Keep the seam as is (guarded by the notice), build the keys out into a
real setting, or remove them and pin the literal everywhere — options,
measured cost shapes and the filing session's lean are in #886.
