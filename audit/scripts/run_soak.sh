#!/bin/zsh
# run_soak.sh [minutes_per_state=3]
# Launches a SEPARATE audit instance (bundle id local.windowwalker.audit => its own UserDefaults; the real app and its
# settings are untouched; the windowwalker:// scheme is removed from the copy so it cannot steal URLs from the real app)
# and soaks two states: "walking" (Enabled) and "hidden" (Enabled=off, i.e. what a hidden/off pet costs).
# The third state, "display asleep", needs the screen to sleep: see audit/manual/sleep-wake.md.
set -u
ROOT=$(cd $(dirname $0)/../..; pwd); MIN=${1:-3}; APP=$ROOT/audit/build/audit-instance.app
launch() {  # $1 = enabled true|false
  pkill -f "$APP/Contents/MacOS/WindowWalker" 2>/dev/null; sleep 1
  defaults delete local.windowwalker.audit 2>/dev/null; defaults write local.windowwalker.audit enabled -bool $1
  open -n $APP; sleep 5; pgrep -f "$APP/Contents/MacOS/WindowWalker" | head -1
}
rm -rf $APP; cp -R $ROOT/audit/build/WindowWalker.app $APP
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.windowwalker.audit' $APP/Contents/Info.plist
/usr/libexec/PlistBuddy -c 'Delete :CFBundleURLTypes' $APP/Contents/Info.plist
codesign --force -s - $APP 2>/dev/null
PID=$(launch true); echo "walking: pid=$PID"; sleep 10
$ROOT/audit/scripts/soak.sh $PID $MIN walking
vmmap --summary $PID 2>/dev/null | egrep 'Physical footprint' ; leaks $PID 2>&1 | egrep 'leaks for'
PID=$(launch false); echo "hidden: pid=$PID"; sleep 10
$ROOT/audit/scripts/soak.sh $PID $MIN hidden
vmmap --summary $PID 2>/dev/null | egrep 'Physical footprint'
pkill -f "$APP/Contents/MacOS/WindowWalker"; rm -rf $APP; defaults delete local.windowwalker.audit 2>/dev/null
