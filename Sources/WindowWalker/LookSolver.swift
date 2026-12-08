import AppKit

/// What is drawn in one animation, measured over (up to 24 of) its frames. Everything is in fractions of the picture, so it does not depend on
/// the resolution the picture was decoded at: heights as fractions of the canvas height, `bodyX` as a fraction of the canvas width.
struct ArtMetrics {
    var medianHeight: Double      // median over frames of the drawn part's height
    var silhouetteScale: Double   // sqrt(median drawn area) / canvas height: a size that limbs and lunges hardly change
    var groundY: Double           // where the feet touch down, up from the canvas bottom (the lowest-standing frames, not frame 0)
    var bodyX: Double             // the body's centre across the canvas (centroid of the lower 60% of the drawn part), mirrored if drawn mirrored
    var topMax: Double            // the highest drawn row of any frame, up from the canvas bottom (a leap's peak included)
    var topMedian: Double         // the standing head height: median top of the frames that stand on the ground (what must fit the bar; a leap's air frames may rise above it)
    var aspect: Double            // canvas width / canvas height
    var mass: [Double]            // cumulative drawn area by height: mass[i] = share lying below (i + 1) / mass.count of the canvas height

    /// The canvas height fraction below which `m` (0...1) of the drawn area lies.
    func heightForMass(_ m: Double) -> Double {
        guard !mass.isEmpty else { return 0 }
        var prev = 0.0
        for (i, c) in mass.enumerated() where c >= m {
            let lo = Double(i) / Double(mass.count), hi = Double(i + 1) / Double(mass.count)
            return c > prev ? lo + (hi - lo) * (m - prev) / (c - prev) : lo
        }
        return 1
    }
}

/// One shared place for how an animation's size, stand height and sideways place are worked out from what is really drawn: used by
/// "Sync smart settings" and "Copy look to…" so the two agree. Nothing here runs unless one of them is used (no polling).
enum LookSolver {
    /// The menu bar's height in points, from the window bottom to the screen top (what the studio's canvas draws).
    static var barPt: Double { Double((NSScreen.screens.first.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 24) + 2) }

    /// At most this share of the drawn area may end up below the bar's bottom edge when an animation is lowered to fit.
    static let maxSinkMass = 0.15

    // MARK: Measuring

    private static var cache: [String: ArtMetrics] = [:]
    private static let lock = NSLock()

    /// Measures a picture file (all frames, at most 24 evenly spaced, decoded small, about 20 ms per file). Cached by path + modification time + size.
    /// `mirror`: the bar shows it mirrored, so the body's place across the picture is mirrored too. Safe to call off the main thread.
    static func measure(file: String, mirror: Bool) -> ArtMetrics? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: file)
        let stamp = "\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(attrs?[.size] as? Int ?? 0)"
        let key = "\(file)|\(stamp)|\(mirror ? 1 : 0)"
        lock.lock(); let hit = cache[key]; lock.unlock()
        if let hit { return hit }
        guard var m = analyse(file: file, mirror: mirror) else { return nil }
        // The generator's own markers (where SpriteCollab says the buddy stands) beat anything read from pixels.
        if let e = PackMeta.entry(forFile: file) {
            if let g = e.groundY { m.groundY = min(max(g / e.canvasH, 0), 1) }
            if let b = e.bodyX { let f = min(max(b / e.canvasW, 0), 1); m.bodyX = mirror ? 1 - f : f }
        }
        lock.lock(); if cache.count > 4000 { cache.removeAll() }; cache[key] = m; lock.unlock()
        return m
    }

    private struct FrameStat { var top: Int, bottom: Int, count: Int, rows: [Int], cx: Double?, w: Int, h: Int }

    private static func analyse(file: String, mirror: Bool) -> ArtMetrics? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 0 else { return nil }
        let take = min(n, 24)
        let started = CACurrentMediaTime()
        var stats: [FrameStat] = []
        for j in 0..<take {
            if j >= 3, CACurrentMediaTime() - started > 0.02 { break }   // the time budget: what has been seen so far is enough
            let i = take == n ? j : Int((Double(j) * Double(n - 1) / Double(take - 1)).rounded())
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary),
                  let s = stat(img) else { continue }
            stats.append(s)
        }
        guard !stats.isEmpty else { return nil }
        func median(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
        let H = Double(stats[0].h), W = Double(stats[0].w)
        let heights = stats.map { Double($0.bottom - $0.top + 1) / Double($0.h) }
        let areas = stats.map { sqrt(Double($0.count)) / Double($0.h) }
        let bottoms = stats.map { Double($0.h - 1 - $0.bottom) / Double($0.h) }   // the gap under the drawn part, up from the canvas bottom
        let lowest = bottoms.min() ?? 0
        let ground = median(bottoms.filter { $0 <= lowest + 0.1 * median(heights) })   // the frames that stand lowest
        var bx = median(stats.compactMap { $0.cx })
        if mirror { bx = 1 - bx }
        let tops = stats.map { Double($0.h - $0.top) / Double($0.h) }
        let top = tops.max() ?? 0
        let grounded = stats.indices.filter { bottoms[$0] <= lowest + 0.1 * median(heights) }.map { tops[$0] }
        let buckets = 64
        var mass = [Double](repeating: 0, count: buckets)
        for s in stats where s.count > 0 {
            for (r, c) in s.rows.enumerated() where c > 0 {
                let hf = (Double(s.h - 1 - r) + 0.5) / Double(s.h)
                mass[min(buckets - 1, Int(hf * Double(buckets)))] += Double(c) / Double(s.count) / Double(stats.count)
            }
        }
        var run = 0.0
        for i in 0..<buckets { run += mass[i]; mass[i] = run }
        return ArtMetrics(medianHeight: median(heights), silhouetteScale: median(areas), groundY: ground, bodyX: bx, topMax: top, topMedian: median(grounded.isEmpty ? tops : grounded), aspect: W / max(H, 1), mass: mass)
    }

    private static func stat(_ img: CGImage) -> FrameStat? {
        let w = img.width, h = img.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let px = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var rows = [Int](repeating: 0, count: h)
        var top = -1, bottom = -1, count = 0
        for y in 0..<h {   // memory row 0 is the picture's top row
            var c = 0
            for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { c += 1 }
            rows[y] = c; count += c
            if c > 0 { if top < 0 { top = y }; bottom = y }
        }
        guard top >= 0 else { return nil }
        let from = bottom - Int(0.6 * Double(bottom - top + 1)) + 1   // the lower 60% of the drawn part
        var sx = 0.0, sc = 0
        for y in max(from, top)...bottom { for x in 0..<w where px[(y * w + x) * 4 + 3] > 8 { sx += Double(x) + 0.5; sc += 1 } }
        return FrameStat(top: top, bottom: bottom, count: count, rows: rows, cx: sc > 0 ? sx / Double(sc) / Double(w) : nil, w: w, h: h)
    }

    // MARK: Solving

    struct Resolved { var size: Double, offset: Double, shift: Double, shrunk: Bool, lowered: Bool }

    /// Makes an animation fit the menu bar: if its usual head height would leave the bar (`barPt`, or the ceiling the walk itself already reaches), it is lowered first (at most until `maxSinkMass` of its
    /// drawn area is under the bar's bottom edge), then, if still too tall, shrunk with its feet kept where they are (never below the smallest size).
    static func barFit(size: Double, offset: Double, art m: ArtMetrics, barPt: Double) -> (size: Double, offset: Double, shrunk: Bool, lowered: Bool) {
        var size = min(max(size, sizeRange.lowerBound), sizeRange.upperBound)
        var offset = min(max(offset, offsetRange.lowerBound), offsetRange.upperBound)
        func top(_ s: Double, _ o: Double) -> Double { o + m.topMedian * s }   // the usual head height: a leap's peak may rise above the bar for a moment
        guard top(size, offset) > barPt + 0.01 else { return (size, offset, false, false) }
        var lowered = false, shrunk = false
        let size0 = size
        let minOffset = max(offsetRange.lowerBound, -m.heightForMass(maxSinkMass) * size)
        if offset > minOffset {
            let drop = min(top(size, offset) - barPt, offset - minOffset)
            if drop > 0.01 { offset -= drop; lowered = drop > 0.5 }
        }
        if top(size, offset) > barPt + 0.01 {
            let feet = offset + m.groundY * size, span = m.topMedian - m.groundY
            if span > 0.01 {
                let s = min(max((barPt - feet) / span, sizeRange.lowerBound), size)
                if s < size - 0.01 {
                    offset = min(max(feet - m.groundY * s, offsetRange.lowerBound), offsetRange.upperBound)
                    size = s; shrunk = size0 - s > 0.5
                }
            }
        }
        return (size, offset, shrunk, lowered)
    }

    /// An animation `v` lined up against the walk `walk` (whose size, stand height and sideways place are given): the same drawn size, the feet on
    /// the walk's ground line, the body centre where the walk's is, then fitted to the bar. No rounding here: the caller rounds once, at the end.
    static func resolve(walk: ArtMetrics, walkSize: Double, walkOffset: Double, walkShift: Double, art v: ArtMetrics, barPt: Double) -> Resolved {
        let drawn = walkSize * walk.silhouetteScale                       // points
        let want = min(max(drawn / max(v.silhouetteScale, 0.001), sizeRange.lowerBound), sizeRange.upperBound)
        let feet = walkOffset + walk.groundY * walkSize
        let ceiling = max(barPt, walkOffset + walk.topMedian * walkSize)   // an animation may rise as high as the walk does: never stricter than the reference
        let fit = barFit(size: want, offset: feet - v.groundY * want, art: v, barPt: ceiling)
        let centre = (walk.bodyX - 0.5 + walkShift) * walkSize * walk.aspect   // the walk's body centre, points from the middle
        let shift = min(max(centre / max(fit.size * v.aspect, 1) - (v.bodyX - 0.5), -0.6), 0.6)
        return Resolved(size: fit.size, offset: fit.offset, shift: shift, shrunk: fit.shrunk, lowered: fit.lowered)
    }
}
