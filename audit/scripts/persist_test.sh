#!/bin/zsh
# persist_test.sh -- corrupt / out-of-range UserDefaults against a SEPARATE audit instance (bundle id local.windowwalker.audit).
# For each case: wipe the audit domain, write one hostile value, launch, wait, report alive/CPU/footprint, kill.
# (Extreme "size" values are deliberately NOT tried live: a 1e9-pt-tall overlay window would be created on the real WindowServer.)
set -u
ROOT=$(cd $(dirname $0)/../..; pwd); APP=$ROOT/audit/build/audit-instance.app; D=local.windowwalker.audit
rm -rf $APP; cp -R $ROOT/audit/build/WindowWalker.app $APP
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $D" $APP/Contents/Info.plist
/usr/libexec/PlistBuddy -c 'Delete :CFBundleURLTypes' $APP/Contents/Info.plist
codesign --force -s - $APP 2>/dev/null
run() {  # name, then `defaults write` args
  local name=$1; shift
  pkill -f "$APP/Contents/MacOS/WindowWalker" 2>/dev/null; sleep 0.5
  defaults delete $D 2>/dev/null
  [[ $# -gt 0 ]] && defaults write $D "$@"
  open -n $APP; sleep 6
  local pid=$(pgrep -f "$APP/Contents/MacOS/WindowWalker" | head -1)
  if [[ -z $pid ]]; then
    local crash=$(ls -t ~/Library/Logs/DiagnosticReports/WindowWalker*.ips 2>/dev/null | head -1)
    printf '%-34s CRASHED/EXITED  (latest report: %s)\n' "$name" "${crash:t}"
  else
    read cpu rss <<< $(ps -o %cpu=,rss= -p $pid)
    printf '%-34s alive  cpu=%s%% rss=%sKB\n' "$name" $cpu $rss
  fi
  pkill -f "$APP/Contents/MacOS/WindowWalker" 2>/dev/null
}
run "baseline (no prefs)"
run "size=0"               size -float 0
run "size=-50"             size -float -50
run "size=400 (> range 160)" size -float 400
run "speed=0"              speed -float 0
run "speed=-5"             speed -float -5
run "speed='abc' (string)" speed -string abc
run "animation=0"          animation -float 0
run "napStart=99 napEnd=-3" napStart -float 99
run "sprite=/nonexistent"  sprite -string /nonexistent/x.gif
run "sprite=directory"     sprite -string /tmp
run "spriteSettings=garbage string" spriteSettings -string garbage
run "wardrobe=array (wrong type)" wardrobe -array a b
run "appUses=string"       appUses -string x
run "notchShift=1e9"       notchShift -float 1000000000
run "focusLength=0 breakLen=-1" focusLength -float 0
run "calendarLead=0"       calendarLead -float 0
run "seen=int"             seen -int 5
defaults delete $D 2>/dev/null; rm -rf $APP
