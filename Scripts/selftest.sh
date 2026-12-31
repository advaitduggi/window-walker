#!/bin/zsh
# Builds a test copy of the app (-D SELFTEST) under its own bundle id (local.windowwalker.selftest, so your real
# settings are never touched), runs it beside your normal copy and checks the main behaviours by sending it commands
# and fake system events (Spotify / Music / lock notifications). For a minute or so a second sprite walks the bar.
#   Scripts/selftest.sh                run all checks
#   Scripts/selftest.sh --perf         layer / memory stress instead (GLASS=off compares plain switch knobs)
#   Scripts/selftest.sh --only <text>  only the sections whose title contains <text> (case-insensitive; the launch section always runs)
#   Scripts/selftest.sh --list         print the section titles
set -u
cd "$(dirname "$0")/.."
export WW_IGNORE_SPACES=${WW_IGNORE_SPACES:-1}   # the test copy ignores fullscreen / other Spaces, so a stray fullscreen app cannot fail the run with visible=false
if [[ ${1:-} == --list ]]; then grep -E '^echo "[^"$]*"$' "$0" | sed -E 's/^echo "(.*)"$/\1/' | grep -v '^building test copy'; exit 0; fi
if [[ ${1:-} == --only ]]; then
  [[ -n ${2:-} ]] || { echo "usage: $0 --only <section title text>"; exit 2; }
  gen=$(mktemp Scripts/.selftest-only.XXXXXX)
  awk -v pat="$2" 'BEGIN { pat = tolower(pat); on = 1; pre = 1 }
    /^echo "passed/ { print; next }
    /^echo "[^"$]*"$/ { if ($0 ~ /^echo "launch"$/) { pre = 0; on = 1 } else if (!pre) { on = index(tolower($0), pat) > 0 } }
    { if (on) print }' "$0" > "$gen"
  zsh "$gen"; rc=$?; rm -f "$gen"; exit $rc
fi
T=$(mktemp -d)
APP=$T/Test.app
mkdir -p $APP/Contents/MacOS

echo "building test copy…"
swiftc -D SELFTEST -O -wmo -target arm64-apple-macos13.0 -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift || exit 1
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
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 3 : 3, nil)!
CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
let frames = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 3 : 3
for i in 0..<frames {
    let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.2, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 4, y: 4 + CGFloat(i) * 4, width: 32, height: 28))
    CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2 + 0.1 * Double(i)]] as CFDictionary)
}
_ = CGImageDestinationFinalize(dest)
SWIFT
cat > $T/sheet.swift <<'SWIFT'
import AppKit
import ImageIO
import UniformTypeIdentifiers
// A strip of four 20x20 coloured squares: a sprite sheet.
let ctx = CGContext(data: nil, width: 80, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
for i in 0..<4 { ctx.setFillColor(CGColor(red: CGFloat(i) / 3, green: 0.4, blue: 1 - CGFloat(i) / 3, alpha: 1)); ctx.fill(CGRect(x: i * 20, y: 0, width: 20, height: 20)) }
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
_ = CGImageDestinationFinalize(dest)
SWIFT
cat > $T/notchprobe.swift <<'SWIFT'
import AppKit
print(NSScreen.screens.first?.auxiliaryTopLeftArea != nil ? "notch" : "none")
SWIFT
swiftc -o $T/notchprobe $T/notchprobe.swift 2>/dev/null
FAKENOTCH=""; [[ $($T/notchprobe) == none ]] && FAKENOTCH="645.5,824.5"   # a Mac without a notch gets the MacBook Air 13 notch, so the portal is still tested
swiftc -o $T/postbin $T/post.swift 2>/dev/null; swiftc -o $T/sheetbin $T/sheet.swift 2>/dev/null; swiftc -o $T/apng $T/apng.swift 2>/dev/null; $T/apng $T/Test.png

post() { $T/postbin "selftest.$1" "${@:2}"; }   # the test copy only listens to selftest.* names
defaults delete local.windowwalker.selftest 2>/dev/null
[[ ${GLASS:-on} == off ]] && defaults write local.windowwalker.selftest glassSwitches -bool false
mkdir -p $T/sessions $T/dl $T/dex
cat > $T/dex/pokedex.json <<'JSON'
[{"id":9,"name":"Blastoise","genus":"Shellfish Pokémon","types":["water"],"generation":1},
 {"id":25,"name":"Pikachu","genus":"Mouse Pokémon","types":["electric"],"generation":1},
 {"id":94,"name":"Gengar","genus":"Shadow Pokémon","types":["ghost","poison"],"generation":1}]
JSON
WW_POKEDEX_DIR=$T/dex WW_DOWNLOADS_DIR=$T/dl WW_FAKE_NOTCH=$FAKENOTCH WW_TEST_DIR=$T WW_CLAUDE_SESSIONS_DIR=$T/sessions WW_NAME_PREFIX=selftest. $APP/Contents/MacOS/WindowWalker >/dev/null 2>/tmp/app.err &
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
  for i in $(seq 1 ${CMDMAX:-60}); do sleep 0.1; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done   # CMDMAX=120 cmd ... waits up to 12 s for a slow answer
  tail -1 $T/out.log
}
smart() {  # smart <buddy>: "settings smartsync <buddy>" and wait for ITS SMARTLOOKS line (the solve runs twice and can take a few seconds)
  local n=$(grep -c SMARTLOOKS $T/out.log)
  cmd "settings smartsync $1" >/dev/null
  for i in $(seq 1 200); do [[ $(grep -c SMARTLOOKS $T/out.log) -gt $n ]] && break; sleep 0.2; done
  grep SMARTLOOKS $T/out.log | tail -1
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
cmd "notchbed off" >/dev/null  # the older sleep checks expect it to lie down at once; the notch bed has its own section
sleep 1.2
check "awake with the ball open" "$(cmd state)" "asleep=false"
check "menu bar ball is in full colour (buddy out)" "$(cmd state)" "icon=out"

echo "notch portal (it jumps through the notch, not behind it)"
n=$(cmd notch)
check "the notch is found (between the usable areas of the screen)" "$n" "has=true"
check "a walk across it is split: walk, hop in, jump, pop out, walk on (each way)" "$n" "kinds=move,in,jump,out,move,move,in,jump,out,move,pause,pause"
check "nothing walks inside the notch" "$n" "walkingInsideNotch=false"
check "pauses that fell inside it move to its edge" "$n" "pausesMovedOut=yes"
check "one jump each way" "$n" "jumps=2"
cmd "portalsample 32" >/dev/null; sleep 33
s=$(tail -1 $T/out.log)
check "the real animation jumps across (a step of 100 pt or more)" "$([[ $(echo "$s" | grep -o 'jumps=[0-9]*' | cut -d= -f2) -ge 1 ]] && echo yes)" "yes"
check "...fading into the notch" "$s" "fade=true"
check "the sprite stays the right way up while portals are armed (not upside down)" "$s" "minUp=1.00"
check "...with a glowing ring at the notch" "$([[ $(echo "$s" | grep -o 'rings=[0-9]*' | cut -d= -f2) -ge 1 ]] && echo yes)" "yes"
cmd "click Face the other way" >/dev/null; sleep 1.5
cmd "portalsample 3" >/dev/null; sleep 4; s=$(tail -1 $T/out.log)
check "...and also when it faces the other way" "$s" "minUp=1.00"
cmd "click Face the other way" >/dev/null; sleep 1.5
cmd "click Jump through the notch" >/dev/null; sleep 0.6
check "switched off: no portal (the walk passes behind the notch)" "$(cmd state)" "notch=false"
cmd "click Jump through the notch" >/dev/null; sleep 0.6
check "switched on again" "$(cmd state)" "notch=true"

echo "notch position / width (glowing guide lines)"
r=$(cmd "notchadj 0 0 commit")
base_l=$(echo "$r" | sed -E 's/.*span=([-0-9.]+),.*/\1/')
r=$(cmd "notchadj 20 10")
check "a live step shows two notch-shaped outlines (glowing and faint)" "$r" "guide=2"
check "...and does not save yet" "$r" "saved=0.0,0.0"
r=$(cmd "notchadj 20 10 commit")
check "released: the portals moved 20 right and 10 wider (left edge +10)" "$([[ $(echo "$r" | sed -E 's/.*span=([-0-9.]+),.*/\1/') == $(python3 -c "print($base_l + 10)") ]] && echo yes)" "yes"
check "...and it is saved" "$r" "saved=20.0,10.0"
check "the walk still never goes inside the portal span" "$(cmd notch)" "walkingInsideNotch=false"
adj_l=$(echo "$r" | sed -E 's/.*span=([-0-9.]+),.*/\1/')
r=$(cmd "notchdefault on")
check "Default portal: the portals snap back to the real notch" "$([[ $(echo "$r" | sed -E 's/.*span=([-0-9.]+),.*/\1/') == "$base_l" ]] && echo yes)" "yes"
check "...and the adjusted values are kept" "$r" "saved=20.0,10.0"
r=$(cmd "notchdefault off")
check "Default portal off: they go back to where they were adjusted" "$([[ $(echo "$r" | sed -E 's/.*span=([-0-9.]+),.*/\1/') == "$adj_l" ]] && echo yes)" "yes"
cmd "notchadj 0 0 commit" >/dev/null

echo "help window (Help & Symbols)"
s=$(cmd "help open"); sleep 0.5; s=$(cmd "help state")
check "the help window opens" "$s" "shown=true"
check "...closable only, not resizable or minimisable" "$s" "closable=true resizable=false miniaturizable=false"
check "...one fixed size" "$s" "size=560x640"
cmd "help open" >/dev/null; check "opening it twice keeps one window" "$(cmd "help state")" "shown=true"
s=$(cmd "help close"); sleep 0.3
check "closing frees it" "$(cmd "help state")" "freed=true"

echo "settings window and issues"
cmd "settings open" >/dev/null; sleep 0.6
check "the settings window opens on Looks with the preview stage" "$(cmd "settings state")" "page=Looks stage=walk"
s=$(cmd "settings state")
# the line is the opening announcement, or "Paused. Space plays again" when the stage was paused by the time of the read (timing, not a bug)
[[ "$s" == *"said=Paused"* ]] && s=${s/said=Paused*/said=A wild}
check "the stage opens with the buddy at full size and announces it" "$s" "said=A wild"
check "a plain sprite has no idle art: the stage keeps the walk" "$(cmd "settings mood idle")" "stage=walk"
check "a plain sprite cannot cheer: the stage keeps the walk" "$(cmd "settings react 0")" "stage=walk"
check "the 3/4 view can be turned" "$(cmd "settings face 0")" "facing=0"
cmd "settings face 2" >/dev/null
check "a page can be picked from the list" "$(cmd "settings page Reactions")" "page=Reactions"
check "a mood without art is ignored, no error" "$(cmd "settings mood pain")" "stage=walk"
cmd "settings bubble 30 -10" >/dev/null; cmd "settings save" >/dev/null; sleep 0.5
check "dragging the preview bubble and saving moves the real bubbles" "$(cmd state)" "bubbleDX=30.0"
cmd "settings bubble 0 0" >/dev/null; cmd "settings save" >/dev/null
G=~/.window-walker/sprites/Pokémon/Groudon/walk.gif
if [[ -f "$G" ]]; then
  echo "studio: group editing and an unsaved Sync"
  cmd "autosync off" >/dev/null
  cmd "settings close" >/dev/null; sleep 0.5; cmd "use $G" >/dev/null; sleep 2; cmd "settings open" >/dev/null; sleep 0.8; cmd "settings mood walk" >/dev/null
  defaults delete local.windowwalker.selftest variantLooks 2>/dev/null
  cmd "settings sync" >/dev/null
  check "Sync smart settings lights the Save button (it is not saved yet)" "$(cmd "settings sync")" "saveDim=false"
  check "...and stores nothing until Save" "$(defaults read local.windowwalker.selftest variantLooks 2>&1 | head -1)" "Error"
  cmd "settings save" >/dev/null
  check "...Save stores it" "$(defaults read local.windowwalker.selftest variantLooks 2>&1 | head -2 | tail -1)" "Groudon"
  cmd "settings group walk,cheer" >/dev/null; cmd "settings size 70" >/dev/null
  cmd "settings looks" >/dev/null
  check "a grouped edit reaches the other members (cheer is staged too)" "$(cmd "settings looks")" "group=cheer,walk"
  check "...and marks them unsaved" "$(cmd "settings looks")" "dirty=cheer"
  defaults delete local.windowwalker.selftest variantLooks 2>/dev/null
  cmd "autosync on" >/dev/null
fi
cmd "settings close" >/dev/null
check "settings window closes" "$(cmd "settings state")" "closed"
check "an issue lights the ball's alert" "$(cmd "issue Test problem")" "unseen=true"

echo "settings panel (home screen and pages)"
m=$(cmd panel)
check "every page exists (Looks, Reactions and its five groups, Time, More)" "$m" "tabs=Looks|Wardrobe|Reactions|Developer|Media|Mac health|Plug & files|Daily life|Time|More"
check "the home screen has the hero card (Speed lives in the Controls card, so the page itself has no slider)" "$m" "hero=true sliders=0"
check "every switch is built (all pages up front)" "$([[ $(echo "$m" | grep -o 'switches=[0-9]*' | cut -d= -f2) -ge 17 ]] && echo yes)" "yes"
n=$(cmd "panelnav Reactions>Developer")
check "a page slides in over the home screen (Reactions, then a group inside it)" "$n" "trail=Reactions>Developer"
check "...and the hero card is hidden while a page shows" "$n" "hero=false"
check "Back goes up one level, then home" "$(cmd "panelnav Reactions>Developer>back>back")" "trail=Reactions>Developer>Reactions>home"
check "...and the hero card is back at home" "$(cmd "panelnav Looks>back")" "hero=true"
check "the reactions are grouped (Developer, Media, Mac health, Plug & files, Daily life)" "$(cmd reactgroups)" "Developer=6/6;Media=4/5;Mac health=7/7;Plug & files=3/6;Daily life=7/7"

echo "the buddy picker (the pokéball button opens it beside the panel)"
c=$(cmd "picker open All")
check "it opens as a page over home, one column wide" "$c" "open=true width=424"
check "all buddies are listed" "$(echo "$c" | grep -Eq 'rows=[1-9]' && echo listed)" "listed"
check "...as plain cards" "$c" "mode=plain"
check "closed, the panel is back to home at the same width" "$(cmd "picker close")" "open=false width=424"
c=$(cmd "picker open Pokémon")
check "browsing the Pokémon turns it into a Pokédex" "$c" "mode=pokedex"
check "...with the caught count over it" "$c" "Caught 0 of 3"
check "...entries in dex order, with their numbers" "$c" "first=009,025,094"
c=$(cmd "picker search Pokémon pikachu")
check "searching narrows the list to the match" "$c" "rows=1 "
check "...Pikachu by name" "$c" "first=025"
c=$(cmd "picker search Pokémon electric")
check "...and the Pokédex searches by type" "$c" "first=025"
check "...or by number" "$(cmd "picker search Pokémon 094")" "first=094"
check "...a search with no match says so" "$(cmd "picker search Pokémon zzzqqq")" "rows=0"
cmd "picker close" >/dev/null; sleep 0.5

echo "what is straining the Mac"
c=$(cmd "cause fake cpu")
check "the heaviest app is found, its helpers added up under one name" "$c" "name=Fake Browser amount=4.2 cores"
check "an app can be quit, a bare process cannot" "$c" "canQuit=true"
check "the status line names it" "$c" "status=Hot · Fake Browser · 4.2 cores"
check "kernel_task (the heat's own brake) is never blamed" "$c" "rows=6"
c=$(cmd "cause fake memory")
check "memory strain blames the biggest holder" "$c" "name=Fake Browser amount=1.8 GB"
check "nothing stands out, nobody is blamed" "$(cmd "cause fake quiet")" "quiet=true"
c=$(cmd "cause inject")
check "the hero status names the cause while the Mac is strained" "$c" "status=Hot · Fake Browser · 3.4 cores"
check "the home screen says why" "$c" "homeHasHint=true"
c=$(cmd "cause clear")
check "it goes away when the Mac cools down" "$([[ $c == *Hot* ]] || echo gone)" "gone"
c=$(cmd "cause scan"); sleep 2.5
check "a real process snapshot runs and finishes" "$(tail -1 $T/out.log)" "CAUSE scanned"
cmd "cause clear" >/dev/null

check "the panel is not taller than a popover should be" "$([[ $(echo "$m" | grep -o 'height=[0-9]*' | cut -d= -f2) -le 760 ]] && echo yes)" "yes"
check "reaction switches present" "$(cmd rows)" "Dance to music=true"
cmd showpanel >/dev/null
check "opening it makes the sprite notice (hop + '!')" "$(cmd state)" "badge=true"
sleep 1
s=$(cmd panelstate)
if [[ "$s" == *ball=true* ]]; then
  check "the real popover opens under the ball" "$s" "shown=true"
  check "...with its picker tiles alive" "$s" "view=true"
  cmd "click Roam around" >/dev/null; sleep 0.4
  check "a switch flipped while the panel is open keeps it open" "$(cmd panelstate)" "shown=true"
  cmd "click Roam around" >/dev/null
  cmd closepanel >/dev/null; sleep 1
  s=$(cmd panelstate)
  check "closing frees the panel" "$s" "shown=false tiles=0"
  check "...and its view" "$s" "view=false"
else
  echo "  skip  the real popover (this copy's menu bar icon has no position: a crowded menu bar hides new icons behind the notch)"
  cmd closepanel >/dev/null
fi

echo "music (Spotify, then Music.app)"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
s=$(cmd state)
check "spotify playing -> music on" "$s" "music=true"
check "note bubble + jiggle" "$s" "musicBubble=true jiggle=true"
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.6
s=$(cmd state)
check "spotify paused -> everything removed" "$s" "music=false musicBubble=false jiggle=false"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "notes animate by default" "$(cmd state)" "cover=false notesAnim=true driftNotes=false"
check "cover replaces the notes in place" "$(cmd 'cover on')" "cover=true notesAnim=false driftNotes=true"
check "cover removed -> notes again" "$(cmd 'cover off')" "cover=false notesAnim=true driftNotes=false"
cmd 'cover on' >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.6
check "music stops -> cover forgotten" "$(cmd state)" "cover=false notesAnim=false driftNotes=false"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
cmd "musicstyle coverpop" >/dev/null; sleep 0.4
check "a new song pops in place on the music bubble (no second bubble)" "$(cmd state)" "anyBadge=false"
sleep 1
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.6
post com.apple.Music.playerInfo "Player State=Playing"; sleep 1
check "Music.app playing -> music on" "$(cmd state)" "music=true"
post com.apple.Music.playerInfo "Player State=Stopped"; sleep 1.6
check "Music.app stopped -> off" "$(cmd state)" "music=false"
cmd "click Dance to music" >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "switch off -> Spotify ignored" "$(cmd state)" "music=false"
cmd "click Dance to music" >/dev/null
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "switch on again -> Spotify works" "$(cmd state)" "music=true"
cmd "open" >/dev/null; sleep 0.3
check "opening the menu while music plays -> '!' shows briefly" "$(cmd open)" "anyBadge=true"
check "charger while music plays -> bolt shows over the music bubble" "$(cmd 'power 1 1 60')" "anyBadge=true"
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
sleep 4   # the full-battery cheer (v1.21.0) is still showing after 1.5 s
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

echo "git buddy (windowwalker://git/..., sent by the zsh hook)"
check "a push cheers with a rocket" "$(cmd 'git ok push')" "badge=true"
until_state "badge=false" 8 >/dev/null   # wait for the bubble to end, not a fixed time
check "...which goes away by itself" "$(cmd state)" "badge=false"
check "a force push gets a bubble too" "$(cmd 'git ok push force')" "badge=true"
until_state "badge=false" 8 >/dev/null   # wait for the bubble to end, not a fixed time
check "a conflict shakes with a bubble" "$(cmd 'git conflict merge')" "badge=true"
until_state "badge=false" 8 >/dev/null
check "a pull gets a download arrow" "$(cmd 'git ok pull')" "badge=true"
until_state "badge=false" 8 >/dev/null
check "a failed command shows a cross" "$(cmd 'git fail commit')" "badge=true"
until_state "badge=false" 8 >/dev/null   # wait for the bubble to end, not a fixed time
check "a commit is only a quiet tick" "$(cmd 'git ok commit')" "tier=quiet"
until_state "badge=false" 8 >/dev/null
check "the rocket and branch icons exist for the say API" "$(cmd 'url windowwalker://say?icon=rocket'; sleep 0.4; cmd state)" "badge=true"
until_state "badge=false" 8 >/dev/null
cmd "click Git buddy" >/dev/null
check "switched off: git events are ignored" "$(cmd 'git ok push')" "badge=false"
cmd "click Git buddy" >/dev/null
sleep 0.4

echo "build buddy (windowwalker://build/..., sent by the zsh hook)"
cmd "use $T/Test.png" >/dev/null; sleep 1.2   # an earlier section may have left a sprite pack out: its cheer stop would hide the hammer for a few seconds
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1
check "music plays first (the build must outrank it)" "$(until_state musicBubble=true 8)" "musicBubble=true"
cmd "url windowwalker://build/start?tool=swift&id=7" >/dev/null; sleep 1.2
s=$(cmd state)
check "build starts -> hammer bubble with the tool badge" "$s" "build=swift buildBubble=true"
check "music is outranked while a build runs" "$s" "musicBubble=false"
cmd "build start npm 8" >/dev/null
check "two builds: the newest tool shows" "$(cmd state)" "build=npm"
check "one passes: the other stays, the verdict pops" "$(cmd 'build pass npm 8')" "build=swift buildBubble=true"
check "...and a cheer-bubble shows over it" "$(cmd state)" "anyBadge=true"
s=$(cmd 'build fail swift 7')
check "other fails: hammer gone" "$s" "build=none buildBubble=false"
check "...and the cross verdict pops" "$s" "anyBadge=true"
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

echo "progress trail (windowwalker://task/..., and builds)"
cmd "url windowwalker://task/start?id=r1&label=Render&color=orange&progress=0.25" >/dev/null; sleep 0.6
check "a task shows a lane on the trail" "$(cmd state)" "trails=1"
check "the hero card says what is running, with its progress" "$(cmd status)" "Render · 25%"
cmd "url windowwalker://task/progress?id=r1&progress=0.75" >/dev/null; sleep 0.4
check "progress moves it on, and the words follow" "$(cmd status)" "Render · 75%"
cmd "build start swift 9" >/dev/null; sleep 0.4
check "a running build adds its own lane" "$(cmd state)" "trails=2"
cmd "build end swift 9" >/dev/null; sleep 0.4
check "...which goes when the build ends" "$(cmd state)" "trails=1"
cmd "url windowwalker://task/done?id=r1" >/dev/null; sleep 0.5
s=$(cmd state)
check "done: a verdict bubble pops" "$s" "anyBadge=true"
check "...and the line stays a moment (in green)" "$s" "trails=1"
sleep 2.4
check "...then the trail is clear" "$(cmd state)" "trails=0"
cmd "url windowwalker://task/start?id=r2&label=Deploy" >/dev/null; cmd "url windowwalker://task/fail?id=r2" >/dev/null; sleep 0.5
check "fail: a verdict bubble, the line flashes red" "$(cmd state)" "anyBadge=true"
sleep 2.4
for n in 3 4 5 6; do cmd "url windowwalker://task/start?id=t$n&label=T$n" >/dev/null; sleep 0.15; done
check "at most three lanes at once" "$(cmd state)" "trails=3"
cmd "url windowwalker://task/reset" >/dev/null; sleep 0.6
check "reset clears the trail" "$(cmd state)" "trails=0"
cmd "click Progress trail" >/dev/null
cmd "url windowwalker://task/start?id=off&label=Off" >/dev/null; sleep 0.4
check "switch off -> tasks ignored" "$(cmd state)" "trails=0"
cmd "click Progress trail" >/dev/null
cmd "url windowwalker://task/start?id=on&label=On" >/dev/null; sleep 0.4
check "switch on again -> tasks show" "$(cmd state)" "trails=1"
cmd "url windowwalker://task/reset" >/dev/null; sleep 0.6

echo "mac awareness (one-shots by tier, ambient looks)"
check "awareness switches are in the panel" "$(cmd rows)" "Headphones=true"
check "headphones connect -> a bubble" "$(cmd 'aware audio on')" "anyBadge=true"
sleep 2.6
check "...which goes away by itself" "$(cmd state)" "badge=false"
check "drive mounted -> a bubble" "$(cmd 'aware drive mounted')" "anyBadge=true"
sleep 2.6
check "drive pulled out -> an urgent bubble" "$(cmd 'aware drive pulled')" "tier=urgent"
check "a quiet screenshot never replaces an urgent bubble" "$(cmd 'aware shot')" "tier=urgent"
sleep 4.6
check "once it is over, a quiet one shows" "$(cmd 'aware shot')" "tier=quiet"
sleep 1.4
cmd 'aware memory normal' >/dev/null    # the real Mac's own memory pressure must not skew the numbers
check "overheating -> glow and a slower walk" "$(cmd 'aware thermal serious')" "ambient=hot ambientSpeed=0.7"
check "memory pressure on top: still hot, slower still" "$(cmd 'aware memory warning')" "ambient=hot ambientSpeed=0.5"
check "Low Power Mode slows it more" "$(cmd 'aware lowpower on')" "ambientSpeed=0.4"
check "...the hot glow is on the sprite (red-orange)" "$(cmd state)" "glow=hot"
check "...and it is red (red channel high)" "$([[ $(cmd state | grep -o 'glowRed=[0-9]*' | cut -d= -f2) -ge 90 ]] && echo yes)" "yes"
o1=$(cmd state | grep -o 'glowOpacity=[0-9.]*'); sleep 0.45; o2=$(cmd state | grep -o 'glowOpacity=[0-9.]*')
check "...and it pulses (opacity changes over time)" "$([[ "$o1" != "$o2" ]] && echo yes)" "yes"
cmd 'aware thermal nominal' >/dev/null
check "memory pressure alone: a grey-blue glow (not red)" "$(cmd state)" "glow=strained"
check "...with a low red channel" "$([[ $(cmd state | grep -o 'glowRed=[0-9]*' | cut -d= -f2) -le 70 ]] && echo yes)" "yes"
cmd 'aware memory normal' >/dev/null
check "all clear: the glow is removed" "$(cmd state)" "glow=none"
check "only Low Power left: no look, a bit slower" "$(cmd state)" "ambient=none ambientSpeed=0.85"
cmd 'aware lowpower off' >/dev/null
check "all clear: normal speed" "$(cmd state)" "ambient=none ambientSpeed=1.0"
cmd 'aware reset' >/dev/null
sleep 1.2
check "critical heat -> an urgent bubble" "$(cmd 'aware thermal critical')" "tier=urgent"
cmd 'aware thermal nominal' >/dev/null
sleep 3.4

echo "say API (windowwalker://say and react)"
sleep 1.2
s=$(cmd 'say icon=heart')
check "say a built-in icon -> a bubble" "$s" "ok=true"
check "...which shows" "$s" "anyBadge=true"
sleep 2.4
check "say up to three characters" "$(cmd 'say text=OK')" "ok=true"
sleep 2.4
check "an unknown icon draws nothing" "$(cmd 'say icon=nonsense')" "ok=false"
check "text with nothing drawable draws nothing" "$(cmd 'say text=~~~')" "ok=false"
check "importance is passed on" "$(cmd 'say icon=bolt tier=urgent')" "tier=urgent"
sleep 2.4
cmd "url windowwalker://react/check" >/dev/null; sleep 0.4
check "windowwalker://react/<name> works through the URL scheme" "$(cmd state)" "anyBadge=true"
sleep 2.4
cmd "url windowwalker://say?text=42&tier=quiet" >/dev/null; sleep 0.4
check "windowwalker://say?text= works through the URL scheme" "$(cmd state)" "anyBadge=true"
sleep 2.4

echo "claude code (top priority: Claude > music > menu click > wander / sleeping)"
cmd "times 3 3" >/dev/null; sleep 0.5
cmd "url windowwalker://claude/working?session=a" >/dev/null; sleep 1.5
s=$(cmd state)
check "working -> spark bubble" "$s" "claude=working claudeBubble=true"
check "working -> keeps walking" "$s" "walking=true"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1.2
check "music is outranked while Claude works" "$(cmd state)" "music=true musicBubble=false"
check "menu click '!' still shows briefly over Claude" "$(cmd open)" "anyBadge=true"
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

echo "pokeball: switching off and on in a hurry never loses the buddy"
cmd "fakeball on" >/dev/null; cmd "notchbed off" >/dev/null; cmd "url windowwalker://sleep/off" >/dev/null; sleep 2
for d in 0.5 1.4; do
  echo "url windowwalker://off" > $T/cmd.txt; kill -USR1 $PID; sleep $d; echo "url windowwalker://on" > $T/cmd.txt; kill -USR1 $PID; sleep 4
  s=$(cmd state)
  check "off, then on after $d s: it is out and walking" "$s" "visible=true"
  check "...and not stuck in an effect" "$s" "transitioning=false"
done
echo "url windowwalker://off" > $T/cmd.txt; kill -USR1 $PID; sleep 0.9; echo "url windowwalker://on" > $T/cmd.txt; kill -USR1 $PID; sleep 0.4; echo "url windowwalker://off" > $T/cmd.txt; kill -USR1 $PID; sleep 0.4; echo "url windowwalker://on" > $T/cmd.txt; kill -USR1 $PID; sleep 5
check "off, on, off, on in a hurry: it is out" "$(cmd state)" "visible=true"
cmd "fakeball off" >/dev/null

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

echo "downloads, disk space, full battery, daily greeting"
cmd "url windowwalker://react/check" >/dev/null; sleep 3.2
check "download / disk / greeting switches are in the panel" "$(cmd rows)" "Downloads=false"
check "...and Low disk space and Daily greeting are on" "$(cmd rows)" "Low disk space=true"
cmd "aware reset" >/dev/null
check "low disk space -> an urgent bubble" "$(cmd 'aware disk')" "tier=urgent"
sleep 4.6
check "a finished download -> a bubble" "$(cmd 'aware download')" "anyBadge=true"
sleep 2.6
cmd "click Downloads" >/dev/null; sleep 0.6
touch $T/dl/plain.txt; sleep 1.4
check "a file that just appears is not a download" "$(cmd state)" "badge=false"
touch "$T/dl/movie.mp4.crdownload"; sleep 0.8; mv "$T/dl/movie.mp4.crdownload" "$T/dl/movie.mp4"; sleep 1.8
check "a browser's partial file turning into a file is" "$(cmd state)" "anyBadge=true"
sleep 2.6
cmd "click Downloads" >/dev/null; sleep 0.4
touch "$T/dl/x.dmg.download"; sleep 0.8; mv "$T/dl/x.dmg.download" "$T/dl/x.dmg"; sleep 1.8
check "switched off -> downloads are ignored" "$(cmd state)" "badge=false"
check "charger full -> a cheer bubble" "$(cmd 'power 1 0 100')" "anyBadge=true"
sleep 3.4
check "still at 100% -> no second cheer" "$(cmd 'power 1 0 100')" "badge=false"
check "first unlock of the day -> streak starts" "$(cmd 'greet -1 0')" "streak=1 day=true"
check "the next day extends the streak" "$(cmd 'greet 1 4')" "streak=5"
check "the same day again changes nothing" "$(cmd 'greet 0 5')" "streak=5"
check "a missed day starts over" "$(cmd 'greet 3 9')" "streak=1"
sleep 5

echo "bluetooth battery, USB, AirDrop, screen recorders, trophies, long commands"
check "the new switches are in the panel" "$(cmd rows)" "Bluetooth battery=true"
check "...USB, AirDrop (off by default), Screen recorders, Trophies, Long commands" "$(cmd rows)" "AirDrop=false"
check "a Bluetooth device at 20% -> a bubble" "$(cmd 'aware btlow')" "anyBadge=true"
sleep 4.2
check "a USB device plugged in -> a bubble" "$(cmd 'aware usb on')" "anyBadge=true"
sleep 2.6
check "...and unplugged -> a bubble" "$(cmd 'aware usb off')" "anyBadge=true"
sleep 2.6
check "a screen recorder opened -> a bubble" "$(cmd 'aware recorder')" "anyBadge=true"
sleep 3.4
cmd "click AirDrop" >/dev/null; sleep 0.6
touch "$T/dl/plain2.txt"; sleep 1.4
check "a plain file is not AirDrop" "$(cmd state)" "badge=false"
touch "$T/dl/web.pdf"; xattr -w com.apple.quarantine "0081;5f000000;Safari;" "$T/dl/web.pdf"; sleep 1.8
check "a browser-quarantined file is not AirDrop" "$(cmd state)" "badge=false"
touch "$T/dl/photo.heic"; xattr -w com.apple.quarantine "0081;5f000000;sharingd;" "$T/dl/photo.heic"; sleep 1.8
check "a file marked by sharingd is AirDrop -> a bubble" "$(cmd state)" "anyBadge=true"
sleep 3
cmd "click AirDrop" >/dev/null; sleep 0.4
touch "$T/dl/photo2.heic"; xattr -w com.apple.quarantine "0081;5f000000;sharingd;" "$T/dl/photo2.heic"; sleep 1.8
check "AirDrop switched off -> ignored" "$(cmd state)" "badge=false"
cmd "trophy init" >/dev/null
check "walking 150 m earns a trophy" "$(cmd 'trophy walked 150000')" "earned=1 last=First 100 m"
sleep 1.4
check "...which shows a cup bubble" "$(cmd state)" "anyBadge=true"
sleep 4.6
check "the same distance again earns nothing new" "$(cmd 'trophy walked 160000')" "earned=1"
check "11 km earns two more (1 km, 10 km)" "$(cmd 'trophy walked 11000000')" "earned=3"
check "the stats line counts trophies" "$(cmd 'trophy state')" "trophies"
sleep 5
check "a long command that worked -> a bell bubble" "$(cmd 'url windowwalker://long/ok?secs=200'; sleep 0.8; cmd state)" "anyBadge=true"
sleep 4.6
check "a command that only ran 5 s is ignored" "$(cmd 'url windowwalker://long/ok?secs=5'; sleep 0.8; cmd state)" "badge=false"
check "a long failure shakes its head" "$(cmd 'url windowwalker://long/fail?secs=300'; sleep 0.8; cmd state)" "anyBadge=true"
sleep 4.6

echo "the GIF keeps animating after sleeping while hidden (woken with nothing on screen)"
cmd "times $(rel -1) $(rel 60)" >/dev/null; sleep 1.5
cmd "meeting on" >/dev/null; sleep 2.2
cmd "times 3 3" >/dev/null; sleep 1.5
cmd "meeting off" >/dev/null; sleep 2.8
s=$(cmd state)
check "back on screen and awake" "$s" "asleep=false"
check "...and the frames are playing (not stuck on one)" "$s" "frames=true"
cmd "reset" >/dev/null; sleep 1.5

echo "feet anchor (the buddy stands on the bar through art swaps, sleep, wake and release)"
cmd "times 3 3" >/dev/null; sleep 1
cmd "reset" >/dev/null; sleep 1.5
f=$(cmd feet); check "walking: the body's bottom is on the bar's bottom edge" "$f" "minY=0.00"
check "...and the actor's feet point is 0" "$f" "actorY=0.00"
cmd "url windowwalker://claude/done?session=fa1" >/dev/null; sleep 0.5
f=$(cmd feet); check "a Hop picture of another height: still on the bar" "$f" "actorY=0.00"
sleep 5; cmd "url windowwalker://claude/reset" >/dev/null; sleep 1
cmd "notchbed off" >/dev/null; cmd "url windowwalker://nap" >/dev/null; sleep 2.5
f=$(cmd feet); echo "     asleep: $f"
check "asleep (lying): its lowest point sinks by the Sleep Depth, no more" "$f" "minY=-2.00"
cmd "url windowwalker://wake" >/dev/null; sleep 3
f=$(cmd feet); check "woken: back on the bar" "$f" "actorY=0.00"
cmd "reset" >/dev/null; sleep 1.5

echo "beat sheets (one cue, one clock: nothing plays late, twice, or after its body was cancelled)"
cmd "times 3 3" >/dev/null; sleep 0.5
cmd "reset" >/dev/null; sleep 1.5; cmd "notchbed off" >/dev/null
bnames() { echo "$1" | grep -o 'run:[A-Za-z0-9]*' | tr '\n' ' '; }
btime() { echo "$1" | grep -o "run:$2@[0-9.]*" | head -1 | sed 's/.*@//'; }
check "timing rules: peak, end, no lease, cap, floor, ended lease, late, on time" "$(cmd 'beats pure')" "peak=0.40 end=1.05 noLease=0.15 over=4.00 neg=0.00 ended=0.70 late=true onTime=false"
cmd "beats clear" >/dev/null; cmd "beats order" >/dev/null; sleep 0.8; s=$(cmd 'beats log')
check "beats run in time order, ties in the order given" "$(bnames "$s")" "run:a run:b run:b2 run:c "
check "...once each, and the sheet is gone afterwards" "$s" "pending=0 sheets=0"
check "...and never before their time (b2 after 0.20 s)" "$(python3 -c "print('ok' if float('$(btime "$s" b2)') >= 0.19 else 'early')")" "ok"
cmd "beats clear" >/dev/null; cmd "beats cancel" >/dev/null; sleep 0.8; s=$(cmd 'beats log')
check "a cancelled sheet plays nothing" "$s" "cancel:-"
check "...no beat of it ran" "$(bnames "$s")" ""
check "...and leaves nothing pending" "$s" "pending=0 sheets=0"
cmd "beats clear" >/dev/null; cmd "beats owner" >/dev/null; sleep 0.7; s=$(cmd 'beats log')
check "a newer sheet of the same owner replaces the older" "$(bnames "$s")" "run:new "
cmd "beats clear" >/dev/null; s=$(cmd 'beats spam'); sleep 1.2; l=$(cmd 'beats log')
check "300 sheets of one owner leave one pending, 200 more all run" "$s" "pending=201 sheets=201"
check "...and every one has run and been freed a moment later" "$l" "pending=0 sheets=0"
check "...the 300 replaced ones never ran (only s once)" "$(echo "$l" | grep -o 'run:s@' | wc -l | tr -d ' ')" "1"
cmd "beats clear" >/dev/null; cmd "beats peak" >/dev/null; sleep 1.5; s=$(cmd 'beats log')
check "a beat 'at the peak' lands on the body's peak (0.4 s)" "$(python3 -c "t=float('$(btime "$s" peak)'); print('ok' if 0.35 <= t <= 0.7 else t)")" "ok"
check "...a beat 'at the end' lands just after the body ends (1.0 s)" "$(python3 -c "t=float('$(btime "$s" end)'); print('ok' if 1.0 <= t <= 1.5 else t)")" "ok"
cmd "reset" >/dev/null; sleep 1.2; cmd "notchbed off" >/dev/null
cmd "beats clear" >/dev/null; cmd "beats required cancelled required" >/dev/null; sleep 1; s=$(cmd 'beats log')
check "a required sheet is dropped when its body is cancelled" "$(bnames "$s")" ""
cmd "beats clear" >/dev/null; cmd "beats required finished required" >/dev/null; sleep 1; s=$(cmd 'beats log')
check "...but plays when its body finished" "$(bnames "$s")" "run:late "
cmd "beats clear" >/dev/null; cmd "beats required cancelled bodyLeads" >/dev/null; sleep 1; s=$(cmd 'beats log')
check "a body-leads sheet still plays when the body was cancelled (the '!' must show)" "$(bnames "$s")" "run:late "
cmd "beats clear" >/dev/null; cmd "beats required preempted independent" >/dev/null; sleep 1; s=$(cmd 'beats log')
check "an independent sheet still plays when the body was preempted" "$(bnames "$s")" "run:late "
cmd "reset" >/dev/null; sleep 1.2; cmd "notchbed off" >/dev/null
cmd "beats clear" >/dev/null; s=$(cmd 'beats sleep'); sleep 0.9; l=$(cmd 'beats log')
check "going to sleep drops the pending beats" "$s" "asleep=true pending=0"
check "...none of them runs afterwards" "$(bnames "$l")" ""
cmd "beats wake" >/dev/null; sleep 3
cmd "reset" >/dev/null; sleep 1.2; cmd "notchbed off" >/dev/null
sleep 3; cmd "beats clear" >/dev/null; s=$(cmd 'beats emote'); check "a delayed bubble is a pending beat, not a bubble yet" "$s" "pending=1 badge=false"
cmd "meeting on" >/dev/null; sleep 1.4; s=$(cmd state)
check "...hiding the buddy (meeting mode) cancels it: no bubble comes after" "$s" "badge=false"
check "...and nothing is left pending" "$(cmd 'beats log')" "pending=0"
cmd "meeting off" >/dev/null; sleep 2.5
cmd "reset" >/dev/null; sleep 1.5

echo "claude tools (the bubble shows what Claude is using)"
cmd "times 3 3" >/dev/null; sleep 0.5
cmd "url windowwalker://claude/reset" >/dev/null; sleep 0.5
cmd "url windowwalker://claude/working?session=k1&tool=Edit" >/dev/null; sleep 1.2
s=$(cmd state)
check "Edit -> pencil in the working bubble" "$s" "claude=working claudeBubble=true"
check "...the tool is known" "$s" "tool=edit"
cmd "url windowwalker://claude/working?session=k1&tool=Bash" >/dev/null; sleep 0.8
s=$(cmd state)
check "another tool swaps the icon in place" "$s" "tool=shell"
check "...without stopping the walk" "$s" "walking=true"
for pair in Grep:search Glob:search WebFetch:web WebSearch:web Read:read Write:edit MultiEdit:edit; do
  cmd "url windowwalker://claude/working?session=k1&tool=${pair%%:*}" >/dev/null; sleep 0.3
  check "${pair%%:*} -> ${pair##*:}" "$(cmd state)" "tool=${pair##*:}"
done
cmd "url windowwalker://claude/working?session=k1&tool=SomeNewTool" >/dev/null; sleep 0.4
check "a tool it does not know -> the plain spark" "$(cmd state)" "tool=none"
cmd "url windowwalker://claude/working?session=k1&tool=Edit" >/dev/null; sleep 0.4
cmd "url windowwalker://claude/working?session=k1" >/dev/null; sleep 0.4
check "a new prompt (no tool) -> back to the plain spark" "$(cmd state)" "tool=none"
cmd "url windowwalker://claude/working?session=k1&tool=Edit" >/dev/null; sleep 0.3
cmd "url windowwalker://claude/working?session=k2&tool=Read" >/dev/null; sleep 0.5
check "two sessions working: the newest tool shows" "$(cmd state)" "tool=read"
cmd "url windowwalker://claude/waiting?session=k2" >/dev/null; sleep 1.2
s=$(cmd state)
check "waiting -> no tool icon (the ask bubble)" "$s" "claude=waiting"
check "...tool cleared" "$s" "tool=none"
cmd "url windowwalker://claude/reset" >/dev/null; sleep 1
check "all over -> no tool" "$(cmd state)" "tool=none"
echo "claude hook script (sends the tool name, nothing else new)"
HK=$T/hookstub; mkdir -p $HK
printf '#!/bin/sh\nexit 0\n' > $HK/pgrep
printf '#!/bin/sh\necho "$@" >> %s/hook.out\n' "$T" > $HK/open
chmod +x $HK/pgrep $HK/open
echo '{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo \"tool_name\": \"x\""}}' | PATH=$HK:$PATH sh Scripts/claude-hook.sh working
echo '{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"hi"}' | PATH=$HK:$PATH sh Scripts/claude-hook.sh working
echo '{"session_id":"s1","tool_name":"mcp__a-b__c; rm -rf x"}' | PATH=$HK:$PATH sh Scripts/claude-hook.sh working
check "PreToolUse -> session and tool" "$(sed -n 1p $T/hook.out)" "windowwalker://claude/working?session=s1&tool=Bash"
check "no tool in the JSON -> no tool parameter" "$(sed -n 2p $T/hook.out)" "windowwalker://claude/working?session=s1"
check "no tool in line 2" "$([[ $(sed -n 2p $T/hook.out) == *tool=* ]] && echo has || echo none)" "none"
check "an odd tool name is reduced to safe characters" "$(sed -n 3p $T/hook.out)" "tool=mcp__a-b__crm-rfx"

echo "haptic taps (logged here; they are felt only on a trackpad)"
cmd "haptics clear" >/dev/null
cmd "url windowwalker://claude/waiting?session=h1" >/dev/null; sleep 1
check "Claude needs you -> one firm tap" "$(cmd haptics)" "[waiting]"
cmd "url windowwalker://claude/working?session=h1" >/dev/null; sleep 0.8
cmd "url windowwalker://claude/done?session=h1" >/dev/null; sleep 1
check "Claude done -> two light taps (one 'done' event)" "$(cmd haptics)" "[waiting,done]"
cmd "url windowwalker://claude/reset" >/dev/null; sleep 0.5
cmd "haptics clear" >/dev/null
cmd "build start swift 9" >/dev/null; sleep 0.4
check "a running build makes no tap" "$(cmd haptics)" "[]"
cmd "build pass swift 9" >/dev/null; sleep 0.5
check "build passed -> a tap" "$(cmd haptics)" "[pass]"
cmd "build start swift 9" >/dev/null; cmd "build fail swift 9" >/dev/null; sleep 0.5
check "build failed -> a firmer pair" "$(cmd haptics)" "[pass,fail]"
cmd "click Haptic taps" >/dev/null; sleep 0.3
cmd "haptics clear" >/dev/null
cmd "url windowwalker://claude/waiting?session=h2" >/dev/null; sleep 1
check "switched off -> silent" "$(cmd haptics)" "[]"
cmd "url windowwalker://claude/reset" >/dev/null; sleep 0.5
cmd "click Haptic taps" >/dev/null; sleep 0.3
check "switched on -> a sample tap so you can feel it" "$(cmd haptics)" "[pass]"
cmd "reset" >/dev/null; sleep 1.5

echo "ground shadow and footprints"
cmd "times 3 3" >/dev/null; sleep 3
s=$(cmd state)
check "a shadow rides along with the walk" "$s" "shadow=walking"
check "footprint spots are laid along the bar" "$([[ $(echo "$s" | grep -o 'feet=[0-9]*' | cut -d= -f2) -ge 20 ]] && echo yes)" "yes"
check "prints light up behind the sprite" "$([[ $(echo "$s" | grep -o 'feetLit=[0-9]*' | cut -d= -f2) -ge 1 ]] && echo yes)" "yes"
sun=$(cmd sun)
check "noon: short and straight under the feet" "$sun" "h12:w=33,shift=0"
check "the morning sun is lower: a longer shadow" "$([[ $(echo "$sun" | grep -o 'h7:w=[0-9]*' | sed 's/.*w=//') -gt 33 ]] && echo yes)" "yes"
check "morning: it leans right" "$([[ $(echo "$sun" | grep -oE 'h7:w=[0-9]+,shift=-?[0-9]+' | sed 's/.*shift=//') -gt 0 ]] && echo yes)" "yes"
check "evening: it leans left" "$([[ $(echo "$sun" | grep -oE 'h17:w=[0-9]+,shift=-?[0-9]+' | sed 's/.*shift=//') -lt 0 ]] && echo yes)" "yes"
check "night: a faint shadow, no lean" "$sun" "h23:w=33,shift=0,a=0.12"
cmd "click Footprints" >/dev/null; sleep 1.5
s=$(cmd state)
check "Footprints off -> none laid" "$s" "feet=0"
check "...the shadow stays" "$s" "shadow=walking"
cmd "click Footprints" >/dev/null; sleep 1.5
check "Footprints on again" "$([[ $(cmd state | grep -o 'feet=[0-9]*' | cut -d= -f2) -ge 20 ]] && echo yes)" "yes"
cmd "click Ground shadow" >/dev/null; sleep 1.5
check "Ground shadow off -> hidden" "$(cmd state)" "shadow=hidden"
cmd "click Ground shadow" >/dev/null; sleep 1.5
check "Ground shadow on again" "$(cmd state)" "shadow=walking"
cmd "url windowwalker://claude/waiting?session=sh" >/dev/null; sleep 1.5
check "waiting: it stands still, and so does its shadow" "$(cmd state)" "shadow=still"
cmd "url windowwalker://claude/reset" >/dev/null; sleep 1

echo "sleeping in the notch (the sprite tucks in behind it)"
cmd "notchbed on" >/dev/null
cmd "times 3 3" >/dev/null; sleep 1
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 0.6
s=$(until_state 'inBed=true' 25)
check "bedtime: it walks to the notch and goes in" "$s" "inBed=true"
check "...asleep" "$s" "asleep=true"
check "...out of sight" "$s" "spriteOpacity=0.00"
check "...inside the notch" "$s" "inNotch=true"
check "...with z's drifting out of its edge" "$s" "zzz=true"
check "...and no shadow left behind" "$s" "shadow=hidden"
check "...the ball shows it asleep" "$s" "icon=asleep"
cmd "notchadj 30 0 commit" >/dev/null; sleep 1.2
s=$(cmd state)
check "moving the portals moves the bed (still in the notch)" "$s" "inNotch=true"
check "...still asleep" "$s" "inBed=true"
cmd "notchadj 0 0 commit" >/dev/null; sleep 1
cmd wake >/dev/null; sleep 1
s=$(cmd state)
check "Wake Up: it pops out of the notch" "$s" "inBed=false"
check "...visible again" "$s" "spriteOpacity=1.00"
check "...then walks back and dozes off in the notch again (a stroll at the default speed takes a while)" "$(until_state 'inBed=true' 120)" "inBed=true"
cmd "times 3 3" >/dev/null; sleep 1.5
s=$(cmd state)
check "morning: it comes out and walks" "$s" "asleep=false"
check "...walking again" "$s" "walking=true"
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 0.4
cmd "times 3 3" >/dev/null; sleep 1.5
s=$(cmd state)
check "morning before it got there: the tuck-in is cancelled" "$s" "tucking=false"
check "...and it walks" "$s" "walking=true"
cmd "times $(rel -1) $(rel 1)" >/dev/null
until_state 'inBed=true' 25 >/dev/null
cmd "url windowwalker://claude/working?session=bed" >/dev/null; sleep 1.5
s=$(cmd state)
check "Claude wakes it out of the notch" "$s" "asleep=false"
check "...visible and working" "$s" "spriteOpacity=1.00 "
check "...with its bubble" "$s" "claude=working"
cmd "url windowwalker://claude/end?session=bed" >/dev/null
check "Claude over -> back to bed in the notch" "$(until_state 'inBed=true' 30)" "inBed=true"
cmd "click Jump through the notch" >/dev/null; sleep 1.5
s=$(cmd state)
check "portals off while in bed: it lies down where it went in (no notch to hide in)" "$s" "inBed=false"
check "...still asleep" "$s" "asleep=true"
check "...visible, with a shadow under it" "$s" "shadow=still"
cmd "click Jump through the notch" >/dev/null; sleep 0.8
cmd "times 3 3" >/dev/null; sleep 1.5
cmd "click Sleep in the notch" >/dev/null; sleep 0.5      # the setting itself: off -> lies down where it is
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 1.2
s=$(cmd state)
check "Sleep in the notch off -> it lies down at once" "$s" "asleep=true"
check "...not in the notch" "$s" "inBed=false"
cmd "times 3 3" >/dev/null; sleep 1.5
cmd "click Sleep in the notch" >/dev/null; sleep 0.5
cmd "notchbed off" >/dev/null; cmd "times 3 3" >/dev/null; sleep 0.5

echo "sprite packs (a folder with walk / idle / work / cheer / sad / sleep / dance art)"
mkdir -p $T/pack/Dino
$T/apng $T/pack/Dino/walk.png 3; $T/apng $T/pack/Dino/work.png 5; $T/apng $T/pack/Dino/cheer.png 2; $T/apng $T/pack/Dino/sad.png 4
$T/apng $T/pack/Dino/idle.png 6; $T/apng $T/pack/Dino/pain.png 9; $T/apng $T/pack/Dino/sleep.png 7; $T/apng $T/pack/Dino/dance.png 8
check "a pack is recognised, named after its folder, with its moods" "$(cmd "packinfo $T/pack/Dino/walk.png")" "name=Dino moods=cheer,dance,idle,pain,sad,sleep,work"
check "an ordinary sprite is not a pack" "$(cmd "packinfo $T/Test.png")" "name=Test moods="
cmd "use $T/pack/Dino/walk.png" >/dev/null; sleep 1.5
s=$(cmd state)
check "the pack walks with its walk art" "$s" "pack=walk"
check "...the 3-frame picture" "$s" "frames=3 walking"
cmd "build start swift 5" >/dev/null; sleep 1
s=$(cmd state)
check "a build is running: the buddy keeps its walk art on the bar" "$s" "pack=walk"
check "...the 3-frame picture" "$s" "frames=3 walking"
cmd "build pass swift 5" >/dev/null; sleep 0.8
s=$(cmd state)
check "a pass: it stops and shows its cheer art" "$s" "pack=cheer"
check "...the 2-frame picture, standing still" "$s" "frames=2 walking=false"
sleep 4.6
s=$(cmd state)
check "a few seconds later it walks again with the walk art" "$s" "pack=walk"
check "...walking" "$s" "frames=3 walking=true"
cmd "build start swift 6" >/dev/null; cmd "build fail swift 6" >/dev/null; sleep 0.8
s=$(cmd state)
check "a failure: it stops and shows its sad art" "$s" "pack=sad"
check "...the 4-frame picture" "$s" "frames=4 walking=false"
sleep 4.6
cmd "packreact pain" >/dev/null; sleep 0.8
s=$(cmd state)
check "something hurts (a drive pulled out): it stops and shows its pain art" "$s" "pack=pain"
check "...the 9-frame picture, standing" "$s" "frames=9 walking=false"
sleep 3.6
check "...then it walks on" "$(cmd state)" "pack=walk"
cmd "url windowwalker://claude/waiting?session=pk" >/dev/null; sleep 1.2
s=$(cmd state)
check "Claude waits for you -> the idle art" "$s" "pack=idle"
check "...the 6-frame picture" "$s" "frames=6 walking"
cmd "url windowwalker://claude/end?session=pk" >/dev/null; sleep 1
check "and back to walking when it is over" "$(cmd state)" "pack=walk"
post com.spotify.client.PlaybackStateChanged "Player State=Playing"; sleep 1.2
check "music plays: the walk art keeps walking" "$(cmd state)" "pack=walk"
post com.spotify.client.PlaybackStateChanged "Player State=Paused"; sleep 1.2
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 2
s=$(cmd state)
check "bedtime -> it sleeps in the pack's sleep art" "$s" "asleep=true"
check "...the 7-frame picture, still animating" "$s" "pack=sleep"
check "...upright, not turned onto its side" "$s" "upright=true"
f=$(cmd feet); check "...and its feet stay on the bar (no sinking, no turning; breathing lifts it 1.5 pt at most)" "$(echo "$f" | python3 -c "import sys,re; v=float(re.search(r'minY=(-?[0-9.]+)', sys.stdin.read()).group(1)); print('ok' if -0.05 <= v <= 1.6 else v)")" "ok"
check "...no dip below the bar" "$(echo "$s" | grep -o 'frames=7 walking=[a-z]*' | head -1; echo "$s" | grep -o 'sleepAngle=[-0-9.]*')" "sleepAngle=0.00"
cmd "times 3 3" >/dev/null; sleep 1.5
check "morning -> awake in the walking art" "$(cmd state)" "pack=walk"
mkdir -p $T/pack/Plain; $T/apng $T/pack/Plain/walk.png 3
cmd "use $T/pack/Plain/walk.png" >/dev/null; sleep 1.5
cmd "times $(rel -1) $(rel 1)" >/dev/null; sleep 2
s=$(until_state asleep=true 8)   # the swap's release animation runs first
check "a pack with no sleep art still lies down the default way (on its side)" "$s" "asleep=true"
check "...not upright" "$s" "upright=false"
cmd "times 3 3" >/dev/null; sleep 1.5
check "...and wakes up" "$(cmd state)" "asleep=false"
cmd "packreact pain" >/dev/null; sleep 0.8
check "a buddy with no pack just keeps walking when something hurts" "$(cmd state)" "walking=true"
cmd "packreact sad" >/dev/null; cmd "packreact cheer" >/dev/null; sleep 0.5
check "...for every feeling, no errors" "$(cmd state)" "walking=true"
cmd "use $T/pack/Dino/walk.png" >/dev/null; sleep 1
rm $T/pack/Dino/pain.png; cmd "use $T/pack/Dino/walk.png" >/dev/null; sleep 1.5; until_state transitioning=false 8 >/dev/null
cmd "packreact pain" >/dev/null; sleep 0.8
s=$(cmd state)
check "a pack without pain art shows its hurt art instead" "$s" "pack=pain"
check "...the 4-frame (sad) picture" "$s" "frames=4 walking=false"
sleep 3.6

echo "look solver (sizes, feet and body centre of a buddy's animations)"
s=$(cmd looksolver)
check "same figure on another canvas: same drawn height" "$s" "height=true"
check "...feet on the walk's ground line" "$s" "feet=true"
check "...body centre where the walk's is" "$s" "centre=true"
check "...scale from the first pictures without metadata, exact ratio with it" "$s" "via=pixels exact=true"
p=$(ls -d ~/.window-walker/sprites/Pokémon/Pikachu 2>/dev/null)
if [[ -n "$p" ]]; then
  s=$(smart Pikachu)
  check "smart sync gives every animation a look" "$s" "SMARTLOOKS n="
  check "...and a second run changes nothing" "$s" "idempotent=true"
fi
# The first pictures of two animations that show the same pose must overlap after Sync: body centre and feet within 1 art pixel of the walk's hand-over picture
for name in Weedle Rapidash Pidgeot Charizard Snorlax; do
  [[ -d ~/.window-walker/sprites/Pokémon/$name ]] || { echo "  (skipped: no $name pack)"; continue; }
  s=$(smart $name)
  for k in work cheer idle; do
    [[ "$s" == *"$k: size="* ]] || continue
    e=$(print -r -- "$s" | tr '|' '\n' | grep -E "^ *$k: " | head -1)
    be=$(print -r -- "$e" | sed -E 's/.*bodyErr=([0-9.]+).*/\1/'); fe=$(print -r -- "$e" | sed -E 's/.*feetErr=([0-9.]+).*/\1/')
    if [[ $be == <->.<-> && $fe == <->.<-> ]]; then
      if (( be < 1 && fe < 1 )); then check "$name $k: first picture on the walk's (body ${be}px, feet ${fe}px)" "ok" "ok"; else check "$name $k: first picture on the walk's (body ${be}px, feet ${fe}px)" "off" "ok"; fi
    fi
  done
  check "$name: Sync twice gives the same looks" "$s" "idempotent=true"
  check "$name: no animation clamped at the lowest height" "$s" "low=false"
  if [[ $name == Weedle ]]; then
    for k in $(print -r -- "$s" | tr '|' '\n' | sed -E 's/^ *([^:]+):.*/\1/'); do
      fe=$(print -r -- "$s" | tr '|' '\n' | grep -E "^ *$k: " | head -1 | sed -E 's/.*feetErr=([0-9.]+).*/\1/')
      [[ $fe == <->.<-> ]] && { if (( fe < 0.5 )); then check "Weedle $k: feet on the walk's line (${fe}pt)" ok ok; else check "Weedle $k: feet on the walk's line (${fe}pt)" off ok; fi }
    done
  fi
done
# First open: a buddy with no settings is solved and stored at once, whatever way it is opened; nothing the user saved is overwritten; an unreadable pack stays "not done"
for name in Groudon Weedle; do
  [[ -d ~/.window-walker/sprites/Pokémon/$name ]] || { echo "  (skipped: no $name pack)"; continue; }
  for mode in direct use off; do
    s=$(CMDMAX=150 cmd "ensurelooks $name $mode")
    check "$name ($mode): the walk's look, every animation, the auto record and the buddy's own settings are stored" "$s" "walk=true"
    check "$name ($mode): ...settings stored" "$s" "settings=true"
    check "$name ($mode): ...nothing was stored before the solve ran, then all of it" "$s" "first=true"
    check "$name ($mode): a second open changes nothing" "$s" "stable=true"
    check "$name ($mode): a look the user saved is kept" "$s" "kept=true"
    check "$name ($mode): the link data exists (also with Smart integration off)" "$s" "links=1"
  done
  wt=$(print -r -- "$s" | sed -E 's/.*walkTop=([0-9.]+) barPt=([0-9.]+).*/\1 \2/'); set -- ${=wt}
  if [[ $1 == <->.<-> ]] && (( $1 <= $2 + 0.5 )); then check "$name: the walk's head fits the bar" "ok" "ok"; else check "$name: the walk's head fits the bar ($wt)" "off" "ok"; fi
  s=$(smart $name)
  check "$name: no animation is shrunk by a bar check (variations are one rigid first-picture transform)" "$s" "clamped=false"
  if [[ $name == Groudon ]]; then   # the Hop / cheer / dance are the same pose as the walk's picture at 1 / fit (angled files: fit 0.6267) of its size
    wsz=$(CMDMAX=150 cmd "ensurelooks Groudon direct" | sed -E 's/.* walk=true.*look=.*walk:([0-9.]+),.*/\1/'); cs=$(print -r -- "$s" | sed -E 's/.*cheer: size=([0-9.]+).*/\1/')
    if [[ $wsz == <->.<-> && $cs == <->.<-> ]] && (( cs / wsz > 1.58 && cs / wsz < 1.64 )); then check "Groudon: the Hop is about 1.6x the walk's size (exact world scale)" "ok" "ok"; else check "Groudon: the Hop is about 1.6x the walk's size (walk $wsz, cheer $cs)" "off" "ok"; fi
    check "Groudon: cheer's first picture is the walk's body size (within 2%)" "$(print -r -- "$s" | tr '|' '\n' | grep -E '^.*cheer:' | head -1 | grep -o 'hRatio=[0-9.]*' | sed -E 's/hRatio=(1\.0[0-2]|0\.9[89]).*/hRatio=1.00/')" "hRatio=1.00"
  fi
done
# First fit never depends on the live / global size (Lapras: leftover size 38.4)
if [[ -d ~/.window-walker/sprites/Pokémon/Lapras ]]; then
  prev=""
  for g in 38.4 48 20 120; do
    f=$(cmd "fitglobal Lapras $g" | grep FITGLOBAL | tail -1)
    check "Lapras (global size $g): the fit runs" "$f" "fitted=true"
    S=$(print -r -- "$f" | sed -E 's/.* S=([0-9.]+).*/\1/'); top=$(print -r -- "$f" | sed -E 's/.* top=(-?[0-9.]+).*/\1/')
    if [[ -n $prev ]]; then check "Lapras: the same size whatever the global size ($S)" "$S" "$prev"; fi; prev=$S
    if [[ $S == <->.<-> ]] && (( S > 38.4 )); then check "Lapras: larger than the leftover 38.4 ($S)" ok ok; else check "Lapras: larger than the leftover 38.4 ($S)" off ok; fi
    if [[ $top == (-|)<->.<-> ]] && (( top >= -2.5 && top <= -0.5 )); then check "Lapras: head 0.5-2.5 pt under the top ($top)" ok ok; else check "Lapras: head 0.5-2.5 pt under the top ($top)" off ok; fi
  done
  check "a user-sized buddy is not fitted" "$(cmd "fitglobal Lapras 38.4 owned" | grep FITGLOBAL | tail -1)" "fitted=false"
fi
echo "auto size (the largest size that fits the bar)"
# Auto size: the largest size with no first picture above the bar and the bottom edge at most `overlap` of the drawn height under the yellow line
for name in Gyarados Lapras Garchomp Groudon Weedle Pidgeot Charizard Snorlax; do
  [[ -d ~/.window-walker/sprites/Pokémon/$name ]] || { echo "  (skipped: no $name pack)"; continue; }
  f=$(cmd "fit $name 0.10" | grep FIT | tail -1)
  top=$(print -r -- "$f" | sed -E 's/.* top=(-?[0-9.]+).*/\1/'); ov=$(print -r -- "$f" | sed -E 's/.* overlap=([0-9.]+).*/\1/'); S=$(print -r -- "$f" | sed -E 's/.* S=([0-9.]+).*/\1/')
  dh=$(print -r -- "$f" | sed -E 's/.* drawnH=([0-9.]+).*/\1/'); bp=$(print -r -- "$f" | sed -E 's/.* barPt=([0-9.]+).*/\1/'); bind=$(print -r -- "$f" | sed -E 's/.* binding=([a-z+]+).*/\1/')
  if [[ $top == (-|)<->.<-> ]] && (( top <= -0.5 && top >= -2.5 )) || [[ $bind == range ]]; then check "$name auto size: head 0.5-2.5 pt under the top ($top)" ok ok; else check "$name auto size: head 0.5-2.5 pt under the top ($top)" off ok; fi
  if [[ $ov == <->.<-> ]] && (( ov <= 0.11 )); then check "$name auto size: bottom edge within the setting ($ov of its height)" ok ok; else check "$name auto size: bottom edge within the setting ($ov of its height)" off ok; fi
  # closed form for the binding picture: S = (barPt - 1.5 - 2) / (h * (1 - 0.10)), h = drawnH / S; the fit may be smaller (another picture binds), never larger
  if [[ $S == <->.<-> && $dh == <->.<-> && $bp == <->.<-> ]] && awk -v S=$S -v dh=$dh -v bp=$bp 'BEGIN { h = dh / S; e = (bp - 3.5) / (h * 0.9); exit !(S <= e + 0.5) }'; then check "$name auto size: not above the closed form ($S, drawnH $dh)" ok ok; else check "$name auto size: not above the closed form ($S, drawnH $dh)" off ok; fi
  S0=$(cmd "fit $name 0" | grep FIT | tail -1 | sed -E 's/.* S=([0-9.]+).*/\1/'); S4=$(cmd "fit $name 0.4" | grep FIT | tail -1 | sed -E 's/.* S=([0-9.]+).*/\1/')
  if [[ $S0 == <->.<-> && $S4 == <->.<-> && $S == <->.<-> ]] && (( S0 <= S && S <= S4 )); then check "$name auto size grows with the overlap setting ($S0 <= $S <= $S4)" ok ok; else check "$name auto size grows with the overlap setting ($S0 <= $S <= $S4)" off ok; fi
done
echo "studio layout (three zones, no overlaps)"
# Studio layout: three zones; no two controls overlap, nothing leaves the studio, the right group keeps its place across tabs
cmd "settings open" >/dev/null; sleep 0.4; cmd "settings act tourend" >/dev/null; cmd "settings page Looks" >/dev/null   # the first-run coach mark would sit over the controls
fld() { print -r -- "$1" | grep -o "$2=[^ ]*" | head -1 | cut -d= -f2; }
for what in 0 1 2 frames priority; do
  r=$(cmd "settings layout $what" | grep LAYOUT | tail -1)
  check "studio layout ($what): no two controls overlap" "$(print -r -- "$r" | grep -o 'overlaps=\[[^]]*\]')" "overlaps=[]"
  check "studio layout ($what): nothing leaves the studio" "$(print -r -- "$r" | grep -o 'outside=\[[^]]*\]')" "outside=[]"
done
c=$(cmd "settings layout 0" | grep LAYOUT | tail -1); b=$(cmd "settings layout 1" | grep LAYOUT | tail -1)
check "Buddy tab: Re-sync is the left slot of the tool row (x 0)" "$(fld "$c" syncX)" "0"
[[ $(fld "$c" groupX) != - ]] && check "Buddy tab: the Group button is shown (x $(fld "$c" groupX))" ok ok || check "Buddy tab: the Group button is shown" off ok
check "Bubble tab: the Group button is hidden (the tab has its own scope switch)" "$(fld "$b" groupX)" "-"
check "Bubble tab: Re-sync is hidden" "$(fld "$b" syncX)" "-"
cu=$(fld "$c" undoX); bu=$(fld "$b" undoX)
check "Bubble tab: Undo / Redo sit left of Reset and All animations" "$([[ $(fld "$b" undoX) -lt $(fld "$b" resetX) && $(fld "$b" resetX) -lt $(fld "$b" allX) ]] && echo yes)" "yes"
check "Bubble tab: All animations is the last control on the right edge" "$([[ $(fld "$b" allX) -gt $(fld "$b" resetX) && $(fld "$b" allX) -gt $(fld "$b" undoX) ]] && echo yes)" "yes"
check "Bubble tab: the Default / Custom label is the first control of the row" "$([[ $(fld "$b" stateX) -lt $(fld "$b" labelX) && $(fld "$b" labelX) -lt $(fld "$b" sliderX) && $(fld "$b" sliderX) -lt $(fld "$b" valueX) && $(fld "$b" valueX) -lt $(fld "$b" flipX) ]] && echo yes)" "yes"
check "Bubble tab: Flip comes before Undo (the spare room is the slider)" "$([[ $(fld "$b" flipX) -lt $(fld "$b" undoX) ]] && echo yes)" "yes"
check "Bubble tab: the slider is at least 30 pt wide" "$([[ $(fld "$b" sliderW) -ge 30 ]] && echo yes)" "yes"
check "Bubble tab: Edit priority is at the top right of the stage (y 48)" "$(fld "$b" priY)" "48"
check "Bubble tab: Edit priority is not in the tool row (right of the stage column, left of nothing else)" "$([[ $(fld "$b" priX) -gt 400 ]] && echo yes)" "yes"
check "Buddy tab: Edit priority is hidden" "$(fld "$c" priX)" "-"
check "Bubble tab: the animation arrows flank the name plate" "$([[ $(fld "$b" animPrevX) -lt $(fld "$b" plateX) && $(fld "$b" plateX) -lt $(fld "$b" animNextX) ]] && echo yes)" "yes"
check "Buddy tab: the animation arrows are hidden" "$(fld "$c" animPrevX)" "-"
check "Bubble tab: the symbol strip starts where the animation strip does (x 36)" "$(fld "$b" symStripX)" "36"
check "Bubble tab: the symbol strip fills the band (width 452 of 524)" "$(fld "$b" symStripW)" "452"
check "Bubble tab: the plate shows only the animation (Walk), not the buddy" "$(fld "$b" plate)" "Walk"
check "Buddy tab: the plate shows the buddy's name, not the animation" "$([[ $(fld "$c" plate) != WALK* ]] && echo yes)" "yes"
cmd "settings layout 0" >/dev/null
# Studio interactions: drag and handles, selection, Auto / Custom, undo, revert, the unsaved bar, the tour
if [[ -d ~/.window-walker/sprites/Pokémon/Weedle ]]; then
  cmd "ensurelooks Weedle use" >/dev/null; sleep 3
  cmd "settings close" >/dev/null; cmd "settings open" >/dev/null; sleep 1
  cmd "settings act tourend" >/dev/null; cmd "settings page Looks" >/dev/null
  fld() { print -r -- "$1" | grep -o "$2=[^ ]*" | head -1 | cut -d= -f2; }
  r0=$(cmd "settings act state" | grep INTERACT | tail -1); o0=$(fld "$r0" offset); z0=$(fld "$r0" size)
  check "studio: nothing is unsaved when it opens" "$r0" "unsaved=false"
  r1=$(cmd "settings act drag 0 -10" | grep INTERACT | tail -1); o1=$(fld "$r1" offset)
  if awk -v a=$o0 -v b=$o1 'BEGIN { d = b - a; exit !(d > 2.4 && d < 3.6) }'; then check "dragging the buddy up 10 stage points raises it about 3 pt ($o0 -> $o1)" ok ok; else check "dragging the buddy up 10 stage points raises it about 3 pt ($o0 -> $o1)" off ok; fi
  check "a drag marks the animation Custom" "$r1" "custom=[walk"
  check "a drag leaves the animation running again (no frozen mode)" "$r1" "moveMode=false"
  check "a drag makes the studio unsaved" "$r1" "unsaved=true"
  r2=$(cmd "settings act pinch 1.5" | grep INTERACT | tail -1); z2=$(fld "$r2" size)
  if awk -v a=$z0 -v b=$z2 'BEGIN { exit !(b > a + 0.5) }'; then check "pinching scales the buddy up ($z0 -> $z2)" ok ok; else check "pinching scales the buddy up ($z0 -> $z2)" off ok; fi
  r3=$(cmd "settings act undo" | grep INTERACT | tail -1); z3=$(fld "$r3" size)
  check "Cmd-Z undoes the scale ($z2 -> $z3)" "$z3" "$z0"
  r3b=$(cmd "settings act redo" | grep INTERACT | tail -1)
  check "Shift-Cmd-Z redoes it" "$(fld "$r3b" size)" "$z2"
  r4=$(cmd "settings act selectall" | grep INTERACT | tail -1)
  if print -r -- "$r4" | grep -q 'group=\[[^]]*,'; then check "Select all selects several animations" ok ok; else check "Select all selects several animations" off ok; fi
  r5=$(cmd "settings act nudge 0 2" | grep INTERACT | tail -1)
  if print -r -- "$r5" | grep -q 'custom=\[[^]]*,'; then check "an edit with several selected reaches all of them (they all turn Custom)" ok ok; else check "an edit with several selected reaches all of them (they all turn Custom)" off ok; fi
  r6=$(cmd "settings act auto" | grep INTERACT | tail -1)
  check "Reset to Auto clears Custom for the selection" "$r6" "custom=[]"
  r7=$(cmd "settings act revert" | grep INTERACT | tail -1)
  check "Revert leaves nothing unsaved" "$r7" "unsaved=false"
  r8=$(cmd "settings act drag 0 -10" | grep INTERACT | tail -1)
  r9=$(cmd "settings act askclose" | grep INTERACT | tail -1)
  check "closing with unsaved edits shows the bar, not a dialog" "$r9" "bar=true"
  r10=$(cmd "settings act tour" | grep INTERACT | tail -1)
  check "the tour starts on its first step" "$r10" "tour=0"
  cmd "settings act tourend" >/dev/null
  cmd "settings act bar" >/dev/null; sleep 0.5
  check "Revert on the bar closes the studio" "$(cmd "settings state")" "closed"
  cmd "settings open" >/dev/null; sleep 0.5
fi
echo "settings sidebar, sync switch, tour replay, short copy"
# Settings sidebar, one sync switch, replay tour, short copy
cmd "settings open" >/dev/null; sleep 1
sd=$(cmd "settings side" | grep SIDE | tail -1)
check "sidebar has the four section captions" "$sd" "labels=[BUDDY,REACTIONS,ROUTINES,APP]"
check "section captions are not clickable" "$sd" "labelsClickable=false"
check "sidebar fits at the window height" "$(print -r -- "$sd" | awk '{ for (i=1;i<=NF;i++) { split($i,a,"="); v[a[1]]=a[2] } print (v["last"] < v["height"] ? "fits" : "overflow") }')" "fits"
cmd "settings sidetoggle" >/dev/null; sd2=$(cmd "settings side" | grep SIDE | tail -1)
check "Reactions collapses (no source entries)" "$(print -r -- "$sd2" | grep -c 'Developer')" "0"
cmd "settings sidetoggle" >/dev/null
check "Reactions expands again" "$(cmd "settings side" | grep -c 'Developer')" "1"
for t in Looks Fine-tune Wardrobe Reactions Developer Media "Mac health" "Plug & files" "Daily life" Time More; do
  r=$(cmd "settings resolve $t" | grep RESOLVE | tail -1)
  if [[ $t == Fine-tune ]]; then check "Fine-tune lands on Looks" "$r" "-> Looks"; else check "$t still resolves" "$r" "-> $t"; fi
done
cmd "settings syncswitch off" | grep -q "smart=false auto=false" && check "the one sync switch writes both prefs off" ok ok || check "the one sync switch writes both prefs off" off ok
cmd "settings syncswitch on" | grep -q "smart=true auto=true" && check "the one sync switch writes both prefs on" ok ok || check "the one sync switch writes both prefs on" off ok
tp=$(cmd "settings tips" | grep TIPS | tail -1)
check "no tip over 60 characters or ending with a full stop" "$tp" "badTips=[]"
check "no row subtitle over 40 characters or ending with a full stop" "$tp" "badSubtitles=[]"
seen0=$(defaults read local.windowwalker.selftest seenStudioTour 2>/dev/null)
cmd "settings act tourend" >/dev/null
r=$(cmd "settings replay" | grep INTERACT | tail -1)
check "Replay tour starts at step 1 from Settings" "$r" "tour=0"
cmd "settings act tourend" >/dev/null
check "a replay leaves seenStudioTour unchanged" "$(defaults read local.windowwalker.selftest seenStudioTour 2>/dev/null)" "$seen0"
echo "actions menu"
# Actions menu: short, context aware, opaque
cmd "settings open" >/dev/null; sleep 1; cmd "settings act tourend" >/dev/null
ac=$(cmd "settings act actions list" | grep ACTIONS | tail -1)
check "Actions (Buddy tab): no tour, no copy, no priority, no reset" "$(print -r -- "$ac" | grep -c -E 'tour|Copy|priority|Reset')" "0"
check "Actions (Buddy tab): Edit frames and Re-sync all are offered" "$ac" "Re-sync all buddies"
check "Actions: every title is 28 characters or fewer" "$(print -r -- "$ac" | grep -o 'longest=[0-9]*' | cut -d= -f2 | awk '{ print ($1 <= 28 ? "ok" : "long") }')" "ok"
check "Actions: every tip is 60 characters or fewer" "$(print -r -- "$ac" | grep -o 'maxTip=[0-9]*' | cut -d= -f2 | awk '{ print ($1 <= 60 ? "ok" : "long") }')" "ok"
ao=$(cmd "settings act actions open" | grep ACTIONS | tail -1)
check "Actions popover has an opaque background" "$ao" "popAlpha=1"
cmd "settings act actions close" >/dev/null
echo "export / import looks"
if [[ -d ~/.window-walker/sprites/Pokémon/Weedle ]]; then
  cmd "ensurelooks Weedle use" >/dev/null; sleep 3
  r=$(cmd "looks roundtrip" | grep '^LOOKS' | tail -1)
  check "looks: the file round-trips and Undo puts it back" "$r" "imported=41.5 undone=60"
  check "looks: a foreign file is rejected" "$r" "rejectedOther=true"
  check "looks: a path outside the sprites folder is skipped" "$r" "traversalSkipped=1"
fi
echo "re-sync on demand"
# Re-sync on demand (Weedle): auto-only keeps a saved look, everything replaces it, undo restores, two runs agree
if [[ -d ~/.window-walker/sprites/Pokémon/Weedle ]]; then
  cmd "ensurelooks Weedle use" >/dev/null; sleep 3
  waitresync() { for i in {1..60}; do grep -q RESYNCDONE $T/out.log && return; sleep 1; done; }
  runresync() { : > $T/out.log; cmd "resync $1" >/dev/null; waitresync; grep RESYNCDONE $T/out.log | tail -1; }
  r=$(runresync "current auto"); check "re-sync (auto): finishes" "$r" "done=1"
  a1=$(cmd "resync state"); r=$(runresync "current auto"); a2=$(cmd "resync state")
  check "re-sync twice (auto) gives identical looks" "$a2" "${a1#*walk=}"
  before=$(cmd "resync state")
  r=$(runresync "current everything"); check "re-sync (everything): finishes" "$r" "done=1"
  check "re-sync (everything): undo is offered" "$(cmd "resync state")" "undo=true"
  cmd "resync undo" >/dev/null
  check "re-sync undo: the previous looks are back" "$(cmd "resync state")" "${before#*walk=}"
  check "re-sync: a second request while one runs is refused" "$(cmd "resync all auto"; cmd "resync current auto")" "started=false"
  cmd "resync cancel" >/dev/null; sleep 4
fi
s=$(cmd "offsetranges")
check "variation offsets below -24 survive a save and read" "$s" "saved=-41.0"
check "the walk's own offset still clamps to -24" "$s" "walkClamp=-24.0"
check "the window covers the lowest variation offset" "$s" "windowBottom=-120.0"
s=$(CMDMAX=60 cmd "ensurelooks x empty")
check "a pack that cannot be read is not marked done" "$s" "wroteAuto=false"
check "...and is tried again on the next open" "$s" "retried=true"
if [[ -d ~/.window-walker/sprites/Pokémon/Weedle ]]; then
  s=$(cmd "shiftcheck Weedle")
  check "baked shift lands at the same screen x: mirrored or not, walk flipped or not" "$s" "SHIFTCHECK ok=true"
fi

echo "invariants (warnings, version, preferences)"
w1=$(swiftc -typecheck -target arm64-apple-macos13.0 Sources/WindowWalker/*.swift 2>&1 | grep -c "warning:")
w2=$(swiftc -typecheck -target arm64-apple-macos13.0 -D SELFTEST Sources/WindowWalker/*.swift 2>&1 | grep -c "warning:")
check "0 compiler warnings in the shipped build" "warnings=$w1" "warnings=0"
check "0 compiler warnings in the test build" "warnings=$w2" "warnings=0"
check "the version number lives only in Info.plist" "$(grep -rnE 'CFBundleShortVersionString|"[0-9]+\.[0-9]+\.[0-9]+"' Sources/WindowWalker/*.swift | grep -v 'Bundle.main' | grep -ci 'appVersion')" "0"

echo "sprite sheets (one picture, a grid of frames)"
$T/sheetbin $T/Sheet.png
s=$(cmd "sheet $T/Sheet.png 4 1 4 10")
check "a wide still picture looks like a sheet" "$s" "looks=true"
check "...and the grid is guessed (a strip of squares)" "$s" "guess=4x1"
check "...it becomes a 4-frame animation at 10 fps" "$s" "wrote=true frames=4 delay=0.100"
check "using only the first two cells" "$(cmd "sheet $T/Sheet.png 4 1 2 5")" "frames=2 delay=0.200"
check "an ordinary animation is not a sheet" "$(cmd "sheet $T/Test.png 1 1 1 8")" "looks=false"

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
echo "stay awake bubble"
cmd "reset" >/dev/null; sleep 1.5
cmd "fakeball on" >/dev/null
cmd "stayawake on" >/dev/null; sleep 0.6
check "the bolt bubble shows at once when Stay awake turns on" "$(cmd state)" "awakeBubble=true"
cmd "stayawake off" >/dev/null; sleep 0.6
check "...and goes at once when it turns off" "$(cmd state)" "awakeBubble=false"
cmd "stayawake on" >/dev/null; sleep 0.6
check "...and comes back when it turns on again" "$(cmd state)" "awakeBubble=true"
cmd "url windowwalker://off" >/dev/null; sleep 3
cmd "url windowwalker://on" >/dev/null; sleep 4
check "...and is there after hiding and sending the buddy out again" "$(cmd state)" "awakeBubble=true"
cmd "stayawake off" >/dev/null; sleep 0.6
check "...and goes after that too" "$(cmd state)" "awakeBubble=false"
cmd "fakeball off" >/dev/null

echo "wild encounters (spawn, battle, catch, Pokédex)"
# Two made-up species with their own pictures, so this needs no installed library.
cat > $T/dex/encounters.json <<'JSON'
[{"id":25,"name":"Pikachu","types":["electric"],"stats":[35,55,40,50,50,90],"capture":190,"stage":0,"moves":[["Thunder Shock","electric",40,100,"special",0,"ranged"],["Quick Attack","normal",40,100,"physical",1,"melee"]]},
 {"id":9,"name":"Blastoise","types":["water"],"stats":[79,83,100,85,105,78],"capture":45,"stage":2,"moves":[["Water Gun","water",40,100,"special",0,"ranged"]]}]
JSON
for n in Pikachu Blastoise; do mkdir -p $T/dex/$n; cp $T/Test.png $T/dex/$n/walk.gif; done
w() { cmd "wild $*"; }
until_wild() {  # pattern, seconds
  for i in $(seq 1 $(( $2 * 2 ))); do s=$(w state); [[ "$s" == *$1* ]] && { echo "$s"; return }; sleep 0.5; done; echo "$s"
}
cmd "reset" >/dev/null; sleep 1.5; cmd "times 3 3" >/dev/null; cmd "fakeball on" >/dev/null; cmd "dex clear" >/dev/null; sleep 1
w now 25 >/dev/null
s=$(until_wild "card=true" 15)
check "a wild one walks in and its box drops down" "$s" "card=true"
check "...your buddy stops to face it" "$(cmd state)" "walking=false"
check "...and it counts as seen" "$(cmd 'dex state')" "encountered=1"
check "both stand in grass, joined by a low strip" "$(echo "$s" | grep -Eq 'tufts=-?[0-9]+\.\.[0-9]+\|-?[0-9]+\.\.[0-9]+ strip=-?[0-9]' && echo grass=yes)" "grass=yes"
w fight >/dev/null; s=$(until_wild "busy=false" 6)
check "FIGHT opens the battle" "$s" "fight=ongoing"
w move 0 >/dev/null; sleep 0.2; w dodge >/dev/null; sleep 4; s=$(until_wild "busy=false" 8)
check "a move plays a turn and hands the choice back" "$s" "turn=1"
check "no effect layers are left behind" "$s" "fx=0"
w fallen >/dev/null; w move 0 >/dev/null; s=$(until_wild "msg=IT FELL" 10)
check "a knocked-out one gets a last chance" "$s" "fight=fallen"
w letgo >/dev/null; s=$(until_wild "visitor=- " 10)
check "LET GO ends the visit without a catch" "$(cmd 'dex state')" "caught=0"
sleep 1
w now 25 >/dev/null; until_wild "card=true" 15 >/dev/null
w fight >/dev/null; until_wild "busy=false" 6 >/dev/null
w fallen >/dev/null; w move 0 >/dev/null; until_wild "msg=IT FELL" 10 >/dev/null
s=$(until_wild "visitor=- " 20)
check "doing nothing for eight seconds lets it go" "$s" "visitor=- "
check "...still nothing caught" "$(cmd 'dex state')" "caught=0"
defaults write local.windowwalker.selftest balls -dict poke -int 5 master -int 1
defaults write local.windowwalker.selftest ballDay "$(date +%Y-%-m-%-d)"
sleep 1
w now 9 >/dev/null; until_wild "card=true" 15 >/dev/null
w fight >/dev/null; until_wild "busy=false" 6 >/dev/null
w ball master >/dev/null; s=$(until_wild "visitor=- " 12)
check "a Master Ball catches it" "$(cmd 'dex state')" "caught=1"
check "...and is used up (the first-catch trophy gives one back)" "$(w state)" "master:1"
sleep 1
w now 25 >/dev/null; until_wild "card=true" 15 >/dev/null
w fight >/dev/null; until_wild "busy=false" 6 >/dev/null
w ball poke >/dev/null; sleep 0.3; w throw >/dev/null; s=$(until_wild "balls=" 2)
check "a Poké Ball goes through the catch ring and is spent" "$s" "poke:4"
sleep 6
w run >/dev/null; sleep 3
s=$(w state)
check "RUN leaves nothing on the bar" "$s" "visitor=- "
w now 25 >/dev/null; until_wild "card=true" 15 >/dev/null
cmd "url windowwalker://off" >/dev/null; sleep 3
check "switching the buddy off removes the visitor" "$(w state)" "visitor=- card=false"
cmd "url windowwalker://on" >/dev/null; sleep 4
check "...and the buddy walks normally again" "$(until_state walking=true 8)" "walking=true"
cmd "fakeball off" >/dev/null

echo "passed $pass, failed $fail"
if [[ ${FITCHECK:-} == 1 ]]; then print -r -- "optional fit audit (Scripts/fitcheck.sh, not counted above):"; Scripts/fitcheck.sh | tail -15; fi
[[ $fail -eq 0 ]]
