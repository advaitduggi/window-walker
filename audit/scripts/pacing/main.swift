// Frame-pacing probe. Uses the app's REAL loadSprite() and frameAnimation(for:) (Sprite.swift) on a layer in a tiny, near-invisible
// window, then samples layer.presentation().contents every ~1 ms and records when the displayed frame changes.
// usage: pacing <gif> <seconds>
import AppKit
let a = CommandLine.arguments
guard a.count >= 3, let secs = Double(a[2]), let sp = loadSprite(path: a[1], scale: 2, height: 48), let anim = frameAnimation(for: sp) else { print("load failed"); exit(1) }
// analytic check of the keyframe table itself
var cum = 0.0, maxErr = 0.0
for (i, d) in sp.delays.enumerated() { let k = (anim.keyTimes![i] as! NSNumber).doubleValue * anim.duration; maxErr = max(maxErr, abs(k - cum)); cum += d }
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: .borderless, backing: .buffered, defer: false)
win.isOpaque = false; win.backgroundColor = .clear; win.ignoresMouseEvents = true; win.alphaValue = 0.02; win.level = .normal
let v = NSView(); v.wantsLayer = true; win.contentView = v
let l = CALayer(); l.bounds = CGRect(origin: .zero, size: sp.size); l.position = CGPoint(x: 30, y: 30); l.contents = sp.frames[0]
v.layer!.addSublayer(l); win.orderFrontRegardless(); l.add(anim, forKey: "frames")
var last: AnyObject? = nil, lastT = 0.0, times: [Double] = [], idx: [Int] = []
let t0 = CACurrentMediaTime()
while CACurrentMediaTime() - t0 < secs {
    if let c = l.presentation()?.contents as AnyObject? {
        if last == nil || c !== last! { let t = CACurrentMediaTime(); if last != nil { times.append((t - lastT) * 1000) }; lastT = t; last = c }
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.001))
}
func pct(_ a: [Double], _ p: Double) -> Double { a.isEmpty ? 0 : a.sorted()[min(a.count - 1, Int(Double(a.count) * p))] }
let declared = sp.delays.map { $0 * 1000 }
let dm = declared.reduce(0, +) / Double(declared.count)
let mean = times.reduce(0, +) / Double(max(times.count, 1))
let sd = sqrt(times.map { pow($0 - mean, 2) }.reduce(0, +) / Double(max(times.count, 1)))
let err = times.enumerated().map { abs($0.element - declared[($0.offset + 1) % declared.count]) }   // each change should match the declared delay of the frame just left
print(String(format: "%@ | frames=%d declared mean=%.1fms (min %.0f max %.0f) | observed n=%d mean=%.1fms p95=%.1f p99=%.1f sd=%.2f | |obs-declared| mean=%.1fms p95=%.1fms | keytable maxErr=%.2e s",
    (a[1] as NSString).lastPathComponent, sp.frames.count, dm, declared.min()!, declared.max()!, times.count, mean, pct(times, 0.95), pct(times, 0.99), sd,
    err.reduce(0, +) / Double(max(err.count, 1)), pct(err, 0.95), maxErr))
