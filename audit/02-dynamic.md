# Phase 2 - Dynamic measurement

**Measured** = run here, data in `results/`. **Manual** = instructions in `manual/` (needs sudo, a GUI, a second display, or would blank the user's screen).
All launches used a *separate* copy of the app (`local.windowwalker.audit` bundle id, own preferences, URL scheme stripped) except the explicitly labelled read-only probes of the user's running instance (PID 1982, v1.20.0, up 41 h).

## A. Soak: CPU / memory (measured) - `scripts/soak.sh`, `scripts/run_soak.sh`
Sampling every 10 s; slope = least squares over the post-warm-up 80 %; PASS = mean CPU < 1 % and drift < 5 %.

| State | Length | Mean / max CPU | Footprint start -> end | Slope | Drift | `leaks` | Verdict |
|---|---|---|---|---|---|---|---|
| Walking (Guts Aura, 48 pt) | 3 min | 0.01 % / 0.1 % | 20.16 -> 20.19 MB | -2.7 KB/min | 0.16 % | 0 leaks | PASS |
| Walking | 6 min | 0.02 % / 0.3 % | 20.22 -> 20.59 MB | +88 KB/min | 1.85 % | 0 leaks | PASS |
| Hidden (Enabled off) | 3 min | 0.00 % / 0.0 % | 18.64 -> 18.64 MB | 0 | 0.00 % | - | PASS |
| Hidden (Enabled off) | 6 min | 0.01 % / 0.5 % | 18.59 -> 18.59 MB | 0 | 0.00 % | - | PASS |
| Screen asleep | - | - | - | - | - | - | **Manual** (`manual/sleep-wake.md`) |

Reading the 6-min walking run: the footprint sits at 20.2-20.3 MB for ~290 s, then takes one +0.3 MB step at t=293 s (coinciding with app activations from this session's own tooling) - a step, not a creep; the slope figure is that step. A real **60-min soak was not run** (`scripts/run_soak.sh 60`).

Long-lived instance (read-only probes of PID 1982): up 41 h 20 min, **0.0 % CPU, footprint 24.2 MB, peak 25.9 MB, RSS 19 MB, 4-5 threads, 45 fds, `leaks` = "0 leaks for 0 total leaked bytes" (47.5 k nodes / 19.7 MB)**, heap dominated by `non-object` 14.4 MB + 36 x 272 KB blocks (sprite frame / CG caches). Not attributable to growth (no baseline for this sprite/session); fresh-start comparison above is 20 MB with a different sprite.

Idle activity (PID 1982, walking): `top -l 4 -s 5` -> %CPU 0.0, POWER 0.0, **IDLEW 2105 -> 2105 (zero idle wake-ups in 20 s)**; 10 s `sample`: main thread 100 % in `mach_msg` under `-[NSApplication run]`, NSEventThread parked, no other thread active. `pmset -g assertions`: nothing held by WindowWalker.

## B. Memory model: decode cost per sprite (measured) - `scripts/decode/main.swift` (links the app's real `Sprite.swift`)
Full table: `results/decode_raw.txt`. Selection (decoded = sum of CGImage bytes; peak = `ru_maxrss`):

| Sprite (source) | 48 pt @2x: frames / decoded / peak | 160 pt @2x: decoded / peak |
|---|---|---|
| Guts Aura 746x472 x50 (508 KB) | 151x96 / 2.8 MB / 17 MB | 31.0 MB / 61 MB |
| Spiderman 463x420 x70 | 105x95 / 2.7 MB / 15 MB | 30.0 MB / 55 MB |
| Blastoise 500x471 x47 | 101x95 / 1.8 MB / 16 MB | 19.4 MB / 45 MB |
| Rayquaza 110x97 x115 | 108x95 / 4.5 MB / 17 MB | 4.8 MB / 16 MB |
| Mando and Grogu 685x637 x4 (the current buddy) | 103x96 / 0.2 MB / 11 MB | 1.7 MB / 14 MB |
Decode time 0.00-0.14 s (main thread).

## C. Malformed / hostile assets (measured) - `scripts/gen_fixtures.py`, `results/fixtures_raw.txt`
| Fixture | Result |
|---|---|
| 0-byte, random bytes, header-only (20 B), PNG renamed .gif | `nil` / 1 frame - graceful (app keeps previous buddy) |
| Truncated 50 % GIF | 25 of 50 frames decoded, graceful |
| Canvas 65535x65535, 30000x30000 | `nil` (ImageIO refuses), peak RSS 7 MB |
| 20 000 frames x 16x16 | `nil` |
| 5000 frames x 64x64 (48 pt) | accepted: 78 MB decoded, **188 MB peak** |
| 4000 frames x 100x100 (160 pt) | accepted: 153 MB decoded, 215 MB peak |
| 800 frames x 500x500 (160 pt) | accepted: **312 MB decoded, 351 MB peak**; 1500 frames -> `nil` (ImageIO's own budget) |
| delay 0 cs and 1 cs | both normalised to 100 ms (`Sprite.swift:39`) |
No crash in any case; no app-level cap triggered (there is none).

## D. Frame pacing (measured, caveated) - `scripts/pacing/main.swift`
Uses the app's real `loadSprite` + `frameAnimation` on a layer in a near-invisible window; samples `presentation().contents` every ~1 ms. `results/pacing_raw.txt`:

| GIF (declared) | Observed mean | p95 | p99 | |observed - declared| mean / p95 |
|---|---|---|---|---|
| Spiderman (30 ms) | 30.4 ms | 30.9 | 59.9 | 0.7 / 1.0 ms |
| Giratina (40 ms) | 42.0 | 51.1 | 80.3 | 2.4 / 11.1 ms |
| Blastoise (50 ms) | 51.0 | 50.7 | 99.5 | 1.4 / 1.0 ms |
| Guts Aura (70 ms) | 71.3 | 71.0 | 139.5 | 1.7 / 1.1 ms |
| Lugia (70-140 ms, mixed) | 75.3 | 71.1 | 209.7 | 6.3 / 68.9 ms |
The key-time table reproduces the declared delays to 2e-16 s. Every p99 is almost exactly 2x the declared delay: a missed 1 ms poll on the sampling thread (probe artefact), not a dropped frame; the Giratina/Lugia p95s reflect display-refresh quantisation (frame changes land on 8.3/16.7 ms boundaries) and the mixed-delay file's cycle ordering in my error metric. Treat jitter figures as an upper bound; on-screen cadence needs Instruments.

## E. Persistence and corrupt data (measured) - `scripts/persist_test.sh`, `results/persist_raw.txt`
18 launches of the audit instance, each with one hostile preference. **All 18 stayed alive** (wrong types for `speed`, `wardrobe`, `appUses`, `seen`, `spriteSettings`; missing/directory `sprite`; `napStart=99`; `focusLength=0`; `notchShift=1e9`; `animation=0`; `speed=0/-5`). Resource outliers: `size=0`, `size=-50`, `size=400` -> **~230 MB RSS** (baseline 62-64 MB) because the sprite decodes at source resolution; `animation=0` and `size=400` showed 0.5-0.9 % CPU at the 6 s check. Not tried live: extreme sizes (would create a gigantic overlay window on the real WindowServer).
`kill -9` safety: not simulated by killing the app because all writes go through `cfprefsd` (the daemon, not the app, owns the file); by design nothing is half-written by the app except sprite copies (`importGIFs`).

## F. Network at runtime (measured) - `scripts/net_watch.sh`, `scripts/post_spotify.swift`, `results/net_raw.txt`
Zero sockets at idle; two TCP/443 connections and ~46 KB in / 5 KB out after one Spotify "Playing" event with `musicCover` on (details in `03-distribution.md`). `lsof -i` missed them; `nettop` caught them. The event was also received by the real app (same notification name) and followed immediately by "Paused".

## G. Not run (manual)
- Energy Impact, `powermetrics`, `xctrace` -> `manual/energy.md`
- `pmset displaysleepnow` / `sleepnow` / `caffeinate` scenarios -> `manual/sleep-wake.md`
- Second display, hot-unplug, mirroring, fullscreen, Mission Control, Stage Manager, auto-hide -> `manual/multidisplay-layering.md`
- Gatekeeper first-launch simulation -> `manual/gatekeeper.md`
- 60-minute soak
