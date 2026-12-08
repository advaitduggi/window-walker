import AppKit

/// What each buddy remembers for itself: how fast it walks, how big it is, how high it stands, how fast it wiggles, which way it
/// faces and whether it roams. Stored under `spriteSettings` as [sprite path: values]. A buddy with no entry yet keeps whatever is
/// currently set (so nothing jumps), and gets its own entry the first time one of these is changed while it is out.
struct SpriteSettings {
    var speed: Double, size: Double, offset: Double, animation: Double
    var flip: Bool, wander: Bool

    init(speed: Double, size: Double, offset: Double, animation: Double, flip: Bool, wander: Bool) {
        self.speed = speed; self.size = size; self.offset = offset; self.animation = animation; self.flip = flip; self.wander = wander
    }

    init?(_ d: [String: Any]?) {
        guard let d, let speed = d["speed"] as? Double, let size = d["size"] as? Double, let offset = d["offset"] as? Double,
              let animation = d["animation"] as? Double, let flip = d["flip"] as? Bool, let wander = d["wander"] as? Bool else { return nil }
        self.init(speed: stored(speed, speedRange, defaultSpeed), size: stored(size, sizeRange, defaultSize), offset: stored(offset, offsetRange, 0),
                  animation: stored(animation, animationRange, 1), flip: flip, wander: wander)
    }

    var dictionary: [String: Any] { ["speed": speed, "size": size, "offset": offset, "animation": animation, "flip": flip, "wander": wander] }
}

extension AppDelegate {
    func storedSettings(for path: String?) -> SpriteSettings? {
        guard let path else { return nil }
        return SpriteSettings((defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]])?[path])
    }

    /// Remembers the current values for the buddy that is out. Called by every setter these values have.
    func saveSpriteSettings() {
        guard let path = spritePath else { return }
        var all = defaults.dictionary(forKey: "spriteSettings") as? [String: [String: Any]] ?? [:]
        all[path] = SpriteSettings(speed: Double(walker.speed), size: Double(spriteHeight), offset: Double(spriteOffset), animation: animationRate,
                                   flip: walker.flipped, wander: walker.wander).dictionary
        defaults.set(all, forKey: "spriteSettings")
        // The walk variation's look carries the same size and stand height (the studio reads it), so the two never disagree.
        var looks = defaults.dictionary(forKey: "variantLooks") as? [String: [String: [Double]]] ?? [:]
        if var w = looks[path]?["walk"], w.count > 1, w[0] != Double(spriteHeight) || w[1] != Double(spriteOffset) {
            w[0] = Double(spriteHeight); w[1] = Double(spriteOffset)
            looks[path]?["walk"] = w; defaults.set(looks, forKey: "variantLooks")
        }
    }

    /// Makes `s` the current values (the sprite itself is decoded and the walk rebuilt by the caller).
    func applySettings(_ s: SpriteSettings) {
        spriteHeight = CGFloat(s.size)
        spriteOffset = CGFloat(s.offset)
        animationRate = s.animation
        walker.speed = CGFloat(s.speed)
        walker.flipped = s.flip
        walker.wander = s.wander
        defaults.set(s.speed, forKey: "speed"); defaults.set(s.size, forKey: "size"); defaults.set(s.offset, forKey: "offset")
        defaults.set(s.animation, forKey: "animation"); defaults.set(s.wander, forKey: "wander")
    }

    /// True when this buddy has its own saved values (the menu says so).
    var hasOwnSettings: Bool { storedSettings(for: spritePath) != nil }
}
