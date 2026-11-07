#!/bin/zsh
# Connects your shell to WindowWalker's build buddy: the sprite hammers while xcodebuild / swift / npm / cargo / make run and
# cheers or shakes its head when they end (and reacts to git push / pull / merge / commit and gh CI). Adds one marked block to ~/.zshrc that sources ~/.window-walker/build-hook.zsh
# (a backup of .zshrc is written once). Open a new terminal tab afterwards.
#   Scripts/build-hooks.sh install    (also: status | remove)
set -eu
cd "$(dirname "$0")/.."
RC=~/.zshrc
DEST=~/.window-walker/build-hook.zsh
BEGIN="# >>> windowwalker build hook >>>"
END="# <<< windowwalker build hook <<<"
cmd=${1:-status}
installed() { [[ -f $RC ]] && grep -qF "$BEGIN" $RC; }

case $cmd in
  status) installed && echo "WindowWalker build hook: installed in $RC" || echo "WindowWalker build hook: not installed" ;;
  install)
    mkdir -p ~/.window-walker && cp Scripts/build-hook.zsh $DEST
    [[ -f $RC && ! -f $RC.bak-windowwalker ]] && cp $RC $RC.bak-windowwalker && echo "backup: $RC.bak-windowwalker"
    installed || printf '\n%s\n[ -f %s ] && source %s\n%s\n' "$BEGIN" "$DEST" "$DEST" "$END" >> $RC
    echo "installed: open a new terminal tab to start it" ;;
  remove)
    if installed; then
      sed -i '' "/$BEGIN/,/$END/d" $RC
      echo "removed from $RC"
    fi
    rm -f $DEST ;;
  *) echo "usage: $0 install|remove|status"; exit 1 ;;
esac
