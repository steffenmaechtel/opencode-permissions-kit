#!/bin/sh
# test-rm-census.sh -- the standing zero gate over bare cleanup rms
# (issue #1284; the #1211 class, tree-wide after the 3-PR split landed).
#
# The class: an `rm` whose failure the enclosing arm does not consume --
# under `set -e` a failing rm in a kill position ends the run (or the
# trap body) with rm's rc while the designed behavior after it never
# fires. Fix shape: `rm ... || true` (pr-1209 b C2, the house idiom).
# The walker is tests/unit/lib/rm_census.py (reuses the pinned
# rider_detect joiner/tokenizer plus leg_census's heredoc blanker --
# single-sourced quoting machinery, not a re-derivation; the blanker's
# comment-awareness fix rides this wave, #1284).
#
# Arms (fixtures written to scratch; tags keep the assertions
# rm-census-specific):
#   members (flag exactly once each): rm-led, sudo-wrapper, _x_sudo
#     wrapper, ${VAR-sudo} wrapper, AND-OR final, backslash continuation,
#     trailing-&& join, if-body, do-body, case-arm command, $( ) capture,
#     2>/dev/null no-mitigation, ;-separated, apostrophe trailing comment,
#     quoted-#-then-rm, ${V#x} then rm, case statement with pattern+arm,
#     trap-action string (plain, `; exit 130`, `--`, double-quoted),
#     trap-head with a trailing rm leg (a B1), then-body with an elif
#     behind it (a B2 control), bare pipeline (a B3 control),
#   non-members (zero rows): || true, || :, || { split lines, trailing-||
#     join, || assignment handler, && non-final exemption, ! negation
#     (bare and wrapper), if condition, elif condition behind an earlier
#     then (a B2), designed helper (un_rc_q), argument position, string
#     prose, comment line, commented handler (|| true # note), case
#     pattern `rm)`, function definition named rm, backtick substitution
#     (documented residual), pipeline consumed at its end (a B3),
#     ||-consumed capture (a B5), while-condition rm (a B5), heredoc body,
#     comment-apostrophe heredoc (the #1284 blanker regression arm),
#   guards: no-args rc 1, unreadable file rc 2, clean file rc 0.
#
# Discrimination-power note (round a B4): the comment-CUT rules are
# pinned by rmc16/rmc17 (a broken cut_comment reds the quoted-# and
# ${V#x} arms); rmc15 pins parse-survival over apostrophe comments (the
# tokenizer's pass-2 rescue yields the same verdict either way -- it
# does NOT discriminate the cut), and rmn13/rmn14 are multi-masked
# coverage rows (join/cut/pos rules all mask them). The suite's
# claimed power is the 26 member + 21 non-member rows above, with the
# cut-pinning arms named.
#
# The standing gate: the corpus (files/ + scripts/*.sh, shell-syntax
# files -- .sh suffix or `#!/bin/sh` first line) must yield EXACTLY the
# allowlist rows below (set equality both directions): every designed
# non-member is a named row, every other finding reddens. Sabotage duty
# (committed tree, then content-based restore + re-run green): plant a
# bare rm (rm-led AND mid-line AND trap-action-string forms) into any
# corpus file and observe the gate red with the planted row; delete a
# guard the wave applied and observe the gate red on the drifted row.
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/lib/harness.sh"

TOOL="$SCRIPT_DIR/lib/rm_census.py"
REPO="$SCRIPT_DIR/../.."
WORK="$(work_new)"

# --- guards --------------------------------------------------------------------
_g_rc=0
_g_out="$(python3 "$TOOL" 2>&1)" || _g_rc=$?
check "guard: no files given fails loud (rc 1)" [ "$_g_rc" = 1 ]
# Captured-output pins: raw printf-stdin shape, not the strict sh -c
# grammar -- the capture carries no comment-line structure, so the
# rider demand does not apply (conventions.md "Source-counting pins");
# the sh -c spelling gates as rule 3 since #1228 registered the
# same-dir TOOL binding transitively into the captures.
if printf '%s' "$_g_out" | grep -q 'rm_census.py: no files given'; then
    pass "guard: the no-files message names the tool"
else
    fail "guard: the no-files message names the tool"
fi

_g2_rc=0
_g2_out="$(python3 "$TOOL" "$WORK/does-not-exist.sh" 2>&1)" || _g2_rc=$?
check "guard: unreadable file fails loud (rc 2, no silent corpus shrink)" [ "$_g2_rc" = 2 ]
if printf '%s' "$_g2_out" | grep -qF "unreadable $WORK/does-not-exist.sh"; then
    pass "guard: the unreadable message names the file"
else
    fail "guard: the unreadable message names the file"
fi

printf '%s\n' 'echo clean' >"$WORK/clean.sh"
_g3_rc=0
_g3_out="$(python3 "$TOOL" "$WORK/clean.sh" 2>&1)" || _g3_rc=$?
check "guard: clean file scans rc 0" [ "$_g3_rc" = 0 ]
_g3_n="$(printf '%s\n' "$_g3_out" | grep -c '^BARE' || true)"
check "guard: clean file yields zero member rows" [ "$_g3_n" = 0 ]

# --- member arms -----------------------------------------------------------------
# Fixture lines with quotes/apostrophes use double-quoted printf args;
# every line carries an rmcNN tag the row assertions grep.
printf '%s\n' \
    'rm -f "$rmc01"' \
    'sudo rm -rf "$rmc02"' \
    '_x_sudo rm -f "$rmc03"' \
    '${X_SUDO-sudo} rm -rf "$rmc04"' \
    'true && rm -f "$rmc05"' \
    'foo bar && rm -rf "$rmc06"' \
    'rm -f \' \
    '    "$rmc07"' \
    'true && \' \
    '    rm -f "$rmc08"' \
    'foo &&' \
    '    rm -f "$rmc22"' \
    'if [ -n "$rmc09" ]; then rm -f "$rmc09"; fi' \
    'while read rmc10x; do rm -f "$rmc10"; done' \
    'x) rm -f "$rmc11";;' \
    'out12=$(rm -f "$rmc12")' \
    'rm -f "$rmc13" 2>/dev/null' \
    'echo pre; rm -f "$rmc14"; echo post' \
    "rm -f \"\$rmc15\" # doesn't matter" \
    'echo "#fff16"; rm -f "$rmc16"' \
    'n17=${rmc17#a}; rm -f "$rmc17"' \
    'case $rmc18 in rm) echo pat;; *) rm -f "$rmc18";; esac' \
    "trap 'rm -f \"\$rmc19\"' EXIT" \
    "trap 'rm -f \"\$rmc20\"; exit 130' INT TERM" \
    "trap -- 'rm -rf \"\$rmc21\"' EXIT" \
    "trap 'echo t23' EXIT; rm -f \"\$rmc23\"" \
    'if false; then rm -f "$rmc24"; elif :; then :; fi' \
    'rm -f "$rmc25" | grep y' \
    'trap "rm -f \"\$rmc26\"" EXIT' \
    >"$WORK/members.sh"
_m_out="$(python3 "$TOOL" "$WORK/members.sh" 2>/dev/null)"
_m_n="$(printf '%s\n' "$_m_out" | grep -c '^BARE' || true)"
check "member arms: the member fixture yields exactly 26 rows" [ "$_m_n" = 26 ]
for _tag in rmc01 rmc02 rmc03 rmc04 rmc05 rmc06 rmc07 rmc08 rmc09 rmc10 \
    rmc11 rmc12 rmc13 rmc14 rmc15 rmc16 rmc17 rmc18 rmc19 rmc20 rmc21 \
    rmc22 rmc23 rmc24 rmc25 rmc26; do
    _n="$(printf '%s\n' "$_m_out" | grep -c "$_tag" || true)"
    check "member arm: $_tag flags exactly once" [ "$_n" = 1 ]
done

# --- non-member arms --------------------------------------------------------------
printf '%s\n' \
    'rm -f "$rmn01" || true' \
    'rm -f "$rmn02" || :' \
    'rm -rf "$rmn03" || {' \
    '    echo handled' \
    '}' \
    'rm -rf "$rmn04" ||' \
    '    _rmn04_rmok=1' \
    'rm -f "$rmn05" && echo after' \
    '! rm -f "$rmn06"' \
    '! sudo rm -f "$rmn07"' \
    'if sudo rm -f "$rmn08"; then echo ok; fi' \
    'elif sudo rm -f "$rmn09"; then' \
    'un_rc_q "rm sudoers" sudo rm -f "$rmn10"' \
    'echo rm -f "$rmn11"' \
    'note "run rm -f $rmn12 now"' \
    '# rm -f "$rmn13" never runs' \
    'rm -f "$rmn14" || true # note' \
    'case $rmn15 in rm) echo pattern-only;; esac' \
    'rm() { echo function-def; }' \
    'rmn16=rm' \
    'x17=`rm -f "$rmn17"`' \
    'if false; then :; elif rm -f "$rmn21"; then :; fi' \
    'rm -f "$rmn22" | grep y || true' \
    'out23=$(rm -f "$rmn23") || rc23=$?' \
    'while rm -f "$rmn24"; do :; done' \
    >"$WORK/nonmembers.sh"
_nm_out="$(python3 "$TOOL" "$WORK/nonmembers.sh" 2>/dev/null)"
_nm_n="$(printf '%s\n' "$_nm_out" | grep -c '^BARE' || true)"
check "non-member arms: the non-member fixture yields zero rows" [ "$_nm_n" = 0 ]
for _tag in rmn01 rmn02 rmn03 rmn04 rmn05 rmn06 rmn07 rmn08 rmn09 rmn10 \
    rmn11 rmn12 rmn13 rmn14 rmn15 rmn16 rmn17 rmn21 rmn22 rmn23 rmn24; do
    _n="$(printf '%s\n' "$_nm_out" | grep -c "$_tag" || true)"
    check "non-member arm: $_tag stays out (handler/exempt/condition/prose)" \
        [ "$_n" = 0 ]
done

# --- heredoc data arms ---------------------------------------------------------------
# rmn18/rmn19 are data inside heredoc bodies (the second behind a comment
# apostrophe -- the #1284 blanker regression arm: the apostrophe must not
# poison the quote parity and un-blank the body); the code behind the
# terminator still scans.
printf '%s\n' \
    'cat <<EOF' \
    'rm -f "$rmn18" inside heredoc body' \
    'EOF' \
    '# the helper'"'"'s comment apostrophe' \
    'cat >&2 <<EOF' \
    'rm -rf "$rmn19" dry text' \
    'EOF' \
    'rm -f "$rmn20" after' \
    >"$WORK/heredoc.sh"
_h_out="$(python3 "$TOOL" "$WORK/heredoc.sh" 2>/dev/null)"
_h_n="$(printf '%s\n' "$_h_out" | grep -c '^BARE' || true)"
check "heredoc arms: exactly the post-terminator member flags" [ "$_h_n" = 1 ]
_h_body="$(printf '%s\n' "$_h_out" | grep -c 'rmn18\|rmn19' || true)"
check "heredoc arm: member shapes inside heredoc bodies stay data" [ "$_h_body" = 0 ]
_h_after="$(printf '%s\n' "$_h_out" | grep -c 'rmn20' || true)"
check "heredoc arm: the code behind the terminator still scans (member)" \
    [ "$_h_after" = 1 ]

# #1261 b B1: rm_census carries the dont_write_bytecode flag BEFORE its
# leg_census/rider_detect imports (the import's bytecode-cache write
# precedes the imported module's body), so without this flag a
# __pycache__ lands beside the lib module on every suite run.
_RC_FLAGGED="$(live_src "$SCRIPT_DIR/lib/rm_census.py" | grep -cF 'sys.dont_write_bytecode = True')" || _RC_FLAGGED=0
check "#1261 b B1: rm_census carries the dont_write_bytecode flag" \
    [ "$_RC_FLAGGED" -eq 1 ]

# --- the standing tree-wide gate -----------------------------------------------------
_all="$(git -C "$REPO" ls-files -- files/ scripts/ || true)"
_census_files=""
for f in $_all; do
    case "$f" in
        *.sh) _census_files="$_census_files $f" ;;
        *) if [ "$(head -n 1 "$REPO/$f" 2>/dev/null)" = '#!/bin/sh' ]; then
            _census_files="$_census_files $f"
        fi ;;
    esac
done
check "census corpus: tracked shell files enumerated (a broken corpus must fail loud)" \
    test -n "$_census_files"
check "census corpus: the canary (files/install.sh) is present" \
    sh -c "printf '%s' \"\$1\" | grep -qF ' files/install.sh'" _ "$_census_files"

_census_rc=0
_census_out="$(cd "$REPO" && python3 "$TOOL" $_census_files 2>&1)" || _census_rc=$?
check "census tool: scans the whole corpus without dying" [ "$_census_rc" = 0 ]

# The designed non-members (named causes; #1284's residual classes -- the
# allowlist is the renew-pressure pin: a drifted line, a changed spelling
# or a new finding all red, and every update re-classifies by hand):
_allow="files/opencode-permissions-kit-lib/sh/install-core.sh:2594
files/opencode-permissions-kit-lib/sh/install-core.sh:3244
files/opencode-permissions-kit-lib/sh/install-core.sh:3793
files/opencode-permissions-kit-lib/sh/openchamber-core.sh:274
files/opencode-permissions-kit-lib/sh/uninstall-core.sh:725
files/opencode-permissions-kit-lib/sh/update-core.sh:298
files/opencode-permissions-kit-lib/sh/update-core.sh:350
files/opencode-permissions-kit-lib/sh/update-core.sh:379
files/opencode-permissions-kit-lib/sh/wsl-browser-bridge.sh:446"
#   install-core.sh:2594 -- outcome-asserted: the "Removed user-local
#     copy" row fires right after (the cp backup succeeded first); a
#     guard would let the row lie (#1211 PR1 class). Line shifted +15
#     by the #1217 mkcert CA-leaf gate, content unchanged.
#   install-core.sh:3244 -- removal-is-the-operation: the kit-owned
#     legacy cli link removal, kit_link_owned-gated; failure must abort
#     rather than print the skip row (#1211 PR1 class). Line shifted
#     +15 by the #1217 mkcert CA-leaf gate, content unchanged.
#   install-core.sh:3793 -- outcome-asserted: the "agent resources MOVED"
#     success row follows in the same arm (#1211 PR1 class). Line
#     shifted +15 by the #1217 mkcert CA-leaf gate, content unchanged.
#   openchamber-core.sh:274 -- outcome-verified: the #1175 W7 recheck
#     re-asks the paths right after and names a survivor (#1211 PR3).
#   uninstall-core.sh:725 -- outcome-asserted: the "wsl.conf left
#     untouched" rows follow (#1211 PR3).
#   update-core.sh:298/:350/:379 -- outcome-asserted: the "legacy cli
#     removed" / "xdg-open fallback removed" rows follow (#1211 PR3).
#   wsl-browser-bridge.sh:446 -- outcome-verified: the bridge removal's
#     outcome is re-asked by the following arms (#1211 PR3).

_rows="$(printf '%s\n' "$_census_out" | grep '^BARE' || true)"
_rows_n="$(printf '%s\n' "$_rows" | grep -c '^BARE' || true)"
_allow_n="$(printf '%s\n' "$_allow" | grep -c ':' || true)"
check "tree-wide census: findings equal the allowlist count ($_allow_n)" \
    [ "$_rows_n" = "$_allow_n" ]

# both directions: every finding allowlisted, every allowlist row live
_unallowed_rc=0
printf '%s\n' "$_rows" | while IFS= read -r _row; do
    [ -n "$_row" ] || continue
    _site="$(printf '%s\n' "$_row" | cut -f2)"
    printf '%s\n' "$_allow" | grep -qxF "$_site" || exit 9
done || _unallowed_rc=$?
check "tree-wide census: every finding is an allowlisted designed non-member" \
    [ "$_unallowed_rc" = 0 ]

_stale_n=0
while IFS= read -r _site; do
    [ -n "$_site" ] || continue
    _hit="$(printf '%s\n' "$_rows" | cut -f2 | grep -cxF "$_site" || true)"
    [ "$_hit" = 1 ] || _stale_n=$((_stale_n + 1))
done <<EOF
$_allow
EOF
check "tree-wide census: every allowlist row still matches a live finding" \
    [ "$_stale_n" = 0 ]

# --- summary -----------------------------------------------------------------------
if [ "$failures" -gt 0 ]; then
    printf '%s\n' "rm-census tests FAILED ($failures) — census output (all rows):" >&2
    printf '%s\n' "$_census_out" >&2
    exit 1
fi
echo "All rm-census tests passed."
