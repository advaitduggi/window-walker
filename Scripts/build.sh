#!/bin/zsh
# Builds build/WindowWalker.app without Xcode.
#   Scripts/build.sh              build
#   Scripts/build.sh --install    build, copy to /Applications, relaunch
set -euo pipefail
cd "$(dirname "$0")/.."
APP=build/WindowWalker.app

rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources

Scripts/netcheck.sh
# Every Apple-silicon Mac that can run macOS 13 or later: the target is pinned, otherwise swiftc uses the build machine's OS as the minimum.
swiftc -O -wmo -target arm64-apple-macos13.0 -module-name WindowWalker -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift   # the module name matches Resources/Metadata.appintents (Shortcuts)
strip -x $APP/Contents/MacOS/WindowWalker
MINOS=$(otool -l $APP/Contents/MacOS/WindowWalker | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}')
[[ $MINOS == 13.0 ]] || { echo "binary minos is $MINOS, expected 13.0"; exit 1; }
cp Config/Info.plist $APP/Contents/Info.plist
cp -R Resources/Metadata.appintents $APP/Contents/Resources/Metadata.appintents   # lets the Shortcuts app list WindowWalker's actions (see Scripts/intents.sh)

cp Resources/AppIcon.icns $APP/Contents/Resources/AppIcon.icns   # the pokéball logo (also the menu bar ball, see BallLogo.swift)

# A stable signing identity keeps macOS permissions between builds (an ad-hoc signature is new every time). Create a "WindowWalker Dev"
# code-signing certificate in Keychain Access, or set WW_SIGN_ID; without one this falls back to ad-hoc signing.
SIGN_ID="${WW_SIGN_ID:-WindowWalker Dev}"
if security find-identity -p codesigning | grep -q "\"$SIGN_ID\""; then codesign --force -s "$SIGN_ID" $APP; else echo "note: no '$SIGN_ID' certificate found, signing ad-hoc (permissions will be asked again after each build)"; codesign --force -s - $APP; fi
# The overhaul rules (no stray swapArt / asyncAfter / stored presence flag, no debug symbols in release) fail the build.
if Scripts/overhaul-gates.sh S10 | tee /dev/stderr | grep -q '^FAIL'; then echo "overhaul gates failed"; exit 1; fi
echo "Built $APP ($(du -sh $APP | cut -f1))"

if [[ ${1:-} == --install ]]; then
  pkill -x WindowWalker 2>/dev/null || true
  sleep 0.5
  rm -rf /Applications/WindowWalker.app
  cp -R $APP /Applications/WindowWalker.app
  open /Applications/WindowWalker.app
  echo "Installed to /Applications/WindowWalker.app"
fi
