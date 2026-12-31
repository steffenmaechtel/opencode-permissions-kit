# AGENTS — tests/

Auto-loads on read/list under `tests/` (path-triggered, not
shell-triggered): the test-tree invariants, moved verbatim from
agent/conventions.md (issue #768). Rationale: the metas; wave
mechanics: ../agent/gates.md.

## Test sandbox (unit suites)

Unit suites run on contributor and CI hosts, not in containers — they
must never create, delete or re-permission anything outside their own
scratch space, and never carry real-tree path literals at all. Rules
(finding history: 0.0.42e C1, executed as a live incident on an external
review host):

- Operate only on the suite's scratch (`$WORK`, `mktemp`) and the
  sanctioned temp prefixes `/tmp`, `/var/tmp` (plus `/dev/null`). (RM-0014)
- Never touch real project or system trees — `/var/www/vhosts`, `/home`,
  `/srv`, `/etc`, ... — **not in setup, not in teardown**: a cleanup
  `rm -rf` on a fixed host path deletes real data wherever the path
  happens to exist. (RM-0015)
- Fixture data is written **sandboxed at the source** (heredocs,
  registries, configs carry `/var/tmp/...` paths directly). Inert
  real-tree literals behind a later rewrite are forbidden too — they are
  one broken rewrite away from live (the migrate fixtures carried them
  for months behind a `sed` that a wave then dropped; maintainer
  directive 2026-10-04). (RM-0016)
- Every path a fixture REFERENCES — not just executes — is
  scratch-owned: a symlink's target, a grep needle's input file, a
  comparison baseline. An existence assert through the reference
  resolves the HOST path (`test -e`/`-x` through a link follows to
  the target), so the pin greens wherever the host happens to carry
  the path and reds where it does not — a foreign-symlink fixture
  linked `/etc/sudoers.d/README`, green locally and CI-red on the
  runner (PR #746 round b D5, unit lane red on ef5be2da; issue #749
  incident 2). (RM-0208)
- An `rm` — any flag form (`rm`, `rm -f`, `rm -r`, `rm -rf`, `rm -fr`,
  …), any operand position — on a variable **with a literal suffix**
  (`rm -rf "$WORK/sub"`, `rm -f "$WORK/mark"`, `rm -rf "${WORK}/sub"`,
  `rm -rf "$WORK"/sub`, `rm -rf $WORK/sub` — every spelling degenerates
  the same way on an empty variable) must guard the variable with `:?`
  (`rm -rf "${WORK:?}/sub"`): an empty or unset variable degenerates the
  operand to a fixed absolute path (`/sub`) instead of the harmless
  empty-operand no-op of the pure-variable form.
  Pure-variable operands (`rm -f "$CONF"`) are deliberately exempt.
  Destructive permission verbs (`chmod`/`chown`/... with `"$VAR/suffix"`)
  stay unguarded by design: fixture setup uses them heavily, they are
  not deletion, and a degenerate target fails on permissions for the
  non-root suite user. (RM-0003)
- Unit suites refuse a root run: `lib/harness.sh` aborts loud on uid 0
  at source time (issue #1302), before any pin or fixture executes; the
  two harness-less suites (`test-sandbox-policy.sh`, which audits the
  harness tree, and `test-harness.sh`, whose independence principle
  keeps its main shell from sourcing the harness under test) carry the
  same guard inline, and the coverage-floor check pins that every
  `tests/unit/test-*.sh` sources the harness on a live dot-command line
  or carries its own guard. The non-root premise of the
  permission-verb exemption above is
  enforced, not assumed (recorded damage shape: the #1252
  pre-conversion through-link chmod under a root-run suite); the
  #858/#859 uid-gated arms stay as the residual second layer for
  bypass-surface drives. (RM-0259)
- Scratch receivers in harness-sourcing suites register with the
  **work registry** (`WORK="$(work_new)"`,
  `F="$(work_new_file)"`, `work_register "$P"`,
  `work_register_var NAME` — issue #395): the central EXIT INT TERM
  trap in `tests/unit/lib/harness.sh` collects them on exit, abort and
  signal, ending the #283 leak class structurally. A converted suite
  carries **no trap statement of its own** — its local trap would
  replace the harness trap and silently disarm the registry; the
  sandbox floor flags that mix. Suites not yet converted keep their
  local trap unchanged until their conversion wave.
  (RM-0137)
- The decision rule for writing NEW scratch: a suite that sources
  `lib/harness.sh` takes scratch from `work_new` (dir) /
  `work_new_file` (file) — never a raw `$(mktemp …)` receiver, which
  registers nothing and tempts a local trap that would disarm the
  registry (the trap floor flags the mix mid-wave, #523 §4);
  standalone suites keep their own mktemp + trap idiom. (RM-0151)
- Code extracted from shipped scripts and eval'd or run by a test
  executes under a **controlled PATH**, never the inherited host PATH:
  any `command -v` inside the extracted block must not see tools that
  merely happen to be installed on the contributor's machine. The
  0.0.48 release blocker: the status verdict matrix evals a block whose
  `command -v openchamber` found the maintainer's nvm-installed
  OpenChamber, flipping the "without OpenChamber" cases red on local
  `make release` while CI (no OpenChamber) stayed green — the
  0.0.46a F2 environment-dependence class. Build a scratch bin with
  symlinks to the block's few externals instead of rewriting the probe
  lines away — the real probe keeps executing (0.0.47c C1 direction). (RM-0017)
- A harness env override consumed through `:-` carries a non-empty
  controlled value: `:-` substitutes on EMPTY as well as unset, so
  `VAR=""` does not override `${VAR:-default}` — the harness silently
  reads the real host state behind the empty string (an m3 arm passed
  `ROOT_EQUIV_SOCKS=""` and scanned the REAL socket list plus ambient
  /mnt/wsl mounts, pr-00590 round a T1). An assert whose outcome
  depends on ambient host state is environment-dependent — learnings
  L4's marking duty applies. (RM-0173)
- The controlled PATH of an extracted-block run enumerates EVERYTHING
  the run can reach, not just the block's first-line externals:
  (i) fallback arms inside the pinned block (the sha256sum→shasum
  macOS class), (ii) every external the STUBS call internally (a stub
  body's `cat` outside the PATH kills every arm, rc 127), and
  (iii) every variable the block expands in message strings is set by
  the runner even on failure paths — unset under `set -u`, the die
  line dies with the shell's unbound-variable diagnostic
  (`parameter not set` in dash, `unbound variable` in bash) instead
  of its message (all three probed 2026-11-18, #616); (iv) the
  prefixed LAUNCHER's own interpreter — the PATH assignment prefix
  applies to the lookup of the command it precedes, so the
  launcher's interpreter is itself an external of the prefix (probed
  2026-12-30:
  a `PATH=$dir sh -c` drive over a readlink-only dir died rc 127 at
  the driver line; the `sh` symlink closed it — the spelling trap and
  the unprefixed fix are the stub-PATH rule further down); and (v)
  every external the EXECUTED or SOURCED file itself calls — the
  arms reach them arm-by-arm, so a quiet-arm green run never
  exercises them and the gap surfaces only in the arm that renders
  the path (probed 2026-12-30: a sourced warn-path heredoc's `cat` —
  quiet arm rc 0, warn arm rc 127 until the cat symlink landed). The
  vacuous arm's tell is greppable in the capture: rows naming a
  missing tool while the assertions pass — the pr-01108 shape,
  `cut: not found` rows riding a 2>&1 capture while every assertion
  stayed green and the matching step never actually ran (dash spells
  `cut: not found`, bash `cut: command not found`) — mark a vacuous
  pin: the tool never ran, so what it computed was never asserted
  (opk-agent-feedback#204, three sessions). (RM-0179)
- An env-assignment prefix steers the function's ENV reads, never its
  FILE reads: `VAR=x func` is exported for the call's execution, so an
  arm targeting an env-read branch works through the prefix
  (`GP_CHATTR_FAIL=1 _core_run …`, exactly as POSIX promises) — while
  a function that reads a config file INSIDE its body (sed or grep on
  install.conf) never sees the prefix: the arm runs green over the
  wrong source until its asserts catch the mismatch (PR #754 round
  b — the `DEFAULT_USER=root _gp_revert_one` and
  `OPENCODE_GROUP=no-such-group _gp_migrate_one` arms expected the
  prefixes to steer `_gp_devuser`/`_gp_group`, which read install.conf
  internally; a rollback arm "migrated" instead; fixed with scratch
  install.conf files plus `GP_INSTALL_CONF` overrides —
  opk-agent-feedback#21, narrative #757 item 2). For a conf-backed
  value, write the scratch conf and point the function's documented
  seam at it — and a helper that assigns the seam unconditionally
  discards an outer prefix outright (PR #775 round a: the absent-conf
  pin's outer
  `GP_CONF=…` prefix was discarded by `_core_run`'s own assignment, so
  the pin exercised the suite's own conf instead of the absent one,
  until the seam moved inside the eval string) — inject the seam
  INSIDE the string a helper evals, never around the helper.
  (RM-0226)
- A seam variable a shared harness helper ASSIGNS unconditionally
  outranks every outer spelling — and an omitted seam reaches the
  production default: only the helper's own unconditional
  value-assignment discards a pin's outer prefix (a `:-`-conditional
  spelling — export or assignment — preserves it), and that
  assignment's export answers every pin through that helper first, so
  a pin for the LOWER-priority source never reaches
  the code (PR #765's w06 trailing-slash sabotage stayed green: the
  pin passed `GP_INSTALL_CONF=<scratch>` while the suite's `_core_run`
  always assigned and exported `GP_STORAGE` — the FIRST branch of
  `_gp_storage` —
  so the pin had been vacuous since it was written; fixed by
  `unset GP_STORAGE;` inside the eval string, commit 537acd3e —
  opk-agent-feedback#9). Unset the helper's seam INSIDE the eval'd
  string — the explicit-absence spelling (an empty assignment reads
  the same as unset to a `:-`-spelled guard and a `:-` read — a bare
  `[ -n "$VAR" ]` under `set -u` dies on unset instead; the `:-`
  harness-override rule above; the unset says what the pin means) —
  and in scratch probes too: a probe without the seam resolves the
  hardcoded production default
  (`${GP_INSTALL_CONF:-${INSTALL_CONF:-/etc/opencode-permissions-kit/install.conf}}`,
  git-protection-core.sh) and its write attempt lands on the REAL host
  file, refused only because the suite user is unprivileged — a
  hazard the sandbox floor cannot see, the test source carries no
  real-tree literal. The suite-level seam export
  (`GP_INSTALL_CONF` pointing at the scratch conf — verified in
  test-git-protection-core.sh's `_core_run` and test-update-core.sh's
  driver, 2026-12-01) is the floor a forgotten per-arm assignment
  falls back on. PR #778 round b met the same mask shipped-side:
  every harness exported `GH_STORAGE`, so the no-storage default host
  had no pin — the empty-prefix degeneration it fed is codified in
  conventions.md "Shell security" (opk-agent-feedback#29). (RM-0227)
- A stub PATH that REPLACES the inherited PATH steers the driver's
  own command lookup: a PATH assignment applies to the lookup of
  the command it precedes, so `PATH="$STUB" sh "$file"` searches for
  `sh` INSIDE the stub — a closed stub carrying only the payload's
  tools (the hostile-paste shape: `opk` deliberately absent so a
  pasted row dies on it like the operator's shell) dies rc 127 at
  the driver line itself: no FAIL row, under `set -e` a mid-run
  abort with no counted verdict, without it every later assertion
  judges a marker the drive never produced (PR #956's hostile-paste
  drive, PR #1107 round a's section-pin drive, PR #1155 fix waves
  a/b — opk-agent-feedback#193, three sessions; probed 2026-12-24,
  dash and bash: rc 127 and marker absent with a bare-name driver
  over the closed stub; the interpreter symlinked into the stub
  beside the payload tools restores the drive, and the appended
  spelling `PATH="$STUB:$PATH"` never loses the driver but gives up
  the closure). The closed stub carries the interpreter itself; the
  trap is not about closed stubs, and it is PATH-specific: any
  assignment prefix carrying a PATH assignment — a relative
  `PATH=dir`, the file drive and the `sh -c` body drive alike —
  resolves the bare-name interpreter under the prefix, while a pure
  `VAR=x` env-restriction prefix does not (the interpreter resolves
  on the ambient PATH and the drive runs green — probed 2026-12-30:
  `VAR=zzz sh -c` rc 0 beside `PATH=$dir sh -c` rc 127), and an
  env-restriction reading (run FROM the hostile cwd WITH `PATH=bin`,
  a PATH assignment) pattern-matched nothing in the stub-closure
  story while dying the same rc 127 — hit twice in one wave by
  opk-agent-feedback#204's third session, the driver unprefixed
  with the PATH assignment inside the -c body running green. A
  drive that needs env restrictions rather than closure keeps the
  driver UNPREFIXED and moves the assignments — PATH included —
  INSIDE the single-quoted -c body — the env-assignment prefix rule
  above names the function-call twin of the same scoping. (RM-0247)

Enforced by `tests/unit/test-sandbox-policy.sh`, three checks over every
unit suite (backslash-continued commands are joined first; full-comment
lines are skipped; quote parity carries across physical lines for
multi-line strings, while command substitution resets the quote context
and heredoc bodies are skipped as data), and the rm suffix guard over
the e2e helper scripts as well:

1. **Mutation check** — a mutating verb (`rm`, `mkdir`, `chown`,
   `setfacl`, ...) whose operand is a literal absolute path outside the
   sanctioned prefixes fails, quoted or unquoted (a quoted literal
   operand fails like its unquoted form — #727 closed the
   quote-blanking gap that made `rm -rf "/srv/x"` invisible outside
   the ratchet trees). Since #807 w3 the quoted literal bytes are
   checked verbatim as ONE operand token — inner spaces and non-path
   bytes included (`cp x "/srv/a b"`, `rm -rf "/etc/a#b"` were green
   before) —, an escaped quote keeps the walker's parity with the
   shell, quote parity carries across physical lines for multi-line
   strings, command substitution resets the walker's quote context
   and heredoc bodies are skipped as data (both shapes the pre-wave
   per-line scanner saw by accident — #807 review a), an unquoted
   glued redirect target (`rm -rf x 2>/etc/y`) strips its prefix and
   flags in every mutating arm (a QUOTED glued target,
   `2>"/etc/x"`, stays unguarded — pre-existing residual), and a
   `${V:-/host/path}` default literal flags as itself (a
   `/tmp`/`/var/tmp` default stays exempt; a quoted sed ADDRESS such as
   `/x/d` is the script argument, never a path; a glued flag+script
   spelling `-is/a/b/` counts as the script operand).
   Source-to-destination verbs (`cp`, `mv`,
   `ln`, ...) flag only the destination; `sed` only with `-i`.
   Variables are exempt — what they hold is the review's job — except
   the `${V:-/default}` spelling: the default literal is what the
   shell WILL use on an empty variable. (RM-0042)
2. **Real-tree ratchet** — any path-shaped literal starting with a
   real-tree prefix (`/var/www` — the whole family, vhosts included,
   since issue #807 wave 1 —, `/srv/other/outside`) fails,
   quoted or not, in fixture strings as much as in commands.
   Policy-INPUT classes — values handed to
   screening/parsing functions or parse-only argument fixtures, never
   executed as paths — belong on fictional prefixes since #727 (the
   #807 wave-2 sweep converted the last inert real-prefix fixtures —
   the /srv/* project-area and the /home/dev-shaped pins — so the
   class sits on fictional prefixes only now), not allowlisted; the
   ALLOW list holds BOUND rows only (the
   literal is the assertion's subject), and
   an ALLOW row can never cover a mutation finding (#727: the
   screener consults the allowlist for ratchet findings only, so the
   exception channel cannot hide an `rm -rf` operand however long it
   grows). New fixtures are written against fictional open prefixes
   (`/home/some-user-max-mustermann/...` — a home no real host
   carries): the goal is ZERO real host paths in unit tests
   (maintainer directive, issue #727). Enforced today are the ratchet
   trees plus the bound class — a real-tree literal is legitimate
   only where the literal IS the assertion's subject (a source pin
   that must match shipped bytes, a policy control row), named by an
   in-place bound comment plus the ALLOW entry's reason; the
   agent-home rows — the /home/opencode spellings and the shipped
   /home/$OPENCODE_USER template outputs — sit on the real prefix
   OUTSIDE the trees, named by an in-place bound comment (no ALLOW
   row exists or is needed: /home is no ratchet tree). The #807
   wave-2 sweep closed the deferred residual classes: the
   host-specific /home/dev and /home/tester fixtures and the /srv/*
   project-area fixtures are converted to the fictional prefixes, so
   no inert real-prefix policy-INPUT remains in the unit suites. The real-prefix literals
   OUTSIDE the trees are recorded subject classes only: the blocklist
   pins' own subjects
   (FHS system-path literals, /etc/nginx, /root/projects, whole-home
   refusals, ...), and
   WSL-context subjects (the /mnt/c mkcert source pins and the
   /mnt/ wsl.conf fixtures — shipped-bytes and conf-fixture
   subjects, not blocklist rows).
   Unit-suite-scoped: e2e scripts legitimately name container paths
   (/var/www/vhosts fixtures), so checks 1-2 are not in scope there —
   the quoted-literal mutation class above stays unguarded over the
   e2e tree, only the rm suffix guard (check 3) scans it (documented
   asymmetry, #806 a F15).
   (RM-0043)
3. **rm suffix guard** — any `rm` invocation (flag order and operand
   position aware, statement-scoped) on a variable with a literal suffix
   must carry the `:?` empty-variable guard — quoted unbraced
   (`"$V/x"`), quoted braced (`"${V}/x"`), slash-outside-the-quotes
   (`"$V"/x`) and unquoted (`$V/x`) spellings alike; pure-variable
   operands are exempt (an empty operand is a verified rm no-op — the
   dangerous shape is the suffix). Scope: the unit suites AND the e2e
   helper scripts (`tests/e2e/**/*.sh`) minus two basename prunes for
   GENERATED bytes that are not shipped e2e code — dumps/ run evidence
   (#596) and the gitignored cache/ download artifacts (#1104); living
   e2e helper scripts stay scanned. The same `:?` standard
   applies to shipped code's `rm` var+suffix sites, root context
   included: new sites must not regress it (convention, enforced by
   review — the unit guard's scan deliberately stops at tests/). The statement scoping is chain-based,
   not a parse — an unquoted semicolon or redirect boundary breaks
   the chain, but every token INSIDE the span is walked: MESSAGE
   PROSE on a live line can match too — a literal `rm` inside a
   fail/pass message, with only single-space-separated words between
   it and a quoted `"$VAR/suffix"` literal, walks the same middle and
   tail (the #601 chmod arm's fail message tripped it, one red cycle,
   PR #628 — say `remove` in prose near quoted path literals, #630).
   The receiver `rm` token carries a LEFT WORD BOUNDARY
   (`(^|[^A-Za-z0-9_])rm`, issue #913): an `rm` preceded by a word
   character (letter, digit, underscore) — words ENDING in `rm`
   ("arm", "re-arm", "warm") and rm-suffixed helper NAMES
   (`form_arm`, `foo_rm`) — no longer starts the walk — self-probed
   both ways (the word-internal shapes scan clean, underscore
   included; every command position still flags: indented, after
   `;`/`&&`/`(`, `/bin/rm`, glued `${V}rm` with an empty V — line
   start is the pre-existing suffix probe's rows); a mid-word `rm`
   ("re-arming") never fired and still does not. From there the walk
   chains through
   single-space-separated tokens — command substitutions included,
   their quoted operands included — into the quoted
   `"$VAR/suffix"` literal. Residual classes the boundary does NOT
   fix: a STANDALONE `rm` word in message prose still chains (the
   #601 class above; opk-agent-feedback#43 and opk-agent-feedback#109
   fired the same grammar through rm-ending words and rm-suffixed
   helper names in real waves — the boundary is what closes them;
   "remove", the documented safe word, contains no `rm`), a
   hyphen-final compound (`stub-rm`) still chains (the `-` satisfies
   the boundary — the same conservative class as the standalone
   word), and the
   quoted `"rm"` command spelling starts no receiver walk (nothing
   follows the closing quote in the grammar — pre-existing gap,
   documented). With the boundary, the historical naming constraint
   (keep helper names rm-free) and the `arm` → `leg` prose guidance
   are LIFTED; a backslash-continued call breaks the chain and stays
   safe.
   (RM-0044)

The suite self-probes all three checks (continuation-split `rm`, inert
and quoted and redirect-glued literals, the bare /var/www-family
literal (#807 w1), the unguarded suffix shapes —
flag orders, bare `rm`, multi-operand — vs the guarded ones, a clean
sandboxed control, and the #727 arms: an ALLOW row never suppressing
a mutation, quoted literal operands caught in both quote arms, a
quoted `#` keeping the later segment visible, and the ALLOW block
rendering its entries verbatim) so the guard itself cannot rot
silently. The #807 w3 quote-walk hardening adds its own arms: a
space-bearing quoted destination (cp and mv), a quoted operand
carrying a non-path byte, an escaped-quote parity arm, a quoted
string over a physical line, the `${V#pat}`-spared comment cut, a
`${V:-/host/path}` default literal flagged itself with the sanctioned
default exempt, glued redirect targets in rm/cp/sed arms, and the
quoted-sed-address false-positive guard. The #913 boundary amendment
adds its own arms in both directions: the four rm-ending word shapes
(an rm-suffixed helper name, three prose words) scanning clean, and
six command-position shapes (indented, after `;`/`&&`/`(`, `/bin/rm`,
glued `${V}rm`) still flagging.
