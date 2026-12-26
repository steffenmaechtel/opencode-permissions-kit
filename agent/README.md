# agent/ — working rules for coding agents

Always-on reading for every agent session in this repo. AGENTS.md (repo
root) is the router; these pages are the rules themselves. Agent
execution mechanics never land in `CONTRIBUTING.md` (human contributor
docs) or `docs/` (kit end users) — they land in `agent/`.

| Page | What it governs |
|---|---|
| [conventions.md](conventions.md) | binding style guide for shipped code — prompts, output, shell security, finding refs |
| [gates.md](gates.md) | binding wave mechanics — gate chains, sabotage, checksum ordering, e2e, exec bits |
| [ci-watch.md](ci-watch.md) | binding CI watch — native watch, wrapper, interpreter, tolerated-red, empty list |
| [learnings.md](learnings.md) | the L1–L7 checklist from every review wave 0.0.38–0.0.46 — run before committing and again before done |
| [test-fidelity.md](test-fidelity.md) | why bugs pass unit/e2e but still hit real terminals; the patterns that close the gap |
| [review-concept.md](review-concept.md) | the PR-native review process: loop, tiering, stop rule, reviewer mechanics |
| [docs-loop.md](docs-loop.md) | consuming reflection topics from the feedback repo — quorum, triage, waves, closure |

The review corpus archive lives in
[internal/reviews/README.md](../internal/reviews/README.md) (tag
`review-corpus`); current reviews run PR-native — see
[review-concept.md](review-concept.md).
