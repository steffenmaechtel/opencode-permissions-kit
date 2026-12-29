# rm-guard census — trap errexit semantics, the tree-wide walker, the #1284 wave

> Status: **CURRENT** (living reference). Probed 2026-12-29, dash
> (`/bin/sh`) + bash 5.2, directory-operand refusal vector (`mkdir -p D;
> rm -f D` → rc 1 "Is a directory" — the #1282-safe form, uid-independent).
> Origin: issue #1284, the followup to the #1211 3-PR split. The
> class-claim discipline this record exercises — an inherited mechanism
> claim ("exit already in flight, rc determined", the #1211 handover)
> went unprobed through three PRs and two review rounds, and the probe
> falsifies it — is agent/learnings.md L3's inheritance arm; this record
> is that class's trap instance. The walker:
> tests/unit/lib/rm_census.py + tests/unit/test-rm-census.sh.

## 1. The question

#1211 landed 74+ guards for bare cleanup rms in set-e-reachable failure
arms; #1284 asks the standing tree-wide census that keeps the state.
The one classification the split left undecided on evidence: are
trap-body rms members? The handover's non-member cause ("exit already
in flight, rc determined") was never probed — the issue session's
trap-test fixtures used `rm -f` on nonexistent paths (rc 0, a no-op), so
the belief survived its own probe attempt.

## 2. The measured trap matrix (dash + bash, identical)

| Form | set -e | bare rm fails | guarded (`|| true`) |
|---|---|---|---|
| `trap cleanup EXIT`, script `exit 7` | yes | rc 1, remaining body never runs | rc 7, body completes |
| `trap 'cleanup; exit 130' INT TERM`, SIGTERM | yes | rc 1, `exit 130` never reached | rc 130 |
| `trap 'rm …; exit 42' EXIT` (inline action) | yes | rc 1, `exit 42` never reached | rc 42 |
| `trap cleanup EXIT`, script `exit 7` | no | body completes, **rc 7 preserved** | rc 7 |
| `trap 'cleanup; exit 130' INT TERM` | no | body completes, `exit 130` runs | rc 130 |

The kill is a property of the CALLER's errexit state at trap-fire time
(the entry script's shell), never of the trap site — the #534 liveness
class. In `set -eu` scripts the bare trap rm clobbers the designed exit
rc AND cuts the remaining cleanup (update.sh's cleanup() strands its
other two temps — the #283 leak class the trap exists to prevent).

Caller liveness over the trap-bearing corpus at wave time:

| Site | Carrier | Liveness |
|---|---|---|
| install.sh, update.sh, config.sh (cleanup fns) | `set -eu` | LIVE |
| release.sh, release-sums.sh, advisory-watch.sh (inline trap strings) | `set -eu` | LIVE |
| doctor-core.sh, ddev-as-opencode, ddev-migrate | `set -u` or none | DORMANT |
| rules-audit.sh, rules-report.sh, rules-revisit.sh | `set -u` or none | DORMANT |

## 3. The member semantics (same probe session)

| rm's leg ends with | set -e effect | Classification |
|---|---|---|
| `|| <handler>` (true, `:`, `{`, `_x_rmok=1`, fn) | handled | non-member |
| `&&` (rm non-final in the list) | exempt (probed: survives, rc 0) | non-member |
| `!` negation prefix | exempt (probed) | non-member |
| if/elif/while/until condition (before then/do) | rc consumed | non-member |
| `;` or statement END (final) | kills (pr-1209 a B1) | MEMBER |
| `|` | masked without pipefail, kills with it (probed); 13 corpus files set pipefail | MEMBER |
| inside `$( )`, capture `||`-consumed | handled at the assignment | non-member |
| inside `$( )`, bare | assignment kills (both shells) | MEMBER |

## 4. The decision (maintainer, 2026-12-29)

Trap bodies (function-registered AND inline action strings) are
MEMBERS: uniform `|| true` guards, the walker stays purely mechanical
(no trap-name resolution, no caller analysis), and the commit records
the live/dormant split per site — the PR3 precedent ("shape-correct
future-proofing") for the dormant half. Corpus: `files/**` +
`scripts/*.sh` (the maintainer took the wider scope knowingly — the
scripts surface carried ~36 bare sites). Non-members are encoded as
mechanical class rules plus a small per-site allowlist with named
causes (never a liveness-based per-site class, which would need the
cross-file caller analysis that makes walkers fragile).

## 5. The walker

`tests/unit/lib/rm_census.py`, phases per the leg-census discipline
("reused not reimplemented"): heredoc bodies blanked
(leg_census.strip_heredoc_bodies — this wave fixed its quote-parity walk
to be comment-aware: an apostrophe in comment prose opened the
single-quote state, leaked across lines and un-detected the NEXT
heredoc operator, leaving its body visible as code — shell-warn.sh:78's
dry-text rm was a live false member); statement join
(rider_detect.join_statements); a quote-aware word-start comment cut
(#538 shape 2 — `rm … || true # note` stays mitigated, `"#fff"` in
quotes is never a comment, `${VAR#x}` never truncates); tokenization
(rider_detect.tokenize — string prose is one token, so a bare `rm`
token is always a real command word); the token walk (command position,
designed helpers, condition boundary, negation, handler separators —
`;;`/`()` arrive as grouped punctuation tokens); one-level trap-action
recursion (`trap 'rm -f …' EXIT` is live command text, not prose).

Corpus enumeration lives in the SUITE (59 files: .sh suffix or
`#!/bin/sh` first line), never the tool. Discrimination: 22 member arms
+ 17 non-member arms + heredoc arms on scratch fixtures; guards rc 1
(no files) / rc 2 (unreadable — a shrunken corpus must fail loud).

## 6. The wave's numbers

- 47 guards: 11 shipped trap bodies (install.sh 2, update.sh 3,
  config.sh 1, doctor-core 2, ddev-as-opencode 2, ddev-migrate 1) +
  10 scripts inline trap strings (release.sh 3, release-sums.sh 3,
  advisory-watch.sh 1, rules-audit.sh 1, rules-report.sh 1,
  rules-revisit.sh 1) + 26 scripts main-flow rms (release-sums.sh 3,
  release.sh 3, rules-audit.sh 6, rules-revisit.sh 6, shellmetrics.sh 8).
- 1 row re-phrased for outcome honesty: shellmetrics.sh:111 "removed"
  → "removal attempted" (the LEARNINGS-FOR-PR3 §2 audit — the die row
  behind the guarded rm must not assert the rm's outcome).
- 9 allowlist rows (the designed non-members, causes named in the
  suite): install-core.sh:2560/:3210/:3759, openchamber-core.sh:274,
  uninstall-core.sh:725, update-core.sh:298/:350/:379,
  wsl-browser-bridge.sh:446.
- Cross-check: the walker's 20 shipped-tree rows reproduce the #1211
  PR3 hand classification exactly (11 trap members re-classified per
  §2 + 9 designed non-members); every PR3 census2 row the walker does
  NOT flag is a `|| {` handler, an `_rmok` assignment, `un_rc_q`
  argument prose, an if-condition, or the ddev-migrate:725
  trailing-comment form — all mechanically correct exclusions.

## 7. Re-probe (the trap matrix)

```sh
D=$(mktemp -d); for sh in sh bash; do
  $sh -c 'set -eu; mkdir -p "$1"; cleanup() { rm -f "$1"; echo done; }; trap cleanup EXIT; exit 7' _ "$D/t-$sh"
  echo "rc=$? (bare: 1, body cut)"
  $sh -c 'set -eu; mkdir -p "$1"; cleanup() { rm -f "$1" || true; echo done; }; trap cleanup EXIT; exit 7' _ "$D/g-$sh"
  echo "rc=$? (guarded: 7, body complete)"
done; rm -rf "$D"
```

Sabotage duty for the zero gate (per the suite header): plant a bare rm
(rm-led, mid-line after a sudo wrapper, and trap-action-string forms)
into any corpus file — the census leg must red with the planted row;
delete a wave guard — the drifted row must red. Cycles run against the
secured commit, content-based restore.
