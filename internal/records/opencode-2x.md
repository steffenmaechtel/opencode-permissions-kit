# opencode 2.x compatibility — design record

> Status: **CURRENT (work in progress).** What the kit does today to stay
> compatible with opencode 1.x **and** 2.x (2.x ships through the npm
> registry — `@opencode/cli-<target>`, dist-tag `latest`; GitHub
> `releases/latest` answered 1.x until the 2026-12-03 flip, answers 2.x
> since — the kit's 1.x resolve is statically pinned, §8 + §10 item 5),
> what was verified, and what is
> still open. Issue #80. The 2.x migration guide
> (<https://opencode.ai/v2/docs/migrate-v1/>) is the upstream reference;
> where wording differs from the code, the code wins. Claims verified
> against the code 2026-10-23 (issue #176); the 2026-12-03 flip/pin
> claims in the header were re-verified against the shipped code and
> the upstream releases API on 2026-12-04 (pr-905).

## 1. What changed in opencode 2.x (kit-relevant)

| Area | 1.x (latest releases today) | 2.x (tags) | Kit impact |
|---|---|---|---|
| Process model | one binary per invocation | CLI is a **client**; commands ensure a shared background service (`opencode serve --service`, port `0xc0de`, password in `~/.config/opencode/service.json`, `0600`) or spawn a private `--standalone` server child | tools run **server-side** — env transport and lifecycle had to be re-anchored (§3) |
| Config files | `~/.config/opencode/opencode.json[c]` + project `opencode.json[c]` | same locations; v1 shapes normalize **in memory** (source files untouched) | **none** — the kit's global template and project opt-ins work unchanged |
| Permissions | `permission.bash` map, last match wins | same input, migrated to an ordered `permissions` array (`bash` action becomes `shell`) | detection semantics identical (§2) |
| `debug config` | one merged JSON object | **list of document entries** (lowest → highest priority), each with normalized `permissions` | parser extended (§2) |
| Service staleness | — | a running service answers with its **boot-time snapshot**; root-owned config edits (`sudo tee`, `sed -i`) need seconds to reload | probe stops the service again (§4) |
| Binary replace | — | the running service holds the binary (`ETXTBSY` on `cp`) | update stops the service first (§5) |
| Subcommands | `agent`, `plug`, `providers`, `account`, `github`, `pr`, `db`, `generate`, `web` … | `agents` (nested), `plugin`, `auth`, `api`, `service`, `pair`, `mini`, `update` (alias) | HEADLESS list is a union (§6) |
| `--version` output | bare (`1.18.31`) | `opencode v2.0.3` | `OPENCODE_MAJOR` stamp (§7), e2e normalization |
| serve output | `opencode server listening on …` | `server listening on …` | common substring checked in e2e |
| `OPENCODE_SERVER_PASSWORD` | primary | still honored (legacy fallback), primary is `OPENCODE_PASSWORD` | env_keep unchanged for now |
| TUI config | layered `tui.json(c)` | one global `~/.config/opencode/cli.json` (auto-migrated) | **open** (§9) |
| Plugins | v1 plugin API | **v1 plugins do not run** ("moving a file is not enough") | **open** (§9) |

## 2. Detection: same question, new answer shape

The wrapper's container-tool opt-in (issue #81) asks opencode itself via
`opencode debug config`, as the opencode user from the cwd. 1.x answers
with the merged config object; 2.x answers with the document-entry list.
`jsonc-parser.py --tools -` understands both: the v1 `permission.bash`
map (file order, last match wins) and the 2.x entries (documents in
priority order, `shell`/`bash` rules, concatenated in order, last match
wins). Rules with actions other than `shell`/`bash`/`*` never count.
The file fallback (the project-only scan) also accepts a 2.x-shape
top-level `permissions` array in project `opencode.json[c]`, appended
after the v1 map so 2.x records win (0.0.38 C14; noted 2026-10-23,
issue #176).

Config files themselves stay in the v1 shape on both majors — 2.x
normalizes on load and never rewrites them (verified against the
migration guide and live probes).

### 2b. The deny-all `"*"` key: honored on load AND in evaluation (#570)

The default-user lockout (`templates/opencode-deny-all.jsonc`) rests on
the v1 `"permission": { "*": "deny" }` catch-all surviving into
evaluation — for years pinned only as deployed content, never behaviorally
(issue #570). Verified 2026-11-17 against the real evaluator (the
`session.permission` HTTP route, no LLM — the section 3b probe machinery):
opencode **1.19.6** and **2.3.0** both evaluate `shell`, `read`, `edit`,
`webfetch`, `glob`, `grep` asks as `"deny"` under the deployed lockout,
so the v1→v2 in-memory migration keeps the non-action `"*"` key and the
wildcard matcher honors it on both majors.

One gap the probe surfaced: `"*"` does **not** cover the
`external_directory` action. On 2.3.0 it evaluates `"allow"` under a bare
`"*": "deny"` and `"deny"` only with the explicit
`"external_directory": "deny"` key (the agent template always had it; the
deny-all template gained it with #570, plus `"autoupdate": false` — a
bypassed binary must not self-update either). The explicit key holds on
1.x too: probed on 1.18.15 (the pinned OLD/offline-fallback version) with
the final template, all five probed actions — `external_directory`
included — evaluate `"deny"`, and the CI e2e-1x lane ran the un-gated
6b-2 lane green on the resolved 1.x release (run 44153973870, 2026-11-17,
review a S1 verification). The e2e suite pins both
behaviors (run.sh section 6b-2): the real binary runs as the default user
against the deployed config — the exact bypass scenario — and every probed
action, `external_directory` included, must evaluate `"deny"`. Un-gated by
version on purpose: an upstream regression here must redden the suite,
not skip.

## 3. Session servers: force `--standalone` on 2.x

The kit's env transport (`DOCKER_HOST`/`XDG_RUNTIME_DIR` exported before
the `sudo -u opencode` exec) assumes the exec'd process **is** the
session. On 2.x the default is the shared background service whose
environment comes from its own registration — a reused daemon never saw
this wrapper's exports, and the per-project container opt-in breaks.

Session starts (the TUI default — no args or flags-only — `run`, `mini`)
therefore get `--standalone` appended on 2.x: a private server as a child
of the exec'd process, full env inheritance, dies with the session. The
flag exists only in 2.x, so it is gated on `OPENCODE_MAJOR` (§7). An
explicit `--server`/`--standalone` in the user's args always wins — the
wrapper never adds the flag then. `serve` keeps its own foreground-server
path; query subcommands keep the service path (they run no tools).

## 4. Probe hygiene: no cross-start service state

A cold-starting service can answer `debug config` with an **error
object**; a long-lived one answers with a **stale snapshot** (root-owned
edits reload only after seconds). Both were observed in the e2e as
"banner missing" and "fresh global allow invisible". Two guards:

- **Shape validation**: piped probe output that is neither the 2.x entry
  list nor a dict carrying `permission`/`permissions` makes the parser
  exit 3 = "not trustworthy" → the wrapper falls back to the project-only
  scan instead of trusting "no tools".
- **Time bound**: the probe runs under `timeout 10` (best-effort, no
  timeout(1) → unbounded). 2.x assigns the background-service port per
  CHANNEL, not per user (`127.0.0.1:0xc0de`): a bare 2.x opencode run by
  the default user (the known bypass scenario — deny-all config
  mitigates permissions, not ports) blocks the opencode user's service,
  and `debug config` then retries forever. Without the bound even
  `opencode --version` hangs after the banner (observed on a real WSL).
  The service stop after the probe is time-bounded the same way.
- **Service stop**: after a probe on 2.x the wrapper stops the background
  service again (graceful `service stop`). Every probe then reads fresh
  files, and no stale registration survives a wrapper crash. This matches
  the kit's per-invocation model; the next 2.x command re-ensures the
  service. Cost: a service boot (~2–4 s) per 2.x wrapper start — accepted
  for correctness while 2.x settles.

## 5. Binary upgrades: stop the service first

`opk upgrade-opencode` / `update.sh --binary-path` replace
`$LIBDIR/bin/opencode` — on 2.x a running service holds that file
(`Text file busy`). `install_binary()` stops the service first (graceful,
then a pkill fallback that catches a wedged daemon; both best-effort,
1.x ignores the unknown subcommand) and re-stamps `OPENCODE_MAJOR`.

*Issue #99:* version upgrades never cross majors silently. Without flags
the latest release **of the installed major** resolves — 1.x through
GitHub `releases/latest`, 2.x through the npm dist-tag `latest` of
`@opencode/cli-<target>` (§8's channel split, now in `update.sh` itself;
a resolution off the requested major fails loudly instead). `--major 1|2`
switches majors explicitly, `--version <ver>` pins an exact release. A
major flip re-anchors the TUI registration immediately
(`sync_tui_registration`: plugin dir on 2.x, removed on 1.x — the 1.x
tui.json/danger theme are major-agnostic and stay), even in
`--only-binary` runs.

## 6. Headless classification: subcommand union

The wrapper's HEADLESS list keeps every 1.x name (`console` included,
#91; `console`/`auth` fall back to the opencode home as cwd when the
inherited one is unreadable — device logins carry no project context)
and adds the 2.x additions `api`, `auth`, `plugin`, `service`, `pair`,
`update`. 2.x `mini` is an interactive UI and stays bannered like
`tui`/`attach`.

## 7. `OPENCODE_MAJOR` stamp

`install.sh` stamps the installed binary's major into `install.conf`
(`OPENCODE_MAJOR=1|2`, derived from `--version`: `opencode v…` → 2, a
bare version line → 1; an unparseable probe keeps the previous stamp).
`update.sh` re-stamps after a binary replacement only when the new
binary's version line is parseable — otherwise the stamp is kept and a
warning printed (0.0.44a V5 / 0.0.44b W4; corrected here 2026-10-23,
issue #176). For a missing stamp (older kit versions) the wrapper
resolves the major at runtime by reusing the advisory probe's bounded
`--version` line — same first line, no second serial probe (0.0.44a
V21); a direct `timeout 10` probe runs only when `sh/advisories.sh`
is absent. Accepted trade (0.0.44b W10): when the 5 s advisory probe
fails, the major fail-opens to 1 without a retry — `--standalone` is
dropped for that one start and self-heals on the next. All 2.x-only
behavior hangs off this one variable.

## 8. Proving it: version-pinned e2e

2.x ships no GitHub release assets — it distributes through the **npm
registry** (`@opencode/cli-<target>` packages, resolved by the official v2
installer `https://opencode.ai/v2/install` via
`opencode.ai/update/api/latest/cli/npm`; GitHub `releases/latest` stays
1.x). The e2e cache therefore picks the download source by major
(`tests/e2e/lib.sh`, `e2e_fetch_opencode`): 1.x from GitHub release
assets, 2.x from npm (legacy `@opencode-ai` scope as fallback for
pre-migration versions) — `make e2e E2E_OC_VERSION=2.0.11` works on any
online machine without pre-seeding. Building from source via the recipe
below remains the option for unreleased tags. Since the 2026-10 flip
(issue #197) the default (empty `E2E_OC_VERSION`) resolves the current
2.x from the npm dist-tag `latest` (`npm_dist_latest` in lib.sh,
anchored `2.*` gate — the flip signal; GitHub `releases/latest` stays
1.x and is the `E2E_OC_VERSION=<pin>` escape hatch for explicit 1.x
runs; an unreachable registry falls back to the newest cached **2.x**
binary — a cache without any 2.x degrades to the newest cached version
with a named off-major warning, #224 a W1). With the 2.x default, the
upgrade test
(`E2E_OLD_VERSION=1.18.15`) covers the production 1.x → 2.x path by
default. Verified green against **2.0.11** (2026-09-20,
binary built from the tag with the recipe below, suite re-run against the
npm-downloaded binary): `e2e` + `e2e-rootless` + `e2e-ddev` (261 + 47 + 70
checks, zero failures) — no breaking changes against the kit's 2.x
handling; the upgrade path (1.18.15 → 2.0.11 via `opk upgrade-opencode`)
is covered by the `e2e` run. Earlier pins: 2.0.6 (`e2e` + `e2e-rootless`,
261 + 47) and 1.x latest (258 + 47). CI ran the suites against the
current 2.x release as a second lane from 2026-09-23 (`e2e-2x`,
`e2e-rootless-2x`, `e2e-ddev-2x`). Flipped 2026-10-22 (issue #197):
the DEFAULT jobs (`e2e`, `e2e-rootless`, `e2e-ddev`) resolve the npm
dist-tag `latest` (2.x — what the installations run) and fail loudly
outside `2.*`; the renamed `-1x` twins (`e2e-1x`, `e2e-rootless-1x`,
`e2e-ddev-1x`, same triggers/cadence as their default lanes) resolve
GitHub `releases/latest` and fail loudly outside `1.*` — the mirror
flip signal for the legacy major. The lanes swapped cache-key
schemes with the flip (default = the former `opencode-e2e-2x-*`
keys, `-1x` = the former `opencode-e2e-old*-latest*` /
`opencode-e2e-latest*` keys), byte-identical, so both stayed warm.
All e2e jobs — both lanes — also skip on non-e2e-input changes:
push/PR runs go through a dorny/paths-filter `code` set first;
schedule and manual dispatch always run (noted 2026-10-23, issue #176).
*Update 2026-10-23 (lane-naming wave):* the job names are
major-explicit now — no bare default name survives, because those
silently changed meaning at every flip. The 2x lanes are
`e2e-2x-git-distro`, `e2e-2x-git-latest`, `e2e-rootless-2x`,
`e2e-ddev-2x`; the 1x lanes keep their names. The core suite's git
dimension (issue #118) dissolved from a matrix into the explicit
`e2e-2x-git-*` pair (stable per-leg check names; a job-level skip can
no longer collapse the legs). Convention: no git suffix = git-distro.
`test-unit.yml`'s job is `unit`, `advisory-watch.yml`'s is
`advisory-watch`. Resolutions, gates, tokens, and cache keys are
unchanged — this was naming and job structure only. The schedule
cadence flipped the same day too: all three test workflows run
**daily** now (05:07 / 05:17 / 05:27 UTC, verdict chain kept; issue
#78's weekly cadence until then) — upstream drift on a quiet master
is now bounded to one day, not seven.
*Update 2026-12-03 (releases/latest flip):* the flip signal fired —
GitHub `releases/latest` resolved **2.4.4** and the `-1x` lanes'
anchored `1.*` guards failed their jobs exactly as designed (the §10.5
trigger). Flip window measured from the lanes themselves: master's
`e2e-1x` still green at 2026-12-03T05:28Z (run 47042821189, job-level
success — the resolution then still returned 1.x), first red run
21:26Z (PR #899's pull_request run). That window is also the
corroboration basis for the cache-warmth claim: the last green
resolutions resolved `releases/latest` = the newest 1.x release =
1.19.6, so the byte-identical post-pin cache keys stayed warm. Per
maintainer decision the lanes are **statically pinned to 1.19.6** —
instead of being dropped or re-sourced dynamically from the releases
list; bump the literal when a new 1.x release warrants it.
The releases/latest URL must stay absent from the workflows
(test-workflows.sh pins both the pin and the absence).

### Build recipe (local, containerized)

Prereq: a read-only checkout of the opencode source at the wanted tag
(`git checkout v2.0.11`); the bun container tag must match the checkout's
`packageManager` field in `package.json` (2.0.x pins `bun@1.4.2`).

```bash
VER=2.0.11
docker run --rm \
  -v /path/to/opencode-checkout:/src:ro \
  -v "$(pwd)":/out \
  oven/bun:1.4.2 bash -c '
    set -e
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >/dev/null && apt-get install -y -qq git unzip curl >/dev/null
    cp -a /src /work && cd /work
    bun install
    OPENCODE_VERSION='"$VER"' BUN_COMPILE_RELEASE=bun-v1.4.2 \
      bun packages/cli/script/build.ts --target=opencode-linux-x64 --skip-web-ui
    cp packages/cli/dist/cli-linux-x64/bin/opencode /out/opencode-'"$VER"'
    /out/opencode-'"$VER"' --version'
```

Notes:

- `OPENCODE_VERSION` pins the `--version` stamp; without it the build
  derives the next version from the npm registry.
- `--skip-web-ui` omits the embedded web app (not needed for kit
  purposes); drop it to build the full artifact.
- Takes ~8 minutes (dominated by `bun install`); the binary is
  ~175–190 MB (2.0.11: 175 MB, 2.0.6: 187 MB).
- Two quirks observed: store and invoke the binary **inside a
  directory** (e.g. `…/bin/opencode` — the kit's layout); a binary
  placed at a bare path like `/tmp/opencode` collides with 2.x's runtime
  extraction dir and fails with `EEXIST`. And `--target` wants the full
  name `opencode-linux-x64`, not `linux-x64`.

The suite fetches pinned 2.x versions from npm on demand (see above);
manual cache seeding (`repo/tests/e2e/cache/opencode-$VER/opencode`,
executable) is only needed for offline runs or source-built binaries:
`make e2e E2E_OC_VERSION=$VER`. To install such a binary on a real
machine: `sudo opk upgrade-opencode --binary-path …` (re-stamps
`OPENCODE_MAJOR`).

## 9. Open items

- **Service port collision**: 2.x binds the background service per channel
  (`0xc0de`), not per user — the default user running bare 2.x opencode
  blocks the opencode user's service (probe time-bounded, see §4, but the
  session itself would also suffer). Watch for an upstream fix or a kit
  side service-port config once 2.x ships release assets.
- **kit-mode.tsx port — DONE** (kept for context): `kit-mode-2x.tsx` is
  the v2 CLI-plugin port (same strings/contract, footer.status slots,
  theme tokens, `Plugin.define` entrypoint). Registered as a **discovered
  plugin directory** — `~/.config/opencode/plugins/opencode-permissions-
  kit/tui.tsx`, symlinked into LIBDIR (single source of truth, watcher
  reloads on kit updates) — for both users, OPENCODE_MAJOR-gated in
  install.sh/update.sh. File paths in cli.json `plugins` are deliberately
  skipped by the TUI reconciliation (verified in a live 2.0.6 TUI:
  registered-but-not-loaded); `py/tui-register.py` stays as the cleanup
  tool that unregisters such inert entries from earlier kit versions.
  uninstall.sh removes the plugin dir and the entries. Verified in a live
  tmux-driven 2.0.6 TUI: the mode row renders in home + prompt footers
  and the plugin dialog lists `opencode-permissions-kit-mode` as local.
- **cli.json management — DONE** (kept for context): see above — additive
  entry management only, user keys and entries survive, unparseable or
  wrong-shaped files are left untouched.
- **Service-mode ergonomics**: once 2.x is `releases/latest`, reconsider
  per-start service boots vs. keeping the service warm with a staleness
  guard (e.g. mtime probe of the config files).
- **`OPENCODE_PASSWORD` env_keep**: 2.x's primary name; add to sudoers
  env_keep when third-party UIs adopt it (legacy name still works).

## 10. Adoption plan (working notes)

How the compatibility work rolls out — decided 2026-09-16, session over
issues #80/#81:

1. **Now — branch stays open.** `feature/opencode-2x-compat` waits while
   the real-WSL install (kit from the branch, 2.0.3 built from source)
   gets manual observation. Holding is risk-free: every 2.x behavior is
   gated on `OPENCODE_MAJOR`, and both e2e suites are green against
   1.x latest (unchanged behavior) and 2.0.3.
2. **CI runs 2.x alongside 1.x — shipped 2026-09-23.** (History: CI
   originally could not run 2.x at all. No release assets existed for
   the v2 tags, so the e2e download path 404s. Building from source in
   CI (bun, ~8 min) or pulling upstream workflow-run artifacts (auth,
   90-day expiry, fragile) was considered and rejected as premature.
   The proof stayed local: version-keyed cache in `tests/e2e/cache/`
   makes repeat runs cheap. The moment upstream ships release assets,
   `E2E_OC_VERSION` works in CI unchanged — add the job then.)
    *Update 2026-09-20:* the technical blocker is gone — v2 publishes
    npm tarballs (`@opencode/cli-<target>`, dist-tag `latest` = 2.0.11)
    and the e2e fetches 2.x pins from there (§8). Adding the CI job is
    now a cost decision, not a feasibility one.
    *Update 2026-09-23:* decided and shipped — the e2e workflows run the
    suites a second time pinned to the npm dist-tag `latest`, resolved
    at run time (§8); runner cost accepted for PRs, master pushes, and
    the weekly drift runs.
    *Update 2026-10-22 (issue #197):* the lanes flipped — 2.x is the
    DEFAULT everywhere (lib.sh's empty-`E2E_OC_VERSION` resolution and
    the default CI jobs resolve npm dist-tag `latest`), and 1.x is the
    explicit, named `-1x` lane (GitHub `releases/latest`, guarded
    `1.*`), kept while the kit still ships 1.x support. Same cadence
    as the default lanes (PR twins + ddev on pushes/weekly). The
    optional install.sh bootstrap moved to the v2 installer URL the
    same day (see §10.5).
3. **Merge as a normal PR** once manual validation satisfies. Everything
   is already in production shape; nothing in the PR depends on 2.x
   being released.
4. **Follow-ups, in order**: ~~`kit-mode-2x`~~ (done — see §9, ported on
   this branch), ~~the CI job~~ (done — shipped 2026-09-23, see §8),
   then the §9 ergonomics items.
5. **Urgency trigger**: when upstream flips `releases/latest` to 2.x,
   every fresh kit install pulls a 2.x binary — the merge becomes
   time-critical on that day. Monitor cheaply with
   `git ls-remote` / the releases API at session starts.
   *Update 2026-09-20:* GitHub `releases/latest` is no longer the only
   flip signal — the v2 channel is already `latest` on npm and in
   opencode.ai's update API, while `releases/latest` stays 1.x. What
   actually gates fresh kit installs is the **old** installer URL the
   kit reuses (`https://opencode.ai/install`, still GitHub/v1
   resolution); watch that it does not switch to the npm/update-API
   resolution of `/v2/install`.
   *Update 2026-10-22 (issue #197):* the kit no longer waits on that
   URL — install.sh's optional bootstrap (opencode missing) streams
   `https://opencode.ai/v2/install` directly, so fresh machines get
   the current 2.x through the npm channel (verified: the v2
   installer keeps the `~/.opencode/bin` layout and the `--binary`
   flag, so install.sh's pickup paths are unchanged). Residual
   watch: the v1 URL's retirement upstream (harmless to the kit) and
   `releases/latest` flipping to 2.x, which retires the `-1x` CI
   lanes' premise — they fail loudly when it happens.
   *Update 2026-12-03:* the trigger fired — `releases/latest` resolved
   2.4.4 and the `-1x` lanes' guards went red on schedule (§8). The
   lanes were not dropped: statically pinned to 1.19.6 (maintainer
   decision, 2026-12-03). OPEN (shipped code, separate wave):
   `resolve_latest_opencode_version`'s major=1 arm in update-core.sh
   still resolves `releases/latest` — since the flip, every 1.x
   install's upgrade resolve fails loudly (its designed fail-loud
   contract); it needs the same treatment (pin or releases-list
   re-anchor) in a shipped-code wave.
   *Update 2026-12-03 (issue #903, CLOSED):* the shipped-code wave took
   the pin — the major=1 arm statically resolves 1.19.6 (maintainer
   decision, CI parity with pr-901), asks no resolve request at all,
   and keeps the fail-loud refusal for any non-1 major (the #99
   never-cross-majors contract). The releases-list re-anchor stays the
   recorded alternative: if another 1.x release lands, re-open the pin
   by hand — the literal and its flags live in the update-core.sh pin
   arm (value-shape tripwire), the test-update-flags.sh 2b/2b-3 pins and
   the :580-line requested-major source pin in the same suite, and the
   three docs pages embedding the version (reference/cli.md,
   how-to/update.md, reference/compatibility.md).
