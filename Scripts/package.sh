#!/bin/zsh
# Builds and zips the app for distribution: dist/WindowWalker-<version>.zip
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Config/Info.plist)
mkdir -p dist
ditto -c -k --keepParent build/WindowWalker.app "dist/WindowWalker-$VERSION.zip"
swift Scripts/seticon.swift Resources/AppIcon.icns "dist/WindowWalker-$VERSION.zip" 2>&1 | tail -1 || true
echo "Packaged dist/WindowWalker-$VERSION.zip"
