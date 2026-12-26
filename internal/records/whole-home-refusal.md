# Whole-home project root — refusal decision (issue #1210)

> Status: **IMPLEMENTED** — decided 2026-12-25, shipped by the #1210
> wave. The whole-home allow-with-warning posture ended; the refusal
> (writer + reader mirrors) and the loud legacy-row migration are the
> shipped state. Amended by the #1213 round-a/b fix waves (resolved-path
> legs, the empty-init contract).

**Decision:** the developer's whole home is refused as a project root —
at the writer (`sh/path-sane.sh` `project_path_sane`) and mirrored by
every conf reader (`sh/update-core.sh`, `sh/uninstall-core.sh`,
`management/config.sh`). Decided by the maintainer, 2026-12-25, in the
discussion following the #1167 triage; implemented by the #1210 wave.

## Why the allow-with-warning posture ended

The whole-home opt-in (registering `$HOME` itself in
`/etc/opencode-permissions-kit/projects.conf`) gave the agent group-write
over **every** file in the developer home — the group baseline runs
`chgrp` + `g+rw` over every entry (`sh/fs-baseline.sh`). The warning
(0.0.39a S4) named the binary-pickup consequence; the rc files are the
stronger one:

- `.bashrc` / `.zshrc` / `.profile` are the kit's **own write targets**
  (the rc-hook lines, `install-core.sh`'s rc loop). Under whole-home they
  become agent-writable plain files, and no gate notices — the rc-write
  gates cover only the symlink side. A planted line executes as the
  **developer** on the next login shell (WSL open, new terminal):
  deterministic agent-to-developer escalation, no race, no exploit
  primitive.
- The same reach made #1167 possible (the mkcert CA reuse arm: a
  root-run copy through an agent-plantable dev-home symlink, deterministic
  cross-UID disclosure). Its triage flagged the dev-side-source class as
  open-ended — the review corpus names `perm-model`/`race-toctou` the
  largest MED/HIGH class (53 findings, 23 MED/HIGH). Refusing the
  precondition closes the whole dev-home-operand family instead of
  gating arms one by one (#965 → #1166 → #1167 → the config.sh backup
  candidate).
- `opk handover` already refused whole homes outright ("hand over
  subpaths", `sh/handover-core.sh`). Project registration was the outlier;
  the allow had never been recorded as a decision (the warn dates from
  0.0.39a S4, where the reviewed scope was the agent-home refusal).

## The census caveat (why the refusal does not wait for a scan)

A pre-cut scan can only cover the maintainer-known fleet (~7 hosts, all
clean — no whole-home rows per the maintainer). The kit ships no
telemetry, so unknown public installs cannot be censused. Unknowable
usage is an argument **for** the refusal, not a gate on it: the reader
mirrors skip a legacy whole-home conf row **loud** (never silently
re-baselined), so every affected installation announces itself at its
next `opk update` — the migration completes the census passively.

## What shipped

- Writer: the whole-home warn became a refusal (rc 1 + a stderr row
  naming the rc-file reach). Four match dimensions (round a→b
  amendment): the two lexical spellings — `PROJECT_TILDE_HOME` (the
  tilde-expansion base, `$HOME` fallback) and the getent-resolved
  `DEFAULT_USER` home (the pr-00263 a F10 twin idiom) — plus their
  RESOLVED-PATH twins (realpath legs, round a A1: an alias spelling of
  the whole home — the target of a symlinked home entry — refuses too;
  bind-mount aliases stay a recorded residual). Subdirectories stay
  registrable; bare `~` refuses (it expands to the home itself).
- Readers: each conf reader skips a legacy whole-home row with its own
  loud row (never re-baselined, never handed over), carrying the
  identity-independent match dimensions (the getent spelling and its
  resolved twin); config.sh additionally keys the tilde spellings its
  writer adjacency provides (four dimensions there).
- Callers: the five generic refusal messages enumerate the new cause
  ("system path, symlink, whole home, or malformed form").
- Tests: `tests/unit/test-project-paths.sh` — the two
  acceptance-with-warning pins flipped to refusal pins, the getent-leg
  child-shell arms (relocated home + subpath control), the reader-parity
  mirror pin, the Q1 enumeration literal updated. The round-a→b fix
  waves added the alias-refusal stub pair (realpath STUB over fictional
  paths — a real scratch dir would sit under /tmp, the writer's own
  blocklist refuses it silently), the realpath mirror-count pin, the
  A2/A3 leg pins, and the round-b empty-init pin (a set -eu caller with
  a shape-gated DEFAULT_USER must reach a verdict, never the abort).
- Docs: `docs/how-to/manage-projects.md` (refusal + migration), the
  security-model entry (registration-time blast-radius bound), the
  `docs/reference/files.md` context sentence.

## Alternatives considered

- **Explicit opt-in flag** (`--allow-whole-home`): keeps the reach
  available as deliberate consent. Rejected — the rc-file escalation is
  not a trade-off a flag can make safe, and the flag would re-open the
  #1167 precondition family for every future arm.
- **Per-arm source gates only** (the #1167 fix shape): correct and
  shipped independently, but it leaves the precondition armed — every
  future root-run read of a dev-home operand re-pays the sweep.

## Relation to siblings

- #965 (kit-surface blacklist) and #1166 (pickup content arm) stay as
  the defense-in-depth layer for hand-edited confs and legacy rows —
  their consequence notes live in the gates themselves now.
- #1167 (mkcert CA dev-side source gate) stays fixable on its own; this
  decision removes its precondition for future registrations only.
