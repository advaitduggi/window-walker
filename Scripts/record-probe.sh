#!/bin/zsh
# record-probe.sh <outdir>: the test copy "films" a ball click: <outdir>/click.png (contact sheet of the overlay, rendered from its presentation layers),
# click.png.txt (every layer per frame) and one RECORD line (ghost frames, window changes, main-thread stalls). BUDDY=<pack name> picks the buddy.
# Needs WW_IGNORE_SPACES=1 when run from a fullscreen Space.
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
cmd "fakeball on" >/dev/null
BUDDY=${BUDDY:-Rayquaza}
cmd "use $HOME/.window-walker/sprites/Pokémon/$BUDDY/walk.gif" >/dev/null; for i in $(seq 1 40); do [[ "$(cmd state)" == *transitioning=false* ]] && break; sleep 0.25; done; sleep 2
echo "record 3.2 $OUT/click.png" > $T/cmd.txt; n=$(wc -l < $T/out.log); kill -USR1 $PID; sleep 0.8
cmd showpanel >/dev/null; sleep 1.2; cmd closepanel >/dev/null
for i in $(seq 1 100); do [[ $(wc -l < $T/out.log) -gt $((n+2)) ]] && break; sleep 0.1; done
grep RECORD $T/out.log | cut -c1-1800
