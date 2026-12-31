#!/bin/sh
# test-sandbox-policy.sh -- unit suites never create, delete or
# re-permission anything outside their scratch space, and never carry
# real-tree path literals at all (0.0.42e C1, hardened 0.0.42f C3).
#
# Policy (tests/AGENTS.md, "Test sandbox (unit suites)"):
# unit suites operate only on their own scratch ($WORK / mktemp) and the
# sanctioned temp prefixes /tmp, /var/tmp (plus /dev/null). Finding
# history: the ddev-migrate suite once rm -rf'd two real-tree host paths
# in its cleanup and mkdir'd a third in setup (0.0.42e C1 -- executed as
# a live incident on an external review host).
#
# Two checks over the continuation-joined view of each line (full-comment
# lines skipped): check 1 scans the quote-blanked operand view (a quoted
# run opening with "/" is a LITERAL path and keeps its bytes there, #727
# fix B), check 2 the RAW line (quotes included — see its own header
# below). Checks 3-5
# each run their own scan (sections 3-5: grep, find+python — check 4's
# detector is tests/unit/lib/trap_detect.py since #498 —, behavioral
# cells):
#
# 1. MUTATION: a mutating verb (rm, rmdir, mkdir, ln, cp, mv, chown,
#    chmod, chgrp, setfacl, touch, truncate, tee, install, `sed -i`)
#    whose operand is a literal absolute path outside /tmp, /var/tmp,
#    /dev/null fails. All-operand verbs flag every literal; source-to-
#    destination verbs (cp, mv, ln, install, tee) only the DESTINATION;
#    sed only its last operand with -i. Variables are exempt -- what
#    they hold is the review's job -- and a QUOTED literal operand
#    fails like its unquoted form (#727 fix B: quote-blanking used to
#    hide it, and the raw-view ratchet only knows RATCHET_TREES).
#
# 2. RATCHET (0.0.42f C3, maintainer directive; raw view 0.0.42g C2):
#    a literal absolute token STARTING with a real-tree prefix (listed
#    in RATCHET_TREES below) fails even in inert or QUOTED fixture
#    strings — the ratchet scans the RAW line (quotes stripped from
#    token edges), only full-comment lines are skipped. Inert literals
#    are one broken rewrite away from live (the migrate fixtures
#    carried them for months behind a sed). Tokens under /tmp or
#    /var/tmp are exempt (sandboxed fixtures are the point); a leading
#    redirection (2>/path) is stripped before matching (0.0.42g C3).
#    Policy-INPUT literals (values fed to screening/parsing functions,
#    never executed) belong on fictional prefixes (#727); the ALLOW
#    list below holds BOUND rows only -- and an ALLOW
#    row can never cover a MUTATION finding: report() consults the
#    allowlist for ratchet findings only (#727 fix A).
#
# Backslash-continued commands are joined before scanning (0.0.42f C3:
# `rm -rf \` + path-on-next-line was invisible to the line-based scan);
# a joined command reports the LAST physical line's number (awk NR at
# completion — the self-probes pin the actual behavior).
#
# Run: sh tests/unit/test-sandbox-policy.sh

# Root-run refusal (#1302): this suite predates the shared harness (no
# live_src, it audits the harness tree) and cannot take the guard from
# it, so the same refusal sits inline -- the harness's _refuse_root
# comment names the posture and the recorded damage. The coverage floor
# in section 6 pins that this file keeps reaching a guard at all
# (needle anchored on the echo row below, so the floor walker's own
# lines cannot satisfy the check for it).
if [ "$(id -u)" = 0 ]; then
    echo "sandbox-policy: refusing to run as root (uid 0), rerun the unit suites as a non-root user" >&2
    exit 1
fi

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$REPO_ROOT" || exit 1

# Real trees that must never appear as literals in unit suites. /var/www
# covers the whole family — vhosts included (#807 w1, the residual
# literal sweep's enforcement backbone: a prefix match subsumes the
# former /var/www/vhosts-only tree).
RATCHET_TREES="/var/www /srv/other/outside"

# Allowlist for the ratchet: one "file|token" entry per line, a reason
# comment above it (house style of the string-continuations guard).
# Policy-INPUT class only: values handed to screening/parsing functions
# or parse-only argument fixtures -- never executed as paths. New rows
# are the LAST resort (#727): write the fixture against a fictional
# open prefix (/home/some-user-max-mustermann/...) instead; a real-tree
# literal earns an entry only where the literal IS the assertion's
# subject (a source pin that must match shipped bytes, a policy control
# row) -- and an ALLOW row can never cover a MUTATION finding (report()
# enforces it, fix A). Shrunk 15 -> 2 rows by the #727 sweep: the
# policy-INPUT classes above moved to fictional prefixes. Grew 2 -> 4
# by #807 w1: the two bare /var/www bound rows joined when the ratchet
# tree extended to /var/www.
ALLOW="
# BOUND (#727): the allows-loop value is the assertion's subject --
# uninstall-core's screening must SPARE the documented project home
# /var/www/vhosts (the screening-allows loop fails when the screener
# rejects it). Not replaceable by a fictional prefix without losing
# the pin.
tests/unit/test-uninstall-core.sh|/var/www/vhosts
# BOUND (#807 w1): uninstall-core's own screening GUARD greps
# SCREEN_PATTERNS for bare /var/www (the documented project-home area
# path-sane's FHS-complete /var blocklist deliberately spares) and the
# screening-allows loop feeds bare /var/www as a control row -- the
# literal is the assertion's subject, a fictional prefix would test a
# different policy.
tests/unit/test-uninstall-core.sh|/var/www
# BOUND (#807 w1): path-sane ACCEPT row -- /var/www is the documented
# project-home prefix the FHS-complete /var blocklist deliberately
# spares; the writer-side exclusion pin's literal is its own subject
# (reader-side twin: the uninstall-core guard row above).
tests/unit/test-project-paths.sh|/var/www
# BOUND (#727): default-scan-root source pin over sh/doctor-core.sh
# (#354, #448) -- the literal is a grep PATTERN that must match the
# SHIPPED bytes (the [ -d /var/www/vhosts ] default-scan-root line);
# changing the default root is a product decision, not test hygiene.
tests/unit/test-doctor.sh|/var/www/vhosts
"

passed=0
failed=0
pass() {
    printf '  PASS  %s\n' "$1"
    passed=$((passed + 1))
}
fail() {
    printf '  FAIL  %s\n' "$1"
    failed=$((failed + 1))
}

TMP="$(mktemp)"
VIOL="$(mktemp)"
# _bh_dir is NOT listed here on purpose: the behavioral cells assign it
# only inside command substitution, and dash resets the parent's caught
# traps in $( ) — the cells trap their own scratch instead (#287 b C7).
trap 'rm -f "$TMP" "$VIOL"; [ -n "${PROBE_DIR:-}" ] && rm -rf "$PROBE_DIR"' EXIT INT TERM
PROBE_DIR=""

# Parse-integrity pin (#727): the ALLOW block above is a double-quoted
# shell string whose reason lines are STRING CONTENT, not comments. A
# double-quoted phrase WITH WHITESPACE inside a reason line splits the
# assignment at the shell level and breaks it loudly (dash: a
# command-not-found error naming the reason text, rc 127) leaving ALLOW
# unset, every entry gone (measured: "screening allows" in a reason
# comment cut both BOUND rows and reddened the ratchet with a
# misleading sweep-regression message, one red gate cycle paid --
# adjacent quotes without inner spaces merely lose their quote bytes,
# entries intact); an unescaped expansion char silently empties into
# the text (measured: $UNDEFINED in a reason line renders blank -- the
# count cannot see it, text-level hygiene stays this comment's rule).
# The rendered variable must carry every BOUND entry verbatim; the
# count is the allowlist ratchet -- a new row is a deliberate edit
# here (#727: growth stays the maintainer's overview, not drift).
_al_entries=$(printf '%s\n' "$ALLOW" | grep -cE '^[a-z].*\|' || true)
if [ "$_al_entries" -eq 4 ]; then
    pass "ALLOW parses clean: 4 BOUND entries render verbatim (#727, #807 w1)"
else
    fail "ALLOW broke while parsing or grew (entries=$_al_entries, #727/#807 w1)"
fi

# scan <dir> -- writes "file|line|kind|token" violation rows to $VIOL.
# The sourced test lib (tests/unit/lib/*.sh) is scanned like a suite --
# it is runtime part of every suite that sources it (review #398 a F9:
# the name glob alone let the lib escape the policy scan).
# #519 (from #516 a A2): the old find|sort|while pipeline swallowed a
# per-file awk death (the || true call sites read green over partial
# or empty output); the scan now runs per-file with an rc guard and
# fails loud on any detector death or an empty scan set.
scan() {
    _sc_dir="$1"
    _sc_list="$(mktemp)"
    find "$_sc_dir" \( -name 'test-*.sh' -o -path '*/lib/*.sh' \) ! -name 'test-sandbox-policy.sh' |
        sort >"$_sc_list"
    set --
    while IFS= read -r _sc_f; do
        set -- "$@" "$_sc_f"
    done <"$_sc_list"
    command rm -f "$_sc_list"
    if [ "$#" -eq 0 ]; then
        echo "sandbox-policy tests: scan found no suites in '$_sc_dir' -- checks 1-2 output unreliable (#519)" >&2
        return 1
    fi
    _sc_bad=0
    for _sc_f; do
        awk -v f="$_sc_f" -v allow="$ALLOW" -v trees="$RATCHET_TREES" -v dq='"' -v sq="'" '
            function isbad(t) {
                if (substr(t, 1, 1) != "/") return 0
                if (t ~ /^\/(tmp\/|var\/tmp\/|dev\/null$)/) return 0
                if (t !~ /^\/[A-Za-z0-9._\/-]*$/) return 0
                return 1
            }
            # Quoted-literal form of isbad (#807 w3 F6): the bytes were
            # assembled by the quote walk, so they are LITERAL shell
            # bytes (no glob, no expansion) -- the path-shape char class
            # is dropped, only the sanctioned prefixes stay ("/etc/a#b"
            # was green because # defeats the class).
            function isbad_q(t) {
                if (substr(t, 1, 1) != "/") return 0
                if (t ~ /^\/(tmp\/|var\/tmp\/|dev\/null$)/) return 0
                return 1
            }
            # Default-literal extraction (#807 w3 F10): "${V:-/host/path}"
            # degenerates to the literal /host/path on an empty variable
            # -- the degenerate-fixed-path shape the rm suffix guard
            # exists for (tests/AGENTS.md Test sandbox section), blanked
            # today because the run reads as a variable. match() sets
            # RSTART/RLENGTH; the ~ operators do not.
            function dflt_of(str,   d) {
                if (!match(str, /\$\{[A-Za-z_][A-Za-z0-9_]*:-\/[^}]*\}/)) return ""
                d = substr(str, RSTART, RLENGTH)
                sub(/^[^:]*:-/, "", d)
                sub(/\}$/, "", d)
                return d
            }
            function allowed(tok) {
                if (allow == "") return 0
                return index("\n" allow "\n", "\n" f "|" tok "\n") > 0
            }
            function ratchet_hit(tok) {
                if (substr(tok, 1, 1) != "/") return 0
                if (tok ~ /^\/(tmp\/|var\/tmp\/)/) return 0
                n = split(trees, tr, " ")
                for (i = 1; i <= n; i++)
                    if (substr(tok, 1, length(tr[i])) == tr[i]) return 1
                return 0
            }
            function report(tok, kind) {
                # #727 fix A: the allowlist exists for policy-INPUT
                # strings -- ratchet findings -- ONLY. A mutation
                # finding fails the suite whatever the allowlist says:
                # no ALLOW row can ever hide an rm -rf class operand
                # behind an inert-string exception (probe: the
                # test-probe-allowmut block below).
                if (kind == "ratchet" && allowed(tok)) return
                printf "%s|%d|%s|%s\n", f, NR, kind, tok
            }
            BEGIN {
                # marker bytes that cannot occur in suite text: a quoted
                # literal run emits as ONE token -- inner spaces ride as
                # M so the [ \t]+ split cannot break the operand (#807
                # w3 F5), literal | & ; ride as M2/M3/M4 so the segment
                # split cannot cut the token (a sed address such as
                # /^OK|x|/d is one argument, not three segments), and
                # any M-family byte in a token marks quote/escape
                # assembled literal bytes for the widened check.
                M = sprintf("%c", 1); M2 = sprintf("%c", 2)
                M3 = sprintf("%c", 3); M4 = sprintf("%c", 4)
                # quote parity carries ACROSS physical lines (#807 w3
                # F8): the shell keeps a quoted string open at a
                # newline, so the walk must too -- before, parity
                # reset per line and the post-quote tail of the closing
                # line was invisible. The two shell shapes that do NOT
                # carry the outer parity -- command substitution (a
                # fresh quote context) and heredoc bodies (data) -- are
                # handled by sub_stack and hd_delim (#807 review a F1).
                indq = 0; insq = 0; qrun = ""
                sub_stack = ""; hd_delim = ""; hd_dash = 0
            }
            # #727 fix B, reshaped by #807 w3: a quoted run of literal
            # bytes (no "$" inside) is emitted as ONE marker-wrapped
            # token -- inner spaces ride as M so the token split cannot
            # break the operand (F5), and the widened isbad_q sees every
            # literal byte (F6). A variable-carrying run stays the X
            # placeholder -- what a variable holds is for the review,
            # tests/AGENTS.md Test sandbox section -- with the one
            # exception of a ${V:-/default} literal, which is emitted
            # wrapped too so check 1 can flag the default literal
            # itself (F10).
            function quote_out(q) {
                if (index(q, "$") == 0 && substr(q, 1, 1) == "/") {
                    gsub(/[ \t]/, M, q)
                    gsub(/\|/, M2, q)
                    gsub(/&/, M4, q)
                    gsub(/;/, M3, q)
                    return M q
                }
                if (q ~ /\$\{[A-Za-z_][A-Za-z0-9_]*:-\//) {
                    gsub(/[ \t]/, M, q)
                    return M q
                }
                return "X"
            }
            # Operand verdict for one command token (#807 w3): marker
            # tokens restore their spaces and literal separator bytes
            # and take the widened check; plain tokens keep the strip
            # chain (parens, glued redirect -- F11 --, trailing
            # punctuation) and the strict check. Both forms
            # additionally flag a ${V:-/literal} default (F10).
            function flag_operand(rt,   t, d) {
                t = rt
                if (index(t, M) > 0 || index(t, M2) > 0 || index(t, M3) > 0 || index(t, M4) > 0) {
                    if (substr(t, 1, 1) == M) t = substr(t, 2)
                    gsub(M4, "\\&", t)
                    gsub(M3, ";", t)
                    gsub(M2, "|", t)
                    gsub(M, " ", t)
                    sub(/[ \t]+$/, "", t)
                    if (isbad_q(t)) { report(t, "mutate"); return }
                } else {
                    sub(/^[(=]+/, "", t)
                    sub(/^[0-9]{0,2}>+/, "", t)
                    sub(/[,,)&|*]+$/, "", t)
                    if (isbad(t)) { report(t, "mutate"); return }
                }
                d = dflt_of(t)
                if (d != "") {
                    gsub(M, " ", d)
                    if (isbad_q(d)) report(d, "mutate")
                }
            }
            {
                # join backslash continuations into logical lines (the
                # reported line number is the LAST physical line — NR at
                # completion; the self-probes pin this behavior)
                if (length($0) > 0 && substr($0, length($0)) == "\\") {
                    pending = pending substr($0, 1, length($0) - 1)
                    next
                }
                orig = pending $0
                pending = ""
                # heredoc bodies are DATA, not code (#807 review a F1):
                # the shell pairs no quotes inside them, so the walk
                # must not read them -- one odd apostrophe in a heredoc
                # prose line used to swallow parity for the whole
                # remaining file and hide the real rm behind EOF. The
                # delimiter line itself is code and stays scanned; the
                # body is skipped until the delimiter repeats (tabs may
                # lead it under <<-).
                if (hd_delim != "") {
                    line = $0
                    if (hd_dash) sub(/^[ \t]+/, "", line)
                    if (line == hd_delim) hd_delim = ""
                    next
                }
                probe = orig; sub(/^[ \t]+/, "", probe)
                # operands-only view: a quoted run of literal bytes
                # collapses into ONE marker-wrapped token (quote_out
                # above); a variable-carrying run into the X placeholder.
                # A full-comment line is skipped only while NO quote is
                # open -- inside a quoted continuation the # is string
                # content (#807 w3 F8).
                if (substr(probe, 1, 1) == "#" && !indq && !insq) next
                # heredoc operator in code context: the body follows
                # (#807 review a F1). Only an unquoted leading-token
                # delimiter names a heredoc here. The quote class rides
                # the sq variable -- the program text itself must stay
                # apostrophe-free (the awk body is a single-quoted
                # shell string).
                if (!indq && !insq && substr(probe, 1, 1) != "#" &&
                    match(orig, "<<-?[ \t]*[" dq sq "]?[A-Za-z_][A-Za-z0-9_]*[" dq sq "]?")) {
                    d = substr(orig, RSTART, RLENGTH)
                    hd_dash = (d ~ "^<<-")
                    sub("^<<-?[ \t]*[" dq sq "]?", "", d)
                    sub("[" dq sq "]?$", "", d)
                    hd_delim = d
                }
                ops = ""
                if (!indq && !insq) qrun = ""
                depth = 0
                L = length(orig)
                for (p = 1; p <= L; p++) {
                    ch = substr(orig, p, 1)
                    # escape pairs (#807 w3 F7): outside sq a backslash
                    # escapes the NEXT byte -- an escaped quote must not
                    # toggle parity, an escaped space must not split the
                    # token (rides as M), an escaped # must not cut.
                    # Inside sq the backslash is a plain byte (the #287
                    # d D1 lesson: a sq action ending in a backslash).
                    if (ch == "\\" && !insq) {
                        if (p < L) {
                            nxt = substr(orig, p + 1, 1)
                            if (indq) { qrun = qrun (nxt == " " || nxt == "\t" ? M : ch nxt) }
                            else if (nxt == " " || nxt == "\t") { ops = ops M }
                            else { ops = ops ch nxt }
                            p++
                        } else if (indq) { qrun = qrun ch }
                        continue
                    }
                    # command substitution suspends the outer quote
                    # context -- the shell pairs the quotes inside $( )
                    # fresh (#807 review a F1: a $(-shape with nested
                    # quotes ended the line with carried parity open and
                    # hid the executed tail). The carried parity rides
                    # the stack; the substitution is walked fresh; the
                    # matching ) restores it (a ) inside a quote is a
                    # plain byte; a ) with nothing on the stack is a
                    # case-arm byte).
                    if (ch == "$" && p < L && substr(orig, p + 1, 1) == "(") {
                        sub_stack = sub_stack (indq ? "D" : (insq ? "S" : "N"))
                        if (indq || insq) ops = ops "X"
                        indq = 0; insq = 0; qrun = ""
                        ops = ops ch substr(orig, p + 1, 1)
                        p++
                        continue
                    }
                    if (ch == ")" && !indq && !insq && length(sub_stack) > 0) {
                        c = substr(sub_stack, length(sub_stack), 1)
                        sub_stack = substr(sub_stack, 1, length(sub_stack) - 1)
                        indq = (c == "D"); insq = (c == "S"); qrun = ""
                        ops = ops ch
                        continue
                    }
                    if (!insq && ch == dq) {
                        if (indq) { indq = 0; ops = ops quote_out(qrun) } else { indq = 1; qrun = "" }
                        continue
                    }
                    if (!indq && ch == sq) {
                        if (insq) { insq = 0; ops = ops quote_out(qrun) } else { insq = 1; qrun = "" }
                        continue
                    }
                    if (indq || insq) { qrun = qrun (ch == " " || ch == "\t" ? M : ch); continue }
                    # the unquoted comment cut keeps ${V#pat} expansions
                    # intact (#807 w3 F9): a # inside an open ${ } brace
                    # is an expansion operator, not a comment (#727 moved
                    # the cut inside the walk so kept literal bytes may
                    # carry # -- brace depth refines it)
                    if (ch == "#" && depth == 0) break
                    if (ch == "{") depth++
                    if (ch == "}") { if (depth > 0) depth-- }
                    ops = ops ch
                }
                # newline inside an open quoted string: rides as M so the
                # carried qrun stays one token when it closes later (F8)
                if (indq || insq) qrun = qrun M

                # --- check 2: real-tree literal ratchet (verb-independent;
                # RAW view so quoted literals count -- 0.0.42g C2).
                # Path-shaped substrings are extracted anywhere in the
                # line -- token-edge prefixes (x=", 2>, ...) must not
                # hide the literal (0.0.42g C3).
                rest = orig
                while (match(rest, /\/[A-Za-z0-9._][A-Za-z0-9._\/-]*/)) {
                    t = substr(rest, RSTART, RLENGTH)
                    sub(/[.,;)&|*]+$/, "", t)
                    if (ratchet_hit(t)) report(t, "ratchet")
                    rest = substr(rest, RSTART + RLENGTH)
                }

                # --- check 1: mutation operand scan (per command segment)
                segs = ops
                gsub(/\|\|/, "\n", segs); gsub(/&&/, "\n", segs)
                gsub(/;/, "\n", segs); gsub(/\|/, "\n", segs)
                m = split(segs, segsArr, "\n")
                for (s = 1; s <= m; s++) {
                    n = split(segsArr[s], tk, /[ \t]+/)
                    if (n == 0) continue
                    vi = 1
                    while (vi <= n && (tk[vi] == "" || tk[vi] ~ /^[A-Za-z_][A-Za-z0-9_]*=/)) vi++
                    if (vi > n) continue
                    verb = tk[vi]
                    if (verb !~ /^(rm|rmdir|mkdir|ln|cp|mv|chown|chmod|chgrp|setfacl|touch|truncate|tee|install|sed)$/) continue
                    if (verb == "cp" || verb == "mv" || verb == "ln" || verb == "install" || verb == "tee") {
                        last = ""
                        for (i = n; i > vi; i--) {
                            if (tk[i] == "") continue
                            if (tk[i] ~ /^[0-9]{0,2}>/) { flag_operand(tk[i]); continue }
                            if (tk[i] ~ /^[0-9]{0,2}</) continue
                            if (substr(tk[i], 1, 1) == "-") continue
                            last = tk[i]; break
                        }
                        if (last != "") flag_operand(last)
                    } else if (verb == "sed") {
                        hasi = 0
                        for (i = vi + 1; i <= n; i++) if (tk[i] ~ /^-[A-Za-z]*i/) hasi = 1
                        if (!hasi) continue
                        last = ""
                        cnt = 0
                        for (i = n; i > vi; i--) {
                            if (tk[i] == "") continue
                            if (tk[i] ~ /^[0-9]{0,2}>/) { flag_operand(tk[i]); continue }
                            if (tk[i] ~ /^[0-9]{0,2}</) continue
                            # pure flags only: a glued flag+script token
                            # (-is/a/b/) carries the script and must count
                            # as an operand -- as a flag it vanished from
                            # cnt and the file operand stayed alone, a
                            # class the pre-wave scanner still caught
                            # (#807 review a F2)
                            if (tk[i] ~ /^-[A-Za-z]+$/) continue
                            if (cnt == 0) last = tk[i]
                            cnt++
                        }
                        # cnt == 1: the only operand IS the sed script
                        # (an address such as /x/d starts with / but is
                        # no path) -- never flag it; a file operand
                        # follows only when cnt > 1 (#807 w3)
                        if (last != "" && cnt > 1) flag_operand(last)
                    } else {
                        for (i = vi + 1; i <= n; i++) {
                            if (tk[i] == "") continue
                            flag_operand(tk[i])
                        }
                    }
                }
            }
        ' "$_sc_f" || {
            echo "sandbox-policy tests: scan died on '$_sc_f' (rc=$?) -- checks 1-2 output unreliable (#519)" >&2
            _sc_bad=1
        }
    done
    [ "$_sc_bad" -eq 0 ]
}

# --- 1. the real tree ---------------------------------------------------------
: >"$VIOL"
if ! scan tests/unit >"$VIOL"; then
    fail "scan died on tests/unit -- checks 1-2 cannot run (#519)"
fi
if [ -s "$VIOL" ]; then
    while IFS='|' read -r vf vl vk vp; do
        case "$vk" in
            mutate) fail "$vf:$vl mutates a literal host path: $vp (policy: /tmp, /var/tmp and \$WORK only)" ;;
            ratchet) fail "$vf:$vl carries a real-tree literal: $vp (sandbox the fixture or allowlist the policy-INPUT class)" ;;
        esac
    done <"$VIOL"
else
    pass "no unit suite mutates or names a literal host path (sandbox policy holds)"
fi

# --- 2. self-probe: the guard must CATCH (positive controls) ------------------
PROBE_DIR="$(mktemp -d)"
mkdir -p "$PROBE_DIR/unit"
printf '#!/bin/sh\n# probe: continuation-split rm must be caught (0.0.42f C3)\nrm -rf \\\n/var/www/vhosts/probe-evil\n' \
    >"$PROBE_DIR/unit/test-probe-cont.sh"
printf '#!/bin/sh\n# probe: inert real-tree literal must be caught (ratchet)\napproot: /var/www/vhosts/probe-two\n' \
    >"$PROBE_DIR/unit/test-probe-ratchet.sh"
printf '#!/bin/sh\n# probe: QUOTED real-tree literal must be caught too (0.0.42g C2)\nx="/var/www/vhosts/probe-quoted"\n' \
    >"$PROBE_DIR/unit/test-probe-quoted.sh"
printf '#!/bin/sh\n# probe: redirect-glued literal must be caught (0.0.42g C3)\nfoo 2>/var/www/vhosts/probe-redir\n' \
    >"$PROBE_DIR/unit/test-probe-redir.sh"
printf '#!/bin/sh\n# probe: sandboxed fixture passes both checks\napproot: /var/tmp/opencode-ddev-mig-roots/vhosts/x\nrm -rf /var/tmp/opencode-ddev-mig-roots\n' \
    >"$PROBE_DIR/unit/test-probe-clean.sh"
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the probe scan -- checks 1-2 self-probes unreliable (#519)"
fi
if grep -q "test-probe-cont.sh|4|mutate|/var/www/vhosts/probe-evil" "$VIOL"; then
    pass "self-probe: continuation-split rm -rf is caught"
else
    fail "self-probe: continuation-split rm -rf must be caught (0.0.42f C3)"
fi
if grep -q "test-probe-ratchet.sh|3|ratchet|/var/www/vhosts/probe-two" "$VIOL"; then
    pass "self-probe: inert real-tree literal is caught (ratchet)"
else
    fail "self-probe: inert real-tree literal must be caught (0.0.42f C3)"
fi
if grep -q "test-probe-quoted.sh|3|ratchet|/var/www/vhosts/probe-quoted" "$VIOL"; then
    pass "self-probe: quoted real-tree literal is caught (raw view)"
else
    fail "self-probe: quoted real-tree literal must be caught (0.0.42g C2)"
fi
printf '#!/bin/sh\n# probe: /var/www-family literal OUTSIDE vhosts must be caught (#807 w1 tree)\nx="/var/www/probe-family"\n' \
    >"$PROBE_DIR/unit/test-probe-varwww.sh"
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the varwww probe scan -- checks 1-2 self-probes unreliable (#519)"
fi
if grep -q "test-probe-varwww.sh|3|ratchet|/var/www/probe-family" "$VIOL"; then
    pass "self-probe: bare /var/www-family literal is caught (#807 w1)"
else
    fail "self-probe: a non-vhosts /var/www literal must be caught by the extended tree (#807 w1)"
fi
if grep -q "test-probe-redir.sh|3|ratchet|/var/www/vhosts/probe-redir" "$VIOL"; then
    pass "self-probe: redirect-glued literal is caught"
else
    fail "self-probe: redirect-glued literal must be caught (0.0.42g C3)"
fi
if grep -q "test-probe-clean.sh" "$VIOL"; then
    fail "self-probe: sandboxed probe must not be flagged"
else
    pass "self-probe: sandboxed probe passes clean"
fi

# --- 2b. self-probe: an ALLOW row can never suppress a mutation (#727) -------
# report() consults the allowlist for ratchet findings only (fix A). The
# probe token carries a dedicated ALLOW row for this scan, so the ratchet
# row must vanish while the mutate row survives: the exception channel
# cannot hide an rm -rf class operand, however long the list grows.
printf '#!/bin/sh\n# probe: allowlisted token as rm operand must still fail\nrm -rf /var/www/vhosts/probe-allow\n' \
    >"$PROBE_DIR/unit/test-probe-allowmut.sh"
: >"$VIOL"
if ! (
    ALLOW="$ALLOW
$PROBE_DIR/unit/test-probe-allowmut.sh|/var/www/vhosts/probe-allow"
    scan "$PROBE_DIR/unit" >"$VIOL"
); then
    fail "scan died on the allow-mutate probe -- #727 self-probe unreliable (#519)"
fi
if grep -q "test-probe-allowmut.sh|3|mutate|/var/www/vhosts/probe-allow" "$VIOL" &&
    ! grep -q "test-probe-allowmut.sh|3|ratchet|/var/www/vhosts/probe-allow" "$VIOL"; then
    pass "self-probe: ALLOW suppresses the ratchet row, never the mutate row (#727)"
else
    fail "self-probe: an ALLOW row must never suppress a mutation finding (#727)"
fi

# --- 2c. self-probe: a quoted literal operand outside the ratchet trees -----
# (#727 fix B): quote-blanking used to hide quoted literal operands from
# check 1, and the raw-view ratchet only knows RATCHET_TREES -- an
# rm -rf "/srv/x"-style line was fully green. The first probe line must
# flag as mutate, and (round a F3, #806) the SECOND exercises the
# quote walk's single-quote branch -- both quote spellings of a
# literal operand are pinned, an sq-branch regression cannot pass
# silently. The
# last line (a quoted VARIABLE operand) must stay exempt -- what a
# variable holds is the review's job (tests/AGENTS.md, Test sandbox
# section).
{
    printf '#!/bin/sh\n# probe: quoted literal (#727)\nrm -rf "/home/some-user-max-mustermann/probe-qlit"\n'
    printf "rm -rf '/home/some-user-max-mustermann/probe-sqlit'\n"
    printf 'rm -rf "$PWQLIT"\n'
} >"$PROBE_DIR/unit/test-probe-qlit.sh"
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the quoted-literal probe -- #727 self-probe unreliable (#519)"
fi
_qlit_rows=$(grep -c 'test-probe-qlit.sh' "$VIOL" || true)
if [ "$_qlit_rows" -eq 2 ] &&
    grep -q "test-probe-qlit.sh|3|mutate|/home/some-user-max-mustermann/probe-qlit" "$VIOL" &&
    grep -q "test-probe-qlit.sh|4|mutate|/home/some-user-max-mustermann/probe-sqlit" "$VIOL"; then
    pass "self-probe: quoted literal rm operands caught (dq and sq arms), quoted variable stays exempt (#727)"
else
    fail "self-probe: quoted non-tree literals must be caught as mutate in BOTH quote arms (rows=$_qlit_rows, #727)"
fi

# --- 2d. self-probe: a quoted "#" must not cut the operand view -------------
# (#727 fix B rider): kept literal bytes may carry "#" -- a quoted
# pattern glued to a later command is the house shape (grep "/a#b" x
# && rm ...) -- so the unquoted comment cut happens INSIDE the quote
# walk and the rm segment behind a quoted "#"-bearing literal stays
# visible to check 1 (a post-hoc index("#") strip over ops would
# truncate the line exactly there).
printf '#!/bin/sh\n# probe: quoted hash (#727)\ngrep "/a#b" x && rm -rf /home/some-user-max-mustermann/probe-hash\n' \
    >"$PROBE_DIR/unit/test-probe-qhash.sh"
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the quoted-hash probe -- #727 self-probe unreliable (#519)"
fi
if grep -q "test-probe-qhash.sh|3|mutate|/home/some-user-max-mustermann/probe-hash" "$VIOL"; then
    pass "self-probe: a quoted # keeps the later rm segment visible (#727)"
else
    fail "self-probe: a quoted # must not truncate the operand view (#727)"
fi

# --- 2e. self-probe: quote-walk hardening (#807 w3, F5-F11) -------------------
# Seven miss classes reproduced in #806 round a, fixed by the marker-token
# quote walk. Each probe file carries the REAL byte shape (not a fictional
# prefix -- the miss detection must see the form it has to catch):
#   F5  qsp      a space-bearing quoted DESTINATION slipped the
#                cp/mv/ln/tee/install last-operand rule (the walk emitted
#                the bytes verbatim, the [ \t]+ split broke the token,
#                the last operand carried non-absolute leftovers)
#   F6  qhl      a quoted operand with a # (or any byte outside the old
#                path-shape class) stayed green -- isbad_q now checks the
#                literal bytes without the class
#   F7  escq     an escaped quote inside the string flipped the walker
#                parity against the shell -- the executed tail after the
#                real closing quote was invisible (escape pairs consumed
#                in the walk now; inside sq a backslash stays plain)
#   F8  mlq      a quoted string over a physical line reset parity per
#                line -- the closing line's post-quote rm was invisible
#                (parity carries across records now)
#   F9  bh       the unquoted # cut truncated at ${V#pat} expansions and
#                hid the executed tail behind it (brace depth guards the
#                cut now)
#   F10 dflt     "${V:-/host/path}" degenerates to the literal default on
#                an empty variable -- the default literal is flagged
#                itself; a sanctioned-prefix default stays exempt
#   F11 gr       a glued redirect target (2>/etc/y) escaped every arm --
#                the redirect prefix strips and flags in all three arms
#                (the unquoted form; a quoted glued target,
#                2>"/etc/x", stays unguarded -- pre-existing residual,
#                #807 review a F6)
# The sed-address guard probe pins the false-positive DIRECTION of the
# widened literal check: a quoted sed ADDRESS ('/x/d') starts with / but
# is the script argument, never a path -- cnt==1 never flags it, and the
# segment-splitting | bytes inside a quoted literal ride markers so the
# address stays one token. Both operand forms of the sed line are
# pinned: with a file operand (the walk takes the file, never the
# script) and script-only (the cnt==1 guard never flags the lone
# script argument).
{
    printf '#!/bin/sh\n# probe: space-bearing quoted destination (#807 w3 F5)\ncp /tmp/src "/etc/probe-qsp dst"\nmv /tmp/src "/etc/probe-qsp-mv"\n' \
        >"$PROBE_DIR/unit/test-probe-qsp.sh"
    printf '#!/bin/sh\n# probe: quoted operand with a non-class byte (#807 w3 F6)\nrm -rf "/etc/probe-qhl#x"\n' \
        >"$PROBE_DIR/unit/test-probe-qhl.sh"
    printf '#!/bin/sh\n# probe: escaped-quote parity (#807 w3 F7)\necho "a\\" b"; rm -rf /etc/probe-escq\n' \
        >"$PROBE_DIR/unit/test-probe-escq.sh"
    printf '#!/bin/sh\n# probe: quoted string over a physical line (#807 w3 F8)\nx="first\nsecond"; rm -rf /etc/probe-mlq\n' \
        >"$PROBE_DIR/unit/test-probe-mlq.sh"
    printf '#!/bin/sh\n# probe: # cut inside ${V#pat} expansion (#807 w3 F9)\nrm -rf ${V#pat} && rm -rf /etc/probe-bh\n' \
        >"$PROBE_DIR/unit/test-probe-bh.sh"
    printf '#!/bin/sh\n# probe: ${V:-/default} literal (#807 w3 F10)\nrm -rf "${V:-/etc/probe-dflt}"\nrm -rf ${V:-/etc/probe-dfltu}\nrm -rf "${WORK:-/var/tmp/fb}/sub"\n' \
        >"$PROBE_DIR/unit/test-probe-dflt.sh"
    printf '#!/bin/sh\n# probe: glued redirect target (#807 w3 F11)\nrm -rf /tmp/ok 2>/etc/probe-gr\ncp /tmp/src /tmp/dst 2>/etc/probe-gr-c\nsed -i s/a/b/ "$WORK/f" 2>/etc/probe-gr-s\n' \
        >"$PROBE_DIR/unit/test-probe-gr.sh"
    printf '#!/bin/sh\n# probe: quoted sed address must stay green (#807 w3 FP guard)\nsed -i '"'"'/x/d'"'"' "$WORK/m.conf"\nsed -i '"'"'/y/d'"'"'\nrm -rf /etc/probe-sa\n' \
        >"$PROBE_DIR/unit/test-probe-sa.sh"
}
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the quote-walk probe scan -- checks 1-2 self-probes unreliable (#519)"
fi
if grep -q "test-probe-qsp.sh|3|mutate|/etc/probe-qsp dst" "$VIOL" &&
    grep -q "test-probe-qsp.sh|4|mutate|/etc/probe-qsp-mv" "$VIOL"; then
    pass "self-probe: space-bearing quoted destinations caught in cp and mv arms (#807 w3 F5)"
else
    fail "self-probe: a quoted destination with an inner space must be caught by the last-operand rule (#807 w3 F5)"
fi
if grep -q "test-probe-qhl.sh|3|mutate|/etc/probe-qhl#x" "$VIOL"; then
    pass "self-probe: a quoted operand with a non-class byte is caught (#807 w3 F6)"
else
    fail "self-probe: a quoted operand carrying # must be caught despite the old char class (#807 w3 F6)"
fi
if grep -q "test-probe-escq.sh|3|mutate|/etc/probe-escq" "$VIOL"; then
    pass "self-probe: an escaped quote keeps shell parity, executed tail caught (#807 w3 F7)"
else
    fail "self-probe: an escaped-quote string must not hide the executed tail behind the real close (#807 w3 F7)"
fi
if grep -q "test-probe-mlq.sh|4|mutate|/etc/probe-mlq" "$VIOL"; then
    pass "self-probe: quote parity carries across the physical line, post-close rm caught (#807 w3 F8)"
else
    fail "self-probe: a quoted string over a physical line must not hide the closing line's rm (#807 w3 F8)"
fi
if grep -q "test-probe-bh.sh|3|mutate|/etc/probe-bh" "$VIOL" &&
    ! grep -qF 'test-probe-bh.sh|3|mutate|${V#pat}' "$VIOL"; then
    pass "self-probe: the # cut spares ${V#pat}, tail behind && caught (#807 w3 F9)"
else
    fail "self-probe: a # inside a brace expansion must not cut the operand view (#807 w3 F9)"
fi
if grep -q "test-probe-dflt.sh|3|mutate|/etc/probe-dflt" "$VIOL" &&
    grep -q "test-probe-dflt.sh|4|mutate|/etc/probe-dfltu" "$VIOL" &&
    ! grep -qF '/var/tmp/fb' "$VIOL"; then
    pass "self-probe: ${V:-/default} literal flagged in dq and unquoted forms, sanctioned default exempt (#807 w3 F10)"
else
    fail "self-probe: a host-path ${V:-/default} literal must be flagged itself; /var/tmp stays exempt (#807 w3 F10)"
fi
if grep -q "test-probe-gr.sh|3|mutate|/etc/probe-gr" "$VIOL" &&
    grep -q "test-probe-gr.sh|4|mutate|/etc/probe-gr-c" "$VIOL" &&
    grep -q "test-probe-gr.sh|5|mutate|/etc/probe-gr-s" "$VIOL"; then
    pass "self-probe: glued redirect targets caught in rm, cp and sed -i arms (#807 w3 F11)"
else
    fail "self-probe: a glued redirect target must be caught in every mutating arm (#807 w3 F11)"
fi
if grep -q "test-probe-sa.sh|5|mutate|/etc/probe-sa" "$VIOL" &&
    ! grep -qF 'test-probe-sa.sh|3|mutate|/x/d' "$VIOL" &&
    ! grep -qF 'test-probe-sa.sh|4|mutate|/y/d' "$VIOL"; then
    pass "self-probe: a quoted sed address stays green with and without a file operand (#807 w3 FP guard)"
else
    fail "self-probe: a quoted sed address ('/x/d', '/y/d') must not flag as a mutate path (#807 w3 FP guard)"
fi

# --- 2f. self-probe: review-a fix wave (F1/F2/F3) -----------------------------
# Three probes pin the mechanisms the round-a review found unpinned or
# regressed; the positive exact-token greps carry the discrimination
# (deleting the mechanism drops the row instead of mismatching a negation):
#   F1  heredoc  a heredoc body is DATA -- the apostrophe in the prose
#                line must not open quote parity; the real rm behind EOF
#                is caught (one odd apostrophe used to swallow parity for
#                the whole remaining file)
#   F1  cmdsub   command substitution suspends the outer quote context --
#                the exact corpus shape (a $(-assignment with nested
#                quotes) ends its line with carried parity closed and the
#                rm on the next line is caught
#   F3  qpipe    literal | ; & inside quoted literals ride markers so the
#                segment split cannot cut the token -- the exact token
#                greps fail on a truncated row, and the sed file operand
#                behind a pipe-bearing quoted address stays visible
#   F2  sedglued a glued flag+script sed (-is/a/b/) counts its file
#                operand -- the pure-flag-only skip does not swallow it
{
    printf '#!/bin/sh\n# probe: heredoc body is data, code behind EOF is caught (#807 review a F1)\ncat <<EOF\nit'"'"'s fine\nEOF\nrm -rf /etc/probe-hd-after\n' \
        >"$PROBE_DIR/unit/test-probe-heredoc.sh"
    printf '#!/bin/sh\n# probe: command substitution resets quote context (#807 review a F1)\nLIBDIR="$(live_src "$INSTALL" | sed -n '"'"'s/^LIBDIR="\\([^"]*\\)"$/\\1/p'"'"' | head -n 1)"\nrm -rf /etc/probe-cs\n' \
        >"$PROBE_DIR/unit/test-probe-cmdsub.sh"
    printf '#!/bin/sh\n# probe: literal separators ride markers (#807 review a F3)\nrm -rf '"'"'/etc/probe-pipe|x'"'"'\nrm -rf '"'"'/etc/probe-semi;x'"'"'\nrm -rf '"'"'/etc/probe-amp&x'"'"'\nsed -i '"'"'/a|b/d'"'"' /etc/probe-pf\n' \
        >"$PROBE_DIR/unit/test-probe-qpipe.sh"
    printf '#!/bin/sh\n# probe: glued flag+script sed flags its file operand (#807 review a F2)\nsed -is/a/b/ /etc/probe-sg\n' \
        >"$PROBE_DIR/unit/test-probe-sg.sh"
}
: >"$VIOL"
if ! scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "scan died on the review-a probe scan -- checks 1-2 self-probes unreliable (#519)"
fi
if grep -q "test-probe-heredoc.sh|6|mutate|/etc/probe-hd-after" "$VIOL"; then
    pass "self-probe: heredoc body stays data, the real rm behind EOF is caught (#807 review a F1)"
else
    fail "self-probe: an apostrophe in a heredoc body must not swallow parity past EOF (#807 review a F1)"
fi
if grep -q "test-probe-cmdsub.sh|4|mutate|/etc/probe-cs" "$VIOL"; then
    pass "self-probe: a command-substitution shape resets quote context, next-line rm caught (#807 review a F1)"
else
    fail "self-probe: a \$(-assignment with nested quotes must not carry parity over the executed tail (#807 review a F1)"
fi
if grep -qF 'test-probe-qpipe.sh|3|mutate|/etc/probe-pipe|x' "$VIOL" &&
    grep -qF 'test-probe-qpipe.sh|4|mutate|/etc/probe-semi;x' "$VIOL" &&
    grep -qF 'test-probe-qpipe.sh|5|mutate|/etc/probe-amp&x' "$VIOL" &&
    grep -q "test-probe-qpipe.sh|6|mutate|/etc/probe-pf" "$VIOL"; then
    pass "self-probe: literal | ; & stay inside one token, sed file operand behind a pipe-bearing address caught (#807 review a F3)"
else
    fail "self-probe: quoted literals carrying | ; & must reach check 1 whole -- the segment split must not cut them (#807 review a F3)"
fi
if grep -q "test-probe-sg.sh|3|mutate|/etc/probe-sg" "$VIOL"; then
    pass "self-probe: a glued flag+script sed (-is/a/b/) flags its file operand (#807 review a F2)"
else
    fail "self-probe: a glued flag+script sed must count the file operand -- the flag skip must not swallow the script (#807 review a F2)"
fi

# --- 3. rm suffix form: :? empty-var guard (2026-10-06) -----------------------
# ANY rm invocation (flag form and operand position aware) on a variable
# with a literal suffix: an empty/unset var degenerates the operand to a
# fixed absolute path (rm -rf "$HWORK/proj/vendor" with empty HWORK
# attempts /proj/vendor) instead of the verified no-op of the
# pure-variable form. ALL spelling forms of the suffix operand are
# flagged (0.0.45c C3): quoted unbraced ("$V/x"), quoted braced
# ("${V}/x"), slash OUTSIDE the quotes ("$V"/x) and unquoted ($V/x)
# degenerate identically; the guarded "${V:?}" carries the colon and
# cannot match. The DOT-suffix forms ("$V.name", "${V}.name" —
# #287 a C4) degenerate to a relative path in the CWD instead of a
# fixed absolute one, but all three guarded suites cd to the repo root
# (reviews-parity, rules-index-parity, reviews-lint), so the
# empty-var operand still names a real location — guarded the same way.
# Pure-variable operands (`rm -rf "$VAR"`) are exempt —
# an empty operand is a verified rm no-op; the dangerous shape is the
# suffix. The pattern chains rm + flags + complete arguments (quoted or
# unquoted) only — an unquoted `;`/redirect boundary breaks the chain,
# so var+suffix operands of OTHER statements on the same line are not
# flagged (the printf-embedded fixture in test-staged-write must stay
# green).
# Scope (0.0.45b C1, closed 0.0.45d): the unit suites AND the e2e
# helper scripts — the three host-side e2e sites of exactly this shape
# carried no :? while the scan stopped at tests/unit. Checks 1/2 stay
# unit-scoped: e2e scripts legitimately name container paths
# (/var/www/vhosts fixtures) that the real-tree ratchet would flag.
# #519 (from #516 a A2): same restructure as scan() -- the per-file
# grep rc is captured directly (rc 1 = no suffix match, the normal
# clean case; rc >= 2 = detector death, loud); the || true call sites
# read green over partial or empty output before.
# The receiver rm token carries a LEFT WORD BOUNDARY (#913,
# 2026-12-08): (^|[^A-Za-z0-9_])rm — an rm preceded by a word
# character (letter, digit, underscore: prose "arm", helper names
# "form_arm", "foo_rm") no longer starts the walk; every command
# position still flags (indented, after ; / && / ( , /bin/rm, glued
# ${V}rm with an empty V — line start rides the pre-existing suffix
# probe). Both directions are self-probed below. Residuals: a
# STANDALONE rm word in message prose still chains (#601/#630 — say
# `remove` in prose near quoted path literals), a hyphen-final
# compound ("stub-rm") still chains (the - satisfies the boundary),
# and the quoted "rm" command spelling starts no receiver walk
# (pre-existing gap, documented).
sfx_scan() {
    _sx_dir="$1"
    _sx_list="$(mktemp)"
    # #596: prune basename dumps from the traversal — e2e run evidence
    # (tests/e2e/dumps/<label>-<ts>/, the container's whole /tmp via
    # docker cp) holds dumped .sh files of exactly the name class this
    # walk collects. The walk has READ the dumps on rootless/local
    # checkouts all along (opencode-owned, world-readable here) — what
    # kept check 3 green was content: no dumped .sh carried an
    # unguarded rm-suffix shape yet (#628 a M2), not the container
    # ownership that shields rootful-CI hosts. The find filters below
    # select what is PRINTED, not what is descended. Basename-scoped at
    # any depth, mirroring pin10 lane c's --exclude-dir=dumps
    # (#587, PR #593): living e2e scripts stay in the walk.
    # #1104: prune basename cache the same way — tests/e2e/cache/
    # (gitignored) holds the DOWNLOADED upstream opencode installer
    # (lib.sh e2e_resolve_cache; per-run byte-compare refresh, #969 B7).
    # Its bytes are upstream's, not shipped kit code, and since
    # 2026-12-17 (opencode 2.6.0) they carry an unguarded rm at :423 —
    # every local e2e run re-streams the shape into this walk, every
    # following full make test reds at tests/e2e/cache/install.sh:423.
    # Content-level patches to the downloaded bytes are futile (the
    # byte-compare swap overwrites them); the stable cut is the path
    # prune. No tracked path under tests/ contains /cache/ — living
    # e2e scripts stay in the walk.
    find "$_sx_dir" \( -name dumps -o -name cache \) -prune -o \
        \( -name "${2:-test-*.sh}" -o -path '*/lib/*.sh' \) ! -name 'test-sandbox-policy.sh' -print |
        sort >"$_sx_list"
    set --
    while IFS= read -r _sx_f; do
        set -- "$@" "$_sx_f"
    done <"$_sx_list"
    command rm -f "$_sx_list"
    if [ "$#" -eq 0 ]; then
        echo "sandbox-policy tests: sfx_scan found no suites in '$_sx_dir' -- check 3 output unreliable (#519)" >&2
        return 1
    fi
    _sx_bad=0
    for _sx_f; do
        _sx_rc=0
        _sx_out="$(grep -HnE '(^|[^A-Za-z0-9_])rm( -[A-Za-z]+| "[^"]*"| [^";&| ]+)*( "\$[A-Za-z_][A-Za-z0-9_]*/| "\$\{[A-Za-z_][A-Za-z0-9_]*\}/| "\$[A-Za-z_][A-Za-z0-9_]*"/| \$[A-Za-z_][A-Za-z0-9_]*/| "\$[A-Za-z_][A-Za-z0-9_]*\.| "\$\{[A-Za-z_][A-Za-z0-9_]*\}\.| \$[A-Za-z_][A-Za-z0-9_]*\.)' "$_sx_f" 2>/dev/null)" || _sx_rc=$?
        if [ "$_sx_rc" -gt 1 ]; then
            echo "sandbox-policy tests: sfx_scan died on '$_sx_f' (rc=$_sx_rc) -- check 3 output unreliable (#519)" >&2
            _sx_bad=1
            continue
        fi
        if [ -n "$_sx_out" ]; then
            printf '%s\n' "$_sx_out" | grep -Ev ':[0-9]+:[[:space:]]*#' || true
        fi
    done
    [ "$_sx_bad" -eq 0 ]
}
: >"$VIOL"
if ! sfx_scan tests/unit >"$VIOL"; then
    fail "sfx_scan died on tests/unit -- check 3 cannot run (#519)"
fi
if ! sfx_scan tests/e2e '*.sh' >>"$VIOL"; then
    fail "sfx_scan died on tests/e2e -- check 3 cannot run (#519)"
fi
if [ -s "$VIOL" ]; then
    while IFS= read -r vrow; do
        fail "$vrow  <-- rm on a var+suffix operand without the :? empty-var guard"
    done <"$VIOL"
else
    pass "every rm suffix operand carries the :? empty-var guard"
fi
# self-probe: the unguarded shapes must be caught (flag orders, bare rm,
# multi-operand, and the 0.0.45c C3 forms — braced, slash-outside-quotes,
# unquoted), the guarded and pure-variable ones pass
printf '#!/bin/sh\n# probe: unguarded rm suffix variants must be caught (check 3)\nrm -rf "$PX/evil"\nrm -fr "$PX/evil2"\nrm "$PX/evil3"\nrm -rf "$PX/ok" "$PX/evil4"\nrm "${PX:?}/fine"\nrm -f "${PX:?}/fine2"\nrm -rf "${PX}/evil5"\nrm -rf "$PX"/evil6\nrm -rf $PX/evil7\nrm -rf "${PX:?}/sub/fine3"\nrm -f "$PX"\nrm -f "$PX.evil8"\nrm -f "${PX:?}.fine8"\nrm -f $PX.evil9\n' \
    >"$PROBE_DIR/unit/test-probe-sfx.sh"
: >"$VIOL"
if ! sfx_scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "sfx_scan died on the probe scan -- check 3 self-probes unreliable (#519)"
fi
# Guarded count (#260, the #244 f W1 class): grep -c exits 1 on zero
# matches (the scanner regressing to no rows). This suite runs without
# set -e, so the zero path records rather than aborts today — guarded
# for uniformity with the swept family.
_sfx_rows=$(grep -c 'test-probe-sfx.sh' "$VIOL" || true)
if [ "$_sfx_rows" -eq 9 ] && grep -q 'PX/evil' "$VIOL" && grep -q 'PX/evil2' "$VIOL" &&
    grep -q 'PX/evil3' "$VIOL" && grep -q 'PX/evil4' "$VIOL" &&
    grep -q 'PX}/evil5' "$VIOL" && grep -q 'PX./evil6' "$VIOL" &&
    grep -q 'PX/evil7' "$VIOL" && grep -q 'PX.evil8' "$VIOL" &&
    grep -q 'PX.evil9' "$VIOL"; then
    pass "self-probe: unguarded suffix forms caught (rf, fr, bare rm, multi-operand, braced, slash-outside, unquoted, dot quoted+unquoted), guarded/pure pass"
else
    fail "self-probe: check 3 must catch the unguarded suffix variants only (rows=$_sfx_rows)"
    grep 'test-probe-sfx.sh' "$VIOL" || true
fi

# self-probe (#913, left word boundary — both directions). Negative
# leg: an rm preceded by a word character (letter, digit, underscore)
# must NOT start the receiver walk — the five firing shapes of the
# substring class (two rm-suffixed helper names, three prose words)
# must scan clean; all five matched before the boundary (probed
# 2026-12-04, docs-loop v2 wave 2; re-probed at the amendment, the
# underscore row added (#1005 a C1).
mkdir -p "$PROBE_DIR/sfx-word"
printf '#!/bin/sh\n# probe: rm preceded by a word character must NOT start the receiver walk (#913)\nform_arm "$PX/warm-helper"\narm the legs "$PX/prose-arm"\nwarm "$PX/warm-var"\nre-arm the legs "$PX/re-arm-word"\nfoo_rm "$PX/underscore-helper"\n' \
    >"$PROBE_DIR/sfx-word/test-probe-sfx-word-internal.sh"
: >"$VIOL"
if ! sfx_scan "$PROBE_DIR/sfx-word" >"$VIOL"; then
    fail "sfx_scan died on the word-internal probe scan -- check 3 self-probes unreliable (#519)"
fi
_sfx_word_rows=$(grep -c 'test-probe-sfx-word-internal.sh' "$VIOL" || true)
if [ "$_sfx_word_rows" -eq 0 ] && ! grep -q 'PX/warm-helper' "$VIOL" &&
    ! grep -q 'PX/prose-arm' "$VIOL" && ! grep -q 'PX/warm-var' "$VIOL" &&
    ! grep -q 'PX/re-arm-word' "$VIOL" &&
    ! grep -q 'PX/underscore-helper' "$VIOL"; then
    pass "self-probe: rm preceded by a word character (helper names, prose) does not start the receiver walk (#913)"
else
    fail "self-probe: word-internal rm shapes must NOT flag (rows=$_sfx_word_rows) (#913)"
    grep 'test-probe-sfx-word-internal.sh' "$VIOL" || true
fi
# Positive leg: command positions around the boundary must STILL flag —
# indented, after && / ; / ( , /bin/rm and the glued ${V}rm spelling
# (empty V = rm) — over-tightening the boundary reds here.
mkdir -p "$PROBE_DIR/sfx-pos"
printf '#!/bin/sh\n# probe: command positions must still flag with the left word boundary (#913)\n  rm -rf "$PX/indented"\ntrue && rm -rf "$PX/after-amp"\ntrue; rm -rf "$PX/after-semi"\n(rm -rf "$PX/after-paren")\n/bin/rm -rf "$PX/after-slash"\n${PXV}rm -rf "$PX/glued-var"\n' \
    >"$PROBE_DIR/sfx-pos/test-probe-sfx-position.sh"
: >"$VIOL"
if ! sfx_scan "$PROBE_DIR/sfx-pos" >"$VIOL"; then
    fail "sfx_scan died on the position probe scan -- check 3 self-probes unreliable (#519)"
fi
_sfx_pos_rows=$(grep -c 'test-probe-sfx-position.sh' "$VIOL" || true)
if [ "$_sfx_pos_rows" -eq 6 ] && grep -q 'PX/indented' "$VIOL" && grep -q 'PX/after-amp' "$VIOL" &&
    grep -q 'PX/after-semi' "$VIOL" && grep -q 'PX/after-paren' "$VIOL" &&
    grep -q 'PX/after-slash' "$VIOL" && grep -q 'PX/glued-var' "$VIOL"; then
    pass "self-probe: command positions still flag with the boundary (indented, ;/&&/(/, /bin/rm, glued) (#913)"
else
    fail "self-probe: command-position rm shapes must STILL flag (rows=$_sfx_pos_rows, want 6) (#913)"
    grep 'test-probe-sfx-position.sh' "$VIOL" || true
fi

# self-probe (#596): dumps run evidence is pruned from the tests/e2e
# walk. A readable dumps/<label>-<ts>/ carrying a dumped .sh with the
# offending shape must NOT land in the violation list, while a living
# e2e script with the SAME shape still must — the pair discriminates
# the prune from both directions (a scan death fails loud above).
mkdir -p "$PROBE_DIR/e2e/dumps/run-20260101-000000"
printf '#!/bin/sh\n# probe: living e2e script, unguarded suffix -- must be caught\nrm -f "$PX/live-evil"\n' \
    >"$PROBE_DIR/e2e/section-probe.sh"
printf '#!/bin/sh\n# probe: dumped copy, same shape -- must NOT be caught (#596)\nrm -f "$PX/dumped-evil"\n' \
    >"$PROBE_DIR/e2e/dumps/run-20260101-000000/dumped.sh"
: >"$VIOL"
if ! sfx_scan "$PROBE_DIR/e2e" '*.sh' >"$VIOL"; then
    fail "sfx_scan died on the e2e dumps probe scan -- check 3 self-probes unreliable (#519)"
fi
if grep -q 'section-probe.sh' "$VIOL" && grep -q 'PX/live-evil' "$VIOL" &&
    ! grep -q 'dumps/run-20260101' "$VIOL"; then
    pass "self-probe: dumps run evidence pruned from the walk, living e2e scripts kept (#596)"
else
    fail "self-probe: check 3 must scan living e2e scripts but prune dumps run evidence (#596)"
    grep -E 'section-probe|dumps/run' "$VIOL" || true
fi

# self-probe (#1104): cache artifacts are pruned from the tests/e2e
# walk the same way. tests/e2e/cache/ (gitignored) holds the DOWNLOADED
# upstream opencode installer (lib.sh e2e_resolve_cache; per-run
# byte-compare refresh, #969 B7) — since 2026-12-17 (opencode 2.6.0)
# its bytes carry an unguarded rm at :423, so every local e2e run
# re-streams a flagged shape and the next full make test reds. A
# readable cache/ carrying a .sh with the offending shape must NOT
# land in the violation list, while a living e2e script with the SAME
# shape still must — the pair discriminates the prune from both
# directions (a scan death fails loud above).
mkdir -p "$PROBE_DIR/e2e/cache"
printf '#!/bin/sh\n# probe: living e2e script, unguarded suffix -- must be caught\nrm -f "$PX/live-evil"\n' \
    >"$PROBE_DIR/e2e/cache-probe.sh"
printf '#!/bin/sh\n# probe: cached copy, same shape -- must NOT be caught (#1104)\nrm -f "$PX/cached-evil"\n' \
    >"$PROBE_DIR/e2e/cache/installer.sh"
: >"$VIOL"
if ! sfx_scan "$PROBE_DIR/e2e" '*.sh' >"$VIOL"; then
    fail "sfx_scan died on the e2e cache probe scan -- check 3 self-probes unreliable (#519)"
fi
if grep -q 'cache-probe.sh' "$VIOL" && grep -q 'PX/live-evil' "$VIOL" &&
    ! grep -q '/cache/' "$VIOL"; then
    pass "self-probe: cache artifacts pruned from the walk, living e2e scripts kept (#1104)"
else
    fail "self-probe: check 3 must scan living e2e scripts but prune cache artifacts (#1104)"
    grep -E 'cache-probe|/cache/' "$VIOL" || true
fi

# --- 4. trap coverage floor: receivers must sit under an armed trap ------------
# (issue #283; the sibling idiom — test-project-paths.sh #280 c C1 /
# #280 d S2, test-fs-baseline.sh issue #14): a suite with mktemp scratch
# must register a trap on EXIT AND the signal arms INT TERM — a set -e abort
# or a Ctrl-C between a receiver's creation and its inline rm leaked the
# scratch in /tmp. This is the FLOOR check, a lint shape: it pins
# that every receiver-carrying suite HAS a trap statement and that every
# trap statement carries all three arms. Whether the trap's action LIST
# every receiver (variable-level completeness) cannot be grepped — that
# stays the review's job, pinned behaviorally by section 5's mechanism
# cells. (Check 4b, further below: work_* call + local trap in one
# suite = mix — the local trap disarms the harness work registry, #395.) Receiver detection: a live assignment whose value starts with
# an UNESCAPED $(mktemp (comment lines skipped), an optional `command `
# prefix included ($(command mktemp …)); heredoc-embedded child
# scripts carry \$ ( — escaped, excluded by design: child scripts own
# their cleanup. The function form (trap _cleanup EXIT INT TERM) is
# accepted: the arms live on the trap line, the rm lives in the
# function. Line-based like check 3: a trap statement split across a
# backslash continuation hides its arms from the scan — keep the arms
# on the trap's physical line (the self-probes pin the shape). Arms are
# the TOKENS AFTER the action word (shlex, since #498 — see the
# detector note below), so action text (kill -TERM, an in-action
# comment naming the arms) and trailing-comment arm words cannot
# satisfy the arm check — the four #287 defect rounds (b S1/C2, c S1,
# d D1) were exactly this quote-tracking class in the former awk walk.
# Known latent shape gaps, documented not scanned (no live instance;
# heredoc-aware scanning needs a parser the floor deliberately avoids):
# prefixed receivers (local/readonly/export V=…), trap lines inside
# heredocs counting as the suite's trap, and unescaped line-start
# receivers inside quoted heredocs. Substitution-INTERIOR receiver
# shapes are equally latent (#287 b C3/S4): `$( command mktemp)`
# (leading space), `$(env mktemp …)`, `$(command -p mktemp …)`,
# `$(sudo mktemp …)`, backtick forms — the optional `command ` prefix
# covers the one shape the corpus uses (test-status's _w2_dir).
# This suite excludes itself like checks 1-2 (its own trap is pinned by
# shipping the guard, not by scanning itself).
# The detector itself lives in tests/unit/lib/trap_detect.py since
# #498 -- the shlex port of this check's awk program: the trap-arm
# analyzer reads arms from shlex tokens (rider_detect.tokenize with the
# commenter pass first), the receiver regex and the own-call view
# (sq-blanked line, escaped \$( mangled, work_* call shapes) are
# faithful ports -- their latent-shape documentation above carries
# over unchanged. This wrapper is the fail-loud seam: a detector death
# (unreadable file, an EMPTY scan set -- a vanished start point or a
# TOTAL find error, which both yield an empty file list -- or a python
# start failure) returns nonzero with the guard message on stderr, and
# the callers below fail the suite instead of scanning green over
# missing rows (the #496 round-a B1 vacuity class; the guard arm after
# the probe scans executes the death path). Scope note (a A4, #516): a
# PARTIAL find failure (unreadable subtree mid-traversal) yields a
# reduced list and a silent rc-0 scan -- pre-existing semantics, the
# old find|sort|while pipeline behaved identically.
trap_scan() {
    _ts_list="$(mktemp)"
    find "$1" \( -name "${2:-test-*.sh}" -o -path '*/lib/*.sh' \) ! -name 'test-sandbox-policy.sh' |
        sort >"$_ts_list"
    set --
    while IFS= read -r _ts_f; do
        set -- "$@" "$_ts_f"
    done <"$_ts_list"
    python3 "$REPO_ROOT/tests/unit/lib/trap_detect.py" --batch "$@" || {
        echo "sandbox-policy tests: trap_detect failed (rc=$?) -- trap floor output unreliable (#498)" >&2
        command rm -f "$_ts_list"
        return 1
    }
    command rm -f "$_ts_list"
}
# The scan target must exist and hold at least one suite OTHER than this
# guard itself — an absent, emptied or guard-only tests/unit would leave
# $VIOL empty and green the floor vacuously (#287 a S3; #287 b C6 closes
# the guard-only variant: the assert used to count this file). A
# SYMLINKED tests/unit also reds the assert, deliberately: find does not
# descend a symlinked start point, so every scan in this suite would be
# blind there — red beats a silent vacuous green (#287 b C5, kept).
_ts_assert_dir() {
    [ -d "$1" ] && [ -n "$(find "$1" -name 'test-*.sh' ! -name 'test-sandbox-policy.sh' -print -quit 2>/dev/null)" ]
}
_ts_bad=0
_ts_assert_dir tests/unit || _ts_bad=1
if [ "$_ts_bad" -eq 0 ]; then
    pass "scan target present: tests/unit holds unit suites"
else
    fail "scan target missing: tests/unit must exist and hold test-*.sh (floor cannot run)"
fi
: >"$VIOL"
if ! trap_scan tests/unit >"$VIOL"; then
    fail "trap_scan died on tests/unit -- check 4 floor cannot run (#498)"
fi
if [ -s "$VIOL" ]; then
    while IFS='|' read -r tf tk; do
        case "$tk" in
            notrap) fail "$tf has mktemp receiver(s) but no trap statement (#283: register one, arms EXIT INT TERM)" ;;
            arms*) fail "$tf trap statement missing arms:${tk#arms } (#283: every trap needs EXIT INT TERM)" ;;
            mixtrap) fail "$tf mixes work_* calls with a local trap (#395: the local trap disarms the harness registry -- drop one)" ;;
        esac
    done <"$VIOL"
else
    pass "every receiver-carrying suite traps its scratch with EXIT INT TERM arms (trap-coverage floor)"
fi
# self-probe: the notrap and half-armed shapes must be caught, the full
# line-form and function-form fixtures must pass
printf '#!/bin/sh\n# probe: receiver without any trap must be caught (check 4)\nP4A="$(mktemp -d)"\n' \
    >"$PROBE_DIR/unit/test-probe-trap-none.sh"
printf '#!/bin/sh\n# probe: EXIT-only trap must be caught (missing signal arms)\nP4B="$(mktemp -d)"\ntrap "rm -rf \"$P4B\"" EXIT\n' \
    >"$PROBE_DIR/unit/test-probe-trap-exit.sh"
printf '#!/bin/sh\n# probe: full line form passes\nP4C="$(mktemp -d)"\ntrap "rm -rf \"${P4C:-}\"" EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-trap-line.sh"
printf '#!/bin/sh\n# probe: function form passes (arms on the trap line, rm in the function)\nP4D="$(mktemp -d)"\n_p4clean() { rm -rf "${P4D:-}"; }\ntrap _p4clean EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-trap-func.sh"
printf '#!/bin/sh\n# probe: heredoc-escaped receiver (child script) is not a suite receiver\n_cat > /dev/null <<EOF\n_h = \\$(mktemp -d)\nEOF\n' \
    >"$PROBE_DIR/unit/test-probe-trap-heredoc.sh"
: >"$VIOL"
if ! trap_scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "trap_scan died on the probe scan -- check 4 self-probes unreliable (#498)"
fi
if grep -q 'test-probe-trap-none.sh|notrap' "$VIOL"; then
    pass "self-probe: trapless receiver suite is caught"
else
    fail "self-probe: trapless receiver suite must be caught (check 4)"
fi
if grep -q 'test-probe-trap-exit.sh|arms.*no-INT' "$VIOL" && grep -q 'test-probe-trap-exit.sh|arms.*no-TERM' "$VIOL"; then
    pass "self-probe: EXIT-only trap flagged for missing signal arms"
else
    fail "self-probe: EXIT-only trap must be flagged for missing INT/TERM arms (check 4)"
fi
if grep -qE 'test-probe-trap-(line|func|heredoc)\.sh\|' "$VIOL"; then
    fail "self-probe: full line/function-form and heredoc fixtures must pass clean"
    grep -E 'test-probe-trap-(line|func|heredoc)' "$VIOL" || true
else
    pass "self-probe: line form, function form and heredoc fixtures pass clean"
fi
# $(command mktemp …) receivers count too (#287 a C1); action text must
# NOT satisfy the arm check (#287 a C2): the kill -TERM action and the
# in-action comment would arm an EXIT-only trap if arms were read from
# the whole line.
printf '#!/bin/sh\n# probe: command-prefixed receiver without a trap must be caught\nP4E="$(command mktemp -d)"\n' \
    >"$PROBE_DIR/unit/test-probe-trap-cmd.sh"
printf '#!/bin/sh\n# probe: action text must not satisfy the arm check\nP4F="$(mktemp -d)"\ntrap "kill -TERM \\"\\$P4F.child\\"" EXIT\n' \
    >"$PROBE_DIR/unit/test-probe-trap-act.sh"
printf '#!/bin/sh\n# probe: arms named inside an in-action comment must not count\nP4G="$(mktemp -d)"\ntrap "rm -rf \\"\\$P4G\\" # EXIT INT TERM" EXIT\n' \
    >"$PROBE_DIR/unit/test-probe-trap-cmt.sh"
printf '#!/bin/sh\n# probe: a trailing comment carrying quotes must not eat the arms (#287 b S1)\nP4H="$(mktemp -d)"\ntrap "rm -rf \\"\\$P4H\\"" EXIT INT TERM # see "notes"\n' \
    >"$PROBE_DIR/unit/test-probe-trap-tcmt.sh"
printf '#!/bin/sh\n# probe: a trailing comment NAMING the arms must not satisfy them (#287 b C2)\nP4I="$(mktemp -d)"\ntrap "rm -rf \\"\\$P4I\\"" EXIT # TODO: add INT TERM arms\n' \
    >"$PROBE_DIR/unit/test-probe-trap-todo.sh"
printf '#!/bin/sh\n# probe: escaped quotes around an in-action # must not cut the comment scan (#287 c S1)\nP4J="$(mktemp -d)"\ntrap "rm -rf \\"\\$P4J\\" # \\"a # b\\"" EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-trap-esc.sh"
printf '#!/bin/sh\n# probe: sq action ending in a backslash — the skip must not eat the closing quote (#287 d D1)\nP4K="$(mktemp -d)"\ntrap '"'"'rm -rf "$P4K" \\'"'"' EXIT # add INT TERM arms\n' \
    >"$PROBE_DIR/unit/test-probe-trap-sqbs.sh"
: >"$VIOL"
if ! trap_scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "trap_scan died on the probe scan -- check 4 self-probes unreliable (#498)"
fi
if grep -q 'test-probe-trap-cmd.sh|notrap' "$VIOL"; then
    pass "self-probe: command-prefixed receiver caught"
else
    fail "self-probe: command-prefixed receiver must be caught (#287 a C1)"
fi
if grep -q 'test-probe-trap-act.sh|arms.*no-INT' "$VIOL" && grep -q 'test-probe-trap-act.sh|arms.*no-TERM' "$VIOL" &&
    grep -q 'test-probe-trap-cmt.sh|arms.*no-INT' "$VIOL" && grep -q 'test-probe-trap-cmt.sh|arms.*no-TERM' "$VIOL"; then
    pass "self-probe: action text does not satisfy the arm check (TERM/INT named in action flagged)"
else
    fail "self-probe: action-text traps must be flagged for the arms they only name (#287 a C2)"
fi
if grep -q 'test-probe-trap-todo.sh|arms.*no-INT' "$VIOL" && grep -q 'test-probe-trap-todo.sh|arms.*no-TERM' "$VIOL"; then
    pass "self-probe: trailing comment naming arms does not satisfy them (#287 b S1/C2)"
else
    fail "self-probe: trailing comment naming arms must be flagged (#287 b C2)"
fi
if grep -q 'test-probe-trap-tcmt.sh|' "$VIOL"; then
    fail "self-probe: armed trap with a quote-bearing trailing comment must pass clean (#287 b S1)"
    grep 'test-probe-trap-tcmt' "$VIOL" || true
else
    pass "self-probe: quote-bearing trailing comment does not eat the arms (#287 b S1)"
fi
if grep -q 'test-probe-trap-esc.sh|' "$VIOL"; then
    fail "self-probe: escaped quotes around an in-action # must not cut the scan (#287 c S1)"
    grep 'test-probe-trap-esc' "$VIOL" || true
else
    pass "self-probe: escaped-quote action with in-action # passes clean (#287 c S1)"
fi
if grep -q 'test-probe-trap-sqbs.sh|arms.*no-INT' "$VIOL" && grep -q 'test-probe-trap-sqbs.sh|arms.*no-TERM' "$VIOL"; then
    pass "self-probe: sq-final-backslash action — trailing comment does not satisfy arms (#287 d D1)"
else
    fail "self-probe: sq-final-backslash + arm-naming comment must be flagged (#287 d D1)"
fi
# work_* call + local trap must be caught (#395 check 4b): the local
# trap statement replaces the harness registry's central trap -- every
# registered receiver leaks (the #283 class re-entered from the other
# side). The work-only probe passes clean: no literal mktemp receiver
# (work_new lives in the harness), the registry owns the cleanup.
printf '#!/bin/sh\n# probe: work_new call + local trap must be caught (check 4b)\nW="$(work_new)"\ntrap "rm -rf \\"$W\\"" EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-trap-mix.sh"
printf '#!/bin/sh\n# probe: work_new without a local trap passes (registry owns cleanup)\nW="$(work_new)"\n' \
    >"$PROBE_DIR/unit/test-probe-work-only.sh"
printf '#!/bin/sh\n# probe: a trailing comment naming work_new must not count as a call\nW=1 # migrated via work_new in #395\ntrap "rm -rf \\"$W\\"" EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-work-cmt.sh"
printf '#!/bin/sh\n# probe: the function definition form is not a call\nwork_new() { :; }\n' \
    >"$PROBE_DIR/unit/test-probe-work-def.sh"
# escaped heredoc/dq child code must not count as the suite's call
# (round A C1): both the receiver check's documented \$ ( shape and its
# dq variant, alongside a local trap -- the pre-C1 scanner flagged this
# mix spuriously.
printf '#!/bin/sh\n# probe: escaped child code is not the parent call (C1)\n_h = \\$(work_new)\nW="\\$(work_new_file)"\ntrap "rm -rf \\"$H\\" \\"$W\\"" EXIT INT TERM\n' \
    >"$PROBE_DIR/unit/test-probe-work-esc.sh"
: >"$VIOL"
if ! trap_scan "$PROBE_DIR/unit" >"$VIOL"; then
    fail "trap_scan died on the probe scan -- check 4 self-probes unreliable (#498)"
fi
if grep -q 'test-probe-trap-mix.sh|mixtrap' "$VIOL"; then
    pass "self-probe: work_new + local trap mix is caught"
else
    fail "self-probe: work_new + local trap must be caught (check 4b)"
fi
if grep -qE 'test-probe-(work-only|work-cmt|work-def|work-esc)\.sh\|' "$VIOL"; then
    fail "self-probe: work-only, comment-only, definition and escaped-child forms must pass clean"
    grep -E 'test-probe-(work-only|work-cmt|work-def|work-esc)' "$VIOL" || true
else
    pass "self-probe: work-only, comment-only, definition and escaped-child forms pass clean"
fi
# detector-death guard arm (#498, the #496 a B1/b D3 shape): one
# executed death through the wrapper -- a scan target whose file list
# comes back empty (vanished dir, find error) reaches the detector with
# no operands; the wrapper must fail loud with the guard message on
# stderr and a nonzero rc, observed the way a failing sweep observes it
# (stderr captured, stdout discarded). Without the guard an empty or
# dead scan writes zero rows and every check-4 verdict below greps an
# empty file green.
_tsg_rc=0
_tsg_err="$( (trap_scan "$PROBE_DIR/no-such-dir-$$") 2>&1 >/dev/null)" || _tsg_rc=$?
if [ "$_tsg_rc" -ne 0 ] && printf '%s\n' "$_tsg_err" | grep -q 'trap floor output unreliable'; then
    pass "self-probe: a trap_detect death fails loud (guard message + rc, #498)"
else
    fail "self-probe: a trap_scan death must fail loud with the guard message (#498)"
fi
# detector-death guard arms for scan/sfx_scan (#519, the a A2
# residual): one executed death each -- a scratch scan set holding an
# unreadable suite file; the wrappers must fail loud (guard message on
# stderr + nonzero rc) instead of letting the callers read green over
# the missing rows (the old || true call sites did).
# The greps are leg-specific (#522, from #520 review a B1): both guard
# messages share their "output unreliable" suffix with the empty-set
# message, so the old suffix greps stayed green when a one-token
# refactor rerouted the death scenario into the empty guard (the #520
# review-a B-axis ran exactly that -readable patch as an executed
# false-pass proof -- PR #520 timeline, finding a B1). The death arms
# grep 'died on', the empty arms 'found no suites' -- one phrase per
# leg, the discrimination convention the wave's sibling suites follow
# with their own pairs (test-docs.sh: 'scope scan died' / 'empty scope
# scan'; test-rules-meta.sh: 'lane b scan died' / 'lane b scan empty').
# Root-context caveat (#520 a B4): these deaths are DAC-enforced
# (chmod 000) -- as root awk/grep read through and these arms
# false-red; no root invocation path exists for this suite today (CI
# runner user, no e2e/kit-script call site; the vanished-dir arms
# elsewhere in this suite are root-safe). Since #859 the two arms are
# uid-gated with disclosed skip rows, so the caveat no longer relies
# on the suite never meeting a root runner.
if [ "$(id -u)" != 0 ]; then
    _dg_dir="$(mktemp -d)"
    printf '#!/bin/sh\n# probe: unreadable file kills the scan detectors\n_dg="$(mktemp -d)"\n' \
        >"$_dg_dir/test-probe-dying.sh"
    chmod 000 "$_dg_dir/test-probe-dying.sh"
    _dg_rc=0
    _dg_err="$( (scan "$_dg_dir") 2>&1 >/dev/null)" || _dg_rc=$?
    if [ "$_dg_rc" -ne 0 ] && printf '%s\n' "$_dg_err" | grep -q 'scan died on'; then
        pass "self-probe: a scan detector death fails loud (#519)"
    else
        fail "self-probe: a scan death must fail loud with the guard message (#519)"
    fi
    _dg_rc=0
    _dg_err="$( (sfx_scan "$_dg_dir") 2>&1 >/dev/null)" || _dg_rc=$?
    chmod 755 "$_dg_dir/test-probe-dying.sh"
    command rm -rf "${_dg_dir:?}"
    if [ "$_dg_rc" -ne 0 ] && printf '%s\n' "$_dg_err" | grep -q 'sfx_scan died on'; then
        pass "self-probe: an sfx_scan detector death fails loud (#519)"
    else
        fail "self-probe: an sfx_scan death must fail loud with the guard message (#519)"
    fi
else
    echo "  pin skipped: scan-death arm needs a non-root uid (root reads through 000) (#859)"
    echo "  pin skipped: sfx_scan-death arm needs a non-root uid (root reads through 000) (#859)"
fi
# empty-scan-set legs: a vanished scan dir must fail loud too (zero
# scanned suites must never read as a clean verdict)
_dg_rc=0
_dg_err="$( (scan "$PROBE_DIR/no-such-dir-$$") 2>&1 >/dev/null)" || _dg_rc=$?
if [ "$_dg_rc" -ne 0 ] && printf '%s\n' "$_dg_err" | grep -q 'found no suites'; then
    pass "self-probe: an empty scan set fails loud (#519)"
else
    fail "self-probe: an empty scan set must fail loud with the guard message (#519)"
fi
_dg_rc=0
_dg_err="$( (sfx_scan "$PROBE_DIR/no-such-dir-$$") 2>&1 >/dev/null)" || _dg_rc=$?
if [ "$_dg_rc" -ne 0 ] && printf '%s\n' "$_dg_err" | grep -q 'found no suites'; then
    pass "self-probe: an empty sfx_scan set fails loud (#519)"
else
    fail "self-probe: an empty sfx_scan set must fail loud with the guard message (#519)"
fi
# scan-target assert must fail loudly on a vanished directory (#287 a S3)
_ts_probe=0
_ts_assert_dir "$PROBE_DIR/unit/no-such-dir-$$" || _ts_probe=1
if [ "$_ts_probe" -eq 1 ]; then
    pass "self-probe: absent scan target fails the assert (no vacuous floor pass)"
else
    fail "self-probe: absent scan target must fail the assert (#287 a S3)"
fi
# ...and on a present-but-empty one (#287 b C6: guard-only/emptied trees
# must not pass the assert)
_ts_empty="$(mktemp -d)"
_ts_probe2=0
_ts_assert_dir "$_ts_empty" || _ts_probe2=1
command rm -rf "${_ts_empty:?}"
if [ "$_ts_probe2" -eq 1 ]; then
    pass "self-probe: empty scan target fails the assert (guard-only trees cannot pass)"
else
    fail "self-probe: empty scan target must fail the assert (#287 b C6)"
fi

# --- 5. behavioral: the trap idiom collects scratch on abort and signal --------
# (#283 representative pin, the issue's fix sketch): a generated
# mini-suite runs with an ISOLATED TMPDIR (its mktemp receiver can only
# land there), a forced set -e abort inside the receiver window must
# leave ZERO entries behind; the trap-gone control arm must leave the
# scratch BEHIND — the cell pair proves the pin discriminates through
# the trap, not through the abort. The signal cells drive SIGTERM into
# the window via a session-group kill (setsid; the sleep must die with
# the shell or the trap waits out the window), with an elapsed-time
# guard: a kill that never landed would let the child finish normally
# and green the cell through the EXIT arm — the wrong mechanism
# (0.0.46a F2 vacuity class). Known caveats, recorded (#287 b Q3): the
# <10 s bound leaves ~9 s of slack beyond the mandatory 1 s sleep — a
# heavily loaded host can false-red a cell (loud, self-diagnosing); and
# a FAST-exiting child (sleep missing from PATH — not realistic on CI)
# would green the armed cell through the EXIT arm with elapsed ~0; the
# elapsed guard catches only the slow misses.
_bh_cell() {
    # $1 = armed|gone, $2 = abort|term -- prints "<leftovers> <elapsed>"
    _bh_dir="$(mktemp -d)"
    # The cell runs inside command substitution, and dash resets the
    # parent's caught traps in $( ) — the SUITE trap can never see this
    # _bh_dir (its top-level copy stays empty; #287 b C7 refuted the
    # round-a suite-trap operand). The cell subshell catches its own
    # signals instead — w2_run's idiom — and the EXIT arm owns the
    # normal path (no tail rm).
    trap 'command rm -rf "${_bh_dir:-}"' EXIT INT TERM
    _bh_start=$(date +%s)
    case "$1:$2" in
        armed:abort | armed:term)
            _bh_trap='trap '"'"'rm -rf "${BHW:-}"'"'"' EXIT INT TERM'
            ;;
        gone:abort | gone:term)
            _bh_trap=':'
            ;;
    esac
    if [ "$2" = abort ]; then
        TMPDIR="$_bh_dir" sh -c "
            set -e
            $_bh_trap
            BHW=\"\$(mktemp -d)\"
            exit 3
        " _ >/dev/null 2>&1 || :
    else
        TMPDIR="$_bh_dir" setsid sh -c "
            $_bh_trap
            BHW=\"\$(mktemp -d)\"
            sleep 30
        " _ >/dev/null 2>&1 &
        _bh_pid=$!
        sleep 1
        kill -TERM "-$_bh_pid" 2>/dev/null || :
        wait "$_bh_pid" 2>/dev/null || :
    fi
    _bh_left=$(find "$_bh_dir" -mindepth 1 | wc -l | tr -d ' ')
    _bh_el=$(($(date +%s) - _bh_start))
    # no tail rm — the cell trap above owns every path (normal, abort,
    # signal; the EXIT arm fires on subshell return)
    printf '%s %s' "$_bh_left" "$_bh_el"
}
_bh_abort_armed=$(_bh_cell armed abort)
_bh_abort_gone=$(_bh_cell gone abort)
_bh_term_armed=$(_bh_cell armed term)
_bh_term_gone=$(_bh_cell gone term)
if [ "${_bh_abort_armed%% *}" = 0 ]; then
    pass "abort window: armed trap leaves zero leftovers"
else
    fail "abort window: armed trap must leave zero leftovers (got $_bh_abort_armed)"
fi
if [ "${_bh_abort_gone%% *}" -ge 1 ]; then
    pass "abort window: trap-gone control leaks (pin discriminates)"
else
    fail "abort window: trap-gone control must leak — otherwise the abort cell is vacuous (got $_bh_abort_gone)"
fi
if [ "${_bh_term_armed%% *}" = 0 ] && [ "${_bh_term_armed##* }" -lt 10 ]; then
    pass "signal window: armed trap leaves zero leftovers, TERM landed (<10s)"
else
    fail "signal window: armed trap must collect within the kill window (got $_bh_term_armed; elapsed must be <10)"
fi
if [ "${_bh_term_gone%% *}" -ge 1 ] && [ "${_bh_term_gone##* }" -lt 10 ]; then
    pass "signal window: trap-gone control leaks, TERM landed (pin discriminates)"
else
    fail "signal window: trap-gone control must leak within the kill window (got $_bh_term_gone; elapsed must be <10)"
fi

# #1261 b B1: the trap_detect driver carries the dont_write_bytecode
# flag BEFORE its rider_detect import — the import's bytecode-cache
# write precedes the imported module's body (the #1261 a A1 class),
# so without this flag a __pycache__ lands beside the lib module on
# every suite run. This suite predates the shared harness (no
# live_src), so the count implements the comment-strip rider inline:
# full-line comments are stripped before counting, so commenting the
# flag out reds instead of surviving.
_SP_FLAGGED="$(python3 -c '
import sys
src = open(sys.argv[1], encoding="utf-8").read()
live = [l for l in src.splitlines() if not l.lstrip().startswith("#")]
print("\n".join(live).count("sys.dont_write_bytecode = True"))
' "$REPO_ROOT/tests/unit/lib/trap_detect.py")"
if [ "$_SP_FLAGGED" = "1" ]; then
    pass "#1261 b B1: trap_detect carries the dont_write_bytecode flag"
else
    fail "#1261 b B1: trap_detect carries no dont_write_bytecode flag (found ${_SP_FLAGGED:-ERR})"
fi

# --- 6. root-run refusal coverage floor (#1302) --------------------------------
# The harness refuses a root run at source time (_refuse_root, pinned
# by test-harness.sh section 14); this suite carries the same guard
# inline (top of file) because it predates the harness and audits it.
# The floor: EVERY tests/unit/test-*.sh must reach one of the two --
# source lib/harness.sh on a live line (the dot-command spelling or a
# variable assignment carrying the path) or carry its own guard (an
# echo row with the refusal phrase). The needles are anchored against
# this file being scanned itself: a bare containment needle would let
# the walker's own argument lines satisfy the check (conventions
# "Source-counting pins", the self-match class), so needle one anchors
# on a line-leading dot, needle two on a name= assignment, needle
# three on an echo row. Comment lines never count (full-line strip).
# The walker takes its target directory as an argument, so the red
# path runs against planted scratch files, never the tree; an empty
# scan set is not a clean verdict (the scan() shape above).
_rr_floor() {
    # $1 = directory holding test-*.sh suites. Violation rows go to
    # stdout (the data channel), walker errors to stderr; rc 0 clean,
    # rc 1 violations, rc 2 death or empty scan set.
    python3 -c '
import glob, os, re, sys
d = sys.argv[1]
if not os.path.isdir(d):
    print("rr-floor: not a directory: " + d, file=sys.stderr)
    sys.exit(2)
files = sorted(glob.glob(os.path.join(d, "test-*.sh")))
if not files:
    print("rr-floor: found no suites in " + d, file=sys.stderr)
    sys.exit(2)
src_re = re.compile(r"^\. .+lib/harness\.sh")
asg_re = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=.*lib/harness\.sh")
viol = 0
for f in files:
    try:
        lines = open(f, encoding="utf-8", errors="replace").read().splitlines()
    except OSError as e:
        print("rr-floor: cannot read " + f + ": " + str(e), file=sys.stderr)
        sys.exit(2)
    live = [l for l in lines if not l.lstrip().startswith("#")]
    covered = any(src_re.search(l) or asg_re.search(l) for l in live)
    if not covered:
        covered = any(
            l.lstrip().startswith("echo ") and "refusing to run as root" in l
            for l in live
        )
    if not covered:
        print("rr-floor: no root-refusal coverage: " + f)
        viol = 1
sys.exit(viol)
' "$1"
}

# main leg: the real tree -- every suite reaches a guard.
_rr_rc=0
_rr_out="$(_rr_floor "$REPO_ROOT/tests/unit" 2>&1)" || _rr_rc=$?
if [ "$_rr_rc" -eq 0 ] && [ -z "$_rr_out" ]; then
    pass "root-refusal floor: every unit suite reaches a guard (#1302)"
else
    fail "root-refusal floor: uncovered suites (rc=$_rr_rc rows=[$(printf '%s' "$_rr_out" | tr '\n' ' ')]) (#1302)"
fi

# red path: the walker discriminates -- planted scratch rows (a bare
# suite reds; both covered shapes pass).
mkdir -p "$PROBE_DIR/rrf" "$PROBE_DIR/rrf-empty" "$PROBE_DIR/rrf-stub"
printf '#!/bin/sh\npass one\n' >"$PROBE_DIR/rrf/test-bare.sh"
printf '#!/bin/sh\n. "$SCRIPT_DIR/lib/harness.sh"\n' >"$PROBE_DIR/rrf/test-sourced.sh"
printf '#!/bin/sh\nif [ "$(id -u)" = 0 ]; then\n    echo "probe: refusing to run as root" >&2\n' \
    >"$PROBE_DIR/rrf/test-ownguard.sh"
printf '    exit 1\nfi\n' >>"$PROBE_DIR/rrf/test-ownguard.sh"
_rr_rc=0
_rr_out="$(_rr_floor "$PROBE_DIR/rrf" 2>&1)" || _rr_rc=$?
if [ "$_rr_rc" -eq 1 ] &&
    printf '%s' "$_rr_out" | grep -qF "no root-refusal coverage: " &&
    printf '%s' "$_rr_out" | grep -qF "test-bare.sh" &&
    ! printf '%s' "$_rr_out" | grep -qF "test-sourced.sh" &&
    ! printf '%s' "$_rr_out" | grep -qF "test-ownguard.sh"; then
    pass "root-refusal floor red path: the bare suite reds, both covered shapes pass (#1302)"
else
    fail "root-refusal floor red path (rc=$_rr_rc rows=[$(printf '%s' "$_rr_out" | tr '\n' ' ')]) (#1302)"
fi

# empty scan set: zero scanned files is never a clean verdict.
_rr_rc=0
_rr_err="$(_rr_floor "$PROBE_DIR/rrf-empty" 2>&1)" || _rr_rc=$?
if [ "$_rr_rc" -eq 2 ] && printf '%s' "$_rr_err" | grep -qF "found no suites"; then
    pass "root-refusal floor: an empty scan set fails loud (#1302)"
else
    fail "root-refusal floor: an empty scan set must fail loud (rc=$_rr_rc out=[$_rr_err]) (#1302)"
fi

# this suite's own inline guard, behaviorally: the real file driven
# with id stubbed to uid 0 -- it must abort at the top with the
# refusal row, rc 1, before any check runs and before any scratch is
# created (appended PATH: id resolves to the stub, the driver and
# every other external resolve ambient). Recursion guard (the
# OPK_SC_PROBE_DEPTH idiom, test-string-continuations): the drive
# spawns THIS suite, and with the guard broken the child would run
# through to this arm again and recurse one full suite run per level,
# forever -- the sabotage cycle caught exactly that shape (a pin must
# fail loud, never hang). The marker makes a nested child skip the
# drive; the healthy child never reaches this arm at all. The marker
# is INTERNAL to this probe mechanism: a user-exported value >= 1
# skips the drive with a visible row (never a red); a non-numeric
# inherited value fails the -ge test safely (the drive runs).
if [ "${OPK_RR_DEPTH:-0}" -ge 1 ]; then
    echo "  pin skipped: own-guard drive (nested copy, depth guard) (#1302)"
else
    printf '#!/bin/sh\necho 0\n' >"$PROBE_DIR/rrf-stub/id" && chmod 755 "$PROBE_DIR/rrf-stub/id"
    _rr_rc=0
    _rr_out="$(OPK_RR_DEPTH=1 PATH="$PROBE_DIR/rrf-stub:$PATH" sh "$REPO_ROOT/tests/unit/test-sandbox-policy.sh" 2>&1)" || _rr_rc=$?
    if [ "$_rr_rc" -eq 1 ] && printf '%s' "$_rr_out" | grep -qF "refusing to run as root"; then
        pass "this suite refuses a root run through its own inline guard (#1302)"
    else
        fail "this suite must refuse a root run through its own guard (rc=$_rr_rc out=[$_rr_out]) (#1302)"
    fi
fi

echo ""
echo "========================================"
if [ "$failed" -gt 0 ]; then
    echo "  FAILED: $failed violation(s)"
    echo "========================================"
    exit 1
fi
echo "  All sandbox-policy checks passed."
echo "========================================"
