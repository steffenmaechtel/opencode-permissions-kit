#!/usr/bin/env python3
"""
opencode permissions kit — JSONC Pattern Extractor

Parses opencode.json[c] and extracts deny patterns from permission.read and
permission.edit sections plus the 2.x top-level `permissions` rule array
(the normalized {action, resource, effect} records; used by status.sh's
report-only leak scan; a whole-section "*" deny is deliberately excluded —
it would match every path in the scan), or reports which container tools
(docker/ddev) a config explicitly enables via
permission.bash (used by the wrapper's container opt-in). Both modes accept
"-" to read JSON from stdin instead of a file — the wrapper pipes
`opencode debug config` output there (the session's final merged config,
global + project; issue #81).

Output: one entry per line to stdout.
Usage:
  python3 jsonc-parser.py /path/to/opencode.json[c]          # deny patterns
  python3 jsonc-parser.py --tools /path/to/opencode.json[c]  # enabled container tools
  (either mode: "-" as the path reads JSON from stdin)
"""
import fnmatch
import json
import sys

# Output side of the same locale pin (#485 F22): deny patterns are paths
# and can carry non-ASCII, and under a 7-bit locale stdout (strict error
# handler) would become the choke point the reads just stopped being —
# printing a non-ASCII pattern used to die with UnicodeEncodeError.
# stderr needs no pin: its default error handler (backslashreplace)
# never raises. The hasattr guard keeps embedded imports (tui-register's
# spec loader) safe when stdout is not a reconfigurable stream.
if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8')

# Candidate commands used to detect a broad docker/ddev allow in the project's
# own permission.bash. Invocations ("docker ps", "ddev start") mirror real
# usage; bare names ("docker", "ddev") only count via an exact pattern like
# "docker": "allow" (last match wins). "docker-compose" (legacy binary) counts
# as docker; "docker compose" and "sudo docker" do not.
TOOL_BARE = {
    "docker": ("docker", "docker-compose"),
    "ddev": ("ddev",),
}
TOOL_COMMANDS = {
    "docker": ("docker ps", "docker-compose --version"),
    "ddev": ("ddev start",),
}

def _last_match(command, rules):
    """Last rule whose glob matches command (opencode semantics)."""
    match = None
    for pattern, act in rules:
        if fnmatch.fnmatch(command, pattern):
            match = (pattern, act)
    return match

def strip_jsonc_comments(text):
    """Normalize JSONC to plain JSON: remove // and /* */ comments and
    trailing commas, ignoring markers inside double-quoted strings (e.g.
    URLs like "https://opencode.ai/..."). Trailing commas (",}") are legal
    JSONC — editors and users rely on them — but strict json.loads rejects
    them, so a comma whose next non-whitespace character closes the object
    or array is dropped. An UNTERMINATED block comment (a trailing "/*"
    truncated at EOF) raises json.JSONDecodeError instead of being
    silently dropped: every other truncation shape fails loud, and a
    silently accepted prefix would report a truncated config's deny
    patterns as if complete (#661 P7)."""
    out = []
    i = 0
    n = len(text)
    in_string = False
    while i < n:
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == '\\' and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == '/' and i + 1 < n and text[i + 1] == '/':
            while i < n and text[i] != '\n':
                i += 1
            continue
        if ch == '/' and i + 1 < n and text[i + 1] == '*':
            i += 2
            while i + 1 < n and not (text[i] == '*' and text[i + 1] == '/'):
                i += 1
            if i + 1 >= n:
                # Unterminated /* ... EOF (#661 P7). Raised as
                # json.JSONDecodeError deliberately — a plain ValueError
                # would escape load_config's except arms below as a raw
                # traceback (they catch the ValueError SUBclasses only).
                # The twin peek loop in the trailing-comma arm needs no
                # own guard: this main loop visits every non-string
                # character, so the unterminated comment raises here.
                raise json.JSONDecodeError("unterminated block comment", text, i)
            i += 2
            continue
        if ch == ',':
            # Trailing comma: peek past whitespace AND comments for the
            # closing bracket; drop the comma if one follows.
            j = i + 1
            while j < n:
                if text[j] in ' \t\r\n':
                    j += 1
                elif text[j] == '/' and j + 1 < n and text[j + 1] == '/':
                    while j < n and text[j] != '\n':
                        j += 1
                elif text[j] == '/' and j + 1 < n and text[j + 1] == '*':
                    j += 2
                    while j + 1 < n and not (text[j] == '*' and text[j + 1] == '/'):
                        j += 1
                    j += 2
                else:
                    break
            if j < n and text[j] in '}]':
                i += 1
                continue
        out.append(ch)
        i += 1
    return ''.join(out)


def read_config(config_path):
    """Read the raw config text. "-" means stdin, so callers can pipe in
    `opencode debug config` output — plain JSON whose object key order
    (json.loads preserves insertion order) carries the merged global +
    project rule order that last-match-wins evaluation needs.

    Both paths decode UTF-8 EXPLICITLY (#485 F22): the platform default
    is locale-dependent, and on a 7-bit-locale host (PYTHONUTF8=0 and
    PYTHONCOERCECLOCALE=0, or an exotic non-C locale) any non-ASCII
    config used to raise UnicodeDecodeError here — which escaped
    load_config's except arms as a raw traceback. doctor-core.sh's
    embedded python already pinned encoding="utf-8"; this matches it.
    The codec is utf-8-SIG, not plain utf-8 (#661 P2): a leading U+FEFF
    (Windows editors write one — the kit's WSL audience) survives plain
    utf-8 decoding AND comment stripping, so json.loads used to die on
    a byte-perfect-looking config. utf-8-sig strips the BOM when present
    and decodes identically when absent — both read paths, the stdin
    pipe included."""
    if config_path == '-':
        return sys.stdin.buffer.read().decode('utf-8-sig')
    with open(config_path, 'r', encoding='utf-8-sig') as f:
        return f.read()


def load_config(config_path):
    """Read, comment-strip and parse the config document. Shared by every
    extract_* entry point (they used to carry identical copies of this
    try/except — the kind of twin that diverges silently); exits with a
    diagnostic on unreadable files and invalid JSON (a missing/unreadable
    config used to surface as a raw OSError traceback while parse errors
    got the polished message — 0.0.39g Q4) and on undecodable bytes —
    UnicodeDecodeError is a ValueError sibling of JSONDecodeError that
    used to escape these arms (#485 F22). RecursionError rides the
    JSONDecodeError arm (#661 P3): a deeply nested document used to
    escape as a raw traceback (RecursionError is a RuntimeError, not a
    ValueError — no other arm here catches it)."""
    try:
        return json.loads(strip_jsonc_comments(read_config(config_path)))
    except OSError as e:
        print(f"Error reading {config_path}: {e}", file=sys.stderr)
        sys.exit(1)
    except UnicodeDecodeError as e:
        print(f"Error decoding {config_path} as UTF-8: {e}", file=sys.stderr)
        sys.exit(1)
    except (json.JSONDecodeError, RecursionError) as e:
        print(f"Error parsing {config_path}: {e}", file=sys.stderr)
        sys.exit(1)


def extract_patterns(config_path):
    config = load_config(config_path)

    # A non-dict top level (list/number/string: hand-mangled or truncated
    # deploy) carries no permission map (0.0.44a V8, the F13 class's
    # uncovered shape): exit non-zero so the status.sh caller can say
    # "unscannable" instead of swallowing the crash into a green
    # "no matches" over the most interesting configs.
    if not isinstance(config, dict):
        print('error: top-level config is not an object', file=sys.stderr)
        sys.exit(1)

    patterns = set()
    permission = config.get('permission', {})

    # String shorthand ("permission": "deny"/"allow") is valid opencode
    # config — extract_tools handles the same shape (0.0.43a F13). A
    # whole-config string carries no per-tool pattern map, so there are
    # no concrete deny patterns to report; crashing here made callers
    # swallow the exit and print a false "no matches".
    if isinstance(permission, dict):
        for tool in ('read', 'edit'):
            rules = permission.get(tool, {})
            # Per-tool STRING shorthands ("read": "deny") fail the dict
            # isinstance below and yield zero patterns — the status scan
            # then prints its green "no matches" row. Deliberate (#661
            # P12, disclosed): a blanket deny has no concrete paths to
            # enumerate, same family as the whole-section "*" exclusion
            # in the module docstring — a wording gap, not a missed scan.
            if isinstance(rules, dict):
                for pattern, act in rules.items():
                    if act == 'deny' and pattern != '*':
                        patterns.add(pattern)

    # 2.x-shape project FILES: a top-level "permissions" rule array (the
    # records `opencode debug config` normalizes to; the extract_tools
    # file fallback has read it since 0.0.38 C14). Deny records for the
    # read/edit actions — and blanket-action "*" denies on a concrete
    # resource — carry resource globs the leak scan can sweep; skipping
    # them rendered 0 patterns as a green "no matches" over exactly the
    # configs that deny the most (issue #825 W4). The blanket-resource
    # "*" stays excluded like the v1 "*" key above, and non-deny
    # effects / shell actions are not path patterns.
    permissions = config.get('permissions')
    if isinstance(permissions, list):
        for rule in permissions:
            if not isinstance(rule, dict):
                continue
            if rule.get('action') not in ('read', 'edit', '*'):
                continue
            resource = rule.get('resource')
            if isinstance(resource, str) and rule.get('effect') == 'deny' and resource != '*':
                patterns.add(resource)

    for p in sorted(patterns):
        print(p)


def _debug_entry_rules(config):
    """Extract ordered (pattern, action) rules from `opencode debug config`
    output (opencode 2.x, issue #80): a LIST of entries, lowest priority
    first. Documents carry the normalized `permissions` rule array where the
    v1 permission.bash map was migrated to {action, resource, effect} records
    (action "bash" became "shell"; the config files themselves may still use
    the v1 shape — opencode normalizes on load). Rules from later documents
    win (appended last), matching the session's last-match-wins evaluation."""
    rules = []
    if not isinstance(config, list):
        return rules
    for entry in config:
        if not isinstance(entry, dict) or entry.get('type') != 'document':
            continue
        info = entry.get('info')
        if not isinstance(info, dict):
            continue
        # `permissions` may exist as JSON null — .get's default only
        # applies to MISSING keys (0.0.43a F14); guard like every sibling
        # access instead of raising TypeError on iteration.
        permissions = info.get('permissions')
        if not isinstance(permissions, list):
            continue
        for rule in permissions:
            if not isinstance(rule, dict):
                continue
            if rule.get('action') not in ('shell', 'bash', '*'):
                continue
            resource = rule.get('resource')
            effect = rule.get('effect')
            if isinstance(resource, str) and isinstance(effect, str):
                rules.append((resource, effect))
    return rules


def extract_tools(config_path):
    """Report which container tools (docker, ddev) the config explicitly
    enables. Accepts a config FILE in the v1 shape (permission.bash map,
    evaluated in key order, last matching rule wins — same as opencode) or,
    when config_path is "-", the piped output of `opencode debug config`:
    the 1.x merged config object or the 2.x list of document entries, both
    evaluated with the same last-match-wins semantics. A rule only counts
    if it matches a representative docker/ddev command — subcommand-only
    allows like "ddev composer *" never match "ddev start" and therefore do
    not trigger. Top-level "permission": "allow" and "permission.bash":
    "allow" shorthands count as allowing everything. Prints one tool per
    line."""
    config = load_config(config_path)

    if isinstance(config, list):
        # List shape = `opencode debug config` Entry[] (opencode 2.x).
        # Disclosed premise arm (#661 P11): entries whose info.permissions
        # is absent or not a list yield no rules, the tool loop prints
        # nothing at rc 0 — and the exit-3 guard below is UNREACHABLE for
        # list shapes: it fires only for PIPED shapes ('-') — a piped
        # non-dict top level or a piped dict carrying neither
        # 'permission' nor 'permissions' (the arm below; file inputs
        # enter that arm too but fall through to the permissive empty
        # result — the exit itself is gated on '-') — never for the list
        # branch here. A real Entry[] without any permissions would
        # therefore read as "no container tools" and silently turn the
        # wrapper's auto-detect off for the session; the triggering
        # premise (2.x emitting permission-less documents) is
        # unverifiable in-repo.
        rules = _debug_entry_rules(config)
        whole = None
    elif not isinstance(config, dict) or (config_path == '-' and 'permission' not in config and 'permissions' not in config):
        # A piped `opencode debug config` output that is not a dict WITH
        # permission data is not a config at all — most likely an error
        # object from a failed/cold service (1.x merged output and 2.x
        # Entry[] always carry permissions). Exit 3 so the caller can fall
        # back instead of trusting "no tools" (wrapper, issue #80). Plain
        # config FILES may legitimately omit permission — they keep the
        # permissive empty result.
        if config_path == '-':
            print(f"Unrecognized debug-config shape: {config_path}", file=sys.stderr)
            sys.exit(3)
        permission = {}
        whole = None
        rules = []
    else:
        permission = config.get('permission', {})

        # Top-level shorthand: "permission": "allow" -> everything allowed.
        whole = permission if isinstance(permission, str) else None

        rules = []
        if isinstance(permission, dict):
            bash = permission.get('bash')
            if isinstance(bash, str):
                rules = [('*', bash)]
            elif isinstance(bash, dict):
                rules = [(p, a) for p, a in bash.items()]

        # 2.x-shape project FILES: a top-level "permissions" rule array
        # (the records `opencode debug config` normalizes to). The live
        # probe covers them; the file fallback must too, not silently
        # report no tools (0.0.38 C14). Appended after the v1 map so last-match-
        # wins gives the 2.x records precedence, like later documents.
        permissions = config.get('permissions')
        if isinstance(permissions, list):
            for rule in permissions:
                if not isinstance(rule, dict):
                    continue
                if rule.get('action') not in ('shell', 'bash', '*'):
                    continue
                resource = rule.get('resource')
                effect = rule.get('effect')
                if isinstance(resource, str) and isinstance(effect, str):
                    rules.append((resource, effect))

    for tool in ('docker', 'ddev'):
        granted = (whole == 'allow')
        if not granted:
            for cmd in TOOL_COMMANDS[tool]:
                match = _last_match(cmd, rules)
                if match and match[1] == 'allow':
                    granted = True
                    break
        if not granted:
            # Bare tool name as an exact pattern, e.g. "docker": "allow".
            for bare in TOOL_BARE[tool]:
                match = _last_match(bare, rules)
                if match and match[0] in TOOL_BARE[tool] and match[1] == 'allow':
                    granted = True
                    break
        if granted:
            print(tool)


if __name__ == '__main__':
    mode = 'deny'
    args = sys.argv[1:]
    if args and args[0] == '--tools':
        mode = 'tools'
        args = args[1:]
    if len(args) < 1:
        print(f"Usage: {sys.argv[0]} [--tools] <path/to/opencode.json[c]|->", file=sys.stderr)
        sys.exit(1)
    if mode == 'tools':
        extract_tools(args[0])
    else:
        extract_patterns(args[0])
