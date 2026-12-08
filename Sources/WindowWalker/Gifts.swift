import AppKit

/// Treasures: while the Mac is locked the buddy goes looking for things, and when you unlock it shows what it found (a pixel
/// bubble with a cheer). The longer you were away, the more it brings (15 min: one, 2 h: two, 8 h: three, with better odds for rare
/// finds). Event-driven: the lock / unlock notifications and one short delay; the finds are counted in the `treasures` default.
enum Treasure: String, CaseIterable {
    case berry, leaf, acorn, flower, shell, feather, coin, mushroom, gem, shard, pearl, fossil

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Common finds come up often, rare ones a few times a year.
    var weight: Double {
        switch self {
        case .berry, .leaf, .acorn, .flower, .shell: return 10
        case .feather, .coin, .mushroom: return 4
        case .gem, .shard, .pearl: return 1
        case .fossil: return 0.4
        }
    }
    var rare: Bool { weight <= 1 }

    var art: [String] {
        switch self {
        case .berry: return ["..gg...", "...g...", ".#rrr#.", "#rrrrr#", "#rrrrr#", ".#rrr#.", "..###.."]
        case .leaf: return [".....gg", "...gggg", "..ggggg", ".ggggg.", "gggg...", "ng.....", "n......"]
        case .acorn: return [".nnnnn.", "nnnnnnn", ".sssss.", ".sssss.", "..sss..", "...s...", "......."]
        case .flower: return ["..p.p..", ".ppppp.", "..pyp..", ".ppppp.", "..p.p..", "...g...", "...g..."]
        case .shell: return ["..ppp..", ".pphpp.", "ppphppp", "pphphpp", ".ppppp.", "..ppp..", "......."]
        case .feather: return [".....bb", "...bbbb", "..bbbb.", ".bbbb..", ".bbb...", "bb.....", "b......"]
        case .coin: return ["..###..", ".#yyy#.", "#yyoyy#", "#yyoyy#", "#yyoyy#", ".#yyy#.", "..###.."]
        case .mushroom: return ["..rrr..", ".rhrrr.", "rrrrhrr", "rhrrrrr", ".##s##.", "...s...", "...s..."]
        case .gem: return [".#####.", "#bwbbb#", ".#bbb#.", "..#b#..", "...#...", ".......", "......."]
        case .shard: return ["...y...", "...y...", ".yyyyy.", "yyyyyyy", ".yyyyy.", "...y...", "...y..."]
        case .pearl: return ["..###..", ".#hhh#.", "#hwhhh#", "#hhhhh#", ".#hhh#.", "..###..", "......."]
        case .fossil: return [".nnnn..", "nssssn.", "ns..sn.", "ns.nsn.", "nssssn.", ".nnnn..", "......."]
        }
    }
}

extension Bubble {
    private static var treasureCache: [Treasure: BubbleArt] = [:]
    static func treasure(_ t: Treasure) -> BubbleArt? {
        if let hit = treasureCache[t] { return hit }
        guard let made = art(scene([(t.art, 4, 1)])) else { return nil }
        treasureCache[t] = made
        return made
    }
}

extension AppDelegate {
    static let giftMinimumAway: TimeInterval = 15 * 60

    var treasures: [String: Int] { defaults.dictionary(forKey: "treasures") as? [String: Int] ?? [:] }
    var treasureText: String { "\(treasures.keys.filter { Treasure(rawValue: $0) != nil }.count) of \(Treasure.allCases.count) treasures" }

    /// How many things the buddy brings after being alone for `away` seconds.
    static func giftCount(away: TimeInterval) -> Int { away >= 8 * 3600 ? 3 : away >= 2 * 3600 ? 2 : away >= giftMinimumAway ? 1 : 0 }

    static func rollTreasure(away: TimeInterval, using rng: inout some RandomNumberGenerator) -> Treasure {
        let boost = away >= 8 * 3600 ? 3.0 : 1.0
        let weights = Treasure.allCases.map { $0.weight * ($0.rare ? boost : 1) }
        var pick = Double.random(in: 0..<weights.reduce(0, +), using: &rng)
        for (t, w) in zip(Treasure.allCases, weights) { if pick < w { return t }; pick -= w }
        return .berry
    }

    /// Called when the screen unlocks. `delay` lets the greeting and the throw-out from the ball finish first.
    func bringGifts(away: TimeInterval, delay: Double = 5) {
        guard reactGifts, enabled, !meeting else { return }
        let n = Self.giftCount(away: away)
        guard n > 0 else { return }
        var rng = SystemRandomNumberGenerator()
        for i in 0..<n {
            let t = Self.rollTreasure(away: away, using: &rng)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + Double(i) * 4.5) { [weak self] in
                guard let self, self.enabled, !self.locked else { return }
                var all = self.treasures
                all[t.rawValue, default: 0] += 1
                self.defaults.set(all, forKey: "treasures")
                self.walker.verdict(Bubble.treasure(t), ok: true, seconds: 3.5)
                if t.rare { self.haptic(.done) }
                self.panel.refreshLive()
            }
        }
    }
}
