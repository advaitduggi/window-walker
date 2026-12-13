#!/bin/zsh
# overhaul-scenarios-fast.sh <outdir>: same ten scenarios as overhaul-scenarios.sh, about twice as fast.
#  - the compiled test copy is cached in build/cache/<hash of Sources> (a rebuild only when a source changed)
#  - waits are on state (poll `state` every 0.25 s until the thing happened) instead of fixed worst-case sleeps
#  - the app is started once and the scenario list is batched through one command channel
# The song-skip spacing stays 1.6 s: the app itself ignores songs closer than 1.5 s.
set -u
cd "$(dirname "$0")/.."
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
cmd() { echo "$1" > $T/cmd.txt; local n=$(wc -l < $T/out.log); kill -USR1 $PID; for i in $(seq 1 ${CMDMAX:-100}); do sleep 0.05; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done; tail -1 $T/out.log; }
until_state() { for i in $(seq 1 $(( $2 * 4 ))); do [[ "$(cmd state)" == *$1* ]] && return 0; sleep 0.25; done; return 1; }   # pattern, max seconds
mark=0
sc_begin() { mark=$(wc -l < $T/state.log 2>/dev/null || echo 0); echo "scenario $1"; }
sc_end() { tail -n +$((mark+1)) $T/state.log > $OUT/$1.log 2>/dev/null; echo "  $(wc -l < $OUT/$1.log) lines"; }
song() { post com.spotify.client.PlaybackStateChanged "Player State=Playing" "Track ID=spotify:track:$1"; }

cmd "times 3 3" >/dev/null; cmd "notchbed off" >/dev/null; cmd "fakeball on" >/dev/null; cmd "url windowwalker://sleep/off" >/dev/null; sleep 1.5

sc_begin panel_nobubble; cmd showpanel >/dev/null; sleep 1; cmd closepanel >/dev/null; sleep 0.6; sc_end panel_nobubble
song AAA; sleep 2.5
sc_begin panel_bubble; cmd showpanel >/dev/null; sleep 1; cmd closepanel >/dev/null; sleep 0.6; sc_end panel_bubble
sc_begin song_change; song BBB; sleep 1.8; sc_end song_change
sc_begin song_skip5_idle; for id in C1 C2 C3 C4 C5; do song $id; sleep 1.6; done; sleep 0.4; sc_end song_skip5_idle
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.5
cmd "url windowwalker://claude/working?session=s1" >/dev/null; sleep 1; song D0; sleep 1.7
sc_begin song_skip5_claude; for id in D1 D2 D3 D4 D5; do song $id; sleep 1.6; done; sleep 0.4; sc_end song_skip5_claude
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 0.8
cmd "url windowwalker://claude/reset" >/dev/null; sleep 0.6
sc_begin claude; cmd "url windowwalker://claude/working?session=c1&tool=Edit" >/dev/null; sleep 1.5
  cmd "url windowwalker://claude/waiting?session=c1" >/dev/null; sleep 1.5
  cmd "url windowwalker://claude/working?session=c1" >/dev/null; sleep 1
  cmd "url windowwalker://claude/done?session=c1" >/dev/null; sleep 5.5; cmd "url windowwalker://claude/reset" >/dev/null; sleep 0.6; sc_end claude
sc_begin focus; cmd "focus 4 3" >/dev/null; sleep 11; sc_end focus
cmd focusstop >/dev/null; sleep 0.6
cmd "notchbed on" >/dev/null
sc_begin sleep_tuck_wake; cmd "url windowwalker://nap" >/dev/null; until_state "inBed=true" 18; sleep 0.8; cmd wake >/dev/null; until_state "inBed=false" 6; sleep 3; cmd "url windowwalker://wake" >/dev/null; sleep 1; sc_end sleep_tuck_wake
cmd "notchbed off" >/dev/null; sleep 0.6
A=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 3p); B=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 4p)
G=~/.window-walker/sprites/Pokémon/Groudon/walk.gif
sc_begin buddy_swap; cmd "use $A" >/dev/null; until_state "transitioning=false" 6; sleep 1.2; cmd "use $B" >/dev/null; sleep 1.5; until_state "transitioning=false" 6; sleep 1; sc_end buddy_swap
sc_begin panel_pack; cmd "use $HOME/.window-walker/sprites/Pokémon/Rayquaza/walk.gif" >/dev/null; until_state "transitioning=false" 6; sleep 1.5; echo "layers 2.2" > $T/cmd.txt; kill -USR1 $PID; sleep 0.3; cmd showpanel >/dev/null; sleep 2.6; grep LAYERS $T/out.log | tail -1 > $OUT/panel_pack.layers; cmd state > $OUT/panel_pack.state; cmd closepanel >/dev/null; sleep 0.8; sc_end panel_pack
sc_begin gesture_lease; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1
  cmd "url windowwalker://claude/working?session=g1" >/dev/null; sleep 1; cmd "url windowwalker://claude/done?session=g1" >/dev/null; sleep 0.3
  cmd "url windowwalker://build/fail?tool=swift&id=77" >/dev/null; cmd showpanel >/dev/null; sleep 0.4; cmd closepanel >/dev/null; sleep 5; cmd "url windowwalker://claude/reset" >/dev/null; sc_end gesture_lease
sc_begin sync_pause_stop; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1; cmd "url windowwalker://wander/on" >/dev/null; sleep 0.6
  CMDMAX=300 cmd "settings smartsync Groudon" >/dev/null; sleep 8; cmd "url windowwalker://wander/off" >/dev/null; sc_end sync_pause_stop
sc_begin size_check; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1; cmd sizecheck >/dev/null; cmd "settings smartsync Groudon" >/dev/null; sleep 1; cmd sizecheck >/dev/null; sc_end size_check
sc_begin reset_buddy; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1
  cmd "url windowwalker://claude/working?session=r1" >/dev/null; sleep 0.4; cmd "url windowwalker://claude/done?session=r1" >/dev/null; sleep 0.25; cmd resetbuddy >/dev/null; sleep 2.5
  cmd "url windowwalker://claude/reset" >/dev/null; cmd "url windowwalker://nap" >/dev/null; sleep 2; cmd resetbuddy >/dev/null; sleep 2.5
  cmd showpanel >/dev/null; sleep 0.25; cmd resetbuddy >/dev/null; sleep 2.5; cmd closepanel >/dev/null; cmd sizecheck >/dev/null; sc_end reset_buddy
sc_begin wake_cancelled; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1; cmd "url windowwalker://nap" >/dev/null; sleep 2; cmd "url windowwalker://wake" >/dev/null; sleep 0.35; cmd "meeting on" >/dev/null; sleep 1.5; cmd "meeting off" >/dev/null; sleep 4; cmd state | grep -o "art=[^ ]*" ; cmd sizecheck >/dev/null; sc_end wake_cancelled
sc_begin cancel_on_sleep; cmd "use $G" >/dev/null; until_state "transitioning=false" 6; sleep 1
  cmd "url windowwalker://claude/working?session=c1" >/dev/null; sleep 0.5; cmd "url windowwalker://claude/done?session=c1" >/dev/null; sleep 0.2
  cmd "url windowwalker://nap" >/dev/null; sleep 0.3; cmd showpanel >/dev/null; sleep 0.3; cmd closepanel >/dev/null; sleep 2.5; cmd "url windowwalker://wake" >/dev/null; sleep 3; cmd "url windowwalker://claude/reset" >/dev/null; sc_end cancel_on_sleep
echo "logs in $OUT (manual: Space in/out, fullscreen app switching)"
