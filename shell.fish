# zellij-jolt shell setup, sourced from config.fish (the installer adds the
# line). See shell.sh for what it does. JOLT_AGENTS=off skips the agent part.
set -l jolt_bin $HOME/.local/bin
set -q XDG_BIN_HOME; and set jolt_bin $XDG_BIN_HOME
contains -- $jolt_bin $PATH; or set -gx PATH $jolt_bin $PATH
if set -q ZELLIJ; and test "$JOLT_AGENTS" != off
    for a in claude omp opencode codex gemini pi grok
        test -x $jolt_bin/$a-zellij; and type -q $a; and not functions -q $a; or continue
        function $a --inherit-variable jolt_bin --inherit-variable a
            $jolt_bin/$a-zellij $argv
        end
    end
end
