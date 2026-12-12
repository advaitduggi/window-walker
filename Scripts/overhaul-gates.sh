#!/bin/zsh
# overhaul-gates.sh [S0..S6]: grep gates for the overhaul. Prints PASS or FAIL per gate and nothing else.
cd "$(dirname "$0")/.."
S=Sources/WindowWalker
gate() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fi }
stage=${1:-S0}; n=${stage#S}

gate "S0 release build has no WWLog / state.log symbols" "swiftc -O -wmo -target arm64-apple-macos13.0 -o build/gate-rel $S/*.swift >/dev/null 2>&1 && [[ \$(strings build/gate-rel | grep -c 'WWLog\|state.log') == 0 ]]"
gate "S0 every WWLog use is inside #if SELFTEST" "! awk 'FNR==1{d=0} /^[ ]*#if SELFTEST/{d++} /^[ ]*#endif/{if(d>0)d--} /WWLog\./{ if(d==0) bad=1 } END{exit bad?0:1}' \$(ls $S/*.swift | grep -v StateLog.swift)"

if (( n >= 1 )); then
  gate "S1 no notice/emote/holdPack/celebrate/setMusic on the walker outside Events.swift and the lanes" "! grep -nE 'walker\.(notice|emote|holdPack|celebrate|setMusic)\(' $S/*.swift | grep -vE '$S/(Events|BubbleLane|BodyLane|SelfTest)\.swift' | grep -q ."
fi
if (( n >= 2 )); then
  gate "S2 makeBubble( is only called in BubbleLane.swift" "! grep -n 'makeBubble(' $S/*.swift | grep -v '$S/BubbleLane.swift' | grep -q ."
  gate "S2 bubble layers are only removed / hung on the axis layer in BubbleLane.swift" "! grep -nE '(badge|musicBubble|claudeBubble|buildBubble|focusBubble|awakeBubble)\??\.removeFromSuperlayer|axisLayer\??\.addSublayer\(' $S/Walker.swift | grep -q ."
fi
