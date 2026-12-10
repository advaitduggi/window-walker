import AppKit

/// One horizontal working width per sprite. A layer only draws inside its bounds, so a lunge, a swing or a picture that was shifted or scaled up in the studio
/// is cut flat at the side of its own canvas. Every picture of every animation (all directions, mirrors, shiny art, with the saved frame edits and shifts) is
/// measured once in the background; the widest reach to the left and to the right is kept, and the layer is made `2 * max(left, right) + 4` points wide for ALL of
/// the sprite's animations, on the bar and in the studio. Heights, sizes and fit are never touched. Stored per sprite in `spriteCanvasWidth`
/// (`[path: [maxLeft, maxRight, width]]`), recomputed whenever something that shapes the pictures changed (`spriteCanvasSig`), one coalesced background job per sprite.
struct CanvasReach {
    var maxLeft = 0.0, maxRight = 0.0
    var leftBy = "", rightBy = ""           // which animation (and picture) set each side
    var widest = 0.0                        // the widest natural canvas of any animation (the width never goes below it)
    var perKey: [String: (left: Double, right: Double)] = [:]
    var capped = false
    var cutInSource = 0, pictures = 0      // pictures already touching their own canvas edge in the source art, and how many were looked at
    var width: Double
}

enum CanvasWidthWork {
    static let queue = DispatchQueue(label: "windowwalker.canvaswidth", qos: .utility)
    static let lock = NSLock()
    static var pending: [String: DispatchWorkItem] = [:]
    static let margin = 2.0   // points of safety on each side
    static let hardCap = 480.0

    /// How many pictures have an opaque pixel in their first or last column: art that was already cut by its own canvas.
    static func touchingEdge(_ sp: Sprite) -> Int {
        var n = 0
        for f in sp.frames {
            let w = f.width, h = f.height
            guard w > 1, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { continue }
            ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            if (0..<h).contains(where: { p[$0 * w * 4 + 3] > 8 || p[($0 * w + w - 1) * 4 + 3] > 8 }) { n += 1 }
        }
        return n
    }

    /// The leftmost and rightmost opaque column of the tallest-reaching pictures, in points from the layer's centre.
    static func reach(of sp: Sprite) -> (left: Double, right: Double, leftPic: Int, rightPic: Int) {
        var l = 0.0, r = 0.0, lp = 0, rp = 0
        let px = Double(sp.pixelScale)
        for (i, f) in sp.frames.enumerated() {
            let w = f.width, h = f.height
            guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = ctx.data else { continue }
            ctx.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            var minX = w, maxX = -1
            for y in 0..<h {
                let row = y * w * 4
                var x = 0
                while x < minX, p[row + x * 4 + 3] <= 8 { x += 1 }
                if x < minX { minX = x }
                var e = w - 1
                while e > maxX, p[row + e * 4 + 3] <= 8 { e -= 1 }
                if e > maxX { maxX = e }
            }
            guard maxX >= minX else { continue }
            let c = Double(w) / 2
            let left = (c - Double(minX)) / px, right = (Double(maxX + 1) - c) / px
            if left > l { l = left; lp = i + 1 }
            if right > r { r = right; rp = i + 1 }
        }
        return (l, r, lp, rp)
    }
}

extension AppDelegate {
    /// The stored working width of a sprite (nil = not worked out yet).
    func canvasWidth(for path: String?) -> (left: Double, right: Double, width: CGFloat)? {
        guard let path, let all = defaults.dictionary(forKey: "spriteCanvasWidth") as? [String: [Double]], let v = all[path], v.count >= 3, v[2].isFinite, v[2] > 0 else { return nil }
        return (v[0], v[1], CGFloat(v[2]))
    }
    func setCanvasWidth(path: String, left: Double, right: Double, width: Double, sig: String) {
        var all = defaults.dictionary(forKey: "spriteCanvasWidth") as? [String: [Double]] ?? [:]
        all[path] = [left, right, width]; defaults.set(all, forKey: "spriteCanvasWidth")
        var sigs = defaults.dictionary(forKey: "spriteCanvasSig") as? [String: String] ?? [:]
        sigs[path] = sig; defaults.set(sigs, forKey: "spriteCanvasSig")
    }

    /// Everything that shapes this sprite's pictures: the saved looks, frame edits, direction, shiny state and the files themselves.
    func canvasSignature(_ path: String) -> String {
        var parts: [String] = ["v1"]
        for k in ["variantLooks", "frameEdits", "walkFaces", "shiny"] {
            if let v = defaults.dictionary(forKey: k)?[path] { parts.append("\(k)=\(v)") }
        }
        parts.append("shiny=\(Shiny.dirs.contains((path as NSString).deletingLastPathComponent))")
        let dir = (path as NSString).deletingLastPathComponent
        let fm = FileManager.default
        for sub in ["", "anims", "angles"] {
            let d = sub.isEmpty ? dir : dir + "/" + sub
            for f in ((try? fm.contentsOfDirectory(atPath: d)) ?? []).sorted() where f.hasSuffix(".gif") || f.hasSuffix(".png") || f.hasSuffix(".webp") {
                let a = try? fm.attributesOfItem(atPath: d + "/" + f)
                parts.append("\(sub)/\(f):\((a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0):\((a?[.size] as? NSNumber)?.intValue ?? 0)")
            }
        }
        return String(parts.joined(separator: "|").hashValue)
    }

    /// Queues the width job for a sprite (one per sprite, coalesced: a burst of edits runs it once, after the last). Does nothing when nothing that shapes
    /// the pictures has changed since the stored width was computed. Never touches sizes or looks.
    func scheduleCanvasWidth(_ path: String?) {
        guard let path, !packVariants(of: path).isEmpty else { return }
        let lock = CanvasWidthWork.lock
        lock.lock(); CanvasWidthWork.pending[path]?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let sig = DispatchQueue.main.sync { () -> String? in
                let s = self.canvasSignature(path)
                return (self.canvasWidth(for: path) != nil && (self.defaults.dictionary(forKey: "spriteCanvasSig") as? [String: String])?[path] == s) ? nil : s
            }
            guard let sig else { return }
            let r = self.computeCanvasWidth(path)
            DispatchQueue.main.async {
                guard self.canvasSignature(path) == sig else { return self.scheduleCanvasWidth(path) }   // edited meanwhile: go again
                self.setCanvasWidth(path: path, left: r.maxLeft, right: r.maxRight, width: r.width, sig: sig)
                if path == self.spritePath { self.walker.canvasWidthChanged(CGFloat(r.width)) }
            }
        }
        CanvasWidthWork.pending[path] = item
        lock.unlock()
        CanvasWidthWork.queue.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    /// The animation's size in points as the bar draws it (a buddy that is not on the bar falls back to its own saved size, never the live one).
    private func canvasLookSize(_ path: String, _ key: String) -> CGFloat {
        if let d = variantLooks(for: path)[key], d.count >= 2 { return CGFloat(d[0]) }
        if path == spritePath { return spriteHeight }
        return CGFloat(storedSettings(for: path)?.size ?? Double(defaultSize))
    }

    /// Measures every picture of the sprite (blocking; call off the main thread).
    func computeCanvasWidth(_ path: String) -> CanvasReach {
        var out = CanvasReach(width: 0)
        let scale = self.scale
        let variants = packVariants(of: path), extras = packExtras(for: path)
        let walkSize = canvasLookSize(path, "walk")
        let natural = walkSize * CGFloat(LookSolver.measure(file: walkArt(path), mirror: false)?.aspect ?? 0.8)
        let cap = min(max(Double(natural) * 3, 120), CanvasWidthWork.hardCap)
        let probe = CGFloat(CanvasWidthWork.hardCap)
        var files: [(key: String, label: String, file: String, edited: Bool)] = []
        for (st, f) in variants {
            let k = st.rawValue
            files.append((k, k, st == .walk ? walkArt(path) : variantArt(path, k, f, fallback: st == .idle ? idleArt(f) : f).file, true))
            let dir = URL(fileURLWithPath: f).deletingLastPathComponent().appendingPathComponent("angles")
            for r in 0...7 { let a = dir.appendingPathComponent("\(k)-\(r).gif").path; if FileManager.default.fileExists(atPath: a) { files.append((k, "\(k)@\(r)", a, false)) } }
        }
        for (n, f) in extras { files.append(("x:" + n, "x:" + n, f, true)) }
        for it in files {
            autoreleasepool {
                let size = canvasLookSize(path, it.key)
                guard var sp = SpriteCache.shared.sprite(path: it.file, scale: scale, height: size) else { return }
                out.widest = max(out.widest, Double(sp.size.width))
                out.cutInSource += CanvasWidthWork.touchingEdge(sp); out.pictures += sp.frames.count
                // The chosen file is measured as the bar plays it (edits, mirror, shift baked on a wide canvas); the other directions as drawn.
                if it.edited { guard let w = withSpeed(sp, path, it.key, file: it.file, padTo: probe) else { return }; sp = w } else { sp = sp.widened(to: probe) }
                let r = CanvasWidthWork.reach(of: sp)
                out.perKey[it.label] = (r.left, r.right)
                if r.left > out.maxLeft { out.maxLeft = r.left; out.leftBy = "\(it.label) picture \(r.leftPic)" }
                if r.right > out.maxRight { out.maxRight = r.right; out.rightBy = "\(it.label) picture \(r.rightPic)" }
            }
        }
        // Mirrored versions count on both sides, and the canvas is symmetric about the buddy's x: both sides get the larger reach.
        var w = 2 * max(out.maxLeft, out.maxRight) + 2 * CanvasWidthWork.margin
        w = max(w, out.widest, Double(natural))
        if w > cap { w = cap; out.capped = true }
        out.width = w.rounded(.up)
        return out
    }
}
