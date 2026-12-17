# shellcheck shell=sh
# opencode permissions kit -- render-agent-config.sh
#
# Shared opencode.jsonc template render — ONE implementation for
# install.sh (_oc_install_agent_config) and config.sh (git_config_apply):
# the SECURE_GIT sed pair existed verbatim in both.
#
# The template carries the .git/config deny rules as commented
# `//SECURE_GIT:` lines; "on" uncomments them (the soft deny is active),
# "off" drops them. The render is deliberately OFFLINE (0.0.39h F8):
# the FINAL content is produced here on a scratch file and deployed by
# the caller with ONE staged_write — no privileged second write on the
# agent-owned destination.
#
# POSIX sh, SOURCED by install.sh and config.sh (checkout copy first,
# deployed LIBDIR fallback — same rules as staged-write.sh). Never
# executed directly. Deployed to
# /usr/local/lib/opencode-permissions-kit/sh/render-agent-config.sh.

# agent_config_render <template> <outfile> <on|off>
# Renders the template into <outfile>. Returns 1 loud on an unknown
# mode or a failing sed; never touches the destination (that is the
# caller's staged_write).
agent_config_render() {
    _acr_template="$1"
    _acr_out="$2"
    _acr_mode="$3"
    # Display twin (#1076 pr 3, the ledger's mode-gate row): the `*)`
    # refusal renders the argv mode that FAILED the case whitelist —
    # argv-class operand, C0+DEL printf-side (echo would re-materialize
    # text-spelled escapes in a backslash-bearing mode, #1083 a A1).
    # Vacuous-today: shipped callers pass on/off only. Raw $_acr_mode
    # stays the case gate's operand.
    _acr_mode_show="$(printf '%s' "$_acr_mode" | tr -d '\000-\037\177')"
    # Display twin (#1075 Tier A pr 2): the refusal rows below render the
    # SCRIPT_DIR-derived template path — the operator chooses the invocation
    # location. Path-shaped value: the A4 charset strip (pr-01066 a A4); it
    # masks backslash, so the echo rows stay byte-safe. Raw $_acr_template
    # stays the sed operand.
    _acr_template_show="$(printf '%s' "$_acr_template" | tr -c 'A-Za-z0-9_./-' '?')"
    case "$_acr_mode" in
        on)
            if ! sed 's|//SECURE_GIT: ||' "$_acr_template" >"$_acr_out"; then
                echo "error: cannot render agent config (on) from $_acr_template_show" >&2
                return 1
            fi
            ;;
        off)
            if ! sed '/\/\/SECURE_GIT:/d' "$_acr_template" >"$_acr_out"; then
                echo "error: cannot render agent config (off) from $_acr_template_show" >&2
                return 1
            fi
            ;;
        *)
            printf '%s\n' "error: agent_config_render: mode must be on|off (got: '$_acr_mode_show')" >&2
            return 1
            ;;
    esac
    return 0
}
