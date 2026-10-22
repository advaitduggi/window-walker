import AppKit

// Tunables and shared state.
var spriteHeight: CGFloat = 48     // points; adjustable from the menu
var spriteOffset: CGFloat = 0     // points up (+) / down (-) from resting on the bar; adjustable from the menu
let offsetRange: ClosedRange<Double> = -24...24
let sizeRange: ClosedRange<Double> = 16...160
let speedRange: ClosedRange<Double> = 5...120   // points per second
let spritesDir = NSHomeDirectory() + "/.window-walker/sprites"
