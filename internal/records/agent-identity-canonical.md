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

## State (measured 2026-12-02: raw counts at 7acc0da5, per-reader
classification at HEAD)

Enumerated by class; the raw sweep finds candidates, reading
classifies them:

- **Conf-reading surfaces** — resolve the identity from `install.conf`.
  The sweep (`git grep -l OPENCODE_USER -- files/` at HEAD) lands 22
  files; every resolution site was read and classified (PR #887 fix
  wave b, 2026-12-02). Resolution runs in four measured classes —
  three clean shapes and one hybrid; the comment-dropped reference
  count (296 of 320 raw in 22 at 7acc0da5; `OPENCODE_GROUP`: 82 of
  98 raw in 12) counts uses beside resolutions — an upper bound on
  true resolutions, a floor of the raw grep:
  - **Gate + canonical fallback on an EMPTY or shape-invalid value**
    (10): `management/update.sh`, `management/config.sh`,
    `management/status.sh`, `sh/uninstall-core.sh`
    (`un_opencode_user_gate`), `bin/opk` (ensure-shared),
    `bin/ddev-as-opencode`, `bin/ddev-migrate`, `sh/ddev-migrate.sh`
    (export arm), `bin/setup-container-backend` (with a following
    existence refusal of the name), `git-heal/heal-index-head` —
    the last two joined in the issue #860 gate wave (2026-12-02,
    re-classified at the wave's own HEAD). Each resolves at its own
    site; nothing sources `management/config.sh` (`opk config` execs
    it as a subprocess), so there is no inherited-gate shortcut:
    every member owns its gate. Six members split the empty
    fallback from the gate — `bin/opk`, `bin/ddev-as-opencode`,
    `bin/ddev-migrate`, `sh/ddev-migrate.sh`,
    `bin/setup-container-backend`, `git-heal/heal-index-head` —
    same observable contract.
  - **Ungated read + canonical fallback on an EMPTY value only; a
    shape-invalid value is USED verbatim where the reader reads the
    conf itself** (5): `sh/git-protection-core.sh` (`_gp_agentuser`),
    `sh/git-heal-core.sh` (`_ghc_agentuser`),
    `sh/status-core.sh` (the
    ddev-as-opencode hop — entry-gated upstream through
    `management/status.sh`, so verbatim use is unreachable via the
    shipped entry), `tui/kit-mode.tsx`, `tui/kit-mode-2x.tsx` (regex
    conf read; empty reads as no-bypass).
  - **No gate, no fallback — refuses on empty, existence-checks the
    name** (1): `sh/handover-core.sh` (`opk handover opencode`).
  - **Hybrid — refuses on empty but gates + falls back on a
    shape-invalid value** (1): `sh/doctor-core.sh`
    (`doctor_daemon_user`).
  The remaining sweep sites carry no own resolution: the pinned
  literal class (`files/install.sh`, the `OPENCODE_USER="opencode"`
  default; `sh/install-core.sh` — its #824 D7 gate is
  defense-in-depth, unreachable while install.sh never sources the
  conf), entry defaults feeding a gated core
  (`management/uninstall.sh` feeds uninstall-core's gate) and
  consumers of already-gated values (`sh/update-core.sh`,
  `sh/path-sane.sh` — empty-only fallback at its own site, callers
  feed gated values). The `OPENCODE_GROUP` readers (82/12) are
  unclassified — recorded for #886. The #896 sweep (pr-00900 round a
  S1/S2) enumerates them: `sh/handover-core.sh` `_ho_group`,
  `sh/git-protection-core.sh` `_gp_group`,
  `git-heal/heal-index-head` `_gh_group` (env seam
  `GH_AGENT_GROUP` rides the same read), and the sourced fallbacks in
  `management/config.sh` / `management/status.sh` /
  `management/update.sh` / `sh/uninstall-core.sh`. Mitigation matrix,
  per site (pr-00900 b C3): heal-index-head `_gh_group`,
  `management/config.sh`, `management/status.sh` and
  `sh/uninstall-core.sh` carry the live-group-wins mitigation (the
  conf value survives only when `id -gn` of the already-gated
  OPENCODE_USER fails); `sh/handover-core.sh` `_ho_group` and
  `sh/git-protection-core.sh` `_gp_group` have NO live probe — the
  conf value is used verbatim; `_gp_group` falls back to the canonical
  literal on empty, while `_ho_group` has no fallback at all (an empty
  value refuses via `_ho_err`, exit 1 — pr-00900 c E4);
  `management/update.sh` has no sourced-group consumer at all (its
  NEW_OPENCODE_GROUP is live-derived from the gated user, the conf
  value feeds only the #881 WO-4 notice row). Argv shapes are
  mid-spec or post-flag at every site (no flag steering); the sites
  share the same pending-#886 disposition and need no per-site gates
  regardless of that decision's outcome — they dissolve with (or are
  rebuilt by) whatever #886 decides for the key. **#932 superseded
  that disposition for the GROUP key** (pr-00932 wave a, 2026-12-07):
  every `OPENCODE_GROUP` consumer now carries the shape gate
  (charset twin, canonical fallback — the sourced fallbacks
  config.sh / status.sh / uninstall-core.sh, handover and
  heal-index-head WARN sanitized; `_gp_group`'s helper gate stays
  quiet because it runs per call — N invocations per run — and the
  non-canonical value is surfaced by opk update's notice) AND the
  live-group-wins resolution (`id -gn` over the
  gated agent name) — `_gp_group` and `_ho_group` lost their no-live
  gap, the storage lockout (a stale conf group re-pinning adopted
  gitdirs, round-2 MED) and the birth-net split (g:CONF vs g:LIVE on
  the same storage gitdir) are closed; heal-index-head's group value
  gained the shape gate its user twin already had. The conf-stamp
  write arms are charset-gated at every writer of the three keys
  (install-core's heredoc stamp + provisioner re-stamp, update-core's
  OPENCODE_GROUP re-stamp, config.sh's backend-key rewrite) — the
  conf is sourced as root, a newline-bearing value could inject
  adopted lines. The gates are seam-neutral: they hold under all three #886
  options (A builds its validation on them, B deletes them with the
  key, C+ keeps them as the guard).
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
