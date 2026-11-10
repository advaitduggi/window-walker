# Phase 1 - Static audit (read-only)

Ratings use the thresholds in the brief. "Measured" items point at `02-dynamic.md` / `results/`.

## Performance & Resource Efficiency

### 1. CPU idle state - **PASS**
- No per-frame code anywhere: walk, flip and frame swap are infinite `CAKeyframeAnimation`s in the render server (`Walker.swift:220-373`, `Sprite.swift:76-91`); no `Timer`, `CVDisplayLink`, `CADisplayLink`, `drawRect` or `lockFocus` in the walk path (grep: zero matches for `Timer.scheduled|CVDisplayLink|CADisplayLink|drawRect`).
- The only timers are one-shot `DispatchSourceTimer`s with leeway (`AppDelegate.swift:364` leeway 2 s; `:671` 500 ms; `Focus.swift:72`; `CalendarHeadsUp.swift:83`; `BuildBuddy.swift:57`; `Tasks.swift:92`). The one that re-arms while busy is the 12 s Claude re-scan, active only while a Claude session is working/waiting.
- Hidden / off: `Walker.hide()` does `orderOut` (`Walker.swift:1096-1107`); `stop()` removes every observer, listener, FSEvents stream and timer (`AppDelegate.swift:312-343`). Nothing runs while the screen is asleep because nothing is scheduled to run at all.
- No `NSWindow.occlusionState` handling: **not needed** (animation cost is in WindowServer, not this process) but also means the animation keeps being composited when the bar is covered by another visible window (GPU cost UNVERIFIED, see manual/energy.md).
- Measured: 0.00-0.01 % CPU walking, 0.00 % hidden, **0 idle wake-ups in 20 s**, main thread 100 % parked in `mach_msg` over a 10 s `sample`.
- Minor: every app activation triggers `environmentChanged` -> `CGWindowListCopyWindowInfo` (`Walker.swift:1556`) three times (now, +0.4 s, +1.5 s, `AppDelegate.swift:386`). Cheap, but it is the only per-activation cost; a Cmd-Tab burst multiplies it.

### 2. Memory growth - **PASS** (short soak measured; 60-min soak not run - see 02)
- Observers use `[weak self]`; block observers are kept as tokens and removed (`Reactions.swift:74-90`); `NSWorkspace`/`NotificationCenter` observers removed in `stop()`; `Presence` listeners registered once and diffed (the old 85 % CPU feedback loop is fixed, `Presence.swift:83-95`).
- Caches are bounded: album covers 8 (`AlbumCover.swift:30`), pack art keeps walk + 1 (`packCache`), previews pruned (`SpritePreview.swift:45`).
- Unbounded-but-tiny persisted collections: `appUses` (one Int per bundle id ever activated: 36 entries here, includes `loginwindow`, `UserNotificationCenter`) and `seen` (sprite paths, never pruned when files are deleted). Bytes, not MB; Low.
- Eager decode: cost = `w*h*4*frames` at display size (see #11). Rapid sprite swaps spike (documented ~85 MB, settles ~30 MB).
- Measured: live process up 41 h: **24.2 MB footprint, 25.9 MB peak, `leaks` = 0 leaks, 47.5 k nodes**; 3-min soak drift 0.16 %.
- Note: current resting footprint (18.6 MB hidden, 20 MB walking) is higher than the 13 MB recorded in CLAUDE.md history 27 / the "16-25 MB" goal's low end; still inside the stated 16-25 MB goal.

### 3. macOS Energy Score - **PASS** (proxy measures; formal "Energy Impact" column UNVERIFIED - needs GUI/sudo)
- No `ProcessInfo.beginActivity`, no `NSSupportsAutomaticTermination` opt-out, no IOPM assertions: `pmset -g assertions` lists nothing for WindowWalker; App Nap is therefore allowed.
- No high-frequency timers; all timers carry leeway. Low Power Mode is *reacted to* (0.85x walk speed, `Awareness.swift:67-70,312`), though the render-server animation frame rate itself is not reduced.
- GIF frame rate is whatever the file declares (no 120 Hz redraw): 30-250 ms per frame in the sample set.
- Measured: `top` POWER 0.0, IDLEW flat (2105 -> 2105 across 20 s).

### 4. Hardware acceleration - **PASS**
- Layer-backed `NSView` with a `CALayer` whose `contents` are `CGImage`s and whose motion is Core Animation (`Walker.swift:104-112`); composited by WindowServer on the GPU. Pixel art uses `magnificationFilter = .nearest`. Bubbles are pre-rasterised 16x16 images, no per-frame drawing.
- Transparent borderless window (`isOpaque=false`, `backgroundColor=.clear`) is the standard fast path; no `NSVisualEffectView` blur behind it. One cosmetic exception: the glass knob in the settings panel (`NSGlassEffectView`) exists only while the popover is open.

## macOS Integration & Stability

### 5. Window layering reliability - **WARN**
- Settings are the right ones for a menu-bar overlay: `.statusBar` level, `canJoinAllSpaces`, `stationary`, `ignoresCycle`, `ignoresMouseEvents = true`, non-opaque, no shadow, `.accessory` policy (`Walker.swift:91-97`, `main.swift:21`).
- Hiding is heuristic, not structural: hidden when `screen.frame.maxY - visibleFrame.maxY <= 1` (auto-hide bar / fullscreen Space) or when another process has a layer-0/shielding window covering the whole screen (`Walker.swift:1554-1571`). Re-evaluated only on notifications (+0.4 s/+1.5 s). A fullscreen window that appears without any of those notifications would show the sprite over it until the next one.
- `.fullScreenAuxiliary` is absent, so the window never appears over a fullscreen Space - consistent with the hide logic, but it means correctness depends on the heuristic.
- Mission Control, Stage Manager, menu-bar auto-hide "always": handled only by reasoning; **UNVERIFIED visually** (manual/multidisplay-layering.md). The overlay is also visible in screen recordings (default `sharingType`), which is a design choice.

### 6. Multi-display handling - **WARN**
- By design the pet lives on the primary display only (`NSScreen.screens.first`, `Walker.swift:1571`); with "Displays have separate Spaces" the other menu bars get no pet (documented limitation).
- Handled: `NSApplication.didChangeScreenParametersNotification` -> relayout + rebuild when width changes (`AppDelegate.swift:289`, `Walker.swift:1573-1583`); backing-scale change re-decodes (`syncScale`, `AppDelegate.swift:151`); notch via `auxiliaryTopLeftArea/RightArea` and `safeAreaInsets` (`Walker.swift:594-605`); screen-count burst coalesced (`Awareness.swift:250`); frame is in global screen coordinates from the screen itself (no manual flip).
- Gap A (Low/Med, UNVERIFIED): `spriteLayer.contentsScale = NSScreen.main?.backingScaleFactor` at init (`Walker.swift:105`) - `NSScreen.main` is the key-window screen, not necessarily the primary, while frames are decoded for `NSScreen.screens.first` (`AppDelegate.swift:104`). On a mixed-DPI setup where they differ at launch the first sprite could draw 2x/0.5x until the next `swapArt` fixes it from the real frame ratio (`Walker.swift:1077`).
- Gap B: `addWalked` uses the primary's physical size; fine.
- Hot-unplug of the primary mid-walk, mirroring, mixed DPI: not exercised (no second display available) -> manual list.

### 7. Sleep & wake - **WARN**
- Good by construction: walk position derives from `CACurrentMediaTime()` (stops during sleep, so no catch-up or teleport) and all scheduled work uses `wallDeadline` timers (`AppDelegate.swift:364,671`, `Focus.swift:72`, `CalendarHeadsUp.swift:83`), so bedtime/focus/calendar fire at the right wall-clock time after wake.
- Gap: no `NSWorkspace.willSleep/didWake`, `screensDidSleep`, or session active/resign observers; only `screensDidWake` (`AppDelegate.swift:284`) and the distributed lock/unlock notifications. A wake that does not post `screensDidWake` (e.g. display stays off, or fast user switching) is not re-validated until the next app/space/screen notification. The clock/timezone notifications re-arm the night timer (`AppDelegate.swift:290-293`).
- Not run (would blank/lock the user's screen): manual/sleep-wake.md.

### 8. State persistence - **WARN**
- All state is `UserDefaults` (`cfprefsd` owns the file: writes are atomic, coalesced, and survive `kill -9` of the app) - no custom file format, no position to restore, no schema version. Launch-at-login is `SMAppService` (`AppDelegate.swift:541`).
- Corrupt/missing data: reads use `as? T ?? default` everywhere (`AppDelegate.swift:160-230`); measured: **18/18 hostile preference cases launched and stayed alive** (wrong types, garbage dictionaries, missing sprite, directory as sprite).
- **Values are not range-validated on read**: `spriteHeight = size` (`AppDelegate.swift:162`) and `st.size` (`:177`) bypass `sizeRange` (16-160); `size=0|-50|400` makes the sprite decode at *source* resolution and the process balloons to **~230 MB (3.6x)**; `speed=0` gives infinite leg durations (`Walker.swift:119`, `leg()` divides distance by `speed`). Only reachable by editing prefs or a future bug, but it is the one place corrupt data changes behaviour.
- `importGIFs` does `removeItem` then `copyItem` (`AppDelegate.swift:889-890`): SIGKILL mid-copy leaves a truncated sprite (still loads gracefully: `truncated_half.gif` test) and the old copy is already deleted. Low.
- Schema evolution: legacy `flips` key kept alongside `spriteSettings`; no migration version key. Low.

## Asset Management & Display Quality

### 9. Frame pacing - **PASS**
- Delays are honoured from `UnclampedDelayTime`, falling back to `DelayTime`, for GIF, APNG and WebP; delays under 20 ms are replaced by 100 ms (`Sprite.swift:31-39`) - stricter than browsers (which clamp <=10 ms), slightly *more* permissive than them for 11-19 ms (those are rejected here, kept by browsers' rule of "<=10 ms").
- Frame clock is the render server's: one keyframe animation, `calculationMode = .discrete`, `duration = sum(delays)`, `speed = animationRate` (`Sprite.swift:76-91`). Walking is a separate timeline with absolute times, i.e. fully decoupled from the GIF clock and delta-time-free (no fixed-step accumulation, no drift). ProMotion is handled by Core Animation.
- Measured: key-table error 2e-16 s; observed vs declared mean error 0.7-2.4 ms (sampler-limited), see 02. One limitation: `animationRate` changes restart the frame animation (phase reset) - cosmetic.

### 10. Alpha / transparency - **WARN**
- Decode path is correct: `CGImageSourceCreateThumbnailAtIndex` returns fully composited frames, so disposal methods 1/2/3 are handled by ImageIO (measured: per-frame opaque-pixel ratio stays flat on the five GIFs using disposal 3 - no ghost accumulation; `results/decode_raw.txt`). Premultiplied RGBA from ImageIO; `contentsScale` set from the decoded ratio (`Walker.swift:1077`). Downscaling produces soft 8-bit edges (2-10 % of pixels semi-transparent), so GIF's 1-bit alpha is already smoothed.
- Fringing risk remains for sprites whose source has a light/white matte: mean un-premultiplied luma of the semi-transparent edge pixels is 192/255 (Astronaut), 183 (BB8), 119 (Skeleton Crew), 90 (Spiderman) - on a dark or tinted menu bar these can read as a light halo. This is a heuristic; **visual confirmation on light / dark / wallpaper-tinted bars UNVERIFIED** (no screen capture permission).
- Assets: user-supplied GIFs only; the app bundles **no sprites** (`Contents/Resources` = icon + App Intents metadata), so there are no @2x pairs - frames are rendered at the display's scale from the source. APNG and animated WebP (8-bit alpha) are already supported (`Config.swift:19`) - the recommendation for the light-matte sprites is to convert them to APNG/WebP with a clean 8-bit alpha, or pre-matte.

### 11. File-size safeguards - **FAIL** (no app-enforced limits; ImageIO is the only guard)
- `loadSprite` (`Sprite.swift:10-48`) has no cap on file size, dimensions, frame count or estimated decoded size and decodes every frame eagerly on the main thread; the same is true for drag-and-drop and "Add Your Own" (`AppDelegate.swift:881-896`). The `size` slider and defaults are not tied to a memory budget.
- ImageIO does refuse some bombs (measured): canvas 65535x65535 and 30000x30000 -> `nil`; empty / garbage / header-only / 20 000-frame tiny -> `nil` (all handled: `useSprite` returns, launch falls through to the next candidate). Truncated GIF -> partial frames, fine.
- ImageIO does **not** stop frame-count amplification: a 4000-frame 100x100 GIF decoded to 153 MB (215 MB peak), and a 800-frame 500x500 GIF at the maximum size (160 pt) to **312 MB decoded / 351 MB peak RSS** (linear in frames x area).
- Largest asset in the user's library: `Guts Aura.gif` 507,856 bytes, 746x472, 50 frames. Decoded cost at the shipped default (48 pt @2x) 2.8 MB (151x96); at the maximum size (160 pt @2x) **31 MB** (505x320). Heaviest at 48 pt: Rayquaza 115 frames = 4.5 MB.

## Build & Security Distribution

### 12. Apple Silicon native - **PASS** (with a deployment-target defect, F-01)
- arm64 only (`lipo -archs` -> `arm64`), no embedded frameworks/helpers, no x86_64 slice and no Rosetta dependency. Swift runtime comes from the OS (`/usr/lib/swift`). "Universal" is not needed for an Apple-Silicon-only target. **But the swiftc build's `minos` is the host OS (27.3), not the declared 13.0** (F-01).

### 13. Gatekeeper compliance - **FAIL**
- Ad-hoc signature only (`flags=0x2(adhoc)`, `TeamIdentifier=not set`), **no Hardened Runtime**, no entitlements, no Developer ID, **not notarized, not stapled**, DMG not signed: `spctl -a -vvv -t exec` -> *rejected*; `spctl -t install` on the DMG -> *rejected / no usable signature* (documented as "not done / needs the owner" in CLAUDE.md). A user who downloads it hits the quarantine block and must use System Settings > Open Anyway (macOS 15+).
- No sandbox, which is needed for `~/.window-walker`, `~/.claude/sessions`, `~/Downloads` FSEvents, `~/.zshrc` edits by the install scripts.

### 14. Zero-network sandboxing - **FAIL**
- App Sandbox is **off** (`ENABLE_APP_SANDBOX: NO`), so there are no network entitlements to omit and nothing prevents egress.
- **Network code exists and is exercised:** `AlbumCover.swift:35-40` calls `URLSession.shared` twice per new Spotify track (oEmbed JSON, then the thumbnail from whatever HTTPS host the JSON names). It is opt-in (`musicCover`, default off, `AppDelegate.swift:207`) - but it is **on in this machine's preferences**, and the live heap contains `SecCertificate` and `CFHTTPMessage` objects. Measured: with the option on, a Spotify "Playing" event makes the process open **two TCP/443 connections (Fastly CDN) and transfer ~46 KB**.
- Links `CFNetwork` and `Network.framework` (`NWPathMonitor` only observes reachability - no connection). No WebKit, no push (`aps-environment` absent), no analytics/crash/updater SDK (no Sparkle), ATS default (all URLs https).
- Input handling: the Spotify `Track ID` comes from any local process posting the (unauthenticated) distributed notification and is concatenated into the URL (`:35`) after only a `spotify:track:` prefix check - query injection is possible, and the `URL(string:)!` force unwrap is safe on macOS 14+ (lenient encoding; `results/` url_probe) but **returns nil and would trap on macOS 13**, the declared minimum.
- Notifications are local-only: the app posts none; it observes local events.
- Local control surface: the `windowwalker://` scheme accepts commands (including `say`, `task`, `sprite/...`) from any app or web page the user lets open it; low impact (cosmetic), noted for completeness.
