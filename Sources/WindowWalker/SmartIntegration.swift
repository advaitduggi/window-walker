import AppKit

/// Smart integration: when a Pokémon is picked, once, its own animations are compared picture by picture so that going from one to another
/// (the hop that ends and the walk that carries on) lines up instead of snapping. Nothing is drawn or invented: for every animation it
/// only records which picture of the walk looks most like its first picture (where the walk may hand over to it) and which looks most like
/// its last (where the walk takes over again). The result is kept in the `smartLinks` default, `[sprite path: [animation key: [enter, exit]]]`,
/// and used by `Walker`: a gesture starts when the walk reaches its enter picture and the walk resumes at its exit picture.
extension AppDelegate {
    /// Compares the buddy's animations with its walk (off the main thread, a fraction of a second). Does nothing if it was done before.
    func integrateSmart(_ path: String?, force: Bool = false) {
        guard smartIntegration, let path, !packVariants(of: path).isEmpty else { return }
        if !force, (defaults.dictionary(forKey: "smartLinks") as? [String: Any])?[path] != nil { return }
        let walkFile = path
        var files: [String: String] = [:]
        for (state, f) in packVariants(of: path) where state != .walk && state != .sleep { files[state.rawValue] = f }
        for (n, f) in packExtras(for: path) { files["x:" + n] = f }
        let scale = self.scale
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, let raw = loadSprite(path: walkFile, scale: scale, height: 32) else { return }
            let walk = self.applyFrameEdit(raw, path: walkFile, key: "walk")   // the pictures as the user edited them
            guard walk.frames.count > 1 else { return }
            let walkSigs = walk.frames.map(Self.signature)
            var out: [String: [Int]] = [:]
            for (key, f) in files {
                guard let rawSp = loadSprite(path: f, scale: scale, height: 32) else { continue }
                let sp = self.applyFrameEdit(rawSp, path: walkFile, key: key)
                guard let first = sp.frames.first, let last = sp.frames.last else { continue }
                func nearest(_ img: CGImage) -> Int {
                    let s = Self.signature(img)
                    return walkSigs.indices.min { Self.distance(walkSigs[$0], s) < Self.distance(walkSigs[$1], s) } ?? 0
                }
                out[key] = [nearest(first), nearest(last)]
            }
            DispatchQueue.main.async {
                var all = self.defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]] ?? [:]
                all[path] = out
                self.defaults.set(all, forKey: "smartLinks")
            }
        }
    }

    /// Where the walk hands over to an animation and takes over again (frame numbers of the walk), if smart integration worked them out.
    func smartLink(_ path: String?, _ key: String) -> (enter: Int, exit: Int)? {
        guard smartIntegration, let path, let all = defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]], let v = all[path]?[key], v.count == 2 else { return nil }
        return (v[0], v[1])
    }

    func setSmartIntegration(_ on: Bool) {
        smartIntegration = on
        defaults.set(on, forKey: "smartIntegration")
        if on { integrateSmart(spritePath) }
    }

    /// A small silhouette of a picture (alpha, 20 x 20 over the whole canvas; packs share one canvas, so places line up).
    private static func signature(_ img: CGImage) -> [UInt8] {
        let n = 20
        var px = [UInt8](repeating: 0, count: n * n)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return px }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n))
        return px
    }
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var d = 0
        for i in 0..<min(a.count, b.count) { d += abs(Int(a[i]) - Int(b[i])) }
        return d
    }

    /// "Sync smart settings": relative to the walk, every animation gets the size at which its first picture is as tall as the walk's first
    /// picture (a bounding box around what is drawn, height weighted far more than width, one scale for both), and the stand height that puts its feet where the walk's feet are. Written as each variation's own look (the studio's size and
    /// height; bubble values stay as they were). Returns how many animations were adjusted.
    func syncSmartSettings(_ path: String) -> Int {
        let looks = smartLooks(path)
        for (key, look) in looks { setVariantLook(path: path, key: key, values: look) }
        if !looks.isEmpty, path == spritePath { reloadSprite(); installPack(path) }   // the bar shows them at once
        return looks.count
    }

    /// The looks "Sync smart settings" works out (nothing is written: the studio stages them as unsaved edits, Save stores them).
    func smartLooks(_ path: String) -> [String: [Double]] {
        guard !packVariants(of: path).isEmpty else { return [:] }
        // The bounding box of what is drawn in the first picture, as fractions of the canvas height (one scale for both axes).
        func metrics(_ file: String) -> (content: Double, width: Double, margin: Double)? {
            guard let sp = loadSprite(path: file, scale: 1, height: 96), let img = sp.frames.first else { return nil }
            let w = img.width, h = img.height
            var px = [UInt8](repeating: 0, count: w * h)
            guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            var top = -1, bottom = -1, left = w, right = -1   // rows from the top of the picture
            for y in 0..<h {
                let row = px[(y * w)..<((y + 1) * w)]
                guard let first = row.firstIndex(where: { $0 > 8 }), let last = row.lastIndex(where: { $0 > 8 }) else { continue }
                if top < 0 { top = y }
                bottom = y; left = min(left, first - y * w); right = max(right, last - y * w)
            }
            guard top >= 0 else { return nil }
            return (Double(bottom - top + 1) / Double(h), Double(right - left + 1) / Double(h), Double(h - 1 - bottom) / Double(h))
        }
        guard let walk = metrics(path) else { return [:] }
        let base = variantLooks(for: path)["walk"] ?? []
        let st = storedSettings(for: path)
        let baseSize = base.count > 1 ? base[0] : (path == spritePath ? Double(spriteHeight) : (st?.size ?? Double(defaultSize)))
        let baseOffset = base.count > 1 ? base[1] : (path == spritePath ? Double(spriteOffset) : (st?.offset ?? 0))
        let walkTall = baseSize * walk.content, walkWide = baseSize * walk.width, walkGap = baseSize * walk.margin
        var files: [String: String] = [:]
        for (state, f) in packVariants(of: path) where state != .walk { files[state.rawValue] = f }
        for (n, f) in packExtras(for: path) { files["x:" + n] = f }
        var out: [String: [Double]] = [:]
        for (key, f) in files {
            guard let m = metrics(f), m.content > 0.02 else { continue }
            // One scale for both axes: the least-squares fit of the box's height (weight 0.92) and width (0.08), so the height decides.
            let hw = 0.92, ww = 0.08
            let fit = (hw * m.content / walkTall + ww * m.width / walkWide) / (hw * m.content * m.content / (walkTall * walkTall) + ww * m.width * m.width / (walkWide * walkWide))
            let size = min(max(fit.rounded(), sizeRange.lowerBound), sizeRange.upperBound)
            let offset = min(max((baseOffset + walkGap - size * m.margin).rounded(), offsetRange.lowerBound), offsetRange.upperBound)
            var look = variantLooks(for: path)[key] ?? [baseSize, baseOffset, Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale), 7]
            while look.count < 7 { look.append(0) }
            look[0] = size; look[1] = offset
            out[key] = look
        }
        return out
    }
}
