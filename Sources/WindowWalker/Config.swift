import AppKit

// Tunables and shared state.
var spriteHeight: CGFloat = 48     // points; adjustable from the menu
var spriteOffset: CGFloat = 0     // points up (+) / down (-) from resting on the bar; adjustable from the menu
let offsetRange: ClosedRange<Double> = -24...24
var animationRate: Double = 1       // GIF playback multiplier; adjustable from the menu
let animationRange: ClosedRange<Double> = 0.25...3
let sizeRange: ClosedRange<Double> = 16...160
let speedRange: ClosedRange<Double> = 5...120   // points per second
let spritesDir = NSHomeDirectory() + "/.window-walker/sprites"
let napTimeRange: ClosedRange<Double> = 0...23.5   // bedtime / wake time, in hours (half-hour steps); adjustable from the menu
let napDipRange: ClosedRange<Double> = 0...12   // points the sprite sinks while asleep; adjustable from the menu
let bubbleOffsetRange: ClosedRange<Double> = -24...24   // points the speech bubbles are nudged from their default spot
