#!/bin/bash
# Sign with a Developer ID, notarise and staple. Needs (none exist on this Mac yet):
#   WW_DEVID="Developer ID Application: Name (TEAMID)"   a certificate in your keychain
#   WW_NOTARY_PROFILE=<name>   made once with: xcrun notarytool store-credentials <name> --apple-id ... --team-id ...
# Usage: Scripts/notarize.sh   (builds, signs with hardened runtime, notarises, staples, makes the DMG)
set -euo pipefail
cd "$(dirname "$0")/.."
: "${WW_DEVID:?set WW_DEVID to your Developer ID Application identity}"
: "${WW_NOTARY_PROFILE:?set WW_NOTARY_PROFILE to a notarytool keychain profile}"
security find-identity -v -p codesigning | grep -q "$WW_DEVID" || { echo "identity not in keychain"; exit 1; }
WW_SIGN_ID="$WW_DEVID" Scripts/build.sh
APP=build/WindowWalker.app
codesign --force --options runtime --timestamp -s "$WW_DEVID" "$APP"
codesign --verify --strict --verbose=2 "$APP"
ZIP=$(mktemp -d)/ww.zip
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$WW_NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"
spctl --assess --type execute -vv "$APP"
Scripts/dmg.sh
DMG=$(ls -t dist/WindowWalker-*.dmg | head -1)
codesign --force --timestamp -s "$WW_DEVID" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$WW_NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
echo "notarised: $DMG"
