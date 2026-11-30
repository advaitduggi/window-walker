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

/// The games picker that opens beside the panel, in the style of the buddy picker: a title and one card per game with its symbol,
/// how to play and your best score. Built when the panel opens, freed when it closes.
final class GamesPickerView: PanelCard {
    private let title = NSTextField(labelWithString: "Choose a game")
    private var rows: [GameRowView] = []

    init(app: AppDelegate, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 300))
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = NSColor(srgbRed: 0.42, green: 0.40, blue: 0.34, alpha: 1)
        addSubview(title)
        let d = UserDefaults.standard
        for g in MiniGame.allCases {
            let best = d.integer(forKey: g == .runner ? RunnerGame.bestKey : FlappyGame.bestKey)
            let row = GameRowView(game: g, best: best, width: width - 24) { [weak app] in app?.panel.close(); app?.play(g) }
            addSubview(row); rows.append(row)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 14, y: 14, width: bounds.width - 28, height: 20)
        var y: CGFloat = 46
        for r in rows { r.frame = NSRect(x: 12, y: y, width: bounds.width - 24, height: GameRowView.height); y += GameRowView.height + 8 }
    }
}

final class GameRowView: NSView {
    static let height: CGFloat = 66
    override var isFlipped: Bool { true }
    private let game: MiniGame
    private let best: Int
    private let onPick: () -> Void
    private var hover = false { didSet { needsDisplay = true } }

    init(game: MiniGame, best: Int, width: CGFloat, onPick: @escaping () -> Void) {
        self.game = game; self.best = best; self.onPick = onPick
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(game.title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
        if hover { NSColor.white.withAlphaComponent(0.35).setFill(); card.fill() }
        NSColor.black.withAlphaComponent(0.09).setStroke(); card.lineWidth = 1; card.stroke()
        let tile = NSRect(x: 8, y: (bounds.height - 52) / 2, width: 52, height: 52)
        NSColor.black.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8).fill()
        if let img = NSImage(systemSymbolName: game.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .semibold).applying(.init(paletteColors: [Theme.ink]))) {
            img.draw(in: NSRect(x: tile.midX - img.size.width / 2, y: tile.midY - img.size.height / 2, width: img.size.width, height: img.size.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let x: CGFloat = 74, right = bounds.width - 12
        (game.title as NSString).draw(with: NSRect(x: x, y: 9, width: right - x, height: 20), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
            attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: Theme.ink])
        (game.hint as NSString).draw(with: NSRect(x: x, y: 29, width: right - x, height: 15), options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin],
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: Theme.inkSoft])
        ("Best \(best)" as NSString).draw(with: NSRect(x: x, y: 46, width: right - x, height: 14), options: .usesLineFragmentOrigin,
            attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: ToggleControl.ballRed])
    }

    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onPick() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onPick(); return true }
}
