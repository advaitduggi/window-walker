#!/bin/zsh
# overhaul-scenarios.sh <outdir>: builds a SELFTEST copy and runs the overhaul scenarios through the command channel.
# Each scenario's slice of the state log (see StateLog.swift) goes to <outdir>/<name>.log. Needs the screen unlocked and awake.
# Not scripted (no command exists): Space in / out and fullscreen app switching, buddy swap by click, wake by clicking the portrait.
set -u
cd "$(dirname "$0")/.."
OUT=${1:?outdir}; mkdir -p $OUT
T=$(mktemp -d); APP=$T/Test.app; mkdir -p $APP/Contents/MacOS
swiftc -D SELFTEST -O -wmo -target arm64-apple-macos13.0 -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift 2>&1 | grep "error:" | head
cp Config/Info.plist $APP/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.windowwalker.selftest" $APP/Contents/Info.plist
codesign --force -s - $APP >/dev/null 2>&1
cat > $T/post.swift <<'SWIFT'
import Foundation
var info: [String: Any] = [:]
for a in CommandLine.arguments.dropFirst(2) { let kv = a.split(separator: "=", maxSplits: 1).map(String.init); if kv.count == 2 { info[kv[0]] = kv[1] } }
DistributedNotificationCenter.default().postNotificationName(Notification.Name(CommandLine.arguments[1]), object: nil, userInfo: info.isEmpty ? nil : info, deliverImmediately: true)
SWIFT
swiftc -o $T/postbin $T/post.swift 2>/dev/null
post() { $T/postbin "selftest.$1" "${@:2}"; }
defaults delete local.windowwalker.selftest 2>/dev/null
mkdir -p $T/sessions
WW_FAKE_NOTCH=645.5,824.5 WW_TEST_DIR=$T WW_CLAUDE_SESSIONS_DIR=$T/sessions WW_NAME_PREFIX=selftest. $APP/Contents/MacOS/WindowWalker >/dev/null 2>$T/err &
PID=$!
trap 'kill $PID 2>/dev/null; defaults delete local.windowwalker.selftest 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 1 60); do grep -q READY $T/out.log 2>/dev/null && break; sleep 0.2; done
grep -q READY $T/out.log 2>/dev/null || { echo "test copy did not start"; exit 1; }
cmd() { echo "$1" > $T/cmd.txt; local n=$(wc -l < $T/out.log); kill -USR1 $PID; for i in $(seq 1 ${CMDMAX:-60}); do sleep 0.1; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done; tail -1 $T/out.log; }
mark=0
sc_begin() { mark=$(wc -l < $T/state.log 2>/dev/null || echo 0); echo "scenario $1"; }
sc_end() { tail -n +$((mark+1)) $T/state.log > $OUT/$1.log 2>/dev/null; echo "  $(wc -l < $OUT/$1.log) lines"; }
song() { post com.spotify.client.PlaybackStateChanged "Player State=Playing" "Track ID=spotify:track:$1"; }

cmd "times 3 3" >/dev/null; cmd "notchbed off" >/dev/null; cmd "fakeball on" >/dev/null; cmd "url windowwalker://sleep/off" >/dev/null; sleep 3

sc_begin panel_nobubble; cmd showpanel >/dev/null; sleep 2; cmd closepanel >/dev/null; sleep 1; sc_end panel_nobubble
song AAA; sleep 2.5
sc_begin panel_bubble; cmd showpanel >/dev/null; sleep 2; cmd closepanel >/dev/null; sleep 1; sc_end panel_bubble
sc_begin song_change; song BBB; sleep 3; sc_end song_change
sc_begin song_skip5_idle; for id in C1 C2 C3 C4 C5; do song $id; sleep 1.7; done; sleep 1; sc_end song_skip5_idle
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 2
cmd "url windowwalker://claude/working?session=s1" >/dev/null; sleep 1.5; song D0; sleep 2
sc_begin song_skip5_claude; for id in D1 D2 D3 D4 D5; do song $id; sleep 1.7; done; sleep 1; sc_end song_skip5_claude
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 2
cmd "url windowwalker://claude/reset" >/dev/null; sleep 1
sc_begin claude; cmd "url windowwalker://claude/working?session=c1&tool=Edit" >/dev/null; sleep 2.5
  cmd "url windowwalker://claude/waiting?session=c1" >/dev/null; sleep 3
  cmd "url windowwalker://claude/working?session=c1" >/dev/null; sleep 1.5
  cmd "url windowwalker://claude/done?session=c1" >/dev/null; sleep 7; cmd "url windowwalker://claude/reset" >/dev/null; sleep 1; sc_end claude
sc_begin focus; cmd "focus 4 3" >/dev/null; sleep 14; sc_end focus
cmd focusstop >/dev/null; sleep 1
cmd "notchbed on" >/dev/null
sc_begin sleep_tuck_wake; cmd "url windowwalker://nap" >/dev/null; sleep 16; cmd wake >/dev/null; sleep 6; cmd "url windowwalker://wake" >/dev/null; sleep 2; sc_end sleep_tuck_wake
cmd "notchbed off" >/dev/null; sleep 1
A=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 3p); B=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 4p)
sc_begin buddy_swap; cmd "use $A" >/dev/null; sleep 3; cmd "use $B" >/dev/null; sleep 3.5; sc_end buddy_swap
G=~/.window-walker/sprites/Pokémon/Groudon/walk.gif
sc_begin sync_pause_stop; cmd "use $G" >/dev/null; sleep 3; cmd "url windowwalker://wander/on" >/dev/null; sleep 1
  CMDMAX=200 cmd "settings smartsync Groudon" >/dev/null; sleep 12; cmd "url windowwalker://wander/off" >/dev/null; sc_end sync_pause_stop
echo "logs in $OUT (manual: Space in/out, fullscreen app switching)"
