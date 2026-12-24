#!/usr/bin/env bash
# zellij-jolt installer. Usually started by npx; also works
# from a clone (./install.sh) and as `curl … | bash`.
#
# Puts the scripts in ${XDG_DATA_HOME:-~/.local/share}/zellij-jolt, links
# them into ${XDG_BIN_HOME:-~/.local/bin}, and adds one marked block to your
# shell rc. Offers to install zellij and fzf when they are missing. Running
# it again upgrades in place; --uninstall takes all of it out again.
#
# Must run on bash 3.2 (stock macOS). When sourced with
# JOLT_INSTALL_NO_MAIN=1, only defines functions (test/install.bats).
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
REPO_URL="https://github.com/AjayVasan/Zellij-Jolt"
SCRIPT_NAME="zellij-jolt"
AGENTS="claude omp opencode codex gemini pi grok"
FILES="zellij-jolt.sh agent-zellij.sh shell.sh shell.fish"
INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/zellij-jolt"
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
NPX="npx github:AjayVasan/Zellij-Jolt"  # how to run this again, for hints

FLOOR_ZELLIJ="0.39"
FLOOR_FZF="0.38"
FLOOR_BASH="4.2"

RC_START="# >>> zellij-jolt >>>"
RC_END="# <<< zellij-jolt <<<"

TERMINALS=(alacritty ghostty kitty wezterm foot)

GREEN=$'\033[0;32m'
CYAN=$'\033[0;36m'
YELLOW=$'\033[1;33m'
RED=$'\033[0;31m'
DIM=$'\033[2m'
NC=$'\033[0m'
if [[ -n ${NO_COLOR:-} || ! -t 1 ]]; then
    GREEN="" CYAN="" YELLOW="" RED="" DIM="" NC=""
fi

YES=0
DEPS=0
NO_SHORTCUT=0
NO_AGENTS=0
ACTION=install

# ── Small helpers ─────────────────────────────────────────────────────

usage() {
    cat <<EOF
Usage: $NPX [options]
   or: ./install.sh [options]

  --yes           Don't ask anything; accept the defaults.
  --deps          Also install zellij and fzf if missing, without asking.
  --no-agents     Don't set up conversation restore for AI agents.
  --no-shortcut   Don't offer the GNOME keyboard shortcut.
  --terminal      Show how to open zellij-jolt in every new terminal window.
  --uninstall     Remove everything the installer added.
  --help          Show this help.
EOF
}

ok() { printf '%s\n' "  ${GREEN}✓${NC} $1"; }
note() { printf '%s\n' "  ${YELLOW}!${NC} $1"; }

# tilde PATH — PATH with $HOME shortened, for messages.
tilde() {
    # shellcheck disable=SC2088  # display only
    case "$1" in
        "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# ask PROMPT — yes unless answered with n. Only called interactively.
ask() {
    local ans
    read -rp "$1 [Y/n] " ans || return 1
    [[ -z $ans || $ans =~ ^[Yy] ]]
}

# extract_version RAW — first dotted-numeric token in RAW, e.g. turns
# "zellij 0.45.1" or "0.74.5 (abc)" into "0.45.1" / "0.74.5".
extract_version() {
    local raw="$1" tok
    for tok in $raw; do
        if [[ "$tok" =~ ^[0-9]+(\.[0-9]+)+$ ]]; then
            printf '%s\n' "$tok"
            return 0
        fi
    done
    return 1
}

# version_ge V FLOOR — true when V >= FLOOR (dotted-numeric versions).
version_ge() {
    local v="$1" floor="$2"
    [[ "$(printf '%s\n%s\n' "$floor" "$v" | sort -V | head -n1)" == "$floor" ]]
}

# detect_pkg_mgr — echoes the first package manager found on PATH.
detect_pkg_mgr() {
    local mgr
    for mgr in pacman brew apk apt dnf; do
        if command -v "$mgr" >/dev/null 2>&1; then
            printf '%s\n' "$mgr"
            return 0
        fi
    done
    return 1
}

# pkg_install_cmd MGR PKG... — the command that installs PKGs with MGR.
# Fails when MGR doesn't carry one of them: Debian/Ubuntu and Fedora have no
# zellij package (and an fzf that is often too old). Fails too when it needs
# root and there is no way to get it.
pkg_install_cmd() {
    local mgr="$1"
    shift
    local sudo=""
    if [[ $mgr != brew && $(id -u 2>/dev/null) != 0 ]]; then
        if command -v sudo >/dev/null 2>&1; then
            sudo="sudo "
        elif command -v doas >/dev/null 2>&1; then
            sudo="doas "
        else
            return 1
        fi
    fi
    case "$mgr" in
        pacman) printf '%spacman -S --needed %s\n' "$sudo" "$*" ;;
        apk) printf '%sapk add %s\n' "$sudo" "$*" ;;
        brew) printf 'brew install %s\n' "$*" ;;
        *) return 1 ;;
    esac
}

# terminal_snippet TERM PATH — exact config snippet for that terminal.
terminal_snippet() {
    local term="$1" path="$2"
    case "$term" in
        alacritty) printf '[terminal]\nshell = "%s"' "$path" ;;
        ghostty) printf 'command = %s' "$path" ;;
        kitty) printf 'shell %s' "$path" ;;
        wezterm) printf 'config.default_prog = { "%s" }' "$path" ;;
        foot) printf '[main]\nshell=%s' "$path" ;;
    esac
}

# gnome_detected — true when XDG_CURRENT_DESKTOP names GNOME among its
# colon-separated components (handles unset, bare "GNOME", and compound
# values like "ubuntu:GNOME").
gnome_detected() {
    [[ ":${XDG_CURRENT_DESKTOP:-}:" == *:GNOME:* ]]
}

# ── GNOME custom-keybinding helpers ───────────────────────────────────

# gsettings_existing_paths — one existing custom-keybinding dconf path
# per line, parsed out of `gsettings get ... custom-keybindings` (a
# GVariant array-of-strings literal) by pulling every '...'-quoted token.
gsettings_existing_paths() {
    local raw
    raw="$(gsettings get org.gnome.settings-daemon.plugins.media-keys \
        custom-keybindings 2>/dev/null || echo "@as []")"
    grep -o "'[^']*'" <<<"$raw" | tr -d "'"
}

# gsettings_next_custom_path — the lowest customN/ path not already in
# the existing list. Scans every existing path (not just the list's
# length), so a gap left by a removed shortcut is reused correctly.
gsettings_next_custom_path() {
    local -a existing
    mapfile -t existing < <(gsettings_existing_paths)
    local n=0
    while true; do
        local candidate="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom${n}/"
        local taken=0 p
        for p in ${existing[@]+"${existing[@]}"}; do
            if [[ "$p" == "$candidate" ]]; then
                taken=1
                break
            fi
        done
        if [[ $taken -eq 0 ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
        n=$((n + 1))
    done
}

# gsettings_register_shortcut NAME BINDING COMMAND — picks the next free
# custom path, appends it to the custom-keybindings list, and sets its
# name/binding/command.
gsettings_register_shortcut() {
    local name="$1" binding="$2" command="$3"
    local path
    path="$(gsettings_next_custom_path)"

    local -a existing
    mapfile -t existing < <(gsettings_existing_paths)
    existing+=("$path")

    local joined="" p
    for p in ${existing[@]+"${existing[@]}"}; do
        if [[ -z "$joined" ]]; then
            joined="'$p'"
        else
            joined="$joined, '$p'"
        fi
    done

    gsettings set org.gnome.settings-daemon.plugins.media-keys \
        custom-keybindings "[$joined]"
    gsettings set "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$path" \
        name "$name"
    gsettings set "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$path" \
        binding "$binding"
    gsettings set "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$path" \
        command "$command"
    ok "keyboard shortcut Ctrl+Shift+Enter opens zellij-jolt"
}

# gnome_shortcut_command TARGET — the command line a GNOME shortcut should
# run: TARGET wrapped in the first terminal emulator found (a shortcut has
# no tty of its own, so a bare TARGET would start and exit at once).
# TARGET gets --raise so a window auto-moved to another workspace still
# asks for focus.
# Order: alacritty, kitty, wezterm, ghostty, foot, gnome-terminal. Returns
# 1 (no output) when none is on PATH.
gnome_shortcut_command() {
    local q term
    printf -v q '%q --raise' "$1"
    for term in alacritty kitty wezterm ghostty foot gnome-terminal; do
        command -v "$term" >/dev/null 2>&1 || continue
        case "$term" in
            alacritty | ghostty) printf '%s -e %s\n' "$term" "$q" ;;
            kitty | foot) printf '%s %s\n' "$term" "$q" ;;
            wezterm) printf 'wezterm start -- %s\n' "$q" ;;
            gnome-terminal) printf 'gnome-terminal -- %s\n' "$q" ;;
        esac
        return 0
    done
    return 1
}

# ── Dependencies ───────────────────────────────────────────────────────

# tool_version CMD — its version, or nothing.
tool_version() {
    # shellcheck disable=SC2016  # expanded by the bash we ask
    if [[ $1 == bash ]]; then
        bash -c 'printf "%s.%s.%s\n" "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}" "${BASH_VERSINFO[2]}"' 2>/dev/null
    else
        extract_version "$("$1" --version 2>/dev/null)"
    fi
}

floor_of() {
    case "$1" in
        bash) echo "$FLOOR_BASH" ;;
        zellij) echo "$FLOOR_ZELLIJ" ;;
        *) echo "$FLOOR_FZF" ;;
    esac
}

# check_tools — fill MISSING with the tools that are absent or too old.
check_tools() {
    local t floor v have=""
    MISSING=()
    for t in bash zellij fzf; do
        floor="$(floor_of "$t")"
        if ! command -v "$t" >/dev/null 2>&1; then
            note "$t is not installed"
            MISSING+=("$t")
        elif v="$(tool_version "$t")" && [[ -n $v ]] && ! version_ge "$v" "$floor"; then
            note "$t $v is older than $floor"
            MISSING+=("$t")
        else
            have+="${have:+, }$t${v:+ $v}"
        fi
    done
    [[ -z $have ]] || ok "found $have"
}

# download URL FILE
download() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 2 -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$2" "$1"
    else
        note "need curl or wget to download"
        return 1
    fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}

# fetch_tool zellij|fzf — the official release binary into BIN_DIR, after
# checking its published SHA-256.
fetch_tool() {
    local tool="$1" os arch tmp url v want got bin
    os="$(uname -s)"
    arch="$(uname -m)"
    tmp="$(mktemp -d)" || return 1
    case "$tool-$os-$arch" in
        zellij-Linux-x86_64 | zellij-Linux-aarch64) url="$arch-unknown-linux-musl" ;;
        zellij-Darwin-arm64) url="aarch64-apple-darwin" ;;
        zellij-Darwin-x86_64) url="x86_64-apple-darwin" ;;
        fzf-Linux-x86_64) url="linux_amd64" ;;
        fzf-Linux-aarch64) url="linux_arm64" ;;
        fzf-Darwin-arm64) url="darwin_arm64" ;;
        fzf-Darwin-x86_64) url="darwin_amd64" ;;
        *)
            note "no $tool download for $os $arch"
            return 1
            ;;
    esac
    if [[ $tool == zellij ]]; then
        # Its checksum file covers the binary inside the archive.
        url="https://github.com/zellij-org/zellij/releases/latest/download/zellij-$url"
        if ! download "$url.tar.gz" "$tmp/a.tar.gz" || ! download "$url.sha256sum" "$tmp/sums" ||
            ! tar -xzf "$tmp/a.tar.gz" -C "$tmp" zellij; then
            rm -rf "$tmp"
            return 1
        fi
        want="$(cut -d' ' -f1 "$tmp/sums")"
        got="$(sha256_of "$tmp/zellij")"
    else
        download https://api.github.com/repos/junegunn/fzf/releases/latest "$tmp/latest" || { rm -rf "$tmp"; return 1; }
        v="$(sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' "$tmp/latest" | head -n 1)"
        bin="fzf-$v-$url.tar.gz"
        url="https://github.com/junegunn/fzf/releases/download/v$v"
        if ! download "$url/$bin" "$tmp/a.tar.gz" || ! download "$url/fzf_${v}_checksums.txt" "$tmp/sums" ||
            ! tar -xzf "$tmp/a.tar.gz" -C "$tmp" fzf; then
            rm -rf "$tmp"
            return 1
        fi
        want="$(grep -F "  $bin" "$tmp/sums" | cut -d' ' -f1)"
        got="$(sha256_of "$tmp/a.tar.gz")"
    fi
    if [[ -z $want || $want != "$got" ]]; then
        rm -rf "$tmp"
        note "$tool: the download does not match its published checksum, not installing it"
        return 1
    fi
    mkdir -p "$BIN_DIR" && chmod +x "$tmp/$tool" && mv -f "$tmp/$tool" "$BIN_DIR/$tool"
    v=$?
    rm -rf "$tmp"
    ((v == 0)) && ok "installed $tool $(PATH="$BIN_DIR:$PATH" tool_version "$tool") in $(tilde "$BIN_DIR")"
}

# still_missing — drop from MISSING what is installed by now.
still_missing() {
    local t
    local -a still=()
    hash -r
    for t in "${MISSING[@]}"; do
        if ! command -v "$t" >/dev/null 2>&1 || ! version_ge "$(tool_version "$t")" "$(floor_of "$t")"; then
            still+=("$t")
        fi
    done
    MISSING=(${still[@]+"${still[@]}"})
}

# install_tools — offer to install what check_tools found missing: with the
# system's package manager when it has them all, else (or when that fails)
# as official binaries.
install_tools() {
    local cmd="" mgr t
    ((${#MISSING[@]})) || return 0
    if mgr="$(detect_pkg_mgr)"; then
        cmd="$(pkg_install_cmd "$mgr" "${MISSING[@]}")" || cmd=""
    fi
    INSTALL_HINT="${cmd:-$NPX --deps}"
    if [[ -n $cmd ]]; then
        ((DEPS)) || { ((!YES)) && ask "    Install with \"$cmd\"?"; } || return 0
        $cmd && still_missing && ((${#MISSING[@]} == 0)) && return 0
        note "that did not work"
        still_missing
    fi
    if [[ " ${MISSING[*]} " == *" bash "* ]]; then
        note "install bash $FLOOR_BASH or newer first (macOS: brew install bash)"
    elif ((DEPS)) || { ((!YES)) && ask "    Download ${MISSING[*]} from their official GitHub releases to $(tilde "$BIN_DIR")?"; }; then
        for t in "${MISSING[@]}"; do
            fetch_tool "$t" || note "could not install $t"
        done
        still_missing
    fi
}

# ── Install ────────────────────────────────────────────────────────────

# install_fail MSG — print an install error and exit 1.
install_fail() {
    printf '%s\n' "${RED}Error:${NC} $1" >&2
    exit 1
}

# put_file SRC DEST — copy by rename, never over the old file: bash reads
# scripts as it runs them, so writing into one that open panes are running
# would make them execute garbage.
put_file() {
    cp "$1" "$2.new.$$" && chmod 755 "$2.new.$$" && mv -f "$2.new.$$" "$2"
}

# link_bin NAME TARGET — symlink BIN_DIR/NAME to TARGET. Something else of
# that name (e.g. a hand-made claude-zellij) is kept as NAME.bak[.N]; the
# path stays the same, so panes Zellij saved with it still restore.
link_bin() {
    local link="$BIN_DIR/$1" bak n=1
    if [[ -e $link || -L $link ]] && [[ "$(readlink "$link" 2>/dev/null)" != "$INSTALL_DIR"/* ]]; then
        bak="$link.bak"
        while [[ -e $bak || -L $bak ]]; do
            bak="$link.bak.$n"
            n=$((n + 1))
        done
        mv "$link" "$bak" || install_fail "could not back up $link"
        note "kept your previous $1 as $(tilde "$bak")"
    fi
    ln -sfn "$2" "$link" || install_fail "could not create the symlink $link"
}

do_install() {
    local f a
    mkdir -p "$INSTALL_DIR" "$BIN_DIR" 2>/dev/null ||
        install_fail "could not create $INSTALL_DIR or $BIN_DIR"
    for f in $FILES; do
        put_file "$REPO_DIR/$f" "$INSTALL_DIR/$f" 2>/dev/null ||
            install_fail "could not write $INSTALL_DIR/$f"
    done
    link_bin "$SCRIPT_NAME" "$INSTALL_DIR/$SCRIPT_NAME.sh"
    if ((!NO_AGENTS)); then
        for a in $AGENTS; do
            link_bin "$a-zellij" "$INSTALL_DIR/agent-zellij.sh"
        done
    fi
    # The pre-2.1 name of agent-zellij.sh.
    rm -f "$INSTALL_DIR/claude-zellij.sh"
    ok "installed $(tilde "$BIN_DIR/$SCRIPT_NAME")"
}

# rc_file — the rc file of $SHELL; returns 1 for shells we don't handle.
rc_file() {
    case "$(basename "${SHELL:-sh}")" in
        zsh) printf '%s\n' "${ZDOTDIR:-$HOME}/.zshrc" ;;
        bash)
            # macOS terminals start login shells, which skip .bashrc.
            if [[ $(uname -s) == Darwin ]]; then
                printf '%s\n' "$HOME/.bash_profile"
            else
                printf '%s\n' "$HOME/.bashrc"
            fi
            ;;
        fish) printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish" ;;
        *) return 1 ;;
    esac
}

# rc_block RC — the lines added to RC.
rc_block() {
    local f="$INSTALL_DIR/shell.sh"
    case "$1" in
        *.fish)
            f="${f%.sh}.fish"
            printf '%s\ntest -f "%s"; and source "%s"\n%s\n' "$RC_START" "$f" "$f" "$RC_END"
            ;;
        *) printf '%s\nif [ -f "%s" ]; then . "%s"; fi\n%s\n' "$RC_START" "$f" "$f" "$RC_END" ;;
    esac
}

setup_shell() {
    local rc
    ((NO_AGENTS)) && return 0
    if ! rc="$(rc_file)"; then
        note "unknown shell: add $(tilde "$BIN_DIR") to your PATH and source $(tilde "$INSTALL_DIR/shell.sh") from its rc file"
        return 0
    fi
    if grep -qF "$RC_START" "$rc" 2>/dev/null; then
        ok "shell setup already in $(tilde "$rc")"
        return 0
    fi
    mkdir -p "$(dirname "$rc")" || install_fail "could not create $(dirname "$rc")"
    # shellcheck disable=SC2094  # rc_block only looks at the name
    {
        [[ ! -s $rc ]] || echo ""
        rc_block "$rc"
    } >>"$rc" || install_fail "could not write $rc"
    ok "added shell setup to $(tilde "$rc")"
}

# found_agents — installed agents, comma-separated.
found_agents() {
    local a out=""
    for a in $AGENTS; do
        have_cmd "$a" && out+="${out:+, }$a"
    done
    printf '%s\n' "$out"
}

# have_cmd NAME — an executable NAME on PATH. Not `command -v`: bash falls
# back to a non-executable file, like the stub a broken npm install leaves.
have_cmd() {
    local d ifs=$IFS
    local -a dirs
    IFS=: read -r -a dirs <<<"${PATH:-}"
    IFS=$ifs
    for d in ${dirs[@]+"${dirs[@]}"}; do
        [[ -f ${d:-.}/$1 && -x ${d:-.}/$1 ]] && return 0
    done
    return 1
}

report_agents() {
    local list
    ((NO_AGENTS)) && return 0
    list="$(found_agents)"
    if [[ -n $list ]]; then
        ok "conversations and pane names will survive restarts for: $list"
    else
        ok "ready for claude, codex, opencode, omp, gemini, pi and grok once you install one"
    fi
}

# strip_rc FILE — remove our marked block (and the blank line before it).
strip_rc() {
    local tmp
    grep -qF "$RC_START" "$1" 2>/dev/null || return 1
    tmp="$(mktemp)" || return 1
    awk -v s="$RC_START" -v e="$RC_END" '
        $0 == s { skip = 1; held = 0; next }
        skip { if ($0 == e) skip = 0; next }
        { if (held) print ""; held = 0 }
        $0 == "" { held = 1; next }
        { print }
        END { if (held) print "" }' "$1" >"$tmp" &&
        cat "$tmp" >"$1" # keeps symlinks and permissions
    rm -f "$tmp"
}

do_uninstall() {
    local a l f n=0
    for a in "$SCRIPT_NAME" $AGENTS; do
        l="$BIN_DIR/$a"
        [[ $a == "$SCRIPT_NAME" ]] || l+="-zellij"
        # Only our own symlinks: a hand-made claude-zellij is not ours.
        if [[ -L $l && "$(readlink "$l")" == "$INSTALL_DIR"/* ]]; then
            rm -f "$l"
            n=$((n + 1))
        fi
    done
    rm -rf "$INSTALL_DIR"
    ok "removed zellij-jolt ($n links in $(tilde "$BIN_DIR"), $(tilde "$INSTALL_DIR"))"
    for f in "${ZDOTDIR:-$HOME}/.zshrc" "$HOME/.bashrc" "$HOME/.bash_profile" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"; do
        strip_rc "$f" && ok "removed the shell setup from $(tilde "$f")"
    done
    echo ""
    echo "Not touched: your sessions, conversations and pins, zellij and fzf, and any"
    echo "terminal config, --init-shell line or GNOME keyboard shortcut you added."
}

# ── Optional extras ────────────────────────────────────────────────────

show_terminal_help() {
    local term found=0 sh
    echo "Open zellij-jolt in every new window: add this to your terminal's config."
    echo ""
    for term in "${TERMINALS[@]}"; do
        if command -v "$term" >/dev/null 2>&1; then
            found=1
            printf '%s\n' "${CYAN}$term${NC}"
            terminal_snippet "$term" "$BIN_DIR/$SCRIPT_NAME" | sed 's/^/  /'
            printf '\n\n'
        fi
    done
    if [[ $found -eq 0 ]]; then
        echo "  (no known terminal found: set its shell or command to $BIN_DIR/$SCRIPT_NAME)"
        echo ""
    fi
    sh="$(basename "${SHELL:-bash}")"
    echo "Or start it from your shell instead:"
    echo "  $SCRIPT_NAME --init-shell $sh >> $(tilde "$(rc_file || echo "your rc file")")"
}

maybe_register_gnome_shortcut() {
    local ans cmd p
    # Never ask, and never register, non-interactively.
    [[ $NO_SHORTCUT -eq 1 || $YES -eq 1 ]] && return 0
    gnome_detected || return 0
    for p in $(gsettings_existing_paths); do
        [[ "$(gsettings get "org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$p" command 2>/dev/null)" == *zellij-jolt* ]] && return 0
    done
    if ! cmd="$(gnome_shortcut_command "${BIN_DIR}/${SCRIPT_NAME}")"; then
        note "No supported terminal emulator found, so no keyboard shortcut"
        return 0
    fi
    read -rp "    Open zellij-jolt with Ctrl+Shift+Enter anywhere in GNOME? [y/N] " ans || ans="n"
    if [[ "$ans" =~ ^[Yy]$ ]]; then
        gsettings_register_shortcut "zellij-jolt" "<Control><Shift>Return" "$cmd"
    fi
}

print_done() {
    echo ""
    if ((${#MISSING[@]})); then
        printf '%s\n' "${YELLOW}Almost there:${NC} zellij-jolt still needs ${MISSING[*]}. Install with:"
        printf '%s\n' "  ${CYAN}$INSTALL_HINT${NC}"
        return 0
    fi
    printf '%s\n' "${GREEN}Jolted in!${NC} Open a new terminal and run: ${CYAN}zellij-jolt${NC}"
    printf '%s\n' "${DIM}Every new window: $NPX --terminal
Problems: zellij-jolt --doctor${NC}"
}

# ── Main ───────────────────────────────────────────────────────────────

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --yes | -y) YES=1 ;;
            --deps) DEPS=1 ;;
            --no-shortcut) NO_SHORTCUT=1 ;;
            --no-agents | --no-claude) NO_AGENTS=1 ;;
            --terminal) ACTION=terminal ;;
            --uninstall) ACTION=uninstall ;;
            --help | -h)
                usage
                exit 0
                ;;
            *)
                printf '%s\n' "${RED}Unknown option:${NC} $1" >&2
                usage >&2
                exit 1
                ;;
        esac
        shift
    done

    # Stdin that isn't a terminal (piped input, CI, etc.) behaves like
    # --yes: no prompt can be answered, so none should be attempted.
    if [[ ! -t 0 ]]; then
        YES=1
    fi
}

# bootstrap ARGS… — started without the other files (curl … | bash): get
# the latest release and run its installer.
bootstrap() {
    local tmp rc
    tmp="$(mktemp -d)" || install_fail "could not create a temporary directory"
    if ! download "$REPO_URL/archive/refs/heads/main.tar.gz" "$tmp/a.tar.gz" ||
        ! tar -xzf "$tmp/a.tar.gz" -C "$tmp" --strip-components 1; then
        install_fail "could not download $REPO_URL"
    fi
    if [[ ! -t 0 && -t 1 ]] && { : </dev/tty; } 2>/dev/null; then
        bash "$tmp/install.sh" "$@" </dev/tty
    else
        bash "$tmp/install.sh" "$@"
    fi
    rc=$?
    rm -rf "$tmp"
    exit "$rc"
}

main() {
    local v rc
    parse_args "$@"
    case "$ACTION" in
        uninstall)
            do_uninstall
            exit 0
            ;;
        terminal)
            show_terminal_help
            exit 0
            ;;
    esac
    [[ -f $REPO_DIR/agent-zellij.sh && -f $REPO_DIR/$SCRIPT_NAME.sh ]] || bootstrap "$@"

    v="$(sed -n 's/^JOLT_VERSION="\(.*\)"/\1/p' "$REPO_DIR/$SCRIPT_NAME.sh")"
    printf '%s\n' "${GREEN}⚡ zellij-jolt $v${NC}"
    if ((!YES)); then
        rc="$(rc_file)" && ((!NO_AGENTS)) && rc=" and adds a line to $(tilde "$rc")" || rc=""
        ask "Installs to $(tilde "$BIN_DIR")$rc. Go ahead?" || { echo "Nothing changed."; exit 0; }
    fi
    # The terminal running this may predate the PATH line in the shell rc.
    PATH="$BIN_DIR:$PATH"
    check_tools
    install_tools
    do_install
    setup_shell
    report_agents
    maybe_register_gnome_shortcut
    print_done
}

if [[ "${JOLT_INSTALL_NO_MAIN:-0}" != "1" ]]; then
    main "$@"
    exit
fi
