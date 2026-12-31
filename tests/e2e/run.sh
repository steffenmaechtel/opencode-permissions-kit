#!/bin/sh
# e2e/run.sh — End-to-end test in Docker container
# Builds an Ubuntu image, installs opencode + our kit, verifies the soft-only
# protection model (DDEV-WORKING): opencode runs as its own user against a
# rootless container backend, no hard ACL denies, ddev can read its files.
# Run from repo root: ./tests/e2e/run.sh
# Shares its build/cache/check scaffolding with run-docker-rootless.sh (lib.sh).
set -e

E2E_IMAGE="opencode-e2e"
# Env-overridable; lib.sh appends the checkout-path suffix (issue #366) so
# parallel same-suite runs from another worktree cannot collide on the name.
E2E_CONTAINER="${E2E_CONTAINER:-opencode-e2e-test}"
. "$(dirname "$(readlink -f "$0")")/lib.sh"

echo ""
echo "${CYAN}=============================================${NC}"
echo "${CYAN}  opencode permissions kit — E2E Test${NC}"
echo "${CYAN}=============================================${NC}"
echo ""

echo "--- opencode binary cache (version-keyed) ---"
e2e_resolve_cache
e2e_fetch_old

e2e_prepare_project

e2e_start_container

# Detect the OUTER docker layout (rootful vs rootless). Only the podman-rootless
# section (12i) uses it: on a rootless host the e2e container runs in a nested
# user namespace and needs an in-range subuid seed; a rootful host (CI) takes
# the kit's true default path. See lib.sh e2e_detect_host_layout.
e2e_detect_host_layout

# Environment fidelity (issue #118): record WHICH git the suite ran against —
# the #116 unreadable-CWD fatal only existed on git >= 2.55 and was invisible
# at the distro floor. On the 'latest' channel also assert the PPA git really
# landed: a silently broken PPA add must not degrade the git-latest lane
# (the e2e-2x-git-latest job) to a second distro run. Floor is noble's
# stock git (2.43) — bump when the base
# image moves to a newer distro release.
E2E_GIT_VERSION="$(E 'git --version 2>/dev/null' | grep -oE '[0-9]+(\.[0-9]+)+' | head -1 || true)"
echo "  container git: ${E2E_GIT_VERSION:-not found} (channel: ${E2E_GIT_CHANNEL:-distro})"
if [ "${E2E_GIT_CHANNEL:-distro}" = "latest" ]; then
    check "git channel 'latest': PPA git newer than the distro floor (2.43)" \
        awk -v v="${E2E_GIT_VERSION:-0}" 'BEGIN{split(v,a,"."); \
            if(a[1]+0>2 || (a[1]+0==2 && a[2]+0>43)) exit 0; exit 1}'
fi

echo ""
echo "--- 1. Install opencode (from cache) ---"
E 'bash /opencode-cache/install.sh --binary /opencode-cache/opencode-'"$OC_VERSION"'/opencode' || {
    echo "  ${RED}FAIL${NC}  opencode installer failed (network issue?)"
    if E 'test -x /home/dev/.opencode/bin/opencode'; then
        echo "  ${GREEN}OK${NC}  opencode binary already present"
    else
        failures=1
        passed=0
        echo ""
        echo "${RED}E2E aborted — cannot install opencode.${NC}"
        sudo rm -rf "$TMP_PROJECT"
        exit 1
    fi
}

echo ""
echo "--- 1b. status.sh before install (not-installed state) ---"
check "status.sh (not installed) reports hardening NOT active" \
    E 'cd /tmp && sh /home/dev/repo/files/opencode-permissions-kit-lib/management/status.sh 2>&1 | grep -q "NOT active"'
# 0.0.48b W1: the exit contract at the one deterministic not-installed
# point — full mode stays 0 (status is a diagnostic, never "failed" for
# reporting absence), --short reports the loudest not-green state as 1
# and prints exactly one line (issue #158).
check "status.sh (not installed) full mode exits 0 (issue #158)" \
    E 'cd /tmp && sh /home/dev/repo/files/opencode-permissions-kit-lib/management/status.sh >/dev/null 2>&1; test $? -eq 0'
check "status.sh (not installed) --short: one line, exit 1 (issue #158)" \
    E 'cd /tmp && sh /home/dev/repo/files/opencode-permissions-kit-lib/management/status.sh --short >/tmp/st-notinst-short.log 2>&1; test $? -eq 1 && test "$(grep -c . /tmp/st-notinst-short.log)" = 1'

echo ""
echo "--- 2. Run install (from local repo checkout, podman-rootless backend) ---"
# Pre-create a default-user config so install.sh must back it up and
# install the deny-all config (--yes auto-answers the backup prompt).
# podman-rootless because the e2e container has no systemd (docker-rootless
# provisioning would abort — rootless is mandatory now).
E 'mkdir -p /home/dev/.config/opencode && printf "%s\n" "{\"model\":\"dummy\"}" > /home/dev/.config/opencode/opencode.jsonc'
# Agent-resource fixtures (issue #19): skills in the developer's ~/.agents
# and ~/.claude (the two dirs opencode auto-scans for
# <dir>/skills/**/SKILL.md) — the install must MOVE both into
# /home/opencode (--yes default) with the sharing-group baseline.
E 'mkdir -p /home/dev/.agents/skills/my-skill /home/dev/.claude/skills/claude-skill && printf "name: my-skill\n---\nbody\n" > /home/dev/.agents/skills/my-skill/SKILL.md && printf "name: claude-skill\n---\nbody\n" > /home/dev/.claude/skills/claude-skill/SKILL.md && printf "agent-notes\n" > /home/dev/.agents/notes.md && printf "oauth-credentials" > /home/dev/.claude/.credentials.json && chmod 700 /home/dev/.agents /home/dev/.claude && chmod 600 /home/dev/.agents/skills/my-skill/SKILL.md /home/dev/.claude/skills/claude-skill/SKILL.md'

echo ""
echo "--- 2z. LLM hygiene canary: no provider credentials in the container ---"
# A real LLM call needs a prompt arm AND provider credentials. The run
# arm below (12e.3) is pinned to a nonexistent model and 12r trips on
# spent tokens — but neither helps if credentials ever leak INTO this
# container (E2E_RUN_ARGS mounts, docker -e). Credential stores by
# generation: 1.x keeps provider keys in <home>/.local/share/opencode/
# auth.json; 2.x keeps them in the SQLite credential table, whose
# one-time legacy import READS that auth.json — a leaked 1.x-style file
# would be imported on first run, so the file check blocks that channel
# too. The canary covers every home (root's via sudo — the row runs as
# dev, a plain test reads through 0700 /root as absent) and any
# provider-key-shaped env var. Residual, recorded (pr-1305 a S1): a
# populated 2.x credential DATABASE inside a leaked data dir is not
# visible here — the 12r token tripwire is the backstop that catches
# the burn such credentials would cause.
check "2z canary: no auth.json under any container home (sudo, all homes)" \
    E 'for d in /root /home/*; do if sudo test -e "$d/.local/share/opencode/auth.json"; then exit 1; fi; done'
check "2z canary: no provider key env in the container (suffix sweep)" \
    E 'test "$(env | grep -cE "_API_KEY=|_AUTH_TOKEN=")" -eq 0'

echo ""
echo "--- 1c. ddev migration fixtures (fake ddev + dev registry, issue #15) ---"
# The fake ddev (tests/e2e/fake-ddev) answers the version gate, records
# every call + the .ddev owner at call time, exports dump files, and fails
# `start ddev-broken`. The dev registry lists two projects under the
# registered root /var/www/vhosts. Base64 transport (portable GNU+BSD form,
# no -w0): the E helper takes a single sh -c string (heredocs get
# unreadable), and the fixture never needs the exec bit on the host —
# only inside the container.
FAKE_DDEV_B64="$(base64 "$(dirname "$(readlink -f "$0")")/fake-ddev" | tr -d '\n')"
E "echo $FAKE_DDEV_B64 | base64 -d | sudo tee /usr/local/bin/ddev >/dev/null && sudo chmod 755 /usr/local/bin/ddev"
E 'mkdir -p /home/dev/.ddev /var/www/vhosts/ddev-mig/.ddev /var/www/vhosts/ddev-broken/.ddev'
# Registry layouts as a real ddev home has them (>= 1.23): projects in
# the standalone project_list.yaml (4-space indent, yaml.Marshal form),
# the legacy project_info: block left over in global_config.yaml for a
# not-yet-migrated project — the install must export from BOTH. The
# third entry lives OUTSIDE the roots: the export must warn about it
# (partial-export hardening).
E 'printf "%s\n" "ddev-mig:" "    approot: /var/www/vhosts/ddev-mig" "outside-proj:" "    approot: /srv/other/outside-proj" > /home/dev/.ddev/project_list.yaml'
E 'printf "%s\n" "project_info:" "  ddev-broken:" "    approot: /var/www/vhosts/ddev-broken" > /home/dev/.ddev/global_config.yaml'
E 'printf "type: typo3\n" > /var/www/vhosts/ddev-mig/.ddev/config.yaml && printf "type: typo3\n" > /var/www/vhosts/ddev-broken/.ddev/config.yaml'
E 'touch /var/www/vhosts/ddev-mig/.ddev/.webimageBuild'
# Group-baseline fixtures: a pre-install tree (dir + file, dev-owned 644)
# plus a real dev-owned git repo (.git 700, config 600) that must become
# group-accessible so the agent-git check below is meaningful.
E 'sudo git init -q /var/www/vhosts/perm-check && sudo sh -c "cd /var/www/vhosts/perm-check && git -c user.email=dev@example.com -c user.name=dev commit -q --allow-empty -m init" && sudo mkdir -p /var/www/vhosts/perm-check/sub && sudo mkdir -p /var/www/vhosts/perm-check/.git/modules/sub && printf "m\n" | sudo tee /var/www/vhosts/perm-check/.git/modules/sub/config >/dev/null && sudo chown -R dev:dev /var/www/vhosts/perm-check && printf "old\n" | sudo tee /var/www/vhosts/perm-check/existing-file.txt >/dev/null && sudo chmod 700 /var/www/vhosts/perm-check/.git && sudo chmod 600 /var/www/vhosts/perm-check/.git/config'
# The log is written by root (version gate) AND dev (export loop): dev owns
# it, world-writable so both may append.
E 'touch /tmp/fake-ddev.log && chmod 666 /tmp/fake-ddev.log'

# Ancestor-traversal fixture: a second root UNDER the dev home, which is
# 0750 like an Ubuntu 24.04 $HOME — the install must grant traverse-only
# ACLs on /home/dev or the agent cannot reach the root at all.
E 'mkdir -p /home/dev/vhosts/hometest && chmod 750 /home/dev'

E "bash -c 'set -o pipefail; sudo bash /home/dev/repo/files/install.sh --yes --container-backend podman-rootless --projects \"/var/www/vhosts /home/dev/vhosts\" --ddev-settings ddev 2>&1 | tee /tmp/install-out.log'"
echo "  Install complete."

# Hermetic wrapper banner AND status rows (issue #358): the kit-update
# note replays from the invoking user's daily cache (stamped "current"
# for today below), and every container command via E() exports
# OPK_UPDATE_CHECK=0 — the opt-out the lib names for exactly this — so
# neither the wrapper nor status.sh's live row ever asks the mirror
# from inside the e2e container. The positive note arm is pinned in
# section 12e below.
E 'mkdir -p /home/dev/.cache/opencode-permissions-kit && printf "DATE=%s\nSTATE=current\nVER=\n" "$(date +%F)" > /home/dev/.cache/opencode-permissions-kit/update-check'

echo ""
echo "--- 2a. root-shell install refused (issue #192) ---"
# A root login (wsl -u root, su -) has no SUDO_USER, so the developer
# would resolve to root: hooks into /root, sharing group for root, and a
# ddev() hook warning no opk update can heal. The gate must abort the
# run BEFORE anything is provisioned. docker exec defaults to the IMAGE
# user — dev in this suite's Dockerfile — so -u 0 is required to model
# the root shell (the rootless suite's image has no USER directive and
# defaults to root already).
check "2a: install.sh refuses a root-shell run with the guidance message" \
    docker exec -u 0 "$E2E_CONTAINER" bash -c 'cd /home/dev/repo && bash files/install.sh --yes --container-backend podman-rootless --projects /var/www/vhosts >/tmp/root-run.log 2>&1; rc=$?; [ "$rc" -ne 0 ] && grep -q "normal user account" /tmp/root-run.log && grep -q "issues/192" /tmp/root-run.log'
check "2a: the root-shell run provisioned nothing (wrapper symlink unchanged)" \
    docker exec -u 0 "$E2E_CONTAINER" bash -c 'test "$(readlink /usr/local/bin/opencode)" = /usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode'

echo ""
echo "--- 2b. ancestor traversal (root under the 0750 dev home) ---"
check "2b: traverse-only ACL granted on the dev home" \
    E 'getfacl -p /home/dev 2>/dev/null | grep -q "^group:opencode:--x"'
check "2b: opencode can stat the root under the dev home" \
    E 'sudo -u opencode stat /home/dev/vhosts/hometest >/dev/null'
check "2b: traverse grant stays read-less (home not listable)" \
    E '! getfacl -p /home/dev 2>/dev/null | grep -q "^group:opencode:r"'
check "2b: podman-rootless never sets the ddev bind-mounts switch" \
    E '! grep -q "config global --no-bind-mounts" /tmp/fake-ddev.log'
# xdg-open shim follows the binary (issue #257): opencode >= 2.0.32
# handles a missing xdg-open itself (upstream anomalyco/opencode#52548,
# PR #56082; first fixed release v2.0.32) — the kit withholds/removes
# the fallback shim. Older 2.x and the whole 1.x line (never fixed
# upstream) keep it. Version order via sort -V, the advisories idiom.
if [ "$(printf '%s\n2.0.32\n' "$OC_VERSION" | sort -V | tail -n 1)" = "$OC_VERSION" ]; then
    check "2b: xdg-open shim withheld (opencode $OC_VERSION >= 2.0.32 opens without one, #257)" \
        E '! test -e /usr/local/bin/xdg-open'
else
    check "2b: xdg-open fallback shim deployed (opencode $OC_VERSION predates the #257 fix)" \
        E 'readlink /usr/local/bin/xdg-open | grep -q "^/usr/local/lib/opencode-permissions-kit/bin/xdg-open$"'
fi

echo ""
echo "--- 2c. ddev database migration (issue #15) ---"
check "2c: dump directory created under /var/backups" \
    E 'ls -d /var/backups/opencode-permissions-kit/ddev-migration-* >/dev/null 2>&1'
check "2c: dump exported for the healthy project" \
    E 'sudo sh -c "test -s /var/backups/opencode-permissions-kit/ddev-migration-*/ddev-mig.sql.gz"'
check "2c: manifest records OK for the healthy project" \
    E 'sudo sh -c "grep -q \"^OK|ddev-mig|\" /var/backups/opencode-permissions-kit/ddev-migration-*/manifest.conf"'
check "2c: manifest records FAIL for the unstartable project" \
    E 'sudo sh -c "grep -q \"^FAIL|ddev-broken|\" /var/backups/opencode-permissions-kit/ddev-migration-*/manifest.conf"'
check "2c: export ran while .ddev was still dev-owned (before the handover)" \
    E 'grep -q "^export-db ddev-mig .*|dev$" /tmp/fake-ddev.log'
check "2c: per-project stop recorded (one project at a time)" \
    E 'grep -q "^stop ddev-mig|" /tmp/fake-ddev.log'
check "2c: exactly one final poweroff" \
    E 'test "$(grep -c "^poweroff|" /tmp/fake-ddev.log)" = "1"'
check "2c: registry entries outside the roots trigger the export warning" \
    E 'grep -q "OUTSIDE the given roots" /tmp/install-out.log && grep -q "outside-proj" /tmp/install-out.log'
check "2c: .ddev handed over to opencode AFTER the export" \
    E 'test "$(stat -c %U /var/www/vhosts/ddev-mig/.ddev)" = "opencode"'
check "2c: install warned about the failed project (list + consequence)" \
    E 'grep -q "ddev-broken" /tmp/install-out.log && grep -q "could NOT be exported" /tmp/install-out.log'
check "2c: --yes continued past the failed export (non-interactive)" \
    E 'test -x /usr/local/bin/opencode'
check_fail "2c: DDEV_EXPORTED stamp NOT set while exports failed" \
    E 'sudo grep -q "^DDEV_EXPORTED=" /etc/opencode-permissions-kit/install.conf'
check "2c: install summary shows the dumps + import hint" \
    E 'grep -q "bin/ddev-migrate import" /tmp/install-out.log'
check "2c: recursive group baseline — subdir carries setgid" \
    E 'test -g /var/www/vhosts/perm-check/sub'
check "2c: recursive group baseline — pre-existing file is group-writable" \
    E 'test "$(stat -c %A /var/www/vhosts/perm-check/existing-file.txt | cut -c6)" = "w"'
check "2c: recursive group baseline — group is opencode everywhere" \
    E 'test "$(stat -c %G /var/www/vhosts/perm-check/existing-file.txt)" = "opencode"'
check "2c: baseline runs with live per-pass progress (issue #14)" \
    E 'grep -q "group baseline on /var/www/vhosts" /tmp/install-out.log && grep -q "entries — done" /tmp/install-out.log'
check "2c: .git dir shared + sticky-healed (dev-owned, setgid + group-writable + sticky, #651)" \
    E 'test "$(stat -c %U:%G:%a /var/www/vhosts/perm-check/.git)" = "dev:opencode:3770"'
check "2c: project root NOT sticky — legacy bit stripped by the heal (#703, W1/W2 residuals)" \
    E 'test "$(stat -c %a /var/www/vhosts/perm-check)" = "2775"'
check "2c: heal — .git/config healed dev-owned, no group write (issue #17 shared it; #651 re-narrows)" \
    E 'test "$(stat -c %U:%G:%a /var/www/vhosts/perm-check/.git/config)" = "dev:opencode:644"'
check "2c: heal — .git/hooks dev-owned, no group write (#651)" \
    E 'test "$(stat -c %U:%G:%a /var/www/vhosts/perm-check/.git/hooks)" = "dev:opencode:2755"'
check "2c: heal — modules container pinned (sticky parent gates child swaps, #655 a C2)" \
    E 'test "$(stat -c %U:%G:%a /var/www/vhosts/perm-check/.git/modules)" = "dev:opencode:3755"'
check_fail "2c: heal — agent CANNOT plant a hook (sticky .git + dev-owned hooks dir, #644/#651)" \
    E 'sudo -u opencode -H touch /var/www/vhosts/perm-check/.git/hooks/planted'
check_fail "2c: heal — agent CANNOT rewrite .git/config (lock+rename dies on sticky, #644/#651)" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check config core.fsmonitor /tmp/opk-probe'
check "2c: #703 — W1 REOPENED: agent CAN wholesale-swap .git (accepted residual, restored after)" \
    E 'sudo -u opencode -H sh -c "mv /var/www/vhosts/perm-check/.git /var/www/vhosts/perm-check/.git.old && mv /var/www/vhosts/perm-check/.git.old /var/www/vhosts/perm-check/.git"'
check_fail "2c: heal — agent CANNOT wholesale-swap a module gitdir (container sticky, #655 a C2/C6)" \
    E 'sudo -u opencode -H mv /var/www/vhosts/perm-check/.git/modules/sub /var/www/vhosts/perm-check/.git/modules/sub.old'
check "2c: git safe.directory '*' set for the opencode user (issue #17)" \
    E 'sudo -u opencode -H git config --global --get-all safe.directory 2>/dev/null | grep -qFx "*"'
check "2c: agent git can read the dev-owned repository (no dubious ownership)" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check log --oneline -1 >/dev/null 2>&1'
# --- 2c/#671: the git heal hooks — deploy, lockout, on, heal, roundtrip ---
check "2c: git-heal pieces deployed by the install (heal script + five hooks, #671)" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/git-heal/heal-index-head && test -x /usr/local/lib/opencode-permissions-kit/git-heal/hooks/post-merge && test -x /usr/local/lib/opencode-permissions-kit/git-heal/hooks/post-checkout && test -x /usr/local/lib/opencode-permissions-kit/git-heal/hooks/post-rewrite && test -x /usr/local/lib/opencode-permissions-kit/git-heal/hooks/post-index-change && test -x /usr/local/lib/opencode-permissions-kit/git-heal/hooks/post-commit'
check "2c: sudoers carries the heal grant (dev -> root -> exact script, #671)" \
    E 'sudo grep -q "^dev ALL=(root) NOPASSWD: /usr/local/lib/opencode-permissions-kit/git-heal/heal-index-head \*$" /etc/sudoers.d/opencode-permissions-kit'
check "2c: #671 — developer checkout flips index+HEAD dev-owned (lockout state)" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q -b e2e-671-flip && test "$(stat -c %U .git/index)" = "dev" && test "$(stat -c %U .git/HEAD)" = "dev"'
check_fail "2c: #671 — agent git add DIES on the dev-owned index (sticky .git)" \
    E 'sudo -u opencode -H sh -c "echo x > /var/www/vhosts/perm-check/agent-file.txt && git -C /var/www/vhosts/perm-check add agent-file.txt"'
# #678 arms ride the same pre-on window: the ORIG_HEAD lockout shape
# (dev merge flips it, agent merge dies) must exist BEFORE `on` heals.
# mkdir follows EVERY checkout — switching to a master-based branch
# prunes sub/e678 (tracked files of the other branch vanish with the
# empty dir), and the echo would die on the missing directory.
check "2c: #678 — developer merge flips ORIG_HEAD dev-owned (pre-heal lockout state)" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q -B e2e-678-a master && mkdir -p sub/e678 && echo a >sub/e678/a.txt && git add sub/e678/a.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e678a && git checkout -q -B e2e-678-b master && mkdir -p sub/e678 && echo b >sub/e678/b.txt && git add sub/e678/b.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e678b && git checkout -q e2e-678-a && git -c user.email=dev@example.com -c user.name=dev merge -q --no-ff -m e678merge e2e-678-b && test "$(stat -c %U .git/ORIG_HEAD)" = "dev" && git checkout -q e2e-678-b'
check_fail "2c: #678 — agent merge DIES on the dev-flipped .git metadata (sticky .git, pre-heal)" \
    E 'sudo -u opencode -H git -c user.email=agent@example.com -c user.name=agent -C /var/www/vhosts/perm-check merge --no-ff -m e678agent e2e-678-a'
# The dying merge leaves its worktree additions behind — clear them as
# the directory owner so the post-on arms start clean. Death-point
# note: this PRE-on state has index+ORIG_HEAD both dev-owned, and the
# in-container death fires at the index write first; with a healed
# index (the shipped #674 world) the same merge dies at ORIG_HEAD
# (rc 128, zero partial state — the #678 live incident).
E 'rm -f /var/www/vhosts/perm-check/sub/e678/a.txt'
check "2c: #671 — opk git-heal on (sudo, dev gitconfig + heal sweep)" \
    E 'sudo opk git-heal on | grep -q "git heal hooks active"'
check "2c: #671 — dev global core.hooksPath points at the kit hook dir" \
    E 'test "$(git config --global core.hooksPath)" = "/usr/local/lib/opencode-permissions-kit/git-heal/hooks"'
check "2c: #671 — the on-sweep healed the lockout (index+HEAD agent-owned again)" \
    E 'test "$(stat -c %U /var/www/vhosts/perm-check/.git/index)" = "opencode" && test "$(stat -c %U /var/www/vhosts/perm-check/.git/HEAD)" = "opencode"'
check "2c: #671 — agent git add is green again after the heal" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check add agent-file.txt'
check "2c: #671 — the post-checkout hook re-heals the NEXT dev git op" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q master && test "$(stat -c %U .git/index)" = "opencode" && test "$(stat -c %U .git/HEAD)" = "opencode"'
# #1086: the lock-held commit form. git writes index.lock, fires
# post-index-change while the lock is still held (that heal lands on
# the OLD index) and renames the lock over index at the very end —
# post-commit is the carrier after that rename. The commit is
# PATHSPEC-limited: agent-file.txt is staged from the #671 arms and
# must stay that way (the roundtrip arm below re-consumes it), and a
# pathspec commit is the same lock-held class as -a. End state: the
# index is agent-owned and the agent stages.
check "2c: #1086 — a dev pathspec commit leaves the index agent-owned (post-commit heals after the final rename)" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q -B e2e-1086 master && echo a >c1086.txt && git add c1086.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e1086a -- c1086.txt && echo b >>c1086.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e1086b -- c1086.txt && test "$(stat -c %U .git/index)" = "opencode"'
check "2c: #1086 — agent git add is green after the dev commit" \
    E 'sudo -u opencode -H sh -c "echo c >> /var/www/vhosts/perm-check/c1086.txt && git -C /var/www/vhosts/perm-check add c1086.txt"'
E 'cd /var/www/vhosts/perm-check && git reset -q HEAD -- c1086.txt && git checkout -q -- c1086.txt && git checkout -q master'
# #840 leg 3, end-to-end: the ref-dir birth net. The gitdir's defaults
# are stripped first (the documents.git incident shape — a baselined
# root would otherwise carry the net by birth inheritance; root runs
# the strip because the hook already healed operand FILES to the agent
# user, and setfacl needs ownership) — then a dev slash branch laid
# under umask 022 (the VS Code shape) is born 2755; the post-checkout
# hook fires the heal, whose ref-dir leg repairs mode + defaults (the
# measured "cannot lock ref" wall: the ref lock file lives IN the
# dir).
E 'sudo setfacl -R -b /var/www/vhosts/perm-check/.git'
check "2c: #840 — the ref-dir leg repairs a umask-022 slash-branch birth" \
    E 'cd /var/www/vhosts/perm-check && (umask 022 && git checkout -q -b e2e-840/net) && test "$(stat -c %A .git/refs/heads/e2e-840)" = "drwxrwsr-x"'
check "2c: #840 — the repaired dir carries the birth net for FUTURE births" \
    E 'getfacl -d -p /var/www/vhosts/perm-check/.git/refs/heads/e2e-840 2>/dev/null | grep -q "^group:opencode:rwx"'
# The agent side of the closure: with the dir repaired and the net
# re-armed, the agent lays its OWN slash branch (the birth inherits
# the re-armed net) and commits green. The commit is PATHSPEC-limited:
# agent-file.txt is still staged from the #671 arms upstream and must
# stay that way (their roundtrip arm re-consumes it). The dev-laid
# branch's REFLOG file (644 under the 022 strip, dev-owned — in-place
# append) stays the documented residual: the logs/** class in
# heal-index-head's header, a different lockout than the DIR lock this
# leg closes.
check "2c: #840 — the agent lays a slash branch and commits green over the repaired net" \
    E 'sudo -u opencode -H sh -c "cd /var/www/vhosts/perm-check && git checkout -q -b agent-840/net && echo z >agent-840.txt && git add agent-840.txt && git -c user.email=agent@example.com -c user.name=agent commit -qm a840 -- agent-840.txt"'
check "2c: #671 — the heal audit log recorded the hook-driven heals" \
    E 'test -s /usr/local/lib/opencode-permissions-kit/git-heal/heal.log && grep -q "gitdir=/var/www/vhosts/perm-check/.git" /usr/local/lib/opencode-permissions-kit/git-heal/heal.log'
check "2c: #671 — agent staging survives the dev flip + hook heal roundtrip" \
    E 'sudo -u opencode -H sh -c "echo y >> /var/www/vhosts/perm-check/agent-file.txt && git -C /var/www/vhosts/perm-check add agent-file.txt && git -C /var/www/vhosts/perm-check reset -q HEAD -- agent-file.txt"'
check "2c: #671 — opk git-heal status reports ON" \
    E 'sudo opk git-heal status | grep -q "git-heal: ON"'
# --- 2c/#678: the widened operand set — ORIG_HEAD closure + conflict state ---
# The sub/e678 topology keeps worktree churn inside non-sticky subdirs
# (the #682 top-level class must not colour these arms).
check "2c: #678 — the on-sweep healed ORIG_HEAD too (widened operand set)" \
    E 'test "$(stat -c %U /var/www/vhosts/perm-check/.git/ORIG_HEAD)" = "opencode"'
check "2c: #678 — agent merge is green over the healed ORIG_HEAD (live-incident closure)" \
    E 'sudo -u opencode -H git -c user.email=agent@example.com -c user.name=agent -C /var/www/vhosts/perm-check merge --no-ff -m e678agent e2e-678-a && test "$(stat -c %U /var/www/vhosts/perm-check/.git/ORIG_HEAD)" = "opencode"'
check "2c: #678 — dev conflict state heals on the resolution add (post-index-change carrier)" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q -B e2e-678-ca master && mkdir -p sub/e678 && echo A >sub/e678/c.txt && git add sub/e678/c.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e678ca && git checkout -q -B e2e-678-cb master && mkdir -p sub/e678 && echo B >sub/e678/c.txt && git add sub/e678/c.txt && git -c user.email=dev@example.com -c user.name=dev commit -qm e678cb && (git -c user.email=dev@example.com -c user.name=dev merge e2e-678-ca >merge-e678c.log 2>&1 || [ $? -eq 1 ]) && test -f .git/MERGE_HEAD && echo fixed >sub/e678/c.txt && git add sub/e678/c.txt && test "$(stat -c %U .git/MERGE_HEAD)" = "opencode" && test "$(stat -c %U .git/AUTO_MERGE)" = "opencode"'
check "2c: #678 — agent merge --abort concludes cleanly (state file really gone)" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check merge --abort && test ! -e /var/www/vhosts/perm-check/.git/MERGE_HEAD'
check "2c: #678 — the audit log records the widened-set heals" \
    E 'grep -q "healed ORIG_HEAD" /usr/local/lib/opencode-permissions-kit/git-heal/heal.log && grep -q "healed MERGE_HEAD" /usr/local/lib/opencode-permissions-kit/git-heal/heal.log'
E 'cd /var/www/vhosts/perm-check && git checkout -q master'
# Remove the fake binary: section 3 asserts no ddev shadow exists at
# /usr/local/bin/ddev (the soft-only kit ships no shim).
E 'sudo rm -f /usr/local/bin/ddev'

echo ""
echo "--- 3. Wrapper & binary ---"
check "Wrapper at /usr/local/bin/opencode" \
    E 'test -x /usr/local/bin/opencode'
check "CLI dispatcher at /usr/local/bin/opk" \
    E 'test -x /usr/local/bin/opk'
check "legacy CLI name /usr/local/bin/opencode-permissions-kit not present" \
    E '! test -e /usr/local/bin/opencode-permissions-kit'
check "Binary at /usr/local/lib/opencode-permissions-kit/bin/opencode" \
    E 'sudo test -x /usr/local/lib/opencode-permissions-kit/bin/opencode'
check "Binary owned root:opencode (not world-executable)" \
    E 'test "$(stat -c %U:%G:%a /usr/local/lib/opencode-permissions-kit/bin/opencode)" = "root:opencode:750"'
# NOTE: with the opencode usergroup as the sharing group, dev is a member and
# CAN execute the binary by absolute path (group bit r-x). That bypass is
# mitigated by the default-user deny-all config (section 6b) — documented
# behavior of the soft-only model, not a regression.
check "default user can execute the binary by absolute path (group member; deny-all config mitigates)" \
    E '/usr/local/lib/opencode-permissions-kit/bin/opencode --version'
check "opencode user can execute the binary" \
    E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode --version'

# --- 3b. Deployed-template permission evaluation (issue #391) ------------
# The real binary evaluates resources against the DEPLOYED agent config:
# opencode v2's session.permission.create HTTP route runs the full real
# pipeline (config load, v1->v2 migration, agent permission merge,
# wildcard matcher) and returns the effect — no LLM, no TUI involved.
# The unit suite (test-template-bash-rules.sh) pins the rule shapes
# against a matcher replica; this probe is the fidelity check that the
# REAL evaluator agrees with it. The ROUTE itself is verified beyond
# 2.2.6 — opencode 1.19.6 and 2.3.0 both answer it (the 6b-2 deny-all
# probe, #570) — but THIS probe's agent-template ask/allow/deny shapes
# are unverified below 2.2.6; older version pins skip it (the suite
# resolves latest).
echo ""
echo "--- 3b. Deployed-template permission evaluation (issue #391) ---"
if [ "$(printf '%s\n2.2.6\n' "$OC_VERSION" | sort -V | tail -n 1)" = "$OC_VERSION" ]; then
    docker exec -u opencode \
        -e OPK_UPDATE_CHECK=0 \
        -e OPENCODE_PASSWORD=e2e-probe-pw \
        -e OPENCODE_DISABLE_MODELS_FETCH=1 \
        "$E2E_CONTAINER" \
        sh -c 'cd /tmp && exec /usr/local/lib/opencode-permissions-kit/bin/opencode serve --port 4789 --hostname 127.0.0.1 >/tmp/e2e-serve.log 2>&1' \
        >/dev/null 2>&1 &
    E2E_SERVE_JOB=$!
    # Readiness is SEMANTIC, not just "port answers": the HTTP listener
    # comes up ~1s before the agent registry finishes mounting the config
    # rules (measured on 2.2.6: asks in that window return allow — a
    # pre-config posture; the mechanism is not traced, and the defense
    # below deliberately does not depend on it). Poll until a NEUTRAL
    # warmup resource evaluates "ask" — the template's "*": "ask"
    # catch-all being live in evaluation proves the registry settled,
    # without pre-asserting any deny shape the checks below own.
    _probe_up=""
    for _ in $(seq 1 30); do
        _eff="$(E 'SID=$(curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{}" http://127.0.0.1:4789/api/session 2>/dev/null | grep -o "\"id\":\"[^\"]*\"" | head -1 | cut -d\" -f4); if [ -n "$SID" ]; then printf "%s" "$SID" > /tmp/e2e-probe-sid; curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"echo x > /tmp/e2e-warmup\"]}" "http://127.0.0.1:4789/api/session/$SID/permission" 2>/dev/null | grep -o "\"effect\":\"[a-z]*\""; fi' || true)"
        if [ "$_eff" = '"effect":"ask"' ]; then
            _probe_up=1
            break
        fi
        sleep 1
    done
    if [ -z "$_probe_up" ]; then
        echo "  ${RED}WARN${NC}  opencode serve did not settle within 30s — probes will fail"
    fi
    check "probe: session created on the real server" \
        E 'test -s /tmp/e2e-probe-sid'
    check "probe: spaced disk redirect denied (echo x > /dev/sda)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"echo x > /dev/sda\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"deny\""'
    check "probe: glued NVMe redirect denied (echo x >/dev/nvme0n1)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"echo x >/dev/nvme0n1\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"deny\""'
    check "probe: sudo dd to eMMC denied (sudo dd if=/dev/zero of=/dev/mmcblk0)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"sudo dd if=/dev/zero of=/dev/mmcblk0\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"deny\""'
    check "probe: /etc redirect denied (echo x > /etc/passwd)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"echo x > /etc/passwd\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"deny\""'
    check "probe: flag write path denied (git diff --output=/etc/passwd, #436 a S1)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"git diff HEAD --output=/etc/passwd\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"deny\""'
    check "probe: /dev/null sink stays ask, not denied (echo x > /dev/null)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"echo x > /dev/null\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"ask\""'
    check "probe: allowlisted command evaluates allow (ls -la)" \
        E 'curl -sf -u opencode:e2e-probe-pw -X POST -H "content-type: application/json" -d "{\"action\":\"shell\",\"resources\":[\"ls -la\"]}" "http://127.0.0.1:4789/api/session/$(cat /tmp/e2e-probe-sid)/permission" | grep -q "\"effect\":\"allow\""'
    # Teardown: killing the docker-exec client ends the exec session (the
    # container removal at suite end would reap any survivor anyway —
    # pgrep/pkill are in the image via transitive procps, but the kill
    # stays the primary reaper; corrected 2026-11-22, #733 a B1: the old
    # "image ships no procps" claim was stale and misled a review).
    kill "$E2E_SERVE_JOB" 2>/dev/null || true
else
    # Counted through skip() (issue #480 F35): visible in the tally and
    # to the E2E_STRICT lever — an uncounted echo was invisible to both.
    skip "3b permission-route probes: opencode $OC_VERSION < 2.2.6 (agent-template probe shapes unverified there)"
fi

check "Wrapper is first in PATH" \
    E 'test "$(which opencode)" = "/usr/local/bin/opencode"'
check "Uninstall script deployed" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/management/uninstall.sh'
check "config.sh deployed" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/management/config.sh'
check "update.sh deployed" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/management/update.sh'
check "status.sh deployed" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/management/status.sh'
check "install.conf written" \
    E 'test -f /etc/opencode-permissions-kit/install.conf'
check "install.conf records CONTAINER_BACKEND=podman-rootless" \
    E 'grep -q "^CONTAINER_BACKEND=podman-rootless" /etc/opencode-permissions-kit/install.conf'
check "install.conf records OPENCODE_GROUP=opencode" \
    E 'grep -q "^OPENCODE_GROUP=opencode" /etc/opencode-permissions-kit/install.conf'
check "install.conf stamps the opencode major (issue #80)" \
    E 'grep -qE "^OPENCODE_MAJOR=[12]$" /etc/opencode-permissions-kit/install.conf'

# TUI mode display registration is major-keyed (issue #80): 2.x registers
# the kit-mode-2x.tsx port as a discovered plugin dir
# (~/.config/opencode/plugins/<name>/tui.tsx symlinked into LIBDIR — file
# paths in cli.json are skipped by the TUI), 1.x keeps the tui.json flow
# and must NOT create kit plugin dirs.
case "$OC_VERSION" in
    2.*)
        check "2x: opencode user plugin dir symlinks kit-mode-2x.tsx" \
            E 'test "$(sudo readlink /home/opencode/.config/opencode/plugins/opencode-permissions-kit/tui.tsx)" = "/usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx"'
        check "2x: default user plugin dir symlinks kit-mode-2x.tsx" \
            E 'test "$(readlink /home/dev/.config/opencode/plugins/opencode-permissions-kit/tui.tsx)" = "/usr/local/lib/opencode-permissions-kit/tui/kit-mode-2x.tsx"'
        check "2x: plugin symlink target readable (loads)" \
            E 'sudo test -r /home/opencode/.config/opencode/plugins/opencode-permissions-kit/tui.tsx'
        check "2x: no inert kit path entries in cli.json" \
            E '! sudo grep -q "opencode-permissions-kit/tui/kit-mode" /home/opencode/.config/opencode/cli.json 2>/dev/null'
        ;;
    *)
        check "1x: no kit plugin dir on 1.x (tui.json flow only)" \
            E '! test -e /home/opencode/.config/opencode/plugins/opencode-permissions-kit'
        ;;
esac
check_fail "no ddev shim in the library (soft-only kit)" \
    E 'test -e /usr/local/lib/opencode-permissions-kit/bin/ddev'
check_fail "no hooks directory in the library" \
    E 'test -d /usr/local/lib/opencode-permissions-kit/hooks'
check_fail "no protect-projects.sh in the library" \
    E 'test -e /usr/local/lib/opencode-permissions-kit/protect-projects.sh'
check_fail "no ddev shim shadowed at /usr/local/bin/ddev" \
    E 'test -e /usr/local/bin/ddev'
check_fail "no (opencode:docker) RunAs grant in sudoers" \
    E 'sudo grep -q "opencode:docker" /etc/sudoers.d/opencode-permissions-kit'
check "sudoers keeps the base (opencode) RunAs" \
    E 'sudo grep -q "(opencode) NOPASSWD" /etc/sudoers.d/opencode-permissions-kit'
check "sudoers has the socket-check rule" \
    E 'sudo grep -q "bin/socket-check \\*" /etc/sudoers.d/opencode-permissions-kit'
check "status.sh reports the dedicated-user mode" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "dedicated user"'

echo ""
echo "--- 4. User & group ---"
check "User opencode exists" \
    E 'id opencode'
check "opencode primary group is the opencode usergroup" \
    E 'test "$(id -gn opencode)" = "opencode"'
check "developer dev is in the opencode group" \
    E 'id dev | grep -q opencode'
check "opencode ddev home provisioned" \
    E 'sudo test -d /home/opencode/.ddev'

echo ""
echo "--- 4b. ddev always runs as the opencode user (helper + function) ---"
# The developer's `ddev` is a shell function that execs the kit's sudoers
# helper, which re-sets the opencode environment and runs the REAL ddev —
# so the terminal and the agent share one ddev home / one rootless daemon.
check "4b: ddev-as-opencode helper deployed (mode 755)" \
    E 'sudo test -x /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode'
check "4b: ddev() function file deployed" \
    E 'sudo test -f /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh'
check "4b: ddev() function hooked into the developer .bashrc" \
    E 'grep -q "opencode-permissions-kit/sh/ddev-terminal.sh" /home/dev/.bashrc'
check "4b: sudoers grants the ddev-as-opencode helper" \
    E 'sudo grep -q "bin/ddev-as-opencode" /etc/sudoers.d/opencode-permissions-kit'
check_fail "4b: helper refuses a NON-opencode caller (exit 1)" \
    E 'sudo -u dev /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --version >/dev/null 2>&1'
check "4b: helper prints 'must run as' for a non-opencode caller" \
    E 'sudo -u dev /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --version 2>&1 | grep -q "must run as"'
# The e2e container has no real ddev installed: as the opencode user the
# helper must exit 127 with a clean hint (never a traceback, never a shim).
check "4b: helper as opencode without ddev exits 127 with a hint" \
    E 'sudo -u opencode sh -c "/usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --version >/dev/null 2>/tmp/ddo.out; rc=\$?; test \$rc -eq 127 && grep -q \"ddev is not installed\" /tmp/ddo.out"'
# Issue #18: vendor scripts (e.g. TYPO3 vendor/bin/runTests.sh) call ddev
# in a CHILD bash shell — behind a #!/bin/sh (dash) wrapper that execs the
# bash target. The hook must export the function AND set BASH_ENV (dash
# strips BASH_FUNC_* entries, only the BASH_ENV variable survives), so the
# target resolves ddev to the function (runs as opencode) instead of the
# real binary (would run as the developer). The hook file is sourced
# directly (Ubuntu's .bashrc returns early for non-interactive shells; the
# .bashrc wiring itself is asserted by the static check above).
E 'printf "#!/usr/bin/env sh\nexec /tmp/rt-target.sh \"\$@\"\n" > /tmp/rt-wrap.sh && printf "#!/usr/bin/env bash\ncommand -v ddev\n" > /tmp/rt-target.sh && chmod 755 /tmp/rt-wrap.sh /tmp/rt-target.sh'
check "4b: ddev() exported to child bash scripts (issue #18)" \
    E 'sudo -u dev -H bash -c "source /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; bash -c \"type -t ddev\"" 2>/dev/null | grep -q function'
check "4b: ddev() survives the vendor #!/bin/sh wrapper chain into the bash target (issue #18)" \
    E 'sudo -u dev -H bash -c "source /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; /tmp/rt-wrap.sh -s phpstan" 2>/dev/null | grep -qx ddev'
# Issue #20: `ddev launch` must run as the DEVELOPER — opening the browser
# needs WSL interop (explorer.exe / xdg-open -> wslview), which the opencode
# user deliberately has not. Fake id reports a non-opencode uid; the fake
# ddev proves launch runs it directly as the developer, while `start` still
# routes through the sudoers helper (as opencode — no ddev in the container,
# so the helper exits 127 with its hint).
E 'mkdir -p /tmp/opk-fakebin && printf "#!/bin/sh\ncase \"\$*\" in \"-u\") echo 4242;; \"-u opencode\") echo 9999;; *) echo 0;; esac\n" > /tmp/opk-fakebin/id && printf "#!/bin/sh\necho \"REAL_DDEV_RAN:\$*\"\n" > /tmp/opk-fakebin/ddev && chmod 755 /tmp/opk-fakebin/id /tmp/opk-fakebin/ddev'
check "4b: ddev start still routes through the sudoers helper as opencode" \
    E 'sudo -u dev -H env PATH=/tmp/opk-fakebin:/usr/bin:/bin sh -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev start" 2>&1 | grep -q "ddev is not installed"'
# Issue #20 full chain: the browser-command arm reads the URL from
# `ddev describe -j` AS OPENCODE via the sudoers helper (upstream
# guidance, ddev/ddev#8771 — describe carries the URLs even for a
# stopped project) and only the browser open runs as the developer.
# The fake ddev implements the describe contract, records every caller
# into /tmp/fake-ddev-calls, and models the launch-script behavior of
# starting a stopped project (state file flips stopped -> running).
# No explorer.exe/xdg-open in the container, so the arm prints the URL.
E 'printf "#!/bin/sh\nid -un >> /tmp/fake-ddev-calls\ncase \"\$1\" in\n    start)\n        touch /tmp/fake-ddev-running\n        echo FAKE_DDEV_START_RAN\n        ;;\n    describe)\n        if [ -f /tmp/fake-ddev-running ]; then s=running; else s=stopped; fi\n        printf \"{\\\"raw\\\":{\\\"status\\\":\\\"%%s\\\",\\\"primary_url\\\":\\\"https://fake-project.ddev.site\\\",\\\"mailpit_https_url\\\":\\\"https://fake-project.ddev.site:8026\\\",\\\"xhgui_status\\\":\\\"disabled\\\",\\\"services\\\":{\\\"phpmyadmin\\\":{\\\"https_url\\\":\\\"https://pma-fake-project.ddev.site\\\"}}},\\\"level\\\":\\\"info\\\",\\\"msg\\\":\\\"fake\\\"}\n\" \"\$s\"\n        ;;\n    *)\n        echo \"FAKE_DDEV_RAN:\$*\"\n        ;;\nesac\nexit 0\n" | sudo tee /usr/local/bin/ddev >/dev/null && sudo chmod 755 /usr/local/bin/ddev && rm -f /tmp/fake-ddev-running /tmp/fake-ddev-calls'
check "4b: ddev launch starts a stopped project first (launch-script parity)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev launch /typo3" 2>&1 | grep -q FAKE_DDEV_START_RAN'
check "4b: ddev launch computes the URL as opencode and hands it to the developer (issue #20)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev launch /typo3" 2>/dev/null | grep -qx "https://fake-project.ddev.site/typo3"'
check "4b: describe/start invocations ran as opencode" \
    E 'grep -qx opencode /tmp/fake-ddev-calls'
check_fail "4b: no ddev invocation ran as the developer" \
    E 'grep -qx dev /tmp/fake-ddev-calls'
# Direct-start parity: the arm's internal `ddev start` must print the
# same hosts-file hint a direct `ddev start` prints. A planted (empty)
# /mnt/c Windows hosts file + a custom-tld project fixture make
# _opk_hosts_hint fire; the stopped state file forces the internal start.
E 'sudo mkdir -p /mnt/c/Windows/System32/drivers/etc && sudo touch /mnt/c/Windows/System32/drivers/etc/hosts && mkdir -p /tmp/opk-hint-proj/.ddev && printf "name: hint-proj\nproject_tld: local\n" > /tmp/opk-hint-proj/.ddev/config.yaml && sudo rm -f /tmp/fake-ddev-running'
E 'sudo -u dev -H bash -c "cd /tmp/opk-hint-proj && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev launch" > /tmp/opk-hint-out 2>&1'
check "4b: the internal start prints the hosts-file hint (direct-start parity)" \
    E 'grep -q "hint: these hostnames are missing" /tmp/opk-hint-out'
check "4b: the hint offers the ready-made opk ddev-hosts-add command" \
    E 'grep -q "opk ddev-hosts-add hint-proj.local" /tmp/opk-hint-out'
E 'sudo rm -rf /mnt/c /tmp/opk-hint-proj /tmp/opk-hint-out'
check "4b: ddev mailpit routes through the browser arm (issue #20 follow-up)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev mailpit" 2>/dev/null | grep -qx "https://fake-project.ddev.site:8026"'
check "4b: ddev phpmyadmin opens the describe service URL (issue #20 follow-up)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev phpmyadmin" 2>/dev/null | grep -qx "https://pma-fake-project.ddev.site"'
check "4b: xhgui without a describe URL plain-runs as opencode (own output)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev xhgui" 2>/dev/null | grep -qx "FAKE_DDEV_RAN:xhgui"'
check_fail "4b: the launch arm never executes ddev launch itself (URL from describe)" \
    E 'sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev launch" 2>&1 | grep -q FAKE_DDEV_RAN'
check "4b: stdout carries exactly the clean URL line (running project, no start output)" \
    E 'test "$(sudo -u dev -H bash -c ". /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev launch" 2>/dev/null | wc -l)" = 1'
E 'sudo rm -f /usr/local/bin/ddev /tmp/fake-ddev-running /tmp/fake-ddev-calls'

echo ""
echo "--- 4b-2. fresh login shells resolve the rc-installed hooks (issue #693) ---"
# The test-fidelity rule's demanded artifact (agent/test-fidelity.md
# checklist, issue #693): the LOGIN chain was never exercised —
# run-ddev.sh DD5 already drives the rc-loaded function through a real
# interactive (non-login) shell; the wiring here was otherwise asserted
# by static greps and by sourcing the hook file directly — Ubuntu's
# .bashrc returns early for non-interactive shells, so those checks
# admitted a broken assembly no real shell executes. These checks spawn
# REAL login/interactive shells as the developer and assert the rc
# assembly as a whole (install-core writes the hook into
# .bashrc/.zshrc/.profile alike, so the .profile -> .bashrc hand-off is
# not individually observable here): the ddev() hook resolves in the
# login shell, BASH_ENV carries it into non-interactive children past a
# dash wrapper — the issue #18 transport class end to end — and the
# umask profile applies under login. Deliberately AFTER the fake-ddev
# teardown above: with no ddev
# binary anywhere in PATH, `type -t ddev` can only resolve to the
# FUNCTION the rc hook defines. shell-warn stays scoped to 6c: its
# observable is the banner, already driven there by a real interactive
# start — a login shell adds no second observable for it.
check "4b-2: sudo -i login shell resolves ddev as the function (no binary)" \
    E 'sudo -iu dev bash -lic "type -t ddev" 2>/dev/null | grep -qx function'
# The su variant needs sudo's root seat first (E exec's as dev; su from
# dev asks for a password) — sudo su - dev then buys a REAL PAM login
# session, the vendor-chain shape: profile assembly without sudo -i's
# environment simulation.
check "4b-2: su login shell (non-bash parent, vendor chain shape) resolves the function" \
    E 'sudo su - dev -c "bash -lic \"type -t ddev\"" 2>/dev/null | grep -qx function'
# A plain non-interactive child would inherit the exported function
# itself (BASH_FUNC_* travels the bash environment), so a bare
# `bash -c "type -t ddev"` cannot observe WHICH transport delivered
# the hook. The #!/bin/sh wrapper strips the BASH_FUNC_* entries (dash
# drops the %-named variables from its export table; same shape as
# 4b's rt-wrap above) — only BASH_ENV can carry the hook into the bash
# target, so this check reddens if the hook's BASH_ENV arm breaks
# while export -f survives (#732 a A1, probe-verified).
E 'printf "#!/usr/bin/env sh\nexec bash -c \"type -t ddev\"\n" > /tmp/rt4b2.sh && chmod 755 /tmp/rt4b2.sh'
check "4b-2: BASH_ENV carries the hook into non-interactive children under login (#18)" \
    E 'sudo -iu dev bash -lic "/tmp/rt4b2.sh" 2>/dev/null | grep -qx function'
check "4b-2: login shell applies the kit umask profile (0002)" \
    E 'sudo -iu dev bash -lic "umask" 2>/dev/null | grep -qx 0002'

echo ""
echo "--- 4c. .ddev handover to the opencode user (ddev-working) ---"
# A pre-existing dev-owned .ddev breaks `ddev start` as opencode with
# "chmod .ddev/.webimageBuild: operation not permitted". config.sh refresh
# (the group-baseline refresh) must hand .ddev AND the typo3 settings dirs
# over to opencode (ddev chmods them unconditionally, owner-only).
E 'mkdir -p /var/www/vhosts/test-project/.ddev /var/www/vhosts/test-project/config/system && touch /var/www/vhosts/test-project/.ddev/.webimageBuild && printf "type: typo3\n" > /var/www/vhosts/test-project/.ddev/config.yaml && echo "db_default" > /var/www/vhosts/test-project/config/system/settings.php'
check "4c: planted .ddev is dev-owned before the handover" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/.ddev)" = "dev"'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes refresh' &&
    echo "  ${GREEN}OK${NC}  config.sh refresh completed"
check "4c: .ddev handed over to opencode" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/.ddev)" = "opencode"'
check "4c: .ddev in the opencode usergroup" \
    E 'test "$(stat -c %G /var/www/vhosts/test-project/.ddev)" = "opencode"'
check "4c: .ddev contents group-writable (agent-created files)" \
    E 'test "$(stat -c %a /var/www/vhosts/test-project/.ddev/config.yaml)" = "664"'
check "4c: typo3 settings dir handed over to opencode" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/config/system)" = "opencode"'
check "4c: typo3 settings.php group-writable" \
    E 'test "$(stat -c %a /var/www/vhosts/test-project/config/system/settings.php)" = "664"'
# Project-root handover (TYPO3 bootstrap): no vendor marker => ddev's
# settings-path fallback targets the APP ROOT and its chmod needs
# ownership. Root inode (not contents) => opencode, mode 2755: Perm==0755
# makes ddev's util.Chmod a structural no-op.
check "4c: undetected typo3 project root owned by opencode (bootstrap)" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project)" = "opencode"'
check "4c: undetected typo3 project root is 2755 (Perm==0755, ddev chmod no-op)" \
    E 'test "$(stat -c %a /var/www/vhosts/test-project)" = "2755"'
check "4c: project-root handover is inode-only (contents not chowned to opencode)" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/index.php)" != "opencode"'
# Detected project (vendor marker present): ddev targets config/system,
# never the root — it must stay dev-owned with g+w (2775).
E 'sudo mkdir -p /var/www/vhosts/detected-project/.ddev /var/www/vhosts/detected-project/vendor/typo3/cms-core/Classes/Information /var/www/vhosts/detected-project/config/system && sudo chown -R dev:dev /var/www/vhosts/detected-project && printf "type: typo3\n" | sudo tee /var/www/vhosts/detected-project/.ddev/config.yaml >/dev/null && sudo touch /var/www/vhosts/detected-project/vendor/typo3/cms-core/Classes/Information/Typo3Version.php'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes refresh'
check "4c: detected typo3 project root handed BACK to dev (2775)" \
    E 'test "$(stat -c %U /var/www/vhosts/detected-project)" = "dev" && test "$(stat -c %a /var/www/vhosts/detected-project)" = "2775"'
check "4c: detected typo3 settings dir still handed over to opencode" \
    E 'test "$(stat -c %U /var/www/vhosts/detected-project/config/system)" = "opencode"'

# --- 4c/#703: migration — a legacy #655-era sticky (root + ancestors)
# is stripped by the next baseline run (installed bases carry the
# bits; opk update alone never re-runs the heal, #696 — refresh does).
E 'sudo chmod +t /var/www/vhosts /var/www/vhosts/perm-check'
check "4c/#703: legacy root+ancestor sticky planted (migration fixture)" \
    E 'test -k /var/www/vhosts && test -k /var/www/vhosts/perm-check'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes refresh'
check "4c/#703: refresh strips the legacy sticky from the scan root" \
    E '! test -k /var/www/vhosts'
check "4c/#703: refresh strips the legacy sticky from the .git parent (ancestor walk)" \
    E '! test -k /var/www/vhosts/perm-check'
check "4c/#703: the .git heal itself is unchanged (.git keeps sticky + pins)" \
    E 'test -k /var/www/vhosts/perm-check/.git && test "$(stat -c %U:%G:%a /var/www/vhosts/perm-check/.git/config)" = "dev:opencode:644"'

echo ""
echo "--- 4c-2. ddev() reshare: .ddev stays dev-writable (issue #94, widened in #279) ---"
# ddev hardcodes explicit 0755/0644 modes, which cap the inherited ACL mask
# to r-x: content ddev creates as opencode keeps the developer (sharing
# group) out — `git pull` delivering teammate .ddev/ files fails with
# "permission denied" (reproduced live on a kit machine). Issue #279
# widened the shape: through ddev 1.25.5, ddev re-chmodded
# .ddev/commands/** on EVERY in-project invocation, so the ddev()
# function must heal after every command, not just the tree-creating
# four — a describe right after a start otherwise re-broke the tree the
# start's heal had just fixed (ddev 1.25.6 keeps group-write on command
# files; the heal stays as cheap defense).
# Fixture: a project whose .ddev was created by "ddev" (= opencode) with
# restrictive modes; a planted fake ddev answers the config call.
E 'sudo mkdir -p /var/www/vhosts/git94/.ddev/commands/web /var/www/vhosts/git94/.ddev/db_snapshots && sudo chown dev:dev /var/www/vhosts/git94 && sudo chown -R opencode:opencode /var/www/vhosts/git94/.ddev'
E 'sudo -u opencode sh -c "chmod 755 /var/www/vhosts/git94/.ddev /var/www/vhosts/git94/.ddev/commands /var/www/vhosts/git94/.ddev/commands/web /var/www/vhosts/git94/.ddev/db_snapshots"'
E 'printf "name: git94\ntype: php\n" | sudo -u opencode tee /var/www/vhosts/git94/.ddev/config.yaml >/dev/null && sudo -u opencode chmod 644 /var/www/vhosts/git94/.ddev/config.yaml'
E 'printf "#!/bin/sh\ncase \"\$1\" in config) echo FAKE_DDEV_CONFIG;; *) echo \"FAKE_DDEV_RAN:\$*\";; esac\n" | sudo tee /usr/local/bin/ddev >/dev/null && sudo chmod 755 /usr/local/bin/ddev'
check "4c-2: fixture reproduces the bug — ddev-created tree is NOT dev-writable" \
    E '! sudo -u dev test -w /var/www/vhosts/git94/.ddev/commands/web'
E 'sudo -u dev -H bash -c "cd /var/www/vhosts/git94 && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev config --project-name=git94" >/dev/null 2>&1 || true'
check "4c-2: ddev() heals .ddev group-write after config (issue #94)" \
    E 'sudo -u dev test -w /var/www/vhosts/git94/.ddev/commands/web'
check "4c-2: heal lifts files too — git can rewrite .ddev/config.yaml" \
    E 'sudo -u dev test -w /var/www/vhosts/git94/.ddev/config.yaml'
check "4c-2: db_snapshots stays pruned from the heal" \
    E '! sudo -u dev test -w /var/www/vhosts/git94/.ddev/db_snapshots'
check "4c-2: the teammate-file git pull delivers lands for the developer" \
    E 'sudo -u dev sh -c "printf \"#!/bin/sh\\n\" > /var/www/vhosts/git94/.ddev/commands/web/arrived-command" && test -f /var/www/vhosts/git94/.ddev/commands/web/arrived-command'
# issue #279: the heal must follow EVERY command — re-cap the tree and run
# a NON-tree command (describe) through the hook: the tail heal must
# restore group-write (the pre-#279 hook healed config/get/start/restart
# only; real ddev's describe re-capped the command files through 1.25.5 —
# ddev 1.25.6 keeps group-write, so the suite plants the re-cap itself,
# the same hand-planted-gap shape run-ddev.sh DD13 uses on fixed ddev:
# here chmod 755 on the commands/web DIR, there chmod g-w on a FILE).
E 'sudo -u opencode chmod 755 /var/www/vhosts/git94/.ddev/commands/web'
check "4c-2: fixture re-capped — tree is NOT dev-writable again (the re-break shape)" \
    E '! sudo -u dev test -w /var/www/vhosts/git94/.ddev/commands/web'
E 'sudo -u dev -H bash -c "cd /var/www/vhosts/git94 && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev describe" >/dev/null 2>&1 || true'
check "4c-2: ddev() heals after EVERY command — describe too (issue #279)" \
    E 'sudo -u dev test -w /var/www/vhosts/git94/.ddev/commands/web'
# No project in the cwd (ddev config global from $HOME): the heal must be
# a silent no-op, not an error.
E 'sudo -u dev -H bash -c "cd /home/dev && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev config global --no-bind-mounts" >/dev/null 2>&1' &&
    echo "  ${GREEN}OK${NC}  heal is a silent no-op without a project in the cwd"
E 'sudo rm -rf /var/www/vhosts/git94 /usr/local/bin/ddev'

echo ""
echo "--- 4d. fresh clone: hook hint + config.sh handover (local-test issue) ---"
# Scenario from the productive WSL test: git clone a typo3 project AFTER
# the last handover scan -> `ddev start` fails with EPERM (ddev chmods the
# undetected project root; owner-only). The ddev() hook must print the
# ready-made fix BEFORE the run, and `config.sh handover <project>` (light,
# no group baseline) must repair ownership without a full refresh.
E 'sudo mkdir -p /var/www/vhosts/fresh-clone/.ddev && sudo chown -R dev:dev /var/www/vhosts/fresh-clone && printf "type: typo3\n" > /var/www/vhosts/fresh-clone/.ddev/config.yaml && chmod 2775 /var/www/vhosts/fresh-clone'
check "4d: fresh clone root is dev-owned before the handover" \
    E 'test "$(stat -c %U /var/www/vhosts/fresh-clone)" = "dev"'
check "4d: ddev() hook prints the bootstrap hint naming the handover command" \
    E 'sudo -u dev -H sh -c "cd /var/www/vhosts/fresh-clone && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev start" 2>&1 | grep -q "sudo opk config handover \"<project-path>\""'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/fresh-clone' &&
    echo "  ${GREEN}OK${NC}  config.sh handover completed"
check "4d: handover gives the bootstrap root to opencode (2755, chmod no-op)" \
    E 'test "$(stat -c %U /var/www/vhosts/fresh-clone)" = "opencode" && test "$(stat -c %a /var/www/vhosts/fresh-clone)" = "2755"'
check "4d: .ddev handed over too" \
    E 'test "$(stat -c %U /var/www/vhosts/fresh-clone/.ddev)" = "opencode"'
check_fail "4d: hook stays silent once the root is handed over" \
    E 'sudo -u dev -H sh -c "cd /var/www/vhosts/fresh-clone && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev start" 2>&1 | grep -q "hint: fresh typo3 clone"'
# vendor pruning (issue #21 pattern): a .ddev shipped inside a vendor
# package is a test fixture, not a project — never handed over.
E 'sudo mkdir -p /var/www/vhosts/fresh-clone/vendor/some/pkg/.ddev && sudo chown -R dev:dev /var/www/vhosts/fresh-clone/vendor'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/fresh-clone'
check "4d: .ddev inside vendor/ is NOT handed over (issue #21 pattern)" \
    E 'test "$(stat -c %U /var/www/vhosts/fresh-clone/vendor/some/pkg/.ddev)" = "dev"'
# testdata pruning (issue #29): a checkout of ddev's own repository ships
# .ddev dirs under cmd/pkg testdata — fixtures, not projects.
E 'sudo mkdir -p /var/www/vhosts/fresh-clone/pkg/ddevapp/testdata/TestHooksMerge/proj/.ddev && sudo chown -R dev:dev /var/www/vhosts/fresh-clone/pkg'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/fresh-clone'
check "4d: .ddev inside testdata/ is NOT handed over (issue #29)" \
    E 'test "$(stat -c %U /var/www/vhosts/fresh-clone/pkg/ddevapp/testdata/TestHooksMerge/proj/.ddev)" = "dev"'

echo ""
echo "--- 4e. dev-owned mode (disable_settings_management, design plan) ---"
# Installed with --ddev-settings ddev (handover model) so far. Toggle the
# dev-owned mode on: the scan must write disable_settings_management:
# true into a project's .ddev/config.yaml and keep settings dirs + root
# developer-owned — ddev then never chmods outside .ddev/ (early return
# in its CreateSettingsFile), git checkout stays free even on a fresh
# typo3 clone.
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes ddev-settings on'
check "4e: install.conf carries the mode stamp" \
    E 'grep -q "^DDEV_DEV_OWNED=true$" /etc/opencode-permissions-kit/install.conf'
E 'sudo mkdir -p /var/www/vhosts/devowned-proj/.ddev /var/www/vhosts/devowned-proj/config/system && sudo chown -R dev:dev /var/www/vhosts/devowned-proj && printf "type: typo3\n" > /var/www/vhosts/devowned-proj/.ddev/config.yaml && chmod 2775 /var/www/vhosts/devowned-proj'
check "4e: fresh clone root is dev-owned before the scan" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-proj)" = "dev"'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/devowned-proj' &&
    echo "  ${GREEN}OK${NC}  config.sh handover (dev-owned) completed"
check "4e: scan wrote disable_settings_management into .ddev/config.yaml" \
    E 'grep -qx "disable_settings_management: true" /var/www/vhosts/devowned-proj/.ddev/config.yaml'
check "4e: flag inserted below type: with blank separation (issue #28)" \
    E 'test -z "$(sed -n 2p /var/www/vhosts/devowned-proj/.ddev/config.yaml)" && test "$(sed -n 5p /var/www/vhosts/devowned-proj/.ddev/config.yaml)" = "disable_settings_management: true"'
check "4e: undetected typo3 root STAYS dev-owned (no bootstrap handover)" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-proj)" = "dev" && test "$(stat -c %a /var/www/vhosts/devowned-proj)" = "2775"'
check "4e: settings dir stays dev-owned" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-proj/config/system)" = "dev"'
check "4e: .ddev still handed over to opencode" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-proj/.ddev)" = "opencode"'
check "4e: developer can replace top-level files (git checkout simulation)" \
    E 'sudo -u dev touch /var/www/vhosts/devowned-proj/AGENTS.md && sudo -u dev rm /var/www/vhosts/devowned-proj/AGENTS.md'
# migration: a project that went through the handover model (opencode-owned
# root 2755) gets everything back once flagged
E 'sudo mkdir -p /var/www/vhosts/devowned-mig/.ddev && sudo chown -R dev:dev /var/www/vhosts/devowned-mig && printf "type: typo3\n" > /var/www/vhosts/devowned-mig/.ddev/config.yaml && sudo chown opencode:opencode /var/www/vhosts/devowned-mig && sudo chmod 2755 /var/www/vhosts/devowned-mig'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/devowned-mig'
check "4e: previously handed-over root migrates back to dev (2775)" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-mig)" = "dev" && test "$(stat -c %a /var/www/vhosts/devowned-mig)" = "2775"'
# 4f (#568 a D6): the opencode-uid flag write on a dev-owned clone —
# the atomic swap runs in the agent-group-writable .ddev, and the
# dev-owned config.yaml flips to opencode ownership (the agent uid
# cannot chown it back): the flip is DISCLOSED, group write stays.
E 'sudo mkdir -p /var/www/vhosts/devowned-uidflag/.ddev && sudo chown -R dev:dev /var/www/vhosts/devowned-uidflag && printf "type: typo3\n" > /var/www/vhosts/devowned-uidflag/.ddev/config.yaml && sudo chgrp opencode /var/www/vhosts/devowned-uidflag/.ddev && sudo chmod 2775 /var/www/vhosts/devowned-uidflag/.ddev'
check "4f: opencode-uid flag write discloses the ownership flip (#568 a D6)" \
    E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/ddev-as-opencode --opk-devowned-flag /var/www/vhosts/devowned-uidflag 2>&1 | grep -q "ownership changed to the running user"'
check "4f: flag written despite the flip (best-effort contract)" \
    E 'grep -qx "disable_settings_management: true" /var/www/vhosts/devowned-uidflag/.ddev/config.yaml'
check "4f: flipped config.yaml is opencode-owned, group write stays" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-uidflag/.ddev/config.yaml)" = "opencode" && test "$(stat -c %a /var/www/vhosts/devowned-uidflag/.ddev/config.yaml)" = "664"'
check "4f: no stranded config.yaml.opk.* temp (#568 a D6)" \
    E 'test -z "$(find /var/www/vhosts/devowned-uidflag/.ddev -name "config.yaml.opk.*" -print -quit)"'
# hook hint on an unflagged fresh clone mentions the dev-owned effect
E 'sudo mkdir -p /var/www/vhosts/devowned-hint/.ddev && sudo chown -R dev:dev /var/www/vhosts/devowned-hint && printf "type: typo3\n" > /var/www/vhosts/devowned-hint/.ddev/config.yaml && chmod 2775 /var/www/vhosts/devowned-hint'
check "4e: hook hint mentions disable_settings_management (dev-owned note)" \
    E 'sudo -u dev -H sh -c "cd /var/www/vhosts/devowned-hint && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev start" 2>&1 | grep -q "disable_settings_management:"'
# once flagged, the hook must stay silent (the EPERM can no longer occur)
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/devowned-hint'
check "4e: hook hint silent once the project is flagged (dev-owned)" \
    E '! sudo -u dev -H sh -c "cd /var/www/vhosts/devowned-hint && . /usr/local/lib/opencode-permissions-kit/sh/ddev-terminal.sh; ddev start" 2>&1 | grep -q "hint: fresh typo3 clone"'
# testdata pruning in dev-owned mode (issue #29): fixture .ddev configs
# (e.g. a checkout of ddev's own repository) must stay untouched — no
# flag write, no chown, no git-status pollution in the checkout.
E 'sudo mkdir -p /var/www/vhosts/devowned-skip/pkg/ddevapp/testdata/TestWriteConfig/proj/.ddev && sudo chown -R dev:dev /var/www/vhosts/devowned-skip && printf "name: p\ntype: php\n" > /var/www/vhosts/devowned-skip/pkg/ddevapp/testdata/TestWriteConfig/proj/.ddev/config.yaml'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes handover /var/www/vhosts/devowned-skip'
check "4e: scan skips .ddev inside testdata/ (issue #29, no flag write)" \
    E '! grep -q "^disable_settings_management:" /var/www/vhosts/devowned-skip/pkg/ddevapp/testdata/TestWriteConfig/proj/.ddev/config.yaml'
check "4e: scan skips .ddev inside testdata/ (issue #29, no chown)" \
    E 'test "$(stat -c %U /var/www/vhosts/devowned-skip/pkg/ddevapp/testdata/TestWriteConfig/proj/.ddev)" = "dev"'
# back to the handover model for the remaining sections
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes ddev-settings off'

echo ""
echo "--- 5. Soft-only file access (the ddev-working goal) ---"
# No hard ACL denies: the opencode user (and ddev, and its containers) can
# READ every project file. Protection is opencode's own soft permission layer.
check ".env readable by opencode (soft-only model)" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/.env'
check "settings.php readable (ddev boots)" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/settings.php'
check "auth.json readable" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/auth.json'
check "README.md readable" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/README.md'
check "index.php readable" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/index.php'
check_fail "no u:opencode ACL deny on .env" \
    E 'sudo getfacl -p /var/www/vhosts/test-project/.env 2>/dev/null | grep -q "user:opencode:---"'

echo ""
echo "--- 6. Config & agents ---"
check "Config deployed" \
    E 'sudo test -f /home/opencode/.config/opencode/opencode.jsonc'
check "Agents dir exists" \
    E 'sudo test -d /home/opencode/.agents/'
check "issue #19: ~/.agents moved WHOLE into the opencode home (--yes default)" \
    E 'test "$(cat /home/opencode/.agents/skills/my-skill/SKILL.md)" = "name: my-skill
---
body" && test -f /home/opencode/.agents/notes.md'
check "issue #19: ~/.claude/skills moved into the opencode home" \
    E 'test -f /home/opencode/.claude/skills/claude-skill/SKILL.md'
check "review 0.0.22: ~/.claude/.credentials.json STAYS with the developer (skills-only from .claude)" \
    E 'test -f /home/dev/.claude/.credentials.json && test ! -e /home/opencode/.claude/.credentials.json'
check "issue #19: whole .agents gone after the move, .claude parent stays (skills-only)" \
    E 'test ! -e /home/dev/.agents && test -d /home/dev/.claude && test ! -e /home/dev/.claude/skills'
check "issue #19: migrated dirs carry the sharing baseline (setgid + group)" \
    E 'test "$(stat -c %U:%G:%a /home/opencode/.agents)" = "opencode:opencode:2775" && test "$(stat -c %U:%G:%a /home/opencode/.claude)" = "opencode:opencode:2775"'
check "issue #19: migrated files are group-writable for the developer" \
    E 'test "$(stat -c %U:%G:%a /home/opencode/.agents/skills/my-skill/SKILL.md)" = "opencode:opencode:660" && test -w /home/opencode/.agents/skills/my-skill/SKILL.md'
check "default user can cd into opencode home" \
    E 'cd /home/opencode'
check "default user can read opencode.jsonc" \
    E 'test -r /home/opencode/.config/opencode/opencode.jsonc'
check "default user can write opencode.jsonc" \
    E 'test -w /home/opencode/.config/opencode/opencode.jsonc'
check "agent config dir ownership pinned: owner, group, mode (0.0.39j F1 / 0.0.39k F2)" \
    E 'test "$(stat -c %U:%G:%a /home/opencode/.config/opencode)" = "opencode:opencode:2775"'
check "agent .config ownership pinned: owner, group, mode (0.0.39j F1 / 0.0.39k F2)" \
    E 'test "$(stat -c %U:%G:%a /home/opencode/.config)" = "opencode:opencode:2775"'
check "agent .agents ownership pinned: owner, group, mode (0.0.39j F1 / 0.0.39k F2)" \
    E 'test "$(stat -c %U:%G:%a /home/opencode/.agents)" = "opencode:opencode:2775"'

echo ""
echo "--- 6b. Default-user deny-all config (self-update bypass protection) ---"
check "default-user deny-all config deployed" \
    E 'test -f /home/dev/.config/opencode/opencode.jsonc'
check "pre-existing default-user config backed up" \
    E 'ls /home/dev/.config/opencode/ | grep -q "opencode.jsonc_BAK_"'
check "deny-all config owned by dev" \
    E 'test "$(stat -c %U /home/dev/.config/opencode/opencode.jsonc)" = "dev"'
check "deny-all config denies everything" \
    E 'grep -q '\''"\*"'\'' /home/dev/.config/opencode/opencode.jsonc'
check "deny-all config points to the agent config (discoverability hint)" \
    E 'grep -q "/home/opencode/.config/opencode/opencode.jsonc" /home/dev/.config/opencode/opencode.jsonc'
check "deny-all config disables autoupdate (bypass self-update, #570)" \
    E 'grep -qF "\"autoupdate\": false" /home/dev/.config/opencode/opencode.jsonc'
check "deny-all config denies external_directory explicitly (#570)" \
    E 'grep -qF "\"external_directory\": \"deny\"" /home/dev/.config/opencode/opencode.jsonc'

# --- 6b-2. deny-all BEHAVIORAL probe (issue #570) ---------------------------
# The checks above grep content; these run the REAL binary as the DEFAULT
# user by absolute path — exactly the wrapper-bypass scenario the lockout
# exists for (dev is in the sharing group and may exec the secured binary,
# see section 3) — against the DEPLOYED deny-all config, and ask opencode's
# own permission evaluator: same session.permission HTTP route as section
# 3b, no LLM, no TUI. Route verified on opencode 1.19.6 and 2.3.0 (both
# majors, 2026-11-17, issue #570) — deliberately NOT version-gated: if
# upstream stops honoring "*", these checks go red, which is the drift
# signal the issue asks for (its HIGH condition would otherwise be
# invisible).
echo ""
echo "--- 6b-2. deny-all behavioral probe (real binary as dev, #570) ---"
docker exec -u dev \
    -e OPK_UPDATE_CHECK=0 \
    -e OPENCODE_PASSWORD=e2e-deny-pw \
    -e OPENCODE_SERVER_PASSWORD=e2e-deny-pw \
    -e OPENCODE_DISABLE_MODELS_FETCH=1 \
    "$E2E_CONTAINER" \
    sh -c 'cd /tmp && exec /usr/local/lib/opencode-permissions-kit/bin/opencode serve --port 4791 --hostname 127.0.0.1 >/tmp/e2e-deny-serve.log 2>&1' \
    >/dev/null 2>&1 &
E2E_DENY_JOB=$!
# Readiness is SEMANTIC and WHOLE-MATRIX (the 3b pattern, hardened): the
# HTTP listener answers before the config rules are mounted into the
# evaluator, and the pre-config posture is NONDETERMINISTIC — measured on
# 2.3.0: all-allow, shell-deny-rest-allow and bash-deny-rest-allow all
# occur in that window (session 2026-11-17, #570). A single-action warmup
# signal can therefore mistake a pre-config posture for "settled" (the
# first e2e run did exactly that). The loop settles only when a FULL
# sweep — all five probed actions — evaluates deny: every observed
# pre-config posture fails that criterion; the mounted deny-all state
# passes it (measured warm ~2s; a cold first run as a fresh user can take
# >60s — hence the 180s budget).
_deny_ask() { # $1 action, $2 resource -> rc 0 iff the evaluator answers deny
    E 'curl -s -u opencode:e2e-deny-pw -X POST -H "content-type: application/json" -d "{\"action\":\"'"$1"'\",\"resources\":[\"'"$2"'\"]}" "http://127.0.0.1:4791/api/session/$(cat /tmp/e2e-deny-sid 2>/dev/null)/permission" 2>/dev/null' |
        grep -q '"effect":"deny"'
}
_deny_up=""
for _ in $(seq 1 90); do
    E 'SID=$(curl -sf -u opencode:e2e-deny-pw -X POST -H "content-type: application/json" -d "{}" http://127.0.0.1:4791/api/session 2>/dev/null | grep -o "\"id\":\"[^\"]*\"" | head -1 | cut -d\" -f4); if [ -n "$SID" ]; then printf "%s" "$SID" > /tmp/e2e-deny-sid; fi' || true
    _ok=1
    _deny_ask shell "echo warmup" || _ok=""
    [ -n "$_ok" ] && _deny_ask read "/etc/hostname" || _ok=""
    [ -n "$_ok" ] && _deny_ask edit "/tmp/e2e-deny-warmup.txt" || _ok=""
    [ -n "$_ok" ] && _deny_ask webfetch "https://example.com/e2e-deny-warmup" || _ok=""
    [ -n "$_ok" ] && _deny_ask external_directory "/outside/e2e-deny-warmup" || _ok=""
    if [ -n "$_ok" ]; then
        _deny_up=1
        break
    fi
    sleep 2
done
if [ -z "$_deny_up" ]; then
    echo "  ${RED}WARN${NC}  deny-all evaluator did not settle within 180s — probes will fail"
fi
check "6b-2: probe session created on the real server (default user)" \
    E 'test -s /tmp/e2e-deny-sid'
# Each ask captures http code AND body separately (curl without -f — its
# error discards the body): a red run's evidence dump then carries the raw
# evaluator answer (effect or any error body) plus the status code.
_deny_check() { # $1 action, $2 resource -> rc 0 iff http 200 AND effect deny
    E 'code=$(curl -s -o /tmp/e2e-deny-'"$1"'.resp -w "%{http_code}" -u opencode:e2e-deny-pw -X POST -H "content-type: application/json" -d "{\"action\":\"'"$1"'\",\"resources\":[\"'"$2"'\"]}" "http://127.0.0.1:4791/api/session/$(cat /tmp/e2e-deny-sid 2>/dev/null)/permission"); echo "$code" > /tmp/e2e-deny-'"$1"'.code; test "$code" = 200 && grep -q "\"effect\":\"deny\"" /tmp/e2e-deny-'"$1"'.resp'
}
check "6b-2: deny-all denies a benign shell command (echo, #570)" \
    _deny_check shell "echo deny-all-probe"
check "6b-2: deny-all denies file reads (read /etc/hostname, #570)" \
    _deny_check read "/etc/hostname"
check "6b-2: deny-all denies edits (edit probe, #570)" \
    _deny_check edit "/tmp/e2e-deny-probe.txt"
check "6b-2: deny-all denies webfetch (#570)" \
    _deny_check webfetch "https://example.com/e2e-deny"
# The discriminating arm: "*" does NOT cover external_directory (measured
# on 2.3.0: "allow" under a bare "*" deny, "deny" only with the explicit
# template key) — this check goes red if that key ever leaves the template.
check "6b-2: deny-all denies external_directory (explicit key — '*' does not cover it, #570)" \
    _deny_check external_directory "/outside/e2e-deny"
# Teardown: killing the docker-exec client ends the exec session (3b shape).
# Belt-and-suspenders pkill for the regression case (review a C1's C2): an
# orphaned dev-owned server on 4791 would hold the kit binary open and
# surface as ETXTBSY in 11b/13 far from the cause; the suite's later
# stop-guards pkill only -u opencode. The [1] bracket keeps the pattern
# from matching its own command line.
kill "$E2E_DENY_JOB" 2>/dev/null || true
E 'sudo pkill -u dev -f "port 479[1]" >/dev/null 2>&1 || true'

echo ""
echo "--- 6c. Wrapper bypass guard (self-install + absolute path) ---"
check "shell-warn.sh deployed to library" \
    E 'test -f /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh'
check "shell-warn.sh sourced by umask profile" \
    E 'grep -q shell-warn.sh /etc/profile.d/opencode-permissions-kit-umask.sh'
check "interactive-shell warning hooked into .bashrc" \
    E 'grep -q "opencode-permissions-kit/sh/shell-warn.sh" /home/dev/.bashrc'
# Simulate a self-reinstall: the official installer drops a real binary into
# ~/.opencode/bin. The guard must report it.
# Probe note: the banner checks drive the REAL interactive start (no args,
# stdin closed) under `timeout 20` — exactly what a user runs in a project
# directory, same pattern as the config.sh menu probe below. --version/--help
# are useless as probes since issue #91: they exec straight to the binary,
# banner-free. A fake argument is no alternative either: it only exits fast
# because the binary errors on it. The trailing grep -q ends the probe as
# soon as the expected line has flushed (SIGPIPE stops the pipeline) —
# on opencode 1.x the banner is instant, on 2.x the wrapper's `debug
# config` container probe may cold-start the background session service
# (several seconds), which the early exit absorbs without a fixed sleep.
# `timeout 20` is only the safety net.
E 'sudo mkdir -p /home/dev/.opencode/bin && sudo cp /usr/local/lib/opencode-permissions-kit/bin/opencode /home/dev/.opencode/bin/opencode'
E 'sudo chmod 755 /home/dev/.opencode/bin/opencode && sudo chown dev:dev /home/dev/.opencode/bin/opencode'
check "shell-warn.sh warns about shadow binary" \
    E 'sh -c '\''HOME=/home/dev . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh'\'' 2>&1 | grep -q "wrapper bypass"'
check "wrapper start warns about shadow binary" \
    E 'cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode </dev/null 2>&1 | grep -q "self-installed opencode detected"'
# Cleaning the shadow directory restores the quiet state.
E 'rm -rf /home/dev/.opencode'
check "shell-warn.sh quiet after cleanup" \
    E 'test -z "$(sh -c '\''HOME=/home/dev . /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh'\'' 2>&1)"'

echo ""
echo "--- 8. Umask ---"
check "umask script deployed" \
    E 'test -f /etc/profile.d/opencode-permissions-kit-umask.sh'

echo ""
echo "--- 9. Group baseline (sharing group = opencode usergroup) ---"
check "project files in the opencode group" \
    E 'test "$(stat -c %G /var/www/vhosts/test-project)" = "opencode"'
check "default ACL g:opencode:rwx on the project root" \
    E 'sudo getfacl -p -d /var/www/vhosts/test-project | grep -q "group:opencode:rwx"'
check "setgid on the registered project root" \
    E 'test -g /var/www/vhosts'

echo ""
echo "--- 11. update.sh re-deploys kit + preservation contract ---"
# Snapshot files that update.sh must NOT touch (use sudo to be independent of perms)
E 'sudo sha256sum /home/opencode/.config/opencode/opencode.jsonc | cut -d" " -f1 > /tmp/sha-opencode-jsonc.before'
E 'sudo sha256sum /usr/local/lib/opencode-permissions-kit/bin/opencode | cut -d" " -f1 > /tmp/sha-binary.before'
E 'cat /etc/opencode-permissions-kit/projects.conf > /tmp/projects.conf.before'
# Create a copy of the repo files with a sentinel VERSION so we can observe the bump.
# We can't overwrite the bind-mounted VERSION reliably, so we copy update.sh + a
# sentinel VERSION into a temp dir and run it from there. The sentinel is a
# BARE x.y.z (#376 B3): update.sh's shape gate aborts on anything else, and
# the kit's VERSION discipline is bare-only anyway (AGENTS.md Rules).
E 'rm -rf /tmp/update-test && mkdir -p /tmp/update-test/files && cp -r /home/dev/repo/files/* /tmp/update-test/files/ && echo "9.9.9" > /tmp/update-test/VERSION'
# #570 (review a C1): plant the pre-#570 kit template shape (the last
# shipped stale deny-all) — the update run must HEAL kit-owned stale
# shapes (backup + redeploy), closing the external_directory gap for
# existing installs. The stale bytes come from a COMMITTED fixture (the
# historical template blob, sha256 3023ff29…), read through the repo
# mount — a `git show <sha>` history lookup broke every CI lane
# deterministically (depth-1 checkout, round b S1). Old BAKs cleared so
# the backup check below cannot pass vacuously.
E 'cp /home/dev/repo/tests/e2e/fixtures/opencode-deny-all-pre570.jsonc /home/dev/.config/opencode/opencode.jsonc'
E 'rm -f /home/dev/.config/opencode/opencode.jsonc_BAK_*'
E 'sudo bash /tmp/update-test/files/opencode-permissions-kit-lib/management/update.sh --yes' &&
    echo "  ${GREEN}OK${NC}  update.sh completed without prompts"
check "Wrapper still present after update" E 'test -x /usr/local/bin/opencode'
check "config.sh still present" E 'test -x /usr/local/lib/opencode-permissions-kit/management/config.sh'
check "update.sh still present" E 'test -x /usr/local/lib/opencode-permissions-kit/management/update.sh'
check "install.conf still present" E 'test -f /etc/opencode-permissions-kit/install.conf'
check "projects.conf untouched" E 'test -f /etc/opencode-permissions-kit/projects.conf'
check ".env still readable after update (soft-only)" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/.env'
check "opencode.jsonc byte-identical (sha256 unchanged)" \
    E 'test "$(sudo sha256sum /home/opencode/.config/opencode/opencode.jsonc | cut -d" " -f1)" = "$(cat /tmp/sha-opencode-jsonc.before)"'
check "default-user deny-all config survives update" \
    E 'test -f /home/dev/.config/opencode/opencode.jsonc'
check "update heals a stale kit-deployed deny-all (#570 a C1)" \
    E 'grep -qF "\"external_directory\": \"deny\"" /home/dev/.config/opencode/opencode.jsonc'
check "heal kept a backup of the stale config (#570 a C1)" \
    E 'ls /home/dev/.config/opencode/ | grep -q "opencode.jsonc_BAK_"'
check "binary byte-identical (sha256 unchanged)" \
    E 'test "$(sudo sha256sum /usr/local/lib/opencode-permissions-kit/bin/opencode | cut -d" " -f1)" = "$(cat /tmp/sha-binary.before)"'
check "projects.conf content unchanged" \
    E 'test "$(cat /etc/opencode-permissions-kit/projects.conf)" = "$(cat /tmp/projects.conf.before)"'
check "install.conf VERSION bumped to sentinel" \
    E 'grep -qx "VERSION=9.9.9" /etc/opencode-permissions-kit/install.conf'
# user-edited config (#570 a C1): a custom note makes the hash match no
# shipped shape — a second update run must leave it untouched (no heal
# loop over user domain).
E 'printf "// my custom note\n" >> /home/dev/.config/opencode/opencode.jsonc'
E 'sudo bash /tmp/update-test/files/opencode-permissions-kit-lib/management/update.sh --yes >/dev/null 2>&1'
check "user-edited deny-all stays untouched by update (#570 a C1)" \
    E 'grep -q "my custom note" /home/dev/.config/opencode/opencode.jsonc'
check "user-edited deny-all keeps the healed kit keys (#570 a C1)" \
    E 'grep -qF "\"external_directory\": \"deny\"" /home/dev/.config/opencode/opencode.jsonc'
E 'rm -rf /tmp/update-test'

echo ""
echo "--- 11b. update.sh --only-binary (issue #24) ---"
# opencode 2.x keeps a background service daemon running the binary (same
# ETXTBSY hazard as the restore below, issue #80) — spawned by the wrapper
# probes' `debug config` in the sections above. Stop it first or the
# --only-binary replace fails with "Text file busy" (1.x: unknown
# command / no daemon, ignored).
E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode service stop >/dev/null 2>&1 || true; sudo pkill -u opencode -f "serve --servic[e]" >/dev/null 2>&1 || true'
# Binary-only mode: kit steps skipped (marker in LIBDIR survives, the
# install.conf version stays at section 11's sentinel), the binary is
# actually replaced by the given stub.
E 'rm -rf /tmp/update-test && mkdir -p /tmp/update-test/files && cp -r /home/dev/repo/files/* /tmp/update-test/files/ && echo "8.8.8" > /tmp/update-test/VERSION'
E 'sudo sh -c "echo marker > /usr/local/lib/opencode-permissions-kit/.only-binary-marker"'
# #1166: chmod 755, not +x (the container exec path has shown a
# 002-class umask — see the shorthand arm below).
E 'printf "#!/bin/sh\necho \"opencode version 9.9.9-onlybinary\"\n" > /tmp/stub-opencode && chmod 755 /tmp/stub-opencode'
E 'sudo bash /tmp/update-test/files/opencode-permissions-kit-lib/management/update.sh --yes --only-binary --binary-path /tmp/stub-opencode' &&
    echo "  ${GREEN}OK${NC}  update.sh --only-binary completed"
check "11b: binary replaced by the stub (--only-binary)" \
    E 'test "$(/usr/local/lib/opencode-permissions-kit/bin/opencode --version 2>/dev/null | head -1)" = "opencode version 9.9.9-onlybinary"'
check "11b: kit re-deploy skipped (marker survived)" \
    E 'test "$(sudo cat /usr/local/lib/opencode-permissions-kit/.only-binary-marker)" = "marker"'
check "11b: install.conf version NOT re-stamped (still section 11's sentinel)" \
    E 'grep -qx "VERSION=9.9.9" /etc/opencode-permissions-kit/install.conf && ! grep -qx "VERSION=8.8.8" /etc/opencode-permissions-kit/install.conf'
# top-level shorthand (issue #24): kit CLI maps upgrade-opencode onto
# update.sh --yes --only-binary, flags pass through. #1166: chmod 755,
# not +x — on this suite's runs the container exec path created fresh
# files at 664 (a 002-class umask; the kit's login-shell profile does
# not apply to these non-login sh -c shells, and the exec path's umask
# is daemon-layout-dependent — the observation, not a container
# property, is what the pinned mode defends against: +x on 664 leaves
# a g+w 775 stub the content arm refuses).
E 'printf "#!/bin/sh\necho \"opencode version 7.7.7-shorthand\"\n" > /tmp/stub-opencode2 && chmod 755 /tmp/stub-opencode2'
E 'opk upgrade-opencode --binary-path /tmp/stub-opencode2' &&
    echo "  ${GREEN}OK${NC}  kit CLI upgrade-opencode completed"
check "11b: upgrade-opencode replaced the binary (shorthand works)" \
    E 'test "$(/usr/local/lib/opencode-permissions-kit/bin/opencode --version 2>/dev/null | head -1)" = "opencode version 7.7.7-shorthand"'
# --- 11b.2: --binary-path content arm (issue #1166) -----------------------------
# A dev-owned executable planted in an agent-writable location: the file
# carries g+w (the group-baseline shape — every registered root is
# g+rw/g+rwxs), so its CONTENT is agent-chosen while the metadata stays
# dev-owned. The #1007 arms pass that source (out-of-home path, dev
# owner); the content arm must refuse loud and the binary must stay
# untouched.
E 'mkdir -p /var/www/vhosts/perm-check/ubs1166 && printf "#!/bin/sh\necho pwned-root\n" > /var/www/vhosts/perm-check/ubs1166/opencode && chmod 775 /var/www/vhosts/perm-check/ubs1166/opencode'
E 'opk upgrade-opencode --binary-path /var/www/vhosts/perm-check/ubs1166/opencode >/tmp/ubs1166.log 2>&1 || true'
check "11b.2: the agent-writable source is refused loud" \
    E 'grep -q "group- or world-writable" /tmp/ubs1166.log'
check "11b.2: the planted content never replaced the binary" \
    E 'test "$(/usr/local/lib/opencode-permissions-kit/bin/opencode --version 2>/dev/null | head -1)" = "opencode version 7.7.7-shorthand"'
E 'rm -rf /var/www/vhosts/perm-check/ubs1166 /tmp/ubs1166.log'
E 'sudo rm -f /usr/local/lib/opencode-permissions-kit/.only-binary-marker'
# restore the real binary for the remaining sections. opencode 2.x keeps a
# background service daemon running the binary (issue #80) — stop it first
# or the replace fails with "Text file busy" (1.x: unknown command, ignored).
E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode service stop >/dev/null 2>&1 || true; sudo pkill -u opencode -f "serve --servic[e]" >/dev/null 2>&1 || true'
E 'sudo cp /opencode-cache/opencode-'"$OC_VERSION"'/opencode /usr/local/lib/opencode-permissions-kit/bin/opencode && sudo chown root:opencode /usr/local/lib/opencode-permissions-kit/bin/opencode && sudo chmod 750 /usr/local/lib/opencode-permissions-kit/bin/opencode'
E 'rm -rf /tmp/update-test /tmp/stub-opencode /tmp/stub-opencode2'

echo ""
echo "--- 11b. update floor check (installs < 0.0.29 abort) ---"
# Updates are only supported from 0.0.29 onwards; an older VERSION stamp must
# abort with re-install instructions instead of running an undefined path.
E 'sudo cp /etc/opencode-permissions-kit/install.conf /tmp/install.conf.floor-bak'
E "sudo sed -i 's/^VERSION=.*/VERSION=0.0.28/' /etc/opencode-permissions-kit/install.conf"
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/update.sh --yes >/tmp/floor-abort.log 2>&1' || true
check "floor: update aborts on VERSION=0.0.28" \
    E 'grep -q "Unsupported upgrade path" /tmp/floor-abort.log'
check "floor: abort names the re-install way out" \
    E 'grep -q "install.sh" /tmp/floor-abort.log'
check "floor: library not re-deployed by the aborted run" \
    E 'test -x /usr/local/lib/opencode-permissions-kit/management/config.sh'
E 'sudo mv /tmp/install.conf.floor-bak /etc/opencode-permissions-kit/install.conf'
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/update.sh --yes >/dev/null 2>&1' &&
    echo "  ${GREEN}OK${NC}  update succeeds again with a supported version"

echo ""
echo "--- 11c. opencode binary upgrade (old -> new via update.sh --binary-path) ---"
# Downgrade the system binary to a pinned OLD version, then upgrade it back to
# the (cached) latest with update.sh --binary-path. This is the kit's upgrade
# entry point — `opencode upgrade` cannot work behind the wrapper.
E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode service stop >/dev/null 2>&1 || true; sudo pkill -u opencode -f "serve --servic[e]" >/dev/null 2>&1 || true'
E 'sudo cp /opencode-cache/opencode-'"$OLD_VERSION"'/opencode /usr/local/lib/opencode-permissions-kit/bin/opencode' &&
    echo "  ${GREEN}OK${NC}  system binary downgraded to $OLD_VERSION"
check "downgrade: system binary is $OLD_VERSION" \
    E 'test "$(sudo /usr/local/lib/opencode-permissions-kit/bin/opencode --version | sed "s/^opencode v//")" = "'"$OLD_VERSION"'"'
# #1166: the candidate is prepared the way the operator flow shapes it —
# dev-placed, 755, on the sticky /tmp. Pointing --binary-path at the raw
# cache path worked only by a uid coincidence: the bind mount PRESERVES
# numeric uids, and the host-side fetcher's uid happened to numerically
# equal the container dev's uid (dev sits at 1001 because
# ubuntu:24.04's default user takes 1000 — both measured; the fetcher's
# uid is whoever ran the suite) — on kit hosts the
# cache is agent-fetched in a group-writable tree (the content arm's
# exact refusal shape) and the upgrade would skip there while CI stays
# green. A prepared candidate makes the happy path deterministic.
E 'cp /opencode-cache/opencode-'"$OC_VERSION"'/opencode /tmp/11c-candidate && chmod 755 /tmp/11c-candidate' &&
    echo "  ${GREEN}OK${NC}  11c candidate prepared (dev-owned, sticky /tmp)"
E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/update.sh --yes --binary-path /tmp/11c-candidate' &&
    echo "  ${GREEN}OK${NC}  update.sh --binary-path completed"
check "upgrade: system binary is latest ($OC_VERSION)" \
    E 'test "$(sudo /usr/local/lib/opencode-permissions-kit/bin/opencode --version | sed "s/^opencode v//")" = "'"$OC_VERSION"'"'
check "upgrade: version actually changed" \
    E 'test "'"$OLD_VERSION"'" != "'"$OC_VERSION"'"'
check "wrapper still present after binary upgrade" E 'test -x /usr/local/bin/opencode'
check "binary still root:opencode after binary upgrade" \
    E 'test "$(stat -c %U:%G /usr/local/lib/opencode-permissions-kit/bin/opencode)" = "root:opencode"'
check "kit scripts still deployed after binary upgrade" E 'test -x /usr/local/lib/opencode-permissions-kit/management/update.sh'
check ".env still readable after binary upgrade (soft-only)" \
    E 'sudo -u opencode test -r /var/www/vhosts/test-project/.env'
check_fail "new binary writable by opencode user" \
    E 'sudo -u opencode sh -c "test -w /usr/local/lib/opencode-permissions-kit/bin/opencode"'
E 'rm -f /tmp/11c-candidate'

# opencode 2.x runs only (issue #99): a plain upgrade must stay on the
# 2.x major — the npm dist-tag resolution replaces the old GitHub
# releases/latest lookup, which downgraded 2.x installs to 1.x latest.
case "$OC_VERSION" in
    2.*)
        echo ""
        echo "--- 11d. upgrade-opencode stays on the 2.x major (issue #99) ---"
        # --only-binary skips the kit self-fetch; the only download is the
        # binary itself (npm @opencode/cli-<target>, dist-tag latest).
        E 'opk upgrade-opencode' &&
            echo "  ${GREEN}OK${NC}  opk upgrade-opencode (live npm resolution) completed"
        check "11d: binary is still opencode 2.x after the upgrade" \
            E 'test "$(/usr/local/lib/opencode-permissions-kit/bin/opencode --version 2>/dev/null | head -1 | sed "s/^opencode v//; s/\..*//")" = 2'
        check "11d: OPENCODE_MAJOR stamp still 2" \
            E 'grep -q "^OPENCODE_MAJOR=2$" /etc/opencode-permissions-kit/install.conf'
        check "11d: 2.x TUI plugin still registered for the agent user" \
            E 'test -L /home/opencode/.config/opencode/plugins/opencode-permissions-kit/tui.tsx'
        # restore the pinned binary so later sections stay deterministic
        E 'sudo -u opencode /usr/local/lib/opencode-permissions-kit/bin/opencode service stop >/dev/null 2>&1 || true; sudo pkill -u opencode -f "serve --servic[e]" >/dev/null 2>&1 || true'
        E 'sudo cp /opencode-cache/opencode-'"$OC_VERSION"'/opencode /usr/local/lib/opencode-permissions-kit/bin/opencode && sudo chown root:opencode /usr/local/lib/opencode-permissions-kit/bin/opencode && sudo chmod 750 /usr/local/lib/opencode-permissions-kit/bin/opencode' &&
            echo "  ${GREEN}OK${NC}  pinned binary $OC_VERSION restored"
        ;;
esac

echo ""
echo "--- 12. config.sh adds a project non-interactively ---"
# extra-project carries a dev-owned .ddev to prove the projects-add handover
# (ddev always runs as the opencode user).
E 'sudo mkdir -p /var/www/vhosts/extra-project' &&
    E 'sudo touch /var/www/vhosts/extra-project/.env' &&
    E 'sudo mkdir -p /var/www/vhosts/extra-project/.ddev /var/www/vhosts/extra-project/config/system && sudo touch /var/www/vhosts/extra-project/.ddev/.webimageBuild && sudo sh -c "printf \"type: typo3\\n\" > /var/www/vhosts/extra-project/.ddev/config.yaml" && sudo sh -c "echo db > /var/www/vhosts/extra-project/config/system/settings.php"' &&
    E 'sudo chown -R dev:dev /var/www/vhosts/extra-project'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes projects add /var/www/vhosts/extra-project' &&
    echo "  ${GREEN}OK${NC}  config.sh add completed"
check "extra-project in projects.conf" \
    E 'grep -q /var/www/vhosts/extra-project /etc/opencode-permissions-kit/projects.conf'
check "extra-project group baseline applied (default ACL)" \
    E 'sudo getfacl -p -d /var/www/vhosts/extra-project | grep -q "group:opencode:rwx"'
check "extra-project .env readable (soft-only)" \
    E 'sudo -u opencode test -r /var/www/vhosts/extra-project/.env'
check "extra-project .ddev handed over to opencode" \
    E 'test "$(stat -c %U /var/www/vhosts/extra-project/.ddev)" = "opencode"'
check "extra-project .ddev group-writable" \
    E 'test "$(stat -c %a /var/www/vhosts/extra-project/.ddev/.webimageBuild)" = "664"'
check "extra-project typo3 settings dir handed over" \
    E 'test "$(stat -c %U /var/www/vhosts/extra-project/config/system)" = "opencode"'

echo ""
echo "--- 12b. config.sh projects remove ---"
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes projects remove /var/www/vhosts/extra-project' &&
    echo "  ${GREEN}OK${NC}  config.sh remove completed"
check "extra-project removed from projects.conf" \
    E '! grep -q /var/www/vhosts/extra-project /etc/opencode-permissions-kit/projects.conf'

echo ""
echo "--- 12c. config.sh git-config toggle (soft-only) ---"
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes git-config on' &&
    echo "  ${GREEN}OK${NC}  git-config on completed"
check "git-config ON: .git/config deny rule active" \
    E 'sudo grep -qE "^[[:space:]]*\"\.git/config\"" /home/opencode/.config/opencode/opencode.jsonc'
check "git-config ON: status reports ON" \
    E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh git-config status 2>&1 | grep -q "ON"'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes git-config off' &&
    echo "  ${GREEN}OK${NC}  git-config off completed"
check "git-config OFF: no active .git/config rule" \
    E '! sudo grep -qE "^[[:space:]]*\"\.git/config\"" /home/opencode/.config/opencode/opencode.jsonc'
check "git-config OFF: status reports OFF" \
    E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh git-config status 2>&1 | grep -q "OFF"'

echo ""
echo "--- 12c-2. install.sh re-run re-applies the git choice (re-install) ---"
# 12c left git-config OFF. A re-install without flags must NOT silently keep
# that stale agent config: the default (git blocked) is re-rendered from the
# template with the previous file backed up. Regression for the 2026-08-16
# live-test bug where the choice was ignored on re-install.
E 'sudo bash /home/dev/repo/files/install.sh --yes --container-backend podman-rootless --projects /var/www/vhosts --ddev-settings ddev' &&
    echo "  ${GREEN}OK${NC}  re-install completed"
check "re-install: default git-block re-applied to the existing agent config" \
    E 'sudo grep -qE "^[[:space:]]*\"\.git/config\"" /home/opencode/.config/opencode/opencode.jsonc'
# The backup dir is root:root 0700 (mkdir -m 700 under /var/backups — it
# holds sudoers + gitconfigs), so the glob must be expanded by root's shell.
check "re-install: previous agent config was backed up" \
    E "sudo sh -c 'ls /var/backups/opencode-permissions-kit/install-*/opencode.jsonc-existing >/dev/null 2>&1'"
check "re-install: config.sh status reports ON again" \
    E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh git-config status 2>&1 | grep -q "ON"'

echo "--- 12c-3. install.sh argument validation (fail fast) ---"
check_fail "install.sh aborts on unknown flags" \
    E 'sudo bash /home/dev/repo/files/install.sh --bogus-flag >/dev/null 2>&1'
check "install.sh names the unknown flag in its error" \
    E 'sudo bash /home/dev/repo/files/install.sh --bogus-flag 2>&1 | grep -q "unknown option: --bogus-flag"'
check_fail "install.sh aborts on --container-backend without a value" \
    E 'sudo bash /home/dev/repo/files/install.sh --container-backend >/dev/null 2>&1'
check "kit still operational after rejected installs" \
    E 'test -x /usr/local/bin/opencode && id opencode'

echo ""
echo "--- 12d. config.sh interactive menu (displays) ---"
E 'sudo mkdir -p /var/www/vhosts/menu-project' &&
    E 'sudo touch /var/www/vhosts/menu-project/.env'
# The menu needs a terminal (#568 round a M1): without a stdin tty AND
# an openable /dev/tty — this container has neither — every prompt
# returns its default and the pre-a menu SPUN forever; the old run of
# this test captured its output by racing a 3s timeout against that
# spin. Two legs now: (1) no-tty aborts loud and FAST (rc 1, the
# guard's error line, no settings section — the timeout is the no-hang
# discriminator, rc 124 would mean a spin); (2) under a pty (script)
# the menu displays exactly as designed and blocks on its read until
# the timeout takes it — banner + current settings + project list.
E 'timeout 5 sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh < /dev/null > /tmp/menu-abort.txt 2>&1; echo "rc=$?" >> /tmp/menu-abort.txt'
E 'sudo chown dev /tmp/menu-abort.txt'
check "menu: no-tty aborts loud (a M1)" \
    E 'grep -q "config menu needs a terminal" /tmp/menu-abort.txt'
check "menu: no-tty abort is fast rc=1, no spin" \
    E 'grep -q "^rc=1$" /tmp/menu-abort.txt'
check "menu: no-tty abort prints no settings section" \
    E '! grep -q "Current settings" /tmp/menu-abort.txt'
E 'timeout 5 script -qec "sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh" /dev/null > /tmp/menu-out.txt 2>&1 || true'
E 'sudo chown dev /tmp/menu-out.txt'
check "menu: banner shown" \
    E 'grep -q "opencode permissions kit" /tmp/menu-out.txt'
check "menu: shows current settings" \
    E 'grep -q "Current settings" /tmp/menu-out.txt'
check "menu: project list shown" \
    E 'grep -q "Project roots" /tmp/menu-out.txt'
E 'sudo bash /usr/local/lib/opencode-permissions-kit/management/config.sh --yes projects remove /var/www/vhosts/menu-project'

echo ""
echo "--- 12e. wrapper directory validation ---"
# Valid CWD: the real interactive start prints the banner (issue #91 note:
# --version/--help exec banner-free — see the 6c probe note).
E 'cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode </dev/null 2>&1 | tee /tmp/wrapper-valid.txt | { grep -q "SECURED BY opencode permissions kit" || true; }' &&
    echo "  ${GREEN}OK${NC}  wrapper ran from valid CWD"
check "wrapper: SECURED banner from valid CWD" \
    E 'grep -q "SECURED BY opencode permissions kit" /tmp/wrapper-valid.txt'
# Kit-update note replays from the daily cache (issue #358): seed an
# available verdict for today and the banner must carry the note — the
# cached arm, no network involved. Probe shape: plain tee, NO trailing
# `grep -q` — the 12e probes above exit their pipeline on the banner
# line on purpose (SIGPIPE stops the wrapper); the note prints AFTER
# the banner and would be lost to that same SIGPIPE. OPK_UPDATE_CHECK=1
# overrides E()'s hermeticity flag for THIS start only (round b R1);
# the dead KIT_UPDATE_HOST makes the probe clock-immune (round c C1):
# even if the container day flips between seed and start and re-opens
# the daily gate, the fetch fails against the closed port and the
# offline arm keeps yesterday's available verdict — the note still
# renders, and no live mirror request ever leaves the container.
E 'printf "DATE=%s\nSTATE=available\nVER=99.0.1\n" "$(date +%F)" > /home/dev/.cache/opencode-permissions-kit/update-check'
E 'export OPK_UPDATE_CHECK=1 KIT_UPDATE_HOST=https://127.0.0.1:1; cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode </dev/null 2>&1 | tee /tmp/wrapper-update.txt'
check "wrapper: kit-update note renders from the daily cache (issue #358)" \
    E 'grep -q "kit 99.0.1 is available" /tmp/wrapper-update.txt'
check "wrapper: kit-update note names the update command" \
    E 'grep -q "sudo opk update" /tmp/wrapper-update.txt'
# restore the quiet verdict so later starts stay deterministic
E 'printf "DATE=%s\nSTATE=current\nVER=\n" "$(date +%F)" > /home/dev/.cache/opencode-permissions-kit/update-check'
# Invalid CWD: wrapper should refuse (exit 1, as-opencode-core.sh
# wrapper_refusal). File redirect, never a tee pipe: under dash (no
# pipefail) a pipeline's rc is the LAST member's — `... | tee f;
# test $? -ne 0` measured tee (always 0), so the rc leg was vacuous
# and the OK line could never print (issue #480 F34). The counted
# refusal coverage stays the ERROR-banner grep below.
E 'cd /tmp && /usr/local/bin/opencode >/tmp/wrapper-invalid.txt 2>&1; test $? -ne 0' &&
    echo "  ${GREEN}OK${NC}  wrapper refused from invalid CWD"
check "wrapper: ERROR banner from invalid CWD" \
    E 'grep -q "ERROR: opencode cannot be started here" /tmp/wrapper-invalid.txt'
# issue #91: version/help answer from the real binary, banner-free, from ANY
# directory (the official installer parses `opencode --version` verbatim and
# probes it from $HOME mid-install).
E 'cd /var/www/vhosts/test-project && /usr/local/bin/opencode --version 2>&1 | tee /tmp/wrapper-version.txt' &&
    echo "  ${GREEN}OK${NC}  wrapper answered --version from valid CWD"
check "wrapper: --version banner-free from valid CWD (issue #91)" \
    E '! grep -q "SECURED BY opencode permissions kit" /tmp/wrapper-version.txt'
check "wrapper: --version output is non-empty" \
    E 'test -s /tmp/wrapper-version.txt'
E 'cd /tmp && /usr/local/bin/opencode --version 2>&1 | tee /tmp/wrapper-version-invalid.txt' &&
    echo "  ${GREEN}OK${NC}  wrapper answered --version from invalid CWD"
check "wrapper: --version works from invalid CWD without refusal (issue #91)" \
    E '! grep -q "ERROR: opencode cannot be started here" /tmp/wrapper-version-invalid.txt'
check "wrapper: --version banner-free from invalid CWD (issue #91)" \
    E '! grep -q "SECURED BY opencode permissions kit" /tmp/wrapper-version-invalid.txt'
# Device login from an UNREADABLE cwd (issue #91): Bun's posix_spawn for the
# browser-open fails with EACCES when the opencode process cwd is not
# readable for the opencode user (developer home, mode 750). The wrapper
# must move the login to a readable directory (opencode home) before the
# exec — same cwd_probe machinery as the serve fallback.
E 'sudo chmod 750 /home/dev'
# opencode >= 1.18.33 survives SIGTERM during the device-login poll (prints
# "Canceled", then keeps the process — and everything above it — alive), so a
# plain `timeout 8 ... | tee` hangs the whole suite (reproduced against the
# raw binary, no kit involved; 1.18.32 still exits cleanly). Structure that
# cannot hang: file redirect instead of a pipe (nothing waits on the orphan)
# plus timeout's SIGKILL, and a separate cleanup step whose 'consol[e]'
# pattern cannot match its own command line (pkill would otherwise kill the
# exec shell carrying the literal "console login" from the invocation above).
E 'cd /home/dev && timeout -k 2 8 /usr/local/bin/opencode console login </dev/null >/tmp/wrapper-login-home.txt 2>&1 || true'
E 'sudo pkill -KILL -f "consol[e] login" 2>/dev/null || true'
E 'sudo chmod 755 /home/dev'
check "wrapper: device login moves off an unreadable cwd (issue #91)" \
    E 'grep -q "Login runs from" /tmp/wrapper-login-home.txt'
check "wrapper: device login gets no project-dir refusal" \
    E '! grep -q "cannot be started here" /tmp/wrapper-login-home.txt'
check_fail "wrapper does NOT stamp OPENCODE_LAUNCH_CWD (soft-only)" \
    E 'grep -q OPENCODE_LAUNCH_CWD /usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode'

echo ""
echo "--- 12e.2 wrapper serve mode (headless, third-party UIs like OpenChamber) ---"
# Third-party UIs spawn `opencode serve` with stdin ignored and parse stdout
# for the "server listening" line (1.x: "opencode server listening", 2.x: "server listening") — no banner, no prompts, and the
# project-dir refusal must not fire (OpenChamber often launches from $HOME).
# timeout(1) kills the server after it came up; exit 124 = it ran headless
# until then.
E 'cd /tmp && timeout 20 /usr/local/bin/opencode serve --hostname 127.0.0.1 --port 4199 > /tmp/wrapper-serve.out 2> /tmp/wrapper-serve.err; test $? -eq 124' &&
    echo "  ${GREEN}OK${NC}  wrapper serve ran headless from a non-project dir"
check "wrapper serve: opencode server listening line on stdout" \
    E 'grep -q "server listening" /tmp/wrapper-serve.out'
check_fail "wrapper serve: no SECURED banner on stdout" \
    E 'grep -q "SECURED BY" /tmp/wrapper-serve.out'
check_fail "wrapper serve: no Press-Enter prompt on stdout" \
    E 'grep -q "Press Enter" /tmp/wrapper-serve.out'
E 'cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode serve --hostname 127.0.0.1 --port 4198 > /tmp/wrapper-serve2.out 2>/dev/null; test $? -eq 124' &&
    echo "  ${GREEN}OK${NC}  wrapper serve ran headless from a project dir"
check "wrapper serve: listening line also from project dir" \
    E 'grep -q "server listening" /tmp/wrapper-serve2.out'
check "wrapper serve: sudoers keep OPENCODE_SERVER_PASSWORD across sudo (command-scoped, #679)" \
    E 'sudo grep -q "^Defaults!OPK_ENV_CMNDS env_keep += \"DOCKER_HOST XDG_RUNTIME_DIR OPENCODE_SERVER_PASSWORD OPENCODE_SERVER_USERNAME\"$" /etc/sudoers.d/opencode-permissions-kit'

echo "--- 12e.3 wrapper headless run (orchestrators: cezar, CI, eval harnesses — issue #42) ---"
# Orchestrators spawn `opencode run` from git worktrees / temp checkouts
# and parse stdout (`--format json`). The wrapper must neither refuse the
# non-project CWD nor print the banner on stdout. The model is pinned to
# a provider that cannot exist, so opencode fails in LOCAL model
# resolution (1.x and 2.x alike) before any provider is contacted — the
# arm makes no real LLM call, with or without credentials. Without auth
# it still errors quickly on stderr; stdout stays machine-clean either
# way (the contract under test). 2z canaries the credential leak-in,
# 12r trips on any spent tokens.
E 'cd /tmp && timeout 30 /usr/local/bin/opencode run --format json -m no-such-provider/no-such-model "say ok" > /tmp/wrapper-run.out 2> /tmp/wrapper-run.err; true'
check_fail "wrapper run from non-project dir: no project-dir refusal" \
    E 'grep -q "cannot be started here" /tmp/wrapper-run.out /tmp/wrapper-run.err'
check_fail "wrapper run: no SECURED banner on stdout" \
    E 'grep -q "SECURED BY" /tmp/wrapper-run.out'

echo ""
echo "--- 12e.4 env_keep scoping: effective env on the RunAs side (issue #679) ---"
# The keep is command-scoped (Defaults!OPK_ENV_CMNDS). visudo proves
# SYNTAX only — a subtly wrong alias (path drift) would break the
# wrapper flow SILENTLY after the next opk update. Three functional arms,
# all observing the environment production observes:
#   positive: wrapper-invoked serve carries OPENCODE_SERVER_PASSWORD
#     across the sudo hop into the opencode-user process —
#     /proc/<pid>/environ is the post-env_reset table sudo exec'd the
#     target with;
#   negative (the narrowing itself): an out-of-alias sudo invocation
#     DROPS the same sentinel — under the pre-#679 global keep it
#     survived, so this arm is the regression pin for the breadth;
#   negative (#935 W5): the CALLER's own DOCKER_HOST sentinel does NOT
#     reach the wrapper serve — the wrapper unsets both socket vars
#     before its execs, so the keep passes only the KIT's own resolved
#     socket (which this daemonless suite never resolves). The pre-#935
#     positive arm asserted exactly the inverted expectation — it
#     codified the leak; the sentinel surviving here is the regression.
# Sentinel values carry no '/' or '%' (env_check strips those on its
# own — the negative arm must discriminate the SCOPING, not env_check)
# and nothing the serve boot parses: DOCKER_HOST is unused without
# in-session container tools, the password is just the auth secret.
# Suite-internal dependencies, named so a fixture change reads as a
# fixture break, not a kit break (#733 round a): the negative arm's
# /usr/bin/env runs only under dev's ALL grant (Dockerfile fixture —
# without it sudo refuses and the check_fail passes vacuously, A3);
# the W5 check_fail is backend-independent (the unset runs on every
# arm; a resolved backend carries the KIT's socket, never the caller
# sentinel — a false red would mean the unset or the re-export order
# broke, not the fixture); the W5 check_fail passes VACUOUSLY when
# the serve never started (empty environ) — the password check above
# reds on the same dead child, the suite fails loudly there; the pgrep
# poll rides TRANSITIVE procps (not
# Dockerfile-pinned — B1 residual, b D1: if the dependency drops, the
# serve still runs but the pid stays empty — the WARN below names the
# pgrep suspect and the environ rows red). Serve budget 45s vs the 30s
# poll: a serve found late in the poll must still be alive at the
# environ read.
check "env_keep scoping: deployed alias names exactly the wrapper exec target (#679)" \
    E 'sudo grep -q "^Cmnd_Alias OPK_ENV_CMNDS = /usr/local/lib/opencode-permissions-kit/bin/opencode \*$" /etc/sudoers.d/opencode-permissions-kit'
check_fail "env_keep scoping: out-of-alias sudo drops DOCKER_HOST (#679)" \
    E 'DOCKER_HOST=e2e-envkeep-neg-dh sudo -u opencode /usr/bin/env | grep -Fx "DOCKER_HOST=e2e-envkeep-neg-dh"'
docker exec -u dev -e OPK_UPDATE_CHECK=0 "$E2E_CONTAINER" \
    sh -c 'cd /tmp && DOCKER_HOST=e2e-envkeep-pos-dh OPENCODE_SERVER_PASSWORD=e2e-envkeep-pw timeout 45 /usr/local/bin/opencode serve --hostname 127.0.0.1 --port 4197 >/tmp/envkeep-serve.out 2>&1' \
    >/dev/null 2>&1 &
E2E_ENVKEEP_JOB=$!
_envkeep_pid=""
for _ in $(seq 1 30); do
    _envkeep_pid="$(E 'sudo pgrep -u opencode -f "serve --hostname 127.0.0.1 --port 4197" | head -1' || true)"
    [ -n "$_envkeep_pid" ] && break
    sleep 1
done
if [ -z "$_envkeep_pid" ]; then
    echo "  ${RED}WARN${NC}  wrapper serve (env_keep probe) pid not found within 30s — environ reads will fail (serve down or still booting under its 45s budget, or the poll's pgrep missing: rides transitive procps, #733 a B1 / b D1 / c E1)"
fi
check "env_keep scoping: wrapper serve carries OPENCODE_SERVER_PASSWORD across sudo (#679)" \
    E "sudo cat /proc/${_envkeep_pid:-none}/environ | tr '\\0' '\\n' | grep -Fx 'OPENCODE_SERVER_PASSWORD=e2e-envkeep-pw'"
check_fail "env_keep scoping: caller DOCKER_HOST never reaches the wrapper serve (#935 W5)" \
    E "sudo cat /proc/${_envkeep_pid:-none}/environ | tr '\\0' '\\n' | grep -Fx 'DOCKER_HOST=e2e-envkeep-pos-dh'"
kill "$E2E_ENVKEEP_JOB" 2>/dev/null || true
E 'sudo pkill -u opencode -f "port 419[7]" >/dev/null 2>&1 || true'

echo ""
echo "--- 12f. uninstall.sh --dry-run (no-op) ---"
E 'bash /usr/local/lib/opencode-permissions-kit/management/uninstall.sh --yes --dry-run' &&
    echo "  ${GREEN}OK${NC}  uninstall --dry-run completed"
check "dry-run: wrapper still exists" E 'test -e /usr/local/bin/opencode'
check "dry-run: library still exists" E 'test -e /usr/local/lib/opencode-permissions-kit'
check "dry-run: /etc/opencode-permissions-kit intact" E 'test -e /etc/opencode-permissions-kit'
check "dry-run: user still exists" E 'id opencode'

echo ""
echo "--- 12g. Audit log ---"
check "log dir exists" \
    E 'sudo test -d /var/log/opencode-permissions-kit'
check "log file exists" \
    E 'sudo test -f /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check "log is root-owned mode 640" \
    E 'test "$(sudo stat -c %U:%a /var/log/opencode-permissions-kit/opencode-permissions-kit.log)" = "root:640"'
check "log dir is root-owned mode 750" \
    E 'test "$(sudo stat -c %U:%a /var/log/opencode-permissions-kit)" = "root:750"'
check "default user can read log file" \
    E 'test -r /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check "install events logged" \
    E 'sudo grep -q "install complete" /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check "update events logged" \
    E 'sudo grep -q "update complete" /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check "binary upgrade events logged" \
    E 'sudo grep -q "opencode binary upgraded" /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check_fail "opencode user cannot read log file" \
    E 'sudo -u opencode test -r /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
check_fail "opencode user cannot enter log dir" \
    E 'sudo -u opencode test -x /var/log/opencode-permissions-kit'

echo ""
echo "--- 12i. Rootless container backend (podman) ---"
# Real-rootless environment test (internal/records/rootless-backend.md). In the
# soft-only model the §9.1 proof flips: containers run as the opencode host
# UID and CAN read the project files (the ddev-working goal) — but the uid_map
# still proves they are NOT real root.
#
# Rootless podman needs nested user namespaces + uidmap. The e2e container runs
# --privileged, which usually suffices, but some runner kernels disallow it.
# If `podman info` fails as the opencode user, every check in this section is
# SKIPped (not failed) so CI stays green.

_rootless_ok=true

# Nested-userns adaptation (only when the OUTER docker is rootless). On such a
# host this container itself runs in a user namespace (uid_map `0 <uid> 1 /
# 1 <n> 65536`), so the kit's default subuid allocation (231072+) is OUTSIDE
# the container's uid map and podman-rootless provisioning's `newuidmap` write
# fails with EPERM. Seeding an in-range range first works because
# setup-container-backend's allocate_range() KEEPS an existing entry. No-op
# on a rootful host, which keeps CI on the kit's true default path.
if [ "$E2E_HOST_LAYOUT" = "rootless" ]; then
    echo "  ${CYAN}Nested userns (rootless host docker) — seeding in-range subuid/subgid${NC}"
    E 'sudo sh -c '\''printf "opencode:4096:60000\n" > /etc/subuid; printf "opencode:4096:60000\n" > /etc/subgid'\'''
    check "12i: in-range subuid/subgid seeded for opencode (nested layout)" \
        E 'grep -q "^opencode:4096:60000$" /etc/subuid && grep -q "^opencode:4096:60000$" /etc/subgid'
fi

# 12i.1 re-apply podman-rootless via config.sh (idempotent re-provision of the
# install-time backend; exercises the config.sh switch path).
if ! E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh --yes container-backend podman-rootless >/tmp/config-backend.log 2>&1'; then
    _rootless_ok=false
    # One row per event (#494 a F2): the log-tail detail rides the skip
    # label — skip() already prints the SKIP row a second echo duplicated.
    skip "12i: backend provisioning failed ($(E 'tail -1 /tmp/config-backend.log' 2>/dev/null || echo unknown))"
fi

# 12i.2 verify install.conf + sudoers state.
if [ "$_rootless_ok" = true ]; then
    check "12i: install.conf records CONTAINER_BACKEND=podman-rootless" \
        E 'grep -q "^CONTAINER_BACKEND=podman-rootless" /etc/opencode-permissions-kit/install.conf'
    check "12i: sudoers has no (opencode:docker) grant" \
        E '! sudo grep -q "opencode:docker" /etc/sudoers.d/opencode-permissions-kit'
    check "12i: sudoers keeps the base (opencode) RunAs" \
        E 'sudo grep -q "(opencode) NOPASSWD" /etc/sudoers.d/opencode-permissions-kit'
fi

# 12i.3 verify podman + subuid/subgid were provisioned by the setup helper.
if [ "$_rootless_ok" = true ]; then
    check "12i: podman installed by setup helper" \
        E 'command -v podman && podman --version'
    check "12i: subuid range allocated for opencode" \
        E 'grep -q "^opencode:" /etc/subuid'
    check "12i: subgid range allocated for opencode" \
        E 'grep -q "^opencode:" /etc/subgid'
fi

# 12i.4 rootless podman usable as the opencode user (nested userns check).
if [ "$_rootless_ok" = true ]; then
    E 'sudo mkdir -p /run/user/$(id -u opencode) && sudo chown opencode:opencode /run/user/$(id -u opencode) && sudo chmod 700 /run/user/$(id -u opencode)'
    if E 'cd /tmp && sudo -u opencode sh -c "XDG_RUNTIME_DIR=/run/user/$(id -u opencode) podman info >/tmp/podman-info.out 2>&1"'; then
        check "12i: rootless podman works as the opencode user (nested userns)" \
            E 'cd /tmp && sudo -u opencode sh -c "XDG_RUNTIME_DIR=/run/user/$(id -u opencode) podman info >/dev/null 2>&1"'
    else
        _rootless_ok=false
        skip "12i: nested user namespaces not available ($(E 'tail -1 /tmp/podman-info.out' 2>/dev/null || echo unknown))"
    fi
fi

# 12i.5 the flipped §9.1 proof — soft-only model: a rootless container CAN
# read the project files (ddev goal), running as the opencode host UID.
if [ "$_rootless_ok" = true ]; then
    # Runs `podman run --rm alpine cat /app/<file>` as the opencode user and
    # greps the container output for <pattern>. Used as the check command so
    # the PASS/FAIL lines are not swallowed by the output pipe.
    container_cat_check() {
        E "cd /tmp && sudo -u opencode sh -c 'XDG_RUNTIME_DIR=/run/user/\$(id -u opencode) podman run --rm -v /var/www/vhosts/test-project:/app alpine:latest cat /app/$2'" | grep -q "$1"
    }
    if E 'cd /tmp && sudo -u opencode sh -c "XDG_RUNTIME_DIR=/run/user/$(id -u opencode) podman pull alpine:latest >/tmp/podman-pull.out 2>&1"'; then
        check "12i: rootless container CAN read .env via bind mount (soft-only, ddev-working goal)" \
            container_cat_check secret123 .env
        check "12i: rootless container CAN read settings.php via bind mount (ddev boots)" \
            container_cat_check hunter2 settings.php
        check "12i: rootless container CAN read index.php via bind mount" \
            container_cat_check "normal source code" index.php
    else
        # The label names the count (#494 a F1, corrected b B1): the
        # tally counts skip EVENTS (1), not the 3 container-read checks
        # behind this site (.env, settings.php, index.php) — the old
        # "+ 2" hand tally had miscounted them all along.
        skip "12i: alpine pull failed — 3 container read checks not run ($(sudo tail -1 /tmp/podman-pull.out 2>/dev/null || echo unknown))"
    fi
fi

# 12i.6 status.sh reports the provisioned podman-rootless backend.
if [ "$_rootless_ok" = true ]; then
    check "12i: status.sh reports the podman-rootless backend" \
        E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -Eq "backend +podman-rootless"'
    check "12i: status.sh reports the podman CLI as installed" \
        E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -Eq "podman CLI +installed"'
fi

# 12i.7 wrapper auto-detect on the podman-CLI path.
if [ "$_rootless_ok" = true ]; then
    E 'sudo tee /var/www/vhosts/test-project/opencode.jsonc > /dev/null <<EOF
{
    "permission": {
        "bash": { "docker *": "allow" }
    }
}
EOF'
    E 'cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode </dev/null 2>&1 | tee /tmp/wrapper-podman.txt | { grep -q "will run with" || true; }' &&
        echo "  ${GREEN}OK${NC}  wrapper podman auto-detection ran"
    check "12i: wrapper podman auto-detect: container tools advisory" \
        E 'grep -q "Container tools enabled by this project" /tmp/wrapper-podman.txt'
    check "12i: wrapper podman auto-detect: no [Y/n] question (removed 0.0.21)" \
        E '! grep -q "? \[Y/n\]" /tmp/wrapper-podman.txt'
    check "12i: wrapper podman auto-detect: accepted -> podman-rootless exec message" \
        E 'grep -q "opencode will run with the podman-rootless backend" /tmp/wrapper-podman.txt'
    check_fail "12i: wrapper podman path does NOT mention the docker group" \
        E 'grep -q "opencode will run with the docker group" /tmp/wrapper-podman.txt'
    check "12i: opencode user NOT in the docker group (rootless grants no group)" \
        E '! id -nG opencode | tr " " "\n" | grep -qx docker'
fi

# 12i.7b issue #81: broad allows in the opencode user's GLOBAL config must
# be detected too — the wrapper evaluates the session's final merged config
# (via `opencode debug config`, as the opencode user from the cwd), not just
# the project file. Flip the global template's denies in place (positions
# kept, credential gates stay after the allows), drop the project opt-in.
if [ "$_rootless_ok" = true ]; then
    E 'sudo cp /home/opencode/.config/opencode/opencode.jsonc /tmp/global-jsonc.bak'
    E 'sudo sed -i "s/\"docker \*\": \"deny\"/\"docker *\": \"allow\"/; s/\"ddev \*\": \"deny\"/\"ddev *\": \"allow\"/" /home/opencode/.config/opencode/opencode.jsonc'
    E 'sudo rm -f /var/www/vhosts/test-project/opencode.jsonc'
    E 'cd /var/www/vhosts/test-project && timeout 20 /usr/local/bin/opencode </dev/null 2>&1 | tee /tmp/wrapper-global.txt | { grep -q "will run with" || true; }' &&
        echo "  ${GREEN}OK${NC}  wrapper global-config detection ran"
    check "12i: global-config allow detected (banner)" \
        E 'grep -q "Container tools enabled by this project" /tmp/wrapper-global.txt'
    check "12i: global-config allow lists docker" \
        E 'grep -q "^    - docker$" /tmp/wrapper-global.txt'
    check "12i: global-config allow lists ddev" \
        E 'grep -q "^    - ddev$" /tmp/wrapper-global.txt'
    check "12i: global-config allow -> podman-rootless exec message" \
        E 'grep -q "opencode will run with the podman-rootless backend" /tmp/wrapper-global.txt'
    # restore the stock global config — later sections (12j leak scan) read it
    E 'sudo cp /tmp/global-jsonc.bak /home/opencode/.config/opencode/opencode.jsonc'
fi

# 12i.8 config.sh container-backend status subcommand.
if [ "$_rootless_ok" = true ]; then
    check "12i: config.sh container-backend status reports podman-rootless" \
        E 'sudo bash /home/dev/repo/files/opencode-permissions-kit-lib/management/config.sh container-backend status 2>&1 | grep -q "podman-rootless"'
fi

# 12i.9 teardown the rootless runtime so section 13's uninstall can remove
# the opencode user (userdel -r fails while storage is live).
if [ "$_rootless_ok" = true ]; then
    E 'cd /tmp && sudo -u opencode sh -c "XDG_RUNTIME_DIR=/run/user/$(id -u opencode) podman system reset --force >/dev/null 2>&1" || true'
    E 'sudo pkill -u opencode 2>/dev/null || true'
    E 'sudo rm -rf /run/user/$(id -u opencode) /home/opencode/.local 2>/dev/null || true'
fi

echo ""
echo "--- 12j. status.sh leak scan (report-only, PROOF-3 H2) ---"
# Scratch copies matching the deny patterns must be reported; a renamed copy
# must stay invisible; and the scan must never touch files outside the
# project roots (no ACL, no delete — report-only).
E 'mkdir -p /tmp/leak-e2e/sub /tmp/leak-e2e-clean && printf "SECRET=1\n" > /tmp/leak-e2e/.env && printf "key\n" > /tmp/leak-e2e/sub/backup.pem && printf "<?php\n" > /tmp/leak-e2e/settings.php && printf "renamed copy\n" > /tmp/leak-e2e/notes.txt'
check "12j: leak scan section is printed" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "Leak scan"'
check "12j: deny-pattern copy in /tmp is reported" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "leak-e2e/.env"'
check "12j: nested deny-pattern copy is reported" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "leak-e2e/sub/backup.pem"'
check "12j: hit counter is shown" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -Eq "[0-9]+ match\(es\)"'
check_fail "12j: renamed copy stays invisible (name tripwire, no DLP)" \
    E '/usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "leak-e2e/notes.txt"'
check_fail "12j: report-only — no ACL is applied outside the roots" \
    E 'getfacl -p /tmp/leak-e2e/.env 2>/dev/null | grep -q "user:opencode"'
check "12j: LEAK_SCAN_DIRS override narrows the scan (clean dir -> no matches)" \
    E 'LEAK_SCAN_DIRS=/tmp/leak-e2e-clean /usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "no matches"'
check_fail "12j: LEAK_SCAN_DIRS override — hits outside the override are not reported" \
    E 'LEAK_SCAN_DIRS=/tmp/leak-e2e-clean /usr/local/lib/opencode-permissions-kit/management/status.sh 2>&1 | grep -q "leak-e2e/.env"'
check "12j: root run logs the finding to the audit log" \
    E 'sudo /usr/local/lib/opencode-permissions-kit/management/status.sh >/dev/null 2>&1; sudo grep -q "leak scan" /var/log/opencode-permissions-kit/opencode-permissions-kit.log'
E 'rm -rf /tmp/leak-e2e /tmp/leak-e2e-clean'

echo ""
echo "--- 12k. OpenChamber hardening (issue #154) ---"
# Opt-in only: the --yes install above must not have written anything.
check_fail "12k: --yes install wrote no /etc/openchamber (opt-in only)" \
    E 'test -e /etc/openchamber'
# Fake the one-click bypass state as the developer, in two stages: binaries
# first (shadow state WITHOUT OpenChamber — 0.0.47a F4), then the settings
# pin (full bypass).
E 'mkdir -p /home/dev/.opencode/bin \
    && printf "fake-binary" > /home/dev/.opencode/bin/opencode \
    && printf "# shim" > /home/dev/.opencode/bin/opencode2'
check "12k: shadow binaries without OpenChamber are not BYPASSED (0.0.47a F4)" \
    E 'opk status 2>&1 | grep OpenChamber | grep -q "not installed"'
E 'mkdir -p /home/dev/.config/openchamber \
    && printf "{\"opencodeBinary\": \"/home/dev/.opencode/bin/opencode\", \"port\": 3000}\n" \
        > /home/dev/.config/openchamber/settings.json'
check "12k: opk status reports BYPASSED" \
    E 'opk status 2>&1 | grep -q "BYPASSED"'
# 0.0.48b W1: the exit contract at a deterministic verdict point — the
# BYPASSED row is an alert (ui_kv_bad), so the full report must exit
# exactly 1, and --short must print exactly one line and exit 1. Pins
# the summary's exit mapping (and the UI_SILENT one-line discipline in
# the installed state) where the verdict state is pinned by the check
# above — rc-dependent `&&` chaining is what broke DD13 (0.0.48b W1).
check "12k: full report carries the alert verdict in its exit code (issue #158)" \
    E 'opk status >/dev/null 2>&1; test $? -eq 1'
check "12k: --short is exactly one line and exits 1 on alerts (issue #158)" \
    E 'opk status --short >/tmp/st-12k-short.log 2>&1; test $? -eq 1 && test "$(grep -c . /tmp/st-12k-short.log)" = 1'
E 'sudo opk openchamber-secure --yes' &&
    echo "  ${GREEN}OK${NC}  opk openchamber-secure completed"
check "12k: policy pin written, pinning the kit wrapper" \
    E 'grep -q "\"opencodeBinary\": \"/usr/local/bin/opencode\"" /etc/openchamber/policy.json'
check "12k: policy pin is root:root 0644" \
    E 'sudo stat -c "%U:%G %a" /etc/openchamber/policy.json | grep -q "^root:root 644$"'
check "12k: bypass binaries removed" \
    E '! test -e /home/dev/.opencode/bin/opencode && ! test -e /home/dev/.opencode/bin/opencode2'
check "12k: settings pin removed, rest of the file kept" \
    E '! grep -q opencodeBinary /home/dev/.config/openchamber/settings.json \
        && grep -q "\"port\": 3000" /home/dev/.config/openchamber/settings.json'
check "12k: opt-in recorded in install.conf" \
    E 'grep -q "^OPENCHAMBER_POLICY=yes$" /etc/opencode-permissions-kit/install.conf'
check "12k: opk status reports secured via policy pin" \
    E 'opk status 2>&1 | grep -q "secured via policy pin"'
check "12k: openchamber-secure is idempotent (re-run exits 0)" \
    E 'sudo opk openchamber-secure --yes >/dev/null 2>&1'
# 0.0.47a F3: a kit-owned symlink at ~/.opencode/bin/opencode is not a
# bypass binary (wrapper guard semantics) — openchamber-secure leaves it
# alone, status shows no leftover note.
E 'ln -s /usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode /home/dev/.opencode/bin/opencode'
E 'sudo opk openchamber-secure --yes >/dev/null 2>&1'
check "12k: kit-owned symlink survives openchamber-secure (0.0.47a F3)" \
    E 'test -L /home/dev/.opencode/bin/opencode'
check "12k: kit-owned symlink is not a leftover (no bypass note)" \
    E '! opk status 2>&1 | grep -q "leftover bypass files present"'
E 'rm -f /home/dev/.opencode/bin/opencode'
# opk update re-applies the pin when the opt-in is recorded: remove the
# policy, run a full update from a repo copy (same pattern as section 11 —
# the local VERSION file makes update.sh treat the copy as the local
# checkout instead of fetching upstream).
E 'rm -rf /tmp/oc-update-test && mkdir -p /tmp/oc-update-test/files \
    && cp -r /home/dev/repo/files/* /tmp/oc-update-test/files/ \
    && echo "9.9.8" > /tmp/oc-update-test/VERSION \
    && sudo rm /etc/openchamber/policy.json \
    && sudo bash /tmp/oc-update-test/files/opencode-permissions-kit-lib/management/update.sh --yes'
check "12k: opk update re-applies the policy pin (opt-in recorded)" \
    E 'test -f /etc/openchamber/policy.json'
# 0.0.47a F1: an admin-extended policy file is never overwritten by the
# update re-apply — the skip is loud, the admin keys survive.
E 'sudo sed -i "s/}$/, \"enterpriseMode\": true }/" /etc/openchamber/policy.json'
check "12k: admin-extended policy staged" \
    E 'grep -q enterpriseMode /etc/openchamber/policy.json'
E 'sudo bash /tmp/oc-update-test/files/opencode-permissions-kit-lib/management/update.sh --yes > /tmp/oc-update-2.log 2>&1'
check "12k: update leaves admin-extended policy untouched (0.0.47a F1)" \
    E 'grep -q enterpriseMode /etc/openchamber/policy.json'
check "12k: update announces the skip" \
    E 'grep -q "left untouched" /tmp/oc-update-2.log'
E 'rm -rf /tmp/oc-update-test /tmp/oc-update-2.log'
# 0.0.47b W3: the install twin of the admin-content gate — a full install
# with the opt-in flag never replaces the divergent file either (the state
# is already staged: admin-extended policy + recorded opt-in).
E 'sudo bash /home/dev/repo/files/install.sh --yes --container-backend podman-rootless --projects /var/www/vhosts --ddev-settings ddev --openchamber-policy yes > /tmp/oc-install-twin.log 2>&1'
check "12k: install twin leaves admin-extended policy untouched (0.0.47b W3)" \
    E 'grep -q enterpriseMode /etc/openchamber/policy.json'
check "12k: install twin announces the skip" \
    E 'grep -q "left untouched" /tmp/oc-install-twin.log'
E 'rm -f /tmp/oc-install-twin.log'
# 0.0.47b W4: the getent failure path — an unresolvable DEFAULT_USER skips
# the leftover scan loudly (rc 0, pin write unaffected); riding: the
# explicit command's announced replacement of the divergent file, asserted
# functionally for the first time (was static-only via 0.0.47a F1).
E 'sudo sed -i "s/^DEFAULT_USER=.*/DEFAULT_USER=oc-nohome/" /etc/opencode-permissions-kit/install.conf'
E 'sudo opk openchamber-secure --yes > /tmp/oc-nohome.log 2>&1'
check "12k: unresolvable home skips the leftover scan loudly (0.0.47b W4)" \
    E 'grep -q "leftover scan skipped" /tmp/oc-nohome.log'
check "12k: openchamber-secure announces replacing divergent content (0.0.47a F1, functional)" \
    E 'grep -q "replacing it" /tmp/oc-nohome.log'
E 'sudo sed -i "s/^DEFAULT_USER=.*/DEFAULT_USER=dev/" /etc/opencode-permissions-kit/install.conf'
E 'rm -f /tmp/oc-nohome.log'
# #482 F17: the install-side WRITE arm (absent file + opt-in) — the
# pin must land atomically with the kit content and root:root 644, no
# staged temp residue (the INSTALL arms above only exercised the skip
# path, #497 a Q8; the update re-apply and openchamber-secure arms
# above write via their own surfaces).
# Runs AFTER the W4 block on purpose: the divergent-content announce
# above needs the admin-extended policy this block replaces.
E 'sudo rm -f /etc/openchamber/policy.json'
E 'sudo bash /home/dev/repo/files/install.sh --yes --container-backend podman-rootless --projects /var/www/vhosts --ddev-settings ddev --openchamber-policy yes > /tmp/oc-install-write.log 2>&1'
check "12k: install writes the policy pin when absent + opt-in (#482 F17)" \
    E 'test "$(cat /etc/openchamber/policy.json)" = "{ \"opencodeBinary\": \"/usr/local/bin/opencode\" }"'
check "12k: install-written pin is root:root 644 (#482 F17)" \
    E 'sudo stat -c "%U:%G %a" /etc/openchamber/policy.json | grep -q "^root:root 644$"'
check "12k: install-written pin leaves no staged temp behind (#482 F17)" \
    E '! ls /etc/openchamber/policy.json.opk-new.* 2>/dev/null'
E 'rm -f /tmp/oc-install-write.log'

echo "--- 12l. Corrupt-binary detection (issue #163) ---"
# The recorded reachability was an update cp killed mid-write: a
# truncated binary with intact mode bits. Recreate the exact shape in
# place (partial bytes over the deployed path, mode untouched), assert
# the counted warn — and NOT the uncounted privilege-unknown row that
# used to paper over a dead wrapper with "All green" — then restore
# and assert the warn is gone. pkill first: a lingering 2.x service
# would hold the old inode (ETXTBSY on the overwrite; same belt as
# install_binary's service stop).
E 'sudo pkill -f "serve --servic[e]" >/dev/null 2>&1; true'
E 'sudo cp /usr/local/lib/opencode-permissions-kit/bin/opencode /tmp/opencode-good.bin'
E 'printf corrupt | sudo tee /usr/local/lib/opencode-permissions-kit/bin/opencode >/dev/null'
check "12l: corrupt binary renders the counted warn row, naming the working repair (#163, 0.0.49a W1)" \
    E 'opk status 2>&1 | grep -q "present but broken.*fix: sudo opk upgrade-opencode"'
check "12l: the privilege-unknown row does not paper over it (#163)" \
    E '! opk status 2>&1 | grep -q "unknown — probe failed"'
E 'sudo cp /tmp/opencode-good.bin /usr/local/lib/opencode-permissions-kit/bin/opencode.tmp'
E 'sudo mv -f /usr/local/lib/opencode-permissions-kit/bin/opencode.tmp /usr/local/lib/opencode-permissions-kit/bin/opencode'
E 'sudo rm -f /tmp/opencode-good.bin'
check "12l: restored binary renders no corrupt warn (#163)" \
    E '! opk status 2>&1 | grep -q "present but broken"'

echo "--- 12m. opk doctor fix (issue #313, increment b) ---"
# A dev-owned declared tree is at-risk under the daemon-uid floor (no
# live daemon userns in this container); doctor fix must offer exactly
# the handover remedy per tree, the piped y executes it through dev's
# sudo, and the re-check converges the tree to opencode ownership. The
# unit suite pins orchestration with stubs only -- a real ownership
# transition to the daemon uid needs root (sandbox limit, see
# test-doctor.sh section 6), so the heal path is pinned HERE.
E 'mkdir -p /var/www/vhosts/doctor-fix/pkg/res/public && echo out >/var/www/vhosts/doctor-fix/pkg/res/public/app.min.js && printf "%s\n" "{\"version\":1,\"containerTrees\":[{\"path\":\"pkg/res/public\",\"note\":\"build outputs\"}]}" >/var/www/vhosts/doctor-fix/opk.json'
check "12m: scan flags the dev-owned declared tree (rc 1)" \
    E 'cd /var/www/vhosts/doctor-fix && opk doctor >/tmp/dfix-scan.log 2>&1; test $? -eq 1 && grep -q "entries at-risk" /tmp/dfix-scan.log'
check "12m: fix --dry-run shows the handover plan, changes nothing" \
    E 'cd /var/www/vhosts/doctor-fix && opk doctor fix --dry-run >/tmp/dfix-dry.log 2>&1; test $? -eq 1 && grep -q "would hand over" /tmp/dfix-dry.log && test "$(stat -c %U /var/www/vhosts/doctor-fix/pkg/res/public/app.min.js)" = "dev"'
check "12m: declined prompt (Enter = default n) hands nothing over" \
    E 'cd /var/www/vhosts/doctor-fix && printf "\n" | opk doctor fix >/tmp/dfix-no.log 2>&1; test $? -eq 1 && test "$(stat -c %U /var/www/vhosts/doctor-fix/pkg/res/public/app.min.js)" = "dev"'
check "12m: confirmed prompt runs the handover (tree -> opencode, fix run rc 0)" \
    E 'cd /var/www/vhosts/doctor-fix && printf "y\n" | opk doctor fix >/tmp/dfix-yes.log 2>&1; _rc=$?; test $_rc -eq 0 && test "$(stat -c %U /var/www/vhosts/doctor-fix/pkg/res/public/app.min.js)" = "opencode" && grep -q "re-check after handover" /tmp/dfix-yes.log'
check "12m: post-fix scan has no at-risk rows (rc 0 or 2)" \
    E 'cd /var/www/vhosts/doctor-fix && opk doctor >/tmp/dfix-after.log 2>&1; _rc=$?; test $_rc -eq 0 -o $_rc -eq 2 && ! grep -q "entries at-risk" /tmp/dfix-after.log'
E 'rm -rf /var/www/vhosts/doctor-fix /tmp/dfix-*.log'

echo "--- 12n. opk doctor detect + handover-me warning (issue #352 / #313 phase 3) ---"
# Real ownership evidence, only buildable with root: an opencode-owned
# artifact on a git-ignored path (D-on-ignored) inside a tracked dir the
# developer also owns -> the MIXED boundary (public/) is proposed with
# the #312 note. The unit suite pins the S arm and orchestration with
# fixture uid_maps; the mixed class needs real second-owner files.
E 'mkdir -p /var/www/vhosts/doctor-det/public/scss /var/www/vhosts/doctor-det/src && cd /var/www/vhosts/doctor-det && git init -q . && printf "public/deps.js\n" >.gitignore && echo body >public/scss/main.scss && echo app >public/deps.js && echo idx >src/index.php'
# #653 W1: the git-heal section's drift rows are counted warns — carry
# the healed .git shape (sticky, 644 config, 755 hooks, no extended
# ACLs) so the detect legs below keep their no-findings rc-0 semantics
# (the consent flow is what they pin, not git-heal findings). The
# container's /var/www/vhosts carries default ACLs (full kit install),
# and a plain git init INHERITS them on config/hooks — the fixture
# must mirror the real heal's full pin sequence, setfacl -b included:
# without it the ACL drift row (correctly) fires, doctor exits 2, and
# the rc-0 legs redden deterministically (#785 a C2).
E 'cd /var/www/vhosts/doctor-det && chmod +t .git && chmod 644 .git/config && chmod 755 .git/hooks'
E 'cd /var/www/vhosts/doctor-det && setfacl -b .git/config .git/hooks'
E 'sudo chown opencode /var/www/vhosts/doctor-det/public/deps.js'
check "12n: detect proposes the mixed boundary (ignored artifact + human sources)" \
    E 'cd /var/www/vhosts/doctor-det && opk doctor detect </dev/null >/tmp/ddet-eof.log 2>&1; test $? -eq 1 && grep -q "candidate      public —" /tmp/ddet-eof.log && grep -q "mixed with human-owned files" /tmp/ddet-eof.log && grep -q "one owner for both" /tmp/ddet-eof.log'
check "12n: declined detect prints the paste snippet, writes nothing" \
    E 'test ! -e /var/www/vhosts/doctor-det/opk.json && grep -qF "{\"path\": \"public\"," /tmp/ddet-eof.log'
check "12n: tracked dev-only dirs are no candidates" \
    E '! grep -q "candidate      src —" /tmp/ddet-eof.log'
# #785 a C2: the dump arms keep their evidence value but no longer own
# the exit — a bare `cat` tail returned rc 0 and turned a failing
# assertion into a PASS (the pre-push e2e runs 3/4 were exactly that
# false green; the archived logs show the marker twice each).
check "12n: consented detect writes a valid opk.json (rc 0)" \
    E 'cd /var/www/vhosts/doctor-det && printf "y\n" | opk doctor detect >/tmp/ddet-y.log 2>&1; test $? -eq 0 && python3 -m json.tool /var/www/vhosts/doctor-det/opk.json >/dev/null && grep -qF "\"path\": \"public\"" /var/www/vhosts/doctor-det/opk.json || { echo "----- 12n consented-detect output (failure evidence):"; cat /tmp/ddet-y.log; false; }'
check "12n: re-detect sees the tree declared, proposes nothing new (rc 0)" \
    E 'cd /var/www/vhosts/doctor-det && opk doctor detect </dev/null >/tmp/ddet-again.log 2>&1; test $? -eq 0 && grep -q "already declared (via public)" /tmp/ddet-again.log || { echo "----- 12n re-detect output (failure evidence):"; cat /tmp/ddet-again.log; false; }'
check "12n: the scan now reports the declared tree at-risk with the guided remedy hint" \
    E 'cd /var/www/vhosts/doctor-det && opk doctor >/tmp/ddet-scan.log 2>&1; test $? -eq 1 && grep -q "entries at-risk" /tmp/ddet-scan.log && grep -qF "fix: opk doctor fix" /tmp/ddet-scan.log'
check "12n: handover me on the declared tree warns before acting (dry run previews it)" \
    E 'cd /var/www/vhosts/doctor-det && opk handover me public --dry-run >/tmp/ddet-ho.log 2>&1; test $? -eq 0 && grep -q "takes back the declared container tree .public." /tmp/ddet-ho.log && grep -q "expect a clean rebuild of its outputs" /tmp/ddet-ho.log && grep -q "would hand over" /tmp/ddet-ho.log'
check "12n: the real handover me takes the tree back, warning and all" \
    E 'cd /var/www/vhosts/doctor-det && opk handover me public >/tmp/ddet-horeal.log 2>&1; test $? -eq 0 && grep -q "takes back the declared container tree .public." /tmp/ddet-horeal.log && test "$(stat -c %U /var/www/vhosts/doctor-det/public/deps.js)" = "dev"'
check "12n: after the takeover the declared tree is at-risk again (the closed loop)" \
    E 'cd /var/www/vhosts/doctor-det && opk doctor >/tmp/ddet-poison.log 2>&1; test $? -eq 1 && grep -q "entries at-risk" /tmp/ddet-poison.log'
check "12n: the at-risk hint stays the guided remedy, not the raw handover command" \
    E 'grep -qF "fix: opk doctor fix" /tmp/ddet-poison.log && ! grep -qF "fix: sudo opk handover opencode" /tmp/ddet-poison.log'
E 'rm -rf /var/www/vhosts/doctor-det /tmp/ddet-*.log'

echo "--- 12o. opk doctor walk-up discovery (issue #353 / #313 phase 4) ---"
# Deployed-layout proof of the walk-up at depth > 0: invoked from a
# subdir, both doctor and the handover-me warning resolve the policy
# root upward (nearest opk.json). The unit pins cover the path logic;
# this proves the DEPLOYED library carries the shared leaf lib
# (sh/path-sane.sh) through install/update.
E 'mkdir -p /var/www/vhosts/doctor-walk/tree/deep'
E 'printf "%s\n" "{\"version\":1,\"containerTrees\":[{\"path\":\"tree\",\"note\":\"outputs\"}]}" >/var/www/vhosts/doctor-walk/opk.json'
E 'echo out >/var/www/vhosts/doctor-walk/tree/app.min.js'
check "12o: scan from a subdir discovers the root and reports it" \
    E 'cd /var/www/vhosts/doctor-walk/tree/deep && opk doctor >/tmp/dwalk-scan.log 2>&1; test $? -eq 1 && grep -qF "project root   /var/www/vhosts/doctor-walk" /tmp/dwalk-scan.log && grep -qF "root via       walk-up from /var/www/vhosts/doctor-walk/tree/deep" /tmp/dwalk-scan.log'
check "12o: the declared tree verdict resolves against the discovered root" \
    E 'grep -q "tree — .* entries at-risk" /tmp/dwalk-scan.log'
check "12o: handover me from inside the declared tree warns via walk-up" \
    E 'cd /var/www/vhosts/doctor-walk/tree/deep && opk handover me . --dry-run >/tmp/dwalk-ho.log 2>&1; test $? -eq 0 && grep -q "takes back the declared container tree .tree." /tmp/dwalk-ho.log'
E 'rm -rf /var/www/vhosts/doctor-walk /tmp/dwalk-*.log'

echo "--- 12p. opk doctor all: multi-project marker scan (issue #354 / #313 phase 5) ---"
# Deployed-layout proof of the fleet scan: two marker projects under one
# scratch tree -- one healthy (its tree handed to the agent user, daemon
# uid = always mapped), one at-risk (dev-owned entries) -- 'doctor all'
# discovers BOTH via their opk.json markers, runs one full scan each and
# aggregates worst-of.
E 'mkdir -p /var/www/vhosts/doctor-all/good/tree /var/www/vhosts/doctor-all/risk/tree'
E 'printf "%s\n" "{\"version\":1,\"containerTrees\":[{\"path\":\"tree\"}]}" >/var/www/vhosts/doctor-all/good/opk.json'
E 'printf "%s\n" "{\"containerTrees\":[\"tree\"]}" >/var/www/vhosts/doctor-all/risk/opk.json'
E 'echo g >/var/www/vhosts/doctor-all/good/tree/out.js'
E 'echo r >/var/www/vhosts/doctor-all/risk/tree/out.js'
E 'mkdir -p /var/www/vhosts/doctor-all/nomark/inner'
E 'opk handover opencode /var/www/vhosts/doctor-all/good/tree >/tmp/dall-ho.log 2>&1'
check "12p: the healthy project's tree is handed over first" \
    E 'grep -q "handover complete" /tmp/dall-ho.log'
check "12p: doctor all scans every marker project, worst-of rc 1" \
    E 'opk doctor all /var/www/vhosts/doctor-all >/tmp/dall.log 2>&1; test $? -eq 1 && grep -q "tree — .* entries at-risk" /tmp/dall.log && grep -q "mapped-safe" /tmp/dall.log && grep -qF "findings       1 project(s) with at-risk findings" /tmp/dall.log'
check "12p: one fresh scan section per project" \
    E 'test "$(grep -c "Doctor — container-tree ownership" /tmp/dall.log)" = 2'
check "12p: a marker-free subtree contributes no project" \
    E 'grep -qF "projects       2 scanned under 1 scan root(s)" /tmp/dall.log'
E 'rm -rf /var/www/vhosts/doctor-all /tmp/dall*.log'

echo ""
echo "--- 12q/#704: git-protection pointer layout — migrate, status, consent, revert ---"
# The O4 integration pass: real git, real opk dispatch as dev+sudo.
# The container rootfs is overlayfs — chattr +i fails here (measured),
# so the nail assertions are BRANCHED: whatever the filesystem answers,
# the corresponding status contract must hold (nailed -> rc 0; unnailed
# -> rc 1 + the row). The kernel mechanics of the nail itself are the
# Phase A harness's domain (issue #704's artifacts, real ext4, both
# sysctl values); this tier pins the kit integration around it.
E 'opk git-protection status >/tmp/gp-status-before.log 2>&1; test $? -eq 1'
check "12q: status (unconfigured) shows the classic row + rc 1" \
    E 'grep -qF "classic .git (unprotected -- the mv .git arm)" /tmp/gp-status-before.log && grep -qF "storage" /tmp/gp-status-before.log'
# #764 topic 2: before the opt-in, the health view counts the open arm
# as one warning naming the enable command (no project rows).
check "12q: opk status counts the not-configured state as a warning (#764)" \
    E 'opk status >/tmp/gp-st-before.log 2>&1; grep -qF "git-protection not configured — every project keeps a classic .git" /tmp/gp-st-before.log'
E 'mkdir -p /var/www/vhosts/gp-adopt && git -C /var/www/vhosts/gp-adopt init -q && printf "gp\n" >/var/www/vhosts/gp-adopt/f.txt && git -C /var/www/vhosts/gp-adopt add f.txt && git -C /var/www/vhosts/gp-adopt -c user.email=t@e.st -c user.name=t commit -qm c1'
E 'sudo opk git-protection on >/tmp/gp-on.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection on completed"
check "12q: storage created as the sibling of the first conf root" \
    E 'test "$(stat -c %U /var/www/gitdirs)" = "dev" && test "$(stat -c %a /var/www/gitdirs)" = "3770"'
check "12q: GITDIR_STORAGE persisted to install.conf" \
    E 'grep -qx "GITDIR_STORAGE=/var/www/gitdirs" /etc/opencode-permissions-kit/install.conf'
check "12q: perm-check migrated — .git is a pointer file" \
    E 'test -f /var/www/vhosts/perm-check/.git && grep -qF "gitdir: /var/www/gitdirs/perm-check.git" /var/www/vhosts/perm-check/.git'
check "12q: developer git green through the pointer" \
    E 'git -C /var/www/vhosts/perm-check status --porcelain >/dev/null'
check "12q: agent git green through the pointer" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check status --porcelain >/dev/null'
check "12q: relocated gitdir carries the sticky heal shape" \
    E 'test -k /var/www/gitdirs/perm-check.git && test "$(stat -c %U /var/www/gitdirs/perm-check.git/config)" = "dev"'
# #840: the migration heal arms the default-ACL birth net (the real
# two-uid adopt path — the unit suite runs unprivileged); hooks stays
# deliberately un-armed behind the pins (getfacl -d prints nothing on
# an un-armed dir).
check "12q: relocated gitdir carries the birth net (default ACLs, #840)" \
    E 'sudo getfacl -d -p /var/www/gitdirs/perm-check.git 2>/dev/null | grep -q "^group:opencode:rwx"'
check "12q: adopted hooks dir stays un-armed (pin ordering, #840)" \
    E '! sudo getfacl -d -p /var/www/gitdirs/perm-check.git/hooks 2>/dev/null | grep -q "^group:opencode:"'
check "12q: status rows are nail-state honest (branched: overlayfs degrades)" \
    E 'if lsattr /var/www/vhosts/perm-check/.git 2>/dev/null | awk "{print \$1}" | grep -q i; then opk git-protection status >/tmp/gp-status.log 2>&1; test $? -eq 0 && grep -qF "pointer + nailed" /tmp/gp-status.log; else opk git-protection status >/tmp/gp-status.log 2>&1; test $? -eq 1 && grep -qF "pointer, NOT nailed" /tmp/gp-status.log; fi'
check "12q: the on-run named the nail degradation loud when it happened" \
    E 'if grep -q "pointer + nailed" /tmp/gp-status.log; then true; else grep -qF "stays UNNAILED" /tmp/gp-on.log; fi'
# #764 topic 2: the one-command health view carries the layout — ON
# with the adopted count and no classic row left.
check "12q: opk status carries the Git protection section — ON, no classic row left (#764)" \
    E 'opk status >/tmp/gp-st-section.log 2>&1; grep -qF "git-protection ON — " /tmp/gp-st-section.log && ! grep -qF "classic .git (unprotected" /tmp/gp-st-section.log'
# #764 topic 1: a project NESTED below the root is stored as
# <parent>-<basename>.git (one directly under the root keeps its
# basename — perm-check and gp-adopt above).
# #840 leg 1: the adopt-arms-by-construction pin — the source .git is
# STRIPPED of every default ACL first (the adopted-from-outside shape:
# the net can only come from the migration heal, not the carry). The
# strip runs as ROOT: the creation commit fired the post-index-change
# heal, which already chowned .git/index + .git/HEAD to the agent
# user, and setfacl needs ownership.
E 'mkdir -p /var/www/vhosts/gp-nest/gp-nested && git -C /var/www/vhosts/gp-nest/gp-nested init -q && git -C /var/www/vhosts/gp-nest/gp-nested -c user.email=t@e.st -c user.name=t commit -q --allow-empty -m c1 && sudo setfacl -R -b /var/www/vhosts/gp-nest/gp-nested/.git'
E 'sudo opk git-protection adopt /var/www/vhosts/gp-nest/gp-nested >/tmp/gp-adopt-nest.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection adopt (nested project) completed"
check "12q: a nested project is stored as <parent>-<basename>.git (#764)" \
    E 'grep -qF "gitdir: /var/www/gitdirs/gp-nest-gp-nested.git" /var/www/vhosts/gp-nest/gp-nested/.git && git -C /var/www/vhosts/gp-nest/gp-nested status --porcelain >/dev/null'
# #840 leg 1: the stripped source .git landed ARMED — the migration
# heal armed it by construction (no baseline, no carry: the strip
# above removed every default ACL pre-adopt).
check "12q: adopt arms the birth net on a stripped source gitdir (#840)" \
    E 'sudo getfacl -d -p /var/www/gitdirs/gp-nest-gp-nested.git 2>/dev/null | grep -q "^group:opencode:rwx" && sudo getfacl -d -p /var/www/gitdirs/gp-nest-gp-nested.git/refs 2>/dev/null | grep -q "^group:opencode:rwx"'
# #853: a checked-out submodule's .git FILE (gitdir:
# ../../.git/modules/<name>, plus the module's relative core.worktree)
# must follow the moved gitdir — pre-fix, verify died on the dangling
# gitfile and the parent rolled back to classic.
# The file:// URL forces git's pack transport: a plain local path would
# hardlink the objects into the module gitdir (the local clone
# transport) and trip the storage heal's hardlink census by design
# (#1171) — the fixture must hand the migration a clean gitdir.
E 'mkdir -p /tmp/gp-sub-src && git -C /tmp/gp-sub-src init -q && printf s >/tmp/gp-sub-src/f.txt && git -C /tmp/gp-sub-src add f.txt && git -C /tmp/gp-sub-src -c user.email=t@e.st -c user.name=t commit -qm c1'
E 'mkdir -p /var/www/vhosts/gp-submod && git -C /var/www/vhosts/gp-submod init -q && git -C /var/www/vhosts/gp-submod -c protocol.file.allow=always -c user.email=t@e.st -c user.name=t submodule add -q file:///tmp/gp-sub-src vendor/pkg && git -C /var/www/vhosts/gp-submod -c user.email=t@e.st -c user.name=t commit -qm submod'
E 'sudo opk git-protection adopt /var/www/vhosts/gp-submod >/tmp/gp-adopt-submod.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection adopt (submodule project) completed"
check "12q: a submodule project migrates — the module gitfile re-pointed, git green (#853)" \
    E 'grep -qF "gitdir: /var/www/gitdirs/gp-submod.git/modules/vendor/pkg" /var/www/vhosts/gp-submod/vendor/pkg/.git && git -C /var/www/vhosts/gp-submod status --porcelain >/dev/null && git -C /var/www/vhosts/gp-submod submodule status >/dev/null'
check "12q: the submodule gitfile renders as a submodule registration row, never nailed (#853)" \
    E 'opk git-protection status >/tmp/gp-status-submod.log 2>&1; grep -qF "submodule registration: /var/www/vhosts/gp-submod/vendor/pkg" /tmp/gp-status-submod.log && ! sudo lsattr /var/www/vhosts/gp-submod/vendor/pkg/.git 2>/dev/null | awk "{print \$1}" | grep -q i'
# #906: the user-visible symptom — after adoption `opk status` must
# carry NO heal-drift rows for the module gitdir (sticky, config/hooks
# write legs) and no birth-net-off row, and the storage holds the
# contract on disk: container, intermediate and gitdir pinned tight
# (no group write, sticky), config 644, hooks 755-in-practice. The
# FIRST leg is the positive anchor, keyed to the DRIFT SECTION's own
# row (the gitdir-ACLs line the drift loop renders per resolved
# module gitdir) at the module gitdir's FULL identity, END-ANCHORED
# on the row's field boundary ("pkg —"): a substring, same-prefix or
# deeper co-enumerated entry renders "<path>/x —" and cannot satisfy
# it (round-b M1, round-c S3, round-d S2 shapes: looser anchors pass
# while the drift enumeration never ran or named another entry).
check "12q: the adopted module gitdir holds the heal contract — no drift rows, pinned tight (#906)" \
    E 'sudo opk status >/tmp/gp-status-906.log 2>&1; grep "gitdir ACLs" /tmp/gp-status-906.log | grep -q "gp-submod.git/modules/vendor/pkg —" && ! grep "gp-submod.git/modules" /tmp/gp-status-906.log | grep -q "heal drift" && ! grep "gp-submod.git/modules" /tmp/gp-status-906.log | grep -q "MISSING" && stat -c %A /var/www/gitdirs/gp-submod.git/modules | grep -q "r-t$" && stat -c %A /var/www/gitdirs/gp-submod.git/modules/vendor | grep -q "r-t$" && stat -c %A /var/www/gitdirs/gp-submod.git/modules/vendor/pkg | grep -q "r-t$" && [ "$(stat -c %a /var/www/gitdirs/gp-submod.git/modules/vendor/pkg/config)" = 644 ] && { [ "$(stat -c %a /var/www/gitdirs/gp-submod.git/modules/vendor/pkg/hooks)" = 755 ] || [ "$(stat -c %a /var/www/gitdirs/gp-submod.git/modules/vendor/pkg/hooks)" = 2755 ]; }'
E 'sudo opk git-protection revert /var/www/vhosts/gp-submod >/tmp/gp-revert-submod.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection revert (submodule project) completed"
check "12q: revert walks the module gitfile back to the classic path (#853)" \
    E 'test -d /var/www/vhosts/gp-submod/.git && grep -qF "gitdir: /var/www/vhosts/gp-submod/.git/modules/vendor/pkg" /var/www/vhosts/gp-submod/vendor/pkg/.git && git -C /var/www/vhosts/gp-submod status --porcelain >/dev/null'
# #756 D4: the dev-drop's env HOME hop (#754 b D4). A HOME-preserving
# sudo makes the dev-side git resolve ROOT's gitconfig; a 000-mode
# /root/.gitconfig kills every such leg. Root itself bypasses mode
# bits (CAP_DAC_OVERRIDE), so planting the file endangers ONLY the
# dropped-user leg -- if the hop ever disappears from _gp_devgit,
# adopt's verify leg dies here and the row reddens.
E 'sudo sh -c "printf \"[core]\n\" >/root/.gitconfig && chmod 000 /root/.gitconfig"'
E 'mkdir -p /var/www/vhosts/gp-home && git -C /var/www/vhosts/gp-home init -q && git -C /var/www/vhosts/gp-home -c user.email=t@e.st -c user.name=t commit -q --allow-empty -m c1'
E 'sudo opk git-protection adopt /var/www/vhosts/gp-home >/tmp/gp-adopt-home.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  adopt through a 000 /root/.gitconfig completed"
check "12q: adopt verifies through a 000 /root/.gitconfig (the env HOME hop, #756 D4)" \
    E 'test -f /var/www/vhosts/gp-home/.git && grep -qF "gitdir: /var/www/gitdirs/gp-home.git" /var/www/vhosts/gp-home/.git && git -C /var/www/vhosts/gp-home status --porcelain >/dev/null'
E 'sudo rm -f /root/.gitconfig'
# The adopt hint (hooks are on since 2c): silent on the ADOPTED tree,
# still advertising on a classic one.
check "12q: no adopt hint on the adopted tree (self-silencing)" \
    E 'cd /var/www/vhosts/perm-check && git checkout -q -b gp-post 2>/tmp/gp-hint.log && ! grep -q "opk git-protection" /tmp/gp-hint.log'
E 'git -C /var/www/vhosts/perm-check checkout -q main 2>/dev/null || git -C /var/www/vhosts/perm-check checkout -q master 2>/dev/null || true'
# The update consent: with the feature enabled, a full update runs the
# recurring reheal+adopt+nail pass inside its phases (checkout-shaped
# copy of the repo files, the section-11 discipline). #779: the
# adopted storage entry arrives DRIFTED (root-owned group-writable
# config, sticky bit gone) — the pass must walk it back through the
# current heal contract. #840 leg 2: the drift includes a stripped
# birth net (setfacl -R -b) — the reheal must re-arm it (the
# strip -> update -> armed closure).
E 'sudo chown root /var/www/gitdirs/perm-check.git/config && sudo chmod 666 /var/www/gitdirs/perm-check.git/config && sudo chmod -t /var/www/gitdirs/perm-check.git && sudo chown root /var/www/gitdirs/perm-check.git/index && sudo setfacl -R -b /var/www/gitdirs/perm-check.git'
E 'rm -rf /tmp/gp-update-test && mkdir -p /tmp/gp-update-test/files && cp -r /home/dev/repo/files/* /tmp/gp-update-test/files/ && echo "9.9.9" >/tmp/gp-update-test/VERSION'
E 'sudo bash /tmp/gp-update-test/files/opencode-permissions-kit-lib/management/update.sh --yes >/tmp/gp-update.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  update with git-protection enabled completed"
check "12q: the enabled update runs the reheal+adopt+nail pass" \
    E 'grep -qF "git-protection: enabled — running the reheal + adopt + nail pass" /tmp/gp-update.log'
check "12q: GITDIR_STORAGE survives the update's install.conf re-stamp" \
    E 'grep -qx "GITDIR_STORAGE=/var/www/gitdirs" /etc/opencode-permissions-kit/install.conf'
check "12q: #779 — the enabled update re-applies the gitdir heal to existing storage entries" \
    E 'test "$(stat -c %U /var/www/gitdirs/perm-check.git/config)" = "dev" && test "$(stat -c %a /var/www/gitdirs/perm-check.git/config)" = "644" && test -k /var/www/gitdirs/perm-check.git && test "$(stat -c %U /var/www/gitdirs/perm-check.git/index)" = "opencode"'
check "12q: #840 — the reheal re-arms the stripped birth net (strip -> update -> armed)" \
    E 'sudo getfacl -d -p /var/www/gitdirs/perm-check.git 2>/dev/null | grep -q "^group:opencode:rwx" && ! sudo getfacl -d -p /var/www/gitdirs/perm-check.git/hooks 2>/dev/null | grep -q "^group:opencode:"'
# The manual walk-back for one project; the blanket revert rides the
# uninstall below (its --yes accepts the default-yes offer).
E 'sudo opk git-protection revert /var/www/vhosts/perm-check >/tmp/gp-revert.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection revert completed"
check "12q: revert walks perm-check back to the classic layout" \
    E 'test -d /var/www/vhosts/perm-check/.git && git -C /var/www/vhosts/perm-check status --porcelain >/dev/null'
check "12q: gp-adopt stays adopted (the blanket revert rides the uninstall below)" \
    E 'test -f /var/www/vhosts/gp-adopt/.git && grep -qF "gitdir: /var/www/gitdirs/gp-adopt.git" /var/www/vhosts/gp-adopt/.git'
# #764 (maintainer decision): a recorded decline never blocks the
# explicit command — `on` derives the default storage past a
# GITDIR_STORAGE=none marker and persists the path over it. The marker
# is planted by hand (the update question is interactive-only).
E 'sudo sed -i "s|^GITDIR_STORAGE=.*|GITDIR_STORAGE=none|" /etc/opencode-permissions-kit/install.conf'
E 'sudo opk git-protection on >/tmp/gp-on-declined.log 2>&1' &&
    echo "  ${GREEN}OK${NC}  opk git-protection on over a declined marker completed"
check "12q: on replaces a GITDIR_STORAGE=none marker and migrates (#764)" \
    E 'grep -qx "GITDIR_STORAGE=/var/www/gitdirs" /etc/opencode-permissions-kit/install.conf && grep -qF "this run enables it" /tmp/gp-on-declined.log && test -f /var/www/vhosts/perm-check/.git && grep -qF "gitdir: /var/www/gitdirs/perm-check.git" /var/www/vhosts/perm-check/.git'

# --- 12q/#777: the git-heal sweeps see POINTER-FILE checkouts ---
# The live incident this issue reports: on a fully adopted host both
# sweeps matched only directory-shaped .git — `opk git-heal on` healed
# nothing (fail-open success banner) and `status` rendered no lockout
# while the agent was locked out of the storage gitdirs. perm-check is
# adopted RIGHT NOW (the declined-marker `on` above re-migrated it) and
# the heal hooks are on since 2c — the exact production shape. A fake
# relative (submodule-form) pointer rides along: skipped loudly, never
# healed into .git/modules (fs-baseline developer pin).
E 'mkdir -p /var/www/vhosts/perm-check/pt-sub && printf "gitdir: ../.git/modules/sub\n" >/var/www/vhosts/perm-check/pt-sub/.git'
E 'sudo chown root /var/www/gitdirs/perm-check.git/index'
check "12q: the root-owned storage index is the #777 lockout state" \
    E 'test "$(stat -c %U /var/www/gitdirs/perm-check.git/index)" = "root"'
check "12q: #777 — git-heal on heals the pointer checkout's storage gitdir" \
    E 'sudo opk git-heal on >/tmp/gh-pt-on.log 2>&1 && grep -qF "operand set re-pinned for /var/www/gitdirs/perm-check.git" /tmp/gh-pt-on.log && test "$(stat -c %U /var/www/gitdirs/perm-check.git/index)" = "opencode" && grep -qF "gitdir=/var/www/gitdirs/perm-check.git" /usr/local/lib/opencode-permissions-kit/git-heal/heal.log'
check "12q: #777 — the relative (submodule-form) pointer is skipped loudly" \
    E 'grep -qF "skip (pointer): relative target (submodule form" /tmp/gh-pt-on.log && ! grep -q "heal.*modules/sub" /usr/local/lib/opencode-permissions-kit/git-heal/heal.log'
check "12q: #777 — agent git is green through the healed pointer checkout" \
    E 'sudo -u opencode -H git -C /var/www/vhosts/perm-check add existing-file.txt'
check "12q: #777/#782 — status names the resolved storage gitdir in its lockout rows" \
    E 'sudo chown root /var/www/gitdirs/perm-check.git/index && sudo opk git-heal status >/tmp/gh-pt-st.log 2>&1 && grep -qF "lockout (transient — the next developer git operation heals it):" /tmp/gh-pt-st.log && grep -qF "/var/www/gitdirs/perm-check.git/index is root-owned" /tmp/gh-pt-st.log && grep -qF "git-heal: fix all lockouts with:" /tmp/gh-pt-st.log && grep -qF "sudo opk git-heal on" /tmp/gh-pt-st.log'
check "12q: #777 — opk status renders the same resolved-path lockout row" \
    E 'opk status >/tmp/gh-pt-stsec.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git/index is root-owned (transient —" /tmp/gh-pt-stsec.log'
check "12q: #777 — opk doctor classifies the pointer checkout through the storage gitdir" \
    E 'opk doctor /var/www/vhosts/perm-check >/tmp/gh-pt-dr.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git/index is root-owned (transient —" /tmp/gh-pt-dr.log'
# #653 W1: heal-drift and planted-content rows on the RESOLVED storage
# gitdir (plant → observe → restore inside one E arm; opk status exits
# 2 on the warning rows, so the check observes grep's rc, not status's).
check "12q: #653 W1 — status reports heal drift on the resolved storage gitdir" \
    E 'sudo chmod -t /var/www/gitdirs/perm-check.git && opk status >/tmp/gh-pt-drift.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git — sticky bit missing on the gitdir" /tmp/gh-pt-drift.log; _rc=$?; sudo chmod +t /var/www/gitdirs/perm-check.git; test $_rc -eq 0'
check "12q: #653 W1 — doctor reports the same drift row for the pointer project" \
    E 'sudo chmod -t /var/www/gitdirs/perm-check.git && opk doctor /var/www/vhosts/perm-check >/tmp/gh-pt-ddrift.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git — sticky bit missing on the gitdir" /tmp/gh-pt-ddrift.log; _rc=$?; sudo chmod +t /var/www/gitdirs/perm-check.git; test $_rc -eq 0'
check "12q: #653 W1 — status reports planted non-sample hook content" \
    E 'sudo touch /var/www/gitdirs/perm-check.git/hooks/planted && opk status >/tmp/gh-pt-plant.log 2>&1; grep -qF "non-sample entries in /var/www/gitdirs/perm-check.git/hooks" /tmp/gh-pt-plant.log; _rc=$?; sudo rm -f /var/www/gitdirs/perm-check.git/hooks/planted; test $_rc -eq 0'
# #653 W2: the folded group-access leg — a 1700 tamper on the storage
# gitdir (sticky KEPT, group rwx + setgid dropped, the PR #785 round-a
# B2 shape) surfaces on both surfaces (plant → observe → restore).
check "12q: #653 W2 — status reports the 1700 group-access tamper" \
    E 'sudo chmod 1700 /var/www/gitdirs/perm-check.git && opk status >/tmp/gh-w2-grp.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git — group access/setgid missing on the gitdir" /tmp/gh-w2-grp.log; _rc=$?; sudo chmod 3770 /var/www/gitdirs/perm-check.git; test $_rc -eq 0'
check "12q: #653 W2 — doctor reports the same group-access row" \
    E 'sudo chmod 1700 /var/www/gitdirs/perm-check.git && opk doctor /var/www/vhosts/perm-check >/tmp/gh-w2-grpd.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git — group access/setgid missing on the gitdir" /tmp/gh-w2-grpd.log; _rc=$?; sudo chmod 3770 /var/www/gitdirs/perm-check.git; test $_rc -eq 0'
# #653 W2 check 3: a planted repo-scope key on the resolved storage
# gitdir's config (the agent-writable surface the issue names).
check "12q: #653 W2 — status reports a planted repo-config key" \
    E 'git --git-dir=/var/www/gitdirs/perm-check.git config core.fsmonitor /usr/bin/false && opk status >/tmp/gh-w2-key.log 2>&1; grep -qF "suspicious repo-config keys in /var/www/gitdirs/perm-check.git/config:" /tmp/gh-w2-key.log && grep -qF "core.fsmonitor" /tmp/gh-w2-key.log; _rc=$?; git --git-dir=/var/www/gitdirs/perm-check.git config --unset core.fsmonitor; test $_rc -eq 0'
# #653 W2 check 4: worktree registration arms over the ADOPTED project
# (storage layout — the relaxed contract) and a fresh CLASSIC repo
# (strict). The storage side first: a dev-created worktree must stay
# quiet (the #779 re-heal leaves the storage subtree group-writable by
# design), a swapped .git POINTER FILE (the fs-baseline 567-573
# residual) must surface through the back-reference row.
E 'git -C /var/www/vhosts/perm-check worktree add -q e2ewt -b e2ewtb 2>/dev/null'
check "12q: #653 W2 — a storage-layout worktree stays quiet (relaxed contract)" \
    E 'opk status >/tmp/gh-w2-wt.log 2>&1; ! grep -qF "/var/www/gitdirs/perm-check.git/worktrees/e2ewt" /tmp/gh-w2-wt.log'
check "12q: #653 W2 — a swapped worktree pointer renders the back-reference row" \
    E 'printf "gitdir: /var/www/gitdirs/perm-check.git\n" >/var/www/vhosts/perm-check/e2ewt/.git && opk status >/tmp/gh-w2-sw.log 2>&1; grep -qF "/var/www/gitdirs/perm-check.git/worktrees/e2ewt — its worktree'"'"'s .git does not" /tmp/gh-w2-sw.log; _rc=$?; printf "gitdir: /var/www/gitdirs/perm-check.git/worktrees/e2ewt\n" >/var/www/vhosts/perm-check/e2ewt/.git; test $_rc -eq 0'
E 'git -C /var/www/vhosts/perm-check worktree remove --force e2ewt >/dev/null 2>&1'
# The classic side: a fresh repo + worktree, healed to the classic
# contract, quiet first — then a group-writable registration pointer.
# The heal mirrors the real baseline's FULL pin sequence incl.
# setfacl -b (#785 a C2): the container's /var/www/vhosts carries
# default ACLs, and a plain git init inherits them on config/hooks and
# the registration files — without the strip the strict ACL leg
# (correctly) fires and the quiet arm reddens.
E 'mkdir -p /var/www/vhosts/wt2-cl && git -C /var/www/vhosts/wt2-cl init -q -b main && git -C /var/www/vhosts/wt2-cl -c user.email=t@e -c user.name=t commit -q --allow-empty -m x && git -C /var/www/vhosts/wt2-cl worktree add -q wt -b clwb'
E 'chmod 3770 /var/www/vhosts/wt2-cl/.git && chmod 644 /var/www/vhosts/wt2-cl/.git/config && chmod 755 /var/www/vhosts/wt2-cl/.git/hooks && chmod 3770 /var/www/vhosts/wt2-cl/.git/worktrees && chmod 644 /var/www/vhosts/wt2-cl/.git/worktrees/wt/commondir /var/www/vhosts/wt2-cl/.git/worktrees/wt/gitdir && setfacl -b /var/www/vhosts/wt2-cl/.git/config /var/www/vhosts/wt2-cl/.git/hooks /var/www/vhosts/wt2-cl/.git/worktrees/wt/commondir /var/www/vhosts/wt2-cl/.git/worktrees/wt/gitdir'
check "12q: #653 W2 — a classic worktree at the healed contract stays quiet" \
    E 'opk status >/tmp/gh-w2-cl.log 2>&1; ! grep -qF "/var/www/vhosts/wt2-cl/.git/worktrees/wt" /tmp/gh-w2-cl.log'
check "12q: #653 W2 — a classic registration pointer renders its drift row" \
    E 'chmod 664 /var/www/vhosts/wt2-cl/.git/worktrees/wt/gitdir && opk status >/tmp/gh-w2-clg.log 2>&1; grep -qF "/var/www/vhosts/wt2-cl/.git/worktrees/wt/gitdir — group-writable" /tmp/gh-w2-clg.log; _rc=$?; chmod 644 /var/www/vhosts/wt2-cl/.git/worktrees/wt/gitdir; test $_rc -eq 0'
E 'rm -rf /var/www/vhosts/wt2-cl /var/www/vhosts/perm-check/pt-sub /tmp/gh-pt-*.log /tmp/gh-w2-*.log'
E 'rm -rf /tmp/gp-update-test /tmp/gp-*.log'

echo ""
echo "--- 12r. LLM hygiene tripwire: the suite burned zero LLM tokens ---"
# The wrapper `run` arm (12e.3) prompts opencode. These rows prove the
# whole suite made NO real model call: the wrapper identity's usage
# stats must read zero tokens at suite end, on BOTH pinned generations
# (the e2e-1x lane runs static 1.19.6). 1.x renders a boxed table whose
# COST & TOKENS section always carries Input/Output/Cache rows — zero
# state: each value reads 0; a real call reds via its nonzero figures.
# 2.x renders either "no activity in this range" (fresh DB) or a `0
# tokens` summary figure; any nonzero figure reds. A stats-output drift
# that renders neither generation's shape reds the visibility row
# loudly instead of passing green.
E '/usr/local/bin/opencode stats >/tmp/llm-tripwire.out 2>&1 || true'
check "12r tripwire: stats output shape recognized (visibility)" \
    E 'grep -qE "no activity in this range|OVERVIEW|[0-9.]+[a-z]? tokens?" /tmp/llm-tripwire.out'
check "12r tripwire: exactly 0 tokens burned (no real LLM call)" \
    E 'f=/tmp/llm-tripwire.out; if grep -q "COST & TOKENS" "$f"; then grep -E "^│(Input|Output|Cache (Read|Write))" "$f" | grep -q . && ! grep -E "^│(Input|Output|Cache (Read|Write))" "$f" | grep -qvE " 0 │$"; else grep -q "no activity in this range" "$f" || grep -oE "[0-9.]+[a-z]? tokens" "$f" | grep -q "^0 tokens$"; fi'

echo ""
echo "--- 13. Uninstall & cleanup verification ---"
E 'bash /usr/local/lib/opencode-permissions-kit/management/uninstall.sh --yes' &&
    echo "  ${GREEN}OK${NC}  uninstall.sh completed"
check_fail "Wrapper removed" E 'test -e /usr/local/bin/opencode'
# #681 site 4: the cli loop's own row — both suites asserted only the
# wrapper, so a cli-loop-only regression (un_cli_remove never running,
# un_link_owned broken for the opk name) would have shipped green.
check_fail "CLI dispatcher (opk) removed" E 'test -e /usr/local/bin/opk'
check_fail "Library removed" E 'test -e /usr/local/lib/opencode-permissions-kit'
check_fail "Sudoers removed" E 'test -e /etc/sudoers.d/opencode-permissions-kit'
check_fail "/etc/opencode-permissions-kit removed" E 'test -e /etc/opencode-permissions-kit'
check_fail "Umask removed" E 'test -e /etc/profile.d/opencode-permissions-kit-umask.sh'
check_fail "opencode user removed" E 'id opencode'
check_fail "opencode usergroup removed (died with the user)" E 'getent group opencode'
check_fail "developer no longer in the opencode group" E 'id dev | grep -q opencode'
check_fail "/run/opencode-permissions-kit removed" E 'test -e /run/opencode-permissions-kit'
check_fail "router-port sysctl file removed" E 'test -e /etc/sysctl.d/99-ddev-rootless.conf'
check_fail "openchamber policy pin removed (issue #154)" E 'test -e /etc/openchamber/policy.json'
check_fail "Project ACLs cleaned" E 'getfacl -p /var/www/vhosts/test-project/.env 2>/dev/null | grep -q "user:opencode"'
check_fail "Audit log removed" E 'test -e /var/log/opencode-permissions-kit'

# Issue #74: the kit handed .ddev/, the typo3 settings dir (and for
# bootstrap projects the root) to the opencode user, and agent/ddev runs
# created opencode-owned files on top. After uninstall (and userdel!)
# everything kit-owned under the registered roots must belong to the
# developer again — userdel already orphaned the uid, so this proves the
# numeric-id revert works on orphaned files.
check "13a: project .ddev ownership reverted to the developer" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/.ddev)" = "dev"'
check "13a: ownership revert recurses into the .ddev tree" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/.ddev/config.yaml)" = "dev"'
check "13a: typo3 settings dir ownership reverted to the developer" \
    E 'test "$(stat -c %U /var/www/vhosts/test-project/config/system)" = "dev"'
check "13a: project group reverted to the developer's login group" \
    E 'test "$(stat -c %G /var/www/vhosts/test-project/.ddev)" = "dev"'
# #704: the uninstall's default-yes revert offer walked the adopted
# project back to the classic layout before the library went, and the
# storage directory stays as the documented manual-cleanup leftover.
check "13a: git-protection reverted gp-adopt to classic .git (uninstall --yes)" \
    E 'test -d /var/www/vhosts/gp-adopt/.git'
check "13a: git-protection reverted the nested gp-nested to classic .git (#764)" \
    E 'test -d /var/www/vhosts/gp-nest/gp-nested/.git'
check "13a: the git-protection storage dir stays (documented leftover)" \
    E 'test -d /var/www/gitdirs'

e2e_finish
