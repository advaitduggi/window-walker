#!/bin/sh
# Claude Code hook -> WindowWalker. Usage (from a hook): claude-hook.sh <working|waiting|done|start|end>
# Reads the hook's JSON from stdin only to get the session id (and, for PreToolUse / PostToolUse, the tool's name, which
# makes the sprite's bubble show what Claude is using), then sends windowwalker://claude/<state>?session=<id>[&tool=<name>].
# On PostToolUse / Stop it also sends &ctx=<tokens in the context> (from transcript_path) for the context-full warning.
# On Stop it also sends &diff=<added>,<removed> (git diff HEAD --shortstat) for the change-size bubble.
# Silent and quick; does nothing if WindowWalker is not running. Installed to ~/.window-walker/ by Scripts/claude-hooks.sh.
state="$1"
input=$(cat)
field() { printf '%s' "$input" | grep -o "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -n 1 | sed 's/.*:[[:space:]]*"\(.*\)"/\1/'; }
sid=$(field session_id)
tool=$(field tool_name | tr -cd 'A-Za-z0-9_-')
# Context fullness: on PostToolUse / Stop, the tokens of the last reply (input + cache) from the end of the transcript.
ctx=""
case "$(field hook_event_name)" in PostToolUse|Stop)
  tp=$(field transcript_path)
  if [ -n "$tp" ] && [ -f "$tp" ]; then
    ctx=$(tail -c 150000 "$tp" | grep -o '"usage":{"input_tokens":[0-9]*,"cache_creation_input_tokens":[0-9]*,"cache_read_input_tokens":[0-9]*' | tail -n 1 | grep -o '[0-9]*' | awk '{s+=$1} END {if (NR==3) print s}')
  fi ;;
esac
# Size of the change: on Stop, the lines added / removed in the session's repo since HEAD (&diff=<added>,<removed>).
diff=""
if [ "$(field hook_event_name)" = "Stop" ]; then
  cwd=$(field cwd)
  if [ -n "$cwd" ] && [ -d "$cwd" ]; then
    st=$(git -C "$cwd" diff HEAD --shortstat 2>/dev/null)
    if [ -n "$st" ]; then
      a=$(printf '%s' "$st" | sed -n 's/.* \([0-9]*\) insertion.*/\1/p'); d=$(printf '%s' "$st" | sed -n 's/.* \([0-9]*\) deletion.*/\1/p')
      diff="${a:-0},${d:-0}"
    else
      diff="0,0"
    fi
  fi
fi
pgrep -x WindowWalker >/dev/null 2>&1 || exit 0
open -g "windowwalker://claude/${state}?session=${sid:-default}${tool:+&tool=$tool}${ctx:+&ctx=$ctx}${diff:+&diff=$diff}" >/dev/null 2>&1
exit 0
