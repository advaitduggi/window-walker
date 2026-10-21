// WindowWalker: a sprite that runs back and forth along the macOS menu bar.
//
// Footprint strategy:
//  - The sprite and its walk are Core Animation animations that run in the
//    system render server, so this process does no per-frame work.
//  - No timers or polling: the layout is re-checked only on space / app /
//    display change notifications (to hide the sprite when the menu bar is
//    hidden, e.g. in a fullscreen app).
//  - GIF frames are decoded once, downscaled to display size.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
