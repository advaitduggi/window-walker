import AppKit

/// Hover to pet: keep the pointer over the buddy for a second and it looks up (the pack's LookUp or Nod animation, else a hop) with a heart, and your friendship with that buddy grows.
/// No click is needed (the bar stays click-through): a global mouse-moved monitor only compares the pointer with the buddy's rectangle,
/// and one one-shot timer, armed when the pointer arrives, checks again a second later. Nothing runs while the pointer is elsewhere.
extension AppDelegate {
    static let petHold = 1.0, petCooldown = 20.0

    /// Pets, per buddy, in `friendship` ([sprite path: count]). The level grows with the square root, so the first levels come quickly.
    var friendship: [String: Int] { defaults.dictionary(forKey: "friendship") as? [String: Int] ?? [:] }
    static func friendshipLevel(_ pets: Int) -> Int { Int(Double(pets).squareRoot()) }

    func configurePet() {
        if let m = petMonitor { NSEvent.removeMonitor(m); petMonitor = nil }
        petTimer?.cancel(); petTimer = nil
        guard reactPet, enabled else { return }
        petMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.pointerMoved() }
    }

    private func overBuddy(slack: CGFloat) -> Bool {
        guard let r = walker.spriteScreenRect() else { return false }
        return r.insetBy(dx: -slack, dy: 0).contains(NSEvent.mouseLocation)
    }

    private func pointerMoved() {
        guard petTimer == nil, overBuddy(slack: 0), Date().timeIntervalSince(lastPet) > Self.petCooldown else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + Self.petHold, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.petTimer?.cancel(); self.petTimer = nil
            if self.overBuddy(slack: 14) { self.pet() }
        }
        t.resume()
        petTimer = t
    }

    /// The pet itself (also the self-test entry): a heart, or "LV<n>" when the buddy's friendship just reached a new level.
    func pet() {
        guard reactPet, enabled, !walker.asleep, !meeting, let path = spritePath else { return }
        lastPet = Date()
        var all = friendship
        let before = all[path] ?? 0
        all[path] = before + 1
        defaults.set(all, forKey: "friendship")
        let level = Self.friendshipLevel(before + 1)
        if level > Self.friendshipLevel(before) {
            walker.verdict(Bubble.text(level < 10 ? "LV\(level)" : String(level)), ok: true, seconds: 3)
        } else {
            walker.pet(heart: Bubble.heartArt)
        }
        haptic(.done)
    }
}
