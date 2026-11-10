# Phase 3 - Build & distribution checks (measured)

Targets: `/Applications/WindowWalker.app` (v1.20.0, the installed build, the same build as the app inside `dist/WindowWalker-1.20.0.dmg`), a fresh Release copy built with the repo's own command (`audit/build/WindowWalker.app`, same flags as `Scripts/build.sh`), and the Xcode build (`build/xcode/.../WindowWalker.app`, CI-only, never shipped). Raw output: `results/p3raw.txt`, `results/p3b_raw.txt`, `results/distribution-installed.txt`. Re-run with `scripts/distribution_checks.sh <app> [dmg]`.

## Architecture / deployment target (P12)
```
$ lipo -archs /Applications/WindowWalker.app/Contents/MacOS/WindowWalker
arm64
$ otool -l ... | grep -A4 LC_BUILD_VERSION            # installed app == DMG app == fresh swiftc build
 platform 1  minos 27.3  sdk 27.2
$ otool -l build/xcode/.../WindowWalker | grep -A4 LC_BUILD_VERSION   # Xcode build
 platform 1  minos 13.0  sdk 27.2
$ plutil -p Config/Info.plist | grep LSMin     -> "LSMinimumSystemVersion" => "13.0"
```
- Only one Mach-O in the bundle; no frameworks, helpers, XPC or login items. arm64-only, no Rosetta.
- **Defect (F-01): the shipped binary requires macOS 27.3 while the plist promises 13.0.** `Scripts/build.sh:12` calls `swiftc` without `-target arm64-apple-macos13.0`, so `minos` defaults to the build machine's OS. On any Mac older than the build machine, `dyld` refuses to launch it. CI runs `Scripts/build.sh` on `macos-15`, so a CI artifact would require 15.x; the Xcode path is correct (13.0) but is not what ships.

## Signing, hardened runtime, entitlements (P13)
```
$ codesign --verify --deep --strict --verbose=4 /Applications/WindowWalker.app
valid on disk / satisfies its Designated Requirement
$ codesign -dvvv ...      Identifier=local.windowwalker  flags=0x2(adhoc)  Signature=adhoc  TeamIdentifier=not set
$ codesign -d --entitlements - ...          (empty: no entitlements)
$ spctl -a -vvv -t exec /Applications/WindowWalker.app       -> rejected
$ xcrun stapler validate ...                -> does not have a ticket stapled to it
$ codesign -dv dist/WindowWalker-1.20.0.dmg -> code object is not signed at all
$ spctl -a -vvv -t install dist/*.dmg       -> rejected, source=no usable signature
$ security find-identity -v -p codesigning  -> 0 valid identities found   (notarytool history: no profile configured)
$ xattr -l /Applications/WindowWalker.app   -> com.apple.provenance (no quarantine: built locally)
```
Flags: no `runtime` (Hardened Runtime off, `project.yml:20`), no Developer ID, no notarization, DMG unsigned (UDZO, CRC32). Verdict: **will be blocked by Gatekeeper for anyone who downloads it**. Simulation steps: `manual/gatekeeper.md`.
Entitlements are empty, which is the minimal set - but because the sandbox is off, "minimal" here means "unrestricted" (P14).

## Zero-network checks (P14)
Static:
```
$ nm -u .../WindowWalker | egrep -i 'NSURLSession|CFNetwork|NWConnection|socket'
_OBJC_CLASS_$_NSURLSession   _$sSo12NSURLSessionC10FoundationE4data3for8delegate...  _..4data4from8delegate...
$ strings -a .../WindowWalker | grep -Eo 'https?://...'    -> https://open.spotify.com/oembed?url=
$ otool -L  -> CFNetwork.framework, Network.framework  (no WebKit, no Sparkle, no third-party dylib)
```
Runtime (audit instance, `musicCover=true`, a `com.spotify.client.PlaybackStateChanged` "Playing" notification posted with a public track id):
```
baseline:  lsof -nP -i -a -p <pid>   -> (no sockets)                                  <- zero at idle
event:     nettop -p <pid> -L 1 -x
  WindowWalker.46989                                      bytes_in 46064  bytes_out 5256
  tcp4 10.x:49221 <-> 199.232.210.250:443  Established     in 40412 out 2563   (Fastly CDN)
  tcp4 10.x:49219 <-> 151.101.195.42:443   Established     in  5652 out 2693   (Fastly CDN)
heap:      SecCertificate x14, CFHTTPMessage x10, NSURLSession* objects now present
```
Notes: `lsof -i` sampled at 0.3 s **missed** these short-lived sockets (0 lines) while `nettop` caught them - use `nettop` for the CI check. The real, long-running instance (41 h) already carries 118 `SecCertificate` and 182 `CFHTTPMessage` objects in its heap, i.e. it has done this repeatedly. Not measured: socket activity with the option off (the shipped default); by code it is unreachable (`AppDelegate.swift:837` guards on `musicCover`), so this is a code-reading conclusion, not a measurement. The posted event also reached the real running app (same notification name); it was followed immediately by a "Paused" event.

## Verdict table
| Check | Result |
|---|---|
| arm64 only, no helpers | PASS |
| Binary min OS vs declared | **FAIL** (27.3 vs 13.0) |
| Valid ad-hoc signature | PASS (valid on disk) |
| Hardened runtime / Developer ID / notarization / stapling / signed DMG | **FAIL** (none) |
| Sandbox / network entitlement hygiene | **FAIL** (sandbox off) |
| Network symbols present | **FAIL** vs "zero-network" (opt-in feature, on in current prefs) |
| Sockets at idle | PASS (zero) |
| Sockets during a notification event | **FAIL** when cover art is enabled (2 x TCP/443) |
