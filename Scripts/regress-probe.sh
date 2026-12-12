#!/bin/zsh
# regress-probe.sh <commit>: builds a test copy of that commit (git archive, no worktree touched), adds probe fields to its
# `state` line and reports: panel open with no bubble / with a bubble up, and a song change (hop animation + presentation y).
# Output: one PROBE line per observation. Needs the screen unlocked and awake.
set -u
cd "$(dirname "$0")/.."
C=${1:?commit}
T=$(mktemp -d); mkdir -p $T/src $T/app/Contents/MacOS
git archive $C Sources Config | tar -x -C $T/src
W=$T/src/Sources/WindowWalker/Walker.swift
# probe fields (the state line exists in all three commits)
sed -i '' 's|"frames=\\(spriteLayer.animation(forKey: "frames") != nil) asleep=|"PR hop=\\((spriteLayer.animationKeys() ?? []).contains { $0.hasPrefix("hop#") }) py=\\(spriteLayer.presentation()?.position.y ?? -1) badgeAt=\\(badge.map { "\\(Int($0.position.x)),\\(Int($0.position.y))" } ?? "-") frames=\\(spriteLayer.animation(forKey: "frames") != nil) asleep=|' $W
grep -q 'PR hop=' $W || { echo "probe patch did not apply at $C"; exit 1; }
swiftc -D SELFTEST -O -wmo -target arm64-apple-macos13.0 -o $T/app/Contents/MacOS/WindowWalker $T/src/Sources/WindowWalker/*.swift 2>&1 | grep -E "error:" | head
cp $T/src/Config/Info.plist $T/app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier local.windowwalker.selftest" $T/app/Contents/Info.plist
codesign --force -s - $T/app >/dev/null 2>&1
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
WW_TEST_DIR=$T WW_CLAUDE_SESSIONS_DIR=$T/sessions WW_NAME_PREFIX=selftest. $T/app/Contents/MacOS/WindowWalker >/dev/null 2>$T/err &
PID=$!
trap 'kill $PID 2>/dev/null; defaults delete local.windowwalker.selftest 2>/dev/null; rm -rf $T' EXIT
for i in $(seq 1 60); do grep -q READY $T/out.log 2>/dev/null && break; sleep 0.2; done
grep -q READY $T/out.log 2>/dev/null || { echo "test copy did not start"; exit 1; }
cmd() { echo "$1" > $T/cmd.txt; local n=$(wc -l < $T/out.log); kill -USR1 $PID; for i in $(seq 1 60); do sleep 0.1; [[ $(wc -l < $T/out.log) -gt $n ]] && break; done; tail -1 $T/out.log; }
pick() { echo "$1" | grep -oE "(PR hop=[^ ]+ py=[^ ]+ badgeAt=[^ ]+)|( badge=[^ ]+)|( art=[^ ]+)|( winH=[^ ]+ winY=[^ ]+)|( layerH=[^ ]+)|( visible=[^ ]+)|( music=[^ ]+)|( anyBadge=[^ ]+)|( quick=[^ ]+)" | tr '\n' ' '; }
cmd "times 3 3" >/dev/null; cmd "notchbed off" >/dev/null; cmd "fakeball on" >/dev/null; sleep 3
echo "PROBE $C idle:        $(pick "$(cmd state)")"
cmd "showpanel" >/dev/null
for t in 1 2 3; do sleep 0.2; echo "PROBE $C panel(no bubble) +${t}: $(pick "$(cmd state)")"; done
cmd "closepanel" >/dev/null; sleep 4
post com.spotify.client.PlaybackStateChanged "Player State=Playing" "Track ID=spotify:track:AAA"; sleep 2.5
echo "PROBE $C music up:    $(pick "$(cmd state)")"
cmd "showpanel" >/dev/null
for t in 1 2 3; do sleep 0.2; echo "PROBE $C panel(bubble up) +${t}: $(pick "$(cmd state)")"; done
cmd "closepanel" >/dev/null; sleep 4
post com.spotify.client.PlaybackStateChanged "Player State=Playing" "Track ID=spotify:track:BBB"
for t in 1 2 3 4 5 6; do sleep 0.1; echo "PROBE $C song change +${t}: $(pick "$(cmd state)")"; done
