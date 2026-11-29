import AppKit

/// The mini-games that live in the menu bar. The Games page in the panel lists them; add a case here and a start branch in
/// `AppDelegate.play(_:)` to add another.
enum MiniGame: String, CaseIterable {
    case runner, flappy

    var title: String {
        switch self { case .runner: return "Menu Bar Runner"; case .flappy: return "Flappy Buddy" }
    }
    var hint: String {
        switch self { case .runner: return "Jump the cacti · Space (twice = double jump)"; case .flappy: return "Flap through the pipes · Space" }
    }
    var symbol: String {
        switch self { case .runner: return "figure.run"; case .flappy: return "bird" }
    }
}

extension AppDelegate {
    func play(_ game: MiniGame) {
        switch game { case .runner: startGame(); case .flappy: startFlappy() }
    }
}

extension MiniGame {
    /// The lane of a game on a notched Mac: starts after the right edge of whichever is further right, the hardware notch or
    /// the (possibly widened / shifted) portal span, plus a margin, so it never overlaps the notch area. nil = no notch.
    static func fieldSpan(screen: NSScreen, walker: Walker) -> (x: CGFloat, w: CGFloat)? {
        guard let n = Walker.hardwareNotch() else { return nil }
        let right = max(n.r, walker.notchSpan()?.r ?? n.r)
        let x = screen.frame.minX + right + 8
        let avail = screen.frame.maxX - 10 - x
        return (x, max(avail, 120))
    }

    /// True while any menu bar game is open (only one at a time).
    static var active: Bool { RunnerGame.current != nil || FlappyGame.current != nil }
    static func stopAll() { RunnerGame.stop(); FlappyGame.stop() }
}

extension AppDelegate {
    func startFlappy() {
        guard enabled, !meeting, !walker.asleep, walker.window.isVisible, !MiniGame.active else { return }
        _ = FlappyGame.start(walker: walker, onCrash: { [weak self] in self?.haptic(.fail) }, onEnd: { [weak self] in self?.panel.refreshLive() })
    }
}
