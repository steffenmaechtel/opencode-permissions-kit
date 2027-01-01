#!/bin/sh
# Unit tests for the project-path policy (sh/path-sane.sh, sourced by
# install.sh and config.sh since issue #216): system paths must be
# rejected as project roots — the group baseline runs chgrp -R +
# setfacl -R over every root, so "/", "/usr", ... must never be
# accepted (interactive prompt, --projects flag, custom input,
# config.sh projects add all share the policy).
#
# Static extraction of project_path_sane() from the shipped lib, then
# table-driven checks; structural pins keep the policy in exactly ONE
# copy (the old verbatim install.sh+config.sh duplication, #216). No
# root required.
# Run: sh tests/unit/test-project-paths.sh
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALL="$SCRIPT_DIR/../../files/install.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
CONFIG="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/config.sh"
PATH_SANE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/path-sane.sh"
# Shared harness (issue #394): pass/fail, colors, counters
# (and check/assert_eq where present) live in lib/harness.sh now.
. "$SCRIPT_DIR/lib/harness.sh"

extract_fn() {
    # print a project_path_sane() { ... } block from a script or lib —
    # indent-tolerant: the lib's real definition sits at indent 0, the
    # callers' fail-closed stubs (issue #216) at +4. Deliberately NOT
    # the harness extract_func (#396): that helper is col-0-strict by
    # contract (over-capture guard); this suite needs the +4 stubs, so
    # the local indent-tolerant shape stays (the #396 boundary case).
    sed -n '/^[[:space:]]*project_path_sane() {/,/^[[:space:]]*}/p' "$1" |
        sed 's/^[[:space:]]*//'
}

# --- issue #216: exactly ONE policy copy, in sh/path-sane.sh ---------------------
# Structure before behavior: the old test compared two verbatim copies
# for identity; the wave moved the policy into a leaf lib, so the pins
# flip — the copy must exist in the lib, the callers must source it and
# must NOT carry their own (only their fail-closed stub).

if [ -n "$(extract_fn "$PATH_SANE")" ]; then
    pass "project_path_sane defined in sh/path-sane.sh (the single copy)"
else
    fail "project_path_sane defined in sh/path-sane.sh (the single copy)"
fi

# Exactly ONE project_path_sane() { block per caller — the fail-closed
# stub. A re-added second (full) copy and a deleted stub both redden.
# Exact count, deliberately NO comment-strip rider (agent/conventions.md
# "Source-counting pins" rides presence pins and count floors, not
# exact counts). What this pin does NOT guard is stub LIVENESS: a
# commented-out stub still counts 1 here — liveness is the extraction
# pins' job just below (extract_fn cannot match a `#` line, so the
# identity pin and the executed stub cell go red on a dead stub)
# (#338 a M1, execution-verified).
for f in "$INSTALL" "$CONFIG"; do
    _stub_n=$(grep -c 'project_path_sane() {' "$f" || true)
    if [ "$_stub_n" -eq 1 ]; then
        pass "only the fail-closed stub defines project_path_sane in ${f##*/} (issue #216)"
    else
        fail "${f##*/} must define project_path_sane exactly once (the fail-closed stub; got $_stub_n) (issue #216)"
    fi
done

# Wiring: install.sh kit_source's the lib (aborts loud when missing);
# config.sh carries both lookup legs (checkout copy first, deployed
# LIBDIR fallback).
live_src "$INSTALL" | grep -q 'kit_source "$SCRIPT_DIR/opencode-permissions-kit-lib/sh/path-sane.sh"' &&
    pass "install.sh sources sh/path-sane.sh via kit_source (issue #216)" ||
    fail "install.sh sources sh/path-sane.sh via kit_source (issue #216)"
if live_src "$CONFIG" | grep -q '"$SCRIPT_DIR/../sh/path-sane.sh"' &&
    live_src "$CONFIG" | grep -q '"$LIBDIR/sh/path-sane.sh"'; then
    pass "config.sh sources sh/path-sane.sh (checkout first, LIBDIR fallback) (issue #216)"
else
    fail "config.sh sources sh/path-sane.sh (checkout first, LIBDIR fallback) (issue #216)"
fi
# Order pinned (#998): the resolver is a first-match candidate loop, so
# the preference lives in the LIST ORDER — the order-encoded full line
# literal pins checkout before LIBDIR (swapped, both literals above
# stay green while the deployed lib wins). Missing line fails loud.
_pf_order_n=$(live_src "$CONFIG" |
    grep -cF 'for cand in "$SCRIPT_DIR/../sh/path-sane.sh" "$LIBDIR/sh/path-sane.sh"' || true)
if [ "$_pf_order_n" -ge 1 ]; then
    pass "config.sh path-sane resolver lists checkout first (order-encoded literal, issue #216)"
else
    fail "config.sh path-sane candidate order changed (checkout-first literal absent, issue #216)"
fi

# The two stubs must stay identical — the drift guard the old two-copy
# comparison provided, narrowed to the stubs.
_stub_i="$(extract_fn "$INSTALL")"
_stub_c="$(extract_fn "$CONFIG")"
if [ -n "$_stub_i" ] && [ "$_stub_i" = "$_stub_c" ]; then
    pass "install.sh and config.sh fail-closed stubs identical (issue #216)"
else
    fail "install.sh and config.sh fail-closed stubs drifted or missing (issue #216)"
fi

# And the stub fails CLOSED, executed (L1: the failure path runs, not
# just greps): a missing gate must REFUSE every path loudly (rc 1 +
# stderr), never allow and never be silent. The subshell keeps the
# eval'd stub from leaking into the suite shell — the real policy is
# only loaded further down, AFTER this cell (#338 a Q3). /var/tmp
# input = sanctioned prefix.
# The group redirect must sit INSIDE the substitution — a `) 2>&1"`
# spelling makes the redirect literal string content and stderr escapes
# the capture (the bug this pin's first version shipped).
# rc-capture on the assignment (#503 b B1a): the #499 class in its
# inline form -- _stub_c is the indent-tolerant extract_fn span and
# the identity probe above sees emptiness/drift, not syntax; a
# broken-non-empty stub makes the eval fatal inside the { ... }
# subshell, and the bare assignment aborted the whole suite mid-run
# under set -e: no tally, this fail-closed pin and everything after
# it unseen. The three-needle pass pattern below cannot match a dead
# child's captured output (the syntax error text), so there is no
# vacuous-pass arm -- the capture's job is solely the abort; the
# fail row carries the rc.
_stub_rc=0
_stub_out="$(
    {
        eval "$_stub_c"
        if project_path_sane "/var/tmp/any"; then
            echo "ALLOWED"
        else
            echo "refused rc=$?"
        fi
        echo "cell-done"
    } 2>&1
)" || _stub_rc=$?
case "$_stub_out" in
    *"project_path_sane unavailable"*"refused rc=1"*"cell-done"*)
        pass "stub refuses loudly: rc 1 + stderr error, never silent (fail closed, issue #216)"
        ;;
    *)
        fail "stub must refuse loudly with rc 1 (fail closed, issue #216; rc=$_stub_rc got: $_stub_out)"
        ;;
esac

# Load the policy from the lib (the single copy)
eval "$(extract_fn "$PATH_SANE")"

# must REJECT (system paths and direct children of them)
REJECT="/ /usr /etc /home /root /var /tmp /tmp/build-dir /bin /sbin /lib /lib64 /libx32 /opt /srv \
/mnt /mnt/c /media /media/usb /proc /sys /dev /run /boot /var/tmp \
/var/log /var/log/nginx /var/lib /var/lib/docker /var/spool /var/spool/cron \
/var/cache /var/mail /var/mail/root \
/var/backups /var/backups/dpkg /var/opt /var/opt/vendor-app /var/crash /var/crash/kernel \
/var/local /var/local/proj /var/lock /var/lock/lck \
/var/account /var/account/pacct /var/games /var/games/highscores /var/run /var/run/screen \
/var/yp /var/yp/binding \
/usr/share /etc/nginx /root/projects /home/../etc /./etc /etc/ /usr/ \
relative/path ../etc ./here subdir \
/home/opencode ///"

# must ACCEPT (dedicated project folders). TWO deliberate real-path
# policy pins (#727 bound rows -- each literal IS its assertion's
# subject): /var/www, the documented project-home prefix that
# path-sane's FHS-complete /var blocklist deliberately spares (the
# writer-side pin of that exclusion, reader-side: test-uninstall-core;
# its matching ALLOW entry lives in test-sandbox-policy.sh since #807
# w1 extended the ratchet tree to bare /var/www);
# /home/opencode/work, the agent-home SUBDIRECTORY acceptance -- the
# REJECT table pins the home itself and the 0.0.45c S1 dot-form loop
# below pins /home/opencode/., this row is the counterpart proving
# roots BELOW the agent home stay registrable. The remaining rows:
# three under /home/some-user-max-mustermann/ (the fictional home no
# real host carries), the fictional names /srv-not-sys,
# /opt-projects, /data/projects, and the TILDE inputs ~/projects ~/dev
# -- runtime-expanded screening inputs, not literals (they resolve
# against PROJECT_TILDE_HOME/$HOME, the runner's home).
ACCEPT="/var/www /home/some-user-max-mustermann/projects \
/home/some-user-max-mustermann/projects/shop /home/some-user-max-mustermann/roots/ \
~/projects ~/dev /srv-not-sys /opt-projects \
/data/projects /home/opencode/work"

for p in $REJECT; do
    if project_path_sane "$p"; then
        fail "rejects system path: $p"
    else
        pass "rejects system path: $p"
    fi
done

for p in $ACCEPT; do
    if project_path_sane "$p"; then
        pass "accepts project path: $p"
    else
        fail "accepts project path: $p"
    fi
done

# --- #377 F1: EVERY trailing slash is stripped, not just one ----------
# ${1%/} removed only one: "/foo//" passed the form arms (no interior
# // after the strip) and was stored/displayed verbatim with a trailing
# slash in _PP_NORM. The loop normalizes all of them; "///" strips to
# empty and refuses (it rides the REJECT table above).
_pp377=""
if project_path_sane "/home/some-user-max-mustermann/roots//" &&
    [ "$_PP_NORM" = "/home/some-user-max-mustermann/roots" ]; then
    pass "double trailing slash normalizes away: _PP_NORM clean (#377 F1)"
else
    fail "double trailing slash must normalize out of _PP_NORM (got '$_PP_NORM') (#377 F1)"
fi
if project_path_sane "/home/some-user-max-mustermann/roots/////" &&
    [ "$_PP_NORM" = "/home/some-user-max-mustermann/roots" ]; then
    pass "five trailing slashes normalize away: _PP_NORM clean (#377 F1)"
else
    fail "all trailing slashes must normalize out of _PP_NORM (got '$_PP_NORM') (#377 F1)"
fi

# --- #377 O1: every reader mirror carries the completed /var families --
# Static set tripwires (the uninstall-core twin lives in its own suite,
# #243 b X1): each reader's blocklist must equal the writer's set minus
# its PINNED temp divergence — writer/reader drift redds here instead of
# silently diverging (the O1 gap itself was exactly this drift: five
# /var families present in none of them). #479 a F10 closed the former
# /tmp + /var/tmp divergence for update-core's root loop and config's
# refresh: the scratch arms ship inside the same functions now (the
# seam-gated block contributes its /-leading arms to the extraction),
# so those two sites pin the FULL writer set — the sandboxed fixtures
# under /tmp and /var/tmp ride the OPK_READER_TMP_ROOTS=1 seam. opk's
# handover keeps its own deliberate operand openness: /tmp SUBpaths
# stay open (a temp build tree is a legitimate handover operand) while
# /tmp itself and /var/tmp stay blocked.
_LIBDIR="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib"
# extract_func since #441 a A1 (strict col-0 site; the harness's
# project-paths boundary citation covers the INDENT-tolerant extractor
# at the top of this suite, not this strict one).
_pp377_fn() { extract_func "$1" "$2"; }
_pp377_arms() {
    # '/'-leading lines minus a lone '/*)' arm (the relative-path
    # reject), line-continuations joined, then '|'-split tokens.
    _pp377_fn "$1" "$2" | grep -E '^[[:space:]]*/' | grep -vE '^[[:space:]]*/\*\)' |
        sed -e 's/\\$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/)$//' | tr '\n' '|'
}
_pp377_tokens() {
    printf '%s\n' "$1" | tr '|' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' | sort -u
}
_PP377_WRITER=$(_pp377_arms "$PATH_SANE" project_path_sane)
for _pp377_site in \
    "sh/update-core.sh:update_redeploy_project_roots:" \
    "management/config.sh:refresh:" \
    "sh/handover-core.sh:_ho_np:/tmp/*"; do
    _pp377_file=${_pp377_site%%:*}
    _pp377_rest=${_pp377_site#*:}
    _pp377_fnname=${_pp377_rest%%:*}
    _pp377_div=${_pp377_rest#*:}
    if [ "$_pp377_file" = sh/handover-core.sh ]; then
        # the handover gate is an inline block, not a function: the awk
        # range covers realpath → the FIRST esac (the system-path case;
        # the whole-home case after it starts with /home/* and must
        # stay out of the set)
        _pp377_raw=$(awk '/_ho_np=\$\(realpath/,/esac/' "$_LIBDIR/$_pp377_file" |
            grep -E '^[[:space:]]*/' | sed -e 's/\\$//' -e 's/^[[:space:]]*//' \
            -e 's/[[:space:]]*$//' -e 's/)$//' | tr '\n' '|')
    else
        _pp377_raw=$(_pp377_arms "$_LIBDIR/$_pp377_file" "$_pp377_fnname")
    fi
    _pp377_wset=$(_pp377_tokens "$_PP377_WRITER")
    # set -f around the loop: the divergence list contains glob-shaped
    # arms (/tmp/*) that must stay LITERAL — unquoted splitting would
    # expand them against the host filesystem.
    set -f
    for _pp377_d in $_pp377_div; do
        _pp377_wset=$(printf '%s\n' "$_pp377_wset" | grep -vxF "$_pp377_d" || true)
    done
    set +f
    if [ -n "$_pp377_raw" ] && [ "$(_pp377_tokens "$_pp377_raw")" = "$_pp377_wset" ]; then
        pass "reader blocklist at writer parity: $_pp377_file (#377 O1)"
    else
        fail "reader blocklist drift in $_pp377_file (expected writer set minus ${_pp377_div:-<nothing, full set>}) (#377 O1)"
    fi
done

# --- issue #245: a root entry that IS a symlink is refused -----------
# Measured (issue #245 comment, ext4 + overlayfs): every consumer of a
# symlinked conf root operates on the wrong object — the find-based
# baseline passes visit NOTHING (a silent no-op under the callers'
# "baseline applied" lines), chmod g-s / setfacl -R -x dereference onto
# the TARGET. The writer refuses links outright. The fixture lives in
# scratch (blocklisted /tmp): the REASON line discriminates the symlink
# arm from the blocklist, which fires either way — and must NOT fire
# for the real directory next to the link.
_pp245w="$(mktemp -d)"
# widened later by the #357 a C1 trap chain; this narrow one covers the
# window until then (the #280 c C1 leak class)
trap 'rm -rf "$_pp245w" "${_pp2_w:-}"' EXIT INT TERM
mkdir -p "$_pp245w/realroot"
ln -s "$_pp245w/realroot" "$_pp245w/linkroot"
_pp245_err=$(project_path_sane "$_pp245w/linkroot" 2>&1 >/dev/null) && _pp245_rc=0 || _pp245_rc=$?
if [ "$_pp245_rc" -ne 0 ] &&
    printf '%s' "$_pp245_err" | grep -qF "is a symlink — project roots must be real directories"; then
    pass "refuses a symlinked root, with the symlink reason on stderr (#245)"
else
    fail "refuses a symlinked root with reason (rc=$_pp245_rc err=$_pp245_err) (#245)"
fi
# The trailing-slash spelling must hit the SAME arm: the entry-time
# ${1%/} strip normalizes before the [ -L ] — a lexical gate keyed on
# the raw input would dodge it ([ -L "path/" ] is false, measured).
_pp245_err=$(project_path_sane "$_pp245w/linkroot/" 2>&1 >/dev/null) && _pp245_rc=0 || _pp245_rc=$?
if [ "$_pp245_rc" -ne 0 ] &&
    printf '%s' "$_pp245_err" | grep -qF "is a symlink — project roots must be real directories"; then
    pass "trailing-slash spelling of the link: same refusal (#245)"
else
    fail "trailing-slash spelling of the link must refuse the same way (rc=$_pp245_rc) (#245)"
fi
# Discrimination: a REAL directory under the same scratch prefix is
# rejected by the blocklist (scratch is /tmp), NOT by the symlink arm —
# the symlink reason must stay absent (over-firing would break plan-time
# validation of real directories everywhere).
_pp245_err=$(project_path_sane "$_pp245w/realroot" 2>&1 >/dev/null) && _pp245_rc=0 || _pp245_rc=$?
if [ "$_pp245_rc" -ne 0 ] &&
    ! printf '%s' "$_pp245_err" | grep -qF "is a symlink"; then
    pass "real directory: blocklist refusal, symlink arm silent (#245)"
else
    fail "real directory must not trip the symlink arm (rc=$_pp245_rc err=$_pp245_err) (#245)"
fi

# --- review a Q1: caller refusal messages must not misname the cause ------
# project_path_sane returns 1 for system paths, symlinks, the whole home,
# relative and dot forms alike; each caller prints ONE message for every
# refusal —
# the old "is a system path" wording was factually false for the new
# symlink arm (learnings L2: a fix that adds a rejection cause sweeps
# every message that enumerates causes). Presence counts carry the
# comment-strip rider; the absence pin needs none (conventions
# "Source-counting pins").
# #346 wave 3: install's three refusal sites moved to install-core.sh;
# the count keeps its || true guard (grep -c aborts on zero under set -e).
# The message is house-wrapped (the dq splice): the pin greps BOTH
# fragments separately (agent/conventions.md "Formatting (shfmt)"),
# each fragment once per site.
_q1i=$(live_src "$INSTALL_CORE" |
    grep -cF 'is not a valid project root (system path, symlink, whole home,' || true)
_q1c=$(live_src "$CONFIG" |
    grep -cF 'is not a valid project root (system path, symlink, whole home,' || true)
_q1i_b=$(live_src "$INSTALL_CORE" |
    grep -cF 'or malformed form)' || true)
_q1c_b=$(live_src "$CONFIG" |
    grep -cF 'or malformed form)' || true)
if [ "$_q1i" -eq 3 ] && [ "$_q1c" -eq 2 ] &&
    [ "$_q1i_b" -eq 3 ] && [ "$_q1c_b" -eq 2 ]; then
    pass "caller refusal messages enumerate the real causes at all five sites (a Q1)"
else
    fail "caller refusal messages must enumerate the real causes (install=$_q1i/$_q1i_b/3 config=$_q1c/$_q1c_b/2) (a Q1)"
fi
# Absence pin in if-found-then-fail shape: no caller message may claim
# 'is a system path' -- a commented-out forbidden line SHOULD keep
# counting (conventions.md "Source-counting pins"), bare by design.
if grep -qF 'is a system path' "$INSTALL" "$INSTALL_CORE" "$CONFIG"; then
    fail "no caller message may claim 'is a system path' for every refusal (a Q1)"
else
    pass "no caller message claims 'is a system path' anymore (a Q1)"
fi

# ~ expansion lands in _PP_NORM as an absolute path
if project_path_sane "~/dev" && [ "${_PP_NORM#${HOME}/}" = "dev" ] && [ "${#_PP_NORM}" -gt "${#HOME}" ]; then
    pass "~ expands to \$HOME path (got $_PP_NORM)"
else
    fail "~ expands to \$HOME path (got ${_PP_NORM:-nothing})"
fi
if project_path_sane "~someone/x"; then
    fail "~<name> rejected (no user lookup)"
else
    pass "~<name> rejected (no user lookup)"
fi

# ~ under sudo expands against PROJECT_TILDE_HOME, NOT $HOME: install.sh /
# config.sh run via `sudo bash` where $HOME=/root — "~/dev" must resolve to
# the developer's home, not be rejected as a /root system path.
_save_home="$HOME"
HOME="/root"
PROJECT_TILDE_HOME="/home/some-user-max-mustermann"
if project_path_sane "~/dev" && [ "$_PP_NORM" = "/home/some-user-max-mustermann/dev" ]; then
    pass "~ expands against PROJECT_TILDE_HOME under sudo (got $_PP_NORM)"
else
    fail "~ expands against PROJECT_TILDE_HOME under sudo (got ${_PP_NORM:-nothing})"
fi
# bare ~ IS the whole home now: the #1210 refusal's exact-match arm
# compares the tilde expansion against PROJECT_TILDE_HOME — the same
# operand the acceptance pins above ride, only at the home itself.
if project_path_sane "~"; then
    fail "bare ~ refused: it IS the whole home (#1210)"
else
    pass "bare ~ refused via PROJECT_TILDE_HOME (the whole-home arm, #1210)"
fi
# Without PROJECT_TILDE_HOME the old behavior holds (=$HOME) — callers
# that never set it keep working.
unset PROJECT_TILDE_HOME
HOME="/home/some-user-max-mustermann"
if project_path_sane "~/dev" && [ "$_PP_NORM" = "/home/some-user-max-mustermann/dev" ]; then
    pass "~ falls back to \$HOME when PROJECT_TILDE_HOME unset"
else
    fail "~ falls back to \$HOME when PROJECT_TILDE_HOME unset (got ${_PP_NORM:-nothing})"
fi
# And a /root fallback (sudo without the override) is correctly rejected
# as a system path rather than silently used.
HOME="/root"
if project_path_sane "~/dev"; then
    fail "~/dev under HOME=/root without override rejected by blocklist"
else
    pass "~/dev under HOME=/root without override rejected by blocklist"
fi
HOME="$_save_home"

# --- issue #340: the tilde-home setup is ONE leaf helper, driven -----------------
# path_sane_tilde_home replaces the near-identical inline blocks that
# lived in install.sh (do_plan_phase) and config.sh. Behavioral drive
# with a stubbed id and a PATH-BINARY getent stub (issue #1278: the
# helper health-gates getent now — a function stub would be the gate's
# bare-name non-verdict) — the suite never runs as root, and local
# users must not decide the outcome (the 0.0.46a F2 class). Arms: root
# + resolvable SUDO_USER -> developer home; root + gate-passing getent
# failing rc 2 (unknown user) under pipefail -> $HOME (the || true
# capture); root + stale SUDO_USER (function getent = the gate's
# non-verdict) -> $HOME; non-root -> $HOME.
_ppge_w="$(mktemp -d)"
mkdir -p "$_ppge_w/bin"
cat >"$_ppge_w/bin/getent" <<'EOF'
#!/bin/sh
[ "${1:-}" = passwd ] && [ "${2:-}" = some-user-max-mustermann ] || exit 0
[ "${PP_GETENT_FAIL:-}" = 1 ] && exit 2
printf "x:x:1000:1000::${PP_GETENT_HOME:-/home/some-user-max-mustermann}:/bin/sh\n"
EOF
chmod 755 "$_ppge_w/bin/getent"
_tth=""
_tth="$(PP_STUB="$_ppge_w/bin" sh -c '
    . "$1"
    HOME=/root
    # Stub user rides the fictional house prefix (#807 w2): the passwd
    # answer must spell the SAME user the SUDO_USER arm queries and the
    # home the pin asserts — the getent stub $2 and the home field are
    # one fixture, not two literals.
    SUDO_USER=some-user-max-mustermann
    id() { [ "$1" = "-u" ] && printf "0\n"; }
    PATH="$PP_STUB:$PATH"
    export PATH
    path_sane_tilde_home && printf "%s" "$PROJECT_TILDE_HOME"
' _ "$PATH_SANE" 2>/dev/null)" || true
[ "$_tth" = "/home/some-user-max-mustermann" ] &&
    pass "tilde-home helper: root + SUDO_USER resolves the developer home (#340)" ||
    fail "tilde-home helper: root + SUDO_USER arm (#340; got ${_tth:-nothing})"
# The true "|| true arm" (#1316 a M2+Q2): a HEALTHY getent (the binary
# stub passes the gate) that FAILS nonzero — real getent's unknown-user
# rc 2 — so the capture pipeline goes rc 2 under pipefail and the
# || true on path-sane's capture line is what keeps the helper alive.
# The drive mirrors the production callers' shell mode: install.sh /
# config.sh run set -eu with the pipefail PROBE — and the probe leaves
# dash without pipefail, where the pipeline rc is cut's (0) and the
# || true is not load-bearing. Only the bash-as-sh leg can reach the
# pipefail shape, so the arm gates on bash (the #1047 shell-family
# pin's shape) and drives bash -c with pipefail set: without the
# || true the failed assignment aborts the drive and the assert reds.
# Pre-gate the stale-SUDO_USER function-stub arm exercised this route;
# the gate classifies a function stub as the bare-name non-verdict, so
# the route needs a gate-passing binary stub.
if command -v bash >/dev/null 2>&1; then
    _tth=""
    _tth="$(PP_STUB="$_ppge_w/bin" PP_GETENT_FAIL=1 bash -c '
        set -eu -o pipefail
        . "$1"
        HOME=/root
        SUDO_USER=some-user-max-mustermann
        id() { [ "$1" = "-u" ] && printf "0\n"; }
        PATH="$PP_STUB:$PATH"
        export PATH
        # A BARE call — the production caller shape (the install-core
        # own-line form): a && context would suppress set -e INSIDE the
        # function and the failed capture could never abort the drive.
        path_sane_tilde_home
        printf "%s" "$PROJECT_TILDE_HOME"
    ' _ "$PATH_SANE" 2>/dev/null)" || true
    [ "$_tth" = "/root" ] &&
        pass "tilde-home helper: getent fails nonzero under pipefail — the || true capture keeps \$HOME (#340, the || true arm)" ||
        fail "tilde-home helper: nonzero-fail || true arm (#340; got ${_tth:-nothing})"
else
    echo "  SKIP  || true arm needs bash (shell-family pin) (#1316 a M2+Q2)"
fi
_tth=""
_tth="$(sh -c '
    . "$1"
    HOME=/root
    SUDO_USER=ghost-user
    id() { [ "$1" = "-u" ] && printf "0\n"; }
    getent() { return 2; }
    path_sane_tilde_home && printf "%s" "$PROJECT_TILDE_HOME"
' _ "$PATH_SANE" 2>/dev/null)" || true
[ "$_tth" = "/root" ] &&
    pass "tilde-home helper: stale SUDO_USER keeps \$HOME (#340, the gate's bare-name non-verdict route)" ||
    fail "tilde-home helper: stale SUDO_USER arm (#340; got ${_tth:-nothing})"
_tth=""
_tth="$(sh -c '
    . "$1"
    HOME=/home/some-user-max-mustermann
    id() { [ "$1" = "-u" ] && printf "1000\n"; }
    path_sane_tilde_home && printf "%s" "$PROJECT_TILDE_HOME"
' _ "$PATH_SANE" 2>/dev/null)" || true
[ "$_tth" = "/home/some-user-max-mustermann" ] &&
    pass "tilde-home helper: non-root keeps \$HOME (#340)" ||
    fail "tilde-home helper: non-root arm (#340; got ${_tth:-nothing})"

# Wiring: the lib defines the helper; both entry scripts CALL it and
# carry no inline copy (whole-line absence — the fail-safe stubs put
# the assignment inside a one-line function body and do not match);
# config.sh calls it only AFTER sourcing the lib (the helper lives
# there), and both callers keep their fail-safe stubs for a damaged
# lib (the gate's own stub stays fail-closed — its arms are pinned
# above, issue #216).
if grep -q '^path_sane_tilde_home() {' "$PATH_SANE" &&
    ! grep -qE '^[[:space:]]*PROJECT_TILDE_HOME="\$HOME"$' "$INSTALL_CORE" &&
    ! grep -qE '^[[:space:]]*PROJECT_TILDE_HOME="\$HOME"$' "$CONFIG" &&
    ! grep -qE '^[[:space:]]*PROJECT_TILDE_HOME="\$HOME"$' "$INSTALL" &&
    live_src "$INSTALL_CORE" | grep -qE '^[[:space:]]*path_sane_tilde_home$' &&
    grep -qF 'path_sane_tilde_home() { PROJECT_TILDE_HOME="$HOME"; }' "$INSTALL" &&
    grep -qF 'path_sane_tilde_home() { PROJECT_TILDE_HOME="$HOME"; }' "$CONFIG"; then
    pass "tilde-home setup: one lib implementation, callers delegate + fail-safe stubs (#340)"
else
    fail "tilde-home setup wiring incomplete (#340)"
fi
# config.sh ordering: the call sits after the path-sane sourcing loop
# (a call before the sourcing would die on the undefined function).
_cfg_src_ln=$(grep -n 'for cand in "$SCRIPT_DIR/../sh/path-sane.sh"' "$CONFIG" | cut -d: -f1)
_cfg_call_ln=$(grep -n '^path_sane_tilde_home$' "$CONFIG" | cut -d: -f1)
if [ -n "$_cfg_src_ln" ] && [ -n "$_cfg_call_ln" ] && [ "$_cfg_src_ln" -lt "$_cfg_call_ln" ]; then
    pass "config.sh calls the tilde-home helper after sourcing path-sane.sh (#340)"
else
    fail "config.sh tilde-home call ordering (#340; src=$_cfg_src_ln call=$_cfg_call_ln)"
fi

# empty is rejected (no accidental defaults)
if project_path_sane ""; then
    fail "rejects empty path"
else
    pass "rejects empty path"
fi

# Paths containing whitespace are rejected: projects.conf is line-based
# and the install-side writer splits on spaces (0.0.39b C3).
if project_path_sane "/home/some-user-max-mustermann/my projects"; then
    fail "rejects paths containing spaces (storage format is space-free)"
else
    pass "rejects paths containing spaces (storage format is space-free)"
fi
if project_path_sane "/home/some-user-max-mustermann/client site"; then
    fail "rejects paths containing tabs/spaces anywhere"
else
    pass "rejects paths containing tabs/spaces anywhere"
fi

# --- #670 a L2: control bytes and backslashes are refused at the writer ----------
# Such roots clobber every reader's verdict rows (status/config/update
# print $root unsanitized) and doctor refuses them for its own walks —
# the writer closes the sanctioned registration route. The refusal
# message itself carries a sanitized copy.
_ps_l2_out="$(project_path_sane "/home/some-user-max-mustermann/evil$(printf '\033')proj" 2>&1 || true)"
if project_path_sane "/home/some-user-max-mustermann/evil$(printf '\033')proj" 2>/dev/null; then
    fail "rejects control-byte paths (#670 a L2)"
else
    pass "rejects control-byte paths (#670 a L2)"
fi
case "$_ps_l2_out" in
    *"$(printf '\033')"*)
        fail "the refusal message leaks the raw control byte (#670 a L2)"
        ;;
    *) pass "refusal message shows the sanitized spelling (#670 a L2)" ;;
esac
if printf '%s' "$_ps_l2_out" | grep -qF "evil?proj"; then
    pass "refusal names the sanitized path form (#670 a L2)"
else
    fail "refusal must name the sanitized path form (#670 a L2, out=$_ps_l2_out)"
fi
# (#670 b D1) the sanitize receiver must not collide with install-core's
# _pps (ip_unprivileged_port_start) — install.sh sources both libs into
# one shell. Absence leg RAW by design (conventions "Source-counting
# pins": a commented-out survivor must keep failing here).
if grep -qE '_pps=' "$PATH_SANE"; then
    fail "path-sane must not define install-core's _pps name (#670 b D1)"
else
    pass "path-sane defines no _pps receiver (#670 b D1)"
fi
if project_path_sane '/home/some-user-max-mustermann/back\slash'; then
    fail "rejects backslash paths (#670 a L2)"
else
    pass "rejects backslash paths (#670 a L2)"
fi
# clean UTF-8 stays registrable (the gate is cntrl/backslash, not non-ASCII)
if project_path_sane "/home/some-user-max-mustermann/$(printf '\303\234')mlaut"; then
    pass "clean UTF-8 paths stay registrable (#670 a L2)"
else
    fail "the cntrl gate must not reject clean UTF-8 (#670 a L2)"
fi

# Trailing-/. and empty-segment forms (0.0.45c S1): a trailing "/." matched
# none of the old interior-dot arms and — with no /var/*, /home/* catch-all
# in the blocklist — put the ROOT-SIDE recursive group baseline over /,
# /var or every home; "/home/opencode/." additionally defeated the
# agent-home exclusion. Leading "//x" bypassed the blocklist the same way
# (bin/opk's form filter refused it all along).
for p in "/." "/var/." "/home/." "/home/opencode/." "//x" "//" "/srv/x/." "/home/some-user-max-mustermann/."; do
    if project_path_sane "$p"; then
        fail "rejects trailing-/. or empty-segment form: $p"
    else
        pass "rejects trailing-/. or empty-segment form: $p"
    fi
done
# and the same forms behind a trailing slash ("x/./" and "x//" normalize
# via ${1%/} to "x/." and "x/" before the arms — both stay refused)
for p in "/var/./" "//x/" "/./"; do
    if project_path_sane "$p"; then
        fail "rejects dot/empty-segment form behind a trailing slash: $p"
    else
        pass "rejects dot/empty-segment form behind a trailing slash: $p"
    fi
done

# Glob metacharacters (#665): install.sh's parse gate has refused them
# on RAW --projects values since 0.0.42f S2, but the OTHER writer
# route stored them — measured on the pre-fix tree, config.sh
# projects add → project_path_sane returned rc 0 with the glob
# verbatim in _PP_NORM. The arm closes the class at the writer; the
# belts and every reader mirror refuse/skip it too (#665 sweep).
for p in "/home/some-user-max-mustermann/x*y" \
    "/home/some-user-max-mustermann/proj?" \
    "/home/some-user-max-mustermann/[set]"; do
    if project_path_sane "$p"; then
        fail "rejects glob metacharacter: $p (#665)"
    else
        pass "rejects glob metacharacter: $p (#665)"
    fi
done
# control arm: a clean name still passes — the arm refuses the
# characters, not the shape.
if project_path_sane "/home/some-user-max-mustermann/plain665" &&
    [ "$_PP_NORM" = "/home/some-user-max-mustermann/plain665" ]; then
    pass "clean root still passes the glob arm's case (#665)"
else
    fail "glob arm must not refuse clean roots (#665)"
fi

# install.sh must store the NORMALIZED path, not the raw tilde input, in
# all entry points — a literal ~/dev in projects.conf is silently skipped
# by every consumer (review 0.0.39b C1). The standard prompt always did;
# --projects and the custom-path dialog must match it. Floor 3 = the
# three entry-point sites; the fourth _PP_NORM site the old floor of 4
# counted was the policy DEFINITION, which moved to sh/path-sane.sh with
# issue #216 (its normalization is pinned behaviorally by the ~ arms
# above) — count install.sh's own sites only.
INSTALL="$SCRIPT_DIR/../../files/install.sh"
INSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/install-core.sh"
# Guarded count (#260, the #244 f W1 class): grep -c prints 0 AND exits
# 1 on zero matches — under set -e the bare assignment aborted the suite
# before the -ge 4 check could record its FAIL (#244 h W2). Comment-strip
# rider (#261, the #244 g W1 class): commented-out lines stop counting —
# full-line comments only (#244 h W6 residual).
_norm_sites=$(live_src "$INSTALL_CORE" | grep -c '_PP_NORM' || true)
if [ "$_norm_sites" -ge 3 ]; then
    pass "install.sh uses _PP_NORM in all project entry points ($_norm_sites sites)"
else
    fail "install.sh uses _PP_NORM in all project entry points (only $_norm_sites sites)"
fi
if live_src "$INSTALL_CORE" | grep -q '_fp_norm="$_fp_norm \$_PP_NORM"' &&
    live_src "$INSTALL_CORE" | grep -q '_custom="$_custom \$_PP_NORM"'; then
    pass "install.sh: --projects and custom dialog store the expanded path"
else
    fail "install.sh: --projects and custom dialog store the expanded path"
fi

# --- #260 class pin (representative for the count guards swept this wave):
# the zero-match path must reach its comparison — a recorded FAIL carrying
# the count — never abort the suite under set -e (#244 h W2 probe shape).
# Fixture: a scratch copy of install.sh with every _PP_NORM line deleted
# (the accident the count guards: the marker vanished from the source).
# The bare leg must abort mid-run; the guarded leg must reach the echo
# with count=0. Both legs run as `sh -c` child processes carrying their
# own set -e: a child shell honors errexit regardless of the caller's ||
# context — an in-substitution `set -e` is ignored under bash when the
# substitution sits in an || list (#280 a Q1), so the pin must not rely
# on it. Needle and file reach the child as arguments, never interpolated.
_pin_dir=$(mktemp -d)
# Trap the scratch dir on EXIT/INT/TERM (#280 c C1 abort leak; #280 d S2
# signal arms): the suite registered no trap, so an abort inside the
# window below leaked the mktemp dir in /tmp; sibling suites use the
# same idiom (the scratch traps in test-fs-baseline.sh and
# test-ddev-migrate.sh; the house-wide sweep is #283).
# Re-registered at the _f2bW block below to cover that dir too.
trap 'rm -rf "$_pin_dir" "$_pp245w"' EXIT INT TERM
sed '/_PP_NORM/d' "$INSTALL" >"$_pin_dir/install-no-norm"
_pin_bare=$(sh -c 'set -e; _pn=$(grep -c "$1" "$2"); echo reached' \
    _ '_PP_NORM' "$_pin_dir/install-no-norm") || true
_pin_guarded=$(sh -c 'set -e; _pn=$(grep -c "$1" "$2" || true); echo "reached count=$_pn"' \
    _ '_PP_NORM' "$_pin_dir/install-no-norm") || true
if [ -z "$_pin_bare" ] && [ "$_pin_guarded" = "reached count=0" ]; then
    pass "zero-match count: bare assignment aborts, guarded records 0 for the FAIL (#260 pin)"
else
    fail "zero-match count pin: bare='$_pin_bare' guarded='$_pin_guarded' (#260 pin)"
fi
# --- #261 rider pin (representative for the comment-strip riders swept
# this wave): comment out every _PP_NORM line in a scratch copy — the
# ridden count must drop to zero (no commented survivor), while the
# bare grep -c still sees the full total (the trap this class fixes:
# commented-out lines keep counting, #244 g W1). The expectations are
# derived from the real tree, not hard-coded, so legitimate _PP_NORM
# growth cannot false-red the pin.
sed '/_PP_NORM/s/^\([[:space:]]*\)/\1# /' "$INSTALL" >"$_pin_dir/install-norm-commented"
_norm_ridden=$(live_src "$_pin_dir/install-norm-commented" | grep -c '_PP_NORM' || true)
_norm_total=$(grep -c '_PP_NORM' "$INSTALL" || true)
_norm_bare=$(grep -c '_PP_NORM' "$_pin_dir/install-norm-commented" || true)
if [ "$_norm_ridden" = 0 ] && [ "$_norm_bare" = "$_norm_total" ]; then
    pass "comment-strip rider: commented-out _PP_NORM lines stop counting (#261 pin)"
else
    fail "comment-strip rider pin: ridden=$_norm_ridden bare=$_norm_bare total=$_norm_total (#261 pin)"
fi
rm -rf "$_pin_dir"

# --- pr-00263 a F2(b): OPENCODE_USER shape gate in config.sh (#243 e X1 mirror) -
# Extract and drive REAL (the uninstall-suite idiom): valid custom name
# and canonical literal pass through silently; the trailing-slash
# spelling that defangs the agent-home refusal falls back loudly; a
# newline-bearing value cannot forge a second transcript line (the WARN
# echo is sanitized — the pr-00263 a F9 class: exactly one WARN line, sanitized
# form present).
_f2bW="$(mktemp -d)"
# widen the (#280 c C1 / #280 d S2) EXIT/INT/TERM trap to this scratch
# dir (replaces the pin-block registration — both variables are set
# from here on)
trap 'rm -rf "$_pin_dir" "$_f2bW" "$_pp245w"' EXIT INT TERM
_f2bG="$(sed -n '/^case "$OPENCODE_USER" in$/,/^esac$/p' "$CONFIG")"
if [ -n "$_f2bG" ] && printf '%s' "$_f2bG" | grep -q 'falling back'; then
    pass "config.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
else
    fail "config.sh OPENCODE_USER shape gate extractable (pr-00263 a F2b)"
fi
_f2b_new=$(
    OPENCODE_USER=untest-agent
    eval "$_f2bG" 2>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_canon=$(
    OPENCODE_USER=opencode
    eval "$_f2bG" 2>>"$_f2bW/ok.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_bad=$(
    OPENCODE_USER="untest-agent/"
    eval "$_f2bG" 2>"$_f2bW/bad.log"
    printf '%s' "$OPENCODE_USER"
)
_f2b_nl=$(
    OPENCODE_USER="$(printf 'oco\nd')"
    eval "$_f2bG" 2>"$_f2bW/nl.log"
    printf '%s' "$OPENCODE_USER"
)
if [ "$_f2b_new" = "untest-agent" ] && [ "$_f2b_canon" = "opencode" ] &&
    [ ! -s "$_f2bW/ok.log" ] && [ "$_f2b_bad" = "opencode" ] &&
    grep -q 'WARN: invalid OPENCODE_USER value in install.conf' "$_f2bW/bad.log" &&
    [ "$_f2b_nl" = "opencode" ] &&
    [ "$(grep -c . "$_f2bW/nl.log")" = 1 ] &&
    grep -q 'oco?d' "$_f2bW/nl.log"; then
    pass "config.sh gate arms: passthrough silent, fallback loud, newline sanitized (pr-00263 a F2b)"
else
    fail "config.sh gate arms (pr-00263 a F2b)"
fi

# --- #896 (S3 sibling): the DEFAULT_USER twin gate in config.sh (the
# sourced-pipeline sweep find — the un_developer_user_gate contract).
# Extract and drive REAL (the same idiom): a flag-shaped value EMPTIES
# with the sanitized WARN (no canonical developer literal — the
# downstream consumers take their designed empty arms: the sudoers
# re-deploy refuses, the handover arms skip); a valid custom name and
# the empty value fall through untouched.
_du966G="$(sed -n '/^case "$DEFAULT_USER" in$/,/^esac$/p' "$CONFIG")"
if [ -n "$_du966G" ] && printf '%s' "$_du966G" | grep -q 'developer-addressed steps'; then
    pass "config.sh DEFAULT_USER shape gate extractable (#896 S3 sibling)"
else
    fail "config.sh DEFAULT_USER shape gate extractable (#896 S3 sibling)"
fi
_du966_flag=$(
    DEFAULT_USER="-n"
    eval "$_du966G" 2>"$_f2bW/du966-flag.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_ok=$(
    DEFAULT_USER="untest-agent"
    eval "$_du966G" 2>"$_f2bW/du966-ok.log"
    printf '%s' "$DEFAULT_USER"
)
_du966_empty=$(
    DEFAULT_USER=""
    eval "$_du966G" 2>"$_f2bW/du966-empty.log"
    printf '%s' "$DEFAULT_USER"
)
if [ "$_du966_flag" = "" ] &&
    grep -q 'WARN: invalid DEFAULT_USER value in install.conf' "$_f2bW/du966-flag.log" &&
    grep -qF "('-n')" "$_f2bW/du966-flag.log" &&
    [ "$_du966_ok" = "untest-agent" ] && [ ! -s "$_f2bW/du966-ok.log" ] &&
    [ "$_du966_empty" = "" ] && [ ! -s "$_f2bW/du966-empty.log" ]; then
    pass "config.sh DEFAULT_USER gate arms: flag empties loud, valid and empty passthrough silent (#896 S3 sibling)"
else
    fail "config.sh DEFAULT_USER gate arms (#896 S3 sibling; flag=$_du966_flag ok=$_du966_ok empty=$_du966_empty)"
fi

# --- pr-00263 a F10: agent-home refusals take getent alongside the literal
# spelling — a relocated agent home refuses too (the path policy lives in
# sh/path-sane.sh since issue #216; uninstall.sh twin; the opk/status.sh
# pattern).
live_src "$PATH_SANE" | grep -q '_pp_agent_home' &&
    pass "path policy agent-home refusal getent-aware (pr-00263 a F10)" ||
    fail "path policy agent-home refusal literal-only (pr-00263 a F10)"

# --- #353 / #313 phase 4: opk_policy_root — walk-up opk.json discovery ----------
# Behavioral pins on the real shipped function (sourced, not extracted:
# the walker must run exactly as doctor.sh and bin/opk load it). The
# #216 structural rule extends: exactly ONE definition, and the callers
# CALL it, never re-implement it. The count runs comment-stripped per
# conventions.md "Source-counting pins" (#357 a C5 — the ^-anchored
# pattern makes the rider a no-op in effect, the letter is kept).
DOCTOR="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/management/doctor.sh"
DOCTOR_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/doctor-core.sh"
OPK="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/bin/opk"
HANDOVER_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/handover-core.sh"
_opr_defs=$(live_src "$PATH_SANE" "$DOCTOR" "$DOCTOR_CORE" "$OPK" "$HANDOVER_CORE" |
    grep -c '^opk_policy_root() {' || true)
if [ "$_opr_defs" = 1 ] &&
    live_src "$DOCTOR_CORE" | grep -q 'opk_policy_root "$DOCTOR_ROOT"' &&
    live_src "$HANDOVER_CORE" | grep -q 'opk_policy_root "$_ho_policy_dir"' &&
    live_src "$DOCTOR" | grep -q '\. "$PS_LIB"' &&
    live_src "$OPK" | grep -q 'sh/path-sane.sh'; then
    pass "opk_policy_root defined once in the lib, called (not copied) by both consumers"
else
    fail "opk_policy_root defined once in the lib, called (not copied) by both consumers (defs=$_opr_defs)"
fi

OPRW="$(mktemp -d)"
# widen the registration (#357 a C1): a fresh trap on the same signals
# REPLACES the action -- registering only OPRW here dropped $_f2bW
# (created above) from its only cleanup path, one leaked /tmp dir per
# green run. The idiom the file documents: every scratch joins the trap
trap 'rm -rf "$_pin_dir" "$_f2bW" "$OPRW" "$_pp245w" "$_pp965w" "${_pp2_w:-}"' EXIT INT TERM
# shellcheck disable=SC1090
. "$PATH_SANE"
mkdir -p "$OPRW/proj/sub/deep" "$OPRW/other/mid"
: >"$OPRW/proj/opk.json"

# hit from depth: the project root is found upward
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/proj/sub/deep")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/proj" ]; then
    pass "walk-up finds the root from deep inside"
else
    fail "walk-up finds the root from deep inside (rc=$_opr_rc out=$_opr_out)"
fi

# hit at depth 0: the start dir itself carries the policy
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/proj")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/proj" ]; then
    pass "start dir carrying opk.json is its own root"
else
    fail "start dir carrying opk.json is its own root (rc=$_opr_rc out=$_opr_out)"
fi

# nearest wins: a nested opk.json shadows the parent's
: >"$OPRW/proj/sub/opk.json"
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/proj/sub/deep")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/proj/sub" ]; then
    pass "nearest opk.json wins over a parent's"
else
    fail "nearest opk.json wins over a parent's (rc=$_opr_rc out=$_opr_out)"
fi
rm -f "${OPRW:?}/proj/sub/opk.json"

# no hit: rc 1, no output (the caller keeps its start dir). Environment
# assumption (marked, L4): no opk.json exists at the mktemp ancestors
# (/tmp, /) — the walker runs the full chain to / here
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/other/mid")" || _opr_rc=$?
if [ "$_opr_rc" = 1 ] && [ -z "$_opr_out" ]; then
    pass "no hit anywhere: rc 1, no output"
else
    fail "no hit anywhere: rc 1, no output (rc=$_opr_rc out=$_opr_out)"
fi

# trailing slash and the root dir input stay usable (${1%/} normalizes;
# "/" walks to its own check then stops -- no opk.json at / assumed)
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/proj/sub/")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/proj" ]; then
    pass "trailing-slash start dir normalizes"
else
    fail "trailing-slash start dir normalizes (rc=$_opr_rc out=$_opr_out)"
fi
_opr_rc=0
_opr_out="$(opk_policy_root /)" || _opr_rc=$?
if [ "$_opr_rc" = 1 ] && [ -z "$_opr_out" ]; then
    pass "'/' input: walks its own check, stops (env: no /opk.json)"
else
    fail "'/' input: walks its own check, stops (env: no /opk.json, rc=$_opr_rc out=$_opr_out)"
fi

# a symlinked opk.json counts ([ -f ] follows — the documented contract)
mkdir -p "$OPRW/slink"
printf '{"containerTrees":[]}\n' >"$OPRW/target.json"
ln -s ../target.json "$OPRW/slink/opk.json"
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/slink")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/slink" ]; then
    pass "symlinked opk.json counts as a hit"
else
    fail "symlinked opk.json counts as a hit (rc=$_opr_rc out=$_opr_out)"
fi

# broken markers are NOT markers (#357 a B3): a dangling opk.json
# symlink and a symlink-to-directory both fail [ -f ] — the walk
# continues to the next ancestor, whose policy then governs (the
# reported root is the one whose policy was read)
mkdir -p "$OPRW/brok/sub" "$OPRW/brok2/sub"
ln -s no-such-target "$OPRW/brok/sub/opk.json"
: >"$OPRW/brok/opk.json"
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/brok/sub")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/brok" ]; then
    pass "dangling opk.json symlink is no marker -- ancestor wins"
else
    fail "dangling opk.json symlink is no marker -- ancestor wins (rc=$_opr_rc out=$_opr_out)"
fi
mkdir -p "$OPRW/dirmarker"
ln -s "$OPRW/dirmarker" "$OPRW/brok2/sub/opk.json"
: >"$OPRW/brok2/opk.json"
_opr_rc=0
_opr_out="$(opk_policy_root "$OPRW/brok2/sub")" || _opr_rc=$?
if [ "$_opr_rc" = 0 ] && [ "$_opr_out" = "$OPRW/brok2" ]; then
    pass "symlink-to-dir opk.json is no marker -- ancestor wins"
else
    fail "symlink-to-dir opk.json is no marker -- ancestor wins (rc=$_opr_rc out=$_opr_out)"
fi

# out-of-contract input refuses, never hangs (#357 a A1): a slash-less
# argument cannot progress through ${var%/*} -- pre-fix that looped
# forever (timeout rc 124); the guard must answer rc 1 fast. timeout
# needs an EXECUTABLE, so the call re-sources the lib in a child shell;
# it is the discriminator: without it a regression would hang the suite
# instead of reddening it. cd into scratch first: the "." pin's first
# check reads ./opk.json at the CURRENT cwd -- an opk.json there (a kit
# dev running the suite from a project root) would flip it
_opr_rc=0
_opr_out="$(
    cd "$OPRW/other/mid" &&
        timeout 10 sh -c '. "$1"; opk_policy_root "$2"' x "$PATH_SANE" .
)" || _opr_rc=$?
if [ "$_opr_rc" = 1 ] && [ -z "$_opr_out" ]; then
    pass "slash-less input: rc 1, no output, no hang (A1)"
else
    fail "slash-less input: rc 1, no output, no hang (A1, rc=$_opr_rc out=$_opr_out)"
fi
_opr_rc=0
_opr_out="$(
    cd "$OPRW/other/mid" &&
        timeout 10 sh -c '. "$1"; opk_policy_root "$2"' x "$PATH_SANE" rel/deep
)" || _opr_rc=$?
if [ "$_opr_rc" = 1 ] && [ -z "$_opr_out" ]; then
    pass "relative input with slashes: refuses too, no hang (A1)"
else
    fail "relative input with slashes: refuses too, no hang (A1, rc=$_opr_rc out=$_opr_out)"
fi

# --- #965: the kit's own surfaces in the developer home are never roots --------
# Writer behavioral: the blacklist is fully lexical (no fs access), so the
# fictional home no real host carries drives every arm. PROJECT_TILDE_HOME
# points at that prefix; the four kit surfaces and everything below them
# refuse with the principle message; siblings, .config itself and
# prefix-adjacent names stay registrable; the whole home itself REFUSES
# (#1210 — the row names the rc-file reach; the #965/#1166 warning rows
# are retired); an existing FILE refuses (the rc hooks
# make the dev home's dotfiles kit write targets), a not-yet-existing path
# still passes (plan-time allowance). Reader parity: every reader that
# runs the root-run loop over conf roots carries the same surface set —
# dropping a name from any one of them redds here.
_pp965w="$(mktemp -d)"
UPDATE_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/update-core.sh"
UNINSTALL_CORE="$SCRIPT_DIR/../../files/opencode-permissions-kit-lib/sh/uninstall-core.sh"
_pp965_save="$PROJECT_TILDE_HOME"
PROJECT_TILDE_HOME="/home/some-user-max-mustermann"
for _pp965_p in \
    "/home/some-user-max-mustermann/.opencode" \
    "/home/some-user-max-mustermann/.opencode/bin" \
    "/home/some-user-max-mustermann/.config/opencode" \
    "/home/some-user-max-mustermann/.config/opencode/themes" \
    "/home/some-user-max-mustermann/.config/openchamber" \
    "/home/some-user-max-mustermann/.ddev" \
    "/home/some-user-max-mustermann/.ddev/sub"; do
    _pp965_err="$(project_path_sane "$_pp965_p" 2>&1 >/dev/null)" && _pp965_rc=0 || _pp965_rc=$?
    if [ "$_pp965_rc" -eq 1 ] &&
        printf '%s' "$_pp965_err" | grep -qF "agent-shared roots"; then
        pass "kit surface refuses with the principle message: $_pp965_p (#965)"
    else
        fail "kit surface must refuse with the principle message: $_pp965_p (rc=$_pp965_rc err=$_pp965_err) (#965)"
    fi
done
_pp965_ok=0
for _pp965_p in \
    "/home/some-user-max-mustermann/dev" \
    "/home/some-user-max-mustermann/.config" \
    "/home/some-user-max-mustermann/.config/otherapp" \
    "/home/some-user-max-mustermann/.opencodekit" \
    "/home/some-user-max-mustermann/not-yet-dir"; do
    if project_path_sane "$_pp965_p" 2>/dev/null; then
        _pp965_ok=$((_pp965_ok + 1))
    else
        fail "the blacklist must not over-refuse: $_pp965_p stays registrable (#965)"
    fi
done
if [ "$_pp965_ok" -eq 5 ]; then
    pass "siblings, .config itself, prefix-adjacent name and future dir pass (#965)"
else
    fail "acceptance count broken ($_pp965_ok/5) (#965)"
fi
_pp965_wh_err="$(project_path_sane "/home/some-user-max-mustermann" 2>&1 >/dev/null)" &&
    _pp965_wh_rc=0 || _pp965_wh_rc=$?
if [ "$_pp965_wh_rc" -eq 1 ] &&
    printf '%s' "$_pp965_wh_err" | grep -qF "is your whole home" &&
    printf '%s' "$_pp965_wh_err" | grep -qF "register project subdirectories"; then
    pass "whole home refuses: rc 1 + the rc-file reach named on stderr (#1210)"
else
    fail "whole home must refuse with the rc-file reach message""\
 (rc=$_pp965_wh_rc err=$_pp965_wh_err) (#1210)"
fi
# The getent leg (the pr-00263 a F10 twin): a RELOCATED developer home —
# DEFAULT_USER resolving to a home that is neither PROJECT_TILDE_HOME nor
# $HOME — refuses too. Child-shell drive (the #340 sourcing idiom): the
# stub getent answers for the fictional user, the suite shell keeps its
# own environment; /var/home is outside the FHS blocklist, so the refusal
# can only come from the whole-home arm. The subpath control proves the
# leg is exact-match (no over-refusal below the relocated home).
_pp1210_getent="$(PP_STUB="$_ppge_w/bin" PP_GETENT_HOME=/var/home/some-user-max-mustermann sh -c '
    . "$1"
    DEFAULT_USER=some-user-max-mustermann
    PATH="$PP_STUB:$PATH"
    export PATH
    PROJECT_TILDE_HOME=/home/some-user-max-mustermann
    HOME=/home/some-user-max-mustermann
    project_path_sane "/var/home/some-user-max-mustermann" 2>/dev/null && echo ALLOWED || echo REFUSED
' _ "$PATH_SANE" 2>/dev/null)" || true
_pp1210_sub="$(PP_STUB="$_ppge_w/bin" PP_GETENT_HOME=/var/home/some-user-max-mustermann sh -c '
    . "$1"
    DEFAULT_USER=some-user-max-mustermann
    PATH="$PP_STUB:$PATH"
    export PATH
    PROJECT_TILDE_HOME=/home/some-user-max-mustermann
    HOME=/home/some-user-max-mustermann
    project_path_sane "/var/home/some-user-max-mustermann/dev" 2>/dev/null && echo ALLOWED || echo REFUSED
' _ "$PATH_SANE" 2>/dev/null)" || true
if [ "$_pp1210_getent" = "REFUSED" ] && [ "$_pp1210_sub" = "ALLOWED" ]; then
    pass "relocated developer home refuses via the getent leg; its subpath stays registrable (#1210)"
else
    fail "getent leg broken (home=$_pp1210_getent sub=$_pp1210_sub) (#1210)"
fi
# --- hostile-cwd planted getent (issue #1278, the #1205 arm shape) -----------------
# The tilde helper's lookup must never execute a cwd-planted getent: the
# drive runs FROM a scratch cwd whose bin/ carries a plain 755 getent
# with PATH="bin:$PATH" (a RELATIVE first element). The gate refuses the
# non-verdict — the marker the plant would write stays absent and
# PROJECT_TILDE_HOME keeps the $HOME fallback (the stale-SUDO_USER arm's
# inert shape; a resolvable answer would need the plant to execute).
mkdir -p "${_ppge_w:?}/hostile/bin"
printf '#!/bin/sh\n: >"%s/pp1278-marker"\n' "$_ppge_w" >"${_ppge_w:?}/hostile/bin/getent"
chmod 755 "${_ppge_w:?}/hostile/bin/getent"
_tth=""
_tth="$(cd "${_ppge_w:?}/hostile" && sh -c '
    . "$1"
    HOME=/root
    SUDO_USER=some-user-max-mustermann
    id() { [ "$1" = "-u" ] && printf "0\n"; }
    PATH="bin:$PATH"
    export PATH
    path_sane_tilde_home && printf "%s" "$PROJECT_TILDE_HOME"
' _ "$PATH_SANE" 2>/dev/null)" || true
if [ "$_tth" = "/root" ] && [ ! -e "${_ppge_w:?}/pp1278-marker" ]; then
    pass "hostile-cwd planted getent: gate refuses the non-verdict, marker never written, \$HOME fallback kept (#1278)"
else
    fail "hostile-cwd planted getent arm (tth=${_tth:-nothing} marker=$([ -e "${_ppge_w:?}/pp1278-marker" ] && echo present || echo absent)) (#1278)"
fi
rm -rf "${_ppge_w:?}"
# --- round a A1: an ALIAS spelling of the whole home refuses ------------
# The symlink arm's own refusal coaches "register the target directory
# instead" — the target spelling of a symlinked home entry is a real
# directory no lexical compare sees. The realpath leg resolves both
# operands and refuses the match. Child-shell drive with a realpath
# STUB over FICTIONAL paths (the #340 sourcing idiom): a real scratch
# dir would sit under /tmp — the writer's own blocklist refuses /tmp/*
# silently — so the fs-backed fixture class is unusable here; the stub
# resolves the two fictional spellings and errors otherwise (the leg's
# failure-degrade), and DEFAULT_USER stays unset so the getent legs are
# out — a refusal can only come from the resolved _pp_th leg.
_ppA1_alias="$(sh -c '
    . "$1"
    realpath() {
        case "$1" in
            /home/alias-host/passwd-link) printf "%s" "/home/alias-host/real-home" ;;
            /home/alias-host/real-home) printf "%s" "/home/alias-host/real-home" ;;
            *) return 1 ;;
        esac
    }
    PROJECT_TILDE_HOME=/home/alias-host/passwd-link
    HOME=/home/alias-host/passwd-link
    project_path_sane "$2" 2>/dev/null && echo ALLOWED || echo REFUSED
' _ "$PATH_SANE" "/home/alias-host/real-home")" || true
_ppA1_sub="$(sh -c '
    . "$1"
    realpath() {
        case "$1" in
            /home/alias-host/passwd-link) printf "%s" "/home/alias-host/real-home" ;;
            /home/alias-host/real-home) printf "%s" "/home/alias-host/real-home" ;;
            *) return 1 ;;
        esac
    }
    PROJECT_TILDE_HOME=/home/alias-host/passwd-link
    HOME=/home/alias-host/passwd-link
    project_path_sane "$2" 2>/dev/null && echo ALLOWED || echo REFUSED
' _ "$PATH_SANE" "/home/alias-host/real-home/projects")" || true
if [ "$_ppA1_alias" = "REFUSED" ] && [ "$_ppA1_sub" = "ALLOWED" ]; then
    pass "alias spelling of the whole home refuses via the resolved leg; its subpath stays registrable (round a A1)"
else
    fail "resolved leg broken (alias=$_ppA1_alias sub=$_ppA1_sub) (round a A1)"
fi
# --- round b B1: the resolved-leg result vars carry the empty-init -------
# A set -eu caller with DEFAULT_USER shape-gated to empty (config.sh's
# sanitized-WARN path) and an existing operand expands `_pp_dev_res` at
# the refusal condition; without the reader-mirror empty-init the run
# aborts un-named ("parameter not set", rc 2) instead of the documented
# inert degrade. Child drive: set -eu + the realpath stub over fictional
# paths + DEFAULT_USER empty. The operand resolves DIFFERENTLY from the
# tilde home — the third disjunct must be FALSE so evaluation REACHES
# the fourth, whose `_pp_dev_res` expansion is the abort (an earlier
# fixture hit the || short-circuit: the tilde-resolved match decided the
# condition before the unset var was ever touched). Expected: the run
# reaches ALLOWED (no match, no abort), never the abort.
_ppB1="$(sh -c '
    set -eu
    . "$1"
    realpath() {
        case "$1" in
            /home/alias-host/passwd-link) printf "%s" "/home/alias-host/real-home" ;;
            /home/alias-host/real-home) printf "%s" "/home/alias-host/real-home" ;;
            /home/alias-host/other-real) printf "%s" "/home/alias-host/other-real" ;;
            *) return 1 ;;
        esac
    }
    PROJECT_TILDE_HOME=/home/alias-host/passwd-link
    HOME=/home/alias-host/passwd-link
    DEFAULT_USER=""
    project_path_sane "$2" 2>/dev/null && echo ALLOWED || echo REFUSED
' _ "$PATH_SANE" "/home/alias-host/other-real")" || true
case "$_ppB1" in
    ALLOWED)
        pass "set -eu caller with shape-gated DEFAULT_USER degrades inert, no abort (round b B1)"
        ;;
    *)
        fail "resolved-leg empty-init broken (got ${_ppB1:-<abort>}) (round b B1)"
        ;;
esac
# Round a A2/A3 + A1 reader parity: the refresh mirror carries the
# writer's getent leg, update-core's arm the SUDO_USER fallback, and
# every site carries its realpath leg (per-site operand-distinct
# fragments — a dropped leg reddens its row).
_ppA1_mirror=0
live_src "$PATH_SANE" | grep -qF 'realpath "$_pp" 2>/dev/null || true' && _ppA1_mirror=$((_ppA1_mirror + 1)) || fail "writer realpath leg missing (round a A1)"
live_src "$UPDATE_CORE" | grep -qF 'realpath "$root" 2>/dev/null || true' && _ppA1_mirror=$((_ppA1_mirror + 1)) || fail "update-core realpath leg missing (round a A1)"
live_src "$UNINSTALL_CORE" | grep -qF 'realpath "${root%/}" 2>/dev/null || true' && _ppA1_mirror=$((_ppA1_mirror + 1)) || fail "uninstall-core realpath leg missing (round a A1)"
live_src "$CONFIG" | grep -qF 'realpath "$p" 2>/dev/null || true' && _ppA1_mirror=$((_ppA1_mirror + 1)) || fail "config.sh realpath leg missing (round a A1)"
if [ "$_ppA1_mirror" -eq 4 ]; then
    pass "resolved-path leg present in writer + all 3 reader mirrors (round a A1)"
else
    fail "realpath mirror count broken ($_ppA1_mirror/4) (round a A1)"
fi
live_src "$CONFIG" | grep -qF '_rf_dev_getent="$(getent passwd "$DEFAULT_USER"' &&
    pass "refresh mirror carries the getent leg (round a A2)" ||
    fail "config.sh refresh must carry the getent DEFAULT_USER leg (round a A2)"
# Health-gate tripwires (issue #1278): the writer and the refresh mirror
# gate getent health before every by-name exec — a reverted gate reds.
check_live "tilde helper gates getent health before the by-name exec (#1278)" \
    "$PATH_SANE" -qF '/*) [ -x "$_th_ge_bin" ] && _th_ge_ok=1 ;;'
check_live "path policy gates getent health before both by-name execs (#1278)" \
    "$PATH_SANE" -qF '/*) [ -x "$_pp_ge_bin" ] && _pp_ge_ok=1 ;;'
check_live "config refresh gates getent health before both by-name execs (#1278)" \
    "$CONFIG" -qF '/*) [ -x "$_rf_ge_bin" ] && _rf_ge_ok=1 ;;'
live_src "$UPDATE_CORE" | grep -qF 'getent passwd "$SUDO_USER"' &&
    pass "update-core arm carries the SUDO_USER fallback (round a A3)" ||
    fail "update-core whole-home arm must carry the SUDO_USER fallback (round a A3)"
: >"$_pp965w/afile"
_pp965_f_err="$(project_path_sane "$_pp965w/afile" 2>&1 >/dev/null)" && _pp965_f_rc=0 || _pp965_f_rc=$?
if [ "$_pp965_f_rc" -eq 1 ] &&
    printf '%s' "$_pp965_f_err" | grep -qF "exists and is not a directory"; then
    pass "existing file root refuses (the not-a-directory arm fires before the blocklist) (#965)"
else
    fail "existing file must refuse with the directory message (rc=$_pp965_f_rc err=$_pp965_f_err) (#965)"
fi
# Reader parity: the four-name loop line in the writer and every reader
# twin (update-core baseline, uninstall revert, config.sh refresh) —
# one extraction line each, so a dropped name or a dropped mirror reddens.
# Each reader also carries its skip row (the loop line alone could rot into
# an empty body), matched per site's own message spelling.
_pp965_names=".opencode .config/opencode .config/openchamber .ddev"
_pp965_mirror=0
for _pp965_site in "$PATH_SANE" "$UPDATE_CORE" "$UNINSTALL_CORE" "$CONFIG"; do
    _pp965_line="$(live_src "$_pp965_site" |
        grep -oE 'for [_A-Za-z0-9]+ in \.opencode \.config/opencode \.config/openchamber \.ddev' |
        head -1 | sed 's/^.* in //')"
    _pp965_row=0
    case "$_pp965_site" in
        *path-sane.sh)
            live_src "$_pp965_site" | grep -qF 'agent-shared roots' && _pp965_row=1
            ;;
        *uninstall-core.sh)
            live_src "$_pp965_site" | grep -qF "Skipping the kit's own surface" && _pp965_row=1
            ;;
        *)
            live_src "$_pp965_site" | grep -qF "the kit's own" && _pp965_row=1
            live_src "$_pp965_site" | grep -qF 'in the developer home' && _pp965_row=1
            ;;
    esac
    if [ "$_pp965_line" = "$_pp965_names" ] && [ "$_pp965_row" -eq 1 ]; then
        _pp965_mirror=$((_pp965_mirror + 1))
    else
        fail "kit-surface set or skip row drifted in ${_pp965_site##*/} (got: ${_pp965_line:-<none>}) (#965)"
    fi
done
if [ "$_pp965_mirror" -eq 4 ]; then
    pass "kit-surface set identical in writer + all 3 reader mirrors (#965)"
else
    fail "kit-surface mirror count broken ($_pp965_mirror/4) (#965)"
fi
# Reader parity for the whole-home refusal (#1210): every conf reader
# that runs the root-run loop carries the exact-match arm against its
# developer-home base plus its loud skip row — a dropped arm or a
# dropped mirror reddens here. The uninstaller keeps its own echo
# idiom; the other two readers share the ui_warn spelling.
_pp1210_mirror=0
for _pp1210_site in "$UPDATE_CORE" "$UNINSTALL_CORE" "$CONFIG"; do
    _pp1210_row=0
    case "$_pp1210_site" in
        *uninstall-core.sh)
            live_src "$_pp1210_site" | grep -qF "Skipping your whole home" && _pp1210_row=1
            ;;
        *)
            live_src "$_pp1210_site" | grep -qF "your whole home — never a project root" && _pp1210_row=1
            live_src "$_pp1210_site" | grep -qF "register project subdirectories" && _pp1210_row=1
            ;;
    esac
    if [ "$_pp1210_row" -eq 1 ]; then
        _pp1210_mirror=$((_pp1210_mirror + 1))
    else
        fail "whole-home skip arm drifted in ${_pp1210_site##*/} (#1210)"
    fi
done
if [ "$_pp1210_mirror" -eq 3 ]; then
    pass "whole-home skip arm present in all 3 reader mirrors (#1210)"
else
    fail "whole-home mirror count broken ($_pp1210_mirror/3) (#1210)"
fi
PROJECT_TILDE_HOME="$_pp965_save"

# the widened trap survives (#357 a C1): a later trap registration
# REPLACES the action -- the LAST rm -rf trap in this file must still
# name every scratch dir created above it. Static on purpose: a
# behavioral leak pin over /tmp would race foreign processes
_opr_traps=$(grep -n "^trap 'rm -rf" "$0" | tail -1 | cut -d: -f2-)
case "$_opr_traps" in
    *'$_pin_dir'*'$_f2bW'*'$OPRW'*'$_pp245w'*'$_pp965w'*'"${_pp2_w:-}"'*)
        pass "final trap registration still covers every scratch dir (C1)"
        ;;
    *)
        fail "final trap registration still covers every scratch dir (C1, got: $_opr_traps)"
        ;;
esac
rm -rf "${OPRW:?}"
rm -rf "${_pp965w:?}"

echo ""
# --- #1075 pr 2: the shared gate renders caller paths through the twin ---------
# path-sane's refusal/warning rows render caller-passed paths through the
# A4 twin (_pp_disp, armed once after the tilde expansion settles). The
# cntrl+backslash gate upstream (the #670 a L2 gate) refuses control
# bytes, so the live hostile class at these rows is the C1 range: the
# drives plant a raw 0x9B (CSI on a legacy 8-bit terminal — passes the
# cntrl gate, which covers only 0x00-0x1F/0x7F) and assert the
# '?'-masked render plus the raw byte's absence. Captures are stderr-only
# row captures (2>&1 >/dev/null) — the absence legs are sound unscoped
# (the capture carries the gate's rows only; path-sane emits no log
# channel).
_pp2_w="$(mktemp -d)"
_pp2_esc="$_pp2_w/tui$(printf '\233')esc"
mkdir -p "${_pp2_esc:?}"
ln -s target "$_pp2_w/li$(printf '\233')nk"
: >"$_pp2_w/file$(printf '\233')x"
_pp2_link_err="$(project_path_sane "$_pp2_w/li$(printf '\233')nk" 2>&1 >/dev/null)" &&
    _pp2_link_rc=0 || _pp2_link_rc=$?
if [ "$_pp2_link_rc" -eq 1 ] &&
    printf '%s' "$_pp2_link_err" | grep -qF "refused: '$_pp2_w/li?nk' is a symlink" &&
    ! printf '%s' "$_pp2_link_err" | grep -q "$(printf '\233')"; then
    pass "symlink refusal renders a C1-byte root through the twin (#1075 pr 2)"
else
    fail "symlink refusal twin drive broken (rc=$_pp2_link_rc err=$(printf '%s' "$_pp2_link_err" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
_pp2_file_err="$(project_path_sane "$_pp2_w/file$(printf '\233')x" 2>&1 >/dev/null)" &&
    _pp2_file_rc=0 || _pp2_file_rc=$?
if [ "$_pp2_file_rc" -eq 1 ] &&
    printf '%s' "$_pp2_file_err" | grep -qF "refused: '$_pp2_w/file?x' exists and is not a directory" &&
    ! printf '%s' "$_pp2_file_err" | grep -q "$(printf '\233')"; then
    pass "file refusal renders a C1-byte root through the twin (#1075 pr 2)"
else
    fail "file refusal twin drive broken (rc=$_pp2_file_rc err=$(printf '%s' "$_pp2_file_err" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
# The kit-surface and whole-home arms sit AFTER the system-root blocklist,
# which refuses /tmp/* silently — the drives use literal home-shaped paths
# outside the blocklist (the #965 idiom; both arms are purely lexical, no
# real directory needed).
_pp2_home="/home/some-user-max-mustermann/tui$(printf '\233')esc"
_pp2_ks_err="$(PROJECT_TILDE_HOME="$_pp2_home" project_path_sane "$_pp2_home/.config/opencode" 2>&1 >/dev/null)" &&
    _pp2_ks_rc=0 || _pp2_ks_rc=$?
if [ "$_pp2_ks_rc" -eq 1 ] &&
    printf '%s' "$_pp2_ks_err" | grep -qF "refused: '/home/some-user-max-mustermann/tui?esc/.config/opencode'" &&
    printf '%s' "$_pp2_ks_err" | grep -qF "covers the kit's own .config/opencode in your home" &&
    ! printf '%s' "$_pp2_ks_err" | grep -q "$(printf '\233')"; then
    pass "kit-surface refusal renders a C1-byte tilde home through the twin (#1075 pr 2)"
else
    fail "kit-surface twin drive broken (rc=$_pp2_ks_rc err=$(printf '%s' "$_pp2_ks_err" | tr -d '\000-\037\177')) (#1075 pr 2)"
fi
_pp2_wh_err="$(PROJECT_TILDE_HOME="$_pp2_home" project_path_sane "$_pp2_home" 2>&1 >/dev/null)" &&
    _pp2_wh_rc=0 || _pp2_wh_rc=$?
if [ "$_pp2_wh_rc" -eq 1 ] &&
    printf '%s' "$_pp2_wh_err" | grep -qF "refused: '/home/some-user-max-mustermann/tui?esc' is your whole home" &&
    ! printf '%s' "$_pp2_wh_err" | grep -q "$(printf '\233')"; then
    pass "whole-home refusal renders the getent-class home through the twin (#1075 pr 2, #1210)"
else
    fail "whole-home twin drive broken (rc=$_pp2_wh_rc err=$(printf '%s' "$_pp2_wh_err" | tr -d '\000-\037\177')) (#1075 pr 2, #1210)"
fi
check_live "path-sane arms the shared display twin (construct pin, #1075 pr 2)" \
    "$PATH_SANE" -Fq '_pp_disp="$(printf'
check_live "path-sane symlink row renders the twin (row pin, wrap-grepped; #1075 pr 2)" \
    "$PATH_SANE" -Fq "refused: '\$_pp_disp' is a symlink"
check_live "path-sane file row renders the twin (row pin, #1075 pr 2)" \
    "$PATH_SANE" -Fq "refused: '\$_pp_disp' exists and is not a directory"
check_live "path-sane kit-surface row renders the twin (row pin, wrap-grepped; #1075 pr 2)" \
    "$PATH_SANE" -Fq "refused: '\$_pp_disp' covers the kit's own"
check_live "path-sane whole-home row renders the twin (row pin, wrap-grepped; #1075 pr 2, #1210)" \
    "$PATH_SANE" -Fq "refused: '\$_pp_disp' is your whole home"

if [ "$failures" -gt 0 ]; then
    echo "${RED}$failures test(s) failed${NC}"
    exit 1
fi
echo "${GREEN}All project path policy tests passed.${NC}"
exit 0
