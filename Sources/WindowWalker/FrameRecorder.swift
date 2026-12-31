#if SELFTEST
import AppKit

// The test copy's eyes: renders the overlay window's PRESENTATION layers (what the render server is showing right now, animations included) into
// pictures every few ms, notes the window's frame, flags frames where two sprite-sized pictures overlap (a ghost) and records every stall of the
// main thread. Output: a contact sheet PNG (the frames where anything changed, cropped around the buddy) plus a text report.
// Used as `record <seconds> <png path>` (answers when done). No screen-recording permission is needed: it draws the layer tree itself.
final class FrameRecorder {
    struct Shot { let t: Double; let image: CGImage; let note: String }
    private weak var walker: Walker?
    private var shots: [Shot] = []
    private var report: [String] = []
    private var lastSig = ""
    private var detail: [String] = []
    private var lastWin = NSRect.zero
    private var hitchTimer: DispatchSourceTimer?
    private var lastBeat = 0.0, t0 = 0.0, maxGap = 0.0
    private var hitches: [(Double, Double)] = []
    private var prevBody: (CGRect, Double)?
    private var teleports = 0
    private var ghostFrames = 0, frames = 0, winChanges = 0

    static var live: [FrameRecorder] = []
    init(_ w: Walker) { walker = w }

    func run(seconds: Double, path: String, done: @escaping (String) -> Void) {
        guard let w = walker else { done("RECORD nowalker"); return }
        t0 = CACurrentMediaTime(); lastBeat = t0
        let timer = DispatchSource.makeTimerSource(queue: .main)   // the stall monitor: a 4 ms heartbeat; a late beat = the main thread was busy
        timer.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .microseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime(), gap = now - self.lastBeat
            if gap > 0.024 { self.hitches.append((self.lastBeat - self.t0, gap)) }
            self.maxGap = max(self.maxGap, gap); self.lastBeat = now
            self.sample(w)
        }
        hitchTimer = timer; timer.resume()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.hitchTimer?.cancel(); self.hitchTimer = nil
            let sheet = self.sheet()
            if let sheet, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(d, sheet, nil); CGImageDestinationFinalize(d)
            }
            try? self.detail.joined(separator: "\n").write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            let h = self.hitches.map { String(format: "%.0f+%.0fms", $0.0 * 1000, $0.1 * 1000) }.joined(separator: ",")
            done("RECORD frames=\(self.frames) ghostFrames=\(self.ghostFrames) winChanges=\(self.winChanges) jumps=\(self.teleports) maxStall=\(Int(self.maxGap * 1000))ms hitches=[\(h)] shots=\(self.shots.count) :: \(self.report.filter { $0.contains("JUMP") || $0.contains("GHOST") || $0.contains("window") }.prefix(12).joined(separator: " || "))")
        }
    }

    private struct Item { let layer: CALayer; let rect: CGRect; let corners: [CGPoint]; let img: CGImage?; let opacity: Float }

    private func sample(_ w: Walker) {
        guard w.window.isVisible, let host = w.window.contentView?.layer else { return }
        frames += 1
        let t = CACurrentMediaTime() - t0
        var items: [Item] = []
        func walk(_ l: CALayer, _ parentOpacity: Float) {
            let p = l.presentation() ?? l
            if p.isHidden { return }
            let op = parentOpacity * p.opacity
            if op < 0.01 { return }
            let img = p.contents.flatMap { CFGetTypeID($0 as CFTypeRef) == CGImage.typeID ? ($0 as! CGImage) : nil }
            if img != nil || p.backgroundColor != nil, p.bounds.width > 0, p.bounds.height > 0 {
                let b = p.bounds
                let c = [CGPoint(x: 0, y: 0), CGPoint(x: b.width, y: 0), CGPoint(x: 0, y: b.height), CGPoint(x: b.width, y: b.height)].map { p.convert($0 + b.origin, to: host.presentation() ?? host) }
                let xs = c.map(\.x), ys = c.map(\.y)
                items.append(Item(layer: l, rect: CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!), corners: c, img: img, opacity: op))
            }
            for s in l.sublayers ?? [] { walk(s, op) }
        }
        walk(host, 1)
        // A ghost = two pictures that are both sprite-sized (not bubbles, not feet dots) showing at once on top of each other.
        let big = items.filter { $0.img != nil && $0.rect.width > 24 && $0.rect.height > 24 && $0.layer.name != "spin" && $0.layer !== w.spriteLayer }   // the release's flash copy (`spin`) and the actor's 1x1 placeholder are not ghosts
        var ghost = false
        for i in 0..<big.count { for j in (i + 1)..<big.count {
            let a = big[i].rect, b = big[j].rect, inter = a.intersection(b)
            if !inter.isNull, inter.width * inter.height > 0.15 * min(a.width * a.height, b.width * b.height), big[i].img !== big[j].img || big[i].layer !== big[j].layer { ghost = true }
        } }
        if ghost { ghostFrames += 1 }
        // A teleport: the body picture's box jumps (position or size) between two samples a few ms apart, without the walk's own speed explaining it.
        if let body = items.first(where: { $0.layer === w.bodyLayer }) {
            if let (pr, pt) = prevBody, t - pt < 0.03 {
                let d = hypot(body.rect.midX - pr.midX, body.rect.minY - pr.minY), dsz = abs(body.rect.width - pr.width) + abs(body.rect.height - pr.height)
                if d > 8 || dsz > 8 { teleports += 1; report.append(String(format: "t%.0f JUMP moved %.0f pt, resized %.0f pt (%.0fx%.0f -> %.0fx%.0f)", t * 1000, d, dsz, pr.width, pr.height, body.rect.width, body.rect.height)) }
            }
            prevBody = (body.rect, t)
        }
        let win = w.window.frame
        if win != lastWin { if lastWin != .zero { winChanges += 1; report.append(String(format: "t%.0f window %@ -> %@", t * 1000, NSStringFromRect(lastWin), NSStringFromRect(win))) }; lastWin = win }
        let sig = big.map { "\(Int($0.rect.minX / 2)),\(Int($0.rect.minY)),\(Int($0.rect.width)),\(Int($0.rect.height)),\(ObjectIdentifier($0.layer).hashValue % 997)" }.joined(separator: ";") + "|\(Int(win.height))|\(items.count)"
        guard sig != lastSig || ghost else { return }
        lastSig = sig
        guard shots.count < 600 else { return }
        if ghost { report.append(String(format: "t%.0f GHOST %d pictures overlap: %@", t * 1000, big.count, big.map { String(format: "%.0fx%.0f@%.0f,%.0f o%.2f", $0.rect.width, $0.rect.height, $0.rect.minX, $0.rect.minY, $0.opacity) }.joined(separator: " "))) }
        func nm(_ l: CALayer) -> String { l === walker?.bodyLayer ? "body" : l === walker?.spriteLayer ? "actor" : (l.name ?? "layer") }
        detail.append(String(format: "t%.0f win=%@ ", t * 1000, NSStringFromRect(win)) + items.map { String(format: "%@[%.0fx%.0f @%.0f,%.0f o%.2f img=%@]", nm($0.layer), $0.rect.width, $0.rect.height, $0.rect.minX, $0.rect.minY, $0.opacity, $0.img.map { "\($0.width)x\($0.height)" } ?? "-") }.joined(separator: " "))
        if let img = draw(items, win: win, focus: big.first?.rect ?? CGRect(x: win.width / 2, y: 120, width: 40, height: 40)) {
            shots.append(Shot(t: t, image: img, note: (ghost ? "GHOST " : "") + "win \(Int(win.width))x\(Int(win.height))"))
        }
    }

    /// Draws the window's pictures into a 360 x 140 pt crop around `focus` (2x), on a mid grey so transparent areas read.
    private func draw(_ items: [Item], win: NSRect, focus: CGRect) -> CGImage? {
        let cw: CGFloat = 360, ch: CGFloat = 130, k: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(cw * k), height: Int(ch * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: k, y: k)
        ctx.setFillColor(CGColor(gray: 0.32, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
        // The window's own frame, relative to the crop: a dashed outline shows the window resizing.
        let ox = min(max(focus.midX - cw / 2, 0), max(win.width - cw, 0)), oy = min(max(focus.midY - ch / 2, 0), max(win.height - ch, 0))
        ctx.setStrokeColor(CGColor(red: 1, green: 0.8, blue: 0.1, alpha: 1)); ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: -ox, y: oy, width: win.width, height: win.height))
        for it in items {
            ctx.saveGState(); ctx.setAlpha(CGFloat(it.opacity))
            if let img = it.img {
                let c = it.corners
                let w = CGFloat(img.width), h = CGFloat(img.height)
                let lb = it.layer.presentation()?.bounds ?? it.layer.bounds, sc = max(it.layer.contentsScale, 1)
                let centred = it.layer.contentsGravity == .center
                // Unit axes of the layer in the crop; the picture fills the layer (resize) or keeps its own size in the middle (centre / bottom).
                let ax = CGPoint(x: (c[1].x - c[0].x) / lb.width, y: (c[1].y - c[0].y) / lb.width), ay = CGPoint(x: (c[2].x - c[0].x) / lb.height, y: (c[2].y - c[0].y) / lb.height)
                ctx.concatenate(CGAffineTransform(a: ax.x, b: ax.y, c: ay.x, d: ay.y, tx: c[0].x - ox, ty: c[0].y - oy))
                let dw = centred ? w / sc : lb.width, dh = centred ? h / sc : lb.height
                ctx.draw(img, in: CGRect(x: (lb.width - dw) / 2, y: centred ? (lb.height - dh) / 2 : 0, width: dw, height: dh))
            } else if let bg = it.layer.presentation()?.backgroundColor {
                ctx.setFillColor(bg); ctx.fill(it.rect.offsetBy(dx: -ox, dy: -oy))
            }
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    /// The shots in a grid, 3 per row, each with its time and a note.
    private func sheet() -> CGImage? {
        guard !shots.isEmpty else { return nil }
        let ghosts = shots.filter { $0.note.hasPrefix("GHOST") }
        let gpick = ghosts.isEmpty ? [] : (0..<min(9, ghosts.count)).map { ghosts[$0 * (ghosts.count - 1) / max(min(9, ghosts.count) - 1, 1)] }   // ghost frames first (up to 9, spread)
        let rest = shots.filter { !$0.note.hasPrefix("GHOST") }
        let room = 45 - gpick.count
        let pick = (rest.count > room ? (0..<room).map { rest[$0 * (rest.count - 1) / max(room - 1, 1)] } : rest) + gpick   // an even spread of the rest
        let cols = 3, tw = 720, th = 270, rows = (pick.count + cols - 1) / cols
        guard let ctx = CGContext(data: nil, width: cols * tw, height: rows * th, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: cols * tw, height: rows * th))
        for (i, s) in pick.enumerated() {
            let x = (i % cols) * tw, y = (rows - 1 - i / cols) * th
            ctx.draw(s.image, in: CGRect(x: x, y: y + 20, width: tw - 4, height: th - 24))
            let str = NSAttributedString(string: String(format: "t=%.0f ms  %@", s.t * 1000, s.note), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 13, weight: .medium), .foregroundColor: s.note.hasPrefix("GHOST") ? NSColor.systemRed : NSColor.white])
            let line = CTLineCreateWithAttributedString(str)
            ctx.textPosition = CGPoint(x: x + 6, y: y + 4); CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }
}

private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
#endif
