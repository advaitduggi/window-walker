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
