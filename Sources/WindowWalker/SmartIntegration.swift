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
                if self.autoSync { self.autoSyncLooks(path, rerun: force) }
            }
        }
    }

    /// Where the walk hands over to an animation and takes over again (frame numbers of the walk), if smart integration worked them out.
    func smartLink(_ path: String?, _ key: String) -> (enter: Int, exit: Int)? {
        guard smartIntegration, let path, let all = defaults.dictionary(forKey: "smartLinks") as? [String: [String: [Int]]], let v = all[path]?[key], v.count == 2 else { return nil }
        return (v[0], v[1])
    }

    /// Automatic Sync (`autoSync`, default on): after a buddy's animations were compared, every animation that has no look of its own yet gets the solver's
    /// (same drawn size, feet and body centre as the walk, fitted to the bar). Looks it wrote itself are remembered (`autoLooks`) so a rerun after the pictures
    /// changed (frame edits) refreshes only those, never one the user saved or edited since.
    func autoSyncLooks(_ path: String, rerun: Bool) {
        smartLooksAsync(path) { [weak self] found in
            guard let self else { return }
            let saved = self.variantLooks(for: path)
            var mine = (self.defaults.dictionary(forKey: "autoLooks") as? [String: [String: [Double]]]) ?? [:]
            var record = mine[path] ?? [:]
            for (key, look) in found {
                let current = saved[key]
                if let current { guard record[key] == current else { continue } }   // the user's own look stays
                self.setVariantLook(path: path, key: key, values: look)
                record[key] = look
            }
            mine[path] = record
            self.defaults.set(mine, forKey: "autoLooks")
            if path == self.spritePath, !found.isEmpty { self.reloadSprite(); self.installPack(path) }
        }
    }

    /// A buddy with no auto-written looks yet (first pick on a fresh install, or a pack fetched later) is synced right away, whatever else is saved.
    func autoSyncIfNew(_ path: String?) {
        guard autoSync, let path, !packVariants(of: path).isEmpty else { return }
        if (defaults.dictionary(forKey: "autoLooks") as? [String: Any])?[path] != nil { return }
        autoSyncLooks(path, rerun: false)
    }

    /// The walk's size or stand height changed: re-solve the animations whose looks the app wrote (never one the user saved), after a short pause so a
    /// run of changes costs one pass.
    func autoSyncFollowWalk() {
        guard autoSync, let path = spritePath, (defaults.dictionary(forKey: "autoLooks") as? [String: Any])?[path] != nil else { return }
        autoSyncWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.autoSyncLooks(path, rerun: true) }
        autoSyncWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func setAutoSync(_ on: Bool) {
        autoSync = on
        defaults.set(on, forKey: "autoSync")
        if on { autoSyncLooks(spritePath ?? "", rerun: false) }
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

    /// The looks "Sync smart settings" works out (nothing is written: the studio stages them as unsaved edits, Save stores them). Every other animation
    /// is lined up against the walk with `LookSolver`: the same drawn size, the feet on the walk's ground line, the body centre where the walk's is,
    /// fitted to the bar. `bubble` = the bar's bubble (dx, dy, scale), read on the main thread when this runs elsewhere.
    func smartLooks(_ path: String, bubble: [Double]? = nil) -> [String: [Double]] {
        guard !packVariants(of: path).isEmpty else { return [:] }
        let existing = variantLooks(for: path)
        func faceOf(_ key: String) -> Int {
            if let l = existing[key], l.count > 5 { return Int(l[5]) }
            return key == "walk" ? walkRow(for: path) : startRow(path, key)   // what the bar shows when nothing was saved
        }
        func art(_ key: String) -> ArtMetrics? {
            guard let a = shownArt(of: path, key, face: faceOf(key)) else { return nil }
            return LookSolver.measure(file: a.file, mirror: a.mirror)
        }
        guard let walk = art("walk") else { return [:] }
        let base = existing["walk"] ?? []
        let st = storedSettings(for: path)
        let baseSize = base.count > 1 ? base[0] : (path == spritePath ? Double(spriteHeight) : (st?.size ?? Double(defaultSize)))
        let baseOffset = base.count > 1 ? base[1] : (path == spritePath ? Double(spriteOffset) : (st?.offset ?? 0))
        let baseShift = base.count > 7 ? base[7] : 0
        let b = bubble ?? [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
        var keys: [String] = []
        for (state, _) in packVariants(of: path) where state != .walk { keys.append(state.rawValue) }
        for (n, _) in packExtras(for: path) { keys.append("x:" + n) }
        var out: [String: [Double]] = [:]
        var flags: [String: (shrunk: Bool, lowered: Bool)] = [:]
        for key in keys {
            guard let m = art(key), m.silhouetteScale > 0.02 else { continue }
            let r = LookSolver.resolve(walk: walk, walkSize: baseSize, walkOffset: baseOffset, walkShift: baseShift, art: m, barPt: LookSolver.barPt)
            var look = existing[key] ?? [baseSize, baseOffset, b[0], b[1], b[2], Double(faceOf(key))]
            while look.count < 8 { look.append(0) }
            look[0] = min(max(r.size, sizeRange.lowerBound), sizeRange.upperBound); look[1] = min(max(r.offset, offsetRange.lowerBound), offsetRange.upperBound); look[7] = r.shift
            out[key] = look
            flags[key] = (r.shrunk, r.lowered)
        }
        fitFlagsLock.lock(); fitFlags[path] = flags; fitFlagsLock.unlock()
        return out
    }

    /// `smartLooks` off the main thread (measuring reads every animation's pictures); `done` runs on the main thread.
    func smartLooksAsync(_ path: String, done: @escaping ([String: [Double]]) -> Void) {
        let bubble = [Double(walker.bubbleDX), Double(walker.bubbleDY), Double(walker.bubbleScale)]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = self?.smartLooks(path, bubble: bubble) ?? [:]
            DispatchQueue.main.async { done(found) }
        }
    }

    /// Which animations the last sync shrank or lowered to keep them inside the bar (for the studio's tile markers).
    func fitFlag(_ path: String, _ key: String) -> (shrunk: Bool, lowered: Bool)? {
        fitFlagsLock.lock(); defer { fitFlagsLock.unlock() }
        return fitFlags[path]?[key]
    }
}
