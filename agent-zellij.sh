#!/usr/bin/env bash
# agent-zellij — run an AI coding agent so its Zellij pane comes back with
# the same conversation AND the same name after Zellij resurrects the
# session (reboot, `zellij attach` of an exited session, zellij-jolt).
#
# Installed once and symlinked as claude-zellij, omp-zellij, opencode-zellij,
# codex-zellij, gemini-zellij, pi-zellij and grok-zellij; the name it is
# called by picks the agent (`agent-zellij AGENT …` works too).
#
# Conversation: the pane gets an ID baked into this script's own command
# line. Zellij saves that command line and runs it again on restore. The ID
# maps to a file holding the pane's conversation, which is resumed.
#
# Name: agents set the terminal title, which Zellij shows but never saves;
# it only saves names given with rename-pane. So the conversation's title is
# also set as the pane's name. A name you gave the pane yourself always wins.
#
# The agent runs as a normal foreground child talking to the terminal
# directly; this script never reads your input or the agent's output. It adds
# no flags of its own beyond the ones that pick the conversation.
#
# Bundled with zellij-jolt. Must run on bash 3.2 (stock macOS). Env, with
# AGENT upper-cased (CLAUDE_ZELLIJ_BIN, CODEX_ZELLIJ_BIN, …):
#   AGENT_ZELLIJ_BIN        the agent binary to run
#   AGENT_ZELLIJ_STATE      state dir (default ~/.local/share/AGENT-zellij)
#   AGENT_ZELLIJ_KEEP_DAYS  drop records unused this long (default 365)
#   JOLT_PANE_NAMES=off     don't name panes after the conversation
set -uo pipefail

UUID_RE='^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$'
AGENTS="claude omp opencode codex gemini pi grok"
TAB=$'\t'
NAME_MAX=60

die() {
    printf '%s-zellij: %s\n' "${AGENT:-agent}" "$*" >&2
    exit 1
}

# ── Small helpers ───────────────────────────────────────────────────────

upper() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

new_uuid() {
    if [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    elif command -v uuidgen >/dev/null 2>&1; then
        uuidgen | tr 'A-F' 'a-f'
    else
        od -An -N16 -tx1 /dev/urandom | tr -d ' \n' |
            sed -E 's/(.{8})(.{4})(.{4})(.{4})(.{12})/\1-\2-\3-\4-\5/'
    fi
}

# new_id — a conversation ID in the agent's own format.
new_id() {
    if [[ $AGENT == opencode ]]; then
        # Its own IDs count down with time, so that newer ones sort first.
        printf 'ses_%012x%s\n' "$((~($(date +%s) * 1000 * 4096 + 1) & 0xffffffffffff))" \
            "$(new_uuid | tr -d '-' | cut -c1-14)"
    else
        new_uuid
    fi
}

# valid_ref REF — looks like something we may have recorded for $AGENT.
valid_ref() {
    case "$AGENT" in
        omp) [[ $1 == /*.jsonl ]] ;;
        opencode) [[ $1 =~ ^ses_[A-Za-z0-9]+$ ]] ;;
        *) [[ $1 =~ $UUID_RE ]] ;;
    esac
}

# first_line FILE — its first line in REPLY (no fork).
first_line() {
    REPLY=""
    [[ -r $1 ]] && IFS= read -r REPLY <"$1"
    [[ -n $REPLY ]]
}

# json_str KEY TEXT — the first string value of "KEY" in TEXT, in REPLY.
json_str() {
    local re="\"$1\" *: *\"(([^\"\\\\]|\\\\.)*)\"" bs=$'\\'
    REPLY=""
    [[ $2 =~ $re ]] || return 1
    REPLY=${BASH_REMATCH[1]}
    if [[ $REPLY == *"$bs"* ]]; then
        REPLY=${REPLY//"$bs$bs"/$'\x01'}
        REPLY=${REPLY//"$bs\""/\"}
        REPLY=${REPLY//"$bs/"//}
        REPLY=${REPLY//"$bs"[nrtbf]/ }
        REPLY=${REPLY//$'\x01'/$bs}
    fi
    [[ -n $REPLY ]]
}

# clean_title TEXT — a one-line pane name of at most NAME_MAX chars in REPLY.
clean_title() {
    local t=${1//[[:cntrl:]]/ }
    while [[ $t == *"  "* ]]; do t=${t//"  "/ }; done
    t=${t# }
    t=${t% }
    ((${#t} > NAME_MAX)) && t="${t:0:NAME_MAX-1}…"
    REPLY=$t
    [[ -n $t ]]
}

# put FILE TEXT — replace FILE atomically (a reader or a power cut never
# sees half a record).
put() {
    printf '%s\n' "$2" >"$1.tmp.$$" 2>/dev/null && mv -f "$1.tmp.$$" "$1" 2>/dev/null
}

# children PID — its child processes. /proc first: minimal distros have no
# pgrep, macOS has no /proc.
children() {
    cat "/proc/$1/task/$1/children" 2>/dev/null || pgrep -P "$1" 2>/dev/null
}

boot_id() {
    REPLY=-
    [[ -r /proc/sys/kernel/random/boot_id ]] && IFS= read -r REPLY </proc/sys/kernel/random/boot_id
}

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1
}

# ── The agent ───────────────────────────────────────────────────────────

# agent_init NAME — settings for one agent; fails for unknown ones.
agent_init() {
    local up v
    case " $AGENTS " in *" $1 "*) ;; *) return 1 ;; esac
    AGENT=$1
    up=$(upper "$AGENT")
    v="${up}_ZELLIJ_BIN"
    WANT_BIN=${!v:-}
    v="${up}_ZELLIJ_STATE"
    STATE_DIR=${!v:-${XDG_DATA_HOME:-$HOME/.local/share}/$AGENT-zellij}
    v="${up}_ZELLIJ_KEEP_DAYS"
    KEEP_DAYS=${!v:-365}
    [[ $KEEP_DAYS =~ ^[0-9]+$ ]] || KEEP_DAYS=365
    case "$AGENT" in
        claude) HOME_DIR=${CLAUDE_CONFIG_DIR:-$HOME/.claude} ;;
        omp) HOME_DIR=${PI_CODING_AGENT_DIR:-$HOME/.omp/agent} ;;
        pi) HOME_DIR=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent} ;;
        codex) HOME_DIR=${CODEX_HOME:-$HOME/.codex} ;;
        gemini) HOME_DIR=${GEMINI_CLI_HOME:-$HOME}/.gemini ;;
        grok) HOME_DIR=${GROK_HOME:-$HOME/.grok} ;;
        opencode) HOME_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/opencode ;;
    esac
}

# path_add DIR — append DIR to PATH when it exists and is missing.
path_add() {
    [[ -d $1 && $1 != *:* ]] || return 0
    case ":$PATH:" in *":$1:"*) ;; *) PATH="$PATH:$1" ;; esac
}

# find_agent — the real agent binary in AGENT_BIN. Only executable files
# count (a broken npm install can leave a non-executable stub that fails
# with "permission denied"), and never this wrapper.
find_agent() {
    local c d ifs=$IFS
    local -a dirs
    for c in "$WANT_BIN" "$HOME/.local/bin/$AGENT"; do
        [[ -n $c && -f $c && -x $c && ! $c -ef $SELF ]] && { AGENT_BIN=$c; return 0; }
    done
    IFS=: read -r -a dirs <<<"$PATH"
    IFS=$ifs
    for d in "${dirs[@]}" "$HOME/.claude/local" "$HOME/.opencode/bin" "$HOME/.grok/bin" \
        "$HOME/.bun/bin" "$HOME/.npm-global/bin" "$HOME/.local/share/pnpm" \
        "$HOME/.volta/bin" /opt/homebrew/bin /usr/local/bin; do
        c="${d:-.}/$AGENT"
        [[ -f $c && -x $c && ! $c -ef $SELF ]] && { AGENT_BIN=$c; return 0; }
    done
    return 1
}

# agent_help_has TEXT — does `AGENT --help` mention TEXT? Asking takes up to
# half a second, so the answer is cached until the binary changes.
agent_help_has() {
    local cache="$STATE_DIR/.help" key line
    # shellcheck disable=SC2012  # size and date in one portable call
    key="$AGENT_BIN $(ls -lnL "$AGENT_BIN" 2>/dev/null | tr -s ' ')"
    if ! first_line "$cache" || [[ $REPLY != "$key" ]]; then
        { printf '%s\n' "$key"; "$AGENT_BIN" --help </dev/null 2>&1; } >"$cache.tmp.$$" 2>/dev/null
        mv -f "$cache.tmp.$$" "$cache" 2>/dev/null
    fi
    while IFS= read -r line; do
        [[ $line == *"$1"* ]] && return 0
    done <"$cache"
    return 1
}

# is_direct ARGS… — uses with no conversation to keep: print mode,
# subcommands, --help. These go straight to the agent.
is_direct() {
    local a first="" cmds="" flags="-h --help -v --version"
    case "$AGENT" in
        claude)
            cmds="agents attach auth auto-mode config doctor gateway import install logs mcp migrate-installer plugin plugins project respawn rm setup-token stop ultrareview update upgrade"
            flags+=" -p --print --bg --background --cloud --desktop --teleport --no-session-persistence"
            ;;
        omp)
            cmds="acp agents auth-broker auth-gateway bench browser-relay cleanse commit completions compress config dry-balance gallery gc git grep grievances if-bench images install join models plugin ps read render say search setup share shell ssh stats tiny-models token ttsr update usage worktree"
            flags+=" -p --print --mode --export --no-session --alias"
            ;;
        pi)
            cmds="install remove uninstall update list config auth mcp"
            flags+=" -p --print --mode --export --no-session --list-models"
            ;;
        codex)
            cmds="agents exec e review login logout mcp mcp-server plugin app app-server remote-control completion update doctor sandbox debug apply a queue archive delete migrate-rollouts migrate-nfs-db unarchive cloud exec-server features help"
            flags="-h --help -V --version --cloud --remote"
            ;;
        opencode)
            cmds="completion acp api mcp attach run debug providers auth agent upgrade update uninstall serve service web models stats export import github pr session plugin db mini reload machine pair"
            flags+=" --mini --completions"
            ;;
        gemini)
            cmds="mcp extensions extension skills skill hooks hook gemma models"
            flags+=" -p --prompt -l --list-extensions --list-models --list-sessions --delete-session --acp --experimental-acp -o --output-format"
            ;;
        grok)
            cmds="agent completions dashboard export help import inspect leader login logout mcp memory models plugin sessions setup ssh trace update version worktree"
            flags+=" -p --single --prompt-file --prompt-json --output-format"
            ;;
    esac
    for a in "$@"; do
        [[ $a == -- ]] && break
        if [[ $a == -* ]]; then
            case " $flags " in *" ${a%%=*} "*) return 0 ;; esac
        elif [[ -z $first ]]; then
            first=$a
            case " $cmds " in *" $a "*) return 0 ;; esac
        fi
    done
    return 1
}

# flag_kind FLAG — how parse_args treats FLAG, in KIND:
#   resume    picks a conversation, optional ID      pick    same, value required
#   newid     sets the new conversation's ID         cont    "continue the last one"
#   once      only for the first start, no value     oncev   same, with a value
#   oncew     same, optional value                   bool    no value
#   multi     values up to the next flag             value   anything else (one value)
flag_kind() {
    KIND=value
    case "$AGENT:$1" in
        claude:-r | claude:--resume | omp:-r | omp:--resume | grok:-r | grok:--resume | gemini:-r | gemini:--resume) KIND=resume ;;
        pi:-r | pi:--resume) KIND=cont ;;
        pi:--session | opencode:-s | opencode:--session) KIND=pick ;;
        claude:--session-id | pi:--session-id | gemini:--session-id | grok:-s | grok:--session-id) KIND=newid ;;
        codex:-c) ;; # codex -c is --config
        *:-c | *:--continue) KIND=cont ;;
        claude:--fork-session | opencode:--fork) KIND=once ;;
        pi:--fork | claude:--from-pr | omp:--from-claude | omp:--from-codex | gemini:--session-file) KIND=oncev ;;
        opencode:--prompt | gemini:-i | gemini:--prompt-interactive) KIND=oncev ;;
        claude:-w | claude:--worktree | gemini:-w | gemini:--worktree | grok:-w | grok:--worktree) KIND=oncew ;;
        codex:--worktree) KIND=once ;;
        claude:--add-dir | claude:--allowedTools | claude:--allowed-tools | claude:--disallowedTools | claude:--disallowed-tools | claude:--tools | claude:--mcp-config | claude:--betas | claude:--file) KIND=multi ;;
        codex:-i | codex:--image) KIND=multi ;;
        gemini:--policy | gemini:--admin-policy | gemini:--allowed-mcp-server-names | gemini:--allowed-tools | gemini:-e | gemini:--extensions | gemini:--include-directories) KIND=multi ;;
        opencode:--cors) KIND=multi ;;
        *:--dangerously* | *:--allow-dangerously* | *:--no-* | *:--verbose) KIND=bool ;;
        claude:--ide | claude:--chrome | claude:--brief | claude:--bare | claude:--safe-mode | claude:--restricted | claude:--strict-mcp-config | claude:--ax-screen-reader | claude:--disable-slash-commands | claude:--tmux) KIND=bool ;;
        omp:--auto-approve | omp:--yolo | omp:--advisor | omp:--hide-thinking | omp:--allow-home | omp:--prewalk | omp:--plan-yolo | omp:--external-thinking) KIND=bool ;;
        pi:-a | pi:--approve | pi:-na | pi:-nt | pi:-nbt | pi:-ne | pi:-ns | pi:-np | pi:-nc | pi:--offline) KIND=bool ;;
        codex:--yolo | codex:--full-auto | codex:--oss | codex:--search | codex:--approve-for-me | codex:--strict-config) KIND=bool ;;
        gemini:-y | gemini:--yolo | gemini:-s | gemini:--sandbox | gemini:-d | gemini:--debug | gemini:--skip-trust | gemini:--screen-reader) KIND=bool ;;
        opencode:--auto | opencode:--pure | opencode:--print-logs | opencode:--standalone | opencode:--mdns) KIND=bool ;;
        grok:--always-approve | grok:--check | grok:--debug | grok:--disable-web-search | grok:--experimental-memory | grok:--oauth | grok:--restore-code | grok:--todo-gate | grok:--verbatim) KIND=bool ;;
    esac
}

# parse_args ARGS… — split the command line into
#   first[]  what a first start passes on (minus conversation choices)
#   again[]  what a restore passes on: also minus prompts and one-off flags,
#            so a restore never submits your first prompt a second time
#   pick[]   conversation choices we can't resolve to an ID ourselves
#   want_id  the conversation ID asked for, if any
parse_args() {
    local tok flag val has expect="" npos=0 sub=""
    first=() again=() pick=() want_id=""
    while (($#)); do
        tok=$1
        shift
        if [[ $tok == -- ]]; then
            first+=(-- "$@")
            break
        fi
        if [[ $tok != -?* ]]; then
            case "$expect" in
                value | multi)
                    first+=("$tok")
                    again+=("$tok")
                    [[ $expect == multi ]] || expect=""
                    continue
                    ;;
                once)
                    first+=("$tok")
                    expect=""
                    continue
                    ;;
            esac
            # Positionals: `codex resume|fork [ID]`, opencode's project
            # directory, otherwise a prompt.
            npos=$((npos + 1))
            if [[ $AGENT == codex && $npos == 1 && ($tok == resume || $tok == fork) ]]; then
                sub=$tok
                pick=("$tok")
            elif [[ -n $sub && $npos == 2 ]]; then
                if [[ $sub == resume && $tok =~ $UUID_RE ]]; then
                    want_id=$tok
                    pick=()
                else
                    pick+=("$tok")
                fi
            elif [[ $AGENT == opencode && $npos == 1 ]]; then
                first+=("$tok")
                again+=("$tok")
                project_dir=$tok
            else
                first+=("$tok")
            fi
            continue
        fi
        expect=""
        flag=${tok%%=*}
        val="" has=0
        [[ $tok == --*=* ]] && { val=${tok#*=}; has=1; }
        if [[ -n $sub && ($flag == --last || $flag == --all || $flag == --include-non-interactive) ]]; then
            pick+=("$tok")
            continue
        fi
        flag_kind "$flag"
        case "$KIND" in
            resume | pick | newid)
                if ((!has)) && (($#)) && [[ $1 != -* ]] && { [[ $KIND != resume ]] || resumable_arg "$1"; }; then
                    val=$1
                    has=1
                    shift
                fi
                if ((has)) && as_ref "$val"; then
                    want_id=$REPLY
                    pick=()
                elif [[ $KIND != newid ]]; then
                    pick=("$flag")
                    ((has)) && pick+=("$val")
                fi
                ;;
            cont) pick=("$tok") ;;
            once) first+=("$tok") ;;
            oncev | oncew)
                first+=("$tok")
                ((has)) || expect=once
                ;;
            bool)
                first+=("$tok")
                again+=("$tok")
                ;;
            *)
                first+=("$tok")
                again+=("$tok")
                ((has)) || expect=$KIND
                ;;
        esac
    done
}

# resumable_arg WORD — is WORD the value of an optional-value --resume, not
# a prompt after it? Claude and grok take IDs (claude also search terms).
resumable_arg() {
    case "$AGENT" in
        gemini) [[ $1 == latest || $1 =~ ^[0-9]+$ || $1 =~ $UUID_RE ]] ;;
        omp) return 0 ;;
        *) [[ $1 =~ $UUID_RE || $1 != *" "* ]] ;;
    esac
}

# as_ref ID — turn an ID given on the command line into a record in REPLY.
as_ref() {
    local f
    REPLY=$1
    if [[ $AGENT == omp && $1 != /* ]]; then
        [[ -n $1 && $1 != *[!0-9A-Fa-f-]* ]] || return 1
        for f in "$HOME_DIR"/sessions/*/*_"$1"*.jsonl; do
            [[ -f $f ]] && { REPLY=$f; return 0; }
        done
        return 1
    fi
    valid_ref "$1"
}

# ── Conversation stores ─────────────────────────────────────────────────

# ref_file REF — the transcript of conversation REF in REPLY, if it exists.
ref_file() {
    local f id=$1
    local -a c=()
    REPLY=""
    case "$AGENT" in
        claude) c=("$HOME_DIR"/projects/*/"$id.jsonl") ;;
        omp) c=("$id") ;;
        codex) c=("$HOME_DIR"/sessions/*/*/*/rollout-*-"$id".jsonl*) ;;
        pi) c=("$HOME_DIR"/sessions/*/*_"$id.jsonl" ${PI_CODING_AGENT_SESSION_DIR:+"$PI_CODING_AGENT_SESSION_DIR"/*"$id.jsonl"}) ;;
        gemini) c=("$HOME_DIR"/tmp/*/chats/session-*-"${id:0:8}".json*) ;;
        grok) c=("$HOME_DIR"/sessions/*/"$id"/summary.json) ;;
    esac
    for f in ${c[@]+"${c[@]}"}; do
        [[ -f $f ]] && { REPLY=$f; return 0; }
    done
    return 1
}

# oc_sql SQL — run SQL on opencode's database, tab-separated. 2.x keeps
# conversations in session_v2, 1.x in session; @T becomes the right one.
oc_sql() {
    local db="$HOME_DIR/opencode.db" t
    [[ -f $db ]] || return 1
    for t in session_v2 session; do
        if command -v sqlite3 >/dev/null 2>&1; then
            sqlite3 -readonly -separator "$TAB" -cmd '.timeout 500' "$db" "${1//@T/$t}" 2>/dev/null </dev/null && return 0
        elif command -v python3 >/dev/null 2>&1; then
            python3 -I -c 'import sqlite3,sys
c=sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True,timeout=0.5)
for r in c.execute(sys.argv[2]): print("\t".join("" if v is None else str(v) for v in r))' \
                "$db" "${1//@T/$t}" 2>/dev/null </dev/null && return 0
        else
            return 1
        fi
    done
    return 1
}

# ref_exists REF — can REF still be resumed?
ref_exists() {
    local n
    if [[ $AGENT == opencode ]]; then
        # Without a way to look, trust the record.
        n=$(oc_sql "select count(*) from @T where id='$1'") || return 0
        [[ $n != 0 ]]
        return
    fi
    ref_file "$1"
}

# first_prompt FILE — the first thing the user typed, from a jsonl/json
# transcript whose user messages match the agent's shape.
first_prompt() {
    local line n=0
    REPLY=""
    while IFS= read -r line && ((n++ < 60)); do
        case "$AGENT" in
            codex) [[ $line == *'"type":"user_message"'* ]] && json_str message "$line" && return 0 ;;
            pi) [[ $line == *'"role":"user"'* ]] && json_str text "$line" && return 0 ;;
            gemini)
                [[ $line == *'"type":"user"'* && $line != *'<session_context>'* ]] &&
                    { json_str text "$line" || json_str content "$line"; } && return 0
                ;;
        esac
    done <"$1"
    REPLY=""
    return 1
}

# ref_title REF — the conversation's title in REPLY, from the agent's store.
ref_title() {
    local f l
    if [[ $AGENT == opencode ]]; then
        REPLY=$(oc_sql "select title from @T where id='$1'") || REPLY=""
        [[ $REPLY == "New session - "* ]] && REPLY=""
        [[ -n $REPLY ]]
        return
    fi
    ref_file "$1" || return 1
    f=$REPLY
    case "$AGENT" in
        claude)
            l=$(grep -aE '^\{"type":"(ai|custom)-title"' "$f" 2>/dev/null | tail -n 1)
            json_str customTitle "$l" || json_str aiTitle "$l"
            ;;
        omp) first_line "$f" && json_str title "$REPLY" ;;
        codex)
            l=$(grep -F "\"$1\"" "$HOME_DIR/session_index.jsonl" 2>/dev/null | tail -n 1)
            json_str thread_name "$l" || first_prompt "$f"
            ;;
        pi)
            l=$(grep -F '"type":"session_info"' "$f" 2>/dev/null | tail -n 1)
            json_str name "$l" || first_prompt "$f"
            ;;
        gemini)
            l=$(grep -oE '"summary": *"([^"\\]|\\.)*"' "$f" 2>/dev/null | tail -n 1)
            json_str summary "$l" || first_prompt "$f"
            ;;
        grok)
            l=$(<"$f")
            json_str generated_title "$l" || json_str session_summary "$l"
            ;;
    esac
}

# ── Which conversation is this pane in? ─────────────────────────────────

# exact_ref — for agents that publish "process or terminal → conversation".
# Sets now_ref (and now_title when it comes for free).
exact_ref() {
    local l a f
    case "$AGENT" in
        claude)
            [[ -r $HOME_DIR/sessions/$child.json ]] || return 1
            IFS= read -r -d '' l <"$HOME_DIR/sessions/$child.json"
            json_str sessionId "$l" || return 1
            now_ref=$REPLY
            # "derived" names are placeholders like "myrepo-a3".
            [[ $l == *'"nameSource":"derived"'* ]] || { json_str name "$l" && now_title=$REPLY; }
            ;;
        omp)
            for f in "$HOME_DIR"/terminal-sessions/"$tty_key" \
                "$HOME"/.omp/profiles/*/agent/terminal-sessions/"$tty_key" \
                "${XDG_STATE_HOME:-$HOME/.local/state}"/omp/terminal-sessions/"$tty_key"; do
                # Terminals are reused: ignore what an earlier omp left there.
                [[ -f $f && ! $f -ot $run_file ]] || continue
                { IFS= read -r _ && IFS= read -r now_ref; } <"$f"
            done
            ;;
        grok)
            a=""
            [[ -r $HOME_DIR/active_sessions.json ]] || return 1
            while IFS= read -r l; do
                json_str session_id "$l" && a=$REPLY
                [[ $l =~ \"pid\":\ *([0-9]+) && ${BASH_REMATCH[1]} == "$child" ]] && { now_ref=$a; break; }
            done <"$HOME_DIR/active_sessions.json"
            ;;
        codex)
            # Older codex keeps the transcript open itself. Newer ones hand
            # it to a daemon shared by every codex, which says nothing about
            # this pane: only look at processes on our own terminal.
            for a in $(ps -o pid= -t "$tty_name" 2>/dev/null); do
                if [[ -d /proc/$a/fd ]]; then
                    l=$(ls -l "/proc/$a/fd" 2>/dev/null)
                elif command -v lsof >/dev/null 2>&1; then
                    l=$(lsof -p "$a" -Fn 2>/dev/null)
                else
                    continue
                fi
                l=$(grep -oE 'rollout-[^/ ]*\.jsonl' <<<"$l" | sort | tail -n 1)
                [[ -n $l ]] || continue
                l=${l%.jsonl}
                now_ref=${l: -36}
            done
            ;;
    esac
    [[ -n $now_ref ]] && valid_ref "$now_ref"
}

# candidates — for the rest: conversations of this directory used since the
# pane started, most recent first, as REF<TAB>TITLE lines.
candidates() {
    local f l dir=${work_dir//\'/\'\'}
    case "$AGENT" in
        opencode)
            [[ $HOME_DIR/opencode.db -nt $scan_file || $HOME_DIR/opencode.db-wal -nt $scan_file ]] || return 0
            : >"$scan_file"
            oc_sql "select id,replace(title,char(9),' ') from @T where directory='$dir' and parent_id is null and time_updated>=${started}000 order by time_updated desc limit 12"
            return
            ;;
        codex) f="$HOME_DIR/sessions" ;;
        pi) f=${PI_CODING_AGENT_SESSION_DIR:-$HOME_DIR/sessions} ;;
        gemini) f="$HOME_DIR/tmp" ;;
        *) return 0 ;;
    esac
    [[ -d $f ]] || return 0
    # shellcheck disable=SC2016  # expanded by that sh
    find "$f" -type f -name '*.json*' -newer "$run_file" -print0 2>/dev/null |
        xargs -0 sh -c '[ $# -eq 0 ] || ls -t1d "$@"' _ 2>/dev/null | while IFS= read -r f; do
        first_line "$f" || continue
        l=$REPLY
        case "$AGENT" in
            codex)
                [[ $l == *'"type":"session_meta"'* && $l == *"\"cwd\":\"$work_dir\""* && $l != *'"subagent"'* && $l != *'"originator":"codex_exec"'* ]] || continue
                json_str id "$l"
                ;;
            pi)
                [[ $l == *'"type":"session"'* && $l == *"\"cwd\":\"$work_dir\""* ]] || continue
                json_str id "$l"
                ;;
            gemini)
                [[ $f == */chats/session-* && $l != *'"kind":"subagent"'* ]] || continue
                if [[ -f ${f%/chats/*}/.project_root ]]; then
                    first_line "${f%/chats/*}/.project_root"
                    [[ $REPLY == "$work_dir" ]] || continue
                else
                    [[ $f == */"$(printf '%s' "$work_dir" | sha256)"/chats/* ]] || continue
                fi
                [[ $l == *sessionId* ]] || l=$(head -c 400 "$f")
                json_str sessionId "$l"
                ;;
        esac
        l=$REPLY
        valid_ref "$l" || continue
        ref_title "$l" || REPLY=""
        printf '%s\t%s\n' "$l" "${REPLY//$TAB/ }"
    done
}

# other_panes — live panes of the same agent: conversations they hold in
# taken (space-separated); neighbours counts those in our directory.
other_panes() {
    local f pid boot cwd id b
    taken=" " neighbours=0
    boot_id
    b=$REPLY
    for f in "$STATE_DIR"/*.run; do
        [[ -f $f && $f != "$run_file" ]] || continue
        IFS="$TAB" read -r pid boot cwd <"$f"
        [[ $boot == "$b" && $pid =~ ^[0-9]+$ ]] || continue
        kill -0 "$pid" 2>/dev/null || continue
        first_line "${f%.run}" && { id=$REPLY; taken+="$id "; }
        [[ $cwd == "$work_dir" ]] && neighbours=$((neighbours + 1))
    done
}

# guess_ref — pick this pane's conversation among the candidates. A pane
# alone in its directory owns the most recent one. With neighbours, only the
# terminal title can tell them apart; no match means no answer yet, since a
# wrong guess would restore somebody else's conversation.
guess_ref() {
    local list id title top="" top_title="" want
    list=$(candidates)
    [[ -n $list ]] || return 1
    other_panes
    while IFS="$TAB" read -r id title; do
        [[ $taken == *" $id "* ]] && continue
        top=$id top_title=$title
        break
    done <<<"$list"
    [[ -n $top ]] || return 1
    if [[ $top == "$ref" ]] || ((neighbours == 0)); then
        now_ref=$top now_title=$top_title
        return 0
    fi
    # Lifting our name to read the terminal title shows for an instant: only
    # do it when there is something new to decide.
    [[ -z $named || $list != "$peeked" ]] || return 1
    peeked=$list
    terminal_title || return 1
    want=$REPLY
    while IFS="$TAB" read -r id title; do
        [[ $taken == *" $id "* || -z $title || $title == "New session - "* ]] && continue
        if [[ $want == *"${title:0:24}"* ]]; then
            now_ref=$id now_title=$title
            return 0
        fi
    done <<<"$list"
    return 1
}

# ── The pane's name ─────────────────────────────────────────────────────

# can_name — zellij can rename a pane that isn't focused (0.44+).
can_name() {
    [[ ${JOLT_PANE_NAMES:-on} != off && -n ${ZELLIJ:-} && ${ZELLIJ_PANE_ID:-} =~ ^[0-9]+$ ]] || return 1
    if [[ -z ${NAMING:-} ]]; then
        NAMING=no
        [[ $(zellij action rename-pane --help 2>/dev/null) == *--pane-id* ]] && NAMING=yes
    fi
    [[ $NAMING == yes ]]
}

# saved_name — the name Zellij would save for this pane, in REPLY (empty
# when it has none). Found by our pane ID in the session's layout.
saved_name() {
    local line prev="" re='[[:space:]]name="(([^"\\]|\\.)*)"' bs=$'\\'
    REPLY=""
    while IFS= read -r line; do
        if [[ $line == *"\"$pane_id\""* ]]; then
            if [[ $prev =~ $re ]]; then
                REPLY=${BASH_REMATCH[1]//"$bs\""/\"}
                REPLY=${REPLY//"$bs$bs"/$bs}
            fi
            return 0
        fi
        [[ $line == *pane* ]] && prev=$line
    done < <(zellij action dump-layout 2>/dev/null)
    return 1
}

shown_title() {
    REPLY=$(zellij action list-panes 2>/dev/null |
        sed -n "s/^terminal_$ZELLIJ_PANE_ID  *terminal  *//p")
    [[ -n $REPLY ]]
}

# terminal_title — the title the agent itself set. A pane name hides it, so
# ours is lifted for a moment; a name you gave the pane is never touched.
terminal_title() {
    can_name || return 1
    saved_name || return 1
    if [[ -z $REPLY ]]; then
        shown_title
    elif [[ $REPLY == "$named" ]]; then
        zellij action undo-rename-pane -p "$ZELLIJ_PANE_ID" >/dev/null 2>&1
        shown_title
        local t=$REPLY
        zellij action rename-pane -p "$ZELLIJ_PANE_ID" -- "$named" >/dev/null 2>&1
        REPLY=$t
        [[ -n $t ]]
    else
        return 1
    fi
}

# name_pane TITLE — name the pane after the conversation, unless you named
# it yourself.
name_pane() {
    clean_title "$1" || return 0
    local title=$REPLY
    # After a restore, make sure the layout really kept our name.
    if [[ -n $named && -z $checked ]] && can_name && saved_name; then
        checked=1
        [[ -n $REPLY ]] || named=""
    fi
    [[ $title != "$named" ]] || return 0
    [[ $title != "$refused" ]] || return 0
    can_name || return 0
    saved_name || return 0
    if [[ -n $REPLY && $REPLY != "$named" && $REPLY != "$title" ]]; then
        refused=$title
        return 0
    fi
    zellij action rename-pane -p "$ZELLIJ_PANE_ID" -- "$title" >/dev/null 2>&1 || return 0
    named=$title refused=""
    put "$name_file" "$named"
}

# ── Watcher ─────────────────────────────────────────────────────────────

# watch WRAPPER_PID — follow the pane's conversation (/new, /resume, /clear,
# …) and its title until the wrapper is gone.
watch() {
    local wrapper=$1 p me n=0 now_ref now_title child="" ref="" refused="" peeked="" seen="" checked=""
    local taken neighbours
    # bash 3.2 has no BASHPID.
    me=$(exec sh -c 'echo $PPID')
    first_line "$ref_file_" && ref=$REPLY
    while sleep 2 && kill -0 "$wrapper" 2>/dev/null; do
        n=$((n + 1))
        if [[ -z $child ]] || ! kill -0 "$child" 2>/dev/null; then
            child=""
            for p in $(children "$wrapper"); do
                [[ $p == "$me" ]] || child=$p
            done
            [[ -n $child ]] || continue
        fi
        now_ref="" now_title=""
        case "$AGENT" in
            claude | omp | grok) exact_ref || continue ;;
            *)
                # These cost a directory scan or a query: every 6 seconds.
                ((n % 3 == 1)) || continue
                exact_ref || guess_ref || now_ref=""
                valid_ref "$now_ref" || now_ref=$ref
                [[ -n $now_ref ]] || continue
                ;;
        esac
        if [[ $now_ref != "$ref" ]]; then
            ref=$now_ref
            seen=""
            put "$ref_file_" "$ref"
        fi
        if [[ -z $now_title ]]; then
            # Re-read a transcript only when it changed.
            if [[ $AGENT != opencode ]]; then
                ref_file "$ref" || continue
                p=$REPLY
                [[ -z $seen || $p -nt $title_file ]] || continue
                # Written before reading, so a change meanwhile is seen again.
                : >"$title_file"
                seen=1
            elif ((n % 6 != 1)); then
                continue
            fi
            ref_title "$ref" && now_title=$REPLY
        fi
        [[ -n $now_title ]] && name_pane "$now_title"
    done
    rm -f "$title_file" "$scan_file"
}

# ── Commands for zellij-jolt ────────────────────────────────────────────

# pane_titles — for each "AGENT PANE_ID" line on stdin print
# AGENT<TAB>PANE_ID<TAB>TITLE when the pane's title is known.
pane_titles() {
    local a id f ref
    while read -r a id; do
        [[ $id =~ $UUID_RE ]] || continue
        agent_init "$a" || continue
        f="$STATE_DIR/$id"
        if ! first_line "$f.name"; then
            # Reading a transcript is slow; remember the answer. (Not in
            # .name: that says what the pane really is called.)
            first_line "$f" || continue
            ref=$REPLY
            valid_ref "$ref" || continue
            if first_line "$f.title" && [[ $REPLY == "$ref$TAB"* ]]; then
                REPLY=${REPLY#*"$TAB"}
            else
                ref_title "$ref" || continue
                clean_title "$REPLY" || continue
                put "$f.title" "$ref$TAB$REPLY"
                REPLY=${REPLY#*"$TAB"}
            fi
        fi
        printf '%s\t%s\t%s\n' "$a" "$id" "$REPLY"
    done
}

# ── Main ────────────────────────────────────────────────────────────────

main() {
    local name d a rc restored="" t0 saved_path
    local -a lead=()
    name=$(basename -- "$0")
    name=${name%.sh}
    SELF=$(cd -P -- "$(dirname -- "$0")" && pwd -P)/$(basename -- "$0")
    if [[ $name == agent-zellij ]]; then
        case "${1:-}" in
            --pane-titles)
                pane_titles
                return
                ;;
            --agents)
                printf '%s\n' "$AGENTS"
                return
                ;;
            "" | -h | --help)
                printf 'usage: agent-zellij AGENT [ARGS…]   (AGENT: %s)\n' "${AGENTS// /, }"
                return
                ;;
        esac
        name=$1
        lead=("$1")
        shift
    else
        name=${name%-zellij}
    fi
    agent_init "$name" || die "unknown agent '$name' (know: ${AGENTS// /, })"

    # Zellij may restore panes with a bare system PATH (a terminal that starts
    # zellij directly skips your rc files): put your own bin dirs first.
    for d in "$HOME/bin" "$HOME/.local/bin" ${XDG_BIN_HOME:+"$XDG_BIN_HOME"}; do
        [[ -d $d ]] || continue
        case ":$PATH:" in *":$d:"*) ;; *) PATH="$d:$PATH" ;; esac
    done

    pane_id=""
    if [[ ${1:-} == --pane-id ]]; then
        pane_id=${2:-}
        shift 2 2>/dev/null || shift $#
        [[ $pane_id =~ $UUID_RE ]] || die "bad --pane-id: $pane_id"
        # …and after them whatever PATH the pane was first started with, so
        # agents (and the node they need) from nvm and the like are found.
        if first_line "$STATE_DIR/$pane_id.path"; then
            restored=1
            saved_path=$REPLY
            while [[ -n $saved_path ]]; do
                d=${saved_path%%:*}
                [[ $saved_path == *:* ]] && saved_path=${saved_path#*:} || saved_path=""
                path_add "$d"
            done
        fi
        # Panes saved before 2.1 have only the conversation record.
        [[ -f $STATE_DIR/$pane_id ]] && restored=1
    fi
    export PATH

    find_agent || die "cannot find an executable '$AGENT' (set $(upper "$AGENT")_ZELLIJ_BIN)"

    if [[ -z $pane_id ]]; then
        # Nothing to restore outside zellij, in pipes, or for one-off uses.
        [[ -n ${ZELLIJ:-} ]] || exec "$AGENT_BIN" "$@"
        [[ (-t 0 && -t 1) || -n ${AGENT_ZELLIJ_NO_TTY_CHECK:-} ]] || exec "$AGENT_BIN" "$@"
        is_direct "$@" && exec "$AGENT_BIN" "$@"
        # First run in a pane: pick an ID and restart with it on the command
        # line, so it becomes part of what Zellij saves for this pane. The
        # absolute path keeps the restore independent of PATH.
        exec "$SELF" ${lead[@]+"${lead[@]}"} --pane-id "$(new_uuid)" "$@"
    fi

    project_dir=""
    parse_args "$@"

    mkdir -p "$STATE_DIR" || die "cannot create $STATE_DIR"
    ref_file_="$STATE_DIR/$pane_id"
    name_file="$ref_file_.name"
    run_file="$ref_file_.run"
    title_file="$ref_file_.seen"
    scan_file="$ref_file_.scan"
    # Drop records nobody used for a year. This pane's count as used now.
    touch -c "$ref_file_" "$name_file" "$ref_file_.path" 2>/dev/null
    find "$STATE_DIR" -type f -mtime +"$KEEP_DAYS" -delete 2>/dev/null
    put "$ref_file_.path" "$PATH"
    started=$(date +%s)
    work_dir=$(pwd -P)
    if [[ -n $project_dir ]]; then
        work_dir=$(cd -- "$project_dir" 2>/dev/null && pwd -P) || work_dir=$(pwd -P)
    fi
    boot_id
    put "$run_file" "$$$TAB$REPLY$TAB$work_dir"
    touch -t 200001010000 "$scan_file" 2>/dev/null
    tty_name=$(tty 2>/dev/null) || tty_name=""
    tty_name=${tty_name#/dev/}
    tty_key=${tty_name//\//-}
    named=""
    first_line "$name_file" && named=$REPLY

    # Which conversation: the pane's own record wins over the command line.
    local ref="" resumed="" args_ref=""
    first_line "$ref_file_" && ref=$REPLY
    valid_ref "$ref" || ref=""
    local -a session=() rest=()
    if [[ -n $ref ]] && ref_exists "$ref"; then
        resumed=1
    elif [[ -n $want_id ]] && ref_exists "$want_id"; then
        ref=$want_id
        resumed=1
    elif [[ -n $ref && -n $restored ]]; then
        printf '%s-zellij: the conversation of this pane is gone (%s); starting a new one\n' "$AGENT" "$ref" >&2
        ref="" want_id="" pick=()
    else
        ref=$want_id
    fi
    if [[ -n $restored ]]; then
        rest=(${again[@]+"${again[@]}"})
    else
        rest=(${first[@]+"${first[@]}"})
    fi

    if [[ -n $resumed ]]; then
        case "$AGENT" in
            codex) session=(resume "$ref") ;;
            opencode | pi) session=(--session "$ref") ;;
            *) session=(--resume "$ref") ;;
        esac
    elif ((${#pick[@]})) && [[ -z $ref ]]; then
        # --continue, a picker, …: the watcher records what gets opened.
        session=("${pick[@]}")
    else
        # A new conversation: choose its ID ourselves where the agent lets
        # us; otherwise the watcher finds it once it exists.
        case "$AGENT" in
            claude) args_ref=--session-id ;;
            pi | gemini) agent_help_has --session-id && args_ref=--session-id ;;
            opencode) agent_help_has "create if it does not exist" && args_ref=--session ;;
            grok) [[ -n $ref ]] && args_ref=--session-id ;;
        esac
        if [[ -n $args_ref ]]; then
            [[ -n $ref ]] || ref=$(new_id)
            session=("$args_ref" "$ref")
        else
            ref=""
        fi
    fi
    [[ -z $ref ]] || put "$ref_file_" "$ref"

    watcher=""
    watch $$ </dev/null >/dev/null 2>&1 &
    watcher=$!
    trap '[[ -n $watcher ]] && kill "$watcher" 2>/dev/null; rm -f "$run_file" "$title_file" "$scan_file"' EXIT

    t0=$SECONDS
    "$AGENT_BIN" ${session[@]+"${session[@]}"} ${rest[@]+"${rest[@]}"}
    rc=$?

    # Reached only when the agent ended by itself (a closing pane or session
    # takes this script down too). Back at your shell prompt the pane should
    # stop calling itself after the conversation.
    [[ -n $watcher ]] && kill "$watcher" 2>/dev/null
    watcher=""
    a=$(cat "/proc/$PPID/comm" 2>/dev/null || ps -o comm= -p "$PPID" 2>/dev/null)
    if [[ ${a##*/} != zellij* ]] && first_line "$name_file" && named=$REPLY && can_name &&
        saved_name && [[ $REPLY == "$named" ]]; then
        zellij action undo-rename-pane -p "$ZELLIJ_PANE_ID" >/dev/null 2>&1
    fi
    if ((rc != 0 && resumed && SECONDS - t0 < 5)); then
        printf '%s-zellij: %s could not reopen conversation %s (exit %s)\n' "$AGENT" "$AGENT" "$ref" "$rc" >&2
    fi
    return "$rc"
}

# One statement, so bash has read the whole file before the agent starts:
# replacing this file during an upgrade can't affect panes already open.
main "$@"; exit
