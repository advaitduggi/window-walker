#!/bin/zsh
# Builds a drag-to-Applications installer: dist/WindowWalker-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Config/Info.plist)
STAGE=$(mktemp -d)
cp -R build/WindowWalker.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "dist/WindowWalker-$VERSION.dmg"
hdiutil create -quiet -volname "WindowWalker" -srcfolder "$STAGE" -fs HFS+ -format UDZO "dist/WindowWalker-$VERSION.dmg"
rm -rf "$STAGE"
echo "Packaged dist/WindowWalker-$VERSION.dmg ($(du -sh dist/WindowWalker-$VERSION.dmg | cut -f1))"
