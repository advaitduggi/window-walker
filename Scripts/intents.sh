#!/bin/zsh
# Regenerates Resources/Metadata.appintents, the list of WindowWalker's Shortcuts actions (Intents.swift). Only Xcode's build tools
# can produce it, and Scripts/build.sh then copies it into the app. Run this whenever an intent or its parameters change.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen >/dev/null
D=$(mktemp -d)
xcodebuild -project WindowWalker.xcodeproj -scheme WindowWalker -configuration Release -derivedDataPath $D CODE_SIGNING_ALLOWED=NO build | tail -1
rm -rf Resources/Metadata.appintents
cp -R $D/Build/Products/Release/WindowWalker.app/Contents/Resources/Metadata.appintents Resources/Metadata.appintents
rm -rf $D
echo "Updated Resources/Metadata.appintents"
