<div align="center">

# ⚡ Zellij-Jolt

**Jolt into your Zellij sessions — fuzzy picker, live preview, instant attach.**

**🤖 Claude Code, Codex, OpenCode, omp, Gemini, pi and Grok panes come back with their conversation and their name.**

[![Version](https://img.shields.io/badge/version-2.1.0-73d936?style=flat-square)](https://github.com/AjayVasan/Zellij-Jolt/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-ffdd33?style=flat-square)](LICENSE)
[![Bash](https://img.shields.io/badge/bash-%E2%89%A54.2-4eaa25?style=flat-square&logo=gnubash&logoColor=white)](#requirements)
[![Zellij](https://img.shields.io/badge/zellij-%E2%89%A50.39-f97316?style=flat-square)](https://zellij.dev)
[![fzf](https://img.shields.io/badge/fzf-%E2%89%A50.38-96a6c8?style=flat-square)](https://github.com/junegunn/fzf)
[![Tests](https://img.shields.io/badge/tests-282%20passing-73d936?style=flat-square)](test/)
[![ShellCheck](https://img.shields.io/badge/shellcheck-clean-73d936?style=flat-square)](https://www.shellcheck.net)

<img src="docs/assets/demo.gif" alt="Zellij-Jolt demo: browsing sessions with live preview, fuzzy filtering, key help and the project picker" width="900">

</div>

Zellij-Jolt turns your terminal into a keyboard-first launcher for [Zellij](https://zellij.dev). Open a terminal, and an `fzf` picker lists every session: pinned, active and exited. A live preview shows each session's tabs and running commands. From that one screen you can attach, create, rename, pin, delete, resurrect, or open a project or layout.

It's **plain bash** with no daemon and no plugin. It reads Zellij's own session cache and only changes a session when you press a key.

> [!TIP]
> **🤖 Running AI agents in Zellij? Their conversations survive restarts.**
>
> When Zellij restores a session after a reboot or crash, a pane that was running `claude`, `codex` or `opencode` normally starts a blank chat and loses its name. With Zellij-Jolt it reopens the **same conversation** under the **same pane name**. The installer sets it up; press Enter on the restored pane and you're back where you left off. [How it works ↓](#ai-agent-panes)
>
> <img src="docs/assets/claude-resume.gif" alt="Claude Code in a Zellij pane is told a codeword; the session is killed, resurrected from Zellij-Jolt, Enter is pressed on the restored pane, and Claude answers the codeword from the same conversation" width="900">

## Quick start

```bash
npx github:AjayVasan/Zellij-Jolt
```

It asks once, installs, and offers to fetch `zellij` and `fzf` if you don't have them. Open a new terminal and run `zellij-jolt`. This needs Node and `git`; without Node, see [Install](#install).

Then make it your terminal's shell or bind it inside Zellij. See [Setup](#setup).

## Features

| | |
|---|---|
| 🤖 **AI agent panes survive restarts** | Panes running `claude`, `codex`, `opencode`, `omp`, `gemini`, `pi` or `grok` reopen the same conversation when Zellij resurrects the session. See [AI agent panes](#ai-agent-panes). |
| 🏷️ **Pane names survive too** | The title an agent gives its conversation becomes the pane's saved name. A name you typed yourself is never replaced. |
| 🔎 **One fuzzy list** | Actions, pinned, active and exited sessions in one picker, ordered pinned → active → exited → current. Type a name that doesn't exist to create it. |
| 👁️ **Live preview** | Status, age, last used, cwd, and every tab with its panes' running commands (`▸` marks the active tab). |
| ♻️ **Resurrect** | Exited sessions stay in the list with their saved layout. Pick one to bring it back. |
| 📁 **Projects** | `ctrl-o` jumps into a git repo from `zoxide` or a scan of your project roots, with a branch and file preview. |
| 🧩 **Layouts** | `ctrl-l` starts a session from any `*.kdl` layout, including Zellij's built-ins. |
| ⌨️ **Session actions** | Delete, purge exited, rename and pin/unpin without leaving the picker. All keys are configurable. |
| 🎨 **Theme-aware** | Uses your Zellij theme's colors automatically. Respects `NO_COLOR`. |
| 🔀 **In-session switching** | Inside Zellij it uses `switch-session` instead of nesting. Bind it to `Alt s` as a floating pane. |
| 🩺 **Doctor & dry-run** | `--doctor` checks your environment. `--dry-run` prints the exact command it would run. |

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/assets/picker.png" alt="Main picker with the live preview of a pinned, active session"></td>
    <td width="50%"><img src="docs/assets/resurrect.png" alt="Preview of an exited session that can be resurrected"></td>
  </tr>
  <tr>
    <td align="center"><b>Unified picker</b>: pinned ★, active ●, exited ○, with a live preview</td>
    <td align="center"><b>Resurrect</b>: exited sessions keep their saved tabs and commands</td>
  </tr>
  <tr>
    <td><img src="docs/assets/filter.png" alt="Fuzzy filtering the session list"></td>
    <td><img src="docs/assets/help.png" alt="Key help shown in the preview pane"></td>
  </tr>
  <tr>
    <td align="center"><b>Fuzzy filter</b>: type to narrow, or press enter to create</td>
    <td align="center"><b>Built-in help</b>: press <code>?</code> for every key</td>
  </tr>
  <tr>
    <td><img src="docs/assets/project.png" alt="Project picker with git branch and file preview"></td>
    <td><img src="docs/assets/layout.png" alt="Layout picker listing custom and built-in layouts"></td>
  </tr>
  <tr>
    <td align="center"><b>Project picker</b> (<code>ctrl-o</code>): git repos with a branch preview</td>
    <td align="center"><b>New from layout</b> (<code>ctrl-l</code>): your layouts plus the built-ins</td>
  </tr>
</table>

### Legend

`★` pinned · `●` active · `○` exited (resurrect) · `◆` current session

## Requirements

- `bash` ≥ 4.2 (macOS ships 3.2 — `brew install bash`, no need to change your login shell)
- `fzf` ≥ 0.38
- `zellij` ≥ 0.39 (≥ 0.44 to switch sessions from inside Zellij)
- Optional: `zoxide` (project picker), `fd` (project picker, faster directory scan)

## Install

```bash
npx github:AjayVasan/Zellij-Jolt               # install, or upgrade
npx github:AjayVasan/Zellij-Jolt --uninstall   # remove it again
```

Without Node (needs `git`):

```bash
git clone https://github.com/AjayVasan/Zellij-Jolt && ./Zellij-Jolt/install.sh
```

The installer:

- copies the scripts to `~/.local/share/zellij-jolt/` and links the commands in `~/.local/bin/`;
- offers to install a missing `zellij` or `fzf`, with your package manager when it has both, otherwise as the official GitHub binaries, checked against their published SHA-256;
- adds one marked block to `~/.zshrc`, `~/.bashrc` or `config.fish`, which puts `~/.local/bin` on your `PATH` and turns on [AI agent panes](#ai-agent-panes);
- on GNOME, offers a keyboard shortcut.

| Option | |
|---|---|
| `--yes` | Don't ask anything; accept the defaults. Input that isn't a terminal does the same. |
| `--deps` | Also install zellij and fzf if missing, without asking |
| `--no-agents` | Don't set up conversation restore for AI agents |
| `--no-shortcut` | Don't offer the GNOME keyboard shortcut |
| `--terminal` | Show how to open Zellij-Jolt in every new terminal window |
| `--uninstall` | Remove everything the installer added |

`XDG_DATA_HOME` and `XDG_BIN_HOME` are respected. Upgrading is safe while agent panes are open.

## Setup

Pick one: make `zellij-jolt` your terminal's shell (so every new window opens the picker), or add the `--init-shell` snippet to your shell rc (so an interactive shell drops into the picker right after it starts). Either way, finish with the in-Zellij keybinding below so you can summon the picker without leaving a session.

**Alacritty** (`alacritty.toml`):
```toml
[terminal]
shell = "/home/you/.local/bin/zellij-jolt"
```

**Ghostty** (`config`):
```
command = /home/you/.local/bin/zellij-jolt
```

**Kitty** (`kitty.conf`):
```
shell /home/you/.local/bin/zellij-jolt
```

**WezTerm** (`wezterm.lua`):
```lua
config.default_prog = { "/home/you/.local/bin/zellij-jolt" }
```

**foot** (`foot.ini`):
```ini
[main]
shell=/home/you/.local/bin/zellij-jolt
```

**Shell rc alternative** — instead of replacing the terminal's shell, add a guarded auto-start line to your interactive shell's rc file:

```bash
zellij-jolt --init-shell zsh >> ~/.zshrc   # or bash / fish
```

This only fires outside Zellij/tmux, on a real tty, in an interactive shell, when `$TERM` isn't `dumb` or `vscode`, and when `JOLT_SKIP` isn't set — so it's safe to leave in your rc permanently.

**In-Zellij keybinding** — add to your Zellij `config.kdl` so `Alt s` opens the picker as a floating pane without leaving your session:

```kdl
keybinds {
    shared_except "locked" {
        bind "Alt s" { Run "zellij-jolt" { floating true; close_on_exit true; }; }
    }
}
```

## AI agent panes

Zellij saves the command of every pane and runs it again when it resurrects a session. For an AI agent that means a *new*, empty conversation. It also saves only pane names set by hand, so the title your agent gave the pane is lost.

Zellij-Jolt fixes both. Inside Zellij, the shell setup runs each agent through a small wrapper that:

- gives the pane an ID that Zellij saves with the command, and records which conversation the pane has open, also after `/new`, `/clear` or `/resume`;
- sets the conversation's title as the pane's name, so Zellij saves it. If you rename a pane yourself, your name stays.

| Agent | Command | Checked with |
|---|---|---|
| Claude Code | `claude` | 2.1.358 |
| Codex | `codex` | 0.180.0 |
| OpenCode | `opencode` | 1.19.6 and 2.4.1 |
| omp | `omp` | 18.1.14 |
| Gemini CLI | `gemini` | 0.74.1 |
| pi | `pi` | 1.11.0 |
| Grok | `grok` | 0.2.51 |

**Just type the command as always.** Your own aliases and flags keep working, and none are added. Like any restored command pane, it waits for Enter before it starts (Zellij shows `Waiting to run: … claude-zellij --pane-id …`).

Good to know:

- Installed another agent later? It is picked up in the next shell you open.
- Outside Zellij, and for one-off uses such as `claude -p`, `codex exec` or `claude mcp`, the agent runs directly.
- Panes that were open before you installed this are not tracked. Quit the agent, open a new shell and continue the conversation there, e.g. with `claude --continue`.
- Codex and OpenCode don't say which pane a conversation belongs to. With several of them in one directory, panes are told apart by their terminal title, so a conversation is only recorded once it has one.
- OpenCode needs `sqlite3` or `python3` to look up its conversations.

| Variable | |
|---|---|
| `JOLT_AGENTS=off` | Turn it off (set it before the shell setup is loaded). `command claude` skips it once. |
| `JOLT_PANE_NAMES=off` | Restore conversations, but leave pane names alone |
| `CLAUDE_ZELLIJ_BIN` | Run a specific binary; likewise `CODEX_ZELLIJ_BIN`, `OMP_ZELLIJ_BIN`, … |
| `CLAUDE_ZELLIJ_KEEP_DAYS` | Forget panes unused for this long (default 365) |

The records are small files in `~/.local/share/<agent>-zellij/`. The conversations themselves stay where the agent keeps them.

## Keys

| Key | Action | Config override |
|---|---|---|
| `enter` | open the selected session / create the typed name | — |
| `alt-enter` | create a session named after the query | `KEY_CREATE` |
| `ctrl-d` | kill / delete the selected session | `KEY_DELETE` |
| `alt-d` | delete all exited sessions | `KEY_PURGE` |
| `ctrl-r` | rename the selected session | `KEY_RENAME` |
| `ctrl-t` (`alt-t` inside Zellij) | pin / unpin the selected session | `KEY_PIN` |
| `ctrl-o` (`ctrl-e` inside Zellij) | open a project directory as a session | `KEY_PROJECT` |
| `ctrl-l` | new session from a layout | `KEY_LAYOUT` |
| `ctrl-/` | toggle the preview | `KEY_PREVIEW` |
| `?` | key help in the preview | `KEY_HELP` |
| `esc` | back / quit | — |

Inside Zellij, its default keymap takes `ctrl-o` (session mode) and `ctrl-t` (tab mode) before the picker sees them, so those two default to `ctrl-e` and `alt-t` there. A `KEY_*` you set yourself is used everywhere.

Override values must be plain fzf key names (`ctrl-d`, `alt-enter`, `ctrl-/`, `?`, `f1`, …); anything else is rejected with a warning and falls back to the default.

## Configuration

File: `${XDG_CONFIG_HOME:-~/.config}/zellij-jolt/config`, plain `KEY=VALUE` lines (`#` comments, blank lines ignored). Only the keys below are recognized — unknown keys and malformed lines are warned about and skipped. Values are taken literally (no shell expansion, no sourcing/eval), except a leading `~` or `~/` is expanded to `$HOME`.

| Key | Default | Meaning |
|---|---|---|
| `PROJECT_ROOTS` | `~/projects ~/code ~/src ~/dev` | Space-separated parent directories scanned for git repositories by the project picker (`ctrl-o`), used when `zoxide` has no candidates. If none of them exist, your home directory is scanned instead (hidden dirs and `node_modules` skipped) |
| `PROJECT_DEPTH` | `3` | Max directory depth to search under each root when `fd`/`find` is used |
| `DEFAULT_LAYOUT` | *(empty)* | Layout name applied to new sessions created via the project picker |
| `PREVIEW` | `on` | `on`/`off` — show the preview pane |
| `PREVIEW_POS` | `right` | `right`/`left`/`top`/`bottom` — preview pane position (invalid values fall back to `right`) |
| `SHOW_EXITED` | `on` | `on`/`off` — list exited sessions (pinned ones always show) |
| `THEME` | `auto` | `auto` (read from Zellij config), `none` (no color), or a specific Zellij theme name. Your own themes and Zellij's built-in ones (`dracula`, `catppuccin-mocha`, `tokyo-night`, …) both work; a built-in theme is read once from the `zellij` binary and cached in `~/.cache/zellij-jolt/themes/` |
| `CONFIRM_DELETE` | `on` | `on`/`off` — confirm before delete/kill/purge |
| `KEY_DELETE` | `ctrl-d` | Keybinding override, see Keys above |
| `KEY_PURGE` | `alt-d` | Keybinding override |
| `KEY_RENAME` | `ctrl-r` | Keybinding override |
| `KEY_PIN` | `ctrl-t` | Keybinding override |
| `KEY_PROJECT` | `ctrl-o` | Keybinding override |
| `KEY_LAYOUT` | `ctrl-l` | Keybinding override |
| `KEY_PREVIEW` | `ctrl-/` | Keybinding override |
| `KEY_HELP` | `?` | Keybinding override |
| `KEY_CREATE` | `alt-enter` | Keybinding override |

Example:

```
PROJECT_ROOTS=~/code ~/work
PROJECT_DEPTH=4
DEFAULT_LAYOUT=dev
PREVIEW_POS=bottom
SHOW_EXITED=off
THEME=none
KEY_DELETE=ctrl-x
```

## CLI reference

```
zellij-jolt                         picker (default)
zellij-jolt --list                  print picker rows (used by fzf reload)
zellij-jolt --preview KEY           render preview for a row key
zellij-jolt --action ACT KEY        keybind handler: delete|rename|pin|purge
zellij-jolt --dry-run               print final zellij command instead of exec
zellij-jolt --raise                 picker, but ask the desktop for focus first
zellij-jolt --init-shell SHELL      print guarded auto-start snippet (bash|zsh|fish)
zellij-jolt --doctor                environment diagnostics
zellij-jolt --version | --help
zellij-jolt --preview-dir DIR       (internal) project preview listing
```

`--preview`, `--list`, `--action` and `--preview-dir` are internal callbacks used by fzf (preview, reload and keybind handlers); you won't normally run them by hand. `--dry-run` runs the picker but prints the `zellij`/`exec` command it would have run instead of executing it — useful for checking what a selection will actually do. `--raise` (used by the GNOME shortcut, and combinable with `--dry-run`) rings the terminal bell once before the picker opens, so a window that a rule such as the Auto Move Windows extension put on another workspace asks for focus: GNOME shows "… is ready", or jumps straight to it with the Grand Theft Focus extension — the same thing Chrome does.

## Troubleshooting

- **A restored agent pane starts an empty conversation**: run `zellij-jolt --doctor`. It shows for each agent whether restore is on, and whether the shell setup is loaded. Only panes started after the setup are tracked.
- **`zellij-jolt: command not found`**: open a new terminal; the installer's `PATH` line only applies to new shells.
- **An exited session shows "no cached layout yet"**: Zellij 0.46 and newer need `sqlite3` or `python3` installed for this. A session that ended before Zellij first saved it has nothing to show either.
- **Preview shows errors / garbled output under zsh** — fixed in v2 (the preview callback now re-invokes the script by absolute path instead of relying on `$SHELL`, which broke under zsh in v1).
- **`bash: command not found` or version errors on macOS** — macOS ships bash 3.2. Install a newer one with `brew install bash`; you don't need to change your login shell, Zellij-Jolt will use it directly.
- **Running it from inside a Zellij session** — Zellij-Jolt detects `$ZELLIJ` and uses `zellij action switch-session` instead of starting a nested session. Selecting the session you're already in is a no-op. `switch-session` needs zellij ≥ 0.44; on older versions Zellij-Jolt says so — detach first (Ctrl-o d) and run it outside.
- **Something looks wrong with versions, theme, or paths** — run `zellij-jolt --doctor`:
  ```
  bash 5.3.20 (ok)
  fzf 0.74.5 (ok)
  zellij 0.45.1 (ok)
  cache dir /home/you/.cache/zellij/contract_version_1/session_info
  theme gruber-darker (legacy palette)
  zoxide missing
  fd missing
  config /home/you/.config/zellij-jolt/config (not found, using defaults)
  state /home/you/.local/state/zellij-jolt
  claude /home/you/.local/bin/claude (conversation restore on)
  codex /usr/bin/codex (conversation restore on)
  shell setup /home/you/.zshrc
  ```
- **Restored `claude` pane says `permission denied`** — the pane ran a `claude` that isn't executable, usually `/usr/bin/claude` left behind by a broken `npm install -g @anthropic-ai/claude-code`. It happens when the terminal starts Zellij-Jolt directly: no rc file runs, so PATH lacks `~/.local/bin`. Zellij-Jolt now puts `~/.local/bin` (and `~/bin`, `$XDG_BIN_HOME`) back on PATH before starting Zellij, and `claude-zellij` skips non-executable copies. `--doctor` lists every `claude` on PATH and flags broken ones; remove the stale copy (e.g. `sudo npm rm -g @anthropic-ai/claude-code`) to be sure. Sessions already running keep their old PATH until the Zellij server restarts.
- **Project picker (`ctrl-o`) is empty** — without `zoxide`, it scans `PROJECT_ROOTS`, or your home directory when none of those exist, up to `PROJECT_DEPTH` levels. Set `PROJECT_ROOTS` to where your repos live, or raise `PROJECT_DEPTH`.
- **A restored session reopens the picker** — if you run Zellij-Jolt inside a session and switch away, Zellij's periodic snapshot could still record the picker pane. Zellij-Jolt now asks Zellij to re-save the session a second after it leaves (`zellij action save-session`; present in Zellij 0.45.1, silently skipped where missing).
- **Don't want auto-start in a particular shell** — set `JOLT_SKIP=1` before that shell starts; the `--init-shell` snippet checks for it and no-ops.

## How it works

Zellij-Jolt reads Zellij's own session list (`zellij list-sessions`) and its on-disk session cache (`${XDG_CACHE_HOME:-~/.cache}/zellij/contract_version_*/session_info`) to build the picker and preview — it never creates, modifies, or deletes a session on its own. Agent panes get their conversation from the wrapper described in [AI agent panes](#ai-agent-panes); when you resurrect a session that was saved without their names, Zellij-Jolt first adds them to its saved layout. Every session mutation (delete, purge, rename, pin, attach, create) happens only in direct response to a key you press or a session you select.

## Uninstall

```bash
npx github:AjayVasan/Zellij-Jolt --uninstall     # or ./install.sh --uninstall
```

This removes the scripts, the links and the shell block. Your sessions, conversations and pins stay, and so do zellij, fzf and anything you added yourself (terminal config, `--init-shell` line, GNOME shortcut). Delete `~/.config/zellij-jolt` and `~/.local/state/zellij-jolt` to drop your settings and pins too.

## Roadmap

**M2 — Ship**: AUR (stable + `-git`), Homebrew tap, Nix package, man page, shell completions, CI (Linux + macOS, shellcheck, shfmt), comparison table.

**M3 — Differentiators**: live `dump-screen` preview, SSH remote sessions, git worktree/branch sessions, AI-agent status column, session notes, doctor-reap of zombie sessions.

## License

[MIT](LICENSE) © Ajay Vasan
