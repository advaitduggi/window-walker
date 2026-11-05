#!/bin/zsh
# Builds build/WindowWalker.app without Xcode.
#   Scripts/build.sh              build
#   Scripts/build.sh --install    build, copy to /Applications, relaunch
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/WindowWalker.app

rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources

swiftc -O -wmo -module-name WindowWalker -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift   # the module name matches Resources/Metadata.appintents (Shortcuts)
strip -x $APP/Contents/MacOS/WindowWalker
cp Config/Info.plist $APP/Contents/Info.plist
cp -R Resources/Metadata.appintents $APP/Contents/Resources/Metadata.appintents   # lets the Shortcuts app list WindowWalker's actions (see Scripts/intents.sh)

TMP=$(mktemp -d)
mkdir $TMP/AppIcon.iconset
swiftc -o $TMP/mkicon Scripts/mkicon.swift
$TMP/mkicon $TMP/AppIcon.iconset
iconutil -c icns $TMP/AppIcon.iconset -o $APP/Contents/Resources/AppIcon.icns
rm -rf $TMP

codesign --force -s - $APP
echo "Built $APP ($(du -sh $APP | cut -f1))"

if [[ ${1:-} == --install ]]; then
  pkill -x WindowWalker 2>/dev/null || true
  sleep 0.5
  rm -rf /Applications/WindowWalker.app
  cp -R $APP /Applications/WindowWalker.app
  open /Applications/WindowWalker.app
  echo "Installed to /Applications/WindowWalker.app"
fi
