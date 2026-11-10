# Multi-display and window-layering checklist (manual; needs a second display / GUI)

Record pass/fail + a screenshot for each. "Primary" = display with the menu bar origin (NSScreen.screens.first).

1. Second display attached, "Displays have separate Spaces" ON (default): sprite only on primary. Expected by design; the secondary bar has no pet.
2. Same with the setting OFF (System Settings > Desktop & Dock > Mission Control): menu bar exists only on the primary.
3. Hot-unplug the *secondary* mid-walk: no visual glitch, walk continues.
4. Hot-unplug the *primary* (make the secondary primary in Arrange first): sprite re-lays along the new primary within ~2 s; `defaults`-sprite scale re-decoded (check Retina vs non-Retina by eye: crisp?).
5. Mirroring on/off (System Settings > Displays > Use As > Mirror): sprite on the mirrored primary, width = mirrored screen.
6. Mixed DPI (Retina + 1x external as primary): `syncScale()` re-decodes; no blur/double-size.
7. Fullscreen app (green button) on primary: sprite hides; leaving fullscreen: returns within 1.5 s.
8. Fullscreen video (YouTube, QuickTime): hides (fullscreenWindowCovers).
9. Mission Control (Ctrl-Up): sprite should not appear above the Mission Control layer; note behaviour.
10. Stage Manager ON: sprite remains on the bar; does not get shoved into the Stage strip.
11. Menu bar auto-hide (Always): sprite hidden; (Fullscreen only): sprite visible when not fullscreen.
12. Click-through: click/drag on the bar under the sprite (menu extras, Control Center): must reach the real item.
13. Notched Mac only: portal jump at the notch; with an external primary there is no notch behaviour.
14. Dock on left/right/bottom: no effect on sprite height; check overlap with a tall Dock on a small screen.
15. Screen resolution change (Displays > Resolution) while walking: width rebuild, no stuck position.
16. Login window / screen saver: sprite hidden (documented in CLAUDE.md as a gotcha).
