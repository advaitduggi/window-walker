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
            guard let walk = loadSprite(path: walkFile, scale: scale, height: 32), walk.frames.count > 1 else { return }
            let walkSigs = walk.frames.map(Self.signature)
            var out: [String: [Int]] = [:]
            for (key, f) in files {
                guard let sp = loadSprite(path: f, scale: scale, height: 32), let first = sp.frames.first, let last = sp.frames.last else { continue }
                func nearest(_ img: CGImage) -> Int {
                    let s = Self.signature(img)
                    return walkSigs.indices.min { Self.distance(walkSigs[$0], s) < Self.distance(walkSigs[$1], s) } ?? 0
                }
                out[key] = [nearest(first), nearest(last)]
            }
            DispatchQueue.main.async {
                guard let self else { return }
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
}
