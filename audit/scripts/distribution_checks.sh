#!/bin/zsh
# distribution_checks.sh <path/to/App.app> [dmg] -- Phase 3 checks; exit 1 on a hard failure. Safe to run in CI.
APP=$(cd "${1:?app}" && pwd); BIN=$APP/Contents/MacOS/$(defaults read $APP/Contents/Info CFBundleExecutable); rc=0
echo "archs: $(lipo -archs $BIN)"
MINOS=$(otool -l $BIN | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}'); PLISTMIN=$(defaults read $APP/Contents/Info LSMinimumSystemVersion)
echo "binary minos=$MINOS  Info.plist LSMinimumSystemVersion=$PLISTMIN"
[[ $(printf '%s\n%s\n' $MINOS $PLISTMIN | sort -V | tail -1) != $PLISTMIN ]] && { echo "FAIL: binary requires newer macOS ($MINOS) than Info.plist promises ($PLISTMIN)"; rc=1; }
codesign --verify --deep --strict --verbose=2 $APP 2>&1 | tail -2
codesign -dvvv $APP 2>&1 | egrep 'flags|TeamIdentifier|Authority' || true
codesign -d --entitlements - $APP 2>&1 | tail -n +2
codesign -dvvv $APP 2>&1 | grep -q 'flags=.*runtime' || { echo "WARN: hardened runtime not enabled"; }
spctl -a -vvv -t exec $APP 2>&1 | head -2
xcrun stapler validate $APP 2>&1 | tail -1
echo "network symbols:"; nm -u $BIN | egrep -i 'NSURLSession|CFNetwork|NWConnection|socket|getaddrinfo' | head -5
strings -a $BIN | grep -Eo 'https?://[A-Za-z0-9./?=_-]+' | sort -u
[[ -n ${2:-} ]] && { codesign -dv $2 2>&1 | head -2; spctl -a -vvv -t install $2 2>&1 | head -2; }
exit $rc
