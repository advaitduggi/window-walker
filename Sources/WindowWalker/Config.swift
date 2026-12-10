import AppKit

// Tunables and shared state.
var spriteHeight: CGFloat = 48     // points; adjustable from the menu
var spriteOffset: CGFloat = 0     // points up (+) / down (-) from resting on the bar; adjustable from the menu
let offsetRange: ClosedRange<Double> = -24...24
/// Stand height of a non-walk animation (per-variation looks only). Wider downwards than `offsetRange` because an animation whose first picture
/// is drawn high above its canvas bottom needs the canvas lowered further to put its feet on the walk's line; the part below the feet is transparent.
/// `Walker.envelope` follows this lower bound so nothing is clipped.
let variantOffsetRange: ClosedRange<Double> = -120...24
var animationRate: Double = 1       // GIF playback multiplier; adjustable from the menu
let animationRange: ClosedRange<Double> = 0.25...3
let sizeRange: ClosedRange<Double> = 16...160
let speedRange: ClosedRange<Double> = 5...120   // points per second
#if FITCHECK
let spritesDir = ProcessInfo.processInfo.environment["WW_FIT_ROOT"] ?? (NSHomeDirectory() + "/.window-walker/sprites")   // the audit's --root
#else
let spritesDir = NSHomeDirectory() + "/.window-walker/sprites"
#endif
let napTimeRange: ClosedRange<Double> = 0...23.5   // bedtime / wake time, in hours (half-hour steps); adjustable from the menu
let napDipRange: ClosedRange<Double> = 0...12   // points the sprite sinks while asleep; adjustable from the menu
let bubbleOffsetRange: ClosedRange<Double> = -24...24   // points the speech bubbles are nudged up / down from their default spot
let bubbleScaleRange: ClosedRange<Double> = 0.6...2.5   // speech bubble size
let bubbleXRange: ClosedRange<Double> = -80...80   // ... and left / right (wider: a bubble can sit well beside the buddy)

/// Sprite image types: animated GIF, APNG (a .png with several frames) and animated WebP. ImageIO decodes all three.
let spriteExtensions: Set<String> = ["gif", "png", "apng", "webp"]
func isSpriteFile(_ url: URL) -> Bool { spriteExtensions.contains(url.pathExtension.lowercased()) }

let defaultSpeed = 20.0     // points per second
let defaultSize = 48.0      // points tall
/// The menu sections, folded away until someone opens them (so the menu starts calm).
let notchShiftRange: ClosedRange<Double> = -60...60   // points the portals are nudged sideways
let notchPadRange: ClosedRange<Double> = -40...60     // points added to each side of the notch
let focusRange: ClosedRange<Double> = 5...90          // minutes
let breakRange: ClosedRange<Double> = 0...30          // minutes
let calendarLeadRange: ClosedRange<Double> = 1...15   // minutes

/// A stored number brought into its range. A missing, wrongly typed, NaN or infinite value gives `fallback`, so a corrupted
/// preference can never reach the code that uses it.
func stored(_ v: Any?, _ r: ClosedRange<Double>, _ fallback: Double) -> Double {
    guard let d = (v as? Double) ?? (v as? Int).map(Double.init), d.isFinite else { return fallback }
    return min(max(d, r.lowerBound), r.upperBound)
}
