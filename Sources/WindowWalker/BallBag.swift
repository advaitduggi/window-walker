import Foundation

/// Your balls (stage E7): five Poké Balls every day, a Great Ball for a Focus of 25 minutes or more, a Master Ball (at most one) for a new trophy.
/// Defaults `balls` `[kind: count]`, `ballDay`.
struct BallBag {
    let defaults: UserDefaults
    static let daily = 5
    static let limit: [Ball: Int] = [.poke: 99, .great: 9, .ultra: 9, .master: 1]

    private var today: String { let c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)" }

    /// The counts, after the day's Poké Balls have been handed out.
    func counts() -> [Ball: Int] {
        var raw = defaults.dictionary(forKey: "balls") as? [String: Int] ?? [:]
        if defaults.string(forKey: "ballDay") != today {
            raw[Ball.poke.rawValue] = max(raw[Ball.poke.rawValue] ?? 0, Self.daily)
            defaults.set(raw, forKey: "balls")
            defaults.set(today, forKey: "ballDay")
        }
        var out: [Ball: Int] = [:]
        for b in Ball.allCases { out[b] = max(0, min(raw[b.rawValue] ?? 0, Self.limit[b] ?? 99)) }
        return out
    }

    private func set(_ ball: Ball, _ n: Int) {
        var raw = defaults.dictionary(forKey: "balls") as? [String: Int] ?? [:]
        raw[ball.rawValue] = max(0, min(n, Self.limit[ball] ?? 99))
        defaults.set(raw, forKey: "balls")
    }

    func grant(_ ball: Ball) { set(ball, (counts()[ball] ?? 0) + 1) }

    func spend(_ ball: Ball) -> Bool {
        let n = counts()[ball] ?? 0
        guard n > 0 else { return false }
        set(ball, n - 1)
        return true
    }
}
