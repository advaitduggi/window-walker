#!/bin/sh
# Claude Code hook -> WindowWalker. Usage (from a hook): claude-hook.sh <working|waiting|done|start|end>
# Reads the hook's JSON from stdin only to get the session id, then sends windowwalker://claude/<state>?session=<id>.
# Silent and quick; does nothing if WindowWalker is not running. Installed to ~/.window-walker/ by Scripts/claude-hooks.sh.
state="$1"
sid=$(sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
pgrep -x WindowWalker >/dev/null 2>&1 || exit 0
open -g "windowwalker://claude/${state}?session=${sid:-default}" >/dev/null 2>&1
exit 0
