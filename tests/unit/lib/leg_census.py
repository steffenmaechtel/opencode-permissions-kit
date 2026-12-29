#!/usr/bin/env python3
"""leg_census.py -- the canonical blind-leg census walker (opk-agent-feedback#433).

Class: a blind top-level `&&` leg after a check-family call (the
fail-loud detector-sweep defect class, agent/conventions.md
"Fail-loud detector sweeps"; census issue #1129, walker topic
opk-agent-feedback#433). `check` tallies only its own arguments and
ends rc 0 on BOTH verdict paths (tests/unit/lib/harness.sh pass/fail),
so a `&&` continuation at a call site runs at statement level, outside
the pass/fail tally: the suffix leg counts nowhere, and under a
`set -e` suite its failure aborts the whole run instead of landing as
one counted FAIL row.

A statement is a MEMBER when a check-family call leg (head after
skipping `!` is check / check_live / check_absent -- the family the
#1129 census named; edit DEFAULT_FAMILY to widen) is followed by a
top-level `&&` separator whose next leg's head is not itself a
check-family call. NOT members (classified, the #1129 census rules):
`&&` inside a check's argument string (the legs ride inside one
counted compound), the conditional idiom `grep -q x f && check "a"
true || check "b" false` (both arms counted), and `check "a" cmd &&
check "b" cmd2` (both legs counted). One row per member STATEMENT
(the first blind suffix decides the row; the fix converts every
suffix leg).

Phases (the pinned discipline, reused not reimplemented):
  1. heredoc bodies blanked (data, not code -- the test-sandbox-policy
     floor's rule; a member-shaped line inside a heredoc body must not
     flag, so generated scripts in e2e fixtures stay out of the
     census); line numbers stay intact for the rows,
  2. statement join -- rider_detect.join_statements (backslash and
     trailing && / || / | continuations, the awk-port joiner the
     rider lint pins),
  3. quote-aware token walk -- rider_detect.tokenize (POSIX shlex,
     punctuation_chars, the two-pass commenter order that keeps
     ${VAR#x} whole while rescuing trailing-comment apostrophes),
  4. the leg walk above.

Documented limits (each a shape the walker does NOT flag; the review
round's classification duty covers them): a check call LED by a
subshell/`$( ` opener shares the outer leg's non-family head (`(
check ... ) && blind` stays out), `|&` is not joined (bash-only,
absent in the suites), unparseable statements fail still (both passes
raise -- the rider payload extractor's unterminated branch), and
family heads outside DEFAULT_FAMILY are out of the class by
definition. Historical corroboration: at the #1129 pre-conversion
tree the walker reproduces exactly the census's 7 members; at HEAD it
must find 0 (the standing zero pin, tests/unit/test-leg-census.sh).

Output: one row per member,
    MEMBER\\t<path>:<start-line>\\t<statement prefix>
plus a stderr summary. rc 0 when every file was scanned (the census
verdict is the ROW COUNT, read by the caller); rc 1 no files given
(the empty scan set fails loud -- live_src's no-files guard follows
the same rule, tests/unit/lib/harness.sh); rc 2 when a file
was unreadable (a silently shrunken corpus would false-green the
zero pin).
"""

import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rider_detect import join_statements, tokenize  # noqa: E402

DEFAULT_FAMILY = ('check', 'check_live', 'check_absent')
SEPS = (';', '|', '||', '&&')

RE_HEREDOC_OP = re.compile(r'<<-?[ \t]*([\'"]?)([A-Za-z_][A-Za-z0-9_]*)\1')


def strip_heredoc_bodies(text):
    """Phase 1: blank heredoc body lines (and their terminator), keep
    line numbers. The operator only counts in code context -- detected
    at an unquoted position on a line whose walk reaches it; quote
    parity carries across physical lines (the sandbox floor's model).
    The delimiter line itself is the body's last data line. Comment
    text ends the walk at an unquoted word-start '#' (#1284): an
    apostrophe in comment prose (`the helper's`) opened the single-
    quote state, the parity leaked across lines and the NEXT heredoc
    operator on a later line went undetected -- its body stayed
    visible as code (shell-warn.sh:78's dry-text rm, a live false
    member for the rm census)."""
    out = []
    hd_delim = None
    hd_dash = False
    indq = insq = False
    for line in text.split('\n'):
        if hd_delim is not None:
            probe = line.lstrip(' \t') if hd_dash else line
            if probe == hd_delim:
                hd_delim = None
            out.append('')
            continue
        j, n = 0, len(line)
        while j < n:
            ch = line[j]
            if insq:
                if ch == "'":
                    insq = False
                j += 1
            elif indq:
                if ch == '\\':
                    j += 2
                    continue
                if ch == '"':
                    indq = False
                j += 1
            else:
                if ch == '\\':
                    j += 2
                    continue
                if ch in '\'"':
                    if ch == "'":
                        insq = True
                    else:
                        indq = True
                    j += 1
                    continue
                if ch == '#' and (j == 0 or line[j - 1] in ' \t'):
                    break   # comment: rest of the line is not code
                m = RE_HEREDOC_OP.match(line, j)
                if m:
                    hd_delim = m.group(2)
                    hd_dash = line[j:j + 3] == '<<-'
                    break
                j += 1
        out.append(line)
    return '\n'.join(out)


def leg_head(toks):
    """First non-! token of a leg (negation is a modifier, not a head)."""
    for t in toks:
        if t == '!':
            continue
        return t
    return None


def statement_member(stmt, family):
    """The leg walk: the member statement text, or None."""
    toks = tokenize(stmt)
    if toks is None:
        return None
    legs, cur = [], []
    for t in toks:
        if t in SEPS:
            legs.append((cur, t))
            cur = []
        else:
            cur.append(t)
    legs.append((cur, None))
    for i, (leg, sep) in enumerate(legs):
        if not leg or leg_head(leg) not in family or sep != '&&':
            continue
        if i + 1 >= len(legs):
            continue
        if leg_head(legs[i + 1][0]) in family:
            continue
        return stmt
    return None


def scan_file(path, family):
    """Yield (start-line, statement prefix) member rows for one file."""
    with open(path, encoding='utf-8', errors='replace') as fh:
        text = fh.read()
    for start, stmt in join_statements(strip_heredoc_bodies(text)):
        member = statement_member(stmt, family)
        if member:
            yield start, member[:160]


def main(argv):
    args = argv[1:]
    if not args:
        sys.stderr.write('leg_census.py: no files given\n')
        return 1
    rows = 0
    files = 0
    for path in args:
        try:
            found = list(scan_file(path, DEFAULT_FAMILY))
        except OSError as exc:
            sys.stderr.write('leg_census: unreadable %s (%s)\n' % (path, exc))
            return 2
        files += 1
        for start, prefix in found:
            rows += 1
            sys.stdout.write('MEMBER\t%s:%d\t%s\n' % (path, start, prefix))
    sys.stderr.write('leg_census: %d blind leg(s) over %d file(s)\n'
                     % (rows, files))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
