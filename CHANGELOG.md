# Changelog

Newest first. Version numbers follow `Config/Info.plist`. The full behaviour notes live in `CLAUDE.md`.

## 1.30.x (unreleased changes since the wild-encounters build)
- **Wake from Mac sleep:** a sleeping buddy never shows walking pictures, and a gesture (the Hop) can no longer freeze in mid-air if its end was lost.
- **Pose guard:** one place (`PoseGuard.swift`) lists every mismatch between the buddy's state, art, animations and clock and repairs it; every body lease has a deadline; freezing the layer is a counted hold.
- **Actor / body layers:** the buddy is a placement layer (position, flip, effects) over a picture layer (frames and gestures), so a picture swap cannot move the buddy.
- **Feet anchor** (branch `refactor/feet-anchor`, tag `pre-feet-anchor` is the version before): the buddy stands on its feet point; lying down rotates only the picture. A recall or release now scales about the feet.
- **Crash note:** a fatal signal or uncaught exception appends a short backtrace to `~/Library/Logs/WindowWalker-crash.log`.
- **Debug view:** `windowwalker://debug/on` shows presence bits, the body lease, the overlay slot, bubble layers, animation keys and the last events.
- **Beat sheets:** a cue's bubble and body steps are one timed list on one clock. A bubble no longer appears (or chirps) after its body was cancelled by sleep, a hide or a recall; a late timer drops a beat instead of playing it late.
- **Tests:** the self-test ignores fullscreen Spaces by default, has a feet probe, and the build has zero compiler warnings.

## 1.30.0
- Wild encounters and battles (catch ring, dodge window, last chance, ball bag), Pokédex catch tracking.
