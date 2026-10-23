#!/bin/zsh
# Everything after a change: swiftc build + install, DMG, and the Xcode project build.
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/dmg.sh
Scripts/build.sh --install
xcodegen
xcodebuild -project WindowWalker.xcodeproj -scheme WindowWalker -configuration Release -derivedDataPath build/xcode CODE_SIGNING_ALLOWED=NO build | tail -1
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Config/Info.plist)
find dist -name 'WindowWalker-*' ! -name "WindowWalker-$VERSION.*" -delete
echo "Release $VERSION: installed, dist/WindowWalker-$VERSION.dmg, build/xcode/Build/Products/Release/WindowWalker.app"
