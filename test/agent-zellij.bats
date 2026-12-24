#!/usr/bin/env bats
# Tests for agent-zellij.sh: pane-id bootstrap, resume on restore, flag
# handling per agent, pane names, and telling panes in one directory apart.
# Fake agents (they record their argv) and a fake zellij stand in for the
# real ones; HOME is isolated.

setup() {
  load test_helper

  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.local/bin" "$HOME/.claude/projects/p" "$HOME/.claude/sessions"
  unset XDG_DATA_HOME XDG_BIN_HOME CLAUDE_ZELLIJ_BIN CLAUDE_CONFIG_DIR CLAUDE_ZELLIJ_STATE
  export ARGV_LOG="$BATS_TEST_TMPDIR/argv.log"

  cat >"$HOME/.local/bin/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ARGV_LOG"
EOF
  chmod +x "$HOME/.local/bin/claude"

  WRAP="$BATS_TEST_TMPDIR/claude-zellij"
  cp "$REPO/agent-zellij.sh" "$WRAP"
  chmod +x "$WRAP"
  STATE="$HOME/.local/share/claude-zellij"
  PID=11111111-2222-4333-8444-555555555555
  export ZELLIJ=0 AGENT_ZELLIJ_NO_TTY_CHECK=1 JOLT_PANE_NAMES=off
  unset ZELLIJ_PANE_ID CODEX_HOME PI_CODING_AGENT_DIR GROK_HOME GEMINI_CLI_HOME XDG_STATE_HOME
}

# record — the conversation recorded for the only pane.
record() {
  local f
  for f in "${1:-$STATE}"/*; do
    [[ ${f##*/} == *.* ]] || cat "$f"
  done
}

# agent NAME [HELP] — a fake agent plus its wrapper in $W; HELP is what its
# --help prints.
agent() {
  printf '#!/usr/bin/env bash\n[[ ${1:-} == --help ]] && { echo %q; exit; }\nprintf "%%s\\n" "$*" >>"$ARGV_LOG"\nsleep "${AGENT_SLEEP:-0}"\n' \
    "${2:-}" >"$HOME/.local/bin/$1"
  chmod +x "$HOME/.local/bin/$1"
  W="$BATS_TEST_TMPDIR/$1-zellij"
  ln -sf "$WRAP" "$W"
  AST="$HOME/.local/share/$1-zellij"
  mkdir -p "$AST"
}

# fake_zellij — a zellij with one pane, whose name and terminal title are
# files; dump-layout shows it the way zellij does.
fake_zellij() {
  export ZJ="$BATS_TEST_TMPDIR/zj" JOLT_PANE_NAMES=on ZELLIJ_PANE_ID=7
  mkdir -p "$ZJ"
  : >"$ZJ/name"
  echo "agent title" >"$ZJ/title"
  cat >"$HOME/.local/bin/zellij" <<'EOS'
#!/usr/bin/env bash
echo "$*" >>"$ZJ/log"
n=$(sed 's/"/\\"/g' "$ZJ/name")
case "$2" in
  rename-pane) if [[ $3 == --help ]]; then echo "-p, --pane-id"; else printf '%s' "${!#}" >"$ZJ/name"; fi ;;
  undo-rename-pane) : >"$ZJ/name" ;;
  list-panes) echo "terminal_7  terminal  ${n:-$(cat "$ZJ/title")}" ;;
  dump-layout) printf 'layout {\n    pane command="bash"%s {\n        args "x" "--pane-id" "%s"\n    }\n}\n' "${n:+ name=\"$n\"}" "$(cat "$ZJ/pane")" ;;
esac
EOS
  chmod +x "$HOME/.local/bin/zellij"
  echo "$PID" >"$ZJ/pane"
}

@test "first run in a pane adds a pane id and starts a fixed conversation" {
  run "$WRAP" --model opus
  assert_success
  run cat "$ARGV_LOG"
  assert_output --regexp '^--session-id [0-9a-f-]{36} --model opus$'
  sid=${output#--session-id }
  sid=${sid%% *}
  run record
  assert_output "$sid"
}

@test "never adds permission flags of its own" {
  run "$WRAP"
  assert_success
  run cat "$ARGV_LOG"
  refute_output --partial dangerously
}

@test "restore resumes the pane's recorded conversation" {
  mkdir -p "$STATE"
  CONV=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
  echo "$CONV" >"$STATE/$PID"
  touch "$HOME/.claude/projects/p/$CONV.jsonl"
  run "$WRAP" --pane-id "$PID" --model opus
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--resume $CONV --model opus"
}

@test "restore of a pane started with --resume ID resumes the recorded one" {
  mkdir -p "$STATE"
  OLD=aaaaaaaa-bbbb-4ccc-8ddd-000000000001
  NEW=aaaaaaaa-bbbb-4ccc-8ddd-000000000002
  touch "$HOME/.claude/projects/p/$OLD.jsonl" "$HOME/.claude/projects/p/$NEW.jsonl"
  echo "$NEW" >"$STATE/$PID"
  run "$WRAP" --pane-id "$PID" --resume "$OLD"
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--resume $NEW"
}

@test "--resume ID in a new pane is wrapped and recorded" {
  OLD=aaaaaaaa-bbbb-4ccc-8ddd-000000000001
  touch "$HOME/.claude/projects/p/$OLD.jsonl"
  run "$WRAP" --resume "$OLD"
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--resume $OLD"
  run record
  assert_output "$OLD"
}

@test "a recorded conversation that no longer exists starts a new one" {
  mkdir -p "$STATE"
  echo aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee >"$STATE/$PID"
  run "$WRAP" --pane-id "$PID"
  assert_success
  run cat "$ARGV_LOG"
  assert_output --regexp '^--session-id [0-9a-f-]{36}$'
  refute_output --partial eeeeeeeeeeee
}

@test "--continue passes through and is not given a session id" {
  run "$WRAP" --continue
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--continue"
}

@test "print mode, subcommands and --version go straight to claude" {
  run "$WRAP" -p hi
  run "$WRAP" mcp list
  run "$WRAP" --version
  run cat "$ARGV_LOG"
  assert_output $'-p hi\nmcp list\n--version'
}

@test "outside zellij it is plain claude" {
  unset ZELLIJ
  run "$WRAP" --model opus
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--model opus"
  [ ! -d "$STATE" ] || [ -z "$(ls -A "$STATE")" ]
  export ZELLIJ=0
  unset AGENT_ZELLIJ_NO_TTY_CHECK
  run "$WRAP" piped
  run tail -n 1 "$ARGV_LOG"
  assert_output "piped"
}

@test "skips a non-executable claude stub earlier in PATH" {
  rm "$HOME/.local/bin/claude"
  mkdir -p "$BATS_TEST_TMPDIR/broken" "$BATS_TEST_TMPDIR/good"
  echo 'echo stub' >"$BATS_TEST_TMPDIR/broken/claude"
  printf '#!/usr/bin/env bash\nprintf "good %%s\\n" "$*" >>"$ARGV_LOG"\n' >"$BATS_TEST_TMPDIR/good/claude"
  chmod +x "$BATS_TEST_TMPDIR/good/claude"
  PATH="$BATS_TEST_TMPDIR/broken:$BATS_TEST_TMPDIR/good:$PATH" run "$WRAP" -p x
  assert_success
  run cat "$ARGV_LOG"
  assert_output "good -p x"
}

@test "no executable claude is a clear error" {
  rm "$HOME/.local/bin/claude"
  PATH=/usr/bin:/bin run "$WRAP"
  assert_failure
  assert_output --partial "cannot find an executable 'claude'"
}

@test "a malformed pane id is refused" {
  run "$WRAP" --pane-id ../../etc
  assert_failure
  assert_output --partial "bad --pane-id"
}

@test "a restore never sends the first prompt again" {
  mkdir -p "$STATE"
  CONV=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
  echo "$CONV" >"$STATE/$PID"
  touch "$HOME/.claude/projects/p/$CONV.jsonl"
  run "$WRAP" --pane-id "$PID" --model opus --allowedTools Bash Edit --dangerously-skip-permissions --fork-session "delete it all"
  assert_success
  run cat "$ARGV_LOG"
  assert_output "--resume $CONV --model opus --allowedTools Bash Edit --dangerously-skip-permissions"
}

@test "the first start does send the prompt" {
  run "$WRAP" --model opus "fix the bug"
  run cat "$ARGV_LOG"
  assert_output --regexp "^--session-id [0-9a-f-]{36} --model opus fix the bug\$"
}

@test "records of panes unused for months are kept" {
  mkdir -p "$STATE"
  echo aaaaaaaa-bbbb-4ccc-8ddd-000000000009 >"$STATE/99999999-2222-4333-8444-555555555555"
  touch -d '200 days ago' "$STATE/99999999-2222-4333-8444-555555555555"
  run "$WRAP"
  [ -f "$STATE/99999999-2222-4333-8444-555555555555" ]
}

@test "each agent is resumed its own way, with flags but not prompts" {
  local U=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
  agent codex
  mkdir -p "$HOME/.codex/sessions/2026/01/01"
  touch "$HOME/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-$U.jsonl"
  echo $U >"$AST/$PID"
  "$W" --pane-id $PID -c model=x --yolo "a prompt"
  agent opencode
  echo ses_abc123 >"$AST/$PID"
  "$W" --pane-id $PID "$BATS_TEST_TMPDIR" --prompt "a prompt" -m a/b
  agent gemini
  mkdir -p "$HOME/.gemini/tmp/p/chats"
  touch "$HOME/.gemini/tmp/p/chats/session-2026-01-01T00-00-aaaaaaaa.jsonl"
  echo $U >"$AST/$PID"
  "$W" --pane-id $PID -y -i "a prompt" -m pro
  agent pi
  mkdir -p "$HOME/.pi/agent/sessions/x"
  touch "$HOME/.pi/agent/sessions/x/2026_$U.jsonl"
  echo $U >"$AST/$PID"
  "$W" --pane-id $PID --model m @file "a prompt"
  agent grok
  mkdir -p "$HOME/.grok/sessions/x/$U"
  touch "$HOME/.grok/sessions/x/$U/summary.json"
  echo $U >"$AST/$PID"
  "$W" --pane-id $PID -m g "a prompt"
  agent omp
  mkdir -p "$HOME/.omp/agent/sessions/x"
  touch "$HOME/.omp/agent/sessions/x/2026_$U.jsonl"
  echo "$HOME/.omp/agent/sessions/x/2026_$U.jsonl" >"$AST/$PID"
  "$W" --pane-id $PID --auto-approve "a prompt"
  run cat "$ARGV_LOG"
  assert_output "resume $U -c model=x --yolo
--session ses_abc123 $BATS_TEST_TMPDIR -m a/b
--resume $U -y -m pro
--session $U --model m
--resume $U -m g
--resume $HOME/.omp/agent/sessions/x/2026_$U.jsonl --auto-approve"
}

@test "agents that accept an ID get one, older versions are left alone" {
  agent pi "--session-id <id>"
  "$W" --pane-id $PID
  agent gemini "no such flag"
  "$W" --pane-id $PID
  agent opencode "Session ID to continue, or to create if it does not exist"
  "$W" --pane-id $PID
  agent codex
  "$W" --pane-id $PID
  run cat "$ARGV_LOG"
  assert_line --index 0 --regexp '^--session-id [0-9a-f-]{36}$'
  assert_line --index 1 --regexp '^--session ses_[0-9a-f]{26}$'
  assert_equal "${#lines[@]}" 2
}

@test "codex resume and subcommands" {
  agent codex
  "$W" --pane-id $PID resume --last --yolo
  "$W" exec "do it"
  "$W" --pane-id $PID fork abc
  run cat "$ARGV_LOG"
  assert_output "resume --last --yolo
exec do it
fork abc"
}

@test "agent-zellij AGENT works like AGENT-zellij; unknown agents are refused" {
  agent codex
  ln -sf "$WRAP" "$BATS_TEST_TMPDIR/agent-zellij"
  run "$BATS_TEST_TMPDIR/agent-zellij" codex --yolo
  assert_success
  run cat "$ARGV_LOG"
  assert_output -- "--yolo"
  run "$BATS_TEST_TMPDIR/agent-zellij" vim
  assert_failure
  assert_output --partial "unknown agent 'vim'"
}

@test "an agent from a PATH only the first shell had is still found" {
  rm "$HOME/.local/bin/claude"
  mkdir -p "$BATS_TEST_TMPDIR/nvm"
  printf '#!/bin/sh\necho nvm >>"$ARGV_LOG"\n' >"$BATS_TEST_TMPDIR/nvm/claude"
  chmod +x "$BATS_TEST_TMPDIR/nvm/claude"
  PATH="/usr/bin:/bin:$BATS_TEST_TMPDIR/nvm" run "$WRAP" --pane-id "$PID"
  assert_success
  PATH=/usr/bin:/bin run "$WRAP" --pane-id "$PID"
  assert_success
  run cat "$ARGV_LOG"
  assert_output $'nvm\nnvm'
}

# ── pane names ────────────────────────────────────────────────────────

# titled_grok TITLE — a grok conversation with TITLE, already recorded.
titled_grok() {
  local U=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
  mkdir -p "$HOME/.grok/sessions/x/$U"
  printf '{"generated_title": "%s"}' "$1" >"$HOME/.grok/sessions/x/$U/summary.json"
  echo $U >"$AST/$PID"
  # grok publishes pid → conversation; ours is whatever child runs.
  cat >"$HOME/.local/bin/grok" <<EOS
#!/usr/bin/env bash
printf '[\n{\n"session_id": "$U",\n"pid": %s,\n}]' \$\$ >"$HOME/.grok/active_sessions.json"
sleep 4
EOS
}

@test "the pane is named after the conversation, and back at the shell it is not" {
  agent grok
  fake_zellij
  titled_grok 'Fix \"login\" bug'
  run "$W" --pane-id $PID
  assert_success
  run cat "$AST/$PID.name"
  assert_output 'Fix "login" bug'
  run cat "$ZJ/log"
  assert_output --partial 'rename-pane -p 7 -- Fix "login" bug'
  run cat "$ZJ/name"
  assert_output ""
}

@test "a name you gave the pane is never replaced" {
  agent grok
  fake_zellij
  titled_grok "Auto title"
  printf mine >"$ZJ/name"
  run "$W" --pane-id $PID
  run cat "$ZJ/name"
  assert_output mine
}

@test "--pane-titles looks up titles for panes that were never named" {
  agent grok
  titled_grok "From the store"
  run bash "$WRAP" --help
  ln -sf "$WRAP" "$BATS_TEST_TMPDIR/agent-zellij"
  run bash "$BATS_TEST_TMPDIR/agent-zellij" --pane-titles <<<"grok $PID"
  assert_output "grok"$'\t'"$PID"$'\t'"From the store"
}

# ── two panes in one directory ────────────────────────────────────────

# load_functions — the script's functions without running it.
load_functions() {
  sed '$d' "$REPO/agent-zellij.sh" >"$BATS_TEST_TMPDIR/fn.sh"
  source "$BATS_TEST_TMPDIR/fn.sh"
  set +u +o pipefail
}

@test "with a neighbour in the same directory only a matching title counts" {
  load_functions
  A=aaaaaaaa-bbbb-4ccc-8ddd-00000000000a B=aaaaaaaa-bbbb-4ccc-8ddd-00000000000b
  AGENT=codex ref="" named="" peeked="" taken=" "
  candidates() { printf '%s\tFix login\n%s\tWrite docs\n' $B $A; }
  other_panes() { taken=" " neighbours=1; }
  terminal_title() { REPLY="Write docs | proj"; }
  now_ref=""
  guess_ref
  [ "$now_ref" = $A ]
  terminal_title() { REPLY="proj"; }
  now_ref="" peeked=""
  run guess_ref
  assert_failure
}

@test "alone in a directory the latest conversation is the pane's; taken ones are skipped" {
  load_functions
  A=aaaaaaaa-bbbb-4ccc-8ddd-00000000000a B=aaaaaaaa-bbbb-4ccc-8ddd-00000000000b
  AGENT=codex ref="" named="" peeked="" now_ref=""
  candidates() { printf '%s\tx\n%s\ty\n' $B $A; }
  other_panes() { taken=" $B " neighbours=0; }
  guess_ref
  [ "$now_ref" = $A ]
}
