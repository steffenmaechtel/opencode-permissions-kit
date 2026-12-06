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

warn_path=""
SHADOW="${HOME}/.opencode/bin/opencode"
if [ -e "$SHADOW" ]; then
    if [ -L "$SHADOW" ]; then
        target=$(readlink -f "$SHADOW" 2>/dev/null || echo "$SHADOW")
        [ "$target" = "$KIT_WRAPPER" ] || [ "$target" = "$KIT_BIN" ] || warn_path="$SHADOW"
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
            # and stays quiet, as before.
            [ "$resolved" = "$KIT_BIN" ] || [ "$resolved" = "$KIT_WRAPPER" ] ||
                [ "$resolved_real" = "$KIT_BIN" ] || [ "$resolved_real" = "$KIT_WRAPPER" ] || warn_path="$resolved"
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
