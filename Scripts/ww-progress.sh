#!/bin/zsh
# Live progress for Scripts/fetch-pokemon.sh --shiny-only. Run it in a second terminal tab while the fetch runs.
#   ./ww-progress.sh            refresh every 2 s, Ctrl-C to stop
# Phase 1 counts Pokémon whose shiny sheets are fetched (or marked shiny.none). Phase 2 counts packs that got a shiny/ GIF folder.
setopt null_glob
CACHE=${WW_CACHE:-$HOME/.cache/window-walker-pokemon}/sprite
OUT=${1:-$HOME/.window-walker/sprites/Pokémon}
t0=$(date +%s); typeset -a hist   # "epoch done" samples for a 60 s rolling rate

bar() { local pct=$1 w=30 f; f=$(( pct * w / 100 )); printf '[%s%s] %3d%%' "${(l:$f::#:)}" "${(l:$((w - f))::.:)}" $pct }
fmt() { local s=$1; (( s < 0 )) && { printf '?'; return }; printf '%d:%02d:%02d' $((s/3600)) $((s%3600/60)) $((s%60)) }
hsize() { awk -v k=$1 'BEGIN { if (k > 1048576) printf "%.1f GB", k/1048576; else printf "%.0f MB", k/1024 }' }

while true; do
  eligible=0 done1=0 none=0 withshiny=0
  for d in $CACHE/*/; do
    [[ -s $d/Walk-Anim.png ]] || continue
    (( eligible++ ))
    if [[ -e $d/shiny.none ]]; then (( done1++, none++ ))
    elif [[ -s $d/shiny/Walk-Anim.png ]]; then (( done1++, withshiny++ ))
    fi
  done
  files=$(find $CACHE -path '*/shiny/*' -name '*.png' 2>/dev/null | wc -l | tr -d ' ')
  kb=$(du -sk $CACHE/*/shiny 2>/dev/null | awk '{ s += $1 } END { print s + 0 }')
  now=$(date +%s); hist+=("$now $done1"); (( ${#hist} > 40 )) && shift hist
  first=(${=hist[1]}); dt=$(( now - first[1] )); dd=$(( done1 - first[2] ))
  rate=0; (( dt > 0 )) && rate=$(( dd * 60.0 / dt ))
  remaining=$(( eligible - done1 )); eta=-1
  (( dd > 0 && dt > 0 )) && eta=$(( remaining * dt / dd ))
  pct=0; (( eligible > 0 )) && pct=$(( done1 * 100 / eligible ))
  gifs=$(ls -d $OUT/*/shiny 2>/dev/null | wc -l | tr -d ' ')
  clear
  echo "WindowWalker shiny fetch"
  echo "elapsed        $(fmt $((now - t0)))"
  echo
  echo "1  downloads   $(bar $pct)   $done1 / $eligible Pokémon"
  printf "   with shiny %d   none %d   sheets %s   size %s\n" $withshiny $none $files "$(hsize $kb)"
  printf "   speed      %.1f Pokémon/min   eta %s\n" $rate "$(fmt $eta)"
  echo
  if (( remaining <= 0 && eligible > 0 )); then
    gp=$(( withshiny > 0 ? gifs * 100 / withshiny : 0 )); (( gp > 100 )) && gp=100
    echo "2  cutting GIFs $(bar $gp)   $gifs / $withshiny packs have a shiny/ folder"
    (( gifs >= withshiny && withshiny > 0 )) && { echo; echo "done."; break; }
  else
    echo "2  cutting GIFs   waiting for the downloads"
  fi
  sleep 2
done
