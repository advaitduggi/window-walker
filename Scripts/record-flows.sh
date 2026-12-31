#!/bin/zsh
# overhaul-scenarios-fast.sh <outdir>: same ten scenarios as overhaul-scenarios.sh, about twice as fast.
#  - the compiled test copy is cached in build/cache/<hash of Sources> (a rebuild only when a source changed)
#  - waits are on state (poll `state` every 0.25 s until the thing happened) instead of fixed worst-case sleeps
#  - the app is started once and the scenario list is batched through one command channel
# The song-skip spacing stays 1.6 s: the app itself ignores songs closer than 1.5 s.
set -u
cd /Users/advaitduggi/Projects/window_walker
OUT=${1:?outdir}; mkdir -p $OUT
H=$(cat Sources/WindowWalker/*.swift Config/Info.plist | shasum | cut -c1-12)
CACHE=build/cache/$H; APP=$CACHE/Test.app
if [[ ! -x $APP/Contents/MacOS/WindowWalker ]]; then
  rm -rf build/cache; mkdir -p $APP/Contents/MacOS
  swiftc -D SELFTEST -O -wmo -target arm64-apple-macos13.0 -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift 2>&1 | grep "error:" | head
  cp Config/Info.plist $APP/Contents/Info.plist
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.windowwalker.selftest" $APP/Contents/Info.plist
  codesign --force -s - $APP >/dev/null 2>&1
fi
T=$(mktemp -d)
cat > $T/post.swift <<'SWIFT'
import Foundation
var info: [String: Any] = [:]
for a in CommandLine.arguments.dropFirst(2) { let kv = a.split(separator: "=", maxSplits: 1).map(String.init); if kv.count == 2 { info[kv[0]] = kv[1] } }
DistributedNotificationCenter.default().postNotificationName(Notification.Name(CommandLine.arguments[1]), object: nil, userInfo: info.isEmpty ? nil : info, deliverImmediately: true)
SWIFT
[[ -x build/cache/postbin ]] || { mkdir -p build/cache; swiftc -o build/cache/postbin $T/post.swift 2>/dev/null; }
post() { build/cache/postbin "selftest.$1" "${@:2}"; }
[[ $(ioreg -n Root -d1 -a 2>/dev/null | grep -c CGSSessionScreenIsLocked) == 0 ]] || { echo "the Mac is locked: unlock it and keep it awake"; exit 2; }
defaults delete local.windowwalker.selftest 2>/dev/null
mkdir -p $T/sessions
WW_FAKE_NOTCH=645.5,824.5 WW_TEST_DIR=$T WW_CLAUDE_SESSIONS_DIR=$T/sessions WW_NAME_PREFIX=selftest. $APP/Contents/MacOS/WindowWalker >/dev/null 2>$T/err &
PID=$!
trap 'kill $PID 2>/dev/null; defaults delete local.windowwalker.selftest 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 1 60); do grep -q READY $T/out.log 2>/dev/null && break; sleep 0.1; done
grep -q READY $T/out.log 2>/dev/null || { echo "test copy did not start"; exit 1; }
for i in $(seq 1 60); do grep -q READY $T/out.log 2>/dev/null && break; sleep 0.1; done
cmd() { echo "$1" > $T/cmd.txt; local n=$(wc -l < $T/out.log); kill -USR1 $PID; for i in $(seq 1 ${CMDMAX:-100}); do sleep 0.05; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done; tail -1 $T/out.log; }
cmd "times 3 3" >/dev/null; cmd "notchbed off" >/dev/null; sleep 1.5
cmd "fakeball on" >/dev/null; cmd "notchbed off" >/dev/null
G=$HOME/.window-walker/sprites/Pokémon
flow() {  # name, setup-ish actions run after recording starts (each "cmd|sleep" pair), seconds
  local name=$1 secs=$2; shift 2
  echo "record $secs $OUT/$name.png" > $T/cmd.txt; local n=$(grep -c RECORD $T/out.log); kill -USR1 $PID; sleep 0.6
  for a in "$@"; do if [[ $a == sleep* ]]; then sleep ${a#sleep }; else cmd "$a" >/dev/null; fi; done
  for i in $(seq 1 200); do [[ $(grep -c RECORD $T/out.log) -gt $n ]] && break; sleep 0.1; done
  echo "== $name: $(grep RECORD $T/out.log | tail -1 | cut -c1-420)"
}
use() { cmd "use $G/$1/walk.gif" >/dev/null; for i in $(seq 1 40); do [[ "$(cmd state)" == *transitioning=false* ]] && break; sleep 0.25; done; sleep 2; }
use Groudon
flow swap 5 "use $G/Rayquaza/walk.gif" "sleep 4.2"
use Rayquaza
flow nap_wake 9 "url windowwalker://nap" "sleep 3" "url windowwalker://wake" "sleep 4.5"
flow off_on 6 "url windowwalker://off" "sleep 2" "url windowwalker://on" "sleep 3"
flow build_fail 5 "url windowwalker://build/start?tool=swift&id=9" "sleep 1" "url windowwalker://build/fail?tool=swift&id=9" "sleep 3.5"
