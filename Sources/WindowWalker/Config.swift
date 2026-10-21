import AppKit

// Tunables and shared state.
var spriteHeight: CGFloat = 48     // points; adjustable from the menu
let sizeRange: ClosedRange<Double> = 16...160
let speedRange: ClosedRange<Double> = 5...120   // points per second
let spritesDir = NSHomeDirectory() + "/.window-walker/sprites"
let notchPaddingRange: ClosedRange<Double> = 0...120   // points per side
