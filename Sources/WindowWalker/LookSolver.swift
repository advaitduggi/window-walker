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
    var frameCount = 1            // pictures in the file (a walk's `enter` number must be below it to be used)
    // What is drawn in ONE reference picture (the median of it and its two neighbours, so a single odd picture does not decide). This is what the
    // user sees when two animations are laid over each other, and the moment the bar switches from one to the other.
    var firstBodyX = 0.5          // body centre across the canvas in that picture (mirrored if drawn mirrored)
    var firstGroundY = 0.0        // the bottom row of its drawn part, up from the canvas bottom
    var firstTop = 0.0            // the top row of its drawn part, up from the canvas bottom
    var firstArea = 0.0           // sqrt(drawn area) / canvas height in that picture: the scale measure when no metadata gives the exact one
    var hasBody = true            // false when no picture gave a body centre (the markers then stand in)
    var mass: [Double]            // cumulative drawn area by height: mass[i] = share lying below (i + 1) / mass.count of the canvas height
    var massAboveFeet: [Double] = []   // the same for the REFERENCE picture, measured up from its own feet (64 buckets of canvas height): the share of the figure lying within h of its feet

    /// The share of the reference picture's drawn area within `h` (a fraction of the canvas height) above its feet.
    func shareAboveFeet(_ h: Double) -> Double {
        guard !massAboveFeet.isEmpty else { let span = max(firstTop - firstGroundY, 0.01); return min(max(h / span, 0), 1) }
        let n = Double(massAboveFeet.count), x = h * n
        if x <= 0 { return 0 }
        if x >= n { return massAboveFeet.last ?? 1 }
        let i = Int(x), lo = i == 0 ? 0 : massAboveFeet[i - 1]
        return lo + (massAboveFeet[i] - lo) * (x - Double(i))
    }
    /// The height above the feet (fraction of the canvas) that holds `m` of the reference picture's drawn area.
    func heightAboveFeet(forShare m: Double) -> Double {
        guard !massAboveFeet.isEmpty else { return max(firstTop - firstGroundY, 0.01) * m }
        var prev = 0.0
        for (i, c) in massAboveFeet.enumerated() {
            if c >= m {
                let lo = Double(i) / Double(massAboveFeet.count), hi = Double(i + 1) / Double(massAboveFeet.count)
                return c > prev ? lo + (hi - lo) * (m - prev) / (c - prev) : lo
            }
            prev = c
        }
        return max(firstTop - firstGroundY, 0.01)
    }

    /// The canvas height fraction below which `m` (0...1) of the drawn area lies.
    func heightForMass(_ m: Double) -> Double {
        guard !mass.isEmpty else { return 0 }
        let prev = 0.0   // (kept as the original behaviour: the interpolation starts from zero)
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

    // MARK: Measuring

    private static var cache: [String: ArtMetrics] = [:]
    private static let lock = NSLock()

    /// Measures a picture file (all frames, at most 24 evenly spaced, decoded small, about 20 ms per file). Cached by path + modification time + size.
    /// `mirror`: the bar shows it mirrored, so the body's place across the picture is mirrored too. `frame`: the picture the `first*` values are read
    /// from (its number in the file; the first by default). Safe to call off the main thread.
    ///
    /// Everything is read from the drawn pixels. The generator's ground / body markers (`PackMeta`, SpriteCollab's Shadow sheet) are the game's ground
    /// point, not where the body is drawn: artists place the body differently against it per animation and direction (Weedle, 104 px canvas: the
    /// marker is 3.2 px left of the drawn centre in walk.gif, 9.6 px left in angles/walk-7.gif, 15.2 px right in angles/work-7.gif), so lining the
    /// markers up left the drawn bodies apart. They are only a fallback when no pixel gives a centre.
    static func measure(file: String, mirror: Bool, frame: Int = 0) -> ArtMetrics? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: file)
        let stamp = "\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(attrs?[.size] as? Int ?? 0)"
        let key = "\(file)|\(stamp)|\(mirror ? 1 : 0)"
        lock.lock(); let hit = cache[key]; lock.unlock()
        var m: ArtMetrics
        if let hit { m = hit } else {
            guard let a = analyse(file: file, mirror: mirror) else { return nil }
            m = a
            if let e = PackMeta.entry(forFile: file), !m.hasBody {
                if let b = e.bodyX { let f = min(max(b / e.canvasW, 0), 1); m.bodyX = mirror ? 1 - f : f }
                if let g = e.groundY { m.groundY = min(max(g / e.canvasH, 0), 1) }
            }
            lock.lock(); if cache.count > 4000 { cache.removeAll() }; cache[key] = m; lock.unlock()
        }
        let f = m.frameCount > 0 ? ((frame % m.frameCount) + m.frameCount) % m.frameCount : 0
        let rkey = key + "|f\(f)"
        lock.lock(); let rhit = refCache[rkey]; lock.unlock()
        if let r = rhit { m.firstBodyX = r.0; m.firstGroundY = r.1; m.firstTop = r.2; m.firstArea = r.3; m.massAboveFeet = r.4; return m }
        if let r = reference(file: file, mirror: mirror, frame: f, count: m.frameCount) {
            m.firstBodyX = r.0; m.firstGroundY = r.1; m.firstTop = r.2; m.firstArea = r.3; m.massAboveFeet = r.4
            lock.lock(); if refCache.count > 8000 { refCache.removeAll() }; refCache[rkey] = r; lock.unlock()
        } else { m.firstBodyX = m.bodyX; m.firstGroundY = m.groundY; m.firstTop = m.topMedian; m.firstArea = m.silhouetteScale }
        return m
    }

    private static var refCache: [String: (Double, Double, Double, Double, [Double])] = [:]

    /// Body centre, feet and head of one picture, stabilised: the median of that picture and the ones either side (wrapping round the loop).
    /// Read from a larger decode than the bulk measure (a 1-pixel step of the feet is then about 0.4% of the canvas, not 1%).
    private static func reference(file: String, mirror: Bool, frame: Int, count n: Int) -> (Double, Double, Double, Double, [Double])? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), n > 0 else { return nil }
        var xs: [Double] = [], gs: [Double] = [], ts: [Double] = [], ar: [Double] = []
        let buckets = 64
        var hist = [Double](repeating: 0, count: buckets), seen = 0.0
        for d in (n > 1 ? [-1, 0, 1] : [0]) {
            let i = ((frame + d) % n + n) % n
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary),
                  let s = stat(img), let cx = s.cx else { continue }
            xs.append(mirror ? 1 - cx : cx)
            gs.append(Double(s.h - 1 - s.bottom) / Double(s.h))
            ts.append(Double(s.h - s.top) / Double(s.h))
            ar.append(Double(s.count).squareRoot() / Double(s.h))
            for (r, c) in s.rows.enumerated() where c > 0 && r <= s.bottom {   // drawn area by height above this picture's own feet
                let hf = (Double(s.bottom - r) + 0.5) / Double(s.h)
                hist[min(buckets - 1, Int(hf * Double(buckets)))] += Double(c) / Double(s.count)
            }
            seen += 1
        }
        func median(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count / 2] }
        var run = 0.0
        for i in 0..<buckets { run += hist[i] / max(seen, 1); hist[i] = run }
        return xs.isEmpty ? nil : (median(xs), median(gs), median(ts), median(ar), hist)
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
        let centres = stats.compactMap { $0.cx }
        var bx = centres.isEmpty ? 0.5 : median(centres)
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
        return ArtMetrics(medianHeight: median(heights), silhouetteScale: median(areas), groundY: ground, bodyX: bx, topMax: top, topMedian: median(grounded.isEmpty ? tops : grounded), aspect: W / max(H, 1), frameCount: n, hasBody: !centres.isEmpty, mass: mass)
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

    struct Resolved { var size: Double, offset: Double, shift: Double, clamped: Bool, lowClamped: Bool, via: String, pixelSize: Double }

    /// Shrinks an animation so its standing head fits the bar, feet kept, never lowered, never below the smallest size. Used ONLY by "Copy look to…"
    /// (which has its own rules); Sync does not fit variations to the bar (see `resolve`).
    static func barFit(size: Double, offset: Double, art m: ArtMetrics, barPt: Double) -> (size: Double, offset: Double, shrunk: Bool, lowered: Bool) {
        var size = min(max(size, sizeRange.lowerBound), sizeRange.upperBound)
        let offset = min(max(offset, variantOffsetRange.lowerBound), variantOffsetRange.upperBound)
        guard offset + m.topMedian * size > barPt + 0.01 else { return (size, offset, false, false) }
        let feet = offset + m.groundY * size, span = m.topMedian - m.groundY
        guard span > 0.01 else { return (size, offset, false, false) }
        let s = min(max((barPt - feet) / span, sizeRange.lowerBound), size)
        guard s < size - 0.01 else { return (size, offset, false, false) }
        let o = min(max(feet - m.groundY * s, variantOffsetRange.lowerBound), variantOffsetRange.upperBound)
        let shrunk = size - s > 0.5
        size = s
        return (size, o, shrunk, false)
    }

    /// One picture the fit must respect: the walk's picture at a hand-over, or an animation's first picture. Heights are fractions of the picture's own
    /// canvas; `r` is its size relative to the walk's (1 for the walk), `anchorFeet` the feet height of the walk picture it is lined up with.
    struct FitPic { var r: Double; var anchorFeet: Double; var head: Double; var art: ArtMetrics; var name = "walk" }
    struct FitResult { var size: Double, offset: Double, binding: String, top: Double, overlap: Double, topName = "", ovName = "" }

    /// THE walk size and stand height of a buddy nobody sized: the LARGEST size such that, for every picture (the walk's and each animation's first),
    /// the head is at or below the bar's top and at most `maxOverlap` of the drawn area lies below the stand line (the bar's lower edge). Every
    /// animation is the walk times a fixed ratio with its feet on the walk's feet line, so one number decides it. For a size `S` the walk's stand
    /// height must lie in [lo, hi]: `hi` from the heads (`offset + (anchorFeet + r * head) * S <= barPt`), `lo` from the overlap (the feet may sink by
    /// `r * hm * S`, where `hm` holds `maxOverlap` of the figure's area), both clamped to `offsetRange`. Feasibility only gets harder as `S` grows, so
    /// the largest feasible `S` is found by bisection; the feet go on the stand line when the bar allows (never raised), lower only as far as the heads need.
    /// Rounded once at the end (size down to 0.1, height to 0.1), and re-checked.
    static let topMargin = 1.5   // points the head stays under the bar's top edge
    static func fitSize(pics: [FitPic], ground: Double, barPt: Double, maxOverlap: Double) -> FitResult {
        func bounds(_ S: Double) -> (lo: Double, hi: Double, topLimited: Bool, overlapLimited: Bool) {
            var hi = offsetRange.upperBound, lo = offsetRange.lowerBound, topL = false, ovL = false
            for p in pics {
                let t = barPt - topMargin - (p.anchorFeet + p.r * p.head) * S
                if t < hi { hi = t; topL = true }
                let hm = p.art.heightAboveFeet(forShare: maxOverlap)
                let o = -(p.r * hm + p.anchorFeet) * S
                if o > lo { lo = o; ovL = true }
            }
            return (lo, hi, topL, ovL)
        }
        func ok(_ S: Double) -> Bool { let b = bounds(S); return b.lo <= b.hi + 1e-9 }
        let lowS = sizeRange.lowerBound, highS = sizeRange.upperBound
        var S = highS, binding = "range"
        if !ok(highS) {
            if !ok(lowS) { S = lowS }
            else {
                var a = lowS, z = highS
                for _ in 0..<40 { let mid = (a + z) / 2; if ok(mid) { a = mid } else { z = mid } }
                S = a
                let b = bounds(z)
                binding = b.topLimited && b.overlapLimited ? "top+overlap" : b.topLimited ? "top" : b.overlapLimited ? "overlap" : "range"
            }
        }
        // Round once, then verify; a size that no longer fits (the window is under 0.1 pt) steps down.
        var size = (S * 10).rounded(.down) / 10
        var offset = 0.0
        for _ in 0..<400 {
            size = max(size, lowS)
            let b = bounds(size)
            let hiR = (b.hi * 10).rounded(.down) / 10, loR = (b.lo * 10).rounded(.up) / 10
            let want = min(max(-ground * size, loR), max(hiR, loR))
            offset = hiR >= loR ? min(max((want * 10).rounded() / 10, loR), hiR) : (b.hi * 10).rounded(.down) / 10
            if hiR >= loR || size <= lowS { break }
            size -= 0.1
        }
        // What the result looks like, for the readout and the self-test.
        var topWorst = -Double.infinity, ovWorst = 0.0, tn = "", on = ""
        for p in pics {
            let feet = offset + p.anchorFeet * size
            let t = feet + p.r * p.head * size - barPt
            if t > topWorst { topWorst = t; tn = p.name }   // `t` is against the real bar top (the margin is not subtracted)
            let d = max(-feet, 0)
            let o = p.art.shareAboveFeet(d / max(p.r * size, 0.001))
            if o > ovWorst { ovWorst = o; on = p.name }
        }
        return FitResult(size: size, offset: offset, binding: binding, top: topWorst, overlap: ovWorst, topName: tn, ovName: on)
    }

    /// How much of the walk's picture hangs below the stand line, and how far its head is above the bar's top, for a buddy sized `size` at `offset`
    /// (the studio's readout). `art` = the walk's reference picture.
    static func walkOverlap(art: ArtMetrics, size: Double, offset: Double, barPt: Double) -> (overlap: Double, headOver: Double) {
        let feet = offset + art.firstGroundY * size
        return (art.shareAboveFeet(max(-feet, 0) / max(size, 0.001)), feet + (art.firstTop - art.firstGroundY) * size - barPt)
    }

    /// The exact world-scale ratio `size_v / size_w` between two picture files of one pack, from the generator's `meta.json`: all PMD art shares one pixel
    /// scale and the generator baked a per-file shrink `fit`, so `size_v = size_w * (canvasH_v / canvasH_w) * (fit_w / fit_v)`. nil when either file has no entry.
    static func metaRatio(walkFile: String, artFile: String) -> Double? {
        guard let w = PackMeta.entry(forFile: walkFile), let v = PackMeta.entry(forFile: artFile), w.fit > 0.01, v.fit > 0.01, w.canvasH > 0, v.canvasH > 0 else { return nil }
        return (v.canvasH / w.canvasH) * (w.fit / v.fit)
    }

    /// An animation `v` as ONE rigid transform of its pictures (a uniform size, a stand height, a sideways shift) worked out from its FIRST picture against
    /// the walk's picture at `walkRef` (the one the bar hands over at; with none, the walk's medians): nothing about the rest of the loop (a jump's apex, a
    /// lunge) influences it, and every frame gets the same transform. A jump may rise above the bar and clip there; that is accepted.
    /// - size: `ratio` (exact, from `metaRatio`) times the walk's size; without it, the first pictures' drawn size (sqrt of the drawn area) is matched.
    /// - stand height: the first picture's feet on the walk's ground line.
    /// - shift: the first picture's body centre where the walk's is.
    /// No rounding and no bar fit here: the caller clamps at the very end.
    static func resolve(walk: ArtMetrics, walkRef: ArtMetrics? = nil, ratio: Double? = nil, walkSize: Double, walkOffset: Double, walkShift: Double, art v: ArtMetrics) -> Resolved {
        let wArea = (walkRef?.firstArea).flatMap { $0 > 0 ? $0 : nil } ?? walk.silhouetteScale
        let pixelSize = walkSize * wArea / max(v.firstArea, 0.001)
        let exact = ratio.map { walkSize * $0 } ?? pixelSize
        let size = min(max(exact, sizeRange.lowerBound), sizeRange.upperBound)
        let walkGround = walkRef?.firstGroundY ?? walk.groundY, walkBody = walkRef?.firstBodyX ?? walk.bodyX
        let exactOffset = walkOffset + walkGround * walkSize - v.firstGroundY * size
        let offset = min(max(exactOffset, variantOffsetRange.lowerBound), variantOffsetRange.upperBound)
        let centre = (walkBody - 0.5 + walkShift) * walkSize * walk.aspect   // the walk's body centre, points from the middle
        let shift = min(max(centre / max(size * v.aspect, 1) - (v.firstBodyX - 0.5), -0.6), 0.6)
        return Resolved(size: size, offset: offset, shift: shift, clamped: exact > sizeRange.upperBound + 0.01, lowClamped: exactOffset < variantOffsetRange.lowerBound - 0.01, via: ratio != nil ? "meta" : "pixels", pixelSize: pixelSize)
    }
}
