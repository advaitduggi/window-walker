#!/bin/zsh
# Builds a test copy of the app (-D SELFTEST) under its own bundle id (local.windowwalker.selftest, so your real
# settings are never touched), runs it beside your normal copy and checks the main behaviours by sending it commands
# and fake system events (Spotify / Music / lock notifications). For a minute or so a second sprite walks the bar.
#   Scripts/selftest.sh                run all checks
#   Scripts/selftest.sh --perf         layer / memory stress instead (GLASS=off compares plain switch knobs)
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d)
APP=$T/Test.app
mkdir -p $APP/Contents/MacOS

echo "building test copy…"
swiftc -D SELFTEST -O -wmo -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift || exit 1
cp Config/Info.plist $APP/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.windowwalker.selftest" $APP/Contents/Info.plist
codesign --force -s - $APP >/dev/null 2>&1

# helpers: post a distributed notification, write a 3-frame APNG
cat > $T/post.swift <<'SWIFT'
import Foundation
var info: [String: Any] = [:]
for a in CommandLine.arguments.dropFirst(2) { let kv = a.split(separator: "=", maxSplits: 1).map(String.init); if kv.count == 2 { info[kv[0]] = kv[1] } }
DistributedNotificationCenter.default().postNotificationName(Notification.Name(CommandLine.arguments[1]), object: nil, userInfo: info.isEmpty ? nil : info, deliverImmediately: true)
SWIFT
cat > $T/apng.swift <<'SWIFT'
import AppKit
import ImageIO
import UniformTypeIdentifiers
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 3, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
for i in 0..<3 {
    let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 4, y: 4 + CGFloat(i) * 4, width: 32, height: 28))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2 + 0.1 * Double(i)]] as CFDictionary)
}
_ = CGImageDestinationFinalize(dest)
SWIFT
swiftc -o $T/postbin $T/post.swift 2>/dev/null; swiftc -o $T/apng $T/apng.swift 2>/dev/null; $T/apng $T/Test.png

post() { $T/postbin "selftest.$1" "${@:2}"; }   # the test copy only listens to selftest.* names
defaults delete local.windowwalker.selftest 2>/dev/null
[[ ${GLASS:-on} == off ]] && defaults write local.windowwalker.selftest glassSwitches -bool false
mkdir -p $T/sessions
WW_TEST_DIR=$T WW_CLAUDE_SESSIONS_DIR=$T/sessions WW_NAME_PREFIX=selftest. $APP/Contents/MacOS/WindowWalker >/dev/null 2>&1 &
PID=$!
cleanup() { kill $PID 2>/dev/null; defaults delete local.windowwalker.selftest 2>/dev/null; rm -rf $T }
trap cleanup EXIT

for i in $(seq 1 50); do grep -q READY $T/out.log 2>/dev/null && break; sleep 0.2; done
grep -q READY $T/out.log 2>/dev/null || { echo "test copy did not start"; exit 1 }

pass=0; fail=0
cmd() {   # send one command, print the answer
  echo "$1" > $T/cmd.txt
  local n=$(wc -l < $T/out.log)
  kill -USR1 $PID
  for i in $(seq 1 60); do sleep 0.1; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done
  tail -1 $T/out.log
}
check() {  # name, text, pattern
  if [[ "$2" == *$3* ]]; then pass=$((pass+1)); echo "  ok    $1"; else fail=$((fail+1)); echo "  FAIL  $1   (wanted '$3' in: ${2:0:260})"; fi
}
until_state() {  # pattern, seconds: poll `state` until it matches
  for i in $(seq 1 $(( $2 * 2 ))); do s=$(cmd state); [[ "$s" == *$1* ]] && { echo "$s"; return }; sleep 0.5; done; echo "$s"
}
H=$(python3 -c "import datetime as d; n=d.datetime.now(); print(n.hour+n.minute/60)")
rel() { python3 -c "print(($H + $1) % 24)"; }

if [[ ${1:-} == --perf ]]; then
  echo "performance"
  cmd "times 3 3" >/dev/null; sleep 1.5
  cmd "stress 400" >/dev/null; sleep 3; tail -1 $T/out.log
  cmd "menustress 30" >/dev/null; sleep 16; tail -1 $T/out.log
  cmd "spritestress" >/dev/null; sleep 8; tail -2 $T/out.log
  exit 0
fi

echo "launch"
cmd "times 3 3" >/dev/null     # never night, so the clock can't interfere
sleep 1.2
check "awake with the ball open" "$(cmd state)" "asleep=false"
check "menu bar ball is in full colour (buddy out)" "$(cmd state)" "icon=out"

echo "settings panel (popover with tabs)"
m=$(cmd panel)
check "four tabs" "$m" "tabs=Buddy|Reactions|Time|More"
check "hero card and the two daily sliders are always in the header" "$m" "hero=true sliders=2"
check "every switch is built (all tabs up front)" "$([[ $(echo "$m" | grep -o 'switches=[0-9]*' | cut -d= -f2) -ge 17 ]] && echo yes)" "yes"
check "the panel is not taller than a popover should be" "$([[ $(echo "$m" | grep -o 'height=[0-9]*' | cut -d= -f2) -le 700 ]] && echo yes)" "yes"
check "reaction switches present" "$(cmd rows)" "Dance to music=true"
cmd showpanel >/dev/null
check "opening it makes the sprite notice (hop + '!')" "$(cmd state)" "badge=true"
sleep 1
s=$(cmd panelstate)
check "the real popover opens under the ball" "$s" "shown=true"
check "...with its picker tiles alive" "$s" "view=true"
cmd "click Roam around" >/dev/null; sleep 0.4
check "a switch flipped while the panel is open keeps it open" "$(cmd panelstate)" "shown=true"
cmd "click Roam around" >/dev/null
cmd closepanel >/dev/null; sleep 1
s=$(cmd panelstate)
check "closing frees the panel" "$s" "shown=false tiles=0"
check "...and its view" "$s" "view=false"

echo "music (Spotify, then Music.app)"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
s=$(cmd state)
check "spotify playing -> music on" "$s" "music=true"
check "note bubble + jiggle" "$s" "musicBubble=true jiggle=true"
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1
s=$(cmd state)
check "spotify paused -> everything removed" "$s" "music=false musicBubble=false jiggle=false"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "notes animate by default" "$(cmd state)" "cover=false notesAnim=true driftNotes=false"
check "cover replaces the notes in place" "$(cmd 'cover on')" "cover=true notesAnim=false driftNotes=true"
check "cover removed -> notes again" "$(cmd 'cover off')" "cover=false notesAnim=true driftNotes=false"
cmd 'cover on' >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1
check "music stops -> cover forgotten" "$(cmd state)" "cover=false notesAnim=false driftNotes=false"
post com.apple.Music.playerInfo "Player State=Playing"; sleep 1
check "Music.app playing -> music on" "$(cmd state)" "music=true"
post com.apple.Music.playerInfo "Player State=Stopped"; sleep 1
check "Music.app stopped -> off" "$(cmd state)" "music=false"
cmd "click Dance to music" >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "switch off -> Spotify ignored" "$(cmd state)" "music=false"
cmd "click Dance to music" >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "switch on again -> Spotify works" "$(cmd state)" "music=true"
cmd "open" >/dev/null; sleep 0.3
check "opening the menu while music plays -> '!' shows briefly" "$(cmd open)" "badge=true"
check "charger while music plays -> bolt shows over the music bubble" "$(cmd 'power 1 1 60')" "badge=true"
sleep 2
check "...and the music bubble is back afterwards, the bolt gone" "$(cmd state)" "badge=false"
check "music bubble still there" "$(cmd state)" "musicBubble=true"
mirrored() {   # does the bubble layer face the same way as the sprite right now?
  local st=$(cmd state)
  local a=$(echo "$st" | grep -o 'axisFlip=[-0-9.]*' | cut -d= -f2) b=$(echo "$st" | grep -o 'spriteFlip=[-0-9.]*' | cut -d= -f2)
  python3 -c "import sys; a,b=float('$a'),float('$b'); sys.exit(0 if (abs(a)<0.3 or abs(b)<0.3 or (a<0)==(b<0)) else 1)" && echo "same:$a:$b" || echo "DIFFERENT:$a:$b"
}
check "bubble mirrors with the sprite" "$(mirrored)" "same:"
cmd "click Face the other way" >/dev/null; sleep 2
check "still mirrors after Face the other way is toggled" "$(mirrored)" "same:"
cmd "click Face the other way" >/dev/null; sleep 2
check "and when toggled back" "$(mirrored)" "same:"
side() {   # the bubble sits on the mirrored side of the sprite, and is drawn un-mirrored (its text reads forwards)
  local st=$(cmd state)
  local ax=$(echo "$st" | grep -o 'axisFlip=[-0-9.]*' | cut -d= -f2) d=$(echo "$st" | grep -o 'bubbleDelta=[-0-9.]*' | cut -d= -f2) n=$(echo "$st" | grep -o 'bubbleNet=[-0-9.]*' | cut -d= -f2)
  python3 -c "import sys; ax,d,n=float('$ax'),float('$d'),float('$n'); sys.exit(0 if (n>0.5 and abs(abs(d)-12)<2.5 and ((d>0)==(ax>0) or abs(ax)<0.3)) else 1)" && echo "side-ok:$ax:$d:$n" || echo "BAD:$ax:$d:$n"
}
cmd "bubbleoffset 12" >/dev/null; sleep 0.6
check "offset bubble: on the sprite's side, glyph facing forward (frame mirrors)" "$(side)" "side-ok"
cmd "click Face the other way" >/dev/null; sleep 2
check "Face the other way on: bubble and tail move to the other side, glyph still faces forward" "$(side)" "side-ok"
cmd "click Face the other way" >/dev/null; sleep 2
check "Face the other way off again: same" "$(side)" "side-ok"
cmd "bubbleoffset 0" >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.5
cmd "power 1 0 100" >/dev/null; sleep 1.5
check "opening the menu without music -> '!' bubble" "$(cmd open)" "badge=true"
sleep 1.5

echo "screen lock"
post com.apple.screenIsLocked; sleep 1.2
s=$(cmd state)
check "lock -> asleep" "$s" "asleep=true"
check "lock -> ball shows z" "$s" "icon=asleep"
post com.apple.screenIsUnlocked; sleep 1.2
s=$(cmd state)
check "unlock -> awake" "$s" "asleep=false"
check "unlock -> ball in full colour" "$s" "icon=out"
cmd "click Sleep when locked" >/dev/null
post com.apple.screenIsLocked; sleep 1
check "Sleep when locked off -> stays awake" "$(cmd state)" "asleep=false"
post com.apple.screenIsUnlocked; cmd "click Sleep when locked" >/dev/null

echo "battery and charger"
cmd "initialpower 0 0 80" >/dev/null
check "normal battery -> normal speed" "$(cmd state)" "speedFactor=1.0"
check "low battery -> slow + frown" "$(cmd 'power 0 0 15')" "factor=0.5 badge=true"
check "charging -> quicker + lightning bolt" "$(cmd 'power 1 1 50')" "factor=1.4 badge=true"
check "full + plugged -> normal" "$(cmd 'power 1 0 100')" "factor=1.0"
sleep 1.5
check "unplugged with plenty of battery -> no frown" "$(cmd 'power 0 0 80')" "badge=false"
sleep 0.5; cmd 'power 1 1 15' >/dev/null; sleep 1.6
check "unplugged while low -> frown" "$(cmd 'power 0 0 15')" "badge=true"
sleep 1.5; cmd 'power 1 0 100' >/dev/null

echo "sleeping window"
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 1.2
s=$(cmd state)
check "inside the window -> night + asleep" "$s" "night=true"
check "inside the window -> asleep" "$s" "asleep=true"
cmd wake >/dev/null
check "woken by Wake -> strolls, then dozes off again" "$(until_state 'asleep=true' 40)" "asleep=true"
cmd "times $(rel 1) $(rel -1)" >/dev/null; sleep 1.5       # wraps past midnight, excludes now
check "wrapped window excluding now -> awake" "$(cmd state)" "asleep=false"
cmd "times 3 3" >/dev/null

echo "switches (click and revert)"
for t in "Face the other way" "Roam around"; do
  before=$(cmd rows | grep -o "$t=[a-z]*")
  cmd "click $t" >/dev/null; after=$(cmd rows | grep -o "$t=[a-z]*")
  [[ "$before" != "$after" ]] && { pass=$((pass+1)); echo "  ok    $t flips ($before -> $after)" } || { fail=$((fail+1)); echo "  FAIL  $t did not flip" }
  cmd "click $t" >/dev/null
done

echo "sprite-attached bubbles (the menu '!') also keep their glyph forward when flipped"
cmd "click Face the other way" >/dev/null; sleep 2
cmd "open" >/dev/null; sleep 0.25
check "flipped: the '!' bubble's glyph faces forward" "$(cmd state)" "badgeNet=1.0"
sleep 1.4; cmd "click Face the other way" >/dev/null; sleep 2
cmd "open" >/dev/null; sleep 0.25
check "not flipped: same" "$(cmd state)" "badgeNet=1.0"
sleep 1.4

echo "build buddy (windowwalker://build/..., sent by the zsh hook)"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "music plays first (the build must outrank it)" "$(cmd state)" "musicBubble=true"
cmd "url windowwalker://build/start?tool=swift&id=7" >/dev/null; sleep 1.2
s=$(cmd state)
check "build starts -> hammer bubble with the tool badge" "$s" "build=swift buildBubble=true"
check "music is outranked while a build runs" "$s" "musicBubble=false"
cmd "build start npm 8" >/dev/null
check "two builds: the newest tool shows" "$(cmd state)" "build=npm"
check "one passes: the other stays, the verdict pops" "$(cmd 'build pass npm 8')" "build=swift buildBubble=true"
check "...and a cheer-bubble shows over it" "$(cmd state)" "badge=true"
s=$(cmd 'build fail swift 7')
check "other fails: hammer gone" "$s" "build=none buildBubble=false"
check "...and the cross verdict pops" "$s" "badge=true"
sleep 5
s=$(cmd state)
check "verdict leaves after a few seconds" "$s" "badge=false"
check "music is back once the build is over" "$s" "musicBubble=true"
cmd "build start xcode 9" >/dev/null; cmd "build end xcode 9" >/dev/null
s=$(cmd state)
check "cancelled build (Ctrl-C): hammer gone" "$s" "build=none buildBubble=false"
check "...and no verdict bubble" "$s" "badge=false"
cmd "click Build buddy" >/dev/null
check "switch off -> builds ignored" "$(cmd 'build start make 1')" "build=none"
cmd "click Build buddy" >/dev/null
check "switch on again -> builds work" "$(cmd 'build start make 1')" "build=make"
cmd "build reset" >/dev/null

echo "claude code (top priority: Claude > music > menu click > wander / sleeping)"
cmd "times 3 3" >/dev/null; sleep 0.5
cmd "url windowwalker://claude/working?session=a" >/dev/null; sleep 1.5
s=$(cmd state)
check "working -> spark bubble" "$s" "claude=working claudeBubble=true"
check "working -> keeps walking" "$s" "walking=true"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1.2
check "music is outranked while Claude works" "$(cmd state)" "music=true musicBubble=false"
check "menu click '!' still shows briefly over Claude" "$(cmd open)" "badge=true"
sleep 2
check "...and Claude's bubble stays" "$(cmd state)" "claudeBubble=true"
cmd "url windowwalker://claude/waiting?session=a" >/dev/null; sleep 1.5
s=$(cmd state)
check "waiting -> ask bubble" "$s" "claude=waiting claudeBubble=true"
check "waiting -> stands still" "$s" "walking=false"
cmd "url windowwalker://claude/working?session=b" >/dev/null; sleep 1.2
check "two sessions: one waiting, one working -> waiting wins" "$(cmd state)" "claude=waiting"
cmd "url windowwalker://claude/working?session=a" >/dev/null; sleep 1.2
check "both working -> working (and walking again)" "$(cmd state)" "claude=working"
cmd "url windowwalker://claude/done?session=a" >/dev/null; sleep 1
check "one done, one still working -> working" "$(cmd state)" "claude=working"
cmd "url windowwalker://claude/done?session=b" >/dev/null; sleep 1.2
check "all done -> cheer with the check bubble" "$(cmd state)" "claude=done claudeBubble=true"
check "the cheer ends by itself, back to normal" "$(until_state 'claude=none' 14)" "claude=none"
check "music takes over again once Claude is idle" "$(cmd state)" "musicBubble=true"
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 1.5
check "night: asleep" "$(cmd state)" "asleep=true"
cmd "url windowwalker://claude/working?session=z" >/dev/null; sleep 2
s=$(cmd state)
check "Claude wakes the sleeping sprite" "$s" "asleep=false"
check "and shows its bubble" "$s" "claude=working"
cmd "url windowwalker://claude/end?session=z" >/dev/null
check "Claude over -> bedtime applies again" "$(until_state 'asleep=true' 8)" "asleep=true"
cmd "times 3 3" >/dev/null; sleep 1.5
cmd "claudettl 2 2" >/dev/null
cmd "url windowwalker://claude/working?session=t" >/dev/null; sleep 1
check "session that never ends: working at first" "$(cmd state)" "claude=working"
sleep 3.5
check "...and given up after its expiry (no polling, one timer)" "$(cmd state)" "claude=none"
cmd "claudettl 150 900" >/dev/null
cmd "click Claude Code" >/dev/null
cmd "url windowwalker://claude/working?session=q" >/dev/null; sleep 1
check "switch off -> Claude events ignored" "$(cmd state)" "claude=none"
cmd "click Claude Code" >/dev/null

echo "claude code via its own session registry (~/.claude/sessions, no hooks needed)"
RT=1000
reg() { RT=$((RT+1000)); printf '{"pid":%s,"sessionId":"reg1","status":"%s","statusUpdatedAt":%s}' $PID "$1" $RT > $T/sessions/$PID.json; }
cmd "times 3 3" >/dev/null; sleep 0.5
reg busy; sleep 1.5
check "registry says busy -> working" "$(cmd state)" "claude=working claudeBubble=true"
reg waiting; sleep 1.5
check "registry says waiting -> waiting" "$(cmd state)" "claude=waiting"
reg busy; sleep 1.5
check "busy again -> working" "$(cmd state)" "claude=working"
reg idle; sleep 1.5
check "busy -> idle -> the cheer" "$(cmd state)" "claude=done"
check "and back to normal by itself" "$(until_state 'claude=none' 14)" "claude=none"
reg busy; sleep 1.5; rm -f $T/sessions/$PID.json; sleep 1.5
check "session file removed -> Claude over" "$(cmd state)" "claude=none"
reg busy; sleep 1.5
printf '{"pid":' > $T/sessions/$PID.json; sleep 1.5      # caught half-written (Claude rewrites the file in place)
check "half-written file: keeps the last known state instead of dropping it" "$(cmd state)" "claude=working"
reg idle; sleep 1.5
check "...and the finish that follows is not missed (cheer)" "$(cmd state)" "claude=done"
check "...back to normal" "$(until_state 'claude=none' 14)" "claude=none"
reg idle; sleep 1.2
reg busy; reg idle; sleep 1.8                             # a whole busy -> idle turn between two scans
check "a turn that started and finished between two scans still cheers" "$(cmd state)" "claude=done"
check "...and ends" "$(until_state 'claude=none' 14)" "claude=none"
rm -f $T/sessions/$PID.json; sleep 1
sleep 300 & SP=$!
printf '{"pid":%s,"sessionId":"dies","status":"busy","statusUpdatedAt":1}' $SP > $T/sessions/$SP.json; sleep 1.5
check "another session working" "$(cmd state)" "claude=working"
kill $SP 2>/dev/null                                      # the process dies with no file event at all
check "its process died silently: the sprite recovers by itself (self-healing re-check)" "$(until_state 'claude=none' 18)" "claude=none"
rm -f $T/sessions/$SP.json
printf '{"pid":999999,"sessionId":"ghost","status":"busy"}' > $T/sessions/999999.json; sleep 1.5
check "a stale file of a dead process is ignored" "$(cmd state)" "claude=none"
rm -f $T/sessions/999999.json

echo "meeting mode (camera / mic in use) and reset"
cmd "times 3 3" >/dev/null; sleep 0.5
cmd "meeting on" >/dev/null; sleep 1.8
s=$(cmd state)
check "meeting: the sprite hides" "$s" "visible=false"
check "meeting: flagged" "$s" "meeting=true"
cmd "url windowwalker://claude/working?session=m1" >/dev/null; sleep 1
check "even Claude can't bring it back during a meeting" "$(cmd state)" "visible=false"
cmd "url windowwalker://claude/end?session=m1" >/dev/null
cmd "meeting off" >/dev/null; sleep 2.2
s=$(cmd state)
check "meeting over: the sprite is back" "$s" "visible=true"
check "...and the ball is in full colour again" "$s" "icon=out"
cmd "click Face the other way" >/dev/null; cmd "click Dance to music" >/dev/null; sleep 0.5
check "settings changed (flipped, music off)" "$(cmd state)" "flipped=true"
cmd "reset" >/dev/null; sleep 1.5
s=$(cmd state)
check "reset: direction back to normal" "$s" "flipped=false"
check "reset: reactions back on" "$s" "reactMusic=true"

echo "offline buddy"
cmd "times 3 3" >/dev/null; sleep 1.5   # never asleep (the real clock may be inside the default bedtime window)
cmd "offline on" >/dev/null; sleep 1.2
check "internet drops -> flagged" "$(cmd state)" "offline=true"
check "...and the hero card says so" "$(cmd status)" "No internet connection"
cmd "offline off" >/dev/null; sleep 0.5
check "internet back -> normal again" "$(cmd state)" "offline=false"
check "...status back to walking" "$(cmd status)" "Walking"

echo "focus timer (1 'minute' = 1 second here)"
cmd "times 3 3" >/dev/null; sleep 0.3
cmd "focus 4 3" >/dev/null; sleep 1
s=$(cmd state)
check "focus: running" "$s" "focusPhase=focusing"
check "focus: hourglass bubble" "$s" "focusBubble=true"
check "focus: status says so" "$(cmd status)" "Focus:"
cmd "url windowwalker://claude/working?session=f1" >/dev/null; sleep 0.8
check "Claude outranks the focus timer" "$(cmd status)" "Claude is working"
cmd "url windowwalker://claude/end?session=f1" >/dev/null; sleep 3.2
s=$(cmd state)
check "focus over -> break" "$s" "focusPhase=breaking"
check "break: napping" "$s" "asleep=true"
check "break: status" "$(cmd status)" "Break:"
s=$(until_state 'focusPhase=idle' 6)
check "break over -> idle" "$s" "focusPhase=idle"
sleep 1.5
check "...and awake again" "$(cmd state)" "asleep=false"
cmd "focus 30 5" >/dev/null; sleep 0.8; cmd "focusstop" >/dev/null; sleep 0.8
s=$(cmd state)
check "stopping a focus clears everything" "$s" "focusPhase=idle"
check "...and the hourglass" "$s" "focusBubble=false"

echo "calendar heads-up (injected event)"
cmd "calendar 5 Standup" >/dev/null; sleep 1
check "before the heads-up time: nothing yet" "$(cmd status)" "Walking"
sleep 2.8
check "heads-up: the hero card names the event" "$(cmd status)" "Standup in"
sleep 3
check "event started: back to normal" "$(cmd status)" "Walking"

echo "wardrobe"
alt=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 3p)
if [[ -n "$alt" ]]; then
  home=$(cmd state | sed 's/.*sprite=//')
  cmd "pair com.test.a ${alt:t:r}" >/dev/null
  cmd "wardrobe on" >/dev/null
  cmd "frontapp com.test.a" >/dev/null; sleep 3.5
  check "paired app in front -> its buddy" "$(cmd state)" "${alt:t}"
  cmd "frontapp com.test.b" >/dev/null; sleep 3.5
  check "another app -> back to the usual buddy" "$(cmd state)" "${home:t}"
  cmd "frontapp com.test.a" >/dev/null; sleep 3.5
  cmd "wardrobe off" >/dev/null; sleep 3.5
  check "switch off -> usual buddy again" "$(cmd state)" "${home:t}"
fi

echo "each buddy remembers its own settings"
A=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 3p); B=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 4p)
if [[ -n "$A" && -n "$B" ]]; then
  cmd "use $A" >/dev/null; sleep 2.5
  cmd "url windowwalker://speed/45" >/dev/null; cmd "url windowwalker://size/30" >/dev/null; cmd "click Face the other way" >/dev/null; sleep 1.2
  check "buddy A: its own values" "$(cmd state)" "mine=speed:45.0,size:30.0"
  cmd "use $B" >/dev/null; sleep 2.5
  check "buddy B (never adjusted) starts at the defaults, not at A's values" "$(cmd state)" "mine=speed:20.0,size:48.0"
  cmd "url windowwalker://speed/70" >/dev/null; cmd "url windowwalker://size/50" >/dev/null; cmd "click Roam around" >/dev/null; sleep 1.2
  check "buddy B: changed on its own" "$(cmd state)" "mine=speed:70.0,size:50.0"
  cmd "use $A" >/dev/null; sleep 3
  s=$(cmd state)
  check "back to A: its speed and size are back" "$s" "mine=speed:45.0,size:30.0"
  check "...and its flip, without roaming" "$s" "flip:true,wander:false"
  cmd "use $B" >/dev/null; sleep 3
  s=$(cmd state)
  check "back to B: its own again" "$s" "mine=speed:70.0,size:50.0"
  check "...with roaming, not flipped" "$s" "flip:false,wander:true"
  cmd "reset" >/dev/null; sleep 1.5
  check "reset forgets every buddy's values" "$(cmd state)" "mine=speed:20.0"
fi

echo "the GIF keeps animating after sleeping while hidden (woken with nothing on screen)"
cmd "times $(rel -1) $(rel 60)" >/dev/null; sleep 1.5
cmd "meeting on" >/dev/null; sleep 2.2
cmd "times 3 3" >/dev/null; sleep 1.5
cmd "meeting off" >/dev/null; sleep 2.8
s=$(cmd state)
check "back on screen and awake" "$s" "asleep=false"
check "...and the frames are playing (not stuck on one)" "$s" "frames=true"
cmd "reset" >/dev/null; sleep 1.5

echo "sprite swap and image formats"
other=$(ls ~/.window-walker/sprites/*/*.gif 2>/dev/null | sed -n 3p)
if [[ -n "$other" ]]; then
  cmd "use $other" >/dev/null; sleep 3
  s=$(cmd state)
  check "swapped sprite is active" "$s" "${other:t}"
  check "walking again after the swap" "$s" "transitioning=false"
fi
check "APNG decodes with its frame delays" "$(cmd "load $T/Test.png")" "frames=3 delays=0.20,0.30,0.40"

echo
echo "passed $pass, failed $fail"
[[ $fail -eq 0 ]]
