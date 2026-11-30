# Default ACLs — the storage birth net, the umask map, effective-write detection

> Status: **CURRENT** (living mechanism reference). Decided in
> [issue #836](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/836)
> (root-cause analysis + three revision rounds, 2026-11-29; the detection
> adaptation shipped in its PR — status-core.sh / doctor-core.sh, the
> `gitdir ACLs` info row and the effective-write legs), CODIFIED by
> [issue #840](https://github.com/steffenmaechtel/opencode-permissions-kit/issues/840)
> (2026-11-30: the gitdir heal arms the template at adoption and
> re-arms on every update; heal-index-head repairs refs/heads dirs at
> dev git-op time; the status/doctor row flips — presence is the
> designed norm, absence warns). This record is
> the in-repo home of the measured mechanisms so a session greping
> "Default ACLs", "birth net", "umask override" or "ACL mask" finds the
> WHY without reconstructing the issue timeline. The issues carry the
> full lab narrative (getfacl dumps, heal.log excerpts, commit hashes).

## 1. The problem this answers

`opk status` / `opk doctor` warned `heal drift … config — extended ACLs
present` on storage gitdirs, flapping: green after every
`sudo opk update`, red again after the next `git config` rewrite — with
nothing effectively writable. Root cause below; the fix keys detection on
EFFECTIVE write instead of ACL presence.

## 2. The mechanisms (every claim measured on this host or sandbox-replicated)

**POSIX: a default ACL is a per-directory umask override.** When the
parent dir carries a default ACL, the umask is IGNORED at object
creation: the new object's permissions are default ACL ∩ requested mode.
A dir born under the kit's template at umask 022 comes out
`drwxrwxr-x` (group-write!), a file `664`; without the template the same
births are `755` / `644`. New subdirs inherit BOTH an access ACL and
their own default copy — the template self-propagates through the tree
without any kit run. (Pinned in tests/unit/test-status-core.sh, the #836
mechanism arms.)

**Linux: the mode's group bits ARE the ACL mask.** The kernel stores the
ACL mask in st_mode's group bits, so `stat -c %A` shows every effective
grant an ACL file carries — nothing effective can hide from the mode
string. This is the foundation of the effective-write detection.
Consequences, all measured:

- `chmod 644` on an ACL-carrying file fixes user/other bits and the
  MASK (to `r--`), the extended entries survive → mode 644 with
  effective `r--` for the group class.
- `chmod g+w` (or a `setfacl -m m::rw`) on such a file flips the mask
  to `rw-` → the latent entries ACTIVATE (effective group write). This
  is the residual risk of the masked state: benign until a mask raise,
  and that raised state is visible to the mode legs.
- `setfacl -b` / `-R -b` removes DEFAULT ACLs too, not only access
  entries (10 default lines → 0 measured) — the `-b`-access-only /
  `-k`-defaults-only man-page lore is wrong on this point; it matters
  for every "strip the tree" operation.
- `stat -c %A` never shows `+` — it formats st_mode only (the `+` in
  `ls -l` comes from ls's separate ACL check). Not filesystem-specific;
  use `ls -l` / `getfacl` to see ACL presence.

**git mechanics:**

- A `git config` rewrite is lock+rename: the lock file is BORN in the
  gitdir (inherits the default template → extended entries, mask from
  the birth mode), then git chmods the lock to the OLD file's mode
  (mode preservation) and renames. Result: mode stays 644, entries
  return, mask `r--` — exactly the #836 drift shape, on EVERY rewrite,
  by any writer (VS Code included — `vscode-merge-base` writes config
  without any git op a hook could ride on; no hook fires on config
  writes at all). Pinned in the #836 mechanism arms.
- git creates ref FILES as 644 under umask 022 (no safety net) and ref
  DIRS via mkdir 0777&umask plus kernel setgid inheritance — a dev-laid
  `refs/heads/<slash>/` dir at umask 022 is `2755` (no group write; the
  agent cannot commit until the next update's chmod walk). The refLOG
  file of the same birth is 644 dev-owned (in-place append — the
  `logs/**` class): in a STRIPPED gitdir the agent's ref update dies
  there even AFTER the dir is repaired (measured in #840's e2e run:
  `cannot update the ref … unable to append to
  '.git/logs/refs/heads/<slash>/<branch>'`); with the net armed the
  reflog births 664 like every other birth — the residual only exists
  in the stripped/transient window.

**The umask map (this host, measured 2026-11-29):** plain login
terminals run umask `0002` (pam_umask + `USERGROUPS_ENAB yes`: a private
group relaxes 022 to 002); VS Code integrated terminals run `0022` (the
server spawns bash non-login → no `/etc/profile` → no profile.d → the
kit's umask leg never runs); non-interactive contexts (sudo, CI, the IDE
server itself) have neither. The kit's shell-warn.sh already wires its
warning doubly (profile.d + `.bashrc` consent append) — the umask leg
never got the second wiring; `umask 002` in `~/.bashrc` is the
user-side fix, or a login-shell terminal profile.

## 3. Why every standard host has defaulted storage gitdirs (systemic, not luck)

fs-baseline's "default ACLs" pass (`setfacl -d -m g:<group>:rwx`) runs
over EVERY dir under each registered project root — `.git` included —
and `opk update --refresh` re-applies it. POSIX birth inheritance arms
every future `.git` under those roots at creation (measured: a fresh
`mkdir` + `git init` under a baselined root carries the full template
before any opk command runs). The git-protection migration's `mv`
carries the defaults into `/var/www/gitdirs/<name>.git` — and SINCE
#840 the storage layer maintains them itself: `_gp_heal_gitdir` runs
the same arming pass over every migrated/rehealed gitdir (before the
config/hooks pins, so `hooks/` stays deliberately un-armed), making
every adopted gitdir armed by construction, independent of the source
project's baseline state. `/var/www/gitdirs` itself still carries no
defaults (it is not a baseline root) — a storage entry born there by
hand would get them at its first heal. Exceptions: manual strips and
projects adopted from outside baselined roots — and both now heal at
the next `sudo opk update`. The pre-#840 state — the net as a frozen
fs-baseline side effect — was the deterministic steady state of every
standard install, which is why every standard host's storage gitdirs
carried it.

## 4. What the default ACLs do — and what they do NOT

**They are the birth net.** Births inside the gitdir stay group-writable
regardless of the creating shell's umask — this is what carried the VS
Code umask-022 contexts for 10 days / 69 merged PRs with zero lockouts.
Remove the net (strip) and dev-laid slash-branch ref dirs go `2755` in
022 contexts → the agent locks out until the next `opk update`.

**They are NOT the basis of the agent workflow.** The measured
4-combination matrix (issue #836, comment 2): the agent commit rests on
the owner pins (index/HEAD → opencode, heal-index-head), dir-write +
rename (objects/refs) and the chmod walk (`g+rwxs`/`g+rw` per update) —
in every combination the extended ACLs were functionless on EXISTING
objects (the mask throttled them to `r--`/`r-x`). The revision: the
ACLs matter at BIRTH only. (The heal's own file walk grants `g+rw`
everywhere and re-pins config/hooks afterwards — order is
load-bearing, see `_gp_heal_gitdir`.)

**The masked drift state is functionally safe**: mask `r--` for the
group class, the only latent risk is a later manual `chmod g+w` — same
trust class as the developer editing their own config, and the raised
state fires the write legs.

## 5. The decision: keep the defaults, detect effective write (package 2)

Alternatives on the table:

- **Strip the defaults (package 1)**: kills the drift class
  structurally, but without a birth normalization leg it re-opens the
  umask-022 ref-dir lockout (measured twice on documents.git). Full
  package 1 = strip + a `chmod g+rwxs` leg in heal-index-head — a
  larger intervention into the running root path with a birth→heal
  window.
- **Keep the defaults + adapt detection (package 2, SHIPPED)**: the
  proven state stays untouched; the warning keys on what is actually
  dangerous.

Shipped semantics (status-core.sh + doctor-core.sh, the config/hooks
entry loop):

- warn legs: owner ≠ dev, group-write (position 6 of `stat %A`), NEW
  other-write leg (position 9) — together they see EVERY effective
  grant, including a raised ACL mask;
- the extended-ACL probe renders only as CONTEXT appended to a row
  that already warns ("group-writable, extended ACLs present" for a
  mask at `rw-`) — presence alone no longer fires;
- a gitdir-level INFO row `gitdir ACLs … default ACLs present` keeps
  the state observable — stable (the
  gitdir root's defaults never change between passes) where the entry
  probe flapped; since #840 the row FLIPS: presence renders as the
  designed norm, ABSENCE warns (the net is armed by the heal contract
  now, so a missing net is a stripped or never-rehealed gitdir);
- the heal still strips config/hooks
  (`setfacl -b`) on every update — only the report surface changed
  with #836; #840 then added the arming walk BEFORE the pins (hooks
  deliberately un-armed) and the heal-index-head ref-dir leg;
- the re-apply hint dropped the misleading `--refresh` (storage
  gitdirs re-heal on EVERY `sudo opk update`). Since #840 the MISSING
  row's hint names `--refresh` first — it re-arms classic roots too
  (a `--refresh` scan always rescans; the routine scan is
  stamp-skipped there, which is why the hint leads with it) — and
  scopes the bare-update option to storage gitdirs, matching the
  drift-row hints (#851 a B1, wording per #851 b E2).

**Why observability matters:** pre-#840 the net hung on an fs-baseline
side path, not on the storage layer's contract — a future baseline
change would silently disarm NEW adoptions while OLD gitdirs kept the
net. documents.git (stripped for hours, then restored from its ACL
backup) demonstrated the two states on one host, invisible to `opk
status` before the info row. Since #840 the contract carries the net
itself; the row's absence branch is the anomaly signal for a stripped
gitdir.

**Deliberately unchanged:** the worktree registration arms keep
presence semantics — registration pointer files are born once at
worktree creation, there is no config-style rewrite cycle
re-importing masked entries, and a fresh unhealed registration is
exactly the row's job (the scoping note lives at the arm in both
libs).

## 6. Open items (closed by #840, 2026-11-30)

- **The ref-dir/umask gap** — CLOSED: the birth net is codified.
  `_gp_heal_gitdir` arms the template at adoption and re-arms
  idempotently on every `sudo opk update` (the #779 reheal sweep),
  and heal-index-head's ref-dir leg repairs `refs/heads/**` dirs
  (chmod g+rwxs + re-arm) at dev git-op time — the two-states-on-one-
  host reference state ends by design (the next update re-arms
  documents.git). The mode-normalization alternative (chmod legs, no
  ACLs) was the considered sibling and lost: it fixes EXISTING dirs
  at heal time but not future births by non-git writers; the shipped
  shape does both (the combined form — chmod the just-born dir AND
  arm defaults).
- **Codify or retire** — CLOSED, codified (see above): the defaults
  are the heal contract's own state now, not a baseline side effect;
  the status/doctor row's presence branch is the designed norm and
  the absence branch a real anomaly.
- **Umask wiring:** still open (user-side): a future opt-in `umask
  002` via the shell-warn.sh append pattern (`.bashrc` second wiring)
  is the in-repo precedent for closing the VS Code terminal gap
  user-side.

Findability keys: Default ACLs, birth net, umask override, umask map,
ACL mask, effective write, masked entries, setfacl -b defaults,
stat %A plus, lock-file birth, mode-preserving chmod, refs/heads
2755, vscode-merge-base, documents.git.
