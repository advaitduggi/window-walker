#!/bin/zsh
# Builds a drag-to-Applications installer: dist/WindowWalker-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Config/Info.plist)
STAGE=$(mktemp -d)
cp -R build/WindowWalker.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp Resources/AppIcon.icns "$STAGE/.VolumeIcon.icns"   # the mounted disk shows the pokéball too
SetFile -a C "$STAGE" 2>/dev/null || true
mkdir -p dist
rm -f "dist/WindowWalker-$VERSION.dmg"
hdiutil create -quiet -volname "WindowWalker" -srcfolder "$STAGE" -fs HFS+ -format UDZO "dist/WindowWalker-$VERSION.dmg"
rm -rf "$STAGE"
swift Scripts/seticon.swift Resources/AppIcon.icns "dist/WindowWalker-$VERSION.dmg" 2>&1 | tail -1 || true   # and the .dmg file itself
echo "Packaged dist/WindowWalker-$VERSION.dmg ($(du -sh dist/WindowWalker-$VERSION.dmg | cut -f1))"
