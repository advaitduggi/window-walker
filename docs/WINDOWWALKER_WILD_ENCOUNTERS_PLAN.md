# WindowWalker: wild Pokémon, battles and capture (plan)

Based on a static read of the repo (Pokedex.swift, Shiny.swift, Gifts.swift, the body and bubble lanes, Panel, Scripts/fetch-pokemon.sh). Nothing built or run. This is the design and the order of work; each stage in section 10 becomes its own Claude Code prompt.

## 1. What the player gets

Every so often a wild Pokémon walks onto the menu bar near your buddy. A small battle card drops under it. You pick moves (turn based, a few turns), weaken it, throw a ball, and if it holds, it goes in the Pokédex. If you ignore it, it wanders off. All of it plays on the bar and in one small card under the bar. No separate window, no game screen.

Scope rule: capture adds to the Pokédex. It does not lock any buddy. Every Pokémon stays pickable as today (decision 3 in section 12).

## 2. Where it lives on the bar

```
 menu bar:   [ your buddy ] ->  face off  <- [ wild X  Lv50 ]
                  HP ====                      HP ======
                                       +------------------------+
 battle card (small panel               |  Wild X appeared!      |
 hanging under the wild one)            | 1 Thunderbolt  2 Tackle|
                                        | 3 Quick Atk   4 Growl  |
                                        |      [Ball] [Run]      |
                                        +------------------------+
```

- The wild Pokémon is a second sprite layer in the same overlay stage as the buddy, driven by render-server animations (walk-in, idle, hit, faint, shake, flee). No per-frame code.
- The overlay window ignores the mouse on purpose (it must never block the real menu bar). So the clickable part is a separate small non-activating panel anchored under the wild Pokémon, like the existing panel. Keyboard works too: 1 to 4 for moves, B for ball, R for run.
- The buddy stops walking, faces the wild one, and plays its own Attack, Strike or Hop gesture for a move and Pain or Sad when hit. That reuses the pack art and the body lane. Each battle step is one cue (id), so the damage bubble ("-34", "Super effective!") starts and ends with the hit animation, as in the cue design.
- Each side has a tiny HP bar layer above the head. Damage numbers come from the bubble lane overlay slot.

## 3. Spawn model (Pokémon GO style, by rarity)

Pokémon GO does not publish exact spawn rates, as far as I know. What is observable is rarity tiers plus environment boosts. So use the main games' capture rate as the rarity proxy: it is a number per species in PokeAPI (3 to 255), already tied to how common a Pokémon feels.

- Weight per species: `w = (capture_rate / 255)^1.5 * 100 * stage` where `stage` is 1.0 for a basic or single-stage Pokémon, 0.6 for a middle stage, 0.35 for a final evolution (final forms are rarer, like GO). That gives 100 for a 255 species, about 64 at 190, 32 at 120, 7 at 45, 0.1 at 3. Babies are excluded. Legendaries and mythicals are excluded from random spawns (an optional rare event later, section 10 E8).
- Target shares to tune in E1 by simulation: roughly 60 percent common, 25 uncommon, 12 rare, 3 very rare.
- Shiny: reuse the existing `shinyOdds` roll and shiny art, so a wild shiny can appear and a shiny capture is recorded in the existing shiny dex.
- Habitat boost (E8, optional, capped at 3x so rarity still rules): hooks the app already has. Charging, USB or a drive plug: Electric and Steel. Night: Ghost, Dark, Psychic. Music: Normal and Fairy. Claude working or a build: Psychic, Fire or Fighting. CPU hot: Fire. Keep it a small table in one file.
- No repeats: a species cannot spawn twice in a row, nor again within the last 20 spawns, and never the Pokémon currently on the bar. An optional "only new Pokémon" setting (decision 1) drops already-caught species from the pool.

Pacing (one-shot timers only, no polling):
- Next spawn in a random interval, exponential with a mean of 40 minutes of buddy-present time (settings: Off, Rare 90, Normal 40, Often 15), minimum gap 10 minutes, at most 8 a day.
- The timer is one `Scheduler.after`. It is cancelled when the buddy sleeps, parks, hides, or the Mac locks, and re-armed with the remaining time when it returns.
- Gating: not in a meeting, not in a fullscreen game or fullscreen Space, not during Focus (it can appear when Focus ends), not while Reduce Motion is on (then a spawn is a bubble and a card with no walking), not while asleep. Claude working is allowed but quiet.
- A wild Pokémon stays 3 minutes (setting), then flees with a "got away" bubble and goes back in the pool after the no-repeat window. An unanswered battle card for 10 minutes counts as running away.

## 4. Battle engine (pure Swift, no UI, seeded RNG)

Real turn-based mechanics so the player actually runs the battle, kept small:

- Both sides use real base stats, types and moves from PokeAPI. Normalized level 50 for both (no grinding, no per-buddy bookkeeping). The buddy on the bar is the fighter, whatever it is (about 1000 species have stats; forms fall back to the base species through `Pokedex.entry(forSpriteNamed:)`).
- Stats: `HP = floor((2*base*L)/100) + L + 10`, other stats `floor((2*base*L)/100) + 5`.
- Damage: `((2*L/5 + 2) * power * A / D / 50 + 2) * STAB * typeEffect * random(0.85...1)`, crit 1 in 16 for 1.5x. Accuracy checks. Speed decides who moves first. No abilities, items or weather in v1.
- Type chart: PokeAPI `type_efficacy`, 18 types.
- Moves: each Pokémon gets 4 damaging moves picked offline by the generator script: two best STAB moves, one coverage, one cheap fast move, from its level-up and learnable list. No status moves in v1.
- Short fights: wild HP is scaled by a knob (start at 0.6) so a typical fight is 3 to 5 turns. Tunable by simulation in E5 (run 1000 seeded battles and print the turn-count histogram).
- Wild AI: picks the highest expected damage move 70 percent of the time, random otherwise.
- If the buddy's HP reaches 0 the encounter ends ("X was too tired, the wild one got away") and the next spawn is pushed back 20 minutes. The buddy never really faints and nothing is lost.
- If the wild one's HP would reach 0 it "hangs on at 1 HP" once per encounter, so a capture is always possible once. The second time it faints and is gone (no dex entry). That keeps stakes without frustration (decision 2).

## 4b. Using each Pokémon's own animations (the unique attacks)

What already exists: every pack ships `anims/<Name>.gif` for each animation the Pokémon has in SpriteCollab. Besides the moods (walk, idle, Hop = cheer, Charge = work, Hurt, Pain, Sleep, Dance) that is Attack, Strike, Shoot, Swing, Double, Rotate, Twirl, Appeal, Eat, Emit and a long tail of species-specific ones. `packExtras(for:)` lists them, `gesture(names, event:)` plays any of them with a lease at the size and stand height saved in the studio, and the Events pane already lets the user pick an animation per moment per Pokémon. The battle reuses all of that. Three layers:

1. **Classify (offline, in the generator).** Each of a Pokémon's four moves gets an intent from PokeAPI data: melee (contact, physical), heavy melee (contact, high power), slash (slicing), ranged (special, single target, no contact), beam or ball (pulse, ballistic), burst (hits all opponents, explosion), sound, setup (status on self). Each animation name gets a family from a small name table (about 25 known names); any name not in the table is a signature animation.
2. **Assign (per species, deterministic, cached).** Score each move against each animation: family match, plus a bonus for using a different animation per move. Every signature animation goes to exactly one move, the strongest STAB move first, so a Pokémon with unique attacks shows a different one for each. With fewer animations than moves, reuse by family. With none, the procedural lunge and a type-colored flash, so every Pokémon can still fight. The user can override any move in the studio: new Events slots "BATTLE MOVE 1 to 4" reuse the existing picker and the `eventAnims` store.
3. **Play it in sync with the real hit.** SpriteCollab's `AnimData.xml` (already downloaded by `fetch-pokemon.sh`) lists per animation its frame durations and, as far as I know, rush, hit and return frames. The generator ignores them today (it parses only name, size, durations and `CopyOf`); verify in a downloaded file, then write `rushFrame`, `hitFrame`, `returnFrame` into `meta.json`. The attacker plays the animation under a lease (a cue), a render-server `position.x` lunge toward the target runs between the rush and return frames, and at the hit time, not a guessed delay, the defender plays Hurt (Pain when the hit leaves it under 25 percent), the HP bar drops, the damage bubble pops and the type effect plays. With no hit frame, use 60 percent of the animation's length. In cue terms this is a new sync point, `atHit`, next to `atStart`, `atPeak` and `afterEnd`.

More details:
- **Ranged and special moves** (Shoot, Emit, signature animations): at the animation's shoot or emit moment a small type-colored pixel projectile (built procedurally from the existing `TypeShapes` and a palette per type, no new asset files) travels across the bar, then an impact burst by type. Melee gets a contact flash. One effect set for all Pokémon, so everything looks deliberate.
- **Every animation gets a job:** Hurt and Pain (taking a hit; Pain is also the low-HP stance), Hop (dodging a miss, victory), Charge (setup or a charge-up turn), Twirl, Dance and Rotate (victory or evade), Appeal (the wild one appearing, a taunt), Sleep (faint), Eat (using a berry).
- **Move buttons show the animation:** each button on the battle card has a tiny preview of that Pokémon's own animation (first frame, plays on hover) and a star on the signature move.
- **Sizes and looks:** every animation plays at its saved studio size and offset (`metricsProvider(key)`). The wild Pokémon has no saved looks, so on spawn the solver already used by `ensureLooks` computes them in the background, and until then the pack's `meta.json` fit is used. The wild one waits at its idle until its sizes are known; nothing plays at a wrong size.
- **Facing:** the buddy faces right, the wild one faces left, with the existing mirror logic (`shownArt(face:)`, the sprite flip).
- **Shiny:** a shiny wild Pokémon uses the shiny art for every animation.

## 5. Capture

- Real formula so weakening it matters: `a = ((3*maxHP - 2*HP) * rate * ball) / (3*maxHP)`, three or four shake checks with the classic `b = 65536 / (255/a)^0.25` rule. Status is out of v1, so no sleep or paralysis bonus.
- Balls: Poké 1x, Great 1.5x, Ultra 2x, Master auto-catches. The app already has the three ball looks (`BallLogo.Kind` poke, great, master) and the rule that a Great ball follows a long Focus and a Master ball a new trophy. Reuse that: a daily allotment of 5 Poké Balls, plus a Great Ball per Focus session of 25 minutes or more, plus a Master Ball for a new trophy (kept until used, max 1). Inventory is one small dictionary.
- Animation: throw arc, three shakes (frame keyframes on a ball layer), then a click or "it broke free". The existing `celebrate` plays on a catch.

## 6. Pokédex

- New store `caught`: species id to `{first: date, count, shiny: Bool}`, and `encountered`: species ids seen in the wild. Existing `seen` stays as is (buddies you have used, stored by path); a one-time migration maps it to species ids for the "Met" count.
- The picker's Pokédex view gets states: not seen, seen in the wild, caught (a ball icon), shiny caught. A "Caught" filter. The count line becomes "Caught N of total".
- New trophies in the existing Trophies file: first catch, 10, 50, 151 species, first shiny, all of one type.

## 7. How it fits the architecture you now have

- Entry: `Event.encounter(EncounterEvent)` through `Walker.handle`, so each encounter step mints a cue (id) like every other event. One door in.
- Presence: the encounter reads Presence. It starts only in `present(.walking or .standing)`. It is cancelled, with no penalty, on `hidden`, `parked`, `spawning`, `swapping`, `recalling`, `asleep`, a Space change, lock, or a buddy swap. All its timers are owned by the encounter and cancelled with it (the same owner-cancel rule as H2).
- Body lane: the buddy's attack and hit animations are normal gesture and mood requests with leases. The wild actor is not a second body lane: it is a small `WildActor` object with its own layer and a handful of render-server animations, started and cancelled by id.
- Bubble lane: damage, "Super effective", catch result and "appeared" are overlay bubbles keyed by cue id.
- Sound: existing Chirps funnel with a few new tags (hit, crit, caught). Haptics through the existing funnel.
- Settings: one "Wild Pokémon" section (frequency, only new, quiet during Focus, 3 minute stay, Reduce Motion behavior). Row titles for existing rows stay stable. Help.swift and CLAUDE.md updated.
- The removed Games pill slot in the panel becomes a Pokédex pill (opens the existing Pokédex view). That reuses the page slide-in code.

## 8. Data (nothing bundled)

The repo is public and bundles no Pokémon art or data. Keep that rule: extend `Scripts/fetch-pokemon.sh` to also write `encounters.json` next to `pokedex.json` from the same open PokeAPI CSVs: per species id, name, types, six base stats, `capture_rate`, `is_legendary`, `is_mythical`, `is_baby`, evolution stage (from `evolves_from_species_id`), and up to 12 candidate moves with type, power, accuracy, damage class. About 400 KB. Loaded only during an encounter and freed after, like `Pokedex.reset`. Without the file the feature is simply off, like the Pokédex today.

## 9. Risks

1. A second actor in an app built around one actor. Mitigation: `WildActor` is small, render-server only, and fully cancelled by the encounter.
2. Click targets. The overlay must stay click-through, so the battle card is a separate non-activating panel. It must never steal focus from the app the user is typing in (non-activating panel, key presses only when it is key by click, keyboard shortcuts only while the card is key).
3. Interrupting work. Spawn gating and the 3 minute stay keep it ignorable. Defaults are conservative and one switch turns it off.
4. Fun and balance. Fights must stay short. E5 simulates thousands of seeded battles before any UI exists.
5. Energy. No polling: one one-shot spawn timer, and zero cost while idle. Battles are turn based, so no per-frame work. Measure idle CPU after E3 and after E6.
6. Art credit. The sprite art stays community non-commercial art; Credits already covers it. No new assets are added.

## 10. Order of work (each stage ships and can be reverted alone)

- **E0. Remove the minigames.** Prompt already written (`WINDOWWALKER_REMOVE_MINIGAMES_PROMPT.md`). Do this first: it frees the Games slot and removes code the encounter work would otherwise have to dodge.
- **E1. Data and weights.** Extend `fetch-pokemon.sh`, add the `encounters.json` loader, the weight function and the no-repeat history. No UI. A SELFTEST scenario prints 200 rolls and the tier shares so the rarity can be tuned. Also here: the move intents (section 4b), the animation family table, and `rushFrame` / `hitFrame` / `returnFrame` written into `meta.json` after checking a real `AnimData.xml`.
- **E2. Dex store.** `caught` and `encountered`, the migration of `seen`, picker states and filter, Caught count. Trophies.
- **E3. Spawner.** Pacing, gating, one-shot timer owned and cancelled by Presence, a "wild X appeared" bubble and a debug `encounter now <id>` hook. The wild Pokémon is a static placeholder; dismissing it is the only action. Measure idle energy.
- **E4. WildActor.** Second sprite layer: walk in, idle, flee, hit, faint, ball shake, with the pack art and render-server animations. The buddy turns to face it. Cancel rules from Presence. The wild one's looks are computed in the background on spawn, and its whole animation catalog is available.
- **E5. Battle engine.** Pure Swift, seeded. SELFTEST simulation: determinism, turn-count histogram, catch-rate table. Tune the HP knob.
- **E6. Battle card.** The panel under the wild Pokémon, HP bars, move buttons with type colors, keyboard, the buddy's attack and hit gestures as cues, damage bubbles. Also here: the move-to-animation assignment (signature animations, one per move), the studio slots to override it, the projectile and impact effects, hit-frame sync (`atHit`) and the move buttons' animation previews.
- **E7. Capture.** Balls, inventory and daily allotment, throw and shake, dex entry, shiny catch, celebrate, trophies.
- **E8. Polish.** Habitat boosts, optional legendary event, settings page, Help, CLAUDE.md, Reduce Motion and VoiceOver, energy check.

Each stage runs the existing gates (`Scripts/overhaul-gates.sh S10`, the fast scenarios, the asserts) plus its own check, stops for a look by eye after E4 and E6, and reports with numbers.

## 11. What I would not do in v1

Status moves, abilities, items in battle, level-ups and XP, multiple Pokémon per side, trading, online anything. All of those can come later; none is needed for "pop up, fight, catch, dex".

## 12. Decisions I need from you

1. "Can't spawn twice": default is no repeat within the last 20 spawns and never the current buddy. Or stricter: once caught, a species never spawns again ("only new Pokémon")? Default: the first, with the second as a setting.
2. Knock-out rule: default is the wild one hangs on at 1 HP once, then a second KO makes it flee (no catch). Or always allow the capture?
3. Does capture gate anything? Default: no, it only fills the Pokédex and trophies. The alternative is a collector mode where only caught Pokémon can be picked as buddies.
4. Fight level: default is a flat level 50 for both sides. Or buddy levels earned from Focus time and Claude tasks (more depth, more bookkeeping)?
5. Frequency default: Normal (mean 40 minutes), or lower for a first release?
6. Move animations: automatic by default (section 4b) with a per-move override in the studio's Events pane. Or fully automatic with no override in the first release?
