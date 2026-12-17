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

## Get the Pokémon sprites (optional)

The app and this repository contain **no Pokémon art**. On first launch you get a plain placeholder buddy; add your own GIFs, APNGs or WebPs any time (see Use below). To fill the picker with the Pokémon library, run:

```sh
Scripts/fetch-pokemon.sh   # also writes encounters.json (stats and moves, for the wild encounters in progress)
```

It downloads the community's [SpriteCollab](https://github.com/PMDCollab/SpriteCollab) art and [PokeAPI](https://github.com/PokeAPI/pokeapi) data onto your own Mac (nothing is added to the app), then writes one sprite pack per Pokémon into `~/.window-walker/sprites/Pokémon`, plus the Pokédex and the artist credits. Expect roughly 1 GB of downloads kept in `~/.cache/window-walker-pokemon` (safe to delete afterwards) and about 800 MB of finished sprites, so the first run takes a while. It needs the Xcode command line tools, never overwrites files you already have, and can be re-run to top up. The art is CC BY-NC 4.0 (non-commercial use, with credit): see [CREDITS.md](CREDITS.md).

## Use

Click the pokeball in the menu bar (right-click it for Help & Symbols, About and Quit). A short home screen opens, and every topic is a page that slides in (tap **Back** or press Esc to return):

- **The card at the top** shows your buddy, what it is doing right now, and one big switch to show or hide it. **Speed** and **Size** sit right under it, in plain words.
- **Buddy**: a grid of your sprites with franchise filters (put GIFs, APNGs or WebPs in `~/.window-walker/sprites/<Franchise>/`, drop one onto the pokeball, or use "Add Your Own GIF…"), plus **Movement & looks** (wiggle, height, direction, roaming; on a notched Mac, sliders move and widen the notch portals while a glowing outline shows where they are; shadow, footprints, speech-bubble position) and the **Wardrobe** (one buddy per app). Every buddy remembers its own speed, size, height, wiggle, direction and roaming.
- **Reactions**: five groups, each with one switch for the whole group (tap in to choose one by one). **Developer** (Claude Code, Build buddy, Git buddy, long-command bell, progress trail, haptic taps), **Media** (music with an album cover option, headphones, screen recorders), **Mac health** (battery, overheating and memory, Low Power Mode, low disk space, Bluetooth battery, offline), **Plug & files** (drives, USB, displays, finished downloads, AirDrop, screenshots; the three that watch a folder stay off until you switch them on yourself) and **Daily life** (Meeting mode, sleep when locked, daily greeting with streaks, trophies, new apps).
- **Focus**: the timer's lengths and breaks. **Bedtime & calendar**: sleep window, depth, napping, and the calendar heads-up.
- **App**: start at login, Help, About, reset, quit and your stats.

Transparent-background GIFs work best. Settings are saved automatically.

## Wild Pokémon

Optional, and it needs the sprites above (`Scripts/fetch-pokemon.sh --encounters-only` adds just the battle data to a library you already have). Now and then a wild Pokémon walks onto the menu bar and your buddy stops to face it.

- **FIGHT** opens a turn-based battle: each side uses its own moves and animations. Keys **1-4** pick a move, **B** throws a ball and **R** runs, once you have clicked the box.
- **Catch it** by throwing a ball; it is easier when it is weaker. You get 5 Poké Balls a day, a Great Ball for a Focus of 25 minutes or more, and a Master Ball for a new trophy.
- **Dodge:** as the wild one strikes, click the box (or press Space) to take 40 % less damage. **Catch ring:** after picking a ball, a ring closes on the wild one again and again; click while it is small for better odds. Knock it out and you still get **one last throw** at a penalty, or let it go.
- What you see and catch fills the Pokédex (the pokéball button, then the Pokémon list). Legendaries drop by about once in a hundred visits.
- Which animation each move plays: in the sprite studio, **REACT > BATTLE**.
- How often they come, and the rest of the settings: **Reactions > Wild Pokémon** (Off turns it off). Nothing appears during a Focus, a meeting, bedtime or a fullscreen app.

## Notes

- **Claude Code companion**: the sprite follows Claude Code on its own (it reads Claude's session registry, no setup): it hurries with a pulsing Claude spark while Claude works, stops and hops with a spark and "?" when Claude needs you, and cheers with a spark and a check when it is done. Works for the CLI, IDE extensions and (where they register) the desktop app's Code tab. It has priority over everything else (music, menu click, wander, sleeping). Switch it off under Reactions. For more precise permission-prompt detection, and so the spark's bubble can show **what Claude is using** (a pencil while it edits, a book while it reads, a magnifier while it searches, a terminal for commands, a globe on the web), install the optional Claude Code hooks with `Scripts/claude-hooks.sh install` (run it again after updating to refresh the hook script).
- Reactions (each has a switch): the sprite jiggles with a ♪/♫ speech bubble while Spotify or Music plays, sleeps when the screen locks, hops with a lightning bolt when you plug in the charger, slows down when the battery is low, and shows a "?" for apps you rarely use. With **Album cover in bubble** on (Spotify only), the bubble shows the pixelated album cover with ♪ ♫ ♪ drifting up beside it; the cover is fetched once per track from Spotify's public oEmbed endpoint, and Music.app or local files keep the notes. Brief reactions (bolt, heart, "?", "!") always show, even over Claude, Focus or music, and the longer-lived bubble returns right after.
- **Build buddy**: run `Scripts/build-hooks.sh install` once (it adds a marked block to `~/.zshrc`, with a backup; `remove` undoes it) and open a new terminal tab. While `xcodebuild`, `swift build`, `npm`/`pnpm`/`yarn`/`bun`, `cargo`, `make`, `gradle` or `go build|test` run, the sprite wears a hammer bubble with the tool's own badge; when the command ends it cheers with a green check or shakes its head with a red cross. Ctrl-C gives no verdict. Switch it off under Reactions. Builds started with ⌘B inside the Xcode app are not covered. Anything can also call `open -g "windowwalker://build/start?tool=swift&id=1"` then `.../pass?...` or `.../fail?...`.
- **Mac awareness** (Reactions > Mac health and Plug & files): the buddy puts on headphones when AirPods or other Bluetooth audio connect, notices USB drives and displays (and gets worried if a drive is pulled out without ejecting), glows red and slows down when your Mac overheats or runs short of memory, slows in Low Power Mode, and can flash a camera at screenshots (off by default).
- **Say something**: `open -g "windowwalker://say?icon=heart"`, `...say?text=OK`, `...react/check`, with `&tier=quiet|normal|urgent` and `&seconds=3`. Icons: heart, bolt, frown, exclaim, question, dots, note, spark, hourglass, check, cross, headphones, drive, display, camera, hot, memory, lowPower. Text is up to three characters. In the Shortcuts app, look for WindowWalker's actions (Show a Bubble, Show or Hide the Buddy, Start or Stop Focus), or use "Open URL" with the links above.
- **Notch portal**: on a MacBook with a notch the buddy doesn't walk behind it, it hops into a glowing portal on one side and pops out of the other (Buddy > Movement & looks > Jump through the notch).
- **Sleep in the notch**: at bedtime the buddy hurries to the notch, hops in and sleeps out of sight inside it; only the "z"s drift out of its edge. In the morning (or on Wake Up, or when Claude starts) it pops out again. The bed follows your Portal position / width (Bedtime & calendar > Sleep in the notch).
- **Haptic taps**: a tiny trackpad tap when Claude needs you (one firm), when Claude is done (two light) and when a build passes or fails. Felt only while a finger rests on the trackpad; no sound (Reactions > Developer > Haptic taps).
- **Looks** (Buddy > Movement & looks): a soft **ground shadow** that leans with the time of day (long and to the right in the morning, short at noon, to the left in the evening, faint at night) and tiny **footprints** that fade behind the buddy.
- **Progress trail**: a thin line along the bottom of the menu bar for things that take a while. Builds show a shimmer in their tool's colour. For your own: `open -g "windowwalker://task/start?id=render&label=Export&color=orange"`, then `...task/progress?id=render&progress=0.4`, then `...task/done?id=render` (or `fail`); or run any command as `wwrun <command>` (added by the build hook). In Shortcuts: "Update the Progress Trail".
- **Sprite packs**: a folder with `walk.gif` and optionally `work.gif`, `cheer.gif` and `sad.gif` (any of GIF / APNG / WebP) inside `~/.window-walker/sprites/` shows up as one buddy named after the folder, and changes picture when Claude or a build is working, when something succeeds, and when something fails.
- **Sprite sheets**: Buddy > Import Sprite Sheet… (or drop a wide PNG on the pokéball) lets you set the grid, then saves an animated PNG into `Imported/`.
- Sprites can be GIF, APNG or animated WebP. Picking a sprite recalls the old one into the menu bar pokeball and throws out the new one, and keeps the panel open.
- `Scripts/selftest.sh` runs a test copy of the app against fake system events and checks the main behaviours.
- Drop a GIF on the menu bar pokeball to add it. Automation: `open windowwalker://sprite/Pikachu`, `windowwalker://toggle`, `windowwalker://speed/40`, `windowwalker://size/32`, `windowwalker://wander/on`, `windowwalker://nap` / `windowwalker://wake`, `windowwalker://sleep/off` (also `on`, `off`; `sprite/<Franchise>/<name>`).
- Turning Enabled off recalls the sprite into the menu bar pokeball and turning it on throws it back out; opening the panel makes it hop and show a "!". All of it is skipped when Reduce Motion is on.

- Single instance: launching a second copy exits immediately and the running one keeps going.
- Runs on the primary display and hides on fullscreen Spaces (fullscreen apps, videos, Split View) and when the menu bar is hidden; it is back, still walking, when you return to the desktop.
- The menu bar is ~24 pt tall (~37 pt with a notch); sprites taller than that are clipped at the top of the screen. On notched Macs the sprite simply walks behind the notch.
- The app is ad-hoc signed, not notarized. On first launch of a downloaded copy, right-click → Open.

## Credits

The Pokémon sprites and portraits are **not ours**. They are the work of the PMD Collab community and many individual artists (a lot of the originals are Spike Chunsoft's own game art): [SpriteCollab](https://github.com/PMDCollab/SpriteCollab), licensed [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/): free to copy and remix for **non-commercial** use with appropriate credit. SpriteCollab prescribes no exact credit line, so ours reads:

> Pokémon sprites and portraits: PMD Collab SpriteCollab and its community artists, CC BY-NC 4.0 (non-commercial use). Source: https://github.com/PMDCollab/SpriteCollab

> Pokémon and its characters belong to Nintendo, Creatures Inc. and GAME FREAK inc. WindowWalker is an unofficial fan project, not affiliated with them.

The full list of sprite artists is in [CREDITS.md](CREDITS.md).

The same text is in the About panel and under Settings > Credits. The artists of each Pokémon are shown in the sprite studio (right-click the name), from `credits.json`, which `Scripts/fetch-pokemon.sh` writes from SpriteCollab's own tracker (`Scripts/fetch-pokemon.sh --credits-only` adds it to an installed library).

Because the art is non-commercial, **it is never bundled**: this repository and the built app contain no SpriteCollab pictures. `Scripts/fetch-pokemon.sh` downloads them to your own Mac (`~/.window-walker/sprites`) and a built app must not bundle or redistribute them. The only art in `Resources/` is the app icon (the owner's own pokéball logo).

## Legal & Disclaimers

### Intellectual Property Notice
This is an unofficial, non-commercial, fan-made application.
* **Pokémon** and all related names, characters, designs, and media are trademarks and copyrights of **Nintendo, Game Freak, and The Pokémon Company**.
* No copyright infringement is intended. This project is not affiliated with, endorsed by, or associated with Nintendo or The Pokémon Company in any way.

### Project Licensing
* The **source code** of this application is licensed under the [MIT License](LICENSE).
* The **graphical assets (sprites)** are property of their respective creators via the PMDCollab community and are protected under the [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/) license.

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
| `AppDelegate.swift` | Settings, status item, notifications |
| `Panel.swift`, `PanelTabs.swift`, `PanelParts.swift` | The settings popover: header, tabs, sprite grid and rows |
| `Walker.swift` | Overlay window and Core Animation walk |
| `Sprite.swift` | GIF decoding, placeholder sprite |
| `ClaudeTools.swift`, `Haptics.swift`, `Looks.swift` | Tool icons for Claude's working bubble, trackpad taps, and the shadow / footprints / notch-bed / haptics switches |
| `Encounter.swift`, `Battle.swift`, `BattleAnims.swift` | Wild Pokémon: data and rarity, the battle engine, move animations |
| `Wild.swift`, `WildActor.swift`, `BattleCard.swift`, `BattleFlow.swift`, `WildCard.swift` | The visitor on the bar, the battle box and how a turn plays out |
| `DexStore.swift`, `BallBag.swift` | What you have seen and caught, and your balls |
| `SliderRow.swift` | Speed / Animation / Size / Height slider rows |
| `SpritePreview.swift` | Cached static previews |
| `Help.swift` | Help & Symbols window: what every icon and bubble means |
| `Icons.swift` | Menu bar icon |
| `Config.swift` | Tunables and shared state |

## How it stays light

No timers or polling. The walk, flip and GIF animation are Core Animation animations executed by the
system render server, and layout is re-checked only on space / app / display change notifications.

## Security notes

- Built for every Apple-silicon Mac on macOS 13 or later (arm64, minimum OS pinned in `Scripts/build.sh`).
- The only network access is the optional Spotify album cover, restricted to Spotify's own hosts (`SpotifyNet.swift`); everything else is local.
- Sprite files are size-limited (25 MB, 600 frames, 48 MB decoded) and saved settings are range-checked on load.
