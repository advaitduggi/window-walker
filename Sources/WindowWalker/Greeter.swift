import AppKit

/// The first unlock of a new day: the buddy waves (a heart with a cheer). It also counts the days in a row you were greeted, and a
/// streak of 7, 30 or 100 shows the number. Event-driven (the unlock notification), one tiny pair of defaults, no timer beyond the
/// short delay that lets the sprite wake up first.
extension AppDelegate {
    func greetIfNewDay(now: Date = Date()) {
        guard reactGreet, enabled else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let last = defaults.object(forKey: "greetDay") as? Date
        if let last, cal.isDate(last, inSameDayAs: today) { return }
        var streak = defaults.integer(forKey: "greetStreak")
        if let last, let next = cal.date(byAdding: .day, value: 1, to: last), cal.isDate(next, inSameDayAs: today) { streak += 1 } else { streak = 1 }
        defaults.set(today, forKey: "greetDay")
        defaults.set(streak, forKey: "greetStreak")
        checkTrophies()
        let art = [7, 30, 100].contains(streak) ? Bubble.text(String(streak)) : Bubble.named("heart")
        DispatchQueue.main.asyncAfter(owner: "Greeter.greetIfNewDay", deadline: .now() + 1.5) { [weak self] in
            self?.walker.verdict(art, ok: true, seconds: [7, 30, 100].contains(streak) ? 4 : 3)
        }
    }
}
