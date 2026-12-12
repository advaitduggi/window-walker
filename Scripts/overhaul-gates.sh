#!/bin/zsh
# overhaul-gates.sh [stage]: grep gates for the overhaul. Prints PASS or FAIL per gate and nothing else.
cd "$(dirname "$0")/.."
S=Sources/WindowWalker
gate() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fi }

gate "S0 release build has no WWLog / state.log symbols" "swiftc -O -wmo -target arm64-apple-macos13.0 -o build/gate-rel $S/*.swift >/dev/null 2>&1 && [[ \$(strings build/gate-rel | grep -c 'WWLog\|state.log') == 0 ]]"

# every WWLog. use must sit inside #if SELFTEST (StateLog.swift defines it; the asyncAfter extension there is guarded inline)
gate "S0 every WWLog use is inside #if SELFTEST" "! awk 'FNR==1{d=0} /^[ ]*#if SELFTEST/{d++} /^[ ]*#endif/{if(d>0)d--} /WWLog\./{ if(d==0) bad=1 } END{exit bad?0:1}' \$(ls $S/*.swift | grep -v StateLog.swift)"

if [[ ${1:-} == S1 || ${1:-} == S2 || ${1:-} == S3 || ${1:-} == S4 || ${1:-} == S5 || ${1:-} == S6 ]]; then
  gate "S1 no notice/emote/holdPack/celebrate/setMusic on the walker outside Events.swift and the lanes" "! grep -nE 'walker\.(notice|emote|holdPack|celebrate|setMusic)\(' $S/*.swift | grep -vE '$S/(Events|BubbleLane|BodyLane|SelfTest)\.swift' | grep -q ."
fi
