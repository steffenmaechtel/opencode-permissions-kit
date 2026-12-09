# shellcheck shell=sh
# opencode permissions kit — wrapper-bypass warning for shell startup
# Sourced at login (via /etc/profile.d/opencode-permissions-kit-umask.sh) and
# in interactive shells (via a line appended to .bashrc/.zshrc/.profile).
# Quiet when the kit wrapper is in charge; prints a warning when a self-installed
# opencode binary could shadow it in the next shell (official installer re-run,
# PATH re-add). Must stay POSIX-sh, cheap, and never exit the parent shell.
#
# Deployed to /usr/local/lib/opencode-permissions-kit/sh/shell-warn.sh.

[ -n "${HOME:-}" ] || return 0

KIT_WRAPPER="/usr/local/lib/opencode-permissions-kit/bin/opencode-as-opencode"
KIT_BIN="/usr/local/bin/opencode"

# Kit-tree membership (issue #968 W10, #1012 a A2): classification is
# by NAME — the suffix pattern accepts every tree whose tail is
# opencode-permissions-kit/bin/opencode-as-opencode, the deployed
# install and checkout copies alike (checkout-first doctrine). The
# pattern cannot verify content: a name-shaped plant classifies kit
# too — accepted deliberately, this warning is the developer-side
# signal, not a gate (#1012 b AB5: name-only, no verified property).
# The literal compares stay for the
# readlink-failure legs (an unresolvable link keeps its literal
# bytes — the pre-#935 compare for that leg) and for the
# rewrite-hermetic fixture design (#1012 a A4: the KIT_WRAPPER arm is
# kept deliberately — a resolved deployed path end-matches the suffix,
# but a literal-bytes fallback or a stand-in may not).
_opk_is_kit_wrapper() { # <path> -> rc 0 when the path IS a kit wrapper instance
    case "$1" in
        */opencode-permissions-kit/bin/opencode-as-opencode) return 0 ;;
    esac
    [ "$1" = "$KIT_WRAPPER" ] || [ "$1" = "$KIT_BIN" ]
}

warn_path=""
SHADOW="${HOME}/.opencode/bin/opencode"
if [ -e "$SHADOW" ]; then
    if [ -L "$SHADOW" ]; then
        target=$(readlink -f "$SHADOW" 2>/dev/null || echo "$SHADOW")
        _opk_is_kit_wrapper "$target" || warn_path="$SHADOW"
    else
        warn_path="$SHADOW"
    fi
fi

if [ -z "$warn_path" ]; then
    resolved=$(command -v opencode 2>/dev/null || true)
    case "$resolved" in
        /*)
            resolved_real=$(readlink -f "$resolved" 2>/dev/null || printf '%s' "$resolved")
            # Chain resolution (#935 W9 sibling sweep — the bin/opk oc_bypass_bin
            # rule): a symlink that ends at the kit wrapper is not a shadow. The
            # deployed $KIT_BIN is itself a symlink to $KIT_WRAPPER, and a user
            # convenience symlink may chain onto either — the compare runs on the
            # fully resolved path beside the literal one. A real (non-symlink)
            # PATH hit resolves to itself; a readlink failure keeps the literal
            # bytes (the pre-#935 compare for that leg). The whole compare stays
            # inside the /*) gate (#972 a B3): a non-absolute command -v result
            # (an alias/function name, a cwd-PATH bare hit) is not a PATH shadow
            # and stays quiet, as before. The membership rule is the helper's
            # (issue #968 W10): a checkout-tree wrapper instance is kit, too.
            _opk_is_kit_wrapper "$resolved" ||
                _opk_is_kit_wrapper "$resolved_real" || warn_path="$resolved"
            ;;
    esac
fi

[ -n "$warn_path" ] || return 0

cat >&2 <<EOF

  *** WARNING: opencode permissions kit — wrapper bypass ***
  'opencode' resolves to $warn_path — not the kit wrapper ($KIT_BIN).
  The real binary runs as YOUR user — not the dedicated opencode user the
  kit's wrapper enforces.
  Fix:
      rm -rf "${HOME:?}/.opencode/bin"
      sudo opk update
  New shells keep warning until this is resolved.

EOF
