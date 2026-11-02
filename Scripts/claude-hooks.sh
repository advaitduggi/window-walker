#!/bin/zsh
# Connects Claude Code to WindowWalker: the sprite shows what Claude is doing (works / waits for you / done).
# Adds async command hooks to ~/.claude/settings.json (existing hooks and settings are kept; a backup is written once).
#   Scripts/claude-hooks.sh install    (also: status | remove)
# Covers everything that runs Claude Code with your user settings: the CLI, IDE extensions and the Claude desktop app's Code tab.
set -eu
cd "$(dirname "$0")/.."
SETTINGS=~/.claude/settings.json
HOOK=~/.window-walker/claude-hook.sh
cmd=${1:-status}

python3 - "$cmd" "$SETTINGS" "$HOOK" <<'PY'
import json, os, shutil, sys
mode, settings, hook = sys.argv[1], os.path.expanduser(sys.argv[2]), sys.argv[3]
MARK = "claude-hook.sh"
# event -> (matcher or None, state)
EVENTS = [
    ("SessionStart", None, "start"),
    ("UserPromptSubmit", None, "working"),
    ("PreToolUse", None, "working"),
    ("PostToolUse", None, "working"),
    ("PermissionRequest", None, "waiting"),
    ("Notification", "permission_prompt|elicitation_dialog", "waiting"),
    ("Stop", None, "done"),
    ("SessionEnd", None, "end"),
]
data = json.load(open(settings)) if os.path.exists(settings) else {}
hooks = data.setdefault("hooks", {})
def ours(entry): return any(MARK in h.get("command", "") for h in entry.get("hooks", []))
if mode == "status":
    n = sum(1 for e in hooks.values() for x in e if ours(x))
    print(f"WindowWalker hooks in {settings}: {n} of {len(EVENTS)} installed"); sys.exit(0)
backup = settings + ".bak-windowwalker"
if os.path.exists(settings) and not os.path.exists(backup):
    shutil.copy2(settings, backup); print("backup:", backup)
for event, matcher, state in EVENTS:
    entries = [x for x in hooks.get(event, []) if not ours(x)]          # drop ours, keep everything else
    if mode == "install":
        entry = {"hooks": [{"type": "command", "command": f"~/.window-walker/{MARK} {state}", "async": True}]}
        if matcher: entry["matcher"] = matcher
        entries.append(entry)
    if entries: hooks[event] = entries
    else: hooks.pop(event, None)
if not hooks: data.pop("hooks", None)
tmp = settings + ".tmp"
json.dump(data, open(tmp, "w"), indent=2); os.replace(tmp, settings)
json.load(open(settings))   # must still parse
print(("installed" if mode == "install" else "removed") + f": WindowWalker hooks in {settings}")
PY

if [[ $cmd == install ]]; then
  mkdir -p ~/.window-walker
  cp Scripts/claude-hook.sh $HOOK && chmod +x $HOOK
  echo "hook script: $HOOK"
elif [[ $cmd == remove ]]; then
  rm -f $HOOK
fi
