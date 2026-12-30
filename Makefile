.PHONY: help \
    test \
    lint \
    fmt \
    fmt-scope \
    sums \
    release-sums \
    install-shfmt \
    install-shellcheck \
    check-host \
    check-py \
    test-opencode-as-opencode \
    test-as-opencode-core \
    test-fs-baseline \
    test-git-heal-core \
    test-git-protection-core \
    test-staged-write \
    test-jsonc-parser \
    test-template-bash-rules \
    test-git-config \
    test-container-backend \
    test-bypass-guard \
    test-ddev-as-opencode \
    test-ddev-migrate \
    test-ddev-hosts \
    test-mkcert-reuse \
    test-wsl-exposure \
    test-ui \
    test-kit-cli \
    test-project-paths \
    test-workflows \
    test-check-host \
    test-docs \
    test-skills-lint \
    test-reviews-meta-aggregate \
    test-rules-meta \
    test-rules-revisit \
    test-line-length \
    test-render-ratchet \
    test-string-continuations \
    test-format-gate \
    test-install-args \
    test-kit-files \
    test-conf-reader-strip \
    test-conf-source-seam \
    test-charset-gate-idiom \
    test-tui-mode \
    test-uninstall \
    test-uninstall-core \
    test-status \
    test-status-core \
    test-doctor \
    test-doctor-core \
    test-update-flags \
    test-update-core \
    test-install-core \
    test-release \
    test-fetch-integrity \
    test-e2e-sources \
    test-browser-bridge \
    test-security-advisories \
    test-log \
    test-deploy-lib \
    test-update-check \
    test-secure-binary \
    test-sudoers-deploy \
    test-sandbox-policy \
    test-pages \
    test-agents-host-notes \
    test-rules-index-parity \
    test-docs-loop \
    test-rider-lint \
    test-leg-census \
    test-rm-census \
    test-stdin-anchor \
    test-harness \
    rules-report \
    e2e \
    e2e-rootless \
    e2e-ddev \
    e2e-ddev-fresh \
    e2e-all \
    version \
    check-version \
    release

# Scripts checked by `make lint` — DERIVED FROM DISK (0.0.42d C4 /
# 0.0.42e C10): every file under files/ and scripts/ whose first line is
# a shell shebang or a `# shellcheck shell=` directive. The list cannot
# rot when scripts are added — the old hand-maintained list had silently
# dropped seven shipped scripts. Python helpers are gated by check-py.
SHELLCHECK_FILES = $(shell find files scripts -type f -exec \
	awk 'FNR == 1 && (/^[#]!\/bin\/sh/ || /^[#] shellcheck shell=/) {print FILENAME}' {} + | sort)

# Intentional deviations, excluded repo-wide:
#   SC1090/SC1091 — kit scripts source helpers/configs via variables
#                  (checkout -> temp fetch -> installed library lookups)
#   SC2034        — sourced libs / fallback blocks define vars used by callers
#   SC3043        — 'local' is not POSIX but dash AND bash support it; the
#                  kit targets exactly those two shells
#   SC3040        — guarded `(set -o pipefail)` probe: bash enables it, dash
#                  skips it (the 2>/dev/null subshell test) — deliberate
# SC2140 excluded since the line-length ratchet (tests/unit/test-line-length.sh):
# wrapping over-long message strings uses the POSIX adjacent-string line
# continuation idiom ("part one"\
# "part two") -- byte-identical output, flagged by SC2140 on every split.
SHELLCHECK_EXCLUDES = SC1090,SC1091,SC2034,SC3043,SC3040,SC2140

# make install-shfmt puts the pinned binary in ~/.local/bin -- make
# every make-driven shfmt call find it there, whatever the invoking
# shell's PATH (agent sessions, non-login shells, fresh tabs). APPEND,
# not prepend (round d H2): a stray binary in ~/.local/bin (a curl,
# say) must never shadow system tools or the suite's PATH-injected
# stubs inside nested make calls -- the resolver only needs the
# FALLBACK position. The version pin still guards: whatever resolves
# first must be exactly v3.14.1. Direct `shfmt` calls outside make
# keep needing the PATH (new login shells usually get it from the
# ~/.profile snippet once the dir exists -- where that snippet and a
# profile-reading login shell exist; round d I3).
export PATH := $(PATH):$(HOME)/.local/bin

# shfmt -- canonical formatter for every kit shell script (issue #255
# stage 0a). Pinned EXACTLY: formatting output differs between shfmt
# versions (measured 2026-10-28: 3.7.0 and 3.12.0 each reformat lines
# that 3.14.1 leaves alone -- a mixed-version gate flaps between
# contributor hosts and CI), and the dash language variant first ships
# in 3.14.x (3.13.0 still rejects -ln dash). Same settings live in
# .editorconfig for editors; the equivalence is pinned by
# tests/unit/test-format-gate.sh.
SHFMT_VERSION = 3.14.1
SHFMT_FLAGS = -ln dash -i 4 -ci
# Per-artifact digests of the pinned release (#485 F28): the recipe used
# to assert only --version, which a compromised or corrupted release can
# satisfy -- the binary would be downloaded AND executed on the CI unit
# job and contributor hosts. Verified against the v3.14.1 GitHub release
# assets (independent re-verification by the maintainer welcome). These
# are plain make variables, so a stub-driven unit test can override the
# host platform's pin on the command line (make install-shfmt
# SHFMT_SHA256_linux_amd64=<stub digest>).
SHFMT_SHA256_linux_amd64 = 76e77641faa025814b77f153b29796b8e6fa2fca03e0c76a691608b86c7ea7bf
SHFMT_SHA256_linux_arm64 = 5f2db09dae91fca848f7adbdd014632e921a383863a2ad7e0450ad3aba0c6489
SHFMT_SHA256_darwin_amd64 = d33eee0da0f92835b3562e9767a05cee7e4eaeef47daa03bfd09da17b4b590a6
SHFMT_SHA256_darwin_arm64 = b7c872db63553ccffc7253aba3ed7d4885a27d83f1ba567b1138c6315a5847e5
# shellcheck -- pinned EXACTLY (#1269): parity with the apt binary the
# pinned ubuntu-24.04 runner image already carries (the old CI apt step
# cost 9-18s of apt-get update for a package the image ships at the same
# version; the pinned download is seconds and version-stable across
# runner image rolls). NOT the newest release on purpose: a newer
# shellcheck can introduce new warnings and redden the lint gate over
# code this pin never saw. The digests are of the release TARBALLS (the
# downloaded artifact, verified before any extraction or execution,
# #485 F28); the asset names carry platform dots (linux.x86_64) while
# these variables follow the SHFMT_SHA256_* underscore convention.
# Verified against the v0.9.0 GitHub release assets (independent
# re-verification by the maintainer welcome). Plain make variables, so
# a stub-driven unit test can override the host platform's pin on the
# command line. darwin/arm64 has NO v0.9.0 upstream asset -- Apple
# Silicon installs via brew (the target's error arm says so).
SHELLCHECK_VERSION = 0.9.0
SHELLCHECK_SHA256_linux_amd64 = 700324c6dd0ebea0117591c6cc9d7350d9c7c5c287acbad7630fa17b1d4d9e2f
SHELLCHECK_SHA256_linux_arm64 = 179c579ef3481317d130adebede74a34dbbc2df961a70916dd4039ebf0735fae
SHELLCHECK_SHA256_darwin_amd64 = 7d3730694707605d6e60cec4efcb79a0632d61babc035aa16cda1b897536acf5
# Tests' own scripts: every TRACKED .sh under tests/. Tracked-only on
# purpose: warm checkouts carry untracked foreign shell (e2e camino
# share-providers, cache dumps -- bash, not ours to format). Asymmetry,
# deliberate (review a B5, #301): the shipped half (SHELLCHECK_FILES)
# derives from DISK, so an untracked shebang-first scratch file under
# files/ or scripts/ reddens both gates -- nothing foreign lives there
# today (verified review a B5), and a stray scratch file failing loud
# under files/ is the safer direction.
SHFMT_TEST_FILES = $(shell git ls-files -- 'tests/*.sh' | sort)

# Scripts checked by `make check-py` -- DERIVED FROM DISK (#485 F29, the
# SHELLCHECK_FILES class): every .py under the shipped py/ dir. The old
# hand-maintained list (2 entries) was pinned by nothing -- exactly the
# rot class the shell gate's disk derivation killed ("had silently
# dropped seven shipped scripts"): a new shipped py script cannot be
# forgotten, and an untracked scratch file reddens the gate (find, not
# git ls-files, on purpose -- same asymmetry rationale as
# SHELLCHECK_FILES).
CHECK_PY_FILES = $(shell find files/opencode-permissions-kit-lib/py -type f -name '*.py' | sort)

# Single-source derivation link (review a B3, #301):
# tests/unit/test-format-gate.sh reads the gate scope from HERE, never
# re-derives it -- a drift between the suite's copy and the gate's
# actual scope is impossible by construction.
fmt-scope:
	@echo $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES)

help:
	@echo "opencode permissions kit — dev makefile"
	@echo ""
	@echo "  make help         Print this help (every .PHONY target, issues #476/#477)"
	@echo "  make test          Run all self-contained tests (shell) + lint (sessions: make -j8 test — parallel, same suites)"
	@echo "  make check-host    Verify the host has all tools needed to contribute"
	@echo "  make check-py      Run python3 -m py_compile over the shipped py/ scripts"
	@echo "  make test-check-host  Run check-host.sh warning pins (issue #335)"
	@echo "  make lint          ShellCheck + shfmt format gate over the kit shell (needs both)"
	@echo "  make test-format-gate  Run shfmt format-gate pins (issue #255 stage 0a)"
	@echo "  make test-line-length  Run the 120-column line-length ratchet"
	@echo "  make test-render-ratchet  Run the render-row ratchet (issue #1098)"
	@echo "  make test-string-continuations  Run the string-continuation guard"
	@echo "  make fmt           One-shot shfmt -w over the whole gate scope"
	@echo "  make fmt-scope     Print the gate's file scope (single source, used by the format-gate suite)"
	@echo "  make sums          Regenerate SHA256SUMS (issue #478; commit it when files/ changed)"
	@echo "  make release-sums  Rewrite the entry-checksum blocks in README/getting-started (release PR ONLY, issue #492; NOT the SHA256SUMS manifest)"
	@echo "  make install-shfmt Install the pinned shfmt to ~/.local/bin (no root; download only on a digest mismatch)"
	@echo "  make install-shellcheck  Install the pinned shellcheck (0.9.0, apt parity) via a digest-verified tarball cache"
	@echo "  make test-opencode-as-opencode  Run wrapper (opencode-as-opencode) validation tests"
	@echo "  make test-as-opencode-core      Run wrapper core lib (as-opencode-core.sh) tests"
	@echo "  make test-fs-baseline  Run group-baseline progress tests (issue #14)"
	@echo "  make test-git-heal-core  Run git heal hooks tests (#671)"
	@echo "  make test-git-protection-core  Run git-protection (O4) tests (#704)"
	@echo "  make test-staged-write  Run symlink-safe write / handover gate tests (0.0.39g)"
	@echo "  make test-jsonc-parser  Run JSONC parser edge-case tests"
	@echo "  make test-template-bash-rules  Run template bash rule tests"
	@echo "  make test-git-config  Run git-config toggle tests"
	@echo "  make test-container-backend  Run container-backend tests"
	@echo "  make test-bypass-guard  Run wrapper-bypass guard tests"
	@echo "  make test-ddev-as-opencode  Run ddev-as-opencode (ddev always runs as opencode) tests"
	@echo "  make test-ddev-migrate    Run ddev database migration tests"
	@echo "  make test-ddev-hosts      Run Windows hosts bridge tests"
	@echo "  make test-mkcert-reuse    Run mkcert CA reuse tests"
	@echo "  make test-wsl-exposure   Run WSL2 /mnt/c exposure warning tests"
	@echo "  make test-ui         Run shared UI helper tests"
	@echo "  make test-tui-mode  Run TUI mode display tests"
	@echo "  make test-kit-cli   Run CLI dispatcher tests"
	@echo "  make test-project-paths  Run project path policy tests"
	@echo "  make test-workflows Run CI workflow consistency tests"
	@echo "  make test-docs     Run docs link check"
	@echo "  make test-docs-loop  Run docs-loop pins: AGENTS.md byte cap + metrics script (issue #755)"
	@echo "  make test-pages    Run pages site tests"
	@echo "  make test-agents-host-notes  Run agent host notes tests"
	@echo "  make test-install-args  Run install.sh arg-parsing tests"
	@echo "  make test-kit-files     Run kit file list consistency tests"
	@echo "  make test-conf-reader-strip  Run conf reader quote-strip gate (issue #786)"
	@echo "  make test-conf-source-seam  Run whole-file conf source seam gate (issues #973/#967)"
	@echo "  make test-charset-gate-idiom Run conf-identity charset-gate idiom census"
	@echo "  make test-uninstall     Run uninstall.sh tests"
	@echo "  make test-uninstall-core  Run uninstall section-lib tests"
	@echo "  make test-status        Run status.sh tests"
	@echo "  make test-status-core   Run status section-lib tests"
	@echo "  make test-doctor        Run doctor tests (issue #313)"
	@echo "  make test-doctor-core   Run doctor section-lib tests (issue #346, #448)"
	@echo "  make test-update-check  Run kit update-check tests (issue #358)"
	@echo "  make test-update-flags  Run update.sh flag tests"
	@echo "  make test-update-core   Run update phase-lib tests"
	@echo "  make test-install-core  Run install phase-lib tests"
	@echo "  make test-release       Run release helper tests"
	@echo "  make test-fetch-integrity  Run SHA256SUMS fetch-integrity tests (issue #478)"
	@echo "  make test-e2e-sources   Run e2e source-consistency tests"
	@echo "  make test-browser-bridge  Run WSL browser bridge tests"
	@echo "  make test-security-advisories  Run advisory database/watch tests"
	@echo "  make test-log       Run audit log tests"
	@echo "  make test-deploy-lib     Run lib deploy manifest tests (0.0.41d)"
	@echo "  make test-secure-binary  Run binary hardening tests (0.0.41c)"
	@echo "  make test-sudoers-deploy Run sudoers pipeline tests (0.0.41b)"
	@echo "  make test-sandbox-policy  Run unit-suite host-path sandbox guard (0.0.42e C1)"
	@echo "  make test-reviews-meta-aggregate  Run reviews-meta aggregator pins"
	@echo "  make test-rules-index-parity  Run rules INDEX parity tests"
	@echo "  make test-rider-lint  Run rider lint tests (issue #460)"
	@echo "  make test-leg-census  Run blind check() && leg census gate (opk-agent-feedback#433)"
	@echo "  make test-rm-census  Run bare-rm census gate (#1284)"
	@echo "  make test-stdin-anchor  Run stdin-run caller-dir anchor tests (issue #405)"
	@echo "  make test-harness   Run test-harness meta tests (issue #394)"
	@echo "  make test-rules-meta    Run rule-meta audit pins (invariants 1-10)"
	@echo "  make test-rules-revisit  Run rule-meta revisit workflow pins (phase 4)"
	@echo "  make test-skills-lint    Run .agents/skills frontmatter lint (issue #178)"
	@echo "  make rules-report  Show the rule-meta revisit worklist (overdue + horizon + approval queue)"
	@echo "  make e2e           Run end-to-end test (Docker required)"
	@echo "  make e2e E2E_GIT_CHANNEL=latest  Same, with the current git-core PPA git in the container (e2e-rootless forwards the knob too; e2e-ddev deliberately has no git dimension — see run-ddev.sh; issue #118)"
	@echo "  make e2e-rootless   Run docker-rootless daemon end-to-end test (Docker + systemd-in-container required; skips if unavailable)"
	@echo "  make e2e-rootless ARGS=--debug   Same, keep the container on failure + dump daemon logs"
	@echo "  make e2e-ddev       Run the real-ddev e2e suite (golden-image cache; first run builds it, see internal/records/ddev-e2e-test.md)"
	@echo "  make e2e-ddev ARGS='--fresh'     Force a golden-image rebuild (new ddev version, recipe bump)"
	@echo "  make e2e-ddev-fresh Same as e2e-ddev ARGS=--fresh"
	@echo "  make e2e-all        Run both e2e suites"
	@echo "  make version VERSION=x.y.z   Set display version stamp (VERSION file only)"
	@echo "  make check-version Validate VERSION + consistent KIT_BRANCH in install.sh/update.sh"
	@echo "  make release VERSION=x.y.z  Cut a release: tag + fast-forward the stable mirror (maintainer)"

# Fail-fast prerequisite order (issue #464, data-driven 2026-11-11):
# sequential make runs prerequisites in list order, so ordering is feedback
# latency. lint first, then the cheap frequently-red suites (fail-frequency
# mined from opencode.db V2 session history, ~3.4k direct suite runs, plus
# one runtime measurement per suite; the data table lives in the PR), the
# expensive suites last. make -j does not guarantee this order -- the
# fail-fast benefit applies to the documented sequential invocation.
#
# SESSION-SIDE PARALLEL FORM (measured 2026-12-28 on the 16-core dev
# host, post-#1241; run history from opencode.db): `make -j8 test` runs the same
# suites concurrently -- the suites are sandboxed processes (per-suite
# mktemp scratch via the work registry, tests/AGENTS.md; CI executes
# every suite standalone), so the wall time is the slowest
# suite, not the sum:
# 167s sequential vs 29s at -j8 over the same tree, identical PASS-row
# counts (7334). The sequential sum had outgrown session turnaround
# (median full run 76s W46 -> 171s W52, ~220 runs/week in the kit
# worktrees); the parallel form pays the slowest suites' growth —
# test-rules-meta (24s) and test-git-protection-core (17s) set the floor,
# the 29s -j8 wall adds scheduling overhead on top (per-suite figures
# session-side via local/measure-suits.sh, not the db run history). CI runs
# the suites as matrix-leg groups since #1269 (test-unit.yml: a preflight
# unit-gate job plus a fail-fast-disabled unit-suites matrix over balanced
# groups) and still never invokes `make test`; the
# sequential form stays canonical for the release gate
# (internal/process/release-handling.md) and for any diagnosis that
# needs a clean per-suite log.
test: lint \
      test-line-length \
      test-render-ratchet \
      test-docs \
      test-docs-loop \
      test-rules-revisit \
      test-sandbox-policy \
      test-skills-lint \
      test-rules-index-parity \
      test-string-continuations \
      test-project-paths \
      check-py \
      test-rules-meta \
      test-jsonc-parser \
      test-template-bash-rules \
      test-git-config \
      test-container-backend \
      test-bypass-guard \
      test-mkcert-reuse \
      test-wsl-exposure \
      test-ui \
      test-check-host \
      test-reviews-meta-aggregate \
      test-workflows \
      test-kit-files \
      test-conf-reader-strip \
      test-conf-source-seam \
      test-charset-gate-idiom \
      test-e2e-sources \
      test-pages \
      test-agents-host-notes \
      test-security-advisories \
      test-log \
      test-deploy-lib \
      test-secure-binary \
      test-sudoers-deploy \
      test-format-gate \
      test-update-check \
      test-browser-bridge \
      test-rider-lint \
      test-leg-census \
      test-rm-census \
      test-stdin-anchor \
      test-ddev-as-opencode \
      test-ddev-migrate \
      test-ddev-hosts \
      test-opencode-as-opencode \
      test-as-opencode-core \
      test-install-args \
      test-install-core \
      test-release \
      test-fetch-integrity \
      test-fs-baseline \
      test-git-heal-core \
      test-git-protection-core \
      test-staged-write \
      test-uninstall \
      test-uninstall-core \
      test-harness \
      test-update-flags \
      test-update-core \
      test-status \
      test-status-core \
      test-tui-mode \
      test-doctor \
      test-doctor-core \
      test-kit-cli
	@echo ""
	@echo "All shell tests passed."

lint:
	@echo "=== ShellCheck (shipped scripts) ==="
	@if ! command -v shellcheck >/dev/null 2>&1; then \
		echo "error:  shellcheck is required for 'make lint' (part of 'make test')."; \
		echo "        Debian/Ubuntu:  sudo apt install shellcheck"; \
		echo "        macOS:          brew install shellcheck"; \
		echo "        other:          https://github.com/koalaman/shellcheck#installing"; \
		echo "        or run:         make install-shellcheck (pinned 0.9.0, no root, #1269)"; \
		echo "        or run:         sh tests/check-host.sh  (checks all contributor tools)"; \
		exit 1; \
	fi
	@shellcheck --severity=warning --exclude=$(SHELLCHECK_EXCLUDES) $(SHELLCHECK_FILES)
	@echo "ShellCheck passed."
	@echo "=== shfmt (format gate, pinned v$(SHFMT_VERSION)) ==="
	@if ! command -v shfmt >/dev/null 2>&1; then \
		echo "error:  shfmt is required for 'make lint' (part of 'make test')."; \
		echo "        install with:  make install-shfmt"; \
		exit 1; \
	fi
	@if [ "$$(shfmt --version)" != "v$(SHFMT_VERSION)" ]; then \
		echo "error:  shfmt $$(shfmt --version) found, v$(SHFMT_VERSION) required -- the pin is"; \
		echo "        exact on purpose: formatting output drifts between shfmt versions."; \
		echo "        fix with:       make install-shfmt"; \
		exit 1; \
	fi
	@_err="$$(shfmt -l $(SHFMT_FLAGS) $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES) 2>&1 >/dev/null)"; \
	if [ -n "$$_err" ]; then \
		echo "error:  shfmt cannot parse file(s) in the gate scope:"; \
		printf '%s\n' "$$_err" | sed 's/^/        /'; \
		echo "        a parse error must fail the gate, not pass it silently."; \
		exit 1; \
	fi
	@if [ -n "$$(shfmt -l $(SHFMT_FLAGS) $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES))" ]; then \
		echo "error:  files differ from shfmt's canonical format:"; \
		shfmt -l $(SHFMT_FLAGS) $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES) | sed 's/^/        /'; \
		echo "        fix with:       make fmt"; \
		exit 1; \
	fi
	@_err="$$(shfmt -l $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES) 2>&1 >/dev/null)"; \
	if [ -n "$$_err" ]; then \
		echo "error:  bare shfmt cannot parse file(s) in the gate scope:"; \
		printf '%s\n' "$$_err" | sed 's/^/        /'; \
		exit 1; \
	fi
	@if [ -n "$$(shfmt -l $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES))" ]; then \
		echo "error:  .editorconfig disagrees with the gate flags (bare shfmt lists files):"; \
		shfmt -l $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES) | sed 's/^/        /'; \
		echo "        keep .editorconfig equivalent to $(SHFMT_FLAGS); an extensionless"; \
		echo "        shell script outside files/**/bin/ needs its own section there."; \
		exit 1; \
	fi
	@echo "shfmt gate passed."

# One-shot canonical format over the whole gate scope (issue #255
# stage 0a). Run before committing when shfmt -l flags your edits.
fmt:
	@if ! command -v shfmt >/dev/null 2>&1 || \
		[ "$$(shfmt --version)" != "v$(SHFMT_VERSION)" ]; then \
		echo "error:  shfmt v$(SHFMT_VERSION) required first:  make install-shfmt"; \
		exit 1; \
	fi
	@shfmt -w $(SHFMT_FLAGS) $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES)
	@echo "formatted (gate scope): $$(echo $(SHELLCHECK_FILES) $(SHFMT_TEST_FILES) | wc -w) files"

# Regenerate the SHA256SUMS integrity manifest (issue #478) from
# update.sh's KIT_FILES list. Run after ANY change under files/ OR a
# VERSION bump (the manifest hashes the VERSION file too — every
# release PR owes a regen, issue #568 a B1) and commit the manifest
# with your PR: the fetch-integrity suite's
# freshness pin reddens `make test` on a stale manifest, and
# scripts/release.sh refuses to cut a release from one. Generation is
# deterministic (LC_ALL=C path sort), so an unchanged tree reproduces
# the committed file byte-for-byte. Temp+mv on purpose (#493 a C6): a
# red run must never delete or truncate the committed manifest in the
# working tree. Fail-loud (#701): a manifest target that exists but is
# no regular file, a failing mktemp, and a failing mv all abort
# rc != 0 — the refusal and the mktemp failure fire before any temp
# exists, and every temp-carrying failure arm removes its temp. The
# temp is mktemp-shaped, gets the destination's mode — or the house 664
# on first generation (#976 a Q2) —
# before the mv, and is re-checked for a mid-run symlink swap
# before chmod+mv (#937 B4+B8, the release-sums.sh pattern — this
# recipe was that fix's unswept sibling): the old PID-predictable temp
# name in this group-writable checkout was a symlink-plant target, and
# a redirect+mv chain rides the invoker umask into the tree — umask 077
# dropped the group-read bit kit-managed checkouts rely on (#819).
# The destination carries the #969 B4 half too (#1177 point 1): a
# concurrent writer swapping the tracked manifest for a DIRECTORY between
# the entry refusal and the mv makes mv move the temp INSIDE it and
# return 0 over a broken tree. This closes the LAST uncovered member of
# the destination-shape class — the entry check and the temp -L recheck
# live here, #969 B4 carried both halves into rules-audit, release-sums.sh
# is covered by its post-rewrite verification, and the install.sh /
# update.sh manifest writes stage into fresh mktemp -d trees (the
# destination never pre-exists — out of class). Consistency item, not a
# threat-model one: the trigger needs a DELIBERATE concurrent actor (no
# legitimate workflow swaps a tracked file for a directory) and the impact
# is self-revealing — the temp carries the correct sums, git status/diff
# show the typechange, release freshness fails loud. Class boundary:
# pre-existing named destinations in concurrently-writable trees only.
sums:
	@_sums_tmp=""; \
		_sums_mode=""; \
		if [ -e SHA256SUMS ] && [ ! -f SHA256SUMS ]; then \
			echo "error:  SHA256SUMS exists but is not a regular file — refusing to regenerate over it"; \
			exit 1; \
		fi; \
		if [ -f SHA256SUMS ]; then \
			if ! _sums_mode="$$(stat -c %a SHA256SUMS)"; then \
				echo "error:  cannot read the mode of SHA256SUMS — not regenerating"; \
				exit 1; \
			fi; \
		else \
			_sums_mode="664"; \
		fi; \
		if ! _sums_tmp="$$(mktemp SHA256SUMS.tmp.XXXXXX)"; then \
			echo "error:  mktemp failed for the SHA256SUMS temp (is the repo root writable?)"; \
			exit 1; \
		fi; \
		if ! sh ./scripts/gen-sums.sh >"$$_sums_tmp"; then \
			echo "error:  SHA256SUMS generation failed (a listed file missing?)"; \
			rm -f "$$_sums_tmp"; \
			exit 1; \
		fi; \
		if ! cmp -s SHA256SUMS "$$_sums_tmp"; then \
			if [ -L "$$_sums_tmp" ]; then \
				echo "error:  the SHA256SUMS temp turned into a symlink mid-write — not replacing the manifest"; \
				rm -f "$$_sums_tmp"; \
				exit 1; \
			fi; \
			if [ -n "$$_sums_mode" ] && ! chmod "$$_sums_mode" "$$_sums_tmp"; then \
				echo "error:  cannot set mode $$_sums_mode on the SHA256SUMS temp — not replacing the manifest"; \
				rm -f "$$_sums_tmp"; \
				exit 1; \
			fi; \
			if [ -d SHA256SUMS ]; then \
				echo "error:  SHA256SUMS turned into a directory mid-run — not replacing the manifest"; \
				rm -f "$$_sums_tmp"; \
				exit 1; \
			fi; \
			if mv "$$_sums_tmp" SHA256SUMS; then \
				echo "SHA256SUMS regenerated ($$(wc -l < SHA256SUMS | tr -d ' ') entries) — commit it with your PR"; \
			else \
				echo "error:  replacing SHA256SUMS failed — the manifest was NOT regenerated"; \
				rm -f "$$_sums_tmp"; \
				exit 1; \
			fi; \
		else \
			rm -f "$$_sums_tmp"; \
			echo "SHA256SUMS already fresh ($$(wc -l < SHA256SUMS | tr -d ' ') entries)"; \
		fi

# Entry-checksum blocks (issue #492): rewrite the verified-install hash
# in README.md / docs/getting-started.md from this tree's
# files/install.sh. RELEASE-PR ONLY -- the hash describes the bytes the
# Pages entry serves from `stable`; a mid-cycle run would publish a
# hash for bytes stable does not serve yet (users' verification would
# fail falsely until the release). `make release` pre-flights freshness
# (scripts/release-sums.sh --check) and refuses a stale block. This is
# NOT the SHA256SUMS manifest -- that is `make sums`.
release-sums:
	@sh ./scripts/release-sums.sh

# Download the pinned shfmt into ~/.local/bin (single static binary,
# no root). CI uses this too -- the Makefile is the one source of the
# version pin. Fail-loud + atomic (review a B1/B2, #301): every failure
# edge exits 1 explicitly (the trailing PATH-note case must never zero a
# failed run), and the download lands on an atomic temp -- a broken
# transfer never truncates an existing install in place. The temp name
# is mktemp-random (#1176): the old name was predictable -- a CONSTANT
# at runtime (make collapses $$ to $ before the shell sees it; the
# shellmetrics twin was a live PID) -- in the agent-owned bin dir, a
# symlink-plant target (curl -o writes through a planted link,
# clobbering the victim). The chmod and mv acts carry [ -L ] rechecks
# pairing their windows (the sums recipe / rules-audit #969 B4 shape;
# rm removes the link only); the --version exec between them reads the
# temp under the same recheck-1 gate -- its act-to-act window is the
# disclosed house residual (#1256 a S1). The artifact
# digest is verified against the SHFMT_SHA256_* pins BEFORE the binary
# is ever executed (#485 F28): --version alone is a probe a compromised
# release can satisfy. SHFMT_BIN_DIR
# (env) redirects the destination so the unit suite can pin this target
# inside its scratch sandbox; set-but-EMPTY fails loud (the `-` form
# keeps the empty value, mkdir errors -- review b D6) and a stale-temp
# sweep at the start clears orphans from interrupted runs, age-guarded
# (review b D7 + c F3): only temps older than 30 minutes match, so a
# concurrent run's in-flight temp (seconds old) is never swept. Belt
# after #1176: the fetch's failure arms remove their temps, but a temp
# stranded by SIGKILL has no failure arm to remove it.
#
# Verify-and-noop (#867): an existing binary whose sha256 matches the
# platform pin skips the download entirely -- CI caches the installed
# binary (test-unit.yml, cache key includes the version pin), and a warm cache
# hit must not re-download. The noop compares DIGESTS, never --version:
# it never executes the candidate (the F28 discipline), so a corrupted
# cache restore falls through to a fresh digest-verified download
# instead of passing, and a pin bump invalidates by digest too. The
# curl carries the same retry backoff as the workflows' opencode
# fetches (--retry 5 --retry-delay 10 --retry-all-errors) -- PR #865's
# red was a transient HTTP 618 on exactly this fetch -- and stays
# fail-loud once the retries are exhausted.
install-shfmt:
	@case "$$(uname -s)/$$(uname -m)" in \
		Linux/x86_64) plat=linux_amd64; want='$(SHFMT_SHA256_linux_amd64)' ;; \
		Linux/aarch64) plat=linux_arm64; want='$(SHFMT_SHA256_linux_arm64)' ;; \
		Darwin/x86_64) plat=darwin_amd64; want='$(SHFMT_SHA256_darwin_amd64)' ;; \
		Darwin/arm64) plat=darwin_arm64; want='$(SHFMT_SHA256_darwin_arm64)' ;; \
		*) echo "error: unsupported platform for the shfmt download -- install v$(SHFMT_VERSION) manually"; exit 1 ;; \
	esac; \
	bin="$${SHFMT_BIN_DIR-$${HOME}/.local/bin}"; \
	mkdir -p "$$bin" || exit 1; \
	if [ -f "$$bin/shfmt" ]; then \
		if command -v sha256sum >/dev/null 2>&1; then \
			have="$$(sha256sum "$$bin/shfmt" | awk '{print $$1}')"; \
		else \
			have="$$(shasum -a 256 "$$bin/shfmt" | awk '{print $$1}')"; \
		fi; \
		if [ "$$have" = "$$want" ]; then \
			chmod +x "$$bin/shfmt" || exit 1; \
			echo "shfmt v$(SHFMT_VERSION) already installed at $$bin/shfmt (digest verified) -- skipping download"; \
			exit 0; \
		fi; \
	fi; \
	find "$$bin" -name '.shfmt.tmp.*' -mmin +30 -delete 2>/dev/null || true; \
	if ! tmp="$$(mktemp "$$bin/.shfmt.tmp.XXXXXX")"; then \
		echo "error:  mktemp failed for the shfmt download temp (is $$bin writable?) -- cannot install"; \
		exit 1; \
	fi; \
	echo "downloading shfmt v$(SHFMT_VERSION) ($$plat) -> $$bin/shfmt"; \
	curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors -o "$$tmp" \
		"https://github.com/mvdan/sh/releases/download/v$(SHFMT_VERSION)/shfmt_v$(SHFMT_VERSION)_$$plat" \
		|| { rm -f "$$tmp"; exit 1; }; \
	if command -v sha256sum >/dev/null 2>&1; then \
		got="$$(sha256sum "$$tmp" | awk '{print $$1}')"; \
	else \
		got="$$(shasum -a 256 "$$tmp" | awk '{print $$1}')"; \
	fi; \
	if [ -z "$$got" ]; then \
		rm -f "$$tmp"; \
		echo "error:  no sha256 tool found (sha256sum or shasum) -- cannot verify the download, NOT installing"; \
		exit 1; \
	fi; \
	if [ "$$got" != "$$want" ]; then \
		rm -f "$$tmp"; \
		echo "error:  shfmt checksum mismatch for $$plat"; \
		echo "        want $$want"; \
		echo "        got  $$got"; \
		echo "        download corrupted or compromised -- NOT installed; verify the release assets and"; \
		echo "        update the SHFMT_SHA256_* pins if the release legitimately changed."; \
		exit 1; \
	fi; \
	if [ -L "$$tmp" ]; then \
		rm -f "$$tmp"; \
		echo "error:  the shfmt download temp turned into a symlink mid-fetch -- not installing"; \
		exit 1; \
	fi; \
	chmod +x "$$tmp" || { rm -f "$$tmp"; exit 1; }; \
	"$$tmp" --version >/dev/null || { rm -f "$$tmp"; echo "error: downloaded shfmt failed its --version probe"; exit 1; }; \
	if [ -L "$$tmp" ]; then \
		rm -f "$$tmp"; \
		echo "error:  the shfmt download temp turned into a symlink mid-install -- not installing"; \
		exit 1; \
	fi; \
	mv -f "$$tmp" "$$bin/shfmt" || { rm -f "$$tmp"; exit 1; }; \
	"$$bin/shfmt" --version
# No trailing PATH-note case (round d H1): the resolver export above
# puts the bin dir on every recipe PATH, so "not on your PATH" could
# never fire in make context -- dead guard, removed. The final
# --version print is now the recipe's rc-relevant last command (a
# failed probe reddens the target directly; every download edge still
# exits 1 explicitly above).

# Download/verify/install the pinned shellcheck (#1269). The DIGEST
# gates the release TARBALL -- the downloaded artifact -- BEFORE any
# extraction or execution (#485 F28, the install-shfmt discipline); a
# verified tarball persists in SHELLCHECK_CACHE_DIR (default
# ~/.local/cache/shellcheck -- CI caches that dir, a warm
# digest-matching tarball skips the network entirely, a corrupted one
# falls through to a fresh verified download), and the binary extracts
# atomically (mktemp -d + mv) into SHELLCHECK_BIN_DIR (default
# ~/.local/bin, overridable for the unit suite's stub runs). The
# stale-temp sweep is age-guarded (the shfmt review-c F3 shape): only
# temps older than 30 minutes match, so a concurrent run's in-flight
# temp is never swept. Symlink rechecks pair the fetch/mv windows (the
# #1176/#976 discipline); the --version exec between the chmod and
# the pre-mv recheck reads the temp under the same recheck-1 gate --
# its act-to-act window is the disclosed house residual (#1256 a S1,
# the install-shfmt shape), and the tar extraction reads the tarball
# after its digest -- a verify-then-use gap the shfmt/shellmetrics
# twins carry behaviorally without their own comments spelling it
# out; shellcheck discloses it here (#1271 a B7, alongside the B6
# exec-window sentence above). CI runs it every gate job; contributor hosts
# may keep their distro shellcheck -- make lint pins no shellcheck
# version (only shfmt's), the 0.9.0 pin buys the CI lane behavior
# parity.
install-shellcheck:
	@case "$$(uname -s)/$$(uname -m)" in \
		Linux/x86_64) plat=linux_amd64; asset=linux.x86_64; want='$(SHELLCHECK_SHA256_linux_amd64)' ;; \
		Linux/aarch64) plat=linux_arm64; asset=linux.aarch64; want='$(SHELLCHECK_SHA256_linux_arm64)' ;; \
		Darwin/x86_64) plat=darwin_amd64; asset=darwin.x86_64; want='$(SHELLCHECK_SHA256_darwin_amd64)' ;; \
		Darwin/arm64) echo "error: shellcheck v$(SHELLCHECK_VERSION) ships no darwin/arm64 release asset"; \
			echo "        install with:  brew install shellcheck"; \
			exit 1 ;; \
		*) echo "error: unsupported platform for the shellcheck download -- install v$(SHELLCHECK_VERSION) manually"; exit 1 ;; \
	esac; \
	bin="$${SHELLCHECK_BIN_DIR-$${HOME}/.local/bin}"; \
	cache="$${SHELLCHECK_CACHE_DIR-$${HOME}/.local/cache/shellcheck}"; \
	mkdir -p "$$bin" "$$cache" || exit 1; \
	tarball="$$cache/shellcheck-v$(SHELLCHECK_VERSION).$$plat.tar.xz"; \
	have=""; \
	if [ -f "$$tarball" ]; then \
		if command -v sha256sum >/dev/null 2>&1; then \
			have="$$(sha256sum "$$tarball" | awk '{print $$1}')"; \
		else \
			have="$$(shasum -a 256 "$$tarball" | awk '{print $$1}')"; \
		fi; \
	fi; \
	if [ "$$have" != "$$want" ]; then \
		if ! curl -fsSL --retry 5 --retry-delay 10 --retry-all-errors \
			-o "$$tarball.tmp" \
			"https://github.com/koalaman/shellcheck/releases/download/v$(SHELLCHECK_VERSION)/shellcheck-v$(SHELLCHECK_VERSION).$$asset.tar.xz"; then \
			rm -f "$${tarball:?}.tmp"; \
			echo "error: shellcheck v$(SHELLCHECK_VERSION) download failed (retries exhausted)"; \
			exit 1; \
		fi; \
		if command -v sha256sum >/dev/null 2>&1; then \
			got="$$(sha256sum "$$tarball.tmp" | awk '{print $$1}')"; \
		else \
			got="$$(shasum -a 256 "$$tarball.tmp" | awk '{print $$1}')"; \
		fi; \
		if [ -z "$$got" ]; then \
			rm -f "$${tarball:?}.tmp"; \
			echo "error: no sha256 tool found (sha256sum or shasum) -- cannot verify, NOT installing"; \
			exit 1; \
		fi; \
		if [ "$$got" != "$$want" ]; then \
			rm -f "$${tarball:?}.tmp"; \
			echo "error: shellcheck checksum mismatch for $$plat"; \
			echo "        want $$want"; \
			echo "        got  $$got"; \
			echo "        download corrupted or compromised -- NOT installed; verify the release assets and"; \
			echo "        update the SHELLCHECK_SHA256_* pins if the release legitimately changed."; \
			exit 1; \
		fi; \
		if [ -L "$$tarball.tmp" ]; then \
			rm -f "$${tarball:?}.tmp"; \
			echo "error: the shellcheck download temp turned into a symlink mid-fetch -- not installing"; \
			exit 1; \
		fi; \
		if mv -f "$$tarball.tmp" "$$tarball"; then \
			echo "fetched shellcheck v$(SHELLCHECK_VERSION) ($$plat) -> $$tarball"; \
		else \
			rm -f "$${tarball:?}.tmp"; \
			exit 1; \
		fi; \
	else \
		echo "shellcheck v$(SHELLCHECK_VERSION) tarball already cached (digest verified) at $$tarball"; \
	fi; \
	find "$$bin" -maxdepth 1 -name '.shellcheck.tmp.*' -mmin +30 -exec rm -rf -- {} + 2>/dev/null || true; \
	if ! tmpd="$$(mktemp -d "$$bin/.shellcheck.tmp.XXXXXX")"; then \
		echo "error: mktemp failed for the shellcheck extraction temp (is $$bin writable?)"; \
		exit 1; \
	fi; \
	if ! tar -xJf "$$tarball" -C "$$tmpd"; then \
		rm -rf "$$tmpd"; \
		echo "error: cannot extract the shellcheck tarball (xz available?)"; \
		exit 1; \
	fi; \
	if [ ! -f "$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" ] || \
		[ -L "$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" ]; then \
		rm -rf "$$tmpd"; \
		echo "error: tarball layout changed (no regular shellcheck-v$(SHELLCHECK_VERSION)/shellcheck member) -- NOT installing"; \
		exit 1; \
	fi; \
	chmod +x "$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" || { rm -rf "$$tmpd"; exit 1; }; \
	"$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" --version >/dev/null || { rm -rf "$$tmpd"; \
		echo "error: extracted shellcheck failed its --version probe"; exit 1; }; \
	if [ -L "$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" ]; then \
		rm -rf "$$tmpd"; \
		echo "error: the extraction temp turned into a symlink mid-run -- not installing"; \
		exit 1; \
	fi; \
	if mv -f "$$tmpd/shellcheck-v$(SHELLCHECK_VERSION)/shellcheck" "$$bin/shellcheck"; then \
		rm -rf "$$tmpd"; \
	else \
		rm -rf "$$tmpd"; \
		echo "error: installing the extracted shellcheck failed"; \
		exit 1; \
	fi; \
	"$$bin/shellcheck" --version

check-host:
	@echo "=== Contributor host check ==="
	@sh tests/check-host.sh

# Python syntax gate (review 0.0.39a C5): a syntax error in the shipped
# py/ scripts otherwise ships green until an e2e run (or a user) hits it.
# Scope = CHECK_PY_FILES (disk-derived, #485 F29 -- see its definition
# above). The empty-list guard fails loud: `python3 -m py_compile` with
# zero operands exits 0, so a broken derivation must not green the gate
# vacuously. PYTHONPYCACHEPREFIX keeps the bytecode cache out of the
# repo tree (the workflow-consistency test derives requirements from
# files/ on disk) -- the prefix dir is a mktemp receiver the recipe
# removes on exit (issue #1152: the bare mktemp -d leaked one pyc-mirror
# dir into the host /tmp per run). The tui/*.tsx assets are gated
# CI-only by tests/tsx-syntax-gate.sh (issue #114): a parse check needs
# node + pinned typescript — kept out of the unit-suite host
# requirements on purpose.
check-py:
	@echo "=== Python syntax check (shipped scripts) ==="
	@test -n "$(CHECK_PY_FILES)" || { echo "error:  no py scripts found under files/opencode-permissions-kit-lib/py"; exit 1; }
	@pfx="$$(mktemp -d)" && trap 'rm -rf "$$pfx"' EXIT INT TERM HUP && \
		trap 'exit 130' INT && trap 'exit 143' TERM && trap 'exit 129' HUP && \
		PYTHONPYCACHEPREFIX="$$pfx" python3 -m py_compile $(CHECK_PY_FILES)
	@echo "Python syntax OK."

test-opencode-as-opencode:
	@echo "=== Wrapper Validation Tests ==="
	@./tests/unit/test-opencode-as-opencode.sh

test-as-opencode-core:
	@echo "=== Wrapper Core Lib Tests ==="
	@./tests/unit/test-as-opencode-core.sh

test-jsonc-parser:
	@echo "=== JSONC Parser Edge-Case Tests ==="
	@./tests/unit/test-jsonc-parser.sh

test-template-bash-rules:
	@echo "=== Template Bash Rule Tests ==="
	@./tests/unit/test-template-bash-rules.sh

test-git-config:
	@echo "=== Git-Config Toggle Tests ==="
	@./tests/unit/test-git-config.sh

test-container-backend:
	@echo "=== Container Backend Tests ==="
	@./tests/unit/test-container-backend.sh

test-bypass-guard:
	@echo "=== Wrapper-Bypass Guard Tests ==="
	@./tests/unit/test-bypass-guard.sh

test-wsl-exposure:
	@echo "=== WSL2 /mnt/c exposure Tests ==="
	@./tests/unit/test-wsl-exposure.sh

test-ui:
	@echo "=== UI Helper Tests ==="
	@./tests/unit/test-ui.sh

test-kit-cli:
	@echo "=== CLI Dispatcher Tests ==="
	@./tests/unit/test-kit-cli.sh

test-mkcert-reuse:
	@echo "=== mkcert CA reuse Tests ==="
	@./tests/unit/test-mkcert-reuse.sh

test-ddev-as-opencode:
	@echo "=== ddev-as-opencode Tests ==="
	@./tests/unit/test-ddev-as-opencode.sh

test-ddev-migrate:
	@echo "=== ddev database migration Tests ==="
	@./tests/unit/test-ddev-migrate.sh

test-ddev-hosts:
	@echo "=== Windows hosts bridge Tests ==="
	@./tests/unit/test-ddev-hosts.sh

e2e:
	@E2E_OC_VERSION='$(E2E_OC_VERSION)' E2E_GIT_CHANNEL='$(E2E_GIT_CHANNEL)' sh ./tests/e2e/run.sh

e2e-rootless:
	@E2E_OC_VERSION='$(E2E_OC_VERSION)' E2E_GIT_CHANNEL='$(E2E_GIT_CHANNEL)' sh ./tests/e2e/run-docker-rootless.sh $(if $(ARGS),$(ARGS))

e2e-ddev:
	@E2E_OC_VERSION='$(E2E_OC_VERSION)' sh ./tests/e2e/run-ddev.sh $(if $(ARGS),$(ARGS))

e2e-ddev-fresh:
	@sh ./tests/e2e/run-ddev.sh --fresh

e2e-all: e2e e2e-rootless

version:
	@[ -n "$(VERSION)" ] || { echo "Usage: make version VERSION=x.y.z"; exit 1; }
	@echo "$(VERSION)" > VERSION
	@echo "Version stamp set to $(VERSION) (VERSION file). Also run 'make sums' — the manifest's VERSION entry must ride the bump (#568 a T1)."
	@echo "Release: tag it, then fast-forward 'stable' to master (internal/process/release-handling.md)."

check-version:
	@v="$$(cat VERSION)"; \
	ok=1; \
	oldifs="$$IFS"; IFS=.; set -- $$v; IFS="$$oldifs"; \
	[ "$$#" -eq 3 ] || ok=0; \
	for c in "$$@"; do case "$$c" in ''|*[!0-9]*) ok=0 ;; esac; done; \
	if [ "$$ok" -ne 1 ]; then \
		echo "VERSION file is not a semver stamp (X.Y.Z, digits only): '$$v'"; exit 1; \
	fi; \
	i="$$(sed -n 's/.*KIT_BRANCH="\$${KIT_BRANCH:-\([^"]*\)}".*/\1/p' files/install.sh | head -1)"; \
	u="$$(sed -n 's/.*KIT_BRANCH="\$${KIT_BRANCH:-\([^"]*\)}".*/\1/p' files/opencode-permissions-kit-lib/management/update.sh | head -1)"; \
	normalize() { printf '%s' "$$1" | sed 's/^\$${[^:]*:-//; s/}$$//'; }; \
	i="$$(normalize "$$i")"; u="$$(normalize "$$u")"; \
	if [ -z "$$i" ] || [ "$$i" != "$$u" ]; then \
		echo "MISMATCH: install.sh KIT_BRANCH=$$i update.sh KIT_BRANCH=$$u"; exit 1; \
	fi; \
	if [ "$$i" != "master" ]; then \
		echo "UNEXPECTED DEFAULT: in-code KIT_BRANCH default must stay 'master' (stable is docs-only + stamp), got '$$i'"; exit 1; \
	fi; \
	echo "Version stamp: $$v  (in-code channel default '$$i'; docs one-liners use the stable mirror)"

release:
	@[ -n "$(VERSION)" ] || { echo "Usage: make release VERSION=x.y.z"; exit 1; }
	@./scripts/release.sh $(VERSION) $(if $(ARGS),$(ARGS))

test-project-paths:
	@echo "=== Project Path Policy Tests ==="
	@./tests/unit/test-project-paths.sh

test-workflows:
	@echo "=== CI Workflow Consistency Tests ==="
	@./tests/unit/test-workflows.sh

test-docs:
	@echo "=== Docs Link Check ==="
	@./tests/unit/test-docs.sh

test-docs-loop:
	@echo "=== Docs-Loop Pins (AGENTS.md byte cap + metrics script, issue #755) ==="
	@./tests/unit/test-docs-loop.sh

test-line-length:
	@echo "=== Line Length Ratchet ==="
	@./tests/unit/test-line-length.sh

test-render-ratchet:
	@echo "=== Render-Row Ratchet (issue #1098) ==="
	@./tests/unit/test-render-ratchet.sh

test-string-continuations:
	@echo "=== String-Continuation Guard ==="
	@./tests/unit/test-string-continuations.sh

test-check-host:
	@echo "=== Check-Host gh Warning Pins (issue #335) ==="
	@./tests/unit/test-check-host.sh

test-format-gate:
	@echo "=== shfmt Format-Gate Pins (issue #255 stage 0a) ==="
	@./tests/unit/test-format-gate.sh

test-install-args:
	@echo "=== install.sh Arg-Parsing Tests ==="
	@./tests/unit/test-install-args.sh

test-kit-files:
	@echo "=== Kit File List Consistency Tests ==="
	@./tests/unit/test-kit-files.sh

test-conf-reader-strip:
	@echo "=== Conf Reader Quote-Strip Gate (issue #786) ==="
	@./tests/unit/test-conf-reader-strip.sh

test-conf-source-seam:
	@echo "=== Conf Source Seam Gate (issues #973/#967) ==="
	@./tests/unit/test-conf-source-seam.sh

test-charset-gate-idiom:
	@echo "=== Charset-Gate Idiom Census (#670 a M2 class) ==="
	@./tests/unit/test-charset-gate-idiom.sh

test-tui-mode:
	@echo "=== TUI Mode Display Tests ==="
	@./tests/unit/test-tui-mode.sh

test-uninstall:
	@echo "=== Uninstall Tests ==="
	@./tests/unit/test-uninstall.sh

test-uninstall-core:
	@echo "=== Uninstall Section-Lib Tests (issue #346) ==="
	@./tests/unit/test-uninstall-core.sh

test-status:
	@echo "=== Status Tests ==="
	@./tests/unit/test-status.sh

test-status-core:
	@echo "=== Status Section-Lib Tests (issue #346) ==="
	@./tests/unit/test-status-core.sh

test-doctor:
	@echo "=== Doctor Tests (issue #313) ==="
	@./tests/unit/test-doctor.sh
test-doctor-core:
	@echo "=== Doctor Section-Lib Tests (issue #346, #448) ==="
	@./tests/unit/test-doctor-core.sh

test-update-flags:
	@echo "=== update.sh Flag Tests ==="
	@./tests/unit/test-update-flags.sh

test-update-core:
	@echo "=== Update Phase-Lib Tests (issue #346) ==="
	@./tests/unit/test-update-core.sh

test-install-core:
	@echo "=== Install Phase-Lib Tests (issue #346) ==="
	@./tests/unit/test-install-core.sh

test-release:
	@echo "=== Release Helper Tests ==="
	@./tests/unit/test-release.sh

test-fetch-integrity:
	@echo "=== Fetch Integrity Tests (issue #478) ==="
	@./tests/unit/test-fetch-integrity.sh

test-fs-baseline:
	@echo "=== Group-Baseline Progress Tests ==="
	@./tests/unit/test-fs-baseline.sh

test-git-heal-core:
	@echo "=== Git Heal Hooks Tests (#671) ==="
	@./tests/unit/test-git-heal-core.sh

test-git-protection-core:
	@echo "=== Git Protection (O4 Pointer Layout) Tests (#704) ==="
	@./tests/unit/test-git-protection-core.sh

test-staged-write:
	@echo "=== Symlink-Safe Write / Handover Gate Tests (0.0.39g) ==="
	@./tests/unit/test-staged-write.sh

test-e2e-sources:
	@echo "=== E2E Source-Consistency Tests ==="
	@./tests/unit/test-e2e-sources.sh

test-browser-bridge:
	@echo "=== WSL Browser Bridge Tests ==="
	@./tests/unit/test-browser-bridge.sh

test-security-advisories:
	@echo "=== Security Advisory Database/Watch Tests ==="
	@./tests/unit/test-security-advisories.sh

test-log:
	@echo "=== Audit Log Tests ==="
	@./tests/unit/test-log.sh

test-deploy-lib:
	@echo "=== Lib Deploy Manifest Tests (0.0.41d) ==="
	@./tests/unit/test-deploy-lib.sh
test-update-check:
	@echo "=== Kit Update Check Tests (issue #358) ==="
	@./tests/unit/test-update-check.sh
test-harness:
	@echo "=== Test Harness Meta Tests (issue #394) ==="
	@./tests/unit/test-harness.sh

test-rider-lint:
	@echo "=== Rider Lint Tests (issue #460) ==="
	@./tests/unit/test-rider-lint.sh

test-leg-census:
	@echo "=== Blind-Leg Census Gate (opk-agent-feedback#433) ==="
	@./tests/unit/test-leg-census.sh

test-rm-census:
	@echo "=== rm-Guard Census Gate (#1284) ==="
	@./tests/unit/test-rm-census.sh

test-stdin-anchor:
	@echo "=== Stdin-Run Caller-Dir Anchor Tests (issue #405) ==="
	@./tests/unit/test-stdin-anchor.sh

test-secure-binary:
	@echo "=== Binary Hardening Tests (0.0.41c) ==="
	@./tests/unit/test-secure-binary.sh

test-sudoers-deploy:
	@echo "=== Sudoers Pipeline Tests (0.0.41b) ==="
	@./tests/unit/test-sudoers-deploy.sh

test-sandbox-policy:
	@echo "=== Unit-Test Sandbox Policy Tests (0.0.42e C1) ==="
	@./tests/unit/test-sandbox-policy.sh

test-pages:
	@echo "=== Pages Site Tests ==="
	@./tests/unit/test-pages.sh

test-agents-host-notes:
	@echo "=== Agent Host Notes Tests ==="
	@./tests/unit/test-agents-host-notes.sh

test-rules-index-parity:
	@echo "=== Rules INDEX Parity Tests ==="
	@./tests/unit/test-rules-index-parity.sh

test-skills-lint:
	@echo "=== Agent Skills Lint (issue #178) ==="
	@./tests/unit/test-skills-lint.sh

test-reviews-meta-aggregate:
	@echo "=== Reviews-Meta Aggregator (compat + PR-stem era, run 2026-10-22) ==="
	@./tests/unit/test-reviews-meta-aggregate.sh

test-rules-meta:
	@echo "=== Rule-Meta Audit Pins (invariants 1-10) ==="
	@./tests/unit/test-rules-meta.sh

test-rules-revisit:
	@echo "=== Rule-Meta Revisit Workflow Pins (phase 4) ==="
	@./tests/unit/test-rules-revisit.sh

rules-report:
	@sh scripts/rules-report.sh
