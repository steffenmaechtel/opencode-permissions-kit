# opencode 2.x service architecture — the start dance, session servers, background shells

> Status: **CURRENT** — opencode 2.6.x, probed 2026-12-31.
> Scope: opencode **2.x only** — 1.x carries no daemon/service layer; none
> of this applies there.
> Provenance: maintainer-commissioned investigation in the docs-loop
> wave 11 context (PR #1308, closed 2026-12-31). The scratch evidence
> (probe stamps, host stamps, logs, reviewer checkpoints) sat under
> /tmp/opencode/docs-loop-wave-11/ at investigation time; the durable
> record is PR #1308's round comments and closing summary. The kit-side
> compatibility design (what the kit does with 2.x) is
> [opencode-2x.md](opencode-2x.md); this record is the probed runtime
> behavior on this host.

## The two server tiers

Sessions and background shells ride different server tiers, and only
one of them is restart-exposed:

- **Sessions (tabs) run on stdio servers attached to their client
  process** (`serve --stdio --port 0`, spawned by the client at start).
  Their lifetime is the client's: the instance serving this
  workspace's client booted 17:54:35Z, survived the evening's three
  daemon replacements and the unresolved 19:32 spawn, and served a
  freshly opened tab at
  22:16:05Z. Tabs never trigger the dance and never suffer it — the
  maintainer's daily 2–3-tab workflow is structurally safe.
- **Background shells (the harness background facility) are tracked
  by the shared `--service` daemon.** Every daemon replacement cancels
  the tracked shells with an explicit notice ("Command cancelled
  because the server restarted") and leaves the processes alive as
  orphans whose completions stay silent. The agent-facing rules for
  all three loss shapes live in
  [agent/gates.md](../../agent/gates.md), "E2E suites (definition of
  done, parallel runs)".

## The start dance

The start dance — the mechanism of the restart rule in
[agent/gates.md](../../agent/gates.md) — replaces the daemon on
EVERY client start through the kit wrapper, regardless of directory
— measured identically for the parent
directory, a sibling child, and a parallel project
(/var/www/vhosts/nb_headless_content_blocks):

`--version` check → `debug config` → `serve --service` (the new
daemon) → `service stop` (the old daemon; the 19:32 dance ran no
stop line — see the root-cause section) → the `--standalone` client
and its stdio server. The new daemon boots location services for the
starting client's directory; sessions reconnect seamlessly.

Silent (no daemon effect): closing a client; a second CLI call while
the daemon is current (an `opencode stats` at 19:35:38Z spawned
nothing); `opencode run` through a non-current cached binary (each
call spawned a PRIVATE stdio server and touched the daemon not at
all — probed with and without a `-m` flag); opening a tab in a
running client.

## The consequences — three separated ball-loss mechanisms

1. **The `&`-launcher form** (the launcher rule in agent/gates.md,
   "E2E suites"; opk-agent-feedback#235): the launcher shell completes
   in seconds, the make processes run detached — no Shell entry for
   the suite, no notification ever.
2. **The timeout kill** (the no-explicit-timeout rule in the same
   section; opk-agent-feedback#133): a budgeted background run dies
   mid-suite (exit 143, no summary). The completion notice is not a
   reliable signal — delivered WITH the harness's timeout diagnosis
   in the clean probe, silent in the restart-confounded record — the
   log tail decides.
3. **The restart orphan** (the cancellation rule in the same section;
   PR #1308's probe): a server-restart cancellation notice cancels the
   shell's tracking, never the process; the orphan completes
   silently, and a re-launch beside it duplicates work into the same
   logs (PR #1306's e2e duty re-launched its pair directly after the
   cancellation notices).

## The root-cause instance

The 19:32:45Z restart that hit PR #1306's e2e duty came from the
LLM-tripwire session (repo-apollo, "opencode run --format json
Verhalten", building the invalid-model pin) calling the host
wrapper's `opencode stats --days 30`: the call spawned the shared
`--service` daemon, with no stop line — the workspace client's
stdio instance from 17:54 kept serving through it — yet PR #1306's
background shells were cancelled with restart notices within the
minute. What exactly the spawn displaced is unresolved; the full
causal chain (cancellation, orphan, duplicate re-launch, the
silently ending kill) is recorded in PR #1308's closing summary.

## The measurements (2026-12-31, UTC)

| Time | Event | Evidence |
|---|---|---|
| 17:54:35 | the workspace client's stdio server boots (later serving the 22:16 tab) | opencode log |
| 19:21:08 | a location ADDED silently to a running instance (repo-apollo) | opencode log |
| 19:32:39–45 | stats call spawns the daemon, no stop line; the 17:54 instance survives | log; PR #1306 |
| 21:43–21:46 | e2e probes: clean run notified; budgeted run killed (exit 143), also notified | PR #1308 round b |
| 21:50:21 | TUI start → the dance; tracked sleep cancelled, orphan silent at 21:51:51 | log; probe stamps |
| 22:10:09 | sibling-child start (repo) → the dance | opencode log |
| 22:12:32 | parallel-project start → the dance | opencode log |
| 22:16:05 | tab in the running client → the 17:54 instance serves it; no dance | opencode log |

## Operational reading

On this host every opencode start — any session, any directory —
replaces the shared daemon and thereby orphans every tracked
background shell of every session. Long-running background work (e2e
suites, CI watches) should treat a cancellation notice as a routine
event, not a failure: check the process (ps for the PID, the log's
tail) before re-launching, never trust a notice's absence, and read
run state from the log tail, never from the notice. The DB crosscheck
(session_part input records the background and timeout flags of every
shell call) turns any post-hoc "where did the ball go" question into
a one-query lookup.
