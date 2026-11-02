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

`Scripts/release.sh` does build + install + DMG + Xcode build in one go. `Scripts/package.sh` produces `dist/WindowWalker-<version>.zip`; `Scripts/dmg.sh` produces a drag-to-Applications `dist/WindowWalker-<version>.dmg`.

## Use

Click the pokeball in the menu bar:

| Section | What it does |
|---|---|
| Enabled | Switch: show / hide the sprite (off = nothing runs) |
| Pokédex | One submenu per franchise; pick a GIF (small previews; a mini pokeball marks the active one), **Add GIF…**, or open the sprites folder |
| Settings (collapsible groups: General, Wandering, Sleeping, Speech Bubbles; click a header to fold it) | Speed, Animation (GIF playback rate), Size and Height (vertical offset) sliders; Flip Direction for GIFs that face left (remembered per GIF); Wander (random stops and pauses instead of steady back-and-forth); Sleep at Night with Bedtime / Wake Time sliders (default midnight to 6 am; the sprite lies on its side with animated zzz's; the **Napping** switch puts it down or gets it up any time, and at night, switching it off gets it up for a short stroll); Sleep Depth slider; Speech Bubbles Horizontal/Vertical sliders (a sample "!" shows while you drag); while wandering it shows a pixel-art "…" or "?" bubble at each stop |
| App | Total distance walked and sprites seen, Launch at Login, About, Quit |

GIFs live in `~/.window-walker/sprites/`. Put them in sub-folders named after the franchise (`Pokémon/Pikachu.gif`, `Star Wars/Grogu.gif`) to get one submenu per franchise; loose GIFs appear under "Other". Transparent-background GIFs work best.
Settings are saved automatically.

## Notes

- **Claude Code companion**: the sprite follows Claude Code on its own (it reads Claude's session registry, no setup): it hurries with a pulsing Claude spark while Claude works, stops and hops with a spark and "?" when Claude needs you, and cheers with a spark and a check when it is done. Works for the CLI, IDE extensions and (where they register) the desktop app's Code tab. It has priority over everything else (music, menu click, wander, sleeping). Switch it off under Reactions. For more precise permission-prompt detection you can optionally install Claude Code hooks with `Scripts/claude-hooks.sh install`.
- Reactions (each has a switch): the sprite jiggles with a ♪/♫ speech bubble while Spotify or Music plays, sleeps when the screen locks, hops with a heart when you plug in the charger, slows down when the battery is low, and shows a "?" for apps you rarely use.
- Sprites can be GIF, APNG or animated WebP. Picking a sprite recalls the old one into the menu bar pokeball and throws out the new one, and keeps the menu open.
- `Scripts/selftest.sh` runs a test copy of the app against fake system events and checks the main behaviours.
- Drop a GIF on the menu bar pokeball to add it. Automation: `open windowwalker://sprite/Pikachu`, `windowwalker://toggle`, `windowwalker://speed/40`, `windowwalker://size/32`, `windowwalker://wander/on`, `windowwalker://nap` / `windowwalker://wake`, `windowwalker://sleep/off` (also `on`, `off`; `sprite/<Franchise>/<name>`).
- Turning Enabled off recalls the sprite into the menu bar pokeball and turning it on throws it back out; opening the menu makes it hop and show a "!". All of it is skipped when Reduce Motion is on.

- Single instance: launching a second copy exits immediately and the running one keeps going.
- Runs on the primary display and hides when the menu bar is hidden (fullscreen apps).
- The menu bar is ~24 pt tall (~37 pt with a notch); sprites taller than that are clipped at the top of the screen. On notched Macs the sprite simply walks behind the notch.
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
| `main.swift` | Entry point, single-instance guard |
| `AppDelegate.swift` | Settings, franchise-grouped menu, notifications |
| `Walker.swift` | Overlay window and Core Animation walk |
| `Sprite.swift` | GIF decoding, placeholder sprite |
| `SpriteRow.swift` | Sprite rows in the franchise submenus |
| `SliderRow.swift` | Speed / Animation / Size / Height slider rows |
| `SpritePreview.swift` | Cached static previews |
| `Icons.swift` | Menu bar icon |
| `Config.swift` | Tunables and shared state |

## How it stays light

No timers or polling. The walk, flip and GIF animation are Core Animation animations executed by the
system render server, and layout is re-checked only on space / app / display change notifications.
