# WindowWalker: overview for another Claude session

This file is a briefing, not a spec. It explains what the app is, what its sprites and "variations" are, and how the **sprite studio** (the preview / settings window) works. The menu bar behaviour is only summarised. The full source of truth is `CLAUDE.md` in the repo.

## What it is

A tiny macOS menu bar app (AppKit + Core Animation, no dependencies, Apple silicon, macOS 13+). A pet-like animated sprite (a "buddy", usually a Pokémon) walks back and forth along the menu bar of the primary display, in a click-through overlay window. It reacts to what the Mac and the user are doing (Claude Code activity, builds, music, battery, meetings, sleep, and so on) with small pixel speech bubbles and animations.

Hard design rules:
- Idle CPU is about 0%. No polling and no per-frame code. Walking, flipping and frame swaps are `CAKeyframeAnimation`s that run in the render server. Timers are one-shot only.
- Reactions are event-driven (notifications, FSEvents, URL scheme `windowwalker://...`).
- Third-party sprite art is never put in the repo or the app bundle. It lives in `~/.window-walker/sprites/`. It is SpriteCollab's (CC BY-NC 4.0, credit required): see `Credits.swift`, the README Credits section, About and Settings > Credits.
- Test hooks exist only behind `#if SELFTEST`. `Scripts/selftest.sh` runs a test copy with its own bundle id.

Build and run: `Scripts/build.sh --install` (builds with swiftc, installs to /Applications), `Scripts/release.sh` (also DMG and the Xcode project). The project is `project.yml` (XcodeGen). `WindowWalker.xcodeproj` is generated, so never hand-edit it. The version lives only in `Config/Info.plist`.

## The menu bar side (short)

- The status item is a pixel pokéball. Clicking it opens a small popover: a header card, Speed and Size sliders, a Metrics card, a buddy picker and a games page. A gear opens the settings window, which hosts the sprite studio.
- The buddy sleeps at night (optionally inside the notch), jumps through the notch, hides in fullscreen and meetings, and is thrown out of a pokéball when it appears and recalled into it when it leaves.
- Reactions are grouped as Developer (Claude Code, builds, git), Media, Mac health, Plug & files and Daily life. Each has a switch.
- One persistent bubble holds the slot at a time, in this order: Claude > Build > Focus > Music. One-shot bubbles show briefly over those.

Everything else about the menu bar is in `CLAUDE.md`.

## Sprites

A **buddy** is one of:
- A plain GIF / APNG / animated WebP / PNG in `~/.window-walker/sprites/` (optionally inside a franchise folder). It is used as the walk art. It faces right by default.
- A **sprite pack**: a folder with `walk.gif` (or png / apng / webp) and optional mood pictures. The pack is listed as one buddy named after its folder, and its identity path is the walk file.

Pack files:
- `walk`, `idle`, `work`, `cheer`, `sad`, `sleep`, `dance`, `pain`. These are the **moods**. A missing mood keeps the walk picture. A missing sleep picture means the buddy sleeps rotated onto its side.
- `anims/<Name>.gif`: every other animation the pack has (Attack, Hop, Strike, Rotate, LookUp, Nod, Pose, Double, Swing, and so on).
- `angles/<animation>-<row>.gif`: the same animation seen from 8 directions (row 2 is the usual side view, row 6 its mirror, and row 7 a three-quarter view toward the viewer).
- `portrait.png` and `portraits/<emotion>.png`: portraits used by the picker and the panel header.

The Pokémon packs (about 970) are generated from SpriteCollab by `Scripts/fetch-pokemon.sh` and `Scripts/pokemon-sprites.swift`. The Pokédex data (`pokedex.json`) gives each Pokémon's number, types and description. Types drive a flair effect when the buddy is thrown out of its ball (`Walker.typeFlair`).

Art is decoded once at the display size (`SpriteCache`, with limits in `SpriteLimits`) and played as a frame animation in the render server. Small art is enlarged with nearest-neighbour.

## Variations

A **variation** is one animation of a buddy that the app can show: `walk` (always), the moods (`idle`, `cheer`, `sad`, `pain`, `sleep`, `work`, `dance`) and each extra animation (`x:<Name>`). Each variation has its **own look**, stored per buddy:

`variantLooks[spritePath][variationKey] = [size, height, bubbleX, bubbleY, bubbleScale, facing, bubbleFlip, shiftFrac]`

- Size is the sprite's height in points. Height is the stand height (offset above the bar's bottom edge). Sideways shift is a fraction of the picture's width.
- Bubble values are the speech bubble's nudge and scale for that variation, plus its mirror flag.
- Facing is the direction row (0 to 7) the animation is drawn from.
- Speed is stored separately, in `animSpeeds[path][key]`, as a divided frame delay.
- Frame edits are stored in `frameEdits[path][key] = [sequence, start, end]`.
- Events map moments to animations: `eventAnims[path][eventId] = variationKey`. The moments are Claude done, Claude waiting, success, failure, trouble, notice, wake and stops.

The bar applies a variation's own size and height when it shows that animation (`AppDelegate.variantMetrics`), and a variation's own bubble nudge through `Walker.bubbleProvider`. The `walk` variation is special: its values are the bar's values, because walking crosses the bar. Moods and extras are stood still on the bar as short gestures (Hop, LookUp, Attack) and then the walk resumes.

Other rules:
- While crossing the bar, the buddy always wears its walk art.
- Asleep means the sleep art only.
- A mood without art keeps the walk art.
- Gestures play the pack's own animation where it has one (Claude done: Roar, else Attack, else Strike, else Hop, else a made-up jump).
- **Smart integration** compares each animation's first and last pictures with the walk and stores `[enter, exit]` picture numbers, so the walk resumes at the picture that looks like the animation's last one.

## The sprite studio (focus of this file)

Source: `Sources/WindowWalker/StageView.swift` and the `Stage*.swift` extension files (see the table at the end). The class is `StageView`, inside the settings window. Related files:
- `CopyLooks.swift`: copy a look to other buddies.
- `FrameEdits.swift`: the frame editor.
- `EventAnimations.swift`: the Events pane.
- `Priority.swift`: bubble priority.
- `SmartIntegration.swift`: the integration pass.

Design: pixel-art, in a pokéball-red kit (`PixelButton`, `PixelSlider`, `PixelSteps`, `PixelTab`, `FilmStripView`). **Nothing reaches the menu bar until Save.** Save is a small floppy-disk button. It is bright while something is unsaved, shows a progress arc while saving, then a tick. Closing the window with unsaved changes asks Save / Discard / Cancel.

### Layout

- **The arena.** It is the preview stage, drawn with a striped sky that follows the app's sleep window (night with stars, dawn, dusk and day), a platform disc, and the buddy standing on it.
- **A menu bar canvas.** This is a dashed glass strip at a fixed scale (`bubbleK`, 3.3 stage points per menu-bar point). Size, height and bubble edits are 1:1 with the real bar. A thin yellow line marks the bar's bottom edge. "Toggle window" shows or hides the strip.
- **Header.** Previous / next buddy arrows and the buddy's name. A Character / Bubble / Events tab switch sits at the top centre, and the floppy Save is at the right.
- **Film strip.** In the dark band under the stage, the buddy's real animations appear as tiles with arrows. Each tile has a small tick square for group editing and a small overlay button that lays that animation's first picture over the others as a 20% ghost, to line animations up.
- **Speed dial.** A small clock-face control at top right with ¼, ½, 1 and 2 stops. Speed is per variation.
- **Turntable.** A dotted ring on the platform rim with a red knob you drag to set the direction. It snaps to directions the animation really has art for, and mirrored stops exist for every side view. Studio direction and the bar's direction are kept as one truth: a variation with no saved direction opens on what the bar shows.
- **Size slider** (red, right side). The number is clickable to type an exact value. Height is no longer a slider: use MOVE.
- **Tool row (footer).** Re-sync leftmost, then (right end) Undo and Redo and the group chip; on the Bubble tab Undo / Redo | Reset, All animations (Edit priority sits at the top right of the stage). There is no Edit frames button. Re-sync refits the buddy (keeping Custom looks) or exactly the animations you selected on purpose; right-click any control for a one-line help.

### The Character tab

- **MOVE** freezes every animation on its first picture and lets you drag the buddy up and down (height) and left and right (sideways shift). It stays on until pressed again, and it resumes on another tab or editor.
- **Group editing.** Tick the small squares on animation tiles, or press Group all. A change to the one showing is carried to every other member: size and bubble size as a ratio, height, sideways place and bubble place as a shift, speed as a ratio, and bubble flip copied. Edits are staged until Save.
- **Copy look to…** was removed: the automatic fit sizes every buddy itself, so copying looks between buddies had no job left.
- **Sync smart settings.** Relative to the walk's first picture, every other animation gets the size and stand height that make its first picture match the walk's. It is staged until Save.
- **Ghost overlays** show one animation's first picture over the others to line animations up.

### The Bubble tab

- The speech bubble can only be dragged while this tab is open. Drag it in the picture to set its x and y offset. The bottom row reads, left to right: the Default / Custom label, the Bubble size slider, Flip (mirrors the bubble), then Undo / Redo, and Reset and All animations at the right edge. All animations is red when on (every animation gets the bubble) and grey when off. Edit priority is a button at the top right of the stage. The animation switcher is the name plate at the top left (just the animation's name, an arrow each side, a dot for unsaved bubble edits); the band at the bottom holds only the symbol strip.
- A **Group all** chip also appears here (same behaviour as on the Character tab), so bubble edits can apply to every animation in the group.
- The film strip becomes a **symbol strip**: pick which symbol the preview bubble shows (preview only, not saved).
- **Edit priority** (bottom left) opens a vertical stack of the four things that hold the bubble slot (Claude, Builds, Focus, Music). Drag to reorder. The top one wins when several are active.
- A bubble has a frame (outline, fill, tail, mirrored with the sprite) and a glyph (always faces forward).

### The Events pane

Each moment that triggers an animation has a row with arrows to pick which of the buddy's real animations plays for it. "Usual" means the default behaviour. It is saved per buddy, and a missing animation falls back.

### Frame editor

The frame editor is opened from an animation's right-click menu (Edit sprite frames). It shows only the selected picture, large: drag it to move it, drag a corner square to scale it, double-click it to reset it. One timeline sits at the bottom with Play on its left (Space plays); each picture is a tile (click to select, drag to reorder), and the start and stop brackets sit on the strip itself (tiles outside the played stretch are faint). Copy, Delete and Reset sit at the bottom right of the tool row, left of a divider and Undo / Redo (also in the tile's right-click menu, with Start here and Stop here). Under the timeline: `Picture 3 of 10` and `Plays 1 to 10`, plus a `120%` chip when the picture is not plain (click it to reset). Undo and Redo (Cmd-Z, Shift-Cmd-Z) are the last pair; arrows step pictures, Delete removes, Cmd-D copies, Esc or Back leaves. Save stores the edit, applied through `AppDelegate.withSpeed` so the bar plays the edited order and range too.

### Other studio behaviours

- Resting the pointer on a studio control for about 0.7 s shows a tip (`Tip`, `TipHover`).
- Per-variation edits are stashed when you switch variation (`dirtyLooks`) and loaded again on return.
- The walk variation's direction goes to the bar as its own art when it exists, else as the opposite direction's art plus the bar's flip.
- Studio state is checked in the self-test through `settings ...` commands, such as `settings mood`, `settings save`, `settings frames ...` and `settings event ...`.

## Where to look in the code

| Topic | File |
|---|---|
| Overlay window, walk timeline, bubbles, flair, gestures, sleep | `Walker.swift` |
| Settings window (sidebar, pages) | `SettingsWindow.swift` |
| The sprite studio (`StageView`), by area | `StageView.swift` (state, init, layout) + `StageHeader`, `StageFooter`, `StageBuddyTab`, `StageTurntable`, `StageInput`, `StageArena`, `StageBubbleTab`, `StageReactionsTab`, `StageFrameEditor`, `StageTour`, `StageTestHooks` |
| Pixel controls, film strip, tips | `PixelKit.swift`, `Tips.swift` |
| Fit audit over every pack (no UI) | `Scripts/fitcheck.sh`, `FitCheck.swift` |
| App state, reactions, per-buddy settings, the URL scheme | `AppDelegate.swift` |
| GIF decode, sprite packs, frame animation | `Sprite.swift` |
| Variation looks, speeds and edits applied on the bar | `AppDelegate.swift` (`variantLooks`, `variantMetrics`, `withSpeed`) |
| Pokédex, picker, quick swap | `Pokedex.swift`, `BuddyPicker.swift`, `QuickSwap.swift` |
| Type effects | `Walker.swift` (`typeFlair`), `TypeShapes.swift` |
| Bubbles and icons | `Bubbles.swift`, `BubbleIcons.swift`, `ClaudeTools.swift` |
| Self-test harness | `SelfTest.swift`, `Scripts/selftest.sh` |

## Working rules for a Claude session on this repo

- Read `CLAUDE.md` first. It is long but authoritative.
- No dependencies, no polling and no per-frame code. Use Core Animation and notifications.
- Never animate a single scale axis on the sprite layer (the flip is a negative x scale). The sprite layer takes no implicit animations (`Walker.noImplicit`).
- New numeric preferences go through `stored(_:_:_:)`. New reaction switches are added in `reactionGroups()` and in `Help.swift`.
- Studio edits stay unsaved until the floppy Save.
- Bump the version only in `Config/Info.plist`.

- Self-test: `--only` / `--list`, invariants section, test build pinned to macOS 13 target (see CLAUDE.md).

## Version 1.29.0 (changes since 1.27.0)

Studio split into `Stage*.swift` and `PixelKit.swift` (no behaviour change); `Scripts/fitcheck.sh` audits the solver over every pack; the studio's gap and overlap numbers now measure the worst picture (what `fitSize` enforces) and name it; the stand height keeps its tenth when saved (Auto buddies stay Auto); the overlap setting snaps to whole percents. Also in this release line: the settings window and studio redesign, shiny mode, chirps, the tile right-click menu, the frame editor and Bubble tab regroup.

- **Panel (1.29+)**: one column; header (pin star, Buddies, Studio and settings), banners, Quick Swap (drag, menu, Cmd-1…6), Controls (Speed + Roam / Shiny / Sound / Focus / Games), collapsible System card, footer (Settings, Hide buddy, Quit). Buddies and Games are pages that slide over home.
