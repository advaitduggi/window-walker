# WindowWalker

A tiny macOS menu bar app: an animated GIF sprite runs back and forth along your menu bar.
Built for a minimal footprint — about 0% CPU when idle, ~20 MB RAM, ~280 KB on disk. No dependencies.

## Install

Requires macOS 13+ and the Xcode command line tools.

```sh
Scripts/build.sh --install     # builds and installs to /Applications
```

Or open the project in Xcode:

```sh
brew install xcodegen
xcodegen                       # generates WindowWalker.xcodeproj from project.yml
open WindowWalker.xcodeproj    # then ⌘R
```

`Scripts/package.sh` produces `dist/WindowWalker-<version>.zip`.

## Use

Click the pokeball in the menu bar:

| Item | What it does |
|---|---|
| Enabled | Show / hide the sprite (off = nothing runs) |
| Speed | Slider, 5–120 pt/s |
| Size | Slider, 16–160 pt tall |
| Notch padding | Notched Macs only: widen the portal around the notch (e.g. to match Alcove's open pill). A glowing guide shows the zone while you drag |
| Flip Direction | For GIFs that face left (remembered per GIF) |
| Sprite | Pick a GIF (animated previews), **Add GIF…**, or open the sprites folder |
| Launch at Login | Start automatically at login |

GIFs live in `~/.window-walker/sprites/`. Transparent-background GIFs work best.
Settings are saved automatically.

## Notes

- On notched Macs the notch is a portal: the sprite steps into one side and comes out of the other, skipping the notch.

- Runs on the primary display and hides when the menu bar is hidden (fullscreen apps).
- The menu bar is ~24 pt tall (~37 pt with a notch); sprites taller than that are clipped at the top of the screen.
- The app is ad-hoc signed, not notarized. On first launch of a downloaded copy, right-click → Open.

## Project layout

```
Sources/WindowWalker/   Swift sources (see below)
Resources/              Asset catalog (app icon)
Config/Info.plist       Bundle metadata, shared by Xcode and Scripts/build.sh
Scripts/                build.sh, package.sh, mkicon.swift (draws the icon)
project.yml             XcodeGen spec (the .xcodeproj is generated, not committed)
```

| Source file | Role |
|---|---|
| `main.swift` | Entry point |
| `AppDelegate.swift` | Settings, menu, notifications |
| `Walker.swift` | Overlay window + Core Animation walk |
| `Sprite.swift` | GIF decoding, placeholder sprite |
| `Icons.swift` | Menu bar icon |
| `Config.swift` | Tunables and shared state |

## How it stays light

No timers or polling. The walk, flip and GIF animation are Core Animation animations executed by the
system render server, and layout is re-checked only on space / app / display change notifications.
