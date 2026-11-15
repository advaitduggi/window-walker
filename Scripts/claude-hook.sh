#!/bin/sh
# Claude Code hook -> WindowWalker. Usage (from a hook): claude-hook.sh <working|waiting|done|start|end>
# Reads the hook's JSON from stdin only to get the session id (and, for PreToolUse / PostToolUse, the tool's name, which
# makes the sprite's bubble show what Claude is using), then sends windowwalker://claude/<state>?session=<id>[&tool=<name>].
# Silent and quick; does nothing if WindowWalker is not running. Installed to ~/.window-walker/ by Scripts/claude-hooks.sh.
state="$1"
input=$(cat)
field() { printf '%s' "$input" | grep -o "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -n 1 | sed 's/.*:[[:space:]]*"\(.*\)"/\1/'; }
sid=$(field session_id)
tool=$(field tool_name | tr -cd 'A-Za-z0-9_-')
pgrep -x WindowWalker >/dev/null 2>&1 || exit 0
open -g "windowwalker://claude/${state}?session=${sid:-default}${tool:+&tool=$tool}" >/dev/null 2>&1
exit 0
