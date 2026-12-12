#!/bin/zsh
# Regenerates build/overhaul/map.md: lifecycle flags / tokens and every call site the overhaul cares about.
cd "$(dirname "$0")/.."
mkdir -p build/overhaul
out=build/overhaul/map.md
S=Sources/WindowWalker
flags=(asleep inBed tucking stirring transitioning napTransition spawnPending parked spaceHidden suppressed idleMix keepWalkSwap packState transientPack focusOn musicOn claude buildTool gestureToken quickToken songPopToken claudeDoneToken packHold pendingBadge)
{
echo "# Overhaul map ($(date '+%F %T'), $(git rev-parse --short HEAD))"
echo; echo "## Flags and tokens: declaration | writes | refs | files"
for f in $flags; do
  decl=$(grep -nE "^\s*(private |fileprivate )?(var|let) $f\b" $S/*.swift | head -2 | sed "s|$S/||" | cut -c1-90 | tr '\n' ' ')
  w=$(grep -nE "\b$f\s*(=[^=]|\+=|-=)" $S/*.swift | wc -l | tr -d ' ')
  r=$(grep -nE "\b$f\b" $S/*.swift | wc -l | tr -d ' ')
  files=$(grep -lE "\b$f\b" $S/*.swift | sed "s|$S/||" | tr '\n' ',')
  echo "- $f: decl[$decl] writes~$w refs=$r files=$files"
done
echo; echo "## Call sites (file:line)"
for p in 'swapArt\(' 'layoutBody\(' '\blayout\(\)' '\.notice\(' '\.emote\(' 'holdPack\(' 'celebrate\(' 'setMusic\(' 'coverPop\(' 'songHop\(' 'songCover\(' '\.react\(' 'puffBadge\(' 'asyncAfter' 'Timer\.scheduledTimer|Timer\(' 'DispatchSourceTimer' 'makeBubble\('; do
  echo; echo "### $p"; grep -nE "$p" $S/*.swift | sed "s|$S/||" | cut -c1-140
done
} > $out
echo "wrote $out ($(wc -l < $out) lines)"
