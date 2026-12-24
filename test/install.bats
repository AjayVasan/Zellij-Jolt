#!/usr/bin/env bats
# Tests for install.sh: XDG install/uninstall, dependency + version-floor
# checks, multi-terminal hook snippets, and safe (opt-in, non-destructive)
# GNOME shortcut registration.
#
# Every test runs with an isolated $HOME, XDG_DATA_HOME/XDG_BIN_HOME/
# XDG_CURRENT_DESKTOP unset, and a PATH that starts with
# test/stubs/install (gsettings/zellij/fzf/terminal stubs) so this suite
# never touches the real ~/.local or a real gsettings/desktop.

setup() {
  load test_helper

  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"

  STUB_DIR="$BATS_TEST_TMPDIR/stubs"
  export STUB_DIR
  mkdir -p "$STUB_DIR"
  for bin in gsettings zellij fzf alacritty; do
    cp "$REPO/test/stubs/install/$bin" "$STUB_DIR/$bin"
    chmod +x "$STUB_DIR/$bin"
  done

  GSET_LOG="$BATS_TEST_TMPDIR/gsettings.log"
  export GSET_LOG
  : >"$GSET_LOG"

  PATH="$STUB_DIR:$PATH"
  export PATH
}

# add_stub NAME — copy another test/stubs/install binary (e.g. a second
# terminal) onto $STUB_DIR, for tests that need more than the default set.
add_stub() {
  cp "$REPO/test/stubs/install/$1" "$STUB_DIR/$1"
  chmod +x "$STUB_DIR/$1"
}

run_install() {
  run env -u XDG_DATA_HOME -u XDG_BIN_HOME -u XDG_CURRENT_DESKTOP \
    bash "$REPO/install.sh" "$@"
}

# ── install / uninstall ──────────────────────────────────────────────

@test "install --yes works with XDG_CURRENT_DESKTOP unset" {
  run_install --yes
  assert_success
  [ -L "$HOME/.local/bin/zellij-jolt" ]
  [ -e "$HOME/.local/share/zellij-jolt/zellij-jolt.sh" ]
}

@test "install --yes is non-interactive even on stdin (no hang, no prompt text left dangling)" {
  run_install --yes < /dev/null
  assert_success
}

@test "non-tty stdin behaves like --yes with no flags at all" {
  # No --yes, no XDG_CURRENT_DESKTOP(GNOME); bats' `run` never gives the
  # child a tty, so this must still complete without blocking on a prompt.
  run_install
  assert_success
  [ -L "$HOME/.local/bin/zellij-jolt" ]
}

@test "install into an unwritable target exits 1 with an error and no checkmark" {
  mkdir -p "$BATS_TEST_TMPDIR/ro"
  chmod 555 "$BATS_TEST_TMPDIR/ro"
  run env -u XDG_CURRENT_DESKTOP XDG_DATA_HOME="$BATS_TEST_TMPDIR/ro/share" \
    XDG_BIN_HOME="$BATS_TEST_TMPDIR/ro/bin" bash "$REPO/install.sh" --yes
  chmod 755 "$BATS_TEST_TMPDIR/ro"
  assert_failure 1
  assert_output --partial "Error:"
  refute_output --partial "✓ installed"
}

@test "install exits 1 when only the bin dir is unwritable (symlink step fails)" {
  mkdir -p "$BATS_TEST_TMPDIR/robin"
  chmod 555 "$BATS_TEST_TMPDIR/robin"
  run env -u XDG_CURRENT_DESKTOP XDG_DATA_HOME="$BATS_TEST_TMPDIR/share" \
    XDG_BIN_HOME="$BATS_TEST_TMPDIR/robin" bash "$REPO/install.sh" --yes
  chmod 755 "$BATS_TEST_TMPDIR/robin"
  assert_failure 1
  assert_output --partial "could not create the symlink"
  refute_output --partial "✓ installed"
}

@test "uninstall removes the symlink and install dir" {
  run_install --yes
  assert_success

  run_install --uninstall
  assert_success
  [ ! -e "$HOME/.local/bin/zellij-jolt" ]
  [ ! -e "$HOME/.local/share/zellij-jolt" ]
}

@test "uninstall says what it leaves alone" {
  run_install --yes
  run_install --uninstall
  assert_success
  assert_output --partial "Not touched"
  assert_output --partial "GNOME keyboard shortcut"
}

@test "--help prints usage and exits 0 without installing" {
  run_install --help
  assert_success
  assert_output --partial "Usage"
  [ ! -e "$HOME/.local/bin/zellij-jolt" ]
}

@test "unknown flag exits non-zero with usage" {
  run_install --bogus
  assert_failure
  assert_output --partial "Usage"
}

# ── dependency + version-floor checks ────────────────────────────────

@test "missing required dependency prints a package-manager hint" {
  # A PATH with only coreutils + gsettings/alacritty (no zellij/fzf
  # anywhere, including /usr/bin, which on this box has real copies of
  # both), plus pacman already on this dev box, so the hint names it.
  rm -f "$STUB_DIR/zellij" "$STUB_DIR/fzf"

  CORE_DIR="$BATS_TEST_TMPDIR/core"
  mkdir -p "$CORE_DIR"
  local bin
  for bin in bash mkdir cp chmod ln rm grep sort mv cat basename dirname tr head pacman env; do
    [ -x "/usr/bin/$bin" ] && ln -sf "/usr/bin/$bin" "$CORE_DIR/$bin"
  done

  printf '#!/bin/sh\nexit 1\n' >"$STUB_DIR/sudo"
  chmod +x "$STUB_DIR/sudo"
  PATH="$STUB_DIR:$CORE_DIR"
  export PATH
  run_install --yes
  assert_output --partial "pacman"
  assert_output --partial "still needs zellij fzf"
  refute_output --partial "Jolted in!"
}

@test "distros without a zellij package are never told to apt/dnf install it" {
  JOLT_INSTALL_NO_MAIN=1 source "$REPO/install.sh"
  run pkg_install_cmd apt zellij
  assert_failure
  run pkg_install_cmd dnf zellij fzf
  assert_failure
  command() { [ "$2" = sudo ]; }
  run pkg_install_cmd apk zellij fzf
  assert_output "sudo apk add zellij fzf"
}

@test "without sudo or doas the package manager is not suggested" {
  JOLT_INSTALL_NO_MAIN=1 source "$REPO/install.sh"
  id() { echo 1000; }
  command() { false; }
  run pkg_install_cmd apk zellij fzf
  assert_failure
  command() { [ "$2" = doas ]; }
  run pkg_install_cmd apk zellij fzf
  assert_output "doas apk add zellij fzf"
}

@test "a failed package install falls back to the official binaries" {
  JOLT_INSTALL_NO_MAIN=1 source "$REPO/install.sh"
  detect_pkg_mgr() { echo apk; }
  pkg_install_cmd() { echo false; }
  still_missing() { :; }
  fetch_tool() { echo "FETCH $1"; }
  DEPS=1 YES=1 MISSING=(zellij fzf)
  run install_tools
  assert_line "FETCH zellij"
  assert_line "FETCH fzf"
}

@test "tools already in the bin folder count even when it is not on PATH yet" {
  mkdir -p "$HOME/.local/bin"
  mv "$STUB_DIR/zellij" "$STUB_DIR/fzf" "$HOME/.local/bin/"
  mkdir "$BATS_TEST_TMPDIR/sys"
  ln -s /usr/bin/* "$BATS_TEST_TMPDIR/sys/"
  rm -f "$BATS_TEST_TMPDIR/sys/zellij" "$BATS_TEST_TMPDIR/sys/fzf"
  PATH="$STUB_DIR:$BATS_TEST_TMPDIR/sys" run_install --yes
  assert_output --partial "Jolted in!"
  refute_output --partial "is not installed"
}

@test "a download that fails its checksum is not installed" {
  JOLT_INSTALL_NO_MAIN=1 source "$REPO/install.sh"
  BIN_DIR="$HOME/bin"
  uname() { [ "$1" = -s ] && echo Linux || echo x86_64; }
  download() {
    case "$1" in
      *.sha256sum) echo "0000  zellij" >"$2" ;;
      *) printf '#!/bin/sh\n' >"$BATS_TEST_TMPDIR/zellij"; tar -czf "$2" -C "$BATS_TEST_TMPDIR" zellij ;;
    esac
  }
  run fetch_tool zellij
  assert_failure
  assert_output --partial "does not match"
  [ ! -e "$HOME/bin/zellij" ]
}

@test "below-floor zellij version prints a warning but still installs" {
  STUB_ZELLIJ_VERSION=0.30.0 run_install --yes
  assert_success
  assert_output --partial "0.30.0"
  [ -L "$HOME/.local/bin/zellij-jolt" ]
}

@test "below-floor fzf version prints a warning but still installs" {
  STUB_FZF_VERSION="0.20.0 (debug)" run_install --yes
  assert_success
  assert_output --partial "0.20.0"
}

@test "at-floor versions print no warning" {
  STUB_ZELLIJ_VERSION=0.45.1 STUB_FZF_VERSION="0.74.5 (abc)" run_install --yes
  assert_success
  refute_output --partial "older than"
}

# ── terminal hook snippets ────────────────────────────────────────────

@test "prints alacritty snippet" {
  run_install --terminal
  assert_output --partial '[terminal]'
  assert_output --partial 'shell = "'
}

@test "prints kitty snippet when kitty is present" {
  add_stub kitty
  rm -f "$STUB_DIR/alacritty"
  run_install --terminal
  assert_output --partial 'shell '
  assert_output --partial "$HOME/.local/bin/zellij-jolt"
}

@test "prints ghostty snippet when ghostty is present" {
  add_stub ghostty
  rm -f "$STUB_DIR/alacritty"
  run_install --terminal
  assert_output --partial 'command = '
}

@test "prints wezterm snippet when wezterm is present" {
  add_stub wezterm
  rm -f "$STUB_DIR/alacritty"
  run_install --terminal
  assert_output --partial 'config.default_prog = { "'
}

@test "prints foot snippet when foot is present" {
  add_stub foot
  rm -f "$STUB_DIR/alacritty"
  run_install --terminal
  assert_output --partial '[main]'
  assert_output --partial 'shell='
}

@test "prints snippets for every detected terminal, not just the first" {
  add_stub kitty
  run_install --terminal
  assert_output --partial '[terminal]'
  assert_output --partial 'shell '
}

@test "prints the --init-shell hint as the alternative" {
  run_install --terminal
  assert_output --partial '--init-shell'
}

@test "without a known shell it says how to set up by hand" {
  SHELL=/bin/tcsh run_install --yes
  assert_success
  assert_output --partial "unknown shell"
}

# ── GNOME shortcut: opt-in gate ───────────────────────────────────────

@test "no gsettings writes with --yes" {
  XDG_CURRENT_DESKTOP=ubuntu:GNOME run bash "$REPO/install.sh" --yes
  run grep -c ' set ' "$GSET_LOG"
  assert_output 0
}

@test "no gsettings writes at all when desktop is not GNOME" {
  run_install --yes
  run grep -c . "$GSET_LOG"
  assert_output 0
}

@test "--no-shortcut suppresses the GNOME prompt/writes even on GNOME" {
  XDG_CURRENT_DESKTOP=GNOME run bash "$REPO/install.sh" --no-shortcut
  run grep -c . "$GSET_LOG"
  assert_output 0
}

@test "non-tty stdin on GNOME never writes a shortcut (behaves like --yes)" {
  XDG_CURRENT_DESKTOP=GNOME run bash "$REPO/install.sh"
  run grep -c . "$GSET_LOG"
  assert_output 0
}

@test "GNOME detection matches compound XDG_CURRENT_DESKTOP values" {
  XDG_CURRENT_DESKTOP=ubuntu:GNOME run bash "$REPO/install.sh" --yes
  assert_success
}

# ── GNOME shortcut: internal duplicate-scan logic (unit-level) ───────
# These source install.sh with JOLT_INSTALL_NO_MAIN=1 so only its
# functions are defined (no arg parsing, no install, no prompts run),
# then exercise the gsettings helpers directly. This is the only way to
# cover the actual registration/duplicate-scan path, since --yes and
# non-tty stdin (both true under `run`) always skip it end-to-end.

jolt_install_source() {
  JOLT_INSTALL_NO_MAIN=1 source "$REPO/install.sh"
}

@test "gsettings_next_custom_path picks custom0 when list is empty" {
  jolt_install_source
  export GSET_EXISTING="@as []"
  run gsettings_next_custom_path
  assert_success
  assert_output "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/"
}

@test "gsettings_next_custom_path scans the whole list, not just its length" {
  jolt_install_source
  # Only custom1 is taken; a naive by-count scan (len==1 => next is
  # custom1) would collide. The real scan must notice custom0 is free.
  export GSET_EXISTING="['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom1/']"
  run gsettings_next_custom_path
  assert_success
  assert_output "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/"
}

@test "gsettings_next_custom_path skips every taken slot" {
  jolt_install_source
  export GSET_EXISTING="['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/', '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom1/']"
  run gsettings_next_custom_path
  assert_success
  assert_output "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom2/"
}

@test "gsettings_register_shortcut writes name/binding/command and extends the list" {
  jolt_install_source
  export GSET_EXISTING="['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/']"
  gsettings_register_shortcut "zellij-jolt" "<Control>Return" "/bin/zellij-jolt"

  local sep
  sep="$(printf '\x1f')"
  run grep -c "custom-keybinding:.*custom1/${sep}name${sep}zellij-jolt" "$GSET_LOG"
  assert_output 1
  run grep -c "custom-keybinding:.*custom1/${sep}binding${sep}<Control>Return" "$GSET_LOG"
  assert_output 1
  run grep -c "custom-keybinding:.*custom1/${sep}command${sep}/bin/zellij-jolt" "$GSET_LOG"
  assert_output 1
  run grep -c "custom-keybindings${sep}\[.*custom0/.*custom1/" "$GSET_LOG"
  assert_output 1
}

# ── GNOME shortcut: terminal wrapping (a shortcut has no tty) ─────────

@test "GNOME shortcut command is wrapped in the first terminal found (alacritty)" {
  jolt_install_source
  export GSET_EXISTING="@as []"
  YES=0 NO_SHORTCUT=0 XDG_CURRENT_DESKTOP=GNOME BIN_DIR=/opt/bin
  run maybe_register_gnome_shortcut <<<"y"
  assert_success
  local sep
  sep="$(printf '\x1f')"
  run grep -c "custom-keybinding:.*custom0/${sep}command${sep}alacritty -e /opt/bin/zellij-jolt --raise${sep}" "$GSET_LOG"
  assert_output 1
}

@test "gnome_shortcut_command uses each terminal's own exec syntax" {
  jolt_install_source
  local t d expect
  for t in kitty wezterm ghostty foot gnome-terminal; do
    d="$BATS_TEST_TMPDIR/only-$t"
    mkdir -p "$d"
    printf '#!/bin/sh\nexit 0\n' >"$d/$t"
    chmod +x "$d/$t"
    case $t in
      kitty) expect="kitty /b/zellij-jolt --raise" ;;
      wezterm) expect="wezterm start -- /b/zellij-jolt --raise" ;;
      ghostty) expect="ghostty -e /b/zellij-jolt --raise" ;;
      foot) expect="foot /b/zellij-jolt --raise" ;;
      gnome-terminal) expect="gnome-terminal -- /b/zellij-jolt --raise" ;;
    esac
    PATH="$d" run gnome_shortcut_command /b/zellij-jolt
    assert_success
    assert_output "$expect"
  done
}

@test "GNOME shortcut is skipped with a message when no terminal is on PATH" {
  jolt_install_source
  mkdir -p "$BATS_TEST_TMPDIR/empty"
  YES=0 NO_SHORTCUT=0 XDG_CURRENT_DESKTOP=GNOME
  PATH="$BATS_TEST_TMPDIR/empty" run maybe_register_gnome_shortcut <<<"y"
  assert_success
  assert_output --partial "No supported terminal emulator found"
  run grep -c . "$GSET_LOG"
  assert_output 0
}

# ── agents and shell setup ────────────────────────────────────────────

@test "links every agent wrapper to one script" {
  run_install --yes
  assert_success
  for a in claude omp opencode codex gemini pi grok; do
    [ "$(readlink "$HOME/.local/bin/$a-zellij")" = "$HOME/.local/share/zellij-jolt/agent-zellij.sh" ]
  done
}

@test "a hand-made claude-zellij is kept as .bak, never lost" {
  mkdir -p "$HOME/.local/bin"
  echo '# mine' >"$HOME/.local/bin/claude-zellij"
  run_install --yes
  assert_success
  assert_output --partial "claude-zellij.bak"
  run cat "$HOME/.local/bin/claude-zellij.bak"
  assert_output "# mine"
  [ -L "$HOME/.local/bin/claude-zellij" ]
}

@test "upgrading from 2.0 repoints claude-zellij without a backup" {
  mkdir -p "$HOME/.local/bin" "$HOME/.local/share/zellij-jolt"
  echo old >"$HOME/.local/share/zellij-jolt/claude-zellij.sh"
  ln -s "$HOME/.local/share/zellij-jolt/claude-zellij.sh" "$HOME/.local/bin/claude-zellij"
  run_install --yes
  assert_success
  [ ! -e "$HOME/.local/bin/claude-zellij.bak" ]
  [ ! -e "$HOME/.local/share/zellij-jolt/claude-zellij.sh" ]
  [ -x "$HOME/.local/bin/claude-zellij" ]
}

@test "an upgrade replaces scripts instead of writing into running ones" {
  run_install --yes
  local f="$HOME/.local/share/zellij-jolt/agent-zellij.sh"
  exec 9<"$f"
  echo "# changed" >>"$f"
  local before after
  before=$(ls -i "$f")
  run_install --yes
  after=$(ls -i "$f")
  exec 9<&-
  [ "$before" != "$after" ]
}

@test "adds one marked block to the rc, once, for zsh, bash and fish" {
  local sh rc
  for sh in zsh:.zshrc bash:.bashrc fish:.config/fish/config.fish; do
    rc="$HOME/${sh#*:}"
    SHELL=/bin/${sh%%:*} run_install --yes
    SHELL=/bin/${sh%%:*} run_install --yes
    assert_success
    run grep -c '>>> zellij-jolt >>>' "$rc"
    assert_output 1
    run cat "$rc"
    refute_output --partial dangerously
  done
}

@test "shell setup is added even before any agent is installed" {
  SHELL=/bin/zsh run_install --yes
  assert_success
  [ -s "$HOME/.zshrc" ]
}

@test "--no-agents adds neither wrappers nor shell setup" {
  SHELL=/bin/zsh run_install --yes --no-agents
  assert_success
  [ ! -e "$HOME/.local/bin/claude-zellij" ]
  [ ! -e "$HOME/.zshrc" ]
}

@test "uninstall restores the rc exactly and leaves hand-made wrappers" {
  printf 'a=1\n\n\nb=2\n' >"$HOME/.zshrc"
  cp "$HOME/.zshrc" "$HOME/before"
  SHELL=/bin/zsh run_install --yes
  run_install --uninstall
  assert_success
  cmp "$HOME/before" "$HOME/.zshrc"
  [ ! -e "$HOME/.local/bin/claude-zellij" ]
  [ ! -e "$HOME/.local/share/zellij-jolt" ]
  echo '# mine' >"$HOME/.local/bin/claude-zellij"
  run_install --uninstall
  [ -f "$HOME/.local/bin/claude-zellij" ]
}

# sh_setup SHELL SCRIPT — run SCRIPT in SHELL after sourcing shell.sh, with
# fake agents that print how they were called.
sh_setup() {
  mkdir -p "$HOME/.local/bin" "$BATS_TEST_TMPDIR/ag"
  local a
  for a in claude codex; do
    printf '#!/bin/sh\necho "real %s $*"\n' $a >"$BATS_TEST_TMPDIR/ag/$a"
    printf '#!/bin/sh\necho "wrapped %s $*"\n' $a >"$HOME/.local/bin/$a-zellij"
  done
  chmod +x "$BATS_TEST_TMPDIR/ag/"* "$HOME/.local/bin/"*
  printf '%s\n' "$2" >"$BATS_TEST_TMPDIR/rc"
  PATH="$BATS_TEST_TMPDIR/ag:/usr/bin:/bin" run env -u XDG_BIN_HOME "$1" "$BATS_TEST_TMPDIR/rc"
}

@test "shell.sh wraps agents only inside zellij, and keeps aliases with flags" {
  local s
  for s in bash zsh; do
    command -v $s >/dev/null || continue
    sh_setup $s "ZELLIJ=0; [ $s = bash ] && shopt -s expand_aliases; alias claude='claude --mine'
. '$REPO/shell.sh'
eval 'claude hi'; codex x; command codex y"
    assert_output $'wrapped claude --mine hi\nwrapped codex x\nreal codex y'
    sh_setup $s "unset ZELLIJ; . '$REPO/shell.sh'; claude hi"
    assert_output "real claude hi"
    sh_setup $s "ZELLIJ=0; claude() { echo own; }; . '$REPO/shell.sh'; claude hi"
    assert_output own
  done
}

@test "shell.sh puts the bin dir on PATH" {
  sh_setup bash ". '$REPO/shell.sh'; echo \$PATH"
  assert_output --regexp "^$HOME/.local/bin:"
}
