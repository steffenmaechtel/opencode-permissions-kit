#!/usr/bin/env python3
"""rm_census.py -- the canonical bare-cleanup-rm census walker (#1284).

Class: a bare `rm` (any flag form, any operand shape) whose failure the
enclosing arm does not consume -- the #1211 guard class, tree-wide. Under
`set -e` a failing rm in a KILL position ends the run (or the trap body)
with rm's rc while the designed behavior after it never fires (mechanism
pr-1209 a B1); the fix shape is the `|| true` house idiom (pr-1209 b C2).
The walker is the standing census behind the zero gate in
tests/unit/test-rm-census.sh: it reds on any bare rm a future session
plants in the shipped tree or the scripts surface, including mid-line,
trap-registered and inline-trap-string forms the per-file presence pins
cannot see.

Probed member semantics (2026-12-29, dash + bash 5.2, directory-operand
refusal vector -- the #1282-safe form; full table in the #1284 record,
internal/records/rm-guard-census.md):

- rm's leg followed by `||` (ANY handler: `true`, `:`, `{`, an
  assignment like `_gpb_rmok=1`, a function) -- HANDLED, non-member.
- rm's leg followed by `&&` (rm non-final in the AND-OR list) --
  EXEMPT, non-member: set -e never fires on a failing non-final member
  (probed; the final member still kills).
- rm in a negated pipeline (`! rm ...`) -- EXEMPT, non-member (probed).
- rm inside an if/elif/while/until CONDITION (the nearest preceding
  keyword in the leg is if/elif/while/until/for -- body keywords then/
  do/else do not exempt) -- rc consumed by the compound, non-member.
- rm's leg followed by `;`, `|`, or statement END -- MEMBER: `;`/end
  are the kill forms; `|` is the pipefail stance (a failing rm mid-
  pipeline is masked without pipefail, kills with it; 3 corpus files
  EXECUTE `set -o pipefail` -- the guarded `(set -o pipefail) …` form
  in install.sh/config.sh/update.sh, dash rejects the option outright
  -- and a pipeline whose TERMINAL separator is `||` or `&&` is
  consumed/exempt at its end, so `rm … | consumer || true` is a
  non-member).
- rm inside `$( )` -- MEMBER as a bare capture (the assignment's rc is
  the substitution's rc; set -e kills at the assignment, both shells),
  non-member when the capture is `||`-consumed (`out=$(rm ...) || rc=$?`).
- Trap bodies are MEMBERS (the #1284 decision): a failing rm inside an
  EXIT/INT/TERM trap body cuts the remaining body AND overrides the
  script's exit rc (rc 7 -> 1, `exit 130` never reached -- probed in
  both shells; the landed "exit already in flight, rc determined"
  cause was falsified). Without set -e the same body is harmless
  (probed) -- liveness is the CALLER's errexit state (#534's class),
  and the house precedent guards dormant sites as shape-correct.

Non-member classes encoded MECHANICALLY (the #538 shapes, all five):
1. comment lines (join_statements skips them) and trailing comments
   (cut_comment: quote-aware, word-start `#` only -- `rm ... || true
   # note` stays mitigated, `rm -f x # || true` stays BARE, `"#fff"`
   in quotes is never a comment, `${VAR#x}` never truncates);
2. string prose (shlex keeps quoted content inside one token, so
   `note "... rm -f ..."` and inline trap-registered FUNCTION names
   never match the bare `rm` token);
3. heredoc bodies (leg_census.strip_heredoc_bodies, reused);
4. designed-helper argument position (DESIGNED_HELPERS: `un_rc_q`
   consumes the rm's rc into rows BY DESIGN -- guarding it is a
   defect; widen the tuple, never the suite);
5. argument position generally (`echo rm`, `grep rm x` -- the token
   walk demands command position: leg head, or after a command-position
   token).

Command-position tokens (the token BEFORE the rm): `(` `{` `)` `then`
`do` `else` `elif` -- plus the wrapper family: `sudo`, words ending
`_sudo` or `sudo}` (the `${OPK_WSL_SUDO-sudo}` expansion form), which
invoke the following word AS the command. A bare `rm` token can never
be quoted prose (shlex would have kept it inside the string token), so
every `rm` token the position walk admits is a real command word.

Trap ACTION strings are live command text, not prose: a `trap` head
statement re-scans its action argument (tokens[1], `--` skipped) one
level deep -- `trap 'rm -f "$X"' EXIT` and `trap 'rm ...; exit 130' INT`
flag like their function-body twins, so the scripts/ inline forms
cannot escape the gate as "string content". The action re-scan is
ADDITIVE (round a B1: an early return dropped the statement's own
later legs -- `trap 't' EXIT; rm -f x` never flagged; one row per
statement either way, statement granularity is documented).

Skipped shapes (each a documented residual; the review rounds cover
them): rm inside backticks (tokenizer sees a word token; the corpus
carries backtick-rm only in comment prose), `eval`-string content,
unparseable statements (tokenize returns None -- both passes failed),
a case-arm PATTERN `rm)` (next token `)`) and a function DEFINITION
named rm (next token `(`) -- neither is a command call site, and an rm
in a MULTI-LINE compound condition (the keyword on its own physical
line: `if\\n  rm -f x\\nthen`) flags BARE although the compound
consumes the rc -- join_statements folds continuations, never compound
keywords, so the rm arrives as a standalone statement and the keyword
exemption never sees it; round b D2, pre-existing, zero live corpus
instances, loud-red failure mode only).

Output: one row per member STATEMENT (a statement with several
members -- e.g. a trap action and a trailing leg -- yields one row;
statement granularity, round b D1):
    BARE\\t<path>:<start-line>\\t<statement prefix>
plus a stderr summary. rc 0 when every file was scanned (the census
verdict is the ROW COUNT, read by the caller); rc 1 no files given (the
empty scan set fails loud); rc 2 when a file was unreadable (a silently
shrunken corpus would false-green the zero pin).

Corpus: enumerated by the SUITE (files/ + scripts/*.sh, shell-syntax
files only -- .sh suffix or `#!/bin/sh` first line), never by the tool;
the walker is a pure scanner so the corpus policy stays one place.
"""

import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from leg_census import strip_heredoc_bodies  # noqa: E402
from rider_detect import join_statements, tokenize  # noqa: E402

DESIGNED_HELPERS = ('un_rc_q',)
CMD_POS = ('(', '{', ')', 'then', 'do', 'else', 'elif')
# separator tokens as shlex emits them: punctuation runs group, so `;;`
# arrives as one token and a backgrounded command ends at a bare `&`.
SEPS = (';', ';;', '&&', '||', '|', '&')
# || : a handler consumed the failure; && : rm is non-final in the AND-OR
# list (set -e exempts non-final members, probed); & : backgrounded, the
# async job's rc is never observed by set -e.
HANDLER_SEPS = ('||', '&&', '&')


def is_wrapper(tok):
    """The sudo-family wrappers: the token invokes the NEXT word as the
    command (`sudo rm ...`, `_sb_sudo rm ...`, `${OPK_WSL_SUDO-sudo} rm`)."""
    return tok == 'sudo' or tok.endswith('_sudo') or tok.endswith('sudo}')


def cut_comment(stmt):
    """Quote-aware comment cut: everything from an UNQUOTED word-start
    `#` (statement start, after whitespace, after a backslash-escaped
    run) is comment, not code. A `#` inside quotes or glued into a word
    (`${VAR#x}`) is word content -- no cut."""
    out = []
    insq = indq = False
    i, n = 0, len(stmt)
    while i < n:
        ch = stmt[i]
        if insq:
            out.append(ch)
            if ch == "'":
                insq = False
        elif indq:
            out.append(ch)
            if ch == '\\':
                if i + 1 < n:
                    out.append(stmt[i + 1])
                    i += 1
            elif ch == '"':
                indq = False
        else:
            if ch == '\\':
                out.append(ch)
                if i + 1 < n:
                    out.append(stmt[i + 1])
                    i += 1
            elif ch == "'":
                insq = True
                out.append(ch)
            elif ch == '"':
                indq = True
                out.append(ch)
            elif ch == '#' and (i == 0 or stmt[i - 1] in ' \t'):
                break
            else:
                out.append(ch)
        i += 1
    return ''.join(out)


def walk_statement(toks, depth=0):
    """Return the member prefixes (statement text cut to a prefix) for
    one tokenized statement -- [] when nothing flags."""
    if not toks:
        return []
    members = []
    if toks[0] == 'trap' and depth == 0:
        # the ACTION argument is live command text, scanned one level
        # deep (round a B1: no early return -- the statement's own legs
        # still walk, so `trap 't' EXIT; rm -f x` flags the trailing rm)
        k = 1
        if k < len(toks) and toks[k] == '--':
            k += 1
        if k < len(toks):
            sub = tokenize(cut_comment(toks[k]))
            if sub:
                for m in walk_statement(sub, depth + 1):
                    members.append(m)
    legs = []
    start = 0
    for i, t in enumerate(toks):
        if t in SEPS:
            legs.append((start, i, t))
            start = i + 1
    legs.append((start, len(toks), None))
    for li, (ls, le, sep) in enumerate(legs):
        h = ls
        while h < le and toks[h] == '!':
            h += 1
        negated = h > ls
        if h < le and toks[h] in DESIGNED_HELPERS:
            continue
        for i in range(ls, le):
            if toks[i] != 'rm':
                continue
            if i + 1 < len(toks) and toks[i + 1] in (')', '(', '()', ';;'):
                continue   # case-arm pattern / function-definition name
            if keyword_exempt(toks, ls, i):
                continue   # if/elif/while/until/for condition (below)
            if negated:
                continue   # ! rm / ! sudo rm ...: set -e exempt (probed)
            if i == h:
                pass   # leg head: command position
            else:
                p = i - 1
                if p < ls or not (toks[p] in CMD_POS or is_wrapper(toks[p])):
                    continue   # argument position, not a command call
            if sep in HANDLER_SEPS:
                continue   # || : handled; && : non-final exemption
            if sep == '|':
                # round a B3: the pipeline's TERMINAL separator decides --
                # `rm | consumer || true` is handler-consumed at the end,
                # `rm | consumer;` / a bare pipeline end stay members
                # (the pipefail stance)
                term = pipeline_terminal(legs, li)
                if term in HANDLER_SEPS:
                    continue
            members.append((i, sep))
    return members


# round a B2: condition context via the nearest preceding keyword IN THE
# LEG -- `elif rm` after an earlier `then` (a first-then index missed it);
# body keywords (then/do/else) do not exempt, so `then rm` stays a member.
KEYWORDS = ('if', 'elif', 'while', 'until', 'for', 'then', 'else', 'do',
            'done', 'fi', 'case', 'esac', 'in')
EXEMPTING = ('if', 'elif', 'while', 'until', 'for')


def keyword_exempt(toks, ls, i):
    """True when the nearest keyword before the rm (within its leg) is a
    condition introducer: the rm runs in an if/elif/while/until/for
    CONDITION, and the compound consumes its rc."""
    for j in range(i - 1, ls - 1, -1):
        if toks[j] in KEYWORDS:
            return toks[j] in EXEMPTING
    return False


def pipeline_terminal(legs, li):
    """The first separator after leg li that is not '|' (None at end):
    the separator that terminates the pipeline leg li belongs to."""
    for lj in range(li + 1, len(legs)):
        if legs[lj][2] != '|':
            return legs[lj][2]
    return None


def scan_file(path):
    """Yield (start-line, statement prefix) member rows for one file."""
    with open(path, encoding='utf-8', errors='replace') as fh:
        text = fh.read()
    for start, stmt in join_statements(strip_heredoc_bodies(text)):
        code = cut_comment(stmt)
        if not code.strip():
            continue
        toks = tokenize(code)
        if toks is None:
            continue   # unparseable: documented residual
        if walk_statement(toks):
            yield start, stmt.strip()[:150]


def main(argv):
    args = argv[1:]
    if not args:
        sys.stderr.write('rm_census.py: no files given\n')
        return 1
    rows = 0
    files = 0
    for path in args:
        try:
            found = list(scan_file(path))
        except OSError as exc:
            sys.stderr.write('rm_census: unreadable %s (%s)\n' % (path, exc))
            return 2
        files += 1
        for start, prefix in found:
            rows += 1
            sys.stdout.write('BARE\t%s:%d\t%s\n' % (path, start, prefix))
    sys.stderr.write('rm_census: %d bare rm(s) over %d file(s)\n'
                     % (rows, files))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
