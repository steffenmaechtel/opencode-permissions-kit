#!/usr/bin/env python3
# render_census.py -- the render-row counting core for the render-row
# ratchet (tests/unit/test-render-ratchet.sh, issue #1098).
#
# The five classifier regexes and the row preprocessing (full-comment
# skip, backslash-continuation join) are byte-verbatim from
# internal/records/render-output-convergence.md section 7 (the
# 2026-12-14 census core). The ONE refinement over section 7's letter,
# documented record-side in section 8: the printf leg counts a row only
# when the double-quoted FORMAT string (the first quoted string after
# the printf token, allowing -v <name> and -- before it) carries a `$`.
# Section 7's DQ test matches `$` in any double-quoted string on the
# row -- the census upper bound that includes the campaign's clean fix
# shape (`printf '%s\n' "text $value"`, values as arguments): counting
# argument interpolation would red the very conversion the ratchet
# exists to promote (issue #1098 acceptance b). The log and ui classes
# are classified in section 7's order but emit no rows: the ratchet's
# counted set is echo + printf-format (the issue's scope decision --
# log rows are guarded at the renderer since #1076 pr 1, and the ui
# population's clean form still interpolates, so a count cannot
# discriminate raw from twin'd).
#
# Output: one row per scope file with a nonzero count,
# "<relpath> <echo-count> <printf-fmt-count>", paths in byte sort.
# An unreadable scope file dies loud: name on stderr, rc 1, and the
# caller aborts before any move (the #818 a T1 discipline -- a partial
# census must never become a baseline).
#
# Usage: render_census.py <tree-root>   (walks <root>/files)
# The file reads are byte-based (utf-8 with replacement) so a C-locale
# python3 host cannot crash on the em-dashes the shipped rows carry.
# The preprocessing implements the section-7 prose (comment skip,
# continuation join); the regexes above are the byte-verbatim part.

import re
import sys
import pathlib

DQ = re.compile(r'"(?:[^"\\]|\\.)*\$')
ECHO = re.compile(r'(^|[\s;|&(=])echo(\s+|$)')
LOGC = re.compile(r'(^|[\s;|&(=])log\s')
UI = re.compile(r'\b(ui_(?:info|success|warn|error|detail|'
                r'section|banner|have|add|atten|miss|kv|kv_warn|'
                r'kv_ok|kv_bad|plan|ask|confirm|menu)|die|say|'
                r'confirm)\s')
PRINT = re.compile(r'(^|[\s;|&(=])printf(\s+|$)')

# The section-8 refinement: the format string is the first quoted
# string after the printf token (allowing -v <name> / -- before it);
# only a DOUBLE-QUOTED format carrying a `$` counts. A single-quoted
# format never interpolates, and `$` in later arguments is the clean
# form (values as arguments) -- out of the ratchet's counted set.
FMT_DQ = re.compile(r'(^|[\s;|&(=])printf\s+(?:(?:--|-v\s+\S+)\s+)*"(?:[^"\\]|\\.)*\$')


def scope_files(root):
    """Section 7 scope: all .sh under files/ plus the extensionless
    bin/ and git-heal scripts, walked RECURSIVELY -- git-heal/hooks/
    carries five shipped hook scripts the top-level walk missed
    (round a Q2, pr-01293). Missing subtrees are simply empty -- the
    caller's empty-scope guard is the loud channel."""
    found = []
    fdir = root / "files"
    if fdir.is_dir():
        found += [p for p in fdir.rglob("*.sh") if p.is_file()]
    for sub in ("files/opencode-permissions-kit-lib/bin",
                "files/opencode-permissions-kit-lib/git-heal"):
        sdir = root / sub
        if sdir.is_dir():
            found += [p for p in sdir.rglob("*") if p.is_file()]
    return sorted(set(found))


def rows_of(path):
    """Section 7 preprocessing: full-comment lines skipped (after the
    leading-whitespace strip), backslash-continuations joined."""
    rows = []
    buf = ""
    data = path.read_bytes().decode("utf-8", "replace")
    for line in data.splitlines():
        stripped = line.strip()
        if buf:
            buf += stripped
        else:
            if stripped.startswith("#"):
                continue
            buf = stripped
        if buf.endswith("\\"):
            buf = buf[:-1]
            continue
        rows.append(buf)
        buf = ""
    if buf:
        rows.append(buf)
    return rows


def main():
    if len(sys.argv) != 2:
        print("render_census: exactly one tree-root argument required",
              file=sys.stderr)
        return 2
    root = pathlib.Path(sys.argv[1])
    for f in scope_files(root):
        try:
            rows = rows_of(f)
        except OSError as exc:
            print(f"render_census: unreadable scope file: {f}: {exc}",
                  file=sys.stderr)
            return 1
        echo_n = 0
        fmt_n = 0
        for row in rows:
            if not DQ.search(row):
                continue
            if ECHO.search(row):
                echo_n += 1
            elif LOGC.search(row):
                pass  # out of scope: log() scrubs at the renderer (#1076 pr 1)
            elif UI.search(row):
                pass  # out of scope: clean form still interpolates (issue #1098)
            elif PRINT.search(row) and FMT_DQ.search(row):
                fmt_n += 1
        if echo_n or fmt_n:
            print(f"{f.relative_to(root)} {echo_n} {fmt_n}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
