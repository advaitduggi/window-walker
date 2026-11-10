# Gatekeeper first-launch simulation (manual)

The ad-hoc signed app is rejected by `spctl` (see 03-distribution.md). To see what a downloaded user sees:
```sh
cp -R /Applications/WindowWalker.app /tmp/WW-quarantine-test.app          # never test on the installed copy
xattr -w com.apple.quarantine "0083;$(printf '%x' $(date +%s));Safari;" /tmp/WW-quarantine-test.app
open /tmp/WW-quarantine-test.app           # expect: "cannot be opened because the developer cannot be verified" (macOS 15+: must use System Settings > Privacy & Security > Open Anyway)
spctl -a -vvv -t exec /tmp/WW-quarantine-test.app
rm -rf /tmp/WW-quarantine-test.app
```
For the DMG: `hdiutil attach dist/WindowWalker-*.dmg` then repeat; also quarantine the .dmg itself (`xattr -w com.apple.quarantine ... file.dmg`).
After fixing signing: `xcrun notarytool submit ... --wait`, `xcrun stapler staple`, `spctl -a -vvv -t install` on the DMG.
