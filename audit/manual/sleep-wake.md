# Sleep / wake checklist (manual; `pmset displaysleepnow` blanks and may lock the screen, so the audit did not run it)

Run `audit/scripts/watch_state.sh` in a second terminal first (prints CPU/RSS/footprint every 2 s).

| # | Action | Observe after wake |
|---|---|---|
| 1 | `pmset displaysleepnow`; wait 60 s; press a key | Sprite visible, walking, no teleport / catch-up burst; CPU ~0 during sleep; window frame correct |
| 2 | `pmset sleepnow` (system sleep), wait 2 min, wake | Same. Then `defaults`-free check: bedtime state correct (`isNightNow`), nightTimer re-armed (no double sleep) |
| 3 | Sleep across a bedtime boundary (set Bedtime = now+2 min via the panel, sleep 5 min, wake) | Sprite is asleep on wake (screensDidWake -> environmentChanged -> updateNight) |
| 4 | `caffeinate -d -t 120` while the display is lit, then idle | Nothing changes (no assertions held by the app) |
| 5 | Lock screen (Ctrl-Cmd-Q) 30 s, unlock | Sleep-on-Lock nap then wake-up hop; daily greeting only on the first unlock of the day |
| 6 | Change clock +2 h in System Settings, then back | `NSSystemClockDidChange` re-arms the night timer; no stuck sleep |
| 7 | Close the lid with an external display attached (clamshell), reopen | Sprite on the correct primary screen; `reactDisplays` bubble at most once |
Expected from the code (01-static P7): no NSWorkspace willSleep/didWake handling exists; only `screensDidWake` is observed.
