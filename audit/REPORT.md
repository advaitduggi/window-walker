# WindowWalker audit report

Scope: v1.20.0 installed / v1.21.0 working tree (re-run for 1.22.0 in 0b and 1.23.0 in 0c), `main` @ `3fb7bd0`, macOS 27.3, Apple Silicon.
Method: read-only source review + live measurements on the running app and on separate, throw-away audit instances (own bundle id and preferences). Source was not modified; everything is under `./audit/`. Details: `00-recon.md`, `01-static.md`, `02-dynamic.md`, `03-distribution.md`; raw data in `results/`; re-runnable tooling in `scripts/`; things needing sudo/GUI in `manual/`.

**Headline:** the runtime is excellent (0.0 % CPU, zero idle wake-ups, 0 leaks, 41 h uptime at 24 MB). The distribution story is not: the shipped binary can only run on the build machine's macOS version, it is not notarized, and "offline" is not true when Album Cover is switched on (it is on in the owner's preferences).

## 0. Fixes applied after the audit (F-01, F-03 hardening, F-04, F-05)
- **F-01** `Scripts/build.sh` now builds with `-target arm64-apple-macos13.0` and asserts `minos 13.0` (measured: 13.0). arm64 = all Apple-silicon Macs, macOS 13+.
- **F-03** `Sources/WindowWalker/SpotifyNet.swift` is the single allow-listed door (details in CLAUDE.md "Hardening"); `Scripts/netcheck.sh` enforces that nothing else in the sources uses the network. `audit/scripts/netguard` tests 25 allow/deny cases plus one live fetch: all pass; a hostile track id causes no request.
- **F-04** `SpriteLimits` caps file size, dimensions, frame count and total decoded bytes. Measured: 800-frame hostile GIF 351 MB -> 72 MB peak, 5000-frame 188 MB -> 45 MB, 1500-frame 500² still refused; real sprites (e.g. Guts Aura, 50 frames) decode identically.
- **F-05** all numeric preferences load through `stored()`: `size=0/-50/400` -> 56/58/135 MB (400 behaves exactly like the legitimate maximum 160, 79 MB footprint); 18/18 hostile-pref cases alive (`results/persist_after.txt`).
Not done / still open: F-02 (signing/notarization, deferred by you), F-06..F-12. Released as v1.21.1 and installed (minos 13.0 verified on the installed binary). `Scripts/selftest.sh` was not re-run.

## 0b. v1.22.0 re-run
New reactions (Bluetooth battery, USB, AirDrop, screen recorders, test badge, long-command bell, trophies) and the F-07 / F-08 audit fixes shipped as 1.22.0. Re-run on the new build: self-test **262 / 262**; soak (3 min each) walking 0.02 % CPU, footprint 15.6 -> 15.8 MB, 0 leaks, hidden 0.00 %, 14.4 MB; persist 18 / 18 alive, `size=0/-50` 55-58 MB; decode caps, pacing, `netcheck` and the 25-case `netguard` unchanged and passing; `minos 13.0`. The self-test also caught two crashes that were already in 1.21.x and are fixed (an icon tick placed outside the bubble canvas; FSEvents paths read without `UseCFTypes` in the Downloads and Screenshots watchers).

## 0c. v1.23.0 re-run
New in 1.23.0: tool-aware spark (hook sends `&tool=`), haptic taps, ground shadow + footprints, sleeping in the notch. Re-run on the new build: self-test **329 / 329** (67 new checks: tool icons, hook script, haptics, shadow / sun angle / footprints, the whole notch-bed life cycle incl. cancel, Claude wake, portals-off and switch-off fallbacks); `audit/scripts/run_all.sh 3` **ALL PASS**: soak (3 min each) walking mean 0.17 % CPU (all samples 0.0-0.4 % except one 2.7 % sample while a live Claude session was changing state on this Mac), footprint 20.3 -> 20.4 MB, 0 leaks; hidden 0.00 %, 17.8 MB flat; `minos 13.0`, `netcheck` and the 25-case `netguard` unchanged; `iconcheck` now also builds every Claude tool icon (both frames).
- **Footprint is higher than the 0b numbers (walking 15.8 -> 20.4 MB, hidden 14.4 -> 17.8 MB) because of the machine, not the code:** the previous commit (`d0fb89c`) built the same way and measured back to back gives hidden 17.8 MB and walking 19.6 MB; 1.23.0 gives 17.8 / 20.0-20.1 MB, i.e. the new shadow and ~110 footprint layers cost about 0.4-0.5 MB and 0.0 % CPU (`top`, two runs each).
- Self-test flakes found and fixed: the overheating check depended on this Mac's real memory pressure (level 2 gave ambientSpeed 0.56, not 0.7), now forced with `aware memory normal`; a wake-then-back-to-bed check timed out at the default walk speed after `reset` (45 s -> 120 s).
- Not measured: WindowServer's own cost of the ~110 footprint layers (their opacity is 0 except right after the sprite passes); the look of shadow, prints and the notch bed on the real bar (no screen capture here).
- Open items unchanged: F-02 (signing / notarization), F-06 and the rest of the WARN rows.

## 1. Scorecard

| # | Parameter | Rating | One-line reason |
|---|---|---|---|
| 1 | CPU idle state | **PASS** | 0.00-0.02 % CPU, 0 wake-ups in 20 s, main thread parked; render-server animation, no timers/display links |
| 2 | Memory growth | **PASS** | 0 leaks; 41 h process 24.2 MB (peak 25.9); 6-min soak flat (one +0.3 MB step); 60-min soak not run |
| 3 | Energy score | **PASS** | no activity assertions, no hot timers; Energy-Impact column itself UNVERIFIED (GUI/sudo) |
| 4 | Hardware acceleration | **PASS** | CALayer contents + CAKeyframeAnimation, no drawRect |
| 5 | Window layering | **WARN** | right level/behavior flags, but hiding is notification-driven heuristics; Mission Control/Stage Manager UNVERIFIED |
| 6 | Multi-display | **WARN** | primary-only by design, hot-plug handled; `contentsScale` uses `NSScreen.main` (F-08); hot-unplug/mixed-DPI UNVERIFIED |
| 7 | Sleep & wake | **WARN** | sleep-safe by construction (media time, wall timers) but only `screensDidWake` is observed; not run |
| 8 | State persistence | **WARN** | cfprefsd-safe, 18/18 corrupt-pref cases survive; sizes not range-checked (230 MB with `size=0`) |
| 9 | Frame pacing | **PASS** | per-frame delays honoured, render-server clock, ~1 ms mean error |
| 10 | Alpha transparency | **WARN** | disposal correct; light-edge sprites (Astronaut, BB8) may halo on dark bars - visual check UNVERIFIED |
| 11 | File-size safeguards | **FAIL** | no limits on size/frames/decoded bytes; 800-frame GIF = 351 MB peak; only ImageIO's canvas check protects |
| 12 | Apple Silicon native | **PASS** | arm64, no helpers/Rosetta (but see F-01 for `minos`) |
| 13 | Gatekeeper | **FAIL** | ad-hoc, no hardened runtime, not notarized/stapled, DMG unsigned; `spctl` rejects |
| 14 | Zero-network | **FAIL** | `URLSession` in `AlbumCover.swift`; measured 2 x TCP/443 on a Spotify event; sandbox off |

## 2. Findings (by severity)

### F-01 [High] Shipped binary requires the build machine's macOS (27.3), not the declared 13.0
- **Evidence:** `otool -l` -> `minos 27.3` for `/Applications/WindowWalker.app` and the app inside `dist/WindowWalker-1.20.0.dmg`; Xcode build -> `minos 13.0`; `Scripts/build.sh:12` has no `-target`; `Config/Info.plist` `LSMinimumSystemVersion 13.0`. `scripts/distribution_checks.sh` prints `FAIL`.
- **Impact:** any user on macOS < 27.3 gets a launch failure (dyld "built for macOS 27.3"); the plist and README promise 13+. CI builds with `macos-15`, so even CI artifacts are pinned to 15.x.
- **Root cause:** plain `swiftc` targets the host OS by default.
- **Fix:**
```sh
# Scripts/build.sh:12
swiftc -O -wmo -target arm64-apple-macos13.0 -module-name WindowWalker -o $APP/Contents/MacOS/WindowWalker Sources/WindowWalker/*.swift
# and fail the build if it regresses:
[[ $(otool -l $BIN | awk '/minos/{print $2;exit}') == 13.0 ]] || { echo "minos != 13.0"; exit 1; }
```
Then actually launch-test on a macOS 13/14 machine or VM (the code uses `NSGlassEffectView`/macOS 26 APIs, which must stay behind `#available`; verify with the built binary, not just by reading).

### F-02 [High] Not distributable: ad-hoc signature, no Hardened Runtime, no notarization, unsigned DMG
- **Evidence:** `codesign -dvvv` `flags=0x2(adhoc)`, `TeamIdentifier=not set`; `spctl -a -vvv -t exec` rejected; DMG "not signed at all"; `stapler validate` no ticket; `project.yml:20 ENABLE_HARDENED_RUNTIME: NO`.
- **Impact:** every downloaded copy is quarantined and blocked (System Settings > Open Anyway on macOS 15+); no tamper protection.
- **Fix (needs a Developer ID, owner decision):**
```sh
codesign --force --options runtime --timestamp -s "Developer ID Application: <Name> (TEAMID)" --entitlements WindowWalker.entitlements WindowWalker.app
# entitlements: only com.apple.security.personal-information.calendars (Calendar heads-up under hardened runtime); nothing else is needed
codesign -s "Developer ID Application: ..." --timestamp dist/WindowWalker-$V.dmg
xcrun notarytool submit dist/WindowWalker-$V.dmg --keychain-profile ww --wait && xcrun stapler staple dist/WindowWalker-$V.dmg
spctl -a -vvv -t install dist/WindowWalker-$V.dmg
```

### F-03 [High vs. the "zero-network" requirement] Spotify cover feature talks to the internet; sandbox is off so nothing enforces "offline"
- **Evidence:** `AlbumCover.swift:35-40` (`URLSession.shared`, two requests per new track); `nettop` during a Spotify "Playing" event: two established TCP/443 connections to Fastly addresses, 46 KB in / 5 KB out (`results/net_raw.txt`); this Mac's prefs have `musicCover = 1` and the 41 h process heap holds 118 `SecCertificate` / 182 `CFHTTPMessage`; `nm -u` lists `NSURLSession`; `ENABLE_APP_SANDBOX: NO`.
- **Impact:** a Mac-local pet silently contacts spotify.com / the CDN, leaking listening activity (track id, IP). Opt-in, but the hint ("Spotify cover instead of notes") does not mention the internet. Also: `Track ID` comes from an unauthenticated local notification and is appended to the URL after only a prefix check (`:35`), allowing query injection; `URL(string:)!` traps on macOS 13 for invalid characters (measured: safe on 27, `url_probe`); the thumbnail host is whatever the JSON says (https only).
- **Fix options:** (a) delete `AlbumCover.swift` for a truly offline app; or (b) compile it out of the default build (`#if COVER_ART`) and ship a separate, sandboxed variant that has only `com.apple.security.network.client`, with the switch text "Contacts Spotify to fetch art". Hardening either way:
```swift
guard trackID.range(of: #"^spotify:(track|episode):[A-Za-z0-9]{22}$"#, options: .regularExpression) != nil,
      var c = URLComponents(string: "https://open.spotify.com/oembed"),
      (c.queryItems = [URLQueryItem(name: "url", value: trackID)]) == (), let url = c.url else { return nil }
// thumbnail: require url.host?.hasSuffix(".scdn.co") == true and cap the body (e.g. 1 MB) before ImageIO
```
Add `nettop`-based egress check to the regression run (below).

### F-04 [Medium] No safeguards on sprite size, frame count or decoded memory (P11)
- **Evidence:** `Sprite.swift:10-48` has no limits; measured (`results/fixtures_raw.txt`, `decode_raw.txt`): 800 frames of 500x500 at 160 pt -> 312 MB decoded / 351 MB peak RSS; 4000 frames of 100x100 -> 153 MB / 215 MB; ImageIO returns `nil` only for oversized canvases (65535², 30000²), empty, garbage and header-only files. Largest real asset `Guts Aura.gif` (508 KB) = 2.8 MB decoded at 48 pt, 31 MB at 160 pt. Decoding is synchronous on the main thread (UI stall ~0.1-0.5 s for large files).
- **Impact:** a large or malicious dropped file can push the menu-bar app to hundreds of MB (and beyond for larger frame counts/sizes); no crash was provoked in the tests.
- **Fix:** budget before decoding:
```swift
let budget = 48 * 1_048_576
let perFrame = Int(maxPixels * (maxPixels / aspect))*4          // estimate from props
var stride = 1; if count * perFrame > budget { stride = Int(ceil(Double(count * perFrame) / Double(budget))) }   // keep every Nth frame, merge delays
guard (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int ?? 0) ?? 0 < 20_000_000, count <= 2000 else { return nil }
```
and show an alert from `importGIFs` when a file is rejected or decimated.

### F-05 [Medium] Persisted numbers are trusted without range checks
- **Evidence:** `AppDelegate.swift:161-162,177` assign `speed`/`size` straight from defaults; `persist_raw.txt`: `size=0|-50|400` -> 230 MB RSS (3.6x baseline), others survive; `speed=0` -> infinite leg durations (`Walker.swift:119`).
- **Impact:** a bad preference (hand edit, future bug, corrupted plist) wastes memory or freezes the walk; every setter clamps but the loader does not.
- **Fix:** `func clamp<T: Comparable>(_ v: T, _ r: ClosedRange<T>) -> T` and apply `sizeRange`, `speedRange`, `animationRange`, `offsetRange`, `notchShiftRange`, `notchPadRange`, `napTimeRange`, `napDipRange` in `applicationDidFinishLaunching` and `SpriteSettings.init?`.

### F-06 [Medium] No App Sandbox and a broad local footprint
- **Evidence:** `project.yml:19`; the app reads `~/.claude/sessions`, watches `~/Downloads`/screenshots (opt-in), writes `~/.window-walker`, and its install scripts edit `~/.zshrc` and `~/.claude/settings.json`.
- **Impact:** a compromised dependency-free app is still a full-user-privilege process; combined with F-03 there is no OS-level egress limit. Sandboxing is incompatible with several features (hooks, registry watcher), so this is a trade-off to decide, not a quick fix.
- **Fix:** if "offline" is a product promise, split into a sandboxed no-network core and an unsandboxed "developer companion" variant, or document the trust model in the README.

### F-07 [Low-Med] Only `screensDidWake` is handled on wake
- **Evidence:** `AppDelegate.swift:284-286` (no `willSleep`/`didWake`/session observers).
- **Impact:** if a wake does not post `screensDidWake`, the layout/night state is stale until the next app/space switch (not reproduced; manual run pending).
- **Fix:** add `NSWorkspace.didWakeNotification`, `sessionDidBecomeActiveNotification` to the list at `:284`; they already coalesce into `environmentChanged`.

### F-08 [Low] `contentsScale` taken from `NSScreen.main`, frames decoded for `screens.first`
- **Evidence:** `Walker.swift:105` vs `AppDelegate.swift:104,152`. **UNVERIFIED** visually.
- **Fix:** `spriteLayer.contentsScale = NSScreen.screens.first?.backingScaleFactor ?? 2`.

### F-09 [Low] Possible halo on light-matte sprites over dark menu bars
- **Evidence:** edge-pixel mean luma 192 (Astronaut), 183 (BB8), 119 (Skeleton Crew) in `decode_raw.txt`; unverified visually.
- **Fix:** convert those GIFs to APNG/WebP with 8-bit alpha, or add an optional edge-matte/`ignoresAlpha` clean-up on import.

### F-10 [Low] Unauthenticated local control surface
`windowwalker://` (and the distributed notifications for Spotify/lock) can be triggered by any local process or web page the user lets open links. Impact is cosmetic (bubbles, sprite changes, toggling Enabled). Mitigation: rate-limit (a 0.25 s guard exists for `say`) and document.

### F-11 [Low] Non-atomic sprite import
`AppDelegate.swift:889-890` deletes the old file before copying; SIGKILL/disk-full in between loses it. Copy to a temp name, then `replaceItemAt`.

### F-12 [Low] Documentation drift
CLAUDE.md says ~280 KB bundle (now 1.0 MB) and 13 MB at rest (measured 18.6 MB hidden / 20.3 MB walking / 24.2 MB after 41 h with a different sprite); `appUses`/`seen` grow without pruning (bytes).

## 3. Quick wins vs structural

| Quick (<1 h) | Structural |
|---|---|
| F-01 add `-target` + `minos` assert (10 min) | F-02 Developer ID, hardened runtime, notarization pipeline |
| F-05 clamp on load (20 min) | F-03 decide: remove, compile out, or sandboxed network variant |
| F-08 one-line scale fix | F-04 decode budget + frame decimation + async decode with progress |
| F-07 two extra notification names | F-06 sandbox split / trust-model doc |
| F-03 input validation + switch wording ("contacts Spotify") | F-09 sprite import quality tools (APNG/alpha clean-up) |
| F-11 `replaceItemAt` | Frame-rate-aware low-power behaviour (optional) |

## 4. Needs manual verification
1. **Energy Impact** in Activity Monitor and `powermetrics` (sudo): `manual/energy.md`.
2. **Sleep/wake** scenarios (`pmset displaysleepnow`, `sleepnow`, lid close, bedtime across sleep): `manual/sleep-wake.md`.
3. **Second display, hot-unplug, mirroring, mixed DPI, Stage Manager, Mission Control, fullscreen, auto-hide bar, click-through**: `manual/multidisplay-layering.md`.
4. **Visual alpha/halo** on light, dark and wallpaper-tinted menu bars (needs Screen Recording permission or eyes).
5. **Real 60-minute soak** (`scripts/run_soak.sh 60`) and a macOS 13/14 launch test after F-01.
6. **Gatekeeper first-launch** flow: `manual/gatekeeper.md`.
7. Frame pacing was sampled from the presentation layer on the main thread: its p99 outliers are sampler misses; confirm on-screen cadence with Instruments (Core Animation) if it matters.

## 5. Regression plan
Run `audit/scripts/run_all.sh` (about 25 min) before each release, or the cheap subset in CI (macOS runner):
| When | Script | Gate |
|---|---|---|
| Every PR (CI, ~1 min) | `distribution_checks.sh build/WindowWalker.app` | exit 1 if `minos` > `LSMinimumSystemVersion`; fail on any `NSURLSession`/`https://` unless allow-listed |
| Every PR | `gen_fixtures.py` + `decode` on fixtures | no crash; decoded bytes under budget (after F-04) |
| Release | `persist_test.sh` | 18/18 alive; RSS < 100 MB for out-of-range prefs (after F-05) |
| Release | `run_soak.sh 10` (walking + hidden) | mean CPU < 1 %, post-warm-up drift < 5 %, 0 leaks |
| Release | `net_watch.sh` + `post_spotify` with `musicCover` on | zero sockets expected after F-03 (today: 2) - use `nettop`, not `lsof` |
| Release | `pacing` on 2-3 GIFs | mean |observed - declared| < 3 ms |
| Release (manual) | `manual/*.md` checklists, `Scripts/selftest.sh` | all pass |

*STOP: no fixes have been applied. Tell me which findings to implement.*
