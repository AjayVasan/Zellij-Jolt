# shellcheck shell=bash
# zellij-jolt shell setup, sourced from ~/.zshrc or ~/.bashrc (the installer
# adds the line). Puts the install dir on PATH and, inside Zellij only, runs
# AI agents through agent-zellij so their panes come back with the same
# conversation and name after a restart. No flags are added, your own aliases
# such as alias claude='claude --model opus' keep working, and
# `command claude` skips it. JOLT_AGENTS=off turns the agent part off.
_jolt_bin="${XDG_BIN_HOME:-$HOME/.local/bin}"
case ":$PATH:" in
    *":$_jolt_bin:"*) ;;
    *) export PATH="$_jolt_bin:$PATH" ;;
esac
if [ -n "${ZELLIJ:-}" ] && [ "${JOLT_AGENTS:-on}" != off ]; then
    for _jolt_a in claude omp opencode codex gemini pi grok; do
        [ -x "$_jolt_bin/$_jolt_a-zellij" ] || continue
        command -v "$_jolt_a" >/dev/null 2>&1 || continue
        # Never replace a function of yours. (`function NAME` rather than
        # NAME(), which would trip over an alias of the same name.)
        typeset -f "$_jolt_a" >/dev/null 2>&1 && continue
        eval "function $_jolt_a { \"$_jolt_bin/$_jolt_a-zellij\" \"\$@\"; }"
    done
fi
unset _jolt_bin _jolt_a
