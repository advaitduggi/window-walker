#!/bin/zsh
# build_probes.sh -- builds the Release audit copy of the app plus the decode / pacing probes into audit/build (never touches build/ or /Applications).
set -euo pipefail
R=$(cd $(dirname $0)/../..; pwd); B=$R/audit/build; A=$B/WindowWalker.app
mkdir -p $A/Contents/MacOS $A/Contents/Resources
swiftc -O -wmo -target arm64-apple-macos13.0 -module-name WindowWalker -o $A/Contents/MacOS/WindowWalker $R/Sources/WindowWalker/*.swift
strip -x $A/Contents/MacOS/WindowWalker; cp $R/Config/Info.plist $A/Contents/; rm -rf $A/Contents/Resources/Metadata.appintents; cp -R $R/Resources/Metadata.appintents $A/Contents/Resources/
codesign --force -s - $A
swiftc -O -module-name decode $R/audit/scripts/decode/main.swift $R/Sources/WindowWalker/Config.swift $R/Sources/WindowWalker/Sprite.swift -o $B/decode
swiftc -O -module-name pacing $R/audit/scripts/pacing/main.swift $R/Sources/WindowWalker/Config.swift $R/Sources/WindowWalker/Sprite.swift -o $B/pacing 2>/dev/null
swiftc -O $R/audit/scripts/post_spotify.swift -o $B/post_spotify; swiftc -O $R/audit/scripts/url_probe.swift -o $B/url_probe
echo "built: $(lipo -archs $A/Contents/MacOS/WindowWalker) minos=$(otool -l $A/Contents/MacOS/WindowWalker | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}')"
