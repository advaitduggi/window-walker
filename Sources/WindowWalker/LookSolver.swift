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
    var frameTops: [Double] = []     // per sampled picture (at most 24, evenly spaced): the highest opaque row, up from the canvas bottom (fraction of the canvas height)
    var frameBottoms: [Double] = []  // ...and the lowest opaque row
    var frameIndices: [Int] = []     // ...and the picture's number in the file (so a readout can name the picture that binds)
    var firstBottom = 0.0         // the lowest opaque row of that picture, up from the canvas bottom (raw: alpha above the threshold); the overlap rule measures from it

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
/// "Sync smart settings" and the studio. Nothing here runs unless one of them is used (no polling).
enum LookSolver {
    /// The menu bar's height in points, from the window bottom to the screen top (what the studio's canvas draws).
    #if FITCHECK
    static var barOverride: Double?   // the audit's --bar (Scripts/fitcheck.sh)
    #endif
    static var barPt: Double {
        #if FITCHECK
        if let o = barOverride { return o }
        #endif
        return Double((NSScreen.screens.first.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 24) + 2)
    }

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
        if let r = rhit { m.firstBodyX = r.0; m.firstGroundY = r.1; m.firstTop = r.2; m.firstArea = r.3; m.firstBottom = r.1; return m }
        if let r = reference(file: file, mirror: mirror, frame: f, count: m.frameCount) {
            m.firstBodyX = r.0; m.firstGroundY = r.1; m.firstTop = r.2; m.firstArea = r.3; m.firstBottom = r.1
            lock.lock(); if refCache.count > 8000 { refCache.removeAll() }; refCache[rkey] = r; lock.unlock()
        } else { m.firstBodyX = m.bodyX; m.firstGroundY = m.groundY; m.firstTop = m.topMedian; m.firstArea = m.silhouetteScale; m.firstBottom = m.groundY }
        return m
    }

    private static var refCache: [String: (Double, Double, Double, Double)] = [:]

    /// Body centre, feet and head of one picture, stabilised: the median of that picture and the ones either side (wrapping round the loop).
    /// Read from a larger decode than the bulk measure (a 1-pixel step of the feet is then about 0.4% of the canvas, not 1%).
    private static func reference(file: String, mirror: Bool, frame: Int, count n: Int) -> (Double, Double, Double, Double)? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil), n > 0 else { return nil }
        var xs: [Double] = [], gs: [Double] = [], ts: [Double] = [], ar: [Double] = []
        for d in (n > 1 ? [-1, 0, 1] : [0]) {
            let i = ((frame + d) % n + n) % n
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 256] as CFDictionary),
                  let s = stat(img), let cx = s.cx else { continue }
            xs.append(mirror ? 1 - cx : cx)
            gs.append(Double(s.h - 1 - s.bottom) / Double(s.h))
            ts.append(Double(s.h - s.top) / Double(s.h))
            ar.append(Double(s.count).squareRoot() / Double(s.h))
        }
        func median(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count / 2] }
        return xs.isEmpty ? nil : (median(xs), median(gs), median(ts), median(ar))
    }

    private struct FrameStat { var top: Int, bottom: Int, count: Int, rows: [Int], cx: Double?, w: Int, h: Int }

    private static func analyse(file: String, mirror: Bool) -> ArtMetrics? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: file) as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        guard n > 0 else { return nil }
        let take = min(n, 24)
        let started = CACurrentMediaTime()
        var stats: [FrameStat] = []
        var idxs: [Int] = []
        for j in 0..<take {
            if j >= 3, CACurrentMediaTime() - started > 0.02 { break }   // the time budget: what has been seen so far is enough
            let i = take == n ? j : Int((Double(j) * Double(n - 1) / Double(take - 1)).rounded())
            guard let img = CGImageSourceCreateThumbnailAtIndex(src, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary),
                  let s = stat(img) else { continue }
            stats.append(s); idxs.append(i)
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
        var out = ArtMetrics(medianHeight: median(heights), silhouetteScale: median(areas), groundY: ground, bodyX: bx, topMax: top, topMedian: median(grounded.isEmpty ? tops : grounded), aspect: W / max(H, 1), frameCount: n, hasBody: !centres.isEmpty, mass: mass)
        out.frameTops = tops; out.frameBottoms = bottoms; out.frameIndices = idxs
        return out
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


    /// One picture the fit must respect: the walk's picture at a hand-over, or an animation's first picture. Heights are fractions of the picture's own
    /// canvas; `r` is its size relative to the walk's (1 for the walk), `anchorFeet` the feet height of the walk picture it is lined up with.
    struct FitPic { var r: Double; var anchorFeet: Double; var head: Double; var art: ArtMetrics; var name = "walk" }
    struct FitResult { var size: Double, offset: Double, binding: String, top: Double, overlap: Double, topName = "", ovName = "", bottomEdge = 0.0, drawnH = 0.0 }
    /// The yellow "MENU BAR ENDS" line the studio draws sits this many points above the window's bottom (the stand line, which `offset` is measured from): `(barPt - 2)` from the top.
    static let yellowLine = 2.0

    /// THE walk size and stand height of a buddy nobody sized: the LARGEST size such that, for every walk picture (the first and each hand-over), the head
    /// is at or below the bar's top (minus `topMargin`) and the picture's lowest opaque pixel hangs at most `maxOverlap` of the drawn height below the
    /// yellow line (the bar's lower edge, `yellowLine` pt above the stand line the offset is measured from): `sink <= maxOverlap * drawnHeight`. Nothing about
    /// area or mass, so the result is predictable and independent of the sprite's shape. Per picture (fractions of its canvas height from its bottom: `t` top,
    /// `b` bottom of the drawn pixels, `g` the feet reference; `r` the size ratio to the walk), the allowed stand height for a size `S` is
    /// `lo = yellow - (anchorFeet + r(b-g) + maxOverlap * h) * S` to `hi = barPt - topMargin - (anchorFeet + r*head) * S` with `h = r(t-b)`, both clamped to
    /// `offsetRange`. Feasibility only gets harder as `S` grows, so the largest feasible `S` is found by bisection; the feet go on the stand line when the
    /// bar allows (never raised, lower only as far as needed). Rounded once at the end (size down to 0.1, height to 0.1), and re-checked.
    /// `topMargin` = points the head stays under the bar's top edge (the user's "Gap above the head", default 1.5).
    static func fitSize(pics: [FitPic], ground: Double, barPt: Double, maxOverlap: Double, topMargin: Double) -> FitResult {
        func bounds(_ S: Double) -> (lo: Double, hi: Double, topLimited: Bool, overlapLimited: Bool) {
            var hi = offsetRange.upperBound, lo = offsetRange.lowerBound, topL = false, ovL = false
            for p in pics {
                let t = barPt - topMargin - (p.anchorFeet + p.r * p.head) * S
                if t < hi { hi = t; topL = true }
                let rel = p.r * (p.art.firstBottom - p.art.firstGroundY), h = p.r * max(p.art.firstTop - p.art.firstBottom, 0.01)
                let o = yellowLine - (p.anchorFeet + rel + maxOverlap * h) * S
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
        let a = achieved(pics: pics, size: size, offset: offset, barPt: barPt)
        return FitResult(size: size, offset: offset, binding: binding, top: a.top, overlap: a.overlap, topName: a.topName, ovName: a.ovName, bottomEdge: a.bottomEdge, drawnH: a.drawnH)
    }

    /// The pictures a walk is fitted against: its first picture and the picture at every hand-over (`walkAt`: shown picture number -> measured), each with
    /// the standing head height. ONE place, used by `smartLooks` (the solver) and by the studio's readout, so the numbers on screen cannot drift from what is enforced.
    static func fitPictures(walk: ArtMetrics, walkFrame: Int = 0, walkAt: [Int: ArtMetrics]) -> [FitPic] {
        func pic(_ a: ArtMetrics, _ frame: Int) -> FitPic {
            FitPic(r: 1, anchorFeet: a.firstGroundY, head: max(max(a.firstTop, a.topMedian) - a.firstGroundY, 0), art: a, name: "\(frame + 1)")
        }
        return [pic(walk, walkFrame)] + walkAt.keys.sorted().map { pic(walkAt[$0]!, $0) }
    }

    /// What a size and a stand height achieve over a set of pictures: `top` = how far the highest head is above the bar's top (negative = under it; the
    /// margin is not subtracted), `overlap` = the largest share of a picture's drawn height that hangs under the yellow line, `bottomEdge` / `drawnH` of the
    /// binding picture and which pictures bind (`topName`, `ovName`). `fitSize` returns exactly this for its result.
    static func achieved(pics: [FitPic], size: Double, offset: Double, barPt: Double) -> (top: Double, overlap: Double, topName: String, ovName: String, bottomEdge: Double, drawnH: Double) {
        var topWorst = -Double.infinity, ovWorst = 0.0, tn = "", on = "", edgeWorst = 0.0, hWorst = 0.0
        for p in pics {
            let feet = offset + p.anchorFeet * size
            let t = feet + p.r * p.head * size - barPt
            if t > topWorst { topWorst = t; tn = p.name }   // `t` is against the real bar top (the margin is not subtracted)
            let edge = feet + p.r * (p.art.firstBottom - p.art.firstGroundY) * size - yellowLine   // the bottom edge's height above the yellow line (negative = below)
            let dh = p.r * max(p.art.firstTop - p.art.firstBottom, 0.01) * size
            let o = max(-edge, 0) / dh
            if o > ovWorst || on.isEmpty { ovWorst = o; on = p.name; edgeWorst = edge; hWorst = dh }
        }
        return (topWorst, ovWorst, tn, on, edgeWorst, hWorst)
    }

    /// Every sampled picture of one animation as a fit picture (its own highest and lowest opaque row), so a readout can find the worst one at any size and height.
    static func pictures(of m: ArtMetrics) -> [FitPic] {
        zip(zip(m.frameTops, m.frameBottoms), m.frameIndices).map { tb, idx in
            var a = m; a.firstTop = tb.0; a.firstBottom = tb.1; a.firstGroundY = tb.1
            return FitPic(r: 1, anchorFeet: tb.1, head: max(tb.0 - tb.1, 0), art: a, name: "\(idx + 1)")
        }
    }

    /// How far the walk's lowest opaque pixel hangs below the yellow line, as a share of its drawn height, and how far its head is above the bar's top, for a
    /// buddy sized `size` at `offset` (the studio's readout: exactly what `fitSize` bounds). `art` = the walk's reference picture. Points: `bottomEdge`
    /// (height above the yellow line, negative = below) and `drawnH`.
    static func walkOverlap(art: ArtMetrics, size: Double, offset: Double, barPt: Double) -> (overlap: Double, headOver: Double, bottomEdge: Double, drawnH: Double) {
        let edge = offset + art.firstBottom * size - yellowLine
        let dh = max(art.firstTop - art.firstBottom, 0.01) * size
        return (max(-edge, 0) / dh, offset + art.firstTop * size - barPt, edge, dh)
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
