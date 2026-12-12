#!/usr/bin/env python3
"""
opencode permissions kit -- cli.json plugin registration (opencode 2.x)

Manages the kit's LEGACY TUI plugin entries in ~/.config/opencode/cli.json:
opencode 2.x moved terminal-client config from layered tui.json(c) files
to one global cli.json, and the kit once registered the kit-mode-2x.tsx
port as a `plugins` entry there. 2.x registration is the plugins/<name>/
directory symlink today (sh/tui-plugin.sh) and cli.json file-path
entries are skipped by opencode's reconciliation — the shipped role of
this tool is UNREGISTER-only cleanup of inert legacy entries, on both
majors (#568 a P1); its `register` mode has no shipped caller.
cli.json is user-owned state (the TUI persists preferences there), so this
is strictly ADDITIVE: only entries whose package path points into the
kit's LIBDIR/tui directory are ever added, rewritten, or removed — every
other key and entry survives the round-trip (keys, values and key order
are preserved; the document is re-serialized at indent 2, so byte-level
formatting of untouched entries may change).

Usage:
  tui-register.py <cli.json> register <plugin-path> [--drop <path>]...
  tui-register.py <cli.json> unregister <plugin-path> [--drop <path>]...

`register` appends {"package": <plugin-path>} unless an entry with that
package already exists. `--drop` additionally removes entries for a
legacy path (used to clean the auto-migrated v1 kit-mode.tsx entry that
2.x carried over from tui.json). `unregister` removes the entry again.
Missing files are created on register (with a minimal {"plugins": []}),
left alone on unregister. Idempotent: unchanged content is not rewritten.
Exit 0 on success or no-op, 1 on usage/IO/parse errors (to stderr).
"""
import importlib.util
import json
import os
import re
import stat
import sys
import tempfile
import time

# Never drop __pycache__ beside the kit's scripts when importing the
# parser (happened on first use; the files tree must stay clean).
sys.dont_write_bytecode = True

# Comment-tolerant load (cli.json should be plain JSON, but the kit's own
# configs are JSONC — tolerate the same here). The parser lives beside
# this file; its dash-named module needs a spec-based import.
_PARSER_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "jsonc-parser.py")
if os.path.exists(_PARSER_PATH):
    _spec = importlib.util.spec_from_file_location("opk_jsonc_parser", _PARSER_PATH)
    _parser = importlib.util.module_from_spec(_spec)
    try:
        _spec.loader.exec_module(_parser)
        _strip = _parser.strip_jsonc_comments
    except Exception:
        _strip = None
else:
    _strip = None


def load(path):
    # encoding pinned to UTF-8 (#485 F23, same class as jsonc-parser's
    # read_config): the platform default is locale-dependent, and a
    # 7-bit-locale host used to fail register/unregister with rc 1
    # whenever cli.json carried non-ASCII (an entry with a non-ASCII
    # path). utf-8-SIG, like the parser's read paths since #661 P2: a
    # leading BOM (Windows-edited cli.json) survives plain utf-8 and
    # used to die at json.loads — here a loud refusal, but an
    # unnecessary one; the BOM is formatting and drops on the next
    # rewrite (the docstring's byte-formatting caveat covers it). The
    # write path pins its codec too now (#513 A4, the fdopen site
    # below) — latent belt: json.dump's default ensure_ascii=True keeps
    # the temp file pure ASCII today.
    with open(path, "r", encoding="utf-8-sig") as f:
        raw = f.read()
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        if _strip is None:
            raise
        return json.loads(_strip(raw))


def entry_package(entry):
    """The package specifier of a plugins entry (string or object form)."""
    if isinstance(entry, str):
        return entry
    if isinstance(entry, dict) and isinstance(entry.get("package"), str):
        return entry["package"]
    return None


# A temp older than this is dead (register/unregister writes finish in
# milliseconds; a live temp from a concurrent kit run is younger).
MAX_TEMP_AGE = 3600


def sweep_stale_temps(path):
    """Opportunistic sweep of temps orphaned by a SIGKILL mid-rewrite
    (issue #825 W5): the atomic write's except-cleanup cannot run on
    SIGKILL, and `cli.json.opk.*` garbage used to accumulate in the
    agent's config dir (cli.json itself stays atomic — this only cleans
    the leftovers). Age-guarded so a fresh temp of a concurrent kit run
    is never swept; regular files only, per-file failures silent — the
    sweep is opportunistic, never a reason to fail the command.

    Swept names carry an mktemp-SHAPED suffix (#866 a C3): prefix + 6-12
    chars from mktemp's random alphabet (a-z0-9_). A manual user backup
    in this directory (cli.json.opk.bak, .old, .orig — short or
    foreign-charset suffixes) does not match and is never touched. The
    range brackets CPython's current 8-char random suffix so a future
    length change fails soft (the sweep skips, the unit pins redden);
    the accepted residual is a human suffix of 6-12 mktemp-alphabet
    characters — a name inside the tool's own namespace shape."""
    directory = os.path.dirname(path) or "."
    prefix = os.path.basename(path) + ".opk."
    try:
        names = os.listdir(directory)
    except OSError:
        return
    now = time.time()
    for name in names:
        if not name.startswith(prefix):
            continue
        if not re.fullmatch(r"[a-z0-9_]{6,12}", name[len(prefix):]):
            continue
        candidate = os.path.join(directory, name)
        try:
            st = os.lstat(candidate)
        except OSError:
            continue
        if not stat.S_ISREG(st.st_mode) or now - st.st_mtime < MAX_TEMP_AGE:
            continue
        try:
            os.unlink(candidate)
        except OSError:
            pass


def main(argv):
    args = argv[1:]
    drops = []
    while "--drop" in args:
        i = args.index("--drop")
        if i + 1 >= len(args):
            print("tui-register: --drop requires a path", file=sys.stderr)
            return 1
        drops.append(args[i + 1])
        del args[i : i + 2]
    if len(args) != 3 or args[1] not in ("register", "unregister"):
        print(f"Usage: {argv[0]} <cli.json> register|unregister <plugin-path> [--drop <path>]...", file=sys.stderr)
        return 1
    path, mode, plugin = args

    # Sweep temps a SIGKILL mid-rewrite orphaned (issue #825 W5), at
    # entry — before the changed/no-op early return below, so a no-op
    # run still cleans up.
    sweep_stale_temps(path)

    data = {}
    # No cross-process lock around this read-modify-write (issue #661 P4,
    # deliberate): cli.json's real concurrent writer is the live 2.x TUI
    # persisting user preferences, and it takes no advisory lock (external
    # premise, unverifiable in-repo — hedged like the #661 P11 note) —
    # flock here could only order kit-vs-kit runs (install/update/
    # uninstall run sequentially and interactively; no shipped caller
    # invokes register today, so unregister is the only writer the kit
    # itself runs), never kit-vs-TUI, and locking the replaced inode
    # would not even exclude a second kit process after os.replace. A
    # lost update is accepted either way; what the write path below
    # guarantees instead is ATOMICITY (mkstemp + fsync + os.replace — no
    # torn cli.json, the corruption class that matters for user-owned
    # state).
    if os.path.exists(path):
        try:
            data = load(path)
        # RecursionError since #661 P3: a deeply nested cli.json used to
        # escape as a raw traceback — it is a RuntimeError, not a
        # ValueError. load()'s own arm stays JSONDecodeError-only (it
        # RETRIES with the comment stripper; retrying a recursion overflow
        # is pointless), so this arm is where both json.loads calls land.
        except (OSError, ValueError, RecursionError) as e:
            print(f"tui-register: cannot parse {path}: {e}", file=sys.stderr)
            return 1
    if not isinstance(data, dict):
        print(f"tui-register: {path} is not a JSON object, refusing to touch it", file=sys.stderr)
        return 1

    plugins = data.get("plugins")
    if plugins is None:
        plugins = []
    if not isinstance(plugins, list):
        print(f"tui-register: {path} has a non-list plugins key, refusing to touch it", file=sys.stderr)
        return 1

    ours = {"package": plugin}
    changed = False
    if mode == "register":
        if not any(entry_package(e) == plugin for e in plugins):
            plugins.append(ours)
            changed = True
    else:
        keep = [e for e in plugins if entry_package(e) != plugin]
        if len(keep) != len(plugins):
            plugins = keep
            changed = True
    for legacy in drops:
        keep = [e for e in plugins if entry_package(e) != legacy]
        if len(keep) != len(plugins):
            plugins = keep
            changed = True

    if not changed:
        return 0
    if plugins:
        data["plugins"] = plugins
    else:
        data.pop("plugins", None)
    try:
        # Atomic rewrite (0.0.39e C16): writing in place truncates first —
        # a crash mid-write would corrupt user state this tool promises to
        # preserve. mkstemp (O_EXCL, random name), NOT a fixed suffix: this
        # runs as ROOT against the agent-owned ~/.config/opencode — a
        # predictable temp name is a planted-symlink primitive (wave-f
        # review). A SIGKILL between mkstemp and os.replace orphans the
        # temp (this except-cleanup cannot run on SIGKILL); the entry-time
        # sweep_stale_temps() cleans those up. 0.0.39g hardening, all on the same write path:
        #   S3 — fchmod/fchown act on the mkstemp FD, never the temp PATH:
        #        the agent can watch the temp name (inotify) and swap it
        #        for a symlink before a path-based chown — an arbitrary
        #        chown/chmod as root. The fd cannot be swapped.
        #   C2 — lstat, not stat: a symlinked cli.json is user structure
        #        (dotfile setups). stat would restore the TARGET's
        #        owner/mode and os.replace would silently destroy the
        #        link — refuse instead.
        #   S4 — first-run creation is owned by the config DIRECTORY's
        #        owner (the agent) with 0644: a root-owned cli.json used
        #        to be undeletable state in the agent's home — the TUI
        #        could never persist its preferences.
        #   C6 — flush + fsync before replace: the rename can be ordered
        #        before the data, and a crash would leave a zero-length
        #        cli.json.
        try:
            _st = os.lstat(path)
        except FileNotFoundError:
            _st = None
        if _st is not None and stat.S_ISLNK(_st.st_mode):
            print(f"tui-register: {path} is a symlink — refusing to replace it (manage the plugin entry in the link target instead)", file=sys.stderr)
            return 1
        fd, tmp = tempfile.mkstemp(
            dir=os.path.dirname(path) or ".",
            prefix=os.path.basename(path) + ".opk.",
        )
        try:
            # #513 A4: pin the temp-write codec — os.fdopen must not ride
            # the locale codec. Latent belt today (json.dump's
            # ensure_ascii=True keeps the file ASCII, matching the
            # read-side pin at the top of this file); activates only if
            # a future ensure_ascii=False wants human-readable output.
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(data, f, indent=2)
                f.write("\n")
                f.flush()
                os.fsync(f.fileno())
                if _st is not None:
                    os.fchmod(f.fileno(), stat.S_IMODE(_st.st_mode))
                    try:
                        os.fchown(f.fileno(), _st.st_uid, _st.st_gid)
                    except OSError:
                        pass  # unprivileged caller keeping its own ownership
                else:
                    os.fchmod(f.fileno(), 0o644)
                    _dir = os.stat(os.path.dirname(path) or ".")
                    try:
                        os.fchown(f.fileno(), _dir.st_uid, _dir.st_gid)
                    except OSError:
                        pass  # unprivileged caller keeping its own ownership
            # C2 window close (issue #995 W5): the gate above is a
            # single instant check — a cli.json swapped to a symlink
            # anywhere in the write block below it would be silently
            # DESTROYED by os.replace (rename removes the link inode;
            # the pointed file survives) — exactly the outcome C2
            # refuses. Re-lstat immediately before the replace (the
            # shell walkers' exec-time re-walk idiom) and refuse a
            # late swap like the gate; the residual window shrinks to
            # the lstat→replace instant. FileNotFoundError passes: a
            # mid-window removal is a first-run shape (the S4
            # ownership path already covers absent).
            try:
                _late = os.lstat(path)
            except FileNotFoundError:
                _late = None
            if _late is not None and stat.S_ISLNK(_late.st_mode):
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                print(
                    f"tui-register: {path} turned into a symlink mid-write"
                    " — refusing to replace it"
                    " (manage the plugin entry in the link target instead)",
                    file=sys.stderr,
                )
                return 1
            os.replace(tmp, path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError as e:
        print(f"tui-register: cannot write {path}: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
