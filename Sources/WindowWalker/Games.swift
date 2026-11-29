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

/// The player's art in a menu bar game: the buddy's own pictures for jumping, charging, being hurt and waiting, where its pack has them.
/// A buddy without a pack, or a pack without that picture, simply keeps its walk art, so no animation is ever required. Pictures are
/// decoded the first time they are needed and dropped with the game.
final class GameArt {
    private unowned let walker: Walker
    private var loaded: [PackState: Sprite] = [:]
    private var missing: Set<PackState> = []
    private var shown: PackState = .walk

    init(walker: Walker) { self.walker = walker }

    /// The first state in `wanted` this buddy has art for (or the walk art).
    private func resolve(_ wanted: [PackState]) -> (PackState, Sprite) {
        for s in wanted where s != .walk && !missing.contains(s) {
            if let sp = loaded[s] { return (s, sp) }
            if let sp = walker.packLoader?(s) { loaded[s] = sp; return (s, sp) }
            missing.insert(s)
        }
        return (.walk, walker.sprite)
    }

    /// Puts the art for the first available state in `wanted` on the layer (nothing happens when it is already showing).
    func show(_ wanted: [PackState], on layer: CALayer) {
        let (state, sprite) = resolve(wanted)
        guard state != shown, !sprite.frames.isEmpty else { return }
        shown = state
        layer.contents = sprite.frames[0]
        layer.removeAnimation(forKey: "frames")
        if let a = frameAnimation(for: sprite) { layer.add(a, forKey: "frames") }
    }
}
